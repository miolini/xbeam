; =============================================================================
; ir/core/regex.ll — Pure LLVM 23 IR Regular Expression Engine
;   Bytecode compiler + backtracking NFA VM with 256-bit char-class bitmaps,
;   capturing groups (0..9), greedy & non-greedy quantifiers, alternation,
;   anchors (^/$), shorthands (\d/\D/\w/\W/\s/\S), and caseless mode.
; Target-independent (no target triple / datalayout), opaque pointers only,
; zero external declarations, zero compiler-rt symbols.
; =============================================================================

; Instruction: { i32 op, i32 a, i32 b }
;   0 = OP_MATCH
;   1 = OP_CHAR   (a = byte)
;   2 = OP_ANY    (any byte != '\n')
;   3 = OP_CLASS  (a = class_idx, b = negated 0|1)
;   4 = OP_BOL    (pos == 0)
;   5 = OP_EOL    (pos == slen)
;   6 = OP_JMP    (a = target_pc)
;   7 = OP_SPLIT  (a = first_pc, b = second_pc)
;   8 = OP_SAVE   (a = slot 0..19)
;   9 = OP_GUARD  (a = guard_idx 0..31; fails if pos == guard_pos[a])

%struct.ReInst = type { i32, i32, i32 }

; Compiler state passed across parser functions
%struct.ReComp = type {
  ptr,    ; 0: pat
  i64,    ; 1: plen
  i64,    ; 2: pos
  ptr,    ; 3: insts ([512 x %struct.ReInst])
  i32,    ; 4: ninst
  ptr,    ; 5: classes ([64 x [32 x i8]])
  i32,    ; 6: nclass
  i32,    ; 7: ngroups (starts at 1 for group 0, max 10)
  i32,    ; 8: nguards (max 32)
  i32,    ; 9: caseless
  i32,    ; 10: err (0 = ok, 1 = syntax error)
  i32     ; 11: depth (recursion depth guard, max 64)
}

; =============================================================================
; ASCII & Character-Class Bitmap Helpers
; =============================================================================

define internal i8 @re_tolower(i8 %c) {
entry:
  %ge = icmp uge i8 %c, 65
  %le = icmp ule i8 %c, 90
  %up = and i1 %ge, %le
  %lo = add i8 %c, 32
  %r  = select i1 %up, i8 %lo, i8 %c
  ret i8 %r
}

define internal void @re_cls_zero(ptr %cls32) "no-builtin-memset" {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, 32
  br i1 %c, label %body, label %done
body:
  %p = getelementptr i8, ptr %cls32, i64 %i
  store i8 0, ptr %p
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

define internal void @re_cls_set(ptr %cls32, i32 %byte_val, i32 %caseless) {
entry:
  %b0 = and i32 %byte_val, 255
  %by = lshr i32 %b0, 3
  %bi = and i32 %b0, 7
  %by64 = zext i32 %by to i64
  %p = getelementptr i8, ptr %cls32, i64 %by64
  %v = load i8, ptr %p
  %m32 = shl i32 1, %bi
  %m8  = trunc i32 %m32 to i8
  %nv  = or i8 %v, %m8
  store i8 %nv, ptr %p
  %ci = icmp ne i32 %caseless, 0
  br i1 %ci, label %do_ci, label %done
do_ci:
  %is_up_lo = icmp uge i32 %b0, 65
  %is_up_hi = icmp ule i32 %b0, 90
  %is_up = and i1 %is_up_lo, %is_up_hi
  br i1 %is_up, label %set_lower, label %chk_lower
set_lower:
  %b_lo = add i32 %b0, 32
  %byl = lshr i32 %b_lo, 3
  %bil = and i32 %b_lo, 7
  %byl64 = zext i32 %byl to i64
  %pl = getelementptr i8, ptr %cls32, i64 %byl64
  %vl = load i8, ptr %pl
  %ml32 = shl i32 1, %bil
  %ml8  = trunc i32 %ml32 to i8
  %nvl  = or i8 %vl, %ml8
  store i8 %nvl, ptr %pl
  ret void
chk_lower:
  %is_lo_lo = icmp uge i32 %b0, 97
  %is_lo_hi = icmp ule i32 %b0, 122
  %is_lo = and i1 %is_lo_lo, %is_lo_hi
  br i1 %is_lo, label %set_upper, label %done
set_upper:
  %b_up = sub i32 %b0, 32
  %byu = lshr i32 %b_up, 3
  %biu = and i32 %b_up, 7
  %byu64 = zext i32 %byu to i64
  %pu = getelementptr i8, ptr %cls32, i64 %byu64
  %vu = load i8, ptr %pu
  %mu32 = shl i32 1, %biu
  %mu8  = trunc i32 %mu32 to i8
  %nvu  = or i8 %vu, %mu8
  store i8 %nvu, ptr %pu
  ret void
done:
  ret void
}

define internal void @re_cls_set_range(ptr %cls32, i32 %lo, i32 %hi, i32 %caseless) {
entry:
  br label %loop
loop:
  %i = phi i32 [ %lo, %entry ], [ %ni, %body ]
  %c = icmp sle i32 %i, %hi
  br i1 %c, label %body, label %done
body:
  call void @re_cls_set(ptr %cls32, i32 %i, i32 %caseless)
  %ni = add i32 %i, 1
  br label %loop
done:
  ret void
}

define internal void @re_cls_invert(ptr %cls32) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %ni, %body ]
  %c = icmp slt i64 %i, 32
  br i1 %c, label %body, label %done
body:
  %p = getelementptr i8, ptr %cls32, i64 %i
  %v = load i8, ptr %p
  %iv = xor i8 %v, -1
  store i8 %iv, ptr %p
  %ni = add i64 %i, 1
  br label %loop
done:
  ret void
}

define internal i1 @re_cls_test(ptr %cls32, i8 %ch) {
entry:
  %u  = zext i8 %ch to i32
  %by = lshr i32 %u, 3
  %bi = and i32 %u, 7
  %by64 = zext i32 %by to i64
  %p  = getelementptr i8, ptr %cls32, i64 %by64
  %v  = load i8, ptr %p
  %vu = zext i8 %v to i32
  %s  = lshr i32 %vu, %bi
  %b  = and i32 %s, 1
  %ok = icmp ne i32 %b, 0
  ret i1 %ok
}

; Populate shorthand class into cls32: 'd','D','w','W','s','S'
define internal void @re_cls_add_shorthand(ptr %cls32, i8 %code) {
entry:
  %tmp = alloca [32 x i8], align 1
  call void @re_cls_zero(ptr %tmp)
  %is_d = icmp eq i8 %code, 100 ; 'd'
  %is_D = icmp eq i8 %code, 68  ; 'D'
  %any_d = or i1 %is_d, %is_D
  br i1 %any_d, label %do_d, label %chk_w
do_d:
  call void @re_cls_set_range(ptr %tmp, i32 48, i32 57, i32 0)
  br i1 %is_D, label %inv_merge, label %merge
chk_w:
  %is_w = icmp eq i8 %code, 119 ; 'w'
  %is_W = icmp eq i8 %code, 87  ; 'W'
  %any_w = or i1 %is_w, %is_W
  br i1 %any_w, label %do_w, label %do_s
do_w:
  call void @re_cls_set_range(ptr %tmp, i32 48, i32 57, i32 0)
  call void @re_cls_set_range(ptr %tmp, i32 65, i32 90, i32 0)
  call void @re_cls_set_range(ptr %tmp, i32 97, i32 122, i32 0)
  call void @re_cls_set(ptr %tmp, i32 95, i32 0) ; '_'
  br i1 %is_W, label %inv_merge, label %merge
do_s:
  %is_S = icmp eq i8 %code, 83 ; 'S'
  call void @re_cls_set(ptr %tmp, i32 32, i32 0) ; ' '
  call void @re_cls_set(ptr %tmp, i32 9,  i32 0) ; '\t'
  call void @re_cls_set(ptr %tmp, i32 10, i32 0) ; '\n'
  call void @re_cls_set(ptr %tmp, i32 13, i32 0) ; '\r'
  call void @re_cls_set(ptr %tmp, i32 12, i32 0) ; '\f'
  call void @re_cls_set(ptr %tmp, i32 11, i32 0) ; '\v'
  br i1 %is_S, label %inv_merge, label %merge
inv_merge:
  call void @re_cls_invert(ptr %tmp)
  br label %merge
merge:
  br label %mloop
mloop:
  %i = phi i64 [ 0, %merge ], [ %ni, %mbody ]
  %c = icmp slt i64 %i, 32
  br i1 %c, label %mbody, label %done
mbody:
  %dp = getelementptr i8, ptr %cls32, i64 %i
  %sp = getelementptr i8, ptr %tmp, i64 %i
  %dv = load i8, ptr %dp
  %sv = load i8, ptr %sp
  %ov = or i8 %dv, %sv
  store i8 %ov, ptr %dp
  %ni = add i64 %i, 1
  br label %mloop
done:
  ret void
}

; =============================================================================
; Bytecode Emitter Helpers
; =============================================================================

define internal void @re_set_err(ptr %comp) {
entry:
  %ep = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 10
  store i32 1, ptr %ep
  ret void
}

define internal i32 @re_emit(ptr %comp, i32 %op, i32 %a, i32 %b) {
entry:
  %np = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 4
  %n  = load i32, ptr %np
  %full = icmp sge i32 %n, 510
  br i1 %full, label %err, label %ok
err:
  call void @re_set_err(ptr %comp)
  ret i32 0
ok:
  %ip_p = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 3
  %insts = load ptr, ptr %ip_p
  %n64 = zext i32 %n to i64
  %p_op = getelementptr %struct.ReInst, ptr %insts, i64 %n64, i32 0
  %p_a  = getelementptr %struct.ReInst, ptr %insts, i64 %n64, i32 1
  %p_b  = getelementptr %struct.ReInst, ptr %insts, i64 %n64, i32 2
  store i32 %op, ptr %p_op
  store i32 %a,  ptr %p_a
  store i32 %b,  ptr %p_b
  %nn = add i32 %n, 1
  store i32 %nn, ptr %np
  ret i32 %n
}

define internal i32 @re_alloc_class(ptr %comp) {
entry:
  %np = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 6
  %n  = load i32, ptr %np
  %full = icmp sge i32 %n, 64
  br i1 %full, label %err, label %ok
err:
  call void @re_set_err(ptr %comp)
  ret i32 -1
ok:
  %cp_p = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 5
  %classes = load ptr, ptr %cp_p
  %n64 = zext i32 %n to i64
  %cls = getelementptr [32 x i8], ptr %classes, i64 %n64
  call void @re_cls_zero(ptr %cls)
  %nn = add i32 %n, 1
  store i32 %nn, ptr %np
  ret i32 %n
}

define internal ptr @re_get_class(ptr %comp, i32 %idx) {
entry:
  %cp_p = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 5
  %classes = load ptr, ptr %cp_p
  %i64 = zext i32 %idx to i64
  %cls = getelementptr [32 x i8], ptr %classes, i64 %i64
  ret ptr %cls
}

; Insert 1 instruction at position `at`, shifting insts[at..n-1] right by 1
; and relocating internal jump/split targets >= at by +1.
define internal void @re_insert_at(ptr %comp, i32 %at, i32 %op, i32 %a, i32 %b) {
entry:
  %np = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 4
  %n  = load i32, ptr %np
  %full = icmp sge i32 %n, 510
  br i1 %full, label %err, label %shift_init
err:
  call void @re_set_err(ptr %comp)
  ret void
shift_init:
  %ip_p  = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 3
  %insts = load ptr, ptr %ip_p
  %i0 = sub i32 %n, 1
  br label %sloop
sloop:
  %i = phi i32 [ %i0, %shift_init ], [ %ni, %sbody ]
  %c = icmp sge i32 %i, %at
  br i1 %c, label %sbody, label %write_new
sbody:
  %i64 = zext i32 %i to i64
  %i1  = add i32 %i, 1
  %i1_64 = zext i32 %i1 to i64
  %sop = getelementptr %struct.ReInst, ptr %insts, i64 %i64, i32 0
  %sa  = getelementptr %struct.ReInst, ptr %insts, i64 %i64, i32 1
  %sb  = getelementptr %struct.ReInst, ptr %insts, i64 %i64, i32 2
  %vop = load i32, ptr %sop
  %va0 = load i32, ptr %sa
  %vb0 = load i32, ptr %sb
  ; Relocate JMP (6) and SPLIT (7) targets >= at
  %is_j = icmp eq i32 %vop, 6
  %is_s = icmp eq i32 %vop, 7
  %rel_a = or i1 %is_j, %is_s
  %ge_a  = icmp sge i32 %va0, %at
  %inc_a = and i1 %rel_a, %ge_a
  %va1   = add i32 %va0, 1
  %va    = select i1 %inc_a, i32 %va1, i32 %va0
  %ge_b  = icmp sge i32 %vb0, %at
  %inc_b = and i1 %is_s, %ge_b
  %vb1   = add i32 %vb0, 1
  %vb    = select i1 %inc_b, i32 %vb1, i32 %vb0
  %dop = getelementptr %struct.ReInst, ptr %insts, i64 %i1_64, i32 0
  %da  = getelementptr %struct.ReInst, ptr %insts, i64 %i1_64, i32 1
  %db  = getelementptr %struct.ReInst, ptr %insts, i64 %i1_64, i32 2
  store i32 %vop, ptr %dop
  store i32 %va,  ptr %da
  store i32 %vb,  ptr %db
  %ni = sub i32 %i, 1
  br label %sloop
write_new:
  %at64 = zext i32 %at to i64
  %nop = getelementptr %struct.ReInst, ptr %insts, i64 %at64, i32 0
  %na  = getelementptr %struct.ReInst, ptr %insts, i64 %at64, i32 1
  %nb  = getelementptr %struct.ReInst, ptr %insts, i64 %at64, i32 2
  store i32 %op, ptr %nop
  store i32 %a,  ptr %na
  store i32 %b,  ptr %nb
  %nn = add i32 %n, 1
  store i32 %nn, ptr %np
  ret void
}

; Copy insts[src_start .. src_end-1] to end of instruction buffer, relocating internal targets
define internal void @re_clone_range(ptr %comp, i32 %src_start, i32 %src_end) {
entry:
  %np = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 4
  %dst_start = load i32, ptr %np
  %delta = sub i32 %dst_start, %src_start
  %ip_p  = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 3
  %insts = load ptr, ptr %ip_p
  br label %loop
loop:
  %i = phi i32 [ %src_start, %entry ], [ %ni, %body ]
  %c = icmp slt i32 %i, %src_end
  br i1 %c, label %body, label %done
body:
  %i64 = zext i32 %i to i64
  %sop = getelementptr %struct.ReInst, ptr %insts, i64 %i64, i32 0
  %sa  = getelementptr %struct.ReInst, ptr %insts, i64 %i64, i32 1
  %sb  = getelementptr %struct.ReInst, ptr %insts, i64 %i64, i32 2
  %vop = load i32, ptr %sop
  %va0 = load i32, ptr %sa
  %vb0 = load i32, ptr %sb
  %is_j = icmp eq i32 %vop, 6
  %is_s = icmp eq i32 %vop, 7
  %rel_a = or i1 %is_j, %is_s
  %va1 = add i32 %va0, %delta
  %va  = select i1 %rel_a, i32 %va1, i32 %va0
  %vb1 = add i32 %vb0, %delta
  %vb  = select i1 %is_s, i32 %vb1, i32 %vb0
  call i32 @re_emit(ptr %comp, i32 %vop, i32 %va, i32 %vb)
  %ni = add i32 %i, 1
  br label %loop
done:
  ret void
}

; =============================================================================
; Recursive-Descent Regex Parser -> Bytecode
; =============================================================================

define internal i32 @re_peek(ptr %comp) {
entry:
  %pp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 2
  %lp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 1
  %pos = load i64, ptr %pp
  %len = load i64, ptr %lp
  %ok  = icmp slt i64 %pos, %len
  br i1 %ok, label %get, label %eof
get:
  %sp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 0
  %pat = load ptr, ptr %sp
  %cp = getelementptr i8, ptr %pat, i64 %pos
  %ch = load i8, ptr %cp
  %u  = zext i8 %ch to i32
  ret i32 %u
eof:
  ret i32 -1
}

define internal i32 @re_next(ptr %comp) {
entry:
  %v = call i32 @re_peek(ptr %comp)
  %ok = icmp sge i32 %v, 0
  br i1 %ok, label %adv, label %eof
adv:
  %pp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 2
  %pos = load i64, ptr %pp
  %npos = add i64 %pos, 1
  store i64 %npos, ptr %pp
  ret i32 %v
eof:
  ret i32 -1
}

; Translate escape char after '\': returns char code (0..255), or -1 for shorthand class
define internal i32 @re_escape_char(i32 %c) {
entry:
  %is_n = icmp eq i32 %c, 110 ; 'n'
  br i1 %is_n, label %rn, label %chk_r
rn:
  ret i32 10
chk_r:
  %is_r = icmp eq i32 %c, 114 ; 'r'
  br i1 %is_r, label %rr, label %chk_t
rr:
  ret i32 13
chk_t:
  %is_t = icmp eq i32 %c, 116 ; 't'
  br i1 %is_t, label %rt, label %chk_sh
rt:
  ret i32 9
chk_sh:
  %is_d = icmp eq i32 %c, 100
  %is_D = icmp eq i32 %c, 68
  %is_w = icmp eq i32 %c, 119
  %is_W = icmp eq i32 %c, 87
  %is_s = icmp eq i32 %c, 115
  %is_S = icmp eq i32 %c, 83
  %o0 = or i1 %is_d, %is_D
  %o1 = or i1 %is_w, %is_W
  %o2 = or i1 %is_s, %is_S
  %o3 = or i1 %o0, %o1
  %sh = or i1 %o3, %o2
  br i1 %sh, label %rsh, label %lit
rsh:
  ret i32 -1
lit:
  ret i32 %c
}

; Parse character class after '['
define internal void @re_parse_class(ptr %comp) {
entry:
  %cid = call i32 @re_alloc_class(ptr %comp)
  %bad = icmp slt i32 %cid, 0
  br i1 %bad, label %done, label %init
init:
  %cls = call ptr @re_get_class(ptr %comp, i32 %cid)
  %cip = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 9
  %ci  = load i32, ptr %cip
  %p0  = call i32 @re_peek(ptr %comp)
  %is_neg = icmp eq i32 %p0, 94 ; '^'
  br i1 %is_neg, label %consume_neg, label %loop_start
consume_neg:
  call i32 @re_next(ptr %comp)
  br label %loop_start
loop_start:
  %neg = phi i32 [ 1, %consume_neg ], [ 0, %init ]
  br label %loop
loop:
  %first = phi i1 [ true, %loop_start ], [ false, %next_it ]
  %c = call i32 @re_next(ptr %comp)
  %eof = icmp slt i32 %c, 0
  br i1 %eof, label %err_unclosed, label %chk_end
err_unclosed:
  call void @re_set_err(ptr %comp)
  ret void
chk_end:
  %is_rb = icmp eq i32 %c, 93 ; ']'
  %not_first = xor i1 %first, true
  %do_end = and i1 %is_rb, %not_first
  br i1 %do_end, label %emit_cls, label %chk_bs
chk_bs:
  %is_bs = icmp eq i32 %c, 92 ; '\'
  br i1 %is_bs, label %do_esc, label %got_ch
do_esc:
  %ec = call i32 @re_next(ptr %comp)
  %eeof = icmp slt i32 %ec, 0
  br i1 %eeof, label %err_unclosed, label %chk_ec
chk_ec:
  %tr = call i32 @re_escape_char(i32 %ec)
  %is_sh = icmp slt i32 %tr, 0
  br i1 %is_sh, label %add_sh, label %got_ch
add_sh:
  %ec8 = trunc i32 %ec to i8
  call void @re_cls_add_shorthand(ptr %cls, i8 %ec8)
  br label %next_it
got_ch:
  %ch = phi i32 [ %c, %chk_bs ], [ %tr, %chk_ec ]
  %pk = call i32 @re_peek(ptr %comp)
  %is_dash = icmp eq i32 %pk, 45 ; '-'
  br i1 %is_dash, label %chk_range, label %single_ch
chk_range:
  ; Peek char after '-'
  %pp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 2
  %curp = load i64, ptr %pp
  %p1 = add i64 %curp, 1
  %lp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 1
  %len = load i64, ptr %lp
  %has2 = icmp slt i64 %p1, %len
  br i1 %has2, label %chk_r2, label %single_ch
chk_r2:
  %sp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 0
  %pat = load ptr, ptr %sp
  %np2 = getelementptr i8, ptr %pat, i64 %p1
  %ch2 = load i8, ptr %np2
  %is_close = icmp eq i8 %ch2, 93 ; ']'
  br i1 %is_close, label %single_ch, label %do_range
do_range:
  call i32 @re_next(ptr %comp) ; consume '-'
  %hi0 = call i32 @re_next(ptr %comp)
  %hi_bs = icmp eq i32 %hi0, 92
  br i1 %hi_bs, label %hi_esc, label %hi_ready
hi_esc:
  %he = call i32 @re_next(ptr %comp)
  %he_eof = icmp slt i32 %he, 0
  br i1 %he_eof, label %err_unclosed, label %hi_esc2
hi_esc2:
  %he_tr = call i32 @re_escape_char(i32 %he)
  %he_neg = icmp slt i32 %he_tr, 0
  %he_v  = select i1 %he_neg, i32 %he, i32 %he_tr
  br label %hi_ready
hi_ready:
  %hi = phi i32 [ %hi0, %do_range ], [ %he_v, %hi_esc2 ]
  %bad_rng = icmp sgt i32 %ch, %hi
  br i1 %bad_rng, label %err_unclosed, label %set_rng
set_rng:
  call void @re_cls_set_range(ptr %cls, i32 %ch, i32 %hi, i32 %ci)
  br label %next_it
single_ch:
  call void @re_cls_set(ptr %cls, i32 %ch, i32 %ci)
  br label %next_it
next_it:
  br label %loop
emit_cls:
  call i32 @re_emit(ptr %comp, i32 3, i32 %cid, i32 %neg)
  br label %done
done:
  ret void
}

; Parse decimal integer in {n,m}; returns value in [0..512] or -1 if no digits / overflow
define internal i32 @re_parse_uint(ptr %comp) {
entry:
  br label %loop
loop:
  %val = phi i32 [ 0, %entry ], [ %nval, %body_ok ]
  %got = phi i1  [ false, %entry ], [ true, %body_ok ]
  %pk  = call i32 @re_peek(ptr %comp)
  %ge0 = icmp sge i32 %pk, 48
  %le9 = icmp sle i32 %pk, 57
  %dig = and i1 %ge0, %le9
  br i1 %dig, label %body, label %done
body:
  call i32 @re_next(ptr %comp)
  %d = sub i32 %pk, 48
  %m = mul i32 %val, 10
  %nval = add i32 %m, %d
  %too_big = icmp sgt i32 %nval, 512
  br i1 %too_big, label %ovf, label %body_ok
body_ok:
  br label %loop
ovf:
  call void @re_set_err(ptr %comp)
  ret i32 -1
done:
  %r = select i1 %got, i32 %val, i32 -1
  ret i32 %r
}

; Parse single atom. Returns 1 if an atom was parsed, 0 if none (end of seq).
define internal i32 @re_parse_atom(ptr %comp) {
entry:
  %pk = call i32 @re_peek(ptr %comp)
  %eof = icmp slt i32 %pk, 0
  %is_bar = icmp eq i32 %pk, 124 ; '|'
  %is_rp  = icmp eq i32 %pk, 41  ; ')'
  %stop0  = or i1 %eof, %is_bar
  %stop1  = or i1 %stop0, %is_rp
  br i1 %stop1, label %ret0, label %chk_bad_q
ret0:
  ret i32 0
chk_bad_q:
  %is_star = icmp eq i32 %pk, 42 ; '*'
  %is_plus = icmp eq i32 %pk, 43 ; '+'
  %is_ques = icmp eq i32 %pk, 63 ; '?'
  %bq0 = or i1 %is_star, %is_plus
  %bq1 = or i1 %bq0, %is_ques
  br i1 %bq1, label %err, label %consume
err:
  call void @re_set_err(ptr %comp)
  ret i32 0
consume:
  %c = call i32 @re_next(ptr %comp)
  %is_dot = icmp eq i32 %c, 46 ; '.'
  br i1 %is_dot, label %do_dot, label %chk_bol
do_dot:
  call i32 @re_emit(ptr %comp, i32 2, i32 0, i32 0)
  ret i32 1
chk_bol:
  %is_bol = icmp eq i32 %c, 94 ; '^'
  br i1 %is_bol, label %do_bol, label %chk_eol
do_bol:
  call i32 @re_emit(ptr %comp, i32 4, i32 0, i32 0)
  ret i32 1
chk_eol:
  %is_eol = icmp eq i32 %c, 36 ; '$'
  br i1 %is_eol, label %do_eol, label %chk_lb
do_eol:
  call i32 @re_emit(ptr %comp, i32 5, i32 0, i32 0)
  ret i32 1
chk_lb:
  %is_lb = icmp eq i32 %c, 91 ; '['
  br i1 %is_lb, label %do_lb, label %chk_lp
do_lb:
  call void @re_parse_class(ptr %comp)
  ret i32 1
chk_lp:
  %is_lp = icmp eq i32 %c, 40 ; '('
  br i1 %is_lp, label %do_lp, label %chk_bs
do_lp:
  ; Check for non-capturing (?:...)
  %pk1 = call i32 @re_peek(ptr %comp)
  %is_q = icmp eq i32 %pk1, 63 ; '?'
  br i1 %is_q, label %chk_nc, label %do_cap
chk_nc:
  %pp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 2
  %curp = load i64, ptr %pp
  %p1 = add i64 %curp, 1
  %lp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 1
  %len = load i64, ptr %lp
  %has2 = icmp slt i64 %p1, %len
  br i1 %has2, label %chk_colon, label %err
chk_colon:
  %sp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 0
  %pat = load ptr, ptr %sp
  %np = getelementptr i8, ptr %pat, i64 %p1
  %ch2 = load i8, ptr %np
  %is_col = icmp eq i8 %ch2, 58 ; ':'
  br i1 %is_col, label %do_nc, label %err
do_nc:
  call i32 @re_next(ptr %comp) ; '?'
  call i32 @re_next(ptr %comp) ; ':'
  call void @re_parse_alt(ptr %comp)
  %rp_nc = call i32 @re_next(ptr %comp)
  %ok_nc = icmp eq i32 %rp_nc, 41
  br i1 %ok_nc, label %ret1, label %err
do_cap:
  %gp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 7
  %g  = load i32, ptr %gp
  %lt10 = icmp slt i32 %g, 10
  br i1 %lt10, label %alloc_g, label %no_g
alloc_g:
  %ng = add i32 %g, 1
  store i32 %ng, ptr %gp
  %s_open = shl i32 %g, 1
  call i32 @re_emit(ptr %comp, i32 8, i32 %s_open, i32 0)
  call void @re_parse_alt(ptr %comp)
  %s_close = add i32 %s_open, 1
  call i32 @re_emit(ptr %comp, i32 8, i32 %s_close, i32 0)
  %rp = call i32 @re_next(ptr %comp)
  %ok_rp = icmp eq i32 %rp, 41
  br i1 %ok_rp, label %ret1, label %err
no_g:
  call void @re_parse_alt(ptr %comp)
  %rp2 = call i32 @re_next(ptr %comp)
  %ok_rp2 = icmp eq i32 %rp2, 41
  br i1 %ok_rp2, label %ret1, label %err
chk_bs:
  %is_bs = icmp eq i32 %c, 92 ; '\'
  br i1 %is_bs, label %do_bs, label %do_lit
do_bs:
  %ec = call i32 @re_next(ptr %comp)
  %eeof = icmp slt i32 %ec, 0
  br i1 %eeof, label %err, label %chk_esc
chk_esc:
  %tr = call i32 @re_escape_char(i32 %ec)
  %is_sh = icmp slt i32 %tr, 0
  br i1 %is_sh, label %do_sh, label %do_esc_lit
do_sh:
  %cid = call i32 @re_alloc_class(ptr %comp)
  %cbad = icmp slt i32 %cid, 0
  br i1 %cbad, label %ret0, label %sh_ok
sh_ok:
  %cls = call ptr @re_get_class(ptr %comp, i32 %cid)
  %ec8 = trunc i32 %ec to i8
  call void @re_cls_add_shorthand(ptr %cls, i8 %ec8)
  call i32 @re_emit(ptr %comp, i32 3, i32 %cid, i32 0)
  ret i32 1
do_esc_lit:
  call i32 @re_emit(ptr %comp, i32 1, i32 %tr, i32 0)
  ret i32 1
do_lit:
  call i32 @re_emit(ptr %comp, i32 1, i32 %c, i32 0)
  br label %ret1
ret1:
  ret i32 1
}

; Parse atom + optional quantifier (*, +, ?, {n}, {n,}, {n,m}, plus optional lazy ?)
define internal i32 @re_parse_quant(ptr %comp) {
entry:
  %np = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 4
  %atom_start = load i32, ptr %np
  %got = call i32 @re_parse_atom(ptr %comp)
  %ok = icmp ne i32 %got, 0
  br i1 %ok, label %chk_err, label %ret0
ret0:
  ret i32 0
chk_err:
  %ep = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 10
  %ev = load i32, ptr %ep
  %has_err = icmp ne i32 %ev, 0
  br i1 %has_err, label %ret0, label %chk_q
chk_q:
  %atom_end = load i32, ptr %np
  %pk = call i32 @re_peek(ptr %comp)
  %is_star = icmp eq i32 %pk, 42 ; '*'
  br i1 %is_star, label %q_star, label %chk_plus
q_star:
  call i32 @re_next(ptr %comp)
  %pk_l1 = call i32 @re_peek(ptr %comp)
  %lazy1 = icmp eq i32 %pk_l1, 63 ; '?'
  br i1 %lazy1, label %qs_lazy, label %qs_go
qs_lazy:
  call i32 @re_next(ptr %comp)
  br label %qs_go
qs_go:
  %is_l1 = phi i1 [ true, %qs_lazy ], [ false, %q_star ]
  ; Emit SPLIT at atom_start: body = atom_start+1, after = atom_end+2
  %body1 = add i32 %atom_start, 1
  %after1 = add i32 %atom_end, 2
  %p1a = select i1 %is_l1, i32 %after1, i32 %body1
  %p1b = select i1 %is_l1, i32 %body1, i32 %after1
  call void @re_insert_at(ptr %comp, i32 %atom_start, i32 7, i32 %p1a, i32 %p1b)
  call i32 @re_emit(ptr %comp, i32 6, i32 %atom_start, i32 0)
  ret i32 1

chk_plus:
  %is_plus = icmp eq i32 %pk, 43 ; '+'
  br i1 %is_plus, label %q_plus, label %chk_ques
q_plus:
  call i32 @re_next(ptr %comp)
  %pk_l2 = call i32 @re_peek(ptr %comp)
  %lazy2 = icmp eq i32 %pk_l2, 63
  br i1 %lazy2, label %qp_lazy, label %qp_go
qp_lazy:
  call i32 @re_next(ptr %comp)
  br label %qp_go
qp_go:
  %is_l2 = phi i1 [ true, %qp_lazy ], [ false, %q_plus ]
  %after2 = add i32 %atom_end, 1
  %p2a = select i1 %is_l2, i32 %after2, i32 %atom_start
  %p2b = select i1 %is_l2, i32 %atom_start, i32 %after2
  call i32 @re_emit(ptr %comp, i32 7, i32 %p2a, i32 %p2b)
  ret i32 1

chk_ques:
  %is_ques = icmp eq i32 %pk, 63 ; '?'
  br i1 %is_ques, label %q_ques, label %chk_brace
q_ques:
  call i32 @re_next(ptr %comp)
  %pk_l3 = call i32 @re_peek(ptr %comp)
  %lazy3 = icmp eq i32 %pk_l3, 63
  br i1 %lazy3, label %qq_lazy, label %qq_go
qq_lazy:
  call i32 @re_next(ptr %comp)
  br label %qq_go
qq_go:
  %is_l3 = phi i1 [ true, %qq_lazy ], [ false, %q_ques ]
  %body3 = add i32 %atom_start, 1
  %after3 = add i32 %atom_end, 1
  %p3a = select i1 %is_l3, i32 %after3, i32 %body3
  %p3b = select i1 %is_l3, i32 %body3, i32 %after3
  call void @re_insert_at(ptr %comp, i32 %atom_start, i32 7, i32 %p3a, i32 %p3b)
  ret i32 1

chk_brace:
  %is_br = icmp eq i32 %pk, 123 ; '{'
  br i1 %is_br, label %q_brace, label %ret1
q_brace:
  call i32 @re_next(ptr %comp) ; consume '{'
  %min_n = call i32 @re_parse_uint(ptr %comp)
  %bad_min = icmp slt i32 %min_n, 0
  br i1 %bad_min, label %err_br, label %chk_comma
err_br:
  call void @re_set_err(ptr %comp)
  ret i32 0
chk_comma:
  %pk_c = call i32 @re_peek(ptr %comp)
  %is_rb = icmp eq i32 %pk_c, 125 ; '}'
  br i1 %is_rb, label %exact_n, label %chk_com2
exact_n:
  call i32 @re_next(ptr %comp)
  br label %build_br
chk_com2:
  %is_cm = icmp eq i32 %pk_c, 44 ; ','
  br i1 %is_cm, label %parse_max, label %err_br
parse_max:
  call i32 @re_next(ptr %comp) ; consume ','
  %pk_m = call i32 @re_peek(ptr %comp)
  %is_unb = icmp eq i32 %pk_m, 125 ; '}' -> {n,}
  br i1 %is_unb, label %unb_br, label %bounded_br
unb_br:
  call i32 @re_next(ptr %comp)
  br label %build_br
bounded_br:
  %max_n0 = call i32 @re_parse_uint(ptr %comp)
  %bad_m0 = icmp slt i32 %max_n0, %min_n
  %rb2 = call i32 @re_next(ptr %comp)
  %bad_rb2 = icmp ne i32 %rb2, 125
  %bad_m = or i1 %bad_m0, %bad_rb2
  br i1 %bad_m, label %err_br, label %build_br
build_br:
  %max_n = phi i32 [ %min_n, %exact_n ], [ -1, %unb_br ], [ %max_n0, %bounded_br ]
  ; Optional lazy '?'
  %pk_lb = call i32 @re_peek(ptr %comp)
  %is_lb_q = icmp eq i32 %pk_lb, 63
  br i1 %is_lb_q, label %br_lazy, label %br_emit
br_lazy:
  call i32 @re_next(ptr %comp)
  br label %br_emit
br_emit:
  %lazy_b = phi i1 [ true, %br_lazy ], [ false, %build_br ]
  ; First copy already exists at [atom_start..atom_end).
  ; If min_n == 0: reset ninst to atom_start (we still have atom bytes in insts[atom_start..atom_end] if we save,
  ; or simpler: if min_n == 0, wrap the existing copy as optional if max_n != 0!).
  %is_min0 = icmp eq i32 %min_n, 0
  br i1 %is_min0, label %br_min0, label %br_req_loop_init
br_min0:
  %is_max0 = icmp eq i32 %max_n, 0
  br i1 %is_max0, label %br_zero_both, label %br_min0_opt
br_zero_both:
  store i32 %atom_start, ptr %np
  ret i32 1
br_min0_opt:
  %is_unb0 = icmp slt i32 %max_n, 0
  br i1 %is_unb0, label %br_min0_star, label %br_min0_fin
br_min0_star:
  %b0s = add i32 %atom_start, 1
  %a0s = add i32 %atom_end, 2
  %p0a = select i1 %lazy_b, i32 %a0s, i32 %b0s
  %p0b = select i1 %lazy_b, i32 %b0s, i32 %a0s
  call void @re_insert_at(ptr %comp, i32 %atom_start, i32 7, i32 %p0a, i32 %p0b)
  call i32 @re_emit(ptr %comp, i32 6, i32 %atom_start, i32 0)
  ret i32 1
br_min0_fin:
  ; Wrap first copy with SPLIT, then emit (max_n - 1) optional copies
  %opt_rem0 = sub i32 %max_n, 1
  %b0f = add i32 %atom_start, 1
  %a0f = add i32 %atom_end, 1
  %q0a = select i1 %lazy_b, i32 %a0f, i32 %b0f
  %q0b = select i1 %lazy_b, i32 %b0f, i32 %a0f
  call void @re_insert_at(ptr %comp, i32 %atom_start, i32 7, i32 %q0a, i32 %q0b)
  %src_s0 = add i32 %atom_start, 1
  %src_e0 = add i32 %atom_end, 1
  br label %opt_loop

br_req_loop_init:
  ; Already have 1 required copy; clone (min_n - 1) more required copies
  br label %req_loop
req_loop:
  %ri = phi i32 [ 1, %br_req_loop_init ], [ %nri, %req_body ]
  %rc = icmp slt i32 %ri, %min_n
  br i1 %rc, label %req_chk_err, label %after_req
req_chk_err:
  %r_ev = load i32, ptr %ep
  %r_err = icmp ne i32 %r_ev, 0
  br i1 %r_err, label %ret0, label %req_body
req_body:
  call void @re_clone_range(ptr %comp, i32 %atom_start, i32 %atom_end)
  %nri = add i32 %ri, 1
  br label %req_loop
after_req:
  %is_unb_r = icmp slt i32 %max_n, 0
  br i1 %is_unb_r, label %emit_tail_star, label %chk_opt_r
emit_tail_star:
  %sp_pos = load i32, ptr %np
  %body_t = add i32 %sp_pos, 1
  call i32 @re_emit(ptr %comp, i32 7, i32 0, i32 0)
  call void @re_clone_range(ptr %comp, i32 %atom_start, i32 %atom_end)
  call i32 @re_emit(ptr %comp, i32 6, i32 %sp_pos, i32 0)
  %after_t = load i32, ptr %np
  %ip_pt = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 3
  %insts_t = load ptr, ptr %ip_pt
  %sp64 = zext i32 %sp_pos to i64
  %pa_t = getelementptr %struct.ReInst, ptr %insts_t, i64 %sp64, i32 1
  %pb_t = getelementptr %struct.ReInst, ptr %insts_t, i64 %sp64, i32 2
  %ta = select i1 %lazy_b, i32 %after_t, i32 %body_t
  %tb = select i1 %lazy_b, i32 %body_t, i32 %after_t
  store i32 %ta, ptr %pa_t
  store i32 %tb, ptr %pb_t
  ret i32 1
chk_opt_r:
  %opt_rem1 = sub i32 %max_n, %min_n
  br label %opt_loop

opt_loop:
  %oi = phi i32 [ 0, %br_min0_fin ], [ 0, %chk_opt_r ], [ %noi, %opt_body ]
  %ocnt = phi i32 [ %opt_rem0, %br_min0_fin ], [ %opt_rem1, %chk_opt_r ], [ %ocnt, %opt_body ]
  %osrc_s = phi i32 [ %src_s0, %br_min0_fin ], [ %atom_start, %chk_opt_r ], [ %osrc_s, %opt_body ]
  %osrc_e = phi i32 [ %src_e0, %br_min0_fin ], [ %atom_end, %chk_opt_r ], [ %osrc_e, %opt_body ]
  %oc = icmp slt i32 %oi, %ocnt
  br i1 %oc, label %opt_chk_err, label %ret1
opt_chk_err:
  %o_ev = load i32, ptr %ep
  %o_err = icmp ne i32 %o_ev, 0
  br i1 %o_err, label %ret0, label %opt_body
opt_body:
  %osp = load i32, ptr %np
  %obody = add i32 %osp, 1
  call i32 @re_emit(ptr %comp, i32 7, i32 0, i32 0)
  call void @re_clone_range(ptr %comp, i32 %osrc_s, i32 %osrc_e)
  %oafter = load i32, ptr %np
  %ip_po = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 3
  %insts_o = load ptr, ptr %ip_po
  %osp64 = zext i32 %osp to i64
  %pa_o = getelementptr %struct.ReInst, ptr %insts_o, i64 %osp64, i32 1
  %pb_o = getelementptr %struct.ReInst, ptr %insts_o, i64 %osp64, i32 2
  %oa = select i1 %lazy_b, i32 %oafter, i32 %obody
  %ob = select i1 %lazy_b, i32 %obody, i32 %oafter
  store i32 %oa, ptr %pa_o
  store i32 %ob, ptr %pb_o
  %noi = add i32 %oi, 1
  br label %opt_loop

ret1:
  ret i32 1
}

define internal void @re_parse_seq(ptr %comp) {
entry:
  br label %loop
loop:
  %got = call i32 @re_parse_quant(ptr %comp)
  %ok  = icmp ne i32 %got, 0
  br i1 %ok, label %chk_err, label %done
chk_err:
  %ep = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 10
  %ev = load i32, ptr %ep
  %err = icmp ne i32 %ev, 0
  br i1 %err, label %done, label %loop
done:
  ret void
}

define internal void @re_parse_alt(ptr %comp) {
entry:
  %dp = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 11
  %d0 = load i32, ptr %dp
  %too_deep = icmp sge i32 %d0, 64
  br i1 %too_deep, label %err_depth, label %enter_alt
err_depth:
  call void @re_set_err(ptr %comp)
  ret void
enter_alt:
  %d1 = add i32 %d0, 1
  store i32 %d1, ptr %dp
  %np = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 4
  %start = load i32, ptr %np
  call void @re_parse_seq(ptr %comp)
  %ep = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 10
  %ev = load i32, ptr %ep
  %err = icmp ne i32 %ev, 0
  br i1 %err, label %done, label %chk_bar
chk_bar:
  %pk = call i32 @re_peek(ptr %comp)
  %is_bar = icmp eq i32 %pk, 124 ; '|'
  br i1 %is_bar, label %do_alt, label %done
do_alt:
  call i32 @re_next(ptr %comp) ; consume '|'
  ; Insert SPLIT(start+1, rhs_start) at `start`
  %lhs_end = load i32, ptr %np
  %rhs_start = add i32 %lhs_end, 2
  %lhs_start = add i32 %start, 1
  call void @re_insert_at(ptr %comp, i32 %start, i32 7, i32 %lhs_start, i32 %rhs_start)
  ; Emit JMP(after_rhs) at end of LHS
  %jmp_pc = call i32 @re_emit(ptr %comp, i32 6, i32 0, i32 0)
  ; Recursively parse RHS (handles a|b|c right-associatively!)
  call void @re_parse_alt(ptr %comp)
  %after = load i32, ptr %np
  %ip_p  = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 3
  %insts = load ptr, ptr %ip_p
  %jmp64 = zext i32 %jmp_pc to i64
  %ja = getelementptr %struct.ReInst, ptr %insts, i64 %jmp64, i32 1
  store i32 %after, ptr %ja
  br label %done
done:
  store i32 %d0, ptr %dp
  ret void
}

; =============================================================================
; Iterative Backtracking NFA VM (Undo-Trail + Choice-Point Stack)
; =============================================================================

define internal i1 @re_exec(ptr %insts, ptr %classes, ptr %subj, i64 %slen,
                            i64 %start_pos, i32 %caseless, ptr %slots20, ptr %total_steps) {
entry:
  %ch_pc    = alloca [512 x i32], align 4
  %ch_pos   = alloca [512 x i64], align 8
  %ch_tr    = alloca [512 x i32], align 4
  %tr_slot  = alloca [2048 x i32], align 4
  %tr_val   = alloca [2048 x i64], align 8
  %init_steps = load i32, ptr %total_steps
  br label %step

step:
  %pc    = phi i32 [ 0, %entry ], [ %npc, %next ], [ %bt_pc, %bt_done ]
  %pos   = phi i64 [ %start_pos, %entry ], [ %npos, %next ], [ %bt_pos, %bt_done ]
  %ctop  = phi i32 [ 0, %entry ], [ %nctop, %next ], [ %bt_ctop, %bt_done ]
  %ttop  = phi i32 [ 0, %entry ], [ %nttop, %next ], [ %bt_ttop, %bt_done ]
  %steps = phi i32 [ %init_steps, %entry ], [ %nsteps, %next ], [ %bt_steps, %bt_done ]
  %too_many = icmp sge i32 %steps, 1000000
  br i1 %too_many, label %ret_false, label %fetch

fetch:
  %pc64 = zext i32 %pc to i64
  %p_op = getelementptr %struct.ReInst, ptr %insts, i64 %pc64, i32 0
  %p_a  = getelementptr %struct.ReInst, ptr %insts, i64 %pc64, i32 1
  %p_b  = getelementptr %struct.ReInst, ptr %insts, i64 %pc64, i32 2
  %op   = load i32, ptr %p_op
  %a    = load i32, ptr %p_a
  %b    = load i32, ptr %p_b
  %nsteps0 = add i32 %steps, 1
  switch i32 %op, label %backtrack [
    i32 0, label %op_match
    i32 1, label %op_char
    i32 2, label %op_any
    i32 3, label %op_class
    i32 4, label %op_bol
    i32 5, label %op_eol
    i32 6, label %op_jmp
    i32 7, label %op_split
    i32 8, label %op_save
  ]

op_match:
  store i32 %nsteps0, ptr %total_steps
  ret i1 true

op_char:
  %has_c = icmp slt i64 %pos, %slen
  br i1 %has_c, label %char_cmp, label %backtrack
char_cmp:
  %sp_c = getelementptr i8, ptr %subj, i64 %pos
  %sc   = load i8, ptr %sp_c
  %ac   = trunc i32 %a to i8
  %ci_c = icmp ne i32 %caseless, 0
  br i1 %ci_c, label %char_ci, label %char_cs
char_ci:
  %sc_l = call i8 @re_tolower(i8 %sc)
  %ac_l = call i8 @re_tolower(i8 %ac)
  %eq_i = icmp eq i8 %sc_l, %ac_l
  br i1 %eq_i, label %adv1, label %backtrack
char_cs:
  %eq_s = icmp eq i8 %sc, %ac
  br i1 %eq_s, label %adv1, label %backtrack

op_any:
  %has_a = icmp slt i64 %pos, %slen
  br i1 %has_a, label %any_chk, label %backtrack
any_chk:
  %sp_a = getelementptr i8, ptr %subj, i64 %pos
  %sa   = load i8, ptr %sp_a
  %not_nl = icmp ne i8 %sa, 10
  br i1 %not_nl, label %adv1, label %backtrack

op_class:
  %has_k = icmp slt i64 %pos, %slen
  br i1 %has_k, label %cls_chk, label %backtrack
cls_chk:
  %sp_k = getelementptr i8, ptr %subj, i64 %pos
  %sk   = load i8, ptr %sp_k
  %a64  = zext i32 %a to i64
  %cls  = getelementptr [32 x i8], ptr %classes, i64 %a64
  %hit  = call i1 @re_cls_test(ptr %cls, i8 %sk)
  %neg  = icmp ne i32 %b, 0
  %ok_k = xor i1 %hit, %neg
  br i1 %ok_k, label %adv1, label %backtrack

op_bol:
  %at0 = icmp eq i64 %pos, 0
  br i1 %at0, label %adv0, label %backtrack

op_eol:
  %ate = icmp eq i64 %pos, %slen
  br i1 %ate, label %adv0, label %backtrack

op_jmp:
  br label %next

op_split:
  %can_push = icmp slt i32 %ctop, 512
  br i1 %can_push, label %do_push, label %backtrack
do_push:
  %ct64 = zext i32 %ctop to i64
  %p_cpc  = getelementptr [512 x i32], ptr %ch_pc, i64 0, i64 %ct64
  %p_cpos = getelementptr [512 x i64], ptr %ch_pos, i64 0, i64 %ct64
  %p_ctr  = getelementptr [512 x i32], ptr %ch_tr, i64 0, i64 %ct64
  store i32 %b,    ptr %p_cpc
  store i64 %pos,  ptr %p_cpos
  store i32 %ttop, ptr %p_ctr
  %ctop1 = add i32 %ctop, 1
  br label %next

op_save:
  %slot64 = zext i32 %a to i64
  %slp = getelementptr i64, ptr %slots20, i64 %slot64
  %oldv = load i64, ptr %slp
  %has_tr = icmp slt i32 %ttop, 2048
  br i1 %has_tr, label %push_tr, label %set_sl
push_tr:
  %tt64 = zext i32 %ttop to i64
  %ts_p = getelementptr [2048 x i32], ptr %tr_slot, i64 0, i64 %tt64
  %tv_p = getelementptr [2048 x i64], ptr %tr_val,  i64 0, i64 %tt64
  store i32 %a,    ptr %ts_p
  store i64 %oldv, ptr %tv_p
  %ttop1 = add i32 %ttop, 1
  br label %set_sl
set_sl:
  %ttop_s = phi i32 [ %ttop1, %push_tr ], [ %ttop, %op_save ]
  store i64 %pos, ptr %slp
  %pc_sv = add i32 %pc, 1
  br label %next

adv1:
  %pc_a1  = add i32 %pc, 1
  %pos_a1 = add i64 %pos, 1
  br label %next

adv0:
  %pc_a0 = add i32 %pc, 1
  br label %next

next:
  %npc    = phi i32 [ %a, %op_jmp ], [ %a, %do_push ], [ %pc_sv, %set_sl ], [ %pc_a1, %adv1 ], [ %pc_a0, %adv0 ]
  %npos   = phi i64 [ %pos, %op_jmp ], [ %pos, %do_push ], [ %pos, %set_sl ], [ %pos_a1, %adv1 ], [ %pos, %adv0 ]
  %nctop  = phi i32 [ %ctop, %op_jmp ], [ %ctop1, %do_push ], [ %ctop, %set_sl ], [ %ctop, %adv1 ], [ %ctop, %adv0 ]
  %nttop  = phi i32 [ %ttop, %op_jmp ], [ %ttop, %do_push ], [ %ttop_s, %set_sl ], [ %ttop, %adv1 ], [ %ttop, %adv0 ]
  %nsteps = add i32 %nsteps0, 0
  br label %step

backtrack:
  %has_bt = icmp sgt i32 %ctop, 0
  br i1 %has_bt, label %bt_pop, label %ret_false
bt_pop:
  %bt_ctop = sub i32 %ctop, 1
  %b64 = zext i32 %bt_ctop to i64
  %p_bpc  = getelementptr [512 x i32], ptr %ch_pc, i64 0, i64 %b64
  %p_bpos = getelementptr [512 x i64], ptr %ch_pos, i64 0, i64 %b64
  %p_btr  = getelementptr [512 x i32], ptr %ch_tr, i64 0, i64 %b64
  %bt_pc   = load i32, ptr %p_bpc
  %bt_pos  = load i64, ptr %p_bpos
  %bt_ttop = load i32, ptr %p_btr
  br label %unwind
unwind:
  %ut = phi i32 [ %ttop, %bt_pop ], [ %ut1, %unwind_body ]
  %uc = icmp sgt i32 %ut, %bt_ttop
  br i1 %uc, label %unwind_body, label %bt_done
unwind_body:
  %ut1 = sub i32 %ut, 1
  %u64 = zext i32 %ut1 to i64
  %usp = getelementptr [2048 x i32], ptr %tr_slot, i64 0, i64 %u64
  %uvp = getelementptr [2048 x i64], ptr %tr_val,  i64 0, i64 %u64
  %us  = load i32, ptr %usp
  %uv  = load i64, ptr %uvp
  %us64 = zext i32 %us to i64
  %rslp = getelementptr i64, ptr %slots20, i64 %us64
  store i64 %uv, ptr %rslp
  br label %unwind
bt_done:
  %bt_steps = add i32 %nsteps0, 0
  br label %step

ret_false:
  %end_steps = phi i32 [ %steps, %step ], [ %nsteps0, %backtrack ]
  store i32 %end_steps, ptr %total_steps
  ret i1 false
}

; =============================================================================
; Exported Entry Point: @re_match_nfa
; =============================================================================

define i64 @re_match_nfa(ptr %pat, i64 %plen, ptr %subj, i64 %slen, i64 %start_pos,
                         ptr %out_starts, ptr %out_ends, i64 %max_caps, i32 %caseless) "no-builtin-memset" {
entry:
  %bad_p = icmp slt i64 %plen, 0
  %bad_s = icmp slt i64 %slen, 0
  %pat_null = icmp eq ptr %pat, null
  %pat_pos  = icmp sgt i64 %plen, 0
  %bad_pn   = and i1 %pat_null, %pat_pos
  %subj_null = icmp eq ptr %subj, null
  %subj_pos  = icmp sgt i64 %slen, 0
  %bad_sn    = and i1 %subj_null, %subj_pos
  %bad_0 = or i1 %bad_p, %bad_s
  %bad_1 = or i1 %bad_pn, %bad_sn
  %bad_any = or i1 %bad_0, %bad_1
  br i1 %bad_any, label %ret_err, label %init_comp
ret_err:
  ret i64 -1

init_comp:
  %insts   = alloca [512 x %struct.ReInst], align 4
  %classes = alloca [64 x [32 x i8]], align 1
  %comp    = alloca %struct.ReComp, align 8
  %slots   = alloca [20 x i64], align 8
  %total_steps = alloca i32, align 4
  store i32 0, ptr %total_steps
  %f0 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 0
  %f1 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 1
  %f2 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 2
  %f3 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 3
  %f4 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 4
  %f5 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 5
  %f6 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 6
  %f7 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 7
  %f8 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 8
  %f9 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 9
  %f10 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 10
  %f11 = getelementptr %struct.ReComp, ptr %comp, i32 0, i32 11
  store ptr %pat,      ptr %f0
  store i64 %plen,     ptr %f1
  store i64 0,         ptr %f2
  store ptr %insts,    ptr %f3
  store i32 0,         ptr %f4
  store ptr %classes,  ptr %f5
  store i32 0,         ptr %f6
  store i32 1,         ptr %f7
  store i32 0,         ptr %f8
  store i32 %caseless, ptr %f9
  store i32 0,         ptr %f10
  store i32 0,         ptr %f11
  ; Emit SAVE(0), parse pattern, emit SAVE(1), emit MATCH
  call i32 @re_emit(ptr %comp, i32 8, i32 0, i32 0)
  call void @re_parse_alt(ptr %comp)
  call i32 @re_emit(ptr %comp, i32 8, i32 1, i32 0)
  call i32 @re_emit(ptr %comp, i32 0, i32 0, i32 0)
  ; Check for syntax error or unconsumed trailing ')'
  %err_v = load i32, ptr %f10
  %pos_v = load i64, ptr %f2
  %has_err = icmp ne i32 %err_v, 0
  %not_eof = icmp ne i64 %pos_v, %plen
  %bad_syn = or i1 %has_err, %not_eof
  br i1 %bad_syn, label %ret_err, label %chk_start

chk_start:
  %sp_neg = icmp slt i64 %start_pos, 0
  %sp_gt  = icmp sgt i64 %start_pos, %slen
  %no_pos = or i1 %sp_neg, %sp_gt
  br i1 %no_pos, label %ret_nomatch, label %search_loop

ret_nomatch:
  ret i64 0

search_loop:
  %tpos = phi i64 [ %start_pos, %chk_start ], [ %ntpos, %search_next ]
  %sc   = icmp sle i64 %tpos, %slen
  br i1 %sc, label %init_slots, label %ret_nomatch

init_slots:
  br label %sl_loop
sl_loop:
  %si = phi i64 [ 0, %init_slots ], [ %nsi, %sl_body ]
  %slc = icmp slt i64 %si, 20
  br i1 %slc, label %sl_body, label %run_vm
sl_body:
  %slp = getelementptr [20 x i64], ptr %slots, i64 0, i64 %si
  store i64 -1, ptr %slp
  %nsi = add i64 %si, 1
  br label %sl_loop

run_vm:
  %matched = call i1 @re_exec(ptr %insts, ptr %classes, ptr %subj, i64 %slen,
                              i64 %tpos, i32 %caseless, ptr %slots, ptr %total_steps)
  br i1 %matched, label %copy_caps, label %chk_budget

chk_budget:
  %cur_steps = load i32, ptr %total_steps
  %budget_out = icmp sge i32 %cur_steps, 1000000
  br i1 %budget_out, label %ret_nomatch, label %search_next

search_next:
  %ntpos = add i64 %tpos, 1
  br label %search_loop

copy_caps:
  %ng32 = load i32, ptr %f7
  %ng64 = zext i32 %ng32 to i64
  %cap_le0 = icmp sle i64 %max_caps, 0
  %os_null = icmp eq ptr %out_starts, null
  %oe_null = icmp eq ptr %out_ends, null
  %no_out0 = or i1 %cap_le0, %os_null
  %no_out  = or i1 %no_out0, %oe_null
  br i1 %no_out, label %ret_ok, label %do_copy_caps
do_copy_caps:
  %lt_cap = icmp slt i64 %ng64, %max_caps
  %ncopy  = select i1 %lt_cap, i64 %ng64, i64 %max_caps
  br label %cloop
cloop:
  %gi = phi i64 [ 0, %do_copy_caps ], [ %ngi, %cbody ]
  %gc = icmp slt i64 %gi, %ncopy
  br i1 %gc, label %cbody, label %ret_ok
cbody:
  %s_idx = shl i64 %gi, 1
  %e_idx = or i64 %s_idx, 1
  %sp_p  = getelementptr [20 x i64], ptr %slots, i64 0, i64 %s_idx
  %ep_p  = getelementptr [20 x i64], ptr %slots, i64 0, i64 %e_idx
  %sv    = load i64, ptr %sp_p
  %ev    = load i64, ptr %ep_p
  %os_p  = getelementptr i64, ptr %out_starts, i64 %gi
  %oe_p  = getelementptr i64, ptr %out_ends,   i64 %gi
  store i64 %sv, ptr %os_p
  store i64 %ev, ptr %oe_p
  %ngi = add i64 %gi, 1
  br label %cloop

ret_ok:
  ret i64 %ng64
}
