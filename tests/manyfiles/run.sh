#!/usr/bin/env bash
# More than 64 source files (0.45.47). Up to 0.45.46 the compiler held 64 files, 64 modules and 64 files on
# the command line: the 65th was "too many source files (maximum 64)" (LapageriaOS reached it in
# kernel.lap), "too many modules" or "too many input files (maximum 64)". Now the tables grow with the
# program. Called by tests/run_tests.sh with the compiler path; also runnable alone:
#   tests/manyfiles/run.sh [path/to/copihue]
#
# The files are generated in a temporary directory (gen_tree): main.lap and N module files f0000.lap ..,
# module m0000 .., each with `pub const C = K` and `pub fn v() -> i64` that returns 2K + 1. main imports
# the first half; the second half is a chain of imports, each file importing the next (an import stack
# of N/2 files). main adds every v() (N*N), every m<K>::C (N(N-1)/2) and the length of a global array
# whose size is the C of the last file.
# 1. N = 70 and N = 300, hosted, -O0 and -O2: builds; on Linux the program runs and prints both sums.
# 2. A tree of N = 76 as a --flat 0x8000 kernel (the end of main.lap is tests/manyfiles/kernel.in: kmain
#    checks the sums, COM1 says MEMOK; 76 files fit the 8192 bytes the boot sector reads), -O0 and -O2,
#    with and without --checked, under QEMU. Without qemu-system-x86_64 and perl it is skipped;
#    CMP_REQUIRE=1 (the CI) makes that a failure.
# 3. Errors in the 300th file are reported in that file, on their line and column, with the names of a
#    module as the source writes them (m0298::v, not m0298__v); a cycle closed by the last file of the
#    chain (150 files deep) is the cycle message; 71 files given on the command line build (and run on
#    Linux).
# 4. More than 1024 link names mod__item (a module of 1100 functions, and the tree of N = 600) build and,
#    on Linux, run; and two link names of 203 bytes that differ in the last one are two functions.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT" || exit 1
. tests/lib/kernel_image.sh
CC=${1:-$ROOT/compiler/bootstrap-c/copihue}
[ -x "$CC" ] || { echo "tests/manyfiles/run.sh: no compiler at $CC" >&2; exit 2; }
CC=$(cd "$(dirname "$CC")" && pwd)/$(basename "$CC")
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
fails=0; checks=0
bad() { fails=$((fails+1)); echo "FAIL tests/manyfiles: $*"; }
ok() { checks=$((checks+1)); }

# gen_tree DIR N MODE [EXTRA]: MODE is hosted or kernel. EXTRA is a line added to the body of the v() of
# the last file, before its return (an error for 3), or "cycle" (the last file imports the first of the
# chain).
gen_tree() {
  local dir=$1 n=$2 mode=$3 extra=${4:-}
  rm -rf "$dir"; mkdir -p "$dir"
  awk -v dir="$dir" -v n="$n" -v mode="$mode" -v extra="$extra" '
    function name(k) { return sprintf("%04d", k) }
    BEGIN {
      half = int(n / 2)
      for (k = 0; k < n; k++) {
        f = dir "/f" name(k) ".lap"
        print "module m" name(k) ";" > f
        if (k >= half && k + 1 < n) print "import \"f" name(k + 1) ".lap\";" > f
        if (k == n - 1 && extra == "cycle") print "import \"f" name(half) ".lap\";" > f
        print "pub const C = " k ";" > f
        print "pub fn v() -> i64 {" > f
        if (k == n - 1 && extra != "" && extra != "cycle") print "    " extra > f
        if (k >= half && k + 1 < n) print "    return C * 2 + 1 + m" name(k + 1) "::v();" > f
        else print "    return C * 2 + 1;" > f
        print "}" > f
        close(f)
      }
      m = dir "/main.lap"
      for (k = 0; k <= half && k < n; k++) print "import \"f" name(k) ".lap\";" > m
      print "" > m
      print "let arr: [u8; m" name(n - 1) "::C + 1];" > m
      print "" > m
      print "fn sum_v() -> i64 {" > m
      print "    let s: i64 = 0;" > m
      for (k = 0; k <= half && k < n; k++) print "    s = s + m" name(k) "::v();" > m
      print "    return s;" > m
      print "}" > m
      print "" > m
      print "fn sum_c() -> i64 {" > m
      print "    let s: i64 = 0;" > m
      for (k = 0; k < n; k++) print "    s = s + m" name(k) "::C;" > m
      print "    return s + sizeof(arr);" > m
      print "}" > m
      print "" > m
      if (mode == "hosted") {
        print "fn main() -> i64 {" > m
        print "    print_int(sum_v());" > m
        print "    println(\"\");" > m
        print "    print_int(sum_c());" > m
        print "    println(\"\");" > m
        print "    return 0;" > m
        print "}" > m
      } else {
        while ((getline line < "tests/manyfiles/kernel.in") > 0) {
          gsub(/@SUMV@/, n * n, line); gsub(/@SUMC@/, n * (n - 1) / 2 + n, line)
          print line > m
        }
      }
      close(m)
    }'
}

# 1. hosted
CAN_RUN=0; [ "$(uname -s)" = Linux ] && CAN_RUN=1
for n in 70 300; do
  gen_tree "$WORK/h$n" $n hosted
  want="$((n * n))
$((n * (n - 1) / 2 + n))
exit=0"
  for opt in -O0 -O2; do
    if ! ( cd "$WORK/h$n" && "$CC" $opt -o prog main.lap >/dev/null 2>err.txt ); then
      bad "$n files hosted $opt: $(head -3 "$WORK/h$n/err.txt")"; continue
    fi
    if [ $CAN_RUN = 1 ]; then
      got=$( ( cd "$WORK/h$n" && ./prog </dev/null; echo "exit=$?" ) )
      [ "$got" = "$want" ] || bad "$n files hosted $opt: printed '$got', expected '$want'"
    fi
    ok
  done
done
[ $CAN_RUN = 1 ] || echo "skip tests/manyfiles hosted run: this is $(uname -s), the programs were built but not run"

# 2. QEMU
qemu_serial() {
  rm -f "$WORK/serial.txt"
  perl -e 'my $p = fork(); if (!$p) { exec @ARGV; exit 127 } $SIG{ALRM} = sub { kill "KILL", $p }; alarm 8; waitpid($p, 0);' \
    qemu-system-x86_64 -display none -boot a -drive file="$WORK/disk.img",format=raw,if=floppy,index=0 \
    -serial file:"$WORK/serial.txt" </dev/null >/dev/null 2>&1 || true
}
if command -v qemu-system-x86_64 >/dev/null 2>&1 && command -v perl >/dev/null 2>&1; then
  if ! ( cd "$WORK" && "$CC" --boot -o boot.bin "$ROOT/tests/usermode/boot.lap" 2>err.txt ); then
    bad "boot sector: $(cat "$WORK/err.txt")"
  else
    gen_tree "$WORK/k" 76 kernel
    for build in -O0 -O2 "-O0 --checked" "-O2 --checked"; do
      # shellcheck disable=SC2086
      if ! ( cd "$WORK/k" && "$CC" $build --flat 0x8000 -o ../kern.bin main.lap 2>err.txt ); then
        bad "76 files kernel $build: $(head -3 "$WORK/k/err.txt")"; continue
      fi
      kernel_disk "76 files kernel $build" tests/usermode/boot.lap "$WORK/boot.bin" "$WORK/kern.bin" "$WORK/disk.img" \
        || { bad "$KERNEL_IMAGE_ERROR"; continue; }
      qemu_serial
      grep -q MEMOK "$WORK/serial.txt" 2>/dev/null || bad "76 files kernel $build: COM1 should be MEMOK, got '$(cat "$WORK/serial.txt" 2>/dev/null)'"
      ok
    done
  fi
elif [ "${CMP_REQUIRE:-0}" = 1 ]; then
  bad "CMP_REQUIRE=1 and qemu-system-x86_64 or perl is missing"
else
  echo "skip tests/manyfiles QEMU run: qemu-system-x86_64 or perl is not installed (CMP_REQUIRE=1 makes this an error)"
fi

# 3. errors and the command line
# refuse_tree EXTRA MESSAGE: the 300-file tree with EXTRA in the last file must fail, -O0 and -O2, with
# MESSAGE (the first error line, without the directory) and nothing else.
refuse_tree() {
  gen_tree "$WORK/e" 300 hosted "$1"
  for opt in -O0 -O2; do
    rm -f "$WORK/e/prog"
    ( cd "$WORK/e" && "$CC" $opt -o prog main.lap >/dev/null 2>err.txt ) && { bad "[$1] $opt compiled but should have failed"; continue; }
    got=$(grep -m1 'error:' "$WORK/e/err.txt" | sed -e "s|$WORK/e/||g" -e 's|\./||g')
    [ "$got" = "$2" ] || bad "[$1] $opt: message '$got', expected '$2'"
    [ -e "$WORK/e/prog" ] && bad "[$1] $opt: left prog behind"
    ok
  done
}
refuse_tree "let x: i64 = nowhere;" "m0299:f0299.lap:4:18: error: use of undeclared variable 'nowhere'"
refuse_tree "let y: i64 = m0298::v(1);" "m0299:f0299.lap:4:25: error: function 'm0298::v' takes 0 arguments, not 1"
refuse_tree "cycle" "m0299:f0299.lap:2:8: error: import of 'f0150.lap' (module m0150) is a cycle"

mkdir -p "$WORK/c"
for k in $(seq 0 69); do
  printf 'fn w%04d() -> i64 { return %d; }\n' $k $k > "$WORK/c/w$k.lap"
done
{
  echo "fn main() -> i64 {"
  echo "    let s: i64 = 0;"
  for k in $(seq 0 69); do printf '    s = s + w%04d();\n' $k; done
  echo "    print_int(s);"
  echo "    println(\"\");"
  echo "    return 0;"
  echo "}"
} > "$WORK/c/wmain.lap"
for opt in -O0 -O2; do
  # shellcheck disable=SC2046
  if ! ( cd "$WORK/c" && "$CC" $opt -o wprog $(for k in $(seq 0 69); do echo "w$k.lap"; done) wmain.lap >/dev/null 2>err.txt ); then
    bad "71 files on the command line $opt: $(head -3 "$WORK/c/err.txt")"; continue
  fi
  if [ $CAN_RUN = 1 ]; then
    got=$( ( cd "$WORK/c" && ./wprog </dev/null; echo "exit=$?" ) )
    [ "$got" = "2415
exit=0" ] || bad "71 files on the command line $opt: printed '$got'"
  fi
  ok
done

# 4. More than 1024 link names mod__item: a module of 1100 functions g0 .. g1099, and a function of main
# with the name of one of them. Up to 0.45.46 the names after the 1024th were linked bare: a::g1050 was
# g1050, "link symbol 'g1050' is already used", and without the function of main "module 'a' has no item
# '50'". Then the 600-file tree (1200 names).
mkdir -p "$WORK/l"
awk 'BEGIN { print "module a;"; for (k = 0; k < 1100; k++) print "pub fn g" k "() -> i64 { return " k "; }" }' > "$WORK/l/a.lap"
cat > "$WORK/l/main.lap" <<'EOF'
import "a.lap";
fn g1050() -> i64 { return 999; }
fn main() -> i64 {
    print_int(a::g1050());
    println("");
    print_int(g1050());
    println("");
    print_int(a::g1099() + a::g3());
    println("");
    return 0;
}
EOF
for opt in -O0 -O2; do
  if ! ( cd "$WORK/l" && "$CC" $opt -o prog main.lap >/dev/null 2>err.txt ); then
    bad "1100 link names $opt: $(head -3 "$WORK/l/err.txt")"; continue
  fi
  if [ $CAN_RUN = 1 ]; then
    got=$( ( cd "$WORK/l" && ./prog </dev/null; echo "exit=$?" ) )
    [ "$got" = "1050
999
1102
exit=0" ] || bad "1100 link names $opt: printed '$got'"
  fi
  ok
done
gen_tree "$WORK/h600" 600 hosted
for opt in -O0 -O2; do
  if ! ( cd "$WORK/h600" && "$CC" $opt -o prog main.lap >/dev/null 2>err.txt ); then
    bad "600 files hosted $opt: $(head -3 "$WORK/h600/err.txt")"; continue
  fi
  if [ $CAN_RUN = 1 ]; then
    got=$( ( cd "$WORK/h600" && ./prog </dev/null; echo "exit=$?" ) )
    [ "$got" = "360000
180300
exit=0" ] || bad "600 files hosted $opt: printed '$got'"
  fi
  ok
done

# A link name of more than 191 bytes: up to 0.45.46 it was cut there, and two functions whose names
# differ after that were "link symbol ... is already used". Up to 0.45.47 the built-in assembler took
# symbols of up to 95 bytes: this program fell back to nasm and ld (with a warning), and a call of a
# function of 100 bytes whose first 95 are the name of another function called that other one (finding
# 181). Now both are built by the built-in back end (--native: no fallback), and the -c object it writes
# is compared with nasm's object of the same assembly (tests/x64/test_obj.c: bytes, relocations and
# symbols), so the check holds off Linux too; on Linux the programs also run.
mkdir -p "$WORK/n"
M=$(printf 'm%.0s' $(seq 1 100)); F=$(printf 'f%.0s' $(seq 1 99)); P=$(printf 'p%.0s' $(seq 1 95))
printf 'module %s;\npub fn %sa() -> i64 { return 1; }\npub fn %sb() -> i64 { return 2; }\n' "$M" "$F" "$F" > "$WORK/n/a.lap"
printf 'import "a.lap";\nfn main() -> i64 {\n    print_int(%s::%sa() * 10 + %s::%sb());\n    println("");\n    return 0;\n}\n' "$M" "$F" "$M" "$F" > "$WORK/n/main.lap"
printf 'fn %s() -> i64 { return 1; }\nfn %sqqqqq() -> i64 { return 2; }\nfn main() -> i64 {\n    print_int(%sqqqqq());\n    println("");\n    return 0;\n}\n' "$P" "$P" "$P" > "$WORK/n/pre.lap"
OBJ_CMP=0
if command -v nasm >/dev/null 2>&1 && command -v "${HOSTCC:-cc}" >/dev/null 2>&1 &&
   "${HOSTCC:-cc}" -O2 -o "$WORK/test_obj" tests/x64/test_obj.c compiler/native/elf.c compiler/native/asm.c \
     compiler/native/x64.c compiler/native/x64_line.c 2>"$WORK/n/cc.txt"; then OBJ_CMP=1
elif [ "${CMP_REQUIRE:-0}" = 1 ]; then bad "long link names: nasm or a C compiler for tests/x64/test_obj.c is missing"
else echo "skip tests/manyfiles object comparison: nasm or a C compiler is missing"; fi
for t in "main 12" "pre 2"; do
  set -- $t
  for opt in -O0 -O2; do
    if ! ( cd "$WORK/n" && "$CC" $opt -S -o p.asm $1.lap >/dev/null 2>err.txt ); then
      bad "long link names $1 $opt: $(head -c 300 "$WORK/n/err.txt")"; continue
    fi
    if [ $1 = main ]; then
      grep -q "^${M}__${F}a:" "$WORK/n/p.asm" && grep -q "^${M}__${F}b:" "$WORK/n/p.asm" ||
        bad "long link names $opt: the two functions are not both in the assembly"
    fi
    if ! ( cd "$WORK/n" && "$CC" $opt --native -o prog $1.lap >/dev/null 2>err.txt ); then
      bad "long link names $1 $opt --native: $(head -c 300 "$WORK/n/err.txt")"; continue
    fi
    if [ $OBJ_CMP = 1 ]; then
      if ! ( cd "$WORK/n" && "$CC" $opt --native -c -o p.o $1.lap >/dev/null 2>err.txt &&
             "$CC" $opt -c -S -o pc.asm $1.lap >/dev/null 2>>err.txt ); then
        bad "long link names $1 $opt -c: $(head -c 300 "$WORK/n/err.txt")"
      elif ! "$WORK/test_obj" "$WORK/n" obj "$WORK/n/p.o" "$WORK/n/pc.asm" >"$WORK/n/cmp.txt" 2>&1; then
        bad "long link names $1 $opt: the -c object is not nasm's: $(grep -v '^nasm:' "$WORK/n/cmp.txt" | head -3)"
      fi
    fi
    if [ $CAN_RUN = 1 ]; then
      got=$( ( cd "$WORK/n" && ./prog </dev/null; echo "exit=$?" ) )
      [ "$got" = "$2
exit=0" ] || bad "long link names $1 $opt: printed '$got'"
    fi
    ok
  done
done

[ $fails = 0 ] || exit 1
echo "tests/manyfiles: $checks checks"
