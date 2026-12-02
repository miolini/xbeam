; =============================================================================
; ir/core/ets.ll — Thread-Safe In-Memory ETS Tables & persistent_term
; Pure LLVM 23 IR (opaque pointers, target-independent)
; Adheres strictly to docs/ABI.md
; =============================================================================

%struct.Process = type {
  i64, i64, i64, i64,
  ptr, ptr, ptr, ptr, i64,
  ptr, ptr, ptr,
  ptr, ptr, ptr, i64,
  i64, i64, i64,
  ptr, ptr, ptr, i64, i64, i64,
  ptr, i64, ptr, ptr, ptr,
  [256 x i64],
  [16 x double]
}

; ETS Table descriptor (64 bytes)
%struct.EtsTable = type {
  i64,            ; 0: used (0=free, 1=active)
  i64,            ; 1: tid (1-based small int raw id)
  i64,            ; 2: name_atom (0 if unnamed)
  i64,            ; 3: keypos (1-based, default 1)
  i64,            ; 4: type (0=set, 1=ordered_set, 2=bag, 3=duplicate_bag)
  i64,            ; 5: lock (spinlock)
  i64,            ; 6: count
  ptr             ; 7: entries (i64* array of cloned tuple Eterms, cap 1024)
}

declare ptr  @hal_alloc_pages(i64, i64)
declare void @hal_free_pages(ptr, i64)
declare ptr  @atom_name(i64, ptr)
declare i64  @atom_intern(ptr, i64)
declare ptr  @heap_alloc(ptr, i64)
declare i64  @term_make_cons(ptr, i64, i64)
declare i64  @term_eq_exact(i64, i64)
declare i64  @term_compare(i64, i64)
declare void @xbeam_memcpy(ptr, ptr, i64)
declare i64  @xbeam_memcmp(ptr, ptr, i64)
declare i64  @beam_call_fun_sync(ptr, i64, i64, ptr)

@g_ets_lock    = internal global i64 0, align 8
@g_ets_tables  = internal global [64 x %struct.EtsTable] zeroinitializer, align 8
@g_ets_arena_cur = internal global ptr null, align 8
@g_ets_arena_end = internal global ptr null, align 8
@g_ets_arena_lk  = internal global i64 0, align 8

@g_pterm_lock  = internal global i64 0, align 8
@g_pterm_keys  = internal global [256 x i64] zeroinitializer, align 8
@g_pterm_vals  = internal global [256 x i64] zeroinitializer, align 8
@g_pterm_used  = internal global [256 x i64] zeroinitializer, align 8

@.e_new     = private unnamed_addr constant [3 x i8]  c"new"
@.e_insert  = private unnamed_addr constant [6 x i8]  c"insert"
@.e_insnew  = private unnamed_addr constant [10 x i8] c"insert_new"
@.e_lookup  = private unnamed_addr constant [6 x i8]  c"lookup"
@.e_lkelem  = private unnamed_addr constant [14 x i8] c"lookup_element"
@.e_delete  = private unnamed_addr constant [6 x i8]  c"delete"
@.e_delall  = private unnamed_addr constant [18 x i8] c"delete_all_objects"
@.e_member  = private unnamed_addr constant [6 x i8]  c"member"
@.e_t2l     = private unnamed_addr constant [8 x i8]  c"tab2list"
@.e_info    = private unnamed_addr constant [4 x i8]  c"info"
@.e_updcnt  = private unnamed_addr constant [14 x i8] c"update_counter"
@.e_first   = private unnamed_addr constant [5 x i8]  c"first"
@.e_next    = private unnamed_addr constant [4 x i8]  c"next"
@.e_named   = private unnamed_addr constant [11 x i8] c"named_table"
@.e_keypos  = private unnamed_addr constant [6 x i8]  c"keypos"
@.e_bag     = private unnamed_addr constant [3 x i8]  c"bag"
@.e_dupbag  = private unnamed_addr constant [13 x i8] c"duplicate_bag"
@.e_ordset  = private unnamed_addr constant [11 x i8] c"ordered_set"
@.e_size    = private unnamed_addr constant [4 x i8]  c"size"
@.e_name    = private unnamed_addr constant [4 x i8]  c"name"
@.e_eot     = private unnamed_addr constant [13 x i8] c"$end_of_table"
@.e_match   = private unnamed_addr constant [5 x i8]  c"match"
@.e_mobj    = private unnamed_addr constant [12 x i8] c"match_object"
@.e_select  = private unnamed_addr constant [6 x i8]  c"select"
@.e_foldl   = private unnamed_addr constant [5 x i8]  c"foldl"
@.e_op_gt   = private unnamed_addr constant [1 x i8]  c">"
@.e_op_lt   = private unnamed_addr constant [1 x i8]  c"<"
@.e_op_ge   = private unnamed_addr constant [2 x i8]  c">="
@.e_op_le   = private unnamed_addr constant [2 x i8]  c"=<"
@.e_op_eeq  = private unnamed_addr constant [3 x i8]  c"=:="
@.e_op_ene  = private unnamed_addr constant [3 x i8]  c"=/="
@.e_op_eq   = private unnamed_addr constant [2 x i8]  c"=="
@.e_op_ne   = private unnamed_addr constant [2 x i8]  c"/="
@.e_op_and  = private unnamed_addr constant [7 x i8]  c"andalso"
@.e_op_or   = private unnamed_addr constant [6 x i8]  c"orelse"
@.e_op_con  = private unnamed_addr constant [5 x i8]  c"const"

@.p_put     = private unnamed_addr constant [3 x i8]  c"put"
@.p_get     = private unnamed_addr constant [3 x i8]  c"get"
@.p_erase   = private unnamed_addr constant [5 x i8]  c"erase"
@.p_info    = private unnamed_addr constant [4 x i8]  c"info"
@.p_count   = private unnamed_addr constant [5 x i8]  c"count"
@.p_memory  = private unnamed_addr constant [6 x i8]  c"memory"

define internal i1 @ets_streq(ptr %p, i64 %len, ptr %cp, i64 %clen) {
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

define internal void @spin_lock(ptr %lk) {
entry:
  br label %spin
spin:
  %res = cmpxchg ptr %lk, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %res, 1
  br i1 %ok, label %done, label %spin
done:
  ret void
}

define internal void @spin_unlock(ptr %lk) {
entry:
  store atomic i64 0, ptr %lk release, align 8
  ret void
}

; Allocate permanent 8-byte aligned memory in ETS arena (safe across process GC/exit)
define internal ptr @ets_arena_alloc(i64 %bytes) {
entry:
  call void @spin_lock(ptr @g_ets_arena_lk)
  %al0 = add i64 %bytes, 7
  %al = and i64 %al0, -8
  %cur = load ptr, ptr @g_ets_arena_cur, align 8
  %end = load ptr, ptr @g_ets_arena_end, align 8
  %ci = ptrtoint ptr %cur to i64
  %ei = ptrtoint ptr %end to i64
  %ni = add i64 %ci, %al
  %has = icmp ne ptr %cur, null
  %fits = icmp ule i64 %ni, %ei
  %ok = and i1 %has, %fits
  br i1 %ok, label %fast, label %grow
fast:
  %np = inttoptr i64 %ni to ptr
  store ptr %np, ptr @g_ets_arena_cur, align 8
  call void @spin_unlock(ptr @g_ets_arena_lk)
  ret ptr %cur
grow:
  %pg0 = add i64 %al, 4095
  %pg1 = lshr i64 %pg0, 12
  %lt16 = icmp slt i64 %pg1, 16
  %pgs = select i1 %lt16, i64 16, i64 %pg1
  %blk = call ptr @hal_alloc_pages(i64 %pgs, i64 0)
  %bi = ptrtoint ptr %blk to i64
  %bsz = shl i64 %pgs, 12
  %bei = add i64 %bi, %bsz
  %bni = add i64 %bi, %al
  %bep = inttoptr i64 %bei to ptr
  %bnp = inttoptr i64 %bni to ptr
  store ptr %bnp, ptr @g_ets_arena_cur, align 8
  store ptr %bep, ptr @g_ets_arena_end, align 8
  call void @spin_unlock(ptr @g_ets_arena_lk)
  ret ptr %blk
}

; Deep-clone any Eterm into the permanent ETS arena
define internal i64 @ets_clone_term(i64 %term) {
entry:
  %pt = and i64 %term, 3
  %is_list = icmp eq i64 %pt, 1
  br i1 %is_list, label %cl_list, label %chk_box
chk_box:
  %is_box = icmp eq i64 %pt, 2
  br i1 %is_box, label %cl_box, label %ret_imm
ret_imm:
  ret i64 %term

cl_list:
  %la = and i64 %term, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %chd = call i64 @ets_clone_term(i64 %hd)
  %ctl = call i64 @ets_clone_term(i64 %tl)
  %dst = call ptr @ets_arena_alloc(i64 16)
  store i64 %chd, ptr %dst, align 8
  %dtlp = getelementptr i64, ptr %dst, i64 1
  store i64 %ctl, ptr %dtlp, align 8
  %di = ptrtoint ptr %dst to i64
  %dt = or i64 %di, 1
  ret i64 %dt

cl_box:
  %ba = and i64 %term, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %ar = lshr i64 %hdr, 6
  %words = add i64 %ar, 1
  %bytes = shl i64 %words, 3
  %bdst = call ptr @ets_arena_alloc(i64 %bytes)
  call void @xbeam_memcpy(ptr %bdst, ptr %bp, i64 %bytes)
  %st = and i64 %hdr, 63
  %is_tup = icmp eq i64 %st, 0
  br i1 %is_tup, label %cl_tup_elems, label %chk_map
cl_tup_elems:
  br label %ct_loop
ct_loop:
  %ti = phi i64 [ 1, %cl_tup_elems ], [ %ti1, %ct_body ]
  %tc = icmp sle i64 %ti, %ar
  br i1 %tc, label %ct_body, label %cl_box_done
ct_body:
  %ep = getelementptr i64, ptr %bdst, i64 %ti
  %ev = load i64, ptr %ep, align 8
  %cev = call i64 @ets_clone_term(i64 %ev)
  store i64 %cev, ptr %ep, align 8
  %ti1 = add i64 %ti, 1
  br label %ct_loop
chk_map:
  %is_map = icmp eq i64 %st, 44
  br i1 %is_map, label %cl_map_elems, label %cl_box_done
cl_map_elems:
  %mszp = getelementptr i64, ptr %bdst, i64 1
  %msz = load i64, ptr %mszp, align 8
  %mkv = shl i64 %msz, 1
  br label %cm_loop
cm_loop:
  %mi = phi i64 [ 0, %cl_map_elems ], [ %mi1, %cm_body ]
  %mc = icmp slt i64 %mi, %mkv
  br i1 %mc, label %cm_body, label %cl_box_done
cm_body:
  %moff = add i64 2, %mi
  %mep = getelementptr i64, ptr %bdst, i64 %moff
  %mev = load i64, ptr %mep, align 8
  %cmev = call i64 @ets_clone_term(i64 %mev)
  store i64 %cmev, ptr %mep, align 8
  %mi1 = add i64 %mi, 1
  br label %cm_loop
cl_box_done:
  %bi = ptrtoint ptr %bdst to i64
  %bt = or i64 %bi, 2
  ret i64 %bt
}

; Find ETS table by tid (small int) or name (atom)
define internal ptr @ets_find_table(i64 %tab_ref) {
entry:
  %im1 = and i64 %tab_ref, 15
  %is_sm = icmp eq i64 %im1, 15
  br i1 %is_sm, label %by_tid, label %by_name
by_tid:
  %tid = ashr i64 %tab_ref, 4
  %idx = sub i64 %tid, 1
  %ok1 = icmp sge i64 %idx, 0
  %ok2 = icmp slt i64 %idx, 64
  %ok = and i1 %ok1, %ok2
  br i1 %ok, label %chk_used, label %not_found
chk_used:
  %tp = getelementptr [64 x %struct.EtsTable], ptr @g_ets_tables, i64 0, i64 %idx
  %used = load i64, ptr %tp, align 8
  %act = icmp ne i64 %used, 0
  br i1 %act, label %ret_tp, label %not_found
ret_tp:
  ret ptr %tp
by_name:
  br label %nloop
nloop:
  %i = phi i64 [ 0, %by_name ], [ %i1, %ncont ]
  %cmp = icmp slt i64 %i, 64
  br i1 %cmp, label %nbody, label %not_found
nbody:
  %ntp = getelementptr [64 x %struct.EtsTable], ptr @g_ets_tables, i64 0, i64 %i
  %nu = load i64, ptr %ntp, align 8
  %nact = icmp ne i64 %nu, 0
  br i1 %nact, label %nchk, label %ncont
nchk:
  %nnp = getelementptr %struct.EtsTable, ptr %ntp, i32 0, i32 2
  %nn = load i64, ptr %nnp, align 8
  %neq = icmp eq i64 %nn, %tab_ref
  br i1 %neq, label %nfound, label %ncont
nfound:
  ret ptr %ntp
ncont:
  %i1 = add i64 %i, 1
  br label %nloop
not_found:
  ret ptr null
}

; Extract key at 1-based keypos from a tuple term
define internal i64 @ets_tuple_key(i64 %tup, i64 %keypos) {
entry:
  %a = and i64 %tup, -4
  %p = inttoptr i64 %a to ptr
  %kp = getelementptr i64, ptr %p, i64 %keypos
  %k = load i64, ptr %kp, align 8
  ret i64 %k
}

; Binary search in sorted ordered_set entries [0..cnt) by @term_compare.
; Sets *out_found = 1 if exact key match (returns match index), else 0 (returns insertion index).
define internal i64 @ets_bsearch(ptr %ents, i64 %cnt, i64 %kpos, i64 %key, ptr %out_found) {
entry:
  store i64 0, ptr %out_found, align 8
  br label %loop
loop:
  %lo = phi i64 [ 0, %entry ], [ %lo_n, %go_right ], [ %lo, %go_left ]
  %hi = phi i64 [ %cnt, %entry ], [ %hi, %go_right ], [ %mid, %go_left ]
  %c = icmp slt i64 %lo, %hi
  br i1 %c, label %body, label %not_found
body:
  %sum = add i64 %lo, %hi
  %mid = lshr i64 %sum, 1
  %ep = getelementptr i64, ptr %ents, i64 %mid
  %ev = load i64, ptr %ep, align 8
  %ek = call i64 @ets_tuple_key(i64 %ev, i64 %kpos)
  %cmp = call i64 @term_compare(i64 %ek, i64 %key)
  %is_eq = icmp eq i64 %cmp, 0
  br i1 %is_eq, label %found, label %chk_lt
chk_lt:
  %is_lt = icmp slt i64 %cmp, 0
  br i1 %is_lt, label %go_right, label %go_left
go_right:
  %lo_n = add i64 %mid, 1
  br label %loop
go_left:
  br label %loop
found:
  store i64 1, ptr %out_found, align 8
  ret i64 %mid
not_found:
  ret i64 %lo
}

; Insert a single tuple into table (caller holds table lock)
define internal i64 @ets_insert_one(ptr %tab, i64 %tup, i64 %only_new) {
entry:
  %kpos_p = getelementptr %struct.EtsTable, ptr %tab, i32 0, i32 3
  %type_p = getelementptr %struct.EtsTable, ptr %tab, i32 0, i32 4
  %cnt_p  = getelementptr %struct.EtsTable, ptr %tab, i32 0, i32 6
  %ent_p  = getelementptr %struct.EtsTable, ptr %tab, i32 0, i32 7
  %kpos = load i64, ptr %kpos_p, align 8
  %type = load i64, ptr %type_p, align 8
  %cnt  = load i64, ptr %cnt_p, align 8
  %ents = load ptr, ptr %ent_p, align 8
  %key  = call i64 @ets_tuple_key(i64 %tup, i64 %kpos)
  %is_oset = icmp eq i64 %type, 1
  br i1 %is_oset, label %oset_ins, label %chk_set

oset_ins:
  %os_fnd = alloca i64, align 8
  %os_pos = call i64 @ets_bsearch(ptr %ents, i64 %cnt, i64 %kpos, i64 %key, ptr %os_fnd)
  %os_fv = load i64, ptr %os_fnd, align 8
  %os_hit = icmp ne i64 %os_fv, 0
  br i1 %os_hit, label %oset_ov_chk, label %oset_new
oset_ov_chk:
  %os_no_ov = icmp ne i64 %only_new, 0
  br i1 %os_no_ov, label %ret_false, label %oset_ov
oset_ov:
  %os_cl = call i64 @ets_clone_term(i64 %tup)
  %os_ep = getelementptr i64, ptr %ents, i64 %os_pos
  store i64 %os_cl, ptr %os_ep, align 8
  ret i64 75
oset_new:
  %os_full = icmp sge i64 %cnt, 1024
  br i1 %os_full, label %ret_false, label %oset_shift_init
oset_shift_init:
  br label %oset_shift
oset_shift:
  %osi = phi i64 [ %cnt, %oset_shift_init ], [ %osi_m1, %oset_shift_body ]
  %os_more = icmp sgt i64 %osi, %os_pos
  br i1 %os_more, label %oset_shift_body, label %oset_store
oset_shift_body:
  %osi_m1 = sub i64 %osi, 1
  %os_sp = getelementptr i64, ptr %ents, i64 %osi_m1
  %os_dp = getelementptr i64, ptr %ents, i64 %osi
  %os_sv = load i64, ptr %os_sp, align 8
  store i64 %os_sv, ptr %os_dp, align 8
  br label %oset_shift
oset_store:
  %os_cl2 = call i64 @ets_clone_term(i64 %tup)
  %os_dst = getelementptr i64, ptr %ents, i64 %os_pos
  store i64 %os_cl2, ptr %os_dst, align 8
  %os_cnt1 = add i64 %cnt, 1
  store i64 %os_cnt1, ptr %cnt_p, align 8
  ret i64 75

chk_set:
  %is_set = icmp eq i64 %type, 0
  br i1 %is_set, label %search_set, label %append_new

search_set:
  br label %sloop
sloop:
  %i = phi i64 [ 0, %search_set ], [ %i1, %scont ]
  %cmp = icmp slt i64 %i, %cnt
  br i1 %cmp, label %sbody, label %append_new
sbody:
  %ep = getelementptr i64, ptr %ents, i64 %i
  %ev = load i64, ptr %ep, align 8
  %ek = call i64 @ets_tuple_key(i64 %ev, i64 %kpos)
  %eq = call i64 @term_eq_exact(i64 %ek, i64 %key)
  %hit = icmp ne i64 %eq, 0
  br i1 %hit, label %found_set, label %scont
found_set:
  %no_ov = icmp ne i64 %only_new, 0
  br i1 %no_ov, label %ret_false, label %overwrite
overwrite:
  %cloned = call i64 @ets_clone_term(i64 %tup)
  store i64 %cloned, ptr %ep, align 8
  ret i64 75 ; true
scont:
  %i1 = add i64 %i, 1
  br label %sloop

append_new:
  %full = icmp sge i64 %cnt, 1024
  br i1 %full, label %ret_false, label %do_append
do_append:
  %cloned2 = call i64 @ets_clone_term(i64 %tup)
  %dst = getelementptr i64, ptr %ents, i64 %cnt
  store i64 %cloned2, ptr %dst, align 8
  %cnt1 = add i64 %cnt, 1
  store i64 %cnt1, ptr %cnt_p, align 8
  ret i64 75 ; true

ret_false:
  ret i64 11 ; false
}

define void @ets_init() {
entry:
  ret void
}

; =============================================================================
; ETS BIF Dispatcher: @ets_dispatch(proc, fun_atom, arity)
; =============================================================================

define i64 @ets_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %x3p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 3
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %a2 = load i64, ptr %x2p, align 8
  %a3 = load i64, ptr %x3p, align 8

  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8

  %is_new = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_new, i64 3)
  br i1 %is_new, label %b_new, label %c_ins

; --- ets:new(Name, Options) ---
b_new:
  %opt_named  = alloca i64, align 8
  %opt_keypos = alloca i64, align 8
  %opt_type   = alloca i64, align 8
  %olen_s     = alloca i64, align 8
  store i64 0, ptr %opt_named, align 8
  store i64 1, ptr %opt_keypos, align 8
  store i64 0, ptr %opt_type, align 8
  br label %opt_loop
opt_loop:
  %oc = phi i64 [ %a1, %b_new ], [ %otl, %opt_next ]
  %opt = and i64 %oc, 3
  %oisl = icmp eq i64 %opt, 1
  br i1 %oisl, label %opt_body, label %opt_done
opt_body:
  %oa = and i64 %oc, -4
  %op = inttoptr i64 %oa to ptr
  %ohd = load i64, ptr %op, align 8
  %otlp = getelementptr i64, ptr %op, i64 1
  %otl = load i64, ptr %otlp, align 8
  %ohm = and i64 %ohd, 63
  %ois_a = icmp eq i64 %ohm, 11
  br i1 %ois_a, label %opt_atom, label %opt_chk_tup
opt_atom:
  %oname = call ptr @atom_name(i64 %ohd, ptr %olen_s)
  %olen = load i64, ptr %olen_s, align 8
  %is_nm = call i1 @ets_streq(ptr %oname, i64 %olen, ptr @.e_named, i64 11)
  br i1 %is_nm, label %set_named, label %chk_bag
set_named:
  store i64 1, ptr %opt_named, align 8
  br label %opt_next
chk_bag:
  %is_bg = call i1 @ets_streq(ptr %oname, i64 %olen, ptr @.e_bag, i64 3)
  br i1 %is_bg, label %set_bag, label %chk_dbag
set_bag:
  store i64 2, ptr %opt_type, align 8
  br label %opt_next
chk_dbag:
  %is_db = call i1 @ets_streq(ptr %oname, i64 %olen, ptr @.e_dupbag, i64 13)
  br i1 %is_db, label %set_dbag, label %chk_oset
set_dbag:
  store i64 3, ptr %opt_type, align 8
  br label %opt_next
chk_oset:
  %is_os = call i1 @ets_streq(ptr %oname, i64 %olen, ptr @.e_ordset, i64 11)
  br i1 %is_os, label %set_oset, label %opt_next
set_oset:
  store i64 1, ptr %opt_type, align 8
  br label %opt_next
opt_chk_tup:
  %ohpt = and i64 %ohd, 3
  %ois_b = icmp eq i64 %ohpt, 2
  br i1 %ois_b, label %opt_tup, label %opt_next
opt_tup:
  %ota = and i64 %ohd, -4
  %otp = inttoptr i64 %ota to ptr
  %ot1p = getelementptr i64, ptr %otp, i64 1
  %ot1 = load i64, ptr %ot1p, align 8
  %ot1m = and i64 %ot1, 63
  %ot1a = icmp eq i64 %ot1m, 11
  br i1 %ot1a, label %opt_tup_k, label %opt_next
opt_tup_k:
  %okn = call ptr @atom_name(i64 %ot1, ptr %olen_s)
  %okl = load i64, ptr %olen_s, align 8
  %is_kp = call i1 @ets_streq(ptr %okn, i64 %okl, ptr @.e_keypos, i64 6)
  br i1 %is_kp, label %set_kp, label %opt_next
set_kp:
  %ot2p = getelementptr i64, ptr %otp, i64 2
  %ot2 = load i64, ptr %ot2p, align 8
  %kpv = ashr i64 %ot2, 4
  store i64 %kpv, ptr %opt_keypos, align 8
  br label %opt_next
opt_next:
  br label %opt_loop

opt_done:
  call void @spin_lock(ptr @g_ets_lock)
  br label %find_slot
find_slot:
  %si = phi i64 [ 0, %opt_done ], [ %si1, %find_slot_n ]
  %sc = icmp slt i64 %si, 64
  br i1 %sc, label %chk_slot, label %new_fail
chk_slot:
  %stp = getelementptr [64 x %struct.EtsTable], ptr @g_ets_tables, i64 0, i64 %si
  %su = load i64, ptr %stp, align 8
  %sfree = icmp eq i64 %su, 0
  br i1 %sfree, label %alloc_slot, label %find_slot_n
find_slot_n:
  %si1 = add i64 %si, 1
  br label %find_slot
alloc_slot:
  %tid_v = add i64 %si, 1
  %ents_mem = call ptr @hal_alloc_pages(i64 2, i64 0)
  %is_nm_v = load i64, ptr %opt_named, align 8
  %is_nm_nz = icmp ne i64 %is_nm_v, 0
  %nm_store = select i1 %is_nm_nz, i64 %a0, i64 0
  %kp_v = load i64, ptr %opt_keypos, align 8
  %ty_v = load i64, ptr %opt_type, align 8
  store i64 1, ptr %stp, align 8
  %f1 = getelementptr %struct.EtsTable, ptr %stp, i32 0, i32 1
  %f2 = getelementptr %struct.EtsTable, ptr %stp, i32 0, i32 2
  %f3 = getelementptr %struct.EtsTable, ptr %stp, i32 0, i32 3
  %f4 = getelementptr %struct.EtsTable, ptr %stp, i32 0, i32 4
  %f5 = getelementptr %struct.EtsTable, ptr %stp, i32 0, i32 5
  %f6 = getelementptr %struct.EtsTable, ptr %stp, i32 0, i32 6
  %f7 = getelementptr %struct.EtsTable, ptr %stp, i32 0, i32 7
  store i64 %tid_v, ptr %f1, align 8
  store i64 %nm_store, ptr %f2, align 8
  store i64 %kp_v, ptr %f3, align 8
  store i64 %ty_v, ptr %f4, align 8
  store i64 0, ptr %f5, align 8
  store i64 0, ptr %f6, align 8
  store ptr %ents_mem, ptr %f7, align 8
  call void @spin_unlock(ptr @g_ets_lock)
  %tid_sh = shl i64 %tid_v, 4
  %tid_t = or i64 %tid_sh, 15
  %ret_named = icmp ne i64 %is_nm_v, 0
  %new_ret = select i1 %ret_named, i64 %a0, i64 %tid_t
  ret i64 %new_ret
new_fail:
  call void @spin_unlock(ptr @g_ets_lock)
  br label %badarg

; --- ets:insert / ets:insert_new ---
c_ins:
  %is_ins = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_insert, i64 6)
  %is_insn = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_insnew, i64 10)
  %do_ins = or i1 %is_ins, %is_insn
  br i1 %do_ins, label %b_ins, label %c_lkp
b_ins:
  %ins_tab = call ptr @ets_find_table(i64 %a0)
  %ins_nn = icmp ne ptr %ins_tab, null
  br i1 %ins_nn, label %b_ins_go, label %badarg
b_ins_go:
  %only_new = zext i1 %is_insn to i64
  %ins_lk = getelementptr %struct.EtsTable, ptr %ins_tab, i32 0, i32 5
  call void @spin_lock(ptr %ins_lk)
  %a1_pt = and i64 %a1, 3
  %a1_is_list = icmp eq i64 %a1_pt, 1
  br i1 %a1_is_list, label %ins_list, label %ins_single
ins_single:
  %a1_nil = icmp eq i64 %a1, 59
  br i1 %a1_nil, label %ins_done_true, label %ins_one
ins_one:
  %ir1 = call i64 @ets_insert_one(ptr %ins_tab, i64 %a1, i64 %only_new)
  call void @spin_unlock(ptr %ins_lk)
  ret i64 %ir1
ins_list:
  br label %ins_lloop
ins_lloop:
  %ilc = phi i64 [ %a1, %ins_list ], [ %iltl, %ins_lbody ]
  %ilpt = and i64 %ilc, 3
  %ilisl = icmp eq i64 %ilpt, 1
  br i1 %ilisl, label %ins_lbody, label %ins_done_true
ins_lbody:
  %ila = and i64 %ilc, -4
  %ilp = inttoptr i64 %ila to ptr
  %ilhd = load i64, ptr %ilp, align 8
  %iltlp = getelementptr i64, ptr %ilp, i64 1
  %iltl = load i64, ptr %iltlp, align 8
  %ir_l = call i64 @ets_insert_one(ptr %ins_tab, i64 %ilhd, i64 %only_new)
  br label %ins_lloop
ins_done_true:
  call void @spin_unlock(ptr %ins_lk)
  ret i64 75 ; true

; --- ets:lookup(Tab, Key) ---
c_lkp:
  %is_lkp = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_lookup, i64 6)
  br i1 %is_lkp, label %b_lkp, label %c_lkelem
b_lkp:
  %lk_tab = call ptr @ets_find_table(i64 %a0)
  %lk_nn = icmp ne ptr %lk_tab, null
  br i1 %lk_nn, label %b_lkp_go, label %badarg
b_lkp_go:
  %lk_lk = getelementptr %struct.EtsTable, ptr %lk_tab, i32 0, i32 5
  call void @spin_lock(ptr %lk_lk)
  %lk_kpp = getelementptr %struct.EtsTable, ptr %lk_tab, i32 0, i32 3
  %lk_typ = getelementptr %struct.EtsTable, ptr %lk_tab, i32 0, i32 4
  %lk_cnp = getelementptr %struct.EtsTable, ptr %lk_tab, i32 0, i32 6
  %lk_enp = getelementptr %struct.EtsTable, ptr %lk_tab, i32 0, i32 7
  %lk_kp = load i64, ptr %lk_kpp, align 8
  %lk_ty = load i64, ptr %lk_typ, align 8
  %lk_cnt = load i64, ptr %lk_cnp, align 8
  %lk_ents = load ptr, ptr %lk_enp, align 8
  %lk_is_os = icmp eq i64 %lk_ty, 1
  br i1 %lk_is_os, label %lk_bsearch, label %lk_loop
lk_bsearch:
  %lk_fnd = alloca i64, align 8
  %lk_pos = call i64 @ets_bsearch(ptr %lk_ents, i64 %lk_cnt, i64 %lk_kp, i64 %a1, ptr %lk_fnd)
  %lk_fv = load i64, ptr %lk_fnd, align 8
  %lk_fhit = icmp ne i64 %lk_fv, 0
  br i1 %lk_fhit, label %lk_bs_hit, label %lk_bs_miss
lk_bs_hit:
  %lk_bep = getelementptr i64, ptr %lk_ents, i64 %lk_pos
  %lk_bev = load i64, ptr %lk_bep, align 8
  %lk_bres = call i64 @term_make_cons(ptr %proc, i64 %lk_bev, i64 59)
  call void @spin_unlock(ptr %lk_lk)
  ret i64 %lk_bres
lk_bs_miss:
  call void @spin_unlock(ptr %lk_lk)
  ret i64 59
lk_loop:
  %lki = phi i64 [ %lk_cnt, %b_lkp_go ], [ %lki1, %lk_cont ]
  %lk_acc = phi i64 [ 59, %b_lkp_go ], [ %lk_acc_n, %lk_cont ]
  %lkc = icmp sgt i64 %lki, 0
  br i1 %lkc, label %lk_body, label %lk_done
lk_body:
  %lki1 = sub i64 %lki, 1
  %lk_ep = getelementptr i64, ptr %lk_ents, i64 %lki1
  %lk_ev = load i64, ptr %lk_ep, align 8
  %lk_ek = call i64 @ets_tuple_key(i64 %lk_ev, i64 %lk_kp)
  %lk_eq = call i64 @term_eq_exact(i64 %lk_ek, i64 %a1)
  %lk_hit = icmp ne i64 %lk_eq, 0
  br i1 %lk_hit, label %lk_add, label %lk_cont
lk_add:
  %lk_acc_a = call i64 @term_make_cons(ptr %proc, i64 %lk_ev, i64 %lk_acc)
  br label %lk_cont
lk_cont:
  %lk_acc_n = phi i64 [ %lk_acc_a, %lk_add ], [ %lk_acc, %lk_body ]
  br label %lk_loop
lk_done:
  call void @spin_unlock(ptr %lk_lk)
  ret i64 %lk_acc

; --- ets:lookup_element(Tab, Key, Pos) ---
c_lkelem:
  %is_lke = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_lkelem, i64 14)
  br i1 %is_lke, label %b_lke, label %c_del
b_lke:
  %lke_tab = call ptr @ets_find_table(i64 %a0)
  %lke_nn = icmp ne ptr %lke_tab, null
  br i1 %lke_nn, label %b_lke_go, label %badarg
b_lke_go:
  %lke_lk = getelementptr %struct.EtsTable, ptr %lke_tab, i32 0, i32 5
  call void @spin_lock(ptr %lke_lk)
  %lke_kp_p = getelementptr %struct.EtsTable, ptr %lke_tab, i32 0, i32 3
  %lke_cn_p = getelementptr %struct.EtsTable, ptr %lke_tab, i32 0, i32 6
  %lke_en_p = getelementptr %struct.EtsTable, ptr %lke_tab, i32 0, i32 7
  %lke_kp = load i64, ptr %lke_kp_p, align 8
  %lke_cnt = load i64, ptr %lke_cn_p, align 8
  %lke_ents = load ptr, ptr %lke_en_p, align 8
  %lke_pos = ashr i64 %a2, 4
  br label %lke_loop
lke_loop:
  %lkei = phi i64 [ 0, %b_lke_go ], [ %lkei1, %lke_cont ]
  %lkec = icmp slt i64 %lkei, %lke_cnt
  br i1 %lkec, label %lke_body, label %lke_miss
lke_body:
  %lke_ep = getelementptr i64, ptr %lke_ents, i64 %lkei
  %lke_ev = load i64, ptr %lke_ep, align 8
  %lke_ek = call i64 @ets_tuple_key(i64 %lke_ev, i64 %lke_kp)
  %lke_eq = call i64 @term_eq_exact(i64 %lke_ek, i64 %a1)
  %lke_hit = icmp ne i64 %lke_eq, 0
  br i1 %lke_hit, label %lke_found, label %lke_cont
lke_found:
  %lke_res = call i64 @ets_tuple_key(i64 %lke_ev, i64 %lke_pos)
  call void @spin_unlock(ptr %lke_lk)
  ret i64 %lke_res
lke_cont:
  %lkei1 = add i64 %lkei, 1
  br label %lke_loop
lke_miss:
  call void @spin_unlock(ptr %lke_lk)
  br label %badarg

; --- ets:delete/1,2 ---
c_del:
  %is_del = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_delete, i64 6)
  br i1 %is_del, label %b_del, label %c_delall
b_del:
  %dl_tab = call ptr @ets_find_table(i64 %a0)
  %dl_nn = icmp ne ptr %dl_tab, null
  br i1 %dl_nn, label %b_del_go, label %badarg
b_del_go:
  %dl_is1 = icmp eq i64 %arity, 1
  br i1 %dl_is1, label %b_del_tab, label %b_del_key
b_del_tab:
  call void @spin_lock(ptr @g_ets_lock)
  %dt_lk = getelementptr %struct.EtsTable, ptr %dl_tab, i32 0, i32 5
  call void @spin_lock(ptr %dt_lk)
  %dt_cnp = getelementptr %struct.EtsTable, ptr %dl_tab, i32 0, i32 6
  %dt_enp = getelementptr %struct.EtsTable, ptr %dl_tab, i32 0, i32 7
  %dt_ents = load ptr, ptr %dt_enp, align 8
  store ptr null, ptr %dt_enp, align 8
  store i64 0, ptr %dt_cnp, align 8
  store i64 0, ptr %dl_tab, align 8
  call void @spin_unlock(ptr %dt_lk)
  call void @spin_unlock(ptr @g_ets_lock)
  %dt_has_ents = icmp ne ptr %dt_ents, null
  br i1 %dt_has_ents, label %b_del_free, label %b_del_ret
b_del_free:
  call void @hal_free_pages(ptr %dt_ents, i64 2)
  br label %b_del_ret
b_del_ret:
  ret i64 75
b_del_key:
  %dl_lk = getelementptr %struct.EtsTable, ptr %dl_tab, i32 0, i32 5
  call void @spin_lock(ptr %dl_lk)
  %dl_kp_p = getelementptr %struct.EtsTable, ptr %dl_tab, i32 0, i32 3
  %dl_ty_p = getelementptr %struct.EtsTable, ptr %dl_tab, i32 0, i32 4
  %dl_cn_p = getelementptr %struct.EtsTable, ptr %dl_tab, i32 0, i32 6
  %dl_en_p = getelementptr %struct.EtsTable, ptr %dl_tab, i32 0, i32 7
  %dl_kp = load i64, ptr %dl_kp_p, align 8
  %dl_ty = load i64, ptr %dl_ty_p, align 8
  %dl_cnt = load i64, ptr %dl_cn_p, align 8
  %dl_ents = load ptr, ptr %dl_en_p, align 8
  %dl_is_os = icmp eq i64 %dl_ty, 1
  br i1 %dl_is_os, label %dl_bsearch, label %dl_loop
dl_bsearch:
  %dl_fnd = alloca i64, align 8
  %dl_pos = call i64 @ets_bsearch(ptr %dl_ents, i64 %dl_cnt, i64 %dl_kp, i64 %a1, ptr %dl_fnd)
  %dl_fv = load i64, ptr %dl_fnd, align 8
  %dl_fhit = icmp ne i64 %dl_fv, 0
  br i1 %dl_fhit, label %dl_bs_shift_init, label %dl_bs_done
dl_bs_shift_init:
  %dl_cnt_m1 = sub i64 %dl_cnt, 1
  br label %dl_bs_shift
dl_bs_shift:
  %dlsi = phi i64 [ %dl_pos, %dl_bs_shift_init ], [ %dlsi1, %dl_bs_body ]
  %dlsc = icmp slt i64 %dlsi, %dl_cnt_m1
  br i1 %dlsc, label %dl_bs_body, label %dl_bs_store
dl_bs_body:
  %dlsi1 = add i64 %dlsi, 1
  %dlsp = getelementptr i64, ptr %dl_ents, i64 %dlsi1
  %dldp = getelementptr i64, ptr %dl_ents, i64 %dlsi
  %dlsv = load i64, ptr %dlsp, align 8
  store i64 %dlsv, ptr %dldp, align 8
  br label %dl_bs_shift
dl_bs_store:
  store i64 %dl_cnt_m1, ptr %dl_cn_p, align 8
  br label %dl_bs_done
dl_bs_done:
  call void @spin_unlock(ptr %dl_lk)
  ret i64 75
dl_loop:
  %dli = phi i64 [ 0, %b_del_key ], [ %dli1, %dl_next ]
  %dlw = phi i64 [ 0, %b_del_key ], [ %dlw1, %dl_next ]
  %dlc = icmp slt i64 %dli, %dl_cnt
  br i1 %dlc, label %dl_body, label %dl_done
dl_body:
  %dl_ep = getelementptr i64, ptr %dl_ents, i64 %dli
  %dl_ev = load i64, ptr %dl_ep, align 8
  %dl_ek = call i64 @ets_tuple_key(i64 %dl_ev, i64 %dl_kp)
  %dl_eq = call i64 @term_eq_exact(i64 %dl_ek, i64 %a1)
  %dl_hit = icmp ne i64 %dl_eq, 0
  br i1 %dl_hit, label %dl_next, label %dl_keep
dl_keep:
  %dl_wp = getelementptr i64, ptr %dl_ents, i64 %dlw
  store i64 %dl_ev, ptr %dl_wp, align 8
  %dlw_k = add i64 %dlw, 1
  br label %dl_next
dl_next:
  %dlw1 = phi i64 [ %dlw, %dl_body ], [ %dlw_k, %dl_keep ]
  %dli1 = add i64 %dli, 1
  br label %dl_loop
dl_done:
  store i64 %dlw, ptr %dl_cn_p, align 8
  call void @spin_unlock(ptr %dl_lk)
  ret i64 75

; --- ets:delete_all_objects/1 ---
c_delall:
  %is_da = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_delall, i64 18)
  br i1 %is_da, label %b_delall, label %c_mem
b_delall:
  %da_tab = call ptr @ets_find_table(i64 %a0)
  %da_nn = icmp ne ptr %da_tab, null
  br i1 %da_nn, label %b_da_go, label %badarg
b_da_go:
  %da_lk = getelementptr %struct.EtsTable, ptr %da_tab, i32 0, i32 5
  call void @spin_lock(ptr %da_lk)
  %da_cn_p = getelementptr %struct.EtsTable, ptr %da_tab, i32 0, i32 6
  store i64 0, ptr %da_cn_p, align 8
  call void @spin_unlock(ptr %da_lk)
  ret i64 75

; --- ets:member(Tab, Key) ---
c_mem:
  %is_mem = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_member, i64 6)
  br i1 %is_mem, label %b_mem, label %c_t2l
b_mem:
  %mb_tab = call ptr @ets_find_table(i64 %a0)
  %mb_nn = icmp ne ptr %mb_tab, null
  br i1 %mb_nn, label %b_mem_go, label %badarg
b_mem_go:
  %mb_lk = getelementptr %struct.EtsTable, ptr %mb_tab, i32 0, i32 5
  call void @spin_lock(ptr %mb_lk)
  %mb_kp_p = getelementptr %struct.EtsTable, ptr %mb_tab, i32 0, i32 3
  %mb_ty_p = getelementptr %struct.EtsTable, ptr %mb_tab, i32 0, i32 4
  %mb_cn_p = getelementptr %struct.EtsTable, ptr %mb_tab, i32 0, i32 6
  %mb_en_p = getelementptr %struct.EtsTable, ptr %mb_tab, i32 0, i32 7
  %mb_kp = load i64, ptr %mb_kp_p, align 8
  %mb_ty = load i64, ptr %mb_ty_p, align 8
  %mb_cnt = load i64, ptr %mb_cn_p, align 8
  %mb_ents = load ptr, ptr %mb_en_p, align 8
  %mb_is_os = icmp eq i64 %mb_ty, 1
  br i1 %mb_is_os, label %mb_bsearch, label %mb_loop
mb_bsearch:
  %mb_fnd = alloca i64, align 8
  %mb_pos = call i64 @ets_bsearch(ptr %mb_ents, i64 %mb_cnt, i64 %mb_kp, i64 %a1, ptr %mb_fnd)
  %mb_fv = load i64, ptr %mb_fnd, align 8
  %mb_fhit = icmp ne i64 %mb_fv, 0
  call void @spin_unlock(ptr %mb_lk)
  %mb_br = select i1 %mb_fhit, i64 75, i64 11
  ret i64 %mb_br
mb_loop:
  %mbi = phi i64 [ 0, %b_mem_go ], [ %mbi1, %mb_cont ]
  %mbc = icmp slt i64 %mbi, %mb_cnt
  br i1 %mbc, label %mb_body, label %mb_no
mb_body:
  %mb_ep = getelementptr i64, ptr %mb_ents, i64 %mbi
  %mb_ev = load i64, ptr %mb_ep, align 8
  %mb_ek = call i64 @ets_tuple_key(i64 %mb_ev, i64 %mb_kp)
  %mb_eq = call i64 @term_eq_exact(i64 %mb_ek, i64 %a1)
  %mb_hit = icmp ne i64 %mb_eq, 0
  br i1 %mb_hit, label %mb_yes, label %mb_cont
mb_yes:
  call void @spin_unlock(ptr %mb_lk)
  ret i64 75
mb_cont:
  %mbi1 = add i64 %mbi, 1
  br label %mb_loop
mb_no:
  call void @spin_unlock(ptr %mb_lk)
  ret i64 11

; --- ets:tab2list(Tab) ---
c_t2l:
  %is_t2l = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_t2l, i64 8)
  br i1 %is_t2l, label %b_t2l, label %c_updcnt
b_t2l:
  %t2_tab = call ptr @ets_find_table(i64 %a0)
  %t2_nn = icmp ne ptr %t2_tab, null
  br i1 %t2_nn, label %b_t2l_go, label %badarg
b_t2l_go:
  %t2_lk = getelementptr %struct.EtsTable, ptr %t2_tab, i32 0, i32 5
  call void @spin_lock(ptr %t2_lk)
  %t2_cn_p = getelementptr %struct.EtsTable, ptr %t2_tab, i32 0, i32 6
  %t2_en_p = getelementptr %struct.EtsTable, ptr %t2_tab, i32 0, i32 7
  %t2_cnt = load i64, ptr %t2_cn_p, align 8
  %t2_ents = load ptr, ptr %t2_en_p, align 8
  br label %t2_loop
t2_loop:
  %t2i = phi i64 [ %t2_cnt, %b_t2l_go ], [ %t2i1, %t2_body ]
  %t2_acc = phi i64 [ 59, %b_t2l_go ], [ %t2_acc1, %t2_body ]
  %t2c = icmp sgt i64 %t2i, 0
  br i1 %t2c, label %t2_body, label %t2_done
t2_body:
  %t2i1 = sub i64 %t2i, 1
  %t2_ep = getelementptr i64, ptr %t2_ents, i64 %t2i1
  %t2_ev = load i64, ptr %t2_ep, align 8
  %t2_acc1 = call i64 @term_make_cons(ptr %proc, i64 %t2_ev, i64 %t2_acc)
  br label %t2_loop
t2_done:
  call void @spin_unlock(ptr %t2_lk)
  ret i64 %t2_acc

; --- ets:update_counter(Tab, Key, UpdateOp [, Default]) ---
c_updcnt:
  %is_uc = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_updcnt, i64 14)
  br i1 %is_uc, label %b_uc, label %c_info
b_uc:
  %uc_tab = call ptr @ets_find_table(i64 %a0)
  %uc_nn = icmp ne ptr %uc_tab, null
  br i1 %uc_nn, label %b_uc_go, label %badarg
b_uc_go:
  ; Decode UpdateOp: small int Incr (pos = keypos + 1) OR {Pos, Incr} tuple
  %uc_kp_p = getelementptr %struct.EtsTable, ptr %uc_tab, i32 0, i32 3
  %uc_kp = load i64, ptr %uc_kp_p, align 8
  %uc_m = and i64 %a2, 15
  %uc_is_sm = icmp eq i64 %uc_m, 15
  br i1 %uc_is_sm, label %uc_op_int, label %uc_op_tup
uc_op_int:
  %uc_pos_i = add i64 %uc_kp, 1
  %uc_inc_i = ashr i64 %a2, 4
  br label %uc_lock
uc_op_tup:
  %uc_tpt = and i64 %a2, 3
  %uc_tisb = icmp eq i64 %uc_tpt, 2
  br i1 %uc_tisb, label %uc_op_tup2, label %badarg
uc_op_tup2:
  %uc_ta = and i64 %a2, -4
  %uc_tp = inttoptr i64 %uc_ta to ptr
  %uc_th = load i64, ptr %uc_tp, align 8
  %uc_tsub = and i64 %uc_th, 63
  %uc_tar  = lshr i64 %uc_th, 6
  %uc_tist = icmp eq i64 %uc_tsub, 0
  %uc_tge2 = icmp sge i64 %uc_tar, 2
  %uc_tok  = and i1 %uc_tist, %uc_tge2
  br i1 %uc_tok, label %uc_op_tup3, label %badarg
uc_op_tup3:
  %uc_p1p = getelementptr i64, ptr %uc_tp, i64 1
  %uc_p2p = getelementptr i64, ptr %uc_tp, i64 2
  %uc_p1 = load i64, ptr %uc_p1p, align 8
  %uc_p2 = load i64, ptr %uc_p2p, align 8
  %uc_p1m = and i64 %uc_p1, 15
  %uc_p2m = and i64 %uc_p2, 15
  %uc_p1s = icmp eq i64 %uc_p1m, 15
  %uc_p2s = icmp eq i64 %uc_p2m, 15
  %uc_pok = and i1 %uc_p1s, %uc_p2s
  br i1 %uc_pok, label %uc_op_tup4, label %badarg
uc_op_tup4:
  %uc_pos_t = ashr i64 %uc_p1, 4
  %uc_inc_t = ashr i64 %uc_p2, 4
  br label %uc_lock
uc_lock:
  %uc_pos = phi i64 [ %uc_pos_i, %uc_op_int ], [ %uc_pos_t, %uc_op_tup4 ]
  %uc_inc = phi i64 [ %uc_inc_i, %uc_op_int ], [ %uc_inc_t, %uc_op_tup4 ]
  %uc_lk = getelementptr %struct.EtsTable, ptr %uc_tab, i32 0, i32 5
  call void @spin_lock(ptr %uc_lk)
  %uc_cn_p = getelementptr %struct.EtsTable, ptr %uc_tab, i32 0, i32 6
  %uc_en_p = getelementptr %struct.EtsTable, ptr %uc_tab, i32 0, i32 7
  %uc_cnt = load i64, ptr %uc_cn_p, align 8
  %uc_ents = load ptr, ptr %uc_en_p, align 8
  br label %uc_loop
uc_loop:
  %uci = phi i64 [ 0, %uc_lock ], [ %uci1, %uc_cont ]
  %ucc = icmp slt i64 %uci, %uc_cnt
  br i1 %ucc, label %uc_body, label %uc_miss
uc_body:
  %uc_ep = getelementptr i64, ptr %uc_ents, i64 %uci
  %uc_ev = load i64, ptr %uc_ep, align 8
  %uc_ek = call i64 @ets_tuple_key(i64 %uc_ev, i64 %uc_kp)
  %uc_eq = call i64 @term_eq_exact(i64 %uc_ek, i64 %a1)
  %uc_hit = icmp ne i64 %uc_eq, 0
  br i1 %uc_hit, label %uc_update, label %uc_cont
uc_cont:
  %uci1 = add i64 %uci, 1
  br label %uc_loop
uc_miss:
  %uc_has_def = icmp eq i64 %arity, 4
  br i1 %uc_has_def, label %uc_ins_def, label %uc_fail
uc_ins_def:
  %uc_ins_r = call i64 @ets_insert_one(ptr %uc_tab, i64 %a3, i64 0)
  %uc_new_cnt = load i64, ptr %uc_cn_p, align 8
  %uc_last = sub i64 %uc_new_cnt, 1
  %uc_dep = getelementptr i64, ptr %uc_ents, i64 %uc_last
  %uc_dev = load i64, ptr %uc_dep, align 8
  br label %uc_update
uc_update:
  %uc_obj = phi i64 [ %uc_ev, %uc_body ], [ %uc_dev, %uc_ins_def ]
  %uc_slot = phi ptr [ %uc_ep, %uc_body ], [ %uc_dep, %uc_ins_def ]
  %uc_oa = and i64 %uc_obj, -4
  %uc_op = inttoptr i64 %uc_oa to ptr
  %uc_oh = load i64, ptr %uc_op, align 8
  %uc_oar = lshr i64 %uc_oh, 6
  %uc_pg1 = icmp sge i64 %uc_pos, 1
  %uc_ple = icmp sle i64 %uc_pos, %uc_oar
  %uc_prng = and i1 %uc_pg1, %uc_ple
  br i1 %uc_prng, label %uc_chk_old, label %uc_fail
uc_chk_old:
  %uc_vp = getelementptr i64, ptr %uc_op, i64 %uc_pos
  %uc_old_t = load i64, ptr %uc_vp, align 8
  %uc_om = and i64 %uc_old_t, 15
  %uc_os = icmp eq i64 %uc_om, 15
  br i1 %uc_os, label %uc_cow, label %uc_fail
uc_cow:
  ; Copy-on-write clone in ETS arena so concurrent ets:lookup readers never see mutated tuples
  %uc_w = add i64 %uc_oar, 1
  %uc_b = shl i64 %uc_w, 3
  %uc_np = call ptr @ets_arena_alloc(i64 %uc_b)
  call void @xbeam_memcpy(ptr %uc_np, ptr %uc_op, i64 %uc_b)
  %uc_old = ashr i64 %uc_old_t, 4
  %uc_new = add i64 %uc_old, %uc_inc
  %uc_sh = shl i64 %uc_new, 4
  %uc_new_t = or i64 %uc_sh, 15
  %uc_nvp = getelementptr i64, ptr %uc_np, i64 %uc_pos
  store i64 %uc_new_t, ptr %uc_nvp, align 8
  %uc_ni = ptrtoint ptr %uc_np to i64
  %uc_nt = or i64 %uc_ni, 2
  store i64 %uc_nt, ptr %uc_slot, align 8
  call void @spin_unlock(ptr %uc_lk)
  ret i64 %uc_new_t
uc_fail:
  call void @spin_unlock(ptr %uc_lk)
  br label %badarg

; --- ets:info/1,2 ---
c_info:
  %is_inf = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_info, i64 4)
  br i1 %is_inf, label %b_info, label %c_first
b_info:
  %in_tab = call ptr @ets_find_table(i64 %a0)
  %in_nn = icmp ne ptr %in_tab, null
  br i1 %in_nn, label %b_info_go, label %ret_undef
b_info_go:
  %in_is1 = icmp eq i64 %arity, 1
  br i1 %in_is1, label %ret_nil, label %b_info2
b_info2:
  %in_kl = alloca i64, align 8
  %in_kn = call ptr @atom_name(i64 %a1, ptr %in_kl)
  %in_klen = load i64, ptr %in_kl, align 8
  %in_isz = call i1 @ets_streq(ptr %in_kn, i64 %in_klen, ptr @.e_size, i64 4)
  br i1 %in_isz, label %b_info_sz, label %ret_undef
b_info_sz:
  %in_lk = getelementptr %struct.EtsTable, ptr %in_tab, i32 0, i32 5
  call void @spin_lock(ptr %in_lk)
  %in_cnp = getelementptr %struct.EtsTable, ptr %in_tab, i32 0, i32 6
  %in_sz = load i64, ptr %in_cnp, align 8
  call void @spin_unlock(ptr %in_lk)
  %in_sh = shl i64 %in_sz, 4
  %in_t = or i64 %in_sh, 15
  ret i64 %in_t

; --- ets:first/1, ets:next/2 ---
c_first:
  %is_fst = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_first, i64 5)
  br i1 %is_fst, label %b_first, label %c_next
b_first:
  %fs_tab = call ptr @ets_find_table(i64 %a0)
  %fs_nn = icmp ne ptr %fs_tab, null
  br i1 %fs_nn, label %b_fst_go, label %badarg
b_fst_go:
  %fs_lk = getelementptr %struct.EtsTable, ptr %fs_tab, i32 0, i32 5
  call void @spin_lock(ptr %fs_lk)
  %fs_cnp = getelementptr %struct.EtsTable, ptr %fs_tab, i32 0, i32 6
  %fs_cnt = load i64, ptr %fs_cnp, align 8
  %fs_empty = icmp sle i64 %fs_cnt, 0
  br i1 %fs_empty, label %b_fst_eot, label %b_fst_val
b_fst_eot:
  call void @spin_unlock(ptr %fs_lk)
  br label %ret_eot
b_fst_val:
  %fs_kpp = getelementptr %struct.EtsTable, ptr %fs_tab, i32 0, i32 3
  %fs_enp = getelementptr %struct.EtsTable, ptr %fs_tab, i32 0, i32 7
  %fs_kp = load i64, ptr %fs_kpp, align 8
  %fs_ents = load ptr, ptr %fs_enp, align 8
  %fs_e0 = load i64, ptr %fs_ents, align 8
  %fs_k0 = call i64 @ets_tuple_key(i64 %fs_e0, i64 %fs_kp)
  call void @spin_unlock(ptr %fs_lk)
  ret i64 %fs_k0

c_next:
  %is_nxt = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_next, i64 4)
  br i1 %is_nxt, label %b_next, label %c_match
b_next:
  %nx_tab = call ptr @ets_find_table(i64 %a0)
  %nx_nn = icmp ne ptr %nx_tab, null
  br i1 %nx_nn, label %b_nxt_go, label %badarg
b_nxt_go:
  %nx_lk = getelementptr %struct.EtsTable, ptr %nx_tab, i32 0, i32 5
  call void @spin_lock(ptr %nx_lk)
  %nx_kpp = getelementptr %struct.EtsTable, ptr %nx_tab, i32 0, i32 3
  %nx_typ = getelementptr %struct.EtsTable, ptr %nx_tab, i32 0, i32 4
  %nx_cnp = getelementptr %struct.EtsTable, ptr %nx_tab, i32 0, i32 6
  %nx_enp = getelementptr %struct.EtsTable, ptr %nx_tab, i32 0, i32 7
  %nx_kp = load i64, ptr %nx_kpp, align 8
  %nx_ty = load i64, ptr %nx_typ, align 8
  %nx_cnt = load i64, ptr %nx_cnp, align 8
  %nx_ents = load ptr, ptr %nx_enp, align 8
  %nx_is_os = icmp eq i64 %nx_ty, 1
  br i1 %nx_is_os, label %nx_bsearch, label %nx_loop
nx_bsearch:
  %nx_fnd = alloca i64, align 8
  %nx_pos = call i64 @ets_bsearch(ptr %nx_ents, i64 %nx_cnt, i64 %nx_kp, i64 %a1, ptr %nx_fnd)
  %nx_fv = load i64, ptr %nx_fnd, align 8
  %nx_fhit = icmp ne i64 %nx_fv, 0
  %nx_pos1 = add i64 %nx_pos, 1
  %nx_idx = select i1 %nx_fhit, i64 %nx_pos1, i64 %nx_pos
  %nx_bok = icmp slt i64 %nx_idx, %nx_cnt
  br i1 %nx_bok, label %nx_bs_ret, label %nx_eot
nx_bs_ret:
  %nx_bnp = getelementptr i64, ptr %nx_ents, i64 %nx_idx
  %nx_bnv = load i64, ptr %nx_bnp, align 8
  %nx_bnk = call i64 @ets_tuple_key(i64 %nx_bnv, i64 %nx_kp)
  call void @spin_unlock(ptr %nx_lk)
  ret i64 %nx_bnk
nx_loop:
  %nxi = phi i64 [ 0, %b_nxt_go ], [ %nxi1, %nx_cont ]
  %nxc = icmp slt i64 %nxi, %nx_cnt
  br i1 %nxc, label %nx_body, label %nx_eot
nx_body:
  %nx_ep = getelementptr i64, ptr %nx_ents, i64 %nxi
  %nx_ev = load i64, ptr %nx_ep, align 8
  %nx_ek = call i64 @ets_tuple_key(i64 %nx_ev, i64 %nx_kp)
  %nx_eq = call i64 @term_eq_exact(i64 %nx_ek, i64 %a1)
  %nx_hit = icmp ne i64 %nx_eq, 0
  %nxi1 = add i64 %nxi, 1
  br i1 %nx_hit, label %nx_found, label %nx_cont
nx_found:
  %nx_has = icmp slt i64 %nxi1, %nx_cnt
  br i1 %nx_has, label %nx_ret, label %nx_eot
nx_eot:
  call void @spin_unlock(ptr %nx_lk)
  br label %ret_eot
nx_ret:
  %nx_np = getelementptr i64, ptr %nx_ents, i64 %nxi1
  %nx_nv = load i64, ptr %nx_np, align 8
  %nx_nk = call i64 @ets_tuple_key(i64 %nx_nv, i64 %nx_kp)
  call void @spin_unlock(ptr %nx_lk)
  ret i64 %nx_nk
nx_cont:
  br label %nx_loop

; --- ets:match(Tab, Pat) / ets:match_object(Tab, Pat) ---
c_match:
  %is_mch = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_match, i64 5)
  %is_mobj = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_mobj, i64 12)
  %is_any_m = or i1 %is_mch, %is_mobj
  br i1 %is_any_m, label %b_match, label %c_select
b_match:
  %mt_tab = call ptr @ets_find_table(i64 %a0)
  %mt_nn = icmp ne ptr %mt_tab, null
  br i1 %mt_nn, label %b_match_go, label %badarg
b_match_go:
  %mt_lk = getelementptr %struct.EtsTable, ptr %mt_tab, i32 0, i32 5
  call void @spin_lock(ptr %mt_lk)
  %mt_cnp = getelementptr %struct.EtsTable, ptr %mt_tab, i32 0, i32 6
  %mt_enp = getelementptr %struct.EtsTable, ptr %mt_tab, i32 0, i32 7
  %mt_cnt = load i64, ptr %mt_cnp, align 8
  %mt_ents = load ptr, ptr %mt_enp, align 8
  %mt_binds = alloca [10 x i64], align 8
  %mt_bound = alloca [10 x i8], align 1
  br label %mt_loop
mt_loop:
  %mti = phi i64 [ %mt_cnt, %b_match_go ], [ %mti1, %mt_cont ]
  %mt_acc = phi i64 [ 59, %b_match_go ], [ %mt_acc_n, %mt_cont ]
  %mtc = icmp sgt i64 %mti, 0
  br i1 %mtc, label %mt_step, label %mt_done
mt_step:
  %mti1 = sub i64 %mti, 1
  %mt_ep = getelementptr i64, ptr %mt_ents, i64 %mti1
  %mt_ev = load i64, ptr %mt_ep, align 8
  ; Clear bound flags
  br label %mt_clr
mt_clr:
  %mci = phi i64 [ 0, %mt_step ], [ %mci1, %mt_clr_b ]
  %mcc = icmp slt i64 %mci, 10
  br i1 %mcc, label %mt_clr_b, label %mt_try
mt_clr_b:
  %mcp = getelementptr [10 x i8], ptr %mt_bound, i64 0, i64 %mci
  store i8 0, ptr %mcp, align 1
  %mci1 = add i64 %mci, 1
  br label %mt_clr
mt_try:
  %mt_ok = call i1 @ets_match_pat(i64 %a1, i64 %mt_ev, ptr %mt_binds, ptr %mt_bound)
  br i1 %mt_ok, label %mt_hit, label %mt_cont
mt_hit:
  br i1 %is_mobj, label %mt_hit_obj, label %mt_hit_binds
mt_hit_obj:
  %mt_a1 = call i64 @term_make_cons(ptr %proc, i64 %mt_ev, i64 %mt_acc)
  br label %mt_cont
mt_hit_binds:
  %mt_bl = call i64 @ets_collect_binds(ptr %proc, ptr %mt_binds, ptr %mt_bound)
  %mt_a2 = call i64 @term_make_cons(ptr %proc, i64 %mt_bl, i64 %mt_acc)
  br label %mt_cont
mt_cont:
  %mt_acc_n = phi i64 [ %mt_acc, %mt_try ], [ %mt_a1, %mt_hit_obj ], [ %mt_a2, %mt_hit_binds ]
  br label %mt_loop
mt_done:
  call void @spin_unlock(ptr %mt_lk)
  ret i64 %mt_acc

; --- ets:select(Tab, MatchSpec) ---
c_select:
  %is_sel = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_select, i64 6)
  br i1 %is_sel, label %b_select, label %c_foldl
b_select:
  %sl_tab = call ptr @ets_find_table(i64 %a0)
  %sl_nn = icmp ne ptr %sl_tab, null
  br i1 %sl_nn, label %b_sel_go, label %badarg
b_sel_go:
  %sl_lk = getelementptr %struct.EtsTable, ptr %sl_tab, i32 0, i32 5
  call void @spin_lock(ptr %sl_lk)
  %sl_cnp = getelementptr %struct.EtsTable, ptr %sl_tab, i32 0, i32 6
  %sl_enp = getelementptr %struct.EtsTable, ptr %sl_tab, i32 0, i32 7
  %sl_cnt = load i64, ptr %sl_cnp, align 8
  %sl_ents = load ptr, ptr %sl_enp, align 8
  %sl_binds = alloca [10 x i64], align 8
  %sl_bound = alloca [10 x i8], align 1
  br label %sl_loop
sl_loop:
  %sli = phi i64 [ %sl_cnt, %b_sel_go ], [ %sli1, %sl_next ]
  %sl_acc = phi i64 [ 59, %b_sel_go ], [ %sl_acc_n, %sl_next ]
  %slc = icmp sgt i64 %sli, 0
  br i1 %slc, label %sl_entry, label %sl_done
sl_entry:
  %sli1 = sub i64 %sli, 1
  %sl_ep = getelementptr i64, ptr %sl_ents, i64 %sli1
  %sl_ev = load i64, ptr %sl_ep, align 8
  br label %sl_cl_loop
sl_cl_loop:
  %sl_cl = phi i64 [ %a1, %sl_entry ], [ %sl_cl_tl, %sl_cl_miss ]
  %sl_clpt = and i64 %sl_cl, 3
  %sl_cl_ok = icmp eq i64 %sl_clpt, 1
  br i1 %sl_cl_ok, label %sl_cl_step, label %sl_next
sl_cl_step:
  %sl_cla = and i64 %sl_cl, -4
  %sl_clp = inttoptr i64 %sl_cla to ptr
  %sl_clause = load i64, ptr %sl_clp, align 8
  %sl_cltlp = getelementptr i64, ptr %sl_clp, i64 1
  %sl_cl_tl = load i64, ptr %sl_cltlp, align 8
  ; Clause is {HeadPat, Guards, [BodyExpr]}
  %sl_ca = and i64 %sl_clause, -4
  %sl_cp = inttoptr i64 %sl_ca to ptr
  %sl_hpat_p = getelementptr i64, ptr %sl_cp, i64 1
  %sl_grds_p = getelementptr i64, ptr %sl_cp, i64 2
  %sl_body_p = getelementptr i64, ptr %sl_cp, i64 3
  %sl_hpat = load i64, ptr %sl_hpat_p, align 8
  %sl_grds = load i64, ptr %sl_grds_p, align 8
  %sl_body = load i64, ptr %sl_body_p, align 8
  br label %sl_clr
sl_clr:
  %sci = phi i64 [ 0, %sl_cl_step ], [ %sci1, %sl_clr_b ]
  %scc = icmp slt i64 %sci, 10
  br i1 %scc, label %sl_clr_b, label %sl_try
sl_clr_b:
  %scp = getelementptr [10 x i8], ptr %sl_bound, i64 0, i64 %sci
  store i8 0, ptr %scp, align 1
  %sci1 = add i64 %sci, 1
  br label %sl_clr
sl_try:
  %sl_mok = call i1 @ets_match_pat(i64 %sl_hpat, i64 %sl_ev, ptr %sl_binds, ptr %sl_bound)
  br i1 %sl_mok, label %sl_try_g, label %sl_cl_miss
sl_try_g:
  %sl_gok = call i1 @ets_eval_guards(ptr %proc, i64 %sl_grds, i64 %sl_ev, ptr %sl_binds, ptr %sl_bound)
  br i1 %sl_gok, label %sl_hit, label %sl_cl_miss
sl_cl_miss:
  br label %sl_cl_loop
sl_hit:
  ; Body is [BodyExpr]; extract head
  %sl_ba = and i64 %sl_body, -4
  %sl_bp = inttoptr i64 %sl_ba to ptr
  %sl_bexpr = load i64, ptr %sl_bp, align 8
  %sl_bval = call i64 @ets_eval_ms(ptr %proc, i64 %sl_bexpr, i64 %sl_ev, ptr %sl_binds, ptr %sl_bound)
  %sl_acc1 = call i64 @term_make_cons(ptr %proc, i64 %sl_bval, i64 %sl_acc)
  br label %sl_next
sl_next:
  %sl_acc_n = phi i64 [ %sl_acc, %sl_cl_loop ], [ %sl_acc1, %sl_hit ]
  br label %sl_loop
sl_done:
  call void @spin_unlock(ptr %sl_lk)
  ret i64 %sl_acc

; --- ets:foldl(Fun, Acc0, Tab) ---
c_foldl:
  %is_fld = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.e_foldl, i64 5)
  br i1 %is_fld, label %b_foldl, label %badarg
b_foldl:
  %fl_tab = call ptr @ets_find_table(i64 %a2)
  %fl_nn = icmp ne ptr %fl_tab, null
  br i1 %fl_nn, label %b_fld_go, label %badarg
b_fld_go:
  %fl_lk = getelementptr %struct.EtsTable, ptr %fl_tab, i32 0, i32 5
  call void @spin_lock(ptr %fl_lk)
  %fl_cnp = getelementptr %struct.EtsTable, ptr %fl_tab, i32 0, i32 6
  %fl_enp = getelementptr %struct.EtsTable, ptr %fl_tab, i32 0, i32 7
  %fl_cnt = load i64, ptr %fl_cnp, align 8
  %fl_ents = load ptr, ptr %fl_enp, align 8
  %fl_snap = alloca [1024 x i64], align 8
  %fl_nbytes = shl i64 %fl_cnt, 3
  %fl_has = icmp sgt i64 %fl_cnt, 0
  br i1 %fl_has, label %fl_cp, label %fl_unlk
fl_cp:
  call void @xbeam_memcpy(ptr %fl_snap, ptr %fl_ents, i64 %fl_nbytes)
  br label %fl_unlk
fl_unlk:
  call void @spin_unlock(ptr %fl_lk)
  %fl_args = alloca [2 x i64], align 8
  br label %fl_loop
fl_loop:
  %fli = phi i64 [ 0, %fl_unlk ], [ %fli1, %fl_step ]
  %fl_acc = phi i64 [ %a1, %fl_unlk ], [ %fl_acc1, %fl_step ]
  %flc = icmp slt i64 %fli, %fl_cnt
  br i1 %flc, label %fl_step, label %fl_done
fl_step:
  %fl_ep = getelementptr [1024 x i64], ptr %fl_snap, i64 0, i64 %fli
  %fl_ev = load i64, ptr %fl_ep, align 8
  %fl_a0 = getelementptr [2 x i64], ptr %fl_args, i64 0, i64 0
  %fl_a1 = getelementptr [2 x i64], ptr %fl_args, i64 0, i64 1
  store i64 %fl_ev, ptr %fl_a0, align 8
  store i64 %fl_acc, ptr %fl_a1, align 8
  %fl_acc1 = call i64 @beam_call_fun_sync(ptr %proc, i64 %a0, i64 2, ptr %fl_args)
  %fli1 = add i64 %fli, 1
  br label %fl_loop
fl_done:
  ret i64 %fl_acc

ret_eot:
  %eot_a = call i64 @atom_intern(ptr @.e_eot, i64 13)
  ret i64 %eot_a
ret_undef:
  ret i64 267
ret_nil:
  ret i64 59
badarg:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %cp, align 8
  store i64 331, ptr %rp, align 8
  ret i64 0
}

; =============================================================================
; ETS Match-Spec Engine (match/2, match_object/2, select/2, foldl/3)
; =============================================================================

; Classify match variable atom:
;   0 = not a match var, 1..9 = '$1'..'$9', 100 = '_', 101 = '$_', 102 = '$$'
define internal i64 @ets_var_kind(i64 %term) {
entry:
  %im = and i64 %term, 63
  %isa = icmp eq i64 %im, 11
  br i1 %isa, label %chk, label %ret0
chk:
  %lp = alloca i64, align 8
  %np = call ptr @atom_name(i64 %term, ptr %lp)
  %len = load i64, ptr %lp, align 8
  %is1 = icmp eq i64 %len, 1
  br i1 %is1, label %chk1, label %chk2
chk1:
  %c0 = load i8, ptr %np, align 1
  %is_us = icmp eq i8 %c0, 95 ; '_'
  %r1 = select i1 %is_us, i64 100, i64 0
  ret i64 %r1
chk2:
  %is2 = icmp eq i64 %len, 2
  br i1 %is2, label %chk_dol, label %ret0
chk_dol:
  %d0 = load i8, ptr %np, align 1
  %is_d = icmp eq i8 %d0, 36 ; '$'
  br i1 %is_d, label %chk_d1, label %ret0
chk_d1:
  %p1 = getelementptr i8, ptr %np, i64 1
  %d1 = load i8, ptr %p1, align 1
  %is_du = icmp eq i8 %d1, 95 ; '$_'
  br i1 %is_du, label %ret101, label %chk_dd
ret101:
  ret i64 101
chk_dd:
  %is_dd = icmp eq i8 %d1, 36 ; '$$'
  br i1 %is_dd, label %ret102, label %chk_dig
ret102:
  ret i64 102
chk_dig:
  %ge1 = icmp uge i8 %d1, 49 ; '1'
  %le9 = icmp ule i8 %d1, 57 ; '9'
  %isd = and i1 %ge1, %le9
  br i1 %isd, label %ret_dig, label %ret0
ret_dig:
  %d64 = zext i8 %d1 to i64
  %idx = sub i64 %d64, 48
  ret i64 %idx
ret0:
  ret i64 0
}

define internal i1 @ets_match_pat(i64 %pat, i64 %obj, ptr %binds, ptr %bound) {
entry:
  %vk = call i64 @ets_var_kind(i64 %pat)
  %is_wc = icmp eq i64 %vk, 100
  br i1 %is_wc, label %ret_true, label %chk_v
chk_v:
  %is_v1 = icmp sge i64 %vk, 1
  %is_v9 = icmp sle i64 %vk, 9
  %is_var = and i1 %is_v1, %is_v9
  br i1 %is_var, label %do_var, label %chk_struct
do_var:
  %bp = getelementptr [10 x i8], ptr %bound, i64 0, i64 %vk
  %bv = load i8, ptr %bp, align 1
  %vp = getelementptr [10 x i64], ptr %binds, i64 0, i64 %vk
  %already = icmp ne i8 %bv, 0
  br i1 %already, label %var_cmp, label %var_bind
var_bind:
  store i8 1, ptr %bp, align 1
  store i64 %obj, ptr %vp, align 8
  ret i1 true
var_cmp:
  %old = load i64, ptr %vp, align 8
  %eq = call i64 @term_eq_exact(i64 %old, i64 %obj)
  %ok = icmp ne i64 %eq, 0
  ret i1 %ok

chk_struct:
  %ppt = and i64 %pat, 3
  %opt = and i64 %obj, 3
  %same_pt = icmp eq i64 %ppt, %opt
  br i1 %same_pt, label %chk_list, label %ret_false
chk_list:
  %is_l = icmp eq i64 %ppt, 1
  br i1 %is_l, label %do_list, label %chk_box
do_list:
  %pa = and i64 %pat, -4
  %oa = and i64 %obj, -4
  %pp = inttoptr i64 %pa to ptr
  %op = inttoptr i64 %oa to ptr
  %phd = load i64, ptr %pp, align 8
  %ohd = load i64, ptr %op, align 8
  %hok = call i1 @ets_match_pat(i64 %phd, i64 %ohd, ptr %binds, ptr %bound)
  br i1 %hok, label %do_tl, label %ret_false
do_tl:
  %ptlp = getelementptr i64, ptr %pp, i64 1
  %otlp = getelementptr i64, ptr %op, i64 1
  %ptl = load i64, ptr %ptlp, align 8
  %otl = load i64, ptr %otlp, align 8
  %tok = call i1 @ets_match_pat(i64 %ptl, i64 %otl, ptr %binds, ptr %bound)
  ret i1 %tok

chk_box:
  %is_b = icmp eq i64 %ppt, 2
  br i1 %is_b, label %do_box, label %do_eq
do_box:
  %ba = and i64 %pat, -4
  %boa = and i64 %obj, -4
  %bp2 = inttoptr i64 %ba to ptr
  %bop = inttoptr i64 %boa to ptr
  %phdr = load i64, ptr %bp2, align 8
  %ohdr = load i64, ptr %bop, align 8
  %pst = and i64 %phdr, 63
  %ost = and i64 %ohdr, 63
  %p_tup = icmp eq i64 %pst, 0
  %o_tup = icmp eq i64 %ost, 0
  %both_tup = and i1 %p_tup, %o_tup
  br i1 %both_tup, label %do_tup, label %do_eq
do_tup:
  %same_h = icmp eq i64 %phdr, %ohdr
  br i1 %same_h, label %tup_loop_init, label %ret_false
tup_loop_init:
  %ar = lshr i64 %phdr, 6
  br label %tup_loop
tup_loop:
  %ti = phi i64 [ 1, %tup_loop_init ], [ %ti1, %tup_cont ]
  %tc = icmp sle i64 %ti, %ar
  br i1 %tc, label %tup_step, label %ret_true
tup_step:
  %pep = getelementptr i64, ptr %bp2, i64 %ti
  %oep = getelementptr i64, ptr %bop, i64 %ti
  %pev = load i64, ptr %pep, align 8
  %oev = load i64, ptr %oep, align 8
  %eok = call i1 @ets_match_pat(i64 %pev, i64 %oev, ptr %binds, ptr %bound)
  br i1 %eok, label %tup_cont, label %ret_false
tup_cont:
  %ti1 = add i64 %ti, 1
  br label %tup_loop

do_eq:
  %eq2 = call i64 @term_eq_exact(i64 %pat, i64 %obj)
  %ok2 = icmp ne i64 %eq2, 0
  ret i1 %ok2
ret_true:
  ret i1 true
ret_false:
  ret i1 false
}

define internal i64 @ets_collect_binds(ptr %proc, ptr %binds, ptr %bound) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 9, %entry ], [ %i1, %cont ]
  %acc = phi i64 [ 59, %entry ], [ %acc_n, %cont ]
  %c = icmp sge i64 %i, 1
  br i1 %c, label %step, label %done
step:
  %bp = getelementptr [10 x i8], ptr %bound, i64 0, i64 %i
  %bv = load i8, ptr %bp, align 1
  %has = icmp ne i8 %bv, 0
  br i1 %has, label %add_v, label %cont
add_v:
  %vp = getelementptr [10 x i64], ptr %binds, i64 0, i64 %i
  %vv = load i64, ptr %vp, align 8
  %acc1 = call i64 @term_make_cons(ptr %proc, i64 %vv, i64 %acc)
  br label %cont
cont:
  %acc_n = phi i64 [ %acc, %step ], [ %acc1, %add_v ]
  %i1 = sub i64 %i, 1
  br label %loop
done:
  ret i64 %acc
}

define internal i64 @ets_eval_ms(ptr %proc, i64 %expr, i64 %obj, ptr %binds, ptr %bound) {
entry:
  %vk = call i64 @ets_var_kind(i64 %expr)
  %is_v1 = icmp sge i64 %vk, 1
  %is_v9 = icmp sle i64 %vk, 9
  %is_var = and i1 %is_v1, %is_v9
  br i1 %is_var, label %ret_var, label %chk_whole
ret_var:
  %vp = getelementptr [10 x i64], ptr %binds, i64 0, i64 %vk
  %vv = load i64, ptr %vp, align 8
  ret i64 %vv
chk_whole:
  %is_w = icmp eq i64 %vk, 101
  br i1 %is_w, label %ret_obj, label %chk_all
ret_obj:
  ret i64 %obj
chk_all:
  %is_all = icmp eq i64 %vk, 102
  br i1 %is_all, label %ret_all, label %chk_tup
ret_all:
  %al = call i64 @ets_collect_binds(ptr %proc, ptr %binds, ptr %bound)
  ret i64 %al

chk_tup:
  %pt = and i64 %expr, 3
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %do_box, label %ret_lit
do_box:
  %ba = and i64 %expr, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %st = and i64 %hdr, 63
  %is_t = icmp eq i64 %st, 0
  br i1 %is_t, label %do_tup, label %ret_lit
do_tup:
  %ar = lshr i64 %hdr, 6
  %is_t1 = icmp eq i64 %ar, 1
  br i1 %is_t1, label %tup_quote, label %chk_t2
tup_quote:
  ; 1-tuple {Inner}: construct tuple by evaluating each element of Inner
  %q1p = getelementptr i64, ptr %bp, i64 1
  %q1 = load i64, ptr %q1p, align 8
  %qpt = and i64 %q1, 3
  %qisb = icmp eq i64 %qpt, 2
  br i1 %qisb, label %tq_chk, label %ret_q1
ret_q1:
  ret i64 %q1
tq_chk:
  %qa = and i64 %q1, -4
  %qp = inttoptr i64 %qa to ptr
  %qh = load i64, ptr %qp, align 8
  %qst = and i64 %qh, 63
  %qist = icmp eq i64 %qst, 0
  br i1 %qist, label %tq_build, label %ret_q1
tq_build:
  %qar = lshr i64 %qh, 6
  %qwords = add i64 %qar, 1
  %qnew = call ptr @heap_alloc(ptr %proc, i64 %qwords)
  store i64 %qh, ptr %qnew, align 8
  br label %tq_loop
tq_loop:
  %qi = phi i64 [ 1, %tq_build ], [ %qi1, %tq_step ]
  %qc = icmp sle i64 %qi, %qar
  br i1 %qc, label %tq_step, label %tq_done
tq_step:
  %qep = getelementptr i64, ptr %qp, i64 %qi
  %qev = load i64, ptr %qep, align 8
  %qrv = call i64 @ets_eval_ms(ptr %proc, i64 %qev, i64 %obj, ptr %binds, ptr %bound)
  %qdp = getelementptr i64, ptr %qnew, i64 %qi
  store i64 %qrv, ptr %qdp, align 8
  %qi1 = add i64 %qi, 1
  br label %tq_loop
tq_done:
  %qni = ptrtoint ptr %qnew to i64
  %qnt = or i64 %qni, 2
  ret i64 %qnt

chk_t2:
  %is_t2 = icmp eq i64 %ar, 2
  br i1 %is_t2, label %tup_const, label %chk_t3
tup_const:
  %c_op_p = getelementptr i64, ptr %bp, i64 1
  %c_op = load i64, ptr %c_op_p, align 8
  %c_om = and i64 %c_op, 63
  %c_isa = icmp eq i64 %c_om, 11
  br i1 %c_isa, label %tc_chk, label %ret_lit
tc_chk:
  %c_lp = alloca i64, align 8
  %c_np = call ptr @atom_name(i64 %c_op, ptr %c_lp)
  %c_len = load i64, ptr %c_lp, align 8
  %is_con = call i1 @ets_streq(ptr %c_np, i64 %c_len, ptr @.e_op_con, i64 5)
  br i1 %is_con, label %tc_ret, label %ret_lit
tc_ret:
  %c_vp = getelementptr i64, ptr %bp, i64 2
  %c_vv = load i64, ptr %c_vp, align 8
  ret i64 %c_vv

chk_t3:
  %is_t3 = icmp eq i64 %ar, 3
  br i1 %is_t3, label %do_binop, label %ret_lit
do_binop:
  %op_p = getelementptr i64, ptr %bp, i64 1
  %e1_p = getelementptr i64, ptr %bp, i64 2
  %e2_p = getelementptr i64, ptr %bp, i64 3
  %op_a = load i64, ptr %op_p, align 8
  %e1 = load i64, ptr %e1_p, align 8
  %e2 = load i64, ptr %e2_p, align 8
  %om = and i64 %op_a, 63
  %o_isa = icmp eq i64 %om, 11
  br i1 %o_isa, label %bo_eval, label %ret_lit
bo_eval:
  %v1 = call i64 @ets_eval_ms(ptr %proc, i64 %e1, i64 %obj, ptr %binds, ptr %bound)
  %v2 = call i64 @ets_eval_ms(ptr %proc, i64 %e2, i64 %obj, ptr %binds, ptr %bound)
  %olp = alloca i64, align 8
  %onp = call ptr @atom_name(i64 %op_a, ptr %olp)
  %olen = load i64, ptr %olp, align 8
  %is_and = call i1 @ets_streq(ptr %onp, i64 %olen, ptr @.e_op_and, i64 7)
  br i1 %is_and, label %bo_and, label %bo_c_or
bo_and:
  %a_ok1 = icmp eq i64 %v1, 75
  %a_ok2 = icmp eq i64 %v2, 75
  %a_ok = and i1 %a_ok1, %a_ok2
  %a_r = select i1 %a_ok, i64 75, i64 11
  ret i64 %a_r
bo_c_or:
  %is_or = call i1 @ets_streq(ptr %onp, i64 %olen, ptr @.e_op_or, i64 6)
  br i1 %is_or, label %bo_or, label %bo_c_eeq
bo_or:
  %o_ok1 = icmp eq i64 %v1, 75
  %o_ok2 = icmp eq i64 %v2, 75
  %o_ok = or i1 %o_ok1, %o_ok2
  %o_r = select i1 %o_ok, i64 75, i64 11
  ret i64 %o_r
bo_c_eeq:
  %is_eeq = call i1 @ets_streq(ptr %onp, i64 %olen, ptr @.e_op_eeq, i64 3)
  br i1 %is_eeq, label %bo_eeq, label %bo_c_ene
bo_eeq:
  %eeq_v = call i64 @term_eq_exact(i64 %v1, i64 %v2)
  %eeq_b = icmp ne i64 %eeq_v, 0
  %eeq_r = select i1 %eeq_b, i64 75, i64 11
  ret i64 %eeq_r
bo_c_ene:
  %is_ene = call i1 @ets_streq(ptr %onp, i64 %olen, ptr @.e_op_ene, i64 3)
  br i1 %is_ene, label %bo_ene, label %bo_cmp
bo_ene:
  %ene_v = call i64 @term_eq_exact(i64 %v1, i64 %v2)
  %ene_b = icmp eq i64 %ene_v, 0
  %ene_r = select i1 %ene_b, i64 75, i64 11
  ret i64 %ene_r
bo_cmp:
  %cv = call i64 @term_compare(i64 %v1, i64 %v2)
  %is_gt = call i1 @ets_streq(ptr %onp, i64 %olen, ptr @.e_op_gt, i64 1)
  %is_lt = call i1 @ets_streq(ptr %onp, i64 %olen, ptr @.e_op_lt, i64 1)
  %is_ge = call i1 @ets_streq(ptr %onp, i64 %olen, ptr @.e_op_ge, i64 2)
  %is_le = call i1 @ets_streq(ptr %onp, i64 %olen, ptr @.e_op_le, i64 2)
  %is_eq = call i1 @ets_streq(ptr %onp, i64 %olen, ptr @.e_op_eq, i64 2)
  %is_ne = call i1 @ets_streq(ptr %onp, i64 %olen, ptr @.e_op_ne, i64 2)
  %r_gt = icmp sgt i64 %cv, 0
  %r_lt = icmp slt i64 %cv, 0
  %r_ge = icmp sge i64 %cv, 0
  %r_le = icmp sle i64 %cv, 0
  %r_eq = icmp eq i64 %cv, 0
  %r_ne = icmp ne i64 %cv, 0
  %b0 = and i1 %is_gt, %r_gt
  %b1 = and i1 %is_lt, %r_lt
  %b2 = and i1 %is_ge, %r_ge
  %b3 = and i1 %is_le, %r_le
  %b4 = and i1 %is_eq, %r_eq
  %b5 = and i1 %is_ne, %r_ne
  %b01 = or i1 %b0, %b1
  %b23 = or i1 %b2, %b3
  %b45 = or i1 %b4, %b5
  %b03 = or i1 %b01, %b23
  %b_any = or i1 %b03, %b45
  %b_res = select i1 %b_any, i64 75, i64 11
  ret i64 %b_res

ret_lit:
  ret i64 %expr
}

define internal i1 @ets_eval_guards(ptr %proc, i64 %glist, i64 %obj, ptr %binds, ptr %bound) {
entry:
  br label %loop
loop:
  %c = phi i64 [ %glist, %entry ], [ %tl, %step ]
  %pt = and i64 %c, 3
  %isl = icmp eq i64 %pt, 1
  br i1 %isl, label %step, label %ok
step:
  %ca = and i64 %c, -4
  %cp = inttoptr i64 %ca to ptr
  %hd = load i64, ptr %cp, align 8
  %tlp = getelementptr i64, ptr %cp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %gv = call i64 @ets_eval_ms(ptr %proc, i64 %hd, i64 %obj, ptr %binds, ptr %bound)
  %gok = icmp eq i64 %gv, 75
  br i1 %gok, label %loop, label %fail
ok:
  ret i1 true
fail:
  ret i1 false
}

; =============================================================================
; persistent_term Dispatcher: @pterm_dispatch(proc, fun_atom, arity)
; =============================================================================

define i64 @pterm_dispatch(ptr %proc, i64 %fun_atom, i64 %arity) {
entry:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %flen_s = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_s)
  %flen = load i64, ptr %flen_s, align 8

  %is_put = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.p_put, i64 3)
  br i1 %is_put, label %pt_put, label %c_get

pt_put:
  call void @spin_lock(ptr @g_pterm_lock)
  %ck = call i64 @ets_clone_term(i64 %a0)
  %cv = call i64 @ets_clone_term(i64 %a1)
  br label %pt_ploop
pt_ploop:
  %pi = phi i64 [ 0, %pt_put ], [ %pi1, %pt_pcont ]
  %free_slot = phi i64 [ -1, %pt_put ], [ %fs_n, %pt_pcont ]
  %pc = icmp slt i64 %pi, 256
  br i1 %pc, label %pt_pbody, label %pt_pinsert
pt_pbody:
  %up = getelementptr [256 x i64], ptr @g_pterm_used, i64 0, i64 %pi
  %uv = load i64, ptr %up, align 8
  %is_u = icmp ne i64 %uv, 0
  br i1 %is_u, label %pt_pchk, label %pt_pfree
pt_pchk:
  %kp = getelementptr [256 x i64], ptr @g_pterm_keys, i64 0, i64 %pi
  %kv = load i64, ptr %kp, align 8
  %keq = call i64 @term_eq_exact(i64 %kv, i64 %a0)
  %khit = icmp ne i64 %keq, 0
  br i1 %khit, label %pt_pover, label %pt_pcont
pt_pover:
  %vp = getelementptr [256 x i64], ptr @g_pterm_vals, i64 0, i64 %pi
  store i64 %cv, ptr %vp, align 8
  call void @spin_unlock(ptr @g_pterm_lock)
  ret i64 139 ; ok
pt_pfree:
  %fs_is_neg = icmp slt i64 %free_slot, 0
  %fs_set = select i1 %fs_is_neg, i64 %pi, i64 %free_slot
  br label %pt_pcont
pt_pcont:
  %fs_n = phi i64 [ %free_slot, %pt_pchk ], [ %fs_set, %pt_pfree ]
  %pi1 = add i64 %pi, 1
  br label %pt_ploop
pt_pinsert:
  %has_fs = icmp sge i64 %free_slot, 0
  br i1 %has_fs, label %pt_pdo, label %pt_pdone
pt_pdo:
  %ukp = getelementptr [256 x i64], ptr @g_pterm_keys, i64 0, i64 %free_slot
  %uvp = getelementptr [256 x i64], ptr @g_pterm_vals, i64 0, i64 %free_slot
  %uup = getelementptr [256 x i64], ptr @g_pterm_used, i64 0, i64 %free_slot
  store i64 %ck, ptr %ukp, align 8
  store i64 %cv, ptr %uvp, align 8
  store i64 1, ptr %uup, align 8
  br label %pt_pdone
pt_pdone:
  call void @spin_unlock(ptr @g_pterm_lock)
  ret i64 139 ; ok

c_get:
  %is_get = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.p_get, i64 3)
  br i1 %is_get, label %pt_get_ar, label %c_erase
pt_get_ar:
  %pt_is0 = icmp eq i64 %arity, 0
  br i1 %pt_is0, label %pt_get_all, label %pt_get
pt_get_all:
  call void @spin_lock(ptr @g_pterm_lock)
  br label %pt_aloop
pt_aloop:
  %ai = phi i64 [ 0, %pt_get_all ], [ %ai1, %pt_acont ]
  %aacc = phi i64 [ 59, %pt_get_all ], [ %aacc_n, %pt_acont ]
  %ac = icmp slt i64 %ai, 256
  br i1 %ac, label %pt_abody, label %pt_adone
pt_abody:
  %aup = getelementptr [256 x i64], ptr @g_pterm_used, i64 0, i64 %ai
  %auv = load i64, ptr %aup, align 8
  %ais_u = icmp ne i64 %auv, 0
  br i1 %ais_u, label %pt_aadd, label %pt_acont
pt_aadd:
  %akp = getelementptr [256 x i64], ptr @g_pterm_keys, i64 0, i64 %ai
  %avp = getelementptr [256 x i64], ptr @g_pterm_vals, i64 0, i64 %ai
  %ak = load i64, ptr %akp, align 8
  %av = load i64, ptr %avp, align 8
  %atup = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %atup, align 8
  %at1 = getelementptr i64, ptr %atup, i64 1
  %at2 = getelementptr i64, ptr %atup, i64 2
  store i64 %ak, ptr %at1, align 8
  store i64 %av, ptr %at2, align 8
  %ati = ptrtoint ptr %atup to i64
  %att = or i64 %ati, 2
  %aacc_k = call i64 @term_make_cons(ptr %proc, i64 %att, i64 %aacc)
  br label %pt_acont
pt_acont:
  %aacc_n = phi i64 [ %aacc, %pt_abody ], [ %aacc_k, %pt_aadd ]
  %ai1 = add i64 %ai, 1
  br label %pt_aloop
pt_adone:
  call void @spin_unlock(ptr @g_pterm_lock)
  ret i64 %aacc
pt_get:
  call void @spin_lock(ptr @g_pterm_lock)
  br label %pt_gloop
pt_gloop:
  %gi = phi i64 [ 0, %pt_get ], [ %gi1, %pt_gcont ]
  %gc = icmp slt i64 %gi, 256
  br i1 %gc, label %pt_gbody, label %pt_gmiss
pt_gbody:
  %gup = getelementptr [256 x i64], ptr @g_pterm_used, i64 0, i64 %gi
  %guv = load i64, ptr %gup, align 8
  %gis_u = icmp ne i64 %guv, 0
  br i1 %gis_u, label %pt_gchk, label %pt_gcont
pt_gchk:
  %gkp = getelementptr [256 x i64], ptr @g_pterm_keys, i64 0, i64 %gi
  %gkv = load i64, ptr %gkp, align 8
  %geq = call i64 @term_eq_exact(i64 %gkv, i64 %a0)
  %ghit = icmp ne i64 %geq, 0
  br i1 %ghit, label %pt_gfound, label %pt_gcont
pt_gfound:
  %gvp = getelementptr [256 x i64], ptr @g_pterm_vals, i64 0, i64 %gi
  %gv = load i64, ptr %gvp, align 8
  call void @spin_unlock(ptr @g_pterm_lock)
  ret i64 %gv
pt_gcont:
  %gi1 = add i64 %gi, 1
  br label %pt_gloop
pt_gmiss:
  call void @spin_unlock(ptr @g_pterm_lock)
  %has_def = icmp eq i64 %arity, 2
  br i1 %has_def, label %pt_gdef, label %pt_badarg
pt_gdef:
  ret i64 %a1

c_erase:
  %is_er = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.p_erase, i64 5)
  br i1 %is_er, label %pt_erase, label %c_pt_info
c_pt_info:
  %is_pti = call i1 @ets_streq(ptr %fname, i64 %flen, ptr @.p_info, i64 4)
  br i1 %is_pti, label %pt_info, label %pt_badarg
pt_info:
  call void @spin_lock(ptr @g_pterm_lock)
  br label %pt_iloop
pt_iloop:
  %ii = phi i64 [ 0, %pt_info ], [ %ii1, %pt_icont ]
  %icnt = phi i64 [ 0, %pt_info ], [ %icnt1, %pt_icont ]
  %ic = icmp slt i64 %ii, 256
  br i1 %ic, label %pt_ibody, label %pt_idone
pt_ibody:
  %iup = getelementptr [256 x i64], ptr @g_pterm_used, i64 0, i64 %ii
  %iuv = load i64, ptr %iup, align 8
  %iis_u = icmp ne i64 %iuv, 0
  %icnt_inc = add i64 %icnt, 1
  %icnt1 = select i1 %iis_u, i64 %icnt_inc, i64 %icnt
  br label %pt_icont
pt_icont:
  %ii1 = add i64 %ii, 1
  br label %pt_iloop
pt_idone:
  call void @spin_unlock(ptr @g_pterm_lock)
  ; Build flat map #{count => icnt, memory => icnt*64} (6 words: hdr, size=2, k0, k1, v0, v1)
  %im_p = call ptr @heap_alloc(ptr %proc, i64 6)
  ; hdr: arity=5, subtag=44 -> (5<<6)|44 = 364
  store i64 364, ptr %im_p, align 8
  %im_szp = getelementptr i64, ptr %im_p, i64 1
  store i64 2, ptr %im_szp, align 8
  %ka_cnt = call i64 @atom_intern(ptr @.p_count, i64 5)
  %ka_mem = call i64 @atom_intern(ptr @.p_memory, i64 6)
  %im_k0 = getelementptr i64, ptr %im_p, i64 2
  %im_k1 = getelementptr i64, ptr %im_p, i64 3
  %im_v0 = getelementptr i64, ptr %im_p, i64 4
  %im_v1 = getelementptr i64, ptr %im_p, i64 5
  store i64 %ka_cnt, ptr %im_k0, align 8
  store i64 %ka_mem, ptr %im_k1, align 8
  %icnt_sh = shl i64 %icnt, 4
  %icnt_t  = or i64 %icnt_sh, 15
  %imem_v  = mul i64 %icnt, 64
  %imem_sh = shl i64 %imem_v, 4
  %imem_t  = or i64 %imem_sh, 15
  store i64 %icnt_t, ptr %im_v0, align 8
  store i64 %imem_t, ptr %im_v1, align 8
  %im_i = ptrtoint ptr %im_p to i64
  %im_t = or i64 %im_i, 2
  ret i64 %im_t
pt_erase:
  call void @spin_lock(ptr @g_pterm_lock)
  br label %pt_eloop
pt_eloop:
  %ei = phi i64 [ 0, %pt_erase ], [ %ei1, %pt_econt ]
  %ec = icmp slt i64 %ei, 256
  br i1 %ec, label %pt_ebody, label %pt_emiss
pt_ebody:
  %eup = getelementptr [256 x i64], ptr @g_pterm_used, i64 0, i64 %ei
  %euv = load i64, ptr %eup, align 8
  %eis_u = icmp ne i64 %euv, 0
  br i1 %eis_u, label %pt_echk, label %pt_econt
pt_echk:
  %ekp = getelementptr [256 x i64], ptr @g_pterm_keys, i64 0, i64 %ei
  %ekv = load i64, ptr %ekp, align 8
  %eeq = call i64 @term_eq_exact(i64 %ekv, i64 %a0)
  %ehit = icmp ne i64 %eeq, 0
  br i1 %ehit, label %pt_efound, label %pt_econt
pt_efound:
  store i64 0, ptr %eup, align 8
  call void @spin_unlock(ptr @g_pterm_lock)
  ret i64 75 ; true
pt_econt:
  %ei1 = add i64 %ei, 1
  br label %pt_eloop
pt_emiss:
  call void @spin_unlock(ptr @g_pterm_lock)
  ret i64 11 ; false

pt_badarg:
  %pcp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %prp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %pcp, align 8
  store i64 331, ptr %prp, align 8
  ret i64 0
}
