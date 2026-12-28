; NEWDISK: make a new disk image on the ZX386's SD card, from DOS on ZX386.
;
;   NEWDISK name size [/B]
;
;   name   file name in /MACHINES/ZX386 on the card (.IMG added if no extension)
;   size   hard disk size in MB (16 to 2047), or a floppy size:
;          360K, 720K, 1200K, 1440K or 2880K
;   /B     leave the disk blank (no partition or format), for a DOS installer
;          to partition and format itself
;
; Without /B a hard disk gets a partition table and an empty FAT16 partition,
; and a floppy gets an empty FAT12 format. Neither has DOS on it: boot from
; another disk and run SYS, or install a DOS, to make it bootable.
;
; The image is always in one piece (contiguous) on the card, which the ZX386
; disk ROM needs. NEWDISK finds a free run of clusters in the card's FAT32 or
; FAT16 file system and writes the directory entry and FAT chain itself,
; through the disk ROM's raw card functions (INT 13h, DL=80h, AH=E0h-E2h).
; The new image shows in the disk menu (press M at start-up) after a restart.
;
; Build: nasm -f bin newdisk.asm -o NEWDISK.COM   (needs mbr.asm and nosys.asm)

bits 16
cpu 386
org 100h

CHUNK       equ 32                          ; blocks per bulk card transfer

start:      cld
            mov di, ci                      ; DOS doesn't clear our variables
            mov cx, bss_end - ci
            xor al, al
            rep stosb
            mov si, msg_title
            call puts
            call parse
            jc usage

            ; disk ROM card information
            mov ah, 0E0h
            mov dl, 80h
            xor bx, bx
            push es
            int 13h
            jc no_rom
            cmp bx, 'ZX'
            jne no_rom
            mov [rom_ci], di
            mov [rom_ci + 2], es
            push ds
            push es
            pop ds
            pop es
            mov si, di
            mov di, ci
            mov cx, 48
            rep movsb
            push es
            pop ds
            pop es

            call sizes
            jc usage

            ; clusters needed on the card
            movzx ecx, byte [ci_spc]
            mov eax, [img_secs]
            add eax, ecx
            dec eax
            xor edx, edx
            div ecx
            mov [need], eax

            call find_slot
            jc fail
            mov si, msg_search
            call puts
            call find_run
            jc fail
            mov si, msg_writing
            call puts
            call write_fat
            jc fail_io
            call write_dirent
            jc fail_io
            call update_fsinfo
            jc fail_io
            les di, [rom_ci]                ; the ROM's cached FAT block is stale
            mov dword [es:di + 44], 0FFFFFFFFh
            push ds
            pop es
            call write_image
            jc fail_io

            mov si, msg_made
            call puts
            mov si, name11
            call putname
            mov si, msg_comma
            call puts
            cmp byte [floppy], 0
            jne .fdsz
            mov eax, [img_secs]
            add eax, 1024                   ; nearest MB
            shr eax, 11
            call putnum
            mov si, msg_mb
            call puts
            mov si, msg_chs
            call puts
            mov ax, [cyls]
            call putnum16
            mov al, '/'
            call putc
            mov ax, [heads]
            call putnum16
            mov si, msg_s63
            call puts
            jmp .tail
.fdsz:      mov eax, [img_secs]
            shr eax, 1
            call putnum
            mov si, msg_kb
            call puts
.tail:      mov si, msg_next
            call puts
            cmp byte [blank], 0
            jne .bl
            mov si, msg_next_fmt
            call puts
            jmp exit
.bl:        mov si, msg_next_blank
            call puts
exit:       mov ax, 4C00h
            int 21h

usage:      mov si, msg_usage
            call puts
            mov ax, 4C01h
            int 21h
no_rom:     pop es
            mov si, msg_norom
fail:       call puts
            mov ax, 4C02h
            int 21h
fail_io:    mov si, msg_io
            jmp fail

; ---------------------------------------------------------------------------
; Command line -> name11, size_n, size_k, blank. CF on a bad line.

parse:      mov si, 81h
            call skipsp
            ; name
            mov di, name11
            mov cx, 11
            mov al, ' '
            push di
            rep stosb
            pop di
            mov cx, 8
.n:         lodsb
            cmp al, '.'
            je .ext
            call namech
            jc .nend
            test cx, cx
            jz .bad
            stosb
            dec cx
            jmp .n
.nend:      dec si
            cmp cx, 8
            je .bad
            mov dword [name11 + 8], 'IMG '  ; low 3 bytes used
            mov byte [name11 + 11], 0
            jmp .size
.ext:       cmp cx, 8
            je .bad
            mov di, name11 + 8
            mov cx, 3
.e:         lodsb
            call namech
            jc .eend
            test cx, cx
            jz .bad
            stosb
            dec cx
            jmp .e
.eend:      dec si
            cmp cx, 3
            je .bad
            mov byte [name11 + 11], 0
.size:      call skipsp
            xor eax, eax
            xor ecx, ecx
.d:         mov cl, [si]
            sub cl, '0'
            cmp cl, 9
            ja .dend
            imul eax, eax, 10
            add eax, ecx
            cmp eax, 100000
            ja .bad
            inc si
            jmp .d
.dend:      test eax, eax
            jz .bad
            mov [size_n], eax
            mov al, [si]
            and al, 0DFh
            cmp al, 'K'
            jne .mb
            mov byte [size_k], 1
            inc si
            jmp .opt
.mb:        mov al, [si]
            and al, 0DFh
            cmp al, 'M'
            jne .opt
            inc si
            mov al, [si]
            and al, 0DFh
            cmp al, 'B'
            jne .opt
            inc si
.opt:       call skipsp
            mov al, [si]
            cmp al, 13
            je .ok
            cmp al, '/'
            jne .bad
            mov al, [si + 1]
            and al, 0DFh
            cmp al, 'B'
            jne .bad
            mov byte [blank], 1
            add si, 2
            jmp .opt
.ok:        clc
            ret
.bad:       stc
            ret

skipsp:     cmp byte [si], ' '
            je .s
            cmp byte [si], 9
            jne .r
.s:         inc si
            jmp skipsp
.r:         ret

; AL = character -> AL upper case, CF if it can't be in a file name
namech:     cmp al, 'a'
            jb .u
            cmp al, 'z'
            ja .bad
            sub al, 20h
            clc
            ret
.u:         cmp al, 'A'
            jb .dig
            cmp al, 'Z'
            jbe .ok
            cmp al, '_'
            je .ok
            jmp .bad
.dig:       cmp al, '0'
            jb .sym
            cmp al, '9'
            jbe .ok
.sym:       cmp al, '-'
            je .ok
.bad:       stc
            ret
.ok:        clc
            ret

; ---------------------------------------------------------------------------
; Disk layout from the size. CF if the size isn't allowed.

sizes:      cmp byte [size_k], 0
            je .hd
            mov si, fdtab
            mov eax, [size_n]
.f:         cmp word [si], 0
            je .bad
            cmp ax, [si]
            je .fd
            add si, FD_SIZE
            jmp .f
.fd:        mov byte [floppy], 1
            movzx eax, word [si + 2]
            mov [img_secs], eax
            mov [part_secs], eax
            mov al, [si + 4]
            mov [media], al
            mov al, [si + 5]
            mov [fspc], al
            mov ax, [si + 6]
            mov [rootent], ax
            mov ax, [si + 8]
            mov [fatsz], ax
            mov ax, [si + 10]
            mov [spt], ax
            mov word [heads], 2
            mov dword [part_lba], 0
            clc
            ret
.hd:        mov eax, [size_n]
            cmp eax, 16
            jb .bad
            cmp eax, 2047
            ja .bad
            shl eax, 11                     ; blocks
            mov word [heads], 16
            cmp eax, 1024 * 16 * 63         ; the ROM's guess for blank images
            jbe .h
            mov word [heads], 255
.h:         mov word [spt], 63
            movzx ecx, word [heads]
            imul ecx, ecx, 63
            xor edx, edx
            div ecx
            mov [cyls], ax
            mul ecx                         ; whole cylinders
            mov [img_secs], eax
            sub eax, 63
            mov [part_secs], eax
            mov dword [part_lba], 63
            mov byte [media], 0F8h
            mov word [rootent], 512
            ; cluster size: 2 KB up, fewer than 65525 clusters
            mov byte [fspc], 4
.c:         mov eax, [part_secs]
            movzx ecx, byte [fspc]
            xor edx, edx
            div ecx
            cmp eax, 65525 - 64
            jb .cok
            shl byte [fspc], 1
            jmp .c
.cok:       ; FAT size (Microsoft's formula): (part - 1 - 32) / (256 * spc + 2)
            mov eax, [part_secs]
            sub eax, 33
            movzx ecx, byte [fspc]
            shl ecx, 8
            add ecx, 2
            add eax, ecx
            dec eax
            xor edx, edx
            div ecx
            mov [fatsz], ax
            clc
            ret
.bad:       stc
            ret

FD_SIZE     equ 12
; KB, blocks, media, cluster blocks, root entries, FAT blocks, sectors/track
fdtab:      dw 360, 720
            db 0FDh, 2
            dw 112, 2, 9
            dw 720, 1440
            db 0F9h, 2
            dw 112, 3, 9
            dw 1200, 2400
            db 0F9h, 1
            dw 224, 7, 15
            dw 1440, 2880
            db 0F0h, 1
            dw 224, 9, 18
            dw 2880, 5760
            db 0F0h, 2
            dw 240, 9, 36
            dw 0

; ---------------------------------------------------------------------------
; Card access. EAX = card block, CX = blocks, BX = buffer (in DS).

card_read:  mov byte [pkt_fn], 0E1h
            jmp card_rw
card_write: mov byte [pkt_fn], 0E2h
card_rw:    pushad
            mov [pkt + 2], cx
            mov [pkt + 4], bx
            mov [pkt + 6], ds
            mov [pkt + 8], eax
            mov dword [pkt + 12], 0
            mov ah, [pkt_fn]
            mov dl, 80h
            mov si, pkt
            int 13h
            popad
            ret

; EAX = cluster -> EAX = card block
clus_lba:   push edx
            sub eax, 2
            movzx edx, byte [ci_spc]
            mul edx
            add eax, [ci_data_lba]
            pop edx
            ret

; EAX = cluster -> EBX = FAT block (relative), SI = offset in it
fat_pos:    mov ebx, eax
            shl ebx, 1
            cmp byte [ci_fat32], 0
            je .w
            shl ebx, 1
.w:         mov si, bx
            and si, 511
            shr ebx, 9
            ret

; EAX = cluster -> EAX = next cluster, FAT16 end marks widened. CF on error.
fat_next:   push ebx
            push si
            call fat_pos
            cmp ebx, [fbuf_blk]
            je .have
            push eax
            mov eax, ebx
            add eax, [ci_fat_lba]
            push bx
            mov bx, fbuf
            mov cx, 1
            call card_read
            pop bx
            pop eax
            jc .r
            mov [fbuf_blk], ebx
.have:      cmp byte [ci_fat32], 0
            jne .f32
            movzx eax, word [fbuf + si]
            cmp eax, 0FFF8h
            jb .ok
            or eax, 0FFFF0000h
            jmp .ok
.f32:       mov eax, [fbuf + si]
            and eax, 0FFFFFFFh
            cmp eax, 0FFFFFF8h
            jb .ok
            or eax, 0F0000000h
.ok:        clc
.r:         pop si
            pop ebx
            ret

; ---------------------------------------------------------------------------
; Walk /MACHINES/ZX386: refuse an existing name, find a free entry.
; -> slot_lba, slot_off. CF and SI = message.

find_slot:  mov dword [slot_lba], 0
            mov eax, [ci_zx_clus]
.clus:      mov [dclus], eax
            call clus_lba
            mov [dblk], eax
            movzx cx, byte [ci_spc]
.blk:       push cx
            mov eax, [dblk]
            mov bx, sec
            mov cx, 1
            call card_read
            pop cx
            jc .io
            mov bx, sec
.ent:       mov al, [bx]
            test al, al
            jz .end
            cmp al, 0E5h
            je .free
            test byte [bx + 11], 8          ; volume label or long name part
            jnz .nx
            push cx
            mov si, bx
            mov di, name11
            mov cx, 11
            repe cmpsb
            pop cx
            je .exists
            jmp .nx
.free:      call .take
.nx:        add bx, 32
            cmp bx, sec + 512
            jb .ent
            inc dword [dblk]
            loop .blk
            mov eax, [dclus]
            call fat_next
            jc .io
            cmp eax, 0FFFFFFF8h
            jb .clus
            cmp dword [slot_lba], 0
            je .full
            clc
            ret
.end:       call .take
            clc
            ret
.take:      cmp dword [slot_lba], 0
            jne .tk
            mov eax, [dblk]
            mov [slot_lba], eax
            mov [slot_off], bx
            sub word [slot_off], sec
.tk:        ret
.exists:    mov si, msg_exists
            stc
            ret
.full:      mov si, msg_full
            stc
            ret
.io:        mov si, msg_io
            stc
            ret

; ---------------------------------------------------------------------------
; First run of [need] free clusters. -> run_start. CF and SI = message.

find_run:   mov dword [run_len], 0
            mov dword [best], 0
            mov dword [cur], 0
            mov eax, [ci_nclus]
            add eax, 2
            mov [last], eax                 ; one past the last cluster
            mov dword [sblk], 80000000h     ; nothing buffered
.loop:      mov eax, [cur]
            cmp eax, [last]
            jae .nospace
            call fat_pos                    ; EBX = FAT block, SI = offset
            mov ecx, ebx
            sub ecx, [sblk]
            cmp ecx, CHUNK                  ; in the buffered chunk?
            jb .have
            mov [sblk], ebx
            mov eax, ebx
            add eax, [ci_fat_lba]
            mov ecx, [ci_fat_size]
            sub ecx, ebx                    ; don't read past the FAT
            cmp ecx, CHUNK
            jbe .cnt
            mov ecx, CHUNK
.cnt:       mov bx, big
            call card_read
            jc .io
            xor ecx, ecx
.have:      shl cx, 9
            add si, cx
            cmp byte [ci_fat32], 0
            jne .e32
            cmp word [big + si], 0
            jmp .test
.e32:       test dword [big + si], 0FFFFFFFh
.test:      jne .used
            mov eax, [cur]
            cmp dword [run_len], 0
            jne .grow
            cmp eax, 2
            jb .used
            mov [run_start], eax
.grow:      inc dword [run_len]
            mov eax, [run_len]
            cmp eax, [best]
            jbe .nb
            mov [best], eax
.nb:        cmp eax, [need]
            jae .found
            jmp .next
.used:      mov dword [run_len], 0
.next:      inc dword [cur]
            test word [cur], 3FFFh          ; show progress
            jnz .loop
            mov al, '.'
            call putc
            jmp .loop
.found:     mov si, crlf
            call puts
            clc
            ret
.nospace:   mov si, crlf
            call puts
            mov si, msg_nospace
            call puts
            mov eax, [best]
            movzx ecx, byte [ci_spc]
            mul ecx
            shr eax, 11
            call putnum
            mov si, msg_mbend
            stc
            ret
.io:        mov si, msg_io
            stc
            ret

; ---------------------------------------------------------------------------
; Chain run_start .. run_start + need - 1 in every FAT. CF on error.

write_fat:  mov eax, [run_start]
            mov [cur], eax
            add eax, [need]
            mov [last], eax                 ; one past the run
.blk:       mov eax, [cur]
            call fat_pos
            mov [sblk], ebx
            mov eax, ebx
            add eax, [ci_fat_lba]
            mov bx, sec
            mov cx, 1
            call card_read
            jc .r
.ent:       mov eax, [cur]
            call fat_pos
            cmp ebx, [sblk]
            jne .wr
            inc eax                         ; next cluster, or the end mark
            cmp eax, [last]
            jb .v
            mov eax, 0FFFFFFFh
.v:         cmp byte [ci_fat32], 0
            jne .w32
            mov [sec + si], ax
            jmp .nx
.w32:       and dword [sec + si], 0F0000000h
            or [sec + si], eax
.nx:        inc dword [cur]
            mov eax, [cur]
            cmp eax, [last]
            jb .ent
.wr:        movzx cx, byte [ci_nfats]
            mov eax, [sblk]
            add eax, [ci_fat_lba]
.copy:      push cx
            mov bx, sec
            mov cx, 1
            call card_write
            pop cx
            jc .r
            add eax, [ci_fat_size]
            loop .copy
            mov eax, [cur]
            cmp eax, [last]
            jb .blk
            mov dword [fbuf_blk], -1
            clc
.r:         ret

; ---------------------------------------------------------------------------

write_dirent:
            mov eax, [slot_lba]
            mov bx, sec
            mov cx, 1
            call card_read
            jc .r
            mov di, [slot_off]
            add di, sec
            push di
            mov cx, 16
            xor ax, ax
            rep stosw
            pop di
            mov si, name11
            push di
            mov cx, 11
            rep movsb
            pop di
            mov byte [di + 11], 20h         ; archive
            call dostime                    ; AX = time, DX = date
            mov [di + 14], ax
            mov [di + 16], dx
            mov [di + 18], dx
            mov [di + 22], ax
            mov [di + 24], dx
            mov eax, [run_start]
            mov [di + 26], ax
            cmp byte [ci_fat32], 0
            je .lo
            shr eax, 16
            mov [di + 20], ax
.lo:        mov eax, [img_secs]
            shl eax, 9
            mov [di + 28], eax
            mov eax, [slot_lba]
            mov bx, sec
            mov cx, 1
            call card_write
.r:         ret

; -> AX = DOS file time, DX = DOS file date
dostime:    mov ah, 2Ah
            int 21h
            sub cx, 1980
            shl cx, 9
            xor ax, ax
            mov al, dh
            shl ax, 5
            or cx, ax
            xor dh, dh
            or cx, dx
            push cx
            mov ah, 2Ch
            int 21h
            mov [serial], cx
            mov [serial + 2], dx
            movzx ax, ch
            shl ax, 11
            movzx bx, cl
            shl bx, 5
            or ax, bx
            movzx bx, dh
            shr bx, 1
            or ax, bx
            pop dx
            ret

update_fsinfo:
            cmp byte [ci_fat32], 0
            je .ok
            mov eax, [ci_fsinfo]
            test eax, eax
            jz .ok
            mov bx, sec
            mov cx, 1
            call card_read
            jc .r
            cmp dword [sec], 41615252h
            jne .ok
            cmp dword [sec + 484], 61417272h
            jne .ok
            mov eax, [sec + 488]            ; free clusters
            cmp eax, 0FFFFFFFFh
            je .nf
            sub eax, [need]
            jnc .sf
            mov eax, 0FFFFFFFFh
.sf:        mov [sec + 488], eax
.nf:        mov eax, [run_start]
            add eax, [need]
            mov [sec + 492], eax            ; next free hint
            mov eax, [ci_fsinfo]
            mov bx, sec
            mov cx, 1
            call card_write
            ret
.ok:        clc
.r:         ret

; ---------------------------------------------------------------------------
; The image's own blocks: zero the start, then partition table, boot block
; and FAT heads unless /B.

write_image:
            mov eax, [run_start]
            call clus_lba
            mov [img_lba], eax
            ; blocks to clear: everything up to the end of the root directory
            movzx eax, word [rootent]
            shr eax, 4                      ; root directory blocks
            movzx ecx, word [fatsz]
            shl ecx, 1
            add eax, ecx
            inc eax                         ; boot block
            add eax, [part_lba]
            cmp eax, [img_secs]
            jbe .z
            mov eax, [img_secs]
.z:         mov [zcount], eax
            mov edi, [img_lba]
.zl:        mov ecx, [zcount]
            test ecx, ecx
            jz .zd
            cmp ecx, CHUNK
            jbe .zc
            mov ecx, CHUNK
.zc:        sub [zcount], ecx
            mov eax, edi
            add edi, ecx
            mov bx, zeros
            call card_write
            jc .r
            jmp .zl
.zd:        cmp byte [blank], 0
            jne .ok
            cmp byte [floppy], 0
            jne .boot
            ; partition table
            mov si, mbr_bin
            mov di, sec
            mov cx, 256
            rep movsw
            mov dword [sec + 440], 2D386386h
            mov byte [sec + 446], 80h
            mov eax, [part_lba]
            mov di, sec + 447
            call chs
            mov al, 06h                     ; FAT16 over 32 MB
            cmp dword [part_secs], 65536
            jae .pt
            mov al, 04h
.pt:        mov [sec + 450], al
            mov eax, [img_secs]
            dec eax
            mov di, sec + 451
            call chs
            mov eax, [part_lba]
            mov [sec + 454], eax
            mov eax, [part_secs]
            mov [sec + 458], eax
            mov eax, [img_lba]
            mov bx, sec
            mov cx, 1
            call card_write
            jc .r
.boot:      ; boot block with the BPB
            mov si, nosys_bin
            mov di, sec
            mov cx, 256
            rep movsw
            mov word [sec + 0Bh], 512
            mov al, [fspc]
            mov [sec + 0Dh], al
            mov word [sec + 0Eh], 1         ; reserved blocks
            mov byte [sec + 10h], 2         ; FATs
            mov ax, [rootent]
            mov [sec + 11h], ax
            mov eax, [part_secs]
            cmp eax, 65536
            jae .big
            mov [sec + 13h], ax
            jmp .bpb
.big:       mov [sec + 20h], eax
.bpb:       mov al, [media]
            mov [sec + 15h], al
            mov ax, [fatsz]
            mov [sec + 16h], ax
            mov ax, [spt]
            mov [sec + 18h], ax
            mov ax, [heads]
            mov [sec + 1Ah], ax
            mov eax, [part_lba]
            mov [sec + 1Ch], eax
            mov byte [sec + 24h], 80h
            mov dword [sec + 36h], 'FAT1'
            mov dword [sec + 3Ah], '6   '
            cmp byte [floppy], 0
            je .hdd
            mov byte [sec + 24h], 0
            mov byte [sec + 3Ah], '2'
.hdd:       mov byte [sec + 26h], 29h
            mov eax, [serial]
            mov [sec + 27h], eax
            mov si, label
            mov di, sec + 2Bh
            mov cx, 11
            rep movsb
            mov eax, [img_lba]
            add eax, [part_lba]
            mov bx, sec
            mov cx, 1
            call card_write
            jc .r
            ; FAT heads: media byte then all ones
            mov di, sec
            mov cx, 256
            xor ax, ax
            rep stosw
            mov al, [media]
            mov [sec], al
            mov word [sec + 1], 0FFFFh
            cmp byte [floppy], 0
            jne .f12
            mov byte [sec + 1], 0FFh
            mov word [sec + 2], 0FFFFh
.f12:       mov eax, [img_lba]
            add eax, [part_lba]
            inc eax
            mov bx, sec
            mov cx, 1
            call card_write
            jc .r
            movzx ecx, word [fatsz]
            add eax, ecx
            mov cx, 1
            call card_write
            jc .r
.ok:        clc
.r:         ret

; EAX = image block -> 3 CHS bytes at DI (head, sector | cyl 9:8, cyl 7:0)
chs:        pushad
            movzx ecx, word [spt]
            xor edx, edx
            div ecx
            inc dx
            mov bl, dl                      ; sector
            movzx ecx, word [heads]
            xor edx, edx
            div ecx                         ; EAX = cylinder, DL = head
            cmp eax, 1023
            jbe .s
            mov eax, 1023
            mov dl, [heads]
            dec dl
            mov bl, 63
.s:         mov [di], dl
            mov cl, ah
            shl cl, 6
            or bl, cl
            mov [di + 1], bl
            mov [di + 2], al
            popad
            ret

; ---------------------------------------------------------------------------

puts:       lodsb
            test al, al
            jz .e
            call putc
            jmp puts
.e:         ret

putc:       push ax
            push dx
            mov dl, al
            mov ah, 02h
            int 21h
            pop dx
            pop ax
            ret

; SI = 8.3 name (11 bytes, space padded)
putname:    push cx
            mov cx, 8
.n:         lodsb
            cmp al, ' '
            je .sk
            call putc
.sk:        loop .n
            mov al, '.'
            call putc
            mov cx, 3
.e:         lodsb
            cmp al, ' '
            je .se
            call putc
.se:        loop .e
            pop cx
            ret

putnum16:   movzx eax, ax
putnum:     pushad
            mov ebx, 10
            xor cx, cx
.d:         xor edx, edx
            div ebx
            push dx
            inc cx
            test eax, eax
            jnz .d
.p:         pop ax
            add al, '0'
            call putc
            loop .p
            popad
            ret

; ---------------------------------------------------------------------------

msg_title:  db 'NEWDISK - make a disk image on the ZX386 SD card', 13, 10, 0
msg_usage:  db 13, 10
            db 'NEWDISK name size [/B]', 13, 10
            db '  name  file in /MACHINES/ZX386 on the card (.IMG if no extension)', 13, 10
            db '  size  hard disk MB (16-2047), or floppy 360K 720K 1200K 1440K 2880K', 13, 10
            db '  /B    blank: no partition or format, for a DOS installer to do', 13, 10
            db 13, 10
            db 'Example: NEWDISK GAMES 500', 13, 10, 0
msg_norom:  db 'The ZX386 SD disk ROM is not running (needs disk ROM v2).', 13, 10, 0
msg_exists: db 'A file with that name is already there.', 13, 10, 0
msg_full:   db 'The /MACHINES/ZX386 folder is full.', 13, 10, 0
msg_io:     db 'SD card error.', 13, 10, 0
msg_search: db 'Looking for free space', 0
msg_nospace: db 'Not enough free space in one piece. Largest: ', 0
msg_mbend:  db ' MB', 13, 10, 0
msg_writing: db 'Writing', 13, 10, 0
msg_made:   db 'Made /MACHINES/ZX386/', 0
msg_comma:  db ', ', 0
msg_mb:     db ' MB', 0
msg_kb:     db ' KB', 0
msg_chs:    db ' (CHS ', 0
msg_s63:    db '/63)', 0
msg_next:   db 13, 10, 'Restart the ZX386 and press M at start-up to use it.', 13, 10, 0
msg_next_fmt:
            db 'It is formatted but has no DOS: mount it as D: (or A:), boot', 13, 10
            db 'your setup disk and run SYS D: (or SYS A:), or install a DOS on it.', 13, 10, 0
msg_next_blank:
            db 'It is blank: mount it as C: with a DOS install disk in A:,', 13, 10
            db 'boot from A: and partition and format it with that DOS.', 13, 10, 0
crlf:       db 13, 10, 0
label:      db 'NO NAME    '

mbr_bin:    incbin "mbr.bin"
nosys_bin:  incbin "nosys.bin"

            align 4
fbuf_blk:   dd -1
rom_ci:     dd 0
pkt:        db 16, 0
            times 14 db 0
pkt_fn:     db 0
size_k:     db 0
blank:      db 0
floppy:     db 0
fspc:       db 0
media:      db 0
name11:     times 12 db 0

section .bss
            alignb 4
ci:
ci_part_lba: resd 1
ci_fat_lba: resd 1
ci_fat_size: resd 1
ci_data_lba: resd 1
ci_root_clus: resd 1
ci_zx_clus: resd 1
ci_fsinfo:  resd 1
ci_nclus:   resd 1
ci_spc:     resb 1
ci_nfats:   resb 1
ci_fat32:   resb 1
ci_hc:      resb 1
            resb 12
size_n:     resd 1
img_secs:   resd 1
part_secs:  resd 1
part_lba:   resd 1
img_lba:    resd 1
need:       resd 1
dclus:      resd 1
dblk:       resd 1
slot_lba:   resd 1
run_start:  resd 1
run_len:    resd 1
best:       resd 1
cur:        resd 1
last:       resd 1
sblk:       resd 1
zcount:     resd 1
serial:     resd 1
slot_off:   resw 1
cyls:       resw 1
heads:      resw 1
spt:        resw 1
rootent:    resw 1
fatsz:      resw 1
            alignb 16
sec:        resb 512
fbuf:       resb 512
big:        resb CHUNK * 512
zeros:      resb CHUNK * 512
bss_end:
