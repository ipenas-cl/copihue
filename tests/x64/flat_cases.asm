; Flat binaries: compiler/native/asm.c (asm_assemble_flat) against nasm -f bin (tests/x64/test_flat.c).
; Each block starts with a line of ';---', a space and its name; with 'refuse' before the name it is one
; that the built-in assembler leaves to nasm.
;--- basic
bits 64
org 0x10000
default abs
section .data
d: dq x
e: dd 7
section .bss
b: resb 1
section .text
x: nop
    mov rax, b
    mov eax, [d]
    mov [e], ecx
    lea rbx, [b+1]
    mov rcx, [rbx+8]
    ret
;--- aligned
bits 64
org 0x200000
default abs
section .data align=64
d: db 1
    align 16
d2: dq d2
section .bss align=4096
b: resq 3
    align 4096, resb 1
big: resb 8192
section .bss
tail: resb 1
section .text
start:
    mov rax, big
    mov rbx, tail
    mov rcx, d2
pad:
    align 4096, db 0
end:
;--- empty_data
bits 64
org 0x8000
default abs
section .data
section .bss
b: resb 16
section .text
    mov rax, b
    hlt
;--- no_data
bits 64
org 0x8000
default abs
section .bss
b: resb 16
section .text
    mov qword [b], 3
    hlt
;--- small_align
bits 64
org 0x1000
default abs
section .data
d: db 1
    align 2
e: db 2
section .bss
b: resb 1
    align 8, resb 1
c: resb 1
section .text
    nop
    mov rax, c
;--- default_rel
bits 64
org 0x400000
default rel
section .data
d: dq 5
section .bss
b: resq 1
section .text
f:
    mov rax, [d]
    mov [b], rax
    lea rcx, [f]
    lea rdx, [rel b]
    mov rsi, [abs d]
    mov rdi, [rax+8]
    ret
;--- jumps
bits 64
org 0x100000
default abs
section .text
top:
    jmp near_lbl
    times 100 db 0x90
near_lbl:
    jz top
    call far_lbl
    jne far_lbl
    times 200 db 0x90
far_lbl:
    jmp top
    call top
    ret
;--- reopened
bits 64
org 0x30000
default abs
section .data
a: dq 1
section .bss
b: resq 1
section .text
f: mov rax, [a]
section .data
c: dq f
section .bss
e: resb 3
section .text
    mov rbx, e
    ret
section .data
z: dq z
;--- kernel_half
bits 64
org 0xFFFFFFFF80400000
default abs
section .data
p: dq k
q: dq kb + 8
section .bss align=4096
kb: resb 4096
section .text
k:
    mov rax, kb
    mov rbx, [p]
    mov qword [kb+16], 1
    lea rcx, [q]
    push qword [p]
    cmp rax, [rbx+kb]
    ret
;--- equ
bits 64
org 0x8000
default abs
F_A equ 80
F_B equ 0x1000
section .data
d: dq F_B
section .text
    sub rsp, F_A
    mov rax, [rbp-F_A]
    mov rcx, F_B
    add rsp, F_A
    ret
;--- system
bits 64
org 0x100000
default abs
section .data
gdtr: dw 23
    dq gdt
gdt: dq 0, 0x00209A0000000000, 0x0000920000000000
section .text
    lgdt [gdtr]
    mov rax, gdtr
    lidt [rax]
    mov cr3, rax
    mov rax, cr2
    mov ax, 0x10
    mov ds, ax
    mov dx, 0x3F8
    out dx, al
    in al, dx
    invlpg [rax]
    wrmsr
    rdmsr
    iretq
;--- map_ties
bits 64
org 0x400000
default abs
section .text
f:
.L9:
.L10:
    nop
b:
a:
z:
    mov rax, q
y:
section .data
q: db 0
p: dq y
;--- map_bss_first
bits 64
org 0x400000
default abs
section .bss
b: resb 4
section .text
_start:
    mov rax, c
section .bss
c: resb 4
section .data
d: dd 1
;--- map_empty
bits 64
org 0x1000
default abs
section .data
section .bss
section .text
_start:
    nop
;--- map_empty_text
bits 64
org 0x1000
default abs
section .data
d: db 1
section .text
;--- here
bits 64
org 0x401000
default abs
section .text
_start:
    lea rax, [rel $]
    jmp $
    mov rax, $
    lea rbx, [rel $+16]
    call where
where:
    lea rcx, [rel $-5]
    mov edx, $
    jne $
    ret
;--- here_rel
bits 64
org 0x10000
default rel
section .data
d: dq 1
section .text
f:
    lea rax, [$]
    mov rbx, [d]
.L1:
    jmp short $
    mov qword [$+64], 0
    jmp .L1
    ret
;--- refuse here_start
bits 64
org 0x8000
default abs
section .text
    mov rax, $$
    ret
;--- refuse here_data
bits 64
org 0x8000
default abs
section .data
d: dq $
section .text
    ret
;--- refuse bits32
bits 32
org 0x8000
section .text
    mov eax, 1
;--- refuse no_bits
org 0x7C00
section .text
    mov ax, 1
;--- refuse vstart
bits 64
org 0x8000
default abs
section .data vstart=0x5000 align=1
d: dq 1
section .text
    mov rax, [d]
;--- refuse dd_high
bits 64
org 0xFFFFFFFF80000000
default abs
section .data
d: dd x
section .text
x: ret
;--- refuse rodata
bits 64
org 0x8000
default abs
section .rodata
r: db 1
section .text
    mov rax, r
;--- refuse named_section
bits 64
org 0x8000
default abs
section .tail
t: db 1
section .text
    ret
;--- refuse no_org
bits 64
default abs
section .text
    ret
;--- refuse movsxd_regs
bits 64
org 0x8000
default abs
section .text
    movsxd rax, eax
    ret
;--- refuse xchg_regs
bits 64
org 0x8000
default abs
section .text
    xchg rbx, rcx
    ret
;--- refuse map
bits 64
org 0x8000
default abs
section .text
    ret
[map symbols output.map]
