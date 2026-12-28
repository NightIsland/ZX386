; ZX386 sim test option ROM: mode 13h test pattern, then stop.
bits 16
org 0
    db 0x55, 0xAA, 1          ; 512 bytes
    jmp short start
start:
    mov ax, 0x0013
    int 0x10
    mov ax, 0xA000
    mov es, ax
    xor di, di
    xor dx, dx                ; y
.row:
    xor cx, cx                ; x
.col:
    mov ax, cx
    add ax, dx
    ; border: white
    cmp cx, 0
    je .w
    cmp cx, 319
    je .w
    cmp dx, 0
    je .w
    cmp dx, 199
    je .w
    jmp .put
.w: mov al, 15
.put:
    stosb
    inc cx
    cmp cx, 320
    jne .col
    inc dx
    cmp dx, 200
    jne .row
    mov al, 'M'
    out 0xE9, al
    mov al, 10
    out 0xE9, al
.halt:
    cli
    hlt
    jmp .halt
    times 511-($-$$) db 0
    db 0                      ; checksum, patched below
