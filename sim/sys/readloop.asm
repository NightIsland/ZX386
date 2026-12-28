; Boot sector for sdswitch.sh: reads block 1 of its disk over and over with
; INT 13h and checks it. Prints a line every 16 reads ("READLOOP ok nnnn") and
; "READLOOP BAD" (then stops) if one fails, so a run shows that the disk still
; works after the NMI menu has looked at the other card.
bits 16
cpu 386
org 7C00h

start:      xor ax, ax
            mov ds, ax
            mov es, ax
            mov ss, ax
            mov sp, 7C00h
            sti
            cld
            mov ax, 0201h                   ; block 1, to compare with
            mov cx, 0002h
            mov dx, 0080h
            mov bx, block1
            int 13h
            jc bad
            cmp dword [block1], 'LOOP'
            jne bad
            xor bp, bp
.loop:      mov di, 8000h                   ; so that old data can't pass
            mov cx, 256
            xor ax, ax
            rep stosw
            mov ax, 0201h
            mov cx, 0002h
            mov dx, 0080h
            mov bx, 8000h
            int 13h
            jc bad
            mov si, 8000h
            mov di, block1
            mov cx, 256
            repe cmpsw
            jne bad
            inc bp
            test bp, 15
            jnz .loop
            mov si, m_ok
            call puts
            mov cx, 4
.hex:       rol bp, 4
            mov ax, bp
            and al, 15
            add al, '0'
            cmp al, '9'
            jbe .p
            add al, 7
.p:         out 0E9h, al
            loop .hex
            mov al, 10
            out 0E9h, al
            jmp .loop
bad:        mov si, m_bad
            call puts
            jmp $
puts:       lodsb
            test al, al
            jz .x
            out 0E9h, al
            jmp puts
.x:         ret
m_ok:       db 'READLOOP ok ', 0
m_bad:      db 'READLOOP BAD', 10, 0
            times 510 - ($ - $$) db 0
            dw 0AA55h
block1:     db 'LOOP'
            times 508 db 5Ah
