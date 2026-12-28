; Sound Blaster test option ROM for the system simulation (load with
; +optrom=sbtest.rom, add +sbtrace to log every byte the DSP plays):
; DSP reset and version, a single-cycle DMA block, then auto-initialise
; blocks with IRQ 7, the way games drive an SB 2.0.
; nasm -f bin sbtest.asm -o sbt.bin && python3 ../../sw/sdrom/mkrom.py sbt.bin sbtest.rom
bits 16
cpu 386
org 0
SB          equ 220h
BUFSEG      equ 2000h                       ; buffer at 20000h (DMA page 2)
N1          equ 16                          ; single-cycle block
NB          equ 8                           ; auto-init block (buffer is 2 blocks)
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
            ; ---------------------------------------------- reset
            mov dx, SB + 6
            mov al, 1
            out dx, al
            mov cx, 20
.rw:        in al, 80h
            loop .rw
            xor al, al
            out dx, al
            call dsp_read
            jc fail
            cmp al, 0AAh
            jne fail
            mov al, 0E1h                    ; version
            call dsp_write
            call dsp_read
            jc fail
            mov ah, al
            call dsp_read
            jc fail
            cmp ax, 0201h
            jne fail
            mov si, m_ver
            call puts
            mov al, 0E0h                    ; identification: ~byte
            call dsp_write
            mov al, 5Ah
            call dsp_write
            call dsp_read
            cmp al, 0A5h
            jne fail
            ; ---------------------------------------------- buffer: i*3+1
            mov ax, BUFSEG
            mov es, ax
            xor di, di
            mov cx, 64
            mov al, 1
.f:         stosb
            add al, 3
            loop .f
            ; ---------------------------------------------- IRQ 7 handler
            xor ax, ax
            mov es, ax
            cli
            mov word [es:0Fh*4], irq7
            mov [es:0Fh*4+2], cs
            in al, 21h
            and al, 7Fh
            out 21h, al
            sti
            mov al, 0D1h                    ; speaker on
            call dsp_write
            mov al, 40h                     ; 256-240 = 16 us per sample
            call dsp_write
            mov al, 240
            call dsp_write
            ; ---------------------------------------------- single cycle
            mov bl, 49h                     ; single, increment, read, ch1
            mov cx, N1 - 1
            call dma_setup
            mov byte [irqs], 0
            mov al, 14h
            call dsp_write
            mov al, N1 - 1
            call dsp_write
            xor al, al
            call dsp_write
            mov bl, 1
            call wait_irqs
            jc fail
            in al, 08h                      ; DMA status: ch1 TC
            test al, 2
            jz fail
            mov si, m_single
            call puts
            ; ---------------------------------------------- auto-init
            mov bl, 59h                     ; auto-init, increment, read, ch1
            mov cx, 2 * NB - 1
            call dma_setup
            mov byte [irqs], 0
            mov al, 48h
            call dsp_write
            mov al, NB - 1
            call dsp_write
            xor al, al
            call dsp_write
            mov al, 1Ch
            call dsp_write
            mov bl, 3
            call wait_irqs
            jc fail
            mov al, 0DAh                    ; stop after this block
            call dsp_write
            mov bl, 4
            call wait_irqs
            jc fail
            ; nothing more must come
            mov cx, 0
.q:         in al, 80h
            loop .q
            cmp byte [irqs], 4
            jne fail
            mov si, m_ok
            call puts
            ; ---------------------------------------------- AdLib detection
            mov ax, 0460h                   ; reset timers
            call opl_w
            mov ax, 0480h
            call opl_w
            mov dx, 388h
            in al, dx
            mov bh, al                      ; s1
            mov ax, 02FFh                   ; timer 1 = FF (80 us)
            call opl_w
            mov ax, 0421h                   ; start timer 1
            call opl_w
            mov cx, 1000                    ; > 80 us
.t:         in al, dx
            loop .t
            mov bl, al                      ; s2
            mov ax, 0460h
            call opl_w
            mov ax, 0480h
            call opl_w
            and bx, 0E0E0h
            cmp bx, 00C0h
            jne fail
            mov si, m_opl
            call puts
            ; ---------------------------------------------- a note on channel 0
            mov si, note
.n:         lodsw
            test ax, ax
            jz .nd
            xchg al, ah
            call opl_w
            jmp .n
.nd:        mov si, m_note
            call puts
            jmp done
fail:       mov si, m_fail
            call puts
done:       in al, 21h
            or al, 80h
            out 21h, al
            pop es
            pop ds
            popad
            retf

; bl = mode, cx = count - 1; address 0000, page 2
dma_setup:  mov al, 5
            out 0Ah, al                     ; mask ch1
            out 0Ch, al                     ; flip-flop
            mov al, bl
            out 0Bh, al
            xor al, al
            out 02h, al
            out 02h, al
            mov al, 2
            out 83h, al
            mov al, cl
            out 03h, al
            mov al, ch
            out 03h, al
            mov al, 1
            out 0Ah, al                     ; unmask
            ret

; wait until [irqs] >= bl (CF set on timeout)
wait_irqs:  mov ecx, 2000000
.w:         cmp [cs:irqs], bl
            jae .ok
            dec ecx
            jnz .w
            stc
            ret
.ok:        clc
            ret

irq7:       push ax
            push dx
            mov dx, SB + 0Eh                ; acknowledge
            in al, dx
            inc byte [cs:irqs]
            mov al, '*'
            call putc
            mov al, 20h
            out 20h, al
            pop dx
            pop ax
            iret

dsp_write:  push dx
            push ax
            mov dx, SB + 0Ch
.w:         in al, dx
            test al, 80h
            jnz .w
            pop ax
            out dx, al
            pop dx
            ret

; al = byte, CF on timeout
dsp_read:   push dx
            push cx
            mov dx, SB + 0Eh
            mov cx, 1000
.w:         in al, dx
            test al, 80h
            jnz .r
            loop .w
            pop cx
            pop dx
            stc
            ret
.r:         mov dx, SB + 0Ah
            in al, dx
            pop cx
            pop dx
            clc
            ret

; ah = register, al = value
opl_w:      push dx
            push cx
            push ax
            mov dx, 388h
            mov al, ah
            out dx, al
            mov cx, 6
.a:         in al, dx
            loop .a
            pop ax
            inc dx
            out dx, al
            dec dx
            mov cx, 35
.d:         in al, dx
            loop .d
            pop cx
            pop dx
            ret

; register, value pairs (the AdLib programming guide's test note), 0 ends
note:       db 20h, 01h, 40h, 10h, 60h, 0F0h, 80h, 77h, 0A0h, 98h
            db 23h, 01h, 43h, 00h, 63h, 0F0h, 83h, 77h, 0B0h, 31h
            dw 0

putc:       out 0E9h, al
            ret
puts:       lodsb
            test al, al
            jz .e
            call putc
            jmp puts
.e:         ret
irqs:       db 0
m_start:    db 'SBTEST: start', 10, 0
m_ver:      db 'SBTEST: DSP 2.01', 10, 0
m_single:   db 10, 'SBTEST: single-cycle block done', 10, 0
m_ok:       db 10, 'SBTEST: OK', 10, 0
m_opl:      db 'SBTEST: AdLib (OPL2) detected', 10, 0
m_note:     db 'SBTEST: note playing', 10, 0
m_fail:     db 10, 'SBTEST: FAIL', 10, 0
