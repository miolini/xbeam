; =============================================================================
; xbeam Pure LLVM IR Native AArch64 (ARM64) JIT Compiler
; File: ir/jit/jit_arm64.ll
;
; Emits executable AArch64 machine code directly from OTP 28 BEAM bytecode.
; Works on both macOS Apple Silicon (host_darwin_arm64) and bare-metal
; AArch64 QEMU/HVF unikernel (unikernel_arm64).
;
; Pinned callee-saved registers (docs/ABI.md Section 5):
;   x19 = %struct.Process*
;   x20 = htop  (proc + 40)
;   x21 = stop  (proc + 48)
;   x22 = fcalls (proc + 16)
;   x23 = &proc->xregs[0] (proc + 240)
;   x24 = saved scratch
; =============================================================================

%struct.Process = type {
  i64, i64, i64, i64, ptr, ptr, ptr, ptr, i64, ptr, ptr, ptr,
  ptr, ptr, ptr, i64, i64, i64, i64, ptr, ptr, ptr, i64, i64,
  i64, ptr, i64, ptr, ptr, ptr, [256 x i64], [16 x double]
}

%struct.Module = type {
  i64, i64, ptr, i64, ptr, i64, ptr, i64, ptr, i64, ptr, ptr,
  i64, ptr, ptr, i64, ptr
}

%struct.Export = type {
  i64, i64, i64, i64, ptr, ptr, ptr, ptr
}

%struct.JitBuffer = type {
  ptr, i64, i64, i64, ptr, i64, ptr, i64, i64, i64
}

%struct.JitReloc = type {
  i64, i64, i64
}

%struct.BeamOp = type {
  i64, i64
}

; External functions from jit_core.ll
declare ptr  @jit_buf_create(i64, i64, i64)
declare void @jit_buf_begin_write(ptr)
declare void @jit_buf_end_write(ptr)
declare i64  @jit_buf_cursor(ptr)
declare void @jit_buf_emit_u32(ptr, i32)
declare void @jit_buf_set_label(ptr, i64)
declare void @jit_buf_add_reloc(ptr, i64, i64, i64)
declare void @jit_buf_mark_overflow(ptr)
declare i64  @jit_buf_overflowed(ptr)
declare void @jit_record_compiled_func()
declare i64  @jit_decode_operand(ptr, i64, ptr, ptr)
declare i64  @jit_classify_bif2(ptr, i64)

declare i64  @jit_helper_call_bif(ptr, ptr, i64, i64)
declare i64  @jit_helper_bif1_args(ptr, ptr, i64, i64)
declare i64  @jit_helper_bif2_args(ptr, ptr, i64, i64, i64)
declare i64  @jit_helper_call_ext(ptr, ptr, i64, i64, ptr)
declare i64  @jit_helper_gc_check(ptr, i64, i64)
declare i64  @jit_helper_alloc_cons(ptr, i64, i64)
declare ptr  @jit_helper_alloc_tuple_raw(ptr, i64)
declare i64  @jit_helper_term_cmp(i64, i64)
declare i64  @jit_helper_term_eq_exact(i64, i64)
declare i64  @jit_helper_send(ptr)
declare i64  @jit_helper_interp_fallback(ptr, ptr, ptr)
declare void @jit_helper_raise_badarith(ptr)
declare i64  @jit_helper_box_float(ptr, i64)
declare i64  @jit_helper_fconv_slow(ptr, i64, i64)
declare i64  @jit_helper_map_put(ptr, i64, i64, i64, i64)
declare i64  @jit_helper_map_get_elem(ptr, i64, i64)
declare ptr  @jit_helper_make_fun_raw(ptr, ptr, i64, i64)
declare i64  @jit_helper_call_fun(ptr, i64, i64)
declare i64  @jit_helper_loop_rec(ptr)
declare void @jit_helper_loop_rec_end(ptr)
declare void @jit_helper_remove_message(ptr)
declare void @jit_helper_timeout(ptr)
declare i64  @jit_helper_wait_timeout(ptr, i64)
declare i64  @jit_register_try_mod(ptr)
declare void @jit_register_cp_map(ptr, ptr)
declare i64  @jit_helper_catch_push(ptr, ptr, ptr, i64, ptr)
declare void @jit_helper_catch_pop(ptr)
declare void @jit_helper_catch_end_pop(ptr)
declare void @jit_helper_raise_tagged(ptr, i64, i64)
declare void @jit_helper_raise_try_clause(ptr, i64)
declare void @jit_helper_raise_exc(ptr, i64, i64)
declare void @jit_skip_op_or_list(ptr, i64, ptr)
declare i64  @jit_helper_apply(ptr, ptr, i64, ptr)
declare i64  @jit_helper_exec_bc_op(ptr, ptr, ptr, ptr)

; =============================================================================
; Part 1: Pure LLVM IR AArch64 Machine-Code Instruction Encoders
; =============================================================================

; MOVZ Xd, #imm16, LSL #(hw*16)
define void @arm64_emit_movz(ptr %jb, i32 %rd, i32 %imm16, i32 %hw) {
entry:
  %hw_s = shl i32 %hw, 21
  %imm_m = and i32 %imm16, 65535
  %imm_s = shl i32 %imm_m, 5
  %rd_m = and i32 %rd, 31
  ; 0xD2800000 = -763363328
  %w0 = or i32 -763363328, %hw_s
  %w1 = or i32 %w0, %imm_s
  %w2 = or i32 %w1, %rd_m
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; MOVK Xd, #imm16, LSL #(hw*16)
define void @arm64_emit_movk(ptr %jb, i32 %rd, i32 %imm16, i32 %hw) {
entry:
  %hw_s = shl i32 %hw, 21
  %imm_m = and i32 %imm16, 65535
  %imm_s = shl i32 %imm_m, 5
  %rd_m = and i32 %rd, 31
  ; 0xF2800000 = -226492416
  %w0 = or i32 -226492416, %hw_s
  %w1 = or i32 %w0, %imm_s
  %w2 = or i32 %w1, %rd_m
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; Materialize any 64-bit immediate into Xd (1..4 instructions)
define void @arm64_emit_mov_imm64(ptr %jb, i32 %rd, i64 %val) {
entry:
  %c0 = trunc i64 %val to i32
  %c0m = and i32 %c0, 65535
  call void @arm64_emit_movz(ptr %jb, i32 %rd, i32 %c0m, i32 0)

  %s1 = lshr i64 %val, 16
  %c1 = trunc i64 %s1 to i32
  %c1m = and i32 %c1, 65535
  %nz1 = icmp ne i32 %c1m, 0
  br i1 %nz1, label %do_c1, label %chk_c2

do_c1:
  call void @arm64_emit_movk(ptr %jb, i32 %rd, i32 %c1m, i32 1)
  br label %chk_c2

chk_c2:
  %s2 = lshr i64 %val, 32
  %c2 = trunc i64 %s2 to i32
  %c2m = and i32 %c2, 65535
  %nz2 = icmp ne i32 %c2m, 0
  br i1 %nz2, label %do_c2, label %chk_c3

do_c2:
  call void @arm64_emit_movk(ptr %jb, i32 %rd, i32 %c2m, i32 2)
  br label %chk_c3

chk_c3:
  %s3 = lshr i64 %val, 48
  %c3 = trunc i64 %s3 to i32
  %c3m = and i32 %c3, 65535
  %nz3 = icmp ne i32 %c3m, 0
  br i1 %nz3, label %do_c3, label %done

do_c3:
  call void @arm64_emit_movk(ptr %jb, i32 %rd, i32 %c3m, i32 3)
  br label %done

done:
  ret void
}

; MOV Xd, Xm  (ORR Xd, XZR, Xm) -> 0xAA0003E0 | (rm << 16) | rd
define void @arm64_emit_mov_reg(ptr %jb, i32 %rd, i32 %rm) {
entry:
  %rm_s = shl i32 %rm, 16
  %rd_m = and i32 %rd, 31
  ; 0xAA0003E0 = -1442839584
  %w0 = or i32 -1442839584, %rm_s
  %w1 = or i32 %w0, %rd_m
  call void @jit_buf_emit_u32(ptr %jb, i32 %w1)
  ret void
}

; LDR Xt, [Xn, #byte_off] (handles byte_off > 32760 safely via x15)
define void @arm64_emit_ldr(ptr %jb, i32 %rt, i32 %rn, i32 %byte_off) {
entry:
  %in_range = icmp ule i32 %byte_off, 32760
  br i1 %in_range, label %fast, label %large

fast:
  %imm12 = lshr i32 %byte_off, 3
  %imm_m = and i32 %imm12, 4095
  %imm_s = shl i32 %imm_m, 10
  %rn_s = shl i32 %rn, 5
  %rt_m = and i32 %rt, 31
  ; 0xF9400000 = -113246208
  %w0 = or i32 -113246208, %imm_s
  %w1 = or i32 %w0, %rn_s
  %w2 = or i32 %w1, %rt_m
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void

large:
  %off64 = zext i32 %byte_off to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 15, i64 %off64)
  call void @arm64_emit_add_reg(ptr %jb, i32 15, i32 %rn, i32 15)
  %rt_m2 = and i32 %rt, 31
  ; LDR rt, [x15, #0]: 0xF9400000 | (15 << 5) | rt
  %w0_l = or i32 -113245728, %rt_m2
  call void @jit_buf_emit_u32(ptr %jb, i32 %w0_l)
  ret void
}

; STR Xt, [Xn, #byte_off] (handles byte_off > 32760 safely via x15)
define void @arm64_emit_str(ptr %jb, i32 %rt, i32 %rn, i32 %byte_off) {
entry:
  %in_range = icmp ule i32 %byte_off, 32760
  br i1 %in_range, label %fast, label %large

fast:
  %imm12 = lshr i32 %byte_off, 3
  %imm_m = and i32 %imm12, 4095
  %imm_s = shl i32 %imm_m, 10
  %rn_s = shl i32 %rn, 5
  %rt_m = and i32 %rt, 31
  ; 0xF9000000 = -117440512
  %w0 = or i32 -117440512, %imm_s
  %w1 = or i32 %w0, %rn_s
  %w2 = or i32 %w1, %rt_m
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void

large:
  %off64 = zext i32 %byte_off to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 15, i64 %off64)
  call void @arm64_emit_add_reg(ptr %jb, i32 15, i32 %rn, i32 15)
  %rt_m2 = and i32 %rt, 31
  ; STR rt, [x15, #0]: 0xF9000000 | (15 << 5) | rt
  %w0_l = or i32 -117440032, %rt_m2
  call void @jit_buf_emit_u32(ptr %jb, i32 %w0_l)
  ret void
}

; STP Xt1, Xt2, [Xn, #signed_off]! (pre-index) -> 0xA9800000
define void @arm64_emit_stp_pre(ptr %jb, i32 %rt1, i32 %rt2, i32 %rn, i32 %byte_off) {
entry:
  %imm7 = ashr i32 %byte_off, 3
  %imm_m = and i32 %imm7, 127
  %imm_s = shl i32 %imm_m, 15
  %rt2_s = shl i32 %rt2, 10
  %rn_s = shl i32 %rn, 5
  ; 0xA9800000 = -1451229184
  %w0 = or i32 -1451229184, %imm_s
  %w1 = or i32 %w0, %rt2_s
  %w2 = or i32 %w1, %rn_s
  %w3 = or i32 %w2, %rt1
  call void @jit_buf_emit_u32(ptr %jb, i32 %w3)
  ret void
}

; STP Xt1, Xt2, [Xn, #signed_off] (offset) -> 0xA9000000
define void @arm64_emit_stp_off(ptr %jb, i32 %rt1, i32 %rt2, i32 %rn, i32 %byte_off) {
entry:
  %imm7 = ashr i32 %byte_off, 3
  %imm_m = and i32 %imm7, 127
  %imm_s = shl i32 %imm_m, 15
  %rt2_s = shl i32 %rt2, 10
  %rn_s = shl i32 %rn, 5
  ; 0xA9000000 = -1459617792
  %w0 = or i32 -1459617792, %imm_s
  %w1 = or i32 %w0, %rt2_s
  %w2 = or i32 %w1, %rn_s
  %w3 = or i32 %w2, %rt1
  call void @jit_buf_emit_u32(ptr %jb, i32 %w3)
  ret void
}

; LDP Xt1, Xt2, [Xn], #signed_off (post-index) -> 0xA8C00000
define void @arm64_emit_ldp_post(ptr %jb, i32 %rt1, i32 %rt2, i32 %rn, i32 %byte_off) {
entry:
  %imm7 = ashr i32 %byte_off, 3
  %imm_m = and i32 %imm7, 127
  %imm_s = shl i32 %imm_m, 15
  %rt2_s = shl i32 %rt2, 10
  %rn_s = shl i32 %rn, 5
  ; 0xA8C00000 = -1463812096
  %w0 = or i32 -1463812096, %imm_s
  %w1 = or i32 %w0, %rt2_s
  %w2 = or i32 %w1, %rn_s
  %w3 = or i32 %w2, %rt1
  call void @jit_buf_emit_u32(ptr %jb, i32 %w3)
  ret void
}

; LDP Xt1, Xt2, [Xn, #signed_off] (offset) -> 0xA9400000
define void @arm64_emit_ldp_off(ptr %jb, i32 %rt1, i32 %rt2, i32 %rn, i32 %byte_off) {
entry:
  %imm7 = ashr i32 %byte_off, 3
  %imm_m = and i32 %imm7, 127
  %imm_s = shl i32 %imm_m, 15
  %rt2_s = shl i32 %rt2, 10
  %rn_s = shl i32 %rn, 5
  ; 0xA9400000 = -1455423488
  %w0 = or i32 -1455423488, %imm_s
  %w1 = or i32 %w0, %rt2_s
  %w2 = or i32 %w1, %rn_s
  %w3 = or i32 %w2, %rt1
  call void @jit_buf_emit_u32(ptr %jb, i32 %w3)
  ret void
}

; ADD Xd, Xn, #imm12 -> 0x91000000 (handles imm > 4095 safely via x15)
define void @arm64_emit_add_imm(ptr %jb, i32 %rd, i32 %rn, i32 %imm12) {
entry:
  %in_range = icmp ule i32 %imm12, 4095
  br i1 %in_range, label %fast, label %large

fast:
  %im = and i32 %imm12, 4095
  %is = shl i32 %im, 10
  %rs = shl i32 %rn, 5
  ; 0x91000000 = -1862270976
  %w0 = or i32 -1862270976, %is
  %w1 = or i32 %w0, %rs
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void

large:
  %imm64 = zext i32 %imm12 to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 15, i64 %imm64)
  call void @arm64_emit_add_reg(ptr %jb, i32 %rd, i32 %rn, i32 15)
  ret void
}

; SUB Xd, Xn, #imm12 -> 0xD1000000 (handles imm > 4095 safely via x15)
define void @arm64_emit_sub_imm(ptr %jb, i32 %rd, i32 %rn, i32 %imm12) {
entry:
  %in_range = icmp ule i32 %imm12, 4095
  br i1 %in_range, label %fast, label %large

fast:
  %im = and i32 %imm12, 4095
  %is = shl i32 %im, 10
  %rs = shl i32 %rn, 5
  ; 0xD1000000 = -788529152
  %w0 = or i32 -788529152, %is
  %w1 = or i32 %w0, %rs
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void

large:
  %imm64 = zext i32 %imm12 to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 15, i64 %imm64)
  call void @arm64_emit_sub_reg(ptr %jb, i32 %rd, i32 %rn, i32 15)
  ret void
}

; SUBS Xd, Xn, #imm12 -> 0xF1000000
define void @arm64_emit_subs_imm(ptr %jb, i32 %rd, i32 %rn, i32 %imm12) {
entry:
  %im = and i32 %imm12, 4095
  %is = shl i32 %im, 10
  %rs = shl i32 %rn, 5
  ; 0xF1000000 = -251658240
  %w0 = or i32 -251658240, %is
  %w1 = or i32 %w0, %rs
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; ADD Xd, Xn, Xm -> 0x8B000000
define void @arm64_emit_add_reg(ptr %jb, i32 %rd, i32 %rn, i32 %rm) {
entry:
  %ms = shl i32 %rm, 16
  %ns = shl i32 %rn, 5
  ; 0x8B000000 = -1962934272
  %w0 = or i32 -1962934272, %ms
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; SUB Xd, Xn, Xm -> 0xCB000000
define void @arm64_emit_sub_reg(ptr %jb, i32 %rd, i32 %rn, i32 %rm) {
entry:
  %ms = shl i32 %rm, 16
  %ns = shl i32 %rn, 5
  ; 0xCB000000 = -889192448
  %w0 = or i32 -889192448, %ms
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; CMP Xn, Xm (SUBS XZR, Xn, Xm) -> 0xEB00001F
define void @arm64_emit_cmp_reg(ptr %jb, i32 %rn, i32 %rm) {
entry:
  %ms = shl i32 %rm, 16
  %ns = shl i32 %rn, 5
  ; 0xEB00001F = -352321505
  %w0 = or i32 -352321505, %ms
  %w1 = or i32 %w0, %ns
  call void @jit_buf_emit_u32(ptr %jb, i32 %w1)
  ret void
}

; MUL Xd, Xn, Xm -> 0x9B007C00
define void @arm64_emit_mul(ptr %jb, i32 %rd, i32 %rn, i32 %rm) {
entry:
  %ms = shl i32 %rm, 16
  %ns = shl i32 %rn, 5
  ; 0x9B007C00 = -1694467072
  %w0 = or i32 -1694467072, %ms
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; SMULH Xd, Xn, Xm -> 0x9B407C00
define void @arm64_emit_smulh(ptr %jb, i32 %rd, i32 %rn, i32 %rm) {
entry:
  %ms = shl i32 %rm, 16
  %ns = shl i32 %rn, 5
  ; 0x9B407C00 = -1690272768
  %w0 = or i32 -1690272768, %ms
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; AND Xd, Xn, Xm -> 0x8A000000
define void @arm64_emit_and_reg(ptr %jb, i32 %rd, i32 %rn, i32 %rm) {
entry:
  %ms = shl i32 %rm, 16
  %ns = shl i32 %rn, 5
  ; 0x8A000000 = -1979711488
  %w0 = or i32 -1979711488, %ms
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; ORR Xd, Xn, Xm -> 0xAA000000
define void @arm64_emit_orr_reg(ptr %jb, i32 %rd, i32 %rn, i32 %rm) {
entry:
  %ms = shl i32 %rm, 16
  %ns = shl i32 %rn, 5
  ; 0xAA000000 = -1442840576
  %w0 = or i32 -1442840576, %ms
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; ASR Xd, Xn, #shift -> 0x9340FC00 | (shift << 16) | (rn << 5) | rd
define void @arm64_emit_asr_imm(ptr %jb, i32 %rd, i32 %rn, i32 %shift) {
entry:
  %sm = and i32 %shift, 63
  %ss = shl i32 %sm, 16
  %ns = shl i32 %rn, 5
  ; 0x9340FC00 = -1824457728
  %w0 = or i32 -1824457728, %ss
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; LSR Xd, Xn, #shift -> 0xD340FC00 | (shift << 16) | (rn << 5) | rd
define void @arm64_emit_lsr_imm(ptr %jb, i32 %rd, i32 %rn, i32 %shift) {
entry:
  %sm = and i32 %shift, 63
  %ss = shl i32 %sm, 16
  %ns = shl i32 %rn, 5
  ; 0xD340FC00 = -750715904
  %w0 = or i32 -750715904, %ss
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; LSL Xd, Xn, #shift -> 0xD3400000 | (((64-shift)&63)<<16) | ((63-shift)<<10) | (rn<<5) | rd
define void @arm64_emit_lsl_imm(ptr %jb, i32 %rd, i32 %rn, i32 %shift) {
entry:
  %immr0 = sub i32 64, %shift
  %immr = and i32 %immr0, 63
  %imms0 = sub i32 63, %shift
  %imms = and i32 %imms0, 63
  %rs = shl i32 %immr, 16
  %ss = shl i32 %imms, 10
  %ns = shl i32 %rn, 5
  ; 0xD3400000 = -750780416
  %w0 = or i32 -750780416, %rs
  %w1 = or i32 %w0, %ss
  %w2 = or i32 %w1, %ns
  %w3 = or i32 %w2, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w3)
  ret void
}

; ADR Xd, #byte_off -> 0x10000000 | ((off & 3) << 29) | (((off >> 2) & 0x7FFFF) << 5) | rd
define void @arm64_emit_adr(ptr %jb, i32 %rd, i32 %byte_off) {
entry:
  %lo = and i32 %byte_off, 3
  %lo_s = shl i32 %lo, 29
  %hi0 = ashr i32 %byte_off, 2
  %hi = and i32 %hi0, 524287
  %hi_s = shl i32 %hi, 5
  ; 0x10000000 = 268435456
  %w0 = or i32 268435456, %lo_s
  %w1 = or i32 %w0, %hi_s
  %w2 = or i32 %w1, %rd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; B #byte_off -> 0x14000000 | ((byte_off >> 2) & 0x03FFFFFF)
define void @arm64_emit_b(ptr %jb, i32 %byte_off) {
entry:
  %woff = ashr i32 %byte_off, 2
  %wm = and i32 %woff, 67108863
  ; 0x14000000 = 335544320
  %w = or i32 335544320, %wm
  call void @jit_buf_emit_u32(ptr %jb, i32 %w)
  ret void
}

; B.cond #byte_off -> 0x54000000 | (((byte_off >> 2) & 0x7FFFF) << 5) | cond
; cond: 0=EQ, 1=NE, 10=GE, 11=LT, 12=GT, 13=LE
define void @arm64_emit_b_cond(ptr %jb, i32 %cond, i32 %byte_off) {
entry:
  %woff = ashr i32 %byte_off, 2
  %wm = and i32 %woff, 524287
  %ws = shl i32 %wm, 5
  %cm = and i32 %cond, 15
  ; 0x54000000 = 1409286144
  %w0 = or i32 1409286144, %ws
  %w1 = or i32 %w0, %cm
  call void @jit_buf_emit_u32(ptr %jb, i32 %w1)
  ret void
}

; CBZ Xt, #byte_off -> 0xB4000000
define void @arm64_emit_cbz(ptr %jb, i32 %rt, i32 %byte_off) {
entry:
  %woff = ashr i32 %byte_off, 2
  %wm = and i32 %woff, 524287
  %ws = shl i32 %wm, 5
  ; 0xB4000000 = -1275068416
  %w0 = or i32 -1275068416, %ws
  %w1 = or i32 %w0, %rt
  call void @jit_buf_emit_u32(ptr %jb, i32 %w1)
  ret void
}

; CBNZ Xt, #byte_off -> 0xB5000000
define void @arm64_emit_cbnz(ptr %jb, i32 %rt, i32 %byte_off) {
entry:
  %woff = ashr i32 %byte_off, 2
  %wm = and i32 %woff, 524287
  %ws = shl i32 %wm, 5
  ; 0xB5000000 = -1258291200
  %w0 = or i32 -1258291200, %ws
  %w1 = or i32 %w0, %rt
  call void @jit_buf_emit_u32(ptr %jb, i32 %w1)
  ret void
}

; BR Xn -> 0xD61F0000 | (rn << 5)
define void @arm64_emit_br(ptr %jb, i32 %rn) {
entry:
  %ns = shl i32 %rn, 5
  ; 0xD61F0000 = -702611456
  %w = or i32 -702611456, %ns
  call void @jit_buf_emit_u32(ptr %jb, i32 %w)
  ret void
}

; BLR Xn -> 0xD63F0000 | (rn << 5)
define void @arm64_emit_blr(ptr %jb, i32 %rn) {
entry:
  %ns = shl i32 %rn, 5
  ; 0xD63F0000 = -700514304
  %w = or i32 -700514304, %ns
  call void @jit_buf_emit_u32(ptr %jb, i32 %w)
  ret void
}

; RET -> 0xD65F03C0 (-698416192)
define void @arm64_emit_ret(ptr %jb) {
entry:
  call void @jit_buf_emit_u32(ptr %jb, i32 -698416192)
  ret void
}

; --- AArch64 Floating-Point (IEEE-754 double) Encoders ---

; LDR Dt, [Xn, #byte_off] -> 0xFD400000 | (((off>>3)&0xFFF)<<10) | (rn<<5) | dt
define void @arm64_emit_ldr_d(ptr %jb, i32 %dt, i32 %rn, i32 %byte_off) {
entry:
  %imm12 = lshr i32 %byte_off, 3
  %im = and i32 %imm12, 4095
  %is = shl i32 %im, 10
  %ns = shl i32 %rn, 5
  %dm = and i32 %dt, 31
  ; 0xFD400000 = -46137344
  %w0 = or i32 -46137344, %is
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %dm
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; STR Dt, [Xn, #byte_off] -> 0xFD000000 | (((off>>3)&0xFFF)<<10) | (rn<<5) | dt
define void @arm64_emit_str_d(ptr %jb, i32 %dt, i32 %rn, i32 %byte_off) {
entry:
  %imm12 = lshr i32 %byte_off, 3
  %im = and i32 %imm12, 4095
  %is = shl i32 %im, 10
  %ns = shl i32 %rn, 5
  %dm = and i32 %dt, 31
  ; 0xFD000000 = -50331648
  %w0 = or i32 -50331648, %is
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %dm
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; SCVTF Dd, Xn -> 0x9E620000 | (rn<<5) | dd
define void @arm64_emit_scvtf_dx(ptr %jb, i32 %dd, i32 %xn) {
entry:
  %ns = shl i32 %xn, 5
  %dm = and i32 %dd, 31
  ; 0x9E620000 = -1637744640
  %w0 = or i32 -1637744640, %ns
  %w1 = or i32 %w0, %dm
  call void @jit_buf_emit_u32(ptr %jb, i32 %w1)
  ret void
}

; FADD Dd, Dn, Dm -> 0x1E602800 (509618176)
define void @arm64_emit_fadd_d(ptr %jb, i32 %dd, i32 %dn, i32 %dm) {
entry:
  %ms = shl i32 %dm, 16
  %ns = shl i32 %dn, 5
  %w0 = or i32 509618176, %ms
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %dd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; FSUB Dd, Dn, Dm -> 0x1E603800 (509622272)
define void @arm64_emit_fsub_d(ptr %jb, i32 %dd, i32 %dn, i32 %dm) {
entry:
  %ms = shl i32 %dm, 16
  %ns = shl i32 %dn, 5
  %w0 = or i32 509622272, %ms
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %dd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; FMUL Dd, Dn, Dm -> 0x1E600800 (509609984)
define void @arm64_emit_fmul_d(ptr %jb, i32 %dd, i32 %dn, i32 %dm) {
entry:
  %ms = shl i32 %dm, 16
  %ns = shl i32 %dn, 5
  %w0 = or i32 509609984, %ms
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %dd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; FDIV Dd, Dn, Dm -> 0x1E601800 (509614080)
define void @arm64_emit_fdiv_d(ptr %jb, i32 %dd, i32 %dn, i32 %dm) {
entry:
  %ms = shl i32 %dm, 16
  %ns = shl i32 %dn, 5
  %w0 = or i32 509614080, %ms
  %w1 = or i32 %w0, %ns
  %w2 = or i32 %w1, %dd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w2)
  ret void
}

; FNEG Dd, Dn -> 0x1E614000 (509689856)
define void @arm64_emit_fneg_d(ptr %jb, i32 %dd, i32 %dn) {
entry:
  %ns = shl i32 %dn, 5
  %w0 = or i32 509689856, %ns
  %w1 = or i32 %w0, %dd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w1)
  ret void
}

; FMOV Xd, Dn -> 0x9E660000 (-1637482496)
define void @arm64_emit_fmov_xd(ptr %jb, i32 %xd, i32 %dn) {
entry:
  %ns = shl i32 %dn, 5
  %w0 = or i32 -1637482496, %ns
  %w1 = or i32 %w0, %xd
  call void @jit_buf_emit_u32(ptr %jb, i32 %w1)
  ret void
}

; Native ARM64 FP binary op (kind: 0=fadd, 1=fsub, 2=fmul, 3=fdiv) with IEEE-754 NaN/Inf -> badarith
define internal void @arm64_emit_fp_binop(ptr %jb, i64 %kind, i64 %fr_a, i64 %fr_b, i64 %fr_dst, i64 %fail_lbl) {
entry:
  %a_off64 = mul i64 %fr_a, 8
  %a_off_i = add i64 %a_off64, 2288
  %a_off = trunc i64 %a_off_i to i32
  %b_off64 = mul i64 %fr_b, 8
  %b_off_i = add i64 %b_off64, 2288
  %b_off = trunc i64 %b_off_i to i32
  %d_off64 = mul i64 %fr_dst, 8
  %d_off_i = add i64 %d_off64, 2288
  %d_off = trunc i64 %d_off_i to i32

  call void @arm64_emit_ldr_d(ptr %jb, i32 0, i32 19, i32 %a_off)
  call void @arm64_emit_ldr_d(ptr %jb, i32 1, i32 19, i32 %b_off)
  switch i64 %kind, label %do_fdiv [
    i64 0, label %do_fadd
    i64 1, label %do_fsub
    i64 2, label %do_fmul
  ]

do_fadd:
  call void @arm64_emit_fadd_d(ptr %jb, i32 0, i32 0, i32 1)
  br label %chk_finite

do_fsub:
  call void @arm64_emit_fsub_d(ptr %jb, i32 0, i32 0, i32 1)
  br label %chk_finite

do_fmul:
  call void @arm64_emit_fmul_d(ptr %jb, i32 0, i32 0, i32 1)
  br label %chk_finite

do_fdiv:
  call void @arm64_emit_fdiv_d(ptr %jb, i32 0, i32 0, i32 1)
  br label %chk_finite

chk_finite:
  ; Check NaN / Inf: (bits & 0x7FF0000000000000) == 0x7FF0000000000000 -> badarith
  call void @arm64_emit_fmov_xd(ptr %jb, i32 9, i32 0)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 10, i64 9218868437227405312)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %ok_br = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 1, i32 0) ; b.ne .finite_ok
  ; Non-finite -> raise badarith (or branch to fail_lbl)
  %has_fail = icmp ne i64 %fail_lbl, 0
  br i1 %has_fail, label %to_fail, label %to_badarith

to_fail:
  call void @arm64_emit_b_label(ptr %jb, i64 %fail_lbl)
  br label %finite_ok

to_badarith:
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %ba_fn = ptrtoint ptr @jit_helper_raise_badarith to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %ba_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56) ; epilogue_exit (2)
  br label %finite_ok

finite_ok:
  call void @arm64_patch_bcond_here(ptr %jb, i64 %ok_br)
  call void @arm64_emit_str_d(ptr %jb, i32 0, i32 19, i32 %d_off)
  ret void
}

; Emit branch to BEAM label (records relocation kind 0 = B)
define void @arm64_emit_b_label(ptr %jb, i64 %label) {
entry:
  %off = call i64 @jit_buf_cursor(ptr %jb)
  call void @jit_buf_add_reloc(ptr %jb, i64 %off, i64 %label, i64 0)
  call void @arm64_emit_b(ptr %jb, i32 0)
  ret void
}

; Emit conditional branch to BEAM label (records relocation kind 1 = B.cond)
define void @arm64_emit_bcond_label(ptr %jb, i32 %cond, i64 %label) {
entry:
  %off = call i64 @jit_buf_cursor(ptr %jb)
  call void @jit_buf_add_reloc(ptr %jb, i64 %off, i64 %label, i64 1)
  call void @arm64_emit_b_cond(ptr %jb, i32 %cond, i32 0)
  ret void
}

; Emit ADR Xd, <BEAM label> (records relocation kind 2 = ADR)
define void @arm64_emit_adr_label(ptr %jb, i32 %rd, i64 %label) {
entry:
  %off = call i64 @jit_buf_cursor(ptr %jb)
  call void @jit_buf_add_reloc(ptr %jb, i64 %off, i64 %label, i64 2)
  call void @arm64_emit_adr(ptr %jb, i32 %rd, i32 0)
  ret void
}

; Patch a previously emitted B.cond at %patch_off to jump to current cursor
define void @arm64_patch_bcond_here(ptr %jb, i64 %patch_off) {
entry:
  %cur = call i64 @jit_buf_cursor(ptr %jb)
  %delta64 = sub i64 %cur, %patch_off
  %delta = trunc i64 %delta64 to i32
  %woff = ashr i32 %delta, 2
  %wm = and i32 %woff, 524287
  %ws = shl i32 %wm, 5
  %base_ptr = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %base = load ptr, ptr %base_ptr, align 8
  %p = getelementptr i8, ptr %base, i64 %patch_off
  %old = load i32, ptr %p, align 1
  ; Preserve opcode + cond (mask ~0x00FFFFE0 = -16777185)
  %cleared = and i32 %old, -16777185
  %patched = or i32 %cleared, %ws
  store i32 %patched, ptr %p, align 1
  ret void
}

; Patch a previously emitted B at %patch_off to jump to current cursor
define void @arm64_patch_b_here(ptr %jb, i64 %patch_off) {
entry:
  %cur = call i64 @jit_buf_cursor(ptr %jb)
  %delta64 = sub i64 %cur, %patch_off
  %delta = trunc i64 %delta64 to i32
  %woff = ashr i32 %delta, 2
  %wm = and i32 %woff, 67108863
  %patched = or i32 335544320, %wm
  %base_ptr = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %base = load ptr, ptr %base_ptr, align 8
  %p = getelementptr i8, ptr %base, i64 %patch_off
  store i32 %patched, ptr %p, align 1
  ret void
}

; =============================================================================
; Part 2: ARM64 Trampoline, Epilogues, Sync Helpers, Operand Load/Store
; =============================================================================
; Fixed offsets at start of JitBuffer:
;   0  : trampoline (x0 = proc, x1 = target_body)
;   40 : epilogue_yield      (returns 0)
;   48 : epilogue_wait       (returns 1)
;   56 : epilogue_exit       (returns 2)
;   64 : epilogue_ret_interp (returns 3, leaving bytecode CP in proc->cp)
;   68 : epilogue_common     (syncs htop/stop/fcalls, restores regs, returns x0)

define internal void @arm64_emit_trampoline_and_epilogues(ptr %jb) {
entry:
  ; Offset 0: trampoline
  call void @arm64_emit_stp_pre(ptr %jb, i32 29, i32 30, i32 31, i32 -64)
  call void @arm64_emit_stp_off(ptr %jb, i32 19, i32 20, i32 31, i32 16)
  call void @arm64_emit_stp_off(ptr %jb, i32 21, i32 22, i32 31, i32 32)
  call void @arm64_emit_stp_off(ptr %jb, i32 23, i32 24, i32 31, i32 48)
  call void @arm64_emit_mov_reg(ptr %jb, i32 19, i32 0)       ; x19 = proc
  call void @arm64_emit_ldr(ptr %jb, i32 20, i32 19, i32 40)  ; x20 = htop
  call void @arm64_emit_ldr(ptr %jb, i32 21, i32 19, i32 48)  ; x21 = stop
  call void @arm64_emit_ldr(ptr %jb, i32 22, i32 19, i32 16)  ; x22 = fcalls
  call void @arm64_emit_add_imm(ptr %jb, i32 23, i32 19, i32 240) ; x23 = &xregs[0]
  call void @arm64_emit_br(ptr %jb, i32 1)                    ; br x1

  ; Offset 40: epilogue_yield (returns 0)
  call void @arm64_emit_movz(ptr %jb, i32 0, i32 0, i32 0)
  call void @arm64_emit_b(ptr %jb, i32 24)                    ; -> 68

  ; Offset 48: epilogue_wait (returns 1)
  call void @arm64_emit_movz(ptr %jb, i32 0, i32 1, i32 0)
  call void @arm64_emit_b(ptr %jb, i32 16)                    ; -> 68

  ; Offset 56: epilogue_exit (returns 2)
  call void @arm64_emit_movz(ptr %jb, i32 0, i32 2, i32 0)
  call void @arm64_emit_b(ptr %jb, i32 8)                     ; -> 68

  ; Offset 64: epilogue_ret_interp (returns 3)
  call void @arm64_emit_movz(ptr %jb, i32 0, i32 3, i32 0)

  ; Offset 68: epilogue_common
  call void @arm64_emit_str(ptr %jb, i32 20, i32 19, i32 40)
  call void @arm64_emit_str(ptr %jb, i32 21, i32 19, i32 48)
  call void @arm64_emit_str(ptr %jb, i32 22, i32 19, i32 16)
  call void @arm64_emit_ldp_off(ptr %jb, i32 23, i32 24, i32 31, i32 48)
  call void @arm64_emit_ldp_off(ptr %jb, i32 21, i32 22, i32 31, i32 32)
  call void @arm64_emit_ldp_off(ptr %jb, i32 19, i32 20, i32 31, i32 16)
  call void @arm64_emit_ldp_post(ptr %jb, i32 29, i32 30, i32 31, i32 64)
  call void @arm64_emit_ret(ptr %jb)
  ret void
}

; Branch to fixed offset inside JitBuffer (0=trampoline, 40=yield, 48=wait, 56=exit, 60=common)
define internal void @arm64_emit_b_fixed(ptr %jb, i64 %target_off) {
entry:
  %cur = call i64 @jit_buf_cursor(ptr %jb)
  %delta64 = sub i64 %target_off, %cur
  %delta = trunc i64 %delta64 to i32
  call void @arm64_emit_b(ptr %jb, i32 %delta)
  ret void
}

; Sync pinned registers to %struct.Process before runtime helper call
define internal void @arm64_emit_sync_out(ptr %jb) {
entry:
  call void @arm64_emit_str(ptr %jb, i32 20, i32 19, i32 40)
  call void @arm64_emit_str(ptr %jb, i32 21, i32 19, i32 48)
  call void @arm64_emit_str(ptr %jb, i32 22, i32 19, i32 16)
  ret void
}

; Reload pinned registers from %struct.Process after runtime helper call
define internal void @arm64_emit_sync_in(ptr %jb) {
entry:
  call void @arm64_emit_ldr(ptr %jb, i32 20, i32 19, i32 40)
  call void @arm64_emit_ldr(ptr %jb, i32 21, i32 19, i32 48)
  call void @arm64_emit_ldr(ptr %jb, i32 22, i32 19, i32 16)
  ret void
}

; Emit reduction decrement & inline yield-resume stub (2 insns hot path!)
define internal void @arm64_emit_red_check(ptr %jb) {
entry:
  ; subs x22, x22, #1
  call void @arm64_emit_subs_imm(ptr %jb, i32 22, i32 22, i32 1)
  ; b.gt +24 (skips 5 insns = 20 bytes -> lands at .no_yield at +24 from b.gt)
  call void @arm64_emit_b_cond(ptr %jb, i32 12, i32 24)
  ; Slow path: adr x0, +12 (.resume_stub)
  call void @arm64_emit_adr(ptr %jb, i32 0, i32 12)
  ; str x0, [x19, #104] (proc->ip = .resume_stub)
  call void @arm64_emit_str(ptr %jb, i32 0, i32 19, i32 104)
  ; b epilogue_yield (offset 40)
  call void @arm64_emit_b_fixed(ptr %jb, i64 40)
  ; .resume_stub (valid i64(ptr) entry point!):
  ; adr x1, +8 (.no_yield)
  call void @arm64_emit_adr(ptr %jb, i32 1, i32 8)
  ; b trampoline (offset 0)
  call void @arm64_emit_b_fixed(ptr %jb, i64 0)
  ; .no_yield:
  ret void
}

; Load a decoded BEAM operand into ARM64 register %rd
define internal void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op, i32 %rd) {
entry:
  %t_ptr = getelementptr %struct.BeamOp, ptr %op, i64 0, i32 0
  %v_ptr = getelementptr %struct.BeamOp, ptr %op, i64 0, i32 1
  %tag = load i64, ptr %t_ptr, align 8
  %val = load i64, ptr %v_ptr, align 8
  switch i64 %tag, label %bad_op [
    i64 1, label %load_int
    i64 2, label %load_atom
    i64 3, label %load_x
    i64 4, label %load_y
    i64 8, label %load_lit
  ]

bad_op:
  call void @jit_buf_mark_overflow(ptr %jb)
  ret void

load_int:
  ; Small int: (val << 4) | 0xF
  %sh = shl i64 %val, 4
  %tagged_i = or i64 %sh, 15
  call void @arm64_emit_mov_imm64(ptr %jb, i32 %rd, i64 %tagged_i)
  ret void

load_atom:
  %is_nil = icmp eq i64 %val, 0
  br i1 %is_nil, label %load_nil, label %load_atom_idx

load_atom_idx:
  %atoms_ptr = getelementptr %struct.Module, ptr %mod, i64 0, i32 2
  %atoms = load ptr, ptr %atoms_ptr, align 8
  %ap = getelementptr i64, ptr %atoms, i64 %val
  %atom_eterm = load i64, ptr %ap, align 8
  call void @arm64_emit_mov_imm64(ptr %jb, i32 %rd, i64 %atom_eterm)
  ret void

load_nil:
  call void @arm64_emit_mov_imm64(ptr %jb, i32 %rd, i64 59)
  ret void

load_x:
  %xoff64 = mul i64 %val, 8
  %xoff = trunc i64 %xoff64 to i32
  call void @arm64_emit_ldr(ptr %jb, i32 %rd, i32 23, i32 %xoff)
  ret void

load_y:
  ; Y[k] is at [stop + (k+1)*8] because [stop + 0] holds CP
  %yidx = add i64 %val, 1
  %yoff64 = mul i64 %yidx, 8
  %yoff = trunc i64 %yoff64 to i32
  call void @arm64_emit_ldr(ptr %jb, i32 %rd, i32 21, i32 %yoff)
  ret void

load_lit:
  %lits_ptr = getelementptr %struct.Module, ptr %mod, i64 0, i32 8
  %lits = load ptr, ptr %lits_ptr, align 8
  %lp = getelementptr i64, ptr %lits, i64 %val
  %lit_eterm = load i64, ptr %lp, align 8
  call void @arm64_emit_mov_imm64(ptr %jb, i32 %rd, i64 %lit_eterm)
  ret void
}

; Store ARM64 register %rs into a decoded BEAM destination operand (X or Y)
define internal void @arm64_emit_store_op(ptr %jb, ptr %op, i32 %rs) {
entry:
  %t_ptr = getelementptr %struct.BeamOp, ptr %op, i64 0, i32 0
  %v_ptr = getelementptr %struct.BeamOp, ptr %op, i64 0, i32 1
  %tag = load i64, ptr %t_ptr, align 8
  %val = load i64, ptr %v_ptr, align 8
  %is_x = icmp eq i64 %tag, 3
  br i1 %is_x, label %store_x, label %check_y

store_x:
  %xoff64 = mul i64 %val, 8
  %xoff = trunc i64 %xoff64 to i32
  call void @arm64_emit_str(ptr %jb, i32 %rs, i32 23, i32 %xoff)
  ret void

check_y:
  %is_y = icmp eq i64 %tag, 4
  br i1 %is_y, label %store_y, label %done

store_y:
  %yidx = add i64 %val, 1
  %yoff64 = mul i64 %yidx, 8
  %yoff = trunc i64 %yoff64 to i32
  call void @arm64_emit_str(ptr %jb, i32 %rs, i32 21, i32 %yoff)
  ret void

done:
  ret void
}

; Emit deallocate N: CP = [stop+0], stop += (N+1)*8
define internal void @arm64_emit_deallocate(ptr %jb, i64 %n) {
entry:
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 21, i32 0)
  call void @arm64_emit_str(ptr %jb, i32 9, i32 19, i32 96)
  %n1 = add i64 %n, 1
  %bytes64 = mul i64 %n1, 8
  %bytes = trunc i64 %bytes64 to i32
  call void @arm64_emit_add_imm(ptr %jb, i32 21, i32 21, i32 %bytes)
  ret void
}

; Emit native return:
;   cp = proc->cp
;   if cp == 0 -> epilogue_exit (2)
;   if (cp - jb->base) >= jb->capacity (unsigned) -> epilogue_ret_interp (3, leaves bytecode CP in proc->cp)
;   else -> proc->cp = 0; br cp
define internal void @arm64_emit_beam_return(ptr %jb) {
entry:
  %base_f = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %base = load ptr, ptr %base_f, align 8
  %base_i = ptrtoint ptr %base to i64
  %cap_f = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 1
  %cap = load i64, ptr %cap_f, align 8

  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 19, i32 96)
  ; cbz x9, .is_zero
  call void @arm64_emit_cbnz(ptr %jb, i32 9, i32 8)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56) ; epilogue_exit (2)
  ; Check if x9 is inside [jb->base, jb->base + jb->capacity)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 10, i64 %base_i)
  call void @arm64_emit_sub_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 10, i64 %cap)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  ; b.lo +8 (cond 3 = unsigned < -> native JIT return!)
  call void @arm64_emit_b_cond(ptr %jb, i32 3, i32 8)
  call void @arm64_emit_b_fixed(ptr %jb, i64 64) ; epilogue_ret_interp (3)
  ; Native JIT return: clear proc->cp and br x9
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 0, i32 0)
  call void @arm64_emit_str(ptr %jb, i32 10, i32 19, i32 96)
  call void @arm64_emit_br(ptr %jb, i32 9)
  ret void
}

; Emit call to @jit_helper_interp_fallback(proc, mod, bytecode_ip) and return from JIT
define internal void @arm64_emit_interp_fallback(ptr %jb, ptr %mod, ptr %bc_ip) {
entry:
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %mod_i)
  %ip_i = ptrtoint ptr %bc_ip to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %ip_i)
  %fn_i = ptrtoint ptr @jit_helper_interp_fallback to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  ; beam_interp_fallback already updated proc->htop/stop/fcalls; reload then exit via common
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_b_fixed(ptr %jb, i64 68)
  ret void
}

; Emit fail branch: if fail_label != 0 -> clear proc->exc_class/reason and b fail_label; else exit
define internal void @arm64_emit_fail_branch(ptr %jb, i64 %fail_label) {
entry:
  %has_lbl = icmp ne i64 %fail_label, 0
  br i1 %has_lbl, label %to_lbl, label %to_exit

to_lbl:
  call void @arm64_emit_movz(ptr %jb, i32 9, i32 0, i32 0)
  call void @arm64_emit_str(ptr %jb, i32 9, i32 19, i32 128)
  call void @arm64_emit_str(ptr %jb, i32 9, i32 19, i32 136)
  call void @arm64_emit_b_label(ptr %jb, i64 %fail_label)
  ret void

to_exit:
  call void @arm64_emit_b_fixed(ptr %jb, i64 56)
  ret void
}

; Emit check after BIF returning result in x0 (0 = error/guard-fail):
; If x0 != 0 skip fail branch; else execute fail branch (clearing exc_class if fail_label != 0).
define internal void @arm64_emit_bif_fail_check(ptr %jb, i64 %fail_label) {
entry:
  %has_lbl = icmp ne i64 %fail_label, 0
  %skip_bytes = select i1 %has_lbl, i32 20, i32 8
  call void @arm64_emit_cbnz(ptr %jb, i32 0, i32 %skip_bytes)
  call void @arm64_emit_fail_branch(ptr %jb, i64 %fail_label)
  ret void
}

; =============================================================================
; Part 3: ARM64 Module Compiler Driver
; =============================================================================
; Compiles all supported BEAM opcodes in %mod into %struct.JitBuffer, patches
; all label relocations, and populates %struct.Export.jit_ptr for every
; compiled function!
; Returns 0 on success, non-zero if module could not be JIT-compiled.

define i64 @jit_arm64_compile_module(ptr %mod) {
entry:
  %code_ptr_f = getelementptr %struct.Module, ptr %mod, i64 0, i32 11
  %code = load ptr, ptr %code_ptr_f, align 8
  %clen_ptr_f = getelementptr %struct.Module, ptr %mod, i64 0, i32 12
  %code_len = load i64, ptr %clen_ptr_f, align 8
  %nlbl_ptr_f = getelementptr %struct.Module, ptr %mod, i64 0, i32 9
  %num_labels = load i64, ptr %nlbl_ptr_f, align 8

  %bad_code = icmp eq ptr %code, null
  %zero_len = icmp eq i64 %code_len, 0
  %invalid = or i1 %bad_code, %zero_len
  br i1 %invalid, label %fail_early, label %create_buf

fail_early:
  ret i64 1

create_buf:
  ; Allocate 32 pages (128 KB) for native ARM64 machine code
  %jb = call ptr @jit_buf_create(i64 32, i64 %num_labels, i64 1)
  %jb_null = icmp eq ptr %jb, null
  br i1 %jb_null, label %fail_early, label %start_emit

start_emit:
  call void @jit_buf_begin_write(ptr %jb)
  call void @arm64_emit_trampoline_and_epilogues(ptr %jb)

  %pos = alloca i64, align 8
  store i64 0, ptr %pos, align 8
  %op0 = alloca %struct.BeamOp, align 8
  %op1 = alloca %struct.BeamOp, align 8
  %op2 = alloca %struct.BeamOp, align 8
  %op3 = alloca %struct.BeamOp, align 8
  %op4 = alloca %struct.BeamOp, align 8
  %op5 = alloca %struct.BeamOp, align 8
  %op_tmp = alloca %struct.BeamOp, align 8
  %has_unsupported = alloca i64, align 8
  store i64 0, ptr %has_unsupported, align 8
  %has_try_op = alloca i64, align 8
  store i64 0, ptr %has_try_op, align 8
  br label %decode_loop

decode_loop:
  %cur_pos = load i64, ptr %pos, align 8
  %at_end = icmp uge i64 %cur_pos, %code_len
  br i1 %at_end, label %finish_compile, label %read_opcode

read_opcode:
  %opc_ptr = getelementptr i8, ptr %code, i64 %cur_pos
  %opc8 = load i8, ptr %opc_ptr, align 1
  %opc = zext i8 %opc8 to i64
  %pos_after_opc = add i64 %cur_pos, 1
  store i64 %pos_after_opc, ptr %pos, align 8

  switch i64 %opc, label %unsupported_op [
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
    i64 14,  label %op_allocate
    i64 15,  label %op_allocate_heap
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
    i64 119, label %op_bc_fail_6
    i64 120, label %op_bc_fail_4
    i64 121, label %op_bc_fail_2
    i64 124, label %op_gc_bif1
    i64 125, label %op_gc_bif2
    i64 129, label %op_is_bitstr
    i64 131, label %op_bc_fail_2
    i64 132, label %op_bc_fail_3
    i64 133, label %op_bc_nofail_0
    i64 136, label %op_trim
    i64 149, label %decode_loop
    i64 150, label %op_skip1
    i64 151, label %op_skip1
    i64 152, label %op_bc_fail_6
    i64 153, label %op_line
    i64 154, label %op_put_map_assoc
    i64 155, label %op_put_map_exact
    i64 156, label %op_is_map
    i64 157, label %op_has_map_fields
    i64 158, label %op_get_map_elements
    i64 159, label %op_is_tagged_tuple
    i64 160, label %op_bc_nofail_0
    i64 161, label %op_bc_nofail_0
    i64 162, label %op_get_hd
    i64 163, label %op_get_tl
    i64 164, label %op_put_tuple2
    i64 165, label %op_bc_nofail_3
    i64 166, label %op_bc_fail_3
    i64 167, label %op_bc_nofail_3
    i64 168, label %op_bc_nofail_2
    i64 169, label %op_swap
    i64 170, label %op_bc_start_match4
    i64 171, label %op_make_fun3
    i64 172, label %op_init_yregs
    i64 173, label %op_recv_marker_bind
    i64 174, label %op_recv_marker_clear
    i64 175, label %op_recv_marker_reserve
    i64 176, label %op_recv_marker_use
    i64 177, label %op_bc_fail_5
    i64 178, label %op_call_fun2
    i64 179, label %decode_loop
    i64 180, label %op_bc_nofail_1
    i64 181, label %op_bc_nofail_5
    i64 182, label %op_bc_fail_2
    i64 183, label %op_exec_line
    i64 184, label %op_debug_line
  ]

; --- 1: label L ---
op_label:
  %r_l = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %l_val_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %l_val = load i64, ptr %l_val_p, align 8
  call void @jit_buf_set_label(ptr %jb, i64 %l_val)
  br label %decode_loop

; --- 2: func_info M F A ---
op_func_info:
  %r_fi0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_fi1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_fi2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %fi_ip = getelementptr i8, ptr %code, i64 %cur_pos
  call void @arm64_emit_interp_fallback(ptr %jb, ptr %mod, ptr %fi_ip)
  br label %decode_loop

; --- 3: int_code_end ---
op_int_code_end:
  br label %finish_compile

; --- 4: call Arity Label ---
op_call:
  %r_c0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_c1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %c_lbl_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %c_lbl = load i64, ptr %c_lbl_p, align 8
  call void @arm64_emit_red_check(ptr %jb)
  ; adr x9, +12 (address immediately after b c_lbl)
  call void @arm64_emit_adr(ptr %jb, i32 9, i32 12)
  ; str x9, [x19, #96] (proc->cp)
  call void @arm64_emit_str(ptr %jb, i32 9, i32 19, i32 96)
  call void @arm64_emit_b_label(ptr %jb, i64 %c_lbl)
  ; Record (jit_ret_addr -> bc_ret_ip) for OSR stack deoptimization on nested WAIT
  %c_ret_off = call i64 @jit_buf_cursor(ptr %jb)
  %c_bf = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %c_base = load ptr, ptr %c_bf, align 8
  %c_jit_ret = getelementptr i8, ptr %c_base, i64 %c_ret_off
  %c_bc_pos = load i64, ptr %pos, align 8
  %c_bc_ret = getelementptr i8, ptr %code, i64 %c_bc_pos
  call void @jit_register_cp_map(ptr %c_jit_ret, ptr %c_bc_ret)
  br label %decode_loop

; --- 5: call_last Arity Label Deallocate ---
op_call_last:
  %r_cl0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_cl1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_cl2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %cl_lbl_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %cl_lbl = load i64, ptr %cl_lbl_p, align 8
  %cl_d_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %cl_d = load i64, ptr %cl_d_p, align 8
  call void @arm64_emit_red_check(ptr %jb)
  call void @arm64_emit_deallocate(ptr %jb, i64 %cl_d)
  call void @arm64_emit_b_label(ptr %jb, i64 %cl_lbl)
  br label %decode_loop

; --- 6: call_only Arity Label ---
op_call_only:
  %r_co0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_co1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %co_lbl_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %co_lbl = load i64, ptr %co_lbl_p, align 8
  call void @arm64_emit_red_check(ptr %jb)
  call void @arm64_emit_b_label(ptr %jb, i64 %co_lbl)
  br label %decode_loop

; --- 7: call_ext Arity Import ---
op_call_ext:
  %r_ce0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ce1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %ce_after_pos = load i64, ptr %pos, align 8
  %ce_ret_bc = getelementptr i8, ptr %code, i64 %ce_after_pos
  %ce_ret_bc_i = ptrtoint ptr %ce_ret_bc to i64
  %ce_ar_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ce_arity = load i64, ptr %ce_ar_p, align 8
  %ce_imp_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %ce_imp = load i64, ptr %ce_imp_p, align 8
  call void @arm64_emit_red_check(ptr %jb)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %ce_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %ce_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %ce_imp)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 3, i64 %ce_arity)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 4, i64 %ce_ret_bc_i)
  %ce_fn_i = ptrtoint ptr @jit_helper_call_ext to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %ce_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  ; If rc == 0 -> continue; else return (rc-1) via epilogue_common
  call void @arm64_emit_cbz(ptr %jb, i32 0, i32 12)
  call void @arm64_emit_sub_imm(ptr %jb, i32 0, i32 0, i32 1)
  call void @arm64_emit_b_fixed(ptr %jb, i64 68)
  br label %decode_loop

; --- 8: call_ext_last Arity Import Deallocate ---
op_call_ext_last:
  %r_cel0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_cel1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_cel2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %cel_ar_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %cel_arity = load i64, ptr %cel_ar_p, align 8
  %cel_imp_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %cel_imp = load i64, ptr %cel_imp_p, align 8
  %cel_d_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %cel_d = load i64, ptr %cel_d_p, align 8
  call void @arm64_emit_red_check(ptr %jb)
  call void @arm64_emit_deallocate(ptr %jb, i64 %cel_d)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %cel_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %cel_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %cel_imp)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 3, i64 %cel_arity)
  call void @arm64_emit_movz(ptr %jb, i32 4, i32 0, i32 0)
  %cel_fn_i = ptrtoint ptr @jit_helper_call_ext to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %cel_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_cbz(ptr %jb, i32 0, i32 12)
  call void @arm64_emit_sub_imm(ptr %jb, i32 0, i32 0, i32 1)
  call void @arm64_emit_b_fixed(ptr %jb, i64 68)
  call void @arm64_emit_beam_return(ptr %jb)
  br label %decode_loop

; --- 78: call_ext_only Arity Import ---
op_call_ext_only:
  %r_ceo0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ceo1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %ceo_ar_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ceo_arity = load i64, ptr %ceo_ar_p, align 8
  %ceo_imp_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %ceo_imp = load i64, ptr %ceo_imp_p, align 8
  call void @arm64_emit_red_check(ptr %jb)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %ceo_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %ceo_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %ceo_imp)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 3, i64 %ceo_arity)
  call void @arm64_emit_movz(ptr %jb, i32 4, i32 0, i32 0)
  %ceo_fn_i = ptrtoint ptr @jit_helper_call_ext to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %ceo_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_cbz(ptr %jb, i32 0, i32 12)
  call void @arm64_emit_sub_imm(ptr %jb, i32 0, i32 0, i32 1)
  call void @arm64_emit_b_fixed(ptr %jb, i64 68)
  call void @arm64_emit_beam_return(ptr %jb)
  br label %decode_loop

; --- 9: bif0 Import Dst ---
op_bif0:
  %r_b00 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_b01 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %b0_imp_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %b0_imp = load i64, ptr %b0_imp_p, align 8
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %b0_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %b0_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %b0_imp)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 3, i64 0)
  %b0_fn_i = ptrtoint ptr @jit_helper_call_bif to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %b0_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_store_op(ptr %jb, ptr %op1, i32 0)
  br label %decode_loop

; --- 10: bif1 Fail Import Arg1 Dst ---
op_bif1:
  %r_b10 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_b11 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_b12 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %r_b13 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %b1_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %b1_fail = load i64, ptr %b1_fail_p, align 8
  %b1_imp_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %b1_imp = load i64, ptr %b1_imp_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op2, i32 3)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %b1_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %b1_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %b1_imp)
  %b1_fn_i = ptrtoint ptr @jit_helper_bif1_args to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %b1_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_bif_fail_check(ptr %jb, i64 %b1_fail)
  call void @arm64_emit_store_op(ptr %jb, ptr %op3, i32 0)
  br label %decode_loop

; --- 11: bif2 Fail Import Arg1 Arg2 Dst ---
op_bif2:
  %r_b20 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_b21 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_b22 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %r_b23 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %r_b24 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op4)
  %b2_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %b2_fail = load i64, ptr %b2_fail_p, align 8
  %b2_imp_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %b2_imp = load i64, ptr %b2_imp_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op2, i32 3)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op3, i32 4)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %b2_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %b2_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %b2_imp)
  %b2_fn_i = ptrtoint ptr @jit_helper_bif2_args to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %b2_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_bif_fail_check(ptr %jb, i64 %b2_fail)
  call void @arm64_emit_store_op(ptr %jb, ptr %op4, i32 0)
  br label %decode_loop

; --- 12: allocate StackNeed Live ---
op_allocate:
  %r_al0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_al1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %al_n_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %al_n = load i64, ptr %al_n_p, align 8
  %al_live_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %al_live = load i64, ptr %al_live_p, align 8
  br label %do_allocate_common

; --- 13: allocate_heap StackNeed HeapNeed Live ---
op_allocate_heap:
  %r_ah0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ah1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_ah2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %ah_n_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ah_n = load i64, ptr %ah_n_p, align 8
  %ah_h_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %ah_h = load i64, ptr %ah_h_p, align 8
  %ah_live_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %ah_live = load i64, ptr %ah_live_p, align 8
  br label %do_allocate_common

do_allocate_common:
  %alc_n = phi i64 [ %al_n, %op_allocate ], [ %ah_n, %op_allocate_heap ]
  %alc_h = phi i64 [ 0, %op_allocate ], [ %ah_h, %op_allocate_heap ]
  %alc_live = phi i64 [ %al_live, %op_allocate ], [ %ah_live, %op_allocate_heap ]
  %alc_need = add i64 %alc_n, %alc_h
  %alc_need1 = add i64 %alc_need, 1
  ; Quick inline heap-space check: if (stop - htop) < need*8 -> call gc_check
  call void @arm64_emit_sub_reg(ptr %jb, i32 9, i32 21, i32 20)
  %need_bytes = mul i64 %alc_need1, 8
  call void @arm64_emit_mov_imm64(ptr %jb, i32 10, i64 %need_bytes)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %gc_skip_off = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 10, i32 0) ; b.ge .no_gc
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %alc_need1)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %alc_live)
  %gc_fn_i = ptrtoint ptr @jit_helper_gc_check to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %gc_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %gc_skip_off)

  ; Decrement stop by (N + 1) * 8 and save CP at [stop + 0]
  %stk_words = add i64 %alc_n, 1
  %stk_bytes64 = mul i64 %stk_words, 8
  %stk_bytes = trunc i64 %stk_bytes64 to i32
  call void @arm64_emit_sub_imm(ptr %jb, i32 21, i32 21, i32 %stk_bytes)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 19, i32 96)
  call void @arm64_emit_str(ptr %jb, i32 9, i32 21, i32 0)
  ; Initialize Y[0..N-1] to NIL (59)
  %has_y = icmp sgt i64 %alc_n, 0
  br i1 %has_y, label %init_y_start, label %decode_loop

init_y_start:
  call void @arm64_emit_movz(ptr %jb, i32 9, i32 59, i32 0)
  br label %init_y_loop

init_y_loop:
  %yi = phi i64 [ 0, %init_y_start ], [ %yi_next, %init_y_body ]
  %ycond = icmp slt i64 %yi, %alc_n
  br i1 %ycond, label %init_y_body, label %decode_loop

init_y_body:
  %yoff_i = add i64 %yi, 1
  %yoff_b = mul i64 %yoff_i, 8
  %yoff_32 = trunc i64 %yoff_b to i32
  call void @arm64_emit_str(ptr %jb, i32 9, i32 21, i32 %yoff_32)
  %yi_next = add i64 %yi, 1
  br label %init_y_loop

; --- 16: test_heap HeapNeed Live ---
op_test_heap:
  %r_th0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_th1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %th_h_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %th_h = load i64, ptr %th_h_p, align 8
  %th_l_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %th_l = load i64, ptr %th_l_p, align 8
  call void @arm64_emit_sub_reg(ptr %jb, i32 9, i32 21, i32 20)
  %th_bytes = mul i64 %th_h, 8
  call void @arm64_emit_mov_imm64(ptr %jb, i32 10, i64 %th_bytes)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %th_skip = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 10, i32 0)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %th_h)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %th_l)
  %th_fn_i = ptrtoint ptr @jit_helper_gc_check to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %th_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %th_skip)
  br label %decode_loop

; --- 18: deallocate N ---
op_deallocate:
  %r_da0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %da_n_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %da_n = load i64, ptr %da_n_p, align 8
  call void @arm64_emit_deallocate(ptr %jb, i64 %da_n)
  br label %decode_loop

; --- 136: trim N Remaining ---
op_trim:
  %r_tr0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_tr1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %tr_n_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %tr_n = load i64, ptr %tr_n_p, align 8
  %tr_bytes64 = mul i64 %tr_n, 8
  %tr_bytes = trunc i64 %tr_bytes64 to i32
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 21, i32 0)
  call void @arm64_emit_add_imm(ptr %jb, i32 21, i32 21, i32 %tr_bytes)
  call void @arm64_emit_str(ptr %jb, i32 9, i32 21, i32 0)
  br label %decode_loop

; --- 172: init_yregs List ---
op_init_yregs:
  %r_iy0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %iy_cnt_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %iy_cnt = load i64, ptr %iy_cnt_p, align 8
  call void @arm64_emit_movz(ptr %jb, i32 9, i32 59, i32 0)
  br label %iy_loop

iy_loop:
  %iyi = phi i64 [ 0, %op_init_yregs ], [ %iyi_next, %iy_body ]
  %iy_cond = icmp slt i64 %iyi, %iy_cnt
  br i1 %iy_cond, label %iy_body, label %decode_loop

iy_body:
  %r_iy_e = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op_tmp)
  call void @arm64_emit_store_op(ptr %jb, ptr %op_tmp, i32 9)
  %iyi_next = add i64 %iyi, 1
  br label %iy_loop

; --- 19: return ---
op_return:
  call void @arm64_emit_beam_return(ptr %jb)
  br label %decode_loop

; --- 20: send ---
op_send:
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %snd_fn_i = ptrtoint ptr @jit_helper_send to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %snd_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  br label %decode_loop

; --- 39: is_lt Fail A B ---
op_is_lt:
  %r_lt0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_lt1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_lt2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %lt_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %lt_fail = load i64, ptr %lt_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 0)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op2, i32 1)
  ; Fast path: both small ints ((x0 & x1 & 0xF) == 0xF)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 0, i32 1)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 15, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %lt_slow_br = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 1, i32 0) ; b.ne .slow
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 1)
  call void @arm64_emit_bcond_label(ptr %jb, i32 10, i64 %lt_fail) ; b.ge fail
  %lt_done_br = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b(ptr %jb, i32 0)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %lt_slow_br)
  ; Slow path: term_compare(x0, x1) < 0
  call void @arm64_emit_sync_out(ptr %jb)
  %lt_cmp_i = ptrtoint ptr @jit_helper_term_cmp to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %lt_cmp_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 0, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 10, i64 %lt_fail) ; b.ge fail
  call void @arm64_patch_b_here(ptr %jb, i64 %lt_done_br)
  br label %decode_loop

; --- 40: is_ge Fail A B ---
op_is_ge:
  %r_ge0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ge1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_ge2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %ge_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ge_fail = load i64, ptr %ge_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 0)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op2, i32 1)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 0, i32 1)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 15, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %ge_slow_br = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 1, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 1)
  call void @arm64_emit_bcond_label(ptr %jb, i32 11, i64 %ge_fail) ; b.lt fail
  %ge_done_br = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b(ptr %jb, i32 0)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %ge_slow_br)
  call void @arm64_emit_sync_out(ptr %jb)
  %ge_cmp_i = ptrtoint ptr @jit_helper_term_cmp to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %ge_cmp_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 0, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 11, i64 %ge_fail) ; b.lt fail
  call void @arm64_patch_b_here(ptr %jb, i64 %ge_done_br)
  br label %decode_loop

; --- 41: is_eq Fail A B ---
op_is_eq:
  %r_eq0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_eq1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_eq2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %eq_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %eq_fail = load i64, ptr %eq_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 0)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op2, i32 1)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 1)
  %eq_ok_br = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 0, i32 0) ; b.eq .done
  call void @arm64_emit_sync_out(ptr %jb)
  %eq_cmp_i = ptrtoint ptr @jit_helper_term_cmp to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %eq_cmp_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 0, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %eq_fail) ; b.ne fail
  call void @arm64_patch_bcond_here(ptr %jb, i64 %eq_ok_br)
  br label %decode_loop

; --- 42: is_ne Fail A B ---
op_is_ne:
  %r_ne0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ne1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_ne2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %ne_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ne_fail = load i64, ptr %ne_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 0)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op2, i32 1)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 1)
  call void @arm64_emit_bcond_label(ptr %jb, i32 0, i64 %ne_fail) ; b.eq fail
  call void @arm64_emit_sync_out(ptr %jb)
  %ne_cmp_i = ptrtoint ptr @jit_helper_term_cmp to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %ne_cmp_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 0, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 0, i64 %ne_fail) ; b.eq fail
  br label %decode_loop

; --- 43: is_eq_exact Fail A B ---
op_is_eq_exact:
  %r_ee0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ee1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_ee2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %ee_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ee_fail = load i64, ptr %ee_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 0)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op2, i32 1)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 1)
  %ee_ok = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 0, i32 0) ; b.eq .done
  ; If either is immediate (tag == 3), they cannot be equal -> fail immediately!
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 0, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 0, i64 %ee_fail)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 1, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 0, i64 %ee_fail)
  ; Both non-immediate (list/boxed): exact structural equality (=:=)
  call void @arm64_emit_sync_out(ptr %jb)
  %ee_eq_i = ptrtoint ptr @jit_helper_term_eq_exact to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %ee_eq_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 0, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 0, i64 %ee_fail) ; b.eq 0 -> fail
  call void @arm64_patch_bcond_here(ptr %jb, i64 %ee_ok)
  br label %decode_loop

; --- 44: is_ne_exact Fail A B ---
op_is_ne_exact:
  %r_nee0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_nee1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_nee2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %nee_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %nee_fail = load i64, ptr %nee_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 0)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op2, i32 1)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 1)
  call void @arm64_emit_bcond_label(ptr %jb, i32 0, i64 %nee_fail) ; same word -> fail
  ; If either is immediate (tag == 3) and words differ -> definitely not equal -> done!
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 0, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %nee_ok1 = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 0, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 1, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %nee_ok2 = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 0, i32 0)
  ; Both non-immediate: structural exact equality check
  call void @arm64_emit_sync_out(ptr %jb)
  %nee_eq_i = ptrtoint ptr @jit_helper_term_eq_exact to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %nee_eq_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 0, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %nee_fail) ; b.ne 0 (equal) -> fail
  call void @arm64_patch_bcond_here(ptr %jb, i64 %nee_ok1)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %nee_ok2)
  br label %decode_loop

; --- 45: is_integer Fail Src ---
op_is_integer:
  %r_ii0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ii1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %ii_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ii_fail = load i64, ptr %ii_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  ; Fast path: small int (v & 0xF) == 0xF
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 15, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  %ii_ok = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 0, i32 0) ; b.eq .done
  ; Slow path: boxed bignum (v & 3) == 2 && (header & 0x3B) == 0x08
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ii_fail)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 9, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 59, i32 0) ; 0x3B
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 8, i32 0)  ; 0x08 (POS_BIG / NEG_BIG)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ii_fail)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %ii_ok)
  br label %decode_loop

; --- 48: is_atom Fail Src ---
op_is_atom:
  %r_ia0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ia1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %ia_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ia_fail = load i64, ptr %ia_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 63, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 11, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ia_fail)
  br label %decode_loop

; --- 52: is_nil Fail Src ---
op_is_nil:
  %r_in0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_in1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %in_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %in_fail = load i64, ptr %in_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 59, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %in_fail)
  br label %decode_loop

; --- 55: is_list Fail Src ---
op_is_list:
  %r_il0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_il1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %il_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %il_fail = load i64, ptr %il_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 59, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %il_ok = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 0, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 1, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %il_fail)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %il_ok)
  br label %decode_loop

; --- 56: is_nonempty_list Fail Src ---
op_is_nonempty_list:
  %r_inl0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_inl1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %inl_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %inl_fail = load i64, ptr %inl_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 1, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %inl_fail)
  br label %decode_loop

; --- 57: is_tuple Fail Src ---
op_is_tuple:
  %r_it0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_it1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %it_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %it_fail = load i64, ptr %it_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %it_fail)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 9, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 63, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 0, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %it_fail)
  br label %decode_loop

; --- 58: test_arity Fail Src Arity ---
op_test_arity:
  %r_ta0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ta1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_ta2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %ta_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ta_fail = load i64, ptr %ta_fail_p, align 8
  %ta_ar_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %ta_ar = load i64, ptr %ta_ar_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 9, i32 0)
  %ta_hdr = shl i64 %ta_ar, 6
  call void @arm64_emit_mov_imm64(ptr %jb, i32 10, i64 %ta_hdr)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ta_fail)
  br label %decode_loop

; --- 159: is_tagged_tuple Fail Src Arity Atom ---
op_is_tagged_tuple:
  %r_itt0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_itt1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_itt2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %r_itt3 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %itt_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %itt_fail = load i64, ptr %itt_fail_p, align 8
  %itt_ar_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %itt_ar = load i64, ptr %itt_ar_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %itt_fail)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 11, i32 9, i32 0)
  %itt_hdr = shl i64 %itt_ar, 6
  call void @arm64_emit_mov_imm64(ptr %jb, i32 10, i64 %itt_hdr)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %itt_fail)
  call void @arm64_emit_ldr(ptr %jb, i32 11, i32 9, i32 8)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op3, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %itt_fail)
  br label %decode_loop

; --- 59: select_val Src Fail List(Val, Lbl, ...) ---
op_select_val:
  %r_sv0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_sv1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_sv2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %sv_fail_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %sv_fail = load i64, ptr %sv_fail_p, align 8
  %sv_cnt_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %sv_cnt = load i64, ptr %sv_cnt_p, align 8
  %sv_pairs = lshr i64 %sv_cnt, 1
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 9)
  br label %sv_loop

sv_loop:
  %svi = phi i64 [ 0, %op_select_val ], [ %svi_next, %sv_body ]
  %sv_cond = icmp ult i64 %svi, %sv_pairs
  br i1 %sv_cond, label %sv_body, label %sv_done

sv_body:
  %r_sv_v = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %r_sv_l = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op4)
  %sv_lbl_p = getelementptr %struct.BeamOp, ptr %op4, i64 0, i32 1
  %sv_lbl = load i64, ptr %sv_lbl_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op3, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 0, i64 %sv_lbl) ; b.eq target
  %svi_next = add i64 %svi, 1
  br label %sv_loop

sv_done:
  call void @arm64_emit_fail_branch(ptr %jb, i64 %sv_fail)
  br label %decode_loop

; --- 60: select_tuple_arity Src Fail List(Arity, Lbl, ...) ---
op_select_tuple_arity:
  %r_sa0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_sa1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_sa2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %sa_fail_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %sa_fail = load i64, ptr %sa_fail_p, align 8
  %sa_cnt_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %sa_cnt = load i64, ptr %sa_cnt_p, align 8
  %sa_pairs = lshr i64 %sa_cnt, 1
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 9)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 9, i32 0)
  call void @arm64_emit_lsr_imm(ptr %jb, i32 9, i32 9, i32 6)
  br label %sa_loop

sa_loop:
  %sai = phi i64 [ 0, %op_select_tuple_arity ], [ %sai_next, %sa_body ]
  %sa_cond = icmp ult i64 %sai, %sa_pairs
  br i1 %sa_cond, label %sa_body, label %sa_done

sa_body:
  %r_sa_v = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %r_sa_l = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op4)
  %sa_ar_p = getelementptr %struct.BeamOp, ptr %op3, i64 0, i32 1
  %sa_ar = load i64, ptr %sa_ar_p, align 8
  %sa_lbl_p = getelementptr %struct.BeamOp, ptr %op4, i64 0, i32 1
  %sa_lbl = load i64, ptr %sa_lbl_p, align 8
  call void @arm64_emit_mov_imm64(ptr %jb, i32 10, i64 %sa_ar)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 0, i64 %sa_lbl)
  %sai_next = add i64 %sai, 1
  br label %sa_loop

sa_done:
  call void @arm64_emit_fail_branch(ptr %jb, i64 %sa_fail)
  br label %decode_loop

; --- 61: jump Label ---
op_jump:
  %r_j0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %j_lbl_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %j_lbl = load i64, ptr %j_lbl_p, align 8
  call void @arm64_emit_b_label(ptr %jb, i64 %j_lbl)
  br label %decode_loop

; --- 64: move Src Dst ---
op_move:
  %r_m0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_m1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 9)
  call void @arm64_emit_store_op(ptr %jb, ptr %op1, i32 9)
  br label %decode_loop

; --- 169: swap R1 R2 ---
op_swap:
  %r_sw0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_sw1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 9)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 10)
  call void @arm64_emit_store_op(ptr %jb, ptr %op0, i32 10)
  call void @arm64_emit_store_op(ptr %jb, ptr %op1, i32 9)
  br label %decode_loop

; --- 65: get_list Src Hd Tl ---
op_get_list:
  %r_gl0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_gl1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_gl2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 9)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 1)
  call void @arm64_emit_ldr(ptr %jb, i32 10, i32 9, i32 0)
  call void @arm64_emit_ldr(ptr %jb, i32 11, i32 9, i32 8)
  call void @arm64_emit_store_op(ptr %jb, ptr %op1, i32 10)
  call void @arm64_emit_store_op(ptr %jb, ptr %op2, i32 11)
  br label %decode_loop

; --- 162: get_hd Src Dst ---
op_get_hd:
  %r_gh0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_gh1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 9)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 1)
  call void @arm64_emit_ldr(ptr %jb, i32 10, i32 9, i32 0)
  call void @arm64_emit_store_op(ptr %jb, ptr %op1, i32 10)
  br label %decode_loop

; --- 163: get_tl Src Dst ---
op_get_tl:
  %r_gt0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_gt1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 9)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 1)
  call void @arm64_emit_ldr(ptr %jb, i32 10, i32 9, i32 8)
  call void @arm64_emit_store_op(ptr %jb, ptr %op1, i32 10)
  br label %decode_loop

; --- 66: get_tuple_element Src Idx Dst ---
op_get_tuple_element:
  %r_gte0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_gte1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_gte2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %gte_idx_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %gte_idx = load i64, ptr %gte_idx_p, align 8
  %gte_off64 = add i64 %gte_idx, 1
  %gte_bytes64 = mul i64 %gte_off64, 8
  %gte_bytes = trunc i64 %gte_bytes64 to i32
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 9)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 10, i32 9, i32 %gte_bytes)
  call void @arm64_emit_store_op(ptr %jb, ptr %op2, i32 10)
  br label %decode_loop

; --- 69: put_list Hd Tl Dst ---
op_put_list:
  %r_pl0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_pl1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_pl2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 1)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 2)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %pl_fn_i = ptrtoint ptr @jit_helper_alloc_cons to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %pl_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_store_op(ptr %jb, ptr %op2, i32 0)
  br label %decode_loop

; --- 164: put_tuple2 Dst List(Elems...) ---
op_put_tuple2:
  %r_pt0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_pt1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %pt_ar_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %pt_ar = load i64, ptr %pt_ar_p, align 8
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %pt_ar)
  %pt_fn_i = ptrtoint ptr @jit_helper_alloc_tuple_raw to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %pt_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  ; x24 = raw tuple ptr (callee-saved, safe while loading elements)
  call void @arm64_emit_mov_reg(ptr %jb, i32 24, i32 0)
  br label %pt_loop

pt_loop:
  %pti = phi i64 [ 0, %op_put_tuple2 ], [ %pti_next, %pt_body ]
  %pt_cond = icmp ult i64 %pti, %pt_ar
  br i1 %pt_cond, label %pt_body, label %pt_done

pt_body:
  %r_pt_e = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op_tmp)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op_tmp, i32 9)
  %pt_off_i = add i64 %pti, 1
  %pt_off_b = mul i64 %pt_off_i, 8
  %pt_off_32 = trunc i64 %pt_off_b to i32
  call void @arm64_emit_str(ptr %jb, i32 9, i32 24, i32 %pt_off_32)
  %pti_next = add i64 %pti, 1
  br label %pt_loop

pt_done:
  ; Tag as BOXED (ptr | 2)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_orr_reg(ptr %jb, i32 9, i32 24, i32 10)
  call void @arm64_emit_store_op(ptr %jb, ptr %op0, i32 9)
  br label %decode_loop

; --- 94: fclearerror (no-op; NaN/Inf checked inline per FP op) ---
op_fclearerror:
  br label %decode_loop

; --- 95: fcheckerror Fail (no-op; NaN/Inf checked inline per FP op) ---
op_fcheckerror:
  %r_fce0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  br label %decode_loop

; --- 96: fmove Src Dst ---
; Case A: Dst is {fr, K} (tag 9): unbox Src (or copy from {fr, J}) into proc->fregs[K]
; Case B: Src is {fr, J} (tag 9), Dst is X/Y: box proc->fregs[J] onto heap -> Dst
op_fmove:
  %r_fm0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_fm1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %fm_st_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 0
  %fm_sv_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %fm_dt_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 0
  %fm_dv_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %fm_st = load i64, ptr %fm_st_p, align 8
  %fm_sv = load i64, ptr %fm_sv_p, align 8
  %fm_dt = load i64, ptr %fm_dt_p, align 8
  %fm_dv = load i64, ptr %fm_dv_p, align 8
  %fm_dst_is_fr = icmp eq i64 %fm_dt, 9
  br i1 %fm_dst_is_fr, label %fm_to_fr, label %fm_to_reg

fm_to_fr:
  %fm_doff64 = mul i64 %fm_dv, 8
  %fm_doff_i = add i64 %fm_doff64, 2288
  %fm_doff = trunc i64 %fm_doff_i to i32
  %fm_src_is_fr = icmp eq i64 %fm_st, 9
  br i1 %fm_src_is_fr, label %fm_fr_to_fr, label %fm_unbox_to_fr

fm_fr_to_fr:
  %fm_soff64 = mul i64 %fm_sv, 8
  %fm_soff_i = add i64 %fm_soff64, 2288
  %fm_soff = trunc i64 %fm_soff_i to i32
  call void @arm64_emit_ldr_d(ptr %jb, i32 0, i32 19, i32 %fm_soff)
  call void @arm64_emit_str_d(ptr %jb, i32 0, i32 19, i32 %fm_doff)
  br label %decode_loop

fm_unbox_to_fr:
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 9)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr_d(ptr %jb, i32 0, i32 9, i32 8)
  call void @arm64_emit_str_d(ptr %jb, i32 0, i32 19, i32 %fm_doff)
  br label %decode_loop

fm_to_reg:
  %fm_b_off64 = mul i64 %fm_sv, 8
  %fm_b_off_i = add i64 %fm_b_off64, 2288
  %fm_b_off = trunc i64 %fm_b_off_i to i32
  call void @arm64_emit_ldr(ptr %jb, i32 1, i32 19, i32 %fm_b_off)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %fm_box_fn = ptrtoint ptr @jit_helper_box_float to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %fm_box_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_store_op(ptr %jb, ptr %op1, i32 0)
  br label %decode_loop

; --- 97: fconv Src {fr, Dst} ---
; Fast path: small int -> scvtf d0, x9; boxed float -> ldr d0, [ptr+8]; slow path -> @jit_helper_fconv_slow
op_fconv:
  %r_fc0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_fc1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %fc_fr_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %fc_fr = load i64, ptr %fc_fr_p, align 8
  %fc_off64 = mul i64 %fc_fr, 8
  %fc_off_i = add i64 %fc_off64, 2288
  %fc_off = trunc i64 %fc_off_i to i32
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 1) ; x1 = term
  ; Fast path 1: small int (x1 & 0xF) == 0xF
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 15, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 1, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %fc_not_small = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 1, i32 0) ; b.ne .try_slow
  call void @arm64_emit_asr_imm(ptr %jb, i32 9, i32 1, i32 4)
  call void @arm64_emit_scvtf_dx(ptr %jb, i32 0, i32 9)
  call void @arm64_emit_str_d(ptr %jb, i32 0, i32 19, i32 %fc_off)
  %fc_done = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b(ptr %jb, i32 0)
  ; Slow path: boxed float / bignum / badarith
  call void @arm64_patch_bcond_here(ptr %jb, i64 %fc_not_small)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %fc_fr)
  %fc_slow_fn = ptrtoint ptr @jit_helper_fconv_slow to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %fc_slow_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_cbnz(ptr %jb, i32 0, i32 8)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56) ; badarith -> epilogue_exit
  call void @arm64_patch_b_here(ptr %jb, i64 %fc_done)
  br label %decode_loop

; --- 98: fadd Fail FrA FrB FrDst ---
op_fadd:
  %r_fa0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_fa1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_fa2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %r_fa3 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %fa_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %fa_a_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %fa_b_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %fa_d_p = getelementptr %struct.BeamOp, ptr %op3, i64 0, i32 1
  %fa_fail = load i64, ptr %fa_fail_p, align 8
  %fa_a = load i64, ptr %fa_a_p, align 8
  %fa_b = load i64, ptr %fa_b_p, align 8
  %fa_d = load i64, ptr %fa_d_p, align 8
  call void @arm64_emit_fp_binop(ptr %jb, i64 0, i64 %fa_a, i64 %fa_b, i64 %fa_d, i64 %fa_fail)
  br label %decode_loop

; --- 99: fsub Fail FrA FrB FrDst ---
op_fsub:
  %r_fs0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_fs1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_fs2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %r_fs3 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %fs_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %fs_a_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %fs_b_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %fs_d_p = getelementptr %struct.BeamOp, ptr %op3, i64 0, i32 1
  %fs_fail = load i64, ptr %fs_fail_p, align 8
  %fs_a = load i64, ptr %fs_a_p, align 8
  %fs_b = load i64, ptr %fs_b_p, align 8
  %fs_d = load i64, ptr %fs_d_p, align 8
  call void @arm64_emit_fp_binop(ptr %jb, i64 1, i64 %fs_a, i64 %fs_b, i64 %fs_d, i64 %fs_fail)
  br label %decode_loop

; --- 100: fmul Fail FrA FrB FrDst ---
op_fmul:
  %r_fmu0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_fmu1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_fmu2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %r_fmu3 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %fmu_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %fmu_a_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %fmu_b_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %fmu_d_p = getelementptr %struct.BeamOp, ptr %op3, i64 0, i32 1
  %fmu_fail = load i64, ptr %fmu_fail_p, align 8
  %fmu_a = load i64, ptr %fmu_a_p, align 8
  %fmu_b = load i64, ptr %fmu_b_p, align 8
  %fmu_d = load i64, ptr %fmu_d_p, align 8
  call void @arm64_emit_fp_binop(ptr %jb, i64 2, i64 %fmu_a, i64 %fmu_b, i64 %fmu_d, i64 %fmu_fail)
  br label %decode_loop

; --- 101: fdiv Fail FrA FrB FrDst ---
op_fdiv:
  %r_fdv0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_fdv1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_fdv2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %r_fdv3 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %fdv_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %fdv_a_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %fdv_b_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %fdv_d_p = getelementptr %struct.BeamOp, ptr %op3, i64 0, i32 1
  %fdv_fail = load i64, ptr %fdv_fail_p, align 8
  %fdv_a = load i64, ptr %fdv_a_p, align 8
  %fdv_b = load i64, ptr %fdv_b_p, align 8
  %fdv_d = load i64, ptr %fdv_d_p, align 8
  call void @arm64_emit_fp_binop(ptr %jb, i64 3, i64 %fdv_a, i64 %fdv_b, i64 %fdv_d, i64 %fdv_fail)
  br label %decode_loop

; --- 102: fnegate Fail FrSrc FrDst ---
op_fnegate:
  %r_fn0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_fn1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_fn2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %fn_s_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %fn_d_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %fn_s = load i64, ptr %fn_s_p, align 8
  %fn_d = load i64, ptr %fn_d_p, align 8
  %fn_soff64 = mul i64 %fn_s, 8
  %fn_soff_i = add i64 %fn_soff64, 2288
  %fn_soff = trunc i64 %fn_soff_i to i32
  %fn_doff64 = mul i64 %fn_d, 8
  %fn_doff_i = add i64 %fn_doff64, 2288
  %fn_doff = trunc i64 %fn_doff_i to i32
  call void @arm64_emit_ldr_d(ptr %jb, i32 0, i32 19, i32 %fn_soff)
  call void @arm64_emit_fneg_d(ptr %jb, i32 0, i32 0)
  call void @arm64_emit_str_d(ptr %jb, i32 0, i32 19, i32 %fn_doff)
  br label %decode_loop

; --- 124: gc_bif1 Fail Live Import Arg1 Dst ---
op_gc_bif1:
  %r_gb10 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_gb11 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_gb12 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %r_gb13 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %r_gb14 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op4)
  %gb1_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %gb1_fail = load i64, ptr %gb1_fail_p, align 8
  %gb1_imp_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %gb1_imp = load i64, ptr %gb1_imp_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op3, i32 3)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %gb1_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %gb1_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %gb1_imp)
  %gb1_fn_i = ptrtoint ptr @jit_helper_bif1_args to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %gb1_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_bif_fail_check(ptr %jb, i64 %gb1_fail)
  call void @arm64_emit_store_op(ptr %jb, ptr %op4, i32 0)
  br label %decode_loop

; --- 125: gc_bif2 Fail Live Import Arg1 Arg2 Dst ---
; Inline native fast-path for small-int '+', '-', '*' with overflow + tag check!
op_gc_bif2:
  %r_gb20 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_gb21 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_gb22 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %r_gb23 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %r_gb24 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op4)
  %r_gb25 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op5)
  %gb2_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %gb2_fail = load i64, ptr %gb2_fail_p, align 8
  %gb2_imp_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %gb2_imp = load i64, ptr %gb2_imp_p, align 8

  %bif_kind = call i64 @jit_classify_bif2(ptr %mod, i64 %gb2_imp)
  %is_fast = icmp ne i64 %bif_kind, 0
  br i1 %is_fast, label %gb2_fast, label %gb2_generic

gb2_fast:
  ; Load Arg1 -> x3, Arg2 -> x4 (ready for both fast path and slow-path helper!)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op3, i32 3)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op4, i32 4)
  ; Tag check: (x3 & x4 & 0xF) == 0xF
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 3, i32 4)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 15, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %gb2_slow1 = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 1, i32 0) ; b.ne .slow

  ; Untag: x11 = x3 >> 4, x12 = x4 >> 4
  call void @arm64_emit_asr_imm(ptr %jb, i32 11, i32 3, i32 4)
  call void @arm64_emit_asr_imm(ptr %jb, i32 12, i32 4, i32 4)

  %is_add = icmp eq i64 %bif_kind, 1
  br i1 %is_add, label %gb2_do_add, label %gb2_chk_sub

gb2_do_add:
  call void @arm64_emit_add_reg(ptr %jb, i32 11, i32 11, i32 12)
  br label %gb2_retag

gb2_chk_sub:
  %is_sub = icmp eq i64 %bif_kind, 2
  br i1 %is_sub, label %gb2_do_sub, label %gb2_do_mul

gb2_do_sub:
  call void @arm64_emit_sub_reg(ptr %jb, i32 11, i32 11, i32 12)
  br label %gb2_retag

gb2_do_mul:
  call void @arm64_emit_mul(ptr %jb, i32 13, i32 11, i32 12)
  call void @arm64_emit_smulh(ptr %jb, i32 14, i32 11, i32 12)
  call void @arm64_emit_asr_imm(ptr %jb, i32 15, i32 13, i32 63)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 14, i32 15)
  %gb2_mul_ovf = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 1, i32 0) ; b.ne .slow
  call void @arm64_emit_mov_reg(ptr %jb, i32 11, i32 13)
  br label %gb2_retag

gb2_retag:
  %mul_ovf_off = phi i64 [ -1, %gb2_do_add ], [ -1, %gb2_do_sub ], [ %gb2_mul_ovf, %gb2_do_mul ]
  ; 60-bit signed overflow check: lsl x0, x11, #4; asr x9, x0, #4; cmp x9, x11; b.ne .slow
  call void @arm64_emit_lsl_imm(ptr %jb, i32 0, i32 11, i32 4)
  call void @arm64_emit_asr_imm(ptr %jb, i32 9, i32 0, i32 4)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 11)
  %gb2_slow2 = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 1, i32 0) ; b.ne .slow
  ; Tag small int: x0 = x0 | 15
  call void @arm64_emit_orr_reg(ptr %jb, i32 0, i32 0, i32 10)
  %gb2_done_br = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b(ptr %jb, i32 0) ; b .store

  ; Slow path: patch all slow branches here
  call void @arm64_patch_bcond_here(ptr %jb, i64 %gb2_slow1)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %gb2_slow2)
  %has_mul_ovf = icmp sge i64 %mul_ovf_off, 0
  br i1 %has_mul_ovf, label %patch_mul_ovf, label %gb2_slow_call

patch_mul_ovf:
  call void @arm64_patch_bcond_here(ptr %jb, i64 %mul_ovf_off)
  br label %gb2_slow_call

gb2_slow_call:
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %gb2_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %gb2_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %gb2_imp)
  %gb2_fn_i = ptrtoint ptr @jit_helper_bif2_args to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %gb2_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_bif_fail_check(ptr %jb, i64 %gb2_fail)
  ; .store:
  call void @arm64_patch_b_here(ptr %jb, i64 %gb2_done_br)
  call void @arm64_emit_store_op(ptr %jb, ptr %op5, i32 0)
  br label %decode_loop

gb2_generic:
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op3, i32 3)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op4, i32 4)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %gb2g_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %gb2g_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %gb2_imp)
  %gb2g_fn_i = ptrtoint ptr @jit_helper_bif2_args to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %gb2g_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_bif_fail_check(ptr %jb, i64 %gb2_fail)
  call void @arm64_emit_store_op(ptr %jb, ptr %op5, i32 0)
  br label %decode_loop

; --- 72/73/74: badmatch / if_end / case_end ---
op_badmatch:
  %r_bm0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 2)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 459) ; 'badmatch'
  %bm_fn = ptrtoint ptr @jit_helper_raise_tagged to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %bm_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56)
  br label %decode_loop

op_if_end:
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 203) ; 'error'
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 651) ; 'if_clause'
  %ie_fn = ptrtoint ptr @jit_helper_raise_exc to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %ie_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56)
  br label %decode_loop

op_case_end:
  %r_cse0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 2)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 587) ; 'case_clause'
  %cse_fn = ptrtoint ptr @jit_helper_raise_tagged to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %cse_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56)
  br label %decode_loop

; --- 21: remove_message ---
op_remove_message:
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %rm_fn = ptrtoint ptr @jit_helper_remove_message to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %rm_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  br label %decode_loop

; --- 22: timeout ---
op_timeout:
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %to_fn = ptrtoint ptr @jit_helper_timeout to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %to_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  br label %decode_loop

; --- 23: loop_rec Fail Dst ---
op_loop_rec:
  %r_lr0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_lr1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %lr_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %lr_fail = load i64, ptr %lr_fail_p, align 8
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %lr_fn = ptrtoint ptr @jit_helper_loop_rec to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %lr_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_cbnz(ptr %jb, i32 0, i32 8)
  call void @arm64_emit_b_label(ptr %jb, i64 %lr_fail)
  ; Load matched msg from xregs[255] (offset 255*8 = 2040) -> Dst
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 23, i32 2040)
  call void @arm64_emit_store_op(ptr %jb, ptr %op1, i32 9)
  br label %decode_loop

; --- 24: loop_rec_end Label ---
op_loop_rec_end:
  %r_lre0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %lre_lbl_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %lre_lbl = load i64, ptr %lre_lbl_p, align 8
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %lre_fn = ptrtoint ptr @jit_helper_loop_rec_end to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %lre_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_b_label(ptr %jb, i64 %lre_lbl)
  br label %decode_loop

; --- 25: wait Label ---
op_wait:
  %r_w0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %w_lbl_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %w_lbl = load i64, ptr %w_lbl_p, align 8
  ; adr x0, +12 (.w_resume); str x0, [x19, #104]; b epilogue_wait (48)
  call void @arm64_emit_adr(ptr %jb, i32 0, i32 12)
  call void @arm64_emit_str(ptr %jb, i32 0, i32 19, i32 104)
  call void @arm64_emit_b_fixed(ptr %jb, i64 48)
  ; .w_resume (valid i64(ptr) entry point!): adr x1, <w_lbl>; b trampoline (0)
  call void @arm64_emit_adr_label(ptr %jb, i32 1, i64 %w_lbl)
  call void @arm64_emit_b_fixed(ptr %jb, i64 0)
  br label %decode_loop

; --- 26: wait_timeout Label Timeout ---
op_wait_timeout:
  %r_wt0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_wt1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %wt_lbl_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %wt_lbl = load i64, ptr %wt_lbl_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 1)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %wt_fn = ptrtoint ptr @jit_helper_wait_timeout to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %wt_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  ; If x0 == 0 -> timed out, skip 5 insns (20 bytes -> +24) to continue!
  call void @arm64_emit_cbz(ptr %jb, i32 0, i32 24)
  call void @arm64_emit_adr(ptr %jb, i32 0, i32 12)
  call void @arm64_emit_str(ptr %jb, i32 0, i32 19, i32 104)
  call void @arm64_emit_b_fixed(ptr %jb, i64 48)
  call void @arm64_emit_adr_label(ptr %jb, i32 1, i64 %wt_lbl)
  call void @arm64_emit_b_fixed(ptr %jb, i64 0)
  br label %decode_loop

; --- 173..176: recv_marker_* ---
op_recv_marker_bind:
  %r_rmb0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_rmb1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  br label %decode_loop

op_recv_marker_clear:
  %r_rmc0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  br label %decode_loop

op_recv_marker_reserve:
  %r_rmr0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @arm64_emit_movz(ptr %jb, i32 9, i32 59, i32 0)
  call void @arm64_emit_store_op(ptr %jb, ptr %op0, i32 9)
  br label %decode_loop

op_recv_marker_use:
  %r_rmu0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %rmu_fn = ptrtoint ptr @jit_helper_timeout to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %rmu_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  br label %decode_loop

; --- Extra Type Guards (46, 47, 49, 50, 51, 53, 114, 129) ---
op_is_float:
  %r_if0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_if1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %if_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %if_fail = load i64, ptr %if_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %if_fail)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 9, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 63, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 24, i32 0) ; 0x18 FLOAT
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %if_fail)
  br label %decode_loop

op_is_number:
  %r_inm0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_inm1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %inm_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %inm_fail = load i64, ptr %inm_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 15, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  %inm_ok1 = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 0, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %inm_fail)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 9, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 63, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 24, i32 0) ; FLOAT
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  %inm_ok2 = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 0, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 59, i32 0) ; POS_BIG/NEG_BIG
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 8, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %inm_fail)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %inm_ok1)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %inm_ok2)
  br label %decode_loop

op_is_pid:
  %r_ipd0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ipd1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %ipd_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ipd_fail = load i64, ptr %ipd_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 15, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0) ; TAG_IMMED1_PID = 0x3
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ipd_fail)
  br label %decode_loop

op_is_reference:
  %r_irf0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_irf1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %irf_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %irf_fail = load i64, ptr %irf_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 63, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 43, i32 0) ; TAG_IMMED2_REF = 0x2B
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %irf_fail)
  br label %decode_loop

op_is_port:
  %r_ipt0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ipt1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %ipt_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ipt_fail = load i64, ptr %ipt_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 15, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 7, i32 0) ; TAG_IMMED1_PORT = 0x7
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ipt_fail)
  br label %decode_loop

op_is_binary:
  br label %op_is_bitstr

op_is_bitstr:
  %r_ib0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ib1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %ib_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ib_fail = load i64, ptr %ib_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ib_fail)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 9, i32 0)
  ; Binary headers: 0x20 (HEAP_BITS), 0x24 (SUB_BITS), 0x28 (BIN_REF), NOT 0x2C (MAP)!
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 63, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 44, i32 0) ; reject 0x2C (MAP)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 0, i64 %ib_fail) ; b.eq fail
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 51, i32 0) ; 0x33
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 32, i32 0) ; 0x20
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ib_fail)
  br label %decode_loop

op_is_boolean:
  %r_ibl0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ibl1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %ibl_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ibl_fail = load i64, ptr %ibl_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 11, i32 0) ; 'false' = 0x0B
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  %ibl_ok = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_b_cond(ptr %jb, i32 0, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 75, i32 0) ; 'true' = 0x4B
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ibl_fail)
  call void @arm64_patch_bcond_here(ptr %jb, i64 %ibl_ok)
  br label %decode_loop

; --- 67: set_tuple_element Val Tuple Idx ---
op_set_tuple_element:
  %r_ste0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ste1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_ste2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %ste_idx_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %ste_idx = load i64, ptr %ste_idx_p, align 8
  %ste_off64 = add i64 %ste_idx, 1
  %ste_bytes64 = mul i64 %ste_off64, 8
  %ste_bytes = trunc i64 %ste_bytes64 to i32
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 10)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_str(ptr %jb, i32 10, i32 9, i32 %ste_bytes)
  br label %decode_loop

; --- Maps (154, 155, 156, 157, 158) ---
op_is_map:
  %r_im0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_im1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %im_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %im_fail = load i64, ptr %im_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %im_fail)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 9, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 63, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 44, i32 0) ; 0x2C MAP
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %im_fail)
  br label %decode_loop

op_put_map_assoc:
  br label %put_map_common
op_put_map_exact:
  br label %put_map_common

put_map_common:
  %pm_is_ex = phi i64 [ 0, %op_put_map_assoc ], [ 1, %op_put_map_exact ]
  %r_pm0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0) ; Fail
  %r_pm1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1) ; Src
  %r_pm2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2) ; Dst
  %r_pm3 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3) ; Live
  %r_pm4 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op4) ; List
  %pm_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %pm_fail = load i64, ptr %pm_fail_p, align 8
  %pm_cnt_p = getelementptr %struct.BeamOp, ptr %op4, i64 0, i32 1
  %pm_cnt = load i64, ptr %pm_cnt_p, align 8
  %pm_pairs = lshr i64 %pm_cnt, 1
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_str(ptr %jb, i32 9, i32 23, i32 2032) ; root cur map in xregs[254] for GC!
  br label %pm_loop

pm_loop:
  %pmi = phi i64 [ 0, %put_map_common ], [ %pmi_next, %pm_body ]
  %pm_cond = icmp ult i64 %pmi, %pm_pairs
  br i1 %pm_cond, label %pm_body, label %pm_done

pm_body:
  %r_pmk = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op5)
  %r_pmv = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op_tmp)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op5, i32 2)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op_tmp, i32 3)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_ldr(ptr %jb, i32 1, i32 23, i32 2032) ; reload GC-rooted cur map
  call void @arm64_emit_mov_imm64(ptr %jb, i32 4, i64 %pm_is_ex)
  %pm_fn = ptrtoint ptr @jit_helper_map_put to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %pm_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_bif_fail_check(ptr %jb, i64 %pm_fail)
  call void @arm64_emit_str(ptr %jb, i32 0, i32 23, i32 2032)
  %pmi_next = add i64 %pmi, 1
  br label %pm_loop

pm_done:
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 23, i32 2032)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 59, i32 0)
  call void @arm64_emit_str(ptr %jb, i32 10, i32 23, i32 2032) ; clear root
  call void @arm64_emit_store_op(ptr %jb, ptr %op2, i32 9)
  br label %decode_loop

op_has_map_fields:
  %r_hm0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0) ; Fail
  %r_hm1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1) ; Src
  %r_hm2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2) ; List
  %hm_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %hm_fail = load i64, ptr %hm_fail_p, align 8
  %hm_cnt_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %hm_cnt = load i64, ptr %hm_cnt_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 24)
  br label %hm_loop

hm_loop:
  %hmi = phi i64 [ 0, %op_has_map_fields ], [ %hmi_next, %hm_body ]
  %hm_cond = icmp ult i64 %hmi, %hm_cnt
  br i1 %hm_cond, label %hm_body, label %decode_loop

hm_body:
  %r_hmk = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op_tmp)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op_tmp, i32 2)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_reg(ptr %jb, i32 1, i32 24)
  %hm_fn = ptrtoint ptr @jit_helper_map_get_elem to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %hm_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_cbnz(ptr %jb, i32 0, i32 8)
  call void @arm64_emit_b_label(ptr %jb, i64 %hm_fail)
  %hmi_next = add i64 %hmi, 1
  br label %hm_loop

op_get_map_elements:
  %r_gm0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0) ; Fail
  %r_gm1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1) ; Src
  %r_gm2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2) ; List
  %gm_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %gm_fail = load i64, ptr %gm_fail_p, align 8
  %gm_cnt_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %gm_cnt = load i64, ptr %gm_cnt_p, align 8
  %gm_pairs = lshr i64 %gm_cnt, 1
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 24)
  br label %gm_loop

gm_loop:
  %gmi = phi i64 [ 0, %op_get_map_elements ], [ %gmi_next, %gm_body ]
  %gm_cond = icmp ult i64 %gmi, %gm_pairs
  br i1 %gm_cond, label %gm_body, label %decode_loop

gm_body:
  %r_gmk = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  %r_gmd = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op4)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op3, i32 2)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_reg(ptr %jb, i32 1, i32 24)
  %gm_fn = ptrtoint ptr @jit_helper_map_get_elem to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %gm_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_cbnz(ptr %jb, i32 0, i32 8)
  call void @arm64_emit_b_label(ptr %jb, i64 %gm_fail)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 23, i32 2040) ; xregs[255]
  call void @arm64_emit_store_op(ptr %jb, ptr %op4, i32 9)
  %gmi_next = add i64 %gmi, 1
  br label %gm_loop

; --- Closures (75, 77, 115, 171, 178) ---
op_is_function:
  %r_ifn0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_ifn1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %ifn_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ifn_fail = load i64, ptr %ifn_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ifn_fail)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 9, i32 9, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 63, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 9, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 20, i32 0) ; 0x14 FUN
  call void @arm64_emit_cmp_reg(ptr %jb, i32 9, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %ifn_fail)
  br label %decode_loop

op_is_function2:
  %r_if20 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_if21 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_if22 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %if2_fail_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %if2_fail = load i64, ptr %if2_fail_p, align 8
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 9)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 3, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 9, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %if2_fail)
  call void @arm64_emit_sub_imm(ptr %jb, i32 9, i32 9, i32 2)
  call void @arm64_emit_ldr(ptr %jb, i32 11, i32 9, i32 0)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 63, i32 0)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 11, i32 10)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 20, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %if2_fail)
  ; Check arity: (meta & 0xFFFFFFFF) == untagged(Arity)
  call void @arm64_emit_ldr(ptr %jb, i32 11, i32 9, i32 8)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 10, i64 4294967295)
  call void @arm64_emit_and_reg(ptr %jb, i32 11, i32 11, i32 10)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op2, i32 10)
  call void @arm64_emit_asr_imm(ptr %jb, i32 10, i32 10, i32 4)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 11, i32 10)
  call void @arm64_emit_bcond_label(ptr %jb, i32 1, i64 %if2_fail)
  br label %decode_loop

op_make_fun3:
  %r_mf0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0) ; FunIdx
  %r_mf1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1) ; Dst
  %r_mf2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2) ; List(Free)
  %mf_idx_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %mf_idx = load i64, ptr %mf_idx_p, align 8
  %mf_nf_p = getelementptr %struct.BeamOp, ptr %op2, i64 0, i32 1
  %mf_nf = load i64, ptr %mf_nf_p, align 8
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %mf_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %mf_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %mf_idx)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 3, i64 %mf_nf)
  %mf_fn = ptrtoint ptr @jit_helper_make_fun_raw to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %mf_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 24, i32 0)
  br label %mf_loop

mf_loop:
  %mfi = phi i64 [ 0, %op_make_fun3 ], [ %mfi_next, %mf_body ]
  %mf_cond = icmp ult i64 %mfi, %mf_nf
  br i1 %mf_cond, label %mf_body, label %mf_done

mf_body:
  %r_mfe = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op_tmp)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op_tmp, i32 9)
  %mf_off_w = add i64 %mfi, 3
  %mf_off_b = mul i64 %mf_off_w, 8
  %mf_off_32 = trunc i64 %mf_off_b to i32
  call void @arm64_emit_str(ptr %jb, i32 9, i32 24, i32 %mf_off_32)
  %mfi_next = add i64 %mfi, 1
  br label %mf_loop

mf_done:
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_orr_reg(ptr %jb, i32 9, i32 24, i32 10)
  call void @arm64_emit_store_op(ptr %jb, ptr %op1, i32 9)
  br label %decode_loop

op_call_fun:
  %r_cf0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0) ; Arity
  %cf_ar_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %cf_ar = load i64, ptr %cf_ar_p, align 8
  %cf_xoff64 = mul i64 %cf_ar, 8
  %cf_xoff = trunc i64 %cf_xoff64 to i32
  call void @arm64_emit_red_check(ptr %jb)
  call void @arm64_emit_ldr(ptr %jb, i32 1, i32 23, i32 %cf_xoff) ; fun in X[Arity]
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %cf_ar)
  %cf_fn = ptrtoint ptr @jit_helper_call_fun to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %cf_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_cbnz(ptr %jb, i32 0, i32 8)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56) ; exception -> epilogue_exit
  br label %decode_loop

op_call_fun2:
  %r_cf20 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0) ; Tag
  %r_cf21 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1) ; Arity
  %r_cf22 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2) ; Func
  %cf2_ar_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %cf2_ar = load i64, ptr %cf2_ar_p, align 8
  call void @arm64_emit_red_check(ptr %jb)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op2, i32 1)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %cf2_ar)
  %cf2_fn = ptrtoint ptr @jit_helper_call_fun to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %cf2_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_cbnz(ptr %jb, i32 0, i32 8)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56)
  br label %decode_loop

; --- Try / Catch (62, 63, 104, 105, 106, 107, 108) ---
op_catch:
  br label %try_catch_push_common
op_try:
  br label %try_catch_push_common

try_catch_push_common:
  %tc_is_leg = phi i64 [ 1, %op_catch ], [ 0, %op_try ]
  store i64 1, ptr %has_try_op, align 8
  %tc_bc_ip = getelementptr i8, ptr %code, i64 %cur_pos
  %tc_bc_i = ptrtoint ptr %tc_bc_ip to i64
  %tc_mod_i = ptrtoint ptr %mod to i64
  %r_tc0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0) ; YReg
  %r_tc1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1) ; Label
  %tc_lbl_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %tc_lbl = load i64, ptr %tc_lbl_p, align 8
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %tc_mod_i)
  ; Compute address of inline .tc_stub placed right after handoff dispatch!
  %tc_adr_off = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_adr(ptr %jb, i32 2, i32 0) ; patched below to .tc_stub (x2)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 3, i64 %tc_is_leg)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 4, i64 %tc_bc_i)
  %tc_fn = ptrtoint ptr @jit_helper_catch_push to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %tc_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  ; If x0 == 0 -> pushed natively, skip handoff dispatch + 2-insn .tc_stub (10 insns = 40 bytes -> +40)
  %tc_ok_br = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_cbz(ptr %jb, i32 0, i32 0) ; patched below to .tc_after
  ; Handed off to interpreter: x0 is (rc + 1): 1=YIELD, 2=WAIT, 3=EXIT
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 1, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 10)
  call void @arm64_emit_b_cond(ptr %jb, i32 1, i32 8)
  call void @arm64_emit_b_fixed(ptr %jb, i64 40) ; epilogue_yield
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 2, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 10)
  call void @arm64_emit_b_cond(ptr %jb, i32 1, i32 8)
  call void @arm64_emit_b_fixed(ptr %jb, i64 48) ; epilogue_wait
  call void @arm64_emit_b_fixed(ptr %jb, i64 56) ; epilogue_exit
  ; .tc_stub (valid i64(ptr) entry point for @jit_enter unwind!):
  %tc_stub_off = call i64 @jit_buf_cursor(ptr %jb)
  call void @arm64_emit_adr_label(ptr %jb, i32 1, i64 %tc_lbl)
  call void @arm64_emit_b_fixed(ptr %jb, i64 0)
  ; .tc_after: patch %tc_ok_br (cbz x0, .tc_after) and %tc_adr_off (adr x2, .tc_stub)
  %tc_after_off = call i64 @jit_buf_cursor(ptr %jb)
  %tc_ok_d64 = sub i64 %tc_after_off, %tc_ok_br
  %tc_ok_d = trunc i64 %tc_ok_d64 to i32
  %tc_ok_w = ashr i32 %tc_ok_d, 2
  %tc_ok_m = and i32 %tc_ok_w, 524287
  %tc_ok_s = shl i32 %tc_ok_m, 5
  %tc_ok_insn = or i32 -1275068416, %tc_ok_s ; 0xB4000000 | (imm19<<5) | x0
  %tc_bf = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %tc_base = load ptr, ptr %tc_bf, align 8
  %tc_ok_p = getelementptr i8, ptr %tc_base, i64 %tc_ok_br
  store i32 %tc_ok_insn, ptr %tc_ok_p, align 1
  %tc_delta64 = sub i64 %tc_stub_off, %tc_adr_off
  %tc_delta = trunc i64 %tc_delta64 to i32
  %tc_lo = and i32 %tc_delta, 3
  %tc_lo_s = shl i32 %tc_lo, 29
  %tc_hi0 = ashr i32 %tc_delta, 2
  %tc_hi = and i32 %tc_hi0, 524287
  %tc_hi_s = shl i32 %tc_hi, 5
  %tc_w0 = or i32 268435458, %tc_lo_s ; 0x10000002 (ADR x2, ...)
  %tc_w1 = or i32 %tc_w0, %tc_hi_s
  %tc_ap = getelementptr i8, ptr %tc_base, i64 %tc_adr_off
  store i32 %tc_w1, ptr %tc_ap, align 1
  br label %decode_loop

op_try_end:
  %r_te0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %te_fn = ptrtoint ptr @jit_helper_catch_pop to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %te_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  br label %decode_loop

op_catch_end:
  %r_ce_end0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %ce_end_fn = ptrtoint ptr @jit_helper_catch_end_pop to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %ce_end_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  br label %decode_loop

op_try_case:
  %r_tcs0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  br label %decode_loop

op_try_case_end:
  %r_tce0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op0, i32 1)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %tce_fn = ptrtoint ptr @jit_helper_raise_try_clause to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %tce_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56)
  br label %decode_loop

op_raise:
  %r_rs0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0) ; Stacktrace
  %r_rs1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1) ; Reason
  call void @arm64_emit_load_op(ptr %jb, ptr %mod, ptr %op1, i32 2)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 203) ; 'error'
  %rs_fn = ptrtoint ptr @jit_helper_raise_exc to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %rs_fn)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56)
  br label %decode_loop

; --- 153 / 183 / 184: line / executable_line / debug_line (no-ops) ---
op_line:
  %r_ln0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  br label %decode_loop

op_exec_line:
  %r_el0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_el1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  br label %decode_loop

op_debug_line:
  %r_dl0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_dl1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %r_dl2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op2)
  %r_dl3 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op3)
  br label %decode_loop

; --- 17: init YReg ---
op_init:
  %r_init0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @arm64_emit_movz(ptr %jb, i32 0, i32 59, i32 0)
  call void @arm64_emit_store_op(ptr %jb, ptr %op0, i32 0)
  br label %decode_loop

; --- 150 / 151: recv_mark / recv_set (skip 1 operand) ---
op_skip1:
  %r_sk1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  br label %decode_loop

; --- 112: apply Arity ---
op_apply:
  %r_ap0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %ap_after_pos = load i64, ptr %pos, align 8
  %ap_ret_bc = getelementptr i8, ptr %code, i64 %ap_after_pos
  %ap_ret_bc_i = ptrtoint ptr %ap_ret_bc to i64
  %ap_ar_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %ap_arity = load i64, ptr %ap_ar_p, align 8
  call void @arm64_emit_red_check(ptr %jb)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %ap_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %ap_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %ap_arity)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 3, i64 %ap_ret_bc_i)
  %ap_fn_i = ptrtoint ptr @jit_helper_apply to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %ap_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_cbz(ptr %jb, i32 0, i32 12)
  call void @arm64_emit_sub_imm(ptr %jb, i32 0, i32 0, i32 1)
  call void @arm64_emit_b_fixed(ptr %jb, i64 68)
  br label %decode_loop

; --- 113: apply_last Arity Deallocate ---
op_apply_last:
  %r_apl0 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  %r_apl1 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op1)
  %apl_ar_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %apl_arity = load i64, ptr %apl_ar_p, align 8
  %apl_d_p = getelementptr %struct.BeamOp, ptr %op1, i64 0, i32 1
  %apl_d = load i64, ptr %apl_d_p, align 8
  call void @arm64_emit_red_check(ptr %jb)
  call void @arm64_emit_deallocate(ptr %jb, i64 %apl_d)
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  %apl_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %apl_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %apl_arity)
  call void @arm64_emit_movz(ptr %jb, i32 3, i32 0, i32 0)
  %apl_fn_i = ptrtoint ptr @jit_helper_apply to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %apl_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  call void @arm64_emit_cbz(ptr %jb, i32 0, i32 12)
  call void @arm64_emit_sub_imm(ptr %jb, i32 0, i32 0, i32 1)
  call void @arm64_emit_b_fixed(ptr %jb, i64 68)
  call void @arm64_emit_beam_return(ptr %jb)
  br label %decode_loop

; --- Single-instruction bytecode bridge (binary match/create, gc_bif3, update_record, build_stacktrace, raw_raise, badrecord) ---
op_bc_nofail_0:
  br label %do_exec_bc_op_nofail
op_bc_nofail_1:
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  br label %do_exec_bc_op_nofail
op_bc_nofail_2:
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  br label %do_exec_bc_op_nofail
op_bc_nofail_3:
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  br label %do_exec_bc_op_nofail
op_bc_nofail_5:
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  br label %do_exec_bc_op_nofail

do_exec_bc_op_nofail:
  br label %do_exec_bc_op

op_bc_start_match4:
  %r_sm4 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  %sm4_tp = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 0
  %sm4_t = load i64, ptr %sm4_tp, align 8
  %sm4_vp = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %sm4_v = load i64, ptr %sm4_vp, align 8
  %sm4_isf = icmp eq i64 %sm4_t, 5
  %sm4_lbl = select i1 %sm4_isf, i64 %sm4_v, i64 0
  br label %do_exec_bc_op

op_bc_fail_2:
  %r_bf2 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  %bf2_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %bf2_lbl = load i64, ptr %bf2_p, align 8
  br label %do_exec_bc_op

op_bc_fail_3:
  %r_bf3 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  %bf3_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %bf3_lbl = load i64, ptr %bf3_p, align 8
  br label %do_exec_bc_op

op_bc_fail_4:
  %r_bf4 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  %bf4_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %bf4_lbl = load i64, ptr %bf4_p, align 8
  br label %do_exec_bc_op

op_bc_fail_5:
  %r_bf5 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  %bf5_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %bf5_lbl = load i64, ptr %bf5_p, align 8
  br label %do_exec_bc_op

op_bc_fail_6:
  %r_bf6 = call i64 @jit_decode_operand(ptr %code, i64 %code_len, ptr %pos, ptr %op0)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  call void @jit_skip_op_or_list(ptr %code, i64 %code_len, ptr %pos)
  %bf6_p = getelementptr %struct.BeamOp, ptr %op0, i64 0, i32 1
  %bf6_lbl = load i64, ptr %bf6_p, align 8
  br label %do_exec_bc_op

do_exec_bc_op:
  %bc_fail_lbl = phi i64 [ 0, %do_exec_bc_op_nofail ], [ %sm4_lbl, %op_bc_start_match4 ], [ %bf2_lbl, %op_bc_fail_2 ], [ %bf3_lbl, %op_bc_fail_3 ], [ %bf4_lbl, %op_bc_fail_4 ], [ %bf5_lbl, %op_bc_fail_5 ], [ %bf6_lbl, %op_bc_fail_6 ]
  %bc_next_pos = load i64, ptr %pos, align 8
  %bc_cur_ptr = getelementptr i8, ptr %code, i64 %cur_pos
  %bc_nxt_ptr = getelementptr i8, ptr %code, i64 %bc_next_pos
  %bc_cur_i = ptrtoint ptr %bc_cur_ptr to i64
  %bc_nxt_i = ptrtoint ptr %bc_nxt_ptr to i64
  %bc_mod_i = ptrtoint ptr %mod to i64
  call void @arm64_emit_sync_out(ptr %jb)
  call void @arm64_emit_mov_reg(ptr %jb, i32 0, i32 19)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 1, i64 %bc_mod_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 2, i64 %bc_cur_i)
  call void @arm64_emit_mov_imm64(ptr %jb, i32 3, i64 %bc_nxt_i)
  %bc_fn_i = ptrtoint ptr @jit_helper_exec_bc_op to i64
  call void @arm64_emit_mov_imm64(ptr %jb, i32 9, i64 %bc_fn_i)
  call void @arm64_emit_blr(ptr %jb, i32 9)
  call void @arm64_emit_sync_in(ptr %jb)
  %bc_has_fail = icmp ne i64 %bc_fail_lbl, 0
  br i1 %bc_has_fail, label %bc_emit_fail_chk, label %bc_emit_exc_only

bc_emit_exc_only:
  call void @arm64_emit_cbz(ptr %jb, i32 0, i32 8)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56)
  br label %decode_loop

bc_emit_fail_chk:
  call void @arm64_emit_cbz(ptr %jb, i32 0, i32 24)
  call void @arm64_emit_movz(ptr %jb, i32 10, i32 1, i32 0)
  call void @arm64_emit_cmp_reg(ptr %jb, i32 0, i32 10)
  call void @arm64_emit_b_cond(ptr %jb, i32 1, i32 8)
  call void @arm64_emit_b_label(ptr %jb, i64 %bc_fail_lbl)
  call void @arm64_emit_b_fixed(ptr %jb, i64 56)
  br label %decode_loop

; --- Unsupported opcode: abort module JIT cleanly -> interpreter runs module ---
unsupported_op:
  store i64 1, ptr %has_unsupported, align 8
  br label %finish_compile

; =============================================================================
; Patch Relocations & Wire Export Table Entries
; =============================================================================
finish_compile:
  %had_unsup = load i64, ptr %has_unsupported, align 8
  %had_ovf = call i64 @jit_buf_overflowed(ptr %jb)
  %ht_v0 = load i64, ptr %has_try_op, align 8
  %ht_b0 = icmp ne i64 %ht_v0, 0
  %sk0 = select i1 %ht_b0, i64 1, i64 0
  br i1 %ht_b0, label %chk_reg_try, label %chk_bad_comp

chk_reg_try:
  %sk_try = call i64 @jit_register_try_mod(ptr %mod)
  br label %chk_bad_comp

chk_bad_comp:
  %sk_f = phi i64 [ 0, %finish_compile ], [ %sk_try, %chk_reg_try ]
  %bad_comp0 = or i64 %had_unsup, %had_ovf
  %bad_comp = or i64 %bad_comp0, %sk_f
  %is_unsup = icmp ne i64 %bad_comp, 0
  br i1 %is_unsup, label %abort_jit, label %patch_relocs

abort_jit:
  call void @jit_buf_end_write(ptr %jb)
  ret i64 1

patch_relocs:
  %base_f = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 0
  %base = load ptr, ptr %base_f, align 8
  %lbls_f = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 4
  %lbls = load ptr, ptr %lbls_f, align 8
  %rels_f = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 6
  %rels = load ptr, ptr %rels_f, align 8
  %nrel_f = getelementptr %struct.JitBuffer, ptr %jb, i64 0, i32 7
  %nrel = load i64, ptr %nrel_f, align 8
  br label %reloc_loop

reloc_loop:
  %ri = phi i64 [ 0, %patch_relocs ], [ %ri_next, %reloc_next ]
  %rcond = icmp ult i64 %ri, %nrel
  br i1 %rcond, label %reloc_body, label %wire_exports

reloc_body:
  %r = getelementptr %struct.JitReloc, ptr %rels, i64 %ri
  %poff = load i64, ptr %r, align 8
  %tlbl_p = getelementptr %struct.JitReloc, ptr %r, i64 0, i32 1
  %tlbl = load i64, ptr %tlbl_p, align 8
  %rkind_p = getelementptr %struct.JitReloc, ptr %r, i64 0, i32 2
  %rkind = load i64, ptr %rkind_p, align 8

  %lbl_valid = icmp ult i64 %tlbl, %num_labels
  br i1 %lbl_valid, label %reloc_resolve, label %reloc_next

reloc_resolve:
  %toff_p = getelementptr i64, ptr %lbls, i64 %tlbl
  %toff = load i64, ptr %toff_p, align 8
  %toff_ok = icmp sge i64 %toff, 0
  br i1 %toff_ok, label %reloc_patch, label %reloc_next

reloc_patch:
  %delta64 = sub i64 %toff, %poff
  %delta = trunc i64 %delta64 to i32
  %woff = ashr i32 %delta, 2
  %patch_ptr = getelementptr i8, ptr %base, i64 %poff
  %is_b = icmp eq i64 %rkind, 0
  br i1 %is_b, label %patch_b, label %chk_adr

chk_adr:
  %is_adr = icmp eq i64 %rkind, 2
  br i1 %is_adr, label %patch_adr, label %patch_bcond

patch_adr:
  %old_adr = load i32, ptr %patch_ptr, align 1
  %adr_rd = and i32 %old_adr, 31
  %adr_lo = and i32 %delta, 3
  %adr_lo_s = shl i32 %adr_lo, 29
  %adr_hi0 = ashr i32 %delta, 2
  %adr_hi = and i32 %adr_hi0, 524287
  %adr_hi_s = shl i32 %adr_hi, 5
  %adr_w0 = or i32 268435456, %adr_lo_s
  %adr_w1 = or i32 %adr_w0, %adr_hi_s
  %adr_w2 = or i32 %adr_w1, %adr_rd
  store i32 %adr_w2, ptr %patch_ptr, align 1
  br label %reloc_next

patch_b:
  %bm = and i32 %woff, 67108863
  %b_insn = or i32 335544320, %bm
  store i32 %b_insn, ptr %patch_ptr, align 1
  br label %reloc_next

patch_bcond:
  %old_bc = load i32, ptr %patch_ptr, align 1
  %clr_bc = and i32 %old_bc, -16777185
  %bcm = and i32 %woff, 524287
  %bcs = shl i32 %bcm, 5
  %new_bc = or i32 %clr_bc, %bcs
  store i32 %new_bc, ptr %patch_ptr, align 1
  br label %reloc_next

reloc_next:
  %ri_next = add i64 %ri, 1
  br label %reloc_loop

; For each export in mod->exports, emit a 2-instruction C-ABI entry wrapper:
;   adr x1, <label_body_off>
;   b   trampoline (offset 0)
; and store its address in export->jit_ptr!
wire_exports:
  %nexp_p = getelementptr %struct.Module, ptr %mod, i64 0, i32 3
  %nexp = load i64, ptr %nexp_p, align 8
  %exps_p = getelementptr %struct.Module, ptr %mod, i64 0, i32 4
  %exps = load ptr, ptr %exps_p, align 8
  br label %exp_loop

exp_loop:
  %ei = phi i64 [ 0, %wire_exports ], [ %ei_next, %exp_next ]
  %econd = icmp ult i64 %ei, %nexp
  br i1 %econd, label %exp_body, label %finalize_buf

exp_body:
  %exp = getelementptr %struct.Export, ptr %exps, i64 %ei
  %elbl_p = getelementptr %struct.Export, ptr %exp, i64 0, i32 3
  %elbl = load i64, ptr %elbl_p, align 8
  %elbl_ok = icmp ult i64 %elbl, %num_labels
  br i1 %elbl_ok, label %exp_check_off, label %exp_next

exp_check_off:
  %eoff_p = getelementptr i64, ptr %lbls, i64 %elbl
  %eoff = load i64, ptr %eoff_p, align 8
  %eoff_ok = icmp sge i64 %eoff, 0
  br i1 %eoff_ok, label %exp_emit_wrapper, label %exp_next

exp_emit_wrapper:
  %wrap_off = call i64 @jit_buf_cursor(ptr %jb)
  %adr_delta64 = sub i64 %eoff, %wrap_off
  %adr_delta = trunc i64 %adr_delta64 to i32
  call void @arm64_emit_adr(ptr %jb, i32 1, i32 %adr_delta)
  call void @arm64_emit_b_fixed(ptr %jb, i64 0)
  %wrap_ptr = getelementptr i8, ptr %base, i64 %wrap_off
  %jp_slot = getelementptr %struct.Export, ptr %exp, i64 0, i32 6
  store ptr %wrap_ptr, ptr %jp_slot, align 8
  call void @jit_record_compiled_func()
  br label %exp_next

exp_next:
  %ei_next = add i64 %ei, 1
  br label %exp_loop

finalize_buf:
  call void @jit_buf_end_write(ptr %jb)
  %mod_jb_slot = getelementptr %struct.Module, ptr %mod, i64 0, i32 13
  store ptr %jb, ptr %mod_jb_slot, align 8
  ret i64 0
}
