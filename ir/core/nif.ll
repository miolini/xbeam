; =============================================================================
; ir/core/nif.ll — Pure LLVM 23 IR Erlang enif_* C-ABI Bridge & NIF Registry
; Target-independent (no target triple / datalayout), opaque pointers only,
; zero external C files, zero compiler-rt symbols.
; Adheres strictly to docs/ABI.md.
; =============================================================================

%struct.Process = type {
  i64, i64, i64, i64,
  ptr, ptr, ptr, ptr, i64,
  ptr, ptr, ptr,
  ptr, ptr, ptr, i64,
  i64, i64, i64,
  ptr, ptr, ptr, i64, i64, i64,
  ptr, i64, ptr, ptr, ptr,
  [256 x i64],
  [16 x double]
}

; Standard OTP 64-bit NIF structs
%struct.ErlNifEnv    = type { ptr, ptr }                 ; { proc, priv_data }
%struct.ErlNifBinary = type { i64, ptr, ptr, ptr }       ; { size, data, ... }
%struct.ErlNifFunc   = type { ptr, i32, ptr, i32 }       ; { name, arity, fptr, flags }
%struct.ErlNifEntry  = type { i32, i32, ptr, i32, ptr, ptr, ptr, ptr, ptr }

; Internal NIF Registry & Resource types
%struct.NifSlot      = type { i64, i64, i64, ptr, ptr }  ; { mod_atom, fun_atom, arity, fptr, priv_data }
%struct.NifResType   = type { ptr, i64 }                 ; { dtor_fn, magic }
%struct.NifResHdr    = type { ptr, i64, i64, i64 }       ; { rtype, refcnt, pages, magic }
%struct.NifAllocHdr  = type { i64, i64 }                 ; { pages, magic }

; External Core / HAL Declarations
declare ptr  @heap_alloc(ptr, i64)
declare ptr  @hal_alloc_pages(i64, i64)
declare void @hal_free_pages(ptr, i64)
declare i64  @atom_intern(ptr, i64)
declare ptr  @atom_name(i64, ptr)
declare i64  @bignum_from_i64(ptr, i64)

; Global NIF Dispatch Table (512 slots)
@g_nif_table = internal global [512 x %struct.NifSlot] zeroinitializer, align 8
@g_nif_count = internal global i64 0, align 8
@g_nif_lock  = internal global i32 0, align 4

; Global Resource Type Table (64 types)
@g_res_types = internal global [64 x %struct.NifResType] zeroinitializer, align 8
@g_res_count = internal global i64 0, align 8

; =============================================================================
; Internal Helpers
; =============================================================================

define internal void @nif_lock() {
entry:
  br label %loop
loop:
  %old = atomicrmw xchg ptr @g_nif_lock, i32 1 acquire
  %ok = icmp eq i32 %old, 0
  br i1 %ok, label %done, label %loop
done:
  ret void
}

define internal void @nif_unlock() {
entry:
  store atomic i32 0, ptr @g_nif_lock release, align 4
  ret void
}

define internal i64 @nif_strlen(ptr %s) "no-builtin-strlen" {
entry:
  %is_null = icmp eq ptr %s, null
  br i1 %is_null, label %ret0, label %loop
ret0:
  ret i64 0
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %next ]
  %p = getelementptr i8, ptr %s, i64 %i
  %v = load i8, ptr %p
  %z = icmp eq i8 %v, 0
  br i1 %z, label %done, label %next
next:
  %ni = add i64 %i, 1
  br label %loop
done:
  ret i64 %i
}

define internal void @nif_memcpy(ptr %dst, ptr %src, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, %n
  br i1 %c, label %body, label %done
body:
  %sp = getelementptr i8, ptr %src, i64 %i
  %dp = getelementptr i8, ptr %dst, i64 %i
  %v  = load i8, ptr %sp
  store i8 %v, ptr %dp
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

define internal ptr @nif_env_proc(ptr %env) {
entry:
  %pp = getelementptr %struct.ErlNifEnv, ptr %env, i32 0, i32 0
  %p  = load ptr, ptr %pp, align 8
  ret ptr %p
}

; =============================================================================
; NIF Registry & Dispatch (@nif_register_entry, @nif_dispatch)
; =============================================================================

define i32 @nif_register_entry(ptr %entry_ptr, ptr %proc, i64 %load_info) {
entry:
  %is_null = icmp eq ptr %entry_ptr, null
  br i1 %is_null, label %err, label %parse
err:
  ret i32 -1
parse:
  %p_name  = getelementptr %struct.ErlNifEntry, ptr %entry_ptr, i32 0, i32 2
  %p_nfun  = getelementptr %struct.ErlNifEntry, ptr %entry_ptr, i32 0, i32 3
  %p_funcs = getelementptr %struct.ErlNifEntry, ptr %entry_ptr, i32 0, i32 4
  %p_load  = getelementptr %struct.ErlNifEntry, ptr %entry_ptr, i32 0, i32 5
  %mod_str = load ptr, ptr %p_name, align 8
  %nfun32  = load i32, ptr %p_nfun, align 4
  %funcs   = load ptr, ptr %p_funcs, align 8
  %load_fn = load ptr, ptr %p_load, align 8
  %bad_nm  = icmp eq ptr %mod_str, null
  %bad_nf  = icmp slt i32 %nfun32, 0
  %has_f   = icmp sgt i32 %nfun32, 0
  %null_f  = icmp eq ptr %funcs, null
  %bad_fp  = and i1 %has_f, %null_f
  %b0 = or i1 %bad_nm, %bad_nf
  %b1 = or i1 %b0, %bad_fp
  br i1 %b1, label %err, label %do_intern
do_intern:
  %mlen    = call i64 @nif_strlen(ptr %mod_str)
  %mod_at  = call i64 @atom_intern(ptr %mod_str, i64 %mlen)
  ; Call load(env, &priv_data, load_info) if present
  %env     = alloca %struct.ErlNifEnv, align 8
  %priv_p  = alloca ptr, align 8
  store ptr null, ptr %priv_p, align 8
  %e0 = getelementptr %struct.ErlNifEnv, ptr %env, i32 0, i32 0
  %e1 = getelementptr %struct.ErlNifEnv, ptr %env, i32 0, i32 1
  store ptr %proc, ptr %e0, align 8
  store ptr null,  ptr %e1, align 8
  %has_load = icmp ne ptr %load_fn, null
  br i1 %has_load, label %call_load, label %reg_funcs
call_load:
  %lrc = call i32 %load_fn(ptr %env, ptr %priv_p, i64 %load_info)
  %lok = icmp eq i32 %lrc, 0
  br i1 %lok, label %reg_funcs, label %ret_lrc
ret_lrc:
  ret i32 %lrc
reg_funcs:
  %priv_data = load ptr, ptr %priv_p, align 8
  %nfun = sext i32 %nfun32 to i64
  call void @nif_lock()
  br label %floop
floop:
  %i = phi i64 [ 0, %reg_funcs ], [ %ni, %fnext ]
  %fc = icmp slt i64 %i, %nfun
  br i1 %fc, label %fbody, label %fdone
fbody:
  %fp_nm = getelementptr %struct.ErlNifFunc, ptr %funcs, i64 %i, i32 0
  %fp_ar = getelementptr %struct.ErlNifFunc, ptr %funcs, i64 %i, i32 1
  %fp_fn = getelementptr %struct.ErlNifFunc, ptr %funcs, i64 %i, i32 2
  %fn_str = load ptr, ptr %fp_nm, align 8
  %ar32   = load i32, ptr %fp_ar, align 4
  %fptr   = load ptr, ptr %fp_fn, align 8
  %skip_fn0 = icmp eq ptr %fn_str, null
  %skip_fn1 = icmp eq ptr %fptr, null
  %skip_fn  = or i1 %skip_fn0, %skip_fn1
  br i1 %skip_fn, label %fnext, label %fbody_ok
fbody_ok:
  %ar64   = zext i32 %ar32 to i64
  %flen   = call i64 @nif_strlen(ptr %fn_str)
  %fun_at = call i64 @atom_intern(ptr %fn_str, i64 %flen)
  ; Search existing slots to update or append
  %cnt = load i64, ptr @g_nif_count, align 8
  br label %sloop
sloop:
  %si = phi i64 [ 0, %fbody_ok ], [ %nsi, %snext ]
  %sc = icmp slt i64 %si, %cnt
  br i1 %sc, label %sbody, label %append_slot
sbody:
  %sm_p = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %si, i32 0
  %sf_p = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %si, i32 1
  %sa_p = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %si, i32 2
  %sm = load i64, ptr %sm_p, align 8
  %sf = load i64, ptr %sf_p, align 8
  %sa = load i64, ptr %sa_p, align 8
  %em = icmp eq i64 %sm, %mod_at
  %ef = icmp eq i64 %sf, %fun_at
  %ea = icmp eq i64 %sa, %ar64
  %e01 = and i1 %em, %ef
  %eall = and i1 %e01, %ea
  br i1 %eall, label %write_slot, label %snext
snext:
  %nsi = add i64 %si, 1
  br label %sloop
append_slot:
  %room = icmp slt i64 %cnt, 512
  br i1 %room, label %do_append, label %fnext
do_append:
  %cnt1 = add i64 %cnt, 1
  store i64 %cnt1, ptr @g_nif_count, align 8
  br label %write_slot
write_slot:
  %widx = phi i64 [ %si, %sbody ], [ %cnt, %do_append ]
  %wm = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %widx, i32 0
  %wf = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %widx, i32 1
  %wa = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %widx, i32 2
  %wp = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %widx, i32 3
  %wd = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %widx, i32 4
  store i64 %mod_at,    ptr %wm, align 8
  store i64 %fun_at,    ptr %wf, align 8
  store i64 %ar64,      ptr %wa, align 8
  store ptr %fptr,      ptr %wp, align 8
  store ptr %priv_data, ptr %wd, align 8
  br label %fnext
fnext:
  %ni = add i64 %i, 1
  br label %floop
fdone:
  call void @nif_unlock()
  ret i32 0
}

define i64 @nif_dispatch(ptr %proc, i64 %mod_atom, i64 %fun_atom, i64 %arity, ptr %out_found) {
entry:
  %has_of = icmp ne ptr %out_found, null
  br i1 %has_of, label %zero_of, label %chk_proc
zero_of:
  store i64 0, ptr %out_found, align 8
  br label %chk_proc
chk_proc:
  %bad_p = icmp eq ptr %proc, null
  br i1 %bad_p, label %not_found, label %start_scan
start_scan:
  %cnt = load atomic i64, ptr @g_nif_count acquire, align 8
  br label %loop
loop:
  %i = phi i64 [ 0, %start_scan ], [ %ni, %next ]
  %c = icmp slt i64 %i, %cnt
  br i1 %c, label %body, label %not_found
body:
  %pm = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %i, i32 0
  %pf = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %i, i32 1
  %pa = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %i, i32 2
  %vm = load i64, ptr %pm, align 8
  %vf = load i64, ptr %pf, align 8
  %va = load i64, ptr %pa, align 8
  %em = icmp eq i64 %vm, %mod_atom
  %ef = icmp eq i64 %vf, %fun_atom
  %ea = icmp eq i64 %va, %arity
  %e0 = and i1 %em, %ef
  %ok = and i1 %e0, %ea
  br i1 %ok, label %invoke, label %next
next:
  %ni = add i64 %i, 1
  br label %loop
invoke:
  br i1 %has_of, label %set_of, label %do_invoke
set_of:
  store i64 1, ptr %out_found, align 8
  br label %do_invoke
do_invoke:
  %pp = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %i, i32 3
  %pd = getelementptr [512 x %struct.NifSlot], ptr @g_nif_table, i64 0, i64 %i, i32 4
  %fptr = load ptr, ptr %pp, align 8
  %priv = load ptr, ptr %pd, align 8
  %env  = alloca %struct.ErlNifEnv, align 8
  %e0p  = getelementptr %struct.ErlNifEnv, ptr %env, i32 0, i32 0
  %e1p  = getelementptr %struct.ErlNifEnv, ptr %env, i32 0, i32 1
  store ptr %proc, ptr %e0p, align 8
  store ptr %priv, ptr %e1p, align 8
  %argv = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %ar32 = trunc i64 %arity to i32
  %res  = call i64 %fptr(ptr %env, i32 %ar32, ptr %argv)
  ret i64 %res
not_found:
  ret i64 0
}

; =============================================================================
; Exported enif_* Predicates
; =============================================================================

define i32 @enif_is_atom(ptr %env, i64 %term) {
entry:
  %t = and i64 %term, 63
  %ok = icmp eq i64 %t, 11 ; TAG_IMMED2_ATOM (0x0B)
  %r = zext i1 %ok to i32
  ret i32 %r
}

define i32 @enif_is_empty_list(ptr %env, i64 %term) {
entry:
  %ok = icmp eq i64 %term, 59 ; TAG_IMMED2_NIL (0x3B)
  %r = zext i1 %ok to i32
  ret i32 %r
}

define i32 @enif_is_list(ptr %env, i64 %term) {
entry:
  %is_nil = icmp eq i64 %term, 59
  %t2 = and i64 %term, 3
  %is_cons = icmp eq i64 %t2, 1
  %ok = or i1 %is_nil, %is_cons
  %r = zext i1 %ok to i32
  ret i32 %r
}

define i32 @enif_is_tuple(ptr %env, i64 %term) {
entry:
  %t2 = and i64 %term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %chk, label %no
chk:
  %raw = sub i64 %term, 2
  %p = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %p
  %sub = and i64 %hdr, 63
  %ok = icmp eq i64 %sub, 0 ; TAG_HEADER_ARITYVAL
  %r = zext i1 %ok to i32
  ret i32 %r
no:
  ret i32 0
}

define i32 @enif_is_binary(ptr %env, i64 %term) {
entry:
  %t2 = and i64 %term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %chk, label %no
chk:
  %raw = sub i64 %term, 2
  %p = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %p
  %sub = and i64 %hdr, 63
  %is_hb = icmp eq i64 %sub, 32 ; TAG_HEADER_HEAP_BITS (0x20)
  %is_rb = icmp eq i64 %sub, 40 ; TAG_HEADER_BIN_REF (0x28)
  %is_b = or i1 %is_hb, %is_rb
  br i1 %is_b, label %chk_bits, label %no
chk_bits:
  %bp = getelementptr i64, ptr %p, i64 1
  %bits = load i64, ptr %bp
  %rem = and i64 %bits, 7
  %ok = icmp eq i64 %rem, 0
  %r = zext i1 %ok to i32
  ret i32 %r
no:
  ret i32 0
}

define i32 @enif_is_number(ptr %env, i64 %term) {
entry:
  %t4 = and i64 %term, 15
  %is_sm = icmp eq i64 %t4, 15
  br i1 %is_sm, label %yes, label %chk_box
chk_box:
  %t2 = and i64 %term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %chk_hdr, label %no
chk_hdr:
  %raw = sub i64 %term, 2
  %p = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %p
  %sub = and i64 %hdr, 63
  %is_pb = icmp eq i64 %sub, 8  ; POS_BIG
  %is_nb = icmp eq i64 %sub, 12 ; NEG_BIG
  %is_fl = icmp eq i64 %sub, 24 ; FLOAT
  %o0 = or i1 %is_pb, %is_nb
  %ok = or i1 %o0, %is_fl
  %r = zext i1 %ok to i32
  ret i32 %r
yes:
  ret i32 1
no:
  ret i32 0
}

; =============================================================================
; Exported enif_get_* & enif_inspect_binary
; =============================================================================

define i32 @enif_get_int64(ptr %env, i64 %term, ptr %out) {
entry:
  %t4 = and i64 %term, 15
  %is_sm = icmp eq i64 %t4, 15
  br i1 %is_sm, label %do_sm, label %chk_big
do_sm:
  %v = ashr i64 %term, 4
  store i64 %v, ptr %out, align 8
  ret i32 1
chk_big:
  %t2 = and i64 %term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %do_big, label %no
do_big:
  %raw = sub i64 %term, 2
  %p = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %p
  %sub = and i64 %hdr, 63
  %n = lshr i64 %hdr, 6
  %is1 = icmp eq i64 %n, 1
  br i1 %is1, label %big1, label %no
big1:
  %lp = getelementptr i64, ptr %p, i64 1
  %lv = load i64, ptr %lp
  %is_pos = icmp eq i64 %sub, 8
  br i1 %is_pos, label %b_pos, label %chk_bneg
b_pos:
  %fits_p = icmp ule i64 %lv, 9223372036854775807
  br i1 %fits_p, label %ok_p, label %no
ok_p:
  store i64 %lv, ptr %out, align 8
  ret i32 1
chk_bneg:
  %is_neg = icmp eq i64 %sub, 12
  br i1 %is_neg, label %b_neg, label %no
b_neg:
  %fits_n = icmp ule i64 %lv, -9223372036854775808
  br i1 %fits_n, label %ok_n, label %no
ok_n:
  %nv = sub i64 0, %lv
  store i64 %nv, ptr %out, align 8
  ret i32 1
no:
  ret i32 0
}

define i32 @enif_get_uint64(ptr %env, i64 %term, ptr %out) {
entry:
  %t4 = and i64 %term, 15
  %is_sm = icmp eq i64 %t4, 15
  br i1 %is_sm, label %do_sm, label %chk_big
do_sm:
  %v = ashr i64 %term, 4
  %ge0 = icmp sge i64 %v, 0
  br i1 %ge0, label %ok_sm, label %no
ok_sm:
  store i64 %v, ptr %out, align 8
  ret i32 1
chk_big:
  %t2 = and i64 %term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %do_big, label %no
do_big:
  %raw = sub i64 %term, 2
  %p = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %p
  %sub = and i64 %hdr, 63
  %n = lshr i64 %hdr, 6
  %is_pos = icmp eq i64 %sub, 8
  %is1 = icmp eq i64 %n, 1
  %ok = and i1 %is_pos, %is1
  br i1 %ok, label %ok_b, label %no
ok_b:
  %lp = getelementptr i64, ptr %p, i64 1
  %lv = load i64, ptr %lp
  store i64 %lv, ptr %out, align 8
  ret i32 1
no:
  ret i32 0
}

define i32 @enif_get_long(ptr %env, i64 %term, ptr %out) {
entry:
  %r = call i32 @enif_get_int64(ptr %env, i64 %term, ptr %out)
  ret i32 %r
}

define i32 @enif_get_int(ptr %env, i64 %term, ptr %out) {
entry:
  %tmp = alloca i64, align 8
  %ok = call i32 @enif_get_int64(ptr %env, i64 %term, ptr %tmp)
  %is_ok = icmp ne i32 %ok, 0
  br i1 %is_ok, label %chk, label %no
chk:
  %v = load i64, ptr %tmp, align 8
  %ge = icmp sge i64 %v, -2147483648
  %le = icmp sle i64 %v, 2147483647
  %fits = and i1 %ge, %le
  br i1 %fits, label %yes, label %no
yes:
  %v32 = trunc i64 %v to i32
  store i32 %v32, ptr %out, align 4
  ret i32 1
no:
  ret i32 0
}

define i32 @enif_get_uint(ptr %env, i64 %term, ptr %out) {
entry:
  %tmp = alloca i64, align 8
  %ok = call i32 @enif_get_uint64(ptr %env, i64 %term, ptr %tmp)
  %is_ok = icmp ne i32 %ok, 0
  br i1 %is_ok, label %chk, label %no
chk:
  %v = load i64, ptr %tmp, align 8
  %fits = icmp ule i64 %v, 4294967295
  br i1 %fits, label %yes, label %no
yes:
  %v32 = trunc i64 %v to i32
  store i32 %v32, ptr %out, align 4
  ret i32 1
no:
  ret i32 0
}

define i32 @enif_get_double(ptr %env, i64 %term, ptr %out) {
entry:
  %t2 = and i64 %term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %chk, label %no
chk:
  %raw = sub i64 %term, 2
  %p = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %p
  %sub = and i64 %hdr, 63
  %is_fl = icmp eq i64 %sub, 24 ; TAG_HEADER_FLOAT (0x18)
  br i1 %is_fl, label %yes, label %no
yes:
  %fp = getelementptr i64, ptr %p, i64 1
  %bits = load i64, ptr %fp
  %dv = bitcast i64 %bits to double
  store double %dv, ptr %out, align 8
  ret i32 1
no:
  ret i32 0
}

define i32 @enif_get_atom_length(ptr %env, i64 %term, ptr %out_len, i32 %enc) {
entry:
  %null_o = icmp eq ptr %out_len, null
  %t = and i64 %term, 63
  %is_at = icmp eq i64 %t, 11
  %not_n = xor i1 %null_o, true
  %ok = and i1 %is_at, %not_n
  br i1 %ok, label %go, label %no
go:
  %len_p = alloca i64, align 8
  %np = call ptr @atom_name(i64 %term, ptr %len_p)
  %bad_np = icmp eq ptr %np, null
  br i1 %bad_np, label %no, label %ok_len
ok_len:
  %len64 = load i64, ptr %len_p, align 8
  %len32 = trunc i64 %len64 to i32
  store i32 %len32, ptr %out_len, align 4
  ret i32 1
no:
  ret i32 0
}

define i32 @enif_get_atom(ptr %env, i64 %term, ptr %buf, i32 %size, i32 %enc) {
entry:
  %bad_b = icmp eq ptr %buf, null
  %bad_s = icmp sle i32 %size, 0
  %t = and i64 %term, 63
  %not_at = icmp ne i64 %t, 11
  %b0 = or i1 %bad_b, %bad_s
  %b1 = or i1 %b0, %not_at
  br i1 %b1, label %no, label %go
go:
  %len_p = alloca i64, align 8
  %np = call ptr @atom_name(i64 %term, ptr %len_p)
  %bad_np = icmp eq ptr %np, null
  br i1 %bad_np, label %no, label %chk_fit
chk_fit:
  %len64 = load i64, ptr %len_p, align 8
  %sz64 = sext i32 %size to i64
  %need = add i64 %len64, 1
  %fits = icmp sle i64 %need, %sz64
  br i1 %fits, label %copy, label %no
copy:
  call void @nif_memcpy(ptr %buf, ptr %np, i64 %len64)
  %z = getelementptr i8, ptr %buf, i64 %len64
  store i8 0, ptr %z
  %r32 = trunc i64 %need to i32
  ret i32 %r32
no:
  ret i32 0
}

define i32 @enif_get_tuple(ptr %env, i64 %term, ptr %out_arity, ptr %out_array) {
entry:
  %t2 = and i64 %term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %chk, label %no
chk:
  %raw = sub i64 %term, 2
  %p = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %p
  %sub = and i64 %hdr, 63
  %ok = icmp eq i64 %sub, 0
  br i1 %ok, label %yes, label %no
yes:
  %ar64 = lshr i64 %hdr, 6
  %ar32 = trunc i64 %ar64 to i32
  store i32 %ar32, ptr %out_arity, align 4
  %elems = getelementptr i64, ptr %p, i64 1
  store ptr %elems, ptr %out_array, align 8
  ret i32 1
no:
  ret i32 0
}

define i32 @enif_get_list_cell(ptr %env, i64 %term, ptr %out_head, ptr %out_tail) {
entry:
  %t2 = and i64 %term, 3
  %ok = icmp eq i64 %t2, 1
  br i1 %ok, label %yes, label %no
yes:
  %raw = sub i64 %term, 1
  %p = inttoptr i64 %raw to ptr
  %hd = load i64, ptr %p
  %tp = getelementptr i64, ptr %p, i64 1
  %tl = load i64, ptr %tp
  store i64 %hd, ptr %out_head, align 8
  store i64 %tl, ptr %out_tail, align 8
  ret i32 1
no:
  ret i32 0
}

define i32 @enif_get_list_length(ptr %env, i64 %term, ptr %out_len) {
entry:
  br label %loop
loop:
  %cur = phi i64 [ %term, %entry ], [ %tl, %step ]
  %cnt = phi i32 [ 0, %entry ], [ %ncnt, %step ]
  %is_nil = icmp eq i64 %cur, 59
  br i1 %is_nil, label %done, label %chk_cons
chk_cons:
  %t2 = and i64 %cur, 3
  %is_c = icmp eq i64 %t2, 1
  br i1 %is_c, label %step, label %no
step:
  %raw = sub i64 %cur, 1
  %p = inttoptr i64 %raw to ptr
  %tp = getelementptr i64, ptr %p, i64 1
  %tl = load i64, ptr %tp
  %ncnt = add i32 %cnt, 1
  br label %loop
done:
  store i32 %cnt, ptr %out_len, align 4
  ret i32 1
no:
  ret i32 0
}

define i32 @enif_inspect_binary(ptr %env, i64 %term, ptr %out_bin) {
entry:
  %null_o = icmp eq ptr %out_bin, null
  %t2 = and i64 %term, 3
  %not_box = icmp ne i64 %t2, 2
  %bad0 = or i1 %null_o, %not_box
  br i1 %bad0, label %no, label %chk
chk:
  %raw = sub i64 %term, 2
  %p = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %p
  %sub = and i64 %hdr, 63
  %bp = getelementptr i64, ptr %p, i64 1
  %bits = load i64, ptr %bp
  %rem = and i64 %bits, 7
  %aligned = icmp eq i64 %rem, 0
  br i1 %aligned, label %chk_kind, label %no
chk_kind:
  %bytes = lshr i64 %bits, 3
  %is_hb = icmp eq i64 %sub, 32 ; TAG_HEADER_HEAP_BITS
  br i1 %is_hb, label %do_hb, label %chk_rb
do_hb:
  %data_hb = getelementptr i64, ptr %p, i64 2
  br label %emit
chk_rb:
  %is_rb = icmp eq i64 %sub, 40 ; TAG_HEADER_BIN_REF
  br i1 %is_rb, label %do_rb, label %chk_sb
do_rb:
  %dp = getelementptr i64, ptr %p, i64 2
  %data_rb = load ptr, ptr %dp, align 8
  br label %emit
chk_sb:
  %is_sb = icmp eq i64 %sub, 36 ; TAG_HEADER_SUB_BITS (0x24)
  br i1 %is_sb, label %do_sb, label %no
do_sb:
  %bo_p = getelementptr i64, ptr %p, i64 2
  %bit_off = load i64, ptr %bo_p
  %bo_rem = and i64 %bit_off, 7
  %bo_ok = icmp eq i64 %bo_rem, 0
  br i1 %bo_ok, label %sb_orig, label %no
sb_orig:
  %orig_p = getelementptr i64, ptr %p, i64 3
  %orig_t = load i64, ptr %orig_p
  %ot2 = and i64 %orig_t, 3
  %obox = icmp eq i64 %ot2, 2
  br i1 %obox, label %sb_deref, label %no
sb_deref:
  %oraw = sub i64 %orig_t, 2
  %op = inttoptr i64 %oraw to ptr
  %ohdr = load i64, ptr %op
  %osub = and i64 %ohdr, 63
  %ois_hb = icmp eq i64 %osub, 32
  br i1 %ois_hb, label %sb_hb, label %sb_chk_rb
sb_hb:
  %obase_hb = getelementptr i64, ptr %op, i64 2
  br label %sb_off
sb_chk_rb:
  %ois_rb = icmp eq i64 %osub, 40
  br i1 %ois_rb, label %sb_rb, label %no
sb_rb:
  %odp = getelementptr i64, ptr %op, i64 2
  %obase_rb = load ptr, ptr %odp, align 8
  br label %sb_off
sb_off:
  %obase = phi ptr [ %obase_hb, %sb_hb ], [ %obase_rb, %sb_rb ]
  %byte_off = lshr i64 %bit_off, 3
  %data_sb = getelementptr i8, ptr %obase, i64 %byte_off
  br label %emit
emit:
  %data = phi ptr [ %data_hb, %do_hb ], [ %data_rb, %do_rb ], [ %data_sb, %sb_off ]
  %o0 = getelementptr %struct.ErlNifBinary, ptr %out_bin, i32 0, i32 0
  %o1 = getelementptr %struct.ErlNifBinary, ptr %out_bin, i32 0, i32 1
  store i64 %bytes, ptr %o0, align 8
  store ptr %data,  ptr %o1, align 8
  ret i32 1
no:
  ret i32 0
}

; =============================================================================
; Exported enif_make_* Constructors
; =============================================================================

define i64 @enif_make_int(ptr %env, i32 %v) {
entry:
  %v64 = sext i32 %v to i64
  %s = shl i64 %v64, 4
  %t = or i64 %s, 15
  ret i64 %t
}

define i64 @enif_make_uint(ptr %env, i32 %v) {
entry:
  %v64 = zext i32 %v to i64
  %s = shl i64 %v64, 4
  %t = or i64 %s, 15
  ret i64 %t
}

define i64 @enif_make_int64(ptr %env, i64 %v) {
entry:
  %proc = call ptr @nif_env_proc(ptr %env)
  %t = call i64 @bignum_from_i64(ptr %proc, i64 %v)
  ret i64 %t
}

define i64 @enif_make_long(ptr %env, i64 %v) {
entry:
  %t = call i64 @enif_make_int64(ptr %env, i64 %v)
  ret i64 %t
}

define i64 @enif_make_uint64(ptr %env, i64 %v) {
entry:
  %fits = icmp ule i64 %v, 576460752303423487
  br i1 %fits, label %sm, label %big
sm:
  %s = shl i64 %v, 4
  %t = or i64 %s, 15
  ret i64 %t
big:
  %proc = call ptr @nif_env_proc(ptr %env)
  %hp = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 72, ptr %hp ; (1 << 6) | 0x08 (TAG_HEADER_POS_BIG)
  %lp = getelementptr i64, ptr %hp, i64 1
  store i64 %v, ptr %lp
  %hi = ptrtoint ptr %hp to i64
  %bx = or i64 %hi, 2
  ret i64 %bx
}

define i64 @enif_make_double(ptr %env, double %v) {
entry:
  %proc = call ptr @nif_env_proc(ptr %env)
  %hp = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 88, ptr %hp ; (1 << 6) | 0x18 (TAG_HEADER_FLOAT)
  %fp = getelementptr i64, ptr %hp, i64 1
  %bits = bitcast double %v to i64
  store i64 %bits, ptr %fp
  %hi = ptrtoint ptr %hp to i64
  %bx = or i64 %hi, 2
  ret i64 %bx
}

define i64 @enif_make_atom_len(ptr %env, ptr %name, i64 %len) {
entry:
  %a = call i64 @atom_intern(ptr %name, i64 %len)
  ret i64 %a
}

define i64 @enif_make_atom(ptr %env, ptr %name) {
entry:
  %len = call i64 @nif_strlen(ptr %name)
  %a = call i64 @atom_intern(ptr %name, i64 %len)
  ret i64 %a
}

define i32 @enif_make_existing_atom(ptr %env, ptr %name, ptr %out_atom, i32 %enc) {
entry:
  %a = call i64 @enif_make_atom(ptr %env, ptr %name)
  store i64 %a, ptr %out_atom, align 8
  ret i32 1
}

define i64 @enif_make_tuple_from_array(ptr %env, ptr %arr, i32 %cnt) {
entry:
  %bad_e = icmp eq ptr %env, null
  %n = zext i32 %cnt to i64
  %too_big = icmp ugt i64 %n, 65536
  %need_a = icmp ugt i64 %n, 0
  %null_a = icmp eq ptr %arr, null
  %bad_a = and i1 %need_a, %null_a
  %b0 = or i1 %bad_e, %too_big
  %b1 = or i1 %b0, %bad_a
  br i1 %b1, label %ret_err, label %go
ret_err:
  ret i64 0
go:
  %proc = call ptr @nif_env_proc(ptr %env)
  %words = add i64 %n, 1
  %hp = call ptr @heap_alloc(ptr %proc, i64 %words)
  %hdr = shl i64 %n, 6 ; TAG_HEADER_ARITYVAL = 0
  store i64 %hdr, ptr %hp
  br label %loop
loop:
  %i = phi i64 [ 0, %go ], [ %ni, %body ]
  %c = icmp slt i64 %i, %n
  br i1 %c, label %body, label %done
body:
  %sp = getelementptr i64, ptr %arr, i64 %i
  %v  = load i64, ptr %sp
  %i1 = add i64 %i, 1
  %dp = getelementptr i64, ptr %hp, i64 %i1
  store i64 %v, ptr %dp
  %ni = add i64 %i, 1
  br label %loop
done:
  %hi = ptrtoint ptr %hp to i64
  %bx = or i64 %hi, 2
  ret i64 %bx
}

define i64 @enif_make_tuple1(ptr %env, i64 %e1) {
entry:
  %arr = alloca [1 x i64], align 8
  store i64 %e1, ptr %arr
  %t = call i64 @enif_make_tuple_from_array(ptr %env, ptr %arr, i32 1)
  ret i64 %t
}

define i64 @enif_make_tuple2(ptr %env, i64 %e1, i64 %e2) {
entry:
  %arr = alloca [2 x i64], align 8
  %p0 = getelementptr [2 x i64], ptr %arr, i64 0, i64 0
  %p1 = getelementptr [2 x i64], ptr %arr, i64 0, i64 1
  store i64 %e1, ptr %p0
  store i64 %e2, ptr %p1
  %t = call i64 @enif_make_tuple_from_array(ptr %env, ptr %arr, i32 2)
  ret i64 %t
}

define i64 @enif_make_tuple3(ptr %env, i64 %e1, i64 %e2, i64 %e3) {
entry:
  %arr = alloca [3 x i64], align 8
  %p0 = getelementptr [3 x i64], ptr %arr, i64 0, i64 0
  %p1 = getelementptr [3 x i64], ptr %arr, i64 0, i64 1
  %p2 = getelementptr [3 x i64], ptr %arr, i64 0, i64 2
  store i64 %e1, ptr %p0
  store i64 %e2, ptr %p1
  store i64 %e3, ptr %p2
  %t = call i64 @enif_make_tuple_from_array(ptr %env, ptr %arr, i32 3)
  ret i64 %t
}

define i64 @enif_make_tuple4(ptr %env, i64 %e1, i64 %e2, i64 %e3, i64 %e4) {
entry:
  %arr = alloca [4 x i64], align 8
  %p0 = getelementptr [4 x i64], ptr %arr, i64 0, i64 0
  %p1 = getelementptr [4 x i64], ptr %arr, i64 0, i64 1
  %p2 = getelementptr [4 x i64], ptr %arr, i64 0, i64 2
  %p3 = getelementptr [4 x i64], ptr %arr, i64 0, i64 3
  store i64 %e1, ptr %p0
  store i64 %e2, ptr %p1
  store i64 %e3, ptr %p2
  store i64 %e4, ptr %p3
  %t = call i64 @enif_make_tuple_from_array(ptr %env, ptr %arr, i32 4)
  ret i64 %t
}

define i64 @enif_make_tuple(ptr %env, i32 %cnt) {
entry:
  %proc = call ptr @nif_env_proc(ptr %env)
  %hp = call ptr @heap_alloc(ptr %proc, i64 1)
  store i64 0, ptr %hp ; 0-arity tuple {}
  %hi = ptrtoint ptr %hp to i64
  %bx = or i64 %hi, 2
  ret i64 %bx
}

define i64 @enif_make_list_cell(ptr %env, i64 %hd, i64 %tl) {
entry:
  %proc = call ptr @nif_env_proc(ptr %env)
  %hp = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 %hd, ptr %hp
  %p1 = getelementptr i64, ptr %hp, i64 1
  store i64 %tl, ptr %p1
  %hi = ptrtoint ptr %hp to i64
  %ls = or i64 %hi, 1 ; TAG_PRIMARY_LIST
  ret i64 %ls
}

define ptr @enif_make_new_binary(ptr %env, i64 %size, ptr %out_term) {
entry:
  %bad_e = icmp eq ptr %env, null
  %bad_o = icmp eq ptr %out_term, null
  %neg_s = icmp slt i64 %size, 0
  %big_s = icmp sgt i64 %size, 67108864 ; 64 MB cap
  %b0 = or i1 %bad_e, %bad_o
  %b1 = or i1 %neg_s, %big_s
  %bad = or i1 %b0, %b1
  br i1 %bad, label %ret_null, label %go
ret_null:
  ret ptr null
go:
  %proc = call ptr @nif_env_proc(ptr %env)
  %s7 = add i64 %size, 7
  %dwords = lshr i64 %s7, 3
  %arity = add i64 %dwords, 1
  %words = add i64 %arity, 1
  %hp = call ptr @heap_alloc(ptr %proc, i64 %words)
  %ar_sh = shl i64 %arity, 6
  %hdr = or i64 %ar_sh, 32 ; TAG_HEADER_HEAP_BITS (0x20)
  store i64 %hdr, ptr %hp
  %bits = shl i64 %size, 3
  %p1 = getelementptr i64, ptr %hp, i64 1
  store i64 %bits, ptr %p1
  %hi = ptrtoint ptr %hp to i64
  %bx = or i64 %hi, 2
  store i64 %bx, ptr %out_term, align 8
  %data = getelementptr i64, ptr %hp, i64 2
  ret ptr %data
}

define i64 @enif_make_badarg(ptr %env) {
entry:
  %proc = call ptr @nif_env_proc(ptr %env)
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %done, label %set_exc
set_exc:
  %p_cls = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %p_rsn = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %p_cls, align 8 ; error (0x0CB)
  store i64 331, ptr %p_rsn, align 8 ; badarg (0x14B)
  br label %done
done:
  ret i64 0
}

; =============================================================================
; Memory Allocator, Resource Objects & Private Data
; =============================================================================

define ptr @enif_alloc(i64 %size) {
entry:
  %neg = icmp slt i64 %size, 0
  %big = icmp sgt i64 %size, 1073741824 ; 1 GiB cap (prevents overflow)
  %bad_s = or i1 %neg, %big
  br i1 %bad_s, label %ret_null, label %go
go:
  %tot = add i64 %size, 16
  %p0  = add i64 %tot, 4095
  %pages = lshr i64 %p0, 12
  %raw = call ptr @hal_alloc_pages(i64 %pages, i64 0)
  %bad = icmp eq ptr %raw, null
  br i1 %bad, label %ret_null, label %ok
ret_null:
  ret ptr null
ok:
  %h0 = getelementptr %struct.NifAllocHdr, ptr %raw, i32 0, i32 0
  %h1 = getelementptr %struct.NifAllocHdr, ptr %raw, i32 0, i32 1
  store i64 %pages, ptr %h0, align 8
  store i64 1313424976, ptr %h1, align 8 ; "NIFP" magic
  %user = getelementptr i8, ptr %raw, i64 16
  ret ptr %user
}

define void @enif_free(ptr %p) {
entry:
  %is_null = icmp eq ptr %p, null
  br i1 %is_null, label %done, label %do_free
do_free:
  %raw = getelementptr i8, ptr %p, i64 -16
  %h0  = getelementptr %struct.NifAllocHdr, ptr %raw, i32 0, i32 0
  %h1  = getelementptr %struct.NifAllocHdr, ptr %raw, i32 0, i32 1
  %magic = load i64, ptr %h1, align 8
  %valid = icmp eq i64 %magic, 1313424976
  br i1 %valid, label %free_pages, label %done
free_pages:
  %pages = load i64, ptr %h0, align 8
  store i64 0, ptr %h1, align 8
  call void @hal_free_pages(ptr %raw, i64 %pages)
  br label %done
done:
  ret void
}

define ptr @enif_open_resource_type(ptr %env, ptr %mod_str, ptr %name_str,
                                    ptr %dtor, i32 %flags, ptr %tried) {
entry:
  %has_tr = icmp ne ptr %tried, null
  br i1 %has_tr, label %set_tr, label %alloc_rt
set_tr:
  store i32 1, ptr %tried, align 4 ; ERL_NIF_RT_CREATE
  br label %alloc_rt
alloc_rt:
  %idx = atomicrmw add ptr @g_res_count, i64 1 acq_rel
  %room = icmp slt i64 %idx, 64
  br i1 %room, label %init_rt, label %ret_null
ret_null:
  ret ptr null
init_rt:
  %rt = getelementptr [64 x %struct.NifResType], ptr @g_res_types, i64 0, i64 %idx
  %p0 = getelementptr %struct.NifResType, ptr %rt, i32 0, i32 0
  %p1 = getelementptr %struct.NifResType, ptr %rt, i32 0, i32 1
  store ptr %dtor, ptr %p0, align 8
  store i64 1313425748, ptr %p1, align 8 ; "NIRT" magic
  ret ptr %rt
}

define ptr @enif_alloc_resource(ptr %rtype, i64 %size) {
entry:
  %null_r = icmp eq ptr %rtype, null
  %neg_s  = icmp slt i64 %size, 0
  %big_s  = icmp sgt i64 %size, 1073741824
  %b0 = or i1 %null_r, %neg_s
  %b1 = or i1 %b0, %big_s
  br i1 %b1, label %ret_null, label %chk_magic
chk_magic:
  %mp = getelementptr %struct.NifResType, ptr %rtype, i32 0, i32 1
  %mv = load i64, ptr %mp, align 8
  %m_ok = icmp eq i64 %mv, 1313425748 ; "NIRT"
  br i1 %m_ok, label %do_alloc, label %ret_null
do_alloc:
  %tot = add i64 %size, 32
  %p0  = add i64 %tot, 4095
  %pages = lshr i64 %p0, 12
  %raw = call ptr @hal_alloc_pages(i64 %pages, i64 0)
  %bad = icmp eq ptr %raw, null
  br i1 %bad, label %ret_null, label %ok
ret_null:
  ret ptr null
ok:
  %h0 = getelementptr %struct.NifResHdr, ptr %raw, i32 0, i32 0
  %h1 = getelementptr %struct.NifResHdr, ptr %raw, i32 0, i32 1
  %h2 = getelementptr %struct.NifResHdr, ptr %raw, i32 0, i32 2
  %h3 = getelementptr %struct.NifResHdr, ptr %raw, i32 0, i32 3
  store ptr %rtype,      ptr %h0, align 8
  store i64 1,           ptr %h1, align 8
  store i64 %pages,      ptr %h2, align 8
  store i64 1313425746,  ptr %h3, align 8 ; "NIRR" magic
  %obj = getelementptr i8, ptr %raw, i64 32
  ret ptr %obj
}

define i64 @enif_make_resource(ptr %env, ptr %obj) {
entry:
  %null_e = icmp eq ptr %env, null
  %null_o = icmp eq ptr %obj, null
  %bad = or i1 %null_e, %null_o
  br i1 %bad, label %ret0, label %go
ret0:
  ret i64 0
go:
  %raw = getelementptr i8, ptr %obj, i64 -32
  %h1  = getelementptr %struct.NifResHdr, ptr %raw, i32 0, i32 1
  atomicrmw add ptr %h1, i64 1 acq_rel
  %proc = call ptr @nif_env_proc(ptr %env)
  %hp = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 80, ptr %hp ; (1 << 6) | 0x10 (TAG_HEADER_REF)
  %p1 = getelementptr i64, ptr %hp, i64 1
  %oi = ptrtoint ptr %obj to i64
  store i64 %oi, ptr %p1, align 8
  %hi = ptrtoint ptr %hp to i64
  %bx = or i64 %hi, 2
  ret i64 %bx
}

define i32 @enif_get_resource(ptr %env, i64 %term, ptr %rtype, ptr %out_obj) {
entry:
  %null_r = icmp eq ptr %rtype, null
  %null_o = icmp eq ptr %out_obj, null
  %t2 = and i64 %term, 3
  %not_box = icmp ne i64 %t2, 2
  %b0 = or i1 %null_r, %null_o
  %b1 = or i1 %b0, %not_box
  br i1 %b1, label %no, label %chk_hdr
chk_hdr:
  %raw_t = sub i64 %term, 2
  %p = inttoptr i64 %raw_t to ptr
  %hdr = load i64, ptr %p
  %sub = and i64 %hdr, 63
  %is_ref = icmp eq i64 %sub, 16 ; TAG_HEADER_REF (0x10)
  br i1 %is_ref, label %chk_obj, label %no
chk_obj:
  %p1 = getelementptr i64, ptr %p, i64 1
  %oi = load i64, ptr %p1, align 8
  %nz = icmp ne i64 %oi, 0
  br i1 %nz, label %chk_rt, label %no
chk_rt:
  %obj = inttoptr i64 %oi to ptr
  %rh  = getelementptr i8, ptr %obj, i64 -32
  %h0  = getelementptr %struct.NifResHdr, ptr %rh, i32 0, i32 0
  %h3  = getelementptr %struct.NifResHdr, ptr %rh, i32 0, i32 3
  %magic = load i64, ptr %h3, align 8
  %m_ok  = icmp eq i64 %magic, 1313425746
  %rt    = load ptr, ptr %h0, align 8
  %r_ok  = icmp eq ptr %rt, %rtype
  %all   = and i1 %m_ok, %r_ok
  br i1 %all, label %yes, label %no
yes:
  store ptr %obj, ptr %out_obj, align 8
  ret i32 1
no:
  ret i32 0
}

define void @enif_release_resource(ptr %obj) {
entry:
  %is_null = icmp eq ptr %obj, null
  br i1 %is_null, label %done, label %chk_magic
chk_magic:
  %raw = getelementptr i8, ptr %obj, i64 -32
  %h0  = getelementptr %struct.NifResHdr, ptr %raw, i32 0, i32 0
  %h1  = getelementptr %struct.NifResHdr, ptr %raw, i32 0, i32 1
  %h2  = getelementptr %struct.NifResHdr, ptr %raw, i32 0, i32 2
  %h3  = getelementptr %struct.NifResHdr, ptr %raw, i32 0, i32 3
  %magic = load atomic i64, ptr %h3 acquire, align 8
  %m_ok = icmp eq i64 %magic, 1313425746
  br i1 %m_ok, label %cas_loop, label %done
cas_loop:
  %cur = load atomic i64, ptr %h1 acquire, align 8
  %gt0 = icmp sgt i64 %cur, 0
  br i1 %gt0, label %try_dec, label %done
try_dec:
  %nxt = sub i64 %cur, 1
  %res = cmpxchg ptr %h1, i64 %cur, i64 %nxt acq_rel acquire
  %ok  = extractvalue { i64, i1 } %res, 1
  br i1 %ok, label %dec_ok, label %cas_loop
dec_ok:
  %is_last = icmp eq i64 %nxt, 0
  br i1 %is_last, label %destroy, label %done
destroy:
  %rt   = load ptr, ptr %h0, align 8
  %pdt  = getelementptr %struct.NifResType, ptr %rt, i32 0, i32 0
  %dtor = load ptr, ptr %pdt, align 8
  %has_d = icmp ne ptr %dtor, null
  br i1 %has_d, label %call_dtor, label %free_res
call_dtor:
  call void %dtor(ptr null, ptr %obj)
  br label %free_res
free_res:
  %pages = load i64, ptr %h2, align 8
  store atomic i64 0, ptr %h3 release, align 8
  call void @hal_free_pages(ptr %raw, i64 %pages)
  br label %done
done:
  ret void
}

define ptr @enif_priv_data(ptr %env) {
entry:
  %is_null = icmp eq ptr %env, null
  br i1 %is_null, label %ret_null, label %get
ret_null:
  ret ptr null
get:
  %p1 = getelementptr %struct.ErlNifEnv, ptr %env, i32 0, i32 1
  %v  = load ptr, ptr %p1, align 8
  ret ptr %v
}
