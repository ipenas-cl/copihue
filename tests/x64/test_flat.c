// Flat binaries of compiler/native/asm.c (asm_assemble_flat) against `nasm -f bin`, byte for byte.
//
//   test_flat WORKDIR FILE.asm
//
// FILE holds programs split by lines `;--- name`. Each one is assembled by asm_assemble_flat and by
// nasm -f bin; the two images must be the same bytes. A block whose line is `;--- refuse name` must be
// refused by asm_assemble_flat (the compiler then leaves the image to nasm); nasm is not asked. Exit
// status 1 when an image differs, an accepted block is refused, or a refused one is accepted.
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

static int run_block(const char* work, const char* name, int refuse, const char* text) {
    uint8_t* img = NULL;
    size_t n = 0;
    char err[256] = "";
    int r = asm_assemble_flat(text, &img, &n, err, sizeof err);
    if (refuse) {
        free(img);
        if (r == 0) { printf("FAIL  %s: accepted, but it should be left to nasm\n", name); return 1; }
        printf("ok    %s: refused (%s)\n", name, err);
        return 0;
    }
    if (r != 0) { printf("FAIL  %s: refused (%s)\n", name, err); return 1; }
    char asmp[512], binp[512], cmd[1600];
    snprintf(asmp, sizeof asmp, "%s/flat_%s.asm", work, name);
    snprintf(binp, sizeof binp, "%s/flat_%s.bin", work, name);
    FILE* f = fopen(asmp, "w");
    if (!f) { perror(asmp); free(img); return 1; }
    fputs(text, f);
    fclose(f);
    snprintf(cmd, sizeof cmd, "nasm -f bin '%s' -o '%s' 2>'%s.err'", asmp, binp, asmp);
    if (system(cmd) != 0) { printf("FAIL  %s: nasm refuses it\n", name); free(img); return 1; }
    size_t m = 0;
    char* want = slurp(binp, &m);
    int same = want && m == n && !memcmp(want, img, n);
    if (same) printf("ok    %s: %zu bytes, equal to nasm\n", name, n);
    else {
        size_t k = 0;
        while (want && k < n && k < m && (uint8_t)want[k] == img[k]) k++;
        printf("FAIL  %s: %zu bytes, nasm %zu; first difference at offset %zu\n", name, n, m, k);
    }
    free(want);
    free(img);
    return !same;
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
