BITS 32
global _start
extern demo_main

section .text
_start:
    ; Align the loader's stack for the C call. The process exits explicitly.
    and esp, -16
    call demo_main
    mov ebx, eax
    mov eax, 5                  ; SYS_EXIT
    int 0x80
    ud2

section .note.GNU-stack noalloc noexec nowrite progbits
