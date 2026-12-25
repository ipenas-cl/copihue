// One-and-a-half-pass assembler for the NASM text copihue emits in hosted mode.
//
// Second and third pieces of the native back end (docs/DESIGN_NATIVE.md, M2 and
// M3). It reads a whole program, resolves labels and relaxes jumps (rel8 when
// it fits, rel32 when not, as nasm does), lays out .data, .rodata and .bss, and
// returns the bytes of every section plus the relocations that remain, with the
// same symbols and addends as `nasm -f elf64`. Also returns the symbol table
// (which labels exist, which are `global`, their final offsets); elf.c (M4)
// uses it to find `_start` and to patch relocations with final addresses.
// `$` in an instruction is the address where it starts (0.45.52); it has no
// symbol of its own in the table, as in nasm.
#ifndef COPIHUE_ASM_H
#define COPIHUE_ASM_H

#include <stddef.h>
#include <stdint.h>

#include "x64.h"

enum { ASM_SEC_TEXT, ASM_SEC_DATA, ASM_SEC_BSS, ASM_SEC_RODATA, ASM_NSEC };

// A relocation left in a section (the field lives in `in`). The target is a
// section symbol (".text", ".data", ".rodata", ".bss", as nasm does for every
// label defined in the file, `global` or not) and addend includes the label's
// offset in that section; `sec` says which. `sym` is the section name.
typedef struct {
    int in;             // ASM_SEC_* holding the field
    int off;            // byte offset in that section of the field
    int type;           // XR_*
    char* sym;          // allocated (any length); asm_free frees it
    int64_t addend;
    int sec;            // ASM_SEC_* of the target, or ASM_SEC_UNDEF for a name declared `extern` (sym is that name)
} AsmReloc;

#define ASM_SEC_UNDEF (-1)

// One branch to a label, in .text order (for diagnostics).
typedef struct {
    int line;           // source line
    long addr;          // offset in .text
    int islong;
    int is_call;
} AsmBranch;

// One section of the output. bytes is NULL for .bss (size only); a
// section the program never names has size 0 and present = 0.
typedef struct {
    uint8_t* bytes;
    size_t size;
    int present;        // the program has a `section` line for it (or it is .text)
    int align;          // section alignment: nasm's default (.text 16, others 4) raised by the largest `align N`
    AsmReloc* rel;
    size_t nrel;
} AsmSection;

// A label of the program (every label, `global` or not; local labels are
// `parent.child`). `off` is the final offset in its section, after jump
// relaxation. Sorted by section, then offset, then name.
typedef struct {
    char* name;
    int sec;            // ASM_SEC_*
    long off;
    int global;         // named by a `global` line
    int line;           // source line of the definition
} AsmSym;

typedef struct {
    AsmSection sec[ASM_NSEC];
    AsmSym* sym;
    size_t nsym;
    char** ext;         // names declared `extern`, in declaration order (a relocatable object lists them as undefined)
    size_t next;
    AsmBranch* br;
    size_t nbr;
    // Branches to a label, after relaxation.
    long jmp_short, jmp_long, jcc_short, jcc_long, calls;
    long long_fits;     // long jmp/jcc whose final displacement would fit rel8 (grow-only leaves them long)
    long relax_rounds;  // layout passes until nothing grew
} AsmOut;

// Assemble NUL-terminated text. Returns 0 on success. On failure returns -1
// and writes "line N: reason" into err; out holds nothing to free.
int asm_assemble(const char* src, AsmOut* out, char* err, size_t errsz);

// The same for a relocatable object (-c): a `global` of a name the text does not
// define is dropped, as nasm does, instead of being an error.
// In both, out->ext lists the `extern` names some code or data uses (nasm leaves
// an unused one out); an executable has nothing to link them with, so elf.c
// refuses a relocation against one.
int asm_assemble_obj(const char* src, AsmOut* out, char* err, size_t errsz);
void asm_free(AsmOut* out);

// A flat binary as `nasm -f bin` writes it, for a --flat image of 64-bit code (0.45.50): the text
// must say `bits 64` before its first instruction (16 and 32 are refused: those images stay with
// nasm), `org` the load address, and may say `default abs`/`default rel` and `section .data|.bss
// align=N`. .text is at org; .data follows it, and .bss follows .data, each at a multiple of its
// alignment (that of `align=` or of its largest `align N`, else 4). The file is .text, the zeros up
// to .data and .data (none of it when .data is empty); .bss is not in it. Every relocation of the
// object is applied with those addresses. Returns 0 and the image in *img (malloc'd, *len bytes);
// on failure -1 and "line N: reason" in err, also when an address does not fit its field (nasm
// would warn and cut it) or the text has .rodata, an extern or another section.
int asm_assemble_flat(const char* src, uint8_t** img, size_t* len, char* err, size_t errsz);

// The map nasm -f bin writes with [map all] for that image (0.45.51), for --sizes, --elf, --axe1,
// --axe2 and --pe-efi: the origin; each section's address and length (.text always, .data and .bss
// when the text has a `section` line for them, also empty); and every label with its section and
// address, the labels of a section in the order they are defined (nasm's order: by address, and at
// one address by line). .rodata is refused, so it is never present.
typedef struct {
    char* name;         // allocated; local labels are `parent.child`
    int sec;            // ASM_SEC_TEXT, ASM_SEC_DATA or ASM_SEC_BSS
    uint64_t addr;
} AsmFlatSym;

typedef struct {
    uint64_t org;
    int present[ASM_NSEC];
    uint64_t addr[ASM_NSEC];
    size_t size[ASM_NSEC];
    AsmFlatSym* sym;    // by section (.text, .data, .bss), then in definition order
    size_t nsym;
} AsmFlatMap;

// asm_assemble_flat that also fills *map (when map is not NULL); asm_flat_map_free frees it.
int asm_assemble_flat_map(const char* src, uint8_t** img, size_t* len, AsmFlatMap* map, char* err, size_t errsz);
void asm_flat_map_free(AsmFlatMap* map);

// The label `name` (a `global` or not), or NULL.
const AsmSym* asm_find_sym(const AsmOut* out, const char* name);

#endif
