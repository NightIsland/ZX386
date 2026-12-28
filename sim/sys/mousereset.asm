; Mouse after a restart (+ps2mouse +ps2rate=200000, loaded with
; +optrom2=mousereset.rom beside the disk ROM): enables the PS/2 mouse, resets
; the PC through the 8042 while the mouse is still sending movement, and on the
; second start checks that the mouse works again. -DWAIT=n moves the reset,
; -DSOFT restarts without one.
; nasm -f bin -DWAIT=0 mousereset.asm -o t.bin && python3 ../../sw/sdrom/mkrom.py t.bin mousereset.rom
bits 16
cpu 386
org 0
%ifndef WAIT
%define WAIT 0
%endif
            db 55h, 0AAh, 1
init:       pushad
            push ds
            push es
            push cs
            pop ds
            sti
            mov ax, 0C205h
            mov bh, 3
            int 15h
            call result
            mov ax, 0C207h
            push cs
            pop es
            mov bx, handler
            int 15h
            call result
            mov ax, 9000h
            mov es, ax
            mov word [es:2], 0              ; packets seen
            mov ax, 0C200h
            mov bh, 1
            int 15h
            call result
            xor ax, ax
            mov fs, ax
            mov ebx, [fs:46Ch]
            add ebx, 10
.w:         cmp word [es:2], 3
            jae .got
            cmp [fs:46Ch], ebx
            jb .w
            mov al, 'F'                     ; no packets
            call putc
            jmp .end
.got:       cmp dword [es:4], 12345678h     ; second start?
            je .ok
            mov dword [es:4], 12345678h
            mov al, 'R'
            call putc
            mov al, 10
            call putc
            mov ecx, WAIT + 1
.d:         dec ecx
            jnz .d
            cli
%ifdef SOFT
            jmp 0F000h:0E05Bh               ; as the BIOS's Ctrl+Alt+Del: no hardware reset
%endif
            mov al, 0FEh                    ; reset, mouse still streaming
            out 64h, al
            jmp $
.ok:        mov al, 'K'
            call putc
.end:       mov al, 10
            call putc
            pop es
            pop ds
            popad
            retf
result:     mov al, 'C'                     ; C + status + carry
            pushf
            call putc
            mov al, ah
            add al, '0'
            call putc
            popf
            mov al, '0'
            adc al, 0
            call putc
            mov al, 10
putc:       out 0E9h, al
            ret
handler:    push ax
            push es
            mov ax, 9000h
            mov es, ax
            inc word [es:2]
            pop es
            pop ax
            retf
