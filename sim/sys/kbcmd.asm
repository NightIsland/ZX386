; Keyboard command test (load with +optrom=kbcmd.rom): sends LED (ED 02), ID (F2),
; echo (EE) and reset (FF) to the Next keyboard and prints its replies.
; nasm -f bin kbcmd.asm -o kbc.bin && python3 ../../sw/sdrom/mkrom.py kbc.bin kbcmd.rom
bits 16
org 0
        db 55h, 0AAh, 1
        jmp init
init:   pushad
        push ds
        push cs
        pop ds
        cli
        mov si, cmds
.c:     lodsb
        cmp al, 0FFh
        jne .s
        cmp byte [si], 0
        je .done
.s:     mov ah, al
        mov al, '>'
        call putc
        mov al, ah
        call hex
        call wib
        mov al, ah
        out 60h, al
        lodsb                   ; replies expected
        mov cl, al
.r:     call rdb
        jc .to
        push ax
        mov al, ' '
        call putc
        pop ax
        call hex
        dec cl
        jnz .r
        jmp .n
.to:    mov si, m_to
        call puts
        jmp .done
.n:     mov al, 10
        call putc
        jmp .c
.done:  mov si, m_end
        call puts
        sti
        pop ds
        popad
        retf
wib:    in al, 64h
        test al, 2
        jnz wib
        ret
rdb:    mov dx, 0                ; about 3.5M polls, ~ a few hundred ms
        mov bx, 60
.l:     in al, 64h
        test al, 1
        jnz .g
        dec dx
        jnz .l
        dec bx
        jnz .l
        stc
        ret
.g:     in al, 60h
        clc
        ret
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
cmds    db 0EDh,1, 02h,1, 0F2h,3, 0EEh,1, 0FFh,2, 0FFh,0
m_to    db ' TIMEOUT', 10, 0
m_end   db 'KBCMD: done', 10, 0
