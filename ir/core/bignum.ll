; =============================================================================
; ir/core/bignum.ll — Pure LLVM 23 IR Arbitrary-Precision Signed Bignums
; Target-independent (no target triple / datalayout), opaque pointers only.
; Adheres strictly to docs/ABI.md:
;   Small int:  (val << 4) | 0xF   (signed 60-bit: [-2^59, 2^59 - 1])
;   Pos bignum: boxed (ptr | 2), hdr = (n << 6) | 0x08, limbs[0..n-1] LE u64
;   Neg bignum: boxed (ptr | 2), hdr = (n << 6) | 0x0C, limbs[0..n-1] LE u64
; =============================================================================

declare ptr @heap_alloc(ptr, i64)
declare i64 @hal_write(i32, ptr, i64)

; 512 limbs = 32,768 bits max scratch capacity per operation
; SMALL_MAX =  (1 << 59) - 1 =  576460752303423487
; SMALL_MIN = -(1 << 59)     = -576460752303423488  (magnitude 576460752303423488)

; =============================================================================
; Internal Unpack & Normalization Helpers
; =============================================================================

; Unpack a tagged small-int or boxed bignum into (sign, ptr_to_limbs, num_limbs).
; Returns 1 on success, 0 if not an integer.
define internal i1 @bn_unpack(i64 %term, ptr %out_sign, ptr %out_ptr, ptr %out_n, ptr %tmp1) {
entry:
  %t4 = and i64 %term, 15
  %is_small = icmp eq i64 %t4, 15
  br i1 %is_small, label %do_small, label %chk_box

do_small:
  %v = ashr i64 %term, 4
  %is_z = icmp eq i64 %v, 0
  br i1 %is_z, label %sm_zero, label %sm_nz
sm_zero:
  store i64 0, ptr %out_sign
  store ptr %tmp1, ptr %out_ptr
  store i64 0, ptr %out_n
  ret i1 true
sm_nz:
  %is_neg = icmp slt i64 %v, 0
  %mag_neg = sub i64 0, %v
  %mag = select i1 %is_neg, i64 %mag_neg, i64 %v
  %sgn = select i1 %is_neg, i64 1, i64 0
  store i64 %mag, ptr %tmp1
  store i64 %sgn, ptr %out_sign
  store ptr %tmp1, ptr %out_ptr
  store i64 1, ptr %out_n
  ret i1 true

chk_box:
  %t2 = and i64 %term, 3
  %is_box = icmp eq i64 %t2, 2
  br i1 %is_box, label %do_box, label %bad
do_box:
  %raw = sub i64 %term, 2
  %bp = inttoptr i64 %raw to ptr
  %hdr = load i64, ptr %bp
  %sub = and i64 %hdr, 63
  %is_pos = icmp eq i64 %sub, 8
  %is_neg_b = icmp eq i64 %sub, 12
  %is_big = or i1 %is_pos, %is_neg_b
  br i1 %is_big, label %ok_big, label %bad
ok_big:
  %n = lshr i64 %hdr, 6
  %bsgn = select i1 %is_neg_b, i64 1, i64 0
  %lptr = getelementptr i64, ptr %bp, i64 1
  store i64 %bsgn, ptr %out_sign
  store ptr %lptr, ptr %out_ptr
  store i64 %n, ptr %out_n
  ret i1 true

bad:
  ret i1 false
}

define internal i64 @bn_strip(ptr %limbs, i64 %n) {
entry:
  br label %loop
loop:
  %cur = phi i64 [ %n, %entry ], [ %prev, %check ]
  %gt0 = icmp sgt i64 %cur, 0
  br i1 %gt0, label %check, label %done
check:
  %prev = sub i64 %cur, 1
  %p = getelementptr i64, ptr %limbs, i64 %prev
  %v = load i64, ptr %p
  %z = icmp eq i64 %v, 0
  br i1 %z, label %loop, label %done
done:
  ret i64 %cur
}

define internal void @bn_zero_limbs(ptr %dst, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, %n
  br i1 %c, label %body, label %done
body:
  %p = getelementptr i64, ptr %dst, i64 %i
  store i64 0, ptr %p
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

define internal void @bn_copy_limbs(ptr %dst, ptr %src, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, %n
  br i1 %c, label %body, label %done
body:
  %sp = getelementptr i64, ptr %src, i64 %i
  %v = load i64, ptr %sp
  %dp = getelementptr i64, ptr %dst, i64 %i
  store i64 %v, ptr %dp
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

; =============================================================================
; Exported Constructors: @bignum_from_limbs, @bignum_from_i64
; =============================================================================

define i64 @bignum_from_limbs(ptr %proc, i64 %sign, ptr %limbs, i64 %n) {
entry:
  %len = call i64 @bn_strip(ptr %limbs, i64 %n)
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ret_zero, label %chk1

ret_zero:
  ret i64 15

chk1:
  %is1 = icmp eq i64 %len, 1
  br i1 %is1, label %try_small, label %alloc_big

try_small:
  %v = load i64, ptr %limbs
  %neg = icmp ne i64 %sign, 0
  br i1 %neg, label %try_neg_sm, label %try_pos_sm

try_pos_sm:
  %fits_p = icmp ule i64 %v, 576460752303423487
  br i1 %fits_p, label %ret_pos_sm, label %alloc_big
ret_pos_sm:
  %sp = shl i64 %v, 4
  %tp = or i64 %sp, 15
  ret i64 %tp

try_neg_sm:
  %fits_n = icmp ule i64 %v, 576460752303423488
  br i1 %fits_n, label %ret_neg_sm, label %alloc_big
ret_neg_sm:
  %nv = sub i64 0, %v
  %sn = shl i64 %nv, 4
  %tn = or i64 %sn, 15
  ret i64 %tn

alloc_big:
  %words = add i64 %len, 1
  %hp = call ptr @heap_alloc(ptr %proc, i64 %words)
  %is_n = icmp ne i64 %sign, 0
  %sub = select i1 %is_n, i64 12, i64 8
  %ar = shl i64 %len, 6
  %hdr = or i64 %ar, %sub
  store i64 %hdr, ptr %hp
  %dst = getelementptr i64, ptr %hp, i64 1
  call void @bn_copy_limbs(ptr %dst, ptr %limbs, i64 %len)
  %hi = ptrtoint ptr %hp to i64
  %boxed = or i64 %hi, 2
  ret i64 %boxed
}

define i64 @bignum_from_i64(ptr %proc, i64 %val) {
entry:
  %ge = icmp sge i64 %val, -576460752303423488
  %le = icmp sle i64 %val, 576460752303423487
  %fits = and i1 %ge, %le
  br i1 %fits, label %ret_small, label %make_big
ret_small:
  %s = shl i64 %val, 4
  %t = or i64 %s, 15
  ret i64 %t
make_big:
  %tmp = alloca i64, align 8
  %neg = icmp slt i64 %val, 0
  %nval = sub i64 0, %val
  %mag = select i1 %neg, i64 %nval, i64 %val
  %sgn = select i1 %neg, i64 1, i64 0
  store i64 %mag, ptr %tmp
  %res = call i64 @bignum_from_limbs(ptr %proc, i64 %sgn, ptr %tmp, i64 1)
  ret i64 %res
}

; =============================================================================
; Internal Unsigned Limb Arithmetic (ucmp, uadd, usub, umul, udivrem)
; =============================================================================

define internal i64 @bn_ucmp(ptr %a, i64 %na, ptr %b, i64 %nb) {
entry:
  %lt = icmp slt i64 %na, %nb
  br i1 %lt, label %ret_lt, label %chk_gt
chk_gt:
  %gt = icmp sgt i64 %na, %nb
  br i1 %gt, label %ret_gt, label %loop_init
loop_init:
  %i0 = sub i64 %na, 1
  br label %loop
loop:
  %i = phi i64 [ %i0, %loop_init ], [ %ni, %eq_step ]
  %c = icmp sge i64 %i, 0
  br i1 %c, label %body, label %ret_eq
body:
  %ap = getelementptr i64, ptr %a, i64 %i
  %bp = getelementptr i64, ptr %b, i64 %i
  %av = load i64, ptr %ap
  %bv = load i64, ptr %bp
  %ult = icmp ult i64 %av, %bv
  br i1 %ult, label %ret_lt, label %chk_ugt
chk_ugt:
  %ugt = icmp ugt i64 %av, %bv
  br i1 %ugt, label %ret_gt, label %eq_step
eq_step:
  %ni = sub i64 %i, 1
  br label %loop
ret_lt:
  ret i64 -1
ret_gt:
  ret i64 1
ret_eq:
  ret i64 0
}

define internal i64 @bn_uadd(ptr %a, i64 %na, ptr %b, i64 %nb, ptr %out) {
entry:
  %ag = icmp sgt i64 %na, %nb
  %mx = select i1 %ag, i64 %na, i64 %nb
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %do_sum ]
  %carry = phi i128 [ 0, %entry ], [ %ncarry, %do_sum ]
  %c = icmp slt i64 %i, %mx
  br i1 %c, label %body, label %fin
body:
  %ha = icmp slt i64 %i, %na
  br i1 %ha, label %la, label %za
la:
  %ap = getelementptr i64, ptr %a, i64 %i
  %av0 = load i64, ptr %ap
  br label %gb
za:
  br label %gb
gb:
  %av = phi i64 [ %av0, %la ], [ 0, %za ]
  %hb = icmp slt i64 %i, %nb
  br i1 %hb, label %lb, label %zb
lb:
  %bp = getelementptr i64, ptr %b, i64 %i
  %bv0 = load i64, ptr %bp
  br label %do_sum
zb:
  br label %do_sum
do_sum:
  %bv = phi i64 [ %bv0, %lb ], [ 0, %zb ]
  %a128 = zext i64 %av to i128
  %b128 = zext i64 %bv to i128
  %s0 = add i128 %a128, %b128
  %s1 = add i128 %s0, %carry
  %lo = trunc i128 %s1 to i64
  %ncarry = lshr i128 %s1, 64
  %op = getelementptr i64, ptr %out, i64 %i
  store i64 %lo, ptr %op
  %ni = add i64 %i, 1
  br label %loop
fin:
  %has_c = icmp ne i128 %carry, 0
  br i1 %has_c, label %store_c, label %ret_mx
store_c:
  %cl = trunc i128 %carry to i64
  %cp = getelementptr i64, ptr %out, i64 %mx
  store i64 %cl, ptr %cp
  %mx1 = add i64 %mx, 1
  ret i64 %mx1
ret_mx:
  ret i64 %mx
}

; Assumes a >= b
define internal i64 @bn_usub(ptr %a, i64 %na, ptr %b, i64 %nb, ptr %out) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %do_sub ]
  %borrow = phi i128 [ 0, %entry ], [ %nborrow, %do_sub ]
  %c = icmp slt i64 %i, %na
  br i1 %c, label %body, label %fin
body:
  %ap = getelementptr i64, ptr %a, i64 %i
  %av = load i64, ptr %ap
  %hb = icmp slt i64 %i, %nb
  br i1 %hb, label %lb, label %zb
lb:
  %bp = getelementptr i64, ptr %b, i64 %i
  %bv0 = load i64, ptr %bp
  br label %do_sub
zb:
  br label %do_sub
do_sub:
  %bv = phi i64 [ %bv0, %lb ], [ 0, %zb ]
  %a128 = zext i64 %av to i128
  %b128 = zext i64 %bv to i128
  %sub0 = add i128 %b128, %borrow
  %lt = icmp ult i128 %a128, %sub0
  %a_ext = add i128 %a128, 18446744073709551616
  %a_use = select i1 %lt, i128 %a_ext, i128 %a128
  %diff = sub i128 %a_use, %sub0
  %lo = trunc i128 %diff to i64
  %nborrow = select i1 %lt, i128 1, i128 0
  %op = getelementptr i64, ptr %out, i64 %i
  store i64 %lo, ptr %op
  %ni = add i64 %i, 1
  br label %loop
fin:
  %len = call i64 @bn_strip(ptr %out, i64 %na)
  ret i64 %len
}

define internal i64 @bn_umul(ptr %a, i64 %na, ptr %b, i64 %nb, ptr %out) {
entry:
  %tot = add i64 %na, %nb
  call void @bn_zero_limbs(ptr %out, i64 %tot)
  br label %oloop
oloop:
  %i = phi i64 [ 0, %entry ], [ %ni, %onext ]
  %oc = icmp slt i64 %i, %na
  br i1 %oc, label %obody, label %done
obody:
  %ap = getelementptr i64, ptr %a, i64 %i
  %av = load i64, ptr %ap
  %a128 = zext i64 %av to i128
  br label %iloop
iloop:
  %j = phi i64 [ 0, %obody ], [ %nj, %ibody ]
  %carry = phi i128 [ 0, %obody ], [ %ncarry, %ibody ]
  %ic = icmp slt i64 %j, %nb
  br i1 %ic, label %ibody, label %onext
ibody:
  %bp = getelementptr i64, ptr %b, i64 %j
  %bv = load i64, ptr %bp
  %b128 = zext i64 %bv to i128
  %ij = add i64 %i, %j
  %op = getelementptr i64, ptr %out, i64 %ij
  %ov = load i64, ptr %op
  %o128 = zext i64 %ov to i128
  %prod = mul i128 %a128, %b128
  %s0 = add i128 %prod, %o128
  %s1 = add i128 %s0, %carry
  %lo = trunc i128 %s1 to i64
  %ncarry = lshr i128 %s1, 64
  store i64 %lo, ptr %op
  %nj = add i64 %j, 1
  br label %iloop
onext:
  %inb = add i64 %i, %nb
  %cp = getelementptr i64, ptr %out, i64 %inb
  %cv = load i64, ptr %cp
  %c128 = zext i64 %cv to i128
  %cs = add i128 %c128, %carry
  %clo = trunc i128 %cs to i64
  store i64 %clo, ptr %cp
  %ni = add i64 %i, 1
  br label %oloop
done:
  %len = call i64 @bn_strip(ptr %out, i64 %tot)
  ret i64 %len
}

; Pure-IR 128-by-64 unsigned division (requires hi < d; zero compiler-rt calls).
define internal i64 @bn_udiv128_by_64(i64 %hi, i64 %lo, i64 %d, ptr %rem_out) {
entry:
  br label %loop
loop:
  %bit = phi i64 [ 63, %entry ], [ %nbit, %next ]
  %rem = phi i64 [ %hi, %entry ], [ %nrem, %next ]
  %q   = phi i64 [ 0, %entry ], [ %nq, %next ]
  %c   = icmp sge i64 %bit, 0
  br i1 %c, label %body, label %done
body:
  %ovf  = lshr i64 %rem, 63
  %rsh  = shl i64 %rem, 1
  %lsh  = lshr i64 %lo, %bit
  %lbit = and i64 %lsh, 1
  %r1   = or i64 %rsh, %lbit
  %has_ovf = icmp ne i64 %ovf, 0
  %ge_d    = icmp uge i64 %r1, %d
  %take    = or i1 %has_ovf, %ge_d
  %r_sub   = sub i64 %r1, %d
  %q_mask  = shl i64 1, %bit
  %q_set   = or i64 %q, %q_mask
  %nrem    = select i1 %take, i64 %r_sub, i64 %r1
  %nq      = select i1 %take, i64 %q_set, i64 %q
  br label %next
next:
  %nbit = sub i64 %bit, 1
  br label %loop
done:
  store i64 %rem, ptr %rem_out
  ret i64 %q
}

; Single-limb unsigned divide: out_q = a / d, returns remainder (u64).
define internal i64 @bn_udiv_limb(ptr %a, i64 %na, i64 %d, ptr %out_q, ptr %out_qn) {
entry:
  %rem_slot = alloca i64, align 8
  %i0 = sub i64 %na, 1
  br label %loop
loop:
  %i = phi i64 [ %i0, %entry ], [ %ni, %body ]
  %rem = phi i64 [ 0, %entry ], [ %nrem, %body ]
  %c = icmp sge i64 %i, 0
  br i1 %c, label %body, label %done
body:
  %ap = getelementptr i64, ptr %a, i64 %i
  %av = load i64, ptr %ap
  %q64 = call i64 @bn_udiv128_by_64(i64 %rem, i64 %av, i64 %d, ptr %rem_slot)
  %nrem = load i64, ptr %rem_slot
  %qp = getelementptr i64, ptr %out_q, i64 %i
  store i64 %q64, ptr %qp
  %ni = sub i64 %i, 1
  br label %loop
done:
  %qn = call i64 @bn_strip(ptr %out_q, i64 %na)
  store i64 %qn, ptr %out_qn
  ret i64 %rem
}

; Shift limb array left by 1 bit and OR in low bit (0 or 1); returns new length.
define internal i64 @bn_shl1_or(ptr %a, i64 %na, i64 %bit) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %carry = phi i64 [ %bit, %entry ], [ %ncarry, %body ]
  %c = icmp slt i64 %i, %na
  br i1 %c, label %body, label %fin
body:
  %p = getelementptr i64, ptr %a, i64 %i
  %v = load i64, ptr %p
  %ncarry = lshr i64 %v, 63
  %sh = shl i64 %v, 1
  %nv = or i64 %sh, %carry
  store i64 %nv, ptr %p
  %ni = add i64 %i, 1
  br label %loop
fin:
  %hc = icmp ne i64 %carry, 0
  br i1 %hc, label %push_c, label %ret_na
push_c:
  %cp = getelementptr i64, ptr %a, i64 %na
  store i64 %carry, ptr %cp
  %na1 = add i64 %na, 1
  ret i64 %na1
ret_na:
  ret i64 %na
}

; Exact arbitrary-precision unsigned divrem: u = q*v + r (v != 0).
define internal void @bn_udivrem(ptr %u, i64 %nu, ptr %v, i64 %nv,
                                 ptr %q_out, ptr %qn_out, ptr %r_out, ptr %rn_out) {
entry:
  %cmp = call i64 @bn_ucmp(ptr %u, i64 %nu, ptr %v, i64 %nv)
  %lt = icmp slt i64 %cmp, 0
  br i1 %lt, label %u_lt_v, label %chk_v1

u_lt_v:
  store i64 0, ptr %qn_out
  call void @bn_copy_limbs(ptr %r_out, ptr %u, i64 %nu)
  store i64 %nu, ptr %rn_out
  ret void

chk_v1:
  %is1 = icmp eq i64 %nv, 1
  br i1 %is1, label %fast_v1, label %long_div

fast_v1:
  %v0 = load i64, ptr %v
  %rem0 = call i64 @bn_udiv_limb(ptr %u, i64 %nu, i64 %v0, ptr %q_out, ptr %qn_out)
  %rz = icmp eq i64 %rem0, 0
  br i1 %rz, label %r_is_0, label %r_is_1
r_is_0:
  store i64 0, ptr %rn_out
  ret void
r_is_1:
  store i64 %rem0, ptr %r_out
  store i64 1, ptr %rn_out
  ret void

long_div:
  call void @bn_zero_limbs(ptr %q_out, i64 %nu)
  ; Compute total bits of u: nu*64
  %total_bits = shl i64 %nu, 6
  %b0 = sub i64 %total_bits, 1
  br label %bloop

bloop:
  %bit = phi i64 [ %b0, %long_div ], [ %nbit, %bnext ]
  %rn  = phi i64 [ 0, %long_div ], [ %rn2, %bnext ]
  %bc = icmp sge i64 %bit, 0
  br i1 %bc, label %bbody, label %bdone

bbody:
  %widx = lshr i64 %bit, 6
  %bidx = and i64 %bit, 63
  %up = getelementptr i64, ptr %u, i64 %widx
  %uv = load i64, ptr %up
  %us = lshr i64 %uv, %bidx
  %ubit = and i64 %us, 1
  %rn1 = call i64 @bn_shl1_or(ptr %r_out, i64 %rn, i64 %ubit)
  %rc = call i64 @bn_ucmp(ptr %r_out, i64 %rn1, ptr %v, i64 %nv)
  %ge = icmp sge i64 %rc, 0
  br i1 %ge, label %do_sub, label %no_sub

do_sub:
  %rn_sub = call i64 @bn_usub(ptr %r_out, i64 %rn1, ptr %v, i64 %nv, ptr %r_out)
  %qp = getelementptr i64, ptr %q_out, i64 %widx
  %qv = load i64, ptr %qp
  %mask = shl i64 1, %bidx
  %nqv = or i64 %qv, %mask
  store i64 %nqv, ptr %qp
  br label %bnext

no_sub:
  br label %bnext

bnext:
  %rn2 = phi i64 [ %rn_sub, %do_sub ], [ %rn1, %no_sub ]
  %nbit = sub i64 %bit, 1
  br label %bloop

bdone:
  %qn = call i64 @bn_strip(ptr %q_out, i64 %nu)
  store i64 %qn, ptr %qn_out
  store i64 %rn, ptr %rn_out
  ret void
}

; =============================================================================
; Exported Signed Arithmetic: add, sub, mul, div, rem, neg, abs, cmp
; =============================================================================

define internal i64 @bn_add_signed(ptr %proc, i64 %sa, ptr %pa, i64 %na,
                                   i64 %sb, ptr %pb, i64 %nb) {
entry:
  %out = alloca [520 x i64], align 8
  %same = icmp eq i64 %sa, %sb
  br i1 %same, label %do_add, label %do_diff
do_add:
  %n1 = call i64 @bn_uadd(ptr %pa, i64 %na, ptr %pb, i64 %nb, ptr %out)
  %r1 = call i64 @bignum_from_limbs(ptr %proc, i64 %sa, ptr %out, i64 %n1)
  ret i64 %r1
do_diff:
  %cmp = call i64 @bn_ucmp(ptr %pa, i64 %na, ptr %pb, i64 %nb)
  %eq = icmp eq i64 %cmp, 0
  br i1 %eq, label %ret_z, label %chk_ge
ret_z:
  ret i64 15
chk_ge:
  %ag = icmp sgt i64 %cmp, 0
  br i1 %ag, label %a_gt_b, label %b_gt_a
a_gt_b:
  %n2 = call i64 @bn_usub(ptr %pa, i64 %na, ptr %pb, i64 %nb, ptr %out)
  %r2 = call i64 @bignum_from_limbs(ptr %proc, i64 %sa, ptr %out, i64 %n2)
  ret i64 %r2
b_gt_a:
  %n3 = call i64 @bn_usub(ptr %pb, i64 %nb, ptr %pa, i64 %na, ptr %out)
  %r3 = call i64 @bignum_from_limbs(ptr %proc, i64 %sb, ptr %out, i64 %n3)
  ret i64 %r3
}

define i64 @bignum_add(ptr %proc, i64 %a, i64 %b) {
entry:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %sb = alloca i64, align 8
  %pb = alloca ptr, align 8
  %nb = alloca i64, align 8
  %tb = alloca i64, align 8
  %oa = call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  %ob = call i1 @bn_unpack(i64 %b, ptr %sb, ptr %pb, ptr %nb, ptr %tb)
  %ok = and i1 %oa, %ob
  br i1 %ok, label %go, label %bad
bad:
  ret i64 0
go:
  %sav = load i64, ptr %sa
  %pav = load ptr, ptr %pa
  %nav = load i64, ptr %na
  %sbv = load i64, ptr %sb
  %pbv = load ptr, ptr %pb
  %nbv = load i64, ptr %nb
  %r = call i64 @bn_add_signed(ptr %proc, i64 %sav, ptr %pav, i64 %nav, i64 %sbv, ptr %pbv, i64 %nbv)
  ret i64 %r
}

define i64 @bignum_sub(ptr %proc, i64 %a, i64 %b) {
entry:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %sb = alloca i64, align 8
  %pb = alloca ptr, align 8
  %nb = alloca i64, align 8
  %tb = alloca i64, align 8
  %oa = call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  %ob = call i1 @bn_unpack(i64 %b, ptr %sb, ptr %pb, ptr %nb, ptr %tb)
  %ok = and i1 %oa, %ob
  br i1 %ok, label %go, label %bad
bad:
  ret i64 0
go:
  %sav = load i64, ptr %sa
  %pav = load ptr, ptr %pa
  %nav = load i64, ptr %na
  %sbv0 = load i64, ptr %sb
  %pbv = load ptr, ptr %pb
  %nbv = load i64, ptr %nb
  %sbv = xor i64 %sbv0, 1
  %r = call i64 @bn_add_signed(ptr %proc, i64 %sav, ptr %pav, i64 %nav, i64 %sbv, ptr %pbv, i64 %nbv)
  ret i64 %r
}

define i64 @bignum_mul(ptr %proc, i64 %a, i64 %b) {
entry:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %sb = alloca i64, align 8
  %pb = alloca ptr, align 8
  %nb = alloca i64, align 8
  %tb = alloca i64, align 8
  %out = alloca [1024 x i64], align 8
  %oa = call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  %ob = call i1 @bn_unpack(i64 %b, ptr %sb, ptr %pb, ptr %nb, ptr %tb)
  %ok = and i1 %oa, %ob
  br i1 %ok, label %go, label %bad
bad:
  ret i64 0
go:
  %nav = load i64, ptr %na
  %nbv = load i64, ptr %nb
  %za = icmp eq i64 %nav, 0
  %zb = icmp eq i64 %nbv, 0
  %zz = or i1 %za, %zb
  br i1 %zz, label %ret_z, label %do_mul
ret_z:
  ret i64 15
do_mul:
  %sav = load i64, ptr %sa
  %pav = load ptr, ptr %pa
  %sbv = load i64, ptr %sb
  %pbv = load ptr, ptr %pb
  %rsgn = xor i64 %sav, %sbv
  %rn = call i64 @bn_umul(ptr %pav, i64 %nav, ptr %pbv, i64 %nbv, ptr %out)
  %res = call i64 @bignum_from_limbs(ptr %proc, i64 %rsgn, ptr %out, i64 %rn)
  ret i64 %res
}

define i64 @bignum_div(ptr %proc, i64 %a, i64 %b) {
entry:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %sb = alloca i64, align 8
  %pb = alloca ptr, align 8
  %nb = alloca i64, align 8
  %tb = alloca i64, align 8
  %q  = alloca [520 x i64], align 8
  %r  = alloca [520 x i64], align 8
  %qn = alloca i64, align 8
  %rn = alloca i64, align 8
  %oa = call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  %ob = call i1 @bn_unpack(i64 %b, ptr %sb, ptr %pb, ptr %nb, ptr %tb)
  %ok = and i1 %oa, %ob
  br i1 %ok, label %chk_z, label %bad
bad:
  ret i64 0
chk_z:
  %nbv = load i64, ptr %nb
  %bz = icmp eq i64 %nbv, 0
  br i1 %bz, label %bad, label %go
go:
  %nav = load i64, ptr %na
  %az = icmp eq i64 %nav, 0
  br i1 %az, label %ret_z, label %do_div
ret_z:
  ret i64 15
do_div:
  %sav = load i64, ptr %sa
  %pav = load ptr, ptr %pa
  %sbv = load i64, ptr %sb
  %pbv = load ptr, ptr %pb
  call void @bn_udivrem(ptr %pav, i64 %nav, ptr %pbv, i64 %nbv, ptr %q, ptr %qn, ptr %r, ptr %rn)
  %qnv = load i64, ptr %qn
  %qsgn = xor i64 %sav, %sbv
  %res = call i64 @bignum_from_limbs(ptr %proc, i64 %qsgn, ptr %q, i64 %qnv)
  ret i64 %res
}

define i64 @bignum_rem(ptr %proc, i64 %a, i64 %b) {
entry:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %sb = alloca i64, align 8
  %pb = alloca ptr, align 8
  %nb = alloca i64, align 8
  %tb = alloca i64, align 8
  %q  = alloca [520 x i64], align 8
  %r  = alloca [520 x i64], align 8
  %qn = alloca i64, align 8
  %rn = alloca i64, align 8
  %oa = call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  %ob = call i1 @bn_unpack(i64 %b, ptr %sb, ptr %pb, ptr %nb, ptr %tb)
  %ok = and i1 %oa, %ob
  br i1 %ok, label %chk_z, label %bad
bad:
  ret i64 0
chk_z:
  %nbv = load i64, ptr %nb
  %bz = icmp eq i64 %nbv, 0
  br i1 %bz, label %bad, label %go
go:
  %nav = load i64, ptr %na
  %az = icmp eq i64 %nav, 0
  br i1 %az, label %ret_z, label %do_rem
ret_z:
  ret i64 15
do_rem:
  %sav = load i64, ptr %sa
  %pav = load ptr, ptr %pa
  %pbv = load ptr, ptr %pb
  call void @bn_udivrem(ptr %pav, i64 %nav, ptr %pbv, i64 %nbv, ptr %q, ptr %qn, ptr %r, ptr %rn)
  %rnv = load i64, ptr %rn
  %res = call i64 @bignum_from_limbs(ptr %proc, i64 %sav, ptr %r, i64 %rnv)
  ret i64 %res
}

define i64 @bignum_neg(ptr %proc, i64 %a) {
entry:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %oa = call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  br i1 %oa, label %go, label %bad
bad:
  ret i64 0
go:
  %sav = load i64, ptr %sa
  %pav = load ptr, ptr %pa
  %nav = load i64, ptr %na
  %nsgn = xor i64 %sav, 1
  %res = call i64 @bignum_from_limbs(ptr %proc, i64 %nsgn, ptr %pav, i64 %nav)
  ret i64 %res
}

define i64 @bignum_abs(ptr %proc, i64 %a) {
entry:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %oa = call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  br i1 %oa, label %go, label %bad
bad:
  ret i64 0
go:
  %pav = load ptr, ptr %pa
  %nav = load i64, ptr %na
  %res = call i64 @bignum_from_limbs(ptr %proc, i64 0, ptr %pav, i64 %nav)
  ret i64 %res
}

define i64 @bignum_cmp(i64 %a, i64 %b) {
entry:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %sb = alloca i64, align 8
  %pb = alloca ptr, align 8
  %nb = alloca i64, align 8
  %tb = alloca i64, align 8
  call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  call i1 @bn_unpack(i64 %b, ptr %sb, ptr %pb, ptr %nb, ptr %tb)
  %sav = load i64, ptr %sa
  %pav = load ptr, ptr %pa
  %nav = load i64, ptr %na
  %sbv = load i64, ptr %sb
  %pbv = load ptr, ptr %pb
  %nbv = load i64, ptr %nb
  %za = icmp eq i64 %nav, 0
  %zb = icmp eq i64 %nbv, 0
  %s1 = select i1 %za, i64 0, i64 %sav
  %s2 = select i1 %zb, i64 0, i64 %sbv
  %diff_sgn = icmp ne i64 %s1, %s2
  br i1 %diff_sgn, label %ret_sgn, label %same_sgn
ret_sgn:
  %a_neg = icmp ne i64 %s1, 0
  %rs = select i1 %a_neg, i64 -1, i64 1
  ret i64 %rs
same_sgn:
  %c = call i64 @bn_ucmp(ptr %pav, i64 %nav, ptr %pbv, i64 %nbv)
  %both_neg = icmp ne i64 %s1, 0
  %nc = sub i64 0, %c
  %r = select i1 %both_neg, i64 %nc, i64 %c
  ret i64 %r
}

; =============================================================================
; Two's Complement Bitwise Ops: band, bor, bxor, bnot, bsl, bsr
; =============================================================================

; Convert sign-magnitude (sign, src[0..n-1]) into L-limb two's complement in dst[0..L-1].
define internal void @bn_to_twos(i64 %sign, ptr %src, i64 %n, ptr %dst, i64 %L) {
entry:
  call void @bn_zero_limbs(ptr %dst, i64 %L)
  call void @bn_copy_limbs(ptr %dst, ptr %src, i64 %n)
  %neg = icmp ne i64 %sign, 0
  br i1 %neg, label %neg_loop, label %done
neg_loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %neg_body ]
  %carry = phi i128 [ 1, %entry ], [ %ncarry, %neg_body ]
  %c = icmp slt i64 %i, %L
  br i1 %c, label %neg_body, label %done
neg_body:
  %p = getelementptr i64, ptr %dst, i64 %i
  %v = load i64, ptr %p
  %inv = xor i64 %v, -1
  %i128 = zext i64 %inv to i128
  %s = add i128 %i128, %carry
  %lo = trunc i128 %s to i64
  %ncarry = lshr i128 %s, 64
  store i64 %lo, ptr %p
  %ni = add i64 %i, 1
  br label %neg_loop
done:
  ret void
}

; op: 0=band, 1=bor, 2=bxor
define internal i64 @bn_bitop(ptr %proc, i64 %a, i64 %b, i32 %op) {
entry:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %sb = alloca i64, align 8
  %pb = alloca ptr, align 8
  %nb = alloca i64, align 8
  %tb = alloca i64, align 8
  %tw_a = alloca [520 x i64], align 8
  %tw_b = alloca [520 x i64], align 8
  %res  = alloca [520 x i64], align 8
  %oa = call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  %ob = call i1 @bn_unpack(i64 %b, ptr %sb, ptr %pb, ptr %nb, ptr %tb)
  %ok = and i1 %oa, %ob
  br i1 %ok, label %go, label %bad
bad:
  ret i64 0
go:
  %sav = load i64, ptr %sa
  %pav = load ptr, ptr %pa
  %nav = load i64, ptr %na
  %sbv = load i64, ptr %sb
  %pbv = load ptr, ptr %pb
  %nbv = load i64, ptr %nb
  %ag = icmp sgt i64 %nav, %nbv
  %mx = select i1 %ag, i64 %nav, i64 %nbv
  %L = add i64 %mx, 1
  call void @bn_to_twos(i64 %sav, ptr %pav, i64 %nav, ptr %tw_a, i64 %L)
  call void @bn_to_twos(i64 %sbv, ptr %pbv, i64 %nbv, ptr %tw_b, i64 %L)
  br label %loop
loop:
  %i = phi i64 [ 0, %go ], [ %ni, %store_r ]
  %c = icmp slt i64 %i, %L
  br i1 %c, label %body, label %fin
body:
  %ap = getelementptr i64, ptr %tw_a, i64 %i
  %bp = getelementptr i64, ptr %tw_b, i64 %i
  %av = load i64, ptr %ap
  %bv = load i64, ptr %bp
  %is_and = icmp eq i32 %op, 0
  br i1 %is_and, label %do_and, label %chk_or
do_and:
  %va = and i64 %av, %bv
  br label %store_r
chk_or:
  %is_or = icmp eq i32 %op, 1
  br i1 %is_or, label %do_or, label %do_xor
do_or:
  %vo = or i64 %av, %bv
  br label %store_r
do_xor:
  %vx = xor i64 %av, %bv
  br label %store_r
store_r:
  %rv = phi i64 [ %va, %do_and ], [ %vo, %do_or ], [ %vx, %do_xor ]
  %rp = getelementptr i64, ptr %res, i64 %i
  store i64 %rv, ptr %rp
  %ni = add i64 %i, 1
  br label %loop
fin:
  %top_i = sub i64 %L, 1
  %top_p = getelementptr i64, ptr %res, i64 %top_i
  %top_v = load i64, ptr %top_p
  %is_neg = icmp slt i64 %top_v, 0
  br i1 %is_neg, label %conv_neg, label %conv_pos
conv_pos:
  %rp_term = call i64 @bignum_from_limbs(ptr %proc, i64 0, ptr %res, i64 %L)
  ret i64 %rp_term
conv_neg:
  ; Two's complement negate res[0..L-1] back to positive magnitude
  call void @bn_to_twos(i64 1, ptr %res, i64 %L, ptr %tw_a, i64 %L)
  %rn_term = call i64 @bignum_from_limbs(ptr %proc, i64 1, ptr %tw_a, i64 %L)
  ret i64 %rn_term
}

define i64 @bignum_band(ptr %proc, i64 %a, i64 %b) {
entry:
  %r = call i64 @bn_bitop(ptr %proc, i64 %a, i64 %b, i32 0)
  ret i64 %r
}

define i64 @bignum_bor(ptr %proc, i64 %a, i64 %b) {
entry:
  %r = call i64 @bn_bitop(ptr %proc, i64 %a, i64 %b, i32 1)
  ret i64 %r
}

define i64 @bignum_bxor(ptr %proc, i64 %a, i64 %b) {
entry:
  %r = call i64 @bn_bitop(ptr %proc, i64 %a, i64 %b, i32 2)
  ret i64 %r
}

define i64 @bignum_bnot(ptr %proc, i64 %a) {
entry:
  ; bnot(a) = -(a + 1)
  %one = add i64 0, 31  ; (1 << 4) | 0xF = 31
  %ap1 = call i64 @bignum_add(ptr %proc, i64 %a, i64 %one)
  %z = icmp eq i64 %ap1, 0
  br i1 %z, label %bad, label %neg
bad:
  ret i64 0
neg:
  %r = call i64 @bignum_neg(ptr %proc, i64 %ap1)
  ret i64 %r
}

define i64 @bignum_bsl(ptr %proc, i64 %a, i64 %shift) {
entry:
  %is_neg = icmp slt i64 %shift, 0
  br i1 %is_neg, label %do_right, label %do_left
do_right:
  %ns = sub i64 0, %shift
  %rr = call i64 @bignum_bsr(ptr %proc, i64 %a, i64 %ns)
  ret i64 %rr
do_left:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %out = alloca [520 x i64], align 8
  %oa = call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  br i1 %oa, label %go, label %bad
bad:
  ret i64 0
go:
  %nav = load i64, ptr %na
  %az = icmp eq i64 %nav, 0
  br i1 %az, label %ret_z, label %sh_ok
ret_z:
  ret i64 15
sh_ok:
  %ws = lshr i64 %shift, 6
  %bs = and i64 %shift, 63
  %tot = add i64 %nav, %ws
  %tot1 = add i64 %tot, 1
  %oob = icmp sgt i64 %tot1, 512
  br i1 %oob, label %bad, label %sh_run
sh_run:
  call void @bn_zero_limbs(ptr %out, i64 %tot1)
  %sav = load i64, ptr %sa
  %pav = load ptr, ptr %pa
  %bs0 = icmp eq i64 %bs, 0
  br i1 %bs0, label %copy_only, label %shift_loop
copy_only:
  %dst0 = getelementptr i64, ptr %out, i64 %ws
  call void @bn_copy_limbs(ptr %dst0, ptr %pav, i64 %nav)
  %r0 = call i64 @bignum_from_limbs(ptr %proc, i64 %sav, ptr %out, i64 %tot)
  ret i64 %r0
shift_loop:
  %rbs = sub i64 64, %bs
  br label %sloop
sloop:
  %i = phi i64 [ 0, %shift_loop ], [ %ni, %sbody ]
  %carry = phi i64 [ 0, %shift_loop ], [ %ncarry, %sbody ]
  %c = icmp slt i64 %i, %nav
  br i1 %c, label %sbody, label %sfin
sbody:
  %ap = getelementptr i64, ptr %pav, i64 %i
  %av = load i64, ptr %ap
  %lo = shl i64 %av, %bs
  %nv = or i64 %lo, %carry
  %ncarry = lshr i64 %av, %rbs
  %oi = add i64 %i, %ws
  %op = getelementptr i64, ptr %out, i64 %oi
  store i64 %nv, ptr %op
  %ni = add i64 %i, 1
  br label %sloop
sfin:
  %cp = getelementptr i64, ptr %out, i64 %tot
  store i64 %carry, ptr %cp
  %r1 = call i64 @bignum_from_limbs(ptr %proc, i64 %sav, ptr %out, i64 %tot1)
  ret i64 %r1
}

define i64 @bignum_bsr(ptr %proc, i64 %a, i64 %shift) {
entry:
  %is_neg = icmp slt i64 %shift, 0
  br i1 %is_neg, label %do_left, label %do_right
do_left:
  %ns = sub i64 0, %shift
  %rl = call i64 @bignum_bsl(ptr %proc, i64 %a, i64 %ns)
  ret i64 %rl
do_right:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %out = alloca [520 x i64], align 8
  %oa = call i1 @bn_unpack(i64 %a, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  br i1 %oa, label %go, label %bad
bad:
  ret i64 0
go:
  %sav = load i64, ptr %sa
  %pav = load ptr, ptr %pa
  %nav = load i64, ptr %na
  %az = icmp eq i64 %nav, 0
  br i1 %az, label %ret_z, label %chk_all
ret_z:
  ret i64 15
chk_all:
  %ws = lshr i64 %shift, 6
  %bs = and i64 %shift, 63
  %all_out = icmp sge i64 %ws, %nav
  br i1 %all_out, label %shifted_all, label %do_shift
shifted_all:
  ; Positive -> 0; Negative -> -1
  %neg_all = icmp ne i64 %sav, 0
  %res_all = select i1 %neg_all, i64 -1, i64 15  ; (-1 << 4) | 0xF = -1
  ret i64 %res_all
do_shift:
  ; Check if any shifted-out bits are non-zero (for negative rounding toward -inf)
  br label %chk_low_w
chk_low_w:
  %li = phi i64 [ 0, %do_shift ], [ %nli, %lw_body ]
  %lany = phi i1 [ false, %do_shift ], [ %nlany, %lw_body ]
  %lc = icmp slt i64 %li, %ws
  br i1 %lc, label %lw_body, label %chk_low_b
lw_body:
  %lp = getelementptr i64, ptr %pav, i64 %li
  %lv = load i64, ptr %lp
  %lnz = icmp ne i64 %lv, 0
  %nlany = or i1 %lany, %lnz
  %nli = add i64 %li, 1
  br label %chk_low_w
chk_low_b:
  %has_bs = icmp ne i64 %bs, 0
  br i1 %has_bs, label %chk_bs_bits, label %no_bs_bits
chk_bs_bits:
  %wp = getelementptr i64, ptr %pav, i64 %ws
  %wv = load i64, ptr %wp
  %bmask0 = shl i64 1, %bs
  %bmask = sub i64 %bmask0, 1
  %brem = and i64 %wv, %bmask
  %bnz = icmp ne i64 %brem, 0
  %any_lost1 = or i1 %lany, %bnz
  br label %shift_mag
no_bs_bits:
  br label %shift_mag
shift_mag:
  %any_lost = phi i1 [ %any_lost1, %chk_bs_bits ], [ %lany, %no_bs_bits ]
  %out_n = sub i64 %nav, %ws
  %bs0 = icmp eq i64 %bs, 0
  br i1 %bs0, label %r_copy, label %r_loop_init
r_copy:
  %src0 = getelementptr i64, ptr %pav, i64 %ws
  call void @bn_copy_limbs(ptr %out, ptr %src0, i64 %out_n)
  br label %r_round
r_loop_init:
  %lbs = sub i64 64, %bs
  br label %r_loop
r_loop:
  %ri = phi i64 [ 0, %r_loop_init ], [ %nri, %r_store ]
  %rc = icmp slt i64 %ri, %out_n
  br i1 %rc, label %r_body, label %r_round
r_body:
  %si = add i64 %ri, %ws
  %sp = getelementptr i64, ptr %pav, i64 %si
  %sv = load i64, ptr %sp
  %lo = lshr i64 %sv, %bs
  %si1 = add i64 %si, 1
  %has_hi = icmp slt i64 %si1, %nav
  br i1 %has_hi, label %r_hi, label %r_nohi
r_hi:
  %hp = getelementptr i64, ptr %pav, i64 %si1
  %hv = load i64, ptr %hp
  %hi = shl i64 %hv, %lbs
  %comb = or i64 %lo, %hi
  br label %r_store
r_nohi:
  br label %r_store
r_store:
  %rv = phi i64 [ %comb, %r_hi ], [ %lo, %r_nohi ]
  %op = getelementptr i64, ptr %out, i64 %ri
  store i64 %rv, ptr %op
  %nri = add i64 %ri, 1
  br label %r_loop
r_round:
  %neg = icmp ne i64 %sav, 0
  %need_inc = and i1 %neg, %any_lost
  br i1 %need_inc, label %do_inc, label %r_done
do_inc:
  %one_limb = alloca i64, align 8
  store i64 1, ptr %one_limb
  %out2 = alloca [520 x i64], align 8
  %n_inc = call i64 @bn_uadd(ptr %out, i64 %out_n, ptr %one_limb, i64 1, ptr %out2)
  %res_inc = call i64 @bignum_from_limbs(ptr %proc, i64 1, ptr %out2, i64 %n_inc)
  ret i64 %res_inc
r_done:
  %res = call i64 @bignum_from_limbs(ptr %proc, i64 %sav, ptr %out, i64 %out_n)
  ret i64 %res
}

; =============================================================================
; Formatting, Parsing & Printing: to_chars, from_str, print
; =============================================================================

define i64 @bignum_to_chars(i64 %term, i64 %base, ptr %out_buf, i64 %buf_cap) {
entry:
  %b_lo = icmp sge i64 %base, 2
  %b_hi = icmp sle i64 %base, 36
  %cap_ok = icmp sgt i64 %buf_cap, 0
  %ok0 = and i1 %b_lo, %b_hi
  %ok1 = and i1 %ok0, %cap_ok
  br i1 %ok1, label %unpack, label %bad
bad:
  ret i64 0
unpack:
  %sa = alloca i64, align 8
  %pa = alloca ptr, align 8
  %na = alloca i64, align 8
  %ta = alloca i64, align 8
  %work = alloca [520 x i64], align 8
  %wn   = alloca i64, align 8
  %rev  = alloca [4096 x i8], align 1
  %oa = call i1 @bn_unpack(i64 %term, ptr %sa, ptr %pa, ptr %na, ptr %ta)
  br i1 %oa, label %go, label %bad
go:
  %nav = load i64, ptr %na
  %is0 = icmp eq i64 %nav, 0
  br i1 %is0, label %ret_zero, label %div_init
ret_zero:
  store i8 48, ptr %out_buf
  ret i64 1
div_init:
  %pav = load ptr, ptr %pa
  call void @bn_copy_limbs(ptr %work, ptr %pav, i64 %nav)
  br label %dloop
dloop:
  %cur_n = phi i64 [ %nav, %div_init ], [ %next_n, %dbody ]
  %cnt   = phi i64 [ 0, %div_init ], [ %ncnt, %dbody ]
  %more  = icmp sgt i64 %cur_n, 0
  %room  = icmp slt i64 %cnt, 4094
  %cond  = and i1 %more, %room
  br i1 %cond, label %dbody, label %ddone
dbody:
  %rem = call i64 @bn_udiv_limb(ptr %work, i64 %cur_n, i64 %base, ptr %work, ptr %wn)
  %next_n = load i64, ptr %wn
  %lt10 = icmp slt i64 %rem, 10
  %c_num = add i64 %rem, 48
  %c_let = add i64 %rem, 55  ; 'A' - 10 = 55
  %ch64 = select i1 %lt10, i64 %c_num, i64 %c_let
  %ch = trunc i64 %ch64 to i8
  %rp = getelementptr i8, ptr %rev, i64 %cnt
  store i8 %ch, ptr %rp
  %ncnt = add i64 %cnt, 1
  br label %dloop
ddone:
  %sav = load i64, ptr %sa
  %neg = icmp ne i64 %sav, 0
  br i1 %neg, label %add_minus, label %emit_init
add_minus:
  %mp = getelementptr i8, ptr %rev, i64 %cnt
  store i8 45, ptr %mp
  %cnt_m = add i64 %cnt, 1
  br label %emit_init
emit_init:
  %total = phi i64 [ %cnt_m, %add_minus ], [ %cnt, %ddone ]
  %too_big = icmp sgt i64 %total, %buf_cap
  %wlen = select i1 %too_big, i64 %buf_cap, i64 %total
  br label %eloop
eloop:
  %ei = phi i64 [ 0, %emit_init ], [ %nei, %ebody ]
  %ec = icmp slt i64 %ei, %wlen
  br i1 %ec, label %ebody, label %edone
ebody:
  %ri0 = sub i64 %total, 1
  %ri  = sub i64 %ri0, %ei
  %sp  = getelementptr i8, ptr %rev, i64 %ri
  %cv  = load i8, ptr %sp
  %dp  = getelementptr i8, ptr %out_buf, i64 %ei
  store i8 %cv, ptr %dp
  %nei = add i64 %ei, 1
  br label %eloop
edone:
  ret i64 %wlen
}

define i64 @bignum_from_str(ptr %proc, ptr %str, i64 %len, i64 %base) {
entry:
  %b_lo = icmp sge i64 %base, 2
  %b_hi = icmp sle i64 %base, 36
  %l_ok = icmp sgt i64 %len, 0
  %ok0  = and i1 %b_lo, %b_hi
  %ok1  = and i1 %ok0, %l_ok
  br i1 %ok1, label %chk_sign, label %bad
bad:
  ret i64 0
chk_sign:
  %limbs = alloca [520 x i64], align 8
  %c0 = load i8, ptr %str
  %is_minus = icmp eq i8 %c0, 45
  br i1 %is_minus, label %s_neg, label %chk_plus
chk_plus:
  %is_plus = icmp eq i8 %c0, 43
  br i1 %is_plus, label %s_pos, label %s_none
s_neg:
  br label %start_digits
s_pos:
  br label %start_digits
s_none:
  br label %start_digits
start_digits:
  %sign = phi i64 [ 1, %s_neg ], [ 0, %s_pos ], [ 0, %s_none ]
  %pos0 = phi i64 [ 1, %s_neg ], [ 1, %s_pos ], [ 0, %s_none ]
  %has_d = icmp slt i64 %pos0, %len
  br i1 %has_d, label %dloop, label %bad
dloop:
  %pos = phi i64 [ %pos0, %start_digits ], [ %npos, %mul_done ]
  %n   = phi i64 [ 0, %start_digits ], [ %n2, %mul_done ]
  %more = icmp slt i64 %pos, %len
  br i1 %more, label %parse_ch, label %finish
parse_ch:
  %cp = getelementptr i8, ptr %str, i64 %pos
  %ch = load i8, ptr %cp
  %cu = zext i8 %ch to i64
  %is_d0 = icmp sge i64 %cu, 48
  %is_d9 = icmp sle i64 %cu, 57
  %is_dig = and i1 %is_d0, %is_d9
  br i1 %is_dig, label %d_num, label %chk_upper
d_num:
  %v0 = sub i64 %cu, 48
  br label %chk_digit
chk_upper:
  %is_uA = icmp sge i64 %cu, 65
  %is_uZ = icmp sle i64 %cu, 90
  %is_up = and i1 %is_uA, %is_uZ
  br i1 %is_up, label %d_up, label %chk_lower
d_up:
  %v1 = sub i64 %cu, 55
  br label %chk_digit
chk_lower:
  %is_la = icmp sge i64 %cu, 97
  %is_lz = icmp sle i64 %cu, 122
  %is_lo = and i1 %is_la, %is_lz
  br i1 %is_lo, label %d_lo, label %bad
d_lo:
  %v2 = sub i64 %cu, 87
  br label %chk_digit
chk_digit:
  %dig = phi i64 [ %v0, %d_num ], [ %v1, %d_up ], [ %v2, %d_lo ]
  %in_base = icmp slt i64 %dig, %base
  br i1 %in_base, label %mul_add, label %bad
mul_add:
  %base128 = zext i64 %base to i128
  %dig128  = zext i64 %dig to i128
  br label %mloop
mloop:
  %mi = phi i64 [ 0, %mul_add ], [ %nmi, %mbody ]
  %carry = phi i128 [ %dig128, %mul_add ], [ %ncarry, %mbody ]
  %mc = icmp slt i64 %mi, %n
  br i1 %mc, label %mbody, label %mfin
mbody:
  %lp = getelementptr i64, ptr %limbs, i64 %mi
  %lv = load i64, ptr %lp
  %l128 = zext i64 %lv to i128
  %p128 = mul i128 %l128, %base128
  %s128 = add i128 %p128, %carry
  %lo = trunc i128 %s128 to i64
  %ncarry = lshr i128 %s128, 64
  store i64 %lo, ptr %lp
  %nmi = add i64 %mi, 1
  br label %mloop
mfin:
  %hc = icmp ne i128 %carry, 0
  br i1 %hc, label %push_limb, label %no_push
push_limb:
  %oob = icmp sge i64 %n, 512
  br i1 %oob, label %bad, label %do_push
do_push:
  %cl = trunc i128 %carry to i64
  %np = getelementptr i64, ptr %limbs, i64 %n
  store i64 %cl, ptr %np
  %n_inc = add i64 %n, 1
  br label %mul_done
no_push:
  br label %mul_done
mul_done:
  %n2 = phi i64 [ %n_inc, %do_push ], [ %n, %no_push ]
  %npos = add i64 %pos, 1
  br label %dloop
finish:
  %res = call i64 @bignum_from_limbs(ptr %proc, i64 %sign, ptr %limbs, i64 %n)
  ret i64 %res
}

define void @bignum_print(i64 %term) {
entry:
  %buf = alloca [4096 x i8], align 1
  %len = call i64 @bignum_to_chars(i64 %term, i64 10, ptr %buf, i64 4096)
  %ok = icmp sgt i64 %len, 0
  br i1 %ok, label %do_w, label %done
do_w:
  call i64 @hal_write(i32 1, ptr %buf, i64 %len)
  br label %done
done:
  ret void
}
