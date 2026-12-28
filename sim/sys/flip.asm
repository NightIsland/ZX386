; ZX386 sim test option ROM: page flipping in mode 0Dh, as MechWarrior does it.
; Writes the start address, waits for the start of retrace (3DAh bit 3), then
; draws on the page that is now hidden: red first, then green over it. Red must
; never be seen: run with +redwatch=<cycle> (tb_zx386 counts frames with red).
; Loops for ever.
bits 16
org 0
    db 0x55, 0xAA, 1
    jmp short start
fill:                               ; AH = plane mask, AL = data; page at ES
    push ax
    mov al, 2
    mov dx, 0x3C4
    out dx, ax
    pop ax
    mov ah, al
    xor di, di
    mov cx, 4000
    rep stosw
    ret
start:
    mov ax, 0x000D
    int 0x10
    cli
    mov bx, 0xA200                  ; hidden page
.loop:
    mov es, bx
    mov ax, 0x0F00                  ; clear, then red all over
    call fill
    mov ax, 0x04FF
    call fill
    mov cx, 20000                   ; leave it there for a while
.d: loop .d
    mov ax, 0x0400                  ; red off, green on
    call fill
    mov ax, 0x02FF
    call fill
    mov dx, 0x3D4                   ; show this page
    mov al, 0x0C
    mov ah, bh
    and ah, 0x02
    shl ah, 4                       ; A000 -> 00h, A200 -> 20h
    out dx, ax
    mov dx, 0x3DA
.w1: in al, dx
    test al, 8
    jnz .w1
.w2: in al, dx
    test al, 8
    jz .w2
    xor bh, 0x02
    jmp .loop
