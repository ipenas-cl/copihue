# Diseño: seguridad (errores que no se pueden confundir con datos)

**Estado: propuesta, con una parte implementada.** Desde **0.45.2** el compilador aplica la mitad de R2 que toca a los argumentos struct (§3, R2); el resto de este documento (la otra mitad de R2, R1, R3–R6) sigue siendo solo documentación. 0.45.4 aplica R2 también al struct como destino (`let t: P = e`, `t = e`; §3, R2). 0.45.5 no cambia ninguna regla: pide el tipo en `let u = e` sin tipo cuando `e` es un struct (no se infiere), y rechaza devolver un puntero al frame (§2.7, punto 4). 0.45.6 extiende R2 a un literal struct o una llamada que devuelve un struct dados a un `let` o a una variable de otro tipo (§3, R2), y comprueba el índice de un arreglo global (no es una regla de este documento: es memoria escrita fuera del arreglo; [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7, punto 18). 0.45.7 no cambia ninguna regla de este documento: comprueba el índice de la escritura `a[i] = v` en un arreglo local de enteros o de punteros, que antes no se comprobaba en ningún modo y escribía en el frame fuera del arreglo (§7, punto 34). 0.45.8 no cambia ninguna regla de este documento: un índice constante fuera de rango en la lectura o en `&a[3]` de un arreglo local es error de compilación (antes atrapaba al ejecutar; §7, punto 44), un arreglo de largo 0 es error (§7, punto 43), y el texto del trap de límites queda en una sola copia por programa (§7, punto 27). 0.45.10 no cambia ninguna regla de este documento: un tipo escrito se respeta o es error (§2.9; un arreglo de arreglos, un puntero a arreglo, un cast a arreglo y un retorno de arreglo eran otro tipo en silencio). 0.45.17 completa R2 (un struct usado como número y `==` entre structs son error) e implementa de R3 lo que el documento fija: una llamada suelta que descarta un enum de forma `Ok`/`Err` es error, y `let _ = f();` lo descarta a propósito (§3, R2 y R3; §2.16); además extiende el escape de un puntero al marco a un global y a un puntero de un parámetro (§2.7, punto 5). 0.45.18 no cambia ninguna regla de este documento: una sentencia que es una expresión se evalúa (no hacía nada, ni sus llamadas), y el escape de un puntero al marco sigue también un puntero local, una llamada y la aritmética (§2.17; §2.7, punto 5). 0.45.19 no cambia ninguna regla de este documento: el escape sigue también un método, un genérico y un guardado por otro parámetro, y el orden de un bloque (§2.18; §2.7, punto 5). 0.45.20 no cambia ninguna regla de este documento: el escape sigue un guardado por un puntero a una variable puntero local y los guardados atómicos, rechaza una dirección del marco pasada a un puntero a función, y toma el tipo de un receptor `let` sin tipo de su inicializador (§2.19; §2.7, punto 5). 0.45.21 no cambia ninguna regla de este documento: el escape sigue lo guardado en elementos y campos de arreglos y structs locales, y cada puntero lleva a qué locales puede apuntar (§2.20; §2.7, punto 5). 0.45.22 no cambia ninguna regla de este documento: el escape sigue lo que una función devuelve que leyó por su parámetro, una lectura de más de un paso, una lectura por un puntero cuyo origen no se sigue y un guardado por un puntero que da una llamada (§2.21; §2.7, punto 5). El costo de los chequeos de límites (el mismo programa con y sin ellos, método, script, tamaños y una primera medición de tiempos en Linux) está en [BENCH_BOUNDS.md](BENCH_BOUNDS.md). 0.45.3 no cambia ninguna regla de este documento: cierra caminos que daban un valor falso o perdían una escritura sin aviso (`&P { ... }`, un campo de algo que no es struct; [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7, puntos 4, 16, 17 y 19). Corte de referencia del análisis: Copihue **0.44.8** (`compiler/bootstrap-c/copihue.c`, `LANG_VERSION`; `main` en `95d3f7a`). Cada regla está marcada **Implementado** (el compilador ya lo hace, con la prueba que lo muestra) o **Propuesta** (no existe; aquí solo se describe).

Lo que este documento afirma del compilador se comprobó en el código y con programas de prueba compilados con `-S` a `-O0` y `-O2` (§2). La máquina donde se verificó es macOS y no ejecuta ELF de Linux: nada de lo de abajo se ejecutó, salvo el propio compilador. No se afirma ninguna velocidad.

## 1. Por qué este documento

En noviembre de 2026 se publicó CVE-2026-123158, apodado "\*sshole" ([sshhole.com](https://sshhole.com/), [aviso en oss-security](https://www.openwall.com/lists/oss-security/2026/11/05/3), [notas de OpenSSH 10.6p2](https://www.openssh.org/txt/release-10.6p2)). Afecta a `sshd` sobre musl (Alpine, OpenWrt, Buildroot, Yocto), sin PAM y con `PasswordAuthentication` activo, que es el valor por defecto. Hace falta una cuenta con `*` en el campo de contraseña de shadow (bloqueada: root en Alpine 3.16 o posterior, usuarios que solo entran con clave) y otra cuenta con un hash real `$5$` o `$6$`.

La cadena:

1. Desde 1980, `*` en el campo de contraseña significa "esta cuenta no acepta contraseña".
2. El estándar dice que `crypt()` devuelve `NULL` al fallar. musl (commit `b3c4cc12`, agosto de 2012) devuelve `"*"` al fallar.
3. musl limita la clave de sha512crypt a 256 bytes (commit `88bf5a8a`, 29 de agosto de 2012). Con una clave más larga, falla y devuelve `"*"`.
4. El parche de CVE-2016-6210 (enumerar usuarios midiendo tiempos) hace que `sshd`, si la cuenta no tiene un hash usable, tome el salt de **otra** cuenta (`pick_salt`) y calcule igual, para gastar el mismo tiempo.
5. Con una clave de 257 a 1024 caracteres, `crypt` falla y devuelve `"*"`. `strcmp("*", "*") == 0`. Entra.

Se corrigió en OpenSSH 10.6p2, publicado el 2026-11-05. El commit `4353fdc43ef646c43a8dda7025cc1a898caf1482` de openssh-portable compara contra un largo mínimo de hash (`MIN_PASSWORD_HASH_LEN`) en vez de confiar en el `"*"` de musl. La mitigación es `PasswordAuthentication no`. Hay reportes de explotación activa (Ars Technica, noviembre de 2026).

Cuatro errores de diseño, no uno:

- **Un error se codificó como un valor del dominio.** `"*"` parece un hash; es un fallo.
- **Un estado ("bloqueada") usaba el mismo valor** que el error.
- **Una comparación de strings no podía distinguirlos.** `strcmp` solo ve bytes.
- **El arreglo de tiempos usó material de otro principal** (el salt de otra cuenta).

Ignacio: "Ese tipo de estupideces no debemos permitir". Este documento baja eso a reglas de Copihue.

## 2. Estado actual de Copihue (verificado)

Las sondas viven en `build/s19/` (ignorado por git, no forma parte del repositorio). Se compilaron con el bootstrap construido con `gcc -O2 -Wall -Werror`.

### 2.1 ¿Se puede descartar un `Result` sin usarlo?

**Sí, sin error ni advertencia.** `check(5);` con `fn check(n: i64) -> Result<i64, i64>` compila a `-O0` y `-O2`, y también `look(0);` con un enum propio de tres variantes. `let r = check(0);` sin leer `r` también compila. La referencia lo dice: "A discarded `give();` allocates a temporary" ([REFERENCE.md](REFERENCE.md), Enums). En el código, la llamada que devuelve enum va a `gen_sret_call` sin mirar si es una sentencia suelta (`copihue.c:8497`, `gen_user_call`).

El precedente existe para otro caso: descartar una llamada que devuelve `own *T` **sí** es error (`an owning pointer must be moved into 'own *T'`, `copihue.c:8489`, con `g_stmt_expr` de `copihue.c:964`; `tests/errors/own_disc.lap`). La regla R3 reutiliza ese mismo punto.

### 2.2 ¿`str == str` compara largo y luego bytes con salida temprana?

**Sí.** [REFERENCE.md](REFERENCE.md), Strings: `a == b` compara el largo y después los bytes, solo entre nombres de `str` o `[]u8`. Antes del frame se reescribe como el `if` y el `for` que se escribiría a mano (`append_byte_loop`, `build_return_eq` y `build_local_eq`, `copihue.c:20089`–`20180`). El código que sale depende de la forma:

- `return a == b`: si los largos difieren, `ret` de inmediato; en el primer byte distinto, `ret` de inmediato. El tiempo depende del largo y de la posición de la primera diferencia.
- `let x = a == b`: si los largos difieren, salta al final. Si son iguales, recorre **todos** los bytes, pero cada byte distinto toma otra rama (`je` / `mov r14, 0`). No hay salida temprana en el recorrido, pero sí ramas que dependen del contenido.

Ninguna de las dos formas es de tiempo constante, ni pretende serlo. El segundo índice además lleva la comprobación de límites (`jae .Lslice_trap_N`), que depende solo de los largos. No hay `memcmp`.

### 2.3 ¿Hay una comparación en tiempo constante?

**No.** No hay builtin ni función de biblioteca con ese fin (`grep` de `ct_eq`, `memcmp` y "constant time" en `compiler/`: nada fuera de `memcmp` del propio C). `strcmp` del runtime (`__strcmp`, `copihue.c:20877`) sale en el primer byte distinto. Su comentario dice que devuelve -1, 0 o 1; el código devuelve la resta de los dos bytes.

### 2.4 ¿Un `*u8` o un `str` de retorno puede mezclar "hash", "bloqueado" y "falló"?

**Con `*u8`, sí, y compila hoy.** La sonda `t9_ptr_cmp.lap` escribe el error de SSHole tal cual: una función `-> *u8` que devuelve `"*"` cuando falla, una entrada bloqueada `"*"` y `if (strcmp(got, stored) == 0)`. Compila sin aviso. También compilan `got == stored` (compara direcciones) y `got == n` con `n: i64` (comparar un puntero con un entero no es un error de tipos: "Not checked: ... comparisons as a type error", [REFERENCE.md](REFERENCE.md), Type checking). Un `str` no se puede devolver (`a slice cannot be returned`), así que ese camino hoy no existe. **Desde 0.45.0 sí existe** (S1, [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md)): una función `-> str` puede devolver `"*"` igual que la de `*u8`, y `got == stored` entre dos `str` compara los bytes, así que `"*" == "*"` es 1. Lo que lo evita son los enums de abajo, no el tipo `str`.

**Con enums, no.** Los tipos que lo evitan ya existen:

```copihue
enum Shadow { Locked, Hash(*u8, i64) }
enum Crypt { Digest(*u8, i64), TooLong(i64), BadSetting }
```

`strcmp(c, entry)` con esos dos es `argument 1 of 'strcmp': expected *u8, found Crypt` y `an enum is not a scalar; match it`. `c == entry` es el mismo error dos veces (sonda `t18_sshole_enum.lap`). Un enum no se compara con `==`, ni con otro enum ni con el mismo (`t4_enum_eq.lap`, `t5_enum_same.lap`; `copihue.c:14069`, `gen_expr`).

Cuánto cuesta escribirlo hoy: la sonda `t12_today.lap` (verificación completa con `Shadow`, `Crypt` y `Auth`) compila a `-O0` y `-O2` en 45 líneas. Los costos concretos:

- `Result<T, E>` no sirve para el error de `crypt`: un campo de enum no puede ser otro enum, así que `Err` lleva un `i64` o un puntero ([DESIGN_ERRORS.md](DESIGN_ERRORS.md)). Con un enum propio (`Crypt`) se pierde `?`, que pide variantes `Ok` y `Err`.
- Un brazo de `match` produce un escalar. Para llegar a `Auth` hay que pasar por un `i64` y volver.
- Un campo de enum no puede ser `str`: el hash viaja como puntero y largo.
- `slice()` solo vale en un `let`, así que comparar los bytes pide una función auxiliar que arme los dos `[]u8`.

### 2.5 Centinelas que existen hoy

En el runtime y los builtins (lo que un programa recibe):

| Dónde | Qué devuelve al fallar | Por qué importa |
|---|---|---|
| `/` y `%` por cero | **0** (`test rbx, rbx` / `jnz`; `copihue.c:12775`, `emit_binop_rax_rbx`; [REFERENCE.md](REFERENCE.md), `div_raw`) | 0 es un cociente válido. Es el mismo patrón que SSHole: un error con forma de dato. `div_raw` y `rem_raw` son la forma explícita, que hace `#DE`. |
| `malloc(n)` | según el comentario, -1 (`copihue.c:9656`) | Ver el hallazgo de §2.7. |
| `open`, `read`, `write`, `close`, `syscall6` | el resultado crudo de Linux: `-errno` en el mismo `i64` que el descriptor o la cuenta | Error y dato comparten el canal. |
| `sched_setaffinity(cpu)` | -1 si `cpu >= 1024` (sin llamar al kernel), `-errno` si el kernel falla ([REFERENCE.md](REFERENCE.md), Hosted threads) | Dos fuentes de error en un mismo número. |
| `thread_spawn` | el id del hilo o un `-errno` | Igual. |
| `strcmp` | 0 si son iguales | `strcmp(a, b) == 0` es la línea de SSHole. |
| `compare_exchange` | el valor viejo, no un booleano | El llamador compara con `expected`. Documentado; no es un error, pero es fácil de leer mal. |
| `rdrand(&ok)`, `rdseed(&ok)` | valor 0 y `ok = 0` | Buen ejemplo: el estado va aparte del valor. Ignorar `ok` sigue siendo posible. |

En el propio compilador (C): `symtab_lookup` devuelve 0 como "no está" (`copihue.c:1247`; un desplazamiento 0 nunca es un local válido, por eso funciona); `typetab_field_offset` devuelve -1 (`copihue.c:833`); `type_layout` devuelve -1 (`copihue.c:660`); `arg_class` codifica cuatro resultados en `1, 0, -1, -2` (`copihue.c:7416`); el plegado de constantes devuelve -1 para "divide por cero" junto al valor en un puntero de salida (`copihue.c:1863`). El comentario de `type_layout` (`copihue.c:655`) muestra que el proyecto ya sacó una vez un valor por defecto silencioso ("guessing 8 would be the old silent wrong size"); `type_size` (`copihue.c:1253`) todavía devuelve 8 para un nombre que no conoce (no se rastreó si algún camino actual llega ahí con un nombre desconocido).

Tras un `diag_error` el generador emite `xor rax, rax` y sigue, para juntar más errores. Eso no es un centinela que llegue al programa: con un error no se escribe el archivo de salida y el compilador sale con 1.

### 2.6 Tipos nominales, newtypes y comparación

- **No hay alias ni newtype.** No existe `type X = ...` (`grep` en `copihue.c`: nada).
- **Dos enums distintos:** no se comparan (ni dos del mismo tipo: §2.4). Pasar un enum de otro tipo a un parámetro es `argument 1 of 'use_hash': expected Hash, found Locked` (`t14_enum_newtype.lap`). Un enum de una sola variante (`enum Hash { H(*u8) }`) ya funciona como newtype nominal: se pasa, se devuelve por el puntero oculto y se desarma con `match`.
- **Dos structs distintos:** asignar uno al otro es error (`cannot assign struct 'Locked' to struct 'Hash'`, `copihue.c:12005`; `t8_struct_assign.lap`). Pero:
  - **`h == k` compila**, sean del mismo tipo o no (`t6_struct_eq.lap`, `t7_struct_same.lap`). Compara las **direcciones** de los dos locales (`lea rax, [rbp-8]` / `lea rax, [rbp-16]` / `cmp`), no el contenido. Un struct usado como valor es su dirección (`copihue.c:14074`, `gen_expr`). **Corregido en 0.45.17** (R2, §3): `cannot compare structs with '=='; compare the fields (h.x == k.x && ...), or use a comparison function`.
  - **Pasar un `Locked` a un parámetro `h: Hash` compila** (`t13_newtype.lap`). `check_types` vuelve sin comparar nada cuando cualquiera de los dos lados es un struct (`copihue.c:6221`), así que tampoco se rechaza un `*u8` pasado a un parámetro struct. **Corregido en 0.45.2** (R2, §3): es `argument 1 of 'use_hash': expected Hash, found Locked; pass a Hash value`.
  - Por eso un struct de un campo **no** servía como newtype seguro. Desde 0.45.2 sí lo es como argumento, y desde 0.45.17 en todo lugar: no se compara con `==` ni se usa como número.

### 2.7 Hallazgos que no se esperaban

Ninguno se corrigió en el cambio que escribió este documento (solo documentación); lo que se corrigió después lo dice cada punto.

1. **`malloc` compara el resultado de `mmap` contra -1** (`copihue.c:9657`, y lo mismo en `emit_malloc_rax`, `copihue.c:9961`, que usa `vec_push`). La syscall cruda de Linux no devuelve -1: devuelve `-errno` (por ejemplo, -12 para `ENOMEM`). Con -12 el salto no se toma, se escribe el tamaño en la dirección -12 y el proceso cae por segmentación en vez de devolver el centinela o escribir `out of memory`. El mismo `vec_push` sí trata bien a `mremap` (`test rax, rax` / `js`, `copihue.c:10103`), así que los dos caminos no son coherentes. Leído en el código; no ejecutado.
2. **`==` entre structs compara direcciones** (§2.6). **Corregido en 0.45.17** (R2).
3. **Un struct de otro tipo pasa como argumento** (§2.6). **Corregido en 0.45.2** (R2).
4. **`return p` de un struct local devuelve la dirección de su slot en el frame** (`lea rax, [rbp-8]`, `leave`, `ret` en `t13_newtype.lap`). La referencia dice que el tipo de retorno struct "is parsed and is not checked" ([REFERENCE.md](REFERENCE.md), Declarations). `tests/test_struct_return.lap` usa esa forma: llama `make_point(10, 20)` y `make_point(99, 88)`, y su salida esperada (`tests/expected/tests/test_struct_return.out`) guarda `p1.x = 7`, `p1.y = 7`, `p2.x = 7`, `p2.y = 7`. Esa salida no corresponde al programa: el golden guardó lo que quedó en la memoria. Esto contradice [SELFHOST_S0.md](SELFHOST_S0.md) §3.3, que da ese archivo como prueba de que un struct "sí se devuelve por valor" (estilo de respaldo `struct Str`). No se ejecutó aquí.

   **Corregido en 0.45.0.** Ignacio lo confirmó ejecutando en Linux (`7`, `7`, `7`, `7` a `-O0` y a `-O2`). Un struct se devuelve con el puntero oculto del enum: el llamador pasa el destino en `rdi` y el callee copia los bytes ahí ([REFERENCE.md](REFERENCE.md), «Returning a struct»). El golden de `tests/test_struct_return.out` se reescribió a mano con 10, 20, 99 y 88. `return p` de un struct desde una función que no devuelve ese struct es error (`a struct is returned by value only from '-> P'`). `tests/sret/kernel.lap` corre los retornos en QEMU (`--flat`, `-O0` y `-O2`); con el compilador de 0.44.8, una versión recortada del mismo kernel imprime `FAIL01`.
5. **El compilador cae a veces, no siempre**, con un `let x: []u8 = slice(...)` y un `==` sobre ese local dentro de un brazo bloque de `match`. La caída depende de la corrida (cambia con el nombre del archivo de salida y de una vez a otra), lo que apunta a una lectura de memoria no inicializada o fuera de rango. En 20 compilaciones por caso:
   - `t11_seg_a.lap` (20 líneas, dos `slice()` y `got == want`): a `-O0`, 11 segfault (139) y 9 bien; a `-O2`, 20 bien.
   - `t11_seg_e.lap` (un solo `slice()` y `got == got`): a `-O0`, 6 SIGBUS (138) y 14 bien; a `-O2`, 20 bien.
   - `t10_today.lap` (una versión anterior de `t12_today.lap` que además pasa un literal a un parámetro `str`, cosa que el compilador rechaza en la línea 39): a `-O0`, 20 segfault; a `-O2`, 11 segfault y 9 veces el mensaje correcto `expected []u8, found *u8`. O sea, `-O2` tampoco está libre.
   - Sin `match` (`t11_seg_c.lap`, lo mismo en un `if`), sin `==` (`t11_seg_b.lap`) o con `==` sobre parámetros `str` (`t11_seg_d.lap`): 20 de 20 bien a ambos niveles.

   No se buscó la causa: no se corrió el bootstrap con AddressSanitizer. No se sabe si tiene relación con el segfault de `p->campo[i]` de [SELFHOST_S0.md](SELFHOST_S0.md) §3.4.
   El puntero al frame que sale por `return` (`return &t`, o `return q` con `q = &t`) quedó como hallazgo 24 de [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7. **La parte de `return`, cubierta en 0.45.5:** devolver una dirección del frame (`&` de un local o parámetro, de sus campos y elementos sin pasar por un puntero, `&P { ... }`, un arreglo local usado como valor), directa o por una variable que la recibe en cualquier punto de la función, es error de compilación ([REFERENCE.md](REFERENCE.md), «Returning a pointer into the frame»). El análisis es por función y sin flujo: rechaza `q = &t; q = &g; return q` (el mensaje lo dice; desde 0.45.19 sigue el orden de un bloque y lo acepta). **Cubierto en 0.45.17:** guardarla, directa o por una variable que la recibe, en un global, en una parte de uno o por un puntero que da un global o un parámetro (`gp = &t`, `gb.p = &t`, `out.next = q`, `*out = &t`, `out[i] = &t`), salvo en `main`, en `_start` y en una función que nunca retorna (su marco vive hasta que termina el programa). Medido con 0.45.16: compilaban 14 formas. **Cubierto en 0.45.18:** guardarla por un puntero local que viene de un parámetro o de un global (`let o = out; o.next = &t`, también `o2 = o`, `o = out.next`, `o = gn`, `o = &gp`); pasarla a una función que la guarda (en un global o por uno, o pasándola a otra que la guarda: `keep(&t)`), con un resumen por función calculado antes de generar y repetido hasta que ninguno crece; lo que devuelve una función que puede devolver su argumento (`return same(&t)`, `gp = same(&t)`); la aritmética (`q + k`, `q - k` con `k` entero), `&q[i]` y `&q.f` con `q` marcada, y `s.ptr` de un slice de un arreglo local (los demás usos de ese slice ya eran error). Medido con 0.45.17: de 39 formas compilaban 34. Rompe 0 programas (el `-S` de `tests/`, `examples/` y `bench/` no cambia). **Cubierto en 0.45.19:** una llamada a un método de un `impl` (la impl del tipo declarado del receptor, o todas las impl con ese nombre si el receptor no tiene tipo declarado ahí), a un genérico (el resumen de la plantilla vale por sus copias; cada copia tiene el suyo al nacer) y a una función que guarda un parámetro por otro (`link(out, &t)` con `out` parámetro o global del que llama, un puntero local que viene de uno, o `&g`; con dos direcciones del marco del que llama, `link(&a, &b)`, sigue siendo válido); también `q - k` con `let k: i64` (0.45.18 no lo veía). Medido con 0.45.18: compilaban 33 formas que guardan o devuelven la dirección así. Y el orden de un bloque: una variable tiene en un punto lo que le dio su última asignación antes, si es una sentencia de un bloque que contiene ese punto y no hay otra asignación de la variable entre medio; un global que recibe la dirección (o, en el resumen, el parámetro) y se vuelve a poner en el mismo bloque, sin una llamada, `return`, `break`, `continue`, salto ni otro uso de su valor entre medio, no la guarda. Medido con 0.45.18: 10 formas seguras eran error. **Cubierto en 0.45.20:** un guardado que puede caer en el marco (por un puntero local, por un global, una dirección del marco dada a una función que guarda por ese parámetro, un atómico sobre `&q`) cuenta como asignación de cada local con su dirección tomada que puede tener un puntero (`let pq: **i64 = &q; *pq = &t; gp = q;`, hallazgo 89 de [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7; de 27 formas compilaban 26); un guardado atómico (`atomic_store_*`, `swap`, `compare_exchange`) es un guardado `*p = v` (3 formas en un global o por un parámetro compilaban); una dirección del marco pasada a un puntero a función es error salvo en `main`, `_start` o una función que nunca retorna, y el parámetro pasado a una llamada indirecta queda guardado en el resumen (9 formas compilaban); el receptor `let k = e` sin tipo toma el tipo que el compilador liga (entero `i64`, puntero su tipo), y con él `q - k` con `let k = 8;` es un desplazamiento. Rompe 0 programas. **Cubierto en 0.45.21:** lo guardado en un elemento o un campo de un arreglo o struct local, también por un puntero a él, por una función y por un literal, y leído de vuelta (`a[0] = &t; gp = a[0];`, hallazgo 94; 21 formas y 5 por un campo entero compilaban), con los campos enteros aparte; un valor leído a un paso por un puntero local (`gp = *pq`); un guardado por un puntero que está en una parte de un local (`h.next = out; h.next.p = &t;`, hallazgo 95; 4 formas); un entero con su dirección tomada que recibe `&t as i64` por un puntero que se sigue; `&q.a[i]` y `&q.inner.f` bajo un puntero de tipo conocido (3 formas); y cada guardado por puntero va solo a los locales a los que ese puntero puede apuntar (de 8 formas seguras, 7 eran error). Rompe 0 programas (§2.20). **Cubierto en 0.45.22:** lo que una función devuelve que leyó por su parámetro, a uno o más pasos, con los campos enteros aparte (`fn first(pp: **i64) -> *i64 { return *pp; }`, `return b.p`, `return n.next.p`; también por otra función, un genérico, un método y las cargas atómicas; 26 formas compilaban), una llamada que puede devolver cualquiera de dos argumentos (0.45.21 seguía solo el primero), una lectura por un puntero cuyo origen no se sigue (puede leer cualquier local con su dirección tomada), una lectura de más de un paso (`gp = **ppq`, `gp = pa.next.p`, `&q.p.a[1]`; 8 formas compilaban) y un guardado por un puntero que da una llamada (`link(next(out), &t)`, `*next(out) = &t`; 6 formas compilaban). Rompe 0 programas (§2.21). **No cubierto (sigue compilando):** `q - k` con `k` cuyo tipo no se sigue (ni entero declarado, ni `let` sin tipo de un entero, ni de un parámetro de tipo); un valor leído por `&P { ... }`; una función que guarda en un global, o por otro parámetro, lo que lee por un parámetro (`fn leak(pp: **i64) { gp = *pp; }`); un campo del struct que una llamada devuelve por valor (`gp = idb(s).p`); un entero que recibe `&t as i64` por un puntero cuyo origen no se sigue, y lo que escribe un `asm`; `main` llamado desde otra función; otro hilo o un manejador de interrupción que lee un global entre la dirección y su borrado. **Rechazado aunque es seguro:** una llamada a un método cuyo receptor no tiene tipo declarado y cuyo inicializador no se sigue, si alguna impl con ese nombre (no la que corre) guarda el parámetro; lo que el orden no alcanza (una rama, un bucle, una variable cuya dirección se toma o que cambia por una parte o por un puntero, una función con `label`, bloques a más de 32 niveles, una variable con más de 256 asignaciones); un global que se borra después de una llamada; las otras partes de un arreglo o struct local que tiene una dirección del marco en una de ellas, salvo sus campos enteros (`a[0] = &t; a[1] = &g; gp = a[1];`, también después de `a[0] = &g`); un local con su dirección tomada cuando un guardado por un puntero cuyo origen no se sigue escribe una dirección del marco; un valor leído por un puntero cuyo origen no se sigue cuando algún local con su dirección tomada tiene una dirección del marco; una dirección del marco pasada a un puntero a función cuyas funciones no la guardan. No es una regla de este documento (no hay R para la vida de los punteros); queda anotado aquí porque es memoria del frame leída después de muerta.
6. **Un límite interno sin su propio error:** la bajada de `==` sobre `str` registra hasta 128 nombres por función (`copihue.c:20269`). Con 130 locales `str`, comparar el 130.° da `a slice is not a scalar; read .ptr or .len` (`t17_many_str.lap`), que no dice cuál es el límite. Es un error, no un fallo silencioso, pero el mensaje engaña (ver R5).

Comprobado y descartado: con 13 comparaciones de `str` en una sola sentencia (tope de 24 sentencias izadas, `copihue.c:20202`) la sentencia se vuelve a procesar y las 13 quedan bajadas (13 trampas de índice en `t16_many_cmp.lap`). No es un hallazgo.

### 2.8 La trampa de límites de un kernel (0.45.9)

Un chequeo de límites que falla en un kernel compilado con `--checked` (`--freestanding`, `--flat`, `--boot`, `--pe-efi`) ejecuta `ud2`: el CPU levanta #UD (vector 6) con el RIP guardado en ese `ud2`, uno por chequeo, y el kernel decide qué hacer en su manejador del vector 6 (sin manejador: triple falta y reinicio). Hasta 0.45.8 era la salida de Linux (`write` del texto y `exit`, dos `syscall`), que en un kernel no existe: con `EFER.SCE` apagado levantaba #UD en el `syscall`, y con `SCE` encendido saltaba a `IA32_LSTAR`, es decir, el código del kernel recibía una "llamada al sistema" que nadie hizo, con `rax = 1`, `rdi = 2` y `rsi` apuntando al texto. Ahora el acceso fuera de rango nunca sigue y nunca entra en otro código. Los programas hosted no cambian. Detalle y manejador de ejemplo: [REFERENCE.md](REFERENCE.md), Bounds traps in a kernel; prueba en QEMU: `tests/memfix/kernel_ud.lap`.

### 2.9 El tipo escrito se respeta o es error (0.45.10)

Un tipo escrito en el programa es el tipo que el compilador usa, o la compilación falla con un mensaje que dice cómo escribirlo; nunca otro tipo en silencio. Hasta 0.45.9 había cuatro formas en que no era así, todas de arreglos ([DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7, punto 49): un arreglo de arreglos `[[i64; 3]; 2]` era `[i64; 2]` (16 bytes: el largo interior se perdía, un global se comprobaba contra 2 y no contra 6, un campo tenía 3 elementos y no 6); `*[i64; 3]` era un puntero sin largo cuyo `p[2]` leía un byte; `x as [u8; 4]` era `x as u8`; y `fn g() -> [i64; 3]` devolvía un entero en `rax`. Las cuatro son error de compilación en la línea y columna del tipo, con las dos reescrituras que funcionan (un arreglo plano `n[i * 3 + j]` o un arreglo de structs `n[i].c[j]`; un struct con el arreglo como campo o un puntero de salida para el retorno), en todo lugar donde se escribe un tipo (local, global, campo, cast, puntero, slice, `vec`, argumento de tipo, campo de enum, retorno de `fn`, de `extern fn` y de método de trait). No es una regla nueva de este documento sino la condición para que R2 tenga sentido: si el tipo escrito no es el que se usa, comparar tipos no protege. Detalle: [REFERENCE.md](REFERENCE.md), Arrays of arrays; pruebas: `tests/errors/memfix_arr2_*.lap`, `memfix_arr_ptr.lap`, `memfix_arr_cast.lap`, `memfix_ret_arr_*.lap`, y en QEMU `tests/memfix/kernel_arr2.lap`.

### 2.10 Un valor constante se calcula de una sola forma (0.45.11)

El valor de una `const`, el largo de un arreglo y el inicializador de un global los calcula una sola función del compilador (`const_eval`), con la misma aritmética que el plegado de `-O1` (`const_binop`). Hasta 0.45.10 eran dos evaluadores que aceptaban cosas distintas: un global tomaba `300 as u8` y `sizeof(P)`, una `const` no ([DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7, punto 56). No había un valor falso, pero dos implementaciones del mismo cálculo son dos lugares donde uno puede divergir sin que nadie lo note. Un cast constante a un entero corta el valor al ancho del tipo y extiende el signo de uno con signo, igual que el cast en ejecución (`300 as u8` es 44, `200 as i8` es -56, `3000000000 as i32` es -1294967296): el número que se pliega es el que el programa calcularía. `tests/memfix/kernel_const_size.lap` lo compara en QEMU contra el mismo cast hecho en ejecución y contra un global con la misma expresión; `tests/lang/const_global_eq.lap` compara 32 expresiones entre `const` y global en el `-S`. `sizeof` y `offsetof` en una constante leen la misma tabla de tipos que el resto del compilador; un tamaño que todavía no se puede calcular es un error que lo dice, y un ciclo a través de un tipo (`N -> sizeof(P) -> N`) es un error, nunca un 0. El truncamiento es silencioso (`300 as u8` es 44 sin aviso): es lo que pide el `as`, como en ejecución; la regla de un literal en un `let` (`let b: u8 = 300` es error) no cambia.

Además, un error por causa (0.45.11, punto 55): una declaración cuyo tipo se rechaza da un error y sus usos no agregan otros que nacen de él; un error propio de un uso (un nombre no declarado) sí sale. Menos ruido no esconde nada: la compilación sigue fallando por la declaración.

### 2.11 Un tamaño constante no depende del orden (0.45.12)

El tamaño de una struct que usa una expresión constante (`sizeof`, `offsetof` en una `const`, un largo o un global) se calcula de una sola forma y en cualquier orden: la struct se lee donde está declarada, más abajo o en otro archivo de la orden, cuando una constante la necesita, y se mide con el mismo código que mide todas las demás (`type_measure`, `add_one_struct`, `type_layout`); los tipos que sus campos tienen por valor se miden antes, sea cual sea el orden del archivo. Un genérico (`Box2<i64>`) se instancia en ese momento con la misma maquinaria. Hasta 0.45.11 el orden decidía: una struct de más abajo en un largo era error, y en un campo por valor (`struct A { b: B }` con `B` más abajo) también ([DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7, puntos 60, 62 y 64). Un tamaño que depende de sí mismo, directo o a través de otras structs, de una instancia genérica o de una `const`, es un error con el camino entero (`A -> sizeof(B) -> B -> sizeof(A) -> A`), detectado en una sola pila para las tres cosas; nunca un 0, nunca un cuelgue, y lo que está en el camino no repite el error. Lo que no puede medirse donde se pide (un genérico con cota de trait en un largo) es un error que dice por qué y cómo escribirlo, no un valor supuesto. En el mismo trabajo apareció y se cerró una corrupción silenciosa: `struct Node { v: i64, next: Node, }` compilaba con `sizeof(Node)` de 16, porque una struct a medio medir ya contaba como medida; ahora `type_layout` solo da el tamaño de una struct terminada (punto 63). Pruebas: `tests/lang/size_order.lap`, `size_nested.lap`, `size_generic.lap`, `tests/errors/memfix_size_*.lap`, `memfix_struct_self_value.lap`, y en QEMU `tests/memfix/kernel_size_order.lap`, que llena cada arreglo hasta su último byte y comprueba que lo declarado después sigue intacto. Desde 0.45.13 el genérico con cota de trait también se mide donde se pide (los `impl` se registran antes de leer el programa); un tipo que no cumple la cota es el mismo error de siempre, una vez.

### 2.12 El ancho de la aritmética lo decide el destino, en todo lugar donde hay uno (0.45.13)

Una aritmética de operandos angostos (`u8 + u8`, `i32 * i32`) se calcula al ancho de su destino cuando el destino es más ancho, con una sola función (`widen_arith`): un store (desde 0.42.5 y 0.44.4), un argumento de una llamada (el tipo del parámetro) y un `return` (el tipo de retorno). Hasta 0.45.12 el argumento y el `return` cortaban la suma al ancho de los operandos sin aviso: `show(buf[0] + buf[15])` y `return a + b` daban 254 en lugar de 510 ([DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7, punto 68). Donde no hay destino, en una comparación, hay una regla y un error: un lado aritmético angosto se calcula a 64 bits si el otro lado es más ancho o un literal que no cabe en su tipo (`buf[0] + buf[15] == 510` es verdadero); si el otro lado es igual de angosto, o un literal que cabe, y la aritmética puede salirse del rango de su tipo, el compilador no elige: es error y muestra las dos formas de escribirlo, `((x + one) as u8) == 0` para el valor envuelto y `x as i64 + one == 0` para el exacto. Ningún resultado cambia en silencio entre esas dos lecturas; el envoltorio sigue existiendo, pero se pide con `as`. Un llamado indirecto (sin tipos de parámetro) conserva el ancho de los operandos.

En el mismo trabajo apareció un valor falso que la regla vieja tapaba: un elemento de un arreglo de `i8`, `i16` o `i32` (local, global, por puntero, slice) se leía sin extender el signo, aunque REFERENCE dice que una carga angosta con signo lo extiende; `l8[0] == -1` era falso y `let s: i64 = h[0] + h[1]` con `[-1, 2]` daba 65537 (punto 69). Ahora se lee con su signo. Quedaba documentado y abierto que `*p` de un puntero no volátil leía 8 bytes (puntos 70 y 72; cerrado en 0.45.14, §2.13). Pruebas: `tests/lang/width_call.lap`, `tests/errors/memfix_width_cmp_*.lap`, y en QEMU `tests/memfix/kernel_width.lap` (sumas que pasan el ancho de sus operandos en argumentos, métodos, retornos y comparaciones) y `tests/memfix/kernel_signed_load.lap` (cada clase de elemento con signo).

### 2.13 Una lectura por puntero lee solo su objeto, al ancho y signo de su tipo (0.45.14)

Hasta 0.45.13 `*p` de un puntero no volátil era una carga de 8 bytes cualquiera fuera el tipo apuntado. Eso daba dos problemas. Un valor falso: con `l8: [i8; 4] = [-1, 5, 7, 9]` y `p8: *i8 = &l8[0]`, `*p8 == -1` era falso, `print_int(*p8)` imprimía 151455231 y `fn deref8(p: *i8) -> i8 { return *p; }` devolvía los 8 bytes; solo una suma con un destino más ancho cortaba `*p` a su tipo (puntos 70 y 72). Y una lectura fuera del objeto: leer 8 bytes de un objeto de 1, 2 o 4 bytes lee memoria que no es suya, que puede pasar el final de un búfer o de una página (en un kernel, el último byte de una página mapeada seguida de una sin mapear daba un fallo de página). Ahora `*p` usa la misma carga que un elemento (`emit_sized_load_mark`, por `deref_width` y `gen_deref_load`): el ancho exacto del tipo apuntado y su signo (`movsx`/`movsxd` si es con signo, `movzx`/`mov eax` si no), sea el puntero un nombre, `p + k`, una llamada, un cast o `**pp`, volátil o no; un cast con signo a una dirección absoluta también extiende el signo (antes se extendía con ceros). Se quitó el corte especial de `widen_arith` para `*p`: hay una sola forma de leerlo. Un puntero, un `i64`/`u64`, una struct y una dirección sin tipo de puntero siguen leyendo 8 bytes. Pruebas: `tests/lang/deref_width.lap` y en QEMU `tests/memfix/kernel_deref_width.lap`, que también lee el byte en 0x1FFFFF, el último de la página de 2 MiB del kernel (con 0.45.13 esa lectura falla de página y COM1 no dice nada).

### 2.14 Un elemento de un arreglo global ocupa su tamaño; `&p` es una dirección (0.45.15)

Hasta 0.45.14 un arreglo global de punteros (`[*i64; N]`, `[*u8; N]`, `[*P; N]`) guardaba y leía un byte por elemento, con paso de un byte, aunque `.bss` reservaba 8 por elemento: `ptrs[1] = &y` escribía el byte bajo de `&y` sobre el byte 1 de `ptrs[0]`, sin aviso, y `*ptrs[1]` leía una dirección de 0 a 255 (punto 75; en QEMU, FAIL01). Un `[bool; N]` global usaba también un byte por elemento dentro de los 8. La causa era que cada camino (carga, store, `&g[i]`, las formas de `-O2`) tenía su propia lista de tipos con 1 byte por omisión. Ahora una sola función (`elem_layout`) da el tamaño de un elemento de todo arreglo (local, global, campo) y el paso de todo `p[i]`, y `.data`/`.bss` reservan con ella; `--checked` compara con el número de elementos. `&p` de un puntero era el puntero mismo (`*T`, no `**T`): `**pp` leía el objeto como si fuera una dirección (punto 74). Ahora `&x` es la dirección de `x` para todo tipo, y donde un programa usaba `&p` para obtener el puntero el compilador lo rechaza y dice que se escribe `p`, en lugar de cambiar el valor en silencio. Un nombre que nasm toma por palabra propia (`at`, `byte`, `rel`, `gs`) se escribe `$at` en el ensamblado (punto 76): el símbolo es el mismo, y ya no hay un ensamblador que lo rechace y otro que lo tome. Pruebas: `tests/lang/global_ptr_array.lap`, `tests/lang/addr_of_ptr.lap`, `tests/lang/nasm_names.lap`, `tests/errors/memfix_addr_of_ptr*.lap` y en QEMU `tests/memfix/kernel_ptr_array.lap` (con y sin `--checked`) y `kernel_ptr_array_bound.lap` (`--checked` atrapa `ptrs[3]`).

### 2.15 Un archivo de trabajo por compilación; un campo arreglo no se lee como un valor; un inicializador que no cabe es error (0.45.16)

Hasta 0.45.15 el camino de nasm (`--nasm`, la caída a nasm, `--flat`, `--boot`, `--elf`, AXE, `--pe-efi`) escribía `output.asm`, `output.o` y los mapas de una imagen plana con nombres fijos en el directorio actual: dos compilaciones a la vez en un directorio (un `make -j`, el CI) se pisaban, y una podía terminar con código 0 y el objeto o la imagen de otro programa (punto 78; 8 a la vez, ninguna de 160 salió bien). Ahora cada compilación tiene su directorio (`mkdtemp`, junto a la salida), que se borra al terminar también con error, y la salida se publica con `rename`; los bytes de objetos e imágenes no cambian. Un campo `[T; N]` usado entero (`h.ps`, `h.arr`) se leía como la dirección del arreglo con el tipo de un elemento y se asignaba escribiendo el elemento 0, sin aviso (punto 26): ahora es un error que dice que se escribe `h.ps[0]` o `&h.ps[0]`, y `h.ps[i]` tiene el tipo del elemento (punto 77). Un literal de arreglo global con más valores que `N` reservaba más de lo declarado, un texto que no cabía con su 0 también, un local descartaba un texto, y `let a: [i64; 2] = 5` en un local evaluaba el valor y lo descartaba (puntos 35 y 39): una sola función valida el inicializador de un arreglo local o global, y lo que no cabe o no es un literal es error. Pruebas: `tests/run_tests.sh` (8 compilaciones a la vez), `tests/lang/field_ptr_array.lap`, `tests/lang/arr_init_text.lap`, `tests/memfix/kernel_field_ptr_array.lap` en QEMU, `tests/errors/memfix_field_whole*.lap` y `memfix_arr_init_*.lap`.

### 2.16 Un struct no es un número; un Result no se descarta en silencio; una función no se llama como un builtin (0.45.17)

Hasta 0.45.16 un struct usado donde va un número era su dirección (un global struct, sus primeros 8 bytes): `let x: i64 = p`, `p + 1`, `if (p)`, `print_int(p)`, `take(p)` con un parámetro `i64`, y `p == q` comparaba direcciones (dos locales con los mismos campos nunca eran iguales). Medido: 27 de 29 formas compilaban. Ahora una sola función (`refuse_struct_scalar`), con la misma prueba de "esto es un P" que la copia y el argumento, recorre cada sentencia antes de generarla y lo rechaza donde un struct no es un valor; los lugares donde sí lo es (argumento, destino struct, `return`, `&p`, `p.f`) conservan sus propios mensajes. Con eso R2 queda completa. De R3 se implementa lo que el documento fija sin elegir entre (a) y (b): una llamada suelta que descarta un enum con `Ok(T)` y `Err(E)` es error, y `let _ = f();` es el descarte explícito (no declara nombre, se puede repetir). También, fuera de R1–R6: una función del programa con el nombre de un builtin (`fn read`) no se llamaba nunca, el builtin tomaba la llamada y con otra aridad no emitía nada (hallazgo 79 de [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7); ahora es error al declararla. El resto de un arreglo local con menos valores que `N` es 0, como el de un global (hallazgo 82), y el escape de un puntero al marco por un global o un parámetro es error (§2.7, punto 5; hallazgo 24). Ningún programa del repositorio dependía de lo que cambió: el `-S` de los 516 programas de `tests/`, `examples/` y `bench/` es igual en los 7 modos salvo `tests/lang/arr_init_text.lap` (el 0 del resto). Pruebas: `tests/errors/memfix_struct_scalar.lap`, `memfix_struct_eq.lap`, `memfix_result_discard.lap`, `memfix_builtin_name*.lap`, `memfix_frame_store*.lap`, `tests/lang/struct_value_ok.lap`, `let_discard.lap`, `frame_store_ok.lap`, `arr_init_rest.lap`, y en QEMU `tests/memfix/kernel_value_rules.lap` y `kernel_arr_rest.lap`.

### 2.17 Una sentencia-expresión se evalúa; el puntero al marco no sale por un puntero local, una llamada ni la aritmética (0.45.18)

Hasta 0.45.17 una sentencia que era una expresión distinta de una llamada o una asignación no generaba nada: `bump(&x) + 1;`, `-f();`, `f() == 1;`, `a[f()];`, `*f();`, `f() as u8;`, `f().x;` no hacían ninguna llamada, a `-O0` ni a `-O2` (de 28 formas medidas, las 18 con una llamada dentro). Es un valor equivocado sin aviso (hallazgo 84 de [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7). Este documento no hace error un valor descartado salvo el `Result` (R3), así que la regla es evaluar: la sentencia se genera como `let _ = e;`, cada operando en orden. Lo que estaba mal en esas sentencias, y no se veía porque no se generaban, ahora se informa (`nope + 1;` con `nope` sin declarar compilaba). El escape de un puntero al marco (§2.7, punto 5; hallazgo 24) sigue ahora también un puntero local que viene de un parámetro o de un global, una llamada a una función que guarda o devuelve su argumento (un resumen por función) y la aritmética; lo que queda fuera está en ese punto. Ningún programa del repositorio dependía de lo que cambió: el `-S` de `tests/`, `examples/` y `bench/` es igual en los 7 modos. Pruebas: `tests/errors/memfix_expr_stmt.lap`, `memfix_frame_local.lap`, `memfix_frame_call.lap`, `memfix_frame_arith.lap`, `tests/lang/expr_stmt.lap`, `frame_escape_ok.lap`, y en QEMU `tests/memfix/kernel_expr_stmt.lap` y `kernel_frame_calls_ok.lap`.

### 2.18 El puntero al marco no sale por un método, un genérico ni otro parámetro; el análisis sigue el orden de un bloque (0.45.19)

Hasta 0.45.18 el resumen de escape no cubría un método de un `impl` (se resuelve al generar, después del análisis), un genérico (la copia nace al generar, sin resumen) ni una función que guarda un parámetro a través de otro: `k.keep(&t)`, `keepg(2, &t)` y `link(out, &t)` compilaban y dejaban `&t` en un global o en la memoria del que llama (hallazgo 88 de [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7; 33 formas medidas). Ahora el análisis elige la impl como la elegirá la generación (por el tipo declarado del receptor; sin él, todas las impl con ese nombre, que es conservador), usa el resumen de la plantilla de un genérico (cada copia calcula el suyo al nacer) y lleva por función qué parámetro guarda a través de cuál (`stores`); la llamada es error cuando el argumento por el que se guarda sale del marco del que llama. Además el análisis sigue el orden de un bloque (hallazgo 87): una variable tiene lo de su última asignación antes del punto en el mismo bloque, y un global que se vuelve a poner antes de que algo pueda leerlo no guarda la dirección; donde el orden no se sigue (un bucle, una rama) se toma, como antes, lo de cualquier asignación, y el mensaje lo dice. Sigue sin ser una regla de este documento; lo que queda fuera está en §2.7, punto 5. Ningún programa del repositorio dependía de lo que cambió: el `-S` de `tests/`, `examples/` y `bench/` no cambia por esto en ningún modo (cambia, en un byte de `.data`, por el texto del trap de límites, hallazgo 15). Pruebas: `tests/errors/memfix_frame_method.lap`, `memfix_frame_generic.lap`, `memfix_frame_through.lap`, `memfix_frame_order.lap`, `tests/lang/frame_method_ok.lap`, `frame_order_ok.lap`, y en QEMU `tests/memfix/kernel_frame_method_ok.lap` y `kernel_frame_order_ok.lap`.

### 2.19 Un guardado por un puntero a un local, una llamada por un puntero a función y el receptor sin tipo (0.45.20)

Hasta 0.45.19 `let pq: **i64 = &q; *pq = &t; gp = q;` compilaba: `q` cambiaba por memoria y el análisis no lo veía (hallazgo 89). Ahora todo guardado que puede caer en el marco (por un puntero local, por un global, que puede apuntar al marco hasta que se vuelve a poner, por una dirección del marco dada a una función que guarda por ese parámetro, y los atómicos que guardan por su primer argumento) va a una variable "memoria" del recorrido, que cada local con su dirección tomada que puede tener un puntero recibe como una asignación más (may: su orden no se sigue). Un entero o un struct con su dirección tomada no la recibe: un entero solo tendría un puntero por un cast, y los campos y elementos no se siguen; así no se rechaza `return t` de un `i64` cuya dirección se tomó. Un atómico que guarda `&t` en un global o por un parámetro es error como `gp = &t`.

Una llamada por un puntero a función no tiene resumen. Se eligió una regla conservadora en vez de un resumen: cada argumento sale del marco, salvo en `main`, `_start` o una función que nunca retorna (su marco dura lo que el programa). El conjunto de funciones cuya dirección toma el programa no basta, porque un puntero puede venir del firmware (UEFI) o de un entero. El mensaje pide llamar a la función por su nombre, cuyo resumen sí se lee. Rechaza lo seguro cuando la función solo lee lo que recibe (un comparador con dos locales); ningún programa del repositorio lo hace fuera de `main`.

El receptor de `k.keep(&t)` con `let k = e` sin tipo se comparaba con todas las impl de ese nombre. Ahora su tipo sale del inicializador como lo liga el compilador (un entero es `i64`, un puntero conserva su tipo), con los nombres que el `let` veía; lo que no se sigue (aritmética, campo, elemento, enum) se compara con todas, como antes. El mismo tipo hace de `let k = 8;` un desplazamiento en `q - k` (resto del hallazgo 24).

Sigue sin ser una regla de este documento. Ningún programa del repositorio cambió: el `-S` de `tests/`, `examples/` y `bench/` es el mismo en los 7 modos, y ningún `.err` existente cambia. Pruebas: `tests/errors/memfix_frame_written.lap`, `memfix_frame_indirect.lap`, `memfix_frame_receiver.lap`, `memfix_frame_offset.lap`, `tests/lang/frame_written_ok.lap`, `frame_indirect_ok.lap`, `frame_receiver_ok.lap`, y en QEMU `tests/memfix/kernel_frame_written_ok.lap`, `kernel_frame_indirect_ok.lap` y `kernel_frame_receiver_ok.lap`.

### 2.20 Lo guardado en un elemento o un campo del marco; a dónde puede apuntar cada puntero (0.45.21)

Hasta 0.45.20 `let a: [*i64; 2]; a[0] = &t; gp = a[0];` compilaba, igual `s.p = &t; gp = s.p;` con un struct local (hallazgo 94): el análisis no seguía lo guardado en el almacenamiento del propio marco. Medido con 0.45.20: 21 formas compilaban (elemento, índice variable, campo, arreglo de structs, campo arreglo, copia, llamada que lo guarda, por un parámetro, por un puntero al arreglo o al struct, una función que guarda por `&a[0]`, un literal, el struct entero copiado o guardado, una lectura por puntero, un bucle), y 5 más por un campo entero. Ahora un arreglo o struct local es un valor «may» que tiene lo que le dio cualquier guardado en una de sus partes, y leer una parte, copiarlo entero, devolverlo o pasarlo por valor da eso. Los campos enteros de un struct van aparte (un segundo valor), para que leer `s.v` no traiga el `&t` de `s.p`; sin eso dos programas de la suite (`frame_escape_ok.lap`, `kernel_frame_calls_ok.lap`) se rechazaban. El resumen de una función dice además por qué parámetro guarda donde puede haber un campo entero (`stores_ints`), para que `link(&a, &b)` vaya solo a los punteros de `a`. Un guardado por un puntero que está en una parte de un local (`h.next = out; h.next.p = &t;`) es un guardado por ese puntero, y el local viene de donde viene él (hallazgo 95: 4 formas compilaban).

El reparto del 89 era de más: todo guardado por puntero iba a cada local con su dirección tomada. Ahora cada puntero lleva el conjunto de locales a los que puede apuntar (los de las direcciones del marco que recibe, por copias, llamadas que devuelven su argumento y punteros leídos a un paso por otro), y un guardado va solo a esos, sean punteros, enteros (`*pn = &t as i64` con `pn = &n`: `n` tiene `&t`), arreglos o structs; un puntero cuyo origen no se sigue (una llamada que no devuelve su argumento, una lectura a dos pasos, un global, `&P { ... }`) sigue yendo a todos. Se resuelve a punto fijo: los guardados y las lecturas dan destinos nuevos a otros punteros. Medido con 0.45.20: de 8 formas seguras, 7 eran error; ahora compilan, y las 2 donde el puntero sí puede apuntar al local que sale siguen siendo error. También `&q.a[i]` y `&q.inner.f` bajo un puntero `q` de tipo conocido vienen de `q` (3 formas compilaban).

El mensaje de una función que guarda su parámetro solo porque lo pasa a un puntero a función lo dice (`which passes its parameter 'p' to a function pointer, ...`; `keeps_indirect` en el resumen). Sigue sin ser una regla de este documento. Ningún programa de `tests/`, `examples/` y `bench/` cambia su `-S` en los 7 modos, y de los `.err` existentes solo cambia el de `memfix_frame_indirect.lap` (ese mensaje); `tests/errors/memfix_addr_of_ptr.lap` (ya erróneo) ganaba un segundo error verdadero (`return *q as i32` con `q = &p` devuelve `&x` como entero), que además nombraba `_start` en `--flat`, y ahora devuelve 0. Costo: una función con 5000 punteros con su dirección tomada, cada uno escrito por puntero, compila en 10,9 s (8,0 s con 0.45.20); una con 5000 structs locales leídos directo y por puntero, en 5,1 s (3,6 s). Pruebas: `tests/errors/memfix_frame_part.lap`, `memfix_frame_into.lap`, `tests/lang/frame_targets_ok.lap`, y en QEMU `tests/memfix/kernel_frame_targets_ok.lap`.

### 2.21 Lo que una función devuelve que leyó por su parámetro; lecturas de más de un paso (0.45.22)

Hasta 0.45.21 el resumen de una función decía qué parámetro puede devolver (`gives`), no lo que lee por él: `fn first(pp: **i64) -> *i64 { return *pp; }` y `gp = first(&q)` con `q = &t` compilaban. Ahora el resumen dice también qué devuelve que leyó por cada parámetro (`gives_read`), en cuatro clases: a un paso o a más, y si el último paso lee un campo entero (que va aparte, como en §2.20). Una llamada lee eso por su argumento: a un paso, como `*pq`; a más, por una variable sin nombre que recibe todo lo que alcanza a uno o más pasos (se lee a sí misma) y de la que se lee el último paso. Las cargas atómicas que devuelven lo que había en su puntero leen a un paso por el primer argumento. Una llamada que puede devolver más de un argumento da lo de todos (0.45.21 tomaba el primero que encontraba: `return either(pg, &t)` compilaba). Una lectura por un puntero cuyo origen no se sigue da lo que tiene cualquier local con su dirección tomada (simétrico al guardado por un puntero así, que va a todos). Medido con 0.45.21: 26 formas compilaban; 12 seguras compilan con las dos.

Una lectura de más de un paso (`**ppq`, `ppq[0][0]`, `pa.next.p`) se sigue paso a paso: cada paso es una variable sin nombre que lee lo guardado donde puede apuntar la del paso anterior. Un campo puntero a struct da el tipo del paso siguiente, así que sus campos enteros también van aparte. `&q.p.a[1]` viene de lo que tiene `q.p`. Medido con 0.45.21: 8 formas compilaban.

Un guardado por un puntero que da una llamada (`set(next(out), &t)`, `*next(out) = &t`) va a donde apunta cada argumento que la llamada puede devolver, o, si devuelve lo que lee por un argumento, a donde va un guardado por ese argumento. Medido con 0.45.21: 6 formas compilaban.

Sigue sin ser una regla de este documento. Ningún programa de `tests/`, `examples/` y `bench/` cambia su `-S` en los 7 modos; de los `.err` existentes solo cambia `ptr_as_int.err`, porque el consejo de `return` en `main` y `_start` ya no ofrece un puntero del que llama (no lo hay; en `--flat` nombraba `_start`, hallazgo 96). Costo: la función de 5000 punteros con su dirección tomada y un método que devuelve `a + *p` compila en 18,3 s (10,3 s con 0.45.21: el resumen de ese método ahora dice que devuelve lo que lee, y los resúmenes dan una vuelta más); la de 5000 structs, en 5,5 s (5,4 s). Pruebas: `tests/errors/memfix_frame_read.lap`, `memfix_frame_chain.lap`, `memfix_frame_through_call.lap`, `memfix_frame_entry.lap`, `tests/lang/frame_reads_ok.lap`, y en QEMU `tests/memfix/kernel_frame_reads_ok.lap`.

## 3. Reglas propuestas

Los dos niveles son los de [DESIGN_TWO_LEVELS.md](DESIGN_TWO_LEVELS.md): **fácil** es lo que el programador obtiene sin escribir nada; **explícito** es cómo se sale de la regla, o cómo pide más control, de forma visible en el código.

Recuento usado abajo: una copia instrumentada del bootstrap, solo en `build/s19/instr/` (no en `compiler/`), escribió una marca por cada llamada a función que devuelve enum usada como sentencia, y por cada struct local usado como valor. Se pasaron los 571 `.lap` de `tests/` y `examples/` con `-S -O0`. Resultado: **0** descartes de enum y **0** comparaciones entre structs (las 6 marcas fueron arreglos de structs que decaen a puntero, la prueba de error `tests/errors/generic_op.lap` y el retorno de struct de `tests/test_struct_return.lap`). Un `grep` de llamadas sueltas a cada función `-> Result` del corpus da lo mismo.

### R1. Un error no es un valor del dominio

**Propuesta.** Una función que puede fallar devuelve un enum con una variante de error (`Result` o uno propio). Nunca un `-1`, un `0`, un `NULL`, un `""` o un `"*"` que también podría ser un resultado válido.

- **Hoy:** el lenguaje lo permite (enums, `match` exhaustivo, `?`; [DESIGN_ERRORS.md](DESIGN_ERRORS.md)) y `examples/parse_result.lap` ya reemplaza un entero mágico por `Result`. Pero los builtins de §2.5 usan centinelas, y el compilador no puede saber si un `-1` de una función del usuario es un error o un dato.
- **Falta:** (a) una regla escrita para el código nuevo; (b) decidir qué pasa con los builtins existentes; (c) poder poner un enum dentro de `Err` (hoy un campo de enum es un entero o un puntero, así que el tipo de error termina siendo un código `i64`).
- **Cómo:**
  - Código nuevo de la biblioteca y del compilador en Copihue (desde S2): regla de revisión, sin chequeo del compilador. El compilador en C ya muestra el costo de no hacerlo (`typetab_field_offset` con -1, `arg_class` con cuatro códigos).
  - Builtins: no se cambian en silencio. Para devolver un `Result` desde un builtin el compilador tendría que conocer `Result`, y hoy no lo conoce (pregunta abierta 1). Mientras tanto, cada builtin con centinela queda listado en REFERENCE con su forma explícita (`div_raw` ya lo es para `/`).
  - El `malloc` de §2.7 es un error de implementación y se arregla aparte (comparar con el rango `-4095..-1`), sin esperar a esta regla.
- **Fácil:** la biblioteca devuelve enums; `?` propaga. **Explícito:** el builtin crudo (`syscall6`, `div_raw`) para quien quiere el número tal cual.
- **Rompe:** nada mientras sea regla para código nuevo. Cambiar la firma de los builtins rompería a quien los usa: en `tests/` y `examples/`, `malloc` aparece en 26 archivos, `thread_spawn` en 13, `read`/`write`/`close` en 7 cada uno, `sched_setaffinity` en 4, `strcmp` en 3 y `open` en 1 (`grep` de la llamada; puede incluir funciones del usuario con el mismo nombre).
- **Fase:** regla de estilo del compilador en Copihue desde **S2** (no cambia la lista cerrada de S1). Los builtins, en un corte aparte después de **S5**, si Ignacio lo aprueba.

### R2. "Bloqueado" y "falló" son tipos distintos; compararlos no compila

**Implementado: para enums, desde 0.45.2 para el argumento struct, desde 0.45.4 para el struct como destino (`let`, `=`) y desde 0.45.17 para el struct usado como número y `==` entre structs.**

- **Hoy:** si "bloqueado" es `Shadow::Locked` y "falló" es `Crypt::TooLong(n)`, no hay `==` posible entre ellos ni con un `*u8` (§2.4, `t18_sshole_enum.lap`). Un enum de una variante sirve de newtype nominal (§2.6). Desde 0.45.2 un struct de un campo también, como argumento.
- **Implementado (0.45.2): el argumento struct es nominal.** Un parámetro `h: Hash` toma un `Hash` y nada más; un parámetro `p: *Hash` toma un puntero, nunca un struct (pregunta abierta 8: sí, R2 lo cubre). Cada mensaje dice cómo corregir:
  - `argument 1 of 'use_hash': expected Hash, found Locked; pass a Hash value`
  - `argument 1 of 'sum': expected P, found i64; pass a P value`
  - `argument 1 of 'sum': expected P, found *P; pass the P it points to with '*'`
  - `argument 1 of 'first': expected *P, found P; pass its address with '&'`
  - `argument 1 of 'first': expected *P, found Q; pass the address of a P`
  - `argument 1 of 'first': expected *P, found P; declare it first (let t: P = ...) and pass &t` (un literal). Desde 0.45.3 `first(&P { ... })` también vale: `&P { ... }` es la dirección de un slot propio del frame, que vive hasta que la función retorna (antes no emitía dirección; en un loop y en `return` es error).

  Vive donde se tipan los argumentos, `check_struct_arg` en `check_user_args` (no en `check_types`, que también tipa `let`, asignaciones y `return`: ahí un struct usado como valor seguía siendo su dirección, `let x: i64 = p` compilaba; error desde 0.45.17, abajo). Prueba: `tests/errors/memfix_arg_type.lap`, rechazada en cada modo por `tests/memfix/run.sh`.
- **Implementado (0.45.4): el struct como destino es nominal.** `let t: Hash = e` y `t = e` con `t` un struct (local, global, campo, elemento) toman un `Hash` y copian sus bytes; un puntero, un entero, otro struct o un campo arreglo `[Hash; N]` entero son error con el arreglo (`cannot initialize 't' of type Hash with Locked; Locked and Hash are different structs; build one: Hash { ... }`, `... with *Hash; copy the struct it points to with '*p'`). La misma función (`struct_value_type`) decide el argumento de arriba, un campo de un literal y el `return` de un struct. Antes, en un `let`, un `*p`, un puntero o un entero dejaban `t` sin iniciar, sin aviso ([DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7, punto 25). Prueba: `tests/errors/memfix_struct_init.lap`, `tests/lang/struct_copy_let.lap`, `struct_copy_assign.lap`.
- **Implementado (0.45.6): un struct construido no es un valor de otro tipo.** `let a: i64 = Hash { ... }`, `let q: *Hash = Hash { ... }`, `let r: *Locked = make_hash()` y `n = make_hash()` con `n: i64` son error con el mensaje de la copia y lo que hay que escribir (`cannot initialize 'q' of type *Hash with Hash; take the address of a literal: let q: *Hash = &Hash { ... };`, `... i64 is not a struct type; store the Hash (let t: Hash = ...;) and use one of its fields: t.x`). Antes el literal hacía del local un `Hash` sin mirar el tipo escrito, y la llamada daba la dirección de un temporal ([DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7, punto 31). Un struct con nombre usado como escalar (`let x: i64 = h`) sigue siendo su dirección: es la otra mitad de R2 (cerrada en 0.45.17, abajo). Prueba: `tests/errors/memfix_let_struct_type.lap`.
- **Implementado (0.45.17): un struct no es un número, y dos structs no se comparan.** Un struct (nombre, campo, elemento, `*q`, llamada, literal) donde va un número es `'p' is a struct P, not a number; write a field (p.x), &p for its address, or compare field by field`: un operando, una condición, un `as`, un destino o parámetro entero o puntero, un builtin. `==`, `!=`, `<`, ... entre dos structs (también con un campo `str`) es `cannot compare structs with '=='; compare the fields (h.x == k.x && ...), or use a comparison function`. `&h == &k` sigue valiendo: compara punteros a propósito. No se hizo en `gen_expr`, como proponía este punto: a `-O2` una condición compara sin pasar por él (un operando de memoria). Lo decide `refuse_struct_scalar`, que recorre las expresiones de cada sentencia antes de generarla (desde `lower_stmt`, por donde pasan todas, también las que `-O2` reescribe) con `struct_value_type`, la prueba de la copia y del argumento; los lugares donde un struct es un valor conservan sus mensajes. Medido con 0.45.16: 27 de 29 formas compilaban (con 0.45.16 un global struct usado como número daba sus primeros 8 bytes, no su dirección). Rompe 0 programas de `tests/`, `examples/` y `bench/` (el `-S` de los 516 no cambia). Pruebas: `tests/errors/memfix_struct_scalar.lap`, `memfix_struct_eq.lap`, `tests/lang/struct_value_ok.lap`.
- **En el compilador en Copihue:** la misma regla (y la del argumento) vive en el módulo de chequeo que S3 porta; la igualdad con el C cubre los `.err` de las pruebas de error.
- **Fácil:** modelar los estados con un enum; el compilador impide mezclarlos. **Explícito:** comparar los campos uno por uno, o comparar direcciones con `&`.
- **Rompe:** `==` entre structs, 0 programas (recuento instrumentado). Para el chequeo de structs se marcó, en la misma copia instrumentada, cada vez que `check_types` vuelve con un struct de un lado y otro tipo del otro. En los 571 archivos salen 2 marcas:
  - `tests/errors/generic_op.lap:4`, un `return a + b` con destino `Point`. Es una prueba de error que ya falla por otra razón.
  - `tests/test_parser_pass.lap:44`, `read_token(parser)` con `parser: Parser` y el parámetro `p: *Parser`. Pasa porque un struct usado como valor es su dirección (§2.6). Está en el corpus de S0 (`tools/selfhost/corpus.txt`).

  Con la regla tal como se propone (un destino **struct** exige el mismo struct) se rompen 0 programas. Si además se prohíbe que un struct pase a un parámetro puntero sin `&`, se rompe 1, `test_parser_pass.lap`, que habría que escribir `read_token(&parser)` (pregunta abierta 8).

  **En 0.45.2** se midió de nuevo con el compilador (no con la copia instrumentada): los 616 `.lap` de `tests/` y `examples/` (606 de main y 10 nuevos de 0.45.2) con `-S -O0` y `-O2`, contra el compilador de main. El único programa que deja de compilar es `test_parser_pass.lap`, que pasó a `read_token(&parser)` y genera el mismo código que antes. Ningún `.err` cambia salvo el de la prueba nueva.
- **Fase:** corte aparte, **después de S1 y antes de S2** (lo llamo SEC-1 abajo). Así el primer módulo del compilador en Copihue (S2) ya se escribe con la regla activa.

### R3. Un `Result` no usado es error de compilación

**Implementado en 0.45.17 lo que la regla fija; abierto lo que deja a elegir.**

- **Implementado (0.45.17):** una llamada que es la sentencia entera y devuelve un enum con `Ok(T)` y `Err(E)` (un campo cada una; `result_shaped`, la misma prueba que usa `?`) es `the result of 'check' is discarded; match it, use '?', or write 'let _ = check(...);' to drop it on purpose`, en `gen_user_call` junto al chequeo de `own *T`. Es lo común a las opciones (a) y (b) de abajo: (a) es exactamente eso y (b) lo incluye. `let _ = e;` sin tipo evalúa `e`, no crea nombre y se puede repetir (la propuesta de abajo); una llamada ahí se genera como la llamada suelta. Medido con 0.45.16: `check(5);` compilaba y un segundo `let _` era `redeclaration of '_'`. Rompe 0 programas (ninguno descartaba un `Result` ni usaba `let _`). Pruebas: `tests/errors/memfix_result_discard.lap`, `tests/lang/let_discard.lap`, `tests/memfix/kernel_value_rules.lap` en QEMU.
- **Un valor descartado que no es un `Result` (0.45.18):** esta regla no lo hace error, así que una sentencia que es una expresión (`bump(&x) + 1;`, `x == 1;`) se evalúa como `let _ = e;` y no da mensaje (§2.17). Hacer error un valor descartado en general (por ejemplo `x == 1;`, que casi siempre quiso ser `x = 1;`) sería una regla nueva; no se propone aquí.
- **Abierto:** (b), un enum sin `Ok`/`Err` descartado (`look(5);`), sigue compilando hasta que se responda la pregunta 3; `let r = check(0);` sin leer `r` tampoco entra (otro análisis, la misma pregunta). Una llamada indirecta que devuelve un enum ya es error por otra razón.
- **Hoy (antes de 0.45.17):** se descarta en silencio (§2.1).
- **Cómo, en el bootstrap C:** en `gen_user_call`, junto al chequeo de `own *T` (`copihue.c:8489`): si la función devuelve un enum y la llamada es la sentencia entera (`g_stmt_expr == n`), error `the result of 'check' is discarded; match it, use '?', or write 'let _ = check(...)'`. Lo mismo para una llamada indirecta que devuelva enum (hoy ya es error por otra razón). `let r = check(0);` sin leer `r` no entra en esta regla: detectar un local no leído es otro análisis (pregunta abierta 3).
- **Cuál enum.** Dos opciones:
  - (a) Solo los de forma `Ok(T)` / `Err(E)`, con la misma prueba estructural que ya usa `?` (no mira el nombre `Result`, [DESIGN_ERRORS.md](DESIGN_ERRORS.md)).
  - (b) Cualquier enum devuelto. Un enum devuelto es casi siempre una decisión; un `Option` descartado a propósito se escribe con `let _`.
  - Recomiendo (b): una regla más simple y sin excepciones por forma. Las dos rompen 0 programas del corpus.
- **Descarte explícito:** `let _ = check(5);`. Hoy `let _` es un local común llamado `_` (un segundo `let _` en el mismo bloque es `redeclaration of '_'`, `t15_let_underscore.lap`). La propuesta: `let _ = e;` evalúa `e`, no crea nombre y se puede repetir. `_` ya es el comodín de `match`, así que encaja con el lenguaje. El corpus no usa `_` como nombre de variable (`grep` de `let _` y `_ =`: 0). La otra forma posible es `_ = check(5);`: hoy es `assignment to undeclared variable '_'` (`t12_underscore_assign.lap`, sin otros errores), así que esa sintaxis está libre y no rompería nada. Recomiendo `let _`, que se lee como una declaración y no como una asignación.
- **Fácil:** el resultado hay que usarlo; si no, no compila. **Explícito:** `let _ =` deja constancia de que se ignoró a propósito.
- **Rompe:** 0 programas de `tests/` y `examples/` (recuento instrumentado y `grep`). Cambia una frase de REFERENCE ("A discarded `give();` allocates a temporary").
- **Fase:** SEC-1, con R2.

### R4. Igualar tiempos nunca con material de otro principal

**Propuesta. El compilador no puede comprobarla.**

- **Hoy:** Copihue no tiene biblioteca de autenticación ni de cifrado. No hay nada que corregir; hay que dejarlo escrito antes de que exista.
- **Regla:** cuando una cuenta no tiene hash usable (bloqueada, inexistente, sin contraseña), el cálculo de relleno usa un valor sintético propio del proceso: un salt generado al arrancar (con `rdrand`/`rdseed` y su `ok`, o con el `getrandom` del kernel por `syscall6`), nunca el salt, el hash ni ningún dato de otra cuenta. El resultado de ese cálculo se descarta por construcción: la función de relleno no devuelve nada que se pueda comparar.
- **Cómo:** en la biblioteca, cuando exista: `fn burn_time(key: str)` sin valor de retorno útil, separada de `verify`. Los tipos ayudan un poco: si `Shadow::Locked` no lleva salt, no hay de dónde sacar uno "prestado" sin ir a buscar otra entrada a propósito. Lo demás es revisión de código.
- **Fácil / explícito:** no aplica al compilador; en la biblioteca, `verify` hace el relleno sola.
- **Rompe:** nada.
- **Fase:** ninguna de S0–S5. Va con la primera biblioteca que maneje credenciales.

### R5. Un límite de largo tiene su propio `Err`

**Propuesta para la biblioteca. Implementado en parte en el compilador.**

- **Hoy, en el compilador:** varios límites ya son errores con nombre: `too many monomorphized copies` (64), `variant '...' is too large`, `too many sections`, `an array length must be from 1 to 2147483647` (`from 0 to` hasta 0.45.7; el largo 0 tiene su propio error desde 0.45.8). El contraejemplo es §2.7 punto 6 (128 locales `str` terminan en un mensaje que no nombra el límite).
- **Hoy, en programas:** el índice de un slice fuera de rango no se trunca: sale con `index out of range` (hosted). Un literal que no cabe es error. Una conversión que corta bits exige `as`. Pero la aritmética `i64` da la vuelta sin aviso, y `/` por cero da 0 (§2.5).
- **Regla:** una función con un límite de entrada lo declara y devuelve una variante propia (`Crypt::TooLong(n)`) antes de hacer nada. No trunca la entrada, no devuelve un valor "seguro" y no reutiliza la variante de otro error.
- **Cómo:** en la biblioteca, regla de revisión. En el bootstrap C, el mensaje de §2.7 punto 6 se arregla en un parche chico (decir `more than 128 str locals in one function`); en el compilador en Copihue, desde S2, cada tabla con tope tiene su diagnóstico.
- **Fácil:** el límite aparece como una variante que `match` obliga a tratar. **Explícito:** quien quiera truncar lo escribe (`s[0..256]`).
- **Rompe:** nada.
- **Fase:** la parte del compilador, desde **S2**; el mensaje del bootstrap, en cualquier momento.

### R6. Comparación en tiempo constante

**Propuesta.**

- **Hoy:** no existe (§2.3).
- **Forma:** builtin `ct_eq(a, b)` con `a` y `b` dos `[]u8` o `str`, que devuelve `bool` (0 o 1). El nombre no choca con nada del corpus (`grep`: 0). Hosted, `--freestanding` y `--flat`, como `==` sobre `str`.
- **Semántica:**
  - El **largo es dato público**: si `a.len != b.len`, devuelve 0 sin mirar los bytes. Quien necesite ocultar el largo compara digests de largo fijo.
  - Con largos iguales recorre **todos** los bytes y acumula `acc = acc | (a[i] ^ b[i])`, sin salida temprana y sin ninguna rama que dependa del contenido. Al final, `acc == 0`.
  - No hay comprobación de índice dentro del recorrido: el largo ya se comparó y el índice es el contador.
- **Cómo, en el bootstrap C:** una rutina del runtime escrita en ensamblador, `__ct_eq`, emitida solo si el programa la usa, como `__strcmp` (`copihue.c:20877`). No una bajada a `if`/`for` como la de `==`: así ninguna pasada de `-O2` le puede cambiar la forma. El cuerpo: `movzx eax, byte [rdi+rcx]`, `xor al, [rsi+rcx]`, `or dl, al`, `inc rcx`, `cmp rcx, rdx_len`, `jb`. El único salto condicional del recorrido depende del contador. En el compilador en Copihue (S3/S4), el generador emite los mismos bytes; la igualdad byte a byte con el C lo cubre.
- **Cómo se prueba (sin medir tiempos):**
  - Funcional, a `-O0` y `-O2`: iguales, distintos en el primer byte, distintos en el último, largos distintos, los dos vacíos.
  - Estructural: un script (sh/awk) lee el asm de `__ct_eq` con `-S` y exige que dentro del recorrido no haya `je`, `jne`, `jz`, `jnz`, `cmov` ni `set*` que lean un registro cargado de los datos; solo el `jb` del contador.
  - Un `.err` para los mal usos (`ct_eq` de un `*u8`, de un `[]i64`).
  - No se afirma tiempo constante medido. Una prueba estadística de tiempos (estilo dudect) se podría agregar, y solo si corre de verdad se escribe lo que midió y en qué máquina.
- **Fácil:** con R2 activo, un struct `Secret` de la biblioteca (un `str` como campo, que llega en S1) no se puede comparar con `==` (no compila), y su única función de comparación usa `ct_eq`. **Explícito:** `ct_eq` directo sobre dos `[]u8`. `==` sobre `str` sigue siendo la comparación rápida, para datos públicos (un parser).
- **Rompe:** nada; es nuevo.
- **Fase:** corte aparte, SEC-2. No depende del autoalojamiento y puede ir antes de S2. El tipo `Secret` depende de S1 (`str` como campo) y de SEC-1 (`==` sobre struct es error).

### Resumen de fases

| Corte | Qué | Cuándo |
|---|---|---|
| Parche | `malloc`/`vec_push` contra `-errno`; mensaje del tope de 128 `str` | En cualquier momento; son errores de implementación. |
| SEC-1 | R2 (argumento struct nominal: **implementado en 0.45.2**; struct como destino de `let` y `=`: **implementado en 0.45.4**; struct construido hacia otro tipo: **implementado en 0.45.6**; struct como número y `==` entre structs: **implementado en 0.45.17**), R3 (enum `Ok`/`Err` descartado es error y `let _`: **implementado en 0.45.17**; todo enum, la opción (b), y el local no leído: pendientes de la pregunta 3) | Después de S1, antes de S2. |
| SEC-2 | R6 (`ct_eq`) | En cualquier momento; antes de cualquier código que compare secretos. |
| S2 en adelante | R1 y R5 como reglas del compilador en Copihue | Con S2. |
| Biblioteca | R4, R5, tipo `Secret` | Con la primera biblioteca que maneje credenciales; `Secret` después de S1 y SEC-1. |
| Builtins | R1 sobre los builtins existentes | Después de S5, si se aprueba. |

## 4. Relación con `DESIGN_ERRORS.md`

[DESIGN_ERRORS.md](DESIGN_ERRORS.md) define el mecanismo: `Result` lo escribe el programa, `?` es el `match` de siempre, no hay excepciones, ni `From`, ni `panic`. Este documento no cambia nada de eso. R3 usa la misma prueba estructural que `?` (o la amplía a todo enum, según la opción que se elija) y no hace de `Result` un tipo del compilador.

Hay tres tensiones, que dejo como preguntas y no resuelvo:

1. **`Result` no es un tipo del compilador.** R1 aplicado a los builtins necesitaría que el compilador devuelva un `Result` que el programa no declaró. Eso contradice la primera línea del diseño de errores.
2. **`Err` no puede llevar un enum.** DESIGN_ERRORS lo deja fuera ("Un `Ok` cuyo campo sea un enum"; un campo de enum no puede ser un enum). Comprobado: `Result<i64, AuthErr>` con `AuthErr` un enum es `type argument 'AuthErr' is not an integer, a pointer, or a struct` (`u1_result_enum_err.lap`). Con esa limitación, el tipo de error de R1 es un código `i64` dentro de `Err`. No es un centinela del dominio, porque vive en la otra variante, pero pierde lo que `match` daría con un enum de errores.
3. **`?` exige `Ok` y `Err`.** Un enum de dominio como `Crypt { Digest, TooLong, BadSetting }` expresa mejor los estados, pero no se propaga con `?`.

## 5. Ejemplo SSHole en Copihue

El error, escrito con lo que hay hoy, **compila** (resumen de la sonda `t9_ptr_cmp.lap`):

```copihue
fn crypt_like(n: i64) -> *u8 {
    if (n > 256) { return "*"; }        // falla: devuelve algo con forma de hash
    return "$6$salt$hash";
}

fn main() -> i32 {
    let stored: *u8 = "*";              // cuenta bloqueada
    let got: *u8 = crypt_like(300);
    if (strcmp(got, stored) == 0) { print_int(1); }   // entra
    return 0;
}
```

La misma verificación con las reglas. **Propuesta:** usa `ct_eq` (R6), `let _` (R3) y `Err` con un enum (pregunta abierta 2), que no existen. Lo demás (enums, `match`, `?`) existe en 0.44.8.

```copihue
enum Shadow { Locked, NoPassword, Hash(*u8, i64) }   // tres estados, tres variantes
enum CryptErr { TooLong(i64), BadSetting }
enum Result<T, E> { Ok(T), Err(E) }
enum Auth { Granted, Denied }

const MAX_KEY = 256;

// R5: el límite tiene su propia variante. No hay "*" posible.
fn crypt_sha512(key: str, setting: *u8, slen: i64, out: *u8) -> Result<i64, CryptErr> {
    if (key.len > MAX_KEY) { return Result<i64, CryptErr>::Err(CryptErr::TooLong(key.len)); }
    // ... calcula en out y devuelve el largo del digest
    return Result<i64, CryptErr>::Ok(86);
}

// R4: relleno de tiempo con un salt sintético del proceso, no de otra cuenta.
// No devuelve nada comparable.
fn burn_time(key: str) {
    let _ = crypt_sha512(key, &dummy_setting as *u8, DUMMY_LEN, &scratch as *u8);
}

fn check_hash(key: str, p: *u8, n: i64) -> Result<i64, CryptErr> {
    let dn = crypt_sha512(key, p, n, &digest as *u8)?;
    let got: []u8 = slice(&digest as *u8, dn);
    let want: []u8 = slice(p, n);
    return Result<i64, CryptErr>::Ok(ct_eq(got, want));   // R6
}

fn verify(entry: Shadow, key: str) -> Auth {
    let ok = match entry {
        Locked => { burn_time(key); 0; },        // sin hash: no hay nada que comparar
        NoPassword => { burn_time(key); 0; },
        Hash(p, n) => {
            let r = check_hash(key, p, n);
            match r { Ok(same) => same, Err(e) => 0 };
        }
    };
    if (ok == 1) { return Auth::Granted; }
    return Auth::Denied;
}
```

Por qué el error de SSHole no compila aquí:

- **El fallo no es un string.** `crypt_sha512` devuelve `Result<i64, CryptErr>`. `strcmp(r, entry)` es `expected *u8, found Result...` y `an enum is not a scalar; match it`. **Implementado:** es el mensaje de hoy para cualquier enum (`t18_sshole_enum.lap`).
- **"Bloqueada" no se compara con "falló".** `Shadow::Locked` y `CryptErr::TooLong` son de enums distintos; `==` entre enums no compila. **Implementado.**
- **"Bloqueada" no tiene hash.** El brazo `Locked` no liga nada que se pueda pasar a `ct_eq`. Para comparar habría que inventar un valor a propósito, a la vista. **Implementado** (los brazos de `match` solo ligan los campos de su variante).
- **No se puede olvidar el error.** Si alguien escribe `crypt_sha512(key, p, n, out);` y sigue, no compila. **Propuesta** (R3).
- **No hay salt prestado.** `Locked` no lleva salt; `burn_time` usa el sintético. **Propuesta, y no la comprueba el compilador** (R4).
- **La comparación de los bytes no filtra la posición.** `ct_eq`. **Propuesta** (R6).

## 6. Preguntas abiertas para Ignacio

1. ¿Puede el compilador conocer un `Result` propio para los builtins (R1), o los builtins quedan con centinelas documentados y su forma explícita? Lo primero choca con DESIGN_ERRORS.
2. ¿Se permite un enum como campo de `Err` (y de otro enum)? Sin eso, R1 deja el tipo de error en un código `i64`.
3. R3: ¿todo enum devuelto (recomendado) o solo los de forma `Ok`/`Err`? ¿Se agrega después un aviso por local `let r = f()` nunca leído?
4. ¿SEC-1 (R2 y R3) puede ir entre S1 y S2, o se mete dentro de S1 aunque su lista esté cerrada?
5. ¿Comparar un puntero con un entero que no es literal (`got == n`) debe ser error? No se contó cuántos programas rompería.
6. Los hallazgos de §2.7 (`malloc` contra -1, `==` y argumentos struct, retorno de struct local, caída intermitente en `match`): ¿parches inmediatos, uno por uno, o se esperan a SEC-1? (El retorno de struct se corrigió en 0.45.0 y los argumentos struct en 0.45.2.)
7. El retorno de struct por valor (§2.7 punto 4) es el estilo de respaldo de SELFHOST_S0 §3.3 y su golden guarda basura. ¿Se corrige el compilador o se retira ese respaldo del anexo de S0? **Respondida: se corrigió el compilador en 0.45.0.**
8. Un struct pasado a un parámetro `*T` sin `&` hoy compila (`tests/test_parser_pass.lap:44`). ¿R2 lo prohíbe también (rompe ese archivo del corpus de S0) o se deja como está? **Respondida en 0.45.2: lo prohíbe** (`expected *Parser, found Parser; pass its address with '&'`). `test_parser_pass.lap` pasó a `read_token(&parser)`, con el mismo código generado, y sigue en el corpus de S0.
