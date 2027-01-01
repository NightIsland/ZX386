; ZX386 sim test option ROM: fast VGA writes and three VGA details.
;  0. REP STOSD and REP MOVSD into planar memory lose nothing (read back)
;  1. write mode 3 applies the logical function (replace, AND, OR, XOR)
;  2. the CRTC index reads back at 3B4h when the CRTC is at 3Bxh
;  3. text mode with both font fields on block 1 shows block 1, not block 0
; Prints W, 3 and I followed by + or - on port E9, then "F" once the font test
; screen is up: 'A' is solid in block 1, so the captured frame must be all white.
bits 16
org 0
    db 0x55, 0xAA, 2
    jmp short start
out9:
    out 0xE9, al
    ret
start:
    push cs
    pop ds
    cld
    mov ax, 0x000D
    int 0x10
    mov ax, 0xA000
    mov es, ax
    mov bl, '+'
    xor di, di
    mov eax, 0x5AC3967E
    mov cx, 2000
    rep stosd
    xor di, di
    mov cx, 2000
    repe scasd
    je .w1
    mov bl, '-'
.w1: push 0xF000                    ; BIOS ROM to the screen
    pop ds
    xor si, si
    xor di, di
    mov cx, 8000
    rep movsd
    xor si, si
    xor di, di
    mov cx, 8000
    repe cmpsd
    je .w2
    mov bl, '-'
.w2: push cs
    pop ds
    mov al, 'W'
    call out9
    mov al, bl
    call out9
    mov bp, '+'
    xor bx, bx                      ; function 0..3
.fn:
    mov dx, 0x3CE
    mov ax, 0x0005                  ; write mode 0, plain
    out dx, ax
    mov ax, 0x0003
    out dx, ax
    mov ax, 0x0001
    out dx, ax
    mov ax, 0xFF08
    out dx, ax
    mov byte [es:0], 0xCC           ; latch data, all planes
    mov ax, 0x0500                  ; set/reset: planes 0 and 2
    out dx, ax
    mov ah, bl                      ; function, rotate 4
    shl ah, 3
    or ah, 4
    mov al, 3
    out dx, ax
    mov ax, 0x7E08                  ; bit mask
    out dx, ax
    mov ax, 0x0305                  ; write mode 3
    out dx, ax
    mov al, [es:0]                  ; load the latches
    mov byte [es:0], 0xAF           ; rotated FA, and 7E = 7A
    mov ax, 0x0005
    out dx, ax
    mov ax, 0x0004                  ; read plane 0 (set/reset 1)
    out dx, ax
    mov al, [es:0]
    cmp al, [cs:bx+want1]
    jne .bad
    mov ax, 0x0104                  ; read plane 1 (set/reset 0)
    out dx, ax
    mov al, [es:0]
    cmp al, [cs:bx+want0]
    je .ok
.bad: mov bp, '-'
.ok: inc bx
    cmp bx, 4
    jne .fn
    mov al, '3'
    call out9
    mov ax, bp
    call out9

    mov dx, 0x3CC                   ; CRTC to 3Bxh
    in al, dx
    mov bl, al
    and al, 0xFE
    mov dx, 0x3C2
    out dx, al
    mov dx, 0x3B4
    mov al, 0x0E
    out dx, al
    in al, dx
    mov bh, al
    mov al, bl
    mov dx, 0x3C2
    out dx, al
    mov al, 'I'
    call out9
    mov al, '+'
    cmp bh, 0x0E
    je .i
    mov al, '-'
.i: call out9

    mov ax, 0x0003
    int 0x10
    push cs                         ; solid 'A' into font block 1
    pop es
    mov bp, solid
    mov ax, 0x1100
    mov bx, 0x1001
    mov cx, 1
    mov dx, 'A'
    int 0x10
    mov ax, 0x1103                  ; both font fields = block 1
    mov bl, 0x05
    int 0x10
    mov ax, 0xB800
    mov es, ax
    xor di, di
    mov cx, 2000
    mov ax, 0x0F41
    rep stosw
    mov ah, 1                       ; cursor off
    mov cx, 0x2000
    int 0x10
    mov al, 'F'
    call out9
    mov al, 10
    call out9
.halt:
    cli
    hlt
    jmp .halt
;            replace  AND   OR    XOR         latch CC, mask 7A
want1:  db   0xFE,   0xCC, 0xFE, 0xB6       ; set/reset 1
want0:  db   0x84,   0x84, 0xCC, 0xCC       ; set/reset 0
solid:  times 16 db 0xFF
    times 1024-($-$$) db 0
