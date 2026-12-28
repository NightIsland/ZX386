; ZX386 SD card hard disk option ROM.
;
; Loaded at C8000 (core.cfg resource=sddisk.rom,6; zx386_boot copies it).
; At POST the BIOS calls its entry point. It finds the SD card the Next booted
; from (pick_card), lists the disk images (*.IMG, *.IMA) in
; /MACHINES/ZX386 on the card's FAT32 or FAT16 partition, and hooks INT 13h
; so that A: (00h), C: (80h) and D: (81h) read and write images chosen by
; ZX386.CFG or the M-key menu. Each mounted image gets a table of the runs of
; clusters it is stored in, so images need not be in one piece on the card.
;
; Hardware: zx386_sd.sv at ports 300h-307h. The ROM's own segment is RAM on
; ZX386 (the loader copied it there), so its variables and sector buffers
; live inside the ROM image.
;
; Build: nasm -f bin sdrom.asm -o sdrom.bin && python3 mkrom.py sdrom.bin sddisk.rom

bits 16
cpu 386
org 0

SD_DATA     equ 300h
SD_CTRL     equ 301h
SD_CMD      equ 302h
SD_DIV      equ 303h
SD_BUF      equ 304h
DIV_SLOW    equ 62              ; 397 kHz at 50 MHz, for card start-up
DIV_FAST    equ 1               ; 12.5 MHz
OSD_ADDR    equ 310h            ; overlay (rtl/soc/zx386_osd.sv): address low, high
OSD_DATA    equ 312h
OSD_CTRL    equ 313h            ;   bit 0 show, bit 7 reboot to the Next; read bit 6 NMI button
OSD_CFG     equ 314h            ;   bit 0: the PS/2 port is a keyboard (0: a mouse)

rom_start:
            db 55h, 0AAh
            db 0                ; size in 512-byte blocks: set by mkrom.py
            jmp near init

            db 'ZX386 SD disk ROM', 0

; ---------------------------------------------------------------------------
; Console output during POST (INT 10h teletype, and port E9 for simulation)

putc:       push ax
            push bx
            push dx
            mov dx, 0E9h
            out dx, al
            cmp byte [cs:v_osd], 0
            jne .osd
            mov ah, 0Eh
            mov bx, 0007h
            int 10h
.x:         pop dx
            pop bx
            pop ax
            ret
.osd:       cmp al, 13                      ; NMI menu: into the overlay
            je .x
            cmp al, 10
            je .x
            cmp byte [cs:v_ocol], 40
            jae .x
            or al, [cs:v_inv]
            mov dx, OSD_DATA
            out dx, al
            inc byte [cs:v_ocol]
            jmp .x

; Overlay: start row AL (0-19) of the NMI menu window
osd_row:    push ax
            push dx
            mov byte [cs:v_ocol], 0
            mov ah, 40
            mul ah
            add ax, 800h
            mov dx, OSD_ADDR
            out dx, al
            inc dx
            mov al, ah
            out dx, al
            pop dx
            pop ax
            ret

; Overlay: spaces to the end of the row
osd_eol:    push ax
.l:         cmp byte [cs:v_ocol], 40
            jae .e
            mov al, ' '
            call putc
            jmp .l
.e:         pop ax
            ret

puts:       ; CS:SI, zero-terminated
            push ax
            push si
.l:         cs lodsb
            test al, al
            jz .e
            call putc
            jmp .l
.e:         pop si
            pop ax
            ret

putdec:     ; EAX unsigned
            pushad
            xor cx, cx
            mov ebx, 10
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
; SPI

spi_wait:   push ax
            push dx
            mov dx, SD_CTRL
.w:         in al, dx
            test al, 80h
            jnz .w
            pop dx
            pop ax
            ret

spi_xfer:   ; AL out -> AL in
            push dx
            mov dx, SD_DATA
            out dx, al
            call spi_wait
            in al, dx
            pop dx
            ret

spi_ff:     mov al, 0FFh
            jmp spi_xfer

; CL = command index, EBX = argument -> AL = R1 (bit 7 set: no answer)
sd_cmd:     push cx
            push ebx
            call spi_ff
            mov al, cl
            or al, 40h
            call spi_xfer
            mov ch, 4
.arg:       rol ebx, 8
            mov al, bl
            call spi_xfer
            dec ch
            jnz .arg
            mov al, 01h
            cmp cl, 0
            jne .n0
            mov al, 95h
.n0:        cmp cl, 8
            jne .n8
            mov al, 87h
.n8:        call spi_xfer
            mov ch, 16
.r:         call spi_ff
            test al, 80h
            jz .done
            dec ch
            jnz .r
.done:      pop ebx
            pop cx
            ret

sd_deselect:
            push ax
            push dx
            mov dx, SD_CTRL
            xor al, al
            out dx, al
            call spi_ff
            pop dx
            pop ax
            ret

; AL = CTRL value for the card (2 = CS1, 1 = CS0). CF set if no card.
sd_init:    pushad
            mov [v_cs], al
            mov dx, SD_DIV
            mov al, DIV_SLOW
            out dx, al
            mov dx, SD_CTRL
            xor al, al
            out dx, al
            mov cx, 10                  ; 80 clocks with no card selected
.c:         call spi_ff
            loop .c
            mov al, [v_cs]
            mov dx, SD_CTRL
            out dx, al
            mov si, 10
.cmd0:      mov cl, 0
            xor ebx, ebx
            call sd_cmd
            cmp al, 1
            je .ok0
            dec si
            jnz .cmd0
            jmp .fail
.ok0:       mov byte [v_hc], 0
            mov byte [v_v2], 0
            mov cl, 8
            mov ebx, 1AAh
            call sd_cmd
            test al, 4                  ; illegal command: a version 1 card
            jnz .acmd
            cmp al, 1
            jne .fail
            mov cx, 4                   ; R7
.r7:        call spi_ff
            loop .r7
            cmp al, 0AAh
            jne .fail
            mov byte [v_v2], 1
.acmd:      mov si, 4000
.a41:       mov cl, 55
            xor ebx, ebx
            call sd_cmd
            cmp al, 1
            ja .fail
            mov cl, 41
            xor ebx, ebx
            cmp byte [v_v2], 0
            je .nohcs
            mov ebx, 40000000h
.nohcs:     call sd_cmd
            test al, al
            jz .ready
            dec si
            jnz .a41
            jmp .fail
.ready:     cmp byte [v_v2], 0
            je .sdsc
            mov cl, 58
            xor ebx, ebx
            call sd_cmd
            test al, al
            jnz .fail
            call spi_ff                 ; OCR bits 31:24
            test al, 40h                ; CCS: block addressing
            jz .ocr
            mov byte [v_hc], 1
.ocr:       mov cx, 3
.ocr2:      call spi_ff
            loop .ocr2
            cmp byte [v_hc], 0
            jne .fast
.sdsc:      mov cl, 16                  ; 512-byte blocks
            mov ebx, 512
            call sd_cmd
            test al, al
            jnz .fail
.fast:      mov dx, SD_DIV
            mov al, DIV_FAST
            out dx, al
            popad
            clc
            ret
.fail:      call sd_deselect
            popad
            stc
            ret

; EAX = card block, ES:DI = 512-byte buffer. CF on error. Keeps all registers.
sd_read:    pushad
            mov ebx, eax
            cmp byte [cs:v_hc], 0
            jne .blk
            shl ebx, 9
.blk:       mov cl, 17
            call sd_cmd
            test al, al
            jnz .err
            mov ecx, 400000
.tok:       call spi_ff
            cmp al, 0FEh
            je .data
            cmp al, 0FFh
            jne .err
            dec ecx
            jnz .tok
            jmp .err
.data:      mov dx, SD_CMD
            mov al, 1                   ; receive 512 bytes into the buffer
            out dx, al
            call spi_wait
            mov dx, SD_BUF
            mov cx, 128
            cld
            rep insd
            call spi_ff                 ; CRC
            call spi_ff
            popad
            clc
            ret
.err:       popad
            stc
            ret

; EAX = card block, ES:DI = 512 bytes to write. CF on error.
sd_write:   pushad
            push ds
            mov ebx, eax
            cmp byte [cs:v_hc], 0
            jne .blk
            shl ebx, 9
.blk:       mov dx, SD_CMD
            xor al, al                  ; buffer pointer to 0
            out dx, al
            push es
            pop ds
            mov si, di
            mov dx, SD_BUF
            mov cx, 128
            cld
            rep outsd
            pop ds
            push ds
            mov cl, 24
            call sd_cmd
            test al, al
            jnz .err
            call spi_ff
            mov al, 0FEh                ; start token
            call spi_xfer
            mov dx, SD_CMD
            mov al, 2                   ; send the 512 buffer bytes
            out dx, al
            call spi_wait
            call spi_ff                 ; CRC (not checked)
            call spi_ff
            call spi_ff                 ; data response
            and al, 1Fh
            cmp al, 05h
            jne .err
            mov ecx, 4000000
.busy:      call spi_ff
            test al, al
            jnz .ok
            dec ecx
            jnz .busy
            jmp .err
.ok:        pop ds
            popad
            clc
            ret
.err:       pop ds
            popad
            stc
            ret

; ---------------------------------------------------------------------------
; FAT (runs at POST with DS = CS)

; EAX = card block into secbuf. CF on error.
read_sec:   push es
            push di
            push cs
            pop es
            mov di, secbuf
            call sd_read
            pop di
            pop es
            ret

; EAX = cluster -> EAX = its first block
clus_lba:   push edx
            sub eax, 2
            movzx edx, byte [v_spc]
            mul edx
            add eax, [v_data_lba]
            pop edx
            ret

; EAX = cluster -> EAX = next cluster (FAT16 values widened so that an end
; mark is >= 0FFFFFF8h either way). CF on read error.
fat_next:   push ebx
            push edx
            push di
            mov ebx, eax
            cmp byte [v_fat32], 0
            jne .f32
            shl ebx, 1
            jmp .off
.f32:       shl ebx, 2
.off:       mov eax, ebx
            shr eax, 9
            add eax, [v_fat_lba]
            cmp eax, [v_fat_cached]
            je .have
            push es
            push cs
            pop es
            mov di, fatbuf
            call sd_read
            pop es
            jc .err
            mov [v_fat_cached], eax
.have:      and bx, 511
            cmp byte [v_fat32], 0
            jne .r32
            movzx eax, word [fatbuf + bx]
            cmp eax, 0FFF8h
            jb .ok
            or eax, 0FFFF0000h
            jmp .ok
.r32:       mov eax, [fatbuf + bx]
            and eax, 0FFFFFFFh
            cmp eax, 0FFFFFF8h
            jb .ok
            or eax, 0F0000000h
.ok:        pop di
            pop edx
            pop ebx
            clc
            ret
.err:       pop di
            pop edx
            pop ebx
            stc
            ret

; Look for an 11-byte short name (CS:SI) in secbuf. Found: CF clear,
; EAX = first cluster, EDX = size. Not found: CF set, AL = 1 if the
; directory ended in this sector.
scan_sec:   push bx
            push cx
            push di
            mov bx, secbuf
.e:         mov al, [bx]
            test al, al
            jz .end
            cmp al, 0E5h
            je .next
            test byte [bx + 11], 08h    ; volume label or long name part
            jnz .next
            push si
            mov di, bx
            mov cx, 11
.cmp:       mov al, [cs:si]
            cmp al, [di]
            jne .ne
            inc si
            inc di
            loop .cmp
            pop si
            movzx eax, word [bx + 20]
            shl eax, 16
            mov ax, [bx + 26]
            mov edx, [bx + 28]
            pop di
            pop cx
            pop bx
            clc
            ret
.ne:        pop si
.next:      add bx, 32
            cmp bx, secbuf + 512
            jb .e
            xor al, al
            jmp .nf
.end:       mov al, 1
.nf:        pop di
            pop cx
            pop bx
            stc
            ret

; EAX = directory's first cluster (0: the FAT16 root), CS:SI = name.
; Found: CF clear, EAX = cluster, EDX = size.
find:       push ebx
            push cx
            test eax, eax
            jnz .clus
            mov ebx, [v_root_lba]       ; FAT16 root: a fixed run of blocks
            mov cx, [v_root_secs]
.rs:        mov eax, ebx
            call read_sec
            jc .nf
            call scan_sec
            jnc .found
            test al, al
            jnz .nf
            inc ebx
            loop .rs
            jmp .nf
.clus:      mov [v_dir_clus], eax
.cl:        mov eax, [v_dir_clus]
            call clus_lba
            mov ebx, eax
            movzx cx, byte [v_spc]
.cs:        mov eax, ebx
            call read_sec
            jc .nf
            call scan_sec
            jnc .found
            test al, al
            jnz .nf
            inc ebx
            loop .cs
            mov eax, [v_dir_clus]
            call fat_next
            jc .nf
            cmp eax, 0FFFFFF8h
            jae .nf
            mov [v_dir_clus], eax
            jmp .cl
.found:     pop cx
            pop ebx
            clc
            ret
.nf:        pop cx
            pop ebx
            stc
            ret

; Read the partition table and boot sector. CF on error, SI = message.
mount:      xor eax, eax
            call read_sec
            mov si, msg_rderr
            jc .err
            mov si, msg_nofat
            cmp word [secbuf + 510], 0AA55h
            jne .err
            ; A partition table, or a card formatted with no partitions?
            xor ebx, ebx
            cmp word [secbuf + 11], 512
            jne .mbr
            cmp byte [secbuf + 16], 2   ; two FATs
            je .bpb
.mbr:       mov bx, secbuf + 1BEh
            mov cx, 4
.pe:        mov al, [bx + 4]
            cmp al, 0Bh
            je .part
            cmp al, 0Ch
            je .part
            cmp al, 06h
            je .part
            cmp al, 0Eh
            je .part
            cmp al, 04h
            je .part
            add bx, 16
            loop .pe
            jmp .err
.part:      mov ebx, [bx + 8]
            mov eax, ebx
            call read_sec
            mov si, msg_rderr
            jc .err
            mov si, msg_nofat
            cmp word [secbuf + 11], 512
            jne .err
.bpb:       mov [v_part_lba], ebx
            mov al, [secbuf + 13]
            mov [v_spc], al
            movzx eax, word [secbuf + 14]   ; reserved blocks
            add eax, ebx
            mov [v_fat_lba], eax
            movzx ecx, word [secbuf + 22]   ; FAT size (FAT16)
            mov byte [v_fat32], 0
            test ecx, ecx
            jnz .f16
            mov ecx, [secbuf + 36]          ; FAT size (FAT32)
            mov byte [v_fat32], 1
            movzx edx, word [secbuf + 48]   ; FSInfo block
            add edx, ebx
            mov [v_fsinfo], edx
.f16:       mov [v_fat_size], ecx
            movzx edx, byte [secbuf + 16]   ; number of FATs
            mov [v_nfats], dl
            imul ecx, edx
            add eax, ecx                    ; root (FAT16) or data start
            mov [v_root_lba], eax
            movzx ecx, word [secbuf + 17]   ; root entries (FAT16)
            add ecx, 15
            shr ecx, 4
            mov [v_root_secs], cx
            add eax, ecx
            mov [v_data_lba], eax
            movzx edx, word [secbuf + 19]   ; total blocks
            test edx, edx
            jnz .tot
            mov edx, [secbuf + 32]
.tot:       add edx, ebx
            sub edx, eax                    ; data blocks
            mov eax, edx
            xor edx, edx
            movzx ecx, byte [v_spc]
            div ecx
            mov [v_nclus], eax
            mov eax, [v_data_lba]
            xor eax, eax
            cmp byte [v_fat32], 0
            je .r16
            mov eax, [secbuf + 44]          ; root cluster
.r16:       mov [v_root_clus], eax
            mov dword [v_fat_cached], 0FFFFFFFFh
            clc
            ret
.err:       stc
            ret

; ---------------------------------------------------------------------------
; Which card? The Next can boot from either slot, and its firmware leaves
; nothing behind that says which. But it has just loaded this ROM from
; /machines/zx386/sddisk.rom on that card, so each card gets a score:
;   1  has /machines/zx386 (without it the card can't be the one: score 0)
;   4  the sddisk.rom there is the same as this ROM
;   2  has TBBLUE.FW in its root: the Next can boot from it
; The higher score wins, a tie goes to the internal card. The external card
; isn't read if the internal one has them all.
;
; That card is "home". Its ZX386.CFG may name the other one (CARD=INTERNAL or
; CARD=EXTERNAL, written by the menus' K and S): that card is then used
; instead, with its own ZX386.CFG for the drives, as long as it is there.

CARD_INT    equ 2               ; SD_CTRL value: CS1, the KS3's internal card
CARD_EXT    equ 1               ;                CS0, the external one
SCORE_ALL   equ 7

; Leaves the chosen card started and mounted, [v_zx_clus] set and [v_cs] =
; CARD_INT or CARD_EXT. CF and SI = message if neither card will do.
pick_card:  mov word [v_carderr], msg_nocard
            mov byte [v_best], 0
            mov al, CARD_INT
            call score_card
            cmp byte [v_best], SCORE_ALL
            je .ok
            mov al, CARD_EXT
            call score_card
            mov si, [v_carderr]
            cmp byte [v_best], 0
            je .none
            mov al, [v_best_cs]
            cmp al, [v_cs]
            jne open_card                   ; back to the internal card
.ok:        clc
            ret
.none:      stc
            ret

; List card [v_cs]'s images and read its settings
load_card:  call scan_images
            jmp read_cfg

; Start the other card and list its images. CF and SI = message if it can't be
; used (no card, no /MACHINES/ZX386, no images); it is still [v_cs] then.
open_other: push eax
            mov al, [v_cs]
            xor al, CARD_INT | CARD_EXT
            call open_card
            jc .x
            call load_card
            cmp byte [v_nimg], 1            ; CF if there are none
            mov si, msg_noimgs
.x:         pop eax
            ret

; Change to the other card: its images and settings, nothing mounted.
; CF and SI = message if it can't be used; the card in use is then kept.
switch_card:
            push eax
            push word [v_boot]
            call open_other
            jnc .x
            push si                         ; back
            mov al, [v_cs]
            mov [v_msgcard], al
            xor al, CARD_INT | CARD_EXT
            call open_card
            call load_card
            pop si
            pop ax
            mov [v_boot], al
            push ax
            stc
.x:         pop ax
            pop eax
            ret

; The NMI menu can show the other card while DOS is using this one ([v_act]).
; view_other changes to it (CF and SI as open_other: nothing has changed then);
; view_back returns to the card DOS uses, with everything as it was.
view_other: call .copy
            call open_other
            jnc .x
            push ax
            mov al, [v_cs]
            mov [v_msgcard], al
            pop ax
            call view_back
            stc
.x:         ret
.copy:      mov byte [v_back], 0
            jmp view_copy

view_back:  push ax
            push dx
            mov dx, SD_DIV                  ; (a card that didn't start leaves
            mov al, DIV_FAST                ; the slow clock on)
            out dx, al
            call sd_deselect
            mov al, [v_act]
            mov [v_cs], al
            mov dx, SD_CTRL
            out dx, al
            mov byte [v_back], 1
            call view_copy
            mov dword [v_fat_cached], 0FFFFFFFFh
            pop dx
            pop ax
            ret

; Copy what belongs to the card in use to viewsave, or back if [v_back]
view_copy:  pushad
            push es
            push cs
            pop es
            mov bx, viewtab
            mov dx, viewsave
.l:         mov si, [bx]
            mov cx, [bx + 2]
            jcxz .x
            mov di, dx
            add dx, cx
            cmp byte [v_back], 0
            je .c
            xchg si, di
.c:         rep movsb
            add bx, 4
            jmp .l
.x:         pop es
            popad
            ret
viewtab:    dw cardinfo, CARDINFO_LEN
            dw imglist, MAXIMG * LE_SIZE
            dw v_nimg, 1
            dw v_cfg_clus, 4
            dw v_sel_c, 1
            dw v_sel_d, 1
            dw v_sel_a, 1
            dw v_boot, 1
            dw v_ccard, 1
            dw 0, 0
VIEW_LEN    equ CARDINFO_LEN + MAXIMG * LE_SIZE + 10

; The menus' message line: "external card: " first if [v_msgcard] names one
put_msg:    push ax
            push si
            mov al, [v_msgcard]
            test al, al
            jz .m
            call card_name
            call puts
            mov si, msg_card
            call puts
.m:         mov si, [v_msg]
            test si, si
            jz .x
            call puts
.x:         pop si
            pop ax
            ret

; AL = card -> SI = "internal" or "external"
card_name:  mov si, msg_int
            cmp al, CARD_INT
            je .x
            mov si, msg_ext
.x:         ret

; Put the CARD= line for card AL (0: none) in home's ZX386.CFG, leaving its
; other lines alone. For use when the other card is the one in use. CF if
; that can't be done.
save_home:  pushad
            push es
            push cs
            pop es
            mov dl, al
            mov ebx, [v_home_cfg]
            test ebx, ebx
            jz .no
            mov al, [v_home]
            call .select
            mov eax, ebx
            call read_sec
            jc .bad
            mov si, secbuf                  ; take out the line there is
.line:      cmp si, secbuf + 500
            jae .end
            call is_card
            pushf
            mov di, si
.eol:       inc si
            cmp si, secbuf + 512
            jae .at
            cmp byte [si - 1], 10
            jne .eol
.at:        popf
            jne .line
            mov cx, secbuf + 512
            sub cx, si
            rep movsb
            mov cx, secbuf + 512
            sub cx, di
            mov al, ' '
            rep stosb
.end:       mov di, secbuf + 512            ; the end of the text
.back:      dec di
            cmp di, secbuf
            jb .top
            cmp byte [di], ' '
            jbe .back
.top:       inc di
            cmp di, secbuf + 480
            ja .bad
            push di                         ; only spaces after it
            mov cx, secbuf + 512
            sub cx, di
            mov al, ' '
            rep stosb
            pop di
            mov ax, 0A0Dh
            stosw
            mov al, dl
            call cardline
            mov word [secbuf + 510], 0A0Dh
            mov eax, ebx
            mov di, secbuf
            call sd_write
            jc .bad
            call .other
            clc
            jmp .x
.bad:       call .other
.no:        stc
.x:         pop es
            popad
            ret
.other:     mov al, [v_home]
            xor al, CARD_INT | CARD_EXT
; select card AL, which init has already started
.select:    push dx
            push ax
            call sd_deselect
            mov dx, SD_CTRL
            out dx, al
            mov al, [v_hc]
            xchg al, [v_other_hc]
            mov [v_hc], al
            pop ax
            pop dx
            ret

; ZF set if the text at SI is "CARD="
is_card:    push eax
            mov eax, [si]
            and eax, 0DFDFDFDFh             ; upper case
            cmp eax, 'CARD'
            jne .x
            cmp byte [si + 4], '='
.x:         pop eax
            ret

; "CARD=INTERNAL" at DI for card AL, nothing for 0
cardline:   test al, al
            jz .x
            push si
            mov dword [di], 'CARD'
            mov byte [di + 4], '='
            add di, 5
            call card_name
.c:         mov al, [si]
            inc si
            test al, al
            jz .e
            and al, 0DFh
            mov [di], al
            inc di
            jmp .c
.e:         mov word [di], 0A0Dh
            add di, 2
            pop si
.x:         ret

; Score card AL; keep it in [v_best], [v_best_cs] if it beats the best so far.
score_card: pushad
            call open_card
            jc .bad
            mov cl, 1
            call same_rom
            jc .fw
            add cl, 4
.fw:        mov eax, [v_root_clus]
            mov si, name_fw
            call find
            jc .cmp
            add cl, 2
.cmp:       cmp cl, [v_best]
            jbe .x
            mov [v_best], cl
            mov al, [v_cs]
            mov [v_best_cs], al
.x:         popad
            ret
.bad:       cmp si, msg_nodir               ; the most useful message to show
            je .msg
            cmp word [v_carderr], msg_nocard
            jne .x
.msg:       mov [v_carderr], si
            jmp .x

; Start and mount card AL and find its /MACHINES/ZX386. CF and SI = message
; if it has none.
open_card:  push eax
            push edx
            call sd_init
            mov si, msg_nocard
            jc .x
            call mount
            jc .x
            mov eax, [v_root_clus]
            mov si, name_machines
            call find
            jc .nodir
            mov si, name_zx386
            call find
            jc .nodir
            mov [v_zx_clus], eax
.x:         pop edx
            pop eax
            ret
.nodir:     mov si, msg_nodir
            stc
            jmp .x

; CF clear if SDDISK.ROM in [v_zx_clus] is the same as this ROM.
same_rom:   pushad
            mov eax, [v_zx_clus]
            mov si, name_rom
            call find
            jc .x
            cmp edx, ROM_BYTES
            jne .no
            xor di, di                      ; position in the ROM (ES = CS)
.cl:        cmp eax, 2
            jb .no
            cmp eax, 0FFFFFF8h
            jae .no
            mov ebx, eax
            call clus_lba
            movzx dx, byte [v_spc]
.s:         call read_sec
            jc .x
            mov si, secbuf
            mov cx, 128
            repe cmpsd
            jne .no
            cmp di, ROM_BYTES
            jae .same
            inc eax
            dec dx
            jnz .s
            mov eax, ebx
            call fat_next
            jnc .cl
            jmp .x
.same:      clc
            jmp .x
.no:        stc
.x:         popad
            ret

; ---------------------------------------------------------------------------
; Disk images: /MACHINES/ZX386/*.IMG and *.IMA

MAXIMG      equ 24
LE_SIZE     equ 20              ; list entry: name 11, flags 1, cluster 4, size 4
LE_FLAGS    equ 11              ;   (unused)
LE_CLUS     equ 12
LE_SIZEB    equ 16

D_TYPE      equ 0               ; drive: 0 none, 1 floppy, 2 hard disk
D_FTYPE     equ 1               ;   floppy type for INT 13h 08h
D_HEADS     equ 2
D_SPT       equ 4
D_CYLS      equ 6
D_LBA       equ 8
D_SECS      equ 12
D_IDX       equ 16              ;   list index, 0FFh none
D_CHG       equ 17              ;   floppy changed since INT 13h 16h
D_PEND      equ 18              ;   1: piece table not built yet
D_NEXT      equ 19              ;   pieces in the table
D_EXTP      equ 20              ;   piece table: card block, blocks (8 bytes each)
D_EXTMAX    equ 22              ;   table size
D_SIZE      equ 24
DRV_SIZE    equ 24
EXT_HD      equ 160             ; pieces a hard disk image may be in
EXT_FD      equ 48              ; pieces a floppy image may be in

; List the directory: images into imglist, ZX386.CFG into v_cfg_*.
scan_images:
            pushad
            mov byte [v_nimg], 0
            mov dword [v_cfg_clus], 0
            mov eax, [v_zx_clus]
            mov [v_dir_clus], eax
.cl:        mov eax, [v_dir_clus]
            call clus_lba
            mov ebx, eax
            movzx cx, byte [v_spc]
.cs:        mov eax, ebx
            call read_sec
            jc .done
            mov si, secbuf
.e:         mov al, [si]
            test al, al
            jz .done
            cmp al, 0E5h
            je .n
            test byte [si + 11], 18h        ; directory, volume label, long name
            jnz .n
            cmp word [si + 8], 'IM'
            jne .cfg
            cmp byte [si + 10], 'G'         ; .IMG, or .IMA (raw floppy images)
            je .isimg
            cmp byte [si + 10], 'A'
            jne .cfg
.isimg:
            cmp dword [si + 28], 512
            jb .n
            movzx di, byte [v_nimg]
            cmp di, MAXIMG
            jae .n
            imul di, di, LE_SIZE
            add di, imglist
            push cx
            push si
            mov cx, 11
.cp:        mov al, [si]
            mov [di], al
            inc si
            inc di
            loop .cp
            pop si
            pop cx
            mov byte [di], 0                ; flags
            movzx eax, word [si + 20]
            shl eax, 16
            mov ax, [si + 26]
            mov [di + 1], eax               ; cluster
            mov eax, [si + 28]
            mov [di + 5], eax               ; size
            inc byte [v_nimg]
            jmp .n
.cfg:       push si
            push di
            push cx
            mov di, name_cfg
            mov cx, 11
.cc:        mov al, [si]
            cmp al, [di]
            jne .ncfg
            inc si
            inc di
            loop .cc
.ncfg:      test cx, cx                     ; 0: all 11 matched (INC changes ZF)
            pop cx
            pop di
            pop si
            jne .n
            movzx eax, word [si + 20]
            shl eax, 16
            mov ax, [si + 26]
            mov [v_cfg_clus], eax
.n:         add si, 32
            cmp si, secbuf + 512
            jb .e
            inc ebx
            dec cx
            jnz .cs
            mov eax, [v_dir_clus]
            call fat_next
            jc .done
            cmp eax, 0FFFFFFF8h
            jae .done
            mov [v_dir_clus], eax
            jmp .cl
.done:
.x:         popad
            ret

; Piece table of drive DI from its list entry (D_IDX): runs of consecutive
; clusters, so that an image need not be in one piece on the card.
; CF if the chain can't be read or has more pieces than the table holds.
load_ext:   pushad
            mov al, [di + D_IDX]
            call entry_of
            movzx ecx, byte [v_spc]
            shl ecx, 9                      ; cluster bytes
            mov eax, [si + LE_SIZEB]
            add eax, ecx
            dec eax
            xor edx, edx
            div ecx
            mov ecx, eax                    ; clusters
            test ecx, ecx
            jz .bad
            mov ebp, [si + LE_CLUS]
            mov bx, [di + D_EXTP]
            xor dx, dx                      ; pieces
            movzx esi, byte [v_spc]
.new:       cmp dx, [di + D_EXTMAX]
            jae .bad
            cmp ebp, 2
            jb .bad
            mov eax, ebp
            call clus_lba
            mov [bx], eax
            mov [bx + 4], esi
            inc dx
.more:      dec ecx
            jz .done
            mov eax, ebp
            call fat_next
            jc .bad
            cmp eax, 0FFFFFFF8h
            jae .bad
            inc ebp
            cmp eax, ebp
            je .grow
            mov ebp, eax
            add bx, 8
            jmp .new
.grow:      add [bx + 4], esi
            jmp .more
.done:      mov [di + D_NEXT], dl
            mov byte [di + D_PEND], 0
            popad
            clc
            ret
.bad:       popad
            stc
            ret

; EAX = block of the image in drive [v_drv] -> EAX = card block
map:        push bx
            push cx
            push si
            mov si, [v_drv]
            mov bx, [si + D_EXTP]
            movzx cx, byte [si + D_NEXT]
.l:         cmp eax, [bx + 4]
            jb .in
            sub eax, [bx + 4]
            add bx, 8
            loop .l
            sub bx, 8                       ; past the end: can't happen after
.in:        add eax, [bx]                   ; xfer's range check
            pop si
            pop cx
            pop bx
            ret

; DI = drive, AL = list index (0FFh: empty the drive). CF and SI = message
; if the image can't be used. With [v_lazy] set the piece table is left to
; the drive's next INT 13h call (the swap key runs inside IRQ 1).
mount_drive:
            pushad
            cmp al, 0FFh
            jne .img
            mov byte [di + D_TYPE], 0
            mov byte [di + D_IDX], 0FFh
            jmp .ok
.img:       movzx bx, al
            imul bx, bx, LE_SIZE
            add bx, imglist
            mov [di + D_IDX], al
            mov byte [di + D_PEND], 1
            cmp byte [v_lazy], 0
            jne .lz
            call load_ext
            mov si, msg_frag
            jc .fail
.lz:            mov eax, [bx + LE_CLUS]
            call clus_lba
            mov [di + D_LBA], eax
            mov eax, [bx + LE_SIZEB]
            shr eax, 9
            mov [di + D_SECS], eax
            cmp di, drv_a
            jne .hd
            ; floppy: geometry from the size
            mov si, fdtypes
.ft:        cmp word [si], 0
            je .notfd
            cmp ax, [si]
            je .fdok
            add si, 6
            jmp .ft
.fdok:      mov al, [si + 2]
            mov [di + D_FTYPE], al
            movzx ax, byte [si + 3]
            mov [di + D_CYLS], ax
            movzx ax, byte [si + 4]
            mov [di + D_HEADS], ax
            movzx ax, byte [si + 5]
            mov [di + D_SPT], ax
            mov byte [di + D_TYPE], 1
            mov byte [di + D_CHG], 1
            jmp .ok
.notfd:     mov si, msg_notfd
.fail:      mov byte [di + D_TYPE], 0
            mov byte [di + D_IDX], 0FFh
            jmp .err
.hd:        call geometry
            mov byte [di + D_TYPE], 2
.ok:        popad
            clc
            ret
.err:       mov [v_msg], si
            popad
            mov si, [v_msg]
            stc
            ret

; floppy sizes (blocks): type, cylinders, heads, sectors
fdtypes:    dw 720
            db 1, 40, 2, 9
            dw 1440
            db 3, 80, 2, 9
            dw 2400
            db 2, 80, 2, 15
            dw 2880
            db 4, 80, 2, 18
            dw 5760
            db 6, 80, 2, 36
            dw 0

; Hard disk geometry (DI = drive) from the image's partition table (end CHS
; of the first entry), else 16 or 255 heads by size, 63 sectors.
geometry:   pushad
            mov eax, [di + D_LBA]
            call read_sec
            jc .guess
            cmp word [secbuf + 510], 0AA55h
            jne .guess
            mov bx, secbuf + 1BEh
            mov cx, 4
.pe:        cmp byte [bx + 4], 0
            je .nx
            mov al, [bx + 6]
            and al, 3Fh
            jz .nx
            movzx ax, al
            mov [di + D_SPT], ax
            movzx ax, byte [bx + 5]
            inc ax
            mov [di + D_HEADS], ax
            jmp .cyl
.nx:        add bx, 16
            loop .pe
.guess:     mov word [di + D_SPT], 63
            mov word [di + D_HEADS], 16
            cmp dword [di + D_SECS], 1024 * 16 * 63
            jbe .cyl
            mov word [di + D_HEADS], 255
.cyl:       mov eax, [di + D_SECS]
            xor edx, edx
            movzx ecx, word [di + D_HEADS]
            div ecx
            xor edx, edx
            movzx ecx, word [di + D_SPT]
            div ecx
            cmp eax, 1024
            jbe .c1
            mov eax, 1024
.c1:        test eax, eax
            jnz .c2
            inc eax
.c2:        mov [di + D_CYLS], ax
            popad
            ret

; AL = list index -> SI = its entry
entry_of:   push ax
            movzx si, al
            imul si, si, LE_SIZE
            add si, imglist
            pop ax
            ret

; Name of entry SI (8.3, 11 bytes) at CS:SI printed as NAME.EXT. CX = length.
putname:    push ax
            push si
            push di
            xor cx, cx
            mov di, si
.n:         mov al, [si]
            cmp al, ' '
            je .ext
            call putc
            inc cx
            inc si
            mov ax, si
            sub ax, di
            cmp ax, 8
            jb .n
.ext:       cmp byte [di + 8], ' '
            je .e
            mov al, '.'
            call putc
            inc cx
            lea si, [di + 8]
.x:         mov al, [si]
            cmp al, ' '
            je .e
            call putc
            inc cx
            inc si
            mov ax, si
            sub ax, di
            cmp ax, 11
            jb .x
.e:         pop di
            pop si
            pop ax
            ret

; spaces up to column width BL, CX printed so far
pad:        push ax
            push cx
.p:         cmp cl, bl
            jae .e
            mov al, ' '
            call putc
            inc cl
            jmp .p
.e:         pop cx
            pop ax
            ret

; EAX = bytes: "1440 KB" below 10 MB, else "500 MB"
putsize:    pushad
            shr eax, 10
            mov si, msg_kb
            cmp eax, 10240
            jb .k
            shr eax, 10
            mov si, msg_mbs
.k:         call putdec
            call puts
            popad
            ret

; "C: NAME.IMG (500 MB)" or "C: -" for drive DI, letter AL
putdrive:   pushad
            call putc
            mov al, ':'
            call putc
            mov al, ' '
            call putc
            cmp byte [di + D_TYPE], 0
            jne .img
            mov al, '-'
            call putc
            jmp .e
.img:       mov al, [di + D_IDX]
            call entry_of
            call putname
            mov al, ' '
            call putc
            mov al, '('
            call putc
            mov eax, [si + LE_SIZEB]
            call putsize
            mov al, ')'
            call putc
.e:         popad
            ret

crlf:       push ax
            mov al, 13
            call putc
            mov al, 10
            call putc
            pop ax
            ret

status:     pushad
            mov di, drv_c
            mov al, 'C'
            call putdrive
            mov si, msg_sep
            call puts
            mov di, drv_d
            mov al, 'D'
            call putdrive
            mov si, msg_sep
            call puts
            mov di, drv_a
            mov al, 'A'
            call putdrive
            mov si, msg_bootfrom
            call puts
            mov al, [v_boot]
            call putc
            mov al, ':'
            call putc
            call crlf
            popad
            ret

; ---------------------------------------------------------------------------
; ZX386.CFG: lines C=NAME.IMG, D=..., A=..., BOOT=A or BOOT=C

; CS:SI = name text (ends at a control character or space) -> AL = list
; index, 0FFh if none
lookup:     push bx
            push cx
            push di
            mov di, v_name
            mov cx, 11
.clr:       mov byte [di], ' '
            inc di
            loop .clr
            mov di, v_name
            xor cx, cx                      ; position in the part
.c:         mov al, [si]
            cmp al, ' '
            jbe .end
            inc si
            cmp al, '.'
            je .dot
            cmp al, 'a'
            jb .up
            cmp al, 'z'
            ja .up
            sub al, 20h
.up:        cmp di, v_name + 11
            jae .c
            cmp di, v_name + 8
            jae .c                          ; name part full: skip until '.'
            mov [di], al
            inc di
            jmp .c
.dot:       mov di, v_name + 8
            jmp .ext
.ext:       mov al, [si]
            cmp al, ' '
            jbe .end
            inc si
            cmp al, 'a'
            jb .u2
            cmp al, 'z'
            ja .u2
            sub al, 20h
.u2:        cmp di, v_name + 11
            jae .ext
            mov [di], al
            inc di
            jmp .ext
.end:       ; find it in the list
            xor bx, bx
            movzx cx, byte [v_nimg]
            jcxz .none
.f:         push si
            push cx
            mov al, bl
            call entry_of
            mov di, v_name
            mov cx, 11
.cmp:       mov al, [si]
            cmp al, [di]
            jne .ne
            inc si
            inc di
            loop .cmp
.ne:        test cx, cx                     ; 0: all 11 matched (INC changes ZF)
            pop cx
            pop si
            je .found
            inc bx
            loop .f
.none:      mov al, 0FFh
            jmp .x
.found:     mov al, bl
.x:         pop di
            pop cx
            pop bx
            ret

; defaults, then ZX386.CFG if there is one
read_cfg:   pushad
            mov byte [v_sel_c], 0FFh
            mov byte [v_sel_d], 0FFh
            mov byte [v_sel_a], 0FFh
            mov byte [v_boot], 'C'
            mov byte [v_ccard], 0
            mov si, txt_hdd
            call lookup
            mov [v_sel_c], al
            mov eax, [v_cfg_clus]
            test eax, eax
            jz .x
            call clus_lba
            call read_sec
            jc .x
            mov si, secbuf
.line:      cmp si, secbuf + 500
            jae .x
            mov al, [si]
            and al, 0DFh                    ; upper case
            cmp byte [si + 1], '='
            jne .boot
            lea bx, [si + 2]
            cmp al, 'C'
            mov di, v_sel_c
            je .set
            cmp al, 'D'
            mov di, v_sel_d
            je .set
            cmp al, 'A'
            mov di, v_sel_a
            je .set
            jmp .skip
.set:       push si
            mov si, bx
            call lookup
            pop si
            mov [di], al
            jmp .skip
.boot:      call is_card
            jne .bt
            mov al, [si + 5]
            and al, 0DFh
            mov ah, CARD_INT
            cmp al, 'I'
            je .cd
            mov ah, CARD_EXT
            cmp al, 'E'
            jne .skip
.cd:        mov [v_ccard], ah
            jmp .skip
.bt:        cmp al, 'B'
            jne .skip
            cmp byte [si + 4], '='
            jne .skip
            mov al, [si + 5]
            and al, 0DFh
            cmp al, 'A'
            je .b
            mov al, 'C'
.b:         mov [v_boot], al
.skip:      inc si                          ; to the next line
            cmp si, secbuf + 511
            jae .x
            cmp byte [si - 1], 10
            jne .skip
            jmp .line
.x:         popad
            ret

; Save the choices: the drives in ZX386.CFG on the card the menu shows, and
; that card for the next start in home's. SI = message.
save_cfg:   pushad
            mov dl, 0                       ; home itself needs no CARD line
            mov si, msg_nohome
            mov al, [v_cs]
            cmp al, [v_home]
            je .here
            call save_home
            jc .msg
            mov dl, [v_ccard]               ; this card's own line stays as it is
            mov si, msg_part
            jmp .cfg
.here:      mov si, msg_nocfg
.cfg:       call .write
            jc .msg
            mov si, msg_saved
.msg:       mov [v_smsg], si
            popad
            mov si, [v_smsg]
            ret

.write:     mov [v_smsg], si
            mov eax, [v_cfg_clus]           ; its first block
            test eax, eax
            jz .no
            mov di, secbuf
            mov cx, 512
            mov al, ' '
            push es
            push cs
            pop es
            rep stosb
            pop es
            mov di, secbuf
            mov al, 'C'
            mov bl, [v_sel_c]
            call cfgline
            mov al, 'D'
            mov bl, [v_sel_d]
            call cfgline
            mov al, 'A'
            mov bl, [v_sel_a]
            call cfgline
            mov si, txt_boot
.bt:        mov al, [si]
            test al, al
            jz .bd
            mov [di], al
            inc si
            inc di
            jmp .bt
.bd:        mov al, [v_boot]
            mov [di], al
            mov word [di + 1], 0A0Dh
            add di, 3
            mov al, dl
            call cardline
            mov word [secbuf + 510], 0A0Dh
            mov eax, [v_cfg_clus]
            call clus_lba
            push es
            push cs
            pop es
            mov di, secbuf
            call sd_write
            pop es
            mov si, [v_smsg]
            ret
.no:        mov si, [v_smsg]
            stc
            ret

; one line "L=NAME.EXT" at DI for list entry BL (0FFh: none), letter AL
cfgline:    mov [di], al
            mov byte [di + 1], '='
            add di, 2
            cmp bl, 0FFh
            je .e
            mov al, bl
            call entry_of
            mov cx, 8
.n:         mov al, [si]
            cmp al, ' '
            je .ext
            mov [di], al
            inc di
            inc si
            loop .n
.ext:       mov al, bl
            call entry_of
            add si, 8
            cmp byte [si], ' '
            je .e
            mov byte [di], '.'
            inc di
            mov cx, 3
.x:         mov al, [si]
            cmp al, ' '
            je .e
            mov [di], al
            inc di
            inc si
            loop .x
.e:         mov word [di], 0A0Dh
            add di, 2
            ret

; ---------------------------------------------------------------------------
; Disk menu

menu:       pushad
            mov byte [v_cur], 0
            mov word [v_msg], 0
.draw:      mov ax, 0600h                   ; clear the screen
            mov bh, 07h
            xor cx, cx
            mov dx, 184Fh
            int 10h
            mov ah, 02h
            xor bh, bh
            xor dx, dx
            int 10h
            mov si, msg_menu
            call puts
            mov al, [v_cs]
            call card_name
            call puts
            mov si, msg_menu2
            call puts
            movzx cx, byte [v_nimg]
            test cx, cx
            jnz .list
            mov si, msg_noimg
            call puts
            jmp .foot
.list:      xor bx, bx
.l:         mov al, ' '
            cmp bl, [v_cur]
            jne .m
            mov al, '>'
.m:         call putc
            mov al, ' '
            call putc
            push cx
            push bx
            mov al, bl
            call entry_of
            call putname
            mov bl, 14
            call pad
            mov eax, [si + LE_SIZEB]
            call putsize
            pop bx
            ; which drives hold it
            mov al, bl
            mov di, drv_c
            mov ah, 'C'
            call tag
            mov di, drv_d
            mov ah, 'D'
            call tag
            mov di, drv_a
            mov ah, 'A'
            call tag
            call crlf
            pop cx
            inc bx
            loop .l
.foot:      call crlf
            call status
            mov si, msg_keys
            call puts
            call put_msg
            mov word [v_msg], 0
            mov byte [v_msgcard], 0
.key:       xor ah, ah
            int 16h
            cmp ah, 48h                     ; up
            jne .k1
            cmp byte [v_cur], 0
            je .draw
            dec byte [v_cur]
            jmp .draw
.k1:        cmp ah, 50h                     ; down
            jne .k2
            mov bl, [v_cur]
            inc bl
            cmp bl, [v_nimg]
            jae .draw
            mov [v_cur], bl
            jmp .draw
.k2:        cmp al, 13
            je .done
            cmp al, 27
            je .done
            and al, 0DFh
            mov di, drv_c
            cmp al, 'C'
            je .assign
            mov di, drv_d
            cmp al, 'D'
            je .assign
            mov di, drv_a
            cmp al, 'A'
            je .assign
            cmp al, 'B'
            jne .k3
            xor byte [v_boot], 'A' ^ 'C'
            jmp .draw
.k3:        cmp al, 'K'
            je .card
            cmp al, 'S'
            jne .draw
            call sync_sel
            call save_cfg
            mov [v_msg], si
            jmp .draw
.card:      call switch_card
            mov [v_msg], si
            jc .draw
            mov byte [v_cur], 0
            mov word [v_msg], 0
            mov di, drv_c
            mov al, [v_sel_c]
            call .mount
            mov di, drv_d
            mov al, [v_sel_d]
            call .mount
            mov di, drv_a
            mov al, [v_sel_a]
            call .mount
            jmp .draw
.mount:     push word [v_msg]               ; (mount_drive uses it)
            call mount_drive                ; (0FFh empties the drive)
            pop word [v_msg]
            jnc .mx
            mov [v_msg], si
.mx:        ret
.assign:    cmp byte [v_nimg], 0
            je .draw
            mov al, [v_cur]
            cmp byte [di + D_TYPE], 0
            je .put
            cmp al, [di + D_IDX]
            jne .put
            mov al, 0FFh                    ; same image again: empty the drive
.put:       call mount_drive
            jnc .draw
            mov [v_msg], si
            jmp .draw
.done:      mov ax, 0600h
            mov bh, 07h
            xor cx, cx
            mov dx, 184Fh
            int 10h
            mov ah, 02h
            xor bh, bh
            xor dx, dx
            int 10h
            popad
            ret

; " [C:]" if drive DI (letter AH) holds list entry AL
tag:        cmp byte [di + D_TYPE], 0
            je .no
            cmp al, [di + D_IDX]
            jne .no
            push ax
            mov al, ' '
            call putc
            mov al, '['
            call putc
            mov al, ah
            call putc
            mov al, ':'
            call putc
            mov al, ']'
            call putc
            pop ax
.no:        ret

; ---------------------------------------------------------------------------
; POST entry

; ---------------------------------------------------------------------------
; What is on the board's PS/2 port? The hardware starts it as the 8042's
; mouse (aux) channel. Reset the device through that channel: a mouse answers
; FA AA 00, a keyboard FA AA. For a keyboard, switch the port over to the
; keyboard channel (OSD_CFG bit 0). The 8042's interrupts are off meanwhile so
; the BIOS keyboard handler does not take the replies. Prints the result.

ps2_detect: pushad
            push es
            mov byte [cs:v_mouse], 0
            xor ax, ax
            mov es, ax
            mov dx, OSD_CFG
            xor al, al
            out dx, al
            cli                             ; (else INT 09h takes the reply)
            mov al, 0A7h                    ; hold the mouse: after a restart it may
            call kbc_cmd                    ; still be sending movement, which must
            call kbc_quiet                  ; not be taken for the replies below
            mov al, 20h                     ; read the command byte
            call kbc_cmd
            xor cx, cx
.cb:        in al, 64h
            test al, 1
            loopz .cb
            jz .out
            in al, 60h
            mov bh, al                      ; BH = command byte to put back: aux
            or bh, 20h                      ; off, as the BIOS leaves it
            mov al, 60h
            call kbc_cmd
            mov al, bh
            and al, 0FCh                    ; interrupts off
            call kbc_data
            sti
            mov bl, 4                       ; tries: the port may still be in the
.try:       mov al, 0D4h                    ; middle of a byte cut off by the restart
            call kbc_cmd                    ; next byte to the aux device
            mov al, 0FFh                    ; reset (turns the aux clock on)
            call kbc_data
            mov ah, 0FAh
            mov cl, 1                       ; 55-110 ms for the FA
            call kbc_find
            jc .again
            mov ah, 0AAh
            mov cl, 30                      ; self test: up to 1.6 s
            call kbc_find
            jnc .there
.again:     call kbc_quiet
            dec bl
            jnz .try
            jmp .none
.there:     mov cl, 1
            call kbc_get
            jc .kbd                         ; no ID byte: a keyboard
            mov si, msg_ps2mouse
            mov byte [cs:v_mouse], 1
            jmp .say
.kbd:       mov dx, OSD_CFG
            mov al, 1
            out dx, al
            mov si, msg_ps2kbd
.say:       call puts
.none:      call kbc_flush
            mov al, 60h
            call kbc_cmd
            mov al, bh
            call kbc_data
.out:       sti
            cmp byte [cs:v_mouse], 0        ; no mouse: the BIOS's INT 15h C2xx
            jne .ret                        ; would wait for it for ever
            cli
            mov eax, [es:15h * 4]
            mov [cs:v_old15], eax
            mov word [es:15h * 4], int15
            mov [es:15h * 4 + 2], cs
            sti
.ret:       pop es
            popad
            ret

; INT 15h when there is no PS/2 mouse: the pointing device services (AH=C2h)
; fail with AH=03h (interface error), as on a PC with no mouse port in use.
int15:      cmp ah, 0C2h
            je .nomouse
            jmp far [cs:v_old15]
.nomouse:   mov ah, 03h
            push bp
            mov bp, sp
            or byte [bp + 6], 1             ; CF in the caller's flags
            pop bp
            iret

kbc_wait:   push cx                         ; until the 8042 input buffer is free
            xor cx, cx
.w:         in al, 64h
            test al, 2
            loopnz .w
            pop cx
            ret
kbc_cmd:    push ax
            call kbc_wait
            pop ax
            out 64h, al
            ret
kbc_data:   push ax
            call kbc_wait
            pop ax
            out 60h, al
            ret
kbc_flush:  push cx
            mov cx, 16
.f:         in al, 64h
            test al, 1
            jz .x
            in al, 60h
            loop .f
.x:         pop cx
            ret
; empty the 8042 until nothing has come for a few milliseconds (at most 255 bytes)
kbc_quiet:  push ax
            push cx
            mov ah, 255
.q:         mov cx, 4096
.w:         in al, 64h
            test al, 1
            loopz .w
            jz .x
            in al, 60h
            dec ah
            jnz .q
.x:         pop cx
            pop ax
            ret
; skip bytes from the 8042 until AH comes; CF if a wait is longer than CL ticks
kbc_find:   push bx
            mov bl, 8                       ; other bytes to skip at most
.n:         push cx
            call kbc_get
            pop cx
            jc .x
            cmp al, ah
            je .x                           ; (CF = 0)
            dec bl
            jnz .n
            stc
.x:         pop bx
            ret
; AL = next byte from the 8042 within CL timer ticks (ES = 0), else CF
kbc_get:    push ebx
            sti
            mov ebx, [es:46Ch]
            movzx ecx, cl
            add ebx, ecx
            inc ebx
.g:         in al, 64h
            test al, 1
            jnz .got
            cmp [es:46Ch], ebx
            jb .g
            pop ebx
            stc
            ret
.got:       in al, 60h
            pop ebx
            clc
            ret

init:       pushad
            push ds
            push es
            push cs
            pop ds
            cld
            push cs                         ; fresh variables (and guards) on every start
            pop es
            mov di, VARS
            mov cx, VARS_END - VARS
            xor al, al
            rep stosb
            mov word [drv_a + D_EXTP], ext_a
            mov word [drv_a + D_EXTMAX], EXT_FD
            mov word [drv_c + D_EXTP], ext_c
            mov word [drv_c + D_EXTMAX], EXT_HD
            mov word [drv_d + D_EXTP], ext_d
            mov word [drv_d + D_EXTMAX], EXT_HD
            mov byte [drv_a + D_IDX], 0FFh
            mov byte [drv_c + D_IDX], 0FFh
            mov byte [drv_d + D_IDX], 0FFh
            mov byte [v_sel_c], 0FFh
            mov byte [v_sel_d], 0FFh
            mov byte [v_sel_a], 0FFh
            mov byte [v_boot], 'C'
            mov si, dpt_rom
            mov di, dpt
            mov cx, DPT_LEN
            rep movsb
            call osd_init
            call ps2_detect
            mov si, msg_banner
            call puts

            call pick_card
            jc .fail
            call load_card
            mov al, [v_cs]
            mov [v_home], al
            mov ah, [v_hc]
            mov [v_other_hc], ah            ; (home's, if we leave it)
            mov ebx, [v_cfg_clus]
            test ebx, ebx
            jz .home
            xchg eax, ebx
            call clus_lba
            mov [v_home_cfg], eax
            xchg eax, ebx
.home:      mov ah, [v_ccard]               ; home names a card to use
            test ah, ah
            jz .slot
            cmp ah, al
            je .slot
            call switch_card
            jnc .slot
            mov [v_msg], si                 ; it can't be used: say why, stay
            call put_msg
            mov word [v_msg], 0
            mov byte [v_msgcard], 0
            mov si, msg_banner
            call puts
.slot:      mov al, [v_cs]
            call card_name
            call puts
            mov si, msg_found
            call puts
            movzx eax, byte [v_nimg]
            call putdec
            mov si, msg_images
            call puts
            ; mount the chosen images
            mov di, drv_c
            mov al, [v_sel_c]
            call mountmsg
            mov di, drv_d
            mov al, [v_sel_d]
            call mountmsg
            mov di, drv_a
            mov al, [v_sel_a]
            call mountmsg
            call status
            mov si, msg_pressm
            call puts
            ; about 1.5 s for the M key
            push es
            xor ax, ax
            mov es, ax
            mov ebx, [es:46Ch]
            add ebx, 27
.wait:      mov ah, 01h
            int 16h
            jz .nokey
            xor ah, ah
            int 16h
            and al, 0DFh
            cmp al, 'M'
            jne .nokey
            pop es
            call menu
            call status
            jmp .hook
.nokey:     cmp [es:46Ch], ebx
            jb .wait
            pop es
            call crlf

.hook:      call sync_sel
            xor ax, ax
            mov es, ax
            mov eax, [es:13h * 4]
            mov [v_old13], eax
            mov word [es:13h * 4], int13
            mov [es:13h * 4 + 2], cs
            mov eax, [es:19h * 4]
            mov [v_old19], eax
            mov word [es:19h * 4], int19
            mov [es:19h * 4 + 2], cs
            mov eax, [es:09h * 4]
            mov [v_old09], eax
            mov word [es:09h * 4], int09
            mov [es:09h * 4 + 2], cs
            call bda_drives
            mov byte [v_ready], 1
            jmp .out
.fail:      call puts
            call sd_deselect
.out:       mov byte [v_nmi_ok], 1
            xor ax, ax                      ; INT 16h: AH=01h/11h return with
            mov es, ax                      ; interrupts on, as IBM's BIOS does
            mov eax, [es:16h * 4]
            mov [v_old16], eax
            mov word [es:16h * 4], int16
            mov [es:16h * 4 + 2], cs
            pop es
            pop ds
            popad
            retf

; mount_drive, printing the reason if it fails
mountmsg:   cmp al, 0FFh
            je .x
            call mount_drive
            jnc .x
            push si
            mov si, msg_cant
            call puts
            call entry_of
            call putname
            mov si, msg_colon
            call puts
            pop si
            call puts
.x:         ret


; selections for zx386.cfg = what the drives hold now
sync_sel:   push ax
            mov al, 0FFh
            cmp byte [drv_c + D_TYPE], 0
            je .c
            mov al, [drv_c + D_IDX]
.c:         mov [v_sel_c], al
            mov al, 0FFh
            cmp byte [drv_d + D_TYPE], 0
            je .d
            mov al, [drv_d + D_IDX]
.d:         mov [v_sel_d], al
            mov al, 0FFh
            cmp byte [drv_a + D_TYPE], 0
            je .a
            mov al, [drv_a + D_IDX]
.a:         mov [v_sel_a], al
            pop ax
            ret

; ---------------------------------------------------------------------------
; Overlay set-up at POST: the VGA BIOS's 8x16 font (characters 0-127) into
; the overlay, its text cleared, and INT 2 (the Next's NMI button) hooked.

osd_init:   pushad
            push es
            push bp
            mov ax, 1130h                   ; font information: 8x16 font
            mov bh, 06h
            int 10h                         ; ES:BP
            mov dx, OSD_ADDR
            xor al, al
            out dx, al
            inc dx
            out dx, al
            mov dx, OSD_DATA
            mov si, bp
            mov cx, 128 * 16
.f:         mov al, [es:si]
            out dx, al
            inc si
            loop .f
            mov cx, 40 * 20                 ; the pointer is at the text now
            mov al, ' '
.t:         out dx, al
            loop .t
            pop bp
            xor ax, ax
            mov es, ax
            mov eax, [es:02h * 4]
            mov [v_old02], eax
            mov word [es:02h * 4], int02
            mov [es:02h * 4 + 2], cs
            pop es
            popad
            ret

; ---------------------------------------------------------------------------
; NMI menu: the Next's NMI button, at any time, in any video mode. Drawn in
; the overlay; the keyboard is read straight from the 8042 with IRQ 1
; masked, so a game's own keyboard handler doesn't see the keys.

int02:      pushad
            push ds
            push es
            push cs
            pop ds
            cld
            cmp byte [v_osd], 0             ; menu already open: its key loop
            jne .out                        ; sees the button itself
            mov bp, sp                      ; where the NMI stopped the PC
            ; FreeDOS calls us from its stack-switching stub (INT 2 = 0070:0008):
            ; the return is to "cli; add [2],ax", the stub's old SS:SP are above
            ; the flags it pushed, and the PC's own IP/CS/flags are 10 bytes up
            ; that stack (after the stub's DS, AX, DX, BX and a spare word).
            ; ES:SI ends up at the IP, CS, flags frame of the stopped program.
            push ss
            pop es
            lea si, [bp + 36]
            push es
            push si
            les si, [ss:bp + 36]
            cmp word [es:si], 581Fh         ; "pop ds; pop ax": no stack switch,
            jne .sw                         ; the PC's frame is on this stack
            add sp, 4
            push ss
            pop es
            lea si, [bp + 52]
            jmp .gotfr
.sw:        cmp word [es:si], 01FAh
            jne .ownfr
            cmp byte [es:si + 2], 06h
            jne .ownfr
            add sp, 4
            les si, [ss:bp + 42]            ; old SP, old SS
            add si, 10
            jmp .gotfr
.ownfr:     pop si
            pop es
.gotfr:     mov ax, [es:si + 4]             ; the stopped program's flags (IF!)
            mov [v_nmi_fl], ax
            ; An EMS manager (JEMMEX) runs INT 2 in v86 mode as a nested call: the
            ; frame then points at its HLT breakpoint and the program's own IP/CS
            ; is the far return just above it.
            push ds
            lds bx, [es:si]
            cmp byte [bx], 0F4h
            pop ds
            jne .fr
            add si, 6
            mov bx, 4                       ; far return: the stack follows it
            jmp .fr2
.fr:        mov bx, 6                       ; IP, CS, flags
.fr2:       mov ax, [es:si]
            mov [v_nmi_ip], ax
            mov ax, [es:si + 2]
            mov [v_nmi_cs], ax
            add bx, si                      ; the stopped program's stack: the
            mov ax, [es:bx]                 ; top words show who called it
            mov [v_nmi_stk], ax
            mov ax, [es:bx + 2]
            mov [v_nmi_stk + 2], ax
            mov ax, [es:bx + 4]
            mov [v_nmi_stk + 4], ax
.gotip:
            ; timer and interrupt controller state, to tell a stopped timer
            ; from a masked or stuck IRQ
            push es
            xor ax, ax
            mov es, ax
            mov eax, [es:46Ch]
            mov [v_dticks], eax
            pop es
            in al, 21h
            mov [v_dpic], al                ; master IMR
            mov al, 0Bh
            out 20h, al
            in al, 20h
            mov [v_dpic + 1], al            ; master ISR
            mov al, 0Ah
            out 20h, al
            in al, 20h
            mov [v_dpic + 2], al            ; master IRR
            in al, 0A1h
            mov [v_dpic + 3], al            ; slave IMR
            mov al, 0Bh
            out 0A0h, al
            in al, 0A0h
            mov [v_dpic + 4], al            ; slave ISR
            mov al, 0Ah
            out 0A0h, al
            mov al, 0C2h                    ; PIT read-back: channel 0 status
            out 43h, al
            in al, 40h
            mov [v_dpit], al
            xor al, al                      ; and its count
            out 43h, al
            in al, 40h
            mov [v_dpit + 1], al
            in al, 40h
            mov [v_dpit + 2], al
            cmp byte [v_nmi_ok], 0
            je .out
            in al, 21h
            mov [v_imr], al
            or al, 02h
            out 21h, al
            mov byte [v_osd], 1
            mov al, [v_cs]
            mov [v_act], al
            mov word [v_msg], 0
            mov byte [v_msgcard], 0
            mov al, [v_ncur]
            cmp al, [v_nimg]
            jb .cur
            mov byte [v_ncur], 0
.cur:       call nm_draw
            mov dx, OSD_CTRL
            mov al, 1
            out dx, al
            call nm_release
.key:       call nm_key
            mov word [v_msg], 0
            mov byte [v_msgcard], 0
            cmp al, 0FFh                    ; NMI again
            je .close
            cmp al, 01h                     ; Esc
            je .close
            cmp al, 1Ch                     ; Enter
            je .close
            cmp al, 48h                     ; up
            jne .k1
            cmp byte [v_ncur], 0
            je .key
            dec byte [v_ncur]
            jmp .redraw
.k1:        cmp al, 50h                     ; down
            jne .k2
            mov al, [v_ncur]
            inc al
            cmp al, [v_nimg]
            jae .key
            mov [v_ncur], al
            jmp .redraw
.k2:        cmp al, 1Eh                     ; A: into A: now
            jne .k3
            mov ah, [v_cs]                  ; the other card: next start
            mov di, v_sel_a
            cmp ah, [v_act]
            jne .sel
            cmp byte [v_nimg], 0
            je .key
            mov al, [v_ncur]
            cmp byte [drv_a + D_TYPE], 0
            je .pa
            cmp al, [drv_a + D_IDX]
            jne .pa
            mov al, 0FFh                    ; the same image again: empty A:
.pa:        mov di, drv_a
            mov byte [v_lazy], 1
            call mount_drive
            mov byte [v_lazy], 0
            jnc .pok
            mov [v_msg], si
            jmp .redraw
.pok:       call bda_drives
            mov al, 0FFh
            cmp byte [drv_a + D_TYPE], 0
            je .pas
            mov al, [drv_a + D_IDX]
.pas:       mov [v_sel_a], al
            jmp .redraw
.k3:        mov di, v_sel_c
            cmp al, 2Eh                     ; C: for the next start
            je .sel
            mov di, v_sel_d
            cmp al, 20h                     ; D:
            jne .k4
.sel:       cmp byte [v_nimg], 0
            je .key
            mov al, [v_ncur]
            cmp al, [di]
            jne .sset
            mov al, 0FFh
.sset:      mov [di], al
            mov word [v_msg], msg_nnext
            jmp .redraw
.k4:        cmp al, 30h                     ; B: boot drive
            jne .k5
            xor byte [v_boot], 'A' ^ 'C'
            mov word [v_msg], msg_nnext
            jmp .redraw
.k5:        cmp al, 1Fh                     ; S: save zx386.cfg
            jne .k6
            mov word [v_msg], msg_nbusy
            cmp byte [v_busy], 0            ; the NMI came in the middle of
            jne .redraw                     ; a disk transfer: not now
            call save_cfg
            mov [v_msg], si
            jmp .redraw
.k6:        cmp al, 25h                     ; K: the other card, next start
            jne .kr
            mov byte [v_ncur], 0
            mov al, [v_cs]
            cmp al, [v_act]
            je .kother
            call view_back
            jmp .redraw
.kother:    mov word [v_msg], msg_nbusy
            cmp byte [v_busy], 0
            jne .redraw
            call view_other
            mov [v_msg], si
            jc .redraw
            mov word [v_msg], msg_nnext
            jmp .redraw
.kr:        cmp al, 13h                     ; R: restart the PC
            jne .k7
            call nm_hide
            mov al, 0FEh                    ; 8042 reset line
            out 64h, al
            jmp $
.k7:        cmp al, 2Dh                     ; X: back to the Next
            jne .key
            mov dx, OSD_CTRL
            mov al, 80h
            out dx, al
            jmp $
.redraw:    call nm_draw
            jmp .key
.close:     mov al, [v_cs]
            cmp al, [v_act]
            je .hide
            call view_back
            mov byte [v_ncur], 0
.hide:      call nm_hide
            call nm_release
            mov cx, 0                       ; let the last key's release go by
.dr:        in al, 64h
            test al, 1
            jz .dn
            in al, 60h
.dn:        loop .dr
            mov al, [v_imr]
            out 21h, al
.out:       pop es
            pop ds
            popad
            iret

nm_hide:    push ax
            push dx
            mov dx, OSD_CTRL
            xor al, al
            out dx, al
            mov byte [v_osd], 0
            pop dx
            pop ax
            ret

; wait until the NMI button is up
nm_release: push ax
            push dx
            mov dx, OSD_CTRL
.w:         in al, dx
            test al, 40h
            jnz .w
            pop dx
            pop ax
            ret

; AL = next key pressed (set 1 make code), 0FFh for the NMI button
nm_key:     push dx
.l:         in al, 64h
            test al, 1
            jz .nmi
            test al, 20h                    ; mouse byte: not ours
            in al, 60h
            jnz .l
            cmp al, 0E0h
            je .l
            test al, 80h                    ; key up
            jnz .l
            pop dx
            ret
.nmi:       mov dx, OSD_CTRL
            in al, dx
            test al, 40h
            jz .l
            mov al, 0FFh
            pop dx
            ret

nm_draw:    pushad
            xor al, al
            call osd_row
            mov byte [v_inv], 80h
            mov si, msg_ntitle
            call puts
            call osd_eol
            mov byte [v_inv], 0
            mov al, 1
            call osd_row
            mov si, msg_ncard
            call puts
            mov al, [v_cs]
            call card_name
            call puts
            mov si, msg_nkeyk
            cmp al, [v_act]
            je .kk
            mov si, msg_nkeyb
.kk:        call puts
            call osd_eol
            ; images, 12 rows, scrolled to show the cursor
            xor bl, bl
            mov al, [v_ncur]
            cmp al, 12
            jb .top
            sub al, 11
            mov bl, al
.top:       mov bh, 2                       ; row
.r:         mov al, bh
            call osd_row
            cmp bh, 2
            jne .ent
            cmp byte [v_nimg], 0
            jne .ent
            mov si, msg_noimg
            call puts
            jmp .eol
.ent:       cmp bl, [v_nimg]
            jae .eol
            mov al, ' '
            cmp bl, [v_ncur]
            jne .m
            mov al, '>'
.m:         call putc
            mov al, ' '
            call putc
            mov al, bl
            call entry_of
            call putname
            mov al, 15
            call osd_col
            mov eax, [si + LE_SIZEB]
            call putsize
            mov al, 25
            call osd_col
            mov ah, [v_sel_a]               ; A:'s image: now, or on the other
            mov al, [v_cs]                  ; card at the next start
            cmp al, [v_act]
            mov al, bl
            jne .ta
            cmp byte [drv_a + D_TYPE], 0
            je .na
            mov ah, [drv_a + D_IDX]
.ta:        cmp al, ah
            jne .na
            mov si, msg_ta
            call puts
.na:        cmp al, [v_sel_c]
            jne .nc
            mov si, msg_tc
            call puts
.nc:        cmp al, [v_sel_d]
            jne .eol
            mov si, msg_td
            call puts
.eol:       call osd_eol
            inc bl
            inc bh
            cmp bh, 14
            jb .r
            mov al, 14
            call osd_row
            call osd_eol
            mov al, 15
            call osd_row
            mov al, [v_act]
            cmp al, [v_cs]
            je .now
            mov si, msg_nusing              ; (the names are on that card)
            call puts
            call card_name
            call puts
            mov si, msg_oncard
            jmp .nowe
.now:       mov si, msg_nnow
            call puts
            mov al, 'C'
            mov di, drv_c
            call nm_drv
            mov al, 'D'
            mov di, drv_d
            call nm_drv
            mov si, msg_empty
.nowe:      call puts
            call osd_eol
            mov al, 16
            call osd_row
            mov si, msg_nboot
            call puts
            mov al, [v_boot]
            call putc
            mov al, ':'
            call putc
            call osd_eol
            mov al, 17
            call osd_row
            mov si, msg_nkeys1
            mov al, [v_cs]
            cmp al, [v_act]
            je .ky
            mov si, msg_nkeys1o
.ky:        call puts
            call osd_eol
            mov al, 18
            call osd_row
            mov si, msg_nkeys2
            call puts
            call osd_eol
            mov al, 19
            call osd_row
            call put_msg
            call osd_eol
            popad
            ret

; AL as 2 hex digits
puthex2:    push ax
            shr al, 4
            call .n
            pop ax
            push ax
            call .n
            pop ax
            ret
.n:         and al, 15
            add al, '0'
            cmp al, '9'
            jbe .p
            add al, 7
.p:         jmp putc

; AX as 4 hex digits
puthex4:    push cx
            mov cx, 4
.d:         rol ax, 4
            push ax
            and al, 15
            add al, '0'
            cmp al, '9'
            jbe .p
            add al, 7
.p:         call putc
            pop ax
            loop .d
            pop cx
            ret

; " C: NAME" for drive DI now (letter AL)
nm_drv:     pushad
            call putc
            mov al, ':'
            call putc
            cmp byte [di + D_TYPE], 0
            jne .i
            mov al, '-'
            call putc
            jmp .e
.i:         mov al, [di + D_IDX]
            call entry_of
            call putname
.e:         mov al, ' '
            call putc
            popad
            ret

; spaces up to column AL
osd_col:    push ax
            mov ah, al
.l:         cmp [cs:v_ocol], ah
            jae .e
            mov al, ' '
            call putc
            jmp .l
.e:         pop ax
            ret

; BIOS data area: hard disk count and floppy drive bits
bda_drives: push es
            push ax
            xor ax, ax
            mov es, ax
            xor al, al
            cmp byte [drv_c + D_TYPE], 0
            je .d
            inc al
.d:         cmp byte [drv_d + D_TYPE], 0
            je .n
            inc al
.n:         mov [es:475h], al
            cmp byte [drv_a + D_TYPE], 0
            je .x
            or byte [es:410h], 01h          ; a floppy drive
            and byte [es:410h], 3Fh         ; one of them
.x:         pop ax
            pop es
            ret

; ---------------------------------------------------------------------------
; INT 19h: boot from A: or C: as chosen; the BIOS's own order if that fails

int19:      sti
            push cs
            pop ds
            xor ax, ax
            mov ss, ax
            mov sp, 7C00h
            mov dl, 00h
            cmp byte [v_boot], 'A'
            jne .c
            cmp byte [drv_a + D_TYPE], 0
            jne .try
.c:         mov dl, 80h
            cmp byte [drv_c + D_TYPE], 0
            je .bios
.try:       mov si, 3
.rd:        xor ax, ax
            mov es, ax
            mov bx, 7C00h
            mov ax, 0201h
            mov cx, 0001h
            xor dh, dh
            push dx
            int 13h
            pop dx
            jnc .ok
            dec si
            jnz .rd
            jmp .bios
.ok:        cmp word [es:7DFEh], 0AA55h
            jne .bios
            xor ax, ax
            mov ds, ax
            jmp 0:7C00h
.bios:      jmp far [cs:v_old19]

; ---------------------------------------------------------------------------
; INT 09h: Ctrl+Alt+F11 puts the next floppy image in A:

int09:      push ax
            in al, 60h
            cmp al, 57h                     ; F11 pressed
            jne .chain
            push ds
            xor ax, ax
            mov ds, ax
            mov al, [417h]
            pop ds
            and al, 0Ch
            cmp al, 0Ch                     ; Ctrl and Alt
            jne .chain
            call swap_a
.chain:     pop ax
            jmp far [cs:v_old09]

; INT 16h AH=01h/11h (key waiting?): IBM's AT BIOS returns with RETF 2, so
; the caller gets IF=1 back whatever it had; the Bochs BIOS returns with IRET.
; Games rely on it: MechWarrior's joystick test leaves interrupts off when no
; joystick answers and its menu waits on timer ticks after polling INT 16h.
int16:      cmp ah, 01h
            je .chk
            cmp ah, 11h
            je .chk
            jmp far [cs:v_old16]
.chk:       pushf
            call far [cs:v_old16]
            sti
            retf 2

swap_a:     pushad
            push ds
            push es
            push cs
            pop ds
            movzx cx, byte [v_nimg]
            jcxz .x
            mov bl, [drv_a + D_IDX]         ; 0FFh: start from the first
.next:      inc bl
            cmp bl, [v_nimg]
            jb .t
            xor bl, bl
.t:         mov al, bl
            call entry_of
            cmp dword [si + LE_SIZEB], 2880 * 1024
            ja .skip
            mov di, drv_a
            mov byte [v_lazy], 1
            call mount_drive
            mov byte [v_lazy], 0
            jnc .shown
.skip:      loop .next
            jmp .x
.shown:     call bda_drives
            ; show the name at the top right if the screen is in text mode
            xor ax, ax
            mov es, ax
            cmp byte [es:449h], 3
            ja .x
            mov ax, 0B800h
            mov es, ax
            mov di, (80 - 16) * 2
            mov al, bl
            call entry_of
            mov ah, 70h
            mov al, 'A'
            stosw
            mov al, ':'
            stosw
            mov al, ' '
            stosw
            mov cx, 11
.w:         mov al, [si]
            stosw
            inc si
            cmp cx, 4
            jne .w2
            mov al, '.'
            stosw
.w2:        loop .w
.x:         pop es
            pop ds
            popad
            ret

; ---------------------------------------------------------------------------
; INT 13h for A: (00h), C: (80h) and D: (81h)

; Stack frame after the pushes below:
F_ES        equ 0
F_DS        equ 2
F_EDI       equ 4                   ; pushad, from the lowest address:
F_ESI       equ 8                   ;   EDI ESI EBP ESP EBX EDX ECX EAX
F_EBX       equ 20
F_EDX       equ 24
F_ECX       equ 28
F_EAX       equ 32
F_IP        equ 36
F_FLAGS     equ 40

int13:      cmp dl, 80h
            je .c
            cmp dl, 81h
            je .d
            test dl, dl
            jnz .chain
            cmp byte [cs:drv_a + D_TYPE], 0
            je .chain
            mov word [cs:v_drv], drv_a
            jmp .ours
.d:         cmp byte [cs:drv_d + D_TYPE], 0
            je .chain
            mov word [cs:v_drv], drv_d
            jmp .ours
.c:         cmp ah, 0E0h                    ; card access works without a C:
            jae .cc
            cmp byte [cs:drv_c + D_TYPE], 0
            je .chain
.cc:        mov word [cs:v_drv], drv_c
            jmp .ours
.chain:     jmp far [cs:v_old13]
.ours:      sti
            pushad
            push ds
            push es
            mov bp, sp
            push cs
            pop ds
            mov byte [v_busy], 1
            cld
            mov byte [v_raw], 0
            mov di, [v_drv]
            cmp byte [di + D_PEND], 0
            je .go
            call load_ext
            jnc .go
            mov byte [di + D_TYPE], 0
            mov ah, 0AAh                    ; drive not ready
            jmp err
.go:            mov al, [bp + F_EAX + 1]        ; AH: function
            cmp al, 02h
            je fn_read
            cmp al, 03h
            je fn_write
            cmp al, 08h
            je fn_params
            cmp al, 15h
            je fn_type
            cmp al, 01h
            je fn_status
            cmp al, 00h
            je ok
            cmp al, 04h
            je ok
            cmp byte [di + D_TYPE], 1
            je .floppy
            cmp al, 41h
            je fn_extcheck
            cmp al, 42h
            je fn_extread
            cmp al, 43h
            je fn_extwrite
            cmp al, 48h
            je fn_extparams
            cmp al, 0E0h
            je fn_cardinfo
            cmp al, 0E1h
            je fn_cardread
            cmp al, 0E2h
            je fn_cardwrite
            cmp al, 09h
            je ok
            cmp al, 0Ch
            je ok
            cmp al, 0Dh
            je ok
            cmp al, 10h
            je ok
            cmp al, 11h
            je ok
            cmp al, 14h
            je ok
            cmp al, 44h                     ; extended verify / seek
            je ok
            cmp al, 47h
            je ok
            jmp .bad
.floppy:    cmp al, 16h
            je fn_changed
            cmp al, 05h                     ; format a track: nothing to do
            je ok
            cmp al, 17h
            je ok
            cmp al, 18h
            je ok
.bad:       mov ah, 01h                     ; invalid function
            jmp err

ok:         xor ah, ah
ok_ah:      mov [v_status], ah
            mov [bp + F_EAX + 1], ah
            and word [bp + F_FLAGS], 0FFFEh
            jmp leave13
err:        mov [v_status], ah
            mov [bp + F_EAX + 1], ah
            or word [bp + F_FLAGS], 1
leave13:    mov byte [cs:v_busy], 0
            pop es
            pop ds
            popad
            iret

fn_status:  mov ah, [v_status]
            mov [bp + F_EAX], ah            ; AL = last status
            xor ah, ah
            mov [v_status], ah
            mov [bp + F_EAX + 1], ah
            and word [bp + F_FLAGS], 0FFFEh
            jmp leave13

fn_changed: xor ah, ah
            xchg ah, [di + D_CHG]
            test ah, ah
            jz ok
            mov ah, 06h                     ; disk changed
            jmp err

; CHS read / write: AL count, CH cylinder low, CL sector | cylinder 9:8 << 6,
; DH head, ES:BX buffer.
fn_read:    mov byte [v_wr], 0
            jmp chs
fn_write:   mov byte [v_wr], 1
chs:        movzx eax, byte [bp + F_ECX + 1]    ; CH
            movzx ebx, byte [bp + F_ECX]        ; CL
            mov ecx, ebx
            and ecx, 0C0h
            shl ecx, 2
            or eax, ecx                         ; cylinder
            movzx ecx, word [di + D_HEADS]
            mul ecx
            movzx ecx, byte [bp + F_EDX + 1]    ; DH: head
            add eax, ecx
            movzx ecx, word [di + D_SPT]
            mul ecx
            and ebx, 3Fh
            jz .bad
            dec ebx
            add eax, ebx                        ; LBA
            movzx ecx, byte [bp + F_EAX]        ; AL: count
            mov dx, [bp + F_ES]
            mov bx, [bp + F_EBX]
            call xfer
            mov al, [v_done]
            mov [bp + F_EAX], al
            jc err
            jmp ok
.bad:       mov ah, 04h
            jmp err

; EAX = LBA, ECX = count, DX:BX = buffer, [v_drv] = drive, [v_raw] = 1 for
; card blocks. AH = status, CF on error.
xfer:       mov byte [v_done], 0
            test ecx, ecx
            jz .ok
            cmp byte [v_raw], 0
            jne .addr
            mov di, [v_drv]
            mov esi, eax
            add esi, ecx
            jc .range
            cmp esi, [di + D_SECS]
            ja .range
.addr:      mov di, bx
            shr di, 4
            add dx, di
            mov es, dx
            and bx, 0Fh
            mov di, bx
.s:         push eax
            cmp byte [v_raw], 0
            jne .card
            call map                        ; image block -> card block
.card:      cmp byte [v_wr], 0
            jne .w
            call sd_read
            jmp .chk
.w:         call sd_write
.chk:       pop eax
            jc .io
            inc byte [v_done]
            inc eax
            mov dx, es
            add dx, 20h
            mov es, dx
            dec ecx
            jnz .s
.ok:        xor ah, ah
            clc
            ret
.range:     mov ah, 04h                     ; sector not found
            stc
            ret
.io:        mov ah, 04h
            cmp byte [v_wr], 0
            je .rio
            mov ah, 0CCh                    ; write fault
.rio:       stc
            ret

fn_params:  mov ax, [di + D_CYLS]
            dec ax                          ; last cylinder
            mov [bp + F_ECX + 1], al        ; CH
            shl ah, 6
            mov al, [di + D_SPT]
            or al, ah
            mov [bp + F_ECX], al            ; CL
            mov al, [di + D_HEADS]
            dec al
            mov [bp + F_EDX + 1], al        ; DH: last head
            mov byte [bp + F_EAX], 0
            cmp byte [di + D_TYPE], 1
            je .fd
            push es
            xor ax, ax
            mov es, ax
            mov al, [es:475h]
            pop es
            mov [bp + F_EDX], al            ; DL: hard disks
            jmp ok
.fd:        mov byte [bp + F_EDX], 1        ; DL: floppy drives
            mov al, [di + D_FTYPE]
            mov [bp + F_EBX], al            ; BL: drive type
            mov al, [di + D_SPT]
            mov [dpt + 4], al
            mov [bp + F_ES], cs             ; ES:DI: parameter table
            mov word [bp + F_EDI], dpt
            jmp ok

fn_type:    cmp byte [di + D_TYPE], 1
            jne .hd
            mov ah, 02h                     ; floppy with change line
            jmp .set
.hd:        mov eax, [di + D_SECS]
            mov [bp + F_EDX], ax
            shr eax, 16
            mov [bp + F_ECX], ax
            mov ah, 03h                     ; fixed disk
.set:       mov [bp + F_EAX + 1], ah
            mov byte [v_status], 0
            and word [bp + F_FLAGS], 0FFFEh
            jmp leave13

fn_extcheck:
            cmp word [bp + F_EBX], 55AAh
            jne .no
            mov word [bp + F_EBX], 0AA55h
            mov word [bp + F_ECX], 0001h    ; packet functions 42h-44h, 47h, 48h
            mov ah, 21h                     ; version 1.1
            mov [bp + F_EAX + 1], ah
            and word [bp + F_FLAGS], 0FFFEh
            jmp leave13
.no:        mov ah, 01h
            jmp err

; Packet at caller's DS:SI: +2 count, +4 offset, +6 segment, +8 LBA (64-bit)
fn_cardread:
            mov byte [v_raw], 1
fn_extread: mov byte [v_wr], 0
            jmp ext
fn_cardwrite:
            mov byte [v_raw], 1
fn_extwrite:
            mov byte [v_wr], 1
ext:        mov es, [bp + F_DS]
            mov si, [bp + F_ESI]
            mov ah, 04h
            cmp dword [es:si + 12], 0       ; LBA above 2 TB
            jne err
            mov eax, [es:si + 8]
            movzx ecx, word [es:si + 2]
            mov bx, [es:si + 4]
            mov dx, [es:si + 6]
            push es
            push si
            call xfer
            pop si
            pop es
            pushf
            movzx cx, byte [v_done]
            mov [es:si + 2], cx
            popf
            jc err
            jmp ok

fn_extparams:
            mov es, [bp + F_DS]
            mov si, [bp + F_ESI]
            mov ah, 01h
            cmp word [es:si], 1Ah
            jb err
            mov word [es:si], 1Ah
            mov word [es:si + 2], 0002h     ; CHS values valid
            movzx eax, word [di + D_CYLS]
            mov [es:si + 4], eax
            movzx eax, word [di + D_HEADS]
            mov [es:si + 8], eax
            movzx eax, word [di + D_SPT]
            mov [es:si + 12], eax
            mov eax, [di + D_SECS]
            mov [es:si + 16], eax
            mov dword [es:si + 20], 0
            mov word [es:si + 24], 512
            jmp ok

; E0h: BX = 'ZX', CX = version, ES:DI = card information (cardinfo below)
fn_cardinfo:
            mov word [bp + F_EBX], 'ZX'
            mov word [bp + F_ECX], 0100h
            mov [bp + F_ES], cs
            mov word [bp + F_EDI], cardinfo
            jmp ok

; ---------------------------------------------------------------------------

msg_banner: db 'ZX386 SD disk: ', 0
msg_ps2mouse: db 'PS/2 port: mouse', 13, 10, 0
msg_ps2kbd: db 'PS/2 port: keyboard', 13, 10, 0
msg_nocard: db 'no SD card', 13, 10, 0
msg_rderr:  db 'card read error', 13, 10, 0
msg_nofat:  db 'no FAT16/FAT32 partition', 13, 10, 0
msg_nodir:  db 'no /machines/zx386 folder', 13, 10, 0
msg_int:    db 'internal', 0
msg_ext:    db 'external', 0
msg_found:  db ' card ok, ', 0
msg_images: db ' disk images', 13, 10, 0
msg_cant:   db 'Cannot use ', 0
msg_ntitle: db ' ZX386 disks                   NMI menu', 0
msg_ta:     db ' A:', 0
msg_tc:     db ' C:', 0
msg_td:     db ' D:', 0
msg_nnow:   db 'Now:', 0
msg_ndbg:   db 'T:', 0
msg_ndbgm:  db ' ', 0
msg_ndbgs:  db ' / ', 0
msg_nboot:  db 'Next start (C:, D:, boot): boot ', 0
msg_ncard:  db 'SD card: ', 0
msg_nkeyk:  db '    K: switch card', 0
msg_nkeyb:  db ', next start  K: back', 0
msg_nusing: db 'Now running from the ', 0
msg_oncard: db ' card'          ; (and the 0)
msg_empty:  db 0
msg_nkeys1o: db 'A/C/D, B: for the next start with it', 0
msg_nkeys1: db 'A: floppy now  C/D: next start  B: boot', 0
msg_nkeys2: db 'S: save  R: restart  X: Next  Esc: back', 0
msg_nnext:  db 'For the next start: S saves it.', 0
msg_nbusy:  db 'Disk busy: go back and try again.', 0
msg_colon:  db ': ', 0
msg_frag:   db 'it is in too many pieces: run .DEFRAG on it in NextZXOS', 13, 10, 0
msg_notfd:  db 'it is not a floppy disk size', 13, 10, 0
msg_pressm: db 'Press M for the disk menu', 0
msg_sep:    db '   ', 0
msg_bootfrom: db '   boot ', 0
msg_kb:     db ' KB', 0
msg_mbs:    db ' MB', 0
msg_nat:    db 'At ', 0
msg_nfl:    db ' F', 0
msg_menu:   db 'ZX386 disks: images in /machines/zx386 on the ', 0
msg_menu2:  db ' SD card', 13, 10, 13, 10, 0
msg_card:   db ' card: ', 0
msg_noimgs: db 'no disk images', 13, 10, 0
msg_noimg:  db '  (no .img files)', 13, 10, 0
msg_keys:   db 13, 10, 'Up/Down choose an image, then C, D or A puts it in that drive'
            db 13, 10, '(the same key again empties the drive). B: boot from A: or C:.'
            db 13, 10, 'K: switch to the other SD card. S: save to zx386.cfg. Enter: start.'
            db 13, 10, 'In DOS, Ctrl+Alt+F11 puts the next floppy image in A:.', 13, 10, 13, 10, 0
msg_saved:  db 'Saved.', 13, 10, 0
msg_part:   db 'Card saved. Drives not: no zx386.cfg.', 13, 10, 0
msg_nohome: db 'Cannot save: no zx386.cfg on boot card.', 13, 10, 0
msg_nocfg:  db 'Cannot save: there is no zx386.cfg in /machines/zx386.', 13, 10, 0
name_machines: db 'MACHINES   '
name_zx386:    db 'ZX386      '
name_cfg:      db 'ZX386   CFG'
name_rom:      db 'SDDISK  ROM'
name_fw:       db 'TBBLUE  FW '
txt_hdd:    db 'HDD.IMG', 0
txt_boot:   db 'BOOT=', 0

; diskette parameter table (INT 13h 08h for A:). fn_params changes it, so init
; copies it to dpt: a change in here would break the ROM's checksum.
dpt_rom:    db 0AFh, 02h, 25h, 02h, 18, 1Bh, 0FFh, 6Ch, 0F6h, 0Fh, 08h
DPT_LEN     equ $ - dpt_rom

; ---------------------------------------------------------------------------
; Variables. They live in RAM just past the ROM image (the loader copied the
; ROM into RAM), outside the part the BIOS checksums, so that the ROM is still
; valid when the PC restarts (RESET, Ctrl+Alt+Del, the menu's R) without the
; ROMs being reloaded. init clears them all each time it runs.
;
; The BIOS's ROM scan looks for 55 AA at VARS (it rounds the ROM's size up to
; 2 KB, so VARS is too) and every 2 KB after it, so a
; guard word that init sets to zero sits at each of those places.

            db 0                    ; checksum byte (mkrom.py)
ROM_BYTES   equ ($ - rom_start + 511) / 512 * 512
VARS        equ (ROM_BYTES + 2047) / 2048 * 2048

            absolute VARS
guard0:     resw 1

            alignb 4
; card information for INT 13h E0h (NEWDISK): keep this order
cardinfo:
v_part_lba: resd 1                ; +0  FAT partition start
v_fat_lba:  resd 1                ; +4  first FAT
v_fat_size: resd 1                ; +8  blocks per FAT
v_data_lba: resd 1                ; +12 cluster 2
v_root_clus: resd 1               ; +16 root directory cluster (0: FAT16)
v_zx_clus:  resd 1                ; +20 /MACHINES/ZX386 cluster
v_fsinfo:   resd 1                ; +24 FSInfo block (FAT32)
v_nclus:    resd 1                ; +28 clusters
v_spc:      resb 1                ; +32 blocks per cluster
v_nfats:    resb 1                ; +33 number of FATs
v_fat32:    resb 1                ; +34 1: FAT32
v_hc:       resb 1                ; +35 1: SDHC (block addressing)
v_root_lba: resd 1                ; +36 FAT16 root directory
v_root_secs: resw 1               ; +40
            resw 1
v_fat_cached: resd 1              ; +44 FAT block in fatbuf: set to 0FFFFFFFFh
                                ;     after changing the card's FAT
CARDINFO_LEN equ $ - cardinfo
v_old13:    resd 1
v_old19:    resd 1
v_old09:    resd 1
v_old16:    resd 1
v_dir_clus: resd 1
v_cfg_clus: resd 1
v_drv:      resw 1
v_msg:      resw 1
v_cs:       resb 1
v_v2:       resb 1
v_ready:    resb 1
v_status:   resb 1
v_wr:       resb 1
v_raw:      resb 1
v_done:     resb 1
v_nimg:     resb 1
v_cur:      resb 1
v_sel_c:    resb 1
v_sel_d:    resb 1
v_sel_a:    resb 1
v_boot:     resb 1
v_lazy:     resb 1
v_osd:      resb 1                ; 1: putc writes to the overlay (NMI menu)
v_ocol:     resb 1
v_inv:      resb 1
v_ncur:     resb 1
v_imr:      resb 1
v_busy:     resb 1                ; inside INT 13h
v_nmi_ok:   resb 1
v_mouse:    resb 1                ; 1: a mouse answered on the PS/2 port
            alignb 4
v_old02:    resd 1
v_nmi_ip:   resw 1
v_nmi_cs:   resw 1
v_nmi_stk:  resw 3
v_nmi_fl:   resw 1
v_dticks:   resd 1
v_dpic:     resb 5
v_dpit:     resb 3
v_old15:    resd 1
v_name:     resb 11
dpt:        resb DPT_LEN
v_best:     resb 1                ; pick_card: best score so far and its card
v_best_cs:  resb 1
v_carderr:  resw 1
v_home:     resb 1                ; the card found by pick_card
v_act:      resb 1                ; NMI menu: the card DOS is using
v_msgcard:  resb 1                ; the card v_msg is about, 0 none
v_back:     resb 1                ; view_copy's direction
v_ccard:    resb 1                ; card named in the ZX386.CFG read last, 0 none
v_other_hc: resb 1                ; v_hc of the started card not in use
v_smsg:     resw 1
v_home_cfg: resd 1                ; home's ZX386.CFG (card block), 0 none
            alignb 4
drv_a:      resb D_SIZE
drv_c:      resb D_SIZE
drv_d:      resb D_SIZE
imglist:    resb MAXIMG * LE_SIZE
            alignb 16
secbuf:     resb 512
fatbuf:     resb 512
            resb 2048 - ($ - VARS)  ; (fails to assemble if the above outgrows 2 KB)
guard1:     resw 1
ext_c:      resb EXT_HD * 8
ext_a:      resb EXT_FD * 8
            resb 4096 - ($ - VARS)
guard2:     resw 1
ext_d:      resb EXT_HD * 8
viewsave:   resb VIEW_LEN
VARS_END    equ $
