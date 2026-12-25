#!/usr/bin/env bash
# Compares the --flat images of compiler/native/asm.c (asm_assemble_flat) with nasm -f bin, byte for byte.
#   tests/x64/run_flat.sh
# Needs nasm and a C compiler. Runs:
#   1. the hand-written programs of tests/x64/flat_cases.asm (blocks split by `;--- name`): the image and
#      the map (sections and labels, as nasm's [map all] lists them), and those the built-in assembler
#      must leave to nasm (`;--- refuse name`)
#   2. every program of tests/ and examples/ the compiler builds as a --flat image of 64-bit code
#      (-O0 and -O2 at 0x10000, -O2 at 0x400000 --pic, -O0 at 0xFFFFFFFF80000000), and with the map
#      (0.45.51: --axe2 --sizes and --axe1 --sizes at 0x400000, --elf at 0x10000 and at
#      0xFFFFFFFF80000000, --sizes at 0x10000): the file the compiler writes (the built-in assembler, -v
#      says so) and what it prints, against those of --nasm
set -u
cd "$(dirname "$0")/../.."
command -v nasm >/dev/null || { echo "flat: nasm not found" >&2; exit 1; }
W=build/native/flattest
mkdir -p "$W"
"${CC:-cc}" -O2 -Wall -Wextra -o "$W/test_flat" tests/x64/test_flat.c compiler/native/asm.c compiler/native/x64.c compiler/native/x64_line.c || exit 1
"${CC:-cc}" -O2 -w -o "$W/copihue" compiler/bootstrap-c/copihue.c || exit 1
rc=0
echo "== cases"; "$W/test_flat" "$W" tests/x64/flat_cases.asm | grep -v '^ok' || rc=1
echo "== compiler images"
ROOT=$PWD; native=0; same=0; bad=0; tonasm=0; mapped=0
for src in $(ls tests/*.lap tests/*/*.lap tests/*/*/*.lap examples/*.lap examples/*/*.lap examples/*/*/*.lap | sort -u); do
  for m in "-O0 --flat 0x10000" "-O2 --flat 0x10000" "-O2 --flat 0x400000 --pic" "-O0 --flat 0xFFFFFFFF80000000" \
           "-O2 --flat 0x400000 --axe2 --sizes" "-O0 --flat 0x400000 --axe1 --sizes" "-O2 --flat 0x10000 --elf" \
           "-O0 --flat 0xFFFFFFFF80000000 --elf" "-O0 --flat 0x10000 --sizes"; do
    # shellcheck disable=SC2086
    ( cd "$(dirname "$src")" && "$ROOT/$W/copihue" $m -v -o "$ROOT/$W/a.bin" "$ROOT/$src" >"$ROOT/$W/a.out" 2>"$ROOT/$W/a.err" ) || continue
    grep -q 'assembled by the built-in' "$W/a.err" || { tonasm=$((tonasm+1)); continue; }
    native=$((native+1))
    case "$m" in *--axe*|*--elf*|*--sizes*) mapped=$((mapped+1)) ;; esac
    # shellcheck disable=SC2086
    if ! ( cd "$(dirname "$src")" && "$ROOT/$W/copihue" $m --nasm -o "$ROOT/$W/b.bin" "$ROOT/$src" >"$ROOT/$W/b.out" 2>&1 ); then
      bad=$((bad+1)); echo "FAIL $src [$m]: the built-in assembler took it, nasm refuses it"; continue
    fi
    if ! cmp -s "$W/a.bin" "$W/b.bin"; then bad=$((bad+1)); echo "FAIL $src [$m]: $(cmp "$W/a.bin" "$W/b.bin" 2>&1 | head -1)"
    elif ! cmp -s "$W/a.out" "$W/b.out"; then bad=$((bad+1)); echo "FAIL $src [$m]: it prints other sizes than with nasm"
    else same=$((same+1)); fi
  done
done
echo "flat: $native images from the built-in assembler ($mapped with the map), $same equal to nasm, $bad different; $tonasm left to nasm"
[ "$bad" = 0 ] || rc=1
[ "$native" -gt 0 ] || { echo "flat: no image came from the built-in assembler"; rc=1; }
[ "$mapped" -gt 0 ] || { echo "flat: no image with the map came from the built-in assembler"; rc=1; }
[ $rc = 0 ] && echo "flat: OK" || echo "flat: FAIL"
exit $rc
