#!/usr/bin/env bash
# El costo de los chequeos de límites (docs/BENCH_BOUNDS.md). Solo Linux x86-64: ejecuta los programas.
#
#   bench/bounds/run.sh                       todos los bench/bounds/*.lap, -O0 y -O2, 11 corridas
#   COPIHUE=./copihue RUNS=11 OPTS="-O0 -O2" PIN=2 PROGS="local_walk matmul" bench/bounds/run.sh
#
# Cada programa se compila dos veces con el mismo compilador: tal cual ("checked") y con su bloque
# marcado `{ // bounds` convertido en `unsafe {` ("unsafe": el mismo código sin los chequeos de límites).
# Por programa y nivel comprueba que las dos variantes impriman el checksum de su línea `// EXPECT:`,
# cuenta los chequeos en el -S de cada una, mide el tamaño del ejecutable y de .text, corre cada variante
# una vez (calentamiento, y es la corrida que da el checksum) y luego RUNS veces, alternando cuál va
# primero, con bench/bounds/runtime.c (fork, execv, wait4, CLOCK_MONOTONIC; PIN=N fija el programa a la
# CPU N). Escribe una tabla Markdown y un TSV: mediana, mínimo, máximo, rango intercuartil y
# (máx - mín) / mediana del tiempo de CPU (user + sys) y del tiempo real, y la diferencia porcentual de
# las medianas, checked contra unsafe. Resultados en bench/bounds/out/ (results.md, results.tsv,
# samples.tsv); la tabla también se imprime.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT" || exit 1
COPIHUE=${COPIHUE:-./copihue}
RUNS=${RUNS:-11}
OPTS=${OPTS:-"-O0 -O2"}
PIN=${PIN:-}
PROGS=${PROGS:-}
OUT=$ROOT/bench/bounds/out
case $COPIHUE in /*) ;; *) COPIHUE=$ROOT/$COPIHUE ;; esac
[ -x "$COPIHUE" ] || { echo "bench/bounds: no hay compilador en $COPIHUE (COPIHUE=...)" >&2; exit 2; }
[ "$(uname -s)" = Linux ] || { echo "bench/bounds: los programas son ejecutables de Linux x86-64; córrelo en Linux" >&2; exit 2; }
if [ -z "$PROGS" ]; then
  for f in bench/bounds/*.lap; do PROGS="$PROGS $(basename "$f" .lap)"; done
fi
rm -rf "$OUT"; mkdir -p "$OUT/bin"
${CC:-cc} -O2 -Wall -Wextra -Werror -o "$OUT/runtime" bench/bounds/runtime.c || exit 1

load1() { cut -d' ' -f1 /proc/loadavg; }
warn_load() {
  awk -v l="$1" -v when="$2" 'BEGIN { if (l + 0 > 0.5) printf "AVISO: carga %s %s; otro trabajo en la máquina mete ruido en los tiempos\n", l, when }'
}
cpu_model=$(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo | head -1)
ncpu=$(grep -c '^processor' /proc/cpuinfo)
load_start=$(cat /proc/loadavg)
{
  echo "| Dato | Valor |"
  echo "|---|---|"
  echo "| Fecha | $(date -u '+%Y-%m-%d %H:%M:%S UTC') |"
  echo "| CPU | ${cpu_model:-?} ($ncpu CPUs) |"
  echo "| Kernel | $(uname -r) |"
  echo "| Compilador | $("$COPIHUE" --version 2>/dev/null || sed -n 's/^#define LANG_VERSION *"\(.*\)"/Copihue \1 (LANG_VERSION)/p' compiler/bootstrap-c/copihue.c) |"
  echo "| Commit | $(git rev-parse --short HEAD 2>/dev/null || echo ?) |"
  echo "| Corridas | $RUNS por variante, alternadas, tras una de calentamiento cada una |"
  echo "| CPU fija | ${PIN:-no} |"
  echo "| Carga al empezar (/proc/loadavg) | $load_start |"
} > "$OUT/head.md"
warn_load "$(load1)" "al empezar" | tee "$OUT/warn.txt"

# Tamaño en bytes de la sección $2 del ELF $1, o "-".
section_size() {
  local v=""
  if command -v size >/dev/null 2>&1; then
    v=$(size -A "$1" 2>/dev/null | awk -v s="$2" '$1 == s { print $2; exit }')
  fi
  if [ -z "$v" ] && command -v objdump >/dev/null 2>&1; then
    v=$(objdump -h "$1" 2>/dev/null | awk -v s="$2" '$2 == s { print $3; exit }')
    [ -n "$v" ] && v=$(printf '%d' "0x$v")
  fi
  echo "${v:--}"
}

# Una línea con la estadística de los números del archivo $1: mediana mín máx q1 q3 iqr dispersión%.
stats() {
  sort -g "$1" | awk '
    function med(lo, hi,   n, m) { n = hi - lo + 1; m = lo + int((n - 1) / 2); return n % 2 ? v[m] : (v[m] + v[m + 1]) / 2 }
    { v[NR] = $1 }
    END {
      n = NR; h = int(n / 2)
      md = med(1, n); q1 = med(1, h); q3 = med(n - h + 1, n)
      printf "%.4f %.4f %.4f %.4f %.4f %.4f %.1f\n", md, v[1], v[n], q1, q3, q3 - q1, (md > 0 ? (v[n] - v[1]) / md * 100 : 0)
    }'
}

printf 'program\topt\tvariant\trun\treal_s\tuser_s\tsys_s\tstatus\n' > "$OUT/samples.tsv"
printf 'program\topt\tvariant\tchecks\tbytes\ttext_bytes\tcpu_median\tcpu_min\tcpu_max\tcpu_q1\tcpu_q3\tcpu_iqr\tcpu_spread_pct\treal_median\treal_min\treal_max\treal_q1\treal_q3\treal_iqr\treal_spread_pct\n' > "$OUT/results.tsv"
fails=0
for p in $PROGS; do
  src=bench/bounds/$p.lap
  [ -f "$src" ] || { echo "bench/bounds: no existe $src" >&2; fails=$((fails+1)); continue; }
  want=$(sed -n 's|^// EXPECT: \([0-9-]*\).*|\1|p' "$src" | head -1)
  sed 's|{ // bounds$|unsafe { // bounds|' "$src" > "$OUT/bin/${p}_unsafe.lap"
  grep -q 'unsafe { // bounds' "$OUT/bin/${p}_unsafe.lap" || { echo "bench/bounds: $src no tiene la línea '{ // bounds'" >&2; fails=$((fails+1)); continue; }
  for opt in $OPTS; do
    ok=1
    for var in checked unsafe; do
      s=$ROOT/$src; [ $var = unsafe ] && s=$OUT/bin/${p}_unsafe.lap
      exe=$OUT/bin/$p$opt.$var
      ( cd "$OUT/bin" && "$COPIHUE" $opt -o "$exe" "$s" && "$COPIHUE" -S $opt -o "$exe.asm" "$s" ) || { echo "bench/bounds: $p $opt $var no compila" >&2; ok=0; continue; }
      "$OUT/runtime" -o "$exe.stdout" "$exe" > /dev/null
      got=$(head -1 "$exe.stdout")
      if [ "$got" != "$want" ]; then echo "bench/bounds: $p $opt $var imprimió '$got', se esperaba '$want'" >&2; ok=0; fi
    done
    [ $ok = 1 ] || { fails=$((fails+1)); continue; }
    for r in $(seq 1 "$RUNS"); do
      order="checked unsafe"; [ $((r % 2)) = 0 ] && order="unsafe checked"
      for var in $order; do
        if [ -n "$PIN" ]; then line=$("$OUT/runtime" -c "$PIN" "$OUT/bin/$p$opt.$var")
        else line=$("$OUT/runtime" "$OUT/bin/$p$opt.$var"); fi
        set -- $line
        [ "${4:-1}" = 0 ] || { echo "bench/bounds: $p $opt $var terminó con ${4:-?}" >&2; fails=$((fails+1)); }
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$p" "$opt" "$var" "$r" "$1" "$2" "$3" "$4" >> "$OUT/samples.tsv"
      done
    done
    for var in checked unsafe; do
      exe=$OUT/bin/$p$opt.$var
      awk -F'\t' -v p="$p" -v o="$opt" -v v="$var" '$1 == p && $2 == o && $3 == v { print $6 + $7 }' "$OUT/samples.tsv" > "$OUT/cpu.txt"
      awk -F'\t' -v p="$p" -v o="$opt" -v v="$var" '$1 == p && $2 == o && $3 == v { print $5 }' "$OUT/samples.tsv" > "$OUT/real.txt"
      checks=$(grep -cE 'j[a-z]+ \.Lbounds_error_' "$exe.asm")
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$p" "$opt" "$var" "$checks" "$(wc -c < "$exe" | tr -d ' ')" \
        "$(section_size "$exe" .text)" "$(stats "$OUT/cpu.txt" | tr ' ' '\t')" "$(stats "$OUT/real.txt" | tr ' ' '\t')" >> "$OUT/results.tsv"
    done
  done
done
load_end=$(cat /proc/loadavg)
warn_load "$(load1)" "al terminar" | tee -a "$OUT/warn.txt"

{
  cat "$OUT/head.md"
  echo "| Carga al terminar | $load_end |"
  echo
  if [ -s "$OUT/warn.txt" ]; then sed 's/^/> /' "$OUT/warn.txt"; echo; fi
  echo "Tiempos en segundos. CPU = user + sys del programa (wait4). Real = reloj monotónico de fork al fin de wait4."
  echo "IQR = rango intercuartil. Dispersión = (máx - mín) / mediana."
  echo
  echo "| Programa | Nivel | Variante | Saltos al trap | Bytes | .text | CPU mediana | CPU mín–máx | CPU IQR | CPU dispersión | Real mediana | Real mín–máx | Real dispersión |"
  echo "|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"
  awk -F'\t' 'NR > 1 { printf "| `%s` | %s | %s | %s | %s | %s | %s | %s–%s | %s | %s%% | %s | %s–%s | %s%% |\n", $1, $2, $3, $4, $5, $6, $7, $8, $9, $12, $13, $14, $15, $16, $20 }' "$OUT/results.tsv"
  echo
  echo "Diferencia de las medianas, checked contra unsafe: (checked - unsafe) / unsafe."
  echo
  echo "| Programa | Nivel | CPU | Real | Bytes | .text |"
  echo "|---|---|---:|---:|---:|---:|"
  awk -F'\t' '
    function pct(a, b) { return b > 0 ? sprintf("%+.1f%%", (a - b) / b * 100) : "-" }
    NR > 1 { k = $1 "\t" $2; if ($3 == "checked") { c[k] = $0; ord[++n] = k } else u[k] = $0 }
    END {
      for (i = 1; i <= n; i++) {
        k = ord[i]; if (!(k in u)) continue
        split(c[k], x, "\t"); split(u[k], y, "\t")
        printf "| `%s` | %s | %s | %s | %+d | %s |\n", x[1], x[2], pct(x[7], y[7]), pct(x[14], y[14]), x[5] - y[5], (x[6] == "-" || y[6] == "-") ? "-" : sprintf("%+d", x[6] - y[6])
      }
    }' "$OUT/results.tsv"
} > "$OUT/results.md"
cat "$OUT/results.md"
echo
echo "bench/bounds: $OUT/results.md, $OUT/results.tsv, $OUT/samples.tsv"
[ "$fails" = 0 ] || { echo "bench/bounds: $fails fallas" >&2; exit 1; }
