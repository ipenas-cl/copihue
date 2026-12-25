<p align="center"><img src="docs/brand/pixel/copihue-pixel-wordmark-dark.png" alt="Copihue" width="420"></p>

<h1 align="center">Copihue</h1>

<p align="center">
<a href="https://github.com/ipenas-cl/copihue/actions/workflows/ci.yml"><img src="https://github.com/ipenas-cl/copihue/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
<a href="https://github.com/ipenas-cl/copihue/releases/latest"><img src="https://img.shields.io/github/v/release/ipenas-cl/copihue" alt="Release"></a>
<a href="LICENSE"><img src="https://img.shields.io/github/license/ipenas-cl/copihue" alt="License"></a>
</p>

A systems programming language with its own compiler, written in C with an x86-64 NASM back end. It produces Linux x86-64 ELF executables **with no libc and no runtime**, and it can also produce freestanding code for kernels and boot sectors. *Formerly Chronos.*

Current version: **0.45.53** (`compiler/bootstrap-c/copihue.c`, `LANG_VERSION`). Release notes are in [CHANGELOG.md](CHANGELOG.md).

> **Status: not production-ready.** It is a tested compiler for a small but real language. Memory safety is partial (checked slices and indexes, `own *T` moves) and there is no borrow checker: a `vec` slice can dangle after a push. Linux x86-64 only. The goal is a language that beats C++, Rust and OCaml; today it does not, and the numbers below say where it stands.

## Install

Requirements: Linux x86-64, `gcc`, `make`. Building a program, or a `-c` object, needs no `nasm` and no `ld`: the compiler writes the ELF file itself. `nasm` and `ld` (binutils) are needed for a program with `asm("...")` or a `naked`, `interrupt` or `syscall` function, for `--freestanding -c`, `--flat` and `--boot`, for `--nasm`, and by `make test`.

```bash
sudo apt-get install -y gcc make nasm binutils
git clone https://github.com/ipenas-cl/copihue.git && cd copihue
make            # builds ./copihue
make test       # regression suite
make install    # to ~/.local/bin (PREFIX=/usr/local to change)
```

## Hello world

```bash
cat > hello.lap <<'LAP'
fn main() -> i32 {
    println("Hello, Copihue!");
    print_int(6 * 7);
    println("");
    return 0;
}
LAP
copihue hello.lap -o hello && ./hello
# Hello, Copihue!
# 42
```

```
copihue [-O0|-O1|-O2] [-o out] [-S] [-c] [--nasm | --native] [--freestanding | --flat ADDR [--pic | --axe1 | --axe2] [--sizes] | --boot | --pe-efi] [-v] file.lap [more.lap ...]
```

`-S` writes NASM assembly only. `-c` writes one ELF64 relocatable object (link with `ld` or `gcc`). `--freestanding`, `--flat` and `--boot` are for kernels (see [docs/KERNELS.md](docs/KERNELS.md)). `--flat 0x400000 --axe1` writes the one-page AXE1 file (16-byte header plus image) and `--flat 0x400000 --axe2` the AXE2 file (32-byte header plus image, data on the page after the text) and `--sizes` prints the text, data and bss sizes; `align(4096) fn f() { ... }` puts a function on a page boundary (see [docs/REFERENCE.md](docs/REFERENCE.md), "AXE2 images" and "Alignment"). The value returned by `main` is the exit code.

**The compiler writes the ELF itself.** A hosted program, and a `-c` object, is assembled by the compiler's own assembler and ELF writer (`compiler/native`): no `nasm`, no `ld`, and no `output.asm` or `output.o` left on disk (the assembly goes from memory to the assembler; `-S` is still the way to see it). The executable carries `.symtab`, `.strtab` and `.shstrtab` with minimal section headers, so `readelf -S -s` and `objdump -d` show the functions and data labels by name. A program the built-in assembler does not take (`asm("...")`, a `naked`, `interrupt` or `syscall` function, a function with `bits 16` or `bits 32`) is built with `nasm` and `ld` instead, and the compiler says so on stderr: `copihue: warning: the built-in assembler does not take this program (line 5: asm("...") (user assembly)); falling back to nasm and ld`. `--freestanding -c` is `nasm`'s too, without a warning.

- `--nasm` always uses `nasm -f elf64` and `ld`, as before the built-in back end. Since 0.45.16 it leaves only the output: the assembly and the object live in a directory of the compilation (below); `-S` writes the assembly.
- `--native` is the default, but strict: it refuses what the built-in assembler does not take (the error names the construct and its line) instead of falling back. It is accepted with `-c`; with `-S`, `--freestanding`, `--flat`, `--boot` or `--elf` it is an error. Scripts that pass `--native` keep working.
- `--native` and `--nasm` cannot be combined.

The `-c` object is `ET_REL` with `.text`, `.rodata`, `.data`, `.bss` (those it has), `.rela.*`, `.symtab`, `.strtab` and `.shstrtab`; `extern` names are undefined global symbols. It is compared with `nasm -f elf64`'s object of the same text in `make native-test` (bytes, relocations, symbols) and, on Linux, linked and run with `ld` and `gcc`. It carries no `.note.GNU-stack` section, like `nasm`'s. Status and what is verified: [docs/DESIGN_NATIVE.md](docs/DESIGN_NATIVE.md).

## What the language has

Two levels of syntax. The **easy level** lets the compiler decide: an omitted parameter type or `->` is `i64`, `let x = e` infers the type, `vec T` grows by itself and frees at the end of the block, `own *T` is an owning pointer that moves on `return` or when passed on. The **explicit level** gives the developer the width of every integer, `*volatile T`, `align(N)`, `packed struct`, atomics, `naked` and `interrupt` functions, and named sections (`section "name" @ addr`). Design: [docs/DESIGN_TWO_LEVELS.md](docs/DESIGN_TWO_LEVELS.md).

- Integers `i8` to `i64` and `u8` to `u64`, with arithmetic at the width of the type, and checked assignments (a wider value needs `as`). Narrow arithmetic given to a wider destination (a store, an argument, a `return`) is computed at that width, and a comparison computes it at 64 bits or asks which width is meant (0.45.13, below). An element and `*p` read the width and sign of their type (0.45.13, 0.45.14).
- Microsoft x64 convention (0.44.6), to call the UEFI firmware or be called by it: `ms64 fn f(...)` defines or declares a function that receives `rcx, rdx, r8, r9` and the stack above 32 bytes of shadow space and keeps `rdi`, `rsi`, `rbx`; `let f: ms64 fn = ...;` (also a global and a parameter) is a function address whose calls pass `rcx, rdx, r8, r9`, then `[rsp+32]`, `[rsp+40]`, ..., reserve the shadow space, and align `rsp` to 16 at the `call`. Integers and pointers only (a struct, a slice, or an enum is an error). `naked ms64 fn` is an assembly routine with that convention. Hosted, `--nasm`, `--freestanding`, `--flat`, `-O0` and `-O2`. See the [reference](docs/REFERENCE.md#microsoft-x64-convention-ms64).
- Position-independent flat images (0.44.7), for a UEFI stub that the firmware loads at an address unknown at build time: `copihue --flat 0x1000 --pic` reaches globals, strings, `data` blocks and function addresses (`&f`, `ms64 fn` included) relative to RIP (`lea reg, [rel label]`, `default rel`), so the same bytes run at any address. `&block`, `&global` and `&local` (an output parameter) work in it. What would need a relocation (a global that holds the address of a string or of another global, `dd label` in a `data` block, a `bits 16/32` function, `section ... @ addr`, a label used as an immediate in `asm()`) is an error with its line and column. `--pic` needs `--flat` and cannot be combined with `--boot`, `--elf`, `--axe1` or `--axe2`. See the [reference](docs/REFERENCE.md#position-independent-images---pic).
- UEFI applications (0.44.8): `copihue --pe-efi -o BOOTX64.EFI app.lap` writes a PE32+ file (x86-64, subsystem 10 EFI application, `.text`, `.data`, `.bss` and `.reloc` on their own pages) that the firmware loads and runs; it replaces the hand-written PE header around a `--flat 0x1000` stub. It is `--flat 0x1000 --pic` plus the header, so the `--pic` rules apply, and the entry is `ms64 fn _start(image: i64, st: *u64) -> i64` (`rcx` the image handle, `rdx` the system table; the result is the EFI_STATUS). Refused with `--flat`, `--boot`, `--elf`, `--axe1`, `--axe2`, `-c`, `--sizes` and `--native`; `-S` writes the assembly. Checked by a C reader of the headers, by 17 broken-on-purpose headers, and by QEMU with OVMF. See the [reference](docs/REFERENCE.md#uefi-applications---pe-efi).
- Assignment targets: a store is never dropped in silence. `mem(8)[0] = 5;` with `fn mem(off: i64) -> *volatile u32` stores four bytes, volatile, through the pointer the call returns, as it would through a pointer variable; `f(x) = 5`, `3 = x`, `-x = 5` and the like are compile errors with the line. A store into a wider field or element computes `a + b` at the destination's width ([REFERENCE](docs/REFERENCE.md), Assignment targets).
- Values that were wrong in silence (0.45.25): a call statement that drops any enum is an error (`look(5);`; before, only an enum with `Ok` and `Err`), and so is a statement that only computes a value (`x == 1;`, which almost always meant `x = 1;`, or a `for` step `i + 1`); `let _ = e;` drops a value on purpose. Every frame slot is whole qwords, so a local after a struct of 17 or 3 bytes stays 8-aligned (an atomic on it is one access), and a local of an `align(16)` type starts 16-aligned. A `syscall fn` clears the general registers it does not return before `sysret` (not the `xmm` registers; ring 3 got its arguments and the address of a local of the kernel's stack). The address of a function that returns an enum, a struct or a slice is an error (a call through the pointer made it write where its first argument pointed) (below).
- Values that were wrong in silence (0.45.26): a local, a parameter copy or a temporary of a type that asks for more than `align(16)` is an error (the frame is 16-aligned, so it was not), and an array local of an `align(16)` type starts 16-aligned. The compiler emits no `xmm` instruction in a `syscall fn` or `interrupt fn` (hosted `-O2` byte loops left kernel bytes there); their epilogue does **not** clear the `xmm` registers, so a value the body writes there with its own `asm` reaches ring 3 or the interrupted code (below). `let r = f();` of an enum with `r` never read is an error, and `let m = k.get();` of a method that returns an enum is that enum (it was the address of a temporary, so `match m` reached `ud2`). The address of a `syscall` or `interrupt` function may go to an IDT gate or an MSR, not where it could be called, and an `interrupt fn` cannot be called (below).
- Values that were wrong in silence (0.45.27): `q - k` of a frame address and any `k` that is not an address (a global, a field, a call) is followed by the frame check; an `asm` that reads `rbp` or `rsp`, one that moves data in a function that takes an address of its frame, and a frame address passed to a function with such an `asm` are errors (the check does not read assembly); an integer field of a struct passed by value brings what the caller put there; a struct passed to a call through a function pointer is a struct used as a number, an error. Allowed now: `gx = mk(&t, 0).v` when `mk` puts `&t` in another field, and `let s = k.nm();` of a function, a method or a generic that returns a slice, which is that slice (below).
- AXE2 files of a program without `.data` (0.45.28): the image in the file holds the text pages whole (the code, then zeros up to `text_bytes`); 0.45.27 wrote only the code, so the header said text 4096 with an image of 14 bytes and the loader refused the file (below).
- Values that were wrong in silence (0.45.29): an enum a call returns, kept in a local or in a field of a struct local, is an error when no path reads that value before it is written again, hidden by another `let` of its name, or out of scope (`let r = look(1); r = look(5);`, the last `r = look(5);` of a function, `h.e = look(5);` never read); an untyped array literal whose elements are matches that bind stored them at an offset read from freed compiler memory. Allowed now: an integer field of the struct a function returns that holds no part of what it read through a parameter (`gx = mkr(&q, 7).v`), and a struct whose pointer field holds a frame address, passed to a function that keeps or gives back only its integer fields (`fn keepv(b: S) { gx = b.v; }`) (below).
- Values that were wrong in silence (0.45.30): the same rule for an enum kept in a field of a field or in an element in the frame (`h.s.e = look(5);`, `a[i].e = look(5);` that no path reads), which 0.45.29 counted as read. `--flat` writes `default abs` (nasm 3.02 warned on every absolute address; the bytes are the same). The errors of a function come in the order of its lines, and the frame and `--axe1`/`--axe2` messages say more exactly what is kept and how to fix it (below).
- Values that were wrong in silence (0.45.31): an enum stored through a local pointer that stands for a struct local (`let p: *H = &h; p.e = look(5);`) and that no path reads is an error, as `h.e = look(5);` is; 0.45.30 counted a store through a pointer as read. Allowed now: a pointer field of a local struct read while another field holds a frame address (`s.q = &t; gp = s.p;`, `keepp(s.p)`), and a struct passed to a function that keeps or gives back only the fields that are not integers while an integer field holds one. `--freestanding` writes `default abs` too (the bytes are the same), and the errors of the whole program come in the order of its lines, also with `--flat`, which generates `_start` first (below).
- Values that were wrong in silence (0.45.32): an enum stored through a pointer copied from one that stands for a struct local (`let q = p; q.e = look(5);`), or through a pointer parameter and written again before anything can read it, is an error when no path reads it; a frame address kept by a `main` that the program calls, or set in a global and cleared before the return in a program with another thread or an interrupt function, is refused; `malloc` and `vec_push` take any negative result of `mmap` as a failure (0.45.31 wrote the size header to the address `-errno` and died); and the built-in assembler sizes a `[rel L]` with `L` further down as nasm 2.16 does in its first pass (below).
- Values that were wrong in silence (0.45.33): an enum stored outside the frame and written again before anything can read it is an error, also through a pointer field of a struct of the frame (`h.p.e`), a slice (`xs[0].e`), a local pointer of another origin (`let p = h.p;`, `let p = &gs;`) and in a global (`gs.e`, `gl = look(5);`), which 0.45.32 counted as read; a frame address set in a global and cleared before the return is refused in a program that takes the address of a `naked` function (it may be an interrupt handler). Allowed now: `==` on `str` in a function with more than 128 `str` names (below).
- Values that were wrong in silence (0.45.34): `*h.p = t` (a struct through a pointer that is not a name) stored the address of `t` in the first field; it copies the struct now, as `*p = t` does. A frame address set in a global and cleared before the return is refused in a program where an `asm` or `label_addr` loads the address of a `naked` function (`push isr`, `mov rax, isr`, `lea rax, [rel isr]`), as with `&isr`; and an enum written again at the same variable index (`xs[i].e = look(5); xs[i].e = Look::Near;`, `i` not assigned in between), or replaced by `*p = t`, is an error when no path reads it (below).
- Values that were wrong in silence (0.45.35): a frame address stored through the pointer a call gives back (`slot().p = &x`, `*getpp() = &x`, `*(malloc(16) as **i64) = &x`) is refused when the call may give back something that is not one of its arguments, as through a global; 0.45.34 compiled it and the pointer was left to a dead frame. Allowed now: a whole struct stored through an index of a pointer that is not a name or through a call (`h.p[i] = t`, `*getp() = t`, `getp()[i] = t`), the same copy as `*h.p = t`. In `bits 16` and `bits 32` every whole-struct copy is an error with what to write instead (0.45.34 refused only `*h.p = t`; the other forms reached nasm as 64-bit instructions) (below).
- Values that were wrong in silence (0.45.36): `*e = v` through a typed pointer that is not a bare name (`*(q + 1) = v`, `*h.p = v`, `**pp = v`) stored 8 bytes whatever the pointee; it stores the pointee's width now, as the read does. In `bits 16`/`bits 32` a global, a field, an element and `*p` are read and stored with `eax` at their width (they were 64-bit code that nasm refused); an 8-byte integer, a variable index and a store that would overwrite the first parameter in `eax` are errors that say what to write. A `*volatile T` field keeps its mark. A frame address stored through a pointer of a struct a call returns (`mk().p.x = &y`) or through a local that holds what a call gives back (`let p = getp(); p.x = &y;`) is refused as through the call. An `i16` parameter of a `bits 16` function is read with its sign, and a naked pointer parameter is its register (it was `[rbp0]`) (below).
- Values that were wrong in silence (0.45.37): a `u8`, `i8`, `u16`, `i16`, `u32` or `i32` local, parameter or global whose address is taken is read at its width (a store through `&x` writes only those bytes, and the whole 8-byte slot kept the old high bytes: `*(&x) = -2` with `x: i8` read 254). An atomic on a `*volatile i32` gives back the value with its sign (it was zero-extended: -5 read 4294967291). `compare_exchange` on a 32-bit cell assembles (it emitted `pop eax`), and `--boot` says where a global or a string goes instead of leaving nasm a `symbol not defined` (below).
- Values that were wrong in silence (0.45.38): in `bits 16`/`bits 32` the first parameter of a naked function lives in `ax`/`eax`, and a read after code that overwrote it read that code's value (`*p = 90; o = *p;` read the address 90); now it is an error that names the line and says to copy the parameter to a local. A `return;` in a naked function is the one `ret` (it zeroed `rax`). A decimal literal that does not fit in `i64`, or any literal past 64 bits, is an error (`99999999999999999999` was -1). `--boot` refuses a sector that is not one: something outside the section of `_start`, or more than 510 bytes of code (below).
- Values that were wrong in silence (0.45.39): a `u64` is unsigned in `>>`, `/`, `%` and `<`/`>` (it used the signed instructions: `(-1 as u64) >> 60` was -1, `/ 2` was 0). In a naked function, reading the accumulator by name (`rax`, `eax`, `ax`, `al`, `ah`) or a bare `syscall()` after code that overwrote it is an error that names the line (`rax = 24; if (n == 0) {...} rax = rax + 1;` gave `n + 1`). A field of a struct literal and an element of a local array literal take only a value that fits (`P { a: 300 }` with `a: u8` stored 44). A shift by a constant count outside 0..63 is an error (`1 << 64` was 1 at run time and 0 as a `const`), and `9223372036854775808` without a minus sign too. A `u64` takes `0xFFFFFFFFFFFFFFFF` (below).
- Values that were wrong in silence (0.45.40): an ordered comparison with a pointer is unsigned (`p < q` used the signed jumps, so an address of 2^63 or more, in a higher-half kernel, was below a low one). An operation on a literal of 2^63 or more is a `u64` operation, also between two literals and in a constant (`0xFFFFFFFFFFFFFFFF / 3` was 0, `1 < 0xFFFFFFFFFFFFFFFF` false). A `u64` or a pointer with a signed value that can be negative under `/`, `%` or `<`/`>` is an error that says which conversion to write (the unsigned instruction read -3 as 2^64 - 3). In a naked loop, a read of the accumulator after the same turn put a new value there is no longer refused. Messages say what to write for a literal out of range, a wider integer, `push`/`pop` of a register of another mode, and `x >>= 1` (not an operator).
- Values that were wrong in silence (0.45.41): `-x` and `~x` of a `u64` are a `u64` (they were an `i64`, so `(-x) >> 60` of 2^63 was -8). `>>` of a pointer is unsigned, and in `bits 16`/`bits 32` so are `/` and `%` of one (`p >> 60` of an upper-half address was -1). `div_raw` and `rem_raw` divide as `/` and `%` do (they were `idiv` for a `u64`). Hosted `-O2` no longer compares two `u64` or two pointers with signed jumps in the early return of `if (a < b) { return a; }`, and no longer folds or shortens a loop whose `u64` comparison is unsigned. `-p[1]` is `-(p[1])` (it was refused as `(-p)[1]`), and a message writes a call with its arguments (below).
- Values that were wrong in silence (0.45.42): an integer computed from a pointer (`p | 1`, `p & k`, `p * 2`, `p << 1`, `0 - p`, `-p`, `~p`) is a `u64`, so a shift, a division or an ordered comparison of it is unsigned (it was an `i64`: `(p | 1) >> 60` of an upper-half address was -1). A constant and the initializer of a global read a cast to a pointer as the code does (`(0xF000000000000000 as *u8) >> 56` was -16 there and 240 in a function). In `bits 16`/`bits 32` a `u64` compares and divides unsigned (a `u64` parameter given `0x90000000` was below 5), and `x as i64` of an unsigned value of 32 bits or more is an error that says what to write. An error about a binary operation points at its operator, and a place named in a message writes a call with its arguments (below).
- Values that were wrong in silence (0.45.43): in `bits 16`/`bits 32` a signed comparison, `/`, `%` or `>>` of a value with a literal of 2^31 to 2^32 - 1 (`t < 0x90000000` with `t: i64`) is an error that writes the unsigned form (the 32-bit signed instruction read the literal as negative: `t < 0x90000000` was false for `t = 5`), and so is an `i64` local given such a literal (`let x: i64 = 0x90000000;` left `x` negative). A message writes a cast that is an operand in parentheses, and an error about a number that `-O1` folded points at its operator, as at `-O0` (below).
- Refusals too many, and one value wrong in silence (0.45.44): in a naked function a builtin is followed as the instruction it emits, so the accumulator read after `lodsb()` (in `al`), `int(n)`, `inb()`, `cpuid()`, `rdtsc()`, `rdmsr()` or `read_cr0()` is their result, and after `pushfd()`, `popfd()`, `stosb()`, `outb()`, `lgdt(gdtr)` or `wrmsr()` the value the program put there (0.45.40 to 0.45.42 refused those reads, among them six of LapageriaOS); `asm("lodsb")` in a loop gives `al` a value of that turn. A write of `ah` no longer makes a read of `al` valid (`ah = c` moves `c` through `al`). A read of `eax` in `bits 16` says `push(eax)` and `esi = eax`.
- Values that were wrong in silence (0.45.45), found by a grid of every operator run in QEMU against the right value: in `bits 16`/`bits 32` a negative literal below -2^31 (`-0x90000000`, which was +0x70000000) and a literal written as 2^63 or more (`0xFFFFFFFFFFFFFFFF`, which was -1) are the error of a constant that does not fit in 32 bits. There the value of `cpuid()`, `cpuid_edx()`, `inl()`, `rdmsr()` and `read_cr0()` to `read_cr4()` is a `u32`, so it compares, divides and shifts unsigned (`cpuid(0x80000000) > 5` was false; LapageriaOS's `cpuid(0x80000000) < 0x80000001` compiles), and an `i64` that takes a `u32` or `u64` without a cast is an error, as `v as i64` is. In a naked function a write narrower than an accumulator already overwritten (`al = 5`, `pop(ax)`) no longer makes a read of the wider name valid (`ah = 0; al = 5;` still gives `ax` back). At `-O2` in 64-bit code `a % 0x100000000` is right (it was `a`). Messages write a literal of 0.45.43's errors as the source wrote it (`0x90000000`) and a cast in a condition in parentheses (below).
- Values that were wrong in silence (0.45.46), found by the grid of operators taken to hosted programs and to nested and two-literal forms, at `-O0`, `-O1` and `-O2`: in `bits 16`/`bits 32` an operation of literals is the number of its value (`0xFFFFFFFF / 2` was 0 at `-O0`, `0x80000000 >> 1` was `0xC0000000` at every level), or the error of a constant that does not fit in 32 bits (`t < 0xFFFFFFFF + 1` was `t < 0` at `-O0`). In 64-bit code `rdmsr()` is a `u64` (with bit 63 set, `rdmsr(m) > 5` was false and `>> 60` was -1). Messages write a constant and a literal as the source wrote them (`4294967296`, `0x12C`, `0xFFFFFFFF + 1 = 0x100000000`). The hosted programs of the suite now also run here, in QEMU (below).
- No limit of 64 source files (0.45.47; LapageriaOS reached it): the files, modules, imports, inputs and link names of a program grow with it (a link name was also cut at 191 bytes, and after 1024 of them an item of a module was linked by its bare name). In 64-bit code `read_cr0()` to `read_cr4()` are `u64` (with an upper-half address in CR2, `read_cr2() > 5` was false). Messages name a `const` with its value (`found constant K = 300 ... or 'K as u8'`) and write a shift count as the source did (`shift count 0x40`).
- Names of any length (0.45.48): a store into a global whose name is longer than 95 bytes no longer goes into the global named by its first 95 bytes, and the built-in assembler takes symbols of any length (a call of a function of 100 bytes called the one of 95 that begins it). The grid of operators covers pointers in `bits 32`/`bits 16` kernels, `u16`, `i8`, and `--checked` with indexes out of range. Messages write an operation of constants as the source does (`found constant value K + 1 = 301`).
- `bits 16` above 0xFFFF and long types (0.45.49): `bits 16` code that names a label above 0xFFFF in a 16-bit address is an error when the image is built (nasm cut the address without a word: in a `bits 16` image of more than 32 KB at 0x8000 a store and a read through a pointer reached two places). A type of any length: `let p = &s;` of a struct whose name is longer than 158 bytes no longer takes the layout of the struct named by its first 158 bytes, and a generic nested 24 deep builds. In `bits 16`/`32` a constant no 32-bit register holds is one error, not two.
- `--flat` without nasm and deep generics (0.45.50): a `--flat` image of 64-bit code is assembled by the compiler itself, to nasm's bytes (LapageriaOS's kernel in 1.4 s instead of 65 s); `**T` of a struct of a 255-byte name no longer takes another struct's layout; a generic nests 64 levels; a global with a cast to a wider type is the error of a local.
- Globals typed as locals, more generic copies, `--sizes`/`--elf`/`--axe2` without nasm (0.45.51): the initializer of a global has the type a local `let` gives it (`(5 as u16) + 1` into a `u8` is an error, and an element of a global array says which one); a program makes up to 4096 copies of each kind of generic (before 64, so a type nested 64 deep left room for no other copy); `--sizes`, `--elf`, `--axe1` and `--axe2` images of 64-bit code are assembled by the compiler itself, to nasm's bytes.
- Maps, ELF and traits without small limits, `$` without nasm (0.45.52): `--sizes`, `--elf` and `--axe2` take any number of labels (before 2048: LapageriaOS's kernel with `--elf` was an error, and now builds in 2 s instead of nasm's 115 s) and a label of any length (before, its first 127 bytes in the ELF); an `--elf` of a program with an empty `.data` past the image builds; any number of traits and impls (before, 64 impls of one method); one error after the limit on generic copies (before, up to 4096 more); `lea rax, [rel $]` is assembled by the compiler itself.
- Two values of a system call (0.45.24): `let (pid, code) = syscall2(nr, ...);` reads `rax` and `rdx` after the `syscall`, and a kernel's `syscall fn ... -> (i64, i64)` gives them with `return (a, b);`. `syscall2` where there is no second value, `let (a, b)` of anything else, and a call to a `syscall fn` (which returns with `sysret`, never to its caller) are errors that say how to write it. Hosted `syscall()` with no arguments is now the instruction, and a seventh argument is an error, as with `--freestanding` (below).
- Values that were wrong in silence (0.45.23): a frame address that a function keeps (in a global) or stores through another parameter after reading it through its parameter (`fn leak(pp: **i64) { gp = *pp; }` with `leak(&q)`, `fn put(o: **i64, pp: **i64) { *o = *pp; }`), in a part of the struct a call returns by value (`gp = idb(s).p`, also an integer field the function may have put it in), read back through `&P { ... }`, or set in an integer through a pointer whose origin the check does not follow is an error; and a value read through a pointer says so in the message instead of "(this check does not follow which assignment runs last)" (below).
- Values that were wrong in silence (0.45.22): a frame address given back by a function that reads it through its parameter (`fn first(pp: **i64) -> *i64 { return *pp; }`, also `return b.p`, `return n.next.p`, a generic, a method, an atomic load), read in more than one step (`gp = **ppq`, `gp = pa.next.p`, `&q.p.a[i]`), or read through a pointer whose origin the check does not follow is an error; so is a frame address stored through a pointer a call gives back (`set(next(out), &t)`, `*next(out) = &t`); and a call that may give back either of two arguments follows both (below).
- Values that were wrong in silence (0.45.21): a frame address kept in an element or a field of a local array or struct (`a[0] = &t; gp = a[0];`, also through a pointer to it, by a function, and by a literal), read back through a pointer (`gp = *pq`), set in a local integer through a pointer (`*pn = &t as i64`), or taken as `&q.a[i]` below a pointer to the frame is an error; a store through a pointer kept in a field of a local (`h.next = out; h.next.p = &t;`) is one through that pointer; and a store through a local pointer sets only the locals that pointer may point to, so a pointer that never pointed to the one written is no longer refused (below).
- Values that were wrong in silence (0.45.20): a frame address stored in a local pointer through a pointer to it (`*pq = &t` with `pq = &q`, `set(&q, &t)`, an atomic store on `&q`) counts as an assignment of that local, so `gp = q` after it is an error; an atomic store of a frame address in a global or through a parameter is an error; a frame address passed to a function pointer is an error outside `main`, `_start` and a function that never returns; and a method call on a `let` without a type reads only the impl for the type the compiler gives it (below).
- Values that were wrong in silence (0.45.19): a frame address passed to a method of an `impl` or to a generic function that keeps it or returns it, or to a function that stores it through another parameter whose argument outlives the caller (`link(out, &t)`), is an error; and the frame check follows the order of a block, so a pointer set to a local and then to a global before it is stored or returned, or a global reset before anything reads it, is no longer refused (below).
- Values that were wrong in silence (0.45.18): a statement that is an expression other than a call or an assignment (`bump(&x) + 1;`, `-f();`, `a[f()];`) evaluates its operands and its calls, as `let _ = e;` does (it generated nothing, not even the calls); a frame address that leaves through a local pointer copied from a parameter or a global, through a function that keeps it or returns it, or through arithmetic (`q + 8`, `&q[i]`, `s.ptr`) is an error (below).
- Values that were wrong in silence (0.45.17): a function named like a built-in (`fn read`) is an error where it is declared (the built-in took every call); the rest of a local array with fewer values than `N` is 0, as in a global; a frame address stored in a global or through a parameter's pointer is an error; a struct used as a number (`let x: i64 = p`, `p + 1`, `if (p)`) and `==` between two structs are errors (they used the struct's address); a call that drops a `Result` is an error, and `let _ = f();` drops it on purpose (below).
- Array fields and array initializers (0.45.16): an element of a `[*T; N]` field is a `*T` (`s.ps[i]`), and the field alone (`s.ps`) is an error that says to write `s.ps[0]` or `&s.ps[0]`. A local and a global array take the same initializers: an array literal of at most `N` values or a string (its bytes and a 0); anything else is an error. Arithmetic of two literals (`0 - 3`) is typed the same at `-O0` and `-O2`. Builds with nasm at once in one directory no longer mix their files (below).
- Pointers to pointers and arrays of pointers (0.45.15): `&p` of a pointer `p: *T` is its address, a `**T`, for a local, a parameter and a global; an element of a global array of pointers or bools is 8 bytes, as in a local array. A function, global or label may be named like a word of nasm (`at`, `byte`, `rel`, `gs`): the assembly writes it `$at` (below).
- Named integer constants: `const N = 8;` at module or function level, usable in `[T; N]` and in any expression, folded at compile time. A module-level constant can be used above its declaration, also from an earlier file of the same command, as a function can (0.45.9); two constants that use each other are one error that names the cycle; a value that uses something that is not a constant is an error that names it (0.45.10). A `const`, an array length and the initializer of a global are folded by one evaluator and take the same expressions: casts (`300 as u8` is 44), `sizeof` and `offsetof` included (0.45.11), of a struct declared anywhere (further down or in another file), of a generic instance and of a pointer type (`sizeof(*u8)` is 8) (0.45.12); a size that depends on itself is one error with its path ([REFERENCE](docs/REFERENCE.md), Constants, and below).
- Global initializers: a constant integer expression (`let p: i64 = 0 - 1;`, `let m: u32 = 1 << 31;`, `let k: i64 = N * 4 + 2;`) is folded into `.data`, with the same evaluator and the same messages as a `const`; anything else is an error on the `let` ([REFERENCE](docs/REFERENCE.md), Initializers of globals).
- Slices `[]T` with bounds-checked indexing in hosted code, `for x in s`, `unsafe { }`, and `str` as a `[]u8` ([DESIGN_SLICES](docs/DESIGN_SLICES.md), [DESIGN_STRINGS](docs/DESIGN_STRINGS.md)).
- Structs and slices as values (0.45.0): `fn f() -> Point`, `-> str` and `-> []T` return the value through a destination the caller passes in `rdi` (the enum convention), and `str` / `[]T` can be struct fields (`struct Tok { kind: i64, text: str, line: i32 }`) with `.len`, checked `[i]`, `==`, assignment and whole-struct copies. Returning a view of the callee's own frame (a local array, a local `vec`, `&local`) is a compile error where the compiler can see it. Before 0.45.0 a returned struct was the address of the callee's dead frame. Details: [docs/DESIGN_SELFHOST_S1.md](docs/DESIGN_SELFHOST_S1.md).
- No silent memory corruption from struct arguments and local arrays (0.45.1): a struct argument is passed by the address of its bytes in every form (a literal is built in a temporary of the caller, not over its last local; a field, a global, `*q`, `q->a` no longer pass their first 8 bytes as the address); `let a: [u8; 3] = [97, 98, 99]` stores each element at its own width; `&a[i]` of a local array is checked against its length and steps by the element size; `p->f[i]` reads the element (it crashed the compiler). The forms that are not supported are compile errors that say what to write instead. See the [reference](docs/REFERENCE.md#passing-a-struct) and [local arrays](docs/REFERENCE.md#local-arrays-and-ai).
- Modules with `pub` and `name::item`, several files per command, `import`, and `-c` objects ([DESIGN_MODULES](docs/DESIGN_MODULES.md)).
- Enums with data and exhaustive `match`, `Option<T>`, `Result<T, E>` and `?` ([DESIGN_ENUMS](docs/DESIGN_ENUMS.md), [DESIGN_ERRORS](docs/DESIGN_ERRORS.md)).
- Generics by monomorphization and traits without vtables ([DESIGN_GENERICS](docs/DESIGN_GENERICS.md), [DESIGN_TRAITS](docs/DESIGN_TRAITS.md)).
- Atomics, `fence`, and hosted threads (`thread_spawn`, `thread_join`, `sched_setaffinity`) without libc.
- Struct rules, below: the bound of an array of structs, the fields a literal does not name, and the type of a struct argument (0.45.2); the address of a literal, `&Point { ... }`, and which values have fields (0.45.3); the bound of an array field and what a struct can be initialized or assigned with (0.45.4); an untyped `let` of a struct, and a pointer into the frame given back by `return` (0.45.5); the bound of a global array, and a struct literal or call given to a `let` of another type (0.45.6); the bound of a store `a[i] = v` into a local array of integers or pointers (0.45.7); a constant index past the end of a local array that is read or whose address is taken, and an array of length 0, are compile errors (0.45.8); an array of arrays, a pointer to an array, a cast to an array and an array return type, which compiled as a type other than the one written, are compile errors that say how to write them (0.45.10, below).

### Structs: the rules (0.45.2 to 0.45.8)

**1. An index past the end of a local array, an array field or a global array stops the program, also for an array of structs.** In hosted code (and with `--checked` in kernel modes) every read of `a[i]` and `a[i].x`, every store `a[i] = v`, `a[i].x = v` and `a[i] = q`, and `&a[i]` compare `i` with the length `N` of `[T; N]`. Before 0.45.7 the store `a[i] = v` into a local array of integers or pointers was not compared, in any mode, and an index past the end wrote past the array (finding 34 of [DESIGN_SELFHOST_S1](docs/DESIGN_SELFHOST_S1.md) §7; the documentation of 0.45.2 to 0.45.5 said it was). Before 0.45.2 an array of structs larger than 8 bytes was compared with its count of 8-byte slots, and a store to a field of an element was not compared at all, so `pts[2].x = 7` on `[Point; 2]` wrote past the array and the program went on.

```
struct Point { x: i64, y: i64 }

fn main() -> i32 {
    let pts: [Point; 2];
    let i: i64 = 1;
    pts[i].x = 7;      // fine: 1 < 2
    print_int(pts[i].x);
    println("");
    i = 2;
    pts[i].x = 7;      // stops here
    return 0;
}
```

The output is `7`, then `Array bounds error` and a newline on standard error (before 0.45.19 the text ended in a backslash, without a newline), and the exit code is 1. Fix: keep the index below the length (with `for i in 0..2` the compiler knows it and omits the check), or declare a longer array.

The store `a[i] = v` into a local array of integers or pointers is compared too since 0.45.7. This prints `9`, then stops with `Array bounds error` and exit code 1:

```
fn main() -> i32 {
    let before: [i64; 3];
    let a: [i64; 3];
    before[0] = 4;
    let i: i64 = 2;
    a[i] = 5;          // fine: 2 < 3
    print_int(a[i] + before[0]);
    println("");
    i = 3;
    a[i] = 7;          // stops here
    return 0;
}
```

Before 0.45.7 `a[i] = 7` with `i = 3` wrote `before[0]`, the local declared before `a`, and the program went on. A constant index out of range in such a store is a compile error (`local_idx_bad.lap`, with `a[3] = 7;` on line 4); before 0.45.7 it compiled at `-O0` and wrote past `a`, and at `-O2` the assembler failed with `symbol 'rbp0' not defined`:

```
local_idx_bad.lap:4:7: error: index 3 is out of range for a of type [i64; 3]; the valid indices are 0 to 2
      4 |     a[3] = 7;
        |       ^
1 error, compilation failed
```

Fix: an index in the range the message gives, or a longer array. This can break code that built or ran before: a store past the end with a constant index no longer compiles, and a hosted program, or a kernel built with `--checked`, that stores past the end of a local array with a variable index now stops there (see [CHANGELOG.md](CHANGELOG.md) 0.45.7). `--freestanding` and `--flat` without `--checked` build the same code as before for every program that still compiles. `a[i] += v` and `a[i]++` are not part of the language (they apply to a variable only): they are refused with `the assignment target is not assignable: compound assignment and ++/-- apply to a variable, not to an element, a field or a dereference; write it out (x[i] = x[i] + v)`, so write `a[i] = a[i] + v`, whose index is checked.

A constant index is compared when the program is compiled, for every array (local, field or global) and every access: a read, a store and `&a[k]`. Since 0.45.8 that includes the read and `&a[3]` of a local array, which before compiled and stopped the program when it ran (finding 44). A constant in range has no check at run time; one out of range is an error, also inside `unsafe` and with `--freestanding` or `--flat` without `--checked` (`local_read_bad.lap`, with `print_int(a[3]);` on line 4 and `let p: *i64 = &a[3];` on line 6):

```
local_read_bad.lap:4:17: error: index 3 is out of range for a of type [i64; 3]; the valid indices are 0 to 2
      4 |     print_int(a[3]);
        |                 ^
local_read_bad.lap:6:22: error: index 3 is out of range for a of type [i64; 3]; the valid indices are 0 to 2
      6 |     let p: *i64 = &a[3];
        |                      ^
2 errors, compilation failed
```

Fix: an index in the range the message gives, or a longer array. This prints `31`:

```
fn main() -> i32 {
    let a: [i64; 3];
    a[0] = 1;
    a[1] = 2;
    a[2] = 3;
    let p: *i64 = &a[2];   // a constant in range: no check at run time
    *p = 30;
    print_int(a[0] + a[2]);
    println("");
    return 0;
}
```

An array of length 0 is refused, local, global or field (0.45.8, finding 43; before, a local or a global `[T; 0]` compiled with no bytes, so every element was past its end, and a field said only `cannot lay out field 'data' of type '[u8; 0]'`). `zero_bad.lap`, with `struct Msg { len: i64, data: [u8; 0] }` on line 1 and `let z: [i64; 0];` on line 4:

```
zero_bad.lap:4:9: error: array 'z' of type [i64; 0] has no elements: declare it with a length of at least 1, or, for a buffer whose length is only known when the program runs, use a slice ([]i64) or a pointer (*i64) and a length
      4 |     let z: [i64; 0];
        |         ^
zero_bad.lap:1:36: error: field 'data' of type [u8; 0] has no elements: declare it with a length of at least 1, or, for a buffer whose length is only known when the program runs, use a slice ([]u8) or a pointer (*u8) and a length
      1 | struct Msg { len: i64, data: [u8; 0] }
        |                                    ^
2 errors, compilation failed
```

Fix, as the message says. This prints `16`:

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

This can break code that built before (see [CHANGELOG.md](CHANGELOG.md) 0.45.8): a read or `&` with a constant index past the end of a local array, and any `[T; 0]`, no longer compile. What the checks cost in time and size is measured by `bench/bounds/run.sh`: [docs/BENCH_BOUNDS.md](docs/BENCH_BOUNDS.md) (sizes, and a first timing on Linux: on a shared 8-CPU VM the checks raised the median CPU time of the tight loops in `fields`, `local_walk` and `global_walk` by 22 % to 56 %, above the 7 % that the control with no checks varies by; `matmul`, about 11 %, is not conclusive).

An array field `[T; N]` of a struct is checked the same way (0.45.4), with the same trap and in the same modes: `s.data[i]`, `p.data[i]` with `p: *S`, `ss[j].data[i]`, `h.s.data[i]` and `&s.data[i]`. This prints `104`, then stops with `Array bounds error` and exit code 1:

```
struct Buf { n: i64, data: [i64; 3], tail: i64 }

fn main() -> i32 {
    let b: Buf;
    b.tail = 99;
    let i: i64 = 2;
    b.data[i] = 5;     // fine: 2 < 3
    print_int(b.data[i] + b.tail);
    println("");
    i = 3;
    b.data[i] = 7;     // stops here
    return 0;
}
```

Before 0.45.4 the index of an array field was not compared: `b.data[i] = 7` with `i = 3` wrote `b.tail` and the program went on. A constant index out of range is a compile error (`field_idx_bad.lap`):

```
field_idx_bad.lap:5:12: error: index 3 is out of range for b.data of type [i64; 3]; the valid indices are 0 to 2
      5 |     b.data[3] = 7;
        |            ^
1 error, compilation failed
```

Fix: an index in the range the message gives, or a longer field.

A global array `[T; N]` is checked the same way since 0.45.6, with the same trap, in the same modes and with the same exceptions as a local array (not in `unsafe`, not for an index that a `for` proves, never in a `naked` or `bits 16`/`bits 32` function): `g[i]`, `g[i] = v`, `&g[i]`, and for an array of structs `ps[i].x`, `ps[i].x = v`, `ps[i] = q`, `&ps[i]` and `ps[i].arr[k]`. This prints `9`, then stops with `Array bounds error` and exit code 1:

```
struct Point { x: i64, y: i64 }

let grid: [i64; 3];
let pts: [Point; 2];

fn main() -> i32 {
    let i: i64 = 2;
    grid[i] = 5;       // fine: 2 < 3
    pts[1].x = 4;
    print_int(grid[i] + pts[1].x);
    println("");
    i = 3;
    grid[i] = 7;       // stops here
    return 0;
}
```

Before 0.45.6 the index of a global was not compared: `grid` and `pts` are next to each other in `.bss`, so `grid[i] = 7` with `i = 3` wrote `pts[0].x` and the program went on. A constant index out of range is a compile error, as for a field (`global_idx_bad.lap`):

```
global_idx_bad.lap:7:10: error: index 3 is out of range for grid of type [i64; 3]; the valid indices are 0 to 2
      7 |     grid[3] = 7;
        |          ^
global_idx_bad.lap:8:9: error: index 2 is out of range for pts of type [Point; 2]; the valid indices are 0 to 1
      8 |     pts[2].x = 1;
        |         ^
2 errors, compilation failed
```

Fix: as for a field. This can break code that ran before: a hosted program, or a kernel built with `--checked`, that indexes a global past its end now stops there (see [CHANGELOG.md](CHANGELOG.md) 0.45.6). `--freestanding` and `--flat` without `--checked` build the same code as before.

**2. A field a struct literal does not name is 0.** `let p: Point = Point { y: 9 }` gives `p.x == 0`, in a `let`, an element of an array literal, a nested literal, an argument, a `return` and `&Point { ... }`. Before 0.45.2 a `let` and an array element kept whatever the stack held there. A global cannot take a literal: `let origin: Point = Point { y: 0 };` is

```
origin.lap:3:27: error: the initializer of global 'origin' uses a struct literal (a global struct needs no initializer: every field starts at 0, and the program sets them when it runs); a constant expression can use only integer literals, consts, operators, casts (as u8, as *T), sizeof and offsetof
      3 | let origin: Point = Point { y: 0 };
        |                           ^
1 error, compilation failed
```

Fix, as the message says (since 0.45.3; before, it did not say; the words are those of every constant expression since 0.45.11): `let origin: Point;`, then `origin.x = 1;` and the other fields at the start of `main` (`tests/lang/global_struct_fields.lap`).

**3. A struct argument must be the parameter's struct, and a pointer parameter takes `&x`, not `x`.** With `fn norm1(p: Point)` and `fn move_right(p: *Point)`, `norm1(p)` and `move_right(&p)` compile. These do not:

```
points.lap:10:21: error: argument 1 of 'norm1': expected Point, found Size; pass a Point value
     10 |     print_int(norm1(s));
        |                     ^
points.lap:11:16: error: argument 1 of 'move_right': expected *Point, found Point; pass its address with '&'
     11 |     move_right(p);
        |                ^
2 errors, compilation failed
```

Before 0.45.2 both compiled: `norm1(s)` read 16 bytes from an 8-byte `Size`, `norm1(5)` read at address 5 and crashed, and a struct given to `*Point` was taken as a `Point`. Fix: pass a value of the parameter's struct (`norm1(p)`), its address for a pointer (`move_right(&p)`), or `*pp` when you hold a `*Point`. Each message says which. This rule (R2 of [DESIGN_SECURITY](docs/DESIGN_SECURITY.md)) can break code that compiled before; see [CHANGELOG.md](CHANGELOG.md) 0.45.2. Details and every message: [reference, Passing a struct](docs/REFERENCE.md#passing-a-struct).

**4. `&Point { ... }` is the address of the literal (0.45.3).** The literal is built in a slot of its own in the function's frame (the fields it does not name are 0), and that slot lives until the function returns, like a local declared there. Each `&Point { ... }` in the source has its own slot, so two in one call are two structs. This prints 20:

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

Before 0.45.3 it compiled without computing the address: the pointer was whatever a register held, and the program read another variable or crashed (`segfault` on Linux). Where the slot would not be safe, it is a compile error (`lit_bad.lap`): after `return` the frame is gone, and in a loop every iteration would reuse the one slot while a pointer from an earlier one may still be held.

```
lit_bad.lap:4:12: error: cannot return &Point { ... }: the literal lives in this function's frame, which is gone after the return; declare the function '-> Point' and return Point { ... }
      4 |     return &Point { x: 0, y: 0 };
        |            ^
lit_bad.lap:10:17: error: &Point { ... } in a loop: every iteration would reuse its one slot while a pointer from an earlier one may still be held; declare it before the loop (let t: Point = Point { ... };) and take &t, or, for one per iteration, an array before the loop (let a: [Point; N];) and take &a[i]
     10 |         ps[i] = &Point { x: i, y: 0 };
        |                 ^
2 errors, compilation failed
```

Fix: `fn origin() -> Point { return Point { x: 0, y: 0 }; }`, and for the loop `let pts: [Point; 3];` before it, then `pts[i].x = i; ps[i] = &pts[i];` inside. Since 0.45.5 a pointer kept in a variable and returned later (`let q = &Point { ... }; return q;`) is refused too, like `return &t` of a local: rule 8. Details: [reference, The address of a struct literal](docs/REFERENCE.md#the-address-of-a-struct-literal).

**5. Only a struct, or a pointer to one, has fields (0.45.3).** `x.f` reads or stores the field `f` when `x` is a struct or a pointer to a struct that has `f`: a local, a global, a parameter, an element (`pts[i].x`), a field (`r.a.x`), and through a pointer at any step (`head.next.v` with `next: *Node`, a global `*Node`, `ps[i].x` with `ps: [*Point; N]`, `getp().x`). An element of an array field takes a field store like any element: `s.pts[i].y = 5` with `pts: [Point; 3]`. This prints 28:

```
struct Point { x: i64, y: i64 }
struct Node { v: i64, next: *Node }

let head: *Node = 0;

fn main() -> i32 {
    let pts: [Point; 4];
    let i: i64 = 1;
    pts[i].x = 7;
    let a: Node;
    let b: Node;
    a.v = 1;
    b.v = 2;
    a.next = &b;
    b.next = 0;
    a.next.v = 20;
    head = &a;
    print_int(pts[i].x + head.v + head.next.v);
    println("");
    return 0;
}
```

Anything else is a compile error that names the value and its type (`field_bad.lap`, `shape_bad.lap`):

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
shape_bad.lap:6:5: error: s.pts has type [Point; 3], which has no field 'y'; index it first: s.pts[i].y
      6 |     s.pts.y = 5;
        |     ^
1 error, compilation failed
```

Before 0.45.3 `a[i].x = 7` compiled and the store was dropped (`a[i] = 0; a[i].x = 7; print_int(a[i])` printed 0), and a read of `a[i].x`, `a.x` or `p.z` gave whatever a register held, with no message (their stores were already errors, with other messages). `head.next.v`, a field through a global pointer and `ps[i].x = v` loaded nothing or dropped the store too, though they are correct; `s.pts[i].y = 5` was refused (`the assignment target is not assignable: the expression has type Point, not a pointer`), and `q.arr[i].x = v` with `arr: [*Point; 2]` wrote into the array itself, over the next field. Fix: give the value a struct type (`let a: [Point; 4]`), store the element itself (`a[i] = 7`), index an array before its field, or use a field the struct has. This can break code that compiled before; see [CHANGELOG.md](CHANGELOG.md) 0.45.3. Details: [reference, Field access](docs/REFERENCE.md#field-access).

**6. A struct is initialized or assigned only with a struct of its type, and its bytes are copied (0.45.4).** In `let t: Point = e` and in `t = e`, where `t` is a local, a global, a field (`h.p = e`) or an element (`pts[i] = e`, `h.ps[i] = e`), `e` can be any `Point`: a name, `*pp` with `pp: *Point`, a literal `Point { ... }`, a call that returns `Point`, an element or a field. The copy is the whole struct, so a later store into one leaves the other alone. This prints 17:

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

Anything else is a compile error that says what the value is and what to write (`copy_bad.lap`):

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

An array field `[Point; N]` used whole is not a `Point` either: `let t: Point = h.ps` says `it is an array of Point; copy one element: h.ps[i]`, and `h.ps = q` says `assign one element: h.ps[i] = ...`. A struct has no arithmetic; since 0.45.5 the message names the operator (`op_bad.lap`; 0.45.4 said `with i64`):

```
op_bad.lap:6:9: error: cannot initialize 'c' of type Point with a + b on struct Point; a struct has no '+'; build the result field by field: Point { x: a.x + b.x, ... }
      6 |     let c: Point = a + b;
        |         ^
1 error, compilation failed
```

Since 0.45.6 `return a + b` in a function that returns `Point` says the same (`ret_op_bad.lap`, `fn add(a: Point, b: Point) -> Point { return a + b; }`; 0.45.5 said `return value: expected Point, found i64`):

```
ret_op_bad.lap:4:14: error: return value: expected Point, found a + b on struct Point; a struct has no '+'; build the result field by field: Point { x: a.x + b.x, ... }
      4 |     return a + b;
        |              ^
1 error, compilation failed
```

Fix: `return Point { x: a.x + b.x, y: a.y + b.y };`; then `add(p, p)` with `p = Point { x: 1, y: 2 }` is `Point { x: 2, y: 4 }`, and `print_int(s.x * 10 + s.y)` prints 24.

Before 0.45.4 `let a: Point = *pp`, `let a: Point = pp` and `let b: Point = 5` compiled and left the local as the stack held it, with no message; `a = *pp`, `a = Point { ... }` and `pts[1] = *pp` were refused with `cannot assign struct '(non-struct)' to struct 'Point'`, `h.ps[i] = q` with `cannot assign a whole struct element of field 'ps'`, and `h.ps = q` and `let t: Point = h.ps` took the first element. Fix: as each message says. This can break code that compiled before; see [CHANGELOG.md](CHANGELOG.md) 0.45.4. Details: [reference, Struct values](docs/REFERENCE.md#struct-values-initialize-and-assign).

**7. A local that copies a struct is declared with its type (0.45.5).** `let a: Point = *pp` copies the struct, as rule 6 says. Without `: Point`, the value `*pp`, a struct name, an element `pts[i]` or a field `s.b` is a compile error that gives the line to write. A call that returns `Point` and a literal still make an untyped local a `Point` (`let b = Point { x: 10 }`, `let p = make()`), and `let q = arr` of a local array is still its address. This prints 17:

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

This does not compile (`let_bad.lap`, with `s: Seg` and `struct Seg { a: Point, b: Point }`):

```
let_bad.lap:8:9: error: 'u' needs a type: the value is a struct Point; write 'let u: Point = *pp;'
      8 |     let u = *pp;
        |         ^
let_bad.lap:9:9: error: 'v' needs a type: the value is a struct Point; write 'let v: Point = s.b;'
      9 |     let v = s.b;
        |         ^
2 errors, compilation failed
```

Before 0.45.5 these compiled with another meaning: `let u = *pp` and `let v = s.b` gave the local the first 8 bytes of the struct as an integer, and `let u = p` and `let u = pts[i]` its address; `u.x` was then refused with `u has type untyped, which has no field 'x'`. The type is not inferred, so a program that used such a local as an integer or an address gets an error instead of a new meaning. Fix: write the type, as the message says. This can break code that compiled before; see [CHANGELOG.md](CHANGELOG.md) 0.45.5. Details: [reference, Struct values](docs/REFERENCE.md#struct-values-initialize-and-assign).

**8. A pointer into the function's frame cannot be returned (0.45.5).** The locals and parameters of a function live in its frame, which is gone after `return`: the next call writes over it. Return the struct by value, or let the caller pass a pointer to fill. A pointer to a global, a pointer parameter, and a field or element through a pointer parameter (`&p.y` with `p: *Point`) are memory of somebody else, and can be returned. This prints 112:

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

This does not compile (`frame_bad.lap`: `make` returns `&t` of a local `t: Point`, and `first` returns `q` after `let q: *i64 = &a[0]` of a local array `a`):

```
frame_bad.lap:5:12: error: cannot return &t: 't' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> Point'), or take a pointer from the caller (fn make(out: *Point)) and fill it
      5 |     return &t;
        |            ^
frame_bad.lap:12:12: error: cannot return q: it holds &a[0] (line 10), and 'a' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn first(out: *i64)) and fill it
     12 |     return q;
        |            ^
2 errors, compilation failed
```

Refused, in `return e` (also `return e as T`), when `e` is:
- `&x` of a local or a parameter of any type, `&x.f`, `&x[i]`, `&x.a[i]` and deeper, as long as every step stays in `x` (no pointer on the way);
- `&Point { ... }` (since 0.45.3);
- a local array used as a value (`return arr` in a `-> *T` function: the array is its address);
- a local or a parameter `q` that holds one of those there (`let q = ...` or `q = ...`), or that copies one that does (`let r = q; return r`).

Since 0.45.19 the check follows the order of a block: what `q` holds is what its last assignment before the `return` in the same block gave it, so `q = &t; ...; q = &origin; return q` compiles (it was refused from 0.45.5 to 0.45.18). When `q` is set in a loop or a branch, anything any assignment gives it counts, and the message ends in `(this check does not follow which assignment runs last)`; use a second variable for the address of the local, or `return &origin`. Since 0.45.18 the check also follows what comes from a frame address: `return q + 8`, `return &q[i]` and `&q.f` where `q` holds one, and a call that gives it back (`return same(&t)`); a store, also through a local pointer, and a call that keeps it are errors too (0.45.17 and 0.45.18, below). A slice that views the frame (`return s` with `let s: []i64 = a` of a local array) has its own check since 0.45.0, which this one leaves alone. In a `naked` function (no frame) only `&Point { ... }` is refused. Before 0.45.5 every form above compiled, and the caller read whatever the stack held by then. This can break code that compiled before; see [CHANGELOG.md](CHANGELOG.md) 0.45.5. Details: [reference, Returning a pointer into the frame](docs/REFERENCE.md#returning-a-pointer-into-the-frame).

The hint names the type to return by value. In a function that returns a pointer it is the pointee, as above. In one that does not (an address returned as an integer), since 0.45.6 it is the type of what lives in the frame, and the hint does not ask to change the return type (`frame_int_bad.lap`, `fn level() -> i64 { let n: i64 = 5; return &n as i64; }`; 0.45.5 said `declare the function '-> T'` and `fn level(out: *T)`):

```
frame_int_bad.lap:3:12: error: cannot return &n: 'n' lives in this function's frame, which is gone after the return; return the value instead (the i64 itself, not its address), or take a pointer from the caller (fn level(out: *i64)) and fill it
      3 |     return &n as i64;
        |            ^
1 error, compilation failed
```

Fix: `return n;`. When the type is not known (a local declared without a type), the hint is `return a value instead, or take a pointer from the caller and fill it`.

**9. A struct literal or a call that returns a struct is not a value of another type (0.45.6).** `Point { ... }` and `make(...)` with `fn make(...) -> Point` initialize or are assigned to a `Point` (rule 6). Given to a `let` or a variable of another type (an integer, a pointer, an array, a pointer to another struct), they are a compile error that says what to write. This prints 18:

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

This does not compile (`built_bad.lap`, the same `make`):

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

Inside a loop `&Point { ... }` is refused (rule 4), so there the hint for a pointer is `declare one before the loop (let t: Point = Point { ... };) and take its address: let q: *Point = &t;`. Before 0.45.6 `let a: i64 = Point { ... }` and `let q: *Point = Point { ... }` compiled and made the local a `Point`, ignoring the type written (`print_int(a)` printed an address, `q.y` read the field), and `let r: *Point = make(5)`, `n = make(6)` and `n = Point { ... }` stored the address of a temporary. A named struct used as an integer (`let x: i64 = t`) is still its address (finding 21). This can break code that compiled before; see [CHANGELOG.md](CHANGELOG.md) 0.45.6. Details: [reference, Struct values](docs/REFERENCE.md#struct-values-initialize-and-assign).

A trait and a generic function (from `tests/lang/trait.lap`):

```
trait Ord { fn lt(a: Self, b: Self) -> bool }

impl Ord for i64 {
    fn lt(a: Self, b: Self) -> bool { return a < b; }
}

fn max<T: Ord>(a: T, b: T) -> T {
    if (a.lt(b)) { return b; }
    return a;
}
```

A growing vector (from `examples/lowlat/vec.lap`):

```
fn main() -> i32 {
    let v: vec i64;
    let i = 0;
    let s = 0;
    while (i < 100) { vec_push(v, i); i = i + 1; }
    for x in v { s = s + x; }
    print_int(s);
    println("");
    return 0;
}
```

Early return with `?` (from `tests/lang/result.lap`):

```
enum Result<T, E> { Ok(T), Err(E) }

fn bump(n: i64) -> Result<i64, i64> {
    let x = ok_i(n)?;
    return Result<i64, i64>::Ok(x + 1);
}
```

The full reference is [docs/REFERENCE.md](docs/REFERENCE.md). Detailed limits of each feature, and the test inventory, are in [docs/STATUS.md](docs/STATUS.md).

### Constants used above their declaration (0.45.9)

A module-level `const` can be used above its line, as a function can: in a function, in an array length (local, global, struct field), in the initializer of a global, in a constant index, and in the value of another constant. It also works when the constant is in a later file of the same command (`copihue a.lap b.lap`), in a second file concatenated after the first, or in a module whose `import` comes below the use. This prints `11`; before 0.45.9 it was `use of undeclared variable 'MAP_OK'`:

```
fn code() -> i64 {
    if (status() != MAP_OK) { return 1; }
    return MAP_E_EXISTS;
}
fn status() -> i64 { return 0; }
const MAP_OK = 0;
const MAP_E_EXISTS = 11;
fn main() -> i64 { print_int(code()); println(""); return 0; }
```

Constants that use each other have no value. That is one error, on the first of them, with the cycle (`cycle.lap`):

```
const A = B + 1;
const B = A + 1;
fn main() -> i64 { print_int(A); println(""); return 0; }
```

```
cycle.lap:1:7: error: constant 'A' depends on itself: A -> B -> A; give one of them a value that does not use the others
      1 | const A = B + 1;
        |       ^
1 error, compilation failed
```

Fix: give one of them a value that does not use the other (`const B = 4;`: the program prints `5`). `const N = N * 2;` is `constant 'N' depends on itself: N -> N; give it a value that does not use 'N'`. Where a constant with an error is used (an array of that length, another constant, an index) nothing more is reported; before 0.45.9 it counted as 0 and an array of that length was a second error. A parameter, `let`, loop variable or `match` binding may take the name of a constant declared further down, and inside its block it is the local, as before. A function or a global with the name of a constant is an error in either order (`'status' is a constant; a function cannot reuse its name`); before 0.45.9 a function with that name compiled and `status` silently meant the constant. Details: [REFERENCE](docs/REFERENCE.md), Constants.

### What a constant's value can use (0.45.10, 0.45.11)

The value of a `const`, an array length and the initializer of a global are one thing, a constant expression, folded by one evaluator (0.45.11): integer and character literals, other constants, the operators, casts, `sizeof` and `offsetof`. The same expression gives the same number in the three places, and the same message when it is not constant. A cast to an integer cuts and sign-extends as it does when the program runs (`300 as u8` is 44, `200 as i8` is -56, `3000000000 as i32` is -1294967296); a cast to a pointer keeps the number (`const VGA = 0xB8000 as *u8;` is 0xB8000). Before 0.45.11 a `const` and a length took no cast and no `sizeof` (`the value of a constant uses a cast to 'u8'`, `... uses sizeof, which is known only after the constants`) while a global did. This prints `16`, `8`, `44`, `-56` and `32`, each on its line:

```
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

`sizeof` of a type written with an array is its size: `sizeof([i64; 3])` is 24 (before 0.45.11, `expected ',', found ';'`), the same as `sizeof(a)` of a local `a: [i64; 3]`. `sizeof([[i64; 3]; 2])` is the error of an array of arrays, once.

What is not constant is an error that names it, at its column, and says how to fix it. `c54.lap`:

```
const SLOTS = PAGES + 1;
fn main() -> i32 { return 0; }
```

```
c54.lap:1:15: error: the value of a constant uses 'PAGES', which is not declared; declare it with const PAGES = <integer>
      1 | const SLOTS = PAGES + 1;
        |               ^
1 error, compilation failed
```

Fix: declare it. This prints `5`:

```
const PAGES = 4;
const SLOTS = PAGES + 1;
fn main() -> i32 {
    print_int(SLOTS);
    println("");
    return 0;
}
```

A variable (a global, a `let`, a parameter, a `for` variable) is the same message in a `const`, a length and a global, with only the first words changed (`same.lap`):

```
let base: i64 = 4;
const SLOTS = base * 2;
let limit: i64 = base * 2;
fn main() -> i32 {
    let a: [i64; base * 2];
    return 0;
}
```

```
same.lap:2:15: error: the value of a constant uses 'base', which is a variable, not a const; a constant expression can use only integer literals, consts, operators, casts (as u8, as *T), sizeof and offsetof: declare it as const base = 4
      2 | const SLOTS = base * 2;
        |               ^
same.lap:5:18: error: an array length uses 'base', which is a variable, not a const; a constant expression can use only integer literals, consts, operators, casts (as u8, as *T), sizeof and offsetof: declare it as const base = 4
      5 |     let a: [i64; base * 2];
        |                  ^
same.lap:3:18: error: the initializer of global 'limit' uses 'base', which is a variable, not a const; a constant expression can use only integer literals, consts, operators, casts (as u8, as *T), sizeof and offsetof: declare it as const base = 4
      3 | let limit: i64 = base * 2;
        |                  ^
3 errors, compilation failed
```

Fix: `const base = 4;` (the `4` is the variable's own literal, `<integer>` when it has none). A call is `... calls 'four', which runs only when the program runs; ...: write the value as a number or as another const`. A function or a struct named without a call, a string, `&x`, a field, an index, `sizeof` of a local variable or a parameter (`sizeof(x)`: `and 'x' is a local variable or a parameter, whose size is its type's; in a constant expression sizeof takes a type or a global`; `sizeof` of a global is constant), a cast to a struct and `true` have their own words. Whether a name is a variable, a function or a type is read from every file of the command (0.45.11; before, only the constant's file, so a variable of another file was `not declared`). Before 0.45.10 every one of them was `the value of a constant must be a constant integer expression` at the start of the value; before 0.45.11 the global said `the initializer of global 'g' is not a constant expression: the name 'BASE', which is not a const`. Details: [REFERENCE](docs/REFERENCE.md), Constants.

### The size of a struct in any order (0.45.12)

A `const` with `sizeof` or `offsetof`, an array length and the initializer of a global may name a struct declared anywhere: above, further down, or in another file of the command. The struct is read where its size is first needed, once, and measured by the same code that measures every other struct; a struct that holds another by value is measured after it, whatever their order. `order.lap` prints `16`, `16` and `24`, each on its line:

```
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

Before 0.45.12 each of those lengths was an error (`an array length uses sizeof(Msg), and the size of 'Msg' is not known at this line: 'Msg' is declared further down (line 17); declare it above this line, or write the number`), and `msg: Msg` above `struct Msg` was `cannot lay out field 'msg' of type 'Msg'`. With two files on one command (`copihue part_a.lap part_b.lap`), `let buf: [u8; sizeof(Msg)];` in the first and `struct Msg { kind: i64, len: i64, body: [u8; 16], }` in the second is 32 bytes; a struct of a module imported below the use works the same (`sizeof(shapes::Rect)`).

A size that depends on itself has no value. Through the lengths of fields, directly or through other structs, it is one error with the whole path (`cycle2.lap`):

```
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

Fix: write one of the lengths as a number. Through a constant the error is on the constant, with the same kind of path (`selfsize.lap`, with `struct P { a: [i64; N], b: i64, }` and `const N = sizeof(P);`):

```
selfsize.lap:2:7: error: constant 'N' depends on itself through the size of 'P': N -> sizeof(P) -> P -> N; write the value of one of the constants or one of the lengths as a number
      2 | const N = sizeof(P);
        |       ^
1 error, compilation failed
```

Fix: write the length or the value of `N` as a number. The fields, the structs and the arrays that use those sizes say nothing more. Before 0.45.12 the path read `N -> sizeof(P) -> N`, and a cycle through two structs was `'B' is declared further down`. `struct D { b: [u8; sizeof(D)], }` is still `an array length in struct 'D' uses sizeof(D), so the size of 'D' would depend on itself; write the length as a number`. A struct that holds itself by value (`struct Node { v: i64, next: Node, }`) is `cannot lay out field 'next' of type 'Node'`; before 0.45.12 that compiled when another field came first, and `next` took the 8 bytes of the fields above it: a wrong size, with no message.

`sizeof` of a generic instance works in a length as in an expression: the instance is made where the length needs it. With `struct Box2<T> { v: T, w: T, }`, `let a: [u8; sizeof(Box2<i64>)];` is 16 bytes and `sizeof(Box2<Pt>)`, with `Pt` (three `i64`) declared further down, is 48. Before 0.45.12 that was `an array length uses sizeof(Box2$1$i64), and the size of a generic type is known only after the program is read; write the number`; messages now write the type as the source does (`Box2<i64>`). A generic whose type parameter has a trait bound (`struct Sorted<T: Ord>`) works in a length since 0.45.13 (see below). In a generic struct, a length with `sizeof(T)` is `an array length uses sizeof(T), and 'T' is a type parameter, whose size is different in each instance; write the number` (before 0.45.12, `'T' is not declared`).

`sizeof` of a pointer type written with stars is 8: `sizeof(*u8)`, `sizeof(**i64)`, `sizeof(*Point)`, `sizeof(*Box2<i64>)`, in an expression, a `const`, a length and a global, in every mode (with `--boot` too: a pointer field takes 8 bytes there as well). `ptr.lap` prints `8`, `16` and `16`, each on its line:

```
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

Before 0.45.12: `sizeof() has no size for this type`, and in a `const` `sizeof of an expression`. `sizeof(*p)` of a variable `p` is not a pointer type: it stays what it was, the value `p` points to (`sizeof() has no size for this type`; write its type). A name that is a type and also a variable is refused (`ambiguous.lap`, a parameter `Point: *i64` and `struct Point`):

```
ambiguous.lap:3:20: error: sizeof(*Point) is ambiguous: 'Point' is a type and also a variable; write sizeof(*u8) for the size of a pointer (every pointer is 8 bytes), or sizeof(T) with T the type that the variable points to
      3 |     return sizeof(*Point);
        |                    ^
1 error, compilation failed
```

### The width of the arithmetic outside a store (0.45.13)

A store already computes narrow arithmetic at the width of a wider destination (`let w: i64 = a + b` with `u8` operands is the exact sum). Since 0.45.13 the same rule, with the same code, covers a call argument (the destination is the parameter's type: a function, a method, `print_int`, a builtin with a 64-bit parameter) and `return` (the function's return type). A comparison has no destination: a side that is arithmetic narrower than 64 bits is computed at 64 bits when the other side is wider, or is a literal that does not fit the arithmetic's type. `width.lap` prints `510`, `510`, `1` and `0`, each on its line:

```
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

With 0.45.12 it printed `254`, `254` and `0`: the sum was cut to 8 bits before it reached the parameter, the return value and the comparison. When the other side of a comparison is as narrow as the arithmetic, or a literal that fits its type, the program could mean the wrapped value or the exact one, so it is an error that shows both (`wrap.lap`, with `x: u8 = 255` and `one: u8 = 1`):

```
wrap.lap:4:11: error: 'x + one' is computed as u8 in this comparison and can wrap around; write '((x + one) as u8)' to compare the wrapped value, or 'x as i64 + one' for the exact value
      4 |     if (x + one == 0) {
        |           ^
1 error, compilation failed
```

Fix: `((x + one) as u8) == 0` for the 8-bit wrap (true here), `x as i64 + one == 0` for the exact sum (false here). With 0.45.12 that comparison compiled and was true. The same holds for `s + t < 0` with `i8` operands and for `(a + b) / 2 < c` with `u8` ones: the rule covers every operator inside the value. `4000000000` fits `u32`, so `a + b > 4000000000` with `u32` operands is that error too; `a + b > 5000000000` is computed at 64 bits. What can change in an existing program: an argument, a `return` or a comparison whose sum passed its operands' width gave the wrapped value and now gives the exact one (`print_int(x + 100)` with `x: u8 = 200` printed 44 and prints 300), and a comparison like `x + 100 < 50` is now that error. An indirect call has no parameter types and keeps the operands' width. Details: [REFERENCE](docs/REFERENCE.md), Type checking.

An element of an array of `i8`, `i16` or `i32` (local, global, through a pointer, a slice) is read with its sign since 0.45.13: `let h: [i16; 2] = [-1, 2]; print_int(h[0])` prints -1. 0.45.12 read it zero-extended (65535), and `let s: i64 = h[0] + h[1]` was 65537; only the cut of a narrow sum hid it.

### `*p` reads its pointee's width and sign (0.45.14)

`*p` reads exactly the bytes of the type `p` points to, with its sign, the same load as an element `p[i]`: one byte for `i8`/`u8`, two for `i16`/`u16`, four for `i32`/`u32`, sign-extended for the signed ones. That holds for any pointer: a name, `*(p + k)`, `*f(x)`, `*(a as *u8)`, `**pp`, volatile or not. `deref.lap` prints `-1`, `65535`, `1`, `-1` and `4`, each on its line:

```
fn first(p: *i8) -> i8 {
    return *p;
}

fn show(x: i64) {
    print_int(x);
    println("");
}

fn main() -> i64 {
    let b: [i8; 4] = [-1, 5, 7, 9];
    let w: [u16; 4] = [65535, 1, 2, 3];
    let p: *i8 = &b[0];
    let q: *u16 = &w[0];
    show(*p);                    // -1: one byte, sign-extended
    show(*q);                    // 65535: two bytes, zero-extended
    if (*p == -1) {
        show(1);
    }
    show(first(p));              // -1
    let v: i64 = *p;
    show(v + *(p + 1));          // 4: -1 + 5
    return 0;
}
```

Before 0.45.14 a non-volatile `*p` read 8 bytes whatever its type: `show(*p)` printed the four bytes of `b` and the four after them as one number (151455231 when those were zero), `*q` printed 844433520197631, `*p == -1` was false, and `first(p)`, `let v: i64 = *p` and an argument took the same 8 bytes. Only a sum given to a wider destination cut a narrow `*p` to its type. Reading 8 bytes of a 1-byte object also read memory that was not the object, past the end of a buffer or of a page. A pointer, an `i64`/`u64` and a struct pointee still read 8 bytes, and so does an address with no pointer type (an integer, a register, a parameter without `: T`). Narrow arithmetic on `*p` follows the rule above: `*p + *p == -2` with `p: *i8` is an `i8` sum compared with a literal that fits, so it is an error (`derefwrap.lap`):

```
derefwrap.lap:4:12: error: '*p + *p' is computed as i8 in this comparison and can wrap around; write '((*p + *p) as i8)' to compare the wrapped value, or '*p as i64 + *p' for the exact value
      4 |     if (*p + *p == -2) {
        |            ^
1 error, compilation failed
```

Fix: `*p as i64 + *p == -2` for the exact sum (true here), or `((*p + *p) as i8) == -2` for the 8-bit one. What can change in an existing program: a `*p` of a narrow type by itself (printed, compared, passed, returned, stored in an `i64`) gives the value of its type instead of the 8 bytes read. In this repository that changed the code of five programs and the output of none (CHANGELOG). Details: [REFERENCE](docs/REFERENCE.md), Pointers.

### A comparison right after `as` (0.45.14)

`as` binds tighter than `<`, but a type name followed by `<` is read as a generic type (`Box<i64>`). When what follows the `<` does not close a list of types with `>`, it is one error that says so and writes the comparison with parentheses (`ascmp.lap`, with `x: u8 = 200` and `one: u8 = 1`):

```
ascmp.lap:4:25: error: 'u8 < 50' after 'as' reads as a generic type; write '((x + one) as u8) < 50' to compare the cast value
      4 |     if ((x + one) as u8 < 50) {
        |                         ^
1 error, compilation failed
```

Fix: `if (((x + one) as u8) < 50)`. The same holds for a pointer cast (`p as *u8 < q` is `write '(p as *u8) < q' ...`). A cast to a generic type is unchanged: `&b as *Box<i64>` compiles. Before 0.45.14 the message was `expected a type, found '50'` (or `expected ',' or '>' after a type argument, found ')'` with a name after the `<`).

### One error for a size cycle through a generic instance (0.45.14)

A cycle through a generic instance with several fields of its type parameter is one error, at the `sizeof` that makes the instance (`sorted.lap`):

```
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

Fix: write the length as a number (`pad: [u8; 16]`). Before 0.45.14 the same error came once per field of the template (`1:24` and `1:31`, on `struct Sorted<T> { lo: T, hi: T, }`).

### `let _ = e;` evaluates every operand (0.45.18)

`let _ = e;` with an operation, a comparison, an index, `*p`, a cast, a field or a literal evaluates it and drops its value: every operand runs, left to right, calls included. From 0.45.18 to 0.45.24 the bare statement `e;` did the same; since 0.45.25 it is an error, and `let _ = e;` is how to write it (below). `estmt_ok.lap` prints `3` and `4`, each on its line:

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

Before 0.45.18 the bare statements `bump(&n) + 1;`, `-bump(&n);` and `bump(&n) == 1;` generated nothing, not even the calls, and the first line printed `0`. What is wrong in such an expression is reported, as anywhere else. `estmt.lap` writes `let _ = bump(n) + 1;`:

```
estmt.lap:8:18: error: argument 1 of 'bump': expected *i64, found i64
      8 |     let _ = bump(n) + 1;
        |                  ^
1 error, compilation failed
```

Before 0.45.18 the bare statement `bump(n) + 1;` compiled (so did `nope + 1;` with `nope` not declared). Fix: what the message says, here `let _ = bump(&n) + 1;`. No program of this repository changed in 0.45.18 ([REFERENCE](docs/REFERENCE.md), Expression statements).

### A frame address does not leave through a local pointer, a call or arithmetic (0.45.18)

The rule of 0.45.17 (below) now also follows a local pointer copied from a parameter or a global (`let o = out; o.next = &t`, also `o = out.next`, `o = gn`, `o = &gp`), a call to a function that keeps its argument past the call (stores it in a global or through one, or passes it to a function that does) or gives it back (`return same(&t)`, `gp = same(&t)`, `let q = same(&t); return q`), and what comes from a frame address: `q + k`, `q - k` with an integer `k`, `&q[i]` and `&q.f` of a pointer `q` that holds one, and `s.ptr` of a slice of a local array. Each function has a summary of what it does with its parameters, worked out before any code is generated. `fcall_ok.lap` prints `7` and `40`, each on its line:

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

`fcall.lap` has the same `keep` and `same`, and `save()` calls `keep(&t)`, `give()` returns `same(q + 8)` with `q = &a[0]` of a local array, and `fill(out: *Node)` stores `&t` through `let o = out;`:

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

Before 0.45.18 all three compiled, and `gp`, the returned pointer and `out.next` pointed into a dead frame. Fix: pass or store the address of a global or of heap memory, or the value itself. `main`, `_start` and a function that never returns may still pass `&x` to `keep`. A method, a generic, a store through another parameter and the order of a block are followed since 0.45.19 (next sections). No program of this repository changed ([REFERENCE](docs/REFERENCE.md), Storing a pointer into the frame).

### A method, a generic, or a store through another parameter does not keep a frame address (0.45.19)

The summary of 0.45.18 now covers a method of an `impl` (`k.keep(&t)`, `keep(k, &t)`: the impl for the receiver's declared type, or every impl by that name when the receiver has no declared type), a generic function (the template's summary stands for its copies; each copy gets its own when it is made), and a function that stores one parameter through another (`fn link(a: *Node, b: *Node) { a.next = b; }`): `link(out, &t)` with `out` a parameter or a global of the caller, or a local pointer that comes from one, is refused; `link(&a, &b)` with two nodes of the caller's frame is fine. `fmeth_ok.lap` prints `7` and `40`, each on its line:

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

`fmeth.lap` passes `&t` to `k.keep`, to a generic `keepg<T>(x: T, p: *i64)` that stores `p` in `gp`, and to `link(out, &t)`:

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

Before 0.45.19 all three compiled. Fix: pass the address of a global or of heap memory, or the value; give `link` two nodes of one frame. Still not followed: the forms listed in [REFERENCE](docs/REFERENCE.md), Storing a pointer into the frame. Until 0.45.19 also an indirect call and a frame address stored through a pointer to a local pointer (`*pq = &t` with `pq = &q`) were not followed, and a method call whose receiver had no declared type could be refused although the impl that ran did not keep the pointer; 0.45.20 handles the three (sections below). No program of this repository changed.

### The frame check follows the order of a block (0.45.19)

A variable holds, at a `return`, a store or a call, what its last assignment before it in the same block gave it; a global set to a frame address (or, in a summary, to a parameter) and set again later in the block, with no call, `return`, `break`, `continue` or other use of it between, does not keep it. `forder_ok.lap` prints `7` and `41`, each on its line:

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

Before 0.45.19 it did not compile. A variable set in a loop or a branch is still judged by every assignment, and the message says so; a call between a store and the reset still counts as keeping it (`forder.lap`):

```
forder.lap:19:14: error: cannot store q in the global 'gp', which outlives the function: it holds &t (line 16), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
     19 |         gp = q;
        |              ^
forder.lap:27:10: error: cannot store &t in the global 'gp', which outlives the function: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     27 |     gp = &t;
        |          ^
```

(the first stores `q` in a loop whose first round still has `q = &t`; the second calls `touch()` between `gp = &t` and `gp = 0`). Fix: store the address of a global or of heap memory, or reset the global before the call. The message no longer ends in `(this check does not follow which assignment runs last)` where the order is followed: 11 `.err` files of `tests/errors/` changed only in that, and `tests/errors/memfix_ret_order.lap` (the documented false positive) compiles. No program of this repository changed otherwise.

### Messages (0.45.19)

- The hosted bounds trap writes `Array bounds error` and a newline (it wrote a backslash and no newline), as the other traps do; the examples of the bounds checks above show it. The `-S` of 143 programs of the repository changes in that one byte of `.data`.
- When nasm refuses the assembly of a program that has an `asm("...")`, the error names that asm instead of calling it a compiler bug. `asmbad.lap` is `fn main() -> i32 { asm("movq rax, nosuchreg"); return 0; }` on four lines; `copihue -c -o asmbad.o asmbad.lap` says

  ```
  copihue: warning: the built-in assembler does not take this program (line 2: asm("...") (user assembly)); falling back to nasm
  output.asm:125: error: symbol `nosuchreg' not defined
  copihue: error: assembler (nasm) failed; the program has asm("...") (asmbad.lap:2, the first one), whose text goes to nasm as it is written: check it against the line of output.asm that nasm names (-S writes that assembly)
  ```

  (the last line was `assembler (nasm) failed; this is a compiler bug, please report it`). Fix the instruction in the asm text (here `mov rax, rbx`, or a register that exists); `-S` writes the assembly with that line.
- `an array of 1 element` (it said `1 elements`), the comparison-width message quotes the expression as written at `-O1` and `-O2` too (`'x + (2 + 3)'`, not `'x + 5'`), and a function named like a built-in without `->` gets the suggestion `'free_fn'` (it said `'free_i64'`).

### A store through a pointer to a local pointer is an assignment of it (0.45.20)

`let pq: **i64 = &q; *pq = &t;` sets `q`: after it, `q` holds `&t`. The frame check now counts such a store as one more assignment of every local whose address is taken (`&q`) and that can hold a pointer (declared as a pointer, or a `let` without a type that is not an integer; since 0.45.23 a store through a pointer whose origin is not followed reaches an integer too): a store through a local pointer (`*pq = e`, `pq[0] = e`, `*b.p = e`, `**ppq = e`), through a global, a frame address given to a function that stores through that parameter (`set(&q, &t)` with `fn set(pp: **i64, v: *i64) { *pp = v; }`), and `atomic_store_release`, `atomic_store_seq_cst`, `swap` and `compare_exchange` on `&q`. Since the address of `q` is taken, which assignment runs last is not followed. An atomic store of `&t` in a global or through a parameter is an error like `gp = &t`. `fwritten_ok.lap` prints `40` and `6`, each on its line:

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

`fwritten.lap` stores `&t` in `q` through `pq` and then `gp = q`, does the same with `set(&q, &t)` and `return q`, and stores `&t` in `gp` with `atomic_store_release(&gp as *volatile u64, &t as u64)`:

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

With 0.45.19 all three compiled (hallazgo 89), and `gp` and the returned pointer pointed into a dead frame. Fix: store the address of a global or of heap memory through the pointer, or keep `q` inside the function. In 0.45.20 every such store counted for every local whose address is taken, so a local pointer that is stored or returned was refused when the function stored a frame address through some other pointer; since 0.45.21 a store counts only for the locals its pointer may point to (below). No program of this repository changed.

### A frame address is not passed to a function pointer (0.45.20)

A call through a local, a parameter or a global that holds a function's address (`let h = &keep; h(&t);`) runs a function that is not known where the call is, so it may keep a pointer it gets. A frame address passed to it, or a variable that holds one, is an error, except in `main`, `_start` and a function that never returns, whose frame lasts as long as the program; a function that passes its pointer parameter to such a call keeps it. `findirect_ok.lap` prints `42`, `40` and `7`, each on its line:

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

`findirect.lap` passes `&t` to `h` (`let h = &keep;`, and `keep` stores its parameter in `gp`), and to `fn call(h: i64, p: *i64) -> i64 { return h(p); }`:

```
findirect.lap:11:14: error: cannot pass &t to 'h', a function pointer: the function it calls is not known here and may keep it after it returns: 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or call the function by its name so that this check can read what it does
     11 |     return h(&t);
        |              ^
findirect.lap:20:24: error: cannot pass &t to 'call', which passes its parameter 'p' to a function pointer, whose function is not known there and may keep it after it returns: 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or make 'call' call that function by its name
     20 |     return call(&keep, &t);
        |                        ^
2 errors, compilation failed
```

With 0.45.19 both compiled. Since 0.45.21 the second message says that `call` passes `p` to a function pointer (in 0.45.20 it said `which keeps its parameter 'p' after it returns (in a global or through one, or by passing it to a function that does)`). Fix: call the function by its name (`peek(&t)`: its summary is read, and one that does not keep the pointer is fine), or pass the address of a global or of heap memory. Refused although safe: a function pointer whose function only reads what it gets. No program of this repository passes a frame address to a function pointer outside `main`.

### The receiver of a method declared without a type (0.45.20)

For `k.keep(&t)` with `let k = e` and no type, the frame check takes the type of `k` from `e` as the compiler binds it: an integer is `i64` (also `2 as u8`, a `u8` variable or a call that returns `u8`), a pointer keeps its type (`&t`, `&s`, `0 as *i64`, a pointer variable or a call that returns one). It then reads only the impl that runs; before, it read every impl named `keep` and refused the call if any of them kept the parameter. A receiver that is a call (`small().keep(&t)`) is read the same way. `frecv_ok.lap` has `impl Keep for i64` that stores `p` in `gp`, and impls for `u8` and `*P` that only read it; it prints `37` and `19`, each on its line:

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

0.45.19 refused both calls. `frecv.lap` has the same `i64` and `u8` impls and calls `k.keep(&t)` with `let k = 2 as u8;`, which runs the impl for `i64` (an untyped `let` of an integer is an `i64`):

```
frecv.lap:21:19: error: cannot pass &t to 'keep', which keeps its parameter 'p' after it returns (in a global or through one, or by passing it to a function that does): 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or make 'keep' copy the value instead of the pointer
     21 |     return k.keep(&t);
        |                   ^
1 error, compilation failed
```

Fix: declare the type you mean (`let k: u8 = 2;` runs the impl for `u8`), or pass the address of a global or of heap memory. A receiver whose type is not followed (an arithmetic expression, a field, an element, an enum) is still compared with every impl by that name.

The same type makes a `let` without a type an integer offset in pointer arithmetic: `foffset.lap` has `let q: *i64 = &t; let k = 8; return q - k;` in `fn below() -> *i64`, which 0.45.19 compiled (it only took a declared integer type as an offset, so `q - k` did not come from `q`):

```
foffset.lap:5:14: error: cannot return q - k: it comes from &t (line 3), and 't' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn below(out: *i64)) and fill it
      5 |     return q - k;
        |              ^
1 error, compilation failed
```

Fix: as for `return &t`, return the value or fill a pointer the caller gives. No program of this repository changed.

### A frame address kept in an element or a field of a local (0.45.21)

`a[0] = &t;` keeps `&t` in the frame's own storage, and `gp = a[0]` takes it back out; 0.45.20 followed neither (hallazgo 94). The frame check now takes a local array or struct as one value that holds what any store into one of its parts gave: `a[i] = e`, `s.f = e`, `s.arr[i] = e`, `a[i].f = e`, a literal (`let s: Box = Box { p: &t, v: 0 };`), a store through a pointer to it (`ps.p = e` with `ps = &s`, `*pa = e` with `pa = &a[0]`), and a function that stores through `&a[0]`. Reading any of its parts (`a[j]`, `s.p`, also through a pointer to it: `ps.p`), copying it whole (`let s2: Box = s;`), returning it by value or storing it in a global gives what it holds, and so does a value read through a local pointer (`gp = *pq` with `pq = &q`). The integer fields of a struct are kept apart: reading `s.v` gives what was stored in an integer field (`s.v = &t as i64`), not the `&t` kept in `s.p`. `fpart_ok.lap` prints `50` and `11`, each on its line:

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

`fpart.lap` stores `&t` in `a[0]` and then `gp = a[0]`, returns a `Box` whose `p` holds `&t`, and sets `ps.p = &t` through `let ps: *Box = &s;` before `gp = s.p`:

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

With 0.45.20 all three compiled, and so did the 21 forms measured (an element, by a variable index, a field, a field array, an array of structs, a copy, a call that keeps it, a store through a parameter, through a pointer to the array or the struct, a function that stores through `&a[0]`, a literal, a whole struct copied or stored, a read through a pointer, a store in a loop). Fix: keep in the array or the struct the value itself, or the address of a global or of heap memory, or use what it points to only inside the function. Refused although safe: the parts of one array or struct are not told apart (but integer fields are), and which store runs last is not followed, so `a[0] = &t; a[1] = &g; gp = a[1];` and `a[0] = &t; a[0] = &g; gp = a[0];` are refused.

A store through a pointer kept in a part of a local is a store through that pointer: `h.next = out; h.next.p = &t;` (with `let h: Holder;` and `struct Holder { next: *Box }`) puts `&t` in the caller's memory. 0.45.20 compiled it, because `h` did not come from `out` (hallazgo 95, 4 forms measured); `fheld.lap`:

```
fheld.lap:8:16: error: cannot store &t through 'h', which comes from the parameter 'out', whose memory the caller keeps: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
      8 |     h.next.p = &t;
        |                ^
1 error, compilation failed
```

Fix: as for any store through `out`, store the value or the address of a global or of heap memory.

### A store through a pointer sets only what the pointer may point to (0.45.21)

In 0.45.20 a store through a local pointer counted as an assignment of every local whose address is taken. The frame check now keeps, for each pointer, the locals it may point into: those of the frame addresses it gets (`&q`, `&a[i]`, `&s.f`, an array), also through a copy of another pointer, a call that gives back its argument, and a pointer read through another one in one step (`*pp`, `ps.next`; since 0.45.22 in any number of steps). A store through it counts only for those. A pointer whose origin it does not follow (a call that does not give back its argument, arithmetic it does not follow; `&P { ... }` until 0.45.23, which points to its literal since) still counts for every local whose address is taken. `ftargets_ok.lap` prints `7`:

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

Of 8 such forms measured, 0.45.20 refused 7. A pointer that may point to more than one local still sets each: in `ftargets.lap`, `pp` is `&q` or, in a branch, `&r`, and `*pp = &t` comes before `gp = r`:

```
ftargets.lap:13:10: error: cannot store r in the global 'gp', which outlives the function: it holds &t (line 12, stored through a pointer to it), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
     13 |     gp = r;
        |          ^
1 error, compilation failed
```

Fix: store the address of a global or of heap memory through `pp`, or keep `r` inside the function.

### An integer set through a pointer, and `&q.a[i]` (0.45.21)

`*pn = &t as i64` with `pn = &n` makes the integer `n` hold `&t`, as a store through a pointer sets a pointer variable since 0.45.20. And `&q.a[i]`, an element of an array field of what a pointer `q` points to, comes from `q` as `&q[i]` and `&q.f` do, also through fields that are structs (`&q.inner.a[i]`). `finto.lap`:

```
finto.lap:8:12: error: cannot return n: it holds &t (line 7, stored through a pointer to it), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); return the value instead (the i64 itself, not its address), or take a pointer from the caller (fn as_integer(out: *i64)) and fill it
      8 |     return n;
        |            ^
finto.lap:14:12: error: cannot return &q.a[1]: it comes from &t (line 13), and 't' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn element(out: *i64)) and fill it
     14 |     return &q.a[1];
        |            ^
2 errors, compilation failed
```

(`as_integer` has `let n: i64 = 0; let pn: *i64 = &n; *pn = &t as i64; return n;`; `element` has `let t: Arr; let q: *Arr = &t; return &q.a[1];` with `struct Arr { a: [i64; 4], n: i64 }`.) With 0.45.20 both compiled. Fix: as for `return &t`. `fn at(q: *Arr) -> *i64 { return &q.a[2]; }`, with `q` from the caller, is fine. No program of `tests/`, `examples/` or `bench/` changed its assembly in any mode for these three rules; one test of a refusal got a second error and was cut down, and one `.err` has the new message of a function pointer (CHANGELOG, 0.45.21). [REFERENCE](docs/REFERENCE.md), Storing a pointer into the frame, lists what is still not followed.

### What a function gives back that it reads through its parameter (0.45.22)

`fn first(pp: **i64) -> *i64 { return *pp; }` gives back what `*pp` holds, not `pp`. 0.45.21 only knew that a function may give back a parameter, so `gp = first(&q)` with `q = &t` compiled. Each function's summary now also says what it may give back that it read through a parameter: in one step (`return *pp`, `return b.p`, `return a[i]`) or in more (`return **ppp`, `return n.next.p`), and whether the last step reads an integer field (`return b.v`), which is kept apart from the pointer fields. A call reads that through its argument, as `*pq` would (also through another function that calls it, a generic, a method, and the atomic loads `atomic_load_*`, `swap`, `fetch_add` and `compare_exchange`, which give back what their pointer held). A call that may give back either of two arguments follows both (0.45.21 followed the first one only). And a read through a pointer whose origin the check does not follow (arithmetic it does not follow, a call that does not give back its argument) may read any local whose address is taken: it gives what any of them holds. `freads_ok.lap` prints `5`, `40` and `4`, each on its line:

```
struct Box { p: *i64, v: i64 }

let g: i64 = 40;
let gp: *i64 = 0;

fn first(pp: **i64) -> *i64 {
    return *pp;
}

fn getv(b: *Box) -> i64 {
    return b.v;
}

fn local() -> i64 {
    let t: i64 = 5;
    let q: *i64 = &t;
    let x: *i64 = first(&q);     // &t, used only here
    return *x;
}

fn global() -> i64 {
    let q: *i64 = &g;
    gp = first(&q);              // &g may be kept
    return *gp;
}

fn field() -> i64 {
    let t: i64 = 3;
    let b: Box = Box { p: &t, v: 4 };
    return getv(&b);             // the integer field, apart from p
}

fn main() -> i64 {
    print_int(local());          // 5
    println("");
    print_int(global());         // 40
    println("");
    print_int(field());          // 4
    println("");
    return 0;
}
```

`freads.lap` keeps `first(&q)` in a global, returns `first(pq)`, and reads `*pp` with `let pp: **i64 = (&q as i64 * 1) as **i64;`, a pointer whose origin is not followed:

```
freads.lap:10:10: error: cannot store first(&q) in the global 'gp', which outlives the function: it comes from &t (line 9), and 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     10 |     gp = first(&q);
        |          ^
freads.lap:17:12: error: cannot return first(pq): it comes from &t (line 15), and 't' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn returned(out: *i64)) and fill it
     17 |     return first(pq);
        |            ^
freads.lap:24:10: error: cannot store *pp in the global 'gp', which outlives the function: it comes from &t (line 22), and 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     24 |     gp = *pp;
        |          ^
3 errors, compilation failed
```

With 0.45.21 all three compiled, and so did the 26 forms measured (the three above, `return b.p`, `return a[i]`, `return n.next.p`, `return **ppp`, an integer read back, through another function, a generic, a method, an atomic load, `swap`, a call that gives back either argument, in a loop, a field of what the call gives, `first(&q) + 8`, kept by a function, stored through a parameter). Fix: keep in what the parameter points to the address of a global or of heap memory, or use what the function gives back only inside the frame. Refused although safe: a read through a pointer whose origin is not followed gives what any local whose address is taken holds, also when the pointer cannot point there. Not followed: a function that keeps (in a global) or stores through another parameter what it reads through a parameter (`fn leak(pp: **i64) { gp = *pp; }`), and a field of a struct a call returns by value (`gp = idb(s).p`); both are followed since 0.45.23 (below).

### A read of more than one step (0.45.22)

0.45.21 followed a value read through a pointer in one step (`*pq`, `ps.p`); a read of more steps (`**ppq`, `pa.next.p`), and the address of a part of what a pointer field points to (`&q.p.a[1]`), was not followed. Each step now reads what may be stored where the pointer of the step before may point. `fchain.lap`:

```
fchain.lap:12:10: error: cannot store **ppq in the global 'gp', which outlives the function: it comes from &t (line 9), and 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     12 |     gp = **ppq;
        |          ^
fchain.lap:22:18: error: cannot store pa.next.p in the global 'gp', which outlives the function: it comes from &t (line 19, stored in an element or a field of 'b'), and 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     22 |     gp = pa.next.p;
        |                  ^
fchain.lap:29:12: error: cannot return &q.p.a[1]: it comes from &t (line 28, stored in an element or a field of 'q'), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn part(out: *i64)) and fill it
     29 |     return &q.p.a[1];
        |            ^
3 errors, compilation failed
```

(`two_steps` has `let q: *i64 = &t; let pq: **i64 = &q; let ppq: ***i64 = &pq; gp = **ppq;`; `field_of_field` has `b.p = &t; a.next = &b; let pa: *Node = &a; gp = pa.next.p;` with `struct Node { p: *i64, next: *Node }`; `part` has `q.p = &t; return &q.p.a[1];` with `let t: Arr; let q: PA;`, `struct Arr { a: [i64; 4] }` and `struct PA { p: *Arr }`.) With 0.45.21 all three compiled, and so did the 8 forms measured (also `let x = **ppq; gp = x;`, `return **ppq`, `***p3`, `ppq[0][0]`, `&pq.p.a[1]`). Fix: as for one step, keep the address of a global or of heap memory there, or use it only inside the frame. `let x: *i64 = **ppq; return *x;` is fine.

### A store through a pointer a call gives back (0.45.22)

`set(next(out), &t)`, with `fn set(pp: **i64, v: *i64) { *pp = v; }` and `fn next(p: **i64) -> **i64 { return p; }`, stores `&t` through `out`; 0.45.21 only looked at an argument that is a name, a field or an element, and compiled it, and also `*next(out) = &t`. The place of such a store is now that of each argument the call may give back, and, when it gives back what it reads through an argument, the place a store through that argument goes. `fthrough_ok.lap` prints `8` and `40`, each on its line:

```
let g: i64 = 40;

fn set(pp: **i64, v: *i64) {
    *pp = v;
}

fn next(p: **i64) -> **i64 {
    return p;
}

fn local() -> i64 {
    let t: i64 = 8;
    let q: *i64 = &g;
    set(next(&q), &t);           // q, in this frame, gets &t
    return *q;
}

fn fill(out: **i64) {
    set(next(out), &g);          // a global's address may be kept
}

fn main() -> i64 {
    let o: *i64 = 0;
    print_int(local());          // 8
    println("");
    fill(&o);
    print_int(*o);               // 40
    println("");
    return 0;
}
```

`fthrough.lap` has `set(next(out), &t);` and `*next(out) = &t;`:

```
fthrough.lap:11:20: error: cannot pass &t to 'set', which stores its parameter 'v' through its parameter 'pp', so it would be stored through the parameter 'out', whose memory the caller keeps: 't' lives in this function's frame, which is gone after the return; pass the address of a global or of heap memory, or make 'set' copy the value instead of the pointer
     11 |     set(next(out), &t);
        |                    ^
fthrough.lap:16:18: error: cannot store &t through the parameter 'out', whose memory the caller keeps: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     16 |     *next(out) = &t;
        |                  ^
2 errors, compilation failed
```

With 0.45.21 both compiled, and so did the 6 forms measured (also `next(&gq)` of a global, a call that gives back either argument, `set(first(out), &t)` through what `first` reads, and a function that does `set(next(out), v)` for its parameter `v`). Fix: as for `set(out, &t)`, pass the address of a global or of heap memory.

### The hint of a frame address returned by main (0.45.22)

`main` and `_start` have no caller, so the hint of `return` of a frame address no longer offers to take a pointer from the caller (0.45.21 wrote `fn main(out: *i64)`, and `fn _start(out: *i64)` when the same file is built for `--flat` with `main` renamed). `fentry.lap` has `let t: i64 = 1; let n: i64 = &t as i64; return n;` in `main`:

```
fentry.lap:4:12: error: cannot return n: it holds &t (line 3), and 't' lives in this function's frame, which is gone after the return; return the value instead (the i64 itself, not its address)
      4 |     return n;
        |            ^
1 error, compilation failed
```

Fix: return the value. No program of `tests/`, `examples/` or `bench/` changed its assembly or stopped compiling in any mode for these four rules; one `.err` has the shorter hint of `main` (CHANGELOG, 0.45.22). [REFERENCE](docs/REFERENCE.md), Storing a pointer into the frame, lists what is still not followed.

### What a function keeps or stores that it reads through its parameter (0.45.23)

`fn leak(pp: **i64) { gp = *pp; }` keeps in a global what `pp` points to, not `pp`; `fn put(o: **i64, pp: **i64) { *o = *pp; }` stores it through `o`. 0.45.22 said in a function's summary what it gives back that it reads through a parameter, not what it keeps or stores, so `leak(&q)` and `put(out, &q)` with `q = &t` compiled. The summary now also says what a function keeps after it returns (in a global, through one, or by passing it to a function that does) and what it stores through each other parameter, of what it reads through a parameter, in the same four ways as what it gives back (one step or more, an integer field apart). The caller reads that through its argument: kept or stored where it outlives the frame, a frame address there is an error; stored through a pointer to a local, the local gets it. Also through a `let`, another function, a generic, a method, a function pointer the function calls with it, a loop, and an atomic store. `fkeeps_ok.lap` prints `40`, `6` and `3`, each on its line:

```
struct Box { p: *i64, v: i64 }

let g: i64 = 40;
let gp: *i64 = 0;
let gx: i64 = 0;

fn leak(pp: **i64) {
    gp = *pp;
}

fn leak_int(b: *Box) {
    gx = b.v;
}

fn put(o: **i64, pp: **i64) {
    *o = *pp;
}

fn keep_global() -> i64 {
    let q: *i64 = &g;
    leak(&q);                    // keeps &g
    return *gp;
}

fn put_into_local() -> i64 {
    let t: i64 = 6;
    let q: *i64 = &t;
    let r: *i64 = &g;
    put(&r, &q);                 // r gets &t, used only here
    return *r;
}

fn keep_int_field() -> i64 {
    let t: i64 = 1;
    let b: Box;
    b.p = &t;
    b.v = 3;
    leak_int(&b);                // keeps the integer field, apart from p
    return gx;
}

fn main() -> i64 {
    print_int(keep_global());    // 40
    println("");
    print_int(put_into_local()); // 6
    println("");
    print_int(keep_int_field()); // 3
    println("");
    return 0;
}
```

`fkeeps.lap` has the same `leak` and `put`, and calls them with `let q: *i64 = &t;`:

```
fkeeps.lap:14:10: error: cannot pass &q to 'leak', which keeps what it reads through its parameter 'pp' after it returns (in a global or through one, or by passing it to a function that does): what is read through it holds &t (line 13), and 't' lives in this function's frame, which is gone after the return; store in what &q points to the address of a global or of heap memory, or make 'leak' copy the value it reads instead of the pointer
     14 |     leak(&q);
        |          ^
fkeeps.lap:20:14: error: cannot pass &q to 'put', which stores what it reads through its parameter 'pp' through its parameter 'o', so it would be stored through the parameter 'out', whose memory the caller keeps: what is read through it holds &t (line 19), and 't' lives in this function's frame, which is gone after the return; store in what &q points to the address of a global or of heap memory, or make 'put' copy the value it reads instead of the pointer
     20 |     put(out, &q);
        |              ^
2 errors, compilation failed
```

With 0.45.22 both compiled, and so did the 29 forms measured (also `let r = *pp; gp = r;`, through another function, two steps, a field, a field of what a field points to, an integer field that holds `&t as i64`, a field of a global, an array, a method, a generic, a function pointer, a loop, a store into a global, a field or a local that is then stored or returned, and `atomic_store_release(o, *p)`). Fix: keep in what the argument points to the address of a global or of heap memory, or make the function copy the value it reads (`gx = **pp`) rather than the pointer. Refused although safe: a variable whose address is taken has no order (as before), so `let q: *i64 = &t; q = &g; leak(&q);` is refused, as `gp = first(&q)` already was in 0.45.22.

### A part of the struct a call returns by value (0.45.23)

`gp = idb(s).p`, with `fn idb(s: S) -> S { return s; }` and `s.p = &t`, stores `&t`; 0.45.22 followed `let r = idb(s); gp = r.p;` but not the field of the call itself. A part of a struct a call returns by value (`f(x).p`, `f(x).s.p`, `f(x).a[i]`) now comes from where the call's value does. And since a function's summary says which arguments it may give back but not in which field, a struct that gets a frame address from a call has it in its integer fields too: `fn mki(x: *i64) -> S { return S { p: 0, v: x as i64 }; }` puts it in `v`, and `let r: S = mki(&t); gx = r.v;` compiled in 0.45.22. `fpart_ok.lap` prints `43` and `7`, each on its line:

```
struct S { p: *i64, v: i64 }

let g: i64 = 40;
let gp: *i64 = 0;
let gx: i64 = 0;

fn mk(x: *i64, v: i64) -> S {
    return S { p: x, v: v };
}

fn global_field() -> i64 {
    gp = mk(&g, 0).p;            // &g may be kept
    return *gp + 3;
}

fn int_field() -> i64 {
    gx = mk(&g, 7).v;
    return gx;
}

fn main() -> i64 {
    print_int(global_field());   // 43
    println("");
    print_int(int_field());      // 7
    println("");
    return 0;
}
```

`fpart.lap` has `idb` and `mki` as above:

```
fpart.lap:18:17: error: cannot store idb(s).p in the global 'gp', which outlives the function: it comes from &t (line 17, stored in an element or a field of 's'), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
     18 |     gp = idb(s).p;
        |                 ^
fpart.lap:24:12: error: cannot store r.v in the global 'gx', which outlives the function: it comes from &t (line 23), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
     24 |     gx = r.v;
        |            ^
2 errors, compilation failed
```

With 0.45.22 both compiled, and so did the 11 forms measured (also `return idb(s).p`, `mk(&t).p` stored, through a `let`, passed to a function that keeps it, stored through a parameter, `mkw(&t).s.p`, `mkw(&t).a[0]`, `mk(&t).p as i64`, and `mki(&t).v`). Fix: as for any store of a frame address. Refused although safe: an integer field of a struct a call returns when the call gets a frame address and puts it in another field (`gx = mk(&t, 0).v`); use that field inside the frame, or give the call the address of a global.

### A value read through `&P { ... }`, and an integer set through a pointer not followed (0.45.23)

`&P { ... }` is storage of the frame. 0.45.22 treated a pointer to it as one whose origin is not followed, which reads what the locals whose address is taken hold, not what the literal's fields hold: `let q: *P = &P { p: &t, v: 0 }; gp = q.p;` compiled. A pointer to the literal now reads, and stores into, what its fields hold, its integer fields apart. And a store through a pointer whose origin is not followed now reaches every local whose address is taken, also an integer or an array of integers (0.45.22 left those out, so `*pn = &t as i64` with `pn = opaque(&n)` and then `gx = n` compiled). `flit_ok.lap` prints `6` and `9`, each on its line:

```
struct S { p: *i64, v: i64 }

fn opaque(p: *i64) -> *i64 {
    return (p as i64 * 1) as *i64;
}

fn literal_in_frame() -> i64 {
    let t: i64 = 2;
    let q: *S = &S { p: &t, v: 4 };
    return q.v + *q.p;           // read only here
}

fn number_not_followed() -> i64 {
    let n: i64 = 0;
    let pn: *i64 = opaque(&n);
    *pn = 9;                     // a number, not an address
    return n;
}

fn main() -> i64 {
    print_int(literal_in_frame());    // 6
    println("");
    print_int(number_not_followed()); // 9
    println("");
    return 0;
}
```

`flit.lap` has the same `opaque`:

```
flit.lap:13:12: error: cannot store q.p in the global 'gp', which outlives the function: it comes from &t (line 12), and 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     13 |     gp = q.p;
        |            ^
flit.lap:21:10: error: cannot store n in the global 'gx', which outlives the function: it holds &t (line 20, stored through a pointer to it), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
     21 |     gx = n;
        |          ^
2 errors, compilation failed
```

With 0.45.22 both compiled, and so did the 8 forms measured (also `return q.p`, `q.p = &t` and a copy of `q` before the read, an integer field of the literal that holds `&t as i64`, `return n`, and an element of an integer array). Fix: as for any store of a frame address. Refused although safe: an integer whose address is taken, when a store through a pointer whose origin is not followed writes a frame address (as a pointer was already).

### The message of a value read through a pointer (0.45.23)

A value that got a frame address by a read through a pointer holds what any assignment stored where the pointer may point; the message said `(this check does not follow which assignment runs last)`, which is about the assignments of the variable itself. It now says that the value was read through a pointer. `fmsg.lap` has `let q: *i64 = &g; let pq: **i64 = &q; *pq = &t; let r: *i64 = *pq; gp = r;`:

```
fmsg.lap:10:10: error: cannot store r in the global 'gp', which outlives the function: it holds &t (line 8, stored through a pointer to it and read back through a pointer), and 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     10 |     gp = r;
        |          ^
1 error, compilation failed
```

(0.45.22 wrote `(line 8, stored through a pointer to it)` and the sentence of the order.) Without the store through `pq` it says `(line N, read through a pointer)`. Fix: as before. No program of `tests/`, `examples/` or `bench/` changed its assembly or stopped compiling in any mode for these rules; one `.err` has the new message (`memfix_frame_chain.err`, CHANGELOG, 0.45.23).

### Two values of a system call: `syscall2` and `-> (i64, i64)` (0.45.24)

In the Linux x86-64 convention `rax` holds the number and the result, and `rdx` the third argument; a kernel can also give a second result in `rdx` (a `wait` that gives the pid and the exit code). `let (a, b) = syscall2(nr, a1, ..., a6);` loads the registers as `syscall(nr, ...)` does (`rax` the number, then `rdi`, `rsi`, `rdx`, `r10`, `r8`, `r9`), executes `syscall`, and stores `rax` in `a` and `rdx` in `b`, both `i64`. The parentheses are the tuple syntax of the language specification (`let (x, y) = pair;`); the compiler takes it only for these two values. `_` drops one of them. They are two ordinary locals of the block. Linux returns only `rax` and keeps `rdx`, so on Linux the second value is the third argument. `spair_ok.lap` prints `hi`, `3` and `3`, each on its line:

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

`rdx` is read only there. `syscall2` where there is no second value (a `let` of one name, a statement, an operand, an argument) would lose it, so it is an error. `sone.lap` has `let pid = syscall2(61, 0 - 1, 0, 0);`:

```
sone.lap:2:15: error: syscall2() gives two values (rax and rdx); read them with let (a, b) = syscall2(nr, ...), or call syscall(nr, ...) for rax alone
      2 |     let pid = syscall2(61, 0 - 1, 0, 0);
        |               ^
1 error, compilation failed
```

Fix: `let (pid, code) = syscall2(61, 0 - 1, 0, 0);`, or `let pid = syscall(61, 0 - 1, 0, 0);` for `rax` alone. The other way, `let (a, b)` of anything that gives one value (`syscall`, a function, a number) is an error; `slet.lap` has `let (pid, code) = syscall(61, 0 - 1, 0, 0);`:

```
slet.lap:2:10: error: let (pid, code) takes two values, and only syscall2(nr, ...) gives two (rax and rdx); for one value write let pid = ...;
      2 |     let (pid, code) = syscall(61, 0 - 1, 0, 0);
        |          ^
1 error, compilation failed
```

Fix: `syscall2(...)`, or `let pid = syscall(...);`. `syscall2()` without the number, more than 6 arguments, a type on a name (`let (a: i64, b)`: both are `i64`), and `let (a, b)` outside a function (a global holds one value) are errors too, each with its message (REFERENCE).

In a kernel, a `syscall fn` declared `-> (i64, i64)` gives both with `return (a, b);`: `a` in `rax`, `b` in `rdx`, and the `sysret` epilogue leaves them as they are. Off the end it gives `(0, 0)`, not the `rdx` the body left. `skernel_ok.lap` compiles with `--freestanding`:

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

`tests/memfix/kernel_syscall_pair.lap` is that in full: it enters ring 3 with `iretq`, and ring 3 checks each pair, all six arguments, `(0, 0)` off the end, `_` and a loop, and writes `MEMOK` through the kernel under QEMU at `-O0` and `-O2`, with and without `--checked`. With the `xor rdx, rdx` of the end taken out of its assembly it writes `FAILC`. Every `return` of such a function gives two values; `sret1.lap` has `return pid;`:

```
sret1.lap:2:5: error: 'sys_call' returns two values (rax and rdx); write return (a, b);
      2 |     return pid;
        |     ^
1 error, compilation failed
```

Fix: `return (pid, 0);`. Only a syscall function returns two values; `splain.lap` has `fn split(x: i64) -> (i64, i64)`:

```
splain.lap:1:4: error: only a syscall function returns two values (in rax and rdx, to let (a, b) = syscall2(...)); 'split' can return a struct
      1 | fn split(x: i64) -> (i64, i64) {
        |    ^
1 error, compilation failed
```

Fix: `struct Split { q: i64, r: i64 }` and `-> Split`. `return (a, b)` in a function of one value, a type other than `i64` (`-> (u8, i64)`), and a struct as one of the values are errors; `&t` as one of them is the error of `return &t`.

A syscall function is entered by the `syscall` instruction and returns with `sysret` to the ring 3 address in `rcx`, so a call to it never comes back. 0.45.23 compiled `sys_call(61, 0)` to `call sys_call`; it is an error now, and says how ring 3 reads it. `scall.lap` has `let r = sys_call(61, 0);`:

```
scall.lap:6:13: error: 'sys_call' is a syscall function: the syscall instruction enters it and it returns with sysret to ring 3, so it cannot be called; ring 3 reads its two values with let (a, b) = syscall2(nr, ...)
      6 |     let r = sys_call(61, 0);
        |             ^
1 error, compilation failed
```

(For a function of one value it ends `ring 3 reads its value with syscall(nr, ...)`.) Fix: put what the kernel also needs in a plain function that the syscall function calls. `&sys_call` (for `LSTAR`) stays allowed; since 0.45.26 the address may not go where it could be called (below), and a call to an `interrupt fn` is the same error.

`syscall`, `syscall6` and `syscall2` are one builtin in every mode. In a hosted program 0.45.23 emitted nothing for `syscall()` with no arguments, so `naked fn yield_raw() { rax = 24; syscall(); }` gave back 24; it is the instruction now, as in `--freestanding`, and `tests/lang/syscall_bare.lap` prints `0` and `0`, each on its line. A seventh argument, which a hosted program dropped, is an error; `shosted7.lap` has `let r = syscall(1, 1, 0, 0, 0, 0, 0, 99);`:

```
shosted7.lap:2:13: error: syscall() takes at most 6 arguments
      2 |     let r = syscall(1, 1, 0, 0, 0, 0, 0, 99);
        |             ^
1 error, compilation failed
```

Fix: the number and at most six arguments. Of the programs of `tests/`, `examples/` and `bench/`, none stopped compiling in any mode; two `--freestanding` tests built as hosted programs (only in that comparison), `tests/freestanding/insns.lap` and `rax_branch.lap`, gain the `syscall` line of their `syscall()`.

### A call statement that drops any enum is an error (0.45.25)

The rule of 0.45.17 (a dropped `Result`, below) covers every enum now: a call that is the whole statement and returns an enum, with or without `Ok` and `Err`, generic or not, a method or a function, is an error. An enum returned is a decision; `let _ = f(...);` drops it on purpose. `edrop_ok.lap` prints `40`:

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

0.45.24 compiled it (also `find(5);` with `-> Option<i64>`, `wrap(5);` of a generic, `k.get();` of a method, and the same in an `if` or a loop). Fix: `match` it, or `let _ = look(5);`. `?` is offered only for an enum with `Ok` and `Err`. A method is named as the source writes it (`write 'let _ = k.get();'`; 0.45.24 named the symbol of the impl, `chk$Chk$i64`, also for a `Result`). `let r = look(0);` with `r` never read is the same error since 0.45.26 (below). No program of `tests/`, `examples/` or `bench/` dropped an enum ([REFERENCE](docs/REFERENCE.md), A discarded enum).

### A statement that only computes a value is an error (0.45.25)

A statement that is an operation, a comparison, `&&` or `||`, a unary operator, an index, `*p`, `&x`, a cast, a field, a literal or a name computes a value and drops it. Since 0.45.18 it was evaluated, so `x == 1;` compiled and did nothing, where `x = 1;` was almost always meant, and a `for` step `i + 1` never moved `i`. Now it is an error that says what to write; `let _ = e;` computes it and drops the value on purpose. `dval_ok.lap` prints `32`:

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

0.45.24 compiled all three. Fix: what the message says; the assignment is offered when the left side is a place (a name, an element, a field, `*p`). A call or an assignment alone is still a statement. Two programs of the suite wrote such statements on purpose, the tests of 0.45.18 that show they are evaluated (`tests/lang/expr_stmt.lap`, `tests/memfix/kernel_expr_stmt.lap`); they write `let _ = e;` now, with the same assembly ([REFERENCE](docs/REFERENCE.md), Expression statements).

### Every frame slot is whole qwords (0.45.25)

A local struct whose size is not a multiple of 8 (a `packed struct` of 17 bytes, a struct of three `u8`) took exactly its size in the frame, so every local after it was misaligned: an `i64` after the packed struct sat at `rbp-25`. An atomic on it (`fetch_add`, a `lock xadd`) could cross a cache line (a split lock: slow, and a `SIGBUS` on Linux with `split_lock_detect=fatal`), and an atomic load (a `mov`) was not one access for another thread. Now every slot (a local, the copy of a struct parameter, a temporary) is whole qwords, and the slot of a type that asks for `align(16)` or more starts 16-aligned from `rbp`, which is 16-aligned when the function is entered as System V calls it (a hosted program, and a kernel whose entry stack follows that rule). `falign_ok.lap` prints `0`, `0` and `9`, each on its line:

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

With 0.45.24 `cnt` was at `rbp-25` and `v` at `rbp-41`: it printed `7` and `7`. There is no error to fix: the layout changes. No struct changes its size, its alignment or the offsets of its fields; only frame offsets move. A slot is aligned to at most 16 (`rbp` is not aligned further): in 0.45.25 a local of a type that asks for `align(64)` was 16-aligned, and since 0.45.26 it is an error (below); a global keeps 64. Of `tests/`, `examples/` and `bench/`, 20 programs change their assembly (frame offsets only; CHANGELOG lists them), and two flat images move with them (`tests/expected/flat/min_kernel.hex`, `ptr_keep.hex`), as do the QEMU images of `tests/usermode` and `tests/ctx`. Tests: `tests/lang/frame_align.lap`, and `tests/memfix/kernel_frame_align.lap` under QEMU (`FAIL01` with 0.45.24).

### A syscall function clears the general registers it does not return (0.45.25)

The epilogue of a `syscall fn` restored `rcx`, `r11` and `rsp` and wrote `rax` (and `rdx` for `-> (i64, i64)`), and left every other register as the body left it, so ring 3 got kernel data: measured under QEMU with 0.45.24, after a body that called `six(0x1111, ..., 0x6666)` ring 3 read `0x3333` in `rdx`, `0x2222` in `rsi`, `0x1111` in `rdi`, `0x5555` in `r8`, `0x6666` in `r9` and `rbx`, and after one that called `fill(&buf)` it read the address of `buf` on the kernel's syscall stack (`0x5fc8`) in `rdi` and `rbx`. Now the epilogue clears `rbx`, `rsi`, `rdi`, `r8`, `r9`, `r10` and `rdx` (not for a function of two values) before `sysret`; `rbp` and `r12` to `r15` are kept by the body as always. The end of `sclear_ok.lap` (`--freestanding`) is:

```
.Lret_sys_call:
    leave
    xor ebx, ebx
    xor esi, esi
    xor edi, edi
    xor r8d, r8d
    xor r9d, r9d
    xor r10d, r10d
    xor edx, edx
    pop r11
    pop rcx
    pop rsp
    o64 sysret
```

Nothing to fix in a program: those registers held what the kernel left, never what ring 3 put there, so nothing that worked depended on them. Every program with a `syscall fn` changes its assembly by those lines. The epilogue does not clear the `xmm` registers: since 0.45.26 the compiler emits no `xmm` instruction in a syscall function, but one the body's own `asm` writes reaches ring 3 (below). Test: `tests/memfix/kernel_syscall_clear.lap` under QEMU (`FAILA` with 0.45.24).

### The address of a function that returns an enum, a struct or a slice (0.45.25)

Such a function writes its result where its caller points `rdi`. A call through a function pointer does not know that: it passes its first argument in `rdi`, and the function writes through it. 0.45.24 compiled `let f = &look; f(5);`, which wrote the enum at address 5 (also `look` as a value, `label_addr(look)`, a table of addresses, and a function pointer parameter). Now taking that address is an error. `fnaddr_ok.lap` prints `50`:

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

Fix: call it by name, or wrap it in a function that returns a number (as `look_n`) or fills a pointer it gets. No program of this repository took such an address. Test: `tests/errors/memfix_fn_addr_sret.lap`.

### A frame slot of a type that asks for more than 16 is an error (0.45.26)

`rbp` is 16-aligned and no more, so a slot of the frame cannot be aligned further. Until 0.45.25 a local, the copy of a parameter, or a temporary (a struct literal, the result of a call) of a type that asks for `align(32)` or `align(64)` was 16-aligned only: measured under QEMU with 0.45.25, an `align(64)` local at `0x30` and a parameter copy at `0x20` (mod 64). Realigning the frame would mean addressing the locals and the stack arguments from another register; no program of this repository has such a slot, so it is an error, which says what to write instead: a global keeps its alignment, and a function fills one through a pointer. In the same change, an array local of a type that asks for `align(16)` starts 16-aligned (it took a qword's alignment: `[V; 2]` after an `i64` was at `rbp-40`). `fwide_ok.lap` prints `0`, `0` and `14`, each on its line:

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

With 0.45.25 `m` was at `rbp-40`, and the second line was `8`. A local of `Line` (`fwide.lap`):

```
fwide.lap:4:9: error: 't' is a Line, which asks for align(64), and the frame is aligned to 16 at most (so is rbp); declare it outside the function, where it keeps align(64)
      4 |     let t: Line = Line { a: 1, b: 2 };
        |         ^
1 error, compilation failed
```

0.45.25 compiled it. Fix: a global (`let t: Line;` outside the function), filled through a pointer as `fill` does. A struct that holds a `Line`, an array of `Line`, a parameter `l: Line` (take a `*Line`), a literal `Line { ... }` built in the frame (`&Line { ... }`, `return Line { ... }`) and the `Line` a call returns into a temporary (`g = mk();`, `mk().a`) are the same error, each with its message. No struct changes its size or its alignment, and no program of `tests/`, `examples/` or `bench/` changes. Tests: `tests/errors/memfix_frame_align_wide.lap`, `tests/lang/frame_align_arr.lap`, and `tests/memfix/kernel_frame_align_wide.lap` under QEMU (`FAIL01` with 0.45.25).

### The compiler emits no xmm code in a syscall or interrupt function (0.45.26)

Copihue has no floating-point type; the only code the compiler emits on `xmm` registers is two byte loops of hosted `-O2` (`(buf[i] + i + r) & 255` is `paddb`; `sum = sum + a[i]` with `b[i] = (b[i] + imm) & 255` is `psadbw` and `paddb`, on `xmm0`-`xmm4`). Measured with 0.45.25: in a `syscall fn` or an `interrupt fn` built hosted `-O2` or `-c -O2`, those loops wrote `xmm0`-`xmm4` (11 and 15 instructions), so a syscall function gave ring 3 kernel bytes and a running sum in them, and an interrupt function overwrote the `xmm` registers of the code it interrupted (it saves only the general registers). Now those two functions take the scalar loop; every other function keeps its `xmm` loop. `--freestanding` and `--flat` never emitted them: measured under QEMU, ring 3 gets `xmm0`-`xmm4` back as it set them after a syscall whose body runs both loops, copies a 64-byte struct and copies bytes. Nothing to fix in a program, and no program of this repository changes. Tests: `tests/memfix/syscall_xmm.lap` (its `-S` at `-O0` and `-O2`, hosted and `-c`: no `xmm` instruction in the syscall and interrupt functions, the loop kept in `main`; 0.45.25 fails it), and `tests/memfix/kernel_syscall_xmm.lap` under QEMU.

What 0.45.26 does **not** do: the epilogue of a `syscall fn` or an `interrupt fn` does not clear or restore the `xmm` registers. It only keeps the compiler's own code out of them, which mattered only in hosted `-O2` and `-c -O2`. A value the body writes in an `xmm` register with its own `asm` reaches ring 3 after `sysret`, or the interrupted code after `iretq`, and the compiler does not check it. Measured under QEMU with 0.45.28 at `-O0` and `-O2`: `tests/memfix/kernel_syscall_xmm.lap` with `asm("pxor xmm1, xmm1");` added to the body of call 7 prints `FAILC` (ring 3 gets 0 in `xmm1`, not the pattern it set). Fix: save the register before your `asm` writes it and put it back before the function returns. With these lines in that body the same kernel prints `MEMOK`:

```copihue
let xkeep: [u8; 16];

syscall fn sys_one(nr: i64, a1: i64) -> i64 {
    if (nr == 7) {
        asm("movdqu [xkeep], xmm1");
        asm("pxor xmm1, xmm1");          // the body's own use of xmm1
        asm("movdqu xmm1, [xkeep]");
        return 70;
    }
    return a1;
}
```

One global save area serves one CPU and one entry at a time; an interrupt function that can be entered again while it runs needs its own area per entry (not measured here).

### An enum a `let` keeps and never reads is an error (0.45.26)

The rule of the dropped enum (above) covers its second half: `let r = look(5);` with `r` never read drops the decision as surely as `look(5);`. Any read of `r` keeps it (a `match`, an argument, a copy, a field), and a local only written again (`r = look(1);`) is not read. The result of a method is an enum local too: with 0.45.25 `let m = k.get();` of a method that returns an enum made `m` the address of a temporary, and `match m` compared that address with the tags, so no arm matched and the program stopped at `ud2`; a method that returns a struct (`let p = k.mk();`) was an error. `eunread_ok.lap` prints `90`:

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

With `r` never read (`eunread.lap`):

```
eunread.lap:9:9: error: the result of 'look' is kept in 'r', which is never read; match it, or write 'let _ = look(5);' to drop it on purpose
      9 |     let r = look(5);
        |         ^
1 error, compilation failed
```

0.45.25 compiled it (also with a type, an `Ok`/`Err` enum, where `use '?'` is offered, a generic, a method, and inside a block). Fix: `match` it, or `let _ = look(5);`. A read by another local of the same name counts as a read, so a local that is read is never refused. No program of this repository changes. Tests: `tests/errors/memfix_enum_unread.lap`, `tests/lang/enum_let_read.lap`, and `tests/memfix/kernel_enum_method.lap` under QEMU (with 0.45.25 it stops at the `ud2`).

### The address of a syscall or interrupt function, and a call to an interrupt function (0.45.26)

The CPU enters such a function (the `syscall` instruction, an IDT gate) and it returns with `sysret` or `iretq`, so a call through a pointer to it does not come back, and the type of a function pointer does not say what it points to. Its address may be used as a number: in arithmetic (the fields of an IDT gate), by a built-in (`wrmsr`), held by a local, or passed to a parameter whose function does only that. A call through it, a `return` of it, a store of it as it is (a table read back and called), and passing it where it may be called (an indirect call, `thread_spawn`, a method, a generic, a function without a body here, a parameter whose function calls, returns, stores or passes it on) are errors. A call to an interrupt function by name is the error of a syscall function (0.45.24): `tick();` compiled, and `iretq` took the return address as `rip` and the caller's frame as `cs`, `rflags`, `rsp` and `ss`. `eaddr_ok.lap` builds with `--freestanding`:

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

`eaddr.lap` (`--freestanding`) calls through a local, by name, and through a parameter:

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

0.45.25 compiled all three. Fix: write the address into an IDT gate or an MSR, directly or through a parameter used only that way; let the CPU run an interrupt function for its vector. A local that holds the address is followed wherever it is used in the function, whatever is assigned to it later. A `data` block that names a function is not followed. The 16 places of this repository that took such an address (`set_gate(n, &isr)` 9 times in 6 programs, `wrmsr(0xC0000082, &sys)` in 3, `program_syscall(&sys_write)` in 2, `let h = &timer;` read as a number in 1) build as before, and no program changes. Tests: `tests/errors/memfix_entry_address.lap`, `memfix_interrupt_fn_call.lap`, and `tests/memfix/kernel_entry_address_ok.lap` under QEMU (gates through a local, `label_addr`, a cast and a chain of parameters, then `int 32` to `int 34`).

### `q - k` of a frame address, for any `k` that is not an address (0.45.27)

The frame check followed `q - k` only when `k` was a literal, a variable of an integer type, or arithmetic of those; with `k` a global, a field, an element, a call, `*p`, a method, `sizeof` or a `let` of one of those, the address of a local left the frame. Now `q - k` comes from `q` unless `k` is an address as its declarations say (`&x`, a string, a cast to a pointer, a variable, a call, a global or a field whose type is a pointer): then it is a difference of two addresses, a number. `qk_ok.lap` prints `27`:

```
let gk: i64 = 8;

fn gap() -> i64 {
    let a: [i64; 4] = [1, 2, 3, 4];
    let q: *i64 = &a[3];
    let p0: *i64 = &a[0];
    let d: i64 = q - p0;         // two addresses: a number
    return d + *(q - gk);        // q - gk stays in the frame: a[2]
}

fn main() -> i64 {
    print_int(gap());            // 27
    println("");
    return 0;
}
```

`qk.lap` returns `&t - gk`:

```
let gk: i64 = 8;

fn below() -> *i64 {
    let t: i64 = 1;
    return &t - gk;
}

fn main() -> i64 {
    return 0;
}
```

```
qk.lap:5:15: error: cannot return &t - gk: it comes from &t (line 5), and 't' lives in this function's frame, which is gone after the return; return the value instead (declare the function '-> i64'), or take a pointer from the caller (fn below(out: *i64)) and fill it
      5 |     return &t - gk;
        |               ^
1 error, compilation failed
```

0.45.26 compiled it, and the 12 other forms measured. Fix: as for any frame address that leaves. An element or a value read through a pointer counts as an offset even when it holds an address, so `&t - ptrs[0]` stored in a global is refused although it is a number; write the difference from two pointer variables. Tests: `tests/errors/memfix_frame_offset_any.lap`, `tests/lang/frame_parts_ok.lap`.

### An asm and an address of the frame (0.45.27)

The frame check does not read assembly. In a function whose frame ends when it returns (not `main`, `_start` or one that never returns; a `naked` function has no frame of its own), these are errors: an `asm` that reads `rbp` or `rsp` as a value (an operand after the first, `push` or `xchg`, the memory operand of `lea`; `mov rax, [rbp-8]` and `sub rsp, 32` do not); an `asm` that moves data in a function that takes an address of its frame, since that address may be in a register or a local the `asm` reads; and passing an address of a frame to a function that has an `asm` that moves data, which may keep it (and what it reads through it). An `asm` made only of `cli`, `sti`, `hlt`, `nop`, `pause`, `cld`, `std`, `clc`, `stc`, `cmc`, a fence, `ud2`, `int3` or labels moves no data. `asm_ok.lap` prints `42`:

```
let gres: i64 = 0;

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

fn main() -> i64 {
    print_int(twice());          // 42
    println("");
    return 0;
}
```

`asm.lap` stores `rbp`, a register that may hold `&t`, and its parameter in `gp`:

```
let gp: *i64 = 0;

fn leak() {
    asm("mov [gp], rbp");
}

fn stash() {
    let t: i64 = 1;
    let q: *i64 = &t;
    asm("mov [gp], rax");
}

fn put(p: *i64) {
    asm("mov [gp], rdi");
}

fn pass() {
    let t: i64 = 1;
    put(&t);
}

fn main() -> i64 {
    return 0;
}
```

```
asm.lap:4:5: error: this asm reads rbp, an address of this function's frame, which is gone after the return, and the frame check does not read assembly to see where it goes; take the address in the language (&x as i64), which the check follows, or keep the asm in main, _start or a function that never returns
      4 |     asm("mov [gp], rbp");
        |     ^
asm.lap:10:5: error: this asm is in a function that takes &t (line 9), an address of its frame, and the frame check does not read assembly, so it cannot tell whether the asm keeps that address after the return; move the asm to a function that gets only values (no address of a frame), or keep that storage in a global or in heap memory
     10 |     asm("mov [gp], rax");
        |     ^
asm.lap:19:9: error: cannot pass &t to 'put', which has an asm, and the frame check does not read assembly: it may keep its parameter 'p' after it returns: 't' lives in this function's frame, which is gone after the return; pass the value itself, or the address of a global or of heap memory
     19 |     put(&t);
        |         ^
3 errors, compilation failed
```

0.45.26 compiled all three (10 forms measured). Fix: what each message says. The rule refuses safe code too (an `asm("int 32")` after `lidt(&idtr)` in the same function); two kernels of this repository did that and now load the descriptor in a function of their own (`tests/usermode/kernel.lap`, `tests/memfix/kernel_entry_address_ok.lap`; the first also read `rbp` in its `interrupt fn` and now takes `&here` of a local). Tests: `tests/errors/memfix_frame_asm.lap`, and `tests/memfix/kernel_frame_parts_ok.lap` under QEMU.

### An integer field of a struct, into a function and out of one (0.45.27)

A function's summary now says which parameters it may give back in an integer field of the struct it returns, so `gx = mk(&t, 7).v` stores the 7 when `mk` puts `&t` in `p` and its second argument in `v` (0.45.26 refused it: the frame address could be in any field). And an integer field of a struct passed by value brings what the caller put there: with 0.45.26 `fn keepv(b: S) { gx = b.v; }` with `s.v = &t as i64; keepv(s);` compiled (hallazgo 109; 4 forms, also giving `b.v` back or rebuilding the struct). `parts_ok.lap` prints `20`:

```
struct S { p: *i64, v: i64 }

let gx: i64 = 0;

fn mk(x: *i64, n: i64) -> S {
    return S { p: x, v: n };
}

fn count() -> i64 {
    let t: i64 = 5;
    gx = mk(&t, 7).v;            // v holds n, not &t
    let r: S = mk(&t, 8);
    return gx + r.v + *r.p;
}

fn main() -> i64 {
    print_int(count());          // 20
    println("");
    return 0;
}
```

`parts.lap` hides `&t` in an integer field:

```
struct S { p: *i64, v: i64 }

let gx: i64 = 0;

fn keepv(b: S) {
    gx = b.v;
}

fn hide() {
    let t: i64 = 1;
    let s: S = S { p: 0, v: 0 };
    s.v = &t as i64;
    keepv(s);
}

fn main() -> i64 {
    return 0;
}
```

```
parts.lap:13:11: error: cannot pass s to 'keepv', which keeps its parameter 'b' after it returns (in a global or through one, or by passing it to a function that does): it holds &t (line 12, stored in an element or a field of 's'), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); pass the address of a global or of heap memory, or make 'keepv' copy the value instead of the pointer
     13 |     keepv(s);
        |           ^
1 error, compilation failed
```

Fix: keep a number, not an address, in the field. What a function reads through a parameter and gives back may still be in any field of its struct. Tests: `tests/errors/memfix_frame_struct_param.lap`, `tests/lang/frame_parts_ok.lap`.

### `let s = f()` of a call that returns a slice (0.45.27)

`let s = name(3);`, `let s = k.nm();` and `let s = pick(3);` without a type, where the function, the method or the generic returns `str` or `[]T`, make `s` that slice, as `let p = make()` takes the struct a call returns: the code is the one of `let s: str = k.nm();`. 0.45.26 refused them (`a slice must be declared as []u8`), and for a method each use of `s` was one more error (`s has type untyped, which has no field 'len'`). `slicelet_ok.lap` prints `hel` and `3`:

```
let gbuf: [u8; 5] = [104, 101, 108, 108, 111];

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

Without a call, a slice local is declared with its type, and a slice is not given to a `let` of another type (`slicelet.lap`):

```
fn word() -> str {
    return "abc";
}

fn main() -> i64 {
    let s: str = word();
    let a = s;
    let n: i64 = word();
    return 0;
}
```

```
slicelet.lap:7:9: error: a slice local is declared with its type: write 'let a: []u8 = ...;' (a let without a type takes a slice only from a call that returns one)
      7 |     let a = s;
        |         ^
slicelet.lap:8:18: error: expected i64, found []u8; to keep the slice declare 'let n: []u8', or read .ptr or .len
      8 |     let n: i64 = word();
        |                  ^
2 errors, compilation failed
```

(0.45.26 said `a slice must be declared as []u8` for both, also for the `let` declared `i64`.) Tests: `tests/lang/slice_let_call.lap`, `tests/errors/memfix_slice_let_untyped.lap`.

### A struct is not the argument of a call through a function pointer (0.45.27)

A call through a function pointer has no parameter types, and 0.45.26 passed a struct there as its address, a number, with no message (`f(p)` was `lea rax, [rbp-16]`): R2 of [DESIGN_SECURITY](docs/DESIGN_SECURITY.md) left open. Now it is the error of a struct used as a number. `sind_ok.lap` prints `7`:

```
struct P { x: i64, y: i64 }

fn take(n: i64) -> i64 {
    return n;
}

fn main() -> i64 {
    let f = &take;
    let p: P = P { x: 3, y: 4 };
    print_int(f(p.x) + f(p.y));  // 7
    println("");
    return 0;
}
```

With `print_int(f(p));` (`sind.lap`):

```
sind.lap:10:17: error: 'p' is a struct P, not a number; write a field (p.x), &p for its address, or compare field by field
     10 |     print_int(f(p));
        |                 ^
1 error, compilation failed
```

An `ms64 fn` pointer keeps its own message (`an ms64 call takes integers and pointers; ...`). Test: `tests/errors/memfix_struct_indirect_arg.lap` (6 forms; 0.45.26 compiled them all).

### Messages (0.45.27)

A statement that only computes a value says so only when nothing else in it is wrong: `nope + 1;` with `nope` not declared is `use of undeclared variable 'nope'` alone (0.45.26 also offered `nope = nope + 1;`). `let (a, b) = n.syscall2(1);` is one error (`msg.lap`):

```
fn main() -> i64 {
    let n: i64 = 39;
    nope + 1;
    let (a, b) = n.syscall2(1);
    return a + b;
}
```

```
msg.lap:4:20: error: syscall2 is a builtin, not a method: write let (a, b) = syscall2(nr, ...);
      4 |     let (a, b) = n.syscall2(1);
        |                    ^
msg.lap:3:5: error: use of undeclared variable 'nope'
      3 |     nope + 1;
        |     ^
2 errors, compilation failed
```

Still as before: the errors the parser gives (line 4 above) come before those of generating the function (line 3), and `let (a, b) = sys_two(1, 2);` of a `syscall fn` gives two errors.

### An AXE2 file of a program without `.data` (0.45.28)

The header of an AXE2 file says how many bytes of text the image has, in whole pages (`text_bytes`), and the data starts on the page after them. The image in the file now always holds those pages whole: a program without `.data` (with or without a `.bss`) has its code and then zeros up to `text_bytes`, so the image is never shorter than the text, as the loader needs. 0.45.27 wrote only the bytes of the code (`nasm -f bin` writes nothing past the last section with bytes), and the header said text 4096 with an image of 14 bytes, which the loader refuses. A program with `.data` already had its text pages whole and is unchanged. `exit.lap`:

```
naked fn _start() {
    rax = 5;
    rdi = 0;
    syscall();
    hlt();
}
```

`copihue --flat 0x400000 --axe2 --sizes -o exit.axe exit.lap` prints:

```
text=14
data=0
bss=0
text_bytes=4096
image=4096
memsize=4096
entry=0x400000
data_at=0x401000
bss_at=0x401000
```

and the file is 4128 bytes, the 32-byte header and one page (0.45.27: `image=14`, a file of 46 bytes). The limit of 16 pages counts the image that way too, so a text of 16 pages and 20 bytes with no data (`pages.lap`, `_start` and sixteen `align(4096) fn`) is:

```
copihue: error: --axe2: the image is 69632 bytes (17 pages); the limit is 65536 bytes (16 pages); drop an align(4096) that does not need a page of its own, make the code or the data smaller, or split the program
```

(0.45.27 said `65556 bytes (17 pages)`; until 0.45.29 the message ended at `(16 pages)`.) To fix it, keep the code in 16 pages: drop an `align(4096)` from a function that does not need its own page, or split the program. `--axe1`, `--flat` and `--sizes` without `--axe2` write the same files as before. Tests: `tests/axe2/nodata.lap` and `bss_only.lap` (the sizes, the header and the zeros after the code), `tests/axe2/max_pages.lap` (its image is now exactly 65536), and `tests/memfix/kernel_axe2_load.lap`, a loader that QEMU runs with each of the two files: it checks the header, copies the image to `0x400000` and calls `_start` (0.45.27: the check "image at least the text" fails).

### An enum value that no path reads is an error (0.45.29)

0.45.26 refused `let r = look(5);` when `r` is read nowhere in the function, but it looked for the name, not for the value: a value written and then overwritten, or written last and never read, compiled. Now each place that keeps the enum a call returns (`let r = f();`, `r = f();`, and the field of a struct local, `h.e = f();`) must be read on some path before it is written again, hidden by another `let` of the same name, or out of scope; else it is the R3 error of a dropped decision. The check follows blocks, `if`/`else`, `while` and `for` (to a fixed point, so a value read in the next turn counts), `match`, `break`, `continue` and `return`. When it cannot tell, the value counts as read: a function with a `label` or a `jmp`, or one that takes the address of the place (`&r`, `&h`, `&h.x`). Storing in a global does not count (another function may read it). `store.lap` prints `2` and `211`, each on its line:

```copihue
enum Look { Near, Far }

fn look(n: i64) -> Look {
    if (n > 3) { return Look::Far; }
    return Look::Near;
}

fn use_look(l: Look) -> i64 { return match l { Near => 1, Far => 2 }; }

fn show(v: i64) -> i64 {
    print_int(v);
    println("");
    return 0;
}

fn main() -> i32 {
    let k: i64 = 3;
    let r = look(1);
    if (k > 2) { r = look(5); }
    show(use_look(r));          // 2
    let i: i64 = 0;
    let t: i64 = 0;
    while (i < 3) {
        t = t * 10 + use_look(r);
        r = look(i);
        i = i + 1;
    }
    show(t);                    // 211
    return 0;
}
```

The first `r` is read when `k <= 2`, and `r = look(i)` is read in the next turn. With the same `Look`, `look` and `use_look`, and `struct H { x: i64, e: Look }`, this main:

```copihue
fn main() -> i64 {
    let r = look(1);
    r = look(5);
    let h: H;
    h.x = 1;
    h.e = look(5);
    return use_look(r) + h.x;
}
```

is

```
dead.lap:12:9: error: the result of 'look' is kept in 'r', which is not read before it is written again or out of scope; match it, or write 'let _ = look(1);' to drop it on purpose
     12 |     let r = look(1);
        |         ^
dead.lap:16:5: error: the result of 'look' is kept in 'h.e', which is never read; match it, or write 'let _ = look(5);' to drop it on purpose
     16 |     h.e = look(5);
        |     ^
2 errors, compilation failed
```

(That is the text of 0.45.31; until 0.45.30 the first message said `written again, hidden by another 'let r' or out of scope` although `r` is declared once.)

0.45.28 compiled it. Fix: read the value (`match`, an argument, a copy) before it is replaced, or drop it on purpose with `let _ = look(1);`; for the field, read `h.e` or do not store it. Measured with 0.45.28: 16 forms compiled (the last store of a function, of a loop and of a parameter; the first of `let r = f(); r = g();`, typed or not, in a generic, in a method, of `k.get()`; one hidden by an inner `let r`; one replaced in every branch of `if`/`else if`/`else`; one lost to a `return`; one hidden by a match arm that binds `r`; a field never read or written again first); 22 safe forms compile with both. One program of this repository did this: `tests/lang/enum_let_read.lap` (`let t = look(9); t = look(1);`) now reads its first value. Not followed: a store through a pointer, or inside an expression's match arm (those count as read); a store into an element or into a field of a field (`h.s.e`) is followed since 0.45.30, and one through a local pointer that stands for a struct local (`p.e` with `let p: *H = &h;`) since 0.45.31 (below). Tests: `tests/errors/memfix_enum_dead_store.lap` (14 forms), `tests/lang/enum_store_read.lap`.

### The integer fields of a struct, apart in a function's summary (0.45.29)

A function's summary said which parameters it keeps or gives back, but not which part of a struct parameter, and not in which field of the struct it returns it gives back what it reads through a parameter. So two kinds of safe calls were refused: a function that reads a frame address through `pp` into the pointer field of the struct it returns and a number into the integer field (`gx = mkr(&q, 7).v`), and a struct whose pointer field holds `&t` passed to a function that keeps or gives back only its integer fields (`fn keepv(b: S) { gx = b.v; }`). Now the summary has those apart, also through a `let`, another function, a nested struct, a generic, a method and a literal. `parts.lap` prints `7`, `10` and `12`, each on its line:

```copihue
struct S { p: *i64, v: i64 }
let gx: i64 = 0;

fn mkr(pp: **i64, n: i64) -> S { return S { p: *pp, v: n }; }
fn keepv(b: S) -> i64 { gx = b.v; return 0; }
fn getv(b: S) -> i64 { return b.v; }

fn show(v: i64) -> i64 {
    print_int(v);
    println("");
    return 0;
}

fn run() -> i64 {
    let t: i64 = 5;
    let q: *i64 = &t;
    gx = mkr(&q, 7).v;
    show(gx);                   // 7
    let s: S = S { p: &t, v: 10 };
    keepv(s);
    show(gx);                   // 10
    s.v = 12;
    gx = getv(s);
    show(gx);                   // 12
    return 0;
}

fn main() -> i32 {
    run();
    return 0;
}
```

0.45.28 refused the three calls. A frame address in the integer field is still refused: with `let g: i64 = 3;`, `let s: S = S { p: &g, v: &t as i64 }; keepv(s);` in `run` is

```
partsbad.lap:10:11: error: cannot pass s to 'keepv', which keeps the integer fields of its parameter 'b' after it returns (in a global or through one, or by passing it to a function that does): it holds &t (line 9, stored in an element or a field of 's'), and 't' lives in this function's frame, which is gone after the return; keep a number, or the address of a global or of heap memory, in the integer fields of s
     10 |     keepv(s);
        |           ^
1 error, compilation failed
```

(That is the message of 0.45.32; 0.45.30 and 0.45.31 ended `keep in the integer fields of s a number, or the address of a global or of heap memory`. 0.45.29 said `which keeps its parameter 'b'`, added `(this check does not follow which assignment runs last)` although `s` is set once, and ended with the fix for a pointer: `pass the address of a global or of heap memory, or make 'keepv' copy the value instead of the pointer`.) Fix: put the value in the field (`v: t`), not its address. Measured with 0.45.28: 15 safe forms refused, 23 unsafe forms refused; with 0.45.29 13 of the 15 compile and the 23 are still refused. Still refused although safe: a function that keeps or gives back only the pointer field of a struct whose integer field holds the frame address (the summary had no part for "the pointer fields only"; it has since 0.45.31, below). Where the summary does not keep the parts apart (a store through another parameter, a read through the parameter, a call that may give back more than one argument), the integer fields count as the whole parameter, as before. No program of this repository changes. Tests: `tests/lang/frame_int_part_ok.lap`, `tests/errors/memfix_frame_int_part.lap` (17 unsafe forms), and `tests/memfix/kernel_frame_int_part_ok.lap` under QEMU (`MEMOK` at `-O0` and `-O2`, with and without `--checked`).

### An array literal of matches (0.45.29)

`let a = [1, match o { None => 0, Some(v) => v }, ...];` stored the elements after the first match at an offset the compiler read from memory it had freed: each binding of a match adds a local, which can move the compiler's table of locals, and the literal kept a pointer into the old table. With 0.45.28 that gave `mov [rbp8], rax` (nasm refused it, but the number was whatever the freed memory held). `let v = match o { ... };` read the same freed table (its assembly did not change). Found with AddressSanitizer; with 0.45.28 seven programs of this repository read the freed table (`examples/parse_result.lap`, `tests/flat/result.lap`, `tests/lang/enum_use.lap`, `let_discard.lap`, `result.lap`, `tests/link/parts/result_def.lap`, `tests/memfix/kernel_value_rules.lap`), none with a wrong result. Nothing to fix in a program. `tests/lang/array_match_elems.lap` prints `1`, `5`, `6`, `7` and `60`, each on its line.

### Messages (0.45.29)

- `let p: *u8 = s;` with `s` a slice is one error, `expected *u8, found []u8; to keep the slice declare 'let p: []u8', or read .ptr or .len` (0.45.28 also said `a slice is not a scalar; read .ptr or .len` at the same place).
- `let (a, b) = sys_two(1, 2);` with `sys_two` a `syscall fn` is one error, `let (a, b) takes two values, and only syscall2(nr, ...) gives two (rax and rdx); for one value write let a = ...;` (0.45.28 also said that `sys_two` cannot be called).
- A struct literal is pointed at by its type's name: `P { x: 1, y: 2 };` is `the value of 'P { ... }' is computed and dropped; ...` with the caret on `P` (it was on `{`). Every message about a literal moves the same way.
- A call that returns a struct, used as a number, no longer offers `&mk(...)` (a call has no address): `'mk(...)' is a struct P, not a number; write a field (mk(...).x), or keep it in a local (let t: P = mk(...);) to take &t or compare field by field`.
- `x = v` points at `x` when the message is about the store (`the result of 'look' is kept in 'r', ...`).

Not done in 0.45.29: the order of the errors of the parser and of the code generation (an error of the parser stops before the generation, so they are not reported together). Done in 0.45.30 for the errors of one function (below).

### An enum kept in a field of a field or in an element (0.45.30)

The rule of 0.45.29 (an enum a call returns, kept in a place, must be read on some path before it is written again, hidden or out of scope) now covers a field down a chain of fields and elements in the frame: `h.s.e = look(5);` with `s` a struct field, `a[i].e = look(5);` with `a` a local array of structs, `h.xs[i].e`, `a[i].s.e`. 0.45.29 counted those stores as read. A read of the chain, of what holds it (`h.s`, `h`, `a[i]`, `a` passed or copied) or of something inside it reads the value; another field (`h.s.k`) does not, nor another element at another number (`a[1].e` for `a[0].e`). Two indexes that are not two different numbers (`a[i]` and `a[j]`) may be the same element, so that read counts. The value is written again only by a store that surely writes it: the same field, or a struct that holds it (`h.s = t;`), with each index the same number. A chain through a pointer field, a pointer, a slice, a vec, a call or a global is not checked. `part.lap` prints `2` and `112`, each on its line:

```copihue
enum Look { Near, Far }
struct S { k: i64, e: Look }
struct H { x: i64, s: S }

fn look(n: i64) -> Look {
    if (n > 3) { return Look::Far; }
    return Look::Near;
}

fn use_look(l: Look) -> i64 { return match l { Near => 1, Far => 2 }; }

fn show(v: i64) -> i64 {
    print_int(v);
    println("");
    return 0;
}

fn main() -> i32 {
    let h: H;
    h.s.e = look(5);
    show(use_look(h.s.e));      // 2
    let a: [S; 3];
    let i: i64 = 0;
    while (i < 3) { a[i].e = look(i * 2); i = i + 1; }
    let t: i64 = 0;
    i = 0;
    while (i < 3) { t = t * 10 + use_look(a[i].e); i = i + 1; }
    show(t);                    // 112
    return 0;
}
```

With the same declarations, this main (`partdead.lap`):

```copihue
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
     14 |     h.s.e = look(5);
        |     ^
partdead.lap:18:5: error: the result of 'look' is kept in 'a[0].e', which is never read; match it, or write 'let _ = look(5);' to drop it on purpose
     18 |     a[0].e = look(5);
        |     ^
2 errors, compilation failed
```

(The text of 0.45.31; 0.45.30 said `written again, hidden by another 'let h' or out of scope`.) 0.45.29 compiled it. Fix: read the value before it is replaced (`match h.s.e`, `use_look(a[0].e)`), or drop it on purpose with `let _ = look(5);`. Measured with 0.45.29: 11 forms compiled (a field of a field never read, written again, overwritten by the struct that holds it, lost to a `return`, read only next to it; an element never read, written again, read only at another number, stored in a loop and never read after; an element of an array field; a field of a field of an element); with 0.45.30 the 11 are errors and 18 safe forms compile with both. No program of this repository changes its assembly or stops compiling. Tests: `tests/errors/memfix_enum_part_store.lap` (10 forms), `tests/lang/enum_part_read.lap`.

### `default abs` in a flat image (0.45.30)

The assembly of `--flat` without `--pic` starts with `bits 64`, `org ADDR` and now `default abs` (with `--pic` it was and is `default rel`). nasm assembles without `default` as `default abs`, and nasm 3.02 warns `implicit DEFAULT ABS is deprecated` on every absolute address; a later nasm might refuse it. Nothing else changes: every program of `tests/`, `examples/` and `bench/` built with `--flat`, `--flat -O2`, `--flat --checked`, `--flat --pic` and `--flat --pic -O2` gives the same bytes with 0.45.29 and 0.45.30 (372 builds), and nasm 3.02's warnings of that kind go from 207 to 0 (the 6 other warnings stay). The `-S` of each `--flat` program has that one more line; the six assembly goldens of the suite have it. Nothing to change in a program. Not done in 0.45.30: the assembly of `--freestanding` (assembled with `nasm -f elf64`) did not write it, and nasm 3.02 still warned there (23 warnings in `tests/run_tests.sh`); done in 0.45.31 (below). Test: `tests/pic/run.sh` checks the line in the assembly without `--pic`.

### Messages (0.45.30)

- The errors of one function come in the order of its lines. The checks that walk the whole function before its code (where a frame address goes) reported first, so `order.lap`:

```copihue
let gp: *i64 = 0;

fn f() -> i64 {
    let t: i64 = 5;
    let a: i64 = nope;
    gp = &t;
    return a;
}

fn main() -> i64 { return f(); }
```

  gave line 6 before line 5 with 0.45.29. Now:

```
order.lap:5:18: error: use of undeclared variable 'nope'
      5 |     let a: i64 = nope;
        |                  ^
order.lap:6:10: error: cannot store &t in the global 'gp', which outlives the function: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
      6 |     gp = &t;
        |          ^
2 errors, compilation failed
```

  A syntax error still stops the compilation before any function is generated, so it comes alone; fix it first. Test: `tests/errors/diag_order.lap`.
- A struct passed to a function that keeps only its integer fields: `which keeps the integer fields of its parameter 'b'` and `keep in the integer fields of s a number, or the address of a global or of heap memory` (`partsbad.lap` above; since 0.45.32 `keep a number, or the address of a global or of heap memory, in the integer fields of s`).
- A frame message ends with `(this check does not follow which assignment runs last)` only when more than one statement assigns or stores into the variable (a `let` with a literal is one; when its address is taken it stays).
- `--axe2` and `--axe1` say how to fix a limit: `--axe2: the image with its bss is 74096 bytes (19 pages); the limit is 65536 bytes (16 pages); make the globals without an initializer smaller, or split the program`, `--axe1: ...; drop an align(4096), make the code or the data smaller, or use --axe2 for more`, and an entry outside the text, `--axe2: the entry point _start (0x401000) is outside the text (0x400000 to 0x400014); move fn _start to .text (out of its section block)`.

Not done in 0.45.30: a struct whose integer field holds a frame address, passed by value to a function that keeps or gives back only its pointer field, was still refused although safe (the summary had no part for "the pointer fields only"). Done in 0.45.31 (below).

### The fields of a local struct, apart in the frame check (0.45.31)

Until 0.45.30 a read of a field of a local struct (`s.p`) held what any of its fields that is not an integer held, and also what its integer fields held; and a function that keeps only the pointer field of a struct parameter kept all of it. So `gp = s.p` was refused when `s.q` or `s.v` held a frame address, and so was `keepp(s)` with `fn keepp(b: S) { gp = b.p; }` when `s.v` held one. Now each field that is not an integer has its own place in the check: a read of `s.p` (also `s.p.x`, `s.p[i]`, passing `s.p`, returning it) holds what is stored in `p` and what `s` gets as a whole (a literal field by field, `s = s2` field by field, a store through a pointer to `s` or a call that stores through `&s` into every field), not what a store into another field gives. And a function's summary tells "keeps the fields of its parameter that are not integers" from "keeps all of it" (as 0.45.29 did for the integer fields), also passed on, in a method, a literal and a function that gives the field back. With `struct S { p: *i64, q: *i64, v: i64 }` and `let g: i64 = 3; let h: i64 = 4; let gp: *i64 = 0;`, `fields.lap` prints `8` and `4`, each on its line:

```copihue
fn keepp(b: S) -> i64 {
    gp = b.p;
    return 0;
}

fn show(v: i64) -> i64 {
    print_int(v);
    println("");
    return 0;
}

fn fill() -> i64 {
    let t: i64 = 5;
    let r: S = S { p: &g, q: &g, v: 0 };
    r.q = &t;                   // r.q holds a frame address
    gp = r.p;                   // r.p holds &g only
    show(*gp + *r.q);
    let s: S = S { p: &h, q: &g, v: 0 };
    s.v = &t as i64;            // s.v holds a frame address
    keepp(s);                   // keeps b.p, not b.v
    return *gp;
}

fn main() -> i32 {
    show(fill());
    return 0;
}
```

0.45.30 refused it (`gp = r.p` and `keepp(s)`). The field that leaves the function is still checked; with the same declarations, this `fill` (`fieldsbad.lap`):

```copihue
fn fill() -> i64 {
    let t: i64 = 5;
    let s: S = S { p: &g, q: &g, v: 0 };
    s.p = &t;
    gp = s.p;
    keepp(S { p: &g, q: &t, v: 0 });
    return 0;
}
```

is

```
fieldsbad.lap:15:12: error: cannot store s.p in the global 'gp', which outlives the function: it comes from &t (line 14, stored in an element or a field of 's'), and 't' lives in this function's frame, which is gone after the return (this check does not follow which assignment runs last); store the value itself, or the address of a global or of heap memory
     15 |     gp = s.p;
        |            ^
fieldsbad.lap:16:11: error: cannot pass S { ... } to 'keepp', which keeps the fields of its parameter 'b' that are not integers after it returns (in a global or through one, or by passing it to a function that does): it comes from &t (line 16), and 't' lives in this function's frame, which is gone after the return; build S { ... } with the address of a global or of heap memory in those fields
     16 |     keepp(S { p: &g, q: &t, v: 0 });
        |           ^
2 errors, compilation failed
```

(The text of 0.45.32; 0.45.31 ended the second `keep in those fields of S { ... } the address of a global or of heap memory`. 0.45.30 gave the same two errors; the second said `which keeps its parameter 'b'` and ended with the fix for a pointer parameter.) Fix: keep in the field that leaves the function the address of a global or of heap memory, or the value itself. Still refused although safe: a field of a struct field held in line, which shares its place with the other fields of that struct (`w.s.q = &t; gp = w.s.p;`); a field written twice, whose stores are not followed in order (`s.p = &t; s.p = &g; gp = s.p;`); and a function that keeps only `b.p` while `s.q` holds the address (the summary tells the integer fields from the others, not one field from another, so `keepp(s)` with `s.q = &t` is refused with `keeps the fields of its parameter 'b' that are not integers`). Measured with 55 probes: 0.45.30 compiled 1 of the 20 safe forms, 0.45.31 compiles 17; the 35 unsafe forms are refused by both. No program of this repository changes its assembly or stops compiling, and no `.err` of `tests/errors/` changes. Tests: `tests/lang/frame_field_part.lap` (0.45.30 gives 11 errors), `tests/errors/memfix_frame_field_part.lap` (16 unsafe forms).

### An enum stored through a pointer to a local (0.45.31)

The rule of 0.45.29 and 0.45.30 (an enum a call returns, kept in a place, must be read on some path before it is written again, hidden or out of scope) counted a store through a pointer as read. Now `p.e = look(5);` and `p.s.e = look(5);` with `let p: *H = &h;` are stores into `h.e` and `h.s.e`: a read of `h.e`, `h`, `p.e` or anything that holds the field reads the value, a store into `h.e` or `p.e` writes it again, and the `let p = &h;` only takes the address. It is followed only where nothing else can reach `h` through `p`: `p` and `h` are each declared once in the function, `p` is `&h` itself (not a cast), `p` is never assigned again, and every other use of `p` starts a chain of fields (`p.x`, `p.s.e`; not `p` alone, `*p`, `p->e`, `p[i]`, `p + k`, a call or a method). Any other `&h`, `&p` or `&p.e` makes the check give up, and the value counts as read. `via.lap` prints `2` and `1`, each on its line:

```copihue
enum Look { Near, Far }
struct H { x: i64, e: Look }

fn look(n: i64) -> Look {
    if (n > 3) { return Look::Far; }
    return Look::Near;
}

fn use_look(l: Look) -> i64 { return match l { Near => 1, Far => 2 }; }

fn show(v: i64) -> i64 {
    print_int(v);
    println("");
    return 0;
}

fn main() -> i32 {
    let h: H;
    let p: *H = &h;
    p.e = look(5);
    show(use_look(h.e));        // 2
    p.e = look(1);
    show(use_look(p.e));        // 1
    return 0;
}
```

With the same declarations, this main (`viadead.lap`):

```copihue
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
     15 |     p.e = look(5);
        |     ^
1 error, compilation failed
```

(The text of 0.45.32, which says where the store went; 0.45.31 said `kept in 'p.e', which is not read ...`.) 0.45.30 compiled it. Fix: read the value before it is replaced (`use_look(p.e)` between the two stores), or drop it on purpose with `let _ = look(5);`. Measured with 26 probes: 0.45.30 compiled all, among them 9 values no path reads (never read, read only in another field or in another field through `p`, written again through `p` or directly, lost to a `return`, the last of a loop, `p.s.e`, `h` a parameter); with 0.45.31 the 9 are errors and the 17 others compile (read through `h`, through `p`, as the whole struct, as a field of a field, with `h` a parameter, through a copy of `p` made before, `p` passed to a function before or after, `*p`, `p` assigned again, `&h.e` or `&p.e` taken, an inner `let h`, `&p` taken, a second pointer to `h`, in a loop, with the `let p` in the loop). No program of this repository changes. Tests: `tests/errors/memfix_enum_via_pointer.lap` (7 forms), `tests/lang/enum_via_pointer.lap`.

### `default abs` in `--freestanding` (0.45.31)

The assembly of `--freestanding` (which nasm turns into an `elf64` object) starts with `default abs` too, as `--flat` does since 0.45.30. nasm 3.02 warned `implicit DEFAULT ABS is deprecated` on each absolute address there. Nothing else changes: every program of `tests/`, `examples/` and `bench/` built with `--freestanding`, `--freestanding -O2` and `--freestanding --checked` gives the same object bytes with 0.45.30 and 0.45.31 (531 objects; the 3 other builds are `tests/native/asm_nasm_error.lap`, which nasm refuses on purpose with both), and nasm 3.02's warnings of that kind go from 249 to 0 (the 15 other warnings stay). The `-S` of each `--freestanding` program has that one more line, and so do the 36 assembly goldens of `tests/expected/freestanding`. Hosted assembly does not write it (nasm does not warn there). Nothing to change in a program. What can change: an assembly that `%include`s the output after a `default rel` of its own got the included code assembled RIP-relative until 0.45.30; now that code, and the lines after the `%include`, are `default abs`, so write `default rel` again after the `%include` if they need it (no program or script of this repository does that).

### Messages (0.45.31)

- The errors of the whole program come in the order of its lines. 0.45.30 did that within a function; between functions they came in the order the functions were generated, and `--flat` generates `_start` first wherever it is. `order.lap`:

```copihue
let gp: *i64 = 0;

fn keep() -> i64 {
    let t: i64 = 5;
    gp = &t;
    return 0;
}

fn _start() {
    keep(nope);
    while (1) { }
}
```

  with `--flat 0x10000` gave the errors of line 10 before the one of line 5. Now:

```
order.lap:5:10: error: cannot store &t in the global 'gp', which outlives the function: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
      5 |     gp = &t;
        |          ^
order.lap:10:5: error: function 'keep' takes 0 arguments, not 1
     10 |     keep(nope);
        |     ^
order.lap:10:10: error: use of undeclared variable 'nope'
     10 |     keep(nope);
        |          ^
3 errors, compilation failed
```

  Fix each from the top. Test: `tests/errors/diag_order_flat.lap`.
- An enum value that is not read before it is written again says `hidden by another 'let h'` only when the function declares that name again: `which is not read before it is written again or out of scope` otherwise (`viadead.lap` above). Three `.err` of `tests/errors/` changed for it: `memfix_enum_dead_store`, `memfix_enum_part_store`, `memfix_enum_via_pointer`.
- A struct passed to a function that keeps only its fields that are not integers: `which keeps the fields of its parameter 'b' that are not integers` and `keep in those fields of s the address of a global or of heap memory` (`fieldsbad.lap` above; the fix part says it the other way round since 0.45.32, see Messages (0.45.32)).

### An enum stored through a copied pointer or a pointer parameter (0.45.32)

0.45.31 followed a store through `let p: *H = &h;` (above) and counted a store through any other pointer as read. Two more are followed now:

- A pointer copied from one that stands for a struct local, `let q = p;` (also with a type, and a copy of a copy): `q.e = look(5);` is a store into `h.e`, as `p.e = look(5);` is, and a store that names `h` (`h.e = look(5);`) is read through `p.e` or `q.e` too. The same conditions as before hold for each of these pointers (declared once, never assigned, every other use a chain of fields); otherwise the value counts as read.
- A pointer parameter that the function never assigns, and its copies: `p.e = look(5);` stores into the caller's struct. The caller may read it after the return, so the value is live at every `return` and at the end; it is an error only when it is written again before anything can read it. A call (the callee may reach that struct through a global or another pointer), `*x`, a field or an element of anything but the place itself, a chain of more than one step from `p` (`p.next.e` may be `p.e`), or a global read between the two stores counts as a read; a store through another pointer, an integer local and another field of `p` do not.

`chain.lap` prints `1` and `2`, each on its line:

```copihue
enum Look { Near, Far }
struct H { x: i64, e: Look }

fn look(n: i64) -> Look {
    if (n > 3) { return Look::Far; }
    return Look::Near;
}

fn use_look(l: Look) -> i64 { return match l { Near => 1, Far => 2 }; }

fn show(v: i64) -> i64 {
    print_int(v);
    println("");
    return 0;
}

fn set(p: *H) {
    p.e = look(5);
}

fn main() -> i32 {
    let h: H;
    let p: *H = &h;
    let q: *H = p;
    q.e = look(1);
    show(use_look(h.e));        // 1
    set(&h);
    show(use_look(p.e));        // 2
    return 0;
}
```

With the same declarations before `show`, this program (`chaindead.lap`):

```copihue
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
     12 |     p.e = look(5);
        |     ^
chaindead.lap:21:5: error: the result of 'look' is kept in 'q.e' (that is h.e: 'q' points to 'h'), which is not read before it is written again or out of scope; match it, or write 'let _ = look(5);' to drop it on purpose
     21 |     q.e = look(5);
        |     ^
2 errors, compilation failed
```

0.45.31 compiled it. Fix: read the value before it is replaced (`use_look(p.e)` between the two stores), store only the last one, or drop it on purpose with `let _ = look(5);`. Measured with 44 probes: 0.45.31 compiled all, among them 15 values no path reads (never read, read only in another field, written again through the copy, through `p` or directly, three pointers deep, a field of a field, `h` a parameter, a copy without a type, a store into `h.e` written again through `p`, and through a parameter: written again with nothing between, through a copy, with a struct local or a store through another pointer between, a field of a field); with 0.45.32 the 15 are errors and the 29 others compile. The R3 and frame probes of 0.45.29 to 0.45.31 (148) give the same, and no program of this repository changes. Tests: `tests/errors/memfix_enum_via_copy.lap` (14 forms), `tests/lang/enum_via_copy.lap`. Still counted as read in 0.45.32: a store down a chain that passes through a pointer field, a slice, a call or a global, and a store through a pointer whose origin is not one of these (followed since 0.45.33, below).

### `malloc` that fails gives -1 (0.45.32)

`malloc(n)` maps `n` bytes behind an 8-byte header that holds `n`, and gives -1 when that fails (the same function serves `vec_push`, which then stops with `out of memory`). The raw Linux call returns `-errno`, not -1 (`-12` for `ENOMEM`), and 0.45.31 compared with -1 only: for any other error it wrote the header to the address `-errno` and the program died with SIGSEGV. Now every negative result is a failure (no address a program gets is negative). `mallocfail.lap` prints `-1`, `7` and `0`, each on its line (2^62 bytes is more than a process can map):

```copihue
fn main() -> i32 {
    let big: i64 = 4611686018427387904;
    let p: i64 = malloc(big);
    print_int(p);
    println("");
    let q: *i64 = malloc(16);
    *q = 7;
    print_int(*q);
    println("");
    print_int(free(q));
    println("");
    return 0;
}
```

0.45.31 died on the first `malloc` with SIGSEGV. Nothing to change in a program; test the result against -1 before using it. The `-S` of the 21 programs of `tests/` and `examples/` that call `malloc` or `vec_push` changes at `-O0` and `-O2` (each `cmp rax, -1` and `je` is `test rax, rax`, `js`, and `mov rax, -1` on the failing path; the labels after it are numbered one more). Test: `tests/lang/malloc_fail.lap` (DESIGN_SECURITY §2.7, point 1).

### `main` called from another function (0.45.32)

The frame check lets `main` and `_start` keep the address of a local in a global, or pass it to a function that keeps it, because their frame lasts as long as the program. That is not so when the program calls them: a call to `main` from another function, from `main` itself, or through `&main` returns while the program goes on. Since 0.45.32 a `main` or `_start` that the program calls or whose address it takes is checked like any function. `maincok.lap` prints `5` (the address of a global may be kept):

```copihue
let gp: *i64;
let gt: i64;
let depth: i64;

fn again() -> i64 {
    depth = 1;
    return main();
}

fn main() -> i64 {
    if (depth == 0) {
        again();
        print_int(*gp);
        println("");
        return 0;
    }
    gt = 5;
    gp = &gt;
    return 0;
}
```

`mainc.lap` keeps the address of its local `t` instead, and reads it after the inner `main` returned:

```copihue
let gp: *i64;
let depth: i64;

fn again() -> i64 {
    depth = 1;
    return main();
}

fn main() -> i64 {
    let t: i64 = 5;
    if (depth == 0) {
        again();
        return *gp;
    }
    gp = &t;
    return 0;
}
```

```
mainc.lap:15:10: error: cannot store &t in the global 'gp', which outlives the function: 't' lives in this function's frame, which is gone after the return ('main' is called in this program, so it returns like any function); store the value itself, or the address of a global or of heap memory
     15 |     gp = &t;
        |          ^
1 error, compilation failed
```

0.45.31 compiled it. Fix: keep the value, or the address of a global or of heap memory; or do not call `main` (move its body to a function that both call). Measured with 6 probes: 0.45.31 compiled the 4 unsafe ones (a call from another function, from `main`, through `&main`, and `&t` passed to a function that keeps it); 0.45.32 refuses them and compiles the 2 others. No program of this repository calls `main`. Tests: `tests/errors/frame_main_called.lap`, `frame_main_addr.lap`, `tests/lang/main_called.lap`.

### A frame address set again before the return, with a thread or an interrupt function (0.45.32)

Since 0.45.19 `gp = &t;` compiles when a later statement of the same block sets `gp` again and nothing between the two can read it. Another thread (`thread_spawn`) or an `interrupt fn` can read it between them, and keep the address after the frame is gone. In a program that spawns a thread or has an interrupt function, that store is now refused as any other. `besideok.lap` keeps a global's address and prints `10`:

```copihue
let gp: *i64;
let gz: i64;
let volatile tid0: u32 = 0;
let stack0: [u8; 65536];

fn reader() -> i64 { return *gp; }

fn work() -> i64 {
    let t: i64 = 5;
    gz = t + 5;
    gp = &gz;
    return *gp;
}

fn main() -> i32 {
    gp = &gz;
    thread_spawn(&reader, stack0 + 65536, &tid0);
    print_int(work());
    println("");
    thread_join(&tid0);
    return 0;
}
```

With `work` written as

```copihue
fn work() -> i64 {
    let t: i64 = 5;
    gp = &t;
    t = t + *gp;
    gp = &gz;
    return t;
}
```

(`beside.lap`; the program is the same otherwise) the error is

```
beside.lap:10:10: error: cannot store &t in the global 'gp', which outlives the function, and another thread or an interrupt function may read it at any time: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     10 |     gp = &t;
        |          ^
1 error, compilation failed
```

0.45.31 compiled it. Fix: give the other thread the address of a global or of heap memory, or the value. Without a thread and an interrupt function the store still compiles (`tests/lang/frame_global_set_again.lap`). Measured with 5 probes: 0.45.31 compiled the 3 unsafe ones (a thread, a thread with a function that does it with its parameter, an interrupt function); 0.45.32 refuses them. No program of this repository changes. Tests: `tests/errors/frame_global_thread.lap`, `frame_global_interrupt.lap` (`--freestanding`). Not seen in 0.45.32: a `naked` handler put in the IDT by hand (seen since 0.45.33 when the program takes its address, below).

### The built-in assembler: `[rel L]` with `L` further down, in nasm's first pass (0.45.32)

The built-in assembler lays out jumps as nasm 2.16 does (the CI's nasm), including the sizes nasm gives an instruction in its first pass, where a symbol defined further down is unknown. Since 0.45.32 that includes `[rel L]`: nasm 2.16 drops `rel` from an address whose symbol it does not know yet and encodes it absolute, one byte longer (`lea rsi, [rel L]` is 8 bytes in that pass and 7 after), and a jump measured over it in the next pass can come out long. Nothing changes in the bytes of any program the compiler writes for `tests/` and `examples/` (706 `-S` and 732 `-c` programs at `-O0` and `-O2`). nasm 3.02 sizes that instruction 7 bytes in its first pass too, so the case in `tests/x64/asm_cases.asm` that shows the difference starts with `; nasm 2:` and is compared only with a nasm 2.x. If the first-pass size of an instruction cannot be worked out, the built-in assembler now says so (`no size for nasm's first pass, where a symbol defined further down is unknown`) instead of using its final size.

### Messages (0.45.32)

- An enum stored through a pointer says where it went: `kept in 'q.e' (that is h.e: 'q' points to 'h')`, and through a pointer parameter `kept in 'p.e' (in the caller's struct: 'p' is a parameter)`, with `which is not read before it is written again` (no `out of scope`: the caller may read it after the return). See `chaindead.lap` above.
- The fix for a struct passed to a function that keeps some of its fields names the argument at the end, and for a struct literal says to build it so: `keep a number, or the address of a global or of heap memory, in the integer fields of s`, `keep the address of a global or of heap memory in those fields of s`, and for `keepv(S { p: &g, v: &t as i64 })` (in a function other than `main`) `build S { ... } with a number, or the address of a global or of heap memory, in its integer fields`. 0.45.31 said `keep in the integer fields of S { ... } a number, or the address of a global or of heap memory`. Three `.err` of `tests/errors/` change for it: `memfix_frame_field_part`, `memfix_frame_int_part`, `memfix_frame_struct_param`.

Not done in 0.45.32: the frame check still refuses, although safe, a field of a struct field held in line (`w.s.q = &t; gp = w.s.p;`), a field written twice (`s.p = &t; s.p = &g; gp = s.p;`) and a function that keeps only `b.p` while `s.q` holds the address. Measured again with the 55 probes of 0.45.31: the same 3 are refused; no program of `tests/`, `examples/`, `bench/` or `chronos_lib/` is refused by the frame or R3 checks in `-O0`, `-O2`, `--freestanding` or `--flat` (568 programs), so none needs it, and it was left as it is.

### An enum stored outside the frame (0.45.33)

0.45.32 followed a store into the frame, and into the struct a pointer parameter points to; any other store counted as read. Since 0.45.33 the rule of the pointer parameter (above) holds for every place outside the frame that nothing else can reach unseen: the value may be read after the return, so it is live at every `return` and at the end, and it is an error only when it is written again before anything can read it. A call, `*x`, a global, a field or an element of anything but the place's own chain, or a chain through another pointer (`h.q.e` may be `h.p.e`) read between the two stores counts as a read; a store into another field and a read of another field next to the place (`h.p.k`, `xs[0].k`, `h.x`) do not. The places:

- through a pointer or a slice held in a struct or an array of this frame, declared once (`h.p.e` with `h` a local or a struct parameter);
- through a slice parameter, or a local pointer or slice of another origin that is never assigned, and its copies (`let p = h.p;`, `let p = &gs;`, `let p = gp;`, `let q = p;`);
- in a global, with no pointer on the way (`gs.e`, `gh.s.e`, `ga[0].e`, and a global enum itself, `gl = look(5);`).

Still counted as read: two pointers on the way (`p.next.e`), an index that is not a number (`xs[i].e` twice), a store through `*` (`*h.p = t`), a chain through a call (`next(p).e`, never written again for sure), a place whose address the function takes (`&gs`), a function that may point into its own frame (it takes `&` of one of its names or of a literal, declares a local array, or has an `asm`; but for a parameter, whose memory is the caller's), and any place in a program with another thread, an interrupt function or a `naked` function whose address it takes (it may read the place between two statements; this holds for the pointer parameter of 0.45.32 too). Putting `h.p` or `h` again between the two stores keeps the first value where it was, so it counts as read.

`outside.lap` prints `2` and `1`, each on its line:

```copihue
enum Look { Near, Far }
struct S { k: i64, e: Look }
struct H { x: i64, p: *S }

let gs: S;

fn look(n: i64) -> Look {
    if (n > 3) { return Look::Far; }
    return Look::Near;
}

fn use_look(l: Look) -> i64 { return match l { Near => 1, Far => 2 }; }

fn show(v: i64) -> i64 {
    print_int(v);
    println("");
    return 0;
}

fn set(h: H) {
    h.p.e = look(5);
}

fn main() -> i32 {
    let h: H;
    h.p = &gs;
    set(h);
    show(use_look(gs.e));       // 2
    gs.e = look(1);
    let c: S = gs;
    gs.e = Look::Far;
    show(use_look(c.e));        // 1
    return 0;
}
```

With the same declarations before `show`, this program (`outsidedead.lap`):

```copihue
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
     15 |     h.p.e = look(5);
        |     ^
outsidedead.lap:20:5: error: the result of 'look' is kept in 'gs.e' (in the global 'gs', which outlives the function), which is not read before it is written again; match it, or write 'let _ = look(5);' to drop it on purpose
     20 |     gs.e = look(5);
        |     ^
2 errors, compilation failed
```

0.45.32 compiled it. Fix: read the value before it is replaced, store only the last one, or drop it on purpose with `let _ = look(5);`. Through a local pointer the message says `(in the memory 'p' points to, which outlives the function)`, and for a global enum `kept in 'gl' (a global, which outlives the function)`. Measured with 55 probes: 0.45.32 compiled all, among them 17 values no path reads (through a pointer field of a local, also with another field stored and read between, and of a struct parameter; through a local pointer from a call, from a typed `malloc` (also `w.s.e`, a field of a struct field held in line), from `h.p`, from `&gs`, and a copy; through a slice parameter, also with a field next to it read; in a global field, a field of a field, an element, a global enum, and a field overwritten by the whole struct; and `p.s.e` with `p.s.k` read between, which 0.45.32 counted as read for a pointer parameter); with 0.45.33 the 17 are errors and the 38 others compile. The R3 and frame probes of 0.45.29 to 0.45.32 (192) give the same, and no program of this repository changes. Tests: `tests/errors/memfix_enum_outside.lap` (12 forms), `tests/lang/enum_outside_read.lap`.

### A frame address set again before the return, with a `naked` function whose address is taken (0.45.33)

A program puts a `naked` handler in the IDT with its address (`set_gate(32, &isr)`); from there it runs between any two statements, as an `interrupt fn` does. Since 0.45.33 a program that takes the address of a `naked` function (`&isr`, anywhere) is treated as one with an interrupt function: a global set again before the return no longer makes `gp = &t;` safe (above), and R3 does not follow a place outside the frame. `nakedok.lap` keeps a global's address and prints `10`:

```copihue
let gp: *i64;
let gz: i64;
let gate: i64;

naked fn isr() { asm("iretq"); }

fn work() -> i64 {
    let t: i64 = 5;
    gz = t + 5;
    gp = &gz;
    return *gp;
}

fn main() -> i32 {
    gate = &isr as i64;
    gp = &gz;
    print_int(work());
    println("");
    return 0;
}
```

With `work` written as

```copihue
fn work() -> i64 {
    let t: i64 = 5;
    gp = &t;
    t = t + *gp;
    gp = &gz;
    return t;
}
```

(`naked.lap`; the program is the same otherwise) the error is

```
naked.lap:9:10: error: cannot store &t in the global 'gp', which outlives the function, and the naked function 'isr', whose address the program takes, may run as an interrupt handler and read it at any time: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
      9 |     gp = &t;
        |          ^
1 error, compilation failed
```

0.45.32 compiled it. Fix: give the handler the address of a global or of heap memory, or the value. A `naked` function whose address is never taken does not count. Not seen in 0.45.33: an `asm` that loads the address (`asm("lea rax, [isr]")`) and `label_addr(isr)`; since 0.45.34 they count too (below). Measured with 7 probes (`--freestanding`): 0.45.32 compiled the 3 unsafe ones (`&isr` in `_start`, in another function, in a `let`); 0.45.33 refuses them and compiles the 4 others. No program of this repository takes the address of a `naked` function. Test: `tests/errors/frame_global_naked.lap` (`--freestanding`).

### `==` on `str` with any number of `str` names (0.45.33)

`a == b` on `str` is lowered to a comparison of lengths and bytes; the lowering keeps the `str` names in scope (parameters and `let`s). 0.45.32 kept 128 of them per function, and `==` on the 129th was refused with a message that did not say why: `a slice is not a scalar; read .ptr or .len`. The list grows as needed now. `tests/lang/str_many_locals.lap` declares `let s1: str = "v1";` to `let s130: str = "v0";` (each `"v0"` or `"v1"` by the parity of its number) and prints `1`, `0` and `1`, each on its line, for `s130 == s128` in an `if`, `let d = s130 == s129;` and `same(s129, s1)`, a function that returns `a == b`. With 0.45.32, 129, 130 and 300 locals were refused at `-O0` and `-O2`. Nothing to change in a program; no other program of this repository changes.

### Messages (0.45.33)

- R3 outside the frame says where the value went (`outsidedead.lap` above): `(in the memory 'h.p' points to, which outlives the function)`, `(in the global 'gs', which outlives the function)`, `kept in 'gl' (a global, which outlives the function)`.
- The frame check names a `naked` function whose address is taken: `which outlives the function, and the naked function 'isr', whose address the program takes, may run as an interrupt handler and read it at any time` (`naked.lap` above).

Not done in 0.45.33: the three frame refusals of 0.45.31 that are safe (above), for the same reason: measured again, no program of `tests/`, `examples/`, `bench/` or `chronos_lib/` (574) is refused by the frame or R3 checks in `-O0`, `-O2`, `--freestanding` or `--flat`.

### A `naked` function whose address an `asm` or `label_addr` loads (0.45.34)

0.45.33 counted `&isr` of a `naked` function as a handler that may run between any two statements (above). A program can also put it in the IDT with an `asm` that loads its address, or with `label_addr(isr)`. Since 0.45.34 these count too: an instruction of an `asm` that has the function's name as an operand, outside brackets or in the brackets of `lea` (`push isr`, `mov rax, isr`, `mov qword [rdi], isr`, `lea rax, [rel isr]`), unless it is a `call`, a jump or a `loop`. An `asm` that calls the function or jumps to it, reads the bytes of its code (`mov rax, [isr]`), or names another label that starts the same way (`isr_count`) does not count. `nakedasmok.lap` calls `isr` from an `asm` and prints `10`:

```copihue
let gp: *i64;
let gz: i64;

naked fn isr() { asm("ret"); }

fn work() -> i64 {
    let t: i64 = 5;
    gp = &t;
    t = t + *gp;
    gp = &gz;
    return t;
}

fn main() -> i32 {
    asm("call isr");
    gp = &gz;
    print_int(work());
    println("");
    return 0;
}
```

With `asm("lea rax, [rel isr]");` in place of `asm("call isr");` (`nakedasm.lap`) the error is

```
nakedasm.lap:8:10: error: cannot store &t in the global 'gp', which outlives the function, and the naked function 'isr', whose address the program takes, may run as an interrupt handler and read it at any time: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
      8 |     gp = &t;
        |          ^
1 error, compilation failed
```

0.45.33 compiled it. Fix: give the handler the address of a global or of heap memory, or the value; or, if the `asm` only needs to run the function, `call` it. Measured with 21 probes (`--freestanding`): 0.45.33 compiled all, among them 10 unsafe ones (`push`, `mov` also in capitals, `lea` with and without `rel`, a store of the label to memory, the label in the second instruction of an `asm`, `isr + 0`, an `asm` in another function, and `label_addr(isr)`); 0.45.34 refuses the 10 and compiles the 11 others. In this repository the only `asm` that loads a `naked` function's address is `push user_code` in `tests/usermode/kernel.lap` (the entry to ring 3); the kernel stores no frame address in a global, and compiles as before. Tests: `tests/errors/frame_global_naked_asm.lap`, `frame_global_naked_label.lap` (`--freestanding`), `tests/freestanding/naked_asm_call.lap`.

### `*x = t` of a struct through a pointer that is not a name (0.45.34)

`*p = t` with `p` a name copies the whole struct. With a pointer that is not a name (`*h.p = t`, `*(q + 0) = t`), 0.45.33 stored 8 bytes, the address of `t`, in the first field, and left the others as they were, with no message. Since 0.45.34 it is the same copy as `*p = t`. `derefok.lap` prints `1` and `2`:

```copihue
struct S { a: i64, b: i64 }
struct H { p: *S }

fn main() -> i32 {
    let t: S = S { a: 1, b: 2 };
    let h: H;
    let p: *S = malloc(16);
    h.p = p;
    h.p.b = 9;
    *h.p = t;
    print_int(h.p.a);
    println("");
    print_int(h.p.b);
    println("");
    return 0;
}
```

0.45.33 printed an address and `9`. A value that is not that struct is refused, as for `*p`: with `*h.p = 7;` (`derefint.lap`)

```
derefint.lap:8:5: error: cannot assign i64 to '*h.p' of type S; use a value of type S: a literal S { ... }, another S, or *p with p: *S
      8 |     *h.p = 7;
        |     ^
1 error, compilation failed
```

0.45.33 compiled it and wrote `7` in the first field. Fix: store an `S` (a literal, another `S`, or `*q`), or store the field (`h.p.a = 7;`). In a `bits 16` or `bits 32` function the copy is an error, `cannot assign a whole struct 'S' in bits 32; assign its fields` in 0.45.34 (0.45.33 emitted a 64-bit register there; since 0.45.35 every copy in those functions is an error with another text, below). `*f() = t` stayed an error in 0.45.34 (`cannot assign a whole struct 'S' through a pointer expression; assign its fields`); since 0.45.35 it copies (below). No program of this repository stores a struct this way. Test: `tests/lang/deref_struct_store.lap`.

### An enum written again at the same variable index, or replaced by `*p = t` (0.45.34)

R3 (above) took two indexes for the same element only when they were the same number, and counted `*p = t` as a read of what `p` points to. Since 0.45.34 the same name stored twice names the same element when the function declares it once, no global has that name, its address is never taken, and the second store is a later statement of the same block with nothing in between that assigns it or has a `break` or a `continue` (`xs[i].e`, `a[i].e` in the frame, `ga[i].e`, also in a loop body); and `*p = t` (also `p[0] = t`) and `*h.p = t` write the whole struct the pointer points to (`p.e`, `p.s.e`, `h.p.e`). `indexok.lap` reads the value before it is replaced and prints `2` and `1`:

```copihue
enum Look { Near, Far }
struct S { k: i64, e: Look }

fn look(n: i64) -> Look {
    if (n > 3) { return Look::Far; }
    return Look::Near;
}

fn use_look(l: Look) -> i64 { return match l { Near => 1, Far => 2 }; }

fn set(xs: []S, i: i64) -> i64 {
    xs[i].e = look(5);
    let seen = use_look(xs[i].e);
    xs[i].e = Look::Near;
    return seen;
}

fn main() -> i32 {
    let a: [S; 2];
    let xs: []S = a;
    print_int(set(xs, 1));
    println("");
    print_int(use_look(a[1].e));
    println("");
    return 0;
}
```

With `set` reading nothing in between, and a function that replaces the struct (`indexdead.lap`; its `main` also sets the fields of a local `t: S` and calls `fill(&a[0], t)`):

```copihue
fn set(xs: []S, i: i64) -> i64 {
    xs[i].e = look(5);
    xs[i].k = i;
    xs[i].e = Look::Near;
    return 0;
}

fn fill(p: *S, t: S) -> i64 {
    p.e = look(5);
    *p = t;
    return 0;
}
```

the errors are

```
indexdead.lap:12:5: error: the result of 'look' is kept in 'xs[i].e' (in the memory 'xs' points to, which outlives the function), which is not read before it is written again; match it, or write 'let _ = look(5);' to drop it on purpose
     12 |     xs[i].e = look(5);
        |     ^
indexdead.lap:19:5: error: the result of 'look' is kept in 'p.e' (in the caller's struct: 'p' is a parameter), which is not read before it is written again; match it, or write 'let _ = look(5);' to drop it on purpose
     19 |     p.e = look(5);
        |     ^
2 errors, compilation failed
```

0.45.33 compiled both. Fix: read the value before it is replaced, store only the last one, or drop it on purpose with `let _ = look(5);`. Still counted as read (they compile): an index assigned in between (`j = j + 1`), through `*pi = 0` with `pi = &i`, or by the step of a loop that a `continue` or a `break` reaches; a global or an expression as the index (`a[gx]`, `a[i + 1]`); another local of the same name; a second store under an `if`; `*h.q = t` through another pointer; `*p = f(p)`, which reads it; `h.p = ...` before `*h.p = t`; `p[1] = t`; and two pointers on the way (`p.next.e`). Measured with 27 probes: 0.45.33 compiled all, among them 11 values no path reads; 0.45.34 refuses the 11 and compiles the 16 others. The probes of 0.45.29 to 0.45.33 give the same, but `xs[i].e` twice and `*h.p = t`, now refused; no program of this repository changes. Tests: `tests/errors/memfix_enum_kept_index.lap` (11 forms), `tests/lang/enum_kept_index.lap`.

### Messages (0.45.34)

- `*x = v` of a struct through a pointer that is not a name has the messages of `*p = v`: `cannot assign i64 to '*h.p' of type S; use a value of type S: a literal S { ... }, another S, or *p with p: *S` (`derefint.lap` above), and in `bits 16` or `bits 32` `cannot assign a whole struct 'S' in bits 32; assign its fields`.
- The frame check gives the message of `&isr` (0.45.33) for an `asm` or `label_addr` that loads a `naked` function's address (`nakedasm.lap` above).

Not done in 0.45.34: the three frame refusals of 0.45.31 that are safe, measured again (577 programs of `tests/`, `examples/`, `bench/` and `chronos_lib/`, none refused by the frame or R3 checks in `-O0`, `-O2`, `--freestanding` or `--flat`); two pointers on the way for R3 (no program needs it); a message that says when R3 does not follow a value (that needs a new option); and the timings of `-O2` (finding 40), which need Linux.

### A whole struct through an index of a pointer that is not a name, or through a call (0.45.35)

`*h.p = t` copies the whole struct since 0.45.34 (above). The same store written as an index of a pointer that is not a name (`h.p[i] = t`, `ps[1][0] = t`, `(p + 0)[i] = t`, `(b as *S)[i] = t`), or through the pointer a call gives back (`*getp() = t`, `getp()[i] = t`, `geth().p[i] = t`), was `cannot assign a whole struct 'S' through a pointer expression; assign its fields` in 0.45.34. Since 0.45.35 every one of them is the same copy as `*p = t`: exactly the struct's bytes (a `packed struct` of 17 bytes too), with the messages of `*p = t` for a value of another type. `storeok.lap` prints `2` and `3`, each on its line:

```copihue
struct S { a: i64, b: i64 }
struct H { p: *S }

let gs: [S; 2];

fn getp() -> *S { return &gs[0]; }

fn main() -> i32 {
    let t: S = S { a: 1, b: 2 };
    let h: H;
    h.p = &gs[0];
    h.p[1] = t;
    *getp() = S { a: 3, b: 4 };
    print_int(gs[1].b);
    println("");
    print_int(gs[0].a);
    println("");
    return 0;
}
```

0.45.34 refused it: `storeok.lap:12:5: error: cannot assign a whole struct 'S' through a pointer expression; assign its fields`. A struct that holds a frame address is refused through these stores as through `*gq = t` (the frame check, and the call rule below). Measured in QEMU (`--flat`, `-O0` and `-O2`; `build/s55/mkst.sh`): 101 forms of storing a whole struct (`*x = t` with `x` a name, a field, a cast, a call, an index, a field of a field, a pointer a call gives back; an element, a field, a variable from each kind of source; an argument, a `return`, an initializer), each with a struct of three `i64` and a `packed struct` of 17 bytes, in a region filled with `0xAA` first. With 0.45.34, the 154 that compiled wrote exactly the struct and 38 were the error above; since 0.45.35, 192 compile and write exactly the struct, and the 10 left are refused on purpose (an untyped `let`, and an atomic builtin given a `*S` or a struct). Hosted `-O2`, which these runs do not execute, emits the same copy instructions as `--flat -O2` for every probe. No program of this repository changes. Tests: `tests/lang/struct_store_expr.lap`, `tests/memfix/kernel_struct_store_expr.lap` (QEMU, `MEMOK`).

### A whole struct in `bits 16` and `bits 32` (0.45.35)

The copy of a struct uses 64-bit registers. 0.45.34 refused it in a `bits 16` or `bits 32` function only for `*h.p = t`; `*p = t`, `p[1] = t`, `ga[1] = t`, `gh.s = t`, `gu = gt`, `gu = *p` and a `ph.s = t` compiled into `mov rax, [rbx+0]` inside the 32-bit function, and nasm refused the program (`error: instruction not supported in 32-bit mode`, on lines of `output.asm`), or with a literal the message was `cannot copy this struct value`. Since 0.45.35 every whole-struct copy in those functions is one error, in the one function that copies a struct. With `bits32copy.lap`:

```copihue
struct S { a: i32, b: i32 }

let gs: S;
let gt: S;

bits 32 naked fn copy() {
    gs = gt;
}

fn main() -> i32 { return 0; }
```

```
bits32copy.lap:7:5: error: cannot assign a whole struct 'S' in bits 32: the copy uses 64-bit registers; copy it in a 64-bit function, or with asm (rep movsb)
      7 |     gs = gt;
        |     ^
1 error, compilation failed
```

0.45.34 compiled it to assembly that nasm refused. Fix: copy the struct after the switch to long mode, in a 64-bit function (`fn copy() { gs = gt; }` compiles), or with `asm` (`rep movsb` with `esi`, `edi` and `ecx` set). Measured with 19 forms, each in a `bits 32` and a `bits 16` naked function (`build/s55/mkb32.sh`): 0.45.34 compiled 8 copies in each (16) that nasm refused; since 0.45.35 they are this error. Test: `tests/errors/memfix_struct_copy_bits.lap` (11 forms).

### A frame address stored through the pointer a call gives back (0.45.35)

Since 0.45.22 a store through what a call gives back (`*first(out) = &t`) follows the arguments the call may give back: through `out`, a parameter, it is refused. What else a call may give back was not followed: `slot().p = &x`, `*getpp() = &x`, `getpp()[0] = &x`, `*(malloc(16) as **i64) = &x`, a call through a function pointer, `set(slot(), &x)` with a `set` that stores its second parameter through the first, and a call that gives back its argument on one path and `&g` on another, compiled with no message, and the pointer outlived the frame of `x`. A function cannot give back an address of its own frame, so what it gives back that is not one of its arguments is memory outside the caller's frame. Since 0.45.35 a function's summary also says whether it may give back such a value: a `return` of something that is not a parameter, what comes from one (`q + 8`, a call that gives back `q`) or what is read through one (`*pp`); a local is counted so, since the order of its assignments is not followed there. A store whose place starts at a call that may (`*f()`, `f().next`, `f()[i]`, `f().q[i]`, `*(f() + 8)`), or at a call with no summary (a builtin such as `malloc`, a function pointer), is a store where the value outlives the function, as through a global. With `callesc.lap`:

```copihue
struct T { p: *i64 }

let gt: T;

fn slot() -> *T { return &gt; }

fn keep() -> i64 {
    let x: i64 = 5;
    slot().p = &x;
    return 0;
}

fn main() -> i64 { return keep(); }
```

```
callesc.lap:9:16: error: cannot store &x through the pointer that 'slot' gives back, into memory outside this frame, which outlives the function: 'x' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
      9 |     slot().p = &x;
        |                ^
1 error, compilation failed
```

0.45.34 compiled it. Fix: store the address of a global or of heap memory, or the value. Still allowed: a store through a call that gives back its argument when that argument is in this frame (`first(&t).p = &x`), a field of a struct a call returns by value (a temporary of this frame), and every store in a `main` or a `kmain` whose frame lasts as long as the program. `callescok.lap` prints `12`:

```copihue
struct T { p: *i64 }

let gt: T;
let gk: i64;

fn slot() -> *T { return &gt; }
fn same(q: *T) -> *T { return q; }

fn keep() -> i64 {
    let x: i64 = 5;
    let t: T;
    same(&t).p = &x;
    gk = 7;
    slot().p = &gk;
    return *t.p + *gt.p;
}

fn main() -> i32 {
    print_int(keep());
    println("");
    return 0;
}
```

Refused although safe: a function that gives back a local copy of its parameter (`let r = q; return r;`), used to store a frame address into this frame (`same(&t).p = &x`); give back the parameter itself (`return q;`). Measured with 29 probes (`build/s55/mkesc.sh`): of 21 unsafe ones, 0.45.34 refused 1 by the frame check and 9 with the error of the store itself (`through a pointer expression`), and compiled 11; since 0.45.35 the frame check refuses the 21, the 7 safe ones compile, and the one above is refused. No program of this repository changes. Tests: `tests/errors/memfix_frame_call_place.lap` (14 forms), `memfix_frame_call_struct.lap` (6 whole-struct forms), `tests/lang/frame_call_place_ok.lap`.

### Messages (0.45.35)

- A whole struct in `bits 16` or `bits 32`: `cannot assign a whole struct 'S' in bits 32: the copy uses 64-bit registers; copy it in a 64-bit function, or with asm (rep movsb)` (0.45.34: `...; assign its fields`, and a field store does not assemble in those functions either).
- A frame address through what a call gives back: `cannot store &x through the pointer that 'slot' gives back, into memory outside this frame, which outlives the function: ...`, and for a function that stores its parameter there, `cannot pass &x to 'set', which stores its parameter 'v' through its parameter 'q', so it would be stored through the pointer that 'slot' gives back, ...`.
- `cannot assign a whole struct 'S' through a pointer expression; assign its fields` is gone. If a store of a whole struct through an index reaches the code that stores a number without being seen as a copy (no form of the probes does), it is `cannot assign a whole struct 'S' through this expression; name the pointer first: let p: *S = ...; p[i] = value;` rather than 8 bytes.

Not done in 0.45.35: a store of a number or a field in `bits 16`/`bits 32` code (`gx = 5`, `gu.a = 5`) still emits 64-bit registers that nasm refuses (finding 123); the three frame refusals of 0.45.31 that are safe and two pointers on the way for R3 (no program needs them); a message that says why R3 does not follow a value (below the list of what it does not follow, in REFERENCE, which says it; an output for each such value would need an option); and the timings of `-O2` (finding 40), which need Linux.

### `*e = v` through a typed pointer stores the pointee's width (0.45.36)

`*e` reads the pointee's width since 0.45.14, whatever gives the pointer. The store `*e = v` did so only through a call (`*mem(8) = v`): through any other pointer that is not a bare name (`*(q + 1) = v`, `*h.p = v`, `*ps[1] = v`, `**pp = v`) it stored 8 bytes, `mov [rbx], rax`, so with `q: *u8` seven bytes past the pointee were overwritten, with no message. Since 0.45.36 the store takes the pointee's width, its `volatile` mark and its type check, as `*p = v` and `p[i] = v` already did. An address with no pointer type (`*(rbp + 136) = x`) has no pointee and is still the mode's width. `widthok.lap` prints `7` and `9`, each on its line (with 0.45.35 the store was `mov [rbx], rax`, which also wrote zeros over `zone[2]` and past the array):

```copihue
let zone: [u8; 4];

fn main() -> i64 {
    let q: *u8 = &zone[0];
    zone[2] = 9;
    *(q + 1) = 7;
    print_int(zone[1]);
    println("");
    print_int(zone[2]);
    println("");
    return 0;
}
```

With the check, a value that does not fit the pointee is the error of `*p = v`. `widthbad.lap` (the same program with `*(q + 1) = 300;`):

```
widthbad.lap:5:16: error: expected u8, found integer literal 300; u8 holds 0 to 255: write a value in that range, or '300 as u8' for its low 8 bits (44)
      5 |     *(q + 1) = 300;
        |                ^
1 error, compilation failed
```

0.45.35 compiled it and stored 44 and seven zero bytes. Fix: store a value of the pointee's type (`300 as u8` if the low byte is meant). Pointer arithmetic counts bytes (`*(d + 4)` with `d: *u32` is the next `u32`). Measured in QEMU (`--flat`, `-O0` and `-O2`, with and without `--checked`): the 12 forms of `tests/memfix/kernel_store_width.lap` stored 8 bytes each with 0.45.35 (`FAIL01`); since 0.45.36 each stores its width (`MEMOK`). No program of this repository changes. Tests: `tests/memfix/kernel_store_width.lap`, `tests/lang/store_width.lap`, `tests/errors/memfix_store_width.lap`.

### Memory with a name in `bits 16` and `bits 32` (0.45.36)

In a `bits 16` or `bits 32` function a register holds 4 bytes. A global, a field, an element and `*p` were read and stored there with the 64-bit code (`mov [gx], rax`, `push rax`, `lea rbx, [ga]`, `movsxd rax`), which nasm refused (`instruction not supported in 32-bit mode`). Since 0.45.36 they are read and stored with `eax` at the place's width: a global, a field of a global struct and an element at a constant index are one operand (`[count]`, `[rec+2]`, `[table+4]`); through a pointer (a parameter, a global or local pointer, a pointer field, `*p`, `p[1]`, `p.f`) the pointer goes in `ebx`, which is saved and restored. A pointer is 8 bytes in memory, as 64-bit code reads it: its low 4 bytes, and a store sets the high 4 to zero. A scalar global has an 8-byte slot that 64-bit code reads whole: a store writes its low 4 bytes and the high 4 with the value's extension (zero, or the sign of an `i8`, `i16` or `i32`). `&` of a global, a field or an element is `mov eax`. With `b32ok.lap`, compiled with `--freestanding`:

```copihue
struct Rec { a: u8, w: u16 }

let count: u32;
let rec: Rec;
let table: [u16; 4];

bits 32 naked fn setup() {
    count = 5;
    rec.w = 0x1234;
    table[2] = rec.w;
}
```

`setup` is:

```
    mov eax, 5
    mov dword [count], eax
    mov dword [count+4], 0
    mov eax, 4660
    mov word [rec+2], ax
    movzx eax, word [rec+2]
    mov word [table+4], ax
    ret
```

0.45.35 emitted `mov [count], rax` and `push rax` there. What has no 32-bit form is an error that says what to write: an 8-byte integer, and an element at a variable index (the scaled address and the bounds check of `--checked` are 64-bit code). With `b32bad.lap`:

```copihue
let big: u64;
let table: [u16; 4];

bits 32 naked fn setup(i: u32) {
    big = 1;
    table[i] = 7;
}
```

```
b32bad.lap:5:5: error: cannot store a u64 in bits 32: a register holds 4 bytes here; use a 32-bit type, or store it in a 64-bit function
      5 |     big = 1;
        |     ^
b32bad.lap:6:11: error: an element at a variable index is not available in bits 32; use a constant index, or write the element with asm
      6 |     table[i] = 7;
        |           ^
2 errors, compilation failed
```

Fix: a `u32` (or the store in a 64-bit function), and a constant index or `asm`. A read of an 8-byte integer is `cannot read a u64 in bits 32: ...`, also `*p` with `p: *u64`, which 0.45.35 read as its low 4 bytes with no message.

The first parameter of a `bits 32` function lives in `eax`, the accumulator. A store through a pointer computes the address in `eax` first, so a value that reads that parameter would read the address instead: that is an error. With `b32clash.lap`:

```copihue
struct Rec { a: u32, w: u16 }

bits 32 naked fn set(v: u32, p: *Rec) {
    p.a = v;
}
```

```
b32clash.lap:4:11: error: 'v' is in eax, which this store overwrites with the address before it reads the value; copy it to a local first: let t = v;
      4 |     p.a = v;
        |           ^
1 error, compilation failed
```

Fix: `let t: u32 = v;` first, then `p.a = t;` (a naked local is a slot next to the function; `t` is read from it after the address is in `ebx`). Through the first parameter itself (`fn set(p: *Rec, v: u32) { p.a = v; }`) the address is already in `eax` and there is no clash. Measured with 472 probes (`build/s56/mk123.sh`: 23 forms of place in reads, stores and addresses, `u8`, `u16`, `u32`, `u64` and a pointer, in `bits 32` and `bits 16`): with 0.45.35, 360 compiled into 64-bit registers that nasm refused, 24 assembled and 8 were errors; since 0.45.36, at `-O0` and `-O2`, none has a 64-bit register, 294 assemble and 178 are the errors above. In QEMU, `tests/memfix/kernel_bits32_place.lap` stores and reads in `bits 32` before the switch to long mode, and `kmain` checks every value and the whole 8 bytes of each slot in 64-bit code (`MEMOK`). Tests: that kernel, `tests/freestanding/bits32_place.lap`, `tests/errors/memfix_bits32_place.lap`.

### A `*volatile T` field keeps its mark (0.45.36)

`struct Dev { reg: *volatile u32 }` dropped the `volatile` of the field's type: the field was a `*u32`, so `d.reg = p` with `p: *volatile u32` was `expected *u32, found *volatile u32`, and the accesses through `d.reg` were not volatile. Since 0.45.36 the field keeps the mark, as a local and a global do: a `*volatile u32` goes into it, `*d.reg`, `d.reg[i]` and `*(d.reg + k)` read and store with the `; volatile` mark, exactly as through a `*volatile u32` parameter, and the field can be passed on to a `*volatile u32` parameter. `volok.lap` prints `5`:

```copihue
struct Dev { reg: *volatile u32 }

let regs: [u32; 2];

fn main() -> i64 {
    let d: Dev;
    let p: *volatile u32 = &regs[0] as *volatile u32;
    d.reg = p;
    *d.reg = 5;
    print_int(regs[0]);
    println("");
    return 0;
}
```

0.45.35 refused it: `volok.lap:8:13: error: expected *u32, found *volatile u32`. Dropping the mark is now the error it is for a local. `volbad.lap` (the field into `let q: *u32 = d.reg;`):

```
volbad.lap:8:21: error: expected *u32, found *volatile u32
      8 |     let q: *u32 = d.reg;
        |                     ^
1 error, compilation failed
```

Fix: keep the mark (`let q: *volatile u32 = d.reg;`), or drop it on purpose with `as *u32`. Measured: the mark changes no instruction (the `-S` of a probe with 21 accesses through such fields is the same at `-O0`, `-O2` and `--freestanding -O2` with the comments removed); 14 of them gain the mark, each form the same as through a parameter at `-O0`. A field of a struct reached through a `*volatile P` (`s.x`) has no mark at `-O0` through a field, a local or a parameter; at `-O2` a pointer local in a register marks it. Tests: `tests/lang/volatile_field.lap`, `tests/freestanding/volatile_field.lap`, `tests/errors/memfix_volatile_field.lap`.

### A frame address through a pointer of a struct a call returns, or through a local from a call (0.45.36)

Since 0.45.35 a frame address stored through what a call gives back is refused when the call may give back memory outside the frame (above). A place that starts at a call returning a struct by value was taken for that temporary of the frame, also past its pointer fields, and a local that holds what such a call gives back was not followed out of the frame: `mk().p.x = &y`, `*mk().q = &y`, `mk().q[0] = &y`, `mkw().s.p.x = &y`, `keep(mk().p, &y)`, `let p = getp(); p.x = &y;` and `let s = mk(); s.p.x = &y;` compiled, and the address outlived the frame. Since 0.45.36 a place that goes through a pointer after the temporary is memory the call gives back, and a variable that gets a value from such a call (the value, a part of the struct it returns, or a read through what it gives back) comes from it. With `callbad.lap`:

```copihue
struct T { x: *i64, k: i64 }
struct S { p: *T, n: i64 }

let gt: T;

fn getp() -> *T { return &gt; }
fn mk() -> S { return S { p: &gt, n: 0 }; }

fn keep() {
    let y: i64 = 1;
    let p: *T = getp();
    p.x = &y;
    mk().p.x = &y;
}

fn main() -> i64 {
    keep();
    return 0;
}
```

```
callbad.lap:12:11: error: cannot store &y through 'p', which comes from what 'getp' gives back, memory outside this frame, which outlives the function: 'y' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     12 |     p.x = &y;
        |           ^
callbad.lap:13:16: error: cannot store &y through the pointer that 'mk' gives back, into memory outside this frame, which outlives the function: 'y' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     13 |     mk().p.x = &y;
        |                ^
2 errors, compilation failed
```

0.45.35 compiled it. Fix: store the value, or the address of a global or of heap memory. Still allowed: through a call that gives back only its argument when that argument is in this frame, and the temporary itself. `callok.lap` prints `7`:

```copihue
struct T { x: *i64, k: i64 }
struct S { p: *T, n: i64 }

fn wrap(p: *T) -> S { return S { p: p, n: 0 }; }

fn main() -> i64 {
    let y: i64 = 7;
    let t: T;
    wrap(&t).p.x = &y;
    print_int(*t.x);
    println("");
    return 0;
}
```

Refused although safe, as since 0.45.35: a function that gives back a local copy of its argument (`let s: S; s.p = p; return s;`) used to store into this frame; build the value in the `return` (`return S { p: p, n: 0 };`), as `wrap` does. Measured (`build/s56/mkcall.sh`): the 7 forms and the 2 locals above compiled with 0.45.35; now they are errors, and the safe ones compile with the same `-S`. The 29 probes of 0.45.35 and the 285 of the earlier rounds give the same results. No program of this repository changes; one test changes: `tests/errors/memfix_frame_unknown_int.lap` gets the error at `*pn = &t as i64` too (pn comes from a call whose summary says it may give back something that is not its argument). Tests: `tests/errors/memfix_frame_call_value.lap` (8 forms), `tests/lang/frame_call_struct_ok.lap`.

### Naked parameters: a signed one in `bits 16`, and a pointer one in 64-bit code (0.45.36)

A naked parameter is the register that holds it. In `bits 16` that register has 16 bits (`ax`, `cx`, `dx`, `si`), and the call passes the argument at that width, already extended to it. An `i16` or `i8` parameter was read with `movzx eax, ax`, so -1 was 65535 and `v < 0` was false. Since 0.45.36 a signed type that fits the register is read with `movsx`. With `b16param.lap`, compiled with `--freestanding`:

```copihue
let level: i32;

bits 16 naked fn set_level(v: i16) {
    level = v;
}
```

`set_level` is `movsx eax, ax`, `mov dword [level], eax`, the sign of the slot's high half, `ret` (0.45.35: `movzx eax, ax`). A type wider than the register (`i32` or `i64` in `bits 16`, `i64` in `bits 32`) is the register as the call passes it, zero-extended in `bits 16`: its value keeps the register's low bits, as `tests/boot/call16.lap` and the other kernels of the repository use `i64` there.

In 64-bit code a naked pointer parameter used to store or read through it (`*p = v`, `p[1] = v`, `p.f = v`, `p.arr[1] = v`, `p.f`, `&p.f`) was loaded from `[rbp0]`, a slot that does not exist, and nasm refused the program (`symbol 'rbp0' not defined`, which the compiler reported as a bug of its own). Since 0.45.36 it is the register. `nakedok.lap` prints `7`:

```copihue
let zone: [u8; 4];

naked fn put(v: u8, p: *u8) {
    p[1] = v;
}

fn main() -> i64 {
    put(7, &zone[0]);
    print_int(zone[1]);
    println("");
    return 0;
}
```

Measured: 16 probes of each integer type as a `bits 16` and a `bits 32` parameter (`build/s56/mkparam.sh`); 9 loads of `[rbp0]` in 10 naked functions (`build/s56/m/naked64.lap`), now none. In QEMU `tests/memfix/kernel_naked_param.lap` stores and reads through the pointer parameter of naked functions (`MEMOK`; 0.45.35 did not assemble it). Tests: that kernel, `tests/freestanding/bits16_param.lap`.

### Messages (0.45.36)

- The position of an error about the place of a store into an element, a field or a name is the start of the place, as for `*x = t` (before, the `=`): `posbad.lap:6:5: error: cannot assign i64 to 'a[i]' of type P; ...` for `    a[i] = 5;` (0.45.35: `6:10`). 30 messages of 9 `.err` files move to that column.
- `bits 16`/`bits 32`: `cannot store a u64 in bits 32: a register holds 4 bytes here; use a 32-bit type, or store it in a 64-bit function`, `cannot read a u64 in bits 32: ...; ... read it in a 64-bit function`, `an element at a variable index is not available in bits 32; use a constant index, or write the element with asm`, `'v' is in eax, which this store overwrites with the address before it reads the value; copy it to a local first: let t = v;` (and for the register by name, `this store writes the address into eax before it reads eax; copy eax to a local first: let t = eax;`).
- The frame check: `cannot store &y through 'p', which comes from what 'getp' gives back, memory outside this frame, which outlives the function: ...`.
- A store `*e = v` through a typed pointer checks the value against the pointee: `expected u8, found integer literal 300`.

Not done in 0.45.36: a naked parameter wider than its register (`i32` in `bits 16`) keeps only the register's bits, as the repository's kernels use `i64` there; making it an error would refuse them (a decision for later). The three frame refusals of 0.45.31 that are safe, two pointers on the way for R3, and the order of the assignments of a returned local (no program needs them); and the timings of `-O2` (finding 40), which need Linux.

### A narrow scalar whose address is taken is read at its width (0.45.37)

A `u8`, `i8`, `u16`, `i16`, `u32` or `i32` local, parameter or global lives in an 8-byte slot. A store by name writes the whole slot with the value's extension, and a read by name read the whole slot. A store through its address (`*p = v` with `p = &x`, a function that writes through the pointer it gets, an atomic) writes only the type's width, so the read by name kept the old high bytes, with no message: with `x: i8` holding 1, `*p = -2` left `00 .. 00 FE` and `x` read 254. Since 0.45.37 a name whose address is taken (`&x` in its function, `&g` anywhere in the program) is read at its width, with its sign (`movsx rax, byte [rbp-8]`), in 64-bit code and in `bits 16`/`bits 32`. `slotok.lap` prints `-2` and `5`, each on its line (0.45.36: `254` and `5`):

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

There is no error to show: the rule changes what the name reads. A name whose address is never taken is read as before, the whole slot, which only a store by name writes. An `asm` that writes part of a slot by its name is not seen (take the address, or write the whole slot). Measured in QEMU with 2754 probes (`build/s57/wp/gen.sh`: 70 kinds of place, a name, `*p`, `p[i]`, `*(p + k)`, a cast, a field, a field of a field, an element, a field of an element, a field through a pointer, `**pp`, a call, a volatile pointer, a global or local struct or array, each stored with a variable and an immediate and read in a `let`, a comparison, a wider sum and a read-modify-write, and 39 more of slots, narrow arithmetic, parameters, literals and atomics, for `u8`, `u16`, `u32`, `i8`, `i16`, `i32`, at `-O0` and `-O2`, with and without `--checked`): with 0.45.36 every store and read of a field, an element and memory through a pointer wrote and read exactly its width; the 7 forms of a slot written through its address (a local, a callee, a sum, a global, a parameter) failed for `i8`, `i16` and `i32`, 21 probes, and passed for the unsigned types, whose high bytes stay zero. The same probes in hosted `-O2` code (each probe's hosted function put in place of the flat one and booted) give the same results. In `bits 32` (330 probes, `gen32.sh`), 0.45.36 failed the slot of an `i8` and an `i16`; its other 30 failures, the same with both compilers, are the first parameter read after a store (finding 131, below). One program of this repository reads such a slot and changes its `-S`, with the same results: `tests/memfix/kernel_bits32_place.lap` (`&gi8`, `&g32`). Tests: `tests/lang/slot_addr_width.lap`, `tests/memfix/kernel_slot_width.lap` (QEMU, also `bits 32`; `FAIL01` with 0.45.36).

### An atomic on a `*volatile i32` gives back an `i32`; `compare_exchange` on 32 bits (0.45.37)

The result of an atomic has its pointee's type. On a 32-bit cell the instruction leaves `eax`, which the processor zero-extends, and an `i32` was left that way: `atomic_load_acquire`, `atomic_load_seq_cst`, `swap`, `fetch_add`, `atomic_add` and `compare_exchange` gave 4294967291 for -5, and `atomic_load_acquire(p) < 0` was false, with no message. Since 0.45.37 an `i32` is sign-extended (`movsxd rax, eax`); a `u32` stays zero-extended. And `compare_exchange` on a `*volatile u32` or `*volatile i32` did not assemble: the expected value was pushed as `rax` and popped as `eax`, which 64-bit code does not have. `atomok.lap` prints `-5`, `-5` and `3`, each on its line:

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

0.45.36 did not build it:

```
copihue: warning: the built-in assembler does not take this program (line 157: instruction not covered (pop operand shape): 'pop eax'); falling back to nasm and ld
output.asm:124: warning: implicit DEFAULT ABS is deprecated [-w+implicit-abs-deprecated]
output.asm:157: error: instruction not valid with 32-bit operand size
copihue: error: assembler (nasm) failed; this is a compiler bug, please report it
```

Without `compare_exchange`, it printed `4294967291` for the first value. Nothing to change in a program, unless it compensated the zero extension of an `i32` by hand (`& 0xFFFFFFFF` is no longer needed). `tests/lang/atomics.lap` changes its `-S` (one `movsxd`), with the same output. Tests: `tests/lang/atomic_i32.lap`, `tests/lang/atomic_cx32.lap`, `tests/memfix/kernel_atomic32.lap` (QEMU; with 0.45.36 `FAIL01` without `compare_exchange`, and it does not assemble with it).

### `--boot` has no data section: a global goes in the section of `_start` (0.45.37)

`--boot` writes the code of the sector and nothing else: no `.data`, no `.bss`, no string literals. A global outside a section and a string literal had no bytes, and nasm refused the sector with `symbol `count' not defined`, which does not say what to do. Since 0.45.37 each is a compiler error. `bootbad.lap`:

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

Fix: the global inside the section that holds `_start`, as the message says. `bootok.lap` boots in QEMU and writes `CO` to COM1:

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

A string literal is `--boot writes no data section, so this string literal would not exist; put its bytes in a data block (data msg { db 104, 105, 0; }) and use &msg`. nasm warns `uninitialized space declared in .boot section: zeroing` for such a global: it takes 8 zero bytes of the sector. No program that built with `--boot` changes (577 programs of `tests/`, `examples/` and `bench/`). Tests: `tests/errors/boot_data.lap`, `tests/boot/section_let.lap`.

### A naked parameter wider than its register, measured (0.45.37)

Not changed, measured: in `bits 16` a call passes each argument in a 16-bit register (`push ax` / `pop`), and the callee reads it zero-extended. An `i32` parameter gets the low 16 bits of the argument: booted in QEMU, `take32(-1)` stored 65535 and `take32(70000)` stored 4464; an `i16` gets -1. In `bits 32` an `i64` parameter is its 32-bit register, and an `i64` cannot be stored or compared beyond that there (`cannot store a i64 in bits 32: ...`; `constant 0x100000000 does not fit in 32 bits (bits 32)`). Ten programs of this repository take an `i64` (or, in `tests/freestanding/div_raw.lap`, an `i32`) in `bits 16` or `bits 32` and pass small values. Pass a value that fits the register (`i16`/`u16` in `bits 16`), or split a wider one into two parameters.

### Messages (0.45.37)

- `--boot writes no data section, so global 'count' would not exist; declare it in the section of _start: section ".boot" @ 0x7C00 { let count ... }` and `--boot writes no data section, so this string literal would not exist; put its bytes in a data block (data msg { db 104, 105, 0; }) and use &msg` (before, nasm's `symbol not defined`).

Not done in 0.45.37: in `bits 16`/`bits 32` the first parameter lives in `eax`, which every expression overwrites; reading it after a statement that computed something (`*p = 90; o = *p;` with `p` the first parameter) reads what the statement left there, with no message (the rule is documented in REFERENCE; an error needs to follow `eax` through the function, finding 131). In `--boot`, a `data` block outside the section of `_start` lands in front of it and the sector grows past 512 bytes with no message (finding 133). A naked parameter wider than its register (above). The three frame refusals of 0.45.31 that are safe, two pointers on the way for R3, the order of the assignments of a returned local (no program needs them), and the timings of `-O2` (finding 40), which need Linux. (Findings 131 and 133 are closed in 0.45.38, below.)

### The first parameter in the accumulator, `bits 16` and `bits 32` (0.45.38)

The first parameter of a `bits 16` or `bits 32` naked function is `ax` or `eax`, where every expression leaves its value. A read after code that overwrote it read that code's value, with no message: after `*p = 90`, `o = *p` read the address 90 (finding 131). It cannot be kept for later (no frame; a slot next to the function would be shared by a recursive call or an interrupt), so since 0.45.38 that read is an error that names the line that overwrote it. The parameter's own read, `cli()`/`hlt()`-like instructions, a store or a register write of the parameter itself, an assignment to it, and a comparison that only jumps on the flags keep it; an `if` arm that ends in `return` does not reach the code after it; a loop whose body overwrites it does not keep it for the next turn. `accbad.lap`:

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

`outb` evaluates the port into `eax` first; 0.45.37 built this sector, and in QEMU it wrote `S` and a stray byte instead of `OK`. Fix, as the message says: `let q: *u8 = p;` first, then `*q` and `q[1]`. That sector (`accok.lap`) boots in QEMU and writes `OK` to COM1. Measured with 0.45.37: of the 330 `bits 32` probes of 0.45.37 (`gen32.sh`), the 30 reads through the first parameter after a store gave the wrong value; now they are 30 errors, and with the fix of the message all 330 pass in QEMU with both compilers. Two programs of this repository had it, `tests/freestanding/bits32_place.lap` and `tests/freestanding/div_raw.lap` (`rem_raw(a, b)` took the quotient as `a`); their source is fixed. Tests: `tests/errors/memfix_acc_param.lap`, `tests/freestanding/acc_param_ok.lap`.

### A naked `return;` is the one `ret` (0.45.38)

`return` in a naked function is a single `ret`, as falling off the end. A `return;` with no value wrote `xor rax, rax` before it (finding 134): in 64-bit code the caller got 0 instead of what the function left in `rax`, and in `bits 16`/`bits 32` nasm refused the instruction. `tests/lang/naked_return.lap`:

```copihue
naked fn plain() {
    rax = 7;
    return;
}
```

`print_int(plain()); println("");` prints `7` (0.45.37: `0`). The test prints `24`, `25` and `7`, each on its line. One program changes its `-S`: `tests/native/refuse_naked.lap` loses the `xor`.

### `--boot` writes one sector (0.45.38)

The sector is the section of `_start`, from its first byte, padded to 510 bytes, and the signature. nasm puts `.text` in front of `_start` and any other section after the signature, so something in another section was outside the sector, with no message: with `_start` in `section ".boot"` and a `data` block outside it, 0.45.37 wrote 515 bytes starting with the data, and in QEMU that sector wrote nothing (finding 133). Since 0.45.38 it is an error, also with `-S`. `bootsecbad.lap`:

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

Fix: the `data` block inside the section, as in `accok.lap` above (it writes `OK`). When the sector is built, more than 510 bytes of code is `copihue: error: --boot: the code of the sector is 552 bytes, and a boot sector holds 510 in front of its signature (0xAA55); move code into a second stage that the sector loads` (before, nasm's `TIMES value -42 is negative`), and a sector that is not 512 bytes (a section an `asm` opens) is `copihue: error: --boot: the sector is 515 bytes, not 512: bytes outside the section of _start are in front of the entry or past the signature; keep every byte in the section of _start`. No program that built with `--boot` changes (584 programs of 0.45.37, 16 sectors of 512 bytes). Tests: `tests/errors/boot_section.lap`, `boot_section_after.lap`, `tests/boot/refuse/*.lap`.

### An integer literal keeps its value or is an error (0.45.38)

A literal is 64 bits; hex and binary keep their 64 bits (`0xFFFFFFFFFFFFFFFF` is -1). A decimal literal past the largest `i64`, and any literal past 64 bits, wrapped with no message: `99999999999999999999` was -1, `let a: i64 = 18446744073709551615;` was -1, and a binary literal of 64 digits was cut at 63 characters (finding 135). `litbad.lap`, with `let mask: i64 = 18446744073709551615;`:

```
litbad.lap:2:21: error: integer literal 18446744073709551615 does not fit in i64 (at most 9223372036854775807); write its 64 bits in hex: 0xFFFFFFFFFFFFFFFF
      2 |     let mask: i64 = 18446744073709551615;
        |                     ^
1 error, compilation failed
```

Fix: the hex of the message; `let mask: i64 = 0xFFFFFFFFFFFFFFFF; print_int(mask); println("");` prints `-1`. `-9223372036854775808` is still accepted. No program of this repository changes. Tests: `tests/errors/memfix_literal_range.lap`, `tests/lang/literal_edges.lap` (prints `-1`, `-1`, `-1` and `1`, each on its line).

### Widths measured again: `u64`, `i64`, pointers, slices of structs, enums (0.45.38)

The probes of 0.45.37 again, with `u64`, `i64`, `*u8` and `*u32` as the type of the place, and new places: an element and a field of a slice of structs (`sl[i].f`, `sl[i].arr[i]`, `sl[i].s.f`, `sl.ptr[1].f`, a slice of a local and of a global array), an element of a slice of the type, an enum in a field of a struct (local and global), and a struct through the pointer an enum holds (stored and read). 1848 probes in QEMU, each at `-O0`, `-O2` and with `--checked`: with 0.45.37 and with 0.45.38 all 1848 write and read exactly their bytes. An enum field cannot be a struct (`an enum field must be an integer or a pointer`), so a struct is inside an enum through a pointer.

### A naked parameter wider than its register (0.45.38)

Not changed, as decided in 0.45.37: ten programs of this repository take an `i64` (or an `i32`) in `bits 16`/`bits 32` and pass small values; an error would reject them, and a warning would print on each of their builds.

### Messages (0.45.38)

- `'p' lives in eax, which line 10 overwrites before this read; copy it to a local at the start of the function: let t: *u32 = p;` and `... before the loop comes back to this read; ...` (before, no message).
- `--boot writes one sector, the section of _start (...); data block 'msg' is in section '.text', which would land outside it, in front of _start or past the signature; move it into the section of _start` (also `function`, `global`), `--boot: the code of the sector is N bytes, ...` (before, nasm's `TIMES value -N is negative`) and `--boot: the sector is N bytes, not 512: ...` (before, no message).
- `integer literal ... does not fit in i64 (at most 9223372036854775807); write its 64 bits in hex: 0x...` and `integer literal ... does not fit in 64 bits` (before, no message).

Not done in 0.45.38: a `u64` takes no literal of 2^63 or more, and the message names the wrapped value (`expected u64, found integer literal -1` for `0xFFFFFFFFFFFFFFFF`; write `-1 as u64`); `let b: i64 = 9223372036854775808;` is still the smallest `i64` (that literal is accepted for `-9223372036854775808`). A naked parameter wider than its register (above). The three frame refusals of 0.45.31 that are safe, two pointers on the way for R3, the order of the assignments of a returned local, and the timings of `-O2` (finding 40), which need Linux. (The `u64` literal and `9223372036854775808` are closed in 0.45.39, below.)

### A `u64` is unsigned (0.45.39)

In 64-bit code a `u64` used the signed instructions, so a value of 2^63 or more was a negative number in `>>`, `/`, `%` and the ordered comparisons, with no message (finding 140). Measured with 0.45.38 in QEMU, with `x = -1 as u64`: `x >> 60` was -1, `x / 2` was 0, `x % 10` was -1, and `1 < x` was false. Since 0.45.39 an operation with a `u64` operand shifts with `shr`, divides with `div` and compares with `jb`/`ja`, and its result is a `u64` (so `(x | 0) >> 60` stays unsigned). A `u32` is zero-extended into 64 bits, so with an `i64` it still compares signed. `u64ok.lap`:

```copihue
fn main() -> i64 {
    let x: u64 = 0xFFFFFFFFFFFFFFFF;
    print_int((x >> 60) as i64);
    println("");
    print_int((x % 10) as i64);
    println("");
    return 0;
}
```

It prints `15` and `5`, each on its line (with `-1 as u64` in place of the literal, 0.45.38 printed `-1` and `-1`). Three programs of this repository change their `-S` with the same output: `examples/lowlat/bench/book.lap` and `match.lap` (`(rng >> 16) & 32767` with `rng: u64`: `sar` becomes `shr`; the mask keeps the same bits) and `tests/lang/assign_wide.lap` (a `u64` divided by 1000: `cqo`/`idiv` becomes `xor edx, edx`/`div`). Tests: `tests/lang/u64_unsigned.lap`, `tests/memfix/kernel_u64_ops.lap` (QEMU: `MEMOK`; 0.45.38 `FAIL01`).

### A `u64` takes a literal of 2^63 or more (0.45.39)

`let x: u64 = 0xFFFFFFFFFFFFFFFF;` was `expected u64, found integer literal -1` (finding 136). A literal written as 2^63 or more (in hex or binary) is its 64 bits: a `u64` takes it, also as an argument, in a comparison and as the value of a `const`; an `i64` takes it as before (`0xFFFFFFFFFFFFFFFF` is -1). A narrower destination names it as written, `u64bad.lap` with `let w: u32 = 0xFFFFFFFFFFFFFFFF;`:

```
u64bad.lap:2:18: error: expected u32, found integer literal 0xFFFFFFFFFFFFFFFF; u32 holds 0 to 4294967295: write a value in that range, or '0xFFFFFFFFFFFFFFFF as u32' for its low 32 bits (4294967295)
      2 |     let w: u32 = 0xFFFFFFFFFFFFFFFF;
        |                  ^
1 error, compilation failed
```

Fix: a literal that fits (`0xFFFFFFFF`), or the conversion `0xFFFFFFFFFFFFFFFF as u32`. `-1` is still not a `u64` (`-1 as u64` is). Tests: `tests/lang/u64_literal.lap`, `tests/errors/memfix_literal_u64.lap`.

### `9223372036854775808` only after a minus sign (0.45.39)

The literal 2^63 was accepted everywhere because `-9223372036854775808`, the smallest `i64`, is that literal negated, so `let low: i64 = 9223372036854775808;` was the smallest `i64` with no message. It is accepted now only right after a unary minus. `litmin.lap`:

```
litmin.lap:2:20: error: integer literal 9223372036854775808 does not fit in i64 (at most 9223372036854775807); write -9223372036854775808 for the smallest i64, or its 64 bits in hex: 0x8000000000000000
      2 |     let low: i64 = 9223372036854775808;
        |                    ^
1 error, compilation failed
```

Fix: `let low: i64 = -9223372036854775808;` (`print_int(low + 1); println("");` prints `-9223372036854775807`). After a binary minus (`5 - 9223372036854775808`) or in parentheses (`-(9223372036854775808)`) it is the same error. Test: `tests/errors/memfix_literal_min.lap`.

### The accumulator by name in a naked function (0.45.39)

`rax` (`eax`, `ax` in `bits 32`/`bits 16`) is the accumulator, where every expression leaves its value. A naked function that wrote it by name and read it back after other code read what that code left, with no message: `rax = 24; if (n == 0) { ... } rax = rax + 1;` gave `n + 1`, because the condition loads `n` into `rax` (finding 137 for `bits 16`/`bits 32`, where `eax = 24` and then `ecx == 0` gave 7 for `ecx = 7`). Measured with 0.45.38 in QEMU: six 64-bit forms and five `bits 32` forms, all wrong. Since 0.45.39 the compiler follows what the accumulator holds, as it does for the first parameter in `bits 16`/`bits 32` (0.45.38): what it held when the function began, a write by name (`rax = 24`, `pop(rax)`), the result of a call to a function of the program or of `syscall`, and an `asm` that names it (`asm("mov rax, cr2")`) or writes it without naming it (`cpuid`, `rdtsc`, `in`, ...); a read of `rax` or `eax`, a quiet instruction (`cli()`), a `push`, another `asm`, a store and a comparison that only jumps on the flags keep it; reading `al` (or `ax`) zero-extends it, which keeps `al` and changes the wider names. Anything else overwrites it, and a read by name after that, or a bare `syscall()` (it takes its number from `rax`), is an error with the line. `raxbad.lap`:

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

Fix: `rax = 24;` after the `if`; the function gives `25` (run in QEMU). When the code in front of the read on its own line overwrites it (`rsi = n + rax;`), the message says `put rax first in the expression, or copy it before this line: rsi = rax;`. In `bits 32`, `eaxbad.lap` (`eax = 24; if (ecx == 0) { esi = 1; } o = eax as u32;`) gives `eaxbad.lap:6:9: error: 'eax' is the accumulator, which line 5 overwrites before this read; write eax after that line, or push(eax) before that line and pop(eax) after it`. No program of this repository reads the accumulator after code that overwrote it; the first version, which counted a call as overwriting it, refused `tests/freestanding/rax_branch.lap`, which reads the result of `syscall()` in `rax` as REFERENCE documents. `push()` and `pop()` of another register no longer count as overwriting the first parameter in `bits 16`/`bits 32` (0.45.38 refused the read after them). Tests: `tests/errors/memfix_acc_rax.lap`, `memfix_acc_named.lap`, `tests/memfix/kernel_acc_rax_ok.lap`, `kernel_acc_named_ok.lap` (QEMU, the forms that keep it), `tests/freestanding/acc_stack_ok.lap`.

### A struct literal and an array literal take values that fit (0.45.39)

`p.a = v`, `a[i] = v` and a global array check that the value fits; a field of a struct literal and an element of a local array literal did not, and the store kept the low bytes (finding 138): `P { a: 300 }` with `a: u8` stored 44, `40000` in an `i16` -25536, `[7, 300, -1]` in a `[u8; 3]` 44 and 255, and an `i64` variable lost its high bytes. `fitbad.lap`:

```copihue
struct P { a: u8, b: i16 }

fn main() -> i64 {
    let p = P { a: 300, b: 1 };
    print_int(p.a as i64);
    println("");
    return 0;
}
```

```
fitbad.lap:4:20: error: field 'a' of P: expected u8, found integer literal 300; u8 holds 0 to 255: write a value in that range, or '300 as u8' for its low 8 bits (44)
      4 |     let p = P { a: 300, b: 1 };
        |                    ^
1 error, compilation failed
```

Fix: a value that fits, or the conversion on purpose, `a: 300 as u8`, which prints `44` (run in QEMU). An element is `element 1: expected u8, found integer literal 300; u8 holds 0 to 255: write a value in that range, or '300 as u8' for its low 8 bits (44)` (the range and the two fixes since 0.45.40). The bytes of a string are taken as they are, also into an `[i8; N]`. One program of this repository put an `i64` into a `[u8; 2]` literal, `tests/lang/arr_lit_narrow.lap` (`[x, x + 1]`); its source now says `[x as u8, (x + 1) as u8]`, with the same output. Test: `tests/errors/memfix_literal_fit.lap`.

### A shift count is 0 to 63 (0.45.39)

The shift instruction takes only the low 6 bits of its count (5 in `bits 16`/`bits 32`), while a constant folded a count of 64 or more to 0: `let a: i64 = 1 << 64;` was 1 at run time and `const C = 1 << 64;` was 0, with no message (finding 139). A constant count outside 0..63 (0..31 in `bits 16`/`bits 32`) is an error now, also a `const` or a constant expression; a count that is not a constant is taken modulo 64 (or 32), as the instruction does, and a constant expression folds the same way. `shiftbad.lap`, with `let big: i64 = 1 << 64;`:

```
shiftbad.lap:2:25: error: shift count 64 is outside 0..63: the shift instruction takes only the low 6 bits of its count, so it would shift by 0; write a count from 0 to 63
      2 |     let big: i64 = 1 << 64;
        |                         ^
1 error, compilation failed
```

Fix: a count from 0 to 63 (`1 << 63`). No program of this repository changes. Test: `tests/errors/memfix_shift_count.lap`.

### Probes again: pointers as the type of the place in `bits 32` (0.45.39)

The `bits 32` probes of 0.45.37 (`gen32.sh`: 18 places, each stored with an immediate and with a variable and read back, before the switch to long mode) again with `*u8` and `*u32` as the type of the place: 110 probes in QEMU, at `-O0`, `-O2` and with `--checked`. With 0.45.38 and with 0.45.39 all of them write their 8 bytes (the address and four zero bytes) and read it back; the 10 reads through the first parameter after a store are the error of 0.45.38, and pass with the fix its message gives.

### Messages (0.45.39)

- `register 'rax' is not available in bits 16; write 'ax'` (`'eax'` in `bits 32`; in 64-bit code `register 'esi' is not available in bits 64; write 'rsi'`, and `bx`/`bp` say `rbx is the scratch and rbp the frame of 64-bit code; use rsi, rdi or rdx`), also for `jmp`.
- `an 8-byte store is not available in bits 16: a register holds 4 bytes here; store through a *u32 (the low half at the address, the high half 4 bytes after), or store it in a 64-bit function`, and the same for a read.
- `an indirect call is not available in bits 16; call the function by its name, or make the call from a 64-bit function`.
- `rep_stosq() is not available in bits 16: it moves 8-byte units; use rep_stosd() with twice the count`.
- New: the ones above for the accumulator, struct and array literals, shift counts, 2^63 and a `u64` literal. Six `.err` files change their message line: `call_indirect`, `jmp_reg_bits`, `reg_bits`, `reg_legacy`, `rep_bits`, `store_wide`.

Not done in 0.45.39: a naked parameter wider than its register (above). An ordered comparison of two pointers is still signed (an address of 2^63 or more, in a higher-half kernel, compares below a low one; finding 141). The three frame refusals of 0.45.31 that are safe, two pointers on the way for R3, the order of the assignments of a returned local, and the timings of `-O2` (finding 40), which need Linux. (The pointer comparison is closed in 0.45.40, below.)

### An ordered comparison with a pointer is unsigned (0.45.40)

`p < q` of two pointers used the signed jumps (`jl`, `jge`, `setl`), so an address of 2^63 or more, the upper half where a kernel lives, compared below a low one, with no message (finding 141; in `bits 32`, an address of 2^31 or more). Measured with 0.45.39 in QEMU: 7 of 8 forms in 64-bit code and 4 of 5 in `bits 32` gave 0 where 1 was meant. Since 0.45.40 `<`, `<=`, `>` and `>=` with a pointer operand use `jb`/`ja` (`setb`, ...), at every level. No program of this repository compares pointers that way, so none changes. `ptrok.lap`:

```copihue
fn below(p: *u8, q: *u8) -> i64 {
    if (p < q) { return 1; }
    return 0;
}

fn main() -> i64 {
    let low: *u8 = 0x1000 as *u8;
    let high: *u8 = 0xFFFF800000000000 as *u8;
    print_int(below(low, high));
    println("");
    return 0;
}
```

It prints `1` (the same function runs in QEMU; 0.45.39 gave 0). A pointer compared with an integer that can be negative is the error of the next section. Test: `tests/memfix/kernel_ptr_order.lap` (QEMU, 64 bits and `bits 32`: `MEMOK`; 0.45.39 `FAIL01`).

### An operation on a literal of 2^63 or more is a `u64` operation (0.45.40)

The probes of 64-bit widths again, now with a `u64` of 2^63 or more (all bits set) in `>>`, `/`, `%`, the power-of-two rewrite of `-O2`, the ordered comparisons, `/=` and `%=`, as an index and as a shift count, in the 79 places of `wp64/places.txt` plus a local and a global, and 27 more forms: 1283 probes in QEMU, at `-O0`, `-O2`, with and without `--checked`. With 0.45.39 every form on a place was right. Wrong in silence were two literals where one is 2^63 or more, which the folding and the code took as its negative `i64`: `0xFFFFFFFFFFFFFFFF / 3` was 0, and `1 < 0xFFFFFFFFFFFFFFFF` was false; `0xFFFFFFFFFFFFFFFF >> 60` and `% 10` were `expected u64, found integer literal -1`, and so was such a literal as an element of a global `[u64; N]`. Since 0.45.40 a literal that only a `u64` holds makes the operation a `u64` one, between two literals, in a `const` (also one written `-1 as u64`) and in the initializer of a global; arithmetic on it that stays 2^63 or more is again such a literal. `u64ops.lap`:

```copihue
const ALL = 0xFFFFFFFFFFFFFFFF;

fn main() -> i64 {
    let third: u64 = ALL / 3;
    print_int((third >> 56) as i64);
    println("");
    if (1 < 0xFFFFFFFFFFFFFFFF) { print_int(1); } else { print_int(0); }
    println("");
    return 0;
}
```

It prints `85` and `1`, each on its line (0.45.39: `0` and `0`; the same expressions run in QEMU). No program of this repository changes. `>>=` is not an operator (see Messages). Test: `tests/lang/u64_literal_ops.lap`.

### A `u64` or a pointer with a signed value under `/`, `%` or `<` is an error (0.45.40)

With a `u64` or a pointer operand (in `bits 16`/`bits 32`, a `u32`), `/`, `%` and the ordered comparisons are unsigned, and the instruction reads a negative value as 2^64 more: with `x = 0xFFFFFFFFFFFFFFF0` and `k = -3`, `x < k` was true, `x / k` was 0 and `x / -2` was 0, with no message (C does the same). There is no instruction for the mixed pair, so it is an error that says which conversion to write. `mixbad.lap`:

```copihue
fn main() -> i64 {
    let x: u64 = 0xFFFFFFFFFFFFFFF0;
    let k: i64 = -3;
    if (x < k) { print_int(1); } else { print_int(0); }
    println("");
    return 0;
}
```

```
mixbad.lap:4:11: error: 'x < k' mixes u64 and i64: the comparison is unsigned and would read a negative k as k + 2^64; write 'x < (k as u64)' if k is never negative, or '(x as i64) < k' if x is below 2^63
      4 |     if (x < k) { print_int(1); } else { print_int(0); }
        |           ^
1 error, compilation failed
```

Fix: the conversion meant. `if ((x as i64) < k)` compares -16 with -3 and prints `1`. A negative literal says `'x / -2' mixes u64 and a negative literal: the division is unsigned and would read -2 as -2 + 2^64; write 'x / (-2 as u64)' for those bits, or '(x as i64) / -2' if x is below 2^63`. The same holds between two literals, in a `const` and in the initializer of a global. `>>` is not affected (it depends on its left operand only), and a `u32` with an `i64` in 64-bit code is still a signed comparison (the `u32` is zero-extended). No program of this repository mixes them. Test: `tests/errors/memfix_mixed_sign.lap`.

### A read of the accumulator after a new value of the same turn of a loop (0.45.40)

In a naked function the first read of the accumulator in a loop was taken for a read that the next turn makes again, even when an earlier write of the same turn gave it its value; when the end of the loop overwrote it, that was an error (a refusal too many, not a wrong value). Since 0.45.40 a read after a new value of the same turn (`rax = 5`, a call's result, both arms of an `if`) reads that value. `accloop.lap`:

```copihue
naked fn sum3(n) {
    rsi = 0;
    rdx = 3;
    while (rdx != 0) {
        rax = 5;
        rsi = rax + rsi;
        rdx = rdx - 1;
    }
    rax = rsi;
    return rax;
}

fn main() -> i64 {
    print_int(sum3(0));
    println("");
    return 0;
}
```

It prints `15` (the function runs in QEMU; 0.45.39 refused the read of `rax` on line 6). A `pop(rax)`, an `asm` and a write to `al` give the accumulator a value that may be one from before, so a read after them in such a loop is still the error of 0.45.39, `'rax' is the accumulator, which line 13 overwrites before the loop comes back to this read; write rax after that line, or push(rax) before that line and pop(rax) after it`. Tests: `tests/memfix/kernel_acc_loop_ok.lap` (QEMU, 64 bits and `bits 32`), `tests/errors/memfix_acc_loop.lap`.

### Messages (0.45.40)

- A literal or a constant that does not fit: `expected u8, found integer literal 300; u8 holds 0 to 255: write a value in that range, or '300 as u8' for its low 8 bits (44)` (before, it stopped at `300`). In a field, an element, an argument and a global as well.
- A wider integer: `widebad.lap` (`let wide = 300; let z: u8 = wide;`) gives `widebad.lap:3:17: error: expected u8, found i64; write 'wide as u8' for its low 8 bits` (before, it stopped at `i64`).
- `push`/`pop` of a register of another mode: `register 'rax' cannot be pushed in bits 16; write 'ax'` (before, it stopped at the mode).
- `x >>= 1` (and `<<=`, `&=`, `|=`, `^=`, which are not operators): `opassign.lap:3:7: error: '>>=' is not an operator: the compound assignments are +=, -=, *=, /= and %=; write 'x = x >> 1'` (before, `expected an expression, found '='`, at the `=`).
- New: the error of a `u64` or a pointer with a signed value, above. Nine `.err` files change their message lines: `ginit_range`, `literal_range`, `memfix_lit_arith_over`, `memfix_literal_fit`, `memfix_literal_u64`, `memfix_store_width`, `narrow_assign`, `store_range`, `push_bits`.

Not done in 0.45.40: a naked parameter wider than its register (above, a design decision). The three frame refusals of 0.45.31 that are safe, two pointers on the way for R3, the order of the assignments of a returned local, and the timings of `-O2` (finding 40), which need Linux.

### `-x` and `~x` of a `u64` are a `u64` (0.45.41)

`-x` and `~x` of a `u64` were typed as an `i64`, so a shift, a division, a remainder or an ordered comparison of the result was the signed one: with `x = 0x8000000000000000`, `(-x) >> 60` was -8 and `(-x) / 2` negative; with `z = 0`, `(~z) >> 60` was -1 (finding 147). The same with `-(0x8000000000000000)` (a literal of 2^63 or more in parentheses) and in a `const` (`~(0 as u64)`, `-(0x8000000000000000)`). Measured with 0.45.40 in QEMU: 9 of 33 and 12 of 14 probes wrong, with no message. Since 0.45.41 the result has the operand's type, as `0 - x` does: the negation wraps and the operation after it is unsigned. `-0x8000000000000000` without parentheses is still the smallest `i64`, as `-9223372036854775808` is. `negok.lap`:

```copihue
fn main() -> i64 {
    let x: u64 = 0x8000000000000000;
    let z: u64 = 0;
    print_int(((-x) >> 60) as i64);
    println("");
    print_int(((~z) >> 60) as i64);
    println("");
    return 0;
}
```

It prints `8` and `15`, each on its line (0.45.40: `-8` and `-1`; the same expressions run in QEMU). What can break: `-x` of a `u64` with a signed value that can be negative under `/`, `%` or `<` is now the error of 0.45.40 for a `u64`. `negbad.lap`:

```copihue
fn main() -> i64 {
    let x: u64 = 1;
    let k: i64 = -3;
    if (-x < k) { print_int(1); } else { print_int(0); }
    println("");
    return 0;
}
```

```
negbad.lap:4:12: error: '-x < k' mixes u64 and i64: the comparison is unsigned and would read a negative k as k + 2^64; write '-x < (k as u64)' if k is never negative, or '(-x as i64) < k' if -x is below 2^63
      4 |     if (-x < k) { print_int(1); } else { print_int(0); }
        |            ^
1 error, compilation failed
```

0.45.40 compiled it as a signed comparison (-1 < -3) and printed `0`. Fix: the conversion meant; `if (-(x as i64) < k)` compares -1 with -3 and prints `0`, and `-x < (k as u64)` compares 2^64 - 1 with 2^64 - 3 and prints `0` too. No program of this repository changes. Tests: `tests/lang/u64_unary.lap`, `tests/memfix/kernel_u64_unary.lap` (QEMU; 0.45.40 does not compile it).

### `>>` of a pointer is unsigned; in `bits 16`/`bits 32` also `/` and `%` (0.45.41)

The probes of `bits 32` with a `u32` of 2^31 or more in `/`, `%`, `>>` and the comparisons (55 forms in QEMU: global, local, parameter, field, element, `*p`, compound assignments, loops, calls), and of `bits 16` (16 forms, with pointers whose bit 15 is set), are right with 0.45.40 and with 0.45.41. Wrong in silence were the forms with a pointer: in `bits 32`, `hp >> 28` of `0x90001004` was `sar` and `hp / 16`, `hp % 4096` were `idiv`; in 64-bit code `p >> 60` of an upper-half address was `sar` (-1, not 15) (finding 148). Since 0.45.41 `>>` is `shr` when its left operand is a pointer, a `u64` or (in `bits 16`/`bits 32`) a `u32`, and `/` and `%` in `bits 16`/`bits 32` decide as in 64-bit code (`div` with a pointer or a `u32`). `ptrshift.lap`:

```copihue
fn main() -> i64 {
    let p: *u8 = 0xFFFF800000001004 as *u8;
    print_int((p >> 60) as i64);
    println("");
    return 0;
}
```

It prints `15` (in QEMU; 0.45.40 gave `-1`). A pointer with a signed value that can be negative under `/` or `%` is the error of 0.45.40. `ptrdivbad.lap`:

```copihue
fn main() -> i64 {
    let p: *u8 = 0x90001004 as *u8;
    let k: i64 = 4096;
    print_int((p % k) as i64);
    println("");
    return 0;
}
```

```
ptrdivbad.lap:4:18: error: 'p % k' mixes *u8 and i64: the remainder is unsigned and would read a negative k as k + 2^64; write 'p % (k as *u8)' if k is never negative, or '(p as i64) % k' if p is below 2^63
      4 |     print_int((p % k) as i64);
        |                  ^
1 error, compilation failed
```

Fix: `p % (k as u64)` (or `(k as *u8)`, as the message says) prints `4`. No program of this repository changes. Test: `tests/memfix/kernel_ptr_shift.lap` (QEMU, 64 bits and `bits 32`; 0.45.40 `FAIL01`).

### `div_raw` and `rem_raw` divide as `/` and `%` (0.45.41)

REFERENCE says that `div_raw(a, b)` and `rem_raw(a, b)` use the division of `/` and `%`, but they were `idiv` in 64-bit code whatever the types, and their result an `i64`: `div_raw(x, 16)` of `x = 0xF000000000000007` was a negative number, and in `bits 32` the quotient of a `u32` of 2^31 or more compared as negative (finding 149). Since 0.45.41 they use `div` with a `u64` or a pointer (a `u32` in `bits 16`/`bits 32`), their result has the type `/` gives, and a signed value that can be negative with an unsigned one is the error of `/`. `rawok.lap`:

```copihue
fn main() -> i64 {
    let x: u64 = 0xF000000000000007;
    print_int((div_raw(x, 16) >> 56) as i64);
    println("");
    print_int(rem_raw(x, 16) as i64);
    println("");
    return 0;
}
```

It prints `15` and `7`, each on its line (in QEMU; 0.45.40 gave `-1` and `-9`). `rawbad.lap`, with `let k: i64 = -3;` and `print_int(div_raw(x, k) as i64);` on line 4, gives:

```
rawbad.lap:4:15: error: 'div_raw(x, k)' mixes u64 and i64: the division is unsigned and would read a negative k as k + 2^64; write 'div_raw(x, k as u64)' if k is never negative, or 'div_raw(x as i64, k)' if x is below 2^63
      4 |     print_int(div_raw(x, k) as i64);
        |               ^
1 error, compilation failed
```

Fix: the conversion meant. No program of this repository changes. Tests: `tests/memfix/kernel_raw_div.lap` (QEMU), `tests/errors/memfix_raw_div_sign.lap`, `tests/lang/u64_o2_shapes.lap`.

### Hosted `-O2` keeps a `u64` and a pointer unsigned (0.45.41)

The rewrites of hosted `-O2` were audited for a `u64` or a pointer compared or divided with signed instructions. Two did it in silence (findings 150 and 151). The early return of `if (a < b) { return a; }` as the first statement compares in the function's entry, before the parameters are in the symbol table, so their type was not seen and two `u64` or two pointers were `jl`/`jg` (also `higher` of `tests/memfix/kernel_ptr_order.lap`, which QEMU runs with `--flat`, where that form does not exist). The sum of a `while (i < N)` loop was folded with `i64` values, so `i = 0xFFFFFFFFFFFFFFFE` was -2 and the loop ran 5 times instead of none; the insertion and the linked walk took `j >= 0` of a `u64` as their stop at -1. Since 0.45.41 those rewrites are not used when the comparison is unsigned. `o2ok.lap`:

```copihue
fn early(a: u64, b: u64) -> u64 {
    if (a < b) {
        return a;
    }
    return b + 1;
}

fn steps() -> u64 {
    let s: u64 = 0;
    let i: u64 = 0xFFFFFFFFFFFFFFFE;
    while (i < 3) {
        s = s + 1;
        i = i + 1;
    }
    return s;
}

fn main() -> i64 {
    print_int(early(0x8000000000000000, 5) as i64);
    println("");
    print_int(steps() as i64);
    println("");
    return 0;
}
```

It prints `6` and `0`, each on its line, at `-O0` and `-O2` (the functions run in QEMU; with 0.45.40 the `-O2` assembly has `jl .Lbase_early` and `mov r12, 5`, so it would print `-9223372036854775808` and `5`). There is no error here: it is a fix of the code. It changes the `-O2` assembly of one program of this repository, `tests/memfix/kernel_ptr_order.lap` (`higher` loses its early branch with `jg`), with the same result. Test: `tests/lang/u64_o2_shapes.lap` (the suite runs it at `-O0` and `-O2` and compares).

### `-p[1]` is `-(p[1])` (0.45.41)

`-`, `!` and `~` took only the name after them, and an index, a field or a method call applied to the result: `-p[1]` was `(-p)[1]` and `-q.f` was `(-q).f`, refused with `cannot index this expression: the expression has type i64, not a pointer` (finding 152). Since 0.45.41 they apply to the whole postfix expression, as `&` and `*` do. `negidx.lap`:

```copihue
struct P {
    a: i64,
    f: i64,
}

fn main() -> i64 {
    let arr: [i64; 3] = [1, 2, 7];
    let p: *i64 = &arr[0];
    let s: P = P { a: 4, f: 5 };
    let q: *P = &s;
    print_int(-p[1]);
    println("");
    print_int(-q.f);
    println("");
    return 0;
}
```

It prints `-2` and `-5`, each on its line (in QEMU; 0.45.40 refused both lines). A field that does not exist is now named against its struct: `-s.g` with `s: P` gives `negstruct.lap:8:18: error: struct 'P' has no field 'g'` (0.45.40: `'s' is a struct P, not a number; write a field (s.a), &s for its address, or compare field by field`, about `-s`); fix: a field of `P`. No program of this repository had the form (it was always an error). Test: `tests/lang/unary_postfix.lap`.

### Messages (0.45.41)

- The text of an expression in a message writes a call with its arguments: `dropcall.lap` (`bump(&x) == 1;` on line 8) gives `dropcall.lap:8:5: error: the value of 'bump(&x) == 1' is computed and dropped; store it or test it, or write 'let _ = bump(&x) == 1;' to drop it on purpose` (before, `bump(...)`, which cannot be copied); `let _ = bump(&x) == 1;` then prints `1`. A cast to a pointer is written with its type (`&n as *volatile i64`, before `&n as i64`). A place named in a message still writes `f(...)`. Nine `.err` files change those lines: `memfix_dropped_value`, `memfix_frame_call`, `memfix_frame_field_part`, `memfix_frame_generic`, `memfix_frame_int_part`, `memfix_frame_method`, `memfix_frame_offset_any`, `memfix_frame_read`, `memfix_frame_struct_param`.
- New: the error of `div_raw` and `rem_raw` with a signed value, above.

Not done in 0.45.41: a naked parameter wider than its register (a design decision, finding 127). The three frame refusals of 0.45.31 that are safe, two pointers on the way for R3, the order of the assignments of a returned local, and the timings of `-O2` (finding 40), which need Linux.

### An integer computed from a pointer is a `u64` (0.45.42)

A pointer is unsigned in `>>`, `/`, `%` and the ordered comparisons, but an integer operation on one that does not give a pointer (`|`, `&`, `^`, `*`, `/`, `%`, `<<`, `>>` with a number, a number minus a pointer, and unary `-` and `~`) gave an `i64`, so what came next was signed: with `p = 0xF000000000000010`, `(p | 1) >> 60` was -1, `(p & k) > 5` false (also with `k` a `u64`), and `(-low) >> 60` of `low = 0x1000` was -1 (finding 154; in QEMU 0.45.41 gave 10 of 21 forms wrong in 64-bit code, 4 of 7 in `bits 32` and 3 of 5 in `bits 16`). Since 0.45.42 such a result is the address's bits as a `u64` (in `bits 16`/`bits 32`, the 32-bit register, unsigned). `p + k`, `p - k` and `k + p` are still a pointer, `p - q` of two pointers an `i64`, and `!p` 0 or 1. `ptrbits.lap`:

```copihue
fn main() -> i64 {
    let p: *u8 = 0xF000000000000010 as *u8;
    let low: *u8 = 0x1000 as *u8;
    print_int(((p | 1) >> 60) as i64);
    println("");
    print_int(((-low) >> 60) as i64);
    println("");
    return 0;
}
```

It prints `15` and `15`, each on its line (in QEMU, running the hosted assembly at `-O0` and `-O2`; 0.45.41 gave `-1` and `-1`). Such a value with a signed one that can be negative under `/`, `%` or `<`/`>` is the error of a `u64` with a signed value. `negptrbad.lap` (0.45.41 compiled it as a signed comparison):

```copihue
fn main() -> i64 {
    let low: *u8 = 0x1000 as *u8;
    let k: i64 = -3;
    if (-low < k) { print_int(1); } else { print_int(0); }
    println("");
    return 0;
}
```

```
negptrbad.lap:4:14: error: '-low < k' mixes u64 and i64: the comparison is unsigned and would read a negative k as k + 2^64; write '-low < (k as u64)' if k is never negative, or '(-low as i64) < k' if -low is below 2^63
      4 |     if (-low < k) { print_int(1); } else { print_int(0); }
        |              ^
1 error, compilation failed
```

Fix: the reading meant; `if ((-low as i64) < k) { ... }` prints `1`. No program of this repository changes. Tests: `tests/lang/ptr_unsigned_ops.lap`, `tests/memfix/kernel_ptr_ops.lap` (QEMU, 64 bits and `bits 32`; 0.45.41 `FAIL01`).

### A constant reads a cast to a pointer as unsigned (0.45.42)

A constant and the initializer of a global took a cast to a pointer of 2^63 or more as its negative `i64`, while the same expression in a function is unsigned: `(0xF000000000000000 as *u8) >> 56` was -16 in a `const` and 240 in a function, and `/`, `%` and `>` differed the same way (finding 153). Since 0.45.42 the constant evaluator reads a cast to a pointer, and an address plus or minus a number, as unsigned, as the code does; the difference of two addresses is still an `i64`. `constptr.lap`:

```copihue
const TOP = (0xF000000000000000 as *u8) >> 56;

fn main() -> i64 {
    print_int(TOP);
    println("");
    return 0;
}
```

It prints `240` (0.45.41: `-16`). A negative value with it under `/`, `%` or `<`/`>` is the error of a `u64` with a negative literal. `constbad.lap` (0.45.41 compiled it as a signed division):

```copihue
const HALF = (0xF000000000000000 as *u8) / -2;

fn main() -> i64 {
    print_int(HALF >> 56);
    println("");
    return 0;
}
```

```
constbad.lap:1:42: error: '(0xF000000000000000 as *u8) / -2' mixes u64 and a negative literal: the division is unsigned and would read -2 as -2 + 2^64; write '(0xF000000000000000 as *u8) / (-2 as u64)' for those bits
      1 | const HALF = (0xF000000000000000 as *u8) / -2;
        |                                          ^
1 error, compilation failed
```

Fix: the divisor meant; with `const HALF = (0xF000000000000000 as *u8) / 2;` the program prints `120`. Tests: the same two. (The message is that of 0.45.43: 0.45.42 wrote the cast without parentheses and also offered `as i64`, see Messages (0.45.43).)

### `bits 16`/`bits 32`: a `u64` is unsigned, and `x as i64` of an unsigned value is an error (0.45.42)

In `bits 16`/`bits 32` a `u64` is the 32-bit register (a `u64` in memory cannot be read there), but a comparison or a division of one used the signed instructions: a `u64` parameter given `0x90000000` was below 5, and `a / 3` was negative; also `gu as u64` of a `u32` and the value of a call that returns a `u64` (finding 155; in QEMU 0.45.41 gave 10 of 14 forms wrong). Since 0.45.42 it is unsigned, as a `u32` is. An `i64` there is the same register with the signed instructions (finding 127), so `x as i64` of a `u32`, a `u64` or a pointer of 2^31 or more was a negative number: `(gu as i64) < 5` was true for `gu = 0x90000000`, with no message (finding 156). That is now an error. `casti64.lap`, a kernel fragment:

```copihue
let gu: u32 = 0x90000000;
let o: u32;

bits 32 naked fn below5() {
    if ((gu as i64) < 5) { o = 1; } else { o = 0; }
}

fn _start() {
    below5();
}
```

```
casti64.lap:5:16: error: 'gu as i64' in bits 32: an i64 here is the 32-bit register, which the signed instructions read as negative from 2^31 on; write 'gu as u64' for the value of gu, or 'gu as i32' if it is below 2^31
      5 |     if ((gu as i64) < 5) { o = 1; } else { o = 0; }
        |                ^
1 error, compilation failed
```

Fix: `if ((gu as u64) < 5) { ... }` stores `0` in `o` (in QEMU; 0.45.41 stored `1` for `gu as i64` and for `gu as u64`). A literal (`0x90000000 as i64`) and a signed value are not refused. No program of this repository has the form. Tests: `tests/memfix/kernel_u64_bits32.lap` (QEMU; 0.45.41 `FAIL01`), `tests/errors/memfix_cast_i64_bits32.lap`.

### Hosted `-O2` with values of 2^63 or more (0.45.42)

The probes of hosted `-O2` were repeated with values of 2^63 or more, and this time run: a harness puts the hosted assembly (`-S`, without `--flat`) after a long-mode entry and boots it in QEMU. The forms of the 0.45.41 audit, 30 forms of branch conditions, register locals, strength reduction and power-of-two division, and the 1283 probes of the 64-bit widths (1049 that compile, at `-O0` and `-O2`) give the expected values with 0.45.42. With 0.45.41 the only wrong ones were those of the integer computed from a pointer, above; the same harness shows the findings 149, 150 and 151 with 0.45.40.

### Messages (0.45.42)

- An error about a binary operation points at its operator: `mixbad.lap:4:11` under the `<` of `if (x < k)` (before, `4:13`, under `k`). The column was that of the last token of the right operand, so `return &t - (gk + small());` pointed at the `)`. Only the column and the caret change, in 21 `.err` files: `generic_op`, `memfix_arr_init_value`, `memfix_field_index`, `memfix_frame_arith`, `memfix_frame_generic`, `memfix_frame_indirect`, `memfix_frame_offset`, `memfix_frame_offset_any`, `memfix_global_index`, `memfix_lit_arith_over`, `memfix_local_index`, `memfix_local_read`, `memfix_mixed_sign`, `memfix_ret_struct_op`, `memfix_struct_eq`, `memfix_width_cmp_fit`, `memfix_width_cmp_i8`, `memfix_width_cmp_nested`, `memfix_width_cmp_u8`, `str_while`, `width_cmp_folded`.
- A place named in a message writes a call with its arguments, as the text of an expression does since 0.45.41: `write 'let _ = look(5);'` (before, `look(...)`), `cannot store idb(s).p in the global 'gp'`, `let t: P = mk(3);`. 18 `.err` files change those lines: `diag_order`, `diag_order_flat`, `memfix_dropped_value`, `memfix_enum_dead_store`, `memfix_enum_discard`, `memfix_enum_kept_index`, `memfix_enum_outside`, `memfix_enum_part_store`, `memfix_enum_unread`, `memfix_enum_via_copy`, `memfix_enum_via_pointer`, `memfix_frame_call_part`, `memfix_frame_int_part`, `memfix_frame_struct_param`, `memfix_let_struct_type`, `memfix_result_discard`, `memfix_struct_eq`, `memfix_struct_indirect_arg`.
- New: the error of `x as i64` in `bits 16`/`bits 32`, above.

Not done in 0.45.42: a naked parameter wider than its register (a design decision, finding 127), the three frame refusals of 0.45.31 that are safe, two pointers on the way for R3, the order of the assignments of a returned local, and the timings of `-O2` (finding 40), which need Linux.

### `bits 16`/`bits 32`: a literal of 2^31 or more with a signed value is an error (0.45.43)

In `bits 16`/`bits 32` a signed value (`i64`, `i32`) is the 32-bit register with the signed instructions, and those read a literal of 2^31 to 2^32 - 1 as that number minus 2^32. A signed comparison, `/`, `%`, `div_raw`, `rem_raw` or `>>` of a value with such a literal used the negative number, with no message: with `t = 5`, `t < 0x90000000` was false, and `0x90000000 / t`, `0x90000000 % t` and `0x90000000 >> t` gave other numbers (finding 159; in QEMU 0.45.42 gave 11 of 17 forms wrong in `bits 32` and 5 of 6 in `bits 16`). It is now an error that writes the unsigned form. `widelit.lap`, a kernel fragment:

```copihue
let o: u32;

bits 32 naked fn below(a: i64) {
    let t: i64 = a;
    if (t < 0x90000000) { o = 1; } else { o = 0; }
}

fn _start() {
    below(5);
}
```

```
widelit.lap:5:11: error: 't < 2415919104' in bits 32: the comparison is signed, and the 32-bit register reads 2415919104 as -1879048192; write '(t as u32) < 2415919104' if t is never negative
      5 |     if (t < 0x90000000) { o = 1; } else { o = 0; }
        |           ^
1 error, compilation failed
```

That is the text of 0.45.43 and 0.45.44; since 0.45.45 the message writes the literal as the source did: `'t < 0x90000000' in bits 32: the comparison is signed, and the 32-bit register reads 0x90000000 as -1879048192; write '(t as u32) < 0x90000000' if t is never negative`. Fix: `if ((t as u32) < 0x90000000) { ... }` stores `1` in `o` (in QEMU; 0.45.42 stored `0` for the form above). For `>>` the message writes `(0x90000000 as u32) >> t`, which shifts in zeros. Not refused: two literals (they fold at 64 bits, `0x90000000 / 3`), an unsigned operand (`u < 0x90000000` with `u: u32` is already unsigned), and `==`, `+`, `|`, which keep the same bits. No program of this repository has the form. Test: `tests/errors/memfix_wide_literal_bits32.lap`.

### `bits 16`/`bits 32`: an `i64` local does not take a literal of 2^31 or more (0.45.43)

For the same reason `let x: i64 = 0x90000000;` (or `let y = 0xC0000000;`, or `x = 0x80000000;`) left `x` negative: `x < 5` was true and `x >> 28` was -7 (finding 160). It is an error now. `widelet.lap`:

```copihue
let o: u32;

bits 32 naked fn top() {
    let x: i64 = 0x90000000;
    o = (x >> 28) as u32;
}

fn _start() {
    top();
}
```

```
widelet.lap:4:18: error: 'x' is an i64, and in bits 32 an i64 is the 32-bit register, which the signed instructions read from -2147483648 to 2147483647: 2415919104 would be -1879048192; declare x u32 for 2415919104, or write '2415919104 as i32' for -1879048192
      4 |     let x: i64 = 0x90000000;
        |                  ^
1 error, compilation failed
```

Since 0.45.45 the message writes `0x90000000 would be -1879048192; declare x u32 for 0x90000000, or write '0x90000000 as i32' for -1879048192`. Fix: `let x: u32 = 0x90000000;` stores `9` in `o` (in QEMU; 0.45.42 stored `4294967289`, the low 32 bits of -7). `0x90000000 as i32` is the negative number on purpose. An argument and a value returned are not refused: they are the call's register as finding 127 leaves it (an MSR number for `wrmsr`, `0xC0000080`, is such a literal). Test: the same file.

### Hosted `-O2` measured again: `i64`, `u32`, `u64`, pointers and `u64` loops (0.45.43)

The harness of 0.45.42 (the hosted assembly after a long-mode entry, booted in QEMU) ran a generated grid: each operator (`+ - * / % & | ^ >> <<`, the six comparisons, the compound assignments, a `while` on a comparison) with each constant and with a second parameter, on a parameter of each type, called with values at the edges (2^31, 2^32 - 1, 2^63, 2^64 - 1, negatives). 3192 `i64`, 2492 `u32`, 1902 `u64` and 872 pointer probes compile; each gives the same value at `-O0` and `-O2`, and the 4706 `i64` and `u32` probes whose value the shell's 64-bit arithmetic gives match it. The earlier specs (34 `i64`, 34 `u32`, 18 pointer and 17 loop forms) and 12 more loops whose `u64` index or limit crosses 2^63 (`try_linear_sum`, an insertion sort of `u64` elements, a counter stepping down across 2^63, a `for` with a `u64` index) give the expected values too. All of that is the same with 0.45.42: no new wrong value.

### A naked parameter wider than its register, counted (0.45.43)

Unchanged, as finding 127 leaves it: in `bits 32` an `i64` parameter given a `u32` of 2^31 or more reads it with its sign (`lt5(gu)` with `gu = 0x90000000` says it is below 5), and in `bits 16` a `u32`, `i32`, `u64` or `i64` parameter arrives as `ax` (in QEMU, 5 of 5 forms each, with 0.45.42 and with 0.45.43). 12 programs of this repository read a naked parameter wider than its register or pass a `u32` where `div_raw`/`rem_raw` take an `i64` (and 4 in `tests/errors`); none of them changes.

### Messages (0.45.43)

- A cast that is an operand is in parentheses, in the expression quoted and in each form the message offers: `'(p as u64) / k' ... write '(p as u64) / (k as u64)' if k is never negative, or '((p as u64) as i64) / k' if p as u64 is below 2^63` (before, `'p as u64 / k'`, and `'-p as u64 < k'` for `-(p as u64) < k`, which reads as `(-p) as u64`). Since 0.45.45 the condition at the end is in parentheses too: `if (p as u64) is below 2^63`.
- The error of a mixed sign offers `as i64` on the unsigned side only when that side may be below 2^63 (2^31 for a `u32` in `bits 16`/`bits 32`): a cast of a literal of 2^63 or more is not. `castdiv.lap`:

```copihue
fn main() -> i64 {
    let k: i64 = -2;
    let r = (0xF000000000000000 as *u8) / k;
    print_int((r >> 60) as i64);
    println("");
    return 0;
}
```

```
castdiv.lap:3:41: error: '(0xF000000000000000 as *u8) / k' mixes *u8 and i64: the division is unsigned and would read a negative k as k + 2^64; write '(0xF000000000000000 as *u8) / (k as *u8)' if k is never negative
      3 |     let r = (0xF000000000000000 as *u8) / k;
        |                                         ^
1 error, compilation failed
```

  0.45.42 also offered `'(0xF000000000000000 as *u8 as i64) / k'`, which divides a negative number. Fix: with `k = 2` and `/ (k as *u8)` the program prints:

```
7
```

- An error about a number that `-O1` and `-O2` folded points at its operator, as at `-O0`: `let x: u8 = 200 + (50 + 50);` gives `folded.lap:2:21` under the first `+` at every level (0.45.42 at `-O2`: `2:31`, under the `)`).
- No `.err` file of 0.45.42 changes. New: the errors of the two sections above. Tests: `tests/errors/sign_cast_text.lap`, `tests/errors/fold_position.lap`.

Not done in 0.45.43: a naked parameter wider than its register (a design decision, finding 127), the three frame refusals of 0.45.31 that are safe, two pointers on the way for R3, the order of the assignments of a returned local, and the timings of `-O2` (finding 40), which need Linux.

### The accumulator after a builtin in a naked function (0.45.44)

Since 0.45.39 (0.45.40 in loops) a naked function that reads the accumulator by name after code that overwrote it is an error. Every builtin that was not a quiet instruction (`cli()`, `hlt()`) counted as overwriting it, also those whose instruction writes its result there or does not touch it at all, so six reads of the boot sector and the second stage of LapageriaOS, which 0.45.34 compiled, were refused from 0.45.40 to 0.45.42: `al` after `lodsb()`, `eax` after `int(0x15)` (E820 answers `'SMAP'` in `eax`) and `eax` after `popfd()`. A refusal too many, not a wrong value. `lodsfix.lap`:

```copihue
data msg { db 65, 66, 0; }

bits 16 naked fn f() {
    si = msg;
    while (1) {
        lodsb();
        if (al == 0) { break; }
    }
}

bits 16 naked fn _start() { f(); }
```

`copihue --boot -S lodsfix.lap` gave `lodsfix.lap:7:13: error: 'al' is part of ax, the accumulator, which line 6 overwrites before this read; write al after that line, or push(ax) before that line and pop(ax) after it`; since 0.45.44 it compiles. Each builtin is now followed as the instruction it emits, once its arguments are in place:

- It writes its result in the accumulator, a new value of the program: `lodsb()` (`al`; `ax`, `eax` and `rax` keep the bits above it), `inb()`, `inw()`, `inl()` (they zero `eax` first), `int(n)` (it returns there, like `syscall()` and `asm("int n")`), `cpuid()`, `cpuid_edx()`, `rdtsc()`, `rdmsr()`, `read_cr0()` to `read_cr4()`, `read_rflags()`, `irq_save()`, `rdrand()`, `rdseed()`, `int_carry()` and `save_context()`.
- It does not write the accumulator, which keeps what the program put there: `pushfd()`, `popfd()` (the flags and the stack only), `stosb()`, `stosd()` and the eight `rep_*()` (they read `al` or `eax`), `outb()`, `outw()`, `outl()`, `lgdt()`, `lidt()`, `invlpg()`, `ltr()`, `wrmsr()`, `write_cr0()`, `write_cr3()`, `write_cr4()`, `set_syscall_stack()`, `irq_restore()`, `swapgs()`, `iretq()`, `sysretq()`, `retfq()`, `ljmp()`, and `fence()` and `cpu_pause()` as a statement; `cli()`, `sti()`, `hlt()`, `pause()`, `cld()`, `std()`, `stc()`, `clc()` and `ud2()` already did.
- It overwrites it: `sizeof()`, `offsetof()`, `label_addr()`, `section_start()`, `section_end()`, `bss_start()`, `bss_end()`, `div_raw()`, `rem_raw()` and the atomics (a value the compiler computes there, like a literal), `far_jump()` (`lea rax`), `restore_context()` (`mov rax`), and `fence()` or `cpu_pause()` as a value (`xor eax, eax`).

The code of an argument is still followed as it runs, and an argument that is not the accumulator itself goes through it: `lodsb(); outb(0x3F8, al);` is still an error (`outb` puts the port in `eax` before the value, so `al` would be the low byte of `0x3F8`), and so is `lgdt(0x500)` of an address that is not a data label, which computes it in `eax`. Write `dx = 0x3F8; asm("out dx, al");`. `wrmsr(msr, v)` in `bits 16`/`bits 32` pops `v` back into `eax` after the number of the MSR, so the accumulator keeps the value (before, the number counted as overwriting it). An `asm` whose instruction writes its result in the accumulator (`lodsb`, `lodsw`, `lodsd`, `lodsq`, `in`, `rdtsc`, `rdtscp`, `rdmsr`, `rdpmc`, `cpuid`, `xgetbv`, `int`, `syscall`) gives it a new value too, so `asm("lodsb")` in a loop whose end is an `int(0x10)` reads the byte of that turn (0.45.42: `which line 8 overwrites before the loop comes back to this read`); an `asm` that also pops or exchanges is still a value that may be one from before. A write of `ah` no longer makes a read of `al` valid: `ah = c` is `mov eax, [c]` and `mov ah, al`, so after it `al` is `c` (0.45.42 accepted `lodsb(); ah = c; if (al == 0)`, which compared `c`). No program of this repository changes or stops compiling. Tests: `tests/boot/acc_bios.lap` (QEMU: E820, the CPUID check of EFLAGS with `popfd()`, `lodsb()` and `asm("lodsb")` in loops; COM1 says `COPIHUE`), `tests/memfix/kernel_acc_builtins_ok.lap` (QEMU, 21 checks in 64 bits and `bits 32`), `tests/freestanding/acc_builtins_ok.lap` (the cases of LapageriaOS), `tests/errors/memfix_acc_builtins.lap` (10 reads that are still errors).

### Messages (0.45.44)

- A read of `eax` in `bits 16` after code that overwrote it says to push and copy `eax`, which holds all of it: `write eax after that line, or push(eax) before that line and pop(eax) after it`, and on its own line `copy it before this line: esi = eax;` (before, `push(ax)`/`pop(ax)` and `si = ax`, which keep only its low half). `ax`, `al` and `ah` in `bits 16` still say `push(ax)` and `si = ax`, `bits 32` says `eax` and `esi`, 64-bit code `rax` and `rsi`. No `.err` file of 0.45.42 changes: none had that form.

Not done in 0.45.44: a write narrower than a value that was overwritten (`al = 5` or `pop(ax)` after it) still makes a read of the wider name (`eax`) valid, as since 0.45.39; and the findings left open by 0.45.42.

### Every operator against the right value, in `bits 16`, `bits 32` and 64-bit code (0.45.45)

A harness outside the repository (shell and C) generates each operator (`+ - * / % & | ^ >> <<`, the six comparisons, the compound assignments, a `while` on a comparison) with constants at the edges (2^31 - 1, 2^31, 2^32 - 1, 2^32, 2^63, 2^64 - 1, and negatives down to -2^32), on the left and on the right, and with a second input, on an `i32`, `u32`, `i64`, `u64` or `*u8` that is a parameter, a copy of one, or a global read into a local; computes the right value with exact arithmetic (in `bits 16`/`bits 32` each type is the 32-bit register, `i32` and `i64` signed, the others unsigned; `==` and `!=` compare the bits); and runs it in QEMU from its own boot sector: `bits 16` (real mode) and `bits 32` at `-O0` and `-O2`, 64-bit `--flat` at `-O0` and `-O2` and `--freestanding -O2`. With 0.45.44, of 47160 forms 32257 compile, and 728318 runs give 5854 wrong values: 5800 in `bits 16`/`bits 32`, all with a literal no 32-bit register holds (finding 167, below), and 54 in 64-bit code at `-O2`, all `% 0x100000000` (finding 171, below). With 0.45.45, 29589 forms compile and 691554 runs give no wrong value; the 2668 forms 0.45.44 took and 0.45.45 refuses all have such a literal, and the 64-bit forms are the same. A parameter of `bits 16` wider than `ax` (finding 127) is not in the grid: it is a design decision, and it does not change.

### `bits 16`/`bits 32`: a literal no 32-bit register holds (0.45.45)

A constant there is the 32-bit register, which holds -2^31 to 2^32 - 1; a literal of 2^32 or more was already `constant 0x100000000 does not fit in 32 bits`. Two literals were not: the negation of one of 2^31 + 1 to 2^32 - 1 (`-0x90000000` is `mov eax, 0x90000000` and `neg eax`, +0x70000000), and one written as 2^63 or more, whose `i64` value fits (`0xFFFFFFFFFFFFFFFF` is -1, `0xFFFFFFFF80000000` is -2^31). With `t = 5`, `t < -0x90000000` was true; with `v: u32 = 0xFFFFFFFF`, `v < 0xFFFFFFFFFFFFFFFF` was false and `0xFFFFFFFFFFFFFFFF >> b` gave `0x7FFFFFFF` (finding 167). Both are that error now. `widneg.lap`:

```copihue
let o: u32;

bits 32 naked fn below(a: i64) {
    let t: i64 = a;
    if (t < -0x90000000) { o = 1; } else { o = 0; }
}

fn _start() {
    below(5);
}
```

```
widneg.lap:5:13: error: constant -0x90000000 does not fit in 32 bits (bits 32)
      5 |     if (t < -0x90000000) { o = 1; } else { o = 0; }
        |             ^
1 error, compilation failed
```

0.45.44 compiled it and stored `1` in `o` (in QEMU, at `-O0` and `-O2`). A value from -2^31 (`-0x80000000`) to 2^32 - 1 is what the register holds. The same error is given once: the check of a mixed sign says nothing more of such a literal. No program of this repository changes. Test: `tests/errors/memfix_wide_negative_bits32.lap`.

### `bits 16`/`bits 32`: the value of `cpuid()`, `inl()`, `rdmsr()` and `read_cr0()` is a `u32` (0.45.45)

These builtins leave a 32-bit register that the instruction writes whole: `cpuid()` (`eax`), `cpuid_edx()` (`edx`), `inl()` (`in eax, dx`), `rdmsr()` (`eax`, the low half) and `read_cr0()` to `read_cr4()` (`mov eax, crN`). They were `i64` (`cpuid` had no type and was read as one), so in `bits 16`/`bits 32` a comparison, `/`, `%` or `>>` of one was signed: in QEMU, where `cpuid(0x80000000)` is `0x8000000A` and `inl(0xCFC)` of an absent PCI device is `0xFFFFFFFF`, `cpuid(0x80000000) > 5` was false, `cpuid(0x80000000) >> 28` was `0xFFFFFFF8` and `inl(0xCFC) >> 16` was `0xFFFFFFFF`, at `-O0` and `-O2`, and with a literal of 2^31 or more it was the error of finding 159 (finding 168). They are a `u32` there now, so all of that is unsigned. The second stage of LapageriaOS has this line in `bits 16`; `cpuidcmp.lap`:

```copihue
let o: u32;

bits 16 naked fn ext() {
    if (cpuid(0x80000000) < 0x80000001) { o = 0; } else { o = 1; }
}

fn _start() {
    ext();
}
```

0.45.44 gave `cpuidcmp.lap:4:27: error: 'cpuid(2147483648) < 2147483649' in bits 16: the comparison is signed, and the 32-bit register reads 2147483649 as -2147483647; write '(cpuid(2147483648) as u32) < 2147483649' if cpuid(2147483648) is never negative`; 0.45.45 compiles it, and the comparison is `jb`, which is what the line means: it stores `1` in `o` (in QEMU, at `-O0` and `-O2`; `tests/boot/builtin_u32.lap` has the line and says `COPIHUE`). With 0.45.44 the form its message writes, `(cpuid(0x80000000) as u32) < 0x80000001`, already gave `1`. `inb()` and `inw()` (8 and 16 bits, zero-extended) and 64-bit code do not change. A comparison of one of them with an `i64` value is now the error of a mixed sign. Programs that change: the `-S` of `tests/freestanding/edx_keep.lap`, where `rdmsr(0xC0000080) / 2` is `div` instead of `idiv`. Tests: `tests/boot/builtin_u32.lap`, `tests/memfix/kernel_builtin_u32_bits32.lap` (11 checks in `bits 32`).

### `bits 16`/`bits 32`: an `i64` does not take a `u32` (0.45.45)

`x as i64` of a `u32` or a `u64` is an error there since 0.45.42 (finding 156): an `i64` is the 32-bit register with the signed instructions, negative from 2^31 on. The same value given to an `i64` without the cast was not: with `gu: u32 = 0x90000000`, `let x: i64 = gu;` made `x < 5` true, and `let x = cpuid(0x80000000);` (a `let` without a type is an `i64`) made `x > 5` false (finding 169; in QEMU, 4 of 4 forms wrong in each mode). It is an error now, for a `let` with or without a type and for an assignment. `letu32.lap`:

```copihue
let o: u32;
let gu: u32 = 0x90000000;

bits 32 naked fn small() {
    let x: i64 = gu;
    if (x < 5) { o = 1; } else { o = 0; }
}

fn _start() {
    small();
}
```

```
letu32.lap:5:18: error: 'x' is an i64, and in bits 32 an i64 is the 32-bit register, which the signed instructions read as negative from 2^31 on: 'gu' is a u32; declare x u32, or write 'gu as i32' if it is below 2^31
      5 |     let x: i64 = gu;
        |                  ^
1 error, compilation failed
```

0.45.44 stored `1` in `o`. Fix: `let x: u32 = gu;`, which stores `0` (in QEMU, at `-O0` and `-O2`). One program of this repository stopped compiling, `tests/freestanding/edx_keep.lap` (`let q = u / 2;` with `u: u32`, a value it never reads); it now declares `q: u32`, with the same assembly. Test: `tests/errors/memfix_unsigned_i64_bits32.lap`.

### A write narrower than an overwritten accumulator (0.45.45)

Since 0.45.39 `al = 5` or `pop(ax)` after code that overwrote the accumulator of a naked function made a read of `eax` (and `al = 5` one of `ax`) valid, though the bits above are those the overwriting code left (open in 0.45.44). In QEMU, in `bits 16` and `bits 32` at `-O0` and `-O2`, `accnarrow.lap` returned `5`, not `0x12340005`:

```copihue
let z: u32 = 2;

bits 32 naked fn low() -> i64 {
    eax = 0x12340000;
    ecx = z + 1;
    al = 5;
    return eax;
}

fn _start() {
    low();
}
```

```
accnarrow.lap:7:12: error: 'eax' is the accumulator, which line 5 overwrites before this read, and what is written after that line is only part of it; write eax after that line, or push(eax) before that line and pop(eax) after it
      7 |     return eax;
        |            ^
1 error, compilation failed
```

The compiler counts the bytes written again after the accumulator was overwritten, on every path: `ax` is back once `al` and `ah` are both written (`ah = 0; al = 5;` then a read of `ax` still compiles), `eax` once it is written whole. Fix: `ecx = z + 1; eax = 0x12340000; al = 5;`, which returns `0x12340005` (in QEMU, at `-O0` and `-O2`). One `.err` changes: in `tests/errors/memfix_acc_loop.lap` the read of `rax` after `al = 5` in the first turn of a loop is now refused there, naming the comparison that overwrote it, and not only when the loop comes back. No program of this repository changes. Test: `tests/errors/memfix_acc_narrow.lap`.

### `-O2`: a remainder by 2^32 or more (0.45.45)

`-O2` writes `a % 2^k` as an `and` with the mask `2^k - 1`. From 2^32 on that mask is no immediate of `and`, which takes a sign-extended 32-bit one: `and rax, 4294967295` is `and rax, -1`, so `a % 0x100000000` was `a`, and a mask of 2^33 - 1 or more was cut (finding 171; hosted, `--flat` and `--freestanding`; `-O0` divides and was right). `modwide.lap` (`fn low32(a: i64) -> i64 { return a % 0x100000000; }` and `print_int(low32(0x7FFFFFFFFFFFFFFF));`) prints `4294967295`; 0.45.44 at `-O2` gave `9223372036854775807` (in QEMU, the same function in a flat kernel: `tests/memfix/kernel_mod_pow2_wide.lap` says `MEMOK`, and `FAIL01` with 0.45.44 at `-O2`). The mask goes through `rbx` now. No program of this repository changes its `-S`.

### Messages (0.45.45)

- The errors of findings 159 and 160 write the literal as the source wrote it: `'t < 0x90000000' in bits 32: ... reads 0x90000000 as -1879048192; write '(t as u32) < 0x90000000'` (before, `2415919104`), and so does the error of an `i64` that takes a `u32` (`'cpuid(0x80000000)' is a u32`). Other messages keep their decimal text.
- The condition of the second form of a mixed sign puts a cast or an operation in parentheses, as the forms do: `castcond.lap:4:24: error: '(p as u64) / k' mixes u64 and i64: the division is unsigned and would read a negative k as k + 2^64; write '(p as u64) / (k as u64)' if k is never negative, or '((p as u64) as i64) / k' if (p as u64) is below 2^63` (before, `if p as u64 is below 2^63`, which reads as `p as (u64 is below 2^63)`); the same where a message names such an operand outside a form.
- `.err` files that change: `memfix_wide_literal_bits32` (the literal in hex), `sign_cast_text` (the parentheses) and `memfix_acc_loop` (above).

Not done in 0.45.45: a naked parameter wider than its register (finding 127, a design decision); `rdmsr()` in 64-bit code is still an `i64` of the 64 bits of the MSR (signed from 2^63; a `u64` since 0.45.46); and the findings left open by 0.45.42.

### Hosted programs run, and the grid at `-O0`, `-O1`, `-O2` (0.45.46)

macOS does not run the ELF files of Linux, so until 0.45.45 the hosted programs of the suite were only compiled here. A loader outside the repository (a multiboot kernel for QEMU, in nasm) takes the ELF as a module, goes to long mode, loads its `PT_LOAD` segments where they say, and answers its `syscall`s (`write` to the serial port, `exit`, `read`, anonymous `mmap`, `brk`). The programs of section 1 of `tests/run_tests.sh` run that way at `-O0`, `-O1` and `-O2` and are compared with their golden files; what differs is the machine (programs that fork, open files, use sockets, read the TSC or time a benchmark), not the compiler. The finding of 0.45.45 at `-O2` (`a % 0x100000000`) now has a hosted program, `tests/lang/mod_pow2_wide.lap`, which prints `ok` for its 13 checks at every level (with 0.45.44 the built-in assembler does not take `-O2`, and its `-S` assembled by nasm gives `FAIL` in 11).

The grid of 0.45.45 (each operator with constants at the edges, on `i32`, `u32`, `i64`, `u64`) now also runs as hosted programs, against the right value, not `-O0` against `-O2`; it has nested forms (two operators, a cast between them, a comparison of an operation) and forms of two literals (`a op (L1 op L2)`, `t op= L1 op L2`, `if (a < L1 op L2)`, counts of two literals), and runs at `-O1` too, which folds otherwise. With 0.45.45, in 2409903 runs (hosted, `bits 32` and `bits 16`), 10668 values were wrong, all of two literals in `bits 16`/`bits 32` (finding 174, below); none in hosted 64-bit code. With 0.45.46, none.

### `bits 16`/`bits 32`: an operation of literals is the number of its value (0.45.46)

An operation of literals is the literal of its value at 64 bits, at every level (0.45.16), but in `bits 16`/`bits 32` its code was not: `-O0` computed it in the 32-bit register with the signed instructions, and `-O1`/`-O2` folded only `+ - * / %` of two numbers. `0xFFFFFFFF / 2` was `idiv` of -1 by 2, 0, at `-O0`; `0x80000000 >> 1` was `sar`, `0xC0000000`, at every level (finding 174). `litops.lap`:

```copihue
let o: u32;
let gt: i32 = 7;

bits 32 naked fn f() {
    let t: i32 = gt;
    o = (t - (0x80000000 >> 1)) as u32;
}

fn _start() {
    f();
}
```

0.45.45 stored `0x40000007` in `o` at `-O0` and `-O2`; 0.45.46 stores `0xC0000007`, `7 - 0x40000000` (in QEMU). The code of such an operation is `mov eax, value`. A value no 32-bit register holds is the error of such a constant at every level (0.45.45 compiled `litwide.lap` at `-O0`, as `t < 0`, and refused it at `-O2` as `constant 0x100000000 ...`):

```copihue
let o: u32;

bits 32 naked fn g(a: i64) {
    let t: i64 = a;
    if (t < 0xFFFFFFFF + 1) { o = 1; } else { o = 0; }
}

fn _start() {
    g(5);
}
```

```
litwide.lap:5:24: error: constant 0xFFFFFFFF + 1 = 0x100000000 does not fit in 32 bits (bits 32)
      5 |     if (t < 0xFFFFFFFF + 1) { o = 1; } else { o = 0; }
        |                        ^
1 error, compilation failed
```

and `t > -0x7FFFFFFF - 2`, which 0.45.45 took at every level (as `t > 0x7FFFFFFF`), gives `constant -0x7FFFFFFF - 2 = -0x80000001 does not fit in 32 bits (bits 32)`. Fix: a constant from -2^31 to 2^32 - 1. No program of this repository changes its `-S`; in LapageriaOS, `stage2.lap` writes `1 << 29` as one `mov`. Tests: `tests/memfix/kernel_lit_ops_bits32.lap`, `tests/errors/memfix_lit_ops_bits32.lap`.

### 64-bit code: `rdmsr()` is a `u64` (0.45.46)

An MSR is 64 bits of unsigned data, but `rdmsr()` was an `i64` in 64-bit code, so with bit 63 set a comparison, `/`, `%` or `>>` of it was signed (finding 176; open since 0.45.45). In QEMU, with `IA32_KERNEL_GS_BASE` written with `0xFFFF800000001234`, `rdmsr(0xC0000102) > 5` was false and `rdmsr(0xC0000102) >> 60` was -1; it is `ja` and `shr` now (true, and 15). `let efer = rdmsr(0xC0000080);` is still an `i64`, and `|`, `&` and `==` do not depend on the sign, so no program of this repository or of LapageriaOS changes. `rdtsc()` was already a `u64`. Test: `tests/memfix/kernel_msr_bit63.lap`.

### Messages (0.45.46)

- The error of a constant that does not fit in 32 bits writes it as the source did: `constant 4294967296 does not fit in 32 bits (bits 32)` for a decimal literal (before, `0x100000000`), `-2147483649` (before, `-0x80000001`), a `const` as its definition, and an operation of literals as written with its value (`constant 0xFFFFFFFF + 1 = 0x100000000 ...`), the same at `-O0` and `-O2`.
- A literal written in hex is in hex in every message that quotes an expression, not only in those of 0.45.43's errors: `'(0x90000000 as u32) / k' mixes u32 and i32`, `'y < -0x10' mixes u64 and a negative literal`, `'rdmsr(0xC0000080) < k'`; and the range error of a literal writes it so: `found integer literal 0x12C; ... or '0x12C as u8' for its low 8 bits (44)` (before, `300`).
- `.err` files that change: `memfix_lit_ops_bits32` (new in this version, then with the operation), `memfix_wide_negative_bits32` (`-2147483649`) and `sign_cast_text` (`0x90000000`). Test: `tests/errors/lit_source_text.lap`.

Not done in 0.45.46: a naked parameter wider than its register (finding 127, a design decision); the counter of `rdtsc()` with bit 63 set, which QEMU's TCG cannot produce; and the findings left open by 0.45.42.

### More than 64 source files (0.45.47)

Up to 0.45.46 the compiler held 64 source files: LapageriaOS reached it in `kernel.lap` when the imports of COW-01 made 65 files, `kernel.lap:74:8: error: too many source files (maximum 64)` (finding 177). The 65th module was `too many modules`, and the 65th file on the command line `too many input files (maximum 64)`. Now the tables of files, modules, the import stack and the inputs grow with the program; when memory runs out the compiler stops with `copihue: error: out of memory`. Measured: generated trees of 70, 300 and 600 files (half imported by `main.lap`, half a chain of imports, a `pub const` and a function in each) build at `-O0`, `-O1` and `-O2` and print the right sums (run in QEMU); a chain of 20000 imports builds (22 s, 870 MB) and gives the right value. LapageriaOS (`fs04`, `cow01`, `http02-main44`) builds to the same bytes as with 0.45.46 (but for the one instruction of `read_cr3()`, below), and with three more imports (65 and 66 files) it builds; 0.45.46 stops at the 65th.

The link names `mod__item` had a limit too: after 1024 of them an item of a module was linked by its bare name, so a valid program was `link symbol 'g1050' is already used by function 'g1050'` or `module 'a' has no item '50'`, and a name was cut at 191 bytes, so two long names that differ after that were one symbol (finding 178). Both are gone. The built-in assembler takes symbols of up to 95 bytes; a longer one builds with `nasm` and `ld` and the usual warning. Test: `tests/manyfiles/run.sh`.

### 64-bit code: `read_cr0()` to `read_cr4()` are `u64` (0.45.47)

A control register is 64 bits of unsigned data, as an MSR is: CR2 holds the address of the last page fault, and an upper-half address has bit 63 set. `read_crN()` was an `i64`, so in QEMU, with `0xFFFF800000001234` in CR2, `read_cr2() > 5` was false and `read_cr2() >> 12` and `read_cr2() / 4096` were negative, at every level (finding 179). They are `u64` now (in `bits 16`/`bits 32` still `u32`). `let addr = read_cr2();` is still an `i64`. CR0, CR3, CR4, `read_rflags()` (already `u64`), `inl()` and `rdmsr()` divided by powers of two at `-O2` were measured right and do not change. No program of this repository changes; in LapageriaOS, `(read_cr3() >> 12) << 12` is `shr` instead of `sar`, the same value. Test: `tests/memfix/kernel_cr_bit63.lap`.

### The grid with pointers, `u8`, `i16`, three operators and a call; `--pic`, `--checked` and 64-bit freestanding code (0.45.47)

The grid of 0.45.46 (each operator with constants at the edges, run in QEMU against the right value) now also covers `u8` and `i16` in hosted code, an input read through a pointer at every use (`(*pa) + L`), forms of three operators (`((a op1 L1) op2 L2) op3 L3`, `(a op1 L1) op2 (a op3 L3)`, `if (((a op1 L1) op2 L2) < L3)`), a call in the middle (`return id_u8(a + L1) * L2;` from a function `-> i64`: the 8-, 16- or 32-bit value returned, extended by its sign, as an operand of a 64-bit operation), `--checked` (hosted, `bits 32`, `bits 16`), `--pic` and 64-bit freestanding code (a `--flat` payload in long mode that QEMU puts in memory; with `--pic` it is built at 0x400000 and loaded at 0x600000), at `-O0`, `-O1` and `-O2`. With 0.45.46: 32195527 runs in 1026 cells, no value wrong, no ambiguous form accepted, and the same forms accepted at the three levels; with 0.45.47, the whole `-O1` level again (11452789 runs): the same. `--pic` is an error in `bits 16`/`bits 32` by design (there is no RIP-relative addressing there).

### Messages (0.45.47)

- A `const` is named with its value, and the fix casts the name: `let e: u8 = K;` with `const K = 300;` is `expected u8, found constant K = 300; u8 holds 0 to 255: write a value in that range, or 'K as u8' for its low 8 bits (44)` (before, `found integer literal 300 ... or '300 as u8'`); in `bits 32`, `constant KW = 0x100000000 does not fit in 32 bits (bits 32)` (before, the value alone).
- A shift count is as written: `shift count 0x40 is outside 0..63` (before, `64`), `shift count SH = 0x40`, `shift count 16 + 48 = 64`, at the start of the count at `-O0` and `-O2`.
- The range error of the initializer of a global is on its operator at `-O0`, as at `-O2` and as in a local (before, `-O0` put it on the first literal).
- `.err` files that change: `ginit_range`, `lit_source_text`, `memfix_shift_count`, `memfix_wide_negative_bits32`. Test: `tests/errors/const_name_text.lap` (finding 180).

Not done in 0.45.47: a naked parameter wider than its register (finding 127, a design decision); the counter of `rdtsc()` with bit 63 set; the built-in assembler's 95-byte symbols; and the findings left open by 0.45.42.

### Names of any length (0.45.48)

A name longer than 95 bytes lost its end in two places, without a word (finding 181). The operand of a global was built in a buffer of 96 to 160 bytes: with a global `X` of 95 bytes and others named `X` plus a suffix, a store into `Xv`, a field of `Xst` or an element of `Xarr` went into `X` (in QEMU, 0.45.47 printed `50 100 50 60` for `1 70 50 60`), in 64-bit code and in `bits 32`. The built-in assembler kept 95 bytes of a symbol: a call of a function of 100 bytes whose first 95 bytes are the name of another function called that other one; with 128 bytes or more the program fell back to `nasm` and `ld`. A function's label was cut at 255 bytes, and the name with which a `for` skips the check of an array at 160. Now names are whole everywhere, and the built-in assembler takes symbols, labels and lines of any length (the names of 203 bytes of 0.45.47 build with `--native`, and the `-c` object is the one nasm makes of the same assembly). No program of this repository changes its assembly in any of five modes. Tests: `tests/lang/long_names.lap`, `tests/memfix/kernel_long_names.lap`, `tests/manyfiles/run.sh`.

### The grid with pointers in `bits 32`/`bits 16` kernels, `u16`, `i8`, and `--checked` out of range (0.45.48)

The grid of 0.45.47 now also covers an input read through a pointer in `bits 32` and `bits 16` kernels, `u16` and `i8` (hosted and 64-bit freestanding, with `--checked` and `--pic`), the call in the middle in `bits 16` (no parameters there, finding 127: the call reads a global the body writes first), and casts to `u16`/`i8` in the forms of the older types. With 0.45.47: 8465921 runs in 388 cells, no value wrong but for one cause (finding 183, open): in `bits 16`, when a kernel at 0x8000 is larger than 32 KB, the globals its code names lie above 0xFFFF, and a 16-bit displacement cuts their address (1875 runs, all in the largest cell; the same cell with smaller kernels gives none).

`--checked` with indexes out of range, in QEMU: a 64-bit kernel with a handler for vector 6 that looks at the bytes at the saved `rip`; ten containers (a local, global or field array, a slice, an array of structs, a store, `a[i] = a[i] + 1`, `&a[i]`, the array field of an element), elements `u8` to `i64`, lengths 1 to 256, index types `i8` to `u64` with values at the edges (-2^63, -1, N - 1, N, 2^32, 2^32 + N - 1, 2^64 - N, ...), at `-O0`, `-O1` and `-O2`: 68400 probes, each out of range a `ud2` and each in range going on; hosted, the trap's text and `exit=1`. None fails with 0.45.47.

### Messages (0.45.48)

- An operation of constants in the range error is written as the source has it, a `const` by its name, with its value, the same in a global and in a local (before, `found constant value 300` in a global and `found integer literal 300` in a local for `200 + 100`, and only `301` for `K + 1`): `expected u8, found constant value 200 + 100 = 300; u8 holds 0 to 255: write a value in that range, or '(200 + 100) as u8' for its low 8 bits (44)`, `found constant value K + 1 = 301 ... or '(K + 1) as u8'`, `found constant value -K = -300`.
- In `bits 32`, `constant KW + KW = 0x100000000 does not fit in 32 bits (bits 32)` (before, `0x80000000 + 0x80000000`).
- `.err` files that change: `const_name_text`, `fold_position`, `ginit_range`, `memfix_lit_arith_over`. Test: `tests/errors/const_op_text.lap` (finding 182).

Not done in 0.45.48: a `bits 16` global above 0xFFFF (finding 183); a naked parameter wider than its register (finding 127, a design decision); the counter of `rdtsc()` with bit 63 set; and the findings left open by 0.45.42.

### `bits 16` code that names a label above 0xFFFF is an error (0.45.49)

A 16-bit address keeps the low 16 bits of a label, and `nasm -f bin` wrote a label above 0xFFFF into one without a word (finding 183): in a `bits 16` image of more than 32 KB at 0x8000, `G = 7` stored at the low 16 bits of `G`'s address while a read of `G` through a pointer (a 32-bit address) went to `G`; in QEMU, 0.45.48 read 0 for 7. Now the compiler notes each label its `bits 16` code names in a 16-bit address or immediate, reads the map of the image nasm built, and a label above 0xFFFF is `bits 16 code addresses 'G' at 0x10128, above 0xFFFF; a 16-bit address keeps its low 16 bits (0x0128), another place. Keep what bits 16 code names below 0x10000: ...` at the statement, with no image (also with `--sizes`, `--elf`, `--axe2`). `asm("...")` text is not checked; jumps and calls are relative. The cell of the grid that had 1875 wrong values now has none (its large kernels are refused). LapageriaOS's `stage2.lap` (`--flat 0x8200`) builds to the same bytes. Test: `tests/flat/refuse/bits16_high.lap`.

### Types of any length (0.45.49)

The checker kept the spelling of a type in 160 bytes (finding 184). With a struct whose name is 200 bytes and another named by its first 158, `let p = &s;` took the second one's layout: `p.b` was read and stored at its offset (in QEMU, `0 20` for `20 77`), without a word. A generic nested 24 deep, whose instance name is 172 bytes, was `has type untyped`. Now the spelling of a type is kept whole (interned), with no limit; no program of this repository changes its assembly in five modes. Tests: `tests/memfix/kernel_type_names.lap` (0.45.48: `FAIL1`), `tests/lang/generic_deep.lap`.

### The grid: casts to `u16`/`i8` through a pointer, and `--checked` in the 64-bit kernel (0.45.49)

132 more cells, measured against the right value in QEMU: the casts to `u16`/`i8` of the forms of the older types (`i32`, `u32`, `i64`, `u64`, `u8`, `i16`) and the forms of three operators, the input read through a pointer, at `-O0` and `-O2`, hosted and in the 64-bit kernel; and `u16`/`i8` with `--checked` in the 64-bit kernel (parameter, global and pointer, five families). 5428164 runs, 0 wrong, with 0.45.48 and with 0.45.49.

### Messages (0.45.49)

- A cast of a constant in the range error of a global is written as the source has it: `expected u8, found constant value (200 + 100) as u16 = 300; u8 holds 0 to 255: write a value in that range, or '(200 + 100) as u16 as u8' for its low 8 bits (44)`, `found constant value K as u16 = 300 ... or 'K as u16 as u8'` (before, `found constant value 300 ... or '300 as u8'`). The fix of a wider integer in a local names a `const` (`write 'K as u16 as u8'`; before, `'200 as u16 as u8'`).
- In `bits 16`/`bits 32` a constant no 32-bit register holds is one error, `constant KW + KW = 0x100000000 does not fit in 32 bits (bits 32)`, also in a `let`, a store or a `return` of a narrower type (before, the range error came first at the same column, and its fix, `(KW + KW) as u32`, gave this error again).
- No `.err` file changes. Tests: `tests/errors/const_cast_text.lap`, `tests/errors/reg32_one_error.lap` (finding 185).

The time of a large `--flat` image is nasm's (LapageriaOS's kernel, 896000 bytes: 1 s in the compiler, 62 to 66 s in nasm): nasm makes 1 + 208 + 2 passes over the 295784 lines (about 0.3 s each), shrinking jumps; the same text as `-f elf64` takes the same 208 passes, and its `.text` is as long as the image's. The built-in assembler already sizes jumps as nasm does and encodes 99.93% of the kernel's instructions; what it lacks for a flat image (15 system-instruction shapes, `bits`/`default`/`org`, the flat layout) is planned, not done.

Not done in 0.45.49: a naked parameter wider than its register (finding 127, a design decision); the counter of `rdtsc()` with bit 63 set; flat images from the built-in assembler; and the findings left open by 0.45.42.

### `--flat` images from the built-in assembler (0.45.50)

A plain `--flat` image of 64-bit code is assembled by the compiler itself (`compiler/native/asm.c`, the assembler of `--native`), to the bytes `nasm -f bin` writes: LapageriaOS's kernel (896000 bytes) builds in 1.4 s instead of 65 s, the same bytes in every copy at `-O0` and `-O2`. The encoder took the system instructions a kernel uses (`in`/`out`, `lgdt`, `lidt`, `ltr`, `invlpg`, `wrmsr`, `rdmsr`, `iretq`, `retfq`, `o64 sysret`, `mov` to and from `cr0`..`cr8` and the segment registers), and the assembler `bits 64`, `org`, `default abs`/`rel` and `section ... align=N`. Anything else (`bits 16`/`32`, a section at an address, `--boot`, `--elf`, `--sizes`, `--axe2`, `--pe-efi`, an address that does not fit its field) goes to nasm with no message, as before; `-v` says which one assembled the image, and `--nasm` always takes nasm. Tests: `tests/x64/run_flat.sh`.

### Long types and deep generics (0.45.50)

`**T` and `[*T; N]` of a struct whose name is 255 bytes or longer no longer take the layout of the struct named by its first 254 bytes (finding 186; it was silent). A generic nests up to 64 levels of type arguments and pointers (before, 33 levels were "untyped"), and a deeper one is an error that says so (finding 187). In the text of `asm("...")` in `bits 16`, a label above 0xFFFF in a 16-bit operand is a warning (the image is built). A global initialized with a cast to a wider integer type is the error of a local (`let G: u8 = 5 as u16;`: `expected u8, found u16; write '5 as u16 as u8' for its low 8 bits`; finding 188). Tests: `tests/memfix/kernel_type_names.lap`, `tests/lang/generic_nest64.lap`, `tests/errors/generic_nest65.lap`, `tests/flat/warn/bits16_asm_high.lap`, `tests/errors/global_cast_wider.lap`.

Not done in 0.45.50: a naked parameter wider than its register (finding 127, a design decision); the counter of `rdtsc()` with bit 63 set; a cast inside an operation in a global (`(5 as u16) + 1`); flat images of `bits 16`/`32` code and with sections at an address (still nasm); and the findings left open by 0.45.42.

### The initializer of a global has the type of a local's (0.45.51)

A global's initializer is checked as the same `let` in a function is: an operation on a wider integer is that type, as the cast alone already was, so `let G: u8 = (5 as u16) + 1;` is `expected u8, found u16; write '((5 as u16) + 1) as u8' for its low 8 bits` (before, it compiled), and so are a shift, a mask and `sizeof(S)` (an `i64`) into a `u32`. A value that does not fit keeps its range error. Each error of an element of a global array says `element N:`, as in a local array (finding 188). Tests: `tests/errors/global_expr_wider.lap`.

### More generic copies (0.45.51)

A program makes up to 4096 copies of each kind of generic (struct, enum, function); before it was 64, so a type nested 64 deep (64 struct copies) left no room for a single other copy. The limit is a guard for a generic that would not end (`f<T>` calling `f<*T>` and `f<Box<T>>`), and its error says so: `too many monomorphized copies: this would be function copy 4097, past the limit of 4096 (...)` (finding 189). The error of a type nested more than 128 levels deep shows the start of the name and its length, not hundreds of bytes (finding 187). Tests: `tests/lang/generic_many.lap`, `tests/errors/generic_endless.lap`, `tests/errors/generic_chain17.lap`.

### `--sizes`, `--elf`, `--axe1` and `--axe2` from the built-in assembler (0.45.51)

Those images read the map `nasm -f bin` writes (the origin, the sections and the labels). The built-in assembler writes the same map, measured against nasm's: `.text` always, `.data` and `.bss` when the text declares them, and the labels of each section in the order they are defined. So an image of 64-bit code with `--sizes`, `--elf`, `--axe1` or `--axe2` no longer runs nasm: the same bytes and the same `--sizes` output in every program of the suite and in the 582 user programs of LapageriaOS's copies that it takes. `--pe-efi`, `bits 16`/`32`, sections at an address and `$` in `asm("...")` still go to nasm, with no message; `-v` says which one assembled the image. Tests: `tests/x64/run_flat.sh`.

Not done in 0.45.51: a naked parameter wider than its register (finding 127, a design decision); the counter of `rdtsc()` with bit 63 set; flat images of `bits 16`/`32` code, `--boot`, `--pe-efi` and sections at an address (still nasm; measured, nasm takes 10 to 30 ms on each); and the findings left open by 0.45.42.

### The map of `--flat` without a limit, and `--elf` with an empty section (0.45.52)

`--sizes`, `--elf`, `--axe1`, `--axe2` and `--pe-efi` read the map of the image (nasm's, or the built-in assembler's). It held 64 sections and 2048 labels of 127 bytes, so a function of some 1000 `if`s, or the kernel of LapageriaOS (some 12000 labels) with `--sizes` or `--elf`, was `flat map has too many symbols`, and a longer label went into the ELF's `.strtab` as its first 127 bytes (finding 191). Now the map grows with the image: the kernel with `--elf` builds in 2 s from the built-in assembler (115 s with nasm), the same bytes. An `--elf` of a program without data whose text is not a multiple of 4 bytes was `section '.data' does not fit the flat image` (nasm puts the empty `.data` after the text's alignment, past the end of the image; 71 programs of the tests in the two `--elf` modes of `tests/x64/run_flat.sh`); only a section with bytes must be inside the image now (finding 190), and every ELF that was written before is the same bytes.

### Traits and impls without a limit; one error after the limit on generic copies (0.45.52)

A program has any number of traits, methods in a trait and impls. Before, 32 traits, 8 methods and 128 entries of impls, where an impl and each of its methods took one: 64 impls of one method, and each one past them was another `too many impls` (finding 192). `tests/lang/trait_many.lap` (200 impls, 40 traits, a trait of 12 methods) prints `39800`, `820` and `186`. After `too many monomorphized copies` nothing else is printed: the errors that followed were about the copy that was not made, one per use (4097 for `tests/errors/generic_struct_endless.lap`).

### `$` in the built-in assembler (0.45.52)

`$` in an instruction of an `asm("...")` is the address where it starts, as in nasm, and no longer sends the image to nasm: `lea rax, [rel $]` (LapageriaOS's `pag2.lap`) gives the address the code runs at. Every user program of LapageriaOS (591) is now assembled by the compiler itself, the same bytes as with `--nasm`. `$$` and `$` in a data line still go to nasm.

Not done in 0.45.52: a naked parameter wider than its register (finding 127, a design decision); flat images of `bits 16`/`32` code, `--boot`, `--pe-efi` and sections at an address (still nasm; no 64-bit image of the tests needs `.rodata`); the counter of `rdtsc()` with bit 63 set was measured and left as it is (its code is that of any `u64`); and the findings left open by 0.45.42.

### Blocks nested without a limit (0.45.53)

A function held 64 blocks open at once. The 65th did not open, and leaving it closed the one around it: its names and those of the blocks around it were gone. A local over a global of the same name then read the global, without an error (`let x = 5;`, 64 nested `if`s, `return x` gave the global's 1000), and without a global the names were `redeclaration of 'x' in the same block` or `use of undeclared variable` (finding 193). Now blocks nest to any depth; `tests/lang/scope_deep.lap` nests 70 and prints `2485`, `5` and `1000`.

### One error past a limit, and no limit on constants and `?` (0.45.53)

A function of more than 16 parameters is one error where it is declared; before, each use of the 17th and later was `use of undeclared variable` and each call two errors more. A call with another count says the count the function takes (`takes 16 arguments, not 17`). A trait method of more than 16 is `method 'm' has 17 parameters; the maximum is 16`, once (before, `too many parameters` and `expected ')'`). A refused generic enum copy and a refused type written twice in a declaration are one error however many there are (before, past 16 and 32, each use was another) (findings 194 and 195). Constants and the `?` of a statement have no limit (before, 1024 and 64): `tests/lang/const_many.lap` has 1100 constants, `tests/lang/try_many.lap` 80 `?` in one statement. `tests/x64/run_flat.sh` now checks that names of 200 and 300 bytes reach the `.strtab` of `--elf` whole (`tests/tools/elf_symbols.c`).

Not done in 0.45.53: a naked parameter wider than its register (finding 127, a design decision); flat images of `bits 16`/`32` code, `$$` and `$` in data (measured: no program of the tests or of LapageriaOS uses `$$` or `$` in data; `bits 32` is 80 images of the tests, and LapageriaOS's `stage2` also has `bits 16`), `--boot`, `--pe-efi` and sections at an address (still nasm); 9 type parameters or arguments still give a syntax error after theirs; and the findings left open by 0.45.42.

### A function cannot be named like a built-in (0.45.17)

A call by the name of a built-in (`read`, `write`, `free`, `strcmp`, `push`, `cpuid`, ... 103 names) is always the built-in's, so a function of the program, also of a module, named like one is an error where it is declared. `bname_ok.lap` prints `42`:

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

With the function named `read` (`bname.lap`):

```
bname.lap:1:4: error: 'read' is a built-in function, and a call to 'read' is always the built-in one; rename yours, e.g. 'read_i64'
      1 | fn read(p: *i64) -> i64 {
        |    ^
1 error, compilation failed
```

Before 0.45.17 it compiled and `read(&x)` called nothing: the built-in `read` took the call and with one argument emitted no code, so `print_int` printed what was left in `rax` (21 built-ins took the call like that; the others gave an error about their own arguments). Fix: another name. A method of an `impl` may have such a name. No program of this repository changed ([REFERENCE](docs/REFERENCE.md), Built-in names).

### The rest of a local array is 0 (0.45.17)

A local array literal with fewer values than `N` sets the rest to 0, as a global does. `arest.lap` prints `4`, `0`, `98` and `0`, each on its line:

```
fn show(v: i64) {
    print_int(v);
    println("");
}

fn main() -> i64 {
    let n: [i64; 4] = [4];
    let t: [u8; 6] = "ab";
    show(n[0]);                  // 4
    show(n[3]);                  // 0
    show(t[1] as i64);           // 98
    show(t[5] as i64);           // 0
    return 0;
}
```

Before 0.45.17 `n[3]` and `t[5]` held what the frame held there, a value left by an earlier call (under QEMU, with the frame filled with -1 first, `tests/memfix/kernel_arr_rest.lap` gives `FAIL01` with 0.45.16 and `MEMOK` now). Nothing to change in a program; only `tests/lang/arr_init_text.lap` has such a literal, and its output is the same.

### A pointer into the frame is not stored where it outlives the function (0.45.17)

`&t` of a local (also `&a[i]`, `&t.f`, `&P { ... }`, a local array), or a variable that holds one, cannot be stored in a global, in a part of one, or through a pointer that a parameter or a global gives (`out.next = ...`, `*out = ...`, `out[i] = ...`). `fstore_ok.lap` prints `42`, `20`, `5` and `41`, each on its line:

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

`main`, `_start` (the entry of `--freestanding` and `--flat`) and a function that never returns (a `while (1)` with no `break` and no `return` before it, as a kernel's `kmain`) keep their frame until the program ends, so they may store `&x`. `fstore.lap` has `fn keep() { let t: i64 = 1; gp = &t; }` and `fn link(out: *Node) { let t: Node; let q: *Node = &t; out.next = q; }`:

```
fstore.lap:7:10: error: cannot store &t in the global 'gp', which outlives the function: 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
      7 |     gp = &t;
        |          ^
fstore.lap:13:16: error: cannot store q through the parameter 'out', whose memory the caller keeps: it holds &t (line 12), and 't' lives in this function's frame, which is gone after the return; store the value itself, or the address of a global or of heap memory
     13 |     out.next = q;
        |                ^
2 errors, compilation failed
```

Before 0.45.17 both compiled, and a later read of `gp` or `out.next` read a dead frame. Fix: store the value, the address of a global, or memory from `malloc`. A store through a local pointer, a call that keeps the address, and arithmetic on it are followed since 0.45.18 (above; [REFERENCE](docs/REFERENCE.md), Storing a pointer into the frame). No program of this repository changed.

### A struct is not a number; structs are not compared with `==` (0.45.17)

A struct is a value as an argument, a struct destination, a `return` of its type, `&p` and `p.f`. Where a number goes (`let x: i64 = p`, `x = p`, `p + 1`, `if (p)`, `p as i64`, `print_int(p)`, an `i64` parameter) it is an error, and so is `==`, `!=` or `<` between two structs, also with a `str` field. `sscalar_ok.lap` prints `1`, `0` and `3`, each on its line:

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

`sscalar.lap` writes `let n: i64 = a;` and `if (a == b) { return 1; }`:

```
sscalar.lap:6:18: error: 'a' is a struct P, not a number; write a field (a.x), &a for its address, or compare field by field
      6 |     let n: i64 = a;
        |                  ^
sscalar.lap:7:11: error: cannot compare structs with '=='; compare the fields (a.x == b.x && ...), or use a comparison function
      7 |     if (a == b) { return 1; }
        |           ^
2 errors, compilation failed
```

Before 0.45.17 both compiled: `n` was the address of `a` (a global struct gave its first 8 bytes), and `a == b` compared addresses, so it was false for two locals with the same fields. Fix: a field, `&a` for the address, a function that compares the fields. No program of this repository changed ([REFERENCE](docs/REFERENCE.md), A struct is not a number; rule R2 of [DESIGN_SECURITY](docs/DESIGN_SECURITY.md)).

### A dropped Result is an error; `let _` drops a value on purpose (0.45.17)

A call that returns an enum with `Ok(T)` and `Err(E)` cannot be a statement on its own. `let _ = f(...);` drops it on purpose; it declares no name and can be repeated. `rdisc_ok.lap` prints `20`:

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

With `check(5);` alone (`rdisc.lap`):

```
rdisc.lap:9:5: error: the result of 'check' is discarded; match it, use '?', or write 'let _ = check(5);' to drop it on purpose
      9 |     check(5);
        |     ^
1 error, compilation failed
```

Before 0.45.17 it compiled, and a second `let _` was `redeclaration of '_' in the same block`. Fix: `match`, `?` or `let _ =`. Since 0.45.25 the rule covers every enum (`look(5);` with `enum Look { Hit(i64), Miss }`, above). No program of this repository changed.

### An element of an array field is an element (0.45.16)

An element of a `[T; N]` field has the type of the element, as an element of a named array does: for `ps: [*i64; 3]`, `s.ps[i]` is a `*i64` and `&s.ps[i]` is a `**i64`, in a local and in a global struct. `fieldp.lap` prints `7`, `42`, `42`, `42` and `24`, each on its line:

```
struct H { n: i64, ps: [*i64; 3] }

let g: H;

fn show(v: i64) {
    print_int(v);
    println("");
}

fn load(p: *i64) -> i64 {
    return *p;
}

fn main() -> i64 {
    let x: i64 = 42;
    let y: i64 = 7;
    let h: H;
    h.ps[0] = &x;
    h.ps[1] = &y;
    let i: i64 = 1;
    let p: *i64 = h.ps[i];       // a *i64
    show(*p);                    // 7
    show(load(h.ps[0]));         // 42: given to a *i64 parameter
    let pp: **i64 = &h.ps[1];    // the address of an element is a **i64
    *pp = &x;
    show(*h.ps[1]);              // 42
    g.ps[2] = h.ps[i];
    show(*g.ps[2]);              // 42
    show(sizeof(h.ps));          // 24
    return 0;
}
```

Before 0.45.16 `h.ps[i]` had the type `i64` (`expected *i64, found i64`, the code was right) and `&h.ps[1]` was a `*i64`. An element of a `[u8; N]` field is a `u8` now, so `s.name[i] + 1` is `u8` arithmetic, as with a local `[u8; N]`.

The field alone is not a value: `h.ps` read in a `let`, as an argument, in a `return`, a comparison or an operand, or assigned, is an error (`fieldp_bad.lap`):

```
fieldp_bad.lap:7:21: error: 'h.ps' is an array of 3 elements; write 'h.ps[0]' for the first one or '&h.ps[0]' for its address
      7 |     let p: *i64 = h.ps;
        |                     ^
fieldp_bad.lap:8:5: error: 'h.ps' is an array of 3 elements; assign its elements, as in 'h.ps[0] = ...'
      8 |     h.ps = &x;
        |     ^
2 errors, compilation failed
```

Before 0.45.16 both compiled: a read gave the address of the array with the type of an element (`let t: i64 = h.arr` put an address in `t`, `take(h.ps)` gave `take` the array's address as a `*i64`), and `h.ps = &x` wrote `h.ps[0]`. Fix: `h.ps[0]` for the first element, `&h.ps[0]` for the address of the array, `h.ps[0] = &x` to store. `&h.ps`, `sizeof(h.ps)` and `h.ps[i]` are as before. No program of this repository used a field alone (CHANGELOG).

### Array initializers (0.45.16)

A local and a global array take the same initializers, checked in one place: an array literal of at most `N` values, or a string, which is the literal of its bytes and a 0 (`"abc"` is 4 values). With fewer values than `N` the rest is 0, in a global and, since 0.45.17, in a local (below). `atext.lap` prints `104`, `0`, `111`, `8` and `0`, each on its line:

```
let gname: [u8; 8] = "copihue";
let g: [i64; 4] = [7, 8];

fn show(v: i64) {
    print_int(v);
    println("");
}

fn main() -> i64 {
    let t: [u8; 4] = "hi!";
    show(t[0] as i64);           // 104
    show(t[3] as i64);           // 0
    show(gname[1] as i64);       // 111
    show(g[1]);                  // 8
    show(g[3]);                  // 0
    return 0;
}
```

Before 0.45.16 a local array evaluated a string and dropped it: `t` held what the frame held. More values than elements is an error for a global, as it was for a local (`glit_bad.lap`):

```
glit_bad.lap:1:19: error: 3 values for an array of 2 elements
      1 | let g: [i64; 2] = [1, 2, 3];
        |                   ^
glit_bad.lap:2:21: error: 4 values for an array of 3 elements (the bytes of the string and its final 0)
      2 | let name: [u8; 3] = "abc";
        |                     ^
2 errors, compilation failed
```

An array of one element is `an array of 1 element` in this message and in the others that give the length (0.45.19; before, `1 elements`): `let one: [i64; 1] = [1, 2];` is `2 values for an array of 1 element`.

Before 0.45.16 both compiled, and the global reserved the values it was given (`dq 1, 2, 3`, four bytes for `name`). Fix: as many values as elements or fewer, `[u8; 4]` for `"abc"`. A value that is not a literal is an error in both (`ainit_bad.lap`):

```
ainit_bad.lap:3:23: error: 'a' is an array of 2 elements; initialize it with a literal such as [1, 2], or assign its elements
      3 |     let a: [i64; 2] = 5;
        |                       ^
ainit_bad.lap:4:23: error: 'b' is an array of 3 elements; initialize it with a literal such as [1, 2, 3], or assign its elements
      4 |     let b: [i64; 3] = v;
        |                       ^
2 errors, compilation failed
```

Before 0.45.16 a local evaluated `5` or `v` and dropped it, with no message; a global said `the initializer of global 'a' must be an array literal or a string`. Fix: `let a: [i64; 2] = [5, 5];`, or assign the elements one by one. A function cannot return an array (0.45.10), so a call is never an initializer.

### Arithmetic of two literals (0.45.16)

`+ - * / % << >> & | ^` of two integer literals is the integer literal of its value, at every optimization level, so it is taken where a literal of that value is: `0 - 3` given to an `i16` is `-3`. `litop.lap` prints `-3` and `250`, each on its line:

```
fn take16(v: i16) -> i64 {
    return v as i64;
}

fn main() -> i64 {
    print_int(take16(0 - 3));
    println("");
    let u: u8 = 200 + 50;
    print_int(u as i64);
    println("");
    return 0;
}
```

Before 0.45.16 this was `argument 1 of 'take16': expected i16, found i64` and `expected u8, found i64` at `-O0`, and compiled at `-O1` and `-O2`, where the parser had already folded `0 - 3` into `-3`. A value that does not fit is the literal error at every level (`litop_bad.lap`):

```
litop_bad.lap:2:21: error: expected u8, found integer literal 300; u8 holds 0 to 255: write a value in that range, or '300 as u8' for its low 8 bits (44)
      2 |     let u: u8 = 200 + 100;
        |                     ^
1 error, compilation failed
```

(`-O0` said `expected u8, found i64`.) Fix: a value that fits, or `as u8` to keep the low byte (`(200 + 100) as u8` is 44). The value is computed as every constant is, with 64-bit wrapping; a division by zero is not folded and stays an `i64`. No program of this repository changed.

### Builds at once in one directory (0.45.16)

The files the compiler writes on its way to the output when it runs nasm or ld (`--nasm`, the fallback to nasm, `--flat`, `--boot`, `--elf`, `--axe1`, `--axe2`, `--sizes`, `--pe-efi`) live in a directory of the compilation, `.copihue-XXXXXX`, made beside the output (in the directory of `-o`) and removed when the compiler ends, whether it succeeded or failed. The output is written there and then renamed into place. Eight compilations at once in one directory each get their own output:

```
for p in a b c d e f g h; do copihue --nasm -c -o $p.o $p.lap & done; wait
```

Before 0.45.16 they all used `output.asm` and `output.o` in the current directory: run at once, one could assemble another's text and write an object with the other program's symbols, with exit status 0 (in 160 compilations of 8 at a time, none came out right). The bytes of an object or an image are the same as before (nasm still reads a file named `output.asm`, so the object's file symbol is unchanged), and nothing is left behind but the output; `-S` writes the assembly. The directory must exist and be writable:

```
copihue: error: cannot make a work directory in 'missing', the directory of the output: No such file or directory; -o must name a file in a directory that exists and can be written
```

Fix: create the directory of `-o` first. A compiler killed by a signal can leave its `.copihue-XXXXXX` directory; it is safe to delete.

### A global array of pointers holds whole pointers (0.45.15)

An element of a global array has the size it has in a local array: 8 bytes for a pointer (`[*i64; N]`, `[*u8; N]`, `[*P; N]`, `*volatile T`) and for a `bool`, the width of an integer, the size of a struct. The store, the read, the index (constant or variable), `&g[i]`, the initializer and `--checked` all use it, in every mode. `gptr.lap` prints `24`, `42`, `7`, `42` and `77`, each on its line:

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

Before 0.45.15 a global array of pointers stored and read one byte per element, at a stride of one byte, although `.bss` reserved 8 per element and `sizeof` said 24: `ptrs[1] = &y` wrote the low byte of `&y` over byte 1 of `ptrs[0]`, `ptrs[1]` read back a number from 0 to 255, and `*ptrs[1]` read that address. A global `[bool; N]` also used one byte per element inside its 8, so `&gb[1]` read as a `*bool` took the bytes of the next elements. A local array, a global array of integers or structs, and an array field were already right. The bound is the element count: an index past it is an error (`gptr_oob.lap`):

```
gptr_oob.lap:5:10: error: index 3 is out of range for ptrs of type [*i64; 3]; the valid indices are 0 to 2
      5 |     ptrs[3] = &x;
        |          ^
1 error, compilation failed
```

and with `--checked` a variable index past it stops the program. Fix: an index from 0 to 2. What can change in an existing program: one that stored pointers or bools in a global array now keeps them whole; in this repository no program had one (CHANGELOG). The read `p[i]` through a `p: *bool` also takes 8 bytes now, as its store did (before, one). Details: [REFERENCE](docs/REFERENCE.md), Local arrays and `&a[i]`.

### `&p` of a pointer is its address (0.45.15)

`&p` is the address of the variable `p` whatever its type, so for `p: *T` it is a `**T`: `**pp` reads what `p` points to, and `*pp = q` changes `p`. That holds for a local, a parameter (which then lives in its stack slot) and a global, and for `***T` and up. `addrp.lap` prints `42`, `7` and `42`, each on its line:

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

Before 0.45.15 `&p` of a pointer variable was `p` itself, with the type `*T`: `let pp: **i64 = &p` was `expected **i64, found *i64`, and with a cast (`&p as **i64`) `**pp` read `x` as an address. Code that wrote `&p` to get the pointer is now an error that says what to write (`addrp_bad.lap`):

```
addrp_bad.lap:4:19: error: expected *i64, found **i64: '&p' is the address of the pointer 'p'; write 'p'
      4 |     let q: *i64 = &p;
        |                   ^
1 error, compilation failed
```

Fix: `let q: *i64 = p;`. `&a` of an array and `&s` of a struct are unchanged. In this repository no program used `&p` of a pointer. Details: [REFERENCE](docs/REFERENCE.md), Operators.

### Names that are words of nasm (0.45.15)

A function, a global, a data block or a label may be called like a word of nasm: a directive or a standard macro (`at`, `struc`, `section`, `global`, `extern`, `times`, `align`, `default`, `bits`, `cpu`, `org`, ...), a size (`byte`, `word`, `dword`, `qword`, ...), an operator or a prefix (`rel`, `abs`, `seg`, `wrt`, `strict`, `ptr`, `lock`, `rep`, ...), a register (`rax`, `al`, `gs`, `r8d`, `xmm0`, `cr0`, ...) or a predefined macro (`__LINE__`), in any case. The assembly writes such a name `$at`, which nasm and the built-in assembler both read as the symbol `at`; the object file and the executable hold `at`, so `-c` objects link by that name. Every other name is written as before. `names.lap` prints `5`, `6` and `5`, each on its line:

```
let rel: i64 = 3;

fn at(i: i64) -> i64 {
    return i + 1;
}

fn byte(i: i64) -> i64 {
    return i + 2;
}

fn main() -> i64 {
    print_int(at(4));
    println("");
    print_int(byte(4));
    println("");
    rel = rel + at(1);
    print_int(rel);
    println("");
    return 0;
}
```

Before 0.45.15 nasm refused it (with `--nasm`, `--flat`, `--boot`, and wherever the built-in assembler falls back to nasm):

```
output.asm:7: error: label, instruction or prefix expected at start of line, found `rel'
output.asm:127: error: `%$member': context stack is empty
output.asm:145: error: label, instruction or prefix expected at start of line, found `byte'
copihue: error: assembler (nasm) failed; this is a compiler bug, please report it
```

and the built-in assembler took `at` and `rel` but not `byte` or `dword` (`the built-in assembler does not take this program (line 189: operand: : 'call byte'); falling back to nasm`). No name is refused now, so there is nothing to fix; inside `asm("...")` text, which the compiler copies as it is, write `$at` yourself. The list is in [REFERENCE](docs/REFERENCE.md), Names and symbols.

### A generic with a trait bound in a length (0.45.13)

The traits and impls of every file are registered before the program is read, as the structs and the constants are, so `sizeof` of a generic with a bound (`struct Sorted<T: Ord>`) works in an array length, a `const` and a global, with the trait, the impl and the type argument anywhere. `bound.lap` prints `16` and `48`, each on its line:

```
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

Before 0.45.13 each length was `an array length uses sizeof(Sorted<i64>), which needs a generic type with a trait bound (T: Trait); its type arguments are checked only after the program is read, so its size is not known here; write the number`. A type argument that does not implement the bound is the same error as anywhere else, once (`unmet.lap`, with only `impl Ord for i64`):

```
unmet.lap:10:17: error: type 'u8' does not implement 'Ord'
     10 |     let a: [u8; sizeof(Sorted<u8>)];
        |                 ^
1 error, compilation failed
```

Fix: add `impl Ord for u8 { ... }`, or use a type that implements `Ord`. There is no generic impl: `impl<T> Ord for Box<T>` is `an impl cannot be generic; write one impl for each type, such as 'impl Ord for Box<i64>'` (before, `expected 'fn', found 'impl'`).

### Module names in messages (0.45.13)

A message writes a module's struct, generic, function or global as the source does: `shapes::Rect`, `shapes::Pair<i64>`, `shapes::area`, not the link names `shapes__Rect` and `shapes__Pair$1$i64` of the assembly (which do not change). `names.lap` imports a `module shapes` with `pub struct Rect` and `pub struct Pair<T>`:

```
names.lap:6:5: error: struct 'shapes::Rect' has no field 'zz'
      6 |     r.zz = 1;
        |     ^
names.lap:7:5: error: struct 'shapes::Pair<i64>' has no field 'c'
      7 |     p.c = 2;
        |     ^
2 errors, compilation failed
```

Fix: name a field the struct has. Before 0.45.13: `struct 'shapes__Rect' has no field 'zz'` and `struct 'shapes__Pair$1$i64' has no field 'c'`.

### Arrays of arrays and array return types (0.45.10)

An array whose element is an array (`[[i64; 3]; 2]`) is an error, wherever the type is written: a local, a global, a struct field, a cast, a pointer, a slice, a `vec`, a type argument, an enum field. Before 0.45.10 it compiled as `[i64; 2]`: the inner length was dropped, `n[1] = 5` wrote and printed 5, a global's index was checked against 2 instead of 6, and `n[1][2] = 5` said only that the pointee type was unknown. `grid.lap`:

```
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

The two fixes the message gives. An array of structs, whose two indexes are both checked (`i` against 2, `j` against 3); this prints `12` and `101`:

```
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

Or one array of 6 elements, indexed as `n[i * 3 + j]`; the index is checked against 6, the whole array, so `j` past 2 lands in the next row without a trap. This prints `12` and `101`:

```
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

A pointer to an array, `*[i64; 3]`, compiled as a pointer whose length was dropped and whose `p[2]` read one byte; it is `a pointer to an array (*[i64; 3]) is not supported; use *i64, which points to the first element and indexes the others (p[i]), or a slice ([]i64) to keep the length`. A cast to an array, `x as [u8; 4]`, compiled as `x as u8`; it is `a cast to an array ([u8; 4]) is not supported; cast to a pointer to its element (as *u8) and index it`. A parameter keeps its own message, also for an array of arrays: `an array parameter is a pointer or a slice; use *T or []T`.

A function cannot return an array. `fn three() -> [i64; 3]` compiled before 0.45.10 and returned one integer in `rax`. `ret.lap`:

```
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

Fix: a struct with the array as a field, returned by value (this prints `3`):

```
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

or a pointer from the caller (this prints `3`):

```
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

The same holds for `extern fn` and a trait method. This can break code that built before: an array of arrays, `*[T; N]`, `as [T; N]` and `-> [T; N]` no longer compile (in the suite only `tests/lang/ptr_return.lap` had them, two `-> [T; N]` that returned an integer; see [CHANGELOG.md](CHANGELOG.md) 0.45.10). Details: [REFERENCE](docs/REFERENCE.md), Arrays of arrays.

**One error per cause (0.45.11).** A declaration whose type is refused (a local, a global, a field, a parameter, a cast, a return type) is one error, and what uses it says nothing more: an index, a store, a field, an argument, a call. The same refused type written twice in one declaration is one error too. `once.lap`:

```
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

Before 0.45.11 that was 5 errors: `n[1][2] = 5` added `the assignment target is not assignable: the expression has type i64, not a pointer`, `print_int(n[1][2])` added `cannot index this expression: ...`, and the cast of `p` repeated the second. Fix each declaration as its message says; the uses then compile. An error of a use's own (an undeclared name in `n[1][2] = zz;`, a call of an unknown function) is still reported, and two declarations with the same refused type are an error each.

## Kernels

`--flat ADDR` emits a raw image, `--flat ADDR --elf` emits it as an ELF64 executable with named sections, `--boot` emits a 512-byte boot sector, and `bits 16` / `bits 32` functions allow the real-mode and protected-mode stages. [AtomicOS](https://github.com/ipenas-cl/AtomicOS) is built this way. Some of this runs under QEMU in `make test` (`tests/boot`, `tests/usermode`, `tests/link`) and some is only assembled; [docs/KERNELS.md](docs/KERNELS.md) and [docs/STATUS.md](docs/STATUS.md) say which.

**A bounds check that fails in a kernel is `ud2` (0.45.9).** With `--checked`, `--freestanding`, `--flat` and `--boot` check the index of local, global and field arrays and of slices. A check that fails executes `ud2` (`0F 0B`): the CPU raises `#UD`, vector 6, with the saved RIP on the `ud2` of that check (each check has its own), and no trap text is put in the image. The kernel reports it from a handler for vector 6; `#UD` pushes no error code:

```
struct InterruptFrame { rip: i64, cs: i64, rflags: i64, rsp: i64, ss: i64 }

interrupt fn ud(frame: *InterruptFrame) {
    let at: *u8 = frame.rip as *u8;
    if (at[0] == 0x0F && at[1] == 0x0B) {
        // a bounds check failed at frame.rip
    }
    frame.rip = &resume;      // returning to the ud2 would raise #UD again
}
// in kmain, after filling the IDT: set_gate(6, &ud); lidt(&idtr);
```

`tests/memfix/kernel_ud.lap` is that kernel in full; under QEMU it makes three checks fail (a local array, a global array, a slice), finds `0F 0B` at each saved RIP, inside the function that failed, and prints `UD6OK`. Without a handler for vector 6 the `#UD` becomes a triple fault and the machine resets (under QEMU the kernel starts again). Before 0.45.9 the trap was the Linux one, a `write` of `Array bounds error` and an `exit` through `syscall`: in a kernel that `syscall` raised `#UD` on itself, or, with `EFER.SCE` on, jumped to the kernel's own `IA32_LSTAR` handler as a system call nobody made. Hosted programs keep the text and exit code 1. Details: [REFERENCE](docs/REFERENCE.md), Bounds traps in a kernel.

**The QEMU kernels of the suite fit in 8192 bytes (0.45.10).** Their boot sector (`tests/usermode/boot.lap`, `tests/ctx/boot.lap`) reads 16 sectors after itself to 0x8000; a larger kernel would run cut off. The harness of `tests/pic/run.sh` copies 6144 bytes of its payload, and that is its limit. Every disk of the suite is made by `tests/lib/kernel_image.sh`, which reads the sector count from the boot sector's `mov al, 16` and refuses a larger image with its size, for example `tests/sret/kernel.lap --checked -O0: the kernel image is 8901 bytes, 709 more than the 8192 bytes (16 sectors) the boot sector reads; build it with -O2, split the test, or raise the sectors the boot sector reads (mov al, 16 after mov ah, 0x02 in tests/usermode/boot.lap; the pad follows it; at most 17 fit on the first track of the floppy)` (that kernel, built by 0.45.8). Above 90 % it prints a warning with the size. Details: [docs/KERNELS.md](docs/KERNELS.md).

## Performance, measured

These numbers are from the `CHANGELOG.md` entry of each version, on one machine, with alternated binaries because code placement alone moves a run by about 10 ms. Treat them as one sample, not a guarantee.

| Program | Copihue | Compared with | Version |
|---|---|---|---|
| Order book (`examples/lowlat/book`) | 36.9 ms | gcc 37.4 ms | 0.40.1 |
| Parser | about 1.05× gcc | gcc | 0.39.1 |
| `fib(40)` | 231 ms | gcc 130 ms, rustc 193 ms | 0.42.2 |
| Growing `vec` (`vec_push`) | 4.50 ms | g++ 6.89 ms, rustc 3.99 ms | 0.42.3 |
| Matching engine (`examples/lowlat/match`) | about 1.4× gcc | gcc | see CHANGELOG |

Copihue is slower on recursive code (`fib`), on the matching engine, and on a growing `vec` compared with Rust. Methods, ranges and more cases: [bench/RESULTS.md](bench/RESULTS.md) (measured with an older version, 0.31.1, and not refreshed), [examples/lowlat/RESULTS.md](examples/lowlat/RESULTS.md) and [bench/lowlat/RESULTS.md](bench/lowlat/RESULTS.md). The `examples/lowlat/` programs (pool, order book, matching engine, SPSC ring, false sharing, CPU affinity, watchdog, `vec`) are the demonstration cases. The cost of the bounds checks (the same programs with and without them): method, script, sizes and a first, noisy timing on Linux in [docs/BENCH_BOUNDS.md](docs/BENCH_BOUNDS.md).

## Repository layout

- `compiler/bootstrap-c/copihue.c`: the compiler, one C file
- `tests/`: regression suite (`make test`), golden outputs in `tests/expected/`
- `examples/`: example programs; `examples/lowlat/` has the low-latency cases
- `bench/`: benchmarks outside `make test`
- `docs/REFERENCE.md`: language reference; `docs/DESIGN_*.md`: one note per feature
- `docs/DESIGN_SECURITY.md`: security rules proposed after the SSHole bug (errors are not domain values, unused `Result` is an error, constant-time compare); partly implemented: R2 entirely (a struct argument and destination, 0.45.2 and 0.45.4; a struct is not a number and `==` between structs is an error, 0.45.17; also as the argument of a call through a function pointer, 0.45.27), and R3, a discarded enum (`Ok`/`Err` in 0.45.17, every enum in 0.45.25, a `let` that keeps one and never reads it in 0.45.26, a value that no path reads, by assignment, in 0.45.29, also in a field of a field and in an element in 0.45.30 and through a local pointer that stands for a struct local in 0.45.31) and `let _`, so SEC-1 (R2 and R3) is implemented; what R3 does not follow (a store through any other pointer, into a chain through a pointer field, a slice, a call or a global) counts as read: [docs/DESIGN_SECURITY.md](docs/DESIGN_SECURITY.md)
- `docs/STATUS.md`, `docs/KERNELS.md`: detailed limits, test inventory and kernel modes
- `compiler/native/x64.c`: x86-64 instruction encoder, the first piece of writing the ELF without `nasm` and `ld`; `make native-test` compares it with `nasm`. Inventory and design: [docs/DESIGN_NATIVE.md](docs/DESIGN_NATIVE.md)
- `compiler/native/asm.c`: assembler for the NASM text the compiler emits (labels, jump relaxation, `call`, `.data`/`.rodata`/`.bss`, `extern` in `-c` objects); `make native-test` checks the bytes, the `.bss` size and the relocations against `nasm -f elf64` on all the corpus programs. Used by `copihue`: [docs/DESIGN_NATIVE.md](docs/DESIGN_NATIVE.md)
- `compiler/native/elf.c`: writes the ELF64 executable and the `-c` relocatable object. Used by `copihue`.
- `compiler/native/x64.c`: a second x86-64 encoder that also returns relocations; `make native-test` compares it with `nasm -f elf64` (bytes and relocations): [docs/DESIGN_NATIVE_X64.md](docs/DESIGN_NATIVE_X64.md)
- `compiler/asm/`: an early experimental compiler in x86-64 assembly (still uses `chronos` names)
- `archive/`, `docs/history/`, `docs/archive/`: Chronos-era material, kept unchanged

## What is missing

- Borrow or lifetime checking, and generics over enums, slices, `vec` and `own *T`.
- `+=`, `-=` and `++` on an element, a field or a dereference (only on variables); `getp()->x = v` (a call before `->`; `getp().x = v` works); `a + b` in a call argument or a `return` is still cut to the operands' width.
- `str` is bytes only (no UTF-8, no heap strings); a `vec` cannot be returned, passed or stored in a struct; a `str` cannot be an enum field or an array element; a returned or stored slice is a view with no lifetime check beyond the cases above.
- Generic bodies in `-c` objects: the same monomorphized body emitted in two objects fails at `ld`.
- The compiler does not emit GDT, page tables or the `STAR`/`LSTAR`/`EFER` writes; the kernel does.
- Speed: recursion, the matching engine and `vec_push` against Rust (see above).
- Self-hosting and other targets (ARM64) are not started. The self-hosting plan (phases S0–S5) was approved on 2026-11-05: [docs/DESIGN_SELFHOST.md](docs/DESIGN_SELFHOST.md). Phase S0 (module inventory, equality corpus, language gaps for S1) is written: [docs/SELFHOST_S0.md](docs/SELFHOST_S0.md). Phase S1 (return a struct by value; return `str`/`[]T`; `str`/`[]T` as a struct field) is in 0.45.0 and waits for review: [docs/DESIGN_SELFHOST_S1.md](docs/DESIGN_SELFHOST_S1.md). No self-hosted code exists yet. `nasm` and `ld` are no longer needed for hosted programs and `-c` objects, but they still build programs with user assembly or `naked`/`interrupt`/`syscall` functions, `--freestanding -c`, `--flat` and `--boot`. The author's development machine (macOS) cannot run Linux ELF files, so running what the compiler writes is the CI's job ([docs/DESIGN_NATIVE.md](docs/DESIGN_NATIVE.md)).

Plans: [ROADMAP.md](ROADMAP.md) and [docs/VISION.md](docs/VISION.md).

## License

See [LICENSE](LICENSE).
