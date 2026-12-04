; ============================================================================
; xbeam Platform HAL — Bare-Metal x86_64 Unikernel (QEMU q35 PVH)
; Pure LLVM IR (LLVM 23 opaque pointers)
; ============================================================================

target triple = "x86_64-unknown-none-elf"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-f80:128-n8:16:32:64-S128"

; ----------------------------------------------------------------------------
; External symbols from linker.ld, pack_bundle.py, and xbeam runtime
; ----------------------------------------------------------------------------
@__kernel_end        = external global i8
@_xbeam_bundle_start = external global [0 x i8]
@xbeam_bundle_size   = external constant i64

declare i64 @xbeam_boot(ptr, i64, i64, i64, i64)

; ----------------------------------------------------------------------------
; PVH ELF Note (XEN_ELFNOTE_PHYS32_ENTRY = 18) for direct QEMU -kernel boot
; ----------------------------------------------------------------------------
module asm ".section .note.Xen, \22a\22, @note"
module asm ".align 4"
module asm ".long 4"
module asm ".long 4"
module asm ".long 18"
module asm ".asciz \22Xen\22"
module asm ".align 4"
module asm ".long _start32"
module asm ".align 4"

; ----------------------------------------------------------------------------
; 32-bit -> 64-bit Long Mode Boot + 16-bit AP SMP Trampoline
; ----------------------------------------------------------------------------
module asm ".section .text.boot, \22ax\22"
module asm ".code32"
module asm ".globl _start32"
module asm "_start32:"
module asm "  cli"
module asm "  cld"
module asm "  movl %ebx, %esi"               ; Save hvm_start_info ptr in esi

; Zero .bss (__bss_start .. __bss_end)
module asm "  movl $__bss_start, %edi"
module asm "  movl $__bss_end, %ecx"
module asm "  subl %edi, %ecx"
module asm "  xorl %eax, %eax"
module asm "  rep stosb"

; Build 4GB 2MB-page identity-mapped 4-level page tables (all RWX, NX=0)
module asm "  movl $boot_pdpt, %eax"
module asm "  orl  $0x03, %eax"              ; P | RW
module asm "  movl %eax, boot_pml4"
module asm "  movl $0, boot_pml4+4"

module asm "  movl $boot_pd0, %eax"
module asm "  orl  $0x03, %eax"
module asm "  movl %eax, boot_pdpt"
module asm "  addl $4096, %eax"
module asm "  movl %eax, boot_pdpt+8"
module asm "  addl $4096, %eax"
module asm "  movl %eax, boot_pdpt+16"
module asm "  addl $4096, %eax"
module asm "  movl %eax, boot_pdpt+24"

module asm "  movl $boot_pd0, %edi"
module asm "  movl $0x83, %eax"              ; P | RW | PS (2MB)
module asm "  movl $2048, %ecx"
module asm "1:"
module asm "  movl %eax, (%edi)"
module asm "  movl $0, 4(%edi)"
module asm "  addl $0x200000, %eax"
module asm "  addl $8, %edi"
module asm "  decl %ecx"
module asm "  jnz  1b"

; Enable PAE (CR4.PAE=bit5) + OSFXSR (bit9) + OSXMMEXCPT (bit10)
module asm "  movl %cr4, %eax"
module asm "  orl  $0x620, %eax"
module asm "  movl %eax, %cr4"

; Load CR3 = boot_pml4
module asm "  movl $boot_pml4, %eax"
module asm "  movl %eax, %cr3"

; Enable Long Mode (EFER.LME = bit8)
module asm "  movl $0xC0000080, %ecx"
module asm "  rdmsr"
module asm "  orl  $0x100, %eax"
module asm "  wrmsr"

; Enable Paging + Protected Mode + MP, clear EM
module asm "  movl %cr0, %eax"
module asm "  orl  $0x80000003, %eax"
module asm "  andl $0xFFFFFFFB, %eax"
module asm "  movl %eax, %cr0"

; Load 64-bit GDT and far jump to _start64
module asm "  lgdt boot_gdtr"
module asm "  ljmp $0x08, $_start64"

module asm ".code64"
module asm ".globl _start64"
module asm "_start64:"
module asm "  movw $0x10, %ax"
module asm "  movw %ax, %ds"
module asm "  movw %ax, %es"
module asm "  movw %ax, %ss"
module asm "  movw %ax, %fs"
module asm "  movw %ax, %gs"
module asm "  leaq __boot_stack_top(%rip), %rsp"
module asm "  movq %rsi, %rdi"               ; arg0 = hvm_start_info ptr
module asm "  call unikernel_x86_64_main"
; Fallback QEMU q35 ACPI S5 poweroff
module asm "  movw $0x604, %dx"
module asm "  movw $0x2000, %ax"
module asm "  outw %ax, %dx"
module asm "2: cli"
module asm "  hlt"
module asm "  jmp 2b"

; ----------------------------------------------------------------------------
; AP (Secondary CPU) 16-bit Real-Mode Trampoline (copied to 0x8000)
; ----------------------------------------------------------------------------
module asm ".globl ap_trampoline_start"
module asm ".globl ap_trampoline_end"
module asm "ap_trampoline_start:"
module asm ".code16"
module asm "  cli"
module asm "  xorw %ax, %ax"
module asm "  movw %ax, %ds"
module asm "  movw %ax, %es"
module asm "  movw %ax, %ss"
module asm "  lgdtl (0x8000 + ap_gdtr - ap_trampoline_start)"
module asm "  movl %cr0, %eax"
module asm "  orl  $1, %eax"
module asm "  movl %eax, %cr0"
module asm "  .byte 0x66, 0xEA"
module asm "  .long _ap_start32"
module asm "  .word 0x08"
module asm ".align 8"
module asm "ap_gdt:"
module asm "  .quad 0"
module asm "  .quad 0x00CF9A000000FFFF"      ; 0x08: 32-bit flat code
module asm "  .quad 0x00CF92000000FFFF"      ; 0x10: 32-bit flat data
module asm "ap_gdtr:"
module asm "  .word (ap_gdtr - ap_gdt - 1)"
module asm "  .long (0x8000 + ap_gdt - ap_trampoline_start)"
module asm "ap_trampoline_end:"

module asm ".code32"
module asm ".globl _ap_start32"
module asm "_ap_start32:"
module asm "  movw $0x10, %ax"
module asm "  movw %ax, %ds"
module asm "  movw %ax, %es"
module asm "  movw %ax, %ss"
module asm "  movl %cr4, %eax"
module asm "  orl  $0x620, %eax"
module asm "  movl %eax, %cr4"
module asm "  movl $boot_pml4, %eax"
module asm "  movl %eax, %cr3"
module asm "  movl $0xC0000080, %ecx"
module asm "  rdmsr"
module asm "  orl  $0x100, %eax"
module asm "  wrmsr"
module asm "  movl %cr0, %eax"
module asm "  orl  $0x80000003, %eax"
module asm "  andl $0xFFFFFFFB, %eax"
module asm "  movl %eax, %cr0"
module asm "  lgdt boot_gdtr"
module asm "  ljmp $0x08, $_ap_start64"

module asm ".code64"
module asm ".globl _ap_start64"
module asm "_ap_start64:"
module asm "  movw $0x10, %ax"
module asm "  movw %ax, %ds"
module asm "  movw %ax, %es"
module asm "  movw %ax, %ss"
module asm "  movw %ax, %fs"
module asm "  movw %ax, %gs"
module asm "  movq g_ap_boot_cpu_id(%rip), %rdi"
module asm "  leaq g_ap_stack(%rip), %rax"
module asm "  movq (%rax,%rdi,8), %rsp"
module asm "  movq $1, g_ap_started(%rip)"
module asm "  call x86_secondary_entry"
module asm "3: cli"
module asm "  hlt"
module asm "  jmp 3b"

; 64-bit GDT & IDT
module asm ".align 16"
module asm "boot_gdt:"
module asm "  .quad 0"
module asm "  .quad 0x00AF9A000000FFFF"      ; 0x08: 64-bit code
module asm "  .quad 0x00CF92000000FFFF"      ; 0x10: 64-bit data
module asm "boot_gdtr:"
module asm "  .word (boot_gdtr - boot_gdt - 1)"
module asm "  .quad boot_gdt"
module asm ".align 16"
module asm ".globl boot_idtr"
module asm "boot_idtr:"
module asm "  .word 4095"
module asm "  .quad boot_idt"

; LAPIC Timer ISR (vector 0x20): acknowledge EOI and iretq
module asm ".globl lapic_timer_isr"
module asm "lapic_timer_isr:"
module asm "  pushq %rax"
module asm "  movl  $0xFEE000B0, %eax"
module asm "  movl  $0, (%rax)"
module asm "  popq  %rax"
module asm "  iretq"

; Spurious IRQ ISR (vector 0xFF): iretq
module asm ".globl lapic_spurious_isr"
module asm "lapic_spurious_isr:"
module asm "  iretq"

; Identity page tables & 64-bit IDT in .bss.boot_pt
module asm ".section .bss.boot_pt, \22aw\22, @nobits"
module asm ".align 4096"
module asm "boot_pml4: .skip 4096"
module asm "boot_pdpt: .skip 4096"
module asm "boot_pd0:  .skip 16384"
module asm ".globl boot_idt"
module asm "boot_idt:  .skip 4096"

; ----------------------------------------------------------------------------
; Unikernel Global State
; ----------------------------------------------------------------------------
@ap_trampoline_start = external global i8
@ap_trampoline_end   = external global i8
@boot_idt            = external global [4096 x i8]
@boot_idtr           = external global [10 x i8]
declare void @lapic_timer_isr()
declare void @lapic_spurious_isr()

@g_uart_lock         = internal global i64 0, align 8
@g_cpu_count         = internal global i64 1, align 8
@g_numa_count        = internal global i64 1, align 8
@g_cpu_apicid        = internal global [64 x i64] zeroinitializer, align 8
@g_cpu_numa          = internal global [64 x i64] zeroinitializer, align 8
@g_apicid_to_numa    = internal global [256 x i64] zeroinitializer, align 8

; Per-NUMA-node bump allocator state (up to 8 NUMA nodes)
@g_numa_cur          = internal global [8 x i64] zeroinitializer, align 8
@g_numa_end          = internal global [8 x i64] zeroinitializer, align 8
@g_numa_lock         = internal global [8 x i64] zeroinitializer, align 8

; AP bringup tables (external linkage so asm can read them)
@g_ap_stack          = global [64 x i64] zeroinitializer, align 8
@g_ap_boot_cpu_id    = global i64 0, align 8
@g_ap_started        = global i64 0, align 8
@g_ap_tramp_copied   = internal global i64 0, align 8
@g_ap_entry          = internal global [64 x ptr] zeroinitializer, align 8
@g_ap_arg            = internal global [64 x ptr] zeroinitializer, align 8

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
; 2. Port I/O, Spinlock & COM1 Serial (0x3F8)
; ============================================================================

define internal void @outb(i16 %port, i8 %val) {
entry:
  call void asm sideeffect "outb $0, $1", "{al},{dx}"(i8 %val, i16 %port)
  ret void
}

define internal i8 @inb(i16 %port) {
entry:
  %v = call i8 asm sideeffect "inb $1, $0", "={al},{dx}"(i16 %port)
  ret i8 %v
}

define internal void @outw(i16 %port, i16 %val) {
entry:
  call void asm sideeffect "outw $0, $1", "{ax},{dx}"(i16 %val, i16 %port)
  ret void
}

define internal void @spin_lock(ptr %lock_ptr) {
entry:
  br label %try

try:
  %res = cmpxchg ptr %lock_ptr, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %res, 1
  br i1 %ok, label %acquired, label %spin

spin:
  call void asm sideeffect "pause", ""()
  br label %try

acquired:
  ret void
}

define internal void @spin_unlock(ptr %lock_ptr) {
entry:
  store atomic i64 0, ptr %lock_ptr release, align 8
  ret void
}

define internal void @com1_init() {
entry:
  call void @outb(i16 1017, i8 0)    ; IER = 0 (disable interrupts)
  call void @outb(i16 1019, i8 -128) ; LCR = 0x80 (DLAB on)
  call void @outb(i16 1016, i8 1)    ; DLL = 1 (115200 baud)
  call void @outb(i16 1017, i8 0)    ; DLM = 0
  call void @outb(i16 1019, i8 3)    ; LCR = 0x03 (8N1)
  call void @outb(i16 1018, i8 -57)  ; FCR = 0xC7 (enable & clear FIFO)
  call void @outb(i16 1020, i8 11)   ; MCR = 0x0B (DTR/RTS/OUT2)
  ret void
}

define internal void @com1_putc_raw(i8 %ch) {
entry:
  br label %wait

wait:
  %lsr = call i8 @inb(i16 1021)      ; 0x3FD (LSR)
  %thre = and i8 %lsr, 32
  %ready = icmp ne i8 %thre, 0
  br i1 %ready, label %send, label %wait

send:
  call void @outb(i16 1016, i8 %ch)  ; 0x3F8 (THR)
  ret void
}

define void @hal_putc(i8 %ch) {
entry:
  call void @spin_lock(ptr @g_uart_lock)
  call void @com1_putc_raw(i8 %ch)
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
  call void @com1_putc_raw(i8 %c)
  %next = add i64 %i, 1
  br label %loop

done:
  call void @spin_unlock(ptr @g_uart_lock)
  ret i64 %len
}

; ============================================================================
; 3. NUMA-Aware Page Allocator & JIT Memory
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
  ret void
}

define ptr @hal_alloc_jit_pages(i64 %num_pages) {
entry:
  ; Identity-mapped 2MB pages have P|RW|PS (NX=0), so RAM is RWX
  %p = call ptr @hal_alloc_pages(i64 %num_pages, i64 0)
  ret ptr %p
}

define void @hal_jit_write_protect(i64 %enable) {
entry:
  call void asm sideeffect "mfence", ""()
  ret void
}

define void @hal_icache_invalidate(ptr %addr, i64 %len) {
entry:
  ; x86_64 has coherent I-cache; mfence serializes stores before jump
  call void asm sideeffect "mfence", ""()
  ret void
}

; ============================================================================
; 4. Monotonic Clock (RDTSC)
; ============================================================================

define i64 @hal_time_ns() {
entry:
  %pair = call { i32, i32 } asm sideeffect "rdtsc", "={ax},={dx}"()
  %lo32 = extractvalue { i32, i32 } %pair, 0
  %hi32 = extractvalue { i32, i32 } %pair, 1
  %lo = zext i32 %lo32 to i64
  %hi = zext i32 %hi32 to i64
  %hi_sh = shl i64 %hi, 32
  %tsc = or i64 %hi_sh, %lo
  ret i64 %tsc
}

; ============================================================================
; 5. SMP / NUMA Topology & LAPIC INIT/SIPI Secondary CPU Bringup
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

define void @x86_secondary_entry(i64 %cpu_id) {
entry:
  call void @x86_load_idt_and_timer(i1 false)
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

define internal void @lapic_delay(i64 %iters) {
entry:
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %more = icmp slt i64 %i, %iters
  br i1 %more, label %body, label %done

body:
  call void asm sideeffect "pause", ""()
  %next = add i64 %i, 1
  br label %loop

done:
  ret void
}

define i64 @hal_spawn_cpu_thread(i64 %cpu_id, ptr %entry_fn, ptr %arg) {
entry:
  %bad1 = icmp sle i64 %cpu_id, 0
  %bad2 = icmp sge i64 %cpu_id, 64
  %oob = or i1 %bad1, %bad2
  br i1 %oob, label %fail, label %chk_tramp

chk_tramp:
  %copied = load i64, ptr @g_ap_tramp_copied, align 8
  %is_copied = icmp ne i64 %copied, 0
  br i1 %is_copied, label %alloc_stk, label %copy_tramp

copy_tramp:
  %tstart = ptrtoint ptr @ap_trampoline_start to i64
  %tend = ptrtoint ptr @ap_trampoline_end to i64
  %tlen = sub i64 %tend, %tstart
  %dst_8000 = inttoptr i64 32768 to ptr ; 0x8000
  %mc = call ptr @memcpy(ptr %dst_8000, ptr @ap_trampoline_start, i64 %tlen) nobuiltin
  store i64 1, ptr @g_ap_tramp_copied, align 8
  br label %alloc_stk

alloc_stk:
  %node = call i64 @hal_cpu_to_numa(i64 %cpu_id)
  %stk = call ptr @hal_alloc_pages(i64 16, i64 %node) ; 64KB stack on local NUMA node
  %stk_null = icmp eq ptr %stk, null
  br i1 %stk_null, label %fail, label %send_ipi

send_ipi:
  %stk_base = ptrtoint ptr %stk to i64
  %stk_top = add i64 %stk_base, 65536
  %sp_slot = getelementptr [64 x i64], ptr @g_ap_stack, i64 0, i64 %cpu_id
  %ep_slot = getelementptr [64 x ptr], ptr @g_ap_entry, i64 0, i64 %cpu_id
  %ap_slot = getelementptr [64 x ptr], ptr @g_ap_arg, i64 0, i64 %cpu_id
  store i64 %stk_top, ptr %sp_slot, align 8
  store ptr %entry_fn, ptr %ep_slot, align 8
  store ptr %arg, ptr %ap_slot, align 8
  store atomic i64 %cpu_id, ptr @g_ap_boot_cpu_id release, align 8
  store atomic i64 0, ptr @g_ap_started release, align 8
  call void asm sideeffect "mfence", ""()

  ; Read APIC ID for this cpu_id
  %aidp = getelementptr [64 x i64], ptr @g_cpu_apicid, i64 0, i64 %cpu_id
  %aid64 = load i64, ptr %aidp, align 8
  %aid32 = trunc i64 %aid64 to i32
  %icr_hi_val = shl i32 %aid32, 24

  %icr_hi = inttoptr i64 4276093712 to ptr ; 0xFEE00310
  %icr_lo = inttoptr i64 4276093696 to ptr ; 0xFEE00300

  ; Enable LAPIC SVR (0xFEE000F0) bit 8 (0x1FF)
  %svr = inttoptr i64 4276093168 to ptr ; 0xFEE000F0
  %svr_v = load volatile i32, ptr %svr, align 4
  %svr_en = or i32 %svr_v, 511
  store volatile i32 %svr_en, ptr %svr, align 4

  ; Send INIT IPI (0x00004500)
  store volatile i32 %icr_hi_val, ptr %icr_hi, align 4
  store volatile i32 17664, ptr %icr_lo, align 4
  call void @lapic_delay(i64 50000)

  ; Send SIPI #1 (vector 0x08 -> 0x8000; 0x00004608 = 17928)
  store volatile i32 %icr_hi_val, ptr %icr_hi, align 4
  store volatile i32 17928, ptr %icr_lo, align 4
  br label %wait_ap

wait_ap:
  %wi = phi i64 [ 0, %send_ipi ], [ %wi_next, %wait_spin ]
  %st = load atomic i64, ptr @g_ap_started acquire, align 8
  %up = icmp ne i64 %st, 0
  br i1 %up, label %ok, label %wait_chk

wait_chk:
  %timeout = icmp sgt i64 %wi, 2000000
  br i1 %timeout, label %fail, label %wait_spin

wait_spin:
  call void asm sideeffect "pause", ""()
  %wi_next = add i64 %wi, 1
  br label %wait_ap

ok:
  ret i64 0

fail:
  ret i64 -1
}

define void @hal_yield() {
entry:
  call void asm sideeffect "hlt", ""()
  ret void
}

define void @hal_halt(i64 %exit_code) {
entry:
  ; QEMU q35 ACPI PM1a_CNT S5 poweroff (port 0x604, value 0x2000)
  call void @outw(i16 1540, i16 8192)
  br label %hang

hang:
  call void asm sideeffect "cli\0Ahlt", ""()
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

; Unikernel CSPRNG (xorshift128+ seeded from RDTSC + spinlock)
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
  %tsc = call i64 @hal_time_ns()
  %s0_init = load i64, ptr @g_rng_s0, align 8
  %s1_init = load i64, ptr @g_rng_s1, align 8
  %s0_mix = xor i64 %s0_init, %tsc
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

; Non-blocking COM1 UART RX (0x3FD LSR bit 0 = DR, 0x3F8 RBR)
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
  %lsr = call i8 @inb(i16 1021) ; 0x3FD COM1 LSR
  %dr = and i8 %lsr, 1          ; bit 0 = Data Ready
  %ready = icmp ne i8 %dr, 0
  br i1 %ready, label %got_byte, label %done

got_byte:
  %ch = call i8 @inb(i16 1016)  ; 0x3F8 COM1 RBR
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

; Install a 64-bit IDT Interrupt Gate (selector 0x08, type_attr 0x8E)
define internal void @x86_set_idt_gate(i64 %vec, ptr %handler) {
entry:
  %addr = ptrtoint ptr %handler to i64
  %off = shl i64 %vec, 4
  %ent = getelementptr [4096 x i8], ptr @boot_idt, i64 0, i64 %off
  %lo16 = trunc i64 %addr to i16
  %mid_sh = lshr i64 %addr, 16
  %mid16 = trunc i64 %mid_sh to i16
  %hi_sh = lshr i64 %addr, 32
  %hi32 = trunc i64 %hi_sh to i32
  store i16 %lo16, ptr %ent, align 1
  %p_sel = getelementptr i8, ptr %ent, i64 2
  store i16 8, ptr %p_sel, align 1       ; 64-bit code segment 0x08
  %p_ist = getelementptr i8, ptr %ent, i64 4
  store i8 0, ptr %p_ist, align 1        ; IST = 0
  %p_attr = getelementptr i8, ptr %ent, i64 5
  store i8 -114, ptr %p_attr, align 1    ; 0x8E (Present | DPL0 | 64-bit Interrupt Gate)
  %p_mid = getelementptr i8, ptr %ent, i64 6
  store i16 %mid16, ptr %p_mid, align 1
  %p_hi = getelementptr i8, ptr %ent, i64 8
  store i32 %hi32, ptr %p_hi, align 1
  %p_res = getelementptr i8, ptr %ent, i64 12
  store i32 0, ptr %p_res, align 1
  ret void
}

; Initialize IDT + LAPIC Timer (periodic vector 0x20, unmasked) + unmask IRQs (sti)
define internal void @x86_load_idt_and_timer(i1 %is_bsp) {
entry:
  br i1 %is_bsp, label %init_bsp, label %init_cpu

init_bsp:
  ; Mask legacy 8259 PICs (ports 0x21 and 0xA1) so only LAPIC IRQs fire
  call void @outb(i16 33, i8 -1)
  call void @outb(i16 161, i8 -1)
  ; Populate IDT gates: 0x20 = LAPIC timer, 0xFF = spurious
  call void @x86_set_idt_gate(i64 32, ptr @lapic_timer_isr)
  call void @x86_set_idt_gate(i64 255, ptr @lapic_spurious_isr)
  br label %init_cpu

init_cpu:
  ; Load 64-bit IDTR on this CPU
  call void asm sideeffect "lidt ($0)", "r"(ptr @boot_idtr)
  ; Software-enable LAPIC (SVR 0xFEE000F0 = 0x1FF)
  %svr_r = inttoptr i64 4276093168 to ptr ; 0xFEE000F0 (LAPIC SVR)
  store volatile i32 511, ptr %svr_r, align 4
  ; Configure periodic LAPIC timer (vector 0x20, unmasked)
  %div_r = inttoptr i64 4276093920 to ptr ; 0xFEE003E0 (LAPIC Timer Divide)
  %lvt_r = inttoptr i64 4276093728 to ptr ; 0xFEE00320 (LVT Timer)
  %ini_r = inttoptr i64 4276093824 to ptr ; 0xFEE00380 (Initial Count)
  store volatile i32 3, ptr %div_r, align 4        ; divide by 16
  store volatile i32 131104, ptr %lvt_r, align 4   ; periodic (0x20000) | vec 0x20
  store volatile i32 100000, ptr %ini_r, align 4   ; ~1ms periodic tick
  ; Unmask CPU interrupts so hlt wakes on LAPIC timer IRQ
  call void asm sideeffect "sti", ""()
  ret void
}
; ============================================================================

define internal void @parse_madt(ptr %tbl) {
entry:
  %lenp = getelementptr i8, ptr %tbl, i64 4
  %len32 = load i32, ptr %lenp, align 1
  %len = zext i32 %len32 to i64
  %cpu_cnt = alloca i64, align 8
  store i64 0, ptr %cpu_cnt, align 8
  br label %loop

loop:
  %off = phi i64 [ 44, %entry ], [ %off_next, %cont ]
  %off_p2 = add i64 %off, 2
  %ok = icmp ule i64 %off_p2, %len
  br i1 %ok, label %body, label %done

body:
  %ep = getelementptr i8, ptr %tbl, i64 %off
  %etype = load i8, ptr %ep, align 1
  %elenp = getelementptr i8, ptr %ep, i64 1
  %elen8 = load i8, ptr %elenp, align 1
  %elen = zext i8 %elen8 to i64
  %off_end = add i64 %off, %elen
  %bad_len1 = icmp ult i64 %elen, 2
  %bad_len2 = icmp ugt i64 %off_end, %len
  %bad_len = or i1 %bad_len1, %bad_len2
  br i1 %bad_len, label %done, label %chk_type

chk_type:
  %is_lapic = icmp eq i8 %etype, 0
  %len_ok = icmp uge i64 %elen, 8
  %do_lapic = and i1 %is_lapic, %len_ok
  br i1 %do_lapic, label %lapic_entry, label %cont

lapic_entry:
  %flagsp = getelementptr i8, ptr %ep, i64 4
  %flags = load i32, ptr %flagsp, align 1
  %en = and i32 %flags, 1
  %is_en = icmp ne i32 %en, 0
  br i1 %is_en, label %add_cpu, label %cont

add_cpu:
  %c = load i64, ptr %cpu_cnt, align 8
  %room = icmp slt i64 %c, 64
  br i1 %room, label %store_cpu, label %cont

store_cpu:
  %aidp = getelementptr i8, ptr %ep, i64 3
  %aid8 = load i8, ptr %aidp, align 1
  %aid = zext i8 %aid8 to i64
  %slot = getelementptr [64 x i64], ptr @g_cpu_apicid, i64 0, i64 %c
  store i64 %aid, ptr %slot, align 8
  %c2 = add i64 %c, 1
  store i64 %c2, ptr %cpu_cnt, align 8
  br label %cont

cont:
  %off_next = add i64 %off, %elen
  br label %loop

done:
  %fc = load i64, ptr %cpu_cnt, align 8
  %has = icmp sgt i64 %fc, 0
  br i1 %has, label %set_cnt, label %ret_done

set_cnt:
  store i64 %fc, ptr @g_cpu_count, align 8
  br label %ret_done

ret_done:
  ret void
}

define internal void @parse_srat(ptr %tbl) {
entry:
  %lenp = getelementptr i8, ptr %tbl, i64 4
  %len32 = load i32, ptr %lenp, align 1
  %len = zext i32 %len32 to i64
  %max_node = alloca i64, align 8
  store i64 0, ptr %max_node, align 8
  br label %loop

loop:
  %off = phi i64 [ 48, %entry ], [ %off_next, %cont ]
  %off_p2 = add i64 %off, 2
  %ok = icmp ule i64 %off_p2, %len
  br i1 %ok, label %body, label %done

body:
  %ep = getelementptr i8, ptr %tbl, i64 %off
  %etype = load i8, ptr %ep, align 1
  %elenp = getelementptr i8, ptr %ep, i64 1
  %elen8 = load i8, ptr %elenp, align 1
  %elen = zext i8 %elen8 to i64
  %off_end = add i64 %off, %elen
  %bad_len1 = icmp ult i64 %elen, 2
  %bad_len2 = icmp ugt i64 %off_end, %len
  %bad_len = or i1 %bad_len1, %bad_len2
  br i1 %bad_len, label %done, label %chk_t0

chk_t0:
  ; Type 0: Processor Local APIC Affinity (len >= 16)
  %is_t0 = icmp eq i8 %etype, 0
  %t0_len = icmp uge i64 %elen, 16
  %do_t0 = and i1 %is_t0, %t0_len
  br i1 %do_t0, label %srat_cpu, label %chk_t1

srat_cpu:
  %f0p = getelementptr i8, ptr %ep, i64 4
  %f0 = load i32, ptr %f0p, align 1
  %en0 = and i32 %f0, 1
  %ok0 = icmp ne i32 %en0, 0
  br i1 %ok0, label %do_srat_cpu, label %cont

do_srat_cpu:
  %prox0p = getelementptr i8, ptr %ep, i64 2
  %aid0p = getelementptr i8, ptr %ep, i64 3
  %prox0_8 = load i8, ptr %prox0p, align 1
  %aid0_8 = load i8, ptr %aid0p, align 1
  %prox0 = zext i8 %prox0_8 to i64
  %aid0 = zext i8 %aid0_8 to i64
  %mslot = getelementptr [256 x i64], ptr @g_apicid_to_numa, i64 0, i64 %aid0
  store i64 %prox0, ptr %mslot, align 8
  %mn0 = load i64, ptr %max_node, align 8
  %gt0 = icmp sgt i64 %prox0, %mn0
  %mn0_2 = select i1 %gt0, i64 %prox0, i64 %mn0
  store i64 %mn0_2, ptr %max_node, align 8
  br label %cont

chk_t1:
  ; Type 1: Memory Affinity (len >= 40)
  %is_t1 = icmp eq i8 %etype, 1
  %t1_len = icmp uge i64 %elen, 40
  %do_t1 = and i1 %is_t1, %t1_len
  br i1 %do_t1, label %srat_mem, label %cont

srat_mem:
  %f1p = getelementptr i8, ptr %ep, i64 28
  %f1 = load i32, ptr %f1p, align 1
  %en1 = and i32 %f1, 1
  %ok1 = icmp ne i32 %en1, 0
  br i1 %ok1, label %do_srat_mem, label %cont

do_srat_mem:
  %prox1p = getelementptr i8, ptr %ep, i64 2
  %basep = getelementptr i8, ptr %ep, i64 8
  %sizep = getelementptr i8, ptr %ep, i64 16
  %prox1_32 = load i32, ptr %prox1p, align 1
  %prox1 = zext i32 %prox1_32 to i64
  %mbase = load i64, ptr %basep, align 1
  %msize = load i64, ptr %sizep, align 1
  %mend = add i64 %mbase, %msize
  ; Ignore low <1MB legacy region (0x0..0xA0000) so we keep the main RAM chunk
  %is_main = icmp uge i64 %msize, 16777216 ; >= 16MB
  %in_nodes = icmp ult i64 %prox1, 8
  %store_it = and i1 %is_main, %in_nodes
  br i1 %store_it, label %commit_mem, label %cont

commit_mem:
  %cslot = getelementptr [8 x i64], ptr @g_numa_cur, i64 0, i64 %prox1
  %eslot = getelementptr [8 x i64], ptr @g_numa_end, i64 0, i64 %prox1
  store i64 %mbase, ptr %cslot, align 8
  store i64 %mend, ptr %eslot, align 8
  %mn1 = load i64, ptr %max_node, align 8
  %gt1 = icmp sgt i64 %prox1, %mn1
  %mn1_2 = select i1 %gt1, i64 %prox1, i64 %mn1
  store i64 %mn1_2, ptr %max_node, align 8
  br label %cont

cont:
  %off_next = add i64 %off, %elen
  br label %loop

done:
  %mn_f = load i64, ptr %max_node, align 8
  %nc_raw = add i64 %mn_f, 1
  %nc_gt8 = icmp sgt i64 %nc_raw, 8
  %nc = select i1 %nc_gt8, i64 8, i64 %nc_raw
  store i64 %nc, ptr @g_numa_count, align 8
  ret void
}

define internal void @inspect_acpi_table(ptr %tbl) {
entry:
  %is_null = icmp eq ptr %tbl, null
  br i1 %is_null, label %done, label %chk

chk:
  %sig = load i32, ptr %tbl, align 1
  ; "APIC" = 0x43495041 (1128878145)
  %is_madt = icmp eq i32 %sig, 1128878145
  br i1 %is_madt, label %do_madt, label %chk_srat

do_madt:
  call void @parse_madt(ptr %tbl)
  ret void

chk_srat:
  ; "SRAT" = 0x54415253 (1413567059)
  %is_srat = icmp eq i32 %sig, 1413567059
  br i1 %is_srat, label %do_srat, label %done

do_srat:
  call void @parse_srat(ptr %tbl)
  ret void

done:
  ret void
}

define internal void @parse_acpi(i64 %hvm_info_addr) {
entry:
  %nz = icmp ne i64 %hvm_info_addr, 0
  br i1 %nz, label %chk_magic, label %finalize

chk_magic:
  %hvm = inttoptr i64 %hvm_info_addr to ptr
  %magic = load i32, ptr %hvm, align 1
  %ok_m = icmp eq i32 %magic, 862897528 ; 0x336ec578 (XEN_HVM_START_MAGIC_VALUE)
  br i1 %ok_m, label %get_rsdp, label %finalize

get_rsdp:
  %rsdp_p = getelementptr i8, ptr %hvm, i64 32
  %rsdp_addr = load i64, ptr %rsdp_p, align 1
  %has_rsdp = icmp ne i64 %rsdp_addr, 0
  br i1 %has_rsdp, label %read_rsdp_direct, label %scan_bios_rsdp

read_rsdp_direct:
  br label %read_rsdp

scan_bios_rsdp:
  ; Scan standard BIOS ROM area 0x000E0000..0x000FFFF0 on 16-byte boundaries for "RSD PTR "
  br label %scan_loop

scan_loop:
  %saddr = phi i64 [ 917504, %scan_bios_rsdp ], [ %snext, %scan_next ]
  %in_rom = icmp ult i64 %saddr, 1048576
  br i1 %in_rom, label %scan_chk, label %finalize

scan_chk:
  %sp = inttoptr i64 %saddr to ptr
  %sig64 = load i64, ptr %sp, align 1
  ; "RSD PTR " little-endian = 0x2052545020445352 (2329016660419433298)
  %found = icmp eq i64 %sig64, 2329016660419433298
  br i1 %found, label %read_rsdp, label %scan_next

scan_next:
  %snext = add i64 %saddr, 16
  br label %scan_loop

read_rsdp:
  %final_rsdp = phi i64 [ %rsdp_addr, %read_rsdp_direct ], [ %saddr, %scan_chk ]
  %rsdp = inttoptr i64 %final_rsdp to ptr
  %revp = getelementptr i8, ptr %rsdp, i64 15
  %rev = load i8, ptr %revp, align 1
  %use_xsdt = icmp uge i8 %rev, 2
  br i1 %use_xsdt, label %try_xsdt, label %use_rsdt

try_xsdt:
  %xsdt_p = getelementptr i8, ptr %rsdp, i64 24
  %xsdt_addr = load i64, ptr %xsdt_p, align 1
  %has_xsdt = icmp ne i64 %xsdt_addr, 0
  br i1 %has_xsdt, label %walk_xsdt, label %use_rsdt

walk_xsdt:
  %xsdt = inttoptr i64 %xsdt_addr to ptr
  %xlenp = getelementptr i8, ptr %xsdt, i64 4
  %xlen32 = load i32, ptr %xlenp, align 1
  %xlen = zext i32 %xlen32 to i64
  %xlen_ok = icmp uge i64 %xlen, 36
  br i1 %xlen_ok, label %walk_xsdt_go, label %use_rsdt

walk_xsdt_go:
  %xbody = sub i64 %xlen, 36
  %xentries = lshr i64 %xbody, 3
  br label %xloop

xloop:
  %xi = phi i64 [ 0, %walk_xsdt_go ], [ %xi_next, %xbody_bb ]
  %xmore = icmp ult i64 %xi, %xentries
  br i1 %xmore, label %xbody_bb, label %map_cpus

xbody_bb:
  %xoff = shl i64 %xi, 3
  %xep = getelementptr i8, ptr %xsdt, i64 36
  %xep2 = getelementptr i8, ptr %xep, i64 %xoff
  %xt_addr = load i64, ptr %xep2, align 1
  %xt_ptr = inttoptr i64 %xt_addr to ptr
  call void @inspect_acpi_table(ptr %xt_ptr)
  %xi_next = add i64 %xi, 1
  br label %xloop

use_rsdt:
  %rsdt_p = getelementptr i8, ptr %rsdp, i64 16
  %rsdt_addr32 = load i32, ptr %rsdt_p, align 1
  %rsdt_addr = zext i32 %rsdt_addr32 to i64
  %has_rsdt = icmp ne i64 %rsdt_addr, 0
  br i1 %has_rsdt, label %walk_rsdt, label %finalize

walk_rsdt:
  %rsdt = inttoptr i64 %rsdt_addr to ptr
  %rlenp = getelementptr i8, ptr %rsdt, i64 4
  %rlen32 = load i32, ptr %rlenp, align 1
  %rlen = zext i32 %rlen32 to i64
  %rlen_ok = icmp uge i64 %rlen, 36
  br i1 %rlen_ok, label %walk_rsdt_go, label %finalize

walk_rsdt_go:
  %rbody = sub i64 %rlen, 36
  %rentries = lshr i64 %rbody, 2
  br label %rloop

rloop:
  %ri = phi i64 [ 0, %walk_rsdt_go ], [ %ri_next, %rbody_bb ]
  %rmore = icmp ult i64 %ri, %rentries
  br i1 %rmore, label %rbody_bb, label %map_cpus

rbody_bb:
  %roff = shl i64 %ri, 2
  %rep = getelementptr i8, ptr %rsdt, i64 36
  %rep2 = getelementptr i8, ptr %rep, i64 %roff
  %rt_addr32 = load i32, ptr %rep2, align 1
  %rt_addr = zext i32 %rt_addr32 to i64
  %rt_ptr = inttoptr i64 %rt_addr to ptr
  call void @inspect_acpi_table(ptr %rt_ptr)
  %ri_next = add i64 %ri, 1
  br label %rloop

map_cpus:
  ; Map each CPU index -> NUMA node via g_apicid_to_numa[g_cpu_apicid[i]]
  %cc = load i64, ptr @g_cpu_count, align 8
  br label %mloop

mloop:
  %mi = phi i64 [ 0, %map_cpus ], [ %mi_next, %mbody ]
  %mmore = icmp slt i64 %mi, %cc
  br i1 %mmore, label %mbody, label %finalize

mbody:
  %ap = getelementptr [64 x i64], ptr @g_cpu_apicid, i64 0, i64 %mi
  %aid = load i64, ptr %ap, align 8
  %np = getelementptr [256 x i64], ptr @g_apicid_to_numa, i64 0, i64 %aid
  %n = load i64, ptr %np, align 8
  %cn = getelementptr [64 x i64], ptr @g_cpu_numa, i64 0, i64 %mi
  store i64 %n, ptr %cn, align 8
  %mi_next = add i64 %mi, 1
  br label %mloop

finalize:
  ; Ensure node 0 allocator starts after max(__kernel_end, 4MB)
  %kend = ptrtoint ptr @__kernel_end to i64
  %kend_a = add i64 %kend, 4095
  %kend_pg = and i64 %kend_a, -4096
  %lt_4m = icmp ult i64 %kend_pg, 4194304 ; 0x400000
  %safe_start = select i1 %lt_4m, i64 4194304, i64 %kend_pg

  %n0_cur = load i64, ptr @g_numa_cur, align 8
  %n0_low = icmp ult i64 %n0_cur, %safe_start
  %n0_new = select i1 %n0_low, i64 %safe_start, i64 %n0_cur
  store i64 %n0_new, ptr @g_numa_cur, align 8

  %n0_end = load i64, ptr @g_numa_end, align 8
  %n0_noend = icmp ule i64 %n0_end, %n0_new
  %n0_end2 = select i1 %n0_noend, i64 268435456, i64 %n0_end ; 256MB fallback
  store i64 %n0_end2, ptr @g_numa_end, align 8
  ret void
}

; ============================================================================
; 7. Unikernel Main Entry (called from _start64)
; ============================================================================

define void @unikernel_x86_64_main(i64 %hvm_info) {
entry:
  call void @com1_init()
  call void @x86_load_idt_and_timer(i1 true)
  call void @parse_acpi(i64 %hvm_info)
  %buf_p = alloca ptr, align 8
  %len_p = alloca i64, align 8
  %brc = call i64 @hal_load_beam_bundle(ptr %buf_p, ptr %len_p)
  %buf = load ptr, ptr %buf_p, align 8
  %len = load i64, ptr %len_p, align 8
  %rc = call i64 @xbeam_boot(ptr %buf, i64 %len, i64 0, i64 0, i64 0)
  call void @hal_halt(i64 %rc)
  ret void
}
