; =============================================================================
; ir/core/sys_bifs.ll — File I/O BIFs, ETF Encoder (term_to_binary/1),
;                       and Pure LLVM IR SHA-1 (crypto:hash/2)
; Pure LLVM 23 IR (opaque pointers, target-independent)
; Adheres strictly to docs/ABI.md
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

; External HAL File I/O & Memory
declare ptr  @hal_alloc_pages(i64, i64)
declare void @hal_free_pages(ptr, i64)
declare i32  @hal_file_open(ptr, i64, i32)
declare void @hal_file_close(i32)
declare i64  @hal_file_pread(i32, ptr, i64, i64)
declare i64  @hal_file_pwrite(i32, ptr, i64, i64)
declare i64  @hal_file_size(i32)
declare i32  @hal_file_sync(i32)
declare i32  @hal_file_delete(ptr, i64)

; External Core Helpers
declare ptr  @heap_alloc(ptr, i64)
declare ptr  @atom_name(i64, ptr)
declare i64  @atom_intern(ptr, i64)
declare void @xbeam_memcpy(ptr, ptr, i64)
declare void @xbeam_memset(ptr, i8, i64)
declare i64  @xbeam_memcmp(ptr, ptr, i64)

; String constants
@.sf_open   = private unnamed_addr constant [4 x i8]  c"open"
@.sf_close  = private unnamed_addr constant [5 x i8]  c"close"
@.sf_pread  = private unnamed_addr constant [5 x i8]  c"pread"
@.sf_pwrite = private unnamed_addr constant [6 x i8]  c"pwrite"
@.sf_sync   = private unnamed_addr constant [4 x i8]  c"sync"
@.sf_delete = private unnamed_addr constant [6 x i8]  c"delete"
@.sf_rfile  = private unnamed_addr constant [9 x i8]  c"read_file"
@.sf_wfile  = private unnamed_addr constant [10 x i8] c"write_file"
@.sf_pos    = private unnamed_addr constant [8 x i8]  c"position"
@.sf_read   = private unnamed_addr constant [4 x i8]  c"read"
@.sf_write  = private unnamed_addr constant [5 x i8]  c"write"
@.sf_append = private unnamed_addr constant [6 x i8]  c"append"
@.sf_eof    = private unnamed_addr constant [3 x i8]  c"eof"
@.sf_enoent = private unnamed_addr constant [6 x i8]  c"enoent"
@.sf_eio    = private unnamed_addr constant [3 x i8]  c"eio"
@.sf_nne    = private unnamed_addr constant [20 x i8] c"native_name_encoding"
@.sf_utf8   = private unnamed_addr constant [4 x i8]  c"utf8"
@.sf_gcwd   = private unnamed_addr constant [7 x i8]  c"get_cwd"
@.sf_tmp    = private unnamed_addr constant [4 x i8]  c"/tmp"
@.su_c2b    = private unnamed_addr constant [20 x i8] c"characters_to_binary"
@.su_c2l    = private unnamed_addr constant [18 x i8] c"characters_to_list"
@.sz_comp   = private unnamed_addr constant [8 x i8]  c"compress"
@.so_getenv = private unnamed_addr constant [6 x i8]  c"getenv"
@.so_type   = private unnamed_addr constant [4 x i8]  c"type"
@.so_unix   = private unnamed_addr constant [4 x i8]  c"unix"
@.so_darwin = private unnamed_addr constant [6 x i8]  c"darwin"
@.si_getarg = private unnamed_addr constant [13 x i8] c"get_arguments"

@.sc_hash   = private unnamed_addr constant [4 x i8]  c"hash"
@.sc_sha    = private unnamed_addr constant [3 x i8]  c"sha"
@.sb_enc    = private unnamed_addr constant [6 x i8]  c"encode"
@.sb_dec    = private unnamed_addr constant [6 x i8]  c"decode"
@.sb_alpha  = private unnamed_addr constant [64 x i8] c"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

; =============================================================================
; Shared Internal Helpers
; =============================================================================

define internal i1 @sys_streq(ptr %p, i64 %len, ptr %cp, i64 %clen) {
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

define internal i64 @sys_tuple2(ptr %proc, i64 %a, i64 %b) {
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

define internal i64 @sys_make_bin(ptr %proc, ptr %data, i64 %nbytes) {
entry:
  %dw0 = add i64 %nbytes, 7
  %dw  = lshr i64 %dw0, 3
  %tot = add i64 %dw, 2
  %obj = call ptr @heap_alloc(ptr %proc, i64 %tot)
  %har = add i64 %dw, 1
  %hsh = shl i64 %har, 6
  %hdr = or i64 %hsh, 32 ; SUBTAG_BINARY = 32
  store i64 %hdr, ptr %obj, align 8
  %nbits = shl i64 %nbytes, 3
  %bp = getelementptr i64, ptr %obj, i64 1
  store i64 %nbits, ptr %bp, align 8
  %has = icmp sgt i64 %nbytes, 0
  br i1 %has, label %cp, label %done
cp:
  %dst = getelementptr i64, ptr %obj, i64 2
  call void @xbeam_memcpy(ptr %dst, ptr %data, i64 %nbytes)
  br label %done
done:
  %oi = ptrtoint ptr %obj to i64
  %t = or i64 %oi, 2
  ret i64 %t
}

; Atomically allocate {ok, Bin} in a single heap_alloc so GC cannot invalidate Bin
define internal i64 @sys_ok_bin(ptr %proc, ptr %data, i64 %nbytes) {
entry:
  %dw0 = add i64 %nbytes, 7
  %dw  = lshr i64 %dw0, 3
  %tot = add i64 %dw, 2
  %tot3 = add i64 %tot, 3
  %obj = call ptr @heap_alloc(ptr %proc, i64 %tot3)
  %har = add i64 %dw, 1
  %hsh = shl i64 %har, 6
  %hdr = or i64 %hsh, 32 ; SUBTAG_BINARY = 32
  store i64 %hdr, ptr %obj, align 8
  %nbits = shl i64 %nbytes, 3
  %bp = getelementptr i64, ptr %obj, i64 1
  store i64 %nbits, ptr %bp, align 8
  %has = icmp sgt i64 %nbytes, 0
  br i1 %has, label %cp, label %mk_tup
cp:
  %dst = getelementptr i64, ptr %obj, i64 2
  call void @xbeam_memcpy(ptr %dst, ptr %data, i64 %nbytes)
  br label %mk_tup
mk_tup:
  %bi = ptrtoint ptr %obj to i64
  %bt = or i64 %bi, 2
  %tup = getelementptr i64, ptr %obj, i64 %tot
  store i64 128, ptr %tup, align 8
  %tp1 = getelementptr i64, ptr %tup, i64 1
  %tp2 = getelementptr i64, ptr %tup, i64 2
  store i64 139, ptr %tp1, align 8 ; ok
  store i64 %bt, ptr %tp2, align 8
  %ti = ptrtoint ptr %tup to i64
  %tt = or i64 %ti, 2
  ret i64 %tt
}

; Compute exact byte length of an iodata term (binary, small-int byte, or nested list)
define internal i64 @sys_iolist_size(i64 %term) {
entry:
  %is_nil = icmp eq i64 %term, 59
  br i1 %is_nil, label %ret0, label %chk_sm
chk_sm:
  %im = and i64 %term, 15
  %is_sm = icmp eq i64 %im, 15
  br i1 %is_sm, label %ret1, label %chk_pt
ret0:
  ret i64 0
ret1:
  ret i64 1
chk_pt:
  %pt = and i64 %term, 3
  %is_l = icmp eq i64 %pt, 1
  br i1 %is_l, label %do_list, label %chk_box
do_list:
  br label %lloop
lloop:
  %c = phi i64 [ %term, %do_list ], [ %tl, %lstep ]
  %acc = phi i64 [ 0, %do_list ], [ %acc1, %lstep ]
  %cpt = and i64 %c, 3
  %cisl = icmp eq i64 %cpt, 1
  br i1 %cisl, label %lstep, label %ltail
lstep:
  %la = and i64 %c, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %hs = call i64 @sys_iolist_size(i64 %hd)
  %acc1 = add i64 %acc, %hs
  br label %lloop
ltail:
  %tnil = icmp eq i64 %c, 59
  br i1 %tnil, label %ldone, label %ltail_add
ltail_add:
  %ts = call i64 @sys_iolist_size(i64 %c)
  %acc2 = add i64 %acc, %ts
  ret i64 %acc2
ldone:
  ret i64 %acc
chk_box:
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %do_box, label %ret0
do_box:
  %ba = and i64 %term, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %sub = and i64 %hdr, 63
  %is_bin = icmp eq i64 %sub, 32
  br i1 %is_bin, label %do_bin, label %ret0
do_bin:
  %bitp = getelementptr i64, ptr %bp, i64 1
  %bits = load i64, ptr %bitp, align 8
  %bytes = lshr i64 %bits, 3
  ret i64 %bytes
}

; Flatten iodata into buf[0..cap), advancing *pos_p
define internal void @sys_iolist_flatten(i64 %term, ptr %buf, ptr %pos_p, i64 %cap) {
entry:
  %is_nil = icmp eq i64 %term, 59
  br i1 %is_nil, label %done, label %chk_sm
chk_sm:
  %im = and i64 %term, 15
  %is_sm = icmp eq i64 %im, 15
  br i1 %is_sm, label %do_byte, label %chk_pt
do_byte:
  %p0 = load i64, ptr %pos_p, align 8
  %ok0 = icmp slt i64 %p0, %cap
  br i1 %ok0, label %w_byte, label %done
w_byte:
  %bv = ashr i64 %term, 4
  %b8 = trunc i64 %bv to i8
  %dp = getelementptr i8, ptr %buf, i64 %p0
  store i8 %b8, ptr %dp, align 1
  %p1 = add i64 %p0, 1
  store i64 %p1, ptr %pos_p, align 8
  ret void
chk_pt:
  %pt = and i64 %term, 3
  %is_l = icmp eq i64 %pt, 1
  br i1 %is_l, label %do_list, label %chk_box
do_list:
  br label %lloop
lloop:
  %c = phi i64 [ %term, %do_list ], [ %tl, %lstep ]
  %cpt = and i64 %c, 3
  %cisl = icmp eq i64 %cpt, 1
  br i1 %cisl, label %lstep, label %ltail
lstep:
  %la = and i64 %c, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  call void @sys_iolist_flatten(i64 %hd, ptr %buf, ptr %pos_p, i64 %cap)
  br label %lloop
ltail:
  %tnil = icmp eq i64 %c, 59
  br i1 %tnil, label %done, label %ltail_do
ltail_do:
  call void @sys_iolist_flatten(i64 %c, ptr %buf, ptr %pos_p, i64 %cap)
  ret void
chk_box:
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %do_box, label %done
do_box:
  %ba = and i64 %term, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %sub = and i64 %hdr, 63
  %is_bin = icmp eq i64 %sub, 32
  br i1 %is_bin, label %do_bin, label %done
do_bin:
  %bitp = getelementptr i64, ptr %bp, i64 1
  %bits = load i64, ptr %bitp, align 8
  %nb = lshr i64 %bits, 3
  %bp0 = load i64, ptr %pos_p, align 8
  %rem = sub i64 %cap, %bp0
  %too_big = icmp sgt i64 %nb, %rem
  %cpn = select i1 %too_big, i64 %rem, i64 %nb
  %pos_ok = icmp sgt i64 %cpn, 0
  br i1 %pos_ok, label %cp_bin, label %done
cp_bin:
  %src = getelementptr i64, ptr %bp, i64 2
  %dst = getelementptr i8, ptr %buf, i64 %bp0
  call void @xbeam_memcpy(ptr %dst, ptr %src, i64 %cpn)
  %bp1 = add i64 %bp0, %cpn
  store i64 %bp1, ptr %pos_p, align 8
  ret void
done:
  ret void
}

; =============================================================================
; Module: file (@file_dispatch)
; =============================================================================

define i64 @file_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %a2 = load i64, ptr %x2p, align 8

  %flen_s = alloca i64, align 8
  %path_buf = alloca [1024 x i8], align 8
  %path_pos = alloca i64, align 8
  %mlen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8

  %is_open = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_open, i64 4)
  br i1 %is_open, label %f_open, label %c_close

f_open:
  store i64 0, ptr %path_pos, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %path_buf, ptr %path_pos, i64 1020)
  %plen = load i64, ptr %path_pos, align 8
  ; Parse Modes list in %a1: track has_r, has_w, has_a
  br label %om_loop
om_loop:
  %omc = phi i64 [ %a1, %f_open ], [ %om_tl, %om_next ]
  %has_r = phi i32 [ 0, %f_open ], [ %hr1, %om_next ]
  %has_w = phi i32 [ 0, %f_open ], [ %hw1, %om_next ]
  %has_a = phi i32 [ 0, %f_open ], [ %ha1, %om_next ]
  %om_pt = and i64 %omc, 3
  %om_isl = icmp eq i64 %om_pt, 1
  br i1 %om_isl, label %om_step, label %om_done
om_step:
  %om_la = and i64 %omc, -4
  %om_lp = inttoptr i64 %om_la to ptr
  %om_hd = load i64, ptr %om_lp, align 8
  %om_tlp = getelementptr i64, ptr %om_lp, i64 1
  %om_tl = load i64, ptr %om_tlp, align 8
  %om_ht = and i64 %om_hd, 63
  %om_isa = icmp eq i64 %om_ht, 11
  br i1 %om_isa, label %om_atom, label %om_next
om_atom:
  %mn = call ptr @atom_name(i64 %om_hd, ptr %mlen_s)
  %ml = load i64, ptr %mlen_s, align 8
  %mr = call i1 @sys_streq(ptr %mn, i64 %ml, ptr @.sf_read, i64 4)
  %mw = call i1 @sys_streq(ptr %mn, i64 %ml, ptr @.sf_write, i64 5)
  %ma = call i1 @sys_streq(ptr %mn, i64 %ml, ptr @.sf_append, i64 6)
  %hr_a = select i1 %mr, i32 1, i32 %has_r
  %hw_a = select i1 %mw, i32 1, i32 %has_w
  %ha_a = select i1 %ma, i32 1, i32 %has_a
  br label %om_next
om_next:
  %hr1 = phi i32 [ %has_r, %om_step ], [ %hr_a, %om_atom ]
  %hw1 = phi i32 [ %has_w, %om_step ], [ %hw_a, %om_atom ]
  %ha1 = phi i32 [ %has_a, %om_step ], [ %ha_a, %om_atom ]
  br label %om_loop
om_done:
  ; Build HAL flags: bit0=read(1), bit1=write(2), bit2=create(4), bit3=trunc(8), bit4=append(16)
  %f_r  = select i1 false, i32 0, i32 %has_r
  %hw_nz = icmp ne i32 %has_w, 0
  %ha_nz = icmp ne i32 %has_a, 0
  %hr_nz = icmp ne i32 %has_r, 0
  %any_w = or i1 %hw_nz, %ha_nz
  %f_w   = select i1 %any_w, i32 6, i32 0 ; write(2) | create(4)
  %only_w = and i1 %hw_nz, true
  %no_r = icmp eq i32 %has_r, 0
  %no_a = icmp eq i32 %has_a, 0
  %do_tr1 = and i1 %only_w, %no_r
  %do_tr  = and i1 %do_tr1, %no_a
  %f_tr  = select i1 %do_tr, i32 8, i32 0
  %f_ap  = select i1 %ha_nz, i32 16, i32 0
  %f01 = or i32 %f_r, %f_w
  %f23 = or i32 %f_tr, %f_ap
  %f_raw = or i32 %f01, %f23
  %f_zero = icmp eq i32 %f_raw, 0
  %flags = select i1 %f_zero, i32 1, i32 %f_raw
  %fd = call i32 @hal_file_open(ptr %path_buf, i64 %plen, i32 %flags)
  %fd_ok = icmp sge i32 %fd, 0
  br i1 %fd_ok, label %f_open_ok, label %err_enoent
f_open_ok:
  %fd64 = sext i32 %fd to i64
  %fd_sh = shl i64 %fd64, 4
  %fd_t = or i64 %fd_sh, 15
  %ok_t = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %fd_t)
  ret i64 %ok_t

c_close:
  %is_close = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_close, i64 5)
  br i1 %is_close, label %f_close, label %c_pread
f_close:
  %cl_fd64 = ashr i64 %a0, 4
  %cl_fd32 = trunc i64 %cl_fd64 to i32
  call void @hal_file_close(i32 %cl_fd32)
  ret i64 139 ; ok

c_pread:
  %is_pread = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_pread, i64 5)
  br i1 %is_pread, label %f_pread, label %c_pwrite
f_pread:
  %pr_t0 = and i64 %a0, 15
  %pr_t1 = and i64 %a1, 15
  %pr_t2 = and i64 %a2, 15
  %pr_i0 = icmp eq i64 %pr_t0, 15
  %pr_i1 = icmp eq i64 %pr_t1, 15
  %pr_i2 = icmp eq i64 %pr_t2, 15
  %pr_i01 = and i1 %pr_i0, %pr_i1
  %pr_iok = and i1 %pr_i01, %pr_i2
  br i1 %pr_iok, label %f_pread_vals, label %f_badarg
f_pread_vals:
  %pr_fd64 = ashr i64 %a0, 4
  %pr_fd32 = trunc i64 %pr_fd64 to i32
  %pr_off  = ashr i64 %a1, 4
  %pr_len  = ashr i64 %a2, 4
  %pr_neg_o = icmp slt i64 %pr_off, 0
  %pr_neg_l = icmp slt i64 %pr_len, 0
  %pr_neg = or i1 %pr_neg_o, %pr_neg_l
  br i1 %pr_neg, label %f_badarg, label %f_pread_chk0
f_pread_chk0:
  %pr_eq0 = icmp eq i64 %pr_len, 0
  br i1 %pr_eq0, label %f_pread_empty, label %f_pread_alloc
f_pread_empty:
  %et = call i64 @sys_ok_bin(ptr %proc, ptr %path_buf, i64 0)
  ret i64 %et
f_pread_alloc:
  %pr_pg0 = add i64 %pr_len, 4095
  %pr_pgs = lshr i64 %pr_pg0, 12
  %pr_buf = call ptr @hal_alloc_pages(i64 %pr_pgs, i64 0)
  %pr_n = call i64 @hal_file_pread(i32 %pr_fd32, ptr %pr_buf, i64 %pr_len, i64 %pr_off)
  %pr_eof = icmp eq i64 %pr_n, 0
  br i1 %pr_eof, label %f_pread_eof, label %f_pread_chk
f_pread_eof:
  call void @hal_free_pages(ptr %pr_buf, i64 %pr_pgs)
  %eof_a = call i64 @atom_intern(ptr @.sf_eof, i64 3)
  ret i64 %eof_a
f_pread_chk:
  %pr_ok = icmp sgt i64 %pr_n, 0
  br i1 %pr_ok, label %f_pread_ok, label %f_pread_err
f_pread_ok:
  %pr_res = call i64 @sys_ok_bin(ptr %proc, ptr %pr_buf, i64 %pr_n)
  call void @hal_free_pages(ptr %pr_buf, i64 %pr_pgs)
  ret i64 %pr_res
f_pread_err:
  call void @hal_free_pages(ptr %pr_buf, i64 %pr_pgs)
  br label %err_eio

c_pwrite:
  %is_pwrite = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_pwrite, i64 6)
  br i1 %is_pwrite, label %f_pwrite, label %c_sync
f_pwrite:
  %pw_t0 = and i64 %a0, 15
  %pw_t1 = and i64 %a1, 15
  %pw_i0 = icmp eq i64 %pw_t0, 15
  %pw_i1 = icmp eq i64 %pw_t1, 15
  %pw_iok = and i1 %pw_i0, %pw_i1
  br i1 %pw_iok, label %f_pwrite_vals, label %f_badarg
f_pwrite_vals:
  %pw_fd64 = ashr i64 %a0, 4
  %pw_fd32 = trunc i64 %pw_fd64 to i32
  %pw_off  = ashr i64 %a1, 4
  %pw_neg = icmp slt i64 %pw_off, 0
  br i1 %pw_neg, label %f_badarg, label %f_pwrite_sz
f_pwrite_sz:
  %pw_sz   = call i64 @sys_iolist_size(i64 %a2)
  %pw_z    = icmp sle i64 %pw_sz, 0
  br i1 %pw_z, label %ret_ok, label %f_pwrite_do
f_pwrite_do:
  %pw_pg0 = add i64 %pw_sz, 4095
  %pw_pgs = lshr i64 %pw_pg0, 12
  %pw_buf = call ptr @hal_alloc_pages(i64 %pw_pgs, i64 0)
  store i64 0, ptr %path_pos, align 8
  call void @sys_iolist_flatten(i64 %a2, ptr %pw_buf, ptr %path_pos, i64 %pw_sz)
  %pw_w = load i64, ptr %path_pos, align 8
  br label %pw_loop
pw_loop:
  %pw_sent = phi i64 [ 0, %f_pwrite_do ], [ %pw_sent1, %pw_step ]
  %pw_rem = sub i64 %pw_w, %pw_sent
  %pw_more = icmp sgt i64 %pw_rem, 0
  br i1 %pw_more, label %pw_step, label %pw_done_ok
pw_step:
  %pw_ptr = getelementptr i8, ptr %pw_buf, i64 %pw_sent
  %pw_cur_off = add i64 %pw_off, %pw_sent
  %pw_rc = call i64 @hal_file_pwrite(i32 %pw_fd32, ptr %pw_ptr, i64 %pw_rem, i64 %pw_cur_off)
  %pw_gok = icmp sgt i64 %pw_rc, 0
  %pw_sent1 = add i64 %pw_sent, %pw_rc
  br i1 %pw_gok, label %pw_loop, label %pw_done_err
pw_done_ok:
  call void @hal_free_pages(ptr %pw_buf, i64 %pw_pgs)
  br label %ret_ok
pw_done_err:
  call void @hal_free_pages(ptr %pw_buf, i64 %pw_pgs)
  br label %err_eio

c_sync:
  %is_sync = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_sync, i64 4)
  br i1 %is_sync, label %f_sync, label %c_delete
f_sync:
  %sy_fd64 = ashr i64 %a0, 4
  %sy_fd32 = trunc i64 %sy_fd64 to i32
  %sy_rc = call i32 @hal_file_sync(i32 %sy_fd32)
  %sy_ok = icmp sge i32 %sy_rc, 0
  br i1 %sy_ok, label %ret_ok, label %err_eio

c_delete:
  %is_del = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_delete, i64 6)
  br i1 %is_del, label %f_delete, label %c_rfile
f_delete:
  store i64 0, ptr %path_pos, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %path_buf, ptr %path_pos, i64 1020)
  %dlen = load i64, ptr %path_pos, align 8
  %drc = call i32 @hal_file_delete(ptr %path_buf, i64 %dlen)
  %dok = icmp eq i32 %drc, 0
  br i1 %dok, label %ret_ok, label %err_enoent

c_rfile:
  %is_rf = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_rfile, i64 9)
  br i1 %is_rf, label %f_rfile, label %c_wfile
f_rfile:
  store i64 0, ptr %path_pos, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %path_buf, ptr %path_pos, i64 1020)
  %rflen = load i64, ptr %path_pos, align 8
  %rfd = call i32 @hal_file_open(ptr %path_buf, i64 %rflen, i32 1)
  %rfd_ok = icmp sge i32 %rfd, 0
  br i1 %rfd_ok, label %f_rf_sz, label %err_enoent
f_rf_sz:
  %rfsz = call i64 @hal_file_size(i32 %rfd)
  %rfsz_neg = icmp slt i64 %rfsz, 0
  br i1 %rfsz_neg, label %f_rf_err_cl, label %f_rf_chk0
f_rf_err_cl:
  call void @hal_file_close(i32 %rfd)
  br label %err_eio
f_rf_chk0:
  %rfsz_0 = icmp eq i64 %rfsz, 0
  br i1 %rfsz_0, label %f_rf_empty, label %f_rf_read
f_rf_empty:
  call void @hal_file_close(i32 %rfd)
  %rf_et = call i64 @sys_ok_bin(ptr %proc, ptr %path_buf, i64 0)
  ret i64 %rf_et
f_rf_read:
  %rf_pg0 = add i64 %rfsz, 4095
  %rf_pgs = lshr i64 %rf_pg0, 12
  %rf_buf = call ptr @hal_alloc_pages(i64 %rf_pgs, i64 0)
  br label %rf_loop
rf_loop:
  %rf_off = phi i64 [ 0, %f_rf_read ], [ %rf_off1, %rf_step ]
  %rf_rem = sub i64 %rfsz, %rf_off
  %rf_more = icmp sgt i64 %rf_rem, 0
  br i1 %rf_more, label %rf_step, label %rf_done
rf_step:
  %rf_dst = getelementptr i8, ptr %rf_buf, i64 %rf_off
  %rf_got = call i64 @hal_file_pread(i32 %rfd, ptr %rf_dst, i64 %rf_rem, i64 %rf_off)
  %rf_gok = icmp sgt i64 %rf_got, 0
  %rf_off1 = add i64 %rf_off, %rf_got
  br i1 %rf_gok, label %rf_loop, label %rf_done
rf_done:
  call void @hal_file_close(i32 %rfd)
  %rf_res = call i64 @sys_ok_bin(ptr %proc, ptr %rf_buf, i64 %rf_off)
  call void @hal_free_pages(ptr %rf_buf, i64 %rf_pgs)
  ret i64 %rf_res

c_wfile:
  %is_wf = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_wfile, i64 10)
  br i1 %is_wf, label %f_wfile, label %c_pos
f_wfile:
  store i64 0, ptr %path_pos, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %path_buf, ptr %path_pos, i64 1020)
  %wflen = load i64, ptr %path_pos, align 8
  %wfd = call i32 @hal_file_open(ptr %path_buf, i64 %wflen, i32 14) ; write|create|trunc
  %wfd_ok = icmp sge i32 %wfd, 0
  br i1 %wfd_ok, label %f_wf_sz, label %err_eio
f_wf_sz:
  %wfsz = call i64 @sys_iolist_size(i64 %a1)
  %wf_z = icmp sle i64 %wfsz, 0
  br i1 %wf_z, label %f_wf_close_ok, label %f_wf_write
f_wf_close_ok:
  call void @hal_file_close(i32 %wfd)
  ret i64 139
f_wf_write:
  %wf_pg0 = add i64 %wfsz, 4095
  %wf_pgs = lshr i64 %wf_pg0, 12
  %wf_buf = call ptr @hal_alloc_pages(i64 %wf_pgs, i64 0)
  store i64 0, ptr %path_pos, align 8
  call void @sys_iolist_flatten(i64 %a1, ptr %wf_buf, ptr %path_pos, i64 %wfsz)
  %wf_w = load i64, ptr %path_pos, align 8
  br label %wf_loop
wf_loop:
  %wf_sent = phi i64 [ 0, %f_wf_write ], [ %wf_sent1, %wf_step ]
  %wf_rem = sub i64 %wf_w, %wf_sent
  %wf_more = icmp sgt i64 %wf_rem, 0
  br i1 %wf_more, label %wf_step, label %wf_done_ok
wf_step:
  %wf_ptr = getelementptr i8, ptr %wf_buf, i64 %wf_sent
  %wf_rc = call i64 @hal_file_pwrite(i32 %wfd, ptr %wf_ptr, i64 %wf_rem, i64 %wf_sent)
  %wf_gok = icmp sgt i64 %wf_rc, 0
  %wf_sent1 = add i64 %wf_sent, %wf_rc
  br i1 %wf_gok, label %wf_loop, label %wf_done_err
wf_done_ok:
  call void @hal_free_pages(ptr %wf_buf, i64 %wf_pgs)
  call void @hal_file_close(i32 %wfd)
  br label %ret_ok
wf_done_err:
  call void @hal_free_pages(ptr %wf_buf, i64 %wf_pgs)
  call void @hal_file_close(i32 %wfd)
  br label %err_eio

c_pos:
  %is_pos = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_pos, i64 8)
  br i1 %is_pos, label %f_pos, label %c_nne
c_nne:
  %is_nne = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_nne, i64 20)
  br i1 %is_nne, label %f_nne, label %c_gcwd
f_nne:
  %utf8_a = call i64 @atom_intern(ptr @.sf_utf8, i64 4)
  ret i64 %utf8_a
c_gcwd:
  %is_gcwd = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_gcwd, i64 7)
  br i1 %is_gcwd, label %f_gcwd, label %err_eio
f_gcwd:
  ; Return {ok, "/tmp"}
  %cw_l = call i64 @sys_bytes_to_list(ptr %proc, ptr @.sf_tmp, i64 4)
  %cw_t = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %cw_l)
  ret i64 %cw_t
f_pos:
  %ps_fd64 = ashr i64 %a0, 4
  %ps_fd32 = trunc i64 %ps_fd64 to i32
  %ps_sz = call i64 @hal_file_size(i32 %ps_fd32)
  %ps_ok = icmp sge i64 %ps_sz, 0
  br i1 %ps_ok, label %f_pos_ok, label %err_eio
f_pos_ok:
  %ps_sh = shl i64 %ps_sz, 4
  %ps_t = or i64 %ps_sh, 15
  %ps_res = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %ps_t)
  ret i64 %ps_res

ret_ok:
  ret i64 139
err_enoent:
  %eno = call i64 @atom_intern(ptr @.sf_enoent, i64 6)
  %et1 = call i64 @sys_tuple2(ptr %proc, i64 203, i64 %eno)
  ret i64 %et1
err_eio:
  %eio = call i64 @atom_intern(ptr @.sf_eio, i64 3)
  %et2 = call i64 @sys_tuple2(ptr %proc, i64 203, i64 %eio)
  ret i64 %et2
f_badarg:
  %f_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %f_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %f_cp, align 8
  store i64 331, ptr %f_rp, align 8
  ret i64 0
}

; =============================================================================
; External Term Format Encoder (@etf_term_to_binary)
; Growable buffer state: { ptr buf, i64 pos, i64 cap }
; =============================================================================

%struct.EtfBuf = type { ptr, i64, i64 }

define internal void @etf_ensure(ptr %eb, i64 %extra) {
entry:
  %pos_p = getelementptr %struct.EtfBuf, ptr %eb, i32 0, i32 1
  %cap_p = getelementptr %struct.EtfBuf, ptr %eb, i32 0, i32 2
  %pos = load i64, ptr %pos_p, align 8
  %cap = load i64, ptr %cap_p, align 8
  %need = add i64 %pos, %extra
  %fits = icmp sle i64 %need, %cap
  br i1 %fits, label %done, label %grow
grow:
  %dbl = shl i64 %cap, 1
  %lt = icmp slt i64 %dbl, %need
  %ncap0 = select i1 %lt, i64 %need, i64 %dbl
  %npg0 = add i64 %ncap0, 4095
  %npgs = lshr i64 %npg0, 12
  %ncap = shl i64 %npgs, 12
  %nbuf = call ptr @hal_alloc_pages(i64 %npgs, i64 0)
  %buf_p = getelementptr %struct.EtfBuf, ptr %eb, i32 0, i32 0
  %obuf = load ptr, ptr %buf_p, align 8
  call void @xbeam_memcpy(ptr %nbuf, ptr %obuf, i64 %pos)
  %opgs = lshr i64 %cap, 12
  call void @hal_free_pages(ptr %obuf, i64 %opgs)
  store ptr %nbuf, ptr %buf_p, align 8
  store i64 %ncap, ptr %cap_p, align 8
  br label %done
done:
  ret void
}

define internal void @etf_put_u8(ptr %eb, i8 %v) {
entry:
  call void @etf_ensure(ptr %eb, i64 1)
  %buf_p = getelementptr %struct.EtfBuf, ptr %eb, i32 0, i32 0
  %pos_p = getelementptr %struct.EtfBuf, ptr %eb, i32 0, i32 1
  %buf = load ptr, ptr %buf_p, align 8
  %pos = load i64, ptr %pos_p, align 8
  %dp = getelementptr i8, ptr %buf, i64 %pos
  store i8 %v, ptr %dp, align 1
  %pos1 = add i64 %pos, 1
  store i64 %pos1, ptr %pos_p, align 8
  ret void
}

define internal void @etf_put_u16_be(ptr %eb, i64 %v) {
entry:
  call void @etf_ensure(ptr %eb, i64 2)
  %s8 = lshr i64 %v, 8
  %b0 = trunc i64 %s8 to i8
  %b1 = trunc i64 %v to i8
  call void @etf_put_u8(ptr %eb, i8 %b0)
  call void @etf_put_u8(ptr %eb, i8 %b1)
  ret void
}

define internal void @etf_put_u32_be(ptr %eb, i64 %v) {
entry:
  call void @etf_ensure(ptr %eb, i64 4)
  %s24 = lshr i64 %v, 24
  %s16 = lshr i64 %v, 16
  %s8  = lshr i64 %v, 8
  %b0 = trunc i64 %s24 to i8
  %b1 = trunc i64 %s16 to i8
  %b2 = trunc i64 %s8 to i8
  %b3 = trunc i64 %v to i8
  call void @etf_put_u8(ptr %eb, i8 %b0)
  call void @etf_put_u8(ptr %eb, i8 %b1)
  call void @etf_put_u8(ptr %eb, i8 %b2)
  call void @etf_put_u8(ptr %eb, i8 %b3)
  ret void
}

define internal void @etf_put_bytes(ptr %eb, ptr %src, i64 %len) {
entry:
  %ok = icmp sgt i64 %len, 0
  br i1 %ok, label %do_cp, label %done
do_cp:
  call void @etf_ensure(ptr %eb, i64 %len)
  %buf_p = getelementptr %struct.EtfBuf, ptr %eb, i32 0, i32 0
  %pos_p = getelementptr %struct.EtfBuf, ptr %eb, i32 0, i32 1
  %buf = load ptr, ptr %buf_p, align 8
  %pos = load i64, ptr %pos_p, align 8
  %dp = getelementptr i8, ptr %buf, i64 %pos
  call void @xbeam_memcpy(ptr %dp, ptr %src, i64 %len)
  %pos1 = add i64 %pos, %len
  store i64 %pos1, ptr %pos_p, align 8
  br label %done
done:
  ret void
}

define internal void @etf_encode_term(ptr %eb, i64 %term) {
entry:
  ; 1. NIL (59) -> NIL_EXT (106)
  %is_nil = icmp eq i64 %term, 59
  br i1 %is_nil, label %enc_nil, label %chk_sm
enc_nil:
  call void @etf_put_u8(ptr %eb, i8 106)
  ret void

chk_sm:
  ; 2. Small int ((term & 15) == 15)
  %im1 = and i64 %term, 15
  %is_sm = icmp eq i64 %im1, 15
  br i1 %is_sm, label %enc_sm, label %chk_atom
enc_sm:
  %sv = ashr i64 %term, 4
  %ge0 = icmp sge i64 %sv, 0
  %le255 = icmp sle i64 %sv, 255
  %is_u8 = and i1 %ge0, %le255
  br i1 %is_u8, label %enc_u8, label %chk_i32
enc_u8:
  call void @etf_put_u8(ptr %eb, i8 97) ; SMALL_INTEGER_EXT
  %sv8 = trunc i64 %sv to i8
  call void @etf_put_u8(ptr %eb, i8 %sv8)
  ret void
chk_i32:
  %ge_min = icmp sge i64 %sv, -2147483648
  %le_max = icmp sle i64 %sv, 2147483647
  %is_i32 = and i1 %ge_min, %le_max
  br i1 %is_i32, label %enc_i32, label %enc_big
enc_i32:
  call void @etf_put_u8(ptr %eb, i8 98) ; INTEGER_EXT
  call void @etf_put_u32_be(ptr %eb, i64 %sv)
  ret void
enc_big:
  ; SMALL_BIG_EXT (110): n=8, sign, 8 little-endian magnitude bytes
  call void @etf_put_u8(ptr %eb, i8 110)
  call void @etf_put_u8(ptr %eb, i8 8)
  %is_neg = icmp slt i64 %sv, 0
  %sign = select i1 %is_neg, i8 1, i8 0
  %neg_sv = sub i64 0, %sv
  %mag = select i1 %is_neg, i64 %neg_sv, i64 %sv
  call void @etf_put_u8(ptr %eb, i8 %sign)
  br label %big_loop
big_loop:
  %bi = phi i64 [ 0, %enc_big ], [ %bi1, %big_body ]
  %bm = phi i64 [ %mag, %enc_big ], [ %bm1, %big_body ]
  %bc = icmp slt i64 %bi, 8
  br i1 %bc, label %big_body, label %big_done
big_body:
  %bb = trunc i64 %bm to i8
  call void @etf_put_u8(ptr %eb, i8 %bb)
  %bm1 = lshr i64 %bm, 8
  %bi1 = add i64 %bi, 1
  br label %big_loop
big_done:
  ret void

chk_atom:
  ; 3. Atom ((term & 63) == 11)
  %im2 = and i64 %term, 63
  %is_at = icmp eq i64 %im2, 11
  br i1 %is_at, label %enc_atom, label %chk_list
enc_atom:
  %al_s = alloca i64, align 8
  %an = call ptr @atom_name(i64 %term, ptr %al_s)
  %al = load i64, ptr %al_s, align 8
  %al_sm = icmp sle i64 %al, 255
  br i1 %al_sm, label %enc_atom_sm, label %enc_atom_lg
enc_atom_sm:
  call void @etf_put_u8(ptr %eb, i8 119) ; SMALL_ATOM_UTF8_EXT
  %al8 = trunc i64 %al to i8
  call void @etf_put_u8(ptr %eb, i8 %al8)
  call void @etf_put_bytes(ptr %eb, ptr %an, i64 %al)
  ret void
enc_atom_lg:
  call void @etf_put_u8(ptr %eb, i8 118) ; ATOM_UTF8_EXT
  call void @etf_put_u16_be(ptr %eb, i64 %al)
  call void @etf_put_bytes(ptr %eb, ptr %an, i64 %al)
  ret void

chk_list:
  ; 4. Cons list ((term & 3) == 1) -> LIST_EXT (108)
  %pt = and i64 %term, 3
  %is_l = icmp eq i64 %pt, 1
  br i1 %is_l, label %enc_list, label %chk_box
enc_list:
  ; Count list length
  br label %lc_loop
lc_loop:
  %lcc = phi i64 [ %term, %enc_list ], [ %lc_tl, %lc_step ]
  %lcn = phi i64 [ 0, %enc_list ], [ %lcn1, %lc_step ]
  %lc_pt = and i64 %lcc, 3
  %lc_isl = icmp eq i64 %lc_pt, 1
  br i1 %lc_isl, label %lc_step, label %lc_emit
lc_step:
  %lc_a = and i64 %lcc, -4
  %lc_p = inttoptr i64 %lc_a to ptr
  %lc_tlp = getelementptr i64, ptr %lc_p, i64 1
  %lc_tl = load i64, ptr %lc_tlp, align 8
  %lcn1 = add i64 %lcn, 1
  br label %lc_loop
lc_emit:
  call void @etf_put_u8(ptr %eb, i8 108) ; LIST_EXT
  call void @etf_put_u32_be(ptr %eb, i64 %lcn)
  br label %le_loop
le_loop:
  %lec = phi i64 [ %term, %lc_emit ], [ %le_tl, %le_step ]
  %le_pt = and i64 %lec, 3
  %le_isl = icmp eq i64 %le_pt, 1
  br i1 %le_isl, label %le_step, label %le_tail
le_step:
  %le_a = and i64 %lec, -4
  %le_p = inttoptr i64 %le_a to ptr
  %le_hd = load i64, ptr %le_p, align 8
  %le_tlp = getelementptr i64, ptr %le_p, i64 1
  %le_tl = load i64, ptr %le_tlp, align 8
  call void @etf_encode_term(ptr %eb, i64 %le_hd)
  br label %le_loop
le_tail:
  call void @etf_encode_term(ptr %eb, i64 %lec)
  ret void

chk_box:
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %enc_box, label %enc_fallback
enc_box:
  %ba = and i64 %term, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %sub = and i64 %hdr, 63
  ; Tuple (sub == 0)
  %is_tup = icmp eq i64 %sub, 0
  br i1 %is_tup, label %enc_tup, label %chk_bin
enc_tup:
  %tar = lshr i64 %hdr, 6
  %t_sm = icmp sle i64 %tar, 255
  br i1 %t_sm, label %enc_tup_sm, label %enc_tup_lg
enc_tup_sm:
  call void @etf_put_u8(ptr %eb, i8 104) ; SMALL_TUPLE_EXT
  %tar8 = trunc i64 %tar to i8
  call void @etf_put_u8(ptr %eb, i8 %tar8)
  br label %tup_loop
enc_tup_lg:
  call void @etf_put_u8(ptr %eb, i8 105) ; LARGE_TUPLE_EXT
  call void @etf_put_u32_be(ptr %eb, i64 %tar)
  br label %tup_loop
tup_loop:
  %ti = phi i64 [ 1, %enc_tup_sm ], [ 1, %enc_tup_lg ], [ %ti1, %tup_body ]
  %tc = icmp sle i64 %ti, %tar
  br i1 %tc, label %tup_body, label %tup_done
tup_body:
  %tep = getelementptr i64, ptr %bp, i64 %ti
  %tev = load i64, ptr %tep, align 8
  call void @etf_encode_term(ptr %eb, i64 %tev)
  %ti1 = add i64 %ti, 1
  br label %tup_loop
tup_done:
  ret void

chk_bin:
  ; Binary (sub == 32) -> BINARY_EXT (109)
  %is_bin = icmp eq i64 %sub, 32
  br i1 %is_bin, label %enc_bin, label %chk_map
enc_bin:
  %bitp = getelementptr i64, ptr %bp, i64 1
  %bits = load i64, ptr %bitp, align 8
  %nbytes = lshr i64 %bits, 3
  call void @etf_put_u8(ptr %eb, i8 109) ; BINARY_EXT
  call void @etf_put_u32_be(ptr %eb, i64 %nbytes)
  %bdata = getelementptr i64, ptr %bp, i64 2
  call void @etf_put_bytes(ptr %eb, ptr %bdata, i64 %nbytes)
  ret void

chk_map:
  ; Map (sub == 44) -> MAP_EXT (116)
  %is_map = icmp eq i64 %sub, 44
  br i1 %is_map, label %enc_map, label %chk_flt
enc_map:
  %mszp = getelementptr i64, ptr %bp, i64 1
  %msz = load i64, ptr %mszp, align 8
  call void @etf_put_u8(ptr %eb, i8 116) ; MAP_EXT
  call void @etf_put_u32_be(ptr %eb, i64 %msz)
  br label %map_loop
map_loop:
  %mi = phi i64 [ 0, %enc_map ], [ %mi1, %map_body ]
  %mc = icmp slt i64 %mi, %msz
  br i1 %mc, label %map_body, label %map_done
map_body:
  %koff = add i64 2, %mi
  %vbase = add i64 2, %msz
  %voff = add i64 %vbase, %mi
  %mkp = getelementptr i64, ptr %bp, i64 %koff
  %mvp = getelementptr i64, ptr %bp, i64 %voff
  %mk = load i64, ptr %mkp, align 8
  %mv = load i64, ptr %mvp, align 8
  call void @etf_encode_term(ptr %eb, i64 %mk)
  call void @etf_encode_term(ptr %eb, i64 %mv)
  %mi1 = add i64 %mi, 1
  br label %map_loop
map_done:
  ret void

chk_flt:
  ; Float (sub == 24) -> NEW_FLOAT_EXT (70)
  %is_flt = icmp eq i64 %sub, 24
  br i1 %is_flt, label %enc_flt, label %enc_fallback
enc_flt:
  call void @etf_put_u8(ptr %eb, i8 70) ; NEW_FLOAT_EXT
  %fp = getelementptr i64, ptr %bp, i64 1
  %fb = load i64, ptr %fp, align 8
  %f_hi = lshr i64 %fb, 32
  call void @etf_put_u32_be(ptr %eb, i64 %f_hi)
  call void @etf_put_u32_be(ptr %eb, i64 %fb)
  ret void

enc_fallback:
  ; Encode unknown/pid/ref as NIL_EXT (106) safely
  call void @etf_put_u8(ptr %eb, i8 106)
  ret void
}

define i64 @etf_term_to_binary(ptr %proc, i64 %term) {
entry:
  %eb = alloca %struct.EtfBuf, align 8
  %init_buf = call ptr @hal_alloc_pages(i64 16, i64 0) ; 64 KB initial
  %bp = getelementptr %struct.EtfBuf, ptr %eb, i32 0, i32 0
  %pp = getelementptr %struct.EtfBuf, ptr %eb, i32 0, i32 1
  %cp = getelementptr %struct.EtfBuf, ptr %eb, i32 0, i32 2
  store ptr %init_buf, ptr %bp, align 8
  store i64 0, ptr %pp, align 8
  store i64 65536, ptr %cp, align 8
  call void @etf_put_u8(ptr %eb, i8 -125) ; ETF version 131
  call void @etf_encode_term(ptr %eb, i64 %term)
  %fbuf = load ptr, ptr %bp, align 8
  %flen = load i64, ptr %pp, align 8
  %fcap = load i64, ptr %cp, align 8
  %res = call i64 @sys_make_bin(ptr %proc, ptr %fbuf, i64 %flen)
  %fpgs = lshr i64 %fcap, 12
  call void @hal_free_pages(ptr %fbuf, i64 %fpgs)
  ret i64 %res
}

; =============================================================================
; Pure LLVM IR SHA-1 (RFC 3174) & Module: crypto (@crypto_dispatch)
; =============================================================================

define internal i32 @rotl32(i32 %x, i32 %n) {
entry:
  %l = shl i32 %x, %n
  %rn = sub i32 32, %n
  %r = lshr i32 %x, %rn
  %res = or i32 %l, %r
  ret i32 %res
}

define internal void @sha1_compute(ptr %data, i64 %len, ptr %out20) {
entry:
  ; Padded length: len + 1 + pad + 8, multiple of 64
  %l1 = add i64 %len, 9
  %rem = and i64 %l1, 63
  %zrem = icmp eq i64 %rem, 0
  %pad_add = sub i64 64, %rem
  %add_b = select i1 %zrem, i64 0, i64 %pad_add
  %total = add i64 %l1, %add_b
  %pg0 = add i64 %total, 4095
  %pgs = lshr i64 %pg0, 12
  %buf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  call void @xbeam_memset(ptr %buf, i8 0, i64 %total)
  %has_d = icmp sgt i64 %len, 0
  br i1 %has_d, label %cp_d, label %pad_d
cp_d:
  call void @xbeam_memcpy(ptr %buf, ptr %data, i64 %len)
  br label %pad_d
pad_d:
  ; Append 0x80 at buf[len]
  %p80 = getelementptr i8, ptr %buf, i64 %len
  store i8 -128, ptr %p80, align 1
  ; Append 64-bit big-endian bit length at buf[total-8..total-1]
  %bitlen = shl i64 %len, 3
  %lbase = sub i64 %total, 8
  br label %bl_loop
bl_loop:
  %bli = phi i64 [ 0, %pad_d ], [ %bli1, %bl_body ]
  %blc = icmp slt i64 %bli, 8
  br i1 %blc, label %bl_body, label %init_h
bl_body:
  %bl_sh0 = sub i64 7, %bli
  %bl_sh = shl i64 %bl_sh0, 3
  %bl_v = lshr i64 %bitlen, %bl_sh
  %bl_b = trunc i64 %bl_v to i8
  %bl_off = add i64 %lbase, %bli
  %bl_p = getelementptr i8, ptr %buf, i64 %bl_off
  store i8 %bl_b, ptr %bl_p, align 1
  %bli1 = add i64 %bli, 1
  br label %bl_loop

init_h:
  %w = alloca [80 x i32], align 4
  br label %blk_loop

blk_loop:
  %boff = phi i64 [ 0, %init_h ], [ %boff_n, %blk_done ]
  %h0 = phi i32 [ 1732584193, %init_h ], [ %h0_n, %blk_done ]   ; 0x67452301
  %h1 = phi i32 [ -271733879, %init_h ], [ %h1_n, %blk_done ]   ; 0xEFCDAB89
  %h2 = phi i32 [ -1732584194, %init_h ], [ %h2_n, %blk_done ]  ; 0x98BADCFE
  %h3 = phi i32 [ 271733878, %init_h ], [ %h3_n, %blk_done ]    ; 0x10325476
  %h4 = phi i32 [ -1009589776, %init_h ], [ %h4_n, %blk_done ]  ; 0xC3D2E1F0
  %bmore = icmp slt i64 %boff, %total
  br i1 %bmore, label %load_w, label %emit_out

load_w:
  br label %lw_loop
lw_loop:
  %wi = phi i64 [ 0, %load_w ], [ %wi1, %lw_body ]
  %wc = icmp slt i64 %wi, 16
  br i1 %wc, label %lw_body, label %exp_w
lw_body:
  %w_off0 = shl i64 %wi, 2
  %w_off = add i64 %boff, %w_off0
  %p0 = getelementptr i8, ptr %buf, i64 %w_off
  %p1 = getelementptr i8, ptr %p0, i64 1
  %p2 = getelementptr i8, ptr %p0, i64 2
  %p3 = getelementptr i8, ptr %p0, i64 3
  %b0 = load i8, ptr %p0, align 1
  %b1 = load i8, ptr %p1, align 1
  %b2 = load i8, ptr %p2, align 1
  %b3 = load i8, ptr %p3, align 1
  %z0 = zext i8 %b0 to i32
  %z1 = zext i8 %b1 to i32
  %z2 = zext i8 %b2 to i32
  %z3 = zext i8 %b3 to i32
  %s0 = shl i32 %z0, 24
  %s1 = shl i32 %z1, 16
  %s2 = shl i32 %z2, 8
  %o01 = or i32 %s0, %s1
  %o23 = or i32 %s2, %z3
  %word = or i32 %o01, %o23
  %wp = getelementptr [80 x i32], ptr %w, i64 0, i64 %wi
  store i32 %word, ptr %wp, align 4
  %wi1 = add i64 %wi, 1
  br label %lw_loop

exp_w:
  br label %ew_loop
ew_loop:
  %ei = phi i64 [ 16, %exp_w ], [ %ei1, %ew_body ]
  %ec = icmp slt i64 %ei, 80
  br i1 %ec, label %ew_body, label %rounds
ew_body:
  %i3  = sub i64 %ei, 3
  %i8  = sub i64 %ei, 8
  %i14 = sub i64 %ei, 14
  %i16 = sub i64 %ei, 16
  %p_3  = getelementptr [80 x i32], ptr %w, i64 0, i64 %i3
  %p_8  = getelementptr [80 x i32], ptr %w, i64 0, i64 %i8
  %p_14 = getelementptr [80 x i32], ptr %w, i64 0, i64 %i14
  %p_16 = getelementptr [80 x i32], ptr %w, i64 0, i64 %i16
  %v3  = load i32, ptr %p_3, align 4
  %v8  = load i32, ptr %p_8, align 4
  %v14 = load i32, ptr %p_14, align 4
  %v16 = load i32, ptr %p_16, align 4
  %x1 = xor i32 %v3, %v8
  %x2 = xor i32 %x1, %v14
  %x3 = xor i32 %x2, %v16
  %xr = call i32 @rotl32(i32 %x3, i32 1)
  %ep = getelementptr [80 x i32], ptr %w, i64 0, i64 %ei
  store i32 %xr, ptr %ep, align 4
  %ei1 = add i64 %ei, 1
  br label %ew_loop

rounds:
  br label %r_loop
r_loop:
  %t = phi i64 [ 0, %rounds ], [ %t1, %r_step ]
  %a = phi i32 [ %h0, %rounds ], [ %temp, %r_step ]
  %b = phi i32 [ %h1, %rounds ], [ %a, %r_step ]
  %c = phi i32 [ %h2, %rounds ], [ %b_rot, %r_step ]
  %d = phi i32 [ %h3, %rounds ], [ %c, %r_step ]
  %e = phi i32 [ %h4, %rounds ], [ %d, %r_step ]
  %rc = icmp slt i64 %t, 80
  br i1 %rc, label %r_body, label %blk_done
r_body:
  %lt20 = icmp slt i64 %t, 20
  br i1 %lt20, label %r_0, label %r_chk40
r_0:
  %bc0 = and i32 %b, %c
  %nb0 = xor i32 %b, -1
  %nd0 = and i32 %nb0, %d
  %f0  = or i32 %bc0, %nd0
  br label %r_step
r_chk40:
  %lt40 = icmp slt i64 %t, 40
  br i1 %lt40, label %r_1, label %r_chk60
r_1:
  %bc1 = xor i32 %b, %c
  %f1  = xor i32 %bc1, %d
  br label %r_step
r_chk60:
  %lt60 = icmp slt i64 %t, 60
  br i1 %lt60, label %r_2, label %r_3
r_2:
  %bc2 = and i32 %b, %c
  %bd2 = and i32 %b, %d
  %cd2 = and i32 %c, %d
  %o2a = or i32 %bc2, %bd2
  %f2  = or i32 %o2a, %cd2
  br label %r_step
r_3:
  %bc3 = xor i32 %b, %c
  %f3  = xor i32 %bc3, %d
  br label %r_step
r_step:
  %f = phi i32 [ %f0, %r_0 ], [ %f1, %r_1 ], [ %f2, %r_2 ], [ %f3, %r_3 ]
  %k = phi i32 [ 1518500249, %r_0 ], [ 1859775393, %r_1 ], [ -1894007588, %r_2 ], [ -899497514, %r_3 ]
  %a_rot = call i32 @rotl32(i32 %a, i32 5)
  %b_rot = call i32 @rotl32(i32 %b, i32 30)
  %wt_p = getelementptr [80 x i32], ptr %w, i64 0, i64 %t
  %wt = load i32, ptr %wt_p, align 4
  %s_1 = add i32 %a_rot, %f
  %s_2 = add i32 %s_1, %e
  %s_3 = add i32 %s_2, %k
  %temp = add i32 %s_3, %wt
  %t1 = add i64 %t, 1
  br label %r_loop

blk_done:
  %h0_n = add i32 %h0, %a
  %h1_n = add i32 %h1, %b
  %h2_n = add i32 %h2, %c
  %h3_n = add i32 %h3, %d
  %h4_n = add i32 %h4, %e
  %boff_n = add i64 %boff, 64
  br label %blk_loop

emit_out:
  call void @hal_free_pages(ptr %buf, i64 %pgs)
  ; Write H0..H4 big-endian into out20
  %hv = alloca [5 x i32], align 4
  %hp0 = getelementptr [5 x i32], ptr %hv, i64 0, i64 0
  %hp1 = getelementptr [5 x i32], ptr %hv, i64 0, i64 1
  %hp2 = getelementptr [5 x i32], ptr %hv, i64 0, i64 2
  %hp3 = getelementptr [5 x i32], ptr %hv, i64 0, i64 3
  %hp4 = getelementptr [5 x i32], ptr %hv, i64 0, i64 4
  store i32 %h0, ptr %hp0, align 4
  store i32 %h1, ptr %hp1, align 4
  store i32 %h2, ptr %hp2, align 4
  store i32 %h3, ptr %hp3, align 4
  store i32 %h4, ptr %hp4, align 4
  br label %out_loop
out_loop:
  %oi = phi i64 [ 0, %emit_out ], [ %oi1, %out_body ]
  %oc = icmp slt i64 %oi, 5
  br i1 %oc, label %out_body, label %out_done
out_body:
  %ovp = getelementptr [5 x i32], ptr %hv, i64 0, i64 %oi
  %ov = load i32, ptr %ovp, align 4
  %ooff = shl i64 %oi, 2
  %op0 = getelementptr i8, ptr %out20, i64 %ooff
  %op1 = getelementptr i8, ptr %op0, i64 1
  %op2 = getelementptr i8, ptr %op0, i64 2
  %op3 = getelementptr i8, ptr %op0, i64 3
  %ob0 = lshr i32 %ov, 24
  %ob1 = lshr i32 %ov, 16
  %ob2 = lshr i32 %ov, 8
  %c0 = trunc i32 %ob0 to i8
  %c1 = trunc i32 %ob1 to i8
  %c2 = trunc i32 %ob2 to i8
  %c3 = trunc i32 %ov to i8
  store i8 %c0, ptr %op0, align 1
  store i8 %c1, ptr %op1, align 1
  store i8 %c2, ptr %op2, align 1
  store i8 %c3, ptr %op3, align 1
  %oi1 = add i64 %oi, 1
  br label %out_loop
out_done:
  ret void
}

define i64 @crypto_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %is_hash = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sc_hash, i64 4)
  br i1 %is_hash, label %c_hash, label %badarg
c_hash:
  %alen_s = alloca i64, align 8
  %aname = call ptr @atom_name(i64 %a0, ptr %alen_s)
  %alen = load i64, ptr %alen_s, align 8
  %is_sha = call i1 @sys_streq(ptr %aname, i64 %alen, ptr @.sc_sha, i64 3)
  br i1 %is_sha, label %do_sha, label %badarg
do_sha:
  %sz = call i64 @sys_iolist_size(i64 %a1)
  %out20 = alloca [20 x i8], align 8
  %z = icmp sle i64 %sz, 0
  br i1 %z, label %sha_empty, label %sha_data
sha_empty:
  call void @sha1_compute(ptr %out20, i64 0, ptr %out20)
  %eb = call i64 @sys_make_bin(ptr %proc, ptr %out20, i64 20)
  ret i64 %eb
sha_data:
  %pg0 = add i64 %sz, 4095
  %pgs = lshr i64 %pg0, 12
  %dbuf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  %pos_s = alloca i64, align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a1, ptr %dbuf, ptr %pos_s, i64 %sz)
  %dlen = load i64, ptr %pos_s, align 8
  call void @sha1_compute(ptr %dbuf, i64 %dlen, ptr %out20)
  call void @hal_free_pages(ptr %dbuf, i64 %pgs)
  %res = call i64 @sys_make_bin(ptr %proc, ptr %out20, i64 20)
  ret i64 %res
badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

; =============================================================================
; Module: base64 (@base64_dispatch) — RFC 4648 encode/1 & decode/1
; =============================================================================

define internal i32 @b64_val(i8 %c) {
entry:
  %u = zext i8 %c to i32
  %geA = icmp sge i32 %u, 65
  %leZ = icmp sle i32 %u, 90
  %isU = and i1 %geA, %leZ
  br i1 %isU, label %rU, label %cL
rU:
  %vU = sub i32 %u, 65
  ret i32 %vU
cL:
  %gea = icmp sge i32 %u, 97
  %lez = icmp sle i32 %u, 122
  %isL = and i1 %gea, %lez
  br i1 %isL, label %rL, label %cD
rL:
  %vL = sub i32 %u, 71 ; 'a' - 26
  ret i32 %vL
cD:
  %ge0 = icmp sge i32 %u, 48
  %le9 = icmp sle i32 %u, 57
  %isD = and i1 %ge0, %le9
  br i1 %isD, label %rD, label %cP
rD:
  %vD = add i32 %u, 4 ; '0' -> 52
  ret i32 %vD
cP:
  %isP = icmp eq i32 %u, 43 ; '+'
  br i1 %isP, label %rP, label %cS
rP:
  ret i32 62
cS:
  %isS = icmp eq i32 %u, 47 ; '/'
  br i1 %isS, label %rS, label %rBad
rS:
  ret i32 63
rBad:
  ret i32 -1
}

define i64 @base64_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %a0 = load i64, ptr %x0p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %is_enc = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sb_enc, i64 6)
  br i1 %is_enc, label %do_enc, label %chk_dec

do_enc:
  %sz = call i64 @sys_iolist_size(i64 %a0)
  %z = icmp sle i64 %sz, 0
  br i1 %z, label %enc_empty, label %enc_go
enc_empty:
  %eb = call i64 @sys_make_bin(ptr %proc, ptr %flen_s, i64 0)
  ret i64 %eb
enc_go:
  %ipg0 = add i64 %sz, 4095
  %ipgs = lshr i64 %ipg0, 12
  %ibuf = call ptr @hal_alloc_pages(i64 %ipgs, i64 0)
  %pos_s = alloca i64, align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %ibuf, ptr %pos_s, i64 %sz)
  %ilen = load i64, ptr %pos_s, align 8
  %t0 = add i64 %ilen, 2
  %t1 = sdiv i64 %t0, 3
  %olen = shl i64 %t1, 2
  %opg0 = add i64 %olen, 4095
  %opgs = lshr i64 %opg0, 12
  %obuf = call ptr @hal_alloc_pages(i64 %opgs, i64 0)
  br label %eloop
eloop:
  %ei = phi i64 [ 0, %enc_go ], [ %ei3, %estep ]
  %eo = phi i64 [ 0, %enc_go ], [ %eo4, %estep ]
  %ec = icmp slt i64 %ei, %ilen
  br i1 %ec, label %estep, label %edone
estep:
  %p0 = getelementptr i8, ptr %ibuf, i64 %ei
  %b0 = load i8, ptr %p0, align 1
  %v0 = zext i8 %b0 to i64
  %i1 = add i64 %ei, 1
  %has1 = icmp slt i64 %i1, %ilen
  %p1 = getelementptr i8, ptr %ibuf, i64 %i1
  %b1_raw = select i1 %has1, ptr %p1, ptr %p0
  %b1_ld = load i8, ptr %b1_raw, align 1
  %b1 = select i1 %has1, i8 %b1_ld, i8 0
  %v1 = zext i8 %b1 to i64
  %i2 = add i64 %ei, 2
  %has2 = icmp slt i64 %i2, %ilen
  %p2 = getelementptr i8, ptr %ibuf, i64 %i2
  %b2_raw = select i1 %has2, ptr %p2, ptr %p0
  %b2_ld = load i8, ptr %b2_raw, align 1
  %b2 = select i1 %has2, i8 %b2_ld, i8 0
  %v2 = zext i8 %b2 to i64
  %sh0 = shl i64 %v0, 16
  %sh1 = shl i64 %v1, 8
  %tri0 = or i64 %sh0, %sh1
  %tri = or i64 %tri0, %v2
  %idx0 = lshr i64 %tri, 18
  %m0 = and i64 %idx0, 63
  %idx1 = lshr i64 %tri, 12
  %m1 = and i64 %idx1, 63
  %idx2 = lshr i64 %tri, 6
  %m2 = and i64 %idx2, 63
  %m3 = and i64 %tri, 63
  %ap0 = getelementptr [64 x i8], ptr @.sb_alpha, i64 0, i64 %m0
  %ap1 = getelementptr [64 x i8], ptr @.sb_alpha, i64 0, i64 %m1
  %ap2 = getelementptr [64 x i8], ptr @.sb_alpha, i64 0, i64 %m2
  %ap3 = getelementptr [64 x i8], ptr @.sb_alpha, i64 0, i64 %m3
  %c0 = load i8, ptr %ap0, align 1
  %c1 = load i8, ptr %ap1, align 1
  %c2_raw = load i8, ptr %ap2, align 1
  %c3_raw = load i8, ptr %ap3, align 1
  %c2 = select i1 %has1, i8 %c2_raw, i8 61 ; '='
  %c3 = select i1 %has2, i8 %c3_raw, i8 61 ; '='
  %op0 = getelementptr i8, ptr %obuf, i64 %eo
  %op1 = getelementptr i8, ptr %op0, i64 1
  %op2 = getelementptr i8, ptr %op0, i64 2
  %op3 = getelementptr i8, ptr %op0, i64 3
  store i8 %c0, ptr %op0, align 1
  store i8 %c1, ptr %op1, align 1
  store i8 %c2, ptr %op2, align 1
  store i8 %c3, ptr %op3, align 1
  %ei3 = add i64 %ei, 3
  %eo4 = add i64 %eo, 4
  br label %eloop
edone:
  %eres = call i64 @sys_make_bin(ptr %proc, ptr %obuf, i64 %olen)
  call void @hal_free_pages(ptr %ibuf, i64 %ipgs)
  call void @hal_free_pages(ptr %obuf, i64 %opgs)
  ret i64 %eres

chk_dec:
  %is_dec = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sb_dec, i64 6)
  br i1 %is_dec, label %do_dec, label %b64_badarg
do_dec:
  %dsz = call i64 @sys_iolist_size(i64 %a0)
  %dz = icmp sle i64 %dsz, 0
  br i1 %dz, label %enc_empty, label %dec_go
dec_go:
  %dpg0 = add i64 %dsz, 4095
  %dpgs = lshr i64 %dpg0, 12
  %dibuf = call ptr @hal_alloc_pages(i64 %dpgs, i64 0)
  %dobuf = call ptr @hal_alloc_pages(i64 %dpgs, i64 0)
  %dpos_s = alloca i64, align 8
  store i64 0, ptr %dpos_s, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %dibuf, ptr %dpos_s, i64 %dsz)
  %dlen = load i64, ptr %dpos_s, align 8
  br label %dloop
dloop:
  %di = phi i64 [ 0, %dec_go ], [ %di1, %dcont ]
  %do = phi i64 [ 0, %dec_go ], [ %do_n, %dcont ]
  %dacc = phi i32 [ 0, %dec_go ], [ %dacc_n, %dcont ]
  %dbits = phi i32 [ 0, %dec_go ], [ %dbits_n, %dcont ]
  %dcnt = phi i64 [ 0, %dec_go ], [ %dcnt_n, %dcont ]
  %dc = icmp slt i64 %di, %dlen
  br i1 %dc, label %dbody, label %ddone_chk
dbody:
  %dp = getelementptr i8, ptr %dibuf, i64 %di
  %ch = load i8, ptr %dp, align 1
  %dv = call i32 @b64_val(i8 %ch)
  %dok = icmp sge i32 %dv, 0
  br i1 %dok, label %dacc_step, label %dchk_ok_skip
dchk_ok_skip:
  ; Allow '=', ' ', '\t', '\r', '\n'; anything else -> badarg!
  %is_eq = icmp eq i8 %ch, 61
  %is_sp = icmp eq i8 %ch, 32
  %is_tb = icmp eq i8 %ch, 9
  %is_cr = icmp eq i8 %ch, 13
  %is_lf = icmp eq i8 %ch, 10
  %ok01 = or i1 %is_eq, %is_sp
  %ok23 = or i1 %is_tb, %is_cr
  %ok03 = or i1 %ok01, %ok23
  %ok_skip = or i1 %ok03, %is_lf
  br i1 %ok_skip, label %dcont, label %d_free_badarg
dacc_step:
  %da0 = shl i32 %dacc, 6
  %da1 = or i32 %da0, %dv
  %db1 = add i32 %dbits, 6
  %dcnt1 = add i64 %dcnt, 1
  %emit = icmp sge i32 %db1, 8
  br i1 %emit, label %demit, label %dcont
demit:
  %db2 = sub i32 %db1, 8
  %ds = lshr i32 %da1, %db2
  %db_out = trunc i32 %ds to i8
  %dop = getelementptr i8, ptr %dobuf, i64 %do
  store i8 %db_out, ptr %dop, align 1
  %do1 = add i64 %do, 1
  br label %dcont
dcont:
  %do_n = phi i64 [ %do, %dchk_ok_skip ], [ %do, %dacc_step ], [ %do1, %demit ]
  %dacc_n = phi i32 [ %dacc, %dchk_ok_skip ], [ %da1, %dacc_step ], [ %da1, %demit ]
  %dbits_n = phi i32 [ %dbits, %dchk_ok_skip ], [ %db1, %dacc_step ], [ %db2, %demit ]
  %dcnt_n = phi i64 [ %dcnt, %dchk_ok_skip ], [ %dcnt1, %dacc_step ], [ %dcnt1, %demit ]
  %di1 = add i64 %di, 1
  br label %dloop
ddone_chk:
  %dmod4 = and i64 %dcnt, 3
  %dbad_len = icmp eq i64 %dmod4, 1
  br i1 %dbad_len, label %d_free_badarg, label %ddone
d_free_badarg:
  call void @hal_free_pages(ptr %dibuf, i64 %dpgs)
  call void @hal_free_pages(ptr %dobuf, i64 %dpgs)
  br label %b64_badarg
ddone:
  %dres = call i64 @sys_make_bin(ptr %proc, ptr %dobuf, i64 %do)
  call void @hal_free_pages(ptr %dibuf, i64 %dpgs)
  call void @hal_free_pages(ptr %dobuf, i64 %dpgs)
  ret i64 %dres

b64_badarg:
  %bcp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %brp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %bcp, align 8
  store i64 331, ptr %brp, align 8
  ret i64 0
}

; =============================================================================
; erlang:md5/1 — Pure LLVM IR RFC 1321 MD5
; =============================================================================
@.md5_k = private unnamed_addr constant [64 x i32] [
  i32 -680876936, i32 -389564586, i32 606105819, i32 -1044525330,
  i32 -176418897, i32 1200080426, i32 -1473231341, i32 -45705983,
  i32 1770035416, i32 -1958414417, i32 -42063, i32 -1990404162,
  i32 1804603682, i32 -40341101, i32 -1502002290, i32 1236535329,
  i32 -165796510, i32 -1069501632, i32 643717713, i32 -373897302,
  i32 -701558691, i32 38016083, i32 -660478335, i32 -405537848,
  i32 568446438, i32 -1019803690, i32 -187363961, i32 1163531501,
  i32 -1444681467, i32 -51403784, i32 1735328473, i32 -1926607734,
  i32 -378558, i32 -2022574463, i32 1839030562, i32 -35309556,
  i32 -1530992060, i32 1272893353, i32 -155497632, i32 -1094730640,
  i32 681279174, i32 -358537222, i32 -722521979, i32 76029189,
  i32 -640364487, i32 -421815835, i32 530742520, i32 -995338651,
  i32 -198630844, i32 1126891415, i32 -1416354905, i32 -57434055,
  i32 1700485571, i32 -1894986606, i32 -1051523, i32 -2054922799,
  i32 1873313359, i32 -30611744, i32 -1560198380, i32 1309151649,
  i32 -145523070, i32 -1120210379, i32 718787259, i32 -343485551
]

@.md5_s = private unnamed_addr constant [64 x i32] [
  i32 7, i32 12, i32 17, i32 22, i32 7, i32 12, i32 17, i32 22,
  i32 7, i32 12, i32 17, i32 22, i32 7, i32 12, i32 17, i32 22,
  i32 5, i32 9,  i32 14, i32 20, i32 5, i32 9,  i32 14, i32 20,
  i32 5, i32 9,  i32 14, i32 20, i32 5, i32 9,  i32 14, i32 20,
  i32 4, i32 11, i32 16, i32 23, i32 4, i32 11, i32 16, i32 23,
  i32 4, i32 11, i32 16, i32 23, i32 4, i32 11, i32 16, i32 23,
  i32 6, i32 10, i32 15, i32 21, i32 6, i32 10, i32 15, i32 21,
  i32 6, i32 10, i32 15, i32 21, i32 6, i32 10, i32 15, i32 21
]

define internal void @md5_compute(ptr %data, i64 %len, ptr %out16) {
entry:
  %l1 = add i64 %len, 9
  %rem = and i64 %l1, 63
  %zrem = icmp eq i64 %rem, 0
  %pad_add = sub i64 64, %rem
  %add_b = select i1 %zrem, i64 0, i64 %pad_add
  %total = add i64 %l1, %add_b
  %pg0 = add i64 %total, 4095
  %pgs = lshr i64 %pg0, 12
  %buf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  call void @xbeam_memset(ptr %buf, i8 0, i64 %total)
  %has_d = icmp sgt i64 %len, 0
  br i1 %has_d, label %cp_d, label %pad_d
cp_d:
  call void @xbeam_memcpy(ptr %buf, ptr %data, i64 %len)
  br label %pad_d
pad_d:
  %p80 = getelementptr i8, ptr %buf, i64 %len
  store i8 -128, ptr %p80, align 1
  ; 64-bit little-endian bit length at buf[total-8..total-1]
  %bitlen = shl i64 %len, 3
  %lbase = sub i64 %total, 8
  br label %bl_loop
bl_loop:
  %bli = phi i64 [ 0, %pad_d ], [ %bli1, %bl_body ]
  %blc = icmp slt i64 %bli, 8
  br i1 %blc, label %bl_body, label %init_h
bl_body:
  %bl_sh = shl i64 %bli, 3
  %bl_v = lshr i64 %bitlen, %bl_sh
  %bl_b = trunc i64 %bl_v to i8
  %bl_off = add i64 %lbase, %bli
  %bl_p = getelementptr i8, ptr %buf, i64 %bl_off
  store i8 %bl_b, ptr %bl_p, align 1
  %bli1 = add i64 %bli, 1
  br label %bl_loop

init_h:
  %m = alloca [16 x i32], align 4
  br label %blk_loop

blk_loop:
  %boff = phi i64 [ 0, %init_h ], [ %boff_n, %blk_done ]
  %a0 = phi i32 [ 1732584193, %init_h ], [ %a0_n, %blk_done ]   ; 0x67452301
  %b0 = phi i32 [ -271733879, %init_h ], [ %b0_n, %blk_done ]   ; 0xEFCDAB89
  %c0 = phi i32 [ -1732584194, %init_h ], [ %c0_n, %blk_done ]  ; 0x98BADCFE
  %d0 = phi i32 [ 271733878, %init_h ], [ %d0_n, %blk_done ]    ; 0x10325476
  %bmore = icmp slt i64 %boff, %total
  br i1 %bmore, label %load_m, label %emit_out

load_m:
  br label %lm_loop
lm_loop:
  %mi = phi i64 [ 0, %load_m ], [ %mi1, %lm_body ]
  %mc = icmp slt i64 %mi, 16
  br i1 %mc, label %lm_body, label %rounds
lm_body:
  %mo0 = shl i64 %mi, 2
  %mo = add i64 %boff, %mo0
  %mp0 = getelementptr i8, ptr %buf, i64 %mo
  %mp1 = getelementptr i8, ptr %mp0, i64 1
  %mp2 = getelementptr i8, ptr %mp0, i64 2
  %mp3 = getelementptr i8, ptr %mp0, i64 3
  %mb0 = load i8, ptr %mp0, align 1
  %mb1 = load i8, ptr %mp1, align 1
  %mb2 = load i8, ptr %mp2, align 1
  %mb3 = load i8, ptr %mp3, align 1
  %mz0 = zext i8 %mb0 to i32
  %mz1 = zext i8 %mb1 to i32
  %mz2 = zext i8 %mb2 to i32
  %mz3 = zext i8 %mb3 to i32
  %ms1 = shl i32 %mz1, 8
  %ms2 = shl i32 %mz2, 16
  %ms3 = shl i32 %mz3, 24
  %mw01 = or i32 %mz0, %ms1
  %mw23 = or i32 %ms2, %ms3
  %mw = or i32 %mw01, %mw23
  %mdst = getelementptr [16 x i32], ptr %m, i64 0, i64 %mi
  store i32 %mw, ptr %mdst, align 4
  %mi1 = add i64 %mi, 1
  br label %lm_loop

rounds:
  br label %r_loop
r_loop:
  %ri = phi i64 [ 0, %rounds ], [ %ri1, %r_step ]
  %ra = phi i32 [ %a0, %rounds ], [ %ra_n, %r_step ]
  %rb = phi i32 [ %b0, %rounds ], [ %rb_n, %r_step ]
  %rc = phi i32 [ %c0, %rounds ], [ %rc_n, %r_step ]
  %rd = phi i32 [ %d0, %rounds ], [ %rd_n, %r_step ]
  %rcmp = icmp slt i64 %ri, 64
  br i1 %rcmp, label %r_body, label %blk_done
r_body:
  %lt16 = icmp slt i64 %ri, 16
  br i1 %lt16, label %r1, label %chk32
r1:
  %r1_bc = and i32 %rb, %rc
  %r1_nb = xor i32 %rb, -1
  %r1_nd = and i32 %r1_nb, %rd
  %r1_f = or i32 %r1_bc, %r1_nd
  br label %r_step
chk32:
  %lt32 = icmp slt i64 %ri, 32
  br i1 %lt32, label %r2, label %chk48
r2:
  %r2_db = and i32 %rd, %rb
  %r2_nd = xor i32 %rd, -1
  %r2_nc = and i32 %r2_nd, %rc
  %r2_f = or i32 %r2_db, %r2_nc
  %r2_g0 = mul i64 %ri, 5
  %r2_g1 = add i64 %r2_g0, 1
  %r2_g = and i64 %r2_g1, 15
  br label %r_step
chk48:
  %lt48 = icmp slt i64 %ri, 48
  br i1 %lt48, label %r3, label %r4
r3:
  %r3_0 = xor i32 %rb, %rc
  %r3_f = xor i32 %r3_0, %rd
  %r3_g0 = mul i64 %ri, 3
  %r3_g1 = add i64 %r3_g0, 5
  %r3_g = and i64 %r3_g1, 15
  br label %r_step
r4:
  %r4_nd = xor i32 %rd, -1
  %r4_0 = or i32 %rb, %r4_nd
  %r4_f = xor i32 %rc, %r4_0
  %r4_g0 = mul i64 %ri, 7
  %r4_g = and i64 %r4_g0, 15
  br label %r_step
r_step:
  %rf = phi i32 [ %r1_f, %r1 ], [ %r2_f, %r2 ], [ %r3_f, %r3 ], [ %r4_f, %r4 ]
  %rg = phi i64 [ %ri, %r1 ], [ %r2_g, %r2 ], [ %r3_g, %r3 ], [ %r4_g, %r4 ]
  %kp = getelementptr [64 x i32], ptr @.md5_k, i64 0, i64 %ri
  %sp = getelementptr [64 x i32], ptr @.md5_s, i64 0, i64 %ri
  %mgp = getelementptr [16 x i32], ptr %m, i64 0, i64 %rg
  %kv = load i32, ptr %kp, align 4
  %sv = load i32, ptr %sp, align 4
  %mgv = load i32, ptr %mgp, align 4
  %t0 = add i32 %ra, %rf
  %t1 = add i32 %t0, %kv
  %t2 = add i32 %t1, %mgv
  %rot = call i32 @rotl32(i32 %t2, i32 %sv)
  %rb_n = add i32 %rb, %rot
  %ra_n = add i32 %rd, 0
  %rc_n = add i32 %rb, 0
  %rd_n = add i32 %rc, 0
  %ri1 = add i64 %ri, 1
  br label %r_loop

blk_done:
  %a0_n = add i32 %a0, %ra
  %b0_n = add i32 %b0, %rb
  %c0_n = add i32 %c0, %rc
  %d0_n = add i32 %d0, %rd
  %boff_n = add i64 %boff, 64
  br label %blk_loop

emit_out:
  call void @hal_free_pages(ptr %buf, i64 %pgs)
  %hv = alloca [4 x i32], align 4
  %hp0 = getelementptr [4 x i32], ptr %hv, i64 0, i64 0
  %hp1 = getelementptr [4 x i32], ptr %hv, i64 0, i64 1
  %hp2 = getelementptr [4 x i32], ptr %hv, i64 0, i64 2
  %hp3 = getelementptr [4 x i32], ptr %hv, i64 0, i64 3
  store i32 %a0, ptr %hp0, align 4
  store i32 %b0, ptr %hp1, align 4
  store i32 %c0, ptr %hp2, align 4
  store i32 %d0, ptr %hp3, align 4
  br label %eo_loop
eo_loop:
  %ei = phi i64 [ 0, %emit_out ], [ %ei1, %eo_body ]
  %ec = icmp slt i64 %ei, 4
  br i1 %ec, label %eo_body, label %eo_done
eo_body:
  %ep = getelementptr [4 x i32], ptr %hv, i64 0, i64 %ei
  %ev = load i32, ptr %ep, align 4
  %ob = shl i64 %ei, 2
  %op0 = getelementptr i8, ptr %out16, i64 %ob
  %op1 = getelementptr i8, ptr %op0, i64 1
  %op2 = getelementptr i8, ptr %op0, i64 2
  %op3 = getelementptr i8, ptr %op0, i64 3
  %e8  = lshr i32 %ev, 8
  %e16 = lshr i32 %ev, 16
  %e24 = lshr i32 %ev, 24
  %b_0 = trunc i32 %ev  to i8
  %b_1 = trunc i32 %e8  to i8
  %b_2 = trunc i32 %e16 to i8
  %b_3 = trunc i32 %e24 to i8
  store i8 %b_0, ptr %op0, align 1
  store i8 %b_1, ptr %op1, align 1
  store i8 %b_2, ptr %op2, align 1
  store i8 %b_3, ptr %op3, align 1
  %ei1 = add i64 %ei, 1
  br label %eo_loop
eo_done:
  ret void
}

define i64 @sys_md5(ptr %proc, i64 %iodata) {
entry:
  %sz = call i64 @sys_iolist_size(i64 %iodata)
  %out16 = alloca [16 x i8], align 8
  %z = icmp sle i64 %sz, 0
  br i1 %z, label %empty, label %nonempty
empty:
  call void @md5_compute(ptr %out16, i64 0, ptr %out16)
  %eb = call i64 @sys_make_bin(ptr %proc, ptr %out16, i64 16)
  ret i64 %eb
nonempty:
  %pg0 = add i64 %sz, 4095
  %pgs = lshr i64 %pg0, 12
  %dbuf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  %pos_s = alloca i64, align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %iodata, ptr %dbuf, ptr %pos_s, i64 %sz)
  %dlen = load i64, ptr %pos_s, align 8
  call void @md5_compute(ptr %dbuf, i64 %dlen, ptr %out16)
  call void @hal_free_pages(ptr %dbuf, i64 %pgs)
  %res = call i64 @sys_make_bin(ptr %proc, ptr %out16, i64 16)
  ret i64 %res
}

; =============================================================================
; Module: zlib (@zlib_dispatch) — RFC 1950/1951 Stored-Block zlib:compress/1
; =============================================================================
define i64 @zlib_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %a0 = load i64, ptr %x0p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %is_c = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sz_comp, i64 8)
  br i1 %is_c, label %do_comp, label %z_badarg

do_comp:
  %sz = call i64 @sys_iolist_size(i64 %a0)
  ; Flatten input into ibuf
  %ipg0 = add i64 %sz, 4096
  %ipgs = lshr i64 %ipg0, 12
  %ibuf = call ptr @hal_alloc_pages(i64 %ipgs, i64 0)
  %pos_s = alloca i64, align 8
  store i64 0, ptr %pos_s, align 8
  %has_in = icmp sgt i64 %sz, 0
  br i1 %has_in, label %flat_in, label %prep_out
flat_in:
  call void @sys_iolist_flatten(i64 %a0, ptr %ibuf, ptr %pos_s, i64 %sz)
  br label %prep_out
prep_out:
  %ilen = load i64, ptr %pos_s, align 8
  ; Max output size: 2 (hdr) + (ilen/65535 + 1)*5 + ilen + 4 (adler32)
  %nblk0 = sdiv i64 %ilen, 65535
  %nblk  = add i64 %nblk0, 1
  %bovh  = mul i64 %nblk, 5
  %omax0 = add i64 %ilen, %bovh
  %omax  = add i64 %omax0, 16
  %opg0  = add i64 %omax, 4095
  %opgs  = lshr i64 %opg0, 12
  %obuf  = call ptr @hal_alloc_pages(i64 %opgs, i64 0)
  ; Write zlib header: 0x78 0x01
  store i8 120, ptr %obuf, align 1
  %oh1 = getelementptr i8, ptr %obuf, i64 1
  store i8 1, ptr %oh1, align 1
  ; Compute Adler-32 over ibuf[0..ilen)
  br label %ad_loop
ad_loop:
  %ai = phi i64 [ 0, %prep_out ], [ %ai1, %ad_body ]
  %s1 = phi i64 [ 1, %prep_out ], [ %s1n, %ad_body ]
  %s2 = phi i64 [ 0, %prep_out ], [ %s2n, %ad_body ]
  %ac = icmp slt i64 %ai, %ilen
  br i1 %ac, label %ad_body, label %blk_init
ad_body:
  %ap = getelementptr i8, ptr %ibuf, i64 %ai
  %ab = load i8, ptr %ap, align 1
  %av = zext i8 %ab to i64
  %s1t = add i64 %s1, %av
  %s1n = urem i64 %s1t, 65521
  %s2t = add i64 %s2, %s1n
  %s2n = urem i64 %s2t, 65521
  %ai1 = add i64 %ai, 1
  br label %ad_loop

blk_init:
  %ad_hi = shl i64 %s2, 16
  %adler = or i64 %ad_hi, %s1
  ; Handle empty input (1 empty stored block) vs non-empty
  %is_z = icmp eq i64 %ilen, 0
  br i1 %is_z, label %emit_empty_blk, label %blk_loop
emit_empty_blk:
  %ep2 = getelementptr i8, ptr %obuf, i64 2
  %ep3 = getelementptr i8, ptr %obuf, i64 3
  %ep4 = getelementptr i8, ptr %obuf, i64 4
  %ep5 = getelementptr i8, ptr %obuf, i64 5
  %ep6 = getelementptr i8, ptr %obuf, i64 6
  store i8 1, ptr %ep2, align 1   ; BFINAL=1, BTYPE=00
  store i8 0, ptr %ep3, align 1   ; LEN=0
  store i8 0, ptr %ep4, align 1
  store i8 -1, ptr %ep5, align 1  ; NLEN=0xFFFF
  store i8 -1, ptr %ep6, align 1
  br label %emit_adler

blk_loop:
  %bo = phi i64 [ 0, %blk_init ], [ %bo_n, %blk_step ]
  %oo = phi i64 [ 2, %blk_init ], [ %oo_n, %blk_step ]
  %bmore = icmp slt i64 %bo, %ilen
  br i1 %bmore, label %blk_step, label %emit_adler
blk_step:
  %rem = sub i64 %ilen, %bo
  %gtmax = icmp sgt i64 %rem, 65535
  %clen = select i1 %gtmax, i64 65535, i64 %rem
  %bo_n = add i64 %bo, %clen
  %is_last = icmp eq i64 %bo_n, %ilen
  %bfin = select i1 %is_last, i8 1, i8 0
  %bp0 = getelementptr i8, ptr %obuf, i64 %oo
  %bp1 = getelementptr i8, ptr %bp0, i64 1
  %bp2 = getelementptr i8, ptr %bp0, i64 2
  %bp3 = getelementptr i8, ptr %bp0, i64 3
  %bp4 = getelementptr i8, ptr %bp0, i64 4
  %bp5 = getelementptr i8, ptr %bp0, i64 5
  store i8 %bfin, ptr %bp0, align 1
  %cl_lo = trunc i64 %clen to i8
  %cl_hi0 = lshr i64 %clen, 8
  %cl_hi = trunc i64 %cl_hi0 to i8
  %nlen = xor i64 %clen, 65535
  %nl_lo = trunc i64 %nlen to i8
  %nl_hi0 = lshr i64 %nlen, 8
  %nl_hi = trunc i64 %nl_hi0 to i8
  store i8 %cl_lo, ptr %bp1, align 1
  store i8 %cl_hi, ptr %bp2, align 1
  store i8 %nl_lo, ptr %bp3, align 1
  store i8 %nl_hi, ptr %bp4, align 1
  %isrc = getelementptr i8, ptr %ibuf, i64 %bo
  call void @xbeam_memcpy(ptr %bp5, ptr %isrc, i64 %clen)
  %oo_t = add i64 %oo, 5
  %oo_n = add i64 %oo_t, %clen
  br label %blk_loop

emit_adler:
  %opos = phi i64 [ 7, %emit_empty_blk ], [ %oo, %blk_loop ]
  %ap0 = getelementptr i8, ptr %obuf, i64 %opos
  %ap1 = getelementptr i8, ptr %ap0, i64 1
  %ap2 = getelementptr i8, ptr %ap0, i64 2
  %ap3 = getelementptr i8, ptr %ap0, i64 3
  %ad24 = lshr i64 %adler, 24
  %ad16 = lshr i64 %adler, 16
  %ad8  = lshr i64 %adler, 8
  %ab0 = trunc i64 %ad24 to i8
  %ab1 = trunc i64 %ad16 to i8
  %ab2 = trunc i64 %ad8  to i8
  %ab3 = trunc i64 %adler to i8
  store i8 %ab0, ptr %ap0, align 1
  store i8 %ab1, ptr %ap1, align 1
  store i8 %ab2, ptr %ap2, align 1
  store i8 %ab3, ptr %ap3, align 1
  %tot_out = add i64 %opos, 4
  %zres = call i64 @sys_make_bin(ptr %proc, ptr %obuf, i64 %tot_out)
  call void @hal_free_pages(ptr %ibuf, i64 %ipgs)
  call void @hal_free_pages(ptr %obuf, i64 %opgs)
  ret i64 %zres

z_badarg:
  %zcp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %zrp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %zcp, align 8
  store i64 331, ptr %zrp, align 8
  ret i64 0
}

; =============================================================================
; Modules: init (@init_dispatch) & os (@os_dispatch)
; =============================================================================
define i64 @init_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  ret i64 59 ; init:get_arguments/0 -> []
}

define i64 @os_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %a1 = load i64, ptr %x1p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %is_t = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.so_type, i64 4)
  br i1 %is_t, label %do_type, label %do_getenv
do_type:
  %ua = call i64 @atom_intern(ptr @.so_unix, i64 4)
  %da = call i64 @atom_intern(ptr @.so_darwin, i64 6)
  %tt = call i64 @sys_tuple2(ptr %proc, i64 %ua, i64 %da)
  ret i64 %tt
do_getenv:
  %is2 = icmp eq i64 %arity, 2
  %gr = select i1 %is2, i64 %a1, i64 11 ; false or Default
  ret i64 %gr
}

define internal i64 @sys_bytes_to_list(ptr %proc, ptr %buf, i64 %len) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %len, %entry ], [ %i1, %body ]
  %acc = phi i64 [ 59, %entry ], [ %cell, %body ]
  %gt = icmp sgt i64 %i, 0
  br i1 %gt, label %body, label %done
body:
  %i1 = sub i64 %i, 1
  %p = getelementptr i8, ptr %buf, i64 %i1
  %b = load i8, ptr %p, align 1
  %z = zext i8 %b to i64
  %sh = shl i64 %z, 4
  %bt = or i64 %sh, 15
  %c = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 %bt, ptr %c, align 8
  %tlp = getelementptr i64, ptr %c, i64 1
  store i64 %acc, ptr %tlp, align 8
  %ci = ptrtoint ptr %c to i64
  %cell = or i64 %ci, 1
  br label %loop
done:
  ret i64 %acc
}

; =============================================================================
; Module: unicode (@unicode_dispatch)
; =============================================================================
define i64 @unicode_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %a0 = load i64, ptr %x0p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %sz = call i64 @sys_iolist_size(i64 %a0)
  %is_c2b = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.su_c2b, i64 20)
  br i1 %is_c2b, label %do_c2b, label %do_c2l
do_c2b:
  %z0 = icmp sle i64 %sz, 0
  br i1 %z0, label %ret_eb, label %c2b_go
ret_eb:
  %eb = call i64 @sys_make_bin(ptr %proc, ptr %flen_s, i64 0)
  ret i64 %eb
c2b_go:
  %pg0 = add i64 %sz, 4095
  %pgs = lshr i64 %pg0, 12
  %buf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  %pos_s = alloca i64, align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %buf, ptr %pos_s, i64 %sz)
  %dlen = load i64, ptr %pos_s, align 8
  %res = call i64 @sys_make_bin(ptr %proc, ptr %buf, i64 %dlen)
  call void @hal_free_pages(ptr %buf, i64 %pgs)
  ret i64 %res
do_c2l:
  %z1 = icmp sle i64 %sz, 0
  br i1 %z1, label %ret_nil, label %c2l_go
ret_nil:
  ret i64 59
c2l_go:
  %lpg0 = add i64 %sz, 4095
  %lpgs = lshr i64 %lpg0, 12
  %lbuf = call ptr @hal_alloc_pages(i64 %lpgs, i64 0)
  %lpos_s = alloca i64, align 8
  store i64 0, ptr %lpos_s, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %lbuf, ptr %lpos_s, i64 %sz)
  %llen = load i64, ptr %lpos_s, align 8
  %lres = call i64 @sys_bytes_to_list(ptr %proc, ptr %lbuf, i64 %llen)
  call void @hal_free_pages(ptr %lbuf, i64 %lpgs)
  ret i64 %lres
}
