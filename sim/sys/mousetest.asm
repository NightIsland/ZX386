; Mouse test option ROM for the system simulation (+ps2mouse, loaded with
; +optrom2=mousetest.rom at D0000): uses the BIOS PS/2 mouse services
; (INT 15h C2xx, as CTMOUSE does) and prints the first 4 packets.
; nasm -f bin mousetest.asm -o mt.bin && python3 ../../sw/sdrom/mkrom.py mt.bin mousetest.rom
bits 16
cpu 386
org 0
            db 55h, 0AAh, 4
            jmp init
init:       pushad
            push ds
            push es
            push cs
            pop ds
            sti
            mov si, m_start
            call puts
            mov ax, 0C205h                  ; initialise, 3-byte packets
            mov bh, 3
            int 15h
            call result
            mov ax, 0C207h                  ; handler
            push cs
            pop es
            mov bx, handler
            int 15h
            call result
            mov ax, 0C200h                  ; enable
            mov bh, 1
            int 15h
            call result
            xor ax, ax
            mov es, ax
            mov ebx, [es:46Ch]
            add ebx, 40                     ; ~2.2 s of machine time at most
.w:         cmp byte [cs:count], 4
            jae .ok
            cmp [es:46Ch], ebx
            jb .w
            mov si, m_fail
            call puts
            jmp .x
.ok:        mov si, m_ok
            call puts
.x:         mov ax, 0C200h                  ; disable
            mov bh, 0
            int 15h
            pop es
            pop ds
            popad
            retf

result:     pushf
            push ax
            mov si, m_res
            call puts
            mov al, ah
            call hex
            pop ax
            popf
            mov al, '0'
            adc al, 0
            call putc
            mov al, 10
            call putc
            ret

; far call: [sp+4] status, [sp+6] x, [sp+8] y, [sp+10] 0
handler:    push bp
            mov bp, sp
            push ax
            push si
            push ds
            push cs
            pop ds
            mov si, m_pkt
            call puts
            mov al, [bp + 12]
            call hex
            mov al, ' '
            call putc
            mov al, [bp + 10]
            call hex
            mov al, ' '
            call putc
            mov al, [bp + 8]
            call hex
            mov al, 10
            call putc
            inc byte [count]
            pop ds
            pop si
            pop ax
            pop bp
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
count:      db 0
m_start:    db 'MOUSETEST: start', 10, 0
m_res:      db 'MOUSETEST: AH=', 0
m_pkt:      db 'MOUSETEST: packet ', 0
m_ok:       db 'MOUSETEST: OK', 10, 0
m_fail:     db 'MOUSETEST: FAIL (no packets)', 10, 0
