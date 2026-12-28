; Timer test (load with +optrom=pittest.rom): does what MechWarrior's music
; driver does: PIT channel 0 at 8x (36h, LSB 00, MSB 20h), its own INT 8 that
; chains to the BIOS every 8th tick, and an INT 1C counter. Prints the counts.
; nasm -f bin pittest.asm -o pit.bin && python3 ../../sw/sdrom/mkrom.py pit.bin pittest.rom
bits 16
org 0
        db 55h, 0AAh, 1
        jmp init
init:   pushad
        push ds
        push es
        xor ax, ax
        mov es, ax
        cli
        mov eax, [es:8 * 4]
        mov [cs:old8], eax
        mov eax, [es:1Ch * 4]
        mov [cs:old1c], eax
        mov word [es:8 * 4], int8
        mov [es:8 * 4 + 2], cs
        mov word [es:1Ch * 4], int1c
        mov [es:1Ch * 4 + 2], cs
        mov word [cs:n8], 0
        mov word [cs:n1c], 0
        mov byte [cs:acc], 0
        mov byte [cs:step], 20h
        mov al, 36h
        out 43h, al
        xor al, al
        out 40h, al
        mov al, 20h
        out 40h, al
        sti
        mov ecx, 3000000
        xor bx, bx
.w:     cmp word [cs:n1c], 12
        jae .ok
%ifdef STRESS
        mov al, 6                   ; latch channel 0 and read it
        out 43h, al
        in al, 40h
        in al, 40h
        inc bx
        test bx, 0FFFh              ; every 4096 loops: a new rate
        jnz .nr
        push bx
        shr bx, 12
        and bx, 7
        mov cl, [cs:shifts + bx]
        mov ah, 20h
        shr ah, cl
        cli
        mov [cs:step], ah
        mov al, 36h
        out 43h, al
        xor al, al
        out 40h, al
        mov al, ah
        out 40h, al
        sti
        pop bx
.nr:
%endif
        dec ecx
        jnz .w
.ok:    cli
        mov al, 36h
        out 43h, al
        xor al, al
        out 40h, al
        out 40h, al
        mov eax, [cs:old8]
        mov [es:8 * 4], eax
        mov eax, [cs:old1c]
        mov [es:1Ch * 4], eax
        sti
        push cs
        pop ds
        mov si, m1
        call puts
        mov ax, [n8]
        call hex4
        mov si, m2
        call puts
        mov ax, [n1c]
        call hex4
        mov al, 10
        call putc
        pop es
        pop ds
        popad
        retf
int8:   inc word [cs:n8]
        push ax
        mov al, [cs:step]
        add [cs:acc], al
        pop ax
        jc .chain
        push ax
        mov al, 20h
        out 20h, al
        pop ax
        iret
.chain: jmp far [cs:old8]
int1c:  inc word [cs:n1c]
        iret
hex4:   push ax
        mov al, ah
        call hex
        pop ax
hex:    push ax
        shr al, 4
        call nib
        pop ax
        and al, 0Fh
nib:    add al, '0'
        cmp al, '9'
        jbe putc
        add al, 7
putc:   push dx
        mov dx, 0E9h
        out dx, al
        pop dx
        ret
puts:   lodsb
        test al, al
        jz .e
        call putc
        jmp puts
.e:     ret
m1      db 'PITTEST: INT 8 ticks ', 0
m2      db ', INT 1C ticks ', 0
        align 4
old8    dd 0
old1c   dd 0
n8      dw 0
n1c     dw 0
acc     db 0
step    db 20h
shifts  db 0, 1, 2, 3, 4, 5, 2, 0
