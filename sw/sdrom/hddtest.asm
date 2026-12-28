; Test disk for the SD disk ROM (simulation): blocks 0-3 of a small test
; hdd.img. The boot sector loads blocks 1-3 and runs them. Prints over
; INT 10h and port E9, checks INT 13h functions 08h, 02h, 41h/42h, 03h and
; 48h against the patterns mksd.py put in the image.
bits 16
cpu 386
org 7C00h

drive       equ 500h
heads       equ 501h
spt         equ 502h
dap         equ 510h
params      equ 520h

start:      xor ax, ax
            mov ds, ax
            mov es, ax
            mov ss, ax
            mov sp, 7C00h
            mov [drive], dl
            mov ax, 0203h               ; blocks 1-3 (CHS 0/0/2) -> 7E00
            mov cx, 0002h
            xor dh, dh
            mov bx, 7E00h
            int 13h
            jc .f
            jmp main
.f:         mov al, '!'
            out 0E9h, al
            jmp $

            times 446 - ($ - $$) db 0
            ; one partition: type 06, CHS end 7/15/63 (16 heads, 63 sectors)
            db 80h, 0, 1, 0, 06h, 15, 63, 7
            dd 63, 8 * 16 * 63 - 63
            times 510 - ($ - $$) db 0
            dw 0AA55h

; ---- blocks 1-3, loaded at 7E00 by the boot sector
main:       mov dword [dap], 00010010h      ; size 16, 1 block
            mov dword [dap + 4], 1000h      ; 0000:1000
            mov dword [dap + 12], 0
            mov si, m_hello
            call puts

            ; geometry
            mov ah, 08h
            mov dl, [drive]
            int 13h
            jc fail
            mov al, dh
            inc al
            mov [heads], al
            and cl, 3Fh
            mov [spt], cl
            mov si, m_geo
            call puts
            movzx ax, byte [heads]
            call putdec
            mov al, '/'
            call putc
            movzx ax, byte [spt]
            call putdec
            call crlf

            ; CHS read of LBA 100: cylinder 0, head 100/63=1, sector 100%63+1
            mov ax, 100
            xor dx, dx
            movzx cx, byte [spt]
            div cx                      ; ax = track, dx = sector - 1
            inc dx
            mov cl, dl                  ; sector (cylinder 0)
            xor dx, dx
            movzx bx, byte [heads]
            div bx                      ; ax = cylinder, dx = head
            mov ch, al
            mov dh, dl
            mov dl, [drive]
            mov bx, 1000h
            mov ax, 0201h
            int 13h
            jc fail
            mov si, 1000h
            mov di, sig100
            call cmp9
            jne fail
            mov si, m_chs
            call puts

            ; extended read of LBA 101-102 (two sectors)
            mov ah, 41h
            mov bx, 55AAh
            mov dl, [drive]
            int 13h
            jc fail
            cmp bx, 0AA55h
            jne fail
            mov word [dap + 2], 2
            mov dword [dap + 8], 101
            mov si, dap
            mov ah, 42h
            mov dl, [drive]
            int 13h
            jc fail
            mov si, 1000h
            mov di, sig101
            call cmp9
            jne fail
            mov si, 1200h
            mov di, sig102
            call cmp9
            jne fail
            mov si, m_ext
            call puts

            ; write LBA 200 (CHS 0/3/12 with 16/63), read it back with 42h
            mov di, 9000h
            mov cx, 512
            xor al, al
.fill:      mov [di], al
            add al, 7
            inc di
            loop .fill
            mov ax, 200
            xor dx, dx
            movzx cx, byte [spt]
            div cx
            inc dx
            mov cl, dl
            xor dx, dx
            movzx bx, byte [heads]
            div bx
            mov ch, al
            mov dh, dl
            mov dl, [drive]
            mov bx, 9000h
            mov ax, 0301h
            int 13h
            jc fail
            mov word [dap + 2], 1
            mov dword [dap + 8], 200
            mov word [dap + 4], 0A000h
            mov si, dap
            mov ah, 42h
            mov dl, [drive]
            int 13h
            jc fail
            mov si, 9000h
            mov di, 0A000h
            mov cx, 512
            repe cmpsb
            jne fail
            mov si, m_wr
            call puts

            ; 48h
            mov si, params
            mov word [si], 1Ah
            mov ah, 48h
            mov dl, [drive]
            int 13h
            jc fail
            mov si, m_size
            call puts
            mov ax, [params + 16]
            call putdec
            call crlf

            mov si, m_ok
            call puts
            jmp $

fail:       mov si, m_fail
            call puts
            jmp $

cmp9:       mov cx, 9
            repe cmpsb
            ret

putc:       pusha
            mov dx, 0E9h
            out dx, al
            mov ah, 0Eh
            mov bx, 7
            int 10h
            popa
            ret
crlf:       mov al, 13
            call putc
            mov al, 10
            jmp putc
puts:       lodsb
            test al, al
            jz .e
            call putc
            jmp puts
.e:         ret
putdec:     pusha
            xor cx, cx
            mov bx, 10
.d:         xor dx, dx
            div bx
            push dx
            inc cx
            test ax, ax
            jnz .d
.p:         pop ax
            add al, '0'
            call putc
            loop .p
            popa
            ret

m_hello:    db 'T: boot C:', 13, 10, 0
m_geo:      db 'T: H/S ', 0
m_chs:      db 'T: CHS rd', 13, 10, 0
m_ext:      db 'T: ext rd', 13, 10, 0
m_wr:       db 'T: wr', 13, 10, 0
m_size:     db 'T: secs ', 0
m_ok:       db 'HDDTEST: ALL OK', 13, 10, 0
m_fail:     db 'HDDTEST: FAILED', 13, 10, 0
sig100:     db 'SECTOR100'
sig101:     db 'SECTOR101'
sig102:     db 'SECTOR102'

            times 2048 - ($ - $$) db 0
