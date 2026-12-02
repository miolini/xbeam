; =============================================================================
; xbeam SMP/NUMA Runtime — Lightweight Process Lifecycle, Mailbox, Registry
; & Full OTP Primitives (Refs, Process Dictionary, Monitors, Links, Exit/2)
; =============================================================================
; Target-independent LLVM 23 IR (opaque pointers, no target triple/datalayout).
; Adheres strictly to docs/ABI.md.

%struct.Process = type {
  i64,            ; 0  (+0)    pid           - tagged local PID
  i64,            ; 1  (+8)    status        - 0=FREE, 1=RUNNABLE, 2=RUNNING, 3=WAITING, 4=EXITED, 5=SUSPENDED
  i64,            ; 2  (+16)   fcalls        - remaining reductions (default slice = 4000)
  i64,            ; 3  (+24)   flags         - bit0=trap_exit, bit1=exiting
  ptr,            ; 4  (+32)   heap          - active heap base
  ptr,            ; 5  (+40)   htop          - heap allocation cursor (grows up)
  ptr,            ; 6  (+48)   stop          - stack pointer (grows down from hend)
  ptr,            ; 7  (+56)   hend          - end of heap+stack region
  i64,            ; 8  (+64)   heap_sz       - total words in heap+stack
  ptr,            ; 9  (+72)   old_heap      - old-generation heap base
  ptr,            ; 10 (+80)   old_htop      - old-generation allocation cursor
  ptr,            ; 11 (+88)   old_hend      - old-generation end
  ptr,            ; 12 (+96)   cp            - continuation pointer (return address)
  ptr,            ; 13 (+104)  ip            - current instruction pointer (bytecode or JIT)
  ptr,            ; 14 (+112)  current_mod   - %struct.Module*
  i64,            ; 15 (+120)  arity         - live X register count across yields
  i64,            ; 16 (+128)  exc_class     - exception class atom (0 = none)
  i64,            ; 17 (+136)  exc_reason    - exception reason Eterm
  i64,            ; 18 (+144)  catches       - active catch depth
  ptr,            ; 19 (+152)  mbuf_head     - mailbox head (%struct.Message*)
  ptr,            ; 20 (+160)  mbuf_tail     - mailbox tail (%struct.Message*)
  ptr,            ; 21 (+168)  mbuf_save     - mailbox receive cursor (%struct.Message*)
  i64,            ; 22 (+176)  mbuf_lock     - atomic spinlock (0=unlocked, 1=locked)
  i64,            ; 23 (+184)  mbuf_len      - number of queued messages
  i64,            ; 24 (+192)  timeout_ns    - receive timeout deadline in ns (0 = none)
  ptr,            ; 25 (+200)  scheduler     - owning %struct.Scheduler*
  i64,            ; 26 (+208)  numa_node     - home NUMA node ID
  ptr,            ; 27 (+216)  rq_next       - next %struct.Process* in run queue
  ptr,            ; 28 (+224)  links         - linked/monitored PIDs list (%struct.LinkNode*)
  ptr,            ; 29 (+232)  pdict         - process dictionary list (%struct.DictNode*)
  [256 x i64],    ; 30 (+240)  xregs         - X0..X255 BEAM registers (2048 bytes)
  [16 x double]   ; 31 (+2288) fregs         - F0..F15 float registers (128 bytes)
}

%struct.Message = type {
  ptr,            ; 0 (+0)  next       - next %struct.Message*
  i64,            ; 1 (+8)  term       - tagged Eterm payload
  ptr,            ; 2 (+16) heap_base  - off-heap fragment base (or null)
  i64             ; 3 (+24) heap_words - size of off-heap fragment in words
}

%struct.NumaNode = type {
  i64,            ; 0 (+0)  node_id
  i64,            ; 1 (+8)  cpu_count
  ptr,            ; 2 (+16) schedulers
  ptr,            ; 3 (+24) mem_pool
  i64,            ; 4 (+32) mem_pool_lock
  i64,            ; 5 (+40) alloc_pages_total
  i64,            ; 6 (+48) proc_count
  i64             ; 7 (+56) reserved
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

; Internal link/monitor list node (32 bytes)
%struct.LinkNode = type {
  ptr,            ; 0 (+0)  next
  i64,            ; 1 (+8)  kind       - 0=link, 1=monitor_out, 2=monitor_in
  i64,            ; 2 (+16) target_pid - tagged PID
  i64             ; 3 (+24) ref_term   - monitor ref Eterm (0 for links)
}

; Internal process dictionary entry (24 bytes)
%struct.DictNode = type {
  ptr,            ; 0 (+0)  next
  i64,            ; 1 (+8)  key
  i64             ; 2 (+16) val
}

; External declarations: HAL & NUMA allocator (ir/runtime/numa.ll)
declare ptr  @hal_alloc_pages(i64 %num_pages, i64 %numa_node)
declare i64  @numa_node_count()
declare ptr  @numa_get_node(i64 %node_id)
declare ptr  @numa_alloc_pages(i64 %numa_node, i64 %num_pages)
declare void @numa_free_pages(i64 %numa_node, ptr %addr, i64 %num_pages)
declare ptr  @numa_alloc_bytes(i64 %numa_node, i64 %bytes)
declare ptr  @numa_alloc_msg(i64 %numa_node)
declare void @numa_free_msg(i64 %numa_node, ptr %msg)
declare void @rt_memzero(ptr %dst, i64 %bytes)

; External declarations: Scheduler (ir/runtime/scheduler.ll)
declare void @sched_enqueue(ptr %proc)

; External declarations: Core BEAM VM (ir/core/)
declare i64  @atom_intern(ptr %utf8, i64 %len)
declare ptr  @beam_find_export(i64 %mod_atom, i64 %fun_atom, i64 %arity)
declare ptr  @heap_alloc(ptr %proc, i64 %words)
declare i64  @term_compare(i64 %a, i64 %b)

; =============================================================================
; Global Process Table, Process Registry, Refs & Links Lock
; =============================================================================

; Dynamic lock-free PID -> %struct.Process* table:
; 2,097,152 slots (1 << 21, 16 MB via @hal_alloc_pages at boot; fallback 65536 -> 4096)
@g_proc_table_ptr      = global ptr null, align 8
@g_proc_table_cap      = global i64 4096, align 8
@g_proc_table_mask     = global i64 4095, align 8
@g_proc_table_fallback = global [4096 x ptr] zeroinitializer, align 8
@g_next_pid            = global i64 1, align 8
@g_next_ref            = global i64 1, align 8
@g_alive_procs         = global i64 0, align 8

; Process name registry (1024 entries: atom -> pid)
@g_reg_atoms   = global [1024 x i64] zeroinitializer, align 8
@g_reg_pids    = global [1024 x i64] zeroinitializer, align 8
@g_reg_lock    = global i64 0, align 8

; Global lock protecting cross-process links & monitors lists
@g_links_lock  = global i64 0, align 8

; Reclaiming Generational GC & ProcBin statistics
@g_gc_count           = global i64 0, align 8
@g_gc_minor_count     = global i64 0, align 8
@g_gc_major_count     = global i64 0, align 8
@g_gc_reclaimed_words = global i64 0, align 8
@g_procbin_allocs     = global i64 0, align 8
@g_procbin_frees      = global i64 0, align 8
@g_procbin_zerocopy   = global i64 0, align 8

; Cached atom 'process' for {'DOWN', Ref, process, Pid, Reason}
@g_atom_process = global i64 0, align 8
@.str_process   = private unnamed_addr constant [7 x i8] c"process"

; =============================================================================
; Internal Spinlock & Cached Atom Helpers
; =============================================================================

define internal void @proc_spin_lock(ptr %lock_ptr) #0 {
entry:
  br label %try_lock

try_lock:
  %old = atomicrmw xchg ptr %lock_ptr, i64 1 acquire, align 8
  %ok = icmp eq i64 %old, 0
  br i1 %ok, label %done, label %spin

spin:
  %v = load atomic i64, ptr %lock_ptr monotonic, align 8
  %free = icmp eq i64 %v, 0
  br i1 %free, label %try_lock, label %spin

done:
  ret void
}

define internal void @proc_spin_unlock(ptr %lock_ptr) #0 {
entry:
  store atomic i64 0, ptr %lock_ptr release, align 8
  ret void
}

define internal i64 @get_atom_process() #0 {
entry:
  %cached = load atomic i64, ptr @g_atom_process acquire, align 8
  %has = icmp ne i64 %cached, 0
  br i1 %has, label %ret_cached, label %intern

ret_cached:
  ret i64 %cached

intern:
  %a = call i64 @atom_intern(ptr @.str_process, i64 7)
  store atomic i64 %a, ptr @g_atom_process release, align 8
  ret i64 %a
}

; =============================================================================
; Initialization & Process Count
; =============================================================================

define void @proc_init() #0 {
entry:
  store atomic i64 1, ptr @g_next_pid release, align 8
  store atomic i64 1, ptr @g_next_ref release, align 8
  store atomic i64 0, ptr @g_alive_procs release, align 8
  store atomic i64 0, ptr @g_reg_lock release, align 8
  store atomic i64 0, ptr @g_links_lock release, align 8
  store atomic i64 0, ptr @g_atom_process release, align 8

  ; Allocate 2,097,152-slot (16 MB = 4096 pages) lock-free PID table if not yet allocated
  %existing = load ptr, ptr @g_proc_table_ptr, align 8
  %already = icmp ne ptr %existing, null
  br i1 %already, label %done, label %try_2m

try_2m:
  %t2m = call ptr @hal_alloc_pages(i64 4096, i64 0)
  %ok_2m = icmp ne ptr %t2m, null
  br i1 %ok_2m, label %set_2m, label %try_64k

set_2m:
  store ptr %t2m, ptr @g_proc_table_ptr, align 8
  store i64 2097152, ptr @g_proc_table_cap, align 8
  store i64 2097151, ptr @g_proc_table_mask, align 8
  br label %done

try_64k:
  %t64k = call ptr @hal_alloc_pages(i64 128, i64 0)
  %ok_64k = icmp ne ptr %t64k, null
  br i1 %ok_64k, label %set_64k, label %use_fallback

set_64k:
  store ptr %t64k, ptr @g_proc_table_ptr, align 8
  store i64 65536, ptr @g_proc_table_cap, align 8
  store i64 65535, ptr @g_proc_table_mask, align 8
  br label %done

use_fallback:
  store ptr @g_proc_table_fallback, ptr @g_proc_table_ptr, align 8
  store i64 4096, ptr @g_proc_table_cap, align 8
  store i64 4095, ptr @g_proc_table_mask, align 8
  br label %done

done:
  ret void
}

define i64 @proc_alive_count() #0 {
entry:
  %c = load atomic i64, ptr @g_alive_procs acquire, align 8
  ret i64 %c
}

; =============================================================================
; Unique Reference Generator (ABI: @proc_make_ref)
; =============================================================================
; Returns immediate reference: (ref_id << 6) | 0x2B (TAG_IMMED2_REF = 43)

define i64 @proc_make_ref() #0 {
entry:
  %id = atomicrmw add ptr @g_next_ref, i64 1 monotonic, align 8
  %sh = shl i64 %id, 6
  %ref = or i64 %sh, 43
  ret i64 %ref
}

; =============================================================================
; Process Dictionary (ABI: @proc_dict_get/put/erase/get_all)
; =============================================================================

define internal i1 @dict_key_eq(i64 %a, i64 %b) #0 {
entry:
  %same = icmp eq i64 %a, %b
  br i1 %same, label %ret_true, label %cmp

ret_true:
  ret i1 true

cmp:
  %c = call i64 @term_compare(i64 %a, i64 %b)
  %eq = icmp eq i64 %c, 0
  ret i1 %eq
}

define i64 @proc_dict_get(ptr %proc, i64 %key) #0 {
entry:
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %not_found, label %start

start:
  %pd_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 29
  %head = load ptr, ptr %pd_ptr, align 8
  br label %loop

loop:
  %cur = phi ptr [ %head, %start ], [ %next, %cont ]
  %end = icmp eq ptr %cur, null
  br i1 %end, label %not_found, label %check

check:
  %kp = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 1
  %k = load i64, ptr %kp, align 8
  %match = call i1 @dict_key_eq(i64 %k, i64 %key)
  br i1 %match, label %found, label %cont

found:
  %vp = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 2
  %v = load i64, ptr %vp, align 8
  ret i64 %v

cont:
  %np = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 0
  %next = load ptr, ptr %np, align 8
  br label %loop

not_found:
  ; ATOM_UNDEFINED = 0x10B = 267
  ret i64 267
}

define i64 @proc_dict_put(ptr %proc, i64 %key, i64 %val) #0 {
entry:
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %ret_undef, label %start

start:
  %pd_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 29
  %head = load ptr, ptr %pd_ptr, align 8
  br label %loop

loop:
  %cur = phi ptr [ %head, %start ], [ %next, %cont ]
  %end = icmp eq ptr %cur, null
  br i1 %end, label %insert, label %check

check:
  %kp = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 1
  %k = load i64, ptr %kp, align 8
  %match = call i1 @dict_key_eq(i64 %k, i64 %key)
  br i1 %match, label %replace, label %cont

replace:
  %vp = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 2
  %old = load i64, ptr %vp, align 8
  store i64 %val, ptr %vp, align 8
  ret i64 %old

cont:
  %np = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 0
  %next = load ptr, ptr %np, align 8
  br label %loop

insert:
  %n_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 26
  %nid = load i64, ptr %n_ptr, align 8
  %node = call ptr @numa_alloc_bytes(i64 %nid, i64 24)
  %ok = icmp ne ptr %node, null
  br i1 %ok, label %fill, label %ret_undef

fill:
  %old_head = load ptr, ptr %pd_ptr, align 8
  %f0 = getelementptr inbounds %struct.DictNode, ptr %node, i64 0, i32 0
  store ptr %old_head, ptr %f0, align 8
  %f1 = getelementptr inbounds %struct.DictNode, ptr %node, i64 0, i32 1
  store i64 %key, ptr %f1, align 8
  %f2 = getelementptr inbounds %struct.DictNode, ptr %node, i64 0, i32 2
  store i64 %val, ptr %f2, align 8
  store ptr %node, ptr %pd_ptr, align 8
  br label %ret_undef

ret_undef:
  ret i64 267
}

define i64 @proc_dict_erase(ptr %proc, i64 %key) #0 {
entry:
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %not_found, label %start

start:
  %pd_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 29
  %head = load ptr, ptr %pd_ptr, align 8
  br label %loop

loop:
  %cur = phi ptr [ %head, %start ], [ %next, %cont ]
  %prev_link = phi ptr [ %pd_ptr, %start ], [ %np, %cont ]
  %end = icmp eq ptr %cur, null
  br i1 %end, label %not_found, label %check

check:
  %kp = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 1
  %k = load i64, ptr %kp, align 8
  %match = call i1 @dict_key_eq(i64 %k, i64 %key)
  br i1 %match, label %found, label %cont

found:
  %f0 = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 0
  %after = load ptr, ptr %f0, align 8
  store ptr %after, ptr %prev_link, align 8
  %vp = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 2
  %old = load i64, ptr %vp, align 8
  ret i64 %old

cont:
  %np = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 0
  %next = load ptr, ptr %np, align 8
  br label %loop

not_found:
  ret i64 267
}

define i64 @proc_dict_get_all(ptr %proc) #0 {
entry:
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %ret_nil, label %start

ret_nil:
  ret i64 59

start:
  %pd_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 29
  %head = load ptr, ptr %pd_ptr, align 8
  br label %loop

loop:
  %cur = phi ptr [ %head, %start ], [ %next, %step ]
  %acc = phi i64 [ 59, %start ], [ %acc_next, %step ]
  %end = icmp eq ptr %cur, null
  br i1 %end, label %done, label %step

step:
  %kp = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 1
  %k = load i64, ptr %kp, align 8
  %vp = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 2
  %v = load i64, ptr %vp, align 8

  ; Allocate 5 words on proc heap: 3 words for {K, V} tuple + 2 words for cons cell
  %hp = call ptr @heap_alloc(ptr %proc, i64 5)
  ; Tuple header: arity=2 -> (2 << 6) | 0 = 128
  store i64 128, ptr %hp, align 8
  %t1 = getelementptr inbounds i64, ptr %hp, i64 1
  store i64 %k, ptr %t1, align 8
  %t2 = getelementptr inbounds i64, ptr %hp, i64 2
  store i64 %v, ptr %t2, align 8
  %tup_int = ptrtoint ptr %hp to i64
  %tup = or i64 %tup_int, 2

  %cons = getelementptr inbounds i64, ptr %hp, i64 3
  store i64 %tup, ptr %cons, align 8
  %cons_tl = getelementptr inbounds i64, ptr %hp, i64 4
  store i64 %acc, ptr %cons_tl, align 8
  %cons_int = ptrtoint ptr %cons to i64
  %acc_next = or i64 %cons_int, 1

  %np = getelementptr inbounds %struct.DictNode, ptr %cur, i64 0, i32 0
  %next = load ptr, ptr %np, align 8
  br label %loop

done:
  ret i64 %acc
}

; =============================================================================
; NUMA-Aware Placement Policy for Spawn
; =============================================================================

define internal i64 @proc_pick_numa_node(ptr %parent) #0 {
entry:
  %nnodes = call i64 @numa_node_count()
  %single = icmp ule i64 %nnodes, 1
  br i1 %single, label %ret_zero, label %check_parent

ret_zero:
  ret i64 0

check_parent:
  %no_parent = icmp eq ptr %parent, null
  br i1 %no_parent, label %ret_zero, label %scan_init

scan_init:
  %pnode_ptr = getelementptr inbounds %struct.Process, ptr %parent, i64 0, i32 26
  %pnode = load i64, ptr %pnode_ptr, align 8
  %pnode_struct = call ptr @numa_get_node(i64 %pnode)
  %pcnt_ptr = getelementptr inbounds %struct.NumaNode, ptr %pnode_struct, i64 0, i32 6
  %parent_cnt = load atomic i64, ptr %pcnt_ptr monotonic, align 8
  br label %scan_loop

scan_loop:
  %i = phi i64 [ 0, %scan_init ], [ %i_next, %scan_loop ]
  %best_node = phi i64 [ %pnode, %scan_init ], [ %best_node_next, %scan_loop ]
  %best_cnt = phi i64 [ %parent_cnt, %scan_init ], [ %best_cnt_next, %scan_loop ]

  %nstruct = call ptr @numa_get_node(i64 %i)
  %cnt_ptr = getelementptr inbounds %struct.NumaNode, ptr %nstruct, i64 0, i32 6
  %cnt = load atomic i64, ptr %cnt_ptr monotonic, align 8

  %is_less = icmp slt i64 %cnt, %best_cnt
  %best_node_next = select i1 %is_less, i64 %i, i64 %best_node
  %best_cnt_next = select i1 %is_less, i64 %cnt, i64 %best_cnt

  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, %nnodes
  br i1 %more, label %scan_loop, label %decide

decide:
  %threshold = add i64 %best_cnt_next, 1
  %should_balance = icmp sgt i64 %parent_cnt, %threshold
  %chosen = select i1 %should_balance, i64 %best_node_next, i64 %pnode
  ret i64 %chosen
}

; =============================================================================
; Process Lookup & Alive Check (ABI: @proc_lookup, @proc_is_alive)
; =============================================================================

define ptr @proc_lookup(i64 %pid) #0 {
entry:
  %tag = and i64 %pid, 15
  %is_pid = icmp eq i64 %tag, 3
  br i1 %is_pid, label %lookup, label %ret_null

lookup:
  %tbl = load ptr, ptr @g_proc_table_ptr, align 8
  %no_tbl = icmp eq ptr %tbl, null
  br i1 %no_tbl, label %ret_null, label %do_lookup

do_lookup:
  %mask = load i64, ptr @g_proc_table_mask, align 8
  %pid_num = lshr i64 %pid, 4
  %slot = and i64 %pid_num, %mask
  %slot_ptr = getelementptr inbounds ptr, ptr %tbl, i64 %slot
  %proc = load atomic ptr, ptr %slot_ptr acquire, align 8
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %ret_null, label %verify

verify:
  %p_pid_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 0
  %p_pid = load i64, ptr %p_pid_ptr, align 8
  %pid_match = icmp eq i64 %p_pid, %pid
  br i1 %pid_match, label %check_alive, label %ret_null

check_alive:
  %st_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 1
  %st = load atomic i64, ptr %st_ptr acquire, align 8
  %exited = icmp eq i64 %st, 4
  br i1 %exited, label %ret_null, label %ret_proc

ret_proc:
  ret ptr %proc

ret_null:
  ret ptr null
}

define i64 @proc_is_alive(i64 %pid) #0 {
entry:
  %p = call ptr @proc_lookup(i64 %pid)
  %alive = icmp ne ptr %p, null
  %res = zext i1 %alive to i64
  ret i64 %res
}

; =============================================================================
; Process Listing & Registered Listing (ABI: @proc_list_all, @proc_registered_all)
; =============================================================================

define i64 @proc_list_all(ptr %proc) #0 {
entry:
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %ret_nil, label %prep

ret_nil:
  ret i64 59

prep:
  %tbl = load ptr, ptr @g_proc_table_ptr, align 8
  %no_tbl = icmp eq ptr %tbl, null
  br i1 %no_tbl, label %ret_nil, label %calc_limit

calc_limit:
  %cap = load i64, ptr @g_proc_table_cap, align 8
  %max_pid = load atomic i64, ptr @g_next_pid monotonic, align 8
  %lt_cap = icmp ult i64 %max_pid, %cap
  %limit = select i1 %lt_cap, i64 %max_pid, i64 %cap
  %is_zero = icmp eq i64 %limit, 0
  br i1 %is_zero, label %ret_nil, label %loop

loop:
  %i = phi i64 [ 0, %calc_limit ], [ %i_next, %next ]
  %acc = phi i64 [ 59, %calc_limit ], [ %acc_next, %next ]
  %slot_ptr = getelementptr inbounds ptr, ptr %tbl, i64 %i
  %p = load atomic ptr, ptr %slot_ptr acquire, align 8
  %has = icmp ne ptr %p, null
  br i1 %has, label %check_st, label %skip

check_st:
  %st_ptr = getelementptr inbounds %struct.Process, ptr %p, i64 0, i32 1
  %st = load atomic i64, ptr %st_ptr monotonic, align 8
  %alive = icmp ne i64 %st, 4
  br i1 %alive, label %prepend, label %skip

prepend:
  %pid_ptr = getelementptr inbounds %struct.Process, ptr %p, i64 0, i32 0
  %pid = load i64, ptr %pid_ptr, align 8
  %cons = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 %pid, ptr %cons, align 8
  %tl = getelementptr inbounds i64, ptr %cons, i64 1
  store i64 %acc, ptr %tl, align 8
  %cint = ptrtoint ptr %cons to i64
  %new_acc = or i64 %cint, 1
  br label %next

skip:
  br label %next

next:
  %acc_next = phi i64 [ %new_acc, %prepend ], [ %acc, %skip ]
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, %limit
  br i1 %more, label %loop, label %done

done:
  ret i64 %acc_next
}

define i64 @proc_registered_all(ptr %proc) #0 {
entry:
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %ret_nil, label %collect

ret_nil:
  ret i64 59

collect:
  ; Snapshot registered atoms under lock into a stack buffer before heap_alloc
  %tmp = alloca [1024 x i64], align 8
  call void @proc_spin_lock(ptr @g_reg_lock)
  br label %scan_loop

scan_loop:
  %si = phi i64 [ 0, %collect ], [ %si_next, %scan_next ]
  %cnt = phi i64 [ 0, %collect ], [ %cnt_next, %scan_next ]
  %ap = getelementptr inbounds [1024 x i64], ptr @g_reg_atoms, i64 0, i64 %si
  %a = load i64, ptr %ap, align 8
  %has = icmp ne i64 %a, 0
  br i1 %has, label %save_atom, label %scan_next

save_atom:
  %dst = getelementptr inbounds [1024 x i64], ptr %tmp, i64 0, i64 %cnt
  store i64 %a, ptr %dst, align 8
  %cnt_inc = add i64 %cnt, 1
  br label %scan_next

scan_next:
  %cnt_next = phi i64 [ %cnt_inc, %save_atom ], [ %cnt, %scan_loop ]
  %si_next = add nuw i64 %si, 1
  %smore = icmp ult i64 %si_next, 1024
  br i1 %smore, label %scan_loop, label %unlock

unlock:
  call void @proc_spin_unlock(ptr @g_reg_lock)
  %empty = icmp eq i64 %cnt_next, 0
  br i1 %empty, label %ret_nil, label %build_loop

build_loop:
  %bi = phi i64 [ 0, %unlock ], [ %bi_next, %build_loop ]
  %acc = phi i64 [ 59, %unlock ], [ %acc_next, %build_loop ]
  %src = getelementptr inbounds [1024 x i64], ptr %tmp, i64 0, i64 %bi
  %atom = load i64, ptr %src, align 8
  %cons = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 %atom, ptr %cons, align 8
  %tl = getelementptr inbounds i64, ptr %cons, i64 1
  store i64 %acc, ptr %tl, align 8
  %cint = ptrtoint ptr %cons to i64
  %acc_next = or i64 %cint, 1
  %bi_next = add nuw i64 %bi, 1
  %bmore = icmp ult i64 %bi_next, %cnt_next
  br i1 %bmore, label %build_loop, label %done

done:
  ret i64 %acc_next
}

; =============================================================================
; Process Spawn (ABI: @proc_spawn)
; =============================================================================

define i64 @proc_spawn(ptr %parent, i64 %mod_atom, i64 %fun_atom, i64 %arity, ptr %args) #0 {
entry:
  %exp = call ptr @beam_find_export(i64 %mod_atom, i64 %fun_atom, i64 %arity)
  %no_exp = icmp eq ptr %exp, null
  br i1 %no_exp, label %ret_fail, label %alloc_pcb

alloc_pcb:
  %target_node = call i64 @proc_pick_numa_node(ptr %parent)

  ; Single NUMA-local slab allocation:
  ;   [0..2431]    %struct.Process (2416 bytes, 16-byte padded)
  ;   [2432..4479] Initial heap+stack (2048 bytes = 256 words; grows via @gc_collect)
  ; Zero-initialized by OS/HAL 2 MB arena pages — no full xregs/heap memset!
  %proc = call ptr @numa_alloc_bytes(i64 %target_node, i64 4480)
  %no_pcb = icmp eq ptr %proc, null
  br i1 %no_pcb, label %ret_fail, label %init_proc

init_proc:
  %heap = getelementptr inbounds i8, ptr %proc, i64 2432
  %hend = getelementptr inbounds i8, ptr %heap, i64 2048

  %pid_num = atomicrmw add ptr @g_next_pid, i64 1 monotonic, align 8
  %pid_shifted = shl i64 %pid_num, 4
  %pid = or i64 %pid_shifted, 3

  %f_pid = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 0
  store i64 %pid, ptr %f_pid, align 8

  %f_status = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 1
  store atomic i64 1, ptr %f_status release, align 8  ; 1 = RUNNABLE

  %f_fcalls = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 2
  store i64 4000, ptr %f_fcalls, align 8

  %f_heap = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 4
  store ptr %heap, ptr %f_heap, align 8
  %f_htop = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 5
  store ptr %heap, ptr %f_htop, align 8
  %f_stop = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 6
  store ptr %hend, ptr %f_stop, align 8
  %f_hend = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 7
  store ptr %hend, ptr %f_hend, align 8
  %f_heap_sz = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 8
  store i64 256, ptr %f_heap_sz, align 8

  %exp_mod_ptr = getelementptr inbounds %struct.Export, ptr %exp, i64 0, i32 4
  %exp_mod = load ptr, ptr %exp_mod_ptr, align 8
  %exp_code_ptr = getelementptr inbounds %struct.Export, ptr %exp, i64 0, i32 5
  %exp_code = load ptr, ptr %exp_code_ptr, align 8

  %f_cp = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 12
  store ptr null, ptr %f_cp, align 8
  %f_ip = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 13
  store ptr %exp_code, ptr %f_ip, align 8
  %f_mod = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 14
  store ptr %exp_mod, ptr %f_mod, align 8

  %f_arity = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 15
  store i64 %arity, ptr %f_arity, align 8

  %f_numa = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 26
  store i64 %target_node, ptr %f_numa, align 8

  %has_args = icmp ne ptr %args, null
  %pos_arity = icmp sgt i64 %arity, 0
  %do_copy = and i1 %has_args, %pos_arity
  br i1 %do_copy, label %copy_args_init, label %register_proc

copy_args_init:
  %gt_max = icmp sgt i64 %arity, 256
  %copy_cnt = select i1 %gt_max, i64 256, i64 %arity
  br label %copy_args_loop

copy_args_loop:
  %ai = phi i64 [ 0, %copy_args_init ], [ %ai_next, %copy_args_loop ]
  %src_arg_ptr = getelementptr inbounds i64, ptr %args, i64 %ai
  %arg_val = load i64, ptr %src_arg_ptr, align 8
  ; Deep-copy non-immediate spawn arguments into child's NUMA off-heap/slab
  %arg_copied = call i64 @proc_deep_copy_term(i64 %target_node, i64 %arg_val)
  %dst_xreg = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 30, i64 %ai
  store i64 %arg_copied, ptr %dst_xreg, align 8
  %ai_next = add nuw i64 %ai, 1
  %more_args = icmp ult i64 %ai_next, %copy_cnt
  br i1 %more_args, label %copy_args_loop, label %register_proc

register_proc:
  %tbl = load ptr, ptr @g_proc_table_ptr, align 8
  %mask = load i64, ptr @g_proc_table_mask, align 8
  %slot = and i64 %pid_num, %mask
  %slot_ptr = getelementptr inbounds ptr, ptr %tbl, i64 %slot
  store atomic ptr %proc, ptr %slot_ptr release, align 8

  %old_alive = atomicrmw add ptr @g_alive_procs, i64 1 seq_cst, align 8
  %node_struct = call ptr @numa_get_node(i64 %target_node)
  %ncnt_ptr = getelementptr inbounds %struct.NumaNode, ptr %node_struct, i64 0, i32 6
  %old_ncnt = atomicrmw add ptr %ncnt_ptr, i64 1 monotonic, align 8

  call void @sched_enqueue(ptr %proc)
  ret i64 %pid

ret_fail:
  ret i64 0
}

; =============================================================================
; Deep Term Copy for Cross-Process Messaging, Timers & Spawn Args
; =============================================================================

define internal i64 @term_copy_size(i64 %term) #0 {
entry:
  %ptag = and i64 %term, 3
  %is_list = icmp eq i64 %ptag, 1
  br i1 %is_list, label %size_list, label %check_boxed

check_boxed:
  %is_boxed = icmp eq i64 %ptag, 2
  br i1 %is_boxed, label %size_boxed, label %ret_zero

ret_zero:
  ret i64 0

size_list:
  br label %list_loop

list_loop:
  %cur = phi i64 [ %term, %size_list ], [ %tail, %list_cont ]
  %acc = phi i64 [ 0, %size_list ], [ %acc_next, %list_cont ]
  %cell_int = and i64 %cur, -4
  %cell_ptr = inttoptr i64 %cell_int to ptr
  %hd = load i64, ptr %cell_ptr, align 8
  %tl_ptr = getelementptr inbounds i64, ptr %cell_ptr, i64 1
  %tail = load i64, ptr %tl_ptr, align 8

  %hd_sz = call i64 @term_copy_size(i64 %hd)
  %acc1 = add i64 %acc, 2
  %acc_next = add i64 %acc1, %hd_sz

  %tl_tag = and i64 %tail, 3
  %tl_is_list = icmp eq i64 %tl_tag, 1
  br i1 %tl_is_list, label %list_cont, label %list_end

list_cont:
  br label %list_loop

list_end:
  %tl_sz = call i64 @term_copy_size(i64 %tail)
  %total = add i64 %acc_next, %tl_sz
  ret i64 %total

size_boxed:
  %b_int = and i64 %term, -4
  %b_ptr = inttoptr i64 %b_int to ptr
  %hdr = load i64, ptr %b_ptr, align 8
  %subtag = and i64 %hdr, 63
  %arity = lshr i64 %hdr, 6
  %base_sz = add i64 %arity, 1

  %is_tuple = icmp eq i64 %subtag, 0
  br i1 %is_tuple, label %scan_tuple, label %check_map

scan_tuple:
  %tup_empty = icmp eq i64 %arity, 0
  br i1 %tup_empty, label %ret_base, label %tuple_loop

tuple_loop:
  %ti = phi i64 [ 1, %scan_tuple ], [ %ti_next, %tuple_loop ]
  %tacc = phi i64 [ %base_sz, %scan_tuple ], [ %tacc_next, %tuple_loop ]
  %ep = getelementptr inbounds i64, ptr %b_ptr, i64 %ti
  %ev = load i64, ptr %ep, align 8
  %esz = call i64 @term_copy_size(i64 %ev)
  %tacc_next = add i64 %tacc, %esz
  %ti_next = add nuw i64 %ti, 1
  %tmore = icmp ule i64 %ti_next, %arity
  br i1 %tmore, label %tuple_loop, label %tuple_done

tuple_done:
  ret i64 %tacc_next

check_map:
  %is_map = icmp eq i64 %subtag, 44
  br i1 %is_map, label %scan_map, label %check_fun

scan_map:
  %msz_ptr = getelementptr inbounds i64, ptr %b_ptr, i64 1
  %msz = load i64, ptr %msz_ptr, align 8
  %mcount = shl i64 %msz, 1
  %m_empty = icmp eq i64 %mcount, 0
  br i1 %m_empty, label %ret_base, label %map_loop

map_loop:
  %mi = phi i64 [ 0, %scan_map ], [ %mi_next, %map_loop ]
  %macc = phi i64 [ %base_sz, %scan_map ], [ %macc_next, %map_loop ]
  %m_idx = add i64 %mi, 2
  %mp = getelementptr inbounds i64, ptr %b_ptr, i64 %m_idx
  %mv = load i64, ptr %mp, align 8
  %msz_e = call i64 @term_copy_size(i64 %mv)
  %macc_next = add i64 %macc, %msz_e
  %mi_next = add nuw i64 %mi, 1
  %mmore = icmp ult i64 %mi_next, %mcount
  br i1 %mmore, label %map_loop, label %map_done

map_done:
  ret i64 %macc_next

check_fun:
  %is_fun = icmp eq i64 %subtag, 20
  br i1 %is_fun, label %scan_fun, label %check_subbits

scan_fun:
  %has_free = icmp ugt i64 %arity, 2
  br i1 %has_free, label %fun_loop, label %ret_base

fun_loop:
  %fi = phi i64 [ 3, %scan_fun ], [ %fi_next, %fun_loop ]
  %facc = phi i64 [ %base_sz, %scan_fun ], [ %facc_next, %fun_loop ]
  %fp = getelementptr inbounds i64, ptr %b_ptr, i64 %fi
  %fv = load i64, ptr %fp, align 8
  %fsz = call i64 @term_copy_size(i64 %fv)
  %facc_next = add i64 %facc, %fsz
  %fi_next = add nuw i64 %fi, 1
  %fmore = icmp ule i64 %fi_next, %arity
  br i1 %fmore, label %fun_loop, label %fun_done

fun_done:
  ret i64 %facc_next

check_subbits:
  %is_sub = icmp eq i64 %subtag, 36
  br i1 %is_sub, label %scan_sub, label %ret_base

scan_sub:
  %orig_ptr = getelementptr inbounds i64, ptr %b_ptr, i64 3
  %orig = load i64, ptr %orig_ptr, align 8
  %orig_sz = call i64 @term_copy_size(i64 %orig)
  %sub_tot = add i64 %base_sz, %orig_sz
  ret i64 %sub_tot

ret_base:
  ret i64 %base_sz
}

define internal i64 @term_copy_into(i64 %term, ptr %cursor_ptr) #0 {
entry:
  %ptag = and i64 %term, 3
  %is_list = icmp eq i64 %ptag, 1
  br i1 %is_list, label %copy_list, label %check_boxed

check_boxed:
  %is_boxed = icmp eq i64 %ptag, 2
  br i1 %is_boxed, label %copy_boxed, label %ret_immed

ret_immed:
  ret i64 %term

copy_list:
  %first_dst = load ptr, ptr %cursor_ptr, align 8
  %first_next = getelementptr inbounds i64, ptr %first_dst, i64 2
  store ptr %first_next, ptr %cursor_ptr, align 8
  %first_int = ptrtoint ptr %first_dst to i64
  %first_tagged = or i64 %first_int, 1
  br label %list_loop

list_loop:
  %cur_src = phi i64 [ %term, %copy_list ], [ %tail_src, %list_next_cell ]
  %cur_dst = phi ptr [ %first_dst, %copy_list ], [ %new_cell, %list_next_cell ]

  %src_int = and i64 %cur_src, -4
  %src_ptr = inttoptr i64 %src_int to ptr
  %hd_src = load i64, ptr %src_ptr, align 8
  %tl_src_ptr = getelementptr inbounds i64, ptr %src_ptr, i64 1
  %tail_src = load i64, ptr %tl_src_ptr, align 8

  %hd_copy = call i64 @term_copy_into(i64 %hd_src, ptr %cursor_ptr)
  store i64 %hd_copy, ptr %cur_dst, align 8

  %tl_tag = and i64 %tail_src, 3
  %tl_is_list = icmp eq i64 %tl_tag, 1
  br i1 %tl_is_list, label %list_next_cell, label %list_tail_done

list_next_cell:
  %new_cell = load ptr, ptr %cursor_ptr, align 8
  %after_new = getelementptr inbounds i64, ptr %new_cell, i64 2
  store ptr %after_new, ptr %cursor_ptr, align 8
  %nc_int = ptrtoint ptr %new_cell to i64
  %nc_tagged = or i64 %nc_int, 1
  %dst_tl_ptr1 = getelementptr inbounds i64, ptr %cur_dst, i64 1
  store i64 %nc_tagged, ptr %dst_tl_ptr1, align 8
  br label %list_loop

list_tail_done:
  %tl_copy = call i64 @term_copy_into(i64 %tail_src, ptr %cursor_ptr)
  %dst_tl_ptr2 = getelementptr inbounds i64, ptr %cur_dst, i64 1
  store i64 %tl_copy, ptr %dst_tl_ptr2, align 8
  ret i64 %first_tagged

copy_boxed:
  %b_int = and i64 %term, -4
  %b_ptr = inttoptr i64 %b_int to ptr
  %hdr = load i64, ptr %b_ptr, align 8
  %subtag = and i64 %hdr, 63
  %arity = lshr i64 %hdr, 6
  %nwords = add i64 %arity, 1

  %dst = load ptr, ptr %cursor_ptr, align 8
  %after = getelementptr inbounds i64, ptr %dst, i64 %nwords
  store ptr %after, ptr %cursor_ptr, align 8
  store i64 %hdr, ptr %dst, align 8

  %dst_int = ptrtoint ptr %dst to i64
  %dst_tagged = or i64 %dst_int, 2

  %is_tuple = icmp eq i64 %subtag, 0
  br i1 %is_tuple, label %cp_tuple, label %cp_check_map

cp_tuple:
  %te = icmp eq i64 %arity, 0
  br i1 %te, label %cp_ret, label %cp_tuple_loop

cp_tuple_loop:
  %ti = phi i64 [ 1, %cp_tuple ], [ %ti_next, %cp_tuple_loop ]
  %sp = getelementptr inbounds i64, ptr %b_ptr, i64 %ti
  %sv = load i64, ptr %sp, align 8
  %cv = call i64 @term_copy_into(i64 %sv, ptr %cursor_ptr)
  %dp = getelementptr inbounds i64, ptr %dst, i64 %ti
  store i64 %cv, ptr %dp, align 8
  %ti_next = add nuw i64 %ti, 1
  %tm = icmp ule i64 %ti_next, %arity
  br i1 %tm, label %cp_tuple_loop, label %cp_ret

cp_check_map:
  %is_map = icmp eq i64 %subtag, 44
  br i1 %is_map, label %cp_map, label %cp_check_fun

cp_map:
  %ms_sp = getelementptr inbounds i64, ptr %b_ptr, i64 1
  %msz = load i64, ptr %ms_sp, align 8
  %ms_dp = getelementptr inbounds i64, ptr %dst, i64 1
  store i64 %msz, ptr %ms_dp, align 8
  %mcnt = shl i64 %msz, 1
  %me = icmp eq i64 %mcnt, 0
  br i1 %me, label %cp_ret, label %cp_map_loop

cp_map_loop:
  %mi = phi i64 [ 0, %cp_map ], [ %mi_next, %cp_map_loop ]
  %midx = add i64 %mi, 2
  %msp = getelementptr inbounds i64, ptr %b_ptr, i64 %midx
  %msv = load i64, ptr %msp, align 8
  %mcv = call i64 @term_copy_into(i64 %msv, ptr %cursor_ptr)
  %mdp = getelementptr inbounds i64, ptr %dst, i64 %midx
  store i64 %mcv, ptr %mdp, align 8
  %mi_next = add nuw i64 %mi, 1
  %mm = icmp ult i64 %mi_next, %mcnt
  br i1 %mm, label %cp_map_loop, label %cp_ret

cp_check_fun:
  %is_fun = icmp eq i64 %subtag, 20
  br i1 %is_fun, label %cp_fun, label %cp_check_sub

cp_fun:
  %f1s = getelementptr inbounds i64, ptr %b_ptr, i64 1
  %f1v = load i64, ptr %f1s, align 8
  %f1d = getelementptr inbounds i64, ptr %dst, i64 1
  store i64 %f1v, ptr %f1d, align 8
  %f2s = getelementptr inbounds i64, ptr %b_ptr, i64 2
  %f2v = load i64, ptr %f2s, align 8
  %f2d = getelementptr inbounds i64, ptr %dst, i64 2
  store i64 %f2v, ptr %f2d, align 8
  %fhas = icmp ugt i64 %arity, 2
  br i1 %fhas, label %cp_fun_loop, label %cp_ret

cp_fun_loop:
  %fi = phi i64 [ 3, %cp_fun ], [ %fi_next, %cp_fun_loop ]
  %fsp = getelementptr inbounds i64, ptr %b_ptr, i64 %fi
  %fsv = load i64, ptr %fsp, align 8
  %fcv = call i64 @term_copy_into(i64 %fsv, ptr %cursor_ptr)
  %fdp = getelementptr inbounds i64, ptr %dst, i64 %fi
  store i64 %fcv, ptr %fdp, align 8
  %fi_next = add nuw i64 %fi, 1
  %fm = icmp ule i64 %fi_next, %arity
  br i1 %fm, label %cp_fun_loop, label %cp_ret

cp_check_sub:
  %is_sub = icmp eq i64 %subtag, 36
  br i1 %is_sub, label %cp_sub, label %cp_check_binref

cp_check_binref:
  ; TAG_HEADER_BIN_REF (0x28 = 40): O(1) zero-copy refcount increment!
  ; [0]=header(arity=2), [1]=bit_size, [2]=data_ptr (pb + 16)
  %is_bref = icmp eq i64 %subtag, 40
  br i1 %is_bref, label %cp_binref, label %cp_flat

cp_binref:
  %br1s = getelementptr inbounds i64, ptr %b_ptr, i64 1
  %br1v = load i64, ptr %br1s, align 8
  %br1d = getelementptr inbounds i64, ptr %dst, i64 1
  store i64 %br1v, ptr %br1d, align 8
  %br2s = getelementptr inbounds i64, ptr %b_ptr, i64 2
  %br2v = load i64, ptr %br2s, align 8
  %br2d = getelementptr inbounds i64, ptr %dst, i64 2
  store i64 %br2v, ptr %br2d, align 8
  %has_dptr = icmp ne i64 %br2v, 0
  br i1 %has_dptr, label %cp_binref_inc, label %cp_ret

cp_binref_inc:
  %dptr = inttoptr i64 %br2v to ptr
  %pb_ptr = getelementptr inbounds i8, ptr %dptr, i64 -16
  call void @procbin_incref(ptr %pb_ptr)
  %zc_old = atomicrmw add ptr @g_procbin_zerocopy, i64 1 monotonic, align 8
  br label %cp_ret

cp_sub:
  %s1s = getelementptr inbounds i64, ptr %b_ptr, i64 1
  %s1v = load i64, ptr %s1s, align 8
  %s1d = getelementptr inbounds i64, ptr %dst, i64 1
  store i64 %s1v, ptr %s1d, align 8
  %s2s = getelementptr inbounds i64, ptr %b_ptr, i64 2
  %s2v = load i64, ptr %s2s, align 8
  %s2d = getelementptr inbounds i64, ptr %dst, i64 2
  store i64 %s2v, ptr %s2d, align 8
  %s3s = getelementptr inbounds i64, ptr %b_ptr, i64 3
  %s3v = load i64, ptr %s3s, align 8
  %s3c = call i64 @term_copy_into(i64 %s3v, ptr %cursor_ptr)
  %s3d = getelementptr inbounds i64, ptr %dst, i64 3
  store i64 %s3c, ptr %s3d, align 8
  br label %cp_ret

cp_flat:
  %flat_empty = icmp eq i64 %arity, 0
  br i1 %flat_empty, label %cp_ret, label %cp_flat_loop

cp_flat_loop:
  %wi = phi i64 [ 1, %cp_flat ], [ %wi_next, %cp_flat_loop ]
  %wsp = getelementptr inbounds i64, ptr %b_ptr, i64 %wi
  %wsv = load i64, ptr %wsp, align 8
  %wdp = getelementptr inbounds i64, ptr %dst, i64 %wi
  store i64 %wsv, ptr %wdp, align 8
  %wi_next = add nuw i64 %wi, 1
  %wm = icmp ule i64 %wi_next, %arity
  br i1 %wm, label %cp_flat_loop, label %cp_ret

cp_ret:
  ret i64 %dst_tagged
}

; Exported helper for deep-copying a term into a NUMA node slab
define i64 @proc_deep_copy_term(i64 %numa_node, i64 %term) #0 {
entry:
  %ptag = and i64 %term, 3
  %is_list = icmp eq i64 %ptag, 1
  %is_boxed = icmp eq i64 %ptag, 2
  %need = or i1 %is_list, %is_boxed
  br i1 %need, label %do_copy, label %ret_orig

do_copy:
  %words = call i64 @term_copy_size(i64 %term)
  %pos = icmp ugt i64 %words, 0
  br i1 %pos, label %alloc, label %ret_orig

alloc:
  %bytes = shl i64 %words, 3
  %buf = call ptr @numa_alloc_bytes(i64 %numa_node, i64 %bytes)
  %ok = icmp ne ptr %buf, null
  br i1 %ok, label %copy, label %ret_orig

copy:
  %cursor = alloca ptr, align 8
  store ptr %buf, ptr %cursor, align 8
  %copied = call i64 @term_copy_into(i64 %term, ptr %cursor)
  ret i64 %copied

ret_orig:
  ret i64 %term
}

; =============================================================================
; Message Send (ABI: @proc_send)
; =============================================================================

define i64 @proc_send(i64 %dest_pid, i64 %msg_term) #0 {
entry:
  %dest = call ptr @proc_lookup(i64 %dest_pid)
  %is_dead = icmp eq ptr %dest, null
  br i1 %is_dead, label %done, label %alloc_msg

alloc_msg:
  %dnode_ptr = getelementptr inbounds %struct.Process, ptr %dest, i64 0, i32 26
  %dnode = load i64, ptr %dnode_ptr, align 8

  %msg = call ptr @numa_alloc_msg(i64 %dnode)
  %no_msg = icmp eq ptr %msg, null
  br i1 %no_msg, label %done, label %check_copy

check_copy:
  %ptag = and i64 %msg_term, 3
  %is_heap_term = icmp eq i64 %ptag, 1
  %is_boxed = icmp eq i64 %ptag, 2
  %need_copy = or i1 %is_heap_term, %is_boxed
  br i1 %need_copy, label %do_copy, label %store_immed

do_copy:
  %words = call i64 @term_copy_size(i64 %msg_term)
  %has_words = icmp ugt i64 %words, 0
  br i1 %has_words, label %alloc_frag, label %store_immed

alloc_frag:
  %bytes = shl i64 %words, 3
  %frag = call ptr @numa_alloc_bytes(i64 %dnode, i64 %bytes)
  %frag_ok = icmp ne ptr %frag, null
  br i1 %frag_ok, label %copy_frag, label %store_immed

copy_frag:
  %cursor = alloca ptr, align 8
  store ptr %frag, ptr %cursor, align 8
  %copied = call i64 @term_copy_into(i64 %msg_term, ptr %cursor)
  %m_next1 = getelementptr inbounds %struct.Message, ptr %msg, i64 0, i32 0
  store ptr null, ptr %m_next1, align 8
  %m_term1 = getelementptr inbounds %struct.Message, ptr %msg, i64 0, i32 1
  store i64 %copied, ptr %m_term1, align 8
  %m_base1 = getelementptr inbounds %struct.Message, ptr %msg, i64 0, i32 2
  store ptr %frag, ptr %m_base1, align 8
  %m_words1 = getelementptr inbounds %struct.Message, ptr %msg, i64 0, i32 3
  store i64 %words, ptr %m_words1, align 8
  br label %enqueue_msg

store_immed:
  %m_next0 = getelementptr inbounds %struct.Message, ptr %msg, i64 0, i32 0
  store ptr null, ptr %m_next0, align 8
  %m_term0 = getelementptr inbounds %struct.Message, ptr %msg, i64 0, i32 1
  store i64 %msg_term, ptr %m_term0, align 8
  %m_base0 = getelementptr inbounds %struct.Message, ptr %msg, i64 0, i32 2
  store ptr null, ptr %m_base0, align 8
  %m_words0 = getelementptr inbounds %struct.Message, ptr %msg, i64 0, i32 3
  store i64 0, ptr %m_words0, align 8
  br label %enqueue_msg

enqueue_msg:
  %lock_ptr = getelementptr inbounds %struct.Process, ptr %dest, i64 0, i32 22
  call void @proc_spin_lock(ptr %lock_ptr)

  ; Re-check dest->status inside mbuf_lock to avoid enqueueing onto an exited process
  %st_ptr = getelementptr inbounds %struct.Process, ptr %dest, i64 0, i32 1
  %st_cur = load atomic i64, ptr %st_ptr acquire, align 8
  %dest_exited = icmp eq i64 %st_cur, 4
  br i1 %dest_exited, label %drop_dead_msg, label %do_enqueue_msg

drop_dead_msg:
  call void @proc_spin_unlock(ptr %lock_ptr)
  call void @numa_free_msg(i64 %dnode, ptr %msg)
  br label %done

do_enqueue_msg:
  %head_ptr = getelementptr inbounds %struct.Process, ptr %dest, i64 0, i32 19
  %tail_ptr = getelementptr inbounds %struct.Process, ptr %dest, i64 0, i32 20
  %save_ptr = getelementptr inbounds %struct.Process, ptr %dest, i64 0, i32 21
  %len_ptr  = getelementptr inbounds %struct.Process, ptr %dest, i64 0, i32 23

  %old_tail = load ptr, ptr %tail_ptr, align 8
  %was_empty = icmp eq ptr %old_tail, null
  br i1 %was_empty, label %append_empty, label %append_nonempty

append_empty:
  store ptr %msg, ptr %head_ptr, align 8
  store ptr %msg, ptr %tail_ptr, align 8
  store ptr %msg, ptr %save_ptr, align 8
  br label %append_done

append_nonempty:
  %ot_next = getelementptr inbounds %struct.Message, ptr %old_tail, i64 0, i32 0
  store ptr %msg, ptr %ot_next, align 8
  store ptr %msg, ptr %tail_ptr, align 8
  %cur_save = load ptr, ptr %save_ptr, align 8
  %save_is_null = icmp eq ptr %cur_save, null
  br i1 %save_is_null, label %set_save, label %append_done

set_save:
  store ptr %msg, ptr %save_ptr, align 8
  br label %append_done

append_done:
  %old_len = load i64, ptr %len_ptr, align 8
  %new_len = add i64 %old_len, 1
  store i64 %new_len, ptr %len_ptr, align 8
  call void @proc_spin_unlock(ptr %lock_ptr)

  ; Wake destination if it was WAITING (status 3 -> 1)
  %cmpx = cmpxchg ptr %st_ptr, i64 3, i64 1 acq_rel acquire, align 8
  %woke = extractvalue { i64, i1 } %cmpx, 1
  br i1 %woke, label %do_wake, label %done

do_wake:
  call void @sched_enqueue(ptr %dest)
  br label %done

done:
  ret i64 %msg_term
}

; =============================================================================
; Helpers to Send {'DOWN', Ref, process, Pid, Reason} and {'EXIT', Pid, Reason}
; =============================================================================

define internal void @send_down_tuple(i64 %watcher_pid, i64 %ref, i64 %target_pid, i64 %reason) #0 {
entry:
  %buf = alloca [6 x i64], align 8
  %p_atom = call i64 @get_atom_process()
  ; 5-tuple header: (5 << 6) | 0 = 320
  %w0 = getelementptr inbounds [6 x i64], ptr %buf, i64 0, i64 0
  store i64 320, ptr %w0, align 8
  ; ATOM_DOWN = 0x64B = 1611
  %w1 = getelementptr inbounds [6 x i64], ptr %buf, i64 0, i64 1
  store i64 1611, ptr %w1, align 8
  %w2 = getelementptr inbounds [6 x i64], ptr %buf, i64 0, i64 2
  store i64 %ref, ptr %w2, align 8
  %w3 = getelementptr inbounds [6 x i64], ptr %buf, i64 0, i64 3
  store i64 %p_atom, ptr %w3, align 8
  %w4 = getelementptr inbounds [6 x i64], ptr %buf, i64 0, i64 4
  store i64 %target_pid, ptr %w4, align 8
  %w5 = getelementptr inbounds [6 x i64], ptr %buf, i64 0, i64 5
  store i64 %reason, ptr %w5, align 8

  %bi = ptrtoint ptr %buf to i64
  %tup = or i64 %bi, 2
  %s = call i64 @proc_send(i64 %watcher_pid, i64 %tup)
  ret void
}

define internal void @send_exit_tuple(i64 %target_pid, i64 %from_pid, i64 %reason) #0 {
entry:
  %buf = alloca [4 x i64], align 8
  ; 3-tuple header: (3 << 6) | 0 = 192
  %w0 = getelementptr inbounds [4 x i64], ptr %buf, i64 0, i64 0
  store i64 192, ptr %w0, align 8
  ; ATOM_EXIT = 0x60B = 1547
  %w1 = getelementptr inbounds [4 x i64], ptr %buf, i64 0, i64 1
  store i64 1547, ptr %w1, align 8
  %w2 = getelementptr inbounds [4 x i64], ptr %buf, i64 0, i64 2
  store i64 %from_pid, ptr %w2, align 8
  %w3 = getelementptr inbounds [4 x i64], ptr %buf, i64 0, i64 3
  store i64 %reason, ptr %w3, align 8

  %bi = ptrtoint ptr %buf to i64
  %tup = or i64 %bi, 2
  %s = call i64 @proc_send(i64 %target_pid, i64 %tup)
  ret void
}

; =============================================================================
; Process Registry (register / whereis / unregister)
; =============================================================================

define i64 @proc_register(i64 %name_atom, i64 %pid) #0 {
entry:
  ; Reject ATOM_UNDEFINED (267) and dead/invalid PIDs per Erlang register/2 semantics
  %is_undef = icmp eq i64 %name_atom, 267
  br i1 %is_undef, label %ret_fail, label %check_pid

check_pid:
  %p = call ptr @proc_lookup(i64 %pid)
  %is_dead = icmp eq ptr %p, null
  br i1 %is_dead, label %ret_fail, label %lock_reg

ret_fail:
  ret i64 0

lock_reg:
  call void @proc_spin_lock(ptr @g_reg_lock)
  br label %check_dup_loop

check_dup_loop:
  %ci = phi i64 [ 0, %lock_reg ], [ %ci_next, %check_dup_next ]
  %free_slot = phi i64 [ -1, %lock_reg ], [ %free_slot_next, %check_dup_next ]
  %ap = getelementptr inbounds [1024 x i64], ptr @g_reg_atoms, i64 0, i64 %ci
  %a = load i64, ptr %ap, align 8
  %pp = getelementptr inbounds [1024 x i64], ptr @g_reg_pids, i64 0, i64 %ci
  %ep = load i64, ptr %pp, align 8
  %is_dup_name = icmp eq i64 %a, %name_atom
  %is_dup_pid = icmp eq i64 %ep, %pid
  %is_dup = or i1 %is_dup_name, %is_dup_pid
  br i1 %is_dup, label %fail_unlock, label %check_empty

check_empty:
  %is_empty = icmp eq i64 %a, 0
  %no_free_yet = icmp eq i64 %free_slot, -1
  %take_free = and i1 %is_empty, %no_free_yet
  %free_slot_next = select i1 %take_free, i64 %ci, i64 %free_slot
  br label %check_dup_next

check_dup_next:
  %ci_next = add nuw i64 %ci, 1
  %more = icmp ult i64 %ci_next, 1024
  br i1 %more, label %check_dup_loop, label %insert

insert:
  %has_slot = icmp sge i64 %free_slot_next, 0
  br i1 %has_slot, label %do_insert, label %fail_unlock

do_insert:
  %ins_a = getelementptr inbounds [1024 x i64], ptr @g_reg_atoms, i64 0, i64 %free_slot_next
  %ins_p = getelementptr inbounds [1024 x i64], ptr @g_reg_pids, i64 0, i64 %free_slot_next
  store i64 %name_atom, ptr %ins_a, align 8
  store i64 %pid, ptr %ins_p, align 8
  call void @proc_spin_unlock(ptr @g_reg_lock)
  ret i64 1

fail_unlock:
  call void @proc_spin_unlock(ptr @g_reg_lock)
  ret i64 0
}

define i64 @proc_whereis(i64 %name_atom) #0 {
entry:
  call void @proc_spin_lock(ptr @g_reg_lock)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i_next, %next ]
  %ap = getelementptr inbounds [1024 x i64], ptr @g_reg_atoms, i64 0, i64 %i
  %a = load i64, ptr %ap, align 8
  %match = icmp eq i64 %a, %name_atom
  br i1 %match, label %found, label %next

found:
  %pp = getelementptr inbounds [1024 x i64], ptr @g_reg_pids, i64 0, i64 %i
  %pid = load i64, ptr %pp, align 8
  call void @proc_spin_unlock(ptr @g_reg_lock)
  ret i64 %pid

next:
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, 1024
  br i1 %more, label %loop, label %not_found

not_found:
  call void @proc_spin_unlock(ptr @g_reg_lock)
  ret i64 267
}

define i64 @proc_unregister(i64 %name_atom) #0 {
entry:
  call void @proc_spin_lock(ptr @g_reg_lock)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i_next, %next ]
  %ap = getelementptr inbounds [1024 x i64], ptr @g_reg_atoms, i64 0, i64 %i
  %a = load i64, ptr %ap, align 8
  %match = icmp eq i64 %a, %name_atom
  br i1 %match, label %found, label %next

found:
  store i64 0, ptr %ap, align 8
  %pp = getelementptr inbounds [1024 x i64], ptr @g_reg_pids, i64 0, i64 %i
  store i64 0, ptr %pp, align 8
  call void @proc_spin_unlock(ptr @g_reg_lock)
  ret i64 1

next:
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, 1024
  br i1 %more, label %loop, label %not_found

not_found:
  call void @proc_spin_unlock(ptr @g_reg_lock)
  ret i64 0
}

define internal void @proc_unregister_pid(i64 %pid) #0 {
entry:
  call void @proc_spin_lock(ptr @g_reg_lock)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i_next, %next ]
  %pp = getelementptr inbounds [1024 x i64], ptr @g_reg_pids, i64 0, i64 %i
  %p = load i64, ptr %pp, align 8
  %match = icmp eq i64 %p, %pid
  br i1 %match, label %clear, label %next

clear:
  store i64 0, ptr %pp, align 8
  %ap = getelementptr inbounds [1024 x i64], ptr @g_reg_atoms, i64 0, i64 %i
  store i64 0, ptr %ap, align 8
  br label %next

next:
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, 1024
  br i1 %more, label %loop, label %done

done:
  call void @proc_spin_unlock(ptr @g_reg_lock)
  ret void
}

; =============================================================================
; Full OTP Links, Monitors, trap_exit, and erlang:exit/2
; =============================================================================

; Caller MUST hold @g_links_lock
define internal void @proc_add_link_node_locked(ptr %proc, i64 %kind, i64 %target_pid, i64 %ref_term) #0 {
entry:
  %n_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 26
  %node_id = load i64, ptr %n_ptr, align 8
  %ln = call ptr @numa_alloc_bytes(i64 %node_id, i64 32)
  %ok = icmp ne ptr %ln, null
  br i1 %ok, label %fill, label %done

fill:
  %links_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 28
  %old_head = load ptr, ptr %links_ptr, align 8
  %f_next = getelementptr inbounds %struct.LinkNode, ptr %ln, i64 0, i32 0
  store ptr %old_head, ptr %f_next, align 8
  %f_kind = getelementptr inbounds %struct.LinkNode, ptr %ln, i64 0, i32 1
  store i64 %kind, ptr %f_kind, align 8
  %f_tpid = getelementptr inbounds %struct.LinkNode, ptr %ln, i64 0, i32 2
  store i64 %target_pid, ptr %f_tpid, align 8
  %f_ref = getelementptr inbounds %struct.LinkNode, ptr %ln, i64 0, i32 3
  store i64 %ref_term, ptr %f_ref, align 8
  store ptr %ln, ptr %links_ptr, align 8
  br label %done

done:
  ret void
}

; Caller MUST hold @g_links_lock; removes first matching (kind, target_pid) link
define internal void @proc_remove_link_locked(ptr %proc, i64 %kind, i64 %target_pid) #0 {
entry:
  %links_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 28
  %head = load ptr, ptr %links_ptr, align 8
  br label %loop

loop:
  %cur = phi ptr [ %head, %entry ], [ %next, %cont ]
  %prev_ptr = phi ptr [ %links_ptr, %entry ], [ %np, %cont ]
  %end = icmp eq ptr %cur, null
  br i1 %end, label %done, label %check

check:
  %kp = getelementptr inbounds %struct.LinkNode, ptr %cur, i64 0, i32 1
  %k = load i64, ptr %kp, align 8
  %tp = getelementptr inbounds %struct.LinkNode, ptr %cur, i64 0, i32 2
  %t = load i64, ptr %tp, align 8
  %mk = icmp eq i64 %k, %kind
  %mt = icmp eq i64 %t, %target_pid
  %m = and i1 %mk, %mt
  br i1 %m, label %remove, label %cont

remove:
  %f0 = getelementptr inbounds %struct.LinkNode, ptr %cur, i64 0, i32 0
  %after = load ptr, ptr %f0, align 8
  store ptr %after, ptr %prev_ptr, align 8
  br label %done

cont:
  %np = getelementptr inbounds %struct.LinkNode, ptr %cur, i64 0, i32 0
  %next = load ptr, ptr %np, align 8
  br label %loop

done:
  ret void
}

; Caller MUST hold @g_links_lock; removes matching (kind, ref_term) and returns target_pid (or 0)
define internal i64 @proc_remove_mon_locked(ptr %proc, i64 %kind, i64 %ref_term) #0 {
entry:
  %links_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 28
  %head = load ptr, ptr %links_ptr, align 8
  br label %loop

loop:
  %cur = phi ptr [ %head, %entry ], [ %next, %cont ]
  %prev_ptr = phi ptr [ %links_ptr, %entry ], [ %np, %cont ]
  %end = icmp eq ptr %cur, null
  br i1 %end, label %not_found, label %check

check:
  %kp = getelementptr inbounds %struct.LinkNode, ptr %cur, i64 0, i32 1
  %k = load i64, ptr %kp, align 8
  %rp = getelementptr inbounds %struct.LinkNode, ptr %cur, i64 0, i32 3
  %r = load i64, ptr %rp, align 8
  %mk = icmp eq i64 %k, %kind
  %mr = icmp eq i64 %r, %ref_term
  %m = and i1 %mk, %mr
  br i1 %m, label %remove, label %cont

remove:
  %f0 = getelementptr inbounds %struct.LinkNode, ptr %cur, i64 0, i32 0
  %after = load ptr, ptr %f0, align 8
  store ptr %after, ptr %prev_ptr, align 8
  %tp = getelementptr inbounds %struct.LinkNode, ptr %cur, i64 0, i32 2
  %tpid = load i64, ptr %tp, align 8
  ret i64 %tpid

cont:
  %np = getelementptr inbounds %struct.LinkNode, ptr %cur, i64 0, i32 0
  %next = load ptr, ptr %np, align 8
  br label %loop

not_found:
  ret i64 0
}

; ABI: @proc_link(ptr %caller, i64 %target_pid) -> ATOM_TRUE (75)
define i64 @proc_link(ptr %caller, i64 %target_pid) #0 {
entry:
  %is_null = icmp eq ptr %caller, null
  br i1 %is_null, label %ret_true, label %check_self

check_self:
  %my_pid_ptr = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 0
  %my_pid = load i64, ptr %my_pid_ptr, align 8
  %self_eq = icmp eq i64 %my_pid, %target_pid
  br i1 %self_eq, label %ret_true, label %lock_and_link

lock_and_link:
  call void @proc_spin_lock(ptr @g_links_lock)
  %target = call ptr @proc_lookup(i64 %target_pid)
  %dead = icmp eq ptr %target, null
  br i1 %dead, label %target_dead, label %do_link

target_dead:
  call void @proc_spin_unlock(ptr @g_links_lock)
  ; If caller traps exits, deliver {'EXIT', target_pid, noproc}
  %fl_ptr = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 3
  %fl = load atomic i64, ptr %fl_ptr monotonic, align 8
  %traps = and i64 %fl, 1
  %does_trap = icmp ne i64 %traps, 0
  br i1 %does_trap, label %send_noproc, label %ret_true

send_noproc:
  ; ATOM_NOPROC = 0x58B = 1419
  call void @send_exit_tuple(i64 %my_pid, i64 %target_pid, i64 1419)
  br label %ret_true

do_link:
  ; Avoid duplicate links: remove existing then add
  call void @proc_remove_link_locked(ptr %caller, i64 0, i64 %target_pid)
  call void @proc_remove_link_locked(ptr %target, i64 0, i64 %my_pid)
  call void @proc_add_link_node_locked(ptr %caller, i64 0, i64 %target_pid, i64 0)
  call void @proc_add_link_node_locked(ptr %target, i64 0, i64 %my_pid, i64 0)
  call void @proc_spin_unlock(ptr @g_links_lock)
  br label %ret_true

ret_true:
  ret i64 75
}

; ABI: @proc_unlink(ptr %caller, i64 %target_pid) -> ATOM_TRUE (75)
define i64 @proc_unlink(ptr %caller, i64 %target_pid) #0 {
entry:
  %is_null = icmp eq ptr %caller, null
  br i1 %is_null, label %ret_true, label %do_unlink

do_unlink:
  %my_pid_ptr = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 0
  %my_pid = load i64, ptr %my_pid_ptr, align 8
  call void @proc_spin_lock(ptr @g_links_lock)
  call void @proc_remove_link_locked(ptr %caller, i64 0, i64 %target_pid)
  %target = call ptr @proc_lookup(i64 %target_pid)
  %alive = icmp ne ptr %target, null
  br i1 %alive, label %rm_peer, label %unlock

rm_peer:
  call void @proc_remove_link_locked(ptr %target, i64 0, i64 %my_pid)
  br label %unlock

unlock:
  call void @proc_spin_unlock(ptr @g_links_lock)
  br label %ret_true

ret_true:
  ret i64 75
}

; ABI: @proc_monitor(ptr %caller, i64 %target_pid, i64 %ref) -> %ref
define i64 @proc_monitor(ptr %caller, i64 %target_pid, i64 %ref) #0 {
entry:
  %is_null = icmp eq ptr %caller, null
  br i1 %is_null, label %ret_ref, label %lock_mon

lock_mon:
  %my_pid_ptr = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 0
  %my_pid = load i64, ptr %my_pid_ptr, align 8
  call void @proc_spin_lock(ptr @g_links_lock)
  %target = call ptr @proc_lookup(i64 %target_pid)
  %dead = icmp eq ptr %target, null
  br i1 %dead, label %target_dead, label %do_mon

target_dead:
  call void @proc_spin_unlock(ptr @g_links_lock)
  ; Immediately send {'DOWN', ref, process, target_pid, noproc (1419)} to caller
  call void @send_down_tuple(i64 %my_pid, i64 %ref, i64 %target_pid, i64 1419)
  br label %ret_ref

do_mon:
  call void @proc_add_link_node_locked(ptr %caller, i64 1, i64 %target_pid, i64 %ref)
  call void @proc_add_link_node_locked(ptr %target, i64 2, i64 %my_pid, i64 %ref)
  call void @proc_spin_unlock(ptr @g_links_lock)
  br label %ret_ref

ret_ref:
  ret i64 %ref
}

; ABI: @proc_demonitor(ptr %caller, i64 %ref, i64 %flush) -> ATOM_TRUE (75)
define i64 @proc_demonitor(ptr %caller, i64 %ref, i64 %flush) #0 {
entry:
  %is_null = icmp eq ptr %caller, null
  br i1 %is_null, label %ret_true, label %rm_mon

rm_mon:
  call void @proc_spin_lock(ptr @g_links_lock)
  %tpid = call i64 @proc_remove_mon_locked(ptr %caller, i64 1, i64 %ref)
  %had_t = icmp ne i64 %tpid, 0
  br i1 %had_t, label %rm_target, label %unlock_mon

rm_target:
  %target = call ptr @proc_lookup(i64 %tpid)
  %t_alive = icmp ne ptr %target, null
  br i1 %t_alive, label %do_rm_target, label %unlock_mon

do_rm_target:
  %ign = call i64 @proc_remove_mon_locked(ptr %target, i64 2, i64 %ref)
  br label %unlock_mon

unlock_mon:
  call void @proc_spin_unlock(ptr @g_links_lock)
  %do_flush = icmp ne i64 %flush, 0
  br i1 %do_flush, label %flush_mbuf, label %ret_true

flush_mbuf:
  ; Remove any {'DOWN', ref, ...} message from caller's mailbox
  %mlock = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 22
  call void @proc_spin_lock(ptr %mlock)
  %head_ptr = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 19
  %tail_ptr = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 20
  %save_ptr = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 21
  %len_ptr  = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 23
  %head = load ptr, ptr %head_ptr, align 8
  br label %fl_loop

fl_loop:
  %cur = phi ptr [ %head, %flush_mbuf ], [ %next, %fl_cont ]
  %prev = phi ptr [ null, %flush_mbuf ], [ %cur, %fl_cont ]
  %prev_link = phi ptr [ %head_ptr, %flush_mbuf ], [ %cur_next_ptr, %fl_cont ]
  %end = icmp eq ptr %cur, null
  br i1 %end, label %fl_done, label %fl_check

fl_check:
  %cur_next_ptr = getelementptr inbounds %struct.Message, ptr %cur, i64 0, i32 0
  %next = load ptr, ptr %cur_next_ptr, align 8
  %term_ptr = getelementptr inbounds %struct.Message, ptr %cur, i64 0, i32 1
  %term = load i64, ptr %term_ptr, align 8
  ; Check if term is boxed 5-tuple with [1]==ATOM_DOWN(1611) and [2]==%ref
  %ptag = and i64 %term, 3
  %is_box = icmp eq i64 %ptag, 2
  br i1 %is_box, label %fl_chk_tup, label %fl_cont

fl_chk_tup:
  %bint = and i64 %term, -4
  %bptr = inttoptr i64 %bint to ptr
  %hdr = load i64, ptr %bptr, align 8
  %is_t5 = icmp eq i64 %hdr, 320
  br i1 %is_t5, label %fl_chk_fields, label %fl_cont

fl_chk_fields:
  %e1p = getelementptr inbounds i64, ptr %bptr, i64 1
  %e1 = load i64, ptr %e1p, align 8
  %e2p = getelementptr inbounds i64, ptr %bptr, i64 2
  %e2 = load i64, ptr %e2p, align 8
  %m1 = icmp eq i64 %e1, 1611
  %m2 = icmp eq i64 %e2, %ref
  %is_down = and i1 %m1, %m2
  br i1 %is_down, label %fl_remove, label %fl_cont

fl_remove:
  store ptr %next, ptr %prev_link, align 8
  %cur_tail = load ptr, ptr %tail_ptr, align 8
  %was_tail = icmp eq ptr %cur_tail, %cur
  br i1 %was_tail, label %fl_fix_tail, label %fl_chk_save

fl_fix_tail:
  store ptr %prev, ptr %tail_ptr, align 8
  br label %fl_chk_save

fl_chk_save:
  %cur_save = load ptr, ptr %save_ptr, align 8
  %was_save = icmp eq ptr %cur_save, %cur
  br i1 %was_save, label %fl_fix_save, label %fl_dec

fl_fix_save:
  store ptr %next, ptr %save_ptr, align 8
  br label %fl_dec

fl_dec:
  %old_l = load i64, ptr %len_ptr, align 8
  %new_l = sub i64 %old_l, 1
  store i64 %new_l, ptr %len_ptr, align 8
  %cn_ptr = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 26
  %cn = load i64, ptr %cn_ptr, align 8
  call void @numa_free_msg(i64 %cn, ptr %cur)
  br label %fl_done

fl_cont:
  br label %fl_loop

fl_done:
  call void @proc_spin_unlock(ptr %mlock)
  br label %ret_true

ret_true:
  ret i64 75
}

; ABI: @proc_set_trap_exit(ptr %proc, i64 %val) -> old ATOM_TRUE (75) | ATOM_FALSE (11)
define i64 @proc_set_trap_exit(ptr %proc, i64 %val) #0 {
entry:
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %ret_false, label %do_set

do_set:
  %fl_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 3
  %set_bit = icmp ne i64 %val, 0
  br i1 %set_bit, label %set_one, label %set_zero

set_one:
  %old1 = atomicrmw or ptr %fl_ptr, i64 1 acq_rel, align 8
  br label %ret_old

set_zero:
  %old0 = atomicrmw and ptr %fl_ptr, i64 -2 acq_rel, align 8
  br label %ret_old

ret_old:
  %old_fl = phi i64 [ %old1, %set_one ], [ %old0, %set_zero ]
  %old_bit = and i64 %old_fl, 1
  %was_true = icmp ne i64 %old_bit, 0
  %res = select i1 %was_true, i64 75, i64 11
  ret i64 %res

ret_false:
  ret i64 11
}

; ABI: @proc_send_exit(ptr %caller, i64 %target_pid, i64 %reason) -> ATOM_TRUE (75)
define i64 @proc_send_exit(ptr %caller, i64 %target_pid, i64 %reason) #0 {
entry:
  %target = call ptr @proc_lookup(i64 %target_pid)
  %dead = icmp eq ptr %target, null
  br i1 %dead, label %ret_true, label %check_kill

check_kill:
  ; ATOM_KILL = 0x34B = 843 -> unconditionally kill with ATOM_KILLED (907)
  %is_kill = icmp eq i64 %reason, 843
  br i1 %is_kill, label %do_kill, label %check_trap

do_kill:
  call void @proc_exit(ptr %target, i64 907)
  br label %ret_true

check_trap:
  %tfl_ptr = getelementptr inbounds %struct.Process, ptr %target, i64 0, i32 3
  %tfl = load atomic i64, ptr %tfl_ptr acquire, align 8
  %traps = and i64 %tfl, 1
  %does_trap = icmp ne i64 %traps, 0
  br i1 %does_trap, label %send_exit_msg, label %check_normal

send_exit_msg:
  %has_caller = icmp ne ptr %caller, null
  br i1 %has_caller, label %get_cpid, label %use_zero_pid

get_cpid:
  %cpid_ptr = getelementptr inbounds %struct.Process, ptr %caller, i64 0, i32 0
  %cpid = load i64, ptr %cpid_ptr, align 8
  br label %do_send_exit

use_zero_pid:
  br label %do_send_exit

do_send_exit:
  %from_pid = phi i64 [ %cpid, %get_cpid ], [ 3, %use_zero_pid ]
  call void @send_exit_tuple(i64 %target_pid, i64 %from_pid, i64 %reason)
  br label %ret_true

check_normal:
  ; ATOM_NORMAL = 0x30B = 779 (if not trapping, normal exit signal from another proc is ignored)
  %is_normal = icmp eq i64 %reason, 779
  br i1 %is_normal, label %ret_true, label %kill_reason

kill_reason:
  call void @proc_exit(ptr %target, i64 %reason)
  br label %ret_true

ret_true:
  ret i64 75
}

; =============================================================================
; Process Exit (ABI: @proc_exit)
; =============================================================================

define void @proc_exit(ptr %proc, i64 %reason) #0 {
entry:
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %done, label %mark_exited

mark_exited:
  %st_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 1
  %old_st = atomicrmw xchg ptr %st_ptr, i64 4 acq_rel, align 8
  %already = icmp eq i64 %old_st, 4
  br i1 %already, label %done, label %cleanup_tables

cleanup_tables:
  %pid_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 0
  %pid = load i64, ptr %pid_ptr, align 8
  %pid_num = lshr i64 %pid, 4
  %tbl = load ptr, ptr @g_proc_table_ptr, align 8
  %mask = load i64, ptr @g_proc_table_mask, align 8
  %slot = and i64 %pid_num, %mask
  %slot_ptr = getelementptr inbounds ptr, ptr %tbl, i64 %slot
  %cmpx = cmpxchg ptr %slot_ptr, ptr %proc, ptr null acq_rel acquire, align 8

  ; Unregister any registered name for this PID
  call void @proc_unregister_pid(i64 %pid)

  ; Decrement alive counts
  %old_alive = atomicrmw sub ptr @g_alive_procs, i64 1 seq_cst, align 8
  %node_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 26
  %node_id = load i64, ptr %node_ptr, align 8
  %nstruct = call ptr @numa_get_node(i64 %node_id)
  %ncnt_ptr = getelementptr inbounds %struct.NumaNode, ptr %nstruct, i64 0, i32 6
  %old_ncnt = atomicrmw sub ptr %ncnt_ptr, i64 1 monotonic, align 8

  ; Detach links/monitors list under @g_links_lock
  call void @proc_spin_lock(ptr @g_links_lock)
  %links_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 28
  %first_link = load ptr, ptr %links_ptr, align 8
  store ptr null, ptr %links_ptr, align 8
  call void @proc_spin_unlock(ptr @g_links_lock)
  br label %link_loop

link_loop:
  %cur_ln = phi ptr [ %first_link, %cleanup_tables ], [ %next_ln, %link_next ]
  %ln_done = icmp eq ptr %cur_ln, null
  br i1 %ln_done, label %drain_mailbox, label %handle_link

handle_link:
  %ln_next_ptr = getelementptr inbounds %struct.LinkNode, ptr %cur_ln, i64 0, i32 0
  %next_ln = load ptr, ptr %ln_next_ptr, align 8
  %ln_kind_ptr = getelementptr inbounds %struct.LinkNode, ptr %cur_ln, i64 0, i32 1
  %ln_kind = load i64, ptr %ln_kind_ptr, align 8
  %ln_tpid_ptr = getelementptr inbounds %struct.LinkNode, ptr %cur_ln, i64 0, i32 2
  %ln_tpid = load i64, ptr %ln_tpid_ptr, align 8
  %ln_ref_ptr = getelementptr inbounds %struct.LinkNode, ptr %cur_ln, i64 0, i32 3
  %ln_ref = load i64, ptr %ln_ref_ptr, align 8

  ; kind 0 = bidirectional link
  %is_link = icmp eq i64 %ln_kind, 0
  br i1 %is_link, label %do_link_exit, label %check_mon_in

do_link_exit:
  %tproc = call ptr @proc_lookup(i64 %ln_tpid)
  %t_alive = icmp ne ptr %tproc, null
  br i1 %t_alive, label %unlink_and_notify, label %link_next

unlink_and_notify:
  call void @proc_spin_lock(ptr @g_links_lock)
  call void @proc_remove_link_locked(ptr %tproc, i64 0, i64 %pid)
  call void @proc_spin_unlock(ptr @g_links_lock)

  %tflags_ptr = getelementptr inbounds %struct.Process, ptr %tproc, i64 0, i32 3
  %tflags = load atomic i64, ptr %tflags_ptr acquire, align 8
  %traps = and i64 %tflags, 1
  %does_trap = icmp ne i64 %traps, 0
  br i1 %does_trap, label %send_link_exit, label %chk_abnormal

send_link_exit:
  ; When trap_exit is true, ALWAYS deliver {'EXIT', pid, reason} (even for normal!)
  call void @send_exit_tuple(i64 %ln_tpid, i64 %pid, i64 %reason)
  br label %link_next

chk_abnormal:
  %is_normal = icmp eq i64 %reason, 779
  br i1 %is_normal, label %link_next, label %kill_peer

kill_peer:
  call void @proc_exit(ptr %tproc, i64 %reason)
  br label %link_next

check_mon_in:
  ; kind 2 = monitor_in (ln_tpid is monitoring us with ln_ref)
  %is_mon = icmp eq i64 %ln_kind, 2
  br i1 %is_mon, label %send_down_msg, label %link_next

send_down_msg:
  call void @send_down_tuple(i64 %ln_tpid, i64 %ln_ref, i64 %pid, i64 %reason)
  br label %link_next

link_next:
  br label %link_loop

drain_mailbox:
  ; If process was RUNNING (2) on another core when killed externally, do NOT
  ; free its mailbox messages or heap pages out from under the executing core!
  %was_running = icmp eq i64 %old_st, 2
  br i1 %was_running, label %done, label %do_drain_mailbox

do_drain_mailbox:
  %mlock = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 22
  call void @proc_spin_lock(ptr %mlock)
  %mhead_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 19
  %mtail_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 20
  %msave_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 21
  %mlen_ptr  = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 23
  %mhead = load ptr, ptr %mhead_ptr, align 8
  store ptr null, ptr %mhead_ptr, align 8
  store ptr null, ptr %mtail_ptr, align 8
  store ptr null, ptr %msave_ptr, align 8
  store i64 0, ptr %mlen_ptr, align 8
  call void @proc_spin_unlock(ptr %mlock)
  br label %msg_free_loop

msg_free_loop:
  %cur_m = phi ptr [ %mhead, %do_drain_mailbox ], [ %next_m, %msg_free_body ]
  %m_done = icmp eq ptr %cur_m, null
  br i1 %m_done, label %free_heaps, label %msg_free_body

msg_free_body:
  %mn_ptr = getelementptr inbounds %struct.Message, ptr %cur_m, i64 0, i32 0
  %next_m = load ptr, ptr %mn_ptr, align 8
  call void @numa_free_msg(i64 %node_id, ptr %cur_m)
  br label %msg_free_loop

free_heaps:
  %heap_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 4
  %heap = load ptr, ptr %heap_ptr, align 8
  %has_heap = icmp ne ptr %heap, null
  ; Never call numa_free_pages on the embedded 2 KB initial slab heap (proc + 2432)!
  %embedded_heap = getelementptr inbounds i8, ptr %proc, i64 2432
  %not_embedded = icmp ne ptr %heap, %embedded_heap
  %can_free_heap = and i1 %has_heap, %not_embedded
  br i1 %can_free_heap, label %do_free_heap, label %check_old_heap

do_free_heap:
  %hsz_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 8
  %hsz = load i64, ptr %hsz_ptr, align 8
  %hbytes = shl i64 %hsz, 3
  %hbytes_p = add i64 %hbytes, 4095
  %hpages = lshr i64 %hbytes_p, 12
  store ptr null, ptr %heap_ptr, align 8
  call void @numa_free_pages(i64 %node_id, ptr %heap, i64 %hpages)
  br label %check_old_heap

check_old_heap:
  %oheap_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 9
  %oheap = load ptr, ptr %oheap_ptr, align 8
  %has_oheap = icmp ne ptr %oheap, null
  %o_not_embedded = icmp ne ptr %oheap, %embedded_heap
  %can_free_oheap = and i1 %has_oheap, %o_not_embedded
  br i1 %can_free_oheap, label %do_free_oheap, label %done

do_free_oheap:
  %ohend_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 11
  %ohend = load ptr, ptr %ohend_ptr, align 8
  %o_start = ptrtoint ptr %oheap to i64
  %o_end = ptrtoint ptr %ohend to i64
  %o_valid = icmp ugt i64 %o_end, %o_start
  br i1 %o_valid, label %do_free_oheap_pages, label %done

do_free_oheap_pages:
  %o_bytes = sub i64 %o_end, %o_start
  %o_bytes_p = add i64 %o_bytes, 4095
  %o_pages = lshr i64 %o_bytes_p, 12
  store ptr null, ptr %oheap_ptr, align 8
  call void @numa_free_pages(i64 %node_id, ptr %oheap, i64 %o_pages)
  br label %done

done:
  ret void
}

; =============================================================================
; Ref-Counted Off-Heap Binaries (ProcBin, 16-byte header + payload)
; =============================================================================
; Layout: [0..7] atomic i64 refcount, [8..15] i64 byte_size, [16..] payload

define ptr @procbin_alloc(i64 %node, i64 %size) #0 {
entry:
  %neg = icmp slt i64 %size, 0
  br i1 %neg, label %ret_null, label %calc

calc:
  %total = add i64 %size, 16
  %is_page = icmp ugt i64 %total, 2048
  br i1 %is_page, label %alloc_pages, label %alloc_slab

alloc_pages:
  %tp = add i64 %total, 4095
  %npages = lshr i64 %tp, 12
  %pp = call ptr @numa_alloc_pages(i64 %node, i64 %npages)
  br label %init

alloc_slab:
  %sp = call ptr @numa_alloc_bytes(i64 %node, i64 %total)
  br label %init

init:
  %pb = phi ptr [ %pp, %alloc_pages ], [ %sp, %alloc_slab ]
  %ok = icmp ne ptr %pb, null
  br i1 %ok, label %fill, label %ret_null

fill:
  store atomic i64 1, ptr %pb release, align 8
  %sz_ptr = getelementptr inbounds i64, ptr %pb, i64 1
  store i64 %size, ptr %sz_ptr, align 8
  %old_a = atomicrmw add ptr @g_procbin_allocs, i64 1 monotonic, align 8
  ret ptr %pb

ret_null:
  ret ptr null
}

define void @procbin_incref(ptr %pb) #0 {
entry:
  %is_null = icmp eq ptr %pb, null
  br i1 %is_null, label %done, label %inc

inc:
  %old = atomicrmw add ptr %pb, i64 1 monotonic, align 8
  br label %done

done:
  ret void
}

define void @procbin_decref(ptr %pb) #0 {
entry:
  %is_null = icmp eq ptr %pb, null
  br i1 %is_null, label %done, label %dec

dec:
  %old = atomicrmw sub ptr %pb, i64 1 acq_rel, align 8
  %is_last = icmp eq i64 %old, 1
  br i1 %is_last, label %free_pb, label %done

free_pb:
  %old_f = atomicrmw add ptr @g_procbin_frees, i64 1 monotonic, align 8
  %sz_ptr = getelementptr inbounds i64, ptr %pb, i64 1
  %size = load i64, ptr %sz_ptr, align 8
  %total = add i64 %size, 16
  %was_paged = icmp ugt i64 %total, 2048
  br i1 %was_paged, label %free_pages, label %done

free_pages:
  %tp = add i64 %total, 4095
  %npages = lshr i64 %tp, 12
  call void @numa_free_pages(i64 0, ptr %pb, i64 %npages)
  br label %done

done:
  ret void
}

; =============================================================================
; Reclaiming Generational (Minor + Major) Cheney Copying GC
; ABI: @gc_reclaim_copy, @gc_get_stats, @gc_get_gen_stats
; =============================================================================

define void @gc_get_stats(ptr %out_gcs, ptr %out_reclaimed_words) #0 {
entry:
  %gcs = load atomic i64, ptr @g_gc_count monotonic, align 8
  %rec = load atomic i64, ptr @g_gc_reclaimed_words monotonic, align 8
  %p1 = icmp ne ptr %out_gcs, null
  br i1 %p1, label %s1, label %c2
s1:
  store i64 %gcs, ptr %out_gcs, align 8
  br label %c2
c2:
  %p2 = icmp ne ptr %out_reclaimed_words, null
  br i1 %p2, label %s2, label %done
s2:
  store i64 %rec, ptr %out_reclaimed_words, align 8
  br label %done
done:
  ret void
}

define void @gc_get_gen_stats(ptr %minor_cnt, ptr %major_cnt, ptr %reclaimed_words) #0 {
entry:
  %min = load atomic i64, ptr @g_gc_minor_count monotonic, align 8
  %maj = load atomic i64, ptr @g_gc_major_count monotonic, align 8
  %rec = load atomic i64, ptr @g_gc_reclaimed_words monotonic, align 8
  %p1 = icmp ne ptr %minor_cnt, null
  br i1 %p1, label %s1, label %c2
s1:
  store i64 %min, ptr %minor_cnt, align 8
  br label %c2
c2:
  %p2 = icmp ne ptr %major_cnt, null
  br i1 %p2, label %s2, label %c3
s2:
  store i64 %maj, ptr %major_cnt, align 8
  br label %c3
c3:
  %p3 = icmp ne ptr %reclaimed_words, null
  br i1 %p3, label %s3, label %done
s3:
  store i64 %rec, ptr %reclaimed_words, align 8
  br label %done
done:
  ret void
}

; Copy a single term if its pointer lies in [y_lo, y_hi) OR [o_lo, o_hi); install forwarding ptr.
define internal i64 @gc_copy_one(i64 %term, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur_ptr) #0 {
entry:
  %ptag = and i64 %term, 3
  %is_list = icmp eq i64 %ptag, 1
  br i1 %is_list, label %chk_list_range, label %chk_boxed

chk_boxed:
  %is_boxed = icmp eq i64 %ptag, 2
  br i1 %is_boxed, label %chk_boxed_range, label %ret_same

ret_same:
  ret i64 %term

chk_list_range:
  %laddr = and i64 %term, -4
  %ly_ge = icmp uge i64 %laddr, %y_lo
  %ly_lt = icmp ult i64 %laddr, %y_hi
  %ly_in = and i1 %ly_ge, %ly_lt
  %lo_ge = icmp uge i64 %laddr, %o_lo
  %lo_lt = icmp ult i64 %laddr, %o_hi
  %lo_in = and i1 %lo_ge, %lo_lt
  %l_in = or i1 %ly_in, %lo_in
  br i1 %l_in, label %copy_list, label %ret_same

copy_list:
  %lptr = inttoptr i64 %laddr to ptr
  %w0 = load i64, ptr %lptr, align 8
  %w0_tag = and i64 %w0, 3
  %w0_is_fwd1 = icmp eq i64 %w0_tag, 0
  %w0_nz = icmp ne i64 %w0, 0
  %l_fwd = and i1 %w0_is_fwd1, %w0_nz
  br i1 %l_fwd, label %ret_list_fwd, label %do_copy_list

ret_list_fwd:
  %lf_res = or i64 %w0, 1
  ret i64 %lf_res

do_copy_list:
  %lptr1 = getelementptr inbounds i64, ptr %lptr, i64 1
  %w1 = load i64, ptr %lptr1, align 8
  %dst_l = load ptr, ptr %to_cur_ptr, align 8
  %next_l = getelementptr inbounds i64, ptr %dst_l, i64 2
  store ptr %next_l, ptr %to_cur_ptr, align 8
  store i64 %w0, ptr %dst_l, align 8
  %dst_l1 = getelementptr inbounds i64, ptr %dst_l, i64 1
  store i64 %w1, ptr %dst_l1, align 8
  %dst_l_int = ptrtoint ptr %dst_l to i64
  store i64 %dst_l_int, ptr %lptr, align 8
  %new_list = or i64 %dst_l_int, 1
  ret i64 %new_list

chk_boxed_range:
  %baddr = and i64 %term, -4
  %by_ge = icmp uge i64 %baddr, %y_lo
  %by_lt = icmp ult i64 %baddr, %y_hi
  %by_in = and i1 %by_ge, %by_lt
  %bo_ge = icmp uge i64 %baddr, %o_lo
  %bo_lt = icmp ult i64 %baddr, %o_hi
  %bo_in = and i1 %bo_ge, %bo_lt
  %b_in = or i1 %by_in, %bo_in
  br i1 %b_in, label %copy_boxed, label %ret_same

copy_boxed:
  %bptr = inttoptr i64 %baddr to ptr
  %hdr = load i64, ptr %bptr, align 8
  %hdr_tag = and i64 %hdr, 3
  %b_fwd = icmp eq i64 %hdr_tag, 2
  br i1 %b_fwd, label %ret_boxed_fwd, label %do_copy_boxed

ret_boxed_fwd:
  ret i64 %hdr

do_copy_boxed:
  %arity = lshr i64 %hdr, 6
  %nwords = add i64 %arity, 1
  %dst_b = load ptr, ptr %to_cur_ptr, align 8
  %next_b = getelementptr inbounds i64, ptr %dst_b, i64 %nwords
  store ptr %next_b, ptr %to_cur_ptr, align 8
  br label %cp_words_loop

cp_words_loop:
  %wi = phi i64 [ 0, %do_copy_boxed ], [ %wi_next, %cp_words_loop ]
  %sp = getelementptr inbounds i64, ptr %bptr, i64 %wi
  %dp = getelementptr inbounds i64, ptr %dst_b, i64 %wi
  %wv = load i64, ptr %sp, align 8
  store i64 %wv, ptr %dp, align 8
  %wi_next = add nuw i64 %wi, 1
  %more = icmp ult i64 %wi_next, %nwords
  br i1 %more, label %cp_words_loop, label %finish_boxed

finish_boxed:
  %dst_b_int = ptrtoint ptr %dst_b to i64
  %new_boxed = or i64 %dst_b_int, 2
  store i64 %new_boxed, ptr %bptr, align 8
  ret i64 %new_boxed
}

; Shared root-scan + Cheney breadth-first copy engine across [y_lo, y_hi) U [o_lo, o_hi)
; Copies live roots into *to_cur_ptr (starting at %scan_start) and copies stack to %new_stop.
define internal void @gc_cheney_pass(ptr %proc, i64 %live_x, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %old_stop, ptr %new_stop, i64 %stack_words, ptr %scan_start, ptr %to_cur) #0 {
entry:
  %lx_neg = icmp slt i64 %live_x, 0
  %lx_c1 = select i1 %lx_neg, i64 0, i64 %live_x
  %lx_gt = icmp sgt i64 %lx_c1, 256
  %lx_cnt = select i1 %lx_gt, i64 256, i64 %lx_c1
  %has_x = icmp ugt i64 %lx_cnt, 0
  br i1 %has_x, label %scan_x_loop, label %copy_stack

scan_x_loop:
  %xi = phi i64 [ 0, %entry ], [ %xi_next, %scan_x_loop ]
  %xp = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 30, i64 %xi
  %xv = load i64, ptr %xp, align 8
  %xnew = call i64 @gc_copy_one(i64 %xv, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %xnew, ptr %xp, align 8
  %xi_next = add nuw i64 %xi, 1
  %xmore = icmp ult i64 %xi_next, %lx_cnt
  br i1 %xmore, label %scan_x_loop, label %copy_stack

copy_stack:
  %has_stack = icmp ugt i64 %stack_words, 0
  br i1 %has_stack, label %scan_stack_loop, label %scan_pdict

scan_stack_loop:
  %si = phi i64 [ 0, %copy_stack ], [ %si_next, %scan_stack_next ]
  %osp = getelementptr inbounds i64, ptr %old_stop, i64 %si
  %nsp = getelementptr inbounds i64, ptr %new_stop, i64 %si
  %sv = load i64, ptr %osp, align 8
  %sv_t2 = and i64 %sv, 3
  %is_cp = icmp eq i64 %sv_t2, 0
  %sv_t6 = and i64 %sv, 63
  %is_catch = icmp eq i64 %sv_t6, 27
  %skip_sw = or i1 %is_cp, %is_catch
  br i1 %skip_sw, label %store_raw_sw, label %copy_sw

store_raw_sw:
  store i64 %sv, ptr %nsp, align 8
  br label %scan_stack_next

copy_sw:
  %snew = call i64 @gc_copy_one(i64 %sv, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %snew, ptr %nsp, align 8
  br label %scan_stack_next

scan_stack_next:
  %si_next = add nuw i64 %si, 1
  %smore = icmp ult i64 %si_next, %stack_words
  br i1 %smore, label %scan_stack_loop, label %scan_pdict

scan_pdict:
  %pd_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 29
  %pd_head = load ptr, ptr %pd_ptr, align 8
  br label %pdict_loop

pdict_loop:
  %pd_cur = phi ptr [ %pd_head, %scan_pdict ], [ %pd_next, %pdict_body ]
  %pd_end = icmp eq ptr %pd_cur, null
  br i1 %pd_end, label %scan_mbuf, label %pdict_body

pdict_body:
  %pdk_p = getelementptr inbounds %struct.DictNode, ptr %pd_cur, i64 0, i32 1
  %pdv_p = getelementptr inbounds %struct.DictNode, ptr %pd_cur, i64 0, i32 2
  %pdk = load i64, ptr %pdk_p, align 8
  %pdv = load i64, ptr %pdv_p, align 8
  %pdk_n = call i64 @gc_copy_one(i64 %pdk, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  %pdv_n = call i64 @gc_copy_one(i64 %pdv, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %pdk_n, ptr %pdk_p, align 8
  store i64 %pdv_n, ptr %pdv_p, align 8
  %pdn_p = getelementptr inbounds %struct.DictNode, ptr %pd_cur, i64 0, i32 0
  %pd_next = load ptr, ptr %pdn_p, align 8
  br label %pdict_loop

scan_mbuf:
  %mlock_p = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 22
  call void @proc_spin_lock(ptr %mlock_p)
  %mh_p = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 19
  %m_head = load ptr, ptr %mh_p, align 8
  br label %mbuf_loop

mbuf_loop:
  %m_cur = phi ptr [ %m_head, %scan_mbuf ], [ %m_next, %mbuf_body ]
  %m_end = icmp eq ptr %m_cur, null
  br i1 %m_end, label %mbuf_done, label %mbuf_body

mbuf_body:
  %mt_p = getelementptr inbounds %struct.Message, ptr %m_cur, i64 0, i32 1
  %mt = load i64, ptr %mt_p, align 8
  %mt_n = call i64 @gc_copy_one(i64 %mt, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %mt_n, ptr %mt_p, align 8
  %mn_p = getelementptr inbounds %struct.Message, ptr %m_cur, i64 0, i32 0
  %m_next = load ptr, ptr %mn_p, align 8
  br label %mbuf_loop

mbuf_done:
  call void @proc_spin_unlock(ptr %mlock_p)

  %excr_p = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 17
  %excr = load i64, ptr %excr_p, align 8
  %excr_n = call i64 @gc_copy_one(i64 %excr, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %excr_n, ptr %excr_p, align 8
  br label %cheney_loop

cheney_loop:
  %scan = phi ptr [ %scan_start, %mbuf_done ], [ %scan_next, %cheney_advance ]
  %cur_end = load ptr, ptr %to_cur, align 8
  %scan_int = ptrtoint ptr %scan to i64
  %end_int = ptrtoint ptr %cur_end to i64
  %scan_done = icmp uge i64 %scan_int, %end_int
  br i1 %scan_done, label %done, label %cheney_inspect

cheney_inspect:
  %word = load i64, ptr %scan, align 8
  %wtag = and i64 %word, 3
  %is_hdr = icmp eq i64 %wtag, 0
  br i1 %is_hdr, label %cheney_boxed, label %cheney_cons

cheney_cons:
  %c0 = call i64 @gc_copy_one(i64 %word, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %c0, ptr %scan, align 8
  %c1_p = getelementptr inbounds i64, ptr %scan, i64 1
  %c1_v = load i64, ptr %c1_p, align 8
  %c1 = call i64 @gc_copy_one(i64 %c1_v, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %c1, ptr %c1_p, align 8
  %scan_cons_next = getelementptr inbounds i64, ptr %scan, i64 2
  br label %cheney_advance

cheney_boxed:
  %subtag = and i64 %word, 63
  %arity = lshr i64 %word, 6
  %nwords = add i64 %arity, 1
  %scan_box_next = getelementptr inbounds i64, ptr %scan, i64 %nwords

  %is_tup = icmp eq i64 %subtag, 0
  br i1 %is_tup, label %ch_tup, label %ch_chk_map

ch_tup:
  %te = icmp eq i64 %arity, 0
  br i1 %te, label %cheney_advance, label %ch_tup_loop

ch_tup_loop:
  %ti = phi i64 [ 1, %ch_tup ], [ %ti_next, %ch_tup_loop ]
  %tp = getelementptr inbounds i64, ptr %scan, i64 %ti
  %tv = load i64, ptr %tp, align 8
  %tn = call i64 @gc_copy_one(i64 %tv, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %tn, ptr %tp, align 8
  %ti_next = add nuw i64 %ti, 1
  %tm = icmp ule i64 %ti_next, %arity
  br i1 %tm, label %ch_tup_loop, label %cheney_advance

ch_chk_map:
  %is_map = icmp eq i64 %subtag, 44
  br i1 %is_map, label %ch_map, label %ch_chk_fun

ch_map:
  %ms_p = getelementptr inbounds i64, ptr %scan, i64 1
  %ms = load i64, ptr %ms_p, align 8
  %mcnt = shl i64 %ms, 1
  %me = icmp eq i64 %mcnt, 0
  br i1 %me, label %cheney_advance, label %ch_map_loop

ch_map_loop:
  %mi = phi i64 [ 0, %ch_map ], [ %mi_next, %ch_map_loop ]
  %midx = add i64 %mi, 2
  %mp = getelementptr inbounds i64, ptr %scan, i64 %midx
  %mv = load i64, ptr %mp, align 8
  %mn = call i64 @gc_copy_one(i64 %mv, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %mn, ptr %mp, align 8
  %mi_next = add nuw i64 %mi, 1
  %mm = icmp ult i64 %mi_next, %mcnt
  br i1 %mm, label %ch_map_loop, label %cheney_advance

ch_chk_fun:
  %is_fun = icmp eq i64 %subtag, 20
  br i1 %is_fun, label %ch_fun, label %ch_chk_sub

ch_fun:
  %fhas = icmp ugt i64 %arity, 2
  br i1 %fhas, label %ch_fun_loop, label %cheney_advance

ch_fun_loop:
  %fi = phi i64 [ 3, %ch_fun ], [ %fi_next, %ch_fun_loop ]
  %fp = getelementptr inbounds i64, ptr %scan, i64 %fi
  %fv = load i64, ptr %fp, align 8
  %fn = call i64 @gc_copy_one(i64 %fv, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %fn, ptr %fp, align 8
  %fi_next = add nuw i64 %fi, 1
  %fm = icmp ule i64 %fi_next, %arity
  br i1 %fm, label %ch_fun_loop, label %cheney_advance

ch_chk_sub:
  %is_sub = icmp eq i64 %subtag, 36
  br i1 %is_sub, label %ch_sub, label %cheney_advance

ch_sub:
  %s3p = getelementptr inbounds i64, ptr %scan, i64 3
  %s3v = load i64, ptr %s3p, align 8
  %s3n = call i64 @gc_copy_one(i64 %s3v, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %to_cur)
  store i64 %s3n, ptr %s3p, align 8
  br label %cheney_advance

cheney_advance:
  %scan_next = phi ptr [ %scan_cons_next, %cheney_cons ], [ %scan_box_next, %ch_tup ], [ %scan_box_next, %ch_tup_loop ], [ %scan_box_next, %ch_map ], [ %scan_box_next, %ch_map_loop ], [ %scan_box_next, %ch_fun ], [ %scan_box_next, %ch_fun_loop ], [ %scan_box_next, %ch_chk_sub ], [ %scan_box_next, %ch_sub ]
  br label %cheney_loop

done:
  ret void
}

define i64 @gc_reclaim_copy(ptr %proc, i64 %live_x, i64 %need_words) #0 {
entry:
  %is_null = icmp eq ptr %proc, null
  br i1 %is_null, label %ret_err, label %load_state

load_state:
  %f_heap  = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 4
  %f_htop  = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 5
  %f_stop  = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 6
  %f_hend  = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 7
  %f_hsz   = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 8
  %f_oheap = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 9
  %f_ohtop = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 10
  %f_ohend = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 11
  %f_node  = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 26

  %y_heap  = load ptr, ptr %f_heap, align 8
  %y_htop  = load ptr, ptr %f_htop, align 8
  %y_stop  = load ptr, ptr %f_stop, align 8
  %y_hend  = load ptr, ptr %f_hend, align 8
  %y_sz    = load i64, ptr %f_hsz, align 8
  %o_heap  = load ptr, ptr %f_oheap, align 8
  %o_htop  = load ptr, ptr %f_ohtop, align 8
  %o_hend  = load ptr, ptr %f_ohend, align 8
  %node_id = load i64, ptr %f_node, align 8

  %y_lo = ptrtoint ptr %y_heap to i64
  %y_hi = ptrtoint ptr %y_htop to i64
  %y_s_int = ptrtoint ptr %y_stop to i64
  %y_e_int = ptrtoint ptr %y_hend to i64

  %y_used_bytes = sub i64 %y_hi, %y_lo
  %y_used_words = lshr i64 %y_used_bytes, 3
  %stack_bytes = sub i64 %y_e_int, %y_s_int
  %stack_words = lshr i64 %stack_bytes, 3

  %emb_heap = getelementptr inbounds i8, ptr %proc, i64 2432
  %need_neg = icmp slt i64 %need_words, 0
  %need_pos = select i1 %need_neg, i64 0, i64 %need_words

  ; Explicit erlang:garbage_collect/0 passes need_words == 0 -> always Major GC!
  %is_explicit_major = icmp sle i64 %need_words, 0
  br i1 %is_explicit_major, label %do_major, label %try_minor

; ---------------------------------------------------------------------------
; MINOR GC: promote young survivors into old_heap, reset young heap
; ---------------------------------------------------------------------------
try_minor:
  %has_oheap = icmp ne ptr %o_heap, null
  br i1 %has_oheap, label %chk_oheap_room, label %alloc_oheap

alloc_oheap:
  ; Initial old-gen arena: max(y_used_words * 2, 4096) words (min 32 KB)
  %ydbl = shl i64 %y_used_words, 1
  %o_lt = icmp ult i64 %ydbl, 4096
  %o_init_w = select i1 %o_lt, i64 4096, i64 %ydbl
  %o_init_b = shl i64 %o_init_w, 3
  %o_ib_p = add i64 %o_init_b, 4095
  %o_init_pages = lshr i64 %o_ib_p, 12
  %new_oheap = call ptr @numa_alloc_pages(i64 %node_id, i64 %o_init_pages)
  %o_fail = icmp eq ptr %new_oheap, null
  br i1 %o_fail, label %do_major, label %init_oheap_ok

init_oheap_ok:
  %o_act_b = shl i64 %o_init_pages, 12
  %new_ohend = getelementptr inbounds i8, ptr %new_oheap, i64 %o_act_b
  store ptr %new_oheap, ptr %f_oheap, align 8
  store ptr %new_oheap, ptr %f_ohtop, align 8
  store ptr %new_ohend, ptr %f_ohend, align 8
  br label %chk_oheap_room

chk_oheap_room:
  %cur_oheap = phi ptr [ %o_heap, %try_minor ], [ %new_oheap, %init_oheap_ok ]
  %cur_ohtop = phi ptr [ %o_htop, %try_minor ], [ %new_oheap, %init_oheap_ok ]
  %cur_ohend = phi ptr [ %o_hend, %try_minor ], [ %new_ohend, %init_oheap_ok ]

  %ohtop_i = ptrtoint ptr %cur_ohtop to i64
  %ohend_i = ptrtoint ptr %cur_ohend to i64
  %o_free_b = sub i64 %ohend_i, %ohtop_i
  %o_free_w = lshr i64 %o_free_b, 3
  %promo_need = add i64 %y_used_words, 64
  %fits_old_gen = icmp uge i64 %o_free_w, %promo_need
  br i1 %fits_old_gen, label %run_minor, label %do_major

run_minor:
  ; Allocate fresh empty young heap for stack + need_pos + headroom
  %ny_req1 = add i64 %stack_words, %need_pos
  %ny_req2 = add i64 %ny_req1, 1024
  %ny_lt = icmp ult i64 %ny_req2, 2048
  %ny_w = select i1 %ny_lt, i64 2048, i64 %ny_req2
  %ny_b = shl i64 %ny_w, 3
  %ny_bp = add i64 %ny_b, 4095
  %ny_pages = lshr i64 %ny_bp, 12
  %ny_heap = call ptr @numa_alloc_pages(i64 %node_id, i64 %ny_pages)
  %ny_fail = icmp eq ptr %ny_heap, null
  br i1 %ny_fail, label %ret_err, label %minor_copy

minor_copy:
  %ny_act_b = shl i64 %ny_pages, 12
  %ny_act_w = lshr i64 %ny_act_b, 3
  %ny_hend = getelementptr inbounds i8, ptr %ny_heap, i64 %ny_act_b
  %ny_soff = sub i64 %ny_act_b, %stack_bytes
  %ny_stop = getelementptr inbounds i8, ptr %ny_heap, i64 %ny_soff

  %m_cur = alloca ptr, align 8
  store ptr %cur_ohtop, ptr %m_cur, align 8
  ; Promote ONLY [y_lo, y_hi) into old_heap (pass o_lo=0, o_hi=0 so old_heap stays untouched)
  call void @gc_cheney_pass(ptr %proc, i64 %live_x, i64 %y_lo, i64 %y_hi, i64 0, i64 0, ptr %y_stop, ptr %ny_stop, i64 %stack_words, ptr %cur_ohtop, ptr %m_cur)

  %new_ohtop = load ptr, ptr %m_cur, align 8
  %new_ohtop_i = ptrtoint ptr %new_ohtop to i64
  %promo_b = sub i64 %new_ohtop_i, %ohtop_i
  %promo_w = lshr i64 %promo_b, 3

  ; Install empty young heap & updated old_htop
  store ptr %ny_heap, ptr %f_heap, align 8
  store ptr %ny_heap, ptr %f_htop, align 8
  store ptr %ny_stop, ptr %f_stop, align 8
  store ptr %ny_hend, ptr %f_hend, align 8
  store i64 %ny_act_w, ptr %f_hsz, align 8
  store ptr %new_ohtop, ptr %f_ohtop, align 8

  ; Account Minor GC stats
  %m1 = atomicrmw add ptr @g_gc_minor_count, i64 1 monotonic, align 8
  %m2 = atomicrmw add ptr @g_gc_count, i64 1 monotonic, align 8
  %m_has_rec = icmp ugt i64 %y_used_words, %promo_w
  %m_diff = sub i64 %y_used_words, %promo_w
  %m_rec = select i1 %m_has_rec, i64 %m_diff, i64 0
  %m3 = atomicrmw add ptr @g_gc_reclaimed_words, i64 %m_rec monotonic, align 8

  ; Reclaim old young-heap pages (never free embedded 2 KB slab heap!)
  %my_nn = icmp ne ptr %y_heap, null
  %my_ne = icmp ne ptr %y_heap, %emb_heap
  %my_free = and i1 %my_nn, %my_ne
  br i1 %my_free, label %minor_free_y, label %ret_ok

minor_free_y:
  %my_tb = shl i64 %y_sz, 3
  %my_tbp = add i64 %my_tb, 4095
  %my_pages = lshr i64 %my_tbp, 12
  call void @numa_free_pages(i64 %node_id, ptr %y_heap, i64 %my_pages)
  br label %ret_ok

; ---------------------------------------------------------------------------
; MAJOR GC: full-heap Cheney copy across both young & old heaps, reclaim both
; ---------------------------------------------------------------------------
do_major:
  %maj_oheap = load ptr, ptr %f_oheap, align 8
  %maj_ohtop = load ptr, ptr %f_ohtop, align 8
  %maj_ohend = load ptr, ptr %f_ohend, align 8
  %maj_has_o = icmp ne ptr %maj_oheap, null
  %o_lo_raw = ptrtoint ptr %maj_oheap to i64
  %o_hi_raw = ptrtoint ptr %maj_ohtop to i64
  %o_lo = select i1 %maj_has_o, i64 %o_lo_raw, i64 0
  %o_hi = select i1 %maj_has_o, i64 %o_hi_raw, i64 0
  %o_used_b = sub i64 %o_hi, %o_lo
  %o_used_w = lshr i64 %o_used_b, 3

  %tot_used_w = add i64 %y_used_words, %o_used_w
  %sum1 = add i64 %tot_used_w, %stack_words
  %sum2 = add i64 %sum1, %need_pos
  %min_req = add i64 %sum2, 1024
  %fits_y = icmp ule i64 %min_req, %y_sz
  %y_ge_2k = icmp uge i64 %y_sz, 2048
  %keep_sz = and i1 %fits_y, %y_ge_2k
  %doubled = shl i64 %y_sz, 1
  %grown1 = add i64 %min_req, 1024
  %dbl_gt = icmp ugt i64 %doubled, %grown1
  %grown = select i1 %dbl_gt, i64 %doubled, i64 %grown1
  %cand_sz = select i1 %keep_sz, i64 %y_sz, i64 %grown
  %lt_2k = icmp ult i64 %cand_sz, 2048
  %target_words = select i1 %lt_2k, i64 2048, i64 %cand_sz

  %target_bytes = shl i64 %target_words, 3
  %tb_p = add i64 %target_bytes, 4095
  %new_pages = lshr i64 %tb_p, 12
  %new_heap = call ptr @numa_alloc_pages(i64 %node_id, i64 %new_pages)
  %alloc_fail = icmp eq ptr %new_heap, null
  br i1 %alloc_fail, label %ret_err, label %major_copy

major_copy:
  %actual_bytes = shl i64 %new_pages, 12
  %actual_words = lshr i64 %actual_bytes, 3
  %new_hend = getelementptr inbounds i8, ptr %new_heap, i64 %actual_bytes
  %new_stop_off = sub i64 %actual_bytes, %stack_bytes
  %new_stop = getelementptr inbounds i8, ptr %new_heap, i64 %new_stop_off

  %to_cur = alloca ptr, align 8
  store ptr %new_heap, ptr %to_cur, align 8
  call void @gc_cheney_pass(ptr %proc, i64 %live_x, i64 %y_lo, i64 %y_hi, i64 %o_lo, i64 %o_hi, ptr %y_stop, ptr %new_stop, i64 %stack_words, ptr %new_heap, ptr %to_cur)

  %final_htop = load ptr, ptr %to_cur, align 8
  %final_int = ptrtoint ptr %final_htop to i64
  %new_lo = ptrtoint ptr %new_heap to i64
  %live_bytes = sub i64 %final_int, %new_lo
  %live_words = lshr i64 %live_bytes, 3

  ; Install compacted young heap & clear old_heap
  store ptr %new_heap, ptr %f_heap, align 8
  store ptr %final_htop, ptr %f_htop, align 8
  store ptr %new_stop, ptr %f_stop, align 8
  store ptr %new_hend, ptr %f_hend, align 8
  store i64 %actual_words, ptr %f_hsz, align 8
  store ptr null, ptr %f_oheap, align 8
  store ptr null, ptr %f_ohtop, align 8
  store ptr null, ptr %f_ohend, align 8

  ; Account Major GC stats
  %j1 = atomicrmw add ptr @g_gc_major_count, i64 1 monotonic, align 8
  %j2 = atomicrmw add ptr @g_gc_count, i64 1 monotonic, align 8
  %has_rec = icmp ugt i64 %tot_used_w, %live_words
  %rec_diff = sub i64 %tot_used_w, %live_words
  %reclaimed = select i1 %has_rec, i64 %rec_diff, i64 0
  %j3 = atomicrmw add ptr @g_gc_reclaimed_words, i64 %reclaimed monotonic, align 8

  ; Reclaim previous young heap pages (never free embedded 2 KB slab heap!)
  %y_nn = icmp ne ptr %y_heap, null
  %y_ne = icmp ne ptr %y_heap, %emb_heap
  %can_free_y = and i1 %y_nn, %y_ne
  br i1 %can_free_y, label %major_free_y, label %major_chk_o

major_free_y:
  %y_tb = shl i64 %y_sz, 3
  %y_tbp = add i64 %y_tb, 4095
  %y_pages = lshr i64 %y_tbp, 12
  call void @numa_free_pages(i64 %node_id, ptr %y_heap, i64 %y_pages)
  br label %major_chk_o

major_chk_o:
  %o_nn = icmp ne ptr %maj_oheap, null
  %o_ne = icmp ne ptr %maj_oheap, %emb_heap
  %can_free_o = and i1 %o_nn, %o_ne
  br i1 %can_free_o, label %major_free_o, label %ret_ok

major_free_o:
  %oe_i = ptrtoint ptr %maj_ohend to i64
  %o_valid = icmp ugt i64 %oe_i, %o_lo_raw
  br i1 %o_valid, label %do_major_free_o, label %ret_ok

do_major_free_o:
  %o_tb = sub i64 %oe_i, %o_lo_raw
  %o_tbp = add i64 %o_tb, 4095
  %o_pages = lshr i64 %o_tbp, 12
  call void @numa_free_pages(i64 %node_id, ptr %maj_oheap, i64 %o_pages)
  br label %ret_ok

ret_ok:
  ret i64 0

ret_err:
  ret i64 -1
}

; =============================================================================
; Lock-Free 64-bit Atomic Arrays (ABI: @atomics_*, 1-based idx 1..arity)
; =============================================================================
; Layout: [0]=arity (i64), [1]=signed_flag (i64), [2..arity+1]=atomic i64 slots

define ptr @atomics_new(i64 %arity, i32 %signed) #0 {
entry:
  %bad = icmp sle i64 %arity, 0
  %too_big = icmp sgt i64 %arity, 1048576
  %inv = or i1 %bad, %too_big
  br i1 %inv, label %ret_null, label %alloc

alloc:
  %words = add i64 %arity, 2
  %bytes = shl i64 %words, 3
  %arr = call ptr @numa_alloc_bytes(i64 0, i64 %bytes)
  %ok = icmp ne ptr %arr, null
  br i1 %ok, label %init, label %ret_null

init:
  store i64 %arity, ptr %arr, align 8
  %s64 = zext i32 %signed to i64
  %sp = getelementptr inbounds i64, ptr %arr, i64 1
  store i64 %s64, ptr %sp, align 8
  ret ptr %arr

ret_null:
  ret ptr null
}

define i64 @atomics_size(ptr %arr) #0 {
entry:
  %is_null = icmp eq ptr %arr, null
  br i1 %is_null, label %ret_zero, label %load_sz

load_sz:
  %sz = load i64, ptr %arr, align 8
  ret i64 %sz

ret_zero:
  ret i64 0
}

define i64 @atomics_get(ptr %arr, i64 %idx) #0 {
entry:
  %is_null = icmp eq ptr %arr, null
  br i1 %is_null, label %ret_zero, label %chk_bounds

chk_bounds:
  %arity = load i64, ptr %arr, align 8
  %ge1 = icmp sge i64 %idx, 1
  %le_a = icmp sle i64 %idx, %arity
  %ok = and i1 %ge1, %le_a
  br i1 %ok, label %do_get, label %ret_zero

do_get:
  %slot = add i64 %idx, 1
  %ep = getelementptr inbounds i64, ptr %arr, i64 %slot
  %v = load atomic i64, ptr %ep acquire, align 8
  ret i64 %v

ret_zero:
  ret i64 0
}

define void @atomics_put(ptr %arr, i64 %idx, i64 %val) #0 {
entry:
  %is_null = icmp eq ptr %arr, null
  br i1 %is_null, label %done, label %chk_bounds

chk_bounds:
  %arity = load i64, ptr %arr, align 8
  %ge1 = icmp sge i64 %idx, 1
  %le_a = icmp sle i64 %idx, %arity
  %ok = and i1 %ge1, %le_a
  br i1 %ok, label %do_put, label %done

do_put:
  %slot = add i64 %idx, 1
  %ep = getelementptr inbounds i64, ptr %arr, i64 %slot
  store atomic i64 %val, ptr %ep release, align 8
  br label %done

done:
  ret void
}

define i64 @atomics_add_get(ptr %arr, i64 %idx, i64 %incr) #0 {
entry:
  %is_null = icmp eq ptr %arr, null
  br i1 %is_null, label %ret_zero, label %chk_bounds

chk_bounds:
  %arity = load i64, ptr %arr, align 8
  %ge1 = icmp sge i64 %idx, 1
  %le_a = icmp sle i64 %idx, %arity
  %ok = and i1 %ge1, %le_a
  br i1 %ok, label %do_add, label %ret_zero

do_add:
  %slot = add i64 %idx, 1
  %ep = getelementptr inbounds i64, ptr %arr, i64 %slot
  %old = atomicrmw add ptr %ep, i64 %incr acq_rel, align 8
  %res = add i64 %old, %incr
  ret i64 %res

ret_zero:
  ret i64 0
}

define i64 @atomics_exchange(ptr %arr, i64 %idx, i64 %val) #0 {
entry:
  %is_null = icmp eq ptr %arr, null
  br i1 %is_null, label %ret_zero, label %chk_bounds

chk_bounds:
  %arity = load i64, ptr %arr, align 8
  %ge1 = icmp sge i64 %idx, 1
  %le_a = icmp sle i64 %idx, %arity
  %ok = and i1 %ge1, %le_a
  br i1 %ok, label %do_xchg, label %ret_zero

do_xchg:
  %slot = add i64 %idx, 1
  %ep = getelementptr inbounds i64, ptr %arr, i64 %slot
  %old = atomicrmw xchg ptr %ep, i64 %val acq_rel, align 8
  ret i64 %old

ret_zero:
  ret i64 0
}

define i64 @atomics_cas(ptr %arr, i64 %idx, i64 %exp, i64 %des, ptr %out_ok) #0 {
entry:
  %is_null = icmp eq ptr %arr, null
  br i1 %is_null, label %ret_fail, label %chk_bounds

chk_bounds:
  %arity = load i64, ptr %arr, align 8
  %ge1 = icmp sge i64 %idx, 1
  %le_a = icmp sle i64 %idx, %arity
  %ok = and i1 %ge1, %le_a
  br i1 %ok, label %do_cas, label %ret_fail

do_cas:
  %slot = add i64 %idx, 1
  %ep = getelementptr inbounds i64, ptr %arr, i64 %slot
  %cmpx = cmpxchg ptr %ep, i64 %exp, i64 %des acq_rel acquire, align 8
  %actual = extractvalue { i64, i1 } %cmpx, 0
  %succ = extractvalue { i64, i1 } %cmpx, 1
  %has_out = icmp ne ptr %out_ok, null
  br i1 %has_out, label %store_ok, label %ret_actual

store_ok:
  %succ64 = zext i1 %succ to i64
  store i64 %succ64, ptr %out_ok, align 8
  br label %ret_actual

ret_actual:
  ret i64 %actual

ret_fail:
  %has_out2 = icmp ne ptr %out_ok, null
  br i1 %has_out2, label %store_fail, label %ret_zero

store_fail:
  store i64 0, ptr %out_ok, align 8
  br label %ret_zero

ret_zero:
  ret i64 0
}

attributes #0 = { "no-builtins" }
