#!/usr/bin/env bash
# Compares compiler/native/x64.c with nasm, byte for byte.
#   tests/x64/run.sh
# Needs nasm, a C compiler and ./copihue (it is built if missing). Runs:
#   1. the hand-written vectors in tests/x64/vectors.asm and the edge cases in tests/x64/edge.asm,
#      and the saved corpus snapshot in tests/x64/cases.asm
#   2. invalid input in tests/x64/reject.asm (x64.c and nasm must both refuse it)
#   3. rel8 / rel32 branch forms
#   4. every instruction the compiler emits for tests/ and examples/ (-O0 and -O2)
#   5. M2 + M3, tests/x64/run_asm.sh: whole programs through compiler/native/asm.c (labels, jumps, call, data sections)
#   6. M4 + M5, tests/x64/run_elf.sh: structure of the ELF executables compiler/native/elf.c writes, with
#      section headers and symbols (not run here; readelf and .text against ld are run_readelf.sh and run_text.sh)
#   7. M6, tests/x64/run_obj.sh: the -c objects against nasm -f elf64 (it has its own corpus, of -c text)
#   8. M7, tests/x64/run_flat.sh: --flat images of 64-bit code against nasm -f bin, also those that need its
#      map (--sizes, --elf, --axe1, --axe2)
set -u
cd "$(dirname "$0")/../.."
command -v nasm >/dev/null || { echo "x64: nasm not found" >&2; exit 1; }
W=build/native/x64test
mkdir -p "$W"
"${CC:-cc}" -O2 -Wall -Wextra -o "$W/test_x64" tests/x64/test_x64.c compiler/native/x64.c compiler/native/x64_line.c || exit 1
[ -x ./copihue ] || make copihue >/dev/null || exit 1
tools/native/corpus.sh "$W/corpus" ./copihue >/dev/null || exit 1
rc=0
echo "== vectors";  "$W/test_x64" "$W" vectors tests/x64/vectors.asm || rc=1
echo "== edge";     "$W/test_x64" "$W" vectors tests/x64/edge.asm || rc=1
echo "== cases";    "$W/test_x64" "$W" vectors tests/x64/cases.asm || rc=1
echo "== reject";   "$W/test_x64" "$W" reject tests/x64/reject.asm || rc=1
echo "== branches"; "$W/test_x64" "$W" branches || rc=1
echo "== corpus";   "$W/test_x64" "$W" corpus "$W"/corpus/O0/*.asm "$W"/corpus/O2/*.asm || rc=1
echo "== M2 + M3: labels, jumps, call, data sections (asm.c, whole programs)"
ASM_CORPUS="$W/corpus" tests/x64/run_asm.sh || rc=1
echo "== M4 + M5: ELF executable writer (structure, entry, patched relocations, section headers, symbols)"
ASM_CORPUS="$W/corpus" tests/x64/run_elf.sh || rc=1
echo "== M6: relocatable objects (-c) against nasm -f elf64 (sections, relocations, symbols; link and run on Linux)"
tests/x64/run_obj.sh || rc=1
echo "== M7: --flat images of 64-bit code against nasm -f bin (hand-written programs and the compiler's images, with their map)"
tests/x64/run_flat.sh || rc=1
[ $rc = 0 ] && echo "x64: OK" || echo "x64: FAIL"
exit $rc
