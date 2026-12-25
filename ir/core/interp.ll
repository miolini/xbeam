; =============================================================================
; ir/core/interp.ll — OTP 28 BEAM Bytecode Interpreter & JIT Dispatch Hook
; Pure LLVM 23 IR (opaque pointers, target-independent)
; Adheres strictly to docs/ABI.md
; =============================================================================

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

%struct.Message = type {
  ptr,            ; 0 (+0)  next
  i64,            ; 1 (+8)  term
  ptr,            ; 2 (+16) heap_base
  i64             ; 3 (+24) heap_words
}

%struct.Module = type {
  i64, i64, ptr, i64, ptr, i64, ptr, i64, ptr, i64, ptr, ptr, i64, ptr, ptr, i64, ptr
}

%struct.Export = type {
  i64, i64, i64, i64, ptr, ptr, ptr, ptr
}

%struct.Import = type {
  i64, i64, i64, ptr
}

%struct.FunEntry = type {
  i64, i64, i64, i64, i64, i64
}

%struct.JitBuffer = type {
  ptr, i64, i64, i64, ptr, i64, ptr, i64, i64, i64
}

; External declarations
declare void @beam_decode_operand(ptr, ptr, ptr)
declare void @beam_skip_operand(ptr)
declare ptr  @beam_find_export(i64, i64, i64)
declare ptr  @beam_module_for_ip(ptr)
declare ptr  @beam_module_strt(ptr)

declare ptr  @hal_alloc_pages(i64, i64)
declare void @hal_free_pages(ptr, i64)
declare void @xbeam_memcpy(ptr, ptr, i64)
declare void @xbeam_memset(ptr, i8, i64)

declare ptr  @heap_alloc(ptr, i64)
declare i64  @gc_collect(ptr, i64, i64)
declare i64  @gc_reclaim_copy(ptr, i64, i64)
declare i64  @nif_dispatch(ptr, i64, i64, i64, ptr)
@.f_hib3     = private unnamed_addr constant [9 x i8] c"hibernate"
declare i64  @term_make_cons(ptr, i64, i64)
declare i64  @term_make_bin(ptr, ptr, i64)
declare ptr  @term_bin_data(i64)
declare i64  @term_make_bitstring(ptr, ptr, i64)
declare i64  @beam_lookup_line(ptr, i64, ptr, ptr)
declare void @trace_emit_send(i64, i64, i64)
declare void @trace_emit_recv(i64, i64)
declare void @trace_emit_call(i64, i64, i64, i64)
@.st_file_a = private unnamed_addr constant [4 x i8] c"file"
@.st_line_a = private unnamed_addr constant [4 x i8] c"line"
@.st_unk_f  = private unnamed_addr constant [7 x i8] c"unknown"
declare i64  @term_make_float(ptr, double)
declare double @term_to_double(i64)
declare i64  @term_is_float(i64)
declare i64  @term_is_number(i64)
declare i64  @term_compare(i64, i64)
declare i64  @term_eq_exact(i64, i64)
declare i64  @term_map_get(i64, i64, ptr)
declare i64  @term_map_put(ptr, i64, i64, i64)
declare void @term_print(i64)
declare void @term_print_int(i64)
declare void @hal_putc(i8)
declare i64  @bif_dispatch(ptr, i64, i64, i64)
declare i64  @bif_is_native_override(i64, i64, i64)
declare i64  @bif_send_impl(ptr, i64, i64)
declare ptr  @atom_name(i64, ptr)
declare i64  @xbeam_memcmp(ptr, ptr, i64)
declare i64  @proc_send(i64, i64)
declare i64  @hal_time_ns()

@.bs_ens_al = private unnamed_addr constant [15 x i8] c"ensure_at_least"
@.bs_ens_ex = private unnamed_addr constant [14 x i8] c"ensure_exactly"
@.bs_int    = private unnamed_addr constant [7 x i8]  c"integer"
@.bs_bin    = private unnamed_addr constant [6 x i8]  c"binary"
@.bs_eq     = private unnamed_addr constant [3 x i8]  c"=:="
@.bs_skip   = private unnamed_addr constant [4 x i8]  c"skip"
@.bs_gtail  = private unnamed_addr constant [8 x i8]  c"get_tail"
@.bs_str    = private unnamed_addr constant [6 x i8]  c"string"
@.bs_utf8   = private unnamed_addr constant [4 x i8]  c"utf8"
@.bs_app    = private unnamed_addr constant [6 x i8]  c"append"
@.bs_papp   = private unnamed_addr constant [14 x i8] c"private_append"
@.bs_all    = private unnamed_addr constant [3 x i8]  c"all"
@.bs_little = private unnamed_addr constant [6 x i8]  c"little"
@.bs_signed = private unnamed_addr constant [6 x i8]  c"signed"
@.bs_native = private unnamed_addr constant [6 x i8]  c"native"
@.f_apply3     = private unnamed_addr constant [5 x i8]  c"apply"
@.a_try_clause = private unnamed_addr constant [10 x i8] c"try_clause"
@.a_badrecord  = private unnamed_addr constant [9 x i8]  c"badrecord"
@.a_badfun     = private unnamed_addr constant [6 x i8]  c"badfun"
@.a_badarity   = private unnamed_addr constant [8 x i8]  c"badarity"
@.a_badmap     = private unnamed_addr constant [6 x i8]  c"badmap"
@.a_badkey     = private unnamed_addr constant [6 x i8]  c"badkey"
@.m_lists_lc  = private unnamed_addr constant [5 x i8]  c"lists"
@.m_maps_lc   = private unnamed_addr constant [4 x i8]  c"maps"

define internal i1 @find_native_local_bif(ptr %mod, i64 %lbl, ptr %out_fun, ptr %out_ar) {
entry:
  %mn = load i64, ptr %mod, align 8
  %nl_s = alloca i64, align 8
  %np = call ptr @atom_name(i64 %mn, ptr %nl_s)
  %nl = load i64, ptr %nl_s, align 8
  %is_l = call i1 @bs_streq(ptr %np, i64 %nl, ptr @.m_lists_lc, i64 5)
  %is_m = call i1 @bs_streq(ptr %np, i64 %nl, ptr @.m_maps_lc, i64 4)
  %is_lm = or i1 %is_l, %is_m
  br i1 %is_lm, label %scan, label %no
scan:
  %nexp_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 3
  %exps_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 4
  %nexp = load i64, ptr %nexp_p, align 8
  %exps = load ptr, ptr %exps_p, align 8
  br label %loop
loop:
  %i = phi i64 [ 0, %scan ], [ %i1, %cont ]
  %c = icmp slt i64 %i, %nexp
  br i1 %c, label %body, label %no
body:
  %ep = getelementptr %struct.Export, ptr %exps, i64 %i
  %lp = getelementptr %struct.Export, ptr %ep, i32 0, i32 3
  %el = load i64, ptr %lp, align 8
  %hit = icmp eq i64 %el, %lbl
  br i1 %hit, label %chk_nat, label %cont
chk_nat:
  %fp = getelementptr %struct.Export, ptr %ep, i32 0, i32 1
  %ap = getelementptr %struct.Export, ptr %ep, i32 0, i32 2
  %ef = load i64, ptr %fp, align 8
  %ea = load i64, ptr %ap, align 8
  %nat = call i64 @bif_is_native_override(i64 %mn, i64 %ef, i64 %ea)
  %is_nat = icmp ne i64 %nat, 0
  br i1 %is_nat, label %yes, label %no
yes:
  store i64 %ef, ptr %out_fun, align 8
  store i64 %ea, ptr %out_ar, align 8
  ret i1 true
cont:
  %i1 = add i64 %i, 1
  br label %loop
no:
  ret i1 false
}
declare i64 @atom_intern(ptr, i64)

define internal i64 @make_tuple2(ptr %proc, i64 %a, i64 %b) {
entry:
  %obj = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %obj, align 8
  %p1 = getelementptr i64, ptr %obj, i64 1
  %p2 = getelementptr i64, ptr %obj, i64 2
  store i64 %a, ptr %p1, align 8
  store i64 %b, ptr %p2, align 8
  %oi = ptrtoint ptr %obj to i64
  %t = or i64 %oi, 2
  ret i64 %t
}

; Read nbits big-endian unsigned from data starting at bit_off
define internal i64 @bs_read_bits_be(ptr %data, i64 %bit_off, i64 %nbits) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %i1, %body ]
  %acc = phi i64 [ 0, %entry ], [ %acc1, %body ]
  %cmp = icmp slt i64 %i, %nbits
  br i1 %cmp, label %body, label %done
body:
  %bpos = add i64 %bit_off, %i
  %byte_idx = lshr i64 %bpos, 3
  %bit_in_byte = and i64 %bpos, 7
  %shift = sub i64 7, %bit_in_byte
  %bp = getelementptr i8, ptr %data, i64 %byte_idx
  %bv = load i8, ptr %bp, align 1
  %bv64 = zext i8 %bv to i64
  %sh = lshr i64 %bv64, %shift
  %bit = and i64 %sh, 1
  %acc_sh = shl i64 %acc, 1
  %acc1 = or i64 %acc_sh, %bit
  %i1 = add i64 %i, 1
  br label %loop
done:
  ret i64 %acc
}

define internal i64 @bs_read_bits_le(ptr %data, i64 %bit_off, i64 %nbits) {
entry:
  %bo_rem = and i64 %bit_off, 7
  %nb_rem = and i64 %nbits, 7
  %rem_or = or i64 %bo_rem, %nb_rem
  %aligned = icmp eq i64 %rem_or, 0
  br i1 %aligned, label %le_init, label %fallback_be
le_init:
  %start_byte = lshr i64 %bit_off, 3
  %nbytes = lshr i64 %nbits, 3
  br label %le_loop
le_loop:
  %i = phi i64 [ 0, %le_init ], [ %i1, %le_body ]
  %acc = phi i64 [ 0, %le_init ], [ %acc1, %le_body ]
  %cmp = icmp slt i64 %i, %nbytes
  br i1 %cmp, label %le_body, label %le_done
le_body:
  %bidx = add i64 %start_byte, %i
  %bp = getelementptr i8, ptr %data, i64 %bidx
  %bv = load i8, ptr %bp, align 1
  %bv64 = zext i8 %bv to i64
  %sh = shl i64 %i, 3
  %shifted = shl i64 %bv64, %sh
  %acc1 = or i64 %acc, %shifted
  %i1 = add i64 %i, 1
  br label %le_loop
le_done:
  ret i64 %acc
fallback_be:
  %fb = call i64 @bs_read_bits_be(ptr %data, i64 %bit_off, i64 %nbits)
  ret i64 %fb
}

define internal i64 @bs_parse_flags(ptr %proc, ptr %mod, i64 %tag, i64 %val) {
entry:
  %is_raw = icmp eq i64 %tag, 0
  br i1 %is_raw, label %ret_raw, label %eval_list
ret_raw:
  ret i64 %val
eval_list:
  %lst = call i64 @eval_src(ptr %proc, ptr %mod, i64 %tag, i64 %val)
  %nlen_p = alloca i64, align 8
  br label %loop
loop:
  %cur = phi i64 [ %lst, %eval_list ], [ %tl, %step_next ]
  %mask = phi i64 [ 0, %eval_list ], [ %mask_n, %step_next ]
  %pt = and i64 %cur, 3
  %is_cons = icmp eq i64 %pt, 1
  br i1 %is_cons, label %step, label %done
step:
  %ca = and i64 %cur, -4
  %cp = inttoptr i64 %ca to ptr
  %hd = load i64, ptr %cp, align 8
  %tlp = getelementptr i64, ptr %cp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %hm = and i64 %hd, 63
  %is_atom = icmp eq i64 %hm, 11
  br i1 %is_atom, label %chk_atom, label %step_next
chk_atom:
  %aname = call ptr @atom_name(i64 %hd, ptr %nlen_p)
  %alen = load i64, ptr %nlen_p, align 8
  %is_le = call i1 @bs_streq(ptr %aname, i64 %alen, ptr @.bs_little, i64 6)
  %is_nat = call i1 @bs_streq(ptr %aname, i64 %alen, ptr @.bs_native, i64 6)
  %want_le = or i1 %is_le, %is_nat
  %is_sg = call i1 @bs_streq(ptr %aname, i64 %alen, ptr @.bs_signed, i64 6)
  %b_le = select i1 %want_le, i64 2, i64 0
  %b_sg = select i1 %is_sg, i64 4, i64 0
  %b_or = or i64 %b_le, %b_sg
  %mask_a = or i64 %mask, %b_or
  br label %step_next
step_next:
  %mask_n = phi i64 [ %mask, %step ], [ %mask_a, %chk_atom ]
  br label %loop
done:
  ret i64 %mask
}

define internal ptr @bcb_ensure(ptr %buf_p, ptr %pgs_p, i64 %pos, i64 %add_bytes) {
entry:
  %cur_buf = load ptr, ptr %buf_p, align 8
  %cur_pgs = load i64, ptr %pgs_p, align 8
  %cap = shl i64 %cur_pgs, 12
  %need = add i64 %pos, %add_bytes
  %fits = icmp ule i64 %need, %cap
  br i1 %fits, label %ok, label %grow
ok:
  ret ptr %cur_buf
grow:
  %min_pg0 = add i64 %need, 4095
  %min_pgs = lshr i64 %min_pg0, 12
  %dbl_pgs = shl i64 %cur_pgs, 1
  %use_dbl = icmp ugt i64 %dbl_pgs, %min_pgs
  %new_pgs = select i1 %use_dbl, i64 %dbl_pgs, i64 %min_pgs
  %new_buf = call ptr @hal_alloc_pages(i64 %new_pgs, i64 0)
  %has_old = icmp sgt i64 %pos, 0
  br i1 %has_old, label %cp, label %swap
cp:
  call void @xbeam_memcpy(ptr %new_buf, ptr %cur_buf, i64 %pos)
  br label %swap
swap:
  call void @hal_free_pages(ptr %cur_buf, i64 %cur_pgs)
  store ptr %new_buf, ptr %buf_p, align 8
  store i64 %new_pgs, ptr %pgs_p, align 8
  ret ptr %new_buf
}

define internal void @bs_write_bits_be(ptr %dst, i64 %dst_bit_off, i64 %val, i64 %nbits) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %i1, %body ]
  %cmp = icmp slt i64 %i, %nbits
  br i1 %cmp, label %body, label %done
body:
  %src_sh0 = sub i64 %nbits, 1
  %src_sh = sub i64 %src_sh0, %i
  %bit64 = lshr i64 %val, %src_sh
  %bit1 = and i64 %bit64, 1
  %dpos = add i64 %dst_bit_off, %i
  %dbyte = lshr i64 %dpos, 3
  %dbit = and i64 %dpos, 7
  %dsh = sub i64 7, %dbit
  %dsh8 = trunc i64 %dsh to i8
  %dp = getelementptr i8, ptr %dst, i64 %dbyte
  %old = load i8, ptr %dp, align 1
  %clr_m = shl i8 1, %dsh8
  %inv_m = xor i8 %clr_m, -1
  %old_c = and i8 %old, %inv_m
  %b8 = trunc i64 %bit1 to i8
  %set_m = shl i8 %b8, %dsh8
  %new_b = or i8 %old_c, %set_m
  store i8 %new_b, ptr %dp, align 1
  %i1 = add i64 %i, 1
  br label %loop
done:
  ret void
}

define internal void @bs_copy_bits(ptr %dst, i64 %dst_bit_off, ptr %src, i64 %src_bit_off, i64 %nbits) {
entry:
  %r0 = and i64 %dst_bit_off, 7
  %r1 = and i64 %src_bit_off, 7
  %r2 = and i64 %nbits, 7
  %r01 = or i64 %r0, %r1
  %r02 = or i64 %r01, %r2
  %aligned = icmp eq i64 %r02, 0
  br i1 %aligned, label %fast, label %slow
fast:
  %db = lshr i64 %dst_bit_off, 3
  %sb = lshr i64 %src_bit_off, 3
  %nb = lshr i64 %nbits, 3
  %dp = getelementptr i8, ptr %dst, i64 %db
  %sp = getelementptr i8, ptr %src, i64 %sb
  call void @xbeam_memcpy(ptr %dp, ptr %sp, i64 %nb)
  ret void
slow:
  br label %loop
loop:
  %i = phi i64 [ 0, %slow ], [ %i1, %body ]
  %cmp = icmp slt i64 %i, %nbits
  br i1 %cmp, label %body, label %done
body:
  %spos = add i64 %src_bit_off, %i
  %sbyte = lshr i64 %spos, 3
  %sbit = and i64 %spos, 7
  %ssh = sub i64 7, %sbit
  %sp2 = getelementptr i8, ptr %src, i64 %sbyte
  %sbv = load i8, ptr %sp2, align 1
  %sbv64 = zext i8 %sbv to i64
  %sval0 = lshr i64 %sbv64, %ssh
  %bit1 = and i64 %sval0, 1
  %dpos = add i64 %dst_bit_off, %i
  %dbyte = lshr i64 %dpos, 3
  %dbit = and i64 %dpos, 7
  %dsh = sub i64 7, %dbit
  %dsh8 = trunc i64 %dsh to i8
  %dp2 = getelementptr i8, ptr %dst, i64 %dbyte
  %old = load i8, ptr %dp2, align 1
  %clr_m = shl i8 1, %dsh8
  %inv_m = xor i8 %clr_m, -1
  %old_c = and i8 %old, %inv_m
  %b8 = trunc i64 %bit1 to i8
  %set_m = shl i8 %b8, %dsh8
  %new_b = or i8 %old_c, %set_m
  store i8 %new_b, ptr %dp2, align 1
  %i1 = add i64 %i, 1
  br label %loop
done:
  ret void
}

define internal i64 @bs_slice_bits(ptr %proc, ptr %src, i64 %bit_off, i64 %nbits) {
entry:
  %r0 = and i64 %bit_off, 7
  %r1 = and i64 %nbits, 7
  %r01 = or i64 %r0, %r1
  %aligned = icmp eq i64 %r01, 0
  br i1 %aligned, label %fast, label %slow
fast:
  %boff = lshr i64 %bit_off, 3
  %blen = lshr i64 %nbits, 3
  %sp = getelementptr i8, ptr %src, i64 %boff
  %t0 = call i64 @term_make_bin(ptr %proc, ptr %sp, i64 %blen)
  ret i64 %t0
slow:
  %nbytes0 = add i64 %nbits, 7
  %nbytes = lshr i64 %nbytes0, 3
  %pg0 = add i64 %nbytes, 4096
  %pgs = lshr i64 %pg0, 12
  %tmp = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  call void @xbeam_memset(ptr %tmp, i8 0, i64 %nbytes)
  call void @bs_copy_bits(ptr %tmp, i64 0, ptr %src, i64 %bit_off, i64 %nbits)
  %t1 = call i64 @term_make_bitstring(ptr %proc, ptr %tmp, i64 %nbits)
  call void @hal_free_pages(ptr %tmp, i64 %pgs)
  ret i64 %t1
}

define internal i1 @bs_streq(ptr %p, i64 %len, ptr %cp, i64 %clen) {
entry:
  %le = icmp eq i64 %len, %clen
  br i1 %le, label %cmp, label %no
cmp:
  %r = call i64 @xbeam_memcmp(ptr %p, ptr %cp, i64 %len)
  %eq = icmp eq i64 %r, 0
  ret i1 %eq
no:
  ret i1 false
}

declare i64  @jit_is_enabled()
declare i64  @jit_enter(ptr, ptr)

; Persistent per-PID catch stack (survives YIELD/WAIT across slices; lock-free per PID)
; Indexed by ((pid >> 4) & 1023) * 16 + sp
@g_catch_sp    = internal global [1024 x i64] zeroinitializer, align 8
@g_catch_stops = internal global [16384 x i64] zeroinitializer, align 8
@g_catch_mods  = internal global [16384 x ptr] zeroinitializer, align 8
@g_catch_lbls  = internal global [16384 x i64] zeroinitializer, align 8

; =============================================================================
; Operand Evaluation & Register Storage Helpers
; =============================================================================

define internal i64 @eval_src(ptr %proc, ptr %mod, i64 %tag, i64 %val) {
entry:
  switch i64 %tag, label %ret_nil [
    i64 0,  label %t_int
    i64 1,  label %t_int
    i64 2,  label %t_atom
    i64 3,  label %t_xreg
    i64 4,  label %t_yreg
    i64 6,  label %t_int
    i64 74, label %t_lit
    i64 75, label %t_direct
  ]
t_direct:
  ret i64 %val
t_int:
  %sh = shl i64 %val, 4
  %sm = or i64 %sh, 15
  ret i64 %sm
t_atom:
  %is_z = icmp eq i64 %val, 0
  br i1 %is_z, label %ret_nil, label %load_atom
load_atom:
  %ap = getelementptr %struct.Module, ptr %mod, i32 0, i32 2
  %atoms = load ptr, ptr %ap, align 8
  %aslot = getelementptr i64, ptr %atoms, i64 %val
  %at = load i64, ptr %aslot, align 8
  ret i64 %at
t_xreg:
  %xp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %val
  %xv = load i64, ptr %xp, align 8
  ret i64 %xv
t_yreg:
  %sp_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 6
  %stop = load ptr, ptr %sp_p, align 8
  %yidx = add i64 %val, 1
  %yp = getelementptr i64, ptr %stop, i64 %yidx
  %yv = load i64, ptr %yp, align 8
  ret i64 %yv
t_lit:
  %lp = getelementptr %struct.Module, ptr %mod, i32 0, i32 8
  %lits = load ptr, ptr %lp, align 8
  %lslot = getelementptr i64, ptr %lits, i64 %val
  %lt = load i64, ptr %lslot, align 8
  ret i64 %lt
ret_nil:
  ret i64 59
}

define internal void @store_dst(ptr %proc, i64 %tag, i64 %val, i64 %term) {
entry:
  %is_x = icmp eq i64 %tag, 3
  br i1 %is_x, label %st_x, label %chk_y
st_x:
  %xp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %val
  store i64 %term, ptr %xp, align 8
  ret void
chk_y:
  %is_y = icmp eq i64 %tag, 4
  br i1 %is_y, label %st_y, label %done
st_y:
  %sp_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 6
  %stop = load ptr, ptr %sp_p, align 8
  %yidx = add i64 %val, 1
  %yp = getelementptr i64, ptr %stop, i64 %yidx
  store i64 %term, ptr %yp, align 8
  ret void
done:
  ret void
}

define internal ptr @get_label_ptr(ptr %mod, i64 %lbl) {
entry:
  %lp = getelementptr %struct.Module, ptr %mod, i32 0, i32 10
  %labels = load ptr, ptr %lp, align 8
  %slot = getelementptr ptr, ptr %labels, i64 %lbl
  %target = load ptr, ptr %slot, align 8
  ret ptr %target
}

define internal void @ensure_heap(ptr %proc, i64 %need_words, i64 %live_x) {
entry:
  %htop_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 5
  %stop_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 6
  %htop = load ptr, ptr %htop_p, align 8
  %stop = load ptr, ptr %stop_p, align 8
  %bytes = shl i64 %need_words, 3
  %hi = ptrtoint ptr %htop to i64
  %si = ptrtoint ptr %stop to i64
  %need_end = add i64 %hi, %bytes
  %need_gc = icmp ugt i64 %need_end, %si
  br i1 %need_gc, label %do_gc, label %ok
do_gc:
  %rc = call i64 @gc_collect(ptr %proc, i64 %need_words, i64 %live_x)
  br label %ok
ok:
  ret void
}

define internal void @mbuf_lock_acquire(ptr %proc) {
entry:
  %lp = getelementptr %struct.Process, ptr %proc, i32 0, i32 22
  br label %spin
spin:
  %res = cmpxchg ptr %lp, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %res, 1
  br i1 %ok, label %done, label %spin
done:
  ret void
}

define internal void @mbuf_lock_release(ptr %proc) {
entry:
  %lp = getelementptr %struct.Process, ptr %proc, i32 0, i32 22
  store atomic i64 0, ptr %lp release, align 8
  ret void
}

; =============================================================================
; Top-Level Slice Executor with JIT Dispatch Hook (@beam_exec_slice)
; Returns: 0=YIELD, 1=WAIT, 2=EXIT, 3=TRAP
; =============================================================================

define i64 @beam_exec_slice(ptr %proc) {
entry:
  %jit_on = call i64 @jit_is_enabled()
  %use_jit = icmp ne i64 %jit_on, 0
  br i1 %use_jit, label %try_jit, label %run_interp

try_jit:
  %mod_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 14
  %mod = load ptr, ptr %mod_p, align 8
  %has_mod = icmp ne ptr %mod, null
  br i1 %has_mod, label %chk_jbuf, label %run_interp

chk_jbuf:
  %jbuf_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 13
  %jbuf = load ptr, ptr %jbuf_p, align 8
  %has_jbuf = icmp ne ptr %jbuf, null
  br i1 %has_jbuf, label %chk_ip_jit, label %run_interp

chk_ip_jit:
  %ip_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 13
  %ip = load ptr, ptr %ip_p, align 8
  %ip_i = ptrtoint ptr %ip to i64
  %jbase_p = getelementptr %struct.JitBuffer, ptr %jbuf, i32 0, i32 0
  %jcap_p  = getelementptr %struct.JitBuffer, ptr %jbuf, i32 0, i32 1
  %jbase = load ptr, ptr %jbase_p, align 8
  %jcap  = load i64, ptr %jcap_p, align 8
  %jbase_i = ptrtoint ptr %jbase to i64
  %jend_i = add i64 %jbase_i, %jcap
  %in1 = icmp uge i64 %ip_i, %jbase_i
  %in2 = icmp ult i64 %ip_i, %jend_i
  %ip_is_jit = and i1 %in1, %in2
  br i1 %ip_is_jit, label %enter_jit_direct, label %chk_export_jit

enter_jit_direct:
  %jrc1 = call i64 @jit_enter(ptr %proc, ptr %ip)
  ret i64 %jrc1

chk_export_jit:
  ; Only enter export->jit_ptr directly when cp == null and stack is empty (stop == hend)
  ; so JIT never returns to an interpreter bytecode CP!
  %cj_cp_p   = getelementptr %struct.Process, ptr %proc, i32 0, i32 12
  %cj_stop_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 6
  %cj_hend_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 7
  %cj_cp     = load ptr, ptr %cj_cp_p, align 8
  %cj_stop   = load ptr, ptr %cj_stop_p, align 8
  %cj_hend   = load ptr, ptr %cj_hend_p, align 8
  %cj_cp_ok  = icmp eq ptr %cj_cp, null
  %cj_st_ok  = icmp eq ptr %cj_stop, %cj_hend
  %cj_clean  = and i1 %cj_cp_ok, %cj_st_ok
  br i1 %cj_clean, label %chk_export_jit_scan, label %run_interp

chk_export_jit_scan:
  ; Check if proc->ip matches any export with jit_ptr != null
  %nexp_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 3
  %exps_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 4
  %nexp = load i64, ptr %nexp_p, align 8
  %exps = load ptr, ptr %exps_p, align 8
  br label %exp_jit_loop

exp_jit_loop:
  %ei = phi i64 [ 0, %chk_export_jit_scan ], [ %ei_n, %exp_jit_cont ]
  %ecmp = icmp slt i64 %ei, %nexp
  br i1 %ecmp, label %exp_jit_body, label %run_interp
exp_jit_body:
  %ep = getelementptr %struct.Export, ptr %exps, i64 %ei
  %ecp_p = getelementptr %struct.Export, ptr %ep, i32 0, i32 5
  %ejp_p = getelementptr %struct.Export, ptr %ep, i32 0, i32 6
  %ecp = load ptr, ptr %ecp_p, align 8
  %ejp = load ptr, ptr %ejp_p, align 8
  %cp_eq = icmp eq ptr %ecp, %ip
  %jp_nn = icmp ne ptr %ejp, null
  %hit = and i1 %cp_eq, %jp_nn
  br i1 %hit, label %enter_jit_exp, label %exp_jit_cont
enter_jit_exp:
  %jrc2 = call i64 @jit_enter(ptr %proc, ptr %ejp)
  ret i64 %jrc2
exp_jit_cont:
  %ei_n = add i64 %ei, 1
  br label %exp_jit_loop

run_interp:
  %irc = call i64 @beam_interp_fallback(ptr %proc)
  ret i64 %irc
}

; =============================================================================
; Synchronous Fun Invoker (used by lists:map/2, lists:foldl/3, lists:foreach/2)
; =============================================================================

define i64 @beam_call_fun_sync(ptr %proc, i64 %fun_term, i64 %arity, ptr %args) {
entry:
  %ip_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 13
  %cp_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 12
  %mod_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 14
  %fc_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 2

  %saved_ip  = load ptr, ptr %ip_p, align 8
  %saved_cp  = load ptr, ptr %cp_p, align 8
  %saved_mod = load ptr, ptr %mod_p, align 8
  %saved_x   = alloca [8 x i64], align 8

  br label %save_x
save_x:
  %si = phi i64 [ 0, %entry ], [ %si_n, %save_x ]
  %sxp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %si
  %sxv = load i64, ptr %sxp, align 8
  %sdp = getelementptr [8 x i64], ptr %saved_x, i64 0, i64 %si
  store i64 %sxv, ptr %sdp, align 8
  %si_n = add i64 %si, 1
  %scmp = icmp slt i64 %si_n, 8
  br i1 %scmp, label %save_x, label %load_args

load_args:
  br label %arg_loop
arg_loop:
  %ai = phi i64 [ 0, %load_args ], [ %ai_n, %arg_body ]
  %acmp = icmp slt i64 %ai, %arity
  br i1 %acmp, label %arg_body, label %unpack_fun
arg_body:
  %ap = getelementptr i64, ptr %args, i64 %ai
  %av = load i64, ptr %ap, align 8
  %xp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %ai
  store i64 %av, ptr %xp, align 8
  %ai_n = add i64 %ai, 1
  br label %arg_loop

unpack_fun:
  %fpt = and i64 %fun_term, 3
  %fisbox = icmp eq i64 %fpt, 2
  br i1 %fisbox, label %chk_fhdr, label %cfs_badfun
chk_fhdr:
  %faddr = and i64 %fun_term, -4
  %fp = inttoptr i64 %faddr to ptr
  %fhdr = load i64, ptr %fp, align 8
  %fsub = and i64 %fhdr, 63
  %fisfun = icmp eq i64 %fsub, 20
  br i1 %fisfun, label %chk_fmeta, label %cfs_badfun
cfs_badfun:
  %cbf_at = call i64 @atom_intern(ptr @.a_badfun, i64 6)
  %cbf_t  = call i64 @make_tuple2(ptr %proc, i64 %cbf_at, i64 %fun_term)
  %cbf_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %cbf_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cbf_cp, align 8
  store i64 %cbf_t, ptr %cbf_rp, align 8
  br label %cfs_restore_err
chk_fmeta:
  %fmeta_p = getelementptr i64, ptr %fp, i64 1
  %fent_p  = getelementptr i64, ptr %fp, i64 2
  %fmeta = load i64, ptr %fmeta_p, align 8
  %fexp_ar = and i64 %fmeta, 4294967295
  %far_ok = icmp eq i64 %fexp_ar, %arity
  br i1 %far_ok, label %chk_expfun, label %cfs_badarity
cfs_badarity:
  %cba_at = call i64 @atom_intern(ptr @.a_badarity, i64 8)
  %cba_t  = call i64 @make_tuple2(ptr %proc, i64 %cba_at, i64 %fun_term)
  %cba_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %cba_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cba_cp, align 8
  store i64 %cba_t, ptr %cba_rp, align 8
  br label %cfs_restore_err
chk_expfun:
  %fis_exp = icmp slt i64 %fmeta, 0
  br i1 %fis_exp, label %cfs_expfun, label %cfs_localfun
cfs_expfun:
  %cef_m = load i64, ptr %fent_p, align 8
  %cef_fp = getelementptr i64, ptr %fp, i64 3
  %cef_f = load i64, ptr %cef_fp, align 8
  %cef_nat = call i64 @bif_is_native_override(i64 %cef_m, i64 %cef_f, i64 %arity)
  %cef_unat = icmp ne i64 %cef_nat, 0
  br i1 %cef_unat, label %cef_bif, label %cef_try_erl
cef_try_erl:
  %cef_exp = call ptr @beam_find_export(i64 %cef_m, i64 %cef_f, i64 %arity)
  %cef_hexp = icmp ne ptr %cef_exp, null
  br i1 %cef_hexp, label %cef_erl, label %cef_bif
cef_erl:
  %cef_emp = getelementptr %struct.Export, ptr %cef_exp, i32 0, i32 4
  %cef_ecp = getelementptr %struct.Export, ptr %cef_exp, i32 0, i32 5
  %cef_em = load ptr, ptr %cef_emp, align 8
  %cef_ec = load ptr, ptr %cef_ecp, align 8
  store ptr %cef_ec, ptr %ip_p, align 8
  store ptr null, ptr %cp_p, align 8
  store ptr %cef_em, ptr %mod_p, align 8
  br label %exec_loop
cef_bif:
  %cef_br = call i64 @bif_dispatch(ptr %proc, i64 %cef_m, i64 %cef_f, i64 %arity)
  %cef_bexc = icmp eq i64 %cef_br, 0
  br i1 %cef_bexc, label %cfs_restore_err, label %cef_bok
cef_bok:
  %cef_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  store i64 %cef_br, ptr %cef_x0p, align 8
  br label %grab_res
cfs_restore_err:
  br label %restore_x_err
restore_x_err:
  %rei = phi i64 [ 0, %cfs_restore_err ], [ %rei_n, %restore_x_err ]
  %resp = getelementptr [8 x i64], ptr %saved_x, i64 0, i64 %rei
  %rexv = load i64, ptr %resp, align 8
  %rexp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %rei
  store i64 %rexv, ptr %rexp, align 8
  %rei_n = add i64 %rei, 1
  %recmp = icmp slt i64 %rei_n, 8
  br i1 %recmp, label %restore_x_err, label %restore_ctx_err
restore_ctx_err:
  store ptr %saved_ip, ptr %ip_p, align 8
  store ptr %saved_cp, ptr %cp_p, align 8
  store ptr %saved_mod, ptr %mod_p, align 8
  ret i64 0
cfs_localfun:
  %fent_i = load i64, ptr %fent_p, align 8
  %fent = inttoptr i64 %fent_i to ptr
  %nfree = lshr i64 %fmeta, 32
  br label %free_loop
free_loop:
  %fi = phi i64 [ 0, %cfs_localfun ], [ %fi_n, %free_body ]
  %fcmp = icmp slt i64 %fi, %nfree
  br i1 %fcmp, label %free_body, label %run_fun
free_body:
  %fsrc_off = add i64 3, %fi
  %fsrc_p = getelementptr i64, ptr %fp, i64 %fsrc_off
  %fv = load i64, ptr %fsrc_p, align 8
  %fdst_idx = add i64 %arity, %fi
  %fxp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %fdst_idx
  store i64 %fv, ptr %fxp, align 8
  %fi_n = add i64 %fi, 1
  br label %free_loop

run_fun:
  store ptr %fent, ptr %ip_p, align 8
  store ptr null, ptr %cp_p, align 8
  %fmod = call ptr @beam_module_for_ip(ptr %fent)
  %has_fmod = icmp ne ptr %fmod, null
  %use_mod = select i1 %has_fmod, ptr %fmod, ptr %saved_mod
  store ptr %use_mod, ptr %mod_p, align 8
  br label %exec_loop
exec_loop:
  store i64 4000, ptr %fc_p, align 8
  %rc = call i64 @beam_exec_slice(ptr %proc)
  %done_f = icmp eq i64 %rc, 2
  br i1 %done_f, label %grab_res, label %exec_loop

grab_res:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %res = load i64, ptr %x0p, align 8
  br label %restore_x
restore_x:
  %ri = phi i64 [ 0, %grab_res ], [ %ri_n, %restore_x ]
  %rsp = getelementptr [8 x i64], ptr %saved_x, i64 0, i64 %ri
  %rxv = load i64, ptr %rsp, align 8
  %rxp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %ri
  store i64 %rxv, ptr %rxp, align 8
  %ri_n = add i64 %ri, 1
  %rcmp = icmp slt i64 %ri_n, 8
  br i1 %rcmp, label %restore_x, label %restore_ctx

restore_ctx:
  store ptr %saved_ip, ptr %ip_p, align 8
  store ptr %saved_cp, ptr %cp_p, align 8
  store ptr %saved_mod, ptr %mod_p, align 8
  ret i64 %res
}

; Synchronous MFA invoker (used by erlang:apply/3)
define i64 @beam_call_mfa_sync(ptr %proc, i64 %mod_atom, i64 %fun_atom, i64 %args_list) {
entry:
  %args_arr = alloca [16 x i64], align 8
  br label %unpack_loop
unpack_loop:
  %cur = phi i64 [ %args_list, %entry ], [ %tl, %unpack_step ]
  %cnt = phi i64 [ 0, %entry ], [ %cnt1, %unpack_step ]
  %pt = and i64 %cur, 3
  %isl = icmp eq i64 %pt, 1
  br i1 %isl, label %unpack_step, label %lookup
unpack_step:
  %la = and i64 %cur, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %ap = getelementptr [16 x i64], ptr %args_arr, i64 0, i64 %cnt
  store i64 %hd, ptr %ap, align 8
  %cnt1 = add i64 %cnt, 1
  br label %unpack_loop

lookup:
  %ip_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 13
  %cp_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 12
  %mod_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 14
  %fc_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 2
  %saved_ip  = load ptr, ptr %ip_p, align 8
  %saved_cp  = load ptr, ptr %cp_p, align 8
  %saved_mod = load ptr, ptr %mod_p, align 8
  %saved_x   = alloca [16 x i64], align 8

  br label %svx_loop
svx_loop:
  %si = phi i64 [ 0, %lookup ], [ %si1, %svx_loop ]
  %sxp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %si
  %sxv = load i64, ptr %sxp, align 8
  %sdp = getelementptr [16 x i64], ptr %saved_x, i64 0, i64 %si
  store i64 %sxv, ptr %sdp, align 8
  %si1 = add i64 %si, 1
  %scmp = icmp slt i64 %si1, 16
  br i1 %scmp, label %svx_loop, label %ldx_loop

ldx_loop:
  %li = phi i64 [ 0, %svx_loop ], [ %li1, %ldx_body ]
  %lcmp = icmp slt i64 %li, %cnt
  br i1 %lcmp, label %ldx_body, label %dispatch_mfa
ldx_body:
  %lap = getelementptr [16 x i64], ptr %args_arr, i64 0, i64 %li
  %lav = load i64, ptr %lap, align 8
  %lxp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %li
  store i64 %lav, ptr %lxp, align 8
  %li1 = add i64 %li, 1
  br label %ldx_loop

dispatch_mfa:
  %exp = call ptr @beam_find_export(i64 %mod_atom, i64 %fun_atom, i64 %cnt)
  %has_exp = icmp ne ptr %exp, null
  br i1 %has_exp, label %run_erl, label %run_bif

run_bif:
  %br = call i64 @bif_dispatch(ptr %proc, i64 %mod_atom, i64 %fun_atom, i64 %cnt)
  br label %restore_x

run_erl:
  %em_p = getelementptr %struct.Export, ptr %exp, i32 0, i32 4
  %ec_p = getelementptr %struct.Export, ptr %exp, i32 0, i32 5
  %emod = load ptr, ptr %em_p, align 8
  %ecode = load ptr, ptr %ec_p, align 8
  store ptr %emod, ptr %mod_p, align 8
  store ptr %ecode, ptr %ip_p, align 8
  store ptr null, ptr %cp_p, align 8
  br label %exec_mfa
exec_mfa:
  store i64 4000, ptr %fc_p, align 8
  %rc = call i64 @beam_exec_slice(ptr %proc)
  %done_m = icmp eq i64 %rc, 2
  br i1 %done_m, label %grab_mfa, label %exec_mfa
grab_mfa:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %er = load i64, ptr %x0p, align 8
  br label %restore_x

restore_x:
  %res = phi i64 [ %br, %run_bif ], [ %er, %grab_mfa ]
  br label %rsx_loop
rsx_loop:
  %ri = phi i64 [ 0, %restore_x ], [ %ri1, %rsx_loop ]
  %rsp = getelementptr [16 x i64], ptr %saved_x, i64 0, i64 %ri
  %rxv = load i64, ptr %rsp, align 8
  %rxp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %ri
  store i64 %rxv, ptr %rxp, align 8
  %ri1 = add i64 %ri, 1
  %rcmp = icmp slt i64 %ri1, 16
  br i1 %rcmp, label %rsx_loop, label %rs_ctx
rs_ctx:
  store ptr %saved_ip, ptr %ip_p, align 8
  store ptr %saved_cp, ptr %cp_p, align 8
  store ptr %saved_mod, ptr %mod_p, align 8
  ret i64 %res
}

; =============================================================================
; Main BEAM Bytecode Interpreter Loop (@beam_interp_fallback)
; Also called directly by JIT when falling back on an un-JITted opcode!
; =============================================================================

define i64 @beam_interp_fallback(ptr %proc) {
entry:
  %r = call i64 @beam_interp_run_impl(ptr %proc, i64 0)
  ret i64 %r
}

; Single-instruction bytecode execution helper for JIT (e.g. binary matching/construction,
; update_record, build_stacktrace, raw_raise, badrecord, gc_bif3).
; Returns: 0 = fallthrough to %next_bc_ip, 1 = jumped to fail label, -1 = exception raised.
define i64 @beam_interp_exec_one(ptr %proc, ptr %mod, ptr %bc_ip, ptr %next_bc_ip) {
entry:
  %ip_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 13
  %mod_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 14
  %saved_ip  = load ptr, ptr %ip_p, align 8
  %saved_mod = load ptr, ptr %mod_p, align 8
  store ptr %bc_ip, ptr %ip_p, align 8
  store ptr %mod, ptr %mod_p, align 8
  %rc = call i64 @beam_interp_run_impl(ptr %proc, i64 1)
  %end_ip = load ptr, ptr %ip_p, align 8
  store ptr %saved_ip, ptr %ip_p, align 8
  store ptr %saved_mod, ptr %mod_p, align 8
  %is_exc = icmp eq i64 %rc, 2
  br i1 %is_exc, label %ret_exc, label %chk_fall
ret_exc:
  ret i64 -1
chk_fall:
  %is_next = icmp eq ptr %end_ip, %next_bc_ip
  br i1 %is_next, label %ret_ok, label %ret_fail
ret_ok:
  ret i64 0
ret_fail:
  ret i64 1
}

define internal i64 @beam_interp_run_impl(ptr %proc, i64 %single_step) {
entry:
  %step_done = alloca i64, align 8
  store i64 0, ptr %step_done, align 8
  %ip_slot  = alloca ptr, align 8
  %mod_slot = alloca ptr, align 8
  %t0 = alloca i64, align 8
  %v0 = alloca i64, align 8
  %t1 = alloca i64, align 8
  %v1 = alloca i64, align 8
  %t2 = alloca i64, align 8
  %v2 = alloca i64, align 8
  %t3 = alloca i64, align 8
  %v3 = alloca i64, align 8
  %t4 = alloca i64, align 8
  %v4 = alloca i64, align 8
  %t5 = alloca i64, align 8
  %v5 = alloca i64, align 8
  %t6 = alloca i64, align 8
  %v6 = alloca i64, align 8
  %t7 = alloca i64, align 8
  %v7 = alloca i64, align 8
  %bcb_buf_p = alloca ptr, align 8
  %bcb_pgs_p = alloca i64, align 8
  %cur_line_idx = alloca i64, align 8
  store i64 0, ptr %cur_line_idx, align 8
  %ap3_nl  = alloca i64, align 8
  %ap3_arr = alloca [16 x i64], align 8
  %from_catch_exc = alloca i64, align 8
  store i64 0, ptr %from_catch_exc, align 8
  %hmf_tmp      = alloca i64, align 8
  %gme_val_slot = alloca i64, align 8
  %bm_nlen_slot = alloca i64, align 8
  %bcb_pos      = alloca i64, align 8
  %bcb_nlen     = alloca i64, align 8
  %proc_pid_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 0
  %proc_pid   = load i64, ptr %proc_pid_p, align 8
  %pid_raw    = lshr i64 %proc_pid, 4
  %pid_slot   = and i64 %pid_raw, 1023
  %c_sp       = getelementptr [1024 x i64], ptr @g_catch_sp, i64 0, i64 %pid_slot
  %c_base     = shl i64 %pid_slot, 4

  %proc_ip_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 13
  %proc_cp_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 12
  %proc_mod_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 14
  %proc_fc_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 2
  %proc_st_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 6
  %proc_he_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 7

  %init_ip  = load ptr, ptr %proc_ip_p, align 8
  %init_mod = load ptr, ptr %proc_mod_p, align 8
  store ptr %init_ip, ptr %ip_slot, align 8
  store ptr %init_mod, ptr %mod_slot, align 8
  br label %dispatch

dispatch:
  %cur_ip = load ptr, ptr %ip_slot, align 8
  %is_ss = icmp ne i64 %single_step, 0
  br i1 %is_ss, label %ss_check, label %dispatch_go

ss_check:
  %sd_v = load i64, ptr %step_done, align 8
  %sd_done = icmp ne i64 %sd_v, 0
  br i1 %sd_done, label %ss_finish, label %ss_mark

ss_finish:
  store ptr %cur_ip, ptr %proc_ip_p, align 8
  ret i64 0

ss_mark:
  store i64 1, ptr %step_done, align 8
  br label %dispatch_go

dispatch_go:
  %op8 = load i8, ptr %cur_ip, align 1
  %next_ip0 = getelementptr i8, ptr %cur_ip, i64 1
  store ptr %next_ip0, ptr %ip_slot, align 8
  %op = zext i8 %op8 to i64
  %mod = load ptr, ptr %mod_slot, align 8

  switch i64 %op, label %op_unknown [
    i64 1,   label %op_label
    i64 2,   label %op_func_info
    i64 3,   label %op_int_code_end
    i64 4,   label %op_call
    i64 5,   label %op_call_last
    i64 6,   label %op_call_only
    i64 7,   label %op_call_ext
    i64 8,   label %op_call_ext_last
    i64 9,   label %op_bif0
    i64 10,  label %op_bif1
    i64 11,  label %op_bif2
    i64 12,  label %op_allocate
    i64 13,  label %op_allocate_heap
    i64 14,  label %op_allocate_zero
    i64 15,  label %op_allocate_heap_zero
    i64 16,  label %op_test_heap
    i64 17,  label %op_init
    i64 18,  label %op_deallocate
    i64 19,  label %op_return
    i64 20,  label %op_send
    i64 21,  label %op_remove_message
    i64 22,  label %op_timeout
    i64 23,  label %op_loop_rec
    i64 24,  label %op_loop_rec_end
    i64 25,  label %op_wait
    i64 26,  label %op_wait_timeout
    i64 39,  label %op_is_lt
    i64 40,  label %op_is_ge
    i64 41,  label %op_is_eq
    i64 42,  label %op_is_ne
    i64 43,  label %op_is_eq_exact
    i64 44,  label %op_is_ne_exact
    i64 45,  label %op_is_integer
    i64 46,  label %op_is_float
    i64 47,  label %op_is_number
    i64 48,  label %op_is_atom
    i64 49,  label %op_is_pid
    i64 50,  label %op_is_reference
    i64 51,  label %op_is_port
    i64 52,  label %op_is_nil
    i64 53,  label %op_is_binary
    i64 55,  label %op_is_list
    i64 56,  label %op_is_nonempty_list
    i64 57,  label %op_is_tuple
    i64 58,  label %op_test_arity
    i64 59,  label %op_select_val
    i64 60,  label %op_select_tuple_arity
    i64 61,  label %op_jump
    i64 62,  label %op_catch
    i64 63,  label %op_catch_end
    i64 64,  label %op_move
    i64 65,  label %op_get_list
    i64 66,  label %op_get_tuple_element
    i64 67,  label %op_set_tuple_element
    i64 69,  label %op_put_list
    i64 72,  label %op_badmatch
    i64 73,  label %op_if_end
    i64 74,  label %op_case_end
    i64 75,  label %op_call_fun
    i64 77,  label %op_is_function
    i64 78,  label %op_call_ext_only
    i64 94,  label %op_fclearerror
    i64 95,  label %op_fcheckerror
    i64 96,  label %op_fmove
    i64 97,  label %op_fconv
    i64 98,  label %op_fadd
    i64 99,  label %op_fsub
    i64 100, label %op_fmul
    i64 101, label %op_fdiv
    i64 102, label %op_fnegate
    i64 104, label %op_try
    i64 105, label %op_try_end
    i64 106, label %op_try_case
    i64 107, label %op_try_case_end
    i64 108, label %op_raise
    i64 112, label %op_apply
    i64 113, label %op_apply_last
    i64 114, label %op_is_boolean
    i64 115, label %op_is_function2
    i64 119, label %op_bs_get_binary2
    i64 120, label %op_bs_skip_bits2
    i64 121, label %op_bs_test_tail2
    i64 124, label %op_gc_bif1
    i64 125, label %op_gc_bif2
    i64 129, label %op_is_bitstr
    i64 131, label %op_bs_test_unit
    i64 132, label %op_bs_match_string
    i64 133, label %op_bs_init_writable
    i64 136, label %op_trim
    i64 149, label %dispatch
    i64 150, label %op_skip1
    i64 151, label %op_skip1
    i64 152, label %op_gc_bif3
    i64 153, label %op_line
    i64 154, label %op_put_map_assoc
    i64 155, label %op_put_map_exact
    i64 156, label %op_is_map
    i64 157, label %op_has_map_fields
    i64 158, label %op_get_map_elements
    i64 159, label %op_is_tagged_tuple
    i64 160, label %op_build_stacktrace
    i64 161, label %op_raw_raise
    i64 162, label %op_get_hd
    i64 163, label %op_get_tl
    i64 164, label %op_put_tuple2
    i64 165, label %op_bs_get_tail
    i64 166, label %op_bs_start_match3
    i64 167, label %op_bs_get_position
    i64 168, label %op_bs_set_position
    i64 169, label %op_swap
    i64 170, label %op_bs_start_match4
    i64 171, label %op_make_fun3
    i64 172, label %op_init_yregs
    i64 173, label %op_skip2
    i64 174, label %op_skip1
    i64 175, label %op_recv_marker_reserve
    i64 176, label %op_recv_marker_use
    i64 177, label %op_bs_create_bin
    i64 178, label %op_call_fun2
    i64 179, label %dispatch
    i64 180, label %op_badrecord
    i64 181, label %op_update_record
    i64 182, label %op_bs_match
    i64 183, label %op_executable_line
    i64 184, label %op_skip4
  ]

; --- Metadata / No-op skips ---
op_label:
  call void @beam_skip_operand(ptr %ip_slot)
  br label %dispatch

op_skip1:
  call void @beam_skip_operand(ptr %ip_slot)
  br label %dispatch

op_skip2:
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_skip_operand(ptr %ip_slot)
  br label %dispatch

op_skip4:
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_skip_operand(ptr %ip_slot)
  br label %dispatch

op_func_info:
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_skip_operand(ptr %ip_slot)
  ; Reaching func_info means function_clause!
  %fi_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %fi_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %fi_cp, align 8 ; error
  store i64 523, ptr %fi_rp, align 8 ; function_clause
  br label %handle_exception

op_int_code_end:
  br label %exit_proc

; --- Move & Swap ---
op_move:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %mv_t0 = load i64, ptr %t0, align 8
  %mv_v0 = load i64, ptr %v0, align 8
  %mv_t1 = load i64, ptr %t1, align 8
  %mv_v1 = load i64, ptr %v1, align 8
  %mv_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %mv_t0, i64 %mv_v0)
  call void @store_dst(ptr %proc, i64 %mv_t1, i64 %mv_v1, i64 %mv_val)
  br label %dispatch

op_swap:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %sw_t0 = load i64, ptr %t0, align 8
  %sw_v0 = load i64, ptr %v0, align 8
  %sw_t1 = load i64, ptr %t1, align 8
  %sw_v1 = load i64, ptr %v1, align 8
  %sw_a = call i64 @eval_src(ptr %proc, ptr %mod, i64 %sw_t0, i64 %sw_v0)
  %sw_b = call i64 @eval_src(ptr %proc, ptr %mod, i64 %sw_t1, i64 %sw_v1)
  call void @store_dst(ptr %proc, i64 %sw_t0, i64 %sw_v0, i64 %sw_b)
  call void @store_dst(ptr %proc, i64 %sw_t1, i64 %sw_v1, i64 %sw_a)
  br label %dispatch

; --- Stack Management ---
op_allocate:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; StackNeed
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Live
  %al_n = load i64, ptr %v0, align 8
  %al_live = load i64, ptr %v1, align 8
  %al_words = add i64 %al_n, 1
  call void @ensure_heap(ptr %proc, i64 %al_words, i64 %al_live)
  %al_st = load ptr, ptr %proc_st_p, align 8
  %al_bytes = shl i64 %al_words, 3
  %al_sti = ptrtoint ptr %al_st to i64
  %al_new_i = sub i64 %al_sti, %al_bytes
  %al_new = inttoptr i64 %al_new_i to ptr
  store ptr %al_new, ptr %proc_st_p, align 8
  %al_cp = load ptr, ptr %proc_cp_p, align 8
  %al_cpi = ptrtoint ptr %al_cp to i64
  store i64 %al_cpi, ptr %al_new, align 8
  store ptr null, ptr %proc_cp_p, align 8
  br label %dispatch

op_allocate_heap:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; StackNeed
  call void @beam_skip_operand(ptr %ip_slot)                     ; HeapNeed (int or {alloc,[...]})
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Live
  %ah_n = load i64, ptr %v0, align 8
  %ah_live = load i64, ptr %v2, align 8
  %ah_need_w = add i64 %ah_n, 32
  call void @ensure_heap(ptr %proc, i64 %ah_need_w, i64 %ah_live)
  %ah_words = add i64 %ah_n, 1
  %ah_st = load ptr, ptr %proc_st_p, align 8
  %ah_bytes = shl i64 %ah_words, 3
  %ah_sti = ptrtoint ptr %ah_st to i64
  %ah_new_i = sub i64 %ah_sti, %ah_bytes
  %ah_new = inttoptr i64 %ah_new_i to ptr
  store ptr %ah_new, ptr %proc_st_p, align 8
  %ah_cp = load ptr, ptr %proc_cp_p, align 8
  %ah_cpi = ptrtoint ptr %ah_cp to i64
  store i64 %ah_cpi, ptr %ah_new, align 8
  store ptr null, ptr %proc_cp_p, align 8
  br label %dispatch

op_allocate_zero:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %az_n = load i64, ptr %v0, align 8
  %az_live = load i64, ptr %v1, align 8
  %az_words = add i64 %az_n, 1
  call void @ensure_heap(ptr %proc, i64 %az_words, i64 %az_live)
  %az_st = load ptr, ptr %proc_st_p, align 8
  %az_bytes = shl i64 %az_words, 3
  %az_sti = ptrtoint ptr %az_st to i64
  %az_new_i = sub i64 %az_sti, %az_bytes
  %az_new = inttoptr i64 %az_new_i to ptr
  store ptr %az_new, ptr %proc_st_p, align 8
  %az_cp = load ptr, ptr %proc_cp_p, align 8
  %az_cpi = ptrtoint ptr %az_cp to i64
  store i64 %az_cpi, ptr %az_new, align 8
  store ptr null, ptr %proc_cp_p, align 8
  br label %az_loop
az_loop:
  %azi = phi i64 [ 1, %op_allocate_zero ], [ %azi1, %az_body ]
  %azc = icmp sle i64 %azi, %az_n
  br i1 %azc, label %az_body, label %dispatch
az_body:
  %azp = getelementptr i64, ptr %az_new, i64 %azi
  store i64 59, ptr %azp, align 8
  %azi1 = add i64 %azi, 1
  br label %az_loop

op_allocate_heap_zero:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %ahz_n = load i64, ptr %v0, align 8
  %ahz_live = load i64, ptr %v2, align 8
  %ahz_words = add i64 %ahz_n, 1
  %ahz_need = add i64 %ahz_words, 16
  call void @ensure_heap(ptr %proc, i64 %ahz_need, i64 %ahz_live)
  %ahz_st = load ptr, ptr %proc_st_p, align 8
  %ahz_bytes = shl i64 %ahz_words, 3
  %ahz_sti = ptrtoint ptr %ahz_st to i64
  %ahz_new_i = sub i64 %ahz_sti, %ahz_bytes
  %ahz_new = inttoptr i64 %ahz_new_i to ptr
  store ptr %ahz_new, ptr %proc_st_p, align 8
  %ahz_cp = load ptr, ptr %proc_cp_p, align 8
  %ahz_cpi = ptrtoint ptr %ahz_cp to i64
  store i64 %ahz_cpi, ptr %ahz_new, align 8
  store ptr null, ptr %proc_cp_p, align 8
  br label %ahz_loop
ahz_loop:
  %ahzi = phi i64 [ 1, %op_allocate_heap_zero ], [ %ahzi1, %ahz_body ]
  %ahzc = icmp sle i64 %ahzi, %ahz_n
  br i1 %ahzc, label %ahz_body, label %dispatch
ahz_body:
  %ahzp = getelementptr i64, ptr %ahz_new, i64 %ahzi
  store i64 59, ptr %ahzp, align 8
  %ahzi1 = add i64 %ahzi, 1
  br label %ahz_loop

op_test_heap:
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %th_live = load i64, ptr %v1, align 8
  call void @ensure_heap(ptr %proc, i64 32, i64 %th_live)
  br label %dispatch

op_init:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %in_t = load i64, ptr %t0, align 8
  %in_v = load i64, ptr %v0, align 8
  call void @store_dst(ptr %proc, i64 %in_t, i64 %in_v, i64 59)
  br label %dispatch

op_init_yregs:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; {list, [y...]}
  %iy_n = load i64, ptr %v0, align 8
  br label %iy_loop
iy_loop:
  %iyi = phi i64 [ 0, %op_init_yregs ], [ %iyi1, %iy_body ]
  %iyc = icmp slt i64 %iyi, %iy_n
  br i1 %iyc, label %iy_body, label %dispatch
iy_body:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %iy_t = load i64, ptr %t1, align 8
  %iy_v = load i64, ptr %v1, align 8
  call void @store_dst(ptr %proc, i64 %iy_t, i64 %iy_v, i64 59)
  %iyi1 = add i64 %iyi, 1
  br label %iy_loop

op_deallocate:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %da_n = load i64, ptr %v0, align 8
  %da_st = load ptr, ptr %proc_st_p, align 8
  %da_cpi = load i64, ptr %da_st, align 8
  %da_cp = inttoptr i64 %da_cpi to ptr
  store ptr %da_cp, ptr %proc_cp_p, align 8
  %da_words = add i64 %da_n, 1
  %da_bytes = shl i64 %da_words, 3
  %da_sti = ptrtoint ptr %da_st to i64
  %da_new_i = add i64 %da_sti, %da_bytes
  %da_new = inttoptr i64 %da_new_i to ptr
  store ptr %da_new, ptr %proc_st_p, align 8
  br label %dispatch

op_trim:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; N
  call void @beam_skip_operand(ptr %ip_slot) ; Remaining
  %tr_n = load i64, ptr %v0, align 8
  %tr_st = load ptr, ptr %proc_st_p, align 8
  %tr_cp = load i64, ptr %tr_st, align 8
  %tr_bytes = shl i64 %tr_n, 3
  %tr_sti = ptrtoint ptr %tr_st to i64
  %tr_new_i = add i64 %tr_sti, %tr_bytes
  %tr_new = inttoptr i64 %tr_new_i to ptr
  store i64 %tr_cp, ptr %tr_new, align 8
  store ptr %tr_new, ptr %proc_st_p, align 8
  br label %dispatch

; --- Control Flow & Calls ---
op_return:
  %ret_cp = load ptr, ptr %proc_cp_p, align 8
  %is_top = icmp eq ptr %ret_cp, null
  br i1 %is_top, label %exit_proc, label %do_ret
do_ret:
  store ptr null, ptr %proc_cp_p, align 8
  store ptr %ret_cp, ptr %ip_slot, align 8
  ; Fast check: is ret_cp still inside current module?
  %rc_code_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 11
  %rc_clen_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 12
  %rc_code = load ptr, ptr %rc_code_p, align 8
  %rc_clen = load i64, ptr %rc_clen_p, align 8
  %rc_cpi = ptrtoint ptr %ret_cp to i64
  %rc_c0 = ptrtoint ptr %rc_code to i64
  %rc_c1 = add i64 %rc_c0, %rc_clen
  %rc_in1 = icmp uge i64 %rc_cpi, %rc_c0
  %rc_in2 = icmp ule i64 %rc_cpi, %rc_c1
  %rc_same = and i1 %rc_in1, %rc_in2
  br i1 %rc_same, label %dispatch, label %ret_xmod
ret_xmod:
  %rc_mod = call ptr @beam_module_for_ip(ptr %ret_cp)
  %rc_has = icmp ne ptr %rc_mod, null
  br i1 %rc_has, label %ret_setmod, label %dispatch
ret_setmod:
  store ptr %rc_mod, ptr %mod_slot, align 8
  store ptr %rc_mod, ptr %proc_mod_p, align 8
  br label %dispatch

op_jump:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %jp_lbl = load i64, ptr %v0, align 8
  %jp_tgt = call ptr @get_label_ptr(ptr %mod, i64 %jp_lbl)
  store ptr %jp_tgt, ptr %ip_slot, align 8
  br label %dispatch

op_call:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Arity
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Label
  %cl_lbl = load i64, ptr %v1, align 8
  %cl_ret = load ptr, ptr %ip_slot, align 8
  br label %do_local_call

op_call_only:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %co_lbl = load i64, ptr %v1, align 8
  br label %do_local_call

op_call_last:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Arity
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Label
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Dealloc
  %cla_lbl = load i64, ptr %v1, align 8
  %cla_n = load i64, ptr %v2, align 8
  %cla_st = load ptr, ptr %proc_st_p, align 8
  %cla_cpi = load i64, ptr %cla_st, align 8
  %cla_cp = inttoptr i64 %cla_cpi to ptr
  store ptr %cla_cp, ptr %proc_cp_p, align 8
  %cla_w = add i64 %cla_n, 1
  %cla_b = shl i64 %cla_w, 3
  %cla_sti = ptrtoint ptr %cla_st to i64
  %cla_ni = add i64 %cla_sti, %cla_b
  %cla_np = inttoptr i64 %cla_ni to ptr
  store ptr %cla_np, ptr %proc_st_p, align 8
  br label %do_local_call

do_local_call:
  %dlc_lbl  = phi i64 [ %cl_lbl, %op_call ], [ %co_lbl, %op_call_only ], [ %cla_lbl, %op_call_last ]
  %dlc_tail = phi i1  [ false, %op_call ], [ true, %op_call_only ], [ true, %op_call_last ]
  %dlc_ret  = phi ptr [ %cl_ret, %op_call ], [ null, %op_call_only ], [ null, %op_call_last ]
  %dlc_is_nat = call i1 @find_native_local_bif(ptr %mod, i64 %dlc_lbl, ptr %t5, ptr %v5)
  br i1 %dlc_is_nat, label %dlc_nat_bif, label %dlc_normal
dlc_nat_bif:
  %dlc_mn = load i64, ptr %mod, align 8
  %dlc_fn = load i64, ptr %t5, align 8
  %dlc_ar = load i64, ptr %v5, align 8
  %dlc_br = call i64 @bif_dispatch(ptr %proc, i64 %dlc_mn, i64 %dlc_fn, i64 %dlc_ar)
  %dlc_exc = icmp eq i64 %dlc_br, 0
  br i1 %dlc_exc, label %handle_exception, label %dlc_bif_ok
dlc_bif_ok:
  %dlc_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  store i64 %dlc_br, ptr %dlc_x0p, align 8
  br i1 %dlc_tail, label %op_return, label %check_reds
dlc_normal:
  br i1 %dlc_tail, label %dlc_go, label %dlc_set_cp
dlc_set_cp:
  store ptr %dlc_ret, ptr %proc_cp_p, align 8
  br label %dlc_go
dlc_go:
  %dlc_tgt = call ptr @get_label_ptr(ptr %mod, i64 %dlc_lbl)
  store ptr %dlc_tgt, ptr %ip_slot, align 8
  br label %check_reds

; External calls (call_ext, call_ext_only, call_ext_last)
op_call_ext:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Arity
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; ImpIdx
  %ce_ar = load i64, ptr %v0, align 8
  %ce_idx = load i64, ptr %v1, align 8
  %ce_ret = load ptr, ptr %ip_slot, align 8
  br label %do_call_ext

op_call_ext_only:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ceo_ar = load i64, ptr %v0, align 8
  %ceo_idx = load i64, ptr %v1, align 8
  br label %do_call_ext

op_call_ext_last:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %cel_ar = load i64, ptr %v0, align 8
  %cel_idx = load i64, ptr %v1, align 8
  %cel_n = load i64, ptr %v2, align 8
  %cel_st = load ptr, ptr %proc_st_p, align 8
  %cel_cpi = load i64, ptr %cel_st, align 8
  %cel_cp = inttoptr i64 %cel_cpi to ptr
  store ptr %cel_cp, ptr %proc_cp_p, align 8
  %cel_w = add i64 %cel_n, 1
  %cel_b = shl i64 %cel_w, 3
  %cel_sti = ptrtoint ptr %cel_st to i64
  %cel_ni = add i64 %cel_sti, %cel_b
  %cel_np = inttoptr i64 %cel_ni to ptr
  store ptr %cel_np, ptr %proc_st_p, align 8
  br label %do_call_ext

do_call_ext:
  %ext_ar  = phi i64 [ %ce_ar, %op_call_ext ], [ %ceo_ar, %op_call_ext_only ], [ %cel_ar, %op_call_ext_last ]
  %ext_idx = phi i64 [ %ce_idx, %op_call_ext ], [ %ceo_idx, %op_call_ext_only ], [ %cel_idx, %op_call_ext_last ]
  %ext_is_tail = phi i1 [ false, %op_call_ext ], [ true, %op_call_ext_only ], [ true, %op_call_ext_last ]
  %ext_ret_ip = phi ptr [ %ce_ret, %op_call_ext ], [ null, %op_call_ext_only ], [ null, %op_call_ext_last ]

  %imps_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 6
  %imps = load ptr, ptr %imps_p, align 8
  %imp = getelementptr %struct.Import, ptr %imps, i64 %ext_idx
  %im_p = getelementptr %struct.Import, ptr %imp, i32 0, i32 0
  %if_p = getelementptr %struct.Import, ptr %imp, i32 0, i32 1
  %ia_p = getelementptr %struct.Import, ptr %imp, i32 0, i32 2
  %im_atom = load i64, ptr %im_p, align 8
  %if_atom = load i64, ptr %if_p, align 8
  %ia_val  = load i64, ptr %ia_p, align 8

  %tr_c_pid = load i64, ptr %proc, align 8
  call void @trace_emit_call(i64 %tr_c_pid, i64 %im_atom, i64 %if_atom, i64 %ia_val)

  ; Handle erlang:apply/2 and erlang:apply/3 directly (no nested beam_interp_fallback so WAIT/YIELD/TRY work!)
  %is_erl_m = icmp eq i64 %im_atom, 1291
  %is_ar3   = icmp eq i64 %ia_val, 3
  %is_ar2   = icmp eq i64 %ia_val, 2
  %is_ar23  = or i1 %is_ar3, %is_ar2
  %chk_ap3  = and i1 %is_erl_m, %is_ar23
  br i1 %chk_ap3, label %chk_apply3_name, label %chk_nat_bif

chk_apply3_name:
  %ap3_fn = call ptr @atom_name(i64 %if_atom, ptr %ap3_nl)
  %ap3_fl = load i64, ptr %ap3_nl, align 8
  %is_ap3 = call i1 @bs_streq(ptr %ap3_fn, i64 %ap3_fl, ptr @.f_apply3, i64 5)
  br i1 %is_ap3, label %chk_apply2_or_3, label %chk_hib3_name
chk_hib3_name:
  %is_hib3 = call i1 @bs_streq(ptr %ap3_fn, i64 %ap3_fl, ptr @.f_hib3, i64 9)
  %hib_ok = and i1 %is_hib3, %is_ar3
  br i1 %hib_ok, label %do_hibernate3, label %chk_nat_bif

do_hibernate3:
  %hb_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %hb_x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %hb_x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %hb_m   = load i64, ptr %hb_x0p, align 8
  %hb_f   = load i64, ptr %hb_x1p, align 8
  %hb_lst = load i64, ptr %hb_x2p, align 8
  ; Validate Mod & Fun are atoms and Args is a list (or nil)
  %hb_mim = and i64 %hb_m, 63
  %hb_fim = and i64 %hb_f, 63
  %hb_mok = icmp eq i64 %hb_mim, 11
  %hb_fok = icmp eq i64 %hb_fim, 11
  %hb_mfok = and i1 %hb_mok, %hb_fok
  br i1 %hb_mfok, label %hb_unpack, label %hb_badarg
hb_badarg:
  %hb_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %hb_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %hb_cp, align 8
  store i64 331, ptr %hb_rp, align 8
  br label %handle_exception
hb_unpack:
  %hb_c = phi i64 [ %hb_lst, %do_hibernate3 ], [ %hb_tl, %hb_ubody ]
  %hb_n = phi i64 [ 0, %do_hibernate3 ], [ %hb_n1, %hb_ubody ]
  %hb_pt = and i64 %hb_c, 3
  %hb_isl = icmp eq i64 %hb_pt, 1
  %hb_room = icmp slt i64 %hb_n, 255
  %hb_go_u = and i1 %hb_isl, %hb_room
  br i1 %hb_go_u, label %hb_ubody, label %hb_uchk
hb_uchk:
  %hb_end_nil = icmp eq i64 %hb_c, 59
  br i1 %hb_end_nil, label %hb_udone, label %hb_badarg
hb_ubody:
  %hb_la = and i64 %hb_c, -4
  %hb_lp = inttoptr i64 %hb_la to ptr
  %hb_hd = load i64, ptr %hb_lp, align 8
  %hb_tlp = getelementptr i64, ptr %hb_lp, i64 1
  %hb_tl = load i64, ptr %hb_tlp, align 8
  %hb_xp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %hb_n
  store i64 %hb_hd, ptr %hb_xp, align 8
  %hb_n1 = add i64 %hb_n, 1
  br label %hb_unpack
hb_udone:
  %hb_exp = call ptr @beam_find_export(i64 %hb_m, i64 %hb_f, i64 %hb_n)
  %hb_has = icmp ne ptr %hb_exp, null
  br i1 %hb_has, label %hb_sleep, label %chk_nat_bif
hb_sleep:
  %hb_hendp = getelementptr %struct.Process, ptr %proc, i32 0, i32 7
  %hb_hend  = load ptr, ptr %hb_hendp, align 8
  store ptr %hb_hend, ptr %proc_st_p, align 8
  store ptr null, ptr %proc_cp_p, align 8
  %hb_gc = call i64 @gc_reclaim_copy(ptr %proc, i64 %hb_n, i64 0)
  %hb_emp = getelementptr %struct.Export, ptr %hb_exp, i32 0, i32 4
  %hb_ecp = getelementptr %struct.Export, ptr %hb_exp, i32 0, i32 5
  %hb_em  = load ptr, ptr %hb_emp, align 8
  %hb_ec  = load ptr, ptr %hb_ecp, align 8
  store ptr %hb_em, ptr %mod_slot, align 8
  store ptr %hb_em, ptr %proc_mod_p, align 8
  store ptr %hb_ec, ptr %ip_slot, align 8
  store ptr %hb_ec, ptr %proc_ip_p, align 8
  %hb_arp = getelementptr %struct.Process, ptr %proc, i32 0, i32 15
  store i64 %hb_n, ptr %hb_arp, align 8
  %hb_mbp = getelementptr %struct.Process, ptr %proc, i32 0, i32 19
  %hb_mb  = load ptr, ptr %hb_mbp, align 8
  %hb_has_msg = icmp ne ptr %hb_mb, null
  br i1 %hb_has_msg, label %check_reds, label %hb_wait
hb_wait:
  ret i64 1
chk_apply2_or_3:
  br i1 %is_ar2, label %native_apply2, label %native_apply3

native_apply2:
  %ap2_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %ap2_x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %ap2_fun = load i64, ptr %ap2_x0p, align 8
  %ap2_lst = load i64, ptr %ap2_x1p, align 8
  br label %ap2_uloop
ap2_uloop:
  %ap2_c = phi i64 [ %ap2_lst, %native_apply2 ], [ %ap2_tl, %ap2_store ]
  %ap2_n = phi i64 [ 0, %native_apply2 ], [ %ap2_n1, %ap2_store ]
  %ap2_pt = and i64 %ap2_c, 3
  %ap2_isl = icmp eq i64 %ap2_pt, 1
  br i1 %ap2_isl, label %ap2_ustep, label %ap2_chk_nil
ap2_ustep:
  %ap2_la = and i64 %ap2_c, -4
  %ap2_lp = inttoptr i64 %ap2_la to ptr
  %ap2_hd = load i64, ptr %ap2_lp, align 8
  %ap2_tlp = getelementptr i64, ptr %ap2_lp, i64 1
  %ap2_tl = load i64, ptr %ap2_tlp, align 8
  %ap2_okn = icmp slt i64 %ap2_n, 16
  br i1 %ap2_okn, label %ap2_store, label %ap2_badarg
ap2_store:
  %ap2_dp = getelementptr [16 x i64], ptr %ap3_arr, i64 0, i64 %ap2_n
  store i64 %ap2_hd, ptr %ap2_dp, align 8
  %ap2_n1 = add i64 %ap2_n, 1
  br label %ap2_uloop
ap2_chk_nil:
  %ap2_isnil = icmp eq i64 %ap2_c, 59
  br i1 %ap2_isnil, label %ap2_cloop_init, label %ap2_badarg
ap2_badarg:
  %ap2_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %ap2_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %ap2_cp, align 8
  store i64 331, ptr %ap2_rp, align 8
  br label %handle_exception
ap2_cloop_init:
  br label %ap2_cloop
ap2_cloop:
  %ap2_i = phi i64 [ 0, %ap2_cloop_init ], [ %ap2_i1, %ap2_cbody ]
  %ap2_cc = icmp slt i64 %ap2_i, %ap2_n
  br i1 %ap2_cc, label %ap2_cbody, label %do_call_fun
ap2_cbody:
  %ap2_sp = getelementptr [16 x i64], ptr %ap3_arr, i64 0, i64 %ap2_i
  %ap2_sv = load i64, ptr %ap2_sp, align 8
  %ap2_xp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %ap2_i
  store i64 %ap2_sv, ptr %ap2_xp, align 8
  %ap2_i1 = add i64 %ap2_i, 1
  br label %ap2_cloop

native_apply3:
  %ap3_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %ap3_x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %ap3_x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %ap3_m   = load i64, ptr %ap3_x0p, align 8
  %ap3_f   = load i64, ptr %ap3_x1p, align 8
  %ap3_lst = load i64, ptr %ap3_x2p, align 8
  %ap3_mt  = and i64 %ap3_m, 63
  %ap3_ft  = and i64 %ap3_f, 63
  %ap3_mok = icmp eq i64 %ap3_mt, 11
  %ap3_fok = icmp eq i64 %ap3_ft, 11
  %ap3_mfok = and i1 %ap3_mok, %ap3_fok
  br i1 %ap3_mfok, label %ap3_uloop, label %ap2_badarg
ap3_uloop:
  %ap3_c = phi i64 [ %ap3_lst, %native_apply3 ], [ %ap3_tl, %ap3_ustep ]
  %ap3_n = phi i64 [ 0, %native_apply3 ], [ %ap3_n1, %ap3_ustep ]
  %ap3_pt = and i64 %ap3_c, 3
  %ap3_isl = icmp eq i64 %ap3_pt, 1
  br i1 %ap3_isl, label %ap3_ustep, label %ap3_chk_nil
ap3_ustep:
  %ap3_la = and i64 %ap3_c, -4
  %ap3_lp = inttoptr i64 %ap3_la to ptr
  %ap3_hd = load i64, ptr %ap3_lp, align 8
  %ap3_tlp = getelementptr i64, ptr %ap3_lp, i64 1
  %ap3_tl = load i64, ptr %ap3_tlp, align 8
  %ap3_dp = getelementptr [16 x i64], ptr %ap3_arr, i64 0, i64 %ap3_n
  store i64 %ap3_hd, ptr %ap3_dp, align 8
  %ap3_n1 = add i64 %ap3_n, 1
  br label %ap3_uloop
ap3_chk_nil:
  %ap3_isnil = icmp eq i64 %ap3_c, 59
  br i1 %ap3_isnil, label %ap3_copy, label %ap2_badarg
ap3_copy:
  br label %ap3_cloop
ap3_cloop:
  %ap3_i = phi i64 [ 0, %ap3_copy ], [ %ap3_i1, %ap3_cbody ]
  %ap3_cc = icmp slt i64 %ap3_i, %ap3_n
  br i1 %ap3_cc, label %ap3_cbody, label %ap3_dispatch
ap3_cbody:
  %ap3_sp = getelementptr [16 x i64], ptr %ap3_arr, i64 0, i64 %ap3_i
  %ap3_sv = load i64, ptr %ap3_sp, align 8
  %ap3_xp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %ap3_i
  store i64 %ap3_sv, ptr %ap3_xp, align 8
  %ap3_i1 = add i64 %ap3_i, 1
  br label %ap3_cloop
ap3_dispatch:
  %ap3_nat = call i64 @bif_is_native_override(i64 %ap3_m, i64 %ap3_f, i64 %ap3_n)
  %ap3_unat = icmp ne i64 %ap3_nat, 0
  br i1 %ap3_unat, label %ap3_bif, label %ap3_try_erl
ap3_try_erl:
  %ap3_exp = call ptr @beam_find_export(i64 %ap3_m, i64 %ap3_f, i64 %ap3_n)
  %ap3_hexp = icmp ne ptr %ap3_exp, null
  br i1 %ap3_hexp, label %ap3_erl, label %ap3_bif
ap3_erl:
  br i1 %ext_is_tail, label %ap3_erl_go, label %ap3_erl_cp
ap3_erl_cp:
  store ptr %ext_ret_ip, ptr %proc_cp_p, align 8
  br label %ap3_erl_go
ap3_erl_go:
  %ap3_emp = getelementptr %struct.Export, ptr %ap3_exp, i32 0, i32 4
  %ap3_ecp = getelementptr %struct.Export, ptr %ap3_exp, i32 0, i32 5
  %ap3_em = load ptr, ptr %ap3_emp, align 8
  %ap3_ec = load ptr, ptr %ap3_ecp, align 8
  store ptr %ap3_em, ptr %mod_slot, align 8
  store ptr %ap3_em, ptr %proc_mod_p, align 8
  store ptr %ap3_ec, ptr %ip_slot, align 8
  br label %check_reds
ap3_bif:
  %ap3_br = call i64 @bif_dispatch(ptr %proc, i64 %ap3_m, i64 %ap3_f, i64 %ap3_n)
  %ap3_bexc = icmp eq i64 %ap3_br, 0
  br i1 %ap3_bexc, label %handle_exception, label %ap3_bok
ap3_bok:
  store i64 %ap3_br, ptr %ap3_x0p, align 8
  br i1 %ext_is_tail, label %op_return, label %check_reds

chk_nat_bif:
  ; Check dynamic NIF registry first (loaded NIFs override Erlang stub functions!)
  %nif_fnd_p = alloca i64, align 8
  store i64 0, ptr %nif_fnd_p, align 8
  %nif_res = call i64 @nif_dispatch(ptr %proc, i64 %im_atom, i64 %if_atom, i64 %ia_val, ptr %nif_fnd_p)
  %nif_fnd = load i64, ptr %nif_fnd_p, align 8
  %is_nif = icmp ne i64 %nif_fnd, 0
  br i1 %is_nif, label %ext_nif_done, label %chk_nat_bif2
ext_nif_done:
  %nif_excp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %nif_exc = load i64, ptr %nif_excp, align 8
  %nif_has_exc = icmp ne i64 %nif_exc, 0
  br i1 %nif_has_exc, label %handle_exception, label %ext_nif_ok
ext_nif_ok:
  %nif_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  store i64 %nif_res, ptr %nif_x0p, align 8
  br i1 %ext_is_tail, label %op_return, label %ext_nif_ret
ext_nif_ret:
  store ptr %ext_ret_ip, ptr %ip_slot, align 8
  br label %check_reds
chk_nat_bif2:
  ; Check native BIF override first (so OTP nif_error(undef) stubs in lists/maps are bypassed)
  %is_nat = call i64 @bif_is_native_override(i64 %im_atom, i64 %if_atom, i64 %ia_val)
  %use_nat = icmp ne i64 %is_nat, 0
  br i1 %use_nat, label %ext_bif, label %ext_try_erl

ext_try_erl:
  ; Try loaded (or lazily loaded) Erlang module export
  %exp = call ptr @beam_find_export(i64 %im_atom, i64 %if_atom, i64 %ia_val)
  %has_exp = icmp ne ptr %exp, null
  br i1 %has_exp, label %ext_erlang, label %ext_bif

ext_erlang:
  ; If target export is JIT-compiled and JIT is enabled, invoke it cleanly with cp=null
  %ej_on = call i64 @jit_is_enabled()
  %ej_en = icmp ne i64 %ej_on, 0
  br i1 %ej_en, label %ext_chk_jit, label %ext_erl_interp

ext_chk_jit:
  %ejp_p = getelementptr %struct.Export, ptr %exp, i32 0, i32 6
  %ejp = load ptr, ptr %ejp_p, align 8
  %has_ejp = icmp ne ptr %ejp, null
  br i1 %has_ejp, label %ext_run_jit, label %ext_erl_interp

ext_run_jit:
  br i1 %ext_is_tail, label %ext_jit_go, label %ext_jit_save_cp
ext_jit_save_cp:
  store ptr %ext_ret_ip, ptr %proc_cp_p, align 8
  br label %ext_jit_go
ext_jit_go:
  %ej_em_p = getelementptr %struct.Export, ptr %exp, i32 0, i32 4
  %ej_emod = load ptr, ptr %ej_em_p, align 8
  store ptr %ej_emod, ptr %proc_mod_p, align 8
  store ptr %ejp, ptr %proc_ip_p, align 8
  %ej_rc = call i64 @jit_enter(ptr %proc, ptr %ejp)
  %ej_is_ex = icmp eq i64 %ej_rc, 2
  br i1 %ej_is_ex, label %ext_jit_chk_exc, label %ext_jit_ret
ext_jit_chk_exc:
  %ej_excp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %ej_exc = load i64, ptr %ej_excp, align 8
  %ej_has_exc = icmp ne i64 %ej_exc, 0
  br i1 %ej_has_exc, label %handle_exception, label %ext_jit_ret
ext_jit_ret:
  ret i64 %ej_rc

ext_erl_interp:
  br i1 %ext_is_tail, label %ext_erl_go, label %ext_erl_save_cp
ext_erl_save_cp:
  store ptr %ext_ret_ip, ptr %proc_cp_p, align 8
  br label %ext_erl_go
ext_erl_go:
  %em_p = getelementptr %struct.Export, ptr %exp, i32 0, i32 4
  %ec_p = getelementptr %struct.Export, ptr %exp, i32 0, i32 5
  %emod = load ptr, ptr %em_p, align 8
  %ecode = load ptr, ptr %ec_p, align 8
  store ptr %emod, ptr %mod_slot, align 8
  store ptr %emod, ptr %proc_mod_p, align 8
  store ptr %ecode, ptr %ip_slot, align 8
  br label %check_reds

ext_bif:
  %bif_res = call i64 @bif_dispatch(ptr %proc, i64 %im_atom, i64 %if_atom, i64 %ia_val)
  %bif_exc = icmp eq i64 %bif_res, 0
  br i1 %bif_exc, label %handle_exception, label %ext_bif_ok
ext_bif_ok:
  %x0_b = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  store i64 %bif_res, ptr %x0_b, align 8
  br i1 %ext_is_tail, label %op_return, label %check_reds

; apply / apply_last
op_apply:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Arity
  %ap_ar = load i64, ptr %v0, align 8
  %ap_ret = load ptr, ptr %ip_slot, align 8
  br label %do_apply

op_apply_last:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %apl_ar = load i64, ptr %v0, align 8
  %apl_n = load i64, ptr %v1, align 8
  %apl_st = load ptr, ptr %proc_st_p, align 8
  %apl_cpi = load i64, ptr %apl_st, align 8
  %apl_cp = inttoptr i64 %apl_cpi to ptr
  store ptr %apl_cp, ptr %proc_cp_p, align 8
  %apl_w = add i64 %apl_n, 1
  %apl_b = shl i64 %apl_w, 3
  %apl_sti = ptrtoint ptr %apl_st to i64
  %apl_ni = add i64 %apl_sti, %apl_b
  %apl_np = inttoptr i64 %apl_ni to ptr
  store ptr %apl_np, ptr %proc_st_p, align 8
  br label %do_apply

do_apply:
  %da_ar = phi i64 [ %ap_ar, %op_apply ], [ %apl_ar, %op_apply_last ]
  %da_tail = phi i1 [ false, %op_apply ], [ true, %op_apply_last ]
  %da_rip = phi ptr [ %ap_ret, %op_apply ], [ null, %op_apply_last ]
  %da_fidx = add i64 %da_ar, 1
  %da_mp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %da_ar
  %da_fp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %da_fidx
  %da_m = load i64, ptr %da_mp, align 8
  %da_f = load i64, ptr %da_fp, align 8
  %da_mt = and i64 %da_m, 63
  %da_ft = and i64 %da_f, 63
  %da_mok = icmp eq i64 %da_mt, 11
  %da_fok = icmp eq i64 %da_ft, 11
  %da_mfok = and i1 %da_mok, %da_fok
  br i1 %da_mfok, label %da_chk_nat, label %ap2_badarg
da_chk_nat:
  %da_nat = call i64 @bif_is_native_override(i64 %da_m, i64 %da_f, i64 %da_ar)
  %da_use_nat = icmp ne i64 %da_nat, 0
  br i1 %da_use_nat, label %da_bif, label %da_try_erl
da_try_erl:
  %da_exp = call ptr @beam_find_export(i64 %da_m, i64 %da_f, i64 %da_ar)
  %da_has = icmp ne ptr %da_exp, null
  br i1 %da_has, label %da_erl, label %da_bif
da_erl:
  br i1 %da_tail, label %da_erl_go, label %da_erl_cp
da_erl_cp:
  store ptr %da_rip, ptr %proc_cp_p, align 8
  br label %da_erl_go
da_erl_go:
  %dem_p = getelementptr %struct.Export, ptr %da_exp, i32 0, i32 4
  %dec_p = getelementptr %struct.Export, ptr %da_exp, i32 0, i32 5
  %dem = load ptr, ptr %dem_p, align 8
  %dec = load ptr, ptr %dec_p, align 8
  store ptr %dem, ptr %mod_slot, align 8
  store ptr %dem, ptr %proc_mod_p, align 8
  store ptr %dec, ptr %ip_slot, align 8
  br label %check_reds
da_bif:
  %db_r = call i64 @bif_dispatch(ptr %proc, i64 %da_m, i64 %da_f, i64 %da_ar)
  %db_exc = icmp eq i64 %db_r, 0
  br i1 %db_exc, label %handle_exception, label %da_bif_ok
da_bif_ok:
  %x0_da = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  store i64 %db_r, ptr %x0_da, align 8
  br i1 %da_tail, label %op_return, label %check_reds

; --- Reductions Check ---
check_reds:
  %fc = load i64, ptr %proc_fc_p, align 8
  %fc_n = sub i64 %fc, 1
  store i64 %fc_n, ptr %proc_fc_p, align 8
  %should_yield = icmp sle i64 %fc_n, 0
  br i1 %should_yield, label %yield_proc, label %dispatch

yield_proc:
  %yip = load ptr, ptr %ip_slot, align 8
  store ptr %yip, ptr %proc_ip_p, align 8
  ret i64 0 ; YIELD

; --- BIF Instructions (bif0, bif1, bif2, gc_bif1, gc_bif2, gc_bif3) ---
op_bif0:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; ImpIdx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Dst
  %b0_idx = load i64, ptr %v0, align 8
  %b0_dt  = load i64, ptr %t1, align 8
  %b0_dv  = load i64, ptr %v1, align 8
  %b0_imps_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 6
  %b0_imps = load ptr, ptr %b0_imps_p, align 8
  %b0_imp = getelementptr %struct.Import, ptr %b0_imps, i64 %b0_idx
  %b0_m = load i64, ptr %b0_imp, align 8
  %b0_fp = getelementptr %struct.Import, ptr %b0_imp, i32 0, i32 1
  %b0_f = load i64, ptr %b0_fp, align 8
  %b0_r = call i64 @bif_dispatch(ptr %proc, i64 %b0_m, i64 %b0_f, i64 0)
  call void @store_dst(ptr %proc, i64 %b0_dt, i64 %b0_dv, i64 %b0_r)
  br label %dispatch

op_bif1:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; ImpIdx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Arg0
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Dst
  %b1_lbl = load i64, ptr %v0, align 8
  %b1_idx = load i64, ptr %v1, align 8
  %b1_a0t = load i64, ptr %t2, align 8
  %b1_a0v = load i64, ptr %v2, align 8
  %b1_dt  = load i64, ptr %t3, align 8
  %b1_dv  = load i64, ptr %v3, align 8
  br label %exec_bif1

op_gc_bif1:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Live
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; ImpIdx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Arg0
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Dst
  %gb1_lbl = load i64, ptr %v0, align 8
  %gb1_idx = load i64, ptr %v2, align 8
  %gb1_a0t = load i64, ptr %t3, align 8
  %gb1_a0v = load i64, ptr %v3, align 8
  %gb1_dt  = load i64, ptr %t4, align 8
  %gb1_dv  = load i64, ptr %v4, align 8
  br label %exec_bif1

exec_bif1:
  %e1_lbl = phi i64 [ %b1_lbl, %op_bif1 ], [ %gb1_lbl, %op_gc_bif1 ]
  %e1_idx = phi i64 [ %b1_idx, %op_bif1 ], [ %gb1_idx, %op_gc_bif1 ]
  %e1_a0t = phi i64 [ %b1_a0t, %op_bif1 ], [ %gb1_a0t, %op_gc_bif1 ]
  %e1_a0v = phi i64 [ %b1_a0v, %op_bif1 ], [ %gb1_a0v, %op_gc_bif1 ]
  %e1_dt  = phi i64 [ %b1_dt,  %op_bif1 ], [ %gb1_dt,  %op_gc_bif1 ]
  %e1_dv  = phi i64 [ %b1_dv,  %op_bif1 ], [ %gb1_dv,  %op_gc_bif1 ]
  %e1_a0 = call i64 @eval_src(ptr %proc, ptr %mod, i64 %e1_a0t, i64 %e1_a0v)
  %e1_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %e1_sv0 = load i64, ptr %e1_x0p, align 8
  store i64 %e1_a0, ptr %e1_x0p, align 8
  %e1_imps_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 6
  %e1_imps = load ptr, ptr %e1_imps_p, align 8
  %e1_imp = getelementptr %struct.Import, ptr %e1_imps, i64 %e1_idx
  %e1_m = load i64, ptr %e1_imp, align 8
  %e1_fp = getelementptr %struct.Import, ptr %e1_imp, i32 0, i32 1
  %e1_f = load i64, ptr %e1_fp, align 8
  %e1_r = call i64 @bif_dispatch(ptr %proc, i64 %e1_m, i64 %e1_f, i64 1)
  store i64 %e1_sv0, ptr %e1_x0p, align 8
  %e1_err = icmp eq i64 %e1_r, 0
  br i1 %e1_err, label %e1_fail, label %e1_ok
e1_ok:
  call void @store_dst(ptr %proc, i64 %e1_dt, i64 %e1_dv, i64 %e1_r)
  br label %dispatch
e1_fail:
  %e1_has_f = icmp ne i64 %e1_lbl, 0
  br i1 %e1_has_f, label %e1_jmp, label %handle_exception
e1_jmp:
  %e1_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  store i64 0, ptr %e1_cp, align 8
  %e1_tgt = call ptr @get_label_ptr(ptr %mod, i64 %e1_lbl)
  store ptr %e1_tgt, ptr %ip_slot, align 8
  br label %dispatch

op_bif2:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; ImpIdx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Arg0
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Arg1
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Dst
  %b2_lbl = load i64, ptr %v0, align 8
  %b2_idx = load i64, ptr %v1, align 8
  %b2_a0t = load i64, ptr %t2, align 8
  %b2_a0v = load i64, ptr %v2, align 8
  %b2_a1t = load i64, ptr %t3, align 8
  %b2_a1v = load i64, ptr %v3, align 8
  %b2_dt  = load i64, ptr %t4, align 8
  %b2_dv  = load i64, ptr %v4, align 8
  br label %exec_bif2

op_gc_bif2:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Live
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; ImpIdx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Arg0
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Arg1
  call void @beam_decode_operand(ptr %ip_slot, ptr %t5, ptr %v5) ; Dst
  %gb2_lbl = load i64, ptr %v0, align 8
  %gb2_idx = load i64, ptr %v2, align 8
  %gb2_a0t = load i64, ptr %t3, align 8
  %gb2_a0v = load i64, ptr %v3, align 8
  %gb2_a1t = load i64, ptr %t4, align 8
  %gb2_a1v = load i64, ptr %v4, align 8
  %gb2_dt  = load i64, ptr %t5, align 8
  %gb2_dv  = load i64, ptr %v5, align 8
  br label %exec_bif2

exec_bif2:
  %e2_lbl = phi i64 [ %b2_lbl, %op_bif2 ], [ %gb2_lbl, %op_gc_bif2 ]
  %e2_idx = phi i64 [ %b2_idx, %op_bif2 ], [ %gb2_idx, %op_gc_bif2 ]
  %e2_a0t = phi i64 [ %b2_a0t, %op_bif2 ], [ %gb2_a0t, %op_gc_bif2 ]
  %e2_a0v = phi i64 [ %b2_a0v, %op_bif2 ], [ %gb2_a0v, %op_gc_bif2 ]
  %e2_a1t = phi i64 [ %b2_a1t, %op_bif2 ], [ %gb2_a1t, %op_gc_bif2 ]
  %e2_a1v = phi i64 [ %b2_a1v, %op_bif2 ], [ %gb2_a1v, %op_gc_bif2 ]
  %e2_dt  = phi i64 [ %b2_dt,  %op_bif2 ], [ %gb2_dt,  %op_gc_bif2 ]
  %e2_dv  = phi i64 [ %b2_dv,  %op_bif2 ], [ %gb2_dv,  %op_gc_bif2 ]
  %e2_a0 = call i64 @eval_src(ptr %proc, ptr %mod, i64 %e2_a0t, i64 %e2_a0v)
  %e2_a1 = call i64 @eval_src(ptr %proc, ptr %mod, i64 %e2_a1t, i64 %e2_a1v)
  %e2_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %e2_x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %e2_sv0 = load i64, ptr %e2_x0p, align 8
  %e2_sv1 = load i64, ptr %e2_x1p, align 8
  store i64 %e2_a0, ptr %e2_x0p, align 8
  store i64 %e2_a1, ptr %e2_x1p, align 8
  %e2_imps_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 6
  %e2_imps = load ptr, ptr %e2_imps_p, align 8
  %e2_imp = getelementptr %struct.Import, ptr %e2_imps, i64 %e2_idx
  %e2_m = load i64, ptr %e2_imp, align 8
  %e2_fp = getelementptr %struct.Import, ptr %e2_imp, i32 0, i32 1
  %e2_f = load i64, ptr %e2_fp, align 8
  %e2_r = call i64 @bif_dispatch(ptr %proc, i64 %e2_m, i64 %e2_f, i64 2)
  store i64 %e2_sv0, ptr %e2_x0p, align 8
  store i64 %e2_sv1, ptr %e2_x1p, align 8
  %e2_err = icmp eq i64 %e2_r, 0
  br i1 %e2_err, label %e2_fail, label %e2_ok
e2_ok:
  call void @store_dst(ptr %proc, i64 %e2_dt, i64 %e2_dv, i64 %e2_r)
  br label %dispatch
e2_fail:
  %e2_has_f = icmp ne i64 %e2_lbl, 0
  br i1 %e2_has_f, label %e2_jmp, label %handle_exception
e2_jmp:
  %e2_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  store i64 0, ptr %e2_cp, align 8
  %e2_tgt = call ptr @get_label_ptr(ptr %mod, i64 %e2_lbl)
  store ptr %e2_tgt, ptr %ip_slot, align 8
  br label %dispatch

op_gc_bif3:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Live
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; ImpIdx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Arg0
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Arg1
  call void @beam_decode_operand(ptr %ip_slot, ptr %t5, ptr %v5) ; Arg2
  call void @beam_decode_operand(ptr %ip_slot, ptr %t6, ptr %v6) ; Dst
  %e3_lbl = load i64, ptr %v0, align 8
  %e3_idx = load i64, ptr %v2, align 8
  %e3_t3  = load i64, ptr %t3, align 8
  %e3_v3  = load i64, ptr %v3, align 8
  %e3_t4  = load i64, ptr %t4, align 8
  %e3_v4  = load i64, ptr %v4, align 8
  %e3_t5  = load i64, ptr %t5, align 8
  %e3_v5  = load i64, ptr %v5, align 8
  %e3_dt  = load i64, ptr %t6, align 8
  %e3_dv  = load i64, ptr %v6, align 8
  %e3_a0  = call i64 @eval_src(ptr %proc, ptr %mod, i64 %e3_t3, i64 %e3_v3)
  %e3_a1  = call i64 @eval_src(ptr %proc, ptr %mod, i64 %e3_t4, i64 %e3_v4)
  %e3_a2  = call i64 @eval_src(ptr %proc, ptr %mod, i64 %e3_t5, i64 %e3_v5)
  %e3_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %e3_x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %e3_x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %e3_sv0 = load i64, ptr %e3_x0p, align 8
  %e3_sv1 = load i64, ptr %e3_x1p, align 8
  %e3_sv2 = load i64, ptr %e3_x2p, align 8
  store i64 %e3_a0, ptr %e3_x0p, align 8
  store i64 %e3_a1, ptr %e3_x1p, align 8
  store i64 %e3_a2, ptr %e3_x2p, align 8
  %e3_imps_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 6
  %e3_imps = load ptr, ptr %e3_imps_p, align 8
  %e3_imp = getelementptr %struct.Import, ptr %e3_imps, i64 %e3_idx
  %e3_m = load i64, ptr %e3_imp, align 8
  %e3_fp = getelementptr %struct.Import, ptr %e3_imp, i32 0, i32 1
  %e3_f = load i64, ptr %e3_fp, align 8
  %e3_r = call i64 @bif_dispatch(ptr %proc, i64 %e3_m, i64 %e3_f, i64 3)
  store i64 %e3_sv0, ptr %e3_x0p, align 8
  store i64 %e3_sv1, ptr %e3_x1p, align 8
  store i64 %e3_sv2, ptr %e3_x2p, align 8
  %e3_err = icmp eq i64 %e3_r, 0
  br i1 %e3_err, label %e3_fail, label %e3_ok
e3_ok:
  call void @store_dst(ptr %proc, i64 %e3_dt, i64 %e3_dv, i64 %e3_r)
  br label %dispatch
e3_fail:
  %e3_has_f = icmp ne i64 %e3_lbl, 0
  br i1 %e3_has_f, label %e3_jmp, label %handle_exception
e3_jmp:
  %e3_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  store i64 0, ptr %e3_cp, align 8
  %e3_tgt = call ptr @get_label_ptr(ptr %mod, i64 %e3_lbl)
  store ptr %e3_tgt, ptr %ip_slot, align 8
  br label %dispatch

; --- Comparison Tests ---
op_is_lt:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %lt_lbl = load i64, ptr %v0, align 8
  %lt_t1 = load i64, ptr %t1, align 8
  %lt_v1 = load i64, ptr %v1, align 8
  %lt_t2 = load i64, ptr %t2, align 8
  %lt_v2 = load i64, ptr %v2, align 8
  %lt_a = call i64 @eval_src(ptr %proc, ptr %mod, i64 %lt_t1, i64 %lt_v1)
  %lt_b = call i64 @eval_src(ptr %proc, ptr %mod, i64 %lt_t2, i64 %lt_v2)
  %lt_c = call i64 @term_compare(i64 %lt_a, i64 %lt_b)
  %lt_ok = icmp slt i64 %lt_c, 0
  br i1 %lt_ok, label %dispatch, label %fail_lbl_v0

op_is_ge:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %ge_t1 = load i64, ptr %t1, align 8
  %ge_v1 = load i64, ptr %v1, align 8
  %ge_t2 = load i64, ptr %t2, align 8
  %ge_v2 = load i64, ptr %v2, align 8
  %ge_a = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ge_t1, i64 %ge_v1)
  %ge_b = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ge_t2, i64 %ge_v2)
  %ge_c = call i64 @term_compare(i64 %ge_a, i64 %ge_b)
  %ge_ok = icmp sge i64 %ge_c, 0
  br i1 %ge_ok, label %dispatch, label %fail_lbl_v0

op_is_eq:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %eq_t1 = load i64, ptr %t1, align 8
  %eq_v1 = load i64, ptr %v1, align 8
  %eq_t2 = load i64, ptr %t2, align 8
  %eq_v2 = load i64, ptr %v2, align 8
  %eq_a = call i64 @eval_src(ptr %proc, ptr %mod, i64 %eq_t1, i64 %eq_v1)
  %eq_b = call i64 @eval_src(ptr %proc, ptr %mod, i64 %eq_t2, i64 %eq_v2)
  %eq_c = call i64 @term_compare(i64 %eq_a, i64 %eq_b)
  %eq_ok = icmp eq i64 %eq_c, 0
  br i1 %eq_ok, label %dispatch, label %fail_lbl_v0

op_is_ne:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %ne_t1 = load i64, ptr %t1, align 8
  %ne_v1 = load i64, ptr %v1, align 8
  %ne_t2 = load i64, ptr %t2, align 8
  %ne_v2 = load i64, ptr %v2, align 8
  %ne_a = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ne_t1, i64 %ne_v1)
  %ne_b = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ne_t2, i64 %ne_v2)
  %ne_c = call i64 @term_compare(i64 %ne_a, i64 %ne_b)
  %ne_ok = icmp ne i64 %ne_c, 0
  br i1 %ne_ok, label %dispatch, label %fail_lbl_v0

op_is_eq_exact:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %ee_t1 = load i64, ptr %t1, align 8
  %ee_v1 = load i64, ptr %v1, align 8
  %ee_t2 = load i64, ptr %t2, align 8
  %ee_v2 = load i64, ptr %v2, align 8
  %ee_a = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ee_t1, i64 %ee_v1)
  %ee_b = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ee_t2, i64 %ee_v2)
  %ee_c = call i64 @term_eq_exact(i64 %ee_a, i64 %ee_b)
  %ee_ok = icmp ne i64 %ee_c, 0
  br i1 %ee_ok, label %dispatch, label %fail_lbl_v0

op_is_ne_exact:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %ene_t1 = load i64, ptr %t1, align 8
  %ene_v1 = load i64, ptr %v1, align 8
  %ene_t2 = load i64, ptr %t2, align 8
  %ene_v2 = load i64, ptr %v2, align 8
  %ene_a = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ene_t1, i64 %ene_v1)
  %ene_b = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ene_t2, i64 %ene_v2)
  %ene_c = call i64 @term_eq_exact(i64 %ene_a, i64 %ene_b)
  %ene_ok = icmp eq i64 %ene_c, 0
  br i1 %ene_ok, label %dispatch, label %fail_lbl_v0

; --- Type Tests ---
op_is_integer:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ii_t = load i64, ptr %t1, align 8
  %ii_v = load i64, ptr %v1, align 8
  %ii_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ii_t, i64 %ii_v)
  %ii_m = and i64 %ii_val, 15
  %ii_ok = icmp eq i64 %ii_m, 15
  br i1 %ii_ok, label %dispatch, label %ii_chk_big
ii_chk_big:
  %ii_pt = and i64 %ii_val, 3
  %ii_isb = icmp eq i64 %ii_pt, 2
  br i1 %ii_isb, label %ii_hdr, label %fail_lbl_v0
ii_hdr:
  %ii_a = and i64 %ii_val, -4
  %ii_p = inttoptr i64 %ii_a to ptr
  %ii_h = load i64, ptr %ii_p, align 8
  %ii_st = and i64 %ii_h, 63
  %ii_pb = icmp eq i64 %ii_st, 8
  %ii_nb = icmp eq i64 %ii_st, 12
  %ii_big = or i1 %ii_pb, %ii_nb
  br i1 %ii_big, label %dispatch, label %fail_lbl_v0

op_is_float:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %if_t = load i64, ptr %t1, align 8
  %if_v = load i64, ptr %v1, align 8
  %if_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %if_t, i64 %if_v)
  %if_r = call i64 @term_is_float(i64 %if_val)
  %if_ok = icmp ne i64 %if_r, 0
  br i1 %if_ok, label %dispatch, label %fail_lbl_v0

op_is_number:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %in_t2 = load i64, ptr %t1, align 8
  %in_v2 = load i64, ptr %v1, align 8
  %in_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %in_t2, i64 %in_v2)
  %in_r = call i64 @term_is_number(i64 %in_val)
  %in_ok = icmp ne i64 %in_r, 0
  br i1 %in_ok, label %dispatch, label %fail_lbl_v0

op_is_atom:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ia_t = load i64, ptr %t1, align 8
  %ia_v = load i64, ptr %v1, align 8
  %iat_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ia_t, i64 %ia_v)
  %ia_m = and i64 %iat_val, 63
  %ia_ok = icmp eq i64 %ia_m, 11
  br i1 %ia_ok, label %dispatch, label %fail_lbl_v0

op_is_boolean:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ib_t = load i64, ptr %t1, align 8
  %ib_v = load i64, ptr %v1, align 8
  %ib_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ib_t, i64 %ib_v)
  %ib_f = icmp eq i64 %ib_val, 11
  %ib_tr = icmp eq i64 %ib_val, 75
  %ib_ok = or i1 %ib_f, %ib_tr
  br i1 %ib_ok, label %dispatch, label %fail_lbl_v0

op_is_pid:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ip_t = load i64, ptr %t1, align 8
  %ip_v = load i64, ptr %v1, align 8
  %ip_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ip_t, i64 %ip_v)
  %ip_m = and i64 %ip_val, 15
  %ip_ok = icmp eq i64 %ip_m, 3
  br i1 %ip_ok, label %dispatch, label %fail_lbl_v0

op_is_port:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ipo_t = load i64, ptr %t1, align 8
  %ipo_v = load i64, ptr %v1, align 8
  %ipo_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ipo_t, i64 %ipo_v)
  %ipo_m = and i64 %ipo_val, 15
  %ipo_ok = icmp eq i64 %ipo_m, 7
  br i1 %ipo_ok, label %dispatch, label %fail_lbl_v0

op_is_reference:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ir_t = load i64, ptr %t1, align 8
  %ir_v = load i64, ptr %v1, align 8
  %ir_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ir_t, i64 %ir_v)
  %ir_im2 = and i64 %ir_val, 63
  %ir_is_im2 = icmp eq i64 %ir_im2, 43 ; TAG_IMMED2_REF = 0x2B
  br i1 %ir_is_im2, label %dispatch, label %ir_chk_box
ir_chk_box:
  %ir_pt = and i64 %ir_val, 3
  %ir_b = icmp eq i64 %ir_pt, 2
  br i1 %ir_b, label %ir_h, label %fail_lbl_v0
ir_h:
  %ir_a = and i64 %ir_val, -4
  %ir_p = inttoptr i64 %ir_a to ptr
  %ir_hdr = load i64, ptr %ir_p, align 8
  %ir_st = and i64 %ir_hdr, 63
  %ir_ok = icmp eq i64 %ir_st, 16
  br i1 %ir_ok, label %dispatch, label %fail_lbl_v0

op_is_nil:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %inl_t = load i64, ptr %t1, align 8
  %inl_v = load i64, ptr %v1, align 8
  %inl_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %inl_t, i64 %inl_v)
  %inl_ok = icmp eq i64 %inl_val, 59
  br i1 %inl_ok, label %dispatch, label %fail_lbl_v0

op_is_list:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %il_t = load i64, ptr %t1, align 8
  %il_v = load i64, ptr %v1, align 8
  %il_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %il_t, i64 %il_v)
  %il_n = icmp eq i64 %il_val, 59
  %il_pt = and i64 %il_val, 3
  %il_c = icmp eq i64 %il_pt, 1
  %il_ok = or i1 %il_n, %il_c
  br i1 %il_ok, label %dispatch, label %fail_lbl_v0

op_is_nonempty_list:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %inel_t = load i64, ptr %t1, align 8
  %inel_v = load i64, ptr %v1, align 8
  %inel_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %inel_t, i64 %inel_v)
  %inel_pt = and i64 %inel_val, 3
  %inel_ok = icmp eq i64 %inel_pt, 1
  br i1 %inel_ok, label %dispatch, label %fail_lbl_v0

op_is_tuple:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %it_t = load i64, ptr %t1, align 8
  %it_v = load i64, ptr %v1, align 8
  %it_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %it_t, i64 %it_v)
  %it_pt = and i64 %it_val, 3
  %it_b = icmp eq i64 %it_pt, 2
  br i1 %it_b, label %it_h, label %fail_lbl_v0
it_h:
  %it_a = and i64 %it_val, -4
  %it_p = inttoptr i64 %it_a to ptr
  %it_hdr = load i64, ptr %it_p, align 8
  %it_st = and i64 %it_hdr, 63
  %it_ok = icmp eq i64 %it_st, 0
  br i1 %it_ok, label %dispatch, label %fail_lbl_v0

op_test_arity:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Reg
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Arity
  %ta_t = load i64, ptr %t1, align 8
  %ta_v = load i64, ptr %v1, align 8
  %ta_ar = load i64, ptr %v2, align 8
  %ta_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ta_t, i64 %ta_v)
  %ta_pt = and i64 %ta_val, 3
  %ta_b = icmp eq i64 %ta_pt, 2
  br i1 %ta_b, label %ta_h, label %fail_lbl_v0
ta_h:
  %ta_a = and i64 %ta_val, -4
  %ta_p = inttoptr i64 %ta_a to ptr
  %ta_hdr = load i64, ptr %ta_p, align 8
  %ta_exp = shl i64 %ta_ar, 6
  %ta_ok = icmp eq i64 %ta_hdr, %ta_exp
  br i1 %ta_ok, label %dispatch, label %fail_lbl_v0

op_is_tagged_tuple:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Reg
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Arity
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; TagAtom
  %itt_t = load i64, ptr %t1, align 8
  %itt_v = load i64, ptr %v1, align 8
  %itt_ar = load i64, ptr %v2, align 8
  %itt_at = load i64, ptr %t3, align 8
  %itt_av = load i64, ptr %v3, align 8
  %itt_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %itt_t, i64 %itt_v)
  %itt_tag = call i64 @eval_src(ptr %proc, ptr %mod, i64 %itt_at, i64 %itt_av)
  %itt_pt = and i64 %itt_val, 3
  %itt_b = icmp eq i64 %itt_pt, 2
  br i1 %itt_b, label %itt_h, label %fail_lbl_v0
itt_h:
  %itt_a = and i64 %itt_val, -4
  %itt_p = inttoptr i64 %itt_a to ptr
  %itt_hdr = load i64, ptr %itt_p, align 8
  %itt_exp = shl i64 %itt_ar, 6
  %itt_h_ok = icmp eq i64 %itt_hdr, %itt_exp
  br i1 %itt_h_ok, label %itt_e1, label %fail_lbl_v0
itt_e1:
  %itt_e1p = getelementptr i64, ptr %itt_p, i64 1
  %itt_e1v = load i64, ptr %itt_e1p, align 8
  %itt_ok = icmp eq i64 %itt_e1v, %itt_tag
  br i1 %itt_ok, label %dispatch, label %fail_lbl_v0

op_is_binary:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ibn_t = load i64, ptr %t1, align 8
  %ibn_v = load i64, ptr %v1, align 8
  %ibn_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ibn_t, i64 %ibn_v)
  %ibn_pt = and i64 %ibn_val, 3
  %ibn_b = icmp eq i64 %ibn_pt, 2
  br i1 %ibn_b, label %ibn_h, label %fail_lbl_v0
ibn_h:
  %ibn_a = and i64 %ibn_val, -4
  %ibn_p = inttoptr i64 %ibn_a to ptr
  %ibn_hdr = load i64, ptr %ibn_p, align 8
  %ibn_st = and i64 %ibn_hdr, 63
  %ibn_isb1 = icmp eq i64 %ibn_st, 32
  %ibn_isb2 = icmp eq i64 %ibn_st, 40
  %ibn_isb = or i1 %ibn_isb1, %ibn_isb2
  br i1 %ibn_isb, label %ibn_align, label %fail_lbl_v0
ibn_align:
  %ibn_bp = getelementptr i64, ptr %ibn_p, i64 1
  %ibn_bits = load i64, ptr %ibn_bp, align 8
  %ibn_rem = and i64 %ibn_bits, 7
  %ibn_ok = icmp eq i64 %ibn_rem, 0
  br i1 %ibn_ok, label %dispatch, label %fail_lbl_v0

op_is_bitstr:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ibs_t = load i64, ptr %t1, align 8
  %ibs_v = load i64, ptr %v1, align 8
  %ibs_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ibs_t, i64 %ibs_v)
  %ibs_pt = and i64 %ibs_val, 3
  %ibs_b = icmp eq i64 %ibs_pt, 2
  br i1 %ibs_b, label %ibs_h, label %fail_lbl_v0
ibs_h:
  %ibs_a = and i64 %ibs_val, -4
  %ibs_p = inttoptr i64 %ibs_a to ptr
  %ibs_hdr = load i64, ptr %ibs_p, align 8
  %ibs_st = and i64 %ibs_hdr, 63
  %ibs_ok1 = icmp eq i64 %ibs_st, 32
  %ibs_ok2 = icmp eq i64 %ibs_st, 40
  %ibs_ok = or i1 %ibs_ok1, %ibs_ok2
  br i1 %ibs_ok, label %dispatch, label %fail_lbl_v0

op_is_map:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %im_t = load i64, ptr %t1, align 8
  %im_v = load i64, ptr %v1, align 8
  %im_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %im_t, i64 %im_v)
  %im_pt = and i64 %im_val, 3
  %im_b = icmp eq i64 %im_pt, 2
  br i1 %im_b, label %im_h, label %fail_lbl_v0
im_h:
  %im_a = and i64 %im_val, -4
  %imap_p = inttoptr i64 %im_a to ptr
  %im_hdr = load i64, ptr %imap_p, align 8
  %im_st = and i64 %im_hdr, 63
  %im_ok = icmp eq i64 %im_st, 44
  br i1 %im_ok, label %dispatch, label %fail_lbl_v0

op_is_function:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ifn_t = load i64, ptr %t1, align 8
  %ifn_v = load i64, ptr %v1, align 8
  %ifn_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ifn_t, i64 %ifn_v)
  %ifn_pt = and i64 %ifn_val, 3
  %ifn_b = icmp eq i64 %ifn_pt, 2
  br i1 %ifn_b, label %ifn_h, label %fail_lbl_v0
ifn_h:
  %ifn_a = and i64 %ifn_val, -4
  %ifn_p = inttoptr i64 %ifn_a to ptr
  %ifn_hdr = load i64, ptr %ifn_p, align 8
  %ifn_st = and i64 %ifn_hdr, 63
  %ifn_ok = icmp eq i64 %ifn_st, 20
  br i1 %ifn_ok, label %dispatch, label %fail_lbl_v0

op_is_function2:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %if2_t = load i64, ptr %t1, align 8
  %if2_v = load i64, ptr %v1, align 8
  %if2_at = load i64, ptr %t2, align 8
  %if2_av = load i64, ptr %v2, align 8
  %if2_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %if2_t, i64 %if2_v)
  %if2_ar_t = call i64 @eval_src(ptr %proc, ptr %mod, i64 %if2_at, i64 %if2_av)
  %if2_ar = ashr i64 %if2_ar_t, 4
  %if2_pt = and i64 %if2_val, 3
  %if2_b = icmp eq i64 %if2_pt, 2
  br i1 %if2_b, label %if2_h, label %fail_lbl_v0
if2_h:
  %if2_a = and i64 %if2_val, -4
  %if2_p = inttoptr i64 %if2_a to ptr
  %if2_hdr = load i64, ptr %if2_p, align 8
  %if2_st = and i64 %if2_hdr, 63
  %if2_isf = icmp eq i64 %if2_st, 20
  br i1 %if2_isf, label %if2_chk_ar, label %fail_lbl_v0
if2_chk_ar:
  %if2_mp = getelementptr i64, ptr %if2_p, i64 1
  %if2_meta = load i64, ptr %if2_mp, align 8
  %if2_fa = and i64 %if2_meta, 4294967295
  %if2_ok = icmp eq i64 %if2_fa, %if2_ar
  br i1 %if2_ok, label %dispatch, label %fail_lbl_v0

fail_lbl_v0:
  %fl_lbl = load i64, ptr %v0, align 8
  %fl_tgt = call ptr @get_label_ptr(ptr %mod, i64 %fl_lbl)
  store ptr %fl_tgt, ptr %ip_slot, align 8
  br label %dispatch

; --- Select Instructions (select_val, select_tuple_arity) ---
op_select_val:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Src
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; {list, N}
  %sv_st = load i64, ptr %t0, align 8
  %sv_sv = load i64, ptr %v0, align 8
  %sv_fail = load i64, ptr %v1, align 8
  %sv_n = load i64, ptr %v2, align 8
  %sv_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %sv_st, i64 %sv_sv)
  %sv_pairs = lshr i64 %sv_n, 1
  br label %sv_loop
sv_loop:
  %svi = phi i64 [ 0, %op_select_val ], [ %svi_n, %sv_cont ]
  %sv_found_lbl = phi i64 [ %sv_fail, %op_select_val ], [ %sv_lbl_n, %sv_cont ]
  %sv_hit = phi i1 [ false, %op_select_val ], [ %sv_hit_n, %sv_cont ]
  %sv_cmp = icmp slt i64 %svi, %sv_pairs
  br i1 %sv_cmp, label %sv_body, label %sv_done
sv_body:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; CandVal
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; CandLbl
  br i1 %sv_hit, label %sv_cont_skip, label %sv_check
sv_check:
  %svc_t = load i64, ptr %t3, align 8
  %svc_v = load i64, ptr %v3, align 8
  %svc_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %svc_t, i64 %svc_v)
  %svc_eq = call i64 @term_eq_exact(i64 %sv_val, i64 %svc_val)
  %svc_ok = icmp ne i64 %svc_eq, 0
  %svc_lbl = load i64, ptr %v4, align 8
  %sv_lbl_c = select i1 %svc_ok, i64 %svc_lbl, i64 %sv_found_lbl
  br label %sv_cont
sv_cont_skip:
  br label %sv_cont
sv_cont:
  %sv_lbl_n = phi i64 [ %sv_lbl_c, %sv_check ], [ %sv_found_lbl, %sv_cont_skip ]
  %sv_hit_n = phi i1 [ %svc_ok, %sv_check ], [ true, %sv_cont_skip ]
  %svi_n = add i64 %svi, 1
  br label %sv_loop
sv_done:
  %sv_tgt = call ptr @get_label_ptr(ptr %mod, i64 %sv_found_lbl)
  store ptr %sv_tgt, ptr %ip_slot, align 8
  br label %dispatch

op_select_tuple_arity:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Src
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; {list, N}
  %sta_st = load i64, ptr %t0, align 8
  %sta_sv = load i64, ptr %v0, align 8
  %sta_fail = load i64, ptr %v1, align 8
  %sta_n = load i64, ptr %v2, align 8
  %sta_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %sta_st, i64 %sta_sv)
  %sta_addr = and i64 %sta_val, -4
  %sta_p = inttoptr i64 %sta_addr to ptr
  %sta_hdr = load i64, ptr %sta_p, align 8
  %sta_ar = lshr i64 %sta_hdr, 6
  %sta_pairs = lshr i64 %sta_n, 1
  br label %sta_loop
sta_loop:
  %stai = phi i64 [ 0, %op_select_tuple_arity ], [ %stai_n, %sta_cont ]
  %sta_lbl = phi i64 [ %sta_fail, %op_select_tuple_arity ], [ %sta_lbl_n, %sta_cont ]
  %sta_hit = phi i1 [ false, %op_select_tuple_arity ], [ %sta_hit_n, %sta_cont ]
  %sta_cmp = icmp slt i64 %stai, %sta_pairs
  br i1 %sta_cmp, label %sta_body, label %sta_done
sta_body:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4)
  br i1 %sta_hit, label %sta_skip, label %sta_chk
sta_chk:
  %stac_ar = load i64, ptr %v3, align 8
  %stac_lbl = load i64, ptr %v4, align 8
  %stac_ok = icmp eq i64 %sta_ar, %stac_ar
  %sta_lc = select i1 %stac_ok, i64 %stac_lbl, i64 %sta_lbl
  br label %sta_cont
sta_skip:
  br label %sta_cont
sta_cont:
  %sta_lbl_n = phi i64 [ %sta_lc, %sta_chk ], [ %sta_lbl, %sta_skip ]
  %sta_hit_n = phi i1 [ %stac_ok, %sta_chk ], [ true, %sta_skip ]
  %stai_n = add i64 %stai, 1
  br label %sta_loop
sta_done:
  %sta_tgt = call ptr @get_label_ptr(ptr %mod, i64 %sta_lbl)
  store ptr %sta_tgt, ptr %ip_slot, align 8
  br label %dispatch

; --- Lists & Tuples ---
op_put_list:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Hd
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Tl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Dst
  %pl_t0 = load i64, ptr %t0, align 8
  %pl_v0 = load i64, ptr %v0, align 8
  %pl_t1 = load i64, ptr %t1, align 8
  %pl_v1 = load i64, ptr %v1, align 8
  %pl_t2 = load i64, ptr %t2, align 8
  %pl_v2 = load i64, ptr %v2, align 8
  %pl_hd = call i64 @eval_src(ptr %proc, ptr %mod, i64 %pl_t0, i64 %pl_v0)
  %pl_tl = call i64 @eval_src(ptr %proc, ptr %mod, i64 %pl_t1, i64 %pl_v1)
  %pl_res = call i64 @term_make_cons(ptr %proc, i64 %pl_hd, i64 %pl_tl)
  call void @store_dst(ptr %proc, i64 %pl_t2, i64 %pl_v2, i64 %pl_res)
  br label %dispatch

op_get_list:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Src
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; HdDst
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; TlDst
  %gl_t0 = load i64, ptr %t0, align 8
  %gl_v0 = load i64, ptr %v0, align 8
  %gl_t1 = load i64, ptr %t1, align 8
  %gl_v1 = load i64, ptr %v1, align 8
  %gl_t2 = load i64, ptr %t2, align 8
  %gl_v2 = load i64, ptr %v2, align 8
  %gl_l = call i64 @eval_src(ptr %proc, ptr %mod, i64 %gl_t0, i64 %gl_v0)
  %gl_a = and i64 %gl_l, -4
  %gl_p = inttoptr i64 %gl_a to ptr
  %gl_hd = load i64, ptr %gl_p, align 8
  %gl_tlp = getelementptr i64, ptr %gl_p, i64 1
  %gl_tl = load i64, ptr %gl_tlp, align 8
  call void @store_dst(ptr %proc, i64 %gl_t1, i64 %gl_v1, i64 %gl_hd)
  call void @store_dst(ptr %proc, i64 %gl_t2, i64 %gl_v2, i64 %gl_tl)
  br label %dispatch

op_get_hd:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %gh_t0 = load i64, ptr %t0, align 8
  %gh_v0 = load i64, ptr %v0, align 8
  %gh_t1 = load i64, ptr %t1, align 8
  %gh_v1 = load i64, ptr %v1, align 8
  %gh_l = call i64 @eval_src(ptr %proc, ptr %mod, i64 %gh_t0, i64 %gh_v0)
  %gh_a = and i64 %gh_l, -4
  %gh_p = inttoptr i64 %gh_a to ptr
  %gh_hd = load i64, ptr %gh_p, align 8
  call void @store_dst(ptr %proc, i64 %gh_t1, i64 %gh_v1, i64 %gh_hd)
  br label %dispatch

op_get_tl:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %gt_t0 = load i64, ptr %t0, align 8
  %gt_v0 = load i64, ptr %v0, align 8
  %gt_t1 = load i64, ptr %t1, align 8
  %gt_v1 = load i64, ptr %v1, align 8
  %gt_l = call i64 @eval_src(ptr %proc, ptr %mod, i64 %gt_t0, i64 %gt_v0)
  %gt_a = and i64 %gt_l, -4
  %gt_p = inttoptr i64 %gt_a to ptr
  %gt_tlp = getelementptr i64, ptr %gt_p, i64 1
  %gt_tl = load i64, ptr %gt_tlp, align 8
  call void @store_dst(ptr %proc, i64 %gt_t1, i64 %gt_v1, i64 %gt_tl)
  br label %dispatch

op_put_tuple2:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Dst
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; {list, N}
  %pt2_dt = load i64, ptr %t0, align 8
  %pt2_dv = load i64, ptr %v0, align 8
  %pt2_n  = load i64, ptr %v1, align 8
  %pt2_w  = add i64 %pt2_n, 1
  %pt2_p  = call ptr @heap_alloc(ptr %proc, i64 %pt2_w)
  %pt2_h  = shl i64 %pt2_n, 6
  store i64 %pt2_h, ptr %pt2_p, align 8
  br label %pt2_loop
pt2_loop:
  %pt2i = phi i64 [ 1, %op_put_tuple2 ], [ %pt2i_n, %pt2_body ]
  %pt2c = icmp sle i64 %pt2i, %pt2_n
  br i1 %pt2c, label %pt2_body, label %pt2_done
pt2_body:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %pt2_et = load i64, ptr %t2, align 8
  %pt2_ev = load i64, ptr %v2, align 8
  %pt2_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %pt2_et, i64 %pt2_ev)
  %pt2_ep = getelementptr i64, ptr %pt2_p, i64 %pt2i
  store i64 %pt2_val, ptr %pt2_ep, align 8
  %pt2i_n = add i64 %pt2i, 1
  br label %pt2_loop
pt2_done:
  %pt2_i = ptrtoint ptr %pt2_p to i64
  %pt2_t = or i64 %pt2_i, 2
  call void @store_dst(ptr %proc, i64 %pt2_dt, i64 %pt2_dv, i64 %pt2_t)
  br label %dispatch

op_get_tuple_element:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Src
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; 0-based Idx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Dst
  %gte_t0 = load i64, ptr %t0, align 8
  %gte_v0 = load i64, ptr %v0, align 8
  %gte_idx = load i64, ptr %v1, align 8
  %gte_t2 = load i64, ptr %t2, align 8
  %gte_v2 = load i64, ptr %v2, align 8
  %gte_tup = call i64 @eval_src(ptr %proc, ptr %mod, i64 %gte_t0, i64 %gte_v0)
  %gte_pt = and i64 %gte_tup, 3
  %gte_isb = icmp eq i64 %gte_pt, 2
  br i1 %gte_isb, label %gte_ok, label %gte_bad
gte_bad:
  %gte_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %gte_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %gte_cp, align 8
  store i64 331, ptr %gte_rp, align 8
  br label %handle_exception
gte_ok:
  %gte_a = and i64 %gte_tup, -4
  %gte_p = inttoptr i64 %gte_a to ptr
  %gte_off = add i64 %gte_idx, 1
  %gte_ep = getelementptr i64, ptr %gte_p, i64 %gte_off
  %gte_val = load i64, ptr %gte_ep, align 8
  call void @store_dst(ptr %proc, i64 %gte_t2, i64 %gte_v2, i64 %gte_val)
  br label %dispatch

op_set_tuple_element:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; NewElem
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Tuple
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; 0-based Idx
  %ste_t0 = load i64, ptr %t0, align 8
  %ste_v0 = load i64, ptr %v0, align 8
  %ste_t1 = load i64, ptr %t1, align 8
  %ste_v1 = load i64, ptr %v1, align 8
  %ste_idx = load i64, ptr %v2, align 8
  %ste_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ste_t0, i64 %ste_v0)
  %ste_tup = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ste_t1, i64 %ste_v1)
  %ste_a = and i64 %ste_tup, -4
  %ste_p = inttoptr i64 %ste_a to ptr
  %ste_off = add i64 %ste_idx, 1
  %ste_ep = getelementptr i64, ptr %ste_p, i64 %ste_off
  store i64 %ste_val, ptr %ste_ep, align 8
  br label %dispatch

; --- Maps (put_map_assoc, put_map_exact, has_map_fields, get_map_elements) ---
op_put_map_assoc:
  br label %do_put_map

op_put_map_exact:
  br label %do_put_map

do_put_map:
  %pm_is_exact = phi i1 [ false, %op_put_map_assoc ], [ true, %op_put_map_exact ]
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; SrcMap
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Dst
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Live
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; {list, N}
  %pma_fl = load i64, ptr %v0, align 8
  %pma_st = load i64, ptr %t1, align 8
  %pma_sv = load i64, ptr %v1, align 8
  %pma_dt = load i64, ptr %t2, align 8
  %pma_dv = load i64, ptr %v2, align 8
  %pma_n  = load i64, ptr %v4, align 8
  %pma_m0 = call i64 @eval_src(ptr %proc, ptr %mod, i64 %pma_st, i64 %pma_sv)
  ; Validate SrcMap is a boxed map (ptag==2, subtag==44)
  %pma_pt = and i64 %pma_m0, 3
  %pma_isb = icmp eq i64 %pma_pt, 2
  br i1 %pma_isb, label %pma_chk_hdr, label %pma_badmap
pma_chk_hdr:
  %pma_ma = and i64 %pma_m0, -4
  %pma_mp = inttoptr i64 %pma_ma to ptr
  %pma_mh = load i64, ptr %pma_mp, align 8
  %pma_ms = and i64 %pma_mh, 63
  %pma_ism = icmp eq i64 %pma_ms, 44
  br i1 %pma_ism, label %pma_init, label %pma_badmap
pma_badmap:
  %pma_has_fl = icmp ne i64 %pma_fl, 0
  br i1 %pma_has_fl, label %fail_lbl_v0, label %pma_raise_bm
pma_raise_bm:
  %pma_bma = call i64 @atom_intern(ptr @.a_badmap, i64 6)
  %pma_bmt = call i64 @make_tuple2(ptr %proc, i64 %pma_bma, i64 %pma_m0)
  %pma_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %pma_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %pma_cp, align 8
  store i64 %pma_bmt, ptr %pma_rp, align 8
  br label %handle_exception
pma_init:
  %pma_pairs = lshr i64 %pma_n, 1
  br label %pma_loop
pma_loop:
  %pmai = phi i64 [ 0, %pma_init ], [ %pmai_n, %pma_put ]
  %pma_cur = phi i64 [ %pma_m0, %pma_init ], [ %pma_next, %pma_put ]
  %pma_cmp = icmp slt i64 %pmai, %pma_pairs
  br i1 %pma_cmp, label %pma_body, label %pma_done
pma_body:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t5, ptr %v5) ; Key
  call void @beam_decode_operand(ptr %ip_slot, ptr %t6, ptr %v6) ; Val
  %pmak_t = load i64, ptr %t5, align 8
  %pmak_v = load i64, ptr %v5, align 8
  %pmav_t = load i64, ptr %t6, align 8
  %pmav_v = load i64, ptr %v6, align 8
  %pmak = call i64 @eval_src(ptr %proc, ptr %mod, i64 %pmak_t, i64 %pmak_v)
  %pmav = call i64 @eval_src(ptr %proc, ptr %mod, i64 %pmav_t, i64 %pmav_v)
  br i1 %pm_is_exact, label %pma_chk_key, label %pma_put
pma_chk_key:
  %pma_kh = call i64 @term_map_get(i64 %pma_cur, i64 %pmak, ptr %hmf_tmp)
  %pma_kex = icmp ne i64 %pma_kh, 0
  br i1 %pma_kex, label %pma_put, label %pma_badkey
pma_badkey:
  %pma_kfl = icmp ne i64 %pma_fl, 0
  br i1 %pma_kfl, label %fail_lbl_v0, label %pma_raise_bk
pma_raise_bk:
  %pma_bka = call i64 @atom_intern(ptr @.a_badkey, i64 6)
  %pma_bkt = call i64 @make_tuple2(ptr %proc, i64 %pma_bka, i64 %pmak)
  %pma_kcp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %pma_krp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %pma_kcp, align 8
  store i64 %pma_bkt, ptr %pma_krp, align 8
  br label %handle_exception
pma_put:
  %pma_next = call i64 @term_map_put(ptr %proc, i64 %pma_cur, i64 %pmak, i64 %pmav)
  %pmai_n = add i64 %pmai, 1
  br label %pma_loop
pma_done:
  call void @store_dst(ptr %proc, i64 %pma_dt, i64 %pma_dv, i64 %pma_cur)
  br label %dispatch

op_has_map_fields:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; SrcMap
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; {list, N}
  %hmf_st = load i64, ptr %t1, align 8
  %hmf_sv = load i64, ptr %v1, align 8
  %hmf_n  = load i64, ptr %v2, align 8
  %hmf_m  = call i64 @eval_src(ptr %proc, ptr %mod, i64 %hmf_st, i64 %hmf_sv)
  br label %hmf_loop
hmf_loop:
  %hmfi = phi i64 [ 0, %op_has_map_fields ], [ %hmfi_n, %hmf_body ]
  %hmf_ok = phi i1 [ true, %op_has_map_fields ], [ %hmf_ok_n, %hmf_body ]
  %hmfc = icmp slt i64 %hmfi, %hmf_n
  br i1 %hmfc, label %hmf_body, label %hmf_done
hmf_body:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3)
  %hmfk_t = load i64, ptr %t3, align 8
  %hmfk_v = load i64, ptr %v3, align 8
  %hmfk = call i64 @eval_src(ptr %proc, ptr %mod, i64 %hmfk_t, i64 %hmfk_v)
  %hmf_h = call i64 @term_map_get(i64 %hmf_m, i64 %hmfk, ptr %hmf_tmp)
  %hmf_h1 = icmp ne i64 %hmf_h, 0
  %hmf_ok_n = and i1 %hmf_ok, %hmf_h1
  %hmfi_n = add i64 %hmfi, 1
  br label %hmf_loop
hmf_done:
  br i1 %hmf_ok, label %dispatch, label %fail_lbl_v0

op_get_map_elements:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; SrcMap
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; {list, N}
  %gme_st = load i64, ptr %t1, align 8
  %gme_sv = load i64, ptr %v1, align 8
  %gme_n  = load i64, ptr %v2, align 8
  %gme_m  = call i64 @eval_src(ptr %proc, ptr %mod, i64 %gme_st, i64 %gme_sv)
  %gme_pairs = lshr i64 %gme_n, 1
  br label %gme_loop
gme_loop:
  %gmei = phi i64 [ 0, %op_get_map_elements ], [ %gmei_n, %gme_cont ]
  %gme_ok = phi i1 [ true, %op_get_map_elements ], [ %gme_ok_n, %gme_cont ]
  %gmec = icmp slt i64 %gmei, %gme_pairs
  br i1 %gmec, label %gme_body, label %gme_done
gme_body:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Key
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Dst
  br i1 %gme_ok, label %gme_lookup, label %gme_skip
gme_lookup:
  %gmek_t = load i64, ptr %t3, align 8
  %gmek_v = load i64, ptr %v3, align 8
  %gmek = call i64 @eval_src(ptr %proc, ptr %mod, i64 %gmek_t, i64 %gmek_v)
  %gme_h = call i64 @term_map_get(i64 %gme_m, i64 %gmek, ptr %gme_val_slot)
  %gme_hit = icmp ne i64 %gme_h, 0
  br i1 %gme_hit, label %gme_store, label %gme_cont
gme_store:
  %gme_dt = load i64, ptr %t4, align 8
  %gme_dv = load i64, ptr %v4, align 8
  %gme_v = load i64, ptr %gme_val_slot, align 8
  call void @store_dst(ptr %proc, i64 %gme_dt, i64 %gme_dv, i64 %gme_v)
  br label %gme_cont
gme_skip:
  br label %gme_cont
gme_cont:
  %gme_ok_n = phi i1 [ true, %gme_store ], [ false, %gme_lookup ], [ false, %gme_skip ]
  %gmei_n = add i64 %gmei, 1
  br label %gme_loop
gme_done:
  br i1 %gme_ok, label %dispatch, label %fail_lbl_v0

; --- Funs / Closures (make_fun3, call_fun, call_fun2) ---
op_make_fun3:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FunIdx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Dst
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; {list, NFree}
  %mf_idx = load i64, ptr %v0, align 8
  %mf_dt  = load i64, ptr %t1, align 8
  %mf_dv  = load i64, ptr %v1, align 8
  %mf_nf  = load i64, ptr %v2, align 8

  %mf_funs_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 16
  %mf_funs = load ptr, ptr %mf_funs_p, align 8
  %mf_fe = getelementptr %struct.FunEntry, ptr %mf_funs, i64 %mf_idx
  %mf_ar_p = getelementptr %struct.FunEntry, ptr %mf_fe, i32 0, i32 1
  %mf_lb_p = getelementptr %struct.FunEntry, ptr %mf_fe, i32 0, i32 2
  %mf_tot_ar = load i64, ptr %mf_ar_p, align 8
  %mf_lbl = load i64, ptr %mf_lb_p, align 8
  %mf_call_ar = sub i64 %mf_tot_ar, %mf_nf
  %mf_entry = call ptr @get_label_ptr(ptr %mod, i64 %mf_lbl)
  %mf_entry_i = ptrtoint ptr %mf_entry to i64

  %mf_words = add i64 %mf_nf, 3
  %mf_obj = call ptr @heap_alloc(ptr %proc, i64 %mf_words)
  %mf_har = add i64 %mf_nf, 2
  %mf_hsh = shl i64 %mf_har, 6
  %mf_hdr = or i64 %mf_hsh, 20 ; TAG_HEADER_FUN = 0x14
  store i64 %mf_hdr, ptr %mf_obj, align 8
  %mf_nf_sh = shl i64 %mf_nf, 32
  %mf_meta = or i64 %mf_nf_sh, %mf_call_ar
  %mf_mp = getelementptr i64, ptr %mf_obj, i64 1
  %mf_ep = getelementptr i64, ptr %mf_obj, i64 2
  store i64 %mf_meta, ptr %mf_mp, align 8
  store i64 %mf_entry_i, ptr %mf_ep, align 8
  br label %mf_loop
mf_loop:
  %mfi = phi i64 [ 0, %op_make_fun3 ], [ %mfi_n, %mf_body ]
  %mfc = icmp slt i64 %mfi, %mf_nf
  br i1 %mfc, label %mf_body, label %mf_done
mf_body:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3)
  %mff_t = load i64, ptr %t3, align 8
  %mff_v = load i64, ptr %v3, align 8
  %mff_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %mff_t, i64 %mff_v)
  %mff_off = add i64 3, %mfi
  %mff_p = getelementptr i64, ptr %mf_obj, i64 %mff_off
  store i64 %mff_val, ptr %mff_p, align 8
  %mfi_n = add i64 %mfi, 1
  br label %mf_loop
mf_done:
  %mf_oi = ptrtoint ptr %mf_obj to i64
  %mf_term = or i64 %mf_oi, 2
  call void @store_dst(ptr %proc, i64 %mf_dt, i64 %mf_dv, i64 %mf_term)
  br label %dispatch

op_call_fun:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Arity
  %cf_ar = load i64, ptr %v0, align 8
  %cf_xp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %cf_ar
  %cf_fun = load i64, ptr %cf_xp, align 8
  br label %do_call_fun

op_call_fun2:
  call void @beam_skip_operand(ptr %ip_slot) ; Tag
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Arity
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; FunReg
  %cf2_ar = load i64, ptr %v0, align 8
  %cf2_ft = load i64, ptr %t1, align 8
  %cf2_fv = load i64, ptr %v1, align 8
  %cf2_fun = call i64 @eval_src(ptr %proc, ptr %mod, i64 %cf2_ft, i64 %cf2_fv)
  br label %do_call_fun

do_call_fun:
  %dcf_ar   = phi i64 [ %cf_ar, %op_call_fun ], [ %cf2_ar, %op_call_fun2 ], [ %ap2_n, %ap2_cloop ]
  %dcf_fun  = phi i64 [ %cf_fun, %op_call_fun ], [ %cf2_fun, %op_call_fun2 ], [ %ap2_fun, %ap2_cloop ]
  %dcf_tail = phi i1  [ false, %op_call_fun ], [ false, %op_call_fun2 ], [ %ext_is_tail, %ap2_cloop ]
  %dcf_rip  = phi ptr [ null, %op_call_fun ], [ null, %op_call_fun2 ], [ %ext_ret_ip, %ap2_cloop ]
  %dcf_from_ap2 = phi i1 [ false, %op_call_fun ], [ false, %op_call_fun2 ], [ true, %ap2_cloop ]
  ; Validate boxed fun tag BEFORE dereferencing
  %dcf_pt = and i64 %dcf_fun, 3
  %dcf_isbox = icmp eq i64 %dcf_pt, 2
  br i1 %dcf_isbox, label %dcf_chk_hdr, label %dcf_badfun
dcf_chk_hdr:
  %dcf_a = and i64 %dcf_fun, -4
  %dcf_p = inttoptr i64 %dcf_a to ptr
  %dcf_hdr = load i64, ptr %dcf_p, align 8
  %dcf_sub = and i64 %dcf_hdr, 63
  %dcf_isfun = icmp eq i64 %dcf_sub, 20
  br i1 %dcf_isfun, label %dcf_chk_ent, label %dcf_badfun
dcf_badfun:
  %bf_at = call i64 @atom_intern(ptr @.a_badfun, i64 6)
  %bf_t  = call i64 @make_tuple2(ptr %proc, i64 %bf_at, i64 %dcf_fun)
  %bf_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %bf_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %bf_cp, align 8
  store i64 %bf_t, ptr %bf_rp, align 8
  br label %handle_exception
dcf_chk_ent:
  %dcf_mp = getelementptr i64, ptr %dcf_p, i64 1
  %dcf_ep = getelementptr i64, ptr %dcf_p, i64 2
  %dcf_meta = load i64, ptr %dcf_mp, align 8
  %dcf_enti = load i64, ptr %dcf_ep, align 8
  ; Check arity matches fun's expected call arity
  %dcf_exp_ar = and i64 %dcf_meta, 4294967295
  %dcf_ar_ok  = icmp eq i64 %dcf_exp_ar, %dcf_ar
  br i1 %dcf_ar_ok, label %dcf_chk_undef, label %dcf_badarity
dcf_badarity:
  ; Build args list [X0, ..., X(dcf_ar-1)] in reverse
  br label %ba_loop
ba_loop:
  %ba_i   = phi i64 [ %dcf_ar, %dcf_badarity ], [ %ba_i1, %ba_body ]
  %ba_acc = phi i64 [ 59, %dcf_badarity ], [ %ba_cell, %ba_body ]
  %ba_gt  = icmp sgt i64 %ba_i, 0
  br i1 %ba_gt, label %ba_body, label %ba_raise
ba_body:
  %ba_i1 = sub i64 %ba_i, 1
  %ba_xp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %ba_i1
  %ba_xv = load i64, ptr %ba_xp, align 8
  %ba_c  = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 %ba_xv, ptr %ba_c, align 8
  %ba_ct = getelementptr i64, ptr %ba_c, i64 1
  store i64 %ba_acc, ptr %ba_ct, align 8
  %ba_ci = ptrtoint ptr %ba_c to i64
  %ba_cell = or i64 %ba_ci, 1
  br label %ba_loop
ba_raise:
  %ba_inner = call i64 @make_tuple2(ptr %proc, i64 %dcf_fun, i64 %ba_acc)
  %ba_at    = call i64 @atom_intern(ptr @.a_badarity, i64 8)
  %ba_tup   = call i64 @make_tuple2(ptr %proc, i64 %ba_at, i64 %ba_inner)
  %ba_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %ba_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %ba_cp, align 8
  store i64 %ba_tup, ptr %ba_rp, align 8
  br label %handle_exception
dcf_chk_undef:
  ; Check if this is an export fun (bit 63 of dcf_meta set)
  %dcf_is_expfun = icmp slt i64 %dcf_meta, 0
  br i1 %dcf_is_expfun, label %dcf_call_expfun, label %dcf_chk_local_undef
dcf_call_expfun:
  %ef_m = load i64, ptr %dcf_ep, align 8 ; word[2] = ModAtom
  %ef_fp = getelementptr i64, ptr %dcf_p, i64 3
  %ef_f = load i64, ptr %ef_fp, align 8 ; word[3] = FunAtom
  %ef_nat = call i64 @bif_is_native_override(i64 %ef_m, i64 %ef_f, i64 %dcf_ar)
  %ef_unat = icmp ne i64 %ef_nat, 0
  br i1 %ef_unat, label %ef_bif, label %ef_try_erl
ef_try_erl:
  %ef_exp = call ptr @beam_find_export(i64 %ef_m, i64 %ef_f, i64 %dcf_ar)
  %ef_hexp = icmp ne ptr %ef_exp, null
  br i1 %ef_hexp, label %ef_erl, label %ef_bif
ef_erl:
  br i1 %dcf_tail, label %ef_erl_go, label %ef_erl_cp
ef_erl_cp:
  %ef_cur_ip = load ptr, ptr %ip_slot, align 8
  %ef_ret = select i1 %dcf_from_ap2, ptr %dcf_rip, ptr %ef_cur_ip
  store ptr %ef_ret, ptr %proc_cp_p, align 8
  br label %ef_erl_go
ef_erl_go:
  %ef_emp = getelementptr %struct.Export, ptr %ef_exp, i32 0, i32 4
  %ef_ecp = getelementptr %struct.Export, ptr %ef_exp, i32 0, i32 5
  %ef_em = load ptr, ptr %ef_emp, align 8
  %ef_ec = load ptr, ptr %ef_ecp, align 8
  store ptr %ef_em, ptr %mod_slot, align 8
  store ptr %ef_em, ptr %proc_mod_p, align 8
  store ptr %ef_ec, ptr %ip_slot, align 8
  br label %check_reds
ef_bif:
  %ef_br = call i64 @bif_dispatch(ptr %proc, i64 %ef_m, i64 %ef_f, i64 %dcf_ar)
  %ef_bexc = icmp eq i64 %ef_br, 0
  br i1 %ef_bexc, label %handle_exception, label %ef_bok
ef_bok:
  %ef_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  store i64 %ef_br, ptr %ef_x0p, align 8
  br i1 %dcf_tail, label %op_return, label %check_reds
dcf_chk_local_undef:
  %dcf_is_undef = icmp eq i64 %dcf_enti, 0
  br i1 %dcf_is_undef, label %dcf_raise_undef, label %dcf_set_cp
dcf_set_cp:
  br i1 %dcf_tail, label %dcf_ok, label %dcf_save_cp
dcf_save_cp:
  %dcf_cur_ip = load ptr, ptr %ip_slot, align 8
  %dcf_ret = select i1 %dcf_from_ap2, ptr %dcf_rip, ptr %dcf_cur_ip
  store ptr %dcf_ret, ptr %proc_cp_p, align 8
  br label %dcf_ok
dcf_raise_undef:
  %dcf_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %dcf_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %dcf_cp, align 8 ; error
  store i64 715, ptr %dcf_rp, align 8 ; undef
  br label %handle_exception
dcf_ok:
  %dcf_ent = inttoptr i64 %dcf_enti to ptr
  %dcf_nf = lshr i64 %dcf_meta, 32
  br label %dcf_loop
dcf_loop:
  %dcfi = phi i64 [ 0, %dcf_ok ], [ %dcfi_n, %dcf_body ]
  %dcfc = icmp slt i64 %dcfi, %dcf_nf
  br i1 %dcfc, label %dcf_body, label %dcf_go
dcf_body:
  %dcf_off = add i64 3, %dcfi
  %dcf_fp = getelementptr i64, ptr %dcf_p, i64 %dcf_off
  %dcf_fv = load i64, ptr %dcf_fp, align 8
  %dcf_xi = add i64 %dcf_ar, %dcfi
  %dcf_xp = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 %dcf_xi
  store i64 %dcf_fv, ptr %dcf_xp, align 8
  %dcfi_n = add i64 %dcfi, 1
  br label %dcf_loop
dcf_go:
  store ptr %dcf_ent, ptr %ip_slot, align 8
  %dcf_mod = call ptr @beam_module_for_ip(ptr %dcf_ent)
  %dcf_hm = icmp ne ptr %dcf_mod, null
  br i1 %dcf_hm, label %dcf_setmod, label %check_reds
dcf_setmod:
  store ptr %dcf_mod, ptr %mod_slot, align 8
  store ptr %dcf_mod, ptr %proc_mod_p, align 8
  br label %check_reds

; --- Concurrency / Mailbox ---
op_send:
  %snd_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %snd_x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %snd_dest = load i64, ptr %snd_x0p, align 8
  %snd_msg  = load i64, ptr %snd_x1p, align 8
  %snd_pidp = getelementptr %struct.Process, ptr %proc, i32 0, i32 0
  %snd_from = load i64, ptr %snd_pidp, align 8
  call void @trace_emit_send(i64 %snd_from, i64 %snd_dest, i64 %snd_msg)
  %snd_r = call i64 @bif_send_impl(ptr %proc, i64 %snd_dest, i64 %snd_msg)
  store i64 %snd_msg, ptr %snd_x0p, align 8
  br label %dispatch

op_recv_marker_reserve:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %rmr_t = load i64, ptr %t0, align 8
  %rmr_v = load i64, ptr %v0, align 8
  call void @store_dst(ptr %proc, i64 %rmr_t, i64 %rmr_v, i64 59)
  br label %dispatch

op_recv_marker_use:
  call void @beam_skip_operand(ptr %ip_slot)
  call void @mbuf_lock_acquire(ptr %proc)
  %rmu_hp = getelementptr %struct.Process, ptr %proc, i32 0, i32 19
  %rmu_sp = getelementptr %struct.Process, ptr %proc, i32 0, i32 21
  %rmu_h = load ptr, ptr %rmu_hp, align 8
  store ptr %rmu_h, ptr %rmu_sp, align 8
  call void @mbuf_lock_release(ptr %proc)
  br label %dispatch

op_loop_rec:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Dst
  call void @mbuf_lock_acquire(ptr %proc)
  %lr_save_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 21
  %lr_msg = load ptr, ptr %lr_save_p, align 8
  %lr_has = icmp ne ptr %lr_msg, null
  br i1 %lr_has, label %lr_got, label %lr_empty
lr_got:
  %lr_tp = getelementptr %struct.Message, ptr %lr_msg, i32 0, i32 1
  %lr_term = load i64, ptr %lr_tp, align 8
  call void @mbuf_lock_release(ptr %proc)
  %lr_dt = load i64, ptr %t1, align 8
  %lr_dv = load i64, ptr %v1, align 8
  call void @store_dst(ptr %proc, i64 %lr_dt, i64 %lr_dv, i64 %lr_term)
  br label %dispatch
lr_empty:
  call void @mbuf_lock_release(ptr %proc)
  br label %fail_lbl_v0

op_loop_rec_end:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Label
  call void @mbuf_lock_acquire(ptr %proc)
  %lre_save_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 21
  %lre_cur = load ptr, ptr %lre_save_p, align 8
  %lre_nn = icmp ne ptr %lre_cur, null
  br i1 %lre_nn, label %lre_adv, label %lre_rel
lre_adv:
  %lre_nxt = load ptr, ptr %lre_cur, align 8
  store ptr %lre_nxt, ptr %lre_save_p, align 8
  br label %lre_rel
lre_rel:
  call void @mbuf_lock_release(ptr %proc)
  br label %fail_lbl_v0

op_remove_message:
  call void @mbuf_lock_acquire(ptr %proc)
  %rm_head_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 19
  %rm_tail_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 20
  %rm_save_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 21
  %rm_len_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 23
  %rm_to_p   = getelementptr %struct.Process, ptr %proc, i32 0, i32 24
  %rm_head = load ptr, ptr %rm_head_p, align 8
  %rm_save = load ptr, ptr %rm_save_p, align 8
  %rm_sn = icmp eq ptr %rm_save, null
  %rm_tgt = select i1 %rm_sn, ptr %rm_head, ptr %rm_save
  %rm_has = icmp ne ptr %rm_tgt, null
  br i1 %rm_has, label %rm_unlink, label %rm_done
rm_unlink:
  %rm_msgp = getelementptr %struct.Message, ptr %rm_tgt, i32 0, i32 1
  %rm_msgv = load i64, ptr %rm_msgp, align 8
  %rm_pidp = getelementptr %struct.Process, ptr %proc, i32 0, i32 0
  %rm_pidv = load i64, ptr %rm_pidp, align 8
  call void @trace_emit_recv(i64 %rm_pidv, i64 %rm_msgv)
  %rm_nxt = load ptr, ptr %rm_tgt, align 8
  %rm_is_head = icmp eq ptr %rm_tgt, %rm_head
  br i1 %rm_is_head, label %rm_pop_head, label %rm_find_prev
rm_pop_head:
  store ptr %rm_nxt, ptr %rm_head_p, align 8
  %rm_now_empty = icmp eq ptr %rm_nxt, null
  br i1 %rm_now_empty, label %rm_clear_tail, label %rm_dec_len
rm_clear_tail:
  store ptr null, ptr %rm_tail_p, align 8
  br label %rm_dec_len
rm_find_prev:
  br label %rm_ploop
rm_ploop:
  %rm_p = phi ptr [ %rm_head, %rm_find_prev ], [ %rm_pn, %rm_pcont ]
  %rm_pn = load ptr, ptr %rm_p, align 8
  %rm_found = icmp eq ptr %rm_pn, %rm_tgt
  br i1 %rm_found, label %rm_patch, label %rm_pcont
rm_pcont:
  %rm_pnn = icmp ne ptr %rm_pn, null
  br i1 %rm_pnn, label %rm_ploop, label %rm_dec_len
rm_patch:
  store ptr %rm_nxt, ptr %rm_p, align 8
  %rm_tail = load ptr, ptr %rm_tail_p, align 8
  %rm_was_tail = icmp eq ptr %rm_tgt, %rm_tail
  br i1 %rm_was_tail, label %rm_upd_tail, label %rm_dec_len
rm_upd_tail:
  store ptr %rm_p, ptr %rm_tail_p, align 8
  br label %rm_dec_len
rm_dec_len:
  %rm_l = load i64, ptr %rm_len_p, align 8
  %rm_l1 = sub i64 %rm_l, 1
  store i64 %rm_l1, ptr %rm_len_p, align 8
  br label %rm_done
rm_done:
  %rm_new_head = load ptr, ptr %rm_head_p, align 8
  store ptr %rm_new_head, ptr %rm_save_p, align 8
  store i64 0, ptr %rm_to_p, align 8
  %rm_fl_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 3
  %rm_fl = load i64, ptr %rm_fl_p, align 8
  %rm_fl2 = and i64 %rm_fl, -5 ; clear bit 2 (F_TIMED_WAIT_ACTIVE)
  store i64 %rm_fl2, ptr %rm_fl_p, align 8
  call void @mbuf_lock_release(ptr %proc)
  br label %dispatch

op_timeout:
  call void @mbuf_lock_acquire(ptr %proc)
  %to_head_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 19
  %to_save_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 21
  %to_ns_p   = getelementptr %struct.Process, ptr %proc, i32 0, i32 24
  %to_fl_p   = getelementptr %struct.Process, ptr %proc, i32 0, i32 3
  %to_head = load ptr, ptr %to_head_p, align 8
  store ptr %to_head, ptr %to_save_p, align 8
  store i64 0, ptr %to_ns_p, align 8
  %to_fl = load i64, ptr %to_fl_p, align 8
  %to_fl2 = and i64 %to_fl, -5
  store i64 %to_fl2, ptr %to_fl_p, align 8
  call void @mbuf_lock_release(ptr %proc)
  br label %dispatch

op_wait:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Label
  %w_lbl = load i64, ptr %v0, align 8
  %w_tgt = call ptr @get_label_ptr(ptr %mod, i64 %w_lbl)
  store ptr %w_tgt, ptr %proc_ip_p, align 8
  ret i64 1 ; WAIT

op_wait_timeout:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Label
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Time
  %wt_lbl = load i64, ptr %v0, align 8
  %wt_t1 = load i64, ptr %t1, align 8
  %wt_v1 = load i64, ptr %v1, align 8
  %wt_tv = call i64 @eval_src(ptr %proc, ptr %mod, i64 %wt_t1, i64 %wt_v1)
  %wt_inf = icmp eq i64 %wt_tv, 1163 ; 'infinity'
  br i1 %wt_inf, label %wt_block, label %wt_ms
wt_ms:
  %wt_msv = ashr i64 %wt_tv, 4
  %wt_zero = icmp sle i64 %wt_msv, 0
  br i1 %wt_zero, label %dispatch, label %wt_deadline
wt_deadline:
  %wt_fl_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 3
  %wt_ns_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 24
  %wt_fl   = load i64, ptr %wt_fl_p, align 8
  %wt_dl   = load i64, ptr %wt_ns_p, align 8
  %wt_now  = call i64 @hal_time_ns()
  %wt_act  = and i64 %wt_fl, 4
  %wt_armed = icmp ne i64 %wt_act, 0
  br i1 %wt_armed, label %wt_chk, label %wt_set
wt_set:
  %wt_fl_on = or i64 %wt_fl, 4
  store i64 %wt_fl_on, ptr %wt_fl_p, align 8
  %wt_add = mul i64 %wt_msv, 1000000
  %wt_new_dl = add i64 %wt_now, %wt_add
  store i64 %wt_new_dl, ptr %wt_ns_p, align 8
  br label %wt_block
wt_chk:
  %wt_dl_zero = icmp eq i64 %wt_dl, 0
  %wt_dl_past = icmp uge i64 %wt_now, %wt_dl
  %wt_expired = or i1 %wt_dl_zero, %wt_dl_past
  br i1 %wt_expired, label %wt_expire, label %wt_block
wt_expire:
  %wt_fl_off = and i64 %wt_fl, -5
  store i64 %wt_fl_off, ptr %wt_fl_p, align 8
  store i64 0, ptr %wt_ns_p, align 8
  br label %dispatch
wt_block:
  %wt_tgt = call ptr @get_label_ptr(ptr %mod, i64 %wt_lbl)
  store ptr %wt_tgt, ptr %proc_ip_p, align 8
  ret i64 1 ; WAIT

; --- Floats ---
op_fclearerror:
  br label %dispatch
op_fcheckerror:
  call void @beam_skip_operand(ptr %ip_slot)
  br label %dispatch
op_fmove:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %fm_t0 = load i64, ptr %t0, align 8
  %fm_v0 = load i64, ptr %v0, align 8
  %fm_t1 = load i64, ptr %t1, align 8
  %fm_v1 = load i64, ptr %v1, align 8
  %fm_to_fr = icmp eq i64 %fm_t1, 72
  br i1 %fm_to_fr, label %fm_load, label %fm_store
fm_load:
  %fm_term = call i64 @eval_src(ptr %proc, ptr %mod, i64 %fm_t0, i64 %fm_v0)
  %fm_d = call double @term_to_double(i64 %fm_term)
  %fm_fp = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fm_v1
  store double %fm_d, ptr %fm_fp, align 8
  br label %dispatch
fm_store:
  %fm_sp = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fm_v0
  %fm_sd = load double, ptr %fm_sp, align 8
  %fm_box = call i64 @term_make_float(ptr %proc, double %fm_sd)
  call void @store_dst(ptr %proc, i64 %fm_t1, i64 %fm_v1, i64 %fm_box)
  br label %dispatch

op_fconv:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %fc_t0 = load i64, ptr %t0, align 8
  %fc_v0 = load i64, ptr %v0, align 8
  %fc_v1 = load i64, ptr %v1, align 8
  %fc_term = call i64 @eval_src(ptr %proc, ptr %mod, i64 %fc_t0, i64 %fc_v0)
  %fc_d = call double @term_to_double(i64 %fc_term)
  %fc_fp = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fc_v1
  store double %fc_d, ptr %fc_fp, align 8
  br label %dispatch

op_fadd:
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %fa_i0 = load i64, ptr %v0, align 8
  %fa_i1 = load i64, ptr %v1, align 8
  %fa_i2 = load i64, ptr %v2, align 8
  %fa_p0 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fa_i0
  %fa_p1 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fa_i1
  %fa_p2 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fa_i2
  %fa_a = load double, ptr %fa_p0, align 8
  %fa_b = load double, ptr %fa_p1, align 8
  %fa_r = fadd double %fa_a, %fa_b
  store double %fa_r, ptr %fa_p2, align 8
  br label %dispatch

op_fsub:
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %fs_i0 = load i64, ptr %v0, align 8
  %fs_i1 = load i64, ptr %v1, align 8
  %fs_i2 = load i64, ptr %v2, align 8
  %fs_p0 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fs_i0
  %fs_p1 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fs_i1
  %fs_p2 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fs_i2
  %fs_a = load double, ptr %fs_p0, align 8
  %fs_b = load double, ptr %fs_p1, align 8
  %fs_r = fsub double %fs_a, %fs_b
  store double %fs_r, ptr %fs_p2, align 8
  br label %dispatch

op_fmul:
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %fu_i0 = load i64, ptr %v0, align 8
  %fu_i1 = load i64, ptr %v1, align 8
  %fu_i2 = load i64, ptr %v2, align 8
  %fu_p0 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fu_i0
  %fu_p1 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fu_i1
  %fu_p2 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fu_i2
  %fu_a = load double, ptr %fu_p0, align 8
  %fu_b = load double, ptr %fu_p1, align 8
  %fu_r = fmul double %fu_a, %fu_b
  store double %fu_r, ptr %fu_p2, align 8
  br label %dispatch

op_fdiv:
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2)
  %fd_i0 = load i64, ptr %v0, align 8
  %fd_i1 = load i64, ptr %v1, align 8
  %fd_i2 = load i64, ptr %v2, align 8
  %fd_p0 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fd_i0
  %fd_p1 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fd_i1
  %fd_p2 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fd_i2
  %fd_a = load double, ptr %fd_p0, align 8
  %fd_b = load double, ptr %fd_p1, align 8
  %fd_r = fdiv double %fd_a, %fd_b
  store double %fd_r, ptr %fd_p2, align 8
  br label %dispatch

op_fnegate:
  call void @beam_skip_operand(ptr %ip_slot)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %fn_i0 = load i64, ptr %v0, align 8
  %fn_i1 = load i64, ptr %v1, align 8
  %fn_p0 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fn_i0
  %fn_p1 = getelementptr %struct.Process, ptr %proc, i32 0, i32 31, i64 %fn_i1
  %fn_a = load double, ptr %fn_p0, align 8
  %fn_r = fneg double %fn_a
  store double %fn_r, ptr %fn_p1, align 8
  br label %dispatch

; --- Exceptions (try, try_end, try_case, catch, catch_end, raise, badmatch, if_end, case_end) ---
op_try:
  br label %do_try_catch

op_catch:
  br label %do_try_catch

do_try_catch:
  %dtc_is_catch = phi i1 [ false, %op_try ], [ true, %op_catch ]
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Reg (Y)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Label
  %try_rt = load i64, ptr %t0, align 8
  %try_rv = load i64, ptr %v0, align 8
  %try_lbl = load i64, ptr %v1, align 8
  %try_sh = shl i64 %try_lbl, 6
  %try_tag = or i64 %try_sh, 27 ; TAG_IMMED2_CATCH = 0x1B
  call void @store_dst(ptr %proc, i64 %try_rt, i64 %try_rv, i64 %try_tag)
  %try_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 18
  %try_c = load i64, ptr %try_cp, align 8
  %try_c1 = add i64 %try_c, 1
  store i64 %try_c1, ptr %try_cp, align 8
  ; Push onto persistent per-PID catch stack (bit 63 = 1 for legacy catch, 0 for try)
  %csp0 = load i64, ptr %c_sp, align 8
  %csp_ok = icmp slt i64 %csp0, 16
  br i1 %csp_ok, label %try_push, label %dispatch
try_push:
  %try_cur_st = load ptr, ptr %proc_st_p, align 8
  %try_cur_he = load ptr, ptr %proc_he_p, align 8
  %try_sti    = ptrtoint ptr %try_cur_st to i64
  %try_hei    = ptrtoint ptr %try_cur_he to i64
  %try_depth  = sub i64 %try_hei, %try_sti
  %try_cidx = add i64 %c_base, %csp0
  %cs_sp = getelementptr [16384 x i64], ptr @g_catch_stops, i64 0, i64 %try_cidx
  %cs_mp = getelementptr [16384 x ptr], ptr @g_catch_mods, i64 0, i64 %try_cidx
  %cs_lp = getelementptr [16384 x i64], ptr @g_catch_lbls, i64 0, i64 %try_cidx
  store i64 %try_depth, ptr %cs_sp, align 8
  store ptr %mod, ptr %cs_mp, align 8
  %try_lbl_catch = or i64 %try_lbl, -9223372036854775808
  %try_lbl_enc = select i1 %dtc_is_catch, i64 %try_lbl_catch, i64 %try_lbl
  store i64 %try_lbl_enc, ptr %cs_lp, align 8
  %csp1 = add i64 %csp0, 1
  store i64 %csp1, ptr %c_sp, align 8
  br label %dispatch

op_try_end:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %te_rt = load i64, ptr %t0, align 8
  %te_rv = load i64, ptr %v0, align 8
  call void @store_dst(ptr %proc, i64 %te_rt, i64 %te_rv, i64 59)
  %te_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 18
  %te_c = load i64, ptr %te_cp, align 8
  %te_c1 = sub i64 %te_c, 1
  store i64 %te_c1, ptr %te_cp, align 8
  %te_csp = load i64, ptr %c_sp, align 8
  %te_csp_gt = icmp sgt i64 %te_csp, 0
  %te_csp_n = sub i64 %te_csp, 1
  %te_csp_f = select i1 %te_csp_gt, i64 %te_csp_n, i64 0
  store i64 %te_csp_f, ptr %c_sp, align 8
  br label %dispatch

op_try_case:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %tc_rt = load i64, ptr %t0, align 8
  %tc_rv = load i64, ptr %v0, align 8
  call void @store_dst(ptr %proc, i64 %tc_rt, i64 %tc_rv, i64 59)
  %tc_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 18
  %tc_c = load i64, ptr %tc_cp, align 8
  %tc_c1 = sub i64 %tc_c, 1
  store i64 %tc_c1, ptr %tc_cp, align 8
  br label %dispatch

op_catch_end:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %cae_rt = load i64, ptr %t0, align 8
  %cae_rv = load i64, ptr %v0, align 8
  call void @store_dst(ptr %proc, i64 %cae_rt, i64 %cae_rv, i64 59)
  %cae_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 18
  %cae_c = load i64, ptr %cae_cp, align 8
  %cae_c1 = sub i64 %cae_c, 1
  store i64 %cae_c1, ptr %cae_cp, align 8
  ; Only pop c_sp on normal fallthrough; exception path already popped c_sp in unwind_cstack
  %cae_from_exc = load i64, ptr %from_catch_exc, align 8
  store i64 0, ptr %from_catch_exc, align 8
  %cae_was_exc = icmp ne i64 %cae_from_exc, 0
  br i1 %cae_was_exc, label %dispatch, label %cae_pop_norm
cae_pop_norm:
  %cae_csp = load i64, ptr %c_sp, align 8
  %cae_csp_gt = icmp sgt i64 %cae_csp, 0
  %cae_csp_n = sub i64 %cae_csp, 1
  %cae_csp_f = select i1 %cae_csp_gt, i64 %cae_csp_n, i64 0
  store i64 %cae_csp_f, ptr %c_sp, align 8
  br label %dispatch

op_try_case_end:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %tce_t = load i64, ptr %t0, align 8
  %tce_v = load i64, ptr %v0, align 8
  %tce_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %tce_t, i64 %tce_v)
  %tce_at  = call i64 @atom_intern(ptr @.a_try_clause, i64 10)
  %tce_tup = call i64 @make_tuple2(ptr %proc, i64 %tce_at, i64 %tce_val)
  %tce_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %tce_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %tce_cp, align 8
  store i64 %tce_tup, ptr %tce_rp, align 8
  br label %handle_exception

op_raise:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1)
  %ra_t1 = load i64, ptr %t1, align 8
  %ra_v1 = load i64, ptr %v1, align 8
  %ra_reason = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ra_t1, i64 %ra_v1)
  %ra_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %ra_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %ra_cp, align 8
  store i64 %ra_reason, ptr %ra_rp, align 8
  br label %handle_exception

op_raw_raise:
  %rr_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %rr_x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %rr_cls = load i64, ptr %rr_x0p, align 8
  %rr_rsn = load i64, ptr %rr_x1p, align 8
  %rr_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rr_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 %rr_cls, ptr %rr_cp, align 8
  store i64 %rr_rsn, ptr %rr_rp, align 8
  br label %handle_exception

op_line:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %ln_v = load i64, ptr %v0, align 8
  store i64 %ln_v, ptr %cur_line_idx, align 8
  br label %dispatch

op_executable_line:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  call void @beam_skip_operand(ptr %ip_slot)
  %eln_v = load i64, ptr %v0, align 8
  store i64 %eln_v, ptr %cur_line_idx, align 8
  br label %dispatch

op_build_stacktrace:
  ; Build real [{Mod, Fun, Arity, [{file, FileStr}, {line, LineNum}]}] in x[0]
  %bs_lidx = load i64, ptr %cur_line_idx, align 8
  %bs_fnp = alloca ptr, align 8
  %bs_flp = alloca i64, align 8
  %bs_lnum = call i64 @beam_lookup_line(ptr %mod, i64 %bs_lidx, ptr %bs_fnp, ptr %bs_flp)
  %bs_fn = load ptr, ptr %bs_fnp, align 8
  %bs_fl = load i64, ptr %bs_flp, align 8
  ; Build FileStr charlist from bs_fn[0..bs_fl)
  br label %bs_floop
bs_floop:
  %bs_fi = phi i64 [ %bs_fl, %op_build_stacktrace ], [ %bs_fi1, %bs_fbody ]
  %bs_facc = phi i64 [ 59, %op_build_stacktrace ], [ %bs_facc1, %bs_fbody ]
  %bs_fc = icmp sgt i64 %bs_fi, 0
  br i1 %bs_fc, label %bs_fbody, label %bs_fdone
bs_fbody:
  %bs_fi1 = sub i64 %bs_fi, 1
  %bs_fcp = getelementptr i8, ptr %bs_fn, i64 %bs_fi1
  %bs_fb = load i8, ptr %bs_fcp, align 1
  %bs_fz = zext i8 %bs_fb to i64
  %bs_fsh = shl i64 %bs_fz, 4
  %bs_ft = or i64 %bs_fsh, 15
  %bs_facc1 = call i64 @term_make_cons(ptr %proc, i64 %bs_ft, i64 %bs_facc)
  br label %bs_floop
bs_fdone:
  %bs_file_a = call i64 @atom_intern(ptr @.st_file_a, i64 4)
  %bs_line_a = call i64 @atom_intern(ptr @.st_line_a, i64 4)
  %bs_unk_a  = call i64 @atom_intern(ptr @.st_unk_f, i64 7)
  %bs_mod_p  = getelementptr %struct.Module, ptr %mod, i32 0, i32 0
  %bs_mod_a  = load i64, ptr %bs_mod_p, align 8
  %bs_ln_sh  = shl i64 %bs_lnum, 4
  %bs_ln_t   = or i64 %bs_ln_sh, 15
  %bs_t_line = call i64 @make_tuple2(ptr %proc, i64 %bs_line_a, i64 %bs_ln_t)
  %bs_t_file = call i64 @make_tuple2(ptr %proc, i64 %bs_file_a, i64 %bs_facc)
  %bs_loc1   = call i64 @term_make_cons(ptr %proc, i64 %bs_t_line, i64 59)
  %bs_loc2   = call i64 @term_make_cons(ptr %proc, i64 %bs_t_file, i64 %bs_loc1)
  ; 4-tuple {Mod, unknown, 0, [{file, File}, {line, Line}]}
  %bs_fr = call ptr @heap_alloc(ptr %proc, i64 5)
  store i64 256, ptr %bs_fr, align 8 ; 4-tuple
  %bs_f1 = getelementptr i64, ptr %bs_fr, i64 1
  %bs_f2 = getelementptr i64, ptr %bs_fr, i64 2
  %bs_f3 = getelementptr i64, ptr %bs_fr, i64 3
  %bs_f4 = getelementptr i64, ptr %bs_fr, i64 4
  store i64 %bs_mod_a, ptr %bs_f1, align 8
  store i64 %bs_unk_a, ptr %bs_f2, align 8
  store i64 15, ptr %bs_f3, align 8 ; arity 0
  store i64 %bs_loc2, ptr %bs_f4, align 8
  %bs_fri = ptrtoint ptr %bs_fr to i64
  %bs_frt = or i64 %bs_fri, 2
  %bs_stk = call i64 @term_make_cons(ptr %proc, i64 %bs_frt, i64 59)
  %bs_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  store i64 %bs_stk, ptr %bs_x0p, align 8
  br label %dispatch

op_badmatch:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %bm_t = load i64, ptr %t0, align 8
  %bm_v = load i64, ptr %v0, align 8
  %bm_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bm_t, i64 %bm_v)
  %bm_tup = call i64 @make_tuple2(ptr %proc, i64 459, i64 %bm_val)
  %bm_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %bm_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %bm_cp, align 8 ; error
  store i64 %bm_tup, ptr %bm_rp, align 8 ; {badmatch, Val}
  br label %handle_exception

op_if_end:
  %ie_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %ie_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %ie_cp, align 8
  store i64 651, ptr %ie_rp, align 8 ; if_clause
  br label %handle_exception

op_case_end:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %ce2_t = load i64, ptr %t0, align 8
  %ce2_v = load i64, ptr %v0, align 8
  %ce2_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ce2_t, i64 %ce2_v)
  %ce2_tup = call i64 @make_tuple2(ptr %proc, i64 587, i64 %ce2_val)
  %ce2_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %ce2_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %ce2_cp, align 8
  store i64 %ce2_tup, ptr %ce2_rp, align 8 ; {case_clause, Val}
  br label %handle_exception

op_badrecord:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0)
  %br_t = load i64, ptr %t0, align 8
  %br_v = load i64, ptr %v0, align 8
  %br_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %br_t, i64 %br_v)
  %br_at  = call i64 @atom_intern(ptr @.a_badrecord, i64 9)
  %br_tup = call i64 @make_tuple2(ptr %proc, i64 %br_at, i64 %br_val)
  %br_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %br_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %br_cp, align 8
  store i64 %br_tup, ptr %br_rp, align 8
  br label %handle_exception

; Unwind using frame-accurate catch stack first, falling back to stack scan
handle_exception:
  %he_is_ss = icmp ne i64 %single_step, 0
  br i1 %he_is_ss, label %he_ss_ret, label %he_normal

he_ss_ret:
  ret i64 2

he_normal:
  %he_csp = load i64, ptr %c_sp, align 8
  %he_has_cs = icmp sgt i64 %he_csp, 0
  br i1 %he_has_cs, label %unwind_cstack, label %unwind_check_proc

unwind_cstack:
  %he_idx = sub i64 %he_csp, 1
  store i64 %he_idx, ptr %c_sp, align 8
  %he_cidx = add i64 %c_base, %he_idx
  %he_stp = getelementptr [16384 x i64], ptr @g_catch_stops, i64 0, i64 %he_cidx
  %he_mdp = getelementptr [16384 x ptr], ptr @g_catch_mods, i64 0, i64 %he_cidx
  %he_lbp = getelementptr [16384 x i64], ptr @g_catch_lbls, i64 0, i64 %he_cidx
  %he_depth = load i64, ptr %he_stp, align 8
  %he_cur_he = load ptr, ptr %proc_he_p, align 8
  %he_hei    = ptrtoint ptr %he_cur_he to i64
  %he_sti    = sub i64 %he_hei, %he_depth
  %he_st     = inttoptr i64 %he_sti to ptr
  %he_md  = load ptr, ptr %he_mdp, align 8
  %he_raw_lbl = load i64, ptr %he_lbp, align 8
  %he_is_catch = icmp slt i64 %he_raw_lbl, 0
  %he_lbl = and i64 %he_raw_lbl, 9223372036854775807
  store ptr %he_st, ptr %proc_st_p, align 8
  store ptr %he_md, ptr %mod_slot, align 8
  store ptr %he_md, ptr %proc_mod_p, align 8
  %he_clsp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %he_rsnp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  %he_cls = load i64, ptr %he_clsp, align 8
  %he_rsn = load i64, ptr %he_rsnp, align 8
  store i64 0, ptr %he_clsp, align 8
  %he_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %he_x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %he_x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  br i1 %he_is_catch, label %unwind_legacy_catch, label %unwind_try
unwind_try:
  store i64 %he_cls, ptr %he_x0p, align 8
  store i64 %he_rsn, ptr %he_x1p, align 8
  store i64 59, ptr %he_x2p, align 8
  br label %unwind_jump
unwind_legacy_catch:
  store i64 1, ptr %from_catch_exc, align 8
  %ulc_is_thr = icmp eq i64 %he_cls, 1035 ; throw
  br i1 %ulc_is_thr, label %ulc_throw, label %ulc_chk_exit
ulc_throw:
  store i64 %he_rsn, ptr %he_x0p, align 8
  br label %unwind_jump
ulc_chk_exit:
  %ulc_is_ext = icmp eq i64 %he_cls, 971 ; exit
  br i1 %ulc_is_ext, label %ulc_exit, label %ulc_error
ulc_exit:
  %ulc_et = call i64 @make_tuple2(ptr %proc, i64 1547, i64 %he_rsn) ; {'EXIT', Reason}
  store i64 %ulc_et, ptr %he_x0p, align 8
  br label %unwind_jump
ulc_error:
  %ulc_in = call i64 @make_tuple2(ptr %proc, i64 %he_rsn, i64 59) ; {Reason, []}
  %ulc_er = call i64 @make_tuple2(ptr %proc, i64 1547, i64 %ulc_in) ; {'EXIT', {Reason, []}}
  store i64 %ulc_er, ptr %he_x0p, align 8
  br label %unwind_jump
unwind_jump:
  %he_tgt = call ptr @get_label_ptr(ptr %he_md, i64 %he_lbl)
  store ptr %he_tgt, ptr %ip_slot, align 8
  br label %dispatch

unwind_check_proc:
  %ex_catches_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 18
  %ex_catches = load i64, ptr %ex_catches_p, align 8
  %ex_has_c = icmp sgt i64 %ex_catches, 0
  br i1 %ex_has_c, label %unwind_start, label %unhandled_exc

unwind_start:
  %uw_stop = load ptr, ptr %proc_st_p, align 8
  %uw_hend = load ptr, ptr %proc_he_p, align 8
  %uw_end_i = ptrtoint ptr %uw_hend to i64
  br label %unwind_loop

unwind_loop:
  %uw_p = phi ptr [ %uw_stop, %unwind_start ], [ %uw_next, %unwind_cont ]
  %uw_pi = ptrtoint ptr %uw_p to i64
  %uw_more = icmp ult i64 %uw_pi, %uw_end_i
  br i1 %uw_more, label %unwind_chk, label %unhandled_exc
unwind_chk:
  %uw_w = load i64, ptr %uw_p, align 8
  %uw_tag = and i64 %uw_w, 63
  %uw_is_catch = icmp eq i64 %uw_tag, 27
  br i1 %uw_is_catch, label %unwind_found, label %unwind_cont
unwind_cont:
  %uw_next = getelementptr i64, ptr %uw_p, i64 1
  br label %unwind_loop

unwind_found:
  %uw_lbl = lshr i64 %uw_w, 6
  %ex_clsp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %ex_rsnp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  %ex_cls = load i64, ptr %ex_clsp, align 8
  %ex_rsn = load i64, ptr %ex_rsnp, align 8
  store i64 0, ptr %ex_clsp, align 8
  %ex_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %ex_x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %ex_x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  store i64 %ex_cls, ptr %ex_x0p, align 8
  store i64 %ex_rsn, ptr %ex_x1p, align 8
  store i64 59, ptr %ex_x2p, align 8
  %uw_tgt = call ptr @get_label_ptr(ptr %mod, i64 %uw_lbl)
  store ptr %uw_tgt, ptr %ip_slot, align 8
  br label %dispatch

unhandled_exc:
  %ue_rsnp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  %ue_rsn = load i64, ptr %ue_rsnp, align 8
  %ue_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  store i64 %ue_rsn, ptr %ue_x0p, align 8
  br label %exit_proc

op_unknown:
  br label %exit_proc

; --- OTP 28 Binary Pattern Matching (bs_start_match3/4, bs_get/set_position, bs_match, bs_get_tail) ---
op_bs_start_match3:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Fail ({f,L})
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Src (Bin)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Live
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Dst
  br label %bs4_common

op_bs_start_match4:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Fail ({f,L} or {atom,no_fail/resume})
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Live
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Src
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Dst
  br label %bs4_common

bs4_common:
  %bs4_st = load i64, ptr %t2, align 8
  %bs4_sv = load i64, ptr %v2, align 8
  %bs4_dt = load i64, ptr %t3, align 8
  %bs4_dv = load i64, ptr %v3, align 8
  %bs4_src = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bs4_st, i64 %bs4_sv)
  %bs4_pt = and i64 %bs4_src, 3
  %bs4_isb = icmp eq i64 %bs4_pt, 2
  br i1 %bs4_isb, label %bs4_chk_hdr, label %bs4_fail
bs4_chk_hdr:
  %bs4_a = and i64 %bs4_src, -4
  %bs4_p = inttoptr i64 %bs4_a to ptr
  %bs4_hdr = load i64, ptr %bs4_p, align 8
  %bs4_sub = and i64 %bs4_hdr, 63
  %bs4_is_hb1 = icmp eq i64 %bs4_sub, 32
  %bs4_is_hb2 = icmp eq i64 %bs4_sub, 40
  %bs4_is_hb = or i1 %bs4_is_hb1, %bs4_is_hb2
  br i1 %bs4_is_hb, label %bs4_make_ctx, label %bs4_chk_sub
bs4_chk_sub:
  %bs4_is_sb = icmp eq i64 %bs4_sub, 36
  br i1 %bs4_is_sb, label %bs4_reuse_ctx, label %bs4_fail
bs4_reuse_ctx:
  call void @store_dst(ptr %proc, i64 %bs4_dt, i64 %bs4_dv, i64 %bs4_src)
  br label %dispatch
bs4_make_ctx:
  %bs4_bsp = getelementptr i64, ptr %bs4_p, i64 1
  %bs4_bits = load i64, ptr %bs4_bsp, align 8
  ; Allocate TAG_HEADER_SUB_BITS (arity=3, subtag=36 -> (3<<6)|36 = 228)
  %bs4_ctx = call ptr @heap_alloc(ptr %proc, i64 4)
  store i64 228, ptr %bs4_ctx, align 8
  %bs4_c1 = getelementptr i64, ptr %bs4_ctx, i64 1
  %bs4_c2 = getelementptr i64, ptr %bs4_ctx, i64 2
  %bs4_c3 = getelementptr i64, ptr %bs4_ctx, i64 3
  store i64 %bs4_bits, ptr %bs4_c1, align 8
  store i64 0, ptr %bs4_c2, align 8
  store i64 %bs4_src, ptr %bs4_c3, align 8
  %bs4_ci = ptrtoint ptr %bs4_ctx to i64
  %bs4_ct = or i64 %bs4_ci, 2
  call void @store_dst(ptr %proc, i64 %bs4_dt, i64 %bs4_dv, i64 %bs4_ct)
  br label %dispatch
bs4_fail:
  %bs4_ft = load i64, ptr %t0, align 8
  %bs4_fv = load i64, ptr %v0, align 8
  %bs4_is_lbl = icmp eq i64 %bs4_ft, 5
  %bs4_nz = icmp ne i64 %bs4_fv, 0
  %bs4_jmp = and i1 %bs4_is_lbl, %bs4_nz
  br i1 %bs4_jmp, label %fail_lbl_v0, label %dispatch

op_bs_get_position:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Ctx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Dst
  call void @beam_skip_operand(ptr %ip_slot) ; Live
  %bgp_ct = load i64, ptr %t0, align 8
  %bgp_cv = load i64, ptr %v0, align 8
  %bgp_dt = load i64, ptr %t1, align 8
  %bgp_dv = load i64, ptr %v1, align 8
  %bgp_ctx = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bgp_ct, i64 %bgp_cv)
  %bgp_ca = and i64 %bgp_ctx, -4
  %bgp_cp = inttoptr i64 %bgp_ca to ptr
  %bgp_ofp = getelementptr i64, ptr %bgp_cp, i64 2
  %bgp_off = load i64, ptr %bgp_ofp, align 8
  %bgp_sh = shl i64 %bgp_off, 4
  %bgp_term = or i64 %bgp_sh, 15
  call void @store_dst(ptr %proc, i64 %bgp_dt, i64 %bgp_dv, i64 %bgp_term)
  br label %dispatch

op_bs_set_position:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Ctx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Pos
  %bsp_ct = load i64, ptr %t0, align 8
  %bsp_cv = load i64, ptr %v0, align 8
  %bsp_pt = load i64, ptr %t1, align 8
  %bsp_pv = load i64, ptr %v1, align 8
  %bsp_ctx = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bsp_ct, i64 %bsp_cv)
  %bsp_pos_t = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bsp_pt, i64 %bsp_pv)
  %bsp_pos = ashr i64 %bsp_pos_t, 4
  %bsp_ca = and i64 %bsp_ctx, -4
  %bsp_cp = inttoptr i64 %bsp_ca to ptr
  %bsp_ofp = getelementptr i64, ptr %bsp_cp, i64 2
  store i64 %bsp_pos, ptr %bsp_ofp, align 8
  br label %dispatch

op_bs_get_tail:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Ctx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Dst
  call void @beam_skip_operand(ptr %ip_slot) ; Live
  %bgt_ct = load i64, ptr %t0, align 8
  %bgt_cv = load i64, ptr %v0, align 8
  %bgt_dt = load i64, ptr %t1, align 8
  %bgt_dv = load i64, ptr %v1, align 8
  %bgt_ctx = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bgt_ct, i64 %bgt_cv)
  %bgt_ca = and i64 %bgt_ctx, -4
  %bgt_cp = inttoptr i64 %bgt_ca to ptr
  %bgt_szp = getelementptr i64, ptr %bgt_cp, i64 1
  %bgt_ofp = getelementptr i64, ptr %bgt_cp, i64 2
  %bgt_orp = getelementptr i64, ptr %bgt_cp, i64 3
  %bgt_sz = load i64, ptr %bgt_szp, align 8
  %bgt_of = load i64, ptr %bgt_ofp, align 8
  %bgt_or = load i64, ptr %bgt_orp, align 8
  %bgt_da = call ptr @term_bin_data(i64 %bgt_or)
  %bgt_rb = sub i64 %bgt_sz, %bgt_of
  %bgt_bo = lshr i64 %bgt_of, 3
  %bgt_bl = lshr i64 %bgt_rb, 3
  %bgt_sp = getelementptr i8, ptr %bgt_da, i64 %bgt_bo
  %bgt_res = call i64 @term_make_bin(ptr %proc, ptr %bgt_sp, i64 %bgt_bl)
  call void @store_dst(ptr %proc, i64 %bgt_dt, i64 %bgt_dv, i64 %bgt_res)
  br label %dispatch

op_bs_match:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Ctx
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; {list, N}
  %bm_ct = load i64, ptr %t1, align 8
  %bm_cv = load i64, ptr %v1, align 8
  %bm_n  = load i64, ptr %v2, align 8
  %bm_ctx = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bm_ct, i64 %bm_cv)
  %bm_ca = and i64 %bm_ctx, -4
  %bsm_cp = inttoptr i64 %bm_ca to ptr
  %bm_szp = getelementptr i64, ptr %bsm_cp, i64 1
  %bm_ofp = getelementptr i64, ptr %bsm_cp, i64 2
  %bm_orp = getelementptr i64, ptr %bsm_cp, i64 3
  %bm_bitsz = load i64, ptr %bm_szp, align 8
  %bm_orig = load i64, ptr %bm_orp, align 8
  %bm_data = call ptr @term_bin_data(i64 %bm_orig)
  br label %bm_loop

bm_loop:
  %bmi = phi i64 [ 0, %op_bs_match ], [ %bmi_next, %bm_cont ]
  %bm_ok = phi i1 [ true, %op_bs_match ], [ %bm_ok_next, %bm_cont ]
  %bm_more = icmp slt i64 %bmi, %bm_n
  br i1 %bm_more, label %bm_cmd, label %bm_done

bm_cmd:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; CmdAtom
  %bmc_t = load i64, ptr %t3, align 8
  %bmc_v = load i64, ptr %v3, align 8
  %bmc_atom = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bmc_t, i64 %bmc_v)
  %bmc_name = call ptr @atom_name(i64 %bmc_atom, ptr %bm_nlen_slot)
  %bmc_nlen = load i64, ptr %bm_nlen_slot, align 8

  %is_eal = call i1 @bs_streq(ptr %bmc_name, i64 %bmc_nlen, ptr @.bs_ens_al, i64 15)
  br i1 %is_eal, label %bm_c_eal, label %bm_chk_eex

bm_c_eal:
  ; ensure_at_least Size Unit (3 ops)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Size
  call void @beam_decode_operand(ptr %ip_slot, ptr %t5, ptr %v5) ; Unit
  %eal_sz = load i64, ptr %v4, align 8
  %eal_off = load i64, ptr %bm_ofp, align 8
  %eal_rem = sub i64 %bm_bitsz, %eal_off
  %eal_ge = icmp sge i64 %eal_rem, %eal_sz
  %eal_ok = and i1 %bm_ok, %eal_ge
  %eal_ni = add i64 %bmi, 3
  br label %bm_cont

bm_chk_eex:
  %is_eex = call i1 @bs_streq(ptr %bmc_name, i64 %bmc_nlen, ptr @.bs_ens_ex, i64 14)
  br i1 %is_eex, label %bm_c_eex, label %bm_chk_int

bm_c_eex:
  ; ensure_exactly Stride (2 ops)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Stride
  %eex_st = load i64, ptr %v4, align 8
  %eex_off = load i64, ptr %bm_ofp, align 8
  %eex_rem = sub i64 %bm_bitsz, %eex_off
  %eex_eq = icmp eq i64 %eex_rem, %eex_st
  %eex_ok = and i1 %bm_ok, %eex_eq
  %eex_ni = add i64 %bmi, 2
  br label %bm_cont

bm_chk_int:
  %is_bi = call i1 @bs_streq(ptr %bmc_name, i64 %bmc_nlen, ptr @.bs_int, i64 7)
  br i1 %is_bi, label %bm_c_int, label %bm_chk_bin

bm_c_int:
  ; integer Live Flags Size Unit Dst (6 ops)
  call void @beam_skip_operand(ptr %ip_slot) ; Live
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Flags
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Size
  call void @beam_decode_operand(ptr %ip_slot, ptr %t5, ptr %v5) ; Unit
  call void @beam_decode_operand(ptr %ip_slot, ptr %t6, ptr %v6) ; Dst
  %bi_ni = add i64 %bmi, 6
  br i1 %bm_ok, label %bm_c_int_do, label %bm_cont
bm_c_int_do:
  %bi_szt = load i64, ptr %t4, align 8
  %bi_szv = load i64, ptr %v4, align 8
  %bi_sz_term = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bi_szt, i64 %bi_szv)
  %bi_sz_tag = and i64 %bi_sz_term, 15
  %bi_sz_is_sm = icmp eq i64 %bi_sz_tag, 15
  br i1 %bi_sz_is_sm, label %bm_c_int_bounds, label %bm_cont
bm_c_int_bounds:
  %bi_sz = ashr i64 %bi_sz_term, 4
  %bi_unit = load i64, ptr %v5, align 8
  %bi_off = load i64, ptr %bm_ofp, align 8
  %bi_rem = sub i64 %bm_bitsz, %bi_off
  ; Guard against negative or huge Size overflowing mul i64 %bi_sz, %bi_unit
  %bi_sz_ge0 = icmp sge i64 %bi_sz, 0
  %bi_sz_le_rem = icmp sle i64 %bi_sz, %bi_rem
  %bi_u_ge1 = icmp sge i64 %bi_unit, 1
  %bi_ok0 = and i1 %bi_sz_ge0, %bi_sz_le_rem
  %bi_ok1 = and i1 %bi_ok0, %bi_u_ge1
  br i1 %bi_ok1, label %bm_c_int_mul, label %bm_cont
bm_c_int_mul:
  %bi_bits = mul i64 %bi_sz, %bi_unit
  %bi_fits = icmp ule i64 %bi_bits, %bi_rem
  br i1 %bi_fits, label %bm_c_int_read, label %bm_cont
bm_c_int_read:
  %bi_end = add i64 %bi_off, %bi_bits
  %bi_ft = load i64, ptr %t3, align 8
  %bi_fv = load i64, ptr %v3, align 8
  %bi_flags = call i64 @bs_parse_flags(ptr %proc, ptr %mod, i64 %bi_ft, i64 %bi_fv)
  %bi_lflg = and i64 %bi_flags, 2
  %bi_is_le = icmp ne i64 %bi_lflg, 0
  br i1 %bi_is_le, label %bm_c_int_read_le, label %bm_c_int_read_be
bm_c_int_read_le:
  %bi_raw_le = call i64 @bs_read_bits_le(ptr %bm_data, i64 %bi_off, i64 %bi_bits)
  br label %bm_c_int_read_done
bm_c_int_read_be:
  %bi_raw_be = call i64 @bs_read_bits_be(ptr %bm_data, i64 %bi_off, i64 %bi_bits)
  br label %bm_c_int_read_done
bm_c_int_read_done:
  %bi_raw = phi i64 [ %bi_raw_le, %bm_c_int_read_le ], [ %bi_raw_be, %bm_c_int_read_be ]
  store i64 %bi_end, ptr %bm_ofp, align 8
  ; Check signed flag (BSF_SIGNED = 4)
  %bi_sflg = and i64 %bi_flags, 4
  %bi_is_signed = icmp ne i64 %bi_sflg, 0
  %bi_gt0 = icmp sgt i64 %bi_bits, 0
  %bi_lt64 = icmp slt i64 %bi_bits, 64
  %bi_se_ok1 = and i1 %bi_is_signed, %bi_gt0
  %bi_do_se = and i1 %bi_se_ok1, %bi_lt64
  br i1 %bi_do_se, label %bm_c_int_sext, label %bm_c_int_store
bm_c_int_sext:
  %bi_se_sh = sub i64 64, %bi_bits
  %bi_se_l  = shl i64 %bi_raw, %bi_se_sh
  %bi_se_v  = ashr i64 %bi_se_l, %bi_se_sh
  br label %bm_c_int_store
bm_c_int_store:
  %bi_val = phi i64 [ %bi_raw, %bm_c_int_read_done ], [ %bi_se_v, %bm_c_int_sext ]
  %bi_sh = shl i64 %bi_val, 4
  %bi_term = or i64 %bi_sh, 15
  %bi_dt = load i64, ptr %t6, align 8
  %bi_dv = load i64, ptr %v6, align 8
  call void @store_dst(ptr %proc, i64 %bi_dt, i64 %bi_dv, i64 %bi_term)
  br label %bm_cont

bm_chk_bin:
  %is_bb = call i1 @bs_streq(ptr %bmc_name, i64 %bmc_nlen, ptr @.bs_bin, i64 6)
  br i1 %is_bb, label %bm_c_bin, label %bm_chk_eq

bm_c_bin:
  ; binary Live Flags Size Unit Dst (6 ops)
  call void @beam_skip_operand(ptr %ip_slot) ; Live
  call void @beam_skip_operand(ptr %ip_slot) ; Flags
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Size
  call void @beam_decode_operand(ptr %ip_slot, ptr %t5, ptr %v5) ; Unit
  call void @beam_decode_operand(ptr %ip_slot, ptr %t6, ptr %v6) ; Dst
  %bb_ni = add i64 %bmi, 6
  br i1 %bm_ok, label %bm_c_bin_do, label %bm_cont
bm_c_bin_do:
  %bb_szt = load i64, ptr %t4, align 8
  %bb_szv = load i64, ptr %v4, align 8
  %bb_sz_term = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bb_szt, i64 %bb_szv)
  %bb_sz = ashr i64 %bb_sz_term, 4
  %bb_unit = load i64, ptr %v5, align 8
  %bb_bits = mul i64 %bb_sz, %bb_unit
  %bb_off = load i64, ptr %bm_ofp, align 8
  %bb_end = add i64 %bb_off, %bb_bits
  %bb_fits = icmp sle i64 %bb_end, %bm_bitsz
  br i1 %bb_fits, label %bm_c_bin_read, label %bm_cont
bm_c_bin_read:
  %bb_term = call i64 @bs_slice_bits(ptr %proc, ptr %bm_data, i64 %bb_off, i64 %bb_bits)
  store i64 %bb_end, ptr %bm_ofp, align 8
  %bb_dt = load i64, ptr %t6, align 8
  %bb_dv = load i64, ptr %v6, align 8
  call void @store_dst(ptr %proc, i64 %bb_dt, i64 %bb_dv, i64 %bb_term)
  br label %bm_cont

bm_chk_eq:
  %is_beq = call i1 @bs_streq(ptr %bmc_name, i64 %bmc_nlen, ptr @.bs_eq, i64 3)
  br i1 %is_beq, label %bm_c_eq, label %bm_chk_skip

bm_c_eq:
  ; '=:=' nil Bits Value (4 ops)
  call void @beam_skip_operand(ptr %ip_slot) ; nil
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Bits
  call void @beam_decode_operand(ptr %ip_slot, ptr %t5, ptr %v5) ; Value
  %beq_ni = add i64 %bmi, 4
  br i1 %bm_ok, label %bm_c_eq_do, label %bm_cont
bm_c_eq_do:
  %beq_bits = load i64, ptr %v4, align 8
  %beq_exp  = load i64, ptr %v5, align 8
  %beq_off  = load i64, ptr %bm_ofp, align 8
  %beq_end  = add i64 %beq_off, %beq_bits
  %beq_val  = call i64 @bs_read_bits_be(ptr %bm_data, i64 %beq_off, i64 %beq_bits)
  store i64 %beq_end, ptr %bm_ofp, align 8
  %beq_match = icmp eq i64 %beq_val, %beq_exp
  br label %bm_cont

bm_chk_skip:
  %is_bsk = call i1 @bs_streq(ptr %bmc_name, i64 %bmc_nlen, ptr @.bs_skip, i64 4)
  br i1 %is_bsk, label %bm_c_skip, label %bm_chk_gtail

bm_c_skip:
  ; skip Stride (2 ops)
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4)
  %bsk_st = load i64, ptr %v4, align 8
  %bsk_off = load i64, ptr %bm_ofp, align 8
  %bsk_end = add i64 %bsk_off, %bsk_st
  store i64 %bsk_end, ptr %bm_ofp, align 8
  %bsk_ni = add i64 %bmi, 2
  br label %bm_cont

bm_chk_gtail:
  %is_bgt = call i1 @bs_streq(ptr %bmc_name, i64 %bmc_nlen, ptr @.bs_gtail, i64 8)
  br i1 %is_bgt, label %bm_c_gtail, label %bm_c_other

bm_c_gtail:
  ; get_tail Live Src Dst (4 ops)
  call void @beam_skip_operand(ptr %ip_slot) ; Live
  call void @beam_skip_operand(ptr %ip_slot) ; Src
  call void @beam_decode_operand(ptr %ip_slot, ptr %t6, ptr %v6) ; Dst
  %bgt_ni = add i64 %bmi, 4
  br i1 %bm_ok, label %bm_c_gtail_do, label %bm_cont
bm_c_gtail_do:
  %bgt_off = load i64, ptr %bm_ofp, align 8
  %bgt_rem = sub i64 %bm_bitsz, %bgt_off
  %bgt_term = call i64 @bs_slice_bits(ptr %proc, ptr %bm_data, i64 %bgt_off, i64 %bgt_rem)
  %bgt_dt2 = load i64, ptr %t6, align 8
  %bgt_dv2 = load i64, ptr %v6, align 8
  call void @store_dst(ptr %proc, i64 %bgt_dt2, i64 %bgt_dv2, i64 %bgt_term)
  br label %bm_cont

bm_c_other:
  %bo_ni = add i64 %bmi, 1
  br label %bm_cont

bm_cont:
  %bmi_next = phi i64 [ %eal_ni, %bm_c_eal ], [ %eex_ni, %bm_c_eex ], [ %bi_ni, %bm_c_int ], [ %bi_ni, %bm_c_int_do ], [ %bi_ni, %bm_c_int_bounds ], [ %bi_ni, %bm_c_int_mul ], [ %bi_ni, %bm_c_int_store ], [ %bb_ni, %bm_c_bin ], [ %bb_ni, %bm_c_bin_do ], [ %bb_ni, %bm_c_bin_read ], [ %beq_ni, %bm_c_eq ], [ %beq_ni, %bm_c_eq_do ], [ %bsk_ni, %bm_c_skip ], [ %bgt_ni, %bm_c_gtail ], [ %bgt_ni, %bm_c_gtail_do ], [ %bo_ni, %bm_c_other ]
  %bm_ok_next = phi i1 [ %eal_ok, %bm_c_eal ], [ %eex_ok, %bm_c_eex ], [ false, %bm_c_int ], [ false, %bm_c_int_do ], [ false, %bm_c_int_bounds ], [ false, %bm_c_int_mul ], [ true, %bm_c_int_store ], [ false, %bm_c_bin ], [ false, %bm_c_bin_do ], [ true, %bm_c_bin_read ], [ false, %bm_c_eq ], [ %beq_match, %bm_c_eq_do ], [ %bm_ok, %bm_c_skip ], [ false, %bm_c_gtail ], [ true, %bm_c_gtail_do ], [ %bm_ok, %bm_c_other ]
  br label %bm_loop

bm_done:
  br i1 %bm_ok, label %dispatch, label %fail_lbl_v0

op_bs_get_binary2:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Fail
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Ms
  call void @beam_skip_operand(ptr %ip_slot) ; Live
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Size
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Unit
  call void @beam_skip_operand(ptr %ip_slot) ; Flags
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Dst
  %bgb_ct = load i64, ptr %t1, align 8
  %bgb_cv = load i64, ptr %v1, align 8
  %bgb_ctx = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bgb_ct, i64 %bgb_cv)
  %bgb_ca = and i64 %bgb_ctx, -4
  %bgb_cp = inttoptr i64 %bgb_ca to ptr
  %bgb_totp = getelementptr i64, ptr %bgb_cp, i64 1
  %bgb_offp = getelementptr i64, ptr %bgb_cp, i64 2
  %bgb_binp = getelementptr i64, ptr %bgb_cp, i64 3
  %bgb_tot = load i64, ptr %bgb_totp, align 8
  %bgb_off = load i64, ptr %bgb_offp, align 8
  %bgb_rem = sub i64 %bgb_tot, %bgb_off
  %bgb_szt = load i64, ptr %t2, align 8
  %bgb_szv = load i64, ptr %v2, align 8
  %bgb_unit = load i64, ptr %v3, align 8
  %bgb_sztm = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bgb_szt, i64 %bgb_szv)
  %bgb_tag = and i64 %bgb_sztm, 15
  %bgb_is_int = icmp eq i64 %bgb_tag, 15
  br i1 %bgb_is_int, label %bgb_sized, label %bgb_all
bgb_sized:
  %bgb_sz = ashr i64 %bgb_sztm, 4
  %bgb_neg = icmp slt i64 %bgb_sz, 0
  br i1 %bgb_neg, label %fail_lbl_v0, label %bgb_calc
bgb_calc:
  %bgb_nb = mul i64 %bgb_sz, %bgb_unit
  %bgb_ok = icmp ule i64 %bgb_nb, %bgb_rem
  br i1 %bgb_ok, label %bgb_slice, label %fail_lbl_v0
bgb_all:
  %bgb_uok = icmp ugt i64 %bgb_unit, 0
  %bgb_udiv = select i1 %bgb_uok, i64 %bgb_unit, i64 1
  %bgb_mod = urem i64 %bgb_rem, %bgb_udiv
  %bgb_aligned = icmp eq i64 %bgb_mod, 0
  br i1 %bgb_aligned, label %bgb_slice, label %fail_lbl_v0
bgb_slice:
  %bgb_bits = phi i64 [ %bgb_nb, %bgb_calc ], [ %bgb_rem, %bgb_all ]
  %bgb_orig = load i64, ptr %bgb_binp, align 8
  %bgb_odata = call ptr @term_bin_data(i64 %bgb_orig)
  %bgb_boff = lshr i64 %bgb_off, 3
  %bgb_blen = lshr i64 %bgb_bits, 3
  %bgb_src = getelementptr i8, ptr %bgb_odata, i64 %bgb_boff
  %bgb_res = call i64 @term_make_bin(ptr %proc, ptr %bgb_src, i64 %bgb_blen)
  %bgb_noff = add i64 %bgb_off, %bgb_bits
  store i64 %bgb_noff, ptr %bgb_offp, align 8
  %bgb_dt = load i64, ptr %t4, align 8
  %bgb_dv = load i64, ptr %v4, align 8
  call void @store_dst(ptr %proc, i64 %bgb_dt, i64 %bgb_dv, i64 %bgb_res)
  br label %dispatch

op_bs_skip_bits2:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Fail
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Ms
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Size
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; Unit
  call void @beam_skip_operand(ptr %ip_slot) ; Flags
  %bsb_ct = load i64, ptr %t1, align 8
  %bsb_cv = load i64, ptr %v1, align 8
  %bsb_ctx = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bsb_ct, i64 %bsb_cv)
  %bsb_ca = and i64 %bsb_ctx, -4
  %bsb_cp = inttoptr i64 %bsb_ca to ptr
  %bsb_totp = getelementptr i64, ptr %bsb_cp, i64 1
  %bsb_offp = getelementptr i64, ptr %bsb_cp, i64 2
  %bsb_tot = load i64, ptr %bsb_totp, align 8
  %bsb_off = load i64, ptr %bsb_offp, align 8
  %bsb_rem = sub i64 %bsb_tot, %bsb_off
  %bsb_szt = load i64, ptr %t2, align 8
  %bsb_szv = load i64, ptr %v2, align 8
  %bsb_unit = load i64, ptr %v3, align 8
  %bsb_sztm = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bsb_szt, i64 %bsb_szv)
  %bsb_sz = ashr i64 %bsb_sztm, 4
  %bsb_neg = icmp slt i64 %bsb_sz, 0
  br i1 %bsb_neg, label %fail_lbl_v0, label %bsb_chk
bsb_chk:
  %bsb_nb = mul i64 %bsb_sz, %bsb_unit
  %bsb_ok = icmp ule i64 %bsb_nb, %bsb_rem
  br i1 %bsb_ok, label %bsb_adv, label %fail_lbl_v0
bsb_adv:
  %bsb_noff = add i64 %bsb_off, %bsb_nb
  store i64 %bsb_noff, ptr %bsb_offp, align 8
  br label %dispatch

op_bs_test_tail2:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Fail
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Ms
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Bits
  %btt_ct = load i64, ptr %t1, align 8
  %btt_cv = load i64, ptr %v1, align 8
  %btt_ctx = call i64 @eval_src(ptr %proc, ptr %mod, i64 %btt_ct, i64 %btt_cv)
  %btt_ca = and i64 %btt_ctx, -4
  %btt_cp = inttoptr i64 %btt_ca to ptr
  %btt_totp = getelementptr i64, ptr %btt_cp, i64 1
  %btt_offp = getelementptr i64, ptr %btt_cp, i64 2
  %btt_tot = load i64, ptr %btt_totp, align 8
  %btt_off = load i64, ptr %btt_offp, align 8
  %btt_rem = sub i64 %btt_tot, %btt_off
  %btt_want = load i64, ptr %v2, align 8
  %btt_ok = icmp eq i64 %btt_rem, %btt_want
  br i1 %btt_ok, label %dispatch, label %fail_lbl_v0

op_bs_test_unit:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Fail
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Ms
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Unit
  %btu_ct = load i64, ptr %t1, align 8
  %btu_cv = load i64, ptr %v1, align 8
  %btu_ctx = call i64 @eval_src(ptr %proc, ptr %mod, i64 %btu_ct, i64 %btu_cv)
  %btu_ca = and i64 %btu_ctx, -4
  %btu_cp = inttoptr i64 %btu_ca to ptr
  %btu_totp = getelementptr i64, ptr %btu_cp, i64 1
  %btu_offp = getelementptr i64, ptr %btu_cp, i64 2
  %btu_tot = load i64, ptr %btu_totp, align 8
  %btu_off = load i64, ptr %btu_offp, align 8
  %btu_rem = sub i64 %btu_tot, %btu_off
  %btu_u = load i64, ptr %v2, align 8
  %btu_ud = select i1 true, i64 %btu_u, i64 1
  %btu_m = urem i64 %btu_rem, %btu_ud
  %btu_ok = icmp eq i64 %btu_m, 0
  br i1 %btu_ok, label %dispatch, label %fail_lbl_v0

op_bs_match_string:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Fail
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Ms
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Bits
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; StrOffset
  %bms_ct = load i64, ptr %t1, align 8
  %bms_cv = load i64, ptr %v1, align 8
  %bms_ctx = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bms_ct, i64 %bms_cv)
  %bms_ca = and i64 %bms_ctx, -4
  %bms_cp = inttoptr i64 %bms_ca to ptr
  %bms_totp = getelementptr i64, ptr %bms_cp, i64 1
  %bms_offp = getelementptr i64, ptr %bms_cp, i64 2
  %bms_binp = getelementptr i64, ptr %bms_cp, i64 3
  %bms_tot = load i64, ptr %bms_totp, align 8
  %bms_off = load i64, ptr %bms_offp, align 8
  %bms_rem = sub i64 %bms_tot, %bms_off
  %bms_bits = load i64, ptr %v2, align 8
  %bms_has = icmp ule i64 %bms_bits, %bms_rem
  br i1 %bms_has, label %bms_cmp, label %fail_lbl_v0
bms_cmp:
  %bms_orig = load i64, ptr %bms_binp, align 8
  %bms_odata = call ptr @term_bin_data(i64 %bms_orig)
  %bms_boff = lshr i64 %bms_off, 3
  %bms_nbytes = lshr i64 %bms_bits, 3
  %bms_p1 = getelementptr i8, ptr %bms_odata, i64 %bms_boff
  %bms_strt = call ptr @beam_module_strt(ptr %mod)
  %bms_soff = load i64, ptr %v3, align 8
  %bms_p2 = getelementptr i8, ptr %bms_strt, i64 %bms_soff
  %bms_eq = call i64 @xbeam_memcmp(ptr %bms_p1, ptr %bms_p2, i64 %bms_nbytes)
  %bms_ok = icmp eq i64 %bms_eq, 0
  br i1 %bms_ok, label %bms_adv, label %fail_lbl_v0
bms_adv:
  %bms_noff = add i64 %bms_off, %bms_bits
  store i64 %bms_noff, ptr %bms_offp, align 8
  br label %dispatch

op_bs_init_writable:
  %biw_bin = call i64 @term_make_bin(ptr %proc, ptr @.bs_bin, i64 0)
  %biw_x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  store i64 %biw_bin, ptr %biw_x0p, align 8
  br label %dispatch

; --- OTP 28 Binary Construction: bs_create_bin (op 177) ---
; Operands: Fail, Heap, Live, Unit, Dst, {list, N} (N = 6 * num_segs)
; Each segment: TypeAtom, Seg, Unit, Flags, ValOrOffset, Size
op_bs_create_bin:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; FailLbl
  call void @beam_skip_operand(ptr %ip_slot) ; Heap
  call void @beam_skip_operand(ptr %ip_slot) ; Live
  call void @beam_skip_operand(ptr %ip_slot) ; Unit
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Dst
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; {list, N}
  %bcb_dt = load i64, ptr %t1, align 8
  %bcb_dv = load i64, ptr %v1, align 8
  %bcb_n  = load i64, ptr %v2, align 8
  %bcb_segs = udiv i64 %bcb_n, 6
  ; Allocate dynamically-growing scratch buffer (starts at 16 pages = 64 KB)
  %bcb_buf0 = call ptr @hal_alloc_pages(i64 16, i64 0)
  store ptr %bcb_buf0, ptr %bcb_buf_p, align 8
  store i64 16, ptr %bcb_pgs_p, align 8
  store i64 0, ptr %bcb_pos, align 8
  br label %bcb_loop

bcb_loop:
  %bcbi = phi i64 [ 0, %op_bs_create_bin ], [ %bcbi_n, %bcb_cont ]
  %bcb_more = icmp slt i64 %bcbi, %bcb_segs
  br i1 %bcb_more, label %bcb_seg, label %bcb_done

bcb_seg:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; TypeAtom
  call void @beam_skip_operand(ptr %ip_slot) ; Seg
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; Unit
  call void @beam_decode_operand(ptr %ip_slot, ptr %t7, ptr %v7) ; Flags
  call void @beam_decode_operand(ptr %ip_slot, ptr %t5, ptr %v5) ; Val / Offset
  call void @beam_decode_operand(ptr %ip_slot, ptr %t6, ptr %v6) ; Size

  %bc_tyt = load i64, ptr %t3, align 8
  %bc_tyv = load i64, ptr %v3, align 8
  %bc_tya = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bc_tyt, i64 %bc_tyv)
  %bc_name = call ptr @atom_name(i64 %bc_tya, ptr %bcb_nlen)
  %bc_nl = load i64, ptr %bcb_nlen, align 8

  %bc_is_bin  = call i1 @bs_streq(ptr %bc_name, i64 %bc_nl, ptr @.bs_bin, i64 6)
  %bc_is_app  = call i1 @bs_streq(ptr %bc_name, i64 %bc_nl, ptr @.bs_app, i64 6)
  %bc_is_papp = call i1 @bs_streq(ptr %bc_name, i64 %bc_nl, ptr @.bs_papp, i64 14)
  %bc_ba1 = or i1 %bc_is_bin, %bc_is_app
  %bc_ba  = or i1 %bc_ba1, %bc_is_papp
  br i1 %bc_ba, label %bcb_do_bin, label %bcb_chk_str

bcb_do_bin:
  %bc_vt = load i64, ptr %t5, align 8
  %bc_vv = load i64, ptr %v5, align 8
  %bc_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bc_vt, i64 %bc_vv)
  %bc_pt = and i64 %bc_val, 3
  %bc_isb = icmp eq i64 %bc_pt, 2
  br i1 %bc_isb, label %bcb_bin_copy, label %bcb_cont
bcb_bin_copy:
  %bc_ba_addr = and i64 %bc_val, -4
  %bc_bp = inttoptr i64 %bc_ba_addr to ptr
  %bc_bsp = getelementptr i64, ptr %bc_bp, i64 1
  %bc_bits = load i64, ptr %bc_bsp, align 8
  %bc_bdata = call ptr @term_bin_data(i64 %bc_val)
  %bc_curbit = load i64, ptr %bcb_pos, align 8
  %bc_curbyte0 = add i64 %bc_curbit, 7
  %bc_curbyte = lshr i64 %bc_curbyte0, 3
  %bc_addbyte0 = add i64 %bc_bits, 15
  %bc_addbyte = lshr i64 %bc_addbyte0, 3
  %bc_buf1 = call ptr @bcb_ensure(ptr %bcb_buf_p, ptr %bcb_pgs_p, i64 %bc_curbyte, i64 %bc_addbyte)
  call void @bs_copy_bits(ptr %bc_buf1, i64 %bc_curbit, ptr %bc_bdata, i64 0, i64 %bc_bits)
  %bc_newp = add i64 %bc_curbit, %bc_bits
  store i64 %bc_newp, ptr %bcb_pos, align 8
  br label %bcb_cont

bcb_chk_str:
  %bc_is_str = call i1 @bs_streq(ptr %bc_name, i64 %bc_nl, ptr @.bs_str, i64 6)
  br i1 %bc_is_str, label %bcb_do_str, label %bcb_chk_int

bcb_do_str:
  %bc_soff = load i64, ptr %v5, align 8
  %bc_slen = load i64, ptr %v6, align 8
  %bc_strt = call ptr @beam_module_strt(ptr %mod)
  %bc_has_st = icmp ne ptr %bc_strt, null
  br i1 %bc_has_st, label %bcb_str_copy, label %bcb_cont
bcb_str_copy:
  %bc_ssrc = getelementptr i8, ptr %bc_strt, i64 %bc_soff
  %bc_scurbit = load i64, ptr %bcb_pos, align 8
  %bc_scurbyte0 = add i64 %bc_scurbit, 7
  %bc_scurbyte = lshr i64 %bc_scurbyte0, 3
  %bc_sadd = add i64 %bc_slen, 2
  %bc_buf2 = call ptr @bcb_ensure(ptr %bcb_buf_p, ptr %bcb_pgs_p, i64 %bc_scurbyte, i64 %bc_sadd)
  %bc_sbits = shl i64 %bc_slen, 3
  call void @bs_copy_bits(ptr %bc_buf2, i64 %bc_scurbit, ptr %bc_ssrc, i64 0, i64 %bc_sbits)
  %bc_snewp = add i64 %bc_scurbit, %bc_sbits
  store i64 %bc_snewp, ptr %bcb_pos, align 8
  br label %bcb_cont

bcb_chk_int:
  %bc_is_int = call i1 @bs_streq(ptr %bc_name, i64 %bc_nl, ptr @.bs_int, i64 7)
  br i1 %bc_is_int, label %bcb_do_int, label %bcb_chk_utf8

bcb_do_int:
  %bci_vt = load i64, ptr %t5, align 8
  %bci_vv = load i64, ptr %v5, align 8
  %bci_term = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bci_vt, i64 %bci_vv)
  %bci_val = ashr i64 %bci_term, 4
  %bci_szt = load i64, ptr %t6, align 8
  %bci_szv = load i64, ptr %v6, align 8
  %bci_sztm = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bci_szt, i64 %bci_szv)
  %bci_sz = ashr i64 %bci_sztm, 4
  %bci_unit = load i64, ptr %v4, align 8
  %bci_bits = mul i64 %bci_sz, %bci_unit
  %bci_ft = load i64, ptr %t7, align 8
  %bci_fv = load i64, ptr %v7, align 8
  %bci_flags = call i64 @bs_parse_flags(ptr %proc, ptr %mod, i64 %bci_ft, i64 %bci_fv)
  %bci_lflg = and i64 %bci_flags, 2
  %bci_is_le = icmp ne i64 %bci_lflg, 0
  %bci_pbit = load i64, ptr %bcb_pos, align 8
  %bci_pbyte0 = add i64 %bci_pbit, 7
  %bci_pbyte = lshr i64 %bci_pbyte0, 3
  %bci_addb0 = add i64 %bci_bits, 15
  %bci_addb = lshr i64 %bci_addb0, 3
  %bci_buf = call ptr @bcb_ensure(ptr %bcb_buf_p, ptr %bcb_pgs_p, i64 %bci_pbyte, i64 %bci_addb)
  %bci_r0 = and i64 %bci_pbit, 7
  %bci_r1 = and i64 %bci_bits, 7
  %bci_r01 = or i64 %bci_r0, %bci_r1
  %bci_byte_aligned = icmp eq i64 %bci_r01, 0
  br i1 %bci_byte_aligned, label %bci_fast_init, label %bci_bit_path
bci_fast_init:
  %bci_p0 = lshr i64 %bci_pbit, 3
  %bci_nbytes = lshr i64 %bci_bits, 3
  br label %bci_loop
bci_loop:
  %bcii = phi i64 [ 0, %bci_fast_init ], [ %bcii_n, %bci_body ]
  %bci_c = icmp slt i64 %bcii, %bci_nbytes
  br i1 %bci_c, label %bci_body, label %bci_done
bci_body:
  %bci_rem1 = sub i64 %bci_nbytes, 1
  %bci_rem = sub i64 %bci_rem1, %bcii
  %bci_idx = select i1 %bci_is_le, i64 %bcii, i64 %bci_rem
  %bci_sh = shl i64 %bci_idx, 3
  %bci_sv = lshr i64 %bci_val, %bci_sh
  %bci_b8 = trunc i64 %bci_sv to i8
  %bci_off = add i64 %bci_p0, %bcii
  %bci_dp = getelementptr i8, ptr %bci_buf, i64 %bci_off
  store i8 %bci_b8, ptr %bci_dp, align 1
  %bcii_n = add i64 %bcii, 1
  br label %bci_loop
bci_bit_path:
  call void @bs_write_bits_be(ptr %bci_buf, i64 %bci_pbit, i64 %bci_val, i64 %bci_bits)
  br label %bci_done
bci_done:
  %bci_p1 = add i64 %bci_pbit, %bci_bits
  store i64 %bci_p1, ptr %bcb_pos, align 8
  br label %bcb_cont

bcb_chk_utf8:
  %bc_is_u8 = call i1 @bs_streq(ptr %bc_name, i64 %bc_nl, ptr @.bs_utf8, i64 4)
  br i1 %bc_is_u8, label %bcb_do_utf8, label %bcb_cont

bcb_do_utf8:
  %bcu_vt = load i64, ptr %t5, align 8
  %bcu_vv = load i64, ptr %v5, align 8
  %bcu_term = call i64 @eval_src(ptr %proc, ptr %mod, i64 %bcu_vt, i64 %bcu_vv)
  %bcu_cp = ashr i64 %bcu_term, 4
  %bcu_pbit = load i64, ptr %bcb_pos, align 8
  %bcu_p0 = lshr i64 %bcu_pbit, 3
  %bcu_buf = call ptr @bcb_ensure(ptr %bcb_buf_p, ptr %bcb_pgs_p, i64 %bcu_p0, i64 4)
  %bcu_lt80 = icmp ult i64 %bcu_cp, 128
  br i1 %bcu_lt80, label %bcu_1, label %bcu_2
bcu_1:
  call void @bs_write_bits_be(ptr %bcu_buf, i64 %bcu_pbit, i64 %bcu_cp, i64 8)
  %bcu_p1 = add i64 %bcu_pbit, 8
  store i64 %bcu_p1, ptr %bcb_pos, align 8
  br label %bcb_cont
bcu_2:
  %bcu_hi0 = lshr i64 %bcu_cp, 6
  %bcu_hi = or i64 %bcu_hi0, 192
  %bcu_lo0 = and i64 %bcu_cp, 63
  %bcu_lo = or i64 %bcu_lo0, 128
  %bcu_hi_sh = shl i64 %bcu_hi, 8
  %bcu_u16 = or i64 %bcu_hi_sh, %bcu_lo
  call void @bs_write_bits_be(ptr %bcu_buf, i64 %bcu_pbit, i64 %bcu_u16, i64 16)
  %bcu_p2 = add i64 %bcu_pbit, 16
  store i64 %bcu_p2, ptr %bcb_pos, align 8
  br label %bcb_cont

bcb_cont:
  %bcbi_n = add i64 %bcbi, 1
  br label %bcb_loop

bcb_done:
  %bcb_final_bits = load i64, ptr %bcb_pos, align 8
  %bcb_final_buf = load ptr, ptr %bcb_buf_p, align 8
  %bcb_final_pgs = load i64, ptr %bcb_pgs_p, align 8
  %bcb_res = call i64 @term_make_bitstring(ptr %proc, ptr %bcb_final_buf, i64 %bcb_final_bits)
  call void @hal_free_pages(ptr %bcb_final_buf, i64 %bcb_final_pgs)
  call void @store_dst(ptr %proc, i64 %bcb_dt, i64 %bcb_dv, i64 %bcb_res)
  br label %dispatch

; --- OTP 26/28 Record Update: update_record (op 181) ---
; Operands: Hint, Size, Src, Dst, {list, N} (pairs of [1-based Idx, NewVal])
op_update_record:
  call void @beam_skip_operand(ptr %ip_slot) ; Hint
  call void @beam_decode_operand(ptr %ip_slot, ptr %t0, ptr %v0) ; Size
  call void @beam_decode_operand(ptr %ip_slot, ptr %t1, ptr %v1) ; Src
  call void @beam_decode_operand(ptr %ip_slot, ptr %t2, ptr %v2) ; Dst
  call void @beam_decode_operand(ptr %ip_slot, ptr %t3, ptr %v3) ; {list, N}
  %ur_sz = load i64, ptr %v0, align 8
  %ur_st = load i64, ptr %t1, align 8
  %ur_sv = load i64, ptr %v1, align 8
  %ur_dt = load i64, ptr %t2, align 8
  %ur_dv = load i64, ptr %v2, align 8
  %ur_n  = load i64, ptr %v3, align 8
  %ur_src = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ur_st, i64 %ur_sv)
  %ur_sa = and i64 %ur_src, -4
  %ur_sp = inttoptr i64 %ur_sa to ptr
  %ur_words = add i64 %ur_sz, 1
  %ur_bytes = shl i64 %ur_words, 3
  %ur_new = call ptr @heap_alloc(ptr %proc, i64 %ur_words)
  call void @xbeam_memcpy(ptr %ur_new, ptr %ur_sp, i64 %ur_bytes)
  %ur_pairs = lshr i64 %ur_n, 1
  br label %ur_loop
ur_loop:
  %uri = phi i64 [ 0, %op_update_record ], [ %uri1, %ur_body ]
  %urc = icmp slt i64 %uri, %ur_pairs
  br i1 %urc, label %ur_body, label %ur_done
ur_body:
  call void @beam_decode_operand(ptr %ip_slot, ptr %t4, ptr %v4) ; 1-based Index
  call void @beam_decode_operand(ptr %ip_slot, ptr %t5, ptr %v5) ; NewVal
  %ur_idx = load i64, ptr %v4, align 8
  %ur_vt  = load i64, ptr %t5, align 8
  %ur_vv  = load i64, ptr %v5, align 8
  %ur_val = call i64 @eval_src(ptr %proc, ptr %mod, i64 %ur_vt, i64 %ur_vv)
  %ur_ep = getelementptr i64, ptr %ur_new, i64 %ur_idx
  store i64 %ur_val, ptr %ur_ep, align 8
  %uri1 = add i64 %uri, 1
  br label %ur_loop
ur_done:
  %ur_ni = ptrtoint ptr %ur_new to i64
  %ur_term = or i64 %ur_ni, 2
  call void @store_dst(ptr %proc, i64 %ur_dt, i64 %ur_dv, i64 %ur_term)
  br label %dispatch

exit_proc:
  store i64 0, ptr %c_sp, align 8
  %eip = load ptr, ptr %ip_slot, align 8
  store ptr %eip, ptr %proc_ip_p, align 8
  ret i64 2 ; EXIT
}
