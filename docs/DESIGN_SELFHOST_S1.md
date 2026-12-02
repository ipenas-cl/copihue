# Autoalojamiento, fase S1: devolver y guardar `str` / `[]T` (0.45.0)

**Estado: entregada el 2026-11-10, pendiente de la revisión de Ignacio Peña.** Es la fase S1 de [DESIGN_SELFHOST.md](DESIGN_SELFHOST.md) §4, con la lista cerrada de [SELFHOST_S0.md](SELFHOST_S0.md) §3.1. Corte: Copihue **0.45.0** (rama `selfhost/s1`, sobre `main` en `6ac49e7`).

Lo que entró, en este orden (un commit por punto):

1. **Arreglo previo: devolver un struct por valor.** No estaba en la lista de S1; es el hallazgo de [DESIGN_SECURITY.md](DESIGN_SECURITY.md) §2.7 punto 4. Ignacio lo confirmó en Linux: `tests/test_struct_return.lap` imprimía `7` cuatro veces a `-O0` y a `-O2` porque `return p` dejaba en `rax` la dirección del slot de `p` en un frame que ya no existía.
2. **Hueco 1:** `-> str` y `-> []T`.
3. **Hueco 2:** `str` y `[]T` como campo de struct.

Nada de lo que S0 §3.2 dejó fuera entra aquí (§5). Esta máquina es macOS y no ejecuta ELF de Linux: lo que sí se ejecutó está en §6.

## 1. La ABI de retorno: un solo puntero oculto

Enum, struct y slice vuelven por el mismo camino, el que ya tenía el enum ([DESIGN_ENUMS.md](DESIGN_ENUMS.md), «Devolver un enum»; `gen_sret_call`, `emit_sret_rdi`):

- El llamador pasa en `rdi` la dirección del destino. Los parámetros reales se corren: `rsi`, `rdx`, `rcx`, `r8`, `r9`, y el sexto en `[rbp+16]`.
- El callee guarda `rdi` en el primer slot de su frame. `return e` copia ahí exactamente el tamaño del valor (un struct `packed` de 3 bytes, byte a byte; un slice, 16 bytes) y deja la dirección en `rax`.
- El destino lo pone el llamador: el slot del `let` (`let p = f()`, `let s: str = f()`); un temporal de su propio frame para una asignación (`p = f()`, `b.p = f()`, `t[i] = f()`, un global), un argumento, `f().x`, `f().len`, `f()[i]`, `print(f())` y una llamada suelta; o su propio destino en `return f()` (no hay copia intermedia).
- Una función que llega al final sin `return` deja ceros en el destino (un struct en cero, un slice con puntero nulo y largo 0), como una función entera devuelve 0. El enum no cambió: sigue sin escribir nada en ese caso.

**Por qué esta y no `rax:rdx` para los 16 bytes de un slice.** SysV devolvería un `{ptr, len}` en `rax:rdx`. Se eligió el puntero oculto porque ya estaba escrito y probado para el enum, porque un solo camino cubre los tres tipos (y cualquier tamaño de struct), porque `return f()` reenvía el destino sin copiar y porque el `let` recibe el valor sin pasar por registros. No se midió ninguna de las dos variantes; no hay una razón medida para cambiar, y este documento no afirma que una sea más rápida.

**Con C.** Para un struct de más de 16 bytes coincide con el retorno en memoria de SysV. Para un struct de 16 bytes o menos y para un slice no coincide (SysV usaría `rax`/`rdx`). Un `extern fn` que devuelve un struct o un slice usa la ABI de Copihue; entre objetos `-c` de Copihue siempre coincide. El compilador no sabe en qué lenguaje está la otra mitad y no da error.

**Modos.** Hosted, `--freestanding`, `--flat` de 64 bits, `-c` y `--nasm` toman el mismo texto. Una función `naked`, `interrupt`, `syscall` o `bits 16`/`bits 32` no puede devolver un struct ni un slice (`a struct cannot be returned from a naked, interrupt, syscall, or bits 16/32 function`, `a slice cannot be returned from ...`), y una `ms64 fn` devuelve en `rax` (`an ms64 function returns an integer or a pointer, not a struct`, `... not a slice`). En hosted `-O2` esa función arma su frame con `rbp` (guarda `rdi`), como la que devuelve un enum, y el local que recibe un struct no va a un registro.

**No se comprueba:** una llamada por puntero a función (`let f = make; f(...)`) a una función que devuelve un struct o un slice no pasa destino en `rdi`; el tipo de un puntero a función no dice qué devuelve. Lo mismo vale desde antes para el enum.

## 2. Devolver un struct

`return` acepta un local, un parámetro, un global, un campo (`b.p`), un elemento (`t[i]`), `*q` con `q: *T`, un literal (`T { ... }`, armado en un temporal en cero) o una llamada que devuelve el mismo struct. Los errores nuevos, todos con `archivo:línea:col`:

| Caso | Mensaje |
|---|---|
| otro struct, aun con los mismos campos | `return value: expected P, found Q` |
| un entero | `return value: expected P, found i64` |
| `return;` | `return needs a 'P' value` |
| `let p: P = f()` con `f` que devuelve `Q` | `expected P, found Q` |
| `p = f()` con `f` que devuelve `Q` | `cannot assign struct 'Q' to struct 'P'` (el de siempre) |
| `f().z` sin ese campo | `struct 'P' has no field 'z'` |
| `n().x` con `n` que devuelve un entero | `'n' does not return a struct; it has no field 'x'` |
| `return p` de un struct desde `-> i64`, `-> *P`, etc. | `return value: expected i64, found P; a struct is returned by value only from '-> P'` |

El último es nuevo y cierra el mismo agujero por el otro lado: la dirección de un struct local usada como valor de retorno escalar también es una dirección del frame muerto.

`let p = make()` sin tipo toma el struct que devuelve la llamada. Sin una llamada, `let x = e` sigue sin inferir un struct.

## 3. Devolver un slice y las vistas a memoria muerta

`-> str` y `-> []T` aceptan en `return` un slice local o global, un parámetro slice, un arreglo global, un literal (`return "cero"`, vive en `.rodata`), un rango (`s[i..j]`), `slice(p, n)`, un campo slice y una llamada que devuelve el mismo slice. Todo menos la llamada se arma con las mismas reglas que `let t: []T = e` y después se copian los 16 bytes. `return 7` es `return value: expected []u8, found i64`; otro elemento, `expected []i64, found []u8`; `return;`, `return needs a '[]u8' value`.

Lo devuelto es una **vista**: un puntero y un largo, sin dueño. Si apunta a memoria del callee, esa memoria se termina con el `return`. El compilador lo detecta, sin costo en el código que sale, en estos casos, y es error:

- `return a` con `a` un arreglo local: `a slice of local array 'a' cannot be returned; the array ends with the function`.
- `return s` con `s` un slice local que vio un arreglo local, un `vec` local (su buffer se libera al salir del bloque) o la dirección de un local, directo o a través de otro slice local, de un rango (`s[0..n]`) o de una asignación (`u = t`): `'s' views memory of this function (a local array, a local vec, or the address of a local) and cannot be returned`.
- `return slice(&x, n)`, `return slice(&a[0], n)`, `return slice(a, n)` con `a` arreglo local, y un rango de un slice marcado: `this slice views memory of this function (...) and cannot be returned`.

La marca es por local y no se borra: si un slice vio memoria del frame y después se le asigna otra cosa, sigue marcado. Eso puede rechazar un programa correcto; no deja pasar uno de esos casos.

**No se detecta** (compila y devuelve memoria muerta):

- Una vista guardada en un campo: `t.text = buf_local; return t.text;` o devolver el struct entero que la contiene. Los campos no llevan la marca.
- Una vista guardada en un global (`g = s_local`) y devuelta después.
- `slice(p, n)` con `p` un puntero local que apunta al frame (`let p: *u8 = &x; return slice(p, 1);`).
- `-> *T` con `return &local` sigue compilando, como antes de 0.45.0 (es un puntero, no un slice).

Un parámetro `s: []T` ve memoria del llamador: `return s` y `return slice(&s[1], 1)` son correctos y no se marcan.

Quien llama recibe la vista en el slot de `let s: str = f()`, en un temporal para `s = f()`, para un argumento, `f().len`, `f().ptr`, `f()[i]` (lectura y escritura, con la misma comprobación de límites que un local en hosted), `print(f())` y `for x in f()`. `f() == s` y `f() == x.f` se comparan (§4). Usarla como escalar es `a slice is not a scalar; read .ptr or .len`; `let s = f()` sin tipo sigue pidiendo el tipo (`a slice must be declared as []u8`).

## 4. `str` / `[]T` como campo de struct

Un campo `text: str` o `items: []Tok` mide 16 bytes, el puntero en el offset 0 y el largo `i64` en el 8, alineado a 8 (a 1 en un `packed struct`). `struct Tok { kind: i64, text: str, line: i32 }` mide 32: `text` en 8, `line` en 24. El elemento sigue las reglas de un slice: entero, puntero o struct. La tabla de tipos lo escribe `[]T` (`str` es `[]u8`).

Entra, en un local, un parámetro, un global, un elemento de arreglo o de slice, un campo de otro struct, a través de `p.f` y `p->f` con `p: *T`, y en el struct que devuelve una llamada:

- `x.f.len`, `x.f.ptr`; `x.f[i]` leído y escrito con la comprobación de límites de un local (hosted; `--freestanding`/`--flat` solo con `--checked`); `x.f[i].y` si el elemento es un struct.
- `x.f = e` con `e` cualquier cosa que acepte `let t: []T = e` (un slice, un arreglo, un literal, un rango, `slice()`, otro campo, una llamada); el literal de struct `T { text: s }` igual.
- `let t: str = x.f`, pasar `x.f` a un parámetro `str`, `return x.f`, `print(x.f)`, `for c in x.f`.
- `==` y `!=` entre un campo `str`/`[]u8` y un local, otro campo, o una llamada que devuelve `str`. Dos nombres siguen siendo el `if`/`for` de antes del frame (`lower_str`); con un campo o una llamada no hay nombre, así que la comparación pasa a ser una llamada a `__slice_eq`, una rutina de 17 instrucciones que el compilador emite una vez y solo si el programa la usa: compara el largo y después los bytes, y sale en la primera diferencia, igual que el `for`. No es de tiempo constante (ver R6 en DESIGN_SECURITY).
- Copiar el struct entero (`v = u`, `let v: Tok = u`, por valor a un parámetro, como valor de retorno): son bytes; el campo copia la vista, no el texto.
- `sizeof` y `offsetof`.

Errores: usar el campo como escalar (`x.f + 1`) es `a slice is not a scalar; read .ptr or .len`; `x.f.len = 3`, `slice field 'len' is read-only`; `x.f.cap`, `slice has no field 'cap'`; `volatile s: str`, `volatile cannot apply to a slice`; `o: []Option`, `a slice element cannot be an enum`; `x.f = 5`, `a slice is initialized from an array, a slice, or slice()`.

**`==` entre dos structs que tienen un campo `str`.** No cambió (eso es SEC-1): compila y compara las **direcciones** de los dos structs, no su contenido ni el texto de sus campos ([DESIGN_SECURITY.md](DESIGN_SECURITY.md) §2.6). `t == u` es 0 aunque `t.text` y `u.text` tengan los mismos bytes. Para comparar el texto se escribe `t.text == u.text`.

## 5. Qué queda fuera (S0 §3.2), con sus mensajes de siempre

- `vec T` como campo, parámetro, retorno o global (`a vec must be a local`, `a vec cannot be returned`).
- `str` en un enum (`an enum field must be an integer or a pointer`).
- `[str; N]`, también como campo (`a slice cannot be an array element`); `vec str`.
- `append`, capacidad, UTF-8, formato.
- Argumentos de línea de comandos.
- `sizeof(T)` dentro de una plantilla.
- Genéricos sobre slices: no se trabajó en ellos. Una sonda con `struct Box<T> { s: []T }` y `Box<i64>` compiló; no hay prueba en la suite.

## 6. Pruebas y qué se verificó dónde

Programas (golden escrito a mano, no ejecutados aquí; los corre `tests/run_tests.sh` en Linux): después se ejecutaron en Linux (Debian, gcc 14.2) y los cuatro goldens coinciden a `-O0` y `-O2` con `tests/run_tests.sh`, `--nasm` y `--native`.

- `tests/test_struct_return.lap`: golden corregido a 10, 20, 99, 88.
- `tests/lang/struct_return.lap`: struct chico (`i32`, `i32`) y grande (6 campos de 1, 2, 4, 8 bytes con relleno, 32 bytes), seis argumentos (el sexto por la pila), llamadas anidadas (`add(add(...), add(...))`), recursión (`fibp(10)` = 55, 89), el resultado usado dos veces y después de una función que escribe 64 qwords en su frame, asignación a local, campo, elemento y global, `f().y`, argumento, todas las formas de `return`, caer al final (ceros) y un `packed struct` de 3 bytes en el elemento del medio de un arreglo sin tocar a los vecinos.
- `tests/lang/slice_return.lap`: literales, una vista del texto del llamador, rangos, un arreglo global, `slice(p, n)` sobre un arreglo del llamador (y que la vista ve el cambio posterior), reenvío, seis argumentos, caer al final (largo 0), `f().len`, `f()[0]`, `print(f())`, argumento, asignación, `==` con otro `str`.
- `tests/lang/struct_str.lap`: todo lo de §4, incluidos `==`/`!=` campo-local, campo-campo, llamada-local y campo de una llamada, un `[]i64` que ve un arreglo global y escribe en él, un `packed struct`, un `[]Tok` de structs que tienen `str`, y escribir a través de `l.items[0].kind`.

Errores (`.err` generados por el compilador y revisados): `tests/errors/sret_*.lap` (struct: tipo, otro struct, `return;`, struct desde `-> i64`, naked, ms64, campo de llamada, `let`; slice: arreglo local, vistas, `&x`, tipos, usos), `slice_ret_vec.lap`, `slice_field.lap`, y `str_ret.lap` y `slice.lap` actualizados (el primero ahora es `return value: expected []u8, found i64`; en el segundo el campo `[]i64` pasó a `[str; 2]`, que sigue siendo error).

**Lo que sí se ejecutó en esta máquina:** `tests/sret/kernel.lap` (30 comprobaciones de retorno de struct y de slice) y `tests/sret/kernel_field.lap` (14 de campos, incluido `__slice_eq` de verdad) arrancan en QEMU (`qemu-system-x86_64`, `--flat 0x8000`, desde el sector de arranque de `tests/usermode/boot.lap`) a `-O0` y `-O2` e imprimen `SRET` por COM1. Es el generador de código freestanding, que comparte con hosted la ABI, las copias y los temporales; las optimizaciones de hosted `-O2` (registros para locales, frame corto) no se ejecutaron, solo se revisaron en el asm. Control negativo: el compilador de 0.44.8 no compila el kernel completo (asignar el resultado era error); una versión recortada (solo `let p = mk(10, 20)` y lecturas) imprime `FAIL01` con 0.44.8 y `SRET` con 0.45.0.

`tests/sret/run.sh` (sección 4l de `tests/run_tests.sh`) además rechaza cada `tests/errors/sret_*.lap` en nativo `-O0`/`-O2`, `--nasm`, `-c`, `--freestanding` y `--flat` con el mismo primer mensaje y línea, sin dejar archivos, y construye los programas de `tests/sret/progs.txt` en nativo, `-c` y `-S` (que `nasm` acepta).

**Texto `-S` de lo demás.** Con `-O0` y `-O2`, los 620 pares programa/nivel de `tests/` y `examples/` que compilan con el compilador de `main` y con este dan el mismo texto salvo `tests/test_struct_return.lap` (que es la Parte 1). El corpus de S0 pasa de 236 a 239 programas (`tests/lang/struct_return.lap`, `slice_return.lap`, `struct_str.lap`).

## 7. Hallazgos que no se corrigieron en S1

Se vieron durante S1; ninguno se tocó en 0.45.0 (son de antes y no eran parte de la lista). **0.45.1** (rama `fix/mem-corruption`) corrigió los que corrompían memoria o daban un valor falso sin aviso, **0.45.2** (rama `fix/struct-bounds`) los puntos 10, 11 y 12, **0.45.3** (rama `fix/struct-addr`) el punto 4 y los puntos 16, 17, 19, 20 y 22, **0.45.4** (rama `fix/struct-init`) el punto 25, la parte de campos del 18 y el 13, y **0.45.5** (rama `fix/frame-escape`) los puntos 28 y 29 y el `return` del 24; el estado de cada uno va al final de su punto.

1. **Un literal de arreglo de `u8` local se guarda con paso 8 y se lee con paso 1.** `let b: [u8; 3] = [97, 98, 99];` escribe un qword por elemento (`mov [rbp-24], rax`, `[rbp-16]`, `[rbp-8]`), pero `b[1]` lee `byte [rbp-24+1]`: 0, no 98. Un `str` armado sobre ese arreglo ve `a\0\0`. `tests/lang/str.lap` lo usa (`let raw: [u8; 2] = [104, 105]`) y no lo nota porque compara dos arreglos armados igual. Llenar elemento por elemento (`b[1] = 98`) es correcto. **Corregido en 0.45.1:** cada elemento va en `i * sizeof(T)` con su ancho, y un elemento struct se arma o se copia; más valores que elementos (que sí escribía fuera del arreglo) y un literal de arreglo fuera de `let` son error. `tests/lang/arr_lit_narrow.lap`.
2. **Un literal de struct como argumento escribe sobre los últimos locales.** `sum(P { x: 3, y: 4 })` guarda 3 y 4 en el slot del último local declarado y en el siguiente (`gen_expr` de `AST_STRUCT_LITERAL` usa el último símbolo como destino). En una sonda pisó un `let keep: i64 = 77` y un campo de otro struct, sin error. **Corregido en 0.45.1:** se arma en un temporal en cero del llamador. Leer un campo de un literal (`P { ... }.x`) pasó a ser error. `tests/lang/struct_arg_lit.lap`.
3. **Un campo struct pasado por valor pasa su contenido como dirección.** `sum(r.a)` con `a: P` carga el primer qword de `r.a` y lo pasa como la dirección del struct. Pasar un local (`sum(p)`) es correcto. **Corregido en 0.45.1**, también para un global, `*q`, `q->a` y un campo struct de un literal (`R { a: g }`). Que el argumento sea del mismo struct que el parámetro se comprueba desde **0.45.2** (R2 de SEC-1, [DESIGN_SECURITY.md](DESIGN_SECURITY.md); `tests/errors/memfix_arg_type.lap`). `tests/lang/struct_arg_place.lap`.
4. **`x.y` sobre algo que no es struct no emite nada.** `let x = 5; print_int(x.y);` compila y `print_int` recibe lo que haya en `rax`. Era la otra mitad de la basura de `test_struct_return.lap` (`p1` no era un struct). Con S1, una llamada que no devuelve struct sí da error (§2); el caso general queda. **Pendiente** (no estaba en la lista de 0.45.1). Dos formas cercanas sí cambiaron en 0.45.1: `P { ... }.x` es error, y `p->f[i].y` lee el campo (antes daba la dirección del elemento). **Corregido en 0.45.3:** un solo chequeo antes de leer o escribir un campo (`check_field_access`): el objeto es un struct o un puntero a uno y ese struct tiene el campo; si no, `x has type i64, which has no field 'y'; only a struct or a pointer to a struct has fields` (o `struct 'P' has no field 'z'`). Cerró también la lectura de un campo que el struct no tiene (`p.z`, sin aviso hasta 0.45.2) y los accesos correctos por un puntero que no es un nombre local (`a.next.v`, un global `*P`, `ps[i].x` con `ps: [*P; N]`, un cast), que no cargaban nada o perdían la escritura. `tests/errors/memfix_field_elem.lap`, `memfix_field_owner.lap`, `tests/lang/field_ptr_chain.lap`; en QEMU, `tests/memfix/kernel_field_ptr.lap`.
5. **Una función llamada como una palabra de NASM** (`word`, `byte`, `dword`...) rompe el camino que pasa por `nasm` (`--flat`, `--boot`, `--nasm`): `call word` no ensambla. El nombre no se decora. **Pendiente** (otro nombre, `at`, en el punto 14).
6. **`-O0` y `-O2` difieren al tipar `0 - 3` como argumento `i16`:** a `-O0` es `expected i16, found i64`; a `-O2` el plegado lo vuelve literal y compila. **Pendiente.**
7. **Un struct de tamaño impar desalinea los slots siguientes** del frame (`[rbp-441]` después de un `packed struct` de 17 bytes). Funciona en x86; no se midió si cuesta. **Pendiente** (punto 6 de 0.45.1, de prioridad baja): redondear el slot cambia el frame, y con él el `-S`, de todo programa con un struct de tamaño impar en el frame; no es corrupción.
8. `gcc -O2 -Wall -Werror` compila el bootstrap sin advertencias con gcc 14.2 (Debian) y con el clang de Apple.
9. **`&a[i]` de un arreglo local da `Array bounds error` en hosted.** La comprobación de límites de `&arr[i]` compara contra 0, no contra el largo del arreglo: `let arr: [i64; 3]; let p: *i64 = &arr[1];` termina con `Array bounds error` a `-O0` y a `-O2`, también en 0.44.8. Con un arreglo global (`examples/binary_search.lap`) y con `&arr` no pasa. **Corregido en 0.45.1:** se compara con el largo declarado y avanza por el tamaño del elemento (antes 8 también para `u8`, `i16`, `i32`); `&p[i]` de un puntero y `&x.f[i]`/`&p->f[i]` dan la dirección del elemento. `tests/lang/slice_return.lap` volvió a `view(&arr[0], 3)`; `tests/lang/addr_elem.lap` y `addr_elem_oob.lap`.

Vistos durante 0.45.1 y no corregidos en esa versión (no estaban en su lista):

10. **El límite de `a[i]` de un arreglo local de structs es su cantidad de slots, no su largo.** `let ps: [P; 2]` con `P` de 16 bytes ocupa 4 slots, y `ps[i]` (lectura, `sum(ps[i])`, `ps[i] = q`) se compara con 4: `ps[2]` y `ps[3]` no terminan el programa y leen o escriben 32 bytes fuera del arreglo. Con elementos de 8 bytes o menos el número coincide. `&ps[i]` ya usaba el largo, y desde 0.45.1 `&a[i]` también para enteros. Visto en el asm (`cmp rax, 4`); no ejecutado. Es corrupción con un índice fuera de rango, que la comprobación de hosted debería atrapar: conviene corregirlo pronto. **Corregido en 0.45.2:** el largo de un arreglo local sale de una sola función (`local_array_len`) que usan la lectura, `&a[i]` y las pasadas de `-O2`; una de ellas (`while (i < N)` sin llamadas) omitía la comprobación de `[P; 2]` con `N = 4`. `tests/lang/struct_arr_bound*.lap`; en QEMU, `tests/memfix/kernel_struct.lap` con `--checked` (con main, COM1 sigue después del acceso fuera de rango).
11. **`ps[i].y = v` sobre un arreglo local de structs no tiene comprobación de límites en hosted** (la lectura `ps[i].y` sí). Visto en el asm; no ejecutado. **Corregido en 0.45.2:** la escritura toma la dirección del elemento de la misma función que la lectura (`gen_array_index`), con su comprobación. `tests/lang/struct_arr_bound_field.lap`; en QEMU, `tests/memfix/kernel_struct_store.lap`.
12. **Un literal de struct en `let` y como elemento de un literal de arreglo no se pone en cero**: `let p: P = P { y: 9 }` deja `p.x` con lo que hubiera en el frame. Como argumento, en `return` y en cualquier otro temporal sí se pone en cero. No escribe fuera; es un valor sin iniciar. **Corregido en 0.45.2:** todo literal se arma de una sola forma (`gen_struct_literal_at`: los bytes en cero y después los campos nombrados). `tests/lang/struct_lit_zero.lap` (ensucia antes la pila); en QEMU, `tests/memfix/kernel_struct.lap`.
13. **`p = P { ... }`** (asignar un literal a un struct ya declarado) es `cannot assign struct '(non-struct)' to struct 'P'`: es error, pero el mensaje no dice qué escribir (`let t: P = P { ... }; p = t`). **Corregido en 0.45.4** (con el punto 25): `p = P { ... }` arma el literal en un temporal en cero y lo copia.
14. `at` (una macro de nasm) como nombre de función rompe el camino de nasm (`--flat`, `--nasm`), como el hallazgo 5.
15. **El mensaje del trap de límites termina en una barra invertida, no en un salto de línea.** Un índice fuera de rango en hosted escribe `Array bounds error\` (19 bytes, el último es `\`) y el programa sale con 1. Los golden lo guardan así (`o2_stride_oob.lap`, `addr_elem_oob.lap`). Es solo el texto; no se tocó (tampoco en 0.45.3, que unificó el bloque: punto 22).

Vistos durante 0.45.2 (en la lista de 0.45.3 los puntos 16, 17, 19, 20 y 22):

16. **`&P { ... }` compila sin emitir la dirección:** el puntero es lo que haya en `rax`; en Linux, `show(&P { x: 10, y: 20 })` cae (139) a `-O0` y `-O2`. **Corregido en 0.45.3:** el literal se arma en un slot propio del frame (en cero, una sola forma, `gen_struct_literal_temp`), uno por cada `&P { ... }` del código, que vive hasta que la función retorna. `return &P { ... }` y `&P { ... }` dentro de un loop (cuerpo, condición o paso) son error de compilación con el arreglo en el mensaje. `tests/lang/struct_lit_addr.lap`, `tests/errors/memfix_lit_addr*.lap`; en QEMU, `tests/memfix/kernel_lit_addr.lap`.
17. **`a[i].x = v` con `a` arreglo de enteros compila y no escribe nada.** **Corregido en 0.45.3** (error de compilación, con el punto 4).
18. **Un arreglo global y un campo `[T; N]` no comprueban el índice**, para ningún tipo de elemento. Es la regla documentada (solo los arreglos locales), pero un índice fuera de rango corrompe en silencio. **Sigue abierto** en 0.45.3: la escritura `h.ps[i].y = v` (punto 19) pasa por el mismo camino que la lectura, que no tiene comprobación. **Campos: corregido en 0.45.4.** La dirección de un elemento de un campo `[T; N]` sale de una sola función (`gen_embedded_elem_addr`, que usan la lectura, la escritura y `&s.arr[i]`, y por la que pasan `s.`, `p.` con `p: *S`, `ss[j].`, `h.s.` y `h.ps[i].y`); compara el índice con `N` con el mismo trap y en los mismos modos que un arreglo local (`emit_index_check`, que ahora usa también la lectura de un local). Un índice constante fuera de rango es error de compilación con el rango válido; uno en rango no lleva comprobación. `tests/lang/field_arr_bound_ok.lap`, `field_arr_oob_*.lap`, `tests/errors/memfix_field_index.lap`; en QEMU, `tests/memfix/kernel_field_bound.lap` con `--checked` (con main, COM1 dice `MEMOKLEAK`). **Los arreglos globales siguen sin comprobación**: su índice se arma en otro lugar (`gen_array_index`, rama global, y `&g[i]`), no en el camino de los campos. Un índice constante fuera de rango de un arreglo local sigue comprobándose en ejecución, no al compilar.
19. **`h.ps[i].y = v` con `ps: [P; N]` campo es error falso** (`the expression has type P, not a pointer`), y `q.arr[i].x = v` con `arr: [*P; N]` tomaba el elemento como un `P` y escribía dentro del arreglo, sobre el campo siguiente. **Corregido en 0.45.3:** todo elemento toma el camino común (`gen_field_addr`, `gen_struct_addr`, `gen_array_index`). `tests/lang/struct_field_arr.lap`, `struct_field_arr_ptr.lap`.
20. **El mensaje del literal struct en un global no dice cómo arreglarlo.** **Corregido en 0.45.3:** `...: a struct literal; declare the global without an initializer (every field starts at 0) and set its fields at run time, e.g. at the start of main`. `tests/lang/global_struct_fields.lap`.
21. **Un struct usado como valor fuera de un argumento sigue siendo su dirección** (`let x: i64 = p`, `p == q`): la otra mitad de R2 y el resto de SEC-1. **Sigue abierto**; desde 0.45.4 un struct como destino (`let t: P = e`, `t = e`) sí es un valor (punto 25).
22. **El bloque del trap de límites está copiado 4 veces.** **Corregido en 0.45.3:** `bounds_trap_text` (el texto) y `emit_bounds_check` (el chequeo en línea); `emit_bounds_hot` (-O2) usa el mismo texto. El `-S` no cambió en ningún modo.
23. `docs/STATUS.md` tiene cifras de inventario viejas ("188 test programs + 38 examples"). **Sigue abierto.**

Vistos durante 0.45.3, no corregidos:

24. **Un puntero a algo del frame que sale por una variable no se detecta:** `let q = &P { ... }; return q;`, `out.next = &P { ... }` por un parámetro, y `return &t` de un local `t` (este, de siempre). El compilador solo rechaza `return &P { ... }` directo. **El `return`, corregido en 0.45.5:** `check_frame_escapes` reemplaza a `check_literal_addresses` (una sola pasada por función, antes de generar código, con los locales y parámetros y su alcance de bloque). `frame_address` reconoce `&x` de un local o parámetro, `&x.f`, `&x[i]`, `&x.a[i]` mientras no haya un puntero en el camino (`frame_object`, con la tabla de structs), `&P { ... }` y un arreglo local usado como valor, también bajo `as`. `return` de una de ellas es error, y `return q` si `q` recibe una en cualquier punto de la función o copia otra variable que la recibe (`let r = q`), sin seguir el orden: `q = &t; q = &g; return q` se rechaza y el mensaje lo dice. Una función que devuelve un slice (tiene su chequeo, §3) y una naked (sin frame) solo revisan `&P { ... }`. **Sigue abierto:** la dirección guardada en un global, en un campo (`out.next = &t`) o por un puntero, pasada a una llamada que la guarda o la devuelve, o con aritmética (`return q + 8`), y `&q[i]`/`&q.f` con `q` marcada. `tests/errors/memfix_ret_*.lap` (diez formas; compilan con 0.45.4), `tests/lang/frame_ok.lap`; en QEMU, `tests/memfix/kernel_frame_ok.lap`.
25. **Un struct declarado desde algo que no es struct queda sin iniciar, sin aviso:** `let t: P = 5`, `let t: P = pp` y `let t: P = *pp` (con `pp: *P`) compilan, evalúan el valor y lo descartan (el `let` de struct llama a `gen_expr` y sigue); `*pp` debería copiar. Es del struct como valor (punto 21). Lo mismo pasaba con `gen_struct_assign` cuando el destino no era struct: devolvía 0 y el llamador lo ignoraba. **Corregido en 0.45.4:** una sola función decide "este valor es un `P`" (`struct_value_type`: un nombre, `*q`, un literal, una llamada, un elemento o un campo; no un campo `[P; N]`) y una sola forma copia (`gen_struct_assign`: `gen_struct_value_addr` del valor, después la del destino, `emit_copy_mem` del tamaño exacto). La usan el `let` de un struct (salvo la llamada y el literal del mismo struct, que se arman en el local), `t = e` a un local o global, `h.p = e`, `a[i] = e`, `s[i] = e` de un slice y `h.ps[i] = e`, que antes era error. `gen_struct_assign` ya no devuelve nada: un destino que no es un struct (un campo arreglo entero, `h.ps = q`) es error con el arreglo, y cualquier valor que no es un `P` también (`cannot initialize 't' of type P with *P; copy the struct it points to with '*pp'`, `... with i64; use a value of type P: ...`, `... with Q; Q and P are different structs; build one: P { ... }`). `tests/lang/struct_copy_let.lap`, `struct_copy_assign.lap`, `tests/errors/memfix_struct_init.lap`; en QEMU, `tests/memfix/kernel_struct_copy.lap` (con main, la parte `let` dice `FAIL01` y las asignaciones no compilan).
26. **`expr_ty` lee un campo `[T; N]` como su elemento** (`h.arr` con `arr: [*P; 2]` es `*P`, `h.ps` con `ps: [P; 3]` es `P`). Era la causa de la escritura mal hecha del punto 19, que ya no pasa por ahí; un campo arreglo usado como struct entero (`h.ps = q`, `let t: P = h.ps`, `sum(h.ps)`) sigue siendo su primer elemento, como antes. **En parte en 0.45.4:** el campo arreglo usado como struct entero ya no es su primer elemento (`struct_value_type` lo rechaza: en `let`, en `=`, como argumento, en un literal y en `return`), y los mensajes lo nombran como `[P; N]` (`found_spelling`). `expr_ty` mismo no cambió (no se interponía): `h.ps` como escalar sigue siendo la dirección del campo, como un arreglo local.
27. Cada comprobación de límites agrega su propia copia de la cadena `Array bounds error` a `.rodata` (`str_0`, `str_1`, ...). No es un error; ocupa bytes. **Sigue abierto**; 0.45.4 agrega más comprobaciones (las de los campos) y con ellas más copias.

Vistos durante 0.45.4, no corregidos:

28. **`let u = *pp` sin tipo, con `pp: *P`, no es un `P`:** toma los primeros 8 bytes como un entero (`u.x` es error después: `u has type untyped, ...`). No corrompe; el mensaje no dice que falta `: P`. Con un nombre (`let u = s`) o un elemento (`let u = a[i]`) toma la dirección, y con un campo (`let u = h.p`), los primeros 8 bytes. **Corregido en 0.45.5:** `let u = e` sin tipo, con `e` un `P` según `struct_value_type`, es error con la línea a escribir (`'u' needs a type: the value is a struct P; write 'let u: P = *pp;'`); `u` queda declarado `P` para no repetir errores. No se infiere el tipo: cambiaría en silencio lo que significan los programas que usaban `u` como entero o dirección. La llamada que devuelve `P` y el literal ya daban a `u` su struct (documentado desde 0.45.0) y siguen igual; un arreglo local sigue decayendo a puntero (`*T`), y el elemento de `for x in s` conserva su error. `tests/errors/memfix_let_untyped_{deref,name,elem,field}.lap`, `tests/lang/struct_let_typed.lap`.
29. **`let t: P = a + b` de dos structs dice `with i64`:** `expr_ty` tipa la suma de dos direcciones como entero. Es error (antes compilaba en silencio), pero el tipo que nombra no es el que escribió el programa. **Corregido en 0.45.5** sin tocar `expr_ty`: `diag_struct_source` nombra el operador (`... with a + b on struct P; a struct has no '+'; build the result field by field: P { x: a.x + b.x, ... }`), en `let` y en `=`. `tests/errors/memfix_struct_op.lap`. Queda el `return` (punto 32).
30. **`&a[i]` de un arreglo local usa la comprobación en línea también a `-O2`** (`emit_bounds_check`), y la lectura usa la de zona fría (`emit_index_check`). El texto del trap es el mismo; unificarlo cambia el `-S` de todo programa que toma `&a[i]` a `-O2`.

Vistos durante 0.45.5, no corregidos:

31. **Un literal struct en un `let` con tipo que no es struct ignora el tipo:** `let a: i64 = P { x: 1, y: 2 }` y `let q: *P = P { ... }` compilan y hacen del local un `P` (`print_int(a)` imprime su dirección; `q.y` lee el campo del struct). No escribe fuera; el tipo escrito no se respeta y no hay mensaje. Está en la rama del literal del `let` en `gen_stmt`, antes de mirar el tipo declarado.
32. **`return a + b` de dos structs en `-> P` dice `return value: expected P, found i64`**, como el punto 29 antes de 0.45.5: el `return` de un struct (`gen_struct_return`) arma su propio mensaje con `found_spelling`, no pasa por `diag_struct_source`.
33. **La pista del escape dice `'-> T'` cuando la función no devuelve un puntero** (`return &t as i64` en `-> i64`, `easy_ret.lap`): el tipo sale del puntero de retorno. Cosmético.

El segfault de `p->campo[i]` del bootstrap ([SELFHOST_S0.md](SELFHOST_S0.md) §3.4) está **corregido en 0.45.1** (`tests/lang/ptr_field_index.lap`). Siguen abiertos SEC-1 (salvo el argumento struct de R2, en 0.45.2, y el struct como destino, en 0.45.4: quedan `==` entre structs, el struct como escalar y R3) y SEC-2 de [DESIGN_SECURITY.md](DESIGN_SECURITY.md), y de esta lista los puntos 5, 6, 7, 14, 15, 18 (los arreglos globales), 21, 23, 24 (lo que no es `return`), 26 (`expr_ty`), 27, 30 y 31 a 33.
