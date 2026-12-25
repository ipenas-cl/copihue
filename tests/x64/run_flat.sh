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
#      says so) and what it prints, against those of --nasm; an --elf that fails where the plain --flat
#      image of the same program builds is a failure (0.45.52)
#   3. a generated function of 1200 ifs, with more labels than the map once held (0.45.52), in the modes
#      with the map: it must build, from the built-in assembler, and be what --nasm writes
#   4. a function of a 200-byte name and a global of a 300-byte name in the two --elf modes (0.45.53): the
#      names must reach the .strtab whole (tests/tools/elf_symbols.c), from the built-in assembler and
#      with --nasm, and the two ELF files be the same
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
    if ! ( cd "$(dirname "$src")" && "$ROOT/$W/copihue" $m -v -o "$ROOT/$W/a.bin" "$ROOT/$src" >"$ROOT/$W/a.out" 2>"$ROOT/$W/a.err" ); then
      # 0.45.52 (finding 190): an --elf of a program whose plain --flat image builds builds too
      case "$m" in *--elf*)
        # shellcheck disable=SC2086
        if ( cd "$(dirname "$src")" && "$ROOT/$W/copihue" ${m% --elf} -o "$ROOT/$W/c.bin" "$ROOT/$src" >/dev/null 2>&1 ); then
          bad=$((bad+1)); echo "FAIL $src [$m]: the flat image builds, the ELF does not: $(grep -m1 error "$W/a.err")"
        fi ;;
      esac
      continue
    fi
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
echo "== many labels"
# 0.45.52: the map had room for 2048 labels; a function of 1200 ifs has 2404 (an --axe2 image of 13 pages)
awk 'BEGIN { print "fn f(x: i64) -> i64 {\n    let s: i64 = 0;"
             for (i = 0; i < 1200; i++) printf "    if (x == %d) { s = s + %d; }\n", i, i + 1
             print "    return s;\n}\n\nfn _start() -> i64 { return f(7); }" }' > "$W/many_labels.lap"
for m in "-O0 --flat 0x400000 --axe2 --sizes" "-O2 --flat 0x400000 --axe2 --sizes" "-O0 --flat 0x10000 --sizes" \
         "-O0 --flat 0x10000 --elf" "-O2 --flat 0xFFFFFFFF80000000 --elf"; do
  # shellcheck disable=SC2086
  if ! "$W/copihue" $m -v -o "$W/a.bin" "$W/many_labels.lap" >"$W/a.out" 2>"$W/a.err"; then
    bad=$((bad+1)); echo "FAIL many_labels [$m]: $(grep -m1 error "$W/a.err")"; continue
  fi
  grep -q 'assembled by the built-in' "$W/a.err" || { bad=$((bad+1)); echo "FAIL many_labels [$m]: left to nasm"; continue; }
  native=$((native+1)); mapped=$((mapped+1))
  # shellcheck disable=SC2086
  if ! "$W/copihue" $m --nasm -o "$W/b.bin" "$W/many_labels.lap" >"$W/b.out" 2>&1; then bad=$((bad+1)); echo "FAIL many_labels [$m]: nasm"
  elif ! cmp -s "$W/a.bin" "$W/b.bin" || ! cmp -s "$W/a.out" "$W/b.out"; then bad=$((bad+1)); echo "FAIL many_labels [$m]: not what nasm writes"
  else same=$((same+1)); fi
done
echo "== long names"
# 0.45.52: the map once read a name in 128 bytes, and the .strtab of --elf got its first 127
"${CC:-cc}" -O2 -Wall -Wextra -o "$W/elf_symbols" tests/tools/elf_symbols.c || exit 1
fn=f$(printf 'a%.0s' $(seq 2 200)); gl=G$(printf 'b%.0s' $(seq 2 300))
printf 'let %s: i64 = 5;\nfn %s(x: i64) -> i64 { return x + %s; }\nfn _start() -> i64 { return %s(2); }\n' \
  "$gl" "$fn" "$gl" "$fn" > "$W/long_names.lap"
for m in "-O0 --flat 0x10000 --elf" "-O2 --flat 0xFFFFFFFF80000000 --elf"; do
  ok=1
  for a in "-v" "--nasm"; do
    # shellcheck disable=SC2086
    if ! "$W/copihue" $m $a -o "$W/long$a.elf" "$W/long_names.lap" >/dev/null 2>"$W/a.err"; then
      ok=0; echo "FAIL long_names [$m $a]: $(grep -m1 error "$W/a.err")"; continue
    fi
    if [ "$a" = -v ] && ! grep -q 'assembled by the built-in' "$W/a.err"; then ok=0; echo "FAIL long_names [$m]: left to nasm"; fi
    if ! "$W/elf_symbols" "$W/long$a.elf" >"$W/syms.txt"; then ok=0; echo "FAIL long_names [$m $a]: the symbols cannot be read"
    elif ! grep -qxF "$fn" "$W/syms.txt" || ! grep -qxF "$gl" "$W/syms.txt"; then
      ok=0; echo "FAIL long_names [$m $a]: a name is not whole in the .strtab"
    fi
  done
  [ $ok = 1 ] && ! cmp -s "$W/long-v.elf" "$W/long--nasm.elf" && { ok=0; echo "FAIL long_names [$m]: not what nasm writes"; }
  if [ $ok = 1 ]; then native=$((native+1)); mapped=$((mapped+1)); same=$((same+1)); else bad=$((bad+1)); fi
done
echo "flat: $native images from the built-in assembler ($mapped with the map), $same equal to nasm, $bad different; $tonasm left to nasm"
[ "$bad" = 0 ] || rc=1
[ "$native" -gt 0 ] || { echo "flat: no image came from the built-in assembler"; rc=1; }
[ "$mapped" -gt 0 ] || { echo "flat: no image with the map came from the built-in assembler"; rc=1; }
[ $rc = 0 ] && echo "flat: OK" || echo "flat: FAIL"
exit $rc
