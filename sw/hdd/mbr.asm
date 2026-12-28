; ZX386 master boot record for hard disk images made by mkhdd.py.
; Moves itself to 0000:0600, finds the active partition, reads its first
; block to 0000:7C00 (INT 13h 42h if the BIOS has it, else CHS 02h) and
; jumps there with DL = drive and DS:SI = the partition entry, as a PC MBR does.
bits 16
cpu 8086
org 0600h

start:      cli
            xor ax, ax
            mov ss, ax
            mov sp, 7C00h
            mov ds, ax
            mov es, ax
            sti
            cld
            mov si, 7C00h
            mov di, 0600h
            mov cx, 256
            rep movsw
            jmp 0:moved

moved:      mov [drive], dl
            mov si, table
            mov cx, 4
.find:      cmp byte [si], 80h
            je .found
            add si, 16
            loop .find
            mov si, m_noact
            jmp fail
.found:     mov [entry], si
            ; extended read if available
            mov ah, 41h
            mov bx, 55AAh
            mov dl, [drive]
            int 13h
            jc .chs
            cmp bx, 0AA55h
            jne .chs
            test cl, 1
            jz .chs
            mov si, [entry]
            mov ax, [si + 8]
            mov [dap + 8], ax
            mov ax, [si + 10]
            mov [dap + 10], ax
            mov si, dap
            mov ah, 42h
            mov dl, [drive]
            int 13h
            jnc .read
.chs:       mov si, [entry]
            mov dh, [si + 1]
            mov cx, [si + 2]
            mov dl, [drive]
            mov bx, 7C00h
            mov ax, 0201h
            int 13h
            jc .rderr
.read:      cmp word [7DFEh], 0AA55h
            jne .nosys
            mov si, [entry]
            mov dl, [drive]
            jmp 0:7C00h
.rderr:     mov si, m_read
            jmp fail
.nosys:     mov si, m_nosys
fail:       lodsb
            test al, al
            jz .halt
            mov ah, 0Eh
            mov bx, 7
            int 10h
            jmp fail
.halt:      hlt
            jmp .halt

m_noact:    db 'No active partition', 0
m_read:     db 'Disk read error', 0
m_nosys:    db 'No operating system on the partition', 0
drive:      db 0
entry:      dw 0
dap:        db 16, 0
            dw 1
            dw 7C00h, 0
            dd 0, 0

            times 446 - ($ - $$) db 0
table:      times 64 db 0
            dw 0AA55h
