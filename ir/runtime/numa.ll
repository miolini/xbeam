; =============================================================================
; xbeam SMP/NUMA Runtime — Multi-NUMA Topology & Memory Allocator (Pure LLVM IR)
; =============================================================================
; Target-independent LLVM 23 IR (opaque pointers, no target triple/datalayout).
; Adheres strictly to docs/ABI.md.

%struct.NumaNode = type {
  i64,            ; 0 (+0)  node_id           - 0-based NUMA node ID
  i64,            ; 1 (+8)  cpu_count         - CPUs belonging to this node
  ptr,            ; 2 (+16) schedulers        - array of %struct.Scheduler*
  ptr,            ; 3 (+24) mem_pool          - NUMA-local free page list head
  i64,            ; 4 (+32) mem_pool_lock     - atomic spinlock
  i64,            ; 5 (+40) alloc_pages_total - pages allocated on this node
  i64,            ; 6 (+48) proc_count        - active processes homed on this node
  i64             ; 7 (+56) reserved          - free page pool count
}

; Per-NUMA-node bump/slab allocator state (64 bytes)
%struct.NumaSlab = type {
  ptr,            ; 0 (+0)  cur_page          - current bump arena chunk ptr
  i64,            ; 1 (+8)  cur_offset        - current byte offset (0..cur_cap)
  i64,            ; 2 (+16) lock              - atomic spinlock
  ptr,            ; 3 (+24) msg_free_head     - %struct.Message* freelist
  i64,            ; 4 (+32) msg_free_lock     - spinlock for msg freelist
  i64,            ; 5 (+40) msg_free_count    - number of cached free messages
  i64,            ; 6 (+48) alloc_bytes_total - total slab bytes allocated
  i64             ; 7 (+56) cur_cap           - current arena chunk capacity in bytes
}

; HAL declarations (docs/ABI.md section 4.1)
declare ptr  @hal_alloc_pages(i64 %num_pages, i64 %numa_node)
declare void @hal_free_pages(ptr %addr, i64 %num_pages)
declare i64  @hal_cpu_count()
declare i64  @hal_numa_node_count()
declare i64  @hal_cpu_to_numa(i64 %cpu_id)
declare void @hal_yield()
declare i64  @hal_write(ptr %buf, i64 %len)

; =============================================================================
; Global NUMA Topology & Stats (up to 64 NUMA nodes, 64 CPUs)
; =============================================================================

@g_numa_node_count = global i64 1, align 8
@g_numa_cpu_count  = global i64 1, align 8
@g_numa_nodes      = global [64 x %struct.NumaNode] zeroinitializer, align 8
@g_numa_slabs      = global [64 x %struct.NumaSlab] zeroinitializer, align 8
@g_cpu_to_numa     = global [64 x i64] zeroinitializer, align 8
; Distance matrix: 64 x 64 (row * 64 + col), local = 10, remote = 20 + 10*(|a-b|-1)
@g_numa_distance   = global [4096 x i64] zeroinitializer, align 8

; Global NUMA allocation & migration statistics
@g_numa_local_allocs  = global i64 0, align 8
@g_numa_remote_allocs = global i64 0, align 8
@g_numa_migrations    = global i64 0, align 8

; Diagnostic strings
@.str_numa_hdr  = private unnamed_addr constant [22 x i8] c"[xbeam] NUMA stats: \0A\00"
@.str_nodes     = private unnamed_addr constant [9 x i8]  c"  nodes=\00"
@.str_local     = private unnamed_addr constant [14 x i8] c" local_alloc=\00"
@.str_remote    = private unnamed_addr constant [15 x i8] c" remote_alloc=\00"
@.str_mig       = private unnamed_addr constant [13 x i8] c" migrations=\00"
@.str_nl        = private unnamed_addr constant [1 x i8]  c"\0A"

; =============================================================================
; Internal Helpers: Spinlock & Safe No-Builtin Memory Zero
; =============================================================================

define internal void @numa_spin_lock(ptr %lock_ptr) #0 {
entry:
  br label %try_lock

try_lock:
  %old = atomicrmw xchg ptr %lock_ptr, i64 1 acquire, align 8
  %acquired = icmp eq i64 %old, 0
  br i1 %acquired, label %done, label %spin

spin:
  %val = load atomic i64, ptr %lock_ptr monotonic, align 8
  %is_free = icmp eq i64 %val, 0
  br i1 %is_free, label %try_lock, label %spin

done:
  ret void
}

define internal void @numa_spin_unlock(ptr %lock_ptr) #0 {
entry:
  store atomic i64 0, ptr %lock_ptr release, align 8
  ret void
}

define void @rt_memzero(ptr %dst, i64 %bytes) #0 {
entry:
  %is_null = icmp eq ptr %dst, null
  %is_le0 = icmp sle i64 %bytes, 0
  %skip = or i1 %is_null, %is_le0
  br i1 %skip, label %done, label %word_check

word_check:
  %nwords = lshr i64 %bytes, 3
  %has_words = icmp ugt i64 %nwords, 0
  br i1 %has_words, label %word_loop, label %byte_init

word_loop:
  %wi = phi i64 [ 0, %word_check ], [ %wi_next, %word_loop ]
  %wptr = getelementptr inbounds i64, ptr %dst, i64 %wi
  store i64 0, ptr %wptr, align 8
  %wi_next = add nuw i64 %wi, 1
  %wcond = icmp ult i64 %wi_next, %nwords
  br i1 %wcond, label %word_loop, label %byte_init

byte_init:
  %done_bytes = shl i64 %nwords, 3
  %rem = sub i64 %bytes, %done_bytes
  %has_rem = icmp ugt i64 %rem, 0
  br i1 %has_rem, label %byte_loop, label %done

byte_loop:
  %bi = phi i64 [ %done_bytes, %byte_init ], [ %bi_next, %byte_loop ]
  %bptr = getelementptr inbounds i8, ptr %dst, i64 %bi
  store i8 0, ptr %bptr, align 1
  %bi_next = add nuw i64 %bi, 1
  %bcond = icmp ult i64 %bi_next, %bytes
  br i1 %bcond, label %byte_loop, label %done

done:
  ret void
}

define void @rt_memcpy(ptr %dst, ptr %src, i64 %bytes) #0 {
entry:
  %d_null = icmp eq ptr %dst, null
  %s_null = icmp eq ptr %src, null
  %is_le0 = icmp sle i64 %bytes, 0
  %bad1 = or i1 %d_null, %s_null
  %skip = or i1 %bad1, %is_le0
  br i1 %skip, label %done, label %byte_loop

byte_loop:
  %i = phi i64 [ 0, %entry ], [ %i_next, %byte_loop ]
  %sp = getelementptr inbounds i8, ptr %src, i64 %i
  %dp = getelementptr inbounds i8, ptr %dst, i64 %i
  %v = load i8, ptr %sp, align 1
  store i8 %v, ptr %dp, align 1
  %i_next = add nuw i64 %i, 1
  %cond = icmp ult i64 %i_next, %bytes
  br i1 %cond, label %byte_loop, label %done

done:
  ret void
}

; =============================================================================
; NUMA Topology Initialization
; =============================================================================

define i64 @numa_init() #0 {
entry:
  ; Reset global stats
  store atomic i64 0, ptr @g_numa_local_allocs release, align 8
  store atomic i64 0, ptr @g_numa_remote_allocs release, align 8
  store atomic i64 0, ptr @g_numa_migrations release, align 8

  ; Query HAL for NUMA node count (clamp to [1, 64])
  %raw_nodes = call i64 @hal_numa_node_count()
  %nodes_lt1 = icmp slt i64 %raw_nodes, 1
  %nodes_c1  = select i1 %nodes_lt1, i64 1, i64 %raw_nodes
  %nodes_gt64 = icmp sgt i64 %nodes_c1, 64
  %nnodes = select i1 %nodes_gt64, i64 64, i64 %nodes_c1
  store i64 %nnodes, ptr @g_numa_node_count, align 8

  ; Query HAL for CPU count (clamp to [1, 64])
  %raw_cpus = call i64 @hal_cpu_count()
  %cpus_lt1 = icmp slt i64 %raw_cpus, 1
  %cpus_c1  = select i1 %cpus_lt1, i64 1, i64 %raw_cpus
  %cpus_gt64 = icmp sgt i64 %cpus_c1, 64
  %ncpus = select i1 %cpus_gt64, i64 64, i64 %cpus_c1
  store i64 %ncpus, ptr @g_numa_cpu_count, align 8

  ; Initialize each %struct.NumaNode and %struct.NumaSlab
  br label %init_node_loop

init_node_loop:
  %ni = phi i64 [ 0, %entry ], [ %ni_next, %init_node_loop ]
  %node_ptr = getelementptr inbounds [64 x %struct.NumaNode], ptr @g_numa_nodes, i64 0, i64 %ni
  call void @rt_memzero(ptr %node_ptr, i64 64)
  %id_ptr = getelementptr inbounds %struct.NumaNode, ptr %node_ptr, i64 0, i32 0
  store i64 %ni, ptr %id_ptr, align 8

  %slab_ptr = getelementptr inbounds [64 x %struct.NumaSlab], ptr @g_numa_slabs, i64 0, i64 %ni
  call void @rt_memzero(ptr %slab_ptr, i64 64)

  %ni_next = add nuw i64 %ni, 1
  %ni_cond = icmp ult i64 %ni_next, %nnodes
  br i1 %ni_cond, label %init_node_loop, label %init_cpu_map

init_cpu_map:
  br label %cpu_loop

cpu_loop:
  %ci = phi i64 [ 0, %init_cpu_map ], [ %ci_next, %cpu_loop ]
  %raw_nid = call i64 @hal_cpu_to_numa(i64 %ci)
  %nid_neg = icmp slt i64 %raw_nid, 0
  %nid_oob = icmp sge i64 %raw_nid, %nnodes
  %nid_bad = or i1 %nid_neg, %nid_oob
  %nid_mod = urem i64 %ci, %nnodes
  %nid = select i1 %nid_bad, i64 %nid_mod, i64 %raw_nid

  %map_slot = getelementptr inbounds [64 x i64], ptr @g_cpu_to_numa, i64 0, i64 %ci
  store i64 %nid, ptr %map_slot, align 8

  ; Increment node->cpu_count
  %cnode_ptr = getelementptr inbounds [64 x %struct.NumaNode], ptr @g_numa_nodes, i64 0, i64 %nid
  %ccnt_ptr = getelementptr inbounds %struct.NumaNode, ptr %cnode_ptr, i64 0, i32 1
  %old_ccnt = load i64, ptr %ccnt_ptr, align 8
  %new_ccnt = add i64 %old_ccnt, 1
  store i64 %new_ccnt, ptr %ccnt_ptr, align 8

  %ci_next = add nuw i64 %ci, 1
  %ci_cond = icmp ult i64 %ci_next, %ncpus
  br i1 %ci_cond, label %cpu_loop, label %init_dist_outer

init_dist_outer:
  br label %dist_i_loop

dist_i_loop:
  %di = phi i64 [ 0, %init_dist_outer ], [ %di_next, %dist_i_latch ]
  br label %dist_j_loop

dist_j_loop:
  %dj = phi i64 [ 0, %dist_i_loop ], [ %dj_next, %dist_j_loop ]
  %same = icmp eq i64 %di, %dj
  %diff_raw = sub i64 %di, %dj
  %is_neg = icmp slt i64 %diff_raw, 0
  %neg_diff = sub i64 0, %diff_raw
  %abs_diff = select i1 %is_neg, i64 %neg_diff, i64 %diff_raw
  %scaled = mul i64 %abs_diff, 10
  %remote_dist = add i64 10, %scaled
  %dist = select i1 %same, i64 10, i64 %remote_dist

  %row_off = shl i64 %di, 6
  %idx = add i64 %row_off, %dj
  %dptr = getelementptr inbounds [4096 x i64], ptr @g_numa_distance, i64 0, i64 %idx
  store i64 %dist, ptr %dptr, align 8

  %dj_next = add nuw i64 %dj, 1
  %dj_cond = icmp ult i64 %dj_next, %nnodes
  br i1 %dj_cond, label %dist_j_loop, label %dist_i_latch

dist_i_latch:
  %di_next = add nuw i64 %di, 1
  %di_cond = icmp ult i64 %di_next, %nnodes
  br i1 %di_cond, label %dist_i_loop, label %done

done:
  ret i64 %nnodes
}

; =============================================================================
; NUMA Query Functions
; =============================================================================

define i64 @numa_node_count() #0 {
entry:
  %n = load i64, ptr @g_numa_node_count, align 8
  ret i64 %n
}

define i64 @numa_cpu_to_node(i64 %cpu_id) #0 {
entry:
  %ncpus = load i64, ptr @g_numa_cpu_count, align 8
  %neg = icmp slt i64 %cpu_id, 0
  %oob = icmp sge i64 %cpu_id, %ncpus
  %bad = or i1 %neg, %oob
  br i1 %bad, label %fallback, label %lookup

fallback:
  %nnodes = load i64, ptr @g_numa_node_count, align 8
  %m = urem i64 %cpu_id, %nnodes
  ret i64 %m

lookup:
  %slot = getelementptr inbounds [64 x i64], ptr @g_cpu_to_numa, i64 0, i64 %cpu_id
  %nid = load i64, ptr %slot, align 8
  ret i64 %nid
}

define i64 @numa_distance(i64 %node_a, i64 %node_b) #0 {
entry:
  %nnodes = load i64, ptr @g_numa_node_count, align 8
  %a_ok = icmp ult i64 %node_a, %nnodes
  %b_ok = icmp ult i64 %node_b, %nnodes
  %ok = and i1 %a_ok, %b_ok
  br i1 %ok, label %lookup, label %default_dist

lookup:
  %row = shl i64 %node_a, 6
  %idx = add i64 %row, %node_b
  %dptr = getelementptr inbounds [4096 x i64], ptr @g_numa_distance, i64 0, i64 %idx
  %d = load i64, ptr %dptr, align 8
  ret i64 %d

default_dist:
  %eq = icmp eq i64 %node_a, %node_b
  %res = select i1 %eq, i64 10, i64 255
  ret i64 %res
}

define ptr @numa_get_node(i64 %node_id) #0 {
entry:
  %nnodes = load i64, ptr @g_numa_node_count, align 8
  %valid = icmp ult i64 %node_id, %nnodes
  %safe_id = select i1 %valid, i64 %node_id, i64 0
  %ptr = getelementptr inbounds [64 x %struct.NumaNode], ptr @g_numa_nodes, i64 0, i64 %safe_id
  ret ptr %ptr
}

; =============================================================================
; NUMA-Aware Page Allocator (ABI: @numa_alloc_pages)
; =============================================================================

define ptr @numa_alloc_pages(i64 %numa_node, i64 %num_pages) #0 {
entry:
  %bad_sz = icmp sle i64 %num_pages, 0
  br i1 %bad_sz, label %ret_null, label %clamp_node

clamp_node:
  %nnodes = load i64, ptr @g_numa_node_count, align 8
  %valid = icmp ult i64 %numa_node, %nnodes
  %pref_node = select i1 %valid, i64 %numa_node, i64 0
  %node_ptr = getelementptr inbounds [64 x %struct.NumaNode], ptr @g_numa_nodes, i64 0, i64 %pref_node

  ; Fast path: single-page request checks NUMA-local free page list first
  %is_single = icmp eq i64 %num_pages, 1
  br i1 %is_single, label %try_pool, label %alloc_local_hal

try_pool:
  %lock_ptr = getelementptr inbounds %struct.NumaNode, ptr %node_ptr, i64 0, i32 4
  call void @numa_spin_lock(ptr %lock_ptr)
  %pool_ptr = getelementptr inbounds %struct.NumaNode, ptr %node_ptr, i64 0, i32 3
  %head = load ptr, ptr %pool_ptr, align 8
  %has_page = icmp ne ptr %head, null
  br i1 %has_page, label %pop_pool, label %pool_empty

pop_pool:
  ; First 8 bytes of a free page hold the next free page pointer
  %next = load ptr, ptr %head, align 8
  store ptr %next, ptr %pool_ptr, align 8
  %cnt_ptr = getelementptr inbounds %struct.NumaNode, ptr %node_ptr, i64 0, i32 7
  %cnt = load i64, ptr %cnt_ptr, align 8
  %cnt_dec = sub i64 %cnt, 1
  store i64 %cnt_dec, ptr %cnt_ptr, align 8
  call void @numa_spin_unlock(ptr %lock_ptr)
  ; Zero the recycled page before returning
  call void @rt_memzero(ptr %head, i64 4096)
  %loc1 = atomicrmw add ptr @g_numa_local_allocs, i64 1 monotonic, align 8
  ret ptr %head

pool_empty:
  call void @numa_spin_unlock(ptr %lock_ptr)
  br label %alloc_local_hal

alloc_local_hal:
  %p = call ptr @hal_alloc_pages(i64 %num_pages, i64 %pref_node)
  %p_nn = icmp ne ptr %p, null
  %p_nmf = icmp ne ptr %p, inttoptr (i64 -1 to ptr)
  %ok = and i1 %p_nn, %p_nmf
  br i1 %ok, label %local_ok, label %fallback_init

local_ok:
  %tot_ptr = getelementptr inbounds %struct.NumaNode, ptr %node_ptr, i64 0, i32 5
  %old_tot = atomicrmw add ptr %tot_ptr, i64 %num_pages monotonic, align 8
  %loc2 = atomicrmw add ptr @g_numa_local_allocs, i64 1 monotonic, align 8
  ret ptr %p

; Fallback: try nearest remote NUMA nodes in increasing distance order
fallback_init:
  %has_other = icmp ugt i64 %nnodes, 1
  br i1 %has_other, label %fallback_loop, label %ret_null

fallback_loop:
  %step = phi i64 [ 1, %fallback_init ], [ %step_next, %fallback_next ]
  ; Check (pref_node + step) % nnodes
  %sum = add i64 %pref_node, %step
  %cand = urem i64 %sum, %nnodes
  %rp = call ptr @hal_alloc_pages(i64 %num_pages, i64 %cand)
  %rp_nn = icmp ne ptr %rp, null
  %rp_nmf = icmp ne ptr %rp, inttoptr (i64 -1 to ptr)
  %rok = and i1 %rp_nn, %rp_nmf
  br i1 %rok, label %remote_ok, label %fallback_next

remote_ok:
  %rnode_ptr = getelementptr inbounds [64 x %struct.NumaNode], ptr @g_numa_nodes, i64 0, i64 %cand
  %rtot_ptr = getelementptr inbounds %struct.NumaNode, ptr %rnode_ptr, i64 0, i32 5
  %old_rtot = atomicrmw add ptr %rtot_ptr, i64 %num_pages monotonic, align 8
  %rem1 = atomicrmw add ptr @g_numa_remote_allocs, i64 1 monotonic, align 8
  ret ptr %rp

fallback_next:
  %step_next = add nuw i64 %step, 1
  %more = icmp ult i64 %step_next, %nnodes
  br i1 %more, label %fallback_loop, label %ret_null

ret_null:
  ret ptr null
}

define void @numa_free_pages(i64 %numa_node, ptr %addr, i64 %num_pages) #0 {
entry:
  %is_null = icmp eq ptr %addr, null
  %bad_sz = icmp sle i64 %num_pages, 0
  %skip = or i1 %is_null, %bad_sz
  br i1 %skip, label %done, label %check_single

check_single:
  %is_single = icmp eq i64 %num_pages, 1
  br i1 %is_single, label %cache_page, label %free_hal

cache_page:
  %nnodes = load i64, ptr @g_numa_node_count, align 8
  %valid = icmp ult i64 %numa_node, %nnodes
  %safe_node = select i1 %valid, i64 %numa_node, i64 0
  %node_ptr = getelementptr inbounds [64 x %struct.NumaNode], ptr @g_numa_nodes, i64 0, i64 %safe_node
  %lock_ptr = getelementptr inbounds %struct.NumaNode, ptr %node_ptr, i64 0, i32 4
  call void @numa_spin_lock(ptr %lock_ptr)

  ; Cap free page pool at 256 pages (1 MB) per NUMA node
  %cnt_ptr = getelementptr inbounds %struct.NumaNode, ptr %node_ptr, i64 0, i32 7
  %cnt = load i64, ptr %cnt_ptr, align 8
  %full = icmp uge i64 %cnt, 256
  br i1 %full, label %unlock_and_free, label %push_pool

push_pool:
  %pool_ptr = getelementptr inbounds %struct.NumaNode, ptr %node_ptr, i64 0, i32 3
  %head = load ptr, ptr %pool_ptr, align 8
  store ptr %head, ptr %addr, align 8
  store ptr %addr, ptr %pool_ptr, align 8
  %cnt_inc = add i64 %cnt, 1
  store i64 %cnt_inc, ptr %cnt_ptr, align 8
  call void @numa_spin_unlock(ptr %lock_ptr)
  ret void

unlock_and_free:
  call void @numa_spin_unlock(ptr %lock_ptr)
  br label %free_hal

free_hal:
  call void @hal_free_pages(ptr %addr, i64 %num_pages)
  br label %done

done:
  ret void
}

; =============================================================================
; Per-NUMA-Node Large-Arena Bump/Slab Allocator (2 MB chunks, 16-byte aligned)
; =============================================================================
; Handles Processes + 2 KB heaps, Messages, Links, DictNodes, and off-heap
; message fragments with zero per-object mmap syscalls (supports 1M+ procs).

define ptr @numa_alloc_bytes(i64 %numa_node, i64 %bytes) #0 {
entry:
  ; Reject negative sizes; clamp 0 to 16 bytes
  %is_neg = icmp slt i64 %bytes, 0
  br i1 %is_neg, label %ret_null_neg, label %round_sz

ret_null_neg:
  ret ptr null

round_sz:
  ; Round up to 16-byte alignment (guarded against signed overflow)
  %too_big = icmp ugt i64 %bytes, 1073741824
  br i1 %too_big, label %ret_null_neg, label %do_round

do_round:
  %b_plus = add i64 %bytes, 15
  %aligned = and i64 %b_plus, -16
  %is_zero = icmp eq i64 %aligned, 0
  %sz = select i1 %is_zero, i64 16, i64 %aligned

  ; Very large allocations (> 64 KB) go straight to page allocator
  %is_large = icmp ugt i64 %sz, 65536
  br i1 %is_large, label %alloc_large, label %alloc_slab

alloc_large:
  %p_plus = add i64 %sz, 4095
  %npages = lshr i64 %p_plus, 12
  %lp = call ptr @numa_alloc_pages(i64 %numa_node, i64 %npages)
  ret ptr %lp

alloc_slab:
  %nnodes = load i64, ptr @g_numa_node_count, align 8
  %valid = icmp ult i64 %numa_node, %nnodes
  %safe_node = select i1 %valid, i64 %numa_node, i64 0
  %slab = getelementptr inbounds [64 x %struct.NumaSlab], ptr @g_numa_slabs, i64 0, i64 %safe_node
  %lock_ptr = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 2
  call void @numa_spin_lock(ptr %lock_ptr)

  %page_ptr_slot = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 0
  %off_slot = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 1
  %cap_slot = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 7
  %cur_page = load ptr, ptr %page_ptr_slot, align 8
  %cur_off = load i64, ptr %off_slot, align 8
  %cur_cap = load i64, ptr %cap_slot, align 8

  %no_page = icmp eq ptr %cur_page, null
  %end_off = add i64 %cur_off, %sz
  %overflow = icmp ugt i64 %end_off, %cur_cap
  %need_new = or i1 %no_page, %overflow
  br i1 %need_new, label %refill_slab, label %bump

refill_slab:
  ; Try 2 MB (512 pages) arena chunk first; fall back to 256 KB (64 pages) -> 64 KB (16 pages)
  %chunk_2m = call ptr @numa_alloc_pages(i64 %safe_node, i64 512)
  %ok_2m = icmp ne ptr %chunk_2m, null
  br i1 %ok_2m, label %set_new_page, label %try_256k

try_256k:
  %chunk_256k = call ptr @numa_alloc_pages(i64 %safe_node, i64 64)
  %ok_256k = icmp ne ptr %chunk_256k, null
  br i1 %ok_256k, label %set_new_page, label %try_64k

try_64k:
  %chunk_64k = call ptr @numa_alloc_pages(i64 %safe_node, i64 16)
  %ok_64k = icmp ne ptr %chunk_64k, null
  br i1 %ok_64k, label %set_new_page, label %fail_unlock

set_new_page:
  %new_page = phi ptr [ %chunk_2m, %refill_slab ], [ %chunk_256k, %try_256k ], [ %chunk_64k, %try_64k ]
  %new_cap  = phi i64 [ 2097152, %refill_slab ], [ 262144, %try_256k ], [ 65536, %try_64k ]
  store ptr %new_page, ptr %page_ptr_slot, align 8
  store i64 %sz, ptr %off_slot, align 8
  store i64 %new_cap, ptr %cap_slot, align 8
  %tot_slot1 = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 6
  %old_b1 = load i64, ptr %tot_slot1, align 8
  %new_b1 = add i64 %old_b1, %sz
  store i64 %new_b1, ptr %tot_slot1, align 8
  call void @numa_spin_unlock(ptr %lock_ptr)
  ret ptr %new_page

bump:
  %res = getelementptr inbounds i8, ptr %cur_page, i64 %cur_off
  store i64 %end_off, ptr %off_slot, align 8
  %tot_slot2 = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 6
  %old_b2 = load i64, ptr %tot_slot2, align 8
  %new_b2 = add i64 %old_b2, %sz
  store i64 %new_b2, ptr %tot_slot2, align 8
  call void @numa_spin_unlock(ptr %lock_ptr)
  ret ptr %res

fail_unlock:
  call void @numa_spin_unlock(ptr %lock_ptr)
  ret ptr null
}

; =============================================================================
; Per-NUMA-Node %struct.Message (32-byte) Recycling Pool
; =============================================================================

define ptr @numa_alloc_msg(i64 %numa_node) #0 {
entry:
  %nnodes = load i64, ptr @g_numa_node_count, align 8
  %valid = icmp ult i64 %numa_node, %nnodes
  %safe_node = select i1 %valid, i64 %numa_node, i64 0
  %slab = getelementptr inbounds [64 x %struct.NumaSlab], ptr @g_numa_slabs, i64 0, i64 %safe_node
  %lock_ptr = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 4
  call void @numa_spin_lock(ptr %lock_ptr)

  %head_slot = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 3
  %head = load ptr, ptr %head_slot, align 8
  %has_free = icmp ne ptr %head, null
  br i1 %has_free, label %pop_msg, label %alloc_new

pop_msg:
  %next = load ptr, ptr %head, align 8
  store ptr %next, ptr %head_slot, align 8
  %cnt_slot = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 5
  %cnt = load i64, ptr %cnt_slot, align 8
  %cnt_dec = sub i64 %cnt, 1
  store i64 %cnt_dec, ptr %cnt_slot, align 8
  call void @numa_spin_unlock(ptr %lock_ptr)
  call void @rt_memzero(ptr %head, i64 32)
  ret ptr %head

alloc_new:
  call void @numa_spin_unlock(ptr %lock_ptr)
  %m = call ptr @numa_alloc_bytes(i64 %safe_node, i64 32)
  ret ptr %m
}

define void @numa_free_msg(i64 %numa_node, ptr %msg) #0 {
entry:
  %is_null = icmp eq ptr %msg, null
  br i1 %is_null, label %done, label %push

push:
  %nnodes = load i64, ptr @g_numa_node_count, align 8
  %valid = icmp ult i64 %numa_node, %nnodes
  %safe_node = select i1 %valid, i64 %numa_node, i64 0
  %slab = getelementptr inbounds [64 x %struct.NumaSlab], ptr @g_numa_slabs, i64 0, i64 %safe_node
  %lock_ptr = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 4
  call void @numa_spin_lock(ptr %lock_ptr)

  %cnt_slot = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 5
  %cnt = load i64, ptr %cnt_slot, align 8
  %full = icmp uge i64 %cnt, 4096
  br i1 %full, label %unlock, label %do_push

do_push:
  %head_slot = getelementptr inbounds %struct.NumaSlab, ptr %slab, i64 0, i32 3
  %head = load ptr, ptr %head_slot, align 8
  store ptr %head, ptr %msg, align 8
  store ptr %msg, ptr %head_slot, align 8
  %cnt_inc = add i64 %cnt, 1
  store i64 %cnt_inc, ptr %cnt_slot, align 8
  br label %unlock

unlock:
  call void @numa_spin_unlock(ptr %lock_ptr)
  br label %done

done:
  ret void
}

; =============================================================================
; NUMA Stats Tracking & Printing
; =============================================================================

define void @numa_record_migration() #0 {
entry:
  %old = atomicrmw add ptr @g_numa_migrations, i64 1 monotonic, align 8
  ret void
}

define void @numa_get_stats(ptr %out_local, ptr %out_remote, ptr %out_migrations) #0 {
entry:
  %loc = load atomic i64, ptr @g_numa_local_allocs monotonic, align 8
  %rem = load atomic i64, ptr @g_numa_remote_allocs monotonic, align 8
  %mig = load atomic i64, ptr @g_numa_migrations monotonic, align 8
  %p1 = icmp ne ptr %out_local, null
  br i1 %p1, label %s1, label %c2
s1:
  store i64 %loc, ptr %out_local, align 8
  br label %c2
c2:
  %p2 = icmp ne ptr %out_remote, null
  br i1 %p2, label %s2, label %c3
s2:
  store i64 %rem, ptr %out_remote, align 8
  br label %c3
c3:
  %p3 = icmp ne ptr %out_migrations, null
  br i1 %p3, label %s3, label %done
s3:
  store i64 %mig, ptr %out_migrations, align 8
  br label %done
done:
  ret void
}

define internal void @numa_print_u64(i64 %val) #0 {
entry:
  %buf = alloca [24 x i8], align 1
  %is_zero = icmp eq i64 %val, 0
  br i1 %is_zero, label %print_zero, label %loop_init

print_zero:
  store i8 48, ptr %buf, align 1
  %w0 = call i64 @hal_write(ptr %buf, i64 1)
  ret void

loop_init:
  br label %loop

loop:
  %cur = phi i64 [ %val, %loop_init ], [ %q, %loop ]
  %pos = phi i64 [ 24, %loop_init ], [ %pos_dec, %loop ]
  %pos_dec = sub i64 %pos, 1
  %rem = urem i64 %cur, 10
  %q = udiv i64 %cur, 10
  %ch = add i64 %rem, 48
  %ch8 = trunc i64 %ch to i8
  %p = getelementptr inbounds [24 x i8], ptr %buf, i64 0, i64 %pos_dec
  store i8 %ch8, ptr %p, align 1
  %more = icmp ne i64 %q, 0
  br i1 %more, label %loop, label %emit

emit:
  %start_ptr = getelementptr inbounds [24 x i8], ptr %buf, i64 0, i64 %pos_dec
  %len = sub i64 24, %pos_dec
  %w1 = call i64 @hal_write(ptr %start_ptr, i64 %len)
  ret void
}

define void @numa_print_stats() #0 {
entry:
  %nnodes = load i64, ptr @g_numa_node_count, align 8
  %loc = load atomic i64, ptr @g_numa_local_allocs monotonic, align 8
  %rem = load atomic i64, ptr @g_numa_remote_allocs monotonic, align 8
  %mig = load atomic i64, ptr @g_numa_migrations monotonic, align 8

  %w0 = call i64 @hal_write(ptr @.str_numa_hdr, i64 21)
  %w1 = call i64 @hal_write(ptr @.str_nodes, i64 8)
  call void @numa_print_u64(i64 %nnodes)
  %w2 = call i64 @hal_write(ptr @.str_local, i64 13)
  call void @numa_print_u64(i64 %loc)
  %w3 = call i64 @hal_write(ptr @.str_remote, i64 14)
  call void @numa_print_u64(i64 %rem)
  %w4 = call i64 @hal_write(ptr @.str_mig, i64 12)
  call void @numa_print_u64(i64 %mig)
  %w5 = call i64 @hal_write(ptr @.str_nl, i64 1)
  ret void
}

attributes #0 = { "no-builtins" }
