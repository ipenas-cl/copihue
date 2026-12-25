# Copihue Language Reference (v0.45.10)

This document describes the language that `copihue` accepts today. Anything not listed here is not supported.
Planned features are in the README roadmap.

## Source files and compilation

- Source files use the `.lap` extension (from *Lapageria rosea*, the copihue). `.cph` (v0.18.x) and `.ch` (the pre-rename Chronos extension) are still accepted with a deprecation warning.
- A program is a list of `struct` definitions, `enum` definitions, `trait` and `impl` blocks, global `let` declarations, functions, and (with `--freestanding`, `--flat`, or `--boot`) `section` blocks. Hosted programs start at `fn main() -> i32`, whose return value becomes the process exit code (modulo 256).
- `copihue file.lap [more.lap ...] [-o out]` compiles to a static ELF64 executable (default `a.out`) that the compiler writes itself: it generates the NASM text in memory, assembles it with its own assembler and writes the file, with no `nasm`, no `ld` and no `output.asm` left behind (see the next entries; `--nasm` is the old `output.asm` + `nasm -f elf64` + `ld`, in a work directory of its own since 0.45.16). There is no libc. Every file on that command is the same object. A file with no `module` shares one namespace with the other files that have none, and those declarations are visible across those files. A file that starts with `module` is its own module (see Modules). `-c` stops after the object (see Relocatable objects).
- `import "path.lap";` at the top level compiles that file there. The path is relative to the importing file's directory. An absolute path is kept as written. A file already loaded under the same path string is skipped. `import of 'path' is a cycle` reports a loop in a file with no `module`. A file that declared `module` reports `import of 'path' (module a) is a cycle`, and the diagnostic prefix is `module:file:line:col`. `cannot open import 'path'` reports a missing file. `import` is not a keyword: it is recognized only at the top level when the next token is a string. Importing a file with no `module` still places its names in the flat namespace. Importing a file with `module` loads that module; it does not copy the names (see Modules).
- There is no fixed limit on the number of source files, modules, files on the command line, the depth of a chain of imports, or the link names `mod__item` (0.45.47, findings 177 and 178): the tables grow with the program, and when memory runs out the compiler stops with `copihue: error: out of memory`. Before 0.45.47 the 65th file was `too many source files (maximum 64)` (LapageriaOS reached it in `kernel.lap` with 65 files), the 65th module `too many modules`, the 65th file on the command line `too many input files (maximum 64)`, and after 1024 link names an item of a module was linked by its bare name (`link symbol 'g1050' is already used by function 'g1050'`, or `module 'a' has no item '50'`); a link name was also cut at 191 bytes, so two long names that differ after that were one symbol. Measured: 20000 files in one chain of imports build (22 s, 870 MB, macOS) and the program gives the right value. A type has no length limit (0.45.49, finding 184): up to 0.45.48 the checker kept the spelling of a type in 160 bytes, so `let p = &s;` of a struct whose name is longer than 158 bytes took the layout of the struct named by its first 158 bytes (p.b read and stored at that struct's offset), and a generic nested 24 deep (an instance name of 172 bytes) was `has type untyped`; tests `tests/memfix/kernel_type_names.lap`, `tests/lang/generic_deep.lap`. A name has no length limit either (0.45.48, finding 181): the built-in assembler takes symbols, labels and lines of any length, and the operand of a global keeps its whole name. Up to 0.45.47 the assembler kept 95 bytes of a symbol (a call of a function of 100 bytes whose first 95 are the name of another one called that other one; 128 bytes or more fell back to `nasm` and `ld`), and the operand of a global was built in a buffer of 96 to 160 bytes, so a store into a global of more than 95 bytes went into the global named by its first 95 bytes. Test: `tests/manyfiles/run.sh` (generated trees of 70, 300 and 600 files, a kernel of 76 under QEMU, errors in the 300th file, 71 files on the command line, a module of 1100 functions, names of 203 bytes built with `--native`, whose `-c` object is the one nasm makes), `tests/lang/long_names.lap`, `tests/memfix/kernel_long_names.lap`.
- Defining the same top-level function, global, struct, or `data` name twice is `function 'name' is already defined at file:line:col` (or `global`, `struct`, `data`). The earlier site is the one named in the message. `fn name();` followed by a body, or the reverse, is one function. Two forward declarations are allowed. The path is the string the compiler was given, not a canonical real path.
- `-S` writes assembly only. `-c` writes one ELF64 relocatable object and does not link (see Relocatable objects). `--freestanding` writes assembly for bare metal (see below); with `-c` it writes the object instead, and with `-c -S` it writes that object's assembly. `-O0`/`-O1`/`-O2` select the optimization level. `--flat ADDR` builds a raw bare-metal binary that starts at `fn _start` (see below). `--flat ADDR --elf` writes an ELF64 executable of that same image instead of the raw binary. `--boot` builds a 512-byte sector at `0x7C00` (see below). `--flat` and `--boot` cannot be combined, and neither can be combined with `-c`. `--elf` requires `--flat` and cannot be combined with `--boot`. `--checked` asks `--freestanding`, `--flat`, and `--boot` to bounds-check `[]T` and a local array; a failed check there is `ud2` (0.45.9, see Bounds traps in a kernel). A hosted program checks both without `--checked`.
- The built-in back end (`compiler/native`: assembler and ELF writer) is the default for hosted programs and for `-c` objects, so `nasm` and `ld` are not called. The executable is a static ELF64 `ET_EXEC` for x86-64 Linux: `.text` at `0x401000`, `.data` and `.bss` in a second `PT_LOAD`, mode `0755`. It also carries section headers (null, `.text`, `.rodata`/`.data`/`.bss` when the program has them, `.symtab`, `.strtab`, `.shstrtab`) and a symbol table: every label without a dot in its name, `FUNC` in `.text` and `OBJECT` in data, `_start` `GLOBAL`, the rest `LOCAL`, with `st_size` up to the next label (padding included); the `.loop`-style branch labels are not emitted. `readelf -S -s` and `objdump -d` read it. The program is the same one `--nasm` builds (the same assembly goes through the built-in assembler, whose output matches `nasm -f elf64` byte for byte on every program of `tests/` and `examples/`), so `-O0`, `-O1` and `-O2` mean what they always mean. The built-in assembler takes hosted 64-bit programs. A program that contains `asm("...")` or a `naked`, `interrupt` or `syscall` function (`bits 16`/`bits 32` code is always `naked`) is built with `nasm` and `ld` instead, and the compiler says so on stderr with the construct and its line: `copihue: warning: the built-in assembler does not take this program (line 4: asm("...") (user assembly)); falling back to nasm and ld`. The same happens if the built-in assembler meets an instruction or directive it does not cover (the warning carries its message, which names the line of the generated text). `--freestanding -c` is assembled by `nasm` without a warning, and `--freestanding`, `--flat` and `--boot` are unchanged (assembly, or `nasm -f bin`). Options: `--nasm` always uses `output.asm`, `nasm -f elf64` and `ld`, in the work directory of the compilation (next entry), and leaves only the output; `--native` is the default but strict, it refuses instead of falling back (`--native does not take this program (line 4: asm("...") (user assembly))`, or `--native cannot assemble this program (line N: ... of the assembly that -S writes)`; `-S` writes that assembly), it is accepted with `-c`, and it is an error with `-S`, `--freestanding`, `--flat`, `--boot` and `--elf` (`--native writes the hosted 64-bit executable only and cannot be combined with -S`); `--native --nasm` is an error. `make test` is the default build, `make nasm-test` the `--nasm` build of the same programs, and `make native-run-test` the strict one (Linux only; the CI runs the first two); `make native-elf-test` checks the structure of the files on any system; `make native-readelf-test` and `make native-text-test` (`.text` against the nasm + ld executable, with `objcopy`) need GNU binutils and skip with a notice without them. See `docs/DESIGN_NATIVE.md`.
- The work directory (0.45.16). When the compiler runs `nasm` or `ld` (`--nasm`, the fallback to nasm, `--freestanding -c`, `--flat`, `--boot`, `--elf`, `--axe1`, `--axe2`, `--sizes`, `--pe-efi`), the files on the way to the output (the assembly, the object, the image and the map of a flat build) are written in a directory of that compilation, `.copihue-XXXXXX` (`mkdtemp`), made in the directory of the output (`-o dir/x.o` uses `dir`, no `-o` the current directory) when the first of them is needed, and removed with everything in it when the compiler exits, also after an error. The commands run inside it with the names `output.asm` and `output.o`, so nasm's messages say `output.asm:LINE:` and an object's file symbol is `output.asm`, as before; the output is written there and renamed into place, so nobody sees half a file, and a compilation that fails leaves no output, not even the one of an earlier build. Compilations at once in one directory (`make -j`, a CI) do not share a file: before 0.45.16 they all used `output.asm`, `output.o`, `output.flatmap.asm`, `output.axe2.*` and `output.pe.*` in the current directory, and one could assemble another's text and exit 0 with an object or image of the other program (8 at a time, in 160 compilations none came out right). The bytes of every object and image are the same as before. The hosted default and `-c` keep the text in memory and make no directory; `-S` writes the assembly where `-o` says. An output directory that does not exist or cannot be written is `copihue: error: cannot make a work directory in 'missing', the directory of the output: No such file or directory; -o must name a file in a directory that exists and can be written`; create it first. A compiler killed by a signal can leave its `.copihue-XXXXXX`; it is safe to delete. `tests/run_tests.sh` builds 8 programs at once in one directory, 5 times (`--nasm -c`, `--flat`, and `--nasm` on Linux), and checks each output's symbols (`nm`) or bytes.
- `-O1` folds constant arithmetic. Hosted `-O2` also rewrites `*`, `/`, and `%` by a power of two (a mask of `%` of 2^31 or more goes through `rbx`, since 0.45.45: `and rax, 4294967295` is `and rax, -1`, finding 171). A binary operation whose operands are registers, immediates, or scalar memory is evaluated directly into the destination register (`add r15, r12`, `imul r12, r12, 13`) instead of copying through `rax` and `rbx`. `/` and `%` still use `rax`/`rdx`. The four hottest scalar or pointer locals that are live across a call stay in callee-saved `r12`–`r15` (saved in the frame, restored on every `ret`). Up to two more (`r10`, `r11`, caller-saved) hold scalars or pointers whose live range contains no call; a fifth name that is live across a call stays in its stack slot. A local or global array whose element size is 1, 2, 4, or 8 is addressed as `base+index*scale` in one instruction. A local stays on the stack if its address is taken, it is `volatile`, it is an array, or it is a struct, the name is declared more than once, or the function contains `asm()`. A pointer uses one of those six registers when it wins a slot. Pointer indexing is unchanged. A field load or store through a pointer already in a register is one memory operand. A numeric constant of that width is an immediate store (`mov qword [r12], 0`, `mov byte [r12+8], 1`). `sum = sum + a[i].field` and `sum = sum - a[i].field` add or subtract that load into `sum` when `sum` is already in a callee-saved register and the field is a scalar. If the function starts with `if (param <op> leaf) { return param; }` and `leaf` is an immediate or another register parameter, that compare runs on the incoming register and the return happens before the frame is built. A direct call to another function in the same program places up to six arguments in `rdi`, `rsi`, `rdx`, `rcx`, `r8`, and `r9` when each argument is a scalar the compiler can put in that register. An argument that is itself a call, an indirect call, a struct passed by value, `syscall`, and the hosted builtins keep the push/pop sequence. A function that never addresses `rbp` and never pushes saves its callee-saved registers with `push`/`pop`. One callee-saved temporary holds the left-hand side of an expression such as `f(n - 1) + f(n - 2)` across the call. `if` and `while` jump on the flags when the condition is a comparison of two scalars or of one array element and a scalar, including `&&` and `||`. The comparison does not become 0 or 1. `&&` still skips the right-hand side. A comparison used as a value still materializes 0 or 1. `if carry` is unchanged. The load that comparison performed is reused by the next use of that same element, including `a[j + 1] = a[j]`. A `while (i < lim)` whose previous statement sets `i` to a non-negative constant, whose body only increments `i` by one at the end, and which contains no call and no address-of, skips the bounds check of a read (of a local array, and since 0.45.6 of a global one) when the array has at least `lim` elements. A shorter array still traps. The inner product `s = s + a[i * n + k] * b[k * n + j]`, with `k` running from 0 to `n`, walks the two rows with running pointers when `i` and `j` are inside `[0, n)`. Otherwise the original loop runs, bounds checks included. Inside `i = C; while (i < N)`, with `C >= 0`, `N` a sole positive constant, and `i` incremented only at the end of the body, `j = i - 1; while (j >= 0 && a[j] > key) { a[j + 1] = a[j]; j = j - 1; } a[j + 1] = key` on a local `i64` array of at least `N` elements is a rotated loop and does not compare `j` with the length when it reads `a[j]` (since 0.45.7 the store `a[j + 1] = ...` is compared, as every store into a local array). `j` starts at `i - 1` and only decreases by one after `j >= 0`, so it stays at least -1 and `a[j + 1]` is in range. `key < a[j]` is the same condition. `a[j] > key && j >= 0` is not matched, because that reads `a[-1]`. A `>=` comparison, an extra statement, a narrow or spilled name, or a failed proof of `i` keeps the check. A store of a constant that fits the element width is an immediate `mov`, including a constant index. `a[j + 1] = v` (a register plus a constant) is one store at `base+disp+j*scale` only where its index is not checked (inside `unsafe`); a checked one, into a local array (0.45.7) or a global one (0.45.6), takes the general path, which computes the index into `rax` and checks it. A store `a[i] = v` with `i` in a register checks `i` in that register before the store, or after the value when the value calls. The trap of every check of an element at hosted `-O2` (`a[i]`, `a[i] = v`, and since 0.45.7 `&a[i]` of a local array, which had it in line) is emitted after the function's `ret`. `i = 0; while (i < lim) { a[i] = C; i = i + 1; }` on a local `u8` or `i8` array, with `lim` inside the length, becomes `rep stosb` from element 0 and sets `i = lim`. If `lim` is not a proved constant, a runtime check keeps the original loop as the slow path. A negative limit, or one past the array, is not rewritten. `s = S; i = I; while (i < N) { s = s + A*i + B; i = i + 1; }` is replaced by the closed sum only when `N`, `A`, `B`, `S`, and `I` are constants, every product `A*i` and every partial sum fits in `i64`, and every term is non-negative or every term is non-positive. A sum that can wrap, a mixed-sign term, or `i * i` keeps the loop. A multiply of a register by 3, 5, or 9 is `lea` (`lea rax, [r10+r10*2]`). `*4` and `*8` stay shifts. `*6` stays `imul`. A straight-line run of two or more `x = (x + y) & imm`, with `imm` from 0 through 2147483647 and with neither `x` nor `y` assigned earlier in the run, emits the adds and then the masks. A later statement that reads an earlier destination keeps the original order. The inner product above is not unrolled: two steps per branch when `n` is even was measured slower. A bottom-tested loop that multiplies from memory was also slower, so the test stays at the top of the loop. A `while` is not inverted. A `while` whose body is straight-line statements around one `if (x == k) { ... } else { ... }`, with no nested `if`, `while`, `match`, `break`, `continue`, or call, jumps to the equal arm. The not-equal arm falls through, and each arm jumps back to the test. If that body indexes exactly one non-volatile global array, `lea r8, [name]` runs before the loop and the element is `[r8+index*scale]` instead of a disp32 index. That loop label is `align 32`, so the back edge starts a 32-byte chunk. Two global arrays, a call, `asm()`, `-O0`, `--freestanding`, `--flat`, `--boot`, and `bits 16` / `bits 32` keep the ordinary layout. A different `while` shape has one `if (x == k)` whose equal arm is cold: it contains a nested `if`, `while`, `match`, `break`, `continue`, `return`, or a call. The other statements in the body are straight and do not call, and the tail after the `if` is not a `let`. The equal arm is moved past the back edge (`je`). The tail falls through and jumps back once. An `else`, when present, is straight and stays on that path. `align 32` is not applied to this loop. When the equal arm always `return`s or `break`s, the compare is one field of `arr[i]`, and the tail loads another field of that same element into a register before it writes `i`, the element address is computed once and both loads use it. A size that is not a power of two stays `imul`. The equal arm is not reached with that address. A `let` in the tail, a volatile array, and an operand that is not a leaf stay on the ordinary layout, as do `-O0`, `--freestanding`, `--flat`, `--boot`, and `bits 16` / `bits 32`. This is not an inversion of `while`, and it is not an `align` on every function or every loop. The one exception is hosted `-O2` and a body that is only `cpu_pause()`: the true case jumps to a `pause` emitted after `ret`, and the false case falls through, so a spin does not take a branch on the way out. Any other body, including a `for` increment, stays top-tested. A hosted `-O2` loop that contains a call, whose index is `i = i + K` or `i = i - K` with `K` a positive constant and `i` an `i64` or `u64` (or an untyped local), rewrites each struct array indexed only by that `i` as a pointer that advances by `sizeof(element) * K`, when that size is not a power of two. `sum = sum + p->field` through that pointer still adds into a callee-saved `sum`. A power of two stays `shl` or a SIB scale. A loop with no call is left as an index. A local array, and since 0.45.6 a global array too (its index is checked now), is rewritten only when `i` is initialized to a constant, the condition is `i < N`, and that range fits the declared length; the per-access trap is then redundant. A global array walked downwards (`i = 7; while (i >= 0)`) is not proved and keeps the index and its check. A name whose address is taken, a narrow integer index, a volatile array, and a whole-element load or store stay indexed. There is no general inlining: a leaf inliner was measured and slowed the order book, so a call stays a call. There is no unrolling. At `-O2`, including `--freestanding` and `--flat`, a return `expr + f(args)` whose last call is that same function becomes an accumulator and a jump back to the start. `f(args) + expr` is the same when `expr` has no effect and does not read a global or a pointer the call could change. The non-call operand is evaluated first, then the arguments, then the jump. Every other return adds the accumulator, which starts at zero. When the body is only `if (cond) { return v; }` and that return, the step falls through and the back edge is one taken branch. A base `if (param <op> leaf) { return param; }` still compares the incoming register before the frame. `*` is not rewritten. `-O0`, `bits 16` / `bits 32`, `naked`, `interrupt`, and `syscall` are not rewritten. The call ABI is unchanged. A byte copy `i = 0; while (i < lim) { dst[i] = src[i]; i = i + 1; }` of local or global `u8`/`i8` arrays, with `lim` a proved constant inside both lengths and `i` not narrow, is `rep movsb` and then `i = lim`. The same array on both sides is left alone. A limit that is a parameter stays the scalar loop. `i = 0; while (i < lim) { a[i] = (a[i] + i + r) & 255; i = i + 1; }` with `lim` a proved multiple of 16 inside the length is an SSE2 `paddb` loop (`movdqu`). The index vector is the bytes 0..15, then 16 added each step, so it wraps the same way as `i & 255`. `r` contributes its low byte, including when `r` is negative. A length that is not a multiple of 16 stays scalar. `i = 0; while (i < lim) { sum = sum + a[i]; b[i] = (b[i] + imm) & 255; i = i + 1; }` with `lim` a proved multiple of 16, `a` a `u8` array, and `b` a byte array, is SSE2 `psadbw` of the bytes before the add and `paddb` of `imm`'s low byte. The sum is added to `sum` and `i` becomes `lim`. An `i8` sum stays scalar, because `psadbw` is unsigned. A byte store `a[i] = (a[i] + imm) & 255`, `a[i] = a[i] + imm`, or `dst[i] = src[i] + imm` that is not that loop is `add byte` when the arrays match, and `movzx` / `add al` / `mov byte` when they differ (not when the index of `src` is checked, that is, outside `unsafe` and outside a loop that proves it: that load takes the checked path; since 0.45.6 for a global `src`, since 0.45.7 for a local one, which before was read unchecked). `(e) as u8` around that sum is the same low byte. The two `movzx` that 0.30.0 inserts after a narrow add and a narrow mask are not emitted for that store. A power-of-two index stride that is not 1, 2, 4, or 8 is `shl` (`sal` is the same opcode); 2, 4, and 8 stay a SIB scale. `while (i >= 0) { sum = sum + g[i].f; i = g[i].h; }` and `while (i > -1)` with the same body, on a global array of structs whose size is a power of two and whose two fields are 8-byte non-volatile scalars, is one `shl`, one `lea` of `base+scaled`, an add from memory, and a load of the next index. A local array is not rewritten, so its bounds check stays; since 0.45.6 a global array is rewritten only inside `unsafe`, where its index is not checked. A size that is not a power of two stays `imul`. Multiplying by 10 stays `imul`. The `lea` of `(x + x*4)*2`, including `v = v * 10 + (c - 48)`, was measured on `parse` and the min–max overlapped the previous window, so it is not emitted. gcc `-O2` vectorizes the C `matmul` inner product with `pmuludq` and does not interchange `i, j, k`; that is not emitted. gcc `-O2` rewrites the C `fib` as an even/odd split with one recursive call; that is not emitted. Reusing the one callee-saved local as the temporary across the second call (12 instructions, still two calls) was measured on `fib` and the min–max overlapped the previous window, so that form is not emitted. A modulo by a constant that is not a power of two stays `idiv`. These rewrites do not delete an arbitrary loop. `--boot`, `-O0`, and `bits 16` / `bits 32` do not do them. `--freestanding` and `--flat` do the accumulator jump and not the others.
- The ELF is written without `nasm` and `ld` by default. The encoder (`compiler/native/x64.c`) is checked byte for byte, relocations included, against `nasm -f elf64` by `make native-test`; it covers every hosted instruction in `tests/` and `examples/` (symbol operands as relocations). On top of it, `compiler/native/asm.c` assembles whole hosted programs (labels, rel8/rel32 jump relaxation as nasm 2.16 does it, also with the sizes of its first pass, where a symbol defined further down is unknown: an immediate is the smallest form, a memory operand disp32, and since 0.45.32 `[rel L]` an absolute disp32 one byte longer, which nasm 3.02 does not do; an instruction whose first-pass size cannot be worked out is an error, `call`, `.data`, `.rodata`, `.bss`, `extern` in `-c` objects) with the same bytes and relocations as `nasm -f elf64`, and `compiler/native/elf.c` writes the executable and the `-c` object. Inventory and plan: [DESIGN_NATIVE.md](DESIGN_NATIVE.md); the encoder itself: [DESIGN_NATIVE_X64.md](DESIGN_NATIVE_X64.md).
- On error the compiler prints `file:line:col: error: message`, followed by the source line and a caret, and exits with status 1. An error about a binary operation (`a + b`, `x < k`, `p && q`, and an expression such as `return q - k` whose value is one) points at its operator (0.45.42; before, at the last token of the right operand, so `&t - (gk + small())` pointed at the `)`), and so does an error about a number that `-O1` and `-O2` folded from one (0.45.43: `let x: u8 = 200 + (50 + 50);` gives column 21, the first `+`, at every level; 0.45.42 gave 31 at `-O2`). A message writes an operand that is an operation or a cast in parentheses, in the expression it quotes and in each form it offers (0.45.43: `'(p as u64) / k'`, `'-(p as u64) < k'`; before, `'p as u64 / k'` and `'-p as u64 < k'`). The error of a mixed sign offers `as i64` (or `as i32` in `bits 16`/`bits 32`) on the unsigned side only when that side may hold a value a signed type has: a cast of a literal of 2^63 or more gets only the conversion of the signed side (0.45.43): `let r = (0xF000000000000000 as *u8) / k;` with `k: i64` (`castdiv.lap`, line 3) gives `castdiv.lap:3:41: error: '(0xF000000000000000 as *u8) / k' mixes *u8 and i64: the division is unsigned and would read a negative k as k + 2^64; write '(0xF000000000000000 as *u8) / (k as *u8)' if k is never negative`. Where a message names such an operand outside a quoted form, it is in parentheses too (0.45.45): `... or '((p as u64) as i64) / k' if (p as u64) is below 2^63` (before, `if p as u64 is below 2^63`). The errors of a literal of 2^31 or more in `bits 16`/`bits 32` (findings 159, 160) and of an `i64` that takes a `u32` write a literal as the source wrote it, `0x90000000` (0.45.45; before, `2415919104`); the other messages write it in decimal. A file that has declared `module` prints `module:file:line:col: error: message`. The lexer runs before that declaration, so an unclosed literal has no module prefix.
- The order of the errors (0.45.30). A syntax error stops the compilation before any function is generated, so only the errors of the parser are printed then; fix them first. The errors of one function come in the order of its lines and columns: the checks that walk the whole function before its code is generated (where a frame address goes, an entry function's address) reported first, so with `let a: i64 = nope;` on line 5 and `gp = &t;` on line 6, 0.45.29 printed line 6 first. Since 0.45.30 the errors of a function are held until it is generated and printed by line. Since 0.45.31 the errors of the whole generation (every function, `data` block and `let` in a code section) are held and printed by file (in the order each first had an error), line and column: until then functions kept the order of generation, and `--flat` generates `_start` first, so with `gp = &t;` on line 5 in `keep` and `keep(nope);` on line 10 in `_start`, 0.45.30 printed line 10 first. `tests/errors/diag_order.lap`, `diag_order_flat.lap`; `enum_wild.err` and `ptr_as_int.err` changed only in that order in 0.45.30, and in 0.45.31 only the messages of programs that are refused in more than one function changed order (61 kernels with `--flat --pic`, which they do not support).

## Modules

A file with no `module` declaration stays in the flat namespace. `module`, `pub`, and `::` are contextual, not keywords. The design note is `docs/DESIGN_MODULES.md`.

`module name;` is the first declaration of the file. An item before it is `module must be the first declaration`. A second `module` in the same file is `a file has one module`. Two files in one compilation that use the same module name are `module 'mem' is already defined at file:line:col`. One file is one module; the same name in a later `-c` invocation is a different object (see below).

`pub` before `fn`, `let`, `struct`, `data`, `extern`, `packed`, `interrupt`, `syscall`, `bits`, `naked`, or `align` marks that item public. Any other item in the module is private. `pub` outside a module is `pub is only valid inside a module`, and the item stays in the flat namespace.

Inside the module, an unqualified name sees that module's items, private and public, and the builtins (`print_int`, `sizeof`, and the rest). It does not see the flat namespace or another module. Outside, and from another module, `mem::alloc` names a public item of a module this compilation loaded, by `import` or because the file was on the command line. Loading the module makes it visible to the whole compilation. `import` does not re-export names. A private item is `item 'hidden' of module 'mem' is private`. An unknown module is `unknown module 'mem'`. A missing item is `module 'mem' has no item 'name'`. The same short name may exist in two modules and in the flat namespace.

The link symbol of `mem::alloc` is `mem__alloc`. A flat declaration keeps the source spelling (`add`, `main`, `_start`). `fn main` and `fn _start` are entry points only in the flat namespace. `pub fn main` inside a module is `mod__main` and is not the entry. Two declarations that produce the same link symbol are `link symbol 'mem__add' is already used`. `__syscall_rsp` and `__syscall_user_rsp` keep those spellings.

A module struct is registered under the link spelling (`mem__Cell`). `let x: Cell` inside `mem` and `let y: mem::Cell` outside name that record. `sizeof` and `offsetof` use the same name.

A message writes a module's item as the source does, `mem::Cell`, `mem::alloc`, `mem::slot`, also inside a generic (`mem::Pair<mem::Cell>`) and inside the module itself (0.45.13; before, the link name: `mem__Cell`, `mem__Pair$1$mem__Cell`). Every message goes through one function that writes each name of a module of the program (known before the files are parsed) as `mod::item`, and each generic instance as `Box2<i64>`; the symbols in the assembly and in the object are not changed. `names.lap`, which imports a `module shapes` with `pub struct Rect` and `pub struct Pair<T>`:

```
names.lap:6:5: error: struct 'shapes::Rect' has no field 'zz'
      6 |     r.zz = 1;
        |     ^
names.lap:7:5: error: struct 'shapes::Pair<i64>' has no field 'c'
      7 |     p.c = 2;
        |     ^
2 errors, compilation failed
```

Before 0.45.13: `struct 'shapes__Rect' has no field 'zz'` and `struct 'shapes__Pair$1$i64' has no field 'c'`. The same holds for an argument (`argument 1 of 'shapes::area': expected *shapes::Rect, found shapes::Rect`), a call (`function 'shapes::twice' takes 1 argument, not 2`), a struct value (`cannot initialize 'e' of type shapes::Rect with Local`), a global (`shapes::g_total has type i64, which has no field 'x'`) and `sizeof` (`an array length uses sizeof(shapes::Rectx), and 'shapes::Rectx' is not declared`). `tests/memfix/names_use.lap` checks each of them in every mode.

One `copihue` invocation, imports included, is still one assembly unit: one ELF, or one `-c` object, or one `--flat` image. `pub` is not an ELF visibility flag. A defined function or global, private or public, is a NASM `global` in a `-c` object and a global symbol in a `--flat --elf` executable, named `mod__item` or the flat name. `--freestanding`, `--flat`, and `--boot` accept `module`, `pub`, and `import` with these rules. `import` inside `section` is still rejected. `--flat --elf` is that same unit as one ELF64 executable (see Flat binaries).

`extern name;` and `extern fn` still mean that another object defines the symbol. Without `-c`, `extern fn` is still an error. In the flat namespace the symbol is the name as written, so `tests/link` is unchanged. Inside `module mem`, `extern fn alloc` is `mem__alloc` and `extern slot` is `mem__slot`. `pub` on that `extern` decides whether another file of the same compilation may write `mem::alloc`. It does not change the NASM `extern`. The caller object declares the same `module mem` and the same `extern`, and `ld` links the two objects. `fn main` for that program is a flat file in the caller's invocation.

`tests/lang/modules.lap` imports `a`, then `b`, then `c`, with no cycle. `a::part` is 42, `b::part` is 32, and `c::part` is 12, at `-O0` and `-O2`. `c` publishes `struct Cell` and `let extra`. `a` keeps `hidden` private and calls it from `part`. `tests/errors/module_cycle.lap` is the cycle. `tests/errors/module_private.lap` is the private item. `tests/freestanding/module.lap` assembles `mfs__answer` and `call mfs__answer` and is not booted. `tests/link/parts/mod_mem.lap` is one `-c` object (`T mem__add`, `D mem__bias`, no `_start`). `mod_mem_use.lap` and `mod_mem_main.lap` are the other (`U mem__add`, `U mem__bias`, `T mem__use_it`, `T main`, `T _start`). Linked with `ld` and no libc, the program prints 42 at `-O0` and `-O2`.

### Names and symbols

A function, a global, a `data` block, a label inside one, and a code label (`label name;`) may have a name that nasm reads as one of its own words (0.45.15). In the assembly such a name is written with nasm's escape, `$name`, which nasm and the built-in assembler both read as the symbol `name`: the object file, the executable and a `-c` object hold `name`, so another object links it by that name, and `--flat`, `--boot`, `--pic`, `-c` and `--nasm` take it. The words, in any case (`AT`, `Byte` too):

- directives and standard macros: `at`, `struc`, `endstruc`, `istruc`, `iend`, `align`, `alignb`, `sectalign`, `section`, `segment`, `absolute`, `extern`, `global`, `common`, `static`, `required`, `bits`, `use16`, `use32`, `use64`, `default`, `cpu`, `float`, `incbin`, `org`, `times`, `osabi`, `equ`;
- sizes: `byte`, `word`, `dword`, `qword`, `tword`, `oword`, `yword`, `zword`;
- operators and prefixes: `seg`, `wrt`, `rel`, `abs`, `strict`, `nosplit`, `near`, `far`, `short`, `to`, `ptr`, `lock`, `rep`, `repe`, `repne`, `repz`, `repnz`, `o16`, `o32`, `o64`, `a16`, `a32`, `a64`, `xacquire`, `xrelease`, `bnd`, `nobnd`, `wait`;
- registers: `al` to `rdi` (8, 16, 32 and 64 bits, `spl`, `bpl`, `sil`, `dil`), `cs`, `ds`, `es`, `fs`, `gs`, `ss`, `segr6`, `segr7`, `r8` to `r31` with or without `b`, `w`, `d`, `xmm0` to `xmm31`, `ymm0` to `ymm31`, `zmm0` to `zmm31`, `cr0` to `cr31`, `dr0` to `dr31`, `k0` to `k7`, `st0` to `st7`, `mm0` to `mm7`, `tr0` to `tr7`, `tmm0` to `tmm7`, `bnd0` to `bnd3`;
- a name that starts and ends with `__` (`__LINE__`, `__FILE__`: nasm's predefined macros).

That list is what nasm 3.02 refuses or warns about as a label, a `call` target, a memory operand or a `dq` value, with `-f elf64` and `-f bin` (`org` only in a flat image). Every other name, instruction mnemonics included (`add`, `mov`, `call`), is written as before, so the assembly of a program without such names does not change. A `data` operand that names one (`dq at`) is written `dq $at`. Text inside `asm("...")` is copied as it is: write `$at` there yourself. A name in a module is `mod__item`, which is never one of these words. `tests/lang/nasm_names.lap` calls `at`, `struc`, `byte`, `dword`, `abs`, `section`, `global`, `times`, `org` and `rax` and uses the globals `rel`, `seg`, `gs` and `default`; `tests/memfix/kernel_ptr_array.lap` adds a `data` block `abs` holding `dq at` and a label `times`, under QEMU.

Before 0.45.15 such a name was written as it is. nasm refused it (`--nasm`, `--flat`, `--boot`, `-c --nasm`): `` `%$member': context stack is empty `` for `at`, `label, instruction or prefix expected at start of line, found `byte'` for `byte`, `rel` or `rax`, `expression syntax error` for `times` and a global `word`, `invalid 64-bit effective address` for a global `gs`, and it warned for `ptr`. The built-in assembler took most of them, but not a call to `byte` or `dword`, and fell back to nasm with `the built-in assembler does not take this program (line 140: operand: : 'call byte'); falling back to nasm and ld`.

## Lexical structure

- Comments: `// to end of line`.
- Identifiers: `[A-Za-z_][A-Za-z0-9_]*`.
- Keywords: `fn let mut if else while for return struct`. `break` and `continue` are statements. `enum` and `match` are not keywords.
- `packed`, `interrupt`, `syscall`, `volatile`, `align`, `bits`, `naked`, `data`, `import`, `section`, `extern`, `module`, `pub`, `unsafe`, `enum`, and `match` are contextual words, not keywords. `in` is contextual in `for name in`. `..` is the range token in `for i in a..b`. `::` is the module qualifier (`mem::alloc`) and is not a keyword. `packed struct`, `interrupt fn`, `syscall fn`, `let volatile`, `*volatile`, `align(64) struct`, `align(64) field: T`, `align(64) let`, `bits 16 naked fn`, `data name { ... }`, `import "path.lap";`, `section "name" { ... }`, `extern name;`, `extern fn`, `module name;`, `pub fn`, `unsafe { ... }`, `enum Name { ... }`, and `match e { ... }` use them. A variable may still be named `syscall` (a function may not since 0.45.17: `syscall` is a built-in function, see Built-in names), and a function or variable `volatile`, `align`, `data`, `import`, `section`, `extern`, `module`, `pub`, `unsafe`, `enum`, or `match`. `match(1)` with no `{` after the call is still a call. `=>` is `=` followed by `>`. `align(N)` as a statement is an error. `module` opens a module only when the next token is an identifier and the one after that is `;`. `unsafe` opens a block only when the next token is `{`.
- Integer literals: decimal `42`, hex `0xFF`, binary `0b1010`, with optional `_` separators (`1_000_000`). A literal is 64 bits. Hex and binary keep their 64 bits, so `0xFFFFFFFFFFFFFFFF` is -1 and `0xFFFF800000001000` is a negative `i64` (an address). A decimal literal is at most 9223372036854775807 (and `-9223372036854775808`, the smallest `i64`). Since 0.45.38 a larger one is an error, and so is any literal past 64 bits; before, each wrapped with no message (`99999999999999999999` was -1, and a binary literal of 64 digits was cut at 63 characters; finding 135). `litbad.lap`, with `let mask: i64 = 18446744073709551615;`, gives:

  ```
  litbad.lap:2:21: error: integer literal 18446744073709551615 does not fit in i64 (at most 9223372036854775807); write its 64 bits in hex: 0xFFFFFFFFFFFFFFFF
        2 |     let mask: i64 = 18446744073709551615;
          |                     ^
  1 error, compilation failed
  ```

  Fix: the hex the message names. `litok.lap`, with `let mask: i64 = 0xFFFFFFFFFFFFFFFF;` and `print_int(mask); println("");`, prints `-1`. Past 64 bits the message is `integer literal 99999999999999999999 does not fit in 64 bits`. Since 0.45.39 a literal written as 2^63 or more (hex or binary) is its 64 bits also for a `u64`: `let x: u64 = 0xFFFFFFFFFFFFFFFF;` compiles (also as an argument, in a comparison and as the value of a `const`), and `print_int((x >> 60) as i64); println("");` prints `15`. Before, it was `expected u64, found integer literal -1` (finding 136). A narrower destination names the literal as written: `let w: u32 = 0xFFFFFFFFFFFFFFFF;` is `u64bad.lap:2:18: error: expected u32, found integer literal 0xFFFFFFFFFFFFFFFF`; fix: a literal that fits, or `0xFFFFFFFFFFFFFFFF as u32`. `-1` is not a `u64` (`-1 as u64` is). `9223372036854775808` (2^63) is accepted only right after a unary minus, as the smallest `i64` (0.45.39; before, the literal alone was that value too, with no message): `let low: i64 = 9223372036854775808;` is `litmin.lap:2:20: error: integer literal 9223372036854775808 does not fit in i64 (at most 9223372036854775807); write -9223372036854775808 for the smallest i64, or its 64 bits in hex: 0x8000000000000000`, also after a binary minus or in parentheses; fix: `-9223372036854775808` (`print_int(low + 1); println("");` prints `-9223372036854775807`). Tests: `tests/lang/u64_literal.lap`, `tests/errors/memfix_literal_u64.lap`, `memfix_literal_min.lap`. Tests: `tests/errors/memfix_literal_range.lap`, `tests/lang/literal_edges.lap` (prints `-1`, `-1`, `-1` and `1`, each on its line).
- Character literals: `'A'`, and escapes `'\n' '\t' '\r' '\0' '\\' '\''`. Their value is an integer.
- String literals: `"..."` with the escapes `\n \t \r \0 \\ \" \'`. A string literal's value is a pointer to NUL-terminated bytes in the data section. In a `str` or `[]u8` destination it is that slice: the pointer and the decoded length, not counting the extra NUL (see Strings). `str` is a builtin type name, not a keyword. A variable may be named `str`.

## Types

| Type | Size in memory |
|---|---|
| `i8`, `u8` | 1 byte |
| `i16`, `u16` | 2 bytes |
| `i32`, `u32` | 4 bytes |
| `i64`, `u64` | 8 bytes |
| `*T` | pointer, 8 bytes |
| `[T; N]` | fixed array of N elements of T; T is not an array (0.45.10, see Arrays of arrays) |
| `[]T` | slice: a pointer and an `i64` length, 16 bytes |
| `str` | the same 16 bytes as `[]u8` |
| `enum Name` | tag `i64` at offset 0, payload from offset 8, size rounded up to 8 |
| `struct Name` | fields at their real width, naturally aligned, nested structs embedded |
| `packed struct Name` | fields at their real size, with no padding |
| `[T; N]` as a field | `N * sizeof(T)` bytes, packed or not |

`i8`, `u8`, `i16`, `u16`, `i32`, and `u32` arithmetic uses that width. The result is truncated after the operator: unsigned keeps the low bits, signed sign-extends. `i64` and `u64` are still computed in 64-bit registers. An operation with a `u64` operand is unsigned in `>>` (`shr`), `/` and `%` (`div`) and `<`, `<=`, `>`, `>=` (`jb`, `ja`), and its result is a `u64` (0.45.39; before, a `u64` took the signed instructions, so with `x = -1 as u64`, `x >> 60` was -1, `x / 2` was 0 and `1 < x` was false, with no message: finding 140). A `u32` is zero-extended into 64 bits, so it compares with an `i64` as a signed value. `let x: u64 = 0xFFFFFFFFFFFFFFFF; print_int((x % 10) as i64); println("");` prints `5`. Tests: `tests/lang/u64_unsigned.lap`, `tests/memfix/kernel_u64_ops.lap`. The element type also affects loads and stores through arrays, pointers, and struct fields:
loads from unsigned types zero-extend, signed narrow loads sign-extend, and stores truncate to the field's width. Scalar locals and globals always occupy 8 bytes.

**`*p` reads the pointee's width and sign (0.45.14).** `*p` loads exactly the bytes of the type `p` points to, with the same load as an element `p[i]` (`movsx rax, byte [rax]` for `i8`, `movzx rax, word [rax]` for `u16`, `movsxd rax, dword [rax]` for `i32`, `mov eax, [rax]` for `u32`), whatever gives the pointer: a name, `*(p + k)` (`k` is in bytes), `*f(x)`, `*(a as *u8)`, the last level of `**pp`, volatile or not (volatile only adds the `  ; volatile` mark). A pointer, an `i64`/`u64` and a struct pointee read 8 bytes, and so does an address with no pointer type (an integer, a register, a parameter without `: T`). With `b: [i8; 4] = [-1, 5, 7, 9]`, `w: [u16; 4] = [65535, 1, 2, 3]`, `p: *i8 = &b[0]` and `q: *u16 = &w[0]`, this prints `-1`, `65535`, `1`, `-1` and `4`, each on its line (`first` is `fn first(p: *i8) -> i8 { return *p; }`):

```copihue
print_int(*p);
println("");
print_int(*q);
println("");
if (*p == -1) { print_int(1); }
println("");
print_int(first(p));
println("");
let v: i64 = *p;
print_int(v + *(p + 1));
println("");
```

Before 0.45.14 a non-volatile `*p` was a 64-bit load: `print_int(*p)` printed the four bytes of `b` and the four after them as one number (151455231 when those were zero), `*q` printed 844433520197631, `*p == -1` was false, `first(p)` returned the 8 bytes, and so did `let v: i64 = *p` and an argument; only a sum given to a wider destination cut `*p` to its type. A load of 8 bytes from a 1-, 2- or 4-byte object also read memory that is not the object, past the end of a buffer or of a mapped page. A narrow sum of `*p` compared with something as narrow is the error of Type checking (`*p + *p == -2` with `p: *i8`: `'*p + *p' is computed as i8 in this comparison and can wrap around; write '((*p + *p) as i8)' to compare the wrapped value, or '*p as i64 + *p' for the exact value`); write `*p as i64 + *p == -2` for the exact sum. `sizeof` reports the type's width, not that slot. `sizeof` of a `[]T` is 16. `sizeof(str)` is 16. `sizeof` of an `enum` is the value size (`Option` with `Some(i64)` is 16, a nullary enum is 8).

**`*e = v` stores the pointee's width (0.45.36).** The store is the read's twin: through any typed pointer (`*(q + 1) = v`, `*h.p = v`, `*ps[1] = v`, `**pp = v`, `*f(x) = v`) it writes exactly the pointee's bytes (`mov byte [rbx], al` for a `u8`, `mov word [rbx], ax` for a `u16`), keeps the `; volatile` mark of a `*volatile T`, and checks the value against the pointee as `*p = v` does (`*(q + 1) = 300` with `q: *u8` is `expected u8, found integer literal 300; u8 holds 0 to 255: write a value in that range, or '300 as u8' for its low 8 bits (44)`). An address with no pointer type (`*(rbp + 136) = x`) has no pointee: 8 bytes, or 4 in `bits 16`/`bits 32`; a cast says the width (`*(0x1000 as *u32) = v`). Before 0.45.36 only a call took the pointee's width; any other pointer expression stored 8 bytes (`mov [rbx], rax`), over the bytes after a narrow pointee, with no message (finding 125). With `zone: [u8; 4]`, `q: *u8 = &zone[0]` and `zone[2] = 9`, `*(q + 1) = 7` leaves `zone[2]` at 9.

## Slices

`[]T` is the easy level: the compiler checks the index. The explicit level is `unsafe { ... }` or `s.ptr[i]`, and that is what kernel code uses. The design note is `docs/DESIGN_SLICES.md`. `[T; N]` is still the fixed array. A pointer index is still unchecked.

```copihue
let buf: [i64; 4] = [10, 20, 30, 40];
let s: []i64 = buf;       // pointer to the first element, length 4
let n: i64 = s.len;       // 4
let p: *i64 = s.ptr;      // the pointer, without the length
let t: []i64 = slice(p, n);
```

The pointer is at offset 0 and the length is at offset 8. `T` is an integer, a pointer, or a struct, the same types `[T; N]` allows. `[][]T` and `[][T; N]` are `a slice element must be an integer, a pointer, or a struct`. `[ []T; N ]` is `a slice cannot be an array element`. A struct field may be a slice and a function may return one (0.45.0; see Returning and storing a slice below). In `bits 16` and `bits 32`, `[]T` is `[]T is a 64-bit value`.

`s.ptr` is `*T` and `s.len` is `i64`. Both are readable. Assigning either is `slice field 'ptr' is read-only` or `slice field 'len' is read-only`.

`let s: []T = arr` converts a local or global `[T; N]` of the same element type. Another slice is copied (pointer and length). `let s: []T = slice(p, n)` builds one from a `*T` and a length. The pointer is not checked. A negative literal is `negative slice length`. In a hosted program, and with `--checked`, a negative length that is not a literal writes `negative slice length` and exits with code 1. `--freestanding`, `--flat`, and `--boot` without `--checked` store that length as it is. A different element type is `expected []i64, found [u8; 4]`. Any other initializer is `a slice is initialized from an array, a slice, or slice()`. `let s: []T;` with no initializer is a null pointer and length 0. `s = t` copies the 16 bytes. `slice()` on a global is `slice() initializes a local []T`.

A parameter `s: []T` is the address of those 16 bytes. The callee copies them, the same way a struct is passed by value. The caller passes a slice. The conversion from an array is the `let`. An array parameter is `an array parameter is a pointer or a slice; use *T or []T`.

`s[i]` compares `i` as an unsigned integer with the length. A negative index fails. On failure the program writes `index out of range` and a newline to file descriptor 2 (syscall 1) and exits with syscall 60 and code 1. There is no libc. That is the hosted default, at `-O0` and at `-O2`. `--freestanding`, `--flat`, and `--boot` do not insert it. `--checked` asks for it in those modes, and also turns on the local-array check; there a failed check is `ud2`, not the text and the exit (0.45.9, see Bounds traps in a kernel). `s[i] = v` uses the same rule. When `T` is a struct, `s[i]` is the element's address, and `s[i].field` writes that field.

`unsafe { ... }` is a block. Inside it, `s[i]` and a local-array index do not trap. Types are still checked. `s.ptr[i]` is a pointer index and never checks, hosted or freestanding.

`for x in e { }` requires a slice or an array. Anything else is `for in expects a slice or an array`. It lowers to a `while` from 0 to the length, and the element load is not checked: the index is the loop index and it only grows by one. `for x in` of a struct element is `for in of a struct element; index the slice`. `for i in start..end { }` is a `while` from `start` up to but not including `end`. `i` is `i64`. `for (init; cond; step)` is unchanged. `continue` still runs the increment.

The check of `s[i]` is omitted when `start` is the literal `0`, `end` is `s.len`, and the body does not assign `i` or the slice. `a[i]` in `for i in 0..N` is omitted when `N` is a literal, the array has at least `N` elements, and the body does not assign `i`. Another index, a shorter array, or an assignment of `i` keeps the check. This holds at `-O0` and at `-O2`. It does not use the hosted `-O2` `while` proof.

There is no capacity, no `append`, no `[][]T`, and no check of a pointer that is not a slice, nor of a view outliving what it views (except the returns refused below). A `vec` (below) is a different value: it has a capacity, and it is not a slice.

### Returning and storing a slice

`fn f(...) -> []T` and `-> str` (0.45.0) return the 16 bytes through the hidden pointer of an enum or a struct: the caller passes the destination in `rdi`, the real arguments move to `rsi` through `r9` and then `[rbp+16]`, and `rax` holds the destination on return (see Returning a struct). `return` takes a slice, a slice parameter, a global array or slice, a literal, a range (`s[i..j]`), `slice(p, n)`, a slice field, or a call that returns the same slice, which writes straight to the caller's destination. Another element is `expected []i64, found []u8`, an integer is `return value: expected []u8, found i64`, `return;` is `return needs a '[]u8' value`. Off the end without `return`, the destination is a null pointer and length 0. The caller receives it in `let s: str = f()` (written in place), `s = f()`, an argument, `f().len`, `f().ptr`, `f()[i]` (read and store, checked like a local), `print(f())`, `for x in f()`, and `==`. Since 0.45.27 `let s = f()` without a type, of a function, a method or a generic, is that slice, written in place as with a type (before, `a slice must be declared as []u8`; see Untyped let of a slice call); a returned slice used as a scalar is `a slice is not a scalar; read .ptr or .len`. The same modes as a struct return: not from `naked`, `interrupt`, `syscall`, `bits 16`/`bits 32` or `ms64`.

What comes back is a view. A view of the callee's frame is refused where the compiler can see it: `return a` with `a` a local array is `a slice of local array 'a' cannot be returned; the array ends with the function`; a slice local that viewed a local array, a local `vec` or `&local` (directly, through a range, or through another slice local) is `'s' views memory of this function (a local array, a local vec, or the address of a local) and cannot be returned`; `return slice(&x, 1)` is `this slice views memory of this function (...) and cannot be returned`. Not seen, and so compiled: a view stored in a struct field or a global and returned later, and `slice(p, n)` with `p` a pointer local that points into the frame. A literal lives in the data section and is fine.

A struct field may be `str` or `[]T`: 16 bytes, pointer at 0 and `i64` length at 8, aligned to 8 (1 in a `packed struct`). `struct Tok { kind: i64, text: str, line: i32 }` is 32 bytes with `text` at 8 and `line` at 24. On a local, a parameter, a global, an array or slice element, a nested struct, `p.f` and `p->f` through a pointer, and the struct a call returns: `t.text.len`, `t.text.ptr`, `t.text[i]` (read and store, checked like a local), `t.text[i].f` for a struct element, `t.text = e` for any `e` that `let s: str = e` accepts, `Tok { text: s }`, `let s: str = t.text`, passing it to a `str` parameter, returning it, `print(t.text)`, `for c in t.text`, and copying the whole struct (assignment, by value, return). The view is copied, not the bytes. `t.text.len = 3` is `slice field 'len' is read-only`, `t.text + 1` is `a slice is not a scalar; read .ptr or .len`, `volatile s: str` is `volatile cannot apply to a slice`, and an enum element is `a slice element cannot be an enum`. `[str; N]` is still `a slice cannot be an array element`, and a `vec` field and a `str` enum field are still refused.

`==` and `!=` between a `str`/`[]u8` field or a call that returns one and another `str`/`[]u8` (a name, a field, or a call) compare the length and then the bytes, like two names. With no name to lower, the compare calls `__slice_eq`, a routine the compiler emits once, only when the program uses it; it stops at the first difference and is not constant time. `t == u` between two structs is unchanged: it compares their addresses, not their fields (see Type checking).

### Untyped let of a slice call (0.45.27)

`let s = f();` without a type, where `f` is a function, a method or a copy of a generic that returns `str` or `[]T`, makes `s` that slice: the call writes into it, and the code is the one of `let s: str = f();` (the same `-S` at `-O0` and `-O2`). It is the rule of a struct (`let p = make()` takes the struct the call returns). 0.45.26 refused it (`a slice must be declared as []u8`), and for a method each use of `s` added an error (`s has type untyped, which has no field 'len'`, `cannot index 's'`). With `let gbuf: [u8; 5] = [104, 101, 108, 108, 111];`, this prints `hel` and `3`, each on its line:

```
trait Nm { fn nm(a: Self) -> str }
impl Nm for i64 { fn nm(a: Self) -> str { return slice(&gbuf[0], a); } }

fn main() -> i64 {
    let k: i64 = 3;
    let s = k.nm();
    print(s);                    // hel
    println("");
    print_int(s.len);            // 3
    println("");
    return 0;
}
```

Without a call, a slice local is still declared with its type, and a slice is not given to a `let` of another type. With `fn word() -> str { return "abc"; }`, `let s: str = word(); let a = s;` is `a slice local is declared with its type: write 'let a: []u8 = ...;' (a let without a type takes a slice only from a call that returns one)`, and `let n: i64 = word();` is `expected i64, found []u8; to keep the slice declare 'let n: []u8', or read .ptr or .len` (0.45.26 said `a slice must be declared as []u8` for both). Since 0.45.29 a pointer local gives the same single error: `let p: *u8 = s;` is `expected *u8, found []u8; to keep the slice declare 'let p: []u8', or read .ptr or .len` (0.45.28 also said `a slice is not a scalar; read .ptr or .len`; `tests/errors/slice_ptr_let.lap`). In `-O2` such a `let` of a method is not given a register, as a struct one is not. `tests/errors/sret_slice_use.lap` lost its `let a = palabra();` line, which compiles now. Tests: `tests/lang/slice_let_call.lap`, `tests/errors/memfix_slice_let_untyped.lap`.

## Strings

`str` is the spelling of `[]u8`. It is not a keyword and not a distinct layout. The design note is `docs/DESIGN_STRINGS.md`.

```copihue
let s: str = "hola";
let n: i64 = s.len;     // 4
let c: i64 = s[0];      // 104
let t: str = s[1..3];   // "ol"
```

A literal `"..."` in a `str` or `[]u8` destination stores the label and the decoded length. That length counts an interior NUL (`"a\0b"` has length 3) and does not count the extra NUL the compiler still appends so `.ptr` stays a C string. `let p = "..."` and a `*u8` destination stay the pointer. `print("...")` stays the literal path. A global `let s: str = "..."` is the same two qwords. `slice()` on a global is still `slice() initializes a local []T`. A literal in any other slice element is `expected []i64, found str`.

`s.len` is `i64`. `s.ptr` is `*u8`. Assigning either is the existing read-only field error. `s[i]` is the slice check (`index out of range`, exit 1). `s.ptr[i]` and `unsafe { s[i] }` do not check. Hosted code checks. `--freestanding`, `--flat`, and `--boot` check only with `--checked`. A store through `s[i]` is the same store as a `[]u8`. The literal's bytes live in the data section and are writable.

`a == b` and `a != b` compare length and then bytes, when both operands are names of a `str` or a `[]u8` (`let` or a parameter), and since 0.45.0 also when one is a field or a call (see Returning and storing a slice). Before the frame, that is the `if` and the `for i in 0..a.len` a programmer would write. There is no `memcmp`. `return a == b` returns 0 on the first difference and 1 when the bytes match. `let x = a == b` and `if (a == b)` store that 0 or 1. A compare in a `while` condition is `'==' on str in a while condition needs a local` (the operator is the one written). Comparing a slice with a scalar is still `a slice is not a scalar; read .ptr or .len`. A `[]i64` is not compared by content. A function may have any number of `str` names in scope (0.45.32 kept 128, and `==` on the 129th was refused with `a slice is not a scalar; read .ptr or .len`, which did not say why; `tests/lang/str_many_locals.lap` has 130).

`s[i..j]` is a local slice: pointer `s.ptr + i` and length `j - i`. `j` is exclusive. The check is unsigned `i <= j` and `j <= s.len`. An empty range and `j == s.len` are legal. Failure is `index out of range`. The element is an integer or a pointer (`a substring element must be an integer or a pointer`). A different element type is `expected []u8, found []i64`. A base that is not a slice is `a substring needs a slice`. `s[i..]` is `a substring needs a start and an end`. A `let` of that range also reports `a slice is initialized from an array, a slice, or slice()`. Using the range as a scalar is `a substring is a slice; bind it with let`. Assigning it is `a substring is not a place`. A global substring is `a substring initializes a local str`. Since 0.45.0 a range may also be the value of a `return` from `-> str` and of a `str` field (see Returning and storing a slice).

`print(s)` and `println(s)`, when `s` is a `str` or a `[]u8`, are `write(1, s.ptr, s.len)`. `println` then writes the newline. The syscall uses the length. It does not call `__strlen` and it does not use libc. A `*u8` still goes through `__strlen`. `strlen` of a `str` is still `expected *u8`. `print` of a `[]i64` is still that error. Hosted only: freestanding stays `'print' needs the hosted runtime`.

A parameter `s: str` is the address of the 16 bytes. The callee copies them, the same as `[]u8`. Two `-c` objects link that function by its name (`slen`). `sizeof(str)` is 16 when no symbol hides the name. `sizeof(s)` on a slice value is 16. `fn f<str>` is `type parameter 'str' hides a builtin type`.

There is no UTF-8, no `String`, no format string, no interpolation, no capacity, and no `append`. An enum field cannot be a `str`, so `Result` does not carry one: the text stays in the `str` (since 0.45.0, also a `str` field of a struct) and the `Result` carries an integer or a pointer. `vec` is not rewritten. `bits 16` and `bits 32` stay `[]T is a 64-bit value`.

`tests/lang/str.lap` prints 5, 104, 1, 0, 0, 1, 3, `ell`, `hello`, 0, 0, `hello`, `via`, 0, 1, 3, 2, 2, 1, 16, 16, 2, and 1 at `-O0` and `-O2`. `tests/lang/str_oob.lap` and `tests/lang/str_range_oob.lap` write `index out of range` and exit 1. `tests/flat/str.lap` is the same image at both levels and is not booted. Two `-c` objects link `slen` (`T slen` on the definition, `U slen` on the use) and print 5. `examples/words.lap` counts words in a `str` and returns `Result<i64, i64>`: `one two three` is 0 then 3, `  hi  ` is 0 then 1, an empty string is 0 then 0, `tab` plus a tab is 1 then 3, the prefix `one` is printed, and the three comparisons are 1, 1, and 0.

## Vectors and owning pointers

`vec` and `own` are contextual, not keywords. `vec` is a type only when the next token starts a type (`*`, `[`, or a name). `own` is a type only when the next token is `*`. A parameter or a local named `vec` stays a name. Both forms are hosted locals. `--freestanding`, `--flat`, `--boot`, `bits 16`, `bits 32`, `naked`, `interrupt fn`, and `syscall fn` reject them (`vec is hosted-only`, `an owning pointer is hosted-only`).

```copihue
let v: vec i64;
vec_push(v, 7);          // returns the new length, 1
let n = v.len;           // 1
let c = v.cap;           // 4 after the first growth
let p: *i64 = v.ptr;
let q: own *i64 = malloc(8);
*q = 1;
```

`let v: vec T` is 24 bytes: a pointer at offset 0, an `i64` length at 8, and an `i64` capacity at 16. It starts empty (a null pointer, length 0, capacity 0). An initializer is `a vec starts empty`. `T` is an integer (`i8`/`u8`/`i16`/`u16`/`i32`/`u32`/`i64`/`u64`), a pointer, or a struct the program defines. A name that is none of those is `a vec element must be an integer, a pointer, or a struct`. A slice, an array, another `vec`, or `own *T` is `a vec element cannot be a slice, an array, a vec, or an owning pointer`.

`vec_push(v, x)` appends one element and returns the new length as `i64`. The first growth allocates 4 elements with `mmap` (no libc) and stores the payload size in the 8 bytes before the user pointer. Later growth doubles the capacity and extends that mapping with `mremap` (`MREMAP_MAYMOVE`, syscall 25). The header is rewritten with the new payload size, so `free` is still `munmap` of those bytes. If there is no buffer yet, or `mremap` returns a negative result, growth allocates a new buffer, copies the old bytes with `rep movsb`, and `free`s the old buffer. If that allocation fails (any negative result of `mmap`; until 0.45.31 only -1, so a failure with `-errno` wrote to that address and died), the program writes `out of memory` and a newline to file descriptor 2 and exits with code 1. `v` must be a local `vec` (`vec_push() takes a local vec`). The value is checked against `T`. A struct element is copied from an addressable value: a local, an index, or a field. The new slot is `ptr + len * sizeof(T)`, not a checked index. A struct literal has no address (`cannot copy this struct value`).

`v[i]` and `v[i] = x` use the slice rule: the index is compared as an unsigned integer with the length, and failure writes `index out of range` and exits 1. A struct element is the address of that element, so `v[i].field` reads the field. `v.ptr[i]` is a pointer index and is not checked. `v.ptr` is `*T`, `v.len` is `i64`, and `v.cap` is `i64`. Assigning any of them is `vec field '...' is read-only`. A slice has no `cap` (`slice has no field 'cap'`). Using the `vec` itself as a scalar is `a vec is not a scalar; read an element, .ptr, .len, or .cap`. `v = e` is `a vec cannot be assigned`. `&v` is `a vec has no address`.

`let s: []T = v` copies the pointer and the length into `s`. `s` does not own the buffer. The `vec` still frees it. The copy is the bytes at that `let`: a later `vec_push` that reallocates, or the drop of `v`, leaves `s` dangling. There is no lifetime check. A different element type is `expected []U, found vec T`. `for x in v` makes the same copy at the start of the loop, into a temporary that does not own the buffer. A `vec_push` inside the loop is not visible to that copy. `for x in` of a struct element is `for in of a struct element; index the slice`.

`let p: own *T = e` is a pointer local. The block that declares it calls `free` on it when the block ends. `return`, `break`, and `continue` do the same before they leave. `free` of a null pointer does nothing. A `let` with no initializer stores null, so its drop is that no-op. After a drop the slot is set to null, so a second drop of the same slot is also a no-op. The pointer stays on the stack: the register planner does not keep it in a register across the hidden `free`.

Copying one owning pointer into another is `an owning pointer cannot be copied`. `p = e` is `an owning pointer cannot be reassigned` (it does not free the old pointer and install a new one). `&p` is `an owning pointer has no address`. Passing `p` to a `*T` parameter borrows it: the slot is not cleared, the callee must not `free` it, and the owner still does. `let q: *T = p` is the same borrow. Storing a raw `*T`, or `malloc`, into a new `own *T` adopts it; only that owner frees it.

`fn take(p: own *T)` is an owning parameter. The callee frees it when `take` returns. The argument must be an owning local or a call that returns `own *T` (`an owning parameter takes an owning pointer`). After the pointer is in the argument register, the caller's slot is set to null, so the caller's drop is `free` of null. The same owner in two arguments of that call is `an owning pointer cannot be moved twice`, including a borrow beside the move. An indirect call does not move.

`fn give() -> own *T` returns an owning pointer. `return p`, when `p` is an owning local, loads it and then stores null, so `give`'s drop does not free it. The caller must move that result into `own *T`: `let q: own *T = give()`, or `take(give())`. `let q: *T = give()`, `q = give()`, a discarded `give();`, and passing `give()` to a `*T` parameter are `an owning pointer must be moved into 'own *T'`. `return p` from a function that is not `-> own *T` is still `an owning pointer cannot be returned`. `return malloc(8)` from `-> own *T` adopts the pointer. A global, a struct field, and `-> vec T` stay rejected (`an owning pointer must be a local`, `a vec must be a local`, `a vec cannot be returned`). `own` not followed by a pointer is `own applies to a pointer`.

## Enums

`enum` and `match` are contextual, not keywords. The design note is `docs/DESIGN_ENUMS.md`. An enum is a sum type: a tag and a payload, stored in a local, a parameter, a global, or a struct field. There is no heap and no libc. The same lowering works in hosted code, `--freestanding`, and `--flat`.

```copihue
enum Option { None, Some(i64) }
enum Pair { Empty, Both(i64, i32), Byte(u8) }

fn take(o: Option) -> i64 {
    return match o {
        None => 0,
        Some(n) => n
    };
}
```

`Option` is not a compiler type. The program writes the enum. A variant has zero or more fields. A field is an integer or a pointer (`*T`, including `*volatile T`). Anything else, including `own *T`, a slice, an array, a `vec`, or another enum, is `an enum field must be an integer or a pointer`. `None()` in the definition is `variant 'None' has no fields; omit the parentheses`. An empty enum is `an enum needs a variant`. A repeated name is `variant 'Some' is already defined`. More than 16 fields is `variant '...' has too many fields`. A payload past 4096 bytes is `variant '...' is too large`.

The tag is an `i64` at offset 0. Tags are the source order, starting at 0; a duplicate name is not given a tag. The payload starts at offset 8. Each field is aligned to its width. The value size is rounded up to 8. `sizeof(Option)` for `None` and `Some(i64)` is 16. Three nullary variants are 8. `Both(i64, i32)` puts the `i64` at 8 and the `i32` at 16, and that enum is 24 bytes when a later variant does not need more.

`Option::None` and `Option::Some(7)` write a local: the slot is zeroed, then the tag and the fields are stored. A narrow field is truncated. `let x = Option::Some(1)` and `let x: Option = Option::Some(1)` have that enum type. `let o: Option;` with no value is `an enum local needs a value`. `let volatile` on an enum is `volatile cannot apply to an enum`. `x = y` copies the bytes when both sides are the same enum. A different enum is `expected Option, found Color`. `Option::Some()` is `variant 'Some' takes 1 field, not 0`. `Option::None()` is `variant 'None' has no fields; omit the parentheses`. `Option::Nope` is `enum 'Option' has no variant 'Nope'`. A field of the wrong type is the usual check (`expected i64, found *u8`).

A parameter `o: Option` is passed by address and copied, the same way a struct is. The callee's assignment does not change the caller. Passing the same enum twice is another copy, not a move. `take(Option::Some(7))` fills a temporary of that size and passes its address. A global, a field, and a call that returns the enum do the same: the call writes a temporary, then that address is the argument. Using the enum as a scalar is `an enum is not a scalar; match it`. Indexing it is `cannot index 'o'; match it`.

`fn make(n: i64) -> Option` returns the enum through a hidden caller pointer in `rdi`, not through `rax:rdx`. `Color` is 8 bytes, `Option` is 16, and `Pair` is 24, so one ABI covers every size. The callee stores `rdi` in an anonymous frame slot and writes the bytes through that pointer. After the drops, `rax` holds the address. The caller reads the slot. Real parameters shift: the first five use `rsi`, `rdx`, `rcx`, `r8`, and `r9`, and the sixth is at `[rbp+16]`. `make(4)` therefore sees `4` in `rsi`. `let x = give()` sets the destination to `x`. `return give()` forwards the caller's hidden pointer. A discarded `give();` is an error (an enum with variants `Ok(T)` and `Err(E)` since 0.45.17, any enum since 0.45.25), and `let _ = give();` drops one on purpose, in a temporary (see A discarded enum). A different enum is `expected Option, found Color`. `return o` from `-> i64` is still `an enum cannot be returned`, and the caret is on `return`. An indirect call is `an indirect call cannot return an enum`, and since 0.45.25 the address of a function that returns an enum is an error (see Function pointers). `bits 16`, `bits 32`, `naked`, `interrupt fn`, and `syscall fn` cannot return an enum. Hosted, `--freestanding`, and `--flat` 64-bit functions can.

`match e { Arm => expr, ... }` is an expression. The arm is an expression, or a block whose last statement is an expression. `e` is a local, a parameter, a global, or a field of enum type, including `p->field` when `p` points at a struct. `match Option::Some(1)`, `match give()`, and `match *p` of a pointer to the enum are `match needs a local enum`. `&o` is the address of the bytes; matching through that pointer is not supported. Each variant appears once (`variant 'Some' is already matched`). A variant of another enum is `variant 'Color::Red' is not in 'Option'`. One diagnostic names every missing variant, and the caret is on `match`: `match does not cover 'None', 'Other'`. The pattern's field count must match the variant (`variant 'Some' takes 1 field, not 0`). Bindings are new locals of that arm and may hide an outer name. Two bindings of the same name in one arm are `redeclaration of '...' in the same block`.

`_` covers every variant that is left and skips `ud2`. `Option::_` is `'_' is not a variant` and does not cover. `_(x)` and `_()` are `'_' has no fields` and do not cover. A second `_` is `'_' is already matched`. An arm after a well-formed `_` is `arm after '_' is unreachable`. A block arm whose last statement does not yield a value is `match arm block needs a result`, and the caret is on `{`.

At `-O0`, and in `--freestanding` and `--flat`, a local is still `cmp qword [rbp+off], tag` / `jne` to the next arm. Hosted `-O2` loads the tag once (`mov rbx, [slot]`) and each arm is `cmp rbx, imm` / `jne`. The arm body may clobber `rbx`; that path jumps to the end, so the next compare is reached only by `jne`. A global is `mov rbx, [name]`. A field through a pointer is one `mov rax, [rbp+slot]` and `mov rbx, [rax+off]`. The field is still spilled to a new slot and reloaded. Each field uses `movzx`, `movsx`, or `movsxd` when it is narrower. The arm leaves a scalar in `rax`. Without `_`, a tag that matches nothing is `ud2`. A program that covers every variant does not execute it. There is no `syscall`.

Hosted `-O2` does not put an enum, an enum parameter, or an enum return in a register. That function builds a normal `rbp` frame, including a function that returns an enum, because it has to save `rdi`. The short `push`/`pop` frame has no `rbp`, and copying the tag there would write the caller's frame. `match` is treated as a stack use, so it does not get that short frame either. A short-frame caller does not call a function that returns an enum.

Arm results are scalars. Integer arms use the widest width. A literal arm is `i64`, so a match of only literals is `i64` and does not depend on source order. `let x: i8 = match c { Red => 1, ... }` is `expected i8, found i64; write '(...) as i8' for its low 8 bits`. Pointer arms must be compatible; the more volatile side wins when one direction was already allowed. Mixing a pointer and an integer is `match arm: expected ..., found ...`. An arm whose value is an enum, a struct, or a slice is `an enum is not a scalar; match it` (or the same shape of message for that value).

`let g: Option;` is a zeroed BSS global (`resb` of the enum size). Tag 0 is `None` when `None` is the first variant. An initializer is `an enum global starts at zero; assign it in a function`. `volatile` on that global is `volatile cannot apply to an enum`. Assign it from a function, then `match g`. `struct Box { o: Option, n: i64 }` is a field: assign it, copy it, return it, and match `b.o` or `p->o`. An array element is still `an enum cannot be an array element`. A slice element is `a slice element cannot be an enum`. A `vec` element is `an enum cannot be a vec element`. An enum inside `module` is `an enum must be in the flat namespace`. `bits 16`, `bits 32`, and `naked` (including 64-bit `naked`) are `an enum is a 64-bit value`. There is no `|` pattern, no guard, and no named field (`Some { x: i64 }`). Reassignment copies the bytes; it does not free anything. An owning pointer cannot be an enum field, so a variant does not drop.

`tests/lang/enum_opt.lap` prints 7, 0, 4, 14, 9, 1, 16, 24, 8, 0, 5, 8, 0, 104, 2, 40, 7, 40, and 1 at `-O0` and `-O2`. The 2 and the following 40 are `take` of an enum that is not the first local: the call keeps its own frame, and the `i64` beside it stays 40. `tests/lang/enum_use.lap` returns an `Option` (one register argument, five, and six, with the sixth at `[rbp+16]`), copies through `id`, shows that a callee assignment leaves the caller's `Some(3)` in place, matches `_` and a block arm, matches a zero global and then `Some(11)`, and matches a struct field and `p->o`. It prints 4, 15, 10, 4, 3, 3, 3, 4, 0, 8, 2, 6, 7, 0, 0, 11, 12, 12, 12, 13, 12, 1, and 14 at `-O0` and `-O2`. `tests/freestanding/enum.lap` assembles with no `syscall` at both levels and is not booted. `tests/flat/enum.lap` is the same image at both levels and is not booted. Both still return `i64`; the hidden pointer is not in that stream.

## Generics

A function or a struct may take type parameters. The compiler emits one ordinary copy for each combination the program uses. A type written in the source nests up to 64 levels of type arguments and pointers (`Wrap<Wrap<...<Cell>...>>` 64 deep builds; before 0.45.50, 33 levels were "untyped"); a deeper one is `type arguments nested more than 64 levels deep (each '<...>' and each '*' inside one is a level)`, and an instance that makes a type deeper than 128 levels is an error at its use. There is no dictionary and no runtime lookup. The design note is `docs/DESIGN_GENERICS.md`. `vec` is not rewritten. A generic `enum Option<T>` is described under Traits. `enum Result<T, E>` and `?` are described under Errors. The concrete `enum Option` tests are unchanged.

```copihue
fn max<T>(a: T, b: T) -> T {
    if (a > b) { return a; }
    return b;
}

struct Par<A, B> { a: A, b: B }
```

A type argument is an integer, a pointer (`*T`, `*mut T`, `*volatile T`, or a nested pointer), or a struct, including an instantiated generic struct (`Box<Par<i32, u8>>`). An enum, a slice, an array, a `vec`, or `own *T` is `a type argument cannot be a slice, an array, a vec, or an owning pointer`, or `type argument 'Option' is not an integer, a pointer, or a struct`. An unknown name is `unknown type argument 'Foo'`. `mut` is not part of the type and is not part of the symbol: `*mut i32` and `*i32` are one copy. `*volatile i32` is another.

At most eight type parameters. More is `too many type parameters`. A repeated name is `type parameter 'T' is already defined`. A builtin integer used as a name is `type parameter 'i32' hides a builtin type`. An empty `<>` is `expected a type parameter`.

The symbol is stable. `max<i32>` is `max$1$i32`. `id<*u8>` is `id$1$p$u8`. `Par<i32, *u8>` is `Par$2$i32$p$u8`. `Box<Par<i32, u8>>` is `Box$1$Par$2$i32$u8`. A digit after `$` is a count, so a struct named `p` with one argument is `p$1$i32` and `*u8` is `p$u8`. `$` is not an identifier character, so a source name cannot collide with a copy. Inside a module the link spelling wraps that name: `mem::max<i32>` is `mem__max$1$i32`. The template is not emitted and is not a symbol. The copy is. With `-c`, the object that defines the body emits `global max$1$i32`, and `extern fn max<T>` emits `extern max$1$i32` for the copy the call uses. `pub` is still source visibility. Two objects that both emit the same body still fail at `ld`. There is no COMDAT and no weak symbol.

`>>` inside a type-argument list is two `>` characters, so `Box<Par<i32, u8>>` parses. A value `x >> 2` stays a shift. `a < b` stays a comparison. `<...>` is a type-argument list only when a `>` closes it and the next token is `(` (a call), `{` (a struct literal), or `::` (`Option<i64>::Some`).

`max(a, b)` infers each type parameter from the value arguments whose types mention it. A bare `T` binds the whole argument type, including a pointer. `*T` does not match `*volatile u8` (`cannot infer type argument 'T' for 'star' from '*volatile u8'`). Two arguments that disagree are `type argument 'T' is 'i32' and 'i64' in 'max'`. A literal is `i64`, so `max(1, 2)` is `max<i64>`. No information is `cannot infer type argument 'T' for 'make'`. `max<i32>(1, 2)` fixes the type and then uses the existing argument check; a literal that fits `i32` is allowed. The wrong count is `function 'max' takes 1 type argument, not 2`. A non-generic function or a builtin is `function 'print_int' takes 0 type arguments, not 1`.

A struct is named with its arguments: `let p: Par<i32, i64>` and `Par<i32, i64> { a: 4, b: 5 }`. Omitting them is `struct 'Par' needs type arguments`. The wrong count is `struct 'Par' takes 2 type arguments, not 1`. A literal `Par { ... }` does not infer the arguments. `sizeof(Par<i32, i64>)` and `offsetof(Par<i32, i64>, b)` measure the instance, also in an array length or a `const`, where the instance is made when the length needs it (0.45.12; before, `the size of a generic type is known only after the program is read`); messages write it `Par<i32, i64>`. One whose type parameter has a trait bound is made only after the program is read, so in a length it is an error (see Constants). A field of an instantiated struct is laid out before any user struct that contains it. `*Node<T>` inside `Node<T>` is a pointer and does not recurse. A parameter `s: []T` infers `T` from the slice element. `[]T` is still not a legal type argument.

The operation is checked when the copy is generated, not on the template. `+`, a comparison, or unary `-` or `~` whose operand is a struct, an enum, or a slice is `cannot apply '+' to 'Point' in 'add<Point>'`. Pointer arithmetic the compiler already accepts stays. An integer copy keeps that width's truncation, so the bytes match a function written by hand for the same type. The diagnostic points at the template. A trait bound is a separate check on that same copy (see Traits).

The template is not code-generated. Each used combination is cloned, substituted, and emitted later. A second look at the same call finds the copy. A recursive call finds the copy already registered. The cap is 4096 copies of each kind, struct, enum and function (before 0.45.51, 64): a guard for a generic that would not end, such as `f<T>` calling `f<*T>` and `f<Box<T>>`. The next copy is `too many monomorphized copies: this would be function copy 4097, past the limit of 4096 (...)`. A copy made while the one that holds it as a field is being made goes 16 deep (`... more than 16 copies of generic structs made one inside another`); measured in 0.45.52, no program of the repository or of LapageriaOS goes past 1 there. After either error nothing else is printed (0.45.52): what follows is about the copy that was not made (`c has type untyped, which has no field 'pad'` on each use, `unknown module 'Opt<*S4097>'`, `an enum field must be an integer or a pointer`; 4097 errors for `tests/errors/generic_struct_endless.lap`), and an error that does not come from it shows once the generic ends. The copy keeps the template's `bits` and `naked`. `--freestanding` and `--flat` use the same code when the function does not need `malloc`. `_start` is still emitted first.

`tests/lang/generic.lap` prints 9, 9, 2, 3, 0, 4, 5, 2, 9, 6, 7, 8, 1, 1, 7, 5, 1, 44, 11, 8, 9, 5, 16, 8, and 4 at `-O0` and `-O2`. `tests/freestanding/generic.lap` assembles `call max$1$i32` with no `syscall` at both levels and is not booted. `tests/flat/generic.lap` is the same image at both levels and is not booted. `tests/link` also links `max$1$i32` (prints 9) and `mem__max$1$i32` (prints 7). The template is not a symbol.

## Traits

A trait is a list of method signatures. The compiler does not emit code for the trait. `impl Trait for Type` emits each method as an ordinary function. A generic function with a bound is still one monomorphized copy, and that copy calls the impl by name. There is no vtable and no runtime lookup. The design note is `docs/DESIGN_TRAITS.md`.

```copihue
trait Ord { fn lt(a: Self, b: Self) -> bool }

impl Ord for i64 {
    fn lt(a: Self, b: Self) -> bool { return a < b; }
}

fn max<T: Ord>(a: T, b: T) -> T {
    if (lt(a, b)) { return b; }
    return a;
}
```

`trait`, `impl`, `Self`, and `bool` are not keywords. `let trait = 1` is a name. `bool` is a 64-bit signed integer, the same width as `i64`. A comparison used as a value is still `i64`. `if` tests nonzero, so `print_int` of that result prints 0 or 1. A `bool` field is 8 bytes. Using `bool` as a type-parameter name is `type parameter 'bool' hides a builtin type`.

`Self` in the impl is the concrete type. The symbol is `method$Trait$Type`: `lt` of `Ord` for `i64` is `lt$Ord$i64`, and the copy calls `call lt$Ord$i64`. `T: Ord + Eq` is two bounds. Both must hold. A user function named `lt` wins over the impl, including the call written `a.lt(b)`. The template is not emitted. The call inside the copy is rewritten to the impl symbol before the frame is chosen, so hosted `-O2` uses the same slim frame as a handwritten function that calls `lt_i64`.

The bound is checked at the use, when the copy would be created. A type that does not implement the trait is `type 'Point' does not implement 'Ord'`. That message names the type and the trait, and the copy is not created. An unknown trait name is `unknown trait 'Nope'`, reported once on the template.

`a.lt(b)` is sugar for `lt(a, b)`. `p->f(a)` is `f(*p, a)`. Without `(`, `p.x` is still a field. If the name is not a user function, one impl match rewrites the call. No match on a dot call is `no method 'lt' for 'Point'`. Two matches are `ambiguous method 'lt' for 'i64'`. Zero matches without the dot stay the existing unknown-function error. `x.f::<T>()` is not accepted. A method with no parameter is not resolved: the receiver is the first argument.

A trait method has no body (`a trait method has no body`) and is not generic (`a trait method cannot be generic`). An empty trait is `a trait needs a method` and is not registered. A repeated trait is `trait 'Ord' is already defined`. A repeated impl is `type 'i64' already implements 'Ord'` and that body is not registered. A missing method is `impl 'Ord' for 'i64' is missing method 'lt'`. A signature that does not match, after substituting `Self`, is `method 'lt' of impl 'Ord' for 'i64' does not match the trait`. An extra method is `method 'eq' is not in trait 'Ord'`. A program has any number of traits, methods in a trait and impls (0.45.52; before, 32 traits, 8 methods in a trait, and 128 entries of impls where an impl and each of its methods took one, so 64 impls of one method; each one past them was another `too many impls`). `tests/lang/trait_many.lap`: 200 impls, 40 traits and a trait of 12 methods print 39800, 820 and 186.

The impl type is an integer, a pointer, or a struct. Anything else is `type 'Foo' is not an integer, a pointer, or a struct`. A slice, an array, a `vec`, or `own *T` is `an impl type cannot be a slice, an array, a vec, or an owning pointer`. A trait or an impl inside a module is `a trait must be in the flat namespace` or `an impl must be in the flat namespace`.

`enum Option<T> { None, Some(T) }` is a generic enum when the substituted field is an integer or a pointer. It is one proof. It does not rewrite the concrete `enum Option { None, Some(i64) }`, and it does not rewrite `vec`. `Option<i64>::Some(7)` and `Option<i64>::None` construct the copy `Option$1$i64`. `<...>` closes before `::` for that spelling. `sizeof(Option<i64>)` is 16: tag 8 and an `i64` payload. `fn wrap<T>(v: T) -> Option<T>` returns through the hidden pointer in `rdi`, and `let a = wrap(4)` sees the instantiated enum. `match` of a call still needs a local. A field that substitutes to a struct is `an enum field must be an integer or a pointer`, and that copy is not registered. The bare name is `enum 'Option' needs type arguments`. The wrong count is `enum 'Option' takes 1 type argument, not 2`. An enum is still not a legal type argument. Enum copies have the same cap as structs and functions (4096 of each kind, `too many monomorphized copies`).

`tests/lang/trait.lap` prints 1, 0, 1, 9, 9, 9, and 3 at `-O0` and `-O2`: `a.lt(b)`, `b.lt(a)`, `lt(a, b)`, `max(a, b)`, `max<i64>(b, a)`, a field sum, and the names `trait` and `impl` used as variables. `tests/lang/option_gen.lap` prints 7, 0, 104, 4, and 16: `Some(7)`, `None`, the first byte of `"hi"`, `unwrap` of `wrap(4)`, and `sizeof(Option<i64>)`. `tests/freestanding/trait.lap` assembles `call max$1$i64` and `call lt$Ord$i64` with no `syscall` at both levels and is not booted. `tests/flat/trait.lap` is the same image at both levels and is not booted. `_start` is still the first label: a symbol that contains `$` does not take the entry.

## Errors (`Result` and `?`)

There is no exception and no libc. The program writes the enum. `?` is the `match` below, lowered before the frame is chosen, so the bytes are the bytes of that match. The design note is `docs/DESIGN_ERRORS.md`.

```copihue
enum Result<T, E> { Ok(T), Err(E) }

fn add1(a: Result<i64, i64>) -> Result<i64, i64> {
    let x = a?;
    return Result<i64, i64>::Ok(x + 1);
}
```

`Result` is not a compiler type. `?` does not look at the enum's name. The operand must have variants `Ok` and `Err`, each with one field, and the function's `Err` field must be that same type. There is no conversion. `sizeof(Result<i64, i64>)` is 16. The return uses the hidden pointer in `rdi`. An enum field still cannot be an enum, so `Ok` cannot carry a `Result`.

`?` is postfix, tighter than `+` and `*`. Prefix `*` and `&` wrap that postfix, so `*p?` is `*(p?)`. `a??` is `(a?)?`. The operand is replaced by:

```copihue
match a {
    Ok(v) => v,
    Err(e) => {
        return Result<i64, i64>::Err(e);
    }
}
```

`Ok` is tested first. A call is not a place (`a`, `s.o`, and `p->o` are). The compiler inserts `let` immediately before the statement and matches that local. A handwritten `match` of a call still needs a local. `?` in a `while` condition is not hoisted: `'?' in a while condition needs a local Result`. A `while` body is an ordinary statement.

The arm that returns has no value, so the match type is the `Ok` payload. `let q = p?` on `Result<*u8, i64>` leaves `q` as `*u8`. A block arm that neither returns nor ends in an expression is still `match arm block needs a result`.

A statement takes any number of `?` (0.45.53; before, 64, and each one past them was `too many '?' in one statement` and `'?' needs a local Result`). `tests/lang/try_many.lap` has 80 in one statement and prints 3160 when every call is `Ok` and -1070 when the 70th is `Err`.

A function that does not return an enum is `'?' needs a Result return`. A local that is not an enum is `'?' needs a local Result`. An operand without those two variants is `'?' needs variants Ok(T) and Err(E) on 'Option'`. A different `Err` field is `error type '*u8' does not match 'i64' in '?'`. `bits 16`, `bits 32`, and `naked` stay `an enum is a 64-bit value`. `match` is still exhaustive: omitting `Err` is `match does not cover 'Err'`. An enum field is still not a slice, so `Result` cannot carry a `str`.

`tests/lang/result.lap` prints 8, -3, 9, 104, -4, and 16 at `-O0` and `-O2`. `tests/flat/result.lap` is the same image at both levels and is not booted. Two `-c` objects link `add1` (`T add1` on the definition, `U add1` on the use) and print 9. `examples/parse_result.lap` returns `Result` from a small sum parser instead of a magic integer: `12+3` is 0 then 15, `7` is 0 then 7, `12+` is 1 then 3, `12a` is 1 then 2, and an empty string is 1 then 0.

## Declarations

```copihue
let x = 5;                 // local or global, 64-bit
let mut y: i64 = 0;        // `mut` is accepted; all variables are currently mutable
let buf: [i8; 64];         // array (locals and globals)
let p: *u16 = 0xB8000;     // pointer
let v = Point { x: 1, y: 2 };

struct Point { x: i64, y: i64 }
struct Rect { a: Point, b: Point }        // nested structs are embedded

fn add(a: i64, b: i64) -> i64 { return a + b; }
fn fib(n) { return n; }             // n is i64, and so is the result
fn sum(a, b) { return a + b; }      // both parameters and the result are i64
```

- Functions take up to 16 parameters. The first six are passed in `rdi, rsi, rdx, rcx, r8, r9`. The seventh is at `[rbp+16]`, then one 8-byte slot each. A scalar return value comes back in `rax`. A function that returns an enum or a struct passes the destination in `rdi` and shifts the real arguments: five registers (`rsi` through `r9`), then `[rbp+16]`. `rax` then holds that address. See Enums and Returning a struct.
- One more parameter is one error, where the function is declared: `function 'f' has 20 parameters; the maximum is 16`; its body may name every parameter, and a call with as many arguments says nothing more. A call with another count is `function 'f' takes 16 arguments, not 17`; an indirect call with more than 16 is `call has 17 arguments; the maximum is 16`. A trait method takes as many as a function (`Self` is one): `method 'm' has 17 parameters; the maximum is 16`, at the trait, once, and its impl says nothing more (0.45.53; before, `use of undeclared variable` for each use of the 17th and later, two errors at each call, and `too many parameters` and `expected ')'` at a trait). `tests/errors/fn_params20.lap`, `trait_params17.lap`, `call_args17.lap`.
- Blocks nest to any depth in a function (0.45.53; before, 64: a block past them did not open and leaving it closed the one around it, so its names were gone, and a local over a global of the same name read the global, without an error, finding 193). `tests/lang/scope_deep.lap` nests 70 levels. Loops still nest up to 64 (`loops nested too deeply`).
- Stack probing (0.44.2). A function with a frame (`rbp` frames, `interrupt fn` and `syscall fn`) lowers `rsp` by `__frame_F` bytes, the number in the `__frame_F equ N` line of `-S`. When `N` is 4096 or more, the prologue does not do that in one `sub`: it lowers `rsp` one page at a time and touches the page it lands on, so a guard page under the stack (AXE2 has one) is hit by the first page it reaches instead of being stepped over. The sequence, after `push rbp` / `mov rbp, rsp` (or after the saved registers of an `interrupt fn`, or the `push rbp` of a `syscall fn`), is exactly:

  ```
      mov r11, N
  .Lprobe_F:
      sub rsp, 4096
      or qword [rsp], 0
      sub r11, 4096
      cmp r11, 4096
      ja .Lprobe_F
      sub rsp, r11
      or qword [rsp], 0
  ```

  The touch is `or qword [rsp], 0`: it reads and writes the same value back, so a page that is not mapped (or not writable) faults, and one that is mapped keeps its contents. The last `or` touches the lowest word of the frame, so two probes are never more than 4096 bytes apart. `N` is a multiple of 16, so `rsp` stays aligned. A frame under 4096 bytes is unchanged: the single `sub rsp, __frame_F` and the same bytes as 0.44.1 (the 404 programs of `tests/`, `tests/lang`, `tests/basic`, `tests/types` and `examples/` that have no frame of 4096 or more build to identical executables at `-O0` and `-O2`; the 4 that differ do have one). The calling convention and the preserved registers do not change; `r11` is the loop counter. It is a scratch register that no caller passes a value in, and in the `interrupt fn` and `syscall fn` prologues it is already saved. It is the same in hosted, `--freestanding`, `--flat` and `--axe2` code at `-O0` and `-O2` (`-c` objects take the same text), and there is no option to turn it off. The probe only helps if something faults: a stack with no unmapped guard page runs through the frame as before. The threshold is on `N`, not on the size of the locals: a local array takes 8 bytes per element in this compiler, so `[u8; 8192]` gives `N = 65616` and `[u8; 256]` gives `N = 2128`. A frame of 4096 bytes or more pays one loop iteration per page; that has not been measured, and nothing is claimed about its speed.
- The type after `->` may be a name (`i64`, `Point`), a pointer (`*u8`, `*mut u8`, `*volatile mut u8`, `**u8`), `own *T`, a slice or `str`. `volatile` and `mut` may appear in either order after `*`. A missing piece is `expected a type, found '...'`. An integer or pointer `return` is checked against that type (see Type checking). An array is not a return type (0.45.10): `-> [i64; 3]` is `a function cannot return an array ([i64; 3]); return a struct with an [i64; 3] field (struct R { a: [i64; 3] } and fn g() -> R), or take a pointer from the caller (fn g(out: *i64)) and fill it`, also for `extern fn` and a trait method; before, it was parsed and not checked, and the function returned one integer in `rax` (see Arrays of arrays). `-> Struct` returns the bytes through the same hidden pointer as an enum (see Returning a struct). `-> []T` and `-> str` return through the same hidden pointer (see Returning and storing a slice). `-> vec T` is rejected. `-> Enum` returns the bytes through a hidden pointer in `rdi` (see Enums). `return` of an enum from a non-enum function is `an enum cannot be returned`. `-> own *T` moves; see Vectors and owning pointers. A scalar still comes back in `rax`. The same form compiles in hosted, `--freestanding`, and `--flat` code, except `own *T`, which is hosted-only.
- A parameter with no `: T` is `i64`. A function with no `->` returns `i64`. An explicit annotation still wins. This is the same default as an untyped integer `let`, not a guess from later uses. `fn sumar(datos, n)` does not make `datos` a pointer because the body indexes it: `datos[0]` is `cannot index 'datos': it is not an array or a pointer`. A use of `datos[i]` or `*datos` does not fix `*u8` versus `*i64`: a narrower integer still type-checks in a wider destination, and `*datos` of an `i64` has no pointee type, so it reads 8 bytes whatever the caller passed (a declared `*u8` reads one). A field through that parameter does not pick a struct either. Declare the pointer. `let x = e` still infers `i64` from an integer, including a narrow load, and the pointer type from a pointer. It does not infer a struct, except from a call that returns one (`let p = make()`, see Returning a struct) or a literal; any other struct value is an error that asks for the type (0.45.5, see Struct values).
- A name is visible from its `let` to the end of the block that contains it. `{ ... }` is a block, and so is the body of `if`, `while`, and `for`. A nested block may declare the same name again (the inner one hides the outer one until the inner block ends). Declaring it twice in the same block is `redeclaration of 'name' in the same block`. Parameters belong to the function body, so `fn f(b: i64) { let b = 1; ... }` is that error. `for (let i = 0; ...)` scopes `i` to the loop. Using a name after its block, with no outer declaration, is `use of undeclared variable 'name'`.
- A struct parameter (`r: Rect`) is passed by value: the callee gets its own copy (see Passing a struct). A pointer parameter (`r: *Rect`) refers to the caller's struct; use `r->field`.
- Using an undeclared variable, or assigning to one, is a compile error.
- A direct call of an unknown function is a compile error, and the argument count must match the declaration (`function 'f' takes N argument(s), not M`). When the count matches, each argument is checked against the parameter type. A call through a local or a global is indirect and is not checked (see Function pointers).
- Indexing (`x[i]`) requires `x` to be an array, a slice, or a pointer. Indexing a scalar is a compile error. A slice index is checked in hosted code (see Slices).

### Packed structs

```copihue
packed struct IdtEntry {
    off_lo: u16, sel: u16, ist: u8, typ: u8,
    off_mid: u16, off_hi: u32, zero: u32
}
```

Scalar fields use 1, 2, 4, or 8 bytes and the next field starts immediately after. A pointer field is 8 bytes. A nested struct is embedded at its own size. An x86-64 interrupt gate written this way is 16 bytes. A 64-bit TSS stays packed: natural alignment would put `rsp0` at offset 8, and the CPU reads it at offset 4.

A global array of structs can be indexed and its fields assigned (`idt[n].sel = 8`). Packed stores use the field's width, so a `u8` store does not overwrite the next field. Uninitialized global structs and arrays of structs are reserved with `resb` for their real size.

### Assignment targets

The left side of `=` must be a place: memory or a variable that holds the value. A store is never dropped in silence (before 0.44.4 some were).

A place is:

- a variable, local or global (`x = v`). `x = v` assigns only where an expression begins, or between parentheses (`a + (x = v)`);
- an element of an array, a slice or a pointer: `a[i]`, `s[i]`, `p[i]`, and `*p`;
- a field: `s.f`, `p.f`, `p->f`, `a[i].f`, `r.b.x`, `a.next.v` through a pointer field, `g.f` through a global pointer, a field of an element of an array field (`s.pts[i].y`), and an element of an array field (`e.blocks[i]`); see Field access;
- **a pointer that is a value, indexed or dereferenced**: `f(x)[i]`, `*f(x)`, `f(x).field` (when `f` returns a pointer to a struct), `(p + 8)[0]`, `(addr as *u32)[i]`, `ps[i][j]` (when `ps[i]` is a pointer). The pointer designates the memory it points to exactly as a pointer variable does.

For that last case the pointer's type decides everything. With `fn mem(off: i64) -> *volatile u32`, `mem(8)[0] = 5;` calls `mem(8)`, adds `0 * 4`, and writes four bytes (`mov dword [rbx], eax  ; volatile`); `mem(8)[2]` is the address 8 bytes further; `*mem(8) = 5` is the store at index 0. The store has the width of the pointee (a `*u16` result writes two bytes, a `*i64` result eight) and never touches its neighbours. `*volatile T` keeps its mark: the store (and a read through it) is emitted and is never folded. The value is evaluated first, then the index, then the pointer expression, as for a store through a name. Reads (`let v = mem(8)[2]`) use the same address and width; an element that is a struct is its address. A pointer is not bounds-checked. A call result that is not `volatile` is a plain pointer: `*cell(0) = 11` writes a `*u32` result with a 4-byte store.

An expression whose type is not a pointer is not indexed. A pointer whose pointee is unknown (`malloc(16)[0] = 1`) asks for a cast (`(malloc(16) as *u8)[0] = 1`). Through any pointer to a struct (`*h.p = s`, `*(q + 0) = s`, and since 0.45.35 an index of a pointer that is not a name, `h.p[1] = s`, `ps[1][0] = s`, `(p + 0)[i] = s`, and the pointer a call gives back, `*getp() = s`, `getp()[i] = s`, `geth().p[i] = s`) the store copies the whole struct, exactly its bytes, as `*p = s` does (0.45.34 for `*h.p`; 0.45.33 stored the address of `s` in the first field, 8 bytes, with no message; 0.45.34 refused the index and the call forms with `cannot assign a whole struct 'S' through a pointer expression; assign its fields`), and a value that is not that struct is refused with the message of `*p`: `cannot assign i64 to '*h.p' of type S; use a value of type S: a literal S { ... }, another S, or *p with p: *S`. `storeok.lap` (README, 0.45.35) prints `2` and `3`. In `bits 16` and `bits 32` every copy of a whole struct (a store through a pointer, an element, a field, a variable, from any value) is `cannot assign a whole struct 'S' in bits 32: the copy uses 64-bit registers; copy it in a 64-bit function, or with asm (rep movsb)` (0.45.34 refused only `*h.p = s`, with `...; assign its fields`, and the other forms reached nasm as 64-bit instructions). Fix: copy it after the switch to long mode, in a 64-bit function, or with `asm`.

A store is a compile error, with `file:line:col` and no output file, in any mode (native, `--nasm`, `-c`, `--freestanding`, `--flat`, `-O0`, `-O2`), when the target is not a place:

| Target | Message |
| --- | --- |
| `f(x) = v`, `f(x) += v`, `f(x)++` | `the assignment target is not assignable: the result of a call` |
| `3 = v` | `...: a number literal` |
| `(a + b) = v`, `-x = v`, `a + b = v`, `&x = v`, `(a < b) = v` | `...: the result of an operator expression` |
| `(x as T) = v` | `...: the result of a cast` |
| `(x) = v` | `...: a parenthesized name; write the name without parentheses` |
| `"abc"[0] = v` | `...: an element of a string literal (read-only text)` |
| `f(x)[0] = v`, `3[0] = v` with an integer `f` | `...: the expression has type i64, not a pointer` |
| `malloc(16)[0] = v` | `...: the pointee type of this expression is unknown (cast it, e.g. 'as *u8')` |
| `f(x).field = v` with `f` returning an integer | `'f' does not return a struct; it has no field 'field'` (0.45.3; see Field access) |
| `n.field = v` with a scalar `n`, `a[i].field = v` with `a: [i64; N]` | `n has type i64, which has no field 'field'; only a struct or a pointer to a struct has fields` (0.45.3; see Field access) |
| `s.nope = v` | `struct 'S' has no field 'nope'` |
| `g[0] = v` with a scalar global, `zz[0] = v` undeclared | `cannot index 'g': it is not an array or a pointer`, `assignment to undeclared variable 'zz'` |
| `N = v` with a constant | `cannot assign to a constant` |
| `t = v` with a struct `t` and `v` not of its struct (`*P`, an integer, another struct) | `cannot assign *P to 't' of type P; copy the struct it points to with '*pp'` and the like (0.45.4; see Struct values) |

Reading through an expression that cannot be indexed is an error as well (`cannot index this expression: ...`, `cannot index 'g'...`, `use of undeclared variable 'zz'`); before 0.44.4 it read 0.

Compound assignment (`+= -= *= /= %=`) and `++`, `--` apply to a variable. There is no `<<=`, `>>=`, `&=`, `|=` or `^=`: `x >>= 1;` is `'>>=' is not an operator: the compound assignments are +=, -=, *=, /= and %=; write 'x = x >> 1'` (0.45.40; before, `expected an expression, found '='`). On an element, a field or a dereference they are `the assignment target is not assignable: compound assignment and ++/-- apply to a variable, not to an element, a field or a dereference; write it out (x[i] = x[i] + v)`: that is not implemented yet. `getp()->x = v` (a call result before `->`) is `'->x' needs a variable of pointer-to-struct type on the left`; `getp().x = v` stores, and since 0.45.3 `getp().x` reads (before, it was `'getp' does not return a struct`).

**Width of the arithmetic in a store.** `let w: i64 = a + b` and `w = a + b` with `u32` operands compute the sum at 64 bits (0.42.5). Since 0.44.4 a store into a field, an element (array, pointer, slice, array field), `*p`, or a pointer expression does the same: `w.x = a + b`, `arr[i] = a - b`, `p[3] = a * 3` and `f(x)[0] = a + b` take the arithmetic at the width of the destination when it is wider than the operands, signed or not. Before, the sum was cut to 32 bits first (`mov eax, eax`) and the high bits were lost. A destination as narrow as the operands still wraps (`w.u8field = c + d` with `u8` operands is `(c + d) & 255`). Since 0.45.13 a call argument (the destination is the parameter's type) and `return` (the function's return type) follow the same rule, and a comparison, which has no destination, has its own: see Type checking, **The width of the arithmetic outside a store**.

Tests: `tests/errors/assign_*.lap` (every message above, with its line), `tests/assign/run.sh` (each refusal in every mode with no output file; the stores in the assembly and in the native and nasm objects; and `tests/assign/kernel.lap`, which QEMU runs at `-O0` and `-O2`: stores through call results, neighbours intact, and sums past 32 bits through a field, an element, a pointer and an array field), `tests/lang/assign_ptr_expr.lap` and `tests/lang/assign_wide.lap` (output written by hand and **not run** on the Mac that wrote them: it does not execute Linux ELF; the CI runs them).

### Field access

`x.f`, read or stored, needs `x` to be a struct, or a pointer to one, whose struct has a field `f` (0.45.3). That is checked once, before the read or the store, in every mode (`&x.f` of anything else was already an error: `cannot take the address of field 'f'`). `x` may be:

- a struct local, parameter or global, or a pointer to one (`p.f` with `p: *P` is `p->f`);
- an element: `pts[i].f` of a local or global array, of a slice, through a pointer (`ps[i].f` with `ps: *P`), of an array field (`s.pts[i].f` with `pts: [P; N]`), and of an array of pointers (`ps[i].f` with `ps: [*P; N]`, through the pointer);
- a field, embedded (`r.a.f`) or a pointer (`a.next.f` with `next: *N`, through it), at any depth;
- a call that returns the struct (a temporary) or a pointer to it (`getp().f`), and a cast to a pointer (`(raw as *P).f`).

A store into an element of an array field uses the address the read uses (the field, then `i * sizeof(P)`), and writes only the field. This compiles and prints 8 (`shape.lap`):

```
struct Point { x: i64, y: i64 }
struct Shape { n: i64, pts: [Point; 3] }

fn main() -> i32 {
    let s: Shape;
    let i: i64 = 2;
    s.n = 3;
    s.pts[i].y = 5;
    print_int(s.pts[i].y + s.n);
    println("");
    return 0;
}
```

The index of an array field is checked against `N` like a local array's (0.45.4; see Local arrays). Before 0.45.3 `s.pts[i].y = 5` was refused (`the assignment target is not assignable: the expression has type Point, not a pointer`), and `q.arr[i].x = v` with `arr: [*P; 2]` took the element as a `P` and wrote into the array itself, over the field after it.

Anything else has no fields, and is a compile error that names the value and its type (`field_bad.lap`, `shape_bad.lap`):

```
struct Point { x: i64, y: i64 }

fn main() -> i32 {
    let a: [i64; 4];
    let i: i64 = 1;
    let p: Point;
    a[i] = 0;
    a[i].x = 7;
    a.x = 7;
    p.z = 7;
    print_int(a[i]);
    return 0;
}
```

```
field_bad.lap:8:5: error: a[i] has type i64, which has no field 'x'; only a struct or a pointer to a struct has fields
      8 |     a[i].x = 7;
        |     ^
field_bad.lap:9:5: error: a has type [i64; 4], which has no field 'x'; only a struct or a pointer to a struct has fields
      9 |     a.x = 7;
        |     ^
field_bad.lap:10:5: error: struct 'Point' has no field 'z'
     10 |     p.z = 7;
        |     ^
3 errors, compilation failed
```

```
shape_bad.lap:6:5: error: s.pts has type [Point; 3], which has no field 'y'; index it first: s.pts[i].y
      6 |     s.pts.y = 5;
        |     ^
1 error, compilation failed
```

| Message | What to write |
| --- | --- |
| `X has type T, which has no field 'f'; only a struct or a pointer to a struct has fields` | give `X` a struct type (`let a: [Point; 4]`), or a pointer to one; to store into the value itself, write `a[i] = 7` |
| `X has type [P; N], which has no field 'f'; index it first: X[i].f` | `X[i].f`: an array has no fields, its elements do |
| `struct 'P' has no field 'f'` | a field `P` declares |
| `'g' does not return a struct; it has no field 'f'` | a call that returns a struct or a pointer to one, or keep the value in a struct local |
| `use of undeclared variable 'x'` | declare `x` |

Before 0.45.3 a read of a field of something that is not a struct (`a[i].x`, `n.x`, `a.x`, `h.k[i].x`) or of a field the struct does not have (`p.z`) gave whatever a register held, and `a[i].x = 7`, `h.n.x = 7` (an integer field) and the same through a pointer dropped the store, all with no message. The reads and stores that are correct but went through a pointer that is not a local name (`a.next.v`, a field through a global pointer, `ps[i].x = v` with `ps: [*P; N]`, `(raw as *P).y`) also loaded nothing or dropped the store. Code that compiled because of that no longer does; the messages above say what to write. Two messages of 0.44.4 changed: `n.f = v` with a scalar `n` was `...: 'n' is not a struct or a pointer to one`, and `f(x).f = v` with `f` returning an integer was `...: field 'f' of an expression that is not a struct or a pointer to one`. A local hides a global of the same name here too: a local that is not a struct no longer lets a global struct of its name answer for its fields. Tests: `tests/errors/memfix_field_elem.lap`, `memfix_field_owner.lap`, `tests/lang/field_ptr_chain.lap`, `field_ptr_call.lap`, `struct_field_arr.lap`, `struct_field_arr_ptr.lap`, and `tests/memfix/kernel_field_ptr.lap` under QEMU.

### Struct values: initialize and assign

`let t: P = e` and `t = e`, where `t` is a struct `P` (a local, a global, a field `h.p`, an element `a[i]`, `s[i]` of a slice, or an element of an array field `h.ps[i]`), copy the `sizeof(P)` bytes of `e`, a packed tail byte by byte (0.45.4). `e` is any `P`: a name, `*q` with `q: *P` (also `*getp()`), a literal `P { ... }` (a field it does not name is 0), a call that returns `P`, an element or a field. The value is read before the destination's address is computed. `let t: P = make()` and `let t: P = P { ... }` build the value in `t` itself, without a copy. This compiles and prints 17 (`copy_ok.lap`):

```
struct Point { x: i64, y: i64 }

fn main() -> i32 {
    let p: Point = Point { x: 3, y: 4 };
    let pp: *Point = &p;
    let a: Point = *pp;
    let pts: [Point; 2];
    pts[1] = *pp;
    a = Point { x: 10 };
    p.x = 0;
    print_int(a.x + a.y + pts[1].x + pts[1].y + p.x);
    println("");
    return 0;
}
```

Anything else is a compile error at the destination that says what `e` is and what to write (`copy_bad.lap`, with `struct Size { w: i64, h: i64 }`, `pp: *Point` and `s: Size`):

```
copy_bad.lap:8:9: error: cannot initialize 'a' of type Point with *Point; copy the struct it points to with '*pp'
      8 |     let a: Point = pp;
        |         ^
copy_bad.lap:9:9: error: cannot initialize 'b' of type Point with i64; use a value of type Point: a literal Point { ... }, another Point, or *p with p: *Point
      9 |     let b: Point = 5;
        |         ^
copy_bad.lap:10:5: error: cannot assign Size to 'p' of type Point; Size and Point are different structs; build one: Point { ... }
     10 |     p = s;
        |     ^
3 errors, compilation failed
```

| Message | What to write |
| --- | --- |
| `cannot initialize 't' of type P with *P; copy the struct it points to with '*pp'` (or `cannot assign *P to 't' ...`) | `*pp`: the struct, not its address |
| `cannot initialize 't' of type P with Q; Q and P are different structs; build one: P { ... }` | another struct is not a `P`, even with the same fields: a `P` literal from its fields |
| `cannot initialize 't' of type P with i64; use a value of type P: a literal P { ... }, another P, or *p with p: *P` | a `P` value; an integer or another pointer is not one |
| `cannot initialize 't' of type P with a + b on struct P; a struct has no '+'; build the result field by field: P { x: a.x + b.x, ... }` (0.45.5; any operator, also `cannot assign a - b on struct P to 't' ...`) | a struct has no arithmetic: a literal with the field of each; with an operand of another struct, `build one: P { ... }`. 0.45.4 said `with i64` |
| `cannot initialize 't' of type P with [P; 2]; it is an array of P; copy one element: h.ps[i]` | `h.ps[i]`: an array field is not one struct |
| `'h.ps' is an array of 2 elements; assign its elements, as in 'h.ps[0] = ...'` (0.45.16; before, `cannot assign P to 'h.ps' of type [P; 2]; assign one element: h.ps[i] = ...`) | `h.ps[i] = q`: an array field is not a destination for one struct; the message is the one of any array field assigned whole (see Local arrays, array fields) |

`return a + b` in a function that returns `P` gives the same text since 0.45.6: `return value: expected P, found a + b on struct P; a struct has no '+'; build the result field by field: P { x: a.x + b.x, ... }` (see Returning a struct).

**A struct literal or a call that returns a struct, given to a `let` or a variable of another type, is a compile error (0.45.6).** In `let x: T = e` and `x = e`, where `T` is not a struct (an integer, a pointer, an array, a pointer to another struct) and `e` is `P { ... }` or a call that returns `P`, the message is the copy's, with what to write for that `T`. This prints 18 (`built_ok.lap`, with `fn make(x: i64) -> Point { return Point { x: x, y: x + 1 }; }`):

```
struct Point { x: i64, y: i64 }

fn make(x: i64) -> Point { return Point { x: x, y: x + 1 }; }

fn main() -> i32 {
    let t: Point = Point { x: 1, y: 2 };
    let a: i64 = t.x;
    let q: *Point = &Point { x: 3, y: 4 };
    let u: Point = make(5);
    let r: *Point = &u;
    let n: i64 = 0;
    let v: Point = make(6);
    n = v.y;
    print_int(a + q.y + r.y + n);
    println("");
    return 0;
}
```

and this does not compile (`built_bad.lap`, the same `make`):

```
built_bad.lap:6:9: error: cannot initialize 'a' of type i64 with Point; i64 is not a struct type; store the Point (let t: Point = Point { ... };) and use one of its fields: t.x
      6 |     let a: i64 = Point { x: 1, y: 2 };
        |         ^
built_bad.lap:7:9: error: cannot initialize 'q' of type *Point with Point; take the address of a literal: let q: *Point = &Point { ... };
      7 |     let q: *Point = Point { x: 3, y: 4 };
        |         ^
built_bad.lap:8:9: error: cannot initialize 'r' of type *Point with Point; store it first (let t: Point = make(5);) and take its address: let r: *Point = &t;
      8 |     let r: *Point = make(5);
        |         ^
built_bad.lap:10:5: error: cannot assign Point to 'n' of type i64; i64 is not a struct type; store the Point (let t: Point = make(6);) and use one of its fields: t.x
     10 |     n = make(6);
        |     ^
4 errors, compilation failed
```

| `T` | The hint |
| --- | --- |
| an integer or an array (`i64`, `u8`, `[i64; 2]`) | `T is not a struct type; store the P (let t: P = ...;) and use one of its fields: t.x` (the first field of `P`; `u` when the destination is called `t`) |
| `*P`, with a literal, outside a loop | `take the address of a literal: let q: *P = &P { ... };` (in an assignment, `q = &P { ... };`) |
| `*P`, with a literal, in a loop (where `&P { ... }` is refused, see The address of a struct literal) | `declare one before the loop (let t: P = P { ... };) and take its address: let q: *P = &t;` |
| `*P`, with a call | `store it first (let t: P = make(...);) and take its address: let q: *P = &t;` |
| `*Q`, another struct | `P and Q are different structs; take the address of a literal: let r: *Q = &Q { ... };` (in a loop, `declare one before the loop (let t: Q = Q { ... };) ...`) |
| another struct `Q` | the 0.45.4 message: `cannot initialize 't' of type Q with P; P and Q are different structs; build one: Q { ... }` |

The local of a refused `let` is still declared with its type, so its uses do not report again. Before 0.45.6 `let a: i64 = Point { ... }`, `let q: *Point = Point { ... }`, `let b: u8 = ...`, `let r: *Q = ...` and `let arr: [i64; 2] = ...` compiled and made the local a `Point`: the type written was ignored (`print_int(a)` printed an address, `q.y` read the field); `let c: i64 = make()`, `let d: *Point = make()` and `n = Point { ... }` stored the address of a temporary. Not changed: a named struct, an element, a field or `*pp` used as an integer (`let x: i64 = p`) is still its address (finding 21). Tests: `tests/errors/memfix_let_struct_type.lap`, `tests/errors/memfix_ret_struct_op.lap`.

An untyped `let u = e` (0.45.5) where `e` is a `P` by the same test (a name, `*pp`, an element, a field) is a compile error that gives the line to write. A call that returns `P` and a literal are not affected: `let p = make()` and `let p = P { ... }` make `p` a `P`, as before. `let q = arr` of a local array is still its address (`*T`). This prints 17 (`let_ok.lap`):

```
struct Point { x: i64, y: i64 }

fn main() -> i32 {
    let p: Point = Point { x: 3, y: 4 };
    let pp: *Point = &p;
    let a: Point = *pp;
    let b = Point { x: 10 };
    p.x = 0;
    print_int(a.x + a.y + p.x + b.x);
    println("");
    return 0;
}
```

and this does not compile (`let_bad.lap`, with `struct Seg { a: Point, b: Point }` and `let s: Seg;`):

```
let_bad.lap:8:9: error: 'u' needs a type: the value is a struct Point; write 'let u: Point = *pp;'
      8 |     let u = *pp;
        |         ^
let_bad.lap:9:9: error: 'v' needs a type: the value is a struct Point; write 'let v: Point = s.b;'
      9 |     let v = s.b;
        |         ^
2 errors, compilation failed
```

A value the message cannot spell is `...` (`write 'let u: P = ...;'`). Before 0.45.5 `let u = *pp` and `let u = h.p` gave `u` the first 8 bytes of the struct as an integer, and `let u = s` and `let u = a[i]` its address; `u.x` was then `u has type untyped, which has no field 'x'`. The type is asked for, not inferred: inferring `P` would change in silence what a program that used `u` as an integer or an address means. The element `for x in s` reads keeps its own message (`for in of a struct element; index the slice`). Tests: `tests/errors/memfix_let_untyped_deref.lap`, `memfix_let_untyped_name.lap`, `memfix_let_untyped_elem.lap`, `memfix_let_untyped_field.lap`, `tests/lang/struct_let_typed.lap`, `tests/errors/memfix_struct_op.lap` (the operator message).

The same test decides a struct argument (see Passing a struct), a field of a struct literal and an element of an array literal, and the `return` of a struct, so an array field `[P; N]` used whole is not a `P` there either (`argument 1 of 'sum': expected P, found [P; 2]; pass a P value`, `return value: expected P, found [P; 2]`). Before 0.45.4, `let t: P = *pp`, `let t: P = pp`, `let t: P = 5`, `let t: P = a + b` and `let t: P = f()` with `f` returning an integer compiled, evaluated `e`, and left `t` as the frame held it, with no message; `t = *pp`, `t = P { ... }`, `h.p = *pp` and `a[i] = *pp` were refused with `cannot assign struct '(non-struct)' to struct 'P'`; `h.ps[i] = q` was `cannot assign a whole struct element of field 'ps'`; and `h.ps = q`, `let t: P = h.ps`, `sum(h.ps)` and `return h.ps` used the first element. Two messages changed: `let p: P = other()` and `let p: P = Q { ... }` with another struct were `expected P, found Q`, and `p = q` was `cannot assign struct 'Q' to struct 'P'`. Tests: `tests/lang/struct_copy_let.lap`, `struct_copy_assign.lap` (the destinations start with the -1 that a previous call leaves, so a missing copy shows), `tests/errors/memfix_struct_init.lap`, and `tests/memfix/kernel_struct_copy.lap` under QEMU (`--flat` at `-O0` and `-O2`).

### Struct assignment

An ordinary struct uses the same field widths and inserts padding so each field is naturally aligned: 1 for `u8`/`i8`, 2 for `u16`/`i16`, 4 for `u32`/`i32`, 8 for `u64`/`i64` and every pointer. An array field aligns as its element does. The struct's alignment is the strictest of its fields, and the size is rounded up to that alignment. `struct Pad { a: u8, b: u32, c: u16, d: u64 }` is 24 bytes, with `b` at 4, `c` at 8, and `d` at 16. Packed structs do not get this padding. The rule is the C one, because a `u32` device register should not be forced to 8 bytes, and a following `u64` should still be aligned. Hardware records opt out with `packed`.

A field may be `[T; N]`. It occupies `N * sizeof(T)` in both layouts. `T` is an integer, a pointer, or a struct, declared anywhere: a struct a field holds by value is laid out first, whatever the order of the file (0.45.12; before, a struct declared further down was `cannot lay out field`). `e.blocks[i] = 4` stores one element at `offsetof(e.blocks) + i * sizeof(T)`. A packed directory entry

```copihue
packed struct FsEnt {
    name: [u8; 16],
    size: u32,
    nblocks: u32,
    blocks: [u32; 8]
}
```

is 56 bytes: `name` at 0, `size` at 16, `nblocks` at 20, `blocks` at 24. The same fields without `packed` are also 56, because 16 is already a multiple of 4. A count that is not a positive integer, an unknown element type, a struct that holds itself by value (also after another field: before 0.45.12 that compiled with a wrong size), or a size that overflows is `cannot lay out field 'name' of type '[Missing; 4]'`. The compiler exits with status 1. It does not pick a smaller size and succeed.

`sizeof(FsEnt)` and `sizeof(e)` are that size. `sizeof(u32)` is 4. `offsetof(FsEnt, size)` is 16. Both are integers known at compile time. `sizeof()` takes one argument; anything it cannot size is `sizeof() has no size for this type`. `sizeof(*u8)`, `sizeof(**i64)` and `sizeof(*FsEnt)`, a pointer type written with stars, are 8 (0.45.12); `sizeof(*p)` of a variable `p` is not a type and keeps that error (see Constants). `offsetof(Struct, field)` takes a struct name and a field name. `offsetof() unknown struct 'Nope'` and `struct 'FsEnt' has no field 'nope'` are the errors. A scalar local is still an 8-byte slot; `sizeof` of its type is the type width.

### Returning a struct

`fn make(a: i32, b: i32) -> Point` returns the value, not an address (0.45.0). Before 0.45.0, `return p` of a local left the address of `p`'s slot in `rax` (`lea rax, [rbp-8]`), and the caller read the dead frame.

The ABI is the enum one (see Enums): the caller passes the address of the destination in `rdi`, the real arguments move to `rsi`, `rdx`, `rcx`, `r8`, `r9` and then `[rbp+16]`, and the callee keeps `rdi` in a slot of its frame. `return e` copies exactly `sizeof(Point)` bytes to that address (a packed tail byte by byte) and leaves the address in `rax`. Every struct uses it, small or large; there is no `rax:rdx` pair. It is the SysV hidden pointer for a struct that SysV returns in memory, so an `extern fn` written in another language agrees only for those (more than 16 bytes); between Copihue objects (`-c`) it always agrees.

What the caller gives as the destination:

- `let p = make(1, 2)` and `let p: Point = make(1, 2)`: the slot of `p`. `let p = make(...)` gives `p` the struct the call returns; without a call or a literal, `let x = e` of a struct is an error that asks for the type (0.45.5, see Struct values).
- `p = make(...)`, `b.p = make(...)`, `t[i] = make(...)`, `g = make(...)` for a global: a temporary of the caller's frame, then the same copy as `p = q`.
- `sum(make(...))` (a struct parameter), `make(...).y`, and `make(...);` on its own: a temporary of the caller's frame.
- `return make(...)` in a function that returns the same struct: the caller's own destination is passed on.

What `return` copies from: a local, a parameter, a global, a field (`b.p`), an element (`t[i]`), `*q` with `q: *Point`, a literal (`Point { x: a, y: b }`, built in a temporary; a field it does not name is 0), or a call. Another struct is `return value: expected Point, found Other` (even with the same fields); an integer is `return value: expected Point, found i64`; `return a + b` of two structs is, since 0.45.6, `return value: expected Point, found a + b on struct Point; a struct has no '+'; build the result field by field: Point { x: a.x + b.x, ... }` (the text of Struct values; 0.45.5 said `found i64`), and the fix is `return Point { x: a.x + b.x, y: a.y + b.y };`; inside a generic copy it stays `cannot apply '+' to 'Point' in 'add<Point>'`; `return;` is `return needs a 'Point' value`. A function that reaches its end without `return` leaves zeros in the destination, as an integer function returns 0. `let p: Point = other()` with another struct is `cannot initialize 'p' of type Point with Other; Other and Point are different structs; build one: Point { ... }`, and the assignment form is `cannot assign Other to 'p' of type Point; ...` (0.45.4; see Struct values). `make(...).z` with no such field is `struct 'Point' has no field 'z'`; `n().x` with `n` returning an integer is `'n' does not return a struct; it has no field 'x'`.

`return p` of a struct from a function that does not return that struct (`-> i64`, `-> *Point`) is `return value: expected i64, found Point; a struct is returned by value only from '-> Point'`: its address would be the frame that the return ends. A naked, `interrupt`, `syscall`, or `bits 16`/`bits 32` function cannot return a struct (`a struct cannot be returned from a naked, interrupt, syscall, or bits 16/32 function`), and an `ms64 fn` returns in `rax` (`an ms64 function returns an integer or a pointer, not a struct`). Hosted, `--freestanding` and `--flat` 64-bit code, `-c` objects and `--nasm` take the same text. Hosted `-O2` builds an `rbp` frame for such a function (it keeps `rdi`), as for an enum, and does not put the local that receives the value in a register.

A call through a function pointer has no destination in `rdi` (the type of a function pointer does not say what it returns), so since 0.45.25 the address of a function that returns a struct, an enum or a slice is an error (see Function pointers; before, the call made the function write where its first argument pointed). `let x: i64 = make()` is an error since 0.45.6 and `make() == make()` since 0.45.17 (see A struct is not a number).

### Passing a struct

A struct argument is passed as the address of its bytes, in the argument's register or stack slot, and the callee copies `sizeof` bytes into its own frame (a packed tail byte by byte). Every form of struct value gives that address (0.45.1):

- a local or a parameter (`sum(p)`), a global (`sum(g)`);
- a field, at any depth and through a pointer: `sum(r.a)`, `sum(w.r.a)`, `sum(g.a)`, `sum(q->a)`;
- `*q` with `q: *P`;
- an element: `sum(arr[i])`, `sum(s[i])` of a slice, `sum(x.two[i])` of a `[P; N]` field, `sum(h->ps[i])` through a pointer field;
- a call that returns the struct (`sum(make(1, 2))`): a temporary of the caller's frame;
- a literal (`sum(P { x: 3, y: 4 })`): built in a temporary of the caller's frame; a field the literal does not name is 0, as in every literal (see below).

Before 0.45.1 a literal was built over the last local the function had declared (`keep` and `other` in `let keep = 77; let other = 55; sum(P { x: 3, y: 4 })` printed 4 and 3), and a field, a global and `*q` passed their first 8 bytes as the address (`sum(r.a)` crashed).

**The argument is the parameter's struct (0.45.2, rule R2 of [DESIGN_SECURITY.md](DESIGN_SECURITY.md)).** A struct parameter `p: P` takes a `P` value, in any of the forms above, and nothing else. A pointer parameter `p: *P` takes a pointer, never a struct: write `&x` to pass the address of a struct `x`. The callee copies `sizeof(P)` bytes from the address it receives, so before 0.45.2 `sum(5)` compiled and read at address 5 (the program crashed), `sum(q)` with a smaller `q: Q` read past the end of `q`, and a struct given to `*P` was taken as a `P` wherever it was.

This compiles (a `Point` by value, and `&p` for the pointer parameter) and prints 8:

```
struct Point { x: i64, y: i64 }

fn norm1(p: Point) -> i64 { return p.x + p.y; }
fn move_right(p: *Point) -> i64 { p->x = p->x + 1; return 0; }

fn main() -> i32 {
    let p: Point = Point { x: 3, y: 4 };
    move_right(&p);
    print_int(norm1(p));
    println("");
    return 0;
}
```

This does not (`points.lap`):

```
struct Point { x: i64, y: i64 }
struct Size { w: i64 }

fn norm1(p: Point) -> i64 { return p.x + p.y; }
fn move_right(p: *Point) -> i64 { p->x = p->x + 1; return 0; }

fn main() -> i32 {
    let p: Point = Point { x: 3, y: 4 };
    let s: Size = Size { w: 5 };
    print_int(norm1(s));
    move_right(p);
    return 0;
}
```

```
points.lap:10:21: error: argument 1 of 'norm1': expected Point, found Size; pass a Point value
     10 |     print_int(norm1(s));
        |                     ^
points.lap:11:16: error: argument 1 of 'move_right': expected *Point, found Point; pass its address with '&'
     11 |     move_right(p);
        |                ^
2 errors, compilation failed
```

How to fix each message:

| Message (after `argument N of 'f': expected ..., found ...;`) | What to write |
| --- | --- |
| `expected P, found Q; pass a P value` | a `P`: another struct is not converted, even with the same fields. Build a `P` from `q`'s fields if that is what you mean. |
| `expected P, found i64; pass a P value` | a `P` value; an integer is never an address of a struct. |
| `expected P, found *P; pass the P it points to with '*'` | `f(*pp)`. |
| `expected *P, found P; pass its address with '&'` | `f(&p)`. |
| `expected *P, found Q; pass the address of a P` | the address of a `P` (`&q` would be `expected *P, found *Q`). |
| `expected *P, found P; declare it first (let t: P = ...) and pass &t` | a literal is a value, not an address: `let t: P = P { ... }; f(&t)`, or, outside a loop, `f(&P { ... })` (0.45.3, see The address of a struct literal). |

The rule is for calls to functions of the program. A struct given to an integer parameter (`take(p)` with `take(v: i64)`) or to a built-in (`print_int(p)`), `let x: i64 = p`, `p == q` and the other uses of a struct as a number are errors since 0.45.17 (see A struct is not a number). A struct literal cannot be an argument in a `naked` or `bits 16`/`bits 32` function, which has no frame: `this struct literal cannot be passed as an argument; pass a local: let t: P = ...; f(t)`. An `ms64` call takes no struct at all (see Microsoft x64 convention).

A field of an outer literal takes a struct value the same way: `R { a: g, n: 1 }`, `R { a: r.a }`, `R { a: *q }`, `R { a: make(1, 2) }` copy exactly `sizeof(P)` bytes into the field (before 0.45.1 a global was not copied, a packed local of odd size was copied in whole qwords past the field, and the rest stored an address). Another struct is `field 'a' of R: expected P, found Q`. `let p: P = Q { ... }` is `expected P, found Q` (before, the bytes of `Q` were written over `p` and what followed it).

A struct literal is a value in `let x: T = T { ... }` (built in `x`), `return`, a field of another literal, an element of an array literal, and an argument; `&T { ... }` is its address (0.45.3, see The address of a struct literal). Reading a field of a literal is an error, `a field of a struct literal cannot be read; use a local: let t: P = ...; t.x`; before 0.45.1 the value was the literal's address. Where a number goes (`P { ... } + 1`, `print_int(P { ... })`) it is an error since 0.45.17, like any struct (see A struct is not a number).

**A field the literal does not name is 0 (0.45.2).** Every literal is built the same way, wherever it goes: all its bytes are set to zero (padding included), then the fields it names are written. `Point { y: 9 }` has `x == 0` in a `let`, an untyped `let`, an element of an array literal, a nested literal (`R { a: P { y: 5 } }`), an argument, a `return` and a temporary. Before 0.45.2 a `let` and an element of an array literal kept whatever the frame held in the other fields: a value left there by an earlier call. A `packed struct` of odd size is zeroed up to its last byte and not past it.

```
struct Point { x: i64, y: i64 }

let origin: Point;

fn main() -> i32 {
    let p: Point = Point { y: 9 };
    let pts: [Point; 2] = [Point { x: 1 }, Point { y: 2 }];
    print_int(p.x + pts[0].y + pts[1].x + origin.x);
    println("");
    return 0;
}
```

prints 0: `p.x`, `pts[0].y` and `pts[1].x` were not named, and a global without an initializer is zero. A global cannot take a literal (`origin.lap`):

```
struct Point { x: i64, y: i64 }

let origin: Point = Point { y: 0 };
```

```
origin.lap:3:27: error: the initializer of global 'origin' uses a struct literal (a global struct needs no initializer: every field starts at 0, and the program sets them when it runs); a constant expression can use only integer literals, consts, operators, casts (as u8, as *T), sizeof and offsetof
      3 | let origin: Point = Point { y: 0 };
        |                           ^
1 error, compilation failed
```

Fix, as the message says (it says so since 0.45.3): declare it without an initializer (`let origin: Point;`, all zero, in `.bss`) and set the fields that are not zero at the start of `main` (in a kernel, at the start of its entry function). `tests/lang/global_struct_fields.lap` does that and prints `0`, then `12`.

### The address of a struct literal

`&P { ... }` is the address of the literal (0.45.3). The literal is built as every literal is (all its bytes 0, then the fields it names) in a slot of its own in the frame of the function, and the address of that slot is the value: a `*P`. The slot's life is the function's: it is reserved once in the frame, no other expression uses it, and it holds the struct until the function returns, as a local declared there would. Each `&P { ... }` in the source has its own slot, so two in one expression (`pair(&P { ... }, &P { ... })`) are two structs, and a recursive call has its own. A field of a literal may be another one: `&Node { v: 1, next: &Node { v: 2, next: 0 } }` builds both in the frame. This prints 20 (`lit_ok.lap`):

```
struct Point { x: i64, y: i64 }

fn norm1(p: *Point) -> i64 { return p.x + p.y; }

fn main() -> i32 {
    let a: *Point = &Point { x: 3, y: 4 };
    let b: *Point = &Point { x: 10 };
    print_int(norm1(a) + norm1(b) + norm1(&Point { x: 1, y: 2 }));
    println("");
    return 0;
}
```

Before 0.45.3 `&P { ... }` compiled and computed no address: the pointer was whatever `rax` held (the address of the last array, a 0, a count), so a read through it read another variable or crashed, and a store wrote over another variable.

Where the slot would not be safe, it is a compile error, before any code is generated (`lit_bad.lap`):

```
struct Point { x: i64, y: i64 }

fn origin() -> *Point {
    return &Point { x: 0, y: 0 };
}

fn main() -> i32 {
    let ps: [*Point; 3];
    for i in 0..3 {
        ps[i] = &Point { x: i, y: 0 };
    }
    return 0;
}
```

```
lit_bad.lap:4:12: error: cannot return &Point { ... }: the literal lives in this function's frame, which is gone after the return; declare the function '-> Point' and return Point { ... }
      4 |     return &Point { x: 0, y: 0 };
        |            ^
lit_bad.lap:10:17: error: &Point { ... } in a loop: every iteration would reuse its one slot while a pointer from an earlier one may still be held; declare it before the loop (let t: Point = Point { ... };) and take &t, or, for one per iteration, an array before the loop (let a: [Point; N];) and take &a[i]
     10 |         ps[i] = &Point { x: i, y: 0 };
        |                 ^
2 errors, compilation failed
```

- `return &P { ... }`, also under a cast (`return &P { ... } as *u8`): the frame is gone after the return. Fix: `-> P` and `return P { ... }` (see Returning a struct).
- `&P { ... }` anywhere in a loop: its body, its condition, or the step of a `for (...; ...; step)`. The one slot would be built again by every iteration, while a pointer taken in an earlier one may still be held. Fix: one value for the whole loop, `let t: P = P { ... };` before it and `&t` inside; one per iteration, an array before it, as `lit_fixed.lap` does:

```
struct Point { x: i64, y: i64 }

fn origin() -> Point {
    return Point { x: 0, y: 0 };
}

fn main() -> i32 {
    let o: Point = origin();
    let pts: [Point; 3];
    let ps: [*Point; 3];
    for i in 0..3 {
        pts[i].x = i;
        pts[i].y = 0;
        ps[i] = &pts[i];
    }
    print_int(o.x + ps[0].x + ps[1].x + ps[2].x);
    println("");
    return 0;
}
```

prints 3.
- In a `naked` or `bits 16`/`bits 32` function, which has no frame: `cannot take the address of a struct literal here (a naked or bits 16/32 function has no frame for it); use a global: let g: P; set its fields, then &g`.
- In the initializer of a global: `the initializer of global 'gp' uses an address (&x); a constant expression can use only ...` (an address is not folded into `.data`; before 0.45.11 `... is not a constant expression: an address (&x)`). Declare the struct as a global too (`let g: P;`, `let gp: *P;`) and set `gp = &g;` and the fields at the start of `main`.

Since 0.45.5 the pointer kept in a variable and returned (`let q = &P { ... }; return q;`) is refused too, with `return &t` of a local `t` and the other forms of the next section. Since 0.45.17 so is the pointer stored where it outlives the function (`out.next = &P { ... }` through a parameter, `g = &P { ... }` in a global; see Storing a pointer into the frame). Tests: `tests/lang/struct_lit_addr.lap` (several literals alive at once, two in one call, read again in a loop after calls that dirty their frames, one per frame in a recursion, a list of nested literals), `tests/errors/memfix_lit_addr.lap`, `memfix_lit_addr_naked.lap`, and `tests/memfix/kernel_lit_addr.lap` under QEMU (`--flat` at `-O0` and `-O2`).

### Returning a pointer into the frame

The locals and parameters of a function, and `&P { ... }`, live in its frame, which is gone after `return`: the next call writes over it. Returning a pointer into it is a compile error, before any code is generated (0.45.5; `return &P { ... }` since 0.45.3). Return the value instead (`-> P`, see Returning a struct), or let the caller pass a pointer to fill. A pointer to a global, a pointer parameter given back, and a field or an element reached through a pointer (`&p.y` and `&h.ps[i]` with `p: *P`, `h: *H`) are not the frame and can be returned. This prints 112 (`frame_ok.lap`):

```
struct Point { x: i64, y: i64 }

let origin: Point;

fn make(x: i64) -> Point { return Point { x: x, y: x + 1 }; }

fn fill(out: *Point, x: i64) -> i64 {
    out.x = x;
    out.y = x * 2;
    return 0;
}

fn far() -> *Point {
    origin.x = 100;
    return &origin;
}

fn main() -> i32 {
    let a: Point = make(1);
    let b: Point;
    fill(&b, 3);
    print_int(a.x + a.y + b.x + b.y + far().x);
    println("");
    return 0;
}
```

This does not compile (`frame_bad.lap`):

```
struct Point { x: i64, y: i64 }

fn make() -> *Point {
    let t: Point = Point { x: 1, y: 2 };
    return &t;
}

fn first(n: i64) -> *i64 {
    let a: [i64; 4];
    let q: *i64 = &a[0];
    a[0] = n;
    return q;
}
```

```
frame_bad.lap:5:12: error: cannot return &t: 't' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> Point'), or take a pointer from the caller (fn make(out: *Point)) and fill it
      5 |     return &t;
        |            ^
frame_bad.lap:12:12: error: cannot return q: it holds &a[0] (line 10), and 'a' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn first(out: *i64)) and fill it
     12 |     return q;
        |            ^
2 errors, compilation failed
```

A frame address is, also under `as`:

- `&x` of a local or a parameter of any type (an integer, a pointer, a struct, an array, a slice);
- `&x.f`, `&x[i]`, `&x.a[i]`, `&x.s.f` and deeper, while every step stays in `x`: a field of a struct value, an element of a local array or of an array field. A pointer on the way leaves the frame (`&p.f` with `p: *P` is not one);
- `&P { ... }`;
- a local array used as a value (`return arr` in a `-> *T` function: the array is its address).

`return e` of a frame address is refused. So is `return q` (also `return q as T`) where `q` is a local or a parameter that holds a frame address there (`let q: *P = &t;` or `q = &t;`), or that copies one that does (`let r: *P = q;` or `r = q;`, any number of steps). What `q` holds is what its last assignment before the `return` gave it, when that assignment is a statement of a block that holds the `return` and no other assignment of `q` comes between them (0.45.19); otherwise (`q` set in a loop or in a branch) it is anything any assignment of the function gives it, and the message ends in `(this check does not follow which assignment runs last)`. A name declared again in an inner block is another variable. The second message names the address and the line where `q` got it.

The hint names the type to return by value. In a function that returns a pointer it is the pointee (`'-> Point'` for `-> *Point`), as above. In a function that does not return a pointer (an address given back as an integer), since 0.45.6 it is the type of the storage in the frame (the struct of `&t`, the element of `&a[i]` or of an array used as a value, the declared type of `&n` or `&t.y`), and the hint does not ask to change the return type; when that type is not known (a local declared without a type) it names none. 0.45.5 said `declare the function '-> T'` and `fn f(out: *T)` there. With `fn level() -> i64 { let n: i64 = 5; return &n as i64; }` (`frame_int_bad.lap`):

```
frame_int_bad.lap:3:12: error: cannot return &n: 'n' lives in this function's frame, which is gone after the return; return the value instead (the i64 itself, not its address), or take a pointer from the caller (fn level(out: *i64)) and fill it
      3 |     return &n as i64;
        |            ^
1 error, compilation failed
```

Fix: `return n;`. Without a type (`let k = 3; return &k as i64;`) the hint is `return a value instead, or take a pointer from the caller and fill it`. A `return p` that also has the wrong type keeps both errors, which say different things (`tests/errors/easy_ret.lap`: the escape, then `return value: expected i64, found *u8`). Tests: `tests/errors/memfix_ret_hint.lap` (an integer, a field, an element, a struct, an untyped local), `easy_ret.lap`, `ptr_as_int.lap`.

Since 0.45.19 the check follows the order of the statements of a block: `q = &t; ...; q = &origin; return q` compiles, because `q` points to the global when it returns (from 0.45.5 to 0.45.18 it was `cannot return q: it holds &t (line 7), ... (this check does not follow which assignment runs last)`; `tests/lang/frame_order_ok.lap` has it now). It still does not follow branches or loops: with `q = &origin; if (c) { q = &t; } return q;`, or `q = &t;` later in the body of a loop that returns `q`, the `return` is refused and the message ends in `(this check does not follow which assignment runs last)`. Fix: a second variable for the address of the local, or `return &origin`. See Storing a pointer into the frame for what else is followed in order and what is not.

Since 0.45.18 the check also follows what comes from a frame address: `return q + 8`, `return &q[i]` and `return &q.f` where `q` holds one, `return s.ptr` of a slice of a local array, and `return same(&t)` where `same` may return its argument (see the next section; the message says `it comes from &t (line N)`). A slice that views the frame is refused by its own check (see Returning and storing a slice), which this one leaves alone, and in a function that returns a slice and in a `naked` function (whose locals are not in a frame) only `&P { ... }` is checked here. Before 0.45.5 every form above compiled, and the caller read whatever the stack held by then (`tests/errors/memfix_ret_*.lap` compile with 0.45.4). Two existing error tests gained the message: `tests/errors/easy_ret.lap` (`return p` with `p = &b`) and `ptr_as_int.lap` (`return n` with `n = buf`). Tests: `tests/errors/memfix_ret_addr.lap`, `memfix_ret_addr_var.lap`, `memfix_ret_lit_var.lap`, `memfix_ret_elem_var.lap`, `memfix_ret_scalar.lap`, `memfix_ret_array.lap`, `memfix_ret_field.lap`, `memfix_ret_field_elem.lap`, `memfix_ret_chain.lap` (`memfix_ret_order.lap`, the false positive, was removed in 0.45.19: it compiles); `tests/lang/frame_ok.lap` and `tests/memfix/kernel_frame_ok.lap` under QEMU (`--flat` at `-O0` and `-O2`) for what is still accepted.

### Storing a pointer into the frame (0.45.17)

A frame address (the forms above: `&t`, `&a[i]`, `&t.f`, `&P { ... }`, a local array used as a value, also under `as`), or a variable that holds one, cannot be stored where it outlives the function: in a global (`g = &t`), in a part of a global or through a pointer it holds (`gb.p = &t`, `garr[i] = &t`, `gn.next = &t`), or through a pointer a parameter gives (`out.next = &t`, `*out = &t`, `out[i] = &t`, `b.ps[1] = &t`). It is the same walk as `return` (one per function, before any code), so a variable is refused if it holds a frame address at the store, through `let r = q` too: since 0.45.19 that is what its last assignment before the store in the same block gave it, and otherwise (a loop, a branch) anything any assignment gives it (before 0.45.19, always the latter). What stays allowed (`fstore_ok.lap`) prints `42`, `20`, `5` and `41`, each on its line:

```
struct Node { v: i64, next: *Node }

let gint: i64 = 5;
let gp: *i64 = 0;

fn peek(p: *i64) -> i64 {
    return *p + 1;
}

fn link(out: *Node, other: *Node) {
    out.next = other;
}

fn main() -> i64 {
    let x: i64 = 41;
    print_int(peek(&x));         // 42: the callee only reads it
    println("");
    let m: Node;
    let n: Node;
    n.v = 20;
    link(&m, &n);
    print_int(m.next.v);         // 20
    println("");
    gp = &gint;
    print_int(*gp);              // 5: a global's address
    println("");
    gp = &x;
    print_int(*gp);              // 41: main's frame lasts as long as the program
    println("");
    return 0;
}
```

The frame of `main`, of `_start` (the entry of `--freestanding` and `--flat`), and of a function that never returns (a statement of its body is `while (N)` with `N` a nonzero literal and no `break`, and no `return` comes before it, as the `kmain` of a kernel), lasts as long as the program: there a store is not checked. What is refused (`fstore.lap`):

```
fstore.lap:7:10: error: cannot store &t in the global 'gp', which outlives the function: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
      7 |     gp = &t;
        |          ^
fstore.lap:13:16: error: cannot store q through the parameter 'out', whose memory the caller keeps: it holds &t (line 12), and 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     13 |     out.next = q;
        |                ^
2 errors, compilation failed
```

(`keep` sets `gp = &t` with `let t: i64 = 1`; `link(out: *Node)` sets `let q: *Node = &t; out.next = q` with `let t: Node`.) A field or an element of a global says `through the global 'gb'`. Before 0.45.17 both compiled, and whoever read `gp` or `out.next` after the return read a dead frame. Fix: store the value (an `i64` global, or copy the struct: `*out = t`), point to a global (`let g: Node;` and `&g`), or to memory that outlives the call (`malloc` in hosted code). Measured with 0.45.16: 14 forms of a store compiled; no program of this repository did one outside `main` or a `kmain`. Tests: `tests/errors/memfix_frame_store.lap`, `memfix_frame_store_var.lap`, `tests/lang/frame_store_ok.lap`, and `tests/memfix/kernel_value_rules.lap` under QEMU.

**Through a local pointer, a call, or arithmetic (0.45.18).** The same walk now follows:

- a local pointer that comes from a parameter or a global: a copy of one (`let o = out;`, `let o: *Node = out;`, `o = out;`, `let o2 = o;`), a pointer read through one (`let o = out.next;`, `let o = gn.next;`), a global pointer (`let o = gn;`) or a global's address (`let o: **i64 = &gp;`). A frame address stored through it (`o.next = &t`, `*o = q`, `o[0] = &t`) says `through 'o', which comes from the parameter 'out', whose memory the caller keeps` (or `the global 'gn', which outlives the function`). A local pointer to this frame (`let o = &n; o.next = &t;`) is fine;
- a call: each function has a summary of what it does with the pointers its parameters bring, worked out for the whole program before any code is generated, and again until no summary grows (a function's summary includes what its callees do). A parameter is kept when the function stores it (or a pointer that comes from it) in a global or through one, or passes it to a parameter that is kept; it is given back when the function may return it (`return p`, `return p + n * 8`, `return &p[k]`). A frame address passed to a kept parameter is `cannot pass &t to 'keep', which keeps its parameter 'p' after it returns (in a global or through one, or by passing it to a function that does): ...`; one given back counts as the frame address itself (`return same(&t)`, `gp = same(&t)`, `let q = same(&t); return q;`). In `main`, `_start` and a function that never returns, a call is not checked, as a store is not;
- what comes from a frame address: `q + k` and `k + q`, `q - k` where `k` is a literal, a variable declared with an integer type or arithmetic of those (since 0.45.27 any `k` that is not an address, below), `&q[i]` and `&q.f` of a pointer `q`, `s.ptr` of a slice, and casts. `p - q` of two pointers is a number and is not followed.

What stays allowed (`fcall_ok.lap`) prints `7` and `40`, each on its line:

```
struct Node { v: i64, next: *Node }

let g: i64 = 40;
let gp: *i64 = 0;

fn keep(p: *i64) {
    gp = p;
}

fn same(p: *i64) -> *i64 {
    return p;
}

fn link(a: *Node, b: *Node) {
    a.next = b;
}

fn sum() -> i64 {
    let t: i64 = 5;
    let q = same(&t);            // q stays in this frame
    let a: Node;
    let b: Node;
    b.v = 2;
    link(&a, &b);                // both nodes are in this frame
    return *q + a.next.v;
}

fn main() -> i64 {
    print_int(sum());            // 7
    println("");
    keep(&g);
    print_int(*gp);              // 40: a global's address
    println("");
    return 0;
}
```

`fcall.lap` adds `fn save() { let t: i64 = 1; keep(&t); }`, `fn give() -> *i64 { let a: [i64; 4]; let q: *i64 = &a[0]; return same(q + 8); }` and `fn fill(out: *Node) { let t: Node; let o = out; o.next = &t; }`:

```
fcall.lap:15:10: error: cannot pass &t to 'keep', which keeps its parameter 'p' after it returns (in a global or through one, or by passing it to a function that does): 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or make 'keep' copy the value instead of the pointer
     15 |     keep(&t);
        |          ^
fcall.lap:21:12: error: cannot return same(q + 8): it comes from &a[0] (line 20), and 'a' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn give(out: *i64)) and fill it
     21 |     return same(q + 8);
        |            ^
fcall.lap:27:14: error: cannot store &t through 'o', which comes from the parameter 'out', whose memory the caller keeps: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     27 |     o.next = &t;
        |              ^
3 errors, compilation failed
```

Before 0.45.18 all three compiled. Fix: pass or store the address of a global or of heap memory, or the value itself; or make the callee copy the value. Measured with 0.45.17: of 39 forms, 34 compiled (10 through a local pointer, 14 through a call, 6 of arithmetic, 3 of `&q[i]` and `&q.f`, and `return s.ptr`); the other 5, a slice of a local array returned or stored, were already errors.

No program of this repository did any of these: the `-S` of `tests/`, `examples/` and `bench/` is the same in every mode. Tests: `tests/errors/memfix_frame_local.lap`, `memfix_frame_call.lap`, `memfix_frame_arith.lap`, `tests/lang/frame_escape_ok.lap`, and `tests/memfix/kernel_frame_calls_ok.lap` under QEMU.

**Methods, generics, and a store through another parameter (0.45.19).** The summary now covers:

- a method of an `impl`: `k.keep(&t)` and `keep(k, &t)` are checked against the impl of `keep` for the type the receiver is declared with (a local or a parameter with a type, or `as T`); when the receiver has no declared type there (`let k = 2;`), against every impl of a method by that name, so one that keeps its parameter makes the call an error even if the impl that runs does not (since 0.45.20 the type of such a receiver is taken from its initializer; see below);
- a generic function: its template has a summary, which stands for every copy (inferred or with `<T>`); a method called on a type parameter inside it counts as every impl by that name, and a variable of a type parameter counts as an integer offset (`p - k` with `k: T`). Each copy gets its own summary when it is made;
- a function that stores a parameter through another one (`fn link(a: *Node, b: *Node) { a.next = b; }`, `fn set(a: **i64, b: *i64) { *a = b; }`, or one that passes both to such a function): a call is refused when the argument stored through is a parameter or a global of the caller, a local pointer that comes from one, or `&g` of a global, and the other argument is a frame address. Two arguments from the caller's frame (`link(&a, &b)`) are fine, as before.

The message of the third names both parameters and where the store would land: `cannot pass &t to 'link', which stores its parameter 'b' through its parameter 'a', so it would be stored through the parameter 'out', whose memory the caller keeps: ...`. A method in a message is written as the source calls it (`cannot return k.give(&t)`; since 0.45.41 with its arguments, before `k.give(...)`), and an impl or a copy by its name, not its symbol. Since 0.45.19 `q - k` also follows `k` declared with `let k: i64` (0.45.18 did not see a `let` with an integer type as an offset). What stays allowed (`fmeth_ok.lap`) prints `7` and `40`, each on its line:

```
struct Node { v: i64, next: *Node }

let g: i64 = 40;
let gp: *i64 = 0;

trait Keep { fn keep(a: Self, p: *i64) -> i64 }

impl Keep for i64 {
    fn keep(a: Self, p: *i64) -> i64 {
        gp = p;
        return a;
    }
}

fn id<T>(x: T) -> T {
    return x;
}

fn link(a: *Node, b: *Node) {
    a.next = b;
}

fn local() -> i64 {
    let t: i64 = 5;
    let q = id(&t);              // q stays in this frame
    let a: Node;
    let b: Node;
    b.v = 2;
    link(&a, &b);                // both nodes are in this frame
    return *q + a.next.v;
}

fn main() -> i64 {
    print_int(local());          // 7
    println("");
    let k: i64 = 1;
    k.keep(&g);
    print_int(*gp);              // 40: a global's address
    println("");
    return 0;
}
```

`fmeth.lap` has the same `Keep`, `link`, a generic `fn keepg<T>(x: T, p: *i64) -> T { gp = p; return x; }`, and three functions that pass `&t` to them: `let k: i64 = 2; return k.keep(&t);`, `return keepg(2, &t);`, and `fn by_other_param(out: *Node) { let t: Node; link(out, &t); }`:

```
fmeth.lap:26:19: error: cannot pass &t to 'keep', which keeps its parameter 'p' after it returns (in a global or through one, or by passing it to a function that does): 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or make 'keep' copy the value instead of the pointer
     26 |     return k.keep(&t);
        |                   ^
fmeth.lap:31:21: error: cannot pass &t to 'keepg', which keeps its parameter 'p' after it returns (in a global or through one, or by passing it to a function that does): 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or make 'keepg' copy the value instead of the pointer
     31 |     return keepg(2, &t);
        |                     ^
fmeth.lap:36:15: error: cannot pass &t to 'link', which stores its parameter 'b' through its parameter 'a', so it would be stored through the parameter 'out', whose memory the caller keeps: 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or make 'link' copy the value instead of the pointer
     36 |     link(out, &t);
        |               ^
3 errors, compilation failed
```

All three compiled with 0.45.18. Fix: as above, pass the address of a global or of heap memory, or the value; for `link`, give it two nodes of the same frame, or a node that outlives the caller (`malloc` in hosted code). Measured with 0.45.18: 33 forms that keep or give back a frame address through a method, a generic or another parameter compiled; all 33 are errors now (listed in the CHANGELOG). Tests: `tests/errors/memfix_frame_method.lap`, `memfix_frame_generic.lap`, `memfix_frame_through.lap`, `tests/lang/frame_method_ok.lap`, and `tests/memfix/kernel_frame_method_ok.lap` under QEMU.

**The order of a block (0.45.19).** A variable holds, at a store, a `return` or a call, what its last assignment before it gave it, when that assignment is a statement of a block that holds the store and no other assignment of the variable comes between them, at any depth; then a value copied from another variable is that one's at the copy. Otherwise it holds what any assignment of the function gives it, as before 0.45.19, and the message ends in `(this check does not follow which assignment runs last)`. A store of a frame address, or of a parameter in a summary, in a global `g = e` does not count when a later statement of the same block sets `g` again and nothing between them (nor that value) calls a function, returns, breaks, continues, jumps, declares a name `g`, or uses `g` other than to read or write through it (`*g`, `g.f`, `g[i]`). What this accepts (`forder_ok.lap`) prints `7` and `41`, each on its line:

```
struct Node { v: i64, next: *Node }

let g: i64 = 40;
let gp: *i64 = 0;

fn with(p: *i64) -> i64 {
    gp = p;
    let v = *gp;
    gp = 0;                      // set again before anything can read it
    return v;
}

fn last(out: *Node) -> i64 {
    let t: i64 = 1;
    let n: Node;
    let q: *i64 = &t;
    let v = *q;
    q = &g;                      // the last assignment before the store
    gp = q;
    let o = out;
    o = &n;                      // o points into this frame now
    o.next = &n;
    return v + *gp;
}

fn main() -> i64 {
    let t: i64 = 7;
    let n: Node;
    print_int(with(&t));         // 7
    println("");
    print_int(last(&n));         // 41
    println("");
    return 0;
}
```

With 0.45.18 it did not compile (`with` kept its parameter, `gp = q` held `&t`). What is still refused (`forder.lap`: `q = &g; q = &t; gp = q;`; `gp = q; q = &g;` in a loop after `let q: *i64 = &t;`; and `gp = &t; touch(); gp = 0;`):

```
forder.lap:11:10: error: cannot store q in the global 'gp', which outlives the function: it holds &t (line 10), and 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     11 |     gp = q;
        |          ^
forder.lap:19:14: error: cannot store q in the global 'gp', which outlives the function: it holds &t (line 16), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
     19 |         gp = q;
        |              ^
forder.lap:27:10: error: cannot store &t in the global 'gp', which outlives the function: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     27 |     gp = &t;
        |          ^
3 errors, compilation failed
```

The first: `q` holds `&t` at the store, set right before it. The second is a real escape too: the first time round the loop `q` still holds `&t` (the message keeps the ending because `q` is set again inside the loop). The third: `touch()` could read `gp` while it holds `&t` and keep it. Fix: store the address of a global or of heap memory, or set the global again before any call. Measured with 0.45.18: 10 safe forms were refused (the ones above, in a loop body, after an `if`, a copy taken before the reassignment, a parameter kept only in a variable that is set again, and a global cleared in the summary); 11 `.err` files of `tests/errors/` lose the `(this check does not follow which assignment runs last)` that no longer applies, and `tests/errors/memfix_ret_order.lap` compiles (removed; its case is in `tests/lang/frame_order_ok.lap`). Tests: `tests/errors/memfix_frame_order.lap` (12 forms still refused), `tests/lang/frame_order_ok.lap`, and `tests/memfix/kernel_frame_order_ok.lap` under QEMU.

The order is not followed (anything any assignment gives the variable counts, as before) for a variable whose address is taken (`&q`), in a function with a `label`, in blocks nested deeper than 32, and for a variable assigned more than 256 times in the function (that bounds the cost: a function with 20000 assignments of one pointer compiles in 0.08 s, 0.06 s with 0.45.18). A global cleared before anything reads it is not protected from another thread or an interrupt handler that reads it in between.

**A store through a pointer to a local pointer (0.45.20).** `let pq: **i64 = &q; *pq = &t;` sets `q`. A store that may land in this frame counts as one more assignment of every local whose address is taken (`&q` anywhere in the function) and that can hold a pointer: one declared as a pointer or with a type parameter, or a `let` without a type that is not known to be an integer. Such a store is one through a local pointer (`*pq = e`, `pq[i] = e`, `pq.f = e`, `*(pq + 8) = e`, `**ppq = e`, `*b.p = e` with `b` a local struct), one through a global (a global may hold a frame address until it is set again, see the order above), a frame address given to a function that stores through that parameter (`set(&q, &t)`; `set(pq, &t)` is a store through the local `pq`), and the atomic builtins that store through their first argument (`atomic_store_release`, `atomic_store_seq_cst`, `swap`, and the desired value of `compare_exchange`). Since `&q` is taken, the order of `q`'s assignments is not followed. The message says where the address came from: `it holds &t (line 12, stored through a pointer to it)`. An atomic store is checked like `*p = v` in every other way too: `atomic_store_release(&gp as *volatile u64, &t as u64)` is `cannot store &t in the global 'gp', ...`, and through a parameter, `through the parameter 'out'`. What stays allowed (`fwritten_ok.lap`) prints `40` and `6`, each on its line:

```
let g: i64 = 40;
let gp: *i64 = 0;

fn set(pp: **i64, v: *i64) {
    *pp = v;
}

fn to_global() -> i64 {
    let q: *i64 = 0;
    let pq: **i64 = &q;
    *pq = &g;                    // a global's address
    gp = q;
    return *gp;
}

fn local_use() -> i64 {
    let t: i64 = 5;
    let q: *i64 = &g;
    set(&q, &t);                 // q holds &t now, used only here
    *q = *q + 1;
    return t;
}

fn main() -> i64 {
    print_int(to_global());      // 40
    println("");
    print_int(local_use());      // 6
    println("");
    return 0;
}
```

What is refused (`fwritten.lap`: `*pq = &t; gp = q;`, `set(&q, &t); return q;`, and `atomic_store_release(&gp as *volatile u64, &t as u64);`):

```
fwritten.lap:13:10: error: cannot store q in the global 'gp', which outlives the function: it holds &t (line 12, stored through a pointer to it), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
     13 |     gp = q;
        |          ^
fwritten.lap:20:12: error: cannot return q: it holds &t (line 19, stored through a pointer to it), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn through_call(out: *i64)) and fill it
     20 |     return q;
        |            ^
fwritten.lap:25:48: error: cannot store &t in the global 'gp', which outlives the function: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     25 |     atomic_store_release(&gp as *volatile u64, &t as u64);
        |                                                ^
3 errors, compilation failed
```

Fix: store the address of a global or of heap memory through the pointer, or keep `q` inside the function. Measured with 0.45.19 (hallazgo 89): of 27 forms that let `&t` out through `q` this way, 26 compiled (the one through a global already was an error), and so did 3 atomic stores of `&t` in a global or through a parameter. In 0.45.20 a local integer, struct or array whose address is taken did not get what such a store gives, and every such store counted for every local pointer whose address is taken, so one that is stored, returned or passed to a function that keeps it was refused when the function stored a frame address through some other pointer; since 0.45.21 a store goes only where its pointer may point, integers, structs and arrays included (A store through a pointer sets only what it may point to, below). Tests: `tests/errors/memfix_frame_written.lap` (10 forms), `tests/lang/frame_written_ok.lap`, and `tests/memfix/kernel_frame_written_ok.lap` under QEMU.

**A call through a function pointer (0.45.20).** A call through a local, a parameter or a global that is not a function (`let h = &keep; h(&t);`, see Function pointers) has no summary: the function it runs is not known there. Each of its arguments goes out of the frame like one passed to a function that keeps it, unless the frame lasts as long as the program (`main`, `_start`, a function that never returns); in a summary, a parameter passed to it is kept, so its callers are checked as for `keep`. Integers, the address of a global, a pointer from the caller, and a direct call by the function's name are fine. What stays allowed (`findirect_ok.lap`) prints `42`, `40` and `7`, each on its line:

```
let g: i64 = 40;
let gp: *i64 = 0;

fn add(a: i64, b: i64) -> i64 {
    return a + b;
}

fn peek(p: *i64) -> i64 {
    return *p;
}

fn values() -> i64 {
    let a: i64 = 20;
    let h = &add;
    return h(a, 22);             // integers
}

fn global_addr() -> i64 {
    let h = &peek;
    return h(&g);                // a global's address
}

fn main() -> i64 {
    let t: i64 = 7;
    let h = &peek;
    print_int(values());         // 42
    println("");
    print_int(global_addr());    // 40
    println("");
    print_int(h(&t));            // 7: main's frame lasts as long as the program
    println("");
    return 0;
}
```

What is refused (`findirect.lap`: `let h = &keep; return h(&t);`, and `call(&keep, &t)` with `fn call(h: i64, p: *i64) -> i64 { return h(p); }`):

```
findirect.lap:11:14: error: cannot pass &t to 'h', a function pointer: the function it calls is not known here and may keep it after it returns: 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or call the function by its name so that this check can read what it does
     11 |     return h(&t);
        |              ^
findirect.lap:20:24: error: cannot pass &t to 'call', which passes its parameter 'p' to a function pointer, whose function is not known there and may keep it after it returns: 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or make 'call' call that function by its name
     20 |     return call(&keep, &t);
        |                        ^
2 errors, compilation failed
```

Since 0.45.21 a function that keeps its parameter only by passing it to a function pointer is named so (the second message; in 0.45.20 it said `which keeps its parameter 'p' after it returns (in a global or through one, or by passing it to a function that does)`). Fix: call the function by its name (`peek(&t)` is fine: its summary says it does not keep the pointer), or pass the address of a global or of heap memory. Measured with 0.45.19: the 9 forms of this kind compiled (a local, a global and a parameter holding the function, a variable that holds `&t`, a statement, a local array, `&t + 8`, `&P { ... }`, and a function that passes its parameter on). Refused although safe: a function pointer whose functions only read what they get (a comparison callback given two locals). This is a rule, not a summary: a set of the functions whose address the program takes would not cover a pointer that comes from the firmware or from an integer. Tests: `tests/errors/memfix_frame_indirect.lap` (8 forms), `tests/lang/frame_indirect_ok.lap`, and `tests/memfix/kernel_frame_indirect_ok.lap` under QEMU.

**The receiver of a method declared without a type (0.45.20).** For `k.keep(&t)` the impl is the one for the receiver's type as `expr_ty` sees it, and the check now finds that type also for a `let` without a type, from its initializer, as the compiler binds it: an integer is `i64` (also `2 as u8`, a `u8` variable, a call that returns `u8`), and a pointer keeps its type (`&t`, `&s`, `0 as *i64`, `"..."`, a pointer variable, a call of a function of the program that returns one). It also reads a receiver that is an integer literal, a string, `&v` of a variable, or such a call (`small().keep(&t)`). The type is the one the `let` saw: a name declared later that hides one of its initializer does not change it. Anything else (an arithmetic expression, a field, an element, an enum, a generic call) is still compared with every impl by that name. What stays allowed (`frecv_ok.lap`, an `impl Keep for i64` that stores `p` in `gp`, and impls for `u8` and `*P` that only read it) prints `37` and `19`, each on its line:

```
struct P { x: i64 }

let gp: *i64 = 0;

trait Keep { fn keep(a: Self, p: *i64) -> i64 }

impl Keep for i64 {
    fn keep(a: Self, p: *i64) -> i64 {
        gp = p;
        return a;
    }
}

impl Keep for u8 {
    fn keep(a: Self, p: *i64) -> i64 {
        return *p + 10;
    }
}

impl Keep for *P {
    fn keep(a: Self, p: *i64) -> i64 {
        return a.x + *p;
    }
}

fn small() -> u8 {
    return 3;
}

fn of_struct() -> i64 {
    let t: i64 = 7;
    let s: P;
    s.x = 30;
    let k = &s;                  // k is a *P: the impl for *P runs
    return k.keep(&t);
}

fn by_call() -> i64 {
    let t: i64 = 9;
    return small().keep(&t);     // a u8: the impl for u8 runs
}

fn main() -> i64 {
    print_int(of_struct());      // 37
    println("");
    print_int(by_call());        // 19
    println("");
    return 0;
}
```

0.45.19 refused both calls. What is refused (`frecv.lap`, the same `i64` and `u8` impls, and `let k = 2 as u8; return k.keep(&t);`, which runs the impl for `i64`):

```
frecv.lap:21:19: error: cannot pass &t to 'keep', which keeps its parameter 'p' after it returns (in a global or through one, or by passing it to a function that does): 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or make 'keep' copy the value instead of the pointer
     21 |     return k.keep(&t);
        |                   ^
1 error, compilation failed
```

Fix: declare the type you mean (`let k: u8 = 2;` runs the impl for `u8`), or pass the address of a global or of heap memory. Measured with 0.45.19: 7 calls that run an impl that does not keep the pointer were refused; they compile now, and the 8 that run the impl that keeps it are still refused. Tests: `tests/lang/frame_receiver_ok.lap`, `tests/errors/memfix_frame_receiver.lap` (4 forms, refused by 0.45.19 too), and `tests/memfix/kernel_frame_receiver_ok.lap` under QEMU.

The same type of a `let` without a type makes it an integer offset in `q - k` (0.45.20): `let k = 8; return q - k;` with `q` holding `&t` is `cannot return q - k: it comes from &t (line N), ...`, as with `let k: i64 = 8;` (0.45.19 compiled it; `tests/errors/memfix_frame_offset.lap`, 3 forms).

None of these changed a program of this repository: the `-S` of `tests/`, `examples/` and `bench/` is the same in every mode, and no `.err` of `tests/errors/` changed.

**A frame address kept in an element or a field of a local (0.45.21).** A local array or struct is one value for the check: it holds what any store into one of its parts gave. Such a store is `a[i] = e`, `s.f = e`, `s.arr[i] = e`, `a[i].f = e`, a literal given to it (`let s: Box = Box { p: &t, v: 0 };`, `s = Box { ... };`), a store through a pointer that may point into it (`ps.p = e` with `ps = &s`, `*pa = e` with `pa = &a[0]`), a function that stores through `&a[0]` or `&s`, and an atomic store on `&a[0]`. Reading one of its parts (`a[j]`, `s.p`, `s.arr[1]`, `a[1].p`), copying it whole (`let s2: Box = s;`, `s2 = s`), returning it by value, passing it by value to a function that keeps it, or storing it in a global gives what it holds. The integer fields of a struct are kept apart (a struct has a second value for them): `s.v` of an integer field `v` gives what was stored in an integer field (`s.v = &t as i64`), not what `s.p` holds; a store into a field through a pointer whose struct type is known (declared, or the type of a `let` without one) goes to the one or the other, and one whose part is not known goes to both. A value read through a local pointer in one step (`*pq`, `pq[i]`, `ps.p`, `*b[0]`) gives what is stored where that pointer may point (below). The message says where the address was kept: `it comes from &t (line 8, stored in an element or a field of 'a')`; returning the struct itself says `keep in 's' the value itself, or the address of a global or of heap memory`. What stays allowed (`fpart_ok.lap`) prints `50` and `11`, each on its line:

```
struct Box { p: *i64, v: i64 }

let g: i64 = 40;

fn elements() -> i64 {
    let t: i64 = 10;
    let a: [*i64; 2];
    a[0] = &t;                   // a frame address in an element, used only here
    a[1] = &g;
    return *a[0] + *a[1];
}

fn fields() -> i64 {
    let t: i64 = 3;
    let b: Box = Box { p: &t, v: 4 };
    let pb: *Box = &b;
    return b.v + pb.v + *b.p;    // the integer field is read apart from p
}

fn main() -> i64 {
    print_int(elements());       // 50
    println("");
    print_int(fields());         // 11
    println("");
    return 0;
}
```

What is refused (`fpart.lap`: `a[0] = &t; gp = a[0];`, `s.p = &t; s.v = 0; return s;` in `fn whole() -> Box`, and `let ps: *Box = &s; ps.p = &t; gp = s.p;`):

```
fpart.lap:9:11: error: cannot store a[0] in the global 'gp', which outlives the function: it comes from &t (line 8, stored in an element or a field of 'a'), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
      9 |     gp = a[0];
        |           ^
fpart.lap:17:12: error: cannot return s: it holds &t (line 15, stored in an element or a field of 's'), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); keep in 's' the value itself, or the address of a global or of heap memory
     17 |     return s;
        |            ^
fpart.lap:25:12: error: cannot store s.p in the global 'gp', which outlives the function: it comes from &t (line 24, stored in an element or a field of 's'), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
     25 |     gp = s.p;
        |            ^
3 errors, compilation failed
```

Fix: keep in the array or the struct the value itself, or the address of a global or of heap memory, or use what it points to only inside the function. Measured with 0.45.20 (hallazgo 94): 21 forms compiled, among them every one above, by a variable index, an array of structs, a field array, a copy, a call that keeps it, a store through a parameter, a function that stores through `&a[0]`, a literal, a whole struct copied or stored, a read through a pointer, and a store in a loop; so did 5 forms through an integer field. A store through a pointer kept in a part of a local is one through that pointer, so the local comes from where the pointer does: `h.next = out; h.next.p = &t;` and `a[0] = out; a[0].p = &t;` are `cannot store &t through 'h', which comes from the parameter 'out', whose memory the caller keeps: ...` (hallazgo 95; 4 forms compiled with 0.45.20). Tests: `tests/errors/memfix_frame_part.lap` (20 forms), `tests/lang/frame_targets_ok.lap`, and `tests/memfix/kernel_frame_targets_ok.lap` under QEMU.

**A store through a pointer sets only what it may point to (0.45.21).** For each pointer the check keeps the locals it may point into: the variable of each frame address it gets (`&q`, `&a[i]`, `&s.f`, an array used as a value), and, through copies (`let p2 = p;`), calls that give back their argument and pointers read in one step through another one (`let p = *pp;`, `let n = ps.next;`), the ones those may point into; for a local array or struct, the ones the pointers kept in it may point into. A store through a pointer (`*p = e`, `p[i] = e`, `p.f = e`, `**pp = e`, a function that stores through it, an atomic builtin on it) is an assignment of those locals only, whatever their type: a pointer, an integer (`*pn = &t as i64` with `pn = &n`: `n` holds `&t`), an array or a struct (see above). A pointer whose origin is not followed (a call that does not give back its argument, arithmetic not followed; `&P { ... }` until 0.45.23, which points to its literal since) still counts for every local whose address is taken and that can hold a pointer (declared as a pointer or with a type parameter, a `let` without a type that is not an integer, a struct, an array whose elements are not integers; since 0.45.23 every local whose address is taken, an integer too). What stays allowed (`ftargets_ok.lap`) prints `7`:

```
let g: i64 = 40;
let h: i64 = 2;
let gp: *i64 = 0;

fn set(pp: **i64, v: *i64) {
    *pp = v;
}

fn two() -> i64 {
    let t: i64 = 5;
    let q: *i64 = &g;
    let r: *i64 = &g;
    set(&q, &t);                 // only q can get &t
    set(&r, &h);
    gp = r;                      // 0.45.20 refused this
    return *q + *gp;
}

fn main() -> i64 {
    print_int(two());            // 7
    println("");
    return 0;
}
```

What is refused (`ftargets.lap`: `let pp: **i64 = &q; if (c > 0) { pp = &r; } *pp = &t; gp = r;`, so `pp` may point to `r`):

```
ftargets.lap:13:10: error: cannot store r in the global 'gp', which outlives the function: it holds &t (line 12, stored through a pointer to it), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
     13 |     gp = r;
        |          ^
1 error, compilation failed
```

Fix: store the address of a global or of heap memory through the pointer, or keep the local inside the function. Measured with 0.45.20: 7 of 8 safe forms of a store through one pointer and an escape of another local were refused (through `*pq`, by `set(&q, ...)`, then kept, returned, stored through a parameter, after a copy of the pointer, in a branch); they compile now, and 2 forms where the pointer may point to the local that leaves (a branch, a call that gives back its argument) are still refused. An integer that gets `&t as i64` through a pointer (2 forms) compiled with 0.45.20. Tests: `tests/errors/memfix_frame_into.lap`, `tests/lang/frame_targets_ok.lap`, and `tests/memfix/kernel_frame_targets_ok.lap` under QEMU.

**`&q.a[i]` below a pointer (0.45.21).** An element of an array field, or a field of a struct field, of what a pointer `q` points to comes from `q`, as `&q[i]` and `&q.f` do: `&q.a[i]`, `&q.inner.a[i]`, `&q.inner.f`, when the type of `q` is a pointer to a struct (declared, or the type of a `let` without one). `let t: Arr; let q: *Arr = &t; return &q.a[1];` is `cannot return &q.a[1]: it comes from &t (line 13), and 't' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn element(out: *i64)) and fill it`; with 0.45.20 it compiled (3 forms, `tests/errors/memfix_frame_into.lap`). `fn at(q: *Arr) -> *i64 { return &q.a[2]; }`, with `q` from the caller, is fine. A field that is a pointer is read, not stepped into: since 0.45.22 `&q.p.a[1]` comes from what `q.p` holds (A read of more than one step, below).

The three rules of 0.45.21 changed no program of `tests/`, `examples/` or `bench/` (the `-S` is the same in the 7 modes) and no `.err` of `tests/errors/` but the one of `memfix_frame_indirect.lap`, whose `call` case has the new message of a function pointer (above); `tests/errors/memfix_addr_of_ptr.lap` got a second error (`return *q as i32` after `let q: *i64 = &p;` returns `&x` as an integer) and returns 0 now.

**What a function gives back that it reads through its parameter (0.45.22).** A function's summary also says what it may give back that it read through a parameter: in one step (`return *pp`, `return b.p`, `return a[i]`) or in more (`return **ppp`, `return n.next.p`), and whether the last step reads an integer field of a struct (`return b.v`), which is kept apart from its pointer fields as above. It is found like the rest of the summary: through `let r = *pp; return r;`, another function that gives back what it reads (`return first(pp)`), a generic (its template) and the impls a method call may run. A call reads that through its argument, as `*pq` would: `gp = first(&q)` with `q = &t` is `cannot store first(&q) in the global 'gp', which outlives the function: it comes from &t (line 9), ...`, and so is a store of it through a parameter, a return, and a pass to a function that keeps it. The atomic builtins that give back a value read through their pointer (`atomic_load_acquire`, `atomic_load_seq_cst`, `swap`, `fetch_add`, `atomic_add`, `compare_exchange`) read through their first argument in one step. A call that may give back more than one of its arguments (`fn either(a: *i64, b: *i64) -> *i64` that returns `a` or `b`) gives what any of them gives (0.45.21 followed only the first, so `return either(pg, &t)` compiled). A value read through a pointer whose origin is not followed (a call that does not give back its argument, arithmetic not followed: `(&q as i64 * 1) as **i64`) gives what any local whose address is taken holds (for an integer field, what their integer fields hold), since it may point to any of them. `let x: *i64 = first(&q); return *x;` with `q = &t`, `gp = first(&q)` with `q = &g`, and `getv(&b)` that returns an integer field of a struct whose pointer field holds `&t` are fine. Measured with 0.45.21: 26 forms that let `&t` out this way compiled; 12 safe forms compile with both. Tests: `tests/errors/memfix_frame_read.lap` (14 forms), `tests/lang/frame_reads_ok.lap`, and `tests/memfix/kernel_frame_reads_ok.lap` under QEMU.

**A read of more than one step (0.45.22).** A value read through a pointer that is itself read (`**ppq`, `ppq[0][0]`, `***p3`, `pa.next.p` with `pa: *Node` and `next: *Node`) is followed step by step: each step reads what may be stored where the pointer of the step before may point, as one step does. A field that is a pointer to a struct gives the type of the next step, so its integer fields are kept apart too (`pa.next.v`). The address of a part of what a pointer field points to comes from that pointer field: `&q.p.a[1]` from what `q.p` holds, for a local struct `q` and for a pointer to one (`&pq.p.a[1]`). `gp = **ppq` with `ppq = &pq`, `pq = &q`, `q = &t` is `cannot store **ppq in the global 'gp', which outlives the function: it comes from &t (line 9), ...`. Measured with 0.45.21: the 8 forms compiled. Tests: `tests/errors/memfix_frame_chain.lap` (8 forms).

**A store through a pointer a call gives back (0.45.22).** A function that stores through an argument (`fn set(pp: **i64, v: *i64) { *pp = v; }`), and `*p = e`, may get a call as that pointer: `set(next(out), &t)`, `*next(out) = &t` with `fn next(p: **i64) -> **i64 { return p; }`. The place of the store is then that of each argument the call may give back (again for a call), and, when it gives back what it reads through an argument, the place a store through that argument goes (`set(first(out), &t)` with `fn first(ppp: ***i64) -> **i64 { return *ppp; }` stores through `*out`): `set(next(out), &t)` is `cannot pass &t to 'set', which stores its parameter 'v' through its parameter 'pp', so it would be stored through the parameter 'out', whose memory the caller keeps: ...`; `*next(out) = &t` is `cannot store &t through the parameter 'out', whose memory the caller keeps: ...`; `set(next(&gq), &t)` stores in the global `gq`. A function that does it with its parameter (`set(next(out), v)`) stores `v` through `out` in its summary. `set(next(&q), &t)` with a local `q` is fine (it sets `q`). Measured with 0.45.21: the 6 forms compiled. Tests: `tests/errors/memfix_frame_through_call.lap` (6 forms).

**What else a call may give back (0.45.35).** 0.45.22 followed only the arguments a call gives back. A function cannot give back an address of its own frame, so what it gives back that is not one of its arguments is memory outside the caller's frame (a global, the heap, a pointer read from either). Since 0.45.35 a function's summary also says whether it may give back such a value (`AstNode.gives_other`): a `return` of something that is not a parameter, what comes from one (`q + 8`, a call that gives back `q`) or what is read through one (`*pp`; what is read through a global is such a value). A returned local is one too, since the order of its assignments is not followed there. A store whose place starts at a call (`*f() = e`, `f().next = e`, `f()[i] = e`, `f().q[i] = e`, `*(f() + 8) = e`, and a call given to a function that stores through that parameter, `set(f(), &t)`) whose function may give back such a value, or that has no summary (a builtin such as `malloc`, a call through a function pointer), is a store where the value outlives the function: `cannot store &x through the pointer that 'slot' gives back, into memory outside this frame, which outlives the function: 'x' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory` (`callesc.lap`, README). A call that gives back only its arguments is followed as before. A field of a struct that a call returns by value is a temporary of this frame and is not such a place (what a pointer field of it points to is, since 0.45.36: below). 0.45.34 compiled each of these forms, also with a function that gives back its argument on one path and `&g` on another. Refused although safe: a function that gives back a local copy of its parameter (`let r = q; return r;`), used to store a frame address into this frame; return the parameter itself. Tests: `tests/errors/memfix_frame_call_place.lap` (14 forms), `memfix_frame_call_struct.lap`, `tests/lang/frame_call_place_ok.lap`.

**Through a pointer of a struct a call returns, or a local from such a call (0.45.36).** The temporary of a call that returns a struct by value, and its parts held in line (a struct field, an array field), are storage of this frame; what a pointer field of it points to is not: `mk().p.x = e`, `*mk().q = e`, `mk().q[0] = e`, `mkw().s.p.x = e` and `keep(mk().p, &t)` are stores through what the call gives back, as `slot().p = e` is. And a variable that gets what such a call gives back (`let p = getp();`, `let s = mk();`, a part of the struct it returns, or a value read through what it gives back) comes from that call: a store through it (`p.x = &y`, `s.p.x = &y`) is `cannot store &y through 'p', which comes from what 'getp' gives back, memory outside this frame, which outlives the function: 'y' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory`. 0.45.35 compiled these. A call that gives back only its argument is followed as before (`wrap(&t).p.x = &y` stores into `t`). Tests: `tests/errors/memfix_frame_call_value.lap` (8 forms), `tests/lang/frame_call_struct_ok.lap`.

**The hint of `main` (0.45.22).** `main` and `_start` have no caller, so the hint of a frame address they return does not offer a pointer from the caller: `return the value instead (the i64 itself, not its address)` (0.45.21 added `or take a pointer from the caller (fn main(out: *i64)) and fill it`, and `fn _start(...)` for the same file built for `--flat` with `main` renamed). Tests: `tests/errors/memfix_frame_entry.lap`, `tests/errors/ptr_as_int.lap`.

The four rules of 0.45.22 changed no program of `tests/`, `examples/` or `bench/` (the `-S` is the same in the 7 modes) and no `.err` of `tests/errors/` but the one of `ptr_as_int.lap` (the hint of `main`).

**What a function keeps or stores that it reads through its parameter (0.45.23).** A function's summary also says what it keeps after it returns (in a global, through one, or by passing it to a function that does), and what it stores through each other parameter, of what it reads through a parameter, in the four ways of what it gives back (one step or more; an integer field apart). It is found like the rest of the summary: through a `let`, another function, a generic, a method, a function pointer the function calls with what it read, a loop, an atomic store (`atomic_store_release(o, *p)`). A call reads that through its argument: kept, or stored through an argument that outlives the frame, a frame address there is an error; stored through a pointer to a local, the local gets it. This prints `40` and then `6`, each on its line:

```
let g: i64 = 40;
let gp: *i64 = 0;

fn leak(pp: **i64) { gp = *pp; }
fn put(o: **i64, pp: **i64) { *o = *pp; }

fn main() -> i64 {
    let q: *i64 = &g;
    leak(&q);                    // keeps &g
    print_int(*gp);
    println("");
    let t: i64 = 6;
    let p: *i64 = &t;
    let r: *i64 = &g;
    put(&r, &p);                 // r gets &t, used only here
    print_int(*r);
    println("");
    return 0;
}
```

In a function other than `main`, `let q: *i64 = &t; leak(&q);` is `cannot pass &q to 'leak', which keeps what it reads through its parameter 'pp' after it returns (in a global or through one, or by passing it to a function that does): what is read through it holds &t (line 13), and 't' lives in this function's frame, which is gone after the return; store in what &q points to the address of a global or of heap memory, or make 'leak' copy the value it reads instead of the pointer`, and `put(out, &q)` with a parameter `out` is `cannot pass &q to 'put', which stores what it reads through its parameter 'pp' through its parameter 'o', so it would be stored through the parameter 'out', whose memory the caller keeps: what is read through it holds &t (line 19), ...` with the same fix. Measured with 0.45.22: 29 forms compiled. Tests: `tests/errors/memfix_frame_keeps_read.lap` (13 forms), `memfix_frame_stores_read.lap` (9), `tests/lang/frame_keeps_ok.lap`, and `tests/memfix/kernel_frame_keeps_ok.lap` under QEMU.

**A part of the struct a call returns by value (0.45.23).** `f(x).p`, `f(x).s.p` and `f(x).a[i]` of a struct `f` returns by value come from where the call's value does (0.45.22 followed `let r = f(x); r.p` only). Since the summary says which arguments a function may give back but not in which field, a struct that gets a frame address from a call has it in its integer fields too. With `fn mk(x: *i64, v: i64) -> S { return S { p: x, v: v }; }`, this prints `43` and then `7`, each on its line:

```
gp = mk(&g, 0).p;                // &g may be kept
print_int(*gp + 3);
println("");
gx = mk(&g, 7).v;
print_int(gx);
println("");
```

`gp = idb(s).p` with `fn idb(s: S) -> S { return s; }` and `s.p = &t` is `cannot store idb(s).p in the global 'gp', which outlives the function: it comes from &t (line 17, stored in an element or a field of 's'), ...`; with `fn mki(x: *i64) -> S { return S { p: 0, v: x as i64 }; }`, `let r: S = mki(&t); gx = r.v;` is `cannot store r.v in the global 'gx', which outlives the function: it comes from &t (line 23), ...`. Fix: as for any store of a frame address. Measured with 0.45.22: 11 forms compiled. Tests: `tests/errors/memfix_frame_call_part.lap` (11 forms).

**A value read through `&P { ... }`, and an integer set through a pointer not followed (0.45.23).** A pointer to `&P { ... }` reads, and stores into, what the literal's fields hold, its integer fields apart (0.45.22 treated it as a pointer whose origin is not followed). A store through a pointer whose origin is not followed reaches every local whose address is taken, also an integer or an array of integers (0.45.22 left those out). This prints `6` and then `9`, each on its line, with `fn opaque(p: *i64) -> *i64 { return (p as i64 * 1) as *i64; }`:

```
let t: i64 = 2;
let q: *S = &S { p: &t, v: 4 };
print_int(q.v + *q.p);           // read only here
println("");
let n: i64 = 0;
let pn: *i64 = opaque(&n);
*pn = 9;                         // a number, not an address
print_int(n);
println("");
```

`let q: *S = &S { p: &t, v: 0 }; gp = q.p;` is `cannot store q.p in the global 'gp', which outlives the function: it comes from &t (line 12), ...`, and `*pn = &t as i64; gx = n;` is `cannot store n in the global 'gx', which outlives the function: it holds &t (line 20, stored through a pointer to it), ...`. Fix: as for any store of a frame address. Measured with 0.45.22: 8 forms compiled. Tests: `tests/errors/memfix_frame_lit_read.lap` (5), `memfix_frame_unknown_int.lap` (3).

**The message of a value read through a pointer (0.45.23).** A value that got a frame address by a read through a pointer holds what any assignment stored where the pointer may point; its message says `read through a pointer` (or `stored through a pointer to it and read back through a pointer`, `stored in an element or a field of 's' and read back through a pointer`) instead of `(this check does not follow which assignment runs last)`, which is about the assignments of the variable itself: `let q: *i64 = &g; let pq: **i64 = &q; *pq = &t; let r: *i64 = *pq; gp = r;` is `cannot store r in the global 'gp', which outlives the function: it holds &t (line 8, stored through a pointer to it and read back through a pointer), and 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory`. Tests: `tests/errors/memfix_frame_read_msg.lap`; `memfix_frame_chain.err` changed (line 30).

The rules of 0.45.23 changed no program of `tests/`, `examples/` or `bench/` (the `-S` is the same in the 7 modes) and no `.err` of `tests/errors/` but `memfix_frame_chain.err` (the message above).

**`q - k` for any `k` that is not an address (0.45.27).** `q - k` of a frame address comes from `q` unless `k` is an address as its declarations say: `&x`, a string, a cast to a pointer, a variable, a call, a global or a field whose type is a pointer, or a global array; then `q - k` is a difference of two addresses, a number. 0.45.26 followed only a literal, a variable of an integer type and arithmetic of those, so with `k` a global, a field, an element, a call, `*p`, a method, `sizeof` or a `let` of one of them the address left the frame (13 forms compiled). With `let gk: i64 = 8;`, this prints `27`:

```
fn gap() -> i64 {
    let a: [i64; 4] = [1, 2, 3, 4];
    let q: *i64 = &a[3];
    let p0: *i64 = &a[0];
    let d: i64 = q - p0;         // two addresses: a number
    return d + *(q - gk);        // q - gk stays in the frame: a[2]
}
```

and `return &t - gk;` in `fn below() -> *i64` is `cannot return &t - gk: it comes from &t (line 5), and 't' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn below(out: *i64)) and fill it`. Fix: as for any frame address. Tests: `tests/errors/memfix_frame_offset_any.lap` (12 forms), `tests/lang/frame_parts_ok.lap`.

**An asm and an address of the frame (0.45.27).** The check does not read assembly. In a function whose frame ends when it returns (not `main`, `_start` or one that never returns; a `naked` function has no frame of its own and is not checked), these are errors: an `asm` that reads `rbp` or `rsp` (any width) as a value, which is an operand after the first, an operand of `push` or `xchg`, or inside the memory operand of `lea` (`mov rax, [rbp-8]`, `mov esp, 0x6000` and `sub rsp, 32` do not read it as a value); an `asm` that moves data in a function that takes an address of its frame anywhere (`&t`, an array as a value, `&P { ... }`), since that address may be in a register or a local the `asm` reads; and passing a frame address to a function with an `asm` that moves data: its summary keeps every parameter, and what it reads through each. An `asm` made only of `cli`, `sti`, `hlt`, `nop`, `pause`, `cld`, `std`, `clc`, `stc`, `cmc`, `mfence`, `lfence`, `sfence`, `ud2`, `int3` and labels moves no data. With `let gres: i64 = 0;`, this prints `42`:

```
fn keep_value(n: i64) -> i64 {
    asm("mov [gres], rdi");      // gets a number, not an address
    return 0;
}

fn twice() -> i64 {
    let t: i64 = 21;
    let q: *i64 = &t;
    asm("nop");                  // moves no data
    keep_value(*q * 2);
    return gres;
}
```

With `let gp: *i64 = 0;`, `asm("mov [gp], rbp");` in a function is `this asm reads rbp, an address of this function's frame, which is gone after the return, and the frame check does not read assembly to see where it goes; take the address in the language (&x as i64), which the check follows, or keep the asm in main, _start or a function that never returns`; `let t: i64 = 1; let q: *i64 = &t; asm("mov [gp], rax");` is `this asm is in a function that takes &t (line 9), an address of its frame, and the frame check does not read assembly, so it cannot tell whether the asm keeps that address after the return; move the asm to a function that gets only values (no address of a frame), or keep that storage in a global or in heap memory`; and `put(&t)` with `fn put(p: *i64) { asm("mov [gp], rdi"); }` is `cannot pass &t to 'put', which has an asm, and the frame check does not read assembly: it may keep its parameter 'p' after it returns: 't' lives in this function's frame, which is gone after the return; pass the value itself, or the address of a global or of heap memory`. 0.45.26 compiled the 10 forms measured. Fix: what each message says. It refuses safe code too, such as `asm("int 32")` after `lidt(&idtr)` in the same function; `tests/usermode/kernel.lap` and `tests/memfix/kernel_entry_address_ok.lap` did that and now load the descriptor in a function of their own, and the first took `rbp` in an `asm` of its `interrupt fn`, now `&here as i64` of a local. Tests: `tests/errors/memfix_frame_asm.lap`, `tests/memfix/kernel_frame_parts_ok.lap` under QEMU.

**An integer field of a struct, into a function and out of one (0.45.27).** A function's summary says which parameters it may give back in an integer field of the struct it returns (`gives_ints`), so `gx = mk(&t, 7).v` with `fn mk(x: *i64, n: i64) -> S { return S { p: x, v: n }; }` stores the 7, also through `let r: S = mk(&t, 8); gx = r.v;`, a struct built field by field, a struct field of a struct and a `return` (0.45.26 refused the 6 forms: the address could be in any field). Since 0.45.29 what a function reads through a parameter and gives back is apart in the same way (`gives_read_ints`): `gx = mkr(&q, 7).v` with `fn mkr(pp: **i64, n: i64) -> S { return S { p: *pp, v: n }; }` and `q = &t` stores the 7 (0.45.28 refused it, and the same through a `let`, another function, an integer field read through a pointer and a struct built field by field); `v: *pp as i64` is still refused. An integer field of a struct passed by value brings what the caller put there (hallazgo 109): with 0.45.26 `fn keepv(b: S) { gx = b.v; }` and `s.v = &t as i64; keepv(s);` compiled, and so did giving `b.v` back or rebuilding the struct with it (4 forms). Since 0.45.29 that part of the parameter has its own bit in the summary (bit 32 + i next to bit i), so a function that keeps or gives back only the integer fields of `b` is checked against what the caller's integer fields hold: `keepv(s)` and `gx = getv(s)` with `s.p = &t` and `s.v = 10` compile (0.45.28 refused them; also passed on, nested, generic, a method and a literal), and with `s.v = &t as i64` they are refused as before. Where the summary does not keep them apart (a store through another parameter, a read through the parameter, a call that may give back more than one argument), the integer fields count as the whole parameter. Tests: `tests/lang/frame_int_part_ok.lap`, `tests/errors/memfix_frame_int_part.lap` (17 forms) and `tests/memfix/kernel_frame_int_part_ok.lap` under QEMU. With `struct S { p: *i64, v: i64 }` and `let gx: i64 = 0;`, this prints `20`:

```
fn mk(x: *i64, n: i64) -> S {
    return S { p: x, v: n };
}

fn count() -> i64 {
    let t: i64 = 5;
    gx = mk(&t, 7).v;            // v holds n, not &t
    let r: S = mk(&t, 8);
    return gx + r.v + *r.p;
}
```

and `keepv(s)` above, with `s` set by a literal and then by `s.v = &t as i64;`, is `cannot pass s to 'keepv', which keeps the integer fields of its parameter 'b' after it returns (in a global or through one, or by passing it to a function that does): it holds &t (line 12, stored in an element or a field of 's'), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); keep a number, or the address of a global or of heap memory, in the integer fields of s` (since 0.45.32; until 0.45.31 the fix said `keep in the integer fields of s a number, or the address of a global or of heap memory`, and for a struct literal it says `build S { ... } with a number, or the address of a global or of heap memory, in its integer fields`). Until 0.45.29 it said `which keeps its parameter 'b'` and ended in `pass the address of a global or of heap memory, or make 'keepv' copy the value instead of the pointer`, the fix for a pointer. Fix: keep a number in the field, not an address. Tests: `tests/errors/memfix_frame_struct_param.lap`, `tests/lang/frame_parts_ok.lap`.

**The ending "(this check does not follow which assignment runs last)" (0.45.30).** A frame message ends so when the value may come from any assignment of the variable rather than from the last one before the store, the `return` or the call. Since 0.45.30 it is left out when one statement at most assigns or stores into the variable (counted by statement: `let s: S = S { ... };` is one, `let s: S;` with no value is none, the integer fields of a struct count the statements of the struct; when the address of the variable is taken, a store through a pointer may set it and the ending stays): with `let s: S = S { p: &g, v: &t as i64 }; keepv(s);` the message ends at `which is gone after the return;` and the fix, and with `let s: S = S { p: 0, v: 0 }; s.v = &t as i64; keepv(s);` (two statements) it keeps the ending. Only the text changes: the same programs are refused. Six `.err` of `tests/errors/` changed for it: `memfix_frame_call_part`, `memfix_frame_chain`, `memfix_frame_int_part`, `memfix_frame_part`, `memfix_frame_read`, `memfix_frame_struct_param`.

**The fields of a local struct, apart (0.45.31).** Each field of a local struct or struct parameter that is not an integer has its own place in the check (`add_frame_fields`), next to the one of its integer fields (0.45.21): it gets what the struct gets as a whole (a literal field by field, `s = s2` field by field, a store through a pointer to the struct, or by a call through `&s`, into every field) and what is stored in that field or in a part of it, and a read of `s.p`, `s.p.x` or `s.p[i]` holds that. A struct field held in line shares one place for all its fields, and the integer fields inside it too. A function's summary has a third bit per parameter (`FRAME_PTR_PART + i`) for "only the fields that are not integers", so `fn keepp(b: S) { gp = b.p; }`, passed on, a method, a literal and a function that gives `b.p` back are checked against what those fields of the argument hold. With `struct S { p: *i64, q: *i64, v: i64 }`, `r.q = &t; gp = r.p;` and `s.v = &t as i64; keepp(s);` compile (0.45.30 refused both; the README has `fields.lap`), and `keepp(S { p: &g, q: &t, v: 0 })` is `cannot pass S { ... } to 'keepp', which keeps the fields of its parameter 'b' that are not integers after it returns (in a global or through one, or by passing it to a function that does): it comes from &t (line 16), and 't' lives in this function's frame, which is gone after the return; build S { ... } with the address of a global or of heap memory in those fields` (0.45.31 ended `keep in those fields of S { ... } the address of a global or of heap memory`; 0.45.30: `which keeps its parameter 'b'` and the fix for a pointer). Fix: keep in the field that leaves the function the address of a global or of heap memory. Measured with 55 probes: 0.45.30 compiled 1 of 20 safe forms, 0.45.31 compiles 17; the 35 unsafe forms are refused by both. Tests: `tests/lang/frame_field_part.lap`, `tests/errors/memfix_frame_field_part.lap`.

The frame rules of 0.45.27 changed no program of `tests/`, `examples/` or `bench/` but the two kernels above, and no `.err` of `tests/errors/`.

**`main` called in the program (0.45.32).** The frame of `main` and `_start` lasts as long as the program, so they may keep the address of a local in a global or pass it to a function that keeps it (`frame_lasts_program`). Not when the program calls them (from another function, from themselves) or takes their address (`&main`): that call returns while the program goes on, and the frame is gone. Then they are checked like any function, and the message says why: `'t' lives in this function's frame, which is gone after the return ('main' is called in this program, so it returns like any function)` (the README has `mainc.lap`). Fix: keep the value or the address of a global or of heap memory, or move the body of `main` to a function that both call. 0.45.31 compiled the 4 unsafe forms of 6 probes. Tests: `tests/errors/frame_main_called.lap`, `frame_main_addr.lap`, `tests/lang/main_called.lap`.

**A global set again before the return, with another thread or an interrupt function (0.45.32).** Since 0.45.19 `g = &t;` compiles when a later statement of the same block sets `g` again and nothing between the two can read it (`frame_global_cleared`). In a program that spawns a thread (`thread_spawn`) or has an `interrupt fn`, that code may run between the two stores and keep the address, so the store is refused as any other, and the message says `in the global 'gp', which outlives the function, and another thread or an interrupt function may read it at any time` (the README has `beside.lap`). Fix: give the other side the address of a global or of heap memory, or the value. 0.45.31 compiled the 3 unsafe forms of 5 probes. Tests: `tests/errors/frame_global_thread.lap`, `frame_global_interrupt.lap`, `tests/lang/frame_global_set_again.lap`. Not seen in 0.45.32: a `naked` handler that the program puts in the IDT itself (below).

**A global set again before the return, with a `naked` function whose address is taken (0.45.33).** A program puts a `naked` handler in the IDT with its address (`set_gate(32, &isr)`), and from there it runs between any two statements. A program that takes the address of a `naked` function anywhere (`&isr`) counts as one with an interrupt function (`runs_beside`), and the message names it: `in the global 'gp', which outlives the function, and the naked function 'isr', whose address the program takes, may run as an interrupt handler and read it at any time` (the README has `naked.lap` and `nakedok.lap`, which prints `10`). Fix: give the handler the address of a global or of heap memory, or the value. A `naked` function whose address is never taken does not count. 0.45.32 compiled the 3 unsafe forms of 7 probes. Test: `tests/errors/frame_global_naked.lap` (`--freestanding`).

**An `asm` or `label_addr` that loads a `naked` function's address (0.45.34).** They take the address as `&isr` does (`naked_address`): `label_addr(isr)`, and an instruction of an `asm` with the function's name as an operand, outside brackets or in the brackets of `lea` (`push isr`, `mov rax, isr`, `mov qword [rdi], isr`, `lea rax, [rel isr]`), unless the instruction is a `call`, a jump or a `loop` (`asm_loads_label`). The name is matched as nasm reads a label (case counts; `isr_count` is another label). Not counted: `call isr`, `jmp isr`, `mov rax, [isr]` (it reads the bytes of the code). The message is the one of `&isr` (the README has `nakedasm.lap` and `nakedasmok.lap`, which prints `10`; `nakedasm.lap` has `asm("lea rax, [rel isr]");` in `main` and `gp = &t;` in `work`):

```
nakedasm.lap:8:10: error: cannot store &t in the global 'gp', which outlives the function, and the naked function 'isr', whose address the program takes, may run as an interrupt handler and read it at any time: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
```

Fix: as above; or `call` the function if the `asm` only needs to run it. 0.45.33 compiled the 10 unsafe forms of 21 probes. In this repository the only such `asm` is `push user_code` of `tests/usermode/kernel.lap` (the entry to ring 3), which compiles as before. Tests: `tests/errors/frame_global_naked_asm.lap`, `frame_global_naked_label.lap` (`--freestanding`), `tests/freestanding/naked_asm_call.lap`.

Not followed, and so still compiled: nothing that the probes of 0.45.17 to 0.45.34 found (the list is the same in DESIGN_SECURITY §2.7). Since 0.45.27 `q - k` with `k` of a type not followed and what an `asm` writes, since 0.45.32 `main` called from another function and another thread or an interrupt function reading a global before it is set again, since 0.45.33 a `naked` function whose address is taken with `&`, and since 0.45.34 one whose address an `asm` or `label_addr` loads, are no longer in this list (above).

Refused although safe: a method call whose receiver has no declared type and an initializer whose type is not followed (above), when some impl by that name (not the one that runs) keeps the parameter; what the order above does not reach (a branch, a loop, a variable whose address is taken or set by a part or through a pointer: `let q: *i64 = &t; q = &g; leak(&q);` too); a global set again only after a call; the other parts of a local array or struct that holds a frame address in one of them (`a[0] = &t; a[1] = &g; gp = a[1];`, also after `a[0] = &g`), except its integer fields and, since 0.45.31, its other fields one by one (not the fields of a struct field held in line: `w.s.q = &t; gp = w.s.p;`), and a field stored twice in a row (`s.p = &t; s.p = &g; gp = s.p;`); a local whose address is taken (since 0.45.23 also an integer), when a store through a pointer whose origin is not followed writes a frame address; a value read through a pointer whose origin is not followed, when some local whose address is taken holds a frame address; a frame address passed to a function pointer whose functions do not keep it; since 0.45.27, `q - k` with `k` an element or a value read through a pointer that holds an address (`&t - ptrs[0]` stored in a global; it counts as an offset), an `asm` that moves data next to a frame address or receives one even when it does not keep it, and a struct passed by value to a function that keeps or gives back only one of its fields that are not integers when another of them holds a frame address (`keepp(s)` keeping `b.p` with `s.q = &t`: the summary tells the integer fields from the others, not one field from another). Until 0.45.30 also, with an integer field that held a frame address, a function that keeps only the pointer field (0.45.27 and 0.45.28 also refused keeping an integer field when the pointer field held one), and passing the pointer field alone, `keepp(s.p)` with `fn keepp(p: *i64)`; both compile since 0.45.31 (above).

### Local arrays and `&a[i]`

A local `[T; N]` holds its elements at their real size, one after the other: `a[i]` is at `i * sizeof(T)` from the start of the array. The frame still reserves at least 8 bytes per element (see Stack probing above), so `[u8; 3]` occupies 24 bytes of the frame and its elements are the first 3.

**The bound is the length `N`, for every element type (0.45.2).** In hosted code, and with `--checked`, these accesses to an element of a local array compare the index with `N`: a read (`a[i]`, `a[i].x`, `sum(a[i])`, `let t: P = a[i]`), a store (`a[i] = v` of an integer or a pointer since 0.45.7, `a[i] = q` of a whole struct, `a[i].x = v`, `a[i].p.y = v`), and `&a[i]`. They are not compared inside `unsafe`, for an index that a `for` proves, for the index of a hosted `-O2` `i = C; while (i < lim)` when the array has at least `lim` elements, and in `--freestanding`, `--flat` and `--boot` without `--checked`; a `naked` or `bits 16`/`bits 32` function has no local arrays. An index outside `[0, N)` writes `Array bounds error` and a newline to standard error (19 bytes; before 0.45.19 the last byte was a backslash and there was no newline, as the other traps have) and exits with code 1, before anything is read or written; in a kernel built with `--checked` it executes `ud2` instead (0.45.9, see Bounds traps in a kernel). Before 0.45.2 an array of structs larger than 8 bytes was compared with its count of 8-byte slots (`[Point; 2]` with a 16-byte `Point` against 4), so `pts[2]` and `pts[3]` read and wrote the 32 bytes after the array; a store to a field of an element (`pts[i].x = v`) was not checked at all; and a hosted `-O2` `while (i < 4)` over `[Point; 2]` dropped the check because the array "had" 4 elements.

```
struct Point { x: i64, y: i64 }

fn main() -> i32 {
    let pts: [Point; 2];
    let i: i64 = 1;
    pts[i].x = 7;
    print_int(pts[i].x);
    println("");
    i = 2;
    pts[i].x = 7;
    return 0;
}
```

prints `7` and then stops at `pts[2]`: the program's output (standard output and standard error together) is

```
7
Array bounds error
```

with exit code 1. Fix: keep the index below the length (`while (i < 2)`, or `for i in 0..2`, which also lets the compiler omit the check), or make the array as long as the indexes you use. A global array is checked since 0.45.6 (below); a slice is, with its own message (see Slices).

**The store `a[i] = v` of an integer or a pointer is compared too (0.45.7).** Before, it was not, in any mode and at any `-O` (finding 34 of [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7; the documentation of 0.45.2 to 0.45.5 listed it as checked): with `let a: [i64; 3]`, `a[i] = 5` with `i = 3` wrote the 8 bytes after the array, which can be another local. Every element type (`u8` to `i64`, `*T`) and every form is compared: an index in a variable, an expression or a call, a value that calls (it is computed first, then the index is checked, then the element is written), and the hosted `-O2` forms (the index in a register, `a[j + 1] = v`, which now takes the general path, a value kept in a register, a byte from another array).

```
fn main() -> i32 {
    let before: [i64; 3];
    let a: [i64; 3];
    before[0] = 4;
    let i: i64 = 2;
    a[i] = 5;
    print_int(a[i] + before[0]);
    println("");
    i = 3;
    a[i] = 7;
    return 0;
}
```

prints `9` and then stops at `a[3]`: the output is

```
9
Array bounds error
```

with exit code 1. Before 0.45.7, `a[i] = 7` with `i = 3` wrote `before[0]` and the program went on. A constant index out of range in a store is a compile error, with the format of a field's and a global's (`local_idx_bad.lap`, `a[3] = 7;` on line 4); before 0.45.7 it compiled at `-O0` and wrote past `a`, and at `-O2` the assembler stopped with `symbol 'rbp0' not defined` and `this is a compiler bug`:

```
local_idx_bad.lap:4:7: error: index 3 is out of range for a of type [i64; 3]; the valid indices are 0 to 2
      4 |     a[3] = 7;
        |       ^
1 error, compilation failed
```

Fix: keep the index in `[0, N)`, or declare the array longer. `--freestanding` and `--flat` without `--checked` build the same code as 0.45.6 for every program that still compiles.

**A constant index is compared at compile time, in a read and in `&a[k]` too (0.45.8).** The read and the address of an element of a local array take the check of the store: a constant index in range has no check at run time, and one out of range is a compile error with the same message, also inside `unsafe` and with `--freestanding` or `--flat` without `--checked`, as for a store, an array field and a global array. Before 0.45.8, `a[3]` in an expression, an argument or a condition, `s[2].x`, `&a[3]` and `&s[2].x` of a local compiled and stopped the program when it ran (finding 44 of [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7), and a constant in range was checked when the program ran. `local_read_bad.lap`, with `print_int(a[3]);` on line 4 and `let p: *i64 = &a[3];` on line 6:

```
local_read_bad.lap:4:17: error: index 3 is out of range for a of type [i64; 3]; the valid indices are 0 to 2
      4 |     print_int(a[3]);
        |                 ^
local_read_bad.lap:6:22: error: index 3 is out of range for a of type [i64; 3]; the valid indices are 0 to 2
      6 |     let p: *i64 = &a[3];
        |                      ^
2 errors, compilation failed
```

Fix: an index in the range the message gives, or a longer array. With an index in range,

```
fn main() -> i32 {
    let a: [i64; 3];
    a[0] = 1;
    a[1] = 2;
    a[2] = 3;
    let p: *i64 = &a[2];
    *p = 30;
    print_int(a[0] + a[2]);
    println("");
    return 0;
}
```

prints `31`, with no check at run time. A constant is what the compiler folds: `a[1 + 2]` is `a[3]`, and `a[-1]` is refused too.

**An array of length 0 is a compile error (0.45.8).** `let z: [i64; 0]` (local), the same at the top level (global) and a field `data: [u8; 0]` have no element to read, write or point to. Before 0.45.8, a local or a global compiled with no bytes (every access past its end; a variable index stopped the program since 0.45.7) and the field said only `cannot lay out field 'data' of type '[u8; 0]'` (finding 43). `zero_bad.lap`, with `struct Msg { len: i64, data: [u8; 0] }` on line 1 and `let z: [i64; 0];` on line 4:

```
zero_bad.lap:4:9: error: array 'z' of type [i64; 0] has no elements: declare it with a length of at least 1, or, for a buffer whose length is only known when the program runs, use a slice ([]i64) or a pointer (*i64) and a length
      4 |     let z: [i64; 0];
        |         ^
zero_bad.lap:1:36: error: field 'data' of type [u8; 0] has no elements: declare it with a length of at least 1, or, for a buffer whose length is only known when the program runs, use a slice ([]u8) or a pointer (*u8) and a length
      1 | struct Msg { len: i64, data: [u8; 0] }
        |                                    ^
2 errors, compilation failed
```

Fix, as the message says:

```
struct Msg { len: i64, data: *u8 }

fn main() -> i32 {
    let z: [i64; 1];
    let bytes: [u8; 4];
    let m: Msg;
    z[0] = 5;
    bytes[3] = 7;
    m.data = &bytes[0];
    m.len = 4;
    print_int(z[0] + m.data[3] + m.len);
    println("");
    return 0;
}
```

prints `16`. A negative length or one that is not a constant keeps its own error (`an array length must be from 1 to 2147483647`, before 0.45.8 `from 0 to`; `an array length uses ...`, which names what is not a constant, since 0.45.10, see Constants). The cost of the checks, with the same programs built with and without them: [BENCH_BOUNDS.md](BENCH_BOUNDS.md).

`a[i] += v`, `a[i] -= v`, `a[i]++` and `a[i]--` are not in the language: compound assignment applies to a variable only, and on an element it is refused (`elem_compound_bad.lap`, `a[i] += 5;` on line 5):

```
elem_compound_bad.lap:5:5: error: the assignment target is not assignable: compound assignment and ++/-- apply to a variable, not to an element, a field or a dereference; write it out (x[i] = x[i] + v)
      5 |     a[i] += 5;
        |     ^
1 error, compilation failed
```

Fix: `a[i] = a[i] + 5;`, a store whose index is checked (with `a[1] = 2` before it, this prints `7`). A struct local is not an array: with `struct P { x: i64, y: i64 }` and `let s: P;`, `s[i] = 5` and `s[i]` are refused with `cannot index 's': it is a P, not an array or a pointer; use a field (s.x) or declare an array (let s: [P; N])` (0.45.7; before, they compiled and wrote and read the frame at `s + i * 8`, past `s` from `i = 2`). A store through `&a[i]` (`let p: *i64 = &a[i]; *p = v;`, or `put(&a[i], v)` with `fn put(p: *i64, v: i64)`) is checked where the address is taken: an index past the end stops the program at `&a[i]`, before anything writes through `p`. Tests: `tests/lang/local_arr_bound_ok.lap` (every form above with valid indices, the locals around the arrays intact), `local_arr_oob_store.lap`, `local_arr_oob_u8.lap`, `local_arr_oob_i32.lap`, `local_arr_oob_ptr.lap`, `local_arr_oob_neg.lap` (index -1), `local_arr_oob_loop.lap` (`-O2` keeps the check in the loop), `local_arr_oob_call.lap` (the value is computed before the trap), `local_arr_oob_addr.lap` (`&a[i]` given to a function), `tests/errors/memfix_local_index.lap`, `memfix_elem_compound.lap`, and `tests/memfix/kernel_local_bound.lap` under QEMU (`--flat --checked` at `-O0` and `-O2`). For 0.45.8: `tests/errors/memfix_local_read.lap` (a constant out of range read, as an argument, in a condition, `s[2].x`, `&a[3]`, `&s[2].x`, `&s[2]`, `a[-1]`, `a[1 + 2]`, `u8`, `i32` and pointer elements, inside `unsafe`), `memfix_zero_len.lap` (local, global and field of length 0), `tests/lang/local_arr_const_ok.lap` (constants in range, read and `&`, the locals around intact) and `tests/memfix/kernel_local_const.lap` under QEMU (with and without `--checked`).

**An array field `[T; N]` has the same bound (0.45.4).** A read, a store and `&` of an element of an array field compare the index with `N`, with the same trap, in the same modes (hosted, and `--checked`), and are skipped where a local array's would be (`unsafe`, an index that a `for` proves): `s.arr[i]`, `p.arr[i]` with `p: *S`, `ss[j].arr[i]` (after the check of `j`), `h.s.arr[i]`, `s.pts[i].y = v`, `h.ps[i] = q` and `&s.arr[i]`. With `struct Buf { n: i64, data: [i64; 3], tail: i64 }`, `b.data[i] = 7` with `i = 3` ends the program with `Array bounds error` and exit code 1; before 0.45.4 it wrote `b.tail` and the program went on, and `b.data[i]` with `i = -1` read `b.n`. A constant index out of range is a compile error (`field_idx_bad.lap`):

```
field_idx_bad.lap:5:12: error: index 3 is out of range for b.data of type [i64; 3]; the valid indices are 0 to 2
      5 |     b.data[3] = 7;
        |            ^
1 error, compilation failed
```

A constant index in range has no check at run time. Fix: an index in the range the message gives, or a longer field. A constant index of a local array is not refused at compile time: it is checked at run time like any other index. Tests: `tests/lang/field_arr_bound_ok.lap` (every valid index, with the fields around the array intact), `field_arr_oob_store.lap`, `field_arr_oob_load.lap`, `field_arr_oob_ptr.lap`, `field_arr_oob_elem.lap`, `field_arr_oob_loop.lap` (`-O2` keeps the check in the loop), `field_arr_oob_nested.lap` (a negative index), `field_arr_oob_addr.lap`, `tests/errors/memfix_field_index.lap`, and `tests/memfix/kernel_field_bound.lap` under QEMU (`--flat --checked` at `-O0` and `-O2`).

**An element of an array field has the element's type; the field alone is not a value (0.45.16).** `s.f[i]` of a `[T; N]` field is a `T` and `&s.f[i]` a `*T`, decided by the function that says which field an expression names and its element type (`array_field`), as for a named array: with `ps: [*i64; 3]`, `let p: *i64 = h.ps[i]`, `load(h.ps[0])` with `fn load(p: *i64)`, `*h.ps[i] = 40`, `let pp: **i64 = &h.ps[2]` and `return h.ps[0]` from a `-> *i64` function all compile, for a local and a global struct. Before 0.45.16 `h.ps[i]` was an `i64` (`expected *i64, found i64`; the code was already right) and `&h.ps[i]` a `*i64`; an element of a `[u8; N]` field was typed through the same path, so `s.name[i] + 1` is now `u8` arithmetic, as with a local `[u8; N]` (in this repository that added a `movzx` to `tests/lang/struct_width.lap` and `tests/memfix/kernel_const_size.lap`, with the same values). The field without an index, read or assigned, is an error in every context: `let p: *i64 = h.ps`, `take(h.ps)`, `return h.ps`, `h.arr == x`, `h.arr + 1` and `*h.ps` are `'h.ps' is an array of 3 elements; write 'h.ps[0]' for the first one or '&h.ps[0]' for its address`, and `h.ps = q` is `'h.ps' is an array of 3 elements; assign its elements, as in 'h.ps[0] = ...'`. Before, a read gave the address of the array with the type of an element and an assignment wrote the first element. `&h.ps` (a pointer to the first element), `sizeof(h.ps)` and `h.ps[i]` are unchanged. Tests: `tests/lang/field_ptr_array.lap` (prints 7, 42, 9, 1, 8, 40, 9, 40, 40, 5, 6, 24, 40, 8, 1, 40, 4 and 3, each on its line), `tests/memfix/kernel_field_ptr_array.lap` under QEMU (`-O0`, `-O2`, with and without `--checked`), `tests/errors/memfix_field_whole.lap` and `memfix_field_whole_store.lap`.

**A global array `[T; N]` has the same bound (0.45.6).** A read, a store (of any element type) and `&` of an element of a global array compare the index with `N`, with the same trap (`Array bounds error`, exit code 1; `ud2` in a kernel), in the same modes (hosted always; `--freestanding`, `--flat` and `--boot` only with `--checked`) and with the same exceptions as a local array: not inside `unsafe`, not for an index that a `for` proves, not for the index of a hosted `-O2` `i = C; while (i < lim)` when the array has at least `lim` elements, and never in a `naked` or `bits 16`/`bits 32` function. That covers `g[i]`, `g[i] = v`, `&g[i]`, and for an array of structs `ps[i].x`, `ps[i].x = v`, `ps[i] = q`, `&ps[i]` and `ps[i].arr[k]` (then the field's own check). The hosted `-O2` forms check too: a store with the index in a register (when the value calls, after the value, as on the general path), `g[j + 1] = v` (it takes the general path), a byte read from another global, and the loops described under `-O2` above.

```
struct Point { x: i64, y: i64 }

let grid: [i64; 3];
let pts: [Point; 2];

fn main() -> i32 {
    let i: i64 = 2;
    grid[i] = 5;
    pts[1].x = 4;
    print_int(grid[i] + pts[1].x);
    println("");
    i = 3;
    grid[i] = 7;
    return 0;
}
```

prints `9` and then stops at `grid[3]`: the output is

```
9
Array bounds error
```

with exit code 1. `grid` and `pts` are next to each other in `.bss`: before 0.45.6 `grid[i] = 7` with `i = 3` wrote `pts[0].x` and the program went on, `pts[j].x = 9` with `j = 2` wrote the global after `pts`, `&grid[i]` was not checked, and `grid[3] = 1` or `grid[5]` compiled. A constant index out of range is a compile error with the format of a field's (`global_idx_bad.lap`):

```
global_idx_bad.lap:7:10: error: index 3 is out of range for grid of type [i64; 3]; the valid indices are 0 to 2
      7 |     grid[3] = 7;
        |          ^
global_idx_bad.lap:8:9: error: index 2 is out of range for pts of type [Point; 2]; the valid indices are 0 to 1
      8 |     pts[2].x = 1;
        |         ^
2 errors, compilation failed
```

A constant index in range has no check at run time. Fix: keep the index in `[0, N)`, or declare the array longer. `--freestanding` and `--flat` without `--checked` build exactly the code of 0.45.5. In hosted `-O2`, a store `a[i] = v`, `a[j + 1] = v` or `a[2] = v` through a local `a` that has the name of a global array stored into the global before 0.45.6 (for example `arr[j] = v` with a parameter `arr: *i32` in `examples/bubble_sort.lap`); it now goes through the local. Tests: `tests/lang/global_arr_bound_ok.lap` (every form above with valid indices, the globals around the arrays intact), `global_arr_oob_store.lap`, `global_arr_oob_load.lap`, `global_arr_oob_addr.lap`, `global_arr_oob_field.lap`, `global_arr_oob_elem.lap`, `global_arr_oob_neg.lap` (index -1), `global_arr_oob_loop.lap` (`-O2` keeps the check in the loop), `global_shadow_store.lap`, `tests/errors/memfix_global_index.lap`, and `tests/memfix/kernel_global_bound.lap` under QEMU (`--flat --checked` at `-O0` and `-O2`).

**An element of a global array has the size it has in a local array (0.45.15).** One function gives the size of an element of every array (local, global, a field) and the step of every `p[i]`: the width of an integer, the size of a struct, and 8 bytes for a pointer (`*T`, `*u8`, `*P`, `*volatile T`), a `bool` and anything else. The store, the read, the scaled index (constant or variable, `-O0` and `-O2`), `&g[i]`, a `let g: [*u8; 2] = [0, 0]` initializer (`dq`), `.bss` and `sizeof` of a global array all take it, in every mode. `gptr.lap` prints `24`, `42`, `7`, `42` and `77`, each on its line:

```
let ptrs: [*i64; 3];
let after: i64 = 77;

fn show(v: i64) {
    print_int(v);
    println("");
}

fn main() -> i64 {
    let x: i64 = 42;
    let y: i64 = 7;
    ptrs[0] = &x;
    ptrs[1] = &y;
    let i: i64 = 1;
    show(sizeof(ptrs));          // 24
    show(*ptrs[0]);              // 42: ptrs[1] = &y left ptrs[0] whole
    show(*ptrs[i]);              // 7
    let q: **i64 = &ptrs[1];
    *q = &x;
    show(*ptrs[1]);              // 42
    show(after);                 // 77
    return 0;
}
```

Before 0.45.15 the read, the store and `&g[i]` of a global array took the element size from their own list of integer types, with 1 byte for anything else, while `.bss` reserved 8 bytes per element: an array of pointers stored the low byte of each pointer at `ptrs + i` (`mov byte [rbx], al`), so `ptrs[1] = &y` overwrote byte 1 of `ptrs[0]`, and read back one byte (`movzx rax, byte [rbx]`), so `*ptrs[1]` read an address from 0 to 255. A global `[bool; N]` kept its values (0 and 1 fit a byte) at a step of 1 inside its 8-byte elements, so `&gb[1]` read as a `*bool` took the bytes of the next elements too. Measured with 0.45.14: a local array of pointers, a global array of `i64`, `u64` or structs (with pointer fields too) and an array field of pointers (`g.ps[i]`) were already 8 bytes per element; an array of enums is refused (`an enum cannot be an array element`). The bound of `--checked` and of a constant index is the element count (`gptr_oob.lap`):

```
gptr_oob.lap:5:10: error: index 3 is out of range for ptrs of type [*i64; 3]; the valid indices are 0 to 2
      5 |     ptrs[3] = &x;
        |          ^
1 error, compilation failed
```

Fix: an index from 0 to 2. The same function now gives the step of `p[i]` through a `p: *bool`: 8 bytes, as `p[i] = v` already stored it (before, the read took one byte at a step of one). Tests: `tests/lang/global_ptr_array.lap`, `tests/memfix/kernel_ptr_array.lap` (with and without `--checked`) and `kernel_ptr_array_bound.lap` (`--checked`: a store at index 3 stops) under QEMU at `-O0` and `-O2`.

`let a: [T; N] = [e0, e1, ...]` stores each value at that position and with the width of `T` (a byte, a word, a dword, a qword); a struct element is built (a literal) or copied, exactly `sizeof(T)` bytes. `let b: [u8; 3] = [97, 98, 99]` gives `b[1] == 98`, and a `str` over `b` is `abc`. Before 0.45.1 every value was a qword at `i * 8`, so `b[1]` and `b[2]` read 0. More values than elements is `3 values for an array of 2 elements` (before, the extra qword was written past the array). The initializer of an array, local or global, is checked by one function (0.45.16): an array literal of at most `N` values, or a string, which is the literal of its bytes and a 0, so `let t: [u8; 4] = "hi!"` stores 104, 105, 33 and 0 at the width of the element (before, a local evaluated the string and dropped it, and `t` held what the frame held). A string that does not fit says so: `let s: [u8; 3] = "abc"` is `4 values for an array of 3 elements (the bytes of the string and its final 0)`; write `[u8; 4]`. With fewer values than `N` the rest is 0, in a local as in a global (0.45.17): `let n: [i64; 4] = [4]` stores 4, 0, 0 and 0, and `let t: [u8; 6] = "ab"` stores 97, 98 and four 0 (before 0.45.17 the rest of a local kept what the frame held, a value left there by an earlier call; `tests/lang/arr_init_rest.lap`, and `tests/memfix/kernel_arr_rest.lap` under QEMU, which fills the frame with -1 first; 0.45.16 gives `FAIL01`). A rest of 128 bytes or more is set by a loop over its qwords. Any other initializer is an error: `let a: [i64; 2] = 5;` is `'a' is an array of 2 elements; initialize it with a literal such as [1, 2], or assign its elements` (also a variable, an expression or a call; a function cannot return an array). Before 0.45.16 a local evaluated such a value and dropped it, with no message. Tests: `tests/lang/arr_init_text.lap` (prints 104, 105, 33, 0, 4, 5, 97, 99, 0, 0, 8, 0, 77, 122, 0, -61 and -87, each on its line; a string goes into an `[i8; N]` byte for byte, as before), `tests/errors/memfix_arr_init_global.lap`, `memfix_arr_init_module.lap` and `memfix_arr_init_value.lap`. An array literal outside such a `let`, for example as an argument, is `an array literal is a value only in 'let a: [T; N] = [...]'; declare the array first` (before, its values went into the slots of the last local declared). `let a = [1, 2, 3]` without a type is an array of `i64`, as before. Since 0.45.29 its elements may be matches that bind (`let a = [1, match o { None => 0, Some(v) => v }];`): each binding adds a local, which may move the compiler's table of locals, and 0.45.28 stored the elements after the first such match at an offset it read from the freed table (`[rbp8]`; hallazgo 113, `tests/lang/array_match_elems.lap`, which prints 1, 5, 6, 7 and 60, each on its line). A global array literal was already laid out by type (`db`, `dw`, `dd`, `dq`).

`&a[i]` is the address of an element:

| `a` | `&a[i]` |
| --- | --- |
| a local array | the start of `a` plus `i * sizeof(T)`. In hosted code, and with `--checked`, `i` is checked against the declared length `N` and an index outside `[0, N)` ends the program with `Array bounds error` (a kernel: `ud2`), like `a[i]`. |
| a global array | the label plus `i * sizeof(T)`, checked against `N` like a local array (0.45.6; before, not checked). |
| `p: *T`, local, parameter or global | `p + i * sizeof(T)`, as `p[i]` reads it; not checked. |
| a pointer field (`b.ptr`, `b->ptr`, `f().ptr`) | that pointer plus `i * sizeof(T)`. |
| a `[T; N]` field (`s.arr`, `p->arr`) | the field plus `i * sizeof(T)`, checked against `N` like a local array (0.45.4). |
| a slice `s` | `s.ptr + i * sizeof(T)`, checked in hosted code (unchanged). |

Before 0.45.1 a local array of integers was checked against its slot count divided by 8, which is 0 for fewer than 8 elements, so `&arr[1]` always ended with `Array bounds error` in hosted code; an array of `u8`, `i16` or `i32` stepped 8 bytes per element; `&p[i]` with a pointer local was the address of `p`'s own slot plus `i * 8`; and a pointer global, a pointer field or an array field gave no address at all (the value was whatever `rax` held). `&x[i]` of something that is neither an array nor a pointer is `cannot take the address of an element: 'x' is not an array or a pointer` (or `...: the expression has type i64, not a pointer`).

`p->f[i]` reads the element as `p.f[i]` does: the field through the pointer, then the element at the width of its type (`p->f[i].y` reads that field of a struct element). Before 0.45.1 it crashed the compiler. `->` still needs a local pointer on its left: `g->f[i]` with a global `g` is `'->f' needs a variable of pointer-to-struct type on the left`, as `g->n` is.

### Arrays of arrays

An array element is an integer, a pointer or a struct, not an array (0.45.10). `[[i64; 3]; 2]` is an error at the inner type, in every place a type is written: a local, a global, a struct field, a cast, a pointer (`*[[T; M]; N]`), a slice, a `vec`, a type argument, an enum field. One error per type, with no second one from the place. Before 0.45.10 it compiled as `[i64; 2]` (16 bytes): the inner length was dropped, `n[1] = 5` wrote and printed 5, a global `g[i]` was checked against 2 instead of 6, a field `m: [[i64; 2]; 3]` had 3 elements, and `n[1][2] = 5` was `the assignment target is not assignable: the pointee type of this expression is unknown` (finding 49 of [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7). `grid.lap`:

```copihue
fn main() -> i32 {
    let n: [[i64; 3]; 2];
    n[1] = 5;
    return 0;
}
```

```
grid.lap:2:13: error: an array of arrays ([[i64; 3]; 2]) is not supported; use one array of 6 elements ([i64; 6]) and index it as a[i * 3 + j], or an array of structs (struct Row { c: [i64; 3] } and [Row; 2], then a[i].c[j])
      2 |     let n: [[i64; 3]; 2];
        |             ^
1 error, compilation failed
```

A use such as `n[1][2] = 5` after that declaration adds its own error (`the expression has type i64, not a pointer`), since the declaration is kept as `[i64; 6]`. `[[i64; 0]; 2]` is `an array of arrays ([[i64; 0]; 2]) is not supported, and this one has no elements; declare one array with a length of at least 1 ([i64; N])`, and three levels are one error at the innermost pair. A parameter keeps its own message: `an array parameter is a pointer or a slice; use *T or []T`.

The two fixes. An array of structs with an array field: both indexes are checked, `i` against 2 and `j` against 3 (in hosted code and with `--checked`), local or global. This prints `12` and `101`:

```copihue
struct Row { c: [i64; 3], }

let gr: [Row; 2];

fn main() -> i32 {
    let n: [Row; 2];
    let i: i64 = 1;
    let j: i64 = 2;
    n[i].c[j] = 12;
    gr[0].c[1] = 101;
    print_int(n[i].c[j]);
    println("");
    print_int(gr[0].c[1]);
    println("");
    return 0;
}
```

One array of `N * M` elements, indexed as `n[i * M + j]`: the index is checked against `N * M`, so a `j` past `M - 1` reaches the next row without a trap; only past the last row does it trap. This prints `12` and `101`:

```copihue
let g: [i64; 6];

fn main() -> i32 {
    let n: [i64; 6];
    let i: i64 = 1;
    let j: i64 = 2;
    n[i * 3 + j] = 12;
    g[0 * 3 + 1] = 101;
    print_int(n[i * 3 + j]);
    println("");
    print_int(g[1]);
    println("");
    return 0;
}
```

**A pointer to an array and a cast to an array (0.45.10).** `*[i64; 3]` compiled as a pointer with the length dropped, and `p[2]` read one byte at `p + 2`. It is `a pointer to an array (*[i64; 3]) is not supported; use *i64, which points to the first element and indexes the others (p[i]), or a slice ([]i64) to keep the length` (`ptrarr.lap`, `fn third(p: *[i64; 3]) -> i64 { return p[2]; }`, at 1:14). Fix: `fn third(p: *i64) -> i64 { return p[2]; }` called with `&a[0]`, or `fn third(s: []i64) -> i64 { return s[2]; }` called with `s` from `let s: []i64 = a;`, whose index is checked. `x as [u8; 4]` compiled as `x as u8`; it is `a cast to an array ([u8; 4]) is not supported; cast to a pointer to its element (as *u8) and index it`.

**An array is not a return type (0.45.10).** `fn three() -> [i64; 3]` compiled and returned one integer in `rax` (`tests/lang/ptr_return.lap` had `-> [u8; 4]` returning 4 and `-> [*u8; 2]` returning 2). `ret.lap`:

```copihue
fn three() -> [i64; 3] {
    return 0;
}
fn main() -> i32 { return 0; }
```

```
ret.lap:1:15: error: a function cannot return an array ([i64; 3]); return a struct with an [i64; 3] field (struct R { a: [i64; 3] } and fn g() -> R), or take a pointer from the caller (fn g(out: *i64)) and fill it
      1 | fn three() -> [i64; 3] {
        |               ^
1 error, compilation failed
```

Fix: return a struct with the array as a field (it comes back through the hidden pointer, see Returning a struct); this prints `3`:

```copihue
struct R { a: [i64; 3], }

fn three() -> R {
    let r: R;
    r.a[0] = 1;
    r.a[1] = 2;
    r.a[2] = 3;
    return r;
}

fn main() -> i32 {
    let r: R = three();
    print_int(r.a[2]);
    println("");
    return 0;
}
```

or take a pointer from the caller and fill it; this prints `3`:

```copihue
fn three(out: *i64) -> i64 {
    out[0] = 1;
    out[1] = 2;
    out[2] = 3;
    return 0;
}

fn main() -> i32 {
    let a: [i64; 3];
    three(&a[0]);
    print_int(a[2]);
    println("");
    return 0;
}
```

`extern fn f() -> [i64; 3];` (with `-c`) and a trait method `fn f(a: Self) -> [i64; 3]` are the same error. Tests: `tests/errors/memfix_arr2_local.lap`, `memfix_arr2_global.lap`, `memfix_arr2_field.lap`, `memfix_arr2_zero.lap`, `memfix_arr2_use.lap`, `memfix_arr2_cast.lap`, `memfix_arr_ptr.lap`, `memfix_arr_cast.lap`, `memfix_ret_arr_i64.lap`, `memfix_ret_arr_u8.lap`, `memfix_ret_arr_ptr.lap` (refused in every way the compiler builds by `tests/memfix/run.sh`), `array_nested_more.lap`, `array_param_nested.lap`, `array_ret_extern.lap`, `array_ret_trait.lap`; the fixes in `tests/lang/arr2_flat.lap`, `arr2_rows.lap`, `arr_ret_rewrite.lap` and the traps in `arr2_rows_oob.lap`, `arr2_rows_oob_global.lap`, `arr2_flat_oob.lap` (golden written by hand, run by the CI); and `tests/memfix/kernel_arr2.lap`, which runs both fixes and both return rewrites under QEMU with `--checked` and makes the inner index of a local and of a global `[Row; 2]`, and the index of a flat array, end in `ud2` (`UD6OK`).

**One error per cause (0.45.11).** A declaration whose type is refused (an array of arrays, a pointer to an array, a cast to one, an array parameter, an array return type) keeps a mark, and what uses it reports nothing more: an index, a store, a field, an argument, a call of that function. The same refused type written twice in one declaration (a statement, an item such as a function with its parameters, a field of a struct) is one error, the first, at its column; two declarations are an error each. An error of a use's own is still reported: `n[1][2] = zz;` with `zz` not declared is `use of undeclared variable 'zz'`, and a call of an unknown function is `unknown function ...`. `once.lap`:

```copihue
fn main() -> i32 {
    let n: [[i64; 3]; 2];
    n[1][2] = 5;
    print_int(n[1][2]);
    let a: [i64; 3];
    let p: *[i64; 3] = &a as *[i64; 3];
    return 0;
}
```

```
once.lap:2:13: error: an array of arrays ([[i64; 3]; 2]) is not supported; use one array of 6 elements ([i64; 6]) and index it as a[i * 3 + j], or an array of structs (struct Row { c: [i64; 3] } and [Row; 2], then a[i].c[j])
      2 |     let n: [[i64; 3]; 2];
        |             ^
once.lap:6:13: error: a pointer to an array (*[i64; 3]) is not supported; use *i64, which points to the first element and indexes the others (p[i]), or a slice ([]i64) to keep the length
      6 |     let p: *[i64; 3] = &a as *[i64; 3];
        |             ^
2 errors, compilation failed
```

Before 0.45.11 the same file gave 5: `the assignment target is not assignable: the expression has type i64, not a pointer` for the store, `cannot index this expression: ...` for the read, and the cast of `p` again. Fix each declaration with one of the spellings its message gives; its uses then compile. Tests: `tests/errors/memfix_bad_decl_uses.lap` (a local, a global, a field, two parameters of one function, a pointer with its cast and a return type, and their uses: 6 errors; 20 before), `memfix_bad_decl_other.lap` (errors of the uses' own and two declarations of the same type: 6), and `memfix_arr2_use.lap` (1; 2 before).

**sizeof of an array type (0.45.11).** `sizeof([i64; 3])` is 24, `sizeof([P; 2])` twice the size of `P`, `sizeof([*u8; 4])` 32 and `sizeof([]i64)` 16, in an expression, a `const`, an array length and the initializer of a global. Before 0.45.11 an array type in `sizeof` was a parse error, `expected ',', found ';'`; `sizeof(a)` of a local array `a` already gave its size, and gives the same number. `sizeof([[i64; 3]; 2])` is the error of an array of arrays, once, and the `sizeof` says nothing more (`arrsize.lap`, `let cells: [u8; sizeof([[i64; 3]; 2])];`):

```
arrsize.lap:2:29: error: an array of arrays ([[i64; 3]; 2]) is not supported; use one array of 6 elements ([i64; 6]) and index it as a[i * 3 + j], or an array of structs (struct Row { c: [i64; 3] } and [Row; 2], then a[i].c[j])
      2 |     let cells: [u8; sizeof([[i64; 3]; 2])];
        |                             ^
1 error, compilation failed
```

Fix: `sizeof([i64; 6])`. This prints `24`, `24` and `32`, each on its line:

```copihue
fn main() -> i64 {
    let a: [i64; 3];
    print_int(sizeof([i64; 3]));
    println("");
    print_int(sizeof(a));
    println("");
    print_int(sizeof([*u8; 4]));
    println("");
    return 0;
}
```

Tests: `tests/lang/sizeof_array.lap` (golden by hand) and `tests/errors/memfix_sizeof_arr2.lap`.

### Constants

```copihue
const N = 8;                     // module level
const WORDS = N * 2 + 1;         // an expression of constants
let table: [i64; N];             // N is a length
let wide: [i64; WORDS];

fn fill() -> i64 {
    const HALF = N / 2;          // function level: to the end of its block
    let local: [i64; HALF];
    return HALF;
}
```

`const NAME = expr;` names an integer known at compile time. It is not a variable: it has no address, no storage and no type of its own (it is an untyped integer, like a literal). The parser folds it into a number at every use, so `-S` shows `mov rax, 8`, never the name, and `-O0` and `-O2` agree. The value is a constant expression: integer literals, character literals, other constants, parentheses, `+ - * / %`, `<< >>`, `& | ^`, unary `- ~ !`, comparisons and `&&` `||` (comparisons and logic give 0 or 1), casts, `sizeof(T)` and `offsetof(S, f)`. Arithmetic wraps in 64 bits. A cast to an integer type cuts the value to that width and sign-extends a signed one, as the cast does when the program runs (`300 as u8` is 44, `200 as i8` is -56, `70000 as u16` is 4464, `3000000000 as i32` is -1294967296, `-1 as u32` is 4294967295, `-1 as u64` is -1 as an i64); a cast to a pointer keeps the number (`0xB8000 as *u8` is 753664). Calls, variables, `&x`, fields and indexes are not constant expressions; `sizeof` of a global is (its size is fixed by its type), `sizeof` of a local variable or a parameter is not (write its type).

A program has any number of constants (0.45.53; before, 1024, file-level and function-level together, and each one past them was `too many constants (maximum 1024)` and each use of it `use of undeclared variable`). `tests/lang/const_many.lap` declares 1100 at file level and 40 in a block.

**One evaluator (0.45.11).** The value of a `const`, an array length and the initializer of a global are folded by the same code (`const_eval` in the compiler) and take the same expressions: the same expression gives the same number in the three, and when it is not constant, the same message with only its first words changed (`the value of a constant`, `an array length`, `the initializer of global 'g'`). A division by zero is `... divides by zero` in the three. Before 0.45.11 a `const` and a length took no cast and no `sizeof` or `offsetof` (`the value of a constant uses a cast to 'u8'; ...`, `... uses sizeof, which is known only after the constants; ...: write the number, or compute it in the initializer of a global`), while a global's initializer did, with other messages. `tests/lang/const_global_eq.lap` writes 33 expressions (casts of each width, in and out of range, negative, chains of operators, shifts, comparisons and logic, `sizeof` of integers, of a struct, of a struct with an array and of globals, `offsetof`, other constants inside) as a `const` and as a global and prints both; the suite checks in the assembly that each pair is the same number.

`sizeof(T)` and `offsetof(S, f)` read the layout the rest of the compiler uses. A struct or enum is laid out the first time a constant needs it; one that is declared further down, or in another file of the command (also a module's, imported below the use), is read at that moment, once, in its own file and module (0.45.12), and the parser steps over it where it is. Its fields that hold other structs by value lay those out first. So the order of declarations does not change a size, and this compiles and prints `16`, `8`, `44`, `-56` and `32`, each on its line:

```copihue
const HDR = sizeof(Hdr);          // above the struct: Hdr is read where its size is needed
const ID_AT = offsetof(Hdr, id);
const LOW = 300 as u8;            // 44, as `x as u8` gives at run time
const SIGNED = 200 as i8;         // -56

struct Hdr { tag: u8, len: u32, id: i64, }

let g_hdr: i64 = sizeof(Hdr);     // the same evaluator: 16

fn main() -> i64 {
    let buf: [u8; HDR];           // a length: 16 bytes
    print_int(HDR);
    println("");
    print_int(ID_AT);
    println("");
    print_int(LOW);
    println("");
    print_int(SIGNED);
    println("");
    print_int(sizeof(buf) + g_hdr);
    println("");
    return 0;
}
```

The same holds for an array length (local, global or field) and for the value of a `const` inside a function, which need the number where they are written (`order.lap`, which prints `16`, `16` and `24`, each on its line):

```copihue
const BYTES = sizeof(Msg);               // Msg is declared at the end
let g_buf: [u8; sizeof(Msg)];            // a global
struct Frame { head: [u8; offsetof(Msg, len)], msg: Msg, }

fn main() -> i64 {
    let a: [u8; BYTES];                  // a local
    let f: Frame;
    print_int(sizeof(a));
    println("");
    print_int(sizeof(g_buf));
    println("");
    print_int(sizeof(Frame));
    println("");
    return 0;
}

struct Msg { kind: i64, len: i64, }
```

Before 0.45.12 a length above the struct was `an array length uses sizeof(Msg), and the size of 'Msg' is not known at this line: 'Msg' is declared further down (line 17); declare it above this line, or write the number` (with a file name instead of the line when the struct was in a later file), and `msg: Msg` above `struct Msg` was `cannot lay out field 'msg' of type 'Msg'`. Two files on one command work the same: `copihue part_a.lap part_b.lap`, with `let buf: [u8; sizeof(Msg)];` in `main` of the first and `struct Msg { kind: i64, len: i64, body: [u8; 16], }` in the second, gives `buf` 32 bytes (`tests/memfix/size_part_a.lap`, `size_part_b.lap`; `tests/memfix/size_import.lap` takes `sizeof(shapes::Rect)` of a module imported below).

**A size that depends on itself (0.45.12).** One constant, length or struct whose size needs itself, directly or through other structs and constants, has no value: it is one error that names the whole path, each `sizeof` or `offsetof` followed by the struct it measures, and everything on the path (the constants, the fields, the structs, the arrays that use their sizes) says nothing more. Through lengths only, the error is at the `sizeof` that closes the cycle (`cycle2.lap`):

```copihue
struct A { x: [u8; sizeof(B)], }
struct B { y: [u8; sizeof(A)], }
fn main() -> i64 { return 0; }
```

```
cycle2.lap:2:20: error: the size of 'A' depends on itself: A -> sizeof(B) -> B -> sizeof(A) -> A; write one of the lengths as a number
      2 | struct B { y: [u8; sizeof(A)], }
        |                    ^
1 error, compilation failed
```

Fix: write one of the lengths as a number. A longer path names each step (`Ring1 -> sizeof(Ring2) -> Ring2 -> offsetof(Ring3, z) -> Ring3 -> sizeof(Ring1) -> Ring1`), and a field held by value is a step too (`struct Shelf { box: Box, }` with `struct Box { pad: [u8; sizeof(Shelf)], }` is `the size of 'Box' depends on itself: Box -> sizeof(Shelf) -> Shelf -> Box; ...`). Before 0.45.12 those were `'B' is declared further down` or `uses a type that is declared after it`. With a constant on the path, the error is on the first constant, at its declaration (`selfsize.lap`):

```copihue
struct P { a: [i64; N], b: i64, }
const N = sizeof(P);
fn main() -> i32 { return 0; }
```

```
selfsize.lap:2:7: error: constant 'N' depends on itself through the size of 'P': N -> sizeof(P) -> P -> N; write the value of one of the constants or one of the lengths as a number
      2 | const N = sizeof(P);
        |       ^
1 error, compilation failed
```

Fix: write the length as a number, or give `N` a value without `sizeof(P)`. The same with the struct below the constant (`const SLOTS = sizeof(Bank) / 8;` and `struct Bank { slot: [i64; SLOTS], }`: `SLOTS -> sizeof(Bank) -> Bank -> SLOTS`) and with more steps (`ROWS -> WORDS -> sizeof(Table) -> Table -> ROWS`). Before 0.45.12 that path did not name the struct after its `sizeof` (`N -> sizeof(P) -> N; a length of a field of 'P' uses 'N', so 'N' cannot use sizeof(P): ...`). `struct Node { pad: [u8; sizeof(Node)], }` is `an array length in struct 'Node' uses sizeof(Node), so the size of 'Node' would depend on itself; write the length as a number`, also for a generic one (`struct Node<T> { v: T, pad: [u8; sizeof(Node<T>)], }`: `... in struct 'Node<T>' uses sizeof(Node<T>) ...`). A struct that holds itself by value is not a size cycle but a field that cannot be laid out: `struct Node { v: i64, next: Node, }` is `cannot lay out field 'next' of type 'Node'`; before 0.45.12 that compiled when another field came first, and `next` took the bytes of the fields above it (`sizeof(Node)` was 16).

**Generics (0.45.12).** `sizeof(Box2<i64>)` and `offsetof(Pair<i64, u8>, b)` in a length or a `const` make the instance there, once, as it would be made after the program is read; its type arguments may be declared further down (`sizeof(Box2<Pt>)`), and an instance inside another (`Box2<Box2<i32>>`) or of a generic enum (`Opt<i64>`) works the same. With `struct Box2<T> { v: T, w: T, }`, `let a: [u8; sizeof(Box2<i64>)];` is 16 bytes (before 0.45.12, `an array length uses sizeof(Box2$1$i64), and the size of a generic type is known only after the program is read; write the number`). A cycle through an instance names it as written (`Wrap -> sizeof(Cell<Wrap>) -> Cell<Wrap> -> Wrap`). It is one error, at the `sizeof` or `offsetof` that makes the instance, however many fields of the type parameter the template has (0.45.14; `sorted.lap`):

```copihue
struct Sorted<T> { lo: T, hi: T, }
struct Node { pad: [u8; sizeof(Sorted<Node>)], }
fn main() -> i64 { return 0; }
```

```
sorted.lap:2:25: error: the size of 'Node' depends on itself: Node -> sizeof(Sorted<Node>) -> Sorted<Node> -> Node; write one of the lengths as a number
      2 | struct Node { pad: [u8; sizeof(Sorted<Node>)], }
        |                         ^
1 error, compilation failed
```

Fix: write the length as a number. Before 0.45.14 it was the same error once per field of the template, on the template's line (`1:24` and `1:31` here, three times with three fields).

**A generic with a trait bound (0.45.13).** The traits and the `impl Trait for Type` blocks of every file of the command, and of the files they import, are registered before the program is read, as the structs and the constants are; the type of an impl is read the first time a bound needs it. So the bound of `struct Sorted<T: Ord>` is checked where a length, a `const` or a global needs `sizeof(Sorted<i64>)`, in any order: the trait, the impl, the generic and the type argument may be declared further down or in another file of the command. `bound.lap` prints `16` and `48`, each on its line:

```copihue
fn main() -> i64 {
    let a: [u8; sizeof(Sorted<i64>)];
    let b: [u8; sizeof(Sorted<Pt>)];
    print_int(sizeof(a));
    println("");
    print_int(sizeof(b));
    println("");
    return 0;
}

trait Ord { fn lt(a: Self, b: Self) -> bool }

impl Ord for i64 {
    fn lt(a: Self, b: Self) -> bool { return a < b; }
}

impl Ord for Pt {
    fn lt(a: Self, b: Self) -> bool { return a.x < b.x; }
}

struct Sorted<T: Ord> { lo: T, hi: T, }
struct Pt { x: i64, y: i64, z: i64, }
```

Before 0.45.13 each length was `an array length uses sizeof(Sorted<i64>), which needs a generic type with a trait bound (T: Trait); its type arguments are checked only after the program is read, so its size is not known here; write the number` (a global already compiled). An impl of an instance counts too: with `impl Ord for Sorted<i64>`, `sizeof(Sorted<Sorted<i64>>)` is 32. A type argument that does not implement the bound is the error it is outside a length, once, at the `sizeof` (`unmet.lap`, with only `impl Ord for i64`):

```
unmet.lap:10:17: error: type 'u8' does not implement 'Ord'
     10 |     let a: [u8; sizeof(Sorted<u8>)];
        |                 ^
1 error, compilation failed
```

Fix: add `impl Ord for u8 { ... }`, or use a type that implements `Ord`. A `const` with that `sizeof` used by two lengths is one error, at the `const`. There is no generic impl: `impl<T> Ord for Box<T>` is `an impl cannot be generic; write one impl for each type, such as 'impl Ord for Box<i64>'` at `impl`, and the block is stepped over (before 0.45.13, `expected 'fn', found 'impl'`). Methods are resolved as before; only which types implement which trait is known earlier. Tests: `tests/lang/size_bound.lap`, `tests/memfix/bound_part_a.lap` with `bound_part_b.lap` (two files), `tests/errors/memfix_size_bound_unmet.lap`, `tests/errors/memfix_impl_generic.lap`.

Inside a generic, a length with the size of a type parameter has no single value: `struct Slot<T> { v: T, raw: [u8; sizeof(T)], }` is `an array length uses sizeof(T), and 'T' is a type parameter, whose size is different in each instance; write the number` (before 0.45.12, `'T' is not declared`). `sizeof(*T)` is 8 in any instance.

**Pointer types (0.45.12).** `sizeof(*u8)`, `sizeof(**i64)`, `sizeof(*mut u8)`, `sizeof(*Point)` and `sizeof(*Box2<i64>)` are 8: the stars and a type are a pointer type, and every pointer is 8 bytes in every mode (`--freestanding`, `--flat` and `--boot` too, where a pointer field of a struct also takes 8 bytes; `type_layout` has one width). The same in an expression, a `const`, a length and the initializer of a global (`ptr.lap` prints `8`, `16` and `16`, each on its line):

```copihue
const PTR = sizeof(*u8);
let g_slots: [u8; sizeof(**i64) * 2];

fn main() -> i64 {
    print_int(sizeof(*u8));
    println("");
    print_int(PTR + sizeof(*Point));
    println("");
    print_int(sizeof(g_slots));
    println("");
    return 0;
}

struct Point { x: i64, y: i64, }
```

Before 0.45.12 they were `sizeof() has no size for this type`, and in a `const` `the value of a constant uses sizeof of an expression; ...`. `sizeof(*p)` where `p` is a variable is not a pointer type and does not become 8: it stays the value `p` points to, as before (`sizeof() has no size for this type`; write its type). A name declared as a type and also as a variable (in any file of the command) is refused, and neither reading is chosen (`ambiguous.lap`, with `struct Point` and `fn width(Point: *i64)`):

```
ambiguous.lap:3:20: error: sizeof(*Point) is ambiguous: 'Point' is a type and also a variable; write sizeof(*u8) for the size of a pointer (every pointer is 8 bytes), or sizeof(T) with T the type that the variable points to
      3 |     return sizeof(*Point);
        |                    ^
1 error, compilation failed
```

`sizeof` in a constant expression takes a type or a global (`let table: [u16; 7]; const BYTES = sizeof(table);` is 14, from the global's declaration, as `sizeof(table)` gives when the program runs; before 0.45.11 only a global's initializer took it, for a global declared above). `sizeof(x)` of a local variable or a parameter in a constant expression is `the value of a constant uses sizeof(x), and 'x' is a local variable or a parameter, whose size is its type's; in a constant expression sizeof takes a type or a global: sizeof(P), sizeof(i64), sizeof(a global)` (write its type; in a function, outside a constant expression, `sizeof(x)` still works), and `offsetof(P, y)` with no field `y` is `... uses offsetof(P, y), and struct 'P' has no field 'y'`. `sizeof([i64; 3])` is 24 (see Arrays of arrays).

Where it is accepted: wherever an expression is, and in an array length (`[T; N]`, `[T; N * 2 + 1]`, also `[u8; 0x10]`) in a `let`, a global or a struct field.

**What is not a constant is named (0.45.10).** A value or an array length that uses something else is an error at that thing's column (not at the start of the value) that says what it is and how to fix it. `c54.lap`:

```copihue
const SLOTS = PAGES + 1;
fn main() -> i32 { return 0; }
```

```
c54.lap:1:15: error: the value of a constant uses 'PAGES', which is not declared; declare it with const PAGES = <integer>
      1 | const SLOTS = PAGES + 1;
        |               ^
1 error, compilation failed
```

Fix: `const PAGES = 4;` above or below it; then `print_int(SLOTS); println("");` prints `5`. The other forms, with the same file name for each:

| The value uses | The message |
|---|---|
| a global, a `let`, a parameter or a `for` variable (`let base: i64 = 4; const SLOTS = base * 2;`) | `c54g.lap:2:15: error: the value of a constant uses 'base', which is a variable, not a const; a constant expression can use only integer literals, consts, operators, casts (as u8, as *T), sizeof and offsetof: declare it as const base = 4` (the variable's own literal; `<integer>` when it has none) |
| a call (`fn four() -> i64 { return 4; } const SLOTS = four() + 1;`) | `c54f.lap:2:15: error: the value of a constant calls 'four', which runs only when the program runs; a constant expression can use only integer literals, consts, operators, casts (as u8, as *T), sizeof and offsetof: write the value as a number or as another const` |
| a function without a call (`const S = four;`) | `the value of a constant uses 'four', which is a function, not a const; a constant expression can use only ...` |
| a struct or enum name (`const S = P;`) | `the value of a constant uses 'P', which is a type, not a value; a constant expression can use only ...: for its size write sizeof(P)` |
| `sizeof(x)` of a local or a parameter, `offsetof(P, y)` of no field | `the value of a constant uses sizeof(x), and 'x' is a local variable or a parameter, whose size is its type's; in a constant expression sizeof takes a type or a global: sizeof(P), sizeof(i64), sizeof(a global)`, `... uses offsetof(P, y), and struct 'P' has no field 'y'` |
| `true`, `false` | `the value of a constant uses 'true', which is a bool; a constant expression can use only ...: write 1` |
| a string, a cast to a struct, `&x`, a field, an index, `*p` | `the value of a constant uses a string literal; ...`, `... uses a cast to 'P', which is not an integer or a pointer type; ...`, `... uses an address (&x); ...`, `... uses a field access; ...`, `... uses an index expression; ...`, `... uses a pointer dereference; ...` |
| `m::K` that is not a constant of module `m` | `the value of a constant uses 'm::K', which is not a const of module 'm'; declare it there with pub const K = <integer>` |

An array length and the initializer of a global say the same with their own first words (`let n: i64 = 3; let a: [i64; n];` is `an array length uses 'n', which is a variable, not a const; a constant expression can use only integer literals, consts, operators, casts (as u8, as *T), sizeof and offsetof: declare it as const n = 3`; `let k: i64 = n;` at module level is `the initializer of global 'k' uses 'n', which is a variable, ...`). Whether a name is a variable, a function or a type is read from the declarations (`let`, a parameter, `for`, `fn`, `struct`, `enum`) of every file of the command, the constant's own file first (0.45.11; before, only that file, so a variable of another file was `which is not declared; declare it with const ...`). Before 0.45.10 each of these was `the value of a constant must be a constant integer expression` (or `an array length must be a constant integer expression`) at the start of the value (finding 54 of [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7); before 0.45.11 the message ended in `a constant's value can use only integer literals and other consts`, and the initializer of a global had its own (`the initializer of global 'g' is not a constant expression: the name 'BASE', which is not a const`).

A module-level constant can be used above its declaration, as a function can (0.45.9): in a function, in an array length (local, global or a struct field), in the initializer of a global, in a constant index, and in the value of another constant, in any order. That holds across the files of one command (`copihue a.lap b.lap`: `a.lap` may use a constant of `b.lap`), for two files concatenated into one, and for a module's `pub const` used above the `import` that brings it in. Before 0.45.9 a use above the declaration was `use of undeclared variable 'MAP_OK'` (in a function) or `... must be a constant integer expression` (a length or another constant's value). This compiles and prints `11`:

```copihue
fn code() -> i64 {
    if (status() != MAP_OK) { return 1; }
    return MAP_E_EXISTS;
}
fn status() -> i64 { return 0; }
const MAP_OK = 0;
const MAP_E_EXISTS = 11;
fn main() -> i64 { print_int(code()); println(""); return 0; }
```

The compiler registers every module-level `const` of the files before it parses them, and folds each one the first time it is needed, so the constants fold in the order they use each other. Two constants that use each other have no value; that is one error, on the first one reached, with the whole cycle:

```copihue
const A = B + 1;
const B = A + 1;
fn main() -> i64 { print_int(A); println(""); return 0; }
```

```
cycle.lap:1:7: error: constant 'A' depends on itself: A -> B -> A; give one of them a value that does not use the others
```

Fix: give one of them a value that does not use the other, e.g. `const B = 4;` (then `A` is 5 and the program prints `5`). `const N = N * 2;` is `constant 'N' depends on itself: N -> N; give it a value that does not use 'N'`. A constant whose value is an error (a cycle, a name that is not a constant, a division by zero) gives that one error: where it is used (an array of that length, another constant, an index, the initializer of a global) nothing more is reported. Before 0.45.9 it counted as 0, and an array of that length was a second error, `array 'g' of type [i64; 0] has no elements`.

A parameter, a `let`, a loop variable or a `match` binding inside a function may take the name of a module-level constant declared further down: inside its block the name is the local, as before 0.45.9, when that constant was not known there yet. A local cannot take the name of a constant declared above it (`'N' is a constant; a variable cannot reuse its name`, also for a `for` variable and a `match` binding since 0.45.9; before, `for N in 0..3` with a constant `N` above silently used the constant inside the loop). A function or a global named like a module-level constant is an error in either order: `'status' is a constant; a function cannot reuse its name` (0.45.9; before, `status` was the constant and `status()` the function, silently) and `'limit' is a constant; a variable cannot reuse its name` (before 0.45.9, only for a global declared after the constant).

A constant at module level lasts to the end of the file; in a file with `module m;` it is `m`'s, and `pub const SIZE = 6;` makes it reachable as `m::SIZE` from other files (without `pub`: `constant 'm::SIZE' is private to its module`). A constant inside a function lasts to the end of its block. A flat file's constants are in the flat namespace, like its functions and globals.

Errors, all at compile time: `the value of a constant uses ...` and `... calls ...` (something that is not a constant, named, above; before 0.45.10, `the value of a constant must be a constant integer expression`), `the value of a constant divides by zero`, `constant 'N' is already declared` (same scope, or a function-level one that would hide a module-level one declared above it; one declared further down is hidden, as by a `let`), `'N' is a constant; a variable cannot reuse its name` (a `let`, global or local, or a parameter with that name), `cannot assign to a constant` (`N = 3;`, `N += 1;`, `N++;`), `an array length uses ...` (before 0.45.10, `an array length must be a constant integer expression`) and `an array length must be from 1 to 2147483647` (0.45.8; before, `from 0 to`, and a length of 0 compiled; now it is `array 'z' of type [i64; 0] has no elements: ...`, see Local arrays), and `align() does not apply to a constant`. `const` is a contextual word: `const NAME =` starts a declaration, and a variable that happens to be called `const` still works. Tests: `tests/lang/const.lap` and `const_mod.lap` (expected output written by hand and **not run**: this Mac does not execute Linux ELF; the assembly was read, and the CI runs them), `tests/errors/const_bad.lap`, `const_private.lap` and `const_align.lap`. A constant used above its declaration (0.45.9): `tests/lang/const_later.lap` (every form above, and the locals that hide one; golden written by hand), `tests/memfix/kernel_const_late.lap` (two files concatenated into one, run under QEMU with and without `--checked`), the two-file command and the use above an `import` in `tests/memfix/run.sh`, and `tests/errors/memfix_const_cycle.lap`, `memfix_const_self.lap`, `memfix_const_cycle3.lap`, `memfix_const_bad_use.lap` and `memfix_const_name.lap`. What is not a constant (0.45.10): `tests/errors/memfix_const_undeclared.lap`, `memfix_const_global.lap`, `memfix_const_call.lap`, `memfix_const_param.lap`, `memfix_const_fn_name.lap`, `memfix_const_type.lap`, `memfix_const_string.lap`, `memfix_const_cast.lap` (a cast to a struct since 0.45.11), `memfix_const_sizeof.lap` (`sizeof` of a local since 0.45.11), `memfix_const_addr.lap`, `memfix_const_field.lap` and `memfix_const_len_var.lap`, refused in every way the compiler builds by `tests/memfix/run.sh`. One evaluator (0.45.11): `tests/lang/const_global_eq.lap` (with the check of the assembly in `tests/run_tests.sh`, 4o), `tests/lang/const_sizeof_len.lap`, `tests/memfix/kernel_const_size.lap` (run under QEMU: each cast folded in a constant against the same cast made when the program runs), `tests/errors/memfix_const_equiv.lap` (ten expressions that are not constant, each as a `const`, a length and a global: `tests/memfix/run.sh` checks the three messages are the same), `memfix_const_type_cycle.lap`, `memfix_const_type_cycle2.lap`, `memfix_const_size_self.lap`, and the two files `tests/memfix/const_kind_a.lap` and `const_kind_b.lap` (a variable, a function and a type of the second file, named as such). Sizes in any order (0.45.12): `tests/lang/size_order.lap`, `size_nested.lap`, `size_generic.lap` and `sizeof_ptr.lap`, `tests/memfix/size_part_a.lap` with `size_part_b.lap`, `size_import.lap`, `kernel_size_order.lap` (QEMU, with and without `--checked`: each array filled to its last byte, what follows it untouched), and `tests/errors/memfix_size_cycle2.lap`, `memfix_size_cycle3.lap`, `memfix_size_cycle_const.lap`, `memfix_size_cycle_value.lap`, `memfix_size_cycle_generic.lap`, `memfix_size_self_generic.lap`, `memfix_size_bad_use.lap`, `memfix_size_tparam.lap`, `memfix_size_bound.lap`, `memfix_struct_self_value.lap` and `memfix_sizeof_ptr_ambiguous.lap`; `memfix_const_size_later.lap` is gone (its program compiles). Expected outputs of the programs written by hand and not run on this Mac.

### Initializers of globals

A global `let` lives in `.data` (initialized) or `.bss` (not), so its initial value is a number fixed when the program is built. Since 0.44.5 the initializer may be any constant integer expression, and the compiler folds it:

```copihue
const N = 4;
let ahci_port: i64 = 0 - 1;          // dq -1
let flags: u32 = 1 << 31;            // dq 2147483648
let k: i64 = N * 4 + 2;              // dq 18
let low: u8 = 300 as u8;             // dq 44
let tbl: [i64; 3] = [N, N * 2, 1 << 40];
let vga: *u8 = 0xB8000 + 160;
```

What folds is a constant expression, folded by the same evaluator as the value of a `const` and an array length (0.45.11; see Constants): integer and character literals, `const` names, parentheses, `+ - * / %`, `& | ^ << >>`, unary `-`, `~` and `!`, the comparisons and `&&`/`||` (0 or 1), `as` between integer types (it wraps to the width of the target, as at run time) and `as *T` on an integer, `sizeof(T)` and `offsetof(S, f)`. The arithmetic is done at 64 bits, wrapping, and the result is then checked against the declared type: `let m: u32 = 1 << 31` is fine (2147483648), `let a: u32 = 0 - 1` is `expected u32, found constant value 0 - 1 = -1`, `let b: u8 = 200 + 100` is `expected u8, found constant value 200 + 100 = 300` (the operation as written, with its value, since 0.45.48; see Type checking). A plain literal keeps the rule of a local `let` (`let d: u64 = -1` is `expected u64, found integer literal -1`). An `i64` or `u64` accepts any 64-bit result (`let big: u64 = 1 as u64 << 63`, `let all: u64 = 0 - 1`); a pointer takes an address computed from integers. `x as T` with `T` as wide as the global is a reinterpretation (`let s: i8 = 200 as u8` is -56). With `T` wider than the global it is the error of a local `let`, also when the value fits (0.45.50; before, `let G: u8 = 5 as u16;` compiled): `expected u8, found u16; write '5 as u16 as u8' for its low 8 bits`; a value that does not fit keeps the range error. A sum of two `u8` values is not cut to 8 bits before the check, so `(200 as u8) + (100 as u8)` is 300 and is refused for a `u8` global; write `as u8` around the whole sum to wrap it. The result is the same at `-O0` and `-O2`.

An array initializer folds each element the same way, against the element type (`let t: [u8; 3] = [1, 2, 256]` is `expected u8, found integer literal 256; u8 holds 0 to 255: write a value in that range, or '256 as u8' for its low 8 bits (0)` on the element's column; an element of a `[u64; N]` takes a literal of 2^63 or more since 0.45.40). A string initializes a `[u8; N]` array (the bytes and a 0), a `*u8` pointer, or an untyped global (the address of the string). The array literal or string of a global array follows the rule of a local one, in the same function (0.45.16, see Local arrays): more values than `N` is `3 values for an array of 2 elements` (`let g: [i64; 2] = [1, 2, 3]` compiled and reserved three before; so did a global of a module), a string counts its bytes and its final 0 (`let s: [u8; 3] = "abc"` is `4 values for an array of 3 elements (the bytes of the string and its final 0)`; it wrote four bytes before), and any other value is `'g' is an array of 2 elements; initialize it with a literal such as [1, 2], or assign its elements` (before: `the initializer of global 'g' must be an array literal or a string`). Fewer values than `N` leave 0 in the rest.

What does not fold is an error on the `let`, at the column of the part that is not constant, and no output file. The message is the one of a `const` with `the initializer of global 'x'` as its first words (0.45.11): `the initializer of global 'x' calls 'f', which runs only when the program runs; a constant expression can use only integer literals, consts, operators, casts (as u8, as *T), sizeof and offsetof: write the value as a number or as another const`, `... uses 'g', which is a variable, not a const; ...: declare it as const g = 5` (another global or any variable), `... uses an address (&x); ...`, `... uses a string literal; ...` (in an integer slot or an array element), `... uses a struct literal (a global struct needs no initializer: every field starts at 0, and the program sets them when it runs); ...` (see Passing a struct, `origin.lap`), `... uses a field access; ...`, `... uses an index expression; ...`, `... uses a pointer dereference; ...`, `... uses 'true', which is a bool; ...: write 1`. An array element says `element 1 of the initializer of global 'a' calls 'id', ...`. Before 0.45.11 it was `the initializer of global 'x' is not a constant expression: <what>` (`a call`, `the name 'g', which is not a const`, `a struct literal; declare the global without an initializer ...`). Division or remainder by zero is `the initializer of global 'x' divides by zero`, and an array global initialized with something that is not an array literal or a string is `the initializer of global 'x' must be an array literal or a string`. A global that needs run-time code is set in a function (`fn init() { g = f(); }`). Before 0.44.5 these compiled, left the symbol undefined, and failed in nasm (``symbol `x' not defined``) or, in an array, put a 0 in its place without a word. It holds for every way of building: hosted (native and `--nasm`), `-c`, `--freestanding`, `--flat`, `--axe1`, `--axe2`, `--elf` and `--boot`.

Not part of this: a global of an `enum` type cannot be initialized (it "starts at zero"; assign it in a function), a struct global takes no literal (`a struct literal` above; assign its fields in a function), and `[]T` slices keep their own rule (an array, a slice or a string). A global whose name is a word of nasm (`word` is one) is written `$word` in the assembly since 0.45.15 (see Names and symbols).

### Alignment

`align(N)` before `struct`, `packed struct`, a field, a global `let`, or a function sets that alignment. `N` is a power of two from 1 to 4096. Anything else is `align() takes a power of two from 1 to 4096`. `align(64) let` inside a function is `align() applies to a struct, a field, or a global`.

`align(N) fn name() ...` starts the function on a multiple of `N`: the compiler writes `align N, db 0xCC` in front of the label, so the gap is filled with `int3` bytes (a stray fall-through into it traps). It works the same on `interrupt fn`, `syscall fn`, `naked fn`, and `bits 16/32 fn`, in `--flat`, `--boot`, `--freestanding`, in a hosted program, and in a `-c` object. In `--flat` the alignment counts from the load address (`org`): with `--flat 0x400000` a function aligned to 4096 is at `0x401000`, `0x402000`, and so on, as long as the load address is itself a multiple of `N`. `fn _start` is still emitted first; an `align` on `_start` pads in front of it, so it is no longer byte 0. `align(N)` on a generic function is `align() does not apply to a generic function`; on `section`, `import`, `data`, or `extern` it is `align() applies to a struct, a field, a function, or a global`. `tests/flat/align_fn.lap` (bytes and assembly), `tests/lang/align_fn.lap` (hosted; prints the low bits of the addresses), and `tests/align/kernel.lap` (a kernel booted in QEMU that runs a function at `0x9000`) cover it.

A field's `align(N)` replaces its natural alignment, including inside `packed struct`. The struct's alignment becomes the strictest of its fields and of `align(N)` on the struct itself. The size is rounded up to that alignment, so `sizeof` and `offsetof` count the padding. `struct Lines { align(64) a: u64, align(64) b: u64 }` is 128 bytes, with `b` at 64. `align(64) struct One { x: u64 }` is 64 bytes. A packed struct with no `align` stays contiguous.

A global is placed with NASM `align` when it says `align(N)` or when its type's alignment is stricter than 8. In `.bss` the pad is `resb`. Two `align(64)` globals do not share a 64-byte line: their addresses differ by at least 64 and each is 0 mod 64. `tests/lang/align64.lap` prints the offsets, the sizes, the gap, and the low 6 bits of the addresses.

A local is a frame slot below `rbp`. Since 0.45.25 every slot (a local, the copy of a struct parameter, a temporary for a struct literal or a call's result) is whole qwords, so every local is 8-aligned whatever comes before it, and the slot of a type that asks for `align(16)` or more starts 16-aligned from `rbp` (hallazgo 7 of [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7). Before, a struct took exactly its size: after a `packed struct` of 17 bytes the next `i64` was at `rbp-25`, where an atomic (`lock xadd`) could cross a cache line, a split lock, and an atomic load was not one access for another thread. `rbp` is 16-aligned when the function is entered as System V calls it (`rsp + 8` a multiple of 16): always in a hosted program, and in a kernel whose entry stack follows that rule (`tests/memfix/kernel_frame_align.lap` leaves `rsp` at `0x5FF8` before it jumps to `kmain`). A slot is not aligned beyond 16: since 0.45.26 a slot of a type that asks for more is an error (below; 0.45.25 left it 16-aligned), and a global keeps its alignment. The size, the alignment and the field offsets of a struct do not change. `falign_ok.lap` prints `0`, `0` and `9`, each on its line (0.45.24 printed `7` and `7`: `cnt` was at `rbp-25`, `v` at `rbp-41`):

```
packed struct Rec { a: u8, b: u64, c: u64 }
align(16) struct V { lo: u64, hi: u64 }

fn main() -> i64 {
    let r: Rec = Rec { a: 1, b: 2, c: 3 };
    let cnt: u64 = 0;
    let v: V = V { lo: 4, hi: 5 };
    fetch_add(&cnt as *volatile u64, 1);
    print_int((&cnt) as i64 & 7);       // 0
    println("");
    print_int((&v) as i64 & 15);        // 0
    println("");
    print_int(cnt as i64 + r.c as i64 + v.hi as i64);   // 9
    println("");
    return 0;
}
```

There is no message: only frame offsets move. Tests: `tests/lang/frame_align.lap` and `tests/memfix/kernel_frame_align.lap` under QEMU (`FAIL01` with 0.45.24).

Since 0.45.26 a slot of the frame for a type that asks for more than 16 is an error (hallazgo 106): a local (also an array of that type, or a struct that holds one), the copy of a parameter of that type, a struct literal built in the frame (`&Line { ... }`, `return Line { ... }`), and the temporary for a call that returns it (`g = mk();`, `mk().a`). `rbp` is 16-aligned and no more, so such a slot was 16-aligned only (measured under QEMU with 0.45.25: an `align(64)` local at `0x30` and a parameter copy at `0x20`, mod 64). A global keeps its alignment; a function fills one through a pointer. In the same change an array local of an `align(16)` type starts 16-aligned (0.45.25 gave it a qword's alignment: `[V; 2]` after an `i64` was at `rbp-40`). `fwide_ok.lap` prints `0`, `0` and `14`, each on its line (0.45.25 printed `0`, `8` and `14`):

```
align(64) struct Line { a: i64, b: i64 }
align(16) struct V { lo: u64, hi: u64 }

let g: Line;

fn fill(out: *Line, x: i64) -> i64 {
    out.a = x;
    out.b = x + 1;
    return 0;
}

fn main() -> i64 {
    let k: i64 = 3;
    let m: [V; 2];
    m[1].hi = k as u64;
    fill(&g, 5);
    print_int((&g) as i64 & 63);        // 0
    println("");
    print_int((&m[0]) as i64 & 15);     // 0
    println("");
    print_int(g.a + g.b + m[1].hi as i64);  // 14
    println("");
    return 0;
}
```

`fwide.lap` declares `let t: Line = Line { a: 1, b: 2 };` in `main`:

```
fwide.lap:4:9: error: 't' is a Line, which asks for align(64), and the frame is aligned to 16 at most (so is rbp); declare it outside the function, where it keeps align(64)
      4 |     let t: Line = Line { a: 1, b: 2 };
        |         ^
1 error, compilation failed
```

The other slots say what they are: `parameter 'l' is a Line, which asks for align(64), and the frame is aligned to 16 at most (so is rbp); take a *Line, and pass the address of a global Line`; `this Line { ... } is built in the frame: Line asks for align(64) and the frame is aligned to 16 at most (so is rbp); set the fields of a global Line instead`; `the Line that 'mk' returns is built in the frame: Line asks for align(64) and the frame is aligned to 16 at most (so is rbp); give 'mk' a *Line to fill, and pass the address of a global Line`; and `'a' is an array of Line, ...`. Fix: a global, filled through a pointer. 0.45.25 compiled each one; no program of this repository had one. Tests: `tests/errors/memfix_frame_align_wide.lap`, `tests/lang/frame_align_arr.lap`, `tests/memfix/kernel_frame_align_wide.lap` under QEMU (`FAIL01` with 0.45.25).

In a `--flat` image (and so `--axe1` and `--axe2`) nasm counts `align N` from the start of the section, so before 0.44.3 an `align(4096) let` was aligned only relative to its section, and the section started wherever the previous one ended (4 bytes granularity for `.data`, right after the data for `.bss`): the let was on a multiple of 4096 in memory only when its section happened to start on one. Now, when a `--flat` program has an `align(N)` global (or a type stricter than 8) in `.data` or in `.bss`, the compiler starts that section on an `N` boundary too (`section .data align=N`, `section .bss align=N`), counted from the load address. The first aligned global of a section is therefore on a multiple of `N`, and so is every later one that asks for it. No hand padding is needed to get the `.bss` on a page of its own: make an `align(4096) let` the first uninitialized global.

```copihue
let head: i64 = 5;                          // .data: 0x401000
align(4096) let page: [i64; 4] = [1, 2, 3, 4]; // 0x402000
let tail: i64 = 6;                          // 0x402020
align(4096) let zbuf: [u8; 16];             // .bss starts here: 0x403000
let mark: i64;                              // 0x403010
```

That is `tests/align/let.lap` built with `--flat 0x400000`. The cost of an aligned `.data` is in the file: the section starts at the first `N` boundary after the text, so the gap (here from `0x400055` to `0x401000`) is zero bytes in the image; `.bss` is nobits, so an aligned `.bss` costs nothing in the file. With `--axe2` the `.data` is already on the page after the text, and `--sizes` prints `data_at=` and `bss_at=` so the addresses can be read without running the image. With `--axe1` an `align(4096) let` in `.data` does not fit in the one page (`--axe1: the image is ...`). If the load address is not a multiple of `N` (`--flat 0x400800` with `align(4096)`) the build still works and says `warning: align(4096) on a let, but --flat 0x400800 is not a multiple of 4096: the let is aligned from the start of the image`. A global in a named section other than `.data` and `.bss` keeps the old behavior (`align N` inside that section). A hosted program and a `-c` object are unchanged: the linker places their sections on pages. The suite checks the `lea` immediates, the bytes of the data page, `--sizes`, and `-O0` against `-O2`; it does not run the image.

`a = b` copies one struct value onto another of the same type. The copy is exactly the struct's size: whole qwords, then a byte tail, so a packed record does not spill into the next field or array element. It works for locals, globals, array elements (`table[i] = other`), and nested fields (`box.point = p`). A different struct type is a compile error. Nested scalar access (`box.point.x`) addresses that field, not the first eight bytes of the parent.

Passing a struct to a function is still a copy into the callee's frame. There is no move, and the two objects are independent after the assignment.

### Volatile globals

```copihue
let volatile ticks: i64 = 0;
```

Every read and every write of a volatile global is a memory operand. The compiler does not fold it or lift it out of a loop, at `-O0` or `-O2`. Use this for a counter that an interrupt handler updates.

`*volatile T`, `*volatile mut T`, and `*mut volatile T` make accesses through that pointer volatile. `p[i] = v`, `*p = v`, and `*p` load or store the pointee's real width (`u8`/`u16`/`u32`/`u64`), as through any pointer (0.45.14 for a non-volatile `*p`), and the assembly is marked `  ; volatile`. A struct field may be declared `volatile name: T`; reads and writes of that field use the same mark and the field's width, including `ptr->field`. `let volatile` on a struct or an array is a compile error: mark the fields, or point at the object with `*volatile T`. A field may also be a `*volatile T` (`struct Dev { reg: *volatile u32 }`): the field's type keeps the mark (since 0.45.36; before, the field was a `*u32` and `d.reg = p` with `p: *volatile u32` was an error), so a `*volatile u32` goes into it, `*d.reg`, `d.reg[i]` and `*(d.reg + k)` are volatile as through a `*volatile u32` local or parameter, and `let q: *u32 = d.reg;` is the error below.

`volatile` is part of the pointer type. `*volatile mut T` and `*mut volatile T` are both `*volatile T`. `mut` is not part of the type, so `*mut u8` and `*u8` still match. Assigning `*volatile T` to a non-volatile pointer is `expected *u8, found *volatile u8`. The other direction is allowed: `*u8` may initialize `*volatile u8`, and so may an array of `u8`. `*volatile i8` and `*volatile u8` are the same byte pointer. An integer literal still converts to any pointer, including `*volatile u32`. `as` is the explicit drop (`p as *u8`) and emits no instruction.

What is guaranteed: each source-level read or write of a volatile global, a `*volatile` pointee, or a volatile field emits a memory instruction of that width, and the compiler does not reorder those accesses with each other. `-O2` does not delete one, fold one, or lift one out of a loop. What is not guaranteed: `volatile` alone is not a C memory model. Use the atomic builtins below for a protocol. A non-volatile access next to a volatile one can still be simplified. `let volatile` on a local scalar keeps that local in its stack slot when hosted `-O2` puts other scalars in registers. At `-O0`, and with `--freestanding`, `--flat`, or `--boot`, every local is already on the stack. The address of a volatile scalar or a volatile field is `*volatile T`, so `fetch_add(&cell, 1)` type-checks when `cell` is `let volatile cell: u64`.

### Absolute addresses

`*(0x1000 as *u8)` and `*(0x1000 as *u8) = v` read and write a constant address (`u8`/`u16`/`u32`/`u64` by the cast, and a signed cast sign-extends the load since 0.45.14; a bare `*(0x1000)` is 8 bytes). The rule depends on the value of the constant, as the compiler reads it (a literal above `i64::MAX` wraps, so `0xFFFFFFFF80010000` is `-2146369536`):

- In 64-bit code, a constant from `-0x80000000` to `0x7FFFFFFF` is the memory operand itself: `mov byte [-2146369536], 7`. That is the sign-extended disp32 form, and it is emitted exactly as before. `0xFFFFFFFF80010000` (the kernel's top 2 GiB) is that case.
- Any other constant does not fit in a signed disp32. `0xFFFF800000001000`, `0x80000000`, and `0xFFFFFFFF` are that case. The full address goes in a register and the access is through it. A load is `mov rax, 0xFFFF800000001000` and then `movzx rax, byte [rax]` (or `movzx rax, word [rax]`, `mov eax, [rax]`, `mov rax, [rax]`; `movsx`/`movsxd` for `i8`, `i16` and `i32`). A store is `mov rbx, 0xFFFF800000002000` and then `mov byte [rbx], 7`; a stored value is computed into `rax` first, so `rbx` is set after it and the value cannot clobber it. `rbx` is the register the general store already uses, so a naked function must not expect it preserved.
- In `bits 16` and `bits 32` there is no such form. A constant address above `0xFFFF` (`bits 16`) or `0xFFFFFFFF` (`bits 32`), or below `-0x8000` / `-0x80000000`, is a compile error with its line: `address 0xB8000 does not fit in bits 16; use a lower address`. A label that the size of the image puts above 0xFFFF (a global, the slot of a naked local, a string, the target of a far jump) is checked when the image is built (0.45.49, finding 183): `bits 16` code that names it in a 16-bit address or immediate is `bits 16 code addresses 'G' at 0x10128, above 0xFFFF; a 16-bit address keeps its low 16 bits (0x0128), another place. Keep what bits 16 code names below 0x10000: a lower --flat address, a smaller image, or a section at an address below 0x10000`, at the statement that names it, and no image is written (also with `--sizes`, `--elf` and `--axe2`). Before, nasm cut the address without a word while `&G` (`mov eax, G`) had all of it, so a store and a read through a pointer reached two places. The check reads the map of the image nasm built (the assembly it assembles gets `[map symbols]`; the `-S` file does not), so `-S` cannot give it. The text of `asm("...")` is the program's: since 0.45.50 a label it names above 0xFFFF in a 16-bit operand is a warning, `this asm text names 'M' in a 16-bit address or immediate, and it is at 0x10120, above 0xFFFF: the 16 bits keep 0x0120. Unless a segment register makes up the rest, keep it below 0x10000 ...`, and the image is built (an operand that subtracts another label, `msg - base`, is a distance and is not warned); a jump or a call is relative. Test: `tests/flat/refuse/bits16_high.lap`. In the same modes any other constant above 32 bits is `constant 0x100000000 does not fit in 32 bits (bits 32)`, and since 0.45.45 (finding 167) so is one below -2^31, also the negation of a literal (`-0x90000000`, which `neg eax` made +0x70000000: `constant -0x90000000 does not fit in 32 bits (bits 32)`), and a literal written as 2^63 or more, whatever its `i64` value (`0xFFFFFFFFFFFFFFFF`, which was -1; `0xFFFFFFFF80000000`). The register holds -2^31 to 2^32 - 1. Test: `tests/errors/memfix_wide_negative_bits32.lap`.

The same check covers a displacement: `*((rbx + 0x100000000) as *u8)` is `displacement +0x100000000 does not fit in a signed 32-bit displacement` (and 16 or 32 bits in `bits 16` / `bits 32`). A named register assigned a constant that does not fit its width (`eax = 0x100000000`, `ax = 70000`) is `constant 0x11170 does not fit in ax (16 bits)`. A value that fits as signed or as unsigned is accepted (`al = 255` and `al = -1` both are).

A pointer held in a variable (`let p: *u8 = 0xFFFF800000001000 as *u8`) was never affected: the constant is `mov rax, imm64` and the access goes through the pointer. The compiler never emits `[abs ...]`. Text inside `asm("...")` is passed to NASM as written and is not checked.

### Atomics

These builtins work in hosted code and in `--freestanding`, `--flat`, and 64-bit `--boot` code. They are rejected in `bits 16` and `bits 32` (`is a 64-bit operation`). The pointer must be `*volatile u32`, `*volatile i32`, `*volatile u64`, or `*volatile i64`. A non-volatile pointer is `fetch_add() takes a *volatile u32 or *volatile u64, found *u64`. A `*volatile u8` is the same error with `found *volatile u8`. The width is the pointee. A 32-bit operation leaves `eax`, zero-extended into `rax`. The returned type is that pointee (`u32`, `i32`, or `i64` for a 64-bit pointee): since 0.45.37 an `i32` result is sign-extended (`movsxd rax, eax`), so -5 is -5; before, it stayed zero-extended (4294967291) and `atomic_load_acquire(p) < 0` was false (finding 130). `compare_exchange` on a 32-bit cell pops the expected value as `rax` and compares its low half; before 0.45.37 it was `pop eax`, which 64-bit code does not have, and the program did not assemble (`output.asm:157: error: instruction not valid with 32-bit operand size`, finding 129). `atomok.lap` prints `-5`, `-5` and `3`, each on its line:

```copihue
let cell: i32;

fn main() -> i64 {
    let p: *volatile i32 = &cell as *volatile i32;
    atomic_store_release(p, -5);
    print_int(atomic_load_acquire(p));
    println("");
    print_int(compare_exchange(p, -5, 3));
    println("");
    print_int(atomic_load_acquire(p));
    println("");
    return 0;
}
```

Tests: `tests/lang/atomic_i32.lap`, `tests/lang/atomic_cx32.lap`, `tests/memfix/kernel_atomic32.lap` (QEMU).

| Built-in | x86-64 | Returns |
|---|---|---|
| `atomic_load_acquire(p)` | `mov` | the value |
| `atomic_load_seq_cst(p)` | `mov` then `mfence` | the value |
| `atomic_store_release(p, v)` | `mov` | 0 |
| `atomic_store_seq_cst(p, v)` | `xchg` (locked by itself) | 0 |
| `fetch_add(p, v)` | `lock xadd`. A hosted `-O2` statement whose result is discarded is `lock add` | the old value |
| `atomic_add(p, v)` | `lock xadd`, then add the addend. A hosted `-O2` statement whose result is discarded is `lock add` | the new value |
| `swap(p, v)` | `xchg` | the old value |
| `compare_exchange(p, expected, desired)` | `lock cmpxchg` | the old value, whether or not it matched |
| `fence()` | `mfence` | 0 |
| `cpu_pause()` | `pause` | 0 |

On x86 a plain load already has acquire semantics and a plain store already has release semantics. `seq_cst` is the stronger one: the load is followed by `mfence`, and the store is `xchg`. `compare_exchange` does not return a boolean. The caller compares the old value with `expected`. `r10` and `r11` hold the pointer and the addend; they are caller-saved. `tests/lang/atomics.lap` runs the sequence on one thread at `-O0` and `-O2`. `tests/freestanding/atomics.lap` is the instruction stream, assembled and not booted.

Hosted `-O2` emits an atomic on `&name` or `&name.field` as one memory operand when `name` is a global or a stack slot, and not a pointer or an array. A field of a field accumulates the offsets. A pointer variable still loads the pointer into `r11`. An indexed element still computes the address. A load through any other address is `mov r11, rax` and then the `mov` from `[r11]`. A store or a read-modify-write of that other address still pushes it, because the value expression runs first. A statement `fetch_add` or `atomic_add` whose result is discarded is `lock add` (an immediate addend is immediate). When the caller uses the old or the new value, the instruction stays `lock xadd`. `-O0`, `--freestanding`, `--flat`, and `--boot` keep `lock xadd` and the push. A statement that is only a store, `fence()`, or `cpu_pause()` does not emit `xor eax, eax`. A nested call still returns 0. `&cells[i].field` is the address of that field, including a volatile field of an array element, so `atomic_store_release(&cells[i].seq, 7)` writes that cell. `tests/lang/field_atomic.lap` prints the load, the plain field, `sizeof` 64, and both `fetch_add` results. `tests/lang/o2_atomic.lap` prints 0, 6, 10, 2, 9 at `-O0` and `-O2`.

### Function pointers

There is no `fn(...)` type. `&name`, when `name` is not a local or a global, is the address of that function (an `i64`). Calling a local or a global is indirect (`call rbx`), so this works:

```copihue
let f = &add;
f(20, 22);
set_gate(32, &timer);
```

The address can be stored in an integer, a global, or an array element and called later (not the address of a `syscall` or `interrupt` function, below). An indirect call does not check the argument count. A struct argument is an error since 0.45.27 (A struct is not a number; before, its address was passed). Its arguments have no parameter type, so their arithmetic keeps the operands' width (a direct call takes the parameter's width since 0.45.13; see Type checking). `f((a + b) as i64)` still adds at the operands' width, because the cast comes after the sum; `f(a as i64 + b)` is the exact sum. Since 0.45.20 an indirect call does not take a frame address outside `main`, `_start` and a function that never returns: the function it runs is not known there (see Storing a pointer into the frame, A call through a function pointer).

**The address of a function that returns an enum, a struct or a slice (0.45.25).** Such a function writes its result where its caller points `rdi` (see Enums, Returning a struct). An indirect call does not know that: it passes its first argument in `rdi`, and the function writes through it. 0.45.24 compiled `let f = &look; f(5);`, which wrote the enum at address 5; also `let f = look;`, `label_addr(look)`, `t[0] = &mkp;` and `apply(&look, 5)` with `fn apply(f: i64, n: i64) -> i64 { return f(n); }` (of 11 forms measured, with an enum, a struct and a slice, 10 compiled; the other was refused for another reason). Taking that address is an error now, by `&f`, by the name as a value and by `label_addr`. `fnaddr_ok.lap` prints `50`:

```
enum Look { Hit(i64), Miss }

fn look(n: i64) -> Look {
    if (n > 3) { return Look::Hit(n * 10); }
    return Look::Miss;
}

fn look_n(n: i64) -> i64 {
    let r = look(n);
    return match r { Hit(x) => x, Miss => 0 };
}

fn main() -> i64 {
    let f = &look_n;
    print_int(f(5));             // 50
    println("");
    return 0;
}
```

With `let f = &look; f(5);` (`fnaddr.lap`):

```
fnaddr.lap:9:14: error: cannot take the address of 'look': it returns the enum Look through a destination that only a call by name passes, and a call through a function pointer would make it write where its first argument points; call it by name, or take the address of a function that returns a number or fills a pointer it gets
      9 |     let f = &look;
        |              ^
1 error, compilation failed
```

For a struct it says `the struct P`, for `str` or `[]T` `a slice`. Fix: call it by name, or wrap it in a function that returns a number (as `look_n`) or fills a pointer it gets. No program of this repository took such an address. Test: `tests/errors/memfix_fn_addr_sret.lap`.

**The address of a syscall or interrupt function (0.45.26).** The CPU enters such a function (the `syscall` instruction, an IDT gate) and it returns with `sysret` or `iretq`, so a call through a pointer to it does not come back, and an `i64` that holds an address does not say what it points to. The address may be used as a number: in arithmetic (the fields of an IDT gate), by a built-in (`wrmsr`), held by a local, or passed to a parameter whose function does only that, at any depth. A call through it, a `return` of it, a store of it as it is (in a global, an element, a field, a literal, through a pointer), and passing it where it may be called (an indirect call, `thread_spawn`, a method, a generic, a function without a body in this program, or a parameter whose function calls, returns, stores or passes it on) are errors. Before each function is generated, the compiler follows `&f`, `f` as a value and `label_addr(f)` (under casts) and every local that receives one; a local that holds it is followed in the whole function, whatever is assigned to it later. A `data` block that names a function is not followed. Measured with 0.45.25: the 14 forms of the address measured all compiled, and so did a call by name to an interrupt function (a call by name to a syscall function was already an error). `eaddr_ok.lap` (`--freestanding`) writes a gate through a local and LSTAR:

```
packed struct Gate { lo: u16, sel: u16, ist: u8, typ: u8, mid: u16, hi: u32, zero: u32 }

let idt: [Gate; 64];
let ticks: i64 = 0;

interrupt fn tick() {
    ticks = ticks + 1;
}

syscall fn sys_call(nr: i64, a1: i64) -> i64 {
    return a1;
}

fn set_gate(n: i64, handler: i64) -> i64 {
    idt[n].lo = (handler & 0xFFFF) as u16;
    idt[n].sel = 0x08;
    idt[n].typ = 0x8E;
    idt[n].mid = ((handler >> 16) & 0xFFFF) as u16;
    idt[n].hi = (handler >> 32) as u32;
    return 0;
}

fn _start() -> i64 {
    let h = &tick;
    set_gate(32, h);
    wrmsr(0xC0000082, &sys_call);
    return 0;
}
```

`eaddr.lap` (`--freestanding`):

```
let ticks: i64 = 0;

interrupt fn tick() {
    ticks = ticks + 1;
}

fn run(f: i64) -> i64 { return f(); }

fn _start() -> i64 {
    let h = &tick;
    h();
    tick();
    return run(&tick);
}
```

```
eaddr.lap:11:5: error: the address of 'tick' is called through 'h'; 'tick' is an interrupt function: the CPU enters it through an IDT gate and it returns with iretq to the code it interrupted, so a call through a pointer to it does not come back; use the address only as a number: write it into an IDT gate (set_gate(n, &tick)), directly or through a parameter used only that way
     11 |     h();
        |     ^
eaddr.lap:13:16: error: the address of 'tick' goes to parameter 'f' of 'run', which calls it; 'tick' is an interrupt function: the CPU enters it through an IDT gate and it returns with iretq to the code it interrupted, so a call through a pointer to it does not come back; use the address only as a number: write it into an IDT gate (set_gate(n, &tick)), directly or through a parameter used only that way
     13 |     return run(&tick);
        |                ^
eaddr.lap:12:5: error: 'tick' is an interrupt function: the CPU enters it through an IDT gate and it returns with iretq to the code it interrupted, so it cannot be called; the CPU runs it for its vector (asm("int N") raises one)
     12 |     tick();
        |     ^
3 errors, compilation failed
```

The first part of each message says what happens to the address: `is called through 'h'`; `goes to parameter 'f' of 'run', which calls it` (or `passes it where it may be called`, `returns it`, `stores it as it is`); `goes to 'thread_spawn', which may call it` (also an indirect call, a method, a generic); `is returned, and the caller may call it`; `is stored as it is, and what reads it back may call it`. For a syscall function it says `a syscall function: the syscall instruction enters it and it returns with sysret to ring 3` and offers `an MSR (wrmsr(0xC0000082, &sys_call))`. Fix: write the address into an IDT gate or an MSR, directly or through a parameter used only that way. The places of this repository that take such an address (`set_gate(n, &isr)`, `wrmsr(0xC0000082, &sys)`, `program_syscall(&sys_write)`, `let h = &timer;` read as a number) build as before. Tests: `tests/errors/memfix_entry_address.lap`, `tests/memfix/kernel_entry_address_ok.lap` under QEMU.

### Microsoft x64 convention (`ms64`)

UEFI firmware, and Windows code in general, uses the Microsoft x64 convention, not System V. Since 0.44.6 a function and a function pointer can be marked `ms64`. The marker is a modifier like `naked` and `bits`, not a string after `extern`: `extern fn` already means "defined in another `-c` object", and `ms64` says how the call is made, not where the body is.

```copihue
// calling the firmware: a variable of type `ms64 fn` holds the address
let alloc: ms64 fn = bs_allocate_pages;           // read from the boot services table
let status = alloc(0, 2, 7, 1, &addr);           // five arguments: the fifth is on the stack

// defining a function the firmware calls (the entry point of an EFI image)
ms64 fn efi_main(image: i64, table: *SystemTable) -> i64 { return 0; }

// an assembly routine that the Microsoft convention calls: the caller side is the same
naked ms64 fn probe(a: i64, b: i64, c: i64, d: i64, e: i64) -> i64 { asm("lea rax, [rcx+rdx]"); }
```

**Where it goes.**
- `ms64 fn name(...)`, in any order with `naked` and `bits 64`: the function uses the convention. It can be a forward declaration (`ms64 fn f(a: i64);`) and `extern ms64 fn f(...);` with `-c`. A call by name checks the argument count as always.
- `let f: ms64 fn`, `let f: ms64 fn = &g;`, a global `let gf: ms64 fn;`, and a parameter `cb: ms64 fn`: an `i64` that holds a function address. A call `f(a, b)` through it uses the convention. The argument count is not checked, as for any call through a variable. It is the type of a `let`, a global, or a parameter and nothing else: in a struct field, in a return type, or in a cast it is `'ms64 fn' is the type of a let, a global, or a parameter only`. To call a pointer stored in a struct, read it into a `let f: ms64 fn` first.
- `&name` of an `ms64 fn` is the address that firmware must call.

**The call.** At the `call` instruction:
- arguments 1 to 4 are in `rcx`, `rdx`, `r8`, `r9`;
- argument 5 and later are on the stack at `[rsp+32]`, `[rsp+40]`, ..., one qword each, above 32 bytes of shadow space (`[rsp]` to `[rsp+31]`) that the caller reserves and the callee may use. Inside the callee, after the return address, the fifth argument is at `[rsp+40]`;
- `rsp` is a multiple of 16 (so it is 8 modulo 16 on entry to the callee);
- the result is in `rax`;
- `rax rcx rdx r8 r9 r10 r11` (and the vector registers) are destroyed; `rbx rbp rdi rsi r12`-`r15` are kept by the callee. The compiler already treats `rdi` and `rsi` as destroyed by every call, so it needs no change to rely on this.

The compiler does not know the depth of `rsp` at an arbitrary point of an expression, so a call to an `ms64` function aligns the stack where it stands: it evaluates the arguments and pushes them as for any call, keeps the address of that block in `r10`, makes room for the shadow space and the stack arguments below it, rounds `rsp` down to 16, copies the arguments to `rcx rdx r8 r9` and the outgoing area, saves `r10` in a slot above that area, calls, and restores `rsp`. A nested call in an argument is a complete call of its own. The cost is a few instructions per call; a System V call is as it was (the assembly of every program in `tests/` and `examples/` is identical to 0.44.5).

**Defining an `ms64 fn`.** A function with a body gets two labels. `name` is a thunk the caller sees: it saves `rbp`, `rdi`, `rsi`, and `rbx` (the compiler's code uses `rbx` as a scratch register, and the Microsoft convention keeps it), moves `rcx rdx r8 r9` to where the body reads its first four parameters, copies the stack arguments of a function with more than six parameters, calls the body, and restores. `__ms64_name` is the body, an ordinary function (the same code at `-O0` and `-O2`, `--flat`, `--freestanding`, and hosted). `r12`-`r15` are saved by the body whenever it uses them. A call from the body to the function itself goes through the thunk. The entry `rsp` of the thunk is 8 modulo 16, as the firmware leaves it.

A `naked ms64 fn` has no thunk and no frame. The convention is the declaration for the callers, and the parameters are the incoming registers: the first four are `rcx`, `rdx`, `r8`, `r9`. More than four parameters are allowed (up to 16); the fifth and later are not variables, the assembly reads them at `[rsp+40]`, `[rsp+48]`, ... A naked function keeps what the convention asks only if its assembly does.

**Limits.** Integers and pointers up to 64 bits. Copihue has no floating-point type; a struct, a slice (`[]T`, `str`), an enum, or an `own *T` as an `ms64` parameter or argument is an error (`an ms64 parameter is an integer or a pointer; 'p' is a struct, a slice, an enum, or an owning pointer`; `an ms64 call takes integers and pointers; argument 1 is a struct, a slice, or an enum`), and so is an enum return. `ms64` with `interrupt` or `syscall` (`an interrupt or syscall function cannot be ms64`) or with `bits 16` / `bits 32` (`an ms64 function is 64-bit; bits 32 cannot be ms64`) is an error, and so is a call to an `ms64` function from a `bits 16/32` function. At most 16 arguments, as for any call. Fewer arguments than four still reserve the 32 bytes of shadow space. `extern ms64 fn f(...);` (with `-c`) compiles to the same call, and the symbol another object defines with `ms64 fn` is the thunk; that link was compiled but not run here.

`tests/lang/ms64_fn.lap` (Copihue functions, built by the compiler's own assembler) and `tests/lang/ms64_call.lap` (assembly callees that check the registers, the stack, the alignment, and the shadow space) call functions with 0, 1, 4, 5, 6, 8 and 9 arguments. `tests/ms64/kernel.lap` runs the same checks under QEMU, at `-O0` and `-O2`, and a trampoline fills `rdi`, `rsi`, `rbx`, and `r13` with markers before it calls an `ms64 fn` written in Copihue, to check they come back. `tests/errors/ms64_*.lap` are the refusals.

### Interrupt and syscall functions

```copihue
interrupt fn timer() { ticks = ticks + 1; outb(0x20, 0x20); }
interrupt fn fault(err: i64) { ticks = err; }

syscall fn sys_write(nr: i64, a1: i64, a2: i64, a3: i64, a4: i64, a5: i64) -> i64 {
    return a1;
}
```

`interrupt fn` takes no parameters, one integer (the CPU error code), or one pointer to a struct that describes the CPU frame. The prologue saves the general registers (not the `xmm` registers: the compiler emits no `xmm` instruction in an `interrupt fn`, but one its own `asm` writes reaches the interrupted code; see `syscall fn` below) and the epilogue ends in `iretq`. `return` leaves through that epilogue. More than one parameter is `an interrupt function takes 0 arguments, or 1 (the CPU error code)`. A function cannot be both `interrupt` and `syscall`. The integer form is unchanged: the error code is copied from `[rbp+128]` into that local.

```copihue
struct InterruptFrame { rip: i64, cs: i64, rflags: i64, rsp: i64, ss: i64 }
struct PfFrame { error_code: i64, rip: i64, cs: i64, rflags: i64, rsp: i64, ss: i64 }

interrupt fn irq(frame: *InterruptFrame) { frame.rip = frame.rip; }
interrupt fn pf(frame: *PfFrame) { frame.rip = frame.rip; }
```

The pointer form does not copy an error code into a local. The parameter is the address of the CPU frame, and the epilogue reads that local again, so `frame = other` makes `iretq` return through another saved frame. A store `frame.rip = x` or `frame.rsp = y` changes the qword `iretq` will pop. That is the context switch: the handler never names `rsp` or `rbp`.

In 64-bit mode the CPU always pushes `SS`, `RSP`, `RFLAGS`, `CS`, `RIP`, and an error code when the vector has one. The prologue then pushes `rax rcx rdx rbx rbp rsi rdi r8 r9 r10 r11 r12 r13 r14 r15`. With no error code the frame pointer is `[rbp+120]` (`rip`). When the struct's first field is named `error_code`, the prologue keeps the alignment push and the frame pointer is `[rbp+128]` (the error code, then `rip` at offset 8). The fifteen saved registers occupy the 120 bytes immediately below that first CPU qword in either layout, low address first: `r15 r14 r13 r12 r11 r10 r9 r8 rdi rsi rbp rbx rdx rcx rax`. A `SavedRegs` struct in that order is `(frame as i64 - 120) as *SavedRegs`. The scheduler's saved kernel stack is that address; pointing `frame` at another task's `saved_ksp + 120` is the timer switch.

Each of those frame fields must occupy 8 bytes at offset `0, 8, 16, ...`. Declare them `i64` or `u64`: those are 8 bytes and naturally aligned, so five of them sit on the CPU qwords. A narrower field, packed or not, is `interrupt frame field 'rip' must be an 8-byte field at offset 0`. Too few fields is `interrupt frame 'Tiny' needs 5 fields` (6 when the first field is `error_code`). `*i64` is `an interrupt frame parameter must point at a struct`. A struct passed by value is `an interrupt frame parameter must be a pointer`.

The epilogue drops the error code only for a handler whose frame starts with `error_code`. Pointing that handler at a frame saved by a handler with no error code would skip one qword. A `#PF` handler patches `rip` inside its own frame; a timer handler swaps one no-error frame for another.

`iretq` returns to ring 3 when the saved `CS.RPL` is 3, and to ring 0 when the interrupted code was ring 0. The compiler does not build the first frame and does not emit `swapgs`. The first entry into ring 3 is still a frame the kernel pushes itself and then `iretq()`.

### Context switch

```copihue
struct Ctx {
    rip: i64, rsp: i64, rbp: i64, rbx: i64,
    r12: i64, r13: i64, r14: i64, r15: i64
}

if (save_context(&ctx) == 0) {
    ctx.rip = label_addr(after);
    restore_context(&ctx);
}
label after;
```

`save_context(p)` and `restore_context(p)` are the framed-function context switch. The argument is a name or `&name` (a local, a global, or a data label). Anything else is `save_context() takes the address of a context`. In `bits 16` or `bits 32` the error is `save_context() is a 64-bit context switch`.

The context is eight qwords: `rip`, `rsp`, `rbp`, `rbx`, `r12`, `r13`, `r14`, `r15`. `save_context` stores the live `rsp` and `rbp`, the callee-saved registers, and the address of the next instruction. It returns 0. `restore_context` loads those registers and jumps to the saved `rip`, so the matching `save_context` then returns 1. It does not return to its caller.

This is safe because the compiler, not the user, names `rsp` and `rbp`. In a function with a frame the prologue has already set `rbp`, so the saved pair is that frame and the epilogue's `leave` still matches after a restore. `rbx` and `r12`–`r15` are restored too, so a value hosted `-O2` kept in a callee-saved register survives the other task. The address is a `lea` into `r11` before those registers are read. `r11` is not part of the context, and a bare `&name` does not itself use `rbx`. The builtin is `restore_context`, not `switch_to`: a kernel may already have a function `switch_to(n)` that selects a process.

`label name;` emits that name as a NASM label. `label_addr(name)` is `lea rax, [name]` for a `label`, a function, or a data label. An unknown name is `unknown label 'nope'`. In `bits 16` or `bits 32` it is `label_addr() is a 64-bit address`. Taking the address does not change `rsp`. Storing it over `ctx.rip` and then calling `restore_context` resumes at that label with the saved frame, which is the point a kernel used to mark with `lea rax, [.after_sched]`. Jumping there with a frame other than the one `save_context` captured is the caller's responsibility; the compiler does not insert an adjustment.

`tests/lang/context.lap` runs this under Linux, at `-O0` and `-O2`: one resume lands on a label, then two tasks switch until both have continued, and a local kept across the switch is still 42. `tests/ctx` boots under QEMU. A `#PF` handler rewrites `rip` and `rsp`, an `int 0x80` handler switches to another stack, and `restore_context` comes back. COM1 shows `COPIHUE`.

`syscall fn` is a `syscall` entry. Arguments arrive in the Linux convention and are presented to the body as ordinary parameters: `nr` from `rax`, then `rdi`, `rsi`, `rdx`, `r10`, `r8`, `r9`. At most seven parameters. The prologue switches to the stack last stored by `set_syscall_stack(top)` (the top must be 16-byte aligned; the kernel sets this before any entry) and the epilogue returns with `o64 sysret`. NASM has no `sysretq` mnemonic; `o64 sysret` is REX.W SYSRET (encoding `48 0F 07`). It loads RIP from `rcx` and RFLAGS from `r11`, forces ring 3, and takes `CS`/`SS` from `STAR`. The value in `rax` is the return value. With seven parameters the epilogue drops the spacer and the seventh argument with `add rsp, 16` so that drop does not overwrite `rax`. Since 0.45.25 the epilogue clears `rbx`, `rsi`, `rdi`, `r8`, `r9`, `r10` and `rdx` (not for a function of two values) before `sysret` (hallazgo 104): before, ring 3 got what the body left there, its arguments and the address of a local of the syscall stack (measured under QEMU with 0.45.24: `0x3333` in `rdx`, `0x2222` in `rsi`, `0x1111` in `rdi`, `0x5555` in `r8`, `0x6666` in `r9` and `rbx` after a body that called `six(0x1111, ..., 0x6666)`; `0x5fc8`, a stack address, in `rdi` and `rbx` after one that called `fill(&buf)`). Ring 3 gets `rax` (and `rdx`), its own `rcx`, `r11` and `rsp`, and `rbp` and `r12`–`r15` as it left them (the body keeps them). The epilogue of a `syscall fn` or an `interrupt fn` does **not** clear or restore the `xmm` registers. What 0.45.26 changed is that the compiler emits no `xmm` instruction in such a function: the only code it emits on them, the two byte loops of hosted `-O2` (`paddb`, `psadbw` on `xmm0`-`xmm4`), is not used there, and the function takes the scalar loop (with 0.45.25 a syscall function built hosted `-O2` or `-c -O2` left kernel bytes there for ring 3, and an interrupt function overwrote the `xmm` registers of the code it interrupted, since it saves only the general registers). That mattered only in hosted `-O2` and `-c -O2`; `--freestanding` and `--flat` never emitted those loops. `tests/memfix/kernel_syscall_xmm.lap` checks under QEMU that ring 3 gets `xmm0`-`xmm4` back, and `tests/memfix/syscall_xmm.lap` (`-S` at `-O0` and `-O2`, hosted and `-c`) that no `xmm` instruction is in those functions. A value the body writes in an `xmm` register with its own `asm("...")` reaches ring 3 after `sysret` (or the interrupted code after `iretq`), unchecked: measured under QEMU with 0.45.28, `asm("pxor xmm1, xmm1");` in a body of that kernel gives `FAILC`. Save the register before the `asm` writes it and put it back before returning (`asm("movdqu [xkeep], xmm1");` ... `asm("movdqu xmm1, [xkeep]");` with `let xkeep: [u8; 16];`; the same kernel then gives `MEMOK`). `tests/memfix/kernel_syscall_clear.lap` checks it under QEMU (`FAILA` with 0.45.24). The `syscall` instruction does not consult the TSS; `set_syscall_stack` is the stack switch. The compiler does not write `STAR`, `LSTAR`, `SFMASK`, or `EFER`; do that with `wrmsr`.

**Two values (0.45.24).** `syscall fn name(nr: i64, ...) -> (i64, i64)` returns two values, `rax` and `rdx`, which ring 3 reads with `let (a, b) = syscall2(nr, ...)` (Loose instructions, below). Every `return` gives both, `return (a, b);`: `a` is computed and pushed, then `b`, then the drops, then `pop rdx` / `pop rax` and the jump to the `sysret` epilogue, which writes neither register. Off the end the function gives `(0, 0)` (`xor rdx, rdx` before the `xor rax, rax` that a function of one value has). `skernel_ok.lap` compiles with `--freestanding`:

```
syscall fn sys_call(nr: i64, pid: i64, opts: i64) -> (i64, i64) {
    if (nr == 61 && pid == 0 - 1) {
        return (42, 7);
    }
    return (0 - 1, 0);
}

fn user_main() -> i64 {
    let (pid, code) = syscall2(61, 0 - 1, 0);
    return pid + code;
}

fn _start() -> i64 {
    wrmsr(0xC0000082, &sys_call);
    return 0;
}
```

`tests/memfix/kernel_syscall_pair.lap` enters ring 3 with `iretq` and checks there what each call gives back: `(42, a2 + 7)` and `(a1 + 1, a2 - 1)` from two `return (a, b)`, `(a5 + a6, a3 * a4)` with all six arguments (the seven-parameter epilogue, `add rsp, 16`), `(0, 0)` off the end although the body leaves `a2` in `rdx`, `let (_, c)`, and a `let (a, b)` in a loop; COM1 says `MEMOK` under QEMU at `-O0` and `-O2`, with and without `--checked`. With the `xor rdx, rdx` taken out of its assembly it says `FAILC`.

The errors, each at its line:

- `return pid;` (or `return;`) in such a function: `'sys_call' returns two values (rax and rdx); write return (a, b);`. Fix: `return (pid, 0);`.
- `-> (i64, i64)` on any other function (plain, `naked`, `interrupt`): `only a syscall function returns two values (in rax and rdx, to let (a, b) = syscall2(...)); 'split' can return a struct`. Fix: `struct Split { q: i64, r: i64 }` and `-> Split`.
- `return (a, b)` in a function of one value: `return (a, b) gives two values; only a syscall function declared -> (i64, i64) returns two (rax and rdx)`.
- A type other than `i64`, as written: `the two values of a syscall function are i64, in rax and rdx: write -> (i64, i64), not 'u8'` (also `'*i64'`, `'str'`).
- A struct, a slice, an enum or an owning pointer as one of the values would give its address: `return value: expected i64, found P; each value of return (a, b) is an integer in a register (rax, rdx)`. `&t` as one of them is the frame error of `return &t` (`cannot return &t: 't' lives in this function's frame, ...`), for either value.
- `(1, 2, 3)` is `expected ')', found ','`.

A syscall function is entered by `syscall` and leaves with `sysret` to the ring 3 address in `rcx`, so a call to it never comes back to the caller. Since 0.45.24 a call is an error (0.45.23 compiled `sys_call(61, 0)` to `call sys_call`); its address, `&sys_call` for `LSTAR`, stays allowed. `scall.lap` has `let r = sys_call(61, 0);` with `sys_call` declared `-> (i64, i64)`:

```
scall.lap:6:13: error: 'sys_call' is a syscall function: the syscall instruction enters it and it returns with sysret to ring 3, so it cannot be called; ring 3 reads its two values with let (a, b) = syscall2(nr, ...)
      6 |     let r = sys_call(61, 0);
        |             ^
1 error, compilation failed
```

For a function of one value the end is `ring 3 reads its value with syscall(nr, ...)`. Fix: what the kernel also needs goes in a plain function that the syscall function calls. Since 0.45.26 a call through a function pointer to a syscall or interrupt function is refused where the address is taken (Function pointers, The address of a syscall or interrupt function).

**A call to an interrupt function (0.45.26).** The same error as a syscall function (hallazgo 108): an interrupt function returns with `iretq`, which takes a call's return address as `rip` and the caller's frame as `cs`, `rflags`, `rsp` and `ss`; 0.45.25 compiled `tick();`. `tick();` in `_start` of `eaddr.lap` (Function pointers):

```
eaddr.lap:12:5: error: 'tick' is an interrupt function: the CPU enters it through an IDT gate and it returns with iretq to the code it interrupted, so it cannot be called; the CPU runs it for its vector (asm("int N") raises one)
     12 |     tick();
        |     ^
```

Fix: let the CPU run it for its vector, or put what the kernel also needs in a plain function that both call. No program of this repository called one. Test: `tests/errors/memfix_interrupt_fn_call.lap`.

### Naked functions and `bits`

```copihue
bits 16 naked fn real_mode() { asm("xor ax, ax"); }
naked bits 32 fn protected() { hlt(); }
naked fn stub64() { cli(); }
```

`bits` and `naked` stand in either order immediately before `fn`. The default, a function with neither word, is 64-bit and emits no `bits` directive, so existing assembly stays the same.

In `bits 16` and `bits 32` a whole struct is not copied (`gs = gt`, `*p = gt`, `ga[1] = gt`, `gh.s = gt`, `gs = S { ... }`): the copy uses 64-bit registers, and since 0.45.35 every such store is `cannot assign a whole struct 'S' in bits 32: the copy uses 64-bit registers; copy it in a 64-bit function, or with asm (rep movsb)`.

**Memory with a name in `bits 16` and `bits 32` (0.45.36).** A global, a field, an element and `*p` are read and stored with `eax` at the place's width, with one rule: 1, 2 and 4 bytes at their width (`mov byte [rec+4], al`, `movzx eax, word [rec+2]`, `mov dword [count], eax`). A global, a field of a global struct (also of a field) and an element at a constant index are one operand (`[table+4]`); through a pointer (a parameter, a global or local pointer, a pointer field, `p[1]`, `p.f`, `*p`) the pointer is computed into `eax` first and the store goes through `ebx`, pushed before and popped after, so a named `ebx` is kept. A pointer is 8 bytes in memory, as 64-bit code reads it: its low 4 bytes, and a store writes 0 in the high 4 (`mov dword [gp+4], 0`). A scalar global has an 8-byte slot that 64-bit code reads whole: its low 4 bytes, and a store writes the high 4 with the value's extension, 0 for an unsigned type and the sign for a signed one (`push eax` / `sar eax, 31` / `mov dword [g+4], eax` / `pop eax`). `&g`, `&rec.w`, `&table[2]` are `mov eax, g` (plus the offset); `&f` of a function is `mov eax, f`. These are errors, with what to write: an 8-byte integer (`cannot store a u64 in bits 32: a register holds 4 bytes here; use a 32-bit type, or store it in a 64-bit function`; a read is `cannot read a u64 in bits 32: ...; ... read it in a 64-bit function`, also `*p` with `p: *u64`, which before 0.45.36 read the low 4 bytes); an element at a variable index (`an element at a variable index is not available in bits 32; use a constant index, or write the element with asm`); and a store through a pointer whose value reads the first parameter, which lives in `eax`, where the address is computed first (`'v' is in eax, which this store overwrites with the address before it reads the value; copy it to a local first: let t = v;`; the register by name is `this store writes the address into eax before it reads eax; copy eax to a local first: let t = eax;`). Through the first parameter itself the address is already in `eax`: `fn set(p: *Rec, v: u32) { p.a = v; }` compiles. Before 0.45.36 every one of these places was 64-bit code (`mov [gx], rax`, `push rax`, `lea rbx, [ga]`), which nasm refused (finding 123 of [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7).

`naked` emits no prologue and no `leave`. `return`, and falling off the end, are a single `ret` (no `xor rax, rax`). Before 0.45.38 a `return;` with no value wrote `xor rax, rax` first: in 64-bit code the caller got 0 instead of what the function left in `rax` (`naked fn plain() { rax = 7; return; }` gave 0), and in `bits 16`/`bits 32` nasm refused the instruction (finding 134). `tests/lang/naked_return.lap` prints `24`, `25` and `7`, each on its line. It cannot also be `interrupt` or `syscall`. Those two stay 64-bit. A scalar or pointer `let` is a labeled slot next to the function (`__loc_name_N: dd 0` in `bits 16` / `bits 32`, `dq 0` otherwise). The store is `mov [__loc_name_N], eax` or `mov [__loc_name_N], rax`. It is not a stack frame, so it does not depend on `ss` or `sp`. An array or a struct local is `a naked function cannot have local variables`.

A naked function may take parameters. Nothing is copied into a slot. The name is the register the caller already used. 64-bit code, and a naked function with no `bits`, uses `rdi`, `rsi`, `rdx`, `rcx`, `r8`, `r9`, at most six. That is the same order a Copihue call already uses, so `naked fn inc(n)` can return `n + 1` and a hosted caller sees the result. `bits 32` uses `eax`, `ecx`, `edx`, `esi`, at most four. `bits 16` uses `ax`, `cx`, `dx`, `si`, at most four. `bx`, `ebx`, and `rbx` are not parameter registers. In 64-bit code `rbx` is scratch. In `bits 16` and `bits 32` an arithmetic expression restores `ebx` (see below). `bx` and `bp` (and `ebx`, `ebp`, `esi`, `edi`) are naked lvalues in `bits 16` and `bits 32`; a 64-bit function still cannot name them, because `rbx` is the scratch and `rbp` is the frame. `ax` and `eax` are also the accumulator, so a later expression overwrites a parameter that lives there; since 0.45.38 reading it after that is an error (see The first parameter in the accumulator, below). One parameter past the limit is `a naked function takes at most 6 register parameters` (4 in `bits 16` or `bits 32`). A struct parameter is `a naked parameter must be an integer or a pointer`. Taking the address is `naked parameter 'n' has no address`: there is no slot to point at. A pointer parameter is its register also as the base of a store or a read (`*p = v`, `p[1] = v`, `p.f = v`, `p.f`, `&p.f`); before 0.45.36 those loaded it from `[rbp0]`, which nasm refused (finding 126). In `bits 16` a parameter has the register's 16 bits, as the call passes it: a signed type that fits them (`i16`, `i8`) is read sign-extended (`movsx eax, ax`; before 0.45.36 `movzx`, so -1 read as 65535, finding 127), an unsigned one zero-extended. A type wider than the register (`i32` or `i64` in `bits 16`, `i64` in `bits 32`) is the register as the call passes it: its value keeps the register's bits, zero-extended in `bits 16`. Measured in QEMU (0.45.37): in `bits 16` an `i32` parameter given -1 holds 65535, and given 70000 holds 4464 (the call pushes `ax`); an `i16` given -1 holds -1. Pass a value that fits the register, or split a wider one into two parameters. The first parameter in `bits 16`/`bits 32` lives in the accumulator, so it holds what the last expression left there (see the next paragraph).

**The first parameter in the accumulator (0.45.38).** In `bits 16` and `bits 32` the first parameter of a naked function is `ax` or `eax`, where every expression leaves its value. Before 0.45.38 a read after code that overwrote it read that code's value, with no message: after `*p = 90`, `o = *p` read the address 90 and a second `*p = v` wrote there (finding 131). It cannot be kept for later: a naked function has no frame, and a slot next to the function would be shared by a recursive call and by an interrupt. So reading it after something overwrote the accumulator is an error that names the line. The compiler follows what each piece of code leaves there: the parameter's own read, an instruction that writes no register (`cli()`, `hlt()`, `pause()`, `asm("cli")`), a store or a register write whose value is the parameter (`o = v`, `ecx = n`), and an assignment to the parameter (`n = n - 1`, its new value) keep it; a comparison that only jumps on the flags pushes it around its right side and pops it back; an arm of an `if` that ends in `return` or `break` does not reach the code after the `if`; a loop whose body overwrites it does not reach its next turn with it. Anything else overwrites it: an expression, a call, a narrowing to 8 bits (16 in `bits 32`), and a write to `eax`, `ax`, `al` or `ah` by name. `accbad.lap`, a boot sector:

```copihue
section ".boot" @ 0x7C00 {
    data msg {
        db 79, 75, 0;
    }

    bits 16 naked fn put2(p: *u8) {
        outb(0x3F8, *p);
        outb(0x3F8, p[1]);
    }

    bits 16 naked fn _start() {
        put2(&msg as *u8);
        outb(0xF4, 0);
        hlt();
    }
}
```

```
accbad.lap:7:22: error: 'p' lives in ax, which line 7 overwrites before this read; copy it to a local at the start of the function: let t: *u8 = p;
      7 |         outb(0x3F8, *p);
        |                      ^
accbad.lap:8:21: error: 'p' lives in ax, which line 7 overwrites before this read; copy it to a local at the start of the function: let t: *u8 = p;
      8 |         outb(0x3F8, p[1]);
        |                     ^
2 errors, compilation failed
```

`outb` puts the port in `eax` before it evaluates the value, so even the first `*p` read the port. 0.45.37 built it, and in QEMU the sector wrote `S` and a stray byte to COM1 instead of `OK`. Fix: copy the parameter into a naked local (a slot next to the function) before anything else. `accok.lap` boots in QEMU and writes `OK` to COM1:

```copihue
    bits 16 naked fn put2(p: *u8) {
        let q: *u8 = p;
        outb(0x3F8, *q);
        outb(0x3F8, q[1]);
    }
```

(the rest as in `accbad.lap`). In a loop the message says `... before the loop comes back to this read`. Two programs of this repository had the bug and were fixed in their source: `tests/freestanding/bits32_place.lap` summed `p.d` after other terms (it reads `p.d` first now) and `tests/freestanding/div_raw.lap` took `rem_raw(a, b)` of the quotient (it copies `a` to a local). Tests: `tests/errors/memfix_acc_param.lap` (7 forms), `tests/freestanding/acc_param_ok.lap` (what keeps the parameter).

**The accumulator by name (0.45.39).** A naked function that writes the accumulator by name (`rax`; `eax`, `ax`, `al`, `ah`) and reads it back after other code reads what that code left there: `rax = 24; if (n == 0) { ... } rax = rax + 1;` gave `n + 1`, because the condition loads `n` into `rax`, with no message (in `bits 16`/`bits 32` too: finding 137). Since 0.45.39 the compiler follows that value as it follows the first parameter, in every mode. It is what the accumulator held when the function began, or what the program last put there: a write by name (`rax = 24`, `al = 1`, `pop(rax)`), the result of a call to a function of the program or of `syscall` (so `syscall(); while (rax == 0) { ... }` reads the result, as above), and an `asm` whose text names the accumulator or writes it without naming it (`cpuid`, `rdtsc`, `rdmsr`, `lodsb`, `in`, `int`, `mul`, `div`, `call`, ...). A read of `rax` or `eax` by name, an instruction that writes no register (`cli()`, `asm("nop")`), a `push`, any other `asm`, a store, a cast, and a comparison that only jumps on the flags keep it; reading `al` (or `ax`) zero-extends it into the accumulator, which keeps `al` (`ax`) and changes the wider names, and reading `ah` moves it into `al`. Anything else overwrites it, and then a read by name, or a bare `syscall()` (which takes its number from `rax`), is an error with the line. `raxbad.lap`:

```copihue
naked fn next(n) {
    rax = 24;
    if (n == 0) { rsi = 1; }
    rax = rax + 1;
    return;
}

fn main() -> i64 {
    print_int(next(5));
    println("");
    return 0;
}
```

```
raxbad.lap:4:11: error: 'rax' is the accumulator, which line 3 overwrites before this read; write rax after that line, or push(rax) before that line and pop(rax) after it
      4 |     rax = rax + 1;
        |           ^
1 error, compilation failed
```

Fix: `rax = 24;` after the `if` (the function then gives `25`; run in QEMU), or `push(rax);` before the `if` and `pop(rax);` after it. When the code in front of the read on its own line overwrites it (`rsi = n + rax;`, line 28 of `tests/errors/memfix_acc_rax.lap`), the message is `'rax' is the accumulator, which the code in front of it on this line overwrites before this read; put rax first in the expression, or copy it before this line: rsi = rax;`. A bare `syscall()` after such code is, in the same test, `syscall() takes its number from rax, which line 35 overwrites before this read; write rax after that line, right before syscall()`. In `bits 32` the names are `eax` and `esi`, in `bits 16` `ax` and `si`, and for a read of `eax` in `bits 16` `eax` and `esi`, which hold all of it (0.45.44; before, `push(ax)` and `si = ax`): `eax = 24; if (ecx == 0) { esi = 1; } o = eax as u32;` (`eaxbad.lap`) gives `eaxbad.lap:6:9: error: 'eax' is the accumulator, which line 5 overwrites before this read; write eax after that line, or push(eax) before that line and pop(eax) after it`; with ecx = 7, 0.45.38 stored 7. `return;` and falling off the end of a naked function are not reads: the caller gets what `rax` holds. Since 0.45.39 `push()` of anything and `pop()` of another register keep the first parameter in `bits 16`/`bits 32` too (0.45.38 refused the read after them). Tests: `tests/errors/memfix_acc_rax.lap`, `memfix_acc_named.lap`, `tests/memfix/kernel_acc_rax_ok.lap`, `kernel_acc_named_ok.lap` (QEMU), `tests/freestanding/acc_stack_ok.lap`.

**A read after a new value of the same turn of a loop (0.45.40).** The next turn of a loop reads its first read of the accumulator again, with what the end of the loop left there. A read that the same turn already gave a new value, on every path from the top of the loop, is not such a read: a write by name of the whole register (`rax = 5`, `eax = 7`; not `al = 5`), the result of a call, and an `if` whose arms that fall through both do it. A `pop()` and an `asm` give the accumulator the program's value, which may be one from before (a pushed value, an `asm("add rax, 1")`), so a read after them is still a read of the next turn; after an inner loop nothing counts as new (its body may not run), and the increment of a loop counts a value as new only when no `continue` was taken without it. Before 0.45.40 every first read in a loop was such a read, so `while (rdx != 0) { rax = 5; rsi = rax + rsi; rdx = rdx - 1; }` was refused (`which line 6 overwrites before the loop comes back to this read`); it compiles now, and a function that runs it three times and returns `rsi` gives `15` (run in QEMU, `accloop.lap` in README). Tests: `tests/memfix/kernel_acc_loop_ok.lap` (QEMU, 64 bits and `bits 32`), `tests/errors/memfix_acc_loop.lap` (`pop`, `asm` and `al` still refused).

**A builtin is followed as its instruction (0.45.44).** A builtin's arguments are followed as their code runs (one that is not the accumulator itself goes through it), and then its instruction: before 0.45.44 every builtin but a quiet one counted as overwriting the accumulator, so `lodsb(); c = al`, `int(0x15); sig = eax` and `pop(eax); push(ecx); popfd(); if (eax == ecx)` were refused (LapageriaOS, compiled by 0.45.34). Now:

| Builtin | The accumulator after its instruction |
|---------|----------------------------------------|
| `lodsb()` | a new value in `al`; `ax`, `eax` and `rax` keep the bits above it |
| `inb()`, `inw()`, `inl()`, `int(n)`, `cpuid()`, `cpuid_edx()`, `rdtsc()`, `rdmsr()`, `read_cr0()`...`read_cr4()`, `read_rflags()`, `irq_save()`, `rdrand()`, `rdseed()`, `int_carry()`, `save_context()` | a new value, the result (`int(n)` returns there like `syscall()`) |
| `pushfd()`, `popfd()`, `stosb()`, `stosd()`, `rep_*()`, `outb()`, `outw()`, `outl()`, `lgdt()`, `lidt()`, `invlpg()`, `ltr()`, `wrmsr()`, `write_cr0()`, `write_cr3()`, `write_cr4()`, `set_syscall_stack()`, `irq_restore()`, `swapgs()`, `iretq()`, `sysretq()`, `retfq()`, `ljmp()`, `fence()` and `cpu_pause()` as a statement, and the quiet ones (`cli()`, `sti()`, `hlt()`, `pause()`, `cld()`, `std()`, `stc()`, `clc()`, `ud2()`) | kept |
| `sizeof()`, `offsetof()`, `label_addr()`, `section_start()`, `section_end()`, `bss_start()`, `bss_end()`, `div_raw()`, `rem_raw()`, the atomics, `far_jump()`, `restore_context()`, `fence()` and `cpu_pause()` as a value | overwritten |

So `lodsb(); outb(0x3F8, al);` is still an error (the port goes into `eax` first: write `dx = 0x3F8; asm("out dx, al");`), and so is a read after `lgdt(0x500)`, whose address is computed in `eax` (`lgdt(gdtr)` of a data label is `lgdt [gdtr]`). `wrmsr(msr, v)` in `bits 16`/`bits 32` pops `v` back into `eax`, so the accumulator holds `v` after it. An `asm` with an instruction that writes its result in the accumulator (`lodsb`, `lodsw`, `lodsd`, `lodsq`, `in`, `rdtsc`, `rdtscp`, `rdmsr`, `rdpmc`, `cpuid`, `xgetbv`, `int`, `syscall`) and no `pop` or `xchg` gives it a new value, of the bits it writes (`in al, dx` 8; `eax` in 64-bit code is all of `rax`), so `asm("lodsb")` in a loop reads the byte of that turn. A write of `ah` leaves a read of `al` as the code before it left it (`ah = c` moves `c` through `al`). Tests: `tests/boot/acc_bios.lap`, `tests/memfix/kernel_acc_builtins_ok.lap` (QEMU), `tests/freestanding/acc_builtins_ok.lap`, `tests/errors/memfix_acc_builtins.lap`.

**A narrower write after the accumulator was overwritten (0.45.45).** Once code overwrote the accumulator, a write narrower than a name gives that name back only when every byte of it was written again since, on every path: `al = 5`, `lodsb()` and `pop(ax)` do not give back `eax`, and `al = 5` alone does not give back `ax`; `al` and `ah` both written (`ah = 0; al = 5;`, in either order) give back `ax`, and a write of `eax` (or `rax`) gives back all. Before 0.45.45 (since 0.45.39) a narrower write gave a wider name back, with the bits above as the overwriting code left them: `eax = 0x12340000; ecx = z + 1; al = 5; return eax;` returned `5`, not `0x12340005` (QEMU, `bits 16` and `bits 32`, `-O0` and `-O2`; finding 170). Such a read is the error of the accumulator, with `and what is written after that line is only part of it`: `accnarrow.lap` (README) gives `accnarrow.lap:7:12: error: 'eax' is the accumulator, which line 5 overwrites before this read, and what is written after that line is only part of it; write eax after that line, or push(eax) before that line and pop(eax) after it`. An `if` gives back the bytes both arms that fall through wrote; after a loop only what was written before it counts. Test: `tests/errors/memfix_acc_narrow.lap`.

These names are registers only inside `naked`, and only when no local or global has that name:

| Name | Width | Notes |
|---|---|---|
| `ds` `es` `ss` `fs` `gs` | 16 | segment. A write is `mov seg, ax`. A read is `mov ax, seg` and then a zero-extend |
| `al` `ah` `dl` | 8 | `ah` is the high byte |
| `ax` `cx` `dx` `sp` `si` `di` | 16 | `cx = n * 256` computes in the accumulator and writes `mov cx, ax`; a constant is written to the register directly. `si`, `di`, `cx` and `dx` are also accepted in 64-bit naked code. `cl`, `bl`, `ch`, `bh` and `dh` are not names |
| `bx` `bp` | 16 | `bits 16` and `bits 32` only. `register 'bx' is not available in bits 64: rbx is the scratch and rbp the frame of 64-bit code; use rsi, rdi or rdx` |
| `eax` `ecx` `edx` `esp` | 32 | |
| `ebx` `ebp` `esi` `edi` | 32 | `bits 16` and `bits 32` only. `register 'ebx' is not available in bits 64: rbx is the scratch and rbp the frame of 64-bit code; use rsi, rdi or rdx` (`esi`, `edi`: `write 'rsi'`) |
| `rax` `rbx` `rsp` `rbp` `rdi` `rsi` `rdx` | 64 | rejected in `bits 16` and `bits 32`. `rdi`/`rsi`/`rdx` are also the first naked parameters |

`cs` is not in the list. Outside `naked` the error is `register 'ax' is only available in a naked function`. A normal function's code generator uses these registers, and writing one would corrupt the frame. An `interrupt fn` is not naked, so it cannot name `rbp`. The frame pointer parameter is how that function reads and changes the saved `rip` and `rsp`. `far_jump` is the way a function that has a frame reloads `CS` without naming a register. A 64-bit name in `bits 16` or `bits 32` is `register 'rax' is not available in bits 16; write 'ax'`. A local or a global of the same spelling is that variable: `let ax = 7` in a normal function prints 7. A global whose name is a NASM register (`ax:`, `sp:`) is still that variable in Copihue, and NASM then rejects the label, so a global should not use these names. A local does not become a label.

An immediate writes the register directly. `ah = 0x0E` is `mov ah, 14` and leaves `al` alone. `sp = 0x7C00` is `mov sp, 31744`. Expression literals are decimal; the jump form below keeps the source spelling. Any other right-hand side is computed in the accumulator first, and that clears the other bytes of `eax`/`rax`. A segment write always takes that path and then emits `mov ds, ax`, so `ds = 0` is still `mov eax, 0` / `mov ds, ax`. Reading `ds` cannot be `movzx eax, ds` (NASM: invalid combination). It is `mov ax, ds` and then `movzx eax, ax` or `movzx rax, ax`.

`jmp 0x8200` emits `jmp 0x8200`. `jmp other` emits `jmp other` when `other` is a function or a data label in this assembly unit. `jmp(...)` is still a call. An unknown name is `unknown jump target 'name'` and the `jmp` is still emitted. A direct jump is allowed outside `naked`. In a boot sector (`org 0x7C00`) `jmp 0x8200` is a 16-bit near jump: from the instruction after `E9`, the signed displacement lands on `0x8200`.

`jmp rax` and `jmp [resume_rip]` are indirect, and only inside `naked`. NASM treats `jmp rax` as a register jump, not as a label, so outside `naked` the compiler reports `an indirect jmp is only available in a naked function` and does not emit the instruction. A framed function has no business discarding `rbp`. The register names are the same general registers `push` accepts (`ax` through `r15`, not the segment registers). The width has to match the mode: `jmp rax` in `bits 16` is `register 'rax' is not available in bits 16; write 'ax'`. `jmp [name]` reads an address from a global, a `data` label, or a naked local slot. The size prefix is the mode's address width: `jmp qword [resume_rip]` in 64-bit code, `jmp dword [name]` in `bits 32`, `jmp word [name]` in `bits 16`. That is the form AtomicOS used as `asm("jmp qword [resume_rip]")` in `resume_shell`. A name that is not memory is `jmp [name] takes a variable or a data label`, and nothing is emitted. In 64-bit code `rbx` is the scratch of a binary operator, so a value left there does not survive `a + b`. In `bits 16` and `bits 32` that operator push/pops `ebx`, and a shift push/pops `ecx`, so a named `ebx` survives `a + b`. `bp` and `ebp` are safe only because `naked` has no frame.

An `if` or `while` condition in `bits 16` or `bits 32` does not keep that scratch. The compare is still `cmp eax, ebx`: `push ebx` runs first, and `pop ebx` runs after `cmp`. `pop` does not change the flags, so the jump is the same and a named `ebx` (the INT 15h continuation token) is intact when the body runs. `edx` is still saved across the right-hand operand. The same `push ebx` / `pop ebx` wraps every `+`, `-`, `&`, `|`, `^`, `*`, `/`, `%`, or shift, including one outside the condition: `ebx = 7; di = di + 24` leaves `ebx` at 7, not at 24. A shift also push/pops `ecx`, because `shl`, `shr`, and `sar` need `cl`, inside a condition and outside one. A `u32` `>>` in these modes is `shr`, and a `u32` `/` or `%` is `div` (it zeros `edx` for the divide, then pops the saved `edx`). A comparison used as a value (`let x = a == b`, or `si = di == 0`) push/pops `ebx` too. `pop` is after `cmp` and before `sete`, and it does not change the flags. A `let` whose initializer is one of those expressions, a compound assignment (`di += 4` is `di = di + 4`), and each argument of a call take that path, so they do not leave `ebx` modified. A `bits 16` or `bits 32` call itself uses `ax`/`cx`/`dx`/`si` or `eax`/`ecx`/`edx`/`esi`, not `ebx`. `idiv`, and `div` of a `u32`, `push edx` before the divide and `pop edx` after it. The remainder copies `edx` into `eax` before that pop. The zero-divisor path jumps to the same pop, so a named `edx` survives `ax / 7`, `ax % 7`, `ax / 0`, and `u / 2`. A store whose address is not a bare operand pushes `ebx` before the address and pops it after the store. `lgdt`, `lidt`, and `invlpg` of a pointer that is not a data label still use `[bx]` or `[ebx]`, and pop `ebx` afterward. A data label stays `lgdt [gdtr]` and does not touch `ebx`. 64-bit code is unchanged: `rbx` remains scratch, and a condition there does not write 0 or 1 into `rax`.

`*(0x1000 as *u32) = 0x2003` and `*(rbp + 136) = x` are stores whose address is not a bare name. `*p = v` for a named pointer stays the older store, including a `*volatile` pointee. The width is the cast's pointee: `u8`/`i8` one byte, `u16`/`i16` two, `u32`/`i32` four, `u64`/`i64` eight. Through a typed pointer it is that pointee's width (since 0.45.36, see `*e = v` above; in `bits 16`/`bits 32` with the rule of memory with a name). With no cast and no pointer type the store is 4 bytes in `bits 16` and `bits 32`, and 8 bytes otherwise. A number, a usable naked register, or `reg+disp` / `reg-disp` is one NASM memory operand. An integer literal that fits that width is an immediate store and does not use the accumulator: `*(0x1000 as *u32) = 0x2003` is `mov dword [4096], 8195`, `*(rbp + 136) = 7` is `mov qword [rbp+136], 7`, and `*(4200200 as *u8) = 0` is `mov byte [4200200], 0`. Any other value is still computed in the accumulator and stored from it (`mov [rbp+136], rax`). An address that is not one of those operands is evaluated and pushed. In `bits 16` and `bits 32` `ebx` is pushed first and popped after the store, so a named `ebx` is unchanged. 64-bit code still stores through `rbx` and leaves that scratch as it is. A literal that does not fit the pointee is `expected u8, found integer literal 300`. An 8-byte load or store in `bits 16` or `bits 32` is `an 8-byte store is not available in bits 16: a register holds 4 bytes here; store through a *u32 (the low half at the address, the high half 4 bytes after), or store it in a 64-bit function` (or `load`). A load of one or two bytes zero-extends an unsigned pointee and sign-extends a signed one (0.45.14): `movsx eax, byte [8192]` in `bits 16` and `bits 32`, `movsx rax, byte [4096]` in 64-bit code, where an `i32` is `movsxd rax, dword [...]`. A 32-bit unsigned load is `mov eax`, which clears the upper half of `rax`. Before 0.45.14 a signed cast was zero-extended here. Through a typed pointer in `bits 16` and `bits 32` a pointee is read with the rule of memory with a name (a 1-, 2- or 4-byte pointee at its width, a pointer as its low 4 bytes, an 8-byte integer the error above; before 0.45.36 it was read as its low 4 bytes); an address without a type is the 4-byte `mov eax, [eax]` as before (an 8-byte load through a cast is the error above). `rbp` is readable in a 64-bit naked function, so `rax = *(rbp + 128)` is `mov rax, [rbp+128]`.

`far_jump(0x18)` is the 64-bit far return. `jmp 24:label` is not an encoding in long mode. The builtin pushes the selector literal, `lea`s the address of the next instruction, pushes that address, and executes `retfq`. Execution continues at the label. The two pushes are popped, so a frame that was already on the stack is unchanged. `rax` is clobbered. The selector is one integer literal. In `bits 16` or `bits 32` the error is `far_jump() is a 64-bit far return; use ljmp(selector, label) in bits 16 or 32`. Hosted code is `far_jump() is only available with --freestanding, --flat, or --boot`. `retfq()` takes no arguments and emits `retfq`, or `retf` in `bits 16` and `bits 32`. `ljmp` is unchanged and still emits `jmp sel:label`, which NASM accepts in 16-bit and 32-bit code.

`bits 16` and `bits 32` require `naked`. The ordinary frame uses `rbp` and `rax`, which nasm rejects in 16-bit mode (`instruction not supported in 16-bit mode`). Inside those functions the compiler evaluates integers in `eax` / `ebx` / `ecx` / `edx`, so `while (1)`, `if (e)`, `inb`, `outb`, `read_cr0`, and `wrmsr` assemble. After a 16-bit or 32-bit function the compiler emits `bits 64`, so the next function is 64-bit again. `bits 64` emits that one directive before the function and no extra restore after it.

A call from `bits 16` or `bits 32` uses the same registers as a naked parameter, not `push rax` / `pop rdi`. `push rax` has no encoding in `bits 16`, and a 64-bit `ret` would pop a return address the 16-bit `call` did not push. Every function in these modes is naked, so the callee already reads `ax`, `cx`, `dx`, `si` or `eax`, `ecx`, `edx`, `esi`. The caller evaluates each argument into the accumulator, pushes that width (`push ax` or `push eax`), and pops into those registers in reverse. At most four arguments: `a bits 32 call takes at most 4 register arguments`. The callee has to be the same bits mode. `a bits 16 call cannot target a 64-bit function` and `a bits 16 call cannot target a bits 32 function` are the two mismatches. The `call` is near and relative. In `bits 16` the displacement is 16 bits, so the callee must sit within ±32KiB or nasm rejects the object; both functions share `CS`, and a far call is not emitted. An indirect call has no name to check, so `an indirect call is not available in bits 16; call the function by its name, or make the call from a 64-bit function`. The result is left in `ax` or `eax`, which is also the accumulator: the callee must copy the first argument out of `ax`/`eax` before the next expression if it still needs it. A 64-bit call is unchanged (`push rax` / `pop rdi`).

### Loose instructions, `extern`, and `syscall()`

`lodsb()`, `stosb()`, `stosd()`, `stc()`, `clc()`, `cld()`, `std()`, and `ud2()` emit that one instruction. `rep_stosb()`, `rep_stosw()`, `rep_stosd()`, `rep_stosq()`, `rep_movsb()`, `rep_movsw()`, `rep_movsd()`, and `rep_movsq()` emit `rep` and the string instruction (`rep stosd`, `rep movsb`). `rep_stosq()` and `rep_movsq()` in `bits 16` or `bits 32` are `rep_stosq() is not available in bits 16: it moves 8-byte units; use rep_stosd() with twice the count`. None of these take arguments. `lodsb` reads `ds:si` or `rsi` into `al` and steps the index. `stosb` writes `al` at `es:di` or `rdi`. `stosd` writes `eax`. `rep` repeats on `cx` or `rcx`. `cld()` clears DF and `std()` sets it. They take no arguments and assemble in `bits 16`, `bits 32`, and 64-bit code. `rep` still uses whatever DF is at the instruction.

`pushfd()` and `popfd()` are `pushfd`/`popfd` in `bits 16` and `bits 32`, and `pushfq`/`popfq` in 64-bit code.

`push(ax)` and `pop(rbx)` name the register. The names are `ax` `bx` `cx` `dx` `si` `di` `bp` `sp`, the `e` and `r` forms of those, `r8` through `r15`, and `ds` `es` `ss` `fs` `gs`. A 64-bit name in `bits 16` is `register 'rax' cannot be pushed in bits 16; write 'ax'` (`'eax'` in `bits 32`; `pop` says `cannot be popped`; 0.45.40, before it stopped at the mode). A 16-bit or 32-bit name in 64-bit code is rejected the same way (`register 'eax' cannot be pushed in bits 64; write 'rax'`): long mode has no `push eax`. Segments are accepted in every mode. `push(0x33)` is `push 51`. Any other expression is evaluated and then `push rax` (or `push eax`). That evaluation uses the accumulator. `pop(1)` is `pop() takes a register name`. Push and pop are not naked-only. Popping `rbp` in a function that has a frame drops the frame on the floor.

`extern __syscall_rsp;` is a qword with no storage of its own. Reading it is `mov rax, [__syscall_rsp]`. Naming `__syscall_rsp` or `__syscall_user_rsp` makes the compiler emit both quads, which is the same pair `set_syscall_stack` defines. Without `-c`, any other `extern` name needs a definition in this assembly file. `data answer { dq 42; }` is that definition, and the two declarations may come in either order. `let saved_ksp: i64 = 0` is the other form: the NASM label is the Copihue name (`saved_ksp: dq 0`). `extern` of a name that already has a `let` is `extern 'x' is already defined`. With `-c`, an `extern` name that this object does not define is a NASM `extern` (see Relocatable objects). `__syscall_rsp` and `__syscall_user_rsp` stay defined in the object that names them, so only one object in the link may name them.

`syscall()` in `--freestanding`, `--flat`, or `--boot` with no arguments is the one instruction `syscall`. The caller has already set `rax`, `rdi`, `rsi`, and `rdx`. `syscall(n, a1, a2, a3, a4, a5, a6)` loads those registers and then executes `syscall`: `rax` is the number, then `rdi`, `rsi`, `rdx`, `r10`, `r8`, `r9`. The result stays in `rax` until the next expression that writes the accumulator. Six arguments after the number is the maximum (`syscall() takes at most 6 arguments`). A bare `syscall()` stays one instruction, so a program that filled the registers itself does not gain extra moves. In `bits 16` or `bits 32` it is `syscall() is a 64-bit instruction`. Hosted `syscall(n, a1, a2, ...)` is the same register load plus `syscall`. `syscall6` is another name of `syscall`. Since 0.45.24 the three spellings (`syscall`, `syscall6`, `syscall2`) are one builtin in every mode: in a hosted program 0.45.23 emitted nothing for a bare `syscall()` (so `naked fn yield_raw() { rax = 24; syscall(); }` gave back 24; `tests/lang/syscall_bare.lap` prints `0` and `0`, each on its line, `sched_yield`'s result through that function and through `syscall(24)`), and dropped a seventh argument, which is now the error above (`shosted7.lap:2:13: error: syscall() takes at most 6 arguments` for `let r = syscall(1, 1, 0, 0, 0, 0, 0, 99);`; fix: at most six arguments after the number).

**`let (a, b) = syscall2(nr, a1, ..., a6)` (0.45.24)** loads the registers as `syscall` does, executes `syscall`, and stores `rax` in `a` and `rdx` in `b`. Both are `i64` locals of the block, as if declared by two `let`s; `_` for either drops it. The parentheses are the tuple syntax of the language specification (`let (x, y) = pair;`); the compiler takes it only here and in `-> (i64, i64)` / `return (a, b)` of a syscall function (above). Linux gives back only `rax` and keeps `rdx`, so on Linux `b` is the third argument; a kernel of this language gives a second value with `-> (i64, i64)`. The generated text is `syscall`, `mov [a], rax` (or the register of `a` at hosted `-O2`), `mov rax, rdx`, `mov [b], rax`: the second `let` comes right after the first and storing `a` writes no other register; if anything else ever came between them, the compiler says so as its own bug (`the second value of let (a, b) is not next to its syscall2 (this is a compiler bug, please report it)`) instead of reading another `rdx`. `spair_ok.lap` prints `hi`, `3` and `3`, each on its line:

```
fn main() -> i64 {
    let (n, len) = syscall2(1, 1, "hi\n", 3);
    print_int(n);
    println("");
    print_int(len);
    println("");
    return 0;
}
```

`tests/lang/syscall_pair.lap` also has `_`, a `let (a, b)` in a loop body and both values used after other calls. The errors:

- `syscall2` where there is no second value (`let x = syscall2(...)`, a statement, an operand, an argument; `n.syscall2(...)` is `no method 'syscall2' for 'i64'`): `syscall2() gives two values (rax and rdx); read them with let (a, b) = syscall2(nr, ...), or call syscall(nr, ...) for rax alone`. `sone.lap`:

```
sone.lap:2:15: error: syscall2() gives two values (rax and rdx); read them with let (a, b) = syscall2(nr, ...), or call syscall(nr, ...) for rax alone
      2 |     let pid = syscall2(61, 0 - 1, 0, 0);
        |               ^
1 error, compilation failed
```

- `let (a, b)` of anything else (`syscall(...)`, a function, a syscall function, a number; since 0.45.27 `n.syscall2(...)` is its own single error, `syscall2 is a builtin, not a method: write let (a, b) = syscall2(nr, ...);`, where 0.45.26 also said `no method 'syscall2' for 'i64'`; since 0.45.29 a call to a syscall function here gives only this error, where 0.45.28 also gave that of the call): `slet.lap`:

```
slet.lap:2:10: error: let (pid, code) takes two values, and only syscall2(nr, ...) gives two (rax and rdx); for one value write let pid = ...;
      2 |     let (pid, code) = syscall(61, 0 - 1, 0, 0);
        |          ^
1 error, compilation failed
```

- `let (a, b) = syscall2();`: `syscall2() takes the number and up to 6 arguments: let (a, b) = syscall2(nr, a1, ...)`. Seven arguments after the number: `syscall2() takes at most 6 arguments`. In `bits 16` / `bits 32`: `syscall2() is a 64-bit instruction`.
- `let (a: i64, b) = ...`: `the names of let (a, b) take no type: both are i64 (rax and rdx)`. `let (a, a)`: `redeclaration of 'a' in the same block`.
- At the top of a file: `let (a, b) = syscall2(...) is a statement of a function; a global holds one value: declare let g: i64 = 0; and set it in the function`.

Fixes: `let (a, b) = syscall2(nr, ...)` for both values, `let a = syscall(nr, ...)` for `rax` alone. `let r = syscall(8)` stores `rax` into `r` before the next statement. A later immediate store or `if` reloads `r`. A naked `rax = 8; syscall(); while (rax == 0)` keeps the result as well, because that `while` jumps on the flags instead of replacing `rax` with 0 or 1. In `bits 16` and `bits 32` the same condition also restores `ebx` after `cmp eax, ebx`, so `while (ebx != 0)` does not zero a named `ebx`. An arithmetic expression in those modes restores `ebx` as well, so `di = di + 24` does not replace the INT 15h continuation token.

### Raw data

```copihue
data gdt {
    dq 0;
    code32:
    dw 0xFFFF;
    dw 0;
    db 0;
    db 0x9A;
    db 0xCF;
    db 0;
    align 8;
    times 2 dd 0;
}

data banner { db "Copihue", 13, 10, 0; }
```

`data name { ... }` emits the label and the directives in the text stream. Functions and data blocks stay in source order. In `--flat` and `--boot`, `fn _start` is moved to the front and the rest follows source order, so a `data` block written above `_start` lands between `_start` and the next function. Directives end with `;`.

| Directive | Emitted |
|---|---|
| `db`, `dw`, `dd`, `dq` | that NASM directive. A string expands to decimal bytes, so a `;` inside the text is data. Escapes are `\n \t \r \0 \\ \" \'`. An integer literal is copied as written (`0xFFFF` stays hex). A name is a label (`dd gdt`). A label and an integer may be added or subtracted (`dq page + 3`, `dq page - 8`, `dq page + 0x83`); NASM evaluates the address. `1 * 2` is not an operand |
| `times N db\|dw\|dd\|dq value` | `times N dir value` |
| `align N` | `align N, db 0`. The fill is zero, including inside a code section, so a GDT is not padded with `NOP` |
| `label:` | a NASM label |

`asm("...")` still splits on `;`. It cannot express `db "text"`. Use a `data` block for a GDT, a disk address packet, or a message. Since 0.45.27 an `asm` that reads `rbp` or `rsp` as a value, or moves data next to an address of the frame, in a function whose frame ends when it returns is an error (see An asm and an address of the frame, under Storing a pointer into the frame).

## Statements

`let`, assignment (`x = e`, `a[i] = e`, `s.f = e`, `p->f = e`), compound assignment (`+= -= *= /= %=`), `x++`, `x--`,
a block `{ ... }`, `if (c) { } else if (d) { } else { }`, `if carry { } else { }`, `while (c) { }`, `for (init; cond; step) { }`, `for x in e { }`, `for i in start..end { }`, `unsafe { ... }`, `match e { ... }`, `break;`, `continue;`, `return e;`, and expression statements (a call or an assignment; an expression that only computes a value is an error since 0.45.25, written `let _ = e;` on purpose: see Expression statements below). `match` is an expression; see Enums.
`if carry` has no parentheses. It branches on CF (`jnc` skips the body). `if (carry)` is still a call. CF must still be set: `println` and most arithmetic clear it before a later `int_carry()`.
An `if` or `while` whose condition is a comparison, `&&`, `||`, or `!` jumps on the flags. The same is true of the `while` a `for` becomes. The branch does not write 0 or 1 into the accumulator, so `while (rax == 0)` still holds the compared value when it ends, and the body of `if (rax == 0 - 1)` still sees that value in `rax`. A comparison, `&&`, `||`, or `!` used as a value (`let x = rax == 0`) still writes 0 or 1. On the fall-through path the flags are the flags of that `cmp`. `if carry` as the next statement reads those flags.
In a `for (init; cond; step)` loop, `step` can be any simple statement (`i++`, `i += 2`, `i = i * 2`). `continue` jumps to `step`. `for x in e` and `for i in start..end` lower to that same `while`, so `break` and `continue` still apply. The slice and range forms are described under Slices.

### Expression statements (0.45.18, 0.45.25)

A statement is a call, an assignment, or a declaration. An expression that only computes a value (an operation, a comparison, `&&` or `||`, a unary operator, an index, `*p`, `&x`, a cast, a field, a struct literal, a string or array literal, a name or a number) standing as a statement is an error since 0.45.25 (hallazgo 86 of [DESIGN_SELFHOST_S1.md](DESIGN_SELFHOST_S1.md) §7): its value would be dropped, and almost always something else was meant, `x = 1;` for `x == 1;` or `i = i + 1` for a `for` step `i + 1`. The message says what to write. With a place on the left (a name, an element, a field, `*p`), `==` offers the assignment and an arithmetic operator the update; every message offers `let _ = e;`, which computes `e` and drops its value on purpose. `dval_ok.lap` prints `32`:

```
fn bump(p: *i64) -> i64 {
    *p = *p + 1;
    return *p;
}

fn main() -> i64 {
    let x: i64 = 0;
    x = 1;
    let _ = bump(&x) == 1;
    for (let i: i64 = 0; i < 3; i = i + 1) { x = x + 10; }
    print_int(x);                // 32
    println("");
    return 0;
}
```

`dval.lap` writes `x == 1;`, the step `i + 1` and `x < 5;`:

```
dval.lap:3:5: error: 'x == 1' compares and drops the result; to assign, write 'x = 1;', or write 'let _ = x == 1;' to drop it on purpose
      3 |     x == 1;
        |     ^
dval.lap:4:33: error: 'i + 1' computes a value and drops it; to update i, write 'i = i + 1;', or write 'let _ = i + 1;' to drop it on purpose
      4 |     for (let i: i64 = 0; i < 3; i + 1) { x = x + 10; }
        |                                 ^
dval.lap:5:5: error: the value of 'x < 5' is computed and dropped; store it or test it, or write 'let _ = x < 5;' to drop it on purpose
      5 |     x < 5;
        |     ^
3 errors, compilation failed
```

0.45.24 compiled the three (26 forms measured, all compiled). Fix: what the message says. Since 0.45.29 a struct literal is pointed at by its type's name (`P { x: 1, y: 2 };` has the caret on `P`, not on `{`), here and in every other message about a literal. The message is not given over an error the parser already reported in the statement (`-a = 5;`, `A = 6;` with `A` a constant). The bare statement is still generated as `let _ = e;`, so what else is wrong in it is reported too; since 0.45.27 that error is then its only message: `nope + 1;` with `nope` not declared is `use of undeclared variable 'nope'` (0.45.26 also offered `to update nope, write 'nope = nope + 1;'`), and `tests/errors/memfix_expr_stmt.err` went from 8 messages to 4. The errors of the parser still come before those of generating the function, whatever their lines.

`let _ = e;` evaluates every operand of `e`, left to right, calls included, with the same checks as anywhere else (an index of a local array is checked; `*p` reads memory). `estmt_ok.lap` prints `3` and `4`, each on its line:

```
fn bump(p: *i64) -> i64 {
    *p = *p + 1;
    return *p;
}

fn main() -> i64 {
    let n: i64 = 0;
    let _ = bump(&n) + 1;
    let _ = -bump(&n);
    let _ = bump(&n) == 1;
    print_int(n);                // 3: every call ran
    println("");
    let _ = bump(&n) * 2;
    print_int(n);                // 4
    println("");
    return 0;
}
```

From 0.45.18 to 0.45.24 the bare statement `e;` was evaluated the same way. Before 0.45.18 only a call or an assignment standing as a statement was generated: `bump(&n) + 1;`, `-bump(&n);`, `bump(&n) == 1;`, `a[bump(&n)];`, `*f();`, `f() as u8;`, `f().x;` and `P { x: f() };` emitted nothing, not even the call, and `n` stayed 0 (measured with 0.45.17: of 28 forms, the 18 with a call inside one emitted no `call`, at `-O0` and `-O2`). What is wrong in `e` is reported; `estmt.lap` writes `let _ = bump(n) + 1;`:

```
estmt.lap:8:18: error: argument 1 of 'bump': expected *i64, found i64
      8 |     let _ = bump(n) + 1;
        |                  ^
1 error, compilation failed
```

Fix: what the message says, here `let _ = bump(&n) + 1;`. In 0.45.18 no program of `tests/`, `examples/` or `bench/` had such a statement; in 0.45.25 the two tests of 0.45.18 that wrote them on purpose write `let _ = e;` instead, with the same assembly in every mode. Tests: `tests/errors/memfix_dropped_value.lap`, `tests/lang/expr_stmt.lap`, `tests/errors/memfix_expr_stmt.lap`, and `tests/memfix/kernel_expr_stmt.lap` under QEMU (FAIL01 with 0.45.17).

## Operators (highest precedence first)

| Operators | Notes |
|---|---|
| `x[i]` `s.f` `p->f` `f(...)` | postfix |
| `-x` `!x` `~x` `*p` `&x` | unary. The operand is a postfix expression: `-p[1]` is `-(p[1])` (0.45.41, below). `-x` and `~x` have the type of `x`, also a `u64` (0.45.41, below); of a pointer they are a `u64` (0.45.42, below). `!p` is 0 or 1 |
| `e as T` | cast. Looser than unary and postfix, tighter than `*` `/` `+`. `as` is not a keyword |
| `*` `/` `%` | `/` and `%` truncate toward zero. Signed, except with a pointer or a `u64` operand (0.45.39; a literal of 2^63 or more, 0.45.40; a pointer in `bits 16`/`bits 32`, 0.45.41) and a `u32` or (0.45.42) `u64` `/` or `%` in `bits 16` or `bits 32`, which are `div`. With a pointer operand the result is a `u64` (0.45.42, below). Such an operand with a signed one that can be negative is an error (0.45.40, below). In `bits 16`/`bits 32` a signed `/` or `%` of a value with a literal of 2^31 to 2^32 - 1 is an error (0.45.43, below) |
| `+` `-` | the result is then truncated to the result type when that type is narrower than 64 bits |
| `<<` `>>` | the result type is the left operand (a `u64` when it is a pointer, 0.45.42). `>>` is arithmetic, except when the left operand is a `u64` (0.45.39), a pointer (0.45.41) or, in `bits 16` or `bits 32`, a `u32`: then it is `shr`. A constant count is 0 to 63 (0 to 31 in `bits 16`/`bits 32`); outside that it is an error (0.45.39, below); a count that is not a constant is taken modulo 64 (or 32), as the instruction does. In `bits 16`/`bits 32` a signed `>>` of a literal of 2^31 to 2^32 - 1 by a value is an error (0.45.43, below) |
| `&` | |
| `^` | |
| `\|` | |
| `==` `!=` `<` `>` `<=` `>=` | result 0 or 1. Signed, except with a pointer operand (0.45.40), a `u64` operand in 64-bit code (0.45.39; also a literal of 2^63 or more, 0.45.40) and a `u32` or (0.45.42) `u64` compare in `bits 16` or `bits 32` (`jb` / `ja` / `setb` / `seta`). A zero-extended `u8`, `u16` or (in 64-bit code) `u32` still uses the signed condition. An unsigned operand with a signed one that can be negative is an error under `<` `>` `<=` `>=` (0.45.40, below), and so, in `bits 16`/`bits 32`, is a signed one with a literal of 2^31 to 2^32 - 1 (0.45.43, below) |
| `&&` | short-circuit |
| `\|\|` | short-circuit |

**A shift count (0.45.39).** The shift instruction takes only the low 6 bits of its count (5 in `bits 16`/`bits 32`). Before 0.45.39 a constant folded a count of 64 or more to 0 while the instruction shifted by the low bits: `let a: i64 = 1 << 64;` was 1 and `const C = 1 << 64;` was 0, with no message (finding 139). A constant count outside 0..63 (0..31 in `bits 16`/`bits 32`), written as a literal, a `const` or a constant expression, is an error; a count that is not a constant is taken modulo 64 (32), and a constant expression folds the same way, so the two never differ. `let big: i64 = 1 << 64;` (`shiftbad.lap`) gives `shiftbad.lap:2:25: error: shift count 64 is outside 0..63: the shift instruction takes only the low 6 bits of its count, so it would shift by 0; write a count from 0 to 63`; fix: a count from 0 to 63. `let k: i64 = 65; print_int(1 << k); println("");` prints `2`. Test: `tests/errors/memfix_shift_count.lap`.

**A pointer is unsigned in `<` `>` `<=` `>=` (0.45.40).** An ordered comparison with a pointer operand uses `jb`/`ja` (`setb`, ...) in every mode. Before 0.45.40 it used the signed jumps, so an address of 2^63 or more (2^31 or more in `bits 32`), the upper half of a higher-half kernel, compared below a low one, with no message (finding 141). With `low = 0x1000 as *u8` and `high = 0xFFFF800000000000 as *u8`, `if (low < high) { print_int(1); } else { print_int(0); } println("");` prints `1` (0.45.39: `0`). Test: `tests/memfix/kernel_ptr_order.lap`.

**A literal of 2^63 or more is a `u64` operand (0.45.40).** An operation with a literal that only a `u64` holds (written as 2^63 or more, also a `const` of one, or a `const` written `-1 as u64`) is a `u64` operation, also between two literals, in a `const` and in the initializer of a global; arithmetic on it that stays 2^63 or more is again such a literal. Before 0.45.40 the folding and the code took it as its negative `i64`: `0xFFFFFFFFFFFFFFFF / 3` was 0, `1 < 0xFFFFFFFFFFFFFFFF` false, and `0xFFFFFFFFFFFFFFFF >> 60` was `expected u64, found integer literal -1`. `let third: u64 = 0xFFFFFFFFFFFFFFFF / 3; print_int((third >> 56) as i64); println("");` prints `85`. An element of a global `[u64; N]` takes such a literal (before, `expected u64, found integer literal -1`). Test: `tests/lang/u64_literal_ops.lap`.

**An unsigned operand with a signed one (0.45.40).** Under `/`, `%`, `<`, `>`, `<=` and `>=`, a pointer or a `u64` (or a literal of 2^63 or more; in `bits 16`/`bits 32` a `u32`) with an operand of a signed type, or a negative literal, is an error: the unsigned instruction would read a negative value as 2^64 more (2^32 in `bits 16`/`bits 32`), as C does without a word (with `k = -3`, `x < k` was true and `x / k` 0 for nearly every `x`). `mixbad.lap`, with `let x: u64 = 0xFFFFFFFFFFFFFFF0; let k: i64 = -3;` and `if (x < k) { ... }` on line 4, gives:

```
mixbad.lap:4:11: error: 'x < k' mixes u64 and i64: the comparison is unsigned and would read a negative k as k + 2^64; write 'x < (k as u64)' if k is never negative, or '(x as i64) < k' if x is below 2^63
      4 |     if (x < k) { print_int(1); } else { print_int(0); }
        |           ^
1 error, compilation failed
```

Fix: the conversion meant; `if ((x as i64) < k) { print_int(1); } else { print_int(0); } println("");` prints `1`. With a literal: `'x / -2' mixes u64 and a negative literal: the division is unsigned and would read -2 as -2 + 2^64; write 'x / (-2 as u64)' for those bits, or '(x as i64) / -2' if x is below 2^63`. The same error comes from two literals, a `const` and the initializer of a global. `>>` takes its signedness from its left operand only and is not affected; a `u32` with an `i64` in 64-bit code compares signed (the `u32` is zero-extended) and is not affected either. Test: `tests/errors/memfix_mixed_sign.lap`.

**`-x` and `~x` of a `u64` (0.45.41).** A unary `-` or `~` has the type of its operand, as `0 - x` does: of a `u64` it is a `u64` (the negation wraps), so a shift, a division, a remainder or an ordered comparison of it is unsigned. Before 0.45.41 it was an `i64`: with `x = 0x8000000000000000`, `(-x) >> 60` was -8 and `(-x) / 2` negative, and with `z = 0`, `(~z) >> 60` was -1 (finding 147); the same with a literal of 2^63 or more in parentheses (`-(0x8000000000000000)` is 2^63, a `u64`) and in a `const` (`~(0 as u64)`). `-0x8000000000000000` without parentheses is the smallest `i64`, as `-9223372036854775808` is. `let x: u64 = 0x8000000000000000; print_int(((-x) >> 60) as i64); println("");` prints `8`. With a signed value that can be negative under `/`, `%` or `<`, `-x` is the error above: `let k: i64 = -3; if (-x < k) { ... }` (`negbad.lap`, line 4, with `x: u64`) gives `negbad.lap:4:12: error: '-x < k' mixes u64 and i64: the comparison is unsigned and would read a negative k as k + 2^64; write '-x < (k as u64)' if k is never negative, or '(-x as i64) < k' if -x is below 2^63`; fix: `-(x as i64) < k` for the signed comparison. Tests: `tests/lang/u64_unary.lap`, `tests/memfix/kernel_u64_unary.lap`.

**`>>` of a pointer (0.45.41).** `>>` of a pointer is `shr`, and in `bits 16`/`bits 32` `/` and `%` of one are `div`. Before 0.45.41 they were `sar` and `idiv`: `p >> 60` of `0xFFFF800000001004` was -1, and in `bits 32` `hp % 4096` of `0x90001004` was negative (finding 148). `let p: *u8 = 0xFFFF800000001004 as *u8; print_int((p >> 60) as i64); println("");` prints `15`. A pointer with a signed value under `/` or `%` is the error above (`'p % k' mixes *u8 and i64: ...; write 'p % (k as *u8)' if k is never negative, or '(p as i64) % k' if p is below 2^63`); `p % (k as u64)` works as well. Test: `tests/memfix/kernel_ptr_shift.lap`.

**The operand of a unary operator (0.45.41).** `-`, `!` and `~` apply to a postfix expression, as `&` and `*` do: `-p[1]` is `-(p[1])`, `-q.f` is `-(q.f)`, `!s.ok()` is `!(s.ok())`. Before 0.45.41 they took only the name, so `-p[1]` was `(-p)[1]`, refused with `cannot index this expression: the expression has type i64, not a pointer` (finding 152). With `p = &arr[0]` and `arr = [1, 2, 7]`, `print_int(-p[1]); println("");` prints `-2`. Test: `tests/lang/unary_postfix.lap`.

**An integer computed from a pointer is a `u64` (0.45.42).** An integer operation on a pointer that does not give a pointer, `|`, `&`, `^`, `*`, `/`, `%`, `<<` and `>>` with a number, a number minus a pointer, and unary `-` and `~`, gives the address's bits as a `u64` (in `bits 16`/`bits 32`, the 32-bit register, unsigned), so a shift, a division, a remainder or an ordered comparison of the result is unsigned, as of the pointer itself. `p + k`, `p - k` and `k + p` are a pointer, `p - q` of two pointers an `i64`, and `!p` 0 or 1. Before 0.45.42 the result was an `i64`: with `p = 0xF000000000000010`, `(p | 1) >> 60` was -1 and `(p & k) > 5` false, and `(-low) >> 60` of `low = 0x1000` was -1 (finding 154). `ptrbits.lap`, with those `p` and `low`, `print_int(((p | 1) >> 60) as i64); println(""); print_int(((-low) >> 60) as i64); println("");` prints `15` and `15`, each on its line. With a signed value that can be negative under `/`, `%` or `<`, it is the error of a `u64` with a signed value: `let k: i64 = -3; if (-low < k) { ... }` (`negptrbad.lap`, line 4) gives `negptrbad.lap:4:14: error: '-low < k' mixes u64 and i64: the comparison is unsigned and would read a negative k as k + 2^64; write '-low < (k as u64)' if k is never negative, or '(-low as i64) < k' if -low is below 2^63`; fix: `(-low as i64) < k`, true here. Tests: `tests/lang/ptr_unsigned_ops.lap`, `tests/memfix/kernel_ptr_ops.lap`.

**A constant reads a cast to a pointer as unsigned (0.45.42).** The constant evaluator (a `const`, an array length, the initializer of a global) reads a cast to a pointer, and an address plus or minus a number, as unsigned, as the code does; the difference of two addresses is an `i64`. Before 0.45.42 a cast to a pointer of 2^63 or more was its negative `i64` there: `(0xF000000000000000 as *u8) >> 56` was -16 in a `const` and 240 in a function, and `/`, `%` and `>` differed too (finding 153). `const TOP = (0xF000000000000000 as *u8) >> 56;` with `print_int(TOP); println("");` prints `240`. A negative value with it under `/`, `%` or `<` is the error of a `u64` with a negative literal: `const HALF = (0xF000000000000000 as *u8) / -2;` (`constbad.lap`, line 1) gives `constbad.lap:1:42: error: '(0xF000000000000000 as *u8) / -2' mixes u64 and a negative literal: the division is unsigned and would read -2 as -2 + 2^64; write '(0xF000000000000000 as *u8) / (-2 as u64)' for those bits`; fix: the divisor meant (with `/ 2`, `print_int(HALF >> 56)` prints `120`). Tests: the same two. That is the text of 0.45.43; 0.45.42 wrote the cast without parentheses and also offered the conversion of the cast to `i64`, which no `i64` holds.

**A `u64` in `bits 16`/`bits 32`, and `x as i64` there (0.45.42).** In `bits 16`/`bits 32` a `u64` (a parameter, a cast, the value of a call; one in memory cannot be read there) is the 32-bit register and compares and divides unsigned, as a `u32`. Before 0.45.42 it took the signed instructions: a `u64` parameter given `0x90000000` was below 5 and `a / 3` negative (finding 155). An `i64` there is the register with the signed instructions (a type wider than the register, above), so `x as i64` of a `u32`, a `u64` or a pointer would be negative from 2^31 on: `(gu as i64) < 5` was true for `gu = 0x90000000` (finding 156). That cast is an error; a literal and a signed value are not refused. `casti64.lap`, with `gu: u32` and line 5 `if ((gu as i64) < 5) { o = 1; } else { o = 0; }` in a `bits 32 naked fn`, gives `casti64.lap:5:16: error: 'gu as i64' in bits 32: an i64 here is the 32-bit register, which the signed instructions read as negative from 2^31 on; write 'gu as u64' for the value of gu, or 'gu as i32' if it is below 2^31`; fix: `(gu as u64) < 5`, which stores `0` in `o` (in QEMU). Tests: `tests/memfix/kernel_u64_bits32.lap`, `tests/errors/memfix_cast_i64_bits32.lap`.

**A literal of 2^31 or more with a signed value in `bits 16`/`bits 32` (0.45.43).** There a signed value is the 32-bit register with the signed instructions, which read a literal of 2^31 to 2^32 - 1 as that number minus 2^32. A signed ordered comparison, `/`, `%`, `div_raw`, `rem_raw` or `>>` of a value with such a literal is an error that writes the unsigned form; before 0.45.43 it used the negative number with no message: with `t = 5`, `t < 0x90000000` was false and `0x90000000 >> t` negative (finding 159). Two literals fold at 64 bits, an unsigned operand already takes the unsigned instruction, and `==`, `+`, `|` keep the same bits: none is refused. `widelit.lap`, with line 5 `if (t < 0x90000000) { o = 1; } else { o = 0; }` and `t: i64` in a `bits 32 naked fn`, gives `widelit.lap:5:11: error: 't < 0x90000000' in bits 32: the comparison is signed, and the 32-bit register reads 0x90000000 as -1879048192; write '(t as u32) < 0x90000000' if t is never negative` (the literal as the source wrote it, since 0.45.45; 0.45.43 and 0.45.44 wrote `2415919104`, finding 172); fix: `(t as u32) < 0x90000000`, which stores `1` in `o` for `t = 5` (in QEMU). For `>>` the form is `(0x90000000 as u32) >> t`. In the same way an `i64` local does not take such a literal (finding 160): `let x: i64 = 0x90000000;` (`widelet.lap`, line 4) gives `widelet.lap:4:18: error: 'x' is an i64, and in bits 32 an i64 is the 32-bit register, which the signed instructions read from -2147483648 to 2147483647: 0x90000000 would be -1879048192; declare x u32 for 0x90000000, or write '0x90000000 as i32' for -1879048192` (0.45.43 and 0.45.44: `2415919104`); fix: `let x: u32 = 0x90000000;`, and `(x >> 28) as u32` is `9` (in QEMU; 0.45.42 gave -7). An argument and a value returned are the call's register, as for a parameter wider than its register (above): `wrmsr(0xC0000080, 1)` is not refused. Test: `tests/errors/memfix_wide_literal_bits32.lap`.

**An `i64` does not take a `u32` or a `u64` in `bits 16`/`bits 32` (0.45.45).** For the reason of `x as i64` (finding 156), `let x: i64 = v`, `let x = v` (a `let` without a type is an `i64`) and `x = v` with `x` an `i64` and `v` a value of type `u32` or `u64` are an error there: before 0.45.45 they left `x` negative from 2^31 on, with no message (with `gu: u32 = 0x90000000`, `let x: i64 = gu;` made `x < 5` true; `let x = cpuid(0x80000000);` made `x > 5` false; finding 169). `letu32.lap` (README) gives `letu32.lap:5:18: error: 'x' is an i64, and in bits 32 an i64 is the 32-bit register, which the signed instructions read as negative from 2^31 on: 'gu' is a u32; declare x u32, or write 'gu as i32' if it is below 2^31`; fix: `let x: u32 = gu;` (`x < 5` is then false, in QEMU). A literal is the rule above; a signed value, an `i32` cast and `inb()` are not refused; an argument and a value returned are the call's register (finding 127). Test: `tests/errors/memfix_unsigned_i64_bits32.lap`.

**An operation of literals in `bits 16`/`bits 32` is the number of its value (0.45.46).** `0xFFFFFFFF / 2`, `0x80000000 >> 1`, `-0x7FFFFFFF - 2`, `1 << 29`: an operation of literals (`+ - * / % & | ^ << >>`, and `-` of one) is the literal of its value at 64 bits at every level (see Type checking), and its code is that number, `mov eax, value`. Before 0.45.46 `-O0` computed it in the 32-bit register with the signed instructions, and `-O1`/`-O2` folded only `+ - * / %` of two numbers: `0xFFFFFFFF / 2` was `idiv` of -1 by 2, 0, at `-O0`; `0x80000000 >> 1` was `sar`, `0xC0000000`, at every level; and with `t: i32 = 7`, `t < 0xFFFFFFFF / 2` was false at `-O0` (finding 174; in QEMU, a grid of 283446 runs of two-literal forms gave 10668 wrong values in `bits 16`/`bits 32` with 0.45.45, and none in 64-bit code). A value that no 32-bit register holds is the error of such a constant, with the operation as written and its value (finding 175), the same at `-O0` and `-O2`: `t < 0xFFFFFFFF + 1` (which was `t < 0` at `-O0`) gives `constant 0xFFFFFFFF + 1 = 0x100000000 does not fit in 32 bits (bits 32)`, and `t > -0x7FFFFFFF - 2` gives `constant -0x7FFFFFFF - 2 = -0x80000001 does not fit in 32 bits (bits 32)` (0.45.45 took it at every level: the left side is a negation, which `-O2` does not fold). Fix: a constant in -2^31 to 2^32 - 1, the range the register holds. Tests: `tests/memfix/kernel_lit_ops_bits32.lap` (QEMU, 8 checks), `tests/errors/memfix_lit_ops_bits32.lap`.

**A message writes a literal as the source did (0.45.46).** The error of a constant that does not fit in 32 bits writes a literal in decimal or in hex as written (`constant 4294967296 does not fit in 32 bits (bits 32)`; before, always hex: `0x100000000`), a `const` as its definition, and an operation of literals as written with its value, in hex when one of its literals is (`constant 4294967295 + 1 = 4294967296 ...`). A literal written in hex is in hex in every message that quotes an expression (since 0.45.45 only in those of findings 159, 160 and 169): `'(0x90000000 as u32) / k' mixes u32 and i32`, `'y < -0x10' mixes u64 and a negative literal`, `'rdmsr(0xC0000080) < k'` (before, `2415919104`, `-16` and `rdmsr(3221225600)`). The range error of a literal writes it so too: `expected u8, found integer literal 0x12C; u8 holds 0 to 255: write a value in that range, or '0x12C as u8' for its low 8 bits (44)` (before, `300`). Ranges and computed values stay in decimal (finding 175). Test: `tests/errors/lit_source_text.lap`.

**A message names a `const` and writes a shift count as the source did (0.45.47).** A use of a `const` is the number of its value, and a message that quotes it writes its name with that value, also qualified (`cfg::SIZE`): `let e: u8 = K;` with `const K = 300;` is `expected u8, found constant K = 300; u8 holds 0 to 255: write a value in that range, or 'K as u8' for its low 8 bits (44)` (before, `found integer literal 300 ... or '300 as u8'`, a fix that drops the name), and in `bits 32` `t < KW` with `const KW = 0x100000000;` is `constant KW = 0x100000000 does not fit in 32 bits (bits 32)` (before, the value alone). The count of a shift outside its range is as written: `a << 0x40` is `shift count 0x40 is outside 0..63` (before, `64`), `a >> SH` with `const SH = 0x40;` is `shift count SH = 0x40`, and `a << (16 + 48)` is `shift count 16 + 48 = 64`, at the start of the count at `-O0` and `-O2` (before, `-O2` put it on the operator of the folded count). The range error of the initializer of a global is on its operator at `-O0` too, as at `-O2` and as in a local (`let c: u8 = 200 + 100;` at the `+`; before, `-O0` put it on the first literal). An operation of constants is written as the source has it, with its value, the same in a global and in a local (`found constant value 200 + 100 = 300`, 0.45.48; before, `found constant value 300` in a global and `found integer literal 300` in a local). Test: `tests/errors/const_name_text.lap` (finding 180), `tests/errors/const_op_text.lap` (finding 182).

`&x` is the address of the variable `x` and has the type `*T` when `x: T`, whatever `T` is (a local, a parameter, a global). For a pointer `p: *T` that is a `**T` (0.45.15): `**pp` reads what `p` points to, `*pp = q` changes `p`, and `&pp` is a `***T`. A parameter whose address is taken lives in its stack slot (at `-O2` too), as any `&param`. `&a` of an array and `&s` of a struct are unchanged; `&p[i]` and `&p.f` are still where `p` points. `addrp.lap` prints `42`, `7` and `42`, each on its line:

```
fn show(v: i64) {
    print_int(v);
    println("");
}

fn repoint(pp: **i64, q: *i64) {
    *pp = q;
}

fn main() -> i64 {
    let x: i64 = 42;
    let y: i64 = 7;
    let p: *i64 = &x;
    let pp: **i64 = &p;
    show(**pp);                  // 42
    repoint(&p, &y);
    show(*p);                    // 7: p now points at y
    show(x);                     // 42
    return 0;
}
```

Before 0.45.15 `&p` of a pointer local, parameter or global was `p` itself (`mov rax, [rbp-16]`, not `lea`), with the type `*T`: `let pp: **i64 = &p` was `expected **i64, found *i64`, and `&p as **i64` compiled into a `**pp` that read `x` as an address. Where `&p` was used to get the pointer, it is now an error that says so (`addrp_bad.lap`):

```
addrp_bad.lap:4:19: error: expected *i64, found **i64: '&p' is the address of the pointer 'p'; write 'p'
      4 |     let q: *i64 = &p;
        |                   ^
1 error, compilation failed
```

Fix: `let q: *i64 = p;`. An argument says which: `argument 1 of 'first': expected *u8, found **u8: '&p' is the address of the pointer 'p'; write 'p'` (`tests/errors/memfix_addr_of_ptr_arg.lap`). `&p` of an owning pointer is still `an owning pointer has no address`. Tests: `tests/lang/addr_of_ptr.lap` (local, parameter, global, `***`, `*volatile`, `*u8`, `*P`), `tests/errors/memfix_addr_of_ptr.lap`, and `tests/memfix/kernel_ptr_array.lap` under QEMU.

As in Rust, bitwise operators bind tighter than comparisons: `x & 2 == 2` means `(x & 2) == 2`. `1 + 2 as u8` is `1 + (2 as u8)`, and `&e as *u8` is `(&e) as *u8`.

A type name followed by `<` is a generic type (`x as *Box<i64>`), so `e as T < x` does not read as a comparison. When what follows the `<` is not a list of types closed by `>` (a number, a name and then `)`, an expression), it is one error, at the `<`, that writes the comparison with parentheses (0.45.14; `ascmp.lap`, with `x: u8 = 200` and `one: u8 = 1`):

```
ascmp.lap:4:25: error: 'u8 < 50' after 'as' reads as a generic type; write '((x + one) as u8) < 50' to compare the cast value
      4 |     if ((x + one) as u8 < 50) {
        |                         ^
1 error, compilation failed
```

Fix: `((x + one) as u8) < 50`. A pointer cast is the same (`p as *u8 < q`: `write '(p as *u8) < q' ...`). Before 0.45.14 the message was `expected a type, found '50'`, or `expected ',' or '>' after a type argument, found ')'` with a name after the `<`. A `<` that does close a list of types is still read as a type: `f(x as i64 < a, b > c)` is `expected ',', found 'c'`; write `(x as i64) < a` there too.

## Type checking

A direct assignment (`let`, `x = e`, `a[i] = e`, `s.f = e`, `p->f = e`), a direct call, and `return` check integer and pointer types. A mismatch is `file:line:col: error: expected T, found U`, with the source line and a caret. A call says `argument N of 'f': expected T, found U` (N starts at 1). Since 0.45.2 a direct call also checks a struct against its parameter: a struct parameter takes that same struct, and a pointer parameter does not take a struct (see Passing a struct for the messages and their fixes). Since 0.45.3 a field access `x.f` checks that `x` is a struct or a pointer to one and that its struct has `f` (see Field access). Since 0.45.4 `let t: P = e` and `t = e` with a struct `t` check that `e` is a `P` (see Struct values). A return says `return value: expected T, found U`. The compiler keeps going and ends with `1 error, compilation failed` or `N errors, compilation failed`.

`as` converts on purpose. It is allowed between any two types. A cast to a pointer or to `i64` / `u64` emits no instruction. A cast to `i8` / `u8` / `i16` / `u16` / `i32` / `u32` keeps the low bits: unsigned zero-extends (`300 as u8` is 44), signed sign-extends (`200 as i8` is -56). That explicit cast is not a range error.

These implicit conversions stay legal, because kernels and the existing programs rely on them:

- An integer literal, including `0` and `0xB8000`, converts to any pointer. `let vga: *u16 = 0xB8000` needs no `as`. The same form covers `0x8000`, `0x10000`, `0x200000`, and `0x400000`. A variable that is an integer does not: `let n = 1; let p: *u8 = n` is an error, and `let p: *u8 = n as *u8` is the fix.
- `*i8` and `*u8` are the same byte pointer. `*u8` and `*Point` are not, and neither are `*u8` and `**u8`, or `*i32` and `*i64`.
- `mut` is not part of the comparison. `volatile` is. `*mut u8` and `*u8` match. `*volatile u8` does not match `*u8`: dropping volatile is `expected *u8, found *volatile u8`. Assigning `*u8` to `*volatile u8` is allowed. `*volatile i8` and `*volatile u8` match.
- A narrower integer promotes to a wider one (`u8` passed to `putc(c: i64)`, `return` of a `u8` from `-> i64`).
- A pointer plus or minus an integer has that pointer's type and may also be used as `i64`. An array decays to a pointer to its element and may not be used as `i64` without `as`. `&function` is `i64`, not a pointer. `&struct` is `*Struct` and does not become `*u8` without `as`.
- A string literal is `*u8`, except in a `str` or `[]u8` destination, where it is that slice (see Strings). `malloc` returns an address that converts to any pointer and to an integer. `bss_start()` and `bss_end()` are `*u8`; `bss_end() - bss_start()` is `i64`.
- `read` / `write` buffers, `free`, `lidt`, `lgdt`, and `invlpg` accept an integer or any pointer. `&` of a struct is one of those addresses: `lgdt(&gdtr)` and `lidt(&idtr)` with `gdtr` and `idtr` of struct type need no `as`. `save_context(&ctx)` and `restore_context(&ctx)` take that same address of a struct. `syscall` and `syscall6` arguments are raw register values, so a pointer or an integer is accepted.

A literal that does not fit the destination is an error that gives the range and the two fixes (0.45.40): `expected u8, found integer literal 300; u8 holds 0 to 255: write a value in that range, or '300 as u8' for its low 8 bits (44)`. A constant value in the initializer of a global says `found constant value` the same way. An operation of constants, in a global or in a local, is written as the source has it, a `const` by its name, with its value, and the fix casts it (0.45.48, finding 182; before, `found constant value 300` in a global, `found integer literal 300` in a local, and only the value for `K + 1`): `expected u8, found constant value 200 + 100 = 300; ... or '(200 + 100) as u8' for its low 8 bits (44)`, `found constant value K + 1 = 301 ... or '(K + 1) as u8'`, `found constant value -K = -300`; the value is in hex when a literal of the operation is (`KH + 1 = 0x12D`). In `bits 16`/`bits 32` the error of a constant that does not fit in 32 bits names a `const` in an operation the same way: `constant KW + KW = 0x100000000 does not fit in 32 bits (bits 32)` (before, `0x80000000 + 0x80000000`). A plain literal and a `const` alone keep their form. Test: `tests/errors/const_op_text.lap`. A cast of a constant in a global is written so too, and the fix casts it again (0.45.49; before, `found constant value 300 ... or '300 as u8'`): `let g: u8 = (200 + 100) as u16;` is `expected u8, found constant value (200 + 100) as u16 = 300; ... or '(200 + 100) as u16 as u8' for its low 8 bits (44)`, and `K as u16` is `found constant value K as u16 = 300 ... or 'K as u16 as u8'`; a wider integer in a local names a `const` too (`expected u8, found u16; write 'K as u16 as u8' for its low 8 bits`; before, `'200 as u16 as u8'`). In `bits 16`/`bits 32` a constant no 32-bit register holds is that one error alone, also in a `let`, a store and a `return` of a narrower type (0.45.49; before, the range error came first at the same column, and its fix, `(KW + KW) as u32`, is the same error). Tests: `tests/errors/const_cast_text.lap`, `tests/errors/reg32_one_error.lap`. The ranges are `u8` 0..255, `i8` -128..127, `u16` 0..65535, `i16` -32768..32767, `u32` 0..4294967295, `i32` -2147483648..2147483647. `-1` does not fit an unsigned type. `0xFF` fits `u8` and does not fit `i8`. `i64` accepts any integer literal; a negative literal does not fit `u64`, and one written as 2^63 or more (`0xFFFFFFFFFFFFFFFF`) does since 0.45.39 (see Lexical structure).

**A field of a struct literal and an element of an array literal (0.45.39).** The value of a field in `P { a: v }` and of an element in `let a: [T; N] = [v, ...]` must fit it, as in `p.a = v` and `a[i] = v`: a literal that does not fit, or a wider integer without `as`, is an error, wherever the literal is (a `let`, an assignment, `*q = P { ... }`, a `return`, an argument, a field of another literal, an element of an array of structs). Before, a local literal kept the low bytes with no message: `P { a: 300 }` with `a: u8` stored 44, and `[7, 300, -1]` in a `[u8; 3]` stored 44 and 255 (finding 138). `fitbad.lap`, with `let p = P { a: 300, b: 1 };` and `struct P { a: u8, b: i16 }`, gives `fitbad.lap:4:20: error: field 'a' of P: expected u8, found integer literal 300`; an element is `element 1: expected u8, found integer literal 300`. Fix: a value that fits, or the conversion on purpose: `P { a: 300 as u8, b: 1 }` stores 44 (`print_int(p.a as i64); println("");` prints `44`). The bytes of a string are taken as they are, also into an `[i8; N]` (`let li: [i8; 3] = "é";`). Test: `tests/errors/memfix_literal_fit.lap`.

A wider integer does not narrow by itself. `let wide = 300; let z: u8 = wide` is `expected u8, found i64; write 'wide as u8' for its low 8 bits` (0.45.40; before, it stopped at `i64`). The conversion is `let z: u8 = wide as u8`, which stores 44 (the low bits; a signed cast sign-extends). The same check applies to a field, an array element, a store through a pointer, a direct call argument, and `return`, and to the initializer of a global, which has the type the same local `let` gives it (0.45.51; before, only a cast alone was checked there): `let G: u8 = (5 as u16) + 1;` is `expected u8, found u16; write '((5 as u16) + 1) as u8' for its low 8 bits`, `let E: u32 = sizeof(S);` is `expected u32, found i64`, and an element of a global array says `element N:`. `as` binds tighter than `+`, `-`, `*`, `/`, `%`, `&`, `|`, `^`, and the shifts, so the whole right-hand side needs parentheses: `vga[i] = ((attr << 8) | c) as u16`. A narrower integer still promotes (`return` of a `u8` from `-> i64`, a `u8` passed to `putc(c: i64)`). The same width still matches, including a change of sign (`i64` and `u64`, `i8` and `u8`, `i32` and `u32`). A literal that fits is still implicit and stores no extra instruction. A narrow parameter is still truncated when it is received. A cast whose width is the destination memory slot is that store: the slot write does not add a second mask. A scalar local truncates through the cast, and the following store does not mask again.

A `u8`, `u16`, `u32`, `i8`, `i16`, or `i32` operator still truncates to that type after the instruction, so `let x: u8 = 200; let n: u8 = x + 100` stores 44 and `(x + 100) as u8` is 44. A wider destination, an argument, a `return` and a comparison are the exceptions below (0.42.5, 0.45.13); `x + 100 < 50` is an error since 0.45.13 (it was true). The width is the wider typed operand. The result is signed only when both operands are signed; if either is unsigned, the result is unsigned. A shift uses the left operand's type and does not widen to the count. An untyped integer literal adopts the other operand when it fits (`x + 100` with `x: u8`). A literal that does not fit stays 64-bit (`x + 300` is 500, not a wrap of 300). An operator (`+ - * / % << >> & | ^`) of two untyped literals is the untyped literal of its value, computed as every constant is (64 bits, wrapping; the function the `-O1` folder uses), at every level (0.45.16): `take16(0 - 3)` with `fn take16(v: i16)` passes -3, `let u: u8 = 200 + 50` stores 250, and `let x: u8 = 200 + 100` is `expected u8, found integer literal 300` at `-O0`, `-O1` and `-O2`. A division by zero is not folded and stays `i64`. Before 0.45.16 two literals stayed `i64` at `-O0` (`expected i16, found i64`, `expected u8, found i64`) and were the literal at `-O1` and `-O2`, which fold before the types are checked, so `-O0` refused what `-O2` took. Tests: `tests/lang/lit_arith_narrow.lap`, `tests/errors/memfix_lit_arith_over.lap`. In `bits 16`/`bits 32` the code of such an operation (and of `-` of one) is that number too since 0.45.46 (`mov eax, value`), or the error of a constant no 32-bit register holds (see the next section); before, `-O0` computed it in the 32-bit register with the signed instructions and `-O1`/`-O2` folded only `+ - * / %` of two numbers, so `0xFFFFFFFF / 2` was 0 at `-O0` and `0x80000000 >> 1` was `0xC0000000` at every level (finding 174). `i64` and `u64` operators are not truncated. In 64-bit code a narrow unsigned value is zero-extended, so `sar`, `idiv`, and a signed condition match the unsigned operation. In `bits 16` and `bits 32` a `u32` with bit 31 set does not: `>>` is `shr`, `/` and `%` are `div`, and `<` `>` `<=` `>=` use the unsigned condition. `u8` and `u16` stay on `sar`, `idiv`, and the signed condition because the high bits of `eax` are clear.

**Arithmetic into a wider destination (0.42.5).** When the destination of `let x: T = e`, an untyped `let x = e` (which is `i64`), or `x = e` is an integer of 16 bits or more, every `+ - * / % & | ^`, shift, and unary `-` or `~` inside `e` whose type is narrower than `T` is computed at `T` and is not cut to the operand's type. `let d: i64 = 0 - *(p as *u8)` is -1 for a byte of 1 (it was 255: the `sub` was followed by `movzx rax, al`). `let x: u8 = 200; let y: u8 = 100; let s: i64 = x + y` is 300, and `let w: u32 = a - b` with `u8` operands is a `u32` subtraction. A narrower destination is the old rule: `let n: u8 = x + y` is 44. A `*p` operand already holds the value of its pointee type, as any operand does (0.45.14, see Types), so `0 - *(p as *u8)` subtracts the byte. Only the arithmetic nodes are rewritten: a call, an index, a field, a cast and a comparison are operands. `bits 16` and `bits 32` do not use this rule (their `u32` uses `div`/`shr`, which depend on the operand type). The promotion never reports an error: a wider destination that used to cut the value now keeps the bits the program wrote. `let x = a - b` of two `i32` fields, for instance, is no longer sign-wrapped at 32 bits.

**The width of the arithmetic outside a store (0.45.13).** The rule above is the one rule; it now has three more places:

- A call argument: the destination is the parameter's type. That covers a function of the program, a method (`base.plus(x + one)`), a generic function's copy, `print_int` and the builtins whose parameter is a 64-bit integer or a raw register (`exit`, `outb`, `syscall`, ...). `show(buf[0] + buf[15])` with `fn show(x: i64)` and `u8` elements gets 510, and `wide16(x + one)` with `fn wide16(x: u16)` gets 256. An indirect call (through a local or a global) has no parameter types, so its arguments keep their operands' width.
- `return e`: the destination is the function's return type. `fn add8(a: u8, b: u8) -> i64 { return a + b; }` returns 510 for 255 and 255; `-> u16` returns the `u16` sum (300 for 200 and 100); `-> i32` with `i8` operands returns -129 for -128 and -1.
- A comparison (`==`, `!=`, `<`, `<=`, `>`, `>=`) has no destination. Each side that is arithmetic narrower than 64 bits is computed at 64 bits (as `i64`) when the other side is wider, or is an integer literal that does not fit the arithmetic's type: `buf[0] + buf[15] == 510` with `u8` elements is true, `a + b > 100000` with `u16` operands of 60000 is true, and `s + t > w` with `i8` operands and an `i64` `w` compares 128. When the other side is as narrow, or is a literal that fits the type, and the arithmetic has a `+`, `-`, `*`, `<<` or unary `-` (which can leave the type's range), either width could be meant, and that is an error that shows both ways to write it.

The rule covers every arithmetic node inside the value, as in a store: `f((a + b) * c)`, `return (a + b) >> 1` (255 for 255 and 255, `u8`) and `(a + b) / 2 < base` are computed at the destination's width, or at 64 bits. `&&`, `||` and `!` are not arithmetic: each comparison under them follows its own rule. `bits 16` and `bits 32` do not use it, as above. A cast to the narrow type is the way to ask for the wrapped value: `(x + one) as u8` is 0 for 255 and 1, also as an argument or in a comparison (`((x + one) as u8) == 0` is true), and `let w: i64 = (x + one) as u8;` stores 0. A cast of one operand to `i64` is the way to ask for the exact value in a comparison: `x as i64 + one == 256` is true. `width.lap` prints `510`, `510`, `1` and `0`, each on its line:

```copihue
fn add8(a: u8, b: u8) -> i64 {
    return a + b;
}

fn show(x: i64) {
    print_int(x);
    println("");
}

fn main() -> i64 {
    let buf: [u8; 16];
    buf[0] = 255;
    buf[15] = 255;
    show(buf[0] + buf[15]);              // an argument: 510
    show(add8(255, 255));                // a return value: 510
    if (buf[0] + buf[15] == 510) {       // 510 does not fit u8: compared at 64 bits
        show(1);
    }
    let x: u8 = 255;
    let one: u8 = 1;
    show((x + one) as u8);               // the wrapped value, asked for: 0
    return 0;
}
```

With 0.45.12 it printed `254`, `254`, nothing for the comparison (the sum was 254) and `0`. A comparison that could mean either width (`wrap.lap`, with `x: u8 = 255` and `one: u8 = 1`):

```copihue
    if (x + one == 0) {
```

```
wrap.lap:4:11: error: 'x + one' is computed as u8 in this comparison and can wrap around; write '((x + one) as u8)' to compare the wrapped value, or 'x as i64 + one' for the exact value
      4 |     if (x + one == 0) {
        |           ^
1 error, compilation failed
```

Fix: `((x + one) as u8) == 0` if the 8-bit wrap is meant (true here), or `x as i64 + one == 0` for the exact sum (false here). With 0.45.12 the comparison compiled and was true. The same with a signed type and with the arithmetic inside another operator (`signed.lap`, `s: i8 = 127`, `t: i8 = 1`, `a`, `b`, `c` of type `u8`):

```
signed.lap:7:11: error: 's + t' is computed as i8 in this comparison and can wrap around; write '((s + t) as i8)' to compare the wrapped value, or 's as i64 + t' for the exact value
      7 |     if (s + t < 0) {
        |           ^
signed.lap:10:17: error: '(a + b) / 2' is computed as u8 in this comparison and can wrap around; write '(((a + b) / 2) as u8)' to compare the wrapped value, or '(a as i64 + b) / 2' for the exact value
     10 |     if ((a + b) / 2 < c) {
        |                 ^
2 errors, compilation failed
```

The literal is decided by whether it fits the arithmetic's type, never by the values of the variables: `4000000000` fits `u32` (whose largest value is 4294967295), so `a + b > 4000000000` with `u32` operands is that error too, and `a + b > 5000000000` is computed at 64 bits. The parentheses around the cast are part of the fix: `(x + one) as u8 < 50` reads `u8<50>` as a type. The caret is on the operator of the arithmetic. The message comes in every mode and no output file is written. It quotes the expression as the source writes it at every level: at `-O1` and `-O2` the parser folds `(2 + 3)` into `5`, and before 0.45.19 `if (x + (2 + 3) == 255)` with `x: u8` said `'x + 5' is computed as u8 ...` there and `'x + (2 + 3)' ...` at `-O0`; now both say

```
width_cmp_folded.lap:7:11: error: 'x + (2 + 3)' is computed as u8 in this comparison and can wrap around; write '((x + (2 + 3)) as u8)' to compare the wrapped value, or 'x as i64 + (2 + 3)' for the exact value
```

(the verdict was always the same; `tests/errors/width_cmp_folded.lap`, built at `-O2`).

What changes for an existing program: an argument, a `return` or a comparison whose arithmetic passed the width of its operands used to give the wrapped value and now gives the exact one (`print_int(x + 100)` with `x: u8 = 200` printed 44 and prints 300; `print_int(~uz)` with `uz: u8 = 0` printed 255 and prints -1, as `let w: i64 = ~uz` already did); a comparison of narrow arithmetic with a side as narrow is an error. `tests/lang/narrow_arith.lap` and `tests/lang/widen_arith.lap` print the wrapped values with `as` since 0.45.13. Tests: `tests/lang/width_call.lap` (output written by hand and **not run** on the Mac that wrote it; the CI runs it), `tests/errors/memfix_width_cmp_*.lap` (in every mode by `tests/memfix/run.sh`) and `tests/memfix/kernel_width.lap`, which QEMU runs at `-O0` and `-O2`, with and without `--checked`.

An element of an array (local, global, a pointer, a pointer field, a slice) of a signed type of 8, 16 or 32 bits is read sign-extended since 0.45.13, as a narrow signed load is said to be under Types: `let h: [i16; 2] = [-1, 2]; print_int(h[0])` prints -1 and `let s: i64 = h[0] + h[1]` is 1 (0.45.12 read the element zero-extended: 65535 and 65537; the cut of a narrow sum to its type hid it elsewhere). An array field of a struct was already read with its sign. `tests/memfix/kernel_signed_load.lap` (QEMU) checks each kind of element, and `tests/lang/signed_elem.lap` prints them (output written by hand, not run on the Mac that wrote it).

Scalar locals and globals still occupy 8-byte slots when they live in memory. Struct fields occupy their real width. Hosted `-O2` may keep a scalar local in `r12`–`r15`, or in `r10`/`r11` when no call is in its live range; the mask or sign-extend is applied before the value is written to that register or to the slot, and again after a narrow operator. That truncation uses the destination register's own low half, including a call argument in `rdi`, `rsi`, `rdx`, `rcx`, `r8`, or `r9` (`movsxd rdi, edi`, not `eax`). A struct field, a store through a pointer, and an array element write only the real width. A load of a `u8`/`u16`/`u32` field zero-extends. A load of an `i8`/`i16`/`i32` field sign-extends.

A store by name writes the whole slot with the value's extension. A store through the address of a scalar (`*p = v` with `p = &x`, a callee that writes through the pointer, an atomic) writes only its width, so since 0.45.37 a `u8`, `i8`, `u16`, `i16`, `u32` or `i32` local, parameter or global whose address is taken (`&x` in its function, `&g` anywhere in the program) is read at its width with its sign: `movsx rax, byte [rbp-8]`, not `mov rax, [rbp-8]`, and never as an 8-byte operand of another instruction; in `bits 16`/`bits 32` likewise (`movsx eax, byte [g]`). Before, the read took the whole slot and kept its old high bytes, with no message (finding 128). `slotok.lap` prints `-2` and `5`, each on its line (0.45.36: `254` and `5`):

```copihue
fn set(p: *i8, v: i8) -> i64 {
    *p = v;
    return 0;
}

fn main() -> i64 {
    let x: i8 = 1;
    let p: *i8 = &x;
    *p = -2;
    print_int(x);
    println("");
    set(&x, 5);
    print_int(x);
    println("");
    return 0;
}
```

No program is refused by this rule. A name whose address is never taken is still read whole. An `asm` that writes part of a slot by its name is not seen: take the address, or write all 8 bytes. Tests: `tests/lang/slot_addr_width.lap`, `tests/memfix/kernel_slot_width.lap` (QEMU, also `bits 32`).

Not checked: indirect calls, comparisons as a type error, bitwise mixes of pointers, and `mut` used as a permission (a struct return type is checked since 0.45.0, see Returning a struct; an array return type is an error since 0.45.10, see Arrays of arrays). A struct is a value only as a call argument (0.45.2, see Passing a struct), a struct destination (0.45.4, see Struct values), a `return` of its own type (0.45.0), `&p`, `p.f` and a field of a literal; anywhere a number goes it is an error since 0.45.17, and so is `==` between two structs (see A struct is not a number; before, both used the struct's address). A struct literal or a call that returns a struct given to a `let` or a variable that is not that struct is an error since 0.45.6 (see Struct values). An untyped `let x = e` infers `i64` from an integer, including a narrow load, the pointer type from a pointer, and an address from `malloc`. It does not infer a struct onto that slot, except from a call that returns one (`let p = make()`) or a literal (`let p = Point { ... }`); any other struct value (`*pp`, a name, an element, a field) is `'u' needs a type: the value is a struct Point; write 'let u: Point = *pp;'` (0.45.5, see Struct values). An omitted parameter type and an omitted `->` are `i64`. That default is not inferred from a use: indexing an untyped parameter does not make it `*i64`. An expression the compiler cannot type is accepted.

### A struct is not a number (0.45.17)

A struct (a local, a parameter, a global, a field, an element, `*q`, a call that returns one, a literal) used where a number goes is an error: an operand (`p + 1`, `!p`, `-p`, `p && x`), a condition (`if (p)`, `while (p)`), a cast (`p as i64`), an integer or pointer destination (`let x: i64 = p`, `let q: *P = p`, `x = p`, `h.k = p`, an element of an integer array literal), an integer parameter (`take(p)` with `take(v: i64)`) and a built-in (`print_int(p)`). `==`, `!=`, `<` and the other comparisons between two structs are an error too, also with a `str` field. One function decides it, from the same test of "this value is a `P`" as a copy and an argument; the places where a struct is a value keep their own checks and messages (Passing a struct, Struct values, Returning a struct). What stays allowed (`sscalar_ok.lap`) prints `1`, `0` and `3`, each on its line:

```
struct P { x: i64, y: i64 }

fn same(a: P, b: P) -> i64 {
    return a.x == b.x && a.y == b.y;
}

fn main() -> i64 {
    let a: P = P { x: 1, y: 2 };
    let b: P = a;
    print_int(same(a, b));       // 1
    println("");
    print_int(&a == &b);         // 0: two locals, two addresses
    println("");
    let n: i64 = a.x + a.y;
    print_int(n);                // 3
    println("");
    return 0;
}
```

What is refused (`sscalar.lap`, with `let a: P = P { x: 1, y: 2 }; let b: P = a;` above):

```
sscalar.lap:6:18: error: 'a' is a struct P, not a number; write a field (a.x), &a for its address, or compare field by field
      6 |     let n: i64 = a;
        |                  ^
sscalar.lap:7:11: error: cannot compare structs with '=='; compare the fields (a.x == b.x && ...), or use a comparison function
      7 |     if (a == b) { return 1; }
        |           ^
2 errors, compilation failed
```

`*q` is spelled `q.x` and `q` in the message. A call has no address, so since 0.45.29 its message offers a local instead (with `fn mk(a: i64) -> P`, `let n: i64 = mk(3) + 1;` is `'mk(3)' is a struct P, not a number; write a field (mk(3).x), or keep it in a local (let t: P = mk(3);) to take &t or compare field by field`; 0.45.28 offered `&mk(...) for its address`). Before 0.45.17 both compiled: `n` held the address of `a` (a global struct gave its first 8 bytes), and `a == b` compared the two addresses, so two locals were never equal whatever their fields held (rule R2 of [DESIGN_SECURITY.md](DESIGN_SECURITY.md)). Fix: a field, `&a` where the address is meant, or a function that compares the fields (`same` above). `&a == &b` compares addresses on purpose. A destination struct given `a + b` keeps its own message (`... with a + b on struct P; a struct has no '+'; ...`). A use of `u` after a refused `let u = s` (no type) does not report again. Measured with 0.45.16: 27 of 29 forms compiled (`return p` from a function of another type was already an error). No program of this repository used a struct as a number. Tests: `tests/errors/memfix_struct_scalar.lap`, `memfix_struct_eq.lap`, `tests/lang/struct_value_ok.lap`, and `tests/memfix/kernel_value_rules.lap` under QEMU.

**The argument of a call through a function pointer (0.45.27).** Such a call has no parameter types, and 0.45.26 passed a struct there as its address, a number, with no message (`let f = &take; f(p);` was `lea rax, [rbp-16]`): the place R2 left open. It is now the error above. With `struct P { x: i64, y: i64 }` and `fn take(n: i64) -> i64 { return n; }`, this prints `7`:

```
fn main() -> i64 {
    let f = &take;
    let p: P = P { x: 3, y: 4 };
    print_int(f(p.x) + f(p.y));  // 7
    println("");
    return 0;
}
```

and `print_int(f(p));` is `sind.lap:10:17: error: 'p' is a struct P, not a number; write a field (p.x), &p for its address, or compare field by field`. Fix: a field, or `&p` when the function reads the struct through a pointer. A local, a global, a field, `*q`, a call that returns one and an element are refused alike (6 forms; 0.45.26 compiled them all); an `ms64 fn` pointer keeps its own message (`an ms64 call takes integers and pointers; argument 1 is a struct, a slice, or an enum`). No program of this repository did it. Test: `tests/errors/memfix_struct_indirect_arg.lap`.

### A discarded enum (0.45.17, 0.45.25, 0.45.26, 0.45.29, 0.45.30, 0.45.31, 0.45.32, 0.45.33, 0.45.34)

A call whose result is an enum cannot be a statement on its own (rule R3 of [DESIGN_SECURITY.md](DESIGN_SECURITY.md)): an enum returned is a decision, and the error it may carry would be lost. Since 0.45.17 this held for an enum with the variants `Ok(T)` and `Err(E)` (one field each: the shape `?` takes, whatever the enum is called); since 0.45.25 it holds for every enum, with or without fields, generic or not, returned by a function, a generic function or a method (option (b) of R3). `let _ = f(...);` drops it on purpose. `let _ = e;` with no type evaluates `e` and declares no name: it can be repeated in a block, and `_` is not a variable after it (before 0.45.17 `let _` was a local named `_`, and a second one was `redeclaration of '_' in the same block`). A call there is generated as the call on its own. `rdisc_ok.lap` prints `20`:

```
enum Result<T, E> { Ok(T), Err(E) }

fn check(n: i64) -> Result<i64, i64> {
    if (n > 3) { return Result<i64, i64>::Err(n); }
    return Result<i64, i64>::Ok(n * 10);
}

fn main() -> i64 {
    let _ = check(5);
    let _ = check(1);
    let r = check(2);
    let v = match r { Ok(a) => a, Err(e) => 0 - e };
    print_int(v);                // 20
    println("");
    return 0;
}
```

`check(5);` alone (`rdisc.lap`):

```
rdisc.lap:9:5: error: the result of 'check' is discarded; match it, use '?', or write 'let _ = check(5);' to drop it on purpose
      9 |     check(5);
        |     ^
1 error, compilation failed
```

Before 0.45.17 it compiled. Fix: `match`, `?`, or `let _ = check(5);`. Another enum (0.45.25): `edrop_ok.lap` prints `40`:

```
enum Look { Hit(i64), Miss }

fn look(n: i64) -> Look {
    if (n > 3) { return Look::Hit(n * 10); }
    return Look::Miss;
}

fn main() -> i64 {
    let _ = look(5);
    let r = look(4);
    let v = match r { Hit(x) => x, Miss => 0 };
    print_int(v);                // 40
    println("");
    return 0;
}
```

With `look(5);` alone (`edrop.lap`):

```
edrop.lap:9:5: error: the result of 'look' is discarded; match it, or write 'let _ = look(5);' to drop it on purpose
      9 |     look(5);
        |     ^
1 error, compilation failed
```

0.45.24 compiled it, and also `find(5);` with `-> Option<i64>`, `wrap(5);` of a generic `-> Option<T>`, `k.get();` of a method, `(look(5));`, and each inside an `if`, a `while` or a `for` (9 forms measured). Fix: `match` it, or `let _ = look(5);`. `?` is offered only for the `Ok`/`Err` shape. A method or a generic is named as the source writes it (`'get'`, `write 'let _ = k.get();'`); 0.45.24 named their symbols (`chk$Chk$i64`, `gen<i64>`), also for a `Result`. Not under this rule: a call through a function pointer, which does not know what it calls (and since 0.45.25 cannot reach a function that returns an enum: see Function pointers). No program of this repository discarded an enum. Tests: `tests/errors/memfix_result_discard.lap`, `tests/errors/memfix_enum_discard.lap`, `tests/lang/let_discard.lap`, `tests/lang/enum_drop_ok.lap`, and `tests/memfix/kernel_value_rules.lap` under QEMU.

**A `let` that keeps the enum and never reads it (0.45.26).** `let r = look(5);` with `r` never read in the function is the same error: the decision is dropped as surely as by `look(5);`. Any read of `r` keeps it (a `match`, an argument, a copy, a field); writing it again (`r = look(1);`) is not a read. A read of another local with the same name counts, so a local that is read is never refused. The result of a method is an enum local too: with 0.45.25 `let m = k.get();` of a method that returns an enum made `m` the address of a temporary, and `match m` compared that address with the tags, so no arm matched and the program stopped at `ud2` (hallazgo 107; a method that returns a struct, `let p = k.mk();`, was an error, and now is that struct). `eunread_ok.lap` prints `90`:

```
enum Look { Hit(i64), Miss }

fn look(n: i64) -> Look {
    if (n > 3) { return Look::Hit(n * 10); }
    return Look::Miss;
}

trait Get { fn get(a: Self) -> Look }
impl Get for i64 { fn get(a: Self) -> Look { return look(a); } }

fn main() -> i64 {
    let r = look(5);
    let k: i64 = 4;
    let m = k.get();
    let v = match r { Hit(x) => x, Miss => 0 };
    let w = match m { Hit(x) => x, Miss => 0 };
    print_int(v + w);            // 90
    println("");
    return 0;
}
```

With `let r = look(5);` and `r` never read (`eunread.lap`):

```
eunread.lap:9:9: error: the result of 'look' is kept in 'r', which is never read; match it, or write 'let _ = look(5);' to drop it on purpose
      9 |     let r = look(5);
        |         ^
1 error, compilation failed
```

0.45.25 compiled it, and also with a type (`let r: Look = ...`), an `Ok`/`Err` enum (the message adds `use '?'`), a generic, a method (`write 'let _ = k.get();'`), a local only written again, and one inside a block (7 forms measured). Fix: `match` it, or `let _ = look(5);`. No program of this repository changes. Tests: `tests/errors/memfix_enum_unread.lap`, `tests/lang/enum_let_read.lap`, and `tests/memfix/kernel_enum_method.lap` under QEMU.

**By value, not by name (0.45.29).** The rule above looked for the name anywhere in the function. Now each place that keeps the enum a call returns, `let r = f();`, `r = f();` and a field of a struct local, `h.e = f();`, must be read on some path before it is written again, hidden by another `let` of its name, or out of scope (`kept_value_read`: a liveness walk, backward, over blocks, `if`, `while` and `for` to a fixed point, `match`, `break`, `continue` and `return`). The value of a store in a loop that the next turn reads counts as read; so does one that a single branch reads. When the walk cannot tell, the value counts as read: a function with a `label` or a `jmp`, one that takes the address of the place (`&r`, `&h`, `&h.x`), a store through a pointer, and a store inside a match arm of an expression (until 0.45.29 also a store into an element or into a field of a field, `h.s.e`; followed since 0.45.30, below). A global is never checked (another function may read it). With `let r = look(1); r = look(5);` and `r` read after:

```
dead.lap:12:9: error: the result of 'look' is kept in 'r', which is not read before it is written again or out of scope; match it, or write 'let _ = look(1);' to drop it on purpose
```

(since 0.45.31 `hidden by another 'let r'` is said only when the function declares `r` again; 0.45.29 and 0.45.30 said it always), and with `h.e = look(5);` and `h.e` never read, `the result of 'look' is kept in 'h.e', which is never read; ...` (the README has the program, `dead.lap`). A store `r = f();` is pointed at `r`. 0.45.28 compiled 16 such forms (the last store of a function, of a loop or of a parameter; the first of `let r = f(); r = g();`, also typed, generic, in a method, of `k.get()`; a `let r` hidden by an inner one; one replaced in every branch; one lost to a `return`; one hidden by a match arm that binds `r`; a field never read or written again first). Fix: read the value before it is replaced, or `let _ = f(...);`. `tests/lang/enum_let_read.lap` did `let t = look(9); t = look(1);` and now reads the first value. Tests: `tests/errors/memfix_enum_dead_store.lap`, `tests/lang/enum_store_read.lap` (a store in one branch, the next turn of a loop, after `break` and `continue`, a hidden `let` read after its block, a field read with another written between, a copy, a match arm that binds the name, a for-in loop).

**A field of a field, an element (0.45.30).** The place may be any field down a chain of fields and elements that are in the frame: `h.s.e = f();`, `a[i].e = f();` with `a` a local array of structs, `h.xs[i].e = f();` with `xs` an array field, `a[i].s.e = f();`. The same walk decides. A read of the chain, of what holds it (`h.s`, `h`, `a[i]`, `a` passed or copied) or of something inside it reads it; another field (`h.s.k`), or another element written with another number (`a[1].e` for `a[0].e`), does not. Two indexes that are not two different numbers (`a[i]` and `a[j]`, `a[i]` and `a[1]`) may be the same element, so the read counts. A store writes the place again only when it surely does: the same field, or a struct that holds it (`h.s = t;`, `h = g;`), with each index the same number; `a[i].e = f(); i = 2; a[i].e = g();` writes two places. A chain through a pointer (`h.p.e` with `p: *S`, `p[i].e`), a slice, a vec, a call or a global is not checked. With `struct S { k: i64, e: Look }` and `struct H { x: i64, s: S }`:

```
fn main() -> i64 {
    let h: H;
    h.s.e = look(5);
    h.s.e = look(1);
    let a: [S; 2];
    a[0].k = 1;
    a[0].e = look(5);
    return use_look(h.s.e) + a[0].k;
}
```

is

```
partdead.lap:14:5: error: the result of 'look' is kept in 'h.s.e', which is not read before it is written again or out of scope; match it, or write 'let _ = look(5);' to drop it on purpose
partdead.lap:18:5: error: the result of 'look' is kept in 'a[0].e', which is never read; match it, or write 'let _ = look(5);' to drop it on purpose
```

(the text of 0.45.31; 0.45.30 said `written again, hidden by another 'let h' or out of scope`). 0.45.29 compiled it. Fix: read the value (`match h.s.e`, `use_look(a[0].e)`) or drop it on purpose with `let _ = look(5);`. Measured with 0.45.29: 11 forms compiled (a field of a field never read, written again, overwritten by the struct that holds it, lost to a `return`, read only next to it; an element never read, written again, read only at another number, stored in a loop and never read; an element of an array field; a field of a field of an element); 18 safe forms compile with both. No program of this repository changes. Tests: `tests/errors/memfix_enum_part_store.lap` (10 forms), `tests/lang/enum_part_read.lap` (a field of a field read, matched, copied, read as part of the struct passed whole, stored in one branch; `a[i].e` read as `a[j].e`, written twice with `i` changed between, filled and read by loops, read in the next turn, read as the index of a store; an element of an array field).

**Through a local pointer to a struct local (0.45.31).** A store through a pointer counted as read. Now, with `let p: *H = &h;`, `p.e = f();` and `p.s.e = f();` are stores into `h.e` and `h.s.e`, and the same walk decides: a chain from `p` is one from `h` (it reads the place or writes it again as the same chain from `h` would), and the `let p = &h;` only takes the address. `kept_origin` and `kept_aliases` (`kept_alias` until 0.45.31) follow `p` only where nothing else can reach `h` through it: `p` and `h` are each declared once in the function (as a `let`, a parameter or a match binding), `p` is `&h` itself (not a cast), `p` is never assigned again, and every other use of `p` starts a chain of fields (not `p` alone, `*p`, `p->e`, `p[i]`, `p + k`, a call or a method on it). Any other `&h`, `&p` or `&p.e` makes the walk give up, and the value counts as read. With `struct H { x: i64, e: Look }`:

```
fn main() -> i64 {
    let h: H;
    h.x = 1;
    let p: *H = &h;
    p.e = look(5);
    p.e = look(1);
    return use_look(h.e) + h.x;
}
```

is

```
viadead.lap:15:5: error: the result of 'look' is kept in 'p.e' (that is h.e: 'p' points to 'h'), which is not read before it is written again or out of scope; match it, or write 'let _ = look(5);' to drop it on purpose
```

(The text of 0.45.32, which says where the store went: `(that is h.e: 'p' points to 'h')`; 0.45.31 said `kept in 'p.e', which is not read ...`.) 0.45.30 compiled it. Fix: read the value before it is replaced (`use_look(p.e)`), or drop it on purpose with `let _ = look(5);`. With `use_look(h.e)` or `use_look(p.e)` between the two stores, it compiles (`via.lap` in the README prints both values). Measured with 26 probes: 0.45.30 compiled 9 values no path reads (never read, read only in another field or in another field through `p`, written again through `p` or directly, lost to a `return`, the last of a loop, `p.s.e`, `h` a parameter); 0.45.31 refuses the 9 and compiles the 17 others. No program of this repository changes. Tests: `tests/errors/memfix_enum_via_pointer.lap` (7 forms), `tests/lang/enum_via_pointer.lap` (read through `h`, through `p`, as the whole struct, as a field of a field, through a copy of `p` made before, by a function that gets `p`, in a loop, with the `let p` in the loop, with `h` a parameter, with an inner `let h`).

**Through a copied pointer, and through a pointer parameter (0.45.32).** Two more stores through a pointer are followed; in 0.45.32 any other still counted as read (a chain through a pointer field, a slice, a call or a global, and a pointer whose origin is none of these; followed since 0.45.33, below).

- A copy of a pointer that stands for a struct local: `let q = p;` (with or without a type, and a copy of a copy) stands for `h` too. `kept_origin` follows the copies back to `let p = &h;`, and `kept_aliases` gathers every pointer of the function that stands for `h`; each must be declared once, never assigned and used only to start a chain of fields (its `let q = p;` aside), or none is followed. A store that names `h` (`h.e = f();`) is then also read through `p.e` and `q.e`.
- A pointer parameter that the function never assigns (`fn set(p: *H)`), and its copies: `p.e = f();` stores into the caller's struct. The caller may read it after the return, so the value is live at the end and at every `return`, and it is an error only when it is written again before anything can read it. Between the two stores, any call, `*x`, a field or an element of anything but the place itself (a struct local too: the check does not tell them apart), a chain of more than one step from `p` (`p.next.e` may be `p.e`), and a name the function does not declare (a global) count as a read; a store through another pointer, an integer local and another field of `p` do not. Since 0.45.33 neither does a field next to the place in a struct held in line (`p.s.k` for `p.s.e`), and in a program with another thread, an interrupt function or a `naked` function whose address is taken the place counts as read (below).

The message says where the store went: `kept in 'q.e' (that is h.e: 'q' points to 'h')`, and for the caller's struct `kept in 'p.e' (in the caller's struct: 'p' is a parameter), which is not read before it is written again` (or `'q' comes from the parameter 'p'`), without `out of scope`. With `struct H { x: i64, e: Look }`, `look` and `use_look` as above:

```
fn set(p: *H) {
    p.e = look(5);
    p.e = Look::Near;
}

fn main() -> i64 {
    let h: H;
    h.x = 1;
    let p: *H = &h;
    let q: *H = p;
    q.e = look(5);
    q.e = look(1);
    return use_look(h.e) + h.x;
}
```

is

```
chaindead.lap:12:5: error: the result of 'look' is kept in 'p.e' (in the caller's struct: 'p' is a parameter), which is not read before it is written again; match it, or write 'let _ = look(5);' to drop it on purpose
chaindead.lap:21:5: error: the result of 'look' is kept in 'q.e' (that is h.e: 'q' points to 'h'), which is not read before it is written again or out of scope; match it, or write 'let _ = look(5);' to drop it on purpose
```

0.45.31 compiled it. Fix: read the value before it is replaced, store only the last one, or drop it on purpose with `let _ = look(5);`. With `fn set(p: *H) { p.e = look(5); }` alone, and `q.e = look(1); show(use_look(h.e));`, it compiles (`chain.lap` in the README). Measured with 44 probes: 0.45.31 compiled all, 15 of them values no path reads; 0.45.32 refuses the 15 and compiles the 29 others (among them a read through `p`, `h` or a third pointer, a copy passed to a function, `*q`, a copy assigned again, a loop, a `let q` in two blocks, and for a parameter: the end of the function, an early `return`, a call, a global, another pointer parameter, `p.next.e`, a struct read from a global, `&p` taken, `return p`). No program of this repository changes. Tests: `tests/errors/memfix_enum_via_copy.lap` (14 forms), `tests/lang/enum_via_copy.lap`.

**Outside the frame (0.45.33).** The rule of the pointer parameter holds for every place outside the frame that nothing else can reach unseen (`kept_outside`): live at every `return` and at the end, an error only when written again before anything can read it, with the same reads between the two stores (a call, `*x`, a global, a field or an element of anything but the place's chain, a chain through another pointer such as `h.q.e` for `h.p.e`). A chain from the same root that ends in another field or element next to the place, or next to a struct that holds it, is another slot and does not read it (`h.p.k`, `h.x`, `xs[0].k`, `gs.f`). The places, with at most one pointer or slice on the way:

- through a pointer or a slice held in a struct or an array of this frame declared once: `h.p.e` with `let h: H;` or a struct parameter `h: H`;
- through a slice parameter, or a local pointer or slice of another origin that is never assigned, and its copies: `xs[0].e` with `xs: []S`, `p.e` with `let p = h.p;`, `let p = &gs;`, `let p = gp;`, `let p: *S = malloc(24);`;
- in a global, with no pointer on the way: `gs.e`, `gh.s.e`, `ga[0].e`, and a global enum itself, `gl = look(5);`.

Putting the pointer again between the two stores (`h.p = q;`, `h = h2;`) keeps the first value where it was, so it counts as read (`kept_retargets`). Not followed (the value counts as read): two pointers on the way (`p.next.e`), an index that is not a number nor the same name kept between the two stores (below), a chain through a call (never written again for sure), a place whose address the function takes (`&gs`), a function that may point into its own frame (`&` of one of its names or of a literal, a local array, an `asm`; but for a parameter, whose memory is the caller's), and any place in a program with another thread, an interrupt function or a `naked` function whose address it takes (`runs_beside`; also the pointer parameter of 0.45.32). The message says where the value is: `kept in 'h.p.e' (in the memory 'h.p' points to, which outlives the function)`, `kept in 'gs.e' (in the global 'gs', which outlives the function)`, `kept in 'gl' (a global, which outlives the function)`, each with `which is not read before it is written again`. With `struct S { k: i64, e: Look }`, `struct H { x: i64, p: *S }`, `let gs: S;`, `look` and `use_look` as above:

```
fn set(h: H) {
    h.p.e = look(5);
    h.p.e = Look::Near;
}

fn reset() {
    gs.e = look(5);
    gs.k = 3;
    gs.e = Look::Near;
}

fn main() -> i64 {
    let h: H;
    h.p = &gs;
    set(h);
    reset();
    return use_look(gs.e);
}
```

is

```
outsidedead.lap:15:5: error: the result of 'look' is kept in 'h.p.e' (in the memory 'h.p' points to, which outlives the function), which is not read before it is written again; match it, or write 'let _ = look(5);' to drop it on purpose
outsidedead.lap:20:5: error: the result of 'look' is kept in 'gs.e' (in the global 'gs', which outlives the function), which is not read before it is written again; match it, or write 'let _ = look(5);' to drop it on purpose
```

0.45.32 compiled it. Fix: read the value before it is replaced, store only the last one, or drop it on purpose with `let _ = look(5);`. With `set` storing once, and `gs.e = look(1); let c: S = gs; gs.e = Look::Far;` in `main`, it compiles and prints `2` and `1` (`outside.lap` in the README). Measured with 55 probes: 0.45.32 compiled all, 17 of them values no path reads; 0.45.33 refuses the 17 and compiles the 38 others. No program of this repository changes. Tests: `tests/errors/memfix_enum_outside.lap` (12 forms), `tests/lang/enum_outside_read.lap` (24 forms that may read the value, each printed).

**The same variable index, and `*p = t` (0.45.34).** Two indexes were the same element for sure only as the same number. Now the same name is too (`same_index`), when it keeps its value between the two stores (`index_kept`): the function declares it once, no global has that name, its address is never taken, and the second store is a later statement of the block of the first with no statement in between that assigns the name or has a `break` or a `continue` (either may go round a loop and come back with another value). It holds in the frame (`a[i].e`), through a slice (`xs[i].e`) and in a global (`ga[i].e`), also in a loop body. A store of the whole struct a pointer on the way points to writes the place (`kept_pointee_store`): `*p = t` (and `p[0] = t`) for `p.e` and `p.s.e`, `*h.p = t` for `h.p.e`; the pointer itself is not read by that store. Still counted as read: an index assigned in between, through a pointer to it, or by the step of a loop a `continue` or `break` reaches; a global or an expression as the index; a second store under an `if`; `*h.q = t` through another pointer, `*p = f(p)`, `h.p = ...` before `*h.p = t`, `p[1] = t`, and `xs[0] = t` for `xs[1].e`. The message is the one above (`kept in 'xs[i].e' (in the memory 'xs' points to, which outlives the function)`; `kept in 'p.e' (in the caller's struct: 'p' is a parameter)`); the README has `indexok.lap`, which prints `2` and `1`, and `indexdead.lap`, whose `set` stores `xs[i].e = look(5); xs[i].k = i; xs[i].e = Look::Near;` and whose `fill(p: *S, t: S)` stores `p.e = look(5); *p = t;`:

```
indexdead.lap:12:5: error: the result of 'look' is kept in 'xs[i].e' (in the memory 'xs' points to, which outlives the function), which is not read before it is written again; match it, or write 'let _ = look(5);' to drop it on purpose
indexdead.lap:19:5: error: the result of 'look' is kept in 'p.e' (in the caller's struct: 'p' is a parameter), which is not read before it is written again; match it, or write 'let _ = look(5);' to drop it on purpose
```

Fix: read the value before it is replaced, store only the last one, or drop it on purpose with `let _ = look(5);`. Measured with 27 probes: 0.45.33 compiled all, 11 of them values no path reads; 0.45.34 refuses the 11 and compiles the 16 others. No program of this repository changes. Tests: `tests/errors/memfix_enum_kept_index.lap` (11 forms), `tests/lang/enum_kept_index.lap` (13 forms that compile, each printed).

## Built-ins (hosted mode)

| Built-in | Meaning |
|---|---|
| `print(s)`, `println(s)` | write a string literal or a NUL-terminated buffer to stdout (`println` adds `\n`). A `str` or `[]u8` is `write(1, s.ptr, s.len)`, with no `__strlen` and no libc |
| `print_int(n)` | write a signed decimal integer |
| `strlen(s)`, `strcmp(a, b)`, `strcpy(dst, src)` | C-style string helpers |
| `malloc(n)`, `free(p)` | memory from `mmap`/`munmap`, with an 8-byte header that holds `n`. `malloc` gives -1 when `mmap` fails (since 0.45.32 any error: the raw call returns `-errno`, and 0.45.31 wrote the header to that address and died; `malloc` of 2^62 bytes gives -1, `tests/lang/malloc_fail.lap`); test the result before using it. `free` of a null pointer returns 0 |
| `open(path, flags[, mode])`, `read(fd, buf, n)`, `write(fd, buf, n)`, `close(fd)` | Linux syscalls; default mode is `0644` |
| `syscall6(nr, a1, ..., a6)` | any Linux syscall (the same builtin as `syscall`, also in `--freestanding`) |
| `let (a, b) = syscall2(nr, a1, ..., a6)` | the same, with `rax` in `a` and `rdx` in `b` (0.45.24; see Loose instructions) |
| `vec_push(v, x)` | append one element to a local `vec` and return the new length. See Vectors and owning pointers |
| `exit(code)` | terminate the process |
| `thread_spawn(fn, stack_top, tid)` | Linux `clone` (syscall 56). See Hosted threads |
| `thread_join(tid)` | wait until the kernel stores 0 in that word |
| `sched_setaffinity(cpu)` | syscall 203 for the current thread. `cpu >= 1024` returns -1 |
| `cpu_pause()` | `pause`, returns 0. Also available in freestanding code |

### Built-in names (0.45.17)

A call by the name of a built-in function (the hosted ones above, those of freestanding code such as `inb`, `outb`, `cpuid`, `lidt`, `push`, the atomics, `sizeof` and `offsetof`; 103 names, in one list of the compiler) is always the built-in's, so a function of the program, also of a module, cannot be named like one; a variable can, and so can a method of an `impl` (it is called by its own symbol). `bname_ok.lap` prints `42`:

```
fn read_i64(p: *i64) -> i64 {
    return *p + 1;
}

fn main() -> i64 {
    let x: i64 = 41;
    print_int(read_i64(&x));
    println("");
    return 0;
}
```

The same function named `read` (`bname.lap`):

```
bname.lap:1:4: error: 'read' is a built-in function, and a call to 'read' is always the built-in one; rename yours, e.g. 'read_i64'
      1 | fn read(p: *i64) -> i64 {
        |    ^
1 error, compilation failed
```

The suggested name adds the return type, or `_fn` when the return type is not one word or is not written: `fn free(p: *i64) { ... }` suggests `'free_fn'` (before 0.45.19, `'free_i64'`, because a missing `->` is `i64`). Before 0.45.17 it compiled and `print_int(read(&x))` had no `call read`: the built-in `read` took the call and with one argument emitted nothing, so `print_int` printed what was left in `rax`. 21 built-ins did that with no message (`read`, `write`, `open`, `free`, `strcmp`, `strcpy`, `syscall`, `syscall6`, `push`, `cpuid`, `cpuid_edx`, `lidt`, `lgdt`, `invlpg`, `rdrand`, `rdseed`, `save_context`, `restore_context`, `thread_join`, `__slice_eq`, `__slice_ne`); the other 82 gave an error about the built-in's arguments. No program of this repository declared such a function. Tests: `tests/errors/memfix_builtin_name.lap`, `memfix_builtin_name_module.lap`.

## Freestanding mode

`copihue --freestanding -o out.asm file.lap` emits NASM with no `_start`, no runtime helpers, and no syscalls.
Your own entry code `%include`s the result and calls Copihue functions using the convention above.
The assembly starts with `default abs` (0.45.31): nasm assembles that way by default, and nasm 3.02 warns `implicit DEFAULT ABS is deprecated` on every absolute address when it is left implicit. The objects are the same bytes: every program of `tests/`, `examples/` and `bench/` built with `--freestanding`, `--freestanding -O2` and `--freestanding --checked` gives the same `nasm -f elf64` object with 0.45.30 and 0.45.31 (531 objects; the other 3 builds are `tests/native/asm_nasm_error.lap`, refused by nasm on purpose), and those warnings go from 249 to 0. What can change: an assembly that `%include`s it after a `default rel` of its own got the included code assembled RIP-relative until 0.45.30, and now gets it, and its own lines after the `%include`, with `default abs`; write `default rel` again after the `%include` if the rest needs it (no program or script of this repository includes it after a `default rel`). Tests: the 36 assembly goldens of `tests/expected/freestanding`.
The code uses `rax`, `rbx`, `rcx`, `rdx`, `rsi`, `rdi` and `r8`–`r11` freely, so do not assume `rbx` is preserved.
Hosted built-ins are a compile error. These built-ins are available:

| Built-in | Instruction |
|---|---|
| `inb(port)`, `inw(port)`, `inl(port)` | `in al/ax/eax, dx` (zero-extended). In `bits 16` / `bits 32` the value of `inl` is a `u32` (0.45.45, below) |
| `outb(port, v)`, `outw(port, v)`, `outl(port, v)` | `out dx, al/ax/eax` |
| `cli()`, `sti()`, `hlt()`, `pause()`, `swapgs()` | the matching instruction |
| `lidt(ptr)`, `lgdt(ptr)`, `invlpg(ptr)` | `lidt/lgdt/invlpg [rax]` in 64-bit code. `ptr` is any address expression, including a local variable. `&name` or `name` may be a `data` label (`lgdt(&gdtr)`). In `bits 16` / `bits 32` a label is `lgdt [gdtr]` and does not touch `ebx`; another address is `lgdt [bx]` or `lgdt [ebx]`, and `ebx` is popped afterward |
| `read_cr0()`, `read_cr2()`, `read_cr3()`, `read_cr4()` | `mov rax, crN` in 64-bit code, a `u64` (0.45.47, below). In `bits 16` and `bits 32`, `mov eax, crN`, a `u32` (0.45.45, below). There is no `mov ax, crN` |
| `write_cr0(v)`, `write_cr3(v)`, `write_cr4(v)` | `mov crN, rax` in 64-bit code, `mov crN, eax` in `bits 16` / `bits 32`. The written value stays in the accumulator |
| `rdmsr(msr)` | in 64-bit code, returns the 64-bit MSR (`shl rdx, 32` / `or rax, rdx`), a `u64` (0.45.46, below). In `bits 16` / `bits 32`, leaves the low half in `eax` and the high half in `edx`; its value is the low half, a `u32` (0.45.45, below) |
| `wrmsr(msr, value)` | in 64-bit code, writes a 64-bit value. In `bits 16` / `bits 32`, writes `edx:eax`. ORing a small integer into `rdmsr(m)` keeps the high half. `/` and `%` of that `rdmsr` do too, because the divide restores `edx` before `wrmsr` reads it. A value that never writes `edx` is written with `edx = 0` |
| `div_raw(a, b)`, `rem_raw(a, b)` | the quotient and the remainder with no zero test. `/` and `%` are `test rbx, rbx` / `jnz`, and a zero divisor gives 0; these two are the bare `cqo` / `idiv rbx` (`rem_raw` then `mov rax, rdx`), so `b == 0` raises `#DE`. The signedness is the one `/` uses (0.45.41, finding 149; before, `idiv` in 64-bit code whatever the types): `div` (`xor edx, edx` first) with a `u64` or a pointer operand, or a `u32` in `bits 16` / `bits 32`, and `cqo` / `idiv` (`cdq` / `idiv ebx`) otherwise; a signed operand that can be negative with an unsigned one is the error of `/` (`'div_raw(x, k)' mixes u64 and i64: the division is unsigned and would read a negative k as k + 2^64; write 'div_raw(x, k as u64)' if k is never negative, or 'div_raw(x as i64, k)' if x is below 2^63`). In `bits 16` / `bits 32`, `ebx` and `edx` are restored as for `/`. The result has the type `/` gives (an `i64` for two `i64`, a `u64` with a `u64`, a `u32` for two `u32`; before 0.45.41 always an `i64`): `div_raw(x, 16) >> 56` of `x = 0xF000000000000007` is `15`. Also allowed in hosted code, where a zero divisor is `SIGFPE`. `/` and `%` are unchanged |
| `read_rflags()` | `pushfq` / `pop rax`: RFLAGS as a `u64`. 64-bit code only (`bits 16` / `bits 32`: `read_rflags() is a 64-bit operation (RFLAGS); use pushfd()/popfd() in bits 32`). Unprivileged, so also allowed in hosted code |
| `irq_save()` | `pushfq` / `pop rax` / `cli`: returns the RFLAGS from before the `cli` (a `u64`). `--freestanding`, `--flat` and `--boot` 64-bit code only: hosted is `irq_save() is only available with --freestanding, --flat, or --boot` and `bits 16` / `bits 32` is the 64-bit-operation error above |
| `irq_restore(flags)` | `push rax` / `popfq` of a value `irq_save()` returned. IF comes back as it was: a section entered with IF=0 leaves with IF=0, so `let a = irq_save(); let b = irq_save(); ...; irq_restore(b); irq_restore(a);` nests. The rest of RFLAGS is restored too. Same restrictions as `irq_save()` |
| `rdtsc()` | `rdtsc` / `shl rdx, 32` / `or rax, rdx`: the whole 64-bit counter, a `u64`. Unprivileged (unless `CR4.TSD`), so also allowed in hosted code. In `bits 16` / `bits 32` it is the bare `rdtsc` and the high half stays in `edx`, as `rdmsr` does |
| `rdrand(&ok)`, `rdseed(&ok)` | `rdrand rax` / `rdseed rax`, returning the 64-bit value as a `u64`. The argument is a pointer to an 8-byte integer (`*i64`; `*u8` is `expected *i64, found *u8`) that receives the carry flag: `let ok: i64 = 0; let v = rdrand(&ok);` leaves `ok` 1 when the instruction succeeded and 0 when it did not (the value is then 0). The program retries on 0. It does not check that the CPU has the instruction (`cpuid` leaf 1 `ecx` bit 30 for `rdrand`, leaf 7 `ebx` bit 18 for `rdseed`): without it the instruction is `#UD`. 64-bit code only (`rdrand() is a 64-bit operation; not available in bits 16`). `qemu64` has no `rdrand`: the tests assemble these and do not run them. They clobber `rbx` and `rdx` |
| `cpuid(leaf)` | `cpuid`, returns `eax`. Also allowed in hosted code. `cpuid()` with no argument is `cpuid(leaf) takes 1 argument`. In `bits 16` / `bits 32` a `u32` (0.45.45, below) |
| `cpuid_edx(leaf)` | same instruction, returns `edx` (long-mode bit is `1 << 29` of leaf `0x80000001`). In `bits 16` / `bits 32` a `u32` |
| `int_carry()` | `setc`; 1 if CF is set, else 0. Also allowed in hosted code. `if carry` is the branch form |
| `ltr(selector)` | `ltr ax`. `selector` is the TSS selector (for example `0x28`), not the address of the TSS |
| `iretq()` | `iretq`, for a frame the kernel pushed itself. An `interrupt fn` already ends with this instruction |
| `sysretq()` | `o64 sysret` (NASM's spelling of `sysretq`). `rcx` must be the user RIP and `r11` the user RFLAGS. A `syscall fn` already ends with this instruction |
| `set_syscall_stack(top)` | stack pointer `syscall fn` switches to. Call it with a 16-byte-aligned top before any syscall entry |
| `asm("instr; instr")` | inline NASM. `;` separates instructions; the string must be a literal |
| `ljmp(selector, label)` | `jmp sel:name`. `selector` is an integer literal and `label` is a name, not `&label`. `ljmp(0x08, pm)` emits `jmp 8:pm` |
| `int(n)` | `int N`, one integer literal. `int(0x10)` emits `int 16`, which encodes `CD 10` |
| `bss_start()`, `bss_end()` | address of the first / one past the last zero-initialized global (`--flat` only). `*u8`. The symbols are `__bss_start` and `__bss_end` |
| `section_start("name")`, `section_end("name")` | `i64` load address of the first byte, and one past the last byte. See Named sections |

**The value of `cpuid()`, `cpuid_edx()`, `inl()`, `rdmsr()` and `read_cr0()`...`read_cr4()` in `bits 16`/`bits 32` is a `u32` (0.45.45).** Each leaves a 32-bit register that its instruction writes whole, 0 to 2^32 - 1, so a comparison, `/`, `%` or `>>` of it is unsigned (`jb`, `div`, `shr`). Before 0.45.45 they were `i64` (`cpuid` and `cpuid_edx` had no type and were read as one), with the signed instructions: in QEMU, with `cpuid(0x80000000) = 0x8000000A`, `cpuid(0x80000000) > 5` was false and `>> 28` was `0xFFFFFFF8`, and with `inl(0xCFC) = 0xFFFFFFFF` (no PCI device), `inl(0xCFC) >> 16` was `0xFFFFFFFF` and `% 16` was -1 (finding 168); with a literal of 2^31 or more it was the error of finding 159, so `if (cpuid(0x80000000) < 0x80000001)` (LapageriaOS) did not compile; it does now, and is `jb`. `inb()` and `inw()` stay `i64` (8 and 16 bits, zero-extended: a signed instruction reads them right), and in 64-bit code nothing changed in 0.45.45 (`rdmsr()` there was the whole MSR as an `i64`; a `u64` since 0.45.46, next). An `i64` that takes one of them is an error (see **An `i64` does not take a `u32` or a `u64` in `bits 16`/`bits 32`**; `let x = cpuid(0)` is an `i64`): write `let x: u32 = cpuid(0);`. Tests: `tests/boot/builtin_u32.lap` (QEMU, `bits 16`), `tests/memfix/kernel_builtin_u32_bits32.lap` (QEMU, `bits 32`).

**`rdmsr()` in 64-bit code is a `u64` (0.45.46).** An MSR is 64 bits of unsigned data, as the counter of `rdtsc()` (already a `u64`) is, so a comparison, `/`, `%` or `>>` of `rdmsr()` is unsigned (`ja`, `div`, `shr`). Before 0.45.46 it was an `i64`, signed from 2^63 on: in QEMU, with `IA32_KERNEL_GS_BASE` (0xC0000102) written with the upper-half address `0xFFFF800000001234`, `rdmsr(0xC0000102) > 5` was false, `>> 60` was -1, and `/ 16` and `% 16` were negative; with `IA32_FS_BASE` (0xC0000100) at `0xFFFFFFFF80000000`, `>> 63`, `/ 3` and `% 10` were wrong too (finding 176; 7 of 9 forms, and the other two were the error of a `u64` with a signed value). `let efer = rdmsr(0xC0000080);` is still an `i64` (an `i64` takes a `u64`, the same width), and `|`, `&`, `==` do not depend on the sign, so no program of this repository or of LapageriaOS changes its code. A comparison of `rdmsr()` with an `i64` value that can be negative is the error of a mixed sign: `rdmsr(0xC0000080) < k` with `k: i64` says to write `(k as u64)` or `(rdmsr(0xC0000080) as i64)`. Test: `tests/memfix/kernel_msr_bit63.lap` (QEMU, 11 checks). The counter with bit 63 set could not be measured: under QEMU's TCG neither `rdtsc` nor `rdmsr(0x10)` reads back a value written to MSR 0x10.

**`read_cr0()` to `read_cr4()` in 64-bit code are `u64` (0.45.47).** A control register is 64 bits of unsigned data too: CR2 holds the address of the last page fault, which in the upper half of the address space has bit 63 set. Before 0.45.47 they were `i64`: in QEMU, with `0xFFFF800000001234` written to CR2 (`mov cr2, rax` is allowed in ring 0), `read_cr2() > 5` was false, and `read_cr2() >> 39`, `/ 4096`, `% 4096`, `>> 63` and `>> 12` were those of a negative number, at every level and with `--checked`; `read_cr2() >= 0xFFFF800000000000` was the error of a mixed sign (finding 179). In `bits 16`/`bits 32` they stay `u32` (168). `let addr = read_cr2();` is still an `i64`. Measured with no change: CR0, CR3 and CR4 (no bit 63 is set there), `read_rflags()` (already a `u64`), `inl()` in 64-bit code (32 bits, zero-extended: an absent PCI function gives `0xFFFFFFFF`, positive as an `i64` too) and `rdmsr()` with bit 63 set divided by powers of two at `-O2` (`/ 4096`, `% 0x100000000`, `/ 0x8000000000000000`). No program of this repository changes its code; in LapageriaOS one instruction does, `(read_cr3() >> 12) << 12` in `paging.lap` is `shr` instead of `sar` (the same value). Test: `tests/memfix/kernel_cr_bit63.lap` (QEMU, 27 checks).

### Bounds traps in a kernel (`--checked`)

With `--checked`, `--freestanding`, `--flat`, `--boot` and `--pe-efi` (also `--flat --pic`, `--flat --elf`, AXE images and `-c --freestanding`: they all generate kernel code) check the index of a local array, an array field, a global array and a slice `[]T` (the index of a string literal is checked in every mode). Since 0.45.9 a check that fails executes `ud2` (bytes `0F 0B`). The CPU raises `#UD`, vector 6, and the `rip` it saves is the address of that `ud2`. Every check has its own `ud2`: in line, right after the compare, for an array (`.Lbounds_error_N`), and after the function's `ret` for a slice (`.Lslice_trap_N`), so `rip` says which check failed and the function it is in. No trap text is emitted: the data has no `Array bounds error` or `index out of range`. Hosted programs are unchanged: the text on standard error and exit code 1.

Before 0.45.9 the trap of a kernel was the Linux one: `mov rsi, str_0` / `mov rdx, 19` / `mov rdi, 2` / `mov rax, 1` / `syscall` and then `exit` (`mov rax, 60` / `syscall`), with the text in `.data`. In a kernel there is no Linux: that `syscall` raised `#UD` on itself when `EFER.SCE` was off, and with `SCE` on it jumped to whatever `IA32_LSTAR` named, as if the kernel had made a system call.

To report it, the kernel installs a handler for vector 6 in its IDT. This one is from `tests/memfix/kernel_ud.lap` (`#UD` pushes no error code, so the frame starts at `rip`); it checks the bytes at the saved `rip` and resumes elsewhere:

```copihue
struct InterruptFrame { rip: i64, cs: i64, rflags: i64, rsp: i64, ss: i64 }

interrupt fn ud(frame: *InterruptFrame) {
    let at: *u8 = frame.rip as *u8;
    if (at[0] == 0x0F && at[1] == 0x0B) {
        // a bounds check of this kernel failed at frame.rip: report it
    }
    frame.rip = &resume;      // or halt here; returning to the ud2 raises #UD again
}

fn kmain() -> i64 {
    // ... fill idt, then:
    set_gate(6, &ud);
    lidt(&idtr);
    // ...
}
```

`tests/memfix/kernel_ud.lap` runs under QEMU (`tests/memfix/run.sh`, `-O0` and `-O2`): it makes a store into a local array, a store into a global array and a read of a slice fail, and for each one its handler finds `0F 0B` at the saved `rip`, inside the function whose check failed; COM1 says `UD6OK`. Built with 0.45.8 it says `FAIL1` (the bytes there were `0F 05`, a `syscall`). Without a handler for vector 6 (no IDT, or an empty gate) `#UD` becomes a double fault and then a triple fault, and the CPU resets: under QEMU the machine reboots and the kernel starts over (the `--checked` kernels of `tests/memfix` print `MEMOK` again and again). Without `--checked` arrays and slices have no check and no trap, as before; the index of a string literal (`"abc"[i]`) is checked in every mode, so a kernel has that trap even without `--checked`, and it is `ud2` too (in the suite, `tests/pic/kernel.lap`). `tests/memfix/trap_ud2.lap` has the `-S` and the bytes of three such traps as golden files.

### Hosted threads

`thread_spawn`, `thread_join`, and `sched_setaffinity` need the hosted runtime. In `--freestanding` they are `'thread_spawn' needs the hosted runtime (Linux syscalls) and is not available with --freestanding`.

`thread_spawn(fn, stack_top, tid)` is `clone` with flags `CLONE_VM | CLONE_FS | CLONE_FILES | CLONE_SIGHAND | CLONE_THREAD | CLONE_SYSVSEM | CLONE_PARENT_SETTID | CLONE_CHILD_CLEARTID` (`0x350F00`). `fn` is a function address (`&worker`). The child calls it with no arguments and then `exit` (syscall 60), which ends that thread. `stack_top` is the high end of a stack the caller owns; the builtin aligns it down to 16 bytes so the `call` enters `fn` with `rsp ≡ 8 (mod 16)`. `tid` is the address of a 32-bit word. The kernel writes the thread id there and, when the child exits, stores 0 and wakes a futex. The parent return value is that id, or a negative errno.

`thread_join(tid)` loads that word. While it is not 0 it calls `futex` (syscall 202, `FUTEX_WAIT`) with the value just read, then loads again. The pointer is kept in `rbx` because `syscall` overwrites `r11`. It returns 0.

`sched_setaffinity(cpu)` builds a 128-byte mask on the stack (1024 bits), sets bit `cpu`, and calls syscall 203 with pid 0. `cpu >= 1024` returns -1 and does not call the kernel. A successful call returns 0.

`cpu_pause()` is `pause`. It is the spin hint and does not require the hosted runtime. The older `pause()` builtin is the same instruction and does not define `rax`.

`tests/lang/threads.lap` starts two threads. Each calls `sched_setaffinity(0)` and `cpu_pause`, then `fetch_add`s a shared `u64` 1000000 times. The sum is 2000000. The stacks are two global `[u8; 65536]` arrays. There is no libc. `tests/lang/queues.lap` starts an SPMC ring (one producer, three consumers), an MPMC ring (two producers, two consumers), and a thread pool (main submits, three workers pop). Each phase pushes 1..4096. The sum is 8390656, the duplicate count is 0, and the pop count is 4096. A consumer that sees an empty ring after `done` is release-stored tries one more pop, so the last value is not lost.

`examples/lowlat/share.lap` is the same `fetch_add` on two counters. `align(64) struct` with both fields at their natural offset puts them on one 64-byte line (`sizeof` 64). A field `align(64)` puts the second counter at offset 64 (`sizeof` 128). Each thread updates only its own counter. `examples/lowlat/pin.lap` calls `sched_setaffinity` on the current thread: cpu 0 returns 0, cpu 1024 returns -1, and two workers pin themselves to cpu 0 and cpu 1. `examples/lowlat/watch.lap` is a second thread that release-stores a heartbeat and then stops. Main waits until that stop, then acquire-loads the heartbeat until it has stayed at the same value. The quiet window is a count of identical samples, so the printed value does not depend on the scheduler. The timed forms are `examples/lowlat/bench/` (`share`, `split`, `pin`, `same`, `free`, `watch`), measured by `examples/lowlat/bench/run.sh` into `examples/lowlat/RESULTS.md`. Those six are not pinned with `taskset`. The pool, the book, and the engine still are.

`read_cr*` and `write_cr*` are a compile error without `--freestanding` or `--flat`. `ljmp`, `int`, `ltr`, `iretq`, and `sysretq` are a compile error without `--freestanding`, `--flat`, or `--boot`. A non-literal `int(n)` is `int(n) takes one integer literal`. `ltr()` with no argument is `ltr(selector) takes 1 argument`. The hosted regression suite assembles the privileged instructions with `nasm` and does not execute them.

### TSS and user syscall

A 64-bit task-state segment is 104 bytes. It has to be a `packed struct`: an ordinary struct aligns `u64` to 8, so `rsp0` would land at offset 8 instead of 4.

```copihue
packed struct Tss {
    reserved0: u32,   // 0
    rsp0: u64,        // 4   ring 0 stack on an interrupt from ring 3
    rsp1: u64,        // 12
    rsp2: u64,        // 20
    reserved1: u64,   // 28
    ist1: u64,        // 36  then ist2..ist7, 8 bytes each
    ist2: u64,
    ist3: u64,
    ist4: u64,
    ist5: u64,
    ist6: u64,
    ist7: u64,
    reserved2: u64,   // 92
    reserved3: u16,   // 100
    iomap: u16        // 102  set to 104 when there is no I/O bitmap
}

fn set_rsp0(p: *Tss, sp: i64) -> i64 {
    p->rsp0 = sp;
    return p->rsp0;
}
```

`set_rsp0(&tss, new_sp)` is the context-switch write. It stores eight bytes at offset 4 and does not touch the IST slots. The GDT entry that describes this memory is a 16-byte system descriptor (type `0x89`, limit 103). `ltr` reads that descriptor; it does not take the TSS address. Build the descriptor, `lgdt` the table, then `ltr(selector)`.

Syscall MSRs, written with the existing `rdmsr` / `wrmsr`:

| MSR | Address | Role |
|---|---|---|
| `IA32_EFER` | `0xC0000080` | set bit 0 (`SCE`) without clearing `LME` (bit 8) |
| `IA32_STAR` | `0xC0000081` | `SYSCALL` CS is bits 47:32; `SYSRET` SS is bits 63:48 plus 8, CS plus 16, RPL forced to 3 |
| `IA32_LSTAR` | `0xC0000082` | RIP of the `syscall fn` |
| `IA32_FMASK` | `0xC0000084` | RFLAGS bits cleared on `syscall` (`SFMASK`) |

`tests/flat/user_syscall.lap` is that sequence plus `ltr` and `set_rsp0`, assembled at `-O0` and `-O2`. It is not executed. `tests/usermode/kernel.lap` is the same sequence in a kernel QEMU boots from `tests/usermode/boot.lap`. The 2MB identity map in that kernel is marked user-accessible so ring 3 can fetch its instructions. COM1 shows `USER`: a syscall, an `int 0x80` (iretq back to ring 3), a syscall that stores a new `rsp0`, and a second `int 0x80` whose frame is on that new stack. `ltr`, `iretq`, `sysret`, and the MSR writes run on that QEMU CPU. The freestanding and flat goldens only assemble them.

`read_cr*` and `write_cr*` emit `mov rax, crN` and `mov crN, rax` in a 64-bit function. In `bits 16` or `bits 32` they emit `mov eax, crN` and `mov crN, eax`. `outb(0x92, inb(0x92) | 2)`, `write_cr4(read_cr4() | 32)`, and `wrmsr(0xC0000080, rdmsr(0xC0000080) | 0x100)` assemble in the mode of the function that contains them. `if carry` after `int(0x13)` is the disk-error branch. `cpuid(0x80000000)` and `cpuid_edx(0x80000001)` are the long-mode check.

Memory-mapped I/O uses typed pointers. A device register should be `*volatile`, so the access is not removed:

```copihue
let dev: *volatile u32 = 0xFE000000;
dev[0] = 1;
while (dev[1] == 0) { pause(); }
```

## Named sections

`section "name" { ... }` and `section "name" @ address { ... }` place the functions, `let` globals, and `data` blocks inside the braces into that NASM section. `section` is recognized only when the next token is a string, so `section(...)` is still a call. The block is top-level. `a section cannot contain another section`. `import` inside a section is `import is not allowed inside a section`.

A section requires `--freestanding`, `--flat`, or `--boot`. Hosted code is `section is only available with --freestanding, --flat, or --boot`. The name starts with a letter, `_`, or `.`, and then contains only letters, digits, `_`, and `.`. Anything else, including an empty name, is `section name 'boot rom' is not a NASM section name`. More than 32 sections is `too many sections`.

`@ address` is NASM `vstart`. Labels in the section resolve to that load address, and the bytes stay packed in the image. It is not `start=`. `start=` would insert a hole, so `@ 0x100000` would write a megabyte of zeros. The address is one non-negative integer literal: `section load address must be a non-negative integer`. `0` is allowed. A character literal is not. The first `@` fixes the address. Opening the same name again appends to it. A different address is `section '.a' already has load address 0x1000`. A later block with no `@` keeps the first address. A first block with no `@` and a later one with `@` sets it. The directive is `vstart=0x` followed by lowercase hex, so an address in the high half of the 64-bit space stays positive (`0xffff800000000000`).

`section_start("name")` and `section_end("name")` return `i64`: the load address of the first byte and one past the last byte. The size is the difference, so `section_start(".boot")` can be compared with `0x7C00`. The argument is a string literal. An unknown name is `unknown section '.nope'`. Without `--freestanding`, `--flat`, or `--boot` the error is `section_start() is only available with --freestanding, --flat, or --boot` (the same text for `section_end`). A missing or non-string argument is `section_start() takes a section name`. `.text`, `.data`, and `.bss` are known even when the source never wrote `section ".text"`. `bits 16` emits `mov ax, SYM`. `bits 32` emits `mov eax, SYM`. 64-bit code emits `mov rax, SYM`. When the section has a `vstart` above `0xFFFF` and the call is in `bits 16`, the error is `section '.high' does not fit in bits 16` and no instruction is emitted.

The symbols are `__text_start` / `__text_end`, `__data_start` / `__data_end`, and `__bss_start` / `__bss_end`. Any other name replaces each `.` with `_` and adds the prefix `__sec_`, so `.boot` is `__sec__boot_start`. Two different names that produce the same symbol are `section 'a_b' uses the same bounds symbol as 'a.b'`. `bss_start()` and `bss_end()` are not these builtins. They stay `*u8`, `--flat` only, and they load `__bss_start` and `__bss_end`.

A program that never mentions `section`, `section_start`, or `section_end` emits the same instructions and the same flat bytes as before. Bound labels are emitted only for a name the source asked about, or for a section the source declared. Declaring the section asks for both labels. `--flat` and `--boot` still emit `fn _start` first. If `_start` sits inside a named section, that section is opened before the function, so the entry is byte 0 of the section. A `let` or a `data` block written before `_start` in the source is still emitted after `_start`.

An initialized scalar stays `name: dq value` (an 8-byte slot). An uninitialized `let` in the section named `.bss` uses `resb`, `resw`, `resd`, or `resq`, and nasm omits `.bss` from a flat file (nobits). The same directive in any other section is progbits and occupies zeros. nasm may warn `uninitialized space declared in ... section: zeroing`. Only the section named `.bss` is left out of the file. NASM's bin format otherwise aligns a new section to 4 bytes. A named section is emitted with `align=1`, so its bytes stay packed against the previous section. The default `section .text`, `section .data`, and `section .bss` lines of a program that does not name a section are unchanged.

The boot pad `times 510-($-$$) db 0` and `dw 0xAA55` is emitted in the section that holds `_start`, after that section's end label. The measured span excludes the pad, and a one-section image is still 512 bytes ending in `55 aa`. Since 0.45.38 every byte is in `_start`'s section: a function, a `data` block or a global in another section is an error, and so is a sector that is not 512 bytes when it is built (see One sector, below; before, such an image grew past 512 with no message, finding 133).

`tests/boot/section.lap` is one section, `.boot` at `0x7C00`. QEMU checks `COPIHUE`. The hexdump starts with `b8 00 7c`: `mov ax, __sec__boot_start` when that label is `0x7C00`. `tests/freestanding/sections.lap` is the same bounds, a `let`, and a `data` block, at `-O0` and `-O2`. It is assembled, not booted. `nasm -f elf64` on that assembly (a `--freestanding -S` file, not `-c`) keeps a `vstart` attribute as text and warns that it ignores it. `--flat` and `--boot` are `nasm -f bin`, which applies it. `-c` does not emit `vstart`.

`section_start(".text")` and `section_end(".text")` (and `.data` and `.bss`) make the load address and the span visible to a kernel that already builds with `--flat`. `bss_end() - bss_start()` is already the bss size at run time. A named `@` lets a sector or a flat piece say where its labels live without using only the CLI address. The kernel does not have to be rewritten. `@` is not a relocatable ELF. Separate compilation is `-c`.

## Relocatable objects

`copihue -c -o file.o file.lap` writes one relocatable ELF64 object and does not run `ld`. The default name is `output.o`. Since the built-in back end became the default, the compiler writes that object itself (`compiler/native/asm.c` and `elf.c`, no `nasm`, no `output.asm` on disk); `--nasm -c` makes it with `nasm -f elf64` as before. `-c -S` writes that object's assembly and does not assemble. `--freestanding -c` is the same object with no hosted runtime, and it is still made by `nasm` (the built-in assembler takes hosted code only), without a warning. A hosted `-c` program with `asm("...")` or a `naked`, `interrupt` or `syscall` function falls back to `nasm` with a warning on stderr (`falling back to nasm`); `--native -c` refuses it instead. `--freestanding` without `-c` still stops at assembly.

The native object is `ET_REL`, `EM_X86_64`, with the sections `.text`, `.rodata`, `.data`, `.bss` (each only if it has bytes), a `.rela.text`, `.rela.rodata` or `.rela.data` for each one that has relocations, `.symtab`, `.strtab` and `.shstrtab`; no program headers. Relocations are `R_X86_64_64`, `_PC32`, `_32` and `_32S` as `nasm` writes them: a label of the object, `global` or not, is reached through its section symbol with the label's offset in the addend; a name declared `extern` is an undefined `GLOBAL` symbol (a `call` or `jmp` to it is `E8`/`E9` with `R_X86_64_PC32` and addend -4). A `call` between two functions of the object is resolved in place and has no relocation. `.symtab` holds the null symbol, one `SECTION` symbol per section, the `LOCAL` labels without a dot in their name, then the `GLOBAL` ones (defined functions as `FUNC` in `.text`, data as `OBJECT`, with a size that runs to the next label) and the externs. Differences from `nasm`'s object, which are on purpose: no `STT_FILE` symbol, no symbols for `equ` constants (`__frame_f`) and for the `.loop`/`.L12` branch labels, and sizes and types that `nasm` leaves at 0 and `NOTYPE`. Neither writes a `.note.GNU-stack` section, so a recent `ld` may print its warning about an executable stack; it did before. An `extern` that no code or data uses is left out of the symbol table, as in `nasm`'s object, and so is a `global` that nothing defines.

`-c` cannot be combined with `--flat` or `--boot`. Both of those are `nasm -f bin` images, and the error is `copihue: error: -c cannot be combined with --flat or --boot`. Several files on one `-c` command, and `import`, are still one object. A second object is a second invocation. `ld a.o b.o -o prog` links them. There is no libc. A module item's symbol is `mod__item` (see Modules). A flat item keeps its source name.

A defined function, a `let` global, and a `data` name are NASM `global`. Labels inside a `data` block stay local to the object. String literals stay local. With `-c`, `extern name;` that this object does not define is NASM `extern`, and the load is still `mov rax, [name]`. The other object defines it with `let` or `data`. `__syscall_rsp` and `__syscall_user_rsp` are not `extern`: the object that names them still defines both quads.

`extern fn add(a: i64, b: i64) -> i64;` is a function with no body. The call checks the argument count and the argument types against that declaration. The object contains `extern add` and no `add:`. `extern bits 32 naked fn putc(c: i64) -> i64;` records the bits mode, so a `bits 32` call is allowed and a `bits 16` call of that function is still `a bits 16 call cannot target a bits 32 function`. Without `-c` the error is `extern fn is only available with -c`. A brace body is `extern fn has no body`. A real `fn add` later in the same object defines `add`, the same way `fn add();` followed by a body is one function, and the object emits `global add` instead of `extern add`.

A hosted `-c` object emits `_start` (`call main`, `mov rdi, rax`, `mov rax, 60`, `syscall`) only when it defines a flat `fn main`. `fn main` inside a module is `mod__main` and does not emit `_start`. That object also defines `__print_int`, `__strcmp`, `__strcpy`, and `__strlen`, and marks them `global`. An object with no `main` has no `_start` and no copy of those helpers. If it calls `print_int`, `strcmp`, `strcpy`, `strlen`, `print`, or `println`, the helper is `extern`. Two objects that define `main` both define `_start`. Two objects that define the same function do too. `ld` reports the duplicate. `import` does not split them into two objects.

`section "name" { ... }` is allowed in a `--freestanding -c` object. The section directive has no `vstart`, so `nasm -f elf64` does not warn. `section "name" @ address` is `section '@' is a load address for --flat and --boot; -c does not emit vstart`. Compilation fails, and the object is not written. `--flat` and `--boot` still emit `vstart`, and `nasm -f bin` still applies it. `section_start` and `section_end` name symbols in this object. They are not a cross-object relocation by themselves.

A `bits 16` or `bits 32` call is still a near `call`. In `bits 16` the displacement is 16 bits. `tests/link` does not claim a far call. It does link a `bits 32` `extern fn`: the relocation is the ordinary PC-relative `call`, and both functions land in one binary.

`tests/link/parts/mod_add.lap` and `mod_main.lap` are compiled with `-c` at `-O0` and `-O2`, linked with `ld` and no libc, and the program prints `42`. The library object defines `add` and `bias` and does not define `_start`. Linking that object to itself fails. `tests/link/parts/gen_max.lap` defines `max<T>` and calls `max<i32>`, so the object has `T max$1$i32` and no symbol `max`. `gen_main.lap` is `extern fn max<T>` and calls `max<i32>`; that object has `U max$1$i32`. Linked, the program prints `9`. `gen_mem.lap` is the same shape inside `module mem` (`T mem__max$1$i32`). `gen_mem_use.lap` externs it and `gen_mem_main.lap` calls `mem::call_it`. Linked, the program prints `7`. Both pairs match at `-O2`. `tests/link/parts/mod_mem.lap` is a second pair: `module mem` defines `mem__add` and `mem__bias`. `mod_mem_use.lap` redeclares `module mem` with `extern` for those two names, and `mod_mem_main.lap` is the flat `fn main` in that same `-c` invocation. The linked program prints `42` at `-O0` and `-O2`. `tests/link/parts/sec_plain.lap` is `--freestanding -c` with `section ".extra"` and no `@`; the assembly has no `vstart`, and `nasm -f elf64` does not warn. `fs_entry.lap` and `fs_putc.lap` are `bits 32`. They are linked with `tests/link/flat.ld` at `0x8000` (`--oformat binary`) and booted from `tests/usermode/boot.lap`, which jumps to selector `0x08`. QEMU reads `COPIHUE` on COM1 at `-O0` and `-O2`. The entry loads the boot sector's data selector `0x10` before the first call, because that jump does not reload `SS`. The image has to fit in the 16 sectors that boot sector reads (8192 bytes).

Limits: one object per invocation. A file with no `module` is the flat namespace. A file with `module` uses `mod__item`, and `pub` is source visibility, not ELF visibility. There is no libc, no relocatable form of `--flat` or `--boot`, no `vstart` in a `-c` object, and `__syscall_rsp` is defined by every object that names it. `--flat --elf` is an executable, not this relocatable object. A `bits 16` call across objects is not a separate feature. Hosted helpers live in the object that defines `main`.

## Flat binaries

`copihue --flat ADDR -o out.bin file.lap` implies `--freestanding` and produces a raw binary (assembled with `nasm -f bin`, `org ADDR`) instead of assembly. Execution starts at the first byte, and the compiler always emits `fn _start` first, wherever it appears in the source; without `_start` compilation fails. `bss_start()` and `bss_end()` bound the zero-initialized globals so `_start` can clear them before calling anything else. `-S` writes the assembly instead of the binary. Several files on that command, and `import`, are one image. A `module` in one of those files uses `mod__item` the same way a hosted compilation does.

The assembly starts with `bits 64`, `org ADDR` and `default abs` (`default rel` with `--pic`, below). Since 0.45.30 `default abs` is written: before, it was left implicit, which is what nasm assembles by default, and nasm 3.02 warns `implicit DEFAULT ABS is deprecated` on every absolute address. The bytes do not change: every program of `tests/`, `examples/` and `bench/` built with `--flat`, `--flat -O2`, `--flat --checked`, `--flat --pic` and `--flat --pic -O2` assembles to the same image with 0.45.29 and 0.45.30 (372 builds), and those warnings go from 207 to 0. Nothing to change in a program; an assembly kept from an older version still assembles, with the warning. The assembly of `--freestanding` (for `nasm -f elf64`) writes it since 0.45.31 (Freestanding mode). Tests: `tests/pic/run.sh` checks the line in the assembly of `tests/pic/kernel.lap` without `--pic`, and the six assembly goldens of `tests/expected/` (`align/let`, `axe1/page`, `axe2/layout`, `flat/align_fn`, `memfix/trap_ud2`, `stackprobe/frames`) have it.

**The built-in assembler (0.45.50, 0.45.51).** A `--flat` image (plain, and since 0.45.51 also `--sizes`, `--elf`, `--axe1` and `--axe2`; not `--boot` or `--pe-efi`) whose code is all `bits 64` is assembled by the compiler itself (`compiler/native/asm.c`, the encoder of `--native`), to the bytes `nasm -f bin` writes: `.text` at `org`, `.data` after it and `.bss` after `.data`, each at a multiple of its alignment (`align=N` or its largest `align N`, else 4), the file holding `.text`, the zeros up to `.data` and `.data`. For `--sizes`, `--elf`, `--axe1` and `--axe2` it also writes the map those read from nasm (`[map all]`), measured against nasm's: the origin; `.text` always, `.data` and `.bss` when the text declares them, also empty, in that order; and the labels of each section in the order they are defined (at one address by line, not by name). `--pe-efi` stays with nasm: its RIP-relative `lea` of a label further down has, in nasm's first pass, a size that changes between nasm 2.16 and 3.02. Anything it does not take is left to nasm with no message, as before: a `bits 16` or `bits 32` function, a section with an `@` address (`vstart`) or any section other than `.text`, `.data` and `.bss`, an `asm("...")` line it does not encode, a register-to-register `movsxd` or `xchg` (nasm 2.x and 3.x, or 2.16.01 and 2.16.03, encode them differently: the image stays the bytes of the nasm installed), an address that does not fit its field (where nasm would warn and cut it), and `bits 16` code that names a label (the check above reads nasm's map). `-v` says which one assembled the image; `--nasm` always takes nasm. Measured on the kernel of LapageriaOS (`--flat 0xFFFFFFFF80400000`, 896000 bytes): 1.4 s instead of 65 s, and the same bytes in every copy at `-O0` and `-O2`. Tests: `tests/x64/run_flat.sh` (hand-written programs, their image and their map, and every program of `tests/` and `examples/` as a 64-bit flat image, plain and with `--sizes`, `--elf`, `--axe1` and `--axe2`, against `--nasm`).

`$` in an instruction of an `asm("...")` (0.45.52) is the address where that instruction starts, as in nasm: `lea rax, [rel $]` is the address the code runs at, `jmp $` a jump to itself, `mov rcx, $` that address as a number. It is not a label of the map. `$$`, `$` in a data line and two symbols in one operand (`$-$$`) still go to nasm. The map those options read has no fixed size (0.45.52): before, 64 sections and 2048 labels, so a function of some 1000 `if`s, or the kernel of LapageriaOS with `--sizes` or `--elf` (some 12000 labels), was `flat map has too many symbols`; and a label longer than 127 bytes went into the ELF's `.strtab` as its first 127 (`tests/x64/run_flat.sh` checks names of 200 and 300 bytes with `tests/tools/elf_symbols.c`, from the built-in assembler and with `--nasm`, since 0.45.53). An `--elf` image whose `.data` is empty and starts past the end of the image (a text that is not a multiple of 4 bytes), or whose `.bss` is below the origin (after a section with `@`), is no longer `section '.data' does not fit the flat image` (0.45.52): only a section with bytes in the file must be inside the image.

`copihue --flat ADDR --elf -o kernel.elf a.lap b.lap` is that same compilation and writes an ELF64 executable (`ET_EXEC`, machine x86-64) instead of the raw binary. `-o` names that file. `-S` still writes the assembly and does not write the ELF. The entry is the virtual address of `_start`. A defined function, `let`, or `data` name is a global symbol. `pub` does not change that: a private item is still in the symbol table. Named sections are ELF sections. `section "name" @ address` sets that section's virtual address (`vstart`). A section with no `@` keeps the address NASM assigns in the packed image. `.text` is executable. `.data` and `.bss` are writable. Any other name is readable, writable, and executable, because the section may hold code and a `let`. `.bss` is nobits. Each non-empty section is its own program header, aligned to 1, so a gap between virtual addresses is not filled with zeros. The bytes of each section are the bytes `--flat` without `--elf` writes into the raw image. NASM may insert a few alignment bytes between sections; those bytes stay in the file and are not a section. A loader maps the program headers. Loading the raw file at one base address matches a label whose address is that base plus its file offset, and it does not match a section whose `@` is somewhere else.

`--elf` without `--flat` is `copihue: error: --elf requires --flat`. `--elf` with `--boot` is `copihue: error: --elf cannot be combined with --boot`. `-c` with `--flat` is still rejected. Without `--elf`, the raw image is unchanged.

`tests/link/parts/flat_entry.lap`, `flat_console.lap`, and `flat_note.lap` are one `--flat 0x10000 --elf` image. `_start` is in `.text` at `0x10000` and is byte 0 of the raw image. `module console` places `console__putc` and `console__mark` (the qword 65) in `.console` at `0x12000`. `banner` is the seven bytes `COPIHUE` in `.note`. `console__hidden` is private and is still a symbol. `-O0` and `-O2` are the same raw image and the same ELF. The image is not booted. `.console` is not at its file offset plus `0x10000`, so loading the raw file as one blob would not run that section. The check reads the ELF headers.

`tests/flat/min_kernel.lap` is one such image, loaded at `0x10000`. Its IDT gates use code selector `0x18`, the 64-bit code segment of the AtomicOS bootloader GDT. Selector `0x08` on that loader is a 32-bit code segment; a gate that names it leaves long mode and the image hangs. The binary assumes that GDT is already loaded. It is not a generic bootable kernel. The image also indexes a local array, copies a packed struct, writes a `*volatile u32`, and reads CR2. Indexing a local array in `--freestanding`, `--flat`, or `--boot` does not insert the hosted bounds trap unless `--checked`. `unsafe { a[i] }` and a `for i in 0..N` that the array is long enough for still omit it. `bits 16` and `bits 32` do not insert it: the trap is a 64-bit `syscall`.

### Data and bss in a flat image

A `--flat` image is `.text`, then `.data`, then `.bss`, in that order whatever the order in the source (nasm puts the three standard sections in that order). Initialized globals, including an initialized array (`let table: [u8; 4] = [1, 2, 3, 4];`) and string literals, are in `.data`; uninitialized globals are in `.bss`, which is nobits: it takes no bytes in the file, and `bss_start()` / `bss_end()` bound it. This is how `--flat` has always laid a program with `let` globals out; nothing in 0.44.1 changes the bytes of an image that does not use `--axe2`. Without `--axe2` the `.data` starts where the text ends rounded to 4 bytes (nasm's default), not on a page. For `tests/axe2/layout.lap` at `0x400000` that is `.text` 4116 bytes, `.data` 12, `.bss` 72, and `.data` at `0x401014`.

`--sizes` prints the sizes of the three sections on stdout, one `name=bytes` per line, for a `--flat` build (it needs `nasm`; it also writes the raw image as usual, and the image is byte for byte the one without `--sizes`):

```
text=4116
data=12
bss=72
```

`text` is the whole `.text` section, `align` padding included. It is an error with `--boot` or without `--flat`, and it cannot be combined with `--elf`.

### Position-independent images (`--pic`)

`copihue --flat ADDR --pic -o out.bin file.lap` (0.44.7) builds a flat image that runs wherever it is loaded, not only at `ADDR`. A UEFI stub is the use: the firmware loads it at an address nobody knows when it is built. Without `--pic` a global, a string, a `data` block and a function are reached by their absolute address (`mov rax, str_0`, `mov rax, [g]` with a disp32 that nasm fills in from `org`); with it, none is.

The compiler writes `default rel` after `org`, so every `[label]` and `[label + n]` memory operand is RIP-relative (`mov rax, [g]` is `mov rax, [rip+disp32]`), and it spells the address of a label as `lea reg, [rel label]` instead of `mov reg, label`. That covers:

| In the source | In the assembly |
|---|---|
| read or write a global (`g`, `g = v`, `a[i]`, `s.f`, a bss global, a volatile global) | `mov rax, [g]`, `mov [g], rax` (RIP-relative through `default rel`) |
| a string literal (`"text"`, `s = "text"`, `"text"[i]`) | `lea rax, [rel str_0]` |
| `&global`, `&array`, `&blob` (a `data` block), a bare `blob` | `lea rax, [blob]` / `lea rax, [rel blob]` |
| `&f`, a function name used as a value, a call through it, `&f` of an `ms64 fn` (the thunk) | `lea rax, [f]` and `call rbx` |
| `bss_start()`, `bss_end()`, `section_start()`, `section_end()` | `lea rax, [rel __bss_start]` |
| `&local`, an output parameter (`set(&x)`) | `lea rax, [rbp-8]`; it never depended on the load address |

A literal address (`*(0xB8000 as *u8)`, `inb`/`outb`, a memory-mapped register) is not a symbol of the image and stays absolute on purpose; nasm is told not to warn about it. `call label` and `jmp label` are rel32 and were already independent. `-O0`, `-O2` and `--checked` give the same kind of code; `--nasm` is accepted; since 0.45.50 it makes nasm assemble the image (the bytes are the same, below). `--sizes` works.

**`&local` in `--flat`.** The address of a local is `lea rax, [rbp-N]` and works in every build; it was confirmed for 0.44.7 with and without `--pic` (`HandleProtocol(h, guid, &x)` is `set_out(&x, 42)` in `tests/pic/kernel.lap`).

**What cannot be position independent is an error** at the place that holds the address, with file, line and column, and no output file:

- A global whose initializer is the address of a string or of another global (`let s: *u8 = "text";`, `let v: []i64 = nums;`, `let s = "text";`): `--pic: the initializer of global 's' is the address of a string literal, which depends on the load address and a --pic image has no relocations; assign it in a function`. The slot would hold an absolute address that only a relocation at load time could fix, and the image has none. (`let p: *i64 = &y;` and `let f: *u8 = &fn;` were already `not a constant expression` since 0.44.5.)
- A `data` block operand that is the address of a label (`dd gdt`, `dq table + 8`): `--pic: data block 'gdtr' holds the absolute address of 'gdt' ...`. A difference of two labels (`dq stop - words`) does not move with the image and is accepted. Build the table at run time (`lea rax, [rel gdt]` and a store), or store the offset and add the base.
- `asm("...")` text is checked after the code is generated: a label as an immediate (`mov rsi, banner`, `push label`, `cmp rax, label`), `[label + reg]` (`mov rax, [tbl+rax*8]`) and `[abs label]` are errors on the `asm` call (`--pic: asm("mov rsi, banner") uses 'banner' as an address ...`). `lea rax, [label]`, `mov rax, [label]`, `mov rax, [label + 8]` and `label - label` are fine; under `default rel` the first three are RIP-relative.
- A `bits 16` or `bits 32` function (`--pic: a bits 32 function cannot be position independent`): there is no RIP-relative addressing outside 64-bit mode. A stub that must switch modes belongs in a separate image built without `--pic`.
- A `section "name" @ addr { }` (`--pic: section '.hi' has a load address (@) ...`): the address fixes where its labels are.
- Anything else that leaves the address of a label in the assembly is reported as `internal: --pic left an absolute address of 'x' in the assembly (line N: ...)`, a compiler bug: the compiler reads its own assembly back before it runs nasm.

**Combinations.** `--pic` needs `--flat ADDR` (`--pic needs --flat <addr>`; `-S --pic` and `--freestanding --pic` alone are the same error, and so is `-c --pic`). `--boot`, `--elf`, `--axe1` and `--axe2` are errors (`--pic cannot be combined with --boot`, `... with --elf`, `... with --axe1 or --axe2`): a boot sector, an ET_EXEC file and an AXE image are loaded at one address that the file itself names. `-S`, `--sizes`, `--checked`, `--nasm`, `-O0`, `-O1`, `-O2` and several files in one image are accepted. `ADDR` is still the `org`; it is only where nasm believes the image will be, and the bytes do not depend on it (`--flat 0x10000 --pic` and `--flat 0x40000 --pic` write the same file).

`tests/pic/run.sh` checks all of it: the option errors, `tests/errors/pic_*.lap`, an awk check on the assembly of `tests/pic/kernel.lap` (no label as an absolute address; the same check finds them in the assembly built without `--pic`), the same bytes for two `--flat` bases, and QEMU running that payload copied to 0x10000 and to 0x40000 by `tests/pic/harness.in` (the harness is 32-bit code, so it is not a `--pic` image). The payload clears its `.bss`, reads and writes scalars, arrays, a struct and an array of structs, takes strings, `&blob`, `&local`, `&f`, calls through a local, a global, a table and an `ms64 fn` variable, and checks that `&_start` is where the harness put it. It prints `PIC` at both addresses, at `-O0` and `-O2`. Built without `--pic` and run at the second address it does not print `PIC`.

### UEFI applications (`--pe-efi`)

`copihue --pe-efi -o BOOTX64.EFI app.lap` (0.44.8) writes the file an x86-64 UEFI firmware loads and runs: a PE32+ executable of subsystem 10 (EFI application). It replaces the hand-written `pe.asm` that wrapped a `--flat 0x1000` stub in headers: there is no nasm step of yours and no second tool, the compiler writes the headers itself. (It still runs `nasm -f bin` on the image, as `--flat` does; `--nasm` is accepted and changes nothing, the bytes are the same.)

```copihue
ms64 fn _start(image: i64, st: *u64) -> i64 {
    let con: *u64 = st[8] as *u64;          // SystemTable->ConOut
    let out: ms64 fn = con[1];              // ConOut->OutputString
    out(con as i64, &msg as i64);           // msg: a `data` block of UTF-16 (dw ...)
    return 0;                               // EFI_SUCCESS, back to the firmware
}
```

**It is `--flat 0x1000 --pic` plus a header.** `--pe-efi` implies `--freestanding`, `--pic` and a flat image whose text starts at RVA 0x1000, so every rule of [`--pic`](#position-independent-images---pic) applies, with the same messages (an error that says `--pic:` is that rule, read it for a PE image). The code reaches globals, strings, `data` blocks and functions RIP-relative; the firmware may put the image at any address and nothing needs fixing up. The compiler does not accept `--flat` with it, because the layout is not yours to choose.

**The entry is `ms64 fn _start(image: i64, st: *u64) -> i64`.** The name is `_start`, as in every flat image; the convention is the one the firmware uses (`ms64`, since 0.44.6), so the first argument arrives in `rcx` (EFI_HANDLE of the image) and the second in `rdx` (EFI_SYSTEM_TABLE\*). The parameters are optional (at most two). The result is the EFI_STATUS: `return 0;` is `EFI_SUCCESS` and the firmware gets control back when the function returns; a program that never returns calls `ResetSystem` or `BootServices->Exit`. The thunk of an `ms64 fn` is the first thing in `.text`, so AddressOfEntryPoint is 0x1000. `_start` that is not `ms64 fn`, a `naked` or `bits` one, one with more than two parameters, and a program with no `_start` are errors (`--pe-efi _start must be 'ms64 fn' ...`) at the function, with its line and column.

**The file.** PE32+ (magic 0x20B), Machine 0x8664, Subsystem 10, ImageBase 0x140000000, SectionAlignment 0x1000, FileAlignment 0x200, SizeOfHeaders 0x200, DllCharacteristics NX_COMPAT, no RELOCS_STRIPPED, time stamp 0 (two builds are the same bytes), no symbol table. Sections, each on its own page, only the ones that have content:

| Section | RVA | Holds | Permissions |
|---|---|---|---|
| `.text` | 0x1000 | the code, `_start` first | read, execute |
| `.data` | next page after `.text` | string literals, initialized globals, `data` blocks | read, write |
| `.bss` | next page after `.data` | uninitialized globals (in the file only as a size) | read, write |
| `.reloc` | after the last one | the base relocation directory | read, discardable |

No section is both writable and executable. The `.reloc` directory is one block for the page of the text with no entry that relocates anything (two type-0 padding entries, 12 bytes), which is valid and is what a linker writes for an image without relocations; the code has no absolute address, so there is nothing to put in it. The firmware relocates by the difference between where it loaded the image and ImageBase and finds no entries. `bss_start()` and `bss_end()` work as in `--flat`; the firmware zeroes `.bss` when it maps the image, so clearing it is not needed. A `let` with `align(N)` is kept (`N` up to 4096: the sections are pages). A named section other than `.text`, `.data` and `.bss` is an error (`--pe-efi: section '.extra' is not allowed`).

**Combinations.** `--pe-efi` with `--flat`, `--boot`, `--elf`, `--axe1`, `--axe2`, `-c`, `--sizes` or `--native` is an error (`--pe-efi cannot be combined with --elf: ...`, exit 2): each names another layout or another file format. `--freestanding` and `--pic` are accepted and redundant. `-S` is accepted and writes the assembly of the image (`org 0x1000`, `default rel`, `.data` and `.bss` on their own pages), which is how the error tests run; it is not a PE file. `--checked`, `--nasm`, `-O0`, `-O1`, `-O2` and several files in one image work. `-o` names the output (default `a.efi`); QEMU and real firmware look for `\EFI\BOOT\BOOTX64.EFI` on a FAT volume.

**Not covered.** No import table, no resources, no debug directory and no signing (no Secure Boot); no `.reloc` entries, so an absolute address in the image is an error and not a fix-up; no ARM or 32-bit (`IA32`) application; no `EfiMain` name other than `_start`; the protocols and structures of the firmware (system table, boot services, GUIDs) are yours to declare, the compiler does not know them.

**Tests.** `tests/efi/run.sh`: the option errors, `tests/errors/pe_*.lap`, the file of `tests/efi/app.lap` read by `tests/efi/pecheck.c` (signatures, Machine, magic, subsystem, alignments, sizes, section table, entry inside code, `.reloc` blocks; `objdump -p` too when the installed one reads PE), the same file with one field broken on purpose (17 mutations, each must fail the checker), and QEMU with OVMF booting it as `BOOTX64.EFI`: COM1 shows `EFI-OK`, the console shows `EFI-CONOUT` (through `ConOut->OutputString`), and the application ends the machine with `ResetSystem`. The same file with subsystem 3 must not run. OVMF is read from `$OVMF_CODE` (and `$OVMF_VARS`), from the Homebrew qemu (`edk2-x86_64-code.fd` and `edk2-i386-vars.fd`) or from the Debian/Ubuntu package `ovmf` (`/usr/share/OVMF`); without it that part is skipped, and `CMP_REQUIRE=1` (the CI installs `ovmf`) turns that into a failure.

### AXE1 images

`copihue --flat 0x400000 --axe1 -o prog.axe prog.lap` writes the one-page file that `scripts/mkaxe.sh` of AtomicOS builds by hand: a 16-byte header, then the flat image unchanged. Like `--axe2` it needs `--flat 0x400000` exactly (`--axe1 images load at 0x400000`), is not combined with `--elf`, `--boot` or `--axe2`, and `-S` still stops at the assembly. All numbers are little-endian:

| offset | size | field |
|---|---|---|
| 0 | 4 | magic `AXE1` (`41 58 45 31`) |
| 4 | 4 | bytes of payload: the image after the header, 1 to 4080 |
| 8 | 8 | entry point: the virtual address of `_start` (`0x400000` for a plain program) |

The payload is byte for byte what `--flat 0x400000` writes: the text first, then the initialized data right behind it (no page of its own: AXE1 is one page, and the layout of `--axe2` is not applied), and the bss, which takes no bytes in the file. The program is loaded at `0x400000`; a one-page program finds its I/O at `0x401000`. The header has no memory size, so a bss relies on the loader giving a zeroed page, the same assumption a raw `--flat` image under `mkaxe.sh` already made; this is the loader's, not something the compiler checks.

Limits: the payload at most 4080 bytes (4096 minus the header), and the image plus its bss at most one page of 4096 bytes. Over either is an error and no output file is written: `--axe1: the image is 4116 bytes; an AXE1 program is one page, at most 4080 bytes after the 16-byte header (text 4116, data 0); drop an align(4096), make the code or the data smaller, or use --axe2 for more` (this is what an `align(4096) fn` or an `align(4096) let` produces), or `--axe1: the image with its bss is 5052 bytes; an AXE1 program is one page of 4096 bytes; make the globals without an initializer smaller, or use --axe2 for more` (until 0.45.29 both ended in `use --axe2 for more` alone). `_start` must be inside the text (`--axe1: the entry point _start (0x400014) is outside the text (0x400000 to 0x400014); move fn _start to .text (out of its section block)`, since 0.45.30 with the fix) and exist (`--flat needs a function named _start` otherwise), the text cannot be empty, and a named section other than `.text`, `.data` and `.bss`, or one with an `@` address, is refused as in `--axe2`. With `--sizes` the AXE1 build prints, after `text=`, `data=` and `bss=`, the payload, the memory size and the entry:

```
text=133
data=8
bss=12
image=144
memsize=156
entry=0x400000
```

`tests/axe1/page.lap` is that program (a `const`-sized array, an initialized and an uninitialized global). The suite checks the header field by field, that the payload is the raw `--flat` image, the full file against `tests/expected/axe1/page.hex`, `-O0` against `-O2`, and the five error cases (`err_big`, `err_bss`, `err_entry`, `err_section`, `err_nostart`). Nothing here loads the file in LapageriaOS; that was not tried.

### AXE2 images

`copihue --flat 0x400000 --axe2 -o prog.axe prog.lap` writes the file LapageriaOS loads: a 32-byte header, then the image. `--axe2` needs `--flat 0x400000` exactly (any other address is `--axe2 images load at 0x400000`), is not combined with `--elf` or `--boot`, and `-S` still stops at the assembly (with `.data` already on its own page). All numbers are little-endian:

| offset | size | field |
|---|---|---|
| 0 | 4 | magic `AXE2` (`41 58 45 32`) |
| 4 | 4 | bytes of image in the file (the bytes after the header), never less than the bytes of text |
| 8 | 8 | entry point: the virtual address of `_start` (`0x400000` for a plain program) |
| 16 | 4 | bytes of text: the text rounded up to whole 4096-byte pages |
| 20 | 4 | size in memory: from the load address to the end of the bss, never less than the image bytes |
| 24 | 8 | reserved, zero |

The layout in memory is the text first, the data starting at the page after the text (the compiler emits `section .data align=4096`), and the bss right after the data, with no bytes in the file: the loader zero-fills from the end of the file bytes to the memory size. The image in the file holds the text pages whole: in a program with data the bytes between the code and the data page are nasm's zero padding, and a program with no data (with or without a bss) has its code and then zeros up to the bytes of text, which is its whole image; its bss starts on the page after the text too. 0.45.27 and earlier wrote only the code of a program with no data, so the header said, for example, text 4096 with an image of 14 bytes, which the loader refuses (`image >= text` fails); since 0.45.28 that image is 4096. `align(4096) fn` is how code gets into a second text page. A function whose frame is 4096 bytes or more probes the stack page by page in its prologue (see Stack probing under Declarations), so a guard page under the stack of an AXE2 process is reached by a large frame instead of being stepped over. The header describes only `.text`, `.data` and `.bss`: any other named section, or an `@` load address, is `--axe2: section '.extra' is not allowed; an AXE2 image is .text, .data and .bss` (a section named `.text`, `.data` or `.bss` with no address is fine).

Limits (the loader's: 1 to 16 pages of 4096): the image in the file at most 65536 bytes, and the memory size at most 65536. Over either is an error (`--axe2: the image is 69632 bytes (17 pages); the limit is 65536 bytes (16 pages); drop an align(4096) that does not need a page of its own, make the code or the data smaller, or split the program` for 16 pages and 20 bytes of text with no data, the text padded to its pages; 0.45.27 said `65556 bytes`; or `--axe2: the image with its bss is 74096 bytes (19 pages); the limit is 65536 bytes (16 pages); make the globals without an initializer smaller, or split the program`). Since 0.45.30 the message says the fix; until 0.45.29 it ended at `(16 pages)`. The entry point `_start` must be inside the text (`--axe2: the entry point _start (0x401000) is outside the text (0x400000 to 0x400014); move fn _start to .text (out of its section block)`; it happens when `_start` is placed in another section such as `.data`), and the text cannot be empty. On any error no output file is written. With `--sizes` the AXE2 build also prints `text_bytes=`, `image=`, `memsize=` and `entry=0x...`:

```
text=4116
data=12
bss=72
text_bytes=8192
image=8204
memsize=8276
entry=0x400000
data_at=0x402000
bss_at=0x40200c
```

`data_at` and `bss_at` are the addresses where the `.data` and `.bss` sections start (the lines were added in 0.44.3; the first seven are unchanged). With them an `align(4096) let` can be checked without running the image (see Alignment).

`tests/axe2/layout.lap` is that program: `_start` at byte 0, `second()` aligned to the second page, a `let` array and scalar in the data, and a bss. The suite checks each header field, the page positions, and the full file against `tests/expected/axe2/layout.hex`, and the four error cases (`err_pages`, `err_bss`, `err_entry`, `err_section`).

A program with no data, `tests/axe2/nodata.lap` (`fn _start() -> i64 { return 42; }`), prints with `--sizes`:

```
text=20
data=0
bss=0
text_bytes=4096
image=4096
memsize=4096
entry=0x400000
data_at=0x401000
bss_at=0x401000
```

The suite checks those lines, the header (image 4096, text 4096), the file of 4128 bytes and that every byte after the 20 of code is zero; `tests/axe2/bss_only.lap` is the same with a bss (`memsize=4104`), and `tests/axe2/max_pages.lap` (sixteen text pages, no data) has an image of exactly 65536. `tests/memfix/kernel_axe2_load.lap` is a loader that QEMU runs with the file of each of the two at `0x100000` (`-device loader,force-raw=on`): it checks the header (magic, text in whole pages, image at least the text, memory size between the image and 16 pages, entry inside the text, reserved zero), copies the image to `0x400000`, zero-fills to the memory size and calls `_start`, which must give 42. With the files of 0.45.27 it stops at "image at least the text" (`FAIL03`). The `mkaxe.sh -a` of the system that loads these files is not in this repository and was not run.


## Boot sectors

`copihue --boot -o boot.bin file.lap` implies `--freestanding` and `org 0x7C00`. The output file is the sector image (`nasm -f bin`), not assembly and not an ELF. `-S` writes the assembly instead.

The file starts with `org 0x7C00` and the body. There is no leading `bits 64` and no `.data` or `.bss` section in front of the code: either one would move the entry off the first byte or assemble the prologue in the wrong mode. `_start` is emitted first and must be `bits 16 naked fn`. A missing `_start` is `--boot needs a function named _start (the entry point)`. A `_start` that is not `bits 16 naked fn` is `--boot _start must be 'bits 16 naked fn' (real mode, no 64-bit frame)`. A `section` around `_start` is opened before the function. An empty default `.text` before that section adds no bytes, so the entry stays at the first byte of the file. The pad is then written back into `_start`'s section, after its end label.

`data` blocks stay in source order after `_start`, still in the text stream, so labels such as `dd gdt` resolve. The compiler then appends:

```
times 510-($-$$) db 0
dw 0xAA55
```

Those two lines are emitted after `bits 64`. `dw` does not depend on the bit mode. Leaving them under `bits 16`, next to a 64-bit prologue, is what makes nasm report `instruction not supported in 16-bit mode`. The code and the data must fit in 510 bytes; the image is then exactly 512 bytes and the last two are `55 aa`. Put constants in `data`. Since 0.45.38 more than 510 bytes is a compiler error, measured before the pad: `copihue: error: --boot: the code of the sector is 552 bytes, and a boot sector holds 510 in front of its signature (0xAA55); move code into a second stage that the sector loads` (`tests/boot/refuse/code_510.lap`; before, nasm's `TIMES value -42 is negative` and `assembler (nasm) failed`, which named an `asm` if the program had one).

There is no data section: a global outside a section and a string literal have no bytes in the sector. Since 0.45.37 each is an error (before, nasm refused the sector with `symbol `count' not defined`, finding 132). `bootbad.lap`:

```copihue
let count: u16;

bits 16 naked fn _start() {
    count = 67;
    outb(0x3F8, count);
    hlt();
}
```

```
bootbad.lap:1:5: error: --boot writes no data section, so global 'count' would not exist; declare it in the section of _start: section ".boot" @ 0x7C00 { let count ... }
      1 | let count: u16;
        |     ^
1 error, compilation failed
```

Fix: the global inside the section of `_start`, where it takes 8 zero bytes of the sector (nasm warns `uninitialized space declared in .boot section: zeroing`). `bootok.lap` writes `CO` to COM1:

```copihue
section ".boot" @ 0x7C00 {
    let count: u16;

    bits 16 naked fn _start() {
        count = 67;
        outb(0x3F8, count);
        outb(0x3F8, count + 12);
        outb(0xF4, 0);
        hlt();
    }
}
```

A string literal is `--boot writes no data section, so this string literal would not exist; put its bytes in a data block (data msg { db 104, 105, 0; }) and use &msg`. Tests: `tests/errors/boot_data.lap`, `tests/boot/section_let.lap`.

**One sector (0.45.38).** `--boot` writes the section of `_start`, from its first byte, padded to 510 bytes, and the signature. nasm `-f bin` puts `.text` first and any other section after it, so a function, a `data` block or a global in a section other than `_start`'s landed in front of the entry or past the signature: with `_start` in `section ".boot"` and a `data` block outside it, 0.45.37 wrote a 515-byte file whose first bytes were the data, and in QEMU that sector wrote nothing (finding 133). Now each is an error, also with `-S`. `bootsecbad.lap`:

```copihue
data msg {
    db 79, 75, 0;
}

section ".boot" @ 0x7C00 {
    bits 16 naked fn _start() {
        let p: *u8 = &msg as *u8;
        outb(0x3F8, *p);
        outb(0xF4, 0);
        hlt();
    }
}
```

```
bootsecbad.lap:1:6: error: --boot writes one sector, the section of _start (section ".boot"); data block 'msg' is in section '.text', which would land outside it, in front of _start or past the signature; move it into the section of _start
      1 | data msg {
        |      ^
1 error, compilation failed
```

Fix: the `data` block inside `section ".boot" @ 0x7C00 { ... }`, as in `accok.lap` above, which boots and writes `OK`. With `_start` outside any section block the sector is the default `.text`, and a section block is the error (`... the section of _start (the default .text, outside any section block); data block 'more' is in section '.extra', ...`). A section that `asm("section ...")` opens is seen when the sector is built: `copihue: error: --boot: the sector is 515 bytes, not 512: bytes outside the section of _start are in front of the entry or past the signature; keep every byte in the section of _start` (`tests/boot/refuse/asm_section.lap`). No program of this repository that built with `--boot` changes (584 programs of 0.45.37, 16 sectors). Tests: `tests/errors/boot_section.lap`, `boot_section_after.lap`, `tests/boot/refuse/*.lap` (section 5b of `tests/run_tests.sh`).

`tests/boot/boot_sector.lap` prints `Copihue` with BIOS teletype (`int(0x10)`, AH=`0x0E`) and far-jumps to a 32-bit stub that writes `COPIHUE` to port `0x3F8`. The sector installs its own GDT: selector `0x08` is 32-bit code and `0x10` is data, both base 0. That is not the AtomicOS loader GDT (`0x18` is 64-bit code there). The far jump is the 16-bit form `EA ip16 sel`; with `org 0x7C00` the IP is the label's low 16 bits, and the protected-mode segment has base 0, so execution continues at that linear address. `tests/boot/jmp_sp.lap` stays in real mode: it sets `ds`, `es`, `ss`, and `sp`, jumps to a label, and writes `COPIHUE`. `tests/boot/call16.lap` calls another `bits 16` function, sets `bp` and `bx`, and `jmp word [land]` continues at `hue`. `tests/boot/call32.lap` enters protected mode, calls a `bits 32` function through `eax`, and `jmp dword [land]` continues at `hue`. `jmp 0x8200` is assembled after the halt loop and is not taken. Those sectors do not enter long mode. A page table is larger than the free space in the sector; it has to be written at some other physical address. `tests/usermode` is the image that does: its sector loads a kernel at `0x8000`, and that kernel's `bits 32 naked fn _start` builds the page tables and far-jumps to 64-bit code.

The regression suite compares the hexdump at `-O0` and `-O2`. When `qemu-system-x86_64` is on `PATH`, it boots the image (`-display none -boot a`, floppy, raw) and requires `COPIHUE` on COM1. That check is skipped, not failed, when QEMU is absent. CI installs the `qemu-system-x86` package.

## Known limitations

- `i64` and `u64` arithmetic is 64-bit two's complement and wraps; a `u64` is unsigned in `>>`, `/`, `%` and the ordered comparisons (see Types), and so is a pointer in the ordered comparisons (0.45.40) and in `>>` (0.45.41); mixed with a signed operand there, it is an error (see Operators). `-x` and `~x` of a `u64` are a `u64` (0.45.41). Hosted `-O2` keeps every such operation unsigned: before 0.45.41 the early return of `if (a < b) { return a; }` as a function's first statement compared two `u64` or two pointers with `jl`/`jg`, and the folded sum of `while (i < N)` with a `u64` `i` counted with `i64` values (findings 150 and 151; `tests/lang/u64_o2_shapes.lap`). A shift count that is not a constant is taken modulo 64 (32 in `bits 16`/`bits 32`), as the instruction does; a constant one outside that range is an error (see Operators). `u8`, `u16`, `u32`, `i8`, `i16`, and `i32` truncate after the operator, as described under Type checking. Pointer indexing is not bounds-checked. A `[]T` index is, in hosted code; `s.ptr[i]` and `unsafe` are not. A `vec` index checks the length the same way. `vec T` is a hosted local, not a parameter, a return, a global, or a struct field. Its element is an integer, a pointer, or a struct. An enum is not a `vec` element. `let s: []T = v` and `for x in v` copy the pointer and the length and do not own the buffer. `own *T` is a hosted local, a hosted parameter, or a hosted return. It is not copied or reassigned. Returning it from `-> own *T`, or passing it to an `own *T` parameter, moves it and stores null. Passing it to `*T` does not. An untyped parameter is not inferred from an index or a dereference. A drop placed after an explicit `return` is still emitted and is not executed.
- An `enum` is a tag `i64` and a payload of integers and pointers. It can be returned (hidden pointer in `rdi`), passed by value, stored in a global or a struct field, and matched with `_` or a block arm. It is not an element of a slice, an array, or a `vec`. `match` of a call, a constructor, or `*p` of the enum still needs a local. There is no `|` pattern, no guard, and no named field. `bits 16`, `bits 32`, `naked`, and a `module` reject the value. A literal arm is `i64`. Without `_`, the corrupt-tag path is `ud2`. Hosted `-O2` compares the tag once from `rbx`. A generic enum whose substituted field stays an integer or a pointer is `enum Option<T>` (see Traits). A field that becomes a struct is rejected. `enum Result<T, E> { Ok(T), Err(E) }` is that enum, written by the program. `expr?` is the match that returns `Err` early (see Errors). An arm block may `return` instead of yielding a value. See Enums.
- A generic function or struct is one monomorphized copy per used combination of integer, pointer, or struct arguments. The copy is an ordinary function or struct. A trait bound (`T: Ord`) is checked on that copy and the call is the impl symbol. There is no vtable (see Traits). An operation with no trait is still `cannot apply '+' to 'Point' in 'add<Point>'`. A type argument cannot be an enum, a slice, an array, a `vec`, or `own *T`. Two `-c` objects that emit the same copy still collide at `ld`. `vec` is not a generic type. `enum Option<T>` is one test, not a rewrite of every `Option`. `Result<T, E>` is a user enum on the same copy, and `?` does not convert `E`. See Generics, Traits, and Errors.
- Direct calls check the function name, the argument count, and argument types. Assignments and integer or pointer returns are checked. Indirect calls are not. `*i8` and `*u8` match. An integer literal converts to any pointer; a variable does not, without `as`.
- `&P { ... }` and the locals of a function live until it returns: `return` of a pointer into the frame, directly or through a local that holds one there, is an error (0.45.5; see Returning a pointer into the frame), and so is `&P { ... }` in a loop (0.45.3) and a store of one in a global or through a pointer a parameter or a global gives (0.45.17, outside `main`, `_start` and a function that never returns; see Storing a pointer into the frame). Since 0.45.18 it also follows a local pointer that comes from a parameter or a global, a call to a function that keeps or returns its argument, and arithmetic (`q + 8`, `&q[i]`, `&q.f`, `s.ptr`); since 0.45.19 a method, a generic, a function that stores one parameter through another, and the order of a block (`q = &t; q = &g; return q` compiles; a loop or a branch is still judged by every assignment). An indirect call and the other forms listed under Storing a pointer into the frame are still not followed. A statement that is an expression is evaluated, operands and calls, since 0.45.18, and is an error since 0.45.25 unless it is written `let _ = e;` (see Expression statements). A struct is not a number and two structs are not compared with `==` (0.45.17), and a call that drops an enum is an error (a Result since 0.45.17, any enum since 0.45.25; see A discarded enum). The index of a local array (the store `a[i] = v` of an integer or a pointer since 0.45.7), of a `[T; N]` field (0.45.4) and of a global array (0.45.6) is checked against `N`. A constant index out of range is a compile error in a store, a read and `&` of any of them, also in `unsafe` and without `--checked` (a read or `&a[3]` of a local array since 0.45.8; before, it was checked when the program ran); a constant in range has no check at run time. An array of length 0 (`[T; 0]`, local, global or field) is a compile error (0.45.8). `a[i] += v` and `a[i]++` are refused (compound assignment applies to a variable only); write `a[i] = a[i] + v`. An array literal with more values than `N` is an error, global (since 0.45.16) or local; with fewer, the rest is 0 in both (a local since 0.45.17). An untyped `let u = e` of a struct other than a call or a literal is an error that asks for the type (0.45.5); a literal or a call given to a `let` or a variable of another type is an error since 0.45.6 (see Struct values).
- Struct fields use their real width. Ordinary structs add natural alignment; `packed struct` does not, unless `align(N)` says so. `align(N)` is a power of two from 1 to 4096 on a struct, a field, or a global. A frame slot is aligned to at most 16, so a local, a parameter copy or a temporary of a type that asks for more is an error (0.45.26). An array field is `N * sizeof(T)` or a compile error. `sizeof` and `offsetof` are compile-time integers. A narrow integer operator truncates to that type; `i64` and `u64` stay 64-bit. Scalar locals and globals still occupy 8-byte slots. Struct assignment copies the whole value; it does not assign field by field in the source. Nested fields (`r.b.x`) use the real offset.
- `str` is `[]u8`: a pointer and a length, 16 bytes. A literal is that slice only in a `str` or `[]u8` destination. `a == b` compares the bytes. `s[i..j]` is a local slice. `print(s)` is `write` of the pointer and the length, with no libc. There is no UTF-8, no heap string, and no returning a `str`. An enum field cannot be a `str`. See Strings.
- Indexing a local array in hosted mode inserts a bounds check that exits the process; `&a[i]` of a local array is checked the same way, against the declared length (0.45.1). Since 0.45.2 that length is also the bound of an array of structs (it was the count of 8-byte slots), and a store to a field of an element (`a[i].x = v`) is checked like the read; since 0.45.7 so is the store `a[i] = v` of an integer or a pointer, which before was not checked in any mode. A constant index has no check at run time: in range it is not needed, out of range it is a compile error (0.45.8). Every check shares one copy of its text, `Array bounds error`, per program or `-c` object (0.45.8; before, one copy per check). The time the checks cost is not measured yet; the method and the sizes are in [BENCH_BOUNDS.md](BENCH_BOUNDS.md). `--freestanding`, `--flat`, and `--boot` omit that check unless `--checked`. `unsafe { a[i] }` omits it. `for i in 0..N` omits it when the array has at least `N` elements, including under `--checked`. `bits 16` and `bits 32` do not insert it. Pointer indexing is never checked. A slice `s[i]` is checked in hosted code and writes `index out of range` before exiting with code 1. `--freestanding`, `--flat`, and `--boot` omit that check unless `--checked`. `unsafe { s[i] }` and `s.ptr[i]` omit it in every mode. `for x in s` and `for i in 0..s.len` omit it when the bound is the loop itself.
- Several files on one command, and `import`, are one assembly unit and one object. Modules, `pub`, and `mod__item` are described under Modules. `-c` writes one relocatable object for that unit; `ld` links objects and there is no libc. `bits 16` and `bits 32` exist only as naked functions. A scalar or pointer `let` there is a slot in the image; an array or a struct local is rejected. Named registers are readable and writable only inside `naked`. `bx`, `bp`, `ebx`, `ebp`, `esi`, and `edi` are naked lvalues in `bits 16` and `bits 32`, and rejected in 64-bit code. An `interrupt fn` cannot name `rbp`; it receives a pointer to the CPU frame instead. `save_context` / `restore_context` capture `rsp`, `rbp`, the callee-saved registers, and a resume address without naming those registers. Integer expressions in `bits 16` and `bits 32` use `eax`. A call in those modes uses the naked parameter registers (`ax`/`cx`/`dx`/`si` or `eax`/`ecx`/`edx`/`esi`), at most four, and only a callee of the same bits mode. `jmp reg` and `jmp [name]` are naked-only. The hosted suite assembles `iretq`, `sysret`, `ltr`, and the 64-bit control-register moves and does not execute them; it does execute `cpuid` and `int_carry`. The multi-file tests run as a Linux process. `tests/lang/context.lap` runs the framed switch as a Linux process. `tests/ctx` runs a `#PF` handler and an IRQ handler that rewrite the frame, under QEMU. The boot-sector tests execute real mode and protected mode under QEMU, including `lgdt(&gdtr)`, `write_cr0`, `if carry`, and `outb` on `tests/boot/realmode_builtins.lap`, `ds = 0` plus a local on `tests/boot/seg_local.lap`, and `sp` plus `jmp` on `tests/boot/jmp_sp.lap`. `tests/boot/call16.lap` and `tests/boot/call32.lap` call another function and jump through memory. `tests/boot/rax_keep.lap` executes the `ax` compare and the immediate store under QEMU. `tests/boot/edx_keep.lap` executes `idiv`, a `u32` `div`, a store through `bp+di`, and `lgdt` of a register under QEMU. `tests/freestanding/edx_keep.lap` assembles the remainder, a zero divisor, `lidt`, `invlpg`, and the `bits 32` forms, and is not booted. `tests/freestanding/rax_branch.lap` assembles `syscall`, `while (rax == 0)`, and `let r = syscall(8)`, and is not booted. `tests/freestanding/bits32_regs.lap` assembles `write_cr4`, `rdmsr` / `wrmsr`, and `cpuid` in `bits 32` and is not booted. `tests/freestanding/naked_local.lap` assembles the slot and the segment write and is not booted. `tests/freestanding/naked_regs.lap` assembles the named registers, the sized store, `jmp 0x8200`, and `far_jump` / `retfq`, and is not booted. `tests/freestanding/insns.lap` assembles `lodsb`, `rep stos`, `push`/`pop`, `syscall`, and a load of `__syscall_rsp`, and is not booted. `tests/freestanding/jmp_call.lap` assembles the indirect jump, the bits 16/32 call, and `syscall` with arguments, and is not booted. `tests/freestanding/sections.lap` assembles a named section, `vstart`, and `section_start` / `section_end`, and is not booted. `tests/boot/stc_carry.lap` executes `stc` and `if carry` under QEMU. `tests/boot/section.lap` executes one named section at `0x7C00` under QEMU. `tests/lang/naked_param.lap` runs the 64-bit register parameters. `tests/lang/extern_data.lap` runs a load of an `extern` qword. `tests/link` links two hosted `-c` objects and runs them, and links two freestanding `bits 32` objects that QEMU boots. `tests/usermode` executes long mode, `ltr`, the syscall MSRs, `iretq` to ring 3, `syscall`/`sysret`, and `iretq` from an interrupt, also under QEMU.
- `syscall fn` does not program `STAR`, `LSTAR`, `SFMASK`, or `EFER`, and it does not emit `swapgs`. The kernel does that with `wrmsr` and `asm`. The `syscall` stack is `set_syscall_stack`, not `TSS.rsp0`. `volatile` is per access, as described above. It is not a memory model by itself; the atomic builtins are the protocol, and they are 64-bit only. `thread_spawn` is a Linux `clone` of one function with a caller-provided stack. It is not a pool, and it is not available in freestanding code. `let volatile` on a local scalar keeps the stack slot at hosted `-O2`.
