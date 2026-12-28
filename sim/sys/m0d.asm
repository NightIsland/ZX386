; ZX386 sim test option ROM: mode 0Dh (EGA 320x200, 16 colours). Draws a
; white border, a vertical bar every 40 pixels, colour stripes, and with
; -DPAGE1 shows display page 1 (CRTC start address 2000h) instead of page 0.
bits 16
org 0
    db 0x55, 0xAA, 1
    jmp short start
start:
    mov ax, 0x000D
    int 0x10
%ifdef PAGE1
    mov ax, 0x0501
    int 0x10
    mov ax, 0xA200
%else
    mov ax, 0xA000
%endif
    mov es, ax
    mov dx, 0x3C4               ; map mask: all planes
    mov ax, 0x0F02
    out dx, ax
    ; colour stripes: each 8-line band uses one colour (planes by map mask)
    xor bx, bx                  ; y
.row:
    mov al, bl
    shr al, 3
    and al, 15
    jnz .c
    mov al, 9
.c: mov ah, al
    mov al, 2
    mov dx, 0x3C4
    out dx, ax                  ; planes = colour
    mov ax, bx
    mov cx, 40
    mul cx
    mov di, ax
    mov cx, 40
    mov al, 0x80                ; one lit pixel every 8: dotted
    rep stosb
    inc bx
    cmp bx, 200
    jb .row
    ; white: left/right border columns and a bar every 40 pixels (5 bytes)
    mov dx, 0x3C4
    mov ax, 0x0F02
    out dx, ax
    xor bx, bx
.r2:
    mov ax, bx
    mov cx, 40
    mul cx
    mov di, ax
    mov cx, 8
.b: mov byte [es:di], 0xFF
    add di, 5
    loop .b
    mov byte [es:di-1], 0xFF    ; right edge byte 39
    inc bx
    cmp bx, 200
    jb .r2
    ; top and bottom lines
    xor di, di
    mov cx, 40
    mov al, 0xFF
    rep stosb
    mov di, 199*40
    mov cx, 40
    rep stosb
    retf
