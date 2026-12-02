; =============================================================================
; ir/core/terms.ll — Atom Table, Per-Process Heap/GC, Tagged Terms & Printer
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

; External HAL & Runtime declarations
declare ptr  @hal_alloc_pages(i64, i64)
declare void @hal_free_pages(ptr, i64)
declare void @hal_putc(i8)
declare i64  @hal_write(ptr, i64)
declare ptr  @numa_alloc_pages(i64, i64)
declare ptr  @procbin_alloc(i64, i64)
declare i64  @gc_reclaim_copy(ptr, i64, i64)
declare i64  @bignum_cmp(i64, i64)
declare void @bignum_print(i64)
declare i64  @bignum_to_chars(i64, i64, ptr, i64)

; =============================================================================
; Memory Utilities (no libc dependency — works on bare-metal unikernels)
; =============================================================================

define void @xbeam_memcpy(ptr %dst, ptr %src, i64 %len) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %cmp = icmp slt i64 %i, %len
  br i1 %cmp, label %body, label %done
body:
  %sp = getelementptr i8, ptr %src, i64 %i
  %b = load i8, ptr %sp, align 1
  %dp = getelementptr i8, ptr %dst, i64 %i
  store i8 %b, ptr %dp, align 1
  %next = add i64 %i, 1
  br label %loop
done:
  ret void
}

define void @xbeam_memset(ptr %dst, i8 %val, i64 %len) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %body ]
  %cmp = icmp slt i64 %i, %len
  br i1 %cmp, label %body, label %done
body:
  %dp = getelementptr i8, ptr %dst, i64 %i
  store i8 %val, ptr %dp, align 1
  %next = add i64 %i, 1
  br label %loop
done:
  ret void
}

define i64 @xbeam_memcmp(ptr %a, ptr %b, i64 %len) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %cont ]
  %cmp = icmp slt i64 %i, %len
  br i1 %cmp, label %body, label %eq
body:
  %pa = getelementptr i8, ptr %a, i64 %i
  %va = load i8, ptr %pa, align 1
  %pb = getelementptr i8, ptr %b, i64 %i
  %vb = load i8, ptr %pb, align 1
  %ne = icmp ne i8 %va, %vb
  br i1 %ne, label %diff, label %cont
diff:
  %ua = zext i8 %va to i64
  %ub = zext i8 %vb to i64
  %lt = icmp ult i64 %ua, %ub
  %res = select i1 %lt, i64 -1, i64 1
  ret i64 %res
cont:
  %next = add i64 %i, 1
  br label %loop
eq:
  ret i64 0
}

; =============================================================================
; Global Atom Table (up to 4096 atoms, thread-safe with spinlock)
; =============================================================================

@g_atom_lock  = internal global i64 0, align 8
@g_atom_count = internal global i64 0, align 8
@g_atom_inited = internal global i64 0, align 8
@g_atom_ptrs  = internal global [65536 x ptr] zeroinitializer, align 8
@g_atom_lens  = internal global [65536 x i64] zeroinitializer, align 8
@g_atom_pool  = internal global [1048576 x i8] zeroinitializer, align 8
@g_atom_pool_pos = internal global i64 0, align 8

; Well-known atom strings (indices 0..25 per docs/ABI.md section 2.5)
@.atom_0  = private unnamed_addr constant [5 x i8]  c"false"
@.atom_1  = private unnamed_addr constant [4 x i8]  c"true"
@.atom_2  = private unnamed_addr constant [2 x i8]  c"ok"
@.atom_3  = private unnamed_addr constant [5 x i8]  c"error"
@.atom_4  = private unnamed_addr constant [9 x i8]  c"undefined"
@.atom_5  = private unnamed_addr constant [6 x i8]  c"badarg"
@.atom_6  = private unnamed_addr constant [8 x i8]  c"badarith"
@.atom_7  = private unnamed_addr constant [8 x i8]  c"badmatch"
@.atom_8  = private unnamed_addr constant [15 x i8] c"function_clause"
@.atom_9  = private unnamed_addr constant [11 x i8] c"case_clause"
@.atom_10 = private unnamed_addr constant [9 x i8]  c"if_clause"
@.atom_11 = private unnamed_addr constant [5 x i8]  c"undef"
@.atom_12 = private unnamed_addr constant [6 x i8]  c"normal"
@.atom_13 = private unnamed_addr constant [4 x i8]  c"kill"
@.atom_14 = private unnamed_addr constant [6 x i8]  c"killed"
@.atom_15 = private unnamed_addr constant [4 x i8]  c"exit"
@.atom_16 = private unnamed_addr constant [5 x i8]  c"throw"
@.atom_17 = private unnamed_addr constant [7 x i8]  c"nocatch"
@.atom_18 = private unnamed_addr constant [8 x i8]  c"infinity"
@.atom_19 = private unnamed_addr constant [7 x i8]  c"timeout"
@.atom_20 = private unnamed_addr constant [6 x i8]  c"erlang"
@.atom_21 = private unnamed_addr constant [12 x i8] c"system_limit"
@.atom_22 = private unnamed_addr constant [6 x i8]  c"noproc"
@.atom_23 = private unnamed_addr constant [9 x i8]  c"trap_exit"
@.atom_24 = private unnamed_addr constant [4 x i8]  c"EXIT"
@.atom_25 = private unnamed_addr constant [4 x i8]  c"DOWN"

define internal void @atom_lock_acquire() {
entry:
  br label %spin
spin:
  %res = cmpxchg ptr @g_atom_lock, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %res, 1
  br i1 %ok, label %done, label %spin
done:
  ret void
}

define internal void @atom_lock_release() {
  store atomic i64 0, ptr @g_atom_lock release, align 8
  ret void
}

define void @atom_init() {
entry:
  %inited = load atomic i64, ptr @g_atom_inited acquire, align 8
  %already = icmp ne i64 %inited, 0
  br i1 %already, label %done, label %do_init
do_init:
  %0  = call i64 @atom_intern(ptr @.atom_0,  i64 5)
  %1  = call i64 @atom_intern(ptr @.atom_1,  i64 4)
  %2  = call i64 @atom_intern(ptr @.atom_2,  i64 2)
  %3  = call i64 @atom_intern(ptr @.atom_3,  i64 5)
  %4  = call i64 @atom_intern(ptr @.atom_4,  i64 9)
  %5  = call i64 @atom_intern(ptr @.atom_5,  i64 6)
  %6  = call i64 @atom_intern(ptr @.atom_6,  i64 8)
  %7  = call i64 @atom_intern(ptr @.atom_7,  i64 8)
  %8  = call i64 @atom_intern(ptr @.atom_8,  i64 15)
  %9  = call i64 @atom_intern(ptr @.atom_9,  i64 11)
  %10 = call i64 @atom_intern(ptr @.atom_10, i64 9)
  %11 = call i64 @atom_intern(ptr @.atom_11, i64 5)
  %12 = call i64 @atom_intern(ptr @.atom_12, i64 6)
  %13 = call i64 @atom_intern(ptr @.atom_13, i64 4)
  %14 = call i64 @atom_intern(ptr @.atom_14, i64 6)
  %15 = call i64 @atom_intern(ptr @.atom_15, i64 4)
  %16 = call i64 @atom_intern(ptr @.atom_16, i64 5)
  %17 = call i64 @atom_intern(ptr @.atom_17, i64 7)
  %18 = call i64 @atom_intern(ptr @.atom_18, i64 8)
  %19 = call i64 @atom_intern(ptr @.atom_19, i64 7)
  %20 = call i64 @atom_intern(ptr @.atom_20, i64 6)
  %21 = call i64 @atom_intern(ptr @.atom_21, i64 12)
  %22 = call i64 @atom_intern(ptr @.atom_22, i64 6)
  %23 = call i64 @atom_intern(ptr @.atom_23, i64 9)
  %24 = call i64 @atom_intern(ptr @.atom_24, i64 4)
  %25 = call i64 @atom_intern(ptr @.atom_25, i64 4)
  store atomic i64 1, ptr @g_atom_inited release, align 8
  br label %done
done:
  ret void
}

define i64 @atom_intern(ptr %utf8, i64 %len) {
entry:
  call void @atom_lock_acquire()
  %count = load i64, ptr @g_atom_count, align 8
  br label %search
search:
  %i = phi i64 [ 0, %entry ], [ %next, %search_next ]
  %cmp = icmp slt i64 %i, %count
  br i1 %cmp, label %check_len, label %insert
check_len:
  %lp = getelementptr [65536 x i64], ptr @g_atom_lens, i64 0, i64 %i
  %alen = load i64, ptr %lp, align 8
  %len_eq = icmp eq i64 %alen, %len
  br i1 %len_eq, label %check_bytes, label %search_next
check_bytes:
  %pp = getelementptr [65536 x ptr], ptr @g_atom_ptrs, i64 0, i64 %i
  %aptr = load ptr, ptr %pp, align 8
  %mc = call i64 @xbeam_memcmp(ptr %aptr, ptr %utf8, i64 %len)
  %beq = icmp eq i64 %mc, 0
  br i1 %beq, label %found, label %search_next
search_next:
  %next = add i64 %i, 1
  br label %search
found:
  call void @atom_lock_release()
  %shl_f = shl i64 %i, 6
  %tag_f = or i64 %shl_f, 11
  ret i64 %tag_f
insert:
  %full = icmp sge i64 %count, 65536
  br i1 %full, label %overflow, label %alloc_str
alloc_str:
  %pos = load i64, ptr @g_atom_pool_pos, align 8
  %need = add i64 %len, 1
  %new_pos = add i64 %pos, %need
  %pool_full = icmp sgt i64 %new_pos, 1048576
  br i1 %pool_full, label %alloc_page_str, label %use_pool
use_pool:
  %dst_pool = getelementptr [1048576 x i8], ptr @g_atom_pool, i64 0, i64 %pos
  store i64 %new_pos, ptr @g_atom_pool_pos, align 8
  br label %copy_str
alloc_page_str:
  %dst_page = call ptr @hal_alloc_pages(i64 1, i64 0)
  br label %copy_str
copy_str:
  %dst = phi ptr [ %dst_pool, %use_pool ], [ %dst_page, %alloc_page_str ]
  call void @xbeam_memcpy(ptr %dst, ptr %utf8, i64 %len)
  %nul = getelementptr i8, ptr %dst, i64 %len
  store i8 0, ptr %nul, align 1
  %pp_new = getelementptr [65536 x ptr], ptr @g_atom_ptrs, i64 0, i64 %count
  store ptr %dst, ptr %pp_new, align 8
  %lp_new = getelementptr [65536 x i64], ptr @g_atom_lens, i64 0, i64 %count
  store i64 %len, ptr %lp_new, align 8
  %next_count = add i64 %count, 1
  store i64 %next_count, ptr @g_atom_count, align 8
  call void @atom_lock_release()
  %shl_n = shl i64 %count, 6
  %tag_n = or i64 %shl_n, 11
  ret i64 %tag_n
overflow:
  call void @atom_lock_release()
  ret i64 267 ; 'undefined'
}

define ptr @atom_name(i64 %atom_term, ptr %out_len) {
entry:
  %idx = lshr i64 %atom_term, 6
  %count = load i64, ptr @g_atom_count, align 8
  %oob = icmp uge i64 %idx, %count
  br i1 %oob, label %bad, label %ok
ok:
  %pp = getelementptr [65536 x ptr], ptr @g_atom_ptrs, i64 0, i64 %idx
  %aptr = load ptr, ptr %pp, align 8
  %has_out = icmp ne ptr %out_len, null
  br i1 %has_out, label %store_len, label %ret_ptr
store_len:
  %lp = getelementptr [65536 x i64], ptr @g_atom_lens, i64 0, i64 %idx
  %alen = load i64, ptr %lp, align 8
  store i64 %alen, ptr %out_len, align 8
  br label %ret_ptr
ret_ptr:
  ret ptr %aptr
bad:
  %has_out_b = icmp ne ptr %out_len, null
  br i1 %has_out_b, label %store_zero, label %ret_null
store_zero:
  store i64 0, ptr %out_len, align 8
  br label %ret_null
ret_null:
  ret ptr null
}

; =============================================================================
; Per-Process Heap Allocator & Copying Garbage Collector
; =============================================================================

; heap_alloc(proc, words) -> 8-byte aligned ptr on process heap
define ptr @heap_alloc(ptr %proc, i64 %words) {
entry:
  %htop_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 5
  %stop_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 6
  %htop = load ptr, ptr %htop_p, align 8
  %stop = load ptr, ptr %stop_p, align 8
  %bytes = shl i64 %words, 3
  %htop_i = ptrtoint ptr %htop to i64
  %stop_i = ptrtoint ptr %stop to i64
  %next_i = add i64 %htop_i, %bytes
  %need_gc = icmp ugt i64 %next_i, %stop_i
  br i1 %need_gc, label %do_gc, label %fast_alloc
fast_alloc:
  %next_p = inttoptr i64 %next_i to ptr
  store ptr %next_p, ptr %htop_p, align 8
  ret ptr %htop
do_gc:
  %arity_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 15
  %live_x = load i64, ptr %arity_p, align 8
  %gc_rc = call i64 @gc_collect_legacy(ptr %proc, i64 %words, i64 %live_x)
  %htop2 = load ptr, ptr %htop_p, align 8
  %htop2_i = ptrtoint ptr %htop2 to i64
  %next2_i = add i64 %htop2_i, %bytes
  %next2_p = inttoptr i64 %next2_i to ptr
  store ptr %next2_p, ptr %htop_p, align 8
  ret ptr %htop2
}

; Helper: copy one Eterm if it points into [old_heap, old_htop)
define internal i64 @gc_copy_term(i64 %term, i64 %old_start, i64 %old_end, ptr %new_htop_ptr) {
entry:
  %ptag = and i64 %term, 3
  %is_list = icmp eq i64 %ptag, 1
  br i1 %is_list, label %handle_list, label %check_boxed
check_boxed:
  %is_boxed = icmp eq i64 %ptag, 2
  br i1 %is_boxed, label %handle_boxed, label %ret_same
ret_same:
  ret i64 %term

handle_list:
  %laddr = and i64 %term, -4
  %l_in1 = icmp uge i64 %laddr, %old_start
  %l_in2 = icmp ult i64 %laddr, %old_end
  %l_in = and i1 %l_in1, %l_in2
  br i1 %l_in, label %copy_list, label %ret_same
copy_list:
  %lptr = inttoptr i64 %laddr to ptr
  %car = load i64, ptr %lptr, align 8
  ; Forwarding marker: if car == 0 (THE_NON_VALUE), cdr holds forwarded tagged term
  %is_fwd_l = icmp eq i64 %car, 0
  br i1 %is_fwd_l, label %ret_fwd_l, label %do_copy_list
ret_fwd_l:
  %cdr_fp = getelementptr i64, ptr %lptr, i64 1
  %fwd_l = load i64, ptr %cdr_fp, align 8
  ret i64 %fwd_l
do_copy_list:
  %cdr_p = getelementptr i64, ptr %lptr, i64 1
  %cdr = load i64, ptr %cdr_p, align 8
  %dst_l = load ptr, ptr %new_htop_ptr, align 8
  %dst_l_next = getelementptr i64, ptr %dst_l, i64 2
  store ptr %dst_l_next, ptr %new_htop_ptr, align 8
  store i64 %car, ptr %dst_l, align 8
  %dst_cdr_p = getelementptr i64, ptr %dst_l, i64 1
  store i64 %cdr, ptr %dst_cdr_p, align 8
  %dst_li = ptrtoint ptr %dst_l to i64
  %new_list_term = or i64 %dst_li, 1
  ; Leave forwarding pointer in old cons cell
  store i64 0, ptr %lptr, align 8
  store i64 %new_list_term, ptr %cdr_p, align 8
  ret i64 %new_list_term

handle_boxed:
  %baddr = and i64 %term, -4
  %b_in1 = icmp uge i64 %baddr, %old_start
  %b_in2 = icmp ult i64 %baddr, %old_end
  %b_in = and i1 %b_in1, %b_in2
  br i1 %b_in, label %copy_boxed, label %ret_same
copy_boxed:
  %bptr = inttoptr i64 %baddr to ptr
  %hdr = load i64, ptr %bptr, align 8
  ; Forwarding marker for boxed: primary tag == 2 (boxed term stored in header slot)
  %hdr_ptag = and i64 %hdr, 3
  %is_fwd_b = icmp eq i64 %hdr_ptag, 2
  br i1 %is_fwd_b, label %ret_fwd_b, label %do_copy_boxed
ret_fwd_b:
  ret i64 %hdr
do_copy_boxed:
  %arity = lshr i64 %hdr, 6
  %words = add i64 %arity, 1
  %dst_b = load ptr, ptr %new_htop_ptr, align 8
  %dst_b_next = getelementptr i64, ptr %dst_b, i64 %words
  store ptr %dst_b_next, ptr %new_htop_ptr, align 8
  %bytes_b = shl i64 %words, 3
  call void @xbeam_memcpy(ptr %dst_b, ptr %bptr, i64 %bytes_b)
  %dst_bi = ptrtoint ptr %dst_b to i64
  %new_boxed_term = or i64 %dst_bi, 2
  store i64 %new_boxed_term, ptr %bptr, align 8
  ret i64 %new_boxed_term
}

; gc_collect(proc, need_words, live_x) -> 0=ok
; Cheney copying collector: copies stack + live roots into a fresh NUMA-local heap
define i64 @gc_collect(ptr %proc, i64 %need_words, i64 %live_x) {
entry:
  %rc = call i64 @gc_reclaim_copy(ptr %proc, i64 %live_x, i64 %need_words)
  ret i64 %rc
}

define internal i64 @gc_collect_legacy(ptr %proc, i64 %need_words, i64 %live_x) {
entry:
  %heap_p    = getelementptr %struct.Process, ptr %proc, i32 0, i32 4
  %htop_p    = getelementptr %struct.Process, ptr %proc, i32 0, i32 5
  %stop_p    = getelementptr %struct.Process, ptr %proc, i32 0, i32 6
  %hend_p    = getelementptr %struct.Process, ptr %proc, i32 0, i32 7
  %heapsz_p  = getelementptr %struct.Process, ptr %proc, i32 0, i32 8
  %numa_p    = getelementptr %struct.Process, ptr %proc, i32 0, i32 26

  %old_heap  = load ptr, ptr %heap_p, align 8
  %old_htop  = load ptr, ptr %htop_p, align 8
  %old_stop  = load ptr, ptr %stop_p, align 8
  %old_hend  = load ptr, ptr %hend_p, align 8
  %old_sz    = load i64, ptr %heapsz_p, align 8
  %numa_node = load i64, ptr %numa_p, align 8

  %old_start = ptrtoint ptr %old_heap to i64
  %old_end   = ptrtoint ptr %old_htop to i64
  %stop_i    = ptrtoint ptr %old_stop to i64
  %hend_i    = ptrtoint ptr %old_hend to i64
  %stack_bytes = sub i64 %hend_i, %stop_i
  %stack_words = lshr i64 %stack_bytes, 3

  ; Compute new heap size: max(old_sz * 2, old_sz + need_words + stack_words + 2048)
  %dbl_sz = shl i64 %old_sz, 1
  %min_need1 = add i64 %old_sz, %need_words
  %min_need2 = add i64 %min_need1, %stack_words
  %min_need = add i64 %min_need2, 2048
  %use_dbl = icmp ugt i64 %dbl_sz, %min_need
  %target_words = select i1 %use_dbl, i64 %dbl_sz, i64 %min_need
  ; Convert words -> 4096-byte pages (512 words per page)
  %tw_round = add i64 %target_words, 511
  %new_pages = lshr i64 %tw_round, 9
  %np_lt2 = icmp slt i64 %new_pages, 2
  %new_pages_clamped = select i1 %np_lt2, i64 2, i64 %new_pages
  %new_words = shl i64 %new_pages_clamped, 9
  %new_bytes = shl i64 %new_words, 3

  %new_heap = call ptr @numa_alloc_pages(i64 %numa_node, i64 %new_pages_clamped)
  %new_heap_i = ptrtoint ptr %new_heap to i64
  %new_hend_i = add i64 %new_heap_i, %new_bytes
  %new_hend = inttoptr i64 %new_hend_i to ptr
  %new_stop_i = sub i64 %new_hend_i, %stack_bytes
  %new_stop = inttoptr i64 %new_stop_i to ptr

  ; Copy stack verbatim to top of new heap
  %has_stack = icmp sgt i64 %stack_bytes, 0
  br i1 %has_stack, label %copy_stack, label %gc_finish
copy_stack:
  call void @xbeam_memcpy(ptr %new_stop, ptr %old_stop, i64 %stack_bytes)
  br label %gc_finish

gc_finish:
  ; Non-moving heap growth: keep old heap objects valid at their original
  ; addresses so in-flight SSA pointers, process dict, and all X/Y registers
  ; remain valid even when heap_alloc triggers mid-instruction.
  store ptr %new_heap, ptr %heap_p, align 8
  store ptr %new_heap, ptr %htop_p, align 8
  store ptr %new_stop, ptr %stop_p, align 8
  store ptr %new_hend, ptr %hend_p, align 8
  store i64 %new_words, ptr %heapsz_p, align 8
  ret i64 0
}

; =============================================================================
; Term Construction & Accessor Helpers
; =============================================================================

define i64 @term_make_float(ptr %proc, double %val) {
entry:
  %p = call ptr @heap_alloc(ptr %proc, i64 2)
  ; header: arity=1, subtag=0x18 (24) -> (1 << 6) | 24 = 88
  store i64 88, ptr %p, align 8
  %vp = getelementptr i64, ptr %p, i64 1
  %bits = bitcast double %val to i64
  store i64 %bits, ptr %vp, align 8
  %pi = ptrtoint ptr %p to i64
  %boxed = or i64 %pi, 2
  ret i64 %boxed
}

define double @term_to_double(i64 %term) {
entry:
  %im1 = and i64 %term, 15
  %is_small = icmp eq i64 %im1, 15
  br i1 %is_small, label %from_small, label %from_boxed
from_small:
  %iv = ashr i64 %term, 4
  %dv = sitofp i64 %iv to double
  ret double %dv
from_boxed:
  %addr = and i64 %term, -4
  %p = inttoptr i64 %addr to ptr
  %hdr = load i64, ptr %p, align 8
  %st = and i64 %hdr, 63
  %is_f = icmp eq i64 %st, 24
  br i1 %is_f, label %from_float, label %from_big
from_float:
  %vp = getelementptr i64, ptr %p, i64 1
  %bits = load i64, ptr %vp, align 8
  %fv = bitcast i64 %bits to double
  ret double %fv
from_big:
  %nlimbs = lshr i64 %hdr, 6
  br label %bloop
bloop:
  %bi = phi i64 [ %nlimbs, %from_big ], [ %bi1, %bbody ]
  %acc = phi double [ 0.0, %from_big ], [ %acc1, %bbody ]
  %bc = icmp sgt i64 %bi, 0
  br i1 %bc, label %bbody, label %bdone
bbody:
  %lp = getelementptr i64, ptr %p, i64 %bi
  %lv = load i64, ptr %lp, align 8
  %lfp = uitofp i64 %lv to double
  %acc_sh = fmul double %acc, 0x43F0000000000000 ; 2^64
  %acc1 = fadd double %acc_sh, %lfp
  %bi1 = sub i64 %bi, 1
  br label %bloop
bdone:
  %is_neg = icmp eq i64 %st, 12
  %nacc = fneg double %acc
  %res = select i1 %is_neg, double %nacc, double %acc
  ret double %res
}

define i64 @term_is_float(i64 %term) {
entry:
  %pt = and i64 %term, 3
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %chk_hdr, label %no
chk_hdr:
  %addr = and i64 %term, -4
  %p = inttoptr i64 %addr to ptr
  %hdr = load i64, ptr %p, align 8
  %st = and i64 %hdr, 63
  %ok = icmp eq i64 %st, 24
  %r = zext i1 %ok to i64
  ret i64 %r
no:
  ret i64 0
}

define i64 @term_is_number(i64 %term) {
entry:
  %im1 = and i64 %term, 15
  %is_s = icmp eq i64 %im1, 15
  br i1 %is_s, label %yes, label %chk_box
chk_box:
  %pt = and i64 %term, 3
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %chk_hdr, label %no
chk_hdr:
  %a = and i64 %term, -4
  %p = inttoptr i64 %a to ptr
  %hdr = load i64, ptr %p, align 8
  %st = and i64 %hdr, 63
  %is_f = icmp eq i64 %st, 24
  %is_pb = icmp eq i64 %st, 8
  %is_nb = icmp eq i64 %st, 12
  %ok0 = or i1 %is_f, %is_pb
  %ok = or i1 %ok0, %is_nb
  %r = zext i1 %ok to i64
  ret i64 %r
no:
  ret i64 0
yes:
  ret i64 1
}

define i64 @term_make_cons(ptr %proc, i64 %hd, i64 %tl) {
entry:
  %p = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 %hd, ptr %p, align 8
  %tp = getelementptr i64, ptr %p, i64 1
  store i64 %tl, ptr %tp, align 8
  %pi = ptrtoint ptr %p to i64
  %t = or i64 %pi, 1
  ret i64 %t
}

; Return raw byte pointer for either HEAP_BITS (subtag 32) or BIN_REF / ProcBin (subtag 40)
define ptr @term_bin_data(i64 %term) {
entry:
  %addr = and i64 %term, -4
  %p = inttoptr i64 %addr to ptr
  %hdr = load i64, ptr %p, align 8
  %st = and i64 %hdr, 63
  %is_ref = icmp eq i64 %st, 40
  br i1 %is_ref, label %from_ref, label %from_heap
from_ref:
  %dp = getelementptr i64, ptr %p, i64 2
  %ptr_v = load ptr, ptr %dp, align 8
  ret ptr %ptr_v
from_heap:
  %hp = getelementptr i64, ptr %p, i64 2
  ret ptr %hp
}

define i64 @term_make_bin(ptr %proc, ptr %data, i64 %byte_len) {
entry:
  %is_big = icmp sgt i64 %byte_len, 64
  %has_proc = icmp ne ptr %proc, null
  %use_pb = and i1 %is_big, %has_proc
  br i1 %use_pb, label %make_procbin, label %make_heapbin

make_procbin:
  %np_ptr = getelementptr %struct.Process, ptr %proc, i32 0, i32 26
  %node_id = load i64, ptr %np_ptr, align 8
  %pb = call ptr @procbin_alloc(i64 %node_id, i64 %byte_len)
  %pb_ok = icmp ne ptr %pb, null
  br i1 %pb_ok, label %pb_fill, label %make_heapbin
pb_fill:
  %pb_data = getelementptr i8, ptr %pb, i64 16
  %pb_has_src = icmp ne ptr %data, null
  br i1 %pb_has_src, label %pb_copy, label %pb_zero
pb_copy:
  call void @xbeam_memcpy(ptr %pb_data, ptr %data, i64 %byte_len)
  br label %pb_wrap
pb_zero:
  call void @xbeam_memset(ptr %pb_data, i8 0, i64 %byte_len)
  br label %pb_wrap
pb_wrap:
  %rp = call ptr @heap_alloc(ptr %proc, i64 3)
  ; header: (2 << 6) | 0x28 (40) = 168 (TAG_HEADER_BIN_REF)
  store i64 168, ptr %rp, align 8
  %pb_bits = shl i64 %byte_len, 3
  %rbp1 = getelementptr i64, ptr %rp, i64 1
  store i64 %pb_bits, ptr %rbp1, align 8
  %rbp2 = getelementptr i64, ptr %rp, i64 2
  store ptr %pb_data, ptr %rbp2, align 8
  %rpi = ptrtoint ptr %rp to i64
  %rbox = or i64 %rpi, 2
  ret i64 %rbox

make_heapbin:
  %words_data = add i64 %byte_len, 7
  %wd = lshr i64 %words_data, 3
  %arity = add i64 %wd, 1
  %total_words = add i64 %arity, 1
  %p = call ptr @heap_alloc(ptr %proc, i64 %total_words)
  ; header: (arity << 6) | 0x20 (32)
  %shl = shl i64 %arity, 6
  %hdr = or i64 %shl, 32
  store i64 %hdr, ptr %p, align 8
  %bit_len = shl i64 %byte_len, 3
  %bp = getelementptr i64, ptr %p, i64 1
  store i64 %bit_len, ptr %bp, align 8
  %has_data = icmp sgt i64 %byte_len, 0
  br i1 %has_data, label %copy, label %ret_bin
copy:
  %dp = getelementptr i64, ptr %p, i64 2
  %has_src = icmp ne ptr %data, null
  br i1 %has_src, label %do_copy, label %do_zero
do_copy:
  call void @xbeam_memcpy(ptr %dp, ptr %data, i64 %byte_len)
  br label %ret_bin
do_zero:
  call void @xbeam_memset(ptr %dp, i8 0, i64 %byte_len)
  br label %ret_bin
ret_bin:
  %pi = ptrtoint ptr %p to i64
  %boxed = or i64 %pi, 2
  ret i64 %boxed
}

define i64 @term_make_bitstring(ptr %proc, ptr %data, i64 %bit_len) {
entry:
  %bl0 = add i64 %bit_len, 7
  %byte_len = lshr i64 %bl0, 3
  %words_data = add i64 %byte_len, 7
  %wd = lshr i64 %words_data, 3
  %arity = add i64 %wd, 1
  %total_words = add i64 %arity, 1
  %p = call ptr @heap_alloc(ptr %proc, i64 %total_words)
  %shl = shl i64 %arity, 6
  %hdr = or i64 %shl, 32
  store i64 %hdr, ptr %p, align 8
  %bp = getelementptr i64, ptr %p, i64 1
  store i64 %bit_len, ptr %bp, align 8
  %has_data = icmp sgt i64 %byte_len, 0
  br i1 %has_data, label %copy, label %ret_bs
copy:
  %dp = getelementptr i64, ptr %p, i64 2
  %has_src = icmp ne ptr %data, null
  br i1 %has_src, label %do_copy, label %do_zero
do_copy:
  call void @xbeam_memcpy(ptr %dp, ptr %data, i64 %byte_len)
  ; Mask off unused trailing bits in last byte for canonical equality
  %rem_bits = and i64 %bit_len, 7
  %has_rem = icmp ne i64 %rem_bits, 0
  br i1 %has_rem, label %mask_last, label %ret_bs
mask_last:
  %last_idx = sub i64 %byte_len, 1
  %last_p = getelementptr i8, ptr %dp, i64 %last_idx
  %last_b = load i8, ptr %last_p, align 1
  %sh_m = sub i64 8, %rem_bits
  %sh_m8 = trunc i64 %sh_m to i8
  %mask = shl i8 -1, %sh_m8
  %masked = and i8 %last_b, %mask
  store i8 %masked, ptr %last_p, align 1
  br label %ret_bs
do_zero:
  call void @xbeam_memset(ptr %dp, i8 0, i64 %byte_len)
  br label %ret_bs
ret_bs:
  %pi = ptrtoint ptr %p to i64
  %boxed = or i64 %pi, 2
  ret i64 %boxed
}

; =============================================================================
; Term Ordering & Equality
; Erlang term order:
;   0: number (small int / float / bignum)
;   1: atom
;   2: ref
;   3: fun
;   4: port
;   5: pid
;   6: tuple
;   7: map
;   8: nil
;   9: list (cons)
;  10: bitstring / binary
; =============================================================================

define internal i64 @term_type_rank(i64 %t) {
entry:
  %pt = and i64 %t, 3
  switch i64 %pt, label %rank_imm [
    i64 1, label %rank_list
    i64 2, label %rank_boxed
  ]
rank_list:
  ret i64 9
rank_imm:
  %im1 = and i64 %t, 15
  switch i64 %im1, label %rank_im2 [
    i64 15, label %r_num
    i64 3,  label %r_pid
    i64 7,  label %r_port
  ]
r_num:
  ret i64 0
r_pid:
  ret i64 5
r_port:
  ret i64 4
rank_im2:
  %im2 = and i64 %t, 63
  %is_nil = icmp eq i64 %im2, 59
  br i1 %is_nil, label %r_nil, label %chk_im2_ref
chk_im2_ref:
  %is_iref = icmp eq i64 %im2, 43 ; TAG_IMMED2_REF = 0x2B
  br i1 %is_iref, label %r_ref, label %r_atom
r_nil:
  ret i64 8
r_atom:
  ret i64 1
rank_boxed:
  %addr = and i64 %t, -4
  %p = inttoptr i64 %addr to ptr
  %hdr = load i64, ptr %p, align 8
  %st = and i64 %hdr, 63
  switch i64 %st, label %r_bin [
    i64 0,  label %r_tup
    i64 8,  label %r_num
    i64 12, label %r_num
    i64 16, label %r_ref
    i64 20, label %r_fun
    i64 24, label %r_num
    i64 44, label %r_map
  ]
r_tup:
  ret i64 6
r_ref:
  ret i64 2
r_fun:
  ret i64 3
r_map:
  ret i64 7
r_bin:
  ret i64 10
}

; term_compare(a, b) -> -1, 0, +1 (arithmetic equality: 1 == 1.0 -> 0)
define i64 @term_compare(i64 %a, i64 %b) {
entry:
  %same = icmp eq i64 %a, %b
  br i1 %same, label %ret_eq, label %diff_bits
ret_eq:
  ret i64 0

diff_bits:
  ; Fast path: both small integers
  %a_im1 = and i64 %a, 15
  %b_im1 = and i64 %b, 15
  %a_sm = icmp eq i64 %a_im1, 15
  %b_sm = icmp eq i64 %b_im1, 15
  %both_sm = and i1 %a_sm, %b_sm
  br i1 %both_sm, label %cmp_smalls, label %check_ranks

cmp_smalls:
  %ai = ashr i64 %a, 4
  %bi = ashr i64 %b, 4
  %lt_s = icmp slt i64 %ai, %bi
  %res_s = select i1 %lt_s, i64 -1, i64 1
  ret i64 %res_s

check_ranks:
  %ra = call i64 @term_type_rank(i64 %a)
  %rb = call i64 @term_type_rank(i64 %b)
  %r_ne = icmp ne i64 %ra, %rb
  br i1 %r_ne, label %ret_rank_diff, label %same_rank
ret_rank_diff:
  %r_lt = icmp slt i64 %ra, %rb
  %r_res = select i1 %r_lt, i64 -1, i64 1
  ret i64 %r_res

same_rank:
  switch i64 %ra, label %cmp_raw [
    i64 0,  label %cmp_nums
    i64 1,  label %cmp_atoms
    i64 6,  label %cmp_tuples
    i64 7,  label %cmp_maps
    i64 9,  label %cmp_lists
    i64 10, label %cmp_bins
  ]

cmp_nums:
  %af = call i64 @term_is_float(i64 %a)
  %bf = call i64 @term_is_float(i64 %b)
  %any_f0 = or i64 %af, %bf
  %any_f = icmp ne i64 %any_f0, 0
  br i1 %any_f, label %cmp_nums_dbl, label %cmp_nums_big
cmp_nums_big:
  %bc = call i64 @bignum_cmp(i64 %a, i64 %b)
  ret i64 %bc
cmp_nums_dbl:
  %da = call double @term_to_double(i64 %a)
  %db = call double @term_to_double(i64 %b)
  %flt = fcmp olt double %da, %db
  br i1 %flt, label %ret_lt, label %chk_fgt
chk_fgt:
  %fgt = fcmp ogt double %da, %db
  br i1 %fgt, label %ret_gt, label %ret_eq

cmp_atoms:
  %la_slot = alloca i64, align 8
  %lb_slot = alloca i64, align 8
  %pa = call ptr @atom_name(i64 %a, ptr %la_slot)
  %pb = call ptr @atom_name(i64 %b, ptr %lb_slot)
  %la = load i64, ptr %la_slot, align 8
  %lb = load i64, ptr %lb_slot, align 8
  %la_lt_lb = icmp slt i64 %la, %lb
  %min_l = select i1 %la_lt_lb, i64 %la, i64 %lb
  %mc = call i64 @xbeam_memcmp(ptr %pa, ptr %pb, i64 %min_l)
  %mc_ne = icmp ne i64 %mc, 0
  br i1 %mc_ne, label %ret_mc, label %cmp_atom_len
ret_mc:
  ret i64 %mc
cmp_atom_len:
  %al_lt = icmp slt i64 %la, %lb
  br i1 %al_lt, label %ret_lt, label %cmp_atom_gt
cmp_atom_gt:
  %al_gt = icmp sgt i64 %la, %lb
  br i1 %al_gt, label %ret_gt, label %ret_eq

cmp_tuples:
  %ta_addr = and i64 %a, -4
  %tb_addr = and i64 %b, -4
  %ta_p = inttoptr i64 %ta_addr to ptr
  %tb_p = inttoptr i64 %tb_addr to ptr
  %ha = load i64, ptr %ta_p, align 8
  %hb = load i64, ptr %tb_p, align 8
  %na = lshr i64 %ha, 6
  %nb = lshr i64 %hb, 6
  %n_ne = icmp ne i64 %na, %nb
  br i1 %n_ne, label %tup_sz_diff, label %tup_loop_init
tup_sz_diff:
  %n_lt = icmp slt i64 %na, %nb
  %n_res = select i1 %n_lt, i64 -1, i64 1
  ret i64 %n_res
tup_loop_init:
  br label %tup_loop
tup_loop:
  %ti = phi i64 [ 1, %tup_loop_init ], [ %ti_next, %tup_cont ]
  %tcmp = icmp sle i64 %ti, %na
  br i1 %tcmp, label %tup_body, label %ret_eq
tup_body:
  %eap = getelementptr i64, ptr %ta_p, i64 %ti
  %ebp = getelementptr i64, ptr %tb_p, i64 %ti
  %ea = load i64, ptr %eap, align 8
  %eb = load i64, ptr %ebp, align 8
  %ec = call i64 @term_compare(i64 %ea, i64 %eb)
  %ec_ne = icmp ne i64 %ec, 0
  br i1 %ec_ne, label %ret_ec, label %tup_cont
ret_ec:
  ret i64 %ec
tup_cont:
  %ti_next = add i64 %ti, 1
  br label %tup_loop

cmp_lists:
  %la_addr = and i64 %a, -4
  %lb_addr = and i64 %b, -4
  %la_p = inttoptr i64 %la_addr to ptr
  %lb_p = inttoptr i64 %lb_addr to ptr
  %hda = load i64, ptr %la_p, align 8
  %hdb = load i64, ptr %lb_p, align 8
  %hdc = call i64 @term_compare(i64 %hda, i64 %hdb)
  %hdc_ne = icmp ne i64 %hdc, 0
  br i1 %hdc_ne, label %ret_hdc, label %cmp_tl
ret_hdc:
  ret i64 %hdc
cmp_tl:
  %tla_p = getelementptr i64, ptr %la_p, i64 1
  %tlb_p = getelementptr i64, ptr %lb_p, i64 1
  %tla = load i64, ptr %tla_p, align 8
  %tlb = load i64, ptr %tlb_p, align 8
  %tlc = call i64 @term_compare(i64 %tla, i64 %tlb)
  ret i64 %tlc

cmp_maps:
  %ma_addr = and i64 %a, -4
  %mb_addr = and i64 %b, -4
  %ma_p = inttoptr i64 %ma_addr to ptr
  %mb_p = inttoptr i64 %mb_addr to ptr
  %msa_p = getelementptr i64, ptr %ma_p, i64 1
  %msb_p = getelementptr i64, ptr %mb_p, i64 1
  %msa = load i64, ptr %msa_p, align 8
  %msb = load i64, ptr %msb_p, align 8
  %ms_ne = icmp ne i64 %msa, %msb
  br i1 %ms_ne, label %map_sz_diff, label %map_loop_init
map_sz_diff:
  %ms_lt = icmp slt i64 %msa, %msb
  %ms_res = select i1 %ms_lt, i64 -1, i64 1
  ret i64 %ms_res
map_loop_init:
  %total_kv = shl i64 %msa, 1
  br label %map_loop
map_loop:
  %mi = phi i64 [ 0, %map_loop_init ], [ %mi_next, %map_cont ]
  %mcmp = icmp slt i64 %mi, %total_kv
  br i1 %mcmp, label %map_body, label %ret_eq
map_body:
  %moff = add i64 %mi, 2
  %map_eap = getelementptr i64, ptr %ma_p, i64 %moff
  %map_ebp = getelementptr i64, ptr %mb_p, i64 %moff
  %map_ea = load i64, ptr %map_eap, align 8
  %map_eb = load i64, ptr %map_ebp, align 8
  %map_c = call i64 @term_compare(i64 %map_ea, i64 %map_eb)
  %map_c_ne = icmp ne i64 %map_c, 0
  br i1 %map_c_ne, label %ret_map_c, label %map_cont
ret_map_c:
  ret i64 %map_c
map_cont:
  %mi_next = add i64 %mi, 1
  br label %map_loop

cmp_bins:
  %ba_addr = and i64 %a, -4
  %bb_addr = and i64 %b, -4
  %ba_p = inttoptr i64 %ba_addr to ptr
  %bb_p = inttoptr i64 %bb_addr to ptr
  %bsa_p = getelementptr i64, ptr %ba_p, i64 1
  %bsb_p = getelementptr i64, ptr %bb_p, i64 1
  %bsa = load i64, ptr %bsa_p, align 8
  %bsb = load i64, ptr %bsb_p, align 8
  %bya = lshr i64 %bsa, 3
  %byb = lshr i64 %bsb, 3
  %bya_lt = icmp slt i64 %bya, %byb
  %min_by = select i1 %bya_lt, i64 %bya, i64 %byb
  %bda = call ptr @term_bin_data(i64 %a)
  %bdb = call ptr @term_bin_data(i64 %b)
  %bmc = call i64 @xbeam_memcmp(ptr %bda, ptr %bdb, i64 %min_by)
  %bmc_ne = icmp ne i64 %bmc, 0
  br i1 %bmc_ne, label %ret_bmc, label %cmp_bin_len
ret_bmc:
  ret i64 %bmc
cmp_bin_len:
  %bl_lt = icmp slt i64 %bsa, %bsb
  br i1 %bl_lt, label %ret_lt, label %cmp_bin_gt
cmp_bin_gt:
  %bl_gt = icmp sgt i64 %bsa, %bsb
  br i1 %bl_gt, label %ret_gt, label %ret_eq

cmp_raw:
  %raw_lt = icmp ult i64 %a, %b
  %raw_res = select i1 %raw_lt, i64 -1, i64 1
  ret i64 %raw_res

ret_lt:
  ret i64 -1
ret_gt:
  ret i64 1
}

; Exact equality (=:=): 1 =:= 1.0 is false
define i64 @term_eq_exact(i64 %a, i64 %b) {
entry:
  %same = icmp eq i64 %a, %b
  br i1 %same, label %yes, label %check
yes:
  ret i64 1
no:
  ret i64 0
check:
  %pa = and i64 %a, 3
  %pb = and i64 %b, 3
  %p_ne = icmp ne i64 %pa, %pb
  br i1 %p_ne, label %no, label %same_ptag
same_ptag:
  %is_imm = icmp eq i64 %pa, 3
  br i1 %is_imm, label %no, label %chk_list
chk_list:
  %is_list = icmp eq i64 %pa, 1
  br i1 %is_list, label %eq_list, label %eq_boxed
eq_list:
  %la_a = and i64 %a, -4
  %lb_a = and i64 %b, -4
  %la = inttoptr i64 %la_a to ptr
  %lb = inttoptr i64 %lb_a to ptr
  %ha = load i64, ptr %la, align 8
  %hb = load i64, ptr %lb, align 8
  %h_eq = call i64 @term_eq_exact(i64 %ha, i64 %hb)
  %h_ok = icmp ne i64 %h_eq, 0
  br i1 %h_ok, label %eq_tl, label %no
eq_tl:
  %tap = getelementptr i64, ptr %la, i64 1
  %tbp = getelementptr i64, ptr %lb, i64 1
  %ta = load i64, ptr %tap, align 8
  %tb = load i64, ptr %tbp, align 8
  %t_eq = call i64 @term_eq_exact(i64 %ta, i64 %tb)
  ret i64 %t_eq
eq_boxed:
  %ba_a = and i64 %a, -4
  %bb_a = and i64 %b, -4
  %ba = inttoptr i64 %ba_a to ptr
  %bb = inttoptr i64 %bb_a to ptr
  %hdra = load i64, ptr %ba, align 8
  %hdrb = load i64, ptr %bb, align 8
  %sta_b = and i64 %hdra, 63
  %stb_b = and i64 %hdrb, 63
  %a_isbin1 = icmp eq i64 %sta_b, 32
  %a_isbin2 = icmp eq i64 %sta_b, 40
  %a_isbin = or i1 %a_isbin1, %a_isbin2
  %b_isbin1 = icmp eq i64 %stb_b, 32
  %b_isbin2 = icmp eq i64 %stb_b, 40
  %b_isbin = or i1 %b_isbin1, %b_isbin2
  %both_bin = and i1 %a_isbin, %b_isbin
  br i1 %both_bin, label %eq_bins, label %eq_chk_hdr
eq_bins:
  %eb_c = call i64 @term_compare(i64 %a, i64 %b)
  %eb_z = icmp eq i64 %eb_c, 0
  %eb_r = zext i1 %eb_z to i64
  ret i64 %eb_r
eq_chk_hdr:
  %hdr_ne = icmp ne i64 %hdra, %hdrb
  br i1 %hdr_ne, label %no, label %same_hdr
same_hdr:
  %st = and i64 %hdra, 63
  %is_pb = icmp eq i64 %st, 8
  %is_nb = icmp eq i64 %st, 12
  %is_big = or i1 %is_pb, %is_nb
  br i1 %is_big, label %eq_big, label %chk_tup
eq_big:
  %bc_eq = call i64 @bignum_cmp(i64 %a, i64 %b)
  %b_is_eq = icmp eq i64 %bc_eq, 0
  %b_res = zext i1 %b_is_eq to i64
  ret i64 %b_res
chk_tup:
  %is_tup = icmp eq i64 %st, 0
  br i1 %is_tup, label %eq_tup, label %chk_float
eq_tup:
  %arity = lshr i64 %hdra, 6
  br label %tup_eq_loop
tup_eq_loop:
  %i = phi i64 [ 1, %eq_tup ], [ %i_next, %tup_eq_cont ]
  %cmp = icmp sle i64 %i, %arity
  br i1 %cmp, label %tup_eq_body, label %yes
tup_eq_body:
  %eap = getelementptr i64, ptr %ba, i64 %i
  %ebp = getelementptr i64, ptr %bb, i64 %i
  %ea = load i64, ptr %eap, align 8
  %eb = load i64, ptr %ebp, align 8
  %eeq = call i64 @term_eq_exact(i64 %ea, i64 %eb)
  %eok = icmp ne i64 %eeq, 0
  br i1 %eok, label %tup_eq_cont, label %no
tup_eq_cont:
  %i_next = add i64 %i, 1
  br label %tup_eq_loop
chk_float:
  %is_f = icmp eq i64 %st, 24
  br i1 %is_f, label %eq_float, label %chk_map
eq_float:
  %fap = getelementptr i64, ptr %ba, i64 1
  %fbp = getelementptr i64, ptr %bb, i64 1
  %fa = load i64, ptr %fap, align 8
  %fb = load i64, ptr %fbp, align 8
  %feq = icmp eq i64 %fa, %fb
  %fr = zext i1 %feq to i64
  ret i64 %fr
chk_map:
  %is_mp = icmp eq i64 %st, 44
  br i1 %is_mp, label %eq_map, label %chk_other
eq_map:
  %msz_p = getelementptr i64, ptr %ba, i64 1
  %msz = load i64, ptr %msz_p, align 8
  %mv_out = alloca i64, align 8
  br label %map_eq_loop
map_eq_loop:
  %mi = phi i64 [ 0, %eq_map ], [ %mi_n, %map_eq_cont ]
  %mcmp = icmp slt i64 %mi, %msz
  br i1 %mcmp, label %map_eq_body, label %yes
map_eq_body:
  %mko = add i64 2, %mi
  %mvb = add i64 2, %msz
  %mvo = add i64 %mvb, %mi
  %mkp = getelementptr i64, ptr %ba, i64 %mko
  %mvp = getelementptr i64, ptr %ba, i64 %mvo
  %mk = load i64, ptr %mkp, align 8
  %mv = load i64, ptr %mvp, align 8
  %mhit = call i64 @term_map_get(i64 %b, i64 %mk, ptr %mv_out)
  %mhok = icmp ne i64 %mhit, 0
  br i1 %mhok, label %map_eq_val, label %no
map_eq_val:
  %mv2 = load i64, ptr %mv_out, align 8
  %mveq = call i64 @term_eq_exact(i64 %mv, i64 %mv2)
  %mvok = icmp ne i64 %mveq, 0
  br i1 %mvok, label %map_eq_cont, label %no
map_eq_cont:
  %mi_n = add i64 %mi, 1
  br label %map_eq_loop
chk_other:
  %c = call i64 @term_compare(i64 %a, i64 %b)
  %ceq = icmp eq i64 %c, 0
  %cr = zext i1 %ceq to i64
  ret i64 %cr
}

; =============================================================================
; Flat Map Helpers (TAG_HEADER_MAP = 0x2C = 44)
; Layout: [0]=header(arity=1+2*size), [1]=size, [2..2+size-1]=keys, [2+size..2+2*size-1]=vals
; =============================================================================

; term_map_get(map_term, key, out_val_ptr) -> 1 if found, 0 if not found
define i64 @term_map_get(i64 %map_term, i64 %key, ptr %out_val) {
entry:
  %pt = and i64 %map_term, 3
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %chk_hdr, label %not_found
chk_hdr:
  %m_addr = and i64 %map_term, -4
  %mp = inttoptr i64 %m_addr to ptr
  %hdr = load i64, ptr %mp, align 8
  %st = and i64 %hdr, 63
  %is_m = icmp eq i64 %st, 44
  br i1 %is_m, label %search_init, label %not_found
search_init:
  %szp = getelementptr i64, ptr %mp, i64 1
  %sz = load i64, ptr %szp, align 8
  br label %loop
loop:
  %i = phi i64 [ 0, %search_init ], [ %next, %cont ]
  %cmp = icmp slt i64 %i, %sz
  br i1 %cmp, label %body, label %not_found
body:
  %koff = add i64 %i, 2
  %kp = getelementptr i64, ptr %mp, i64 %koff
  %k = load i64, ptr %kp, align 8
  %eq = call i64 @term_eq_exact(i64 %k, i64 %key)
  %found = icmp ne i64 %eq, 0
  br i1 %found, label %hit, label %cont
hit:
  %voff1 = add i64 2, %sz
  %voff = add i64 %voff1, %i
  %vp = getelementptr i64, ptr %mp, i64 %voff
  %v = load i64, ptr %vp, align 8
  store i64 %v, ptr %out_val, align 8
  ret i64 1
cont:
  %next = add i64 %i, 1
  br label %loop
not_found:
  ret i64 0
}

; term_map_put(proc, map_term, key, val) -> new map Eterm
define i64 @term_map_put(ptr %proc, i64 %map_term, i64 %key, i64 %val) {
entry:
  %m_addr = and i64 %map_term, -4
  %mp = inttoptr i64 %m_addr to ptr
  %szp = getelementptr i64, ptr %mp, i64 1
  %sz = load i64, ptr %szp, align 8
  br label %find_loop
find_loop:
  %fi = phi i64 [ 0, %entry ], [ %fi_next, %find_cont ]
  %fcmp = icmp slt i64 %fi, %sz
  br i1 %fcmp, label %find_body, label %insert_new
find_body:
  %fk_off = add i64 %fi, 2
  %fkp = getelementptr i64, ptr %mp, i64 %fk_off
  %fk = load i64, ptr %fkp, align 8
  %feq = call i64 @term_eq_exact(i64 %fk, i64 %key)
  %fhit = icmp ne i64 %feq, 0
  br i1 %fhit, label %update_existing, label %find_cont
find_cont:
  %fi_next = add i64 %fi, 1
  br label %find_loop

update_existing:
  ; Clone map of same size and overwrite value at index %fi
  %sz2 = shl i64 %sz, 1
  %u_words = add i64 %sz2, 2
  %u_new = call ptr @heap_alloc(ptr %proc, i64 %u_words)
  %u_bytes = shl i64 %u_words, 3
  call void @xbeam_memcpy(ptr %u_new, ptr %mp, i64 %u_bytes)
  %u_voff0 = add i64 2, %sz
  %u_voff = add i64 %u_voff0, %fi
  %u_vp = getelementptr i64, ptr %u_new, i64 %u_voff
  store i64 %val, ptr %u_vp, align 8
  %u_i = ptrtoint ptr %u_new to i64
  %u_term = or i64 %u_i, 2
  ret i64 %u_term

insert_new:
  %new_sz = add i64 %sz, 1
  %nsz2 = shl i64 %new_sz, 1
  %n_arity = add i64 %nsz2, 1
  %n_words = add i64 %n_arity, 1
  %n_new = call ptr @heap_alloc(ptr %proc, i64 %n_words)
  %n_shl = shl i64 %n_arity, 6
  %n_hdr = or i64 %n_shl, 44
  store i64 %n_hdr, ptr %n_new, align 8
  %nszp = getelementptr i64, ptr %n_new, i64 1
  store i64 %new_sz, ptr %nszp, align 8
  ; Copy existing keys and values
  br label %copy_kv
copy_kv:
  %ci = phi i64 [ 0, %insert_new ], [ %ci_next, %copy_kv_body ]
  %ccmp = icmp slt i64 %ci, %sz
  br i1 %ccmp, label %copy_kv_body, label %append_kv
copy_kv_body:
  %ok_off = add i64 2, %ci
  %ov_base = add i64 2, %sz
  %ov_off = add i64 %ov_base, %ci
  %nv_base = add i64 2, %new_sz
  %nv_off = add i64 %nv_base, %ci
  %ckp = getelementptr i64, ptr %mp, i64 %ok_off
  %cvp = getelementptr i64, ptr %mp, i64 %ov_off
  %ck = load i64, ptr %ckp, align 8
  %cv = load i64, ptr %cvp, align 8
  %nkp = getelementptr i64, ptr %n_new, i64 %ok_off
  %nvp = getelementptr i64, ptr %n_new, i64 %nv_off
  store i64 %ck, ptr %nkp, align 8
  store i64 %cv, ptr %nvp, align 8
  %ci_next = add i64 %ci, 1
  br label %copy_kv
append_kv:
  %ak_off = add i64 2, %sz
  %av_base = add i64 2, %new_sz
  %av_off = add i64 %av_base, %sz
  %akp = getelementptr i64, ptr %n_new, i64 %ak_off
  %avp = getelementptr i64, ptr %n_new, i64 %av_off
  store i64 %key, ptr %akp, align 8
  store i64 %val, ptr %avp, align 8
  %n_i = ptrtoint ptr %n_new to i64
  %n_term = or i64 %n_i, 2
  ret i64 %n_term
}

; =============================================================================
; Term Printer (@term_print)
; =============================================================================

@.str_nil   = private unnamed_addr constant [2 x i8] c"[]"
@.str_pid0  = private unnamed_addr constant [3 x i8] c"<0."
@.str_pid1  = private unnamed_addr constant [3 x i8] c".0>"
@.str_fun   = private unnamed_addr constant [8 x i8] c"#Fun<fn>"
@.str_ref   = private unnamed_addr constant [9 x i8] c"#Ref<ref>"
@.str_port  = private unnamed_addr constant [10 x i8] c"#Port<0.0>"
@.str_map0  = private unnamed_addr constant [2 x i8] c"#{"
@.str_arrow = private unnamed_addr constant [4 x i8] c" => "
@.str_bin0  = private unnamed_addr constant [2 x i8] c"<<"
@.str_bin1  = private unnamed_addr constant [2 x i8] c">>"

define void @term_print_int(i64 %val) {
entry:
  %buf = alloca [32 x i8], align 1
  %is_zero = icmp eq i64 %val, 0
  br i1 %is_zero, label %print_zero, label %check_neg
print_zero:
  call void @hal_putc(i8 48)
  ret void
check_neg:
  %is_neg = icmp slt i64 %val, 0
  br i1 %is_neg, label %do_neg, label %start_loop
do_neg:
  call void @hal_putc(i8 45)
  %abs_v = sub i64 0, %val
  br label %start_loop
start_loop:
  %v0 = phi i64 [ %val, %check_neg ], [ %abs_v, %do_neg ]
  br label %digit_loop
digit_loop:
  %v = phi i64 [ %v0, %start_loop ], [ %q, %digit_body ]
  %pos = phi i64 [ 31, %start_loop ], [ %pos_next, %digit_body ]
  %nz = icmp ugt i64 %v, 0
  br i1 %nz, label %digit_body, label %emit
digit_body:
  %q = udiv i64 %v, 10
  %r = urem i64 %v, 10
  %ch = add i64 %r, 48
  %ch8 = trunc i64 %ch to i8
  %p = getelementptr [32 x i8], ptr %buf, i64 0, i64 %pos
  store i8 %ch8, ptr %p, align 1
  %pos_next = sub i64 %pos, 1
  br label %digit_loop
emit:
  %start_idx = add i64 %pos, 1
  %len = sub i64 32, %start_idx
  %sp = getelementptr [32 x i8], ptr %buf, i64 0, i64 %start_idx
  %w = call i64 @hal_write(ptr %sp, i64 %len)
  ret void
}

define void @term_print_float(double %val) {
entry:
  %is_neg = fcmp olt double %val, 0.0
  br i1 %is_neg, label %do_neg, label %pos_val
do_neg:
  call void @hal_putc(i8 45)
  %neg_v = fneg double %val
  br label %pos_val
pos_val:
  %v = phi double [ %val, %entry ], [ %neg_v, %do_neg ]
  %int_part = fptosi double %v to i64
  call void @term_print_int(i64 %int_part)
  call void @hal_putc(i8 46)
  %int_f = sitofp i64 %int_part to double
  %frac = fsub double %v, %int_f
  %scaled = fmul double %frac, 1000000.0
  %frac_i = fptosi double %scaled to i64
  ; Print 6 fractional digits with leading zeros
  br label %floop
floop:
  %div = phi i64 [ 100000, %pos_val ], [ %div_next, %fbody ]
  %rem = phi i64 [ %frac_i, %pos_val ], [ %rem_next, %fbody ]
  %ok = icmp sgt i64 %div, 0
  br i1 %ok, label %fbody, label %fdone
fbody:
  %d = sdiv i64 %rem, %div
  %rem_next = srem i64 %rem, %div
  %d48 = add i64 %d, 48
  %c = trunc i64 %d48 to i8
  call void @hal_putc(i8 %c)
  %div_next = sdiv i64 %div, 10
  br label %floop
fdone:
  ret void
}

define void @term_print(i64 %term) {
entry:
  %pt = and i64 %term, 3
  switch i64 %pt, label %p_imm [
    i64 1, label %p_list
    i64 2, label %p_boxed
  ]

p_imm:
  %im1 = and i64 %term, 15
  switch i64 %im1, label %p_im2 [
    i64 15, label %p_small
    i64 3,  label %p_pid
    i64 7,  label %p_port
  ]
p_small:
  %iv = ashr i64 %term, 4
  call void @term_print_int(i64 %iv)
  ret void
p_pid:
  %pid_n = lshr i64 %term, 4
  %w1 = call i64 @hal_write(ptr @.str_pid0, i64 3)
  call void @term_print_int(i64 %pid_n)
  %w2 = call i64 @hal_write(ptr @.str_pid1, i64 3)
  ret void
p_port:
  %wp = call i64 @hal_write(ptr @.str_port, i64 10)
  ret void
p_im2:
  %im2 = and i64 %term, 63
  %is_nil = icmp eq i64 %im2, 59
  br i1 %is_nil, label %p_nil, label %p_chk_iref
p_chk_iref:
  %is_iref = icmp eq i64 %im2, 43
  br i1 %is_iref, label %p_ref, label %p_atom
p_nil:
  %wn = call i64 @hal_write(ptr @.str_nil, i64 2)
  ret void
p_atom:
  %alen_slot = alloca i64, align 8
  %aptr = call ptr @atom_name(i64 %term, ptr %alen_slot)
  %has_a = icmp ne ptr %aptr, null
  br i1 %has_a, label %do_atom, label %ret_void
do_atom:
  %alen = load i64, ptr %alen_slot, align 8
  %wa = call i64 @hal_write(ptr %aptr, i64 %alen)
  ret void

p_list:
  call void @hal_putc(i8 91) ; '['
  br label %list_loop
list_loop:
  %cur = phi i64 [ %term, %p_list ], [ %tl, %list_comma ]
  %laddr = and i64 %cur, -4
  %lp = inttoptr i64 %laddr to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  call void @term_print(i64 %hd)
  %tl_is_nil = icmp eq i64 %tl, 59
  br i1 %tl_is_nil, label %list_end, label %list_chk_cons
list_chk_cons:
  %tl_pt = and i64 %tl, 3
  %tl_is_list = icmp eq i64 %tl_pt, 1
  br i1 %tl_is_list, label %list_comma, label %list_improper
list_comma:
  call void @hal_putc(i8 44) ; ','
  br label %list_loop
list_improper:
  call void @hal_putc(i8 124) ; '|'
  call void @term_print(i64 %tl)
  br label %list_end
list_end:
  call void @hal_putc(i8 93) ; ']'
  ret void

p_boxed:
  %baddr = and i64 %term, -4
  %bp = inttoptr i64 %baddr to ptr
  %hdr = load i64, ptr %bp, align 8
  %st = and i64 %hdr, 63
  switch i64 %st, label %p_bin [
    i64 0,  label %p_tuple
    i64 8,  label %p_big
    i64 12, label %p_big
    i64 16, label %p_ref
    i64 20, label %p_fun
    i64 24, label %p_float
    i64 44, label %p_map
  ]
p_big:
  %pbig_buf = alloca [4096 x i8], align 1
  %pbig_len = call i64 @bignum_to_chars(i64 %term, i64 10, ptr %pbig_buf, i64 4096)
  %pbig_ok = icmp sgt i64 %pbig_len, 0
  br i1 %pbig_ok, label %p_big_w, label %p_big_done
p_big_w:
  call i64 @hal_write(ptr %pbig_buf, i64 %pbig_len)
  br label %p_big_done
p_big_done:
  ret void
p_tuple:
  call void @hal_putc(i8 123) ; '{'
  %tarity = lshr i64 %hdr, 6
  br label %tup_loop
tup_loop:
  %ti = phi i64 [ 1, %p_tuple ], [ %ti_next, %tup_next ]
  %tcmp = icmp sle i64 %ti, %tarity
  br i1 %tcmp, label %tup_elem, label %tup_end
tup_elem:
  %not_first = icmp sgt i64 %ti, 1
  br i1 %not_first, label %tup_comma, label %tup_val
tup_comma:
  call void @hal_putc(i8 44)
  br label %tup_val
tup_val:
  %evp = getelementptr i64, ptr %bp, i64 %ti
  %ev = load i64, ptr %evp, align 8
  call void @term_print(i64 %ev)
  br label %tup_next
tup_next:
  %ti_next = add i64 %ti, 1
  br label %tup_loop
tup_end:
  call void @hal_putc(i8 125) ; '}'
  ret void

p_float:
  %fbp = getelementptr i64, ptr %bp, i64 1
  %fbits = load i64, ptr %fbp, align 8
  %fval = bitcast i64 %fbits to double
  call void @term_print_float(double %fval)
  ret void

p_fun:
  %wf = call i64 @hal_write(ptr @.str_fun, i64 8)
  ret void

p_ref:
  %wr = call i64 @hal_write(ptr @.str_ref, i64 9)
  ret void

p_map:
  %wm0 = call i64 @hal_write(ptr @.str_map0, i64 2)
  %mszp = getelementptr i64, ptr %bp, i64 1
  %msz = load i64, ptr %mszp, align 8
  br label %map_loop
map_loop:
  %mi = phi i64 [ 0, %p_map ], [ %mi_next, %map_next ]
  %mcmp = icmp slt i64 %mi, %msz
  br i1 %mcmp, label %map_elem, label %map_end
map_elem:
  %m_nf = icmp sgt i64 %mi, 0
  br i1 %m_nf, label %map_comma, label %map_kv
map_comma:
  call void @hal_putc(i8 44)
  br label %map_kv
map_kv:
  %mk_off = add i64 2, %mi
  %mv_base = add i64 2, %msz
  %mv_off = add i64 %mv_base, %mi
  %mkp = getelementptr i64, ptr %bp, i64 %mk_off
  %mvp = getelementptr i64, ptr %bp, i64 %mv_off
  %mk = load i64, ptr %mkp, align 8
  %mv = load i64, ptr %mvp, align 8
  call void @term_print(i64 %mk)
  %wa2 = call i64 @hal_write(ptr @.str_arrow, i64 4)
  call void @term_print(i64 %mv)
  br label %map_next
map_next:
  %mi_next = add i64 %mi, 1
  br label %map_loop
map_end:
  call void @hal_putc(i8 125)
  ret void

p_bin:
  %wb0 = call i64 @hal_write(ptr @.str_bin0, i64 2)
  %bszp = getelementptr i64, ptr %bp, i64 1
  %bit_sz = load i64, ptr %bszp, align 8
  %byte_sz = lshr i64 %bit_sz, 3
  %bdata = call ptr @term_bin_data(i64 %term)
  br label %bin_loop
bin_loop:
  %bi = phi i64 [ 0, %p_bin ], [ %bi_next, %bin_next ]
  %bcmp = icmp slt i64 %bi, %byte_sz
  br i1 %bcmp, label %bin_elem, label %bin_end
bin_elem:
  %b_nf = icmp sgt i64 %bi, 0
  br i1 %b_nf, label %bin_comma, label %bin_val
bin_comma:
  call void @hal_putc(i8 44)
  br label %bin_val
bin_val:
  %bchp = getelementptr i8, ptr %bdata, i64 %bi
  %bch = load i8, ptr %bchp, align 1
  %bch64 = zext i8 %bch to i64
  call void @term_print_int(i64 %bch64)
  br label %bin_next
bin_next:
  %bi_next = add i64 %bi, 1
  br label %bin_loop
bin_end:
  %wb1 = call i64 @hal_write(ptr @.str_bin1, i64 2)
  ret void

ret_void:
  ret void
}
