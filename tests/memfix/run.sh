#!/usr/bin/env bash
# Silent memory corruption (0.45.1): struct arguments, p->f[i], &a[i], array literals; (0.45.2) the
# bound of a local array of structs and the fields a struct literal does not name; (0.45.3) the
# address of a struct literal and a field of a value that is not a struct; (0.45.4) a struct
# initialized or assigned only with a struct of its type, and the bound of an array field;
# (0.45.5) an untyped `let` of a struct, and a pointer into the frame given back by `return`; and
# (0.45.6) a struct literal or call given to a `let` of another type, `return a + b` of structs, and
# the bound of a global array; (0.45.7) the bound of a store into a local array; (0.45.8) a
# constant index out of range of a local array that is read or whose address is taken; (0.45.9) a
# constant used above its declaration, and constants that use each other; and (0.45.10) an array of
# arrays, a pointer to or a cast to an array, an array return type, and a constant whose value uses
# something that is not a constant (each refused with what it is and how to write it); and (0.45.12)
# the size of a struct declared further down, cycles through sizes, and a struct that holds itself
# by value after another field; and (0.45.13) a signed array element read with its sign, the size of
# a generic with a trait bound in a length, the width of the arithmetic in an argument, a return and
# a comparison (one that can wrap is refused), and the names of a module in a message; and (0.45.14)
# `*p` read at the width and sign of its pointee, a comparison right after a cast, and one error for
# a size cycle through a generic instance; and (0.45.15) a global array of pointers or bools at 8
# bytes per element, `&p` of a pointer as its address, and names nasm reads as its words; and
# (0.45.16) an element of a [*T; N] field as a *T, and a [T; N] field used as a whole refused. Called
# by tests/run_tests.sh with the compiler path; also
# runnable alone:   tests/memfix/run.sh [path/to/copihue]
#
# 1. Every tests/errors/memfix_*.lap is refused in each way the compiler builds (native -O0 and -O2,
#    --nasm, -c, --freestanding, --flat) with the first message of its golden file, on its line,
#    and leaves no output.
# 1b. (0.45.11) tests/errors/memfix_const_equiv.lap writes ten expressions that are not constant as a const,
#    an array length and the initializer of a global: with what each message is about taken out, every
#    message must come exactly three times (one evaluator, one message), in -O0, -O2, -c, --freestanding.
# 2. The programs of tests/memfix/progs.txt build in each of those ways, and the assembly of each
#    (-S -O0 and -O2) assembles with nasm. The kernel builds with --freestanding and --flat.
# 3. QEMU runs tests/memfix/kernel.lap and tests/memfix/kernel_addr.lap at -O0 and -O2 (--flat 0x8000),
#    and kernel_addr.lap again with --checked (the bounds of &a[i] compiled in). COM1 must say MEMOK.
#    tests/memfix/kernel_struct.lap and kernel_struct_store.lap (--checked) then read and write past
#    their array of structs: the check faults, so COM1 must never say LEAK, which each kernel writes
#    after that access. tests/memfix/kernel_lit_addr.lap (0.45.3) reads and writes through `&P { ... }`,
#    and tests/memfix/kernel_field_ptr.lap through a pointer field, a global pointer and an element.
#    tests/memfix/kernel_struct_copy.lap (0.45.4) copies structs with `let t: P = *p`, `dst = *p` and
#    `dst = P { ... }`; tests/memfix/kernel_field_bound.lap (--checked) indexes array fields and then
#    writes past one, so COM1 must say MEMOK and never LEAK. tests/memfix/kernel_frame_ok.lap (0.45.5)
#    returns pointers that are not into the frame (a global, a parameter, a field through one) and a
#    struct by value, all still accepted by the check of returned frame addresses.
#    tests/memfix/kernel_global_bound.lap (0.45.6, --checked) indexes global arrays and then writes
#    past one, so COM1 must say MEMOK and never LEAK. tests/memfix/kernel_local_bound.lap (0.45.7,
#    --checked) stores into local arrays and then writes past one, so COM1 must say MEMOK and never LEAK.
#    tests/memfix/kernel_local_const.lap (0.45.8, with and without --checked) reads local arrays and
#    takes the address of their elements at constant indices in range, which have no check at run time.
#    tests/memfix/kernel_const_late.lap (0.45.9, with and without --checked) is two files concatenated
#    into one, whose first part uses constants that only the second declares.
#    tests/memfix/kernel_ud.lap (0.45.9, --checked) handles #UD (vector 6) and makes a local array, a
#    global array and a slice check fail: each trap must be a ud2 (0F 0B at the saved RIP) in the
#    function that failed, and COM1 must say UD6OK (not MEMOK) and never LEAK or FAIL.
#    The kernels with --checked that do not handle #UD (kernel_struct, kernel_local_bound, ...) end
#    in a triple fault at their trap and QEMU restarts them: COM1 repeats MEMOK, never LEAK.
#    tests/memfix/kernel_arr2.lap (0.45.10, --checked) runs the two rewrites of an array of arrays
#    (n[i].c[j] and n[i * 3 + j], local and global) and makes the inner index of the first, local and
#    global, and the index of the second fail: each a ud2 in its function, so COM1 must say UD6OK.
#    tests/memfix/kernel_const_size.lap (0.45.11, with and without --checked) compares constants with
#    casts, sizeof and offsetof with the same casts made at run time and with globals of the same
#    expression, and uses a const sizeof as the length of a local, a global and a field array.
#    tests/memfix/kernel_size_order.lap (0.45.12, with and without --checked) fills arrays whose length
#    is the size of a struct declared at the end of the file (local, global, field) and checks that
#    what is declared after each array is untouched. tests/memfix/kernel_signed_load.lap (0.45.13, with
#    and without --checked) reads an element of each kind of i8/i16/i32 array (local, global, field,
#    pointer, pointer field, slice) and checks it is sign-extended, also in a sum given to a wider
#    destination, an argument and a comparison. tests/memfix/kernel_width.lap (0.45.13, with and without
#    --checked) gives sums past the width of their operands to parameters (a function, a method),
#    returns them in a wider type and compares them with a wider side or a literal that does not
#    fit the operands, and checks that each keeps its exact value, and that a cast still wraps.
#    tests/memfix/kernel_deref_width.lap (0.45.14, with and without --checked) reads `*p` of i8, u8,
#    i16, u16, i32 and u32 pointers (by itself, compared, passed, returned, in a sum, through `p + k`,
#    a call, a cast, `**pp` and a volatile pointer) and checks each value, and reads the byte at the
#    end of its 2 MiB page, where a load of 8 bytes would fault.
#    tests/memfix/kernel_ptr_array.lap (0.45.15, with and without --checked) stores and reads a global
#    array of pointers and one of bools (8 bytes per element, the global after each intact), takes
#    `&p` of a pointer local, parameter and global (**pp, *pp = q), and uses functions, globals, a
#    data block and a label named like nasm words. tests/memfix/kernel_ptr_array_bound.lap (0.45.15,
#    --checked) fills a global array of pointers at every index and then stores past it: MEMOK and
#    never LEAK. tests/memfix/kernel_field_ptr_array.lap (0.45.16, with and without --checked) uses an
#    element of a [*T; N] field of a local and a global struct as the *T it is: read, passed, returned,
#    dereferenced, written through, and &s.ps[i] as a **T. tests/memfix/kernel_arr_rest.lap (0.45.17,
#    with and without --checked) fills a frame with -1 and then reads the elements after the last
#    value of local array literals (i64, u8 by a loop, struct, string, i16): each is 0.
#    tests/memfix/kernel_value_rules.lap (0.45.17, with and without --checked) runs what stays
#    allowed next to the rules of 0.45.17: structs by value, compared field by field, `let _ = f();`
#    repeated, a Result by match and `?`, and the frame addresses that do not outlive the function.
#    tests/memfix/kernel_expr_stmt.lap (0.45.18, with and without --checked) runs statements that are
#    an operation, a comparison, an index, a `*p`, a cast or a field over calls, and checks that every
#    call ran, in order (0.45.17 generated none of them). tests/memfix/kernel_frame_calls_ok.lap
#    (0.45.18, with and without --checked) runs what stays allowed next to the frame rules of
#    0.45.18: calls that read, fill, link or return a pointer of the caller's frame, a local pointer
#    to the frame, and a global kept by a function. tests/memfix/kernel_frame_method_ok.lap (0.45.19,
#    with and without --checked) runs the same for methods and generics: a method or a generic that
#    reads what it gets or gives it back into the caller's frame, an impl of another type that does
#    not keep it, a link between two nodes of the frame, a generic that stores through a pointer to a
#    local, and a global kept by a method. tests/memfix/kernel_frame_order_ok.lap (0.45.19, with and
#    without --checked) runs what the check accepts since it follows the order of a block: a pointer
#    set to a frame address and then to a global before it is returned or stored, a copy taken
#    before that, and a global set to a frame address and set again before anything can read it.
#    tests/memfix/kernel_frame_written_ok.lap (0.45.20, with and without --checked) runs what stays
#    allowed when a local pointer variable is set through a pointer to it: a global's address kept,
#    a frame address used only in the frame, by a function and by an atomic store too, a parameter's
#    pointer returned, and an integer set through a pointer. tests/memfix/kernel_frame_indirect_ok.lap
#    (0.45.20, with and without --checked) runs what stays allowed in a call through a function
#    pointer: integers, a global's address, a pointer from the caller, a frame address in kmain.
#    tests/memfix/kernel_frame_receiver_ok.lap (0.45.20, with and without --checked) runs method
#    calls on a `let` without a type whose impl does not keep the pointer (0.45.19 refused them).
#    tests/memfix/kernel_frame_targets_ok.lap (0.45.21, with and without --checked) runs what the
#    check accepts since it follows where each pointer may point (0.45.20 refused the first four
#    checks): a store through a pointer that sets only its own target, a frame address kept in a
#    part of a local array or struct and used in the frame, integer fields read next to a pointer
#    field that holds one, and `&q.a[i]` of a pointer from the caller.
#    tests/memfix/kernel_frame_reads_ok.lap (0.45.22, with and without --checked) runs what stays
#    allowed next to the rules of 0.45.22: what a function reads back through its parameter used
#    inside the frame or kept when it is a global's address, integer fields read next to a pointer
#    field in one step and in two, `&q.p.a[i]` of a global's array, a store through a pointer a call
#    gives back, an atomic load of an integer, and a read through a pointer not followed.
#    tests/memfix/kernel_frame_keeps_ok.lap (0.45.23, with and without --checked) runs what stays
#    allowed next to the rules of 0.45.23: what a function reads through its parameter and keeps
#    or stores when it is a global's address or a number, or stores into a local; an integer field
#    kept next to a pointer field; a global cleared right after; a part of the struct a call returns
#    by value; `&P { ... }` read inside the frame; and a number stored through a pointer not followed.
#    tests/memfix/kernel_syscall_pair.lap (0.45.24, with and without --checked) iretq's to ring 3,
#    which reads the two values of a `syscall fn ... -> (i64, i64)` with let (a, b) = syscall2(...):
#    each pair given back, all six arguments, (0, 0) off the end of the function, `_`, a loop.
#    tests/memfix/kernel_frame_align.lap (0.45.25, with and without --checked) enters kmain as a
#    System V call would and checks that a local after a struct of 17 or 3 bytes is 8-aligned, that
#    a local and a call result of an align(16) struct are 16-aligned, and a parameter copy.
#    tests/memfix/kernel_syscall_clear.lap (0.45.25, with and without --checked) iretq's to ring 3,
#    which checks that a syscall function gives back rax and clears rdx, rsi, rdi, r8, r9, r10 and
#    rbx (its body left kernel data and a syscall stack address there), and keeps r12 and r15.
#    tests/memfix/kernel_frame_align_wide.lap (0.45.26, with and without --checked) checks that an
#    array local of an align(16) struct is 16-aligned after an i64, and that an align(64) global,
#    also an array element, keeps 64 when a function fills it through a pointer.
#    tests/memfix/kernel_syscall_xmm.lap (0.45.26, with and without --checked) iretq's to ring 3,
#    which checks that xmm0-xmm4 come back from a syscall function as it set them.
#    tests/memfix/kernel_enum_method.lap (0.45.26, with and without --checked) matches the enum a
#    method returns into an untyped let, and reads a struct a method returns the same way.
#    tests/memfix/kernel_entry_address_ok.lap (0.45.26, with and without --checked) writes the
#    address of interrupt functions into IDT gates through a local, label_addr, a cast and a chain
#    of parameters used only as numbers, and of a syscall function into LSTAR, then raises them.
#    tests/memfix/kernel_frame_parts_ok.lap (0.45.27, with and without --checked) stores an integer
#    field of the struct a call returns when the call got &t for another field, subtracts two
#    addresses, runs an asm that moves no data next to &t and one that moves data in a function
#    that gets only values, and reads rsp in an asm of kmain, which never returns.
#    tests/memfix/kernel_frame_int_part_ok.lap (0.45.29, with and without --checked) stores the
#    integer field of the struct a call returns when the call read &t through its parameter into
#    the pointer field, and passes a struct whose pointer field holds &t to functions that keep or
#    give back only its integer fields (passed on, nested, generic, a method, a literal).
#    tests/memfix/kernel_struct_store_expr.lap (0.45.35, with and without --checked) stores a whole
#    struct through an index of a pointer that is not a name (h.p[i], ps[1][0], (p + 0)[0]) and
#    through the pointer a call gives back (*getp(), getp()[i], geth().p[i]): exactly the struct,
#    its neighbours keep 77 (a packed struct of 17 bytes too). 0.45.34 refused those stores.
#    tests/memfix/kernel_store_width.lap (0.45.36, with and without --checked) stores through a typed
#    pointer that is not a bare name (*(q + 1), *h.p, *ps[1], **pp, a volatile u8, u16, i16, u32):
#    the pointee's width, its neighbours keep 170. 0.45.35 stored 8 bytes there.
#    tests/memfix/kernel_bits32_place.lap (0.45.36, with and without --checked) stores and reads, in
#    bits 32 functions called before long mode, scalar globals (their whole 8-byte slot), fields,
#    an element and memory through pointers; kmain checks them in 64-bit code. 0.45.35 emitted
#    64-bit registers there, which nasm refused.
#    tests/memfix/kernel_naked_param.lap (0.45.36, with and without --checked) stores and reads through
#    the pointer parameter of 64-bit naked functions (*p, p[1], p.f, p.arr[1], &p.f), the register
#    that holds it. 0.45.35 loaded that pointer from [rbp0], which nasm refused.
#    tests/memfix/kernel_slot_width.lap (0.45.37, with and without --checked) stores through the
#    address of i8, i16 and i32 locals, parameters and globals (directly and in a callee), in 64-bit
#    code and in bits 32 code before long mode, and reads the names: their width. 0.45.36 read the
#    whole 8-byte slot, with its old high bytes.
#    tests/memfix/kernel_atomic32.lap (0.45.37, with and without --checked) reads -5 back through the
#    atomics of a *volatile i32 and 4000000000 through a *volatile u32: sign- and zero-extended.
#    0.45.36 zero-extended the i32 results.
#    tests/memfix/kernel_acc_rax_ok.lap (0.45.39, with and without --checked) runs the forms that keep
#    what a 64-bit naked function put in rax (an immediate into another register, push(rax) and
#    pop(rax), a write after the code, a loop that tests rax, rax as the left operand, a call's result,
#    instructions that write no register) and checks the value each one gives back.
#    tests/memfix/kernel_acc_named_ok.lap (0.45.39, with and without --checked) does the same in bits 32
#    before long mode with eax, ax and al by name (finding 137): a write after the code, ax and al read
#    twice, push(eax) and pop(eax), eax as the left operand, a call's result, an asm that writes eax.
#    tests/memfix/kernel_u64_ops.lap (0.45.39, with and without --checked) shifts, divides and compares
#    a u64 of 2^63 and up (finding 140): unsigned. 0.45.38 used sar, idiv and signed jumps.
#    tests/memfix/kernel_ptr_order.lap (0.45.40, with and without --checked) compares an address of
#    2^63 and up with a low one, in 64-bit code and (2^31 and up) in bits 32 before long mode: unsigned
#    (finding 141). 0.45.39 used signed jumps, so the high address was below the low one.
#    tests/memfix/kernel_acc_loop_ok.lap (0.45.40, with and without --checked) reads the accumulator
#    in a naked loop after the same turn put a new value there, in 64 bits and in bits 32, and checks
#    the values. 0.45.39 refused those loops.
#    tests/memfix/kernel_u64_unary.lap (0.45.41, with and without --checked) shifts, divides and
#    compares - and ~ of a u64 (a variable, a parameter, a literal of 2^63 and up, a const): unsigned
#    (finding 147). 0.45.40 typed -x and ~x as an i64, so they used sar, idiv and signed jumps.
#    tests/memfix/kernel_ptr_shift.lap (0.45.41, with and without --checked) shifts a pointer of 2^63
#    and up, and in bits 32 shifts and divides one of 2^31 and up: unsigned (finding 148). 0.45.40
#    used sar, and idiv in bits 32.
#    tests/memfix/kernel_raw_div.lap (0.45.41, with and without --checked) divides a u64 with div_raw
#    and rem_raw, and a u32 in bits 32: as / and % (finding 149). 0.45.40 used idiv for the u64.
#    tests/memfix/kernel_ptr_ops.lap (0.45.42, with and without --checked) shifts, divides and compares
#    the result of | & - ~ on a pointer of 2^63 and up (2^31 and up in bits 32), and constants with a
#    cast to a pointer: unsigned (findings 153 and 154). 0.45.41 typed those results i64.
#    tests/memfix/kernel_u64_bits32.lap (0.45.42, with and without --checked) compares and divides a
#    u64 in bits 32 (a parameter, a cast, a call's value) given 0x90000000: unsigned (finding 155).
#    0.45.41 used jl and idiv for it.
#    tests/memfix/kernel_acc_builtins_ok.lap (0.45.44, with and without --checked) reads the accumulator
#    of a naked function after the builtins of one instruction, in 64 bits and in bits 32 before long
#    mode: the result of lodsb() (also in a loop, and asm("lodsb")), inb(), cpuid(), rdtsc(), rdmsr(),
#    read_cr0() and int_carry(), and the value kept by pushfd() and popfd(), stosb(), stosd(),
#    rep_movsb(), write_cr0(), wrmsr(), lgdt(), fence(), cpu_pause() and swapgs(). 0.45.42 refused
#    every one of those reads.
#    tests/memfix/kernel_builtin_u32_bits32.lap (0.45.45, with and without --checked) compares, divides
#    and shifts cpuid(0x80000000), inl() of an absent PCI device and read_cr0() in bits 32: a u32,
#    unsigned (finding 168). 0.45.44 took them for i64 (signed) and refused a literal of 2^31 or more.
#    tests/memfix/kernel_mod_pow2_wide.lap (0.45.45, with and without --checked) takes the signed
#    remainder by 2^31, 2^32, 2^33 and 2^40, which -O2 writes as an and with a mask: from 2^32 on the
#    mask goes through rbx (finding 171). 0.45.44 emitted `and rax, 4294967295`, which is and with -1.
#    tests/memfix/kernel_lit_ops_bits32.lap (0.45.46, with and without --checked) uses operations of
#    literals in bits 32 (`0xFFFFFFFF / 2`, `0x80000000 >> 1`, `0xFFFFFFFF % 16`): the literal of their
#    value at 64 bits, at every level (finding 174). 0.45.45 computed them in the 32-bit register with
#    the signed instructions at -O0, and the shift at every level.
#    tests/memfix/kernel_msr_bit63.lap (0.45.46, with and without --checked) writes upper-half addresses
#    to IA32_KERNEL_GS_BASE and IA32_FS_BASE and compares, divides and shifts rdmsr() of them: a u64 in
#    64-bit code (finding 176). 0.45.45 took it for an i64, signed from 2^63.
#    tests/memfix/kernel_cr_bit63.lap (0.45.47, with and without --checked) writes an upper-half address
#    to CR2 and compares, divides and shifts read_cr2(): read_cr0() to read_cr4() are u64 in 64-bit code
#    (finding 179). 0.45.46 took them for i64, signed from 2^63.
#    tests/memfix/kernel_long_names.lap (0.45.48, with and without --checked) writes globals whose names
#    are longer than 95 bytes and share their first 95 bytes, from bits 32 and from 64-bit code (finding
#    181). 0.45.47 cut the name in the operand and wrote the other global (FAIL3).
#    tests/memfix/kernel_type_names.lap (0.45.49, with and without --checked) reads and writes through
#    `let p = &s;` of a struct of a 200-byte name, beside a struct named by its first 158 bytes
#    (finding 184). 0.45.48 cut the spelling of the type at 159 bytes and took the other struct's
#    layout (FAIL1). Its check 4 (0.45.50) goes through **U of a 260-byte name beside a struct named
#    by its first 254 bytes (finding 186); 0.45.49 spelled **U in 256 bytes (FAIL4).
#    tests/memfix/kernel_axe2_load.lap (0.45.28, with and without --checked) is an AXE2 loader: QEMU
#    puts the --axe2 file of tests/axe2/nodata.lap or bss_only.lap at 0x100000 (-device loader); the
#    kernel checks the header as a loader does (the text in whole pages, at least the text in the
#    file, the memory size, the entry), copies the image to 0x400000, zero-fills the rest and calls
#    _start, which gives 42. 0.45.27 wrote only the bytes of the code of a program with no .data.
#    Every disk is made by tests/lib/kernel_image.sh, which refuses an image larger than the sectors
#    the boot sector reads (8192 bytes) with its size.
# 2b. (0.45.9) Two files on one command, the first using the constants of the second
#    (tests/memfix/const_part_a.lap, const_part_b.lap), and a module's constant used above its import
#    (tests/memfix/const_import.lap): each builds in every mode with the constant folded in the assembly.
#    (0.45.12) The same with the size of a struct: of the second file (tests/memfix/size_part_a.lap,
#    size_part_b.lap), and of a module imported below the use (tests/memfix/size_import.lap).
#    (0.45.13) The size of a generic with a trait bound whose trait, impl and type argument are in the
#    second file (tests/memfix/bound_part_a.lap, bound_part_b.lap).
# 2c. (0.45.11) Two files on one command whose constants use a variable, a function and a type
#    of the second file (tests/memfix/const_kind_a.lap, const_kind_b.lap): refused in every mode
#    with exactly the messages of tests/expected/memfix/const_kind.err, which name each one; and
#    (0.45.13) a file that imports a module (tests/memfix/names_use.lap, names_geo.lap): its messages
#    name the module's items as the source writes them (tests/expected/memfix/module_names.err).
# 2d. (0.45.26) tests/memfix/syscall_xmm.lap, -S at -O0 and -O2, hosted and -c: its syscall and
#    interrupt functions have no xmm instruction, and at -O2 main still has its paddb byte loop.
#    The QEMU part (3) without qemu-system-x86_64 and perl is skipped; CMP_REQUIRE=1 (the CI) makes
#    that a failure.
# The hosted executables are Linux ELF files and are not run here; tests/run_tests.sh runs them on
# Linux and compares them with tests/expected/tests/lang.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT" || exit 1
. tests/lib/kernel_image.sh
CC=${1:-$ROOT/compiler/bootstrap-c/copihue}
[ -x "$CC" ] || { echo "tests/memfix/run.sh: no compiler at $CC" >&2; exit 2; }
CC=$(cd "$(dirname "$CC")" && pwd)/$(basename "$CC")
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
fails=0; checks=0
bad() { fails=$((fails+1)); echo "FAIL tests/memfix: $*"; }
ok() { checks=$((checks+1)); }
HAVE_NASM=0; command -v nasm >/dev/null 2>&1 && HAVE_NASM=1

# 1. refusals
for src in tests/errors/memfix_*.lap; do
  [ -e "$src" ] || continue
  name=$(basename "$src" .lap)
  want=$(grep -m1 'error:' "tests/expected/errors/$name.err" | sed 's/^[^ ]*: error: //')
  # --flat needs an entry point; the same source with main renamed keeps every line number.
  sed 's/^fn main()/fn _start()/' "$src" > "$WORK/flat_$name.lap"
  S=$ROOT/$src; F=$WORK/flat_$name.lap
  for mode in "-O0 -o prog.out $S" "-O2 -o prog.out $S" "--nasm -O2 -o prog.out $S" "-c -o prog.o $S" \
              "--freestanding -o prog.asm $S" "--flat 0x10000 -o prog.bin $F"; do
    rm -f "$WORK"/prog.out "$WORK"/prog.o "$WORK"/prog.asm "$WORK"/prog.bin "$WORK"/output.asm "$WORK"/output.o
    # shellcheck disable=SC2086
    ( cd "$WORK" && "$CC" $mode >/dev/null 2>err.txt ) && { bad "$name [$mode] compiled but should have failed"; continue; }
    got=$(grep -m1 'error:' "$WORK/err.txt" | sed 's/^[^ ]*: error: //')
    [ "$got" = "$want" ] || bad "$name [$mode]: message '$got', expected '$want'"
    # file:line:col: error: ..., or module:file:line:col: error: ... for a file that declares a module
    wl=$(grep -m1 'error:' "tests/expected/errors/$name.err" | sed -E 's/^[^ ]*:([0-9]+):[0-9]+: error: .*/\1/')
    gl=$(grep -m1 'error:' "$WORK/err.txt" | sed -E 's/^[^ ]*:([0-9]+):[0-9]+: error: .*/\1/')
    [ "$wl" = "$gl" ] || bad "$name [$mode]: line $gl, expected $wl"
    for f in prog.out prog.o prog.asm prog.bin output.asm output.o; do
      [ -e "$WORK/$f" ] && bad "$name [$mode]: left $f behind"
    done
    ls -d "$WORK"/.copihue-* >/dev/null 2>&1 && bad "$name [$mode]: left a work directory behind"
    ok
  done
done

# 1b. one evaluator: the same expression refused as a const, a length and a global has one message
for mode in -O0 -O2 -c --freestanding; do
  # shellcheck disable=SC2086
  "$CC" -S $mode -o "$WORK/eq.asm" tests/errors/memfix_const_equiv.lap 2>"$WORK/err.txt" && { bad "memfix_const_equiv [$mode] compiled"; continue; }
  groups=$(grep 'error:' "$WORK/err.txt" | sed -E "s/^[^ ]*: error: //; s/the value of a constant|an array length|the initializer of global 'g[0-9]+'/WHAT/" | sort | uniq -c)
  [ "$(echo "$groups" | awk '$1 == 3' | wc -l | tr -d ' ')" = 10 ] && [ "$(echo "$groups" | wc -l | tr -d ' ')" = 10 ] ||
    bad "memfix_const_equiv [$mode]: each message should come 3 times (const, length, global): $groups"
  ok
done

# 2. the programs in every mode
while IFS= read -r src; do
  case $src in ''|'#'*) continue ;; esac
  S=$ROOT/$src
  for opt in -O0 -O2; do
    ( cd "$WORK" && "$CC" $opt -o nat.out "$S" ) 2>"$WORK/err.txt" && [ -s "$WORK/nat.out" ] || bad "$src native $opt: $(head -3 "$WORK/err.txt")"
    ok
    ( cd "$WORK" && "$CC" -c $opt -o nat.o "$S" ) 2>"$WORK/err.txt" && [ -s "$WORK/nat.o" ] || bad "$src -c $opt: $(head -3 "$WORK/err.txt")"
    ok
    "$CC" -S $opt -o "$WORK/h.asm" "$S" 2>"$WORK/err.txt" || bad "$src -S $opt: $(head -3 "$WORK/err.txt")"
    ok
    if [ $HAVE_NASM = 1 ] && [ -s "$WORK/h.asm" ]; then
      # The --nasm path assembles this same text.
      nasm -f elf64 -o "$WORK/h.o" "$WORK/h.asm" 2>"$WORK/err.txt" || bad "$src -S $opt: nasm refused it: $(head -3 "$WORK/err.txt")"
      ok
    fi
  done
done < tests/memfix/progs.txt
# The kernels are the freestanding and flat case (print needs the hosted runtime).
for K in tests/memfix/kernel.lap tests/memfix/kernel_addr.lap tests/memfix/kernel_struct.lap \
         tests/memfix/kernel_struct_store.lap tests/memfix/kernel_lit_addr.lap tests/memfix/kernel_field_ptr.lap \
         tests/memfix/kernel_struct_copy.lap tests/memfix/kernel_field_bound.lap tests/memfix/kernel_frame_ok.lap \
         tests/memfix/kernel_global_bound.lap tests/memfix/kernel_local_bound.lap tests/memfix/kernel_local_const.lap \
         tests/memfix/kernel_const_late.lap tests/memfix/kernel_ud.lap tests/memfix/trap_ud2.lap \
         tests/memfix/kernel_arr2.lap tests/memfix/kernel_const_size.lap tests/memfix/kernel_size_order.lap \
         tests/memfix/kernel_signed_load.lap tests/memfix/kernel_width.lap tests/memfix/kernel_deref_width.lap \
         tests/memfix/kernel_ptr_array.lap tests/memfix/kernel_ptr_array_bound.lap \
         tests/memfix/kernel_field_ptr_array.lap tests/memfix/kernel_arr_rest.lap tests/memfix/kernel_value_rules.lap \
         tests/memfix/kernel_expr_stmt.lap tests/memfix/kernel_frame_calls_ok.lap \
         tests/memfix/kernel_frame_method_ok.lap tests/memfix/kernel_frame_order_ok.lap \
         tests/memfix/kernel_frame_written_ok.lap tests/memfix/kernel_frame_indirect_ok.lap \
         tests/memfix/kernel_frame_receiver_ok.lap tests/memfix/kernel_frame_targets_ok.lap \
         tests/memfix/kernel_frame_reads_ok.lap tests/memfix/kernel_frame_keeps_ok.lap \
         tests/memfix/kernel_syscall_pair.lap tests/memfix/kernel_frame_align.lap \
         tests/memfix/kernel_syscall_clear.lap tests/memfix/kernel_frame_align_wide.lap \
         tests/memfix/kernel_syscall_xmm.lap tests/memfix/kernel_enum_method.lap \
         tests/memfix/kernel_entry_address_ok.lap tests/memfix/kernel_frame_parts_ok.lap \
         tests/memfix/kernel_axe2_load.lap tests/memfix/kernel_frame_int_part_ok.lap; do
for opt in -O0 -O2; do
  "$CC" --freestanding $opt -o "$WORK/f.asm" "$K" 2>"$WORK/err.txt" || bad "$K --freestanding $opt: $(head -3 "$WORK/err.txt")"
  ( cd "$WORK" && "$CC" --flat 0x8000 -S $opt -o fl.asm "$ROOT/$K" ) 2>"$WORK/err.txt" || bad "$K --flat -S $opt: $(head -3 "$WORK/err.txt")"
  ok
  if [ $HAVE_NASM = 1 ] && [ -s "$WORK/f.asm" ]; then
    nasm -f elf64 -o "$WORK/f.o" "$WORK/f.asm" 2>"$WORK/err.txt" || bad "$K --freestanding $opt: nasm refused it: $(head -3 "$WORK/err.txt")"
    ok
  fi
done
done

# 2b. a constant of a later file, and of a module imported below the use
for case in "11 tests/memfix/const_part_a.lap tests/memfix/const_part_b.lap" "7 tests/memfix/const_import.lap" \
            "40 tests/memfix/size_part_a.lap tests/memfix/size_part_b.lap" "48 tests/memfix/size_import.lap" \
            "48 tests/memfix/bound_part_a.lap tests/memfix/bound_part_b.lap"; do
  want=${case%% *}; srcs=${case#* }
  for mode in -O0 -O2 "-c -O2" --freestanding; do
    # shellcheck disable=SC2086
    "$CC" -S $mode -o "$WORK/two.asm" $srcs 2>"$WORK/err.txt" || { bad "$srcs [$mode]: $(head -3 "$WORK/err.txt")"; continue; }
    grep -qE "mov rax, $want\$" "$WORK/two.asm" || bad "$srcs [$mode]: the constant $want is not in the assembly"
    ok
  done
done

# 2c. refusals of two files (on one command, or imported): every message of the golden, in every mode
for case in "const_kind tests/memfix/const_kind_a.lap tests/memfix/const_kind_b.lap" \
            "module_names tests/memfix/names_use.lap"; do
  name=${case%% *}; srcs=${case#* }
  for mode in -O0 -O2 "-c -O2" --freestanding; do
    # shellcheck disable=SC2086
    "$CC" -S $mode -o "$WORK/two.asm" $srcs 2>"$WORK/err.txt" && { bad "$srcs [$mode] compiled but should have failed"; continue; }
    cmp -s "$WORK/err.txt" "tests/expected/memfix/$name.err" ||
      bad "$srcs [$mode]: messages differ from tests/expected/memfix/$name.err: $(diff "tests/expected/memfix/$name.err" "$WORK/err.txt" | head -4)"
    ok
  done
done

# 2d. no xmm register in a syscall or interrupt function, which hosted -O2 used for two byte loops
src=tests/memfix/syscall_xmm.lap
for mode in -O0 -O2 "-c -O0" "-c -O2"; do
  # shellcheck disable=SC2086
  "$CC" -S $mode -o "$WORK/x.asm" "$src" 2>"$WORK/err.txt" || { bad "$src [$mode]: $(head -3 "$WORK/err.txt")"; continue; }
  awk '/^[A-Za-z_][A-Za-z_0-9$]*:/ { fn = $1 } /xmm/ { n[fn]++ } END { for (f in n) print f, n[f] }' "$WORK/x.asm" > "$WORK/x.txt"
  grep -E '^(sys_bump|sys_suminc|on_tick):' "$WORK/x.txt" >/dev/null &&
    bad "$src [$mode]: a syscall or interrupt function writes xmm: $(tr '\n' ' ' < "$WORK/x.txt")"
  case $mode in *-O2) grep -q '^main: ' "$WORK/x.txt" || bad "$src [$mode]: main lost its xmm byte loop" ;; esac
  ok
done

# 3. QEMU
# $WORK/disk.img for 8 seconds, COM1 in $WORK/serial.txt; the arguments are more QEMU options.
qemu_serial() {
  rm -f "$WORK/serial.txt"
  perl -e 'my $p = fork(); if (!$p) { exec @ARGV; exit 127 } $SIG{ALRM} = sub { kill "KILL", $p }; alarm 8; waitpid($p, 0);' \
    qemu-system-x86_64 -display none -boot a -drive file="$WORK/disk.img",format=raw,if=floppy,index=0 \
    -serial file:"$WORK/serial.txt" "$@" </dev/null >/dev/null 2>&1 || true
}
# $1 = what ran, $2 = what COM1 must say; LEAK or FAIL is a failure too.
serial_check() {
  grep -q "$2" "$WORK/serial.txt" 2>/dev/null || bad "$1: COM1 should be $2, got '$(cat "$WORK/serial.txt" 2>/dev/null)'"
  grep -q -e LEAK -e FAIL "$WORK/serial.txt" 2>/dev/null && bad "$1: COM1 says '$(cat "$WORK/serial.txt")'"
  ok
}
if command -v qemu-system-x86_64 >/dev/null 2>&1 && command -v perl >/dev/null 2>&1; then
  if ! ( cd "$WORK" && "$CC" --boot -o boot.bin "$ROOT/tests/usermode/boot.lap" 2>err.txt ); then
    bad "boot sector: $(cat "$WORK/err.txt")"
  else
    for kb in "kernel.lap -O0" "kernel.lap -O2" "kernel_addr.lap -O0" "kernel_addr.lap -O2" \
              "kernel_addr.lap -O0 --checked" "kernel_addr.lap -O2 --checked" \
              "kernel_struct.lap -O0 --checked" "kernel_struct.lap -O2 --checked" \
              "kernel_struct_store.lap -O0 --checked" "kernel_struct_store.lap -O2 --checked" \
              "kernel_lit_addr.lap -O0" "kernel_lit_addr.lap -O2" "kernel_field_ptr.lap -O0" "kernel_field_ptr.lap -O2" \
              "kernel_struct_copy.lap -O0" "kernel_struct_copy.lap -O2" \
              "kernel_field_bound.lap -O0 --checked" "kernel_field_bound.lap -O2 --checked" \
              "kernel_frame_ok.lap -O0" "kernel_frame_ok.lap -O2" \
              "kernel_global_bound.lap -O0 --checked" "kernel_global_bound.lap -O2 --checked" \
              "kernel_local_bound.lap -O0 --checked" "kernel_local_bound.lap -O2 --checked" \
              "kernel_local_const.lap -O0" "kernel_local_const.lap -O2" \
              "kernel_local_const.lap -O0 --checked" "kernel_local_const.lap -O2 --checked" \
              "kernel_const_late.lap -O0" "kernel_const_late.lap -O2" \
              "kernel_const_late.lap -O0 --checked" "kernel_const_late.lap -O2 --checked" \
              "kernel_ud.lap -O0 --checked" "kernel_ud.lap -O2 --checked" \
              "kernel_arr2.lap -O0 --checked" "kernel_arr2.lap -O2 --checked" \
              "kernel_const_size.lap -O0" "kernel_const_size.lap -O2" \
              "kernel_const_size.lap -O0 --checked" "kernel_const_size.lap -O2 --checked" \
              "kernel_size_order.lap -O0" "kernel_size_order.lap -O2" \
              "kernel_size_order.lap -O0 --checked" "kernel_size_order.lap -O2 --checked" \
              "kernel_signed_load.lap -O0" "kernel_signed_load.lap -O2" \
              "kernel_signed_load.lap -O0 --checked" "kernel_signed_load.lap -O2 --checked" \
              "kernel_width.lap -O0" "kernel_width.lap -O2" \
              "kernel_width.lap -O0 --checked" "kernel_width.lap -O2 --checked" \
              "kernel_deref_width.lap -O0" "kernel_deref_width.lap -O2" \
              "kernel_deref_width.lap -O0 --checked" "kernel_deref_width.lap -O2 --checked" \
              "kernel_ptr_array.lap -O0" "kernel_ptr_array.lap -O2" \
              "kernel_ptr_array.lap -O0 --checked" "kernel_ptr_array.lap -O2 --checked" \
              "kernel_ptr_array_bound.lap -O0 --checked" "kernel_ptr_array_bound.lap -O2 --checked" \
              "kernel_field_ptr_array.lap -O0" "kernel_field_ptr_array.lap -O2" \
              "kernel_field_ptr_array.lap -O0 --checked" "kernel_field_ptr_array.lap -O2 --checked" \
              "kernel_arr_rest.lap -O0" "kernel_arr_rest.lap -O2" \
              "kernel_arr_rest.lap -O0 --checked" "kernel_arr_rest.lap -O2 --checked" \
              "kernel_value_rules.lap -O0" "kernel_value_rules.lap -O2" \
              "kernel_value_rules.lap -O0 --checked" "kernel_value_rules.lap -O2 --checked" \
              "kernel_expr_stmt.lap -O0" "kernel_expr_stmt.lap -O2" \
              "kernel_expr_stmt.lap -O0 --checked" "kernel_expr_stmt.lap -O2 --checked" \
              "kernel_frame_calls_ok.lap -O0" "kernel_frame_calls_ok.lap -O2" \
              "kernel_frame_calls_ok.lap -O0 --checked" "kernel_frame_calls_ok.lap -O2 --checked" \
              "kernel_frame_method_ok.lap -O0" "kernel_frame_method_ok.lap -O2" \
              "kernel_frame_method_ok.lap -O0 --checked" "kernel_frame_method_ok.lap -O2 --checked" \
              "kernel_frame_order_ok.lap -O0" "kernel_frame_order_ok.lap -O2" \
              "kernel_frame_order_ok.lap -O0 --checked" "kernel_frame_order_ok.lap -O2 --checked" \
              "kernel_frame_written_ok.lap -O0" "kernel_frame_written_ok.lap -O2" \
              "kernel_frame_written_ok.lap -O0 --checked" "kernel_frame_written_ok.lap -O2 --checked" \
              "kernel_frame_indirect_ok.lap -O0" "kernel_frame_indirect_ok.lap -O2" \
              "kernel_frame_indirect_ok.lap -O0 --checked" "kernel_frame_indirect_ok.lap -O2 --checked" \
              "kernel_frame_receiver_ok.lap -O0" "kernel_frame_receiver_ok.lap -O2" \
              "kernel_frame_receiver_ok.lap -O0 --checked" "kernel_frame_receiver_ok.lap -O2 --checked" \
              "kernel_frame_targets_ok.lap -O0" "kernel_frame_targets_ok.lap -O2" \
              "kernel_frame_targets_ok.lap -O0 --checked" "kernel_frame_targets_ok.lap -O2 --checked" \
              "kernel_frame_reads_ok.lap -O0" "kernel_frame_reads_ok.lap -O2" \
              "kernel_frame_reads_ok.lap -O0 --checked" "kernel_frame_reads_ok.lap -O2 --checked" \
              "kernel_frame_keeps_ok.lap -O0" "kernel_frame_keeps_ok.lap -O2" \
              "kernel_frame_keeps_ok.lap -O0 --checked" "kernel_frame_keeps_ok.lap -O2 --checked" \
              "kernel_syscall_pair.lap -O0" "kernel_syscall_pair.lap -O2" \
              "kernel_syscall_pair.lap -O0 --checked" "kernel_syscall_pair.lap -O2 --checked" \
              "kernel_frame_align.lap -O0" "kernel_frame_align.lap -O2" \
              "kernel_frame_align.lap -O0 --checked" "kernel_frame_align.lap -O2 --checked" \
              "kernel_syscall_clear.lap -O0" "kernel_syscall_clear.lap -O2" \
              "kernel_syscall_clear.lap -O0 --checked" "kernel_syscall_clear.lap -O2 --checked" \
              "kernel_frame_align_wide.lap -O0" "kernel_frame_align_wide.lap -O2" \
              "kernel_frame_align_wide.lap -O0 --checked" "kernel_frame_align_wide.lap -O2 --checked" \
              "kernel_syscall_xmm.lap -O0" "kernel_syscall_xmm.lap -O2" \
              "kernel_syscall_xmm.lap -O0 --checked" "kernel_syscall_xmm.lap -O2 --checked" \
              "kernel_enum_method.lap -O0" "kernel_enum_method.lap -O2" \
              "kernel_enum_method.lap -O0 --checked" "kernel_enum_method.lap -O2 --checked" \
              "kernel_entry_address_ok.lap -O0" "kernel_entry_address_ok.lap -O2" \
              "kernel_entry_address_ok.lap -O0 --checked" "kernel_entry_address_ok.lap -O2 --checked" \
              "kernel_frame_parts_ok.lap -O0" "kernel_frame_parts_ok.lap -O2" \
              "kernel_frame_parts_ok.lap -O0 --checked" "kernel_frame_parts_ok.lap -O2 --checked" \
              "kernel_frame_int_part_ok.lap -O0" "kernel_frame_int_part_ok.lap -O2" \
              "kernel_frame_int_part_ok.lap -O0 --checked" "kernel_frame_int_part_ok.lap -O2 --checked" \
              "kernel_struct_store_expr.lap -O0" "kernel_struct_store_expr.lap -O2" \
              "kernel_struct_store_expr.lap -O0 --checked" "kernel_struct_store_expr.lap -O2 --checked" \
              "kernel_store_width.lap -O0" "kernel_store_width.lap -O2" \
              "kernel_store_width.lap -O0 --checked" "kernel_store_width.lap -O2 --checked" \
              "kernel_bits32_place.lap -O0" "kernel_bits32_place.lap -O2" \
              "kernel_bits32_place.lap -O0 --checked" "kernel_bits32_place.lap -O2 --checked" \
              "kernel_naked_param.lap -O0" "kernel_naked_param.lap -O2" \
              "kernel_naked_param.lap -O0 --checked" "kernel_naked_param.lap -O2 --checked" \
              "kernel_slot_width.lap -O0" "kernel_slot_width.lap -O2" \
              "kernel_slot_width.lap -O0 --checked" "kernel_slot_width.lap -O2 --checked" \
              "kernel_atomic32.lap -O0" "kernel_atomic32.lap -O2" \
              "kernel_atomic32.lap -O0 --checked" "kernel_atomic32.lap -O2 --checked" \
              "kernel_acc_rax_ok.lap -O0" "kernel_acc_rax_ok.lap -O2" \
              "kernel_acc_rax_ok.lap -O0 --checked" "kernel_acc_rax_ok.lap -O2 --checked" \
              "kernel_acc_named_ok.lap -O0" "kernel_acc_named_ok.lap -O2" \
              "kernel_acc_named_ok.lap -O0 --checked" "kernel_acc_named_ok.lap -O2 --checked" \
              "kernel_u64_ops.lap -O0" "kernel_u64_ops.lap -O2" \
              "kernel_u64_ops.lap -O0 --checked" "kernel_u64_ops.lap -O2 --checked" \
              "kernel_ptr_order.lap -O0" "kernel_ptr_order.lap -O2" \
              "kernel_ptr_order.lap -O0 --checked" "kernel_ptr_order.lap -O2 --checked" \
              "kernel_acc_loop_ok.lap -O0" "kernel_acc_loop_ok.lap -O2" \
              "kernel_acc_loop_ok.lap -O0 --checked" "kernel_acc_loop_ok.lap -O2 --checked" \
              "kernel_u64_unary.lap -O0" "kernel_u64_unary.lap -O2" \
              "kernel_u64_unary.lap -O0 --checked" "kernel_u64_unary.lap -O2 --checked" \
              "kernel_ptr_shift.lap -O0" "kernel_ptr_shift.lap -O2" \
              "kernel_ptr_shift.lap -O0 --checked" "kernel_ptr_shift.lap -O2 --checked" \
              "kernel_raw_div.lap -O0" "kernel_raw_div.lap -O2" \
              "kernel_raw_div.lap -O0 --checked" "kernel_raw_div.lap -O2 --checked" \
              "kernel_ptr_ops.lap -O0" "kernel_ptr_ops.lap -O2" \
              "kernel_ptr_ops.lap -O0 --checked" "kernel_ptr_ops.lap -O2 --checked" \
              "kernel_u64_bits32.lap -O0" "kernel_u64_bits32.lap -O2" \
              "kernel_u64_bits32.lap -O0 --checked" "kernel_u64_bits32.lap -O2 --checked" \
              "kernel_acc_builtins_ok.lap -O0" "kernel_acc_builtins_ok.lap -O2" \
              "kernel_acc_builtins_ok.lap -O0 --checked" "kernel_acc_builtins_ok.lap -O2 --checked" \
              "kernel_builtin_u32_bits32.lap -O0" "kernel_builtin_u32_bits32.lap -O2" \
              "kernel_builtin_u32_bits32.lap -O0 --checked" "kernel_builtin_u32_bits32.lap -O2 --checked" \
              "kernel_mod_pow2_wide.lap -O0" "kernel_mod_pow2_wide.lap -O2" \
              "kernel_mod_pow2_wide.lap -O0 --checked" "kernel_mod_pow2_wide.lap -O2 --checked" \
              "kernel_lit_ops_bits32.lap -O0" "kernel_lit_ops_bits32.lap -O2" \
              "kernel_lit_ops_bits32.lap -O0 --checked" "kernel_lit_ops_bits32.lap -O2 --checked" \
              "kernel_msr_bit63.lap -O0" "kernel_msr_bit63.lap -O2" \
              "kernel_msr_bit63.lap -O0 --checked" "kernel_msr_bit63.lap -O2 --checked" \
              "kernel_cr_bit63.lap -O0" "kernel_cr_bit63.lap -O2" \
              "kernel_cr_bit63.lap -O0 --checked" "kernel_cr_bit63.lap -O2 --checked" \
              "kernel_long_names.lap -O0" "kernel_long_names.lap -O2" \
              "kernel_long_names.lap -O0 --checked" "kernel_long_names.lap -O2 --checked" \
              "kernel_type_names.lap -O0" "kernel_type_names.lap -O2" \
              "kernel_type_names.lap -O0 --checked" "kernel_type_names.lap -O2 --checked"; do
      K=tests/memfix/${kb%% *}; build=${kb#* }
      # shellcheck disable=SC2086
      if ! ( cd "$WORK" && "$CC" $build --flat 0x8000 -o kern.bin "$ROOT/$K" 2>err.txt ); then
        bad "$K $build: $(cat "$WORK/err.txt")"; continue
      fi
      kernel_disk "$K $build" tests/usermode/boot.lap "$WORK/boot.bin" "$WORK/kern.bin" "$WORK/disk.img" \
        || { bad "$KERNEL_IMAGE_ERROR"; continue; }
      qemu_serial
      want=MEMOK
      case $K in tests/memfix/kernel_ud.lap|tests/memfix/kernel_arr2.lap) want=UD6OK ;; esac
      serial_check "$K $build" "$want"
    done
    # The AXE2 loader: the program's file goes to 0x100000, where the kernel reads it.
    K=tests/memfix/kernel_axe2_load.lap
    for prog in nodata bss_only; do
      for build in -O0 -O2 "-O0 --checked" "-O2 --checked"; do
        # shellcheck disable=SC2086
        if ! ( cd "$WORK" && "$CC" $build --flat 0x8000 -o kern.bin "$ROOT/$K" 2>err.txt &&
               "$CC" $build --flat 0x400000 --axe2 -o prog.axe "$ROOT/tests/axe2/$prog.lap" 2>>err.txt ); then
          bad "$K $prog $build: $(cat "$WORK/err.txt")"; continue
        fi
        kernel_disk "$K $build" tests/usermode/boot.lap "$WORK/boot.bin" "$WORK/kern.bin" "$WORK/disk.img" \
          || { bad "$KERNEL_IMAGE_ERROR"; continue; }
        qemu_serial -device loader,file="$WORK/prog.axe",addr=0x100000,force-raw=on
        serial_check "$K with tests/axe2/$prog.lap $build" MEMOK
      done
    done
  fi
elif [ "${CMP_REQUIRE:-0}" = 1 ]; then
  bad "CMP_REQUIRE=1 and qemu-system-x86_64 or perl is missing"
else
  echo "skip tests/memfix QEMU run: qemu-system-x86_64 or perl is not installed (CMP_REQUIRE=1 makes this an error)"
fi

echo "tests/memfix: $checks checks, $fails failed"
[ "$fails" = 0 ]
