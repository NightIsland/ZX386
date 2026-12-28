; MWFIX: stops MechWarrior (1989) drawing its view over the cockpit frame on
; fast PCs. GPLv3, part of ZX386.
;
; In a mission the game draws on a hidden page and swaps pages by writing the
; VGA start address, which takes effect at the next vertical retrace. It then
; draws on the other page at once, while that is still on the screen. Its page
; swap routine can wait for the retrace, but all three calls pass 0 ("don't
; wait"). This changes the argument to 1: sub ax,ax (2B C0) -> mov al,1 (B0 01).
;
; Run it in the game's directory: MWFIX patches BTECH.EXE, MWFIX /U undoes it.
; Knows the versions of 3 Nov 1989 (174,267 bytes) and 22 Jan 1990 (174,533).
; Nothing is written unless all three places hold what is expected.
; Build: nasm -f bin mwfix.asm -o MWFIX.COM
bits 16
cpu 8086
org 100h
start:      cld
            mov si, 81h                     ; /U or /u: undo
.arg:       lodsb
            cmp al, 13
            je .args
            and al, 0DFh
            cmp al, 'U'
            jne .arg
            mov word [new], 0C02Bh
            mov word [msg], m_undone
.args:      mov dx, name
            mov ax, 3D02h                   ; open read/write
            int 21h
            mov dx, m_open
            jc fail
            mov [handle], ax
            mov bx, ax
            xor cx, cx
            xor dx, dx
            mov ax, 4202h                   ; DX:AX = size
            int 21h
            jc badf
            cmp dx, 2
            jne badf
            mov si, places_89
            cmp ax, 174267 - 131072
            je .size
            mov si, places_90
            cmp ax, 174533 - 131072
            jne badf
.size:      mov [places], si
            mov bp, 3                       ; check all three first
.check:     call seek
            jc badf
            mov dx, buf
            mov cx, 6
            mov ah, 3Fh
            int 21h
            jc badf
            cmp ax, cx
            jne badf
            cmp word [buf + 2], 9A50h       ; push ax / call far
            jne badf
            cmp word [buf + 4], 045Dh       ; ... :045D, the page swap
            jne badf
            cmp word [buf], 0C02Bh
            je .next
            cmp word [buf], 01B0h
            jne badf
.next:      dec bp
            jnz .check
            mov si, [places]
            mov bp, 3
.write:     call seek
            jc werr
            mov dx, new
            mov cx, 2
            mov ah, 40h
            int 21h
            jc werr
            cmp ax, cx
            jne werr
            dec bp
            jnz .write
            mov ah, 3Eh
            int 21h
            jc werr
            mov dx, [msg]
            mov ah, 9
            int 21h
            mov ax, 4C00h
            int 21h
badf:       mov dx, m_bad
            jmp short fail
werr:       mov dx, m_write
fail:       mov ah, 9
            int 21h
            mov ax, 4C01h
            int 21h
; next place in the list at SI
seek:       lodsw
            mov dx, ax
            lodsw
            mov cx, ax
            mov ax, 4200h
            mov bx, [handle]
            int 21h
            ret

places_89:  dd 6D0h, 166Bh, 1048Ah
places_90:  dd 73Ah, 172Fh, 105B0h
new:        dw 01B0h
msg:        dw m_done
name:       db 'BTECH.EXE', 0
m_done:     db 'MechWarrior now waits for the screen before it redraws.', 13, 10
            db 'MWFIX /U undoes this.', 13, 10, '$'
m_undone:   db 'MechWarrior is back to how it was.', 13, 10, '$'
m_open:     db 'BTECH.EXE not found (or read-only): run MWFIX in the MechWarrior directory.', 13, 10, '$'
m_bad:      db "This BTECH.EXE isn't a version MWFIX knows. Nothing was changed.", 13, 10, '$'
m_write:    db 'Could not write to BTECH.EXE: check it with MWFIX again.', 13, 10, '$'
handle      equ $
places      equ $ + 2
buf         equ $ + 4
