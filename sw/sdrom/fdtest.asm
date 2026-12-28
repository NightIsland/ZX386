; Test floppy for the SD disk ROM (simulation): boot sector of a 1.44 MB
; FD.IMG. Checks INT 13h on A: (08h, CHS read of block 19 = CHS 0/1/2) and
; C: (block 100) from a floppy boot.
bits 16
cpu 386
org 7C00h
            jmp short start
            nop
            times 59 db 0                   ; room for a BPB
start:      xor ax, ax
            mov ds, ax
            mov es, ax
            mov ss, ax
            mov sp, 7C00h
            mov si, m_hello
            call puts
            cmp dl, 0
            jne fail
            mov ah, 08h
            xor dl, dl
            int 13h
            jc fail
            cmp bl, 4
            jne fail
            cmp cx, 4F12h                   ; 80 cylinders, 18 sectors
            jne fail
            cmp dh, 1
            jne fail
            push ds                         ; 08h returns ES:DI = parameter table
            pop es
            mov ax, 0201h                   ; block 19 = cylinder 0, head 1, sector 2
            mov cx, 0002h
            mov dx, 0100h
            mov bx, 1000h
            int 13h
            jc fail
            cmp dword [1000h], 'FD19'
            jne fail
            mov ax, 0201h                   ; C: block 100 = 0/1/38
            mov cx, 0026h
            mov dx, 0180h
            mov bx, 1000h
            int 13h
            jc fail
            cmp dword [1000h], 'SECT'
            jne fail
            mov si, m_ok
            call puts
            jmp $
fail:       mov si, m_fail
            call puts
            jmp $
puts:       lodsb
            test al, al
            jz .e
            out 0E9h, al
            mov ah, 0Eh
            mov bx, 7
            int 10h
            jmp puts
.e:         ret
m_hello:    db 'FDTEST: booted from A:', 13, 10, 0
m_ok:       db 'FDTEST: ALL OK', 13, 10, 0
m_fail:     db 'FDTEST: FAILED', 13, 10, 0
            times 510 - ($ - $$) db 0
            dw 0AA55h
