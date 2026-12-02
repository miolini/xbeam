#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "=== [1/3] Pure LLVM IR Audit ==="
BAD_FILES=$(find ir -type f \( -name '*.c' -o -name '*.h' -o -name '*.cpp' -o -name '*.cc' -o -name '*.rs' -o -name '*.zig' -o -name '*.s' -o -name '*.S' \) 2>/dev/null || true)
if [ -n "$BAD_FILES" ]; then
    echo "FAIL: Forbidden non-IR source files found in ir/:"
    echo "$BAD_FILES"
    exit 1
fi

LL_COUNT=$(find ir -type f -name '*.ll' 2>/dev/null | wc -l | tr -d ' ')
LD_COUNT=$(find ir -type f -name '*.ld' 2>/dev/null | wc -l | tr -d ' ')
OTHER_FILES=$(find ir -type f ! -name '*.ll' ! -name '*.ld' 2>/dev/null || true)
echo "OK: ir/ contains $LL_COUNT .ll file(s) and $LD_COUNT .ld linker script(s), 0 forbidden files."
if [ -n "$OTHER_FILES" ]; then
    echo "WARNING: Unexpected non-.ll/.ld files in ir/:"
    echo "$OTHER_FILES"
fi

echo "=== [2/3] Target-Independent IR Triple/Datalayout Audit ==="
BAD_TRIPLE=$(grep -rnE '^target (triple|datalayout)' ir/core ir/runtime ir/jit 2>/dev/null || true)
if [ -n "$BAD_TRIPLE" ]; then
    echo "FAIL: Target-independent IR files must omit target triple/datalayout:"
    echo "$BAD_TRIPLE"
    exit 1
fi
echo "OK: No target triple/datalayout in ir/core, ir/runtime, ir/jit."

echo "=== [3/3] Docs & Git Audit ==="
for doc in AGENTS.md README.md PROGRESS.md docs/ABI.md; do
    if [ ! -s "$doc" ]; then
        echo "FAIL: Missing or empty $doc"
        exit 1
    fi
done
git status --short
echo "OK: All required documentation files present and non-empty."
