; Keyboard test option ROM for the system simulation (run.sh with +keytest):
; prints each key's INT 16h code (AH scan, AL character) until 'q'.
bits 16
cpu 386
org 0
            db 55h, 0AAh, 4
            jmp init
init:       pushad
            push ds
            push cs
            pop ds
            sti
            mov si, m_start
            call puts
.k:         xor ah, ah
            int 16h
            push ax
            mov si, m_key
            call puts
            mov al, ah
            call hex
            pop ax
            push ax
            call hex
            mov al, 13
            call putc
            mov al, 10
            call putc
            pop ax
            cmp al, 'q'
            jne .k
            mov si, m_end
            call puts
            pop ds
            popad
            retf
hex:        push ax
            shr al, 4
            call .d
            pop ax
            and al, 0Fh
.d:         add al, '0'
            cmp al, '9'
            jbe putc
            add al, 7
putc:       out 0E9h, al
            ret
puts:       lodsb
            test al, al
            jz .e
            call putc
            jmp puts
.e:         ret
m_start:    db 'KEYTEST: type', 13, 10, 0
m_key:      db 'KEY ', 0
m_end:      db 'KEYTEST: END', 13, 10, 0
            times 2047 - ($ - $$) db 0
            db 0
