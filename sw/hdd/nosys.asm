; Boot sector that NEWDISK writes on a disk it formats. The disk has no DOS
; yet: say so, wait for a key, and let the BIOS try the next boot device.
; NEWDISK fills in the BPB (bytes 3-61).
bits 16
cpu 8086
org 7C00h
            jmp short start
            nop
            db 'ZX386   '              ; OEM name
            times 51 db 0
start:      cli
            xor ax, ax
            mov ss, ax
            mov sp, 7C00h
            mov ds, ax
            sti
            cld
            mov si, msg
.p:         lodsb
            test al, al
            jz .k
            mov ah, 0Eh
            mov bx, 7
            int 10h
            jmp .p
.k:         xor ah, ah
            int 16h
            int 19h
msg:        db 13, 10, 'This disk has no DOS on it yet. Boot your setup disk and', 13, 10
            db 'run SYS on this drive, or install a DOS onto it.', 13, 10
            db 'Press a key to try again.', 13, 10, 0
            times 510 - ($ - $$) db 0
            dw 0AA55h
