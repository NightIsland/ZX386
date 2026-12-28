; SDDRIVE test helper (QEMU test): renames across directories, extended
; open, seek from the end, truncate. Prints one line per step.
bits 16
cpu 386
org 100h
            mov dx, n_k
            mov di, n_kmoved
            mov si, m_ren1
            call ren
            mov dx, n_sub
            mov di, n_submoved
            mov si, m_ren2
            call ren
            ; extended open: create or replace, read/write
            mov ax, 6C00h
            mov bx, 2
            xor cx, cx
            mov dx, 12h
            mov si, n_ext
            int 21h
            mov si, m_ext
            call res
            jc .q
            mov bx, ax
            mov ah, 40h
            mov cx, 6
            mov dx, t_abc
            int 21h
            mov si, m_wr
            call res
            mov ax, 4202h                   ; seek to end - 3
            mov cx, -1
            mov dx, -3
            int 21h
            mov si, m_seek
            call res
            mov ah, 40h                     ; write nothing: truncate to 3
            xor cx, cx
            int 21h
            mov si, m_trunc
            call res
            mov ah, 3Eh
            int 21h
            ; open again (6Ch open only), size
            mov ax, 6C00h
            xor bx, bx
            xor cx, cx
            mov dx, 01h
            mov si, n_ext
            int 21h
            mov si, m_ext2
            call res
            jc .q
            mov bx, ax
            mov ax, 4202h
            xor cx, cx
            xor dx, dx
            int 21h
            mov si, m_size
            call res
            mov ah, 3Eh
            int 21h
            ; 6Ch on an existing file with "fail if exists"
            mov ax, 6C00h
            xor bx, bx
            xor cx, cx
            mov dx, 10h
            mov si, n_ext
            int 21h
            mov si, m_ext3
            call res
.q:         mov ax, 4C00h
            int 21h

ren:        push si
            mov ah, 56h
            push ds
            pop es
            int 21h
            pop si
res:        pushf
            mov [saved], ax
            push ax
            call puts
            pop ax
            popf
            jc .e
            push ax
            mov si, m_ok
            call puts
            pop ax
            call hex16
            clc
            jmp .x
.e:         push ax
            mov si, m_err
            call puts
            pop ax
            call hex16
            stc
.x:         pushf
            mov si, m_nl
            call puts
            popf
            mov ax, [saved]
            ret
saved:      dw 0
hex16:      push ax
            mov al, ah
            call hex8
            pop ax
hex8:       push ax
            shr al, 4
            call .d
            pop ax
            and al, 0Fh
.d:         add al, '0'
            cmp al, '9'
            jbe putc
            add al, 7
putc:       push ax
            push dx
            mov dl, al
            mov ah, 2
            int 21h
            pop dx
            pop ax
            ret
puts:       lodsb
            test al, al
            jz .x
            call putc
            jmp puts
.x:         ret
n_k:        db 'E:\NEWDIR\DEEP\K.SYS', 0
n_kmoved:   db 'E:\KMOVED.SYS', 0
n_sub:      db 'E:\DIR1\SUB', 0
n_submoved: db 'E:\SUBMOVED', 0
n_ext:      db 'E:\EXT.TXT', 0
t_abc:      db 'abcdef'
m_ren1:     db 'rename file across dirs: ', 0
m_ren2:     db 'rename dir across dirs: ', 0
m_ext:      db 'extended create: ', 0
m_wr:       db 'write 6: ', 0
m_seek:     db 'seek end-3: ', 0
m_trunc:    db 'truncate: ', 0
m_ext2:     db 'extended open: ', 0
m_size:     db 'size: ', 0
m_ext3:     db 'extended create-only on existing: ', 0
m_ok:       db 'ok ', 0
m_err:      db 'error ', 0
m_nl:       db 13, 10, 0
