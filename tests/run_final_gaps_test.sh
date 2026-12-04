#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

ERLC="${ERLC:-/Users/mio/.asdf/shims/erlc}"
CLANG="${CLANG:-/opt/homebrew/opt/llvm/bin/clang}"
XBEAM="${XBEAM:-build/host/xbeam}"
OTP_STDLIB_EBIN="${OTP_STDLIB_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/stdlib-7.0/ebin}"
OTP_KERNEL_EBIN="${OTP_KERNEL_EBIN:-/Users/mio/.asdf/installs/erlang/28.0/lib/kernel-10.3/ebin}"
OUT_DIR="build/tests"

mkdir -p "$OUT_DIR"

TMP_C="/tmp/xbeam_test_nif.c"
if [ "$(uname -s)" = "Darwin" ]; then
    TMP_LIB="/tmp/xbeam_test_nif.dylib"
    SHARED_FLAGS="-shared -fPIC -undefined dynamic_lookup"
else
    TMP_LIB="/tmp/xbeam_test_nif.so"
    SHARED_FLAGS="-shared -fPIC"
fi
trap 'rm -f "$TMP_C" "$TMP_LIB"' EXIT

echo "=== Building temporary C-ABI test NIF in /tmp (never in ir/) ==="
cat > "$TMP_C" << 'EOF'
#include <stdint.h>
#include <stddef.h>

typedef uint64_t ERL_NIF_TERM;
typedef struct enif_environment_t ErlNifEnv;
typedef struct enif_resource_type_t ErlNifResourceType;

typedef struct {
    size_t size;
    unsigned char *data;
} ErlNifBinary;

typedef struct {
    const char *name;
    unsigned arity;
    ERL_NIF_TERM (*fptr)(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]);
    unsigned flags;
} ErlNifFunc;

typedef struct {
    int major;
    int minor;
    const char *name;
    int num_of_funcs;
    ErlNifFunc *funcs;
    int (*load)(ErlNifEnv *env, void **priv_data, ERL_NIF_TERM load_info);
    int (*reload)(ErlNifEnv *env, void **priv_data, ERL_NIF_TERM load_info);
    int (*upgrade)(ErlNifEnv *env, void **priv_data, void **old_priv_data, ERL_NIF_TERM load_info);
    void (*unload)(ErlNifEnv *env, void *priv_data);
    const char *vm_variant;
    unsigned options;
    size_t sizeof_ErlNifResourceTypeInit;
    const char *min_erts;
} ErlNifEntry;

/* Imported from xbeam's pure LLVM IR ir/core/nif.ll */
extern int enif_get_int64(ErlNifEnv *env, ERL_NIF_TERM term, int64_t *ip);
extern ERL_NIF_TERM enif_make_int64(ErlNifEnv *env, int64_t i);
extern int enif_inspect_binary(ErlNifEnv *env, ERL_NIF_TERM bin_term, ErlNifBinary *bin);
extern ERL_NIF_TERM enif_make_tuple2(ErlNifEnv *env, ERL_NIF_TERM e1, ERL_NIF_TERM e2);
extern ERL_NIF_TERM enif_make_badarg(ErlNifEnv *env);
extern void *enif_priv_data(ErlNifEnv *env);
extern void *enif_alloc(size_t size);
extern ErlNifResourceType *enif_open_resource_type(
    ErlNifEnv *env, const char *module_str, const char *name,
    void (*dtor)(ErlNifEnv *, void *), int flags, int *tried);
extern void *enif_alloc_resource(ErlNifResourceType *type, size_t size);
extern ERL_NIF_TERM enif_make_resource(ErlNifEnv *env, void *obj);
extern int enif_get_resource(ErlNifEnv *env, ERL_NIF_TERM term, ErlNifResourceType *type, void **objp);
extern void enif_release_resource(void *obj);

typedef struct {
    int64_t offset;
    ErlNifResourceType *res_type;
} MyPriv;

static int nif_load(ErlNifEnv *env, void **priv_data, ERL_NIF_TERM load_info) {
    int64_t off = 0;
    if (!enif_get_int64(env, load_info, &off)) {
        return -1;
    }
    MyPriv *priv = (MyPriv *)enif_alloc(sizeof(MyPriv));
    if (!priv) return -1;
    priv->offset = off;
    int tried = 0;
    priv->res_type = enif_open_resource_type(env, NULL, "xbeam_res", NULL, 1, &tried);
    *priv_data = priv;
    return 0;
}

static ERL_NIF_TERM nif_add(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
    int64_t a = 0, b = 0;
    if (argc != 2 || !enif_get_int64(env, argv[0], &a) || !enif_get_int64(env, argv[1], &b)) {
        return enif_make_badarg(env);
    }
    MyPriv *priv = (MyPriv *)enif_priv_data(env);
    int64_t off = priv ? priv->offset : 0;
    return enif_make_int64(env, a + b + off);
}

static ERL_NIF_TERM nif_bin_sum(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
    ErlNifBinary bin;
    if (argc != 1 || !enif_inspect_binary(env, argv[0], &bin)) {
        return enif_make_badarg(env);
    }
    int64_t sum = 0;
    for (size_t i = 0; i < bin.size; i++) {
        sum += (int64_t)bin.data[i];
    }
    return enif_make_tuple2(env, enif_make_int64(env, (int64_t)bin.size), enif_make_int64(env, sum));
}

static ERL_NIF_TERM nif_res_new(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
    int64_t val = 0;
    if (argc != 1 || !enif_get_int64(env, argv[0], &val)) {
        return enif_make_badarg(env);
    }
    MyPriv *priv = (MyPriv *)enif_priv_data(env);
    int64_t *box = (int64_t *)enif_alloc_resource(priv->res_type, sizeof(int64_t));
    if (!box) return enif_make_badarg(env);
    *box = val;
    ERL_NIF_TERM term = enif_make_resource(env, box);
    enif_release_resource(box);
    return term;
}

static ERL_NIF_TERM nif_res_get(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
    MyPriv *priv = (MyPriv *)enif_priv_data(env);
    void *obj = NULL;
    if (argc != 1 || !enif_get_resource(env, argv[0], priv->res_type, &obj)) {
        return enif_make_badarg(env);
    }
    int64_t val = *(int64_t *)obj;
    return enif_make_int64(env, val);
}

static ErlNifFunc nif_funcs[] = {
    {"nif_add", 2, nif_add, 0},
    {"nif_bin_sum", 1, nif_bin_sum, 0},
    {"nif_res_new", 1, nif_res_new, 0},
    {"nif_res_get", 1, nif_res_get, 0},
};

static ErlNifEntry nif_entry = {
    2, 16, "t13_final_gaps", 4, nif_funcs,
    nif_load, NULL, NULL, NULL,
    "beam.vanilla", 0, 0, "erts-16.0"
};

ErlNifEntry *nif_init(void) {
    return &nif_entry;
}
EOF

"$CLANG" $SHARED_FLAGS "$TMP_C" -o "$TMP_LIB"

echo "=== Compiling tests/t13_final_gaps.erl ==="
"$ERLC" -o "$OUT_DIR" tests/t13_final_gaps.erl

for MODE in "JIT" "INTERP"; do
    EXTRA=""
    if [ "$MODE" = "INTERP" ]; then
        EXTRA="--no-jit"
    fi
    echo "=== Running Final Milestone 18 Gaps Test in xbeam [$MODE] (--smp 4 --numa 2 $EXTRA) ==="
    OUTPUT=$("$XBEAM" --smp 4 --numa 2 $EXTRA \
        -pa "$OUT_DIR" \
        -pa "$OTP_STDLIB_EBIN" \
        -pa "$OTP_KERNEL_EBIN" \
        -s t13_final_gaps main 2>&1)

    echo "$OUTPUT"

    if echo "$OUTPUT" | grep -Fq "FINAL_GAPS_PASS"; then
        echo "PASS [Final Gaps $MODE: Live C-ABI NIF + file:list_dir/read_file_info + hibernate/3 + Observability]"
    else
        echo "FAIL [Final Gaps $MODE] expected FINAL_GAPS_PASS"
        exit 1
    fi
done
