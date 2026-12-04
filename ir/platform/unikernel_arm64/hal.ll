; ============================================================================
; xbeam Platform HAL — Bare-Metal ARM64 Unikernel (QEMU virt + Apple HVF)
; Pure LLVM IR (LLVM 23 opaque pointers)
; ============================================================================

target triple = "aarch64-unknown-none-elf"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32"

; ----------------------------------------------------------------------------
; External symbols from linker.ld, pack_bundle.py, and xbeam runtime
; ----------------------------------------------------------------------------
@__kernel_end        = external global i8
@_xbeam_bundle_start = external global [0 x i8]
@xbeam_bundle_size   = external constant i64

declare i64 @xbeam_boot(ptr, i64, i64, i64, i64)

; ----------------------------------------------------------------------------
; Module-level ARM64 EL1 Boot, MMU, Exception Vectors, and PSCI Secondary Entry
; ----------------------------------------------------------------------------
module asm ".section .text.boot, \22ax\22"
module asm ".globl _start"
module asm "_start:"
module asm "  msr daifset, #0xf"          ; Mask DAIF interrupts
module asm "  mov x19, x0"                ; Save DTB pointer if passed in x0
; Enable FP/SIMD (CPACR_EL1.FPEN = 0b11 at bits [21:20])
module asm "  mrs x0, cpacr_el1"
module asm "  orr x0, x0, #(3 << 20)"
module asm "  msr cpacr_el1, x0"
module asm "  isb"
; Zero .bss while MMU is still off (writes directly to PoC RAM)
module asm "  adrp x0, __bss_start"
module asm "  add  x0, x0, :lo12:__bss_start"
module asm "  adrp x1, __bss_end"
module asm "  add  x1, x1, :lo12:__bss_end"
module asm "1:"
module asm "  cmp  x0, x1"
module asm "  b.hs 2f"
module asm "  str  xzr, [x0], #8"
module asm "  b    1b"
module asm "2:"
; Build 1GB-block L1 identity page table in boot_l1_pt (still MMU off -> PoC RAM)
;   Entry 0 (0x00000000..0x3FFFFFFF): Device-nGnRnE (AttrIndx=0, AF=1, Block=1) = 0x0000000000000401
;   Entry 1 (0x40000000..0x7FFFFFFF): Normal WB IS RWX (AttrIndx=1, SH=3, AF=1) = 0x0000000040000705
;   Entry 2 (0x80000000..0xBFFFFFFF): Normal WB IS RWX                          = 0x0000000080000705
;   Entry 3 (0xC0000000..0xFFFFFFFF): Normal WB IS RWX                          = 0x00000000C0000705
module asm "  adrp x2, boot_l1_pt"
module asm "  add  x2, x2, :lo12:boot_l1_pt"
module asm "  movz x3, #0x0401"
module asm "  str  x3, [x2, #0]"
module asm "  movz x3, #0x0705"
module asm "  movk x3, #0x4000, lsl #16"
module asm "  str  x3, [x2, #8]"
module asm "  movz x3, #0x0705"
module asm "  movk x3, #0x8000, lsl #16"
module asm "  str  x3, [x2, #16]"
module asm "  movz x3, #0x0705"
module asm "  movk x3, #0xC000, lsl #16"
module asm "  str  x3, [x2, #24]"
module asm "  dsb  sy"
; Install exception vectors
module asm "  adrp x0, boot_vectors"
module asm "  add  x0, x0, :lo12:boot_vectors"
module asm "  msr  vbar_el1, x0"
; Enable MMU + D-cache + I-cache (shared helper)
module asm "  bl   _enable_mmu"
; Load boot stack and enter LLVM IR unikernel_arm64_main(dtb)
module asm "  adrp x0, __boot_stack_top"
module asm "  add  x0, x0, :lo12:__boot_stack_top"
module asm "  mov  sp, x0"
module asm "  mov  x0, x19"
module asm "  bl   unikernel_arm64_main"
; Fallback PSCI SYSTEM_OFF if main ever returns
module asm "  movz x0, #0x0008"
module asm "  movk x0, #0x8400, lsl #16"
module asm "  hvc  #0"
module asm "3: wfi"
module asm "  b    3b"

; Shared MMU enable routine (clobbers x0, x1)
module asm "_enable_mmu:"
module asm "  tlbi vmalle1"
module asm "  dsb  sy"
module asm "  isb"
; MAIR_EL1: Attr0 = 0x00 (Device-nGnRnE), Attr1 = 0xFF (Normal WB RW-Alloc)
module asm "  movz x0, #0xFF00"
module asm "  msr  mair_el1, x0"
; TCR_EL1: T0SZ=25 (39-bit VA, starts at L1), IRGN0=1, ORGN0=1, SH0=3 (IS), TG0=0 (4KB), IPS=2 (40-bit PA)
module asm "  movz x0, #0x3519"
module asm "  movk x0, #0x0002, lsl #32"
module asm "  msr  tcr_el1, x0"
module asm "  adrp x0, boot_l1_pt"
module asm "  add  x0, x0, :lo12:boot_l1_pt"
module asm "  msr  ttbr0_el1, x0"
module asm "  isb"
module asm "  mrs  x0, sctlr_el1"
module asm "  orr  x0, x0, #(1 << 0)"       ; M  (MMU enable)
module asm "  orr  x0, x0, #(1 << 2)"       ; C  (D-cache enable)
module asm "  orr  x0, x0, #(1 << 12)"      ; I  (I-cache enable)
module asm "  bic  x0, x0, #(1 << 1)"       ; A  (alignment check off)
module asm "  bic  x0, x0, #(1 << 3)"       ; SA (stack alignment check off)
module asm "  msr  sctlr_el1, x0"
module asm "  isb"
module asm "  ret"

; PSCI CPU_ON secondary CPU entry point (x0 = cpu_id context from PSCI)
module asm ".globl _secondary_start"
module asm "_secondary_start:"
module asm "  msr  daifset, #0xf"
module asm "  mov  x19, x0"                 ; Save cpu_id
; Enable FP/SIMD
module asm "  mrs  x0, cpacr_el1"
module asm "  orr  x0, x0, #(3 << 20)"
module asm "  msr  cpacr_el1, x0"
module asm "  isb"
; Install exception vectors
module asm "  adrp x0, boot_vectors"
module asm "  add  x0, x0, :lo12:boot_vectors"
module asm "  msr  vbar_el1, x0"
; Enable MMU + caches FIRST so we participate in inner-shareable coherency
module asm "  bl   _enable_mmu"
; Load per-CPU stack from g_ap_stack[cpu_id]
module asm "  adrp x1, g_ap_stack"
module asm "  add  x1, x1, :lo12:g_ap_stack"
module asm "  ldr  x2, [x1, x19, lsl #3]"
module asm "  mov  sp, x2"
module asm "  mov  x0, x19"
module asm "  bl   arm64_secondary_entry"
module asm "4: wfi"
module asm "  b    4b"

; Minimal 2KB-aligned EL1 exception vector table (with IRQ EL1t/EL1h -> _irq_el1_handler)
module asm ".align 11"
module asm "boot_vectors:"
; Entry 0 (0x000): Sync EL1t
module asm "  b _exc_hang"
module asm "  .space 124"
; Entry 1 (0x080): IRQ EL1t
module asm "  b _irq_el1_handler"
module asm "  .space 124"
; Entry 2 (0x100): FIQ EL1t
module asm "  b _exc_hang"
module asm "  .space 124"
; Entry 3 (0x180): SError EL1t
module asm "  b _exc_hang"
module asm "  .space 124"
; Entry 4 (0x200): Sync EL1h
module asm "  b _exc_hang"
module asm "  .space 124"
; Entry 5 (0x280): IRQ EL1h
module asm "  b _irq_el1_handler"
module asm "  .space 124"
; Entries 6..15 (0x300..0x7FF)
module asm ".rept 10"
module asm "  b _exc_hang"
module asm "  .space 124"
module asm ".endr"

module asm "_irq_el1_handler:"
module asm "  stp  x0, x1, [sp, #-32]!"
module asm "  stp  x2, x3, [sp, #16]"
module asm "  movz x0, #0x0000"
module asm "  movk x0, #0x0801, lsl #16"   ; GICC base 0x08010000
module asm "  ldr  w1, [x0, #0x0c]"         ; GICC_IAR
module asm "  and  w2, w1, #0x3ff"          ; intid
module asm "  cmp  w2, #27"                 ; Virtual Timer PPI 27?
module asm "  b.ne 1f"
module asm "  mrs  x2, cntfrq_el0"
module asm "  movz x3, #1000"
module asm "  udiv x2, x2, x3"              ; 1ms tick
module asm "  msr  cntv_tval_el0, x2"
module asm "  isb"                          ; ensure timer deasserts before GICC_EOIR
module asm "1:"
module asm "  and  w2, w1, #0x3ff"
module asm "  cmp  w2, #1020"               ; skip EOI for spurious (1020..1023)
module asm "  b.hs 2f"
module asm "  str  w1, [x0, #0x10]"         ; GICC_EOIR
module asm "2:"
module asm "  ldp  x2, x3, [sp, #16]"
module asm "  ldp  x0, x1, [sp], #32"
module asm "  eret"

module asm "_exc_hang:"
module asm "  mrs  x0, esr_el1"
module asm "  mrs  x1, elr_el1"
module asm "  mrs  x2, far_el1"
module asm "  bl   arm64_panic_exc"
module asm "5: wfi"
module asm "  b    5b"

; Page-aligned L1 page table in .bss.boot_pt
module asm ".section .bss.boot_pt, \22aw\22, @nobits"
module asm ".align 12"
module asm "boot_l1_pt: .skip 4096"

; ----------------------------------------------------------------------------
; Unikernel Global State
; ----------------------------------------------------------------------------
@g_uart_lock      = internal global i64 0, align 8
@g_cpu_count      = internal global i64 1, align 8
@g_numa_count     = internal global i64 1, align 8
@g_cpu_mpidr      = internal global [64 x i64] zeroinitializer, align 8
@g_cpu_numa       = internal global [64 x i64] zeroinitializer, align 8

; Per-NUMA-node bump allocator state (up to 8 NUMA nodes)
@g_numa_cur       = internal global [8 x i64] zeroinitializer, align 8
@g_numa_end       = internal global [8 x i64] zeroinitializer, align 8
@g_numa_lock      = internal global [8 x i64] zeroinitializer, align 8

; Secondary CPU bringup tables (external linkage so asm can reference g_ap_stack)
@g_ap_stack       = global [64 x i64] zeroinitializer, align 8
@g_ap_entry       = internal global [64 x ptr] zeroinitializer, align 8
@g_ap_arg         = internal global [64 x ptr] zeroinitializer, align 8

@.str_exc         = private unnamed_addr constant [12 x i8] c"\0A[ARM64 EXC ", align 1
@.str_hex         = private unnamed_addr constant [16 x i8] c"0123456789abcdef", align 1

; ============================================================================
; 1. Bare-Metal Builtins (nobuiltin prevents recursive LoopIdiomRecognize)
; ============================================================================

define ptr @memcpy(ptr %dst, ptr %src, i64 %n) nobuiltin {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %cond = icmp ult i64 %i, %n
  br i1 %cond, label %body, label %done

body:
  %ps = getelementptr i8, ptr %src, i64 %i
  %pd = getelementptr i8, ptr %dst, i64 %i
  %v = load i8, ptr %ps, align 1
  store i8 %v, ptr %pd, align 1
  %next = add i64 %i, 1
  br label %loop

done:
  ret ptr %dst
}

define ptr @memset(ptr %dst, i32 %val, i64 %n) nobuiltin {
entry:
  %b = trunc i32 %val to i8
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %cond = icmp ult i64 %i, %n
  br i1 %cond, label %body, label %done

body:
  %pd = getelementptr i8, ptr %dst, i64 %i
  store i8 %b, ptr %pd, align 1
  %next = add i64 %i, 1
  br label %loop

done:
  ret ptr %dst
}

define ptr @memmove(ptr %dst, ptr %src, i64 %n) nobuiltin {
entry:
  %di = ptrtoint ptr %dst to i64
  %si = ptrtoint ptr %src to i64
  %rev = icmp ugt i64 %di, %si
  br i1 %rev, label %bwd_init, label %fwd

fwd:
  %r1 = call ptr @memcpy(ptr %dst, ptr %src, i64 %n) nobuiltin
  ret ptr %r1

bwd_init:
  br label %bwd

bwd:
  %i = phi i64 [ %n, %bwd_init ], [ %im1, %bwd_body ]
  %cond = icmp ugt i64 %i, 0
  br i1 %cond, label %bwd_body, label %done

bwd_body:
  %im1 = sub i64 %i, 1
  %ps = getelementptr i8, ptr %src, i64 %im1
  %pd = getelementptr i8, ptr %dst, i64 %im1
  %v = load i8, ptr %ps, align 1
  store i8 %v, ptr %pd, align 1
  br label %bwd

done:
  ret ptr %dst
}

define i32 @memcmp(ptr %a, ptr %b, i64 %n) nobuiltin {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %cond = icmp ult i64 %i, %n
  br i1 %cond, label %body, label %eq

body:
  %pa = getelementptr i8, ptr %a, i64 %i
  %pb = getelementptr i8, ptr %b, i64 %i
  %va = load i8, ptr %pa, align 1
  %vb = load i8, ptr %pb, align 1
  %same = icmp eq i8 %va, %vb
  br i1 %same, label %cont, label %diff

cont:
  %next = add i64 %i, 1
  br label %loop

diff:
  %va32 = zext i8 %va to i32
  %vb32 = zext i8 %vb to i32
  %d = sub i32 %va32, %vb32
  ret i32 %d

eq:
  ret i32 0
}

define i64 @strlen(ptr %s) nobuiltin {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %p = getelementptr i8, ptr %s, i64 %i
  %c = load i8, ptr %p, align 1
  %z = icmp eq i8 %c, 0
  br i1 %z, label %done, label %cont

cont:
  %next = add i64 %i, 1
  br label %loop

done:
  ret i64 %i
}

; ============================================================================
; 2. Spinlock & PL011 UART (0x09000000)
; ============================================================================

define internal void @spin_lock(ptr %lock_ptr) {
entry:
  br label %try

try:
  %res = cmpxchg ptr %lock_ptr, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %res, 1
  br i1 %ok, label %acquired, label %spin

spin:
  call void asm sideeffect "yield", ""()
  br label %try

acquired:
  ret void
}

define internal void @spin_unlock(ptr %lock_ptr) {
entry:
  store atomic i64 0, ptr %lock_ptr release, align 8
  ret void
}

define internal void @uart_putc_raw(i8 %ch) {
entry:
  %fr = inttoptr i64 150994968 to ptr ; 0x09000018 (PL011 FR)
  %dr = inttoptr i64 150994944 to ptr ; 0x09000000 (PL011 DR)
  br label %wait

wait:
  %flags = load volatile i32, ptr %fr, align 4
  %txff = and i32 %flags, 32
  %full = icmp ne i32 %txff, 0
  br i1 %full, label %wait, label %send

send:
  store volatile i8 %ch, ptr %dr, align 1
  ret void
}

define void @hal_putc(i8 %ch) {
entry:
  call void @spin_lock(ptr @g_uart_lock)
  call void @uart_putc_raw(i8 %ch)
  call void @spin_unlock(ptr @g_uart_lock)
  ret void
}

define i64 @hal_write(ptr %buf, i64 %len) {
entry:
  %is_null = icmp eq ptr %buf, null
  %nonpos = icmp sle i64 %len, 0
  %skip = or i1 %is_null, %nonpos
  br i1 %skip, label %zero, label %do_write

zero:
  ret i64 0

do_write:
  call void @spin_lock(ptr @g_uart_lock)
  br label %loop

loop:
  %i = phi i64 [ 0, %do_write ], [ %next, %body ]
  %cond = icmp slt i64 %i, %len
  br i1 %cond, label %body, label %done

body:
  %p = getelementptr i8, ptr %buf, i64 %i
  %c = load i8, ptr %p, align 1
  call void @uart_putc_raw(i8 %c)
  %next = add i64 %i, 1
  br label %loop

done:
  call void @spin_unlock(ptr @g_uart_lock)
  ret i64 %len
}

define internal void @uart_put_hex(i64 %val) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 60, %entry ], [ %next, %body ]
  %done_chk = icmp slt i64 %i, 0
  br i1 %done_chk, label %done, label %body

body:
  %sh = lshr i64 %val, %i
  %nib = and i64 %sh, 15
  %hp = getelementptr [16 x i8], ptr @.str_hex, i64 0, i64 %nib
  %ch = load i8, ptr %hp, align 1
  call void @uart_putc_raw(i8 %ch)
  %next = sub i64 %i, 4
  br label %loop

done:
  ret void
}

define void @arm64_panic_exc(i64 %esr, i64 %elr, i64 %far) {
entry:
  br label %p_hdr

p_hdr:
  %i = phi i64 [ 0, %entry ], [ %inext, %p_hdr ]
  %p = getelementptr [12 x i8], ptr @.str_exc, i64 0, i64 %i
  %c = load i8, ptr %p, align 1
  call void @uart_putc_raw(i8 %c)
  %inext = add i64 %i, 1
  %more = icmp slt i64 %inext, 12
  br i1 %more, label %p_hdr, label %p_vals

p_vals:
  call void @uart_put_hex(i64 %esr)
  call void @uart_putc_raw(i8 32)
  call void @uart_put_hex(i64 %elr)
  call void @uart_putc_raw(i8 32)
  call void @uart_put_hex(i64 %far)
  call void @uart_putc_raw(i8 93)
  call void @uart_putc_raw(i8 10)
  call void @hal_halt(i64 1)
  ret void
}

; ============================================================================
; 3. NUMA-Aware Page Allocator & JIT Cache Maintenance
; ============================================================================

define internal ptr @alloc_from_node(i64 %node, i64 %bytes) {
entry:
  %lptr = getelementptr [8 x i64], ptr @g_numa_lock, i64 0, i64 %node
  %cptr = getelementptr [8 x i64], ptr @g_numa_cur, i64 0, i64 %node
  %eptr = getelementptr [8 x i64], ptr @g_numa_end, i64 0, i64 %node
  call void @spin_lock(ptr %lptr)
  %cur = load i64, ptr %cptr, align 8
  %end = load i64, ptr %eptr, align 8
  %next = add i64 %cur, %bytes
  %valid_cur = icmp ne i64 %cur, 0
  %fits = icmp ule i64 %next, %end
  %no_wrap = icmp ugt i64 %next, %cur
  %ok1 = and i1 %valid_cur, %fits
  %ok = and i1 %ok1, %no_wrap
  br i1 %ok, label %commit, label %fail

commit:
  store i64 %next, ptr %cptr, align 8
  call void @spin_unlock(ptr %lptr)
  %ptr = inttoptr i64 %cur to ptr
  %z = call ptr @memset(ptr %ptr, i32 0, i64 %bytes) nobuiltin
  ret ptr %ptr

fail:
  call void @spin_unlock(ptr %lptr)
  ret ptr null
}

define ptr @hal_alloc_pages(i64 %num_pages, i64 %numa_node) {
entry:
  %bad1 = icmp sle i64 %num_pages, 0
  ; Cap at 1<<20 pages (4 GiB) to prevent shl overflow
  %bad2 = icmp sgt i64 %num_pages, 1048576
  %bad = or i1 %bad1, %bad2
  br i1 %bad, label %fail, label %try_node

try_node:
  %bytes = shl i64 %num_pages, 12
  %ncnt_raw = load i64, ptr @g_numa_count, align 8
  %ncnt_gt8 = icmp sgt i64 %ncnt_raw, 8
  %ncnt = select i1 %ncnt_gt8, i64 8, i64 %ncnt_raw
  %neg = icmp slt i64 %numa_node, 0
  %oob = icmp sge i64 %numa_node, %ncnt
  %use0 = or i1 %neg, %oob
  %target = select i1 %use0, i64 0, i64 %numa_node
  %p = call ptr @alloc_from_node(i64 %target, i64 %bytes)
  %got = icmp ne ptr %p, null
  br i1 %got, label %ret_p, label %fallback

fallback:
  %already0 = icmp eq i64 %target, 0
  br i1 %already0, label %fail, label %try0

try0:
  %p0 = call ptr @alloc_from_node(i64 0, i64 %bytes)
  ret ptr %p0

ret_p:
  ret ptr %p

fail:
  ret ptr null
}

define void @hal_free_pages(ptr %addr, i64 %num_pages) {
entry:
  ; Bump allocator in bare-metal unikernel: no-op free
  ret void
}

define ptr @hal_alloc_jit_pages(i64 %num_pages) {
entry:
  ; Identity-mapped RAM is Normal WB Inner-Shareable RWX
  %p = call ptr @hal_alloc_pages(i64 %num_pages, i64 0)
  ret ptr %p
}

define void @hal_jit_write_protect(i64 %enable) {
entry:
  call void asm sideeffect "dsb ish\0Aisb", ""()
  ret void
}

define void @hal_icache_invalidate(ptr %addr, i64 %len) {
entry:
  %is_null = icmp eq ptr %addr, null
  %bad_len = icmp sle i64 %len, 0
  %skip1 = or i1 %is_null, %bad_len
  br i1 %skip1, label %early_ret, label %check_wrap

check_wrap:
  %start = ptrtoint ptr %addr to i64
  %end = add i64 %start, %len
  %wrapped = icmp ule i64 %end, %start
  %near_max = icmp ugt i64 %end, -64
  %bad_range = or i1 %wrapped, %near_max
  br i1 %bad_range, label %early_ret, label %do_inv

early_ret:
  ret void

do_inv:
  %base = and i64 %start, -64
  br label %dc_loop

dc_loop:
  %dc_cur = phi i64 [ %base, %do_inv ], [ %dc_next, %dc_body ]
  %dc_more = icmp ult i64 %dc_cur, %end
  br i1 %dc_more, label %dc_body, label %dc_done

dc_body:
  call void asm sideeffect "dc cvau, $0", "r"(i64 %dc_cur)
  %dc_next = add i64 %dc_cur, 64
  br label %dc_loop

dc_done:
  call void asm sideeffect "dsb ish", ""()
  br label %ic_loop

ic_loop:
  %ic_cur = phi i64 [ %base, %dc_done ], [ %ic_next, %ic_body ]
  %ic_more = icmp ult i64 %ic_cur, %end
  br i1 %ic_more, label %ic_body, label %ic_done

ic_body:
  call void asm sideeffect "ic ivau, $0", "r"(i64 %ic_cur)
  %ic_next = add i64 %ic_cur, 64
  br label %ic_loop

ic_done:
  call void asm sideeffect "dsb ish\0Aisb", ""()
  ret void
}

; ============================================================================
; 4. ARM Generic Timer (CNTVCT_EL0 / CNTFRQ_EL0)
; ============================================================================

define i64 @hal_time_ns() {
entry:
  %cnt = call i64 asm sideeffect "mrs $0, cntvct_el0", "=r"()
  %frq = call i64 asm sideeffect "mrs $0, cntfrq_el0", "=r"()
  %zero_f = icmp eq i64 %frq, 0
  br i1 %zero_f, label %ret0, label %calc

calc:
  %sec = udiv i64 %cnt, %frq
  %rem = urem i64 %cnt, %frq
  %sec_ns = mul i64 %sec, 1000000000
  %rem_ns_num = mul i64 %rem, 1000000000
  %rem_ns = udiv i64 %rem_ns_num, %frq
  %ns = add i64 %sec_ns, %rem_ns
  ret i64 %ns

ret0:
  ret i64 0
}

; ============================================================================
; 5. SMP / NUMA Topology & PSCI Secondary CPU Bringup
; ============================================================================

define i64 @hal_cpu_count() {
entry:
  %n = load i64, ptr @g_cpu_count, align 8
  ret i64 %n
}

define i64 @hal_numa_node_count() {
entry:
  %n = load i64, ptr @g_numa_count, align 8
  ret i64 %n
}

define i64 @hal_cpu_to_numa(i64 %cpu_id) {
entry:
  %bad1 = icmp slt i64 %cpu_id, 0
  %bad2 = icmp sge i64 %cpu_id, 64
  %oob = or i1 %bad1, %bad2
  br i1 %oob, label %ret0, label %lookup

lookup:
  %p = getelementptr [64 x i64], ptr @g_cpu_numa, i64 0, i64 %cpu_id
  %node = load i64, ptr %p, align 8
  ret i64 %node

ret0:
  ret i64 0
}

define void @arm64_secondary_entry(i64 %cpu_id) {
entry:
  call void @arm64_gic_timer_init_cpu(i1 false)
  %ep = getelementptr [64 x ptr], ptr @g_ap_entry, i64 0, i64 %cpu_id
  %ap = getelementptr [64 x ptr], ptr @g_ap_arg, i64 0, i64 %cpu_id
  %fn = load ptr, ptr %ep, align 8
  %arg = load ptr, ptr %ap, align 8
  %ok = icmp ne ptr %fn, null
  br i1 %ok, label %invoke, label %done

invoke:
  call void %fn(ptr %arg)
  br label %done

done:
  ret void
}

declare void @_secondary_start()

define i64 @hal_spawn_cpu_thread(i64 %cpu_id, ptr %entry_fn, ptr %arg) {
entry:
  %bad1 = icmp sle i64 %cpu_id, 0
  %bad2 = icmp sge i64 %cpu_id, 64
  %oob = or i1 %bad1, %bad2
  br i1 %oob, label %fail, label %setup

setup:
  %node = call i64 @hal_cpu_to_numa(i64 %cpu_id)
  ; Allocate 64KB (16 pages) stack on this CPU's local NUMA node
  %stk = call ptr @hal_alloc_pages(i64 16, i64 %node)
  %stk_null = icmp eq ptr %stk, null
  br i1 %stk_null, label %fail, label %launch

launch:
  %stk_base = ptrtoint ptr %stk to i64
  %stk_top = add i64 %stk_base, 65536
  %sp_slot = getelementptr [64 x i64], ptr @g_ap_stack, i64 0, i64 %cpu_id
  %ep_slot = getelementptr [64 x ptr], ptr @g_ap_entry, i64 0, i64 %cpu_id
  %ap_slot = getelementptr [64 x ptr], ptr @g_ap_arg, i64 0, i64 %cpu_id
  store i64 %stk_top, ptr %sp_slot, align 8
  store ptr %entry_fn, ptr %ep_slot, align 8
  store ptr %arg, ptr %ap_slot, align 8
  call void asm sideeffect "dsb ish", ""()

  %mpidr_p = getelementptr [64 x i64], ptr @g_cpu_mpidr, i64 0, i64 %cpu_id
  %mpidr = load i64, ptr %mpidr_p, align 8
  %entry_addr = ptrtoint ptr @_secondary_start to i64
  ; PSCI_0_2_FN64_CPU_ON = 0xc4000003 (3288334339)
  %psci_rc = call i64 asm sideeffect "hvc #0", "={x0},{x0},{x1},{x2},{x3}"(i64 3288334339, i64 %mpidr, i64 %entry_addr, i64 %cpu_id)
  ret i64 %psci_rc

fail:
  ret i64 -1
}

define void @hal_yield() {
entry:
  call void asm sideeffect "wfi", ""()
  ret void
}

define void @hal_halt(i64 %exit_code) {
entry:
  ; PSCI_0_2_FN_SYSTEM_OFF = 0x84000008 (2214592520)
  call void asm sideeffect "hvc #0", "{x0}"(i64 2214592520)
  br label %hang

hang:
  call void asm sideeffect "wfi", ""()
  br label %hang
}

define i64 @hal_load_beam_bundle(ptr %out_buf_ptr, ptr %out_len_ptr) {
entry:
  %sz = load i64, ptr @xbeam_bundle_size, align 8
  %has_bp = icmp ne ptr %out_buf_ptr, null
  br i1 %has_bp, label %st_bp, label %chk_lp

st_bp:
  store ptr @_xbeam_bundle_start, ptr %out_buf_ptr, align 8
  br label %chk_lp

chk_lp:
  %has_lp = icmp ne ptr %out_len_ptr, null
  br i1 %has_lp, label %st_lp, label %done

st_lp:
  store i64 %sz, ptr %out_len_ptr, align 8
  br label %done

done:
  %has = icmp sgt i64 %sz, 0
  %rc = select i1 %has, i64 0, i64 -1
  ret i64 %rc
}

; @hal_tcp_* provided by virtio_net.ll; @hal_file_* provided by ramfs.ll

define ptr @hal_find_and_load_beam(ptr %mod_name, i64 %mod_len, ptr %out_len) {
entry:
  %nz = icmp ne ptr %out_len, null
  br i1 %nz, label %zero_len, label %done

zero_len:
  store i64 0, ptr %out_len, align 8
  br label %done

done:
  ret ptr null
}

; Unikernel CSPRNG (xorshift128+ seeded from CNTVCT_EL0 + atomic state)
@g_rng_s0 = internal global i64 88172645463325252, align 8
@g_rng_s1 = internal global i64 362436069362436069, align 8
@g_rng_lock = internal global i64 0, align 8

define i32 @hal_random_bytes(ptr %buf, i64 %len) {
entry:
  %bad_l = icmp slt i64 %len, 0
  br i1 %bad_l, label %fail, label %chk_zero

chk_zero:
  %is0 = icmp eq i64 %len, 0
  br i1 %is0, label %ok, label %chk_buf

chk_buf:
  %is_null = icmp eq ptr %buf, null
  br i1 %is_null, label %fail, label %gen

gen:
  call void @spin_lock(ptr @g_rng_lock)
  %cnt = call i64 asm sideeffect "mrs $0, cntvct_el0", "=r"()
  %s0_init = load i64, ptr @g_rng_s0, align 8
  %s1_init = load i64, ptr @g_rng_s1, align 8
  %s0_mix = xor i64 %s0_init, %cnt
  br label %loop

loop:
  %i = phi i64 [ 0, %gen ], [ %inext, %step ]
  %x0 = phi i64 [ %s0_mix, %gen ], [ %x1, %step ]
  %y0 = phi i64 [ %s1_init, %gen ], [ %y_new, %step ]
  %more = icmp slt i64 %i, %len
  br i1 %more, label %step, label %done

step:
  %x1 = add i64 %y0, 0
  %xa = shl i64 %x0, 23
  %xb = xor i64 %x0, %xa
  %xc = lshr i64 %xb, 17
  %xd = xor i64 %xb, %xc
  %ye = lshr i64 %y0, 26
  %xf = xor i64 %xd, %y0
  %y_new = xor i64 %xf, %ye
  %out64 = add i64 %y_new, %x1
  %b = trunc i64 %out64 to i8
  %dp = getelementptr i8, ptr %buf, i64 %i
  store i8 %b, ptr %dp, align 1
  %inext = add i64 %i, 1
  br label %loop

done:
  store i64 %x0, ptr @g_rng_s0, align 8
  store i64 %y0, ptr @g_rng_s1, align 8
  call void @spin_unlock(ptr @g_rng_lock)
  br label %ok

ok:
  ret i32 0

fail:
  ret i32 -1
}

; Non-blocking PL011 UART RX (0x09000000 data, 0x09000018 UARTFR bit 4 = RXFE)
define i64 @hal_stdin_read(ptr %buf, i64 %len) {
entry:
  %bad_b = icmp eq ptr %buf, null
  %bad_l = icmp slt i64 %len, 0
  %bad = or i1 %bad_b, %bad_l
  br i1 %bad, label %fail, label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %inext, %got_byte ]
  %more = icmp slt i64 %i, %len
  br i1 %more, label %poll, label %done

poll:
  %fr_p = inttoptr i64 150994968 to ptr ; 0x09000018 PL011 UARTFR
  %fr = load volatile i32, ptr %fr_p, align 4
  %rxfe = and i32 %fr, 16               ; bit 4 = RXFE (FIFO empty)
  %empty = icmp ne i32 %rxfe, 0
  br i1 %empty, label %done, label %got_byte

got_byte:
  %dr_p = inttoptr i64 150994944 to ptr ; 0x09000000 PL011 UARTDR
  %dr = load volatile i32, ptr %dr_p, align 4
  %ch = trunc i32 %dr to i8
  %dst = getelementptr i8, ptr %buf, i64 %i
  store i8 %ch, ptr %dst, align 1
  %inext = add i64 %i, 1
  br label %loop

done:
  ret i64 %i

fail:
  ret i64 -1
}

define i32 @hal_tty_raw(i32 %enable) {
entry:
  ret i32 0
}

define i64 @hal_popen_cmd(ptr %cmd, i64 %cmd_len, ptr %out_buf, i64 %out_cap) {
entry:
  ret i64 -1
}

; Initialize GICv2 (0x08000000/0x08010000) + ARMv8 Virtual Generic Timer (PPI 27, 1ms tick) + unmask IRQs
define internal void @arm64_gic_timer_init_cpu(i1 %is_bsp) {
entry:
  br i1 %is_bsp, label %init_gicd, label %init_percpu

init_gicd:
  %gicd_ctlr = inttoptr i64 134217728 to ptr  ; 0x08000000 GICD_CTLR
  store volatile i32 1, ptr %gicd_ctlr, align 4
  br label %init_percpu

init_percpu:
  ; Banked per-CPU: enable Virtual Timer PPI 27 (bit 27 = 0x08000000)
  %gicd_isen0 = inttoptr i64 134217984 to ptr ; 0x08000100 GICD_ISENABLER0
  store volatile i32 134217728, ptr %gicd_isen0, align 4
  ; Banked per-CPU: unmask all priorities and enable GICC
  %gicc_pmr = inttoptr i64 134283268 to ptr   ; 0x08010004 GICC_PMR
  store volatile i32 255, ptr %gicc_pmr, align 4
  %gicc_ctlr = inttoptr i64 134283264 to ptr  ; 0x08010000 GICC_CTLR
  store volatile i32 1, ptr %gicc_ctlr, align 4
  call void asm sideeffect "dsb sy\0Aisb", ""()
  ; Arm Virtual Timer for 1ms periodic tick, IRQ unmasked (ENABLE=1, IMASK=0 -> 1)
  %frq = call i64 asm sideeffect "mrs $0, cntfrq_el0", "=r"()
  %tval = udiv i64 %frq, 1000
  call void asm sideeffect "msr cntv_tval_el0, $0", "r"(i64 %tval)
  call void asm sideeffect "msr cntv_ctl_el0, $0\0Aisb", "r"(i64 1)
  ; Unmask EL1 IRQ (DAIF.I = 0)
  call void asm sideeffect "msr daifclr, #2\0Aisb", ""()
  ret void
}
; ============================================================================

define internal i32 @be32_load(ptr %p) {
entry:
  %v = load i32, ptr %p, align 1
  %sw = call i32 @llvm.bswap.i32(i32 %v)
  ret i32 %sw
}

define internal i64 @be64_load(ptr %p) {
entry:
  %v = load i64, ptr %p, align 1
  %sw = call i64 @llvm.bswap.i64(i64 %v)
  ret i64 %sw
}

declare i32 @llvm.bswap.i32(i32)
declare i64 @llvm.bswap.i64(i64)

define internal i1 @str_prefix(ptr %s, ptr %pref, i64 %len) {
entry:
  %c = call i32 @memcmp(ptr %s, ptr %pref, i64 %len) nobuiltin
  %ok = icmp eq i32 %c, 0
  ret i1 %ok
}

define internal i1 @cstr_eq(ptr %a, ptr %b) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %pa = getelementptr i8, ptr %a, i64 %i
  %pb = getelementptr i8, ptr %b, i64 %i
  %ca = load i8, ptr %pa, align 1
  %cb = load i8, ptr %pb, align 1
  %eq = icmp eq i8 %ca, %cb
  br i1 %eq, label %chk0, label %no

chk0:
  %z = icmp eq i8 %ca, 0
  br i1 %z, label %yes, label %cont

cont:
  %next = add i64 %i, 1
  br label %loop

yes:
  ret i1 true

no:
  ret i1 false
}

@.str_cpu_at      = private unnamed_addr constant [4 x i8] c"cpu@", align 1
@.str_mem_at      = private unnamed_addr constant [7 x i8] c"memory@", align 1
@.str_prop_reg    = private unnamed_addr constant [4 x i8] c"reg\00", align 1
@.str_prop_numa   = private unnamed_addr constant [13 x i8] c"numa-node-id\00", align 1

define internal void @parse_dtb(i64 %dtb_hint) {
entry:
  ; Check hint first; if not 0xd00dfeed, fall back to QEMU virt default 0x40000000
  %hint_nz = icmp ne i64 %dtb_hint, 0
  br i1 %hint_nz, label %chk_hint, label %use_default

chk_hint:
  %hp = inttoptr i64 %dtb_hint to ptr
  %hm = call i32 @be32_load(ptr %hp)
  %hok = icmp eq i32 %hm, -804389139 ; 0xd00dfeed
  br i1 %hok, label %have_dtb, label %use_default

use_default:
  %dp = inttoptr i64 1073741824 to ptr ; 0x40000000
  %dm = call i32 @be32_load(ptr %dp)
  %dok = icmp eq i32 %dm, -804389139
  br i1 %dok, label %have_dtb, label %done_fallback

have_dtb:
  %dtb = phi ptr [ %hp, %chk_hint ], [ %dp, %use_default ]
  %off_struct_p = getelementptr i8, ptr %dtb, i64 8
  %off_strings_p = getelementptr i8, ptr %dtb, i64 12
  %sz_struct_p = getelementptr i8, ptr %dtb, i64 36
  %off_struct32 = call i32 @be32_load(ptr %off_struct_p)
  %off_strings32 = call i32 @be32_load(ptr %off_strings_p)
  %sz_struct32 = call i32 @be32_load(ptr %sz_struct_p)
  %off_struct = zext i32 %off_struct32 to i64
  %off_strings = zext i32 %off_strings32 to i64
  %sz_struct = zext i32 %sz_struct32 to i64
  %end_struct = add i64 %off_struct, %sz_struct
  %str_base = getelementptr i8, ptr %dtb, i64 %off_strings

  ; State variables for current node
  ; node_kind: 0=other, 1=cpu@*, 2=memory@*
  %cpu_idx_p = alloca i64, align 8
  %max_numa_p = alloca i64, align 8
  %cur_kind_p = alloca i64, align 8
  %cur_reg0_p = alloca i64, align 8
  %cur_reg1_p = alloca i64, align 8
  %cur_numa_p = alloca i64, align 8
  %has_reg_p  = alloca i64, align 8
  store i64 0, ptr %cpu_idx_p, align 8
  store i64 0, ptr %max_numa_p, align 8
  store i64 0, ptr %cur_kind_p, align 8
  store i64 0, ptr %cur_reg0_p, align 8
  store i64 0, ptr %cur_reg1_p, align 8
  store i64 0, ptr %cur_numa_p, align 8
  store i64 0, ptr %has_reg_p, align 8
  br label %walk

walk:
  %pos = phi i64 [ %off_struct, %have_dtb ], [ %pos_next, %walk_cont ]
  %in_range = icmp ult i64 %pos, %end_struct
  br i1 %in_range, label %read_tok, label %walk_done

read_tok:
  %tokp = getelementptr i8, ptr %dtb, i64 %pos
  %tok = call i32 @be32_load(ptr %tokp)
  %pos4 = add i64 %pos, 4
  %is_begin = icmp eq i32 %tok, 1
  br i1 %is_begin, label %tok_begin, label %chk_end_node

tok_begin:
  %namep = getelementptr i8, ptr %dtb, i64 %pos4
  ; Find NUL terminator of node name
  br label %name_scan

name_scan:
  %ni = phi i64 [ 0, %tok_begin ], [ %ni2, %name_scan_cont ]
  %cur_off = add i64 %pos4, %ni
  %in_b = icmp ult i64 %cur_off, %end_struct
  br i1 %in_b, label %name_scan_cont, label %walk_done

name_scan_cont:
  %np = getelementptr i8, ptr %namep, i64 %ni
  %nc = load i8, ptr %np, align 1
  %ni2 = add i64 %ni, 1
  %nz = icmp eq i8 %nc, 0
  br i1 %nz, label %name_done, label %name_scan

name_done:
  %raw_after = add i64 %pos4, %ni2
  %pad_a = add i64 %raw_after, 3
  %after_name = and i64 %pad_a, -4
  ; Classify node name: cpu@ or memory@
  %is_cpu = call i1 @str_prefix(ptr %namep, ptr @.str_cpu_at, i64 4)
  %is_mem = call i1 @str_prefix(ptr %namep, ptr @.str_mem_at, i64 7)
  %k1 = select i1 %is_cpu, i64 1, i64 0
  %k2 = select i1 %is_mem, i64 2, i64 %k1
  store i64 %k2, ptr %cur_kind_p, align 8
  store i64 0, ptr %cur_reg0_p, align 8
  store i64 0, ptr %cur_reg1_p, align 8
  store i64 0, ptr %cur_numa_p, align 8
  store i64 0, ptr %has_reg_p, align 8
  br label %walk_cont

chk_end_node:
  %is_end_node = icmp eq i32 %tok, 2
  br i1 %is_end_node, label %tok_end_node, label %chk_prop

tok_end_node:
  %ck = load i64, ptr %cur_kind_p, align 8
  %hr = load i64, ptr %has_reg_p, align 8
  %ok_commit = icmp ne i64 %hr, 0
  br i1 %ok_commit, label %commit_node, label %reset_node

commit_node:
  %cn = load i64, ptr %cur_numa_p, align 8
  %mn = load i64, ptr %max_numa_p, align 8
  %gt_mn = icmp sgt i64 %cn, %mn
  %mn2 = select i1 %gt_mn, i64 %cn, i64 %mn
  store i64 %mn2, ptr %max_numa_p, align 8

  %is_kcpu = icmp eq i64 %ck, 1
  br i1 %is_kcpu, label %commit_cpu, label %chk_kmem

commit_cpu:
  %ci = load i64, ptr %cpu_idx_p, align 8
  %ci_ok = icmp slt i64 %ci, 64
  br i1 %ci_ok, label %do_commit_cpu, label %reset_node

do_commit_cpu:
  %mpidr = load i64, ptr %cur_reg0_p, align 8
  %mp = getelementptr [64 x i64], ptr @g_cpu_mpidr, i64 0, i64 %ci
  %np2 = getelementptr [64 x i64], ptr @g_cpu_numa, i64 0, i64 %ci
  store i64 %mpidr, ptr %mp, align 8
  store i64 %cn, ptr %np2, align 8
  %ci2 = add i64 %ci, 1
  store i64 %ci2, ptr %cpu_idx_p, align 8
  br label %reset_node

chk_kmem:
  %is_kmem = icmp eq i64 %ck, 2
  br i1 %is_kmem, label %commit_mem, label %reset_node

commit_mem:
  %cn_ok = icmp slt i64 %cn, 8
  br i1 %cn_ok, label %do_commit_mem, label %reset_node

do_commit_mem:
  %mbase = load i64, ptr %cur_reg0_p, align 8
  %msize = load i64, ptr %cur_reg1_p, align 8
  %mend = add i64 %mbase, %msize
  %cslot = getelementptr [8 x i64], ptr @g_numa_cur, i64 0, i64 %cn
  %eslot = getelementptr [8 x i64], ptr @g_numa_end, i64 0, i64 %cn
  store i64 %mbase, ptr %cslot, align 8
  store i64 %mend, ptr %eslot, align 8
  br label %reset_node

reset_node:
  store i64 0, ptr %cur_kind_p, align 8
  store i64 0, ptr %has_reg_p, align 8
  br label %walk_cont

chk_prop:
  %is_prop = icmp eq i32 %tok, 3
  br i1 %is_prop, label %tok_prop, label %chk_nop

tok_prop:
  %val_off = add i64 %pos4, 8
  %hdr_ok = icmp ule i64 %val_off, %end_struct
  br i1 %hdr_ok, label %tok_prop_hdr, label %walk_done

tok_prop_hdr:
  %plenp = getelementptr i8, ptr %dtb, i64 %pos4
  %noffp = getelementptr i8, ptr %dtb, i64 %pos4
  %noffp2 = getelementptr i8, ptr %noffp, i64 4
  %plen32 = call i32 @be32_load(ptr %plenp)
  %noff32 = call i32 @be32_load(ptr %noffp2)
  %plen = zext i32 %plen32 to i64
  %noff = zext i32 %noff32 to i64
  %val_end_raw = add i64 %val_off, %plen
  %val_ok1 = icmp ule i64 %val_end_raw, %end_struct
  %val_ok2 = icmp uge i64 %val_end_raw, %val_off
  %val_ok = and i1 %val_ok1, %val_ok2
  br i1 %val_ok, label %tok_prop_body, label %walk_done

tok_prop_body:
  %val_end_p = add i64 %val_end_raw, 3
  %after_prop = and i64 %val_end_p, -4

  %pck = load i64, ptr %cur_kind_p, align 8
  %interesting = icmp ne i64 %pck, 0
  br i1 %interesting, label %inspect_prop, label %walk_cont

inspect_prop:
  %pname = getelementptr i8, ptr %str_base, i64 %noff
  %pval = getelementptr i8, ptr %dtb, i64 %val_off
  %is_reg = call i1 @cstr_eq(ptr %pname, ptr @.str_prop_reg)
  br i1 %is_reg, label %read_reg, label %chk_numa_prop

read_reg:
  %is_16 = icmp eq i64 %plen, 16
  br i1 %is_16, label %reg_16, label %reg_chk4

reg_16:
  %r0 = call i64 @be64_load(ptr %pval)
  %pval8 = getelementptr i8, ptr %pval, i64 8
  %r1 = call i64 @be64_load(ptr %pval8)
  store i64 %r0, ptr %cur_reg0_p, align 8
  store i64 %r1, ptr %cur_reg1_p, align 8
  store i64 1, ptr %has_reg_p, align 8
  br label %walk_cont

reg_chk4:
  %is_4 = icmp eq i64 %plen, 4
  br i1 %is_4, label %reg_4, label %reg_chk8

reg_4:
  %r0_32 = call i32 @be32_load(ptr %pval)
  %r0_64 = zext i32 %r0_32 to i64
  store i64 %r0_64, ptr %cur_reg0_p, align 8
  store i64 1, ptr %has_reg_p, align 8
  br label %walk_cont

reg_chk8:
  %is_8 = icmp eq i64 %plen, 8
  br i1 %is_8, label %reg_8, label %walk_cont

reg_8:
  %r0_8 = call i64 @be64_load(ptr %pval)
  store i64 %r0_8, ptr %cur_reg0_p, align 8
  store i64 1, ptr %has_reg_p, align 8
  br label %walk_cont

chk_numa_prop:
  %is_numa_p = call i1 @cstr_eq(ptr %pname, ptr @.str_prop_numa)
  %len4 = icmp eq i64 %plen, 4
  %do_numa = and i1 %is_numa_p, %len4
  br i1 %do_numa, label %read_numa, label %walk_cont

read_numa:
  %nid32 = call i32 @be32_load(ptr %pval)
  %nid = zext i32 %nid32 to i64
  store i64 %nid, ptr %cur_numa_p, align 8
  br label %walk_cont

chk_nop:
  %is_nop = icmp eq i32 %tok, 4
  br i1 %is_nop, label %walk_cont, label %walk_done

walk_cont:
  %pos_next = phi i64 [ %after_name, %name_done ], [ %pos4, %reset_node ], [ %after_prop, %tok_prop_body ], [ %after_prop, %reg_16 ], [ %after_prop, %reg_4 ], [ %after_prop, %reg_8 ], [ %after_prop, %reg_chk8 ], [ %after_prop, %chk_numa_prop ], [ %after_prop, %read_numa ], [ %pos4, %chk_nop ]
  br label %walk

walk_done:
  %found_cpus = load i64, ptr %cpu_idx_p, align 8
  %has_cpus = icmp sgt i64 %found_cpus, 0
  %final_cpus = select i1 %has_cpus, i64 %found_cpus, i64 1
  store i64 %final_cpus, ptr @g_cpu_count, align 8

  %mn_final = load i64, ptr %max_numa_p, align 8
  %fn_raw = add i64 %mn_final, 1
  %fn_gt8 = icmp sgt i64 %fn_raw, 8
  %final_numa = select i1 %fn_gt8, i64 8, i64 %fn_raw
  store i64 %final_numa, ptr @g_numa_count, align 8
  br label %clamp_mem0

done_fallback:
  ; Fallback: 1 CPU, 1 NUMA node, 256MB RAM starting after kernel
  store i64 1, ptr @g_cpu_count, align 8
  store i64 1, ptr @g_numa_count, align 8
  store i64 1073741824, ptr @g_numa_cur, align 8 ; 0x40000000
  store i64 1342177280, ptr @g_numa_end, align 8 ; 0x50000000
  br label %clamp_mem0

clamp_mem0:
  ; Ensure node 0 allocator starts after __kernel_end (page-aligned)
  %kend = ptrtoint ptr @__kernel_end to i64
  %kend_a = add i64 %kend, 4095
  %kend_pg = and i64 %kend_a, -4096
  %n0_cur = load i64, ptr @g_numa_cur, align 8
  %n0_low = icmp ult i64 %n0_cur, %kend_pg
  %n0_new = select i1 %n0_low, i64 %kend_pg, i64 %n0_cur
  store i64 %n0_new, ptr @g_numa_cur, align 8
  ; If node 0 end was never set, give it up to 0x50000000
  %n0_end = load i64, ptr @g_numa_end, align 8
  %n0_noend = icmp ule i64 %n0_end, %n0_new
  %n0_end2 = select i1 %n0_noend, i64 1342177280, i64 %n0_end
  store i64 %n0_end2, ptr @g_numa_end, align 8
  ret void
}

; ============================================================================
; 7. Unikernel Main Entry (called from _start)
; ============================================================================

define void @unikernel_arm64_main(i64 %dtb) {
entry:
  call void @arm64_gic_timer_init_cpu(i1 true)
  call void @parse_dtb(i64 %dtb)
  %buf_p = alloca ptr, align 8
  %len_p = alloca i64, align 8
  %brc = call i64 @hal_load_beam_bundle(ptr %buf_p, ptr %len_p)
  %buf = load ptr, ptr %buf_p, align 8
  %len = load i64, ptr %len_p, align 8
  %rc = call i64 @xbeam_boot(ptr %buf, i64 %len, i64 0, i64 0, i64 0)
  call void @hal_halt(i64 %rc)
  ret void
}
