// Classification of one line of the assembly the code generator emits.
#include "x64.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int ident_char(int c) { return isalnum(c) || c == '_' || c == '.' || c == '$' || c == '@' || c == '#' || c == '~'; }

static char* trim(char* s) {
    while (*s && isspace((unsigned char)*s)) s++;
    char* e = s + strlen(s);
    while (e > s && isspace((unsigned char)e[-1])) *--e = 0;
    return s;
}

static int is_directive_word(const char* w) {
    static const char* const D[] = {"section", "segment", "global", "extern", "align", "alignb", "db", "dw", "dd",
        "dq", "resb", "resw", "resd", "resq", "times", "equ", "bits", "default", "org", "incbin", "use64",
        "use32", "use16", "%define", "%macro", "%endmacro", "%include", "%if", "%endif", "%assign", NULL};
    for (int i = 0; D[i]; i++) if (!strcmp(w, D[i])) return 1;
    return 0;
}

// The label and the name of an `equ` are left in the line (a NUL ends each),
// so they may be of any length.
void x64_classify(char* line, XLine* out) {
    memset(out, 0, sizeof *out);
    out->label = out->name = "";
    char* nl = strpbrk(line, "\r\n");
    if (nl) *nl = 0;
    char* p = line;
    while (isspace((unsigned char)*p)) p++;
    if (!*p) { out->kind = XL_BLANK; return; }
    if (*p == ';') { out->kind = XL_COMMENT; return; }
    char* q = p;
    while (ident_char((unsigned char)*q)) q++;
    if (*q == ':' && q > p) {
        int esc = x64_escaped(p);
        out->has_label = 1;
        *q = 0;
        out->label = p + esc;
        p = q + 1;
        while (isspace((unsigned char)*p)) p++;
        if (!*p || *p == ';') { out->kind = XL_LABEL; return; }
    }
    // The first word: a directive is one of a few short words, so 127 bytes tell it.
    char w[128];
    int i = 0, n = 0;
    while (p[n] && !isspace((unsigned char)p[n])) { if (i < 127) w[i++] = p[n]; n++; }
    w[i] = 0;
    char* r = p + n;
    while (isspace((unsigned char)*r)) r++;
    if (!strncmp(r, "equ", 3) && isspace((unsigned char)r[3])) {
        out->kind = XL_EQU;
        p[n] = 0;
        out->name = p + x64_escaped(p);
        char* v = r + 3;
        char* sc = strchr(v, ';');
        if (sc) *sc = 0;
        out->val = strtoll(trim(v), NULL, 0);
        snprintf(out->dir, sizeof out->dir, "equ");
        return;
    }
    if (is_directive_word(w)) {
        out->kind = XL_DIRECTIVE;
        if (!strcmp(w, "section") || !strcmp(w, "segment")) {
            char* sc = strchr(r, ';');
            if (sc) *sc = 0;
            snprintf(out->dir, sizeof out->dir, "section %.23s", trim(r));
        } else snprintf(out->dir, sizeof out->dir, "%.31s", w);
        return;
    }
    char* sc = strchr(p, ';');
    if (sc) *sc = 0;
    out->kind = XL_INSN;
    out->text = trim(p);
}
