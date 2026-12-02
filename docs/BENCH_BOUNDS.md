# Costo de los chequeos de límites

Hallazgo 40 de `docs/DESIGN_SELFHOST_S1.md` §7: desde 0.45.4 se comprueban los campos `[T; N]`, desde 0.45.6 los arreglos globales y desde 0.45.7 la escritura en arreglos locales, pero el costo en tiempo de esos chequeos no se había medido. Este documento deja el método, los programas y el script; los primeros tiempos se toman en Linux (la máquina donde se preparó no ejecuta ELF de Linux) y van en la sección [Resultados en Linux](#resultados-en-linux). Aquí no se afirma que nada sea más rápido o más lento.

## Qué se mide

Un chequeo de límites es lo que el compilador agrega antes de leer, escribir o tomar la dirección de `a[i]` cuando el índice no es una constante: comparar `i` con `[0, N)` y, si no cabe, saltar al trap que imprime `Array bounds error\` y termina con código 1. A `-O0` (y en `--freestanding --checked` / `--flat --checked`) son dos saltos en línea (`js` y `jge`); a `-O2` hosted, `cmp` + `jge` (más `test` + `js` si no se sabe que el índice es ≥ 0) con el trap fuera del camino caliente. Una constante en rango no lleva chequeo (0.45.8); una constante fuera de rango es error de compilación.

Se mide, para cada programa, a `-O0` y a `-O2`:

- el **tiempo de CPU** del proceso (user + sys, de `wait4`) y el **tiempo real** (reloj monotónico, de `fork` al fin de `wait4`), con y sin chequeos;
- el **tamaño** del ejecutable (bytes) y de su `.text`;
- cuántos saltos al trap hay en el `-S` de cada variante.

Los programas están en `bench/bounds/`. Cada uno tiene un lazo caliente con índices variables, imprime un checksum (para que el trabajo no se pueda descartar y para comprobar que las dos variantes calculan lo mismo) y lleva en su segunda línea el checksum esperado (`// EXPECT:`), calculado con el mismo algoritmo escrito en C.

| Programa | Qué recorre | Iteraciones del lazo caliente | Saltos al trap en el `-S` (con / sin) |
|---|---|---:|---:|
| `local_walk` | un local `[i64; 32768]`: por ronda, una pasada que lee y escribe `a[i]` y otra que suma `a[i]`; el límite `n` es un parámetro, así que `-O2` no puede probar el índice | 6000 × 32768 × 2 = 393 216 000 | 8 / 0 |
| `global_walk` | lo mismo con un global `[i64; 32768]` (`g[i]`) | 393 216 000 | 8 / 0 |
| `matmul` | producto de matrices locales `[i64; 16384]` (n = 128, `a[i * n + k] * b[k * n + j]`), 160 veces; un elemento de `a` cambia entre repeticiones | 160 × 128³ = 335 544 320 | 14 / 0 |
| `fields` | un local `[Row; 256]` con `Row { tag, cells: [i64; 64] }`: `rows[i].cells[j]` (el elemento y el campo) y un `Row` suelto, `acc.cells[j]` | 4000 × 256 × 64 = 65 536 000 | 26 / 0 |
| `for_control` | control: `local_walk` con `for i in 0..32768`, un índice que el `for` prueba; ninguna variante tiene chequeos en los lazos | 393 216 000 | 0 / 0 |

Las cargas (las constantes de `main`) se eligieron con las de `bench/src/array.lap` y `matmul.lap` como referencia de tamaño; cuánto dura cada una se ve en la tabla de Linux. Si alguna queda fuera de 0,3–1 s a `-O2`, se cambia la constante de `main` y se recalcula su `// EXPECT:`.

## La línea base: la misma fuente con `unsafe`

La variante sin chequeos es **la misma fuente, compilada por el mismo compilador con las mismas opciones**, con el bloque marcado `{ // bounds` (que contiene todos los lazos del programa) convertido en `unsafe {`. `bench/bounds/run.sh` hace esa sustitución con `sed`; la fuente versionada es la variante con chequeos.

Por qué es honesta:

- En el compilador, `unsafe` solo cambia los chequeos: `g_unsafe` se lee únicamente en `slice_checks` (los de `[]T`) y en `hosted_array_check_skipped` (los de arreglos, vía `index_check_needed`). Un bloque `{ }` y un `unsafe { }` generan lo mismo salvo eso.
- Comprobado en el `-S` de los cinco programas, a `-O0` y a `-O2`, con el compilador de la rama: quitando de las dos variantes los chequeos (`test`/`js`, `cmp`/`jge`, los saltos y los bloques `.Lbounds_error_`) y renumerando etiquetas y cadenas, el texto es idéntico (0 líneas distintas). Hay caminos de `-O2` que solo se toman sin chequeo (`a[j + 1] = v` con el desplazamiento en la dirección, la suma de bytes de otro arreglo); esa diferencia sería consecuencia de quitar el chequeo, y en estos programas no aparece.
- Las dos variantes imprimen el mismo checksum, y el script lo compara con el `// EXPECT:` antes de medir.
- `for_control` tiene el mismo código en las dos variantes: lo que difieran sus medianas es ruido de la máquina, la escala con la que comparar las demás diferencias.

No se agregó 0.45.5 (anterior a los chequeos de globales y de la escritura local) como segunda referencia: cambia también otras cosas del código generado, y no aísla los chequeos.

## Cómo correrlo

En Linux x86-64, desde la raíz del repositorio, con el compilador ya construido (`make`):

```
bench/bounds/run.sh
COPIHUE=./copihue RUNS=11 OPTS="-O0 -O2" PIN=2 bench/bounds/run.sh
PROGS="local_walk matmul" bench/bounds/run.sh
```

- `COPIHUE`: el compilador (por defecto `./copihue`).
- `RUNS`: corridas medidas por variante (por defecto 11).
- `OPTS`: niveles (por defecto `-O0 -O2`).
- `PIN`: número de CPU a la que se fija cada programa (`sched_setaffinity`); vacío, sin fijar.
- `PROGS`: nombres de `bench/bounds/*.lap` (por defecto, todos).

Necesita `bash`, `cc`, `awk`, `sort`, `seq`, `sed`, y `size` u `objdump` para el `.text` (si no están, la columna queda en `-`). No usa Python.

Qué hace: compila `bench/bounds/runtime.c` (un medidor: `fork`, `execv`, `wait4`, `clock_gettime(CLOCK_MONOTONIC)`, `sched_setaffinity` con `PIN`); por programa y nivel compila las dos variantes y su `-S`, corre cada una una vez (calentamiento; esa corrida da el checksum, que debe coincidir con `// EXPECT:`), y después `RUNS` veces **intercalando las variantes** (en las corridas impares primero la de chequeos, en las pares primero la de `unsafe`), para que una deriva de la máquina caiga parejo en las dos. Imprime al principio la CPU (`/proc/cpuinfo`), el número de CPUs, el kernel (`uname -r`), la versión del compilador (`--version`), el commit (`git rev-parse --short HEAD`) y la carga (`/proc/loadavg`), y la carga otra vez al terminar; si la carga de un minuto pasa de 0,5 al empezar o al terminar, lo advierte (y el aviso queda en la tabla).

Salida en `bench/bounds/out/` (ignorado por git): `results.md` (la tabla, también impresa), `results.tsv` (una fila por programa, nivel y variante con todos los números) y `samples.tsv` (cada corrida). Termina con código 1 si algo no compila, un checksum no coincide o un programa no termina con 0.

Para que los números sean comparables: la máquina sin otro trabajo, `PIN` en una CPU que no atienda interrupciones, el gobernador de frecuencia fijo si se puede, y una sola corrida del script para todas las configuraciones.

## Cómo leer la dispersión

Por configuración (programa, nivel, variante) el script da la **mediana**, el **mínimo** y el **máximo**, el **rango intercuartil** (IQR, Q3 − Q1; Q1 y Q3 son las medianas de la mitad baja y la alta) y la **dispersión** (máx − mín) / mediana en porcentaje. La diferencia es (mediana con chequeos − mediana sin) / mediana sin.

- Una diferencia de medianas menor que la dispersión de cualquiera de las dos variantes no distingue los chequeos del ruido.
- La diferencia de `for_control` (mismo código en las dos variantes) es la escala del ruido de esa corrida.
- El tiempo de CPU es el que importa para el costo de los chequeos; el tiempo real suma lo que la máquina hizo en paralelo.
- Si aparece el aviso de carga, conviene repetir.

## Tamaños medidos

Medidos en macOS con el compilador de la rama (el compilador escribe el ELF aunque no se pueda ejecutar aquí); `.text` según `objdump -h`. Saltos = saltos al trap en el `-S`: a `-O0` cada chequeo son dos; a `-O2`, uno o dos.

| Programa | Nivel | Saltos con / sin | Bytes con | Bytes sin | `.text` con | `.text` sin |
|---|---|---:|---:|---:|---:|---:|
| `fields` | -O0 | 26 / 0 | 6952 | 6208 | 2092 | 1399 |
| `fields` | -O2 | 26 / 0 | 6608 | 5792 | 1752 | 981 |
| `for_control` | -O0 | 0 / 0 | 5728 | 5728 | 920 | 920 |
| `for_control` | -O2 | 0 / 0 | 5560 | 5560 | 752 | 752 |
| `global_walk` | -O0 | 8 / 0 | 5960 | 5680 | 1005 | 775 |
| `global_walk` | -O2 | 8 / 0 | 5752 | 5448 | 797 | 546 |
| `local_walk` | -O0 | 8 / 0 | 5976 | 5696 | 1116 | 886 |
| `local_walk` | -O2 | 8 / 0 | 5728 | 5424 | 871 | 620 |
| `matmul` | -O0 | 14 / 0 | 6576 | 6152 | 1719 | 1334 |
| `matmul` | -O2 | 14 / 0 | 6120 | 5648 | 1261 | 831 |

## El texto del trap: una copia por programa (0.45.8)

Hasta 0.45.7 cada chequeo agregaba su propia copia de los 20 bytes `Array bounds error\` (con su terminador) a `.data` (`str_0`, `str_1`, …). Desde 0.45.8 hay una sola copia por programa (por objeto con `-c`), y todos los traps cargan esa etiqueta; el código (`.text`) no cambia. Medido en macOS con los compiladores de los commits de la rama antes y después de ese cambio (ELF hosted, ensamblador propio):

| Programa | Nivel | Bytes antes → después | `.data` antes → después |
|---|---|---|---|
| `tests/lang/local_arr_oob_store.lap` | -O0 | 5640 → 5536 | 62 → 22 |
| `tests/lang/trap_text_local.lap` | -O0 | 6200 → 5904 | 142 → 22 |
| `tests/lang/local_arr_bound_ok.lap` | -O0 | 9360 → 8344 | 421 → 21 |
| `tests/lang/local_arr_bound_ok.lap` | -O2 | 8368 → 7560 | 341 → 21 |
| `tests/lang/o2_hot.lap` | -O2 | 10744 → 10384 | 185 → 45 |
| `bench/bounds/fields.lap` | -O2 | 7208 → 6608 | 261 → 21 |

En todo el corpus (`tests/` y `examples/`, los 306 programas que construyen un ELF hosted): a `-O0`, 2 092 800 → 2 053 000 bytes (−39 800; `.data` 42 768 → 27 128, −15 640), 70 programas cambian; a `-O2`, 2 043 440 → 2 011 752 (−31 688; `.data` 39 448 → 26 988, −12 460), 63 programas cambian. La suma de `.text` es la misma antes y después.

## Resultados en Linux

Primera corrida, el 2026-12-02 a las 12:08 (hora de Chile), con `CC=gcc-14 RUNS=21 PIN=5 bench/bounds/run.sh` y el compilador de esta rama construido con `gcc-14 -O2 -Wall -Werror`. La máquina es una VM compartida: la carga de un minuto estaba entre 4,5 y 4,8 en 8 CPUs, por trabajo ajeno a la medición, y el script lo advierte. La salida va tal cual:

| Dato | Valor |
|---|---|
| Fecha | 2026-12-02 15:08:53 UTC |
| CPU | Intel(R) Xeon(R) Processor (8 CPUs) |
| Kernel | 6.12.113+ |
| Compilador | Copihue 0.45.8 |
| Commit | 3f0983b |
| Corridas | 21 por variante, alternadas, tras una de calentamiento cada una |
| CPU fija | 5 |
| Carga al empezar (/proc/loadavg) | 4.80 3.87 3.95 1/1700 1166833 |
| Carga al terminar | 4.52 4.40 4.17 2/1694 1171797 |


Tiempos en segundos. CPU = user + sys del programa (wait4). Real = reloj monotónico de fork al fin de wait4.
IQR = rango intercuartil. Dispersión = (máx - mín) / mediana.

| Programa | Nivel | Variante | Saltos al trap | Bytes | .text | CPU mediana | CPU mín–máx | CPU IQR | CPU dispersión | Real mediana | Real mín–máx | Real dispersión |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `fields` | -O0 | checked | 26 | 6952 | 2092 | 0.4244 | 0.4101–0.4675 | 0.0305 | 13.5% | 0.4246 | 0.4103–0.4677 | 13.5% |
| `fields` | -O0 | unsafe | 0 | 6208 | 1399 | 0.2765 | 0.2667–0.3444 | 0.0150 | 28.1% | 0.2767 | 0.2672–0.3447 | 28.0% |
| `fields` | -O2 | checked | 26 | 6608 | 1752 | 0.2612 | 0.2491–0.3209 | 0.0229 | 27.5% | 0.2635 | 0.2497–0.3211 | 27.1% |
| `fields` | -O2 | unsafe | 0 | 5792 | 981 | 0.2103 | 0.2015–0.2294 | 0.0071 | 13.3% | 0.2105 | 0.2017–0.2296 | 13.3% |
| `for_control` | -O0 | checked | 0 | 5728 | 920 | 0.9604 | 0.8396–1.3395 | 0.2791 | 52.0% | 0.9607 | 0.8398–1.3399 | 52.0% |
| `for_control` | -O0 | unsafe | 0 | 5728 | 920 | 0.8967 | 0.8337–1.3295 | 0.3239 | 55.3% | 0.8979 | 0.8339–1.3297 | 55.2% |
| `for_control` | -O2 | checked | 0 | 5560 | 752 | 0.5819 | 0.5601–0.5962 | 0.0126 | 6.2% | 0.5841 | 0.5604–0.5963 | 6.2% |
| `for_control` | -O2 | unsafe | 0 | 5560 | 752 | 0.5889 | 0.5707–0.6085 | 0.0145 | 6.4% | 0.5892 | 0.5710–0.6088 | 6.4% |
| `global_walk` | -O0 | checked | 8 | 5960 | 1005 | 1.0976 | 0.9516–1.6332 | 0.3130 | 62.1% | 1.0977 | 0.9519–1.6334 | 62.1% |
| `global_walk` | -O0 | unsafe | 0 | 5680 | 775 | 0.8582 | 0.7779–1.3983 | 0.2793 | 72.3% | 0.8587 | 0.7793–1.4015 | 72.5% |
| `global_walk` | -O2 | checked | 8 | 5752 | 797 | 0.6529 | 0.5577–0.6883 | 0.0972 | 20.0% | 0.6530 | 0.5579–0.6884 | 20.0% |
| `global_walk` | -O2 | unsafe | 0 | 5448 | 546 | 0.4193 | 0.3601–0.4386 | 0.0514 | 18.7% | 0.4195 | 0.3603–0.4387 | 18.7% |
| `local_walk` | -O0 | checked | 8 | 5976 | 1116 | 1.0356 | 0.9629–1.1943 | 0.0914 | 22.3% | 1.0358 | 0.9631–1.1961 | 22.5% |
| `local_walk` | -O0 | unsafe | 0 | 5696 | 886 | 0.8451 | 0.7674–1.0385 | 0.1155 | 32.1% | 0.8454 | 0.7676–1.0399 | 32.2% |
| `local_walk` | -O2 | checked | 8 | 5728 | 871 | 0.4118 | 0.3716–0.5803 | 0.0406 | 50.7% | 0.4120 | 0.3720–0.5805 | 50.6% |
| `local_walk` | -O2 | unsafe | 0 | 5424 | 620 | 0.2866 | 0.2615–0.4057 | 0.0340 | 50.3% | 0.2868 | 0.2617–0.4059 | 50.3% |
| `matmul` | -O0 | checked | 14 | 6576 | 1719 | 1.2617 | 1.1467–1.4570 | 0.1631 | 24.6% | 1.2620 | 1.1472–1.4572 | 24.6% |
| `matmul` | -O0 | unsafe | 0 | 6152 | 1334 | 1.1263 | 1.0204–1.3505 | 0.1422 | 29.3% | 1.1267 | 1.0207–1.3510 | 29.3% |
| `matmul` | -O2 | checked | 14 | 6120 | 1261 | 0.5455 | 0.4839–0.7742 | 0.1353 | 53.2% | 0.5457 | 0.4840–0.7745 | 53.2% |
| `matmul` | -O2 | unsafe | 0 | 5648 | 831 | 0.4912 | 0.4274–0.6196 | 0.0847 | 39.1% | 0.4914 | 0.4275–0.6198 | 39.1% |

Diferencia de las medianas, checked contra unsafe: (checked - unsafe) / unsafe.

| Programa | Nivel | CPU | Real | Bytes | .text |
|---|---|---:|---:|---:|---:|
| `fields` | -O0 | +53.5% | +53.5% | +744 | +693 |
| `fields` | -O2 | +24.2% | +25.2% | +816 | +771 |
| `for_control` | -O0 | +7.1% | +7.0% | +0 | +0 |
| `for_control` | -O2 | -1.2% | -0.9% | +0 | +0 |
| `global_walk` | -O0 | +27.9% | +27.8% | +280 | +230 |
| `global_walk` | -O2 | +55.7% | +55.7% | +304 | +251 |
| `local_walk` | -O0 | +22.5% | +22.5% | +280 | +230 |
| `local_walk` | -O2 | +43.7% | +43.7% | +304 | +251 |
| `matmul` | -O0 | +12.0% | +12.0% | +424 | +385 |
| `matmul` | -O2 | +11.1% | +11.1% | +472 | +430 |

### Cómo leerlo

- **El piso de ruido está en el control.** `for_control` tiene 0 chequeos en las dos variantes, y su ejecutable es el mismo byte a byte (los mismos 5728 y 5560 bytes). Aun así sus medianas difieren +7,1 % a `-O0` y −1,2 % a `-O2`. En esta máquina, una diferencia de ese tamaño no dice nada.
- **Por encima del ruido:** `fields` (+53,5 % a `-O0`, +24,2 % a `-O2`), `local_walk` (+22,5 % y +43,7 %) y `global_walk` (+27,9 % y +55,7 %). Son lazos cortos en que el chequeo (una comparación y un salto por acceso) es una parte grande del trabajo. Una corrida previa de prueba, con 3 corridas por variante en la misma máquina, dio el mismo orden: `fields` +52,9 % y +24,6 %, `local_walk` +21,4 % y +40,5 %, `global_walk` +18,9 % y +47,5 %.
- **`matmul` (+12,0 % a `-O0`, +11,1 % a `-O2`; en la corrida de prueba, +12,5 % y +13,5 %) queda cerca del piso de ruido.** Con esta dispersión (hasta 53 % entre mínimo y máximo a `-O2`), no es concluyente.
- **La dispersión es alta**: (máx − mín) / mediana llega a 72 %, y en varias filas pasa del 20 %. Las cifras exactas no se pueden reproducir en otra máquina. Lo que se sostiene es el orden de magnitud y el signo de los programas de arriba. Para cifras más finas hace falta una máquina sin otra carga (y, si se puede, una frecuencia fija).
- **Tamaño:** los chequeos agregan entre 280 y 816 bytes por programa (de 230 a 771 de `.text`). El texto del trap ya va una sola vez por programa (sección anterior).
- Esto mide estos cinco lazos y nada más. No dice cuánto cuestan los chequeos en un programa real, donde el índice no siempre está en el lazo caliente.
