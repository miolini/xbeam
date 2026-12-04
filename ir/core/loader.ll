; =============================================================================
; ir/core/loader.ll — Real OTP 28 .beam IFF Loader, Inflate, ETF & Operand Decoder
; Pure LLVM 23 IR (opaque pointers, target-independent)
; Adheres strictly to docs/ABI.md
; =============================================================================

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

; FunT entry: 6 x i64 = 48 bytes (fun_atom, arity, label, index, num_free, old_uniq)
%struct.FunEntry = type {
  i64,            ; 0 (+0)  fun_atom
  i64,            ; 1 (+8)  arity
  i64,            ; 2 (+16) label
  i64,            ; 3 (+24) index
  i64,            ; 4 (+32) num_free
  i64             ; 5 (+40) old_uniq
}

declare ptr  @hal_alloc_pages(i64, i64)
declare void @hal_free_pages(ptr, i64)
declare ptr  @hal_find_and_load_beam(ptr, i64, ptr)
declare i64  @atom_intern(ptr, i64)
declare ptr  @atom_name(i64, ptr)
declare void @xbeam_memcpy(ptr, ptr, i64)
declare void @xbeam_memset(ptr, i8, i64)
declare i64  @xbeam_memcmp(ptr, ptr, i64)
declare i64  @jit_is_enabled()
declare i64  @jit_compile_module(ptr)
declare i64  @bif_is_native_override(i64, i64, i64)
declare i64  @bif_dispatch(ptr, i64, i64, i64)

; Global module registry & permanent loader arena
@g_modules_head = internal global ptr null, align 8
@g_mod_load_lk  = internal global i64 0, align 8
@g_loader_cur   = internal global ptr null, align 8
@g_loader_end   = internal global ptr null, align 8
@g_loader_lock  = internal global i64 0, align 8

; Per-module Line chunk side-table (maps Module* -> line_nums[], fname, flen)
@g_line_cnt     = internal global i64 0, align 8
@g_line_mods    = internal global [256 x ptr] zeroinitializer, align 8
@g_line_nums    = internal global [256 x ptr] zeroinitializer, align 8
@g_line_ncnts   = internal global [256 x i64] zeroinitializer, align 8
@g_line_fnames  = internal global [256 x ptr] zeroinitializer, align 8
@g_line_flens   = internal global [256 x i64] zeroinitializer, align 8
@.s_erl_ext     = private unnamed_addr constant [4 x i8] c".erl"

@.nl_io      = private unnamed_addr constant [2 x i8]  c"io"
@.nl_ets     = private unnamed_addr constant [3 x i8]  c"ets"
@.nl_pterm   = private unnamed_addr constant [15 x i8] c"persistent_term"
@.nl_gentcp  = private unnamed_addr constant [7 x i8]  c"gen_tcp"
@.nl_binary  = private unnamed_addr constant [6 x i8]  c"binary"
@.nl_code    = private unnamed_addr constant [4 x i8]  c"code"
@.nl_ertsi   = private unnamed_addr constant [13 x i8] c"erts_internal"
@.nl_logger  = private unnamed_addr constant [6 x i8]  c"logger"
@.nl_file    = private unnamed_addr constant [4 x i8]  c"file"
@.nl_crypto  = private unnamed_addr constant [6 x i8]  c"crypto"
@.nl_base64  = private unnamed_addr constant [6 x i8]  c"base64"
@.nl_init    = private unnamed_addr constant [4 x i8]  c"init"
@.nl_os      = private unnamed_addr constant [2 x i8]  c"os"
@.nl_zlib    = private unnamed_addr constant [4 x i8]  c"zlib"
@.nl_unicode = private unnamed_addr constant [7 x i8]  c"unicode"
@.nl_math    = private unnamed_addr constant [4 x i8]  c"math"
@.nl_app     = private unnamed_addr constant [11 x i8] c"application"
@.nl_genudp  = private unnamed_addr constant [7 x i8]  c"gen_udp"
@.nl_atomics = private unnamed_addr constant [7 x i8]  c"atomics"
@.nl_cntrs   = private unnamed_addr constant [8 x i8]  c"counters"
@.nl_pfile   = private unnamed_addr constant [9 x i8]  c"prim_file"
@.nl_purger  = private unnamed_addr constant [16 x i8] c"erts_code_purger"
@.nl_peval   = private unnamed_addr constant [9 x i8]  c"prim_eval"
@.nl_inet    = private unnamed_addr constant [4 x i8]  c"inet"
@.nl_re      = private unnamed_addr constant [2 x i8]  c"re"
@.nl_epl     = private unnamed_addr constant [15 x i8] c"erl_prim_loader"
@.nl_pnet    = private unnamed_addr constant [8 x i8]  c"prim_net"
@.nl_pinet   = private unnamed_addr constant [9 x i8]  c"prim_inet"
@.nl_cmod    = private unnamed_addr constant [1 x i8]  c"c"
@.nl_ptty    = private unnamed_addr constant [8 x i8]  c"prim_tty"
@.nl_udrv    = private unnamed_addr constant [8 x i8]  c"user_drv"
@.nl_ddll    = private unnamed_addr constant [8 x i8]  c"erl_ddll"
@.nl_lists   = private unnamed_addr constant [5 x i8]  c"lists"
@.nl_maps    = private unnamed_addr constant [4 x i8]  c"maps"

; Synthetic 3-byte trampoline for spawn(Fun) / spawn_link(Fun) / spawn_monitor(Fun) / spawn_opt(Fun, Opts):
;   opcode 75 (call_fun), operand 0 (arity=0 -> Fun is in X0), opcode 19 (return)
@g_fun0_code   = private unnamed_addr constant [3 x i8] [i8 75, i8 0, i8 19], align 1
@g_fun0_mod    = internal global %struct.Module { i64 1291, i64 0, ptr null, i64 0, ptr null, i64 0, ptr null, i64 0, ptr null, i64 0, ptr null, ptr @g_fun0_code, i64 3, ptr null, ptr null, i64 0, ptr null }, align 8
@g_fun0_export = internal global %struct.Export { i64 1291, i64 0, i64 1, i64 0, ptr @g_fun0_mod, ptr @g_fun0_code, ptr null, ptr null }, align 8
@g_strt_mods    = internal global [256 x ptr] zeroinitializer, align 8
@g_strt_ptrs    = internal global [256 x ptr] zeroinitializer, align 8
@g_strt_cnt     = internal global i64 0, align 8

define ptr @beam_module_strt(ptr %mod) {
entry:
  %cnt = load atomic i64, ptr @g_strt_cnt acquire, align 8
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %i1, %cont ]
  %cmp = icmp slt i64 %i, %cnt
  br i1 %cmp, label %body, label %not_found
body:
  %mp = getelementptr [256 x ptr], ptr @g_strt_mods, i64 0, i64 %i
  %m = load ptr, ptr %mp, align 8
  %eq = icmp eq ptr %m, %mod
  br i1 %eq, label %hit, label %cont
hit:
  %sp = getelementptr [256 x ptr], ptr @g_strt_ptrs, i64 0, i64 %i
  %s = load ptr, ptr %sp, align 8
  ret ptr %s
cont:
  %i1 = add i64 %i, 1
  br label %loop
not_found:
  ret ptr null
}

; Allocate 8-byte aligned permanent memory for modules/tables/literals (thread-safe)
define ptr @loader_alloc(i64 %bytes) {
entry:
  br label %spin
spin:
  %lk = cmpxchg ptr @g_loader_lock, i64 0, i64 1 acquire monotonic
  %lk_ok = extractvalue { i64, i1 } %lk, 1
  br i1 %lk_ok, label %locked, label %spin
locked:
  %aligned_tmp = add i64 %bytes, 7
  %aligned = and i64 %aligned_tmp, -8
  %cur = load ptr, ptr @g_loader_cur, align 8
  %end = load ptr, ptr @g_loader_end, align 8
  %cur_i = ptrtoint ptr %cur to i64
  %end_i = ptrtoint ptr %end to i64
  %next_i = add i64 %cur_i, %aligned
  %has_cur = icmp ne ptr %cur, null
  %fits = icmp ule i64 %next_i, %end_i
  %ok = and i1 %has_cur, %fits
  br i1 %ok, label %fast, label %grow
fast:
  %next_p = inttoptr i64 %next_i to ptr
  store ptr %next_p, ptr @g_loader_cur, align 8
  store atomic i64 0, ptr @g_loader_lock release, align 8
  ret ptr %cur
grow:
  %min_pages_tmp = add i64 %aligned, 4095
  %need_pages = lshr i64 %min_pages_tmp, 12
  %lt16 = icmp slt i64 %need_pages, 16
  %alloc_pages = select i1 %lt16, i64 16, i64 %need_pages
  %blk = call ptr @hal_alloc_pages(i64 %alloc_pages, i64 0)
  %blk_i = ptrtoint ptr %blk to i64
  %blk_bytes = shl i64 %alloc_pages, 12
  %blk_end_i = add i64 %blk_i, %blk_bytes
  %blk_next_i = add i64 %blk_i, %aligned
  %blk_end = inttoptr i64 %blk_end_i to ptr
  %blk_next = inttoptr i64 %blk_next_i to ptr
  store ptr %blk_next, ptr @g_loader_cur, align 8
  store ptr %blk_end, ptr @g_loader_end, align 8
  store atomic i64 0, ptr @g_loader_lock release, align 8
  ret ptr %blk
}

; =============================================================================
; Big-Endian / Little-Endian Readers
; =============================================================================

define internal i64 @read_u32_be(ptr %p) {
entry:
  %p0 = getelementptr i8, ptr %p, i64 0
  %p1 = getelementptr i8, ptr %p, i64 1
  %p2 = getelementptr i8, ptr %p, i64 2
  %p3 = getelementptr i8, ptr %p, i64 3
  %b0 = load i8, ptr %p0, align 1
  %b1 = load i8, ptr %p1, align 1
  %b2 = load i8, ptr %p2, align 1
  %b3 = load i8, ptr %p3, align 1
  %v0 = zext i8 %b0 to i64
  %v1 = zext i8 %b1 to i64
  %v2 = zext i8 %b2 to i64
  %v3 = zext i8 %b3 to i64
  %s0 = shl i64 %v0, 24
  %s1 = shl i64 %v1, 16
  %s2 = shl i64 %v2, 8
  %r0 = or i64 %s0, %s1
  %r1 = or i64 %r0, %s2
  %r2 = or i64 %r1, %v3
  ret i64 %r2
}

define internal i64 @read_i32_be(ptr %p) {
entry:
  %u = call i64 @read_u32_be(ptr %p)
  %t = trunc i64 %u to i32
  %s = sext i32 %t to i64
  ret i64 %s
}

define internal i64 @read_u16_be(ptr %p) {
entry:
  %p0 = getelementptr i8, ptr %p, i64 0
  %p1 = getelementptr i8, ptr %p, i64 1
  %b0 = load i8, ptr %p0, align 1
  %b1 = load i8, ptr %p1, align 1
  %v0 = zext i8 %b0 to i64
  %v1 = zext i8 %b1 to i64
  %s0 = shl i64 %v0, 8
  %r = or i64 %s0, %v1
  ret i64 %r
}

define internal i64 @read_u32_le(ptr %p) {
entry:
  %p0 = getelementptr i8, ptr %p, i64 0
  %p1 = getelementptr i8, ptr %p, i64 1
  %p2 = getelementptr i8, ptr %p, i64 2
  %p3 = getelementptr i8, ptr %p, i64 3
  %b0 = load i8, ptr %p0, align 1
  %b1 = load i8, ptr %p1, align 1
  %b2 = load i8, ptr %p2, align 1
  %b3 = load i8, ptr %p3, align 1
  %v0 = zext i8 %b0 to i64
  %v1 = zext i8 %b1 to i64
  %v2 = zext i8 %b2 to i64
  %v3 = zext i8 %b3 to i64
  %s1 = shl i64 %v1, 8
  %s2 = shl i64 %v2, 16
  %s3 = shl i64 %v3, 24
  %r0 = or i64 %v0, %s1
  %r1 = or i64 %r0, %s2
  %r2 = or i64 %r1, %s3
  ret i64 %r2
}

; =============================================================================
; BEAM Compact Term Operand Decoder (exported for interp.ll and jit)
;
; out_tag values:
;   0 = u (literal unsigned int)
;   1 = i (signed integer)
;   2 = a (atom index, 0 = NIL)
;   3 = x (X register)
;   4 = y (Y register)
;   5 = f (label index)
;   6 = h (character)
;  71 = extended list (out_val = element count; elements follow immediately)
;  72 = float register (out_val = fr index)
;  73 = alloc list (out_val = pair count; pairs of (type, val) follow)
;  74 = literal index (out_val = LitT index)
; Note: extended tag 5 (0x57 = typed register {tr, Reg, TypeIdx}) transparently
;       decodes Reg into (out_tag, out_val) and skips TypeIdx!
; =============================================================================

define i64 @beam_decode_compact_val(ptr %pp, i8 %first_byte, i64 %is_signed) {
entry:
  %fb = zext i8 %first_byte to i64
  %bit3 = and i64 %fb, 8
  %is_small = icmp eq i64 %bit3, 0
  br i1 %is_small, label %small4, label %chk_11

small4:
  %v4 = lshr i64 %fb, 4
  ret i64 %v4

chk_11:
  %bit4 = and i64 %fb, 16
  %is_11 = icmp eq i64 %bit4, 0
  br i1 %is_11, label %val11, label %multi_byte

val11:
  %p1 = load ptr, ptr %pp, align 8
  %b1 = load i8, ptr %p1, align 1
  %p1_next = getelementptr i8, ptr %p1, i64 1
  store ptr %p1_next, ptr %pp, align 8
  %hi = and i64 %fb, 224
  %hi_shl = shl i64 %hi, 3
  %lo = zext i8 %b1 to i64
  %v11 = or i64 %hi_shl, %lo
  ret i64 %v11

multi_byte:
  %len_bits = lshr i64 %fb, 5
  %is_nested = icmp eq i64 %len_bits, 7
  br i1 %is_nested, label %nested_len, label %direct_len

direct_len:
  %nbytes_d = add i64 %len_bits, 2
  br label %read_be

nested_len:
  %pn = load ptr, ptr %pp, align 8
  %bn = load i8, ptr %pn, align 1
  %pn_next = getelementptr i8, ptr %pn, i64 1
  store ptr %pn_next, ptr %pp, align 8
  %sub_len = call i64 @beam_decode_compact_val(ptr %pp, i8 %bn, i64 0)
  %nbytes_n = add i64 %sub_len, 9
  br label %read_be

read_be:
  %nbytes = phi i64 [ %nbytes_d, %direct_len ], [ %nbytes_n, %nested_len ]
  %p_start = load ptr, ptr %pp, align 8
  %first_b = load i8, ptr %p_start, align 1
  %fb_i = zext i8 %first_b to i64
  %neg_bit = and i64 %fb_i, 128
  %sig_nz = icmp ne i64 %is_signed, 0
  %neg_nz = icmp ne i64 %neg_bit, 0
  %do_sign = and i1 %sig_nz, %neg_nz
  %init_acc = select i1 %do_sign, i64 -1, i64 0
  br label %be_loop

be_loop:
  %i = phi i64 [ 0, %read_be ], [ %i_next, %be_body ]
  %acc = phi i64 [ %init_acc, %read_be ], [ %acc_next, %be_body ]
  %cmp = icmp slt i64 %i, %nbytes
  br i1 %cmp, label %be_body, label %be_done

be_body:
  %bp = getelementptr i8, ptr %p_start, i64 %i
  %bv = load i8, ptr %bp, align 1
  %bv64 = zext i8 %bv to i64
  %acc_shl = shl i64 %acc, 8
  %acc_next = or i64 %acc_shl, %bv64
  %i_next = add i64 %i, 1
  br label %be_loop

be_done:
  %p_end = getelementptr i8, ptr %p_start, i64 %nbytes
  store ptr %p_end, ptr %pp, align 8
  ret i64 %acc
}

; Convert big-endian two's-complement signed bytes [p_start .. p_start+nbytes)
; into a boxed POS_BIG(8) or NEG_BIG(12) Eterm in the loader arena.
define internal i64 @beam_decode_big_be(ptr %p_start, i64 %nbytes) {
entry:
  %buf = alloca [4096 x i8], align 1
  %b0 = load i8, ptr %p_start, align 1
  %b0_i = zext i8 %b0 to i64
  %neg_bit = and i64 %b0_i, 128
  %is_neg = icmp ne i64 %neg_bit, 0
  ; Clamp nbytes to 4096 for safety
  %nb_ok = icmp sle i64 %nbytes, 4096
  %nb = select i1 %nb_ok, i64 %nbytes, i64 4096
  br i1 %is_neg, label %neg_init, label %pos_copy

pos_copy:
  call void @xbeam_memcpy(ptr %buf, ptr %p_start, i64 %nb)
  br label %strip_lz

neg_init:
  %ni_start = sub i64 %nb, 1
  br label %neg_loop
neg_loop:
  %ni = phi i64 [ %ni_start, %neg_init ], [ %ni_prev, %neg_body ]
  %nc = phi i64 [ 1, %neg_init ], [ %nc_next, %neg_body ]
  %n_ge0 = icmp sge i64 %ni, 0
  br i1 %n_ge0, label %neg_body, label %strip_lz
neg_body:
  %sp = getelementptr i8, ptr %p_start, i64 %ni
  %sb = load i8, ptr %sp, align 1
  %sb64 = zext i8 %sb to i64
  %inv = xor i64 %sb64, 255
  %sum = add i64 %inv, %nc
  %out_b = trunc i64 %sum to i8
  %dp = getelementptr i8, ptr %buf, i64 %ni
  store i8 %out_b, ptr %dp, align 1
  %nc_next = lshr i64 %sum, 8
  %ni_prev = sub i64 %ni, 1
  br label %neg_loop

strip_lz:
  br label %lz_loop
lz_loop:
  %lzi = phi i64 [ 0, %strip_lz ], [ %lzi_n, %lz_step ]
  %lzc = icmp slt i64 %lzi, %nb
  br i1 %lzc, label %lz_chk, label %ret_zero
lz_chk:
  %lzp = getelementptr i8, ptr %buf, i64 %lzi
  %lzb = load i8, ptr %lzp, align 1
  %lz_is0 = icmp eq i8 %lzb, 0
  br i1 %lz_is0, label %lz_step, label %alloc_big
lz_step:
  %lzi_n = add i64 %lzi, 1
  br label %lz_loop

ret_zero:
  ret i64 15

alloc_big:
  %mag_len = sub i64 %nb, %lzi
  %nl0 = add i64 %mag_len, 7
  %nlimbs = lshr i64 %nl0, 3
  %words = add i64 %nlimbs, 1
  %bytes = shl i64 %words, 3
  %obj = call ptr @loader_alloc(i64 %bytes)
  call void @xbeam_memset(ptr %obj, i8 0, i64 %bytes)
  %sub = select i1 %is_neg, i64 12, i64 8
  %sh = shl i64 %nlimbs, 6
  %hdr = or i64 %sh, %sub
  store i64 %hdr, ptr %obj, align 8
  %limb_base = getelementptr i64, ptr %obj, i64 1
  ; Copy mag_len bytes reversed (BE -> LE) into limb_base
  br label %rev_loop
rev_loop:
  %ri = phi i64 [ 0, %alloc_big ], [ %ri_n, %rev_body ]
  %rcmp = icmp slt i64 %ri, %mag_len
  br i1 %rcmp, label %rev_body, label %rev_done
rev_body:
  %src_idx = sub i64 %nb, 1
  %src_idx2 = sub i64 %src_idx, %ri
  %rsp = getelementptr i8, ptr %buf, i64 %src_idx2
  %rb = load i8, ptr %rsp, align 1
  %rdp = getelementptr i8, ptr %limb_base, i64 %ri
  store i8 %rb, ptr %rdp, align 1
  %ri_n = add i64 %ri, 1
  br label %rev_loop
rev_done:
  %oi = ptrtoint ptr %obj to i64
  %ot = or i64 %oi, 2
  ret i64 %ot
}

define void @beam_decode_operand(ptr %pp, ptr %out_tag, ptr %out_val) {
entry:
  %p0 = load ptr, ptr %pp, align 8
  %b0 = load i8, ptr %p0, align 1
  %p1 = getelementptr i8, ptr %p0, i64 1
  store ptr %p1, ptr %pp, align 8
  %b0_i = zext i8 %b0 to i64
  %tag = and i64 %b0_i, 7
  %is_ext = icmp eq i64 %tag, 7
  br i1 %is_ext, label %ext_tag, label %basic_tag

basic_tag:
  %is_int_tag = icmp eq i64 %tag, 1
  %mb_bits = and i64 %b0_i, 24
  %is_mb = icmp eq i64 %mb_bits, 24
  %chk_big_int = and i1 %is_int_tag, %is_mb
  br i1 %chk_big_int, label %int_mb, label %basic_small

basic_small:
  %sig_i = zext i1 %is_int_tag to i64
  %val = call i64 @beam_decode_compact_val(ptr %pp, i8 %b0, i64 %sig_i)
  store i64 %tag, ptr %out_tag, align 8
  store i64 %val, ptr %out_val, align 8
  ret void

int_mb:
  %imb_lbits = lshr i64 %b0_i, 5
  %imb_nested = icmp eq i64 %imb_lbits, 7
  br i1 %imb_nested, label %imb_read_nested, label %imb_direct
imb_direct:
  %imb_nb_d = add i64 %imb_lbits, 2
  br label %imb_have_nb
imb_read_nested:
  %imb_pn = load ptr, ptr %pp, align 8
  %imb_bn = load i8, ptr %imb_pn, align 1
  %imb_pn1 = getelementptr i8, ptr %imb_pn, i64 1
  store ptr %imb_pn1, ptr %pp, align 8
  %imb_sub = call i64 @beam_decode_compact_val(ptr %pp, i8 %imb_bn, i64 0)
  %imb_nb_n = add i64 %imb_sub, 9
  br label %imb_have_nb
imb_have_nb:
  %imb_nb = phi i64 [ %imb_nb_d, %imb_direct ], [ %imb_nb_n, %imb_read_nested ]
  %imb_ps = load ptr, ptr %pp, align 8
  %imb_pe = getelementptr i8, ptr %imb_ps, i64 %imb_nb
  store ptr %imb_pe, ptr %pp, align 8
  %imb_gt8 = icmp sgt i64 %imb_nb, 8
  br i1 %imb_gt8, label %imb_make_big, label %imb_read_i64
imb_read_i64:
  %imb_fb = load i8, ptr %imb_ps, align 1
  %imb_fbi = zext i8 %imb_fb to i64
  %imb_negb = and i64 %imb_fbi, 128
  %imb_isneg = icmp ne i64 %imb_negb, 0
  %imb_init = select i1 %imb_isneg, i64 -1, i64 0
  br label %imb_i64_loop
imb_i64_loop:
  %imb_i = phi i64 [ 0, %imb_read_i64 ], [ %imb_in, %imb_i64_body ]
  %imb_acc = phi i64 [ %imb_init, %imb_read_i64 ], [ %imb_accn, %imb_i64_body ]
  %imb_c = icmp slt i64 %imb_i, %imb_nb
  br i1 %imb_c, label %imb_i64_body, label %imb_i64_done
imb_i64_body:
  %imb_bp = getelementptr i8, ptr %imb_ps, i64 %imb_i
  %imb_bv = load i8, ptr %imb_bp, align 1
  %imb_bv64 = zext i8 %imb_bv to i64
  %imb_sh = shl i64 %imb_acc, 8
  %imb_accn = or i64 %imb_sh, %imb_bv64
  %imb_in = add i64 %imb_i, 1
  br label %imb_i64_loop
imb_i64_done:
  ; Check if fits in signed 60-bit small int [-576460752303423488, 576460752303423487]
  %imb_ge = icmp sge i64 %imb_acc, -576460752303423488
  %imb_le = icmp sle i64 %imb_acc, 576460752303423487
  %imb_sm = and i1 %imb_ge, %imb_le
  br i1 %imb_sm, label %imb_ret_sm, label %imb_make_big
imb_ret_sm:
  store i64 1, ptr %out_tag, align 8
  store i64 %imb_acc, ptr %out_val, align 8
  ret void
imb_make_big:
  %imb_big = call i64 @beam_decode_big_be(ptr %imb_ps, i64 %imb_nb)
  store i64 75, ptr %out_tag, align 8
  store i64 %imb_big, ptr %out_val, align 8
  ret void

ext_tag:
  %sub = lshr i64 %b0_i, 4
  switch i64 %sub, label %ext_unknown [
    i64 1, label %ext_list
    i64 2, label %ext_fr
    i64 3, label %ext_alloc
    i64 4, label %ext_lit
    i64 5, label %ext_tr
  ]

ext_list:
  %pl = load ptr, ptr %pp, align 8
  %bl = load i8, ptr %pl, align 1
  %pl1 = getelementptr i8, ptr %pl, i64 1
  store ptr %pl1, ptr %pp, align 8
  %cnt_l = call i64 @beam_decode_compact_val(ptr %pp, i8 %bl, i64 0)
  store i64 71, ptr %out_tag, align 8
  store i64 %cnt_l, ptr %out_val, align 8
  ret void

ext_fr:
  %pfr = load ptr, ptr %pp, align 8
  %bfr = load i8, ptr %pfr, align 1
  %pfr1 = getelementptr i8, ptr %pfr, i64 1
  store ptr %pfr1, ptr %pp, align 8
  %fr_idx = call i64 @beam_decode_compact_val(ptr %pp, i8 %bfr, i64 0)
  store i64 72, ptr %out_tag, align 8
  store i64 %fr_idx, ptr %out_val, align 8
  ret void

ext_alloc:
  %pa = load ptr, ptr %pp, align 8
  %ba = load i8, ptr %pa, align 1
  %pa1 = getelementptr i8, ptr %pa, i64 1
  store ptr %pa1, ptr %pp, align 8
  %cnt_a = call i64 @beam_decode_compact_val(ptr %pp, i8 %ba, i64 0)
  store i64 73, ptr %out_tag, align 8
  store i64 %cnt_a, ptr %out_val, align 8
  ret void

ext_lit:
  %plit = load ptr, ptr %pp, align 8
  %blit = load i8, ptr %plit, align 1
  %plit1 = getelementptr i8, ptr %plit, i64 1
  store ptr %plit1, ptr %pp, align 8
  %lit_idx = call i64 @beam_decode_compact_val(ptr %pp, i8 %blit, i64 0)
  store i64 74, ptr %out_tag, align 8
  store i64 %lit_idx, ptr %out_val, align 8
  ret void

ext_tr:
  ; OTP 28 typed register: decode inner register, then skip compact type index
  call void @beam_decode_operand(ptr %pp, ptr %out_tag, ptr %out_val)
  %ptr_t = load ptr, ptr %pp, align 8
  %bt = load i8, ptr %ptr_t, align 1
  %ptr_t1 = getelementptr i8, ptr %ptr_t, i64 1
  store ptr %ptr_t1, ptr %pp, align 8
  %skip_ty = call i64 @beam_decode_compact_val(ptr %pp, i8 %bt, i64 0)
  ret void

ext_unknown:
  store i64 0, ptr %out_tag, align 8
  store i64 0, ptr %out_val, align 8
  ret void
}

; Skip one full BEAM operand (including all elements of extended list or alloc list)
define void @beam_skip_operand(ptr %pp) {
entry:
  %tag_slot = alloca i64, align 8
  %val_slot = alloca i64, align 8
  call void @beam_decode_operand(ptr %pp, ptr %tag_slot, ptr %val_slot)
  %tag = load i64, ptr %tag_slot, align 8
  %val = load i64, ptr %val_slot, align 8
  %is_list = icmp eq i64 %tag, 71
  br i1 %is_list, label %skip_list, label %chk_alloc

skip_list:
  br label %sl_loop
sl_loop:
  %li = phi i64 [ 0, %skip_list ], [ %li_next, %sl_body ]
  %lcmp = icmp slt i64 %li, %val
  br i1 %lcmp, label %sl_body, label %done
sl_body:
  call void @beam_skip_operand(ptr %pp)
  %li_next = add i64 %li, 1
  br label %sl_loop

chk_alloc:
  %is_alloc = icmp eq i64 %tag, 73
  br i1 %is_alloc, label %skip_alloc, label %done

skip_alloc:
  %pairs2 = shl i64 %val, 1
  br label %sa_loop
sa_loop:
  %ai = phi i64 [ 0, %skip_alloc ], [ %ai_next, %sa_body ]
  %acmp = icmp slt i64 %ai, %pairs2
  br i1 %acmp, label %sa_body, label %done
sa_body:
  call void @beam_skip_operand(ptr %pp)
  %ai_next = add i64 %ai, 1
  br label %sa_loop

done:
  ret void
}

; =============================================================================
; OTP 28 Opcode Arity Table (opcodes 0..184)
; =============================================================================

@g_opcode_arity = internal constant [185 x i8] [
  i8 0,  ;   0: invalid
  i8 1,  ;   1: label
  i8 3,  ;   2: func_info
  i8 0,  ;   3: int_code_end
  i8 2,  ;   4: call
  i8 3,  ;   5: call_last
  i8 2,  ;   6: call_only
  i8 2,  ;   7: call_ext
  i8 3,  ;   8: call_ext_last
  i8 2,  ;   9: bif0
  i8 4,  ;  10: bif1
  i8 5,  ;  11: bif2
  i8 2,  ;  12: allocate
  i8 3,  ;  13: allocate_heap
  i8 2,  ;  14: allocate_zero
  i8 3,  ;  15: allocate_heap_zero
  i8 2,  ;  16: test_heap
  i8 1,  ;  17: init
  i8 1,  ;  18: deallocate
  i8 0,  ;  19: return
  i8 0,  ;  20: send
  i8 0,  ;  21: remove_message
  i8 0,  ;  22: timeout
  i8 2,  ;  23: loop_rec
  i8 1,  ;  24: loop_rec_end
  i8 1,  ;  25: wait
  i8 2,  ;  26: wait_timeout
  i8 4,  ;  27: m_plus
  i8 4,  ;  28: m_minus
  i8 4,  ;  29: m_times
  i8 4,  ;  30: m_div
  i8 4,  ;  31: int_div
  i8 4,  ;  32: int_rem
  i8 4,  ;  33: int_band
  i8 4,  ;  34: int_bor
  i8 4,  ;  35: int_bxor
  i8 4,  ;  36: int_bsl
  i8 4,  ;  37: int_bsr
  i8 3,  ;  38: int_bnot
  i8 3,  ;  39: is_lt
  i8 3,  ;  40: is_ge
  i8 3,  ;  41: is_eq
  i8 3,  ;  42: is_ne
  i8 3,  ;  43: is_eq_exact
  i8 3,  ;  44: is_ne_exact
  i8 2,  ;  45: is_integer
  i8 2,  ;  46: is_float
  i8 2,  ;  47: is_number
  i8 2,  ;  48: is_atom
  i8 2,  ;  49: is_pid
  i8 2,  ;  50: is_reference
  i8 2,  ;  51: is_port
  i8 2,  ;  52: is_nil
  i8 2,  ;  53: is_binary
  i8 2,  ;  54: is_constant
  i8 2,  ;  55: is_list
  i8 2,  ;  56: is_nonempty_list
  i8 2,  ;  57: is_tuple
  i8 3,  ;  58: test_arity
  i8 3,  ;  59: select_val
  i8 3,  ;  60: select_tuple_arity
  i8 1,  ;  61: jump
  i8 2,  ;  62: catch
  i8 1,  ;  63: catch_end
  i8 2,  ;  64: move
  i8 3,  ;  65: get_list
  i8 3,  ;  66: get_tuple_element
  i8 3,  ;  67: set_tuple_element
  i8 3,  ;  68: put_string
  i8 3,  ;  69: put_list
  i8 2,  ;  70: put_tuple
  i8 1,  ;  71: put
  i8 1,  ;  72: badmatch
  i8 0,  ;  73: if_end
  i8 1,  ;  74: case_end
  i8 1,  ;  75: call_fun
  i8 3,  ;  76: make_fun
  i8 2,  ;  77: is_function
  i8 2,  ;  78: call_ext_only
  i8 2,  ;  79: bs_start_match
  i8 5,  ;  80: bs_get_integer
  i8 5,  ;  81: bs_get_float
  i8 5,  ;  82: bs_get_binary
  i8 4,  ;  83: bs_skip_bits
  i8 2,  ;  84: bs_test_tail
  i8 1,  ;  85: bs_save
  i8 1,  ;  86: bs_restore
  i8 2,  ;  87: bs_init
  i8 2,  ;  88: bs_final
  i8 5,  ;  89: bs_put_integer
  i8 5,  ;  90: bs_put_binary
  i8 5,  ;  91: bs_put_float
  i8 2,  ;  92: bs_put_string
  i8 1,  ;  93: bs_need_buf
  i8 0,  ;  94: fclearerror
  i8 1,  ;  95: fcheckerror
  i8 2,  ;  96: fmove
  i8 2,  ;  97: fconv
  i8 4,  ;  98: fadd
  i8 4,  ;  99: fsub
  i8 4,  ; 100: fmul
  i8 4,  ; 101: fdiv
  i8 3,  ; 102: fnegate
  i8 1,  ; 103: make_fun2
  i8 2,  ; 104: try
  i8 1,  ; 105: try_end
  i8 1,  ; 106: try_case
  i8 1,  ; 107: try_case_end
  i8 2,  ; 108: raise
  i8 6,  ; 109: bs_init2
  i8 3,  ; 110: bs_bits_to_bytes
  i8 5,  ; 111: bs_add
  i8 1,  ; 112: apply
  i8 2,  ; 113: apply_last
  i8 2,  ; 114: is_boolean
  i8 3,  ; 115: is_function2
  i8 5,  ; 116: bs_start_match2
  i8 7,  ; 117: bs_get_integer2
  i8 7,  ; 118: bs_get_float2
  i8 7,  ; 119: bs_get_binary2
  i8 5,  ; 120: bs_skip_bits2
  i8 3,  ; 121: bs_test_tail2
  i8 2,  ; 122: bs_save2
  i8 2,  ; 123: bs_restore2
  i8 5,  ; 124: gc_bif1
  i8 6,  ; 125: gc_bif2
  i8 2,  ; 126: bs_final2
  i8 2,  ; 127: bs_bits_to_bytes2
  i8 2,  ; 128: put_literal
  i8 2,  ; 129: is_bitstr
  i8 1,  ; 130: bs_context_to_binary
  i8 3,  ; 131: bs_test_unit
  i8 4,  ; 132: bs_match_string
  i8 0,  ; 133: bs_init_writable
  i8 8,  ; 134: bs_append
  i8 6,  ; 135: bs_private_append
  i8 2,  ; 136: trim
  i8 6,  ; 137: bs_init_bits
  i8 5,  ; 138: bs_get_utf8
  i8 4,  ; 139: bs_skip_utf8
  i8 5,  ; 140: bs_get_utf16
  i8 4,  ; 141: bs_skip_utf16
  i8 5,  ; 142: bs_get_utf32
  i8 4,  ; 143: bs_skip_utf32
  i8 3,  ; 144: bs_utf8_size
  i8 3,  ; 145: bs_put_utf8
  i8 3,  ; 146: bs_utf16_size
  i8 3,  ; 147: bs_put_utf16
  i8 3,  ; 148: bs_put_utf32
  i8 0,  ; 149: on_load
  i8 1,  ; 150: recv_mark
  i8 1,  ; 151: recv_set
  i8 7,  ; 152: gc_bif3
  i8 1,  ; 153: line
  i8 5,  ; 154: put_map_assoc
  i8 5,  ; 155: put_map_exact
  i8 2,  ; 156: is_map
  i8 3,  ; 157: has_map_fields
  i8 3,  ; 158: get_map_elements
  i8 4,  ; 159: is_tagged_tuple
  i8 0,  ; 160: build_stacktrace
  i8 0,  ; 161: raw_raise
  i8 2,  ; 162: get_hd
  i8 2,  ; 163: get_tl
  i8 2,  ; 164: put_tuple2
  i8 3,  ; 165: bs_get_tail
  i8 4,  ; 166: bs_start_match3
  i8 3,  ; 167: bs_get_position
  i8 2,  ; 168: bs_set_position
  i8 2,  ; 169: swap
  i8 4,  ; 170: bs_start_match4
  i8 3,  ; 171: make_fun3
  i8 1,  ; 172: init_yregs
  i8 2,  ; 173: recv_marker_bind
  i8 1,  ; 174: recv_marker_clear
  i8 1,  ; 175: recv_marker_reserve
  i8 1,  ; 176: recv_marker_use
  i8 6,  ; 177: bs_create_bin
  i8 3,  ; 178: call_fun2
  i8 0,  ; 179: nif_start
  i8 1,  ; 180: badrecord
  i8 5,  ; 181: update_record
  i8 3,  ; 182: bs_match
  i8 2,  ; 183: executable_line
  i8 4   ; 184: debug_line
]

; =============================================================================
; Pure LLVM IR RFC 1950/1951 Zlib/DEFLATE Inflate (for compressed LitT chunks)
; =============================================================================

%struct.BitReader = type { ptr, i64, i64, i64, i64 } ; src, len, byte_pos, bit_buf, bit_cnt
%struct.HuffTable = type { [16 x i32], [320 x i32] } ; count[16], symbol[320]

@g_cl_order = internal constant [19 x i32] [
  i32 16, i32 17, i32 18, i32 0, i32 8, i32 7, i32 9, i32 6, i32 10, i32 5,
  i32 11, i32 4, i32 12, i32 3, i32 13, i32 2, i32 14, i32 1, i32 15
]

@g_len_base = internal constant [29 x i32] [
  i32 3, i32 4, i32 5, i32 6, i32 7, i32 8, i32 9, i32 10,
  i32 11, i32 13, i32 15, i32 17, i32 19, i32 23, i32 27, i32 31,
  i32 35, i32 43, i32 51, i32 59, i32 67, i32 83, i32 99, i32 115,
  i32 131, i32 163, i32 195, i32 227, i32 258
]

@g_len_extra = internal constant [29 x i32] [
  i32 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 0, i32 0,
  i32 1, i32 1, i32 1, i32 1, i32 2, i32 2, i32 2, i32 2,
  i32 3, i32 3, i32 3, i32 3, i32 4, i32 4, i32 4, i32 4,
  i32 5, i32 5, i32 5, i32 5, i32 0
]

@g_dist_base = internal constant [30 x i32] [
  i32 1, i32 2, i32 3, i32 4, i32 5, i32 7, i32 9, i32 13,
  i32 17, i32 25, i32 33, i32 49, i32 65, i32 97, i32 129, i32 193,
  i32 257, i32 385, i32 513, i32 769, i32 1025, i32 1537, i32 2049, i32 3073,
  i32 4097, i32 6145, i32 8193, i32 12289, i32 16385, i32 24577
]

@g_dist_extra = internal constant [30 x i32] [
  i32 0, i32 0, i32 0, i32 0, i32 1, i32 1, i32 2, i32 2,
  i32 3, i32 3, i32 4, i32 4, i32 5, i32 5, i32 6, i32 6,
  i32 7, i32 7, i32 8, i32 8, i32 9, i32 9, i32 10, i32 10,
  i32 11, i32 11, i32 12, i32 12, i32 13, i32 13
]

define internal i64 @br_read_bits(ptr %br, i64 %n) {
entry:
  %src_p = getelementptr %struct.BitReader, ptr %br, i32 0, i32 0
  %len_p = getelementptr %struct.BitReader, ptr %br, i32 0, i32 1
  %pos_p = getelementptr %struct.BitReader, ptr %br, i32 0, i32 2
  %buf_p = getelementptr %struct.BitReader, ptr %br, i32 0, i32 3
  %cnt_p = getelementptr %struct.BitReader, ptr %br, i32 0, i32 4
  %src = load ptr, ptr %src_p, align 8
  %len = load i64, ptr %len_p, align 8
  br label %fill
fill:
  %cnt = load i64, ptr %cnt_p, align 8
  %need = icmp slt i64 %cnt, %n
  br i1 %need, label %load_byte, label %extract
load_byte:
  %pos = load i64, ptr %pos_p, align 8
  %eof = icmp sge i64 %pos, %len
  br i1 %eof, label %extract, label %do_load
do_load:
  %bp = getelementptr i8, ptr %src, i64 %pos
  %b = load i8, ptr %bp, align 1
  %b64 = zext i8 %b to i64
  %buf = load i64, ptr %buf_p, align 8
  %sh = shl i64 %b64, %cnt
  %nbuf = or i64 %buf, %sh
  store i64 %nbuf, ptr %buf_p, align 8
  %npos = add i64 %pos, 1
  store i64 %npos, ptr %pos_p, align 8
  %ncnt = add i64 %cnt, 8
  store i64 %ncnt, ptr %cnt_p, align 8
  br label %fill
extract:
  %fbuf = load i64, ptr %buf_p, align 8
  %fcnt = load i64, ptr %cnt_p, align 8
  %sh1 = shl i64 1, %n
  %mask = sub i64 %sh1, 1
  %val = and i64 %fbuf, %mask
  %rem_buf = lshr i64 %fbuf, %n
  %rem_cnt = sub i64 %fcnt, %n
  store i64 %rem_buf, ptr %buf_p, align 8
  store i64 %rem_cnt, ptr %cnt_p, align 8
  ret i64 %val
}

define internal void @huff_build(ptr %ht, ptr %lengths, i64 %n) {
entry:
  %offs = alloca [16 x i32], align 4
  br label %zero_cnt
zero_cnt:
  %zi = phi i64 [ 0, %entry ], [ %zi_n, %zero_cnt ]
  %zp = getelementptr %struct.HuffTable, ptr %ht, i32 0, i32 0, i64 %zi
  store i32 0, ptr %zp, align 4
  %zi_n = add i64 %zi, 1
  %zcmp = icmp slt i64 %zi_n, 16
  br i1 %zcmp, label %zero_cnt, label %cnt_loop

cnt_loop:
  %ci = phi i64 [ 0, %zero_cnt ], [ %ci_n, %cnt_next ]
  %ccmp = icmp slt i64 %ci, %n
  br i1 %ccmp, label %cnt_body, label %offs_init
cnt_body:
  %lp = getelementptr i32, ptr %lengths, i64 %ci
  %lv = load i32, ptr %lp, align 4
  %lv64 = sext i32 %lv to i64
  %cp = getelementptr %struct.HuffTable, ptr %ht, i32 0, i32 0, i64 %lv64
  %cv = load i32, ptr %cp, align 4
  %cv1 = add i32 %cv, 1
  store i32 %cv1, ptr %cp, align 4
  br label %cnt_next
cnt_next:
  %ci_n = add i64 %ci, 1
  br label %cnt_loop

offs_init:
  ; Zero count[0]
  %c0p = getelementptr %struct.HuffTable, ptr %ht, i32 0, i32 0, i64 0
  store i32 0, ptr %c0p, align 4
  %o1p = getelementptr [16 x i32], ptr %offs, i64 0, i64 1
  store i32 0, ptr %o1p, align 4
  br label %offs_loop
offs_loop:
  %oi = phi i64 [ 1, %offs_init ], [ %oi_n, %offs_loop ]
  %oi_n = add i64 %oi, 1
  %op_cur = getelementptr [16 x i32], ptr %offs, i64 0, i64 %oi
  %ov_cur = load i32, ptr %op_cur, align 4
  %cp_cur = getelementptr %struct.HuffTable, ptr %ht, i32 0, i32 0, i64 %oi
  %cnt_cur = load i32, ptr %cp_cur, align 4
  %sum = add i32 %ov_cur, %cnt_cur
  %op_next = getelementptr [16 x i32], ptr %offs, i64 0, i64 %oi_n
  store i32 %sum, ptr %op_next, align 4
  %ocmp = icmp slt i64 %oi_n, 15
  br i1 %ocmp, label %offs_loop, label %sym_loop

sym_loop:
  %si = phi i64 [ 0, %offs_loop ], [ %si_n, %sym_next ]
  %scmp = icmp slt i64 %si, %n
  br i1 %scmp, label %sym_body, label %done
sym_body:
  %slp = getelementptr i32, ptr %lengths, i64 %si
  %slv = load i32, ptr %slp, align 4
  %nz = icmp ne i32 %slv, 0
  br i1 %nz, label %put_sym, label %sym_next
put_sym:
  %slv64 = sext i32 %slv to i64
  %sop = getelementptr [16 x i32], ptr %offs, i64 0, i64 %slv64
  %sidx = load i32, ptr %sop, align 4
  %sidx1 = add i32 %sidx, 1
  store i32 %sidx1, ptr %sop, align 4
  %sidx64 = sext i32 %sidx to i64
  %sp = getelementptr %struct.HuffTable, ptr %ht, i32 0, i32 1, i64 %sidx64
  %si32 = trunc i64 %si to i32
  store i32 %si32, ptr %sp, align 4
  br label %sym_next
sym_next:
  %si_n = add i64 %si, 1
  br label %sym_loop
done:
  ret void
}

define internal i64 @huff_decode(ptr %br, ptr %ht) {
entry:
  br label %loop
loop:
  %len = phi i64 [ 1, %entry ], [ %len_n, %cont ]
  %code = phi i64 [ 0, %entry ], [ %code_n, %cont ]
  %first = phi i64 [ 0, %entry ], [ %first_n, %cont ]
  %index = phi i64 [ 0, %entry ], [ %index_n, %cont ]
  %bit = call i64 @br_read_bits(ptr %br, i64 1)
  %code_sh = shl i64 %code, 1
  %code_cur = or i64 %code_sh, %bit
  %cp = getelementptr %struct.HuffTable, ptr %ht, i32 0, i32 0, i64 %len
  %cnt32 = load i32, ptr %cp, align 4
  %cnt = sext i32 %cnt32 to i64
  %diff = sub i64 %code_cur, %first
  %in_range = icmp slt i64 %diff, %cnt
  br i1 %in_range, label %found, label %cont
found:
  %sidx = add i64 %index, %diff
  %sp = getelementptr %struct.HuffTable, ptr %ht, i32 0, i32 1, i64 %sidx
  %sym32 = load i32, ptr %sp, align 4
  %sym = sext i32 %sym32 to i64
  ret i64 %sym
cont:
  %index_n = add i64 %index, %cnt
  %first_a = add i64 %first, %cnt
  %first_n = shl i64 %first_a, 1
  %code_n = add i64 %code_cur, 0
  %len_n = add i64 %len, 1
  %ok = icmp sle i64 %len_n, 15
  br i1 %ok, label %loop, label %err
err:
  ret i64 -1
}

; Inflate zlib stream (RFC 1950 header + RFC 1951 DEFLATE) -> decompressed byte length (or -1)
define i64 @xbeam_zlib_inflate(ptr %src, i64 %src_len, ptr %dst, i64 %dst_cap) {
entry:
  %lt2 = icmp slt i64 %src_len, 2
  br i1 %lt2, label %fail, label %init
init:
  %br = alloca %struct.BitReader, align 8
  %lit_ht = alloca %struct.HuffTable, align 4
  %dist_ht = alloca %struct.HuffTable, align 4
  %cl_ht = alloca %struct.HuffTable, align 4
  %lens = alloca [320 x i32], align 4
  %cl_lens = alloca [19 x i32], align 4
  %out_pos = alloca i64, align 8
  store i64 0, ptr %out_pos, align 8

  ; Skip 2-byte zlib header
  %p_src = getelementptr %struct.BitReader, ptr %br, i32 0, i32 0
  %p_len = getelementptr %struct.BitReader, ptr %br, i32 0, i32 1
  %p_pos = getelementptr %struct.BitReader, ptr %br, i32 0, i32 2
  %p_buf = getelementptr %struct.BitReader, ptr %br, i32 0, i32 3
  %p_cnt = getelementptr %struct.BitReader, ptr %br, i32 0, i32 4
  store ptr %src, ptr %p_src, align 8
  store i64 %src_len, ptr %p_len, align 8
  store i64 2, ptr %p_pos, align 8
  store i64 0, ptr %p_buf, align 8
  store i64 0, ptr %p_cnt, align 8
  br label %block_loop

block_loop:
  %bfinal = call i64 @br_read_bits(ptr %br, i64 1)
  %btype = call i64 @br_read_bits(ptr %br, i64 2)
  switch i64 %btype, label %fail [
    i64 0, label %blk_stored
    i64 1, label %blk_fixed
    i64 2, label %blk_dynamic
  ]

blk_stored:
  ; Align to byte boundary
  store i64 0, ptr %p_buf, align 8
  store i64 0, ptr %p_cnt, align 8
  %spos = load i64, ptr %p_pos, align 8
  %sl0p = getelementptr i8, ptr %src, i64 %spos
  %sl0 = load i8, ptr %sl0p, align 1
  %spos1 = add i64 %spos, 1
  %sl1p = getelementptr i8, ptr %src, i64 %spos1
  %sl1 = load i8, ptr %sl1p, align 1
  %sl0_64 = zext i8 %sl0 to i64
  %sl1_64 = zext i8 %sl1 to i64
  %sl1_sh = shl i64 %sl1_64, 8
  %slen = or i64 %sl0_64, %sl1_sh
  %spos4 = add i64 %spos, 4
  %op_s = load i64, ptr %out_pos, align 8
  %dst_s = getelementptr i8, ptr %dst, i64 %op_s
  %src_s = getelementptr i8, ptr %src, i64 %spos4
  call void @xbeam_memcpy(ptr %dst_s, ptr %src_s, i64 %slen)
  %op_sn = add i64 %op_s, %slen
  store i64 %op_sn, ptr %out_pos, align 8
  %spos_n = add i64 %spos4, %slen
  store i64 %spos_n, ptr %p_pos, align 8
  br label %block_done

blk_fixed:
  br label %fix_l1
fix_l1:
  %fi1 = phi i64 [ 0, %blk_fixed ], [ %fi1_n, %fix_l1 ]
  %fp1 = getelementptr [320 x i32], ptr %lens, i64 0, i64 %fi1
  store i32 8, ptr %fp1, align 4
  %fi1_n = add i64 %fi1, 1
  %fc1 = icmp slt i64 %fi1_n, 144
  br i1 %fc1, label %fix_l1, label %fix_l2
fix_l2:
  %fi2 = phi i64 [ 144, %fix_l1 ], [ %fi2_n, %fix_l2 ]
  %fp2 = getelementptr [320 x i32], ptr %lens, i64 0, i64 %fi2
  store i32 9, ptr %fp2, align 4
  %fi2_n = add i64 %fi2, 1
  %fc2 = icmp slt i64 %fi2_n, 256
  br i1 %fc2, label %fix_l2, label %fix_l3
fix_l3:
  %fi3 = phi i64 [ 256, %fix_l2 ], [ %fi3_n, %fix_l3 ]
  %fp3 = getelementptr [320 x i32], ptr %lens, i64 0, i64 %fi3
  store i32 7, ptr %fp3, align 4
  %fi3_n = add i64 %fi3, 1
  %fc3 = icmp slt i64 %fi3_n, 280
  br i1 %fc3, label %fix_l3, label %fix_l4
fix_l4:
  %fi4 = phi i64 [ 280, %fix_l3 ], [ %fi4_n, %fix_l4 ]
  %fp4 = getelementptr [320 x i32], ptr %lens, i64 0, i64 %fi4
  store i32 8, ptr %fp4, align 4
  %fi4_n = add i64 %fi4, 1
  %fc4 = icmp slt i64 %fi4_n, 288
  br i1 %fc4, label %fix_l4, label %fix_build_lit
fix_build_lit:
  call void @huff_build(ptr %lit_ht, ptr %lens, i64 288)
  br label %fix_d
fix_d:
  %fd = phi i64 [ 0, %fix_build_lit ], [ %fd_n, %fix_d ]
  %fdp = getelementptr [320 x i32], ptr %lens, i64 0, i64 %fd
  store i32 5, ptr %fdp, align 4
  %fd_n = add i64 %fd, 1
  %fdc = icmp slt i64 %fd_n, 32
  br i1 %fdc, label %fix_d, label %fix_build_dist
fix_build_dist:
  call void @huff_build(ptr %dist_ht, ptr %lens, i64 32)
  br label %decode_symbols

blk_dynamic:
  %hlit_raw = call i64 @br_read_bits(ptr %br, i64 5)
  %hdist_raw = call i64 @br_read_bits(ptr %br, i64 5)
  %hclen_raw = call i64 @br_read_bits(ptr %br, i64 4)
  %hlit = add i64 %hlit_raw, 257
  %hdist = add i64 %hdist_raw, 1
  %hclen = add i64 %hclen_raw, 4
  ; Zero cl_lens[0..18]
  br label %cl_zero
cl_zero:
  %czi = phi i64 [ 0, %blk_dynamic ], [ %czi_n, %cl_zero ]
  %czp = getelementptr [19 x i32], ptr %cl_lens, i64 0, i64 %czi
  store i32 0, ptr %czp, align 4
  %czi_n = add i64 %czi, 1
  %czc = icmp slt i64 %czi_n, 19
  br i1 %czc, label %cl_zero, label %cl_read
cl_read:
  %cri = phi i64 [ 0, %cl_zero ], [ %cri_n, %cl_read_body ]
  %crc = icmp slt i64 %cri, %hclen
  br i1 %crc, label %cl_read_body, label %cl_build
cl_read_body:
  %clv = call i64 @br_read_bits(ptr %br, i64 3)
  %clv32 = trunc i64 %clv to i32
  %ordp = getelementptr [19 x i32], ptr @g_cl_order, i64 0, i64 %cri
  %ord32 = load i32, ptr %ordp, align 4
  %ord64 = sext i32 %ord32 to i64
  %clp = getelementptr [19 x i32], ptr %cl_lens, i64 0, i64 %ord64
  store i32 %clv32, ptr %clp, align 4
  %cri_n = add i64 %cri, 1
  br label %cl_read
cl_build:
  call void @huff_build(ptr %cl_ht, ptr %cl_lens, i64 19)
  %total_codes = add i64 %hlit, %hdist
  br label %dyn_loop
dyn_loop:
  %di = phi i64 [ 0, %cl_build ], [ %di_next, %dyn_cont ]
  %dcmp = icmp slt i64 %di, %total_codes
  br i1 %dcmp, label %dyn_body, label %dyn_build
dyn_body:
  %dsym = call i64 @huff_decode(ptr %br, ptr %cl_ht)
  %is_lit_cl = icmp slt i64 %dsym, 16
  br i1 %is_lit_cl, label %dyn_direct, label %dyn_rle
dyn_direct:
  %dsym32 = trunc i64 %dsym to i32
  %dlp = getelementptr [320 x i32], ptr %lens, i64 0, i64 %di
  store i32 %dsym32, ptr %dlp, align 4
  %di_d = add i64 %di, 1
  br label %dyn_cont
dyn_rle:
  %is_16 = icmp eq i64 %dsym, 16
  br i1 %is_16, label %rle_16, label %chk_17
rle_16:
  %r16_ex = call i64 @br_read_bits(ptr %br, i64 2)
  %r16_cnt = add i64 %r16_ex, 3
  %prev_i = sub i64 %di, 1
  %prev_p = getelementptr [320 x i32], ptr %lens, i64 0, i64 %prev_i
  %r16_val = load i32, ptr %prev_p, align 4
  br label %rle_fill
chk_17:
  %is_17 = icmp eq i64 %dsym, 17
  br i1 %is_17, label %rle_17, label %rle_18
rle_17:
  %r17_ex = call i64 @br_read_bits(ptr %br, i64 3)
  %r17_cnt = add i64 %r17_ex, 3
  br label %rle_fill
rle_18:
  %r18_ex = call i64 @br_read_bits(ptr %br, i64 7)
  %r18_cnt = add i64 %r18_ex, 11
  br label %rle_fill
rle_fill:
  %rf_cnt = phi i64 [ %r16_cnt, %rle_16 ], [ %r17_cnt, %rle_17 ], [ %r18_cnt, %rle_18 ]
  %rf_val = phi i32 [ %r16_val, %rle_16 ], [ 0, %rle_17 ], [ 0, %rle_18 ]
  br label %rf_loop
rf_loop:
  %rfi = phi i64 [ 0, %rle_fill ], [ %rfi_n, %rf_loop ]
  %rf_idx = add i64 %di, %rfi
  %rfp = getelementptr [320 x i32], ptr %lens, i64 0, i64 %rf_idx
  store i32 %rf_val, ptr %rfp, align 4
  %rfi_n = add i64 %rfi, 1
  %rfc = icmp slt i64 %rfi_n, %rf_cnt
  br i1 %rfc, label %rf_loop, label %rf_done
rf_done:
  %di_r = add i64 %di, %rf_cnt
  br label %dyn_cont
dyn_cont:
  %di_next = phi i64 [ %di_d, %dyn_direct ], [ %di_r, %rf_done ]
  br label %dyn_loop
dyn_build:
  call void @huff_build(ptr %lit_ht, ptr %lens, i64 %hlit)
  %dist_lens_p = getelementptr [320 x i32], ptr %lens, i64 0, i64 %hlit
  call void @huff_build(ptr %dist_ht, ptr %dist_lens_p, i64 %hdist)
  br label %decode_symbols

decode_symbols:
  %sym = call i64 @huff_decode(ptr %br, ptr %lit_ht)
  %is_lit = icmp slt i64 %sym, 256
  br i1 %is_lit, label %emit_lit, label %chk_eob
emit_lit:
  %op_l = load i64, ptr %out_pos, align 8
  %dp_l = getelementptr i8, ptr %dst, i64 %op_l
  %sym8 = trunc i64 %sym to i8
  store i8 %sym8, ptr %dp_l, align 1
  %op_ln = add i64 %op_l, 1
  store i64 %op_ln, ptr %out_pos, align 8
  br label %decode_symbols
chk_eob:
  %is_eob = icmp eq i64 %sym, 256
  br i1 %is_eob, label %block_done, label %lz_match
lz_match:
  %lidx = sub i64 %sym, 257
  %lbp = getelementptr [29 x i32], ptr @g_len_base, i64 0, i64 %lidx
  %lep = getelementptr [29 x i32], ptr @g_len_extra, i64 0, i64 %lidx
  %lb32 = load i32, ptr %lbp, align 4
  %le32 = load i32, ptr %lep, align 4
  %lb = sext i32 %lb32 to i64
  %le = sext i32 %le32 to i64
  %lex = call i64 @br_read_bits(ptr %br, i64 %le)
  %mlen = add i64 %lb, %lex

  %dsym2 = call i64 @huff_decode(ptr %br, ptr %dist_ht)
  %dbp = getelementptr [30 x i32], ptr @g_dist_base, i64 0, i64 %dsym2
  %dep = getelementptr [30 x i32], ptr @g_dist_extra, i64 0, i64 %dsym2
  %db32 = load i32, ptr %dbp, align 4
  %de32 = load i32, ptr %dep, align 4
  %db = sext i32 %db32 to i64
  %de = sext i32 %de32 to i64
  %dex = call i64 @br_read_bits(ptr %br, i64 %de)
  %dist = add i64 %db, %dex

  %op_m = load i64, ptr %out_pos, align 8
  br label %lz_copy
lz_copy:
  %lzi = phi i64 [ 0, %lz_match ], [ %lzi_n, %lz_copy ]
  %dst_idx = add i64 %op_m, %lzi
  %src_idx = sub i64 %dst_idx, %dist
  %lz_sp = getelementptr i8, ptr %dst, i64 %src_idx
  %lz_b = load i8, ptr %lz_sp, align 1
  %lz_dp = getelementptr i8, ptr %dst, i64 %dst_idx
  store i8 %lz_b, ptr %lz_dp, align 1
  %lzi_n = add i64 %lzi, 1
  %lzc = icmp slt i64 %lzi_n, %mlen
  br i1 %lzc, label %lz_copy, label %lz_done
lz_done:
  %op_mn = add i64 %op_m, %mlen
  store i64 %op_mn, ptr %out_pos, align 8
  br label %decode_symbols

block_done:
  %is_final = icmp ne i64 %bfinal, 0
  br i1 %is_final, label %ret_ok, label %block_loop

ret_ok:
  %final_len = load i64, ptr %out_pos, align 8
  ret i64 %final_len

fail:
  ret i64 -1
}

; =============================================================================
; External Term Format (ETF) Decoder (for LitT literals)
; =============================================================================

define internal i1 @etf_has(ptr %p, i64 %end_i, i64 %need) {
entry:
  %unb = icmp eq i64 %end_i, 0
  br i1 %unb, label %ok, label %chk
chk:
  %pi = ptrtoint ptr %p to i64
  %in_rng = icmp ule i64 %pi, %end_i
  br i1 %in_rng, label %chk_rem, label %no
chk_rem:
  %rem = sub i64 %end_i, %pi
  %fits = icmp uge i64 %rem, %need
  ret i1 %fits
ok:
  ret i1 true
no:
  ret i1 false
}

define internal i64 @etf_decode_term(ptr %pp, i64 %end_i) {
entry:
  %p0 = load ptr, ptr %pp, align 8
  %ok0 = call i1 @etf_has(ptr %p0, i64 %end_i, i64 1)
  br i1 %ok0, label %read_tag, label %etf_bad
read_tag:
  %tag8 = load i8, ptr %p0, align 1
  %p1 = getelementptr i8, ptr %p0, i64 1
  store ptr %p1, ptr %pp, align 8
  %tag = zext i8 %tag8 to i64
  switch i64 %tag, label %etf_bad [
    i64 97,  label %etf_small_int
    i64 98,  label %etf_int32
    i64 70,  label %etf_float
    i64 100, label %etf_atom16
    i64 118, label %etf_atom16
    i64 119, label %etf_atom8
    i64 115, label %etf_atom8
    i64 104, label %etf_small_tuple
    i64 105, label %etf_large_tuple
    i64 106, label %etf_nil
    i64 107, label %etf_string
    i64 108, label %etf_list
    i64 109, label %etf_binary
    i64 77,  label %etf_bit_binary
    i64 116, label %etf_map
    i64 110, label %etf_small_big
    i64 111, label %etf_large_big
    i64 113, label %etf_export
    i64 88,  label %etf_new_pid
    i64 103, label %etf_old_pid
    i64 90,  label %etf_newer_ref
  ]

etf_bad:
  ret i64 0

etf_new_pid:
  ; NEW_PID_EXT (88): NodeAtom, ID(u32 BE), Serial(u32 BE), Creation(u32 BE)
  %np_node = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %np_nok = icmp ne i64 %np_node, 0
  br i1 %np_nok, label %np_read, label %etf_bad
np_read:
  %np_p = load ptr, ptr %pp, align 8
  %np_ok = call i1 @etf_has(ptr %np_p, i64 %end_i, i64 12)
  br i1 %np_ok, label %np_go, label %etf_bad
np_go:
  %np_id = call i64 @read_u32_be(ptr %np_p)
  %np_end = getelementptr i8, ptr %np_p, i64 12
  store ptr %np_end, ptr %pp, align 8
  %np_sh = shl i64 %np_id, 4
  %np_pid = or i64 %np_sh, 3
  ret i64 %np_pid

etf_old_pid:
  ; PID_EXT (103): NodeAtom, ID(u32 BE), Serial(u32 BE), Creation(u8)
  %op_node = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %op_nok = icmp ne i64 %op_node, 0
  br i1 %op_nok, label %op_read, label %etf_bad
op_read:
  %op_p = load ptr, ptr %pp, align 8
  %op_ok = call i1 @etf_has(ptr %op_p, i64 %end_i, i64 9)
  br i1 %op_ok, label %op_go, label %etf_bad
op_go:
  %op_id = call i64 @read_u32_be(ptr %op_p)
  %op_end = getelementptr i8, ptr %op_p, i64 9
  store ptr %op_end, ptr %pp, align 8
  %op_sh = shl i64 %op_id, 4
  %op_pid = or i64 %op_sh, 3
  ret i64 %op_pid

etf_newer_ref:
  ; NEWER_REFERENCE_EXT (90): Len(u16 BE), NodeAtom, Creation(u32 BE), Len*4 ID bytes
  %nr_p0 = load ptr, ptr %pp, align 8
  %nr_ok0 = call i1 @etf_has(ptr %nr_p0, i64 %end_i, i64 2)
  br i1 %nr_ok0, label %nr_len_step, label %etf_bad
nr_len_step:
  %nr_len = call i64 @read_u16_be(ptr %nr_p0)
  %nr_p1 = getelementptr i8, ptr %nr_p0, i64 2
  store ptr %nr_p1, ptr %pp, align 8
  %nr_node = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %nr_nok = icmp ne i64 %nr_node, 0
  br i1 %nr_nok, label %nr_body, label %etf_bad
nr_body:
  %nr_id_bytes = shl i64 %nr_len, 2
  %nr_need = add i64 %nr_id_bytes, 4
  %nr_p2 = load ptr, ptr %pp, align 8
  %nr_ok2 = call i1 @etf_has(ptr %nr_p2, i64 %end_i, i64 %nr_need)
  br i1 %nr_ok2, label %nr_go, label %etf_bad
nr_go:
  %nr_end = getelementptr i8, ptr %nr_p2, i64 %nr_need
  store ptr %nr_end, ptr %pp, align 8
  %nr_has1 = icmp sge i64 %nr_len, 1
  br i1 %nr_has1, label %nr_r0, label %nr_z0
nr_r0:
  %nr_id0p = getelementptr i8, ptr %nr_p2, i64 4
  %nr_id0 = call i64 @read_u32_be(ptr %nr_id0p)
  %nr_has2 = icmp sge i64 %nr_len, 2
  br i1 %nr_has2, label %nr_r1, label %nr_fin0
nr_r1:
  %nr_id1p = getelementptr i8, ptr %nr_p2, i64 8
  %nr_id1 = call i64 @read_u32_be(ptr %nr_id1p)
  %nr_id1_sh = shl i64 %nr_id1, 18
  %nr_comb = or i64 %nr_id0, %nr_id1_sh
  br label %nr_fin
nr_fin0:
  br label %nr_fin
nr_z0:
  br label %nr_fin
nr_fin:
  %nr_val = phi i64 [ %nr_comb, %nr_r1 ], [ %nr_id0, %nr_fin0 ], [ 1, %nr_z0 ]
  %nr_sh = shl i64 %nr_val, 6
  %nr_ref = or i64 %nr_sh, 43
  ret i64 %nr_ref

etf_export:
  ; EXPORT_EXT (113): ModAtom, FunAtom, ArityInt -> 4-word lazy export fun
  %ex_m = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %ex_mok = icmp ne i64 %ex_m, 0
  br i1 %ex_mok, label %ex_f_step, label %etf_bad
ex_f_step:
  %ex_f = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %ex_fok = icmp ne i64 %ex_f, 0
  br i1 %ex_fok, label %ex_a_step, label %etf_bad
ex_a_step:
  %ex_at = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %ex_aok = icmp ne i64 %ex_at, 0
  br i1 %ex_aok, label %ex_build, label %etf_bad
ex_build:
  %ex_ar = ashr i64 %ex_at, 4
  %ex_obj = call ptr @loader_alloc(i64 32)
  store i64 212, ptr %ex_obj, align 8 ; (3<<6)|20 = 212 (SUBTAG_FUN)
  %ex_meta = or i64 %ex_ar, -9223372036854775808 ; bit 63 = export fun
  %ex_p1 = getelementptr i64, ptr %ex_obj, i64 1
  %ex_p2 = getelementptr i64, ptr %ex_obj, i64 2
  %ex_p3 = getelementptr i64, ptr %ex_obj, i64 3
  store i64 %ex_meta, ptr %ex_p1, align 8
  store i64 %ex_m, ptr %ex_p2, align 8
  store i64 %ex_f, ptr %ex_p3, align 8
  %ex_i = ptrtoint ptr %ex_obj to i64
  %ex_t = or i64 %ex_i, 2
  ret i64 %ex_t

etf_nil:
  ret i64 59

etf_small_int:
  %si_p = load ptr, ptr %pp, align 8
  %si_ok = call i1 @etf_has(ptr %si_p, i64 %end_i, i64 1)
  br i1 %si_ok, label %si_go, label %etf_bad
si_go:
  %si_b = load i8, ptr %si_p, align 1
  %si_n = getelementptr i8, ptr %si_p, i64 1
  store ptr %si_n, ptr %pp, align 8
  %si_v = zext i8 %si_b to i64
  %si_shl = shl i64 %si_v, 4
  %si_t = or i64 %si_shl, 15
  ret i64 %si_t

etf_int32:
  %i32_p = load ptr, ptr %pp, align 8
  %i32_ok = call i1 @etf_has(ptr %i32_p, i64 %end_i, i64 4)
  br i1 %i32_ok, label %i32_go, label %etf_bad
i32_go:
  %i32_v = call i64 @read_i32_be(ptr %i32_p)
  %i32_n = getelementptr i8, ptr %i32_p, i64 4
  store ptr %i32_n, ptr %pp, align 8
  %i32_shl = shl i64 %i32_v, 4
  %i32_t = or i64 %i32_shl, 15
  ret i64 %i32_t

etf_float:
  %fp = load ptr, ptr %pp, align 8
  %f_ok = call i1 @etf_has(ptr %fp, i64 %end_i, i64 8)
  br i1 %f_ok, label %f_go, label %etf_bad
f_go:
  %fhi = call i64 @read_u32_be(ptr %fp)
  %fp4 = getelementptr i8, ptr %fp, i64 4
  %flo = call i64 @read_u32_be(ptr %fp4)
  %fp8 = getelementptr i8, ptr %fp, i64 8
  store ptr %fp8, ptr %pp, align 8
  %fhi_sh = shl i64 %fhi, 32
  %fbits = or i64 %fhi_sh, %flo
  %fobj = call ptr @loader_alloc(i64 16)
  store i64 88, ptr %fobj, align 8
  %fvp = getelementptr i64, ptr %fobj, i64 1
  store i64 %fbits, ptr %fvp, align 8
  %fi = ptrtoint ptr %fobj to i64
  %ft = or i64 %fi, 2
  ret i64 %ft

etf_atom16:
  %a16_p = load ptr, ptr %pp, align 8
  %a16_ok0 = call i1 @etf_has(ptr %a16_p, i64 %end_i, i64 2)
  br i1 %a16_ok0, label %a16_len_step, label %etf_bad
a16_len_step:
  %a16_len = call i64 @read_u16_be(ptr %a16_p)
  %a16_str = getelementptr i8, ptr %a16_p, i64 2
  %a16_ok1 = call i1 @etf_has(ptr %a16_str, i64 %end_i, i64 %a16_len)
  br i1 %a16_ok1, label %a16_go, label %etf_bad
a16_go:
  %a16_end = getelementptr i8, ptr %a16_str, i64 %a16_len
  store ptr %a16_end, ptr %pp, align 8
  %a16_t = call i64 @atom_intern(ptr %a16_str, i64 %a16_len)
  ret i64 %a16_t

etf_atom8:
  %a8_p = load ptr, ptr %pp, align 8
  %a8_ok0 = call i1 @etf_has(ptr %a8_p, i64 %end_i, i64 1)
  br i1 %a8_ok0, label %a8_len_step, label %etf_bad
a8_len_step:
  %a8_lb = load i8, ptr %a8_p, align 1
  %a8_len = zext i8 %a8_lb to i64
  %a8_str = getelementptr i8, ptr %a8_p, i64 1
  %a8_ok1 = call i1 @etf_has(ptr %a8_str, i64 %end_i, i64 %a8_len)
  br i1 %a8_ok1, label %a8_go, label %etf_bad
a8_go:
  %a8_end = getelementptr i8, ptr %a8_str, i64 %a8_len
  store ptr %a8_end, ptr %pp, align 8
  %a8_t = call i64 @atom_intern(ptr %a8_str, i64 %a8_len)
  ret i64 %a8_t

etf_small_tuple:
  %st_p = load ptr, ptr %pp, align 8
  %st_ok = call i1 @etf_has(ptr %st_p, i64 %end_i, i64 1)
  br i1 %st_ok, label %st_go, label %etf_bad
st_go:
  %st_ab = load i8, ptr %st_p, align 1
  %st_arity = zext i8 %st_ab to i64
  %st_n = getelementptr i8, ptr %st_p, i64 1
  store ptr %st_n, ptr %pp, align 8
  br label %etf_tuple_common

etf_large_tuple:
  %lt_p = load ptr, ptr %pp, align 8
  %lt_ok = call i1 @etf_has(ptr %lt_p, i64 %end_i, i64 4)
  br i1 %lt_ok, label %lt_go, label %etf_bad
lt_go:
  %lt_arity = call i64 @read_u32_be(ptr %lt_p)
  %lt_n = getelementptr i8, ptr %lt_p, i64 4
  store ptr %lt_n, ptr %pp, align 8
  br label %etf_tuple_common

etf_tuple_common:
  %tarity = phi i64 [ %st_arity, %st_go ], [ %lt_arity, %lt_go ]
  %tp_cur = load ptr, ptr %pp, align 8
  %t_ok = call i1 @etf_has(ptr %tp_cur, i64 %end_i, i64 %tarity)
  br i1 %t_ok, label %etf_tup_alloc, label %etf_bad
etf_tup_alloc:
  %twords = add i64 %tarity, 1
  %tbytes = shl i64 %twords, 3
  %tobj = call ptr @loader_alloc(i64 %tbytes)
  %thdr = shl i64 %tarity, 6
  store i64 %thdr, ptr %tobj, align 8
  br label %etf_tup_loop
etf_tup_loop:
  %ti = phi i64 [ 1, %etf_tup_alloc ], [ %ti_n, %etf_tup_store ]
  %tcmp = icmp sle i64 %ti, %tarity
  br i1 %tcmp, label %etf_tup_body, label %etf_tup_done
etf_tup_body:
  %ev = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %ev_ok = icmp ne i64 %ev, 0
  br i1 %ev_ok, label %etf_tup_store, label %etf_bad
etf_tup_store:
  %ep = getelementptr i64, ptr %tobj, i64 %ti
  store i64 %ev, ptr %ep, align 8
  %ti_n = add i64 %ti, 1
  br label %etf_tup_loop
etf_tup_done:
  %ti_addr = ptrtoint ptr %tobj to i64
  %tt = or i64 %ti_addr, 2
  ret i64 %tt

etf_string:
  %sp = load ptr, ptr %pp, align 8
  %s_ok0 = call i1 @etf_has(ptr %sp, i64 %end_i, i64 2)
  br i1 %s_ok0, label %s_len_step, label %etf_bad
s_len_step:
  %slen = call i64 @read_u16_be(ptr %sp)
  %sdata = getelementptr i8, ptr %sp, i64 2
  %s_ok1 = call i1 @etf_has(ptr %sdata, i64 %end_i, i64 %slen)
  br i1 %s_ok1, label %s_go, label %etf_bad
s_go:
  %send = getelementptr i8, ptr %sdata, i64 %slen
  store ptr %send, ptr %pp, align 8
  %s_empty = icmp eq i64 %slen, 0
  br i1 %s_empty, label %etf_nil, label %str_build
str_build:
  %cells_bytes = shl i64 %slen, 4
  %cells = call ptr @loader_alloc(i64 %cells_bytes)
  br label %str_loop
str_loop:
  %sti = phi i64 [ 0, %str_build ], [ %sti_n, %str_body ]
  %scmp = icmp slt i64 %sti, %slen
  br i1 %scmp, label %str_body, label %str_done
str_body:
  %chp = getelementptr i8, ptr %sdata, i64 %sti
  %ch8 = load i8, ptr %chp, align 1
  %ch64 = zext i8 %ch8 to i64
  %ch_sh = shl i64 %ch64, 4
  %ch_t = or i64 %ch_sh, 15
  %cidx = shl i64 %sti, 1
  %cp_hd = getelementptr i64, ptr %cells, i64 %cidx
  store i64 %ch_t, ptr %cp_hd, align 8
  %sti_n = add i64 %sti, 1
  %is_last = icmp eq i64 %sti_n, %slen
  %next_cidx = shl i64 %sti_n, 1
  %next_cp = getelementptr i64, ptr %cells, i64 %next_cidx
  %next_ci = ptrtoint ptr %next_cp to i64
  %next_lt = or i64 %next_ci, 1
  %tl_val = select i1 %is_last, i64 59, i64 %next_lt
  %cidx_tl = add i64 %cidx, 1
  %cp_tl = getelementptr i64, ptr %cells, i64 %cidx_tl
  store i64 %tl_val, ptr %cp_tl, align 8
  br label %str_loop
str_done:
  %c0_i = ptrtoint ptr %cells to i64
  %s_res = or i64 %c0_i, 1
  ret i64 %s_res

etf_list:
  %lp = load ptr, ptr %pp, align 8
  %l_ok0 = call i1 @etf_has(ptr %lp, i64 %end_i, i64 4)
  br i1 %l_ok0, label %l_len_step, label %etf_bad
l_len_step:
  %llen = call i64 @read_u32_be(ptr %lp)
  %lp4 = getelementptr i8, ptr %lp, i64 4
  %l_ok1 = call i1 @etf_has(ptr %lp4, i64 %end_i, i64 %llen)
  br i1 %l_ok1, label %l_go, label %etf_bad
l_go:
  store ptr %lp4, ptr %pp, align 8
  %lcells_bytes = shl i64 %llen, 4
  %lcells = call ptr @loader_alloc(i64 %lcells_bytes)
  br label %l_loop
l_loop:
  %li = phi i64 [ 0, %l_go ], [ %li_n, %l_store ], [ %li_n, %l_link ]
  %lcmp = icmp slt i64 %li, %llen
  br i1 %lcmp, label %l_body, label %l_tail
l_body:
  %lv = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %lv_ok = icmp ne i64 %lv, 0
  br i1 %lv_ok, label %l_store, label %etf_bad
l_store:
  %lcidx = shl i64 %li, 1
  %lcp = getelementptr i64, ptr %lcells, i64 %lcidx
  store i64 %lv, ptr %lcp, align 8
  %li_n = add i64 %li, 1
  %l_has_next = icmp slt i64 %li_n, %llen
  br i1 %l_has_next, label %l_link, label %l_loop
l_link:
  %lnext_idx = shl i64 %li_n, 1
  %lnext_p = getelementptr i64, ptr %lcells, i64 %lnext_idx
  %lnext_i = ptrtoint ptr %lnext_p to i64
  %lnext_t = or i64 %lnext_i, 1
  %ltl_idx = add i64 %lcidx, 1
  %ltl_p = getelementptr i64, ptr %lcells, i64 %ltl_idx
  store i64 %lnext_t, ptr %ltl_p, align 8
  br label %l_loop
l_tail:
  %tail_v = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %tv_ok = icmp ne i64 %tail_v, 0
  br i1 %tv_ok, label %l_tail_ok, label %etf_bad
l_tail_ok:
  %l_empty = icmp eq i64 %llen, 0
  br i1 %l_empty, label %ret_tail, label %set_tail
ret_tail:
  ret i64 %tail_v
set_tail:
  %last_i = sub i64 %llen, 1
  %last_c = shl i64 %last_i, 1
  %last_tl = add i64 %last_c, 1
  %last_tl_p = getelementptr i64, ptr %lcells, i64 %last_tl
  store i64 %tail_v, ptr %last_tl_p, align 8
  %lc0_i = ptrtoint ptr %lcells to i64
  %l_res = or i64 %lc0_i, 1
  ret i64 %l_res

etf_binary:
  %bp = load ptr, ptr %pp, align 8
  %b_ok0 = call i1 @etf_has(ptr %bp, i64 %end_i, i64 4)
  br i1 %b_ok0, label %b_len_step, label %etf_bad
b_len_step:
  %blen = call i64 @read_u32_be(ptr %bp)
  %bdata = getelementptr i8, ptr %bp, i64 4
  %b_ok1 = call i1 @etf_has(ptr %bdata, i64 %end_i, i64 %blen)
  br i1 %b_ok1, label %b_go, label %etf_bad
b_go:
  %bend = getelementptr i8, ptr %bdata, i64 %blen
  store ptr %bend, ptr %pp, align 8
  %bwd0 = add i64 %blen, 7
  %bwd = lshr i64 %bwd0, 3
  %barity = add i64 %bwd, 1
  %btot = add i64 %barity, 1
  %bbytes = shl i64 %btot, 3
  %bobj = call ptr @loader_alloc(i64 %bbytes)
  %bshl = shl i64 %barity, 6
  %bhdr = or i64 %bshl, 32
  store i64 %bhdr, ptr %bobj, align 8
  %bbits = shl i64 %blen, 3
  %bbp = getelementptr i64, ptr %bobj, i64 1
  store i64 %bbits, ptr %bbp, align 8
  %bdst = getelementptr i64, ptr %bobj, i64 2
  call void @xbeam_memcpy(ptr %bdst, ptr %bdata, i64 %blen)
  %bi = ptrtoint ptr %bobj to i64
  %bt = or i64 %bi, 2
  ret i64 %bt

etf_bit_binary:
  ; BIT_BINARY_EXT (77): u32 Len, u8 LastBits (1..8), Data[Len]
  %bb_p = load ptr, ptr %pp, align 8
  %bb_ok0 = call i1 @etf_has(ptr %bb_p, i64 %end_i, i64 5)
  br i1 %bb_ok0, label %bb_len_step, label %etf_bad
bb_len_step:
  %bb_len = call i64 @read_u32_be(ptr %bb_p)
  %bb_lbp = getelementptr i8, ptr %bb_p, i64 4
  %bb_lb8 = load i8, ptr %bb_lbp, align 1
  %bb_lb = zext i8 %bb_lb8 to i64
  %bb_data = getelementptr i8, ptr %bb_p, i64 5
  %bb_ok1 = call i1 @etf_has(ptr %bb_data, i64 %end_i, i64 %bb_len)
  br i1 %bb_ok1, label %bb_go, label %etf_bad
bb_go:
  %bb_end = getelementptr i8, ptr %bb_data, i64 %bb_len
  store ptr %bb_end, ptr %pp, align 8
  %bb_wd0 = add i64 %bb_len, 7
  %bb_wd = lshr i64 %bb_wd0, 3
  %bb_ar = add i64 %bb_wd, 1
  %bb_tot = add i64 %bb_ar, 1
  %bb_bytes = shl i64 %bb_tot, 3
  %bb_obj = call ptr @loader_alloc(i64 %bb_bytes)
  %bb_shl = shl i64 %bb_ar, 6
  %bb_hdr = or i64 %bb_shl, 32
  store i64 %bb_hdr, ptr %bb_obj, align 8
  %bb_pos = icmp sgt i64 %bb_len, 0
  %bb_lm1 = sub i64 %bb_len, 1
  %bb_hi = shl i64 %bb_lm1, 3
  %bb_totb0 = add i64 %bb_hi, %bb_lb
  %bb_totb = select i1 %bb_pos, i64 %bb_totb0, i64 0
  %bb_bp = getelementptr i64, ptr %bb_obj, i64 1
  store i64 %bb_totb, ptr %bb_bp, align 8
  %bb_dst = getelementptr i64, ptr %bb_obj, i64 2
  call void @xbeam_memcpy(ptr %bb_dst, ptr %bb_data, i64 %bb_len)
  %bb_i = ptrtoint ptr %bb_obj to i64
  %bb_t = or i64 %bb_i, 2
  ret i64 %bb_t

etf_map:
  %mp = load ptr, ptr %pp, align 8
  %m_ok0 = call i1 @etf_has(ptr %mp, i64 %end_i, i64 4)
  br i1 %m_ok0, label %m_len_step, label %etf_bad
m_len_step:
  %msz = call i64 @read_u32_be(ptr %mp)
  %mp4 = getelementptr i8, ptr %mp, i64 4
  %msz2_chk = shl i64 %msz, 1
  %m_ok1 = call i1 @etf_has(ptr %mp4, i64 %end_i, i64 %msz2_chk)
  br i1 %m_ok1, label %m_go, label %etf_bad
m_go:
  store ptr %mp4, ptr %pp, align 8
  %msz2 = shl i64 %msz, 1
  %marity = add i64 %msz2, 1
  %mwords = add i64 %marity, 1
  %mbytes = shl i64 %mwords, 3
  %mobj = call ptr @loader_alloc(i64 %mbytes)
  %mshl = shl i64 %marity, 6
  %mhdr = or i64 %mshl, 44
  store i64 %mhdr, ptr %mobj, align 8
  %mszp = getelementptr i64, ptr %mobj, i64 1
  store i64 %msz, ptr %mszp, align 8
  br label %m_loop
m_loop:
  %mi = phi i64 [ 0, %m_go ], [ %mi_n, %m_store ]
  %mcmp = icmp slt i64 %mi, %msz
  br i1 %mcmp, label %m_body, label %m_done
m_body:
  %mk = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %mk_ok = icmp ne i64 %mk, 0
  br i1 %mk_ok, label %m_val_step, label %etf_bad
m_val_step:
  %mv = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  %mv_ok = icmp ne i64 %mv, 0
  br i1 %mv_ok, label %m_store, label %etf_bad
m_store:
  %mk_off = add i64 2, %mi
  %mv_base = add i64 2, %msz
  %mv_off = add i64 %mv_base, %mi
  %mkp = getelementptr i64, ptr %mobj, i64 %mk_off
  %mvp = getelementptr i64, ptr %mobj, i64 %mv_off
  store i64 %mk, ptr %mkp, align 8
  store i64 %mv, ptr %mvp, align 8
  %mi_n = add i64 %mi, 1
  br label %m_loop
m_done:
  %m_addr = ptrtoint ptr %mobj to i64
  %mt = or i64 %m_addr, 2
  ret i64 %mt

etf_small_big:
  %sbp = load ptr, ptr %pp, align 8
  %sb_ok0 = call i1 @etf_has(ptr %sbp, i64 %end_i, i64 2)
  br i1 %sb_ok0, label %sb_len_step, label %etf_bad
sb_len_step:
  %sb_n8 = load i8, ptr %sbp, align 1
  %sb_sign_p = getelementptr i8, ptr %sbp, i64 1
  %sb_sign8 = load i8, ptr %sb_sign_p, align 1
  %sb_n = zext i8 %sb_n8 to i64
  %sb_data = getelementptr i8, ptr %sbp, i64 2
  br label %etf_big_common

etf_large_big:
  %lbp = load ptr, ptr %pp, align 8
  %lb_ok0 = call i1 @etf_has(ptr %lbp, i64 %end_i, i64 5)
  br i1 %lb_ok0, label %lb_len_step, label %etf_bad
lb_len_step:
  %lb_n = call i64 @read_u32_be(ptr %lbp)
  %lb_sign_p = getelementptr i8, ptr %lbp, i64 4
  %lb_sign8 = load i8, ptr %lb_sign_p, align 1
  %lb_data = getelementptr i8, ptr %lbp, i64 5
  br label %etf_big_common

etf_big_common:
  %bg_n = phi i64 [ %sb_n, %sb_len_step ], [ %lb_n, %lb_len_step ]
  %bg_sign8 = phi i8 [ %sb_sign8, %sb_len_step ], [ %lb_sign8, %lb_len_step ]
  %bg_data = phi ptr [ %sb_data, %sb_len_step ], [ %lb_data, %lb_len_step ]
  %bg_ok1 = call i1 @etf_has(ptr %bg_data, i64 %end_i, i64 %bg_n)
  br i1 %bg_ok1, label %bg_go, label %etf_bad
bg_go:
  %bg_end = getelementptr i8, ptr %bg_data, i64 %bg_n
  store ptr %bg_end, ptr %pp, align 8
  ; Trim trailing zero bytes
  br label %bg_trim
bg_trim:
  %bg_len = phi i64 [ %bg_n, %bg_go ], [ %bg_lm1, %bg_trim_step ]
  %bg_gt0 = icmp sgt i64 %bg_len, 0
  br i1 %bg_gt0, label %bg_trim_chk, label %bg_zero
bg_trim_chk:
  %bg_lm1 = sub i64 %bg_len, 1
  %bg_lp = getelementptr i8, ptr %bg_data, i64 %bg_lm1
  %bg_lb = load i8, ptr %bg_lp, align 1
  %bg_isz = icmp eq i8 %bg_lb, 0
  br i1 %bg_isz, label %bg_trim_step, label %bg_chk_sm
bg_trim_step:
  br label %bg_trim
bg_zero:
  ret i64 15 ; small int 0
bg_chk_sm:
  %bg_fits_sm = icmp sle i64 %bg_len, 7
  br i1 %bg_fits_sm, label %sb_loop, label %bg_alloc_limbs
sb_loop:
  %sbi = phi i64 [ 0, %bg_chk_sm ], [ %sbi_n, %sb_body ]
  %sb_acc = phi i64 [ 0, %bg_chk_sm ], [ %sb_acc_n, %sb_body ]
  %sbcmp = icmp slt i64 %sbi, %bg_len
  br i1 %sbcmp, label %sb_body, label %sb_done
sb_body:
  %sbbp = getelementptr i8, ptr %bg_data, i64 %sbi
  %sbb = load i8, ptr %sbbp, align 1
  %sbb64 = zext i8 %sbb to i64
  %sb_sh = shl i64 %sbi, 3
  %sb_part = shl i64 %sbb64, %sb_sh
  %sb_acc_n = or i64 %sb_acc, %sb_part
  %sbi_n = add i64 %sbi, 1
  br label %sb_loop
sb_done:
  %sb_is_neg = icmp ne i8 %bg_sign8, 0
  %sb_neg = sub i64 0, %sb_acc
  %sb_val = select i1 %sb_is_neg, i64 %sb_neg, i64 %sb_acc
  %sb_shl = shl i64 %sb_val, 4
  %sb_t = or i64 %sb_shl, 15
  ret i64 %sb_t
bg_alloc_limbs:
  %bg_nl0 = add i64 %bg_len, 7
  %bg_nl = lshr i64 %bg_nl0, 3
  %bg_words = add i64 %bg_nl, 1
  %bg_bytes = shl i64 %bg_words, 3
  %bg_obj = call ptr @loader_alloc(i64 %bg_bytes)
  call void @xbeam_memset(ptr %bg_obj, i8 0, i64 %bg_bytes)
  %bg_neg = icmp ne i8 %bg_sign8, 0
  %bg_sub = select i1 %bg_neg, i64 12, i64 8 ; NEG_BIG=12, POS_BIG=8
  %bg_sh = shl i64 %bg_nl, 6
  %bg_hdr = or i64 %bg_sh, %bg_sub
  store i64 %bg_hdr, ptr %bg_obj, align 8
  %bg_dst = getelementptr i64, ptr %bg_obj, i64 1
  call void @xbeam_memcpy(ptr %bg_dst, ptr %bg_data, i64 %bg_len)
  %bg_oi = ptrtoint ptr %bg_obj to i64
  %bg_ot = or i64 %bg_oi, 2
  ret i64 %bg_ot
}

define internal i64 @etf_decode(ptr %buf) {
entry:
  %pp = alloca ptr, align 8
  %b0 = load i8, ptr %buf, align 1
  %is_131 = icmp eq i8 %b0, -125 ; 131 unsigned
  %p_start = getelementptr i8, ptr %buf, i64 1
  %p_init = select i1 %is_131, ptr %p_start, ptr %buf
  store ptr %p_init, ptr %pp, align 8
  %t = call i64 @etf_decode_term(ptr %pp, i64 0)
  ret i64 %t
}

; Exported ETF decoder for erlang:binary_to_term/1 (returns 0 on invalid/truncated input)
define i64 @beam_etf_decode(ptr %buf, i64 %len) {
entry:
  %ok_len = icmp sge i64 %len, 2
  br i1 %ok_len, label %chk_ver, label %bad
chk_ver:
  %b0 = load i8, ptr %buf, align 1
  %is_131 = icmp eq i8 %b0, -125 ; 131 unsigned
  br i1 %is_131, label %decode, label %bad
decode:
  %pp = alloca ptr, align 8
  %p_start = getelementptr i8, ptr %buf, i64 1
  %p_end = getelementptr i8, ptr %buf, i64 %len
  %end_i = ptrtoint ptr %p_end to i64
  store ptr %p_start, ptr %pp, align 8
  %t = call i64 @etf_decode_term(ptr %pp, i64 %end_i)
  ret i64 %t
bad:
  ret i64 0
}

; =============================================================================
; Label Indexing Pass: Walk BEAM bytecode and populate mod->labels[L]
; =============================================================================

define internal void @beam_index_labels(ptr %mod) {
entry:
  %code_p    = getelementptr %struct.Module, ptr %mod, i32 0, i32 11
  %codelen_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 12
  %labels_p  = getelementptr %struct.Module, ptr %mod, i32 0, i32 10
  %nlabels_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 9
  %code      = load ptr, ptr %code_p, align 8
  %codelen   = load i64, ptr %codelen_p, align 8
  %labels    = load ptr, ptr %labels_p, align 8
  %nlabels   = load i64, ptr %nlabels_p, align 8

  %end_p = getelementptr i8, ptr %code, i64 %codelen
  %end_i = ptrtoint ptr %end_p to i64
  %pp = alloca ptr, align 8
  %tag_slot = alloca i64, align 8
  %val_slot = alloca i64, align 8
  store ptr %code, ptr %pp, align 8
  br label %loop

loop:
  %cur = load ptr, ptr %pp, align 8
  %cur_i = ptrtoint ptr %cur to i64
  %more = icmp ult i64 %cur_i, %end_i
  br i1 %more, label %read_op, label %done

read_op:
  %op8 = load i8, ptr %cur, align 1
  %cur1 = getelementptr i8, ptr %cur, i64 1
  store ptr %cur1, ptr %pp, align 8
  %op = zext i8 %op8 to i64
  %is_end = icmp eq i64 %op, 3 ; int_code_end
  br i1 %is_end, label %done, label %chk_label

chk_label:
  %is_label = icmp eq i64 %op, 1 ; label
  br i1 %is_label, label %do_label, label %skip_args

do_label:
  call void @beam_decode_operand(ptr %pp, ptr %tag_slot, ptr %val_slot)
  %lbl = load i64, ptr %val_slot, align 8
  %in_b = icmp ult i64 %lbl, %nlabels
  br i1 %in_b, label %store_label, label %loop
store_label:
  %after_lbl = load ptr, ptr %pp, align 8
  %lp = getelementptr ptr, ptr %labels, i64 %lbl
  store ptr %after_lbl, ptr %lp, align 8
  br label %loop

skip_args:
  %op_oob = icmp uge i64 %op, 185
  br i1 %op_oob, label %done, label %get_arity
get_arity:
  %ap = getelementptr [185 x i8], ptr @g_opcode_arity, i64 0, i64 %op
  %ar8 = load i8, ptr %ap, align 1
  %arity = zext i8 %ar8 to i64
  br label %arg_loop
arg_loop:
  %ai = phi i64 [ 0, %get_arity ], [ %ai_n, %arg_body ]
  %acmp = icmp slt i64 %ai, %arity
  br i1 %acmp, label %arg_body, label %loop
arg_body:
  call void @beam_skip_operand(ptr %pp)
  %ai_n = add i64 %ai, 1
  br label %arg_loop

done:
  ret void
}

; =============================================================================
; Real .beam IFF Loader (@beam_load_module)
; =============================================================================

define ptr @beam_load_module(ptr %data, i64 %len) {
entry:
  %too_small = icmp slt i64 %len, 12
  br i1 %too_small, label %fail, label %check_magic

check_magic:
  ; Check "FOR1" (0x464F5231) and "BEAM" (0x4245414D)
  %m0 = call i64 @read_u32_be(ptr %data)
  %p8 = getelementptr i8, ptr %data, i64 8
  %m2 = call i64 @read_u32_be(ptr %p8)
  %ok0 = icmp eq i64 %m0, 1179603505 ; "FOR1"
  %ok2 = icmp eq i64 %m2, 1111834957 ; "BEAM"
  %ok = and i1 %ok0, %ok2
  br i1 %ok, label %alloc_mod, label %fail

alloc_mod:
  %mod = call ptr @loader_alloc(i64 136)
  call void @xbeam_memset(ptr %mod, i8 0, i64 136)

  ; Store chunk pointers to parse in dependency order: AtU8 -> Code -> LitT -> ExpT -> ImpT -> FunT
  %p_atu8   = alloca ptr, align 8
  %l_atu8   = alloca i64, align 8
  %p_code   = alloca ptr, align 8
  %l_code   = alloca i64, align 8
  %p_expt   = alloca ptr, align 8
  %l_expt   = alloca i64, align 8
  %p_impt   = alloca ptr, align 8
  %l_impt   = alloca i64, align 8
  %p_litt   = alloca ptr, align 8
  %l_litt   = alloca i64, align 8
  %p_funt   = alloca ptr, align 8
  %l_funt   = alloca i64, align 8
  %p_strt   = alloca ptr, align 8
  %l_strt   = alloca i64, align 8
  %p_line   = alloca ptr, align 8
  %l_line   = alloca i64, align 8

  store ptr null, ptr %p_atu8, align 8
  store ptr null, ptr %p_code, align 8
  store ptr null, ptr %p_expt, align 8
  store ptr null, ptr %p_impt, align 8
  store ptr null, ptr %p_litt, align 8
  store ptr null, ptr %p_funt, align 8
  store ptr null, ptr %p_strt, align 8
  store i64 0, ptr %l_strt, align 8
  store ptr null, ptr %p_line, align 8
  store i64 0, ptr %l_line, align 8
  br label %chunk_loop

chunk_loop:
  %off = phi i64 [ 12, %alloc_mod ], [ %next_off, %chunk_next ]
  %rem = sub i64 %len, %off
  %has_hdr = icmp sge i64 %rem, 8
  br i1 %has_hdr, label %read_chunk, label %parse_chunks

read_chunk:
  %cp = getelementptr i8, ptr %data, i64 %off
  %cid = call i64 @read_u32_be(ptr %cp)
  %cszp = getelementptr i8, ptr %cp, i64 4
  %csz = call i64 @read_u32_be(ptr %cszp)
  %rem_data = sub i64 %rem, 8
  %csz_ok = icmp ule i64 %csz, %rem_data
  br i1 %csz_ok, label %chunk_dispatch, label %fail
chunk_dispatch:
  %cdata = getelementptr i8, ptr %cp, i64 8

  ; AtU8 = 0x41745538 = 1098143032, Atom = 0x41746F6D = 1098149741
  ; Code = 0x436F6465 = 1131373669
  ; ExpT = 0x45787054 = 1165520980
  ; ImpT = 0x496D7054 = 1231908948
  ; LitT = 0x4C697454 = 1281979476
  ; FunT = 0x46756E54 = 1182101076
  ; StrT = 0x53747254 = 1400140372
  switch i64 %cid, label %chunk_next [
    i64 1098143032, label %got_atu8
    i64 1098149741, label %got_atu8
    i64 1131373669, label %got_code
    i64 1165520980, label %got_expt
    i64 1231908948, label %got_impt
    i64 1281979476, label %got_litt
    i64 1182101076, label %got_funt
    i64 1400140372, label %got_strt
    i64 1281977957, label %got_line
  ]
got_line:
  store ptr %cdata, ptr %p_line, align 8
  store i64 %csz, ptr %l_line, align 8
  br label %chunk_next
got_strt:
  store ptr %cdata, ptr %p_strt, align 8
  store i64 %csz, ptr %l_strt, align 8
  br label %chunk_next
got_atu8:
  store ptr %cdata, ptr %p_atu8, align 8
  store i64 %csz, ptr %l_atu8, align 8
  br label %chunk_next
got_code:
  store ptr %cdata, ptr %p_code, align 8
  store i64 %csz, ptr %l_code, align 8
  br label %chunk_next
got_expt:
  store ptr %cdata, ptr %p_expt, align 8
  store i64 %csz, ptr %l_expt, align 8
  br label %chunk_next
got_impt:
  store ptr %cdata, ptr %p_impt, align 8
  store i64 %csz, ptr %l_impt, align 8
  br label %chunk_next
got_litt:
  store ptr %cdata, ptr %p_litt, align 8
  store i64 %csz, ptr %l_litt, align 8
  br label %chunk_next
got_funt:
  store ptr %cdata, ptr %p_funt, align 8
  store i64 %csz, ptr %l_funt, align 8
  br label %chunk_next

chunk_next:
  %pad_tmp = add i64 %csz, 3
  %csz_aligned = and i64 %pad_tmp, -4
  %adv = add i64 8, %csz_aligned
  %next_off = add i64 %off, %adv
  br label %chunk_loop

; --- 1. Parse AtU8 / Atom ---
parse_chunks:
  %atu8 = load ptr, ptr %p_atu8, align 8
  %has_atu8 = icmp ne ptr %atu8, null
  br i1 %has_atu8, label %parse_atoms, label %fail

parse_atoms:
  %raw_cnt = call i64 @read_i32_be(ptr %atu8)
  %is_compact_atoms = icmp slt i64 %raw_cnt, 0
  %neg_cnt = sub i64 0, %raw_cnt
  %num_atoms = select i1 %is_compact_atoms, i64 %neg_cnt, i64 %raw_cnt
  %atoms_slots = add i64 %num_atoms, 1
  %atoms_bytes = shl i64 %atoms_slots, 3
  %atoms_arr = call ptr @loader_alloc(i64 %atoms_bytes)
  store i64 59, ptr %atoms_arr, align 8 ; index 0 = NIL

  %ap_cur = alloca ptr, align 8
  %a_start = getelementptr i8, ptr %atu8, i64 4
  store ptr %a_start, ptr %ap_cur, align 8
  br label %atom_loop

atom_loop:
  %ai = phi i64 [ 1, %parse_atoms ], [ %ai_n, %atom_store ]
  %acmp = icmp sle i64 %ai, %num_atoms
  br i1 %acmp, label %atom_read_len, label %atoms_done

atom_read_len:
  %ap0 = load ptr, ptr %ap_cur, align 8
  %ab0 = load i8, ptr %ap0, align 1
  %ap1 = getelementptr i8, ptr %ap0, i64 1
  store ptr %ap1, ptr %ap_cur, align 8
  br i1 %is_compact_atoms, label %atom_len_compact, label %atom_len_byte

atom_len_compact:
  %alen_c = call i64 @beam_decode_compact_val(ptr %ap_cur, i8 %ab0, i64 0)
  br label %atom_store

atom_len_byte:
  %alen_b = zext i8 %ab0 to i64
  br label %atom_store

atom_store:
  %alen = phi i64 [ %alen_c, %atom_len_compact ], [ %alen_b, %atom_len_byte ]
  %astr = load ptr, ptr %ap_cur, align 8
  %anext = getelementptr i8, ptr %astr, i64 %alen
  store ptr %anext, ptr %ap_cur, align 8
  %aterm = call i64 @atom_intern(ptr %astr, i64 %alen)
  %aslot = getelementptr i64, ptr %atoms_arr, i64 %ai
  store i64 %aterm, ptr %aslot, align 8
  %ai_n = add i64 %ai, 1
  br label %atom_loop

atoms_done:
  %mn_p = getelementptr i64, ptr %atoms_arr, i64 1
  %mod_name = load i64, ptr %mn_p, align 8
  %mod_f0 = getelementptr %struct.Module, ptr %mod, i32 0, i32 0
  %mod_f1 = getelementptr %struct.Module, ptr %mod, i32 0, i32 1
  %mod_f2 = getelementptr %struct.Module, ptr %mod, i32 0, i32 2
  store i64 %mod_name, ptr %mod_f0, align 8
  store i64 %num_atoms, ptr %mod_f1, align 8
  store ptr %atoms_arr, ptr %mod_f2, align 8

; --- 2. Parse Code ---
  %code_chunk = load ptr, ptr %p_code, align 8
  %code_csz = load i64, ptr %l_code, align 8
  %has_code = icmp ne ptr %code_chunk, null
  br i1 %has_code, label %parse_code, label %fail

parse_code:
  %sub_size = call i64 @read_u32_be(ptr %code_chunk)
  %lbl_cnt_p = getelementptr i8, ptr %code_chunk, i64 12
  %num_labels = call i64 @read_u32_be(ptr %lbl_cnt_p)
  %hdr_total = add i64 %sub_size, 4
  %raw_code = getelementptr i8, ptr %code_chunk, i64 %hdr_total
  %raw_code_len = sub i64 %code_csz, %hdr_total

  ; Copy bytecode into loader arena so caller can free input buffer if needed
  %code_copy = call ptr @loader_alloc(i64 %raw_code_len)
  call void @xbeam_memcpy(ptr %code_copy, ptr %raw_code, i64 %raw_code_len)

  %labels_slots = add i64 %num_labels, 1
  %labels_bytes = shl i64 %labels_slots, 3
  %labels_arr = call ptr @loader_alloc(i64 %labels_bytes)
  call void @xbeam_memset(ptr %labels_arr, i8 0, i64 %labels_bytes)

  %mod_f9  = getelementptr %struct.Module, ptr %mod, i32 0, i32 9
  %mod_f10 = getelementptr %struct.Module, ptr %mod, i32 0, i32 10
  %mod_f11 = getelementptr %struct.Module, ptr %mod, i32 0, i32 11
  %mod_f12 = getelementptr %struct.Module, ptr %mod, i32 0, i32 12
  store i64 %labels_slots, ptr %mod_f9, align 8
  store ptr %labels_arr, ptr %mod_f10, align 8
  store ptr %code_copy, ptr %mod_f11, align 8
  store i64 %raw_code_len, ptr %mod_f12, align 8

  call void @beam_index_labels(ptr %mod)

; --- 3. Parse LitT ---
  %litt = load ptr, ptr %p_litt, align 8
  %litt_sz = load i64, ptr %l_litt, align 8
  %has_litt = icmp ne ptr %litt, null
  br i1 %has_litt, label %parse_litt, label %after_litt

parse_litt:
  %uncomp_sz = call i64 @read_u32_be(ptr %litt)
  %litt_rest = getelementptr i8, ptr %litt, i64 4
  %litt_rest_sz = sub i64 %litt_sz, 4
  %is_raw_lit = icmp eq i64 %uncomp_sz, 0
  br i1 %is_raw_lit, label %litt_ready, label %litt_inflate

litt_inflate:
  %inf_buf = call ptr @loader_alloc(i64 %uncomp_sz)
  %inf_rc = call i64 @xbeam_zlib_inflate(ptr %litt_rest, i64 %litt_rest_sz, ptr %inf_buf, i64 %uncomp_sz)
  %inf_ok = icmp sgt i64 %inf_rc, 0
  br i1 %inf_ok, label %litt_ready, label %after_litt

litt_ready:
  %lit_buf = phi ptr [ %litt_rest, %parse_litt ], [ %inf_buf, %litt_inflate ]
  %num_lits = call i64 @read_u32_be(ptr %lit_buf)
  %lits_bytes = shl i64 %num_lits, 3
  %lits_arr = call ptr @loader_alloc(i64 %lits_bytes)
  %mod_f7 = getelementptr %struct.Module, ptr %mod, i32 0, i32 7
  %mod_f8 = getelementptr %struct.Module, ptr %mod, i32 0, i32 8
  store i64 %num_lits, ptr %mod_f7, align 8
  store ptr %lits_arr, ptr %mod_f8, align 8
  %lcur_init = getelementptr i8, ptr %lit_buf, i64 4
  br label %lit_loop

lit_loop:
  %li = phi i64 [ 0, %litt_ready ], [ %li_n, %lit_body ]
  %lcur = phi ptr [ %lcur_init, %litt_ready ], [ %lcur_n, %lit_body ]
  %lcmp = icmp slt i64 %li, %num_lits
  br i1 %lcmp, label %lit_body, label %after_litt
lit_body:
  %entry_sz = call i64 @read_u32_be(ptr %lcur)
  %etf_p = getelementptr i8, ptr %lcur, i64 4
  %lterm = call i64 @etf_decode(ptr %etf_p)
  %lslot = getelementptr i64, ptr %lits_arr, i64 %li
  store i64 %lterm, ptr %lslot, align 8
  %lcur_n = getelementptr i8, ptr %etf_p, i64 %entry_sz
  %li_n = add i64 %li, 1
  br label %lit_loop

; --- 4. Parse ExpT ---
after_litt:
  %expt = load ptr, ptr %p_expt, align 8
  %has_expt = icmp ne ptr %expt, null
  br i1 %has_expt, label %parse_expt, label %after_expt

parse_expt:
  %num_exp = call i64 @read_u32_be(ptr %expt)
  %exp_bytes = mul i64 %num_exp, 64
  %exp_arr = call ptr @loader_alloc(i64 %exp_bytes)
  %mod_f3 = getelementptr %struct.Module, ptr %mod, i32 0, i32 3
  %mod_f4 = getelementptr %struct.Module, ptr %mod, i32 0, i32 4
  store i64 %num_exp, ptr %mod_f3, align 8
  store ptr %exp_arr, ptr %mod_f4, align 8
  br label %exp_loop

exp_loop:
  %ei = phi i64 [ 0, %parse_expt ], [ %ei_n, %exp_body ]
  %ecmp = icmp slt i64 %ei, %num_exp
  br i1 %ecmp, label %exp_body, label %after_expt
exp_body:
  %eoff1 = mul i64 %ei, 12
  %eoff = add i64 4, %eoff1
  %ep_raw = getelementptr i8, ptr %expt, i64 %eoff
  %ef_idx = call i64 @read_u32_be(ptr %ep_raw)
  %ea_p = getelementptr i8, ptr %ep_raw, i64 4
  %earity = call i64 @read_u32_be(ptr %ea_p)
  %el_p = getelementptr i8, ptr %ep_raw, i64 8
  %elabel = call i64 @read_u32_be(ptr %el_p)

  %ef_slot = getelementptr i64, ptr %atoms_arr, i64 %ef_idx
  %ef_atom = load i64, ptr %ef_slot, align 8
  %ecp_slot = getelementptr ptr, ptr %labels_arr, i64 %elabel
  %ecode_ptr = load ptr, ptr %ecp_slot, align 8

  %edst = getelementptr %struct.Export, ptr %exp_arr, i64 %ei
  %ed0 = getelementptr %struct.Export, ptr %edst, i32 0, i32 0
  %ed1 = getelementptr %struct.Export, ptr %edst, i32 0, i32 1
  %ed2 = getelementptr %struct.Export, ptr %edst, i32 0, i32 2
  %ed3 = getelementptr %struct.Export, ptr %edst, i32 0, i32 3
  %ed4 = getelementptr %struct.Export, ptr %edst, i32 0, i32 4
  %ed5 = getelementptr %struct.Export, ptr %edst, i32 0, i32 5
  %ed6 = getelementptr %struct.Export, ptr %edst, i32 0, i32 6
  %ed7 = getelementptr %struct.Export, ptr %edst, i32 0, i32 7
  store i64 %mod_name, ptr %ed0, align 8
  store i64 %ef_atom, ptr %ed1, align 8
  store i64 %earity, ptr %ed2, align 8
  store i64 %elabel, ptr %ed3, align 8
  store ptr %mod, ptr %ed4, align 8
  store ptr %ecode_ptr, ptr %ed5, align 8
  store ptr null, ptr %ed6, align 8
  store ptr null, ptr %ed7, align 8
  %ei_n = add i64 %ei, 1
  br label %exp_loop

; --- 5. Parse ImpT ---
after_expt:
  %impt = load ptr, ptr %p_impt, align 8
  %has_impt = icmp ne ptr %impt, null
  br i1 %has_impt, label %parse_impt, label %after_impt

parse_impt:
  %num_imp = call i64 @read_u32_be(ptr %impt)
  %imp_bytes = mul i64 %num_imp, 32
  %imp_arr = call ptr @loader_alloc(i64 %imp_bytes)
  %mod_f5 = getelementptr %struct.Module, ptr %mod, i32 0, i32 5
  %mod_f6 = getelementptr %struct.Module, ptr %mod, i32 0, i32 6
  store i64 %num_imp, ptr %mod_f5, align 8
  store ptr %imp_arr, ptr %mod_f6, align 8
  br label %imp_loop

imp_loop:
  %ii = phi i64 [ 0, %parse_impt ], [ %ii_n, %imp_body ]
  %icmp = icmp slt i64 %ii, %num_imp
  br i1 %icmp, label %imp_body, label %after_impt
imp_body:
  %ioff1 = mul i64 %ii, 12
  %ioff = add i64 4, %ioff1
  %ip_raw = getelementptr i8, ptr %impt, i64 %ioff
  %im_idx = call i64 @read_u32_be(ptr %ip_raw)
  %if_p = getelementptr i8, ptr %ip_raw, i64 4
  %if_idx = call i64 @read_u32_be(ptr %if_p)
  %ia_p = getelementptr i8, ptr %ip_raw, i64 8
  %iarity = call i64 @read_u32_be(ptr %ia_p)

  %im_slot = getelementptr i64, ptr %atoms_arr, i64 %im_idx
  %if_slot = getelementptr i64, ptr %atoms_arr, i64 %if_idx
  %im_atom = load i64, ptr %im_slot, align 8
  %if_atom = load i64, ptr %if_slot, align 8
  %idst = getelementptr %struct.Import, ptr %imp_arr, i64 %ii
  %id0 = getelementptr %struct.Import, ptr %idst, i32 0, i32 0
  %id1 = getelementptr %struct.Import, ptr %idst, i32 0, i32 1
  %id2 = getelementptr %struct.Import, ptr %idst, i32 0, i32 2
  %id3 = getelementptr %struct.Import, ptr %idst, i32 0, i32 3
  store i64 %im_atom, ptr %id0, align 8
  store i64 %if_atom, ptr %id1, align 8
  store i64 %iarity, ptr %id2, align 8
  store ptr null, ptr %id3, align 8
  %ii_n = add i64 %ii, 1
  br label %imp_loop

; --- 6. Parse FunT ---
after_impt:
  ; Parse Line chunk if present
  %line_p = load ptr, ptr %p_line, align 8
  %line_l = load i64, ptr %l_line, align 8
  %has_line = icmp ne ptr %line_p, null
  br i1 %has_line, label %do_parse_line, label %chk_funt
do_parse_line:
  call void @beam_parse_line_chunk(ptr %mod, ptr %line_p, i64 %line_l)
  br label %chk_funt
chk_funt:
  %funt = load ptr, ptr %p_funt, align 8
  %has_funt = icmp ne ptr %funt, null
  br i1 %has_funt, label %parse_funt, label %register_mod

parse_funt:
  %num_funs = call i64 @read_u32_be(ptr %funt)
  %fun_bytes = mul i64 %num_funs, 48
  %fun_arr = call ptr @loader_alloc(i64 %fun_bytes)
  %mod_f15 = getelementptr %struct.Module, ptr %mod, i32 0, i32 15
  %mod_f16 = getelementptr %struct.Module, ptr %mod, i32 0, i32 16
  store i64 %num_funs, ptr %mod_f15, align 8
  store ptr %fun_arr, ptr %mod_f16, align 8
  br label %fun_loop

fun_loop:
  %fi = phi i64 [ 0, %parse_funt ], [ %fi_n, %fun_body ]
  %fcmp = icmp slt i64 %fi, %num_funs
  br i1 %fcmp, label %fun_body, label %register_mod
fun_body:
  %foff1 = mul i64 %fi, 24
  %foff = add i64 4, %foff1
  %fp_raw = getelementptr i8, ptr %funt, i64 %foff
  %fp_4  = getelementptr i8, ptr %fp_raw, i64 4
  %fp_8  = getelementptr i8, ptr %fp_raw, i64 8
  %fp_12 = getelementptr i8, ptr %fp_raw, i64 12
  %fp_16 = getelementptr i8, ptr %fp_raw, i64 16
  %fp_20 = getelementptr i8, ptr %fp_raw, i64 20
  %ff_idx = call i64 @read_u32_be(ptr %fp_raw)
  %fa_v = call i64 @read_u32_be(ptr %fp_4)
  %fl_v = call i64 @read_u32_be(ptr %fp_8)
  %fx_v = call i64 @read_u32_be(ptr %fp_12)
  %fn_v = call i64 @read_u32_be(ptr %fp_16)
  %fu_v = call i64 @read_u32_be(ptr %fp_20)
  %ff_slot = getelementptr i64, ptr %atoms_arr, i64 %ff_idx
  %ff_atom = load i64, ptr %ff_slot, align 8
  %fdst = getelementptr %struct.FunEntry, ptr %fun_arr, i64 %fi
  %fd0 = getelementptr %struct.FunEntry, ptr %fdst, i32 0, i32 0
  %fd1 = getelementptr %struct.FunEntry, ptr %fdst, i32 0, i32 1
  %fd2 = getelementptr %struct.FunEntry, ptr %fdst, i32 0, i32 2
  %fd3 = getelementptr %struct.FunEntry, ptr %fdst, i32 0, i32 3
  %fd4 = getelementptr %struct.FunEntry, ptr %fdst, i32 0, i32 4
  %fd5 = getelementptr %struct.FunEntry, ptr %fdst, i32 0, i32 5
  store i64 %ff_atom, ptr %fd0, align 8
  store i64 %fa_v, ptr %fd1, align 8
  store i64 %fl_v, ptr %fd2, align 8
  store i64 %fx_v, ptr %fd3, align 8
  store i64 %fn_v, ptr %fd4, align 8
  store i64 %fu_v, ptr %fd5, align 8
  %fi_n = add i64 %fi, 1
  br label %fun_loop

register_mod:
  ; Copy StrT chunk if non-empty and record in side table
  %strt_p = load ptr, ptr %p_strt, align 8
  %strt_l = load i64, ptr %l_strt, align 8
  %has_strt = icmp sgt i64 %strt_l, 0
  br i1 %has_strt, label %save_strt, label %do_reg_mod
save_strt:
  %strt_copy = call ptr @loader_alloc(i64 %strt_l)
  call void @xbeam_memcpy(ptr %strt_copy, ptr %strt_p, i64 %strt_l)
  %scnt = load i64, ptr @g_strt_cnt, align 8
  %sc_ok = icmp slt i64 %scnt, 256
  br i1 %sc_ok, label %store_strt, label %do_reg_mod
store_strt:
  %smp = getelementptr [256 x ptr], ptr @g_strt_mods, i64 0, i64 %scnt
  %spp = getelementptr [256 x ptr], ptr @g_strt_ptrs, i64 0, i64 %scnt
  store ptr %mod, ptr %smp, align 8
  store ptr %strt_copy, ptr %spp, align 8
  %scnt1 = add i64 %scnt, 1
  store atomic i64 %scnt1, ptr @g_strt_cnt release, align 8
  br label %do_reg_mod

do_reg_mod:
  ; Trigger JIT compilation if enabled BEFORE publishing module to @g_modules_head
  ; Skip JIT for lists/maps so local calls to their BIF stubs redirect cleanly in interp
  %jit_on = call i64 @jit_is_enabled()
  %do_jit0 = icmp ne i64 %jit_on, 0
  br i1 %do_jit0, label %chk_jit_skip, label %pub_mod
chk_jit_skip:
  %jmn = load i64, ptr %mod, align 8
  %jml_s = alloca i64, align 8
  %jmp = call ptr @atom_name(i64 %jmn, ptr %jml_s)
  %jml = load i64, ptr %jml_s, align 8
  %j_isl = call i1 @ldr_streq(ptr %jmp, i64 %jml, ptr @.nl_lists, i64 5)
  %j_ism = call i1 @ldr_streq(ptr %jmp, i64 %jml, ptr @.nl_maps, i64 4)
  %j_skip = or i1 %j_isl, %j_ism
  br i1 %j_skip, label %pub_mod, label %run_jit
run_jit:
  %jrc = call i64 @jit_compile_module(ptr %mod)
  br label %pub_mod
pub_mod:
  %old_head = load atomic ptr, ptr @g_modules_head acquire, align 8
  %mod_f14 = getelementptr %struct.Module, ptr %mod, i32 0, i32 14
  store ptr %old_head, ptr %mod_f14, align 8
  store atomic ptr %mod, ptr @g_modules_head release, align 8
  ret ptr %mod

fail:
  ret ptr null
}

; =============================================================================
; Module & Export Lookup + Bundle Loader
; =============================================================================

define internal i1 @ldr_streq(ptr %p, i64 %len, ptr %cp, i64 %clen) {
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

; Lookup already-loaded module only (no lazy load)
define ptr @beam_find_loaded_module(i64 %mod_atom) {
entry:
  %head = load atomic ptr, ptr @g_modules_head acquire, align 8
  br label %loop
loop:
  %cur = phi ptr [ %head, %entry ], [ %next, %cont ]
  %is_null = icmp eq ptr %cur, null
  br i1 %is_null, label %not_found, label %check
check:
  %np = getelementptr %struct.Module, ptr %cur, i32 0, i32 0
  %name = load i64, ptr %np, align 8
  %eq = icmp eq i64 %name, %mod_atom
  br i1 %eq, label %found, label %cont
cont:
  %nxp = getelementptr %struct.Module, ptr %cur, i32 0, i32 14
  %next = load ptr, ptr %nxp, align 8
  br label %loop
found:
  ret ptr %cur
not_found:
  ret ptr null
}

; Lookup module, lazily loading via @hal_find_and_load_beam if not yet loaded
define ptr @beam_find_module(i64 %mod_atom) {
entry:
  %fast = call ptr @beam_find_loaded_module(i64 %mod_atom)
  %hit = icmp ne ptr %fast, null
  br i1 %hit, label %ret_fast, label %check_native
ret_fast:
  ret ptr %fast

check_native:
  ; Never lazy-load built-in native BIF modules
  %is_erl = icmp eq i64 %mod_atom, 1291
  br i1 %is_erl, label %ret_null, label %chk_names
chk_names:
  %nlen_s = alloca i64, align 8
  %nptr = call ptr @atom_name(i64 %mod_atom, ptr %nlen_s)
  %has_n = icmp ne ptr %nptr, null
  br i1 %has_n, label %chk_n2, label %ret_null
chk_n2:
  %nlen = load i64, ptr %nlen_s, align 8
  %b0 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_io, i64 2)
  %b1 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_ets, i64 3)
  %b2 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_pterm, i64 15)
  %b3 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_gentcp, i64 7)
  %b4 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_binary, i64 6)
  %b5 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_code, i64 4)
  %b6 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_ertsi, i64 13)
  %b7 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_logger, i64 6)
  %b8 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_file, i64 4)
  %b9 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_crypto, i64 6)
  %b10 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_base64, i64 6)
  %b11 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_init, i64 4)
  %b12 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_os, i64 2)
  %b13 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_zlib, i64 4)
  %b14 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_unicode, i64 7)
  %b15 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_math, i64 4)
  %b16 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_app, i64 11)
  %b17 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_genudp, i64 7)
  %b18 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_atomics, i64 7)
  %b19 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_cntrs, i64 8)
  %b20 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_pfile, i64 9)
  %b21 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_purger, i64 16)
  %b22 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_peval, i64 9)
  %b23 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_inet, i64 4)
  %b24 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_re, i64 2)
  %b25 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_epl, i64 15)
  %b26 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_pnet, i64 8)
  %b27 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_pinet, i64 9)
  %b28 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_cmod, i64 1)
  %b29 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_ptty, i64 8)
  %b30 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_udrv, i64 8)
  %b31 = call i1 @ldr_streq(ptr %nptr, i64 %nlen, ptr @.nl_ddll, i64 8)
  %o01 = or i1 %b0, %b1
  %o23 = or i1 %b2, %b3
  %o45 = or i1 %b4, %b5
  %o67 = or i1 %b6, %b7
  %o89 = or i1 %b8, %b9
  %o1011 = or i1 %b10, %b11
  %o1213 = or i1 %b12, %b13
  %o1415 = or i1 %b14, %b15
  %o1718 = or i1 %b17, %b18
  %o1920 = or i1 %b19, %b20
  %o2122 = or i1 %b21, %b22
  %o2324 = or i1 %b23, %b24
  %o2526 = or i1 %b25, %b26
  %o2728 = or i1 %b27, %b28
  %o2930 = or i1 %b29, %b30
  %o2931 = or i1 %o2930, %b31
  %o2731 = or i1 %o2728, %o2931
  %o2528 = or i1 %o2526, %o2731
  %o2326 = or i1 %o2324, %o2528
  %o2126 = or i1 %o2122, %o2326
  %o1720 = or i1 %o1718, %o1920
  %o1722 = or i1 %o1720, %o2126
  %o1622 = or i1 %b16, %o1722
  %o1416 = or i1 %o1415, %o1622
  %o1214 = or i1 %o1213, %o1416
  %o811 = or i1 %o89, %o1011
  %o813 = or i1 %o811, %o1214
  %o0123 = or i1 %o01, %o23
  %o4567 = or i1 %o45, %o67
  %o07 = or i1 %o0123, %o4567
  %is_native = or i1 %o07, %o813
  br i1 %is_native, label %ret_null, label %lock_load

lock_load:
  br label %spin
spin:
  %lk = cmpxchg ptr @g_mod_load_lk, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %lk, 1
  br i1 %ok, label %recheck, label %spin

recheck:
  %again = call ptr @beam_find_loaded_module(i64 %mod_atom)
  %hit2 = icmp ne ptr %again, null
  br i1 %hit2, label %unlock_ret, label %do_lazy

do_lazy:
  %out_len = alloca i64, align 8
  store i64 0, ptr %out_len, align 8
  %buf = call ptr @hal_find_and_load_beam(ptr %nptr, i64 %nlen, ptr %out_len)
  %got_buf = icmp ne ptr %buf, null
  br i1 %got_buf, label %load_it, label %unlock_null

load_it:
  %blen = load i64, ptr %out_len, align 8
  %loaded = call ptr @beam_load_module(ptr %buf, i64 %blen)
  store atomic i64 0, ptr @g_mod_load_lk release, align 8
  ret ptr %loaded

unlock_ret:
  store atomic i64 0, ptr @g_mod_load_lk release, align 8
  ret ptr %again

unlock_null:
  store atomic i64 0, ptr @g_mod_load_lk release, align 8
  ret ptr null

ret_null:
  ret ptr null
}

define ptr @beam_find_export(i64 %mod_atom, i64 %fun_atom, i64 %arity) {
entry:
  ; Fast-path synthetic trampoline for spawn(Fun): mod=erlang(1291), fun=0, arity=1
  %is_tr_m = icmp eq i64 %mod_atom, 1291
  %is_tr_f = icmp eq i64 %fun_atom, 0
  %is_tr_a = icmp eq i64 %arity, 1
  %tr_01 = and i1 %is_tr_m, %is_tr_f
  %is_tr = and i1 %tr_01, %is_tr_a
  br i1 %is_tr, label %ret_fun0, label %do_find
ret_fun0:
  ret ptr @g_fun0_export
do_find:
  %mod = call ptr @beam_find_module(i64 %mod_atom)
  %is_null = icmp eq ptr %mod, null
  br i1 %is_null, label %not_found, label %search
search:
  %nexp_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 3
  %exps_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 4
  %nexp = load i64, ptr %nexp_p, align 8
  %exps = load ptr, ptr %exps_p, align 8
  br label %loop
loop:
  %i = phi i64 [ 0, %search ], [ %i_n, %cont ]
  %cmp = icmp slt i64 %i, %nexp
  br i1 %cmp, label %body, label %not_found
body:
  %ep = getelementptr %struct.Export, ptr %exps, i64 %i
  %efp = getelementptr %struct.Export, ptr %ep, i32 0, i32 1
  %eap = getelementptr %struct.Export, ptr %ep, i32 0, i32 2
  %ef = load i64, ptr %efp, align 8
  %ea = load i64, ptr %eap, align 8
  %f_ok = icmp eq i64 %ef, %fun_atom
  %a_ok = icmp eq i64 %ea, %arity
  %ok = and i1 %f_ok, %a_ok
  br i1 %ok, label %found, label %cont
cont:
  %i_n = add i64 %i, 1
  br label %loop
found:
  %is_nat = call i64 @bif_is_native_override(i64 %mod_atom, i64 %fun_atom, i64 %arity)
  %nat_nz = icmp ne i64 %is_nat, 0
  br i1 %nat_nz, label %mark_bif, label %ret_ep
mark_bif:
  %ep_bp = getelementptr %struct.Export, ptr %ep, i32 0, i32 7
  store ptr @bif_dispatch, ptr %ep_bp, align 8
  br label %ret_ep
ret_ep:
  ret ptr %ep
not_found:
  ret ptr null
}

; Find the loaded Module* whose bytecode buffer contains %ip (for cross-module returns & funs)
define ptr @beam_module_for_ip(ptr %ip) {
entry:
  %ip_i = ptrtoint ptr %ip to i64
  %head = load atomic ptr, ptr @g_modules_head acquire, align 8
  br label %loop
loop:
  %cur = phi ptr [ %head, %entry ], [ %next, %cont ]
  %is_null = icmp eq ptr %cur, null
  br i1 %is_null, label %not_found, label %check
check:
  %cp_p = getelementptr %struct.Module, ptr %cur, i32 0, i32 11
  %cl_p = getelementptr %struct.Module, ptr %cur, i32 0, i32 12
  %code = load ptr, ptr %cp_p, align 8
  %clen = load i64, ptr %cl_p, align 8
  %c_start = ptrtoint ptr %code to i64
  %c_end = add i64 %c_start, %clen
  %ge = icmp uge i64 %ip_i, %c_start
  %le = icmp ule i64 %ip_i, %c_end
  %ok = and i1 %ge, %le
  br i1 %ok, label %found, label %cont
cont:
  %nxp = getelementptr %struct.Module, ptr %cur, i32 0, i32 14
  %next = load ptr, ptr %nxp, align 8
  br label %loop
found:
  ret ptr %cur
not_found:
  ret ptr null
}

; Load either a raw FOR1 .beam or an XBMB multi-module bundle -> first Module*
define ptr @beam_load_bundle(ptr %data, i64 %len) {
entry:
  %lt8 = icmp slt i64 %len, 8
  br i1 %lt8, label %fail, label %check
check:
  %magic = call i64 @read_u32_be(ptr %data)
  ; "XBMB" = 0x58424D42 = 1480740162
  %is_xbmb = icmp eq i64 %magic, 1480740162
  br i1 %is_xbmb, label %load_xbmb, label %load_single
load_single:
  %m = call ptr @beam_load_module(ptr %data, i64 %len)
  ret ptr %m
load_xbmb:
  %cnt_p = getelementptr i8, ptr %data, i64 4
  %cnt = call i64 @read_u32_le(ptr %cnt_p)
  br label %xb_loop
xb_loop:
  %i = phi i64 [ 0, %load_xbmb ], [ %i_n, %xb_body ]
  %off = phi i64 [ 8, %load_xbmb ], [ %off_n, %xb_body ]
  %first = phi ptr [ null, %load_xbmb ], [ %first_n, %xb_body ]
  %cmp = icmp slt i64 %i, %cnt
  br i1 %cmp, label %xb_body, label %xb_done
xb_body:
  %lp = getelementptr i8, ptr %data, i64 %off
  %mlen = call i64 @read_u32_le(ptr %lp)
  %mdata = getelementptr i8, ptr %lp, i64 4
  %lm = call ptr @beam_load_module(ptr %mdata, i64 %mlen)
  %is_first = icmp eq ptr %first, null
  %first_n = select i1 %is_first, ptr %lm, ptr %first
  %off1 = add i64 %off, 4
  %off_n = add i64 %off1, %mlen
  %i_n = add i64 %i, 1
  br label %xb_loop
xb_done:
  ret ptr %first
fail:
  ret ptr null
}

; =============================================================================
; Line Chunk Parser & Lookup (for real [{file, File}, {line, Line}] stacktraces)
; =============================================================================
define internal void @beam_parse_line_chunk(ptr %mod, ptr %data, i64 %len) {
entry:
  %ok_hdr = icmp sge i64 %len, 20
  br i1 %ok_hdr, label %parse_hdr, label %done
parse_hdr:
  ; Header: u32 ver, u32 flags, u32 num_instrs, u32 num_lines, u32 num_fnames
  %p12 = getelementptr i8, ptr %data, i64 12
  %p16 = getelementptr i8, ptr %data, i64 16
  %num_lines = call i64 @read_u32_be(ptr %p12)
  %num_fnames = call i64 @read_u32_be(ptr %p16)
  %nl_ok = icmp sgt i64 %num_lines, 0
  %nl_cap = icmp sle i64 %num_lines, 65536
  %nl_go = and i1 %nl_ok, %nl_cap
  br i1 %nl_go, label %alloc_arr, label %done
alloc_arr:
  %slots = add i64 %num_lines, 1
  %arr_bytes = shl i64 %slots, 3
  %arr = call ptr @loader_alloc(i64 %arr_bytes)
  call void @xbeam_memset(ptr %arr, i8 0, i64 %arr_bytes)
  %pp = alloca ptr, align 8
  %t_s = alloca i64, align 8
  %v_s = alloca i64, align 8
  %p_start = getelementptr i8, ptr %data, i64 20
  %p_end = getelementptr i8, ptr %data, i64 %len
  %end_i = ptrtoint ptr %p_end to i64
  store ptr %p_start, ptr %pp, align 8
  br label %l_loop
l_loop:
  %li = phi i64 [ 1, %alloc_arr ], [ %li_n, %l_cont ]
  %cur = load ptr, ptr %pp, align 8
  %cur_i = ptrtoint ptr %cur to i64
  %in_b = icmp ult i64 %cur_i, %end_i
  %more = icmp sle i64 %li, %num_lines
  %go = and i1 %in_b, %more
  br i1 %go, label %l_step, label %read_fnames
l_step:
  call void @beam_decode_operand(ptr %pp, ptr %t_s, ptr %v_s)
  %tag = load i64, ptr %t_s, align 8
  %val = load i64, ptr %v_s, align 8
  ; tag == 2 (atom) is file-index prefix (does not advance line idx); tag == 1 (int) is line num
  %is_file = icmp eq i64 %tag, 2
  br i1 %is_file, label %l_cont, label %l_store
l_store:
  %dst = getelementptr i64, ptr %arr, i64 %li
  store i64 %val, ptr %dst, align 8
  %li1 = add i64 %li, 1
  br label %l_cont
l_cont:
  %li_n = phi i64 [ %li, %l_step ], [ %li1, %l_store ]
  br label %l_loop
read_fnames:
  ; Default filename: "<mod>.erl"
  %mn_p = getelementptr %struct.Module, ptr %mod, i32 0, i32 0
  %mn_a = load i64, ptr %mn_p, align 8
  %mn_len_s = alloca i64, align 8
  %mn_str = call ptr @atom_name(i64 %mn_a, ptr %mn_len_s)
  %mn_len = load i64, ptr %mn_len_s, align 8
  %def_len = add i64 %mn_len, 4
  %def_buf = call ptr @loader_alloc(i64 %def_len)
  call void @xbeam_memcpy(ptr %def_buf, ptr %mn_str, i64 %mn_len)
  %def_ext = getelementptr i8, ptr %def_buf, i64 %mn_len
  call void @xbeam_memcpy(ptr %def_ext, ptr @.s_erl_ext, i64 4)
  ; If num_fnames > 0 and 2+ bytes remain, read first filename string
  %has_fn = icmp sgt i64 %num_fnames, 0
  %fn_cur = load ptr, ptr %pp, align 8
  %fn_i = ptrtoint ptr %fn_cur to i64
  %fn_rem = sub i64 %end_i, %fn_i
  %fn_ok0 = icmp uge i64 %fn_rem, 2
  %fn_go = and i1 %has_fn, %fn_ok0
  br i1 %fn_go, label %fn_read, label %reg_slot
fn_read:
  %fn_len = call i64 @read_u16_be(ptr %fn_cur)
  %fn_rem2 = sub i64 %fn_rem, 2
  %fn_ok1 = icmp ule i64 %fn_len, %fn_rem2
  %fn_gt0 = icmp sgt i64 %fn_len, 0
  %fn_use = and i1 %fn_ok1, %fn_gt0
  br i1 %fn_use, label %fn_copy, label %reg_slot
fn_copy:
  %fn_src = getelementptr i8, ptr %fn_cur, i64 2
  %fn_buf = call ptr @loader_alloc(i64 %fn_len)
  call void @xbeam_memcpy(ptr %fn_buf, ptr %fn_src, i64 %fn_len)
  br label %reg_slot
reg_slot:
  %use_fbuf = phi ptr [ %def_buf, %read_fnames ], [ %def_buf, %fn_read ], [ %fn_buf, %fn_copy ]
  %use_flen = phi i64 [ %def_len, %read_fnames ], [ %def_len, %fn_read ], [ %fn_len, %fn_copy ]
  %idx = atomicrmw add ptr @g_line_cnt, i64 1 monotonic, align 8
  %ok_idx = icmp slt i64 %idx, 256
  br i1 %ok_idx, label %store_slot, label %done
store_slot:
  %mp = getelementptr [256 x ptr], ptr @g_line_mods, i64 0, i64 %idx
  %np = getelementptr [256 x ptr], ptr @g_line_nums, i64 0, i64 %idx
  %cp = getelementptr [256 x i64], ptr @g_line_ncnts, i64 0, i64 %idx
  %fp = getelementptr [256 x ptr], ptr @g_line_fnames, i64 0, i64 %idx
  %lp = getelementptr [256 x i64], ptr @g_line_flens, i64 0, i64 %idx
  store ptr %mod, ptr %mp, align 8
  store ptr %arr, ptr %np, align 8
  store i64 %num_lines, ptr %cp, align 8
  store ptr %use_fbuf, ptr %fp, align 8
  store i64 %use_flen, ptr %lp, align 8
  br label %done
done:
  ret void
}

define i64 @beam_lookup_line(ptr %mod, i64 %line_idx, ptr %out_fname, ptr %out_flen) {
entry:
  store ptr null, ptr %out_fname, align 8
  store i64 0, ptr %out_flen, align 8
  %cnt0 = load i64, ptr @g_line_cnt, align 8
  %cap = icmp sgt i64 %cnt0, 256
  %cnt = select i1 %cap, i64 256, i64 %cnt0
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %i1, %next ]
  %c = icmp slt i64 %i, %cnt
  br i1 %c, label %chk, label %miss
chk:
  %mp = getelementptr [256 x ptr], ptr @g_line_mods, i64 0, i64 %i
  %m = load ptr, ptr %mp, align 8
  %eq = icmp eq ptr %m, %mod
  br i1 %eq, label %found, label %next
next:
  %i1 = add i64 %i, 1
  br label %loop
found:
  %fp = getelementptr [256 x ptr], ptr @g_line_fnames, i64 0, i64 %i
  %lp = getelementptr [256 x i64], ptr @g_line_flens, i64 0, i64 %i
  %fn = load ptr, ptr %fp, align 8
  %fl = load i64, ptr %lp, align 8
  store ptr %fn, ptr %out_fname, align 8
  store i64 %fl, ptr %out_flen, align 8
  %cp = getelementptr [256 x i64], ptr @g_line_ncnts, i64 0, i64 %i
  %nc = load i64, ptr %cp, align 8
  %ge1 = icmp sge i64 %line_idx, 1
  %le = icmp sle i64 %line_idx, %nc
  %ok = and i1 %ge1, %le
  br i1 %ok, label %get_ln, label %miss
get_ln:
  %np = getelementptr [256 x ptr], ptr @g_line_nums, i64 0, i64 %i
  %arr = load ptr, ptr %np, align 8
  %ep = getelementptr i64, ptr %arr, i64 %line_idx
  %ln = load i64, ptr %ep, align 8
  ret i64 %ln
miss:
  ret i64 0
}
