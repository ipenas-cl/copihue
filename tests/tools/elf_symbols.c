// Prints the name of every symbol of the .symtab of an ELF64 file, one per
// line, read whole from its .strtab (a name that runs past the end of the
// .strtab is an error). tests/x64/run_flat.sh checks with it that the long
// names of a `copihue --flat ADDR --elf` image reach the ELF intact.
//
//   elf_symbols file.elf
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint8_t* g_d;
static size_t g_len;

static void fail(const char* what) {
    fprintf(stderr, "elf_symbols: %s\n", what);
    exit(1);
}

static uint64_t rd(size_t off, int n) {
    uint64_t v = 0;
    if (off + (size_t)n > g_len) fail("read past the end of the file");
    for (int i = n - 1; i >= 0; i--) v = (v << 8) | g_d[off + (size_t)i];
    return v;
}

int main(int argc, char** argv) {
    FILE* f;
    long len;
    if (argc != 2) { fprintf(stderr, "usage: elf_symbols file.elf\n"); return 2; }
    f = fopen(argv[1], "rb");
    if (!f) { fprintf(stderr, "cannot read %s\n", argv[1]); return 2; }
    fseek(f, 0, SEEK_END);
    len = ftell(f);
    fseek(f, 0, SEEK_SET);
    g_d = malloc((size_t)len + 1);
    if (!g_d || fread(g_d, 1, (size_t)len, f) != (size_t)len) { fprintf(stderr, "cannot read %s\n", argv[1]); return 2; }
    fclose(f);
    g_len = (size_t)len;

    if (g_len < 64 || memcmp(g_d, "\x7f" "ELF", 4) != 0 || g_d[4] != 2) fail("not an ELF64 file");
    uint64_t shoff = rd(40, 8);
    unsigned shnum = (unsigned)rd(60, 2);
    int found = 0;
    for (unsigned i = 0; i < shnum; i++) {
        size_t sh = (size_t)(shoff + (uint64_t)i * 64);
        if (rd(sh + 4, 4) != 2) continue;                    // SHT_SYMTAB
        uint64_t off = rd(sh + 24, 8), size = rd(sh + 32, 8);
        unsigned link = (unsigned)rd(sh + 40, 4);
        if (link >= shnum) fail("the .symtab links past the section headers");
        size_t st = (size_t)(shoff + (uint64_t)link * 64);
        uint64_t stroff = rd(st + 24, 8), strsize = rd(st + 32, 8);
        if (stroff + strsize > g_len) fail("the .strtab runs past the end of the file");
        found = 1;
        for (uint64_t k = 0; k < size / 24; k++) {
            uint64_t nm = rd((size_t)(off + k * 24), 4);
            if (nm == 0) continue;
            if (nm >= strsize) fail("a name starts past the end of the .strtab");
            const uint8_t* s = g_d + stroff + nm;
            const uint8_t* z = memchr(s, 0, (size_t)(strsize - nm));
            if (!z) fail("a name runs past the end of the .strtab");
            printf("%.*s\n", (int)(z - s), (const char*)s);
        }
    }
    if (!found) fail("no .symtab");
    return 0;
}
