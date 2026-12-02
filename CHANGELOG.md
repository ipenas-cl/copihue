# Changelog

Todos los cambios importantes del proyecto.

## [0.45.5] - 2026-12-01

Parche: un `let` sin tipo cuyo valor es un struct pide el tipo (hallazgo 28 de [DESIGN_SELFHOST_S1.md](docs/DESIGN_SELFHOST_S1.md) §7); devolver un puntero al frame de la función es error de compilación, directo o por una variable (la parte `return` del hallazgo 24); el mensaje de `let t: P = a + b` nombra el operador (hallazgo 29). Regla de siempre: nada corrompe memoria en silencio; lo que no queda seguro es error de compilación.

### Fixed
- **`let u = e` sin tipo, con `e` un struct, es error de compilación** (hallazgo 28). Con 0.45.4 (Linux, `-O0` y `-O2`), `let u1 = *pp; let u2 = s; let u3 = a[i]; let u4 = h.p;` compilaba: `*pp` y `h.p` daban a `u` los primeros 8 bytes como entero (imprimía 7) y `s` y `a[i]` su dirección; `let u = *pp; print_int(u.y)` decía `u has type untyped, which has no field 'y'`. Ahora: `'u' needs a type: the value is a struct P; write 'let u: P = *pp;'` (un valor que el mensaje no sabe escribir sale `...`). No se infiere `P`: cambiaría en silencio lo que significan los programas que usaban `u` como entero o dirección. La prueba "este valor es un P" es la de siempre (`struct_value_type`); el error está donde se tipa el `let` (`refuse_untyped_struct_let`, en `gen_stmt`), y `u` queda declarado `P` para que sus usos no repitan errores. El elemento de `for x in s` conserva su error (`for in of a struct element; index the slice`).
- **Devolver una dirección del frame es error de compilación** (hallazgo 24, `return`). Con 0.45.4 (ejecutado en Linux) compilaban, salían con 0 y el llamador leía basura (99 después de una función que ensucia la pila), a `-O0` y `-O2`: `return q` con `let q: *P = &P { ... }`, `return &t`, `return q` con `q = &t`, `return q` con `q = &arr[i]`, `return &n` de un entero. Ahora:
  - `cannot return &t: 't' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> P'), or take a pointer from the caller (fn mk(out: *P)) and fill it`
  - `cannot return q: it holds &t (line 7), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); return the value instead (...)`
  - con un literal, lo de 0.45.3: `... the literal lives in this function's frame, ...; declare the function '-> P' and return P { ... }`.

  `check_frame_escapes` reemplaza a `check_literal_addresses` (0.45.3): una sola pasada por función antes de generar código, que conoce los locales y parámetros con su alcance de bloque. **Se detecta**, también bajo `as`: `return` de `&x` (local o parámetro de cualquier tipo), `&x.f`, `&x[i]`, `&x.a[i]` y más hondo mientras no haya un puntero en el camino (`&p.f` con `p: *P` no es del frame), `&P { ... }`, un arreglo local usado como valor (`return arr`); y `return q` si `q` (local o parámetro) recibe una de esas en cualquier punto de la función (`let q = ...` o `q = ...`), o copia otra variable que la recibe (`let r = q`, cualquier número de pasos). **No se detecta:** la dirección guardada en un global (`gq = &t`), en un campo (`out.next = &t`) o por un puntero (`*pp = &t`); una llamada que la guarda o la devuelve (`return keep(&t)`); aritmética (`return q + 8`); `&q[i]` y `&q.f` con `q` marcada. Un slice que ve el frame tiene su chequeo desde 0.45.0 (`gen_slice_return`), que este no toca: en una función que devuelve un slice, y en una `naked` (sin frame), aquí solo se revisa `&P { ... }`, como antes.
- **`let t: P = a + b` de dos structs dice qué pasa** (hallazgo 29): `cannot initialize 't' of type P with a + b on struct P; a struct has no '+'; build the result field by field: P { x: a.x + b.x, ... }` (también `t = a - b`; con un operando de otro struct, `build one: P { ... }`). Con 0.45.4 decía `with i64`. Está en `diag_struct_source`, donde se arma el mensaje de la copia; no se tocó `expr_ty`.

### Changed
- **Qué puede romper:**
  - `let u = *pp`, `let u = s`, `let u = a[i]`, `let u = h.p` (y cualquier otro valor struct que no sea una llamada ni un literal) sin tipo ya no compilan. Escribir `let u: P = ...` (copia, regla 6 del README) o, si se quería la dirección, `let u: *P = &s`.
  - `return` de una dirección del frame, directa o por una variable, ya no compila. **Falso positivo conocido:** el análisis no sigue el orden ni las ramas, así que `q = &t; ...; q = &g; return q` se rechaza aunque `q` apunte al global al volver; el mensaje lo dice (`this check does not follow which assignment runs last`). Arreglo: otra variable para la dirección del local, o `return &g`.
- **No cambia:** `let p = make()` (una llamada que devuelve `P`) y `let p = P { ... }` siguen dando a `p` su struct, como documenta REFERENCE desde 0.45.0; `let q = arr` de un arreglo local sigue siendo su dirección (`*T`). La tarea pedía error también para la llamada y el literal; no se hizo porque no tienen el problema del hallazgo (ya son un `P`), están documentados, y rechazarlos rompía 13 programas existentes (unas 50 líneas en `tests/lang/struct_return.lap`, `generic.lap`, `trait.lap`, `tests/sret/kernel*.lap`, `examples/structs_complete.lap`, ...) y pedía escribir nombres internos de genéricos (`Par$2$i32$i64`). Si se quiere, es mover `refuse_untyped_struct_let` antes de esas dos ramas del `let` en `gen_stmt`.
- Mensajes que cambian en errores existentes: `tests/errors/easy_ret.lap` (`return p` con `p = &b`) y `ptr_as_int.lap` (`return n` con `n = buf`) suman el error del escape antes del de tipo; los dos devuelven de verdad la dirección de un local.

### Archivos existentes que cambiaron
- `compiler/bootstrap-c/copihue.c`: `refuse_untyped_struct_let` (nueva, en el `let` de `gen_stmt`); `check_frame_escapes` y sus partes (`frame_var`, `frame_object`, `frame_address`, `frame_flow`, `record_flow`, `check_frame_return`, `report_frame_returns`, `diag_frame_return`, `diag_literal_in_loop`, `frame_address_text`, `frame_owner_text`, `strip_casts`) en lugar de `check_literal_addresses`; `diag_struct_source` con `struct_operand`, `struct_operator_text`, `operand_field_text` y `short_place_text`; el comentario de `gen_struct_literal_addr`; `LANG_VERSION` 0.45.5.
- `tests/expected/errors/easy_ret.err` y `ptr_as_int.err`: el error nuevo (arriba).
- `tests/memfix/run.sh` (el kernel nuevo, en los dos lazos y en QEMU; el comentario) y `tests/memfix/progs.txt` (dos programas).
- `tools/selfhost/corpus.txt`: regenerado con `tools/selfhost/corpus-list.sh`, de 268 a 270 (`tests/lang/frame_ok.lap`, `struct_let_typed.lap`).
- README, `docs/REFERENCE.md` (sección nueva «Returning a pointer into the frame»; «Struct values», «The address of a struct literal», «Returning a struct», Type checking, Known limitations), `docs/DESIGN_SELFHOST_S1.md` §7, `docs/DESIGN_SECURITY.md`, `docs/DESIGN_SELFHOST.md`, `docs/STATUS.md`.
- `-S`: ningún programa existente de `tests/` ni `examples/` cambia (contra e121d51, con la misma `LANG_VERSION`), en `-S -O0`/`-O2`, `--freestanding -O0`/`-O2`, `--flat 0x10000 -O0`/`-O2`, `--flat --checked -O0`/`-O2`, `--flat --pic -O0`/`-O2` y `--flat --pic --checked -O2`: son chequeos antes de generar código.

### Tests
- Errores, con `.err` generado y revisado, rechazados por `tests/memfix/run.sh` en nativo `-O0`/`-O2`, `--nasm`, `-c`, `--freestanding` y `--flat` con el mismo primer mensaje y línea. Uno por forma:
  - `tests/errors/memfix_let_untyped_deref.lap` (`let u = *pp`; con 0.45.4, otro mensaje: `u has type untyped, ...`), `memfix_let_untyped_name.lap` (`= s`), `memfix_let_untyped_elem.lap` (`= a[i]`), `memfix_let_untyped_field.lap` (`= h.p`): estos tres compilan con 0.45.4.
  - `tests/errors/memfix_ret_lit_var.lap` (f1), `memfix_ret_addr.lap` (f2), `memfix_ret_addr_var.lap` (f3), `memfix_ret_elem_var.lap` (f4), `memfix_ret_scalar.lap` (f5), `memfix_ret_array.lap` (`return arr`), `memfix_ret_field.lap` (`&t.y`), `memfix_ret_field_elem.lap` (`&h.ps[i] as *u8`), `memfix_ret_chain.lap` (`let r = q; return r`), `memfix_ret_order.lap` (el falso positivo documentado): los diez compilan con 0.45.4.
  - `tests/errors/memfix_struct_op.lap` (`a + b`, `a - b`; con 0.45.4, `with i64`).
- Programas con golden **escrito a mano** (esta Mac no ejecuta ELF de Linux; los corre `tests/run_tests.sh` en Linux), que comprueban que lo correcto sigue compilando y funcionando; compilan igual con 0.45.4:
  - `tests/lang/struct_let_typed.lap`: `let u: P = *pp`, `= s`, `= a[i]`, `= h.p` copian (una escritura después por `pp`, `a[i].y`, `h.p.y` no los toca); `let u = mk(5)` y `let u = P { ... }` siguen siendo `P`; `let q = arr` sigue siendo la dirección. Espera `8 8 31 41 297 6 3 12`, exit 0.
  - `tests/lang/frame_ok.lap`: un `P` por valor, `fill(out: *P)`, `return &g`, `fn id(p: *P) -> *P { return p; }`, `return &p.y` y `return &h.ps[i]` con `p`, `h` punteros, y un local que apunta a un local, se usa y no se devuelve (con un nombre repetido en un bloque interno). Espera `15 78 41 2 9 21 74`, exit 0.
- **Ejecutado en esta Mac, en QEMU** (`tests/memfix/run.sh`, `--flat 0x8000`): `tests/memfix/kernel_frame_ok.lap` (las funciones de `frame_ok.lap`, con una función que ensucia la pila entre llamadas) a `-O0` y `-O2`: `MEMOK`. `tests/memfix`: 472 comprobaciones, 0 fallas.
- `clang -O2 -Wall -Werror` (también `-Wformat-truncation -Wformat-overflow -Wshadow`) sin advertencias en cada commit. En esta Mac no hay gcc real: falta confirmarlo con gcc-14 en Linux. La suite en esta Mac (`tests/run_tests.sh`): 440 pasan, 2 fallan, 3 omitidos; los dos fallos son los de siempre (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`: codificación del nasm 3.02 instalado), con bytes iguales a los de e121d51. Los programas hosted se compilan pero no se ejecutan aquí.
- **Verificado en Linux** (Debian, gcc 14.2, nasm del sistema): `gcc-14 -O2 -Wall -Werror` sin advertencias; `tests/run_tests.sh` 711 pasan, 0 fallan (`tests/memfix` 452 comprobaciones, sin QEMU); `--nasm` 273/0; `--native` 270/0 (3 omitidos, como en 0.45.4). Los quince `tests/errors/` nuevos o cambiados (los cuatro `memfix_let_untyped_*`, los diez `memfix_ret_*`, `memfix_struct_op`) y `easy_ret.err`, `ptr_as_int.err` coinciden con su golden solo con 0.45.5 (con 0.45.4, trece compilan y cuatro dan otro mensaje). `struct_let_typed` y `frame_ok` pasan con las dos versiones, a `-O0` y `-O2` (prueban que lo correcto sigue funcionando); se corrigió que imprimían sin salto de línea, distinto de su golden. Corpus S0, ELF byte a byte contra 0.45.4: 540 iguales, 0 distintos; el `-S` de ningún programa existente cambia. Los ejemplos del README que compilan imprimen 17 y 112, y sus dieciocho mensajes de error salen tal cual del compilador.
- Los ejemplos de README y REFERENCE se compilaron con este compilador y sus mensajes salen tal cual; las salidas que imprimen (17 y 112) están calculadas a mano.

### Pendiente
- El resto del hallazgo 24 (la dirección del frame guardada en un global, un campo o por un puntero, o que sale por una llamada), los arreglos globales sin comprobación de índice (hallazgo 18), R3, SEC-2, `==` entre structs, el struct como escalar.
- Hallazgos nuevos (S1 §7, 31 a 33): `let a: i64 = P { ... }` y `let q: *P = P { ... }` hacen del local un `P` sin mirar el tipo escrito; `return a + b` de dos structs sigue diciendo `found i64`; la pista del escape dice `'-> T'` cuando la función no devuelve un puntero.

## [0.45.4] - 2026-12-01

Parche: un struct se inicia o se asigna solo con un valor de su tipo, y se copia de verdad (hallazgo 25 de [DESIGN_SELFHOST_S1.md](docs/DESIGN_SELFHOST_S1.md) §7, y con él el 13); el índice de un campo `[T; N]` se comprueba como el de un arreglo local (la parte de campos del hallazgo 18). Regla de siempre: nada corrompe memoria en silencio; lo que no queda seguro es error de compilación o trap.

### Fixed
- **`let t: P = e` y `t = e` copian cualquier `P`** (hallazgo 25). Con 0.45.3, `let t: P = *pp` (`pp: *P`) compilaba, evaluaba el puntero y dejaba `t` como estaba el frame: en Linux, `let t1: P = *pp` daba `t1.x`, `t1.y` = `0 0` (no copiaba), y `let t: P = 5`, `let t: P = pp` y `let t: P = f()` con `f` entera hacían lo mismo, sin aviso. `c = *pp`, `c = P { ... }`, `g = *pp` (global), `h.p = *pp` y `a[i] = *pp` eran el error falso `cannot assign struct '(non-struct)' to struct 'P'`, y `h.ps[i] = q` (`ps: [P; N]` campo) era `cannot assign a whole struct element of field 'ps'`. Ahora una sola función decide "este valor es un `P`" (`struct_value_type`: un nombre, `*q`, un literal, una llamada, un elemento o un campo) y una sola forma copia los bytes, del tamaño exacto (`gen_struct_assign`: la dirección del valor con `gen_struct_value_addr`, después la del destino, `emit_copy_mem`). Sirve para un local, un global, un campo, un elemento de un arreglo, de un slice y de un campo arreglo. `let t: P = make()` y `let t: P = P { ... }` se siguen armando en el local, sin copia. `gen_struct_assign` ya no devuelve 0 cuando el destino no es un struct (el llamador lo ignoraba): ese caso es un error con el arreglo.
- **Lo demás es error de compilación que dice qué está mal y cómo arreglarlo:**
  - `cannot initialize 't' of type P with *P; copy the struct it points to with '*pp'` (en una asignación, `cannot assign *P to 't' of type P; ...`)
  - `cannot initialize 't' of type P with i64; use a value of type P: a literal P { ... }, another P, or *p with p: *P`
  - `cannot initialize 't' of type P with Q; Q and P are different structs; build one: P { ... }`
  - `cannot initialize 't' of type P with [P; 2]; it is an array of P; copy one element: h.ps[i]`
  - `cannot assign P to 'h.ps' of type [P; 2]; assign one element: h.ps[i] = ...`
- **Un campo `[P; N]` usado como struct entero ya no es su primer elemento** (en parte el hallazgo 26). `h.ps = q`, `let t: P = h.ps`, `sum(h.ps)`, `return h.ps` y `R { p: h.ps }` tomaban el primer elemento; ahora son error, y los mensajes lo nombran `[P; N]` (antes `expected P, found P`).
- **El índice de un campo `[T; N]` se comprueba** (hallazgo 18, la parte de campos). Con 0.45.3, en Linux, `s.arr[i] = 5` con `arr: [i64; 3]` e `i = 3` pisaba `s.tail` (imprimía 5), `s.arr[5]` leía basura, y `p.arr[i] = 5` con `p: *S` y `ss[j].arr[i] = 6` también pisaban `tail`, sin trap. Ahora la lectura, la escritura y `&` de `s.arr[i]`, `p.arr[i]`, `ss[j].arr[i]`, `h.s.arr[i]`, `s.pts[i].y` y `h.ps[i] = q` comparan el índice con `N` con el mismo trap de un arreglo local (`Array bounds error\`, exit 1), en los mismos modos (hosted, y `--freestanding`/`--flat` con `--checked`) y con las mismas excepciones (`unsafe`, un índice que un `for` prueba). El lugar es uno: `gen_embedded_elem_addr`, la dirección de un elemento de un campo arreglo, que usan `gen_embedded_array` (el camino común de `gen_array_index` y de la escritura) y `&s.arr[i]` (que tenía su propia copia). `emit_index_check` es la comprobación de un arreglo de largo conocido; la lectura de un arreglo local también la usa (mismo `-S`).
- **Un índice constante fuera de rango de un campo arreglo es error de compilación:** `index 3 is out of range for s.arr of type [i64; 3]; the valid indices are 0 to 2` (también `-1`, y una expresión constante como `1 + 2`). Una constante en rango no lleva comprobación.

### Changed
- **Qué puede romper:**
  - `let t: P = <algo que no es un P>` ya no compila: un entero, un puntero (`pp` en vez de `*pp`), otro struct, una suma de structs, una llamada que no devuelve `P`, un campo arreglo `[P; N]` entero. Antes compilaba y dejaba `t` sin iniciar.
  - `h.ps = q`, `sum(h.ps)`, `return h.ps` y un literal con `h.ps` como campo struct (`ps: [P; N]`) ya no compilan; antes usaban el primer elemento. Escribir `h.ps[0]`.
  - Un índice constante fuera de rango en un campo arreglo (`s.arr[3]` de un `[T; 3]`, `s.arr[-1]`) ya no compila.
  - Un índice variable fuera de rango en un campo arreglo ahora atrapa (`Array bounds error\`, exit 1) en hosted y con `--checked`, donde antes leía o escribía el campo vecino.
- Mensajes cambiados: `let p: P = mk()` y `let p: P = Q { ... }` con otro struct eran `expected P, found Q` y son `cannot initialize 'p' of type P with Q; Q and P are different structs; build one: P { ... }`; `p = q` era `cannot assign struct 'Q' to struct 'P'` y es `cannot assign Q to 'p' of type P; ...`. El error de esos `let` apunta al nombre del local, no al valor.
- Un índice constante de un arreglo **local** no cambia: se sigue comprobando en ejecución (el compilador nunca lo rechazó al compilar). Los arreglos **globales** siguen sin comprobación: su índice no pasa por el camino de los campos (hallazgo 18, abierto).

### Archivos existentes que cambiaron
- `compiler/bootstrap-c/copihue.c`: `struct_value_type` (literal, campo arreglo), `gen_struct_value_addr` (literal), `gen_struct_assign` (sin valor de retorno; `struct_source_hint`, `diag_struct_source`, `value_spelling`), el `let` de struct en `gen_stmt`, `t = e` en `gen_expr`, `gen_struct_arg_addr`, `check_struct_arg`/`diag_struct_param_arg` (`arg_struct_type` borrada), `found_spelling` (campo arreglo), `field_owner_spelling`, `gen_struct_return`, `gen_array_literal_into`, `store_literal_fields`; `assigned_name` y `element_place` reemplazan cuatro armados del nodo destino; `gen_embedded_array`, `gen_embedded_elem_addr`, `embedded_const_index_ok`, `emit_index_check`, la lectura de un arreglo local en `gen_array_index` y `&x.a[i]` en `gen_addr_of`; `LANG_VERSION` 0.45.4.
- `tests/expected/errors/sret_let.err`, `memfix_lit_type.err` y `struct_assign_type.err`: los mensajes de arriba.
- `tests/memfix/run.sh` y `tests/memfix/progs.txt`: los programas y los dos kernels nuevos.
- `tools/selfhost/corpus.txt`: regenerado con `tools/selfhost/corpus-list.sh`, de 258 a 268 (los diez `tests/lang/` nuevos).
- Ningún golden de bytes (hex) cambia.
- `-S` que cambia de programas existentes (contra 6df842a, con la misma `LANG_VERSION`), solo por la comprobación nueva de un índice variable de un campo arreglo: `tests/lang/field_ptr_chain.lap` (`bx.ps[i].y`), `struct_arg_place.lap` (`h->two[i]`), `struct_field_arr.lap` (`h.ps[i].y`) y `struct_field_arr_ptr.lap` (`q.arr[i]`, `q.arr[i].x`), en hosted `-O0` y `-O2`, y `tests/memfix/kernel_field_ptr.lap` en hosted y en `--flat --checked`. En `--freestanding` y `--flat` sin `--checked` ninguno cambia. Ningún programa existente iniciaba un struct con `*pp`.

### Tests
- Programas nuevos con golden **escrito a mano** (esta Mac no ejecuta ELF de Linux; los corre `tests/run_tests.sh` en Linux). "Con 0.45.3" sale del asm, no de ejecutarlo:
  - `tests/lang/struct_copy_let.lap`: `let t: P = *p` por un local, un parámetro, un global puntero y una llamada, y en un loop; una llamada previa deja -1 en el frame. Espera `78 78 34 78 71 237 81`; con 0.45.3 cada copia da `-11` (el loop, `-33`).
  - `tests/lang/struct_copy_assign.lap`: `dst = *p` y `dst = P { ... }` a un local, un global, un campo, un elemento y un elemento de un campo arreglo, y en un loop; vecinos en 77. Espera `78 78 78 78 78 12 3 40 56 29 2157 308`; con 0.45.3 no compila (12 errores).
  - `tests/lang/field_arr_bound_ok.lap`: todo índice válido de `s.`, `p.`, `ss[j].`, `h.s.`, `&s.arr[i]`, `u8` e `i32`, en loops. Espera `261110 15 616 795 123`; con 0.45.3 da lo mismo (prueba que la comprobación no atrapa de más).
  - `tests/lang/field_arr_oob_store.lap`, `_load`, `_ptr`, `_elem`, `_loop` (el loop a `-O2` conserva la comprobación), `_nested` (índice negativo) y `_addr`: imprimen un valor y terminan en `Array bounds error\` con exit 1. Con 0.45.3 ninguno atrapa: `_store`, `_ptr` y `_elem` pisan `tail`, `_loop` lee `tail`, `_nested` lee `h.s.n`, `_addr` escribe `tail`, `_load` lee fuera del struct.
- Errores, con `.err` generado y revisado, rechazados por `tests/memfix/run.sh` en nativo `-O0`/`-O2`, `--nasm`, `-c`, `--freestanding` y `--flat` con el mismo primer mensaje y línea: `tests/errors/memfix_struct_init.lap` (11 errores; con 0.45.3, 6 errores distintos y 5 líneas aceptadas en silencio) y `memfix_field_index.lap` (6 errores; con 0.45.3 compila).
- **Ejecutado en esta Mac, en QEMU** (`tests/memfix/run.sh`, `--flat 0x8000`): `tests/memfix/kernel_struct_copy.lap` a `-O0` y `-O2`, `MEMOK` (con 0.45.3 la parte `let` da `FAIL01` y las asignaciones no compilan); `tests/memfix/kernel_field_bound.lap` con `--checked` a `-O0` y `-O2`, `MEMOK` y nunca `LEAK` (con 0.45.3, `MEMOKLEAK`). `tests/memfix`: 360 comprobaciones, 0 fallas.
- `-S` de todos los `.lap` de `tests/` y `examples/` contra 6df842a en `-S -O0`/`-O2`, `--freestanding -O0`/`-O2`, `--flat 0x10000 -O0`/`-O2`, `--flat --checked -O0`/`-O2`, `--flat --pic -O0` y `--flat --pic --checked -O2`: cambian solo los cinco de arriba y los nuevos.
- `clang -O2 -Wall -Werror` (también con `-Wformat-truncation -Wformat-overflow -Wshadow`) sin advertencias en cada commit. En esta Mac no hay gcc real; los `snprintf` nuevos escriben en búferes de tamaño que reciben como parámetro o en búferes cuyo peor caso cabe (`hint[320]` con `from[128]`). La suite en esta Mac: 425 pasan, los dos fallos de siempre (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`: codificación del nasm 3.02 instalado; sus bytes son iguales a los de 6df842a).
- **Verificado en Linux** (Debian, gcc 14.2, nasm del sistema): `gcc-14 -O2 -Wall -Werror` sin advertencias; `tests/run_tests.sh` 694 pasan, 0 fallan (`tests/memfix` 342 comprobaciones, sin QEMU); `--nasm` 271/0; `--native` 268/0 (3 omitidos, como en 0.45.3). Ejecutados a `-O0` y `-O2`: `struct_copy_let`, `struct_copy_assign` y los siete `field_arr_oob_*` fallan con 0.45.3 (copias sin iniciar, no compila, o pisan el campo siguiente sin trap) y pasan con 0.45.4; `field_arr_bound_ok` pasa con las dos. `memfix_struct_init`, `memfix_field_index` y los tres `.err` cambiados coinciden con su golden solo con 0.45.4. Corpus S0, ELF byte a byte contra 0.45.3: cambian los diez programas nuevos y cuatro existentes (`field_ptr_chain`, `struct_arg_place`, `struct_field_arr`, `struct_field_arr_ptr`), y en esos cuatro solo por la comprobación nueva del índice de un campo arreglo. Los ejemplos del README que compilan imprimen lo que dice el texto, y sus trece mensajes de error salen tal cual del compilador.

### Pendiente
- Los arreglos globales no comprueban el índice (hallazgo 18), R3, SEC-2, `==` entre structs, el struct como escalar (`let x: i64 = p`), y `expr_ty` sigue leyendo un campo `[T; N]` como su elemento (hallazgo 26; ya no lo usa la copia).
- Hallazgos nuevos (S1 §7, 28 a 30): `let u = *pp` sin tipo toma 8 bytes como entero; `let t: P = a + b` dice `with i64`; `&a[i]` de un local usa la comprobación en línea también a `-O2`.

## [0.45.3] - 2026-11-25

Parche: `&P { ... }` sin dirección, campos de algo que no es struct, la escritura en un elemento de un campo arreglo y dos mensajes; los hallazgos 4, 16, 17, 19, 20 y 22 de [DESIGN_SELFHOST_S1.md](docs/DESIGN_SELFHOST_S1.md) §7. Regla de siempre: nada corrompe memoria en silencio; lo que no queda seguro es error de compilación.

### Fixed
- **`&P { ... }` da la dirección del literal** (hallazgo 16). Compilaba sin emitir la dirección: el puntero era lo que hubiera en `rax` (en Linux, con 0.45.2, `show(&P { x: 10, y: 20 })` caía con segfault a `-O0` y `-O2`). Ahora `gen_addr_of` arma el literal con la forma única de 0.45.2 (`gen_struct_literal_temp`: en cero, después los campos) en un slot propio del frame y deja su dirección. **Vida del temporal:** un slot por cada `&P { ... }` del código fuente, que ninguna otra expresión usa y que vive hasta que la función retorna, como un local declarado ahí; dos en la misma expresión son dos structs; una recursión tiene uno por frame. Freestanding y `--flat` usan el mismo código (QEMU).
- **Un campo de algo que no es struct, o que el struct no tiene, es error de compilación** (hallazgos 4 y 17). `a[i].x = 7` con `a: [i64; 4]` compilaba y la escritura se perdía (con 0.45.2, en Linux, imprimía 0 y salía 0); la lectura de `a[i].x`, `n.x`, `a.x`, `h.k[i].x`, `pi.x` (`*i64`), `p.z` (campo inexistente) daba lo que hubiera en un registro, y varias escrituras (`h.n.x = 7`, `ph.n.x = 7`, `pi[i].x = 7`, `b[i].x = 7`) se perdían, todo sin aviso. Un único chequeo, `check_field_access`, antes de leer y antes de escribir (donde se tipa el dueño del campo, `obj_record_type`):
  - `a[i] has type i64, which has no field 'x'; only a struct or a pointer to a struct has fields`
  - `s.pts has type [Point; 3], which has no field 'y'; index it first: s.pts[i].y`
  - `struct 'Point' has no field 'z'`, `'f' does not return a struct; it has no field 'x'`, `use of undeclared variable 'zz'`
- **Un campo por un puntero que no es un nombre local se lee y se escribe.** `a.next.v` con `next: *N`, `gq.y` con `gq: *P` global, `ps[i].x = v` con `ps: [*P; N]` y `(raw as *P).y` no cargaban nada o perdían la escritura, sin aviso; `getp().y` con `getp() -> *P` era un error falso (la escritura sí compilaba). Ahora un campo `*S`, un elemento `*S`, una llamada que devuelve `*S` y un cast a `*S` son dueños de los campos de `S`, y `gen_field_addr` toma su valor como la dirección.
- **`h.ps[i].y = v` con `ps: [P; N]` campo compila y escribe** (hallazgo 19). Era error falso (`the assignment target is not assignable: the expression has type P, not a pointer`), y `q.arr[i].x = v` con `arr: [*P; 2]` tomaba el elemento como un `P` (paso 16) y escribía dentro del arreglo, sobre el campo siguiente (con 0.45.2, `q.guard` pasaba de 77 a 9). Todo elemento toma el camino común: `gen_field_addr` → `gen_struct_addr` → `gen_array_index` (un campo arreglo por `gen_embedded_array`), la dirección de la lectura. Un campo `[T; N]` sigue sin comprobación de índice (regla documentada; el camino común no la tiene).
- **El literal struct en un global dice cómo arreglarlo** (hallazgo 20): `...: a struct literal; declare the global without an initializer (every field starts at 0) and set its fields at run time, e.g. at the start of main`.
- **El trap de límites se escribe en un solo lugar** (hallazgo 22): `bounds_trap_text` (el texto) y `emit_bounds_check` (el chequeo en línea) reemplazan cuatro copias; `emit_bounds_hot` (-O2) usa el mismo texto. Sin cambio de salida.

### Changed
- **Qué puede romper:**
  - Un acceso de campo sobre algo que no es un struct ni un puntero a uno (`a[i].x` con un arreglo de enteros, `n.x`, `a.x` sobre un arreglo, `h.k.x` con `k: [i64; 2]`, `h.ps.y` con `ps: [P; N]`), o a un campo que el struct no tiene, ya no compila. Antes la lectura daba basura y la escritura se perdía; el arreglo es el que dice el mensaje (dar un tipo struct, indexar primero, escribir el elemento `a[i] = v`, usar un campo que existe).
  - `return &P { ... }` (también con `as`) es error: `cannot return &P { ... }: the literal lives in this function's frame, which is gone after the return; declare the function '-> P' and return P { ... }`.
  - `&P { ... }` dentro de un loop (cuerpo, condición o paso de un `for`) es error: `&P { ... } in a loop: every iteration would reuse its one slot while a pointer from an earlier one may still be held; declare it before the loop (let t: P = P { ... };) and take &t, or, for one per iteration, an array before the loop (let a: [P; N];) and take &a[i]`.
  - En una función `naked` o `bits 16/32`, `&P { ... }` es `cannot take the address of a struct literal here (a naked or bits 16/32 function has no frame for it); use a global: let g: P; set its fields, then &g`.
  - Antes ninguno de los tres casos de `&P { }` daba una dirección, así que no rompen un programa que funcionara.
- Un local tapa a un global del mismo nombre al buscar el struct de un campo (`var_record_type`); antes un local que no era struct dejaba contestar a un global struct de su nombre. Un slice o un vec no son structs para un acceso de campo (su `type_name` es el elemento).
- Mensajes cambiados: `n.f = v` con `n` escalar era `...: 'n' is not a struct or a pointer to one` y es `n has type i64, which has no field 'f'; only a struct or a pointer to a struct has fields`; `f(x).f = v` con `f` entera era `...: field 'f' of an expression that is not a struct or a pointer to one` y es `'f' does not return a struct; it has no field 'f'`.
- Un campo `[P; N]` usado como struct entero (`h.ps = q`, `let t: P = h.ps`, `sum(h.ps)`) sigue siendo su primer elemento, como antes; solo sus campos (`h.ps.y`) son error.

### Archivos existentes que cambiaron
- `compiler/bootstrap-c/copihue.c`: los arreglos de arriba (`gen_addr_of`, `gen_struct_literal_addr`, `check_literal_addresses`, `literal_temp_type`; `check_field_access`, `obj_record_type`, `expr_struct_type`, `var_record_type`, `index_elem_type`, `gen_field_addr`, `gen_field_load`; la escritura de campo de `gen_expr`; `gconst_eval`; `bounds_trap_text`, `emit_bounds_check`); `LANG_VERSION` 0.45.3.
- `tests/expected/errors/assign_scalar_field.err` y `assign_field_of_call.err`: los dos mensajes de arriba. `tests/expected/errors/ginit_other.err`: el mensaje del literal struct en un global.
- `tests/memfix/run.sh` y `tests/memfix/progs.txt`: los programas y kernels nuevos.
- `tools/selfhost/corpus.txt`: regenerado con `tools/selfhost/corpus-list.sh`, de 252 a 258 programas (los seis `tests/lang/` nuevos).
- Ningún golden de bytes (hex) cambia: el código de los programas existentes es el mismo.

### Tests
- Programas nuevos con golden **escrito a mano** (no se ejecutaron en esta máquina, macOS; los corre `tests/run_tests.sh` en Linux). "Con 0.45.2" sale del asm, no de ejecutarlo:
  - `tests/lang/struct_lit_addr.lap`: varios `&P { }` vivos a la vez, dos en una llamada, uno leído de nuevo en un loop después de llamadas que ensucian su frame, uno por frame en una recursión, y una lista de literales anidados. Espera `34 70 56 4321 1521 64 65 123`. Con 0.45.2 los dos primeros apuntan a `junk` (imprime `-11` dos veces) y el tercero recibe 0 como puntero: segfault.
  - `tests/lang/field_ptr_chain.lap`: `a.next.v` (lectura y escritura), un global `*P`, `ps[i].x` con `ps: [*P; 2]`, un cast y un campo `[*P; 2]`. Espera `2 3 20 30 5 50 7 60 7 7`; con 0.45.2: `0 0 2 3`, una dirección, `5 7 6`, otra dirección, `7`.
  - `tests/lang/field_ptr_call.lap`: `getp().y` y `getp().x = 9`. Espera `4 18`; con 0.45.2 no compila (error falso).
  - `tests/lang/struct_field_arr.lap`: `h.ps[i].y = v` en un loop, por un `*H` y anidado en otro struct. Espera `5 62 78 67 9216`; con 0.45.2 no compila (6 errores falsos).
  - `tests/lang/struct_field_arr_ptr.lap`: `q.arr[i].x = 9` con `arr: [*P; 2]`. Espera `9 77 94`; con 0.45.2 escribe sobre `q.guard`: `6 9 64`.
  - `tests/lang/global_struct_fields.lap`: la sugerencia del mensaje del global (sin inicializador, campos en `main`). Espera `0 12`; con 0.45.2 da lo mismo (prueba que la sugerencia compila y funciona).
- Errores, con `.err` generado y revisado, rechazados por `tests/memfix/run.sh` en nativo `-O0`/`-O2`, `--nasm`, `-c`, `--freestanding` y `--flat` con el mismo primer mensaje y línea: `tests/errors/memfix_lit_addr.lap` (4 en loops, 2 en `return`; con 0.45.2 compila), `memfix_lit_addr_naked.lap` (con 0.45.2 compila), `memfix_field_elem.lap` (el reporte; con 0.45.2 compila), `memfix_field_owner.lap` (20 errores; con 0.45.2, 3).
- **Ejecutado en esta Mac, en QEMU** (`tests/memfix/run.sh`, `--flat 0x8000`, `-O0` y `-O2`): `tests/memfix/kernel_lit_addr.lap` (tres `&P { }` vivos, uno anidado, una llamada que ensucia su frame, una escritura por uno de ellos) y `tests/memfix/kernel_field_ptr.lap` (puntero campo, global puntero, arreglo de punteros, `h.ps[i].y` y `q.arr[i].x`). Con esta versión COM1 dice `MEMOK`; con 0.45.2, `kernel_lit_addr` no dice nada (cae) y `kernel_field_ptr` sin los checks 6 y 7 dice `FAIL01` (con ellos no compila). `tests/memfix`: 256 comprobaciones, 0 fallas.
- `-S` de todos los `.lap` de `tests/` y `examples/` contra el compilador de 0.45.2 (con la versión de la rama puesta en 0.45.2, para que la primera línea del asm no cuente), en `-S -O0`/`-O2`, `--freestanding -O0`/`-O2`, `--flat 0x10000 -O0`/`-O2`, `--flat --checked -O0`/`-O2` y `--flat --pic -O0`: **ningún programa existente cambia**; cambian solo los nuevos. Ningún `.err` existente cambia salvo los tres de arriba. El trap unificado da el mismo texto, también el `lea rsi, [rel ...]` de `--pic`.
- `gcc -O2 -Wall -Werror` y `clang -O2 -Wall -Werror` sin advertencias en cada commit (en esta Mac `gcc` es el clang de Apple). La suite en esta Mac: los dos fallos de siempre (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`: codificación del nasm 3.02 instalado; con 0.45.2 fallan igual).
- **gcc 14 real** (Linux) rechazaba `place_text`, la función que escribe `a[i]` o `h.k` en un mensaje: `-Werror=format-truncation` por sus búferes intermedios. Ahora agrega cada parte al mismo búfer (`append_place`, `append_text`); los mensajes y el `-S` de todo `tests/` y `examples/` quedan iguales. Desde ese commit, `gcc-14 -O2 -Wall -Werror` sin advertencias.
- **Verificado en Linux** (Debian, gcc 14.2, nasm del sistema): `tests/run_tests.sh` 682 pasan, 0 fallan (`tests/memfix` 242 comprobaciones, sin QEMU); `--nasm` 261/0; `--native` 258/0 (3 omitidos, como en 0.45.2). Ejecutados a `-O0` y `-O2`: `struct_lit_addr`, `field_ptr_chain`, `field_ptr_call`, `struct_field_arr` y `struct_field_arr_ptr` fallan con 0.45.2 (segfault, valores corridos o no compila) y pasan con 0.45.3; `global_struct_fields` pasa con las dos (prueba la sugerencia; la regresión del mensaje es `ginit_other.err`). Los cuatro `tests/errors/` nuevos compilan con 0.45.2 (o dan otros 3 errores) y dan sus errores con 0.45.3. Corpus S0, ELF byte a byte contra 0.45.2: solo cambian esos cinco programas nuevos; ningún programa existente cambia su ELF ni su `-S`.
- **CI fijado en `ubuntu-24.04`** (`.github/workflows`). `ubuntu-latest` pasó a Ubuntu 26.04, con nasm 3.01, que codifica `movsxd rax, eax` como `cdqe` (`48 98`): los goldens de bytes de `tests/flat/generic.lap` y `tests/boot/edx_keep.lap`, escritos con nasm 2.16, dejaban de coincidir aunque el compilador no cambiara (los mismos dos fallos que da nasm 3.02 en macOS). El CI vuelve al entorno con que se validó hasta 0.45.2 (nasm 2.16.01). Que esas pruebas no dependan de la versión de nasm queda pendiente.

### Pendiente
- Un arreglo global y un campo `[T; N]` no comprueban el índice (hallazgo 18), R3, SEC-2, `==` entre structs y el struct como valor.
- Hallazgos nuevos (S1 §7, 24 a 27): un puntero a algo del frame que sale por una variable (`let q = &P { ... }; return q;`, y `return &t` de un local) no se detecta; `let t: P = 5`, `= pp` y `= *pp` compilan y dejan `t` sin iniciar; `expr_ty` lee un campo `[T; N]` como su elemento; cada comprobación de límites agrega su copia de la cadena del trap.

## [0.45.2] - 2026-11-10

Parche: los hallazgos 10, 11 y 12 de [DESIGN_SELFHOST_S1.md](docs/DESIGN_SELFHOST_S1.md) §7 (límites de un arreglo local de structs y campos de un literal sin nombrar) y la mitad de R2 de [DESIGN_SECURITY.md](docs/DESIGN_SECURITY.md) que toca al argumento struct. Regla de siempre: nada corrompe memoria en silencio; lo que no se soporta es error de compilación o trap.

### Fixed
- **El límite de `a[i]` en un arreglo local de structs es su largo** (hallazgo 10). Se comparaba con la cantidad de slots de 8 bytes: `let ps: [P; 2]` con `P` de 16 bytes aceptaba `ps[2]` y `ps[3]` y leía o escribía los 32 bytes siguientes sin terminar el programa (`ps[i].x`, `sum(ps[i])`, `let t: P = ps[i]`, `ps[i] = q`; reproducido en Linux con 0.45.1: imprime un valor y sale 0, a `-O0` y `-O2`). Una pasada de hosted `-O2` (`while (i < N)` sin llamadas) usaba el mismo número para decidir que la comprobación sobraba y la quitaba. El largo de un arreglo local se calculaba en siete lugares con tres reglas; ahora sale de una sola función, `local_array_len`. Fuera de rango escribe `Array bounds error\` y sale con 1, en hosted y con `--checked`.
- **`a[i].x = v` comprueba el índice como la lectura** (hallazgo 11). La escritura armaba la dirección del elemento por su cuenta y no comprobaba nada: `ps[2].y = 5` escribía fuera del arreglo y el programa seguía (reproducido en Linux con 0.45.1). Ahora toma la dirección de `gen_array_index`, la misma de `a[i].x` leído; se borraron las dos copias que la armaban a mano (local y global). La escritura sigue siendo del ancho del campo.
- **Un literal de struct pone en cero los campos que no nombra** (hallazgo 12). `let p: P = P { y: 9 }`, `let q = P { x: 1 }` y un elemento de `let a: [P; 2] = [P { y: 2 }, ...]` dejaban en los otros campos lo que hubiera en el frame. Ahora todo literal se arma de una sola forma (`gen_struct_literal_at`: los bytes del struct en cero, relleno incluido, y después los campos nombrados) en `let`, elemento de literal de arreglo, literal anidado, argumento, `return` y temporal. Las tres copias de "temporal en cero + literal" (argumento, `return`, expresión) pasaron a `gen_struct_literal_temp`. Un `packed struct` de tamaño impar se pone en cero hasta su último byte, no más allá.

### Changed
- **R2 (SEC-1, parte): el argumento de un parámetro struct es ese struct, y un parámetro puntero no toma un struct.** Revierte 30da159 (que había quitado el chequeo de 0.45.1) y lo amplía al parámetro puntero (pregunta abierta 8 de DESIGN_SECURITY). Con 0.45.1, `sum(5)` compilaba y caía (segfault, 139, en Linux) y `sum(q)` con un `Q` más chico leía más allá de `q`. Los mensajes dicen cómo corregir:
  - `argument 1 of 'sum': expected P, found Q; pass a P value` (también `found i64`)
  - `argument 1 of 'sum': expected P, found *P; pass the P it points to with '*'`
  - `argument 1 of 'first': expected *P, found P; pass its address with '&'`
  - `argument 1 of 'first': expected *P, found Q; pass the address of a P`
  - `argument 1 of 'first': expected *P, found P; declare it first (let t: P = ...) and pass &t` (un literal)
- **Qué puede romper:** una llamada que pasaba un struct de otro tipo, un entero o un puntero a un parámetro struct, o un struct (sin `&`) a un parámetro puntero, ya no compila. Corregirla es escribir el valor correcto, `&x` o `*p`, como dice el mensaje. La regla es solo para argumentos de funciones del programa: `let x: i64 = p` y `p == q` con structs siguen compilando (un struct usado como valor es su dirección; `==` entre structs es la otra mitad de R2, pendiente).

### Archivos de prueba y de ejemplo que cambiaron
- `tests/test_parser_pass.lap:44`: `read_token(parser)` pasa a `read_token(&parser)` (R2: `parser: Parser` y el parámetro es `*Parser`). Genera el mismo código que antes (`-S` comparado con 0.45.1 a `-O0` y `-O2`); su salida esperada no cambia. Sigue en el corpus de S0.
- `tests/errors/memfix_arg_type.lap` y su `.err` vuelven (los había quitado 30da159), con los casos de puntero.
- `tests/expected/flat/min_kernel.hex`, `tests/expected/usermode/kernel.hex` y `tests/expected/ctx/kernel.hex` (goldens de bytes): las escrituras a campos de un arreglo global de structs (la IDT) pasan por `gen_array_index` (hallazgo 11). La dirección es la misma; el código es `imul rax, 16` / `lea rbx, [idt]` / `add rbx, rax` / `mov rax, rbx` / `mov rcx, rax` en vez de `push rax` / `pop rbx` / `imul rbx, 16` / `lea rcx, [idt]` / `add rcx, rbx`. Un arreglo global sigue sin comprobación de límites. Se regeneraron con el nasm 3.02 de esta Mac después de comprobar que, con el compilador de 0.45.1, ese mismo nasm da los goldens anteriores byte a byte; los kernels de `usermode` y `ctx` siguen imprimiendo `USER` y `COPIHUE` en QEMU.
- `tests/memfix/run.sh`, `tests/memfix/progs.txt`: los programas y kernels nuevos; una línea `LEAK` en COM1 es falla.

### Tests
- Programas nuevos con golden **escrito a mano** (no se ejecutaron en esta máquina, macOS; los corre `tests/run_tests.sh` en Linux). Los que terminan en el trap llevan el formato real del runtime, `Array bounds error\exit=1` (sin salto de línea antes de `exit=`), como `o2_stride_oob.out`:
  - `tests/lang/struct_arr_bound.lap`: cada forma en el último índice válido (`ps[i] = q`, `ps[i].y = 5`, `let t = ps[i]`, `sum(ps[i])`), el vecino intacto, y `ps[2].x` atrapa. Espera `3 35 5 12 77` y el trap; con 0.45.1 no atrapa (imprime un valor más, luego `99`, y sale 0).
  - `struct_arr_bound_arg.lap` (`sum(ps[2])`), `struct_arr_bound_let.lap` (`let u: P = ps[3]`), `struct_arr_bound_store.lap` (`ps[2] = q`): esperan un valor y el trap; con 0.45.1 siguen (y el último puede pisar el local anterior).
  - `struct_arr_bound_loop.lap`: `while (i < 4)` sobre `[P; 2]`; espera `3` y el trap en `i = 2`. Con 0.45.1, a `-O2` el bucle no tenía comprobación (visto en el asm) y a `-O0` comparaba con 4.
  - `struct_arr_bound_field.lap`: escrituras de campo `u8`, `i32`, anidado e `i64` en el índice 1 (espera `22` y `123`) y `ps[2].y = 9` atrapa. Con 0.45.1 esa escritura no tiene comprobación.
  - `struct_lit_zero.lap`: antes de cada literal, otra función pone en `0xFF` los mismos bytes de la pila; cada campo no nombrado debe ser 0 (`let`, `let` sin tipo, elementos de un literal de arreglo, anidado, `packed` de 3 bytes, argumento, `return`). Con 0.45.1, por el asm, los de `let` y de elemento leen -1 (255 en el `u8`).
- **Ejecutado en esta Mac, en QEMU** (`tests/memfix/run.sh`, `--flat 0x8000`, `--checked`, `-O0` y `-O2`): `tests/memfix/kernel_struct.lap` (cada forma en rango, campos no nombrados en cero sobre una pila sucia, y después `ps[2].x`) y `tests/memfix/kernel_struct_store.lap` (escrituras de campo en rango y después `ps[2].y = 9`). Con esta versión: COM1 dice `MEMOK` y nada más (la comprobación cae en `syscall`, que en el kernel falla). Con 0.45.1: `FAIL06LEAK` (el literal no estaba en cero y el acceso fuera de rango pasó) y `MEMOKLEAK`. Con el commit del hallazgo 10 sin el del 11, `kernel_struct_store` todavía dice `MEMOKLEAK`.
- Errores: `tests/errors/memfix_arg_type.lap` (7 mensajes), con `.err` generado por el compilador y revisado; `tests/memfix/run.sh` lo rechaza en nativo `-O0`/`-O2`, `--nasm`, `-c`, `--freestanding` y `--flat` con el mismo primer mensaje y línea, sin dejar archivos. Ningún otro `.err` cambia.
- `-S` (`-O0` y `-O2`) de los 606 programas de `tests/` y `examples/` que ya estaban, contra el compilador de 0.45.1 (antes de cambiar `LANG_VERSION`, que está en la primera línea del asm): cambian 45, todos por estos arreglos, y cada índice que usan está dentro del largo (revisado a mano), así que ninguna salida esperada cambia:
  - límite nuevo (10): `tests/lang/o2_stride_oob.lap` (el trap llega en `i = 4` y no en `i = 12`; la salida es la misma), `packed_idt.lap`, `struct_arg_place.lap`, `struct_assign.lap`, `tests/memfix/kernel.lap`, `tests/test_bug10_debug.lap`, `test_field_access_bug.lap`, `test_parser_debug.lap`, `test_simple_vs_complex.lap`, y `test_strcpy.lap` (`&buffer[0]` de un arreglo de un literal sin tipo se comparaba con 10 / 8 = 1, ahora con 10);
  - escritura de campo con comprobación nueva en un arreglo local (11): `tests/lang/o2_stride.lap`, `packed_idt.lap`, `ptr_field_index.lap`, `struct_arg_place.lap`, `struct_assign.lap`, `tests/memfix/kernel.lap`, `tests/test_bug10_debug.lap`, `test_bug10_minimal.lap`, `test_bug10_step2.lap`, `test_bug10_step3.lap`, `test_field_access_bug.lap`, `test_parser_debug.lap`, `test_parser_pass.lap`, `test_pointer_field_bug.lap`, `test_simple_vs_complex.lap`;
  - escritura de campo de un arreglo global de structs por el camino común, sin comprobación nueva (11): `examples/lowlat/book.lap`, `match.lap`, `pool.lap` y sus copias en `examples/lowlat/bench/` (no se midió su velocidad), `tests/lang/field_atomic.lap`, `o2_ix12.lap`, `o2_mem.lap`, `o2_outline.lap`, `queues.lap`; y las imágenes `tests/flat/min_kernel.lap`, `tests/usermode/kernel.lap`, `tests/ctx/kernel.lap` (goldens de bytes, arriba);
  - literal en cero (12): `examples/fib_pairs.lap`, `examples/structs_complete.lap`, `tests/lang/arr_lit_narrow.lap`, `generic.lap`, `modules.lap` y `parts/mod_a.lap`, `mod_b.lap`, `mod_c.lap`, `ptr_return.lap`, `struct_arg_lit.lap`, `struct_arg_place.lap`, `struct_by_value.lap`, `struct_pointer_param.lap`, `struct_str.lap`, `trait.lap`, `tests/memfix/kernel.lap`, `tests/sret/kernel_field.lap`, `tests/test_struct_math.lap`, `test_struct_point.lap`. Solo se agregan las escrituras en cero, salvo un temporal de 3 bytes de `struct_arg_lit.lap` y `tests/memfix/kernel.lap`, que se pone en cero con `word` + `byte` y no con un qword.

  Deja de compilar solo `tests/test_parser_pass.lap` en su forma anterior (R2).
- `gcc -O2 -Wall -Werror` y `clang -O2 -Wall -Werror` sin advertencias en cada commit (en esta Mac `gcc` es el clang de Apple). La suite en esta Mac: los dos fallos de siempre (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`: codificación del nasm 3.02 instalado; con 0.45.1 fallan igual).
- **Verificado en Linux** (Debian, gcc 14.2 `-O2 -Wall -Werror` sin advertencias): `tests/run_tests.sh` 672 pasan, 0 fallan (`tests/memfix`: 170 comprobaciones); `--nasm` 255 y 0; `--native` 252 y 0 (3 omitidos, como antes). Cada programa nuevo de `tests/lang/` falla con 0.45.1 y pasa con 0.45.2 a `-O0` y `-O2`, ejecutado; `tests/errors/memfix_arg_type.lap` compila con 0.45.1 y da sus 7 errores con 0.45.2. Los tres goldens de bytes regenerados (`min_kernel`, `usermode/kernel`, `ctx/kernel`) coinciden con el nasm de Linux. Con `--freestanding` y `--flat` también cambia el `-S` de `tests/pic/kernel.lap` y `tests/stackprobe/flat/kernel.lap`, por la misma escritura de campo de un arreglo global de structs (`pairs`, `idt`) por el camino común.
- `tools/selfhost/corpus.txt` se regeneró con `tools/selfhost/corpus-list.sh`: pasa de 245 a 252 programas (los siete `tests/lang/` nuevos). `tests/memfix/` queda fuera de las listas, como antes.

### Pendiente
- La otra mitad de R2 (`==` entre structs compara direcciones), R3 y SEC-2.
- Un arreglo global y un campo `[T; N]` no comprueban el índice, para ningún tipo de elemento (como antes; documentado).
- Hallazgos nuevos vistos en este cambio, no corregidos: `&P { ... }` (dirección de un literal) compila sin emitir la dirección (el valor es lo que haya en `rax`); `a[i].x = v` con `a` arreglo de enteros compila y no escribe nada; `h.ps[i].y = v` con `ps: [P; N]` campo es `the assignment target is not assignable: the expression has type P, not a pointer`; el mensaje `the initializer of global 'g' is not a constant expression: a struct literal` no dice cómo corregir.

## [0.45.1] - 2026-11-10

Parche: **nada corrompe memoria en silencio** en los casos que LapageriaOS reportó (sigue en 0.44.7 por los dos primeros) y en los hallazgos 1 y 9 de [DESIGN_SELFHOST_S1.md](docs/DESIGN_SELFHOST_S1.md) §7. Cada caso se arregló; las formas que no se soportan pasaron a ser error de compilación con `archivo:línea:col` y el modo de escribirlas.

### Fixed
- **Un literal de struct como argumento pisaba otros locales.** `sum(P { x: 3, y: 4 })` armaba el literal sobre el último local declarado: en Linux, con `keep = 77` y `other = 55` declarados antes, imprimía `7 / 4 / 3` a `-O0`. Ahora se arma en un temporal en cero del frame del llamador (como `return T { ... }`) y se pasa su dirección; un campo que el literal no nombra es 0. Solo `let x: T = T { ... }` arma el literal en el local que declara; en cualquier otro lugar donde un literal sea un valor se usa un temporal propio.
- **Un struct por valor desde un campo, un global o `*q` se pasaba como dirección falsa.** `sum(r.a)` cargaba el primer qword de `r.a` y lo pasaba como la dirección del struct (en Linux, segfault a `-O0` y `-O2`); lo mismo `sum(w.r.a)`, `sum(q->a)`, `sum(g)` con `g` global, `sum(g.a)` y `sum(*q)`. Ahora pasan la dirección de sus bytes. `sum(arr[i])`, `sum(s[i])`, `sum(x.two[i])` y `sum(f())` ya eran correctos y no cambian. Un campo struct de un literal (`R { a: g }`, `R { a: r.a }`, `R { a: *q }`, `R { a: f() }`) se copia con su tamaño exacto: antes un global no se copiaba, un local `packed` de tamaño impar se copiaba en qwords enteros sobre el campo siguiente y lo demás guardaba su dirección.
- **`p->campo[i]` como valor tiraba al compilador** (rc 139, [SELFHOST_S0.md](docs/SELFHOST_S0.md) §3.4): el objeto del campo es `*p`, sin nombre, y se buscaba ese nombre. Ahora lee lo mismo que `p.campo[i]`, con el ancho del apuntado (`*u8`, `*i16`, `*i64`, `*Struct`), en `return`, `let c = ...`, expresiones y bucles; `p->campo[i].y` lee el campo del elemento. La escritura no cambió. **Ya no bloquea S2.**
- **`&a[i]` de un arreglo local** se comparaba con su cantidad de slots / 8 (0 para menos de 8 elementos: `&arr[1]` terminaba con `Array bounds error` en hosted) y avanzaba 8 bytes por elemento también en `[u8; N]`, `[i16; N]` y `[i32; N]`. Ahora se compara con el largo declarado (fuera de rango sigue terminando el programa) y avanza por el tamaño del elemento. Otras formas que daban una dirección falsa sin aviso: `&p[i]` con `p: *T` local o parámetro (era el slot de `p` más `i` qwords; ahora `p + i` elementos), y `&g[i]` con `g: *T` global, `&p->f[i]`, `&x.f[i]` con `f` puntero y `&x.a[i]` con `a: [T; N]`, que no emitían nada (el valor era lo que hubiera en `rax`).
- **El literal de un arreglo local** guardaba un qword por elemento en `i * 8` y `a[i]` lee en `i * sizeof(T)`: `let b: [u8; 3] = [97, 98, 99]` daba `97 0 0`. Ahora cada elemento va en su lugar con su ancho, y un elemento struct se arma o se copia. Con N valores los qwords quedaban dentro del arreglo (el frame reserva 8 bytes por elemento); lo que escribía fuera eran más valores que elementos, que ahora es error. El literal global ya era correcto.
- `p->f[i].y` (un campo de un elemento a través de un campo puntero) devolvía la dirección del elemento; ahora lee el campo.

### Errors (antes compilaban y corrompían o daban basura)
- `let p: P = Q { ... }`: `expected P, found Q` (escribía los bytes de `Q` sobre `p` y lo que le seguía).
- Un campo struct de otro tipo en un literal: `field 'a' of R: expected P, found Q`.
- Leer un campo de un literal (`P { ... }.x`): `a field of a struct literal cannot be read; use a local: let t: P = ...; t.x` (antes era la dirección del literal, armado sobre el último local).
- Un literal de struct como argumento en una función `naked` o `bits 16/32` (sin frame): `this struct literal cannot be passed as an argument; pass a local: let t: P = ...; f(t)`. En una llamada `ms64` el literal se rechaza con el mensaje de siempre de `ms64`.
- Más valores que elementos: `3 values for an array of 2 elements`.
- Un literal de arreglo fuera de `let a: [T; N] = [...]` (por ejemplo como argumento): `an array literal is a value only in 'let a: [T; N] = [...]'; declare the array first` (guardaba sus valores en el último local).
- `&x[i]` de algo que no es arreglo ni puntero: `cannot take the address of an element: 'x' is not an array or a pointer` (o `...: the expression has type i64, not a pointer`).
- `g->f[i]` con `g` un puntero global: el error de siempre de `->` (`'->f' needs a variable of pointer-to-struct type on the left`), como `g->n`; antes era el segfault del compilador.

### Tests
- Programas nuevos con golden **escrito a mano** (no se ejecutaron en esta máquina, macOS; los corre `tests/run_tests.sh` en Linux): `tests/lang/struct_arg_lit.lap`, `struct_arg_place.lap`, `ptr_field_index.lap`, `addr_elem.lap`, `addr_elem_oob.lap` (termina con `Array bounds error` en el índice 3 de un `[u8; 3]`) y `arr_lit_narrow.lap`. Con 0.45.0 cada uno falla: los dos primeros dan otros valores o caen, `ptr_field_index.lap` y `struct_arg_place.lap` tiran al compilador, `addr_elem*.lap` terminan antes con `Array bounds error`, `arr_lit_narrow.lap` imprime 0 donde va 98. `tests/lang/slice_return.lap` vuelve a `view(&arr[0], 3)` (su salida no cambia; con 0.45.0 termina con `Array bounds error`).
- Verificado después en Linux (Debian, gcc 14.2 `-O2 -Wall -Werror` sin advertencias): cada programa nuevo de `tests/lang/` falla con 0.45.0 (salida distinta o el compilador cae) y pasa con 0.45.1 a `-O0` y `-O2`, con `tests/run_tests.sh`, `--nasm` y `--native`. El golden de `addr_elem_oob.lap` se ajustó al mensaje real del trap, que sale como `Array bounds error\` sin salto de línea (igual que en `o2_stride_oob.lap`).
- Errores: `tests/errors/memfix_*.lap` (6), con `.err` generados por el compilador y revisados.
- **`tests/memfix/run.sh`** (sección 4m de `tests/run_tests.sh`): cada `memfix_*.lap` se rechaza en nativo `-O0`/`-O2`, `--nasm`, `-c`, `--freestanding` y `--flat` con el mismo mensaje y línea, sin dejar archivos; los programas de `tests/memfix/progs.txt` compilan en nativo, `-c` y `-S` (que `nasm` acepta) a `-O0` y `-O2`. **QEMU ejecuta en esta Mac** `tests/memfix/kernel.lap` (36 comprobaciones de los cinco puntos) y `tests/memfix/kernel_addr.lap` (`&a[i]`, también con `--checked`, que compila los límites) en `--flat 0x8000` a `-O0` y `-O2`: `MEMOK` por COM1. Control negativo con el compilador de 0.45.0: `kernel.lap` no compila (segfault); sin las líneas de `p->f[i]`, 24 de las 36 comprobaciones fallan; `kernel_addr.lap` falla 7 de 9 y con `--checked` no imprime nada (cae en la comprobación de límites). Es el generador freestanding; las optimizaciones de hosted `-O2` solo se revisaron en el asm.
- `-S` (`-O0` y `-O2`) de los programas de `tests/` y `examples/` contra el compilador de 0.45.0: igual salvo `tests/lang/str.lap`, `tests/lang/generic.lap` y `tests/flat/str.lap` (sus literales de arreglo `u8`/`i32`; la salida de los dos primeros no cambia) y `tests/lang/slice_return.lap` (`&arr[0]`). Con `--freestanding`, solo `tests/flat/str.lap`. El golden de bytes `tests/expected/flat/str.hex` se regeneró: cambian esos stores (`88 45 xx`, `mov byte`) y el corrimiento.
- `tools/selfhost/corpus.txt` pasa de 239 a 245 programas. `tests/memfix/` queda fuera de las listas de programas (como `tests/sret/`).
- `gcc -O2 -Wall -Werror` y `clang -O2 -Wall -Werror` sin advertencias en cada commit (en esta Mac `gcc` es el clang de Apple). La suite en esta Mac: los dos fallos de siempre (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`: codificación del nasm 3.02 instalado; los bytes del compilador son los de 0.45.0).

### Pendiente
- El tipo de un argumento struct no se compara con el del parámetro (`sum(q)` con otro struct, `sum(5)`): el llamado lee fuera del valor, no escribe. Es R2 de SEC-1.
- Punto 6 (DESIGN_SELFHOST_S1 §7, hallazgo 7): un struct de tamaño impar sigue desalineando los slots siguientes del frame. No es corrupción; arreglarlo cambia el frame y el `-S` de todo programa que tenga uno.
- Hallazgos 4, 5 y 6 de S1 §7 (`x.y` sobre algo que no es struct, nombres de función que son palabras de nasm, `0 - 3` como `i16`), SEC-1 y SEC-2.
- Hallazgos nuevos (DESIGN_SELFHOST_S1 §7, 10–14), vistos en el asm y no corregidos: en hosted, `ps[i]` de un arreglo local de structs se compara con su cantidad de slots y no con su largo (`[P; 2]` de 16 bytes acepta `i = 3`: lee o escribe fuera sin terminar el programa), y `ps[i].y = v` no se compara con nada. Un literal de struct en `let` no pone en cero los campos que no nombra.

## [0.45.0] - 2026-11-10

Fase S1 del autoalojamiento ([docs/DESIGN_SELFHOST_S1.md](docs/DESIGN_SELFHOST_S1.md)): un `str` / `[]T` se devuelve y es campo de struct. Antes, un arreglo que la fase necesitaba: devolver un struct por valor devolvía una dirección del frame muerto.

### Fixed
- **Devolver un struct por valor.** `return p` de un struct local dejaba en `rax` la dirección de su slot (`lea rax, [rbp-8]`, `leave`, `ret`) y el llamador leía memoria muerta: `tests/test_struct_return.lap` imprimía `7` cuatro veces en Linux, a `-O0` y a `-O2`, y su golden lo había guardado (DESIGN_SECURITY §2.7 punto 4, confirmado al ejecutarlo en Linux). Ahora usa la ABI del enum: el llamador pasa el destino en `rdi`, los argumentos se corren a `rsi`..`r9` y `[rbp+16]`, y el callee copia exactamente `sizeof` bytes y deja esa dirección en `rax`. El destino es el slot del `let` (`let p = f()` toma el struct de la llamada), un temporal del llamador (asignación a un local, campo, elemento o global; argumento; `f().x`; llamada suelta) o el destino propio en `return f()`. `return` copia desde un local, parámetro, global, campo, elemento, `*q` o un literal; caer al final deja ceros. El golden de `tests/test_struct_return.out` se reescribió a mano: 10, 20, 99, 88.
- Errores nuevos alrededor de eso: otro struct o un entero en el `return` (`return value: expected P, found Q`), `return;` (`return needs a 'P' value`), un struct devuelto desde una función que no lo declara (`return value: expected i64, found P; a struct is returned by value only from '-> P'`: sería una dirección del frame), `-> P` en `naked`/`interrupt`/`syscall`/`bits 16`/`bits 32` y en `ms64 fn`, `f().z` sin ese campo y `n().x` con `n` que devuelve un entero (antes no emitía nada).

### Added
- **`-> str` y `-> []T`** (antes `a slice cannot be returned`), con el mismo puntero oculto (16 bytes). `return` toma un slice, un arreglo global, un literal, un rango, `slice(p, n)`, un campo o una llamada (que escribe directo en el destino del llamador). El llamador lo recibe en `let s: str = f()`, `s = f()`, un argumento, `f().len`, `f().ptr`, `f()[i]` (lectura y escritura, con la comprobación de límites de un local), `print(f())`, `for x in f()` y `==`. Caer al final deja puntero nulo y largo 0.
- **Una vista del frame del callee no se devuelve:** `return a` con un arreglo local, un slice local que vio un arreglo local, un `vec` local o `&local` (por `let`, rango o asignación), y `slice(&x, n)`, son errores con el nombre. Lo que no se detecta (una vista guardada en un campo o un global, un puntero local a `slice()`) está en DESIGN_SELFHOST_S1 §3.
- **`str` / `[]T` como campo de struct** (antes `a slice cannot be a struct field`): 16 bytes alineados a 8 (1 en `packed`). `.len`, `.ptr`, `[i]` comprobado (lectura y escritura), `[i].campo` con elementos struct, asignación desde todo lo que acepta un `let` de slice, literal de struct, paso por valor, retorno, `print`, `for in`, copia del struct entero, `sizeof`/`offsetof`, en locales, parámetros, globales, arreglos y slices de structs y a través de `p.f` / `p->f`. Errores: `a slice is not a scalar; read .ptr or .len`, `slice field 'len' is read-only`, `volatile cannot apply to a slice`, `a slice element cannot be an enum`.
- **`==` y `!=` con un campo o una llamada** de un lado y otro `str`/`[]u8`: compara largo y bytes como entre dos nombres, por una rutina `__slice_eq` que se emite una vez y solo si el programa la usa. `==` entre dos structs no cambió: compara direcciones (SEC-1, no implementado).
- `docs/DESIGN_SELFHOST_S1.md`: ABI (por qué el puntero oculto y no `rax:rdx`: ya existía y cubre los tres tipos; no se midió), vistas detectadas y no detectadas, campos, pruebas y hallazgos.

### Tests
- `tests/lang/struct_return.lap`, `tests/lang/slice_return.lap`, `tests/lang/struct_str.lap`, con su golden **escrito a mano** (no se ejecutaron en esta máquina, macOS; los corre `tests/run_tests.sh` en Linux). Después se ejecutaron en Linux (Debian, gcc 14.2): los cuatro goldens coinciden a `-O0` y `-O2` con `tests/run_tests.sh`, `--nasm` y `--native`: structs chicos y grandes con campos de 1, 2, 4 y 8 bytes, seis argumentos, llamadas anidadas, recursión, el resultado usado dos veces y después de otra llamada que pisa la pila, asignación a local/campo/elemento/global, un `packed struct` de 3 bytes en un arreglo; slices desde literal, rango, global, `slice()`, reenvío; campos `str` y `[]i64` en todas las formas de arriba.
- Errores: `tests/errors/sret_*.lap` (14), `slice_ret_vec.lap` y `slice_field.lap`, con `.err` generados por el compilador y revisados. `str_ret.lap` sigue siendo error con el mensaje nuevo (`return value: expected []u8, found i64`); en `slice.lap` el campo `[]i64` pasó a `[str; 2]` (sigue siendo error).
- **`tests/sret/run.sh`** (sección 4l de `tests/run_tests.sh`): cada `tests/errors/sret_*.lap` se rechaza en nativo `-O0`/`-O2`, `--nasm`, `-c`, `--freestanding` y `--flat` con el mismo primer mensaje y línea y sin dejar archivos; los programas de `tests/sret/progs.txt` se construyen en nativo, `-c` y `-S` (que `nasm` acepta); y **QEMU ejecuta en esta Mac** `tests/sret/kernel.lap` (30 comprobaciones de retorno de struct y de slice) y `tests/sret/kernel_field.lap` (14 de campos, incluido `__slice_eq`) en `--flat 0x8000` a `-O0` y `-O2`: `SRET` por COM1. Control negativo: una versión recortada del primer kernel imprime `FAIL01` con 0.44.8. Son el generador freestanding; las optimizaciones de hosted `-O2` solo se revisaron en el asm.
- `tests/sret/` queda fuera del corpus de `tests/run_tests.sh`, `tools/native/corpus.sh`, `tests/x64/run_text.sh` y `tools/selfhost/corpus-list.sh`. `tools/selfhost/corpus.txt` pasa de 236 a 239 programas (los tres de arriba).
- El texto `-S` (`-O0` y `-O2`) de los 620 pares programa/nivel de `tests/` y `examples/` que compilan con 0.44.8 y con 0.45.0 es idéntico salvo la línea de versión y `tests/test_struct_return.lap`, que es el arreglo.
- `gcc -O2 -Wall -Werror` y `clang -O2 -Wall -Werror` sin advertencias (en esta Mac `gcc` es el clang de Apple). La suite en esta Mac: los mismos dos fallos que en 0.44.8 (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`: codificación del nasm instalado).

### Pendiente
- Hallazgos vistos y no corregidos (DESIGN_SELFHOST_S1 §7): un literal de `[u8; N]` local se guarda con paso 8 y se lee con paso 1; un literal de struct pasado como argumento escribe sobre los últimos locales; un campo struct pasado por valor pasa su contenido como dirección; `x.y` sobre algo que no es struct no emite nada; una función llamada `word` (o otra palabra de NASM) rompe el camino de nasm; `-O0` y `-O2` tipan distinto `0 - 3` como argumento `i16`; `&a[i]` de un arreglo local da `Array bounds error` en hosted (también en 0.44.8).
- Una llamada por puntero a función que devuelve un struct o un slice no pasa destino (no se comprueba, igual que con un enum). Con C, la ABI solo coincide para structs de más de 16 bytes.
- Siguen sin hacerse SEC-1, SEC-2 y el segfault de `p->campo[i]` del bootstrap.

## [0.44.8] - 2026-11-05

Pedido de LapageriaOS / AtomicOS (HR-01 punto 3): no había forma de producir una aplicación EFI. El stub UEFI se compilaba con `--flat 0x1000` y un `src/uefi/pe.asm` (nasm) le ponía las cabeceras. Desde 0.44.7 `--flat --pic` deja una imagen sin direcciones absolutas y desde 0.44.6 existe `ms64 fn`; con eso el compilador puede escribir el archivo PE32+ él mismo.

### Added
- **`--pe-efi`**: el compilador escribe un PE32+ que un firmware UEFI x86-64 carga como aplicación: Machine 0x8664, magia 0x20B, Subsystem 10 (EFI application), ImageBase 0x140000000, SectionAlignment 0x1000, FileAlignment 0x200, SizeOfHeaders 0x200, NX_COMPAT, marca de tiempo 0 (dos compilaciones dan los mismos bytes), sin tabla de símbolos. Secciones, cada una en su página y solo las que tienen contenido: `.text` (RVA 0x1000, lectura y ejecución), `.data` (cadenas, globales con valor, bloques `data`; lectura y escritura), `.bss` (solo tamaño en el archivo; lectura y escritura) y `.reloc` (lectura, descartable). Ninguna sección es escribible y ejecutable a la vez.
- **Decisiones**: `--pe-efi` implica `--freestanding`, `--pic` y una imagen plana con el texto en el RVA 0x1000 (`--flat 0x1000 --pic`), así que valen todas las reglas y mensajes de `--pic`. La entrada es `ms64 fn _start(image: i64, st: *u64) -> i64` (`rcx` el manejador de la imagen, `rdx` la tabla del sistema; el resultado es el EFI_STATUS; hasta dos parámetros); el thunk de la `ms64 fn` es lo primero de `.text`, así que AddressOfEntryPoint es 0x1000. El directorio `.reloc` es un bloque válido para la página del texto sin entradas que muevan nada (dos de relleno, 12 bytes): el código no tiene direcciones absolutas. La salida por omisión es `a.efi`.
- **`.data` y `.bss` en su propia página** (`section .data align=4096`, `section .bss align=4096`) solo con `--pe-efi`; el RVA de cada etiqueta es la dirección que nasm usó, por eso el código RIP-relativo llega a sus datos donde el firmware ponga la imagen.
- **Errores con archivo:línea:columna y sin archivo de salida**: sin `_start` (`--pe-efi needs a function named _start ...`), `_start` que no es `ms64 fn` (o es `naked`/`bits`), `_start` con más de dos parámetros, una sección con nombre que no sea `.text`, `.data` o `.bss`, y todo lo que `--pic` ya rechaza (global con la dirección de una cadena, dirección absoluta en un bloque `data`, etiqueta como inmediato en `asm()`, función `bits 16/32`); en ese último caso el mensaje de `bits` dice "a PE image is 64-bit code only" en vez de "build it without --pic".
- **Combinaciones**: `--pe-efi` con `--flat`, `--boot`, `--elf`, `--axe1`, `--axe2`, `-c`, `--sizes` o `--native` es error (`--pe-efi cannot be combined with ...`, salida 2). `-S` vale: escribe el asm de la imagen (`org 0x1000`, `default rel`, `.data` y `.bss` en páginas), no un PE. `--nasm` se acepta y no cambia nada (el PE se arma igual, con `nasm -f bin`; los bytes son los mismos); `-O0`, `-O1`, `-O2`, `--checked` y varios archivos en una imagen valen.

### Tests
- `tests/efi/app.lap`: aplicación que valida la tabla del sistema (firma `IBI SYST`, manejador distinto de cero), lee y escribe un global de `.data`, uno de `.bss`, un arreglo, una cadena y un bloque `data` de UTF-16, escribe `EFI-CONOUT` con `ConOut->OutputString` (llamada por una variable `ms64 fn`), escribe `EFI-OK` (o `EFI-FAIL` y el número de la primera comprobación que falla) por COM1 y termina con `RuntimeServices->ResetSystem(EfiResetShutdown)`.
- `tests/efi/pecheck.c`: verificador en C que lee solo el archivo (firmas MZ y PE, Machine, magia, subsistema, alineaciones, tamaños, tabla de secciones en orden y sin solaparse, datos crudos dentro del archivo, ninguna sección escribible y ejecutable, entrada dentro de una sección de código, directorio de reubicaciones con bloques que suman). `objdump -p` de esta máquina (lee `coff-x86-64`) se usa como segunda opinión cuando lee PE32+.
- `tests/efi/run.sh` (sección 4k de `tests/run_tests.sh`): reglas de opciones (9 combinaciones), `-S`, `tests/errors/pe_*.lap` a -O0 y -O2 con mensaje y posición, estructura de `app.lap` a -O0, -O2 y `--nasm` (mismos bytes entre `--nasm` y el modo por omisión, y entre dos compilaciones), **17 mutaciones** de una cabecera hechas a propósito (subsistema 3 y 11, Machine i386, magia PE32, firmas PE y MZ, entrada fuera de las secciones y en la página de datos, SizeOfImage pequeño, alineaciones 0x800 y 0x300, `.text` escribible, RVA fuera de página, RELOCS_STRIPPED, directorio `.reloc` vacío, datos crudos fuera del archivo, PointerToRawData sin alinear): cada una debe fallar en `pecheck`.
- **QEMU con OVMF** (`-machine q35`, pflash con `edk2-x86_64-code.fd` y `edk2-i386-vars.fd` del qemu de Homebrew; en Debian/Ubuntu el paquete `ovmf`, `/usr/share/OVMF`; o `OVMF_CODE`/`OVMF_VARS`): el archivo es `EFI/BOOT/BOOTX64.EFI` de un directorio FAT; a -O0 y -O2 el COM1 muestra `EFI-OK`, la consola muestra `EFI-CONOUT` y QEMU termina solo por el `ResetSystem`. La mutación (subsistema 3) no se ejecuta. Sin qemu u OVMF esa parte se omite; con `CMP_REQUIRE=1` es un error. El flujo de CI instala `ovmf`.
- `tests/errors/pe_*.lap` (8, con `// flags: --pe-efi` y su `.err`, generado por el compilador y revisado a mano): `pe_no_entry`, `pe_entry_sysv`, `pe_entry_params`, `pe_section`, `pe_global_string`, `pe_data_abs`, `pe_bits32`, `pe_asm_abs`.
- `tests/efi/` queda fuera del corpus de `tests/run_tests.sh`, `tools/native/corpus.sh` y `tests/x64/run_text.sh`.
- Sin `--pe-efi` el código no cambió: el asm (`-S`; `-O0`, `-O2`, `--freestanding -O2`, `--flat 0x8000 -O2` y `--flat 0x10000 --pic -O2`) de los 803 pares programa/modo de `tests/` y `examples/` que compilan (3398 archivos comparados con los de 0.44.7, incluidos los mensajes de los que no compilan) es idéntico, salvo la línea de versión.
- Programas mínimos probados a mano con `pecheck` a -O0, -O1 y -O2: solo texto (2 secciones), solo `.bss` (3), `.data` y un `align(4096)` en `.bss` (4), y dos archivos en una imagen.
- Ninguna salida esperada escrita a mano: los `.err` los generó el compilador.
- `gcc -O2 -Wall -Werror` sin advertencias.

### Pendiente
- Solo se probó con OVMF de QEMU (edk2) en TCG, no en hardware ni con otros firmwares; no hay Secure Boot (el archivo no está firmado).
- Sin tabla de importaciones, recursos ni directorio de depuración; sin aplicaciones IA32 ni ARM; las estructuras y GUIDs del firmware las declara el programa.
- Un global que guarde la dirección de otro sigue sin poder iniciarse (hereda la regla de `--pic`).
- En esta máquina `tests/flat/generic.lap` y otras comparaciones de bytes de `--flat` fallan por la versión de nasm instalada (3.02 codifica distinto `movsxd`/`cdqe`); los bytes del compilador son idénticos a los de 0.44.7.

## [Sin versión]

### Docs
- **Seguridad** (`docs/DESIGN_SECURITY.md`, enlazado desde el README): a partir del fallo SSHole (CVE-2026-123158), estado verificado de 0.44.8 (descartar un `Result` compila sin aviso; `==` sobre `str` sale temprano; no hay comparación de tiempo constante; `==` entre structs compara direcciones; centinelas del runtime como `/` por cero = 0) y reglas propuestas R1–R6 con su fase respecto de S0–S5. Hallazgos documentados y no corregidos: `malloc` compara `mmap` contra -1 y no contra `-errno`, un argumento struct de otro tipo pasa sin error, devolver un struct local devuelve la dirección de su frame (el golden de `tests/test_struct_return.lap` guarda esa basura) y el bootstrap cae de forma intermitente (segfault o SIGBUS, según la corrida) con un `slice()` y `==` sobre él dentro de un brazo de `match`. Solo documentación: no cambia el compilador ni `LANG_VERSION`.
- **Autoalojamiento, fase S0** (`docs/SELFHOST_S0.md`, actualiza `docs/DESIGN_SELFHOST.md` §2, §3, §4 y §6): inventario de `copihue.c` por bloques de líneas y orden de portado (el chequeo de tipos, la monomorfización y la generación son un solo bloque, no pasadas separadas); corpus de igualdad de 236 programas × `-O0`/`-O2` (ELF byte a byte); lista cerrada de huecos de S1 (devolver `str`/`[]T` y `str`/`[]T` como campo; `vec` en structs queda fuera y se cubre con un `Vec<T>` genérico); hallazgos de sondas de compilación, entre ellos que `p->campo[i]` como valor hace caer al bootstrap C con segfault (no corregido: solo documentación). `tools/selfhost/corpus-list.sh` y `tools/selfhost/corpus.txt` son solo el listado del corpus. Sin cambios en el compilador ni en `LANG_VERSION`.
- `docs/DESIGN_SELFHOST.md`: plan de autoalojamiento (Copihue se compila a sí mismo, sin C, `nasm` ni `ld` en el camino hosted), aprobado el 2026-11-05. Fases S0 (inventario, corpus de igualdad y huecos del lenguaje) a S5 (C solo como arranque). Enlazado desde el README. Sin cambios en el compilador.

## [0.44.7] - 2026-11-05

Pedido de LapageriaOS / AtomicOS (HR-01 punto 5, HR-02 puntos 2 y 4): un stub UEFI compilado con `--flat 0x1000` lo carga el firmware en una dirección que no se conoce al compilar. Las globales y las cadenas de Copihue se direccionaban en absoluto (`mov rax, str_0`, `[g]` con la dirección de `org`), así que el stub no podía usarlas y alcanzaba `data` con `lea reg, [rel etiqueta]` desde `asm()`, con un `naked fn` de una línea por símbolo.

### Added
- **`--pic` (con `--flat`)**: el código generado no usa ninguna dirección absoluta de un símbolo de la imagen. Se emite `default rel` después de `org`, de modo que `[g]`, `[g+8]`, `[blob]`, `jmp [tabla]` son relativos a RIP, y la dirección de una etiqueta en un registro sale `lea reg, [rel etiqueta]` en lugar de `mov reg, etiqueta`: cadenas literales, un nombre de `data` o de función usado como valor, `bss_start()`/`bss_end()`, `section_start()`/`section_end()`. `&global`, `&bloque`, `&f` (también el adaptador de una `ms64 fn`) y las llamadas por puntero ya eran `lea reg, [etiqueta]` y quedan relativos por `default rel`. Las direcciones literales (`*(0xB8000 as *u8)`) siguen absolutas a propósito y nasm no avisa de ellas con `--pic`.
- **Revisión del ensamblador generado.** Con `--pic` el compilador relee su propio asm antes de ensamblar y rechaza `mov r, etiqueta`, `push etiqueta`, `[etiqueta + reg]`, `[abs etiqueta]` y `dq etiqueta` (la diferencia de dos etiquetas se acepta: no se mueve con la imagen). Una línea que viene de un `asm("...")` se informa en esa llamada, con archivo:línea:columna; cualquier otra es `internal: --pic left an absolute address ...` (un error del compilador).
- **`&local` en `--flat`** (`HandleProtocol(h, guid, &x)`): confirmado con y sin `--pic`; es `lea rax, [rbp-N]` y no depende de la dirección de carga. Está en `tests/pic/kernel.lap` (`set_out(&x, 42)`, `set_out(&counter, 99)`).
- **Errores de Copihue, con archivo:línea:columna y sin archivo de salida, para lo que necesitaría relocación en carga:** un global cuyo inicializador es la dirección de una cadena o de otro global (`let s: *u8 = "texto";`, `let v: []i64 = nums;`, `let s = "texto";`); un operando de `data` que es la dirección de una etiqueta (`dd gdt`); una función `bits 16` o `bits 32`; una `section "x" @ dirección`; y las etiquetas usadas como dirección en `asm()`.
- **Combinaciones.** `--pic` exige `--flat ADDR` (`--pic needs --flat <addr>`, también con `-S`, `--freestanding` y `-c`). Con `--boot`, `--elf`, `--axe1` o `--axe2` es error (la imagen se carga en una dirección que el propio formato fija). Valen `-S`, `--sizes`, `--checked`, `--nasm` (no cambia nada: `--flat` siempre pasa por nasm), `-O0`, `-O1`, `-O2` y varios archivos en una imagen. `--flat 0x10000 --pic` y `--flat 0x40000 --pic` escriben el mismo archivo.

### Tests
- `tests/pic/kernel.lap`: carga útil `--flat --pic` que limpia su `.bss` con `bss_start()`/`bss_end()`, lee y escribe escalares de `.data` y `.bss`, arreglos, un struct y un arreglo de structs, toma cadenas (`"pic"`, `"xyz"[1]`, `msg = "global"`), `&blob`, `&words` (con `dq stop - words`), `&x` y `&counter` como parámetros de salida, `&f` en un local, un global y una tabla, una variable `ms64 fn`, y compara `&_start` con la dirección donde el arnés la dejó (22 comprobaciones). Escribe `PIC` por COM1.
- `tests/pic/harness.in` y `tests/pic/run.sh` (sección 4j de `tests/run_tests.sh`): el arnés (32 bits, sin `--pic`) copia la carga útil a la dirección pedida, escribe esa dirección en 0x5000 y salta. **QEMU en esta Mac: `PIC` en 0x10000 (la base de `--flat`) y en 0x40000, a `-O0` y `-O2`.** Prueba de mutación: la misma carga compilada sin `--pic` imprime `PIC` en 0x10000 (control) y **no** lo imprime en 0x40000, a `-O0` y `-O2`. Los dos `--flat` (0x10000 y 0x40000) con `--pic` dan los mismos bytes; sin `--pic`, distintos. Una comprobación con awk, independiente de la del compilador, no encuentra ninguna etiqueta como dirección absoluta en el asm con `--pic` y sí las encuentra en el asm sin `--pic`. Las reglas de opciones (7) también están ahí. Sin `qemu-system-x86_64` y `perl` se omite la parte de QEMU; `CMP_REQUIRE=1` (la CI) lo convierte en fallo.
- `tests/errors/pic_*.lap` (6, con `// flags: --flat 0x10000 --pic` y su `.err`, generado por el compilador y revisado a mano): `pic_data_abs`, `pic_global_string`, `pic_global_slice`, `pic_bits32`, `pic_asm_abs`, `pic_section_addr`. `tests/pic/run.sh` además comprueba que esas fuentes compilan sin `--pic`.
- `tests/pic/` queda fuera del corpus de `tests/run_tests.sh`, `tools/native/corpus.sh` y `tests/x64/run_text.sh`.
- Sin `--pic` el código no cambió: el asm (`-S`; `-O0`, `-O2`, `--freestanding -O2` y `--flat 0x8000 -O2`) de los 761 pares programa/modo de `tests/` y `examples/` que compilan es idéntico byte a byte al de 0.44.6 (salvo la línea de versión); 575 no compilan en ese modo, igual que antes.
- Los programas de `tests/` y `examples/` que compilan con `--flat 0x8000` (los de `tests/flat`, `tests/freestanding`, `tests/boot`... más los que compilan con un `_start` vacío añadido: 78 pares a `-O0`/`-O2`) compilan con `--pic`, salvo los que tienen funciones `bits 16/32`, `dd etiqueta` en un `data` o una sección con `@`, que son el error esperado.
- No se escribió a mano ninguna salida esperada: los `.err` los generó el compilador.
- `gcc -O2 -Wall -Werror` sin advertencias.

### Pendiente
- No se probó contra un firmware UEFI real (OVMF) ni un `efi_main` de verdad; solo el arnés de QEMU con BIOS que copia la carga útil.
- Un global que guarde la dirección de otro (`let p: *i64 = &g;`) sigue sin poder iniciarse: se asigna en una función. Una tabla de punteros relativa (offsets sumados a la base en carga) no la genera el compilador.
- El arnés de la prueba es de 32 bits y no es `--pic`; un stub con cambio de modo debe ser otra imagen.
- Una `asm()` con `[etiqueta + reg]` es error en vez de reescribirse; el texto de `asm()` se revisa con un analizador sencillo (mnemónico, operandos, etiquetas definidas en la misma imagen).

## [0.44.6] - 2026-11-05

Pedido de LapageriaOS / AtomicOS (HR-01, punto 4, y HR-02, punto 1): llamar al firmware UEFI con la convención Microsoft x64 se hacía con tres `naked fn` y `asm()` (`efi_call2`, `efi_call4`, `_start`) y con un `efi_call` en ensamblador que movía SysV a MS y ponía el quinto argumento en `[rsp+32]`. Ahora el compilador la conoce.

### Added
- **`ms64 fn`**, modificador de función como `naked` y `bits` (en cualquier orden con ellos): `ms64 fn f(...) -> i64 { }`, la declaración adelantada `ms64 fn f(a: i64);` y `extern ms64 fn f(...);` con `-c`. Se eligió un modificador y no `extern "ms64"` porque `extern fn` ya significa "el cuerpo está en otro objeto `-c`", y `ms64` dice cómo se llama, no dónde está.
- **`ms64 fn` como tipo** de un `let` local, de un global y de un parámetro: `let f: ms64 fn = &g;`. Es un `i64` con la dirección de la función; una llamada `f(a, b, ...)` por esa variable usa la convención. En un campo de struct, en un tipo de retorno o en cualquier otro sitio es un error (`'ms64 fn' is the type of a let, a global, or a parameter only`); para llamar a un puntero guardado en un struct se lee antes en un `let f: ms64 fn`.
- **Lado llamador.** Una llamada a una `ms64 fn` o por una variable `ms64 fn` pasa los argumentos 1 a 4 en `rcx, rdx, r8, r9` y del 5 en adelante en `[rsp+32], [rsp+40], ...` al momento del `call`, reserva los 32 bytes de sombra (también con menos de cuatro argumentos), deja `rsp` múltiplo de 16 en el `call` y recoge el resultado de `rax`. El compilador no sabe cuántos `push` lleva la expresión en ese punto, así que alinea en el sitio: guarda en `r10` el bloque de argumentos ya apilados, abre debajo la zona de salida, redondea `rsp` a 16, carga los registros y la pila, guarda `r10` en una celda sobre esa zona, llama y restaura `rsp`. Los argumentos que son llamadas también se alinean. Hasta 16 argumentos.
- **Lado llamado.** Una `ms64 fn` con cuerpo recibe en `rcx, rdx, r8, r9` y `[rsp+40]...` y preserva `rdi`, `rsi`, `rbx`, `rbp` y `r12`–`r15`. El símbolo `name` es un adaptador (guarda `rbp`, `rdi`, `rsi` y `rbx`, mueve los argumentos MS a donde los lee el cuerpo, copia la pila de una función de más de seis parámetros, llama a `__ms64_name` y restaura); `__ms64_name` es el cuerpo, una función normal, igual en `-O0`, `-O2`, `--flat`, `--freestanding` y hospedado. `rbx` se guarda porque el código del compilador lo usa como temporal y la convención MS lo conserva.
- **`naked ms64 fn`**: sin adaptador y sin marco; la convención es la que ven los llamadores y los parámetros son los registros entrantes (`rcx, rdx, r8, r9`). Se permiten más de cuatro parámetros (hasta 16); del quinto en adelante no son variables, el ensamblador los lee en `[rsp+40]...`.
- Errores de Copihue, con archivo:línea:columna: struct, slice, enum o `own *T` como parámetro o argumento de una `ms64`; retorno de enum; `ms64` con `interrupt`, `syscall`, `bits 16` o `bits 32`; `ms64` repetido; cuenta de argumentos de una llamada directa. Copihue no tiene tipo flotante, así que no hay flotantes que rechazar.

### Tests
- `tests/lang/ms64_call.lap`: callees `naked ms64 fn` con `asm()` que leen `rcx, rdx, r8, r9, [rsp+40]...`, escriben en la sombra, comprueban `rsp` mod 16 == 8 a la entrada y destruyen todos los volátiles; 0, 1, 4, 5, 6 y 8 argumentos, llamadas anidadas y con una llamada como argumento, por variable local y por global; `ms64 fn` de Copihue de ida y vuelta (0, 1, 4, 5, 6, 8 y 9 argumentos, recursión, puntero como parámetro, cruce con una función SysV de 7 argumentos) y un `preserve` que llena `rdi, rsi, rbx, r13` con marcas y comprueba que vuelven. **Salida esperada escrita a mano y no ejecutada** (esta Mac no ejecuta ELF de Linux; además el programa tiene `naked` y se enlaza con `ld`); la CI la ejecuta. Los mismos valores y las mismas llamadas pasan bajo QEMU (abajo).
- `tests/lang/ms64_fn.lap`: solo funciones de Copihue, así que lo construye el ensamblador propio (sin nasm); también **salida esperada escrita a mano y no ejecutada**. Los valores se imprimen con menos de 9 dígitos.
- `tests/ms64/kernel.lap`: kernel `--flat` en QEMU con las mismas comprobaciones (28), `-O0` y `-O2`; escribe `MS64` por COM1. Pasa en esta Mac (QEMU 64 bits) a `-O0` y `-O2`. Se comprobó que detecta fallos: con `and rsp, -16` cambiado a `and rsp, -1` en el asm escribe `FAIL01`.
- `tests/errors/ms64_*.lap` (9, con su `.err`, generado por el compilador y revisado a mano).
- `tests/ms64/run.sh` (sección 4i de `tests/run_tests.sh`): los rechazos en seis modos (nativo `-O0` y `-O2`, `--nasm`, `-c`, `--freestanding`, `--flat`), las líneas de la secuencia de llamada en el asm de `ms64_fn.lap` (`-O0` y `-O2`), que `call_args.lap`, `eight_args.lap` y `hello.lap` no tienen ni `and rsp, -16` ni `__ms64_`, nasm acepta el asm, el ELF y el `-c` nativos de `ms64_fn.lap`, y QEMU (con `CMP_REQUIRE=1` es obligatorio). 88 comprobaciones aquí.
- `tests/ms64/` queda fuera del corpus de `tests/run_tests.sh`, `tools/native/corpus.sh` y `tests/x64/run_text.sh`.
- Una llamada SysV no cambió: el asm (`-S`; `-O0`, `-O2`, `--freestanding -O2` y `--flat 0x8000 -O2`) de los 752 pares programa/modo de `tests/` y `examples/` que compilan es idéntico byte a byte (salvo la línea de versión) entre el 0.44.5 (compilado de 10c8689) y el 0.44.6, y también coincide el éxito o el fallo de los demás.
- `tests/run_tests.sh` en esta Mac (Darwin): 378 pasan, 2 fallan, 3 omitidas. Los dos fallos (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`) son de esta máquina (orden de prefijos de este nasm) y los produce igual el 0.44.5: los `.bin` de ambos compiladores son idénticos.
- `gcc -O2 -Wall -Werror` sin advertencias.

### Pendiente
- No se ejecutó aquí ningún ELF de Linux: `ms64_call` y `ms64_fn` quedan para la CI. Tampoco se enlazó un `extern ms64 fn` contra otro objeto.
- Flotantes y structs por valor: Copihue no tiene flotantes, y un struct por valor es error. Un puntero de función guardado en un campo de struct se lee antes a una variable `ms64 fn`.
- Una llamada por puntero a `ms64` no comprueba la cuenta de argumentos (como cualquier llamada por variable).
- Un `efi_main` real (arranque, `SystemTable`, `AllocatePages` contra firmware) no se probó; solo el contrato de registros, pila, sombra y alineación.

## [0.44.5] - 2026-11-05

Pedido de LapageriaOS / AtomicOS (HR-01, punto 2): `let ahci_port: i64 = 0 - 1;` compilaba en Copihue y fallaba en nasm con ``symbol `ahci_port' not defined``. El inicializador de un global solo se emitía si era un número suelto; cualquier otra expresión dejaba el símbolo sin definir (y en un arreglo, `[f(), 2]` ponía un 0 sin avisar).

### Added
- **Un global puede iniciar con una expresión entera constante**, que se pliega en compilación: literales, `const`, paréntesis, `+ - * / %`, `& | ^ << >>`, `-x`, `~x`, `!x`, comparaciones y `&&`/`||`, `as` entre enteros (envuelve al ancho del destino) y `as *T` sobre un entero, `sizeof(T)` y `offsetof(S, f)`. `let m: u32 = 1 << 31;`, `let k: i64 = N * 4 + 2;`, `let all: u64 = 0 - 1;`, `let vga: *u8 = 0xB8000 + 160;`. Vale también para cada elemento de un arreglo global (`[N, N * 2, 1 << 40]`) y dentro de un `module`. El valor queda en `.data` (`dq -1`, `dq 2147483648`) y es el mismo en `-O0` y `-O2`.
- `let s: *u8 = "texto";` y `let s = "texto";` en un global: el slot guarda la dirección de los bytes. Antes dejaban el símbolo sin definir si se usaban (`tests/test_global_string_simple.lap` solo compilaba porque nadie leía `msg`).

### Fixed
- **Lo que no se puede plegar es un error de Copihue en la línea del `let`**, sin archivo de salida y sin llegar a nasm ni al ensamblador propio: `the initializer of global 'x' is not a constant expression: a call` (también `the name 'g', which is not a const` para otro global o una variable, `an address (&x)`, `a struct literal`, `a string literal` en una ranura entera, `a field access`, `an index expression`, `a pointer dereference`). En un arreglo, `element 1 of the initializer of global 'a' is not a constant expression: a call`. Un arreglo iniciado con algo que no es un literal de arreglo ni una cadena (`let f: [i64; 2] = 5;`, que dejaba un solo `dq`) es `must be an array literal or a string`. Cualquier global iniciado que aun así no tuviera nada que emitir es error (`cannot be placed in .data`).
- **División o módulo por cero** en un inicializador: `the initializer of global 'x' divides by zero`.
- **Un valor que no cabe** en el tipo declarado: `expected u32, found constant value -1` (`let a: u32 = 0 - 1`), `expected u8, found constant value 300`. Un literal suelto sigue la regla del `let` local (`expected u64, found integer literal -1`). Un `[u8; 3] = [1, 2, 256]` ahora también lo dice (el elemento se aceptaba sin revisar). `i64` y `u64` aceptan cualquier resultado de 64 bits; `x as T` con `T` del ancho del global es una reinterpretación (`let s: i8 = 200 as u8` es -56).
- La plegadura de `-O1`/`-O2` marca el número que produce (`AF_FOLDED`), para que `0 - 1` valga lo mismo en `-O0` que en `-O2` y no se confunda con el literal `-1`.
- Los mismos errores en `--freestanding`, `--flat`, `--axe1`, `--axe2`, `--elf`, `--boot`, `-c` y `--nasm`: todos pasan por el mismo código.

### Tests
- `tests/errors/ginit_call.lap`, `ginit_global.lap`, `ginit_div0.lap`, `ginit_range.lap`, `ginit_other.lap` (con su `.err`, generado por el compilador y revisado a mano).
- `tests/lang/global_init.lap`: **salida esperada escrita a mano y no ejecutada** (esta Mac no ejecuta ELF de Linux); la CI la ejecuta. Los valores grandes se comparan en el programa y se imprime 1, porque el corredor enmascara los números de 9 o más dígitos. Sus valores se comprobaron en el `.data` del asm (`-S`, `-O0` y `-O2`, idéntico en ambos).
- `tests/ginit/run.sh` (sección 4h de `tests/run_tests.sh`): cada rechazo en nueve modos (nativo `-O0` y `-O2`, `--nasm`, `-c`, `--freestanding`, `--flat`, `--axe1`, `--axe2`, `--elf`) con el mensaje y la línea del golden y sin archivo de salida; las líneas de `.data` esperadas (`tests/ginit/data_hosted.txt` y `data_kernel.txt`) en el asm de `tests/lang/global_init.lap` y de `tests/ginit/kernel.lap`; el asm del hosted se ensambla con nasm; el ejecutable y el objeto `-c` nativos se construyen; y `tests/ginit/kernel.lap` corre bajo QEMU (`GINIT`, `-O0` y `-O2`) con 24 comprobaciones sobre 19 globales, con valores de más de 32 y de 63 bits. Con un kernel con una expectativa falsa el mismo montaje da `FAIL03`.
- `tests/ginit/` queda fuera del corpus de programas de `tests/run_tests.sh`, `tools/native/corpus.sh` y `tests/x64/run_text.sh`, como `tests/align/` y `tests/axe1/`.
- Con el 0.44.4 (compilado de HEAD) `tests/ginit/kernel.lap` y `tests/lang/global_init.lap` no compilan; con el 0.44.5, sí.
- El asm (`-S`; `-O0`, `-O2`, `--freestanding` y `--flat 0x10000`) de los programas de `tests/` y `examples/` es idéntico byte a byte entre 0.44.4 y 0.44.5, y los diagnósticos anteriores también; las únicas diferencias son los archivos nuevos y `tests/test_global_string_simple.lap`, que ahora define `msg`.
- `tests/run_tests.sh` en esta Mac (Darwin): 368 pasan, 2 fallan, 2 omitidas (necesitan nasm y ld para enlazar ELF). Los dos fallos (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`) son de esta máquina (orden de prefijos y `movsxd` de nasm 3.02 frente al codificador propio): el asm de ambos es idéntico byte a byte con el 0.44.4. `make native-test`: el corpus de 488 programas es idéntico a nasm (`.text`, `.data`, `.bss`); su único `DIFF` es el mismo `movsxd rax, eax`. `gcc -O2 -Wall -Werror` (aquí `cc`, clang de Apple) sin advertencias.

### Pendiente
- Un global `enum` o `struct` sigue sin poder iniciarse con un literal (error); un global de nombre igual a una palabra de NASM (`word`) sigue fallando en nasm.
- `&x` de otro global como inicializador (una dirección fija en `.data`) no existe todavía; es error.
- La suma de dos `u8` en un inicializador no se corta a 8 bits antes de comparar con el tipo (`(200 as u8) + (100 as u8)` da 300 y se rechaza para `u8`).
- No se pudo ejecutar un ELF de Linux aquí: lo ejecutado es el kernel bajo QEMU; `tests/lang/global_init.lap` en hosted lo ejecuta la CI.

## [0.44.4] - 2026-11-05

Pedido urgente de LapageriaOS / AtomicOS (HR-01, punto 1): `mem(8)[0] = 5;`, con `fn mem(off: i64) -> *volatile u32`, compilaba sin error ni advertencia y el asm solo evaluaba la llamada: no había store. Costó una sesión de depuración en `ahci.lap`. Ningún store se descarta ya en silencio.

### Fixed
- **Store por un puntero que es un valor.** `f(x)[i] = v`, `*f(x) = v`, `f(x).campo = v` (si `f` devuelve `*Struct`), `(p + 8)[0] = v`, `(a as *u32)[i] = v` y `ps[i][j] = v` (si `ps[i]` es un puntero) designan memoria, igual que un puntero local: el store se emite, con el ancho del pointee (un `*u16` escribe 2 bytes, un `*u32` 4, sin tocar al vecino) y con la marca `volatile` si el pointee es `*volatile T`. Antes el índice y el valor se evaluaban y el store no existía (y quedaba un `push rax` sin `pop`). `*mem(8) = 5` escribía 8 bytes aunque el pointee fuera `u32`. El valor se evalúa primero, luego el índice y luego el puntero, como en un store por un nombre.
- **Lectura por un puntero que es un valor.** `let v = mem(8)[2]` daba 0 en silencio (`; array not found`); ahora lee en la misma dirección y con el mismo ancho que el store, con la marca `volatile`. `*mem(8)` de un `*volatile T` lee `T`, no 8 bytes.
- **`-x = v`, `!x = v`, `&x = v`, `a + b = v`.** El parser tomaba `x = v` como asignación dentro de cualquier expresión y asignaba `x` en silencio (`a + b = 5` asignaba `b`). Ahora `x = v` asigna solo donde empieza una expresión o entre paréntesis; después de un operador es error.
- **Campo de un escalar o de un struct sin ese campo** (`a.x = 5` con `a: i64`, `s.nope = 5`, un global `*Struct` sin campo) y **índice de un global escalar o de un nombre no declarado** (`g[0] = 5`): no emitían nada y ahora son error. Un campo de un global `*Struct` (`gp.x = 5`) tampoco se emitía; ahora sí.
- **Truncación.** `p.x = a + b`, `arr[i] = a - b`, `q.x = a * 3`, `ptr[i] = a + b`, `e.arr[i] = a + b` y `*p = a + b`, con operandos `u32`, `i32` o `u8` y un destino de 64 bits, se cortaban al ancho de los operandos (`mov eax, eax`) antes de guardarse: `3000000000 + 3000000000` guardaba 1705032704. Ahora la aritmética se hace al ancho del destino cuando es más ancho, con signo o sin él, la misma regla de 0.42.5 que ya valía para `let w: i64 = a + b` y `w = a + b`. Un destino tan angosto como los operandos sigue envolviendo (`w.u8 = c + d` con `u8`).

### Added
- Error de compilación, con `archivo:línea:columna` y sin archivo de salida, para un destino que no es un lugar (en cualquier modo): `the assignment target is not assignable: the result of a call` (`f(x) = v`, `f(x) += v`, `f(x)++`), `a number literal`, `the result of an operator expression` (`(a + b) = v`, `-x = v`, `a + b = v`, `&x = v`, `(a < b) = v`), `the result of a cast`, `a parenthesized name; write the name without parentheses`, `an element of a string literal (read-only text)`, `the expression has type i64, not a pointer` (`f(x)[0] = v` con `f` entera), `the pointee type of this expression is unknown (cast it, e.g. 'as *u8')` (`malloc(16)[0] = v`), `field 'x' of an expression that is not a struct or a pointer to one`, `'a' is not a struct or a pointer to one`, `struct 'S' has no field 'nope'`, `cannot assign a whole struct 'P' through a pointer expression; assign its fields`. Leer por algo que no se puede indexar también es error (`cannot index this expression: ...`, `cannot index 'g': it is not an array or a pointer`, `use of undeclared variable 'zz'`); antes daba 0.
- `+=`, `-=`, `*=`, `/=`, `%=`, `++` y `--` sobre un elemento, un campo o un desreferencia (`t[0] += 1`, `s.x -= 1`, `*q *= 2`) siguen sin existir (solo valen sobre variables), pero ahora el error lo dice: `compound assignment and ++/-- apply to a variable, not to an element, a field or a dereference; write it out (x[i] = x[i] + v)`, en vez de `expected ';' after this, found '+='`.
- El diagnóstico de un store apunta al comienzo de la sentencia.
- `tests/assign/run.sh` (sección 4g de `tests/run_tests.sh`): cada rechazo en seis modos (nativo `-O0` y `-O2`, `--nasm`, `-c`, `--freestanding`, `--flat`) con el mensaje y la línea del golden y sin archivo de salida; el store en el asm (`-S` en `-O0`/`-O2`, hosted, `--freestanding`, `--flat`), en el objeto nativo `-c` y en el objeto de nasm (`objdump`: dos `movl %eax,(%rbx)` y un `movw %ax,(%rbx)` después de la llamada); y `tests/assign/kernel.lap`, un kernel plano que QEMU ejecuta de verdad en `-O0` y `-O2` y que informa por COM1 (`ASSIGN`, o `FAIL` y el número de la primera comprobación): los stores por llamadas, el vecino intacto, y sumas pasadas de 32 bits por campo, elemento, puntero y campo-arreglo.

### Tests
- `tests/errors/assign_not_place.lap` (10 errores, uno por forma), `assign_compound_elem.lap`, `assign_index_int_call.lap`, `assign_field_of_call.lap`, `assign_string_elem.lap`, `assign_scalar_field.lap`, `assign_untyped_ptr.lap`, `assign_global_scalar_index.lap`, `assign_read_unindexable.lap`, con sus `.err`.
- `tests/lang/assign_ptr_expr.lap` y `tests/lang/assign_wide.lap`: salida escrita a mano y **no ejecutada** (esta Mac no ejecuta ELF de Linux); la CI las ejecuta. Lo que sí se ejecutó aquí es `tests/assign/kernel.lap` bajo QEMU.
- Compilar el 0.44.3 con `tests/assign/kernel.lap` da `FAIL01` por COM1 (el primer store por una llamada no existe); con el 0.44.4, `ASSIGN`, en `-O0` y `-O2`.
- El asm (`-S`, `-O0` y `-O2`) de los 325 programas de `tests/` y `examples/` es idéntico byte a byte entre 0.44.3 y 0.44.4 (comparado con un binario del 0.44.3), y los diagnósticos de `tests/errors/` anteriores también: los únicos cambios son los programas y errores nuevos.
- `tests/run_tests.sh` en esta Mac (Darwin): 362 pasan, 2 fallan, 2 omitidas (las dos omitidas necesitan nasm y ld para ensamblar, que aquí no enlazan ELF). Los dos fallos (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`) son de esta máquina: el ensamblado que emite el compilador es idéntico al del 0.44.3 y el nasm 3.02 de aquí codifica `movsxd rax, eax` como `48 98` y el orden de los prefijos `66 67` distinto del golden. `gcc -O2 -Wall -Werror` sin advertencias.

### Pendiente
- Los argumentos de una llamada y el `return a + b` siguen cortando la suma al ancho de los operandos (`id(a + b)` con `u32`); la regla de 0.42.5 vale para `let`, `x = e` y, desde ahora, para los stores.
- `+=` y `++` sobre elementos, campos y desreferencias.
- `getp()->x = v` (una llamada antes de `->`) sigue siendo `'->x' needs a variable of pointer-to-struct type on the left`; `getp().x = v` funciona.
- Una lectura `*f(x)` de un puntero que no es `volatile` sigue siendo de 8 bytes (como `*p` de un puntero no volátil); `f(x)[0]` sí lee el ancho del pointee.
- No se pudo ejecutar un ELF de Linux en esta máquina: lo ejecutado es el kernel de QEMU; los programas de `tests/lang/` y los ejecutables hosted los ejecuta la CI.

## [0.44.3] - 2026-11-05

Tres pedidos abiertos de LapageriaOS / AtomicOS (EX-05, EX-04, RD-03).

### Added
- `--flat 0x400000 --axe1`: escribe el archivo AXE1 de una página, el que hoy arma `scripts/mkaxe.sh`. Cabecera de 16 bytes, little-endian: `41 58 45 31` (`AXE1`), tamaño del payload (u32), entrada (u64, la dirección virtual de `_start`, `0x400000` en un programa simple); luego el payload, que es la imagen plana de `--flat 0x400000` sin cambios (texto, datos inicializados detrás; no se aplica el layout de datos en la página siguiente de `--axe2`). Exige `--flat 0x400000`; no se combina con `--elf`, `--boot` ni `--axe2`; `-S` sigue entregando el ensamblado. Errores, sin archivo de salida ni archivos temporales: payload de más de 4080 bytes, imagen más bss de más de una página (4096), `_start` fuera del texto o ausente, texto vacío, sección con nombre distinta de `.text`/`.data`/`.bss` o con `@`. `--sizes` con `--axe1` agrega `image=`, `memsize=` y `entry=0x...` después de `text=`, `data=`, `bss=`.
- `--sizes` con `--axe2` agrega al final `data_at=` y `bss_at=` (dirección donde parten `.data` y `.bss`). Las siete líneas anteriores no cambian.
- `const NAME = expr;` a nivel de módulo y dentro de una función (hasta el fin del bloque). Entero sin tipo, plegado por el parser en cada uso: `-S` muestra el número, nunca el nombre. Sirve en `[T; N]` (también `[T; N * 2 + 1]`), en inicializadores y en otras constantes. La expresión admite literales, otras constantes, paréntesis, `+ - * / % << >> & | ^`, unarios `- ~ !`, comparaciones y `&& ||`. `pub const` en un módulo se usa como `mod::NAME`. Errores: valor no constante, división por cero, redeclaración (sin shadowing, tampoco de una constante de módulo desde una función), un `let` o parámetro con el mismo nombre, asignación (`N = 1`, `N += 1`, `N++`), largo de arreglo no constante o negativo, `align()` sobre una constante. Una declaración debe ir antes del uso.
- `align(N) let` en `--flat` (y por tanto `--axe1`/`--axe2`): si hay un global con `align(N)` (o de tipo más estricto que 8) en `.data` o `.bss`, la sección se emite con `align=N`. Antes `align N` se contaba desde el inicio de la sección, que partía donde terminaba la anterior, y el `let` caía en frontera solo si la sección ya partía en una. Con un `align(4096) let` primero entre los no inicializados el `.bss` ocupa una página propia, sin arreglos de relleno de 4084/8172 bytes. Costo: el `.data` alineado parte en la primera frontera de `N` tras el texto y ese hueco son bytes cero en la imagen; el `.bss` no cuesta nada en el archivo. Si el org no es múltiplo de `N`, avisa (`warning: align(4096) on a let, but --flat ... is not a multiple of 4096`) y alinea desde el inicio de la imagen. Un programa hospedado y un objeto `-c` no cambian.

### Changed
- `LANG_VERSION` y `--version` son 0.44.3. `docs/REFERENCE.md`: secciones «AXE1 images» y «Constants», párrafo nuevo en «Alignment», líneas `data_at`/`bss_at` en AXE2. README: línea de uso con `--axe1`, y una viñeta de `const`. `--help` lista `--axe1`.

### Tests (qué se corrió, y dónde)
- Nuevos: `tests/axe1/page.lap` (cabecera campo por campo con `od`: magic, tamaño 144, entrada `0x400000`; el payload es la imagen plana de `--flat`; archivo completo contra `tests/expected/axe1/page.hex`; `-O0` = `-O2`; `-S`; `--sizes`), cinco errores `tests/axe1/err_{big,bss,entry,section,nostart}.lap` (mensaje, nada en stdout, sin archivo, sin temporales) y las combinaciones de opciones rechazadas; `tests/align/let.lap` (las direcciones `0x401000`, `0x402000`, `0x402020`, `0x403000`, `0x403010` leídas de los `lea` del código, los bytes de la página de datos, `data_at`/`bss_at`, tamaño del archivo, `-O0` = `-O2`, `--axe1` lo rechaza, el aviso con org no alineado); `tests/lang/const.lap` y `const_mod.lap` (módulo importado, `pub`) y `tests/errors/const_bad.lap`, `const_private.lap`, `const_align.lap`.
- Corrido en el Mac de desarrollo (nasm 3.02, sin Linux): `make test` dio 352 pasan, 2 fallan, 2 omitidas; las 2 que fallan son las mismas de 0.44.1 y 0.44.2 (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`, codificaciones de nasm 3.02). Compilado con `gcc -O2 -Wall -Werror` sin advertencias.
- **No** corrido aquí: este Mac no ejecuta ELF de Linux, así que la salida de `tests/lang/const.lap` y `const_mod.lap` está escrita a mano (los valores se comprobaron leyendo el ensamblado: tamaños de arreglo 8 y 17, números plegados) y la valida el CI; tampoco se cargó ningún archivo AXE1 en LapageriaOS, ni se probó que el cargador entregue una página en cero para el bss. `make nasm-test`, `native-run-test` y la parte de enlace de `native-obj-test` quedan para Linux.

## [0.44.2] - 2026-11-05

### Added
- Stack probing. A function whose frame (`__frame_F equ N` in `-S`) is 4096 bytes or more no longer lowers `rsp` with one `sub rsp, N`, which could step over the guard page under an AXE2 stack (request EX-03 of LapageriaOS). Its prologue now lowers `rsp` a page at a time and touches each page it lands on, then touches the lowest word. Exact sequence, after the usual `push rbp` / `mov rbp, rsp`: `mov r11, N` / `.Lprobe_F:` / `sub rsp, 4096` / `or qword [rsp], 0` / `sub r11, 4096` / `cmp r11, 4096` / `ja .Lprobe_F` / `sub rsp, r11` / `or qword [rsp], 0`. Threshold: `N >= 4096`, `N` being the frame the compiler already computes (locals plus the 64 spare bytes, rounded to 16; a local array takes 8 bytes per element, so `[u8; 8192]` is `N = 65616`). The same text in hosted, `--freestanding`, `--flat` and `--flat --axe2` code, at `-O0` and `-O2`, and in `interrupt fn` and `syscall fn` prologues. No ABI change: same convention, same preserved registers; `r11` is the loop counter (not a parameter or return register, and already saved in the `interrupt fn` and `syscall fn` prologues). No option to turn it off.
- A frame under 4096 bytes is untouched: the single `sub rsp, __frame_F`. Checked, not timed: 404 programs of `tests/`, `tests/lang`, `tests/basic`, `tests/types` and `examples/` (at `-O0` and `-O2`) build to executables identical byte for byte with 0.44.1 and 0.44.2; the 4 that differ (`tests/lang/big_locals.lap` and `examples/file_io_complete.lap`, each at both levels) have a frame of 4096 or more. The cost of the loop for a big frame was **not** measured.

### Changed
- `LANG_VERSION` and `--version` are 0.44.2. `docs/REFERENCE.md`: new «Stack probing» item under Declarations, a sentence in the AXE2 section, title version.

### Tests (what was run, and where)
- `tests/stackprobe/frames.lap` (hosted, runs: exit 6) and `tests/stackprobe/flat/frames.lap` (`big`, `small`, an `interrupt fn` and a `syscall fn` with a big local). `tests/run_tests.sh` section 4d reads the assembly in hosted, `--freestanding`, `--flat 0x10000` and `--flat 0x400000 --axe2`, at `-O0` and `-O2`: a frame of 4096+ has the loop (one `sub rsp, 4096`, two `or qword [rsp], 0`, one `cmp r11, 4096` and no single `sub rsp, __frame_F`) and a smaller one has none of it and keeps its `sub`; it also builds each with the default back end, assembles each with `nasm` (`elf64` and `bin`), and compares the whole flat assembly with `tests/expected/stackprobe/frames.asm.txt`. `tests/x64/vectors.asm` and `asm_cases.asm` have the new instruction shapes (`mov r11, imm32`, `or qword [rsp], 0`, `cmp r11, 4096`, `sub rsp, r11`, the backward `ja`), identical to nasm.
- QEMU, run: section 4e boots `tests/stackprobe/flat/kernel.lap` (sector `tests/usermode/boot.lap`) with the page at `0x88000` not present, the stack top at `0x90000`, `#PF` on its own IST stack, and a call to a function with a 65616-byte frame. COM1 shows `SPFG` (small frame fine, page fault taken, CR2 inside the guard page) at `-O0` and `-O2`. Control, run once by hand: the same kernel built with the 0.44.1 compiler prints `SNOPF`, so the frame did step over the guard before. Without `qemu-system-x86_64` or `perl` the section is skipped with a notice; with `CMP_REQUIRE=1` (the CI) that is an error.
- Run on the macOS development machine (nasm 3.02, QEMU installed, no Linux): `tests/run_tests.sh` gave 332 passed, 2 failed, 2 skipped; the 2 failures are the same as in 0.44.1 (`tests/flat/generic.lap`, `tests/boot/edx_keep.lap`, nasm 3.02 encodings), and both produce the same bytes with the 0.44.1 compiler. `tests/x64/run.sh`: everything equal to nasm except `movsxd rax, eax` (nasm 3.02, as in 0.44.1); the `-c` link-and-run part was skipped (Darwin).
- Not run here: the hosted run of `tests/stackprobe/frames.lap` (this Mac does not run Linux ELF; the CI does), `make nasm-test`, the link-and-run part of `make native-obj-test`, and the CI itself. A `syscall fn` or `interrupt fn` with a big frame was checked in the assembly only, not run.

### Added
- `align(N) fn`: a function starts on a multiple of `N` (a power of two, 1 to 4096). The compiler writes `align N, db 0xCC` in front of the label, so the gap is `int3`. It works on `fn`, `interrupt fn`, `syscall fn`, `naked fn` and `bits` functions, in `--flat`, `--boot`, `--freestanding`, hosted programs and `-c` objects. `align` on a generic function, `section`, `import`, `data` or `extern` is an error. This gives `--flat 0x400000` code in a second text page (`align(4096) fn f()` is at `0x401000`).
- `--flat 0x400000 --axe2`: writes the AXE2 file for LapageriaOS (32-byte header: `AXE2`, image bytes, entry as the virtual address of `_start`, text bytes rounded to pages, memory size, 8 reserved zero bytes; then the image). `.data` starts on the page after the text and the bss follows it, without bytes in the file. Errors, with no output file: image or image plus bss over 65536 bytes (16 pages), `_start` outside the text, a named section other than `.text`/`.data`/`.bss` or with `@`, an address other than `0x400000`, `--elf` or `--boot` with it.
- `--sizes` (with `--flat`): prints `text=`, `data=` and `bss=` in bytes on stdout (with `--axe2` also `text_bytes=`, `image=`, `memsize=`, `entry=`). The raw image written is unchanged. Both options run `nasm -f bin` with a map, as `--elf` does, so they need `nasm`.
- What a global `let` did in `--flat` before (checked, not changed): initialized globals (scalars, arrays, strings) in `.data` and uninitialized ones in `.bss`, in the order text, data, bss; `.data` right after the text rounded to 4 bytes; the bss takes no bytes in the file.

### Changed
- `tests/run_tests.sh`: the «flat elf» check no longer uses Python 3; `tests/tools/flat_elf_check.c` (built with `gcc -O2 -Wall -Werror` in the runner) makes the same checks (ELF header, section headers, section bytes against the raw image, symbols, entry, `PT_LOAD` of `.console`). The hexdump goldens are now compared after squeezing `od`'s spaces, so they also match with the BSD `od` of macOS. On a system with no `timeout`, a perl stand-in is used. The CI step of `make test` sets `CMP_REQUIRE=1`, which turns a missing `qemu-system-x86_64` into an error in the new QEMU test.

### Tests (what was run, and where)
- New: `tests/flat/align_fn.lap` (golden bytes and assembly; `int3` before `0x1000` and `0x1100`; `-O0` = `-O2`), `tests/lang/align_fn.lap` (hosted: assembly of `align 4096`/`align 64`, `-c`; the run that prints `&page & 4095` needs Linux and was **not** run here), `tests/axe2/` (`layout.lap`: each header field with `od`, the page positions, the whole file against `layout.hex`, the sizes, `-S` assembly, `-O0` = `-O2`, `--sizes` leaves the raw image unchanged; `max_pages.lap`: 16 pages accepted; `err_pages`, `err_bss`, `err_entry`, `err_section`; and the refused option combinations), `tests/errors/align_fn_pow2.lap`, `align_fn_target.lap`, and `tests/align/kernel.lap`: a kernel at `0x8000` booted by `tests/usermode/boot.lap` in QEMU whose `align(4096)` function sits at `0x9000`, runs, and reads initialized data; COM1 must show `PAGE`.
- Run on the macOS development machine (nasm 3.02, QEMU installed, no Linux): `make test` gave 318 passed, 2 failed, 2 skipped. All the new tests above passed, including the QEMU kernel at `-O0` and `-O2`, and the rewritten flat ELF check. The 2 failures are in files this release does not touch and come from nasm 3.02 (the CI has 2.16.01): `tests/flat/generic.lap` (`movsxd` as `48 98`) and `tests/boot/edx_keep.lap` (order of the `66`/`67` prefixes). The two programs that need `nasm` and `ld` to link were skipped, as was the `-c` link section (`ld` is not GNU ld here). Not run here: `make nasm-test`, `make native-test`, the hosted run of `tests/lang/align_fn.lap`, and the CI itself (Linux). A first run with this runner also made the QEMU boot tests of earlier releases run on this Mac for the first time; they passed.
- Not measured: nothing about compile time or image size beyond the numbers above.

## [0.44.0] - 2026-11-05

### Changed
- Language version is 0.44.0: the built-in assembler and ELF writer are the default path (no `nasm` or `ld` for hosted programs). 0.43.0 was already tagged, so this release is 0.44.0.

### Changed
- Milestone M6 of writing the ELF without `nasm` and `ld`: the built-in back end is now the default. `copihue file.lap -o out` generates the NASM text in memory, assembles it with `compiler/native` and writes the ELF64 executable itself; it calls neither `nasm` nor `ld` and leaves no `output.asm` or `output.o` (the text goes from a memory buffer to the assembler; `-S`, `--flat`, `--boot` and `--nasm` still write the file, so `-S` is still the way to see the assembly). A program the built-in assembler does not take (`asm("...")`, a `naked`, `interrupt` or `syscall` function, `bits 16`/`bits 32` code, or text its assembler rejects) is built with `nasm` and `ld` as before and the compiler prints `copihue: warning: the built-in assembler does not take this program (line N: ...); falling back to nasm and ld` on stderr. `nasm` and `ld` are now needed only for those programs, for `--freestanding -c`, `--flat`, `--boot`, `--nasm`, and by `make test`.
- New option `--nasm`: always `output.asm`, `nasm -f elf64` and `ld`, as before; it leaves `output.asm` and `output.o`. `--native` is still accepted and means the default path without the fallback: it refuses what the built-in assembler does not take (same messages as before), it is now also valid with `-c`, and it is still an error with `-S`, `--freestanding`, `--flat`, `--boot` and `--elf`. `--native` and `--nasm` together are an error. Nothing was re-measured for this change: `make bench` was not run, and no claim is made here about compile time or about the measurements quoted below.

### Added
- Native `-c` objects: `copihue -c` (hosted, and by default) writes the `ET_REL` object itself: `.text`, `.rodata`, `.data`, `.bss` (those it has), `.rela.*` for the sections with relocations, `.symtab`, `.strtab` and `.shstrtab`, with `R_X86_64_64`, `_PC32`, `_32` and `_32S` as `nasm` writes them (labels of the object through their section symbol, `extern` names as undefined global symbols; a `call` to an extern is `E8` + `R_X86_64_PC32` with addend -4). `asm.c` gained `extern` for this (`asm_assemble_obj`; executables still refuse it) and `elf.c` gained `elf_build_obj`/`elf_write_obj`. Deliberate differences from `nasm`'s object: no `STT_FILE`, no symbols for `equ` constants and for `.loop`/`.L12` labels, and `FUNC`/`OBJECT` types and sizes where `nasm` writes `NOTYPE` and 0. `--freestanding -c` is still `nasm`'s (no warning). `tests/x64/test_obj.c` (`tests/x64/run_obj.sh`, `make native-obj-test`, part of `make native-test`) compares against `nasm -f elf64` the bytes of `.text`, `.data` and `.rodata`, the size of `.bss`, every relocation (offset, type, addend, symbol) and every symbol, and checks the file structure: 9 hand-written programs (`tests/x64/obj_cases.asm`), 8 refusals, 498 files from `tests/`, `examples/` and `tests/link/parts` at `-O0` and `-O2`, and 12 real `copihue -c` files; 7 332 relocations, 9 229 symbols and 16 externs compared, no difference (nasm 3.02, macOS arm64). On Linux, with `gcc`, `ld` and `readelf`, the same script also links a native object with a C `main` (`tests/link/c_main.c`, expects `42 7`), links native and nasm objects of `mod_add`/`mod_main` in the four combinations (expects `42`) and reads them with `readelf` and `objdump`; elsewhere it prints that it skipped them, and with `CMP_REQUIRE=1` (the CI) that is an error. That Linux part was run on Linux (CI, Ubuntu 24.04, PR 70 and `main` at 07beb99, plus `tests/run_tests.sh` on a second Linux machine: 526 passed, 0 failed) and passed.
- `tests/run_tests.sh`: the default pass is the native one and fails if a program without `asm()`/`naked`/`interrupt`/`syscall` falls back to `nasm`; `--nasm` (`make nasm-test`) runs the same programs through the old path; `--native` (`make native-run-test`) is the strict pass. A new section 9b checks that the default build and `-c` call neither `nasm` nor `ld` (stand-ins that record the call), print nothing, leave no `output.asm` or `output.o` and write `ET_EXEC` and `ET_REL`, and that the fallback warning names the construct and its line. Off Linux the suite compiles every program but does not run it, and skips with a notice what links with `ld`. The CI runs `make test` (native), `make nasm-test` and `CMP_REQUIRE=1 make native-test`; the `--native` step is gone because the default pass does the same.
- Run on Linux and passed (CI for PR 70 and `main` at 07beb99): `make test` (output of the programs through the native path), `make nasm-test`, and the link-and-run part of `make native-obj-test`. On the macOS development machine (macOS) all 228 programs of `tests/` and `examples/` that do not use user assembly or `naked`/`interrupt`/`syscall` functions compile through the built-in back end at `-O0` and `-O2` without falling back; `tests/lang/cpuid_carry.lap` and `tests/lang/naked_param.lap` fall back to `nasm`, as expected. 45 checks in `tests/flat`, `tests/boot`, `tests/usermode` and `tests/ctx` fail here (macOS `od` column width, QEMU not booting the images); those do not use the built-in back end and were not touched.
- Milestone M5 of writing the ELF without `nasm` and `ld`: the executable `copihue --native` writes now has `.symtab`, `.strtab` and `.shstrtab` and minimal section headers (null, `.text`, `.rodata`/`.data`/`.bss` when present, `.symtab`, `.strtab`, `.shstrtab`), with `e_shoff`, `e_shnum` and `e_shstrndx` set. They sit after the bytes the program headers map, so segments, addresses and the loaded bytes do not change (the file grows by the tables, for `tests/hello.lap` from 4 339 to 4 920 bytes at `-O0`). Symbols: every label without a dot in its name, `FUNC` in `.text` and `OBJECT` in data sections, `_start` (and any other `global` label) `GLOBAL`, the others `LOCAL` and listed first; `st_value` is the final address and `st_size` runs to the next such label of the section (padding included). The `.loop`/`.L12` branch labels are not emitted. `tests/x64/test_elf.c` checks the section headers, the tables and every symbol (name, bind, section, address, size) against the labels of `nasm -f elf64`'s object in the 472 corpus programs, the 10 hand-written cases and the real `--native` output; the old check that `e_shoff` is 0 is gone. The `objdump` of macOS (LLVM) reads the result (`-h`, `-t`, `-d` with `<_start>`, `<main>`), checked by hand; `readelf` is not on that machine.
- Tests that need GNU binutils (Linux; each skips with a notice if a tool is missing, and the CI sets `CMP_REQUIRE=1` so a missing tool is an error there): `tests/x64/run_text.sh` (`make native-text-test`) builds every program of `tests/` and `examples/` at `-O0` and `-O2` with `--native` and with `nasm -f elf64` + `ld`, extracts `.text` with `objcopy -O binary -j .text` and compares with `cmp`; when it differs it links again with `ld --section-start` placing `.data`/`.bss`/`.rodata` where the native writer does, so a difference that remains is a real difference in code, and one that goes away is reported as a layout difference (the linkers need not put the data segment at the same address). With `nm` it also checks that every symbol of the native file is in the `ld` one at the same address. `tests/x64/run_readelf.sh` (`make native-readelf-test`) has `readelf -hSs` and `objdump -d` read three programs at both levels. Both run in the CI. Both ran on Linux in CI (PR 69) and passed: `.text` matches `ld` in 456 programs (19 byte for byte with the default `ld` layout, 437 once `ld` places the data where the native writer does; with the default layout only address fields differ).
- Milestone M4 of writing the ELF without `nasm` and `ld`: `copihue --native` builds a hosted executable with `compiler/native` only (assembler `asm.c`, new ELF writer `elf.{h,c}`). `ET_EXEC`, `EM_X86_64`, `e_entry` = `_start`, two `PT_LOAD` (R+X: headers and `.text` at `0x401000`, then `.rodata` if the program has one; R+W: `.data` then `.bss` with `p_memsz > p_filesz`, `vaddr ≡ offset (mod 0x1000)`, `p_align 0x1000`), no section headers, mode `0755`. Relocations are patched with the final addresses; `movabs` stays. `asm.c` now returns its symbol table (every label, section, final offset, `global` flag), compared with the `.symtab` of `nasm -f elf64` in the 468 programs of the corpus. `--native` refuses, with a message and without falling back, `-S`, `-c`, `--freestanding`, `--flat`, `--boot`, `asm("...")`, and `naked`, `interrupt` and `syscall` functions. The language does not change and the default path is still `nasm` and `ld`.
- Tests for it: `tests/x64/run_elf.sh` (in `make native-test`; `make native-elf-test` alone) checks the headers, the entry point, the segment layout and the patched bytes of every corpus program and of real `--native` output against `nasm`'s object, without running them; `tests/run_tests.sh --native` (`make native-run-test`, in CI) runs every hosted program with `--native` at `-O0` and `-O2` against the same golden files (Linux only; `tests/lang/cpuid_carry.lap` and `tests/lang/naked_param.lap` are skipped there because `--native` refuses them); section 9 of `tests/run_tests.sh` checks the refusals in `tests/native/`. Executables written by `--native` run on Linux in CI (PR 68 onward) and match the golden files.
- Milestone M3 of writing the ELF without `nasm` and `ld`: `compiler/native/asm.{h,c}` now also lays out data. `.data`, `.rodata` and `.bss` (`db`/`dw`/`dd`/`dq` with integers, `equ` constants and labels, `resb`/`resw`/`resd`/`resq`, `align N[, db B | resb 1]`, `times N`), and a label in a data section has its offset. Relocations from code and from data point to the section symbol of the target (`.text`, `.data`, `.rodata`, `.bss`; also for a `global` label) with the label's offset in the addend, as `nasm -f elf64` writes them; each section also reports the alignment nasm would give it (`align` raises it). `AsmOut` now holds `sec[]` (`bytes`, `size`, `align`, relocations) instead of `text`/`rel`. Anything else (strings in `db`, a label in `db`/`dw`, `0b`/`0X` numbers, `resb` outside `.bss`, `section` attributes, `extern`) is refused with `line N: reason`. Tests: `tests/x64/test_asm.c` now compares `.text`, `.data` and `.rodata` bytes, the `.bss` size and every relocation (offset, type, symbol, addend) of the three sections; new `tests/x64/nobj.h` (ELF object reader) and `dump_obj.c`; `asm_cases.asm` has 35 programs (13 new) and `asm_reject.asm` 85 (47 new); `tools/native/datainv.c` inventories the data forms (also run by `make native-inventory`). Result with NASM 3.02: all 466 corpus programs are identical to `nasm -f elf64` (`.text` 630 277 bytes and 7 236 relocations, `.data` 54 700 bytes and 2 relocations, `.bss` 3 465 120 bytes); the corpus has 16 data directive forms and 29 instruction shapes that name a data label (7 152 uses), all covered. The corpus never uses `.rodata`: it is covered by hand-written cases only. Measured with NASM 3.02 only, **not** with NASM 2.16.01 (the CI's): the `0x90` fill of a bare `align` in data sections, `R_X86_64_32` for `dd label`, section symbols for `global` labels. Not used by `copihue`: same output, same `nasm` + `ld` path, version 0.42.3. See `docs/DESIGN_NATIVE.md`, section M3.
- Milestone M2 of writing the ELF without `nasm` and `ld`: `compiler/native/asm.{h,c}`, an assembler for the NASM text `copihue` emits in hosted mode. It resolves labels (local `.L12` labels belong to the last non-local one), relaxes `jmp`/`jcc` between rel8 and rel32 the way nasm does, encodes `call` as rel32, handles `align`, `db`/`dw`/`dd`/`dq` with integers in `.text` and `equ` defined after use, and returns the `.text` bytes plus the relocations left (references to `.data`/`.bss` and absolute references to `.text`). Anything else is refused with `line N: reason`; `.data` and `.bss` contents are recognised but not encoded (M3). Tests: `tests/x64/run_asm.sh` (also run by `make native-test`; alone as `make native-asm-test`), `test_asm.c` (own ELF object reader), `asm_cases.asm` (22 programs) and `asm_reject.asm` (38 programs that must be refused). Result with NASM 3.02: `.text` and relocations of all 466 corpus programs (233 programs at `-O0` and `-O2`) are identical to `nasm -f elf64`. nasm leaves 972 of 11 090 `jmp`/`jcc` long (8.76%) and 10 118 short (91.24%), plus 4 158 `call` (always rel32); 110 programs have at least one long jump. Starting every jump short and only growing it, the obvious algorithm, gives 461 of 466: nasm re-decides each jump every pass (a forward label is unknown in the first pass, and a memory operand naming a later `equ` is still disp32 there); that model was calibrated against NASM 3.02 and **not** checked against NASM 2.16.01, the CI's. `align` pads with `0x90`. Not used by `copihue`: same output, same `nasm` + `ld` path, version 0.42.3. `tests/x64/*.asm` is no longer ignored by `.gitignore`. See `docs/DESIGN_NATIVE.md`, section M2.
- First piece of writing the ELF without `nasm` and `ld` (step 1 of not depending on them): the x86-64 encoder `compiler/native/x64.{h,c}` with `x64_line.c` (line classifier), `tools/native/corpus.sh`, `asminv.c` and `inventory.sh` (inventory), and `tests/x64/` (`run.sh`, `test_x64.c`, `vectors.asm`, `edge.asm`, `cases.asm`, `reject.asm`), run by `make native-test`; `make native-inventory` prints the inventory. Not used by `copihue`: still no option, same output, version 0.42.3. It encodes operands with a symbol and returns the relocation (`R_X86_64_64`, `32`, `32S`, `PC32`) and `[rel sym]`. `tests/x64` assembles every distinct instruction of the corpus with `nasm -f elf64` and compares `.text` bytes and relocations (offset, type, symbol, addend). Result: 4 334 distinct instructions, 181 987 occurrences, all encoded and all identical (100.00%); 412 hand-written vectors, 411 encoded and identical, 1 refused (a symbol in both the address and the immediate); 344 edge cases (`edge.asm`: every register, `ah`..`bh`, `rsp`/`r12`/`rbp`/`r13` bases, immediate limits, forward `equ`); the 3 728 lines of a saved corpus snapshot (`cases.asm`); 454 rel8/rel32 branch forms; and 48 invalid lines (`reject.asm`) that the encoder must refuse (for 43 of them nasm must refuse them too). With NASM 3.02 (macOS arm64) the only difference is `movsxd rax, eax` (`48 98` there, `48 63 C0` in NASM 2.x and in `x64.c`); the CI uses NASM 2.16.01. The 100% counts instruction lines only: directives, labels, relaxation of jumps to labels (a jump to a label is checked in its `rel32` form with a relocation, as nasm does for an external symbol), sections and the ELF header are not written. See `docs/DESIGN_NATIVE_X64.md`. The compiler does not use it: `copihue` still writes `output.asm` and calls `nasm` and `ld`, and no generated code changes.
- Inventory of the hosted assembly: the 233 programs run by `tests/run_tests.sh`, compiled with `-S` at `-O0` and `-O2` (466 files, 0 compile failures). 181 987 instructions, 207 distinct operand forms, 78 mnemonics, 0 unparsed lines. Full table in `docs/DESIGN_NATIVE.md`.
- The encoder handles registers, immediates, `[base+index*scale+disp]` memory, `equ` constants, `lock`/`rep` and the SSE2 forms in the inventory. 0 of 466 files could be assembled whole yet (labels, relaxation, data and the ELF header are not written). No ELF produced by it has been executed.

### Fixed
- Both encoders now follow NASM 2.x (Ubuntu 24.04 and CI install 2.16.01) where NASM 3.x encodes differently: `movsxd rax, eax` is `48 63 C0` (NASM 3 shortens it to `cdqe`, `48 98`). `xchg` of two registers puts the first register in ModRM.reg (`xchg rbx, rcx` is `48 87 D9`), as NASM 2.16.01 (CI) and 3.02 do; NASM 2.16.03 puts the second one there (`48 87 CB`), an equally valid encoding, so the byte comparison of that form depends on the NASM version. Four `xchg` register cases were added to `edge.asm`. `tests/x64/vectors.asm` is now in the repository (it was hidden by the `*.asm` rule in `.gitignore`). On Linux the compiler regression suite still gives 484 passed, 0 failed; the encoder tests are checked by CI with NASM 2.16.01.

## [0.42.5] - 2026-11-04

### Added
- `div_raw(a, b)` and `rem_raw(a, b)`: the `cqo` / `idiv rbx` of `/` and `%` with no `test rbx, rbx` before it, so a zero divisor raises `#DE`. `/` and `%` are unchanged (a zero divisor is still 0). Same signedness as `/`: `idiv` in 64-bit code whatever the types, `div` when both operands are `u32` in `bits 16` / `bits 32`. Tests: `tests/freestanding/div_raw.lap` (golden assembly of `/` next to `div_raw`, in 64, 32 and 16 bits), `tests/lang/div_raw.lap` (runs).
- `read_rflags()` (`pushfq` / `pop rax`, `u64`), `irq_save()` (the same read, then `cli`) and `irq_restore(flags)` (`push rax` / `popfq`), for nested critical sections: a section entered with IF=0 leaves with IF=0. 64-bit code only; `irq_save` and `irq_restore` also need `--freestanding`, `--flat` or `--boot` (`cli` and `popfq` are ring 0). Errors: `tests/errors/irq_save_hosted.lap`, `rflags_bits32.lap`.
- `rdtsc()` (`rdtsc` / `shl rdx, 32` / `or rax, rdx`, `u64`; in `bits 16` / `bits 32` the bare instruction with the high half in `edx`, as `rdmsr`). `rdrand(&ok)` and `rdseed(&ok)` return the 64-bit value (`u64`); `ok`, a pointer to an 8-byte integer, receives the carry flag (1 = success, 0 = the value is 0 and the caller retries). 64-bit code only. Tests: `tests/freestanding/rflags_tsc.lap` (golden assembly), `tests/flat/rflags_tsc.lap` (image, `-O0` = `-O2`), `tests/lang/rdtsc.lap` (runs: `rdtsc()` increases, RFLAGS bit 1 reads 1), `tests/errors/rdrand_narrow_ok.lap`. `qemu64` has no `rdrand`: those two are assembled, not executed.

### Fixed
- `cx = n * 256;` in a `bits 16` naked function was `assignment to undeclared variable 'cx'` while `ecx = ...` assembled. `cx` and `dx` are now named 16-bit registers like `ax`, `si` and `di` (the 8-bit `cl`, `bl`, `ch`, `bh`, `dh` are still not names). Test: `tests/freestanding/bits16_cx.lap`.
- `let d: i64 = 0 - *(p as *u8)` cut the result to 8 bits (`movzx rax, al` after the `sub`), because the type of the expression was the `*u8` operand's. Now arithmetic whose destination is a wider integer (a typed `let`, an untyped `let`, which is `i64`, or an assignment to an integer local or global; 64-bit code) is computed at the destination's width: the result is -1, and `let w: u32 = a - b` of two `u8` is a `u32` subtraction. A narrow `*p` operand is first cut to its pointee type, since a non-volatile `*p` loads 8 bytes. The destination `u8` and an expression with no destination (`print_int(x + 100)`, a comparison, an argument, a `return`) keep wrapping at the operand type, so `let x: u8 = 200; x + 100` is still 44. Not covered: a `return` of `-> i64` and a call argument are not destinations, and `bits 16` / `bits 32` are unchanged. Effect on the existing programs: the assembly of 768 program/mode/`-O` combinations (`-S`, `--freestanding`, `--flat`, at `-O0` and `-O2`, `tests/` and `examples/`) is identical to 0.42.4; the only differences are one `movzx rax, al` fewer in `examples/parse_result.lap` and some `movsxd rax, eax` fewer in `examples/structs_complete.lap`, `examples/typed_arrays.lap` and `tests/test_struct_math.lap`, all untyped `let`s of a narrow operand. A value that used to wrap in those lets (a digit below `'0'` in `s[i] - 48`, an `i32` difference that overflows) now keeps its 64-bit value. Tests: `tests/lang/widen_arith.lap` (runs), `tests/freestanding/widen_arith.lap` (golden assembly).

- The widening above was missing from the `-O2` statement path: `s = b - a;` with `s: i64` in a register (r12..r15) and `u8` operands still ended in `movzx r14, r14b` (156 instead of -100), so `-O0` and `-O2` printed different lines in `tests/lang/widen_arith.lap`. The register-direct assignment (`assign_direct`) now marks the right-hand side like the general one (`widen_assign`). An assignment to a field or an array element still cuts to the operand type at both levels, as before. Test: `tests/lang/widen_arith.lap` has the register assignment, a compound one (`s += b - a`), a global and an assignment inside a loop.

### Changed
- Language version is 0.42.5. The program tests above (`tests/lang/div_raw.lap`, `widen_arith.lap`, `rdtsc.lap`) were not run by the author: their expected output was written by hand and the machine they were written on cannot link (macOS `ld`). They are checked by CI on Linux.

## [0.42.4] - 2026-11-04

### Fixed
- A load or a store at a constant address that does not fit in a signed disp32 was truncated without a word. `*(0xFFFF800000001000 as *u8)` emitted `movzx rax, byte [-140737488351232]` and `*(0xFFFF800000002000 as *u8) = 7` emitted `mov byte [-140737488347136], 7`; nasm only warned (`exceeds bounds`) and the program read or wrote another address. In 64-bit code (hosted, `--freestanding`, `--flat`), when the constant is outside `-0x80000000..0x7FFFFFFF`, the full address now goes in a register and the access is through it: a load is `mov rax, 0xFFFF800000001000` then `movzx rax, byte [rax]` (also `word`, `mov eax, [rax]`, `mov rax, [rax]`); a store is `mov rbx, 0xFFFF800000002000` then `mov byte [rbx], 7` (a stored value is computed first, then `rbx` is set). Widths 1, 2, 4 and 8, constant and value stores. `0x80000000` and `0xFFFFFFFF` are above `INT32_MAX` and take this form too. An address that fits (`0xFFFFFFFF80010000`, which is `-2146369536`) is emitted exactly as before. Checked on 3 784 combinations of `tests/` and `examples/` (hosted `-S`, `--freestanding`, `--flat`, `--boot`, at `-O0` and `-O2`): the 880 that compile with both the previous and this compiler give identical assembly (without the `Generated by` line), and none fails now that did not before.
- Where there is no register form the compiler now stops with the line instead of truncating: in `bits 16` a constant address outside `-0x8000..0xFFFF`, and in `bits 32` outside `-0x80000000..0xFFFFFFFF` (`address 0xB8000 does not fit in bits 16; use a lower address`); a `reg+disp` / `reg-disp` displacement outside signed 32 bits (16 or 32 bits in `bits 16` / `bits 32`); in `bits 16` / `bits 32` an integer constant above 32 bits (`mov eax, 4294967296`); and a named register assigned a constant that does not fit its width (`eax = 0x100000000`, `ax = 70000`, in any mode). Each was a nasm warning and a truncated value. A value that fits as signed or as unsigned is still accepted. A `*volatile` variable, `p[i]`, `let p = <const> as *T` and every `imm32` instruction were already correct (`mov rax, imm64` or a `fits_imm32` check) and are unchanged.

### Changed
- Language version is 0.42.4. Tests: `tests/freestanding/abs64.lap` (golden assembly) and `tests/flat/abs64.lap`, checked by section 4b of `tests/run_tests.sh` at `-O0` and `-O2` (the full address in a register for 1, 2, 4 and 8 byte loads and stores, the disp32 case unchanged, no raw 64-bit `[N]` left, and `nasm` without `exceeds bounds`); `tests/errors/abs_bits16`, `abs_bits32`, `abs_const32`, `abs_disp64`, `abs_reg16`. The flat image has no hexdump golden: those bytes depend on the NASM version.

### Not changed
- A `u64` literal above `i64::MAX` is still `expected u64, found integer literal -140737488351232` (`let x: u64 = 0xFFFF800000001000`). That is the type check, not the address rule. `asm("...")` text goes to nasm as written and is not checked.

## [0.42.3] - 2026-10-26

### Changed
- Language version is 0.42.3, on top of 0.42.2. 0.43.0 (`str`) stays in the history below. 0.44.0 is reserved for slices and `str` as values and is not this version. Hosted `vec_push` of an existing buffer extends that mapping with `mremap` (syscall 25, `MREMAP_MAYMOVE`). The mapping is the header: the user pointer minus 8, and the old length is the qword stored there plus 8. The new length is `new_cap * sizeof(T) + 8`. The header is rewritten with the new payload size, so `free` is still `munmap` of that header. The first growth, a null pointer and capacity 0 becoming 4, is still `mmap`. A negative `mremap` result uses the previous path: `mmap`, `rep movsb` of the live bytes, and `munmap` of the old block. If that `mmap` fails, the program still writes `out of memory` and exits 1. This is every hosted `vec_push`, at `-O0` and at `-O2`, for an integer, a pointer, or a struct. It is not an `-O2` rewrite and not a rule about the loop that pushes the index. `--freestanding`, `--flat`, and `--boot` still reject `vec`. The printed values do not change. 0.42.2's tail accumulator, the 0.40.1 cold-arm `while`, and the 0.39.1 `align 32` loop stay.

### Not shipped
- A shorter push that does not grow. The 0.42.2 fast path reloads the length, the capacity, and the pointer, then `shl` and `add`. Hand-patched on that binary, checksum `499999 500000 1000000` every run. Window 2026-10-26T12:14:40Z, `taskset -c 0`, one warmup and seven runs, alternating. Milliseconds, median (min–max). The unmodified bench is 7.95 (7.59–8.54). A SIB store `[rbx+rax*8]` with no push/pop of the value is 7.76 (7.51–7.89). The pointer, the length, and the capacity kept in registers across the fast path is 7.49 (7.16–7.88). Those maxima are not under 7.59. Not emitted.
- An end pointer, which is what `g++ -O2` emits for `std::vector`. In the compiler window below, g++ is 6.89 (6.69–7.09) against the 0.42.2 copy 7.22 (6.98–7.35). The ranges overlap. The same overlap was measured in 0.39.1 and 0.40.1. Not emitted.
- Using the loop index as the length. This bench pushes `i` into an empty vec, so the two numbers match. A push of any other value does not. Not emitted.
- An SSE2 `paddq` sum, which is what `rustc -O` emits. In the 12:14:40Z window the push with no sum is 6.83 (6.68–7.12). rustc `-O` of the whole bench, sum included, is 4.52 (4.26–4.67). The push-only minimum is above rustc's maximum. The sum is about a millisecond. gcc's four-instruction pointer walk is the same fact. Not emitted.
- The matching engine. `cross` still computes the address of `asks[li]` and `bids[li]` twice. That is a few instructions on a call, not the copy of a growing buffer, and it is not a rule for every `vec_push`. Hosted `-O2` `.text` of `match`, `book`, `fib`, and `parse` matches 0.42.2 (`cmp` after `objcopy -O binary -j .text`): 5005, 3793, 383, and 618. They were not retimed.

### Measured
- `examples/lowlat/bench/vec.lap`. Every binary printed `499999 500000 1000000` (the sum divided by 1000000, the remainder, then `v.len`). `taskset -c 0`, one warmup and seven runs, alternating inside each round. Milliseconds, median (min–max). Window 2026-10-26T12:21:45Z — 2026-10-26T12:21:46Z. 0.42.2 is 7.22 (6.98–7.35), `.text` 961. 0.42.3 is 4.50 (4.32–4.81), `.text` 1032. The new maximum is under the old minimum. g++ `-O2` is 6.89 (6.69–7.09); 0.42.3's maximum is under that minimum. rustc `-O` is 3.99 (3.89–4.32). 0.42.3's minimum equals rustc's maximum, so the rest of the gap is not cleared. In this window the median ratio to rustc is 1.81 for 0.42.2 and 1.13 for 0.42.3. The fast path that does not grow is the 0.42.2 sequence. The time that moved is the doubling.
- A packed 12-byte struct pushed 1000 times, then summed, prints 999000, 1000, and 1024 at `-O0` and at `-O2`. A `vec u8` of 300 elements prints 33586, 300, and 512 at both levels. Those two programs stayed in `/tmp`.

## [0.42.2] - 2026-10-26

### Changed
- Language version is 0.42.2, on top of 0.42.1. main already contains 0.43.0 (`str`); this merge keeps that code and keeps the version string at 0.42.2. At `-O2`, including `--freestanding` and `--flat`, a return `expr + f(args)` whose last call is that same function becomes an accumulator and a jump back to the start. `f(args) + expr` is the same when `expr` has no effect and does not read a global or a pointer the call could change. The non-call operand runs first, then the arguments, then the jump, so a side effect on the right stays after the call. The accumulator starts at zero. Every other return in that function is `acc + value`, which is the old value on the first entry. When the body is only `if (cond) { return v; }` and that tail return, the step falls through and the back edge is one taken branch. A base `if (param <op> leaf) { return param; }` still compares the incoming register before the frame. `*` is not rewritten. A return narrower than 64 bits is not rewritten. `-O0`, `bits 16` / `bits 32`, `naked`, `interrupt`, `syscall`, and a body that contains `asm()` are not rewritten. The symbol stays the System V call (`rdi`/`rsi`/… in, `rax` out). `tests/lang/o2_tail.lap` prints the same lines at `-O0` and `-O2`. 0.42.0 `Result` and `?` are unchanged. The 0.40.1 cold-arm `while` and the 0.39.1 `align 32` loop stay.

### Not shipped
- `*`. `fact` and `factb` in the same test still `call` and `imul`. Wrapping multiply is associative too, and the output would match, so the assembly is the check.
- A side effect on the right of the call. `up` prints 1, then 2, then 3. `see` reads `g` after the call writes it and prints 9, then `g` is 3. Both stay calls.
- `i32`. `narrow` stays a call.
- Calling `fib(n - 2)` before `fib(n - 1)`. That was the 0.42.1 measurement (373.95 against 393.21). A call can have effects. It is not emitted.
- The twelve-instruction form that reuses one callee-saved register across both calls. The 0.42.1 ranges overlapped. It is not emitted.
- rustc's `cmp $3` / `ja` and the leftover add of `n - 2`. That exit is true for `fib` because the base returns `n` and the tail argument is `n - 2`, so when `n` is 2 or 3 the leftover is the base value. It is not the general rule. Hand-patched onto the 0.42.2 prologue, same addresses, in the 2026-10-26T11:51:00Z window: 230.83 (230.42–232.47) against the general loop 231.07 (230.60–233.02). The ranges overlap. Comparing the staged register before the move into the home was 231.51 (230.51–232.93) in that same window. Neither is the gap to rustc.
- `align 32` on the tail-loop head. The same bytes with the head at `0x401100` had median about 199 ms, and a head at `0x401110` (16-byte aligned, not 32) was 337.90 (331.05–344.76) in the 2026-10-26T11:52:02Z window. Two later windows of the `0x401100` head, alternating with 0.42.1, gcc, and rustc, were 198.71 (197.49–267.65) and 198.70 (196.51–268.25). The slow runs sit above the unaligned minimum below. Not emitted. The 0.39.1 `align 32` on the other loop stays.
- gcc `-O2`'s even/odd split (`sub rsp, 200`, one recursive `call`). That is the C `fib`, not a rule for `expr + self(args)`. It is not emitted.

### Measured
- `bench/src/fib.lap`, `fib(40)`, checksum 102334155 on every binary. `taskset -c 0`, one warmup and seven runs, alternating inside each round. Milliseconds, median (min–max). Window 2026-10-26T11:54:44Z — 2026-10-26T11:54:52Z. 0.42.1 is 392.22 (392.07–396.86), `.text` 385, `main` at `0x401123`. 0.42.2 is 230.71 (230.45–233.13), `.text` 383, `fib` still at `0x4010df`, `main` at `0x401121`. The new maximum is under the old minimum. gcc `-O2` is 130.07 (129.66–132.16). rustc `-O` is 192.92 (192.68–194.50). 0.42.2's minimum is above rustc's maximum.
- The hot path is `lea rdi, [r12-1]`, `call fib`, `add r13, rax`, `lea rdi, [r12-2]`, `mov r12, rdi`, `cmp r12, 2`, `jge`. Seven instructions, one taken branch. `n < 2` on entry is still `cmp` / `jl` / `mov rax, rdi` / `ret` before the pushes.
- `examples/lowlat/bench/book.lap` and `bench/src/parse.lap`, hosted `-O2`, `.text` via `objcopy -O binary -j .text` matches 0.42.1 (`cmp`). Neither source has this return shape, so the pass does not move them. They were not retimed.

## [0.43.0] - 2026-10-26

### Added
- `str` is `[]u8`. Sixteen bytes: the pointer at offset 0 and the `i64` length at offset 8. It is not a keyword, not a class, and not a heap string. `sizeof(str)` is 16. `let str = 1` is still a name. There is no libc. `vec` is not rewritten.
- A literal `"..."` in a `str` or `[]u8` destination stores the label and the decoded length. An interior NUL counts (`"a\0b"` has length 3). The extra trailing NUL that keeps `.ptr` a C string does not. `let p = "..."` and a `*u8` destination stay the pointer. `print("...")` is unchanged. A global `let s: str = "..."` is those two qwords.
- `s.len` is `i64`. `s[i]` is the existing slice check (`index out of range`, exit 1). Hosted code checks. `--freestanding`, `--flat`, and `--boot` check only with `--checked`. `s.ptr[i]` and `unsafe` do not check.
- `a == b` and `a != b`, when both names are a `str` or a `[]u8`, compare the length and then the bytes. Before the frame, that is the `if` and the `for i in 0..a.len` a programmer writes. There is no `memcmp`. `let x = a == b` and `if (a == b)` store 0 or 1. A compare in a `while` condition is `'==' on str in a while condition needs a local`. A slice compared with a scalar is still `a slice is not a scalar; read .ptr or .len`. A `[]i64` is not compared by content.
- `s[i..j]` is a local slice: pointer `s.ptr + i`, length `j - i`, `j` exclusive. The check is unsigned `i <= j` and `j <= s.len`. An empty range is legal. Failure is the same `index out of range`. `-> str` is `a slice cannot be returned`. An enum field is still not a slice, so `Result` does not carry a `str`.
- Hosted `print(s)` and `println(s)` on a `str` or `[]u8` are `write(1, s.ptr, s.len)`. `println` then writes the newline. The syscall uses the length. It does not call `__strlen`. A `*u8` still does. Freestanding stays `'print' needs the hosted runtime`.
- `tests/lang/str.lap` prints 5, 104, 1, 0, 0, 1, 3, `ell`, `hello`, 0, 0, `hello`, `via`, 0, 1, 3, 2, 2, 1, 16, 16, 2, and 1 at `-O0` and `-O2`. `tests/lang/str_oob.lap` and `tests/lang/str_range_oob.lap` write `index out of range` and exit 1. `tests/flat/str.lap` is the same image at both levels and is not booted. Two `-c` objects link `slen` (`T slen`, `U slen`, prints 5). `examples/words.lap` counts words and returns `Result<i64, i64>`: `one two three` prints 0 then 3, `  hi  ` prints 0 then 1, an empty string prints 0 then 0, a tab at index 3 prints 1 then 3, the prefix prints `one`, and the comparisons print 1, 1, and 0. The note is `docs/DESIGN_STRINGS.md`.

### Left out
- UTF-8, a heap `String`, format strings, interpolation, capacity, and `append`.
- An enum field of type `str`, and `Result` carrying a `str`. The text stays in the `str`. The `Result` carries an integer or a pointer.
- Returning a `str`. That is still `a slice cannot be returned`.
- Rewriting every existing `"..."` use into a `str`. An untyped `let` and a `*u8` stay a pointer. `vec` is not rewritten.
- Content comparison of a slice whose element is not `u8`. `memcmp`. Changing `strlen`, `strcpy`, or `strcmp`.
- `bits 16` and `bits 32` beyond the existing `[]T is a 64-bit value`.
- `sizeof([]u8)` as syntax. That form does not parse. `sizeof(str)` and `sizeof` of a slice value are 16.
- Hoisting `==` out of a `while` condition.

### Changed
- Language version is 0.43.0, on top of 0.42.1. 0.42.1 changed only the version string. The hosted `-O2` `fib` frame stays the 16-instruction path, and that window was not run again. The 0.42.0 `Result` / `?` lowering is unchanged: it is still the match, with no exceptions and no extra instruction. 0.41.0 traits and static dispatch are unchanged: the copy still calls the impl symbol, and there is still no vtable. The 0.40.1 hosted `-O2` `while` whose equal arm is cold stays: that arm is `je` after the back edge, the tail falls through, and `align 32` is not applied to that shape. The 0.39.1 `while` stays: the not-equal arm falls through, one global array is `[r8+index*scale]`, and that loop label is `align 32`. The 0.38.1 note rejected sharing one register between two scalars whose live ranges do not overlap. That pass is not emitted. The 0.37.2 note rejected aligning `.text` to 16 or 32, and 0.37.1 rejected a direct `arr[i].field` store. Neither is emitted here.

### Measured
- No timed bench was added to `make test`. `bench/lowlat`, the SPSC ring, `bench/slice`, the 0.39 enum-versus-`if` windows, the 0.40.1 `book` and `match` windows, the 0.41 trait listing, the 0.42 `Result` listing, and the 0.42.1 `fib` window were not run again.
- NASM listing (`nasm -f elf64 -l`), hosted. Each pair is the same function written with `str` and with `[]u8`. Local labels (`.L0`, `.Lslice_trap_0`) stay inside the function. The bytes are the same, including the cold trap that follows the last `ret`. The counts below stop at that `ret` and leave the trap out of the number. The frame is the slice-parameter frame (the callee copies 16 bytes). It is not the 0.41 slim frame and not the 0.42 enum-return frame. Listing produced 2026-10-26T11:11:12Z. Sources stayed in `/tmp/s43b`.
- `fn n(s: str) -> i64 { return s.len; }` and the `[]u8` form. `sub rsp` is `4883EC50` (80) at `-O0` and at `-O2`. `-O0`, from the label through the first `ret`: 29 and 29. The whole function through the last `ret` is 34 and 34. Hosted `-O2`: 37 and 37 through the first `ret`, 46 and 46 through the last.
- `fn nth(s: str, i: i64) -> i64 { return s[i]; }` and the `[]u8` form. The first `ret` is the successful return. `sub rsp` is `4883EC60` (96) at both levels. `-O0`: 55 and 55 through the first `ret`, 60 and 60 through the last. `-O2`: 69 and 69 through the first `ret`, 82 and 82 through the last.
- `fn eq(a: str, b: str) -> i64 { return a == b; }` against the handwritten `[]u8` function: if the lengths differ, return 0; `for i in 0..a.len`, if the bytes differ, return 0; return 1. The first `ret` is that length mismatch. `sub rsp` is `4883EC70` (112) at both levels. `-O0`: 63 and 63 through the first `ret`, 197 and 197 through the last. `-O2`: 95 and 95 through the first `ret`, 241 and 241 through the last.
- `let t: str = s[i..j]; return t.len` and the same statements with `[]u8`. `sub rsp` is `4883EC70` (112) at both levels. `-O0`: 83 and 83 through the first `ret`, 88 and 88 through the last. `-O2`: 103 and 103 through the first `ret`, 120 and 120 through the last.
- `fn show(s: str) -> i64 { print(s); return 0; }` against `write(1, s.ptr, s.len)` on a `[]u8`. `sub rsp` is `4883EC50` (80) at both levels. `-O0`: 56 and 56 through the first `ret`, 61 and 61 through the last. `-O2`: 64 and 64 through the first `ret`, 73 and 73 through the last. No `__strlen` and no extra instruction.

## [0.42.1] - 2026-10-26

### Changed
- Language version is 0.42.1, on top of 0.42.0. The only edit in `compiler/bootstrap-c/copihue.c` is that version string. No instruction selection changed. The hosted `-O2` frame of a self-recursive `fib` stays the 16-instruction path below. 0.42.0 `Result` and `?` are unchanged. The 0.41.0 trait copy still calls the impl symbol. The 0.40.1 cold-arm `while` and the 0.39.1 `align 32` loop stay.

### Not shipped
- The call and the frame, instruction by instruction. Hosted `-O2` of `bench/src/fib.lap`, `n >= 2`, is `cmp rdi, 2` / `jl`, `push r13`, `push r12`, `sub rsp, 8`, `mov r12, rdi`, `lea rdi, [r12-1]`, `call fib`, `mov r13, rax`, `lea rdi, [r12-2]`, `call fib`, `add rax, r13`, `add rsp, 8`, `pop r12`, `pop r13`, `ret`. Sixteen instructions. `n < 2` is `cmp` / `jl` / `mov rax, rdi` / `ret`, and that `jl` is taken before the pushes. gcc `-O2` does not use this shape: it splits even and odd (`sub rsp, 200`, one recursive `call`). rustc `-O` keeps one frame and turns the `n - 2` call into a loop (`cmp $3` / `ja`). Those two are algorithm changes.
- Which of those instructions run. One instrumented binary, same 16-instruction path, printed 165580140 visits with `n >= 2` and 165580141 visits with `n < 2`. Those are `F(41) - 1` and `F(41)`. The `n >= 2` path is `16 * 165580140` instructions and the base path is `4 * 165580141`. The sum is 3311602804. `push r13`, `sub rsp, 8`, `add rsp, 8`, and `pop r13` are `4 * 165580140` = 662320560, 20.0% of that sum. `mov r12, rdi` and the two `lea`s are the argument moves. `push r12` / `pop r12` stay while `r12` holds `n`.
- `perf`. This guest does not support hardware `cycles`, `instructions`, or `branches` (`perf stat` reports them as not supported), including as root. `perf stat -e cpu-clock` of the 0.42.0 binary, `taskset -c 0`, was 393.03 ms. That is the whole process, not an instruction mix. The visit counts above are the mix.
- Replacing `sub rsp, 8` / `add rsp, 8` with `push rax` / `pop rcx`. The entry, the base label, and `main` stay at `0x4010df`, `0x40111f`, and `0x401123`. Still 16 instructions. In the window below, 395.21 (394.75–397.03) against 393.21 (392.92–395.44). The ranges overlap. `.text` stays 385.
- One callee-saved register and no alignment pad, with `fib(n - 1)` still called before `fib(n - 2)`. `push r12`, `mov r12, rdi`, `lea rdi, [r12-1]`, `call`, `lea rdi, [r12-2]`, `mov r12, rax`, `call`, `add rax, r12`, `pop r12`, `ret`. Twelve instructions. The same three addresses, the gap filled with `nop`, so `.text` stays 385. In the window below, 394.15 (393.38–395.64) against 393.21 (392.92–395.44). The ranges overlap. The 662320560 instructions are not the time. This is the same result as the 0.31.0 reuse, now with the addresses held.
- The same twelve instructions calling `fib(n - 2)` before `fib(n - 1)`. Same addresses, `.text` 385. In the window below, 373.95 (373.69–375.15). The new maximum is under the old minimum. The frame is the form that did not separate. The difference that did is the call order. A call can store or call something else, and this compiler does not prove the callee is pure. It is not emitted.
- The second call as a loop: one frame, `acc += fib(n - 1)`, `n = n - 2`, until `n <= 3`, then `acc + n`. That is the rustc shape. In the window below, 231.43 (230.96–232.71). The new maximum is under the old minimum. `.text` 383, and `main` moved from `0x401123` to `0x401121`. rustc `-O` in the same rounds is 194.22 (193.57–195.38). The loop's minimum is above rustc's maximum. gcc `-O2` in the same rounds is 130.83 (130.25–131.67). Neither shape is emitted. Checksum 102334155 on every binary in the window.

### Measured
- Probe window 2026-10-26T10:58:47Z — 2026-10-26T10:59:04Z, `taskset -c 0`, one warmup and seven runs, alternating which binary ran first inside each round. Milliseconds, median (min–max). The 0.42.0 path is 393.21 (392.92–395.44). The forms that are not emitted are in the notes above. gcc `-O2` is 130.83 (130.25–131.67). rustc `-O` is 194.22 (193.57–195.38). Every binary printed 102334155.
- The 0.42.1 compiler emits the 0.42.0 `fib` bytes. `.text` stays 385. The version line is a NASM comment and is not in `.text`. `objcopy -O binary -j .text` of the two linked files matches (`cmp`). They were not timed against each other.

## [0.42.0] - 2026-10-26

### Added
- `enum Result<T, E> { Ok(T), Err(E) }` is a generic enum the program writes. It is not a compiler type. `Ok` and `Err` each have one field, and that field is still an integer or a pointer. `sizeof(Result<i64, i64>)` is 16. There are no exceptions, no unwinding, and no libc. `vec` is not rewritten.
- `expr?` returns early on `Err` and yields the `Ok` field. Before the frame is chosen it is the match a programmer writes: `Ok` then `Err`, and the `Err` arm is `{ return Result<T, E>::Err(e); }`. A call is bound with `let` immediately before the statement, because `match` of a call still needs a local. `a`, `s.o`, and `p->o` are places and are not lifted. `?` is postfix. Prefix `*` and `&` wrap it, so `*p?` is `*(p?)`. The early return uses the existing enum return (hidden pointer in `rdi`). An arm block may `return` instead of yielding a value. A block that does neither is still `match arm block needs a result`.
- The operand is not required to be named `Result`. It must have `Ok(T)` and `Err(E)`, and the function's `Err` field must be the same type. No conversion. A function that does not return an enum is `'?' needs a Result return`. A local that is not an enum is `'?' needs a local Result`. An `Option` is `'?' needs variants Ok(T) and Err(E) on 'Option'`. `Err` of `*u8` against `i64` is `error type '*u8' does not match 'i64' in '?'`. `?` on a call in a `while` condition is `'?' in a while condition needs a local Result` (the call is not hoisted). Omitting `Err` from `match` is still `match does not cover 'Err'`. `bits 16`, `bits 32`, and `naked` stay `an enum is a 64-bit value`.
- `tests/lang/result.lap` prints 8, -3, 9, 104, -4, and 16 at `-O0` and `-O2`. `tests/flat/result.lap` is the same image at both levels and is not booted. Two `-c` objects link `add1` (`T add1`, `U add1`, prints 9). `examples/parse_result.lap` parses a sum with `Result` instead of a magic code: `12+3` prints 0 then 15, `7` prints 0 then 7, `12+` prints 1 then 3, `12a` prints 1 then 2, and an empty string prints 1 then 0. The note is `docs/DESIGN_ERRORS.md`.

### Left out
- Exceptions, `panic`, unwinding, libc, and a heap `Result`.
- `From` / `Into`, and `?` converting `E`.
- `try` blocks, `?` on `Option`, and `Ok` or `Err` with zero fields or more than one.
- An `Ok` whose field is an enum. An enum field is still not an enum.
- Hoisting `?` out of a `while` condition.
- Rewriting `bench/src/parse.lap`, rewriting `vec`, or a trait-based `Result`.
- A second lowering that branches on the raw tag. The only lowering is the match.

### Changed
- Language version is 0.42.0, on top of 0.41.0. 0.41.0 traits and static dispatch are unchanged: the copy still calls the impl symbol, and there is still no vtable. The 0.40.1 hosted `-O2` `while` whose equal arm is cold stays: that arm is `je` after the back edge, the tail falls through, and `align 32` is not applied to that shape. The 0.39.1 `while` stays: the not-equal arm falls through, one global array is `[r8+index*scale]`, and that loop label is `align 32`. The 0.38.1 note rejected sharing one register between two scalars whose live ranges do not overlap. That pass is not emitted. The 0.37.2 note rejected aligning `.text` to 16 or 32, and 0.37.1 rejected a direct `arr[i].field` store. Neither is emitted here.

### Measured
- No timed bench was added to `make test`. `bench/lowlat`, the SPSC ring, `bench/slice`, the 0.39 enum-versus-`if` windows, the 0.40.1 `book` and `match` windows, and the 0.41 trait listing were not run again.
- NASM listing (`nasm -f elf64 -l`), hosted. `fn add1(a: Result<i64, i64>) -> Result<i64, i64>` with `let x = a?` against the same function written `let x = match a { Ok(v) => v, Err(e) => { return Result<i64, i64>::Err(e); } }`, then `return Result<i64, i64>::Ok(x + 1)`. Local labels (`.L0`, `.L1`) stay inside the function. The first `ret` is the `Err` return. The last `ret` is the unreachable `leave` / `ret` that already follows the `Ok` return. Listing produced 2026-10-26T10:36:47Z.
- Those two `add1` bodies are the same bytes. The frame is the enum-return frame (`push rbp`), not the 0.41 slim frame. `sub rsp` is `4881EC90000000` (144) at `-O0` and at `-O2`. `-O0`, from the label through the first `ret`: 122 and 122. The whole function through the last `ret` is 204 and 204. Hosted `-O2`: 138 and 138 through the first `ret`, 221 and 221 through the last.
- `let x = ok_i(n)?` against `let t = ok_i(n); let x = match t { ... }` is also the same bytes. `sub rsp` is `4881ECA0000000` (160) at both levels. `-O0`: 130 and 130 through the first `ret`, 212 and 212 through the last. `-O2`: 172 and 172 through the first `ret`, 282 and 282 through the last. No exception machinery and no extra instruction.

## [0.41.0] - 2026-10-26

### Added
- `trait Ord { fn lt(a: Self, b: Self) -> bool }`, `impl Ord for i64`, and `fn max<T: Ord>(a: T, b: T) -> T`. The bound is checked when the copy is generated. That copy calls the impl by its symbol (`lt$Ord$i64`, `call lt$Ord$i64`). There is no vtable and no extra instruction. `T: Ord + Eq` is two bounds, and both must hold. A failed bound is `type 'Point' does not implement 'Ord'`: the message names the type and the trait, and the copy is not created. An unknown trait name on the template is `unknown trait 'Nope'`, once.
- `a.lt(b)` is sugar for `lt(a, b)`. `p->f(a)` is `f(*p, a)`. The `(` is what makes it a call: `p.x` stays a field. If no user function has that name, one matching impl rewrites the call to the impl symbol. None, on a dot call, is `no method 'lt' for 'Point'`. Two is `ambiguous method 'lt' for 'i64'`. A user function named `lt` wins, including `a.lt(b)`.
- `bool` is a 64-bit signed integer, the same width as `i64`. A comparison used as a value is still `i64`. `if` tests nonzero in `rax`, so `print_int` of that `bool` prints 0 or 1. `trait`, `impl`, `Self`, and `bool` are not keywords.
- `enum Option<T> { None, Some(T) }` when the substituted field is an integer or a pointer. `Option<i64>::Some(7)`, `Option<*u8>::Some("hi")`, and `fn wrap<T>(v: T) -> Option<T>` use the existing enum return (hidden pointer in `rdi`). `sizeof(Option<i64>)` is 16. A field that becomes a struct is `an enum field must be an integer or a pointer`. A bare name is `enum 'Option' needs type arguments`. An enum is still not a type argument. The concrete `enum Option { None, Some(i64) }` tests are unchanged. `vec` is not rewritten.
- A mismatched method is `method 'lt' of impl 'Ord' for 'i64' does not match the trait`. A second impl is `type 'i64' already implements 'Ord'`. A missing method is `impl 'Ord' for 'i64' is missing method 'lt'`. Traits and impls are flat only (`a trait must be in the flat namespace`, `an impl must be in the flat namespace`). `--freestanding` and `--flat` call `max$1$i64` and `lt$Ord$i64` with no `syscall`. The note is `docs/DESIGN_TRAITS.md`.

### Left out
- Default method bodies, associated types, `trait Foo<T>`, `where` clauses, specialization, trait objects, and a vtable.
- UFCS (`Ord::lt`), a generic method, and `x.f::<T>()`.
- An impl for a slice, an array, a `vec`, or `own *T`.
- Rewriting `vec`, or rewriting every existing `Option`. The generic enum is one proof. `match` of a call still needs a local enum.
- A trait or an impl inside a module, `pub trait`, and a method with no parameter. Resolution needs the receiver.
- Const generics, higher-kinded types, and using a trait name as a value.

### Changed
- Language version is 0.41.0, on top of 0.40.1. 0.40.0 monomorphization is unchanged. The 0.40.1 hosted `-O2` `while` whose equal arm is cold stays: that arm is `je` after the back edge, the tail falls through, and `align 32` is not applied to that shape. The 0.39.1 `while` stays: the not-equal arm falls through, one global array is `[r8+index*scale]`, and that loop label is `align 32`. The 0.38.1 note rejected sharing one register between two scalars whose live ranges do not overlap. That pass is not emitted. The 0.37.2 note rejected aligning `.text` to 16 or 32, and 0.37.1 rejected a direct `arr[i].field` store. Neither is emitted here.

### Measured
- No timed bench was added to `make test`. `bench/lowlat`, the SPSC ring, `bench/slice`, the 0.39 enum-versus-`if` windows, and the 0.40.1 `book` and `match` windows were not run again. The sources stayed in `/tmp/gbytes`.
- NASM listing (`nasm -f elf64 -l`), hosted, after merging 0.40.1. Handwritten `fn lt_i64(a: i64, b: i64) -> i64 { return a < b; }` and `fn max_i64` that calls it, against `impl Ord for i64` (`lt$Ord$i64`) and `fn max<T: Ord>` instantiated as `max<i64>` (`max$1$i64`), whose body is `if (lt(a, b)) { return b; } return a;`. Local labels (`.L0`, `.L1`) stay inside the function. Listing produced 2026-10-26T09:33:41Z.
- `lt_i64` and `lt$Ord$i64` are the same bytes. `-O0`, from the label through the first `ret`: 41 and 41. The whole function through the last `ret` is 46 and 46. Hosted `-O2`: 33 and 33 through the first `ret`, 45 and 45 through the last. Both `-O0` frames are `sub rsp` with immediate `4883EC50` (80). Both `-O2` frames are the slim frame, `sub rsp, 8` (`4883EC08`).
- `max_i64` and `max$1$i64` are the same length and the same instructions. The only differing bytes are the 4-byte displacement of `call` (`E8`). In the generic file `main` sits between `lt$Ord$i64` and `max$1$i64`. The handwritten file emits `max_i64` immediately after `lt_i64`. Masking that displacement makes the bytes identical. `-O0`: 44 and 44 through the first `ret` (they differ at offset 29), 57 and 57 through the last. `-O2`: 42 and 42 through the first `ret` (they differ at offset 21), 68 and 68 through the last. Both `-O2` bodies are `push r12`, `push r13`, `sub rsp, 8`, the two moves into those registers, `call`, `test rax, rax`, `jz`, `mov rax, r13`, `add rsp, 8`, `pop r13`, `pop r12`, `ret`. No vtable and no extra instruction.

## [0.40.1] - 2026-10-26

### Changed
- Language version is 0.40.1, on top of 0.40.0. 0.40.0 monomorphization is unchanged. The numbers below were measured against 0.39.1, before 0.40.0 landed on main. This merge does not retime them. Hosted `-O2` rewrites one more shape of `while`. The body is straight-line statements around a single `if (x == k) { cold }`. The equal arm has a nested `if`, `while`, `match`, `break`, `continue`, `return`, or a call. The other statements do not, and they do not call. The tail after the `if` is not a `let`. The equal arm is placed after the back edge (`je`). The tail falls through and jumps back once. A straight `else` stays on that path. This is the 0.39.1 layout extended to a cold equal arm, including a field compare, which is not a direct leaf branch. `align 32` is not applied here. When that arm always returns or breaks, the compare is one field of `arr[i]`, and the tail loads another field of the same element into a register before writing `i`, the address is computed once (`imul` when the size is not a power of two) and both loads use it. `-O0`, `--freestanding`, `--flat`, `--boot`, `bits 16` / `bits 32`, a `let` in the tail, and a volatile array stay on the ordinary top-tested loop. `tests/lang/o2_outline.lap` prints the same four lines at `-O0` and `-O2`. The 0.39.1 `if`/`else` form is unchanged, including `align 32`.

### Not shipped
- `align 32` on the cold-arm loop. On the book, padding that loop to a 32-byte boundary moved `main` by 17 bytes. Book median 45.8 (45.3–49.7) against 48.7 (48.2–51.4) without a clean separation, and `match` went the wrong way: 47.5 (47.4–51.0) against 46.3 (46.1–47.2), the new minimum above the old maximum. Without the pad the book separates and `match` does not move. The pad is not emitted.
- The address alone, and the branch layout alone. With `insert` and `main` held at the same addresses, the 0.39.1 book loop is 48.74 (48.14–49.05). Moving the cold arm and still computing `*12` twice is 45.18 (44.79–46.11). Computing the address once and leaving the cold arm in the middle is 47.92 (47.61–48.28); that range overlaps the old one. Both changes together are 37.49 (36.79–37.59), and gcc `-O2` in those rounds is 37.56 (37.23–38.04). The ranges of the pair and gcc overlap. Neither change is the whole gap. The compiler emits the pair as one shape of `while`.
- Replacing `imul $12` with `lea (i,i,2)` / `lea (base,i,4)`. On a 256-node miss walk, 400000 times, the two-`lea` form is 267.54 (267.35–267.76) and one `imul` of the same address is 267.61 (267.12–269.91). The ranges overlap. `*12` stays `imul`. `*10` stays `imul`, as in 0.30.1 and 0.39.1.
- Hoisting the id reload. The same walk with `id` reloaded from a stack slot each iteration is 293.68 (293.43–293.91), against 293.66 (293.25–295.93) when `id` is already in a register and copied to `rbx`. The ranges overlap. The book still compares with `[rbp-8]`.
- `fib`. Copihue is the two-call form. gcc `-O2` splits even and odd. rustc `-O` turns the second call into a loop (`n = n - 2`). Those are algorithm changes. The bytes are the 0.39.1 bytes. In the bench window below, copihue 392.17 (391.90–395.80), gcc 129.81 (129.53–130.21), rustc 192.69 (192.49–193.03). Checksum 102334155.
- `vec` push. The bench is `examples/lowlat/bench/vec.lap`, checksum `499999 500000 1000000`. Copihue and gcc tie: 8.44 (7.30–11.14) and 7.33 (7.07–8.48). rustc `-O` is 4.28 (4.10–5.03). The rust maximum is under the copihue minimum. The push loop is a length/capacity compare and an indexed store. The sum that follows is `paddq` unrolled by 16. That SIMD sum is not emitted. The bytes are the 0.39.1 bytes.
- The motor in `match` (`cross`) is calls and nested tests, not this `while`. It is not rewritten. A general inversion of `while` stays out, as in 0.27.2.

### Measured
- Probe window 2026-10-26T08:29:56Z — 2026-10-26T08:30:00Z, `taskset -c 0`, one warmup and seven runs, alternating order. Three loops that are not the book. A counted scan of a 12-byte struct (`k` then `v`, cold `return`) goes from 34.70 (33.89–37.40) to 23.06 (22.60–23.23). The new maximum is under the old minimum. A 32-element `i64` scan whose equal arm is twenty nested `if`s goes from 10.36 (10.15–10.81) to 7.27 (6.89–8.61). The new maximum is under the old minimum. That second loop has no second field load, so the difference is the branch layout. A 256-node link walk, 400000 misses, goes from 293.30 (293.10–295.28) to 267.21 (266.84–268.19). The new maximum is under the old minimum. In the earlier probe window 2026-10-26T08:28:00Z — 2026-10-26T08:28:07Z the same walk is 267.33 (266.89–270.25) against gcc `-O2` 266.93 (266.65–268.83). Those ranges overlap. Checksums stayed 200000, 12800000, and 102000000.
- Paired window 2026-10-26T08:31:01Z — 2026-10-26T08:31:24Z, one warmup and seven runs, alternating which binary ran first inside each round. Milliseconds, median (min–max). The before binary is 0.39.1. The after binary is this rewrite. `book`, `match`, `pool`, `fib`, `parse`, `sort`, and `list` use `taskset -c 0`. `spsc` uses `0,1`. `spmc`, `mpmc`, and `tpool` use `0,1,2,3`. `lpool` is `bench/lowlat/pool.lap` on cpu 0. `vec` is `examples/lowlat/bench/vec.lap` on cpu 0. Checksums stayed 2160927, 2853449, 2052000, 102334155, 41421435022848, 1070217027633, 274869518336, 500000500000, 1000000, and `499999 500000 1000000`. Every bench except `book` and `match` is the same bytes as 0.39.1. `parse` `.text` stays 618. `book` `.text` went from 3812 to 3793. `match` `.text` went from 5024 to 5005. `insert` stays at `0x40166b`. The cancel loop head stays at `0x401990` (`cancel.L52`). `main` moved from `0x401cfa` to `0x401ce7`.
- `book` 48.22 (48.11–48.55) to 36.86 (36.63–37.35). The new maximum is under the old minimum. gcc `-O2` in the same rounds is 37.36 (37.16–37.65), checksum 2160927. The ranges overlap. The ratio of the medians to gcc is 0.99.
- `match` 46.08 (45.97–46.47) to 45.66 (45.40–45.79). The new maximum is under the old minimum. gcc `-O2` in the same rounds is 31.93 (31.78–32.94), checksum 2853449. The ratio of the medians to gcc is 1.43. The inner cancel walk is the loop above. `cross` is unchanged.
- `pool` 12.18 (11.94–12.32) and 12.17 (11.95–12.49). `fib` 392.07 (391.86–396.00) and 392.17 (391.90–395.80). `parse` 13.59 (13.39–13.68) and 13.57 (13.51–13.72). `sort` 51.79 (51.71–52.55) and 51.70 (51.64–52.07). `list` 39.66 (39.51–39.93) and 39.76 (39.23–40.01). `lpool` 19.78 (19.59–20.16) and 19.89 (19.76–20.12). The ranges overlap. Same bytes.
- `spsc` 51.16 (47.58–53.12) and 55.96 (50.02–62.72). `spmc` 288.28 (221.77–327.95) and 291.40 (252.35–318.76). `mpmc` 191.71 (164.04–226.11) and 182.85 (166.34–241.68). `tpool` 273.08 (230.32–344.69) and 277.44 (266.22–352.68). The ranges overlap. Same bytes.
- `vec` 8.44 (7.30–11.14) and 7.48 (7.32–9.70). The ranges overlap. Same bytes. gcc and rustc are in the not-shipped note above; they ran in this window.

## [0.40.0] - 2026-10-26

### Added
- `fn max<T>(a: T, b: T) -> T` and `struct Par<A, B>` are generic. The compiler emits one ordinary copy for each combination the program uses. There is no dictionary and no runtime cost. A type argument is an integer, a pointer (`*T`, `*mut T`, `*volatile T`), or a struct, including an instantiated generic struct. `mut` is not part of the type, so `*mut i32` and `*i32` are one copy. An enum, a slice, an array, a `vec`, or `own *T` is rejected. `vec` and `Option` are not rewritten.
- `max(a, b)` infers `T` from the arguments. A bare `T` binds the whole argument type, including a pointer. A literal is `i64`, so `max(1, 2)` is `max<i64>`. Two arguments that disagree are `type argument 'T' is 'i32' and 'i64' in 'max'`. Nothing to infer from is `cannot infer type argument 'T' for 'make'`. `*T` against `*volatile u8` is `cannot infer type argument 'T' for 'star' from '*volatile u8'`. `max<i32>(a, b)` is the explicit form; a literal that fits is then checked as usual. The wrong count is `function 'max' takes 1 type argument, not 2`.
- The symbol is stable and works with modules and `-c`. `max<i32>` is `max$1$i32`. `id<*u8>` is `id$1$p$u8`. `Par<i32, *u8>` is `Par$2$i32$p$u8`. `Box<Par<i32, u8>>` is `Box$1$Par$2$i32$u8`. Inside a module that name is wrapped: `mem__max$1$i32`. The template is not a symbol. The defining object emits `global max$1$i32`. `extern fn max<T>` emits `extern max$1$i32`. `>>` inside a type-argument list is two `>`. A value `x >> 2` stays a shift, and `a < b` stays a comparison.
- There are no traits. The operation is checked when the copy is generated. `cannot apply '+' to 'Point' in 'add<Point>'` names the operator, the type, and the instantiation. The diagnostic points at the template. Integer copies keep that width's truncation. A parameter `s: []T` infers `T` from the element. `[]T` is still not a type argument. A struct literal writes the arguments (`Par<i32, i64> { a: 4, b: 5 }`). `--freestanding` and `--flat` use the same code when the function does not need `malloc`. The note is `docs/DESIGN_GENERICS.md`.

### Left out
- Traits, interfaces, `where` clauses, and specialization.
- Generic enums, generic methods, and using a generic name as a value (`let f = max`).
- A type argument that is an enum, a slice, an array, a `vec`, or `own *T`.
- Rewriting `vec` or `Option`.
- Const generics, higher-kinded types, and a generic global.
- COMDAT or a weak symbol, so two `-c` objects that both emit the same body still fail at `ld`.
- Inferring the arguments of a struct literal. Returning a struct from a generic function stays the unchecked `rax` path of a handwritten struct return.
- A `bits 16` or `bits 32` generic is not in the suite. The copy keeps `bits` and `naked`, and a `bits 16` `max<i32>` assembled; it was not booted.

### Changed
- Language version is 0.40.0, on top of 0.39.1. The 0.39.1 hosted `-O2` `while` whose body is one `if (x == k)` stays: the not-equal arm falls through, one global array is `[r8+index*scale]`, and that loop label is `align 32`. The 0.39.0 enum return (hidden pointer in `rdi`), pass-by-value, `_`, block arms, globals, and struct fields stay. Hosted `-O2` still loads an enum tag once into `rbx`. The 0.38.1 note rejected sharing one register between two scalars whose live ranges do not overlap. That pass is not emitted. The 0.37.2 note rejected aligning `.text` to 16 or 32, and 0.37.1 rejected a direct `arr[i].field` store. Neither is emitted here.

### Measured
- No timed bench was added to `make test`. `bench/slice`, `bench/lowlat`, and the 0.39 enum-versus-`if` windows were not run again. The sources stayed in `/tmp`.
- NASM listing (`nasm -f elf64 -l`), hosted, of `fn max_i32(a: i32, b: i32) -> i32 { if (a > b) { return a; } return b; }` against `fn max<T>(a: T, b: T) -> T` instantiated as `max<i32>`. The label length is not counted. `sub rsp, __frame_...` resolves to the same immediate (`4883EC50`, 80) in both. Listing produced 2026-10-26T08:11:52Z.
- `-O0`, from the label through the first `ret`: 52 bytes and 52 bytes. That `ret` is `return a`. After it, both still have the unreachable `jmp` and `return b`. The whole function through the last `ret` is 65 bytes and 65 bytes.
- Hosted `-O2`, from the label through the first `ret`: 43 bytes and 43 bytes. The first instruction is `cmp rdi, rsi`. That `ret` is the `a <= b` path (`movsxd` into `r12` and `r13`, then `mov rax, r13`). The `a > b` path is `jg` to `mov rax, rdi` / `ret` after that first `ret`. The whole function through the last `ret` is 59 bytes and 59 bytes. The instantiated copy adds no instruction. The same listing after merging 0.39.1, at 2026-10-26T08:18:23Z, is those same four counts.

## [0.39.1] - 2026-10-26

### Changed
- Language version is 0.39.1, on top of 0.39.0. Hosted `-O2` rewrites one shape of `while`. The body is straight-line statements around a single `if (x == k) { A } else { B }`. There is no nested `if`, `while`, `match`, `break`, or `continue`, and neither the condition nor the body calls. The compare is one `cmp` / `jcc` (`can_branch_cond`). The equal arm is the branch (`je`). The not-equal arm falls through, and each arm jumps back to the test. If the body indexes exactly one non-volatile global array, `lea r8, [name]` runs once before the loop and that array is `[r8+index*scale]` instead of a disp32 index. The loop label is NASM `align 32`. `-O0`, `--freestanding`, `--flat`, `--boot`, `bits 16` / `bits 32`, two global arrays, a call, and `asm()` stay on the ordinary top-tested loop. `tests/lang/o2_eqfall.lap` prints the same five lines at `-O0` and `-O2`.

### Not shipped
- The other differences in the hot loops, measured and left as they were. Multiplying by 10 stays `imul`. A modulo by a constant that is not a power of two stays `idiv`. A `while` is not inverted. Sort and `vec` push are not rewritten. `align` is not applied to every function or every loop (that was 0.37.2, and it made `parse` slower).
- `parse`, instruction by instruction. The 0.39.0 digit path, same bytes as 0.38.1, ten instructions, two taken branches: `movzbq 0x402004(%r12)`, `cmp $44` / `jne` into the digit arm, `lea -0x30`, `imul $10`, `add`, then a join `add $1` / `jmp`. gcc `-O2` walks a pointer. The digit path is the back edge: `lea (%rdx,%rdx,4)` and `lea -0x30(%rcx,%rdx,2)`, eight instructions, one taken `jne`. The fill is `mul` by `0xcccccccccccccccd`, `shr $3`, and `cmov`, not `idiv`. rustc `-O` unrolls the same loop by two and uses the same two `lea`s plus `add $-48`. The load is `movzbl disp(%rsp,%rdx,1)`.
- `sort`. Both inner shifts are already a taken `jg` back to the memory move. Copihue addresses `a[j]` as `disp(%rbp,%r13,8)` and keeps the bounds compare on the outer index. gcc `-O2` keeps the base in `%rcx`, shifts with `mov %rdx,(%rcx,%rax,8)`, and strength-reduces the fill `i * 97` to `add $0x61` / `and $0xfff`.
- `vec` push, fast path. Copihue compares length with capacity, takes `jb` over the grow, then scales the index by 8. gcc `-O2` keeps the end pointer in `%rsi` and the capacity in `%rbp`: `cmp` / `jne` / `mov %rbx, (%rsi)` / `add $8`. One taken branch, no scale.
- Which difference is the time. The fill's two `idiv`s are not the hot loop. A probe runs that fill 64 times (`/tmp`, not a bench). `idiv` median 21.75 (21.48–25.41) ms, the gcc magic multiply 6.32 (6.08–6.42). The ranges do not overlap. One fill is about 0.24 ms. `parse` spends about 8 ms in the inner loop, so the magic multiply is not the change. Replacing `imul $10` in the aligned loop with two `lea`s (`*5` then `*2`) is slower: 14.39 (14.17–14.65) against `imul` 13.56 (13.16–13.77). The minimum of the two-`lea` form is above the `imul` maximum. The gcc three-component `lea -48(c,v*2)` after `lea (v,v,4)` is faster by less: 13.09 (12.92–13.24), and its maximum is under the `imul` minimum. That is about 0.5 ms, not the 8 ms. It is not emitted. `*10` stays `imul`, as in 0.30.1.
- The same new loop bytes are slow when the test shares its 32-byte chunk with the `lea`, and fast when the label is on the next boundary. With no pad, `L10` is `0x4011aa`. A pad of 21 bytes puts it at `0x4011bf` (median 23.26 ms). A pad of 22 bytes puts it at `0x4011c0` (13.73 ms). Pads 23 through 28, and pad 32, stay at 13.5–13.7 ms. `align 32` is that boundary for this loop only. It is not the 0.37.2 pass.
- `sort`, copihue against gcc `-O2`, same checksum 1070217027633. Copihue 51.69 (51.60–51.73), gcc 72.43 (72.17–72.50). gcc's minimum is above copihue's maximum. Copying the gcc shape is not a win.
- `vec`, the bench in `examples/lowlat/bench/vec.lap`, checksum `499999 500000 1000000`. Copihue 7.16 (7.02–7.24), gcc 6.97 (6.78–7.50). The ranges overlap. The end pointer is not emitted.
- rustc `-O` `parse` in the same probe window: 13.26 (12.53–15.16) against the new Copihue binary 13.54 (13.38–13.72). The ranges overlap. The unroll and the SIMD fill are not emitted. Probe window 2026-10-26T07:29:10Z — 2026-10-26T07:29:12Z, `taskset -c 0`, one warmup and seven runs, alternating order.

### Measured
- Paired window 2026-10-26T07:26:52Z — 2026-10-26T07:27:13Z, one warmup and seven runs, alternating which binary ran first inside each round. Milliseconds, median (min–max). The before binary is 0.39.0. The after binary is this rewrite. The twelve benches are the same bytes as 0.38.1; 0.39.0 does not change them. `book`, `match`, `pool`, `fib`, `parse`, `sort`, and `list` use `taskset -c 0`. `spsc` uses `0,1`. `spmc`, `mpmc`, and `tpool` use `0,1,2,3`. `lpool` is `bench/lowlat/pool.lap` on cpu 0. Checksums stayed 2160927, 2853449, 2052000, 102334155, 41421435022848, 1070217027633, 274869518336, 500000500000, and 1000000. Every bench except `parse` is the same bytes as 0.39.0. `parse` `.text` went from 586 to 618. The inner label is `main.L10` at `0x4011c0`.
- `parse` 21.7 (21.3–21.9) to 13.6 (13.5–14.2). The new maximum is under the old minimum. gcc `-O2` in the same rounds is 13.0 (12.9–13.3), checksum 41421435022848. The ratio of the medians to gcc goes from 1.67 to 1.05.
- `book` 48.3 (48.1–48.9) and 48.4 (48.2–48.6). Same bytes. `match` 46.1 (45.9–46.7) and 46.1 (45.8–46.5). `pool` 12.2 (12.1–12.3) and 12.1 (11.9–13.4). `fib` 392.7 (391.9–399.5) and 392.0 (391.9–394.4). `sort` 52.3 (52.1–52.5) and 52.7 (52.2–54.1). `list` 39.9 (39.7–42.1) and 39.9 (39.6–40.0). `lpool` 20.0 (19.8–20.1) and 19.9 (19.8–20.3). The ranges overlap. Nothing in those binaries changed.
- `spsc` 47.2 (40.5–54.8) and 54.2 (44.5–60.8). `spmc` 223.6 (211.3–262.7) and 256.5 (235.2–268.9). `mpmc` 155.1 (150.0–167.5) and 157.8 (147.9–164.3). `tpool` 231.8 (207.8–259.2) and 230.4 (198.0–266.8). The ranges overlap. Those four binaries match 0.39.0 byte for byte.

## [0.39.0] - 2026-10-26

### Added
- `fn make(n: i64) -> Option` returns the enum through a hidden caller pointer in `rdi`. `rax:rdx` is not used: `Color` is 8 bytes, `Option` is 16, and `Pair` is 24, so one ABI covers every size. The callee saves `rdi` in an anonymous frame slot and writes the bytes through that pointer. After the drops, `rax` holds the address. Real arguments shift: the first five use `rsi`, `rdx`, `rcx`, `r8`, and `r9`, and the sixth is at `[rbp+16]`. `let x = give()` writes `x`. `return give()` forwards the caller's pointer. A discarded call allocates a temporary. `return o` from `-> i64` is still `an enum cannot be returned`.
- A parameter is still passed by address and copied. A global, a struct field, and a call that returns the enum take the same path. Assigning the parameter does not change the caller. Passing the same value twice is a copy, not a move.
- `_` covers the variants that are left and skips `ud2`. `Option::_` is `'_' is not a variant`. `_(x)` is `'_' has no fields` and does not cover. A second `_` is `'_' is already matched`. An arm after `_` is `arm after '_' is unreachable`. A block after `=>` is the arm. The last statement has to be an expression, or the caret is on `{` and the message is `match arm block needs a result`.
- `let g: Option;` is a zeroed BSS global. Tag 0 is `None` when `None` is first. An initializer is `an enum global starts at zero; assign it in a function`. `struct Box { o: Option, n: i64 }` can be stored, copied, returned, and matched, including `p->o`. An array of enums is still `an enum cannot be an array element`.
- Hosted `-O2` loads the tag once (`mov rbx, [slot]`, or `mov rbx, [name]`, or one load through a saved field pointer) and each arm is `cmp rbx, imm` / `jne`. The body may clobber `rbx`; the next compare is reached only by `jne`. `-O0`, `--freestanding`, and `--flat` still compare the tag in memory, so `tests/freestanding/enum.lap` and `tests/flat/enum.lap` keep the same bytes. The `Some` field is still spilled to a slot and reloaded.

### Left out
- `match` of a constructor, of a call, or of `*p` when `p` points at the enum (`match needs a local enum`).
- `|` patterns, guards, named fields, and an enum nested as a field.
- An enum inside a `module`, `bits 16`, `bits 32`, `naked`, `interrupt fn`, and `syscall fn`. An indirect call that would return an enum is `an indirect call cannot return an enum`.
- A slice element, an array element, and a `vec` element. An `own *T` field is still rejected, so a variant does not drop.
- Removing the payload spill. The register compare does not change `-O0`.

### Changed
- Language version is 0.39.0, on top of 0.38.1. The 0.38.1 note rejected sharing one register between two scalars whose live ranges do not overlap. That pass is not emitted. The 0.38.0 enum layout, exhaustive `match`, and `ud2` stay. The 0.37.2 note rejected aligning `.text` to 16 or 32, and 0.37.1 rejected a direct `arr[i].field` store. Neither is emitted here.

### Measured
- No timed bench was added to `make test`. `bench/slice` and `bench/lowlat` were not run again. The sources stayed in `/tmp`. Both programs print `80000000` and then `1`. The value is built once, outside an 80000000-iteration loop. `taskset -c 0`, one warmup and seven runs, `python` `time.perf_counter`. The 0.38 binary is `cb4dd52`. The `-O0` assembly of the `match` program is the same in both compilers.
- NASM listing (`nasm -f elf64 -l`), `-O0`, of `pick`, from the label through the first `ret`: 70 bytes on 0.38.0 and on 0.39.0. The `if` on `struct Opt { tag: i64, val: i64 }` is 76. A difference of 6. The 70 includes `ud2` (2 bytes), which a tag of 0 or 1 does not execute. After that `ret` both functions still have the unreachable `xor rax` / `leave` / `ret` (5 bytes). Hosted `-O2` is the change: 0.38 compares `qword [rbp-16]` twice; 0.39 does `mov rbx, [rbp-16]` once and then `cmp rbx, imm` twice. Both still spill the `Some` field (`mov [rbp-40], rax` / `mov rax, [rbp-40]`) and `push`/`pop` the sum. The `if` loads the tag once into `rax` and adds the field. Neither loop is unrolled.
- Window 2026-10-26T06:58:33Z — 2026-10-26T06:58:34Z, 0.39 `match` then 0.39 `if` on each round. `match`: 62.4, 60.8, 59.8, 63.5, 63.8, 63.6, 65.7 ms, median 63.5 (59.8–65.7). `if`: 57.0, 62.8, 63.7, 66.7, 67.5, 56.4, 64.0 ms, median 63.7 (56.4–67.5). The ranges overlap.
- Window 2026-10-26T06:58:34Z — 2026-10-26T06:58:35Z, 0.39 `if` then 0.39 `match`. `if`: 63.0, 70.8, 64.9, 65.5, 68.4, 67.5, 70.7 ms, median 67.5 (63.0–70.8). `match`: 61.9, 61.8, 61.5, 61.4, 59.9, 65.3, 62.1 ms, median 61.8 (59.9–65.3). The ranges overlap. The `if` median moved (63.7 against 67.5). The `match` median moved (63.5 against 61.8). The ratio of the medians is not stable.
- Window 2026-10-26T06:58:35Z — 2026-10-26T06:58:36Z, 0.38 `match` then 0.39 `match`. 0.38: 63.2, 65.1, 75.1, 62.3, 62.4, 64.7, 65.4 ms, median 64.7 (62.3–75.1). 0.39: 59.9, 61.3, 57.1, 59.2, 67.8, 57.9, 64.5 ms, median 59.9 (57.1–67.8). The ranges overlap.
- Window 2026-10-26T06:58:36Z — 2026-10-26T06:58:37Z, 0.39 `match` then 0.38 `match`. 0.39: 58.4, 66.5, 58.3, 63.2, 65.3, 65.9, 64.2 ms, median 64.2 (58.3–66.5). 0.38: 62.4, 62.4, 62.4, 62.4, 64.6, 62.4, 62.3 ms, median 62.4 (62.3–64.6). The ranges overlap. In this window the 0.38 median is the lower one. The register load does not separate from the spill, the second compare, or the `push`/`pop` of the sum.

## [0.38.1] - 2026-10-26

### Changed
- Language version is 0.38.1, on top of 0.38.0. The only edit in `compiler/bootstrap-c/copihue.c` on top of 0.38.0 is that version string. No instruction selection changed. The 0.38.0 enums and `match` are unchanged.

### Not shipped
- Hosted `-O2` sharing of one register by two scalars whose live ranges do not overlap. The first assignment stayed the 0.33.1 plan: callee-saved `r12`–`r15` first, names that cross a call before names that do not, then `r10` and `r11` only for names that do not cross a call. A second pass, only in a function that contains a call, placed a name that had stayed on the stack into a register that already held another name. It did not open another callee-saved slot. A name live across a call still could not use `r10` or `r11`. `own *T` was kept live until the return, because the drop is not an AST use. The overlap test was a backward walk of `if`, `while`, `break`, `continue`, and `return`. That is not the 0.33.1 share, which used a straight first-to-last tick, recorded a `while` condition before the body, and miscompiled the order book. `-O0`, `--freestanding`, `--flat`, `--boot`, and `bits 16` / `bits 32` were unchanged. This pass is not emitted.
- Choice, before the change. Hardware `cycles` and `instructions` are not available in this guest (`perf stat` reports them as not supported), so the split is dynamic instruction counts from one counter on each basic block of the 0.37.2 binaries, and `perf` `cpu-clock` at 4999 Hz for which function is running. The cpu-clock samples inside `fib` land on one `cmp` often enough that they are not an instruction mix. `book`, `fib`, and `parse` do not use `enum`, and their 0.38.0 text matches that count. Checksums stayed 102334155, 41421435022848, and 2160927.
- `fib`. 3311603014 instructions. `call`, `ret`, the frame (`sub`/`add rsp`), and the `push`/`pop` of `r12`/`r13` are 50.0%. The other 50.0% is the compare, the two `lea`s, and the add. Stack slots of a local that missed a register are 0. A leaf inliner does not apply: `fib` calls itself. The register plan already keeps `n` and the first result in `r12` and `r13`.
- `parse`. 337246641 instructions. Work is 100.0%. The inner loop is `movzx`, `imul`, `add`, and `jmp`, all in registers. The only stack operand on the timed path is `cmp r15, [rbp-16]` for the outer trip count, 513 times, 0.0002%. There is one call, the final print.
- `book`. 759730534 instructions. Work is 93.1%. Stack slots are 5.1%, and 4.03% of all instructions are one reload, `mov rbx, [rbp-8]`, the id in `cancel`'s order walk (30610896 times). Call, return, and frame traffic is 1.7%. The scratch `push`/`pop` of a field store is 0.1%. `cpu-clock` (3586 samples in the binary): `cancel` 71.8%, `find_level` 10.3%, `main` 7.2%, `best_ask` 3.3%, `rnd` 3.2%, `best_bid` 2.4%, `take` 0.9%, `insert` 0.8%.
- That is why the register pass was the one measured, not a leaf inliner. The 0.33.1 inliner (a direct call, no nested call, at most six scalar parameters, body weight at most 40, four passes, the result written into a destination local during codegen) made the book 57.21 against 49.74 and the pool 14.94 against 14.25. An AST inliner before register allocation would still be inlining leaves. Leaf-call overhead is 1.7% of the book's instructions, none of `parse`'s, and `fib`'s calls are not leaves. The reload in `cancel` is a name that dies before `nxt` is born on the match path and stays in `r10` on the miss path, so the two can share `r10`. On that build, `cancel` used `mov rbx, r10` instead of `mov rbx, [rbp-8]`. `main` kept `side` in `r15` after `op` died. `match`, `spmc`, `mpmc`, and `tpool` dropped a few stack slots the same way. `fib`, `parse`, `pool`, `sort`, `list`, `spsc`, and `bench/lowlat/pool` were the same bytes.
- Paired window 2026-10-26T06:21:59Z — 2026-10-26T06:22:27Z, one warmup and seven runs, alternating which binary ran first inside each round. Milliseconds, median (min–max). The before binary is 0.38.0. The after binary is the share pass. `book`, `match`, `pool`, `fib`, `parse`, `sort`, and `list` use `taskset -c 0`. `spsc` uses `0,1`. `spmc`, `mpmc`, and `tpool` use `0,1,2,3`. `lpool` is `bench/lowlat/pool.lap` on cpu 0. Checksums stayed 2160927, 2853449, 2052000, 102334155, 41421435022848, 1070217027633, 274869518336, 500000500000, and 1000000.
- `book` 49.4 (49.1–50.6) to 50.1 (49.7–50.9). The ranges overlap. `.text` went from 3812 to 3800. The median did not fall.
- `match` 47.0 (46.6–47.2) to 46.9 (46.5–47.4). Overlap. `.text` 5024 to 4995. `pool` 13.0 (12.8–13.7) to 13.1 (12.8–14.4). Overlap. Same 869 bytes. `fib` 393.3 (392.8–395.0) to 393.2 (392.7–396.4). Overlap. Same 385 bytes. `parse` 22.8 (21.9–23.0) to 22.8 (22.0–23.2). Overlap. Same 586 bytes. `sort` 52.9 (52.6–85.0) to 53.4 (52.7–75.3). Overlap. Same 659 bytes. `list` 40.6 (40.3–41.3) to 41.0 (40.6–42.0). Overlap. Same 586 bytes. `lpool` 21.0 (20.7–22.2) to 21.3 (20.6–21.7). Overlap. Same 775 bytes.
- `spsc` 73.3 (51.2–84.1) to 58.7 (52.9–65.9). Overlap. Same 706 bytes. `spmc` 326.0 (274.9–393.0) to 269.9 (237.4–298.9). Overlap. `.text` 1663 to 1658. `mpmc` 216.4 (198.1–254.9) to 216.8 (190.5–260.2). Overlap. `.text` 1932 to 1927. `tpool` 304.6 (285.9–330.9) to 282.0 (243.2–329.5). Overlap. `.text` 1506 to 1501.
- No bench has a new maximum under the old minimum, and the book median moved the wrong way inside the old range. The pass is not kept. `fib` stays about 3× C. The book stays about 1.28× C and 1.48× Rust, `match` about 1.43×, `parse` about 1.6×, and `vec` push about 1.6× Rust. Those ratios are the earlier windows. They were not retimed here.

## [0.38.0] - 2026-10-26

### Added
- `enum Name { None, Some(i64), ... }` is a sum type. A variant has zero or more fields. A field is an integer or a pointer. The value is an `i64` tag at offset 0 and a payload from offset 8, aligned to each field and rounded up to 8. `sizeof` is that size. `Option` is not a compiler type: the program writes the enum. `enum` and `match` are contextual, not keywords, so `let enum = 1` and `match(1)` stay a name and a call.
- `Option::Some(7)` and `Option::None` write a local: the slot is zeroed, then the tag and the fields. `x = y` copies the bytes when both sides are the same enum. A parameter is passed by address and copied, the same way a struct is. A constructor argument fills a temporary of that size.
- `match e { None => 0, Some(n) => n }` is an expression. `e` is a local or a parameter. Every variant is required (`match does not cover 'None'`). A duplicate arm is `variant 'Some' is already matched`. A field of the wrong type is `expected i64, found *u8`. The wrong arity is `variant 'Some' takes 1 field, not 0`. The lowering is `cmp qword [slot], tag` / `jne`. A tag that matches nothing is `ud2`. There is no heap and no libc. `--freestanding` and `--flat` use the same code when the enum does not need `malloc`.
- Hosted `-O2` keeps the enum on the stack and builds a normal `rbp` frame for a function with an enum parameter. The short `push`/`pop` frame has no `rbp`. Copying the tag through that frame wrote the caller's slots: `take` of an `Option` that was not the first local returned the wrong value. `tests/lang/enum_opt.lap` prints 2 and then 40 for that call. The `i64` beside the enum stays 40.

### Left out
- Returning an enum. `rax` holds one scalar, and a struct declared `-> T` already comes back only in `rax`. `-> Option` and `return o` are `an enum cannot be returned`.
- An enum global (`an enum must be a local or a parameter`), a struct field, a slice element, an array element, and a `vec` element.
- An enum inside a `module`. `pub enum` outside a module is the existing `pub is only valid inside a module`.
- `bits 16`, `bits 32`, and `naked`, including 64-bit `naked` (`an enum is a 64-bit value`).
- `match` of a pointer, of `*p`, or of a constructor that is not stored in a local (`match needs a local enum`). `&o` is the address of the bytes.
- `_`, `|` patterns, guards, block arms, named fields, and an enum nested as a field. An `own *T` field is rejected, so a variant does not drop. Reassignment copies the bytes.
- A `match` of only literals is `i64`, so `let x: i8 = match ... => 1` is `expected i8, found i64`. An arm that is itself an enum is `an enum is not a scalar; match it`.

### Changed
- Language version is 0.38.0, on top of 0.37.2. The 0.37.2 note rejected aligning `.text` to 16 or 32, and 0.37.1 rejected a direct `arr[i].field` store. Neither is emitted here. The 0.37.0 `vec` of structs, owning move, and slice view are unchanged.

### Measured
- No timed bench was added to `make test`. `bench/slice` and `bench/lowlat` were not run again. The sources of this comparison stayed in `/tmp`.
- NASM listing (`nasm -f elf64 -l`), `-O0`, of `pick`. The enum `pick` copies an `Option` parameter, matches `None => 0` and `Some(v) => v`, stores that in a local, and returns it. Bytes from `pick` through the first `ret`: 70. The same shape on `struct Opt { tag: i64, val: i64 }`, with `if (o.tag == 0) n = 0; else n = o.val; return n`: 76. A difference of 6. The match compare is `cmp qword [rbp-16], imm`. The `if` compare is `push` / `mov rbx` / `pop` / `cmp rax, rbx`. The 70 includes `ud2` (2 bytes), which a tag of 0 or 1 does not execute. After that `ret` both functions have the unreachable `xor rax` / `leave` / `ret` (5 bytes).
- Hosted `-O2`, `taskset -c 0`, one warmup and seven runs. The value is built once, outside the loop. The loop adds the payload `1`, 80000000 times. Both programs print `80000000` and then `1`. The `-O2` loop is not the `-O0` `pick`: `match` compares the tag in memory twice, spills the `Some` field into a slot, and `push`/`pop`s the sum. The `if` compares the tag once from a register and adds the field. Neither loop is unrolled.
- Window 2026-10-26T06:09:47Z — 2026-10-26T06:09:48Z, `match` then `if` on each round. `match`: 63.3, 63.0, 62.9, 62.9, 63.1, 62.9, 63.2 ms, median 63.0 (62.9–63.3). `if`: 62.3, 58.3, 55.5, 56.0, 55.8, 54.4, 56.1 ms, median 56.0 (54.4–62.3). The ranges do not overlap. The edges are 0.6 ms apart (62.3 against 62.9). The ratio of the medians is 1.13.
- Window 2026-10-26T06:10:09Z — 2026-10-26T06:10:10Z, `if` then `match` on each round. `match`: 63.1, 63.0, 63.1, 63.7, 63.2, 63.8, 62.9 ms, median 63.1 (62.9–63.8). `if`: 51.4, 48.8, 56.9, 50.9, 54.3, 54.5, 51.6 ms, median 51.6 (48.8–56.9). The ranges do not overlap. The edges are 6.0 ms apart. The ratio of the medians is 1.22.
- The `if` median moves between those windows (56.0 and 51.6). The `match` median does not (63.0 and 63.1). The fourteen `if` samples still top out at 62.3, which is under the `match` minimum of 62.9. The gap is small, and the ratio is not stable. `match` is the slower of the two in both windows.

## [0.37.2] - 2026-10-26

### Changed
- Language version is 0.37.2, on top of 0.37.1. The only edit in `compiler/bootstrap-c/copihue.c` on top of 0.37.1 is that version string. No instruction selection changed.

### Not shipped
- Hosted `-O2` NASM `align` before every function (`_start`, the four hosted helpers, and each user function) at 16 bytes and, separately, at 32 bytes. The head of each `while`, the `thread_join` spin, and the hosted rewrites that still have a counted back edge (the dot product, the link walk, the byte bump, the byte sum, and the insertion shift) were `align 16` in both builds. `-O0`, `--freestanding`, `--flat`, and `--boot` were not aligned. The padding is `nop`. It is not emitted.
- Displacement window 2026-10-26T05:44:30Z — 2026-10-26T05:44:45Z, `taskset -c 0`, one warmup and seven runs, rotating the three compilers and six pads (`times N nop` immediately after `section .text`, `N` in 0, 5, 11, 17, 23, 29). Milliseconds, median. Book spread of those six medians: 0.37.1 was 47.0 to 56.2 (9.1). Align 16 was 47.9 to 56.4 (8.5). Align 32 was 48.9 to 60.6 (11.8). Match spread fell: 47.3 to 48.4 (1.1), then 47.7 to 48.2 (0.5), then 47.6 to 47.8 (0.2). Checksums stayed 2160927 and 2853449.
- Align 32 does not pin the book. `insert` stays 0 mod 32, but two addresses 32 bytes apart are different mod 64. The binary this compiler emitted puts `insert` at `0x401720` (32 mod 64) and the median is 60.6 (60.2–60.9). The other five pads share `insert` at `0x401740` (0 mod 64) and the medians are 48.9 to 49.0. Same alignment class, different cache line slot, about 12 ms. Align 16 still has two slots mod 32, and the emitted one (`insert` at `0x4016c0`) is the slow one, 56.4.
- Paired window 2026-10-26T05:45:36Z — 2026-10-26T05:46:11Z, one warmup and seven runs, rotating 0.37.1, align 16, and align 32. These are the emitted binaries, not the pads. Milliseconds, median (min–max). `book`, `match`, `pool`, `fib`, `parse`, `sort`, and `list` use `taskset -c 0`. `spsc` uses `0,1`. `spmc`, `mpmc`, and `tpool` use `0,1,2,3`. `lpool` is `bench/lowlat/pool.lap` on cpu 0. Checksums stayed 2160927, 2853449, 2052000, 102334155, 41421435022848, 1070217027633, 274869518336, 500000500000, and 1000000.
- `book` 49.7 (49.4–50.7), align 16 is 56.6 (56.2–56.9), align 32 is 60.5 (60.2–61.1). Both new minimums are above the old maximum.
- `parse` 22.8 (22.6–23.1), align 16 is 29.5 (29.3–30.0), align 32 is 27.2 (26.8–27.7). Both new minimums are above the old maximum.
- `fib` 393.8 (393.3–394.6), align 16 is 346.2 (345.8–348.0), align 32 is 395.6 (395.1–404.0). Align 16 is below the old minimum. Align 32's minimum is above the old maximum. `.text` is 385, 430, and 478 bytes.
- `match` 47.7 (47.3–49.1), 48.2 (47.8–48.3), 48.0 (47.7–48.4). The ranges overlap. `pool` 13.3 (13.1–13.5), 13.4 (13.1–14.0), 13.7 (13.3–13.9). Overlap. `sort` 53.4 (52.9–54.1), 53.2 (53.0–54.0), 53.3 (53.3–53.8). Overlap. `list` 41.3 (40.8–41.6), 41.1 (40.8–41.3), 41.0 (40.8–41.4). Overlap. `lpool` 21.2 (20.9–21.8), 21.3 (20.9–21.6), 21.2 (20.8–21.9). Overlap.
- `spsc` 58.4 (34.1–76.1), align 16 is 8.3 (7.0–28.5), align 32 is 24.2 (7.3–78.9). Align 16's maximum is below the old minimum in this window. The run is a two-thread ring and the ranges are wide. `spmc` 298.4 (241.4–361.2), 281.0 (265.9–329.0), 249.9 (229.8–384.6). Overlap. `mpmc` 201.4 (172.3–235.0), 198.9 (189.7–251.2), 210.2 (188.0–237.7). Overlap. `tpool` 291.5 (257.2–332.2), 290.5 (222.7–300.6), 275.3 (244.6–303.2). Overlap.
- `.text` bytes, 0.37.1 then align 16 then align 32: book 3812, 3976, 4088; match 5024, 5240, 5384; pool 869, 944, 992; parse 586, 648, 680; sort 659, 718, 750; list 586, 640, 672; spsc 706, 783, 815; spmc 1663, 1805, 1853; mpmc 1932, 2085, 2133; tpool 1506, 1612, 1644; lpool 775, 864, 896. The book spread did not fall, and `book` and `parse` got slower at both alignments, so neither build is kept. `fib` at 16 bytes is not kept on its own.

## [0.37.1] - 2026-10-26

### Changed
- Language version is 0.37.1, on top of 0.37.0. The only edit in `compiler/bootstrap-c/copihue.c` on top of 0.37.0 is that version string. No instruction selection changed. The 0.37.0 struct `vec`, owning move, and slice view stay. The 0.36.1 `lock add` and direct `&name` operand stay.

### Not shipped
- Hosted `-O2` store of `arr[i].field = v` as one memory operand. The index had no call and no assignment. The value was an immediate, a callee-saved register (`r12`–`r15`), or a scalar slot. The index was scaled once (`shl` for a power of two, `imul` otherwise, including `*12`) and the store was `mov dword [orders+reg+off], …`. A call, an assignment in the index, a volatile immediate, and any other value stayed on the push path. `-O0`, `--freestanding`, `--flat`, and `--boot` were unchanged. This is not the 0.33.1 leaf inliner, not a fifth callee-saved register, and not the `*12` `lea`.
- Paired window 2026-10-26T05:20:04Z — 2026-10-26T05:20:17Z, same machine, one warmup and seven runs, alternating which binary ran first. Milliseconds, median (min–max). The before binary is 0.36.1. The after binary is that store. Checksums stayed 2160927, 2853449, 2052000, 274869518336, and 500000500000.
- `examples/lowlat/bench/book`, `taskset -c 0`: 49.4 (48.9–49.6) to 59.2 (58.9–59.8). The new minimum is above the old maximum. The text went from 1330 lines to 1116. `insert` moved from `0x40166b` to `0x40157d` and `cancel` from `0x4018f9` to `0x40174d`. The stores are shorter. The book is slower.
- `examples/lowlat/bench/match`, `taskset -c 0`: 46.8 (46.5–49.1) to 47.1 (46.9–47.4). The ranges overlap.
- `examples/lowlat/bench/pool`, `taskset -c 0`: 13.1 (12.6–13.3) to 13.3 (12.9–13.5). The ranges overlap. `bench/lowlat/pool.lap` was the same bytes and was not retimed.
- `bench/src/list`, `taskset -c 0`: 41.0 (40.8–41.4) to 41.1 (40.8–41.4). The ranges overlap. The walk is still the load. The difference is the init stores.
- `bench/lowlat`, `taskset -c 0,1,2,3`: `mpmc` 163.7 (158.0–170.9) to 162.8 (140.7–171.3), `spmc` 236.6 (207.2–287.5) to 264.1 (214.6–285.4), `tpool` 219.1 (205.5–255.1) to 230.5 (202.9–256.8). All three ranges overlap. `spsc` was the same bytes and was not retimed.
- The same bytes as 0.36.1, so not retimed: `bench/src` `fib`, `parse`, `matmul`, `arith`, `chain`, `fold`, `array`, `array_global`, `sort`, `fill`, `copy`, `hash`, `sieve`, and `examples/lowlat/bench` `vec`, `share`, `split`, `pin`, `same`, `free`, `watch`. `fib` stays about 3× C. `parse` and `vec` were not this change.
- A diagnostic pass, not the compiler, put 462 `nop`s in that book assembly so `book_init`, `take`, `give`, `find_level`, `add_level`, `drop_level`, `insert`, `cancel`, `best_bid`, `best_ask`, `rnd`, and `main` start at the 0.36.1 addresses. Checksum still 2160927. Against 0.36.1, `taskset -c 0`, one warmup and seven runs, alternating: 49.7 (49.3–50.1) and 49.4 (49.1–49.8). The ranges overlap. The shorter stores are not a win once the later functions stay put, and the unpadded form is a regression. The `nop`s are not emitted. This is the same address shift as the 0.35.1 note that kept the pointer walk off a loop with no call.

## [0.37.0] - 2026-10-26

### Added
- `let v: vec T` accepts a struct. `vec_push(v, x)` copies `sizeof(T)` bytes from an addressable value (a local, an index, or a field) into `ptr + len * sizeof(T)`. Growth is unchanged: capacity 4, then double, `rep movsb`, `free` of the old buffer. A struct literal is `cannot copy this struct value`. A name that is not an integer, a pointer, or a struct is `a vec element must be an integer, a pointer, or a struct`. A slice, an array, a `vec`, or `own *T` is `a vec element cannot be a slice, an array, a vec, or an owning pointer`. `for x in` of a struct element stays `for in of a struct element; index the slice`, and that diagnostic points at the loop name.
- `let s: []T = v` copies the pointer and the length. The slice does not own the buffer. A later `vec_push` that reallocates, or the vec's drop, leaves it dangling. There is no lifetime check. A different element type is `expected []U, found vec T`.
- `fn give() -> own *T` and `fn take(p: own *T)` move an owning pointer. `return p` loads it and stores null before the callee's drops, so that drop is `free` of null. Passing an owning local stores null after the pointer is in the argument register. The same owner twice in one call, or a borrow beside that move, is `an owning pointer cannot be moved twice`. A raw `*T` is `an owning parameter takes an owning pointer`. `let q: *T = give()`, a discarded `give();`, and passing `give()` to `*T` are `an owning pointer must be moved into 'own *T'`. `let q: own *T = give()` and `take(give())` are the move. Passing an owning local to `*T` still borrows it and does not store null. `let q: own *T = p` is still `an owning pointer cannot be copied`. `return p` from a function that is not `-> own *T` is still `an owning pointer cannot be returned`. `--freestanding`, `--flat`, `--boot`, `bits 16`, `bits 32`, `naked`, `interrupt fn`, and `syscall fn` still reject both.

### Left out
- Inferring a pointer parameter from an index or a dereference. `fn sumar(datos, n) { return datos[0]; }` is still `cannot index 'datos'`. A load used as an integer does not fix the pointee: a narrower integer still type-checks in a wider destination, `*i8` and `*u8` are the same width, and `*p` of a non-volatile pointer is a 64-bit load. A field does not pick one struct. Declaring `: *T` is the type. `vec` and `own` are still not globals or struct fields. A `vec` is still not a parameter or a return. An indirect call does not move. A second drop after an explicit `return` is still emitted and is not executed. `let q: own *T = p` does not move; it is still a copy error. Reassignment still does not free and replace.

### Changed
- Language version is 0.37.0, on top of 0.36.1. The 0.36.1 `lock add` and direct field address are unchanged.

### Measured
- No timed bench was added to `make test`. `bench/slice` and `bench/lowlat` were not run again.
- NASM listing (`nasm -f elf64 -l`), `-O0`, of `give` / `take` / `go`. `give(n)` does `let p: own *i64 = malloc(8); *p = n; return p` with `-> own *i64`, against the same function returning `*i64` and not freeing. Live bytes until the first `ret`: 163 versus 106, a difference of 57. That is `mov qword [rbp-16], 0` (8) and the drop of that null, which runs before `ret` (`push rax` / `pop rax`, the `free` of null, and the slot clear). After that `ret` the unreachable second drop is 52 bytes. The explicit function's dead epilogue is 5 (`xor rax` / `leave` / `ret`).
- `take(p: own *i64)` against `take(p: *i64)` that `free`s and returns the word: 78 versus 64, a difference of 14. That is `push rax` / `pop rax` (1 + 1), `push r11` / `pop r11` (2 + 2), and `mov qword [rbp-8], 0` (8). The explicit `free` does not save `r11` and does not clear a slot. Its dead tail is 5 bytes; the owning parameter's unreachable second drop is 52.
- `go` does `let p: own *i64 = give(1); return take(p)` against `let p: *i64 = give(1); let n = take(p); p = 0; return n`. Live bytes: 94 versus 54, a difference of 40. Eight of those are `mov qword [rbp-8], 0` after the pointer is in the argument register and before `call take`. The rest is the exit drop of that now-null local. The explicit `p = 0` is `mov rax, 0` and `mov [rbp-8], rax` and does not free.
- Hosted `-O2`, `taskset -c 0`, one warmup and seven runs. Window 2026-10-26T05:05:54Z — 2026-10-26T05:05:59Z. Both struct programs print 20000100000. `vec_push` of a packed 12-byte `Cell` (`i64` plus `i32`), 200000 times, then a sum of the fields: samples 3.3, 3.8, 3.7, 3.9, 3.7, 4.0, 3.5 ms, median 3.7 (3.3–4.0). The same growth written with `malloc`, a copy of whole qwords and a byte tail, and `free`: 4.4, 4.1, 4.1, 4.3, 4.3, 4.2, 4.3 ms, median 4.3 (4.1–4.4). The ranges do not overlap. The ratio of the medians is 1.16. The explicit copy is a call; the vec growth is `rep movsb` and the element copy is inlined. The gap is one tenth of a millisecond at the edges (4.0 against 4.1), so this is not a large or stable advantage.
- The same window, 100000 moves of `take(give(i))`. Both print 4999950000. Owning return and parameter: 354.5, 357.3, 356.0, 356.0, 358.9, 360.0, 360.2 ms, median 357.3 (354.5–360.2). The explicit `*i64` return and `free` in `take`: 361.4, 361.0, 360.4, 362.2, 361.0, 361.1, 349.6 ms, median 361.0 (349.6–362.2). The ranges overlap. The time is `mmap` and `munmap`. The null stores are not visible in the run time.

## [0.36.1] - 2026-10-26

### Added
- Hosted `-O2` emits a discarded `fetch_add` or `atomic_add` as `lock add`. An addend that fits in a signed 32-bit immediate is immediate (`lock add qword [cell], 1`). When the caller uses the old value or the new value, the instruction stays `lock xadd`. `-O0`, `--freestanding`, `--flat`, and `--boot` keep `lock xadd`.
- The same mode addresses `&name` and `&name.field` as one memory operand when `name` is a global or a stack slot and not a pointer or an array. A field of a field adds the offsets. A pointer variable and an indexed element still compute the address.
- `tests/lang/o2_atomic.lap` prints 0, 6, 10, 2, 9 at `-O0` and `-O2`. The `-O2` assembly contains `lock add qword [cell], 1`, `lock add qword [pair], 1`, `lock add qword [pair+8], 2`, and `lock xadd`.
- `examples/lowlat/vec.lap` pushes `0..99` into an empty `vec i64` and sums the walk. It prints `100 4950 128` (length, sum, capacity). The first growth allocates 4 and later growth doubles.
- `examples/lowlat/bench/vec.lap`, `vec.cpp`, and `vec.rs` push `0..999999` with no reserve and sum the elements. The line is `499999 500000 1000000`: the sum 499999500000 split into two fields under 9 digits, then the length. C++ is `std::vector`. Rust is `Vec`.

### Changed
- Language version is 0.36.1, on top of 0.36.0. The 0.36.0 parameter and return inference, `vec`, and `own` are unchanged.

### Measured
- The counted `fetch_add` loop was reloading the cell (`lea`, `push`, `pop r11`) and doing `mov rax, 1` / `lock xadd`. `xadd` writes `rax`, so the next `mov rax, 1` waits on it. The index already lived in `r12` and the limit was an immediate `cmp`. Nothing in the loop spilled the counter. gcc `-O2` and rustc `-O` emit `lock add [rip], 1` (and unroll). This change does not unroll and does not align the loop.
- Paired window 2026-10-26T04:44:36Z — 2026-10-26T04:44:44Z, same machine, no `taskset`, one warmup and seven runs, alternating which Copihue binary ran first. Milliseconds, median (min–max). The before binary is 0.35.2. The after binary is this `lock add`. Checksums stayed 8000000.
- `split` 34.8 (34.6–34.9) to 20.4 (20.3–20.6). The ranges do not overlap. C++ in that window was 21.4 (20.9–21.7) and Rust 21.1 (20.8–21.4). The new maximum is below both minimums.
- `free` 34.7 (30.1–34.9) to 20.4 (20.4–20.6). C++ 21.3 (21.1–21.4), Rust 21.2 (20.7–21.3). The new maximum is below both minimums.
- `same` 60.4 (60.2–60.4) to 39.1 (38.8–39.3). C++ 39.7 (39.7–39.8), Rust 39.6 (39.4–39.7). The new maximum is below both minimums. Pinning both threads to cpu 0 is still slower than pinning them apart: `same` stays above `pin` and `free`.
- `pin` 35.0 (34.7–45.9) to 20.6 (20.3–27.6). The ranges do not overlap. C++ 21.5 (21.4–21.6) and Rust 21.1 (20.7–21.4) overlap the new range.
- `share` 160.0 (149.8–184.5) to 147.0 (121.9–155.3). The ranges overlap, and the new range overlaps C++ 137.4 (131.2–151.6) and Rust 154.3 (137.5–159.5). The shared line still dominates. The same `lock add` stays, because `split`, `free`, `same`, and `pin` got faster.
- `examples/lowlat/bench/pool`, `book`, and `match`, and `bench/lowlat` `spsc`, `pool`, `spmc`, `mpmc`, and `tpool`, are the same bytes as 0.36.0, and 0.36.0 is the same bytes as 0.35.2. `watch` is the same bytes too. They were not retimed. The five atomic benches compiled by 0.36.0 are also the same bytes as 0.35.2, and this tree's binaries match the after side of the paired window.
- `examples/lowlat/RESULTS.md` is the 2026-10-26T04:56:51Z — 2026-10-26T04:57:04Z window. The header prints Copihue 0.36.1. It is not the paired window above. Pool, book, match, and watch are unchanged bytes, so those rows are a new window of the same code. In this window `split`, `same`, and `free` are below both C++ and Rust. `share`, `pin`, and `watch` overlap both.
- `vec` in that window is 8.1 (7.7–8.4). C++ `std::vector` is 7.7 (7.5–8.3) and the ranges overlap. Rust `Vec` is 5.1 (4.7–5.4). Copihue's minimum is above Rust's maximum. The line is `499999 500000 1000000`. `taskset -c 0`. No reserve on any of the three.

## [0.36.0] - 2026-10-26

### Added
- An omitted parameter type and an omitted `->` are `i64`. An explicit `: T` or `-> T` still wins. `let x = e` is unchanged: an integer, including a narrow load, is `i64`; a pointer is that pointer; a struct is not inferred. Indexing does not turn an untyped parameter into `*i64`. `fn sumar(datos, n) { return datos[0]; }` is `cannot index 'datos'`. `for x in` on a slice was already 0.34.0.
- `let v: vec T` is a hosted local of 24 bytes: a pointer, an `i64` length, and an `i64` capacity, starting empty. `T` is an integer or a pointer. `vec_push(v, x)` appends one element and returns the new length. The first growth allocates 4 elements and later growth doubles, using the existing `malloc` and `free` (`mmap` / `munmap`, no libc). `v[i]` checks the length and writes `index out of range` (exit 1). `v.ptr`, `v.len`, and `v.cap` are readable. `mmap` failure writes `out of memory` and exits 1. `for x in v` copies the pointer and the length at entry and does not own the buffer.
- `let p: own *T = e` is a hosted pointer local. It is `free`d when its block ends, and on `return`, `break`, and `continue`. `free` of null does nothing, and the slot is then set to null. An uninitialized owner is null. Passing it to a `*T` parameter borrows it: the callee must not free it, and the owner still does.

### Left out
- Inferring `*i64` from a later index. Move, free-on-reassign, returning or copying an owner, a `vec` of structs, and `let s: []T = v` (`a vec cannot be copied`). `vec` and `own *T` are not parameters, returns, globals, or struct fields. A second drop after an explicit `return` is still emitted and is not executed. `vec` and `own` stay contextual, so a parameter named `vec` still compiles.

### Changed
- Language version is 0.36.0, on top of 0.35.2.

### Measured
- No timed bench was added to `make test`. `bench/slice` and `bench/lowlat` were not run again.
- `fn fib(n)` and `fn fib(n: i64) -> i64` assemble to the same bytes at `-O0` and at `-O2` (`diff -q` empty). `let x = 5` and `let x: i64 = 5` match at `-O0`. The type default adds 0 bytes.
- NASM listing (`nasm -f elf64 -l`) of `let p: own *i64 = malloc(8); *p = 1; return *p;` against `let p: *i64 = malloc(8); *p = 1; let r = *p; free(p); return r;`. Live bytes of `go` until the first `ret`: 155 versus 149, a difference of 6. That is `push r11` / `pop r11` (2 + 2) and `mov qword [rbp-8], 0` (8), against the explicit function's second local (`mov [rbp-16], rax` and `mov rax, [rbp-16]`, 4 + 4) replaced by `push rax` / `pop rax` (1 + 1). After that `ret` the owner still has an unreachable drop. The owner function is 207 bytes and the dead tail is 52; the explicit function's dead epilogue is 5 (`xor rax` / `leave` / `ret`). The unreachable drop is 47 bytes. It is not removed: a function that returns and also falls off the end would need the later drop, and zeroing the slot makes a second `free` a no-op when it does run.
- Hosted `-O2`, `taskset -c 0`, one warmup and seven runs, summing `0 .. 999999` by growing a buffer from capacity 4 and doubling. Window 2026-10-26T04:24:56Z. `vec_push` samples were 7.8, 7.5, 7.5, 7.6, 7.7, 7.4, 7.5 ms, median 7.5 (7.4–7.8). The same growth written with `malloc`, a copy, and `free` was 7.1, 6.7, 7.4, 7.1, 7.2, 7.0, 6.9 ms, median 7.1 (6.7–7.4). Both printed 499999500000. The ranges meet at 7.4 ms, so this is not a stable speedup or slowdown. An earlier window of 100000 elements (2026-10-26T04:24:37Z) overlapped more: `vec` median 1.9 (1.8–2.2), manual median 1.8 (1.5–2.0).

## [0.35.2] - 2026-10-26

### Added
- `examples/lowlat/share.lap` runs two threads. Each `fetch_add`s only its own counter, 1000 times. One struct is `align(64)` with both fields at their natural offsets (`sizeof` 64, same cache line). The other repeats `align(64)` on each field (`sizeof` 128, second counter at offset 64). The lines are `share 64`, `2000`, `split 128`, `2000`.
- `examples/lowlat/pin.lap` calls `sched_setaffinity` on the current thread. Cpu 0 returns 0. Cpu 1024 returns -1 and does not enter the kernel. Two workers then pin themselves to cpu 0 and cpu 1 and add their own counters. The lines are `self 0`, `bad -1`, `cpu0 0`, `cpu1 0`, `2000`.
- `examples/lowlat/watch.lap` starts a thread that release-stores a heartbeat from 1 to 1000 and then stops. Main waits for that stop and acquire-loads the word until 100 samples match. The quiet window is a count of loads, not a wall-clock timeout. The lines are `beat 1000`, `miss 0`.
- The timed forms are `examples/lowlat/bench/share`, `split`, `pin`, `same`, `free`, and `watch`, each with a C++ file and a Rust file. `share` and `split` do 4000000 `fetch_add`s per thread and print 8000000. `pin` fixes the threads to cpu 0 and cpu 1, `same` fixes both to cpu 0, and `free` does not call `sched_setaffinity`. Those three use the split layout. A failed pin prints 0. `watch` stores 4000000 heartbeats and then requires 1000000 identical loads. It prints `4000000 0`. Rust calls syscall 203 itself: `std` has no affinity function. C++ uses `sched_setaffinity`.

### Changed
- Language version is 0.35.2, on top of 0.35.1. The only edit in `compiler/bootstrap-c/copihue.c` is that version string. No instruction selection changed.
- `examples/lowlat/bench/run.sh` still times the pool, the book, and the engine with `taskset -c 0` against C and Rust. It also times the six programs above with no `taskset`, against C++ and Rust, and rewrites `examples/lowlat/RESULTS.md`.

### Measured
- `examples/lowlat/RESULTS.md` is the 2026-10-26T04:26:27Z — 2026-10-26T04:26:40Z window. The binary prints 0.35.2. One warmup and seven runs. The machine reports 4 CPUs. Milliseconds, median (min–max).
- False sharing is visible on all three compilers. `share` against `split`: Copihue 158.1 (155.0–170.3) against 34.5 (33.7–34.8), C++ 144.8 (132.1–155.9) against 21.0 (20.7–21.4), Rust 151.0 (136.7–255.0) against 20.8 (20.5–21.6). Each minimum of `share` is above the maximum of `split`. The ratio of the Copihue medians is 4.58.
- On the shared line Copihue overlaps C++ and Rust. On the split line Copihue is above both: 34.5 (33.7–34.8) against C++ 21.0 (20.7–21.4) and Rust 20.8 (20.5–21.6). The ratio to C++ is 1.64. The ratio to Rust is 1.66. The field `fetch_add` is `lea`, `push`, `pop r11`, `lock xadd`. C++ and Rust emit `lock xadd` on the symbol. That was not changed.
- Affinity succeeded: `pin` and `same` print 8000000, not 0. Pinning both threads to cpu 0 is slower than pinning them to cpu 0 and cpu 1, on all three compilers. `same` against `pin`: Copihue 60.2 (60.0–64.0) against 34.7 (34.5–45.8), C++ 39.4 (39.3–39.7) against 21.1 (20.9–21.4), Rust 39.2 (39.0–39.3) against 20.7 (20.3–21.1). The ranges do not overlap. The ratio of the Copihue medians is 1.73.
- Pinning to cpu 0 and cpu 1 overlaps leaving the threads unpinned. `pin` against `free`: Copihue 34.7 (34.5–45.8) against 34.6 (34.3–34.9), C++ 21.1 (20.9–21.4) against 21.2 (20.6–21.5), Rust 20.7 (20.3–21.1) against 20.9 (20.6–21.5). On this machine the scheduler already spreads the two threads, so a separate pin does not show a further gain.
- Copihue is above C++ and Rust on `pin`, `same`, and `free`. `pin` 34.7 (34.5–45.8) against C++ 21.1 (20.9–21.4) and Rust 20.7 (20.3–21.1): ratios 1.64 and 1.68. `same` 60.2 (60.0–64.0) against C++ 39.4 (39.3–39.7) and Rust 39.2 (39.0–39.3): ratios 1.53 and 1.54. `free` 34.6 (34.3–34.9) against C++ 21.2 (20.6–21.5) and Rust 20.9 (20.6–21.5): ratios 1.63 and 1.66.
- The watchdog prints `4000000 0` in all three languages. Copihue 2.8 (2.5–3.2) overlaps C++ 3.2 (3.1–3.4) and Rust 2.9 (2.3–3.3). The run is a few milliseconds. There is no order to claim.
- The pool, the book, and the engine were timed again because the script rewrites the whole file. The generator is the 0.35.1 one. Pool 13.1 (12.8–13.4) overlaps the 0.35.1 window 13.0 (12.6–13.2) and is still above C 8.8 (8.4–9.0) and Rust 9.0 (8.6–9.4). Book 49.4 (49.1–50.1) overlaps 49.4 (49.1–49.9) and is still above C 38.5 (38.2–38.9) and Rust 33.4 (33.1–33.7). Match 47.3 (46.7–47.4) overlaps 47.1 (46.9–47.5) and is still above C 33.1 (32.5–33.3) and Rust 33.4 (33.0–33.6). Checksums 2052000, 2160927, 2853449. `bench/lowlat` was not run again.

## [0.35.1] - 2026-10-26

### Added
- Hosted `-O2` rewrites a struct-array index in a loop that contains a call. The index must be the only write of an `i64`, `u64`, or untyped local, and that write must be `i = i + K` or `i = i - K` with `K` a positive constant. The element size must not be a power of two (8, 16, and 32 stay `shl` or a SIB scale). The loop then keeps a pointer and adds `sizeof(element) * K` on the back edge. `sum = sum + p->field` through that pointer still adds into a callee-saved sum. A local array is rewritten only when `i` starts at a nonnegative constant, the condition is `i < N`, and `N` fits the declared length. A name that starts with `__`, a name whose address is taken, a narrow integer, a volatile array, and a whole-element load or store stay indexed. A loop with no call stays indexed.
- `tests/lang/o2_stride.lap` prints 36, 36, 16, 36, 18, 46, 8 at `-O0` and `-O2`. The two loops that call another function are the ones the rewrite applies to. `tests/lang/o2_stride_oob.lap` loads past a local `[Cell; 4]` and exits 1 with `Array bounds error` at both levels. `tests/lang/o2_ix12.lap` walks `orders[cur].next` on a 12-byte struct and prints 120 at both levels. That walk is data-dependent, so it stays an index.

### Changed
- Language version is 0.35.1, on top of 0.35.0. The 0.35.0 `--flat --elf` output and the `--checked` local-array trap are unchanged. `-O0`, `--freestanding`, `--flat`, `--boot`, and `bits 16` / `bits 32` do not do this rewrite.

### Measured
- `examples/lowlat/RESULTS.md` is the 2026-10-26T04:05:14Z — 2026-10-26T04:05:17Z window. The binary prints 0.35.1. One warmup and seven runs, `taskset -c 0`. The checksums are 2052000, 2160927, and 2853449. Milliseconds, median (min–max).
- Pool 13.0 (12.6–13.2). The previous examples window, 2026-10-26T02:32:11Z — 02:32:14Z, binary 0.33.1, was 14.2 (13.6–15.1). The new maximum is below the old minimum. Copihue is still above C 8.8 (8.5–9.1) and Rust 9.1 (8.7–9.5). The ratio to C is 1.48. It was 1.61. The release loop is now one `imul` before the loop and `add r14, 24` on the back edge. `alloc` and `release` are still calls. gcc `-O2` still inlines both and walks with `addq $24`.
- Book 49.4 (49.1–49.9) against 49.5 (49.1–51.6). The ranges overlap. The book binary is the same as 0.35.0. Copihue is still above C 38.6 (38.3–38.9) and Rust 33.4 (32.9–33.5). The ratio to C is 1.28. The ratio to Rust is 1.48.
- Match 47.1 (46.9–47.5) against 47.1 (47.0–47.3). The ranges overlap. The match binary is the same as 0.35.0. Copihue is still above C 33.0 (32.8–33.3) and Rust 33.2 (32.8–33.5). The ratio to C is 1.43. The ratio to Rust is 1.42.
- `bench/lowlat` and `bench/slice` were not run again.

### Not shipped
- The same pointer walk for a power-of-two element. On this machine, before the call gate, a millisecond pass moved the pool from 14 to 13 and the book from 49 to 57 (57–58). The level scans (`find_level`, `best_bid`, `best_ask`) gained an `add` of 16 on the back edge. They stay `shl`.
- The same walk in a loop with no call. With power-of-two sizes excluded, that pass left the pool at 13 and moved the book from 49–50 to 62–64 and the match from 47 to 48. `book_init` got about 30 bytes shorter and `insert` / `cancel` moved earlier by those 30 bytes. Their instructions were the ones from 0.34.0. Putting the 30 bytes back as `nop`s, so those functions stayed at the same addresses, restored 49–50. The walk stays off unless the loop contains a call, which is where the address is recomputed on both sides of the call.
- `i * 12` and `i * 24` as `lea reg, [reg+reg*2]` plus a SIB scale, instead of `imul`. Against the call-gated compiler, the book went from 49.759 (49.435–50.113) to 55.799 (55.776–56.373) and the match from 47.290 (46.960–47.528) to 48.023 (47.703–48.181). The pool ranges overlapped. The index stays `imul`.
- Hoisting a loop-invariant load out of a `while` condition (`i < nbid`, `i < g.n`, `i < p->n`), including a struct field through a pointer that is not written. A call, a store that might alias, a volatile, or an address-taken name keeps the load. Against the call-gated compiler the book was 49.176 (48.626–49.418) against 49.581 (49.401–50.240) and the match was 47.020 (46.695–47.288) against 47.229 (47.108–47.613). Both overlap. The pool binary did not change. `insert` and `cancel` do not reload a field through a pointer that stays put: `orders[cur].next` changes `cur`, and `bids[i].price` changes `i`.
- The comparisons in `insert`, `cancel`, `best_bid`, and `main` already branch on flags. They do not materialize 0/1. `insert` spills `id` and `qty` because `r12`–`r15` hold `side`, the level, the order, and the price across `find_level` and `take`. `cancel`'s fast path computes `cur * 12` twice (`id`, then `next`). gcc `-O2` and rustc `-O` inline the book into `main`, keep the generator and the free list in registers, walk levels by adding 16, and address a 12-byte order with `lea` of `*3` and a scale of 4. `% 10` in the driver is a multiply there and `idiv` here. None of that was a separate win once the inliner (0.33.1) and the `*12` `lea` above had been measured.

## [0.35.0] - 2026-10-26

### Added
- `--flat ADDR --elf` writes one ELF64 executable (`ET_EXEC`) for every file on the command and every `import`. A `module` item's symbol is `mod__item`. `pub` stays source visibility: a defined function, `let`, or `data` name is a global symbol either way. `section "name"` is an ELF section. `section "name" @ address` keeps that virtual address. `.text` is executable, `.data` and `.bss` are writable, and any other name is readable, writable, and executable. Each non-empty section is its own program header, aligned to 1. The section bytes are the raw `--flat` image. `--flat` without `--elf` is still `nasm -f bin`. `--elf` without `--flat` is rejected. `--elf` with `--boot` is rejected. `-S` still writes assembly and does not write the ELF.
- `--checked` also bounds-checks a local array in `--freestanding`, `--flat`, and `--boot`. The trap is the hosted one: `test` / `js` / `cmp` / `jge`, then `Array bounds error` (19 bytes) on fd 2 and exit 1. `unsafe { a[i] }` skips it. `for i in 0..N` skips it when the array has at least `N` elements, at `-O0` and at `-O2`. `bits 16` and `bits 32` do not insert it. Without `--checked`, those modes still omit it. Hosted checks are unchanged.

### Changed
- Language version is 0.35.0, on top of 0.34.1.

### Measured
- No timed bench. Hosted local-array checks did not change, and nothing was added to `make test` beyond the ELF header check and the assembly counts. `bench/slice` and `bench/lowlat` were not run again.
- NASM listing (`nasm -f elf64 -l`) of one freestanding `a[i]` on `[i64; 4]`. `--checked` inserts 13 bytes before the scale: `test rax, rax` (3), `js` (2), `cmp rax, 4` (4), `jge` (2), `jmp` (2). The trap that follows is 39 bytes, from `mov rsi, str_0` through the exit `syscall`. The jumps are the short form because that trap is 39 bytes, inside the 127-byte short-jump range. A trap past that range would widen each of those three jumps from 2 bytes to 6, and the 13 bytes would become 25. The 19-byte message is one shared literal. Without `--checked` those bytes are absent.
- `tests/link/parts/flat_entry.lap`, `flat_console.lap`, and `flat_note.lap` at `--flat 0x10000`. The raw image is 102 bytes. The ELF is 1544 bytes. Both files are identical at `-O0` and `-O2`. The 1442 bytes between them are the ELF header, three program headers, and the section and symbol tables. No instruction was added for the ELF. The image was not booted.

## [0.34.1] - 2026-10-26

### Fixed
- In `bits 16` and `bits 32`, `/` and `%` restore `edx`. `idiv` (`cdq`) and `div` of a `u32` (`xor edx, edx`) both `push edx` before the divide and `pop edx` after it. A remainder copies `edx` to `eax` before the pop. The zero-divisor path jumps to the same pop. `+`, `-`, `&`, `|`, `^`, `*`, and a shift still do not touch `edx`, so `rdmsr(m) | imm` is unchanged. `wrmsr(m, rdmsr(m) / 2)` keeps the high half the same way the OR does. 64-bit `/` and `%` are unchanged (`rdx` stays scratch).
- In `bits 16` and `bits 32`, a store whose address is not a number, a naked register, or `reg±disp` pushes `ebx` before the address and pops it after the store. The address is in `ebx` only for the `mov`. A named `ebx` is unchanged. `*p = v` for a named pointer is still the older store. 64-bit code still stores a computed address through `rbx` and leaves that scratch as it is.
- In `bits 16` and `bits 32`, `lgdt`, `lidt`, and `invlpg` of a pointer that is not a data label push `ebx`, use `[bx]` or `[ebx]`, and pop `ebx`. `mov bx, ax` writes only the low half; the pop restores all of `ebx`. A data label stays `lgdt [gdtr]` and does not touch `ebx`. 64-bit code stays `lgdt [rax]`.

### Added
- `tests/boot/edx_keep.lap` is a real-mode sector. QEMU prints `COPIHUE` only when `idiv` of 100/7 leaves 14, a `u32` `/` of 4294967295 leaves 2147483647, `*(bp + di)` stores 65, and `lgdt` of a register (not the `gdtr` label) leaves `edx` at 4660 and `ebx` at 7. `-O0` and `-O2` are the same 512-byte image. The GDT limit is 0; the sector does not enter protected mode.
- `tests/freestanding/edx_keep.lap` is the instruction stream at `-O0` and `-O2` for those operations in `bits 16` and `bits 32`, plus a remainder, a zero divisor, `lidt`, `invlpg`, and `wrmsr` of `rdmsr / 2`. It is assembled, not booted. `lidt` and `invlpg` are not executed: a new IDT with interrupts enabled can triple-fault, and this sector does not need them.

### Changed
- Language version is 0.34.1, on top of 0.34.0. The 0.34.0 slice rules are unchanged.

### Measured
- No timed bench. These are a few instructions in `bits 16` and `bits 32`, not a hosted loop, and nothing was added to `make test` beyond the sector and the assemble check. `bench/slice` and `bench/lowlat` were not run again.
- NASM listing of `tests/freestanding/edx_keep.lap`. In `bits 16`, `push edx` / `pop edx` and `push ebx` / `pop ebx` are `66 52`, `66 5A`, `66 53`, and `66 5B` (2 bytes each). In `bits 32` the same opcodes have no operand-size prefix (`52`, `5A`, `53`, `5B`, 1 byte each). Each `/` or `%` adds one push and one pop of `edx`: 4 bytes in `bits 16`, 2 bytes in `bits 32`. Each computed store and each non-label `lgdt` / `lidt` / `invlpg` adds one push and one pop of `ebx`: the same 4 or 2 bytes. The caller already push/pops `ebx` and `edx` around the other operand; those pairs were already there.

## [0.34.0] - 2026-10-26

### Added
- `[]T` is a slice: a pointer at offset 0 and an `i64` length at offset 8, 16 bytes. `T` is an integer, a pointer, or a struct. `sizeof` of a slice is 16. `let s: []T = arr` converts a local or global `[T; N]` of the same element. `let s: []T = slice(p, n)` builds one from a pointer and a length. `let s: []T;` is a null pointer and length 0. `s = t` copies the 16 bytes. `s.ptr` is `*T` and `s.len` is `i64`; assigning either is `slice field 'ptr' is read-only` (or `'len'`). A parameter is the address of those 16 bytes and the callee copies them. The design is `docs/DESIGN_SLICES.md`.
- `s[i]` and `s[i] = v` compare the index as unsigned with the length. A negative index fails. On failure the program writes `index out of range` and a newline to fd 2 and exits with code 1. There is no libc. That is the hosted default at `-O0` and `-O2`. `--freestanding`, `--flat`, and `--boot` do not insert it. `--checked` asks for it in those modes and does not turn on the local-array check. `unsafe { ... }` skips the slice check and the hosted local-array check. `s.ptr[i]` is a pointer and never checks.
- `for x in e` walks a slice or an array from 0 to its length and loads the element without a check. `for i in start..end` is exclusive. The check of `s[i]` is omitted when the range is `0..s.len` and the body does not assign `i` or the slice. `a[i]` in `for i in 0..N` is omitted when `N` is a literal, the array has at least `N` elements, and the body does not assign `i`. A shorter array, another index, or an assignment of `i` keeps the check. This holds at `-O0` and at `-O2`. `for (init; cond; step)` is unchanged.
- A slice field, a slice return, a slice element that is a slice or an array, and `[]T` in `bits 16` or `bits 32` are compile errors (`a slice cannot be a struct field`, `a slice cannot be returned`, `a slice element must be an integer, a pointer, or a struct`, `[]T is a 64-bit value`). An array parameter is `an array parameter is a pointer or a slice; use *T or []T`. A negative literal length is `negative slice length`. A hosted non-literal negative length, and the same length with `--checked`, writes `negative slice length` and exits 1.
- `tests/lang/slice.lap` prints 4, 10, 20, 100, 100, 100, 100, 4, 0, 30, 40, 1, 16 at `-O0` and `-O2`. `tests/lang/slice_oob.lap` prints `index out of range` and exits 1. `tests/lang/slice_neg.lap` prints `negative slice length` and exits 1. `tests/errors/slice.lap` is the seven diagnostics above that apply to a field, a return, an array parameter, a mismatched array, a write of `.len`, a negative literal, and a bad initializer. `tests/freestanding/slice.lap` assembles with no `syscall` and no slice trap, at `-O0` and `-O2`, and is not booted. `tests/link/parts/slice_chk.lap` is not a program test: hosted `-O0` and `-O2` each emit three `jae .Lslice_trap_`, `--freestanding` and `--flat` emit none and no `syscall`, and `--checked` brings the three traps back.

### Changed
- Language version is 0.34.0, on top of 0.33.1. The 0.33.1 pointer registers and immediate field stores stay.

### Measured
- `bench/slice/` is the same `while (j < n)` over 1024 `i64`s, 100000 times, with `s[j]` and with `s.ptr[j]`. It is not part of `make test`. The sum is 52377600000. On this machine, 2026-10-26T02:51:32Z, `taskset -c 0`, one warmup and seven runs, `python3` `time.perf_counter`. Milliseconds, median (min–max). `-O2` checked 59.9 (59.5–60.8), unchecked 53.1 (51.9–53.6). Those ranges do not overlap. `-O0` checked 134.7 (134.1–136.1), unchecked 134.7 (133.3–136.0). Those ranges overlap. The `-O2` checked loop reloads the length, `cmp`s, and `jae`s to the trap; the unchecked loop does not. Both still reload the pointer.

## [0.33.1] - 2026-10-26

### Added
- Hosted `-O2` can keep a pointer local or a pointer parameter in `r12`–`r15`, `r10`, or `r11`, under the same plan as a scalar. An array, a struct, a `volatile` local, or a name whose address is taken stays in its slot. Callee-saved registers are still filled first. A field load or store through a pointer already in a register is one memory operand. A numeric constant of that width is an immediate (`mov qword [r12], 0`, `mov byte [r12+8], 1` in `alloc`). `sum = sum + a[i].field` and `sum = sum - a[i].field` add or subtract that load into `sum` when `sum` is already in a callee-saved register and the field is a scalar.
- `tests/lang/o2_leaf.lap` prints the same 21 lines at `-O0` and `-O2`. That covers an early return, a call on the right of `&&` (the right-hand side does not run), and a call in a `while` condition (it is not hoisted).

### Changed
- Language version is 0.33.1, on top of 0.33.0. The 0.33.0 module rules are unchanged. `-O0`, `--freestanding`, `--flat`, `--boot`, and `bits 16` / `bits 32` do not put pointers in those registers.

### Measured
- `examples/lowlat/RESULTS.md` is the 2026-10-26T02:32:11Z — 2026-10-26T02:32:14Z window. The binary prints 0.33.1. One warmup and seven runs, `taskset -c 0`. The checksums are 2052000, 2160927, and 2853449. Milliseconds, median (min–max).
- Pool 14.2 (13.6–15.1). The previous examples window, 2026-10-26T00:51:15Z — 00:51:19Z, binary 0.32.1, was 20.8 (20.6–20.9). The new maximum is below the old minimum. Copihue is still above C 8.8 (8.5–9.1) and Rust 8.9 (8.4–9.3). The ratio to C is 1.61. It was about 2.3. gcc `-O2` inlines `alloc` and `release` and walks the blocks with `addq $24`. Copihue still calls both, and the release loop computes `i * 24` twice (`imul`). `* 24` is not a SIB scale.
- Book 49.5 (49.1–51.6) against 49.3 (49.2–49.8) in that earlier window. The ranges overlap. Copihue is still above C 38.6 (38.1–38.7) and Rust 33.2 (32.9–33.6). The ratio to C is 1.28. The ratio to Rust is 1.49.
- Match 47.1 (47.0–47.3) against 47.1 (46.8–47.4). The ranges overlap. Copihue is still above C 33.0 (32.5–33.1) and Rust 33.3 (33.1–33.6). The ratio to C is 1.43. The ratio to Rust is 1.41.
- `bench/lowlat` was not run again. The timed SPSC, SPMC, MPMC, and thread pool stay the 0.32.2 numbers.

### Not shipped
- Filling `r10` and `r11` before `r12`–`r15` for locals that do not cross a call. Same method, interleaved with the plan that fills callee-saved registers first: the book went from 49.61 (49.39–50.07) to 54.48 (54.23–55.35). `insert`, `cancel`, and `main` kept the same instructions. The leaf loops moved into caller-saved registers. The pool did not need that order, so the old plan stays.
- A hosted `-O2` leaf inliner. A direct call, no nested user call, at most six scalar or pointer parameters, no struct passed or returned by value, body weight at most 40, four passes, and a pointer, `i64`, or `u64` result written straight into the destination local. With the register plan above, the book was 57.21 (56.77–57.45) against 49.74 (49.29–50.12) without the inliner, and the pool was 14.94 (14.87–15.56) against 14.25 (14.10–14.39). Both are worse. gcc inlines those leaves. Copihue does not.
- Sharing one physical register across names whose recorded ranges do not overlap. That miscompiled the order book (the checksum left 2160927) and the matcher did not finish. A name used in a `while` condition stays live through the body, and a straight walk records that use before the body.

## [0.33.0] - 2026-10-26

### Added
- `module name;`, `pub`, and `name::item` for several `.lap` files. A file with no `module` stays in the flat namespace, so existing `import`, duplicate, and `-c`/`extern` programs keep their names and their diagnostics. The design is `docs/DESIGN_MODULES.md`.
- Inside a module, an item is private unless `pub`. An unqualified name sees that module and the builtins. `mem::alloc` names a public item of a module loaded in the same compilation. The link symbol is `mem__alloc`. A flat name stays as written. `fn main` and `fn _start` are entries only in the flat namespace. One `copihue` invocation is still one ELF, or one `-c` object. `pub` does not change the NASM `global` or `extern`. Inside `module mem`, `extern fn alloc` is `extern mem__alloc`. The caller object declares the same module and the same `extern`, and `ld` links the objects. `--freestanding`, `--flat`, and `--boot` use the same rules.
- A file that declared `module` reports `module:file:line:col: error: message`. A cycle in that file is `import of 'path' (module a) is a cycle`. A cycle in a file with no module stays `import of 'path' is a cycle`.
- `tests/lang/modules.lap` imports `a`, `b`, and `c` and prints 42, 32, and 12 at `-O0` and `-O2`. `tests/errors/module_cycle.lap` is the cycle. `tests/errors/module_private.lap` is `item 'hidden' of module 'secret' is private`. `tests/freestanding/module.lap` assembles `mfs__answer` and is not booted. `tests/link` links `module mem` across two `-c` objects (`T mem__add`, `D mem__bias`, `U mem__add`, `U mem__bias`, `T mem__use_it`, `T main`, `T _start`) and the program prints 42 at `-O0` and `-O2`.

### Changed
- Language version is 0.33.0, on top of 0.32.2.

## [0.32.2] - 2026-10-26

### Added
- Hosted `-O2` uses the address of a scalar global or a scalar stack slot directly in an atomic `mov`. The name must not be a pointer or an array. A pointer variable still goes through `r11`. A load of any other address is `mov r11, rax` and then the load from `[r11]`, instead of `push` / `pop`. A store or a read-modify-write still saves the address, because the value expression runs first. A statement that is only a store, `fence()`, or `cpu_pause()` does not emit `xor eax, eax`. The same stream is produced at `-O0` for that last point, so `tests/freestanding/atomics.lap` stays identical at both levels. `&cells[i].seq` is the field. `tests/lang/field_atomic.lap` prints 7, 9, 64, 7, 8, 0, 1.
- A hosted `-O2` `while` whose body is only `cpu_pause()` jumps to that `pause` when the condition is true. The `pause` is emitted after `ret`. The exit falls through. Any other `while`, and every `while` at `-O0` or in freestanding code, stays top-tested. This is not an inversion of `while`.
- `tests/lang/queues.lap` runs three lock-free rings at `-O0` and `-O2`. SPMC is one producer and three consumers. The producer keeps a private cursor, waits until `seq == pos`, writes the value, and release-stores `seq = pos + 1`. MPMC is two producers and two consumers. Both sides claim a ticket with `compare_exchange`, which returns the old value. The thread pool is the same single-producer ring: main pushes and three workers pop. Each cell is `align(64)` with `seq` and `data` on that line. After the producers have been joined, a release store of `done` makes a consumer that sees an empty ring pop once more. Each phase pushes 1..4096. The sum is 8390656, the duplicate count from `fetch_add` on `seen[]` is 0, and the pop count is 4096.
- `bench/lowlat/` adds the same SPMC ring, MPMC ring, and thread pool in Copihue, C++, and Rust, next to the existing SPSC ring and Treiber pool. The SPSC buffer is 64-byte aligned in all three. The consumer waits with `while (r == load) pause` instead of an `if`. `examples/lowlat` (the fixed-block pool, the book, the engine, and the capacity-8 ring) landed in 0.32.1 and is not copied here.

### Changed
- Language version is 0.32.2, on top of 0.32.1.
- The SPSC push and pop were compared with the C++ and Rust loops and with `nm` of the linked Copihue binary. There is no `mfence` on that path: acquire is `mov` and release is `mov`. `pause` is on the full path and the empty path. `write_idx` is at `0x402040`, `read_idx` at `0x402080`, and `buf` at `0x4020c0`, so the two indexes and the buffer start on distinct 64-byte lines. `tid` shares the `read_idx` line and is written by the kernel at thread start and exit, not on the push or the pop. The old loop wrapped every atomic in `lea` / `push` / `pop r11` and pushed the payload around the slot store. Those are gone. The fast path is a not-taken `je` to the outlined `pause` and one `jmp` back to the counted `while`. C++ and Rust keep the bound in that back edge (`jne`). That general rotation of `while` was measured slower in 0.27.2 and is not emitted.
- On this machine, `bench/lowlat/run.sh` at 2026-10-26T01:06:45Z, one warmup and seven runs. SPSC was `taskset -c 0,1`. The pool was `taskset -c 0`. SPMC, MPMC, and the thread pool were `taskset -c 0,1,2,3`. Copihue `-O2`, `g++ -O2`, `rustc -O`. Milliseconds, median (min–max). SPSC Copihue 44.8 (38.9–57.3), C++ 45.1 (7.6–53.8), Rust 9.1 (7.0–13.2). The Copihue range overlaps C++. It does not overlap Rust. The 0.32.0 window at 2026-10-26T00:18:42Z was Copihue 45.0 (18.4–76.1), C++ 34.1 (11.2–44.4), Rust 15.8 (10.5–30.6). The Copihue min–max narrowed. Pool Copihue 21.1 (20.6–24.5), C++ 21.0 (20.6–21.3), Rust 20.4 (19.9–23.8). Those three ranges overlap. SPMC Copihue 272.3 (231.7–285.3), C++ 250.1 (227.2–256.8), Rust 266.0 (232.3–290.9). Those three ranges overlap. MPMC Copihue 162.9 (132.2–183.3), C++ 162.0 (148.3–178.0), Rust 281.5 (264.2–310.0). Copihue overlaps C++. Copihue does not overlap Rust. Thread pool Copihue 236.6 (222.2–275.1), C++ 246.3 (207.4–271.8), Rust 256.0 (236.2–262.2). Those three ranges overlap. The ring checksum is 500000500000. The pool checksum is 1000000.

## [0.32.1] - 2026-10-26

### Added
- `examples/lowlat/` is four hosted programs on top of 0.32.0. The pool, the order book, and the matching engine are the same as before: a pointer free list (`alloc` / `free` are O(1); a full pool returns a null pointer), price levels with FIFO orders (insert, cancel, best bid/ask; an unknown id prints `miss`), and limit and market orders with price-time priority and a partial cross. The ring is a two-thread SPSC. Capacity 8, free-running `u64` indices, `align(64)` so the two indices do not share a cache line. Full when their difference is 8; empty when they are equal. Every slot is usable. The slot store is a statement before `atomic_store_release`. The other side uses `atomic_load_acquire`. `cpu_pause` waits. A single-thread prelude checks empty, full, and a drain (sum 44). A producer thread then sends 1 through 24. Main checks the order (`bad 0`) and the sum (`300`). `-O0` and `-O2` print the same lines.
- Each program still has a note on the capability it shows: real field widths (`Block` is 24 bytes, `Order` 12, `Level` 16), pointers, `as`, and, for the ring, `align(64)`, acquire/release, and `thread_spawn` without libc. The golden files are `tests/expected/examples/lowlat/`.
- `examples/lowlat/bench/` is still the pool, the book, and the engine in Copihue, C, and Rust. It is not a second copy of `bench/lowlat`. That directory, from 0.32.0, is the timed SPSC (one million messages, capacity 1024) and the Treiber pool, against C++ and Rust. This release does not run that bench again. In the 2026-10-26T00:18:42Z window those SPSC ranges overlap, and those pool ranges overlap.

### Changed
- Language version is 0.32.1, on top of 0.32.0. The code generator is the 0.32.0 code generator. The 0.31.1 rewrites (`psadbw` and `add byte`) stay.

### Measured
- On this machine, `examples/lowlat/RESULTS.md` is the 2026-10-26T00:51:15Z — 2026-10-26T00:51:19Z window (the binary prints 0.32.1). Copihue is above C and Rust on all three rows. The ranges do not overlap. Pool 20.8 ms (20.6–20.9) against C 8.9 (8.6–9.2) and Rust 8.9 (8.7–9.2). Book 49.3 (49.2–49.8) against C 38.7 (38.4–38.9) and Rust 33.3 (33.0–33.5). Match 47.1 (46.8–47.4) against C 32.9 (32.7–33.4) and Rust 33.6 (33.4–34.3). Nothing here is faster. Against the previous examples window (2026-10-26T00:27:12Z — 00:27:15Z, binary 0.31.2) each Copihue range overlaps the earlier one, so this release does not move the pool, the book, or the engine. The timed SPSC was not measured again.

## [0.32.0] - 2026-10-26

### Added
- Atomic builtins for `*volatile u32`, `*volatile i32`, `*volatile u64`, and `*volatile i64`. `atomic_load_acquire` is a `mov`. `atomic_load_seq_cst` is a `mov` and then `mfence`. `atomic_store_release` is a `mov` and returns 0. `atomic_store_seq_cst` is `xchg` and returns 0. `fetch_add` is `lock xadd` and returns the old value. `atomic_add` is `lock xadd` plus the addend and returns the new value. `swap` is `xchg` and returns the old value. `compare_exchange` is `lock cmpxchg` and returns the old value. `fence` is `mfence` and returns 0. A 32-bit operation uses `eax` and zero-extends. A non-volatile pointer is `fetch_add() takes a *volatile u32 or *volatile u64, found *u64`. A `*volatile u8` is the same error. They are rejected in `bits 16` and `bits 32`. They compile in hosted code and with `--freestanding`.
- `align(N)` on a struct, a field, or a global. `N` is a power of two from 1 to 4096. A field's `align` replaces its natural alignment, including in a `packed struct`. The struct size rounds up, so `sizeof` and `offsetof` count the padding. A global stricter than 8 bytes is a NASM `align` (`resb` in `.bss`). `align(64) struct Lines { align(64) a: u64, align(64) b: u64 }` is 128 bytes with `b` at 64. A local cannot carry `align`.
- Hosted threads without libc. `thread_spawn(fn, stack_top, tid)` is `clone` (syscall 56) with `CLONE_VM|FS|FILES|SIGHAND|THREAD|SYSVSEM|PARENT_SETTID|CHILD_CLEARTID` (`0x350F00`). The child calls `fn` with no arguments and exits that thread (syscall 60). The stack top is aligned down to 16 bytes. `tid` is a 32-bit word the kernel fills and then clears. `thread_join` waits on that word with `futex` (syscall 202, `FUTEX_WAIT`). The pointer stays in `rbx` because `syscall` overwrites `r11`. `sched_setaffinity(cpu)` is syscall 203 with a 128-byte mask; `cpu >= 1024` returns -1. `cpu_pause()` is `pause` and returns 0, including in freestanding code.
- `tests/lang/atomics.lap` prints the single-thread sequence at `-O0` and `-O2`. `tests/lang/align64.lap` prints the offsets, the sizes, a gap of 64, and the low 6 bits of the addresses. `tests/lang/threads.lap` runs two threads, each adding 1000000 with `fetch_add`; the total is 2000000. `tests/freestanding/atomics.lap` is the instruction stream at `-O0` and `-O2` (`lock xadd`, `xchg`, `lock cmpxchg`, `mfence`) and is assembled, not booted. `tests/errors/atomic_ptr.lap`, `atomic_width.lap`, `align_pow2.lap`, and `thread_hosted.lap` are the rejections.
- `bench/lowlat/` is the same SPSC ring and the same Treiber pool in Copihue, C++, and Rust. It is not part of `make test`. On this machine, 2026-10-26T00:18:42Z, one warmup and seven runs. The SPSC process was `taskset -c 0,1` (two CPUs). The pool was `taskset -c 0`. Copihue `-O2`, `g++ -O2`, `rustc -O`. Milliseconds, median (min–max): SPSC Copihue 45.0 (18.4–76.1), C++ 34.1 (11.2–44.4), Rust 15.8 (10.5–30.6). Those three ranges overlap. Pool Copihue 21.7 (21.3–22.0), C++ 21.4 (21.2–23.6), Rust 20.4 (20.2–21.4). Those three ranges overlap. The checksums were 500000500000 and 1000000. Pinning both SPSC threads to one CPU made the same programs take about 7.8 seconds each, because the producer and the consumer then wait inside `pause`; that figure is not the table.

### Changed
- Language version is 0.32.0, on top of 0.31.1. The 0.31.1 `-O2` rewrites stay (`psadbw` and `add byte`). The address of a volatile scalar or a volatile field is `*volatile T`, so `fetch_add(&cell, 1)` matches when `cell` is `let volatile cell: u64`.

## [0.31.1] - 2026-10-26

### Added
- Hosted 64-bit `-O2` rewrites the loop `i = 0; while (i < lim) { sum = sum + a[i]; b[i] = (b[i] + imm) & 255; i = i + 1; }` when `lim` is a proved multiple of 16 inside both lengths and `a` is `u8`. The old bytes are summed with SSE2 `psadbw` and the addend's low byte is `paddb`. `i` becomes `lim`. An `i8` sum stays scalar. `(e) as u8` around the add is the same low byte. A byte store `a[i] = (a[i] + imm) & 255`, `a[i] = a[i] + imm`, or `dst[i] = src[i] + imm` that is not that loop is `add byte` when both sides are the same array, and `movzx` / `add al` / `mov byte` when they differ. The two `movzx` that follow a narrow add and a narrow mask are not emitted for that store.
- `tests/lang/o2_mem.lap` adds a 16-byte sum-then-increment (same array and two arrays), a 15-byte `add byte`, a cross-array `dst[i] = src[i] + 1`, and `add byte` of 200. `-O0` and `-O2` print the same lines. The `-O2` assembly must also contain `psadbw` and `add byte`.
- `bench/src/copy.lap`, `fill.lap`, `hash.lap`, and `parse.lap` store the byte with `as u8`. 0.31.0 rejected the wider integer. The bytes are the same.

### Changed
- Language version is 0.31.1, on top of 0.31.0. `-O0`, `--freestanding`, `--flat`, `--boot`, and `bits 16` / `bits 32` do not take the new rewrites. `fill`, `list`, `hash`, `sort`, `fold`, `chain`, `parse`, and `fib` keep the 0.31.0 instruction stream aside from the version line and, where a bench only needed `as u8` on the setup store, that cast.
- On this machine, the 00:11:59–00:12:47 UTC window (the binary prints 0.31.1). `copy` is 4.7 ms (4.4–5.2), against the 23:29:22–23:30:09 UTC window 42.0 ms (41.5–42.2). Those ranges do not overlap. `text` is 557 → 602. In this window `copy` is below C (9.7–10.6), Rust (17.2–19.5), and OCaml (163.6–164.7). The ratio to C is 0.47. The first loop is still `rep movsb`. gcc still calls `memcpy` for that copy. `fill` is 17.5 ms (16.7–17.6) against 17.2 (16.6–17.7). Those ranges overlap. It is still 1.52× C. `list` is 41.0 ms (40.7–41.4) against 40.4 (40.3–41.0). Those ranges overlap. It is still above C and, in this row and these runs, below Rust (42.0–42.3). The ratio to Rust is 0.97. `parse` is 22.3 ms (21.9–23.1) against 22.5 (22.2–24.1). Those ranges overlap. It is still 1.60× C. `fib` is 393.4 ms (392.9–397.3), 3.00× C. The prologue stays 16 instructions.

### Not shipped
- The `fib` prologue stayed 16 instructions. Placing `fib(n - 2)` before reusing `r12` for `fib(n - 1)` removes the second callee-saved register and the alignment pad and still makes two calls. On this machine, one warmup and seven runs, `taskset -c 0`: 0.31.0 was 393, 393, 393, 393, 393, 393, 394 (median 393) and the reuse form was 393, 394, 394, 394, 394, 396, 397 (median 394). That overlaps 0.31.0 and the 0.30.1 window 392.7–394.0. gcc `-O2` still splits even and odd arguments and makes one recursive call; that changes the call count and is not emitted.
- `parse` stays `imul`. Four programs with the same `n` and `reps`, same method: the real loop 22 ms (22–22); load, compare, and `v = v * 10 + 1` 22 ms (22–24); load, compare, and `v = v + 1` 22 ms (22–23); nine dependent `imul`s and a reset, with no byte load, 10 ms (10–14). Dropping the `imul` does not move the per-byte loop. The load and the compare are the cost that shows up, and no rewrite of that loop was shown faster on the official bench, so the code stays.

## [0.31.0] - 2026-10-25

### Added
- An assignment, a direct call, and `return` reject a wider integer. `let wide = 300; let z: u8 = wide` is `expected u8, found i64`. `return n` from `-> u8` is `return value: expected u8, found i64`. `take_u8(n)` is `argument 1 of 'take_u8': expected u8, found i64`. The caret is on the expression, with `file:line:col`. The compiler keeps going and ends with `N errors, compilation failed`.
- The conversion is `as`. `let z: u8 = wide as u8` stores 44. `as` binds tighter than `+`, `|`, `&`, and the shifts, so the whole right-hand side is parenthesized: `vga[i] = ((attr << 8) | c) as u16`. A cast into a memory slot of that width is the store: it does not add a second mask. A scalar slot truncates through the cast, and the store does not mask again.
- A narrower integer still promotes. The same width still matches, including a change of sign (`i64` assigned to `u64`, `i8` to `u8`, `i32` to `u32`). A literal that fits is still implicit. A narrow parameter is still truncated on entry. Two untyped literals stay `i64`, so `let x: u8 = 200 + 100` is now `expected u8, found i64` at `-O0` as well as a literal error at `-O1` and `-O2`. Pointer rules are unchanged: `*u8` and `*u16` are `expected *u16, found *u8`; `*i8` and `*u8` match; dropping `volatile` is still an error.
- `tests/lang/assign_cast.lap` prints `44`, `44`, `-1`, `65` at `-O0` and `-O2`. `tests/errors/narrow_assign.lap` is the five diagnostics above.

- These conversions stay legal, and `tests/flat/ptr_keep.lap` is the automatic check (`// also-o2`, same image at both levels). An integer literal still becomes any pointer: `*u16` at `0xB8000` and `0x8000`, `*u8` at `0x10000`, `0x200000`, and `0x400000`. `bss_end() - bss_start()` is `i64`. `&` of a struct is accepted by `lgdt`, `lidt`, `save_context`, and `restore_context`. `tests/lang/ptr_literal.lap` prints those five addresses at `-O0` and `-O2` (`753664`, `32768`, `65536`, `2097152`, `4194304`).

### Changed
- Language version is 0.31.0, on top of 0.30.1. The 0.30.1 `-O2` rewrites stay. `tests/lang/o2_mem.lap` stores the byte updates with `as u8`. The `paddb` matcher peels that cast, so the assembly still contains `rep movsb`, `paddb`, and `shl rax, 4`.
- Programs that declared `-> i32` or an `i32` parameter but computed an untyped `i64` now say `i64`. The return was never truncated, so the instruction stream stays the same. A narrow memory store of a wider integer is `(expr) as T`. `tests/boot/rax_keep.lap`, `tests/freestanding/naked_local.lap`, `tests/freestanding/vga.lap`, `tests/flat/min_kernel.lap`, `tests/usermode/kernel.lap`, and `tests/ctx/kernel.lap` assemble to the same bytes as 0.30.0 aside from the version banner.

### AtomicOS
Checked read-only. The casts below are the migration; they are not applied in that repository. `as` wraps the whole right-hand side. After those edits, the assembly matches 0.30.0 except the version line.

`src/user/zona.lap` and `src/user/hola.lap` compile unchanged. Their `--flat 0x400000` images are identical on 0.30.0 and 0.31.0. `kernel.lap` itself has no new error.

On `43f5fcf` (`cursor/pin-copihue-v0294-65f7`), the kernel is `kernel.lap` with its imports, `--flat 0x10000`. These right-hand sides need `as`:

- `console.lap` 39 and 56: `vga[i] = ((con_attr << 8) | ' ') as u16`. Line 80: `vga[con_row * 80 + con_col] = ((con_attr << 8) | ' ') as u16`. Line 84: `((con_attr << 8) | c) as u16`. Line 108: `digits[count] = ('0' + n % 10) as u8`.
- `keyboard.lap` 45: `kbd_buf[kbd_head] = c as u8`.
- `shell.lap` 30: `line[line_len] = c as u8`.
- `src/kernel/copihue/zone.lap` (the kernel module, not `src/user/zona.lap`) 269, 313, and 325: the byte store is `c as u8`.
- The same wrap, with the type the diagnostic names, on `pmm.lap` 51 `u8`, 65 `u8`; `gdt.lap` 53, 54, 58, 59, 67–69, 72–76 `u8`; `idt.lap` 180 `u16`, 184 `u16`, 185 `u32`, 260 `u16` (`idtr.limit = (48 * 16 - 1) as u16`); `ata.lap` 96 and 97 `u8`; `blk.lap` 76 and 77 `u32`, 138 and 168 `u8`; `fs.lap` 180 `u8`, 248, 251, 324, 394, 424, 440, 497, 498, 592, 629, 671 `u32`, 712 `u8`; `net.lap` 169 `u32`, 314–319 and 331–336 `u8`, 446 `u16`, 588, 589, 601, 602, 641, 642, 646, 647 `u8`.
- `src/bootloader/boot.lap` 41 and 47: `al as u8`. Line 59: `dl as u8`. `stage2.lap` 127 and 133: `al as u8`. Line 181: `eax as u32`.

With those casts the kernel (`-S`), the boot sector, and stage 2 match the 0.30.0 assembly. Default `main` (`7e4ad6c`) has no `zona.lap` and no `keyboard.lap` error. It still needs the five `console.lap` lines and `shell.lap` line 30. Concatenating those four files then fails only on those six sites.

## [0.30.1] - 2026-10-25

### Added
- Hosted 64-bit `-O2` rewrites three loops. `i = 0; while (i < lim) { dst[i] = src[i]; i = i + 1; }` on two different `u8` or `i8` arrays, local or global, with `lim` a proved constant inside both lengths, is `rep movsb` and then `i = lim`. A parameter limit, a copy that does not start at 0, and a copy of an array onto itself stay scalar. `i = 0; while (i < lim) { a[i] = (a[i] + i + r) & 255; i = i + 1; }` with `lim` a proved multiple of 16 inside the length is an SSE2 `paddb` loop (`movdqu`). The index bytes start at 0..15 and add 16, so they wrap like `i & 255`. `r` contributes its low byte, including when it is negative. A length that is not a multiple of 16 stays scalar. `while (i >= 0) { sum = sum + g[i].f; i = g[i].h; }` and `while (i > -1)` with the same body, on a global array of structs whose size is a power of two and whose two fields are 8-byte non-volatile scalars, is one `shl` (`sal` is the same opcode), one `lea` of `base+scaled`, an add from memory, and a load of the next index. A local array is not rewritten. A size that is not a power of two stays `imul`. A power-of-two stride that is not 1, 2, 4, or 8 is `shl` at every hosted `-O2` index that used to emit `imul reg, stride`. 2, 4, and 8 stay a SIB scale.
- `tests/lang/o2_mem.lap` prints the same lines at `-O0` and `-O2`: copies of 0, 1, 7, 9, 16, and 17 bytes, a parameter limit, a local copy, a copy that starts at 1, the byte update at 16 and 256 (including a negative addend) and at 15, walks of struct sizes 16, 32, and 24, and a wrapping `* 10`. The `-O2` assembly must contain `rep movsb`, `paddb`, and `shl rax, 4`.

### Changed
- Language version is 0.30.1, on top of 0.30.0. `-O0`, `--freestanding`, `--flat`, `--boot`, and `bits 16` / `bits 32` do not take these rewrites. The `ebx` fix from 0.29.4 stays. Narrow arithmetic and `volatile` on the pointer type stay as in 0.30.0.
- On this machine, the 23:29:22–23:30:09 UTC window (the binary prints 0.30.1), against the 22:33:23–22:34:10 UTC window (that binary printed 0.29.2; hosted `-O2` of 0.29.3 matches it except the version line). Ranges that do not overlap, and the later one is faster: `copy` 47.8 ms (47.5–49.0) to 42.0 ms (41.5–42.2), `fill` 32.4 ms (32.1–32.7) to 17.2 ms (16.6–17.7), `list` 53.4 ms (53.0–54.2) to 40.4 ms (40.3–41.0). `text` is 534 → 557, 493 → 582, and 627 → 586. `parse` is 22.5 ms (22.2–24.1) against 22.3 ms (21.9–22.5). Those ranges overlap. Its `-O2` assembly matches 0.29.3 except the version line, and `text` stays 586. `fib`, `sieve`, `matmul`, `arith`, `chain`, `fold`, `array`, `sort`, `hash`, `array_global`, `fill`, and `list` match a binary that printed 0.29.5 (23:19:30–23:20:17 UTC) except the version line. `copy` does not: 0.30.0 truncates the `u8` add and the `u8` mask, so the second loop (`src[i] = (src[i] + 1) & 255`) gains two `movzx rax, al`. In that earlier window, without the two `movzx`, `copy` was 37.7 ms (37.5–38.4) and `text` was 549. The `rep movsb` itself is unchanged. Hosted `-O2` matches 0.30.0 except the version line and the three rewrites.
- Multiplying by 10 stays `imul`. A `lea` of `(x + x*4)*2`, including `v = v * 10 + (c - 48)` as two `lea`s, was measured before the 23:19 window (one warmup and seven runs, `taskset -c 0`). `parse` was 22.6 ms (22.2–22.9) against the 22:33 window 22.3 ms (21.9–22.5). The ranges overlap, so that form is not in this release.
- In the 23:29 window, `copy` is still above C (9.2–10.2) and Rust (16.6–17.4) and below OCaml (162.6–163.5). The ratio to C is 4.35. The copy itself is `rep movsb`; the following loop, which sums `dst` and adds 1 to each source byte, stays scalar and carries the two `movzx`. `fill` is still above C (10.9–11.7) and Rust (11.9–13.6) and below OCaml (91.0–91.8). The ratio to C is 1.52. `list` is still above C (32.8–33.7) and OCaml (30.3–31.1). It is below Rust in this row and these runs (40.3–41.0 against 41.5–42.3). The ratio to C is 1.22 and to Rust 0.97. `parse` is still above C (13.5–14.2) and Rust (13.7–15.0). The ratio to C is 1.60. `hash` overlaps C (44.6–45.3 against 45.1–47.2); the median ratio is 0.99. `sort` overlaps Rust (52.6–53.0 against 52.6–53.7); the median ratio is 0.99. `fold` overlaps C and Rust. `chain` stays under the three in this row and these runs; the binary is the one from 0.25.1. gcc `-O2` of `matmul` still uses `pmuludq`, and that is not emitted. The `fib` prologue stays 16 instructions. In this window `fib` is 3.01× C.

## [0.30.0] - 2026-10-25

### Added
- `u8`, `u16`, `u32`, `i8`, `i16`, and `i32` operators truncate to that width after the instruction. Unsigned keeps the low bits. Signed sign-extends. The width is the wider typed operand. The result is signed only when both operands are signed. A shift uses the left operand and does not widen to the count. A fitting untyped literal adopts the other operand, so `let x: u8 = 200; x + 100` is 44 and `x + 100 < 50` is true. A literal that does not fit stays 64-bit (`x + 300` is 500). Two untyped literals stay `i64`: `let x: u8 = 200 + 100` is still a literal error at `-O1` and `-O2`, and a truncating store at `-O0`. `i64` and `u64` are unchanged.
- In 64-bit code a narrow unsigned value is zero-extended, so `sar`, `idiv`, and a signed condition match the unsigned operation. In `bits 16` and `bits 32`, a `u32` with bit 31 set does not: `>>` is `shr`, `/` and `%` are `div`, and `<` `>` `<=` `>=` use `jb` / `ja` / `setb` / `seta`. `u8` and `u16` stay on `sar`, `idiv`, and the signed condition. `idiv` and that `div` still overwrite `edx`. The 0.29.4 rule stays: every operator push/pops `ebx`, and a shift push/pops `ecx`, inside a condition and outside one.
- `volatile` is part of the pointer type. `*volatile mut T` and `*mut volatile T` are `*volatile T`. `mut` is not. Assigning `*volatile T` to a non-volatile pointer is `expected *u8, found *volatile u8`. Assigning `*u8` to `*volatile u8` is allowed, including an array of `u8`. `*volatile i8` and `*volatile u8` match. An integer literal still converts to any pointer. `as` drops volatile and emits no instruction. Each source-level volatile read or write is still one memory instruction of that width. `-O2` does not delete it, fold it, or reorder it with another volatile access. There are no atomics and no fence stronger than the instruction. A non-volatile neighbor can still be simplified.
- `tests/lang/narrow_arith.lap` prints the wrapped values at `-O0` and `-O2`, including `u32` division and shifts and a `*volatile u8` load. `tests/errors/volatile_drop.lap` is the drop error. `tests/boot/narrow_arith.lap` is a 512-byte sector: `COPIHUE` is written only when the `u8` sum wrapped before the compare and the `u32` compare, `>>`, and `/` are unsigned. QEMU reads `COPIHUE` on COM1. `-O0` and `-O2` are the same image.

### Fixed
- Hosted `-O2` truncates a narrow result in the register that holds it. `rdi`, `rsi`, `r8`, and `r9` used to fall back to `eax` / `ax` / `al`, so `lea rdi, [r12-1]` was followed by `movsxd rdi, eax`. The recursive call kept the old `n` and ran off the stack (`fibonacci`, `factorial`). The low names are `edi` / `esi` / `r8d` / `r9d`, `di` / `si` / `r8w` / `r9w`, and `dil` / `sil` / `r8b` / `r9b`.

### Changed
- Language version is 0.30.0, on top of 0.29.4.
- `tests/lang/o2_reduce.lap` `holes_neg` prints 2. Both elements are `i8`, so `-1 + 3` is an `i8` sum, not the old zero-extended `255 + 3` (258). `-O0` and `-O2` agree. `holes` stays 258: the accumulator is an untyped `i64`.
- A `u8` subtraction such as `line[i] - '0'` emits `movzx rax, al` after `sub`. On the AtomicOS kernel (`kernel.lap`, `console.lap`, `keyboard.lap`, `shell.lap`, `--flat 0x10000`) that is the only new instruction, in `parse_int`. The image grows from 6004 to 6008 bytes. A digit in `'0'..'9'` has the same value. Jump displacements that cross the instruction move. `tests/flat/min_kernel.hex` is unchanged.
- `tests/lang/ptr_return.lap` drops `*volatile mut u8` with `as *u8`. The cast emits no instruction. Adding volatile in `as_vol` stays legal. `tests/flat/min_kernel.hex` is unchanged: `let p: *volatile u32 = regs` adds volatile.

## [0.29.4] - 2026-10-25

### Fixed
- In `bits 16` and `bits 32`, an arithmetic expression outside `if` / `while` no longer leaves the other operand in `ebx`. `ebx = 7; di = di + 24` used to store 24 in `ebx`, so the next `int 0x15` continued the E820 map with the summand instead of the token. `+`, `-`, `&`, `|`, `^`, `*`, `/`, `%`, and a shift now `push ebx` before the right-hand operand and `pop ebx` after the ALU, the same pair an `if` or `while` already used. A shift also `push`/`pop ecx` (`shl`/`sar` use `cl`) outside the condition, not only inside it. A comparison used as a value (`let x = a == b`) `pop`s `ebx` after `cmp` and before `sete`; `pop` does not change the flags. A `let` of one of those expressions, a compound assignment (`di += 4` is `di = di + 4`), and each argument of a call take that path. The call itself still uses `ax`/`cx`/`dx`/`si` or `eax`/`ecx`/`edx`/`esi`. `idiv` still overwrites `edx`. A store whose address is not a bare operand still leaves that address in `ebx`. `lgdt`, `lidt`, and `invlpg` of a pointer that is not a data label still move the address into `bx` or `ebx`. 64-bit `rbx` stays scratch.

### Added
- `tests/boot/ebx_expr.lap` is a 512-byte sector. `ebx` is 7, then `di` is updated with `+` `-` `*` `&` `|` `<<` `>>`, `di += 4`, and a call whose body adds. `COPIHUE` is written only when `ebx` is still 7. QEMU reads `COPIHUE` on COM1. `-O0` and `-O2` are the same image. A `let` and a comparison used as a value do not fit in the sector.
- `tests/freestanding/ebx_expr.lap` is the instruction stream at `-O0` and `-O2` for that sequence in `bits 16` (including the `let`, the call, and `si = di == 0`) and for `+`, `<<`, `+=`, and a value compare in `bits 32`. `ax = ebx` and `bp = ecx` (and `eax = ebx`, `edx = ecx`) follow the pops. It is assembled, not booted.

### Changed
- Language version is 0.29.4, on top of 0.29.3.
- Three boot hex dumps grew by `push ebx` / `pop ebx` (`66 53` / `66 5b` in real mode, the same opcodes without the operand-size prefix in `bits 32`) around an operator that was not inside a condition, and the short jumps after them moved: `tests/expected/boot/ebx_keep.hex` (`ebx = ebx - 1` in the countdown body), `call32.hex` (`read_cr0() | 1`), and `realmode_builtins.hex` (the same `|`). Each image is still 512 bytes ending in `55 aa`, and QEMU still reads `COPIHUE`. `tests/expected/freestanding/ebx_cond.asm.txt` gained the same pair around `ebx = ebx - 1` in `bits 16` and `bits 32`. `naked_local.asm.txt` gained it around `ch = ch + 1`. `bits32_regs.asm.txt` gained it around each `|` (`inb | 2`, `cr0 | 1`, `cr4 | 32`, `rdmsr | 0x100`, `cr0 | 0x80000000`); the `while` `&` was already saved. Sectors and images with no `bits 16`/`bits 32` operator outside a condition are the same bytes: `boot_sector`, `call16`, `jmp_sp`, `section`, `stc_carry`, `rax_keep`, `seg_local`, the flat images, `tests/usermode`, and `tests/ctx`.

## [0.29.3] - 2026-10-25

### Added
- Five hosted benchmarks in `bench/`: `fill` (add `(i + r)` into each byte, mask with 255, then sum the buffer), `copy` (copy bytes, sum the destination, then add 1 to each source byte), `hash` (FNV-1, offset basis `2166136261` masked to 31 bits, prime `16777619`, mask `2147483647` after every byte), `parse` (ASCII digits and commas, nine digits then a comma), and `list` (an array of `{val, next}` nodes, `next` an index, sentinel `-1`). The `.lap`, `.c`, `.rs`, and `.ml` sources share the algorithm, the limits, and the one-integer output. Copihue and C keep the byte buffers in `.bss`, one byte per element. A local `u8[n]` would reserve `n * 8` stack bytes. Rust uses a stack array. OCaml uses `Bytes` on the heap. OCaml `list` stores the pair in a flat int array (`2 * i`, `2 * i + 1`) because a record is a heap block, not 16 contiguous bytes. The index chain is the same. There is no `malloc`.

### Changed
- Language version is 0.29.3, on top of 0.29.2. This round does not change the code generator. Hosted 64-bit `-O2` of the thirteen bench programs matches the measured binary, which printed 0.29.2, except the version line. `bits 16` and `bits 32` are the 0.29.2 `ebx` fix.
- gcc `-O2` of `matmul.c` keeps the `i, j, k` order and vectorizes the inner product with `pmuludq` and `paddq`. The result buffer is cleared with `memset`. SSE is not emitted. The even unroll of the inner product and the bottom-tested `k` loop stay out; both were slower when measured.
- gcc `-O2` of `fib.c` is 416 lines. It splits the recurrence into even and odd steps (`sub rsp, 200`, one `call fib`). That is not a deletion of redundant moves in the direct prologue. The rewrite is not emitted. For `n >= 2` the prologue stays 16 instructions: `mov r12, rdi` holds `n` across the two calls, and `sub rsp, 8` is the alignment adjustment.
- On this machine, the 22:33:23–22:34:10 UTC window (the binary printed 0.29.2; hosted `-O2` matches 0.29.3 except the version line) overlaps the 21:45 window on all eight previous programs. The new rows, with ranges that do not overlap: `copy` is 47.8 ms (47.5–49.0) against C 9.6 (9.0–10.0), 4.97×, because gcc emits `call memcpy` and Copihue copies one byte per iteration. `fill` is 32.4 ms (32.1–32.7) against C 11.9 (11.2–12.9), 2.72×; gcc vectorizes with `movdqa` and this loop is not a constant `rep stosb`. `parse` is 22.3 ms (21.9–22.5) against C 13.8 (13.2–14.2), 1.62×; gcc turns `* 10` into `lea`, Copihue emits `imul`. `list` is above all three: 53.4 ms (53.0–54.2) against C 33.3 (33.0–33.7), Rust 41.8 (41.4–42.1), and OCaml 30.9 (30.4–31.2). Each hop is two `imul` by 16; gcc is `sal rax, 4` and two loads. `hash` overlaps C (44.6–45.4 against 45.1–45.7); the median ratio is 1.00. It is above Rust (38.7–39.0) and below OCaml (46.0–47.0). The printed decimal of these five is not in any `.s`. `chain` stays under the three in this row and these runs; the binary is the one from 0.25.1. `sort` overlaps Rust (52.3–53.0 against 52.7–53.5); the median ratio is 0.99.

## [0.29.2] - 2026-10-25

### Fixed
- In `bits 16` and `bits 32`, an `if` or `while` no longer leaves the other operand in `ebx`. The compare is still `cmp eax, ebx`, with `push ebx` before it and `pop ebx` after it. `pop` does not change the flags. A named `ebx` therefore survives `while (ebx != 0)`. That is the INT 15h continuation token: the old `mov ebx, eax` stored the zero of the comparison and the next `int 0x15` restarted the map. A `+`, `-`, `&`, `|`, `^`, `*`, `/`, `%`, or shift inside that condition push/pops `ebx` as well, and a shift push/pops `ecx` (`shl`/`sar` use `cl`). The same operator outside the condition still uses `ebx` as scratch. A comparison used as a value (`let x = a == b`) still writes `ebx` and does not restore it. `idiv` still overwrites `edx`. 64-bit conditions are unchanged.

### Added
- `tests/boot/ebx_keep.lap` is a 512-byte sector. `ebx` counts down through `while (ebx != 0)`, then `COPIHUE` is written from `ebx` after a false `if` and a false `while`, including `ebx & 1`. QEMU reads `COPIHUE` on COM1. `-O0` and `-O2` are the same image.
- `tests/freestanding/ebx_cond.lap` is the instruction stream at `-O0` and `-O2` for the same `while` in `bits 16` and `bits 32`, plus `<<` restoring `ecx`. It is assembled, not booted.

### Changed
- Language version is 0.29.2, on top of 0.29.1.
- Four boot hex dumps grew by `push ebx` / `pop ebx` (`66 53` / `66 5b` in real mode, the same opcodes without the operand-size prefix in `bits 32`) and the short jumps after them moved: `tests/expected/boot/rax_keep.hex`, `call32.hex`, `realmode_builtins.hex`, and `seg_local.hex`. Each image is still 512 bytes ending in `55 aa`, and QEMU still reads `COPIHUE`. `tests/expected/freestanding/bits32_regs.asm.txt` gained those pushes around the UART wait's `&` and its compare. Sectors and images with no `bits 16`/`bits 32` compare are the same bytes: `boot_sector`, `call16`, `jmp_sp`, `section`, `stc_carry`, the flat images, `tests/usermode`, and `tests/ctx`.

## [0.29.1] - 2026-10-25

### Added
- Hosted 64-bit `-O2` rewrites the insertion shift `j = i - 1; while (j >= 0 && a[j] > key) { a[j + 1] = a[j]; j = j - 1; } a[j + 1] = key` when it sits in `while (i < N)`, `N` is a sole positive constant, the local `i64` array has at least `N` elements, `i` starts at a non-negative constant, and `i` is incremented only at the end of that body. The taken path is six instructions and does not compare `j` with the length. `j` starts at `i - 1` and only decreases by one after `j >= 0`, so it does not go below -1. `key < a[j]` matches. `a[j] > key && j >= 0` does not. A `>=` test, an extra statement, a narrow or spilled name, or a failed proof of `i` keeps the bounds check.
- `tests/lang/o2_shift.lap` checks a reverse run, an already sorted run, duplicates, negative keys, `n = 1`, a shift down to `j == -1`, `key < a[j]`, a `let` inside the body, a `>=` loop that must keep counting shifts, an extra statement in the body, and dot products of `n = 1` and of negative factors, against `-O0`.

### Changed
- Language version is 0.29.1. It includes `-c` from 0.29.0 and the `if` / `while` fix from 0.28.1. The bench binary printed 0.28.2, before 0.29.0 landed on main; the eight `-O2` programs match that measurement except the version line. A hosted `-O2` comparison that is not a leaf (`i * i < limit`, `i < n * n`) jumps on the flags and does not write 0 or 1. The scalar flag path is unchanged. `-O0`, `--freestanding`, `--flat`, and `--boot` match 0.29.0 except the version line. `bits 16` and `bits 32` do not take the shift. The `-O2` assembly of `fib`, `arith`, `chain`, `fold`, `array`, and `sort` matches the 21:11:18–21:11:53 UTC binary (it printed 0.27.5) except the version line. `sieve` `text` goes from 682 to 672 and `matmul` from 1028 to 1018. `sort` stays at 659 / 21. The taken shift is 6 instructions. The `matmul` `k` loop stays the 10-instruction top-tested loop. `fib` is still the 16-instruction prologue. gcc `-O2` emits 416 lines for `fib.c`, with `sub rsp, 200` and a tree that subtracts 2. It is still exponential. That rewrite is not in this compiler.
- On this machine, the 21:45:10–21:45:46 UTC window (a binary that printed 0.28.2; the eight `-O2` programs match 0.29.1 except the version line) against that 21:11 window: `sieve` 69.7 ms (69.2–70.0) to 72.3 ms (71.9–72.5). Those ranges do not overlap, and the later one is slower. The inner mark loop is unchanged; the changed compare is `i * i < limit`. `matmul` 46.2 ms (46.1–46.7) to 47.9 ms (46.4–48.6). Those ranges overlap. The changed compare is `i < n * n`. The other six overlap 21:11. In the 21:45 window, `sort` is 52.6 ms (52.4–53.1), below C (72.9–73.7) and OCaml (153.7–154.3), and it overlaps Rust (52.6–53.6), so it is not below Rust; the median ratio is 0.99. `sieve` overlaps C (69.9–72.4), stays above Rust (42.7–43.3), and stays below OCaml (128.0–134.6). `matmul` stays above C (32.0–34.0) and below Rust (50.3–51.3) and OCaml (78.4–81.3). `fib` is 3.01× C. `chain` stays under the three in this row and these runs; the binary is the one from 0.25.1.
- Against the 20:44:22–20:44:58 UTC window (Copihue 0.27.4), the shift in the 21:11 window was `sort` 77.9 ms (77.6–78.4) to 52.6 ms (52.4–55.3). Those ranges do not overlap. The 21:45 `sort` binary matches that one except the version line, and 52.4–53.1 does not overlap 77.6–78.4 either.
- A bottom-tested `k` loop with `imul rax, qword [rsi]` was measured on 2026-10-25 21:06:42–21:07:17 UTC and not kept. `matmul` went from 46.9 ms (46.3–47.4) to 48.0 ms (47.6–48.2). The ranges do not overlap, and the later one is slower. `text` of that binary was 1021. This release keeps the 10-instruction top-tested loop (`text` 1018, ten bytes less than 1028 because the checksum compare no longer writes 0 or 1).

## [0.29.0] - 2026-10-25

### Added
- `-c` writes one ELF64 relocatable object (`nasm -f elf64`) and does not run `ld`. `-o` names that object (default `output.o`). `-c -S` writes the assembly of that object and does not assemble. Definitions in the object are NASM `global`: functions, `let` globals, and `data` names. `extern name;` with no definition in this object is NASM `extern`. `extern fn name(...) -> T;` and `extern bits 16|32|64 naked fn name(...);` are the same for a function: the call still checks the argument count and the argument types, and the object has no body. Without `-c` that declaration is `extern fn is only available with -c`. A body is `extern fn has no body`. A body later in the same object defines the function, and no `extern` is emitted.
- The hosted object that defines `fn main` emits `_start` (`call main`, then `syscall` 60) and the hosted helpers (`__print_int`, `__strcmp`, `__strcpy`, `__strlen`), and those helpers are `global`. An object with no `main` has no `_start` and no copy of the helpers. A call to `print_int`, `strcmp`, `strcpy`, `strlen`, `print`, or `println` from that object is an `extern` of the helper. Two objects that both define `main` both define `_start`; `ld` reports the duplicate. Two objects that define the same function do too.
- `--flat` and `--boot` stay `nasm -f bin`. `-c` with either one is `copihue: error: -c cannot be combined with --flat or --boot`. `section "name" @ address` is a bin load address (`vstart`). `-c` rejects it: `section '@' is a load address for --flat and --boot; -c does not emit vstart`. A named section without `@` is still emitted, with no `vstart`, so `nasm -f elf64` does not warn. `--freestanding` without `-c` still stops at assembly and still emits `vstart` when the source asked for it; assembling that file with `nasm -f elf64` still warns and ignores the attribute. `import` and several files on one command are still one object, not one object per file.
- `tests/link` compiles two hosted files with `-c`, links them with `ld` and no libc, and runs the program (`42`) at `-O0` and `-O2`. The library object exports `add` and `bias` and has no `_start`. Linking that object to itself fails. A `--freestanding -c` section without `@` assembles with no `vstart` warning. Two `bits 32` freestanding objects are linked at `0x8000` and booted from `tests/usermode/boot.lap`. QEMU reads `COPIHUE` on COM1 at `-O0` and `-O2`.

### Changed
- Language version is 0.29.0, on top of 0.28.1.

## [0.28.1] - 2026-10-25

### Fixed
- An `if` or `while` whose condition is a comparison, `&&`, `||`, or `!` jumps on the flags. It does not write 0 or 1 into `rax` (`eax` in `bits 16` and `bits 32`). `while (rax == 0)` leaves the compared value in `rax` when the loop ends, and the body of `if (rax == 0 - 1)` still sees it. A comparison used as a value still writes 0 or 1. Hosted `-O2` already branched on scalar flags; that path is unchanged. `if carry` still reads CF.
- `*(addr) = imm` is `mov size [addr], imm` when the address is a number, a naked register, or `reg+disp` / `reg-disp` and the literal fits the pointee. The constant is not moved through `rax` first. Any other store still evaluates the value in the accumulator.

### Added
- `tests/freestanding/rax_branch.lap` checks the instruction stream at `-O0` and `-O2`: `syscall`, `while (rax == 0)`, `mov byte [4200200], 0`, and `if (rax == 0 - bias)` leaving `rax` for `rdi = rax`. `let r = syscall(8)` stores the slot before that byte store, and `return r` reloads it. The file is assembled, not booted. `syscall` itself is not executed.
- `tests/boot/rax_keep.lap` is a 512-byte sector. `ax` is the character, a false `if` and a false `while` do not replace it, and `*(addr) = 0` does not either. QEMU reads `COPIHUE` on COM1.

### Changed
- Language version is 0.28.1, on top of 0.28.0.

## [0.28.0] - 2026-10-25

### Added
- `section "name" { ... }` and `section "name" @ address { ... }` at the top level, with `--freestanding`, `--flat`, or `--boot`. The functions, `let` globals, and `data` blocks inside the braces go in that NASM section. `section` is contextual (the next token is a string), so a call named `section` is still a call. A nested section is `a section cannot contain another section`. `import` inside a section is `import is not allowed inside a section`. Hosted code is `section is only available with --freestanding, --flat, or --boot`. A name that is not a NASM section name is `section name 'boot rom' is not a NASM section name`. More than 32 sections is `too many sections`.
- `@ address` is NASM `vstart`: labels in the section resolve to that load address, and the bytes stay packed. It is not `start=`, which would insert a hole (`@ 0x100000` would write a megabyte of zeros). The address is one non-negative integer (`section load address must be a non-negative integer`), including `0`. The first `@` fixes it. Opening the same name again appends. A different address is `section '.a' already has load address 0x1000`. A later block without `@` keeps the first address. The directive is lowercase hex (`vstart=0xffff800000000000`). A named section is `align=1`, so nasm's bin format does not insert 4-byte padding in front of it.
- `section_start("name")` and `section_end("name")` return `i64`: the load address of the first byte and one past the last byte. `.text`, `.data`, and `.bss` are known even if the source never declared them. `bits 16` emits `mov ax`, `bits 32` emits `mov eax`, and 64-bit code emits `mov rax`. An unknown name is `unknown section '.nope'`. A `vstart` above `0xFFFF` used from `bits 16` is `section '.high' does not fit in bits 16`. The symbols are `__text_start` / `__text_end`, `__data_start` / `__data_end`, `__bss_start` / `__bss_end`, and `__sec_` plus the name with `.` turned into `_` (`.boot` is `__sec__boot_start`). Two names that share a symbol are `section 'a_b' uses the same bounds symbol as 'a.b'`.
- `bss_start()` and `bss_end()` are unchanged: `*u8`, `--flat` only, `mov rax, __bss_start` / `__bss_end`. Flat mode still emits those two labels around `.bss`. A program that never mentions `section` or `section_start` / `section_end` keeps the same instruction stream and the same flat bytes. Bound labels are emitted only when the program asks for that name or declares that section. `_start` is still first. If it is inside a named section, that section is opened before it, so the entry is byte 0 of the section. A `let` or `data` written before `_start` is still emitted after it.
- Only the section named `.bss` is omitted from a flat file. `resq` there is nobits. The same `resq` in any other section is progbits and occupies zeros. An initialized scalar stays `name: dq value`.
- The boot pad `times 510-($-$$) db 0` / `dw 0xAA55` is written in `_start`'s section, after that section's end label, so the measured span excludes the pad. A one-section image is still 512 bytes ending in `55 aa`. Bytes in a second section still count toward the file, so a multi-section sector can grow past 512.
- `tests/boot/section.lap` is one section `.boot` at `0x7C00`. The image starts with `b8 00 7c` (`mov ax, __sec__boot_start`) and QEMU checks `COPIHUE`. `tests/freestanding/sections.lap` is the instruction stream at `-O0` and `-O2`, including a `let`, a `data` block, and `section_start` / `section_end` of `.extra`, `.text`, `.data`, and `.bss`. It is assembled, not booted. `nasm -f elf64` warns that it ignores `vstart`; `nasm -f bin` applies it.

### Changed
- Language version is 0.28.0. It includes the hosted `-O2` rewrites from 0.27.4. `-O0`, `--freestanding`, `--flat`, and `--boot` stay the same as 0.27.4 when the program does not use `section`.

## [0.27.4] - 2026-10-25

### Added
- Hosted 64-bit `-O2` turns a register times 3, 5, or 9 into `lea`. The product wraps mod 2^64, the same as `imul`. Powers of two stay shifts. `*6` stays `imul`.
- A straight-line run of at least two `x = (x + y) & imm`, with `imm` in `0..2147483647` and with neither `x` nor `y` assigned earlier in the run, emits every `add` and then every `and`. One statement, a narrow local, a spilled local, or a source that is an earlier destination in the run stays in the original order.
- `tests/lang/o2_hot.lap` checks the multiply and the mask order against `-O0`, including a wrapping product, a dependent mask that must stay in order, and a dot product with even and odd `n`.

### Changed
- Language version is 0.27.4. `-O0`, `--freestanding`, `--flat`, and `--boot` generate the same code as 0.27.3. `bits 16` and `bits 32` do not take these paths. The `-O2` assembly of `fib`, `sieve`, `chain`, `fold`, and `sort` matches 0.27.3 except the version line. `matmul` changes only the fill (`i * 3` is `lea`); the inner product is still 10 instructions. `text` is unchanged.
- On this machine, against the 17:30:43–17:31:18 UTC window (a 0.27.2 binary whose eight `-O2` programs match 0.27.3 except the version line), the 20:33:00–20:33:36 UTC window is `array` 57.1 ms (56.9–57.5) to 45.6 ms (45.3–46.0) and `arith` 66.6 ms (66.4–67.1) to 63.5 ms (63.3–63.8). Those ranges do not overlap. `array` is below OCaml (58.6–59.2) and overlaps C (43.1–49.8), so it is not below C, and it stays above Rust (33.2–34.5). The local and the global overlap (45.3–46.0 and 45.0–46.0). `arith` is below OCaml (66.2–69.0) and above C (59.1–59.7) and Rust (55.6–56.2). `fib`, `sieve`, `matmul`, `chain`, `fold`, and `sort` overlap the reference. `fib` is still 3.00× C. `sort` stays above C (73.0–73.9) and Rust (53.1–53.4). `chain` stays under the three in this row and these runs; the binary is the one from 0.25.1.
- Two steps per branch on the even inner product were measured (2026-10-25 17:40:12–17:40:48 UTC) and not kept. `matmul` went from 46.5 ms (45.9–47.1) to 47.6 ms (47.4–48.1). The ranges do not overlap, and the later one is slower. That binary also used `lea` for `i * 3` in the fill. The hot loop was the unroll, and this release does not emit it. Inverting `while` stays out, as measured in 0.27.2.

## [0.27.3] - 2026-10-25

### Added
- `cld()` and `std()` emit that instruction and take no arguments, in `bits 16`, `bits 32`, and 64-bit code. `rep` still honors whatever DF is set.
- `jmp rax` and `jmp [resume_rip]` are indirect jumps, and only inside `naked`. Outside it, the error is `an indirect jmp is only available in a naked function` and the instruction is not emitted: NASM would treat `jmp rax` as a register jump and drop the frame. The register is any general register `push` accepts, at the width the mode can encode (`register 'rax' is not available in bits 16`). `jmp [name]` reads a global, a `data` label, or a naked local. The size is `jmp qword [name]` in 64-bit code, `jmp dword [name]` in `bits 32`, and `jmp word [name]` in `bits 16`. A name that is not memory is `jmp [name] takes a variable or a data label`. A direct `jmp 0x8200` or `jmp label` is unchanged, including outside `naked`.
- `bx` and `bp`, and `ebx`, `ebp`, `esi`, and `edi`, are naked lvalues and rvalues in `bits 16` and `bits 32`. An immediate writes that width only (`mov bx, 67` leaves the high half of `ebx`). In 64-bit code the error is `register 'ebx' is not available in bits 64`: `rbx` is the scratch and `rbp` is the frame. Outside `naked`, `register 'bp' is only available in a naked function`. They are not parameter registers. `si` and `di` stay available in 64-bit naked code, as before.
- A call from `bits 16` or `bits 32` uses the naked parameter registers. `bits 32` evaluates each argument into `eax`, pushes `eax`, and pops into `esi`, `edx`, `ecx`, `eax` (at most four). `bits 16` does the same with `ax`, `cx`, `dx`, and `si`. `push rax` / `pop rdi` is not an encoding in `bits 16`, and a 64-bit `ret` would pop a return address a 16-bit `call` did not push. Both functions are naked, so the callee already reads those registers. The callee must be the same bits mode: `a bits 16 call cannot target a 64-bit function`, or `a bits 16 call cannot target a bits 32 function`. More than four arguments is `a bits 32 call takes at most 4 register arguments`. The `call` is near. In `bits 16` the displacement is 16 bits (±32KiB); nasm reports it when the callee is farther, and a far call is not emitted because both functions share `CS`. An indirect call is `an indirect call is not available in bits 16`, because the name is what selects the mode. A 64-bit call is still `push rax` / `pop rdi`. The first argument lives in `ax` or `eax`, which the next expression overwrites.
- `syscall(n, a1, a2, a3, a4, a5, a6)` in `--freestanding`, `--flat`, or `--boot` loads `rax`, then `rdi`, `rsi`, `rdx`, `r10`, `r8`, `r9`, executes `syscall`, and leaves the result in `rax`. At most six arguments after the number: `syscall() takes at most 6 arguments`. `syscall()` with no arguments is still the one instruction, so existing code that set the registers itself is unchanged. `bits 16` and `bits 32` stay `syscall() is a 64-bit instruction`. Hosted `syscall` / `syscall6` are unchanged.
- `tests/boot/call16.lap` calls a `bits 16` function, uses `bx` and `bp`, jumps through `jmp word [land]`, and writes `COPIHUE` to COM1. QEMU checks that string. `tests/boot/call32.lap` does the same in protected mode (`eax` / `ebx` / `ebp` / `esi`, `jmp dword [land]`). `tests/freestanding/jmp_call.lap` is the instruction stream at `-O0` and `-O2`, including `syscall(1, 65, 1, 1)`. It is assembled, not booted.

### Changed
- Language version is 0.27.3.

## [0.27.2] - 2026-10-25

### Added
- Hosted 64-bit `-O2` stores a constant with an immediate `mov` when the value fits the element, including a constant index (`mov byte [mem], 0`).
- `i = 0; while (i < lim) { a[i] = C; i = i + 1; }` on a local `u8` or `i8` array becomes `rep stosb` from element 0 and sets `i = lim`, when `lim` is inside the length. If `lim` is not a proved constant, a runtime check keeps the original loop. A negative limit or one past the array is left alone.
- `s = S; i = I; while (i < N) { s = s + A*i + B; i = i + 1; }` is replaced by the closed sum only when `N`, `A`, `B`, `S`, and `I` are constants, every product `A*i` and every partial sum fits in `i64`, and the terms are all non-negative or all non-positive. A sum that can wrap keeps the loop. `tests/lang/o2_reduce.lap` checks that against `-O0`, including a negative trip count, mixed signs, `i * i`, overflow, and division by a negative, by zero, and by a power of two.

### Changed
- Language version is 0.27.2. `-O0`, `--freestanding`, `--flat`, and `--boot` generate the same code as 0.27.1. `bits 16` and `bits 32` do not take these paths. The `make bench` samples were taken on a compiler that printed 0.26.3, before 0.27.0 and 0.27.1 landed on main. On this machine the medians are `fold` 142.1 ms (141.8–142.7) to 1.6 ms (1.1–2.5), overlapping C (1.3–1.9) and Rust (1.3–2.1), and `sieve` 82.3 ms (82.1–82.5) to 69.6 ms (69.4–70.0). Against C (70.0–70.4) the ranges touch at 70.0, so `sieve` is not below C, and it stays above Rust (42.8–43.6). `arith`, `fib`, `matmul`, `chain`, `array`, and `sort` are the same binary as 0.26.2. `fib` is still 3.00× C. Inverting `while` was measured (2026-10-25 16:52:01–16:52:37 UTC) and not kept: `arith` went from 67.6 ms (66.9–71.6) to 73.4 ms (70.7–74.6). There is no inlining, no unrolling, and no rewrite of `fib`.

## [0.27.1] - 2026-10-25

### Added
- `label name;` is a code address inside a function. `label_addr(name)` is `lea rax, [name]` for that label, a function, or a data label. An unknown name is `unknown label 'nope'`. In `bits 16` or `bits 32` it is `label_addr() is a 64-bit address`. The address does not change `rsp`.
- `save_context(&ctx)` stores eight qwords: `rip`, `rsp`, `rbp`, `rbx`, `r12`, `r13`, `r14`, `r15`. `rip` is the next instruction. It returns 0. `restore_context(&ctx)` loads them and jumps there, so `save_context` then returns 1. The argument is a name or `&name`. Anything else is `save_context() takes the address of a context`. In `bits 16` or `bits 32` it is `save_context() is a 64-bit context switch`. The compiler emits the `rsp` and `rbp` moves, after the prologue, so a framed function's epilogue still matches. Callee-saved registers are restored so a value kept in `r12`–`r15` survives the other task. The address is a `lea` into `r11`, which is not part of the context. The builtin is `restore_context`, not `switch_to`, because a kernel may already have a function of that name. Writing `ctx.rip = label_addr(after)` before the restore resumes at that label with the saved frame.
- `interrupt fn pf(frame: *PfFrame)` takes a pointer to the CPU frame. Without an error code the fields are `rip`, `cs`, `rflags`, `rsp`, `ss` and the pointer is `[rbp+120]`. A struct whose first field is `error_code` points at `[rbp+128]`, and `rip` is the next qword. The epilogue reads the parameter again, so `frame = other` returns through another saved frame, and `frame.rip = x` / `frame.rsp = y` are what `iretq` pops. The fifteen saved registers sit 120 bytes below that first CPU qword (`r15` at the low address through `rax`). Each field must be 8 bytes at `0, 8, 16, ...`. `*i64` is `an interrupt frame parameter must point at a struct`. `interrupt fn timer()` and `interrupt fn fault(err: i64)` are unchanged.
- `tests/lang/context.lap` runs the switch under Linux at `-O0` and `-O2`. `tests/ctx` boots under QEMU: a `#PF` handler rewrites `rip` and `rsp`, an IRQ handler switches stacks, and `restore_context` returns. COM1 shows `COPIHUE`. `tests/freestanding/frame_handler.lap` is the instruction stream at `-O0` and `-O2`. It is assembled, not booted.

### Changed
- Language version is 0.27.1.

## [0.27.0] - 2026-10-25

### Added
- An ordinary `struct` lays fields out at their real width with natural alignment. `u8`/`i8` align to 1, `u16`/`i16` to 2, `u32`/`i32` to 4, and `u64`/`i64` and every pointer to 8. A nested struct uses its own alignment and size. The struct's alignment is the strictest of its fields, and its size is rounded up to that alignment. `packed struct` is unchanged for scalars: no padding, so an IDT gate stays 16 bytes and `rsp0` stays at offset 4. A TSS still has to be packed, because natural alignment would place `rsp0` at 8.
- A field `[T; N]` occupies `N * sizeof(T)` bytes, packed or not. `e.name[i]` and `e.blocks[i]` address that field. `T` may be an integer, a pointer, or a struct whose size is already known. A count that is not positive, an unknown element type, or a size that does not fit is `cannot lay out field 'name' of type '[Missing; 4]'` and the compiler exits with status 1. It does not emit a smaller struct and exit 0.
- `sizeof(T)` and `sizeof(value)` are the type's size in bytes. `offsetof(Struct, field)` is the field's offset. Both are compile-time integers (`mov rax, N`). `sizeof()` takes one argument. `offsetof(Struct, field)` takes a struct name and a field name. An unknown size is `sizeof() has no size for this type`.
- A load of a `u8`/`u16`/`u32` field zero-extends into `rax`. A load of an `i8`/`i16`/`i32` field sign-extends. A store writes only that field's width. Operators stay 64-bit; the narrow value is the one that was loaded, and the store truncates again. Scalar locals and globals still occupy 8-byte slots.
- `tests/lang/struct_width.lap` runs under Linux. A packed directory entry is 56 bytes (`name` at 0, `size` at 16, `nblocks` at 20, `blocks` at 24), the same shape without `packed` is also 56, and a `u8` then a `u32` then a `u16` then a `u64` is 24 bytes with those fields at 0, 4, 8, and 16. Writing `name[0]` does not change `size`. A `u8` field `200 + 100` stores 44. It is not booted. `tests/errors/struct_layout.lap` is the layout the compiler rejects.

### Changed
- Language version is 0.27.0.

## [0.26.2] - 2026-10-25

### Added
- Hosted 64-bit `-O2` places the arguments of a direct call in `rdi`, `rsi`, `rdx`, `rcx`, `r8`, and `r9` when every argument is a scalar the compiler can put in that register (at most six). An argument that is itself a call, an indirect call, a struct passed by value, `syscall` / `syscall6`, and the hosted builtins keep the push/pop sequence. A function that never addresses `rbp` and never pushes saves callee-saved registers with `push`/`pop`, so both calls in `fib` stay 16-byte aligned. One callee-saved temporary holds the left-hand side of `f(n - 1) + f(n - 2)` across the call.
- `if` and `while` jump on the flags when the condition is a comparison of two scalars or of one array element and a scalar, including `&&` and `||`. The comparison does not become 0 or 1. `&&` still skips the right-hand side. A comparison used as a value (`let x = a < b`) still materializes 0 or 1. `if carry` is unchanged.
- The value loaded by that comparison is reused by the next use of the same element. `a[j + 1] = a[j]` stores through `base+(j+1)*scale` and does not load `a[j]` again. A `while (i < lim)` that starts from a non-negative constant, only increments `i` by one at the end, and contains no call and no address-of, skips the local bounds check when every array it indexes with `i` has at least `lim` elements. A shorter array still traps. The inner product `s = s + a[i * n + k] * b[k * n + j]`, with `k` from 0 to `n`, walks the two rows with running pointers when `i` and `j` are in `[0, n)`. Otherwise the original loop runs. This does not delete loops.
- `tests/lang/o2_flow.lap` checks that this matches `-O0`: register arguments, a call used as an argument, `||`, a value comparison, an insertion-sort shift that stores `a[0]` when `j` is `-1`, a proved bounds-free loop, the matmul running pointers, and a bounds trap when the limit is larger than the array.

### Changed
- Language version is 0.26.2. `-O0`, `--freestanding`, `--flat`, and `--boot` generate the same code as 0.26.1. `bits 16` and `bits 32` do not take these paths. On this machine `sort` went from 255.4 ms to 78.3 ms and `matmul` from 78.8 ms to 46.8 ms (medians, `make bench`). `fib` has fewer instructions on the `n >= 2` path and its median did not improve (389.7 ms to 394.3 ms, ranges overlap). `arith`, `chain`, and `fold` are the same binary as 0.25.1.

## [0.26.1] - 2026-10-25

### Added
- `lodsb()`, `stosb()`, `stosd()`, `stc()`, `clc()`, and `ud2()` emit that instruction and take no arguments. `rep_stosb()`, `rep_stosw()`, `rep_stosd()`, `rep_stosq()`, `rep_movsb()`, `rep_movsw()`, `rep_movsd()`, and `rep_movsq()` emit `rep` plus the string instruction. `rep_stosq()` and `rep_movsq()` in `bits 16` or `bits 32` are `rep_stosq() is not available in bits 16`. These instructions use `si`/`rsi`, `di`/`rdi`, `al`/`eax`, `cx`/`rcx`, and the direction flag as they stand. Copihue does not emit `cld`.
- `pushfd()` and `popfd()` emit `pushfd`/`popfd` in `bits 16` and `bits 32`, and `pushfq`/`popfq` in 64-bit code. A 32-bit push of EFLAGS is not an encoding in long mode.
- `push(ax)` pushes that register. `push(0x33)` pushes the immediate (`push 51`; expression literals are decimal). Any other argument is evaluated and pushed from the accumulator. `pop(rbx)` pops into that register. The register list is wider than the naked lvalues: the 16 general registers in the width the mode can encode, plus `ds`/`es`/`ss`/`fs`/`gs`. `push(rax)` in `bits 16` is `register 'rax' cannot be pushed in bits 16`. `pop(1)` is `pop() takes a register name`. Push and pop are allowed outside `naked`, because saving a register is not an assignment. Popping `rbp` in a function that has a frame discards the frame.
- `extern name;` declares a qword and does not emit storage. `data name { dq 42; }` is the bytes, in either order. A `let` of the same name is `extern 'x' is already defined`. `let saved_ksp` already exports the NASM label `saved_ksp`. `extern __syscall_rsp` and `extern __syscall_user_rsp` make the compiler emit those two quads, the same ones `set_syscall_stack` writes.
- `rdi`, `rsi`, and `rdx` are naked registers, the same names as the first three 64-bit parameters. `rdi = 65` overwrites that parameter. They exist so ring-3 code can fill `syscall()` with one instruction and no inserted moves.
- `syscall()` with `--freestanding`, `--flat`, or `--boot` emits the `syscall` instruction and nothing else. `rax` is the number, `rdi`/`rsi`/`rdx` are the arguments, and the result stays in `rax`. It takes no arguments: `syscall() takes no arguments with --freestanding; set rax, rdi, rsi and rdx first`. In `bits 16` or `bits 32` it is `syscall() is a 64-bit instruction`. The hosted `syscall(n, a1, ...)` helper is unchanged and still rejected in freestanding code.
- `tests/boot/stc_carry.lap` sets the carry flag and writes `COPIHUE` to COM1. QEMU checks that string. `tests/freestanding/insns.lap` is the instruction stream at `-O0` and `-O2`. It is assembled, not booted. `tests/lang/extern_data.lap` runs under Linux and prints 42.

### Changed
- Language version is 0.26.1.

## [0.26.0] - 2026-10-25

### Added
- Named registers are lvalues and rvalues inside a `naked` function, in every bit mode: `ds`/`es`/`ss`/`fs`/`gs`, `al`/`ah`/`dl`, `ax`/`sp`/`si`/`di`, `eax`/`ecx`/`edx`/`esp`, and `rax`/`rbx`/`rsp`/`rbp`. Outside a naked function the error is `register 'ax' is only available in a naked function`. A 64-bit name in `bits 16` or `bits 32` is `register 'rax' is not available in bits 16`. A local or a global of the same name is that variable. `cs` is not one of these names. An immediate writes that register only (`mov ah, 14`, `mov sp, 31744`), so the other bytes of `eax` survive. Any other right-hand side is computed in the accumulator first, which clears those bytes. A segment write still evaluates the right-hand side and then emits `mov ds, ax`, so `ds = 0` is unchanged. Reading a segment is `mov ax, ds` and then a zero-extend, because `movzx eax, ds` does not assemble.
- `jmp 0x8200` jumps to that address. The number is copied as written. `jmp other` jumps to a function or a data label in this assembly unit. `jmp(...)` is still a call. An unknown name is `unknown jump target 'name'`. There is no indirect jump.
- A naked function may take parameters. There is no frame and no prologue move: the name is the incoming register. 64-bit code, including a naked function with no `bits`, uses `rdi`, `rsi`, `rdx`, `rcx`, `r8`, `r9` (at most 6), the same registers a Copihue call already fills. `bits 32` uses `eax`, `ecx`, `edx`, `esi` (at most 4). `bits 16` uses `ax`, `cx`, `dx`, `si` (at most 4). `ax` and `eax` are the accumulator, so a later expression overwrites that parameter. `bx`/`ebx`/`rbx` stay scratch and are not parameter registers. One parameter too many is `a naked function takes at most 6 register parameters`. A struct parameter is `a naked parameter must be an integer or a pointer`. `&param` is `naked parameter 'n' has no address`. A scalar or pointer local is still the 0.25.2 slot.
- `*(0x1000 as *u32) = 0x2003` and `*(rbp + 136) = x` store through an address that is not a bare name. `*p = v` is unchanged. The width is the cast pointee (`u8` is 1 byte, `u16` is 2, `u32` is 4, `u64` and `i64` are 8). With no cast the store is 4 bytes in `bits 16` and `bits 32`, and 8 bytes otherwise. A number, a naked register, or `reg+disp` / `reg-disp` is one memory operand. Anything else is computed, saved, and the value is stored through `ebx` or `rbx`. An 8-byte load or store in `bits 16` or `bits 32` is `an 8-byte store is not available in bits 16`. A literal that does not fit the pointee is the usual `expected u8, found integer literal 300`. An 8-bit or 16-bit load through this form zero-extends, and a 32-bit load is `mov eax`.
- `far_jump(selector)` reloads `CS` in 64-bit freestanding, flat, or boot code. It pushes the selector, the address of the next instruction, and `retfq`. Execution continues there. The two pushes are popped, so a frame above them stays. It clobbers `rax`. In `bits 16` or `bits 32` the error is `far_jump() is a 64-bit far return; use ljmp(selector, label) in bits 16 or 32`, because `ljmp` already emits `jmp sel:label` there. `retfq()` emits `retfq`, or `retf` in `bits 16` and `bits 32`. `jmp sel:label` is not an encoding in 64-bit mode.
- `tests/freestanding/naked_regs.lap` is the instruction stream at `-O0` and `-O2`. It is assembled, not booted. `tests/boot/jmp_sp.lap` sets the segments and `sp`, jumps to a label, and writes `COPIHUE` to COM1. QEMU checks that string. `jmp 0x8200` is assembled after the halt loop (`org 0x7C00`, a 16-bit near jump) and is not executed. `tests/lang/naked_param.lap` runs under Linux: a naked `inc` and `add` print 42, and a local named `ax` prints 7.

### Changed
- Language version is 0.26.0.

## [0.25.2] - 2026-10-25

### Added
- A scalar or pointer `let` inside a `naked` function is a labeled slot in the image (`mov [__loc_fn_N], eax` in `bits 16` / `bits 32`, `rax` in 64-bit code). It is not a stack frame: a prologue at the first instruction would use the BIOS stack, and `ss = 0` would then address the slot in the wrong segment. The slot is `dd 0` in 16/32-bit code and `dq 0` in 64-bit code, so it stays in a `--boot` sector. An array or a struct local is still `a naked function cannot have local variables`.
- `ds = expr`, and the same form for `es`, `ss`, `fs`, and `gs`, emits `mov <seg>, ax`. The value is the low 16 bits of the accumulator. A local or global with that name is still a variable. `cs` is not writable this way. Reading a segment register is not an expression.
- `tests/boot/seg_local.lap` sets `ds` and `es`, stores a local, and writes `COPIHUE` to COM1. QEMU checks that string. `tests/freestanding/naked_local.lap` is the instruction stream, including a `u8` truncation in `bits 32`. It is assembled, not booted.

### Changed
- `while` / `if` in `bits 16` and the other boot builtins shipped in 0.24.1. This release is the two items that release left out.
- Language version is 0.25.2.

## [0.25.1] - 2026-10-25

### Added
- Hosted `-O2` evaluates `+ - & | ^ *` and an immediate shift directly in the destination register when the operands are scalars, immediates, or scalar memory. `*` by a power of two is still `shl`. `/` and `%` stay on the `rax`/`rdx` path. A narrow integer still truncates in `rax` before the value is stored. `bits 16` and `bits 32` keep the `eax`/`ebx` stream.
- Two more scalar locals may live in caller-saved `r10` and `r11` when no call falls inside the live range. Names that are live across a call still use only callee-saved `r12`–`r15`; a further one stays in its stack slot. `let volatile`, address-taken names, arrays, pointers, structs, a name declared twice, and any function that contains `asm()` stay on the stack.
- A local or global array whose element is 1, 2, 4, or 8 bytes is loaded and stored with `base+index*scale` in one instruction. Pointer indexing is unchanged.
- When a hosted `-O2` function starts with `if (param <op> leaf) { return param; }` and `leaf` is an immediate or another register parameter, the compare uses the incoming register and returns before the frame is built. The base case does not spill a callee-saved register.
- `tests/lang/o2_alu.lap` checks that this matches `-O0`, including six scalars, a value live across a call, a fifth parameter that does not fit in `r12`–`r15`, scaled array loads and stores, `a[j+1]`, short-circuit `&&`, and a `let volatile` local.

### Changed
- Language version is 0.25.1. `-O0`, `--freestanding`, `--flat`, and `--boot` generate the same code as 0.25.0.

## [0.25.0] - 2026-10-25

### Added
- `copihue` accepts more than one source file. The files share one namespace and one assembly unit, in the order given. This replaces concatenating `.lap` files with `cat`.
- A top-level `import "path.lap";` compiles that file at that point. The path is relative to the directory of the file that contains the import. An absolute path is used as written. Importing a file that is already loaded is a no-op, including a second `import` of the same path. `import` is only recognized at the top level and only when the next token is a string, so a function may still be named `import`.
- A second definition of the same top-level function, global, struct, or `data` name is `function 'f' is already defined at file:line:col` (the word is `global`, `struct`, or `data` for those declarations). The message names the earlier file and line, and the caret is on the new definition. A forward declaration (`fn f();`) and a later definition are one function, in either order, including across files.
- A cycle is `import of 'path' is a cycle`. A missing file is `cannot open import 'path'` from an import, or `copihue: error: cannot open 'path'` from the command line. The path compared is the string, not a canonical real path: `a.lap` and `./a.lap` are not the same file.
- `tests/lang/multi_file.lap` imports a sibling and prints 42. The suite also compiles two files from the command line and rejects a duplicate name across them.

### Changed
- Language version is 0.25.0.

## [0.24.1] - 2026-10-25

### Added
- In a `bits 16` or `bits 32` function, integer expressions and `if` / `while` use `eax` (and `ebx` / `ecx` / `edx`), not `rax`. `mov rax, 1` is what nasm rejects in those modes. `while (1)` and `if (inb(port) & mask)` assemble. A 64-bit function is unchanged.
- `read_cr0` / `read_cr2` / `read_cr3` / `read_cr4` and `write_cr0` / `write_cr3` / `write_cr4` emit `mov eax, crN` and `mov crN, eax` in `bits 16` and `bits 32`. There is no `mov ax, cr0` encoding. In `bits 64` they still emit `mov rax, crN`.
- `inb` / `inw` / `inl` / `outb` / `outw` / `outl` load the port with `edx` in those modes. `outb(0x92, inb(0x92) | 2)` no longer emits `mov rax, 146`.
- `rdmsr` in `bits 16` / `bits 32` leaves the low half in `eax` and the high half in `edx`. It does not emit `shl rdx, 32`. `wrmsr` writes `edx:eax`. `wrmsr(m, rdmsr(m) | 0x100)` keeps the high half. A value that is not an `rdmsr` writes `edx = 0`.
- `lgdt(&name)`, `lidt(&name)`, and `invlpg(&name)` accept a `data` label (and a label inside a `data` block). The old error was `use of undeclared variable 'gdtr'`. In `bits 16` / `bits 32` the instruction is `lgdt [name]`, not `lgdt [rax]`.
- A `db` / `dw` / `dd` / `dq` operand may be a label plus or minus an integer: `dq page + 3`, `dq page + 0x83`. NASM evaluates the address. A lone label (`dd gdt`) is unchanged.
- `if carry { } else { }` branches on CF (`jnc`). `int_carry()` returns 1 when CF is set and 0 otherwise (`setc`). Both work after `int(0x13)` or `asm("stc")`, in every mode.
- `cpuid(leaf)` executes `cpuid` and returns `eax`. `cpuid_edx(leaf)` returns `edx`, which is where the long-mode bit lives (`1 << 29` after leaf `0x80000001`). `cpuid()` with no argument is `cpuid(leaf) takes 1 argument`.
- `tests/boot/realmode_builtins.lap` enters protected mode with `lgdt(&gdtr)` and `write_cr0` and writes `COPIHUE` to COM1. QEMU checks that string. `tests/freestanding/bits32_regs.lap` is the instruction stream for the MSR and `cpuid` forms; it is assembled, not booted.

### Changed
- Language version is 0.24.1.

## [0.24.0] - 2026-10-25

### Added
- Assignments, direct-call arguments, and `return` check integer and pointer types. The message is `expected T, found U`, `argument N of 'f': expected T, found U`, or `return value: expected T, found U`, with the source line and a caret. The argument count was already checked (`function 'f' takes N argument(s), not M`).
- `as` is an explicit conversion and is not a keyword. `&e as *u8` is `(&e) as *u8`. `1 + 2 as u8` is `1 + (2 as u8)`. A cast to a pointer or to `i64`/`u64` emits no instruction. A cast to 8, 16, or 32 bits truncates (unsigned zero-extend, signed sign-extend): `300 as u8` is 44 and `200 as i8` is -56.
- A literal that does not fit an 8, 16, or 32-bit destination is `expected u8, found integer literal 300` (and the same form for the other widths). A non-literal store into that width truncates. A narrow parameter is truncated when it is received.

### Changed
- An integer literal still converts to any pointer, so `let vga: *u16 = 0xB8000` keeps compiling. An integer variable does not. `*i8` and `*u8` match; `*u8` and `*Point` do not. `mut` and `volatile` are ignored when comparing pointers. `malloc`, string literals, and `bss_start()` / `bss_end()` keep the types existing kernels use. `syscall` / `syscall6` arguments stay raw register values.
- Arithmetic operators are still 64-bit. The truncation is at the store, at a narrow parameter, and at `as`. Scalar slots are still 8 bytes; the value is masked or sign-extended before the qword store, or before it is written to `r12`–`r15` when hosted `-O2` keeps that local in a register. Packed, volatile, pointer, and array stores already write the real width.
- Indirect calls, comparisons, and array or struct return types are not checked.
- Language version is 0.24.0.

## [0.23.1] - 2026-10-25

### Added
- Hosted `-O2` keeps up to four scalar locals or parameters in `r12`–`r15` and evaluates a simple right-hand side in `rbx` instead of `push`/`pop`. Arrays, pointers, structs, address-taken names, `let volatile` locals, a name declared twice, and any function that contains `asm()` stay on the stack. `-O0`, `--freestanding`, `--flat`, and `--boot` generate the same code as 0.23.0.
- `tests/lang/o2_regs.lap` checks that this matches `-O0`, including a call, recursion, `&local`, sibling blocks, `malloc`, and a volatile global.

### Changed
- `malloc` holds the requested size in `rbx` so it does not clobber a local kept in `r12`.
- Language version is 0.23.1.

## [0.23.0] - 2026-10-25

### Added
- `ltr(selector)` loads the task register (`ltr ax`). The argument is the selector value, not the address of the TSS. In hosted mode the error is `ltr() is only available with --freestanding, --flat, or --boot`.
- `iretq()` and `sysretq()` emit the instructions a kernel uses to enter or leave ring 3 on a frame it built itself. NASM has no `sysretq` mnemonic; the text is `o64 sysret` (REX.W SYSRET, encoding `48 0F 07`), which loads RIP from `rcx` and RFLAGS from `r11` and enters ring 3.
- A 64-bit TSS is a `packed struct` of 104 bytes: `rsp0` at offset 4, `ist1` at 36, and the I/O map base at 102. `tss.rsp0 = sp` (or `p->rsp0 = sp`) is the context-switch write. An ordinary struct would put every field in an 8-byte slot and would not match the CPU.
- `tests/flat/user_syscall.lap` programs `EFER.SCE`, `STAR`, `LSTAR`, and `SFMASK` with `rdmsr` / `wrmsr`, then `ltr`.
- `tests/usermode` is a floppy image QEMU boots. The sector loads a flat kernel at `0x8000`. The kernel enters long mode, loads a TSS, programs the syscall MSRs, `iretq`s to ring 3, and the user code does `syscall` and `int 0x80`. COM1 shows `USER`. The second interrupt runs only after `tss.rsp0` is changed, on that new stack.

### Fixed
- A `syscall fn` with 7 parameters popped its return value into `rax` before `sysret`. The spacer and the seventh argument are dropped with `add rsp, 16`, so ring 3 receives the value the body returned.

### Changed
- `interrupt fn` still ends in `iretq`. That returns to ring 3 when the CPU frame's `CS.RPL` is 3; the epilogue does not build the frame. `syscall fn` still ends in `o64 sysret`, which is the 64-bit return to ring 3. The `syscall` instruction does not switch stacks through the TSS; `set_syscall_stack` still does. `TSS.rsp0` is what the CPU loads on an interrupt from ring 3.
- Language version is 0.23.0.

## [0.22.2] - 2026-10-25

### Fixed
- `let` is scoped to its block. A name is visible from its declaration to the end of that block, a nested block may shadow it, and declaring the same name twice in one block is `redeclaration of 'name' in the same block`. Two `let b` in sibling blocks no longer share a lookup: the use reads the `b` that is in scope, not an earlier one from another branch. `{ ... }` is a statement. `for (let i = ...)` scopes `i` to the loop. Parameters share the function body's scope.

### Added
- Freestanding and flat tests that `fn f() -> *u8` compiles. The form has been accepted since 0.22.1.

### Changed
- Language version is 0.22.2.

## [0.22.1] - 2026-10-25

### Added
- A function return type may be any type, not a single token. `-> *u8`, `-> *mut u8`, `-> *volatile mut u8`, `-> **u8`, `-> [u8; 4]`, and `-> [*u8; 2]` parse. A missing type is `expected a type, found '...'`. The type is not checked, and the value still comes back in `rax`.

### Changed
- Language version is 0.22.1.

## [0.22.0] - 2026-10-25

### Added
- `naked fn` emits no prologue and no `leave`. `return` and falling off the end are a bare `ret`. A naked function takes no parameters and cannot have locals. It cannot be `interrupt` or `syscall`.
- `bits 16`, `bits 32`, and `bits 64`, in either order with `naked`, select the NASM mode for that function. `bits 16` and `bits 32` must be naked, because the frame uses 64-bit registers. The compiler emits `bits 64` afterwards. A function without `bits` emits no mode directive.
- `data name { ... }` emits labeled raw bytes in the text stream: `db`, `dw`, `dd`, `dq`, `times`, `align` (zero fill), and labels. A string expands to its bytes, so `;` inside the text is data. `asm()` still splits on `;`.
- `ljmp(selector, label)` emits `jmp sel:name`. `int(n)` emits `int N` from one integer literal (`int(0x10)` is `int 16`, encoding `CD 10`). Both are a compile error in hosted mode.
- `--boot` writes a 512-byte sector at `org 0x7C00`, padded with `times 510-($-$$) db 0` and signed `dw 0xAA55`. `_start` must be `bits 16 naked fn`. `--flat` and `--boot` cannot be combined.
- `tests/boot/boot_sector.lap`: a sector written only in Copihue. It prints with BIOS teletype and jumps to 32-bit protected mode, which writes `COPIHUE` to COM1. The hexdump is golden at `-O0` and `-O2`. CI boots it with QEMU when `qemu-system-x86_64` is installed.

### Changed
- Language version is 0.22.0.

## [0.21.0] - 2026-10-25

### Added
- Local arrays can be indexed in `--freestanding` and `--flat`. The hosted bounds trap (`syscall` + `exit`) is omitted there. Hosted programs keep the check. `&arr[i]` follows the same rule.
- Struct assignment `a = b` copies exactly the struct's bytes for ordinary and packed structs: locals, globals, array elements, and nested fields. A packed copy does not overwrite the next element. A mismatched struct type is a compile error.
- `*volatile T`, `*volatile mut T`, `*mut volatile T`, and `volatile name: T` fields. Each read and write uses the access width, is marked `  ; volatile`, and is not folded or lifted out of a loop at `-O2`. `let volatile` on a struct or an array is a compile error.
- `tests/flat/min_kernel.lap` exercises a local array, a packed struct copy, a `*volatile u32` store, and `read_cr2()`.

### Fixed
- Nested field access (`r.b.x` on an ordinary struct) uses the field's real offset. It used to address the first 8 bytes of the nested value, so `area` of a `Rect` was wrong. The callee's copy is still independent of the caller.

### Changed
- Language version is 0.21.0.

## [0.20.1] - 2026-10-25

### Added
- Freestanding and flat builtins `read_cr0()`, `read_cr2()`, `read_cr3()`, and `read_cr4()` return the register as an `i64`. `write_cr0(v)`, `write_cr3(v)`, and `write_cr4(v)` store that value and leave it in `rax`. In hosted mode each one is a compile error.
- `invlpg` accepts a variable address. The freestanding suite assembles `invlpg [rax]` from a computed local.

### Fixed
- `tests/flat/min_kernel.lap` installs IDT gates with code selector `0x18`, the 64-bit code segment of the AtomicOS bootloader GDT. Selector `0x08` is that loader's 32-bit code segment and hangs. The image assumes that GDT and is not a generic bootable kernel.

### Changed
- Language version is 0.20.1.

## [0.20.0] - 2026-10-25

### Added
- `packed struct`: fields use their real width with no padding, so an x86-64 IDT gate is 16 bytes. Global arrays of structs can be indexed and their fields assigned without clobbering a neighbor.
- Function addresses (`&name`) and indirect calls through a local, a global, or an array element.
- `interrupt fn` (0 arguments, or 1 for the CPU error code; saves the general registers; returns with `iretq`) and `syscall fn` (Linux register convention in, up to 7 arguments, stack switch, `sysret`). `set_syscall_stack(top)` publishes the kernel stack those entries switch to.
- `let volatile` globals. A volatile global is loaded and stored on every use and is not folded or lifted out of a loop.
- Functions may take up to 16 parameters. Arguments past the sixth use the System V stack slots.
- Freestanding instructions `lidt`, `lgdt`, `invlpg`, `rdmsr`, `wrmsr`, and `swapgs`.
- `tests/flat/min_kernel.lap`: a `--flat` image with boot, serial output, a bump allocator, a packed IDT, an interrupt handler, and a syscall entry.
- Diagnostics for an unknown function, a direct call with the wrong argument count, an assignment to an undeclared name, and an interrupt function with the wrong shape.

### Changed
- Language version is 0.20.0.

## [0.19.0] - 2026-10-22

### Changed
- Source files now use the `.lap` extension (from *Lapageria rosea*, the copihue). All tests and examples were renamed.

### Deprecated
- `.cph` (v0.18.x) and `.ch` (Chronos) are still accepted, with a warning asking you to rename the file to `.lap`.

## [0.18.2] - 2026-10-22

### Fixed
- `ptr->field` through a struct pointer parameter generated no code (reads returned garbage, writes were dropped). It now loads and stores the field, and an unknown field is a compile error.

## [0.18.1] - 2026-10-22

### Changed (breaking)
- The compiler command is now `copihue` (source `compiler/bootstrap-c/copihue.c`). `make install` installs `copihue`.

### Added
- `--flat ADDR`: build a raw bare-metal binary (`nasm -f bin`, `org ADDR`) that starts at `fn _start`, with no assembly entry stub. New built-ins `bss_start()` and `bss_end()` (flat mode only). This lets the AtomicOS kernel be written entirely in Copihue.
- Tests for flat binaries and for the new error messages.

---

## [0.18.0] - 2026-10-22

First release under the new name **Copihue** (formerly Chronos).

### Changed (breaking)
- Renamed the language to Copihue. The compiler command is `copihue` (`compiler/bootstrap-c/copihue.c`) and the source extension is `.cph`. `.ch` is still accepted with a deprecation warning.
- The default output executable is `a.out` (was `chronos_program`). Use `-o` to choose a name.
- Indexing a variable that is not an array or a pointer is now a compile error. It used to silently index the stack. Declare such parameters as pointers, e.g. `buf: *i8`.

### Added
- CLI: `-o`, `-S`, `--freestanding`, `--version`, `--help`, `-v`. The compiler is quiet by default and exits non-zero on any error.
- Diagnostics as `file:line:col: error: ...` with the source line and a caret: syntax errors, undeclared variables, unknown struct fields, bad escapes, unexpected characters, `break` outside a loop.
- `else if`, `break` and `continue`, and `for` steps written as `i++` or `i += n`.
- Bitwise operators `& | ^ ~ << >>` with Rust-like precedence; hex, binary and `_`-separated literals; character literals; string escape sequences.
- `u16`/`u32`/`u64` element types for arrays and pointers.
- Freestanding mode for kernels: `inb/inw/inl`, `outb/outw/outl`, `cli`, `sti`, `hlt`, `pause`, `asm("...")`.
- `make`, `make test`, `make install`; language reference in `docs/REFERENCE.md`.
- Regression suite: every test and example is compiled at `-O0` and `-O2` and compared to golden output, plus error-message, freestanding and HTTP server/client tests, all running in CI.

### Fixed
- Structs passed by value (callee crashed or assembled with undefined symbols); nested struct sizes and nested struct literals.
- Nested calls in argument lists no longer clobber earlier arguments, including in `write(fd, s, strlen(s))`.
- Stack frames are sized from the actual locals (was a fixed 1 KB, so large locals overwrote the return address), and `println` no longer overwrites locals.
- Signed `/` and `%` round toward zero, including the `-O2` shift and mask fast paths (`-7 / 2` was `-4`).
- `print`/`println` of a buffer printed nothing.
- `open()` with no mode created files that the owner could not read (`0644` was emitted as decimal).
- Examples: wrong `sin_port` byte order in the HTTP server and clients (the server listened on port 16415 instead of 8000), pointer parameters, a `test_loop` that looped forever.
- `break` used to be silently ignored.

---

## [0.17.0] - 2025-10-27

### Añadido
- **Compilador optimizador**:
  - Constant folding (-O1): Evaluación en compile-time
  - Strength reduction (-O2): Optimización de potencias de 2
  - Flags de optimización: -O0, -O1, -O2
- Documentación completa de optimizaciones
- Suite de benchmarks
- Demo interactivo de optimizaciones

### Mejorado
- Reducción de código generado: 20%
- Speedup: 3-40x en operaciones optimizadas
- Documentación reorganizada y consolidada

### Resultados
- 100% correctitud verificada
- 100% seguridad mantenida
- 100% determinismo preservado

---

## [0.16.0] - 2025-10-27

### Añadido
- Documentación reorganizada
- Guías de optimización manual
- Ejemplos de benchmarks

### Mejorado
- Estructura de carpetas
- Standard library organizada

---

## [0.15.0] - 2025-10-27

### Añadido
- **Operador módulo** (`%`)
- **Operadores lógicos** (`&&`, `||`, `!`)
- **Arrays locales tipados**: `let arr: [i32; 10]`
- **Operadores de incremento**: `++`, `--`
- **Operadores compuestos**: `+=`, `-=`, `*=`, `/=`, `%=`

### Mejorado
- Sintaxis más expresiva
- Código 40% más conciso
- Ejemplos actualizados

---

## [0.14.0] - 2025-10-26

### Añadido
- Reorganización de proyecto
- Standard library expandida
- Documentación mejorada

### Mejorado
- Estructura de carpetas clara
- Separación docs/examples/stdlib

---

## [0.13.0] - 2025-10-26

### Añadido
- **File I/O**: `open()`, `close()`, `read()`, `write()`
- Proof of concept de self-hosting
- Ejemplos de procesamiento de archivos

---

## [0.12.0] - 2025-10-25

### Añadido
- **Inicialización de arrays**: `{1, 2, 3}`
- **Inicialización de strings**: literales directos
- Ejemplos de uso

---

## [0.11.0] - 2025-10-25

### Añadido
- **Array types**: `[i32; 100]`
- **Pointer types** (básico)
- Verificación de tipos en arrays

---

## [0.10.0] - 2025-10-25

### Mejorado
- Refactorización del codegen
- Reducción de complejidad: 289 → 65 líneas
- Código más mantenible

---

## Formato

- **Añadido**: Nuevas características
- **Cambiado**: Cambios en funcionalidad existente
- **Deprecado**: Características que serán eliminadas
- **Eliminado**: Características eliminadas
- **Corregido**: Bugs corregidos
- **Mejorado**: Mejoras de performance o calidad
- **Seguridad**: Correcciones de seguridad

---

**Nota**: Versionado sigue [Semantic Versioning](https://semver.org/)
