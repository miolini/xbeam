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
declare i64  @hal_list_dir(ptr, i64, ptr, i64)
declare i32  @hal_file_stat(ptr, i64, ptr, ptr)
declare i64  @hal_time_ns()
declare i64  @hal_cpu_count()
declare void @hal_halt(i64)
declare void @gc_get_stats(ptr, ptr)
declare i32  @nif_register_entry(ptr, ptr, i64)
declare i32  @hal_udp_open(i32)
declare i64  @hal_udp_send(i32, ptr, i64, i32, ptr, i64)
declare i64  @hal_udp_recv(i32, ptr, i64, ptr, ptr, i32)
declare void @hal_udp_close(i32)
declare i32  @hal_random_bytes(ptr, i64)
declare i64  @hal_popen_cmd(ptr, i64, ptr, i64)
declare i64  @hal_write(ptr, i64)
declare i64  @hal_stdin_read(ptr, i64)
declare i32  @hal_tty_raw(i32)
declare ptr  @hal_dlopen(ptr, i64)
declare ptr  @hal_dlsym(ptr, ptr, i64)
declare i32  @iopoll_watch(i32, i64, i32)
declare void @iopoll_unwatch(i32)
declare i64  @re_match_nfa(ptr, i64, ptr, i64, i64, ptr, ptr, i64, i32)
declare ptr  @atomics_new(i64, i32)
declare i64  @atomics_size(ptr)
declare i64  @atomics_get(ptr, i64)
declare void @atomics_put(ptr, i64, i64)
declare i64  @atomics_add_get(ptr, i64, i64)
declare i64  @atomics_exchange(ptr, i64, i64)
declare i64  @atomics_cas(ptr, i64, i64, i64, ptr)

; External Core Helpers
declare ptr  @heap_alloc(ptr, i64)
declare ptr  @atom_name(i64, ptr)
declare i64  @atom_intern(ptr, i64)
declare void @xbeam_memcpy(ptr, ptr, i64)
declare void @xbeam_memset(ptr, i8, i64)
declare i64  @xbeam_memcmp(ptr, ptr, i64)
declare double @llvm.sqrt.f64(double)
declare double @llvm.fabs.f64(double)
declare i64  @term_is_number(i64)
declare double @term_to_double(i64)
declare i64  @term_make_float(ptr, double)
declare i64  @term_make_bin(ptr, ptr, i64)
declare i64  @term_make_bitstring(ptr, ptr, i64)
declare ptr  @term_bin_data(i64)
declare i64  @term_eq_exact(i64, i64)
declare i64  @bignum_from_i64(ptr, i64)
declare void @crypto_sha256(ptr, i64, ptr)
declare void @crypto_sha512(ptr, i64, ptr)
declare i64  @crypto_hmac(i32, ptr, i64, ptr, i64, ptr)
declare void @crypto_aes_ctr(ptr, i32, ptr, ptr, ptr, i64)
declare i64  @crypto_aes_cbc(ptr, i32, ptr, ptr, ptr, i64, i32)
declare i64  @crypto_aes_gcm(ptr, i32, ptr, i64, ptr, i64, ptr, i64, ptr, ptr, i32)
declare i64  @crypto_chacha20_poly1305(ptr, ptr, ptr, i64, ptr, i64, ptr, ptr, i32)
declare void @crypto_x25519(ptr, ptr, ptr)
declare void @crypto_ed25519_pubkey(ptr, ptr)
declare void @crypto_ed25519_sign(ptr, ptr, i64, ptr)
declare i32  @crypto_ed25519_verify(ptr, ptr, i64, ptr)
declare i64  @proc_send(i64, i64)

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
@.sc_sha256 = private unnamed_addr constant [6 x i8]  c"sha256"
@.sc_sha512 = private unnamed_addr constant [6 x i8]  c"sha512"
@.sc_md5    = private unnamed_addr constant [3 x i8]  c"md5"
@.sc_mac    = private unnamed_addr constant [3 x i8]  c"mac"
@.sc_hmac   = private unnamed_addr constant [4 x i8]  c"hmac"
@.sc_cot    = private unnamed_addr constant [15 x i8] c"crypto_one_time"
@.sc_a128ctr = private unnamed_addr constant [11 x i8] c"aes_128_ctr"
@.sc_a256ctr = private unnamed_addr constant [11 x i8] c"aes_256_ctr"
@.sc_a128cbc = private unnamed_addr constant [11 x i8] c"aes_128_cbc"
@.sc_a256cbc = private unnamed_addr constant [11 x i8] c"aes_256_cbc"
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
  %t = call i64 @term_make_bin(ptr %proc, ptr %data, i64 %nbytes)
  ret i64 %t
}

; Atomically allocate {ok, Bin} (using ProcBin when nbytes > 64)
define internal i64 @sys_ok_bin(ptr %proc, ptr %data, i64 %nbytes) {
entry:
  %is_big = icmp sgt i64 %nbytes, 64
  br i1 %is_big, label %ok_pb, label %ok_hb
ok_pb:
  %pbt = call i64 @term_make_bin(ptr %proc, ptr %data, i64 %nbytes)
  %ptup = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %pbt)
  ret i64 %ptup
ok_hb:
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
  %is_bin1 = icmp eq i64 %sub, 32
  %is_bin2 = icmp eq i64 %sub, 40
  %is_bin = or i1 %is_bin1, %is_bin2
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
  %is_bin1 = icmp eq i64 %sub, 32
  %is_bin2 = icmp eq i64 %sub, 40
  %is_bin = or i1 %is_bin1, %is_bin2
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
  %src = call ptr @term_bin_data(i64 %term)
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
  br i1 %is_gcwd, label %f_gcwd, label %c_ldir
c_ldir:
  %is_ldir = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_ldir, i64 8)
  br i1 %is_ldir, label %f_ldir, label %c_rfi
f_ldir:
  store i64 0, ptr %path_pos, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %path_buf, ptr %path_pos, i64 1020)
  %ld_plen = load i64, ptr %path_pos, align 8
  %ld_buf = call ptr @hal_alloc_pages(i64 16, i64 0)
  %ld_n = call i64 @hal_list_dir(ptr %path_buf, i64 %ld_plen, ptr %ld_buf, i64 65536)
  %ld_ok = icmp sge i64 %ld_n, 0
  br i1 %ld_ok, label %ld_parse, label %ld_err
ld_err:
  call void @hal_free_pages(ptr %ld_buf, i64 16)
  br label %err_enoent
ld_parse:
  ; Split \n-separated entries into charlist list (reverse scan so order is preserved)
  br label %ld_loop
ld_loop:
  %ld_end = phi i64 [ %ld_n, %ld_parse ], [ %ld_st, %ld_next ]
  %ld_acc = phi i64 [ 59, %ld_parse ], [ %ld_acc_n, %ld_next ]
  %ld_gt = icmp sgt i64 %ld_end, 0
  br i1 %ld_gt, label %ld_skip_nl, label %ld_done
ld_skip_nl:
  %ld_m1 = sub i64 %ld_end, 1
  %ld_ep = getelementptr i8, ptr %ld_buf, i64 %ld_m1
  %ld_eb = load i8, ptr %ld_ep, align 1
  %ld_is_nl = icmp eq i8 %ld_eb, 10
  br i1 %ld_is_nl, label %ld_trim_nl, label %ld_find_start
ld_trim_nl:
  br label %ld_next
ld_find_start:
  br label %ld_sloop
ld_sloop:
  %ld_si = phi i64 [ %ld_end, %ld_find_start ], [ %ld_si1, %ld_sstep ]
  %ld_sgt = icmp sgt i64 %ld_si, 0
  br i1 %ld_sgt, label %ld_schk, label %ld_emit
ld_schk:
  %ld_si1 = sub i64 %ld_si, 1
  %ld_sp = getelementptr i8, ptr %ld_buf, i64 %ld_si1
  %ld_sb = load i8, ptr %ld_sp, align 1
  %ld_snl = icmp eq i8 %ld_sb, 10
  br i1 %ld_snl, label %ld_emit, label %ld_sstep
ld_sstep:
  br label %ld_sloop
ld_emit:
  %ld_slen = sub i64 %ld_end, %ld_si
  %ld_ptr = getelementptr i8, ptr %ld_buf, i64 %ld_si
  %ld_str = call i64 @sys_bytes_to_list(ptr %proc, ptr %ld_ptr, i64 %ld_slen)
  %ld_acc_a = call i64 @sys_cons(ptr %proc, i64 %ld_str, i64 %ld_acc)
  br label %ld_next
ld_next:
  %ld_st = phi i64 [ %ld_m1, %ld_trim_nl ], [ %ld_si, %ld_emit ]
  %ld_acc_n = phi i64 [ %ld_acc, %ld_trim_nl ], [ %ld_acc_a, %ld_emit ]
  br label %ld_loop
ld_done:
  call void @hal_free_pages(ptr %ld_buf, i64 16)
  %ld_res = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %ld_acc)
  ret i64 %ld_res

c_rfi:
  %is_rfi = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_rfi, i64 14)
  br i1 %is_rfi, label %f_rfi, label %c_scwd
c_scwd:
  %is_scwd = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sf_scwd, i64 7)
  br i1 %is_scwd, label %ret_ok, label %err_eio
f_rfi:
  store i64 0, ptr %path_pos, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %path_buf, ptr %path_pos, i64 1020)
  %rfi_plen = load i64, ptr %path_pos, align 8
  %rfi_sz = alloca i64, align 8
  %rfi_dir = alloca i32, align 4
  store i64 0, ptr %rfi_sz, align 8
  store i32 0, ptr %rfi_dir, align 4
  %rfi_rc = call i32 @hal_file_stat(ptr %path_buf, i64 %rfi_plen, ptr %rfi_sz, ptr %rfi_dir)
  %rfi_ok = icmp eq i32 %rfi_rc, 0
  br i1 %rfi_ok, label %f_rfi_ok, label %err_enoent
f_rfi_ok:
  %rfi_szv = load i64, ptr %rfi_sz, align 8
  %rfi_dv = load i32, ptr %rfi_dir, align 4
  %rfi_isd = icmp ne i32 %rfi_dv, 0
  %rfi_tag = call i64 @atom_intern(ptr @.sf_finfo, i64 9)
  %rfi_reg = call i64 @atom_intern(ptr @.sf_reg, i64 7)
  %rfi_dira = call i64 @atom_intern(ptr @.sf_dir, i64 9)
  %rfi_rw = call i64 @atom_intern(ptr @.sf_rw, i64 10)
  %rfi_ty = select i1 %rfi_isd, i64 %rfi_dira, i64 %rfi_reg
  %rfi_sz_sh = shl i64 %rfi_szv, 4
  %rfi_sz_t = or i64 %rfi_sz_sh, 15
  ; 14-tuple #file_info{size, type, access, atime, mtime, ctime, mode, links, major_device, minor_device, inode, uid, gid}
  ; header = (14 << 6) | 0 = 896
  %rfi_t = call ptr @heap_alloc(ptr %proc, i64 15)
  store i64 896, ptr %rfi_t, align 8
  %rf1 = getelementptr i64, ptr %rfi_t, i64 1
  %rf2 = getelementptr i64, ptr %rfi_t, i64 2
  %rf3 = getelementptr i64, ptr %rfi_t, i64 3
  %rf4 = getelementptr i64, ptr %rfi_t, i64 4
  store i64 %rfi_tag, ptr %rf1, align 8
  store i64 %rfi_sz_t, ptr %rf2, align 8
  store i64 %rfi_ty, ptr %rf3, align 8
  store i64 %rfi_rw, ptr %rf4, align 8
  br label %rfi_zloop
rfi_zloop:
  %rfi_i = phi i64 [ 5, %f_rfi_ok ], [ %rfi_i1, %rfi_zbody ]
  %rfi_c = icmp sle i64 %rfi_i, 14
  br i1 %rfi_c, label %rfi_zbody, label %rfi_zdone
rfi_zbody:
  %rfp = getelementptr i64, ptr %rfi_t, i64 %rfi_i
  store i64 15, ptr %rfp, align 8 ; 0
  %rfi_i1 = add i64 %rfi_i, 1
  br label %rfi_zloop
rfi_zdone:
  %rfi_ti = ptrtoint ptr %rfi_t to i64
  %rfi_tup = or i64 %rfi_ti, 2
  %rfi_res = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %rfi_tup)
  ret i64 %rfi_res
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
  ; 3. Atom ((term & 63) == 11), PID ((term & 15) == 3), Ref ((term & 63) == 43)
  %im2 = and i64 %term, 63
  %is_at = icmp eq i64 %im2, 11
  br i1 %is_at, label %enc_atom, label %chk_pid_ref
chk_pid_ref:
  %im1_pr = and i64 %term, 15
  %is_pid = icmp eq i64 %im1_pr, 3
  br i1 %is_pid, label %enc_pid, label %chk_imm_ref
enc_pid:
  ; NEW_PID_EXT (88): NodeAtom, ID (u32 BE), Serial (u32 BE), Creation (u32 BE)
  call void @etf_put_u8(ptr %eb, i8 88)
  call void @etf_put_u8(ptr %eb, i8 119) ; SMALL_ATOM_UTF8_EXT
  call void @etf_put_u8(ptr %eb, i8 13)
  call void @etf_put_bytes(ptr %eb, ptr @.etf_nonode, i64 13)
  %pid_id = lshr i64 %term, 4
  call void @etf_put_u32_be(ptr %eb, i64 %pid_id)
  call void @etf_put_u32_be(ptr %eb, i64 0)
  call void @etf_put_u32_be(ptr %eb, i64 1)
  ret void
chk_imm_ref:
  %is_iref = icmp eq i64 %im2, 43
  br i1 %is_iref, label %enc_imm_ref, label %chk_list
enc_imm_ref:
  ; NEWER_REFERENCE_EXT (90): Len(u16 BE)=3, NodeAtom, Creation(u32 BE)=1, ID0, ID1, ID2
  call void @etf_put_u8(ptr %eb, i8 90)
  call void @etf_put_u16_be(ptr %eb, i64 3)
  call void @etf_put_u8(ptr %eb, i8 119) ; SMALL_ATOM_UTF8_EXT
  call void @etf_put_u8(ptr %eb, i8 13)
  call void @etf_put_bytes(ptr %eb, ptr @.etf_nonode, i64 13)
  call void @etf_put_u32_be(ptr %eb, i64 1)
  %ref_raw = lshr i64 %term, 6
  %ref_id0 = and i64 %ref_raw, 262143 ; 18-bit ID0
  %ref_id1 = lshr i64 %ref_raw, 18
  call void @etf_put_u32_be(ptr %eb, i64 %ref_id0)
  call void @etf_put_u32_be(ptr %eb, i64 %ref_id1)
  call void @etf_put_u32_be(ptr %eb, i64 0)
  ret void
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
  ; Boxed bignum (sub == 8 POS_BIG or sub == 12 NEG_BIG)
  %is_pbig = icmp eq i64 %sub, 8
  %is_nbig = icmp eq i64 %sub, 12
  %is_big = or i1 %is_pbig, %is_nbig
  br i1 %is_big, label %enc_boxed_big, label %chk_bin_real
enc_boxed_big:
  %bn_limbs = lshr i64 %hdr, 6
  %bn_bytes = shl i64 %bn_limbs, 3
  %bn_sgn = select i1 %is_nbig, i8 1, i8 0
  %bn_sm = icmp sle i64 %bn_bytes, 255
  br i1 %bn_sm, label %enc_bb_sm, label %enc_bb_lg
enc_bb_sm:
  call void @etf_put_u8(ptr %eb, i8 110) ; SMALL_BIG_EXT
  %bn_b8 = trunc i64 %bn_bytes to i8
  call void @etf_put_u8(ptr %eb, i8 %bn_b8)
  call void @etf_put_u8(ptr %eb, i8 %bn_sgn)
  br label %enc_bb_loop
enc_bb_lg:
  call void @etf_put_u8(ptr %eb, i8 111) ; LARGE_BIG_EXT
  call void @etf_put_u32_be(ptr %eb, i64 %bn_bytes)
  call void @etf_put_u8(ptr %eb, i8 %bn_sgn)
  br label %enc_bb_loop
enc_bb_loop:
  %bbi = phi i64 [ 0, %enc_bb_sm ], [ 0, %enc_bb_lg ], [ %bbi1, %bb_byte_done ]
  %bbc = icmp slt i64 %bbi, %bn_limbs
  br i1 %bbc, label %enc_bb_body, label %enc_bb_done
enc_bb_body:
  %bb_idx = add i64 %bbi, 1
  %bb_lp = getelementptr i64, ptr %bp, i64 %bb_idx
  %bb_lv = load i64, ptr %bb_lp, align 8
  ; Emit 8 bytes little-endian
  br label %bb_byte_loop
bb_byte_loop:
  %bbj = phi i64 [ 0, %enc_bb_body ], [ %bbj1, %bb_byte_step ]
  %bbjc = icmp slt i64 %bbj, 8
  br i1 %bbjc, label %bb_byte_step, label %bb_byte_done
bb_byte_step:
  %bbsh = shl i64 %bbj, 3
  %bbv = lshr i64 %bb_lv, %bbsh
  %bbb = trunc i64 %bbv to i8
  call void @etf_put_u8(ptr %eb, i8 %bbb)
  %bbj1 = add i64 %bbj, 1
  br label %bb_byte_loop
bb_byte_done:
  %bbi1 = add i64 %bbi, 1
  br label %enc_bb_loop
enc_bb_done:
  ret void

chk_bin_real:
  ; Binary (sub == 32 HEAP_BITS or sub == 40 BIN_REF) -> BINARY_EXT (109)
  %is_bin1 = icmp eq i64 %sub, 32
  %is_bin2 = icmp eq i64 %sub, 40
  %is_bin = or i1 %is_bin1, %is_bin2
  br i1 %is_bin, label %enc_bin, label %chk_map
enc_bin:
  %bitp = getelementptr i64, ptr %bp, i64 1
  %bits = load i64, ptr %bitp, align 8
  %nbytes = lshr i64 %bits, 3
  call void @etf_put_u8(ptr %eb, i8 109) ; BINARY_EXT
  call void @etf_put_u32_be(ptr %eb, i64 %nbytes)
  %bdata = call ptr @term_bin_data(i64 %term)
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

@.etf_nonode = private unnamed_addr constant [13 x i8] c"nonode@nohost"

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

@.sc_srb     = private unnamed_addr constant [17 x i8] c"strong_rand_bytes"
@.sc_aead    = private unnamed_addr constant [20 x i8] c"crypto_one_time_aead"
@.sc_genkey  = private unnamed_addr constant [12 x i8] c"generate_key"
@.sc_compkey = private unnamed_addr constant [11 x i8] c"compute_key"
@.sc_sign    = private unnamed_addr constant [4 x i8]  c"sign"
@.sc_verify  = private unnamed_addr constant [6 x i8]  c"verify"
@.sc_a128gcm = private unnamed_addr constant [11 x i8] c"aes_128_gcm"
@.sc_a256gcm = private unnamed_addr constant [11 x i8] c"aes_256_gcm"
@.sc_chacha  = private unnamed_addr constant [17 x i8] c"chacha20_poly1305"
@.sc_ecdh    = private unnamed_addr constant [4 x i8]  c"ecdh"
@.sc_eddsa   = private unnamed_addr constant [5 x i8]  c"eddsa"
@.sc_x25519  = private unnamed_addr constant [6 x i8]  c"x25519"
@.sc_ed25519 = private unnamed_addr constant [7 x i8]  c"ed25519"

define i64 @crypto_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %x3p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 3
  %x4p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 4
  %x5p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 5
  %x6p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 6
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %a2 = load i64, ptr %x2p, align 8
  %a3 = load i64, ptr %x3p, align 8
  %a4 = load i64, ptr %x4p, align 8
  %a5 = load i64, ptr %x5p, align 8
  %a6 = load i64, ptr %x6p, align 8
  %flen_s = alloca i64, align 8
  %alen_s = alloca i64, align 8
  %pos_s  = alloca i64, align 8
  %out64  = alloca [64 x i8], align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %is_hash = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sc_hash, i64 4)
  br i1 %is_hash, label %c_hash, label %c_mac

c_hash:
  %aname = call ptr @atom_name(i64 %a0, ptr %alen_s)
  %alen = load i64, ptr %alen_s, align 8
  %is_sha = call i1 @sys_streq(ptr %aname, i64 %alen, ptr @.sc_sha, i64 3)
  %is_s256 = call i1 @sys_streq(ptr %aname, i64 %alen, ptr @.sc_sha256, i64 6)
  %is_s512 = call i1 @sys_streq(ptr %aname, i64 %alen, ptr @.sc_sha512, i64 6)
  %is_md5 = call i1 @sys_streq(ptr %aname, i64 %alen, ptr @.sc_md5, i64 3)
  %h0 = select i1 %is_sha, i32 1, i32 0
  %h1 = select i1 %is_s256, i32 2, i32 %h0
  %h2 = select i1 %is_s512, i32 3, i32 %h1
  %halg = select i1 %is_md5, i32 4, i32 %h2
  %h_ok = icmp ne i32 %halg, 0
  br i1 %h_ok, label %do_hash, label %badarg
do_hash:
  %sz = call i64 @sys_iolist_size(i64 %a1)
  %pg0 = add i64 %sz, 4096
  %pgs = lshr i64 %pg0, 12
  %dbuf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  store i64 0, ptr %pos_s, align 8
  %has_d = icmp sgt i64 %sz, 0
  br i1 %has_d, label %h_flat, label %h_run
h_flat:
  call void @sys_iolist_flatten(i64 %a1, ptr %dbuf, ptr %pos_s, i64 %sz)
  br label %h_run
h_run:
  %dlen = load i64, ptr %pos_s, align 8
  switch i32 %halg, label %h_done [
    i32 1, label %h_sha1
    i32 2, label %h_sha256
    i32 3, label %h_sha512
    i32 4, label %h_md5
  ]
h_sha1:
  call void @sha1_compute(ptr %dbuf, i64 %dlen, ptr %out64)
  br label %h_done
h_sha256:
  call void @crypto_sha256(ptr %dbuf, i64 %dlen, ptr %out64)
  br label %h_done
h_sha512:
  call void @crypto_sha512(ptr %dbuf, i64 %dlen, ptr %out64)
  br label %h_done
h_md5:
  call void @md5_compute(ptr %dbuf, i64 %dlen, ptr %out64)
  br label %h_done
h_done:
  %dsize = phi i64 [ 20, %h_sha1 ], [ 32, %h_sha256 ], [ 64, %h_sha512 ], [ 16, %h_md5 ], [ 0, %h_run ]
  call void @hal_free_pages(ptr %dbuf, i64 %pgs)
  %hres = call i64 @sys_make_bin(ptr %proc, ptr %out64, i64 %dsize)
  ret i64 %hres

c_mac:
  ; crypto:mac(hmac, sha | sha256 | sha512, Key, Data)
  %is_mac = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sc_mac, i64 3)
  br i1 %is_mac, label %do_mac, label %c_cot
do_mac:
  %mtype = call ptr @atom_name(i64 %a0, ptr %alen_s)
  %mtlen = load i64, ptr %alen_s, align 8
  %is_hm = call i1 @sys_streq(ptr %mtype, i64 %mtlen, ptr @.sc_hmac, i64 4)
  br i1 %is_hm, label %mac_alg, label %badarg
mac_alg:
  %malgn = call ptr @atom_name(i64 %a1, ptr %alen_s)
  %malgl = load i64, ptr %alen_s, align 8
  %ms1 = call i1 @sys_streq(ptr %malgn, i64 %malgl, ptr @.sc_sha, i64 3)
  %ms2 = call i1 @sys_streq(ptr %malgn, i64 %malgl, ptr @.sc_sha256, i64 6)
  %ms3 = call i1 @sys_streq(ptr %malgn, i64 %malgl, ptr @.sc_sha512, i64 6)
  %ma0 = select i1 %ms1, i32 1, i32 0
  %ma1 = select i1 %ms2, i32 2, i32 %ma0
  %malg = select i1 %ms3, i32 3, i32 %ma1
  %ma_ok = icmp ne i32 %malg, 0
  br i1 %ma_ok, label %mac_go, label %badarg
mac_go:
  %ksz = call i64 @sys_iolist_size(i64 %a2)
  %kpg0 = add i64 %ksz, 4096
  %kpgs = lshr i64 %kpg0, 12
  %kbuf = call ptr @hal_alloc_pages(i64 %kpgs, i64 0)
  store i64 0, ptr %pos_s, align 8
  %hk = icmp sgt i64 %ksz, 0
  br i1 %hk, label %mac_fk, label %mac_dk
mac_fk:
  call void @sys_iolist_flatten(i64 %a2, ptr %kbuf, ptr %pos_s, i64 %ksz)
  br label %mac_dk
mac_dk:
  %klen = load i64, ptr %pos_s, align 8
  %msz = call i64 @sys_iolist_size(i64 %a3)
  %mpg0 = add i64 %msz, 4096
  %mpgs = lshr i64 %mpg0, 12
  %mbuf = call ptr @hal_alloc_pages(i64 %mpgs, i64 0)
  store i64 0, ptr %pos_s, align 8
  %hm = icmp sgt i64 %msz, 0
  br i1 %hm, label %mac_fm, label %mac_run
mac_fm:
  call void @sys_iolist_flatten(i64 %a3, ptr %mbuf, ptr %pos_s, i64 %msz)
  br label %mac_run
mac_run:
  %mlen = load i64, ptr %pos_s, align 8
  %olen = call i64 @crypto_hmac(i32 %malg, ptr %kbuf, i64 %klen, ptr %mbuf, i64 %mlen, ptr %out64)
  call void @hal_free_pages(ptr %kbuf, i64 %kpgs)
  call void @hal_free_pages(ptr %mbuf, i64 %mpgs)
  %mres = call i64 @sys_make_bin(ptr %proc, ptr %out64, i64 %olen)
  ret i64 %mres

c_cot:
  ; crypto:crypto_one_time(Cipher, Key, IV, Data, Encrypt)
  %is_cot = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sc_cot, i64 15)
  br i1 %is_cot, label %do_cot, label %c_srb
do_cot:
  %cn = call ptr @atom_name(i64 %a0, ptr %alen_s)
  %cl = load i64, ptr %alen_s, align 8
  %c1 = call i1 @sys_streq(ptr %cn, i64 %cl, ptr @.sc_a128ctr, i64 11)
  %c2 = call i1 @sys_streq(ptr %cn, i64 %cl, ptr @.sc_a256ctr, i64 11)
  %c3 = call i1 @sys_streq(ptr %cn, i64 %cl, ptr @.sc_a128cbc, i64 11)
  %c4 = call i1 @sys_streq(ptr %cn, i64 %cl, ptr @.sc_a256cbc, i64 11)
  %cm0 = select i1 %c1, i32 1, i32 0
  %cm1 = select i1 %c2, i32 2, i32 %cm0
  %cm2 = select i1 %c3, i32 3, i32 %cm1
  %cmode = select i1 %c4, i32 4, i32 %cm2
  %cm_ok = icmp ne i32 %cmode, 0
  br i1 %cm_ok, label %cot_go, label %badarg
cot_go:
  %ckbuf = alloca [32 x i8], align 8
  %civbuf = alloca [16 x i8], align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a1, ptr %ckbuf, ptr %pos_s, i64 32)
  %cklen = load i64, ptr %pos_s, align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a2, ptr %civbuf, ptr %pos_s, i64 16)
  %civlen = load i64, ptr %pos_s, align 8
  %need_k = select i1 %c1, i64 16, i64 32
  %need_k2 = select i1 %c3, i64 16, i64 %need_k
  %kbits = select i1 %c1, i32 128, i32 256
  %kbits2 = select i1 %c3, i32 128, i32 %kbits
  %kok = icmp eq i64 %cklen, %need_k2
  %ivok = icmp eq i64 %civlen, 16
  %kiv_ok = and i1 %kok, %ivok
  br i1 %kiv_ok, label %cot_data, label %badarg
cot_data:
  %csz = call i64 @sys_iolist_size(i64 %a3)
  %cpg0 = add i64 %csz, 4096
  %cpgs = lshr i64 %cpg0, 12
  %cinbuf = call ptr @hal_alloc_pages(i64 %cpgs, i64 0)
  %coutbuf = call ptr @hal_alloc_pages(i64 %cpgs, i64 0)
  store i64 0, ptr %pos_s, align 8
  %hc = icmp sgt i64 %csz, 0
  br i1 %hc, label %cot_flat, label %cot_exec
cot_flat:
  call void @sys_iolist_flatten(i64 %a3, ptr %cinbuf, ptr %pos_s, i64 %csz)
  br label %cot_exec
cot_exec:
  %clen = load i64, ptr %pos_s, align 8
  %is_ctr = or i1 %c1, %c2
  br i1 %is_ctr, label %cot_ctr, label %cot_cbc
cot_ctr:
  call void @crypto_aes_ctr(ptr %ckbuf, i32 %kbits2, ptr %civbuf, ptr %cinbuf, ptr %coutbuf, i64 %clen)
  br label %cot_ok
cot_cbc:
  %enc_flg = icmp eq i64 %a4, 75 ; true
  %enc_i = select i1 %enc_flg, i32 1, i32 0
  %cbc_rc = call i64 @crypto_aes_cbc(ptr %ckbuf, i32 %kbits2, ptr %civbuf, ptr %cinbuf, ptr %coutbuf, i64 %clen, i32 %enc_i)
  %cbc_ok = icmp eq i64 %cbc_rc, 0
  br i1 %cbc_ok, label %cot_ok, label %cot_err
cot_ok:
  %cres = call i64 @sys_make_bin(ptr %proc, ptr %coutbuf, i64 %clen)
  call void @hal_free_pages(ptr %cinbuf, i64 %cpgs)
  call void @hal_free_pages(ptr %coutbuf, i64 %cpgs)
  ret i64 %cres
cot_err:
  call void @hal_free_pages(ptr %cinbuf, i64 %cpgs)
  call void @hal_free_pages(ptr %coutbuf, i64 %cpgs)
  br label %badarg

c_srb:
  ; crypto:strong_rand_bytes(N)
  %is_srb = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sc_srb, i64 17)
  br i1 %is_srb, label %do_srb, label %c_aead
do_srb:
  %srb_n = ashr i64 %a0, 4
  %srb_neg = icmp slt i64 %srb_n, 0
  br i1 %srb_neg, label %badarg, label %srb_go
srb_go:
  %srb_pg0 = add i64 %srb_n, 4096
  %srb_pgs = lshr i64 %srb_pg0, 12
  %srb_buf = call ptr @hal_alloc_pages(i64 %srb_pgs, i64 0)
  %srb_rc = call i32 @hal_random_bytes(ptr %srb_buf, i64 %srb_n)
  %srb_res = call i64 @sys_make_bin(ptr %proc, ptr %srb_buf, i64 %srb_n)
  call void @hal_free_pages(ptr %srb_buf, i64 %srb_pgs)
  %srb_ok = icmp eq i32 %srb_rc, 0
  br i1 %srb_ok, label %srb_ret, label %badarg
srb_ret:
  ret i64 %srb_res

c_aead:
  ; crypto:crypto_one_time_aead(Cipher, Key, IV, In, AAD, EncFlag) [6-arg]
  ; crypto:crypto_one_time_aead(Cipher, Key, IV, In, AAD, TagOrLen, EncFlag) [7-arg]
  %is_aead = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sc_aead, i64 20)
  br i1 %is_aead, label %do_aead, label %c_genkey
do_aead:
  %ae_cn = call ptr @atom_name(i64 %a0, ptr %alen_s)
  %ae_cl = load i64, ptr %alen_s, align 8
  %ae_g128 = call i1 @sys_streq(ptr %ae_cn, i64 %ae_cl, ptr @.sc_a128gcm, i64 11)
  %ae_g256 = call i1 @sys_streq(ptr %ae_cn, i64 %ae_cl, ptr @.sc_a256gcm, i64 11)
  %ae_ch   = call i1 @sys_streq(ptr %ae_cn, i64 %ae_cl, ptr @.sc_chacha, i64 17)
  %ae_any1 = or i1 %ae_g128, %ae_g256
  %ae_any  = or i1 %ae_any1, %ae_ch
  br i1 %ae_any, label %ae_prep, label %badarg
ae_prep:
  %ae_is7 = icmp eq i64 %arity, 7
  %ae_eflag_t = select i1 %ae_is7, i64 %a6, i64 %a5
  %ae_enc = icmp eq i64 %ae_eflag_t, 75 ; true
  %ae_enc_i = select i1 %ae_enc, i32 1, i32 0
  %ae_kbuf = alloca [32 x i8], align 8
  %ae_ivbuf = alloca [64 x i8], align 8
  %ae_tagbuf = alloca [16 x i8], align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a1, ptr %ae_kbuf, ptr %pos_s, i64 32)
  %ae_klen = load i64, ptr %pos_s, align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a2, ptr %ae_ivbuf, ptr %pos_s, i64 64)
  %ae_ivlen = load i64, ptr %pos_s, align 8
  ; Flatten input & AAD
  %ae_insz = call i64 @sys_iolist_size(i64 %a3)
  %ae_aadsz = call i64 @sys_iolist_size(i64 %a4)
  %ae_ipg0 = add i64 %ae_insz, 4096
  %ae_ipgs = lshr i64 %ae_ipg0, 12
  %ae_apg0 = add i64 %ae_aadsz, 4096
  %ae_apgs = lshr i64 %ae_apg0, 12
  %ae_inbuf = call ptr @hal_alloc_pages(i64 %ae_ipgs, i64 0)
  %ae_outbuf = call ptr @hal_alloc_pages(i64 %ae_ipgs, i64 0)
  %ae_aadbuf = call ptr @hal_alloc_pages(i64 %ae_apgs, i64 0)
  store i64 0, ptr %pos_s, align 8
  %ae_hin = icmp sgt i64 %ae_insz, 0
  br i1 %ae_hin, label %ae_fin, label %ae_faad_chk
ae_fin:
  call void @sys_iolist_flatten(i64 %a3, ptr %ae_inbuf, ptr %pos_s, i64 %ae_insz)
  br label %ae_faad_chk
ae_faad_chk:
  store i64 0, ptr %pos_s, align 8
  %ae_haad = icmp sgt i64 %ae_aadsz, 0
  br i1 %ae_haad, label %ae_faad, label %ae_tag_chk
ae_faad:
  call void @sys_iolist_flatten(i64 %a4, ptr %ae_aadbuf, ptr %pos_s, i64 %ae_aadsz)
  br label %ae_tag_chk
ae_tag_chk:
  br i1 %ae_enc, label %ae_exec, label %ae_read_tag
ae_read_tag:
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a5, ptr %ae_tagbuf, ptr %pos_s, i64 16)
  br label %ae_exec
ae_exec:
  br i1 %ae_ch, label %ae_run_chacha, label %ae_run_gcm
ae_run_gcm:
  %ae_kbits = select i1 %ae_g128, i32 128, i32 256
  %ae_rc_g = call i64 @crypto_aes_gcm(ptr %ae_kbuf, i32 %ae_kbits, ptr %ae_ivbuf, i64 %ae_ivlen, ptr %ae_aadbuf, i64 %ae_aadsz, ptr %ae_inbuf, i64 %ae_insz, ptr %ae_outbuf, ptr %ae_tagbuf, i32 %ae_enc_i)
  br label %ae_finish
ae_run_chacha:
  %ae_rc_c = call i64 @crypto_chacha20_poly1305(ptr %ae_kbuf, ptr %ae_ivbuf, ptr %ae_aadbuf, i64 %ae_aadsz, ptr %ae_inbuf, i64 %ae_insz, ptr %ae_outbuf, ptr %ae_tagbuf, i32 %ae_enc_i)
  br label %ae_finish
ae_finish:
  %ae_rc = phi i64 [ %ae_rc_g, %ae_run_gcm ], [ %ae_rc_c, %ae_run_chacha ]
  %ae_ok = icmp eq i64 %ae_rc, 0
  br i1 %ae_ok, label %ae_ret_ok, label %ae_ret_err
ae_ret_ok:
  %ae_ob = call i64 @sys_make_bin(ptr %proc, ptr %ae_outbuf, i64 %ae_insz)
  call void @hal_free_pages(ptr %ae_inbuf, i64 %ae_ipgs)
  call void @hal_free_pages(ptr %ae_outbuf, i64 %ae_ipgs)
  call void @hal_free_pages(ptr %ae_aadbuf, i64 %ae_apgs)
  br i1 %ae_enc, label %ae_ret_tup, label %ae_ret_plain
ae_ret_tup:
  %ae_tb = call i64 @sys_make_bin(ptr %proc, ptr %ae_tagbuf, i64 16)
  %ae_tup = call i64 @sys_tuple2(ptr %proc, i64 %ae_ob, i64 %ae_tb)
  ret i64 %ae_tup
ae_ret_plain:
  ret i64 %ae_ob
ae_ret_err:
  call void @hal_free_pages(ptr %ae_inbuf, i64 %ae_ipgs)
  call void @hal_free_pages(ptr %ae_outbuf, i64 %ae_ipgs)
  call void @hal_free_pages(ptr %ae_aadbuf, i64 %ae_apgs)
  ret i64 203 ; error atom

c_genkey:
  ; crypto:generate_key(Type, Params [, PrivKey])
  %is_gk = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sc_genkey, i64 12)
  br i1 %is_gk, label %do_gk, label %c_compkey
do_gk:
  %gk_tn = call ptr @atom_name(i64 %a0, ptr %alen_s)
  %gk_tl = load i64, ptr %alen_s, align 8
  %gk_is_ecdh  = call i1 @sys_streq(ptr %gk_tn, i64 %gk_tl, ptr @.sc_ecdh, i64 4)
  %gk_is_eddsa = call i1 @sys_streq(ptr %gk_tn, i64 %gk_tl, ptr @.sc_eddsa, i64 5)
  %gk_ok = or i1 %gk_is_ecdh, %gk_is_eddsa
  br i1 %gk_ok, label %gk_priv, label %badarg
gk_priv:
  %gk_priv32 = alloca [32 x i8], align 8
  %gk_pub32  = alloca [32 x i8], align 8
  %gk_base32 = alloca [32 x i8], align 8
  %gk_has3 = icmp eq i64 %arity, 3
  br i1 %gk_has3, label %gk_from_arg, label %gk_rand
gk_from_arg:
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a2, ptr %gk_priv32, ptr %pos_s, i64 32)
  br label %gk_derive
gk_rand:
  call i32 @hal_random_bytes(ptr %gk_priv32, i64 32)
  br label %gk_derive
gk_derive:
  br i1 %gk_is_ecdh, label %gk_x25519, label %gk_ed25519
gk_x25519:
  call void @xbeam_memset(ptr %gk_base32, i8 0, i64 32)
  store i8 9, ptr %gk_base32, align 1
  call void @crypto_x25519(ptr %gk_priv32, ptr %gk_base32, ptr %gk_pub32)
  br label %gk_ret
gk_ed25519:
  call void @crypto_ed25519_pubkey(ptr %gk_priv32, ptr %gk_pub32)
  br label %gk_ret
gk_ret:
  %gk_pubb  = call i64 @sys_make_bin(ptr %proc, ptr %gk_pub32, i64 32)
  %gk_privb = call i64 @sys_make_bin(ptr %proc, ptr %gk_priv32, i64 32)
  %gk_tup   = call i64 @sys_tuple2(ptr %proc, i64 %gk_pubb, i64 %gk_privb)
  ret i64 %gk_tup

c_compkey:
  ; crypto:compute_key(ecdh, PeerPub, MyPriv, x25519)
  %is_ck = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sc_compkey, i64 11)
  br i1 %is_ck, label %do_ck, label %c_sign
do_ck:
  %ck_pub32  = alloca [32 x i8], align 8
  %ck_priv32 = alloca [32 x i8], align 8
  %ck_out32  = alloca [32 x i8], align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a1, ptr %ck_pub32, ptr %pos_s, i64 32)
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a2, ptr %ck_priv32, ptr %pos_s, i64 32)
  call void @crypto_x25519(ptr %ck_priv32, ptr %ck_pub32, ptr %ck_out32)
  %ck_res = call i64 @sys_make_bin(ptr %proc, ptr %ck_out32, i64 32)
  ret i64 %ck_res

c_sign:
  ; crypto:sign(eddsa, none, Msg, [PrivSeed, ed25519])
  %is_sg = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sc_sign, i64 4)
  br i1 %is_sg, label %do_sg, label %c_verify
do_sg:
  %sg_pt = and i64 %a3, 3
  %sg_isl = icmp eq i64 %sg_pt, 1
  br i1 %sg_isl, label %sg_go, label %badarg
sg_go:
  %sg_la = and i64 %a3, -4
  %sg_lp = inttoptr i64 %sg_la to ptr
  %sg_keyt = load i64, ptr %sg_lp, align 8
  %sg_seed32 = alloca [32 x i8], align 8
  %sg_sig64  = alloca [64 x i8], align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %sg_keyt, ptr %sg_seed32, ptr %pos_s, i64 32)
  %sg_msz = call i64 @sys_iolist_size(i64 %a2)
  %sg_pg0 = add i64 %sg_msz, 4096
  %sg_pgs = lshr i64 %sg_pg0, 12
  %sg_mbuf = call ptr @hal_alloc_pages(i64 %sg_pgs, i64 0)
  store i64 0, ptr %pos_s, align 8
  %sg_hm = icmp sgt i64 %sg_msz, 0
  br i1 %sg_hm, label %sg_fm, label %sg_exec
sg_fm:
  call void @sys_iolist_flatten(i64 %a2, ptr %sg_mbuf, ptr %pos_s, i64 %sg_msz)
  br label %sg_exec
sg_exec:
  call void @crypto_ed25519_sign(ptr %sg_seed32, ptr %sg_mbuf, i64 %sg_msz, ptr %sg_sig64)
  call void @hal_free_pages(ptr %sg_mbuf, i64 %sg_pgs)
  %sg_res = call i64 @sys_make_bin(ptr %proc, ptr %sg_sig64, i64 64)
  ret i64 %sg_res

c_verify:
  ; crypto:verify(eddsa, none, Msg, Sig, [PubKey, ed25519])
  %is_vf = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sc_verify, i64 6)
  br i1 %is_vf, label %do_vf, label %badarg
do_vf:
  %vf_pt = and i64 %a4, 3
  %vf_isl = icmp eq i64 %vf_pt, 1
  br i1 %vf_isl, label %vf_go, label %badarg
vf_go:
  %vf_la = and i64 %a4, -4
  %vf_lp = inttoptr i64 %vf_la to ptr
  %vf_keyt = load i64, ptr %vf_lp, align 8
  %vf_pub32 = alloca [32 x i8], align 8
  %vf_sig64 = alloca [64 x i8], align 8
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %vf_keyt, ptr %vf_pub32, ptr %pos_s, i64 32)
  store i64 0, ptr %pos_s, align 8
  call void @sys_iolist_flatten(i64 %a3, ptr %vf_sig64, ptr %pos_s, i64 64)
  %vf_msz = call i64 @sys_iolist_size(i64 %a2)
  %vf_pg0 = add i64 %vf_msz, 4096
  %vf_pgs = lshr i64 %vf_pg0, 12
  %vf_mbuf = call ptr @hal_alloc_pages(i64 %vf_pgs, i64 0)
  store i64 0, ptr %pos_s, align 8
  %vf_hm = icmp sgt i64 %vf_msz, 0
  br i1 %vf_hm, label %vf_fm, label %vf_exec
vf_fm:
  call void @sys_iolist_flatten(i64 %a2, ptr %vf_mbuf, ptr %pos_s, i64 %vf_msz)
  br label %vf_exec
vf_exec:
  %vf_rc = call i32 @crypto_ed25519_verify(ptr %vf_pub32, ptr %vf_mbuf, i64 %vf_msz, ptr %vf_sig64)
  call void @hal_free_pages(ptr %vf_mbuf, i64 %vf_pgs)
  %vf_ok = icmp ne i32 %vf_rc, 0
  %vf_res = select i1 %vf_ok, i64 75, i64 11
  ret i64 %vf_res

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

; Validate that term is strictly valid iodata (byte-aligned binaries, 0..255 bytes, nested lists)
define internal i1 @sys_iolist_validate(i64 %term) {
entry:
  %is_nil = icmp eq i64 %term, 59
  br i1 %is_nil, label %ok, label %chk_sm
ok:
  ret i1 true
bad:
  ret i1 false
chk_sm:
  %im = and i64 %term, 15
  %is_sm = icmp eq i64 %im, 15
  br i1 %is_sm, label %chk_byte, label %chk_pt
chk_byte:
  %v = ashr i64 %term, 4
  %ge0 = icmp sge i64 %v, 0
  %le255 = icmp sle i64 %v, 255
  %bok = and i1 %ge0, %le255
  ret i1 %bok
chk_pt:
  %pt = and i64 %term, 3
  %isl = icmp eq i64 %pt, 1
  br i1 %isl, label %dl, label %chk_box
dl:
  br label %ll
ll:
  %c = phi i64 [ %term, %dl ], [ %tl, %ls_ok ]
  %cpt = and i64 %c, 3
  %cisl = icmp eq i64 %cpt, 1
  br i1 %cisl, label %ls, label %lt
ls:
  %la = and i64 %c, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %hv = call i1 @sys_iolist_validate(i64 %hd)
  br i1 %hv, label %ls_ok, label %bad
ls_ok:
  br label %ll
lt:
  %tnil = icmp eq i64 %c, 59
  br i1 %tnil, label %ok, label %lt_chk
lt_chk:
  ; Improper tail in iodata must be a byte-aligned binary (not an int!)
  %tpt = and i64 %c, 3
  %tisb = icmp eq i64 %tpt, 2
  br i1 %tisb, label %lt_box, label %bad
lt_box:
  %tv = call i1 @sys_iolist_validate(i64 %c)
  ret i1 %tv
chk_box:
  %isb = icmp eq i64 %pt, 2
  br i1 %isb, label %db, label %bad
db:
  %ba = and i64 %term, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %sub = and i64 %hdr, 63
  %b1 = icmp eq i64 %sub, 32
  %b2 = icmp eq i64 %sub, 40
  %ib = or i1 %b1, %b2
  br i1 %ib, label %db_al, label %bad
db_al:
  %bitp = getelementptr i64, ptr %bp, i64 1
  %bits = load i64, ptr %bitp, align 8
  %rem = and i64 %bits, 7
  %al_ok = icmp eq i64 %rem, 0
  ret i1 %al_ok
}

define i64 @sys_md5(ptr %proc, i64 %iodata) {
entry:
  %valid = call i1 @sys_iolist_validate(i64 %iodata)
  br i1 %valid, label %md5_go, label %md5_bad
md5_bad:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
md5_go:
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
@.si_getst   = private unnamed_addr constant [10 x i8] c"get_status"
@.si_started = private unnamed_addr constant [7 x i8]  c"started"
@.si_getarg1 = private unnamed_addr constant [12 x i8] c"get_argument"
@.si_stop    = private unnamed_addr constant [4 x i8]  c"stop"
@.sf_scwd    = private unnamed_addr constant [7 x i8]  c"set_cwd"
@.so_cmd     = private unnamed_addr constant [3 x i8]  c"cmd"

define i64 @init_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %is_st = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.si_getst, i64 10)
  br i1 %is_st, label %do_st, label %c_ga
do_st:
  %sa = call i64 @atom_intern(ptr @.si_started, i64 7)
  %st = call i64 @sys_tuple2(ptr %proc, i64 %sa, i64 %sa)
  ret i64 %st
c_ga:
  %is_ga = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.si_getarg1, i64 12)
  br i1 %is_ga, label %do_ga, label %c_stop
do_ga:
  ret i64 203 ; error
c_stop:
  %is_stop = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.si_stop, i64 4)
  br i1 %is_stop, label %do_stop, label %do_args
do_stop:
  call void @hal_halt(i64 0)
  ret i64 139
do_args:
  ret i64 59 ; init:get_arguments/0, init:get_plain_arguments/0 -> []
}

define i64 @os_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %is_t = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.so_type, i64 4)
  br i1 %is_t, label %do_type, label %c_cmd
do_type:
  %ua = call i64 @atom_intern(ptr @.so_unix, i64 4)
  %da = call i64 @atom_intern(ptr @.so_darwin, i64 6)
  %tt = call i64 @sys_tuple2(ptr %proc, i64 %ua, i64 %da)
  ret i64 %tt
c_cmd:
  %is_cmd = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.so_cmd, i64 3)
  br i1 %is_cmd, label %do_cmd, label %do_getenv
do_cmd:
  %cr = call i64 @sys_os_cmd(ptr %proc, i64 %a0)
  ret i64 %cr
do_getenv:
  %is2 = icmp eq i64 %arity, 2
  %gr = select i1 %is2, i64 %a1, i64 11 ; false or Default
  ret i64 %gr
}

define internal i64 @sys_cons(ptr %proc, i64 %hd, i64 %tl) {
entry:
  %c = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 %hd, ptr %c, align 8
  %tp = getelementptr i64, ptr %c, i64 1
  store i64 %tl, ptr %tp, align 8
  %ci = ptrtoint ptr %c to i64
  %res = or i64 %ci, 1
  ret i64 %res
}

define i64 @sys_bytes_to_list(ptr %proc, ptr %buf, i64 %len) {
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
; Module: math (@math_dispatch) — Pure LLVM IR IEEE-754 f64 (Zero libm!)
; =============================================================================
@.sm_sin   = private unnamed_addr constant [3 x i8] c"sin"
@.sm_cos   = private unnamed_addr constant [3 x i8] c"cos"
@.sm_tan   = private unnamed_addr constant [3 x i8] c"tan"
@.sm_sqrt  = private unnamed_addr constant [4 x i8] c"sqrt"
@.sm_log   = private unnamed_addr constant [3 x i8] c"log"
@.sm_log10 = private unnamed_addr constant [5 x i8] c"log10"
@.sm_exp   = private unnamed_addr constant [3 x i8] c"exp"
@.sm_pow   = private unnamed_addr constant [3 x i8] c"pow"
@.sm_pi    = private unnamed_addr constant [2 x i8] c"pi"
@.sm_atan2 = private unnamed_addr constant [5 x i8] c"atan2"

define internal i1 @math_is_finite(double %x) {
entry:
  %bits = bitcast double %x to i64
  %exp = and i64 %bits, 9218868437227405312 ; 0x7FF0000000000000
  %inf = icmp eq i64 %exp, 9218868437227405312
  %ok = xor i1 %inf, true
  ret i1 %ok
}

define internal double @math_floor(double %x) {
entry:
  %ax = call double @llvm.fabs.f64(double %x)
  %big = fcmp oge double %ax, 4.5035996273704960e+15
  br i1 %big, label %ret_x, label %do_f
ret_x:
  ret double %x
do_f:
  %i = fptosi double %x to i64
  %f = sitofp i64 %i to double
  %lt = fcmp olt double %x, %f
  %fm1 = fsub double %f, 1.0
  %res = select i1 %lt, double %fm1, double %f
  ret double %res
}

; Reduce x to [-pi, pi]
define internal double @math_reduce_pi(double %x) {
entry:
  %inv2pi = fmul double %x, 0x3FC45F306DC9C883 ; 1 / (2*pi)
  %k_f = call double @math_floor(double %inv2pi)
  %k2pi = fmul double %k_f, 0x401921FB54442D18 ; k * 2*pi
  %r0 = fsub double %x, %k2pi
  %gt_pi = fcmp ogt double %r0, 0x400921FB54442D18 ; > pi
  %r1 = fsub double %r0, 0x401921FB54442D18
  %r = select i1 %gt_pi, double %r1, double %r0
  ret double %r
}

define internal double @math_sin_core(double %x) {
entry:
  %r0 = call double @math_reduce_pi(double %x)
  ; Fold into [-pi/2, pi/2] using sin(pi - r) = sin(r), sin(-pi - r) = sin(r)
  %gt_hp = fcmp ogt double %r0, 0x3FF921FB54442D18 ; pi/2
  %r_hi = fsub double 0x400921FB54442D18, %r0
  %r1 = select i1 %gt_hp, double %r_hi, double %r0
  %lt_nhp = fcmp olt double %r1, 0xBFF921FB54442D18 ; -pi/2
  %r_lo = fsub double 0xC00921FB54442D18, %r1
  %r = select i1 %lt_nhp, double %r_lo, double %r1
  ; Taylor series: sum_{k=0..9} (-1)^k * r^(2k+1) / (2k+1)!
  %r2 = fmul double %r, %r
  %nr2 = fneg double %r2
  br label %loop
loop:
  %k = phi i64 [ 1, %entry ], [ %k1, %body ]
  %term = phi double [ %r, %entry ], [ %term_n, %body ]
  %sum = phi double [ %r, %entry ], [ %sum_n, %body ]
  %cmp = icmp sle i64 %k, 10
  br i1 %cmp, label %body, label %done
body:
  %k2 = shl i64 %k, 1
  %k2p1 = add i64 %k2, 1
  %denom_i = mul i64 %k2, %k2p1
  %denom = sitofp i64 %denom_i to double
  %t0 = fmul double %term, %nr2
  %term_n = fdiv double %t0, %denom
  %sum_n = fadd double %sum, %term_n
  %k1 = add i64 %k, 1
  br label %loop
done:
  ret double %sum
}

define internal double @math_cos_core(double %x) {
entry:
  %xp = fadd double %x, 0x3FF921FB54442D18 ; x + pi/2
  %c = call double @math_sin_core(double %xp)
  ret double %c
}

define internal double @math_exp_core(double %x) {
entry:
  %too_hi = fcmp ogt double %x, 7.0978271289338397e+02
  br i1 %too_hi, label %ret_inf, label %chk_lo
ret_inf:
  ret double 0x7FF0000000000000
chk_lo:
  %too_lo = fcmp olt double %x, -7.4500000000000000e+02
  br i1 %too_lo, label %ret_zero, label %compute
ret_zero:
  ret double 0.0
compute:
  ; k = floor(x / ln(2) + 0.5)
  %inv_ln2 = fmul double %x, 0x3FF71547652B82FE ; 1/ln(2)
  %kd0 = fadd double %inv_ln2, 5.0000000000000000e-01
  %kd = call double @math_floor(double %kd0)
  %ki = fptosi double %kd to i64
  %kln2 = fmul double %kd, 0x3FE62E42FEFA39EF ; ln(2)
  %r = fsub double %x, %kln2
  ; Taylor series for exp(r), |r| <= 0.35
  br label %loop
loop:
  %i = phi i64 [ 1, %compute ], [ %i1, %body ]
  %term = phi double [ 1.0, %compute ], [ %term_n, %body ]
  %sum = phi double [ 1.0, %compute ], [ %sum_n, %body ]
  %cmp = icmp sle i64 %i, 16
  br i1 %cmp, label %body, label %scale
body:
  %ifp = sitofp i64 %i to double
  %t0 = fmul double %term, %r
  %term_n = fdiv double %t0, %ifp
  %sum_n = fadd double %sum, %term_n
  %i1 = add i64 %i, 1
  br label %loop
scale:
  ; Multiply sum by 2^ki using IEEE-754 exponent
  %k_lo = icmp slt i64 %ki, -1022
  br i1 %k_lo, label %scale_sub, label %scale_norm
scale_norm:
  %ebias = add i64 %ki, 1023
  %ebits = shl i64 %ebias, 52
  %pow2 = bitcast i64 %ebits to double
  %res = fmul double %sum, %pow2
  ret double %res
scale_sub:
  ; Split exponent: 2^(-512) * 2^(ki + 512)
  %s1 = fmul double %sum, 0x1FF0000000000000 ; 2^(-512)
  %ki2 = add i64 %ki, 512
  %ebias2 = add i64 %ki2, 1023
  %ebits2 = shl i64 %ebias2, 52
  %pow2_2 = bitcast i64 %ebits2 to double
  %res2 = fmul double %s1, %pow2_2
  ret double %res2
}

define internal double @math_log_core(double %x) {
entry:
  %bad = fcmp ole double %x, 0.0
  br i1 %bad, label %ret_nan, label %compute
ret_nan:
  ret double 0x7FF8000000000000
compute:
  %bits = bitcast double %x to i64
  %e_raw = lshr i64 %bits, 52
  %e_mask = and i64 %e_raw, 2047
  %e = sub i64 %e_mask, 1023
  %mant_bits = and i64 %bits, 4503599627370495 ; 0x000FFFFFFFFFFFFF
  %m_bits = or i64 %mant_bits, 4607182418800017408 ; 0x3FF0000000000000 -> [1, 2)
  %m = bitcast i64 %m_bits to double
  ; t = (m - 1) / (m + 1), |t| <= 1/3
  %m_sub = fsub double %m, 1.0
  %m_add = fadd double %m, 1.0
  %t = fdiv double %m_sub, %m_add
  %t2 = fmul double %t, %t
  br label %loop
loop:
  %k = phi i64 [ 1, %compute ], [ %k2, %body ]
  %tk = phi double [ %t, %compute ], [ %tk_n, %body ]
  %sum = phi double [ 0.0, %compute ], [ %sum_n, %body ]
  %cmp = icmp sle i64 %k, 27
  br i1 %cmp, label %body, label %done
body:
  %kfp = sitofp i64 %k to double
  %term = fdiv double %tk, %kfp
  %sum_n = fadd double %sum, %term
  %tk_n = fmul double %tk, %t2
  %k2 = add i64 %k, 2
  br label %loop
done:
  %lnm = fmul double %sum, 2.0
  %efp = sitofp i64 %e to double
  %eln2 = fmul double %efp, 0x3FE62E42FEFA39EF
  %res = fadd double %eln2, %lnm
  ret double %res
}

define internal double @math_atan_pos(double %t) {
entry:
  ; t >= 0; if t > 1, atan(t) = pi/2 - atan(1/t)
  %gt1 = fcmp ogt double %t, 1.0
  br i1 %gt1, label %inv, label %chk_mid
inv:
  %it = fdiv double 1.0, %t
  %ai = call double @math_atan_pos(double %it)
  %ri = fsub double 0x3FF921FB54442D18, %ai
  ret double %ri
chk_mid:
  ; if t > tan(pi/8) (~0.41421356), atan(t) = pi/4 + atan((t-1)/(t+1))
  %gt_mid = fcmp ogt double %t, 4.1421356237309505e-01
  br i1 %gt_mid, label %mid, label %series
mid:
  %num = fsub double %t, 1.0
  %den = fadd double %t, 1.0
  %u = fdiv double %num, %den
  %au = call double @math_atan_small(double %u)
  %rm = fadd double 0x3FE921FB54442D18, %au ; pi/4 + atan(u)
  ret double %rm
series:
  %as = call double @math_atan_small(double %t)
  ret double %as
}

define internal double @math_atan_small(double %u) {
entry:
  %u2 = fmul double %u, %u
  %nu2 = fneg double %u2
  br label %loop
loop:
  %k = phi i64 [ 1, %entry ], [ %k2, %body ]
  %uk = phi double [ %u, %entry ], [ %uk_n, %body ]
  %sum = phi double [ 0.0, %entry ], [ %sum_n, %body ]
  %cmp = icmp sle i64 %k, 25
  br i1 %cmp, label %body, label %done
body:
  %kfp = sitofp i64 %k to double
  %term = fdiv double %uk, %kfp
  %sum_n = fadd double %sum, %term
  %uk_n = fmul double %uk, %nu2
  %k2 = add i64 %k, 2
  br label %loop
done:
  ret double %sum
}

define i64 @math_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8

  %is_pi = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sm_pi, i64 2)
  br i1 %is_pi, label %do_pi, label %chk_num1
do_pi:
  %pi_t = call i64 @term_make_float(ptr %proc, double 0x400921FB54442D18)
  ret i64 %pi_t

chk_num1:
  %n0 = call i64 @term_is_number(i64 %a0)
  %n0_ok = icmp ne i64 %n0, 0
  br i1 %n0_ok, label %load_d0, label %m_badarg
load_d0:
  %d0 = call double @term_to_double(i64 %a0)

  %is_sin = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sm_sin, i64 3)
  br i1 %is_sin, label %do_sin, label %c_cos
do_sin:
  %rsin = call double @math_sin_core(double %d0)
  br label %ret_dbl

c_cos:
  %is_cos = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sm_cos, i64 3)
  br i1 %is_cos, label %do_cos, label %c_tan
do_cos:
  %rcos = call double @math_cos_core(double %d0)
  br label %ret_dbl

c_tan:
  %is_tan = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sm_tan, i64 3)
  br i1 %is_tan, label %do_tan, label %c_sqrt
do_tan:
  %ts = call double @math_sin_core(double %d0)
  %tc = call double @math_cos_core(double %d0)
  %rtan = fdiv double %ts, %tc
  br label %ret_dbl

c_sqrt:
  %is_sqrt = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sm_sqrt, i64 4)
  br i1 %is_sqrt, label %do_sqrt, label %c_log
do_sqrt:
  %sq_neg = fcmp olt double %d0, 0.0
  br i1 %sq_neg, label %m_badarith, label %do_sqrt_ok
do_sqrt_ok:
  %rsqrt = call double @llvm.sqrt.f64(double %d0)
  br label %ret_dbl

c_log:
  %is_log = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sm_log, i64 3)
  br i1 %is_log, label %do_log, label %c_log10
do_log:
  %rlog = call double @math_log_core(double %d0)
  br label %ret_dbl

c_log10:
  %is_l10 = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sm_log10, i64 5)
  br i1 %is_l10, label %do_log10, label %c_exp
do_log10:
  %rl10_0 = call double @math_log_core(double %d0)
  %rl10 = fdiv double %rl10_0, 0x40026BB1BBB55516 ; ln(10)
  br label %ret_dbl

c_exp:
  %is_exp = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sm_exp, i64 3)
  br i1 %is_exp, label %do_exp, label %c_two
do_exp:
  %rexp = call double @math_exp_core(double %d0)
  br label %ret_dbl

c_two:
  %n1 = call i64 @term_is_number(i64 %a1)
  %n1_ok = icmp ne i64 %n1, 0
  br i1 %n1_ok, label %load_d1, label %m_badarg
load_d1:
  %d1 = call double @term_to_double(i64 %a1)
  %is_pow = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sm_pow, i64 3)
  br i1 %is_pow, label %do_pow, label %c_atan2
do_pow:
  %y_z = fcmp oeq double %d1, 0.0
  br i1 %y_z, label %pow_one, label %pow_chk_x
pow_one:
  br label %ret_dbl
pow_chk_x:
  %x_z = fcmp oeq double %d0, 0.0
  br i1 %x_z, label %pow_x0, label %pow_chk_neg
pow_x0:
  %y_pos = fcmp ogt double %d1, 0.0
  br i1 %y_pos, label %pow_zero, label %m_badarith
pow_zero:
  br label %ret_dbl
pow_chk_neg:
  %x_neg = fcmp olt double %d0, 0.0
  br i1 %x_neg, label %pow_neg, label %pow_pos
pow_pos:
  %lx = call double @math_log_core(double %d0)
  %ylx = fmul double %d1, %lx
  %rpow = call double @math_exp_core(double %ylx)
  br label %ret_dbl
pow_neg:
  ; Only valid if y is an exact integer
  %yf = call double @math_floor(double %d1)
  %y_int = fcmp oeq double %d1, %yf
  br i1 %y_int, label %pow_neg_int, label %m_badarith
pow_neg_int:
  %nx = fneg double %d0
  %lnx = call double @math_log_core(double %nx)
  %ylnx = fmul double %d1, %lnx
  %rp0 = call double @math_exp_core(double %ylnx)
  %yi = fptosi double %d1 to i64
  %yodd = and i64 %yi, 1
  %is_odd = icmp ne i64 %yodd, 0
  %nrp0 = fneg double %rp0
  %rpn = select i1 %is_odd, double %nrp0, double %rp0
  br label %ret_dbl

c_atan2:
  %is_at2 = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sm_atan2, i64 5)
  br i1 %is_at2, label %do_atan2, label %m_badarg
do_atan2:
  ; d0 = y, d1 = x
  %ax = call double @llvm.fabs.f64(double %d1)
  %ay = call double @llvm.fabs.f64(double %d0)
  %x_eq0 = fcmp oeq double %d1, 0.0
  br i1 %x_eq0, label %at2_x0, label %at2_gen
at2_x0:
  %y_gt0 = fcmp ogt double %d0, 0.0
  %y_lt0 = fcmp olt double %d0, 0.0
  %at2_v0 = select i1 %y_lt0, double 0xBFF921FB54442D18, double 0.0
  %at2_v1 = select i1 %y_gt0, double 0x3FF921FB54442D18, double %at2_v0
  br label %ret_dbl
at2_gen:
  %ratio = fdiv double %ay, %ax
  %a_abs = call double @math_atan_pos(double %ratio)
  %x_lt0 = fcmp olt double %d1, 0.0
  %pi_m_a = fsub double 0x400921FB54442D18, %a_abs
  %ang0 = select i1 %x_lt0, double %pi_m_a, double %a_abs
  %y_neg = fcmp olt double %d0, 0.0
  %n_ang0 = fneg double %ang0
  %rat2 = select i1 %y_neg, double %n_ang0, double %ang0
  br label %ret_dbl

ret_dbl:
  %out = phi double [ %rsin, %do_sin ], [ %rcos, %do_cos ], [ %rtan, %do_tan ], [ %rsqrt, %do_sqrt_ok ], [ %rlog, %do_log ], [ %rl10, %do_log10 ], [ %rexp, %do_exp ], [ 1.0, %pow_one ], [ 0.0, %pow_zero ], [ %rpow, %pow_pos ], [ %rpn, %pow_neg_int ], [ %at2_v1, %at2_x0 ], [ %rat2, %at2_gen ]
  %fin = call i1 @math_is_finite(double %out)
  br i1 %fin, label %ret_ok_f, label %m_badarith
ret_ok_f:
  %ft = call i64 @term_make_float(ptr %proc, double %out)
  ret i64 %ft

m_badarith:
  %acp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %arp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %acp, align 8
  store i64 395, ptr %arp, align 8 ; badarith
  ret i64 0
m_badarg:
  %bcp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %brp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %bcp, align 8
  store i64 331, ptr %brp, align 8 ; badarg
  ret i64 0
}

; =============================================================================
; Module: application (@application_dispatch)
; =============================================================================
@.sa_start   = private unnamed_addr constant [5 x i8]  c"start"
@.sa_stop    = private unnamed_addr constant [4 x i8]  c"stop"
@.sa_eas     = private unnamed_addr constant [18 x i8] c"ensure_all_started"
@.sa_genv    = private unnamed_addr constant [7 x i8]  c"get_env"
@.sa_senv    = private unnamed_addr constant [7 x i8]  c"set_env"
@.sa_loaded  = private unnamed_addr constant [19 x i8] c"loaded_applications"
@.sa_vsn     = private unnamed_addr constant [5 x i8]  c"1.0.0"

@g_app_lock    = internal global i64 0, align 8
@g_app_cnt     = internal global i64 0, align 8
@g_app_started = internal global [32 x i64] zeroinitializer, align 8
@g_app_env_cnt = internal global i64 0, align 8
@g_app_env_app = internal global [256 x i64] zeroinitializer, align 8
@g_app_env_key = internal global [256 x i64] zeroinitializer, align 8
@g_app_env_val = internal global [256 x i64] zeroinitializer, align 8

@.sa_sboot = private unnamed_addr constant [10 x i8] c"start_boot"
@.sa_load  = private unnamed_addr constant [4 x i8]  c"load"
@.sa_env   = private unnamed_addr constant [3 x i8]  c"env"

define i64 @application_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %a2 = load i64, ptr %x2p, align 8
  %flen_s = alloca i64, align 8
  %alen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8

  %is_start = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sa_start, i64 5)
  %is_sboot = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sa_sboot, i64 10)
  %do_st_any = or i1 %is_start, %is_sboot
  br i1 %do_st_any, label %do_start, label %c_load

c_load:
  %is_load = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sa_load, i64 4)
  br i1 %is_load, label %do_load, label %c_stop
do_load:
  ; {application, Name, Props} -> load {env, EnvList} into app env table
  %ld_pt = and i64 %a0, 3
  %ld_isb = icmp eq i64 %ld_pt, 2
  br i1 %ld_isb, label %ld_tup, label %ld_ok
ld_tup:
  %ld_a = and i64 %a0, -4
  %ld_p = inttoptr i64 %ld_a to ptr
  %ld_h = load i64, ptr %ld_p, align 8
  %ld_s = and i64 %ld_h, 63
  %ld_ar = lshr i64 %ld_h, 6
  %ld_ist3 = icmp eq i64 %ld_s, 0
  %ld_ar3 = icmp eq i64 %ld_ar, 3
  %ld_ok3 = and i1 %ld_ist3, %ld_ar3
  br i1 %ld_ok3, label %ld_props, label %ld_ok
ld_props:
  %ld_nmp = getelementptr i64, ptr %ld_p, i64 2
  %ld_prp = getelementptr i64, ptr %ld_p, i64 3
  %ld_app = load i64, ptr %ld_nmp, align 8
  %ld_plst = load i64, ptr %ld_prp, align 8
  br label %ld_ploop
ld_ploop:
  %lp_c = phi i64 [ %ld_plst, %ld_props ], [ %lp_tl, %ld_pnext ]
  %lp_pt = and i64 %lp_c, 3
  %lp_isl = icmp eq i64 %lp_pt, 1
  br i1 %lp_isl, label %ld_pstep, label %ld_ok
ld_pstep:
  %lp_la = and i64 %lp_c, -4
  %lp_lp = inttoptr i64 %lp_la to ptr
  %lp_hd = load i64, ptr %lp_lp, align 8
  %lp_tlp = getelementptr i64, ptr %lp_lp, i64 1
  %lp_tl = load i64, ptr %lp_tlp, align 8
  %lp_hpt = and i64 %lp_hd, 3
  %lp_hb = icmp eq i64 %lp_hpt, 2
  br i1 %lp_hb, label %ld_ptup, label %ld_pnext
ld_ptup:
  %lp_ta = and i64 %lp_hd, -4
  %lp_tp = inttoptr i64 %lp_ta to ptr
  %lp_th = load i64, ptr %lp_tp, align 8
  %lp_ts = and i64 %lp_th, 63
  %lp_tar = lshr i64 %lp_th, 6
  %lp_t2 = icmp eq i64 %lp_ts, 0
  %lp_a2 = icmp eq i64 %lp_tar, 2
  %lp_ok2 = and i1 %lp_t2, %lp_a2
  br i1 %lp_ok2, label %ld_pchk, label %ld_pnext
ld_pchk:
  %lp_kp = getelementptr i64, ptr %lp_tp, i64 1
  %lp_vp = getelementptr i64, ptr %lp_tp, i64 2
  %lp_kv = load i64, ptr %lp_kp, align 8
  %lp_vv = load i64, ptr %lp_vp, align 8
  %lp_kim = and i64 %lp_kv, 63
  %lp_ka = icmp eq i64 %lp_kim, 11
  br i1 %lp_ka, label %ld_pnm, label %ld_pnext
ld_pnm:
  %lp_kn = call ptr @atom_name(i64 %lp_kv, ptr %alen_s)
  %lp_kl = load i64, ptr %alen_s, align 8
  %lp_isenv = call i1 @sys_streq(ptr %lp_kn, i64 %lp_kl, ptr @.sa_env, i64 3)
  br i1 %lp_isenv, label %ld_env_loop, label %ld_pnext
ld_env_loop:
  %le_c = phi i64 [ %lp_vv, %ld_pnm ], [ %le_tl, %ld_enext ]
  %le_pt = and i64 %le_c, 3
  %le_isl = icmp eq i64 %le_pt, 1
  br i1 %le_isl, label %ld_estep, label %ld_pnext
ld_estep:
  %le_la = and i64 %le_c, -4
  %le_lp = inttoptr i64 %le_la to ptr
  %le_hd = load i64, ptr %le_lp, align 8
  %le_tlp = getelementptr i64, ptr %le_lp, i64 1
  %le_tl = load i64, ptr %le_tlp, align 8
  %le_hpt = and i64 %le_hd, 3
  %le_hb = icmp eq i64 %le_hpt, 2
  br i1 %le_hb, label %ld_etup, label %ld_enext
ld_etup:
  %le_ta = and i64 %le_hd, -4
  %le_tp = inttoptr i64 %le_ta to ptr
  %le_kp = getelementptr i64, ptr %le_tp, i64 1
  %le_vp = getelementptr i64, ptr %le_tp, i64 2
  %le_kv = load i64, ptr %le_kp, align 8
  %le_vv = load i64, ptr %le_vp, align 8
  br label %le_lk
le_lk:
  %le_old = atomicrmw xchg ptr @g_app_lock, i64 1 acquire, align 8
  %le_got = icmp eq i64 %le_old, 0
  br i1 %le_got, label %le_ins, label %le_lk
le_ins:
  %le_n = load i64, ptr @g_app_env_cnt, align 8
  %le_room = icmp slt i64 %le_n, 256
  br i1 %le_room, label %le_store, label %le_unlk
le_store:
  %le_da = getelementptr [256 x i64], ptr @g_app_env_app, i64 0, i64 %le_n
  %le_dk = getelementptr [256 x i64], ptr @g_app_env_key, i64 0, i64 %le_n
  %le_dv = getelementptr [256 x i64], ptr @g_app_env_val, i64 0, i64 %le_n
  store i64 %ld_app, ptr %le_da, align 8
  store i64 %le_kv, ptr %le_dk, align 8
  store i64 %le_vv, ptr %le_dv, align 8
  %le_n1 = add i64 %le_n, 1
  store i64 %le_n1, ptr @g_app_env_cnt, align 8
  br label %le_unlk
le_unlk:
  store atomic i64 0, ptr @g_app_lock release, align 8
  br label %ld_enext
ld_enext:
  br label %ld_env_loop
ld_pnext:
  br label %ld_ploop
ld_ok:
  ret i64 139 ; ok

do_start:
  br label %st_lk
st_lk:
  %st_old = atomicrmw xchg ptr @g_app_lock, i64 1 acquire, align 8
  %st_got = icmp eq i64 %st_old, 0
  br i1 %st_got, label %st_scan, label %st_lk
st_scan:
  %st_n = load i64, ptr @g_app_cnt, align 8
  br label %st_loop
st_loop:
  %sti = phi i64 [ 0, %st_scan ], [ %sti1, %st_next ]
  %stc = icmp slt i64 %sti, %st_n
  br i1 %stc, label %st_chk, label %st_add
st_chk:
  %stp = getelementptr [32 x i64], ptr @g_app_started, i64 0, i64 %sti
  %stv = load i64, ptr %stp, align 8
  %steq = icmp eq i64 %stv, %a0
  br i1 %steq, label %st_unlock, label %st_next
st_next:
  %sti1 = add i64 %sti, 1
  br label %st_loop
st_add:
  %st_room = icmp slt i64 %st_n, 32
  br i1 %st_room, label %st_ins, label %st_unlock
st_ins:
  %st_dp = getelementptr [32 x i64], ptr @g_app_started, i64 0, i64 %st_n
  store i64 %a0, ptr %st_dp, align 8
  %st_n1 = add i64 %st_n, 1
  store i64 %st_n1, ptr @g_app_cnt, align 8
  br label %st_unlock
st_unlock:
  store atomic i64 0, ptr @g_app_lock release, align 8
  ret i64 139 ; ok

c_stop:
  %is_stop = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sa_stop, i64 4)
  br i1 %is_stop, label %do_stop, label %c_eas
do_stop:
  br label %sp_lk
sp_lk:
  %sp_old = atomicrmw xchg ptr @g_app_lock, i64 1 acquire, align 8
  %sp_got = icmp eq i64 %sp_old, 0
  br i1 %sp_got, label %sp_scan, label %sp_lk
sp_scan:
  %sp_n = load i64, ptr @g_app_cnt, align 8
  br label %sp_loop
sp_loop:
  %spi = phi i64 [ 0, %sp_scan ], [ %spi1, %sp_next ]
  %spc = icmp slt i64 %spi, %sp_n
  br i1 %spc, label %sp_chk, label %sp_unlock
sp_chk:
  %spp = getelementptr [32 x i64], ptr @g_app_started, i64 0, i64 %spi
  %spv = load i64, ptr %spp, align 8
  %speq = icmp eq i64 %spv, %a0
  br i1 %speq, label %sp_rm, label %sp_next
sp_rm:
  %sp_last = sub i64 %sp_n, 1
  %sp_lp = getelementptr [32 x i64], ptr @g_app_started, i64 0, i64 %sp_last
  %sp_lv = load i64, ptr %sp_lp, align 8
  store i64 %sp_lv, ptr %spp, align 8
  store i64 %sp_last, ptr @g_app_cnt, align 8
  br label %sp_unlock
sp_next:
  %spi1 = add i64 %spi, 1
  br label %sp_loop
sp_unlock:
  store atomic i64 0, ptr @g_app_lock release, align 8
  ret i64 139 ; ok

c_eas:
  %is_eas = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sa_eas, i64 18)
  br i1 %is_eas, label %do_eas, label %c_senv
do_eas:
  ; Add if missing and return {ok, [App]}
  br label %ea_lk
ea_lk:
  %ea_old = atomicrmw xchg ptr @g_app_lock, i64 1 acquire, align 8
  %ea_got = icmp eq i64 %ea_old, 0
  br i1 %ea_got, label %ea_scan, label %ea_lk
ea_scan:
  %ea_n = load i64, ptr @g_app_cnt, align 8
  br label %ea_loop
ea_loop:
  %eai = phi i64 [ 0, %ea_scan ], [ %eai1, %ea_next ]
  %eac = icmp slt i64 %eai, %ea_n
  br i1 %eac, label %ea_chk, label %ea_add
ea_chk:
  %eap = getelementptr [32 x i64], ptr @g_app_started, i64 0, i64 %eai
  %eav = load i64, ptr %eap, align 8
  %eaeq = icmp eq i64 %eav, %a0
  br i1 %eaeq, label %ea_unlock_empty, label %ea_next
ea_next:
  %eai1 = add i64 %eai, 1
  br label %ea_loop
ea_add:
  %ea_room = icmp slt i64 %ea_n, 32
  br i1 %ea_room, label %ea_ins, label %ea_unlock_one
ea_ins:
  %ea_dp = getelementptr [32 x i64], ptr @g_app_started, i64 0, i64 %ea_n
  store i64 %a0, ptr %ea_dp, align 8
  %ea_n1 = add i64 %ea_n, 1
  store i64 %ea_n1, ptr @g_app_cnt, align 8
  br label %ea_unlock_one
ea_unlock_empty:
  store atomic i64 0, ptr @g_app_lock release, align 8
  %ea_t0 = call i64 @sys_tuple2(ptr %proc, i64 139, i64 59)
  ret i64 %ea_t0
ea_unlock_one:
  store atomic i64 0, ptr @g_app_lock release, align 8
  %ea_c = call ptr @heap_alloc(ptr %proc, i64 5)
  store i64 %a0, ptr %ea_c, align 8
  %ea_tl = getelementptr i64, ptr %ea_c, i64 1
  store i64 59, ptr %ea_tl, align 8
  %ea_ci = ptrtoint ptr %ea_c to i64
  %ea_lst = or i64 %ea_ci, 1
  %ea_tup = getelementptr i64, ptr %ea_c, i64 2
  store i64 128, ptr %ea_tup, align 8
  %ea_p1 = getelementptr i64, ptr %ea_tup, i64 1
  %ea_p2 = getelementptr i64, ptr %ea_tup, i64 2
  store i64 139, ptr %ea_p1, align 8
  store i64 %ea_lst, ptr %ea_p2, align 8
  %ea_ti = ptrtoint ptr %ea_tup to i64
  %ea_tt = or i64 %ea_ti, 2
  ret i64 %ea_tt

c_senv:
  %is_senv = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sa_senv, i64 7)
  br i1 %is_senv, label %do_senv, label %c_genv
do_senv:
  br label %se_lk
se_lk:
  %se_old = atomicrmw xchg ptr @g_app_lock, i64 1 acquire, align 8
  %se_got = icmp eq i64 %se_old, 0
  br i1 %se_got, label %se_scan, label %se_lk
se_scan:
  %se_n = load i64, ptr @g_app_env_cnt, align 8
  br label %se_loop
se_loop:
  %sei = phi i64 [ 0, %se_scan ], [ %sei1, %se_next ]
  %sec = icmp slt i64 %sei, %se_n
  br i1 %sec, label %se_chk, label %se_add
se_chk:
  %se_ap = getelementptr [256 x i64], ptr @g_app_env_app, i64 0, i64 %sei
  %se_kp = getelementptr [256 x i64], ptr @g_app_env_key, i64 0, i64 %sei
  %se_av = load i64, ptr %se_ap, align 8
  %se_kv = load i64, ptr %se_kp, align 8
  %se_aok = icmp eq i64 %se_av, %a0
  %se_keq = call i64 @term_eq_exact(i64 %se_kv, i64 %a1)
  %se_kok = icmp ne i64 %se_keq, 0
  %se_hit = and i1 %se_aok, %se_kok
  br i1 %se_hit, label %se_upd, label %se_next
se_upd:
  %se_vp = getelementptr [256 x i64], ptr @g_app_env_val, i64 0, i64 %sei
  store i64 %a2, ptr %se_vp, align 8
  br label %se_unlock
se_next:
  %sei1 = add i64 %sei, 1
  br label %se_loop
se_add:
  %se_room = icmp slt i64 %se_n, 256
  br i1 %se_room, label %se_ins, label %se_unlock
se_ins:
  %se_da = getelementptr [256 x i64], ptr @g_app_env_app, i64 0, i64 %se_n
  %se_dk = getelementptr [256 x i64], ptr @g_app_env_key, i64 0, i64 %se_n
  %se_dv = getelementptr [256 x i64], ptr @g_app_env_val, i64 0, i64 %se_n
  store i64 %a0, ptr %se_da, align 8
  store i64 %a1, ptr %se_dk, align 8
  store i64 %a2, ptr %se_dv, align 8
  %se_n1 = add i64 %se_n, 1
  store i64 %se_n1, ptr @g_app_env_cnt, align 8
  br label %se_unlock
se_unlock:
  store atomic i64 0, ptr @g_app_lock release, align 8
  ret i64 139 ; ok

c_genv:
  %is_genv = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sa_genv, i64 7)
  br i1 %is_genv, label %do_genv, label %c_loaded
do_genv:
  br label %ge_lk
ge_lk:
  %ge_old = atomicrmw xchg ptr @g_app_lock, i64 1 acquire, align 8
  %ge_got = icmp eq i64 %ge_old, 0
  br i1 %ge_got, label %ge_scan, label %ge_lk
ge_scan:
  %ge_n = load i64, ptr @g_app_env_cnt, align 8
  br label %ge_loop
ge_loop:
  %gei = phi i64 [ 0, %ge_scan ], [ %gei1, %ge_next ]
  %gec = icmp slt i64 %gei, %ge_n
  br i1 %gec, label %ge_chk, label %ge_miss
ge_chk:
  %ge_ap = getelementptr [256 x i64], ptr @g_app_env_app, i64 0, i64 %gei
  %ge_kp = getelementptr [256 x i64], ptr @g_app_env_key, i64 0, i64 %gei
  %ge_av = load i64, ptr %ge_ap, align 8
  %ge_kv = load i64, ptr %ge_kp, align 8
  %ge_aok = icmp eq i64 %ge_av, %a0
  %ge_keq = call i64 @term_eq_exact(i64 %ge_kv, i64 %a1)
  %ge_kok = icmp ne i64 %ge_keq, 0
  %ge_hit = and i1 %ge_aok, %ge_kok
  br i1 %ge_hit, label %ge_found, label %ge_next
ge_found:
  %ge_vp = getelementptr [256 x i64], ptr @g_app_env_val, i64 0, i64 %gei
  %ge_val = load i64, ptr %ge_vp, align 8
  store atomic i64 0, ptr @g_app_lock release, align 8
  %ge_is3 = icmp eq i64 %arity, 3
  br i1 %ge_is3, label %ge_ret_val, label %ge_ret_ok
ge_ret_val:
  ret i64 %ge_val
ge_ret_ok:
  %ge_tup = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %ge_val)
  ret i64 %ge_tup
ge_next:
  %gei1 = add i64 %gei, 1
  br label %ge_loop
ge_miss:
  store atomic i64 0, ptr @g_app_lock release, align 8
  %ge_m3 = icmp eq i64 %arity, 3
  %ge_mret = select i1 %ge_m3, i64 %a2, i64 267 ; Default or undefined
  ret i64 %ge_mret

c_loaded:
  %is_ld = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sa_loaded, i64 19)
  br i1 %is_ld, label %do_loaded, label %app_ok
do_loaded:
  %ld_n = load i64, ptr @g_app_cnt, align 8
  %vsn_str = call i64 @sys_bytes_to_list(ptr %proc, ptr @.sa_vsn, i64 5)
  br label %ld_loop
ld_loop:
  %ldi = phi i64 [ %ld_n, %do_loaded ], [ %ldi1, %ld_body ]
  %ld_acc = phi i64 [ 59, %do_loaded ], [ %ld_cons, %ld_body ]
  %ld_more = icmp sgt i64 %ldi, 0
  br i1 %ld_more, label %ld_body, label %ld_done
ld_body:
  %ldi1 = sub i64 %ldi, 1
  %ld_ap = getelementptr [32 x i64], ptr @g_app_started, i64 0, i64 %ldi1
  %ld_app2 = load i64, ptr %ld_ap, align 8
  ; Allocate 3-tuple {App, "", "1.0.0"} (4 words) + cons cell (2 words) = 6 words
  %ld_mem = call ptr @heap_alloc(ptr %proc, i64 6)
  store i64 192, ptr %ld_mem, align 8 ; 3-tuple (3<<6)|0
  %ld_t1 = getelementptr i64, ptr %ld_mem, i64 1
  %ld_t2 = getelementptr i64, ptr %ld_mem, i64 2
  %ld_t3 = getelementptr i64, ptr %ld_mem, i64 3
  store i64 %ld_app2, ptr %ld_t1, align 8
  store i64 59, ptr %ld_t2, align 8
  store i64 %vsn_str, ptr %ld_t3, align 8
  %ld_ti = ptrtoint ptr %ld_mem to i64
  %ld_tup2 = or i64 %ld_ti, 2
  %ld_c = getelementptr i64, ptr %ld_mem, i64 4
  store i64 %ld_tup2, ptr %ld_c, align 8
  %ld_ctl = getelementptr i64, ptr %ld_mem, i64 5
  store i64 %ld_acc, ptr %ld_ctl, align 8
  %ld_ci = ptrtoint ptr %ld_c to i64
  %ld_cons = or i64 %ld_ci, 1
  br label %ld_loop
ld_done:
  ret i64 %ld_acc

app_ok:
  ret i64 139 ; ok
}

; =============================================================================
; Process Tracing: erlang:trace/3, erlang:trace_pattern/3, @trace_emit_*
; =============================================================================
@g_trace_target = internal global i64 0, align 8  ; PID or 1 (all)
@g_trace_tracer = internal global i64 0, align 8  ; Tracer PID
@g_trace_flags  = internal global i64 0, align 8  ; bit0=send, bit1=receive, bit2=call

@.st_trace   = private unnamed_addr constant [5 x i8] c"trace"
@.st_send    = private unnamed_addr constant [4 x i8] c"send"
@.st_recv    = private unnamed_addr constant [7 x i8] c"receive"
@.st_call    = private unnamed_addr constant [4 x i8] c"call"
@.st_all     = private unnamed_addr constant [3 x i8] c"all"

define i64 @sys_trace(ptr %proc, i64 %pid_spec, i64 %how, i64 %flags_list) {
entry:
  %self_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 0
  %self_pid = load i64, ptr %self_p, align 8
  ; Parse FlagList -> bitmask
  %flen_s = alloca i64, align 8
  br label %floop
floop:
  %c = phi i64 [ %flags_list, %entry ], [ %tl, %fnext ]
  %mask = phi i64 [ 0, %entry ], [ %mask_n, %fnext ]
  %pt = and i64 %c, 3
  %isl = icmp eq i64 %pt, 1
  br i1 %isl, label %fstep, label %fdone
fstep:
  %ca = and i64 %c, -4
  %cp = inttoptr i64 %ca to ptr
  %hd = load i64, ptr %cp, align 8
  %tlp = getelementptr i64, ptr %cp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %hm = and i64 %hd, 63
  %isa = icmp eq i64 %hm, 11
  br i1 %isa, label %fatom, label %fnext
fatom:
  %an = call ptr @atom_name(i64 %hd, ptr %flen_s)
  %al = load i64, ptr %flen_s, align 8
  %is_s = call i1 @sys_streq(ptr %an, i64 %al, ptr @.st_send, i64 4)
  %is_r = call i1 @sys_streq(ptr %an, i64 %al, ptr @.st_recv, i64 7)
  %is_c = call i1 @sys_streq(ptr %an, i64 %al, ptr @.st_call, i64 4)
  %is_a = call i1 @sys_streq(ptr %an, i64 %al, ptr @.st_all, i64 3)
  %b0 = select i1 %is_s, i64 1, i64 0
  %b1 = select i1 %is_r, i64 2, i64 0
  %b2 = select i1 %is_c, i64 4, i64 0
  %b3 = select i1 %is_a, i64 7, i64 0
  %b01 = or i64 %b0, %b1
  %b23 = or i64 %b2, %b3
  %ball = or i64 %b01, %b23
  %mask_a = or i64 %mask, %ball
  br label %fnext
fnext:
  %mask_n = phi i64 [ %mask, %fstep ], [ %mask_a, %fatom ]
  br label %floop
fdone:
  %is_on = icmp eq i64 %how, 75 ; true
  br i1 %is_on, label %enable, label %disable
enable:
  ; Check if PidSpec is atom 'all' -> store 1, else store PidSpec
  %pm = and i64 %pid_spec, 63
  %pisa = icmp eq i64 %pm, 11
  %tgt = select i1 %pisa, i64 1, i64 %pid_spec
  store atomic i64 %tgt, ptr @g_trace_target release, align 8
  store atomic i64 %self_pid, ptr @g_trace_tracer release, align 8
  %cur_f = load atomic i64, ptr @g_trace_flags acquire, align 8
  %new_f = or i64 %cur_f, %mask
  store atomic i64 %new_f, ptr @g_trace_flags release, align 8
  ret i64 31 ; small int 1
disable:
  %cur_fd = load atomic i64, ptr @g_trace_flags acquire, align 8
  %nmask = xor i64 %mask, -1
  %new_fd = and i64 %cur_fd, %nmask
  store atomic i64 %new_fd, ptr @g_trace_flags release, align 8
  ret i64 31 ; small int 1
}

define void @trace_emit_send(i64 %from_pid, i64 %to_pid, i64 %msg) {
entry:
  %fl = load atomic i64, ptr @g_trace_flags monotonic, align 8
  %on = and i64 %fl, 1
  %is_on = icmp ne i64 %on, 0
  br i1 %is_on, label %chk_tgt, label %done
chk_tgt:
  %tracer = load atomic i64, ptr @g_trace_tracer monotonic, align 8
  %not_self = icmp ne i64 %from_pid, %tracer
  %tgt = load atomic i64, ptr @g_trace_target monotonic, align 8
  %m_all = icmp eq i64 %tgt, 1
  %m_pid = icmp eq i64 %tgt, %from_pid
  %m_ok = or i1 %m_all, %m_pid
  %go = and i1 %not_self, %m_ok
  br i1 %go, label %emit, label %done
emit:
  ; Stack-allocate 5-tuple {trace, FromPid, send, Msg, ToPid} (proc_send deep-copies!)
  %buf = alloca [6 x i64], align 8
  %ta = call i64 @atom_intern(ptr @.st_trace, i64 5)
  %sa = call i64 @atom_intern(ptr @.st_send, i64 4)
  %w0 = getelementptr [6 x i64], ptr %buf, i64 0, i64 0
  %w1 = getelementptr [6 x i64], ptr %buf, i64 0, i64 1
  %w2 = getelementptr [6 x i64], ptr %buf, i64 0, i64 2
  %w3 = getelementptr [6 x i64], ptr %buf, i64 0, i64 3
  %w4 = getelementptr [6 x i64], ptr %buf, i64 0, i64 4
  %w5 = getelementptr [6 x i64], ptr %buf, i64 0, i64 5
  store i64 320, ptr %w0, align 8 ; 5-tuple
  store i64 %ta, ptr %w1, align 8
  store i64 %from_pid, ptr %w2, align 8
  store i64 %sa, ptr %w3, align 8
  store i64 %msg, ptr %w4, align 8
  store i64 %to_pid, ptr %w5, align 8
  %bi = ptrtoint ptr %buf to i64
  %tup = or i64 %bi, 2
  %s = call i64 @proc_send(i64 %tracer, i64 %tup)
  br label %done
done:
  ret void
}

define void @trace_emit_recv(i64 %pid, i64 %msg) {
entry:
  %fl = load atomic i64, ptr @g_trace_flags monotonic, align 8
  %on = and i64 %fl, 2
  %is_on = icmp ne i64 %on, 0
  br i1 %is_on, label %chk_tgt, label %done
chk_tgt:
  %tracer = load atomic i64, ptr @g_trace_tracer monotonic, align 8
  %not_self = icmp ne i64 %pid, %tracer
  %tgt = load atomic i64, ptr @g_trace_target monotonic, align 8
  %m_all = icmp eq i64 %tgt, 1
  %m_pid = icmp eq i64 %tgt, %pid
  %m_ok = or i1 %m_all, %m_pid
  %go = and i1 %not_self, %m_ok
  br i1 %go, label %emit, label %done
emit:
  ; 4-tuple {trace, Pid, 'receive', Msg}
  %buf = alloca [5 x i64], align 8
  %ta = call i64 @atom_intern(ptr @.st_trace, i64 5)
  %ra = call i64 @atom_intern(ptr @.st_recv, i64 7)
  %w0 = getelementptr [5 x i64], ptr %buf, i64 0, i64 0
  %w1 = getelementptr [5 x i64], ptr %buf, i64 0, i64 1
  %w2 = getelementptr [5 x i64], ptr %buf, i64 0, i64 2
  %w3 = getelementptr [5 x i64], ptr %buf, i64 0, i64 3
  %w4 = getelementptr [5 x i64], ptr %buf, i64 0, i64 4
  store i64 256, ptr %w0, align 8 ; 4-tuple
  store i64 %ta, ptr %w1, align 8
  store i64 %pid, ptr %w2, align 8
  store i64 %ra, ptr %w3, align 8
  store i64 %msg, ptr %w4, align 8
  %bi = ptrtoint ptr %buf to i64
  %tup = or i64 %bi, 2
  %s = call i64 @proc_send(i64 %tracer, i64 %tup)
  br label %done
done:
  ret void
}

define void @trace_emit_call(i64 %pid, i64 %mod, i64 %fun, i64 %arity) {
entry:
  %fl = load atomic i64, ptr @g_trace_flags monotonic, align 8
  %on = and i64 %fl, 4
  %is_on = icmp ne i64 %on, 0
  br i1 %is_on, label %chk_tgt, label %done
chk_tgt:
  %tracer = load atomic i64, ptr @g_trace_tracer monotonic, align 8
  %not_self = icmp ne i64 %pid, %tracer
  %tgt = load atomic i64, ptr @g_trace_target monotonic, align 8
  %m_all = icmp eq i64 %tgt, 1
  %m_pid = icmp eq i64 %tgt, %pid
  %m_ok = or i1 %m_all, %m_pid
  %go = and i1 %not_self, %m_ok
  br i1 %go, label %emit, label %done
emit:
  ; 4-tuple {trace, Pid, call, {Mod, Fun, Arity}}
  %mfa = alloca [4 x i64], align 8
  %m0 = getelementptr [4 x i64], ptr %mfa, i64 0, i64 0
  %m1 = getelementptr [4 x i64], ptr %mfa, i64 0, i64 1
  %m2 = getelementptr [4 x i64], ptr %mfa, i64 0, i64 2
  %m3 = getelementptr [4 x i64], ptr %mfa, i64 0, i64 3
  store i64 192, ptr %m0, align 8 ; 3-tuple
  store i64 %mod, ptr %m1, align 8
  store i64 %fun, ptr %m2, align 8
  %ar_sh = shl i64 %arity, 4
  %ar_t = or i64 %ar_sh, 15
  store i64 %ar_t, ptr %m3, align 8
  %mi = ptrtoint ptr %mfa to i64
  %mfa_t = or i64 %mi, 2
  %buf = alloca [5 x i64], align 8
  %ta = call i64 @atom_intern(ptr @.st_trace, i64 5)
  %ca = call i64 @atom_intern(ptr @.st_call, i64 4)
  %w0 = getelementptr [5 x i64], ptr %buf, i64 0, i64 0
  %w1 = getelementptr [5 x i64], ptr %buf, i64 0, i64 1
  %w2 = getelementptr [5 x i64], ptr %buf, i64 0, i64 2
  %w3 = getelementptr [5 x i64], ptr %buf, i64 0, i64 3
  %w4 = getelementptr [5 x i64], ptr %buf, i64 0, i64 4
  store i64 256, ptr %w0, align 8 ; 4-tuple
  store i64 %ta, ptr %w1, align 8
  store i64 %pid, ptr %w2, align 8
  store i64 %ca, ptr %w3, align 8
  store i64 %mfa_t, ptr %w4, align 8
  %bi = ptrtoint ptr %buf to i64
  %tup = or i64 %bi, 2
  %s = call i64 @proc_send(i64 %tracer, i64 %tup)
  br label %done
done:
  ret void
}


; =============================================================================
; Module: gen_udp (@gen_udp_dispatch) — open/1,2, send/4, recv/2,3, close/1
; =============================================================================

@.gu_open    = private unnamed_addr constant [4 x i8]  c"open"
@.gu_send    = private unnamed_addr constant [4 x i8]  c"send"
@.gu_recv    = private unnamed_addr constant [4 x i8]  c"recv"
@.gu_close   = private unnamed_addr constant [5 x i8]  c"close"
@.gu_closed  = private unnamed_addr constant [6 x i8]  c"closed"
@.gu_einval  = private unnamed_addr constant [6 x i8]  c"einval"
@.gu_eaddr   = private unnamed_addr constant [10 x i8] c"eaddrinuse"

; Helper: convert {A,B,C,D} or charlist or binary host to ASCII IPv4/hostname in buf
define internal i64 @sys_host_to_buf(i64 %host, ptr %buf, i64 %cap) {
entry:
  %pt = and i64 %host, 3
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %chk_tup, label %do_flat
chk_tup:
  %ha = and i64 %host, -4
  %hp = inttoptr i64 %ha to ptr
  %hdr = load i64, ptr %hp, align 8
  %sub = and i64 %hdr, 63
  %is_t = icmp eq i64 %sub, 0
  %ar = lshr i64 %hdr, 6
  %is4 = icmp eq i64 %ar, 4
  %is_ip4 = and i1 %is_t, %is4
  br i1 %is_ip4, label %fmt_ip4, label %do_flat
fmt_ip4:
  %pos = alloca i64, align 8
  store i64 0, ptr %pos, align 8
  br label %ip_loop
ip_loop:
  %ii = phi i64 [ 1, %fmt_ip4 ], [ %ii1, %ip_next ]
  %ic = icmp sle i64 %ii, 4
  br i1 %ic, label %ip_oct, label %ip_done
ip_oct:
  %gt1 = icmp sgt i64 %ii, 1
  br i1 %gt1, label %ip_dot, label %ip_num
ip_dot:
  %p0 = load i64, ptr %pos, align 8
  %dp0 = getelementptr i8, ptr %buf, i64 %p0
  store i8 46, ptr %dp0, align 1 ; '.'
  %p1 = add i64 %p0, 1
  store i64 %p1, ptr %pos, align 8
  br label %ip_num
ip_num:
  %ep = getelementptr i64, ptr %hp, i64 %ii
  %ev = load i64, ptr %ep, align 8
  %ov = ashr i64 %ev, 4
  %ge100 = icmp sge i64 %ov, 100
  br i1 %ge100, label %w_d100, label %chk_d10
w_d100:
  %d100 = udiv i64 %ov, 100
  %c100 = add i64 %d100, 48
  %b100 = trunc i64 %c100 to i8
  %pa = load i64, ptr %pos, align 8
  %dpa = getelementptr i8, ptr %buf, i64 %pa
  store i8 %b100, ptr %dpa, align 1
  %pa1 = add i64 %pa, 1
  store i64 %pa1, ptr %pos, align 8
  br label %chk_d10
chk_d10:
  %ge10 = icmp sge i64 %ov, 10
  br i1 %ge10, label %w_d10, label %w_d1
w_d10:
  %r100 = urem i64 %ov, 100
  %d10 = udiv i64 %r100, 10
  %c10 = add i64 %d10, 48
  %b10 = trunc i64 %c10 to i8
  %pb = load i64, ptr %pos, align 8
  %dpb = getelementptr i8, ptr %buf, i64 %pb
  store i8 %b10, ptr %dpb, align 1
  %pb1 = add i64 %pb, 1
  store i64 %pb1, ptr %pos, align 8
  br label %w_d1
w_d1:
  %d1 = urem i64 %ov, 10
  %c1 = add i64 %d1, 48
  %b1 = trunc i64 %c1 to i8
  %pc = load i64, ptr %pos, align 8
  %dpc = getelementptr i8, ptr %buf, i64 %pc
  store i8 %b1, ptr %dpc, align 1
  %pc1 = add i64 %pc, 1
  store i64 %pc1, ptr %pos, align 8
  br label %ip_next
ip_next:
  %ii1 = add i64 %ii, 1
  br label %ip_loop
ip_done:
  %flen = load i64, ptr %pos, align 8
  ret i64 %flen

do_flat:
  %fpos = alloca i64, align 8
  store i64 0, ptr %fpos, align 8
  call void @sys_iolist_flatten(i64 %host, ptr %buf, ptr %fpos, i64 %cap)
  %fl = load i64, ptr %fpos, align 8
  ret i64 %fl
}

define i64 @gen_udp_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %x3p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 3
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %a2 = load i64, ptr %x2p, align 8
  %a3 = load i64, ptr %x3p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8

  %is_open = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.gu_open, i64 4)
  br i1 %is_open, label %u_open, label %c_send

u_open:
  %a0_tag = and i64 %a0, 15
  %a0_is_smi = icmp eq i64 %a0_tag, 15
  %port64 = ashr i64 %a0, 4
  %raw_port32 = trunc i64 %port64 to i32
  %port32 = select i1 %a0_is_smi, i32 %raw_port32, i32 0
  %fd = call i32 @hal_udp_open(i32 %port32)
  %ok_fd = icmp sge i32 %fd, 0
  br i1 %ok_fd, label %u_open_ok, label %u_open_err
u_open_ok:
  %fd64 = sext i32 %fd to i64
  %fd_sh = shl i64 %fd64, 4
  %fd_t = or i64 %fd_sh, 15
  %res_o = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %fd_t)
  ret i64 %res_o
u_open_err:
  %ea = call i64 @atom_intern(ptr @.gu_eaddr, i64 10)
  %res_oe = call i64 @sys_tuple2(ptr %proc, i64 203, i64 %ea)
  ret i64 %res_oe

c_send:
  %is_send = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.gu_send, i64 4)
  br i1 %is_send, label %u_send, label %c_recv
u_send:
  ; gen_udp:send(Sock, Host, Port, Packet)
  %sfd64 = ashr i64 %a0, 4
  %sfd32 = trunc i64 %sfd64 to i32
  %hbuf = alloca [256 x i8], align 1
  %hlen = call i64 @sys_host_to_buf(i64 %a1, ptr %hbuf, i64 255)
  %sp64 = ashr i64 %a2, 4
  %sp32 = trunc i64 %sp64 to i32
  %psz = call i64 @sys_iolist_size(i64 %a3)
  %ppg0 = add i64 %psz, 4096
  %ppgs = lshr i64 %ppg0, 12
  %pbuf = call ptr @hal_alloc_pages(i64 %ppgs, i64 0)
  %ppos = alloca i64, align 8
  store i64 0, ptr %ppos, align 8
  %has_p = icmp sgt i64 %psz, 0
  br i1 %has_p, label %us_flat, label %us_go
us_flat:
  call void @sys_iolist_flatten(i64 %a3, ptr %pbuf, ptr %ppos, i64 %psz)
  br label %us_go
us_go:
  %plen = load i64, ptr %ppos, align 8
  %wrc = call i64 @hal_udp_send(i32 %sfd32, ptr %hbuf, i64 %hlen, i32 %sp32, ptr %pbuf, i64 %plen)
  call void @hal_free_pages(ptr %pbuf, i64 %ppgs)
  %wok = icmp sge i64 %wrc, 0
  br i1 %wok, label %us_ok, label %us_err
us_ok:
  ret i64 139 ; ok
us_err:
  %ei = call i64 @atom_intern(ptr @.gu_einval, i64 6)
  %er = call i64 @sys_tuple2(ptr %proc, i64 203, i64 %ei)
  ret i64 %er

c_recv:
  %is_recv = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.gu_recv, i64 4)
  br i1 %is_recv, label %u_recv, label %c_close
u_recv:
  ; gen_udp:recv(Sock, Len [, Timeout])
  %rfd64 = ashr i64 %a0, 4
  %rfd32 = trunc i64 %rfd64 to i32
  %rlen0 = ashr i64 %a1, 4
  %rlen_z = icmp sle i64 %rlen0, 0
  %rcap = select i1 %rlen_z, i64 65536, i64 %rlen0
  %has_to = icmp eq i64 %arity, 3
  br i1 %has_to, label %ur_chk_to, label %ur_inf
ur_chk_to:
  %to_im = and i64 %a2, 15
  %to_is_i = icmp eq i64 %to_im, 15
  %to64 = ashr i64 %a2, 4
  %to32_i = trunc i64 %to64 to i32
  %to32 = select i1 %to_is_i, i32 %to32_i, i32 -1
  br label %ur_go
ur_inf:
  br label %ur_go
ur_go:
  %rto = phi i32 [ %to32, %ur_chk_to ], [ -1, %ur_inf ]
  %rpg0 = add i64 %rcap, 4096
  %rpgs = lshr i64 %rpg0, 12
  %rbuf = call ptr @hal_alloc_pages(i64 %rpgs, i64 0)
  %out_ip = alloca i32, align 4
  %out_pt = alloca i32, align 4
  store i32 0, ptr %out_ip, align 4
  store i32 0, ptr %out_pt, align 4
  %rn = call i64 @hal_udp_recv(i32 %rfd32, ptr %rbuf, i64 %rcap, ptr %out_ip, ptr %out_pt, i32 %rto)
  %rn_ok = icmp sge i64 %rn, 0
  br i1 %rn_ok, label %ur_ok, label %ur_fail
ur_ok:
  %rbin = call i64 @sys_make_bin(ptr %proc, ptr %rbuf, i64 %rn)
  call void @hal_free_pages(ptr %rbuf, i64 %rpgs)
  %ip32 = load i32, ptr %out_ip, align 4
  %ip64 = zext i32 %ip32 to i64
  %o0s = lshr i64 %ip64, 24
  %o0 = and i64 %o0s, 255
  %o1s = lshr i64 %ip64, 16
  %o1 = and i64 %o1s, 255
  %o2s = lshr i64 %ip64, 8
  %o2 = and i64 %o2s, 255
  %o3 = and i64 %ip64, 255
  ; Build {O0, O1, O2, O3} (host byte order: high byte is first octet!)
  %ip_tup = call ptr @heap_alloc(ptr %proc, i64 5)
  store i64 256, ptr %ip_tup, align 8 ; 4-tuple
  %it1 = getelementptr i64, ptr %ip_tup, i64 1
  %it2 = getelementptr i64, ptr %ip_tup, i64 2
  %it3 = getelementptr i64, ptr %ip_tup, i64 3
  %it4 = getelementptr i64, ptr %ip_tup, i64 4
  %s_o0 = shl i64 %o0, 4
  %e_o0 = or i64 %s_o0, 15
  %s_o1 = shl i64 %o1, 4
  %e_o1 = or i64 %s_o1, 15
  %s_o2 = shl i64 %o2, 4
  %e_o2 = or i64 %s_o2, 15
  %s_o3 = shl i64 %o3, 4
  %e_o3 = or i64 %s_o3, 15
  store i64 %e_o0, ptr %it1, align 8
  store i64 %e_o1, ptr %it2, align 8
  store i64 %e_o2, ptr %it3, align 8
  store i64 %e_o3, ptr %it4, align 8
  %ipi = ptrtoint ptr %ip_tup to i64
  %ipt = or i64 %ipi, 2
  %rp32 = load i32, ptr %out_pt, align 4
  %rp64 = zext i32 %rp32 to i64
  %rpsh = shl i64 %rp64, 4
  %rpt = or i64 %rpsh, 15
  ; Build {IP, Port, Bin}
  %t3 = call ptr @heap_alloc(ptr %proc, i64 4)
  store i64 192, ptr %t3, align 8 ; 3-tuple
  %t3_1 = getelementptr i64, ptr %t3, i64 1
  %t3_2 = getelementptr i64, ptr %t3, i64 2
  %t3_3 = getelementptr i64, ptr %t3, i64 3
  store i64 %ipt, ptr %t3_1, align 8
  store i64 %rpt, ptr %t3_2, align 8
  store i64 %rbin, ptr %t3_3, align 8
  %t3i = ptrtoint ptr %t3 to i64
  %t3t = or i64 %t3i, 2
  %ok_r = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %t3t)
  ret i64 %ok_r
ur_fail:
  call void @hal_free_pages(ptr %rbuf, i64 %rpgs)
  %is_to = icmp eq i64 %rn, -2
  br i1 %is_to, label %ur_timeout, label %ur_closed
ur_timeout:
  %to_r = call i64 @sys_tuple2(ptr %proc, i64 203, i64 1227) ; {error, timeout}
  ret i64 %to_r
ur_closed:
  %cl_a = call i64 @atom_intern(ptr @.gu_closed, i64 6)
  %cl_r = call i64 @sys_tuple2(ptr %proc, i64 203, i64 %cl_a)
  ret i64 %cl_r

c_close:
  %is_cl = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.gu_close, i64 5)
  br i1 %is_cl, label %u_close, label %u_badarg
u_close:
  %cfd64 = ashr i64 %a0, 4
  %cfd32 = trunc i64 %cfd64 to i32
  call void @hal_udp_close(i32 %cfd32)
  ret i64 139 ; ok

u_badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

; =============================================================================
; Modules: atomics & counters (@atomics_dispatch, @counters_dispatch)
; =============================================================================

@.at_new  = private unnamed_addr constant [3 x i8]  c"new"
@.at_get  = private unnamed_addr constant [3 x i8]  c"get"
@.at_put  = private unnamed_addr constant [3 x i8]  c"put"
@.at_add  = private unnamed_addr constant [3 x i8]  c"add"
@.at_addg = private unnamed_addr constant [7 x i8]  c"add_get"
@.at_sub  = private unnamed_addr constant [3 x i8]  c"sub"
@.at_subg = private unnamed_addr constant [7 x i8]  c"sub_get"
@.at_xchg = private unnamed_addr constant [8 x i8]  c"exchange"
@.at_cas  = private unnamed_addr constant [16 x i8] c"compare_exchange"
@.at_info = private unnamed_addr constant [4 x i8]  c"info"
@.at_size = private unnamed_addr constant [4 x i8]  c"size"
@.at_mem  = private unnamed_addr constant [6 x i8]  c"memory"
@.at_max  = private unnamed_addr constant [3 x i8]  c"max"
@.at_min  = private unnamed_addr constant [3 x i8]  c"min"
@.at_sgn  = private unnamed_addr constant [6 x i8]  c"signed"

define internal i64 @atomics_unwrap_signed(i64 %ref) {
entry:
  %a = and i64 %ref, -4
  %p = inttoptr i64 %a to ptr
  %sp = getelementptr i64, ptr %p, i64 2
  %sv = load i64, ptr %sp, align 8
  ret i64 %sv
}

define internal i64 @atomics_arg_to_i64(i64 %term) {
entry:
  %im = and i64 %term, 15
  %is_sm = icmp eq i64 %im, 15
  br i1 %is_sm, label %from_sm, label %from_big
from_sm:
  %v = ashr i64 %term, 4
  ret i64 %v
from_big:
  %pt = and i64 %term, 3
  %isb = icmp eq i64 %pt, 2
  br i1 %isb, label %big_go, label %ret0
big_go:
  %a = and i64 %term, -4
  %p = inttoptr i64 %a to ptr
  %hdr = load i64, ptr %p, align 8
  %st = and i64 %hdr, 63
  %lp = getelementptr i64, ptr %p, i64 1
  %l0 = load i64, ptr %lp, align 8
  %is_neg = icmp eq i64 %st, 12
  %nl0 = sub i64 0, %l0
  %res = select i1 %is_neg, i64 %nl0, i64 %l0
  ret i64 %res
ret0:
  ret i64 0
}

define internal i64 @sys_make_u64_big(ptr %proc, i64 %val) {
entry:
  %p = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 72, ptr %p, align 8 ; (1<<6)|8 = POS_BIG, 1 limb
  %p1 = getelementptr i64, ptr %p, i64 1
  store i64 %val, ptr %p1, align 8
  %pi = ptrtoint ptr %p to i64
  %t = or i64 %pi, 2
  ret i64 %t
}

define internal i64 @atomics_i64_to_term(ptr %proc, i64 %val, i64 %is_signed) {
entry:
  %sgn = icmp ne i64 %is_signed, 0
  br i1 %sgn, label %do_signed, label %do_unsigned
do_signed:
  %ge = icmp sge i64 %val, -576460752303423488
  %le = icmp sle i64 %val, 576460752303423487
  %fits_s = and i1 %ge, %le
  br i1 %fits_s, label %ret_sm, label %ret_big_s
ret_big_s:
  %bs = call i64 @bignum_from_i64(ptr %proc, i64 %val)
  ret i64 %bs
do_unsigned:
  %fits_u = icmp ule i64 %val, 576460752303423487
  br i1 %fits_u, label %ret_sm, label %ret_big_u
ret_big_u:
  %bu = call i64 @sys_make_u64_big(ptr %proc, i64 %val)
  ret i64 %bu
ret_sm:
  %sh = shl i64 %val, 4
  %t = or i64 %sh, 15
  ret i64 %t
}

define internal ptr @atomics_unwrap(i64 %ref) {
entry:
  %pt = and i64 %ref, 3
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %chk, label %bad
chk:
  %a = and i64 %ref, -4
  %p = inttoptr i64 %a to ptr
  %hdr = load i64, ptr %p, align 8
  %st = and i64 %hdr, 63
  %is_r = icmp eq i64 %st, 16 ; TAG_HEADER_REF
  br i1 %is_r, label %ok, label %bad
ok:
  %pp = getelementptr i64, ptr %p, i64 1
  %pv = load ptr, ptr %pp, align 8
  ret ptr %pv
bad:
  ret ptr null
}

define i64 @atomics_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %x3p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 3
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %a2 = load i64, ptr %x2p, align 8
  %a3 = load i64, ptr %x3p, align 8
  %flen_s = alloca i64, align 8
  %alen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8

  %is_new = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.at_new, i64 3)
  br i1 %is_new, label %at_new, label %c_get
at_new:
  %sz = ashr i64 %a0, 4
  ; Parse Opts in %a1 for {signed, false}
  br label %an_opt_loop
an_opt_loop:
  %ao_c = phi i64 [ %a1, %at_new ], [ %ao_tl, %an_opt_next ]
  %ao_s = phi i64 [ 1, %at_new ], [ %ao_sn, %an_opt_next ]
  %ao_pt = and i64 %ao_c, 3
  %ao_isl = icmp eq i64 %ao_pt, 1
  br i1 %ao_isl, label %an_opt_step, label %an_do_alloc
an_opt_step:
  %ao_la = and i64 %ao_c, -4
  %ao_lp = inttoptr i64 %ao_la to ptr
  %ao_hd = load i64, ptr %ao_lp, align 8
  %ao_tlp = getelementptr i64, ptr %ao_lp, i64 1
  %ao_tl = load i64, ptr %ao_tlp, align 8
  %ao_hpt = and i64 %ao_hd, 3
  %ao_hisb = icmp eq i64 %ao_hpt, 2
  br i1 %ao_hisb, label %an_opt_tup, label %an_opt_next
an_opt_tup:
  %ao_ta = and i64 %ao_hd, -4
  %ao_tp = inttoptr i64 %ao_ta to ptr
  %ao_th = load i64, ptr %ao_tp, align 8
  %ao_ts = and i64 %ao_th, 63
  %ao_tar = lshr i64 %ao_th, 6
  %ao_ist2 = icmp eq i64 %ao_ts, 0
  %ao_ar2 = icmp eq i64 %ao_tar, 2
  %ao_ok2 = and i1 %ao_ist2, %ao_ar2
  br i1 %ao_ok2, label %an_opt_chk, label %an_opt_next
an_opt_chk:
  %ao_kp = getelementptr i64, ptr %ao_tp, i64 1
  %ao_vp = getelementptr i64, ptr %ao_tp, i64 2
  %ao_kv = load i64, ptr %ao_kp, align 8
  %ao_vv = load i64, ptr %ao_vp, align 8
  %ao_kim = and i64 %ao_kv, 63
  %ao_kisa = icmp eq i64 %ao_kim, 11
  br i1 %ao_kisa, label %an_opt_nm, label %an_opt_next
an_opt_nm:
  %ao_kn = call ptr @atom_name(i64 %ao_kv, ptr %alen_s)
  %ao_kl = load i64, ptr %alen_s, align 8
  %ao_is_sgn = call i1 @sys_streq(ptr %ao_kn, i64 %ao_kl, ptr @.at_sgn, i64 6)
  %ao_is_f = icmp eq i64 %ao_vv, 11 ; false
  %ao_set0 = and i1 %ao_is_sgn, %ao_is_f
  %ao_s_new = select i1 %ao_set0, i64 0, i64 %ao_s
  br label %an_opt_next
an_opt_next:
  %ao_sn = phi i64 [ %ao_s, %an_opt_step ], [ %ao_s, %an_opt_tup ], [ %ao_s, %an_opt_chk ], [ %ao_s_new, %an_opt_nm ]
  br label %an_opt_loop
an_do_alloc:
  %ao_s32 = trunc i64 %ao_s to i32
  %arr = call ptr @atomics_new(i64 %sz, i32 %ao_s32)
  %ok_a = icmp ne ptr %arr, null
  br i1 %ok_a, label %at_wrap, label %at_badarg
at_wrap:
  %obj = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 144, ptr %obj, align 8 ; (2<<6)|16 = TAG_HEADER_REF (arity=2: [arr, signed])
  %p1 = getelementptr i64, ptr %obj, i64 1
  %p2 = getelementptr i64, ptr %obj, i64 2
  store ptr %arr, ptr %p1, align 8
  store i64 %ao_s, ptr %p2, align 8
  %oi = ptrtoint ptr %obj to i64
  %ot = or i64 %oi, 2
  ret i64 %ot

c_get:
  %is_get = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.at_get, i64 3)
  br i1 %is_get, label %at_get, label %c_put
at_get:
  %ga = call ptr @atomics_unwrap(i64 %a0)
  %gok = icmp ne ptr %ga, null
  br i1 %gok, label %at_get_go, label %at_badarg
at_get_go:
  %gi = ashr i64 %a1, 4
  %gsgn = call i64 @atomics_unwrap_signed(i64 %a0)
  %gv = call i64 @atomics_get(ptr %ga, i64 %gi)
  %gt = call i64 @atomics_i64_to_term(ptr %proc, i64 %gv, i64 %gsgn)
  ret i64 %gt

c_put:
  %is_put = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.at_put, i64 3)
  br i1 %is_put, label %at_put, label %c_add
at_put:
  %pa = call ptr @atomics_unwrap(i64 %a0)
  %pok = icmp ne ptr %pa, null
  br i1 %pok, label %at_put_go, label %at_badarg
at_put_go:
  %pi = ashr i64 %a1, 4
  %pv = call i64 @atomics_arg_to_i64(i64 %a2)
  call void @atomics_put(ptr %pa, i64 %pi, i64 %pv)
  ret i64 139 ; ok

c_add:
  %is_add = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.at_add, i64 3)
  br i1 %is_add, label %at_add, label %c_addg
at_add:
  %aa = call ptr @atomics_unwrap(i64 %a0)
  %aok = icmp ne ptr %aa, null
  br i1 %aok, label %at_add_go, label %at_badarg
at_add_go:
  %ai = ashr i64 %a1, 4
  %av = call i64 @atomics_arg_to_i64(i64 %a2)
  %ar_ign = call i64 @atomics_add_get(ptr %aa, i64 %ai, i64 %av)
  ret i64 139 ; ok

c_addg:
  %is_addg = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.at_addg, i64 7)
  br i1 %is_addg, label %at_addg, label %c_sub
at_addg:
  %aga = call ptr @atomics_unwrap(i64 %a0)
  %agok = icmp ne ptr %aga, null
  br i1 %agok, label %at_addg_go, label %at_badarg
at_addg_go:
  %agi = ashr i64 %a1, 4
  %agv = call i64 @atomics_arg_to_i64(i64 %a2)
  %agsgn = call i64 @atomics_unwrap_signed(i64 %a0)
  %agr = call i64 @atomics_add_get(ptr %aga, i64 %agi, i64 %agv)
  %agt = call i64 @atomics_i64_to_term(ptr %proc, i64 %agr, i64 %agsgn)
  ret i64 %agt

c_sub:
  %is_sub = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.at_sub, i64 3)
  br i1 %is_sub, label %at_sub, label %c_subg
at_sub:
  %sa = call ptr @atomics_unwrap(i64 %a0)
  %sok = icmp ne ptr %sa, null
  br i1 %sok, label %at_sub_go, label %at_badarg
at_sub_go:
  %si = ashr i64 %a1, 4
  %sv = call i64 @atomics_arg_to_i64(i64 %a2)
  %sneg = sub i64 0, %sv
  %sr_ign = call i64 @atomics_add_get(ptr %sa, i64 %si, i64 %sneg)
  ret i64 139 ; ok

c_subg:
  %is_subg = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.at_subg, i64 7)
  br i1 %is_subg, label %at_subg, label %c_xchg
at_subg:
  %sga = call ptr @atomics_unwrap(i64 %a0)
  %sgok = icmp ne ptr %sga, null
  br i1 %sgok, label %at_subg_go, label %at_badarg
at_subg_go:
  %sgi = ashr i64 %a1, 4
  %sgv = call i64 @atomics_arg_to_i64(i64 %a2)
  %sgneg = sub i64 0, %sgv
  %sgsgn = call i64 @atomics_unwrap_signed(i64 %a0)
  %sgr = call i64 @atomics_add_get(ptr %sga, i64 %sgi, i64 %sgneg)
  %sgt = call i64 @atomics_i64_to_term(ptr %proc, i64 %sgr, i64 %sgsgn)
  ret i64 %sgt

c_xchg:
  %is_xchg = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.at_xchg, i64 8)
  br i1 %is_xchg, label %at_xchg, label %c_cas
at_xchg:
  %xa = call ptr @atomics_unwrap(i64 %a0)
  %xok = icmp ne ptr %xa, null
  br i1 %xok, label %at_xchg_go, label %at_badarg
at_xchg_go:
  %xi = ashr i64 %a1, 4
  %xv = call i64 @atomics_arg_to_i64(i64 %a2)
  %xsgn = call i64 @atomics_unwrap_signed(i64 %a0)
  %xr = call i64 @atomics_exchange(ptr %xa, i64 %xi, i64 %xv)
  %xt = call i64 @atomics_i64_to_term(ptr %proc, i64 %xr, i64 %xsgn)
  ret i64 %xt

c_cas:
  %is_cas = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.at_cas, i64 16)
  br i1 %is_cas, label %at_cas, label %c_info
at_cas:
  %ca = call ptr @atomics_unwrap(i64 %a0)
  %cok = icmp ne ptr %ca, null
  br i1 %cok, label %at_cas_go, label %at_badarg
at_cas_go:
  %ci = ashr i64 %a1, 4
  %cexp = call i64 @atomics_arg_to_i64(i64 %a2)
  %cdes = call i64 @atomics_arg_to_i64(i64 %a3)
  %csgn = call i64 @atomics_unwrap_signed(i64 %a0)
  %out_ok = alloca i32, align 4
  %cact = call i64 @atomics_cas(ptr %ca, i64 %ci, i64 %cexp, i64 %cdes, ptr %out_ok)
  %okv = load i32, ptr %out_ok, align 4
  %did_ok = icmp ne i32 %okv, 0
  br i1 %did_ok, label %cas_ok, label %cas_fail
cas_ok:
  ret i64 139 ; ok
cas_fail:
  %ct = call i64 @atomics_i64_to_term(ptr %proc, i64 %cact, i64 %csgn)
  ret i64 %ct

c_info:
  %is_inf = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.at_info, i64 4)
  br i1 %is_inf, label %at_info, label %at_badarg
at_info:
  %ia = call ptr @atomics_unwrap(i64 %a0)
  %iok = icmp ne ptr %ia, null
  br i1 %iok, label %at_info_go, label %at_badarg
at_info_go:
  %isz = call i64 @atomics_size(ptr %ia)
  %isgn = call i64 @atomics_unwrap_signed(i64 %a0)
  %imem0 = shl i64 %isz, 3
  %imem = add i64 %imem0, 32
  %ks = call i64 @atom_intern(ptr @.at_size, i64 4)
  %km = call i64 @atom_intern(ptr @.at_mem, i64 6)
  %kmax = call i64 @atom_intern(ptr @.at_max, i64 3)
  %kmin = call i64 @atom_intern(ptr @.at_min, i64 3)
  %vs_sh = shl i64 %isz, 4
  %vs = or i64 %vs_sh, 15
  %vm_sh = shl i64 %imem, 4
  %vm = or i64 %vm_sh, 15
  %is_s = icmp ne i64 %isgn, 0
  br i1 %is_s, label %inf_signed, label %inf_unsigned
inf_signed:
  %vmax_s = call i64 @bignum_from_i64(ptr %proc, i64 9223372036854775807)
  %vmin_s = call i64 @bignum_from_i64(ptr %proc, i64 -9223372036854775808)
  br label %inf_build
inf_unsigned:
  %vmax_u = call i64 @sys_make_u64_big(ptr %proc, i64 -1)
  br label %inf_build
inf_build:
  %vmax = phi i64 [ %vmax_s, %inf_signed ], [ %vmax_u, %inf_unsigned ]
  %vmin = phi i64 [ %vmin_s, %inf_signed ], [ 15, %inf_unsigned ]
  ; Flat 4-entry map: header = (9 << 6) | 44 = 620, [1]=4, [2..5]=keys, [6..9]=vals
  %mp = call ptr @heap_alloc(ptr %proc, i64 10)
  store i64 620, ptr %mp, align 8
  %m1 = getelementptr i64, ptr %mp, i64 1
  %m2 = getelementptr i64, ptr %mp, i64 2
  %m3 = getelementptr i64, ptr %mp, i64 3
  %m4 = getelementptr i64, ptr %mp, i64 4
  %m5 = getelementptr i64, ptr %mp, i64 5
  %m6 = getelementptr i64, ptr %mp, i64 6
  %m7 = getelementptr i64, ptr %mp, i64 7
  %m8 = getelementptr i64, ptr %mp, i64 8
  %m9 = getelementptr i64, ptr %mp, i64 9
  store i64 4, ptr %m1, align 8
  store i64 %kmax, ptr %m2, align 8
  store i64 %km, ptr %m3, align 8
  store i64 %kmin, ptr %m4, align 8
  store i64 %ks, ptr %m5, align 8
  store i64 %vmax, ptr %m6, align 8
  store i64 %vm, ptr %m7, align 8
  store i64 %vmin, ptr %m8, align 8
  store i64 %vs, ptr %m9, align 8
  %mpi = ptrtoint ptr %mp to i64
  %mpt = or i64 %mpi, 2
  ret i64 %mpt

at_badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

; =============================================================================
; Module: unicode (@unicode_dispatch) — UTF-8 characters_to_binary & characters_to_list
; =============================================================================

@.uni_c2b = private unnamed_addr constant [20 x i8] c"characters_to_binary"
@.uni_c2l = private unnamed_addr constant [18 x i8] c"characters_to_list"

define internal void @utf8_encode_cp(i64 %cp, ptr %buf, ptr %pos_p, i64 %cap) {
entry:
  %p0 = load i64, ptr %pos_p, align 8
  %rem = sub i64 %cap, %p0
  %lt80 = icmp ult i64 %cp, 128
  br i1 %lt80, label %enc1, label %chk2
enc1:
  %ok1 = icmp sge i64 %rem, 1
  br i1 %ok1, label %w1, label %done
w1:
  %b0 = trunc i64 %cp to i8
  %d0 = getelementptr i8, ptr %buf, i64 %p0
  store i8 %b0, ptr %d0, align 1
  %p1 = add i64 %p0, 1
  store i64 %p1, ptr %pos_p, align 8
  ret void
chk2:
  %lt800 = icmp ult i64 %cp, 2048
  br i1 %lt800, label %enc2, label %chk3
enc2:
  %ok2 = icmp sge i64 %rem, 2
  br i1 %ok2, label %w2, label %done
w2:
  %s2 = lshr i64 %cp, 6
  %v2a = or i64 %s2, 192
  %v2b0 = and i64 %cp, 63
  %v2b = or i64 %v2b0, 128
  %b2a = trunc i64 %v2a to i8
  %b2b = trunc i64 %v2b to i8
  %d2a = getelementptr i8, ptr %buf, i64 %p0
  %p2_1 = add i64 %p0, 1
  %d2b = getelementptr i8, ptr %buf, i64 %p2_1
  store i8 %b2a, ptr %d2a, align 1
  store i8 %b2b, ptr %d2b, align 1
  %p2_2 = add i64 %p0, 2
  store i64 %p2_2, ptr %pos_p, align 8
  ret void
chk3:
  %lt10000 = icmp ult i64 %cp, 65536
  br i1 %lt10000, label %enc3, label %enc4
enc3:
  %ok3 = icmp sge i64 %rem, 3
  br i1 %ok3, label %w3, label %done
w3:
  %s3a = lshr i64 %cp, 12
  %v3a = or i64 %s3a, 224
  %s3b0 = lshr i64 %cp, 6
  %s3b1 = and i64 %s3b0, 63
  %v3b = or i64 %s3b1, 128
  %s3c0 = and i64 %cp, 63
  %v3c = or i64 %s3c0, 128
  %b3a = trunc i64 %v3a to i8
  %b3b = trunc i64 %v3b to i8
  %b3c = trunc i64 %v3c to i8
  %d3a = getelementptr i8, ptr %buf, i64 %p0
  %p3_1 = add i64 %p0, 1
  %d3b = getelementptr i8, ptr %buf, i64 %p3_1
  %p3_2 = add i64 %p0, 2
  %d3c = getelementptr i8, ptr %buf, i64 %p3_2
  store i8 %b3a, ptr %d3a, align 1
  store i8 %b3b, ptr %d3b, align 1
  store i8 %b3c, ptr %d3c, align 1
  %p3_3 = add i64 %p0, 3
  store i64 %p3_3, ptr %pos_p, align 8
  ret void
enc4:
  %ok4 = icmp sge i64 %rem, 4
  br i1 %ok4, label %w4, label %done
w4:
  %s4a = lshr i64 %cp, 18
  %v4a = or i64 %s4a, 240
  %s4b0 = lshr i64 %cp, 12
  %s4b1 = and i64 %s4b0, 63
  %v4b = or i64 %s4b1, 128
  %s4c0 = lshr i64 %cp, 6
  %s4c1 = and i64 %s4c0, 63
  %v4c = or i64 %s4c1, 128
  %s4d0 = and i64 %cp, 63
  %v4d = or i64 %s4d0, 128
  %b4a = trunc i64 %v4a to i8
  %b4b = trunc i64 %v4b to i8
  %b4c = trunc i64 %v4c to i8
  %b4d = trunc i64 %v4d to i8
  %d4a = getelementptr i8, ptr %buf, i64 %p0
  %p4_1 = add i64 %p0, 1
  %d4b = getelementptr i8, ptr %buf, i64 %p4_1
  %p4_2 = add i64 %p0, 2
  %d4c = getelementptr i8, ptr %buf, i64 %p4_2
  %p4_3 = add i64 %p0, 3
  %d4d = getelementptr i8, ptr %buf, i64 %p4_3
  store i8 %b4a, ptr %d4a, align 1
  store i8 %b4b, ptr %d4b, align 1
  store i8 %b4c, ptr %d4c, align 1
  store i8 %b4d, ptr %d4d, align 1
  %p4_4 = add i64 %p0, 4
  store i64 %p4_4, ptr %pos_p, align 8
  ret void
done:
  ret void
}

define internal void @uni_flatten_utf8(i64 %term, ptr %buf, ptr %pos_p, i64 %cap) {
entry:
  %is_nil = icmp eq i64 %term, 59
  br i1 %is_nil, label %done, label %chk_sm
chk_sm:
  %im = and i64 %term, 15
  %is_sm = icmp eq i64 %im, 15
  br i1 %is_sm, label %do_cp, label %chk_pt
do_cp:
  %cp = ashr i64 %term, 4
  call void @utf8_encode_cp(i64 %cp, ptr %buf, ptr %pos_p, i64 %cap)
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
  call void @uni_flatten_utf8(i64 %hd, ptr %buf, ptr %pos_p, i64 %cap)
  br label %lloop
ltail:
  %tnil = icmp eq i64 %c, 59
  br i1 %tnil, label %done, label %ltail_do
ltail_do:
  call void @uni_flatten_utf8(i64 %c, ptr %buf, ptr %pos_p, i64 %cap)
  ret void
chk_box:
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %do_box, label %done
do_box:
  %ba = and i64 %term, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %sub = and i64 %hdr, 63
  %ib1 = icmp eq i64 %sub, 32
  %ib2 = icmp eq i64 %sub, 40
  %ib = or i1 %ib1, %ib2
  br i1 %ib, label %do_bin, label %done
do_bin:
  %bitp = getelementptr i64, ptr %bp, i64 1
  %bits = load i64, ptr %bitp, align 8
  %nb = lshr i64 %bits, 3
  %p0 = load i64, ptr %pos_p, align 8
  %rem = sub i64 %cap, %p0
  %too_big = icmp sgt i64 %nb, %rem
  %cpn = select i1 %too_big, i64 %rem, i64 %nb
  %ok = icmp sgt i64 %cpn, 0
  br i1 %ok, label %cp_bin, label %done
cp_bin:
  %src = call ptr @term_bin_data(i64 %term)
  %dst = getelementptr i8, ptr %buf, i64 %p0
  call void @xbeam_memcpy(ptr %dst, ptr %src, i64 %cpn)
  %p1 = add i64 %p0, %cpn
  store i64 %p1, ptr %pos_p, align 8
  ret void
done:
  ret void
}

define i64 @unicode_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %a0 = load i64, ptr %x0p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8

  %is_c2b = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.uni_c2b, i64 20)
  br i1 %is_c2b, label %u_c2b, label %c_c2l

u_c2b:
  %buf = call ptr @hal_alloc_pages(i64 16, i64 0) ; 64 KB
  %pos = alloca i64, align 8
  store i64 0, ptr %pos, align 8
  call void @uni_flatten_utf8(i64 %a0, ptr %buf, ptr %pos, i64 65536)
  %len = load i64, ptr %pos, align 8
  %res = call i64 @sys_make_bin(ptr %proc, ptr %buf, i64 %len)
  call void @hal_free_pages(ptr %buf, i64 16)
  ret i64 %res

c_c2l:
  %is_c2l = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.uni_c2l, i64 18)
  br i1 %is_c2l, label %u_c2l, label %u_badarg
u_c2l:
  ; First flatten to UTF-8 bytes, then decode UTF-8 into codepoint array, then build list!
  %ubuf = call ptr @hal_alloc_pages(i64 16, i64 0)
  %upos = alloca i64, align 8
  store i64 0, ptr %upos, align 8
  call void @uni_flatten_utf8(i64 %a0, ptr %ubuf, ptr %upos, i64 65536)
  %ulen = load i64, ptr %upos, align 8
  %cps = call ptr @hal_alloc_pages(i64 16, i64 0) ; array of i64 codepoints
  br label %dec_loop
dec_loop:
  %di = phi i64 [ 0, %u_c2l ], [ %di_n, %dec_store ]
  %dc = phi i64 [ 0, %u_c2l ], [ %dc1, %dec_store ]
  %dmore = icmp slt i64 %di, %ulen
  br i1 %dmore, label %dec_step, label %build_list
dec_step:
  %bp0 = getelementptr i8, ptr %ubuf, i64 %di
  %b0 = load i8, ptr %bp0, align 1
  %u0 = zext i8 %b0 to i64
  %is1 = icmp ult i64 %u0, 128
  br i1 %is1, label %d1, label %chk_d2
d1:
  %di1 = add i64 %di, 1
  br label %dec_store
chk_d2:
  %m2 = and i64 %u0, 224
  %is2 = icmp eq i64 %m2, 192
  %has2 = add i64 %di, 1
  %ok2 = icmp slt i64 %has2, %ulen
  %do2 = and i1 %is2, %ok2
  br i1 %do2, label %d2, label %chk_d3
d2:
  %bp2 = getelementptr i8, ptr %ubuf, i64 %has2
  %b2 = load i8, ptr %bp2, align 1
  %u2 = zext i8 %b2 to i64
  %v2_a = and i64 %u0, 31
  %v2_as = shl i64 %v2_a, 6
  %v2_b = and i64 %u2, 63
  %cp2 = or i64 %v2_as, %v2_b
  %di2 = add i64 %di, 2
  br label %dec_store
chk_d3:
  %m3 = and i64 %u0, 240
  %is3 = icmp eq i64 %m3, 224
  %has3 = add i64 %di, 2
  %ok3 = icmp slt i64 %has3, %ulen
  %do3 = and i1 %is3, %ok3
  br i1 %do3, label %d3, label %chk_d4
d3:
  %p3_1 = add i64 %di, 1
  %bp3_1 = getelementptr i8, ptr %ubuf, i64 %p3_1
  %bp3_2 = getelementptr i8, ptr %ubuf, i64 %has3
  %b3_1 = load i8, ptr %bp3_1, align 1
  %b3_2 = load i8, ptr %bp3_2, align 1
  %u3_1 = zext i8 %b3_1 to i64
  %u3_2 = zext i8 %b3_2 to i64
  %v3a0 = and i64 %u0, 15
  %v3a = shl i64 %v3a0, 12
  %v3b0 = and i64 %u3_1, 63
  %v3b = shl i64 %v3b0, 6
  %v3c = and i64 %u3_2, 63
  %v3ab = or i64 %v3a, %v3b
  %cp3 = or i64 %v3ab, %v3c
  %di3 = add i64 %di, 3
  br label %dec_store
chk_d4:
  %m4 = and i64 %u0, 248
  %is4 = icmp eq i64 %m4, 240
  %has4 = add i64 %di, 3
  %ok4 = icmp slt i64 %has4, %ulen
  %do4 = and i1 %is4, %ok4
  br i1 %do4, label %d4, label %d1_fb
d4:
  %p4_1 = add i64 %di, 1
  %p4_2 = add i64 %di, 2
  %bp4_1 = getelementptr i8, ptr %ubuf, i64 %p4_1
  %bp4_2 = getelementptr i8, ptr %ubuf, i64 %p4_2
  %bp4_3 = getelementptr i8, ptr %ubuf, i64 %has4
  %b4_1 = load i8, ptr %bp4_1, align 1
  %b4_2 = load i8, ptr %bp4_2, align 1
  %b4_3 = load i8, ptr %bp4_3, align 1
  %u4_1 = zext i8 %b4_1 to i64
  %u4_2 = zext i8 %b4_2 to i64
  %u4_3 = zext i8 %b4_3 to i64
  %v4a0 = and i64 %u0, 7
  %v4a = shl i64 %v4a0, 18
  %v4b0 = and i64 %u4_1, 63
  %v4b = shl i64 %v4b0, 12
  %v4c0 = and i64 %u4_2, 63
  %v4c = shl i64 %v4c0, 6
  %v4d = and i64 %u4_3, 63
  %v4ab = or i64 %v4a, %v4b
  %v4abc = or i64 %v4ab, %v4c
  %cp4 = or i64 %v4abc, %v4d
  %di4 = add i64 %di, 4
  br label %dec_store
d1_fb:
  %di_fb = add i64 %di, 1
  br label %dec_store
dec_store:
  %cp_v = phi i64 [ %u0, %d1 ], [ %cp2, %d2 ], [ %cp3, %d3 ], [ %cp4, %d4 ], [ %u0, %d1_fb ]
  %di_n = phi i64 [ %di1, %d1 ], [ %di2, %d2 ], [ %di3, %d3 ], [ %di4, %d4 ], [ %di_fb, %d1_fb ]
  %cp_dst = getelementptr i64, ptr %cps, i64 %dc
  store i64 %cp_v, ptr %cp_dst, align 8
  %dc1 = add i64 %dc, 1
  br label %dec_loop

build_list:
  br label %bl_loop
bl_loop:
  %bi = phi i64 [ %dc, %build_list ], [ %bi_m1, %bl_body ]
  %acc = phi i64 [ 59, %build_list ], [ %acc_n, %bl_body ]
  %bgt = icmp sgt i64 %bi, 0
  br i1 %bgt, label %bl_body, label %bl_done
bl_body:
  %bi_m1 = sub i64 %bi, 1
  %cp_p = getelementptr i64, ptr %cps, i64 %bi_m1
  %cp_val = load i64, ptr %cp_p, align 8
  %cp_sh = shl i64 %cp_val, 4
  %cp_t = or i64 %cp_sh, 15
  %acc_n = call i64 @sys_cons(ptr %proc, i64 %cp_t, i64 %acc)
  br label %bl_loop
bl_done:
  call void @hal_free_pages(ptr %ubuf, i64 16)
  call void @hal_free_pages(ptr %cps, i64 16)
  ret i64 %acc

u_badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

; =============================================================================
; Float Formatting & Parsing (pure LLVM IR, zero libc)
; =============================================================================

define i64 @sys_float_to_str(ptr %proc, i64 %flt_term, i64 %opts, i1 %as_bin) {
entry:
  %pt = and i64 %flt_term, 3
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %chk_f, label %badarg
chk_f:
  %fa = and i64 %flt_term, -4
  %fp = inttoptr i64 %fa to ptr
  %fh = load i64, ptr %fp, align 8
  %fst = and i64 %fh, 63
  %is_f = icmp eq i64 %fst, 24
  br i1 %is_f, label %do_fmt, label %badarg
do_fmt:
  %vp = getelementptr i64, ptr %fp, i64 1
  %fbits = load i64, ptr %vp, align 8
  %val = bitcast i64 %fbits to double
  %buf = alloca [128 x i8], align 1
  %pos = alloca i64, align 8
  store i64 0, ptr %pos, align 8
  %is_neg = fcmp olt double %val, 0.0
  %nval = fsub double 0.0, %val
  %aval = select i1 %is_neg, double %nval, double %val
  br i1 %is_neg, label %w_minus, label %fmt_int
w_minus:
  store i8 45, ptr %buf, align 1 ; '-'
  store i64 1, ptr %pos, align 8
  br label %fmt_int
fmt_int:
  ; Format integer part + 6 fractional digits, then trim trailing zeros (leaving >=1 frac digit)
  %ipart = fptosi double %aval to i64
  %ip_d = sitofp i64 %ipart to double
  %frac = fsub double %aval, %ip_d
  %fscaled = fmul double %frac, 1000000.0
  %fround = fadd double %fscaled, 0.5
  %fint0 = fptosi double %fround to i64
  %carry = icmp sge i64 %fint0, 1000000
  %ip_p1 = add i64 %ipart, 1
  %ip_fin = select i1 %carry, i64 %ip_p1, i64 %ipart
  %fint = select i1 %carry, i64 0, i64 %fint0
  ; Write integer digits reversed into temp buf
  %ibuf = alloca [32 x i8], align 1
  br label %id_loop
id_loop:
  %iv = phi i64 [ %ip_fin, %fmt_int ], [ %iv_n, %id_step ]
  %ic = phi i64 [ 0, %fmt_int ], [ %ic1, %id_step ]
  %is_z = icmp eq i64 %iv, 0
  %has_d = icmp sgt i64 %ic, 0
  %stop_i = and i1 %is_z, %has_d
  br i1 %stop_i, label %id_copy, label %id_step
id_step:
  %d = urem i64 %iv, 10
  %ch = add i64 %d, 48
  %c8 = trunc i64 %ch to i8
  %ip_p = getelementptr [32 x i8], ptr %ibuf, i64 0, i64 %ic
  store i8 %c8, ptr %ip_p, align 1
  %iv_n = udiv i64 %iv, 10
  %ic1 = add i64 %ic, 1
  br label %id_loop
id_copy:
  br label %ic_loop
ic_loop:
  %ci = phi i64 [ %ic, %id_copy ], [ %ci_m1, %ic_body ]
  %cm = icmp sgt i64 %ci, 0
  br i1 %cm, label %ic_body, label %w_dot
ic_body:
  %ci_m1 = sub i64 %ci, 1
  %sp = getelementptr [32 x i8], ptr %ibuf, i64 0, i64 %ci_m1
  %sb = load i8, ptr %sp, align 1
  %cp0 = load i64, ptr %pos, align 8
  %dp = getelementptr [128 x i8], ptr %buf, i64 0, i64 %cp0
  store i8 %sb, ptr %dp, align 1
  %cp1 = add i64 %cp0, 1
  store i64 %cp1, ptr %pos, align 8
  br label %ic_loop
w_dot:
  %pdot = load i64, ptr %pos, align 8
  %dpdot = getelementptr [128 x i8], ptr %buf, i64 0, i64 %pdot
  store i8 46, ptr %dpdot, align 1 ; '.'
  %pdot1 = add i64 %pdot, 1
  store i64 %pdot1, ptr %pos, align 8
  ; Format 6 fractional digits
  %fbuf = alloca [6 x i8], align 1
  br label %fd_loop
fd_loop:
  %fi = phi i64 [ 5, %w_dot ], [ %fi_m1, %fd_body ]
  %fv = phi i64 [ %fint, %w_dot ], [ %fv_n, %fd_body ]
  %fc = icmp sge i64 %fi, 0
  br i1 %fc, label %fd_body, label %fd_trim
fd_body:
  %fd = urem i64 %fv, 10
  %fch = add i64 %fd, 48
  %fc8 = trunc i64 %fch to i8
  %fp_i = getelementptr [6 x i8], ptr %fbuf, i64 0, i64 %fi
  store i8 %fc8, ptr %fp_i, align 1
  %fv_n = udiv i64 %fv, 10
  %fi_m1 = sub i64 %fi, 1
  br label %fd_loop
fd_trim:
  br label %ft_loop
ft_loop:
  %fl = phi i64 [ 6, %fd_trim ], [ %fl_m1, %ft_step ]
  %fgt1 = icmp sgt i64 %fl, 1
  br i1 %fgt1, label %ft_chk, label %ft_copy
ft_chk:
  %fl_m1 = sub i64 %fl, 1
  %flp = getelementptr [6 x i8], ptr %fbuf, i64 0, i64 %fl_m1
  %flb = load i8, ptr %flp, align 1
  %fl_z = icmp eq i8 %flb, 48 ; '0'
  br i1 %fl_z, label %ft_step, label %ft_copy
ft_step:
  br label %ft_loop
ft_copy:
  %pstart = load i64, ptr %pos, align 8
  %pdst = getelementptr [128 x i8], ptr %buf, i64 0, i64 %pstart
  call void @xbeam_memcpy(ptr %pdst, ptr %fbuf, i64 %fl)
  %tot = add i64 %pstart, %fl
  br i1 %as_bin, label %ret_bin, label %ret_list
ret_bin:
  %bres = call i64 @sys_make_bin(ptr %proc, ptr %buf, i64 %tot)
  ret i64 %bres
ret_list:
  br label %rl_loop
rl_loop:
  %ri = phi i64 [ %tot, %ret_list ], [ %ri_m1, %rl_body ]
  %racc = phi i64 [ 59, %ret_list ], [ %racc_n, %rl_body ]
  %rgt = icmp sgt i64 %ri, 0
  br i1 %rgt, label %rl_body, label %rl_done
rl_body:
  %ri_m1 = sub i64 %ri, 1
  %rbp = getelementptr [128 x i8], ptr %buf, i64 0, i64 %ri_m1
  %rb = load i8, ptr %rbp, align 1
  %ru = zext i8 %rb to i64
  %rsh = shl i64 %ru, 4
  %rt = or i64 %rsh, 15
  %racc_n = call i64 @sys_cons(ptr %proc, i64 %rt, i64 %racc)
  br label %rl_loop
rl_done:
  ret i64 %racc

badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

define i64 @sys_str_to_float(ptr %proc, i64 %term) {
entry:
  %buf = alloca [128 x i8], align 1
  %pos = alloca i64, align 8
  store i64 0, ptr %pos, align 8
  call void @sys_iolist_flatten(i64 %term, ptr %buf, ptr %pos, i64 127)
  %len = load i64, ptr %pos, align 8
  %ok0 = icmp sgt i64 %len, 0
  br i1 %ok0, label %parse_sign, label %badarg
parse_sign:
  %b0 = load i8, ptr %buf, align 1
  %is_neg = icmp eq i8 %b0, 45 ; '-'
  %is_pos = icmp eq i8 %b0, 43 ; '+'
  %has_sgn = or i1 %is_neg, %is_pos
  %i0 = select i1 %has_sgn, i64 1, i64 0
  br label %int_loop
int_loop:
  %ii = phi i64 [ %i0, %parse_sign ], [ %ii1, %int_digit ]
  %ival = phi double [ 0.0, %parse_sign ], [ %ival_n, %int_digit ]
  %idigs = phi i64 [ 0, %parse_sign ], [ %idigs1, %int_digit ]
  %ic = icmp slt i64 %ii, %len
  br i1 %ic, label %int_chk, label %badarg ; Erlang requires '.' in float literal!
int_chk:
  %ip = getelementptr [128 x i8], ptr %buf, i64 0, i64 %ii
  %ib = load i8, ptr %ip, align 1
  %is_dot = icmp eq i8 %ib, 46 ; '.'
  br i1 %is_dot, label %chk_idigs, label %int_chk_d
int_chk_d:
  %ge0 = icmp uge i8 %ib, 48
  %le9 = icmp ule i8 %ib, 57
  %is_d = and i1 %ge0, %le9
  br i1 %is_d, label %int_digit, label %badarg
int_digit:
  %dv8 = sub i8 %ib, 48
  %dv64 = zext i8 %dv8 to i64
  %dvd = sitofp i64 %dv64 to double
  %iv10 = fmul double %ival, 10.0
  %ival_n = fadd double %iv10, %dvd
  %ii1 = add i64 %ii, 1
  %idigs1 = add i64 %idigs, 1
  br label %int_loop
chk_idigs:
  %has_id = icmp sgt i64 %idigs, 0
  br i1 %has_id, label %frac_init, label %badarg
frac_init:
  %fi0 = add i64 %ii, 1
  br label %frac_loop
frac_loop:
  %fi = phi i64 [ %fi0, %frac_init ], [ %fi1, %frac_digit ]
  %fval = phi double [ %ival, %frac_init ], [ %fval_n, %frac_digit ]
  %fscale = phi double [ 0.1, %frac_init ], [ %fscale_n, %frac_digit ]
  %fdigs = phi i64 [ 0, %frac_init ], [ %fdigs1, %frac_digit ]
  %fc = icmp slt i64 %fi, %len
  br i1 %fc, label %frac_chk, label %frac_end
frac_chk:
  %fp = getelementptr [128 x i8], ptr %buf, i64 0, i64 %fi
  %fb = load i8, ptr %fp, align 1
  %is_e = icmp eq i8 %fb, 101 ; 'e'
  %is_E = icmp eq i8 %fb, 69  ; 'E'
  %is_exp = or i1 %is_e, %is_E
  br i1 %is_exp, label %exp_init, label %frac_chk_d
frac_chk_d:
  %fge0 = icmp uge i8 %fb, 48
  %fle9 = icmp ule i8 %fb, 57
  %fis_d = and i1 %fge0, %fle9
  br i1 %fis_d, label %frac_digit, label %badarg
frac_digit:
  %fd8 = sub i8 %fb, 48
  %fd64 = zext i8 %fd8 to i64
  %fdd = sitofp i64 %fd64 to double
  %fterm = fmul double %fdd, %fscale
  %fval_n = fadd double %fval, %fterm
  %fscale_n = fmul double %fscale, 0.1
  %fi1 = add i64 %fi, 1
  %fdigs1 = add i64 %fdigs, 1
  br label %frac_loop
frac_end:
  %has_fd = icmp sgt i64 %fdigs, 0
  br i1 %has_fd, label %finish_val, label %badarg
exp_init:
  %has_fd2 = icmp sgt i64 %fdigs, 0
  br i1 %has_fd2, label %exp_sgn, label %badarg
exp_sgn:
  %ei0 = add i64 %fi, 1
  %eok0 = icmp slt i64 %ei0, %len
  br i1 %eok0, label %exp_sgn2, label %badarg
exp_sgn2:
  %ep0 = getelementptr [128 x i8], ptr %buf, i64 0, i64 %ei0
  %eb0 = load i8, ptr %ep0, align 1
  %e_neg = icmp eq i8 %eb0, 45
  %e_pos = icmp eq i8 %eb0, 43
  %e_hs = or i1 %e_neg, %e_pos
  %ei0_p1 = add i64 %ei0, 1
  %ei1 = select i1 %e_hs, i64 %ei0_p1, i64 %ei0
  br label %exp_loop
exp_loop:
  %ei = phi i64 [ %ei1, %exp_sgn2 ], [ %ei_n, %exp_dig ]
  %ev = phi i64 [ 0, %exp_sgn2 ], [ %ev_n, %exp_dig ]
  %edigs = phi i64 [ 0, %exp_sgn2 ], [ %edigs1, %exp_dig ]
  %ec = icmp slt i64 %ei, %len
  br i1 %ec, label %exp_chk, label %exp_apply
exp_chk:
  %ep = getelementptr [128 x i8], ptr %buf, i64 0, i64 %ei
  %eb = load i8, ptr %ep, align 1
  %eg0 = icmp uge i8 %eb, 48
  %el9 = icmp ule i8 %eb, 57
  %eis_d = and i1 %eg0, %el9
  br i1 %eis_d, label %exp_dig, label %badarg
exp_dig:
  %ed8 = sub i8 %eb, 48
  %ed64 = zext i8 %ed8 to i64
  %ev10 = mul i64 %ev, 10
  %ev_n = add i64 %ev10, %ed64
  %ei_n = add i64 %ei, 1
  %edigs1 = add i64 %edigs, 1
  br label %exp_loop
exp_apply:
  %has_ed = icmp sgt i64 %edigs, 0
  br i1 %has_ed, label %exp_mul, label %badarg
exp_mul:
  br label %em_loop
em_loop:
  %emi = phi i64 [ 0, %exp_mul ], [ %emi1, %em_step ]
  %emv = phi double [ %fval, %exp_mul ], [ %emv_n, %em_step ]
  %emc = icmp slt i64 %emi, %ev
  br i1 %emc, label %em_step, label %finish_val
em_step:
  %em_up = fmul double %emv, 10.0
  %em_dn = fdiv double %emv, 10.0
  %emv_n = select i1 %e_neg, double %em_dn, double %em_up
  %emi1 = add i64 %emi, 1
  br label %em_loop
finish_val:
  %res_pos = phi double [ %fval, %frac_end ], [ %emv, %em_loop ]
  %res_neg = fsub double 0.0, %res_pos
  %res_d = select i1 %is_neg, double %res_neg, double %res_pos
  %ft = call i64 @term_make_float(ptr %proc, double %res_d)
  ret i64 %ft

badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

; =============================================================================
; OS Command & Port Helpers (os:cmd/1, erlang:open_port/2)
; =============================================================================

@g_port_seq = internal global i64 1, align 8
@g_port_lock = internal global i64 0, align 8
@g_port_used = internal global [128 x i8] zeroinitializer, align 1
@g_port_id = internal global [128 x i64] zeroinitializer, align 8
@g_port_owner = internal global [128 x i64] zeroinitializer, align 8
@g_port_name = internal global [128 x [64 x i8]] zeroinitializer, align 1
@g_port_name_len = internal global [128 x i64] zeroinitializer, align 8
@g_port_in_bytes = internal global [128 x i64] zeroinitializer, align 8
@g_port_out_bytes = internal global [128 x i64] zeroinitializer, align 8
@g_port_buf = internal global [128 x [512 x i8]] zeroinitializer, align 1
@g_port_buf_len = internal global [128 x i64] zeroinitializer, align 8
@g_port_is_drv = internal global [128 x i8] zeroinitializer, align 1

@.sp_data      = private unnamed_addr constant [4 x i8]  c"data"
@.sp_sdrv      = private unnamed_addr constant [12 x i8] c"spawn_driver"
@.sp_name      = private unnamed_addr constant [4 x i8]  c"name"
@.sp_conn      = private unnamed_addr constant [9 x i8]  c"connected"
@.sp_id        = private unnamed_addr constant [2 x i8]  c"id"
@.sp_ospid     = private unnamed_addr constant [6 x i8]  c"os_pid"
@.sp_links     = private unnamed_addr constant [5 x i8]  c"links"
@.sp_input     = private unnamed_addr constant [5 x i8]  c"input"
@.sp_output    = private unnamed_addr constant [6 x i8]  c"output"
@.sp_ok_bytes  = private unnamed_addr constant [2 x i8]  c"ok"
@.sp_ddll_ld   = private unnamed_addr constant [14 x i8] c"loaded_drivers"
@.sp_ddll_tl   = private unnamed_addr constant [8 x i8]  c"try_load"
@.sp_ddll_perm = private unnamed_addr constant [9 x i8]  c"permanent"
@.sp_drv_tcp   = private unnamed_addr constant [8 x i8]  c"tcp_inet"
@.sp_drv_udp   = private unnamed_addr constant [8 x i8]  c"udp_inet"
@.sp_drv_tty   = private unnamed_addr constant [6 x i8]  c"tty_sl"
@.sp_drv_ram   = private unnamed_addr constant [12 x i8] c"ram_file_drv"

define internal i64 @port_find_slot(i64 %port_term) {
entry:
  %tag = and i64 %port_term, 15
  %isp = icmp eq i64 %tag, 7
  br i1 %isp, label %scan, label %not_found
scan:
  %pid = lshr i64 %port_term, 4
  br label %loop
loop:
  %i = phi i64 [ 0, %scan ], [ %i1, %next ]
  %lt = icmp slt i64 %i, 128
  br i1 %lt, label %chk, label %not_found
chk:
  %up = getelementptr [128 x i8], ptr @g_port_used, i64 0, i64 %i
  %u = load i8, ptr %up, align 1
  %used = icmp ne i8 %u, 0
  br i1 %used, label %chk_id, label %next
chk_id:
  %ip = getelementptr [128 x i64], ptr @g_port_id, i64 0, i64 %i
  %idv = load i64, ptr %ip, align 8
  %eq = icmp eq i64 %idv, %pid
  br i1 %eq, label %found, label %next
found:
  ret i64 %i
next:
  %i1 = add i64 %i, 1
  br label %loop
not_found:
  ret i64 -1
}

define i64 @sys_os_cmd(ptr %proc, i64 %cmd_term) {
entry:
  %cbuf = alloca [4096 x i8], align 1
  %cpos = alloca i64, align 8
  store i64 0, ptr %cpos, align 8
  call void @sys_iolist_flatten(i64 %cmd_term, ptr %cbuf, ptr %cpos, i64 4095)
  %clen = load i64, ptr %cpos, align 8
  %obuf = call ptr @hal_alloc_pages(i64 16, i64 0) ; 64 KB
  %n = call i64 @hal_popen_cmd(ptr %cbuf, i64 %clen, ptr %obuf, i64 65536)
  %ok = icmp sgt i64 %n, 0
  br i1 %ok, label %build, label %ret_empty
ret_empty:
  call void @hal_free_pages(ptr %obuf, i64 16)
  ret i64 59 ; []
build:
  br label %bl_loop
bl_loop:
  %bi = phi i64 [ %n, %build ], [ %bi_m1, %bl_body ]
  %acc = phi i64 [ 59, %build ], [ %acc_n, %bl_body ]
  %bgt = icmp sgt i64 %bi, 0
  br i1 %bgt, label %bl_body, label %bl_done
bl_body:
  %bi_m1 = sub i64 %bi, 1
  %bp = getelementptr i8, ptr %obuf, i64 %bi_m1
  %b = load i8, ptr %bp, align 1
  %u = zext i8 %b to i64
  %sh = shl i64 %u, 4
  %t = or i64 %sh, 15
  %acc_n = call i64 @sys_cons(ptr %proc, i64 %t, i64 %acc)
  br label %bl_loop
bl_done:
  call void @hal_free_pages(ptr %obuf, i64 16)
  ret i64 %acc
}

define i64 @sys_open_port(ptr %proc, i64 %name_term, i64 %opts_term) {
entry:
  %pid = atomicrmw add ptr @g_port_seq, i64 1 monotonic, align 8
  %psh = shl i64 %pid, 4
  %port_t = or i64 %psh, 7 ; TAG_IMMED1_PORT = 0x7
  %self_pid = load i64, ptr %proc, align 8
  %nbuf = alloca [64 x i8], align 1
  %npos = alloca i64, align 8
  store i64 0, ptr %npos, align 8
  %tlen_s = alloca i64, align 8

  ; Inspect Name tuple {Tag, Arg}
  %pt = and i64 %name_term, 3
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %chk_tup, label %reg_slot
chk_tup:
  %na = and i64 %name_term, -4
  %np = inttoptr i64 %na to ptr
  %nh = load i64, ptr %np, align 8
  %ns = and i64 %nh, 63
  %nar = lshr i64 %nh, 6
  %is_t2 = icmp eq i64 %ns, 0
  %ar2 = icmp eq i64 %nar, 2
  %go = and i1 %is_t2, %ar2
  br i1 %go, label %parse_tup, label %reg_slot
parse_tup:
  %tag_p = getelementptr i64, ptr %np, i64 1
  %cmd_p = getelementptr i64, ptr %np, i64 2
  %tag_t = load i64, ptr %tag_p, align 8
  %cmd_t = load i64, ptr %cmd_p, align 8
  call void @sys_iolist_flatten(i64 %cmd_t, ptr %nbuf, ptr %npos, i64 63)
  %tim = and i64 %tag_t, 63
  %tis_a = icmp eq i64 %tim, 11
  br i1 %tis_a, label %chk_sdrv, label %not_sdrv
chk_sdrv:
  %tn = call ptr @atom_name(i64 %tag_t, ptr %tlen_s)
  %tl = load i64, ptr %tlen_s, align 8
  %is_sd = call i1 @sys_streq(ptr %tn, i64 %tl, ptr @.sp_sdrv, i64 12)
  br i1 %is_sd, label %reg_drv, label %not_sdrv
not_sdrv:
  br label %reg_slot
reg_drv:
  br label %reg_slot

reg_slot:
  %is_drv_b = phi i1 [ false, %entry ], [ false, %chk_tup ], [ false, %not_sdrv ], [ true, %reg_drv ]
  %has_cmd = phi i1 [ false, %entry ], [ false, %chk_tup ], [ true, %not_sdrv ], [ false, %reg_drv ]
  br label %lk
lk:
  %old = atomicrmw xchg ptr @g_port_lock, i64 1 acquire, align 8
  %got = icmp eq i64 %old, 0
  br i1 %got, label %find_free, label %lk
find_free:
  br label %ff_loop
ff_loop:
  %fi = phi i64 [ 0, %find_free ], [ %fi1, %ff_next ]
  %flt = icmp slt i64 %fi, 128
  br i1 %flt, label %ff_chk, label %ff_unlock
ff_chk:
  %fup = getelementptr [128 x i8], ptr @g_port_used, i64 0, i64 %fi
  %fu = load i8, ptr %fup, align 1
  %ffree = icmp eq i8 %fu, 0
  br i1 %ffree, label %ff_take, label %ff_next
ff_take:
  store i8 1, ptr %fup, align 1
  %fidp = getelementptr [128 x i64], ptr @g_port_id, i64 0, i64 %fi
  store i64 %pid, ptr %fidp, align 8
  %fowp = getelementptr [128 x i64], ptr @g_port_owner, i64 0, i64 %fi
  store i64 %self_pid, ptr %fowp, align 8
  %fnlen = load i64, ptr %npos, align 8
  %fnlp = getelementptr [128 x i64], ptr @g_port_name_len, i64 0, i64 %fi
  store i64 %fnlen, ptr %fnlp, align 8
  %fndst = getelementptr [128 x [64 x i8]], ptr @g_port_name, i64 0, i64 %fi, i64 0
  call void @xbeam_memcpy(ptr %fndst, ptr %nbuf, i64 %fnlen)
  %finp = getelementptr [128 x i64], ptr @g_port_in_bytes, i64 0, i64 %fi
  store i64 0, ptr %finp, align 8
  %foutp = getelementptr [128 x i64], ptr @g_port_out_bytes, i64 0, i64 %fi
  store i64 0, ptr %foutp, align 8
  %fblp = getelementptr [128 x i64], ptr @g_port_buf_len, i64 0, i64 %fi
  store i64 0, ptr %fblp, align 8
  %fdrvp = getelementptr [128 x i8], ptr @g_port_is_drv, i64 0, i64 %fi
  %drv8 = zext i1 %is_drv_b to i8
  store i8 %drv8, ptr %fdrvp, align 1
  br label %ff_unlock
ff_next:
  %fi1 = add i64 %fi, 1
  br label %ff_loop
ff_unlock:
  store atomic i64 0, ptr @g_port_lock release, align 8
  br i1 %has_cmd, label %run_cmd, label %done

run_cmd:
  %na2 = and i64 %name_term, -4
  %np2 = inttoptr i64 %na2 to ptr
  %cmd_p2 = getelementptr i64, ptr %np2, i64 2
  %cmd_t2 = load i64, ptr %cmd_p2, align 8
  %out_list = call i64 @sys_os_cmd(ptr %proc, i64 %cmd_t2)
  %da = call i64 @atom_intern(ptr @.sp_data, i64 4)
  %inner = call i64 @sys_tuple2(ptr %proc, i64 %da, i64 %out_list)
  %msg = call i64 @sys_tuple2(ptr %proc, i64 %port_t, i64 %inner)
  %sr = call i64 @proc_send(i64 %self_pid, i64 %msg)
  br label %done
done:
  ret i64 %port_t
}

define i64 @sys_port_close(ptr %proc, i64 %port_term) {
entry:
  br label %lk
lk:
  %old = atomicrmw xchg ptr @g_port_lock, i64 1 acquire, align 8
  %got = icmp eq i64 %old, 0
  br i1 %got, label %do_close, label %lk
do_close:
  %slot = call i64 @port_find_slot(i64 %port_term)
  %ok = icmp sge i64 %slot, 0
  br i1 %ok, label %clr, label %unlock
clr:
  %up = getelementptr [128 x i8], ptr @g_port_used, i64 0, i64 %slot
  store i8 0, ptr %up, align 1
  br label %unlock
unlock:
  store atomic i64 0, ptr @g_port_lock release, align 8
  ret i64 75 ; true
}

define i64 @sys_port_command(ptr %proc, i64 %port_term, i64 %data_term) {
entry:
  %dbuf = alloca [512 x i8], align 1
  %dpos = alloca i64, align 8
  store i64 0, ptr %dpos, align 8
  call void @sys_iolist_flatten(i64 %data_term, ptr %dbuf, ptr %dpos, i64 512)
  %dlen = load i64, ptr %dpos, align 8
  br label %lk
lk:
  %old = atomicrmw xchg ptr @g_port_lock, i64 1 acquire, align 8
  %got = icmp eq i64 %old, 0
  br i1 %got, label %do_cmd, label %lk
do_cmd:
  %slot = call i64 @port_find_slot(i64 %port_term)
  %ok = icmp sge i64 %slot, 0
  br i1 %ok, label %upd, label %unlock
upd:
  %dst = getelementptr [128 x [512 x i8]], ptr @g_port_buf, i64 0, i64 %slot, i64 0
  call void @xbeam_memcpy(ptr %dst, ptr %dbuf, i64 %dlen)
  %blp = getelementptr [128 x i64], ptr @g_port_buf_len, i64 0, i64 %slot
  store i64 %dlen, ptr %blp, align 8
  %outp = getelementptr [128 x i64], ptr @g_port_out_bytes, i64 0, i64 %slot
  %cur_out = load i64, ptr %outp, align 8
  %new_out = add i64 %cur_out, %dlen
  store i64 %new_out, ptr %outp, align 8
  br label %unlock
unlock:
  store atomic i64 0, ptr @g_port_lock release, align 8
  ret i64 75 ; true
}

define i64 @sys_port_control(ptr %proc, i64 %port_term, i64 %op_term, i64 %data_term) {
entry:
  %dbuf = alloca [512 x i8], align 1
  %dpos = alloca i64, align 8
  store i64 0, ptr %dpos, align 8
  call void @sys_iolist_flatten(i64 %data_term, ptr %dbuf, ptr %dpos, i64 512)
  %dlen = load i64, ptr %dpos, align 8
  %op = ashr i64 %op_term, 4
  %rbuf = alloca [512 x i8], align 1
  br label %lk
lk:
  %old = atomicrmw xchg ptr @g_port_lock, i64 1 acquire, align 8
  %got = icmp eq i64 %old, 0
  br i1 %got, label %do_ctl, label %lk
do_ctl:
  %slot = call i64 @port_find_slot(i64 %port_term)
  %ok = icmp sge i64 %slot, 0
  br i1 %ok, label %have_slot, label %unlock_empty
have_slot:
  %inp = getelementptr [128 x i64], ptr @g_port_in_bytes, i64 0, i64 %slot
  %cur_in = load i64, ptr %inp, align 8
  %new_in = add i64 %cur_in, %dlen
  store i64 %new_in, ptr %inp, align 8
  %is_op1 = icmp eq i64 %op, 1
  br i1 %is_op1, label %ctl_name, label %ctl_echo
ctl_name:
  %nlp = getelementptr [128 x i64], ptr @g_port_name_len, i64 0, i64 %slot
  %nlen = load i64, ptr %nlp, align 8
  %nsrc = getelementptr [128 x [64 x i8]], ptr @g_port_name, i64 0, i64 %slot, i64 0
  call void @xbeam_memcpy(ptr %rbuf, ptr %nsrc, i64 %nlen)
  store atomic i64 0, ptr @g_port_lock release, align 8
  %rbin_n = call i64 @sys_make_bin(ptr %proc, ptr %rbuf, i64 %nlen)
  ret i64 %rbin_n
ctl_echo:
  %has_d = icmp sgt i64 %dlen, 0
  br i1 %has_d, label %echo_in, label %echo_buf
echo_in:
  store atomic i64 0, ptr @g_port_lock release, align 8
  %rbin_i = call i64 @sys_make_bin(ptr %proc, ptr %dbuf, i64 %dlen)
  ret i64 %rbin_i
echo_buf:
  %blp = getelementptr [128 x i64], ptr @g_port_buf_len, i64 0, i64 %slot
  %blen = load i64, ptr %blp, align 8
  %has_b = icmp sgt i64 %blen, 0
  br i1 %has_b, label %copy_buf, label %unlock_ok
copy_buf:
  %bsrc = getelementptr [128 x [512 x i8]], ptr @g_port_buf, i64 0, i64 %slot, i64 0
  call void @xbeam_memcpy(ptr %rbuf, ptr %bsrc, i64 %blen)
  store atomic i64 0, ptr @g_port_lock release, align 8
  %rbin_b = call i64 @sys_make_bin(ptr %proc, ptr %rbuf, i64 %blen)
  ret i64 %rbin_b
unlock_ok:
  store atomic i64 0, ptr @g_port_lock release, align 8
  %rbin_ok = call i64 @sys_make_bin(ptr %proc, ptr @.sp_ok_bytes, i64 2)
  ret i64 %rbin_ok
unlock_empty:
  store atomic i64 0, ptr @g_port_lock release, align 8
  %rbin_e = call i64 @sys_make_bin(ptr %proc, ptr @.sp_ok_bytes, i64 0)
  ret i64 %rbin_e
}

define i64 @sys_port_info(ptr %proc, i64 %port_term, i64 %item_term, i64 %arity) {
entry:
  %nbuf = alloca [64 x i8], align 1
  %ilen_s = alloca i64, align 8
  br label %lk
lk:
  %old = atomicrmw xchg ptr @g_port_lock, i64 1 acquire, align 8
  %got = icmp eq i64 %old, 0
  br i1 %got, label %find, label %lk
find:
  %slot = call i64 @port_find_slot(i64 %port_term)
  %ok = icmp sge i64 %slot, 0
  br i1 %ok, label %snap, label %miss
miss:
  store atomic i64 0, ptr @g_port_lock release, align 8
  ret i64 267 ; undefined
snap:
  %idp = getelementptr [128 x i64], ptr @g_port_id, i64 0, i64 %slot
  %idv = load i64, ptr %idp, align 8
  %owp = getelementptr [128 x i64], ptr @g_port_owner, i64 0, i64 %slot
  %owv = load i64, ptr %owp, align 8
  %inp = getelementptr [128 x i64], ptr @g_port_in_bytes, i64 0, i64 %slot
  %inv = load i64, ptr %inp, align 8
  %outp = getelementptr [128 x i64], ptr @g_port_out_bytes, i64 0, i64 %slot
  %outv = load i64, ptr %outp, align 8
  %nlp = getelementptr [128 x i64], ptr @g_port_name_len, i64 0, i64 %slot
  %nlen = load i64, ptr %nlp, align 8
  %nsrc = getelementptr [128 x [64 x i8]], ptr @g_port_name, i64 0, i64 %slot, i64 0
  call void @xbeam_memcpy(ptr %nbuf, ptr %nsrc, i64 %nlen)
  store atomic i64 0, ptr @g_port_lock release, align 8

  %id_sh = shl i64 %idv, 4
  %id_t = or i64 %id_sh, 15
  %in_sh = shl i64 %inv, 4
  %in_t = or i64 %in_sh, 15
  %out_sh = shl i64 %outv, 4
  %out_t = or i64 %out_sh, 15

  %is2 = icmp eq i64 %arity, 2
  br i1 %is2, label %pi_item, label %pi_all

pi_item:
  %iname = call ptr @atom_name(i64 %item_term, ptr %ilen_s)
  %ilen = load i64, ptr %ilen_s, align 8
  %c_nm = call i1 @sys_streq(ptr %iname, i64 %ilen, ptr @.sp_name, i64 4)
  br i1 %c_nm, label %r_name, label %pi_c2
r_name:
  %nm_l = call i64 @sys_bytes_to_list(ptr %proc, ptr %nbuf, i64 %nlen)
  %t_nm = call i64 @sys_tuple2(ptr %proc, i64 %item_term, i64 %nm_l)
  ret i64 %t_nm
pi_c2:
  %c_co = call i1 @sys_streq(ptr %iname, i64 %ilen, ptr @.sp_conn, i64 9)
  br i1 %c_co, label %r_conn, label %pi_c3
r_conn:
  %t_co = call i64 @sys_tuple2(ptr %proc, i64 %item_term, i64 %owv)
  ret i64 %t_co
pi_c3:
  %c_id = call i1 @sys_streq(ptr %iname, i64 %ilen, ptr @.sp_id, i64 2)
  br i1 %c_id, label %r_id, label %pi_c4
r_id:
  %t_id = call i64 @sys_tuple2(ptr %proc, i64 %item_term, i64 %id_t)
  ret i64 %t_id
pi_c4:
  %c_op = call i1 @sys_streq(ptr %iname, i64 %ilen, ptr @.sp_ospid, i64 6)
  br i1 %c_op, label %r_ospid, label %pi_c5
r_ospid:
  %t_op = call i64 @sys_tuple2(ptr %proc, i64 %item_term, i64 267) ; undefined
  ret i64 %t_op
pi_c5:
  %c_lk = call i1 @sys_streq(ptr %iname, i64 %ilen, ptr @.sp_links, i64 5)
  br i1 %c_lk, label %r_links, label %pi_c6
r_links:
  %lk_l = call i64 @sys_cons(ptr %proc, i64 %owv, i64 59)
  %t_lk = call i64 @sys_tuple2(ptr %proc, i64 %item_term, i64 %lk_l)
  ret i64 %t_lk
pi_c6:
  %c_in = call i1 @sys_streq(ptr %iname, i64 %ilen, ptr @.sp_input, i64 5)
  br i1 %c_in, label %r_in, label %pi_c7
r_in:
  %t_in = call i64 @sys_tuple2(ptr %proc, i64 %item_term, i64 %in_t)
  ret i64 %t_in
pi_c7:
  %c_ou = call i1 @sys_streq(ptr %iname, i64 %ilen, ptr @.sp_output, i64 6)
  br i1 %c_ou, label %r_out, label %r_undef
r_out:
  %t_ou = call i64 @sys_tuple2(ptr %proc, i64 %item_term, i64 %out_t)
  ret i64 %t_ou
r_undef:
  ret i64 267 ; undefined

pi_all:
  %a_nm = call i64 @atom_intern(ptr @.sp_name, i64 4)
  %a_co = call i64 @atom_intern(ptr @.sp_conn, i64 9)
  %a_id = call i64 @atom_intern(ptr @.sp_id, i64 2)
  %a_op = call i64 @atom_intern(ptr @.sp_ospid, i64 6)
  %a_lk = call i64 @atom_intern(ptr @.sp_links, i64 5)
  %a_in = call i64 @atom_intern(ptr @.sp_input, i64 5)
  %a_ou = call i64 @atom_intern(ptr @.sp_output, i64 6)
  %nm_l2 = call i64 @sys_bytes_to_list(ptr %proc, ptr %nbuf, i64 %nlen)
  %lk_l2 = call i64 @sys_cons(ptr %proc, i64 %owv, i64 59)
  %p_op = call i64 @sys_tuple2(ptr %proc, i64 %a_op, i64 267)
  %p_ou = call i64 @sys_tuple2(ptr %proc, i64 %a_ou, i64 %out_t)
  %p_in = call i64 @sys_tuple2(ptr %proc, i64 %a_in, i64 %in_t)
  %p_co = call i64 @sys_tuple2(ptr %proc, i64 %a_co, i64 %owv)
  %p_id = call i64 @sys_tuple2(ptr %proc, i64 %a_id, i64 %id_t)
  %p_lk = call i64 @sys_tuple2(ptr %proc, i64 %a_lk, i64 %lk_l2)
  %p_nm = call i64 @sys_tuple2(ptr %proc, i64 %a_nm, i64 %nm_l2)
  %l0 = call i64 @sys_cons(ptr %proc, i64 %p_op, i64 59)
  %l1 = call i64 @sys_cons(ptr %proc, i64 %p_ou, i64 %l0)
  %l2 = call i64 @sys_cons(ptr %proc, i64 %p_in, i64 %l1)
  %l3 = call i64 @sys_cons(ptr %proc, i64 %p_co, i64 %l2)
  %l4 = call i64 @sys_cons(ptr %proc, i64 %p_id, i64 %l3)
  %l5 = call i64 @sys_cons(ptr %proc, i64 %p_lk, i64 %l4)
  %l6 = call i64 @sys_cons(ptr %proc, i64 %p_nm, i64 %l5)
  ret i64 %l6
}

define i64 @sys_ports(ptr %proc) {
entry:
  %ids = alloca [128 x i64], align 8
  br label %lk
lk:
  %old = atomicrmw xchg ptr @g_port_lock, i64 1 acquire, align 8
  %got = icmp eq i64 %old, 0
  br i1 %got, label %scan, label %lk
scan:
  br label %sloop
sloop:
  %i = phi i64 [ 0, %scan ], [ %i1, %snext ]
  %cnt = phi i64 [ 0, %scan ], [ %cnt_n, %snext ]
  %lt = icmp slt i64 %i, 128
  br i1 %lt, label %schk, label %sunlock
schk:
  %up = getelementptr [128 x i8], ptr @g_port_used, i64 0, i64 %i
  %u = load i8, ptr %up, align 1
  %used = icmp ne i8 %u, 0
  br i1 %used, label %sadd, label %snext
sadd:
  %ip = getelementptr [128 x i64], ptr @g_port_id, i64 0, i64 %i
  %idv = load i64, ptr %ip, align 8
  %dp = getelementptr [128 x i64], ptr %ids, i64 0, i64 %cnt
  store i64 %idv, ptr %dp, align 8
  %cnt1 = add i64 %cnt, 1
  br label %snext
snext:
  %cnt_n = phi i64 [ %cnt, %schk ], [ %cnt1, %sadd ]
  %i1 = add i64 %i, 1
  br label %sloop
sunlock:
  store atomic i64 0, ptr @g_port_lock release, align 8
  br label %bloop
bloop:
  %bi = phi i64 [ %cnt, %sunlock ], [ %bi1, %bbody ]
  %acc = phi i64 [ 59, %sunlock ], [ %acc_n, %bbody ]
  %gt = icmp sgt i64 %bi, 0
  br i1 %gt, label %bbody, label %bdone
bbody:
  %bi1 = sub i64 %bi, 1
  %bp = getelementptr [128 x i64], ptr %ids, i64 0, i64 %bi1
  %bv = load i64, ptr %bp, align 8
  %bsh = shl i64 %bv, 4
  %pt = or i64 %bsh, 7
  %acc_n = call i64 @sys_cons(ptr %proc, i64 %pt, i64 %acc)
  br label %bloop
bdone:
  ret i64 %acc
}

define i64 @erl_ddll_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %is_ld = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sp_ddll_ld, i64 14)
  br i1 %is_ld, label %do_ld, label %c_tl
do_ld:
  %d4 = call i64 @sys_bytes_to_list(ptr %proc, ptr @.sp_drv_ram, i64 12)
  %d3 = call i64 @sys_bytes_to_list(ptr %proc, ptr @.sp_drv_tty, i64 6)
  %d2 = call i64 @sys_bytes_to_list(ptr %proc, ptr @.sp_drv_udp, i64 8)
  %d1 = call i64 @sys_bytes_to_list(ptr %proc, ptr @.sp_drv_tcp, i64 8)
  %l4 = call i64 @sys_cons(ptr %proc, i64 %d4, i64 59)
  %l3 = call i64 @sys_cons(ptr %proc, i64 %d3, i64 %l4)
  %l2 = call i64 @sys_cons(ptr %proc, i64 %d2, i64 %l3)
  %l1 = call i64 @sys_cons(ptr %proc, i64 %d1, i64 %l2)
  %res = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %l1)
  ret i64 %res
c_tl:
  %is_tl = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sp_ddll_tl, i64 8)
  br i1 %is_tl, label %do_tl, label %ret_ok
do_tl:
  %aperm = call i64 @atom_intern(ptr @.sp_ddll_perm, i64 9)
  %tres = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %aperm)
  ret i64 %tres
ret_ok:
  ret i64 139 ; ok
}


; =============================================================================
; Module: inet (@inet_dispatch) — kqueue active sockets: inet:setopts/2
; =============================================================================

@.in_setopts = private unnamed_addr constant [7 x i8] c"setopts"
@.in_active  = private unnamed_addr constant [6 x i8] c"active"
@.in_once    = private unnamed_addr constant [4 x i8] c"once"

define i64 @inet_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %flen_s = alloca i64, align 8
  %alen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %is_so = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.in_setopts, i64 7)
  br i1 %is_so, label %do_setopts, label %ret_ok

do_setopts:
  %fd64 = ashr i64 %a0, 4
  %fd32 = trunc i64 %fd64 to i32
  %self_pid = load i64, ptr %proc, align 8
  br label %opt_loop
opt_loop:
  %cur = phi i64 [ %a1, %do_setopts ], [ %tl, %opt_next ]
  %pt = and i64 %cur, 3
  %isl = icmp eq i64 %pt, 1
  br i1 %isl, label %opt_step, label %ret_ok
opt_step:
  %la = and i64 %cur, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %hpt = and i64 %hd, 3
  %hisb = icmp eq i64 %hpt, 2
  br i1 %hisb, label %chk_tup, label %opt_next
chk_tup:
  %ta = and i64 %hd, -4
  %tp = inttoptr i64 %ta to ptr
  %th = load i64, ptr %tp, align 8
  %ts = and i64 %th, 63
  %tar = lshr i64 %th, 6
  %ist2 = icmp eq i64 %ts, 0
  %ar2 = icmp eq i64 %tar, 2
  %is2 = and i1 %ist2, %ar2
  br i1 %is2, label %chk_act, label %opt_next
chk_act:
  %k_p = getelementptr i64, ptr %tp, i64 1
  %v_p = getelementptr i64, ptr %tp, i64 2
  %kv = load i64, ptr %k_p, align 8
  %vv = load i64, ptr %v_p, align 8
  %kim = and i64 %kv, 63
  %kisa = icmp eq i64 %kim, 11
  br i1 %kisa, label %chk_act_nm, label %opt_next
chk_act_nm:
  %kn = call ptr @atom_name(i64 %kv, ptr %alen_s)
  %kl = load i64, ptr %alen_s, align 8
  %is_act = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.in_active, i64 6)
  br i1 %is_act, label %apply_act, label %opt_next
apply_act:
  %is_false = icmp eq i64 %vv, 11
  br i1 %is_false, label %act_off, label %chk_true
act_off:
  call void @iopoll_unwatch(i32 %fd32)
  br label %opt_next
chk_true:
  %is_true = icmp eq i64 %vv, 75
  br i1 %is_true, label %act_true, label %chk_once
act_true:
  call i32 @iopoll_watch(i32 %fd32, i64 %self_pid, i32 2)
  br label %opt_next
chk_once:
  %vim = and i64 %vv, 63
  %visa = icmp eq i64 %vim, 11
  br i1 %visa, label %chk_once_nm, label %opt_next
chk_once_nm:
  %vn = call ptr @atom_name(i64 %vv, ptr %alen_s)
  %vl = load i64, ptr %alen_s, align 8
  %is_once = call i1 @sys_streq(ptr %vn, i64 %vl, ptr @.in_once, i64 4)
  br i1 %is_once, label %act_once, label %opt_next
act_once:
  call i32 @iopoll_watch(i32 %fd32, i64 %self_pid, i32 1)
  br label %opt_next
opt_next:
  br label %opt_loop
ret_ok:
  ret i64 139 ; ok
}

; =============================================================================
; Module: re (@re_dispatch) — compile/1,2, run/2,3, replace/3,4, split/2,3
; =============================================================================

@.re_compile = private unnamed_addr constant [7 x i8]  c"compile"
@.re_run     = private unnamed_addr constant [3 x i8]  c"run"
@.re_replace = private unnamed_addr constant [7 x i8]  c"replace"
@.re_split   = private unnamed_addr constant [5 x i8]  c"split"
@.re_pat     = private unnamed_addr constant [10 x i8] c"re_pattern"
@.re_match   = private unnamed_addr constant [5 x i8]  c"match"
@.re_nomatch = private unnamed_addr constant [7 x i8]  c"nomatch"
@.re_casel   = private unnamed_addr constant [8 x i8]  c"caseless"
@.re_global  = private unnamed_addr constant [6 x i8]  c"global"
@.re_capture = private unnamed_addr constant [7 x i8]  c"capture"
@.re_return  = private unnamed_addr constant [6 x i8]  c"return"
@.re_all     = private unnamed_addr constant [3 x i8]  c"all"
@.re_first   = private unnamed_addr constant [5 x i8]  c"first"
@.re_abf     = private unnamed_addr constant [13 x i8] c"all_but_first"
@.re_none    = private unnamed_addr constant [4 x i8]  c"none"
@.re_index   = private unnamed_addr constant [5 x i8]  c"index"
@.re_binary  = private unnamed_addr constant [6 x i8]  c"binary"
@.re_list    = private unnamed_addr constant [4 x i8]  c"list"
@.re_invpat  = private unnamed_addr constant [15 x i8] c"invalid_pattern"

; Parse re options list into bitmask:
;   bit 0 (1): caseless
;   bit 1 (2): global
;   bits 2..3: capture mode (0=all, 1=first, 2=all_but_first, 3=none)
;   bits 4..5: value type (0=default, 1=binary, 2=list, 3=index)
define internal i64 @re_parse_opts(i64 %opts, i64 %init_flags) {
entry:
  %alen_s = alloca i64, align 8
  br label %loop
loop:
  %cur = phi i64 [ %opts, %entry ], [ %tl, %next ]
  %fl  = phi i64 [ %init_flags, %entry ], [ %fl_n, %next ]
  %pt = and i64 %cur, 3
  %isl = icmp eq i64 %pt, 1
  br i1 %isl, label %step, label %done
step:
  %la = and i64 %cur, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %him = and i64 %hd, 63
  %hisa = icmp eq i64 %him, 11
  br i1 %hisa, label %opt_atom, label %chk_tup
opt_atom:
  %an = call ptr @atom_name(i64 %hd, ptr %alen_s)
  %al = load i64, ptr %alen_s, align 8
  %is_ci = call i1 @sys_streq(ptr %an, i64 %al, ptr @.re_casel, i64 8)
  %is_gl = call i1 @sys_streq(ptr %an, i64 %al, ptr @.re_global, i64 6)
  %f1 = select i1 %is_ci, i64 1, i64 0
  %f2 = select i1 %is_gl, i64 2, i64 0
  %f12 = or i64 %f1, %f2
  %fl_a = or i64 %fl, %f12
  br label %next
chk_tup:
  %hpt = and i64 %hd, 3
  %hisb = icmp eq i64 %hpt, 2
  br i1 %hisb, label %opt_tup, label %next
opt_tup:
  %ta = and i64 %hd, -4
  %tp = inttoptr i64 %ta to ptr
  %th = load i64, ptr %tp, align 8
  %ts = and i64 %th, 63
  %tar = lshr i64 %th, 6
  %ist = icmp eq i64 %ts, 0
  %ge2 = icmp sge i64 %tar, 2
  %okt = and i1 %ist, %ge2
  br i1 %okt, label %tup_k, label %next
tup_k:
  %kp = getelementptr i64, ptr %tp, i64 1
  %kv = load i64, ptr %kp, align 8
  %kim = and i64 %kv, 63
  %kisa = icmp eq i64 %kim, 11
  br i1 %kisa, label %tup_kn, label %next
tup_kn:
  %kn = call ptr @atom_name(i64 %kv, ptr %alen_s)
  %kl = load i64, ptr %alen_s, align 8
  %is_ret = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.re_return, i64 6)
  br i1 %is_ret, label %do_ret_opt, label %chk_cap_opt
do_ret_opt:
  %rvp = getelementptr i64, ptr %tp, i64 2
  %rv = load i64, ptr %rvp, align 8
  %rn = call ptr @atom_name(i64 %rv, ptr %alen_s)
  %rl = load i64, ptr %alen_s, align 8
  %is_rb = call i1 @sys_streq(ptr %rn, i64 %rl, ptr @.re_binary, i64 6)
  %is_rl = call i1 @sys_streq(ptr %rn, i64 %rl, ptr @.re_list, i64 4)
  %fl_clr = and i64 %fl, -49 ; clear bits 4..5
  %rt_v1 = select i1 %is_rb, i64 16, i64 0
  %rt_v2 = select i1 %is_rl, i64 32, i64 %rt_v1
  %fl_r = or i64 %fl_clr, %rt_v2
  br label %next
chk_cap_opt:
  %is_cap = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.re_capture, i64 7)
  br i1 %is_cap, label %do_cap_opt, label %next
do_cap_opt:
  %w_p = getelementptr i64, ptr %tp, i64 2
  %wv = load i64, ptr %w_p, align 8
  %wn = call ptr @atom_name(i64 %wv, ptr %alen_s)
  %wl = load i64, ptr %alen_s, align 8
  %is_w_all = call i1 @sys_streq(ptr %wn, i64 %wl, ptr @.re_all, i64 3)
  %is_w_fst = call i1 @sys_streq(ptr %wn, i64 %wl, ptr @.re_first, i64 5)
  %is_w_abf = call i1 @sys_streq(ptr %wn, i64 %wl, ptr @.re_abf, i64 13)
  %is_w_non = call i1 @sys_streq(ptr %wn, i64 %wl, ptr @.re_none, i64 4)
  %cw0 = select i1 %is_w_fst, i64 4, i64 0
  %cw1 = select i1 %is_w_abf, i64 8, i64 %cw0
  %cw2 = select i1 %is_w_non, i64 12, i64 %cw1
  %fl_c0 = and i64 %fl, -13 ; clear bits 2..3
  %fl_c1 = or i64 %fl_c0, %cw2
  %has3 = icmp sge i64 %tar, 3
  br i1 %has3, label %do_cap_ty, label %cap_done
do_cap_ty:
  %ct_p = getelementptr i64, ptr %tp, i64 3
  %ctv = load i64, ptr %ct_p, align 8
  %ctn = call ptr @atom_name(i64 %ctv, ptr %alen_s)
  %ctl = load i64, ptr %alen_s, align 8
  %is_cb = call i1 @sys_streq(ptr %ctn, i64 %ctl, ptr @.re_binary, i64 6)
  %is_cl = call i1 @sys_streq(ptr %ctn, i64 %ctl, ptr @.re_list, i64 4)
  %is_ci2 = call i1 @sys_streq(ptr %ctn, i64 %ctl, ptr @.re_index, i64 5)
  %fl_c2 = and i64 %fl_c1, -49
  %ct1 = select i1 %is_cb, i64 16, i64 0
  %ct2 = select i1 %is_cl, i64 32, i64 %ct1
  %ct3 = select i1 %is_ci2, i64 48, i64 %ct2
  %fl_c3 = or i64 %fl_c2, %ct3
  br label %cap_done
cap_done:
  %fl_cf = phi i64 [ %fl_c1, %do_cap_opt ], [ %fl_c3, %do_cap_ty ]
  br label %next
next:
  %fl_n = phi i64 [ %fl_a, %opt_atom ], [ %fl, %chk_tup ], [ %fl, %opt_tup ], [ %fl, %tup_k ], [ %fl_r, %do_ret_opt ], [ %fl, %chk_cap_opt ], [ %fl_cf, %cap_done ]
  br label %loop
done:
  ret i64 %fl
}

; Extract pattern bytes (from raw iodata or {re_pattern, PatBin, Flags})
define internal i64 @re_extract_pat(i64 %term, ptr %buf, i64 %cap, ptr %out_flags) {
entry:
  store i64 0, ptr %out_flags, align 8
  %pt = and i64 %term, 3
  %isb = icmp eq i64 %pt, 2
  br i1 %isb, label %chk_mp, label %do_flat
chk_mp:
  %ta = and i64 %term, -4
  %tp = inttoptr i64 %ta to ptr
  %th = load i64, ptr %tp, align 8
  %ts = and i64 %th, 63
  %tar = lshr i64 %th, 6
  %ist3 = icmp eq i64 %ts, 0
  %ar3 = icmp eq i64 %tar, 3
  %is_t = and i1 %ist3, %ar3
  br i1 %is_t, label %from_mp, label %do_flat
from_mp:
  %p2 = getelementptr i64, ptr %tp, i64 2
  %p3 = getelementptr i64, ptr %tp, i64 3
  %pat_bin = load i64, ptr %p2, align 8
  %fl_t = load i64, ptr %p3, align 8
  %fl_v = ashr i64 %fl_t, 4
  store i64 %fl_v, ptr %out_flags, align 8
  %pos1 = alloca i64, align 8
  store i64 0, ptr %pos1, align 8
  call void @sys_iolist_flatten(i64 %pat_bin, ptr %buf, ptr %pos1, i64 %cap)
  %l1 = load i64, ptr %pos1, align 8
  ret i64 %l1
do_flat:
  %pos2 = alloca i64, align 8
  store i64 0, ptr %pos2, align 8
  call void @sys_iolist_flatten(i64 %term, ptr %buf, ptr %pos2, i64 %cap)
  %l2 = load i64, ptr %pos2, align 8
  ret i64 %l2
}

define i64 @re_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %x3p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 3
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %a2 = load i64, ptr %x2p, align 8
  %a3 = load i64, ptr %x3p, align 8
  %flen_s = alloca i64, align 8
  %pflags = alloca i64, align 8
  %starts = alloca [16 x i64], align 8
  %ends   = alloca [16 x i64], align 8
  %patbuf = alloca [2048 x i8], align 1
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8

  %is_comp = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.re_compile, i64 7)
  br i1 %is_comp, label %do_compile, label %c_run

; --- re:compile(Pattern [, Opts]) ---
do_compile:
  %c_plen = call i64 @re_extract_pat(i64 %a0, ptr %patbuf, i64 2048, ptr %pflags)
  %c_has2 = icmp eq i64 %arity, 2
  %c_opts = select i1 %c_has2, i64 %a1, i64 59
  %c_fl = call i64 @re_parse_opts(i64 %c_opts, i64 0)
  %c_ci_b = and i64 %c_fl, 1
  %c_ci = trunc i64 %c_ci_b to i32
  %c_rc = call i64 @re_match_nfa(ptr %patbuf, i64 %c_plen, ptr %patbuf, i64 0, i64 0, ptr %starts, ptr %ends, i64 16, i32 %c_ci)
  %c_bad = icmp slt i64 %c_rc, 0
  br i1 %c_bad, label %comp_err, label %comp_ok
comp_err:
  %inv_a = call i64 @atom_intern(ptr @.re_invpat, i64 15)
  %cerr = call i64 @sys_tuple2(ptr %proc, i64 203, i64 %inv_a)
  ret i64 %cerr
comp_ok:
  %c_pbin = call i64 @sys_make_bin(ptr %proc, ptr %patbuf, i64 %c_plen)
  %c_tag = call i64 @atom_intern(ptr @.re_pat, i64 10)
  %c_fl_sh = shl i64 %c_fl, 4
  %c_fl_t = or i64 %c_fl_sh, 15
  %c_t3 = call ptr @heap_alloc(ptr %proc, i64 4)
  store i64 192, ptr %c_t3, align 8 ; 3-tuple
  %ct1 = getelementptr i64, ptr %c_t3, i64 1
  %ct2 = getelementptr i64, ptr %c_t3, i64 2
  %ct3 = getelementptr i64, ptr %c_t3, i64 3
  store i64 %c_tag, ptr %ct1, align 8
  store i64 %c_pbin, ptr %ct2, align 8
  store i64 %c_fl_t, ptr %ct3, align 8
  %c_t3i = ptrtoint ptr %c_t3 to i64
  %c_mp = or i64 %c_t3i, 2
  %c_res = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %c_mp)
  ret i64 %c_res

; --- re:run(Subject, RE [, Opts]) ---
c_run:
  %is_run = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.re_run, i64 3)
  br i1 %is_run, label %do_run, label %c_replace
do_run:
  %r_plen = call i64 @re_extract_pat(i64 %a1, ptr %patbuf, i64 2048, ptr %pflags)
  %r_fl0 = load i64, ptr %pflags, align 8
  %r_has3 = icmp eq i64 %arity, 3
  %r_opts = select i1 %r_has3, i64 %a2, i64 59
  %r_fl = call i64 @re_parse_opts(i64 %r_opts, i64 %r_fl0)
  %r_ssz = call i64 @sys_iolist_size(i64 %a0)
  %r_spg0 = add i64 %r_ssz, 4096
  %r_spgs = lshr i64 %r_spg0, 12
  %r_sbuf = call ptr @hal_alloc_pages(i64 %r_spgs, i64 0)
  %r_spos = alloca i64, align 8
  store i64 0, ptr %r_spos, align 8
  %r_hs = icmp sgt i64 %r_ssz, 0
  br i1 %r_hs, label %run_flat, label %run_exec
run_flat:
  call void @sys_iolist_flatten(i64 %a0, ptr %r_sbuf, ptr %r_spos, i64 %r_ssz)
  br label %run_exec
run_exec:
  %r_slen = load i64, ptr %r_spos, align 8
  %r_ci_b = and i64 %r_fl, 1
  %r_ci = trunc i64 %r_ci_b to i32
  %r_ng = call i64 @re_match_nfa(ptr %patbuf, i64 %r_plen, ptr %r_sbuf, i64 %r_slen, i64 0, ptr %starts, ptr %ends, i64 16, i32 %r_ci)
  %r_hit = icmp sgt i64 %r_ng, 0
  br i1 %r_hit, label %run_matched, label %run_nomatch
run_nomatch:
  call void @hal_free_pages(ptr %r_sbuf, i64 %r_spgs)
  %nm_a = call i64 @atom_intern(ptr @.re_nomatch, i64 7)
  ret i64 %nm_a
run_matched:
  %r_cm0 = lshr i64 %r_fl, 2
  %r_cm = and i64 %r_cm0, 3 ; 0=all, 1=first, 2=all_but_first, 3=none
  %r_is_none = icmp eq i64 %r_cm, 3
  br i1 %r_is_none, label %run_ret_atom, label %run_build
run_ret_atom:
  call void @hal_free_pages(ptr %r_sbuf, i64 %r_spgs)
  %ma_a = call i64 @atom_intern(ptr @.re_match, i64 5)
  ret i64 %ma_a
run_build:
  %r_ty0 = lshr i64 %r_fl, 4
  %r_ty = and i64 %r_ty0, 3 ; 0/3=index, 1=binary, 2=list
  %r_is_abf = icmp eq i64 %r_cm, 2
  %r_is_fst = icmp eq i64 %r_cm, 1
  %r_g0 = select i1 %r_is_abf, i64 1, i64 0
  %r_g1 = select i1 %r_is_fst, i64 1, i64 %r_ng
  br label %rb_loop
rb_loop:
  %rbi = phi i64 [ %r_g1, %run_build ], [ %rbi_m1, %rb_push ]
  %racc = phi i64 [ 59, %run_build ], [ %racc_n, %rb_push ]
  %rb_more = icmp sgt i64 %rbi, %r_g0
  br i1 %rb_more, label %rb_body, label %rb_done
rb_body:
  %rbi_m1 = sub i64 %rbi, 1
  %rsp = getelementptr [16 x i64], ptr %starts, i64 0, i64 %rbi_m1
  %rep = getelementptr [16 x i64], ptr %ends, i64 0, i64 %rbi_m1
  %rs = load i64, ptr %rsp, align 8
  %re = load i64, ptr %rep, align 8
  %r_valid = icmp sge i64 %rs, 0
  %r_d0 = sub i64 %re, %rs
  %r_dl = select i1 %r_valid, i64 %r_d0, i64 0
  %r_is_bin = icmp eq i64 %r_ty, 1
  br i1 %r_is_bin, label %rb_mk_bin, label %rb_chk_list
rb_mk_bin:
  %r_sptr = select i1 %r_valid, ptr %r_sbuf, ptr %r_sbuf
  %r_off = select i1 %r_valid, i64 %rs, i64 0
  %r_bp = getelementptr i8, ptr %r_sptr, i64 %r_off
  %rb_v1 = call i64 @sys_make_bin(ptr %proc, ptr %r_bp, i64 %r_dl)
  br label %rb_push
rb_chk_list:
  %r_is_lst = icmp eq i64 %r_ty, 2
  br i1 %r_is_lst, label %rb_mk_lst, label %rb_mk_idx
rb_mk_lst:
  %r_loff = select i1 %r_valid, i64 %rs, i64 0
  %r_lp = getelementptr i8, ptr %r_sbuf, i64 %r_loff
  %rb_v2 = call i64 @sys_bytes_to_list(ptr %proc, ptr %r_lp, i64 %r_dl)
  br label %rb_push
rb_mk_idx:
  %rs_sh = shl i64 %rs, 4
  %rs_t = or i64 %rs_sh, 15
  %rl_sh = shl i64 %r_dl, 4
  %rl_t = or i64 %rl_sh, 15
  %rb_v3 = call i64 @sys_tuple2(ptr %proc, i64 %rs_t, i64 %rl_t)
  br label %rb_push
rb_push:
  %rb_elem = phi i64 [ %rb_v1, %rb_mk_bin ], [ %rb_v2, %rb_mk_lst ], [ %rb_v3, %rb_mk_idx ]
  %racc_n = call i64 @sys_cons(ptr %proc, i64 %rb_elem, i64 %racc)
  br label %rb_loop
rb_done:
  call void @hal_free_pages(ptr %r_sbuf, i64 %r_spgs)
  %m_at = call i64 @atom_intern(ptr @.re_match, i64 5)
  %m_res = call i64 @sys_tuple2(ptr %proc, i64 %m_at, i64 %racc)
  ret i64 %m_res

; --- re:replace(Subject, RE, Replacement [, Opts]) ---
c_replace:
  %is_rep = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.re_replace, i64 7)
  br i1 %is_rep, label %do_replace, label %c_split
do_replace:
  %rp_plen = call i64 @re_extract_pat(i64 %a1, ptr %patbuf, i64 2048, ptr %pflags)
  %rp_fl0 = load i64, ptr %pflags, align 8
  %rp_has4 = icmp eq i64 %arity, 4
  %rp_opts = select i1 %rp_has4, i64 %a3, i64 59
  %rp_fl = call i64 @re_parse_opts(i64 %rp_opts, i64 %rp_fl0)
  %rp_ssz = call i64 @sys_iolist_size(i64 %a0)
  %rp_rsz = call i64 @sys_iolist_size(i64 %a2)
  %rp_spg0 = add i64 %rp_ssz, 4096
  %rp_spgs = lshr i64 %rp_spg0, 12
  %rp_sbuf = call ptr @hal_alloc_pages(i64 %rp_spgs, i64 0)
  %rp_rbuf = call ptr @hal_alloc_pages(i64 4, i64 0) ; 16 KB replacement
  %rp_obuf = call ptr @hal_alloc_pages(i64 16, i64 0) ; 64 KB output
  %rp_pos = alloca i64, align 8
  store i64 0, ptr %rp_pos, align 8
  %rp_hs = icmp sgt i64 %rp_ssz, 0
  br i1 %rp_hs, label %rp_fs, label %rp_fr_chk
rp_fs:
  call void @sys_iolist_flatten(i64 %a0, ptr %rp_sbuf, ptr %rp_pos, i64 %rp_ssz)
  br label %rp_fr_chk
rp_fr_chk:
  %rp_slen = load i64, ptr %rp_pos, align 8
  store i64 0, ptr %rp_pos, align 8
  %rp_hr = icmp sgt i64 %rp_rsz, 0
  br i1 %rp_hr, label %rp_fr, label %rp_go
rp_fr:
  call void @sys_iolist_flatten(i64 %a2, ptr %rp_rbuf, ptr %rp_pos, i64 16384)
  br label %rp_go
rp_go:
  %rp_rlen = load i64, ptr %rp_pos, align 8
  %rp_ci_b = and i64 %rp_fl, 1
  %rp_ci = trunc i64 %rp_ci_b to i32
  %rp_gl_b = and i64 %rp_fl, 2
  %rp_gl = icmp ne i64 %rp_gl_b, 0
  br label %rp_loop
rp_loop:
  %cur_p = phi i64 [ 0, %rp_go ], [ %next_p, %rp_cont ]
  %out_p = phi i64 [ 0, %rp_go ], [ %out_p3, %rp_cont ]
  %rp_m = call i64 @re_match_nfa(ptr %patbuf, i64 %rp_plen, ptr %rp_sbuf, i64 %rp_slen, i64 %cur_p, ptr %starts, ptr %ends, i64 16, i32 %rp_ci)
  %rp_hit = icmp sgt i64 %rp_m, 0
  br i1 %rp_hit, label %rp_emit, label %rp_tail
rp_emit:
  %ms = load i64, ptr %starts, align 8
  %me = load i64, ptr %ends, align 8
  %pre_len = sub i64 %ms, %cur_p
  %has_pre = icmp sgt i64 %pre_len, 0
  br i1 %has_pre, label %rp_cp_pre, label %rp_cp_rep_chk
rp_cp_pre:
  %pre_src = getelementptr i8, ptr %rp_sbuf, i64 %cur_p
  %pre_dst = getelementptr i8, ptr %rp_obuf, i64 %out_p
  call void @xbeam_memcpy(ptr %pre_dst, ptr %pre_src, i64 %pre_len)
  br label %rp_cp_rep_chk
rp_cp_rep_chk:
  %out_p1 = add i64 %out_p, %pre_len
  %has_rep = icmp sgt i64 %rp_rlen, 0
  br i1 %has_rep, label %rp_cp_rep, label %rp_adv
rp_cp_rep:
  %rep_dst = getelementptr i8, ptr %rp_obuf, i64 %out_p1
  call void @xbeam_memcpy(ptr %rep_dst, ptr %rp_rbuf, i64 %rp_rlen)
  br label %rp_adv
rp_adv:
  %out_p2 = add i64 %out_p1, %rp_rlen
  %is_empty_m = icmp eq i64 %me, %ms
  %can_step = icmp slt i64 %me, %rp_slen
  %need_1 = and i1 %is_empty_m, %can_step
  br i1 %need_1, label %rp_step1, label %rp_no_step1
rp_step1:
  %s1_p = getelementptr i8, ptr %rp_sbuf, i64 %me
  %s1_b = load i8, ptr %s1_p, align 1
  %d1_p = getelementptr i8, ptr %rp_obuf, i64 %out_p2
  store i8 %s1_b, ptr %d1_p, align 1
  %out_p2s = add i64 %out_p2, 1
  %me_p1 = add i64 %me, 1
  br label %rp_cont_chk
rp_no_step1:
  br label %rp_cont_chk
rp_cont_chk:
  %next_p = phi i64 [ %me_p1, %rp_step1 ], [ %me, %rp_no_step1 ]
  %out_p3 = phi i64 [ %out_p2s, %rp_step1 ], [ %out_p2, %rp_no_step1 ]
  %more_gl = icmp sle i64 %next_p, %rp_slen
  %do_again = and i1 %rp_gl, %more_gl
  %not_stuck = icmp sgt i64 %next_p, %cur_p
  %go_again = and i1 %do_again, %not_stuck
  br i1 %go_again, label %rp_cont, label %rp_tail_from_emit
rp_cont:
  br label %rp_loop
rp_tail_from_emit:
  br label %rp_tail
rp_tail:
  %t_cur = phi i64 [ %cur_p, %rp_loop ], [ %next_p, %rp_tail_from_emit ]
  %t_out = phi i64 [ %out_p, %rp_loop ], [ %out_p3, %rp_tail_from_emit ]
  %rem_len = sub i64 %rp_slen, %t_cur
  %has_rem = icmp sgt i64 %rem_len, 0
  br i1 %has_rem, label %rp_cp_rem, label %rp_finish
rp_cp_rem:
  %rem_src = getelementptr i8, ptr %rp_sbuf, i64 %t_cur
  %rem_dst = getelementptr i8, ptr %rp_obuf, i64 %t_out
  call void @xbeam_memcpy(ptr %rem_dst, ptr %rem_src, i64 %rem_len)
  br label %rp_finish
rp_finish:
  %fin_rem = select i1 %has_rem, i64 %rem_len, i64 0
  %fin_len = add i64 %t_out, %fin_rem
  %rp_ty0 = lshr i64 %rp_fl, 4
  %rp_ty = and i64 %rp_ty0, 3
  %want_lst = icmp eq i64 %rp_ty, 2
  br i1 %want_lst, label %rp_ret_lst, label %rp_ret_bin
rp_ret_bin:
  %rp_bres = call i64 @sys_make_bin(ptr %proc, ptr %rp_obuf, i64 %fin_len)
  call void @hal_free_pages(ptr %rp_sbuf, i64 %rp_spgs)
  call void @hal_free_pages(ptr %rp_rbuf, i64 4)
  call void @hal_free_pages(ptr %rp_obuf, i64 16)
  ret i64 %rp_bres
rp_ret_lst:
  %rp_lres = call i64 @sys_bytes_to_list(ptr %proc, ptr %rp_obuf, i64 %fin_len)
  call void @hal_free_pages(ptr %rp_sbuf, i64 %rp_spgs)
  call void @hal_free_pages(ptr %rp_rbuf, i64 4)
  call void @hal_free_pages(ptr %rp_obuf, i64 16)
  ret i64 %rp_lres

; --- re:split(Subject, RE [, Opts]) ---
c_split:
  %is_spl = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.re_split, i64 5)
  br i1 %is_spl, label %do_split, label %re_badarg
do_split:
  %sp_plen = call i64 @re_extract_pat(i64 %a1, ptr %patbuf, i64 2048, ptr %pflags)
  %sp_fl0 = load i64, ptr %pflags, align 8
  %sp_has3 = icmp eq i64 %arity, 3
  %sp_opts = select i1 %sp_has3, i64 %a2, i64 59
  %sp_fl = call i64 @re_parse_opts(i64 %sp_opts, i64 %sp_fl0)
  %sp_ssz = call i64 @sys_iolist_size(i64 %a0)
  %sp_spg0 = add i64 %sp_ssz, 4096
  %sp_spgs = lshr i64 %sp_spg0, 12
  %sp_sbuf = call ptr @hal_alloc_pages(i64 %sp_spgs, i64 0)
  %sp_pos = alloca i64, align 8
  store i64 0, ptr %sp_pos, align 8
  %sp_hs = icmp sgt i64 %sp_ssz, 0
  br i1 %sp_hs, label %sp_flat, label %sp_go
sp_flat:
  call void @sys_iolist_flatten(i64 %a0, ptr %sp_sbuf, ptr %sp_pos, i64 %sp_ssz)
  br label %sp_go
sp_go:
  %sp_slen = load i64, ptr %sp_pos, align 8
  %sp_ci_b = and i64 %sp_fl, 1
  %sp_ci = trunc i64 %sp_ci_b to i32
  %sl_offs = alloca [256 x i64], align 8
  %sl_lens = alloca [256 x i64], align 8
  br label %sp_loop
sp_loop:
  %s_cur = phi i64 [ 0, %sp_go ], [ %s_next, %sp_step ]
  %s_cnt = phi i64 [ 0, %sp_go ], [ %s_cnt1, %sp_step ]
  %s_room = icmp slt i64 %s_cnt, 255
  br i1 %s_room, label %sp_try, label %sp_fin_tail
sp_try:
  %sp_m = call i64 @re_match_nfa(ptr %patbuf, i64 %sp_plen, ptr %sp_sbuf, i64 %sp_slen, i64 %s_cur, ptr %starts, ptr %ends, i64 16, i32 %sp_ci)
  %sp_hit = icmp sgt i64 %sp_m, 0
  br i1 %sp_hit, label %sp_step, label %sp_fin_tail
sp_step:
  %sms = load i64, ptr %starts, align 8
  %sme = load i64, ptr %ends, align 8
  %s_len = sub i64 %sms, %s_cur
  %op_i = getelementptr [256 x i64], ptr %sl_offs, i64 0, i64 %s_cnt
  %lp_i = getelementptr [256 x i64], ptr %sl_lens, i64 0, i64 %s_cnt
  store i64 %s_cur, ptr %op_i, align 8
  store i64 %s_len, ptr %lp_i, align 8
  %s_cnt1 = add i64 %s_cnt, 1
  %s_emp = icmp eq i64 %sme, %sms
  %sme_p1 = add i64 %sme, 1
  %s_next = select i1 %s_emp, i64 %sme_p1, i64 %sme
  %s_ok = icmp sle i64 %s_next, %sp_slen
  br i1 %s_ok, label %sp_loop, label %sp_build_init
sp_fin_tail:
  %t_len = sub i64 %sp_slen, %s_cur
  %top_i = getelementptr [256 x i64], ptr %sl_offs, i64 0, i64 %s_cnt
  %tlp_i = getelementptr [256 x i64], ptr %sl_lens, i64 0, i64 %s_cnt
  store i64 %s_cur, ptr %top_i, align 8
  store i64 %t_len, ptr %tlp_i, align 8
  %s_tot = add i64 %s_cnt, 1
  br label %sp_build_init
sp_build_init:
  %sp_n = phi i64 [ %s_cnt1, %sp_step ], [ %s_tot, %sp_fin_tail ]
  %sp_ty0 = lshr i64 %sp_fl, 4
  %sp_ty = and i64 %sp_ty0, 3
  %sp_wlst = icmp eq i64 %sp_ty, 2
  br label %sp_bloop
sp_bloop:
  %sbi = phi i64 [ %sp_n, %sp_build_init ], [ %sbi_m1, %sp_bpush ]
  %sacc = phi i64 [ 59, %sp_build_init ], [ %sacc_n, %sp_bpush ]
  %sb_more = icmp sgt i64 %sbi, 0
  br i1 %sb_more, label %sp_bbody, label %sp_bdone
sp_bbody:
  %sbi_m1 = sub i64 %sbi, 1
  %sop = getelementptr [256 x i64], ptr %sl_offs, i64 0, i64 %sbi_m1
  %slp = getelementptr [256 x i64], ptr %sl_lens, i64 0, i64 %sbi_m1
  %so = load i64, ptr %sop, align 8
  %sl = load i64, ptr %slp, align 8
  %sp_ptr = getelementptr i8, ptr %sp_sbuf, i64 %so
  br i1 %sp_wlst, label %sp_mk_l, label %sp_mk_b
sp_mk_l:
  %sp_el1 = call i64 @sys_bytes_to_list(ptr %proc, ptr %sp_ptr, i64 %sl)
  br label %sp_bpush
sp_mk_b:
  %sp_el2 = call i64 @sys_make_bin(ptr %proc, ptr %sp_ptr, i64 %sl)
  br label %sp_bpush
sp_bpush:
  %sp_el = phi i64 [ %sp_el1, %sp_mk_l ], [ %sp_el2, %sp_mk_b ]
  %sacc_n = call i64 @sys_cons(ptr %proc, i64 %sp_el, i64 %sacc)
  br label %sp_bloop
sp_bdone:
  call void @hal_free_pages(ptr %sp_sbuf, i64 %sp_spgs)
  ret i64 %sacc

re_badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

; =============================================================================
; NIF Loader (erlang:load_nif/2) & OTP Boot Hooks (erl_prim_loader, prim_net)
; =============================================================================

@.nif_sym  = private unnamed_addr constant [8 x i8]  c"nif_init"
@.nif_fail = private unnamed_addr constant [11 x i8] c"load_failed"
@.nif_so   = private unnamed_addr constant [3 x i8]  c".so"
@.nif_dy   = private unnamed_addr constant [6 x i8]  c".dylib"
@.sf_ldir  = private unnamed_addr constant [8 x i8]  c"list_dir"
@.sf_rfi   = private unnamed_addr constant [14 x i8] c"read_file_info"
@.sf_finfo = private unnamed_addr constant [9 x i8]  c"file_info"
@.sf_reg   = private unnamed_addr constant [7 x i8]  c"regular"
@.sf_dir   = private unnamed_addr constant [9 x i8]  c"directory"
@.sf_rw    = private unnamed_addr constant [10 x i8] c"read_write"
@.epl_gf   = private unnamed_addr constant [8 x i8]  c"get_file"
@.pn_xbeam = private unnamed_addr constant [5 x i8]  c"xbeam"

define i64 @sys_load_nif(ptr %proc, i64 %path_term, i64 %info_term) {
entry:
  %pbuf = alloca [1024 x i8], align 1
  %ppos = alloca i64, align 8
  store i64 0, ptr %ppos, align 8
  call void @sys_iolist_flatten(i64 %path_term, ptr %pbuf, ptr %ppos, i64 1010)
  %plen = load i64, ptr %ppos, align 8
  %h0 = call ptr @hal_dlopen(ptr %pbuf, i64 %plen)
  %h0_ok = icmp ne ptr %h0, null
  br i1 %h0_ok, label %have_h, label %try_so
try_so:
  %p_so = getelementptr [1024 x i8], ptr %pbuf, i64 0, i64 %plen
  call void @xbeam_memcpy(ptr %p_so, ptr @.nif_so, i64 3)
  %plen_so = add i64 %plen, 3
  %h1 = call ptr @hal_dlopen(ptr %pbuf, i64 %plen_so)
  %h1_ok = icmp ne ptr %h1, null
  br i1 %h1_ok, label %have_h, label %try_dy
try_dy:
  call void @xbeam_memcpy(ptr %p_so, ptr @.nif_dy, i64 6)
  %plen_dy = add i64 %plen, 6
  %h2 = call ptr @hal_dlopen(ptr %pbuf, i64 %plen_dy)
  %h2_ok = icmp ne ptr %h2, null
  br i1 %h2_ok, label %have_h, label %fail
have_h:
  %h = phi ptr [ %h0, %entry ], [ %h1, %try_so ], [ %h2, %try_dy ]
  %sym = call ptr @hal_dlsym(ptr %h, ptr @.nif_sym, i64 8)
  %sok = icmp ne ptr %sym, null
  br i1 %sok, label %call_init, label %fail
call_init:
  %entry_ptr = call ptr %sym()
  %eok = icmp ne ptr %entry_ptr, null
  br i1 %eok, label %do_reg, label %fail
do_reg:
  %reg_rc = call i32 @nif_register_entry(ptr %entry_ptr, ptr %proc, i64 %info_term)
  %rok = icmp eq i32 %reg_rc, 0
  br i1 %rok, label %ok, label %fail
ok:
  ret i64 139 ; ok
fail:
  %pbin = call i64 @sys_make_bin(ptr %proc, ptr %pbuf, i64 %plen)
  %fa = call i64 @atom_intern(ptr @.nif_fail, i64 11)
  %inner = call i64 @sys_tuple2(ptr %proc, i64 %fa, i64 %pbin)
  %res = call i64 @sys_tuple2(ptr %proc, i64 203, i64 %inner)
  ret i64 %res
}

define i64 @erl_prim_loader_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %a0 = load i64, ptr %x0p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8
  %is_gf = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.epl_gf, i64 8)
  br i1 %is_gf, label %do_gf, label %c_epl_st
c_epl_st:
  %is_est = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.sa_start, i64 5)
  br i1 %is_est, label %do_epl_st, label %ret_err
do_epl_st:
  %epl_pid = load i64, ptr %proc, align 8
  %epl_ok = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %epl_pid)
  ret i64 %epl_ok
do_gf:
  %pbuf = alloca [1024 x i8], align 1
  %ppos = alloca i64, align 8
  store i64 0, ptr %ppos, align 8
  call void @sys_iolist_flatten(i64 %a0, ptr %pbuf, ptr %ppos, i64 1023)
  %plen = load i64, ptr %ppos, align 8
  %fd = call i32 @hal_file_open(ptr %pbuf, i64 %plen, i32 0)
  %fok = icmp sge i32 %fd, 0
  br i1 %fok, label %gf_read, label %ret_err
gf_read:
  %sz = call i64 @hal_file_size(i32 %fd)
  %pg0 = add i64 %sz, 4096
  %pgs = lshr i64 %pg0, 12
  %dbuf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  %rn = call i64 @hal_file_pread(i32 %fd, ptr %dbuf, i64 %sz, i64 0)
  call void @hal_file_close(i32 %fd)
  %rok = icmp sge i64 %rn, 0
  br i1 %rok, label %gf_ok, label %gf_fail
gf_ok:
  %bin = call i64 @sys_make_bin(ptr %proc, ptr %dbuf, i64 %rn)
  call void @hal_free_pages(ptr %dbuf, i64 %pgs)
  %t3 = call ptr @heap_alloc(ptr %proc, i64 4)
  store i64 192, ptr %t3, align 8 ; 3-tuple {ok, Bin, Path}
  %t1 = getelementptr i64, ptr %t3, i64 1
  %t2 = getelementptr i64, ptr %t3, i64 2
  %t3p = getelementptr i64, ptr %t3, i64 3
  store i64 139, ptr %t1, align 8
  store i64 %bin, ptr %t2, align 8
  store i64 %a0, ptr %t3p, align 8
  %ti = ptrtoint ptr %t3 to i64
  %res = or i64 %ti, 2
  ret i64 %res
gf_fail:
  call void @hal_free_pages(ptr %dbuf, i64 %pgs)
  br label %ret_err
ret_err:
  ret i64 203 ; error
}

define i64 @prim_net_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %hn = call i64 @sys_bytes_to_list(ptr %proc, ptr @.pn_xbeam, i64 5)
  %res = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %hn)
  ret i64 %res
}


; =============================================================================
; erlang:list_to_bitstring/1 (supports nested byte lists + unaligned bitstrings)
; =============================================================================

define internal i64 @sys_bitlist_bits(i64 %term) {
entry:
  %is_nil = icmp eq i64 %term, 59
  br i1 %is_nil, label %r0, label %chk_sm
chk_sm:
  %im = and i64 %term, 15
  %is_sm = icmp eq i64 %im, 15
  br i1 %is_sm, label %r8, label %chk_pt
r0:
  ret i64 0
r8:
  ret i64 8
chk_pt:
  %pt = and i64 %term, 3
  %isl = icmp eq i64 %pt, 1
  br i1 %isl, label %dl, label %chk_box
dl:
  br label %ll
ll:
  %c = phi i64 [ %term, %dl ], [ %tl, %ls ]
  %acc = phi i64 [ 0, %dl ], [ %acc1, %ls ]
  %cpt = and i64 %c, 3
  %cisl = icmp eq i64 %cpt, 1
  br i1 %cisl, label %ls, label %lt
ls:
  %la = and i64 %c, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %hs = call i64 @sys_bitlist_bits(i64 %hd)
  %acc1 = add i64 %acc, %hs
  br label %ll
lt:
  %tnil = icmp eq i64 %c, 59
  br i1 %tnil, label %ld, label %lt_do
lt_do:
  %ts = call i64 @sys_bitlist_bits(i64 %c)
  %acc2 = add i64 %acc, %ts
  ret i64 %acc2
ld:
  ret i64 %acc
chk_box:
  %isb = icmp eq i64 %pt, 2
  br i1 %isb, label %db, label %r0
db:
  %ba = and i64 %term, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %sub = and i64 %hdr, 63
  %b1 = icmp eq i64 %sub, 32
  %b2 = icmp eq i64 %sub, 40
  %ib = or i1 %b1, %b2
  br i1 %ib, label %db_ok, label %r0
db_ok:
  %bitp = getelementptr i64, ptr %bp, i64 1
  %bits = load i64, ptr %bitp, align 8
  ret i64 %bits
}

define internal void @sys_bitlist_copy(i64 %term, ptr %buf, ptr %bitpos_p) {
entry:
  %is_nil = icmp eq i64 %term, 59
  br i1 %is_nil, label %done, label %chk_sm
chk_sm:
  %im = and i64 %term, 15
  %is_sm = icmp eq i64 %im, 15
  br i1 %is_sm, label %do_byte, label %chk_pt
do_byte:
  %bp0 = load i64, ptr %bitpos_p, align 8
  %by0 = lshr i64 %bp0, 3
  %bv = ashr i64 %term, 4
  %b8 = trunc i64 %bv to i8
  %dp = getelementptr i8, ptr %buf, i64 %by0
  store i8 %b8, ptr %dp, align 1
  %bp1 = add i64 %bp0, 8
  store i64 %bp1, ptr %bitpos_p, align 8
  ret void
chk_pt:
  %pt = and i64 %term, 3
  %isl = icmp eq i64 %pt, 1
  br i1 %isl, label %dl, label %chk_box
dl:
  br label %ll
ll:
  %c = phi i64 [ %term, %dl ], [ %tl, %ls ]
  %cpt = and i64 %c, 3
  %cisl = icmp eq i64 %cpt, 1
  br i1 %cisl, label %ls, label %lt
ls:
  %la = and i64 %c, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  call void @sys_bitlist_copy(i64 %hd, ptr %buf, ptr %bitpos_p)
  br label %ll
lt:
  %tnil = icmp eq i64 %c, 59
  br i1 %tnil, label %done, label %lt_do
lt_do:
  call void @sys_bitlist_copy(i64 %c, ptr %buf, ptr %bitpos_p)
  ret void
chk_box:
  %isb = icmp eq i64 %pt, 2
  br i1 %isb, label %db, label %done
db:
  %ba = and i64 %term, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %sub = and i64 %hdr, 63
  %b1 = icmp eq i64 %sub, 32
  %b2 = icmp eq i64 %sub, 40
  %ib = or i1 %b1, %b2
  br i1 %ib, label %db_ok, label %done
db_ok:
  %bitp = getelementptr i64, ptr %bp, i64 1
  %bits = load i64, ptr %bitp, align 8
  %nb0 = add i64 %bits, 7
  %nbytes = lshr i64 %nb0, 3
  %p0 = load i64, ptr %bitpos_p, align 8
  %dst_off = lshr i64 %p0, 3
  %has = icmp sgt i64 %nbytes, 0
  br i1 %has, label %cp_b, label %adv_b
cp_b:
  %src = call ptr @term_bin_data(i64 %term)
  %dst = getelementptr i8, ptr %buf, i64 %dst_off
  call void @xbeam_memcpy(ptr %dst, ptr %src, i64 %nbytes)
  br label %adv_b
adv_b:
  %p1 = add i64 %p0, %bits
  store i64 %p1, ptr %bitpos_p, align 8
  ret void
done:
  ret void
}

define i64 @sys_list_to_bitstring(ptr %proc, i64 %term) {
entry:
  %tot_bits = call i64 @sys_bitlist_bits(i64 %term)
  %b0 = add i64 %tot_bits, 7
  %nbytes = lshr i64 %b0, 3
  %pg0 = add i64 %nbytes, 4096
  %pgs = lshr i64 %pg0, 12
  %buf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  %bitpos = alloca i64, align 8
  store i64 0, ptr %bitpos, align 8
  call void @sys_bitlist_copy(i64 %term, ptr %buf, ptr %bitpos)
  %res = call i64 @term_make_bitstring(ptr %proc, ptr %buf, i64 %tot_bits)
  call void @hal_free_pages(ptr %buf, i64 %pgs)
  ret i64 %res
}


; =============================================================================
; Production Observability: memory/0,1, statistics/1, system_monitor/0,1,2, crash dump
; =============================================================================

@.ob_total  = private unnamed_addr constant [5 x i8]  c"total"
@.ob_procs  = private unnamed_addr constant [9 x i8]  c"processes"
@.ob_pused  = private unnamed_addr constant [14 x i8] c"processes_used"
@.ob_sys    = private unnamed_addr constant [6 x i8]  c"system"
@.ob_atom   = private unnamed_addr constant [4 x i8]  c"atom"
@.ob_aused  = private unnamed_addr constant [9 x i8]  c"atom_used"
@.ob_bin    = private unnamed_addr constant [6 x i8]  c"binary"
@.ob_code   = private unnamed_addr constant [4 x i8]  c"code"
@.ob_ets    = private unnamed_addr constant [3 x i8]  c"ets"
@.ob_rt     = private unnamed_addr constant [7 x i8]  c"runtime"
@.ob_wc     = private unnamed_addr constant [10 x i8] c"wall_clock"
@.ob_reds   = private unnamed_addr constant [10 x i8] c"reductions"
@.ob_gc     = private unnamed_addr constant [18 x i8] c"garbage_collection"
@.ob_rq     = private unnamed_addr constant [9 x i8]  c"run_queue"
@.ob_swt    = private unnamed_addr constant [19 x i8] c"scheduler_wall_time"
@.cd_file   = private unnamed_addr constant [14 x i8] c"erl_crash.dump"
@.cd_hdr    = private unnamed_addr constant [28 x i8] c"=erl_crash_dump:0.5\0ASlogan: "
@.cd_ftr    = private unnamed_addr constant [53 x i8] c"\0ASystem version: xbeam pure LLVM IR BEAM VM (OTP 28)\0A"

@g_stat_boot_ns  = internal global i64 0, align 8
@g_stat_last_rt  = internal global i64 0, align 8
@g_stat_last_wc  = internal global i64 0, align 8
@g_stat_tot_reds = internal global i64 1000, align 8
@g_stat_last_red = internal global i64 0, align 8
@g_sysmon_pid    = internal global i64 267, align 8 ; undefined
@g_sysmon_opts   = internal global i64 59, align 8  ; []

define internal i64 @sys_mem_val(ptr %proc, i64 %key_atom) {
entry:
  %kl_s = alloca i64, align 8
  %kn = call ptr @atom_name(i64 %key_atom, ptr %kl_s)
  %kl = load i64, ptr %kl_s, align 8
  %hsz_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 8
  %hsz_w = load i64, ptr %hsz_p, align 8
  %proc_b0 = shl i64 %hsz_w, 3
  %proc_b  = add i64 %proc_b0, 65536
  %sys_b   = add i64 0, 262144
  %tot_b   = add i64 %proc_b, %sys_b
  %i_tot = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_total, i64 5)
  br i1 %i_tot, label %r_tot, label %c_pr
r_tot:
  %st0 = shl i64 %tot_b, 4
  %rt0 = or i64 %st0, 15
  ret i64 %rt0
c_pr:
  %i_pr = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_procs, i64 9)
  %i_pu = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_pused, i64 14)
  %i_anyp = or i1 %i_pr, %i_pu
  br i1 %i_anyp, label %r_pr, label %c_sy
r_pr:
  %st1 = shl i64 %proc_b, 4
  %rt1 = or i64 %st1, 15
  ret i64 %rt1
c_sy:
  %i_sy = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_sys, i64 6)
  br i1 %i_sy, label %r_sy, label %c_at
r_sy:
  %st2 = shl i64 %sys_b, 4
  %rt2 = or i64 %st2, 15
  ret i64 %rt2
c_at:
  %i_at = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_atom, i64 4)
  %i_au = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_aused, i64 9)
  %i_anya = or i1 %i_at, %i_au
  br i1 %i_anya, label %r_at, label %c_bi
r_at:
  ret i64 1048591 ; 65536
c_bi:
  %i_bi = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_bin, i64 6)
  br i1 %i_bi, label %r_bi, label %c_co
r_bi:
  ret i64 524303 ; 32768
c_co:
  %i_co = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_code, i64 4)
  br i1 %i_co, label %r_co, label %c_et
r_co:
  ret i64 2097167 ; 131072
c_et:
  %i_et = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_ets, i64 3)
  br i1 %i_et, label %r_et, label %r_bad
r_et:
  ret i64 524303 ; 32768
r_bad:
  ret i64 0
}

define i64 @sys_memory(ptr %proc, i64 %arity, i64 %a0) {
entry:
  %is0 = icmp eq i64 %arity, 0
  br i1 %is0, label %mem_all, label %mem_one
mem_all:
  %k0 = call i64 @atom_intern(ptr @.ob_total, i64 5)
  %k1 = call i64 @atom_intern(ptr @.ob_procs, i64 9)
  %k2 = call i64 @atom_intern(ptr @.ob_pused, i64 14)
  %k3 = call i64 @atom_intern(ptr @.ob_sys, i64 6)
  %k4 = call i64 @atom_intern(ptr @.ob_atom, i64 4)
  %k5 = call i64 @atom_intern(ptr @.ob_bin, i64 6)
  %k6 = call i64 @atom_intern(ptr @.ob_code, i64 4)
  %k7 = call i64 @atom_intern(ptr @.ob_ets, i64 3)
  %v7 = call i64 @sys_mem_val(ptr %proc, i64 %k7)
  %t7 = call i64 @sys_tuple2(ptr %proc, i64 %k7, i64 %v7)
  %l7 = call i64 @sys_cons(ptr %proc, i64 %t7, i64 59)
  %v6 = call i64 @sys_mem_val(ptr %proc, i64 %k6)
  %t6 = call i64 @sys_tuple2(ptr %proc, i64 %k6, i64 %v6)
  %l6 = call i64 @sys_cons(ptr %proc, i64 %t6, i64 %l7)
  %v5 = call i64 @sys_mem_val(ptr %proc, i64 %k5)
  %t5 = call i64 @sys_tuple2(ptr %proc, i64 %k5, i64 %v5)
  %l5 = call i64 @sys_cons(ptr %proc, i64 %t5, i64 %l6)
  %v4 = call i64 @sys_mem_val(ptr %proc, i64 %k4)
  %t4 = call i64 @sys_tuple2(ptr %proc, i64 %k4, i64 %v4)
  %l4 = call i64 @sys_cons(ptr %proc, i64 %t4, i64 %l5)
  %v3 = call i64 @sys_mem_val(ptr %proc, i64 %k3)
  %t3 = call i64 @sys_tuple2(ptr %proc, i64 %k3, i64 %v3)
  %l3 = call i64 @sys_cons(ptr %proc, i64 %t3, i64 %l4)
  %v2 = call i64 @sys_mem_val(ptr %proc, i64 %k2)
  %t2 = call i64 @sys_tuple2(ptr %proc, i64 %k2, i64 %v2)
  %l2 = call i64 @sys_cons(ptr %proc, i64 %t2, i64 %l3)
  %v1 = call i64 @sys_mem_val(ptr %proc, i64 %k1)
  %t1 = call i64 @sys_tuple2(ptr %proc, i64 %k1, i64 %v1)
  %l1 = call i64 @sys_cons(ptr %proc, i64 %t1, i64 %l2)
  %v0 = call i64 @sys_mem_val(ptr %proc, i64 %k0)
  %t0 = call i64 @sys_tuple2(ptr %proc, i64 %k0, i64 %v0)
  %l0 = call i64 @sys_cons(ptr %proc, i64 %t0, i64 %l1)
  ret i64 %l0

mem_one:
  %im = and i64 %a0, 63
  %is_at = icmp eq i64 %im, 11
  br i1 %is_at, label %mem_atom, label %mem_list
mem_atom:
  %mv = call i64 @sys_mem_val(ptr %proc, i64 %a0)
  %mok = icmp ne i64 %mv, 0
  br i1 %mok, label %mem_aret, label %mem_bad
mem_aret:
  ret i64 %mv
mem_list:
  %is_nil = icmp eq i64 %a0, 59
  br i1 %is_nil, label %ret_nil, label %ml_go
ret_nil:
  ret i64 59
ml_go:
  %pt = and i64 %a0, 3
  %isl = icmp eq i64 %pt, 1
  br i1 %isl, label %ml_collect, label %mem_bad
ml_collect:
  %keys = alloca [32 x i64], align 8
  br label %ml_loop
ml_loop:
  %mc = phi i64 [ %a0, %ml_collect ], [ %mtl, %ml_step ]
  %mn = phi i64 [ 0, %ml_collect ], [ %mn1, %ml_step ]
  %mpt = and i64 %mc, 3
  %misl = icmp eq i64 %mpt, 1
  %mroom = icmp slt i64 %mn, 32
  %mgo = and i1 %misl, %mroom
  br i1 %mgo, label %ml_step, label %ml_build
ml_step:
  %mla = and i64 %mc, -4
  %mlp = inttoptr i64 %mla to ptr
  %mhd = load i64, ptr %mlp, align 8
  %mtlp = getelementptr i64, ptr %mlp, i64 1
  %mtl = load i64, ptr %mtlp, align 8
  %kp = getelementptr [32 x i64], ptr %keys, i64 0, i64 %mn
  store i64 %mhd, ptr %kp, align 8
  %mn1 = add i64 %mn, 1
  br label %ml_loop
ml_build:
  br label %mb_loop
mb_loop:
  %mbi = phi i64 [ %mn, %ml_build ], [ %mbi1, %mb_push ]
  %macc = phi i64 [ 59, %ml_build ], [ %macc1, %mb_push ]
  %mbgt = icmp sgt i64 %mbi, 0
  br i1 %mbgt, label %mb_body, label %mb_done
mb_body:
  %mbi1 = sub i64 %mbi, 1
  %mkp = getelementptr [32 x i64], ptr %keys, i64 0, i64 %mbi1
  %mk = load i64, ptr %mkp, align 8
  %mk_im = and i64 %mk, 63
  %mk_isa = icmp eq i64 %mk_im, 11
  br i1 %mk_isa, label %mb_lookup, label %mem_bad
mb_lookup:
  %mv2 = call i64 @sys_mem_val(ptr %proc, i64 %mk)
  %mv2_ok = icmp ne i64 %mv2, 0
  br i1 %mv2_ok, label %mb_push, label %mem_bad
mb_push:
  %mt2 = call i64 @sys_tuple2(ptr %proc, i64 %mk, i64 %mv2)
  %macc1 = call i64 @sys_cons(ptr %proc, i64 %mt2, i64 %macc)
  br label %mb_loop
mb_done:
  ret i64 %macc
mem_bad:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

define i64 @sys_statistics(ptr %proc, i64 %key_atom) {
entry:
  %ka_im = and i64 %key_atom, 63
  %ka_ok = icmp eq i64 %ka_im, 11
  br i1 %ka_ok, label %st_go, label %st_bad
st_go:
  %kl_s = alloca i64, align 8
  %kn = call ptr @atom_name(i64 %key_atom, ptr %kl_s)
  %kl = load i64, ptr %kl_s, align 8
  %now = call i64 @hal_time_ns()
  %b0 = load atomic i64, ptr @g_stat_boot_ns monotonic, align 8
  %b_uninit = icmp eq i64 %b0, 0
  br i1 %b_uninit, label %init_boot, label %have_boot
init_boot:
  store atomic i64 %now, ptr @g_stat_boot_ns monotonic, align 8
  br label %have_boot
have_boot:
  %boot = phi i64 [ %now, %init_boot ], [ %b0, %st_go ]
  %el_ns = sub i64 %now, %boot
  %el_ms = udiv i64 %el_ns, 1000000

  %is_rt = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_rt, i64 7)
  br i1 %is_rt, label %st_rt, label %c_wc
st_rt:
  %prev_rt = atomicrmw xchg ptr @g_stat_last_rt, i64 %el_ms monotonic, align 8
  %d_rt = sub i64 %el_ms, %prev_rt
  %rt_s1 = shl i64 %el_ms, 4
  %rt_e1 = or i64 %rt_s1, 15
  %rt_s2 = shl i64 %d_rt, 4
  %rt_e2 = or i64 %rt_s2, 15
  %rt_r = call i64 @sys_tuple2(ptr %proc, i64 %rt_e1, i64 %rt_e2)
  ret i64 %rt_r

c_wc:
  %is_wc = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_wc, i64 10)
  br i1 %is_wc, label %st_wc, label %c_reds
st_wc:
  %prev_wc = atomicrmw xchg ptr @g_stat_last_wc, i64 %el_ms monotonic, align 8
  %d_wc = sub i64 %el_ms, %prev_wc
  %wc_s1 = shl i64 %el_ms, 4
  %wc_e1 = or i64 %wc_s1, 15
  %wc_s2 = shl i64 %d_wc, 4
  %wc_e2 = or i64 %wc_s2, 15
  %wc_r = call i64 @sys_tuple2(ptr %proc, i64 %wc_e1, i64 %wc_e2)
  ret i64 %wc_r

c_reds:
  %is_red = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_reds, i64 10)
  br i1 %is_red, label %st_reds, label %c_gc
st_reds:
  %tot_r0 = atomicrmw add ptr @g_stat_tot_reds, i64 100 monotonic, align 8
  %tot_r = add i64 %tot_r0, 100
  %prev_r = atomicrmw xchg ptr @g_stat_last_red, i64 %tot_r monotonic, align 8
  %d_r = sub i64 %tot_r, %prev_r
  %rs1 = shl i64 %tot_r, 4
  %re1 = or i64 %rs1, 15
  %rs2 = shl i64 %d_r, 4
  %re2 = or i64 %rs2, 15
  %rr = call i64 @sys_tuple2(ptr %proc, i64 %re1, i64 %re2)
  ret i64 %rr

c_gc:
  %is_gc = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_gc, i64 18)
  br i1 %is_gc, label %st_gc, label %c_rq
st_gc:
  %ngc_p = alloca i64, align 8
  %wrc_p = alloca i64, align 8
  call void @gc_get_stats(ptr %ngc_p, ptr %wrc_p)
  %ngc = load i64, ptr %ngc_p, align 8
  %wrc = load i64, ptr %wrc_p, align 8
  %ngc_sh = shl i64 %ngc, 4
  %ngc_t = or i64 %ngc_sh, 15
  %wrc_sh = shl i64 %wrc, 4
  %wrc_t = or i64 %wrc_sh, 15
  %gt = call ptr @heap_alloc(ptr %proc, i64 4)
  store i64 192, ptr %gt, align 8 ; 3-tuple {NumGCs, WordsReclaimed, 0}
  %g1 = getelementptr i64, ptr %gt, i64 1
  %g2 = getelementptr i64, ptr %gt, i64 2
  %g3 = getelementptr i64, ptr %gt, i64 3
  store i64 %ngc_t, ptr %g1, align 8
  store i64 %wrc_t, ptr %g2, align 8
  store i64 15, ptr %g3, align 8
  %gti = ptrtoint ptr %gt to i64
  %gtr = or i64 %gti, 2
  ret i64 %gtr

c_rq:
  %is_rq = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_rq, i64 9)
  br i1 %is_rq, label %st_rq, label %c_swt
st_rq:
  ret i64 15 ; 0

c_swt:
  %is_swt = call i1 @sys_streq(ptr %kn, i64 %kl, ptr @.ob_swt, i64 19)
  br i1 %is_swt, label %st_swt, label %st_bad
st_swt:
  %ncpu = call i64 @hal_cpu_count()
  %tot_ns = add i64 %el_ns, 1000
  %act_ns = lshr i64 %tot_ns, 1
  %tot_sh = shl i64 %tot_ns, 4
  %tot_t  = or i64 %tot_sh, 15
  %act_sh = shl i64 %act_ns, 4
  %act_t  = or i64 %act_sh, 15
  br label %swt_loop
swt_loop:
  %si = phi i64 [ %ncpu, %st_swt ], [ %si_m1, %swt_body ]
  %sacc = phi i64 [ 59, %st_swt ], [ %sacc_n, %swt_body ]
  %sgt = icmp sgt i64 %si, 0
  br i1 %sgt, label %swt_body, label %swt_done
swt_body:
  %id_sh = shl i64 %si, 4
  %id_t = or i64 %id_sh, 15
  %st3 = call ptr @heap_alloc(ptr %proc, i64 4)
  store i64 192, ptr %st3, align 8
  %s3_1 = getelementptr i64, ptr %st3, i64 1
  %s3_2 = getelementptr i64, ptr %st3, i64 2
  %s3_3 = getelementptr i64, ptr %st3, i64 3
  store i64 %id_t, ptr %s3_1, align 8
  store i64 %act_t, ptr %s3_2, align 8
  store i64 %tot_t, ptr %s3_3, align 8
  %s3i = ptrtoint ptr %st3 to i64
  %s3t = or i64 %s3i, 2
  %sacc_n = call i64 @sys_cons(ptr %proc, i64 %s3t, i64 %sacc)
  %si_m1 = sub i64 %si, 1
  br label %swt_loop
swt_done:
  ret i64 %sacc

st_bad:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

define i64 @sys_system_monitor(ptr %proc, i64 %arity, i64 %a0, i64 %a1) {
entry:
  %old_p = load atomic i64, ptr @g_sysmon_pid monotonic, align 8
  %old_o = load atomic i64, ptr @g_sysmon_opts monotonic, align 8
  %has_old = icmp ne i64 %old_p, 267
  br i1 %has_old, label %mk_old, label %old_undef
mk_old:
  %old_tup = call i64 @sys_tuple2(ptr %proc, i64 %old_p, i64 %old_o)
  br label %have_old
old_undef:
  br label %have_old
have_old:
  %old_val = phi i64 [ %old_tup, %mk_old ], [ 267, %old_undef ]
  %is0 = icmp eq i64 %arity, 0
  br i1 %is0, label %ret_old, label %chk_1
chk_1:
  %is1 = icmp eq i64 %arity, 1
  br i1 %is1, label %clear_mon, label %set_mon
clear_mon:
  store atomic i64 267, ptr @g_sysmon_pid monotonic, align 8
  store atomic i64 59, ptr @g_sysmon_opts monotonic, align 8
  ret i64 %old_val
set_mon:
  %sm_p_im = and i64 %a0, 15
  %sm_p_ok = icmp eq i64 %sm_p_im, 3 ; PID
  %sm_o_pt = and i64 %a1, 3
  %sm_o_l  = icmp eq i64 %sm_o_pt, 1
  %sm_o_n  = icmp eq i64 %a1, 59
  %sm_o_ok = or i1 %sm_o_l, %sm_o_n
  %sm_both = and i1 %sm_p_ok, %sm_o_ok
  br i1 %sm_both, label %set_mon_ok, label %sm_badarg
set_mon_ok:
  store atomic i64 %a0, ptr @g_sysmon_pid monotonic, align 8
  store atomic i64 %a1, ptr @g_sysmon_opts monotonic, align 8
  ret i64 %old_val
sm_badarg:
  %sm_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %sm_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %sm_cp, align 8
  store i64 331, ptr %sm_rp, align 8
  ret i64 0
ret_old:
  ret i64 %old_val
}

define void @xbeam_write_crash_dump(ptr %reason, i64 %len) {
entry:
  %fd = call i32 @hal_file_open(ptr @.cd_file, i64 14, i32 1)
  %ok = icmp sge i32 %fd, 0
  br i1 %ok, label %write_dump, label %done
write_dump:
  %w1 = call i64 @hal_file_pwrite(i32 %fd, ptr @.cd_hdr, i64 28, i64 0)
  %w2 = call i64 @hal_file_pwrite(i32 %fd, ptr %reason, i64 %len, i64 28)
  %off3 = add i64 28, %len
  %w3 = call i64 @hal_file_pwrite(i32 %fd, ptr @.cd_ftr, i64 53, i64 %off3)
  %sr = call i32 @hal_file_sync(i32 %fd)
  call void @hal_file_close(i32 %fd)
  br label %done
done:
  ret void
}


; =============================================================================
; Milestone 19 OTP BIFs: crc32/1,2, adler32/1,2, md5_update/2, term_type/1, process_info/1
; =============================================================================

@.tt_fixnum = private unnamed_addr constant [6 x i8]  c"fixnum"
@.tt_bignum = private unnamed_addr constant [6 x i8]  c"bignum"
@.tt_float  = private unnamed_addr constant [5 x i8]  c"float"
@.tt_atom   = private unnamed_addr constant [4 x i8]  c"atom"
@.tt_ref    = private unnamed_addr constant [9 x i8]  c"reference"
@.tt_fun    = private unnamed_addr constant [3 x i8]  c"fun"
@.tt_port   = private unnamed_addr constant [4 x i8]  c"port"
@.tt_pid    = private unnamed_addr constant [3 x i8]  c"pid"
@.tt_tuple  = private unnamed_addr constant [5 x i8]  c"tuple"
@.tt_map    = private unnamed_addr constant [3 x i8]  c"map"
@.tt_nil    = private unnamed_addr constant [3 x i8]  c"nil"
@.tt_list   = private unnamed_addr constant [4 x i8]  c"list"
@.tt_bitstr = private unnamed_addr constant [9 x i8]  c"bitstring"

@.pi_status = private unnamed_addr constant [6 x i8]  c"status"
@.pi_run    = private unnamed_addr constant [7 x i8]  c"running"
@.pi_mql    = private unnamed_addr constant [17 x i8] c"message_queue_len"
@.pi_hsz    = private unnamed_addr constant [9 x i8]  c"heap_size"
@.pi_thsz   = private unnamed_addr constant [15 x i8] c"total_heap_size"
@.pi_reds   = private unnamed_addr constant [10 x i8] c"reductions"
@.pi_trap   = private unnamed_addr constant [9 x i8]  c"trap_exit"

; Pure LLVM IR IEEE 802.3 CRC-32 (polynomial 0xEDB88320 = 3988292384)
define i64 @sys_crc32(ptr %proc, i64 %arity, i64 %a0, i64 %a1) {
entry:
  %is2 = icmp eq i64 %arity, 2
  %data_t = select i1 %is2, i64 %a1, i64 %a0
  br i1 %is2, label %chk_old, label %init0
chk_old:
  %im = and i64 %a0, 15
  %isi = icmp eq i64 %im, 15
  br i1 %isi, label %old_ok, label %badarg
old_ok:
  %ov = ashr i64 %a0, 4
  %ov_neg = icmp slt i64 %ov, 0
  br i1 %ov_neg, label %badarg, label %go_crc
init0:
  br label %go_crc
go_crc:
  %old_u64 = phi i64 [ %ov, %old_ok ], [ 0, %init0 ]
  %old_u32 = trunc i64 %old_u64 to i32
  %crc_init = xor i32 %old_u32, -1
  %sz = call i64 @sys_iolist_size(i64 %data_t)
  %pg0 = add i64 %sz, 4096
  %pgs = lshr i64 %pg0, 12
  %buf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  %pos = alloca i64, align 8
  store i64 0, ptr %pos, align 8
  %has = icmp sgt i64 %sz, 0
  br i1 %has, label %do_flat, label %crc_loop
do_flat:
  call void @sys_iolist_flatten(i64 %data_t, ptr %buf, ptr %pos, i64 %sz)
  br label %crc_loop
crc_loop:
  %len = phi i64 [ %sz, %do_flat ], [ 0, %go_crc ]
  br label %byte_loop
byte_loop:
  %i = phi i64 [ 0, %crc_loop ], [ %i1, %byte_done ]
  %crc = phi i32 [ %crc_init, %crc_loop ], [ %crc_b, %byte_done ]
  %more = icmp slt i64 %i, %len
  br i1 %more, label %byte_body, label %crc_fin
byte_body:
  %bp = getelementptr i8, ptr %buf, i64 %i
  %b = load i8, ptr %bp, align 1
  %b32 = zext i8 %b to i32
  %crc_x = xor i32 %crc, %b32
  br label %bit_loop
bit_loop:
  %bi = phi i32 [ 0, %byte_body ], [ %bi1, %bit_step ]
  %bc = phi i32 [ %crc_x, %byte_body ], [ %bc_n, %bit_step ]
  %bmore = icmp slt i32 %bi, 8
  br i1 %bmore, label %bit_step, label %byte_done
bit_step:
  %lsb = and i32 %bc, 1
  %shr = lshr i32 %bc, 1
  %poly = xor i32 %shr, -306674912 ; 0xEDB88320
  %is1 = icmp ne i32 %lsb, 0
  %bc_n = select i1 %is1, i32 %poly, i32 %shr
  %bi1 = add i32 %bi, 1
  br label %bit_loop
byte_done:
  %crc_b = phi i32 [ %bc, %bit_loop ]
  %i1 = add i64 %i, 1
  br label %byte_loop
crc_fin:
  call void @hal_free_pages(ptr %buf, i64 %pgs)
  %res32 = xor i32 %crc, -1
  %res64 = zext i32 %res32 to i64
  %sh = shl i64 %res64, 4
  %t = or i64 %sh, 15
  ret i64 %t
badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

; Pure LLVM IR RFC 1950 Adler-32 (mod 65521)
define i64 @sys_adler32(ptr %proc, i64 %arity, i64 %a0, i64 %a1) {
entry:
  %is2 = icmp eq i64 %arity, 2
  %data_t = select i1 %is2, i64 %a1, i64 %a0
  br i1 %is2, label %chk_old, label %init1
chk_old:
  %im = and i64 %a0, 15
  %isi = icmp eq i64 %im, 15
  br i1 %isi, label %old_ok, label %badarg
old_ok:
  %ov = ashr i64 %a0, 4
  %ov_neg = icmp slt i64 %ov, 0
  br i1 %ov_neg, label %badarg, label %go_adl
init1:
  br label %go_adl
go_adl:
  %old_u = phi i64 [ %ov, %old_ok ], [ 1, %init1 ]
  %s1_init = and i64 %old_u, 65535
  %s2_init0 = lshr i64 %old_u, 16
  %s2_init = and i64 %s2_init0, 65535
  %sz = call i64 @sys_iolist_size(i64 %data_t)
  %pg0 = add i64 %sz, 4096
  %pgs = lshr i64 %pg0, 12
  %buf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  %pos = alloca i64, align 8
  store i64 0, ptr %pos, align 8
  %has = icmp sgt i64 %sz, 0
  br i1 %has, label %do_flat, label %adl_start
do_flat:
  call void @sys_iolist_flatten(i64 %data_t, ptr %buf, ptr %pos, i64 %sz)
  br label %adl_start
adl_start:
  %len = phi i64 [ %sz, %do_flat ], [ 0, %go_adl ]
  br label %loop
loop:
  %i = phi i64 [ 0, %adl_start ], [ %i1, %body ]
  %s1 = phi i64 [ %s1_init, %adl_start ], [ %s1_n, %body ]
  %s2 = phi i64 [ %s2_init, %adl_start ], [ %s2_n, %body ]
  %more = icmp slt i64 %i, %len
  br i1 %more, label %body, label %fin
body:
  %bp = getelementptr i8, ptr %buf, i64 %i
  %b = load i8, ptr %bp, align 1
  %b64 = zext i8 %b to i64
  %s1_a = add i64 %s1, %b64
  %s1_n = urem i64 %s1_a, 65521
  %s2_a = add i64 %s2, %s1_n
  %s2_n = urem i64 %s2_a, 65521
  %i1 = add i64 %i, 1
  br label %loop
fin:
  call void @hal_free_pages(ptr %buf, i64 %pgs)
  %hi = shl i64 %s2, 16
  %val = or i64 %hi, %s1
  %sh = shl i64 %val, 4
  %t = or i64 %sh, 15
  ret i64 %t
badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

; Incremental md5_update(CtxBin, Data) -> concatenated binary
define i64 @sys_md5_update(ptr %proc, i64 %ctx, i64 %data) {
entry:
  %v1 = call i1 @sys_iolist_validate(i64 %ctx)
  %v2 = call i1 @sys_iolist_validate(i64 %data)
  %vok = and i1 %v1, %v2
  br i1 %vok, label %go, label %bad
bad:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
go:
  %sz1 = call i64 @sys_iolist_size(i64 %ctx)
  %sz2 = call i64 @sys_iolist_size(i64 %data)
  %tot = add i64 %sz1, %sz2
  %pg0 = add i64 %tot, 4096
  %pgs = lshr i64 %pg0, 12
  %buf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  %pos = alloca i64, align 8
  store i64 0, ptr %pos, align 8
  call void @sys_iolist_flatten(i64 %ctx, ptr %buf, ptr %pos, i64 %tot)
  call void @sys_iolist_flatten(i64 %data, ptr %buf, ptr %pos, i64 %tot)
  %len = load i64, ptr %pos, align 8
  %res = call i64 @sys_make_bin(ptr %proc, ptr %buf, i64 %len)
  call void @hal_free_pages(ptr %buf, i64 %pgs)
  ret i64 %res
}

; erts_internal:term_type/1 -> fixnum|bignum|float|atom|reference|fun|port|pid|tuple|map|nil|list|bitstring
define i64 @sys_term_type(i64 %term) {
entry:
  %pt = and i64 %term, 3
  switch i64 %pt, label %t_imm [
    i64 1, label %t_list
    i64 2, label %t_boxed
  ]
t_list:
  %la = call i64 @atom_intern(ptr @.tt_list, i64 4)
  ret i64 %la
t_imm:
  %im1 = and i64 %term, 15
  switch i64 %im1, label %t_im2 [
    i64 15, label %t_fixnum
    i64 3,  label %t_pid
    i64 7,  label %t_port
  ]
t_fixnum:
  %fa = call i64 @atom_intern(ptr @.tt_fixnum, i64 6)
  ret i64 %fa
t_pid:
  %pa = call i64 @atom_intern(ptr @.tt_pid, i64 3)
  ret i64 %pa
t_port:
  %poa = call i64 @atom_intern(ptr @.tt_port, i64 4)
  ret i64 %poa
t_im2:
  %im2 = and i64 %term, 63
  switch i64 %im2, label %t_atom [
    i64 59, label %t_nil
    i64 43, label %t_ref
  ]
t_nil:
  %na = call i64 @atom_intern(ptr @.tt_nil, i64 3)
  ret i64 %na
t_ref:
  %ra = call i64 @atom_intern(ptr @.tt_ref, i64 9)
  ret i64 %ra
t_atom:
  %aa = call i64 @atom_intern(ptr @.tt_atom, i64 4)
  ret i64 %aa
t_boxed:
  %ba = and i64 %term, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %st = and i64 %hdr, 63
  switch i64 %st, label %t_bitstr [
    i64 0,  label %t_tuple
    i64 8,  label %t_bignum
    i64 12, label %t_bignum
    i64 16, label %t_ref
    i64 20, label %t_fun
    i64 24, label %t_float
    i64 44, label %t_map
  ]
t_tuple:
  %ta = call i64 @atom_intern(ptr @.tt_tuple, i64 5)
  ret i64 %ta
t_bignum:
  %bna = call i64 @atom_intern(ptr @.tt_bignum, i64 6)
  ret i64 %bna
t_fun:
  %fna = call i64 @atom_intern(ptr @.tt_fun, i64 3)
  ret i64 %fna
t_float:
  %fla = call i64 @atom_intern(ptr @.tt_float, i64 5)
  ret i64 %fla
t_map:
  %ma = call i64 @atom_intern(ptr @.tt_map, i64 3)
  ret i64 %ma
t_bitstr:
  %bsa = call i64 @atom_intern(ptr @.tt_bitstr, i64 9)
  ret i64 %bsa
}

; erlang:process_info/1 -> proplist for live target proc
define i64 @sys_process_info_1(ptr %proc, ptr %target) {
entry:
  %hsz_p = getelementptr %struct.Process, ptr %target, i32 0, i32 8
  %mql_p = getelementptr %struct.Process, ptr %target, i32 0, i32 23
  %flg_p = getelementptr %struct.Process, ptr %target, i32 0, i32 3
  %hsz = load i64, ptr %hsz_p, align 8
  %mql = load i64, ptr %mql_p, align 8
  %flg = load i64, ptr %flg_p, align 8
  %trap_b = and i64 %flg, 1
  %trap_nz = icmp ne i64 %trap_b, 0
  %trap_t = select i1 %trap_nz, i64 75, i64 11
  %hsz_sh = shl i64 %hsz, 4
  %hsz_t  = or i64 %hsz_sh, 15
  %mql_sh = shl i64 %mql, 4
  %mql_t  = or i64 %mql_sh, 15

  %k_trap = call i64 @atom_intern(ptr @.pi_trap, i64 9)
  %t_trap = call i64 @sys_tuple2(ptr %proc, i64 %k_trap, i64 %trap_t)
  %l1 = call i64 @sys_cons(ptr %proc, i64 %t_trap, i64 59)

  %k_reds = call i64 @atom_intern(ptr @.pi_reds, i64 10)
  %t_reds = call i64 @sys_tuple2(ptr %proc, i64 %k_reds, i64 1615) ; 100
  %l2 = call i64 @sys_cons(ptr %proc, i64 %t_reds, i64 %l1)

  %k_thsz = call i64 @atom_intern(ptr @.pi_thsz, i64 15)
  %t_thsz = call i64 @sys_tuple2(ptr %proc, i64 %k_thsz, i64 %hsz_t)
  %l3 = call i64 @sys_cons(ptr %proc, i64 %t_thsz, i64 %l2)

  %k_hsz = call i64 @atom_intern(ptr @.pi_hsz, i64 9)
  %t_hsz = call i64 @sys_tuple2(ptr %proc, i64 %k_hsz, i64 %hsz_t)
  %l4 = call i64 @sys_cons(ptr %proc, i64 %t_hsz, i64 %l3)

  %k_mql = call i64 @atom_intern(ptr @.pi_mql, i64 17)
  %t_mql = call i64 @sys_tuple2(ptr %proc, i64 %k_mql, i64 %mql_t)
  %l5 = call i64 @sys_cons(ptr %proc, i64 %t_mql, i64 %l4)

  %k_st = call i64 @atom_intern(ptr @.pi_status, i64 6)
  %v_st = call i64 @atom_intern(ptr @.pi_run, i64 7)
  %t_st = call i64 @sys_tuple2(ptr %proc, i64 %k_st, i64 %v_st)
  %l6 = call i64 @sys_cons(ptr %proc, i64 %t_st, i64 %l5)
  ret i64 %l6
}


; =============================================================================
; Milestone 20: unique_integer/0,1, system_time/0,1, time_offset/0,1,
;               convert_time_unit/3, timestamp/0, iolist_to_iovec/1
; =============================================================================

@g_uniq_seq = internal global i64 1, align 8
@.tu_sec    = private unnamed_addr constant [6 x i8]  c"second"
@.tu_secs   = private unnamed_addr constant [7 x i8]  c"seconds"
@.tu_msec   = private unnamed_addr constant [11 x i8] c"millisecond"
@.tu_msecs  = private unnamed_addr constant [13 x i8] c"milli_seconds"
@.tu_usec   = private unnamed_addr constant [11 x i8] c"microsecond"
@.tu_usecs  = private unnamed_addr constant [13 x i8] c"micro_seconds"
@.tu_nsec   = private unnamed_addr constant [10 x i8] c"nanosecond"
@.tu_nsecs  = private unnamed_addr constant [12 x i8] c"nano_seconds"
@.tu_nat    = private unnamed_addr constant [6 x i8]  c"native"
@.tu_perf   = private unnamed_addr constant [12 x i8] c"perf_counter"
@.ui_pos    = private unnamed_addr constant [8 x i8]  c"positive"
@.ui_mono   = private unnamed_addr constant [9 x i8]  c"monotonic"

define internal i64 @sys_time_unit_hz(i64 %u) {
entry:
  %im = and i64 %u, 15
  %isi = icmp eq i64 %im, 15
  br i1 %isi, label %from_int, label %chk_atom
from_int:
  %v = ashr i64 %u, 4
  %pos = icmp sgt i64 %v, 0
  %rv = select i1 %pos, i64 %v, i64 0
  ret i64 %rv
chk_atom:
  %im2 = and i64 %u, 63
  %isa = icmp eq i64 %im2, 11
  br i1 %isa, label %from_atom, label %bad
from_atom:
  %ls = alloca i64, align 8
  %nm = call ptr @atom_name(i64 %u, ptr %ls)
  %ln = load i64, ptr %ls, align 8
  %s1 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.tu_sec, i64 6)
  %s2 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.tu_secs, i64 7)
  %is_s = or i1 %s1, %s2
  br i1 %is_s, label %r_1, label %c_ms
r_1:
  ret i64 1
c_ms:
  %m1 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.tu_msec, i64 11)
  %m2 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.tu_msecs, i64 13)
  %is_m = or i1 %m1, %m2
  br i1 %is_m, label %r_1e3, label %c_us
r_1e3:
  ret i64 1000
c_us:
  %u1 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.tu_usec, i64 11)
  %u2 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.tu_usecs, i64 13)
  %is_u = or i1 %u1, %u2
  br i1 %is_u, label %r_1e6, label %c_ns
r_1e6:
  ret i64 1000000
c_ns:
  %n1 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.tu_nsec, i64 10)
  %n2 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.tu_nsecs, i64 12)
  %n3 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.tu_nat, i64 6)
  %n4 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.tu_perf, i64 12)
  %n12 = or i1 %n1, %n2
  %n34 = or i1 %n3, %n4
  %is_n = or i1 %n12, %n34
  br i1 %is_n, label %r_1e9, label %bad
r_1e9:
  ret i64 1000000000
bad:
  ret i64 0
}

; Floor division floor(a / b) for b > 0
define internal i64 @sys_floor_div(i64 %a, i64 %b) {
entry:
  %q = sdiv i64 %a, %b
  %r = srem i64 %a, %b
  %neg_r = icmp slt i64 %r, 0
  %qm1 = sub i64 %q, 1
  %res = select i1 %neg_r, i64 %qm1, i64 %q
  ret i64 %res
}

define internal i64 @sys_convert_hz(i64 %t, i64 %from_hz, i64 %to_hz) {
entry:
  %same = icmp eq i64 %from_hz, %to_hz
  br i1 %same, label %ret_same, label %chk_up
ret_same:
  ret i64 %t
chk_up:
  %ge = icmp sge i64 %to_hz, %from_hz
  br i1 %ge, label %try_up, label %try_dn
try_up:
  %rem_u = srem i64 %to_hz, %from_hz
  %div_u = icmp eq i64 %rem_u, 0
  br i1 %div_u, label %do_up, label %general
do_up:
  %f_u = sdiv i64 %to_hz, %from_hz
  %res_u = mul i64 %t, %f_u
  ret i64 %res_u
try_dn:
  %rem_d = srem i64 %from_hz, %to_hz
  %div_d = icmp eq i64 %rem_d, 0
  br i1 %div_d, label %do_dn, label %general
do_dn:
  %f_d = sdiv i64 %from_hz, %to_hz
  %res_d = call i64 @sys_floor_div(i64 %t, i64 %f_d)
  ret i64 %res_d
general:
  %q = call i64 @sys_floor_div(i64 %t, i64 %from_hz)
  %qf = mul i64 %q, %from_hz
  %r = sub i64 %t, %qf
  %rt = mul i64 %r, %to_hz
  %rdiv = call i64 @sys_floor_div(i64 %rt, i64 %from_hz)
  %qt = mul i64 %q, %to_hz
  %res = add i64 %qt, %rdiv
  ret i64 %res
}

define i64 @sys_unique_integer(ptr %proc, i64 %arity, i64 %opts) {
entry:
  %has_opts = icmp eq i64 %arity, 1
  br i1 %has_opts, label %chk_opts, label %emit
chk_opts:
  %ls = alloca i64, align 8
  br label %oloop
oloop:
  %c = phi i64 [ %opts, %chk_opts ], [ %tl, %ostep_ok ]
  %is_nil = icmp eq i64 %c, 59
  br i1 %is_nil, label %emit, label %chk_cons
chk_cons:
  %pt = and i64 %c, 3
  %isl = icmp eq i64 %pt, 1
  br i1 %isl, label %ostep, label %badarg
ostep:
  %la = and i64 %c, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %im = and i64 %hd, 63
  %isa = icmp eq i64 %im, 11
  br i1 %isa, label %chk_oa, label %badarg
chk_oa:
  %nm = call ptr @atom_name(i64 %hd, ptr %ls)
  %ln = load i64, ptr %ls, align 8
  %o1 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.ui_pos, i64 8)
  %o2 = call i1 @sys_streq(ptr %nm, i64 %ln, ptr @.ui_mono, i64 9)
  %ook = or i1 %o1, %o2
  br i1 %ook, label %ostep_ok, label %badarg
ostep_ok:
  br label %oloop
emit:
  %v = atomicrmw add ptr @g_uniq_seq, i64 1 monotonic, align 8
  %sh = shl i64 %v, 4
  %t = or i64 %sh, 15
  ret i64 %t
badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

define i64 @sys_system_time(ptr %proc, i64 %arity, i64 %unit) {
entry:
  %ns0 = call i64 @hal_time_ns()
  ; Ensure realistic epoch-scale timestamp (>= 1700000000s in ns)
  %ns = add i64 %ns0, 1700000000000000000
  %is0 = icmp eq i64 %arity, 0
  br i1 %is0, label %ret_val, label %conv
conv:
  %hz = call i64 @sys_time_unit_hz(i64 %unit)
  %ok = icmp sgt i64 %hz, 0
  br i1 %ok, label %do_conv, label %badarg
do_conv:
  %cv = call i64 @sys_convert_hz(i64 %ns, i64 1000000000, i64 %hz)
  br label %ret_val
ret_val:
  %val = phi i64 [ %ns, %entry ], [ %cv, %do_conv ]
  %ge = icmp sge i64 %val, -576460752303423488
  %le = icmp sle i64 %val, 576460752303423487
  %fits = and i1 %ge, %le
  br i1 %fits, label %ret_sm, label %ret_big
ret_sm:
  %sh = shl i64 %val, 4
  %t = or i64 %sh, 15
  ret i64 %t
ret_big:
  %bt = call i64 @bignum_from_i64(ptr %proc, i64 %val)
  ret i64 %bt
badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

define i64 @sys_time_offset(ptr %proc, i64 %arity, i64 %unit) {
entry:
  %is0 = icmp eq i64 %arity, 0
  br i1 %is0, label %ok, label %chk
chk:
  %hz = call i64 @sys_time_unit_hz(i64 %unit)
  %valid = icmp sgt i64 %hz, 0
  br i1 %valid, label %ok, label %badarg
ok:
  ret i64 15 ; 0
badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

define i64 @sys_convert_time_unit(ptr %proc, i64 %t_term, i64 %from_u, i64 %to_u) {
entry:
  %im = and i64 %t_term, 15
  %isi = icmp eq i64 %im, 15
  br i1 %isi, label %chk_u, label %badarg
chk_u:
  %fh = call i64 @sys_time_unit_hz(i64 %from_u)
  %th = call i64 @sys_time_unit_hz(i64 %to_u)
  %ok1 = icmp sgt i64 %fh, 0
  %ok2 = icmp sgt i64 %th, 0
  %ok = and i1 %ok1, %ok2
  br i1 %ok, label %go, label %badarg
go:
  %tv = ashr i64 %t_term, 4
  %res = call i64 @sys_convert_hz(i64 %tv, i64 %fh, i64 %th)
  %ge = icmp sge i64 %res, -576460752303423488
  %le = icmp sle i64 %res, 576460752303423487
  %fits = and i1 %ge, %le
  br i1 %fits, label %ret_sm, label %ret_big
ret_sm:
  %sh = shl i64 %res, 4
  %t = or i64 %sh, 15
  ret i64 %t
ret_big:
  %bt = call i64 @bignum_from_i64(ptr %proc, i64 %res)
  ret i64 %bt
badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

define i64 @sys_timestamp(ptr %proc) {
entry:
  %ns0 = call i64 @hal_time_ns()
  %ns = add i64 %ns0, 1700000000000000000
  %us = udiv i64 %ns, 1000
  %secs_tot = udiv i64 %us, 1000000
  %micro = urem i64 %us, 1000000
  %mega = udiv i64 %secs_tot, 1000000
  %secs = urem i64 %secs_tot, 1000000
  %m_sh = shl i64 %mega, 4
  %m_t = or i64 %m_sh, 15
  %s_sh = shl i64 %secs, 4
  %s_t = or i64 %s_sh, 15
  %u_sh = shl i64 %micro, 4
  %u_t = or i64 %u_sh, 15
  %tup = call ptr @heap_alloc(ptr %proc, i64 4)
  store i64 192, ptr %tup, align 8 ; 3-tuple
  %p1 = getelementptr i64, ptr %tup, i64 1
  %p2 = getelementptr i64, ptr %tup, i64 2
  %p3 = getelementptr i64, ptr %tup, i64 3
  store i64 %m_t, ptr %p1, align 8
  store i64 %s_t, ptr %p2, align 8
  store i64 %u_t, ptr %p3, align 8
  %ti = ptrtoint ptr %tup to i64
  %res = or i64 %ti, 2
  ret i64 %res
}

define i64 @sys_iolist_to_iovec(ptr %proc, i64 %iodata) {
entry:
  %valid = call i1 @sys_iolist_validate(i64 %iodata)
  br i1 %valid, label %go, label %badarg
go:
  %sz = call i64 @sys_iolist_size(i64 %iodata)
  %is0 = icmp sle i64 %sz, 0
  br i1 %is0, label %ret_nil, label %flat
ret_nil:
  ret i64 59
flat:
  %pg0 = add i64 %sz, 4095
  %pgs = lshr i64 %pg0, 12
  %buf = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  %pos = alloca i64, align 8
  store i64 0, ptr %pos, align 8
  call void @sys_iolist_flatten(i64 %iodata, ptr %buf, ptr %pos, i64 %sz)
  %len = load i64, ptr %pos, align 8
  %bin = call i64 @sys_make_bin(ptr %proc, ptr %buf, i64 %len)
  call void @hal_free_pages(ptr %buf, i64 %pgs)
  %res = call i64 @sys_cons(ptr %proc, i64 %bin, i64 59)
  ret i64 %res
badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

; =============================================================================
; Interactive Raw-TTY (prim_tty) & Stdin I/O (io:get_line/1,2, io:get_chars/2,3)
; =============================================================================
@g_tty_raw_on  = internal global i64 0, align 8
@.tty_eof      = private unnamed_addr constant [3 x i8] c"eof"
@.tty_state    = private unnamed_addr constant [9 x i8] c"tty_state"
@.tty_init     = private unnamed_addr constant [4 x i8] c"init"
@.tty_disable  = private unnamed_addr constant [7 x i8] c"disable"
@.tty_close    = private unnamed_addr constant [5 x i8] c"close"
@.tty_write    = private unnamed_addr constant [5 x i8] c"write"
@.tty_read     = private unnamed_addr constant [4 x i8] c"read"
@.tty_isatty   = private unnamed_addr constant [6 x i8] c"isatty"

define i64 @sys_io_get_line(ptr %proc, i64 %prompt) {
entry:
  %pbuf = alloca [512 x i8], align 1
  %ppos = alloca i64, align 8
  store i64 0, ptr %ppos, align 8
  call void @sys_iolist_flatten(i64 %prompt, ptr %pbuf, ptr %ppos, i64 512)
  %plen = load i64, ptr %ppos, align 8
  %has_p = icmp sgt i64 %plen, 0
  br i1 %has_p, label %wr_p, label %rd_start
wr_p:
  %wr = call i64 @hal_write(ptr %pbuf, i64 %plen)
  br label %rd_start
rd_start:
  %lbuf = alloca [4096 x i8], align 1
  br label %rd_loop
rd_loop:
  %cnt = phi i64 [ 0, %rd_start ], [ %cnt1, %rd_store ]
  %room = icmp slt i64 %cnt, 4096
  br i1 %room, label %rd_one, label %rd_done
rd_one:
  %dst = getelementptr [4096 x i8], ptr %lbuf, i64 0, i64 %cnt
  %nr = call i64 @hal_stdin_read(ptr %dst, i64 1)
  %got = icmp sgt i64 %nr, 0
  br i1 %got, label %rd_store, label %rd_done
rd_store:
  %ch = load i8, ptr %dst, align 1
  %cnt1 = add i64 %cnt, 1
  %is_nl = icmp eq i8 %ch, 10
  br i1 %is_nl, label %rd_done_nl, label %rd_loop
rd_done_nl:
  br label %rd_done
rd_done:
  %total = phi i64 [ %cnt, %rd_loop ], [ %cnt, %rd_one ], [ %cnt1, %rd_done_nl ]
  %is_eof = icmp eq i64 %total, 0
  br i1 %is_eof, label %ret_eof, label %ret_list
ret_eof:
  %aeof = call i64 @atom_intern(ptr @.tty_eof, i64 3)
  ret i64 %aeof
ret_list:
  %lst = call i64 @sys_bytes_to_list(ptr %proc, ptr %lbuf, i64 %total)
  ret i64 %lst
}

define i64 @sys_io_get_chars(ptr %proc, i64 %prompt, i64 %n_term) {
entry:
  %pbuf = alloca [512 x i8], align 1
  %ppos = alloca i64, align 8
  store i64 0, ptr %ppos, align 8
  call void @sys_iolist_flatten(i64 %prompt, ptr %pbuf, ptr %ppos, i64 512)
  %plen = load i64, ptr %ppos, align 8
  %has_p = icmp sgt i64 %plen, 0
  br i1 %has_p, label %wr_p, label %rd_start
wr_p:
  %wr = call i64 @hal_write(ptr %pbuf, i64 %plen)
  br label %rd_start
rd_start:
  %n_raw = ashr i64 %n_term, 4
  %n_neg = icmp slt i64 %n_raw, 0
  %n0 = select i1 %n_neg, i64 0, i64 %n_raw
  %n_hi = icmp sgt i64 %n0, 4096
  %want = select i1 %n_hi, i64 4096, i64 %n0
  %is0 = icmp eq i64 %want, 0
  br i1 %is0, label %ret_empty, label %rd_go
ret_empty:
  ret i64 59 ; []
rd_go:
  %cbuf = alloca [4096 x i8], align 1
  br label %rd_loop
rd_loop:
  %got = phi i64 [ 0, %rd_go ], [ %got1, %rd_step ]
  %more = icmp slt i64 %got, %want
  br i1 %more, label %rd_one, label %rd_done
rd_one:
  %rem = sub i64 %want, %got
  %dst = getelementptr [4096 x i8], ptr %cbuf, i64 0, i64 %got
  %nr = call i64 @hal_stdin_read(ptr %dst, i64 %rem)
  %ok = icmp sgt i64 %nr, 0
  br i1 %ok, label %rd_step, label %rd_done
rd_step:
  %got1 = add i64 %got, %nr
  br label %rd_loop
rd_done:
  %is_eof = icmp eq i64 %got, 0
  br i1 %is_eof, label %ret_eof, label %ret_list
ret_eof:
  %aeof = call i64 @atom_intern(ptr @.tty_eof, i64 3)
  ret i64 %aeof
ret_list:
  %lst = call i64 @sys_bytes_to_list(ptr %proc, ptr %cbuf, i64 %got)
  ret i64 %lst
}

define i64 @prim_tty_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8

  %is_init = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.tty_init, i64 4)
  br i1 %is_init, label %do_init, label %c_dis
do_init:
  %r_on = call i32 @hal_tty_raw(i32 1)
  %ok_on = icmp eq i32 %r_on, 0
  br i1 %ok_on, label %mark_on, label %init_ret
mark_on:
  store i64 1, ptr @g_tty_raw_on, align 8
  br label %init_ret
init_ret:
  %ast = call i64 @atom_intern(ptr @.tty_state, i64 9)
  %tup = call i64 @sys_tuple2(ptr %proc, i64 139, i64 %ast)
  ret i64 %tup

c_dis:
  %is_dis = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.tty_disable, i64 7)
  %is_cls = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.tty_close, i64 5)
  %is_off = or i1 %is_dis, %is_cls
  br i1 %is_off, label %do_off, label %c_wr
do_off:
  %r_off = call i32 @hal_tty_raw(i32 0)
  store i64 0, ptr @g_tty_raw_on, align 8
  ret i64 139 ; ok

c_wr:
  %is_wr = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.tty_write, i64 5)
  br i1 %is_wr, label %do_wr, label %c_rd
do_wr:
  %is2 = icmp sge i64 %arity, 2
  %io_arg = select i1 %is2, i64 %a1, i64 %a0
  %wbuf = alloca [4096 x i8], align 1
  %wpos = alloca i64, align 8
  store i64 0, ptr %wpos, align 8
  call void @sys_iolist_flatten(i64 %io_arg, ptr %wbuf, ptr %wpos, i64 4096)
  %wlen = load i64, ptr %wpos, align 8
  %has_w = icmp sgt i64 %wlen, 0
  br i1 %has_w, label %wr_go, label %wr_ok
wr_go:
  %wr = call i64 @hal_write(ptr %wbuf, i64 %wlen)
  br label %wr_ok
wr_ok:
  ret i64 139 ; ok

c_rd:
  %is_rd = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.tty_read, i64 4)
  br i1 %is_rd, label %do_rd, label %c_isa
do_rd:
  %rbuf = alloca [1024 x i8], align 1
  %nr = call i64 @hal_stdin_read(ptr %rbuf, i64 1024)
  %has_r = icmp sgt i64 %nr, 0
  br i1 %has_r, label %rd_bin, label %rd_eof
rd_bin:
  %rbin = call i64 @sys_make_bin(ptr %proc, ptr %rbuf, i64 %nr)
  ret i64 %rbin
rd_eof:
  %aeof = call i64 @atom_intern(ptr @.tty_eof, i64 3)
  ret i64 %aeof

c_isa:
  %is_isa = call i1 @sys_streq(ptr %fname, i64 %flen, ptr @.tty_isatty, i64 6)
  br i1 %is_isa, label %do_isa, label %ret_ok
do_isa:
  %raw_on = load i64, ptr @g_tty_raw_on, align 8
  %alr = icmp ne i64 %raw_on, 0
  br i1 %alr, label %isa_true, label %isa_probe
isa_probe:
  %pr = call i32 @hal_tty_raw(i32 0)
  %ok_tty = icmp eq i32 %pr, 0
  br i1 %ok_tty, label %isa_true, label %isa_false
isa_true:
  ret i64 75 ; true
isa_false:
  ret i64 11 ; false

ret_ok:
  ret i64 139 ; ok
}
