; =============================================================================
; ir/core/bifs.ll — Core Erlang, io, lists, and maps BIFs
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

; External declarations
declare ptr  @atom_name(i64, ptr)
declare i64  @atom_intern(ptr, i64)
declare ptr  @heap_alloc(ptr, i64)
declare i64  @term_make_float(ptr, double)
declare double @term_to_double(i64)
declare i64  @term_is_float(i64)
declare i64  @term_is_number(i64)
declare i64  @term_make_cons(ptr, i64, i64)
declare i64  @term_make_bin(ptr, ptr, i64)
declare ptr  @term_bin_data(i64)
declare i64  @term_compare(i64, i64)
declare i64  @term_eq_exact(i64, i64)
declare i64  @term_map_get(i64, i64, ptr)
declare i64  @term_map_put(ptr, i64, i64, i64)
declare void @term_print(i64)
declare void @term_print_int(i64)
declare void @xbeam_memcpy(ptr, ptr, i64)
declare i64  @xbeam_memcmp(ptr, ptr, i64)

declare void @hal_putc(i8)
declare i64  @hal_write(ptr, i64)
declare i64  @hal_time_ns()
declare i64  @hal_cpu_count()
declare i64  @hal_numa_node_count()
declare void @hal_halt(i64)
declare ptr  @hal_alloc_pages(i64, i64)
declare void @hal_free_pages(ptr, i64)
declare i32  @hal_tcp_listen(i32)
declare i32  @hal_tcp_accept(i32)
declare i64  @hal_tcp_recv(i32, ptr, i64)
declare i64  @hal_tcp_send(i32, ptr, i64)
declare void @hal_tcp_close(i32)
declare i32  @hal_tcp_poll_read(i32, i32)
declare i32  @hal_tcp_connect(ptr, i64, i32)
declare i64  @jit_is_enabled()

declare ptr  @beam_find_export(i64, i64, i64)
declare ptr  @beam_find_module(i64)
declare ptr  @beam_find_loaded_module(i64)
declare i64  @ets_dispatch(ptr, i64, i64)
declare i64  @pterm_dispatch(ptr, i64, i64)
declare i64  @file_dispatch(ptr, i64, i64)
declare i64  @crypto_dispatch(ptr, i64, i64)
declare i64  @base64_dispatch(ptr, i64, i64)
declare i64  @zlib_dispatch(ptr, i64, i64)
declare i64  @init_dispatch(ptr, i64, i64)
declare i64  @os_dispatch(ptr, i64, i64)
declare i64  @unicode_dispatch(ptr, i64, i64)
declare i64  @math_dispatch(ptr, i64, i64)
declare i64  @application_dispatch(ptr, i64, i64)
declare i64  @gen_udp_dispatch(ptr, i64, i64)
declare i64  @atomics_dispatch(ptr, i64, i64)
declare i64  @sys_float_to_str(ptr, i64, i64, i1)
declare i64  @sys_str_to_float(ptr, i64)
declare i64  @sys_os_cmd(ptr, i64)
declare i64  @sys_open_port(ptr, i64, i64)
declare i64  @sys_port_close(ptr, i64)
declare i64  @sys_port_command(ptr, i64, i64)
declare i64  @sys_port_control(ptr, i64, i64, i64)
declare i64  @sys_port_info(ptr, i64, i64, i64)
declare i64  @sys_ports(ptr)
declare i64  @erl_ddll_dispatch(ptr, i64, i64)
declare i64  @sys_io_get_line(ptr, i64)
declare i64  @sys_io_get_chars(ptr, i64, i64)
declare i64  @prim_tty_dispatch(ptr, i64, i64)
declare i64  @inet_dispatch(ptr, i64, i64)
declare i64  @re_dispatch(ptr, i64, i64)
declare i64  @sys_load_nif(ptr, i64, i64)
declare i64  @erl_prim_loader_dispatch(ptr, i64, i64)
declare i64  @prim_net_dispatch(ptr, i64, i64)
declare i64  @sys_list_to_bitstring(ptr, i64)
declare i64  @sys_memory(ptr, i64, i64)
declare i64  @sys_statistics(ptr, i64)
declare i64  @sys_system_monitor(ptr, i64, i64, i64)
declare void @xbeam_write_crash_dump(ptr, i64)
declare i64  @nif_dispatch(ptr, i64, i64, i64, ptr)
declare i64  @sys_crc32(ptr, i64, i64, i64)
declare i64  @sys_adler32(ptr, i64, i64, i64)
declare i64  @sys_md5_update(ptr, i64, i64)
declare i64  @sys_term_type(i64)
declare i64  @sys_process_info_1(ptr, ptr)
declare i64  @sys_unique_integer(ptr, i64, i64)
declare i64  @sys_system_time(ptr, i64, i64)
declare i64  @sys_time_offset(ptr, i64, i64)
declare i64  @sys_convert_time_unit(ptr, i64, i64, i64)
declare i64  @sys_timestamp(ptr)
declare i64  @sys_iolist_to_iovec(ptr, i64)
declare i64  @sys_bytes_to_list(ptr, ptr, i64)
declare i64  @gc_reclaim_copy(ptr, i64, i64)
declare i64  @sched_dirty_cpu_count()
declare i64  @sched_dirty_io_count()
declare i64  @bignum_add(ptr, i64, i64)
declare i64  @bignum_sub(ptr, i64, i64)
declare i64  @bignum_mul(ptr, i64, i64)
declare i64  @bignum_div(ptr, i64, i64)
declare i64  @bignum_rem(ptr, i64, i64)
declare i64  @bignum_neg(ptr, i64)
declare i64  @bignum_abs(ptr, i64)
declare i64  @bignum_band(ptr, i64, i64)
declare i64  @bignum_bor(ptr, i64, i64)
declare i64  @bignum_bxor(ptr, i64, i64)
declare i64  @bignum_bnot(ptr, i64)
declare i64  @bignum_bsl(ptr, i64, i64)
declare i64  @bignum_bsr(ptr, i64, i64)
declare i64  @bignum_to_chars(i64, i64, ptr, i64)
declare i64  @bignum_from_str(ptr, ptr, i64, i64)
declare i64  @sys_trace(ptr, i64, i64, i64)
declare i64  @sys_md5(ptr, i64)
declare i64  @etf_term_to_binary(ptr, i64)
declare i64  @beam_etf_decode(ptr, i64)
declare ptr  @beam_load_module(ptr, i64)
declare i64  @proc_spawn(ptr, i64, i64, i64, ptr)
declare i64  @proc_send(i64, i64)
declare ptr  @proc_lookup(i64)
declare i64  @proc_register(i64, i64)
declare i64  @proc_whereis(i64)
declare i64  @proc_unregister(i64)
declare i64  @proc_make_ref()
declare i64  @proc_dict_get(ptr, i64)
declare i64  @proc_dict_put(ptr, i64, i64)
declare i64  @proc_dict_erase(ptr, i64)
declare i64  @proc_dict_get_all(ptr)
declare i64  @proc_monitor(ptr, i64, i64)
declare i64  @proc_demonitor(ptr, i64, i64)
declare i64  @proc_link(ptr, i64)
declare i64  @proc_unlink(ptr, i64)
declare i64  @proc_set_trap_exit(ptr, i64)
declare i64  @proc_send_exit(ptr, i64, i64)
declare i64  @proc_is_alive(i64)
declare i64  @proc_send_after(i64, i64, i64, i64)
declare i64  @proc_cancel_timer(i64)
declare i64  @proc_list_all(ptr)
declare i64  @proc_registered_all(ptr)
declare i64  @beam_call_fun_sync(ptr, i64, i64, ptr)
declare i64  @beam_call_mfa_sync(ptr, i64, i64, i64)

; Alias Ref -> Owner PID table (for OTP 28 monitor/3 {alias, ...} & gen_server:call)
@g_alias_lock = internal global i64 0, align 8
@g_alias_refs = internal global [512 x i64] zeroinitializer, align 8
@g_alias_pids = internal global [512 x i64] zeroinitializer, align 8

; Registered process name table (up to 256 entries, spinlock protected)
@g_reg_lock  = internal global i64 0, align 8
@g_reg_names = internal global [256 x i64] zeroinitializer, align 8
@g_reg_pids  = internal global [256 x i64] zeroinitializer, align 8
@g_ref_seq   = internal global i64 1, align 8

; String constants for BIF name matching
@.m_io      = private unnamed_addr constant [2 x i8] c"io"
@.m_lists   = private unnamed_addr constant [5 x i8] c"lists"
@.m_maps    = private unnamed_addr constant [4 x i8] c"maps"
@.m_gentcp  = private unnamed_addr constant [7 x i8] c"gen_tcp"
@.m_binary  = private unnamed_addr constant [6 x i8] c"binary"
@.m_ets     = private unnamed_addr constant [3 x i8] c"ets"
@.m_pterm   = private unnamed_addr constant [15 x i8] c"persistent_term"
@.m_ertsi   = private unnamed_addr constant [13 x i8] c"erts_internal"
@.m_code    = private unnamed_addr constant [4 x i8] c"code"
@.m_logger  = private unnamed_addr constant [6 x i8] c"logger"
@.m_file    = private unnamed_addr constant [4 x i8] c"file"
@.m_crypto  = private unnamed_addr constant [6 x i8] c"crypto"
@.m_base64  = private unnamed_addr constant [6 x i8] c"base64"
@.m_init    = private unnamed_addr constant [4 x i8] c"init"
@.m_os      = private unnamed_addr constant [2 x i8] c"os"
@.m_zlib    = private unnamed_addr constant [4 x i8] c"zlib"
@.m_unicode = private unnamed_addr constant [7 x i8] c"unicode"
@.m_math    = private unnamed_addr constant [4 x i8] c"math"
@.m_app     = private unnamed_addr constant [11 x i8] c"application"
@.m_genudp  = private unnamed_addr constant [7 x i8] c"gen_udp"
@.m_atomics = private unnamed_addr constant [7 x i8] c"atomics"
@.m_cntrs   = private unnamed_addr constant [8 x i8] c"counters"
@.m_pfile   = private unnamed_addr constant [9 x i8] c"prim_file"
@.m_purger  = private unnamed_addr constant [16 x i8] c"erts_code_purger"
@.m_peval   = private unnamed_addr constant [9 x i8] c"prim_eval"
@.f_f2b     = private unnamed_addr constant [15 x i8] c"float_to_binary"
@.f_f2l     = private unnamed_addr constant [13 x i8] c"float_to_list"
@.f_b2f     = private unnamed_addr constant [15 x i8] c"binary_to_float"
@.f_l2f     = private unnamed_addr constant [13 x i8] c"list_to_float"
@.f_oport   = private unnamed_addr constant [9 x i8]  c"open_port"
@.f_pclose  = private unnamed_addr constant [10 x i8] c"port_close"
@.f_loadnif = private unnamed_addr constant [8 x i8]  c"load_nif"
@.f_cproc   = private unnamed_addr constant [19 x i8] c"controlling_process"
@.m_inet    = private unnamed_addr constant [4 x i8]  c"inet"
@.m_re      = private unnamed_addr constant [2 x i8]  c"re"
@.m_epl     = private unnamed_addr constant [15 x i8] c"erl_prim_loader"
@.m_pnet    = private unnamed_addr constant [8 x i8]  c"prim_net"
@.m_pinet   = private unnamed_addr constant [9 x i8]  c"prim_inet"
@.m_cmod    = private unnamed_addr constant [1 x i8]  c"c"
@.m_ptty    = private unnamed_addr constant [8 x i8]  c"prim_tty"
@.m_udrv    = private unnamed_addr constant [8 x i8]  c"user_drv"
@.m_ddll    = private unnamed_addr constant [8 x i8]  c"erl_ddll"
@.f_pcmd    = private unnamed_addr constant [12 x i8] c"port_command"
@.f_pctl    = private unnamed_addr constant [12 x i8] c"port_control"
@.f_ptinfo  = private unnamed_addr constant [9 x i8]  c"port_info"
@.f_ports   = private unnamed_addr constant [5 x i8]  c"ports"
@.f_gline   = private unnamed_addr constant [8 x i8]  c"get_line"
@.f_gchars  = private unnamed_addr constant [9 x i8]  c"get_chars"
@.f_float   = private unnamed_addr constant [5 x i8]  c"float"
@.f_splitb  = private unnamed_addr constant [12 x i8] c"split_binary"
@.f_l2bs    = private unnamed_addr constant [17 x i8] c"list_to_bitstring"
@.s_ethread = private unnamed_addr constant [12 x i8] c"ethread_info"
@.f_memory  = private unnamed_addr constant [6 x i8]  c"memory"
@.f_stats   = private unnamed_addr constant [10 x i8] c"statistics"
@.f_sysmon  = private unnamed_addr constant [14 x i8] c"system_monitor"
@.f_crc32   = private unnamed_addr constant [5 x i8]  c"crc32"
@.f_adler32 = private unnamed_addr constant [7 x i8]  c"adler32"
@.f_md5i    = private unnamed_addr constant [8 x i8]  c"md5_init"
@.f_md5u    = private unnamed_addr constant [10 x i8] c"md5_update"
@.f_md5f    = private unnamed_addr constant [9 x i8]  c"md5_final"
@.f_isalive = private unnamed_addr constant [8 x i8]  c"is_alive"
@.f_phash   = private unnamed_addr constant [5 x i8]  c"phash"
@.f_ttype   = private unnamed_addr constant [9 x i8]  c"term_type"
@.f_uniqint = private unnamed_addr constant [14 x i8] c"unique_integer"
@.f_systime = private unnamed_addr constant [11 x i8] c"system_time"
@.f_timeoff = private unnamed_addr constant [11 x i8] c"time_offset"
@.f_convtu  = private unnamed_addr constant [17 x i8] c"convert_time_unit"
@.f_tstamp  = private unnamed_addr constant [9 x i8]  c"timestamp"
@.f_i2iov   = private unnamed_addr constant [15 x i8] c"iolist_to_iovec"
@.f_rootdir = private unnamed_addr constant [8 x i8]  c"root_dir"
@.f_getpath = private unnamed_addr constant [8 x i8]  c"get_path"
@.f_isstick = private unnamed_addr constant [9 x i8]  c"is_sticky"
@.f_which   = private unnamed_addr constant [5 x i8]  c"which"
@.f_dirty   = private unnamed_addr constant [26 x i8] c"is_process_executing_dirty"
@.f_tunit   = private unnamed_addr constant [9 x i8]  c"time_unit"
@.s_otproot = private unnamed_addr constant [37 x i8] c"/Users/mio/.asdf/installs/erlang/28.0"
@.s_nonex   = private unnamed_addr constant [12 x i8] c"non_existing"
@.s_dotdir  = private unnamed_addr constant [1 x i8]  c"."
@.s_dcpu    = private unnamed_addr constant [20 x i8] c"dirty_cpu_schedulers"
@.s_dcpuo   = private unnamed_addr constant [27 x i8] c"dirty_cpu_schedulers_online"
@.s_dio     = private unnamed_addr constant [19 x i8] c"dirty_io_schedulers"
@.s_regname = private unnamed_addr constant [15 x i8] c"registered_name"
@.f_isbitstr = private unnamed_addr constant [12 x i8] c"is_bitstring"
@.f_connect  = private unnamed_addr constant [7 x i8]  c"connect"
@.s_econnref = private unnamed_addr constant [12 x i8] c"econnrefused"
@.f_getline  = private unnamed_addr constant [8 x i8]  c"get_line"
@.s_eof      = private unnamed_addr constant [3 x i8]  c"eof"
@.f_trace    = private unnamed_addr constant [5 x i8]  c"trace"
@.f_tracep   = private unnamed_addr constant [13 x i8] c"trace_pattern"
@.f_md5     = private unnamed_addr constant [3 x i8] c"md5"
@.f_l2i     = private unnamed_addr constant [15 x i8] c"list_to_integer"
@.f_b2a     = private unnamed_addr constant [14 x i8] c"binary_to_atom"
@.f_b2ea    = private unnamed_addr constant [23 x i8] c"binary_to_existing_atom"
@.f_fkeys   = private unnamed_addr constant [9 x i8]  c"from_keys"
@.f_fwrite  = private unnamed_addr constant [6 x i8]  c"fwrite"
@.f_mciter  = private unnamed_addr constant [11 x i8] c"mc_iterator"
@.f_floor   = private unnamed_addr constant [5 x i8]  c"floor"
@.f_ceil    = private unnamed_addr constant [4 x i8]  c"ceil"
@.f_trunc   = private unnamed_addr constant [5 x i8]  c"trunc"
@.f_round   = private unnamed_addr constant [5 x i8]  c"round"
@.f_t2b     = private unnamed_addr constant [14 x i8] c"term_to_binary"
@.f_b2t     = private unnamed_addr constant [14 x i8] c"binary_to_term"
@.f_loadbin = private unnamed_addr constant [11 x i8] c"load_binary"
@.s_assoc   = private unnamed_addr constant [5 x i8] c"assoc"
@.s_keys    = private unnamed_addr constant [4 x i8] c"keys"
@.s_values  = private unnamed_addr constant [6 x i8] c"values"
@.f_allow   = private unnamed_addr constant [5 x i8] c"allow"

@.f_mon     = private unnamed_addr constant [7 x i8]  c"monitor"
@.f_demon   = private unnamed_addr constant [9 x i8]  c"demonitor"
@.f_link    = private unnamed_addr constant [4 x i8]  c"link"
@.f_unlink  = private unnamed_addr constant [6 x i8]  c"unlink"
@.f_splink  = private unnamed_addr constant [10 x i8] c"spawn_link"
@.f_spmon   = private unnamed_addr constant [13 x i8] c"spawn_monitor"
@.f_spopt   = private unnamed_addr constant [9 x i8]  c"spawn_opt"
@.f_alias   = private unnamed_addr constant [5 x i8]  c"alias"
@.f_unalias = private unnamed_addr constant [7 x i8]  c"unalias"
@.f_erase   = private unnamed_addr constant [5 x i8]  c"erase"
@.f_procs   = private unnamed_addr constant [9 x i8]  c"processes"
@.f_regd    = private unnamed_addr constant [10 x i8] c"registered"
@.f_pinfo   = private unnamed_addr constant [12 x i8] c"process_info"
@.f_glead   = private unnamed_addr constant [12 x i8] c"group_leader"
@.f_saft    = private unnamed_addr constant [10 x i8] c"send_after"
@.f_stmr    = private unnamed_addr constant [11 x i8] c"start_timer"
@.f_ctmr    = private unnamed_addr constant [12 x i8] c"cancel_timer"
@.f_node    = private unnamed_addr constant [4 x i8]  c"node"
@.f_nodes   = private unnamed_addr constant [5 x i8]  c"nodes"
@.f_isref   = private unnamed_addr constant [12 x i8] c"is_reference"
@.f_ismkey  = private unnamed_addr constant [10 x i8] c"is_map_key"
@.f_mget    = private unnamed_addr constant [7 x i8]  c"map_get"
@.f_l2ea    = private unnamed_addr constant [21 x i8] c"list_to_existing_atom"
@.f_modld   = private unnamed_addr constant [13 x i8] c"module_loaded"
@.f_mkfun   = private unnamed_addr constant [8 x i8]  c"make_fun"
@.f_gc      = private unnamed_addr constant [15 x i8] c"garbage_collect"
@.f_sublst  = private unnamed_addr constant [2 x i8]  c"--"
@.f_cmpterm = private unnamed_addr constant [8 x i8]  c"cmp_term"
@.f_mapnxt  = private unnamed_addr constant [8 x i8]  c"map_next"
@.f_isload  = private unnamed_addr constant [9 x i8]  c"is_loaded"
@.f_ensload = private unnamed_addr constant [13 x i8] c"ensure_loaded"
@.f_kmem    = private unnamed_addr constant [9 x i8]  c"keymember"
@.f_ksrch   = private unnamed_addr constant [9 x i8]  c"keysearch"
@.f_take    = private unnamed_addr constant [4 x i8]  c"take"
@.s_nonode  = private unnamed_addr constant [13 x i8] c"nonode@nohost"
@.s_none    = private unnamed_addr constant [4 x i8]  c"none"
@.s_flush   = private unnamed_addr constant [5 x i8]  c"flush"
@.s_file    = private unnamed_addr constant [4 x i8]  c"file"
@.s_preld   = private unnamed_addr constant [9 x i8]  c"preloaded"
@.s_module  = private unnamed_addr constant [6 x i8]  c"module"
@.s_nofile  = private unnamed_addr constant [6 x i8]  c"nofile"
@.s_dict    = private unnamed_addr constant [10 x i8] c"dictionary"
@.s_regnm   = private unnamed_addr constant [15 x i8] c"registered_name"
@.s_value   = private unnamed_addr constant [5 x i8]  c"value"

@.f_listen  = private unnamed_addr constant [6 x i8] c"listen"
@.f_accept  = private unnamed_addr constant [6 x i8] c"accept"
@.f_recv    = private unnamed_addr constant [4 x i8] c"recv"
@.f_close   = private unnamed_addr constant [5 x i8] c"close"
@.s_closed  = private unnamed_addr constant [6 x i8] c"closed"
@.s_nomatch = private unnamed_addr constant [7 x i8] c"nomatch"
@.s_global  = private unnamed_addr constant [6 x i8] c"global"

@.f_iol2b   = private unnamed_addr constant [16 x i8] c"iolist_to_binary"
@.f_iolsz   = private unnamed_addr constant [11 x i8] c"iolist_size"
@.f_i2b     = private unnamed_addr constant [17 x i8] c"integer_to_binary"
@.f_a2b     = private unnamed_addr constant [14 x i8] c"atom_to_binary"
@.f_b2i     = private unnamed_addr constant [17 x i8] c"binary_to_integer"
@.f_p2l     = private unnamed_addr constant [11 x i8] c"pid_to_list"
@.f_apply   = private unnamed_addr constant [5 x i8]  c"apply"
@.f_fexp    = private unnamed_addr constant [17 x i8] c"function_exported"
@.f_split   = private unnamed_addr constant [5 x i8]  c"split"
@.f_part    = private unnamed_addr constant [4 x i8]  c"part"
@.f_match   = private unnamed_addr constant [5 x i8]  c"match"
@.f_upd     = private unnamed_addr constant [6 x i8]  c"update"
@.f_remv    = private unnamed_addr constant [6 x i8]  c"remove"
@.f_kfind   = private unnamed_addr constant [7 x i8]  c"keyfind"

@.f_plus  = private unnamed_addr constant [1 x i8] c"+"
@.f_minus = private unnamed_addr constant [1 x i8] c"-"
@.f_mul   = private unnamed_addr constant [1 x i8] c"*"
@.f_fdiv  = private unnamed_addr constant [1 x i8] c"/"
@.f_div   = private unnamed_addr constant [3 x i8] c"div"
@.f_rem   = private unnamed_addr constant [3 x i8] c"rem"
@.f_band  = private unnamed_addr constant [4 x i8] c"band"
@.f_bor   = private unnamed_addr constant [3 x i8] c"bor"
@.f_bxor  = private unnamed_addr constant [4 x i8] c"bxor"
@.f_bnot  = private unnamed_addr constant [4 x i8] c"bnot"
@.f_bsl   = private unnamed_addr constant [3 x i8] c"bsl"
@.f_bsr   = private unnamed_addr constant [3 x i8] c"bsr"
@.f_abs   = private unnamed_addr constant [3 x i8] c"abs"
@.f_max   = private unnamed_addr constant [3 x i8] c"max"
@.f_min   = private unnamed_addr constant [3 x i8] c"min"
@.f_eq    = private unnamed_addr constant [2 x i8] c"=="
@.f_ne    = private unnamed_addr constant [2 x i8] c"/="
@.f_eeq   = private unnamed_addr constant [3 x i8] c"=:="
@.f_ene   = private unnamed_addr constant [3 x i8] c"=/="
@.f_lt    = private unnamed_addr constant [1 x i8] c"<"
@.f_le    = private unnamed_addr constant [2 x i8] c"=<"
@.f_gt    = private unnamed_addr constant [1 x i8] c">"
@.f_ge    = private unnamed_addr constant [2 x i8] c">="
@.f_and   = private unnamed_addr constant [3 x i8] c"and"
@.f_or    = private unnamed_addr constant [2 x i8] c"or"
@.f_xor   = private unnamed_addr constant [3 x i8] c"xor"
@.f_not   = private unnamed_addr constant [3 x i8] c"not"
@.f_hd    = private unnamed_addr constant [2 x i8] c"hd"
@.f_tl    = private unnamed_addr constant [2 x i8] c"tl"
@.f_len   = private unnamed_addr constant [6 x i8] c"length"
@.f_app   = private unnamed_addr constant [2 x i8] c"++"
@.f_elem  = private unnamed_addr constant [7 x i8] c"element"
@.f_setel = private unnamed_addr constant [10 x i8] c"setelement"
@.f_tsz   = private unnamed_addr constant [10 x i8] c"tuple_size"
@.f_mktup = private unnamed_addr constant [10 x i8] c"make_tuple"
@.f_l2t   = private unnamed_addr constant [13 x i8] c"list_to_tuple"
@.f_t2l   = private unnamed_addr constant [13 x i8] c"tuple_to_list"
@.f_appel = private unnamed_addr constant [14 x i8] c"append_element"
@.f_insel = private unnamed_addr constant [14 x i8] c"insert_element"
@.f_delel = private unnamed_addr constant [14 x i8] c"delete_element"
@.f_isrec = private unnamed_addr constant [9 x i8]  c"is_record"
@.f_bpart = private unnamed_addr constant [11 x i8] c"binary_part"
@.f_bsz   = private unnamed_addr constant [9 x i8] c"byte_size"
@.f_bitsz = private unnamed_addr constant [8 x i8] c"bit_size"
@.f_msz   = private unnamed_addr constant [8 x i8] c"map_size"
@.f_self  = private unnamed_addr constant [4 x i8] c"self"
@.f_spawn = private unnamed_addr constant [5 x i8] c"spawn"
@.f_send  = private unnamed_addr constant [4 x i8] c"send"
@.f_bang  = private unnamed_addr constant [1 x i8] c"!"
@.f_reg   = private unnamed_addr constant [8 x i8] c"register"
@.f_whr   = private unnamed_addr constant [7 x i8] c"whereis"
@.f_unreg = private unnamed_addr constant [10 x i8] c"unregister"
@.f_alive = private unnamed_addr constant [16 x i8] c"is_process_alive"
@.f_throw = private unnamed_addr constant [5 x i8] c"throw"
@.f_error = private unnamed_addr constant [5 x i8] c"error"
@.f_exit  = private unnamed_addr constant [4 x i8] c"exit"
@.f_raise = private unnamed_addr constant [5 x i8] c"raise"
@.f_mkref = private unnamed_addr constant [8 x i8] c"make_ref"
@.f_sysin = private unnamed_addr constant [11 x i8] c"system_info"
@.f_mtime = private unnamed_addr constant [14 x i8] c"monotonic_time"
@.u_msec  = private unnamed_addr constant [11 x i8] c"millisecond"
@.u_usec  = private unnamed_addr constant [11 x i8] c"microsecond"
@.u_sec   = private unnamed_addr constant [6 x i8]  c"second"
@.s_badmap = private unnamed_addr constant [6 x i8]  c"badmap"
@.s_badkey = private unnamed_addr constant [6 x i8]  c"badkey"
@.f_disp  = private unnamed_addr constant [7 x i8] c"display"
@.f_halt  = private unnamed_addr constant [4 x i8] c"halt"
@.f_isint = private unnamed_addr constant [10 x i8] c"is_integer"
@.f_isflt = private unnamed_addr constant [8 x i8] c"is_float"
@.f_isnum = private unnamed_addr constant [9 x i8] c"is_number"
@.f_isatm = private unnamed_addr constant [7 x i8] c"is_atom"
@.f_isboo = private unnamed_addr constant [10 x i8] c"is_boolean"
@.f_ispid = private unnamed_addr constant [6 x i8] c"is_pid"
@.f_islst = private unnamed_addr constant [7 x i8] c"is_list"
@.f_istup = private unnamed_addr constant [8 x i8] c"is_tuple"
@.f_ismap = private unnamed_addr constant [6 x i8] c"is_map"
@.f_isbin = private unnamed_addr constant [9 x i8] c"is_binary"
@.f_isfun = private unnamed_addr constant [11 x i8] c"is_function"
@.f_i2l   = private unnamed_addr constant [15 x i8] c"integer_to_list"
@.f_a2l   = private unnamed_addr constant [12 x i8] c"atom_to_list"
@.f_l2a   = private unnamed_addr constant [12 x i8] c"list_to_atom"
@.f_l2b   = private unnamed_addr constant [14 x i8] c"list_to_binary"
@.f_b2l   = private unnamed_addr constant [14 x i8] c"binary_to_list"
@.f_pflag = private unnamed_addr constant [12 x i8] c"process_flag"
@.f_gmi   = private unnamed_addr constant [15 x i8] c"get_module_info"

@.f_fmt   = private unnamed_addr constant [6 x i8] c"format"
@.f_nl    = private unnamed_addr constant [2 x i8] c"nl"

@.f_rev   = private unnamed_addr constant [7 x i8] c"reverse"
@.f_seq   = private unnamed_addr constant [3 x i8] c"seq"
@.f_nth   = private unnamed_addr constant [3 x i8] c"nth"
@.f_mem   = private unnamed_addr constant [6 x i8] c"member"
@.f_lapp  = private unnamed_addr constant [6 x i8] c"append"
@.f_sum   = private unnamed_addr constant [3 x i8] c"sum"
@.f_map   = private unnamed_addr constant [3 x i8] c"map"
@.f_foldl = private unnamed_addr constant [5 x i8] c"foldl"
@.f_filt  = private unnamed_addr constant [6 x i8] c"filter"
@.f_feach = private unnamed_addr constant [7 x i8] c"foreach"

@.f_new   = private unnamed_addr constant [3 x i8] c"new"
@.f_get   = private unnamed_addr constant [3 x i8] c"get"
@.f_put   = private unnamed_addr constant [3 x i8] c"put"
@.f_find  = private unnamed_addr constant [4 x i8] c"find"
@.f_iskey = private unnamed_addr constant [6 x i8] c"is_key"
@.f_keys  = private unnamed_addr constant [4 x i8] c"keys"
@.f_vals  = private unnamed_addr constant [6 x i8] c"values"
@.f_size  = private unnamed_addr constant [4 x i8] c"size"
@.f_flist = private unnamed_addr constant [9 x i8] c"from_list"
@.f_tlist = private unnamed_addr constant [7 x i8] c"to_list"
@.f_merge = private unnamed_addr constant [5 x i8] c"merge"

@.s_sched  = private unnamed_addr constant [10 x i8] c"schedulers"
@.s_schedo = private unnamed_addr constant [17 x i8] c"schedulers_online"
@.s_lproc  = private unnamed_addr constant [18 x i8] c"logical_processors"
@.s_numa   = private unnamed_addr constant [10 x i8] c"numa_nodes"
@.s_jit    = private unnamed_addr constant [3 x i8] c"jit"
@.s_otprel = private unnamed_addr constant [11 x i8] c"otp_release"
@.s_28     = private unnamed_addr constant [2 x i8] c"28"

; Helper: compare (ptr, len) with constant (cptr, clen) -> i1
define internal i1 @bif_is_int(i64 %t) {
entry:
  %m = and i64 %t, 15
  %sm = icmp eq i64 %m, 15
  br i1 %sm, label %yes, label %chk_box
chk_box:
  %pt = and i64 %t, 3
  %ib = icmp eq i64 %pt, 2
  br i1 %ib, label %chk_h, label %no
chk_h:
  %a = and i64 %t, -4
  %p = inttoptr i64 %a to ptr
  %h = load i64, ptr %p, align 8
  %st = and i64 %h, 63
  %pb = icmp eq i64 %st, 8
  %nb = icmp eq i64 %st, 12
  %ok = or i1 %pb, %nb
  ret i1 %ok
yes:
  ret i1 true
no:
  ret i1 false
}

define internal i1 @bif_is_finite(double %d) {
entry:
  %b = bitcast double %d to i64
  %e = and i64 %b, 9218868437227405312
  %inf = icmp eq i64 %e, 9218868437227405312
  %ok = xor i1 %inf, true
  ret i1 %ok
}

define internal i1 @streq(ptr %p, i64 %len, ptr %cp, i64 %clen) {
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

; Helper: raise exception on proc and return 0 (THE_NON_VALUE)
define internal i64 @bif_raise(ptr %proc, i64 %cls, i64 %reason) {
entry:
  %cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 %cls, ptr %cp, align 8
  store i64 %reason, ptr %rp, align 8
  ret i64 0
}

; Helper: print an Erlang char list (string) or binary
define internal void @print_iolist(i64 %term) {
entry:
  br label %loop
loop:
  %cur = phi i64 [ %term, %entry ], [ %tl, %cons_next ]
  %is_nil = icmp eq i64 %cur, 59
  br i1 %is_nil, label %done, label %chk_pt
chk_pt:
  %pt = and i64 %cur, 3
  %is_list = icmp eq i64 %pt, 1
  br i1 %is_list, label %do_cons, label %chk_bin
do_cons:
  %laddr = and i64 %cur, -4
  %lp = inttoptr i64 %laddr to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %h_im1 = and i64 %hd, 15
  %h_sm = icmp eq i64 %h_im1, 15
  br i1 %h_sm, label %emit_ch, label %rec_hd
emit_ch:
  %ch64 = ashr i64 %hd, 4
  %ch8 = trunc i64 %ch64 to i8
  call void @hal_putc(i8 %ch8)
  br label %cons_next
rec_hd:
  call void @print_iolist(i64 %hd)
  br label %cons_next
cons_next:
  br label %loop
chk_bin:
  %is_box = icmp eq i64 %pt, 2
  br i1 %is_box, label %do_bin, label %done
do_bin:
  %baddr = and i64 %cur, -4
  %bp = inttoptr i64 %baddr to ptr
  %hdr = load i64, ptr %bp, align 8
  %st = and i64 %hdr, 63
  %is_hb1 = icmp eq i64 %st, 32
  %is_hb2 = icmp eq i64 %st, 40
  %is_hb = or i1 %is_hb1, %is_hb2
  br i1 %is_hb, label %emit_bin, label %done
emit_bin:
  %bitsp = getelementptr i64, ptr %bp, i64 1
  %bits = load i64, ptr %bitsp, align 8
  %bytes = lshr i64 %bits, 3
  %bdata = call ptr @term_bin_data(i64 %cur)
  %w = call i64 @hal_write(ptr %bdata, i64 %bytes)
  br label %done
done:
  ret void
}

; Helper: io:format/2
define internal i64 @bif_io_format2(i64 %fmt, i64 %args) {
entry:
  %arg_cur = alloca i64, align 8
  store i64 %args, ptr %arg_cur, align 8
  br label %loop
loop:
  %cur = phi i64 [ %fmt, %entry ], [ %tl_next, %cont ]
  %pt = and i64 %cur, 3
  %is_l = icmp eq i64 %pt, 1
  br i1 %is_l, label %step, label %done
step:
  %laddr = and i64 %cur, -4
  %lp = inttoptr i64 %laddr to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %ch = ashr i64 %hd, 4
  %is_tilde = icmp eq i64 %ch, 126 ; '~'
  br i1 %is_tilde, label %spec_start, label %plain_ch
plain_ch:
  %c8 = trunc i64 %ch to i8
  call void @hal_putc(i8 %c8)
  br label %cont
spec_start:
  ; Skip optional width/precision digits until specifier letter
  br label %skip_mod
skip_mod:
  %scur = phi i64 [ %tl, %spec_start ], [ %stl, %skip_mod_cont ]
  %spt = and i64 %scur, 3
  %sis_l = icmp eq i64 %spt, 1
  br i1 %sis_l, label %read_spec, label %done
read_spec:
  %saddr = and i64 %scur, -4
  %sp = inttoptr i64 %saddr to ptr
  %shd = load i64, ptr %sp, align 8
  %stlp = getelementptr i64, ptr %sp, i64 1
  %stl = load i64, ptr %stlp, align 8
  %sch = ashr i64 %shd, 4
  ; Check if modifier: 0-9, '.', '-', '*'
  %ge0 = icmp sge i64 %sch, 48
  %le9 = icmp sle i64 %sch, 57
  %is_dig = and i1 %ge0, %le9
  %is_dot = icmp eq i64 %sch, 46
  %is_min = icmp eq i64 %sch, 45
  %is_mod1 = or i1 %is_dig, %is_dot
  %is_mod = or i1 %is_mod1, %is_min
  br i1 %is_mod, label %skip_mod_cont, label %handle_spec
skip_mod_cont:
  br label %skip_mod
handle_spec:
  %is_n = icmp eq i64 %sch, 110 ; 'n'
  br i1 %is_n, label %sp_nl, label %chk_tt
sp_nl:
  call void @hal_putc(i8 10)
  br label %cont
chk_tt:
  %is_tt = icmp eq i64 %sch, 126 ; '~'
  br i1 %is_tt, label %sp_tt, label %pop_arg
sp_tt:
  call void @hal_putc(i8 126)
  br label %cont
pop_arg:
  %ac = load i64, ptr %arg_cur, align 8
  %ac_pt = and i64 %ac, 3
  %ac_ok = icmp eq i64 %ac_pt, 1
  br i1 %ac_ok, label %do_pop, label %cont
do_pop:
  %aaddr = and i64 %ac, -4
  %ap = inttoptr i64 %aaddr to ptr
  %av = load i64, ptr %ap, align 8
  %atlp = getelementptr i64, ptr %ap, i64 1
  %atl = load i64, ptr %atlp, align 8
  store i64 %atl, ptr %arg_cur, align 8
  %is_s = icmp eq i64 %sch, 115 ; 's'
  br i1 %is_s, label %sp_s, label %sp_term
sp_s:
  %av_pt = and i64 %av, 3
  %av_is_imm = icmp eq i64 %av_pt, 3
  br i1 %av_is_imm, label %sp_term, label %sp_iolist
sp_iolist:
  call void @print_iolist(i64 %av)
  br label %cont
sp_term:
  call void @term_print(i64 %av)
  br label %cont
cont:
  %tl_next = phi i64 [ %tl, %plain_ch ], [ %stl, %sp_nl ], [ %stl, %sp_tt ], [ %stl, %pop_arg ], [ %stl, %sp_iolist ], [ %stl, %sp_term ]
  br label %loop
done:
  ret i64 139 ; 'ok'
}

; Helper: make 3-tuple {A, B, C}
define internal i64 @make_tuple3(ptr %proc, i64 %a, i64 %b, i64 %c) {
entry:
  %p = call ptr @heap_alloc(ptr %proc, i64 4)
  store i64 192, ptr %p, align 8 ; arity 3 -> 3<<6 = 192
  %p1 = getelementptr i64, ptr %p, i64 1
  %p2 = getelementptr i64, ptr %p, i64 2
  %p3 = getelementptr i64, ptr %p, i64 3
  store i64 %a, ptr %p1, align 8
  store i64 %b, ptr %p2, align 8
  store i64 %c, ptr %p3, align 8
  %pi = ptrtoint ptr %p to i64
  %t = or i64 %pi, 2
  ret i64 %t
}

; Alias table helpers (Ref -> Owner PID)
define internal void @alias_register(i64 %ref, i64 %pid) {
entry:
  br label %spin
spin:
  %lk = cmpxchg ptr @g_alias_lock, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %lk, 1
  br i1 %ok, label %loop, label %spin
loop:
  %i = phi i64 [ 0, %spin ], [ %i1, %cont ]
  %c = icmp slt i64 %i, 512
  br i1 %c, label %body, label %done
body:
  %rp = getelementptr [512 x i64], ptr @g_alias_refs, i64 0, i64 %i
  %rv = load i64, ptr %rp, align 8
  %empty = icmp eq i64 %rv, 0
  br i1 %empty, label %put, label %cont
put:
  store i64 %ref, ptr %rp, align 8
  %pp = getelementptr [512 x i64], ptr @g_alias_pids, i64 0, i64 %i
  store i64 %pid, ptr %pp, align 8
  br label %done
cont:
  %i1 = add i64 %i, 1
  br label %loop
done:
  store atomic i64 0, ptr @g_alias_lock release, align 8
  ret void
}

define internal i64 @alias_lookup(i64 %ref) {
entry:
  br label %spin
spin:
  %lk = cmpxchg ptr @g_alias_lock, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %lk, 1
  br i1 %ok, label %loop, label %spin
loop:
  %i = phi i64 [ 0, %spin ], [ %i1, %cont ]
  %c = icmp slt i64 %i, 512
  br i1 %c, label %body, label %miss
body:
  %rp = getelementptr [512 x i64], ptr @g_alias_refs, i64 0, i64 %i
  %rv = load i64, ptr %rp, align 8
  %eq = icmp eq i64 %rv, %ref
  br i1 %eq, label %hit, label %cont
hit:
  %pp = getelementptr [512 x i64], ptr @g_alias_pids, i64 0, i64 %i
  %pid = load i64, ptr %pp, align 8
  store atomic i64 0, ptr @g_alias_lock release, align 8
  ret i64 %pid
cont:
  %i1 = add i64 %i, 1
  br label %loop
miss:
  store atomic i64 0, ptr @g_alias_lock release, align 8
  ret i64 0
}

define internal void @alias_remove(i64 %ref) {
entry:
  br label %spin
spin:
  %lk = cmpxchg ptr @g_alias_lock, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %lk, 1
  br i1 %ok, label %loop, label %spin
loop:
  %i = phi i64 [ 0, %spin ], [ %i1, %cont ]
  %c = icmp slt i64 %i, 512
  br i1 %c, label %body, label %done
body:
  %rp = getelementptr [512 x i64], ptr @g_alias_refs, i64 0, i64 %i
  %rv = load i64, ptr %rp, align 8
  %eq = icmp eq i64 %rv, %ref
  br i1 %eq, label %clr, label %cont
clr:
  store i64 0, ptr %rp, align 8
  br label %done
cont:
  %i1 = add i64 %i, 1
  br label %loop
done:
  store atomic i64 0, ptr @g_alias_lock release, align 8
  ret void
}

; Exported send implementation supporting PID, registered atom, alias Ref, and {Name, Node}
define i64 @bif_send_impl(ptr %proc, i64 %dest, i64 %msg) {
entry:
  %im1 = and i64 %dest, 15
  %is_pid = icmp eq i64 %im1, 3
  br i1 %is_pid, label %send_pid, label %chk_atom
send_pid:
  %r1 = call i64 @proc_send(i64 %dest, i64 %msg)
  ret i64 %msg
chk_atom:
  %im2 = and i64 %dest, 63
  %is_atom = icmp eq i64 %im2, 11
  br i1 %is_atom, label %send_atom, label %chk_ref
send_atom:
  %apid = call i64 @proc_whereis(i64 %dest)
  %aok = icmp ne i64 %apid, 267
  br i1 %aok, label %send_apid, label %ret_msg
send_apid:
  %r2 = call i64 @proc_send(i64 %apid, i64 %msg)
  ret i64 %msg
chk_ref:
  %is_ref = icmp eq i64 %im2, 43
  br i1 %is_ref, label %send_ref, label %chk_tup
send_ref:
  %rpid = call i64 @alias_lookup(i64 %dest)
  %rok = icmp ne i64 %rpid, 0
  br i1 %rok, label %send_rpid, label %ret_msg
send_rpid:
  %r3 = call i64 @proc_send(i64 %rpid, i64 %msg)
  ret i64 %msg
chk_tup:
  %pt = and i64 %dest, 3
  %is_b = icmp eq i64 %pt, 2
  br i1 %is_b, label %send_tup, label %ret_msg
send_tup:
  %ta = and i64 %dest, -4
  %tp = inttoptr i64 %ta to ptr
  %t1p = getelementptr i64, ptr %tp, i64 1
  %t1 = load i64, ptr %t1p, align 8
  %tpid = call i64 @proc_whereis(i64 %t1)
  %tok = icmp ne i64 %tpid, 267
  br i1 %tok, label %send_tpid, label %ret_msg
send_tpid:
  %r4 = call i64 @proc_send(i64 %tpid, i64 %msg)
  ret i64 %msg
ret_msg:
  ret i64 %msg
}

; Returns 1 if (Mod, Fun, Arity) MUST dispatch to native BIF (bypassing OTP nif_error stubs)
define i64 @bif_is_native_override(i64 %mod_atom, i64 %fun_atom, i64 %arity) {
entry:
  %is_erl = icmp eq i64 %mod_atom, 1291
  br i1 %is_erl, label %ret1, label %chk_mod
chk_mod:
  %ml_s = alloca i64, align 8
  %mn = call ptr @atom_name(i64 %mod_atom, ptr %ml_s)
  %has_m = icmp ne ptr %mn, null
  br i1 %has_m, label %chk_m2, label %ret0
chk_m2:
  %ml = load i64, ptr %ml_s, align 8
  %m0 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_io, i64 2)
  %m1 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_ets, i64 3)
  %m2 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_pterm, i64 15)
  %m3 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_gentcp, i64 7)
  %m4 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_binary, i64 6)
  %m5 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_code, i64 4)
  %m6 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_ertsi, i64 13)
  %m7 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_logger, i64 6)
  %m8 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_file, i64 4)
  %m9 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_crypto, i64 6)
  %m10 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_base64, i64 6)
  %m11 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_init, i64 4)
  %m12 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_os, i64 2)
  %m13 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_zlib, i64 4)
  %m14 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_unicode, i64 7)
  %m15 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_math, i64 4)
  %m16 = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_app, i64 11)
  %o01 = or i1 %m0, %m1
  %o23 = or i1 %m2, %m3
  %o45 = or i1 %m4, %m5
  %o67 = or i1 %m6, %m7
  %o89 = or i1 %m8, %m9
  %o1011 = or i1 %m10, %m11
  %o1213 = or i1 %m12, %m13
  %o1415 = or i1 %m14, %m15
  %o1416 = or i1 %o1415, %m16
  %o1214 = or i1 %o1213, %o1416
  %o811 = or i1 %o89, %o1011
  %o813 = or i1 %o811, %o1214
  %o03 = or i1 %o01, %o23
  %o47 = or i1 %o45, %o67
  %o07 = or i1 %o03, %o47
  %is_full_nat = or i1 %o07, %o813
  br i1 %is_full_nat, label %ret1, label %chk_lists_maps

chk_lists_maps:
  %fl_s = alloca i64, align 8
  %fn = call ptr @atom_name(i64 %fun_atom, ptr %fl_s)
  %fl = load i64, ptr %fl_s, align 8
  %is_lst = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_lists, i64 5)
  br i1 %is_lst, label %chk_list_bifs, label %chk_maps_mod

chk_list_bifs:
  ; OTP lists C-BIFs: member/2, reverse/2, keyfind/3, keymember/3, keysearch/3
  %l0 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_mem, i64 6)
  %l1a = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_rev, i64 7)
  %l2 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_kfind, i64 7)
  %l3 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_kmem, i64 9)
  %l4 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_ksrch, i64 9)
  %lo1 = or i1 %l0, %l1a
  %lo2 = or i1 %l2, %l3
  %lo3 = or i1 %lo1, %lo2
  %lo4 = or i1 %lo3, %l4
  %lr = zext i1 %lo4 to i64
  ret i64 %lr

chk_maps_mod:
  %is_mp = call i1 @streq(ptr %mn, i64 %ml, ptr @.m_maps, i64 4)
  br i1 %is_mp, label %chk_map_bifs, label %ret0

chk_map_bifs:
  ; OTP maps C-BIFs: find/2, from_list/1, is_key/2, keys/1, merge/2, put/3, remove/2, take/2, update/3, values/1, get/2,3, new/0, size/1
  %p0 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_find, i64 4)
  %p1 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_flist, i64 9)
  %p2 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_iskey, i64 6)
  %p3 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_keys, i64 4)
  %p4 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_merge, i64 5)
  %p5 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_put, i64 3)
  %p6 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_remv, i64 6)
  %p7 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_take, i64 4)
  %p8 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_upd, i64 6)
  %p9 = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_vals, i64 6)
  %pa = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_get, i64 3)
  %pb = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_new, i64 3)
  %pc = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_size, i64 4)
  %pd = call i1 @streq(ptr %fn, i64 %fl, ptr @.f_fkeys, i64 9)
  %pbc = or i1 %pc, %pd
  %po1 = or i1 %p0, %p1
  %po2 = or i1 %p2, %p3
  %po3 = or i1 %p4, %p5
  %po4 = or i1 %p6, %p7
  %po5 = or i1 %p8, %p9
  %po6 = or i1 %pa, %pb
  %po7 = or i1 %po1, %po2
  %po8 = or i1 %po3, %po4
  %po9 = or i1 %po5, %po6
  %poa = or i1 %po7, %po8
  %pob = or i1 %po9, %pbc
  %poc = or i1 %poa, %pob
  %pr = zext i1 %poc to i64
  ret i64 %pr

ret1:
  ret i64 1
ret0:
  ret i64 0
}

; Helper: make 2-tuple {A, B}
define internal i64 @make_tuple2(ptr %proc, i64 %a, i64 %b) {
entry:
  %p = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %p, align 8 ; arity 2 -> 2<<6 = 128
  %p1 = getelementptr i64, ptr %p, i64 1
  %p2 = getelementptr i64, ptr %p, i64 2
  store i64 %a, ptr %p1, align 8
  store i64 %b, ptr %p2, align 8
  %pi = ptrtoint ptr %p to i64
  %t = or i64 %pi, 2
  ret i64 %t
}

; Helper: flatten iolist/binary into buf[pos..cap], updating *pos_ptr
define internal void @iolist_flatten(i64 %term, ptr %buf, ptr %pos_ptr, i64 %cap) {
entry:
  br label %loop
loop:
  %cur = phi i64 [ %term, %entry ], [ %tl, %cons_next ]
  %is_nil = icmp eq i64 %cur, 59
  br i1 %is_nil, label %done, label %chk_pt
chk_pt:
  %pt = and i64 %cur, 3
  %is_list = icmp eq i64 %pt, 1
  br i1 %is_list, label %do_cons, label %chk_bin
do_cons:
  %la = and i64 %cur, -4
  %lp = inttoptr i64 %la to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %hm = and i64 %hd, 15
  %hsm = icmp eq i64 %hm, 15
  br i1 %hsm, label %emit_b, label %rec_hd
emit_b:
  %pos0 = load i64, ptr %pos_ptr, align 8
  %fits = icmp slt i64 %pos0, %cap
  br i1 %fits, label %store_b, label %cons_next
store_b:
  %chv = ashr i64 %hd, 4
  %ch8 = trunc i64 %chv to i8
  %dp = getelementptr i8, ptr %buf, i64 %pos0
  store i8 %ch8, ptr %dp, align 1
  %pos1 = add i64 %pos0, 1
  store i64 %pos1, ptr %pos_ptr, align 8
  br label %cons_next
rec_hd:
  call void @iolist_flatten(i64 %hd, ptr %buf, ptr %pos_ptr, i64 %cap)
  br label %cons_next
cons_next:
  br label %loop
chk_bin:
  %is_box = icmp eq i64 %pt, 2
  br i1 %is_box, label %do_bin, label %done
do_bin:
  %ba = and i64 %cur, -4
  %bp = inttoptr i64 %ba to ptr
  %hdr = load i64, ptr %bp, align 8
  %st = and i64 %hdr, 63
  %is_hb1 = icmp eq i64 %st, 32
  %is_hb2 = icmp eq i64 %st, 40
  %is_hb = or i1 %is_hb1, %is_hb2
  br i1 %is_hb, label %copy_bin, label %done
copy_bin:
  %bsp = getelementptr i64, ptr %bp, i64 1
  %bits = load i64, ptr %bsp, align 8
  %blen = lshr i64 %bits, 3
  %bdata = call ptr @term_bin_data(i64 %cur)
  %bpos = load i64, ptr %pos_ptr, align 8
  %brem = sub i64 %cap, %bpos
  %blt = icmp slt i64 %blen, %brem
  %cpy = select i1 %blt, i64 %blen, i64 %brem
  %cpy_pos = icmp sgt i64 %cpy, 0
  br i1 %cpy_pos, label %do_cpy, label %done
do_cpy:
  %bdp = getelementptr i8, ptr %buf, i64 %bpos
  call void @xbeam_memcpy(ptr %bdp, ptr %bdata, i64 %cpy)
  %bpos1 = add i64 %bpos, %cpy
  store i64 %bpos1, ptr %pos_ptr, align 8
  br label %done
done:
  ret void
}

; Helper: format signed i64 into ASCII decimal buffer, returns byte length
define internal i64 @int_to_ascii(i64 %val, ptr %out) {
entry:
  %tmp = alloca [32 x i8], align 1
  %is_z = icmp eq i64 %val, 0
  br i1 %is_z, label %zero, label %chk_neg
zero:
  store i8 48, ptr %out, align 1
  ret i64 1
chk_neg:
  %is_neg = icmp slt i64 %val, 0
  %neg_v = sub i64 0, %val
  %v0 = select i1 %is_neg, i64 %neg_v, i64 %val
  br label %loop
loop:
  %v = phi i64 [ %v0, %chk_neg ], [ %q, %body ]
  %pos = phi i64 [ 31, %chk_neg ], [ %pos1, %body ]
  %nz = icmp ugt i64 %v, 0
  br i1 %nz, label %body, label %emit
body:
  %q = udiv i64 %v, 10
  %r = urem i64 %v, 10
  %c64 = add i64 %r, 48
  %c8 = trunc i64 %c64 to i8
  %tp = getelementptr [32 x i8], ptr %tmp, i64 0, i64 %pos
  store i8 %c8, ptr %tp, align 1
  %pos1 = sub i64 %pos, 1
  br label %loop
emit:
  %start = add i64 %pos, 1
  %dlen = sub i64 32, %start
  %sp = getelementptr [32 x i8], ptr %tmp, i64 0, i64 %start
  br i1 %is_neg, label %emit_neg, label %emit_pos
emit_neg:
  store i8 45, ptr %out, align 1
  %out1 = getelementptr i8, ptr %out, i64 1
  call void @xbeam_memcpy(ptr %out1, ptr %sp, i64 %dlen)
  %tot = add i64 %dlen, 1
  ret i64 %tot
emit_pos:
  call void @xbeam_memcpy(ptr %out, ptr %sp, i64 %dlen)
  ret i64 %dlen
}

; Helper: convert byte buffer [ptr, len] to Erlang char list
define internal i64 @bytes_to_charlist(ptr %proc, ptr %data, i64 %len) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %len, %entry ], [ %i1, %body ]
  %acc = phi i64 [ 59, %entry ], [ %acc1, %body ]
  %ok = icmp sgt i64 %i, 0
  br i1 %ok, label %body, label %done
body:
  %i1 = sub i64 %i, 1
  %cp = getelementptr i8, ptr %data, i64 %i1
  %ch = load i8, ptr %cp, align 1
  %v = zext i8 %ch to i64
  %sh = shl i64 %v, 4
  %t = or i64 %sh, 15
  %acc1 = call i64 @term_make_cons(ptr %proc, i64 %t, i64 %acc)
  br label %loop
done:
  ret i64 %acc
}

; Helper: find first occurrence of pat[0..plen) in hay[start..hlen) -> index or -1
define internal i64 @find_subseq(ptr %hay, i64 %hlen, i64 %start, ptr %pat, i64 %plen) {
entry:
  %p0 = icmp sle i64 %plen, 0
  br i1 %p0, label %ret_start, label %chk
ret_start:
  ret i64 %start
chk:
  %limit = sub i64 %hlen, %plen
  br label %loop
loop:
  %i = phi i64 [ %start, %chk ], [ %i1, %cont ]
  %ok = icmp sle i64 %i, %limit
  br i1 %ok, label %body, label %not_found
body:
  %hp = getelementptr i8, ptr %hay, i64 %i
  %mc = call i64 @xbeam_memcmp(ptr %hp, ptr %pat, i64 %plen)
  %eq = icmp eq i64 %mc, 0
  br i1 %eq, label %found, label %cont
found:
  ret i64 %i
cont:
  %i1 = add i64 %i, 1
  br label %loop
not_found:
  ret i64 -1
}

; Helper: reverse a proper list onto tail
define internal i64 @list_reverse2(ptr %proc, i64 %list, i64 %tail) {
entry:
  br label %loop
loop:
  %cur = phi i64 [ %list, %entry ], [ %tl, %body ]
  %acc = phi i64 [ %tail, %entry ], [ %acc_n, %body ]
  %pt = and i64 %cur, 3
  %is_l = icmp eq i64 %pt, 1
  br i1 %is_l, label %body, label %done
body:
  %laddr = and i64 %cur, -4
  %lp = inttoptr i64 %laddr to ptr
  %hd = load i64, ptr %lp, align 8
  %tlp = getelementptr i64, ptr %lp, i64 1
  %tl = load i64, ptr %tlp, align 8
  %acc_n = call i64 @term_make_cons(ptr %proc, i64 %hd, i64 %acc)
  br label %loop
done:
  ret i64 %acc
}

; =============================================================================
; Main BIF Dispatcher: @bif_dispatch(proc, mod_atom, fun_atom, arity)
; =============================================================================

define i64 @bif_dispatch(ptr %proc, i64 %mod_atom, i64 %fun_atom, i64 %arity) {
entry:
  %bd_nfnd = alloca i64, align 8
  store i64 0, ptr %bd_nfnd, align 8
  %bd_nres = call i64 @nif_dispatch(ptr %proc, i64 %mod_atom, i64 %fun_atom, i64 %arity, ptr %bd_nfnd)
  %bd_nfv = load i64, ptr %bd_nfnd, align 8
  %bd_isnif = icmp ne i64 %bd_nfv, 0
  br i1 %bd_isnif, label %ret_nif_res, label %bd_normal
ret_nif_res:
  ret i64 %bd_nres
bd_normal:
  %x0p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 0
  %x1p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 1
  %x2p = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 2
  %a0 = load i64, ptr %x0p, align 8
  %a1 = load i64, ptr %x1p, align 8
  %a2 = load i64, ptr %x2p, align 8

  %flen_slot = alloca i64, align 8
  %fname = call ptr @atom_name(i64 %fun_atom, ptr %flen_slot)
  %flen = load i64, ptr %flen_slot, align 8

  ; Fast check: erlang module (pre-interned atom 20 -> tagged 1291)
  %is_erl = icmp eq i64 %mod_atom, 1291
  br i1 %is_erl, label %mod_erlang, label %chk_other_mod

chk_other_mod:
  %mlen_slot = alloca i64, align 8
  %mname = call ptr @atom_name(i64 %mod_atom, ptr %mlen_slot)
  %mlen = load i64, ptr %mlen_slot, align 8
  %is_io = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_io, i64 2)
  br i1 %is_io, label %mod_io, label %chk_lists
chk_lists:
  %is_lists = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_lists, i64 5)
  br i1 %is_lists, label %mod_lists, label %chk_maps
chk_maps:
  %is_maps = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_maps, i64 4)
  br i1 %is_maps, label %mod_maps, label %chk_gentcp
chk_gentcp:
  %is_gtcp = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_gentcp, i64 7)
  br i1 %is_gtcp, label %mod_gentcp, label %chk_binary
chk_binary:
  %is_binm = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_binary, i64 6)
  br i1 %is_binm, label %mod_binary, label %chk_ets
chk_ets:
  %is_ets = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_ets, i64 3)
  br i1 %is_ets, label %mod_ets, label %chk_pterm
mod_ets:
  %ets_r = call i64 @ets_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %ets_r
chk_pterm:
  %is_pterm = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_pterm, i64 15)
  br i1 %is_pterm, label %mod_pterm, label %chk_ertsi
mod_pterm:
  %pt_r = call i64 @pterm_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %pt_r
chk_ertsi:
  %is_ertsi = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_ertsi, i64 13)
  br i1 %is_ertsi, label %mod_ertsi, label %chk_code
chk_code:
  %is_code = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_code, i64 4)
  br i1 %is_code, label %mod_code, label %chk_logger
chk_logger:
  %is_log = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_logger, i64 6)
  br i1 %is_log, label %mod_logger, label %chk_file
mod_logger:
  %is_alw = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_allow, i64 5)
  %log_r = select i1 %is_alw, i64 11, i64 139 ; allow/2 -> false, others -> ok
  ret i64 %log_r
chk_file:
  %is_file = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_file, i64 4)
  br i1 %is_file, label %mod_file, label %chk_crypto
mod_file:
  %fl_r = call i64 @file_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %fl_r
chk_crypto:
  %is_cry = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_crypto, i64 6)
  br i1 %is_cry, label %mod_crypto, label %chk_base64
mod_crypto:
  %cr_r = call i64 @crypto_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %cr_r
chk_base64:
  %is_b64 = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_base64, i64 6)
  br i1 %is_b64, label %mod_base64, label %chk_zlib
mod_base64:
  %b64_r = call i64 @base64_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %b64_r
chk_zlib:
  %is_zlib = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_zlib, i64 4)
  br i1 %is_zlib, label %mod_zlib, label %chk_init
mod_zlib:
  %zl_r = call i64 @zlib_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %zl_r
chk_init:
  %is_init = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_init, i64 4)
  br i1 %is_init, label %mod_init, label %chk_os
mod_init:
  %in_r = call i64 @init_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %in_r
chk_os:
  %is_os = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_os, i64 2)
  br i1 %is_os, label %mod_os, label %chk_unicode
mod_os:
  %os_r = call i64 @os_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %os_r
chk_unicode:
  %is_uni = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_unicode, i64 7)
  br i1 %is_uni, label %mod_unicode, label %chk_math
mod_unicode:
  %un_r = call i64 @unicode_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %un_r
chk_math:
  %is_mth = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_math, i64 4)
  br i1 %is_mth, label %mod_math, label %chk_app
mod_math:
  %mth_r = call i64 @math_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %mth_r
chk_app:
  %is_mapp = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_app, i64 11)
  br i1 %is_mapp, label %mod_app, label %chk_genudp
mod_app:
  %mapp_r = call i64 @application_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %mapp_r
chk_genudp:
  %is_mgudp = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_genudp, i64 7)
  br i1 %is_mgudp, label %mod_genudp, label %chk_atomics
mod_genudp:
  %mgudp_r = call i64 @gen_udp_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %mgudp_r
chk_atomics:
  %is_matm = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_atomics, i64 7)
  %is_mcnt = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_cntrs, i64 8)
  %is_mac  = or i1 %is_matm, %is_mcnt
  br i1 %is_mac, label %mod_atomics, label %chk_pfile
mod_atomics:
  %matm_r = call i64 @atomics_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %matm_r
chk_pfile:
  %is_mpf = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_pfile, i64 9)
  br i1 %is_mpf, label %mod_file, label %chk_purger
chk_purger:
  %is_mpurg = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_purger, i64 16)
  br i1 %is_mpurg, label %mod_purger, label %chk_peval
mod_purger:
  ; erts_code_purger:purge/1 -> {false, false}
  %pg_t = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %pg_t, align 8
  %pg_1 = getelementptr i64, ptr %pg_t, i64 1
  %pg_2 = getelementptr i64, ptr %pg_t, i64 2
  store i64 11, ptr %pg_1, align 8
  store i64 11, ptr %pg_2, align 8
  %pg_i = ptrtoint ptr %pg_t to i64
  %pg_r = or i64 %pg_i, 2
  ret i64 %pg_r
chk_peval:
  %is_mpe = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_peval, i64 9)
  br i1 %is_mpe, label %mod_peval, label %chk_inet
mod_peval:
  ret i64 1227 ; timeout
chk_inet:
  %is_minet = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_inet, i64 4)
  br i1 %is_minet, label %mod_inet, label %chk_re
mod_inet:
  %minet_r = call i64 @inet_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %minet_r
chk_re:
  %is_mre = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_re, i64 2)
  br i1 %is_mre, label %mod_re, label %chk_epl
mod_re:
  %mre_r = call i64 @re_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %mre_r
chk_epl:
  %is_mepl = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_epl, i64 15)
  br i1 %is_mepl, label %mod_epl, label %chk_pnet
mod_epl:
  %mepl_r = call i64 @erl_prim_loader_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %mepl_r
chk_pnet:
  %is_mpnet = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_pnet, i64 8)
  br i1 %is_mpnet, label %mod_pnet, label %chk_pinet
mod_pnet:
  %mpnet_r = call i64 @prim_net_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %mpnet_r
chk_pinet:
  %is_mpinet = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_pinet, i64 9)
  br i1 %is_mpinet, label %mod_genudp, label %chk_cmod
chk_cmod:
  %is_mcmod = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_cmod, i64 1)
  br i1 %is_mcmod, label %mod_cmod, label %chk_ptty
mod_cmod:
  ret i64 139 ; c:erlangrc/0 -> ok
chk_ptty:
  %is_mptty = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_ptty, i64 8)
  br i1 %is_mptty, label %mod_ptty, label %chk_udrv
mod_ptty:
  %mptty_r = call i64 @prim_tty_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %mptty_r
chk_udrv:
  %is_mudrv = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_udrv, i64 8)
  br i1 %is_mudrv, label %mod_udrv, label %chk_ddll
mod_udrv:
  %ud_pid = load i64, ptr %proc, align 8
  %ud_tup = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %ud_tup, align 8 ; 2-tuple
  %ud_p1 = getelementptr i64, ptr %ud_tup, i64 1
  %ud_p2 = getelementptr i64, ptr %ud_tup, i64 2
  store i64 139, ptr %ud_p1, align 8 ; ok
  store i64 %ud_pid, ptr %ud_p2, align 8
  %ud_ti = ptrtoint ptr %ud_tup to i64
  %ud_res = or i64 %ud_ti, 2
  ret i64 %ud_res
chk_ddll:
  %is_mddll = call i1 @streq(ptr %mname, i64 %mlen, ptr @.m_ddll, i64 8)
  br i1 %is_mddll, label %mod_ddll, label %undef_err
mod_ddll:
  %mddll_r = call i64 @erl_ddll_dispatch(ptr %proc, i64 %fun_atom, i64 %arity)
  ret i64 %mddll_r

undef_err:
  %ur = call i64 @bif_raise(ptr %proc, i64 203, i64 715) ; error:undef
  ret i64 %ur

; =============================================================================
; Module: erlang
; =============================================================================
mod_erlang:
  ; --- Arithmetic ---
  %is_plus = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_plus, i64 1)
  br i1 %is_plus, label %b_plus, label %c_minus
b_plus:
  %p_u = icmp eq i64 %arity, 1
  br i1 %p_u, label %b_plus1, label %b_plus2
b_plus1:
  %p1_num = call i64 @term_is_number(i64 %a0)
  %p1_ok  = icmp ne i64 %p1_num, 0
  br i1 %p1_ok, label %b_plus1_ok, label %badarith
b_plus1_ok:
  ret i64 %a0
b_plus2:
  %p0m = and i64 %a0, 15
  %p1m = and i64 %a1, 15
  %p0s = icmp eq i64 %p0m, 15
  %p1s = icmp eq i64 %p1m, 15
  %p_bs = and i1 %p0s, %p1s
  br i1 %p_bs, label %b_plus_sm, label %b_plus_flt
b_plus_sm:
  %pv0 = ashr i64 %a0, 4
  %pv1 = ashr i64 %a1, 4
  %pvs = add i64 %pv0, %pv1
  %psh = shl i64 %pvs, 4
  %pchk = ashr i64 %psh, 4
  %pfits = icmp eq i64 %pchk, %pvs
  br i1 %pfits, label %b_plus_sm_ok, label %b_plus_big
b_plus_sm_ok:
  %pr = or i64 %psh, 15
  ret i64 %pr
b_plus_big:
  %pbr = call i64 @bignum_add(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %pbr
b_plus_flt:
  %pi0 = call i1 @bif_is_int(i64 %a0)
  %pi1 = call i1 @bif_is_int(i64 %a1)
  %p_bi = and i1 %pi0, %pi1
  br i1 %p_bi, label %b_plus_big, label %b_plus_num
b_plus_num:
  %pn0 = call i64 @term_is_number(i64 %a0)
  %pn1 = call i64 @term_is_number(i64 %a1)
  %pn0_nz = icmp ne i64 %pn0, 0
  %pn1_nz = icmp ne i64 %pn1, 0
  %p_ok = and i1 %pn0_nz, %pn1_nz
  br i1 %p_ok, label %b_plus_fd, label %badarith
b_plus_fd:
  %pd0 = call double @term_to_double(i64 %a0)
  %pd1 = call double @term_to_double(i64 %a1)
  %pdr = fadd double %pd0, %pd1
  %pfin = call i1 @bif_is_finite(double %pdr)
  br i1 %pfin, label %b_plus_fok, label %badarith
b_plus_fok:
  %pft = call i64 @term_make_float(ptr %proc, double %pdr)
  ret i64 %pft

c_minus:
  %is_minus = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_minus, i64 1)
  br i1 %is_minus, label %b_minus, label %c_mul
b_minus:
  %m_u = icmp eq i64 %arity, 1
  br i1 %m_u, label %b_neg, label %b_sub2
b_neg:
  %nm = and i64 %a0, 15
  %ns = icmp eq i64 %nm, 15
  br i1 %ns, label %b_neg_sm, label %b_neg_flt
b_neg_sm:
  %nv = ashr i64 %a0, 4
  %nvr = sub i64 0, %nv
  %nsh = shl i64 %nvr, 4
  %nchk = ashr i64 %nsh, 4
  %nfits = icmp eq i64 %nchk, %nvr
  br i1 %nfits, label %b_neg_sm_ok, label %b_neg_big
b_neg_sm_ok:
  %nr = or i64 %nsh, 15
  ret i64 %nr
b_neg_big:
  %nbr = call i64 @bignum_neg(ptr %proc, i64 %a0)
  ret i64 %nbr
b_neg_flt:
  %ni0 = call i1 @bif_is_int(i64 %a0)
  br i1 %ni0, label %b_neg_big, label %b_neg_num
b_neg_num:
  %n_num = call i64 @term_is_number(i64 %a0)
  %n_ok  = icmp ne i64 %n_num, 0
  br i1 %n_ok, label %b_neg_fd, label %badarith
b_neg_fd:
  %nd = call double @term_to_double(i64 %a0)
  %ndr = fneg double %nd
  %nft = call i64 @term_make_float(ptr %proc, double %ndr)
  ret i64 %nft
b_sub2:
  %m0m = and i64 %a0, 15
  %m1m = and i64 %a1, 15
  %m0s = icmp eq i64 %m0m, 15
  %m1s = icmp eq i64 %m1m, 15
  %m_bs = and i1 %m0s, %m1s
  br i1 %m_bs, label %b_sub_sm, label %b_sub_flt
b_sub_sm:
  %mv0 = ashr i64 %a0, 4
  %mv1 = ashr i64 %a1, 4
  %mvs = sub i64 %mv0, %mv1
  %msh = shl i64 %mvs, 4
  %mchk = ashr i64 %msh, 4
  %mfits = icmp eq i64 %mchk, %mvs
  br i1 %mfits, label %b_sub_sm_ok, label %b_sub_big
b_sub_sm_ok:
  %mr = or i64 %msh, 15
  ret i64 %mr
b_sub_big:
  %mbr = call i64 @bignum_sub(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %mbr
b_sub_flt:
  %mi0 = call i1 @bif_is_int(i64 %a0)
  %mi1 = call i1 @bif_is_int(i64 %a1)
  %m_bi = and i1 %mi0, %mi1
  br i1 %m_bi, label %b_sub_big, label %b_sub_num
b_sub_num:
  %mn0 = call i64 @term_is_number(i64 %a0)
  %mn1 = call i64 @term_is_number(i64 %a1)
  %mn0_nz = icmp ne i64 %mn0, 0
  %mn1_nz = icmp ne i64 %mn1, 0
  %m_ok = and i1 %mn0_nz, %mn1_nz
  br i1 %m_ok, label %b_sub_fd, label %badarith
b_sub_fd:
  %md0 = call double @term_to_double(i64 %a0)
  %md1 = call double @term_to_double(i64 %a1)
  %mdr = fsub double %md0, %md1
  %mfin = call i1 @bif_is_finite(double %mdr)
  br i1 %mfin, label %b_sub_fok, label %badarith
b_sub_fok:
  %mft = call i64 @term_make_float(ptr %proc, double %mdr)
  ret i64 %mft

c_mul:
  %is_mul = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mul, i64 1)
  br i1 %is_mul, label %b_mul, label %c_fdiv
b_mul:
  %u0m = and i64 %a0, 15
  %u1m = and i64 %a1, 15
  %u0s = icmp eq i64 %u0m, 15
  %u1s = icmp eq i64 %u1m, 15
  %u_bs = and i1 %u0s, %u1s
  br i1 %u_bs, label %b_mul_sm, label %b_mul_flt
b_mul_sm:
  %uv0 = ashr i64 %a0, 4
  %uv1 = ashr i64 %a1, 4
  %uw0 = sext i64 %uv0 to i128
  %uw1 = sext i64 %uv1 to i128
  %uwp = mul i128 %uw0, %uw1
  %u_ge = icmp sge i128 %uwp, -576460752303423488
  %u_le = icmp sle i128 %uwp, 576460752303423487
  %ufits = and i1 %u_ge, %u_le
  br i1 %ufits, label %b_mul_sm_ok, label %b_mul_big
b_mul_sm_ok:
  %uvs = trunc i128 %uwp to i64
  %ush = shl i64 %uvs, 4
  %ur2 = or i64 %ush, 15
  ret i64 %ur2
b_mul_big:
  %ubr = call i64 @bignum_mul(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %ubr
b_mul_flt:
  %ui0 = call i1 @bif_is_int(i64 %a0)
  %ui1 = call i1 @bif_is_int(i64 %a1)
  %u_bi = and i1 %ui0, %ui1
  br i1 %u_bi, label %b_mul_big, label %b_mul_num
b_mul_num:
  %un0 = call i64 @term_is_number(i64 %a0)
  %un1 = call i64 @term_is_number(i64 %a1)
  %un0_nz = icmp ne i64 %un0, 0
  %un1_nz = icmp ne i64 %un1, 0
  %u_ok = and i1 %un0_nz, %un1_nz
  br i1 %u_ok, label %b_mul_fd, label %badarith
b_mul_fd:
  %ud0 = call double @term_to_double(i64 %a0)
  %ud1 = call double @term_to_double(i64 %a1)
  %udr = fmul double %ud0, %ud1
  %ufin = call i1 @bif_is_finite(double %udr)
  br i1 %ufin, label %b_mul_fok, label %badarith
b_mul_fok:
  %uft = call i64 @term_make_float(ptr %proc, double %udr)
  ret i64 %uft

c_fdiv:
  %is_fdiv = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_fdiv, i64 1)
  br i1 %is_fdiv, label %b_fdiv, label %c_div
b_fdiv:
  %fn0 = call i64 @term_is_number(i64 %a0)
  %fn1 = call i64 @term_is_number(i64 %a1)
  %fn0_nz = icmp ne i64 %fn0, 0
  %fn1_nz = icmp ne i64 %fn1, 0
  %f_ok = and i1 %fn0_nz, %fn1_nz
  br i1 %f_ok, label %b_fdiv_num, label %badarith
b_fdiv_num:
  %fd0 = call double @term_to_double(i64 %a0)
  %fd1 = call double @term_to_double(i64 %a1)
  %fd_z = fcmp oeq double %fd1, 0.0
  br i1 %fd_z, label %badarith, label %b_fdiv_ok
b_fdiv_ok:
  %fdr = fdiv double %fd0, %fd1
  %ffin = call i1 @bif_is_finite(double %fdr)
  br i1 %ffin, label %b_fdiv_fok, label %badarith
b_fdiv_fok:
  %fdt = call i64 @term_make_float(ptr %proc, double %fdr)
  ret i64 %fdt

c_div:
  %is_div = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_div, i64 3)
  br i1 %is_div, label %b_div, label %c_rem
b_div:
  %d0_t = and i64 %a0, 15
  %d1_t = and i64 %a1, 15
  %d0_s = icmp eq i64 %d0_t, 15
  %d1_s = icmp eq i64 %d1_t, 15
  %d_bs = and i1 %d0_s, %d1_s
  br i1 %d_bs, label %b_div_chk, label %b_div_big_chk
b_div_big_chk:
  %di0 = call i1 @bif_is_int(i64 %a0)
  %di1 = call i1 @bif_is_int(i64 %a1)
  %d_bi = and i1 %di0, %di1
  br i1 %d_bi, label %b_div_big, label %badarith
b_div_big:
  %dbr = call i64 @bignum_div(ptr %proc, i64 %a0, i64 %a1)
  %db_ok = icmp ne i64 %dbr, 0
  br i1 %db_ok, label %b_div_big_ret, label %badarith
b_div_big_ret:
  ret i64 %dbr
b_div_chk:
  %dv0 = ashr i64 %a0, 4
  %dv1 = ashr i64 %a1, 4
  %dv_z = icmp eq i64 %dv1, 0
  br i1 %dv_z, label %badarith, label %b_div_ok
b_div_ok:
  %dvr = sdiv i64 %dv0, %dv1
  %dsh = shl i64 %dvr, 4
  %dchk = ashr i64 %dsh, 4
  %dfits = icmp eq i64 %dchk, %dvr
  br i1 %dfits, label %b_div_sm_ret, label %b_div_big
b_div_sm_ret:
  %dr = or i64 %dsh, 15
  ret i64 %dr

c_rem:
  %is_rem = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_rem, i64 3)
  br i1 %is_rem, label %b_rem, label %c_band
b_rem:
  %r0_t = and i64 %a0, 15
  %r1_t = and i64 %a1, 15
  %r0_s = icmp eq i64 %r0_t, 15
  %r1_s = icmp eq i64 %r1_t, 15
  %r_bs = and i1 %r0_s, %r1_s
  br i1 %r_bs, label %b_rem_chk, label %b_rem_big_chk
b_rem_big_chk:
  %ri0 = call i1 @bif_is_int(i64 %a0)
  %ri1 = call i1 @bif_is_int(i64 %a1)
  %r_bi = and i1 %ri0, %ri1
  br i1 %r_bi, label %b_rem_big, label %badarith
b_rem_big:
  %rbr = call i64 @bignum_rem(ptr %proc, i64 %a0, i64 %a1)
  %rb_ok = icmp ne i64 %rbr, 0
  br i1 %rb_ok, label %b_rem_big_ret, label %badarith
b_rem_big_ret:
  ret i64 %rbr
b_rem_chk:
  %rv0 = ashr i64 %a0, 4
  %rv1 = ashr i64 %a1, 4
  %rv_z = icmp eq i64 %rv1, 0
  br i1 %rv_z, label %badarith, label %b_rem_ok
b_rem_ok:
  %rvr = srem i64 %rv0, %rv1
  %rsh = shl i64 %rvr, 4
  %rr = or i64 %rsh, 15
  ret i64 %rr

c_band:
  %is_band = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_band, i64 4)
  br i1 %is_band, label %b_band, label %c_bor
b_band:
  %ba_t0 = and i64 %a0, 15
  %ba_t1 = and i64 %a1, 15
  %ba_ok0 = icmp eq i64 %ba_t0, 15
  %ba_ok1 = icmp eq i64 %ba_t1, 15
  %ba_ok  = and i1 %ba_ok0, %ba_ok1
  br i1 %ba_ok, label %b_band_ok, label %b_band_big_chk
b_band_big_chk:
  %bai0 = call i1 @bif_is_int(i64 %a0)
  %bai1 = call i1 @bif_is_int(i64 %a1)
  %ba_bi = and i1 %bai0, %bai1
  br i1 %ba_bi, label %b_band_big, label %badarith
b_band_big:
  %babr = call i64 @bignum_band(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %babr
b_band_ok:
  %ba = and i64 %a0, %a1
  ret i64 %ba

c_bor:
  %is_bor = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_bor, i64 3)
  br i1 %is_bor, label %b_bor, label %c_bxor
b_bor:
  %bo_t0 = and i64 %a0, 15
  %bo_t1 = and i64 %a1, 15
  %bo_ok0 = icmp eq i64 %bo_t0, 15
  %bo_ok1 = icmp eq i64 %bo_t1, 15
  %bo_ok  = and i1 %bo_ok0, %bo_ok1
  br i1 %bo_ok, label %b_bor_ok, label %b_bor_big_chk
b_bor_big_chk:
  %boi0 = call i1 @bif_is_int(i64 %a0)
  %boi1 = call i1 @bif_is_int(i64 %a1)
  %bo_bi = and i1 %boi0, %boi1
  br i1 %bo_bi, label %b_bor_big, label %badarith
b_bor_big:
  %bobr = call i64 @bignum_bor(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %bobr
b_bor_ok:
  %bo = or i64 %a0, %a1
  ret i64 %bo

c_bxor:
  %is_bxor = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_bxor, i64 4)
  br i1 %is_bxor, label %b_bxor, label %c_bnot
b_bxor:
  %bx_t0 = and i64 %a0, 15
  %bx_t1 = and i64 %a1, 15
  %bx_ok0 = icmp eq i64 %bx_t0, 15
  %bx_ok1 = icmp eq i64 %bx_t1, 15
  %bx_ok  = and i1 %bx_ok0, %bx_ok1
  br i1 %bx_ok, label %b_bxor_ok, label %b_bxor_big_chk
b_bxor_big_chk:
  %bxi0 = call i1 @bif_is_int(i64 %a0)
  %bxi1 = call i1 @bif_is_int(i64 %a1)
  %bx_bi = and i1 %bxi0, %bxi1
  br i1 %bx_bi, label %b_bxor_big, label %badarith
b_bxor_big:
  %bxbr = call i64 @bignum_bxor(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %bxbr
b_bxor_ok:
  %bx0 = ashr i64 %a0, 4
  %bx1 = ashr i64 %a1, 4
  %bxr = xor i64 %bx0, %bx1
  %bxsh = shl i64 %bxr, 4
  %bx_t = or i64 %bxsh, 15
  ret i64 %bx_t

c_bnot:
  %is_bnot = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_bnot, i64 4)
  br i1 %is_bnot, label %b_bnot, label %c_bsl
b_bnot:
  %bn_t0 = and i64 %a0, 15
  %bn_ok = icmp eq i64 %bn_t0, 15
  br i1 %bn_ok, label %b_bnot_ok, label %b_bnot_big_chk
b_bnot_big_chk:
  %bni0 = call i1 @bif_is_int(i64 %a0)
  br i1 %bni0, label %b_bnot_big, label %badarith
b_bnot_big:
  %bnbr = call i64 @bignum_bnot(ptr %proc, i64 %a0)
  ret i64 %bnbr
b_bnot_ok:
  %bn0 = ashr i64 %a0, 4
  %bnr = xor i64 %bn0, -1
  %bnsh = shl i64 %bnr, 4
  %bn_t = or i64 %bnsh, 15
  ret i64 %bn_t

c_bsl:
  %is_bsl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_bsl, i64 3)
  br i1 %is_bsl, label %b_bsl, label %c_bsr
b_bsl:
  %sl_i0 = call i1 @bif_is_int(i64 %a0)
  %sl_t1 = and i64 %a1, 15
  %sl_ok1 = icmp eq i64 %sl_t1, 15
  %sl_ok  = and i1 %sl_i0, %sl_ok1
  br i1 %sl_ok, label %b_bsl_ok, label %badarith
b_bsl_ok:
  %sl1 = ashr i64 %a1, 4
  %sl_r = call i64 @bignum_bsl(ptr %proc, i64 %a0, i64 %sl1)
  ret i64 %sl_r

c_bsr:
  %is_bsr = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_bsr, i64 3)
  br i1 %is_bsr, label %b_bsr, label %c_abs
b_bsr:
  %sr_i0 = call i1 @bif_is_int(i64 %a0)
  %sr_t1 = and i64 %a1, 15
  %sr_ok1 = icmp eq i64 %sr_t1, 15
  %sr_ok  = and i1 %sr_i0, %sr_ok1
  br i1 %sr_ok, label %b_bsr_ok, label %badarith
b_bsr_ok:
  %sr1 = ashr i64 %a1, 4
  %sr_r = call i64 @bignum_bsr(ptr %proc, i64 %a0, i64 %sr1)
  ret i64 %sr_r

c_abs:
  %is_abs = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_abs, i64 3)
  br i1 %is_abs, label %b_abs, label %c_max
b_abs:
  %ab_i = call i1 @bif_is_int(i64 %a0)
  br i1 %ab_i, label %b_abs_int, label %b_abs_flt
b_abs_int:
  %ab_ires = call i64 @bignum_abs(ptr %proc, i64 %a0)
  ret i64 %ab_ires
b_abs_flt:
  %ab_isn = call i64 @term_is_number(i64 %a0)
  %ab_ok = icmp ne i64 %ab_isn, 0
  br i1 %ab_ok, label %b_abs_fd, label %badarg
b_abs_fd:
  %ab_d = call double @term_to_double(i64 %a0)
  %ab_dn = fcmp olt double %ab_d, 0.0
  %ab_dp = fneg double %ab_d
  %ab_dr = select i1 %ab_dn, double %ab_dp, double %ab_d
  %ab_ft = call i64 @term_make_float(ptr %proc, double %ab_dr)
  ret i64 %ab_ft

c_max:
  %is_max = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_max, i64 3)
  br i1 %is_max, label %b_max, label %c_min
b_max:
  %mxc = call i64 @term_compare(i64 %a0, i64 %a1)
  %mx_ge = icmp sge i64 %mxc, 0
  %mx_r = select i1 %mx_ge, i64 %a0, i64 %a1
  ret i64 %mx_r

c_min:
  %is_min = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_min, i64 3)
  br i1 %is_min, label %b_min, label %c_cmp
b_min:
  %mnc = call i64 @term_compare(i64 %a0, i64 %a1)
  %mn_le = icmp sle i64 %mnc, 0
  %mn_r = select i1 %mn_le, i64 %a0, i64 %a1
  ret i64 %mn_r

; --- Comparisons & Logic ---
c_cmp:
  %is_eq = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_eq, i64 2)
  br i1 %is_eq, label %b_eq, label %c_ne
b_eq:
  %eqc = call i64 @term_compare(i64 %a0, i64 %a1)
  %eq_b = icmp eq i64 %eqc, 0
  %eq_r = select i1 %eq_b, i64 75, i64 11
  ret i64 %eq_r

c_ne:
  %is_ne = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ne, i64 2)
  br i1 %is_ne, label %b_ne, label %c_eeq
b_ne:
  %nec = call i64 @term_compare(i64 %a0, i64 %a1)
  %ne_b = icmp ne i64 %nec, 0
  %ne_r = select i1 %ne_b, i64 75, i64 11
  ret i64 %ne_r

c_eeq:
  %is_eeq = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_eeq, i64 3)
  br i1 %is_eeq, label %b_eeq, label %c_ene
b_eeq:
  %eeqc = call i64 @term_eq_exact(i64 %a0, i64 %a1)
  %eeq_b = icmp ne i64 %eeqc, 0
  %eeq_r = select i1 %eeq_b, i64 75, i64 11
  ret i64 %eeq_r

c_ene:
  %is_ene = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ene, i64 3)
  br i1 %is_ene, label %b_ene, label %c_lt
b_ene:
  %enec = call i64 @term_eq_exact(i64 %a0, i64 %a1)
  %ene_b = icmp eq i64 %enec, 0
  %ene_r = select i1 %ene_b, i64 75, i64 11
  ret i64 %ene_r

c_lt:
  %is_lt = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_lt, i64 1)
  br i1 %is_lt, label %b_lt, label %c_le
b_lt:
  %ltc = call i64 @term_compare(i64 %a0, i64 %a1)
  %lt_b = icmp slt i64 %ltc, 0
  %lt_r = select i1 %lt_b, i64 75, i64 11
  ret i64 %lt_r

c_le:
  %is_le = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_le, i64 2)
  br i1 %is_le, label %b_le, label %c_gt
b_le:
  %lec = call i64 @term_compare(i64 %a0, i64 %a1)
  %le_b = icmp sle i64 %lec, 0
  %le_r = select i1 %le_b, i64 75, i64 11
  ret i64 %le_r

c_gt:
  %is_gt = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_gt, i64 1)
  br i1 %is_gt, label %b_gt, label %c_ge
b_gt:
  %gtc = call i64 @term_compare(i64 %a0, i64 %a1)
  %gt_b = icmp sgt i64 %gtc, 0
  %gt_r = select i1 %gt_b, i64 75, i64 11
  ret i64 %gt_r

c_ge:
  %is_ge = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ge, i64 2)
  br i1 %is_ge, label %b_ge, label %c_and
b_ge:
  %gec = call i64 @term_compare(i64 %a0, i64 %a1)
  %ge_b = icmp sge i64 %gec, 0
  %ge_r = select i1 %ge_b, i64 75, i64 11
  ret i64 %ge_r

c_and:
  %is_and = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_and, i64 3)
  br i1 %is_and, label %b_and, label %c_or
b_and:
  %a0_t = icmp eq i64 %a0, 75
  %a0_f = icmp eq i64 %a0, 11
  %a0_b = or i1 %a0_t, %a0_f
  %a1_t = icmp eq i64 %a1, 75
  %a1_f = icmp eq i64 %a1, 11
  %a1_b = or i1 %a1_t, %a1_f
  %and_vb = and i1 %a0_b, %a1_b
  br i1 %and_vb, label %b_and_ok, label %badarg
b_and_ok:
  %and_ok = and i1 %a0_t, %a1_t
  %and_r = select i1 %and_ok, i64 75, i64 11
  ret i64 %and_r

c_or:
  %is_or = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_or, i64 2)
  br i1 %is_or, label %b_or, label %c_xor
b_or:
  %o0_t = icmp eq i64 %a0, 75
  %o0_f = icmp eq i64 %a0, 11
  %o0_b = or i1 %o0_t, %o0_f
  %o1_t = icmp eq i64 %a1, 75
  %o1_f = icmp eq i64 %a1, 11
  %o1_b = or i1 %o1_t, %o1_f
  %or_vb = and i1 %o0_b, %o1_b
  br i1 %or_vb, label %b_or_ok, label %badarg
b_or_ok:
  %or_ok = or i1 %o0_t, %o1_t
  %or_r = select i1 %or_ok, i64 75, i64 11
  ret i64 %or_r

c_xor:
  %is_xor = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_xor, i64 3)
  br i1 %is_xor, label %b_xor, label %c_not
b_xor:
  %x0_t = icmp eq i64 %a0, 75
  %x0_f = icmp eq i64 %a0, 11
  %x0_b = or i1 %x0_t, %x0_f
  %x1_t = icmp eq i64 %a1, 75
  %x1_f = icmp eq i64 %a1, 11
  %x1_b = or i1 %x1_t, %x1_f
  %xor_vb = and i1 %x0_b, %x1_b
  br i1 %xor_vb, label %b_xor_ok, label %badarg
b_xor_ok:
  %xor_ok = icmp ne i64 %a0, %a1
  %xor_r = select i1 %xor_ok, i64 75, i64 11
  ret i64 %xor_r

c_not:
  %is_not = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_not, i64 3)
  br i1 %is_not, label %b_not, label %c_hd
b_not:
  %n0_t = icmp eq i64 %a0, 75
  %n0_f = icmp eq i64 %a0, 11
  %n0_b = or i1 %n0_t, %n0_f
  br i1 %n0_b, label %b_not_ok, label %badarg
b_not_ok:
  %not_r = select i1 %n0_f, i64 75, i64 11
  ret i64 %not_r

; --- Lists, Tuples, Binaries, Maps ---
c_hd:
  %is_hd = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_hd, i64 2)
  br i1 %is_hd, label %b_hd, label %c_tl
b_hd:
  %hd_pt = and i64 %a0, 3
  %hd_ok = icmp eq i64 %hd_pt, 1
  br i1 %hd_ok, label %b_hd_ok, label %badarg
b_hd_ok:
  %hd_a = and i64 %a0, -4
  %hd_p = inttoptr i64 %hd_a to ptr
  %hd_v = load i64, ptr %hd_p, align 8
  ret i64 %hd_v

c_tl:
  %is_tl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_tl, i64 2)
  br i1 %is_tl, label %b_tl, label %c_len
b_tl:
  %tl_pt = and i64 %a0, 3
  %tl_ok = icmp eq i64 %tl_pt, 1
  br i1 %tl_ok, label %b_tl_ok, label %badarg
b_tl_ok:
  %tl_a = and i64 %a0, -4
  %tl_p = inttoptr i64 %tl_a to ptr
  %tl_p1 = getelementptr i64, ptr %tl_p, i64 1
  %tl_v = load i64, ptr %tl_p1, align 8
  ret i64 %tl_v

c_len:
  %is_len = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_len, i64 6)
  br i1 %is_len, label %b_len, label %c_app
b_len:
  br label %len_loop
len_loop:
  %lc = phi i64 [ %a0, %b_len ], [ %ltl, %len_step ]
  %ln = phi i64 [ 0, %b_len ], [ %ln1, %len_step ]
  %l_nil = icmp eq i64 %lc, 59
  br i1 %l_nil, label %len_done, label %len_chk
len_chk:
  %l_pt = and i64 %lc, 3
  %l_is_c = icmp eq i64 %l_pt, 1
  br i1 %l_is_c, label %len_step, label %badarg
len_step:
  %la = and i64 %lc, -4
  %lp = inttoptr i64 %la to ptr
  %ltlp = getelementptr i64, ptr %lp, i64 1
  %ltl = load i64, ptr %ltlp, align 8
  %ln1 = add i64 %ln, 1
  br label %len_loop
len_done:
  %ln_sh = shl i64 %ln, 4
  %ln_t = or i64 %ln_sh, 15
  ret i64 %ln_t

c_app:
  %is_app = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_app, i64 2)
  br i1 %is_app, label %b_app, label %c_elem
b_app:
  %rev1 = call i64 @list_reverse2(ptr %proc, i64 %a0, i64 59)
  %app_r = call i64 @list_reverse2(ptr %proc, i64 %rev1, i64 %a1)
  ret i64 %app_r

c_elem:
  %is_elem = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_elem, i64 7)
  br i1 %is_elem, label %b_elem, label %c_setel
b_elem:
  %e_it = and i64 %a0, 15
  %e_iok = icmp eq i64 %e_it, 15
  %e_pt = and i64 %a1, 3
  %e_bok = icmp eq i64 %e_pt, 2
  %e_pre = and i1 %e_iok, %e_bok
  br i1 %e_pre, label %b_elem_chk, label %badarg
b_elem_chk:
  %e_idx = ashr i64 %a0, 4
  %e_addr = and i64 %a1, -4
  %e_p = inttoptr i64 %e_addr to ptr
  %e_hdr = load i64, ptr %e_p, align 8
  %e_sub = and i64 %e_hdr, 63
  %e_ist = icmp eq i64 %e_sub, 0
  %e_ar = lshr i64 %e_hdr, 6
  %e_ok1 = icmp sge i64 %e_idx, 1
  %e_ok2 = icmp sle i64 %e_idx, %e_ar
  %e_ok12 = and i1 %e_ok1, %e_ok2
  %e_ok = and i1 %e_ist, %e_ok12
  br i1 %e_ok, label %b_elem_ok, label %badarg
b_elem_ok:
  %e_vp = getelementptr i64, ptr %e_p, i64 %e_idx
  %e_v = load i64, ptr %e_vp, align 8
  ret i64 %e_v

c_setel:
  %is_setel = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_setel, i64 10)
  br i1 %is_setel, label %b_setel, label %c_tsz
b_setel:
  %se_it = and i64 %a0, 15
  %se_iok = icmp eq i64 %se_it, 15
  %se_pt = and i64 %a1, 3
  %se_bok = icmp eq i64 %se_pt, 2
  %se_pre = and i1 %se_iok, %se_bok
  br i1 %se_pre, label %b_setel_chk, label %badarg
b_setel_chk:
  %se_idx = ashr i64 %a0, 4
  %se_addr = and i64 %a1, -4
  %se_p = inttoptr i64 %se_addr to ptr
  %se_hdr = load i64, ptr %se_p, align 8
  %se_sub = and i64 %se_hdr, 63
  %se_ist = icmp eq i64 %se_sub, 0
  %se_ar = lshr i64 %se_hdr, 6
  %se_ok1 = icmp sge i64 %se_idx, 1
  %se_ok2 = icmp sle i64 %se_idx, %se_ar
  %se_ok12 = and i1 %se_ok1, %se_ok2
  %se_ok = and i1 %se_ist, %se_ok12
  br i1 %se_ok, label %b_setel_ok, label %badarg
b_setel_ok:
  %se_words = add i64 %se_ar, 1
  %se_new = call ptr @heap_alloc(ptr %proc, i64 %se_words)
  %se_bytes = shl i64 %se_words, 3
  call void @xbeam_memcpy(ptr %se_new, ptr %se_p, i64 %se_bytes)
  %se_vp = getelementptr i64, ptr %se_new, i64 %se_idx
  store i64 %a2, ptr %se_vp, align 8
  %se_i = ptrtoint ptr %se_new to i64
  %se_t = or i64 %se_i, 2
  ret i64 %se_t

c_tsz:
  %is_tsz = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_tsz, i64 10)
  br i1 %is_tsz, label %b_tsz, label %c_mktup
b_tsz:
  %ts_pt = and i64 %a0, 3
  %ts_bok = icmp eq i64 %ts_pt, 2
  br i1 %ts_bok, label %b_tsz_chk, label %badarg
b_tsz_chk:
  %ts_a = and i64 %a0, -4
  %ts_p = inttoptr i64 %ts_a to ptr
  %ts_h = load i64, ptr %ts_p, align 8
  %ts_sub = and i64 %ts_h, 63
  %ts_ist = icmp eq i64 %ts_sub, 0
  br i1 %ts_ist, label %b_tsz_ok, label %badarg
b_tsz_ok:
  %ts_n = lshr i64 %ts_h, 6
  %ts_sh = shl i64 %ts_n, 4
  %ts_t = or i64 %ts_sh, 15
  ret i64 %ts_t

c_mktup:
  %is_mktup = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mktup, i64 10)
  br i1 %is_mktup, label %b_mktup, label %c_l2t
b_mktup:
  %mt_it = and i64 %a0, 15
  %mt_iok = icmp eq i64 %mt_it, 15
  br i1 %mt_iok, label %b_mktup_n, label %badarg
b_mktup_n:
  %mt_n = ashr i64 %a0, 4
  %mt_ge0 = icmp sge i64 %mt_n, 0
  br i1 %mt_ge0, label %b_mktup_alloc, label %badarg
b_mktup_alloc:
  %mt_w = add i64 %mt_n, 1
  %mt_p = call ptr @heap_alloc(ptr %proc, i64 %mt_w)
  %mt_h = shl i64 %mt_n, 6
  store i64 %mt_h, ptr %mt_p, align 8
  br label %mt_loop
mt_loop:
  %mti = phi i64 [ 1, %b_mktup_alloc ], [ %mti_n, %mt_body ]
  %mtc = icmp sle i64 %mti, %mt_n
  br i1 %mtc, label %mt_body, label %mt_chk3
mt_body:
  %mt_ep = getelementptr i64, ptr %mt_p, i64 %mti
  store i64 %a1, ptr %mt_ep, align 8
  %mti_n = add i64 %mti, 1
  br label %mt_loop
mt_chk3:
  %mt_is3 = icmp eq i64 %arity, 3
  br i1 %mt_is3, label %mt3_loop, label %mt_done
mt3_loop:
  %mt3_c = phi i64 [ %a2, %mt_chk3 ], [ %mt3_tl, %mt3_store ]
  %mt3_nil = icmp eq i64 %mt3_c, 59
  br i1 %mt3_nil, label %mt_done, label %mt3_chk_cons
mt3_chk_cons:
  %mt3_pt = and i64 %mt3_c, 3
  %mt3_isc = icmp eq i64 %mt3_pt, 1
  br i1 %mt3_isc, label %mt3_step, label %badarg
mt3_step:
  %mt3_la = and i64 %mt3_c, -4
  %mt3_lp = inttoptr i64 %mt3_la to ptr
  %mt3_hd = load i64, ptr %mt3_lp, align 8
  %mt3_tlp = getelementptr i64, ptr %mt3_lp, i64 1
  %mt3_tl = load i64, ptr %mt3_tlp, align 8
  ; Validate {Pos, Val} 2-tuple
  %mt3_hpt = and i64 %mt3_hd, 3
  %mt3_hisb = icmp eq i64 %mt3_hpt, 2
  br i1 %mt3_hisb, label %mt3_tup, label %badarg
mt3_tup:
  %mt3_ta = and i64 %mt3_hd, -4
  %mt3_tp = inttoptr i64 %mt3_ta to ptr
  %mt3_th = load i64, ptr %mt3_tp, align 8
  %mt3_is2 = icmp eq i64 %mt3_th, 128 ; 2-tuple header (2<<6)
  br i1 %mt3_is2, label %mt3_pos, label %badarg
mt3_pos:
  %mt3_p1 = getelementptr i64, ptr %mt3_tp, i64 1
  %mt3_p2 = getelementptr i64, ptr %mt3_tp, i64 2
  %mt3_pos_t = load i64, ptr %mt3_p1, align 8
  %mt3_val   = load i64, ptr %mt3_p2, align 8
  %mt3_pit = and i64 %mt3_pos_t, 15
  %mt3_piok = icmp eq i64 %mt3_pit, 15
  %mt3_idx = ashr i64 %mt3_pos_t, 4
  %mt3_ge1 = icmp sge i64 %mt3_idx, 1
  %mt3_len = icmp sle i64 %mt3_idx, %mt_n
  %mt3_ok1 = and i1 %mt3_piok, %mt3_ge1
  %mt3_ok  = and i1 %mt3_ok1, %mt3_len
  br i1 %mt3_ok, label %mt3_store, label %badarg
mt3_store:
  %mt3_dst = getelementptr i64, ptr %mt_p, i64 %mt3_idx
  store i64 %mt3_val, ptr %mt3_dst, align 8
  br label %mt3_loop
mt_done:
  %mt_i = ptrtoint ptr %mt_p to i64
  %mt_t = or i64 %mt_i, 2
  ret i64 %mt_t

c_l2t:
  %is_l2t = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_l2t, i64 13)
  br i1 %is_l2t, label %b_l2t, label %c_t2l
b_l2t:
  ; First count length and verify proper list
  br label %l2t_cnt
l2t_cnt:
  %l2c = phi i64 [ %a0, %b_l2t ], [ %l2tl, %l2t_cstep ]
  %l2n = phi i64 [ 0, %b_l2t ], [ %l2n1, %l2t_cstep ]
  %l2_pt = and i64 %l2c, 3
  %l2_isl = icmp eq i64 %l2_pt, 1
  br i1 %l2_isl, label %l2t_cstep, label %l2t_chk_nil
l2t_cstep:
  %l2a = and i64 %l2c, -4
  %l2p = inttoptr i64 %l2a to ptr
  %l2tlp = getelementptr i64, ptr %l2p, i64 1
  %l2tl = load i64, ptr %l2tlp, align 8
  %l2n1 = add i64 %l2n, 1
  br label %l2t_cnt
l2t_chk_nil:
  %l2_nil = icmp eq i64 %l2c, 59
  br i1 %l2_nil, label %l2t_alloc, label %badarg
l2t_alloc:
  %l2w = add i64 %l2n, 1
  %l2obj = call ptr @heap_alloc(ptr %proc, i64 %l2w)
  %l2h = shl i64 %l2n, 6
  store i64 %l2h, ptr %l2obj, align 8
  br label %l2t_fill
l2t_fill:
  %l2fc = phi i64 [ %a0, %l2t_alloc ], [ %l2ftl, %l2t_fstep ]
  %l2fi = phi i64 [ 1, %l2t_alloc ], [ %l2fi1, %l2t_fstep ]
  %l2fcmp = icmp sle i64 %l2fi, %l2n
  br i1 %l2fcmp, label %l2t_fstep, label %l2t_done
l2t_fstep:
  %l2fa = and i64 %l2fc, -4
  %l2fp = inttoptr i64 %l2fa to ptr
  %l2fhd = load i64, ptr %l2fp, align 8
  %l2ftlp = getelementptr i64, ptr %l2fp, i64 1
  %l2ftl = load i64, ptr %l2ftlp, align 8
  %l2dst = getelementptr i64, ptr %l2obj, i64 %l2fi
  store i64 %l2fhd, ptr %l2dst, align 8
  %l2fi1 = add i64 %l2fi, 1
  br label %l2t_fill
l2t_done:
  %l2oi = ptrtoint ptr %l2obj to i64
  %l2ot = or i64 %l2oi, 2
  ret i64 %l2ot

c_t2l:
  %is_t2l = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_t2l, i64 13)
  br i1 %is_t2l, label %b_t2l, label %c_bsz
b_t2l:
  %t2_pt = and i64 %a0, 3
  %t2_bok = icmp eq i64 %t2_pt, 2
  br i1 %t2_bok, label %b_t2l_chk, label %badarg
b_t2l_chk:
  %t2a = and i64 %a0, -4
  %t2p = inttoptr i64 %t2a to ptr
  %t2h = load i64, ptr %t2p, align 8
  %t2_sub = and i64 %t2h, 63
  %t2_ist = icmp eq i64 %t2_sub, 0
  br i1 %t2_ist, label %b_t2l_ok, label %badarg
b_t2l_ok:
  %t2n = lshr i64 %t2h, 6
  br label %t2l_loop
t2l_loop:
  %t2i = phi i64 [ %t2n, %b_t2l_ok ], [ %t2i_n, %t2l_body ]
  %t2acc = phi i64 [ 59, %b_t2l_ok ], [ %t2acc_n, %t2l_body ]
  %t2c = icmp sge i64 %t2i, 1
  br i1 %t2c, label %t2l_body, label %t2l_done
t2l_body:
  %t2ep = getelementptr i64, ptr %t2p, i64 %t2i
  %t2ev = load i64, ptr %t2ep, align 8
  %t2acc_n = call i64 @term_make_cons(ptr %proc, i64 %t2ev, i64 %t2acc)
  %t2i_n = sub i64 %t2i, 1
  br label %t2l_loop
t2l_done:
  ret i64 %t2acc

c_bsz:
  %is_bsz = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_bsz, i64 9)
  br i1 %is_bsz, label %b_bsz, label %c_bitsz
b_bsz:
  %bs_pt = and i64 %a0, 3
  %bs_bok = icmp eq i64 %bs_pt, 2
  br i1 %bs_bok, label %b_bsz_chk, label %badarg
b_bsz_chk:
  %bs_a = and i64 %a0, -4
  %bs_p = inttoptr i64 %bs_a to ptr
  %bs_h = load i64, ptr %bs_p, align 8
  %bs_sub = and i64 %bs_h, 63
  %bs_isb1 = icmp eq i64 %bs_sub, 32
  %bs_isb2 = icmp eq i64 %bs_sub, 40
  %bs_isb = or i1 %bs_isb1, %bs_isb2
  br i1 %bs_isb, label %b_bsz_ok, label %badarg
b_bsz_ok:
  %bs_bp = getelementptr i64, ptr %bs_p, i64 1
  %bs_bits = load i64, ptr %bs_bp, align 8
  %bs_b7 = add i64 %bs_bits, 7
  %bs_bytes = lshr i64 %bs_b7, 3
  %bs_sh = shl i64 %bs_bytes, 4
  %bs_t = or i64 %bs_sh, 15
  ret i64 %bs_t

c_bitsz:
  %is_bitsz = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_bitsz, i64 8)
  br i1 %is_bitsz, label %b_bitsz, label %c_msz
b_bitsz:
  %bis_pt = and i64 %a0, 3
  %bis_bok = icmp eq i64 %bis_pt, 2
  br i1 %bis_bok, label %b_bitsz_chk, label %badarg
b_bitsz_chk:
  %bis_a = and i64 %a0, -4
  %bis_p = inttoptr i64 %bis_a to ptr
  %bis_h = load i64, ptr %bis_p, align 8
  %bis_sub = and i64 %bis_h, 63
  %bis_isb1 = icmp eq i64 %bis_sub, 32
  %bis_isb2 = icmp eq i64 %bis_sub, 40
  %bis_isb = or i1 %bis_isb1, %bis_isb2
  br i1 %bis_isb, label %b_bitsz_ok, label %badarg
b_bitsz_ok:
  %bis_bp = getelementptr i64, ptr %bis_p, i64 1
  %bis_bits = load i64, ptr %bis_bp, align 8
  %bis_sh = shl i64 %bis_bits, 4
  %bis_t = or i64 %bis_sh, 15
  ret i64 %bis_t

c_msz:
  %is_msz = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_msz, i64 8)
  br i1 %is_msz, label %b_msz, label %c_self
b_msz:
  %ms_pt = and i64 %a0, 3
  %ms_bok = icmp eq i64 %ms_pt, 2
  br i1 %ms_bok, label %b_msz_chk, label %badarg
b_msz_chk:
  %ms_a = and i64 %a0, -4
  %ms_p = inttoptr i64 %ms_a to ptr
  %ms_h = load i64, ptr %ms_p, align 8
  %ms_sub = and i64 %ms_h, 63
  %ms_ism = icmp eq i64 %ms_sub, 44
  br i1 %ms_ism, label %b_msz_ok, label %badarg
b_msz_ok:
  %ms_sp = getelementptr i64, ptr %ms_p, i64 1
  %ms_sz = load i64, ptr %ms_sp, align 8
  %ms_sh = shl i64 %ms_sz, 4
  %ms_t = or i64 %ms_sh, 15
  ret i64 %ms_t

; --- Processes & Concurrency ---
c_self:
  %is_self = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_self, i64 4)
  br i1 %is_self, label %b_self, label %c_spawn
b_self:
  %pid_p = getelementptr %struct.Process, ptr %proc, i32 0, i32 0
  %pid = load i64, ptr %pid_p, align 8
  ret i64 %pid

c_spawn:
  %is_spawn = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_spawn, i64 5)
  br i1 %is_spawn, label %b_spawn, label %c_send
b_spawn:
  ; spawn(Fun) or spawn(Mod, Fun, ArgsList)
  %sp_args = alloca [16 x i64], align 8
  %sp_is1 = icmp eq i64 %arity, 1
  br i1 %sp_is1, label %sp_fun1, label %sp_loop
sp_fun1:
  store i64 %a0, ptr %sp_args, align 8
  %sp_fpid = call i64 @proc_spawn(ptr %proc, i64 1291, i64 0, i64 1, ptr %sp_args)
  ret i64 %sp_fpid
sp_loop:
  %sp_c = phi i64 [ %a2, %b_spawn ], [ %sp_tl, %sp_step ]
  %sp_i = phi i64 [ 0, %b_spawn ], [ %sp_i1, %sp_step ]
  %sp_pt = and i64 %sp_c, 3
  %sp_isl = icmp eq i64 %sp_pt, 1
  br i1 %sp_isl, label %sp_step, label %sp_call
sp_step:
  %sp_la = and i64 %sp_c, -4
  %sp_lp = inttoptr i64 %sp_la to ptr
  %sp_hd = load i64, ptr %sp_lp, align 8
  %sp_tlp = getelementptr i64, ptr %sp_lp, i64 1
  %sp_tl = load i64, ptr %sp_tlp, align 8
  %sp_dst = getelementptr [16 x i64], ptr %sp_args, i64 0, i64 %sp_i
  store i64 %sp_hd, ptr %sp_dst, align 8
  %sp_i1 = add i64 %sp_i, 1
  br label %sp_loop
sp_call:
  %new_pid = call i64 @proc_spawn(ptr %proc, i64 %a0, i64 %a1, i64 %sp_i, ptr %sp_args)
  ret i64 %new_pid

c_send:
  %is_send = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_send, i64 4)
  %is_bang = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_bang, i64 1)
  %is_snd = or i1 %is_send, %is_bang
  br i1 %is_snd, label %b_send, label %c_reg
b_send:
  %sr = call i64 @bif_send_impl(ptr %proc, i64 %a0, i64 %a1)
  %snd_is3 = icmp eq i64 %arity, 3
  %snd_ret = select i1 %snd_is3, i64 139, i64 %sr
  ret i64 %snd_ret

c_reg:
  %is_reg = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_reg, i64 8)
  br i1 %is_reg, label %b_reg, label %c_whr
b_reg:
  %rr_ok = call i64 @proc_register(i64 %a0, i64 %a1)
  %rr_nz = icmp ne i64 %rr_ok, 0
  br i1 %rr_nz, label %ret_true, label %badarg

c_whr:
  %is_whr = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_whr, i64 7)
  br i1 %is_whr, label %b_whr, label %c_unreg
b_whr:
  %wr_v = call i64 @proc_whereis(i64 %a0)
  ret i64 %wr_v

c_unreg:
  %is_unreg = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_unreg, i64 10)
  br i1 %is_unreg, label %b_unreg, label %c_alive
b_unreg:
  %ur_v = call i64 @proc_unregister(i64 %a0)
  %ur_nz = icmp ne i64 %ur_v, 0
  br i1 %ur_nz, label %ret_true, label %badarg

c_alive:
  %is_alive = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_alive, i64 16)
  br i1 %is_alive, label %b_alive, label %c_throw
b_alive:
  %al_v = call i64 @proc_is_alive(i64 %a0)
  %al_nz = icmp ne i64 %al_v, 0
  %al_r = select i1 %al_nz, i64 75, i64 11
  ret i64 %al_r

c_throw:
  %is_throw = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_throw, i64 5)
  br i1 %is_throw, label %b_throw, label %c_error
b_throw:
  %tr_r = call i64 @bif_raise(ptr %proc, i64 1035, i64 %a0) ; throw
  ret i64 %tr_r

c_error:
  %is_error = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_error, i64 5)
  br i1 %is_error, label %b_error, label %c_exit
b_error:
  %er_r = call i64 @bif_raise(ptr %proc, i64 203, i64 %a0) ; error
  ret i64 %er_r

c_exit:
  %is_exit = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_exit, i64 4)
  br i1 %is_exit, label %b_exit, label %c_raise
b_exit:
  %ex_is2 = icmp eq i64 %arity, 2
  br i1 %ex_is2, label %b_exit2, label %b_exit1
b_exit1:
  %ex_r = call i64 @bif_raise(ptr %proc, i64 971, i64 %a0) ; exit
  ret i64 %ex_r
b_exit2:
  %ex2_r = call i64 @proc_send_exit(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %ex2_r

c_raise:
  %is_raise = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_raise, i64 5)
  br i1 %is_raise, label %b_raise, label %c_mkref
b_raise:
  %ra_r = call i64 @bif_raise(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %ra_r

c_mkref:
  %is_mkref = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mkref, i64 8)
  br i1 %is_mkref, label %b_mkref, label %c_sysin
b_mkref:
  %ref_t = call i64 @proc_make_ref()
  ret i64 %ref_t

; --- System & I/O ---
c_sysin:
  %is_sysin = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_sysin, i64 11)
  br i1 %is_sysin, label %b_sysin, label %c_mtime
b_sysin:
  %si_pt = and i64 %a0, 3
  %si_isb = icmp eq i64 %si_pt, 2
  br i1 %si_isb, label %si_tup, label %si_atom
si_tup:
  ; {wordsize, external | internal} -> 8
  ret i64 143
si_atom:
  %sklen_s = alloca i64, align 8
  %sk = call ptr @atom_name(i64 %a0, ptr %sklen_s)
  %sklen = load i64, ptr %sklen_s, align 8
  %si_eth = call i1 @streq(ptr %sk, i64 %sklen, ptr @.s_ethread, i64 12)
  br i1 %si_eth, label %si_ret_nil, label %si_chk_sc
si_ret_nil:
  ret i64 59
si_chk_sc:
  %si_sc1 = call i1 @streq(ptr %sk, i64 %sklen, ptr @.s_sched, i64 10)
  %si_sc2 = call i1 @streq(ptr %sk, i64 %sklen, ptr @.s_schedo, i64 17)
  %si_sc3 = call i1 @streq(ptr %sk, i64 %sklen, ptr @.s_lproc, i64 18)
  %si_sc12 = or i1 %si_sc1, %si_sc2
  %si_sc = or i1 %si_sc12, %si_sc3
  br i1 %si_sc, label %si_cpus, label %si_chk_numa
si_cpus:
  %ncpu = call i64 @hal_cpu_count()
  %nc_sh = shl i64 %ncpu, 4
  %nc_t = or i64 %nc_sh, 15
  ret i64 %nc_t
si_chk_numa:
  %si_nu = call i1 @streq(ptr %sk, i64 %sklen, ptr @.s_numa, i64 10)
  br i1 %si_nu, label %si_numa, label %si_chk_dirty
si_numa:
  %nnuma = call i64 @hal_numa_node_count()
  %nn_sh = shl i64 %nnuma, 4
  %nn_t = or i64 %nn_sh, 15
  ret i64 %nn_t
si_chk_dirty:
  %si_dc1 = call i1 @streq(ptr %sk, i64 %sklen, ptr @.s_dcpu, i64 20)
  %si_dc2 = call i1 @streq(ptr %sk, i64 %sklen, ptr @.s_dcpuo, i64 27)
  %si_dc = or i1 %si_dc1, %si_dc2
  br i1 %si_dc, label %si_dcpu, label %si_chk_dio
si_dcpu:
  %ndc = call i64 @sched_dirty_cpu_count()
  %ndc_sh = shl i64 %ndc, 4
  %ndc_t = or i64 %ndc_sh, 15
  ret i64 %ndc_t
si_chk_dio:
  %si_di = call i1 @streq(ptr %sk, i64 %sklen, ptr @.s_dio, i64 19)
  br i1 %si_di, label %si_dio, label %si_chk_jit
si_dio:
  %ndi = call i64 @sched_dirty_io_count()
  %ndi_sh = shl i64 %ndi, 4
  %ndi_t = or i64 %ndi_sh, 15
  ret i64 %ndi_t
si_chk_jit:
  %si_jt = call i1 @streq(ptr %sk, i64 %sklen, ptr @.s_jit, i64 3)
  br i1 %si_jt, label %si_jit, label %si_chk_otp
si_jit:
  %je = call i64 @jit_is_enabled()
  %je_nz = icmp ne i64 %je, 0
  %je_t = select i1 %je_nz, i64 75, i64 11
  ret i64 %je_t
si_chk_otp:
  %si_or = call i1 @streq(ptr %sk, i64 %sklen, ptr @.s_otprel, i64 11)
  br i1 %si_or, label %si_otp, label %si_def
si_otp:
  ; Return "28" = [$2, $8]
  %c8_t = call i64 @term_make_cons(ptr %proc, i64 911, i64 59)  ; '8'=56 -> (56<<4)|15=911
  %c2_t = call i64 @term_make_cons(ptr %proc, i64 815, i64 %c8_t) ; '2'=50 -> (50<<4)|15=815
  ret i64 %c2_t
si_def:
  ret i64 267 ; undefined

c_mtime:
  %is_mtime = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mtime, i64 14)
  br i1 %is_mtime, label %b_mtime, label %c_disp
b_mtime:
  %ns_t = call i64 @hal_time_ns()
  %mt_has_u = icmp sge i64 %arity, 1
  br i1 %mt_has_u, label %b_mtime_unit, label %b_mtime_ret
b_mtime_unit:
  %mt_ut = and i64 %a0, 63
  %mt_isa = icmp eq i64 %mt_ut, 11
  br i1 %mt_isa, label %b_mtime_aname, label %b_mtime_ret
b_mtime_aname:
  %mt_ul = alloca i64, align 8
  %mt_un = call ptr @atom_name(i64 %a0, ptr %mt_ul)
  %mt_ulen = load i64, ptr %mt_ul, align 8
  %mt_is_ms = call i1 @streq(ptr %mt_un, i64 %mt_ulen, ptr @.u_msec, i64 11)
  br i1 %mt_is_ms, label %b_mtime_ms, label %b_mtime_chk_us
b_mtime_ms:
  %ns_ms = sdiv i64 %ns_t, 1000000
  br label %b_mtime_ret
b_mtime_chk_us:
  %mt_is_us = call i1 @streq(ptr %mt_un, i64 %mt_ulen, ptr @.u_usec, i64 11)
  br i1 %mt_is_us, label %b_mtime_us, label %b_mtime_chk_s
b_mtime_us:
  %ns_us = sdiv i64 %ns_t, 1000
  br label %b_mtime_ret
b_mtime_chk_s:
  %mt_is_s = call i1 @streq(ptr %mt_un, i64 %mt_ulen, ptr @.u_sec, i64 6)
  br i1 %mt_is_s, label %b_mtime_s, label %b_mtime_ret
b_mtime_s:
  %ns_s = sdiv i64 %ns_t, 1000000000
  br label %b_mtime_ret
b_mtime_ret:
  %mt_val = phi i64 [ %ns_t, %b_mtime ], [ %ns_t, %b_mtime_unit ], [ %ns_ms, %b_mtime_ms ], [ %ns_us, %b_mtime_us ], [ %ns_s, %b_mtime_s ], [ %ns_t, %b_mtime_chk_s ]
  %ns_sh = shl i64 %mt_val, 4
  %ns_r = or i64 %ns_sh, 15
  ret i64 %ns_r

c_disp:
  %is_disp = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_disp, i64 7)
  br i1 %is_disp, label %b_disp, label %c_halt
b_disp:
  call void @term_print(i64 %a0)
  call void @hal_putc(i8 10)
  ret i64 75 ; true

c_halt:
  %is_halt = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_halt, i64 4)
  br i1 %is_halt, label %b_halt, label %c_type_guards
b_halt:
  %hc_has = icmp sge i64 %arity, 1
  br i1 %hc_has, label %b_halt_chk, label %b_halt_zero
b_halt_zero:
  call void @hal_halt(i64 0)
  ret i64 139
b_halt_chk:
  %hc_im = and i64 %a0, 15
  %hc_isi = icmp eq i64 %hc_im, 15
  br i1 %hc_isi, label %b_halt_int, label %b_halt_crash
b_halt_int:
  %hc_val = ashr i64 %a0, 4
  call void @hal_halt(i64 %hc_val)
  ret i64 139
b_halt_crash:
  ; String/binary halt reason -> write erl_crash.dump then halt(1)
  %hc_buf = alloca [256 x i8], align 1
  %hc_pos = alloca i64, align 8
  store i64 0, ptr %hc_pos, align 8
  call void @iolist_flatten(i64 %a0, ptr %hc_buf, ptr %hc_pos, i64 255)
  %hc_len = load i64, ptr %hc_pos, align 8
  call void @xbeam_write_crash_dump(ptr %hc_buf, i64 %hc_len)
  call void @hal_halt(i64 1)
  ret i64 139

; --- Type Guards ---
c_type_guards:
  %is_ti = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isint, i64 10)
  br i1 %is_ti, label %b_isint, label %c_tf
b_isint:
  %ti_ok = call i1 @bif_is_int(i64 %a0)
  %ti_r = select i1 %ti_ok, i64 75, i64 11
  ret i64 %ti_r

c_tf:
  %is_tf = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isflt, i64 8)
  br i1 %is_tf, label %b_isflt, label %c_tn
b_isflt:
  %tf_v = call i64 @term_is_float(i64 %a0)
  %tf_nz = icmp ne i64 %tf_v, 0
  %tf_r = select i1 %tf_nz, i64 75, i64 11
  ret i64 %tf_r

c_tn:
  %is_tn = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isnum, i64 9)
  br i1 %is_tn, label %b_isnum, label %c_ta
b_isnum:
  %tn_v = call i64 @term_is_number(i64 %a0)
  %tn_nz = icmp ne i64 %tn_v, 0
  %tn_r = select i1 %tn_nz, i64 75, i64 11
  ret i64 %tn_r

c_ta:
  %is_ta = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isatm, i64 7)
  br i1 %is_ta, label %b_isatm, label %c_tb
b_isatm:
  %ta_m = and i64 %a0, 63
  %ta_ok = icmp eq i64 %ta_m, 11
  %ta_r = select i1 %ta_ok, i64 75, i64 11
  ret i64 %ta_r

c_tb:
  %is_tb = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isboo, i64 10)
  br i1 %is_tb, label %b_isboo, label %c_tp
b_isboo:
  %tb_f = icmp eq i64 %a0, 11
  %tb_t = icmp eq i64 %a0, 75
  %tb_ok = or i1 %tb_f, %tb_t
  %tb_r = select i1 %tb_ok, i64 75, i64 11
  ret i64 %tb_r

c_tp:
  %is_tp = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ispid, i64 6)
  br i1 %is_tp, label %b_ispid, label %c_tl2
b_ispid:
  %tp_m = and i64 %a0, 15
  %tp_ok = icmp eq i64 %tp_m, 3
  %tp_r = select i1 %tp_ok, i64 75, i64 11
  ret i64 %tp_r

c_tl2:
  %is_tl2 = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_islst, i64 7)
  br i1 %is_tl2, label %b_islst, label %c_tt2
b_islst:
  %tl2_n = icmp eq i64 %a0, 59
  %tl2_m = and i64 %a0, 3
  %tl2_c = icmp eq i64 %tl2_m, 1
  %tl2_ok = or i1 %tl2_n, %tl2_c
  %tl2_r = select i1 %tl2_ok, i64 75, i64 11
  ret i64 %tl2_r

c_tt2:
  %is_tt2 = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_istup, i64 8)
  br i1 %is_tt2, label %b_istup, label %c_tm2
b_istup:
  %tt2_m = and i64 %a0, 3
  %tt2_b = icmp eq i64 %tt2_m, 2
  br i1 %tt2_b, label %b_istup_h, label %ret_false
b_istup_h:
  %tt2_a = and i64 %a0, -4
  %tt2_p = inttoptr i64 %tt2_a to ptr
  %tt2_h = load i64, ptr %tt2_p, align 8
  %tt2_hm = and i64 %tt2_h, 63
  %tt2_ok = icmp eq i64 %tt2_hm, 0
  %tt2_r = select i1 %tt2_ok, i64 75, i64 11
  ret i64 %tt2_r

c_tm2:
  %is_tm2 = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ismap, i64 6)
  br i1 %is_tm2, label %b_ismap, label %c_tbin
b_ismap:
  %tm2_m = and i64 %a0, 3
  %tm2_b = icmp eq i64 %tm2_m, 2
  br i1 %tm2_b, label %b_ismap_h, label %ret_false
b_ismap_h:
  %tm2_a = and i64 %a0, -4
  %tm2_p = inttoptr i64 %tm2_a to ptr
  %tm2_h = load i64, ptr %tm2_p, align 8
  %tm2_hm = and i64 %tm2_h, 63
  %tm2_ok = icmp eq i64 %tm2_hm, 44
  %tm2_r = select i1 %tm2_ok, i64 75, i64 11
  ret i64 %tm2_r

c_tbin:
  %is_tbin = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isbin, i64 9)
  br i1 %is_tbin, label %b_isbin, label %c_tbitstr
b_isbin:
  %tbi_m = and i64 %a0, 3
  %tbi_b = icmp eq i64 %tbi_m, 2
  br i1 %tbi_b, label %b_isbin_h, label %ret_false
b_isbin_h:
  %tbi_a = and i64 %a0, -4
  %tbi_p = inttoptr i64 %tbi_a to ptr
  %tbi_h = load i64, ptr %tbi_p, align 8
  %tbi_hm = and i64 %tbi_h, 63
  %tbi_isb1 = icmp eq i64 %tbi_hm, 32
  %tbi_isb2 = icmp eq i64 %tbi_hm, 40
  %tbi_isb = or i1 %tbi_isb1, %tbi_isb2
  br i1 %tbi_isb, label %b_isbin_align, label %ret_false
b_isbin_align:
  %tbi_bp = getelementptr i64, ptr %tbi_p, i64 1
  %tbi_bits = load i64, ptr %tbi_bp, align 8
  %tbi_rem = and i64 %tbi_bits, 7
  %tbi_ok = icmp eq i64 %tbi_rem, 0
  %tbi_r = select i1 %tbi_ok, i64 75, i64 11
  ret i64 %tbi_r

c_tbitstr:
  %is_tbst = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isbitstr, i64 12)
  br i1 %is_tbst, label %b_isbitstr, label %c_tfun
b_isbitstr:
  %tbs_m = and i64 %a0, 3
  %tbs_b = icmp eq i64 %tbs_m, 2
  br i1 %tbs_b, label %b_isbitstr_h, label %ret_false
b_isbitstr_h:
  %tbs_a = and i64 %a0, -4
  %tbs_p = inttoptr i64 %tbs_a to ptr
  %tbs_h = load i64, ptr %tbs_p, align 8
  %tbs_hm = and i64 %tbs_h, 63
  %tbs_ok1 = icmp eq i64 %tbs_hm, 32
  %tbs_ok2 = icmp eq i64 %tbs_hm, 40
  %tbs_ok = or i1 %tbs_ok1, %tbs_ok2
  %tbs_r = select i1 %tbs_ok, i64 75, i64 11
  ret i64 %tbs_r

c_tfun:
  %is_tfun = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isfun, i64 11)
  br i1 %is_tfun, label %b_isfun, label %c_conv
b_isfun:
  %tfu_is2 = icmp eq i64 %arity, 2
  br i1 %tfu_is2, label %b_isfun_chk_ar, label %b_isfun_box
b_isfun_chk_ar:
  %tfu_at = and i64 %a1, 15
  %tfu_aok = icmp eq i64 %tfu_at, 15
  %tfu_av = ashr i64 %a1, 4
  %tfu_age = icmp sge i64 %tfu_av, 0
  %tfu_ar_valid = and i1 %tfu_aok, %tfu_age
  br i1 %tfu_ar_valid, label %b_isfun_box, label %badarg
b_isfun_box:
  %tfu_m = and i64 %a0, 3
  %tfu_b = icmp eq i64 %tfu_m, 2
  br i1 %tfu_b, label %b_isfun_h, label %ret_false
b_isfun_h:
  %tfu_a = and i64 %a0, -4
  %tfu_p = inttoptr i64 %tfu_a to ptr
  %tfu_h = load i64, ptr %tfu_p, align 8
  %tfu_hm = and i64 %tfu_h, 63
  %tfu_ok = icmp eq i64 %tfu_hm, 20
  br i1 %tfu_ok, label %b_isfun_arity, label %ret_false
b_isfun_arity:
  br i1 %tfu_is2, label %b_isfun_cmp_ar, label %ret_true
b_isfun_cmp_ar:
  %tfu_mp = getelementptr i64, ptr %tfu_p, i64 1
  %tfu_meta = load i64, ptr %tfu_mp, align 8
  %tfu_far = and i64 %tfu_meta, 4294967295
  %tfu_want = ashr i64 %a1, 4
  %tfu_aeq = icmp eq i64 %tfu_far, %tfu_want
  %tfu_r2 = select i1 %tfu_aeq, i64 75, i64 11
  ret i64 %tfu_r2

c_conv:
  %is_pflag = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_pflag, i64 12)
  br i1 %is_pflag, label %b_pflag, label %c_l2b
b_pflag:
  ; process_flag(trap_exit, true|false) -> old value
  %pf_is_te = icmp eq i64 %a0, 1483 ; ATOM_TRAP_EXIT = 23 -> 1483
  br i1 %pf_is_te, label %b_pf_te, label %ret_false
b_pf_te:
  %pf_v = icmp eq i64 %a1, 75
  %pf_i = zext i1 %pf_v to i64
  %pf_old = call i64 @proc_set_trap_exit(ptr %proc, i64 %pf_i)
  ret i64 %pf_old

c_l2b:
  %is_l2b = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_l2b, i64 14)
  br i1 %is_l2b, label %b_l2b, label %c_b2l
b_l2b:
  br label %b_iol2b

c_b2l:
  %is_b2l = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_b2l, i64 14)
  br i1 %is_b2l, label %b_b2l, label %c_gmi
b_b2l:
  %b2a = and i64 %a0, -4
  %b2p = inttoptr i64 %b2a to ptr
  %b2bp = getelementptr i64, ptr %b2p, i64 1
  %b2bits = load i64, ptr %b2bp, align 8
  %b2len = lshr i64 %b2bits, 3
  %b2data = call ptr @term_bin_data(i64 %a0)
  br label %b2l_loop
b2l_loop:
  %b2i = phi i64 [ %b2len, %b_b2l ], [ %b2i_n, %b2l_body ]
  %b2acc = phi i64 [ 59, %b_b2l ], [ %b2acc_n, %b2l_body ]
  %b2c = icmp sgt i64 %b2i, 0
  br i1 %b2c, label %b2l_body, label %b2l_done
b2l_body:
  %b2i_n = sub i64 %b2i, 1
  %b2cp = getelementptr i8, ptr %b2data, i64 %b2i_n
  %b2ch = load i8, ptr %b2cp, align 1
  %b2v = zext i8 %b2ch to i64
  %b2sh = shl i64 %b2v, 4
  %b2t = or i64 %b2sh, 15
  %b2acc_n = call i64 @term_make_cons(ptr %proc, i64 %b2t, i64 %b2acc)
  br label %b2l_loop
b2l_done:
  ret i64 %b2acc

c_gmi:
  %is_gmi = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_gmi, i64 15)
  br i1 %is_gmi, label %b_gmi, label %c_iol2b
b_gmi:
  ret i64 59

c_iol2b:
  %is_iol2b = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_iol2b, i64 16)
  br i1 %is_iol2b, label %b_iol2b, label %c_iolsz
b_iol2b:
  %i2b_buf = call ptr @hal_alloc_pages(i64 16, i64 0)
  %i2b_pos = alloca i64, align 8
  store i64 0, ptr %i2b_pos, align 8
  call void @iolist_flatten(i64 %a0, ptr %i2b_buf, ptr %i2b_pos, i64 65536)
  %i2b_len = load i64, ptr %i2b_pos, align 8
  %i2b_res = call i64 @term_make_bin(ptr %proc, ptr %i2b_buf, i64 %i2b_len)
  call void @hal_free_pages(ptr %i2b_buf, i64 16)
  ret i64 %i2b_res

c_iolsz:
  %is_iolsz = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_iolsz, i64 11)
  br i1 %is_iolsz, label %b_iolsz, label %c_i2b
b_iolsz:
  %isz_buf = call ptr @hal_alloc_pages(i64 4, i64 0)
  %isz_pos = alloca i64, align 8
  store i64 0, ptr %isz_pos, align 8
  call void @iolist_flatten(i64 %a0, ptr %isz_buf, ptr %isz_pos, i64 16384)
  %isz_len = load i64, ptr %isz_pos, align 8
  call void @hal_free_pages(ptr %isz_buf, i64 4)
  %isz_sh = shl i64 %isz_len, 4
  %isz_t = or i64 %isz_sh, 15
  ret i64 %isz_t

c_i2b:
  %is_i2b = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_i2b, i64 17)
  br i1 %is_i2b, label %b_i2b, label %c_i2l
b_i2b:
  %ib_ok = call i1 @bif_is_int(i64 %a0)
  br i1 %ib_ok, label %b_i2b_go, label %badarg
b_i2b_go:
  %ib_is2 = icmp eq i64 %arity, 2
  %ib_b1 = ashr i64 %a1, 4
  %ib_base = select i1 %ib_is2, i64 %ib_b1, i64 10
  %ib_tmp = alloca [1024 x i8], align 1
  %ib_len = call i64 @bignum_to_chars(i64 %a0, i64 %ib_base, ptr %ib_tmp, i64 1024)
  %ib_res = call i64 @term_make_bin(ptr %proc, ptr %ib_tmp, i64 %ib_len)
  ret i64 %ib_res

c_i2l:
  %is_i2l = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_i2l, i64 15)
  br i1 %is_i2l, label %b_i2l, label %c_a2b
b_i2l:
  %il_ok = call i1 @bif_is_int(i64 %a0)
  br i1 %il_ok, label %b_i2l_go, label %badarg
b_i2l_go:
  %il_is2 = icmp eq i64 %arity, 2
  %il_b1 = ashr i64 %a1, 4
  %il_base = select i1 %il_is2, i64 %il_b1, i64 10
  %il_tmp = alloca [1024 x i8], align 1
  %il_len = call i64 @bignum_to_chars(i64 %a0, i64 %il_base, ptr %il_tmp, i64 1024)
  %il_res = call i64 @bytes_to_charlist(ptr %proc, ptr %il_tmp, i64 %il_len)
  ret i64 %il_res

c_a2b:
  %is_a2b = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_a2b, i64 14)
  br i1 %is_a2b, label %b_a2b, label %c_a2l
b_a2b:
  %ab_l = alloca i64, align 8
  %ab_p = call ptr @atom_name(i64 %a0, ptr %ab_l)
  %ab_len = load i64, ptr %ab_l, align 8
  %ab_res = call i64 @term_make_bin(ptr %proc, ptr %ab_p, i64 %ab_len)
  ret i64 %ab_res

c_a2l:
  %is_a2l = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_a2l, i64 12)
  br i1 %is_a2l, label %b_a2l, label %c_l2a
b_a2l:
  %a2l_l = alloca i64, align 8
  %a2l_p = call ptr @atom_name(i64 %a0, ptr %a2l_l)
  %a2l_len = load i64, ptr %a2l_l, align 8
  %a2l_res = call i64 @bytes_to_charlist(ptr %proc, ptr %a2l_p, i64 %a2l_len)
  ret i64 %a2l_res

c_l2a:
  %is_l2a = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_l2a, i64 12)
  br i1 %is_l2a, label %b_l2a, label %c_b2i
b_l2a:
  %la_buf = alloca [256 x i8], align 1
  %la_pos = alloca i64, align 8
  store i64 0, ptr %la_pos, align 8
  call void @iolist_flatten(i64 %a0, ptr %la_buf, ptr %la_pos, i64 256)
  %la_len = load i64, ptr %la_pos, align 8
  %la_res = call i64 @atom_intern(ptr %la_buf, i64 %la_len)
  ret i64 %la_res

c_b2i:
  %is_b2i = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_b2i, i64 17)
  br i1 %is_b2i, label %b_b2i, label %c_p2l
b_b2i:
  %bi_a = and i64 %a0, -4
  %bi_p = inttoptr i64 %bi_a to ptr
  %bi_bp = getelementptr i64, ptr %bi_p, i64 1
  %bi_bits = load i64, ptr %bi_bp, align 8
  %bi_len = lshr i64 %bi_bits, 3
  %bi_data = getelementptr i64, ptr %bi_p, i64 2
  %bi_empty = icmp sle i64 %bi_len, 0
  br i1 %bi_empty, label %badarg, label %bi_chk_sign
bi_chk_sign:
  %bi_c0 = load i8, ptr %bi_data, align 1
  %bi_neg = icmp eq i8 %bi_c0, 45
  %bi_st = select i1 %bi_neg, i64 1, i64 0
  br label %bi_loop
bi_loop:
  %bi_i = phi i64 [ %bi_st, %bi_chk_sign ], [ %bi_i1, %bi_step ]
  %bi_acc = phi i64 [ 0, %bi_chk_sign ], [ %bi_acc1, %bi_step ]
  %bi_c = icmp slt i64 %bi_i, %bi_len
  br i1 %bi_c, label %bi_step, label %bi_done
bi_step:
  %bi_cp = getelementptr i8, ptr %bi_data, i64 %bi_i
  %bi_ch = load i8, ptr %bi_cp, align 1
  %bi_ch64 = zext i8 %bi_ch to i64
  %bi_dig = sub i64 %bi_ch64, 48
  %bi_t10 = mul i64 %bi_acc, 10
  %bi_acc1 = add i64 %bi_t10, %bi_dig
  %bi_i1 = add i64 %bi_i, 1
  br label %bi_loop
bi_done:
  %bi_nv = sub i64 0, %bi_acc
  %bi_val = select i1 %bi_neg, i64 %bi_nv, i64 %bi_acc
  %bi_sh = shl i64 %bi_val, 4
  %bi_t = or i64 %bi_sh, 15
  ret i64 %bi_t

c_p2l:
  %is_p2l = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_p2l, i64 11)
  br i1 %is_p2l, label %b_p2l, label %c_apply3
b_p2l:
  %p2_buf = alloca [32 x i8], align 1
  %p2_num = lshr i64 %a0, 4
  store i8 60, ptr %p2_buf, align 1 ; '<'
  %p2_1 = getelementptr [32 x i8], ptr %p2_buf, i64 0, i64 1
  %p2_2 = getelementptr [32 x i8], ptr %p2_buf, i64 0, i64 2
  %p2_3 = getelementptr [32 x i8], ptr %p2_buf, i64 0, i64 3
  store i8 48, ptr %p2_1, align 1 ; '0'
  store i8 46, ptr %p2_2, align 1 ; '.'
  %p2_dl = call i64 @int_to_ascii(i64 %p2_num, ptr %p2_3)
  %p2_off1 = add i64 3, %p2_dl
  %p2_off2 = add i64 %p2_off1, 1
  %p2_off3 = add i64 %p2_off1, 2
  %p2_e1 = getelementptr [32 x i8], ptr %p2_buf, i64 0, i64 %p2_off1
  %p2_e2 = getelementptr [32 x i8], ptr %p2_buf, i64 0, i64 %p2_off2
  %p2_e3 = getelementptr [32 x i8], ptr %p2_buf, i64 0, i64 %p2_off3
  store i8 46, ptr %p2_e1, align 1 ; '.'
  store i8 48, ptr %p2_e2, align 1 ; '0'
  store i8 62, ptr %p2_e3, align 1 ; '>'
  %p2_tot = add i64 %p2_off1, 3
  %p2_res = call i64 @bytes_to_charlist(ptr %proc, ptr %p2_buf, i64 %p2_tot)
  ret i64 %p2_res

c_apply3:
  %is_app3 = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_apply, i64 5)
  br i1 %is_app3, label %b_apply3, label %c_fexp
b_apply3:
  %ap3_res = call i64 @beam_call_mfa_sync(ptr %proc, i64 %a0, i64 %a1, i64 %a2)
  ret i64 %ap3_res

c_fexp:
  %is_fexp = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_fexp, i64 17)
  br i1 %is_fexp, label %b_fexp, label %c_otp_mon
b_fexp:
  %fe_ar = ashr i64 %a2, 4
  %fe_exp = call ptr @beam_find_export(i64 %a0, i64 %a1, i64 %fe_ar)
  %fe_ok = icmp ne ptr %fe_exp, null
  %fe_res = select i1 %fe_ok, i64 75, i64 11
  ret i64 %fe_res

; --- OTP 28 Process Primitives ---
c_otp_mon:
  %is_mon = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mon, i64 7)
  br i1 %is_mon, label %b_mon, label %c_otp_demon
b_mon:
  ; monitor(process, Target [, Opts])
  %mon_ref = call i64 @proc_make_ref()
  ; Resolve atom Target via proc_whereis
  %mon_im2 = and i64 %a1, 63
  %mon_isa = icmp eq i64 %mon_im2, 11
  br i1 %mon_isa, label %b_mon_atom, label %b_mon_chk_tup
b_mon_atom:
  %mon_ap = call i64 @proc_whereis(i64 %a1)
  br label %b_mon_go
b_mon_chk_tup:
  %mon_pt = and i64 %a1, 3
  %mon_isb = icmp eq i64 %mon_pt, 2
  br i1 %mon_isb, label %b_mon_tup, label %b_mon_pid
b_mon_tup:
  %mon_ta = and i64 %a1, -4
  %mon_tp = inttoptr i64 %mon_ta to ptr
  %mon_t1p = getelementptr i64, ptr %mon_tp, i64 1
  %mon_t1 = load i64, ptr %mon_t1p, align 8
  %mon_tp2 = call i64 @proc_whereis(i64 %mon_t1)
  br label %b_mon_go
b_mon_pid:
  br label %b_mon_go
b_mon_go:
  %mon_tgt = phi i64 [ %mon_ap, %b_mon_atom ], [ %mon_tp2, %b_mon_tup ], [ %a1, %b_mon_pid ]
  ; If arity == 3 (e.g. [{alias, ...}]), register ref as alias for caller!
  %mon_is3 = icmp eq i64 %arity, 3
  br i1 %mon_is3, label %b_mon_alias, label %b_mon_call
b_mon_alias:
  %mon_selfp = getelementptr %struct.Process, ptr %proc, i32 0, i32 0
  %mon_self = load i64, ptr %mon_selfp, align 8
  call void @alias_register(i64 %mon_ref, i64 %mon_self)
  br label %b_mon_call
b_mon_call:
  %mon_r = call i64 @proc_monitor(ptr %proc, i64 %mon_tgt, i64 %mon_ref)
  ret i64 %mon_r

c_otp_demon:
  %is_dmon = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_demon, i64 9)
  br i1 %is_dmon, label %b_dmon, label %c_otp_link
b_dmon:
  call void @alias_remove(i64 %a0)
  %dm_has2 = icmp eq i64 %arity, 2
  %dm_fl_a = call i64 @atom_intern(ptr @.s_flush, i64 5)
  br i1 %dm_has2, label %b_dmon_scan, label %b_dmon_call
b_dmon_scan:
  br label %dm_loop
dm_loop:
  %dmc = phi i64 [ %a1, %b_dmon_scan ], [ %dmtl, %dm_cont ]
  %dmpt = and i64 %dmc, 3
  %dmisl = icmp eq i64 %dmpt, 1
  br i1 %dmisl, label %dm_body, label %b_dmon_call
dm_body:
  %dma = and i64 %dmc, -4
  %dmp = inttoptr i64 %dma to ptr
  %dmhd = load i64, ptr %dmp, align 8
  %dmtlp = getelementptr i64, ptr %dmp, i64 1
  %dmtl = load i64, ptr %dmtlp, align 8
  %dmhit = icmp eq i64 %dmhd, %dm_fl_a
  br i1 %dmhit, label %b_dmon_call, label %dm_cont
dm_cont:
  br label %dm_loop
b_dmon_call:
  %dm_flush = phi i64 [ 0, %b_dmon ], [ 0, %dm_loop ], [ 1, %dm_body ]
  %dm_r = call i64 @proc_demonitor(ptr %proc, i64 %a0, i64 %dm_flush)
  ret i64 %dm_r

c_otp_link:
  %is_lnk = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_link, i64 4)
  br i1 %is_lnk, label %b_link, label %c_otp_unlink
b_link:
  %lk_r = call i64 @proc_link(ptr %proc, i64 %a0)
  ret i64 %lk_r

c_otp_unlink:
  %is_ulnk = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_unlink, i64 6)
  br i1 %is_ulnk, label %b_unlink, label %c_otp_splink
b_unlink:
  %ulk_r = call i64 @proc_unlink(ptr %proc, i64 %a0)
  ret i64 %ulk_r

c_otp_splink:
  %is_spl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_splink, i64 10)
  br i1 %is_spl, label %b_splink, label %c_otp_spmon
b_splink:
  %spl_args = alloca [16 x i64], align 8
  %spl_is1 = icmp eq i64 %arity, 1
  br i1 %spl_is1, label %spl_fun1, label %spl_loop
spl_fun1:
  store i64 %a0, ptr %spl_args, align 8
  %spl_fpid = call i64 @proc_spawn(ptr %proc, i64 1291, i64 0, i64 1, ptr %spl_args)
  %spl_flr = call i64 @proc_link(ptr %proc, i64 %spl_fpid)
  ret i64 %spl_fpid
spl_loop:
  %splc = phi i64 [ %a2, %b_splink ], [ %spltl, %spl_step ]
  %spli = phi i64 [ 0, %b_splink ], [ %spli1, %spl_step ]
  %splpt = and i64 %splc, 3
  %splisl = icmp eq i64 %splpt, 1
  br i1 %splisl, label %spl_step, label %spl_go
spl_step:
  %spla = and i64 %splc, -4
  %splp = inttoptr i64 %spla to ptr
  %splhd = load i64, ptr %splp, align 8
  %spltlp = getelementptr i64, ptr %splp, i64 1
  %spltl = load i64, ptr %spltlp, align 8
  %spldst = getelementptr [16 x i64], ptr %spl_args, i64 0, i64 %spli
  store i64 %splhd, ptr %spldst, align 8
  %spli1 = add i64 %spli, 1
  br label %spl_loop
spl_go:
  %spl_pid = call i64 @proc_spawn(ptr %proc, i64 %a0, i64 %a1, i64 %spli, ptr %spl_args)
  %spl_lr = call i64 @proc_link(ptr %proc, i64 %spl_pid)
  ret i64 %spl_pid

c_otp_spmon:
  %is_spm = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_spmon, i64 13)
  br i1 %is_spm, label %b_spmon, label %c_otp_spopt
b_spmon:
  %spm_args = alloca [16 x i64], align 8
  %spm_is1 = icmp eq i64 %arity, 1
  br i1 %spm_is1, label %spm_fun1, label %spm_loop
spm_fun1:
  store i64 %a0, ptr %spm_args, align 8
  %spm_fpid = call i64 @proc_spawn(ptr %proc, i64 1291, i64 0, i64 1, ptr %spm_args)
  %spm_fref = call i64 @proc_make_ref()
  %spm_fmr = call i64 @proc_monitor(ptr %proc, i64 %spm_fpid, i64 %spm_fref)
  %spm_ftup = call i64 @make_tuple2(ptr %proc, i64 %spm_fpid, i64 %spm_fref)
  ret i64 %spm_ftup
spm_loop:
  %spmc = phi i64 [ %a2, %b_spmon ], [ %spmtl, %spm_step ]
  %spmi = phi i64 [ 0, %b_spmon ], [ %spmi1, %spm_step ]
  %spmpt = and i64 %spmc, 3
  %spmisl = icmp eq i64 %spmpt, 1
  br i1 %spmisl, label %spm_step, label %spm_go
spm_step:
  %spma = and i64 %spmc, -4
  %spmp = inttoptr i64 %spma to ptr
  %spmhd = load i64, ptr %spmp, align 8
  %spmtlp = getelementptr i64, ptr %spmp, i64 1
  %spmtl = load i64, ptr %spmtlp, align 8
  %spmdst = getelementptr [16 x i64], ptr %spm_args, i64 0, i64 %spmi
  store i64 %spmhd, ptr %spmdst, align 8
  %spmi1 = add i64 %spmi, 1
  br label %spm_loop
spm_go:
  %spm_pid = call i64 @proc_spawn(ptr %proc, i64 %a0, i64 %a1, i64 %spmi, ptr %spm_args)
  %spm_ref = call i64 @proc_make_ref()
  %spm_mr = call i64 @proc_monitor(ptr %proc, i64 %spm_pid, i64 %spm_ref)
  %spm_tup = call i64 @make_tuple2(ptr %proc, i64 %spm_pid, i64 %spm_ref)
  ret i64 %spm_tup

c_otp_spopt:
  %is_spo = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_spopt, i64 9)
  br i1 %is_spo, label %b_spopt, label %c_otp_alias
b_spopt:
  ; spawn_opt(Fun, Opts) or spawn_opt(Mod, Fun, Args, Opts)
  %x3p_so = getelementptr %struct.Process, ptr %proc, i32 0, i32 30, i64 3
  %a3_so = load i64, ptr %x3p_so, align 8
  %spo_args = alloca [16 x i64], align 8
  %spo_is2 = icmp eq i64 %arity, 2
  br i1 %spo_is2, label %spo_fun2, label %spo_aloop
spo_fun2:
  store i64 %a0, ptr %spo_args, align 8
  br label %spo_chk_opts
spo_aloop:
  %spoc = phi i64 [ %a2, %b_spopt ], [ %spotl, %spo_astep ]
  %spoi = phi i64 [ 0, %b_spopt ], [ %spoi1, %spo_astep ]
  %spopt = and i64 %spoc, 3
  %spoisl = icmp eq i64 %spopt, 1
  br i1 %spoisl, label %spo_astep, label %spo_chk_opts
spo_astep:
  %spoa = and i64 %spoc, -4
  %spop = inttoptr i64 %spoa to ptr
  %spohd = load i64, ptr %spop, align 8
  %spotlp = getelementptr i64, ptr %spop, i64 1
  %spotl = load i64, ptr %spotlp, align 8
  %spodst = getelementptr [16 x i64], ptr %spo_args, i64 0, i64 %spoi
  store i64 %spohd, ptr %spodst, align 8
  %spoi1 = add i64 %spoi, 1
  br label %spo_aloop
spo_chk_opts:
  %spo_m_use = phi i64 [ 1291, %spo_fun2 ], [ %a0, %spo_aloop ]
  %spo_f_use = phi i64 [ 0, %spo_fun2 ], [ %a1, %spo_aloop ]
  %spo_n_use = phi i64 [ 1, %spo_fun2 ], [ %spoi, %spo_aloop ]
  %spo_opts  = phi i64 [ %a1, %spo_fun2 ], [ %a3_so, %spo_aloop ]
  %spo_link = alloca i64, align 8
  %spo_mon  = alloca i64, align 8
  store i64 0, ptr %spo_link, align 8
  store i64 0, ptr %spo_mon, align 8
  %spo_lk_a = call i64 @atom_intern(ptr @.f_link, i64 4)
  %spo_mn_a = call i64 @atom_intern(ptr @.f_mon, i64 7)
  br label %spo_oloop
spo_oloop:
  %sooc = phi i64 [ %spo_opts, %spo_chk_opts ], [ %sootl, %spo_onext ]
  %soopt = and i64 %sooc, 3
  %sooisl = icmp eq i64 %soopt, 1
  br i1 %sooisl, label %spo_obody, label %spo_exec
spo_obody:
  %sooa = and i64 %sooc, -4
  %soop = inttoptr i64 %sooa to ptr
  %soohd = load i64, ptr %soop, align 8
  %sootlp = getelementptr i64, ptr %soop, i64 1
  %sootl = load i64, ptr %sootlp, align 8
  %so_isl = icmp eq i64 %soohd, %spo_lk_a
  br i1 %so_isl, label %spo_setl, label %spo_chkm
spo_setl:
  store i64 1, ptr %spo_link, align 8
  br label %spo_onext
spo_chkm:
  %so_ism = icmp eq i64 %soohd, %spo_mn_a
  br i1 %so_ism, label %spo_setm, label %spo_onext
spo_setm:
  store i64 1, ptr %spo_mon, align 8
  br label %spo_onext
spo_onext:
  br label %spo_oloop
spo_exec:
  %spo_pid = call i64 @proc_spawn(ptr %proc, i64 %spo_m_use, i64 %spo_f_use, i64 %spo_n_use, ptr %spo_args)
  %do_slk = load i64, ptr %spo_link, align 8
  %slk_nz = icmp ne i64 %do_slk, 0
  br i1 %slk_nz, label %spo_do_link, label %spo_after_link
spo_do_link:
  %slk_r = call i64 @proc_link(ptr %proc, i64 %spo_pid)
  br label %spo_after_link
spo_after_link:
  %do_smn = load i64, ptr %spo_mon, align 8
  %smn_nz = icmp ne i64 %do_smn, 0
  br i1 %smn_nz, label %spo_do_mon, label %spo_ret_pid
spo_do_mon:
  %smn_ref = call i64 @proc_make_ref()
  %smn_r = call i64 @proc_monitor(ptr %proc, i64 %spo_pid, i64 %smn_ref)
  %smn_tup = call i64 @make_tuple2(ptr %proc, i64 %spo_pid, i64 %smn_ref)
  ret i64 %smn_tup
spo_ret_pid:
  ret i64 %spo_pid

c_otp_alias:
  %is_al = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_alias, i64 5)
  br i1 %is_al, label %b_alias, label %c_otp_unalias
b_alias:
  %al_ref = call i64 @proc_make_ref()
  %al_sp = getelementptr %struct.Process, ptr %proc, i32 0, i32 0
  %al_self = load i64, ptr %al_sp, align 8
  call void @alias_register(i64 %al_ref, i64 %al_self)
  ret i64 %al_ref

c_otp_unalias:
  %is_ual = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_unalias, i64 7)
  br i1 %is_ual, label %b_unalias, label %c_otp_get
b_unalias:
  call void @alias_remove(i64 %a0)
  ret i64 75 ; true

c_otp_get:
  %is_pget = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_get, i64 3)
  br i1 %is_pget, label %b_pget, label %c_otp_put
b_pget:
  %pg_is0 = icmp eq i64 %arity, 0
  br i1 %pg_is0, label %b_pget0, label %b_pget1
b_pget0:
  %pg0_r = call i64 @proc_dict_get_all(ptr %proc)
  ret i64 %pg0_r
b_pget1:
  %pg1_r = call i64 @proc_dict_get(ptr %proc, i64 %a0)
  ret i64 %pg1_r

c_otp_put:
  %is_pput = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_put, i64 3)
  br i1 %is_pput, label %b_pput, label %c_otp_erase
b_pput:
  %pp_r = call i64 @proc_dict_put(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %pp_r

c_otp_erase:
  %is_per = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_erase, i64 5)
  br i1 %is_per, label %b_perase, label %c_otp_procs
b_perase:
  %pe_is0 = icmp eq i64 %arity, 0
  br i1 %pe_is0, label %b_pget0, label %b_per1
b_per1:
  %pe1_r = call i64 @proc_dict_erase(ptr %proc, i64 %a0)
  ret i64 %pe1_r

c_otp_procs:
  %is_prs = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_procs, i64 9)
  br i1 %is_prs, label %b_procs, label %c_otp_regd
b_procs:
  %prs_r = call i64 @proc_list_all(ptr %proc)
  ret i64 %prs_r

c_otp_regd:
  %is_rgd = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_regd, i64 10)
  br i1 %is_rgd, label %b_regd, label %c_otp_pinfo
b_regd:
  %rgd_r = call i64 @proc_registered_all(ptr %proc)
  ret i64 %rgd_r

c_otp_pinfo:
  %is_pinf = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_pinfo, i64 12)
  br i1 %is_pinf, label %b_pinfo, label %c_otp_glead
b_pinfo:
  %pi_target = call ptr @proc_lookup(i64 %a0)
  %pi_alive = icmp ne ptr %pi_target, null
  br i1 %pi_alive, label %b_pinfo_ar, label %b_pinfo_undef
b_pinfo_undef:
  ret i64 267 ; undefined
b_pinfo_ar:
  %pi_is1 = icmp eq i64 %arity, 1
  br i1 %pi_is1, label %b_pinfo_1, label %b_pinfo_go
b_pinfo_1:
  %pi1_r = call i64 @sys_process_info_1(ptr %proc, ptr %pi_target)
  ret i64 %pi1_r
b_pinfo_go:
  %pi_kl = alloca i64, align 8
  %pi_kn = call ptr @atom_name(i64 %a1, ptr %pi_kl)
  %pi_klen = load i64, ptr %pi_kl, align 8
  %pi_is_d = call i1 @streq(ptr %pi_kn, i64 %pi_klen, ptr @.s_dict, i64 10)
  br i1 %pi_is_d, label %b_pinfo_dict, label %b_pinfo_chk_rn
b_pinfo_dict:
  %pi_dv = call i64 @proc_dict_get_all(ptr %pi_target)
  %pi_dt = call i64 @make_tuple2(ptr %proc, i64 %a1, i64 %pi_dv)
  ret i64 %pi_dt
b_pinfo_chk_rn:
  %pi_is_rn = call i1 @streq(ptr %pi_kn, i64 %pi_klen, ptr @.s_regname, i64 15)
  br i1 %pi_is_rn, label %b_pinfo_rn, label %b_pinfo_other
b_pinfo_rn:
  %pi_rlist = call i64 @proc_registered_all(ptr %proc)
  br label %pi_rn_loop
pi_rn_loop:
  %pi_rc = phi i64 [ %pi_rlist, %b_pinfo_rn ], [ %pi_rtl, %pi_rn_next ]
  %pi_rpt = and i64 %pi_rc, 3
  %pi_rcons = icmp eq i64 %pi_rpt, 1
  br i1 %pi_rcons, label %pi_rn_step, label %pi_rn_none
pi_rn_step:
  %pi_ra = and i64 %pi_rc, -4
  %pi_rp = inttoptr i64 %pi_ra to ptr
  %pi_rnm = load i64, ptr %pi_rp, align 8
  %pi_rtlp = getelementptr i64, ptr %pi_rp, i64 1
  %pi_rtl = load i64, ptr %pi_rtlp, align 8
  %pi_rpid = call i64 @proc_whereis(i64 %pi_rnm)
  %pi_rmatch = icmp eq i64 %pi_rpid, %a0
  br i1 %pi_rmatch, label %pi_rn_found, label %pi_rn_next
pi_rn_next:
  br label %pi_rn_loop
pi_rn_found:
  %pi_rnt = call i64 @make_tuple2(ptr %proc, i64 %a1, i64 %pi_rnm)
  ret i64 %pi_rnt
pi_rn_none:
  ret i64 59 ; []
b_pinfo_other:
  %pi_ot = call i64 @make_tuple2(ptr %proc, i64 %a1, i64 59)
  ret i64 %pi_ot

c_otp_glead:
  %is_gl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_glead, i64 12)
  br i1 %is_gl, label %b_glead, label %c_otp_saft
b_glead:
  %gl_is0 = icmp eq i64 %arity, 0
  br i1 %gl_is0, label %b_self, label %ret_true

c_otp_saft:
  %is_sa = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_saft, i64 10)
  %is_st = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_stmr, i64 11)
  %is_tmr = or i1 %is_sa, %is_st
  br i1 %is_tmr, label %b_tmr, label %c_otp_ctmr
b_tmr:
  %tm_ms = ashr i64 %a0, 4
  %tm_ref = call i64 @proc_make_ref()
  %tm_r = call i64 @proc_send_after(i64 %tm_ms, i64 %a1, i64 %a2, i64 %tm_ref)
  ret i64 %tm_r

c_otp_ctmr:
  %is_ct = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ctmr, i64 12)
  br i1 %is_ct, label %b_ctmr, label %c_otp_node
b_ctmr:
  %ct_r = call i64 @proc_cancel_timer(i64 %a0)
  %ct_is2 = icmp eq i64 %arity, 2
  %ct_ret = select i1 %ct_is2, i64 139, i64 %ct_r
  ret i64 %ct_ret

c_otp_node:
  %is_nd = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_node, i64 4)
  br i1 %is_nd, label %b_node, label %c_otp_nodes
b_node:
  %nd_a = call i64 @atom_intern(ptr @.s_nonode, i64 13)
  ret i64 %nd_a

c_otp_nodes:
  %is_nds = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_nodes, i64 5)
  br i1 %is_nds, label %b_nodes, label %c_otp_isref
b_nodes:
  ret i64 59 ; []

c_otp_isref:
  %is_ir = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isref, i64 12)
  br i1 %is_ir, label %b_isref, label %c_otp_ismk
b_isref:
  %ir_m = and i64 %a0, 63
  %ir_ok = icmp eq i64 %ir_m, 43
  %ir_r = select i1 %ir_ok, i64 75, i64 11
  ret i64 %ir_r

c_otp_ismk:
  %is_imk = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ismkey, i64 10)
  br i1 %is_imk, label %b_miskey, label %c_otp_mget

c_otp_mget:
  %is_mg2 = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mget, i64 7)
  br i1 %is_mg2, label %b_mget, label %c_otp_l2ea

c_otp_l2ea:
  %is_l2ea = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_l2ea, i64 21)
  br i1 %is_l2ea, label %b_l2a, label %c_otp_modld

c_otp_modld:
  %is_mld = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_modld, i64 13)
  br i1 %is_mld, label %b_modld, label %c_otp_mkfun
b_modld:
  %mld_p = call ptr @beam_find_loaded_module(i64 %a0)
  %mld_ok = icmp ne ptr %mld_p, null
  %mld_r = select i1 %mld_ok, i64 75, i64 11
  ret i64 %mld_r

c_otp_mkfun:
  %is_mkf = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mkfun, i64 8)
  br i1 %is_mkf, label %b_mkfun, label %c_otp_gc
b_mkfun:
  %mkf_ar = ashr i64 %a2, 4
  %mkf_exp = call ptr @beam_find_export(i64 %a0, i64 %a1, i64 %mkf_ar)
  %mkf_ok = icmp ne ptr %mkf_exp, null
  br i1 %mkf_ok, label %b_mkfun_load, label %b_mkfun_build
b_mkfun_load:
  %mkf_cp_p = getelementptr i64, ptr %mkf_exp, i64 5 ; Export.code_ptr (+40)
  %mkf_cp_v = load i64, ptr %mkf_cp_p, align 8
  br label %b_mkfun_build
b_mkfun_build:
  %mkf_cp = phi i64 [ %mkf_cp_v, %b_mkfun_load ], [ 0, %b_mkfun ]
  %mkf_obj = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 148, ptr %mkf_obj, align 8 ; (2<<6)|20 = 148
  %mkf_p1 = getelementptr i64, ptr %mkf_obj, i64 1
  %mkf_p2 = getelementptr i64, ptr %mkf_obj, i64 2
  store i64 %mkf_ar, ptr %mkf_p1, align 8 ; num_free=0, fun_arity=mkf_ar
  store i64 %mkf_cp, ptr %mkf_p2, align 8
  %mkf_i = ptrtoint ptr %mkf_obj to i64
  %mkf_t = or i64 %mkf_i, 2
  ret i64 %mkf_t

c_otp_gc:
  %is_gc = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_gc, i64 15)
  br i1 %is_gc, label %b_do_gc, label %c_otp_trace
b_do_gc:
  %gc_rc = call i64 @gc_reclaim_copy(ptr %proc, i64 0, i64 0)
  ret i64 75 ; true

c_otp_trace:
  %is_tr = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_trace, i64 5)
  br i1 %is_tr, label %b_trace, label %c_otp_tracep
b_trace:
  %btr_res = call i64 @sys_trace(ptr %proc, i64 %a0, i64 %a1, i64 %a2)
  ret i64 %btr_res

c_otp_tracep:
  %is_trp = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_tracep, i64 13)
  br i1 %is_trp, label %b_tracep, label %c_otp_f2b
b_tracep:
  ret i64 31 ; small int 1

c_otp_f2b:
  %is_f2b = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_f2b, i64 15)
  br i1 %is_f2b, label %b_f2b, label %c_otp_f2l
b_f2b:
  %f2b_r = call i64 @sys_float_to_str(ptr %proc, i64 %a0, i64 %a1, i1 true)
  ret i64 %f2b_r

c_otp_f2l:
  %is_f2l = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_f2l, i64 13)
  br i1 %is_f2l, label %b_f2l, label %c_otp_b2f
b_f2l:
  %f2l_r = call i64 @sys_float_to_str(ptr %proc, i64 %a0, i64 %a1, i1 false)
  ret i64 %f2l_r

c_otp_b2f:
  %is_b2f = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_b2f, i64 15)
  %is_l2f = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_l2f, i64 13)
  %is_s2f = or i1 %is_b2f, %is_l2f
  br i1 %is_s2f, label %b_s2f, label %c_otp_oport
b_s2f:
  %s2f_r = call i64 @sys_str_to_float(ptr %proc, i64 %a0)
  ret i64 %s2f_r

c_otp_oport:
  %is_op = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_oport, i64 9)
  br i1 %is_op, label %b_oport, label %c_otp_pclose
b_oport:
  %op_r = call i64 @sys_open_port(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %op_r

c_otp_pclose:
  %is_pcl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_pclose, i64 10)
  br i1 %is_pcl, label %b_pclose, label %c_otp_pcmd
b_pclose:
  %pcl_r = call i64 @sys_port_close(ptr %proc, i64 %a0)
  ret i64 %pcl_r

c_otp_pcmd:
  %is_pcmd = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_pcmd, i64 12)
  br i1 %is_pcmd, label %b_pcmd, label %c_otp_pctl
b_pcmd:
  %pcmd_r = call i64 @sys_port_command(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %pcmd_r

c_otp_pctl:
  %is_pctl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_pctl, i64 12)
  br i1 %is_pctl, label %b_pctl, label %c_otp_ptinfo
b_pctl:
  %pctl_r = call i64 @sys_port_control(ptr %proc, i64 %a0, i64 %a1, i64 %a2)
  ret i64 %pctl_r

c_otp_ptinfo:
  %is_ptinfo = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ptinfo, i64 9)
  br i1 %is_ptinfo, label %b_ptinfo, label %c_otp_ports
b_ptinfo:
  %ptinfo_r = call i64 @sys_port_info(ptr %proc, i64 %a0, i64 %a1, i64 %arity)
  ret i64 %ptinfo_r

c_otp_ports:
  %is_ports = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ports, i64 5)
  br i1 %is_ports, label %b_ports, label %c_otp_loadnif
b_ports:
  %ports_r = call i64 @sys_ports(ptr %proc)
  ret i64 %ports_r

c_otp_loadnif:
  %is_lnif = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_loadnif, i64 8)
  br i1 %is_lnif, label %b_loadnif, label %c_otp_float
b_loadnif:
  %lnif_r = call i64 @sys_load_nif(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %lnif_r

c_otp_float:
  %is_flt = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_float, i64 5)
  br i1 %is_flt, label %b_float, label %c_otp_splitb
b_float:
  %flt_isn = call i64 @term_is_number(i64 %a0)
  %flt_ok = icmp ne i64 %flt_isn, 0
  br i1 %flt_ok, label %b_float_go, label %badarg
b_float_go:
  %flt_d = call double @term_to_double(i64 %a0)
  %flt_fin = call i1 @bif_is_finite(double %flt_d)
  br i1 %flt_fin, label %b_float_mk, label %badarg
b_float_mk:
  %flt_r = call i64 @term_make_float(ptr %proc, double %flt_d)
  ret i64 %flt_r

c_otp_splitb:
  %is_spb = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_splitb, i64 12)
  br i1 %is_spb, label %b_splitb, label %c_otp_l2bs
b_splitb:
  %spb_pt = and i64 %a0, 3
  %spb_isb = icmp eq i64 %spb_pt, 2
  %spb_im = and i64 %a1, 15
  %spb_isi = icmp eq i64 %spb_im, 15
  %spb_ok0 = and i1 %spb_isb, %spb_isi
  br i1 %spb_ok0, label %b_splitb_hdr, label %badarg
b_splitb_hdr:
  %spb_a = and i64 %a0, -4
  %spb_p = inttoptr i64 %spb_a to ptr
  %spb_h = load i64, ptr %spb_p, align 8
  %spb_sub = and i64 %spb_h, 63
  %spb_b1 = icmp eq i64 %spb_sub, 32
  %spb_b2 = icmp eq i64 %spb_sub, 40
  %spb_isbin = or i1 %spb_b1, %spb_b2
  br i1 %spb_isbin, label %b_splitb_len, label %badarg
b_splitb_len:
  %spb_bp = getelementptr i64, ptr %spb_p, i64 1
  %spb_bits = load i64, ptr %spb_bp, align 8
  %spb_rem = and i64 %spb_bits, 7
  %spb_al = icmp eq i64 %spb_rem, 0
  %spb_blen = lshr i64 %spb_bits, 3
  %spb_pos = ashr i64 %a1, 4
  %spb_ge0 = icmp sge i64 %spb_pos, 0
  %spb_le = icmp sle i64 %spb_pos, %spb_blen
  %spb_r0 = and i1 %spb_al, %spb_ge0
  %spb_rok = and i1 %spb_r0, %spb_le
  br i1 %spb_rok, label %b_splitb_go, label %badarg
b_splitb_go:
  %spb_d1 = call ptr @term_bin_data(i64 %a0)
  %spb_bin1 = call i64 @term_make_bin(ptr %proc, ptr %spb_d1, i64 %spb_pos)
  %spb_d2_base = call ptr @term_bin_data(i64 %a0)
  %spb_d2 = getelementptr i8, ptr %spb_d2_base, i64 %spb_pos
  %spb_len2 = sub i64 %spb_blen, %spb_pos
  %spb_bin2 = call i64 @term_make_bin(ptr %proc, ptr %spb_d2, i64 %spb_len2)
  %spb_t = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %spb_t, align 8
  %spb_t1 = getelementptr i64, ptr %spb_t, i64 1
  %spb_t2 = getelementptr i64, ptr %spb_t, i64 2
  store i64 %spb_bin1, ptr %spb_t1, align 8
  store i64 %spb_bin2, ptr %spb_t2, align 8
  %spb_ti = ptrtoint ptr %spb_t to i64
  %spb_res = or i64 %spb_ti, 2
  ret i64 %spb_res

c_otp_l2bs:
  %is_l2bs = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_l2bs, i64 17)
  br i1 %is_l2bs, label %b_l2bs, label %c_otp_mem
b_l2bs:
  %l2bs_r = call i64 @sys_list_to_bitstring(ptr %proc, i64 %a0)
  ret i64 %l2bs_r

c_otp_mem:
  %is_mem = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_memory, i64 6)
  br i1 %is_mem, label %b_mem, label %c_otp_stats
b_mem:
  %mem_r = call i64 @sys_memory(ptr %proc, i64 %arity, i64 %a0)
  ret i64 %mem_r

c_otp_stats:
  %is_stats = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_stats, i64 10)
  br i1 %is_stats, label %b_stats, label %c_otp_sysmon
b_stats:
  %stats_r = call i64 @sys_statistics(ptr %proc, i64 %a0)
  ret i64 %stats_r

c_otp_sysmon:
  %is_sysm = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_sysmon, i64 14)
  br i1 %is_sysm, label %b_sysmon, label %c_otp_crc32
b_sysmon:
  %sysm_r = call i64 @sys_system_monitor(ptr %proc, i64 %arity, i64 %a0, i64 %a1)
  ret i64 %sysm_r

c_otp_crc32:
  %is_crc = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_crc32, i64 5)
  br i1 %is_crc, label %b_crc32, label %c_otp_adler32
b_crc32:
  %crc_r = call i64 @sys_crc32(ptr %proc, i64 %arity, i64 %a0, i64 %a1)
  ret i64 %crc_r

c_otp_adler32:
  %is_adl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_adler32, i64 7)
  br i1 %is_adl, label %b_adler32, label %c_otp_md5i
b_adler32:
  %adl_r = call i64 @sys_adler32(ptr %proc, i64 %arity, i64 %a0, i64 %a1)
  ret i64 %adl_r

c_otp_md5i:
  %is_md5i = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_md5i, i64 8)
  br i1 %is_md5i, label %b_md5i, label %c_otp_md5u
b_md5i:
  %md5i_r = call i64 @term_make_bin(ptr %proc, ptr null, i64 0)
  ret i64 %md5i_r

c_otp_md5u:
  %is_md5u = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_md5u, i64 10)
  br i1 %is_md5u, label %b_md5u, label %c_otp_md5f
b_md5u:
  %md5u_r = call i64 @sys_md5_update(ptr %proc, i64 %a0, i64 %a1)
  ret i64 %md5u_r

c_otp_md5f:
  %is_md5f = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_md5f, i64 9)
  br i1 %is_md5f, label %b_md5f, label %c_otp_isalive
b_md5f:
  %md5f_r = call i64 @sys_md5(ptr %proc, i64 %a0)
  ret i64 %md5f_r

c_otp_isalive:
  %is_alv = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isalive, i64 8)
  br i1 %is_alv, label %b_isalive, label %c_otp_phash
b_isalive:
  ret i64 11 ; false

c_otp_phash:
  %is_ph = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_phash, i64 5)
  br i1 %is_ph, label %b_phash, label %c_otp_uniqint
b_phash:
  %ph_im = and i64 %a1, 15
  %ph_isi = icmp eq i64 %ph_im, 15
  br i1 %ph_isi, label %b_phash_chk, label %badarg
b_phash_chk:
  %ph_rng = ashr i64 %a1, 4
  %ph_pos = icmp sgt i64 %ph_rng, 0
  br i1 %ph_pos, label %b_phash_go, label %badarg
b_phash_go:
  %ph_etf = call i64 @etf_term_to_binary(ptr %proc, i64 %a0)
  %ph_crc_t = call i64 @sys_crc32(ptr %proc, i64 1, i64 %ph_etf, i64 0)
  %ph_h = ashr i64 %ph_crc_t, 4
  %ph_m = urem i64 %ph_h, %ph_rng
  %ph_1 = add i64 %ph_m, 1
  %ph_sh = shl i64 %ph_1, 4
  %ph_t = or i64 %ph_sh, 15
  ret i64 %ph_t

c_otp_uniqint:
  %is_ui = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_uniqint, i64 14)
  br i1 %is_ui, label %b_uniqint, label %c_otp_systime
b_uniqint:
  %ui_r = call i64 @sys_unique_integer(ptr %proc, i64 %arity, i64 %a0)
  ret i64 %ui_r

c_otp_systime:
  %is_sti = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_systime, i64 11)
  br i1 %is_sti, label %b_systime, label %c_otp_timeoff
b_systime:
  %sti_r = call i64 @sys_system_time(ptr %proc, i64 %arity, i64 %a0)
  ret i64 %sti_r

c_otp_timeoff:
  %is_toff = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_timeoff, i64 11)
  br i1 %is_toff, label %b_timeoff, label %c_otp_convtu
b_timeoff:
  %toff_r = call i64 @sys_time_offset(ptr %proc, i64 %arity, i64 %a0)
  ret i64 %toff_r

c_otp_convtu:
  %is_ctu = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_convtu, i64 17)
  br i1 %is_ctu, label %b_convtu, label %c_otp_tstamp
b_convtu:
  %ctu_r = call i64 @sys_convert_time_unit(ptr %proc, i64 %a0, i64 %a1, i64 %a2)
  ret i64 %ctu_r

c_otp_tstamp:
  %is_ts = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_tstamp, i64 9)
  br i1 %is_ts, label %b_tstamp, label %c_otp_i2iov
b_tstamp:
  %ts_r = call i64 @sys_timestamp(ptr %proc)
  ret i64 %ts_r

c_otp_i2iov:
  %is_i2v = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_i2iov, i64 15)
  br i1 %is_i2v, label %b_i2iov, label %c_otp_sublst
b_i2iov:
  %i2v_r = call i64 @sys_iolist_to_iovec(ptr %proc, i64 %a0)
  ret i64 %i2v_r

c_otp_sublst:
  %is_sl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_sublst, i64 2)
  br i1 %is_sl, label %b_sublst, label %c_size
b_sublst:
  ; Simple A -- B: filter elements of A not in B
  br label %sl_loop
sl_loop:
  %slc = phi i64 [ %a0, %b_sublst ], [ %sltl, %sl_cont ]
  %slacc = phi i64 [ 59, %b_sublst ], [ %slacc_n, %sl_cont ]
  %slpt = and i64 %slc, 3
  %slisl = icmp eq i64 %slpt, 1
  br i1 %slisl, label %sl_body, label %sl_done
sl_body:
  %slba = and i64 %slc, -4
  %slbp = inttoptr i64 %slba to ptr
  %slhd = load i64, ptr %slbp, align 8
  %sltlp = getelementptr i64, ptr %slbp, i64 1
  %sltl = load i64, ptr %sltlp, align 8
  ; Check if slhd is in a1
  br label %sl_in_loop
sl_in_loop:
  %sic = phi i64 [ %a1, %sl_body ], [ %sitl, %sl_in_next ]
  %sipt = and i64 %sic, 3
  %siisl = icmp eq i64 %sipt, 1
  br i1 %siisl, label %sl_in_body, label %sl_keep
sl_in_body:
  %sia = and i64 %sic, -4
  %sip = inttoptr i64 %sia to ptr
  %sihd = load i64, ptr %sip, align 8
  %sitlp = getelementptr i64, ptr %sip, i64 1
  %sitl = load i64, ptr %sitlp, align 8
  %sieq = call i64 @term_eq_exact(i64 %slhd, i64 %sihd)
  %sihit = icmp ne i64 %sieq, 0
  br i1 %sihit, label %sl_cont, label %sl_in_next
sl_in_next:
  br label %sl_in_loop
sl_keep:
  %slacc_k = call i64 @term_make_cons(ptr %proc, i64 %slhd, i64 %slacc)
  br label %sl_cont
sl_cont:
  %slacc_n = phi i64 [ %slacc, %sl_in_body ], [ %slacc_k, %sl_keep ]
  br label %sl_loop
sl_done:
  %sl_res = call i64 @list_reverse2(ptr %proc, i64 %slacc, i64 59)
  ret i64 %sl_res

c_size:
  %is_sz = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_size, i64 4)
  br i1 %is_sz, label %b_size, label %c_appel
b_size:
  %sz_pt = and i64 %a0, 3
  %sz_isb = icmp eq i64 %sz_pt, 2
  br i1 %sz_isb, label %b_size_hdr, label %badarg
b_size_hdr:
  %sz_a = and i64 %a0, -4
  %sz_p = inttoptr i64 %sz_a to ptr
  %sz_h = load i64, ptr %sz_p, align 8
  %sz_sub = and i64 %sz_h, 63
  %sz_ist = icmp eq i64 %sz_sub, 0
  br i1 %sz_ist, label %b_size_tup, label %b_size_chk_bin
b_size_tup:
  %sz_tn = lshr i64 %sz_h, 6
  %sz_tsh = shl i64 %sz_tn, 4
  %sz_tr = or i64 %sz_tsh, 15
  ret i64 %sz_tr
b_size_chk_bin:
  %sz_isbin1 = icmp eq i64 %sz_sub, 32
  %sz_isbin2 = icmp eq i64 %sz_sub, 40
  %sz_isbin = or i1 %sz_isbin1, %sz_isbin2
  br i1 %sz_isbin, label %b_size_bin, label %badarg
b_size_bin:
  %sz_bp = getelementptr i64, ptr %sz_p, i64 1
  %sz_bits = load i64, ptr %sz_bp, align 8
  %sz_bytes = lshr i64 %sz_bits, 3
  %sz_bsh = shl i64 %sz_bytes, 4
  %sz_br = or i64 %sz_bsh, 15
  ret i64 %sz_br

c_appel:
  %is_appel = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_appel, i64 14)
  br i1 %is_appel, label %b_appel, label %c_insel
b_appel:
  %ae_pt = and i64 %a0, 3
  %ae_isb = icmp eq i64 %ae_pt, 2
  br i1 %ae_isb, label %b_appel_chk, label %badarg
b_appel_chk:
  %ae_a = and i64 %a0, -4
  %ae_p = inttoptr i64 %ae_a to ptr
  %ae_h = load i64, ptr %ae_p, align 8
  %ae_sub = and i64 %ae_h, 63
  %ae_ist = icmp eq i64 %ae_sub, 0
  br i1 %ae_ist, label %b_appel_ok, label %badarg
b_appel_ok:
  %ae_n = lshr i64 %ae_h, 6
  %ae_n1 = add i64 %ae_n, 1
  %ae_w = add i64 %ae_n1, 1
  %ae_new = call ptr @heap_alloc(ptr %proc, i64 %ae_w)
  %ae_nh = shl i64 %ae_n1, 6
  store i64 %ae_nh, ptr %ae_new, align 8
  %ae_cp_bytes = shl i64 %ae_n, 3
  %ae_src1 = getelementptr i64, ptr %ae_p, i64 1
  %ae_dst1 = getelementptr i64, ptr %ae_new, i64 1
  call void @xbeam_memcpy(ptr %ae_dst1, ptr %ae_src1, i64 %ae_cp_bytes)
  %ae_last = getelementptr i64, ptr %ae_new, i64 %ae_n1
  store i64 %a1, ptr %ae_last, align 8
  %ae_oi = ptrtoint ptr %ae_new to i64
  %ae_ot = or i64 %ae_oi, 2
  ret i64 %ae_ot

c_insel:
  %is_insel = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_insel, i64 14)
  br i1 %is_insel, label %b_insel, label %c_delel
b_insel:
  ; insert_element(Index, Tuple, Term)
  %ie_it = and i64 %a0, 15
  %ie_iok = icmp eq i64 %ie_it, 15
  %ie_pt = and i64 %a1, 3
  %ie_bok = icmp eq i64 %ie_pt, 2
  %ie_pre = and i1 %ie_iok, %ie_bok
  br i1 %ie_pre, label %b_insel_chk, label %badarg
b_insel_chk:
  %ie_idx = ashr i64 %a0, 4
  %ie_a = and i64 %a1, -4
  %ie_p = inttoptr i64 %ie_a to ptr
  %ie_h = load i64, ptr %ie_p, align 8
  %ie_sub = and i64 %ie_h, 63
  %ie_ist = icmp eq i64 %ie_sub, 0
  %ie_n = lshr i64 %ie_h, 6
  %ie_n1 = add i64 %ie_n, 1
  %ie_ok1 = icmp sge i64 %ie_idx, 1
  %ie_ok2 = icmp sle i64 %ie_idx, %ie_n1
  %ie_ok12 = and i1 %ie_ok1, %ie_ok2
  %ie_ok = and i1 %ie_ist, %ie_ok12
  br i1 %ie_ok, label %b_insel_ok, label %badarg
b_insel_ok:
  %ie_w = add i64 %ie_n1, 1
  %ie_new = call ptr @heap_alloc(ptr %proc, i64 %ie_w)
  %ie_nh = shl i64 %ie_n1, 6
  store i64 %ie_nh, ptr %ie_new, align 8
  ; Copy prefix [1 .. idx-1]
  %ie_pre_cnt = sub i64 %ie_idx, 1
  %ie_pre_bytes = shl i64 %ie_pre_cnt, 3
  %ie_src1 = getelementptr i64, ptr %ie_p, i64 1
  %ie_dst1 = getelementptr i64, ptr %ie_new, i64 1
  call void @xbeam_memcpy(ptr %ie_dst1, ptr %ie_src1, i64 %ie_pre_bytes)
  ; Store new element at idx
  %ie_slot = getelementptr i64, ptr %ie_new, i64 %ie_idx
  store i64 %a2, ptr %ie_slot, align 8
  ; Copy suffix [idx .. n] -> [idx+1 .. n+1]
  %ie_suf_cnt = sub i64 %ie_n1, %ie_idx
  %ie_suf_bytes = shl i64 %ie_suf_cnt, 3
  %ie_ssrc = getelementptr i64, ptr %ie_p, i64 %ie_idx
  %ie_idx1 = add i64 %ie_idx, 1
  %ie_sdst = getelementptr i64, ptr %ie_new, i64 %ie_idx1
  call void @xbeam_memcpy(ptr %ie_sdst, ptr %ie_ssrc, i64 %ie_suf_bytes)
  %ie_oi = ptrtoint ptr %ie_new to i64
  %ie_ot = or i64 %ie_oi, 2
  ret i64 %ie_ot

c_delel:
  %is_delel = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_delel, i64 14)
  br i1 %is_delel, label %b_delel, label %c_isrec
b_delel:
  ; delete_element(Index, Tuple)
  %de_it = and i64 %a0, 15
  %de_iok = icmp eq i64 %de_it, 15
  %de_pt = and i64 %a1, 3
  %de_bok = icmp eq i64 %de_pt, 2
  %de_pre = and i1 %de_iok, %de_bok
  br i1 %de_pre, label %b_delel_chk, label %badarg
b_delel_chk:
  %de_idx = ashr i64 %a0, 4
  %de_a = and i64 %a1, -4
  %de_p = inttoptr i64 %de_a to ptr
  %de_h = load i64, ptr %de_p, align 8
  %de_sub = and i64 %de_h, 63
  %de_ist = icmp eq i64 %de_sub, 0
  %de_n = lshr i64 %de_h, 6
  %de_ok1 = icmp sge i64 %de_idx, 1
  %de_ok2 = icmp sle i64 %de_idx, %de_n
  %de_ok12 = and i1 %de_ok1, %de_ok2
  %de_ok = and i1 %de_ist, %de_ok12
  br i1 %de_ok, label %b_delel_ok, label %badarg
b_delel_ok:
  %de_nm1 = sub i64 %de_n, 1
  %de_w = add i64 %de_nm1, 1
  %de_new = call ptr @heap_alloc(ptr %proc, i64 %de_w)
  %de_nh = shl i64 %de_nm1, 6
  store i64 %de_nh, ptr %de_new, align 8
  ; Copy prefix [1 .. idx-1]
  %de_pre_cnt = sub i64 %de_idx, 1
  %de_pre_bytes = shl i64 %de_pre_cnt, 3
  %de_src1 = getelementptr i64, ptr %de_p, i64 1
  %de_dst1 = getelementptr i64, ptr %de_new, i64 1
  call void @xbeam_memcpy(ptr %de_dst1, ptr %de_src1, i64 %de_pre_bytes)
  ; Copy suffix [idx+1 .. n] -> [idx .. n-1]
  %de_suf_cnt = sub i64 %de_n, %de_idx
  %de_suf_bytes = shl i64 %de_suf_cnt, 3
  %de_idx1 = add i64 %de_idx, 1
  %de_ssrc = getelementptr i64, ptr %de_p, i64 %de_idx1
  %de_sdst = getelementptr i64, ptr %de_new, i64 %de_idx
  call void @xbeam_memcpy(ptr %de_sdst, ptr %de_ssrc, i64 %de_suf_bytes)
  %de_oi = ptrtoint ptr %de_new to i64
  %de_ot = or i64 %de_oi, 2
  ret i64 %de_ot

c_isrec:
  %is_isrec = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isrec, i64 9)
  br i1 %is_isrec, label %b_isrec, label %c_ebpart
b_isrec:
  ; is_record(Term, RecordTag) or is_record(Term, RecordTag, Size)
  %ir_tt = and i64 %a1, 63
  %ir_tok = icmp eq i64 %ir_tt, 11 ; RecordTag must be atom
  br i1 %ir_tok, label %b_isrec_sz, label %badarg
b_isrec_sz:
  %ir_is3 = icmp eq i64 %arity, 3
  br i1 %ir_is3, label %b_isrec_chk_sz, label %b_isrec_tup
b_isrec_chk_sz:
  %ir_st = and i64 %a2, 15
  %ir_sok = icmp eq i64 %ir_st, 15
  %ir_sv = ashr i64 %a2, 4
  %ir_sge = icmp sge i64 %ir_sv, 0
  %ir_sv_ok = and i1 %ir_sok, %ir_sge
  br i1 %ir_sv_ok, label %b_isrec_tup, label %badarg
b_isrec_tup:
  %ir_pt = and i64 %a0, 3
  %ir_isb = icmp eq i64 %ir_pt, 2
  br i1 %ir_isb, label %b_isrec_hdr, label %ret_false
b_isrec_hdr:
  %ir_a = and i64 %a0, -4
  %ir_p = inttoptr i64 %ir_a to ptr
  %ir_h = load i64, ptr %ir_p, align 8
  %ir_sub = and i64 %ir_h, 63
  %ir_ist = icmp eq i64 %ir_sub, 0
  br i1 %ir_ist, label %b_isrec_ar, label %ret_false
b_isrec_ar:
  %ir_n = lshr i64 %ir_h, 6
  %ir_ge1 = icmp sge i64 %ir_n, 1
  br i1 %ir_ge1, label %b_isrec_chk_n, label %ret_false
b_isrec_chk_n:
  br i1 %ir_is3, label %b_isrec_eq_n, label %b_isrec_tag
b_isrec_eq_n:
  %ir_want = ashr i64 %a2, 4
  %ir_neq = icmp eq i64 %ir_n, %ir_want
  br i1 %ir_neq, label %b_isrec_tag, label %ret_false
b_isrec_tag:
  %ir_e1p = getelementptr i64, ptr %ir_p, i64 1
  %ir_e1 = load i64, ptr %ir_e1p, align 8
  %ir_teq = icmp eq i64 %ir_e1, %a1
  %ir_res = select i1 %ir_teq, i64 75, i64 11
  ret i64 %ir_res

c_ebpart:
  %is_ebpart = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_bpart, i64 11)
  br i1 %is_ebpart, label %b_ebpart, label %c_t2b
b_ebpart:
  ; binary_part(Bin, {Pos, Len}) or binary_part(Bin, Pos, Len)
  %ebp_pt = and i64 %a0, 3
  %ebp_isb = icmp eq i64 %ebp_pt, 2
  br i1 %ebp_isb, label %b_ebpart_bin, label %badarg
b_ebpart_bin:
  %ebp_a = and i64 %a0, -4
  %ebp_p = inttoptr i64 %ebp_a to ptr
  %ebp_h = load i64, ptr %ebp_p, align 8
  %ebp_sub = and i64 %ebp_h, 63
  %ebp_isbin1 = icmp eq i64 %ebp_sub, 32
  %ebp_isbin2 = icmp eq i64 %ebp_sub, 40
  %ebp_isbin = or i1 %ebp_isbin1, %ebp_isbin2
  br i1 %ebp_isbin, label %b_ebpart_ar, label %badarg
b_ebpart_ar:
  %ebp_is2 = icmp eq i64 %arity, 2
  br i1 %ebp_is2, label %b_ebpart_unp, label %b_ebpart_3
b_ebpart_unp:
  %ebp_tpt = and i64 %a1, 3
  %ebp_tisb = icmp eq i64 %ebp_tpt, 2
  br i1 %ebp_tisb, label %b_ebpart_unp2, label %badarg
b_ebpart_unp2:
  %ebp_ta = and i64 %a1, -4
  %ebp_tp = inttoptr i64 %ebp_ta to ptr
  %ebp_th = load i64, ptr %ebp_tp, align 8
  %ebp_tis2 = icmp eq i64 %ebp_th, 128
  br i1 %ebp_tis2, label %b_ebpart_unp3, label %badarg
b_ebpart_unp3:
  %ebp_p1 = getelementptr i64, ptr %ebp_tp, i64 1
  %ebp_p2 = getelementptr i64, ptr %ebp_tp, i64 2
  %ebp_pos_t2 = load i64, ptr %ebp_p1, align 8
  %ebp_len_t2 = load i64, ptr %ebp_p2, align 8
  br label %b_ebpart_chk
b_ebpart_3:
  br label %b_ebpart_chk
b_ebpart_chk:
  %ebp_pos_t = phi i64 [ %ebp_pos_t2, %b_ebpart_unp3 ], [ %a1, %b_ebpart_3 ]
  %ebp_len_t = phi i64 [ %ebp_len_t2, %b_ebpart_unp3 ], [ %a2, %b_ebpart_3 ]
  %ebp_pt0 = and i64 %ebp_pos_t, 15
  %ebp_lt0 = and i64 %ebp_len_t, 15
  %ebp_pok = icmp eq i64 %ebp_pt0, 15
  %ebp_lok = icmp eq i64 %ebp_lt0, 15
  %ebp_plok = and i1 %ebp_pok, %ebp_lok
  br i1 %ebp_plok, label %b_ebpart_bounds, label %badarg
b_ebpart_bounds:
  %ebp_pos = ashr i64 %ebp_pos_t, 4
  %ebp_len = ashr i64 %ebp_len_t, 4
  %ebp_bitsp = getelementptr i64, ptr %ebp_p, i64 1
  %ebp_bits = load i64, ptr %ebp_bitsp, align 8
  %ebp_bsz = lshr i64 %ebp_bits, 3
  %ebp_lneg = icmp slt i64 %ebp_len, 0
  %ebp_nstart = add i64 %ebp_pos, %ebp_len
  %ebp_nlen   = sub i64 0, %ebp_len
  %ebp_start  = select i1 %ebp_lneg, i64 %ebp_nstart, i64 %ebp_pos
  %ebp_rlen   = select i1 %ebp_lneg, i64 %ebp_nlen, i64 %ebp_len
  %ebp_end    = add i64 %ebp_start, %ebp_rlen
  %ebp_ok1 = icmp sge i64 %ebp_start, 0
  %ebp_ok2 = icmp sge i64 %ebp_rlen, 0
  %ebp_ok3 = icmp sle i64 %ebp_end, %ebp_bsz
  %ebp_ok12 = and i1 %ebp_ok1, %ebp_ok2
  %ebp_ok = and i1 %ebp_ok12, %ebp_ok3
  br i1 %ebp_ok, label %b_ebpart_alloc, label %badarg
b_ebpart_alloc:
  %ebp_dw0 = add i64 %ebp_rlen, 7
  %ebp_dw = lshr i64 %ebp_dw0, 3
  %ebp_totw = add i64 %ebp_dw, 2
  %ebp_obj = call ptr @heap_alloc(ptr %proc, i64 %ebp_totw)
  %ebp_har = add i64 %ebp_dw, 1
  %ebp_hsh = shl i64 %ebp_har, 6
  %ebp_nhdr = or i64 %ebp_hsh, 32
  store i64 %ebp_nhdr, ptr %ebp_obj, align 8
  %ebp_nbits = shl i64 %ebp_rlen, 3
  %ebp_nbp = getelementptr i64, ptr %ebp_obj, i64 1
  store i64 %ebp_nbits, ptr %ebp_nbp, align 8
  %ebp_src_base = call ptr @term_bin_data(i64 %a0)
  %ebp_src = getelementptr i8, ptr %ebp_src_base, i64 %ebp_start
  %ebp_dst = getelementptr i64, ptr %ebp_obj, i64 2
  call void @xbeam_memcpy(ptr %ebp_dst, ptr %ebp_src, i64 %ebp_rlen)
  %ebp_oi = ptrtoint ptr %ebp_obj to i64
  %ebp_ot = or i64 %ebp_oi, 2
  ret i64 %ebp_ot

c_t2b:
  %is_t2b = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_t2b, i64 14)
  br i1 %is_t2b, label %b_t2b, label %c_b2t
b_t2b:
  %t2b_r = call i64 @etf_term_to_binary(ptr %proc, i64 %a0)
  ret i64 %t2b_r

c_b2t:
  %is_b2t = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_b2t, i64 14)
  br i1 %is_b2t, label %b_b2t, label %c_md5
b_b2t:
  %b2t_pt = and i64 %a0, 3
  %b2t_isb = icmp eq i64 %b2t_pt, 2
  br i1 %b2t_isb, label %b_b2t_hdr, label %badarg
b_b2t_hdr:
  %b2t_a = and i64 %a0, -4
  %b2t_p = inttoptr i64 %b2t_a to ptr
  %b2t_h = load i64, ptr %b2t_p, align 8
  %b2t_sub = and i64 %b2t_h, 63
  %b2t_isbin1 = icmp eq i64 %b2t_sub, 32
  %b2t_isbin2 = icmp eq i64 %b2t_sub, 40
  %b2t_isbin = or i1 %b2t_isbin1, %b2t_isbin2
  br i1 %b2t_isbin, label %b_b2t_dec, label %badarg
b_b2t_dec:
  %b2t_bp = getelementptr i64, ptr %b2t_p, i64 1
  %b2t_bits = load i64, ptr %b2t_bp, align 8
  %b2t_len = lshr i64 %b2t_bits, 3
  %b2t_data = call ptr @term_bin_data(i64 %a0)
  %b2t_res = call i64 @beam_etf_decode(ptr %b2t_data, i64 %b2t_len)
  %b2t_ok = icmp ne i64 %b2t_res, 0
  br i1 %b2t_ok, label %b_b2t_ret, label %badarg
b_b2t_ret:
  ret i64 %b2t_res

c_md5:
  %is_md5 = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_md5, i64 3)
  br i1 %is_md5, label %b_md5, label %c_l2i
b_md5:
  %md5_r = call i64 @sys_md5(ptr %proc, i64 %a0)
  ret i64 %md5_r

c_l2i:
  %is_l2i = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_l2i, i64 15)
  br i1 %is_l2i, label %b_l2i, label %c_e_mget
c_e_mget:
  %is_emg = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mget, i64 7)
  br i1 %is_emg, label %b_mget, label %c_e_ismkey
c_e_ismkey:
  %is_eimk = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ismkey, i64 10)
  br i1 %is_eimk, label %b_miskey, label %c_b2a
c_b2a:
  %is_b2a  = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_b2a, i64 14)
  %is_b2ea = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_b2ea, i64 23)
  %is_any_b2a = or i1 %is_b2a, %is_b2ea
  br i1 %is_any_b2a, label %b_b2a, label %c_fnum
c_fnum:
  %is_flr = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_floor, i64 5)
  %is_cl  = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ceil, i64 4)
  %is_trn = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_trunc, i64 5)
  %is_rnd = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_round, i64 5)
  %fn_01 = or i1 %is_flr, %is_cl
  %fn_23 = or i1 %is_trn, %is_rnd
  %is_fn = or i1 %fn_01, %fn_23
  br i1 %is_fn, label %b_fnum, label %undef_err
b_fnum:
  %fn_m = and i64 %a0, 15
  %fn_sm = icmp eq i64 %fn_m, 15
  br i1 %fn_sm, label %b_fnum_ret_sm, label %b_fnum_flt
b_fnum_ret_sm:
  ret i64 %a0
b_fnum_flt:
  %fn_isn = call i64 @term_is_number(i64 %a0)
  %fn_ok = icmp ne i64 %fn_isn, 0
  br i1 %fn_ok, label %b_fnum_conv, label %badarg
b_fnum_conv:
  %fn_d = call double @term_to_double(i64 %a0)
  %fn_t = fptosi double %fn_d to i64
  %fn_tf = sitofp i64 %fn_t to double
  br i1 %is_flr, label %b_fnum_flr, label %b_fnum_chk_cl
b_fnum_flr:
  %flr_lt = fcmp olt double %fn_d, %fn_tf
  %flr_m1 = sub i64 %fn_t, 1
  %flr_v = select i1 %flr_lt, i64 %flr_m1, i64 %fn_t
  br label %b_fnum_done
b_fnum_chk_cl:
  br i1 %is_cl, label %b_fnum_cl, label %b_fnum_chk_rnd
b_fnum_cl:
  %cl_gt = fcmp ogt double %fn_d, %fn_tf
  %cl_p1 = add i64 %fn_t, 1
  %cl_v = select i1 %cl_gt, i64 %cl_p1, i64 %fn_t
  br label %b_fnum_done
b_fnum_chk_rnd:
  br i1 %is_rnd, label %b_fnum_rnd, label %b_fnum_done
b_fnum_rnd:
  %rnd_neg = fcmp olt double %fn_d, 0.0
  %rnd_adj = select i1 %rnd_neg, double -0.5, double 0.5
  %rnd_d = fadd double %fn_d, %rnd_adj
  %rnd_v = fptosi double %rnd_d to i64
  br label %b_fnum_done
b_fnum_done:
  %fn_res = phi i64 [ %flr_v, %b_fnum_flr ], [ %cl_v, %b_fnum_cl ], [ %rnd_v, %b_fnum_rnd ], [ %fn_t, %b_fnum_chk_rnd ]
  %fn_sh = shl i64 %fn_res, 4
  %fn_r  = or i64 %fn_sh, 15
  ret i64 %fn_r
b_b2a:
  %b2a_pt = and i64 %a0, 3
  %b2a_isb = icmp eq i64 %b2a_pt, 2
  br i1 %b2a_isb, label %b_b2a_go, label %badarg
b_b2a_go:
  %b2a_a = and i64 %a0, -4
  %b2a_p = inttoptr i64 %b2a_a to ptr
  %b2a_bp = getelementptr i64, ptr %b2a_p, i64 1
  %b2a_bits = load i64, ptr %b2a_bp, align 8
  %b2a_len = lshr i64 %b2a_bits, 3
  %b2a_data = call ptr @term_bin_data(i64 %a0)
  %b2a_at = call i64 @atom_intern(ptr %b2a_data, i64 %b2a_len)
  ret i64 %b2a_at
b_l2i:
  ; list_to_integer(Str) or list_to_integer(Str, Base)
  %l2i_is2 = icmp eq i64 %arity, 2
  br i1 %l2i_is2, label %b_l2i_base, label %b_l2i_start
b_l2i_base:
  %l2i_bt = and i64 %a1, 15
  %l2i_bs = icmp eq i64 %l2i_bt, 15
  %l2i_bv = ashr i64 %a1, 4
  %l2i_bge = icmp sge i64 %l2i_bv, 2
  %l2i_ble = icmp sle i64 %l2i_bv, 36
  %l2i_b1 = and i1 %l2i_bs, %l2i_bge
  %l2i_bok = and i1 %l2i_b1, %l2i_ble
  br i1 %l2i_bok, label %b_l2i_start, label %badarg
b_l2i_start:
  %l2i_base = phi i64 [ 10, %b_l2i ], [ %l2i_bv, %b_l2i_base ]
  ; Must be non-empty list
  %l2i_pt0 = and i64 %a0, 3
  %l2i_isl0 = icmp eq i64 %l2i_pt0, 1
  br i1 %l2i_isl0, label %b_l2i_flat, label %badarg
b_l2i_flat:
  %l2i_buf = alloca [1024 x i8], align 1
  br label %l2i_floop
l2i_floop:
  %l2i_fc = phi i64 [ %a0, %b_l2i_flat ], [ %l2i_ftl, %l2i_fput ]
  %l2i_fi = phi i64 [ 0, %b_l2i_flat ], [ %l2i_fi1, %l2i_fput ]
  %l2i_fnil = icmp eq i64 %l2i_fc, 59
  br i1 %l2i_fnil, label %l2i_parse, label %l2i_fchk
l2i_fchk:
  %l2i_fpt = and i64 %l2i_fc, 3
  %l2i_fisl = icmp eq i64 %l2i_fpt, 1
  %l2i_fit = icmp slt i64 %l2i_fi, 1024
  %l2i_fok = and i1 %l2i_fisl, %l2i_fit
  br i1 %l2i_fok, label %l2i_fstep, label %badarg
l2i_fstep:
  %l2i_fa = and i64 %l2i_fc, -4
  %l2i_fp = inttoptr i64 %l2i_fa to ptr
  %l2i_fhd = load i64, ptr %l2i_fp, align 8
  %l2i_ftlp = getelementptr i64, ptr %l2i_fp, i64 1
  %l2i_ftl = load i64, ptr %l2i_ftlp, align 8
  %l2i_fhm = and i64 %l2i_fhd, 15
  %l2i_fhs = icmp eq i64 %l2i_fhm, 15
  br i1 %l2i_fhs, label %l2i_fput, label %badarg
l2i_fput:
  %l2i_fch = ashr i64 %l2i_fhd, 4
  %l2i_fb = trunc i64 %l2i_fch to i8
  %l2i_fdp = getelementptr [1024 x i8], ptr %l2i_buf, i64 0, i64 %l2i_fi
  store i8 %l2i_fb, ptr %l2i_fdp, align 1
  %l2i_fi1 = add i64 %l2i_fi, 1
  br label %l2i_floop
l2i_parse:
  %l2i_res = call i64 @bignum_from_str(ptr %proc, ptr %l2i_buf, i64 %l2i_fi, i64 %l2i_base)
  %l2i_ok = icmp ne i64 %l2i_res, 0
  br i1 %l2i_ok, label %l2i_ret_ok, label %badarg
l2i_ret_ok:
  ret i64 %l2i_res

ret_true:
  ret i64 75

; =============================================================================
; Module: io
; =============================================================================
mod_io:
  %is_fmt0 = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_fmt, i64 6)
  %is_fwr  = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_fwrite, i64 6)
  %is_fmt  = or i1 %is_fmt0, %is_fwr
  br i1 %is_fmt, label %b_io_fmt, label %c_io_nl
b_io_fmt:
  %fmt1 = icmp eq i64 %arity, 1
  br i1 %fmt1, label %b_io_fmt1, label %b_io_fmt2
b_io_fmt1:
  %fr1 = call i64 @bif_io_format2(i64 %a0, i64 59)
  ret i64 %fr1
b_io_fmt2:
  %fr = call i64 @bif_io_format2(i64 %a0, i64 %a1)
  ret i64 %fr
c_io_nl:
  %is_nl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_nl, i64 2)
  br i1 %is_nl, label %b_io_nl, label %c_io_gline
b_io_nl:
  call void @hal_putc(i8 10)
  ret i64 139
c_io_gline:
  %is_iogl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_gline, i64 8)
  br i1 %is_iogl, label %b_io_gline, label %c_io_gchars
b_io_gline:
  %gl_is2 = icmp sge i64 %arity, 2
  %gl_pr = select i1 %gl_is2, i64 %a1, i64 %a0
  %gl_r = call i64 @sys_io_get_line(ptr %proc, i64 %gl_pr)
  ret i64 %gl_r
c_io_gchars:
  %is_iogc = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_gchars, i64 9)
  br i1 %is_iogc, label %b_io_gchars, label %undef_err
b_io_gchars:
  %gc_is3 = icmp sge i64 %arity, 3
  %gc_pr = select i1 %gc_is3, i64 %a1, i64 %a0
  %gc_n  = select i1 %gc_is3, i64 %a2, i64 %a1
  %gc_r = call i64 @sys_io_get_chars(ptr %proc, i64 %gc_pr, i64 %gc_n)
  ret i64 %gc_r

; =============================================================================
; Module: lists
; =============================================================================
mod_lists:
  %is_rev = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_rev, i64 7)
  br i1 %is_rev, label %b_lrev, label %c_lseq
b_lrev:
  %rev_a1 = icmp eq i64 %arity, 1
  %rev_t0 = select i1 %rev_a1, i64 59, i64 %a1
  %rev_r = call i64 @list_reverse2(ptr %proc, i64 %a0, i64 %rev_t0)
  ret i64 %rev_r

c_lseq:
  %is_seq = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_seq, i64 3)
  br i1 %is_seq, label %b_lseq, label %c_lsum
b_lseq:
  %sq_from = ashr i64 %a0, 4
  %sq_to = ashr i64 %a1, 4
  br label %sq_loop
sq_loop:
  %sq_cur = phi i64 [ %sq_to, %b_lseq ], [ %sq_next, %sq_body ]
  %sq_acc = phi i64 [ 59, %b_lseq ], [ %sq_acc_n, %sq_body ]
  %sq_ok = icmp sge i64 %sq_cur, %sq_from
  br i1 %sq_ok, label %sq_body, label %sq_done
sq_body:
  %sq_sh = shl i64 %sq_cur, 4
  %sq_t = or i64 %sq_sh, 15
  %sq_acc_n = call i64 @term_make_cons(ptr %proc, i64 %sq_t, i64 %sq_acc)
  %sq_next = sub i64 %sq_cur, 1
  br label %sq_loop
sq_done:
  ret i64 %sq_acc

c_lsum:
  %is_lsum = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_sum, i64 3)
  br i1 %is_lsum, label %b_lsum, label %c_lmap
b_lsum:
  br label %lsum_loop
lsum_loop:
  %sc = phi i64 [ %a0, %b_lsum ], [ %stl2, %lsum_body ]
  %sacc = phi i64 [ 0, %b_lsum ], [ %sacc_n, %lsum_body ]
  %spt2 = and i64 %sc, 3
  %sisl = icmp eq i64 %spt2, 1
  br i1 %sisl, label %lsum_body, label %lsum_done
lsum_body:
  %sla = and i64 %sc, -4
  %slp = inttoptr i64 %sla to ptr
  %shd2 = load i64, ptr %slp, align 8
  %stlp2 = getelementptr i64, ptr %slp, i64 1
  %stl2 = load i64, ptr %stlp2, align 8
  %sv = ashr i64 %shd2, 4
  %sacc_n = add i64 %sacc, %sv
  br label %lsum_loop
lsum_done:
  %ls_sh = shl i64 %sacc, 4
  %ls_t = or i64 %ls_sh, 15
  ret i64 %ls_t

c_lmap:
  %is_lmap = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_map, i64 3)
  br i1 %is_lmap, label %b_lmap, label %c_lfoldl
b_lmap:
  %lm_arg = alloca i64, align 8
  br label %lmap_loop
lmap_loop:
  %lmc = phi i64 [ %a1, %b_lmap ], [ %lmtl, %lmap_body ]
  %lmacc = phi i64 [ 59, %b_lmap ], [ %lmacc_n, %lmap_body ]
  %lmpt = and i64 %lmc, 3
  %lmisl = icmp eq i64 %lmpt, 1
  br i1 %lmisl, label %lmap_body, label %lmap_done
lmap_body:
  %lma = and i64 %lmc, -4
  %lmp = inttoptr i64 %lma to ptr
  %lmhd = load i64, ptr %lmp, align 8
  %lmtlp = getelementptr i64, ptr %lmp, i64 1
  %lmtl = load i64, ptr %lmtlp, align 8
  store i64 %lmhd, ptr %lm_arg, align 8
  %lm_res = call i64 @beam_call_fun_sync(ptr %proc, i64 %a0, i64 1, ptr %lm_arg)
  %lmacc_n = call i64 @term_make_cons(ptr %proc, i64 %lm_res, i64 %lmacc)
  br label %lmap_loop
lmap_done:
  %lm_final = call i64 @list_reverse2(ptr %proc, i64 %lmacc, i64 59)
  ret i64 %lm_final

c_lfoldl:
  %is_lfoldl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_foldl, i64 5)
  br i1 %is_lfoldl, label %b_lfoldl, label %c_lfeach
b_lfoldl:
  %lf_args = alloca [2 x i64], align 8
  br label %lfold_loop
lfold_loop:
  %lfc = phi i64 [ %a2, %b_lfoldl ], [ %lftl, %lfold_body ]
  %lfacc = phi i64 [ %a1, %b_lfoldl ], [ %lfacc_n, %lfold_body ]
  %lfpt = and i64 %lfc, 3
  %lfisl = icmp eq i64 %lfpt, 1
  br i1 %lfisl, label %lfold_body, label %lfold_done
lfold_body:
  %lfa = and i64 %lfc, -4
  %lfp = inttoptr i64 %lfa to ptr
  %lfhd = load i64, ptr %lfp, align 8
  %lftlp = getelementptr i64, ptr %lfp, i64 1
  %lftl = load i64, ptr %lftlp, align 8
  %lfa0 = getelementptr [2 x i64], ptr %lf_args, i64 0, i64 0
  %lfa1 = getelementptr [2 x i64], ptr %lf_args, i64 0, i64 1
  store i64 %lfhd, ptr %lfa0, align 8
  store i64 %lfacc, ptr %lfa1, align 8
  %lfacc_n = call i64 @beam_call_fun_sync(ptr %proc, i64 %a0, i64 2, ptr %lf_args)
  br label %lfold_loop
lfold_done:
  ret i64 %lfacc

c_lfeach:
  %is_lfeach = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_feach, i64 7)
  br i1 %is_lfeach, label %b_lfeach, label %c_lkfind
b_lfeach:
  %fe_arg = alloca i64, align 8
  br label %fe_loop
fe_loop:
  %fec = phi i64 [ %a1, %b_lfeach ], [ %fetl, %fe_body ]
  %fept = and i64 %fec, 3
  %feisl = icmp eq i64 %fept, 1
  br i1 %feisl, label %fe_body, label %fe_done
fe_body:
  %fea = and i64 %fec, -4
  %fep = inttoptr i64 %fea to ptr
  %fehd = load i64, ptr %fep, align 8
  %fetlp = getelementptr i64, ptr %fep, i64 1
  %fetl = load i64, ptr %fetlp, align 8
  store i64 %fehd, ptr %fe_arg, align 8
  %fe_ign = call i64 @beam_call_fun_sync(ptr %proc, i64 %a0, i64 1, ptr %fe_arg)
  br label %fe_loop
fe_done:
  ret i64 139 ; ok

c_lkfind:
  %is_lkf = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_kfind, i64 7)
  br i1 %is_lkf, label %b_lkfind, label %c_lapp2
b_lkfind:
  ; lists:keyfind(Key, N, TupleList) -> Tuple | false
  %kf_n = ashr i64 %a1, 4
  br label %kf_loop
kf_loop:
  %kfc = phi i64 [ %a2, %b_lkfind ], [ %kftl, %kf_cont ]
  %kfpt = and i64 %kfc, 3
  %kfisl = icmp eq i64 %kfpt, 1
  br i1 %kfisl, label %kf_body, label %ret_false
kf_body:
  %kfa = and i64 %kfc, -4
  %kfp = inttoptr i64 %kfa to ptr
  %kfhd = load i64, ptr %kfp, align 8
  %kftlp = getelementptr i64, ptr %kfp, i64 1
  %kftl = load i64, ptr %kftlp, align 8
  %kf_hp = and i64 %kfhd, 3
  %kf_isb = icmp eq i64 %kf_hp, 2
  br i1 %kf_isb, label %kf_chk_tup, label %kf_cont
kf_chk_tup:
  %kf_ta = and i64 %kfhd, -4
  %kf_tp = inttoptr i64 %kf_ta to ptr
  %kf_hdr = load i64, ptr %kf_tp, align 8
  %kf_st = and i64 %kf_hdr, 63
  %kf_ist = icmp eq i64 %kf_st, 0
  %kf_ar = lshr i64 %kf_hdr, 6
  %kf_ok1 = icmp sle i64 %kf_n, %kf_ar
  %kf_ok = and i1 %kf_ist, %kf_ok1
  br i1 %kf_ok, label %kf_cmp, label %kf_cont
kf_cmp:
  %kf_ep = getelementptr i64, ptr %kf_tp, i64 %kf_n
  %kf_ev = load i64, ptr %kf_ep, align 8
  %kf_eq = call i64 @term_compare(i64 %kf_ev, i64 %a0)
  %kf_hit = icmp eq i64 %kf_eq, 0
  br i1 %kf_hit, label %kf_found, label %kf_cont
kf_found:
  ret i64 %kfhd
kf_cont:
  br label %kf_loop

c_lapp2:
  %is_lapp2 = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_lapp, i64 6)
  br i1 %is_lapp2, label %b_app, label %c_lmem
c_lmem:
  %is_lmem = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mem, i64 6)
  br i1 %is_lmem, label %b_lmem, label %c_lnth
b_lmem:
  br label %lmem_loop
lmem_loop:
  %lmc2 = phi i64 [ %a1, %b_lmem ], [ %lmtl2, %lmem_cont ]
  %lmpt2 = and i64 %lmc2, 3
  %lmisl2 = icmp eq i64 %lmpt2, 1
  br i1 %lmisl2, label %lmem_body, label %ret_false
lmem_body:
  %lma2 = and i64 %lmc2, -4
  %lmp2 = inttoptr i64 %lma2 to ptr
  %lmhd2 = load i64, ptr %lmp2, align 8
  %lmtlp2 = getelementptr i64, ptr %lmp2, i64 1
  %lmtl2 = load i64, ptr %lmtlp2, align 8
  %lmeq = call i64 @term_eq_exact(i64 %lmhd2, i64 %a0)
  %lmhit = icmp ne i64 %lmeq, 0
  br i1 %lmhit, label %lmem_yes, label %lmem_cont
lmem_yes:
  ret i64 75
lmem_cont:
  br label %lmem_loop

c_lnth:
  %is_lnth = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_nth, i64 3)
  br i1 %is_lnth, label %b_lnth, label %c_lkmem
b_lnth:
  %nth_n = ashr i64 %a0, 4
  br label %nth_loop
nth_loop:
  %nth_c = phi i64 [ %a1, %b_lnth ], [ %nth_tl, %nth_step ]
  %nth_i = phi i64 [ 1, %b_lnth ], [ %nth_i1, %nth_step ]
  %nth_pt = and i64 %nth_c, 3
  %nth_isl = icmp eq i64 %nth_pt, 1
  br i1 %nth_isl, label %nth_body, label %badarg
nth_body:
  %nth_a = and i64 %nth_c, -4
  %nth_p = inttoptr i64 %nth_a to ptr
  %nth_hd = load i64, ptr %nth_p, align 8
  %nth_tlp = getelementptr i64, ptr %nth_p, i64 1
  %nth_tl = load i64, ptr %nth_tlp, align 8
  %nth_hit = icmp eq i64 %nth_i, %nth_n
  br i1 %nth_hit, label %nth_done, label %nth_step
nth_done:
  ret i64 %nth_hd
nth_step:
  %nth_i1 = add i64 %nth_i, 1
  br label %nth_loop

c_lkmem:
  %is_lkm = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_kmem, i64 9)
  br i1 %is_lkm, label %b_lkmem, label %c_lksrch
b_lkmem:
  %km_n = ashr i64 %a1, 4
  br label %km_loop
km_loop:
  %kmc = phi i64 [ %a2, %b_lkmem ], [ %kmtl, %km_cont ]
  %kmpt = and i64 %kmc, 3
  %kmisl = icmp eq i64 %kmpt, 1
  br i1 %kmisl, label %km_body, label %ret_false
km_body:
  %kma = and i64 %kmc, -4
  %kmp = inttoptr i64 %kma to ptr
  %kmhd = load i64, ptr %kmp, align 8
  %kmtlp = getelementptr i64, ptr %kmp, i64 1
  %kmtl = load i64, ptr %kmtlp, align 8
  %km_ta = and i64 %kmhd, -4
  %km_tp = inttoptr i64 %km_ta to ptr
  %km_ep = getelementptr i64, ptr %km_tp, i64 %km_n
  %km_ev = load i64, ptr %km_ep, align 8
  %km_eq = call i64 @term_compare(i64 %km_ev, i64 %a0)
  %km_hit = icmp eq i64 %km_eq, 0
  br i1 %km_hit, label %ret_true, label %km_cont
km_cont:
  br label %km_loop

c_lksrch:
  %is_lks = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ksrch, i64 9)
  br i1 %is_lks, label %b_lksrch, label %undef_err
b_lksrch:
  %ks_n = ashr i64 %a1, 4
  br label %ks_loop
ks_loop:
  %ksc = phi i64 [ %a2, %b_lksrch ], [ %kstl, %ks_cont ]
  %kspt = and i64 %ksc, 3
  %ksisl = icmp eq i64 %kspt, 1
  br i1 %ksisl, label %ks_body, label %ret_false
ks_body:
  %ksa = and i64 %ksc, -4
  %ksp = inttoptr i64 %ksa to ptr
  %kshd = load i64, ptr %ksp, align 8
  %kstlp = getelementptr i64, ptr %ksp, i64 1
  %kstl = load i64, ptr %kstlp, align 8
  %ks_ta = and i64 %kshd, -4
  %ks_tp = inttoptr i64 %ks_ta to ptr
  %ks_ep = getelementptr i64, ptr %ks_tp, i64 %ks_n
  %ks_ev = load i64, ptr %ks_ep, align 8
  %ks_eq = call i64 @term_compare(i64 %ks_ev, i64 %a0)
  %ks_hit = icmp eq i64 %ks_eq, 0
  br i1 %ks_hit, label %ks_found, label %ks_cont
ks_found:
  %ks_va = call i64 @atom_intern(ptr @.s_value, i64 5)
  %ks_tup = call i64 @make_tuple2(ptr %proc, i64 %ks_va, i64 %kshd)
  ret i64 %ks_tup
ks_cont:
  br label %ks_loop

; =============================================================================
; Module: maps
; =============================================================================
mod_maps:
  %is_mnew = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_new, i64 3)
  br i1 %is_mnew, label %b_mnew, label %c_mget
b_mnew:
  %mn_p = call ptr @heap_alloc(ptr %proc, i64 2)
  ; header: arity=1, subtag=44 -> (1<<6)|44 = 108
  store i64 108, ptr %mn_p, align 8
  %mn_sp = getelementptr i64, ptr %mn_p, i64 1
  store i64 0, ptr %mn_sp, align 8
  %mn_i = ptrtoint ptr %mn_p to i64
  %mn_t = or i64 %mn_i, 2
  ret i64 %mn_t

c_mget:
  %is_mget = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_get, i64 3)
  br i1 %is_mget, label %b_mget, label %c_mput
b_mget:
  %mg_pt = and i64 %a1, 3
  %mg_isb = icmp eq i64 %mg_pt, 2
  br i1 %mg_isb, label %b_mget_hdr, label %b_mget_badmap
b_mget_hdr:
  %mg_ma = and i64 %a1, -4
  %mg_mp = inttoptr i64 %mg_ma to ptr
  %mg_mh = load i64, ptr %mg_mp, align 8
  %mg_ms = and i64 %mg_mh, 63
  %mg_ism = icmp eq i64 %mg_ms, 44
  br i1 %mg_ism, label %b_mget_go, label %b_mget_badmap
b_mget_badmap:
  %mg_bma = call i64 @atom_intern(ptr @.s_badmap, i64 6)
  %mg_bmt = call i64 @make_tuple2(ptr %proc, i64 %mg_bma, i64 %a1)
  %mg_cp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %mg_rp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %mg_cp, align 8
  store i64 %mg_bmt, ptr %mg_rp, align 8
  ret i64 0
b_mget_go:
  %mg_out = alloca i64, align 8
  %mg_hit = call i64 @term_map_get(i64 %a1, i64 %a0, ptr %mg_out)
  %mg_ok = icmp ne i64 %mg_hit, 0
  br i1 %mg_ok, label %b_mget_ok, label %b_mget_miss
b_mget_ok:
  %mg_v = load i64, ptr %mg_out, align 8
  ret i64 %mg_v
b_mget_miss:
  %mg_has_def = icmp eq i64 %arity, 3
  br i1 %mg_has_def, label %b_mget_def, label %b_mget_badkey
b_mget_badkey:
  %mg_bka = call i64 @atom_intern(ptr @.s_badkey, i64 6)
  %mg_bkt = call i64 @make_tuple2(ptr %proc, i64 %mg_bka, i64 %a0)
  %mg_kcp = getelementptr %struct.Process, ptr %proc, i32 0, i32 16
  %mg_krp = getelementptr %struct.Process, ptr %proc, i32 0, i32 17
  store i64 203, ptr %mg_kcp, align 8
  store i64 %mg_bkt, ptr %mg_krp, align 8
  ret i64 0
b_mget_def:
  ret i64 %a2

c_mput:
  %is_mput = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_put, i64 3)
  br i1 %is_mput, label %b_mput, label %c_mfind
b_mput:
  %mp_r = call i64 @term_map_put(ptr %proc, i64 %a2, i64 %a0, i64 %a1)
  ret i64 %mp_r

c_mfind:
  %is_mfind = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_find, i64 4)
  br i1 %is_mfind, label %b_mfind, label %c_miskey
b_mfind:
  %mf_out = alloca i64, align 8
  %mf_hit = call i64 @term_map_get(i64 %a1, i64 %a0, ptr %mf_out)
  %mf_ok = icmp ne i64 %mf_hit, 0
  br i1 %mf_ok, label %b_mfind_ok, label %b_mfind_err
b_mfind_ok:
  %mf_v = load i64, ptr %mf_out, align 8
  %mf_t = call ptr @heap_alloc(ptr %proc, i64 3)
  store i64 128, ptr %mf_t, align 8 ; tuple arity 2 -> 2<<6 = 128
  %mf_p1 = getelementptr i64, ptr %mf_t, i64 1
  %mf_p2 = getelementptr i64, ptr %mf_t, i64 2
  store i64 139, ptr %mf_p1, align 8 ; ok
  store i64 %mf_v, ptr %mf_p2, align 8
  %mf_i = ptrtoint ptr %mf_t to i64
  %mf_r = or i64 %mf_i, 2
  ret i64 %mf_r
b_mfind_err:
  ret i64 203 ; error

c_miskey:
  %is_miskey = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_iskey, i64 6)
  br i1 %is_miskey, label %b_miskey, label %c_msize
b_miskey:
  %mik_out = alloca i64, align 8
  %mik_hit = call i64 @term_map_get(i64 %a1, i64 %a0, ptr %mik_out)
  %mik_nz = icmp ne i64 %mik_hit, 0
  %mik_r = select i1 %mik_nz, i64 75, i64 11
  ret i64 %mik_r

c_msize:
  %is_msize = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_size, i64 4)
  br i1 %is_msize, label %b_msz, label %c_mmerge

c_mmerge:
  %is_mmrg = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_merge, i64 5)
  br i1 %is_mmrg, label %b_mmerge, label %c_mupd
b_mmerge:
  ; Merge a1 into a0
  %mm_a = and i64 %a1, -4
  %mm_p = inttoptr i64 %mm_a to ptr
  %mm_sp = getelementptr i64, ptr %mm_p, i64 1
  %mm_sz = load i64, ptr %mm_sp, align 8
  br label %mm_loop
mm_loop:
  %mmi = phi i64 [ 0, %b_mmerge ], [ %mmi1, %mm_body ]
  %mm_acc = phi i64 [ %a0, %b_mmerge ], [ %mm_acc1, %mm_body ]
  %mmc = icmp slt i64 %mmi, %mm_sz
  br i1 %mmc, label %mm_body, label %mm_done
mm_body:
  %mm_koff = add i64 2, %mmi
  %mm_vbase = add i64 2, %mm_sz
  %mm_voff = add i64 %mm_vbase, %mmi
  %mm_kp = getelementptr i64, ptr %mm_p, i64 %mm_koff
  %mm_vp = getelementptr i64, ptr %mm_p, i64 %mm_voff
  %mm_k = load i64, ptr %mm_kp, align 8
  %mm_v = load i64, ptr %mm_vp, align 8
  %mm_acc1 = call i64 @term_map_put(ptr %proc, i64 %mm_acc, i64 %mm_k, i64 %mm_v)
  %mmi1 = add i64 %mmi, 1
  br label %mm_loop
mm_done:
  ret i64 %mm_acc

c_mupd:
  %is_mupd = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_upd, i64 6)
  br i1 %is_mupd, label %b_mput, label %c_mkeys

c_mkeys:
  %is_mkeys = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_keys, i64 4)
  br i1 %is_mkeys, label %b_mkeys, label %c_mvals
b_mkeys:
  %mk_a = and i64 %a0, -4
  %mk_p = inttoptr i64 %mk_a to ptr
  %mk_sp = getelementptr i64, ptr %mk_p, i64 1
  %mk_sz = load i64, ptr %mk_sp, align 8
  br label %mk_loop
mk_loop:
  %mki = phi i64 [ %mk_sz, %b_mkeys ], [ %mki1, %mk_body ]
  %mk_acc = phi i64 [ 59, %b_mkeys ], [ %mk_acc1, %mk_body ]
  %mkc = icmp sgt i64 %mki, 0
  br i1 %mkc, label %mk_body, label %mk_done
mk_body:
  %mki1 = sub i64 %mki, 1
  %mk_off = add i64 2, %mki1
  %mk_kp = getelementptr i64, ptr %mk_p, i64 %mk_off
  %mk_k = load i64, ptr %mk_kp, align 8
  %mk_acc1 = call i64 @term_make_cons(ptr %proc, i64 %mk_k, i64 %mk_acc)
  br label %mk_loop
mk_done:
  ret i64 %mk_acc

c_mvals:
  %is_mvals = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_vals, i64 6)
  br i1 %is_mvals, label %b_mvals, label %c_mtlist
b_mvals:
  %mv_a = and i64 %a0, -4
  %mv_p = inttoptr i64 %mv_a to ptr
  %mv_sp = getelementptr i64, ptr %mv_p, i64 1
  %mv_sz = load i64, ptr %mv_sp, align 8
  br label %mv_loop
mv_loop:
  %mvi = phi i64 [ %mv_sz, %b_mvals ], [ %mvi1, %mv_body ]
  %mv_acc = phi i64 [ 59, %b_mvals ], [ %mv_acc1, %mv_body ]
  %mvc = icmp sgt i64 %mvi, 0
  br i1 %mvc, label %mv_body, label %mv_done
mv_body:
  %mvi1 = sub i64 %mvi, 1
  %mv_base = add i64 2, %mv_sz
  %mv_off = add i64 %mv_base, %mvi1
  %mv_vp = getelementptr i64, ptr %mv_p, i64 %mv_off
  %mv_v = load i64, ptr %mv_vp, align 8
  %mv_acc1 = call i64 @term_make_cons(ptr %proc, i64 %mv_v, i64 %mv_acc)
  br label %mv_loop
mv_done:
  ret i64 %mv_acc

c_mtlist:
  %is_mtl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_tlist, i64 7)
  br i1 %is_mtl, label %b_mtlist, label %c_mflist
b_mtlist:
  %mt_a = and i64 %a0, -4
  %mt_p2 = inttoptr i64 %mt_a to ptr
  %mt_sp2 = getelementptr i64, ptr %mt_p2, i64 1
  %mt_sz2 = load i64, ptr %mt_sp2, align 8
  br label %mtl_loop
mtl_loop:
  %mtli = phi i64 [ %mt_sz2, %b_mtlist ], [ %mtli1, %mtl_body ]
  %mtl_acc = phi i64 [ 59, %b_mtlist ], [ %mtl_acc1, %mtl_body ]
  %mtlc = icmp sgt i64 %mtli, 0
  br i1 %mtlc, label %mtl_body, label %mtl_done
mtl_body:
  %mtli1 = sub i64 %mtli, 1
  %mtl_ko = add i64 2, %mtli1
  %mtl_vb = add i64 2, %mt_sz2
  %mtl_vo = add i64 %mtl_vb, %mtli1
  %mtl_kp = getelementptr i64, ptr %mt_p2, i64 %mtl_ko
  %mtl_vp = getelementptr i64, ptr %mt_p2, i64 %mtl_vo
  %mtl_k = load i64, ptr %mtl_kp, align 8
  %mtl_v = load i64, ptr %mtl_vp, align 8
  %mtl_tup = call i64 @make_tuple2(ptr %proc, i64 %mtl_k, i64 %mtl_v)
  %mtl_acc1 = call i64 @term_make_cons(ptr %proc, i64 %mtl_tup, i64 %mtl_acc)
  br label %mtl_loop
mtl_done:
  ret i64 %mtl_acc

c_mflist:
  %is_mfl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_flist, i64 9)
  br i1 %is_mfl, label %b_mflist, label %c_mfkeys
c_mfkeys:
  %is_mfk = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_fkeys, i64 9)
  br i1 %is_mfk, label %b_mfkeys, label %c_mrem
b_mfkeys:
  %mfk_empty = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 108, ptr %mfk_empty, align 8
  %mfk_sp = getelementptr i64, ptr %mfk_empty, i64 1
  store i64 0, ptr %mfk_sp, align 8
  %mfk_ei = ptrtoint ptr %mfk_empty to i64
  %mfk_m0 = or i64 %mfk_ei, 2
  br label %mfk_loop
mfk_loop:
  %mfkc = phi i64 [ %a0, %b_mfkeys ], [ %mfk_tl, %mfk_body ]
  %mfk_acc = phi i64 [ %mfk_m0, %b_mfkeys ], [ %mfk_acc1, %mfk_body ]
  %mfk_pt = and i64 %mfkc, 3
  %mfk_isl = icmp eq i64 %mfk_pt, 1
  br i1 %mfk_isl, label %mfk_body, label %mfk_done
mfk_body:
  %mfk_la = and i64 %mfkc, -4
  %mfk_lp = inttoptr i64 %mfk_la to ptr
  %mfk_hd = load i64, ptr %mfk_lp, align 8
  %mfk_tlp = getelementptr i64, ptr %mfk_lp, i64 1
  %mfk_tl = load i64, ptr %mfk_tlp, align 8
  %mfk_acc1 = call i64 @term_map_put(ptr %proc, i64 %mfk_acc, i64 %mfk_hd, i64 %a1)
  br label %mfk_loop
mfk_done:
  ret i64 %mfk_acc
b_mflist:
  %mfl_empty = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 108, ptr %mfl_empty, align 8
  %mfl_sp = getelementptr i64, ptr %mfl_empty, i64 1
  store i64 0, ptr %mfl_sp, align 8
  %mfl_ei = ptrtoint ptr %mfl_empty to i64
  %mfl_m0 = or i64 %mfl_ei, 2
  br label %mfl_loop
mfl_loop:
  %mflc = phi i64 [ %a0, %b_mflist ], [ %mfl_tl, %mfl_body ]
  %mfl_acc = phi i64 [ %mfl_m0, %b_mflist ], [ %mfl_acc1, %mfl_body ]
  %mfl_pt = and i64 %mflc, 3
  %mfl_isl = icmp eq i64 %mfl_pt, 1
  br i1 %mfl_isl, label %mfl_body, label %mfl_done
mfl_body:
  %mfl_la = and i64 %mflc, -4
  %mfl_lp = inttoptr i64 %mfl_la to ptr
  %mfl_hd = load i64, ptr %mfl_lp, align 8
  %mfl_tlp = getelementptr i64, ptr %mfl_lp, i64 1
  %mfl_tl = load i64, ptr %mfl_tlp, align 8
  %mfl_ta = and i64 %mfl_hd, -4
  %mfl_tp = inttoptr i64 %mfl_ta to ptr
  %mfl_kp = getelementptr i64, ptr %mfl_tp, i64 1
  %mfl_vp = getelementptr i64, ptr %mfl_tp, i64 2
  %mfl_k = load i64, ptr %mfl_kp, align 8
  %mfl_v = load i64, ptr %mfl_vp, align 8
  %mfl_acc1 = call i64 @term_map_put(ptr %proc, i64 %mfl_acc, i64 %mfl_k, i64 %mfl_v)
  br label %mfl_loop
mfl_done:
  ret i64 %mfl_acc

c_mrem:
  %is_mrm = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_remv, i64 6)
  %is_mtk = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_take, i64 4)
  %is_mrt = or i1 %is_mrm, %is_mtk
  br i1 %is_mrt, label %b_mrem, label %undef_err
b_mrem:
  ; Build new map without key a0 from map a1
  %mr_e = call ptr @heap_alloc(ptr %proc, i64 2)
  store i64 108, ptr %mr_e, align 8
  %mr_esp = getelementptr i64, ptr %mr_e, i64 1
  store i64 0, ptr %mr_esp, align 8
  %mr_ei = ptrtoint ptr %mr_e to i64
  %mr_m0 = or i64 %mr_ei, 2
  %mr_a = and i64 %a1, -4
  %mr_p = inttoptr i64 %mr_a to ptr
  %mr_sp = getelementptr i64, ptr %mr_p, i64 1
  %mr_sz = load i64, ptr %mr_sp, align 8
  br label %mr_loop
mr_loop:
  %mri = phi i64 [ 0, %b_mrem ], [ %mri1, %mr_cont ]
  %mr_acc = phi i64 [ %mr_m0, %b_mrem ], [ %mr_acc_n, %mr_cont ]
  %mr_found = phi i1 [ false, %b_mrem ], [ %mr_found_n, %mr_cont ]
  %mr_fval = phi i64 [ 0, %b_mrem ], [ %mr_fval_n, %mr_cont ]
  %mrc = icmp slt i64 %mri, %mr_sz
  br i1 %mrc, label %mr_body, label %mr_done
mr_body:
  %mr_ko = add i64 2, %mri
  %mr_vb = add i64 2, %mr_sz
  %mr_vo = add i64 %mr_vb, %mri
  %mr_kp = getelementptr i64, ptr %mr_p, i64 %mr_ko
  %mr_vp = getelementptr i64, ptr %mr_p, i64 %mr_vo
  %mr_k = load i64, ptr %mr_kp, align 8
  %mr_v = load i64, ptr %mr_vp, align 8
  %mr_eq = call i64 @term_eq_exact(i64 %mr_k, i64 %a0)
  %mr_hit = icmp ne i64 %mr_eq, 0
  br i1 %mr_hit, label %mr_skip, label %mr_keep
mr_skip:
  br label %mr_cont
mr_keep:
  %mr_acc_k = call i64 @term_map_put(ptr %proc, i64 %mr_acc, i64 %mr_k, i64 %mr_v)
  br label %mr_cont
mr_cont:
  %mr_acc_n = phi i64 [ %mr_acc, %mr_skip ], [ %mr_acc_k, %mr_keep ]
  %mr_found_n = phi i1 [ true, %mr_skip ], [ %mr_found, %mr_keep ]
  %mr_fval_n = phi i64 [ %mr_v, %mr_skip ], [ %mr_fval, %mr_keep ]
  %mri1 = add i64 %mri, 1
  br label %mr_loop
mr_done:
  br i1 %is_mtk, label %mr_ret_take, label %mr_ret_rem
mr_ret_rem:
  ret i64 %mr_acc
mr_ret_take:
  br i1 %mr_found, label %mr_take_ok, label %mr_take_err
mr_take_ok:
  %mr_tup = call i64 @make_tuple2(ptr %proc, i64 %mr_fval, i64 %mr_acc)
  ret i64 %mr_tup
mr_take_err:
  ret i64 203 ; error

; =============================================================================
; Module: gen_tcp
; =============================================================================
mod_gentcp:
  %is_tcproc = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_cproc, i64 19)
  br i1 %is_tcproc, label %b_tcp_cproc, label %c_tlist
b_tcp_cproc:
  ret i64 139 ; ok
c_tlist:
  %is_tlist = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_listen, i64 6)
  br i1 %is_tlist, label %b_tcp_listen, label %c_tconn
c_tconn:
  %is_tconn = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_connect, i64 7)
  br i1 %is_tconn, label %b_tcp_connect, label %c_tacc
b_tcp_connect:
  ; gen_tcp:connect(Host, Port, Opts) -> {ok, Fd} | {error, econnrefused}
  %tc_hbuf = alloca [256 x i8], align 1
  %tc_hpos = alloca i64, align 8
  store i64 0, ptr %tc_hpos, align 8
  ; Check if Host is a 4-tuple {A, B, C, D}
  %tc_pt = and i64 %a0, 3
  %tc_isbox = icmp eq i64 %tc_pt, 2
  br i1 %tc_isbox, label %tc_chk_tup, label %tc_flat_host
tc_chk_tup:
  %tc_ha = and i64 %a0, -4
  %tc_hp = inttoptr i64 %tc_ha to ptr
  %tc_hh = load i64, ptr %tc_hp, align 8
  %tc_is_t4 = icmp eq i64 %tc_hh, 256 ; (4<<6)|0 = 256
  br i1 %tc_is_t4, label %tc_fmt_ip4, label %tc_flat_host
tc_fmt_ip4:
  br label %tc_ip_loop
tc_ip_loop:
  %tc_ii = phi i64 [ 1, %tc_fmt_ip4 ], [ %tc_ii1, %tc_ip_cont ]
  %tc_ip_c = icmp sle i64 %tc_ii, 4
  br i1 %tc_ip_c, label %tc_ip_step, label %tc_do_conn
tc_ip_step:
  %tc_ep = getelementptr i64, ptr %tc_hp, i64 %tc_ii
  %tc_ev = load i64, ptr %tc_ep, align 8
  %tc_iv = ashr i64 %tc_ev, 4
  %tc_curp = load i64, ptr %tc_hpos, align 8
  %tc_dst = getelementptr [256 x i8], ptr %tc_hbuf, i64 0, i64 %tc_curp
  %tc_dlen = call i64 @int_to_ascii(i64 %tc_iv, ptr %tc_dst)
  %tc_p1 = add i64 %tc_curp, %tc_dlen
  %tc_need_dot = icmp slt i64 %tc_ii, 4
  br i1 %tc_need_dot, label %tc_put_dot, label %tc_no_dot
tc_put_dot:
  %tc_dotp = getelementptr [256 x i8], ptr %tc_hbuf, i64 0, i64 %tc_p1
  store i8 46, ptr %tc_dotp, align 1 ; '.'
  %tc_p2 = add i64 %tc_p1, 1
  store i64 %tc_p2, ptr %tc_hpos, align 8
  br label %tc_ip_cont
tc_no_dot:
  store i64 %tc_p1, ptr %tc_hpos, align 8
  br label %tc_ip_cont
tc_ip_cont:
  %tc_ii1 = add i64 %tc_ii, 1
  br label %tc_ip_loop
tc_flat_host:
  call void @iolist_flatten(i64 %a0, ptr %tc_hbuf, ptr %tc_hpos, i64 255)
  br label %tc_do_conn
tc_do_conn:
  %tc_hlen = load i64, ptr %tc_hpos, align 8
  %tc_port64 = ashr i64 %a1, 4
  %tc_port32 = trunc i64 %tc_port64 to i32
  %tcn_fd32 = call i32 @hal_tcp_connect(ptr %tc_hbuf, i64 %tc_hlen, i32 %tc_port32)
  %tc_ok = icmp sge i32 %tcn_fd32, 0
  br i1 %tc_ok, label %tc_conn_ok, label %tc_conn_err
tc_conn_ok:
  %tcn_fd64 = sext i32 %tcn_fd32 to i64
  %tc_sh = shl i64 %tcn_fd64, 4
  %tc_fdt = or i64 %tc_sh, 15
  %tc_res = call i64 @make_tuple2(ptr %proc, i64 139, i64 %tc_fdt)
  ret i64 %tc_res
tc_conn_err:
  %tc_ea = call i64 @atom_intern(ptr @.s_econnref, i64 12)
  %tc_et = call i64 @make_tuple2(ptr %proc, i64 203, i64 %tc_ea)
  ret i64 %tc_et
b_tcp_listen:
  %tl_port64 = ashr i64 %a0, 4
  %tl_port32 = trunc i64 %tl_port64 to i32
  %tl_fd32 = call i32 @hal_tcp_listen(i32 %tl_port32)
  %tcpl_ok = icmp sge i32 %tl_fd32, 0
  br i1 %tcpl_ok, label %b_tcp_listen_ok, label %tcp_err_closed
b_tcp_listen_ok:
  %tl_fd64 = sext i32 %tl_fd32 to i64
  %tl_sh = shl i64 %tl_fd64, 4
  %tl_fdt = or i64 %tl_sh, 15
  %tl_res = call i64 @make_tuple2(ptr %proc, i64 139, i64 %tl_fdt)
  ret i64 %tl_res

c_tacc:
  %is_tacc = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_accept, i64 6)
  br i1 %is_tacc, label %b_tcp_accept, label %c_trecv
b_tcp_accept:
  %ta_fd64 = ashr i64 %a0, 4
  %ta_fd32 = trunc i64 %ta_fd64 to i32
  %ta_has_to = icmp eq i64 %arity, 2
  br i1 %ta_has_to, label %b_tcp_acc_chk_inf, label %b_tcp_acc_do
b_tcp_acc_chk_inf:
  %ta_is_inf = icmp eq i64 %a1, 1163 ; 'infinity'
  br i1 %ta_is_inf, label %b_tcp_acc_do, label %b_tcp_acc_poll
b_tcp_acc_poll:
  %ta_to64 = ashr i64 %a1, 4
  %ta_to32 = trunc i64 %ta_to64 to i32
  %ta_pr = call i32 @hal_tcp_poll_read(i32 %ta_fd32, i32 %ta_to32)
  %ta_pr_zero = icmp eq i32 %ta_pr, 0
  br i1 %ta_pr_zero, label %tcp_err_timeout, label %b_tcp_acc_pr_ok
b_tcp_acc_pr_ok:
  %ta_pr_neg = icmp slt i32 %ta_pr, 0
  br i1 %ta_pr_neg, label %tcp_err_closed, label %b_tcp_acc_do
b_tcp_acc_do:
  %ta_cfd32 = call i32 @hal_tcp_accept(i32 %ta_fd32)
  %tcpa_ok = icmp sge i32 %ta_cfd32, 0
  br i1 %tcpa_ok, label %b_tcp_acc_ok, label %tcp_err_closed
b_tcp_acc_ok:
  %ta_cfd64 = sext i32 %ta_cfd32 to i64
  %ta_sh = shl i64 %ta_cfd64, 4
  %ta_fdt = or i64 %ta_sh, 15
  %ta_res = call i64 @make_tuple2(ptr %proc, i64 139, i64 %ta_fdt)
  ret i64 %ta_res

c_trecv:
  %is_trecv = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_recv, i64 4)
  br i1 %is_trecv, label %b_tcp_recv, label %c_tsend
b_tcp_recv:
  %tr_fd64 = ashr i64 %a0, 4
  %tr_fd32 = trunc i64 %tr_fd64 to i32
  %tr_has_to = icmp eq i64 %arity, 3
  br i1 %tr_has_to, label %b_tcp_recv_chk_inf, label %b_tcp_recv_do
b_tcp_recv_chk_inf:
  %tr_is_inf = icmp eq i64 %a2, 1163 ; 'infinity'
  br i1 %tr_is_inf, label %b_tcp_recv_do, label %b_tcp_recv_poll
b_tcp_recv_poll:
  %tr_to64 = ashr i64 %a2, 4
  %tr_to32 = trunc i64 %tr_to64 to i32
  %tr_pr = call i32 @hal_tcp_poll_read(i32 %tr_fd32, i32 %tr_to32)
  %tr_pr_zero = icmp eq i32 %tr_pr, 0
  br i1 %tr_pr_zero, label %tcp_err_timeout, label %b_tcp_recv_pr_ok
b_tcp_recv_pr_ok:
  %tr_pr_neg = icmp slt i32 %tr_pr, 0
  br i1 %tr_pr_neg, label %tcp_err_closed, label %b_tcp_recv_do
b_tcp_recv_do:
  %tr_req = ashr i64 %a1, 4
  %tr_is0 = icmp sle i64 %tr_req, 0
  %tr_len = select i1 %tr_is0, i64 8192, i64 %tr_req
  %tr_pg0 = add i64 %tr_len, 4095
  %tr_pgs = lshr i64 %tr_pg0, 12
  %tr_buf = call ptr @hal_alloc_pages(i64 %tr_pgs, i64 0)
  %tr_n = call i64 @hal_tcp_recv(i32 %tr_fd32, ptr %tr_buf, i64 %tr_len)
  %tr_ok = icmp sgt i64 %tr_n, 0
  br i1 %tr_ok, label %b_tcp_recv_ok, label %b_tcp_recv_err
b_tcp_recv_ok:
  %tr_bin = call i64 @term_make_bin(ptr %proc, ptr %tr_buf, i64 %tr_n)
  call void @hal_free_pages(ptr %tr_buf, i64 %tr_pgs)
  %tr_res = call i64 @make_tuple2(ptr %proc, i64 139, i64 %tr_bin)
  ret i64 %tr_res
b_tcp_recv_err:
  call void @hal_free_pages(ptr %tr_buf, i64 %tr_pgs)
  br label %tcp_err_closed

c_tsend:
  %is_tsend = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_send, i64 4)
  br i1 %is_tsend, label %b_tcp_send, label %c_tclose
b_tcp_send:
  %ts_fd64 = ashr i64 %a0, 4
  %ts_fd32 = trunc i64 %ts_fd64 to i32
  %ts_buf = call ptr @hal_alloc_pages(i64 4, i64 0)
  %ts_pos = alloca i64, align 8
  store i64 0, ptr %ts_pos, align 8
  call void @iolist_flatten(i64 %a1, ptr %ts_buf, ptr %ts_pos, i64 16384)
  %ts_len = load i64, ptr %ts_pos, align 8
  %ts_rc = call i64 @hal_tcp_send(i32 %ts_fd32, ptr %ts_buf, i64 %ts_len)
  call void @hal_free_pages(ptr %ts_buf, i64 4)
  %ts_ok = icmp sge i64 %ts_rc, 0
  br i1 %ts_ok, label %b_tcp_send_ok, label %tcp_err_closed
b_tcp_send_ok:
  ret i64 139 ; ok

c_tclose:
  %is_tclose = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_close, i64 5)
  br i1 %is_tclose, label %b_tcp_close, label %undef_err
b_tcp_close:
  %tc_fd64 = ashr i64 %a0, 4
  %tc_fd32 = trunc i64 %tc_fd64 to i32
  call void @hal_tcp_close(i32 %tc_fd32)
  ret i64 139 ; ok

tcp_err_closed:
  %cl_atom = call i64 @atom_intern(ptr @.s_closed, i64 6)
  %cl_tup = call i64 @make_tuple2(ptr %proc, i64 203, i64 %cl_atom)
  ret i64 %cl_tup

tcp_err_timeout:
  ; ATOM_ERROR = 203, ATOM_TIMEOUT = 1227 ((19<<6)|11)
  %to_tup = call i64 @make_tuple2(ptr %proc, i64 203, i64 1227)
  ret i64 %to_tup

; =============================================================================
; Module: binary
; =============================================================================
mod_binary:
  %is_bspl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_split, i64 5)
  br i1 %is_bspl, label %b_bin_split, label %c_bpart

b_bin_split:
  ; binary:split(Subject, Pattern) or binary:split(Subject, Pattern, Opts)
  %bs_ha = and i64 %a0, -4
  %bs_hp = inttoptr i64 %bs_ha to ptr
  %bs_hbp = getelementptr i64, ptr %bs_hp, i64 1
  %bs_hbits = load i64, ptr %bs_hbp, align 8
  %bs_hlen = lshr i64 %bs_hbits, 3
  %bs_hdata = call ptr @term_bin_data(i64 %a0)

  %bs_pa = and i64 %a1, -4
  %bs_pp = inttoptr i64 %bs_pa to ptr
  %bs_pbp = getelementptr i64, ptr %bs_pp, i64 1
  %bs_pbits = load i64, ptr %bs_pbp, align 8
  %bs_plen = lshr i64 %bs_pbits, 3
  %bs_pdata = call ptr @term_bin_data(i64 %a1)

  ; Check if arity == 3 and Opts contains 'global'
  %bs_has_opt = icmp eq i64 %arity, 3
  %bs_glob_atom = call i64 @atom_intern(ptr @.s_global, i64 6)
  br i1 %bs_has_opt, label %bs_chk_glob, label %bs_run_split

bs_chk_glob:
  br label %bs_gloop
bs_gloop:
  %bs_oc = phi i64 [ %a2, %bs_chk_glob ], [ %bs_otl, %bs_gcont ]
  %bs_opt = and i64 %bs_oc, 3
  %bs_oisl = icmp eq i64 %bs_opt, 1
  br i1 %bs_oisl, label %bs_gbody, label %bs_run_split
bs_gbody:
  %bs_oa = and i64 %bs_oc, -4
  %bs_op = inttoptr i64 %bs_oa to ptr
  %bs_ohd = load i64, ptr %bs_op, align 8
  %bs_otlp = getelementptr i64, ptr %bs_op, i64 1
  %bs_otl = load i64, ptr %bs_otlp, align 8
  %bs_isg = icmp eq i64 %bs_ohd, %bs_glob_atom
  br i1 %bs_isg, label %bs_run_split, label %bs_gcont
bs_gcont:
  br label %bs_gloop

bs_run_split:
  %bs_is_global = phi i1 [ false, %b_bin_split ], [ false, %bs_gloop ], [ true, %bs_gbody ]
  br label %bs_sloop

bs_sloop:
  %bs_pos = phi i64 [ 0, %bs_run_split ], [ %bs_next_pos, %bs_sfound_more ]
  %bs_acc = phi i64 [ 59, %bs_run_split ], [ %bs_acc_more, %bs_sfound_more ]
  %bs_idx = call i64 @find_subseq(ptr %bs_hdata, i64 %bs_hlen, i64 %bs_pos, ptr %bs_pdata, i64 %bs_plen)
  %bs_found = icmp sge i64 %bs_idx, 0
  br i1 %bs_found, label %bs_sfound, label %bs_srest

bs_sfound:
  %bs_seglen = sub i64 %bs_idx, %bs_pos
  %bs_segp = getelementptr i8, ptr %bs_hdata, i64 %bs_pos
  %bs_segb = call i64 @term_make_bin(ptr %proc, ptr %bs_segp, i64 %bs_seglen)
  %bs_acc_more = call i64 @term_make_cons(ptr %proc, i64 %bs_segb, i64 %bs_acc)
  %bs_next_pos = add i64 %bs_idx, %bs_plen
  br i1 %bs_is_global, label %bs_sfound_more, label %bs_sfound_once

bs_sfound_more:
  br label %bs_sloop

bs_sfound_once:
  %bs_rlen1 = sub i64 %bs_hlen, %bs_next_pos
  %bs_rp1 = getelementptr i8, ptr %bs_hdata, i64 %bs_next_pos
  %bs_rb1 = call i64 @term_make_bin(ptr %proc, ptr %bs_rp1, i64 %bs_rlen1)
  %bs_acc1 = call i64 @term_make_cons(ptr %proc, i64 %bs_rb1, i64 %bs_acc_more)
  %bs_res1 = call i64 @list_reverse2(ptr %proc, i64 %bs_acc1, i64 59)
  ret i64 %bs_res1

bs_srest:
  %bs_rlen2 = sub i64 %bs_hlen, %bs_pos
  %bs_rp2 = getelementptr i8, ptr %bs_hdata, i64 %bs_pos
  %bs_rb2 = call i64 @term_make_bin(ptr %proc, ptr %bs_rp2, i64 %bs_rlen2)
  %bs_acc2 = call i64 @term_make_cons(ptr %proc, i64 %bs_rb2, i64 %bs_acc)
  %bs_res2 = call i64 @list_reverse2(ptr %proc, i64 %bs_acc2, i64 59)
  ret i64 %bs_res2

c_bpart:
  %is_bpart = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_part, i64 4)
  br i1 %is_bpart, label %b_bin_part, label %c_bmatch
b_bin_part:
  %bp_a = and i64 %a0, -4
  %bp_p = inttoptr i64 %bp_a to ptr
  %bp_data = call ptr @term_bin_data(i64 %a0)
  %bp_pos = ashr i64 %a1, 4
  %bp_len = ashr i64 %a2, 4
  %bp_src = getelementptr i8, ptr %bp_data, i64 %bp_pos
  %bp_res = call i64 @term_make_bin(ptr %proc, ptr %bp_src, i64 %bp_len)
  ret i64 %bp_res

c_bmatch:
  %is_bmatch = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_match, i64 5)
  br i1 %is_bmatch, label %b_bin_match, label %undef_err
b_bin_match:
  %bm_ha = and i64 %a0, -4
  %bm_hp = inttoptr i64 %bm_ha to ptr
  %bm_hbp = getelementptr i64, ptr %bm_hp, i64 1
  %bm_hbits = load i64, ptr %bm_hbp, align 8
  %bm_hlen = lshr i64 %bm_hbits, 3
  %bm_hdata = getelementptr i64, ptr %bm_hp, i64 2

  %bm_pa = and i64 %a1, -4
  %bm_pp = inttoptr i64 %bm_pa to ptr
  %bm_pbp = getelementptr i64, ptr %bm_pp, i64 1
  %bm_pbits = load i64, ptr %bm_pbp, align 8
  %bm_plen = lshr i64 %bm_pbits, 3
  %bm_pdata = getelementptr i64, ptr %bm_pp, i64 2

  %bm_idx = call i64 @find_subseq(ptr %bm_hdata, i64 %bm_hlen, i64 0, ptr %bm_pdata, i64 %bm_plen)
  %bm_ok = icmp sge i64 %bm_idx, 0
  br i1 %bm_ok, label %b_bin_match_hit, label %b_bin_match_miss
b_bin_match_hit:
  %bm_ish = shl i64 %bm_idx, 4
  %bm_it = or i64 %bm_ish, 15
  %bm_lsh = shl i64 %bm_plen, 4
  %bm_lt = or i64 %bm_lsh, 15
  %bm_tup = call i64 @make_tuple2(ptr %proc, i64 %bm_it, i64 %bm_lt)
  ret i64 %bm_tup
b_bin_match_miss:
  %bm_nm = call i64 @atom_intern(ptr @.s_nomatch, i64 7)
  ret i64 %bm_nm

; =============================================================================
; Module: erts_internal
; =============================================================================
mod_ertsi:
  %is_ttype = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ttype, i64 9)
  br i1 %is_ttype, label %b_ei_ttype, label %c_ei_dirty
b_ei_ttype:
  %eitt_r = call i64 @sys_term_type(i64 %a0)
  ret i64 %eitt_r
c_ei_dirty:
  %is_edirty = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_dirty, i64 26)
  br i1 %is_edirty, label %ret_false, label %c_ei_gc
c_ei_gc:
  %is_egc = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_gc, i64 15)
  br i1 %is_egc, label %ret_true, label %c_ei_tunit
c_ei_tunit:
  %is_etu = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_tunit, i64 9)
  br i1 %is_etu, label %b_ei_tunit, label %c_ei_cmpt
b_ei_tunit:
  ret i64 16000000015 ; 1000000000
c_ei_cmpt:
  %is_cmpt = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_cmpterm, i64 8)
  br i1 %is_cmpt, label %b_ei_cmp, label %c_ei_mapnxt
b_ei_cmp:
  %eic_r = call i64 @term_compare(i64 %a0, i64 %a1)
  %eic_sh = shl i64 %eic_r, 4
  %eic_t = or i64 %eic_sh, 15
  ret i64 %eic_t

c_ei_mapnxt:
  %is_mnx = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mapnxt, i64 8)
  br i1 %is_mnx, label %b_ei_mapnxt, label %c_ei_mciter
c_ei_mciter:
  %is_mci = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_mciter, i64 11)
  br i1 %is_mci, label %b_ei_mciter, label %undef_err
b_ei_mciter:
  ; erts_internal:mc_iterator(Map) -> {K0, V0, {K1, V1, ... none}} | none
  %mci_none = call i64 @atom_intern(ptr @.s_none, i64 4)
  %mci_pt = and i64 %a0, 3
  %mci_isb = icmp eq i64 %mci_pt, 2
  br i1 %mci_isb, label %b_ei_mciter_go, label %badarg
b_ei_mciter_go:
  %mci_a = and i64 %a0, -4
  %mci_p = inttoptr i64 %mci_a to ptr
  %mci_sp = getelementptr i64, ptr %mci_p, i64 1
  %mci_sz = load i64, ptr %mci_sp, align 8
  br label %mci_loop
mci_loop:
  %mcii = phi i64 [ %mci_sz, %b_ei_mciter_go ], [ %mcii1, %mci_body ]
  %mci_acc = phi i64 [ %mci_none, %b_ei_mciter_go ], [ %mci_acc1, %mci_body ]
  %mcic = icmp sgt i64 %mcii, 0
  br i1 %mcic, label %mci_body, label %mci_done
mci_body:
  %mcii1 = sub i64 %mcii, 1
  %mci_ko = add i64 2, %mcii1
  %mci_vb = add i64 2, %mci_sz
  %mci_vo = add i64 %mci_vb, %mcii1
  %mci_kp = getelementptr i64, ptr %mci_p, i64 %mci_ko
  %mci_vp = getelementptr i64, ptr %mci_p, i64 %mci_vo
  %mci_k = load i64, ptr %mci_kp, align 8
  %mci_v = load i64, ptr %mci_vp, align 8
  %mci_acc1 = call i64 @make_tuple3(ptr %proc, i64 %mci_k, i64 %mci_v, i64 %mci_acc)
  br label %mci_loop
mci_done:
  ret i64 %mci_acc
b_ei_mapnxt:
  ; erts_internal:map_next(Idx, Map, Action)
  ; Action: List/[] (Acc) -> [{K,V}|Acc], assoc -> [{K,V}], keys -> [K], values -> [V], iterator -> {K,V,...|none}
  %mn_a2_pt = and i64 %a2, 3
  %mn_a2_is_nil  = icmp eq i64 %a2, 59
  %mn_a2_is_cons = icmp eq i64 %mn_a2_pt, 1
  %mn_is_acc_lst = or i1 %mn_a2_is_nil, %mn_a2_is_cons
  %mn_a2_at = and i64 %a2, 63
  %mn_a2_is_atom = icmp eq i64 %mn_a2_at, 11
  br i1 %mn_a2_is_atom, label %mn_chk_atom, label %mn_init_run
mn_chk_atom:
  %mn_al = alloca i64, align 8
  %mn_an = call ptr @atom_name(i64 %a2, ptr %mn_al)
  %mn_alen = load i64, ptr %mn_al, align 8
  %mn_at_assoc = call i1 @streq(ptr %mn_an, i64 %mn_alen, ptr @.s_assoc, i64 5)
  %mn_at_keys  = call i1 @streq(ptr %mn_an, i64 %mn_alen, ptr @.s_keys, i64 4)
  %mn_at_vals  = call i1 @streq(ptr %mn_an, i64 %mn_alen, ptr @.s_values, i64 6)
  br label %mn_init_run
mn_init_run:
  %mn_is_assoc_a = phi i1 [ false, %b_ei_mapnxt ], [ %mn_at_assoc, %mn_chk_atom ]
  %mn_is_keys    = phi i1 [ false, %b_ei_mapnxt ], [ %mn_at_keys, %mn_chk_atom ]
  %mn_is_vals    = phi i1 [ false, %b_ei_mapnxt ], [ %mn_at_vals, %mn_chk_atom ]
  %mn_is_assoc   = or i1 %mn_is_acc_lst, %mn_is_assoc_a
  %mn_ak = or i1 %mn_is_assoc, %mn_is_keys
  %mn_is_list_mode = or i1 %mn_ak, %mn_is_vals
  %mn_none = call i64 @atom_intern(ptr @.s_none, i64 4)
  %mn_base_lst = select i1 %mn_is_acc_lst, i64 %a2, i64 59
  %mn_init_acc = select i1 %mn_is_list_mode, i64 %mn_base_lst, i64 %mn_none
  %mn_a = and i64 %a1, -4
  %mnx_p = inttoptr i64 %mn_a to ptr
  %mnx_sp = getelementptr i64, ptr %mnx_p, i64 1
  %mn_sz = load i64, ptr %mnx_sp, align 8
  %mn_idx0 = ashr i64 %a0, 4
  br label %mn_loop
mn_loop:
  %mni = phi i64 [ %mn_sz, %mn_init_run ], [ %mni1, %mn_step_done ]
  %mn_acc = phi i64 [ %mn_init_acc, %mn_init_run ], [ %mn_acc1, %mn_step_done ]
  %mnxc = icmp sgt i64 %mni, %mn_idx0
  br i1 %mnxc, label %mn_body, label %mn_done
mn_body:
  %mni1 = sub i64 %mni, 1
  %mn_ko = add i64 2, %mni1
  %mn_vb = add i64 2, %mn_sz
  %mn_vo = add i64 %mn_vb, %mni1
  %mn_kp = getelementptr i64, ptr %mnx_p, i64 %mn_ko
  %mn_vp = getelementptr i64, ptr %mnx_p, i64 %mn_vo
  %mn_k = load i64, ptr %mn_kp, align 8
  %mn_v = load i64, ptr %mn_vp, align 8
  br i1 %mn_is_assoc, label %mn_do_assoc, label %mn_chk_kv
mn_do_assoc:
  %mn_kv2 = call i64 @make_tuple2(ptr %proc, i64 %mn_k, i64 %mn_v)
  %mn_a_acc = call i64 @term_make_cons(ptr %proc, i64 %mn_kv2, i64 %mn_acc)
  br label %mn_step_done
mn_chk_kv:
  br i1 %mn_is_keys, label %mn_do_key, label %mn_chk_v
mn_do_key:
  %mn_k_acc = call i64 @term_make_cons(ptr %proc, i64 %mn_k, i64 %mn_acc)
  br label %mn_step_done
mn_chk_v:
  br i1 %mn_is_vals, label %mn_do_val, label %mn_do_iter
mn_do_val:
  %mn_v_acc = call i64 @term_make_cons(ptr %proc, i64 %mn_v, i64 %mn_acc)
  br label %mn_step_done
mn_do_iter:
  %mn_i_acc = call i64 @make_tuple3(ptr %proc, i64 %mn_k, i64 %mn_v, i64 %mn_acc)
  br label %mn_step_done
mn_step_done:
  %mn_acc1 = phi i64 [ %mn_a_acc, %mn_do_assoc ], [ %mn_k_acc, %mn_do_key ], [ %mn_v_acc, %mn_do_val ], [ %mn_i_acc, %mn_do_iter ]
  br label %mn_loop
mn_done:
  ret i64 %mn_acc

; =============================================================================
; Module: code
; =============================================================================
mod_code:
  %is_crd = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_rootdir, i64 8)
  br i1 %is_crd, label %b_code_rd, label %c_code_gp
b_code_rd:
  %crd_l = call i64 @sys_bytes_to_list(ptr %proc, ptr @.s_otproot, i64 37)
  ret i64 %crd_l
c_code_gp:
  %is_cgp = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_getpath, i64 8)
  br i1 %is_cgp, label %b_code_gp, label %c_code_stk
b_code_gp:
  %cgp_s = call i64 @sys_bytes_to_list(ptr %proc, ptr @.s_dotdir, i64 1)
  %cgp_l = call i64 @term_make_cons(ptr %proc, i64 %cgp_s, i64 59)
  ret i64 %cgp_l
c_code_stk:
  %is_cstk = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isstick, i64 9)
  br i1 %is_cstk, label %ret_false, label %c_code_wh
c_code_wh:
  %is_cwh = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_which, i64 5)
  br i1 %is_cwh, label %b_code_wh, label %c_code_isload
b_code_wh:
  %cwh_isnat = icmp eq i64 %a0, 1291
  br i1 %cwh_isnat, label %b_cwh_pre, label %b_cwh_chk
b_cwh_chk:
  %cwh_m = call ptr @beam_find_loaded_module(i64 %a0)
  %cwh_ok = icmp ne ptr %cwh_m, null
  br i1 %cwh_ok, label %b_cwh_pre, label %b_cwh_no
b_cwh_pre:
  %cwh_pa = call i64 @atom_intern(ptr @.s_preld, i64 9)
  ret i64 %cwh_pa
b_cwh_no:
  %cwh_na = call i64 @atom_intern(ptr @.s_nonex, i64 12)
  ret i64 %cwh_na
c_code_isload:
  %is_cisl = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_isload, i64 9)
  br i1 %is_cisl, label %b_code_isload, label %c_code_ens
b_code_isload:
  %cil_m = call ptr @beam_find_loaded_module(i64 %a0)
  %cil_ok = icmp ne ptr %cil_m, null
  br i1 %cil_ok, label %b_cil_yes, label %ret_false
b_cil_yes:
  %cil_f = call i64 @atom_intern(ptr @.s_file, i64 4)
  %cil_p = call i64 @atom_intern(ptr @.s_preld, i64 9)
  %cil_t = call i64 @make_tuple2(ptr %proc, i64 %cil_f, i64 %cil_p)
  ret i64 %cil_t

c_code_ens:
  %is_cens = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_ensload, i64 13)
  br i1 %is_cens, label %b_code_ens, label %c_code_lb
b_code_ens:
  %cen_m = call ptr @beam_find_module(i64 %a0)
  %cen_ok = icmp ne ptr %cen_m, null
  br i1 %cen_ok, label %b_cen_yes, label %b_cen_no
b_cen_yes:
  %cen_ma = call i64 @atom_intern(ptr @.s_module, i64 6)
  %cen_t = call i64 @make_tuple2(ptr %proc, i64 %cen_ma, i64 %a0)
  ret i64 %cen_t
b_cen_no:
  %cen_nf = call i64 @atom_intern(ptr @.s_nofile, i64 6)
  %cen_et = call i64 @make_tuple2(ptr %proc, i64 203, i64 %cen_nf)
  ret i64 %cen_et

c_code_lb:
  %is_clb = call i1 @streq(ptr %fname, i64 %flen, ptr @.f_loadbin, i64 11)
  br i1 %is_clb, label %b_code_lb, label %undef_err
b_code_lb:
  ; code:load_binary(ModAtom, Filename, BeamBinary)
  %clb_pt = and i64 %a2, 3
  %clb_isb = icmp eq i64 %clb_pt, 2
  br i1 %clb_isb, label %b_clb_hdr, label %badarg
b_clb_hdr:
  %clb_a = and i64 %a2, -4
  %clb_p = inttoptr i64 %clb_a to ptr
  %clb_h = load i64, ptr %clb_p, align 8
  %clb_sub = and i64 %clb_h, 63
  %clb_isbin1 = icmp eq i64 %clb_sub, 32
  %clb_isbin2 = icmp eq i64 %clb_sub, 40
  %clb_isbin = or i1 %clb_isbin1, %clb_isbin2
  br i1 %clb_isbin, label %b_clb_load, label %badarg
b_clb_load:
  %clb_bp = getelementptr i64, ptr %clb_p, i64 1
  %clb_bits = load i64, ptr %clb_bp, align 8
  %clb_len = lshr i64 %clb_bits, 3
  %clb_data = call ptr @term_bin_data(i64 %a2)
  %clb_m = call ptr @beam_load_module(ptr %clb_data, i64 %clb_len)
  %clb_ok = icmp ne ptr %clb_m, null
  br i1 %clb_ok, label %b_cen_yes, label %b_cen_no

ret_false:
  ret i64 11
badarg:
  %ba_r = call i64 @bif_raise(ptr %proc, i64 203, i64 331) ; error:badarg
  ret i64 %ba_r
badarith:
  %br_r = call i64 @bif_raise(ptr %proc, i64 203, i64 395) ; error:badarith
  ret i64 %br_r
}

; =============================================================================
; Process Registry Helpers (register/2, whereis/1)
; =============================================================================

define internal i64 @bif_register_impl(i64 %name_atom, i64 %pid) {
entry:
  br label %spin
spin:
  %lk = cmpxchg ptr @g_reg_lock, i64 0, i64 1 acquire monotonic
  %ok = extractvalue { i64, i1 } %lk, 1
  br i1 %ok, label %search, label %spin
search:
  br label %loop
loop:
  %i = phi i64 [ 0, %search ], [ %i_n, %cont ]
  %cmp = icmp slt i64 %i, 256
  br i1 %cmp, label %body, label %full
body:
  %np = getelementptr [256 x i64], ptr @g_reg_names, i64 0, i64 %i
  %nv = load i64, ptr %np, align 8
  %is_empty = icmp eq i64 %nv, 0
  %is_same = icmp eq i64 %nv, %name_atom
  %use = or i1 %is_empty, %is_same
  br i1 %use, label %store_it, label %cont
store_it:
  store i64 %name_atom, ptr %np, align 8
  %pp = getelementptr [256 x i64], ptr @g_reg_pids, i64 0, i64 %i
  store i64 %pid, ptr %pp, align 8
  store atomic i64 0, ptr @g_reg_lock release, align 8
  ret i64 75 ; true
cont:
  %i_n = add i64 %i, 1
  br label %loop
full:
  store atomic i64 0, ptr @g_reg_lock release, align 8
  ret i64 11 ; false
}

define internal i64 @bif_whereis_impl(i64 %name_atom) {
entry:
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %i_n, %cont ]
  %cmp = icmp slt i64 %i, 256
  br i1 %cmp, label %body, label %not_found
body:
  %np = getelementptr [256 x i64], ptr @g_reg_names, i64 0, i64 %i
  %nv = load i64, ptr %np, align 8
  %eq = icmp eq i64 %nv, %name_atom
  br i1 %eq, label %found, label %cont
found:
  %pp = getelementptr [256 x i64], ptr @g_reg_pids, i64 0, i64 %i
  %pid = load i64, ptr %pp, align 8
  ret i64 %pid
cont:
  %i_n = add i64 %i, 1
  br label %loop
not_found:
  ret i64 267 ; undefined
}
