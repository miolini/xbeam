; =============================================================================
; xbeam Pure LLVM IR JIT Core (Target-Independent)
; File: ir/jit/jit_core.ll
;
; Implements:
; - JIT configuration & runtime architecture detection (ARM64 vs x86_64)
; - JIT code buffer manager with W^X protection and icache invalidation
; - OTP 28 BEAM compact term operand decoder (including TAG_z typed registers)
; - JIT entry trampoline (@jit_enter / @xbeam_jit_enter)
; - Shared runtime helpers invoked by JIT-compiled ARM64 & x86_64 machine code
; =============================================================================

; -----------------------------------------------------------------------------
; Core Struct Types (exact match to docs/ABI.md)
; -----------------------------------------------------------------------------

%struct.Process = type {
  i64,            ; 0  (+0)    pid
  i64,            ; 1  (+8)    status
  i64,            ; 2  (+16)   fcalls
  i64,            ; 3  (+24)   flags
  ptr,            ; 4  (+32)   heap
  ptr,            ; 5  (+40)   htop
  ptr,            ; 6  (+48)   stop
  ptr,            ; 7  (+56)   hend
  i64,            ; 8  (+64)   heap_sz
  ptr,            ; 9  (+72)   old_heap
  ptr,            ; 10 (+80)   old_htop
  ptr,            ; 11 (+88)   old_hend
  ptr,            ; 12 (+96)   cp
  ptr,            ; 13 (+104)  ip
  ptr,            ; 14 (+112)  current_mod
  i64,            ; 15 (+120)  arity
  i64,            ; 16 (+128)  exc_class
  i64,            ; 17 (+136)  exc_reason
  i64,            ; 18 (+144)  catches
  ptr,            ; 19 (+152)  mbuf_head
  ptr,            ; 20 (+160)  mbuf_tail
  ptr,            ; 21 (+168)  mbuf_save
  i64,            ; 22 (+176)  mbuf_lock
  i64,            ; 23 (+184)  mbuf_len
  i64,            ; 24 (+192)  timeout_ns
  ptr,            ; 25 (+200)  scheduler
  i64,            ; 26 (+208)  numa_node
  ptr,            ; 27 (+216)  rq_next
  ptr,            ; 28 (+224)  links
  ptr,            ; 29 (+232)  pdict
  [256 x i64],    ; 30 (+240)  xregs
  [16 x double]   ; 31 (+2288) fregs
}

%struct.Module = type {
  i64,            ; 0  (+0)   name
  i64,            ; 1  (+8)   num_atoms
  ptr,            ; 2  (+16)  atoms
  i64,            ; 3  (+24)  num_exports
  ptr,            ; 4  (+32)  exports
  i64,            ; 5  (+40)  num_imports
  ptr,            ; 6  (+48)  imports
  i64,            ; 7  (+56)  num_literals
  ptr,            ; 8  (+64)  literals
  i64,            ; 9  (+72)  num_labels
  ptr,            ; 10 (+80)  labels
  ptr,            ; 11 (+88)  code
  i64,            ; 12 (+96)  code_len
  ptr,            ; 13 (+104) jit_buf
  ptr,            ; 14 (+112) next
  i64,            ; 15 (+120) num_funs
  ptr             ; 16 (+128) funs
}

%struct.Export = type {
  i64,            ; 0 (+0)  mod_atom
  i64,            ; 1 (+8)  fun_atom
  i64,            ; 2 (+16) arity
  i64,            ; 3 (+24) label
  ptr,            ; 4 (+32) module
  ptr,            ; 5 (+40) code_ptr
  ptr,            ; 6 (+48) jit_ptr
  ptr             ; 7 (+56) bif_ptr
}

%struct.Import = type {
  i64,            ; 0 (+0)  mod_atom
  i64,            ; 1 (+8)  fun_atom
  i64,            ; 2 (+16) arity
  ptr             ; 3 (+24) export_ptr
}

%struct.JitBuffer = type {
  ptr,            ; 0 (+0)  base
  i64,            ; 1 (+8)  capacity
  i64,            ; 2 (+16) cursor
  i64,            ; 3 (+24) arch (1=arm64, 2=x86_64)
  ptr,            ; 4 (+32) label_offsets
  i64,            ; 5 (+40) num_labels
  ptr,            ; 6 (+48) relocs
  i64,            ; 7 (+56) num_relocs
  i64,            ; 8 (+64) reloc_cap
  i64             ; 9 (+72) locked (0=writable, 1=executable)
}

%struct.JitReloc = type {
  i64,            ; 0 (+0)  patch_off
  i64,            ; 1 (+8)  target_label
  i64             ; 2 (+16) kind
}

; Decoded BEAM operand:
;   tag: 0=u, 1=i, 2=a, 3=x, 4=y, 5=f, 6=h, 8=literal, 9=freg, 10=list
%struct.BeamOp = type {
  i64,            ; 0 (+0) tag
  i64             ; 1 (+8) val
}

; -----------------------------------------------------------------------------
; External Declarations (HAL, Core, Backends)
; -----------------------------------------------------------------------------

declare ptr  @hal_alloc_pages(i64, i64)
declare void @hal_free_pages(ptr, i64)
declare ptr  @hal_alloc_jit_pages(i64)
declare void @hal_jit_write_protect(i64)
declare void @hal_icache_invalidate(ptr, i64)

declare ptr  @atom_name(i64, ptr)
declare ptr  @beam_find_export(i64, i64, i64)
declare ptr  @beam_module_for_ip(ptr)
declare ptr  @heap_alloc(ptr, i64)
declare i64  @gc_collect(ptr, i64, i64)
declare i64  @beam_exec_slice(ptr)
declare i64  @beam_interp_fallback(ptr)
declare i64  @bif_dispatch(ptr, i64, i64, i64)
declare i64  @term_compare(i64, i64)
declare i64  @term_eq_exact(i64, i64)
declare i64  @proc_send(i64, i64)

declare i64  @jit_arm64_compile_module(ptr)
declare i64  @jit_x86_64_compile_module(ptr)

; -----------------------------------------------------------------------------
; Global JIT State & Statistics
; -----------------------------------------------------------------------------

@jit_enabled          = internal global i64 1
@jit_arch             = internal global i64 0
@jit_compiled_modules = internal global i64 0
@jit_compiled_funcs   = internal global i64 0
@jit_entries_count    = internal global i64 0

; -----------------------------------------------------------------------------
; Target-Independent Runtime Architecture Detection (ARM64 vs x86_64)
; -----------------------------------------------------------------------------
; On ARM64 (both arm64-apple-darwin and aarch64-unknown-none-elf),
; `ret i64 42` compiles to `mov w0, #42; ret` where `ret` is 0xd65f03c0.
; On x86_64, `ret i64 42` compiles to `movl $42, %eax; retq` (b8 2a 00 00 00 c3).
; Scanning the first 4 aligned 32-bit words for 0xd65f03c0 identifies ARM64 (1) vs x86_64 (2).

define internal i64 @jit_arch_probe() noinline {
entry:
  ret i64 42
}

define i64 @jit_detect_arch() {
entry:
  %fn_ptr = bitcast ptr @jit_arch_probe to ptr
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i_next, %loop_next ]
  %cond = icmp slt i64 %i, 4
  br i1 %cond, label %check, label %is_x86

check:
  %word_ptr = getelementptr i32, ptr %fn_ptr, i64 %i
  %word = load i32, ptr %word_ptr, align 4
  ; 0xd65f03c0 = -698416192 (AArch64 RET instruction)
  %is_arm64_ret = icmp eq i32 %word, -698416192
  br i1 %is_arm64_ret, label %is_arm64, label %loop_next

loop_next:
  %i_next = add i64 %i, 1
  br label %loop

is_arm64:
  ret i64 1

is_x86:
  ret i64 2
}

; -----------------------------------------------------------------------------
; Public JIT API (docs/ABI.md Section 4.4)
; -----------------------------------------------------------------------------

define void @jit_init() {
entry:
  %arch = call i64 @jit_detect_arch()
  store i64 %arch, ptr @jit_arch, align 8
  ret void
}

define void @jit_set_enabled(i64 %enabled) {
entry:
  %norm = icmp ne i64 %enabled, 0
  %val = zext i1 %norm to i64
  store i64 %val, ptr @jit_enabled, align 8
  ret void
}

define i64 @jit_is_enabled() {
entry:
  %val = load i64, ptr @jit_enabled, align 8
  ret i64 %val
}

define i64 @jit_get_arch() {
entry:
  %a = load i64, ptr @jit_arch, align 8
  %need_init = icmp eq i64 %a, 0
  br i1 %need_init, label %do_init, label %ret_a

do_init:
  %det = call i64 @jit_detect_arch()
  store i64 %det, ptr @jit_arch, align 8
  ret i64 %det

ret_a:
  ret i64 %a
}

define void @jit_record_compiled_func() {
entry:
  %prev = atomicrmw add ptr @jit_compiled_funcs, i64 1 monotonic, align 8
  ret void
}

define void @jit_get_stats(ptr %out_mods, ptr %out_funcs, ptr %out_entries) {
entry:
  %m = load i64, ptr @jit_compiled_modules, align 8
  %f = load i64, ptr @jit_compiled_funcs, align 8
  %e = load i64, ptr @jit_entries_count, align 8
  %has_m = icmp ne ptr %out_mods, null
  br i1 %has_m, label %st_m, label %chk_f

st_m:
  store i64 %m, ptr %out_mods, align 8
  br label %chk_f

chk_f:
  %has_f = icmp ne ptr %out_funcs, null
  br i1 %has_f, label %st_f, label %chk_e

st_f:
  store i64 %f, ptr %out_funcs, align 8
  br label %chk_e

chk_e:
  %has_e = icmp ne ptr %out_entries, null
  br i1 %has_e, label %st_e, label %done

st_e:
  store i64 %e, ptr %out_entries, align 8
  br label %done

done:
  ret void
}

define i64 @jit_compile_module(ptr %mod) {
entry:
  %en = load i64, ptr @jit_enabled, align 8
  %is_off = icmp eq i64 %en, 0
  br i1 %is_off, label %disabled, label %check_mod

disabled:
  ret i64 1

check_mod:
  %is_null = icmp eq ptr %mod, null
  br i1 %is_null, label %err, label %get_arch

get_arch:
  %arch = call i64 @jit_get_arch()
  %is_arm = icmp eq i64 %arch, 1
  br i1 %is_arm, label %do_arm64, label %check_x86

do_arm64:
  %rc_arm = call i64 @jit_arm64_compile_module(ptr %mod)
  %ok_arm = icmp eq i64 %rc_arm, 0
  br i1 %ok_arm, label %count_mod, label %ret_arm

ret_arm:
  ret i64 %rc_arm

check_x86:
  %is_x86 = icmp eq i64 %arch, 2
  br i1 %is_x86, label %do_x86, label %err

do_x86:
  %rc_x86 = call i64 @jit_x86_64_compile_module(ptr %mod)
  %ok_x86 = icmp eq i64 %rc_x86, 0
  br i1 %ok_x86, label %count_mod, label %ret_x86

ret_x86:
  ret i64 %rc_x86

count_mod:
  %prev = atomicrmw add ptr @jit_compiled_modules, i64 1 monotonic, align 8
  ret i64 0

err:
  ret i64 1
}

define i64 @jit_enter(ptr %proc, ptr %native_entry) {
entry:
  %is_null = icmp eq ptr %native_entry, null
  br i1 %is_null, label %fallback, label %verify_jit_ptr

verify_jit_ptr:
  %cm_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 14
  %cm = load ptr, ptr %cm_p, align 8
  %is_jp = call i64 @jit_is_jit_ptr(ptr %cm, ptr %native_entry)
  %ok_jp = icmp ne i64 %is_jp, 0
  br i1 %ok_jp, label %run_jit, label %fallback_interp

fallback_interp:
  %ip_fb_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 13
  store ptr %native_entry, ptr %ip_fb_p, align 8
  %rc_fbi = call i64 @beam_interp_fallback(ptr %proc)
  ret i64 %rc_fbi

run_jit:
  ; Ensure current SMP thread has MAP_JIT pages in execute mode (Apple Silicon W^X)
  call void @hal_jit_write_protect(i64 1)
  %prev = atomicrmw add ptr @jit_entries_count, i64 1 monotonic, align 8
  %rc = call i64 %native_entry(ptr %proc)
  ; rc == 3 means JIT function returned to an interpreted caller's bytecode CP in proc->cp
  %is_ret_interp = icmp eq i64 %rc, 3
  br i1 %is_ret_interp, label %ret_to_interp, label %ret_rc

ret_to_interp:
  %cp_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 12
  %ret_ip = load ptr, ptr %cp_p, align 8
  store ptr null, ptr %cp_p, align 8
  %ip_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 13
  store ptr %ret_ip, ptr %ip_p, align 8
  %rmod = call ptr @beam_module_for_ip(ptr %ret_ip)
  %has_rmod = icmp ne ptr %rmod, null
  br i1 %has_rmod, label %set_rmod, label %call_interp

set_rmod:
  %cmod_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 14
  store ptr %rmod, ptr %cmod_p, align 8
  br label %call_interp

call_interp:
  %rc_i = call i64 @beam_interp_fallback(ptr %proc)
  ret i64 %rc_i

ret_rc:
  ret i64 %rc

fallback:
  %rc_fb = call i64 @beam_exec_slice(ptr %proc)
  ret i64 %rc_fb
}

define i64 @xbeam_jit_enter(ptr %proc, ptr %sched, ptr %native_entry) {
entry:
  %rc = call i64 @jit_enter(ptr %proc, ptr %native_entry)
  ret i64 %rc
}

; Returns 1 if %addr lies within %mod->jit_buf's emitted code range, else 0.
define i64 @jit_is_jit_ptr(ptr %mod, ptr %addr) {
entry:
  %mod_null = icmp eq ptr %mod, null
  %addr_null = icmp eq ptr %addr, null
  %either = or i1 %mod_null, %addr_null
  br i1 %either, label %ret_zero, label %load_jb

load_jb:
  %jb_ptr = getelementptr %struct.Module, ptr %mod, i64 0, i32 13
  %jb = load ptr, ptr %jb_ptr, align 8
  %jb_null = icmp eq ptr %jb, null
  br i1 %jb_null, label %ret_zero, label %check_bounds

check_bounds:
  %base_ptr = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %base = load ptr, ptr %base_ptr, align 8
  %cur_ptr = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 2
  %cur = load i64, ptr %cur_ptr, align 8
  %a_int = ptrtoint ptr %addr to i64
  %b_int = ptrtoint ptr %base to i64
  %end_int = add i64 %b_int, %cur
  %ge_base = icmp uge i64 %a_int, %b_int
  %lt_end = icmp ult i64 %a_int, %end_int
  %in_range = and i1 %ge_base, %lt_end
  %res = zext i1 %in_range to i64
  ret i64 %res

ret_zero:
  ret i64 0
}

; -----------------------------------------------------------------------------
; Shared JIT Code Buffer Manager
; -----------------------------------------------------------------------------

define ptr @jit_buf_create(i64 %code_pages, i64 %num_labels, i64 %arch) {
entry:
  ; Allocate JitBuffer struct (1 page)
  %jb = call ptr @hal_alloc_pages(i64 1, i64 0)
  %jb_null = icmp eq ptr %jb, null
  br i1 %jb_null, label %fail, label %alloc_code

alloc_code:
  %code_base = call ptr @hal_alloc_jit_pages(i64 %code_pages)
  %code_null = icmp eq ptr %code_base, null
  %code_mfail = icmp eq ptr %code_base, inttoptr (i64 -1 to ptr)
  %code_bad = or i1 %code_null, %code_mfail
  br i1 %code_bad, label %fail, label %alloc_labels

alloc_labels:
  %lbl_bytes = mul i64 %num_labels, 8
  %lbl_pages_0 = add i64 %lbl_bytes, 4095
  %lbl_pages_1 = udiv i64 %lbl_pages_0, 4096
  %lbl_pages_is0 = icmp eq i64 %lbl_pages_1, 0
  %lbl_pages = select i1 %lbl_pages_is0, i64 1, i64 %lbl_pages_1
  %lbl_buf = call ptr @hal_alloc_pages(i64 %lbl_pages, i64 0)
  %lbl_null = icmp eq ptr %lbl_buf, null
  br i1 %lbl_null, label %fail, label %init_labels_loop

init_labels_loop:
  %li = phi i64 [ 0, %alloc_labels ], [ %li_next, %init_labels_body ]
  %li_cond = icmp slt i64 %li, %num_labels
  br i1 %li_cond, label %init_labels_body, label %alloc_relocs

init_labels_body:
  %lp = getelementptr i64, ptr %lbl_buf, i64 %li
  store i64 -1, ptr %lp, align 8
  %li_next = add i64 %li, 1
  br label %init_labels_loop

alloc_relocs:
  ; Allocate 16 pages = 65536 bytes => 2730 relocs (24 bytes each)
  %reloc_buf = call ptr @hal_alloc_pages(i64 16, i64 0)
  %reloc_null = icmp eq ptr %reloc_buf, null
  br i1 %reloc_null, label %fail, label %fill_struct

fill_struct:
  %cap = mul i64 %code_pages, 4096
  %f0 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  store ptr %code_base, ptr %f0, align 8
  %f1 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 1
  store i64 %cap, ptr %f1, align 8
  %f2 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 2
  store i64 0, ptr %f2, align 8
  %f3 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 3
  store i64 %arch, ptr %f3, align 8
  %f4 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 4
  store ptr %lbl_buf, ptr %f4, align 8
  %f5 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 5
  store i64 %num_labels, ptr %f5, align 8
  %f6 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 6
  store ptr %reloc_buf, ptr %f6, align 8
  %f7 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 7
  store i64 0, ptr %f7, align 8
  %f8 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 8
  store i64 2730, ptr %f8, align 8
  %f9 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 9
  store i64 1, ptr %f9, align 8
  ret ptr %jb

fail:
  ret ptr null
}

define void @jit_buf_begin_write(ptr %jb) {
entry:
  call void @hal_jit_write_protect(i64 0)
  %f9 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 9
  store i64 0, ptr %f9, align 8
  ret void
}

define void @jit_buf_end_write(ptr %jb) {
entry:
  call void @hal_jit_write_protect(i64 1)
  %f0 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %base = load ptr, ptr %f0, align 8
  %f2 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 2
  %cur = load i64, ptr %f2, align 8
  call void @hal_icache_invalidate(ptr %base, i64 %cur)
  %f9 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 9
  store i64 1, ptr %f9, align 8
  ret void
}

define i64 @jit_buf_cursor(ptr %jb) {
entry:
  %f2 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 2
  %cur = load i64, ptr %f2, align 8
  ret i64 %cur
}

define void @jit_buf_mark_overflow(ptr %jb) {
entry:
  %f9 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 9
  store i64 2, ptr %f9, align 8
  ret void
}

define i64 @jit_buf_overflowed(ptr %jb) {
entry:
  %f9 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 9
  %v = load i64, ptr %f9, align 8
  %ovf = icmp eq i64 %v, 2
  %res = zext i1 %ovf to i64
  ret i64 %res
}

define void @jit_buf_emit_u8(ptr %jb, i8 %val) {
entry:
  %f1 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 1
  %cap = load i64, ptr %f1, align 8
  %f2 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 2
  %cur = load i64, ptr %f2, align 8
  %next = add i64 %cur, 1
  %ok = icmp ule i64 %next, %cap
  br i1 %ok, label %do_write, label %overflow

do_write:
  %f0 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %base = load ptr, ptr %f0, align 8
  %dst = getelementptr i8, ptr %base, i64 %cur
  store i8 %val, ptr %dst, align 1
  store i64 %next, ptr %f2, align 8
  ret void

overflow:
  call void @jit_buf_mark_overflow(ptr %jb)
  ret void
}

define void @jit_buf_emit_u16(ptr %jb, i16 %val) {
entry:
  %b0 = trunc i16 %val to i8
  %s1 = lshr i16 %val, 8
  %b1 = trunc i16 %s1 to i8
  call void @jit_buf_emit_u8(ptr %jb, i8 %b0)
  call void @jit_buf_emit_u8(ptr %jb, i8 %b1)
  ret void
}

define void @jit_buf_emit_u32(ptr %jb, i32 %val) {
entry:
  %f1 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 1
  %cap = load i64, ptr %f1, align 8
  %f2 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 2
  %cur = load i64, ptr %f2, align 8
  %next = add i64 %cur, 4
  %ok = icmp ule i64 %next, %cap
  br i1 %ok, label %do_write, label %overflow

do_write:
  %f0 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %base = load ptr, ptr %f0, align 8
  %dst = getelementptr i8, ptr %base, i64 %cur
  store i32 %val, ptr %dst, align 1
  store i64 %next, ptr %f2, align 8
  ret void

overflow:
  call void @jit_buf_mark_overflow(ptr %jb)
  ret void
}

define void @jit_buf_emit_u64(ptr %jb, i64 %val) {
entry:
  %f1 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 1
  %cap = load i64, ptr %f1, align 8
  %f2 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 2
  %cur = load i64, ptr %f2, align 8
  %next = add i64 %cur, 8
  %ok = icmp ule i64 %next, %cap
  br i1 %ok, label %do_write, label %overflow

do_write:
  %f0 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %base = load ptr, ptr %f0, align 8
  %dst = getelementptr i8, ptr %base, i64 %cur
  store i64 %val, ptr %dst, align 1
  store i64 %next, ptr %f2, align 8
  ret void

overflow:
  call void @jit_buf_mark_overflow(ptr %jb)
  ret void
}

define void @jit_buf_set_label(ptr %jb, i64 %label) {
entry:
  %f5 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 5
  %num_lbl = load i64, ptr %f5, align 8
  %in_bounds = icmp ult i64 %label, %num_lbl
  br i1 %in_bounds, label %do_set, label %done

do_set:
  %f2 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 2
  %cur = load i64, ptr %f2, align 8
  %f4 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 4
  %lbls = load ptr, ptr %f4, align 8
  %slot = getelementptr i64, ptr %lbls, i64 %label
  store i64 %cur, ptr %slot, align 8
  br label %done

done:
  ret void
}

define void @jit_buf_add_reloc(ptr %jb, i64 %patch_off, i64 %target_label, i64 %kind) {
entry:
  %f7 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 7
  %n = load i64, ptr %f7, align 8
  %f8 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 8
  %cap = load i64, ptr %f8, align 8
  %ok = icmp ult i64 %n, %cap
  br i1 %ok, label %do_add, label %overflow

do_add:
  %f6 = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 6
  %relocs = load ptr, ptr %f6, align 8
  %r = getelementptr %struct.JitReloc, ptr %relocs, i64 %n
  %r0 = getelementptr %struct.JitReloc, ptr %r, i64 0, i32 0
  store i64 %patch_off, ptr %r0, align 8
  %r1 = getelementptr %struct.JitReloc, ptr %r, i64 0, i32 1
  store i64 %target_label, ptr %r1, align 8
  %r2 = getelementptr %struct.JitReloc, ptr %r, i64 0, i32 2
  store i64 %kind, ptr %r2, align 8
  %n1 = add i64 %n, 1
  store i64 %n1, ptr %f7, align 8
  ret void

overflow:
  call void @jit_buf_mark_overflow(ptr %jb)
  ret void
}

; -----------------------------------------------------------------------------
; OTP 28 BEAM Compact Term Operand Decoder
; -----------------------------------------------------------------------------
; Reads a raw tagged number (tag 0..7 + word value). Returns 0 on ok, -1 on EOF.

define i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %out_tag, ptr %out_val) {
entry:
  %pos = load i64, ptr %pos_ptr, align 8
  %eof = icmp uge i64 %pos, %code_len
  br i1 %eof, label %err, label %read_b0

read_b0:
  %p0 = getelementptr i8, ptr %code, i64 %pos
  %b0_8 = load i8, ptr %p0, align 1
  %b0 = zext i8 %b0_8 to i64
  %pos1 = add i64 %pos, 1
  store i64 %pos1, ptr %pos_ptr, align 8
  %tag = and i64 %b0, 7
  store i64 %tag, ptr %out_tag, align 8

  %bit3 = and i64 %b0, 8
  %is_small = icmp eq i64 %bit3, 0
  br i1 %is_small, label %case_small, label %check_med

case_small:
  %v_small = lshr i64 %b0, 4
  store i64 %v_small, ptr %out_val, align 8
  ret i64 0

check_med:
  %bit4 = and i64 %b0, 16
  %is_med = icmp eq i64 %bit4, 0
  br i1 %is_med, label %case_med, label %case_large

case_med:
  %eof2 = icmp uge i64 %pos1, %code_len
  br i1 %eof2, label %err, label %read_b1

read_b1:
  %p1 = getelementptr i8, ptr %code, i64 %pos1
  %b1_8 = load i8, ptr %p1, align 1
  %b1 = zext i8 %b1_8 to i64
  %pos2 = add i64 %pos1, 1
  store i64 %pos2, ptr %pos_ptr, align 8
  %hi = lshr i64 %b0, 5
  %hi8 = shl i64 %hi, 8
  %v_med = or i64 %hi8, %b1
  store i64 %v_med, ptr %out_val, align 8
  ret i64 0

case_large:
  %len_code = lshr i64 %b0, 5
  %is_ext_len = icmp eq i64 %len_code, 7
  br i1 %is_ext_len, label %read_ext_len, label %short_len

short_len:
  %cnt_short = add i64 %len_code, 2
  br label %read_bytes_entry

read_ext_len:
  %ext_tag = alloca i64, align 8
  %ext_val = alloca i64, align 8
  %rc_ext = call i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %ext_tag, ptr %ext_val)
  %ext_bad = icmp ne i64 %rc_ext, 0
  br i1 %ext_bad, label %err, label %got_ext_len

got_ext_len:
  %ev = load i64, ptr %ext_val, align 8
  %cnt_ext = add i64 %ev, 9
  br label %read_bytes_entry

read_bytes_entry:
  %count = phi i64 [ %cnt_short, %short_len ], [ %cnt_ext, %got_ext_len ]
  %cur_pos = load i64, ptr %pos_ptr, align 8
  %end_pos = add i64 %cur_pos, %count
  %eof3 = icmp ugt i64 %end_pos, %code_len
  br i1 %eof3, label %err, label %unpack_check

unpack_check:
  %fits_word = icmp ule i64 %count, 8
  br i1 %fits_word, label %unpack_loop, label %skip_bignum

unpack_loop:
  %bi = phi i64 [ 0, %unpack_check ], [ %bi_next, %unpack_body ]
  %acc = phi i64 [ 0, %unpack_check ], [ %acc_next, %unpack_body ]
  %bcond = icmp ult i64 %bi, %count
  br i1 %bcond, label %unpack_body, label %unpack_done

unpack_body:
  %bp_idx = add i64 %cur_pos, %bi
  %bp = getelementptr i8, ptr %code, i64 %bp_idx
  %bv8 = load i8, ptr %bp, align 1
  %bv = zext i8 %bv8 to i64
  %acc_sh = shl i64 %acc, 8
  %acc_next = or i64 %acc_sh, %bv
  %bi_next = add i64 %bi, 1
  br label %unpack_loop

unpack_done:
  store i64 %end_pos, ptr %pos_ptr, align 8
  ; Sign-extend if tag == TAG_i (1)
  %is_int = icmp eq i64 %tag, 1
  br i1 %is_int, label %sign_ext, label %store_res

sign_ext:
  %rem_bytes = sub i64 8, %count
  %shift_bits = mul i64 %rem_bytes, 8
  %shl_v = shl i64 %acc, %shift_bits
  %sext_v = ashr i64 %shl_v, %shift_bits
  ; Verify 60-bit signed small-int range: (sext_v << 4) >> 4 == sext_v
  %chk_shl = shl i64 %sext_v, 4
  %chk_sar = ashr i64 %chk_shl, 4
  %fits_small = icmp eq i64 %chk_sar, %sext_v
  br i1 %fits_small, label %store_sext, label %err

store_sext:
  store i64 %sext_v, ptr %out_val, align 8
  ret i64 0

store_res:
  store i64 %acc, ptr %out_val, align 8
  ret i64 0

skip_bignum:
  ; Inline bignum literal (> 8 bytes) cannot be represented as 60-bit small int -> abort JIT
  store i64 %end_pos, ptr %pos_ptr, align 8
  store i64 0, ptr %out_val, align 8
  ret i64 -1

err:
  ret i64 -1
}

; High-level operand decoder handling OTP 28 extended TAG_z (7):
;   z=1: list (tag=10, val=count)
;   z=2: float reg (tag=9, val=idx)
;   z=3: alloc_list (tag=0, val=total_heap_words)
;   z=4: literal (tag=8, val=lit_idx)
;   z=5: typed register -> decodes inner x/y reg, skips type index u
define i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %out_op) {
entry:
  %t = alloca i64, align 8
  %v = alloca i64, align 8
  %rc = call i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %t, ptr %v)
  %bad = icmp ne i64 %rc, 0
  br i1 %bad, label %err, label %check_z

check_z:
  %tag = load i64, ptr %t, align 8
  %val = load i64, ptr %v, align 8
  %is_z = icmp eq i64 %tag, 7
  br i1 %is_z, label %handle_z, label %store_normal

store_normal:
  %p0 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 0
  store i64 %tag, ptr %p0, align 8
  %p1 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 1
  store i64 %val, ptr %p1, align 8
  ret i64 0

handle_z:
  switch i64 %val, label %err [
    i64 1, label %z_list
    i64 2, label %z_freg
    i64 3, label %z_alloc_list
    i64 4, label %z_literal
    i64 5, label %z_typed_reg
  ]

z_list:
  %lt = alloca i64, align 8
  %lv = alloca i64, align 8
  %rc_l = call i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %lt, ptr %lv)
  %bad_l = icmp ne i64 %rc_l, 0
  br i1 %bad_l, label %err, label %z_list_ok

z_list_ok:
  %lcnt = load i64, ptr %lv, align 8
  %lp0 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 0
  store i64 10, ptr %lp0, align 8
  %lp1 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 1
  store i64 %lcnt, ptr %lp1, align 8
  ret i64 0

z_freg:
  %ft = alloca i64, align 8
  %fv = alloca i64, align 8
  %rc_f = call i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %ft, ptr %fv)
  %bad_f = icmp ne i64 %rc_f, 0
  br i1 %bad_f, label %err, label %z_freg_ok

z_freg_ok:
  %fidx = load i64, ptr %fv, align 8
  %fp0 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 0
  store i64 9, ptr %fp0, align 8
  %fp1 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 1
  store i64 %fidx, ptr %fp1, align 8
  ret i64 0

z_alloc_list:
  %at = alloca i64, align 8
  %av = alloca i64, align 8
  %rc_a = call i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %at, ptr %av)
  %bad_a = icmp ne i64 %rc_a, 0
  br i1 %bad_a, label %err, label %z_alloc_loop_entry

z_alloc_loop_entry:
  %acnt = load i64, ptr %av, align 8
  %et = alloca i64, align 8
  %ev = alloca i64, align 8
  %vt = alloca i64, align 8
  %vv = alloca i64, align 8
  br label %z_alloc_loop

z_alloc_loop:
  %ai = phi i64 [ 0, %z_alloc_loop_entry ], [ %ai_next, %z_alloc_next ]
  %words = phi i64 [ 0, %z_alloc_loop_entry ], [ %words_next, %z_alloc_next ]
  %acond = icmp ult i64 %ai, %acnt
  br i1 %acond, label %z_alloc_body, label %z_alloc_done

z_alloc_body:
  %rc_e1 = call i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %et, ptr %ev)
  %rc_e2 = call i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %vt, ptr %vv)
  %e_bad = or i64 %rc_e1, %rc_e2
  %e_err = icmp ne i64 %e_bad, 0
  br i1 %e_err, label %err, label %z_alloc_next

z_alloc_next:
  %kind_w = load i64, ptr %ev, align 8
  %val_w = load i64, ptr %vv, align 8
  ; type 0 = heap words, type 1 = floats (2 words each), type 2 = funs (4 words each)
  %is_w0 = icmp eq i64 %kind_w, 0
  %is_w1 = icmp eq i64 %kind_w, 1
  %w1 = shl i64 %val_w, 1
  %w2 = shl i64 %val_w, 2
  %add_tmp = select i1 %is_w1, i64 %w1, i64 %w2
  %add_w = select i1 %is_w0, i64 %val_w, i64 %add_tmp
  %words_next = add i64 %words, %add_w
  %ai_next = add i64 %ai, 1
  br label %z_alloc_loop

z_alloc_done:
  %ap0 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 0
  store i64 0, ptr %ap0, align 8
  %ap1 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 1
  store i64 %words, ptr %ap1, align 8
  ret i64 0

z_literal:
  %qt = alloca i64, align 8
  %qv = alloca i64, align 8
  %rc_q = call i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %qt, ptr %qv)
  %bad_q = icmp ne i64 %rc_q, 0
  br i1 %bad_q, label %err, label %z_lit_ok

z_lit_ok:
  %qidx = load i64, ptr %qv, align 8
  %qp0 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 0
  store i64 8, ptr %qp0, align 8
  %qp1 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 1
  store i64 %qidx, ptr %qp1, align 8
  ret i64 0

z_typed_reg:
  %rt = alloca i64, align 8
  %rv = alloca i64, align 8
  %tt = alloca i64, align 8
  %tv = alloca i64, align 8
  %rc_r1 = call i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %rt, ptr %rv)
  %rc_r2 = call i64 @jit_read_raw_tagged(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %tt, ptr %tv)
  %r_bad = or i64 %rc_r1, %rc_r2
  %r_err = icmp ne i64 %r_bad, 0
  br i1 %r_err, label %err, label %z_typed_ok

z_typed_ok:
  %rtag = load i64, ptr %rt, align 8
  %rval = load i64, ptr %rv, align 8
  %rp0 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 0
  store i64 %rtag, ptr %rp0, align 8
  %rp1 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 1
  store i64 %rval, ptr %rp1, align 8
  ret i64 0

err:
  %ep0 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 0
  store i64 -1, ptr %ep0, align 8
  %ep1 = getelementptr %struct.BeamOp, ptr %out_op, i64 0, i32 1
  store i64 0, ptr %ep1, align 8
  ret i64 -1
}

; -----------------------------------------------------------------------------
; Shared Runtime Helpers Invoked From Native JIT Machine Code
; -----------------------------------------------------------------------------

; Resolve %struct.Import[import_idx] dynamically via @beam_find_export so live
; hot code reload (code:load_binary/3) immediately dispatches to the newest version!
define ptr @jit_helper_resolve_import(ptr %mod, i64 %import_idx) {
entry:
  %nimp_p = getelementptr %struct.Module, ptr %mod, i64 0, i32 5
  %nimp = load i64, ptr %nimp_p, align 8
  %in_b = icmp ult i64 %import_idx, %nimp
  br i1 %in_b, label %do_lookup, label %ret_null

do_lookup:
  %imps_ptr = getelementptr %struct.Module, ptr %mod, i64 0, i32 6
  %imps = load ptr, ptr %imps_ptr, align 8
  %imp = getelementptr %struct.Import, ptr %imps, i64 %import_idx
  %m_ptr = getelementptr %struct.Import, ptr %imp, i64 0, i32 0
  %f_ptr = getelementptr %struct.Import, ptr %imp, i64 0, i32 1
  %a_ptr = getelementptr %struct.Import, ptr %imp, i64 0, i32 2
  %m = load i64, ptr %m_ptr, align 8
  %f = load i64, ptr %f_ptr, align 8
  %a = load i64, ptr %a_ptr, align 8
  %exp = call ptr @beam_find_export(i64 %m, i64 %f, i64 %a)
  ret ptr %exp

ret_null:
  ret ptr null
}

; Call a BIF via import table index.
; Arguments are already placed in proc->xregs[0..arity-1].
; Returns the result Eterm (or 0 = THE_NON_VALUE on exception).
define i64 @jit_helper_call_bif(ptr %proc, ptr %mod, i64 %import_idx, i64 %arity) {
entry:
  %nimp_p = getelementptr %struct.Module, ptr %mod, i64 0, i32 5
  %nimp = load i64, ptr %nimp_p, align 8
  %in_b = icmp ult i64 %import_idx, %nimp
  br i1 %in_b, label %do_call, label %ret_err

do_call:
  %imps_ptr = getelementptr %struct.Module, ptr %mod, i64 0, i32 6
  %imps = load ptr, ptr %imps_ptr, align 8
  %imp = getelementptr %struct.Import, ptr %imps, i64 %import_idx
  %m_ptr = getelementptr %struct.Import, ptr %imp, i64 0, i32 0
  %f_ptr = getelementptr %struct.Import, ptr %imp, i64 0, i32 1
  %m = load i64, ptr %m_ptr, align 8
  %f = load i64, ptr %f_ptr, align 8
  %res = call i64 @bif_dispatch(ptr %proc, i64 %m, i64 %f, i64 %arity)
  ret i64 %res

ret_err:
  ret i64 0
}

; Call a 1-arg BIF with explicit arg without clobbering proc->xregs[0]
define i64 @jit_helper_bif1_args(ptr %proc, ptr %mod, i64 %import_idx, i64 %a0) {
entry:
  %x0_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  %saved_x0 = load i64, ptr %x0_ptr, align 8
  store i64 %a0, ptr %x0_ptr, align 8
  %res = call i64 @jit_helper_call_bif(ptr %proc, ptr %mod, i64 %import_idx, i64 1)
  store i64 %saved_x0, ptr %x0_ptr, align 8
  ret i64 %res
}

; Call a 2-arg BIF with explicit args without clobbering proc->xregs[0..1]
define i64 @jit_helper_bif2_args(ptr %proc, ptr %mod, i64 %import_idx, i64 %a0, i64 %a1) {
entry:
  %x0_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  %x1_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 1
  %saved_x0 = load i64, ptr %x0_ptr, align 8
  %saved_x1 = load i64, ptr %x1_ptr, align 8
  store i64 %a0, ptr %x0_ptr, align 8
  store i64 %a1, ptr %x1_ptr, align 8
  %res = call i64 @jit_helper_call_bif(ptr %proc, ptr %mod, i64 %import_idx, i64 2)
  store i64 %saved_x0, ptr %x0_ptr, align 8
  store i64 %saved_x1, ptr %x1_ptr, align 8
  ret i64 %res
}

; Returns 1 if proc->cp or any slot in [proc->stop, proc->hend) points into mod->jit_buf
define internal i64 @jit_stack_has_jit_cp(ptr %proc, ptr %mod) {
entry:
  %cp_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 12
  %cp = load ptr, ptr %cp_p, align 8
  %cp_j = call i64 @jit_is_jit_ptr(ptr %mod, ptr %cp)
  %cp_is_j = icmp ne i64 %cp_j, 0
  br i1 %cp_is_j, label %ret_one, label %scan_init

scan_init:
  %st_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 6
  %he_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 7
  %st = load ptr, ptr %st_p, align 8
  %he = load ptr, ptr %he_p, align 8
  %st_ok = icmp ne ptr %st, null
  %he_ok = icmp ne ptr %he, null
  %both_ok = and i1 %st_ok, %he_ok
  br i1 %both_ok, label %scan_loop, label %ret_zero

scan_loop:
  %cur = phi ptr [ %st, %scan_init ], [ %nxt, %scan_next ]
  %cnt = phi i64 [ 0, %scan_init ], [ %cnt_n, %scan_next ]
  %lt = icmp ult ptr %cur, %he
  %under_cap = icmp ult i64 %cnt, 65536
  %go = and i1 %lt, %under_cap
  br i1 %go, label %scan_body, label %ret_zero

scan_body:
  %w = load ptr, ptr %cur, align 8
  %wj = call i64 @jit_is_jit_ptr(ptr %mod, ptr %w)
  %w_is_j = icmp ne i64 %wj, 0
  br i1 %w_is_j, label %ret_one, label %scan_next

scan_next:
  %nxt = getelementptr ptr, ptr %cur, i64 1
  %cnt_n = add i64 %cnt, 1
  br label %scan_loop

ret_one:
  ret i64 1

ret_zero:
  ret i64 0
}

; Call an external MFA (call_ext / call_ext_only / call_ext_last).
; %ret_bc_ip is the bytecode pointer right after call_ext in caller's module (or null for tail calls).
; Returns: 0 = returned normally (result in xregs[0], continue in JIT),
;          1 = YIELD, 2 = WAIT, 3 = EXIT/exception (caller exits JIT immediately with rc-1).
define i64 @jit_helper_call_ext(ptr %proc, ptr %mod, i64 %import_idx, i64 %arity, ptr %ret_bc_ip) {
entry:
  %nimp_p = getelementptr %struct.Module, ptr %mod, i64 0, i32 5
  %nimp = load i64, ptr %nimp_p, align 8
  %in_b = icmp ult i64 %import_idx, %nimp
  br i1 %in_b, label %load_imp, label %ret_exit

load_imp:
  %imps_ptr = getelementptr %struct.Module, ptr %mod, i64 0, i32 6
  %imps = load ptr, ptr %imps_ptr, align 8
  %imp = getelementptr %struct.Import, ptr %imps, i64 %import_idx
  %m_ptr = getelementptr %struct.Import, ptr %imp, i64 0, i32 0
  %f_ptr = getelementptr %struct.Import, ptr %imp, i64 0, i32 1
  %m = load i64, ptr %m_ptr, align 8
  %f = load i64, ptr %f_ptr, align 8

  %exp = call ptr @jit_helper_resolve_import(ptr %mod, i64 %import_idx)
  %no_exp = icmp eq ptr %exp, null
  br i1 %no_exp, label %try_bif, label %check_exp

try_bif:
  %bif_res = call i64 @bif_dispatch(ptr %proc, i64 %m, i64 %f, i64 %arity)
  %is_err = icmp eq i64 %bif_res, 0
  br i1 %is_err, label %ret_exit, label %store_bif_res

store_bif_res:
  %x0_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  store i64 %bif_res, ptr %x0_ptr, align 8
  ret i64 0

check_exp:
  ; First check if export has a native BIF
  %bp_ptr = getelementptr %struct.Export, ptr %exp, i64 0, i32 7
  %bp = load ptr, ptr %bp_ptr, align 8
  %has_bif = icmp ne ptr %bp, null
  br i1 %has_bif, label %try_bif, label %check_jit

check_jit:
  %cmod_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 14
  %saved_mod = load ptr, ptr %cmod_ptr, align 8
  %cp_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 12
  %saved_cp = load ptr, ptr %cp_ptr, align 8

  %emod_ptr = getelementptr %struct.Export, ptr %exp, i64 0, i32 4
  %emod = load ptr, ptr %emod_ptr, align 8
  store ptr %emod, ptr %cmod_ptr, align 8

  %jp_ptr = getelementptr %struct.Export, ptr %exp, i64 0, i32 6
  %jp = load ptr, ptr %jp_ptr, align 8
  %en = load i64, ptr @jit_enabled, align 8
  %can_jit = icmp ne ptr %jp, null
  %is_en = icmp ne i64 %en, 0
  %use_jit = and i1 %can_jit, %is_en
  br i1 %use_jit, label %run_ext_jit, label %run_ext_interp

run_ext_jit:
  store ptr null, ptr %cp_ptr, align 8
  br label %run_ext_jit_loop

run_ext_jit_loop:
  %rj_entry = phi ptr [ %jp, %run_ext_jit ], [ %rj_next_ip, %run_ext_jit_refill_go ]
  %rc_j = call i64 @jit_enter(ptr %proc, ptr %rj_entry)
  %is_norm_ret = icmp eq i64 %rc_j, 2
  br i1 %is_norm_ret, label %jit_norm_ret, label %run_ext_jit_chk_yield

run_ext_jit_chk_yield:
  %rj_is_yield = icmp eq i64 %rc_j, 0
  br i1 %rj_is_yield, label %run_ext_jit_refill, label %propagate_status

run_ext_jit_refill:
  %rj_st_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 1
  %rj_st = load atomic i64, ptr %rj_st_p acquire, align 8
  %rj_killed = icmp eq i64 %rj_st, 4
  br i1 %rj_killed, label %ret_exit, label %run_ext_jit_refill_go

run_ext_jit_refill_go:
  %rj_fc_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 2
  store i64 4000, ptr %rj_fc_p, align 8
  %rj_ip_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 13
  %rj_next_ip = load ptr, ptr %rj_ip_p, align 8
  br label %run_ext_jit_loop

jit_norm_ret:
  store ptr %saved_mod, ptr %cmod_ptr, align 8
  store ptr %saved_cp, ptr %cp_ptr, align 8
  %exc_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 16
  %exc = load i64, ptr %exc_ptr, align 8
  %has_exc = icmp ne i64 %exc, 0
  br i1 %has_exc, label %ret_exit, label %ret_ok

run_ext_interp:
  %code_ptr_field = getelementptr %struct.Export, ptr %exp, i64 0, i32 5
  %code_ip = load ptr, ptr %code_ptr_field, align 8
  %ip_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 13
  store ptr %code_ip, ptr %ip_ptr, align 8
  ; Non-tail call_ext (%ret_bc_ip != null): hand off with proc->cp = %ret_bc_ip
  %has_ret_bc = icmp ne ptr %ret_bc_ip, null
  br i1 %has_ret_bc, label %ext_interp_nontail, label %ext_interp_tail

ext_interp_nontail:
  ; Check if caller has any native JIT return address on its BEAM stack!
  ; If YES: run interpreted callee as a nested sub-call (cp = null, looping on YIELD)
  ; and return to JIT so the interpreter never pops a native JIT CP from the BEAM stack.
  ; If NO (e.g. top-level Endpoint:start/0 -> Supervisor:start_link/0): hand off with
  ; proc->cp = %ret_bc_ip so WAIT/YIELD resumes cleanly in the interpreter!
  %has_jcp = call i64 @jit_stack_has_jit_cp(ptr %proc, ptr %mod)
  %must_nest = icmp ne i64 %has_jcp, 0
  br i1 %must_nest, label %ext_interp_nested_start, label %ext_interp_handoff

ext_interp_handoff:
  store ptr %ret_bc_ip, ptr %cp_ptr, align 8
  %rc_nt = call i64 @beam_interp_fallback(ptr %proc)
  %ret_nt = add i64 %rc_nt, 1
  ret i64 %ret_nt

ext_interp_nested_start:
  store ptr null, ptr %cp_ptr, align 8
  br label %ext_interp_nested_loop

ext_interp_nested_loop:
  %rc_ns = call i64 @beam_interp_fallback(ptr %proc)
  %ns_done = icmp eq i64 %rc_ns, 2
  br i1 %ns_done, label %jit_norm_ret, label %ext_interp_nested_chk_yield

ext_interp_nested_chk_yield:
  %ns_yield = icmp eq i64 %rc_ns, 0
  br i1 %ns_yield, label %ext_interp_nested_refill, label %ext_interp_nested_prop

ext_interp_nested_refill:
  %ns_st_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 1
  %ns_st = load atomic i64, ptr %ns_st_p acquire, align 8
  %ns_killed = icmp eq i64 %ns_st, 4
  br i1 %ns_killed, label %ret_exit, label %ext_interp_nested_refill_go

ext_interp_nested_refill_go:
  %fc_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 2
  store i64 4000, ptr %fc_p, align 8
  br label %ext_interp_nested_loop

ext_interp_nested_prop:
  %ret_ns = add i64 %rc_ns, 1
  ret i64 %ret_ns

ext_interp_tail:
  ; Tail call_ext_only / call_ext_last:
  ; If saved_cp is a native JIT address in caller's module, run callee with cp=null
  ; and on normal return restore saved_cp & return 0 so JIT executes beam_return!
  ; Otherwise (saved_cp is null or an interpreted bytecode CP), PRESERVE proc->cp!
  %cp_is_jit = call i64 @jit_is_jit_ptr(ptr %mod, ptr %saved_cp)
  %cp_jit_bool = icmp ne i64 %cp_is_jit, 0
  br i1 %cp_jit_bool, label %ext_interp_tail_jitcp, label %ext_interp_tail_bccp

ext_interp_tail_bccp:
  %rc_tb = call i64 @beam_interp_fallback(ptr %proc)
  %ret_tb = add i64 %rc_tb, 1
  ret i64 %ret_tb

ext_interp_tail_jitcp:
  store ptr null, ptr %cp_ptr, align 8
  br label %ext_interp_tail_jitcp_loop

ext_interp_tail_jitcp_loop:
  %rc_tj = call i64 @beam_interp_fallback(ptr %proc)
  %tj_norm = icmp eq i64 %rc_tj, 2
  br i1 %tj_norm, label %jit_norm_ret, label %ext_interp_tail_jitcp_chk_y

ext_interp_tail_jitcp_chk_y:
  %tj_yield = icmp eq i64 %rc_tj, 0
  br i1 %tj_yield, label %ext_interp_tail_jitcp_refill, label %ext_interp_tail_jitcp_prop

ext_interp_tail_jitcp_refill:
  %tj_st_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 1
  %tj_st = load atomic i64, ptr %tj_st_p acquire, align 8
  %tj_killed = icmp eq i64 %tj_st, 4
  br i1 %tj_killed, label %ret_exit, label %ext_interp_tail_jitcp_refill_go

ext_interp_tail_jitcp_refill_go:
  %tj_fc_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 2
  store i64 4000, ptr %tj_fc_p, align 8
  br label %ext_interp_tail_jitcp_loop

ext_interp_tail_jitcp_prop:
  %ret_tj = add i64 %rc_tj, 1
  ret i64 %ret_tj

ret_ok:
  ret i64 0

propagate_status:
  ; 0=YIELD -> 1, 1=WAIT -> 2
  %is_yield = icmp eq i64 %rc_j, 0
  %mapped = select i1 %is_yield, i64 1, i64 2
  ret i64 %mapped

ret_exit:
  ret i64 3
}

; Heap-check & GC trigger from JIT code
define i64 @jit_helper_gc_check(ptr %proc, i64 %need_words, i64 %live_x) {
entry:
  %htop_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 5
  %stop_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 6
  %htop = load ptr, ptr %htop_ptr, align 8
  %stop = load ptr, ptr %stop_ptr, align 8
  %h_int = ptrtoint ptr %htop to i64
  %s_int = ptrtoint ptr %stop to i64
  %avail_bytes = sub i64 %s_int, %h_int
  %need_bytes = mul i64 %need_words, 8
  %enough = icmp sge i64 %avail_bytes, %need_bytes
  br i1 %enough, label %ok, label %do_gc

do_gc:
  %rc = call i64 @gc_collect(ptr %proc, i64 %need_words, i64 %live_x)
  ret i64 %rc

ok:
  ret i64 0
}

; Allocate a cons cell [hd | tl] and return tagged TAG_PRIMARY_LIST (ptr | 1)
define i64 @jit_helper_alloc_cons(ptr %proc, i64 %hd, i64 %tl) {
entry:
  %cell = call ptr @heap_alloc(ptr %proc, i64 2)
  %p0 = getelementptr i64, ptr %cell, i64 0
  store i64 %hd, ptr %p0, align 8
  %p1 = getelementptr i64, ptr %cell, i64 1
  store i64 %tl, ptr %p1, align 8
  %c_int = ptrtoint ptr %cell to i64
  %tagged = or i64 %c_int, 1
  ret i64 %tagged
}

; Allocate a tuple of arity N on heap, initialize header word, return ptr (untagged)
; Caller writes elements at [ret + 8 .. ret + N*8] and tags with | 2.
define ptr @jit_helper_alloc_tuple_raw(ptr %proc, i64 %arity) {
entry:
  %words = add i64 %arity, 1
  %mem = call ptr @heap_alloc(ptr %proc, i64 %words)
  %hdr = shl i64 %arity, 6
  store i64 %hdr, ptr %mem, align 8
  ret ptr %mem
}

; Slow-path term comparison (returns -1, 0, +1)
define i64 @jit_helper_term_cmp(i64 %a, i64 %b) {
entry:
  %rc = call i64 @term_compare(i64 %a, i64 %b)
  ret i64 %rc
}

; Slow-path exact structural equality (=:= / =/=; returns 1 if exact-equal, 0 otherwise)
define i64 @jit_helper_term_eq_exact(i64 %a, i64 %b) {
entry:
  %rc = call i64 @term_eq_exact(i64 %a, i64 %b)
  ret i64 %rc
}

; Send message: X[0] ! X[1] -> X[0] = X[1]
define i64 @jit_helper_send(ptr %proc) {
entry:
  %x0_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  %x1_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 1
  %dest = load i64, ptr %x0_ptr, align 8
  %msg = load i64, ptr %x1_ptr, align 8
  %res = call i64 @proc_send(i64 %dest, i64 %msg)
  store i64 %res, ptr %x0_ptr, align 8
  ret i64 %res
}

; Interpreter fallback stub for non-JITted functions/labels
define i64 @jit_helper_interp_fallback(ptr %proc, ptr %mod, ptr %bytecode_ip) {
entry:
  %cmod_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 14
  store ptr %mod, ptr %cmod_ptr, align 8
  %ip_ptr = getelementptr %struct.Process, ptr %proc, i64 0, i32 13
  store ptr %bytecode_ip, ptr %ip_ptr, align 8
  %rc = call i64 @beam_interp_fallback(ptr %proc)
  ret i64 %rc
}

; Raise error:badarith on proc
define void @jit_helper_raise_badarith(ptr %proc) {
entry:
  %ec_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 16
  %er_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 17
  store i64 203, ptr %ec_p, align 8   ; 'error'
  store i64 395, ptr %er_p, align 8   ; 'badarith'
  ret void
}

; Box raw IEEE-754 double bits onto process heap and return tagged BOXED term (ptr | 2)
define i64 @jit_helper_box_float(ptr %proc, i64 %bits) {
entry:
  %mem = call ptr @heap_alloc(ptr %proc, i64 2)
  ; Header: arity=1, subtag=TAG_HEADER_FLOAT (0x18) => (1 << 6) | 0x18 = 88
  store i64 88, ptr %mem, align 8
  %vp = getelementptr i64, ptr %mem, i64 1
  store i64 %bits, ptr %vp, align 8
  %mi = ptrtoint ptr %mem to i64
  %tagged = or i64 %mi, 2
  ret i64 %tagged
}

; Slow-path fconv: converts small-int, boxed float, or boxed bignum into proc->fregs[fr_idx].
; Returns 1 on success, 0 on badarith (sets proc->exc_class/reason).
define i64 @jit_helper_fconv_slow(ptr %proc, i64 %term, i64 %fr_idx) {
entry:
  %fr_ok = icmp ult i64 %fr_idx, 16
  br i1 %fr_ok, label %chk_small, label %badarith

chk_small:
  %t4 = and i64 %term, 15
  %is_small = icmp eq i64 %t4, 15
  br i1 %is_small, label %do_small, label %chk_boxed

do_small:
  %sv = ashr i64 %term, 4
  %fd = sitofp i64 %sv to double
  %fp_s = getelementptr %struct.Process, ptr %proc, i64 0, i32 31, i64 %fr_idx
  store double %fd, ptr %fp_s, align 8
  ret i64 1

chk_boxed:
  %t2 = and i64 %term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %load_hdr, label %badarith

load_hdr:
  %raw = sub i64 %term, 2
  %hp = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %hp, align 8
  %subtag = and i64 %hdr, 63
  %is_flt = icmp eq i64 %subtag, 24   ; TAG_HEADER_FLOAT = 0x18
  br i1 %is_flt, label %do_float, label %chk_big

do_float:
  %dp = getelementptr double, ptr %hp, i64 1
  %dv = load double, ptr %dp, align 8
  %fp_f = getelementptr %struct.Process, ptr %proc, i64 0, i32 31, i64 %fr_idx
  store double %dv, ptr %fp_f, align 8
  ret i64 1

chk_big:
  %btag = and i64 %hdr, 59            ; 0x3B
  %is_big = icmp eq i64 %btag, 8      ; POS_BIG (0x08) or NEG_BIG (0x0C)
  br i1 %is_big, label %do_big_init, label %badarith

do_big_init:
  %nlimbs = lshr i64 %hdr, 6
  br label %big_loop

big_loop:
  %i = phi i64 [ %nlimbs, %do_big_init ], [ %i_dec, %big_step ]
  %acc = phi double [ 0.0, %do_big_init ], [ %acc_next, %big_step ]
  %more = icmp sgt i64 %i, 0
  br i1 %more, label %big_step, label %big_done

big_step:
  %i_dec = sub i64 %i, 1
  %lidx = add i64 %i_dec, 1
  %lp = getelementptr i64, ptr %hp, i64 %lidx
  %limb = load i64, ptr %lp, align 8
  %limb_d = uitofp i64 %limb to double
  %scaled = fmul double %acc, 0x43F0000000000000 ; 2^64
  %acc_next = fadd double %scaled, %limb_d
  br label %big_loop

big_done:
  %is_neg = icmp eq i64 %subtag, 12   ; TAG_HEADER_NEG_BIG = 0x0C
  %neg_acc = fneg double %acc
  %res_d = select i1 %is_neg, double %neg_acc, double %acc
  ; Check finite (not Inf/NaN)
  %rbits = bitcast double %res_d to i64
  %exp_bits = and i64 %rbits, 9218868437227405312 ; 0x7FF0000000000000
  %is_bad = icmp eq i64 %exp_bits, 9218868437227405312
  br i1 %is_bad, label %badarith, label %store_big

store_big:
  %fp_b = getelementptr %struct.Process, ptr %proc, i64 0, i32 31, i64 %fr_idx
  store double %res_d, ptr %fp_b, align 8
  ret i64 1

badarith:
  call void @jit_helper_raise_badarith(ptr %proc)
  ret i64 0
}

; Classify a 2-arg BIF import for fast-path inline small-int arithmetic:
; Returns: 1 = erlang:'+', 2 = erlang:'-', 3 = erlang:'*', 0 = other
define i64 @jit_classify_bif2(ptr %mod, i64 %import_idx) {
entry:
  %nimp_ptr = getelementptr %struct.Module, ptr %mod, i64 0, i32 5
  %nimp = load i64, ptr %nimp_ptr, align 8
  %ok = icmp ult i64 %import_idx, %nimp
  br i1 %ok, label %check_mod, label %ret_other

check_mod:
  %imps_ptr = getelementptr %struct.Module, ptr %mod, i64 0, i32 6
  %imps = load ptr, ptr %imps_ptr, align 8
  %imp = getelementptr %struct.Import, ptr %imps, i64 %import_idx
  %m_ptr = getelementptr %struct.Import, ptr %imp, i64 0, i32 0
  %m = load i64, ptr %m_ptr, align 8
  ; Pre-interned atom 'erlang' = (20 << 6) | 0x0B = 1291 (0x50B)
  %is_erl = icmp eq i64 %m, 1291
  br i1 %is_erl, label %check_fun, label %ret_other

check_fun:
  %f_ptr = getelementptr %struct.Import, ptr %imp, i64 0, i32 1
  %f = load i64, ptr %f_ptr, align 8
  %len_slot = alloca i64, align 8
  %name = call ptr @atom_name(i64 %f, ptr %len_slot)
  %is_null = icmp eq ptr %name, null
  br i1 %is_null, label %ret_other, label %check_len

check_len:
  %len = load i64, ptr %len_slot, align 8
  %is_1 = icmp eq i64 %len, 1
  br i1 %is_1, label %check_ch, label %ret_other

check_ch:
  %ch = load i8, ptr %name, align 1
  switch i8 %ch, label %ret_other [
    i8 43, label %ret_add   ; '+'
    i8 45, label %ret_sub   ; '-'
    i8 42, label %ret_mul   ; '*'
  ]

ret_add:
  ret i64 1

ret_sub:
  ret i64 2

ret_mul:
  ret i64 3

ret_other:
  ret i64 0
}
