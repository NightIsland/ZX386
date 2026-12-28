; BIOS write-protect test (load with +optrom=wptest.rom): writes to F000 and C000,
; checks the writes were dropped, resets through the 8042 and checks again.
; nasm -f bin wptest.asm -o wpt.bin && python3 ../../sw/sdrom/mkrom.py wpt.bin wptest.rom
bits 16
org 0
        db 55h, 0AAh, 1
        jmp init
init:   push ds
        push ax
        push si
        mov ax, 0F000h
        mov ds, ax
        mov al, [0FFF0h]
        not byte [0FFF0h]
        cmp al, [0FFF0h]
        push cs
        pop ds
        mov si, m_same
        je .p
        mov si, m_diff
.p:     call puts
        mov ax, 0C000h
        mov ds, ax
        mov al, [3]
        not byte [3]
        cmp al, [3]
        push cs
        pop ds
        mov si, m_same
        je .q
        mov si, m_diff
.q:     call puts
        inc byte [cs:200h]
        cmp byte [cs:200h], 2      ; RAM at C8000: survives the reset
        jae .x
        mov al, 0FEh                ; 8042 reset
        out 64h, al
        jmp $
.x:     pop si
        pop ax
        pop ds
        retf
puts:   lodsb
        test al, al
        jz .e
        out 0E9h, al
        jmp puts
.e:     ret
count   db 0
m_same  db 'WPTEST: write dropped', 10, 0
m_diff  db 'WPTEST: WRITE WENT THROUGH', 10, 0
