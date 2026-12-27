#!/usr/bin/env bash
# Local or manually approved native Apple Clang qualification. No network, no system image, no executable/run.
set -euo pipefail
WR="$(cd "$(dirname "$0")" && pwd)"
CC="${QUAL_CLANG:-clang}"
OUT="${1:-$WR/probe-result}"
mkdir -p "$OUT"
{ uname -a; "$CC" --version; if command -v xcodebuild >/dev/null 2>&1; then xcodebuild -version;fi; } >"$OUT/compiler.txt"
flags=(-target arm64e-apple-macos26.0 -mkernel -O0 -fno-discard-value-names)
# Retain syntax and IR outcomes separately; accepting syntax does not certify semantics.
for schema in control auth-null;do
 rc=0
 "$CC" "${flags[@]}" -fsyntax-only "$WR/$schema.c" >"$OUT/$schema-syntax.log" 2>&1 || rc=$?
 printf '%s\n' "$rc" >"$OUT/$schema-syntax.exit"
 if [ "$rc" = 0 ];then
   ir_rc=0; "$CC" "${flags[@]}" -S -emit-llvm "$WR/$schema.c" -o "$OUT/$schema.ll" >"$OUT/$schema-ir.log" 2>&1 || ir_rc=$?
   printf '%s\n' "$ir_rc" >"$OUT/$schema-ir.exit"
   asm_rc=0; "$CC" "${flags[@]}" -S "$WR/$schema.c" -o "$OUT/$schema.s" >"$OUT/$schema-asm.log" 2>&1 || asm_rc=$?
   printf '%s\n' "$asm_rc" >"$OUT/$schema-asm.exit"
 fi
done
python3 "$WR/check-ir.py" "$OUT"
