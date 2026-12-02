; =============================================================================
; xbeam SMP/NUMA Runtime — Multi-Core SMP Scheduler, Work-Stealing & Boot
; =============================================================================
; Target-independent LLVM 23 IR (opaque pointers, no target triple/datalayout).
; Adheres strictly to docs/ABI.md.

%struct.Process = type {
  i64,            ; 0  (+0)    pid
  i64,            ; 1  (+8)    status        - 0=FREE, 1=RUNNABLE, 2=RUNNING, 3=WAITING, 4=EXITED, 5=SUSPENDED
  i64,            ; 2  (+16)   fcalls        - remaining reductions (default slice = 4000)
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

%struct.Scheduler = type {
  i64,            ; 0  (+0)   id               - 0-based scheduler index
  i64,            ; 1  (+8)   cpu_id           - hardware CPU ID
  i64,            ; 2  (+16)  numa_node        - NUMA node ID
  i64,            ; 3  (+24)  state            - 0=INIT, 1=RUNNING, 2=IDLE, 3=STOPPED
  ptr,            ; 4  (+32)  current          - currently executing %struct.Process*
  ptr,            ; 5  (+40)  rq_head          - local run queue head
  ptr,            ; 6  (+48)  rq_tail          - local run queue tail
  i64,            ; 7  (+56)  rq_len           - runnable process count
  i64,            ; 8  (+64)  rq_lock          - atomic spinlock
  i64,            ; 9  (+72)  reductions_total - total reductions executed
  i64,            ; 10 (+80)  steals_local     - intra-NUMA work steals
  i64,            ; 11 (+88)  steals_remote    - cross-NUMA work steals
  ptr,            ; 12 (+96)  numa_ptr         - %struct.NumaNode*
  ptr             ; 13 (+104) scratch_buf      - per-scheduler scratch buffer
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

; HAL declarations (docs/ABI.md section 4.1)
declare i64  @hal_time_ns()
declare i64  @hal_cpu_count()
declare i64  @hal_spawn_cpu_thread(i64 %cpu_id, ptr %entry_fn, ptr %arg)
declare void @hal_yield()
declare i64  @hal_load_beam_bundle(ptr %out_buf_ptr, ptr %out_len_ptr)
declare i64  @hal_write(ptr %buf, i64 %len)
declare i64  @hal_tcp_recv(i32 %fd, ptr %buf, i64 %len)
declare i32  @hal_kq_create()
declare i32  @hal_kq_watch_read(i32 %kq, i32 %fd, i64 %udata)
declare i32  @hal_kq_unwatch(i32 %kq, i32 %fd)
declare i64  @hal_kq_poll(i32 %kq, ptr %out_fds, ptr %out_udata, i64 %max_ev, i32 %timeout_ms)

; Core BEAM VM declarations (docs/ABI.md section 4.2)
declare void @atom_init()
declare i64  @atom_intern(ptr %utf8, i64 %len)
declare ptr  @beam_load_module(ptr %data, i64 %len)
declare ptr  @beam_find_export(i64 %mod_atom, i64 %fun_atom, i64 %arity)
declare i64  @beam_exec_slice(ptr %proc)
declare void @ets_init()

; JIT declarations (docs/ABI.md section 4.4)
declare void @jit_init()
declare i64  @jit_is_enabled()
declare i64  @jit_detect_arch()
declare void @jit_get_stats(ptr %out_mods, ptr %out_funcs, ptr %out_entries)
declare i64  @jit_compile_module(ptr %mod)

; NUMA & Process runtime declarations (ir/runtime/numa.ll, process.ll)
declare i64  @numa_init()
declare i64  @numa_node_count()
declare i64  @numa_cpu_to_node(i64 %cpu_id)
declare i64  @numa_distance(i64 %node_a, i64 %node_b)
declare ptr  @numa_get_node(i64 %node_id)
declare void @numa_record_migration()
declare void @numa_print_stats()
declare void @rt_memzero(ptr %dst, i64 %bytes)
declare void @rt_memcpy(ptr %dst, ptr %src, i64 %bytes)

declare void @proc_init()
declare i64  @proc_alive_count()
declare i64  @proc_spawn(ptr %parent, i64 %mod_atom, i64 %fun_atom, i64 %arity, ptr %args)
declare i64  @proc_send(i64 %dest_pid, i64 %msg_term)
declare i64  @proc_whereis(i64 %name_atom)
declare i64  @proc_deep_copy_term(i64 %numa_node, i64 %term)
declare void @proc_exit(ptr %proc, i64 %reason)

; =============================================================================
; Global Scheduler State
; =============================================================================

@g_num_scheds      = global i64 1, align 8
@g_dirty_cpu_scheds = global i64 1, align 8
@g_dirty_io_scheds  = global i64 10, align 8
@g_schedulers      = global [64 x %struct.Scheduler] zeroinitializer, align 8
@g_node_sched_ptrs = global [64 x [64 x ptr]] zeroinitializer, align 8
@g_node_sched_cnts = global [64 x i64] zeroinitializer, align 8

; Lifecycle & root process state
@g_shutdown        = global i64 0, align 8
@g_root_pid        = global i64 0, align 8
@g_root_result     = global i64 0, align 8
@g_root_done       = global i64 0, align 8

; Timer wheel / timed-wait tracking (up to 1024 concurrent timed receives)
@g_timer_procs     = global [1024 x ptr] zeroinitializer, align 8
@g_timer_lock      = global i64 0, align 8
@g_timer_count     = global i64 0, align 8

; Scheduled send_after / start_timer entries (up to 512 concurrent timers)
%struct.SendTimer = type {
  i64,            ; 0 (+0)  active (0=free, 1=active)
  i64,            ; 1 (+8)  deadline_ns
  i64,            ; 2 (+16) dest (PID or registered name atom)
  i64,            ; 3 (+24) msg (deep-copied Eterm)
  i64             ; 4 (+32) ref (immediate ref Eterm)
}
@g_send_timers      = global [512 x %struct.SendTimer] zeroinitializer, align 8
@g_send_timer_lock  = global i64 0, align 8
@g_send_timer_count = global i64 0, align 8

; Event-driven kqueue I/O poller state (256 concurrent active sockets)
%struct.IoWatch = type {
  i32,            ; 0 (+0)  fd
  i32,            ; 1 (+4)  mode (0=inactive, 1=once, 2=true)
  i64             ; 2 (+8)  owner_pid
}
@g_iopoll_watches   = global [256 x %struct.IoWatch] zeroinitializer, align 8
@g_iopoll_lock      = global i64 0, align 8
@g_iopoll_kq        = global i32 -1, align 4
@g_iopoll_started   = global i64 0, align 8
@g_iopoll_done      = global i64 1, align 8
@g_atom_tcp         = global i64 0, align 8
@g_atom_tcp_closed  = global i64 0, align 8
@.str_tcp           = private unnamed_addr constant [3 x i8]  c"tcp"
@.str_tcp_closed    = private unnamed_addr constant [10 x i8] c"tcp_closed"

; String constants
@.str_main         = private unnamed_addr constant [4 x i8] c"main"
@.str_start        = private unnamed_addr constant [5 x i8] c"start"
@.str_sched_hdr    = private unnamed_addr constant [25 x i8] c"[xbeam] Scheduler stats:\0A"
@.str_sched_id     = private unnamed_addr constant [8 x i8]  c"  sched="
@.str_sched_numa   = private unnamed_addr constant [6 x i8]  c" numa="
@.str_sched_reds   = private unnamed_addr constant [6 x i8]  c" reds="
@.str_sched_sloc   = private unnamed_addr constant [13 x i8] c" steal_local="
@.str_sched_srem   = private unnamed_addr constant [14 x i8] c" steal_remote="
@.str_jit_hdr      = private unnamed_addr constant [27 x i8] c"[xbeam] JIT stats: enabled="
@.str_jit_arch     = private unnamed_addr constant [6 x i8]  c" arch="
@.str_arch_arm64   = private unnamed_addr constant [5 x i8]  c"arm64"
@.str_arch_x86     = private unnamed_addr constant [6 x i8]  c"x86_64"
@.str_arch_unk     = private unnamed_addr constant [7 x i8]  c"unknown"
@.str_jit_mods     = private unnamed_addr constant [6 x i8]  c" mods="
@.str_jit_funcs    = private unnamed_addr constant [7 x i8]  c" funcs="
@.str_jit_entries  = private unnamed_addr constant [9 x i8]  c" entries="
@.str_nl           = private unnamed_addr constant [1 x i8]  c"\0A"

; =============================================================================
; Internal Spinlock Helpers
; =============================================================================

define internal void @sched_spin_lock(ptr %lock_ptr) #0 {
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

define internal void @sched_spin_unlock(ptr %lock_ptr) #0 {
entry:
  store atomic i64 0, ptr %lock_ptr release, align 8
  ret void
}

; =============================================================================
; Scheduler Queries
; =============================================================================

define i64 @sched_count() #0 {
entry:
  %n = load i64, ptr @g_num_scheds, align 8
  ret i64 %n
}

define i64 @sched_dirty_cpu_count() #0 {
entry:
  %n = load i64, ptr @g_dirty_cpu_scheds, align 8
  ret i64 %n
}

define i64 @sched_dirty_io_count() #0 {
entry:
  %n = load i64, ptr @g_dirty_io_scheds, align 8
  ret i64 %n
}

define ptr @sched_get(i64 %sched_id) #0 {
entry:
  %n = load i64, ptr @g_num_scheds, align 8
  %ok = icmp ult i64 %sched_id, %n
  %safe = select i1 %ok, i64 %sched_id, i64 0
  %p = getelementptr inbounds [64 x %struct.Scheduler], ptr @g_schedulers, i64 0, i64 %safe
  ret ptr %p
}

; =============================================================================
; Scheduler Initialization (ABI: @sched_init)
; =============================================================================

define i64 @sched_init(i64 %num_scheds) #0 {
entry:
  %use_hal = icmp sle i64 %num_scheds, 0
  br i1 %use_hal, label %query_hal, label %clamp

query_hal:
  %hcpus = call i64 @hal_cpu_count()
  br label %clamp

clamp:
  %raw = phi i64 [ %num_scheds, %entry ], [ %hcpus, %query_hal ]
  %lt1 = icmp slt i64 %raw, 1
  %c1 = select i1 %lt1, i64 1, i64 %raw
  %gt64 = icmp sgt i64 %c1, 64
  %ns = select i1 %gt64, i64 64, i64 %c1
  store i64 %ns, ptr @g_num_scheds, align 8
  store i64 %ns, ptr @g_dirty_cpu_scheds, align 8
  store i64 10, ptr @g_dirty_io_scheds, align 8

  ; Zero scheduler array and per-node scheduler count array
  call void @rt_memzero(ptr @g_schedulers, i64 7168)
  call void @rt_memzero(ptr @g_node_sched_cnts, i64 512)

  ; Initialize each scheduler and attach it to its home NUMA node
  br label %sched_loop

sched_loop:
  %sid = phi i64 [ 0, %clamp ], [ %sid_next, %sched_loop ]
  %sptr = getelementptr inbounds [64 x %struct.Scheduler], ptr @g_schedulers, i64 0, i64 %sid
  %nid = call i64 @numa_cpu_to_node(i64 %sid)
  %nstruct = call ptr @numa_get_node(i64 %nid)

  %f_id = getelementptr inbounds %struct.Scheduler, ptr %sptr, i64 0, i32 0
  store i64 %sid, ptr %f_id, align 8
  %f_cpu = getelementptr inbounds %struct.Scheduler, ptr %sptr, i64 0, i32 1
  store i64 %sid, ptr %f_cpu, align 8
  %f_numa = getelementptr inbounds %struct.Scheduler, ptr %sptr, i64 0, i32 2
  store i64 %nid, ptr %f_numa, align 8
  %f_state = getelementptr inbounds %struct.Scheduler, ptr %sptr, i64 0, i32 3
  store atomic i64 0, ptr %f_state release, align 8
  %f_nptr = getelementptr inbounds %struct.Scheduler, ptr %sptr, i64 0, i32 12
  store ptr %nstruct, ptr %f_nptr, align 8

  ; Append sptr to @g_node_sched_ptrs[nid][cnt]
  %cnt_ptr = getelementptr inbounds [64 x i64], ptr @g_node_sched_cnts, i64 0, i64 %nid
  %cnt = load i64, ptr %cnt_ptr, align 8
  %slot = getelementptr inbounds [64 x [64 x ptr]], ptr @g_node_sched_ptrs, i64 0, i64 %nid, i64 %cnt
  store ptr %sptr, ptr %slot, align 8
  %cnt_inc = add i64 %cnt, 1
  store i64 %cnt_inc, ptr %cnt_ptr, align 8

  %sid_next = add nuw i64 %sid, 1
  %more_s = icmp ult i64 %sid_next, %ns
  br i1 %more_s, label %sched_loop, label %wire_nodes

wire_nodes:
  %nnodes = call i64 @numa_node_count()
  br label %node_loop

node_loop:
  %ni = phi i64 [ 0, %wire_nodes ], [ %ni_next, %node_loop ]
  %np = call ptr @numa_get_node(i64 %ni)
  %nc_ptr = getelementptr inbounds [64 x i64], ptr @g_node_sched_cnts, i64 0, i64 %ni
  %nc = load i64, ptr %nc_ptr, align 8
  %arr_ptr = getelementptr inbounds [64 x [64 x ptr]], ptr @g_node_sched_ptrs, i64 0, i64 %ni, i64 0

  %nf_cnt = getelementptr inbounds %struct.NumaNode, ptr %np, i64 0, i32 1
  store i64 %nc, ptr %nf_cnt, align 8
  %nf_scheds = getelementptr inbounds %struct.NumaNode, ptr %np, i64 0, i32 2
  store ptr %arr_ptr, ptr %nf_scheds, align 8

  %ni_next = add nuw i64 %ni, 1
  %more_n = icmp ult i64 %ni_next, %nnodes
  br i1 %more_n, label %node_loop, label %done

done:
  ret i64 %ns
}

; =============================================================================
; Per-Scheduler Run Queue Operations
; =============================================================================

define internal void @sched_rq_push(ptr %sched, ptr %proc) #0 {
entry:
  %lock_ptr = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 8
  call void @sched_spin_lock(ptr %lock_ptr)

  %p_next = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 27
  store ptr null, ptr %p_next, align 8
  %p_sched = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 25
  store ptr %sched, ptr %p_sched, align 8

  %head_ptr = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 5
  %tail_ptr = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 6
  %len_ptr  = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 7

  %old_tail = load ptr, ptr %tail_ptr, align 8
  %empty = icmp eq ptr %old_tail, null
  br i1 %empty, label %push_empty, label %push_nonempty

push_empty:
  store ptr %proc, ptr %head_ptr, align 8
  store ptr %proc, ptr %tail_ptr, align 8
  br label %push_done

push_nonempty:
  %ot_next = getelementptr inbounds %struct.Process, ptr %old_tail, i64 0, i32 27
  store ptr %proc, ptr %ot_next, align 8
  store ptr %proc, ptr %tail_ptr, align 8
  br label %push_done

push_done:
  %old_len = load i64, ptr %len_ptr, align 8
  %new_len = add i64 %old_len, 1
  store atomic i64 %new_len, ptr %len_ptr release, align 8
  call void @sched_spin_unlock(ptr %lock_ptr)
  ret void
}

define internal ptr @sched_rq_pop(ptr %sched) #0 {
entry:
  %len_ptr = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 7
  %quick_len = load atomic i64, ptr %len_ptr monotonic, align 8
  %is_empty = icmp sle i64 %quick_len, 0
  br i1 %is_empty, label %ret_null, label %take_lock

take_lock:
  %lock_ptr = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 8
  call void @sched_spin_lock(ptr %lock_ptr)

  %head_ptr = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 5
  %tail_ptr = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 6
  %head = load ptr, ptr %head_ptr, align 8
  %no_proc = icmp eq ptr %head, null
  br i1 %no_proc, label %unlock_null, label %do_pop

do_pop:
  %h_next_ptr = getelementptr inbounds %struct.Process, ptr %head, i64 0, i32 27
  %next = load ptr, ptr %h_next_ptr, align 8
  store ptr null, ptr %h_next_ptr, align 8
  store ptr %next, ptr %head_ptr, align 8
  %now_empty = icmp eq ptr %next, null
  br i1 %now_empty, label %clear_tail, label %dec_len

clear_tail:
  store ptr null, ptr %tail_ptr, align 8
  br label %dec_len

dec_len:
  %old_len = load i64, ptr %len_ptr, align 8
  %new_len = sub i64 %old_len, 1
  store atomic i64 %new_len, ptr %len_ptr release, align 8
  call void @sched_spin_unlock(ptr %lock_ptr)
  ret ptr %head

unlock_null:
  call void @sched_spin_unlock(ptr %lock_ptr)
  br label %ret_null

ret_null:
  ret ptr null
}

; =============================================================================
; NUMA-Aware Process Enqueue (Local NUMA Node Least-Loaded Scheduler)
; =============================================================================

define void @sched_enqueue(ptr %proc) #0 {
entry:
  %pnode_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 26
  %pnode = load i64, ptr %pnode_ptr, align 8
  %nstruct = call ptr @numa_get_node(i64 %pnode)

  %ncnt_ptr = getelementptr inbounds %struct.NumaNode, ptr %nstruct, i64 0, i32 1
  %ncnt = load i64, ptr %ncnt_ptr, align 8
  %has_local = icmp sgt i64 %ncnt, 0
  br i1 %has_local, label %scan_local, label %fallback_s0

fallback_s0:
  %s0 = getelementptr inbounds [64 x %struct.Scheduler], ptr @g_schedulers, i64 0, i64 0
  call void @sched_rq_push(ptr %s0, ptr %proc)
  ret void

scan_local:
  %arr_ptr = getelementptr inbounds %struct.NumaNode, ptr %nstruct, i64 0, i32 2
  %arr = load ptr, ptr %arr_ptr, align 8
  %first_s = load ptr, ptr %arr, align 8
  %first_len_ptr = getelementptr inbounds %struct.Scheduler, ptr %first_s, i64 0, i32 7
  %first_len = load atomic i64, ptr %first_len_ptr monotonic, align 8
  %only_one = icmp eq i64 %ncnt, 1
  br i1 %only_one, label %push_best, label %loop

loop:
  %i = phi i64 [ 1, %scan_local ], [ %i_next, %loop ]
  %best_s = phi ptr [ %first_s, %scan_local ], [ %best_s_next, %loop ]
  %best_len = phi i64 [ %first_len, %scan_local ], [ %best_len_next, %loop ]

  %sp_slot = getelementptr inbounds ptr, ptr %arr, i64 %i
  %cand = load ptr, ptr %sp_slot, align 8
  %clen_ptr = getelementptr inbounds %struct.Scheduler, ptr %cand, i64 0, i32 7
  %clen = load atomic i64, ptr %clen_ptr monotonic, align 8

  %better = icmp slt i64 %clen, %best_len
  %best_s_next = select i1 %better, ptr %cand, ptr %best_s
  %best_len_next = select i1 %better, i64 %clen, i64 %best_len

  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, %ncnt
  br i1 %more, label %loop, label %push_best

push_best:
  %chosen = phi ptr [ %first_s, %scan_local ], [ %best_s_next, %loop ]
  call void @sched_rq_push(ptr %chosen, ptr %proc)
  ret void
}

; =============================================================================
; Two-Phase NUMA-Aware Work Stealing
; =============================================================================
; Phase 1: Steal from peer schedulers on the SAME NUMA node first.
; Phase 2: Steal from remote NUMA nodes only when the local node has no work,
;          ordered by NUMA distance, recording cross-NUMA migrations.

define internal ptr @sched_steal(ptr %thief) #0 {
entry:
  %my_numa_ptr = getelementptr inbounds %struct.Scheduler, ptr %thief, i64 0, i32 2
  %my_numa = load i64, ptr %my_numa_ptr, align 8
  %nstruct_ptr = getelementptr inbounds %struct.Scheduler, ptr %thief, i64 0, i32 12
  %my_nstruct = load ptr, ptr %nstruct_ptr, align 8

  ; Phase 1: Intra-NUMA work stealing
  %lcnt_ptr = getelementptr inbounds %struct.NumaNode, ptr %my_nstruct, i64 0, i32 1
  %lcnt = load i64, ptr %lcnt_ptr, align 8
  %has_peers = icmp sgt i64 %lcnt, 1
  br i1 %has_peers, label %local_init, label %remote_init

local_init:
  %larr_ptr = getelementptr inbounds %struct.NumaNode, ptr %my_nstruct, i64 0, i32 2
  %larr = load ptr, ptr %larr_ptr, align 8
  br label %local_loop

local_loop:
  %li = phi i64 [ 0, %local_init ], [ %li_next, %local_next ]
  %lslot = getelementptr inbounds ptr, ptr %larr, i64 %li
  %peer = load ptr, ptr %lslot, align 8
  %is_self = icmp eq ptr %peer, %thief
  br i1 %is_self, label %local_next, label %try_local_pop

try_local_pop:
  %lproc = call ptr @sched_rq_pop(ptr %peer)
  %lgot = icmp ne ptr %lproc, null
  br i1 %lgot, label %local_stolen, label %local_next

local_stolen:
  %sl_ptr = getelementptr inbounds %struct.Scheduler, ptr %thief, i64 0, i32 10
  %old_sl = load i64, ptr %sl_ptr, align 8
  %new_sl = add i64 %old_sl, 1
  store i64 %new_sl, ptr %sl_ptr, align 8
  ret ptr %lproc

local_next:
  %li_next = add nuw i64 %li, 1
  %lmore = icmp ult i64 %li_next, %lcnt
  br i1 %lmore, label %local_loop, label %remote_init

; Phase 2: Cross-NUMA work stealing (nearest nodes first via ring offset)
remote_init:
  %nnodes = call i64 @numa_node_count()
  %multi_numa = icmp ugt i64 %nnodes, 1
  br i1 %multi_numa, label %remote_node_loop, label %ret_null

remote_node_loop:
  %step = phi i64 [ 1, %remote_init ], [ %step_next, %remote_node_next ]
  %sum = add i64 %my_numa, %step
  %rnid = urem i64 %sum, %nnodes
  %rnstruct = call ptr @numa_get_node(i64 %rnid)
  %rcnt_ptr = getelementptr inbounds %struct.NumaNode, ptr %rnstruct, i64 0, i32 1
  %rcnt = load i64, ptr %rcnt_ptr, align 8
  %rhas = icmp sgt i64 %rcnt, 0
  br i1 %rhas, label %remote_sched_init, label %remote_node_next

remote_sched_init:
  %rarr_ptr = getelementptr inbounds %struct.NumaNode, ptr %rnstruct, i64 0, i32 2
  %rarr = load ptr, ptr %rarr_ptr, align 8
  br label %remote_sched_loop

remote_sched_loop:
  %ri = phi i64 [ 0, %remote_sched_init ], [ %ri_next, %remote_sched_next ]
  %rslot = getelementptr inbounds ptr, ptr %rarr, i64 %ri
  %rpeer = load ptr, ptr %rslot, align 8
  %rproc = call ptr @sched_rq_pop(ptr %rpeer)
  %rgot = icmp ne ptr %rproc, null
  br i1 %rgot, label %remote_stolen, label %remote_sched_next

remote_stolen:
  %sr_ptr = getelementptr inbounds %struct.Scheduler, ptr %thief, i64 0, i32 11
  %old_sr = load i64, ptr %sr_ptr, align 8
  %new_sr = add i64 %old_sr, 1
  store i64 %new_sr, ptr %sr_ptr, align 8
  call void @numa_record_migration()
  ret ptr %rproc

remote_sched_next:
  %ri_next = add nuw i64 %ri, 1
  %rmore_s = icmp ult i64 %ri_next, %rcnt
  br i1 %rmore_s, label %remote_sched_loop, label %remote_node_next

remote_node_next:
  %step_next = add nuw i64 %step, 1
  %rmore_n = icmp ult i64 %step_next, %nnodes
  br i1 %rmore_n, label %remote_node_loop, label %ret_null

ret_null:
  ret ptr null
}

; =============================================================================
; Timer / Sleep Wheel for Timed Receive (receive ... after T)
; =============================================================================

define internal void @sched_add_timer(ptr %proc) #0 {
entry:
  call void @sched_spin_lock(ptr @g_timer_lock)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i_next, %next ]
  %free_idx = phi i64 [ -1, %entry ], [ %free_idx_next, %next ]
  %slot = getelementptr inbounds [1024 x ptr], ptr @g_timer_procs, i64 0, i64 %i
  %cur = load ptr, ptr %slot, align 8
  ; Avoid inserting duplicate timer entry for the same process
  %is_dup = icmp eq ptr %cur, %proc
  br i1 %is_dup, label %unlock, label %chk_free

chk_free:
  %is_free = icmp eq ptr %cur, null
  %no_free = icmp eq i64 %free_idx, -1
  %take_free = and i1 %is_free, %no_free
  %free_idx_next = select i1 %take_free, i64 %i, i64 %free_idx
  br label %next

next:
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, 1024
  br i1 %more, label %loop, label %do_insert

do_insert:
  %has_free = icmp sge i64 %free_idx_next, 0
  br i1 %has_free, label %insert, label %unlock

insert:
  %ins_slot = getelementptr inbounds [1024 x ptr], ptr @g_timer_procs, i64 0, i64 %free_idx_next
  store ptr %proc, ptr %ins_slot, align 8
  %old_c = atomicrmw add ptr @g_timer_count, i64 1 acq_rel, align 8
  br label %unlock

unlock:
  call void @sched_spin_unlock(ptr @g_timer_lock)
  ret void
}

define internal void @sched_deliver_timer_msg(i64 %dest, i64 %msg) #0 {
entry:
  %tag = and i64 %dest, 15
  %is_pid = icmp eq i64 %tag, 3
  br i1 %is_pid, label %send_pid, label %resolve_atom

resolve_atom:
  %resolved = call i64 @proc_whereis(i64 %dest)
  %rtag = and i64 %resolved, 15
  %r_is_pid = icmp eq i64 %rtag, 3
  br i1 %r_is_pid, label %send_resolved, label %done

send_resolved:
  %s1 = call i64 @proc_send(i64 %resolved, i64 %msg)
  br label %done

send_pid:
  %s0 = call i64 @proc_send(i64 %dest, i64 %msg)
  br label %done

done:
  ret void
}

; ABI: @proc_send_after(i64 %ms, i64 %dest, i64 %msg, i64 %ref) -> %ref
define i64 @proc_send_after(i64 %ms, i64 %dest, i64 %msg, i64 %ref) #0 {
entry:
  %copied = call i64 @proc_deep_copy_term(i64 0, i64 %msg)
  %immediate = icmp sle i64 %ms, 0
  br i1 %immediate, label %fire_now, label %schedule

fire_now:
  call void @sched_deliver_timer_msg(i64 %dest, i64 %copied)
  ret i64 %ref

schedule:
  %now = call i64 @hal_time_ns()
  %delta_ns = mul i64 %ms, 1000000
  %deadline = add i64 %now, %delta_ns

  call void @sched_spin_lock(ptr @g_send_timer_lock)
  br label %loop

loop:
  %i = phi i64 [ 0, %schedule ], [ %i_next, %next ]
  %slot = getelementptr inbounds [512 x %struct.SendTimer], ptr @g_send_timers, i64 0, i64 %i
  %act_ptr = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 0
  %act = load i64, ptr %act_ptr, align 8
  %is_free = icmp eq i64 %act, 0
  br i1 %is_free, label %insert, label %next

insert:
  store i64 1, ptr %act_ptr, align 8
  %f1 = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 1
  store i64 %deadline, ptr %f1, align 8
  %f2 = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 2
  store i64 %dest, ptr %f2, align 8
  %f3 = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 3
  store i64 %copied, ptr %f3, align 8
  %f4 = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 4
  store i64 %ref, ptr %f4, align 8
  %old_c = atomicrmw add ptr @g_send_timer_count, i64 1 monotonic, align 8
  br label %unlock

next:
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, 512
  br i1 %more, label %loop, label %unlock

unlock:
  call void @sched_spin_unlock(ptr @g_send_timer_lock)
  ret i64 %ref
}

; ABI: @proc_cancel_timer(i64 %ref) -> remaining ms small int or ATOM_FALSE (11)
define i64 @proc_cancel_timer(i64 %ref) #0 {
entry:
  call void @sched_spin_lock(ptr @g_send_timer_lock)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i_next, %next ]
  %slot = getelementptr inbounds [512 x %struct.SendTimer], ptr @g_send_timers, i64 0, i64 %i
  %act_ptr = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 0
  %act = load i64, ptr %act_ptr, align 8
  %is_act = icmp ne i64 %act, 0
  br i1 %is_act, label %chk_ref, label %next

chk_ref:
  %ref_ptr = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 4
  %sref = load i64, ptr %ref_ptr, align 8
  %match = icmp eq i64 %sref, %ref
  br i1 %match, label %found, label %next

found:
  %dl_ptr = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 1
  %dl = load i64, ptr %dl_ptr, align 8
  store i64 0, ptr %act_ptr, align 8
  %old_c = atomicrmw sub ptr @g_send_timer_count, i64 1 monotonic, align 8
  call void @sched_spin_unlock(ptr @g_send_timer_lock)
  %now = call i64 @hal_time_ns()
  %has_rem = icmp ugt i64 %dl, %now
  %diff = sub i64 %dl, %now
  %rem_ns = select i1 %has_rem, i64 %diff, i64 0
  %rem_ms = udiv i64 %rem_ns, 1000000
  %sh = shl i64 %rem_ms, 4
  %tagged = or i64 %sh, 15
  ret i64 %tagged

next:
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, 512
  br i1 %more, label %loop, label %not_found

not_found:
  call void @sched_spin_unlock(ptr @g_send_timer_lock)
  ret i64 11
}

define internal void @sched_check_send_timers() #0 {
entry:
  %cnt = load atomic i64, ptr @g_send_timer_count monotonic, align 8
  %none = icmp sle i64 %cnt, 0
  br i1 %none, label %done, label %scan

scan:
  %dests = alloca [32 x i64], align 8
  %msgs  = alloca [32 x i64], align 8
  %now = call i64 @hal_time_ns()
  call void @sched_spin_lock(ptr @g_send_timer_lock)
  br label %loop

loop:
  %i = phi i64 [ 0, %scan ], [ %i_next, %next ]
  %fired = phi i64 [ 0, %scan ], [ %fired_next, %next ]
  %slot = getelementptr inbounds [512 x %struct.SendTimer], ptr @g_send_timers, i64 0, i64 %i
  %act_ptr = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 0
  %act = load i64, ptr %act_ptr, align 8
  %is_act = icmp ne i64 %act, 0
  br i1 %is_act, label %chk_exp, label %next

chk_exp:
  %dl_ptr = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 1
  %dl = load i64, ptr %dl_ptr, align 8
  %exp = icmp uge i64 %now, %dl
  %room = icmp ult i64 %fired, 32
  %do_fire = and i1 %exp, %room
  br i1 %do_fire, label %collect, label %next

collect:
  %d_ptr = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 2
  %m_ptr = getelementptr inbounds %struct.SendTimer, ptr %slot, i64 0, i32 3
  %dv = load i64, ptr %d_ptr, align 8
  %mv = load i64, ptr %m_ptr, align 8
  store i64 0, ptr %act_ptr, align 8
  %old_c = atomicrmw sub ptr @g_send_timer_count, i64 1 monotonic, align 8
  %dd = getelementptr inbounds [32 x i64], ptr %dests, i64 0, i64 %fired
  %md = getelementptr inbounds [32 x i64], ptr %msgs, i64 0, i64 %fired
  store i64 %dv, ptr %dd, align 8
  store i64 %mv, ptr %md, align 8
  %f_inc = add i64 %fired, 1
  br label %next

next:
  %fired_next = phi i64 [ %f_inc, %collect ], [ %fired, %loop ], [ %fired, %chk_exp ]
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, 512
  br i1 %more, label %loop, label %unlock

unlock:
  call void @sched_spin_unlock(ptr @g_send_timer_lock)
  %any = icmp ugt i64 %fired_next, 0
  br i1 %any, label %deliver_loop, label %done

deliver_loop:
  %di = phi i64 [ 0, %unlock ], [ %di_next, %deliver_loop ]
  %dp = getelementptr inbounds [32 x i64], ptr %dests, i64 0, i64 %di
  %mp = getelementptr inbounds [32 x i64], ptr %msgs, i64 0, i64 %di
  %dval = load i64, ptr %dp, align 8
  %mval = load i64, ptr %mp, align 8
  call void @sched_deliver_timer_msg(i64 %dval, i64 %mval)
  %di_next = add nuw i64 %di, 1
  %dmore = icmp ult i64 %di_next, %fired_next
  br i1 %dmore, label %deliver_loop, label %done

done:
  ret void
}

define internal void @sched_check_timers() #0 {
entry:
  call void @sched_check_send_timers()
  %cnt = load atomic i64, ptr @g_timer_count acquire, align 8
  %none = icmp sle i64 %cnt, 0
  br i1 %none, label %done, label %scan

scan:
  %to_wake = alloca [32 x ptr], align 8
  %now = call i64 @hal_time_ns()
  call void @sched_spin_lock(ptr @g_timer_lock)
  br label %loop

loop:
  %i = phi i64 [ 0, %scan ], [ %i_next, %next ]
  %wcnt = phi i64 [ 0, %scan ], [ %wcnt_next, %next ]
  %slot = getelementptr inbounds [1024 x ptr], ptr @g_timer_procs, i64 0, i64 %i
  %p = load ptr, ptr %slot, align 8
  %is_null = icmp eq ptr %p, null
  br i1 %is_null, label %next, label %check_proc

check_proc:
  %st_ptr = getelementptr inbounds %struct.Process, ptr %p, i64 0, i32 1
  %st = load atomic i64, ptr %st_ptr acquire, align 8
  %still_waiting = icmp eq i64 %st, 3
  br i1 %still_waiting, label %check_deadline, label %remove_slot

check_deadline:
  %to_ptr = getelementptr inbounds %struct.Process, ptr %p, i64 0, i32 24
  %deadline = load i64, ptr %to_ptr, align 8
  %no_to = icmp eq i64 %deadline, 0
  br i1 %no_to, label %remove_slot, label %cmp_time

cmp_time:
  %expired = icmp uge i64 %now, %deadline
  %room = icmp ult i64 %wcnt, 32
  %can_wake = and i1 %expired, %room
  br i1 %can_wake, label %wake_proc, label %next

wake_proc:
  store i64 0, ptr %to_ptr, align 8
  store ptr null, ptr %slot, align 8
  %old_c1 = atomicrmw sub ptr @g_timer_count, i64 1 acq_rel, align 8
  %cmpx = cmpxchg ptr %st_ptr, i64 3, i64 1 acq_rel acquire, align 8
  %woke = extractvalue { i64, i1 } %cmpx, 1
  br i1 %woke, label %collect_wake, label %next

collect_wake:
  %wslot = getelementptr inbounds [32 x ptr], ptr %to_wake, i64 0, i64 %wcnt
  store ptr %p, ptr %wslot, align 8
  %wcnt_inc = add i64 %wcnt, 1
  br label %next

remove_slot:
  store ptr null, ptr %slot, align 8
  %old_c2 = atomicrmw sub ptr @g_timer_count, i64 1 acq_rel, align 8
  br label %next

next:
  %wcnt_next = phi i64 [ %wcnt_inc, %collect_wake ], [ %wcnt, %loop ], [ %wcnt, %cmp_time ], [ %wcnt, %wake_proc ], [ %wcnt, %remove_slot ]
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, 1024
  br i1 %more, label %loop, label %unlock

unlock:
  call void @sched_spin_unlock(ptr @g_timer_lock)
  %any_woke = icmp ugt i64 %wcnt_next, 0
  br i1 %any_woke, label %enq_loop, label %done

enq_loop:
  %wi = phi i64 [ 0, %unlock ], [ %wi_next, %enq_loop ]
  %wp_slot = getelementptr inbounds [32 x ptr], ptr %to_wake, i64 0, i64 %wi
  %wp = load ptr, ptr %wp_slot, align 8
  call void @sched_enqueue(ptr %wp)
  %wi_next = add nuw i64 %wi, 1
  %wmore = icmp ult i64 %wi_next, %wcnt_next
  br i1 %wmore, label %enq_loop, label %done

done:
  ret void
}

; =============================================================================
; Main SMP Scheduler Worker Loop (ABI: @sched_worker_loop)
; =============================================================================

define void @sched_worker_loop(ptr %sched) #0 {
entry:
  %state_ptr = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 3
  %cur_ptr   = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 4
  %reds_ptr  = getelementptr inbounds %struct.Scheduler, ptr %sched, i64 0, i32 9
  store atomic i64 1, ptr %state_ptr release, align 8
  br label %loop_head

loop_head:
  %shut = load atomic i64, ptr @g_shutdown acquire, align 8
  %is_shut = icmp ne i64 %shut, 0
  br i1 %is_shut, label %exit_loop, label %check_timers

check_timers:
  call void @sched_check_timers()

  ; Try local run queue first
  %p_local = call ptr @sched_rq_pop(ptr %sched)
  %has_local = icmp ne ptr %p_local, null
  br i1 %has_local, label %run_proc, label %try_steal

try_steal:
  %p_stolen = call ptr @sched_steal(ptr %sched)
  %has_stolen = icmp ne ptr %p_stolen, null
  br i1 %has_stolen, label %run_proc, label %idle_check

idle_check:
  store atomic i64 2, ptr %state_ptr release, align 8  ; 2 = IDLE
  %rdone = load atomic i64, ptr @g_root_done acquire, align 8
  %root_finished = icmp ne i64 %rdone, 0
  br i1 %root_finished, label %trigger_shutdown, label %check_alive

check_alive:
  %alive = call i64 @proc_alive_count()
  %none_alive = icmp sle i64 %alive, 0
  br i1 %none_alive, label %trigger_shutdown, label %do_yield

trigger_shutdown:
  store atomic i64 1, ptr @g_shutdown release, align 8
  br label %exit_loop

do_yield:
  call void @hal_yield()
  br label %loop_head

run_proc:
  %proc = phi ptr [ %p_local, %check_timers ], [ %p_stolen, %try_steal ]
  %pst_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 1
  ; Atomically transition RUNNABLE (1) -> RUNNING (2); skip if killed externally (status == 4)!
  %pre_cmpx = cmpxchg ptr %pst_ptr, i64 1, i64 2 acq_rel acquire, align 8
  %got_run = extractvalue { i64, i1 } %pre_cmpx, 1
  br i1 %got_run, label %exec_proc, label %loop_head

exec_proc:
  store atomic i64 1, ptr %state_ptr release, align 8  ; 1 = RUNNING
  store ptr %proc, ptr %cur_ptr, align 8

  ; Fresh 4000-reduction slice
  %psched_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 25
  store ptr %sched, ptr %psched_ptr, align 8
  %fcalls_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 2
  store i64 4000, ptr %fcalls_ptr, align 8

  ; Execute BEAM bytecode / JIT slice
  %rc = call i64 @beam_exec_slice(ptr %proc)

  ; Account executed reductions
  %rem_fcalls = load i64, ptr %fcalls_ptr, align 8
  %used_raw = sub i64 4000, %rem_fcalls
  %used_le0 = icmp sle i64 %used_raw, 0
  %used = select i1 %used_le0, i64 1, i64 %used_raw
  %old_reds = load i64, ptr %reds_ptr, align 8
  %new_reds = add i64 %old_reds, %used
  store i64 %new_reds, ptr %reds_ptr, align 8

  store ptr null, ptr %cur_ptr, align 8

  ; Handle slice return code: 0=YIELD, 1=WAIT, 2=EXIT, 3=TRAP
  switch i64 %rc, label %handle_yield [
    i64 0, label %handle_yield
    i64 1, label %handle_wait
    i64 2, label %handle_exit
    i64 3, label %handle_yield
  ]

handle_yield:
  ; Atomically transition RUNNING (2) -> RUNNABLE (1); if killed (4), do NOT resurrect!
  %y_cmpx = cmpxchg ptr %pst_ptr, i64 2, i64 1 acq_rel acquire, align 8
  %y_ok = extractvalue { i64, i1 } %y_cmpx, 1
  br i1 %y_ok, label %yield_push, label %loop_head

yield_push:
  call void @sched_rq_push(ptr %sched, ptr %proc)
  br label %loop_head

handle_wait:
  ; Lock-coupled wakeup check to prevent lost wakeups between send and wait
  %mlock_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 22
  call void @sched_spin_lock(ptr %mlock_ptr)
  %msave_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 21
  %msave = load ptr, ptr %msave_ptr, align 8
  %has_new_msg = icmp ne ptr %msave, null
  br i1 %has_new_msg, label %wait_cancelled, label %go_wait

wait_cancelled:
  call void @sched_spin_unlock(ptr %mlock_ptr)
  %wc_cmpx = cmpxchg ptr %pst_ptr, i64 2, i64 1 acq_rel acquire, align 8
  %wc_ok = extractvalue { i64, i1 } %wc_cmpx, 1
  br i1 %wc_ok, label %yield_push, label %loop_head

go_wait:
  ; Atomically transition RUNNING (2) -> WAITING (3); if killed (4), do NOT resurrect!
  %w_cmpx = cmpxchg ptr %pst_ptr, i64 2, i64 3 acq_rel acquire, align 8
  %w_ok = extractvalue { i64, i1 } %w_cmpx, 1
  call void @sched_spin_unlock(ptr %mlock_ptr)
  br i1 %w_ok, label %chk_wait_timer, label %loop_head

chk_wait_timer:
  %to_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 24
  %to_ns = load i64, ptr %to_ptr, align 8
  %has_to = icmp ne i64 %to_ns, 0
  br i1 %has_to, label %reg_timer, label %loop_head

reg_timer:
  call void @sched_add_timer(ptr %proc)
  br label %loop_head

handle_exit:
  %pid_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 0
  %pid = load i64, ptr %pid_ptr, align 8
  %rpid = load i64, ptr @g_root_pid, align 8
  %is_root = icmp eq i64 %pid, %rpid
  br i1 %is_root, label %root_exited, label %finish_exit

root_exited:
  %x0_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 30, i64 0
  %res = load i64, ptr %x0_ptr, align 8
  store i64 %res, ptr @g_root_result, align 8
  store atomic i64 1, ptr @g_root_done release, align 8
  store atomic i64 1, ptr @g_shutdown release, align 8
  br label %finish_exit

finish_exit:
  %excc_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 16
  %excc = load i64, ptr %excc_ptr, align 8
  %excr_ptr = getelementptr inbounds %struct.Process, ptr %proc, i64 0, i32 17
  %excr = load i64, ptr %excr_ptr, align 8
  %has_exc = icmp ne i64 %excc, 0
  ; Normal exit atom = 0x30B = 779
  %reason = select i1 %has_exc, i64 %excr, i64 779
  call void @proc_exit(ptr %proc, i64 %reason)
  br label %loop_head

exit_loop:
  store atomic i64 3, ptr %state_ptr release, align 8  ; 3 = STOPPED
  ret void
}

; Convenience wrapper by scheduler ID
define void @xbeam_scheduler_loop(i64 %sched_id) #0 {
entry:
  %s = call ptr @sched_get(i64 %sched_id)
  call void @sched_worker_loop(ptr %s)
  ret void
}

; =============================================================================
; Start All SMP Schedulers & Coordinate Clean Shutdown (ABI: @sched_start_all)
; =============================================================================

define void @sched_start_all() #0 {
entry:
  %ns = load i64, ptr @g_num_scheds, align 8
  %has_workers = icmp ugt i64 %ns, 1
  br i1 %has_workers, label %spawn_loop, label %run_sched0

spawn_loop:
  %sid = phi i64 [ 1, %entry ], [ %sid_next, %spawn_next ]
  %sptr = getelementptr inbounds [64 x %struct.Scheduler], ptr @g_schedulers, i64 0, i64 %sid
  %rc = call i64 @hal_spawn_cpu_thread(i64 %sid, ptr @sched_worker_loop, ptr %sptr)
  %failed = icmp ne i64 %rc, 0
  br i1 %failed, label %mark_stopped, label %spawn_next

mark_stopped:
  %st_ptr = getelementptr inbounds %struct.Scheduler, ptr %sptr, i64 0, i32 3
  store atomic i64 3, ptr %st_ptr release, align 8
  br label %spawn_next

spawn_next:
  %sid_next = add nuw i64 %sid, 1
  %more = icmp ult i64 %sid_next, %ns
  br i1 %more, label %spawn_loop, label %run_sched0

run_sched0:
  %s0 = getelementptr inbounds [64 x %struct.Scheduler], ptr @g_schedulers, i64 0, i64 0
  call void @sched_worker_loop(ptr %s0)

  ; Ensure shutdown flag is visible to all secondary schedulers
  store atomic i64 1, ptr @g_shutdown release, align 8

  ; Wait for secondary schedulers to reach STOPPED (state == 3)
  br i1 %has_workers, label %wait_outer, label %done

wait_outer:
  %spin_cnt = phi i64 [ 0, %run_sched0 ], [ %spin_next, %wait_yield ]
  br label %wait_check_loop

wait_check_loop:
  %wi = phi i64 [ 1, %wait_outer ], [ %wi_next, %wait_check_loop ]
  %all_done = phi i1 [ true, %wait_outer ], [ %all_done_next, %wait_check_loop ]
  %ws = getelementptr inbounds [64 x %struct.Scheduler], ptr @g_schedulers, i64 0, i64 %wi
  %wst_ptr = getelementptr inbounds %struct.Scheduler, ptr %ws, i64 0, i32 3
  %wst = load atomic i64, ptr %wst_ptr acquire, align 8
  %is_stopped = icmp eq i64 %wst, 3
  %is_init = icmp eq i64 %wst, 0
  %worker_ok = or i1 %is_stopped, %is_init
  %all_done_next = and i1 %all_done, %worker_ok
  %wi_next = add nuw i64 %wi, 1
  %wmore = icmp ult i64 %wi_next, %ns
  br i1 %wmore, label %wait_check_loop, label %wait_decide

wait_decide:
  br i1 %all_done_next, label %done, label %wait_yield

wait_yield:
  call void @hal_yield()
  %spin_next = add nuw i64 %spin_cnt, 1
  %keep_waiting = icmp ult i64 %spin_next, 100000
  br i1 %keep_waiting, label %wait_outer, label %done

done:
  ; Wait briefly for kqueue I/O poller thread (if started) to exit cleanly
  br label %wait_iopoll

wait_iopoll:
  %ip_spin = phi i64 [ 0, %done ], [ %ip_spin_next, %wait_iopoll_yield ]
  %ip_done = load atomic i64, ptr @g_iopoll_done acquire, align 8
  %ip_ok = icmp ne i64 %ip_done, 0
  br i1 %ip_ok, label %sched_all_ret, label %wait_iopoll_yield

wait_iopoll_yield:
  call void @hal_yield()
  %ip_spin_next = add nuw i64 %ip_spin, 1
  %ip_keep = icmp ult i64 %ip_spin_next, 10000
  br i1 %ip_keep, label %wait_iopoll, label %sched_all_ret

sched_all_ret:
  ret void
}

; =============================================================================
; Event-Driven kqueue I/O Poller (ABI: @iopoll_watch, @iopoll_unwatch)
; =============================================================================

define internal i64 @iopoll_get_atom_tcp() #0 {
entry:
  %c = load atomic i64, ptr @g_atom_tcp acquire, align 8
  %has = icmp ne i64 %c, 0
  br i1 %has, label %ret_c, label %intern
ret_c:
  ret i64 %c
intern:
  %a = call i64 @atom_intern(ptr @.str_tcp, i64 3)
  store atomic i64 %a, ptr @g_atom_tcp release, align 8
  ret i64 %a
}

define internal i64 @iopoll_get_atom_tcp_closed() #0 {
entry:
  %c = load atomic i64, ptr @g_atom_tcp_closed acquire, align 8
  %has = icmp ne i64 %c, 0
  br i1 %has, label %ret_c, label %intern
ret_c:
  ret i64 %c
intern:
  %a = call i64 @atom_intern(ptr @.str_tcp_closed, i64 10)
  store atomic i64 %a, ptr @g_atom_tcp_closed release, align 8
  ret i64 %a
}

define internal void @iopoll_ensure_started_locked() #0 {
entry:
  %started = load atomic i64, ptr @g_iopoll_started acquire, align 8
  %is_up = icmp ne i64 %started, 0
  br i1 %is_up, label %done, label %create_kq

create_kq:
  %kq = call i32 @hal_kq_create()
  %kq_ok = icmp sge i32 %kq, 0
  br i1 %kq_ok, label %spawn_thr, label %mark_done

mark_done:
  store atomic i64 1, ptr @g_iopoll_started release, align 8
  br label %done

spawn_thr:
  store i32 %kq, ptr @g_iopoll_kq, align 4
  store atomic i64 0, ptr @g_iopoll_done release, align 8
  store atomic i64 1, ptr @g_iopoll_started release, align 8
  %rc = call i64 @hal_spawn_cpu_thread(i64 0, ptr @iopoll_thread_entry, ptr null)
  %sfail = icmp ne i64 %rc, 0
  br i1 %sfail, label %spawn_failed, label %done

spawn_failed:
  store atomic i64 1, ptr @g_iopoll_done release, align 8
  br label %done

done:
  ret void
}

; ABI: i32 @iopoll_watch(i32 %fd, i64 %owner_pid, i32 %mode)
; mode: 0 = false (unwatch), 1 = once, 2 = true
define i32 @iopoll_watch(i32 %fd, i64 %owner_pid, i32 %mode) #0 {
entry:
  %bad_fd = icmp slt i32 %fd, 0
  br i1 %bad_fd, label %ret_err, label %chk_mode

chk_mode:
  %is_off = icmp eq i32 %mode, 0
  br i1 %is_off, label %do_unwatch, label %do_watch

do_unwatch:
  call void @iopoll_unwatch(i32 %fd)
  ret i32 0

do_watch:
  call void @sched_spin_lock(ptr @g_iopoll_lock)
  call void @iopoll_ensure_started_locked()
  %kq = load i32, ptr @g_iopoll_kq, align 4
  %kq_bad = icmp slt i32 %kq, 0
  br i1 %kq_bad, label %unlock_err, label %find_slot

find_slot:
  br label %loop

loop:
  %i = phi i64 [ 0, %find_slot ], [ %i_next, %next ]
  %free_idx = phi i64 [ -1, %find_slot ], [ %free_idx_next, %next ]
  %w = getelementptr inbounds [256 x %struct.IoWatch], ptr @g_iopoll_watches, i64 0, i64 %i
  %w_fd_p = getelementptr inbounds %struct.IoWatch, ptr %w, i64 0, i32 0
  %w_mode_p = getelementptr inbounds %struct.IoWatch, ptr %w, i64 0, i32 1
  %w_mode = load i32, ptr %w_mode_p, align 4
  %is_act = icmp ne i32 %w_mode, 0
  br i1 %is_act, label %chk_same_fd, label %chk_free

chk_same_fd:
  %w_fd = load i32, ptr %w_fd_p, align 4
  %same_fd = icmp eq i32 %w_fd, %fd
  br i1 %same_fd, label %use_slot, label %next

chk_free:
  %no_free = icmp eq i64 %free_idx, -1
  %fi_upd = select i1 %no_free, i64 %i, i64 %free_idx
  br label %next

next:
  %free_idx_next = phi i64 [ %free_idx, %chk_same_fd ], [ %fi_upd, %chk_free ]
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, 256
  br i1 %more, label %loop, label %chk_found_free

chk_found_free:
  %has_free = icmp sge i64 %free_idx_next, 0
  br i1 %has_free, label %use_slot, label %unlock_err

use_slot:
  %slot = phi i64 [ %i, %chk_same_fd ], [ %free_idx_next, %chk_found_free ]
  %sw = getelementptr inbounds [256 x %struct.IoWatch], ptr @g_iopoll_watches, i64 0, i64 %slot
  %sf0 = getelementptr inbounds %struct.IoWatch, ptr %sw, i64 0, i32 0
  %sf1 = getelementptr inbounds %struct.IoWatch, ptr %sw, i64 0, i32 1
  %sf2 = getelementptr inbounds %struct.IoWatch, ptr %sw, i64 0, i32 2
  store i32 %fd, ptr %sf0, align 4
  store i32 %mode, ptr %sf1, align 4
  store i64 %owner_pid, ptr %sf2, align 8
  %krc = call i32 @hal_kq_watch_read(i32 %kq, i32 %fd, i64 %slot)
  call void @sched_spin_unlock(ptr @g_iopoll_lock)
  ret i32 %krc

unlock_err:
  call void @sched_spin_unlock(ptr @g_iopoll_lock)
  br label %ret_err

ret_err:
  ret i32 -1
}

; ABI: void @iopoll_unwatch(i32 %fd)
define void @iopoll_unwatch(i32 %fd) #0 {
entry:
  %bad_fd = icmp slt i32 %fd, 0
  br i1 %bad_fd, label %done, label %lock

lock:
  call void @sched_spin_lock(ptr @g_iopoll_lock)
  %kq = load i32, ptr @g_iopoll_kq, align 4
  br label %loop

loop:
  %i = phi i64 [ 0, %lock ], [ %i_next, %next ]
  %w = getelementptr inbounds [256 x %struct.IoWatch], ptr @g_iopoll_watches, i64 0, i64 %i
  %w_fd_p = getelementptr inbounds %struct.IoWatch, ptr %w, i64 0, i32 0
  %w_mode_p = getelementptr inbounds %struct.IoWatch, ptr %w, i64 0, i32 1
  %w_mode = load i32, ptr %w_mode_p, align 4
  %is_act = icmp ne i32 %w_mode, 0
  br i1 %is_act, label %chk_fd, label %next

chk_fd:
  %w_fd = load i32, ptr %w_fd_p, align 4
  %match = icmp eq i32 %w_fd, %fd
  br i1 %match, label %clear_slot, label %next

clear_slot:
  store i32 0, ptr %w_mode_p, align 4
  %w_pid_p = getelementptr inbounds %struct.IoWatch, ptr %w, i64 0, i32 2
  store i64 0, ptr %w_pid_p, align 8
  br label %next

next:
  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, 256
  br i1 %more, label %loop, label %unwatch_kq

unwatch_kq:
  %kq_ok = icmp sge i32 %kq, 0
  br i1 %kq_ok, label %do_kq_del, label %unlock

do_kq_del:
  %ign = call i32 @hal_kq_unwatch(i32 %kq, i32 %fd)
  br label %unlock

unlock:
  call void @sched_spin_unlock(ptr @g_iopoll_lock)
  br label %done

done:
  ret void
}

define internal void @iopoll_thread_entry(ptr %arg) #0 {
entry:
  %out_fds   = alloca [32 x i32], align 4
  %out_udata = alloca [32 x i64], align 8
  %rx_buf    = alloca [8192 x i8], align 8
  %bin_buf   = alloca [1028 x i64], align 8
  %tup_buf   = alloca [4 x i64], align 8
  %kq = load i32, ptr @g_iopoll_kq, align 4
  %kq_bad = icmp slt i32 %kq, 0
  br i1 %kq_bad, label %exit_thr, label %poll_loop

poll_loop:
  %shut = load atomic i64, ptr @g_shutdown acquire, align 8
  %is_shut = icmp ne i64 %shut, 0
  br i1 %is_shut, label %exit_thr, label %do_poll

do_poll:
  %nev = call i64 @hal_kq_poll(i32 %kq, ptr %out_fds, ptr %out_udata, i64 32, i32 20)
  %has_ev = icmp sgt i64 %nev, 0
  br i1 %has_ev, label %ev_loop, label %poll_loop

ev_loop:
  %ei = phi i64 [ 0, %do_poll ], [ %ei_next, %ev_next ]
  %ud_p = getelementptr inbounds [32 x i64], ptr %out_udata, i64 0, i64 %ei
  %slot = load i64, ptr %ud_p, align 8
  %slot_ok = icmp ult i64 %slot, 256
  br i1 %slot_ok, label %fetch_watch, label %ev_next

fetch_watch:
  call void @sched_spin_lock(ptr @g_iopoll_lock)
  %w = getelementptr inbounds [256 x %struct.IoWatch], ptr @g_iopoll_watches, i64 0, i64 %slot
  %wf0 = getelementptr inbounds %struct.IoWatch, ptr %w, i64 0, i32 0
  %wf1 = getelementptr inbounds %struct.IoWatch, ptr %w, i64 0, i32 1
  %wf2 = getelementptr inbounds %struct.IoWatch, ptr %w, i64 0, i32 2
  %w_fd = load i32, ptr %wf0, align 4
  %w_mode = load i32, ptr %wf1, align 4
  %w_pid = load i64, ptr %wf2, align 8
  %is_once = icmp eq i32 %w_mode, 1
  br i1 %is_once, label %clear_once, label %unlock_watch

clear_once:
  store i32 0, ptr %wf1, align 4
  br label %unlock_watch

unlock_watch:
  call void @sched_spin_unlock(ptr @g_iopoll_lock)
  %w_active = icmp ne i32 %w_mode, 0
  %pid_ok = icmp ne i64 %w_pid, 0
  %process_ev = and i1 %w_active, %pid_ok
  br i1 %process_ev, label %do_recv, label %ev_next

do_recv:
  %n = call i64 @hal_tcp_recv(i32 %w_fd, ptr %rx_buf, i64 8192)
  %fd64 = sext i32 %w_fd to i64
  %fd_sh = shl i64 %fd64, 4
  %sock_term = or i64 %fd_sh, 15
  %got_data = icmp sgt i64 %n, 0
  br i1 %got_data, label %deliver_data, label %deliver_closed

deliver_data:
  ; Build TAG_HEADER_HEAP_BITS (0x20 = 32) binary in %bin_buf
  %np7 = add i64 %n, 7
  %dwords = lshr i64 %np7, 3
  %arity = add i64 %dwords, 1
  %a_sh = shl i64 %arity, 6
  %bhdr = or i64 %a_sh, 32
  %bits = shl i64 %n, 3
  store i64 %bhdr, ptr %bin_buf, align 8
  %bb1 = getelementptr inbounds [1028 x i64], ptr %bin_buf, i64 0, i64 1
  store i64 %bits, ptr %bb1, align 8
  %bb_data = getelementptr inbounds [1028 x i64], ptr %bin_buf, i64 0, i64 2
  call void @rt_memcpy(ptr %bb_data, ptr %rx_buf, i64 %n)
  %bb_int = ptrtoint ptr %bin_buf to i64
  %bin_term = or i64 %bb_int, 2

  ; Build 3-tuple {tcp, Sock, Bin} in %tup_buf
  %a_tcp = call i64 @iopoll_get_atom_tcp()
  store i64 192, ptr %tup_buf, align 8
  %t1 = getelementptr inbounds [4 x i64], ptr %tup_buf, i64 0, i64 1
  store i64 %a_tcp, ptr %t1, align 8
  %t2 = getelementptr inbounds [4 x i64], ptr %tup_buf, i64 0, i64 2
  store i64 %sock_term, ptr %t2, align 8
  %t3 = getelementptr inbounds [4 x i64], ptr %tup_buf, i64 0, i64 3
  store i64 %bin_term, ptr %t3, align 8
  %tb_int = ptrtoint ptr %tup_buf to i64
  %tup_term = or i64 %tb_int, 2
  %s1 = call i64 @proc_send(i64 %w_pid, i64 %tup_term)

  ; If mode == 2 (active true), re-arm EV_ONESHOT watch if still active
  %is_true = icmp eq i32 %w_mode, 2
  br i1 %is_true, label %rearm_true, label %ev_next

rearm_true:
  call void @sched_spin_lock(ptr @g_iopoll_lock)
  %cur_m = load i32, ptr %wf1, align 4
  %still_true = icmp eq i32 %cur_m, 2
  br i1 %still_true, label %do_rearm, label %rearm_unlock

do_rearm:
  %rrc = call i32 @hal_kq_watch_read(i32 %kq, i32 %w_fd, i64 %slot)
  br label %rearm_unlock

rearm_unlock:
  call void @sched_spin_unlock(ptr @g_iopoll_lock)
  br label %ev_next

deliver_closed:
  ; Clear watch slot on EOF/error and send {tcp_closed, Sock}
  call void @sched_spin_lock(ptr @g_iopoll_lock)
  store i32 0, ptr %wf1, align 4
  call void @sched_spin_unlock(ptr @g_iopoll_lock)

  %a_cls = call i64 @iopoll_get_atom_tcp_closed()
  store i64 128, ptr %tup_buf, align 8
  %c1 = getelementptr inbounds [4 x i64], ptr %tup_buf, i64 0, i64 1
  store i64 %a_cls, ptr %c1, align 8
  %c2 = getelementptr inbounds [4 x i64], ptr %tup_buf, i64 0, i64 2
  store i64 %sock_term, ptr %c2, align 8
  %cb_int = ptrtoint ptr %tup_buf to i64
  %cls_term = or i64 %cb_int, 2
  %s2 = call i64 @proc_send(i64 %w_pid, i64 %cls_term)
  br label %ev_next

ev_next:
  %ei_next = add nuw i64 %ei, 1
  %emore = icmp slt i64 %ei_next, %nev
  br i1 %emore, label %ev_loop, label %poll_loop

exit_thr:
  store atomic i64 1, ptr @g_iopoll_done release, align 8
  ret void
}

; =============================================================================
; Helper: Read Little-Endian u32 from Unaligned Byte Pointer
; =============================================================================

define internal i64 @read_le_u32(ptr %p) #0 {
entry:
  %p0 = getelementptr inbounds i8, ptr %p, i64 0
  %p1 = getelementptr inbounds i8, ptr %p, i64 1
  %p2 = getelementptr inbounds i8, ptr %p, i64 2
  %p3 = getelementptr inbounds i8, ptr %p, i64 3
  %b0 = load i8, ptr %p0, align 1
  %b1 = load i8, ptr %p1, align 1
  %b2 = load i8, ptr %p2, align 1
  %b3 = load i8, ptr %p3, align 1
  %z0 = zext i8 %b0 to i64
  %z1 = zext i8 %b1 to i64
  %z2 = zext i8 %b2 to i64
  %z3 = zext i8 %b3 to i64
  %s1 = shl i64 %z1, 8
  %s2 = shl i64 %z2, 16
  %s3 = shl i64 %z3, 24
  %o1 = or i64 %z0, %s1
  %o2 = or i64 %o1, %s2
  %o3 = or i64 %o2, %s3
  ret i64 %o3
}

; =============================================================================
; Top-Level VM Entry Point (ABI: @xbeam_boot)
; =============================================================================

define i64 @xbeam_boot(ptr %beam_data, i64 %beam_len, i64 %entry_mod, i64 %entry_fun, i64 %entry_arity) #0 {
entry:
  ; Reset runtime lifecycle flags
  store atomic i64 0, ptr @g_shutdown release, align 8
  store atomic i64 0, ptr @g_root_done release, align 8
  store i64 0, ptr @g_root_pid, align 8
  store i64 0, ptr @g_root_result, align 8
  store atomic i64 0, ptr @g_timer_count release, align 8
  call void @rt_memzero(ptr @g_timer_procs, i64 8192)
  store atomic i64 0, ptr @g_send_timer_count release, align 8
  call void @rt_memzero(ptr @g_send_timers, i64 20480)
  store atomic i64 0, ptr @g_iopoll_lock release, align 8
  store i32 -1, ptr @g_iopoll_kq, align 4
  store atomic i64 0, ptr @g_iopoll_started release, align 8
  store atomic i64 1, ptr @g_iopoll_done release, align 8
  store atomic i64 0, ptr @g_atom_tcp release, align 8
  store atomic i64 0, ptr @g_atom_tcp_closed release, align 8
  call void @rt_memzero(ptr @g_iopoll_watches, i64 4096)

  ; 1. Initialize core atom table, ETS, process table, NUMA topology, SMP schedulers, JIT
  call void @atom_init()
  call void @ets_init()
  call void @proc_init()
  %nnodes = call i64 @numa_init()
  %ncpus = call i64 @hal_cpu_count()
  %nscheds = call i64 @sched_init(i64 %ncpus)
  call void @jit_init()

  ; 2. Obtain BEAM data (from args or HAL bundle loader)
  %need_hal_load = icmp eq ptr %beam_data, null
  %zero_len = icmp sle i64 %beam_len, 0
  %do_hal = or i1 %need_hal_load, %zero_len
  br i1 %do_hal, label %load_from_hal, label %have_data

load_from_hal:
  %out_buf = alloca ptr, align 8
  %out_len = alloca i64, align 8
  store ptr null, ptr %out_buf, align 8
  store i64 0, ptr %out_len, align 8
  %hrc = call i64 @hal_load_beam_bundle(ptr %out_buf, ptr %out_len)
  %hfail = icmp ne i64 %hrc, 0
  br i1 %hfail, label %check_lazy_entry, label %loaded_hal

loaded_hal:
  %hbuf = load ptr, ptr %out_buf, align 8
  %hlen = load i64, ptr %out_len, align 8
  %hbad = icmp eq ptr %hbuf, null
  br i1 %hbad, label %check_lazy_entry, label %have_data

check_lazy_entry:
  ; Allow pure lazy -pa boot when entry_mod is already specified
  %has_lazy_mod = icmp ne i64 %entry_mod, 0
  br i1 %has_lazy_mod, label %resolve_fun, label %err_no_bundle

have_data:
  %data = phi ptr [ %beam_data, %entry ], [ %hbuf, %loaded_hal ]
  %len  = phi i64 [ %beam_len, %entry ], [ %hlen, %loaded_hal ]
  %jit_on = call i64 @jit_is_enabled()

  ; 3. Check for multi-module "XBMB" bundle (0x424D4258 LE) vs raw "FOR1" .beam
  %can_be_xbmb = icmp sge i64 %len, 8
  br i1 %can_be_xbmb, label %check_magic, label %load_single

check_magic:
  %magic = call i64 @read_le_u32(ptr %data)
  %is_xbmb = icmp eq i64 %magic, 1112359512
  br i1 %is_xbmb, label %load_xbmb, label %load_single

load_xbmb:
  %cnt_ptr = getelementptr inbounds i8, ptr %data, i64 4
  %mod_cnt = call i64 @read_le_u32(ptr %cnt_ptr)
  %no_mods = icmp eq i64 %mod_cnt, 0
  br i1 %no_mods, label %err_load, label %xbmb_loop

xbmb_loop:
  %mi = phi i64 [ 0, %load_xbmb ], [ %mi_next, %xbmb_next ]
  %off = phi i64 [ 8, %load_xbmb ], [ %off_next, %xbmb_next ]
  %first_mod_acc = phi ptr [ null, %load_xbmb ], [ %first_mod_upd, %xbmb_next ]

  %off_end_hdr = add i64 %off, 4
  %oob1 = icmp sgt i64 %off_end_hdr, %len
  br i1 %oob1, label %after_load, label %xbmb_read_mod

xbmb_read_mod:
  %mlen_ptr = getelementptr inbounds i8, ptr %data, i64 %off
  %mlen = call i64 @read_le_u32(ptr %mlen_ptr)
  %mdata = getelementptr inbounds i8, ptr %data, i64 %off_end_hdr
  %off_next = add i64 %off_end_hdr, %mlen
  %oob2 = icmp sgt i64 %off_next, %len
  br i1 %oob2, label %after_load, label %xbmb_load_one

xbmb_load_one:
  %mptr = call ptr @beam_load_module(ptr %mdata, i64 %mlen)
  %m_ok = icmp ne ptr %mptr, null
  %no_first = icmp eq ptr %first_mod_acc, null
  %take_first = and i1 %m_ok, %no_first
  %first_mod_upd = select i1 %take_first, ptr %mptr, ptr %first_mod_acc
  %jit_enabled_b = icmp ne i64 %jit_on, 0
  %check_jit1 = and i1 %m_ok, %jit_enabled_b
  br i1 %check_jit1, label %xbmb_check_jbuf, label %xbmb_next

xbmb_check_jbuf:
  %jb1_ptr = getelementptr inbounds %struct.Module, ptr %mptr, i64 0, i32 13
  %jb1 = load ptr, ptr %jb1_ptr, align 8
  %need_jit1 = icmp eq ptr %jb1, null
  br i1 %need_jit1, label %xbmb_jit, label %xbmb_next

xbmb_jit:
  %jrc1 = call i64 @jit_compile_module(ptr %mptr)
  br label %xbmb_next

xbmb_next:
  %mi_next = add nuw i64 %mi, 1
  %more_m = icmp ult i64 %mi_next, %mod_cnt
  br i1 %more_m, label %xbmb_loop, label %after_load

load_single:
  %smod = call ptr @beam_load_module(ptr %data, i64 %len)
  %smod_ok = icmp ne ptr %smod, null
  %jit_en2 = icmp ne i64 %jit_on, 0
  %check_jit2 = and i1 %smod_ok, %jit_en2
  br i1 %check_jit2, label %single_check_jbuf, label %after_load

single_check_jbuf:
  %jb2_ptr = getelementptr inbounds %struct.Module, ptr %smod, i64 0, i32 13
  %jb2 = load ptr, ptr %jb2_ptr, align 8
  %need_jit2 = icmp eq ptr %jb2, null
  br i1 %need_jit2, label %single_jit, label %after_load

single_jit:
  %jrc2 = call i64 @jit_compile_module(ptr %smod)
  br label %after_load

after_load:
  %first_mod = phi ptr [ %first_mod_acc, %xbmb_loop ], [ %first_mod_acc, %xbmb_read_mod ], [ %first_mod_upd, %xbmb_next ], [ %smod, %load_single ], [ %smod, %single_check_jbuf ], [ %smod, %single_jit ]

  ; 4. Resolve entry MFA (with smart fallback to first_mod:main/0 or start/0)
  %has_emod = icmp ne i64 %entry_mod, 0
  br i1 %has_emod, label %resolve_fun, label %fallback_mod

fallback_mod:
  %no_fmod = icmp eq ptr %first_mod, null
  br i1 %no_fmod, label %err_load, label %get_fmod_name

get_fmod_name:
  %fm_name_ptr = getelementptr inbounds %struct.Module, ptr %first_mod, i64 0, i32 0
  %fm_name = load i64, ptr %fm_name_ptr, align 8
  br label %resolve_fun

resolve_fun:
  %emod = phi i64 [ %entry_mod, %after_load ], [ %fm_name, %get_fmod_name ], [ %entry_mod, %check_lazy_entry ]
  %has_efun = icmp ne i64 %entry_fun, 0
  br i1 %has_efun, label %spawn_root, label %fallback_fun

fallback_fun:
  %main_atom = call i64 @atom_intern(ptr @.str_main, i64 4)
  %exp_main = call ptr @beam_find_export(i64 %emod, i64 %main_atom, i64 0)
  %has_main = icmp ne ptr %exp_main, null
  br i1 %has_main, label %spawn_root, label %try_start

try_start:
  %start_atom = call i64 @atom_intern(ptr @.str_start, i64 5)
  br label %spawn_root

spawn_root:
  %efun = phi i64 [ %entry_fun, %resolve_fun ], [ %main_atom, %fallback_fun ], [ %start_atom, %try_start ]
  %earity = phi i64 [ %entry_arity, %resolve_fun ], [ 0, %fallback_fun ], [ 0, %try_start ]

  ; 5. Spawn root process and run all SMP schedulers until completion
  %rpid = call i64 @proc_spawn(ptr null, i64 %emod, i64 %efun, i64 %earity, ptr null)
  %spawn_fail = icmp eq i64 %rpid, 0
  br i1 %spawn_fail, label %err_spawn, label %run_all

run_all:
  store i64 %rpid, ptr @g_root_pid, align 8
  call void @sched_start_all()
  call void @sched_print_stats()
  call void @numa_print_stats()
  call void @sched_print_jit_stats()
  ret i64 0

err_no_bundle:
  ret i64 1

err_load:
  ret i64 2

err_spawn:
  ret i64 3
}

; =============================================================================
; Diagnostics: Print Per-Scheduler SMP/NUMA Stats
; =============================================================================

define internal void @sched_print_u64(i64 %val) #0 {
entry:
  %buf = alloca [24 x i8], align 1
  %is_zero = icmp eq i64 %val, 0
  br i1 %is_zero, label %print_zero, label %loop

print_zero:
  store i8 48, ptr %buf, align 1
  %w0 = call i64 @hal_write(ptr %buf, i64 1)
  ret void

loop:
  %cur = phi i64 [ %val, %entry ], [ %q, %loop ]
  %pos = phi i64 [ 24, %entry ], [ %pos_dec, %loop ]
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

define void @sched_print_stats() #0 {
entry:
  %ns = load i64, ptr @g_num_scheds, align 8
  %w0 = call i64 @hal_write(ptr @.str_sched_hdr, i64 25)
  br label %loop

loop:
  %i = phi i64 [ 0, %entry ], [ %i_next, %loop ]
  %s = getelementptr inbounds [64 x %struct.Scheduler], ptr @g_schedulers, i64 0, i64 %i
  %nid_p  = getelementptr inbounds %struct.Scheduler, ptr %s, i64 0, i32 2
  %reds_p = getelementptr inbounds %struct.Scheduler, ptr %s, i64 0, i32 9
  %sloc_p = getelementptr inbounds %struct.Scheduler, ptr %s, i64 0, i32 10
  %srem_p = getelementptr inbounds %struct.Scheduler, ptr %s, i64 0, i32 11

  %nid  = load i64, ptr %nid_p, align 8
  %reds = load i64, ptr %reds_p, align 8
  %sloc = load i64, ptr %sloc_p, align 8
  %srem = load i64, ptr %srem_p, align 8

  %w1 = call i64 @hal_write(ptr @.str_sched_id, i64 8)
  call void @sched_print_u64(i64 %i)
  %w2 = call i64 @hal_write(ptr @.str_sched_numa, i64 6)
  call void @sched_print_u64(i64 %nid)
  %w3 = call i64 @hal_write(ptr @.str_sched_reds, i64 6)
  call void @sched_print_u64(i64 %reds)
  %w4 = call i64 @hal_write(ptr @.str_sched_sloc, i64 13)
  call void @sched_print_u64(i64 %sloc)
  %w5 = call i64 @hal_write(ptr @.str_sched_srem, i64 14)
  call void @sched_print_u64(i64 %srem)
  %w6 = call i64 @hal_write(ptr @.str_nl, i64 1)

  %i_next = add nuw i64 %i, 1
  %more = icmp ult i64 %i_next, %ns
  br i1 %more, label %loop, label %done

done:
  ret void
}

define void @sched_print_jit_stats() #0 {
entry:
  %mods_p = alloca i64, align 8
  %funcs_p = alloca i64, align 8
  %entries_p = alloca i64, align 8
  store i64 0, ptr %mods_p, align 8
  store i64 0, ptr %funcs_p, align 8
  store i64 0, ptr %entries_p, align 8

  %en = call i64 @jit_is_enabled()
  %arch = call i64 @jit_detect_arch()
  call void @jit_get_stats(ptr %mods_p, ptr %funcs_p, ptr %entries_p)

  %mods = load i64, ptr %mods_p, align 8
  %funcs = load i64, ptr %funcs_p, align 8
  %entries = load i64, ptr %entries_p, align 8

  %w0 = call i64 @hal_write(ptr @.str_jit_hdr, i64 27)
  call void @sched_print_u64(i64 %en)
  %w1 = call i64 @hal_write(ptr @.str_jit_arch, i64 6)

  %is_arm64 = icmp eq i64 %arch, 1
  br i1 %is_arm64, label %p_arm64, label %chk_x86

p_arm64:
  %wa = call i64 @hal_write(ptr @.str_arch_arm64, i64 5)
  br label %p_counts

chk_x86:
  %is_x86 = icmp eq i64 %arch, 2
  br i1 %is_x86, label %p_x86, label %p_unk

p_x86:
  %wx = call i64 @hal_write(ptr @.str_arch_x86, i64 6)
  br label %p_counts

p_unk:
  %wu = call i64 @hal_write(ptr @.str_arch_unk, i64 7)
  br label %p_counts

p_counts:
  %w2 = call i64 @hal_write(ptr @.str_jit_mods, i64 6)
  call void @sched_print_u64(i64 %mods)
  %w3 = call i64 @hal_write(ptr @.str_jit_funcs, i64 7)
  call void @sched_print_u64(i64 %funcs)
  %w4 = call i64 @hal_write(ptr @.str_jit_entries, i64 9)
  call void @sched_print_u64(i64 %entries)
  %w5 = call i64 @hal_write(ptr @.str_nl, i64 1)
  ret void
}

attributes #0 = { "no-builtins" }
