// Flat binaries of compiler/native/asm.c (asm_assemble_flat) against `nasm -f bin`, byte for byte.
//
//   test_flat WORKDIR FILE.asm
//
// FILE holds programs split by lines `;--- name`. Each one is assembled by asm_assemble_flat_map and by
// nasm -f bin with [map all]; the two images must be the same bytes, and the map the same sections and
// labels, in the same order (0.45.51: what --sizes, --elf, --axe1, --axe2 and --pe-efi read). A block
// whose line is `;--- refuse name` must be refused (the compiler then leaves the image to nasm); nasm is
// not asked. Exit status 1 when an image or a map differs, an accepted block is refused, or a refused one
// is accepted.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../../compiler/native/asm.h"

static char* slurp(const char* path, size_t* n) {
    FILE* f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long len = ftell(f);
    fseek(f, 0, SEEK_SET);
    char* b = malloc((size_t)len + 1);
    *n = fread(b, 1, (size_t)len, f);
    b[*n] = 0;
    fclose(f);
    return b;
}

// The lines of nasm's [map all] that the compiler reads (--sizes, --elf, --axe1, --axe2, --pe-efi), and the
// same lines from asm_assemble_flat_map, one per section of the summary and one per label of a section:
// "sec NAME VSTART LENGTH CLASS" and "sym SECTION NAME ADDRESS". 0 when the map cannot be read.
static int nasm_map_lines(const char* path, char* out, size_t cap) {
    FILE* f = fopen(path, "r");
    char line[512], cur[128] = "";
    int state = 0;
    size_t at = 0;
    if (!f) return 0;
    out[0] = 0;
    while (fgets(line, sizeof line, f)) {
        unsigned long long a, b, c, d;
        char cls[32], nm[256];
        if (strstr(line, "Sections (summary)")) { state = 2; continue; }
        if (strstr(line, "Symbols")) { state = 3; continue; }
        if (!strncmp(line, "-- ", 3)) { state = 0; continue; }
        if (state == 2 && sscanf(line, "%llx %llx %llx %llx %31s %255s", &a, &b, &c, &d, cls, nm) == 6)
            at += (size_t)snprintf(out + at, cap - at, "sec %s %llX %llX %s\n", nm, a, d, cls);
        if (state == 3 && !strncmp(line, "---- ", 5)) {
            cur[0] = 0;
            if (!strstr(line, "No Section") && sscanf(line, "---- Section %127s", cur) != 1) cur[0] = 0;
            continue;
        }
        if (state == 3 && cur[0] && sscanf(line, "%llx %llx %255s", &a, &b, nm) == 3)
            at += (size_t)snprintf(out + at, cap - at, "sym %s %s %llX\n", cur, nm, b);
        if (at >= cap) break;
    }
    fclose(f);
    return at < cap;
}

static void own_map_lines(const AsmFlatMap* m, char* out, size_t cap) {
    static const char* names[ASM_NSEC] = { ".text", ".data", ".bss", ".rodata" };
    static const int order[3] = { ASM_SEC_TEXT, ASM_SEC_DATA, ASM_SEC_BSS };
    size_t at = 0;
    out[0] = 0;
    for (int i = 0; i < 3 && at < cap; i++)
        if (m->present[order[i]])
            at += (size_t)snprintf(out + at, cap - at, "sec %s %llX %llX %s\n", names[order[i]],
                                   (unsigned long long)m->addr[order[i]], (unsigned long long)m->size[order[i]],
                                   order[i] == ASM_SEC_BSS ? "nobits" : "progbits");
    for (int i = 0; i < 3 && at < cap; i++)
        for (size_t j = 0; j < m->nsym && at < cap; j++)
            if (m->sym[j].sec == order[i])
                at += (size_t)snprintf(out + at, cap - at, "sym %s %s %llX\n", names[order[i]], m->sym[j].name,
                                       (unsigned long long)m->sym[j].addr);
}

static int run_block(const char* work, const char* name, int refuse, const char* text) {
    uint8_t* img = NULL;
    size_t n = 0;
    char err[256] = "";
    AsmFlatMap map;
    int r = asm_assemble_flat_map(text, &img, &n, &map, err, sizeof err);
    if (refuse) {
        free(img);
        if (r == 0) { asm_flat_map_free(&map); printf("FAIL  %s: accepted, but it should be left to nasm\n", name); return 1; }
        printf("ok    %s: refused (%s)\n", name, err);
        return 0;
    }
    if (r != 0) { printf("FAIL  %s: refused (%s)\n", name, err); return 1; }
    char asmp[512], binp[512], mapp[512], cmd[1600];
    snprintf(asmp, sizeof asmp, "%s/flat_%s.asm", work, name);
    snprintf(binp, sizeof binp, "%s/flat_%s.bin", work, name);
    snprintf(mapp, sizeof mapp, "%s/flat_%s.map", work, name);
    FILE* f = fopen(asmp, "w");
    if (!f) { perror(asmp); free(img); asm_flat_map_free(&map); return 1; }
    fputs(text, f);
    fprintf(f, "\n[map all %s]\n", mapp);
    fclose(f);
    snprintf(cmd, sizeof cmd, "nasm -f bin '%s' -o '%s' 2>'%s.err'", asmp, binp, asmp);
    if (system(cmd) != 0) { printf("FAIL  %s: nasm refuses it\n", name); free(img); asm_flat_map_free(&map); return 1; }
    size_t m = 0;
    char* want = slurp(binp, &m);
    int same = want && m == n && !memcmp(want, img, n);
    static char wmap[1 << 16], gmap[1 << 16];
    int map_same = nasm_map_lines(mapp, wmap, sizeof wmap);
    own_map_lines(&map, gmap, sizeof gmap);
    map_same = map_same && !strcmp(wmap, gmap);
    if (same && map_same) printf("ok    %s: %zu bytes and the map, equal to nasm\n", name, n);
    else if (!same) {
        size_t k = 0;
        while (want && k < n && k < m && (uint8_t)want[k] == img[k]) k++;
        printf("FAIL  %s: %zu bytes, nasm %zu; first difference at offset %zu\n", name, n, m, k);
    } else printf("FAIL  %s: the map differs from nasm's\n--- nasm\n%s--- built-in\n%s", name, wmap, gmap);
    free(want);
    free(img);
    asm_flat_map_free(&map);
    return !(same && map_same);
}

int main(int argc, char** argv) {
    if (argc != 3) { fprintf(stderr, "usage: test_flat WORKDIR FILE.asm\n"); return 2; }
    size_t n;
    char* all = slurp(argv[2], &n);
    if (!all) { perror(argv[2]); return 2; }
    int bad = 0, blocks = 0;
    char* p = strstr(all, ";--- ");
    while (p) {
        char* eol = strchr(p, '\n');
        if (!eol) break;
        *eol = 0;
        char* head = p + 5;
        int refuse = !strncmp(head, "refuse ", 7);
        if (refuse) head += 7;
        char name[64];
        snprintf(name, sizeof name, "%s", head);
        char* body = eol + 1;
        char* next = strstr(body, ";--- ");
        if (next) next[-1] = 0;      // the newline before the next block
        bad += run_block(argv[1], name, refuse, body);
        blocks++;
        p = next;
    }
    printf("flat: %d programs, %d failed\n", blocks, bad);
    free(all);
    return bad ? 1 : 0;
}
