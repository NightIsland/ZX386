; CPU reset test (load with +optrom=pmreset.rom): sets CR0.PE, as an EMS
; manager such as JEMMEX does, then resets through the 8042. A CPU whose reset
; leaves CR0 alone never gets back through the BIOS.
; nasm -f bin pmreset.asm -o pmr.bin && python3 ../../sw/sdrom/mkrom.py pmr.bin pmreset.rom
bits 16
org 0
        db 55h, 0AAh, 1
        jmp init
init:   push ds
        push ax
        push si
        push cs
        pop ds
        inc byte [cs:200h]          ; RAM at C8000: survives the reset
        cmp byte [cs:200h], 2
        jae .x
        mov si, m_set
        call puts
        cli
        mov eax, cr0
        or al, 1
        mov cr0, eax                ; PE on, real-mode descriptors still cached
        mov al, 0FEh                ; 8042 reset
        out 64h, al
        jmp $
.x:     mov eax, cr0
        mov si, m_ok
        test al, 1
        jz .p
        mov si, m_bad
.p:     call puts
        pop si
        pop ax
        pop ds
        retf
puts:   lodsb
        test al, al
        jz .e
        out 0E9h, al
        jmp puts
.e:     ret
m_set   db 'PMRESET: PE set, resetting', 10, 0
m_ok    db 'PMRESET: back through the BIOS, PE clear', 10, 0
m_bad   db 'PMRESET: back, but PE still set', 10, 0
