; INT 16h IF test (load with +optrom2=if16.rom next to the disk ROM): calls
; INT 16h AH=01h with interrupts off and reports IF afterwards.
; nasm -f bin if16.asm -o if16.bin && python3 ../../sw/sdrom/mkrom.py if16.bin if16.rom
bits 16
org 0
        db 55h, 0AAh, 1
        jmp init
init:   push ax
        push si
        push ds
        push cs
        pop ds
        cli
        mov ah, 01h
        int 16h
        pushf
        pop ax
        sti
        mov si, m_on
        test ah, 2
        jnz .p
        mov si, m_off
.p:     lodsb
        test al, al
        jz .x
        out 0E9h, al
        jmp .p
.x:     pop ds
        pop si
        pop ax
        retf
m_on    db 'IF16: interrupts on after INT 16h AH=01h', 10, 0
m_off   db 'IF16: interrupts still off', 10, 0
