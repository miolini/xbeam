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

%struct.FunEntry = type {
  i64, i64, i64, i64, i64, i64
}

%struct.Message = type {
  ptr,            ; 0 (+0)  next
  i64,            ; 1 (+8)  term
  ptr,            ; 2 (+16) heap_base
  i64             ; 3 (+24) heap_words
}

; -----------------------------------------------------------------------------
; External Declarations (HAL, Core, Backends)
; -----------------------------------------------------------------------------

declare ptr  @hal_alloc_pages(i64, i64)
declare void @hal_free_pages(ptr, i64)
declare ptr  @hal_alloc_jit_pages(i64)
declare void @hal_jit_write_protect(i64)
declare void @hal_icache_invalidate(ptr, i64)
declare i64  @atom_intern(ptr, i64)

@.jit_str_badmap = private unnamed_addr constant [6 x i8] c"badmap"
@.jit_str_badkey = private unnamed_addr constant [6 x i8] c"badkey"
@.jit_str_try_clause = private unnamed_addr constant [10 x i8] c"try_clause"
@.jit_str_apply = private unnamed_addr constant [5 x i8] c"apply"
@.jit_str_hibernate = private unnamed_addr constant [9 x i8] c"hibernate"

declare ptr  @atom_name(i64, ptr)
declare ptr  @beam_find_export(i64, i64, i64)
declare ptr  @beam_module_for_ip(ptr)
declare ptr  @heap_alloc(ptr, i64)
declare i64  @gc_collect(ptr, i64, i64)
declare i64  @gc_reclaim_copy(ptr, i64, i64)
declare i64  @beam_exec_slice(ptr)
declare i64  @beam_interp_fallback(ptr)
declare i64  @beam_interp_exec_one(ptr, ptr, ptr, ptr)
declare i64  @bif_dispatch(ptr, i64, i64, i64)
declare i64  @bif_is_native_override(i64, i64, i64)
declare i64  @nif_dispatch(ptr, i64, i64, i64, ptr)
declare i64  @term_compare(i64, i64)
declare i64  @term_eq_exact(i64, i64)
declare i64  @term_map_get(i64, i64, ptr)
declare i64  @term_map_put(ptr, i64, i64, i64)
declare i64  @beam_call_fun_sync(ptr, i64, i64, ptr)
declare i64  @hal_time_ns()
declare i64  @proc_send(i64, i64)
declare i64  @bif_send_impl(ptr, i64, i64)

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

; Per-PID JIT try/catch stack (indexed by ((pid >> 4) & 1023) * 16 + sp)
@jit_catch_sp      = internal global [1024 x i64] zeroinitializer, align 8
@jit_catch_stops   = internal global [16384 x ptr] zeroinitializer, align 8
@jit_catch_addrs   = internal global [16384 x ptr] zeroinitializer, align 8
@jit_catch_mods    = internal global [16384 x ptr] zeroinitializer, align 8
@jit_catch_legacy  = internal global [16384 x i64] zeroinitializer, align 8
@jit_catch_fromexc = internal global [1024 x i64] zeroinitializer, align 8
@jit_try_mods      = internal global [256 x ptr] zeroinitializer, align 8
@jit_try_mods_cnt  = internal global i64 0, align 8
@jit_cp_jit        = internal global [4096 x ptr] zeroinitializer, align 8
@jit_cp_bc         = internal global [4096 x ptr] zeroinitializer, align 8
@jit_cp_cnt        = internal global i64 0, align 8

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

define i64 @jit_register_try_mod(ptr %mod) {
entry:
  %c = atomicrmw add ptr @jit_try_mods_cnt, i64 1 monotonic, align 8
  %ok = icmp ult i64 %c, 256
  br i1 %ok, label %st, label %done
st:
  %p = getelementptr [256 x ptr], ptr @jit_try_mods, i64 0, i64 %c
  store ptr %mod, ptr %p, align 8
  br label %done
done:
  ret i64 0
}

define void @jit_register_cp_map(ptr %jit_cp, ptr %bc_cp) {
entry:
  %c = atomicrmw add ptr @jit_cp_cnt, i64 1 monotonic, align 8
  %ok = icmp ult i64 %c, 4096
  br i1 %ok, label %st, label %done
st:
  %jp = getelementptr [4096 x ptr], ptr @jit_cp_jit, i64 0, i64 %c
  %bp = getelementptr [4096 x ptr], ptr @jit_cp_bc, i64 0, i64 %c
  store ptr %jit_cp, ptr %jp, align 8
  store ptr %bc_cp, ptr %bp, align 8
  br label %done
done:
  ret void
}

define internal ptr @jit_lookup_bc_cp(ptr %jit_cp) {
entry:
  %cnt0 = load i64, ptr @jit_cp_cnt, align 8
  %cap = icmp ugt i64 %cnt0, 4096
  %cnt = select i1 %cap, i64 4096, i64 %cnt0
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %i1, %next ]
  %lt = icmp ult i64 %i, %cnt
  br i1 %lt, label %chk, label %no
chk:
  %jp = getelementptr [4096 x ptr], ptr @jit_cp_jit, i64 0, i64 %i
  %v = load ptr, ptr %jp, align 8
  %eq = icmp eq ptr %v, %jit_cp
  br i1 %eq, label %hit, label %next
hit:
  %bp = getelementptr [4096 x ptr], ptr @jit_cp_bc, i64 0, i64 %i
  %bc = load ptr, ptr %bp, align 8
  ret ptr %bc
next:
  %i1 = add i64 %i, 1
  br label %loop
no:
  ret ptr null
}

; Deoptimize all native JIT return addresses (from ANY JIT module) on [proc->stop, proc->hend)
; into BEAM bytecode CPs so the interpreter can resume and unwind cleanly after WAIT/YIELD!
define internal void @jit_deopt_stack_cps(ptr %proc, ptr %mod) {
entry:
  %st_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 6
  %he_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 7
  %st = load ptr, ptr %st_p, align 8
  %he = load ptr, ptr %he_p, align 8
  %st_ok = icmp ne ptr %st, null
  %he_ok = icmp ne ptr %he, null
  %both = and i1 %st_ok, %he_ok
  br i1 %both, label %loop, label %done
loop:
  %cur = phi ptr [ %st, %entry ], [ %nxt, %next ]
  %cnt = phi i64 [ 0, %entry ], [ %cnt1, %next ]
  %lt = icmp ult ptr %cur, %he
  %under = icmp ult i64 %cnt, 65536
  %go = and i1 %lt, %under
  br i1 %go, label %body, label %done
body:
  %w = load ptr, ptr %cur, align 8
  %wi = ptrtoint ptr %w to i64
  %pt = and i64 %wi, 3
  %is_cp = icmp eq i64 %pt, 0
  %nn = icmp ne i64 %wi, 0
  %chk = and i1 %is_cp, %nn
  br i1 %chk, label %translate, label %next
translate:
  %bc = call ptr @jit_lookup_bc_cp(ptr %w)
  %has_bc = icmp ne ptr %bc, null
  br i1 %has_bc, label %store_bc, label %next
store_bc:
  store ptr %bc, ptr %cur, align 8
  br label %next
next:
  %nxt = getelementptr ptr, ptr %cur, i64 1
  %cnt1 = add i64 %cnt, 1
  br label %loop
done:
  ret void
}

define internal i64 @jit_is_try_mod(ptr %mod) {
entry:
  %cnt0 = load i64, ptr @jit_try_mods_cnt, align 8
  %cap = icmp ugt i64 %cnt0, 256
  %cnt = select i1 %cap, i64 256, i64 %cnt0
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %i1, %next ]
  %lt = icmp ult i64 %i, %cnt
  br i1 %lt, label %chk, label %no
chk:
  %p = getelementptr [256 x ptr], ptr @jit_try_mods, i64 0, i64 %i
  %m = load ptr, ptr %p, align 8
  %eq = icmp eq ptr %m, %mod
  br i1 %eq, label %yes, label %next
next:
  %i1 = add i64 %i, 1
  br label %loop
yes:
  ret i64 1
no:
  ret i64 0
}

define internal ptr @jit_find_bc_for_entry(ptr %mod, ptr %jit_entry) {
entry:
  %mn = icmp eq ptr %mod, null
  br i1 %mn, label %no, label %init
init:
  %ne_p = getelementptr %struct.Module, ptr %mod, i64 0, i32 3
  %ne = load i64, ptr %ne_p, align 8
  %ex_p = getelementptr %struct.Module, ptr %mod, i64 0, i32 4
  %ex = load ptr, ptr %ex_p, align 8
  br label %loop
loop:
  %i = phi i64 [ 0, %init ], [ %i1, %next ]
  %lt = icmp ult i64 %i, %ne
  br i1 %lt, label %chk, label %no
chk:
  %e = getelementptr %struct.Export, ptr %ex, i64 %i
  %jp_p = getelementptr %struct.Export, ptr %e, i64 0, i32 6
  %jp = load ptr, ptr %jp_p, align 8
  %eq = icmp eq ptr %jp, %jit_entry
  br i1 %eq, label %hit, label %next
hit:
  %cp_p = getelementptr %struct.Export, ptr %e, i64 0, i32 5
  %cp = load ptr, ptr %cp_p, align 8
  ret ptr %cp
next:
  %i1 = add i64 %i, 1
  br label %loop
no:
  ret ptr null
}

define i64 @jit_enter(ptr %proc, ptr %native_entry) {
entry:
  %rc = call i64 @jit_enter_impl(ptr %proc, ptr %native_entry, ptr null)
  ret i64 %rc
}

define internal i64 @jit_enter_impl(ptr %proc, ptr %native_entry, ptr %expected_cp) {
entry:
  %is_null = icmp eq ptr %native_entry, null
  br i1 %is_null, label %fallback, label %chk_outer_interp_try

chk_outer_interp_try:
  %ot_cat_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 18
  %ot_cat = load i64, ptr %ot_cat_p, align 8
  %ot_has_cat = icmp sgt i64 %ot_cat, 0
  br i1 %ot_has_cat, label %chk_ot_sp, label %enter_loop

chk_ot_sp:
  %ot_pid_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 0
  %ot_pid = load i64, ptr %ot_pid_p, align 8
  %ot_sh = lshr i64 %ot_pid, 4
  %ot_idx = and i64 %ot_sh, 1023
  %ot_sp_p = getelementptr [1024 x i64], ptr @jit_catch_sp, i64 0, i64 %ot_idx
  %ot_sp = load i64, ptr %ot_sp_p, align 8
  %ot_outer = icmp sgt i64 %ot_cat, %ot_sp
  br i1 %ot_outer, label %chk_ot_mod, label %enter_loop

chk_ot_mod:
  %ot_cm_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 14
  %ot_cm = load ptr, ptr %ot_cm_p, align 8
  %ot_ist = call i64 @jit_is_try_mod(ptr %ot_cm)
  %ot_need_fb = icmp ne i64 %ot_ist, 0
  br i1 %ot_need_fb, label %ot_find_bc, label %enter_loop

ot_find_bc:
  %ot_bc = call ptr @jit_find_bc_for_entry(ptr %ot_cm, ptr %native_entry)
  %ot_has_bc = icmp ne ptr %ot_bc, null
  br i1 %ot_has_bc, label %ot_run_interp, label %enter_loop

ot_run_interp:
  %ot_ip_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 13
  store ptr %ot_bc, ptr %ot_ip_p, align 8
  %ot_rc = call i64 @beam_interp_fallback(ptr %proc)
  ret i64 %ot_rc

enter_loop:
  %cur_entry = phi ptr [ %native_entry, %chk_outer_interp_try ], [ %native_entry, %chk_ot_sp ], [ %native_entry, %chk_ot_mod ], [ %native_entry, %ot_find_bc ], [ %catch_handler, %do_catch_jump ]
  %cm_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 14
  %cm = load ptr, ptr %cm_p, align 8
  %is_jp = call i64 @jit_is_jit_ptr(ptr %cm, ptr %cur_entry)
  %ok_jp = icmp ne i64 %is_jp, 0
  br i1 %ok_jp, label %run_jit, label %fallback_interp

fallback_interp:
  %ip_fb_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 13
  store ptr %cur_entry, ptr %ip_fb_p, align 8
  %rc_fbi = call i64 @beam_interp_fallback(ptr %proc)
  ret i64 %rc_fbi

run_jit:
  ; Ensure current SMP thread has MAP_JIT pages in execute mode (Apple Silicon W^X)
  call void @hal_jit_write_protect(i64 1)
  %prev = atomicrmw add ptr @jit_entries_count, i64 1 monotonic, align 8
  %rc = call i64 %cur_entry(ptr %proc)
  ; rc == 3 means JIT function returned to an interpreted caller's bytecode CP in proc->cp
  %is_ret_interp = icmp eq i64 %rc, 3
  br i1 %is_ret_interp, label %ret_to_interp, label %chk_exc_unwind

chk_exc_unwind:
  %is_exit = icmp eq i64 %rc, 2
  br i1 %is_exit, label %try_catch_unwind, label %ret_rc

try_catch_unwind:
  %catch_handler = call ptr @jit_helper_catch_unwind(ptr %proc)
  %has_handler = icmp ne ptr %catch_handler, null
  br i1 %has_handler, label %do_catch_jump, label %ret_rc

do_catch_jump:
  br label %enter_loop

ret_to_interp:
  %cp_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 12
  %ret_ip = load ptr, ptr %cp_p, align 8
  %has_exp = icmp ne ptr %expected_cp, null
  %hit_exp = icmp eq ptr %ret_ip, %expected_cp
  %is_sub_ret = and i1 %has_exp, %hit_exp
  br i1 %is_sub_ret, label %ret_sub_done, label %do_ret_to_interp

ret_sub_done:
  ret i64 3

do_ret_to_interp:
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

; Returns 1 if proc->cp, any slot in [proc->stop, proc->hend) points into mod->jit_buf,
; or the process has an active JIT try/catch frame on @jit_catch_sp.
define internal i64 @jit_stack_has_jit_cp(ptr %proc, ptr %mod) {
entry:
  %pid_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 0
  %pid = load i64, ptr %pid_p, align 8
  %sh = lshr i64 %pid, 4
  %idx = and i64 %sh, 1023
  %csp_p = getelementptr [1024 x i64], ptr @jit_catch_sp, i64 0, i64 %idx
  %csp = load i64, ptr %csp_p, align 8
  %has_catch = icmp sgt i64 %csp, 0
  br i1 %has_catch, label %ret_one, label %chk_cp

chk_cp:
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
  %rc = call i64 @jit_helper_call_mfa(ptr %proc, ptr %mod, i64 %m, i64 %f, i64 %arity, ptr %ret_bc_ip)
  ret i64 %rc

ret_exit:
  ret i64 3
}

; Dynamic apply/apply_last helper (opcodes 112, 113): x[arity]=Mod, x[arity+1]=Fun
define i64 @jit_helper_apply(ptr %proc, ptr %mod, i64 %arity, ptr %ret_bc_ip) {
entry:
  %fidx = add i64 %arity, 1
  %mp = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 %arity
  %fp = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 %fidx
  %m = load i64, ptr %mp, align 8
  %f = load i64, ptr %fp, align 8
  %mt = and i64 %m, 63
  %ft = and i64 %f, 63
  %mok = icmp eq i64 %mt, 11
  %fok = icmp eq i64 %ft, 11
  %ok = and i1 %mok, %fok
  br i1 %ok, label %do_call, label %badarg

badarg:
  %ec_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 16
  %er_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 17
  store i64 203, ptr %ec_p, align 8 ; 'error'
  store i64 331, ptr %er_p, align 8 ; 'badarg'
  ret i64 3

do_call:
  %rc = call i64 @jit_helper_call_mfa(ptr %proc, ptr %mod, i64 %m, i64 %f, i64 %arity, ptr %ret_bc_ip)
  ret i64 %rc
}

define internal i1 @jit_streq(ptr %a, i64 %al, ptr %b, i64 %bl) {
entry:
  %eq_l = icmp eq i64 %al, %bl
  br i1 %eq_l, label %loop, label %ret_f
loop:
  %i = phi i64 [ 0, %entry ], [ %i1, %next ]
  %c = icmp slt i64 %i, %al
  br i1 %c, label %body, label %ret_t
body:
  %pa = getelementptr i8, ptr %a, i64 %i
  %pb = getelementptr i8, ptr %b, i64 %i
  %va = load i8, ptr %pa, align 1
  %vb = load i8, ptr %pb, align 1
  %eq = icmp eq i8 %va, %vb
  br i1 %eq, label %next, label %ret_f
next:
  %i1 = add i64 %i, 1
  br label %loop
ret_t:
  ret i1 true
ret_f:
  ret i1 false
}

define internal i64 @jit_helper_call_mfa(ptr %proc, ptr %mod, i64 %m, i64 %f, i64 %arity, ptr %ret_bc_ip) {
entry:
  ; 1. Intercept erlang:apply/2, erlang:apply/3, and erlang:hibernate/3
  %is_erl = icmp eq i64 %m, 1291
  %is_ar2 = icmp eq i64 %arity, 2
  %is_ar3 = icmp eq i64 %arity, 3
  %is_ar23 = or i1 %is_ar2, %is_ar3
  %chk_sp = and i1 %is_erl, %is_ar23
  br i1 %chk_sp, label %chk_sp_name, label %chk_nif

chk_sp_name:
  %sp_nl = alloca i64, align 8
  %sp_fn = call ptr @atom_name(i64 %f, ptr %sp_nl)
  %sp_fl = load i64, ptr %sp_nl, align 8
  %is_ap = call i1 @jit_streq(ptr %sp_fn, i64 %sp_fl, ptr @.jit_str_apply, i64 5)
  br i1 %is_ap, label %do_sp_apply, label %chk_sp_hib

do_sp_apply:
  br i1 %is_ar2, label %do_apply2, label %do_apply3

do_apply2:
  %a2_arr = alloca [16 x i64], align 8
  %a2_x0p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  %a2_x1p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 1
  %a2_fun = load i64, ptr %a2_x0p, align 8
  %a2_lst = load i64, ptr %a2_x1p, align 8
  br label %a2_uloop
a2_uloop:
  %a2_c = phi i64 [ %a2_lst, %do_apply2 ], [ %a2_tl, %a2_ustore ]
  %a2_n = phi i64 [ 0, %do_apply2 ], [ %a2_n1, %a2_ustore ]
  %a2_pt = and i64 %a2_c, 3
  %a2_isl = icmp eq i64 %a2_pt, 1
  br i1 %a2_isl, label %a2_ustep, label %a2_chk_nil
a2_ustep:
  %a2_la = and i64 %a2_c, -4
  %a2_lp = inttoptr i64 %a2_la to ptr
  %a2_hd = load i64, ptr %a2_lp, align 8
  %a2_tlp = getelementptr i64, ptr %a2_lp, i64 1
  %a2_tl = load i64, ptr %a2_tlp, align 8
  %a2_okn = icmp slt i64 %a2_n, 16
  br i1 %a2_okn, label %a2_ustore, label %sp_badarg
a2_ustore:
  %a2_dp = getelementptr [16 x i64], ptr %a2_arr, i64 0, i64 %a2_n
  store i64 %a2_hd, ptr %a2_dp, align 8
  %a2_n1 = add i64 %a2_n, 1
  br label %a2_uloop
a2_chk_nil:
  %a2_nil = icmp eq i64 %a2_c, 59
  br i1 %a2_nil, label %a2_cloop, label %sp_badarg
a2_cloop:
  %a2_i = phi i64 [ 0, %a2_chk_nil ], [ %a2_i1, %a2_cbody ]
  %a2_cc = icmp slt i64 %a2_i, %a2_n
  br i1 %a2_cc, label %a2_cbody, label %a2_call
a2_cbody:
  %a2_sp = getelementptr [16 x i64], ptr %a2_arr, i64 0, i64 %a2_i
  %a2_sv = load i64, ptr %a2_sp, align 8
  %a2_xp = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 %a2_i
  store i64 %a2_sv, ptr %a2_xp, align 8
  %a2_i1 = add i64 %a2_i, 1
  br label %a2_cloop
a2_call:
  %a2_r = call i64 @jit_helper_call_fun(ptr %proc, i64 %a2_fun, i64 %a2_n)
  %a2_exc = icmp eq i64 %a2_r, 0
  br i1 %a2_exc, label %ret_exit, label %ret_ok

do_apply3:
  %a3_arr = alloca [16 x i64], align 8
  %a3_x0p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  %a3_x1p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 1
  %a3_x2p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 2
  %a3_m = load i64, ptr %a3_x0p, align 8
  %a3_f = load i64, ptr %a3_x1p, align 8
  %a3_lst = load i64, ptr %a3_x2p, align 8
  %a3_mt = and i64 %a3_m, 63
  %a3_ft = and i64 %a3_f, 63
  %a3_mok = icmp eq i64 %a3_mt, 11
  %a3_fok = icmp eq i64 %a3_ft, 11
  %a3_mfok = and i1 %a3_mok, %a3_fok
  br i1 %a3_mfok, label %a3_uloop, label %sp_badarg
a3_uloop:
  %a3_c = phi i64 [ %a3_lst, %do_apply3 ], [ %a3_tl, %a3_ustore ]
  %a3_n = phi i64 [ 0, %do_apply3 ], [ %a3_n1, %a3_ustore ]
  %a3_pt = and i64 %a3_c, 3
  %a3_isl = icmp eq i64 %a3_pt, 1
  br i1 %a3_isl, label %a3_ustep, label %a3_chk_nil
a3_ustep:
  %a3_la = and i64 %a3_c, -4
  %a3_lp = inttoptr i64 %a3_la to ptr
  %a3_hd = load i64, ptr %a3_lp, align 8
  %a3_tlp = getelementptr i64, ptr %a3_lp, i64 1
  %a3_tl = load i64, ptr %a3_tlp, align 8
  %a3_okn = icmp slt i64 %a3_n, 16
  br i1 %a3_okn, label %a3_ustore, label %sp_badarg
a3_ustore:
  %a3_dp = getelementptr [16 x i64], ptr %a3_arr, i64 0, i64 %a3_n
  store i64 %a3_hd, ptr %a3_dp, align 8
  %a3_n1 = add i64 %a3_n, 1
  br label %a3_uloop
a3_chk_nil:
  %a3_nil = icmp eq i64 %a3_c, 59
  br i1 %a3_nil, label %a3_cloop, label %sp_badarg
a3_cloop:
  %a3_i = phi i64 [ 0, %a3_chk_nil ], [ %a3_i1, %a3_cbody ]
  %a3_cc = icmp slt i64 %a3_i, %a3_n
  br i1 %a3_cc, label %a3_cbody, label %a3_call
a3_cbody:
  %a3_sp = getelementptr [16 x i64], ptr %a3_arr, i64 0, i64 %a3_i
  %a3_sv = load i64, ptr %a3_sp, align 8
  %a3_xp = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 %a3_i
  store i64 %a3_sv, ptr %a3_xp, align 8
  %a3_i1 = add i64 %a3_i, 1
  br label %a3_cloop
a3_call:
  %a3_rc = call i64 @jit_helper_call_mfa(ptr %proc, ptr %mod, i64 %a3_m, i64 %a3_f, i64 %a3_n, ptr %ret_bc_ip)
  ret i64 %a3_rc

chk_sp_hib:
  %is_hib = call i1 @jit_streq(ptr %sp_fn, i64 %sp_fl, ptr @.jit_str_hibernate, i64 9)
  %hib_ok = and i1 %is_hib, %is_ar3
  br i1 %hib_ok, label %do_hib3, label %chk_nif

do_hib3:
  %hb_x0p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  %hb_x1p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 1
  %hb_x2p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 2
  %hb_m = load i64, ptr %hb_x0p, align 8
  %hb_f = load i64, ptr %hb_x1p, align 8
  %hb_lst = load i64, ptr %hb_x2p, align 8
  %hb_mt = and i64 %hb_m, 63
  %hb_ft = and i64 %hb_f, 63
  %hb_mok = icmp eq i64 %hb_mt, 11
  %hb_fok = icmp eq i64 %hb_ft, 11
  %hb_mfok = and i1 %hb_mok, %hb_fok
  br i1 %hb_mfok, label %hb_uloop, label %sp_badarg
hb_uloop:
  %hb_c = phi i64 [ %hb_lst, %do_hib3 ], [ %hb_tl, %hb_ubody ]
  %hb_n = phi i64 [ 0, %do_hib3 ], [ %hb_n1, %hb_ubody ]
  %hb_pt = and i64 %hb_c, 3
  %hb_isl = icmp eq i64 %hb_pt, 1
  %hb_rm = icmp slt i64 %hb_n, 255
  %hb_go = and i1 %hb_isl, %hb_rm
  br i1 %hb_go, label %hb_ubody, label %hb_uchk
hb_ubody:
  %hb_la = and i64 %hb_c, -4
  %hb_lp = inttoptr i64 %hb_la to ptr
  %hb_hd = load i64, ptr %hb_lp, align 8
  %hb_tlp = getelementptr i64, ptr %hb_lp, i64 1
  %hb_tl = load i64, ptr %hb_tlp, align 8
  %hb_xp = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 %hb_n
  store i64 %hb_hd, ptr %hb_xp, align 8
  %hb_n1 = add i64 %hb_n, 1
  br label %hb_uloop
hb_uchk:
  %hb_nil = icmp eq i64 %hb_c, 59
  br i1 %hb_nil, label %hb_udone, label %sp_badarg
hb_udone:
  %hb_exp = call ptr @beam_find_export(i64 %hb_m, i64 %hb_f, i64 %hb_n)
  %hb_has = icmp ne ptr %hb_exp, null
  br i1 %hb_has, label %hb_sleep, label %chk_nif
hb_sleep:
  %hb_stp = getelementptr %struct.Process, ptr %proc, i64 0, i32 6
  %hb_hep = getelementptr %struct.Process, ptr %proc, i64 0, i32 7
  %hb_cpp = getelementptr %struct.Process, ptr %proc, i64 0, i32 12
  %hb_ipp = getelementptr %struct.Process, ptr %proc, i64 0, i32 13
  %hb_mdp = getelementptr %struct.Process, ptr %proc, i64 0, i32 14
  %hb_arp = getelementptr %struct.Process, ptr %proc, i64 0, i32 15
  %hb_he = load ptr, ptr %hb_hep, align 8
  store ptr %hb_he, ptr %hb_stp, align 8
  store ptr null, ptr %hb_cpp, align 8
  %hb_gc = call i64 @gc_reclaim_copy(ptr %proc, i64 %hb_n, i64 0)
  %hb_emp = getelementptr %struct.Export, ptr %hb_exp, i64 0, i32 4
  %hb_ecp = getelementptr %struct.Export, ptr %hb_exp, i64 0, i32 5
  %hb_em = load ptr, ptr %hb_emp, align 8
  %hb_ec = load ptr, ptr %hb_ecp, align 8
  store ptr %hb_em, ptr %hb_mdp, align 8
  store ptr %hb_ec, ptr %hb_ipp, align 8
  store i64 %hb_n, ptr %hb_arp, align 8
  %hb_mbp = getelementptr %struct.Process, ptr %proc, i64 0, i32 19
  %hb_mb = load ptr, ptr %hb_mbp, align 8
  %hb_hasm = icmp ne ptr %hb_mb, null
  br i1 %hb_hasm, label %hb_run_now, label %hb_ret_wait
hb_run_now:
  ret i64 1 ; YIELD -> scheduler resumes at hb_ec immediately
hb_ret_wait:
  ret i64 2 ; WAIT -> scheduler parks until message arrives

sp_badarg:
  %sp_ecp = getelementptr %struct.Process, ptr %proc, i64 0, i32 16
  %sp_erp = getelementptr %struct.Process, ptr %proc, i64 0, i32 17
  store i64 203, ptr %sp_ecp, align 8
  store i64 331, ptr %sp_erp, align 8
  ret i64 3

chk_nif:
  ; 2. Check dynamic NIF registry first (loaded NIFs override Erlang stub functions!)
  %nif_fnd_p = alloca i64, align 8
  store i64 0, ptr %nif_fnd_p, align 8
  %nif_res = call i64 @nif_dispatch(ptr %proc, i64 %m, i64 %f, i64 %arity, ptr %nif_fnd_p)
  %nif_fnd = load i64, ptr %nif_fnd_p, align 8
  %is_nif = icmp ne i64 %nif_fnd, 0
  br i1 %is_nif, label %nif_done, label %chk_nat

nif_done:
  %nif_ecp = getelementptr %struct.Process, ptr %proc, i64 0, i32 16
  %nif_ec = load i64, ptr %nif_ecp, align 8
  %nif_exc = icmp ne i64 %nif_ec, 0
  br i1 %nif_exc, label %ret_exit, label %nif_ok
nif_ok:
  %nif_x0p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  store i64 %nif_res, ptr %nif_x0p, align 8
  ret i64 0

chk_nat:
  %nat = call i64 @bif_is_native_override(i64 %m, i64 %f, i64 %arity)
  %use_nat = icmp ne i64 %nat, 0
  br i1 %use_nat, label %try_bif, label %find_exp

find_exp:
  %exp = call ptr @beam_find_export(i64 %m, i64 %f, i64 %arity)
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
  ; Pass caller's bytecode continuation (%ret_bc_ip for non-tail, or translated %saved_cp for tail)
  ; in proc->cp so that if the callee (or any nested callee) suspends on WAIT, its BEAM stack
  ; already holds the real bytecode return address! On normal return, callee returns rc==3
  ; matching %exp_cp and caller resumes immediately in native JIT at full speed!
  %rj_is_nt = icmp ne ptr %ret_bc_ip, null
  br i1 %rj_is_nt, label %rj_set_cp, label %rj_tail_cp

rj_tail_cp:
  %rj_sc_is_j = call i64 @jit_is_jit_ptr(ptr %mod, ptr %saved_cp)
  %rj_sc_jb = icmp ne i64 %rj_sc_is_j, 0
  br i1 %rj_sc_jb, label %rj_tail_lookup, label %rj_set_cp

rj_tail_lookup:
  %rj_sc_bc = call ptr @jit_lookup_bc_cp(ptr %saved_cp)
  br label %rj_set_cp

rj_set_cp:
  %rj_exp_cp = phi ptr [ %ret_bc_ip, %run_ext_jit ], [ %saved_cp, %rj_tail_cp ], [ %rj_sc_bc, %rj_tail_lookup ]
  store ptr %rj_exp_cp, ptr %cp_ptr, align 8
  br label %run_ext_jit_loop

run_ext_jit_loop:
  %rj_entry = phi ptr [ %jp, %rj_set_cp ], [ %rj_next_ip, %run_ext_jit_refill_go ], [ %rj_next_ip, %rj_deopt_yield ]
  %rc_j = call i64 @jit_enter_impl(ptr %proc, ptr %rj_entry, ptr %rj_exp_cp)
  %is_norm_3 = icmp eq i64 %rc_j, 3
  br i1 %is_norm_3, label %jit_norm_ret, label %run_ext_jit_chk_2

run_ext_jit_chk_2:
  %is_rc_2 = icmp eq i64 %rc_j, 2
  br i1 %is_rc_2, label %run_ext_jit_rc2, label %run_ext_jit_chk_yield

run_ext_jit_rc2:
  ; When %rj_exp_cp != null, rc==2 means either an exception OR callee deopted and ran
  ; caller to process exit — NEVER re-enter caller's JIT frame!
  %exp_is_null = icmp eq ptr %rj_exp_cp, null
  br i1 %exp_is_null, label %jit_norm_ret, label %rj_restore_exit

rj_restore_exit:
  store ptr %saved_mod, ptr %cmod_ptr, align 8
  store ptr %saved_cp, ptr %cp_ptr, align 8
  br label %ret_exit

run_ext_jit_chk_yield:
  %rj_is_yield = icmp eq i64 %rc_j, 0
  br i1 %rj_is_yield, label %run_ext_jit_refill, label %rj_wait_deopt

rj_wait_deopt:
  call void @jit_deopt_stack_cps(ptr %proc, ptr %mod)
  br label %propagate_status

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
  %rj_cm_now = load ptr, ptr %cmod_ptr, align 8
  %rj_still_j = call i64 @jit_is_jit_ptr(ptr %rj_cm_now, ptr %rj_next_ip)
  %rj_is_interp = icmp eq i64 %rj_still_j, 0
  br i1 %rj_is_interp, label %rj_deopt_yield, label %run_ext_jit_loop

rj_deopt_yield:
  call void @jit_deopt_stack_cps(ptr %proc, ptr %mod)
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
  ; Deoptimize any native JIT return addresses on the BEAM stack into bytecode CPs
  ; and hand off directly with proc->cp = %ret_bc_ip so WAIT, YIELD, normal return,
  ; and exception unwinding into @jit_enter's @jit_catch_* all work seamlessly!
  call void @jit_deopt_stack_cps(ptr %proc, ptr %mod)
  store ptr %ret_bc_ip, ptr %cp_ptr, align 8
  %rc_nt = call i64 @beam_interp_fallback(ptr %proc)
  %ret_nt = add i64 %rc_nt, 1
  ret i64 %ret_nt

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
  ; Deoptimize caller's native JIT return addresses (on stack + saved_cp) into BEAM bytecode CPs
  ; BEFORE entering the interpreted callee, so YIELD/WAIT/return all resume seamlessly!
  call void @jit_deopt_stack_cps(ptr %proc, ptr %mod)
  %tj_bc_cp = call ptr @jit_lookup_bc_cp(ptr %saved_cp)
  store ptr %tj_bc_cp, ptr %cp_ptr, align 8
  %rc_tj = call i64 @beam_interp_fallback(ptr %proc)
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
  %res = call i64 @bif_send_impl(ptr %proc, i64 %dest, i64 %msg)
  store i64 %msg, ptr %x0_ptr, align 8
  ret i64 %msg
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

; -----------------------------------------------------------------------------
; Milestone 14: Map, Closure, Receive & Try/Catch Runtime Helpers for JIT
; -----------------------------------------------------------------------------

; --- Maps ---
; Validate map_term is a map, check key existence if is_exact != 0, then put key=>val.
; Returns updated map term, or 0 on error (sets error:{badmap, M} or error:{badkey, K}).
define i64 @jit_helper_map_put(ptr %proc, i64 %map_term, i64 %key, i64 %val, i64 %is_exact) {
entry:
  %t2 = and i64 %map_term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %chk_hdr, label %err_badmap

chk_hdr:
  %raw = sub i64 %map_term, 2
  %hp = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %hp, align 8
  %sub = and i64 %hdr, 63
  %is_map = icmp eq i64 %sub, 44 ; TAG_HEADER_MAP = 0x2C
  br i1 %is_map, label %chk_exact, label %err_badmap

chk_exact:
  %ex = icmp ne i64 %is_exact, 0
  br i1 %ex, label %verify_key, label %do_put

verify_key:
  %dummy = alloca i64, align 8
  %found = call i64 @term_map_get(i64 %map_term, i64 %key, ptr %dummy)
  %ok = icmp ne i64 %found, 0
  br i1 %ok, label %do_put, label %err_badkey

do_put:
  %res = call i64 @term_map_put(ptr %proc, i64 %map_term, i64 %key, i64 %val)
  ret i64 %res

err_badmap:
  %a_bm = call i64 @atom_intern(ptr @.jit_str_badmap, i64 6)
  call void @jit_helper_raise_tagged(ptr %proc, i64 %a_bm, i64 %map_term)
  ret i64 0

err_badkey:
  %a_bk = call i64 @atom_intern(ptr @.jit_str_badkey, i64 6)
  call void @jit_helper_raise_tagged(ptr %proc, i64 %a_bk, i64 %key)
  ret i64 0
}

; Lookup key in map: returns 1 if found (storing value into proc->xregs[255]), else 0.
define i64 @jit_helper_map_get_elem(ptr %proc, i64 %map_term, i64 %key) {
entry:
  %t2 = and i64 %map_term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %chk_hdr, label %not_found

chk_hdr:
  %raw = sub i64 %map_term, 2
  %hp = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %hp, align 8
  %sub = and i64 %hdr, 63
  %is_map = icmp eq i64 %sub, 44
  br i1 %is_map, label %do_get, label %not_found

do_get:
  %slot = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 255
  %found = call i64 @term_map_get(i64 %map_term, i64 %key, ptr %slot)
  ret i64 %found

not_found:
  ret i64 0
}

; --- Closures ---
; Allocate a fun closure object on heap (header + meta + entry_ptr), returning raw untagged ptr.
define ptr @jit_helper_make_fun_raw(ptr %proc, ptr %mod, i64 %fun_idx, i64 %num_free) {
entry:
  %funs_p = getelementptr %struct.Module, ptr %mod, i64 0, i32 16
  %funs = load ptr, ptr %funs_p, align 8
  %fe = getelementptr %struct.FunEntry, ptr %funs, i64 %fun_idx
  %ar_p = getelementptr %struct.FunEntry, ptr %fe, i64 0, i32 1
  %lb_p = getelementptr %struct.FunEntry, ptr %fe, i64 0, i32 2
  %tot_ar = load i64, ptr %ar_p, align 8
  %lbl = load i64, ptr %lb_p, align 8
  %call_ar = sub i64 %tot_ar, %num_free
  %lbls_p = getelementptr %struct.Module, ptr %mod, i64 0, i32 10
  %lbls = load ptr, ptr %lbls_p, align 8
  %ep = getelementptr ptr, ptr %lbls, i64 %lbl
  %entry_ptr = load ptr, ptr %ep, align 8
  %entry_i = ptrtoint ptr %entry_ptr to i64

  %words = add i64 %num_free, 3
  %obj = call ptr @heap_alloc(ptr %proc, i64 %words)
  %har = add i64 %num_free, 2
  %hsh = shl i64 %har, 6
  %hdr = or i64 %hsh, 20 ; TAG_HEADER_FUN = 0x14
  store i64 %hdr, ptr %obj, align 8
  %nf_sh = shl i64 %num_free, 32
  %meta = or i64 %nf_sh, %call_ar
  %mp = getelementptr i64, ptr %obj, i64 1
  %epp = getelementptr i64, ptr %obj, i64 2
  store i64 %meta, ptr %mp, align 8
  store i64 %entry_i, ptr %epp, align 8
  ret ptr %obj
}

; Call closure %fun_term with %arity args in proc->xregs[0..arity-1].
; Stores result in proc->xregs[0]. Returns 1 on ok, 0 on exception.
define i64 @jit_helper_call_fun(ptr %proc, i64 %fun_term, i64 %arity) {
entry:
  %x0_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  %res = call i64 @beam_call_fun_sync(ptr %proc, i64 %fun_term, i64 %arity, ptr %x0_p)
  %ec_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 16
  %ec = load i64, ptr %ec_p, align 8
  %has_exc = icmp ne i64 %ec, 0
  br i1 %has_exc, label %failed, label %ok

ok:
  store i64 %res, ptr %x0_p, align 8
  ret i64 1

failed:
  ret i64 0
}

; --- Mailbox / Receive Helpers ---
define internal void @jit_mbuf_lock(ptr %proc) {
entry:
  %lp = getelementptr %struct.Process, ptr %proc, i64 0, i32 22
  br label %spin
spin:
  %res = cmpxchg ptr %lp, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %res, 1
  br i1 %ok, label %done, label %spin
done:
  ret void
}

define internal void @jit_mbuf_unlock(ptr %proc) {
entry:
  %lp = getelementptr %struct.Process, ptr %proc, i64 0, i32 22
  store atomic i64 0, ptr %lp release, align 8
  ret void
}

; Peek current message at proc->mbuf_save: returns 1 if message present (in xregs[255]), else 0.
define i64 @jit_helper_loop_rec(ptr %proc) {
entry:
  call void @jit_mbuf_lock(ptr %proc)
  %sp = getelementptr %struct.Process, ptr %proc, i64 0, i32 21
  %msg = load ptr, ptr %sp, align 8
  %has = icmp ne ptr %msg, null
  br i1 %has, label %got, label %empty

got:
  %tp = getelementptr %struct.Message, ptr %msg, i64 0, i32 1
  %term = load i64, ptr %tp, align 8
  call void @jit_mbuf_unlock(ptr %proc)
  %dst = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 255
  store i64 %term, ptr %dst, align 8
  ret i64 1

empty:
  call void @jit_mbuf_unlock(ptr %proc)
  ret i64 0
}

; Advance proc->mbuf_save to next message in mailbox.
define void @jit_helper_loop_rec_end(ptr %proc) {
entry:
  call void @jit_mbuf_lock(ptr %proc)
  %sp = getelementptr %struct.Process, ptr %proc, i64 0, i32 21
  %cur = load ptr, ptr %sp, align 8
  %nn = icmp ne ptr %cur, null
  br i1 %nn, label %adv, label %done

adv:
  %nxt = load ptr, ptr %cur, align 8
  store ptr %nxt, ptr %sp, align 8
  br label %done

done:
  call void @jit_mbuf_unlock(ptr %proc)
  ret void
}

; Unlink matched message from mailbox, reset mbuf_save = mbuf_head, clear timeout.
define void @jit_helper_remove_message(ptr %proc) {
entry:
  call void @jit_mbuf_lock(ptr %proc)
  %hp = getelementptr %struct.Process, ptr %proc, i64 0, i32 19
  %tp = getelementptr %struct.Process, ptr %proc, i64 0, i32 20
  %sp = getelementptr %struct.Process, ptr %proc, i64 0, i32 21
  %lp = getelementptr %struct.Process, ptr %proc, i64 0, i32 23
  %top = getelementptr %struct.Process, ptr %proc, i64 0, i32 24
  %flp = getelementptr %struct.Process, ptr %proc, i64 0, i32 3

  %head = load ptr, ptr %hp, align 8
  %save = load ptr, ptr %sp, align 8
  %sn = icmp eq ptr %save, null
  %tgt = select i1 %sn, ptr %head, ptr %save
  %has = icmp ne ptr %tgt, null
  br i1 %has, label %unlink, label %reset

unlink:
  %nxt = load ptr, ptr %tgt, align 8
  %is_h = icmp eq ptr %tgt, %head
  br i1 %is_h, label %pop_h, label %find_p

pop_h:
  store ptr %nxt, ptr %hp, align 8
  %emp = icmp eq ptr %nxt, null
  br i1 %emp, label %clr_t, label %dec_l

clr_t:
  store ptr null, ptr %tp, align 8
  br label %dec_l

find_p:
  br label %fp_loop

fp_loop:
  %cur = phi ptr [ %head, %find_p ], [ %cn, %fp_next ]
  %c_nn = icmp ne ptr %cur, null
  br i1 %c_nn, label %fp_chk, label %dec_l

fp_chk:
  %cn = load ptr, ptr %cur, align 8
  %eq = icmp eq ptr %cn, %tgt
  br i1 %eq, label %fp_found, label %fp_next

fp_next:
  br label %fp_loop

fp_found:
  store ptr %nxt, ptr %cur, align 8
  %is_t = icmp eq ptr %nxt, null
  br i1 %is_t, label %upd_t, label %dec_l

upd_t:
  store ptr %cur, ptr %tp, align 8
  br label %dec_l

dec_l:
  %mlen = load i64, ptr %lp, align 8
  %pos = icmp sgt i64 %mlen, 0
  %nl = sub i64 %mlen, 1
  %fl = select i1 %pos, i64 %nl, i64 0
  store i64 %fl, ptr %lp, align 8
  br label %reset

reset:
  %nh = load ptr, ptr %hp, align 8
  store ptr %nh, ptr %sp, align 8
  store i64 0, ptr %top, align 8
  %dummy_fl = atomicrmw and ptr %flp, i64 -5 acq_rel, align 8
  call void @jit_mbuf_unlock(ptr %proc)
  ret void
}

; Reset mbuf_save = mbuf_head and clear timeout (for timeout / recv_marker_use).
define void @jit_helper_timeout(ptr %proc) {
entry:
  call void @jit_mbuf_lock(ptr %proc)
  %hp = getelementptr %struct.Process, ptr %proc, i64 0, i32 19
  %sp = getelementptr %struct.Process, ptr %proc, i64 0, i32 21
  %top = getelementptr %struct.Process, ptr %proc, i64 0, i32 24
  %flp = getelementptr %struct.Process, ptr %proc, i64 0, i32 3
  %head = load ptr, ptr %hp, align 8
  store ptr %head, ptr %sp, align 8
  store i64 0, ptr %top, align 8
  %dummy_fl = atomicrmw and ptr %flp, i64 -5 acq_rel, align 8
  call void @jit_mbuf_unlock(ptr %proc)
  ret void
}

; Evaluate wait_timeout: returns 0 if timed out (continue to after-clause), 1 if must WAIT.
define i64 @jit_helper_wait_timeout(ptr %proc, i64 %timeout_term) {
entry:
  %is_inf = icmp eq i64 %timeout_term, 1163 ; 'infinity'
  br i1 %is_inf, label %block, label %check_ms

check_ms:
  %ms = ashr i64 %timeout_term, 4
  %is_z = icmp sle i64 %ms, 0
  br i1 %is_z, label %timed_out, label %check_armed

check_armed:
  %flp = getelementptr %struct.Process, ptr %proc, i64 0, i32 3
  %top = getelementptr %struct.Process, ptr %proc, i64 0, i32 24
  %fl = load atomic i64, ptr %flp acquire, align 8
  %armed = and i64 %fl, 4
  %is_armed = icmp ne i64 %armed, 0
  %now = call i64 @hal_time_ns()
  br i1 %is_armed, label %chk_deadline, label %arm_it

arm_it:
  %ns = mul i64 %ms, 1000000
  %dl = add i64 %now, %ns
  store i64 %dl, ptr %top, align 8
  %dummy_or = atomicrmw or ptr %flp, i64 4 acq_rel, align 8
  br label %block

chk_deadline:
  %cur_dl = load i64, ptr %top, align 8
  %expired = icmp sge i64 %now, %cur_dl
  br i1 %expired, label %timed_out, label %block

timed_out:
  ret i64 0

block:
  ret i64 1
}

; --- JIT Try/Catch Stack Helpers ---
; Returns 0 if pushed natively (continue in JIT), or (interp_rc + 1) if handed off to
; interpreter because an outer interpreted try/catch is active on @g_catch_sp.
define i64 @jit_helper_catch_push(ptr %proc, ptr %mod, ptr %handler_addr, i64 %is_legacy, ptr %bc_ip) {
entry:
  %pid_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 0
  %pid = load i64, ptr %pid_p, align 8
  %sh = lshr i64 %pid, 4
  %idx = and i64 %sh, 1023
  %sp_p = getelementptr [1024 x i64], ptr @jit_catch_sp, i64 0, i64 %idx
  %sp = load i64, ptr %sp_p, align 8
  %cat_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 18
  %cat = load i64, ptr %cat_p, align 8
  ; If an outer interpreted try/catch is active (catches > jit_catch_sp) and we have no
  ; native JIT return address on the BEAM stack, hand off to interpreter so this try/catch
  ; pushes onto @g_catch_sp in proper LIFO order above the outer interpreted catch!
  %outer_interp = icmp sgt i64 %cat, %sp
  br i1 %outer_interp, label %chk_handoff, label %chk_cap

chk_handoff:
  %has_jcp = call i64 @jit_stack_has_jit_cp(ptr %proc, ptr %mod)
  %can_ho = icmp eq i64 %has_jcp, 0
  br i1 %can_ho, label %do_handoff, label %chk_cap

do_handoff:
  %rc_ho = call i64 @jit_helper_interp_fallback(ptr %proc, ptr %mod, ptr %bc_ip)
  %ret_ho = add i64 %rc_ho, 1
  ret i64 %ret_ho

chk_cap:
  %ok = icmp ult i64 %sp, 16
  br i1 %ok, label %do_push, label %done

do_push:
  %base = mul i64 %idx, 16
  %slot = add i64 %base, %sp
  %st_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 6
  %st = load ptr, ptr %st_p, align 8
  %cm_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 14
  %cm = load ptr, ptr %cm_p, align 8
  %cs_p = getelementptr [16384 x ptr], ptr @jit_catch_stops, i64 0, i64 %slot
  %ca_p = getelementptr [16384 x ptr], ptr @jit_catch_addrs, i64 0, i64 %slot
  %cmod_p = getelementptr [16384 x ptr], ptr @jit_catch_mods, i64 0, i64 %slot
  %cl_p = getelementptr [16384 x i64], ptr @jit_catch_legacy, i64 0, i64 %slot
  store ptr %st, ptr %cs_p, align 8
  store ptr %handler_addr, ptr %ca_p, align 8
  store ptr %cm, ptr %cmod_p, align 8
  store i64 %is_legacy, ptr %cl_p, align 8
  %sp1 = add i64 %sp, 1
  store i64 %sp1, ptr %sp_p, align 8
  %cat1 = add i64 %cat, 1
  store i64 %cat1, ptr %cat_p, align 8
  br label %done

done:
  ret i64 0
}

define void @jit_helper_catch_pop(ptr %proc) {
entry:
  %pid_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 0
  %pid = load i64, ptr %pid_p, align 8
  %sh = lshr i64 %pid, 4
  %idx = and i64 %sh, 1023
  %sp_p = getelementptr [1024 x i64], ptr @jit_catch_sp, i64 0, i64 %idx
  %sp = load i64, ptr %sp_p, align 8
  %has = icmp sgt i64 %sp, 0
  br i1 %has, label %do_pop, label %done

do_pop:
  %sp1 = sub i64 %sp, 1
  store i64 %sp1, ptr %sp_p, align 8
  %cat_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 18
  %cat = load i64, ptr %cat_p, align 8
  %cpos = icmp sgt i64 %cat, 0
  %cat1 = sub i64 %cat, 1
  %cat_n = select i1 %cpos, i64 %cat1, i64 0
  store i64 %cat_n, ptr %cat_p, align 8
  br label %done

done:
  ret void
}

define void @jit_helper_catch_end_pop(ptr %proc) {
entry:
  %pid_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 0
  %pid = load i64, ptr %pid_p, align 8
  %sh = lshr i64 %pid, 4
  %idx = and i64 %sh, 1023
  %fe_p = getelementptr [1024 x i64], ptr @jit_catch_fromexc, i64 0, i64 %idx
  %fe = load i64, ptr %fe_p, align 8
  %from_exc = icmp ne i64 %fe, 0
  br i1 %from_exc, label %clear_flag, label %do_pop

clear_flag:
  store i64 0, ptr %fe_p, align 8
  ret void

do_pop:
  call void @jit_helper_catch_pop(ptr %proc)
  ret void
}

; Unwind JIT try/catch stack on exception (proc->exc_class != 0).
; Returns native handler address to jump to, or null if no JIT catch handler active!
define ptr @jit_helper_catch_unwind(ptr %proc) {
entry:
  %ec_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 16
  %ec = load i64, ptr %ec_p, align 8
  %has_exc = icmp ne i64 %ec, 0
  br i1 %has_exc, label %chk_sp, label %ret_null

chk_sp:
  %pid_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 0
  %pid = load i64, ptr %pid_p, align 8
  %sh = lshr i64 %pid, 4
  %idx = and i64 %sh, 1023
  %sp_p = getelementptr [1024 x i64], ptr @jit_catch_sp, i64 0, i64 %idx
  %sp = load i64, ptr %sp_p, align 8
  %has_h = icmp sgt i64 %sp, 0
  br i1 %has_h, label %do_unwind, label %ret_null

do_unwind:
  %sp1 = sub i64 %sp, 1
  store i64 %sp1, ptr %sp_p, align 8
  %base = mul i64 %idx, 16
  %slot = add i64 %base, %sp1
  %cs_p = getelementptr [16384 x ptr], ptr @jit_catch_stops, i64 0, i64 %slot
  %ca_p = getelementptr [16384 x ptr], ptr @jit_catch_addrs, i64 0, i64 %slot
  %cmod_p = getelementptr [16384 x ptr], ptr @jit_catch_mods, i64 0, i64 %slot
  %cl_p = getelementptr [16384 x i64], ptr @jit_catch_legacy, i64 0, i64 %slot
  %saved_stop = load ptr, ptr %cs_p, align 8
  %handler_addr = load ptr, ptr %ca_p, align 8
  %saved_mod = load ptr, ptr %cmod_p, align 8
  %is_leg = load i64, ptr %cl_p, align 8

  ; Restore BEAM stack pointer, current_mod & decrement proc->catches
  %st_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 6
  store ptr %saved_stop, ptr %st_p, align 8
  %cm_rst_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 14
  store ptr %saved_mod, ptr %cm_rst_p, align 8
  %cat_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 18
  %cat = load i64, ptr %cat_p, align 8
  %cpos = icmp sgt i64 %cat, 0
  %cat1 = sub i64 %cat, 1
  %cat_n = select i1 %cpos, i64 %cat1, i64 0
  store i64 %cat_n, ptr %cat_p, align 8
  ; Read exc_reason and clear exc_class/reason
  %er_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 17
  %er = load i64, ptr %er_p, align 8
  store i64 0, ptr %ec_p, align 8
  store i64 0, ptr %er_p, align 8

  %x0_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  %x1_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 1
  %x2_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 30, i64 2
  %leg_b = icmp ne i64 %is_leg, 0
  br i1 %leg_b, label %legacy_fmt, label %try_fmt

try_fmt:
  store i64 %ec, ptr %x0_p, align 8
  store i64 %er, ptr %x1_p, align 8
  store i64 59, ptr %x2_p, align 8 ; [] stacktrace
  ret ptr %handler_addr

legacy_fmt:
  %fe_set_p = getelementptr [1024 x i64], ptr @jit_catch_fromexc, i64 0, i64 %idx
  store i64 1, ptr %fe_set_p, align 8
  ; throw (1035) -> X0 = er; exit (971) -> {'EXIT', er}; error (203) -> {'EXIT', {er, []}}
  %is_thr = icmp eq i64 %ec, 1035
  br i1 %is_thr, label %leg_throw, label %leg_chk_exit

leg_throw:
  store i64 %er, ptr %x0_p, align 8
  ret ptr %handler_addr

leg_chk_exit:
  %is_ex = icmp eq i64 %ec, 971
  br i1 %is_ex, label %leg_exit, label %leg_err

leg_exit:
  %t1 = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %t1, align 8 ; tuple arity 2
  %t1_1 = getelementptr i64, ptr %t1, i64 1
  %t1_2 = getelementptr i64, ptr %t1, i64 2
  store i64 1547, ptr %t1_1, align 8 ; 'EXIT'
  store i64 %er, ptr %t1_2, align 8
  %t1_i = ptrtoint ptr %t1 to i64
  %t1_b = or i64 %t1_i, 2
  store i64 %t1_b, ptr %x0_p, align 8
  ret ptr %handler_addr

leg_err:
  %ti = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %ti, align 8
  %ti_1 = getelementptr i64, ptr %ti, i64 1
  %ti_2 = getelementptr i64, ptr %ti, i64 2
  store i64 %er, ptr %ti_1, align 8
  store i64 59, ptr %ti_2, align 8
  %ti_i = ptrtoint ptr %ti to i64
  %ti_b = or i64 %ti_i, 2
  %to = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %to, align 8
  %to_1 = getelementptr i64, ptr %to, i64 1
  %to_2 = getelementptr i64, ptr %to, i64 2
  store i64 1547, ptr %to_1, align 8 ; 'EXIT'
  store i64 %ti_b, ptr %to_2, align 8
  %to_i = ptrtoint ptr %to to i64
  %to_b = or i64 %to_i, 2
  store i64 %to_b, ptr %x0_p, align 8
  ret ptr %handler_addr

ret_null:
  ret ptr null
}

; Raise error:{tag_atom, val} (for badmatch, case_end, try_case_end)
define void @jit_helper_raise_tagged(ptr %proc, i64 %tag_atom, i64 %val) {
entry:
  %t = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %t, align 8 ; tuple arity 2
  %t1 = getelementptr i64, ptr %t, i64 1
  %t2 = getelementptr i64, ptr %t, i64 2
  store i64 %tag_atom, ptr %t1, align 8
  store i64 %val, ptr %t2, align 8
  %ti = ptrtoint ptr %t to i64
  %tb = or i64 %ti, 2
  %ec_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 16
  %er_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 17
  store i64 203, ptr %ec_p, align 8 ; 'error'
  store i64 %tb, ptr %er_p, align 8
  ret void
}

; Raise error:{try_clause, val} (opcode 107: try_case_end)
define void @jit_helper_raise_try_clause(ptr %proc, i64 %val) {
entry:
  %a_tc = call i64 @atom_intern(ptr @.jit_str_try_clause, i64 10)
  call void @jit_helper_raise_tagged(ptr %proc, i64 %a_tc, i64 %val)
  ret void
}

; Raise explicit exception (opcode 108: raise Stacktrace Reason, or if_end)
define void @jit_helper_raise_exc(ptr %proc, i64 %exc_class, i64 %exc_reason) {
entry:
  %is_err = icmp eq i64 %exc_class, 203
  %is_ex = icmp eq i64 %exc_class, 971
  %is_thr = icmp eq i64 %exc_class, 1035
  %v1 = or i1 %is_err, %is_ex
  %v2 = or i1 %v1, %is_thr
  %cls = select i1 %v2, i64 %exc_class, i64 203
  %ec_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 16
  %er_p = getelementptr %struct.Process, ptr %proc, i64 0, i32 17
  store i64 %cls, ptr %ec_p, align 8
  store i64 %exc_reason, ptr %er_p, align 8
  ret void
}

; Recursively skip a BEAM operand (including extended {list, N} with nested lists)
define void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos_ptr) {
entry:
  %op = alloca %struct.BeamOp, align 8
  %rc = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos_ptr, ptr %op)
  %bad = icmp ne i64 %rc, 0
  br i1 %bad, label %done, label %chk_list

chk_list:
  %tp = getelementptr %struct.BeamOp, ptr %op, i64 0, i32 0
  %tag = load i64, ptr %tp, align 8
  %is_list = icmp eq i64 %tag, 10
  br i1 %is_list, label %list_entry, label %done

list_entry:
  %vp = getelementptr %struct.BeamOp, ptr %op, i64 0, i32 1
  %cnt = load i64, ptr %vp, align 8
  br label %list_loop

list_loop:
  %i = phi i64 [ 0, %list_entry ], [ %i1, %list_body ]
  %c = icmp slt i64 %i, %cnt
  br i1 %c, label %list_body, label %done

list_body:
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos_ptr)
  %i1 = add i64 %i, 1
  br label %list_loop

done:
  ret void
}

; Single-instruction bytecode execution bridge for JIT
; Returns: 0 = fallthrough, 1 = jumped to fail label, -1 = exception raised
define i64 @jit_helper_exec_bc_op(ptr %proc, ptr %mod, ptr %bc_ip, ptr %next_bc_ip) {
entry:
  %r = call i64 @beam_interp_exec_one(ptr %proc, ptr %mod, ptr %bc_ip, ptr %next_bc_ip)
  ret i64 %r
}
