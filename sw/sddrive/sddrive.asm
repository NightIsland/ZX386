; SDDRIVE: the ZX386's SD card as a DOS drive letter.
;
;   SDDRIVE [d:]     make the card's FAT32/FAT16 file system drive d:
;                    (default: the first free letter from E:)
;   SDDRIVE /U       remove SDDRIVE from memory
;
; A network redirector (INT 2Fh, AH=11h), like a network drive: DOS passes it
; whole-file requests (open, read, write, find, delete...) and SDDRIVE does
; them on the card's FAT itself, through the ZX386 disk ROM's raw card
; functions (INT 13h, DL=80h, AH=E0h card information, E1h read, E2h write).
; So it needs the ZX386 disk ROM v2, DOS 4 or later (FreeDOS, MS-DOS 5-6).
;
; Short (8.3) names only: files with long names show under their short
; names (e.g. MYGAME~1.ZIP), and new files get short names. Disk images in
; \MACHINES\ZX386 (*.IMG, *.IMA) are read-only through SDDRIVE, because the disk ROM
; may be using them as A:, C: or D:.
;
; Build: nasm -f bin sddrive.asm -o SDDRIVE.COM

bits 16
cpu 386
org 100h

MPX         equ 0D3h                ; INT 2Fh AX=D300h: install check

; Swappable data area (DOS 4+ layout)
SDA_DTA     equ 0Ch
SDA_FN1     equ 9Eh
SDA_FN2     equ 11Eh
SDA_FOUND   equ 1B3h
SDA_ATTR    equ 24Dh
SDA_CDS     equ 282h
SDA_SPACT   equ 2DDh
SDA_SPMODE  equ 2E1h

; System file table entry
SFT_COUNT   equ 00h
SFT_MODE    equ 02h
SFT_ATTR    equ 04h
SFT_DEV     equ 05h
SFT_DRVPTR  equ 07h
SFT_CLO     equ 0Bh                 ; first cluster, low word (ours)
SFT_TIME    equ 0Dh
SFT_DATE    equ 0Fh
SFT_SIZE    equ 11h
SFT_POS     equ 15h
SFT_CHI     equ 19h                 ; first cluster, high word (ours)
SFT_DLBA    equ 1Bh                 ; card block of the directory entry (ours)
SFT_DENT    equ 1Fh                 ; entry in that block (ours)
SFT_NAME    equ 20h

; directory entry
DE_ATTR     equ 0Bh
DE_CTIME    equ 0Eh
DE_CDATE    equ 10h
DE_ADATE    equ 12h
DE_CHI      equ 14h
DE_TIME     equ 16h
DE_DATE     equ 18h
DE_CLO      equ 1Ah
DE_SIZE     equ 1Ch

A_RO        equ 01h
A_HID       equ 02h
A_SYS       equ 04h
A_VOL       equ 08h
A_DIR       equ 10h
A_ARC       equ 20h
A_LFN       equ 0Fh

E_NOFILE    equ 2
E_NOPATH    equ 3
E_DENIED    equ 5
E_SAMEDIR   equ 10h
E_NOTSAME   equ 11h
E_NOMORE    equ 12h
E_FAIL      equ 1Fh
E_EXISTS    equ 50h

            jmp install
signature:  db 'SDDRIVE', 0

; ===========================================================================
; Resident part

old2f:      dd 0
sdao:       dw 0                    ; SDA = sdas:sdao
sdas:       dw 0
drive:      db 0                    ; our drive, 0 = A:
rom_ci:     dd 0                    ; the disk ROM's card information

; card information (copied from the ROM at install)
part_lba:   dd 0
fat_lba:    dd 0
fat_size:   dd 0
data_lba:   dd 0
root_clus:  dd 0                    ; 0: FAT16 (fixed root directory)
zx_clus:    dd 0                    ; \MACHINES\ZX386
fsinfo:     dd 0
nclus:      dd 0
spc:        db 0
nfats:      db 0
fat32:      db 0
cshift:     db 0                    ; log2(bytes per cluster)
root_lba:   dd 0
root_secs:  dw 0

; per-call state
r_ax:       dw 0
r_bx:       dw 0
r_cx:       dw 0
r_dx:       dw 0
r_di:       dw 0
r_es:       dw 0
r_cf:       db 0
stkword:    dw 0
old_ss:     dw 0
old_sp:     dw 0
ioerr:      db 0

; caches
sec_lba:    dd -1                   ; block in secbuf
sec_dirty:  db 0
fat_blk:    dd -1                   ; FAT block (relative) in fatbuf
fat_dirty:  db 0
fat_chg:    db 0                    ; FAT written: the ROM's FAT cache is stale
fsi_ok:     db 0                    ; free_cnt / next_free loaded
fsi_dirty:  db 0
free_cnt:   dd -1                   ; -1: unknown
next_free:  dd 2
w_first:    dd 0                    ; chain walk hint: cluster number w_n
w_n:        dd 0                    ;   of the chain from w_first is w_clus
w_clus:     dd 0
dw_dir:     dd -1                   ; directory walk hint (same idea)
dw_n:       dd 0
dw_clus:    dd 0

; search state
pat:        times 11 db 0           ; name pattern ('?' = any)
pat2:       times 11 db 0
sattr:      db 0                    ; DOS search attribute
fmode:      db 0                    ; 0: DOS search rules, 1: any file or directory
f_dir:      dd 0                    ; directory and index of the entry found
f_idx:      dd 0
f_lfn:      dd 0                    ; first long-name entry before it (-1: none)
lfn_run:    dd 0
p_dir:      dd 0                    ; parent directory from resolve
ent:        times 32 db 0           ; a directory entry being built or moved

; transfer state
x_pos:      dd 0
x_left:     dd 0
x_done:     dd 0
x_buf:      dd 0                    ; off, seg
x_first:    dd 0
x_wr:       db 0
x_lba:      dd 0

dap:        db 16, 0
            dw 0, 0, 0
            dd 0, 0
dap_fn:     db 0

; ---------------------------------------------------------------------------
; Which INT 2Fh 11xxh calls we take, and how to tell the drive:
; 1 SFT at ES:DI, 2 SDA first file name, 3 search block at ES:DI, 4 CDS at ES:DI

kinds:      db 0, 2, 0, 2, 0, 2, 1, 1, 1, 1, 1, 1, 4, 0, 2, 2  ; 00-0F
            db 0, 2, 0, 2, 0, 0, 2, 2, 0, 0, 0, 2, 3, 0, 0, 0  ; 10-1F
            db 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2     ; 20-2E

handlers:   dw h_none, h_rmdir, h_none, h_mkdir, h_none, h_chdir, h_close, h_none
            dw h_read, h_write, h_none, h_none, h_space, h_none, h_setattr, h_getattr
            dw h_none, h_rename, h_none, h_delete, h_none, h_none, h_open, h_create
            dw h_none, h_none, h_none, h_ffirst, h_fnext, h_none, h_none, h_none
            dw h_none, h_seekend, h_none, h_none, h_none, h_none, h_none, h_none
            dw h_none, h_none, h_none, h_none, h_none, h_2d, h_spopen

int2f:      cmp ah, 11h
            je .redir
            cmp ax, MPX * 256
            jne .chain
            mov al, 0FFh
            mov bx, 'ZX'
            push cs
            pop es
            iret
.chain:     jmp far [cs:old2f]
.redir:     cmp al, 2Eh
            ja .chain
            push bx
            push ax
            movzx bx, al
            mov bl, [cs:kinds + bx]
            test bl, bl
            jz .no
            cmp bl, 1
            je .k_sft
            cmp bl, 3
            je .k_sdb
            cmp bl, 4
            je .k_cds
            push ds
            lds bx, [cs:sdao]
            mov al, [bx + SDA_FN1]
            cmp byte [bx + SDA_FN1 + 1], ':'
            pop ds
            jne .no
            jmp .letter
.k_cds:     mov al, [es:di]
.letter:    and al, 1Fh
            dec al
            jmp .cmp
.k_sdb:     mov al, [es:di]
            test al, 80h
            jz .no
            and al, 1Fh
            jmp .cmp
.k_sft:     mov ax, [es:di + SFT_DEV]
            test ax, 8000h
            jz .no
            and al, 3Fh
.cmp:       cmp al, [cs:drive]
            jne .no
            pop ax
            pop bx
            jmp ours
.no:        pop ax
            pop bx
            jmp far [cs:old2f]

ours:       mov [cs:r_ax], ax
            mov [cs:r_bx], bx
            mov [cs:r_cx], cx
            mov [cs:r_dx], dx
            mov [cs:r_di], di
            mov [cs:r_es], es
            push bp
            mov bp, sp
            mov bx, [bp + 8]                ; the word DOS pushed before the INT
            mov [cs:stkword], bx
            pop bp
            mov [cs:old_ss], ss
            mov [cs:old_sp], sp
            cli
            push cs
            pop ss
            mov sp, stack_top
            sti
            pushad
            push ds
            push es
            push fs
            push gs
            push cs
            pop ds
            cld
            mov fs, [sdas]
            mov byte [r_cf], 0
            mov byte [ioerr], 0
            movzx bx, byte [r_ax]
%ifdef DEBUG
            call dbg_in
%endif
            mov word [r_ax], 0
            shl bx, 1
            call [handlers + bx]
            jc .err
            call flush
            cmp byte [ioerr], 0
            je .out
            mov ax, E_FAIL
.err:       mov [r_ax], ax
            mov byte [r_cf], 1
            call flush
.out:
%ifdef DEBUG
            call dbg_out
%endif
            pop gs
            pop fs
            pop es
            pop ds
            popad
            cli
            mov ss, [cs:old_ss]
            mov sp, [cs:old_sp]
            sti
            mov ax, [cs:r_ax]
            mov bx, [cs:r_bx]
            mov cx, [cs:r_cx]
            mov dx, [cs:r_dx]
            mov di, [cs:r_di]
            push bp
            mov bp, sp
            and byte [bp + 6], 0FEh
            cmp byte [cs:r_cf], 0
            je .ok
            or byte [bp + 6], 1
.ok:        pop bp
            iret

h_none:     clc
            ret
h_2d:       mov word [r_ax], 2
            clc
            ret

; ===========================================================================
; Card access. EAX = card block, CX = blocks, GS:BX = buffer. Sets ioerr.

card_rd:    mov byte [dap_fn], 0E1h
            jmp card_io
card_wr:    mov byte [dap_fn], 0E2h
card_io:    pushad
            mov [dap + 2], cx
            mov [dap + 4], bx
            mov [dap + 6], gs
            mov [dap + 8], eax
            mov dword [dap + 12], 0
            mov ah, [dap_fn]
            mov dl, 80h
            mov si, dap
            int 13h
            popad
            jnc .ok
            mov byte [ioerr], 1
.ok:        ret

; one block to or from a buffer of ours: EAX block, BX buffer
rd_own:     push gs
            push cx
            push cs
            pop gs
            mov cx, 1
            call card_rd
            pop cx
            pop gs
            ret
wr_own:     push gs
            push cx
            push cs
            pop gs
            mov cx, 1
            call card_wr
            pop cx
            pop gs
            ret

; EAX = block into secbuf (the directory block cache)
sec_get:    cmp eax, [sec_lba]
            je .x
            call sec_flush
            push bx
            mov bx, secbuf
            call rd_own
            pop bx
            mov [sec_lba], eax
            cmp byte [ioerr], 0
            je .x
            mov dword [sec_lba], -1
.x:         ret

sec_flush:  cmp byte [sec_dirty], 0
            je .x
            mov byte [sec_dirty], 0
            cmp byte [ioerr], 0
            jne .x
            push eax
            push bx
            mov eax, [sec_lba]
            mov bx, secbuf
            call wr_own
            pop bx
            pop eax
.x:         ret

; ---------------------------------------------------------------------------
; FAT

; EAX = cluster -> SI = its entry's offset in fatbuf (loaded)
fat_load:   push ebx
            mov ebx, eax
            shl ebx, 1
            cmp byte [fat32], 0
            je .w
            shl ebx, 1
.w:         mov si, bx
            and si, 511
            add si, fatbuf
            shr ebx, 9
            cmp ebx, [fat_blk]
            je .x
            call fat_flush
            push eax
            mov eax, ebx
            add eax, [fat_lba]
            push bx
            mov bx, fatbuf
            call rd_own
            pop bx
            pop eax
            mov [fat_blk], ebx
            cmp byte [ioerr], 0
            je .x
            mov dword [fat_blk], -1
.x:         pop ebx
            ret

; EAX = cluster -> EAX = next (any end mark, or an error, gives 0FFFFFFFh)
fat_get:    push si
            call fat_load
            cmp byte [ioerr], 0
            jne .end
            cmp byte [fat32], 0
            je .w
            mov eax, [si]
            and eax, 0FFFFFFFh
            jmp .x
.w:         movzx eax, word [si]
            cmp ax, 0FFF7h
            jb .x
.end:       mov eax, 0FFFFFFFh
.x:         pop si
            ret

; EAX = cluster, EDX = value
fat_set:    push si
            push eax
            call fat_load
            cmp byte [ioerr], 0
            jne .x
            cmp byte [fat32], 0
            je .w
            push edx
            and edx, 0FFFFFFFh
            and dword [si], 0F0000000h
            or [si], edx
            pop edx
            jmp .d
.w:         mov [si], dx
.d:         mov byte [fat_dirty], 1
            mov byte [fat_chg], 1
.x:         pop eax
            pop si
            ret

fat_flush:  cmp byte [fat_dirty], 0
            je .x
            mov byte [fat_dirty], 0
            cmp byte [ioerr], 0
            jne .x
            pushad
            mov eax, [fat_blk]
            add eax, [fat_lba]
            movzx cx, byte [nfats]
            mov bx, fatbuf
.f:         call wr_own
            add eax, [fat_size]
            loop .f
            popad
.x:         ret

; is EAX a cluster of the data area?
is_clus:    cmp eax, 2
            jb .no
            push eax
            sub eax, 2
            cmp eax, [nclus]
            pop eax
            jae .no
            clc
            ret
.no:        stc
            ret

; EAX = cluster -> EAX = its first block
clus_lba:   push ecx
            sub eax, 2
            mov cl, [cshift]
            sub cl, 9
            shl eax, cl
            add eax, [data_lba]
            pop ecx
            ret

; free cluster count and search start (FSInfo on FAT32)
fsi_load:   cmp byte [fsi_ok], 0
            jne .x
            mov byte [fsi_ok], 1
            cmp byte [fat32], 0
            je .x
            pushad
            mov eax, [fsinfo]
            mov bx, iobuf
            call rd_own
            cmp dword [iobuf], 41615252h
            jne .bad
            cmp dword [iobuf + 484], 61417272h
            jne .bad
            mov eax, [iobuf + 488]
            cmp eax, [nclus]
            jbe .fc
            mov eax, -1
.fc:        mov [free_cnt], eax
            mov eax, [iobuf + 492]
            call is_clus
            jnc .nf
            mov eax, 2
.nf:        mov [next_free], eax
            jmp .done
.bad:       mov dword [free_cnt], -1
.done:      popad
.x:         ret

fsi_flush:  cmp byte [fsi_dirty], 0
            je .x
            mov byte [fsi_dirty], 0
            cmp byte [fat32], 0
            je .x
            cmp byte [ioerr], 0
            jne .x
            pushad
            mov eax, [fsinfo]
            mov bx, iobuf
            call rd_own
            cmp dword [iobuf], 41615252h
            jne .no
            cmp dword [iobuf + 484], 61417272h
            jne .no
            mov ecx, [free_cnt]
            mov [iobuf + 488], ecx
            mov ecx, [next_free]
            mov [iobuf + 492], ecx
            call wr_own
.no:        popad
.x:         ret

; EAX = cluster to link the new one after (0: none) -> EAX = new cluster,
; marked as the end of its chain. CF: the card is full.
alloc:      push ebx
            push ecx
            push edx
            mov ebx, eax
            call fsi_load
            mov eax, [next_free]
            mov ecx, [nclus]
.s:         call is_clus
            jnc .c
            mov eax, 2
.c:         push eax
            call fat_get
            test eax, eax
            pop eax
            jz .found
            cmp byte [ioerr], 0
            jne .full
            inc eax
            dec ecx
            jnz .s
.full:      stc
            jmp .x
.found:     mov edx, 0FFFFFFFh
            call fat_set
            test ebx, ebx
            jz .nl
            xchg eax, ebx
            mov edx, ebx
            call fat_set
            xchg eax, ebx
.nl:        lea edx, [eax + 1]
            mov [next_free], edx
            cmp dword [free_cnt], -1
            je .nc
            dec dword [free_cnt]
.nc:        mov byte [fsi_dirty], 1
            clc
.x:         pop edx
            pop ecx
            pop ebx
            ret

; free the chain from cluster EAX
free_chain: pushad
            call fsi_load
.l:         call is_clus
            jc .x
            mov ebx, eax
            call fat_get
            xchg eax, ebx
            xor edx, edx
            call fat_set
            cmp dword [free_cnt], -1
            je .nc
            inc dword [free_cnt]
.nc:        mov byte [fsi_dirty], 1
            cmp byte [ioerr], 0
            jne .x
            mov eax, ebx
            jmp .l
.x:         mov dword [w_first], 0
            mov dword [dw_dir], -1
            popad
            ret

; count the free clusters by reading the whole FAT
count_free: pushad
            xor edx, edx                    ; free clusters
            mov ebx, [nclus]
            add ebx, 2                      ; entries to look at
            xor eax, eax
.blk:       cmp eax, ebx
            jae .done
            call fat_load
            cmp byte [ioerr], 0
            jne .x
            mov cx, 256
            cmp byte [fat32], 0
            je .e
            mov cx, 128
.e:         cmp eax, ebx
            jae .done
            cmp eax, 2
            jb .nx
            cmp byte [fat32], 0
            je .w
            test dword [si], 0FFFFFFFh
            jmp .t
.w:         cmp word [si], 0
.t:         jne .nx
            inc edx
.nx:        inc eax
            add si, 2
            cmp byte [fat32], 0
            je .w2
            add si, 2
.w2:        loop .e
            jmp .blk
.done:      mov [free_cnt], edx
            mov byte [fsi_dirty], 1
.x:         popad
            ret

; EAX = first cluster, ECX = n -> EAX = cluster n of the chain (0 = first).
; CF if the chain is shorter: w_n / w_clus are then its last cluster.
walk:       push ecx
            push edx
            cmp eax, [w_first]
            jne .new
            cmp ecx, [w_n]
            jae .go
.new:       mov [w_first], eax
            mov dword [w_n], 0
            mov [w_clus], eax
.go:        mov eax, [w_clus]
            mov edx, [w_n]
.l:         cmp edx, ecx
            je .ok
            call fat_get
            call is_clus
            jc .short
            inc edx
            mov [w_n], edx
            mov [w_clus], eax
            jmp .l
.ok:        clc
            jmp .x
.short:     mov eax, [w_clus]
            stc
.x:         pop edx
            pop ecx
            ret

; ---------------------------------------------------------------------------
; Directories. A directory is its first cluster (0: the FAT16 root).

; EAX = directory, ECX = entry -> secbuf holds its block, SI -> it.
; CF: past the end of the directory.
dir_ent:    push eax
            push ebx
            push ecx
            push edx
            test eax, eax
            jnz .clus
            mov edx, ecx
            shr edx, 4
            cmp dx, [root_secs]
            jae .end
            mov eax, [root_lba]
            add eax, edx
            jmp .get
.clus:      mov ebx, ecx
            push ecx
            mov cl, [cshift]
            sub cl, 5
            shr ebx, cl                     ; cluster number in the directory
            pop ecx
            cmp eax, [dw_dir]
            jne .new
            cmp ebx, [dw_n]
            jae .go
.new:       mov [dw_dir], eax
            mov dword [dw_n], 0
            mov [dw_clus], eax
.go:        mov eax, [dw_clus]
            mov edx, [dw_n]
.l:         cmp edx, ebx
            je .have
            call fat_get
            call is_clus
            jc .end
            inc edx
            mov [dw_n], edx
            mov [dw_clus], eax
            jmp .l
.have:      call clus_lba
            mov edx, ecx
            shr edx, 4
            movzx ebx, byte [spc]
            dec ebx
            and edx, ebx
            add eax, edx
.get:       call sec_get
            and cx, 15
            shl cx, 5
            mov si, secbuf
            add si, cx
            cmp byte [ioerr], 0
            jne .end
            clc
            jmp .x
.end:       stc
.x:         pop edx
            pop ecx
            pop ebx
            pop eax
            ret

; Find an entry matching pat in directory EAX, from entry ECX on.
; fmode 0: DOS search rules with sattr; 1: any file or directory.
; -> ECX = entry, SI -> it, f_dir/f_idx/f_lfn set. CF: none.
dir_find:   mov dword [lfn_run], -1
.l:         call dir_ent
            jc .none
            mov dl, [si]
            test dl, dl
            jz .none
            cmp dl, 0E5h
            je .skip
            mov dh, [si + DE_ATTR]
            cmp dh, A_LFN
            jne .notlfn
            cmp dword [lfn_run], -1
            jne .next
            mov [lfn_run], ecx
            jmp .next
.notlfn:    cmp byte [fmode], 0
            jne .any
            cmp byte [sattr], A_VOL         ; volume label search
            jne .nolabel
            test dh, A_VOL
            jz .skip
            jmp .name
.nolabel:   test dh, A_VOL
            jnz .skip
            mov dl, [sattr]
            not dl
            and dl, dh
            test dl, A_HID | A_SYS | A_DIR
            jnz .skip
            jmp .name
.any:       test dh, A_VOL
            jnz .skip
.name:      push si
            push di
            push cx
            mov di, pat
            mov cx, 11
.c:         mov bl, [di]
            cmp bl, '?'
            je .cn
            mov bh, [si]
            cmp cx, 11
            jne .c2
            cmp bh, 05h                     ; (a name starting with E5h)
            jne .c2
            mov bh, 0E5h
.c2:        cmp bl, bh
            jne .cx
.cn:        inc si
            inc di
            loop .c
            cmp cx, cx                      ; all 11 matched: ZF
.cx:        pop cx
            pop di
            pop si
            jne .skip
            mov [f_dir], eax
            mov [f_idx], ecx
            mov edx, [lfn_run]
            mov [f_lfn], edx
            clc
            ret
.skip:      mov dword [lfn_run], -1
.next:      inc ecx
            jnz .l
.none:      stc
            ret

; cluster of the directory entry at SI (a directory's '..' 0 means the root)
ent_clus:   mov ax, [si + DE_CHI]
            shl eax, 16
            mov ax, [si + DE_CLO]
            test eax, eax
            jnz .x
            mov eax, [root_clus]
.x:         ret

; Mark entries f_lfn (or f_idx if none) .. f_idx of f_dir deleted
del_ent:    pushad
            mov eax, [f_dir]
            mov ecx, [f_lfn]
            cmp ecx, -1
            jne .l
            mov ecx, [f_idx]
.l:         call dir_ent
            jc .x
            mov byte [si], 0E5h
            mov byte [sec_dirty], 1
            cmp ecx, [f_idx]
            je .x
            inc ecx
            jmp .l
.x:         popad
            ret

; A free entry in directory EAX (made bigger if need be) -> ECX, SI -> it
; (cleared). CF if the directory is full (the FAT16 root) or the card is.
dir_alloc:  xor ecx, ecx
.l:         call dir_ent
            jc .grow
            cmp byte [si], 0
            je .got
            cmp byte [si], 0E5h
            je .got
            inc ecx
            jmp .l
.grow:      cmp byte [ioerr], 0
            jne .fail
            test eax, eax
            jz .fail                        ; the FAT16 root is full
            push eax
            push ecx
            mov ecx, -1                     ; to the directory's last cluster
            call walk
            mov eax, [w_clus]
            call alloc
            jc .full
            call zero_clus
            pop ecx
            pop eax
            jmp .l
.full:      pop ecx
            pop eax
.fail:      stc
            ret
.got:       push di
            push cx
            push es
            push ds
            pop es
            mov di, si
            mov cx, 16
            xor ax, ax
            rep stosw
            pop es
            pop cx
            pop di
            mov byte [sec_dirty], 1
            clc
            ret

; write zeros over cluster EAX
zero_clus:  pushad
            call sec_flush
            mov dword [sec_lba], -1
            push eax
            mov di, iobuf
            mov cx, 256
            xor ax, ax
            push es
            push ds
            pop es
            rep stosw
            pop es
            pop eax
            call clus_lba
            movzx cx, byte [spc]
            mov bx, iobuf
.l:         call wr_own
            inc eax
            loop .l
            popad
            ret

; DOS date in DX, time in AX, from the real-time clock
now:        push bx
            push cx
            mov ah, 04h
            int 1Ah
            jc .none
            mov al, ch                      ; century
            call bcd
            mov bl, 100
            mul bl
            mov bx, ax
            mov al, cl                      ; year
            call bcd
            xor ah, ah
            add bx, ax
            sub bx, 1980
            jnc .y
            xor bx, bx
.y:         shl bx, 9
            mov al, dh                      ; month
            call bcd
            xor ah, ah
            shl ax, 5
            or bx, ax
            mov al, dl                      ; day
            call bcd
            xor ah, ah
            or bx, ax
            push bx
            mov ah, 02h
            int 1Ah
            pop bx
            jc .none
            mov al, ch                      ; hours
            call bcd
            movzx ax, al
            shl ax, 11
            mov [t_tm], ax
            mov al, cl                      ; minutes
            call bcd
            movzx ax, al
            shl ax, 5
            or [t_tm], ax
            mov al, dh                      ; seconds
            call bcd
            movzx ax, al
            shr ax, 1
            or ax, [t_tm]
            mov dx, bx
            jmp .x
.none:      mov dx, (2026 - 1980) << 9 | 1 << 5 | 1
            xor ax, ax
.x:         pop cx
            pop bx
            ret
t_tm:       dw 0
bcd:        push cx
            mov cl, al
            shr al, 4
            mov ch, 10
            mul ch
            and cl, 0Fh
            add al, cl
            pop cx
            ret

; Fill the entry at SI: name pat, attribute AL, cluster EBX, size 0, now
mk_ent:     push ax
            push cx
            push di
            push es
            push ds
            pop es
            mov di, si
            push si
            mov si, pat
            mov cx, 11
            rep movsb
            pop si
            pop es
            pop di
            pop cx
            pop ax
            mov [si + DE_ATTR], al
            mov dword [si + 0Ch], 0
            mov word [si + DE_CHI], 0
            mov eax, ebx
            mov [si + DE_CLO], ax
            shr eax, 16
            mov [si + DE_CHI], ax
            mov dword [si + DE_SIZE], 0
            call now
            mov [si + DE_TIME], ax
            mov [si + DE_DATE], dx
            mov [si + DE_CTIME], ax
            mov [si + DE_CDATE], dx
            mov [si + DE_ADATE], dx
            mov byte [sec_dirty], 1
            ret

; ---------------------------------------------------------------------------
; Names and paths

; FS:SI -> one path component; -> pat (11 bytes, '*' expanded to '?'),
; SI past it, AL = the character that ended it (0 or '\')
comp:       push cx
            push di
            mov di, pat
            mov cx, 11
.sp:        mov byte [di], ' '
            inc di
            loop .sp
            mov di, pat
            xor cx, cx                      ; CL position, CH field end
            mov ch, 8
.l:         mov al, [fs:si]
            inc si
            test al, al
            jz .x
            cmp al, '\'
            je .x
            cmp al, '.'
            jne .ch
            cmp cl, 0                       ; '.' or '..' (not normally seen)
            je .ch
            cmp ch, 11
            je .l
            mov cl, 8
            mov ch, 11
            jmp .l
.ch:        cmp cl, ch
            jae .l
            cmp al, '*'
            jne .put
.star:      movzx di, cl
            mov byte [pat + di], '?'
            inc cl
            cmp cl, ch
            jb .star
            jmp .l
.put:       movzx di, cl
            mov [pat + di], al
            inc cl
            jmp .l
.x:         pop di
            pop cx
            ret

; does pat have a '?' in it? ZF clear if so
has_wild:   push cx
            push di
            push es
            push ds
            pop es
            mov di, pat
            mov cx, 11
            mov al, '?'
            repne scasb
            pop es
            pop di
            pop cx
            ret

; SDA name at FS:SI (D:\PATH\NAME) -> p_dir = the directory it is in, pat
; = its last part (all spaces for the root itself). CF if a directory on
; the way is missing (AX = E_NOPATH).
resolve:    add si, 2
            cmp byte [fs:si], '\'
            jne .bad
            inc si
            mov eax, [root_clus]
            mov [p_dir], eax
            cmp byte [fs:si], 0
            jne .c
            push cx
            push di
            mov di, pat
            mov cx, 11
.rs:        mov byte [di], ' '
            inc di
            loop .rs
            pop di
            pop cx
            clc
            ret
.c:         call comp
            test al, al
            jz .last
            call has_wild
            je .bad
            push si
            mov byte [fmode], 1
            mov eax, [p_dir]
            xor ecx, ecx
            call dir_find
            jc .nf
            test byte [si + DE_ATTR], A_DIR
            jz .nf
            call ent_clus
            mov [p_dir], eax
            pop si
            jmp .c
.nf:        pop si
.bad:       mov ax, E_NOPATH
            stc
            ret
.last:      clc
            ret

; resolve SDA FN1, then find its exact name (any file or directory):
; CF/AX: E_NOPATH or E_NOFILE. ZF from has_wild in BL (1: wildcards).
find_fn1:   mov si, [sdao]
            add si, SDA_FN1
            call resolve
            jc .x
            call has_wild
            je .nf
            mov byte [fmode], 1
            mov eax, [p_dir]
            xor ecx, ecx
            call dir_find
            jnc .x
.nf:        mov ax, E_NOFILE
            stc
.x:         ret

; is pat all spaces (the root directory itself)? ZF if so
is_root:    cmp dword [pat], '    '
            jne .x
            cmp dword [pat + 4], '    '
            jne .x
            cmp word [pat + 8], '  '
            jne .x
            cmp byte [pat + 10], ' '
.x:         ret

; may the entry at SI in directory f_dir be changed? CF/AX=E_DENIED if not
; (read only, or a disk image in \MACHINES\ZX386)
writable:   test byte [si + DE_ATTR], A_RO
            jnz .no
            mov eax, [f_dir]
            cmp eax, [zx_clus]
            jne .ok
            cmp word [si + 8], 'IM'
            jne .ok
            cmp byte [si + 10], 'G'
            je .no
            cmp byte [si + 10], 'A'
            je .no
.ok:        clc
            ret
.no:        mov ax, E_DENIED
            stc
            ret

; forget cached card data (another program may have changed the card)
fresh:      call flush
            mov dword [sec_lba], -1
            mov dword [fat_blk], -1
            mov dword [w_first], 0
            mov dword [dw_dir], -1
            mov byte [fsi_ok], 0
            ret

flush:      call sec_flush
            call fat_flush
            call fsi_flush
            cmp byte [fat_chg], 0
            je .x
            mov byte [fat_chg], 0
            push es
            push di
            les di, [rom_ci]
            mov dword [es:di + 44], -1      ; the disk ROM's FAT block cache
            pop di
            pop es
.x:         ret

; ===========================================================================
; Handlers. CF + AX = DOS error code on failure.

h_chdir:    call fresh
            mov si, [sdao]
            add si, SDA_FN1
            call resolve
            jc .x
            call is_root
            je .ok
            call has_wild
            je .np
            mov byte [fmode], 1
            mov eax, [p_dir]
            xor ecx, ecx
            call dir_find
            jc .np
            test byte [si + DE_ATTR], A_DIR
            jz .np
.ok:        clc
.x:         ret
.np:        mov ax, E_NOPATH
            stc
            ret

h_mkdir:    call fresh
            mov si, [sdao]
            add si, SDA_FN1
            call resolve
            jc .x
            call is_root
            je .np
            call has_wild
            je .np
            mov byte [fmode], 1
            mov eax, [p_dir]
            xor ecx, ecx
            call dir_find
            jnc .denied
            xor eax, eax
            call alloc
            jc .denied
            mov ebx, eax                    ; the new directory
            call zero_clus
            mov eax, [p_dir]
            call dir_alloc
            jc .full
            mov al, A_DIR
            call mk_ent
            ; '.' and '..'
            mov eax, ebx
            xor ecx, ecx
            call dir_ent
            mov dword [pat], '    '
            mov dword [pat + 4], '    '
            mov dword [pat + 7], '    '
            mov byte [pat], '.'
            push ebx
            mov al, A_DIR
            call mk_ent
            add si, 32
            mov byte [pat + 1], '.'
            mov ebx, [p_dir]
            cmp ebx, [root_clus]
            jne .dd
            xor ebx, ebx
.dd:        mov al, A_DIR
            call mk_ent
            pop ebx
            clc
.x:         ret
.full:      mov eax, ebx
            call free_chain
.denied:    mov ax, E_DENIED
            stc
            ret
.np:        mov ax, E_NOPATH
            stc
            ret

h_rmdir:    call fresh
            ; not the current directory
            mov si, [sdao]
            lgs di, [fs:si + SDA_CDS]
            add si, SDA_FN1
.cmp:       mov al, [fs:si]
            cmp al, [gs:di]
            jne .notcur
            test al, al
            jz .cur
            inc si
            inc di
            jmp .cmp
.cur:       mov ax, E_SAMEDIR
            stc
            ret
.notcur:    call find_fn1
            jc .np
            test byte [si + DE_ATTR], A_DIR
            jz .np
            call writable
            jc .x
            call ent_clus
            mov ebx, eax                    ; the directory to remove
            push dword [f_dir]
            push dword [f_idx]
            push dword [f_lfn]
            ; empty? (only '.' and '..' and deleted entries)
            mov eax, ebx
            mov ecx, 2
.e:         call dir_ent
            jc .empty
            mov al, [si]
            test al, al
            jz .empty
            cmp al, 0E5h
            je .en
            pop eax
            pop eax
            pop eax
            mov ax, E_DENIED
            stc
            ret
.en:        mov eax, ebx
            inc ecx
            jmp .e
.empty:     pop dword [f_lfn]
            pop dword [f_idx]
            pop dword [f_dir]
            call del_ent
            mov eax, ebx
            call free_chain
            clc
.x:         ret
.np:        mov ax, E_NOPATH
            stc
            ret

h_close:    mov es, [r_es]
            mov di, [r_di]
            cmp word [es:di + SFT_COUNT], 0
            je .x
            dec word [es:di + SFT_COUNT]
.x:         clc
            ret

; fill the SFT at ES:DI from the entry at SI (in secbuf); AL = open mode
fill_sft:   mov [es:di + SFT_MODE], al
            mov al, [si + DE_ATTR]
            mov [es:di + SFT_ATTR], al
            movzx ax, byte [drive]
            or ax, 8040h
            mov [es:di + SFT_DEV], ax
            mov dword [es:di + SFT_DRVPTR], 0
            mov ax, [si + DE_CLO]
            mov [es:di + SFT_CLO], ax
            mov ax, [si + DE_CHI]
            mov [es:di + SFT_CHI], ax
            mov ax, [si + DE_TIME]
            mov [es:di + SFT_TIME], ax
            mov ax, [si + DE_DATE]
            mov [es:di + SFT_DATE], ax
            mov eax, [si + DE_SIZE]
            mov [es:di + SFT_SIZE], eax
            mov dword [es:di + SFT_POS], 0
            mov eax, [sec_lba]
            mov [es:di + SFT_DLBA], eax
            mov ax, si
            sub ax, secbuf
            shr ax, 5
            mov [es:di + SFT_DENT], al
            push si
            push di
            push cx
            add di, SFT_NAME
            mov cx, 11
.n:         mov al, [si]
            mov [es:di], al
            inc si
            inc di
            loop .n
            pop cx
            pop di
            pop si
            ret

; truncate the file whose entry is at SI to nothing; attributes AL
trunc_ent:  push eax
            call ent_clus
            cmp eax, [root_clus]
            je .nc
            call free_chain
.nc:        pop eax
            and al, A_RO | A_HID | A_SYS
            or al, A_ARC
            mov [si + DE_ATTR], al
            mov word [si + DE_CLO], 0
            mov word [si + DE_CHI], 0
            mov dword [si + DE_SIZE], 0
            call now
            mov [si + DE_TIME], ax
            mov [si + DE_DATE], dx
            mov byte [sec_dirty], 1
            ret

h_open:     call fresh
            call find_fn1
            jc .x
            test byte [si + DE_ATTR], A_DIR
            jnz .denied
            mov dl, [stkword]
            test dl, 3
            jz .ro
            call writable
            jc .x
.ro:        mov es, [r_es]
            mov di, [r_di]
            mov al, dl
            and al, 7Fh
            call fill_sft
            clc
.x:         ret
.nf:        mov ax, E_NOFILE
            stc
            ret
.denied:    mov ax, E_DENIED
            stc
            ret

h_create:   call fresh
            mov si, [sdao]
            add si, SDA_FN1
            call resolve
            jc .x
            call is_root
            je .np
            call has_wild
            je .np
            mov byte [fmode], 1
            mov eax, [p_dir]
            xor ecx, ecx
            call dir_find
            jc .new
            test byte [si + DE_ATTR], A_DIR
            jnz .denied
            call writable
            jc .x
            mov al, [stkword]
            call trunc_ent
            jmp .sft
.new:       cmp byte [ioerr], 0
            jne .denied
            mov eax, [p_dir]
            mov [f_dir], eax
            call dir_alloc
            jc .denied
            mov al, [stkword]
            and al, A_RO | A_HID | A_SYS
            or al, A_ARC
            xor ebx, ebx
            call mk_ent
.sft:       mov es, [r_es]
            mov di, [r_di]
            mov al, 2
            call fill_sft
            clc
.x:         ret
.np:        mov ax, E_NOPATH
            stc
            ret
.denied:    mov ax, E_DENIED
            stc
            ret

; extended open (INT 21h 6Ch): action in SDA_SPACT, mode in SDA_SPMODE
h_spopen:   call fresh
            mov si, [sdao]
            add si, SDA_FN1
            call resolve
            jc .x
            call is_root
            je .np
            call has_wild
            je .np
            mov bx, [sdao]
            mov dl, [fs:bx + SDA_SPACT]
            mov dh, [fs:bx + SDA_SPMODE]
            and dh, 7Fh
            mov byte [fmode], 1
            mov eax, [p_dir]
            xor ecx, ecx
            push dx
            call dir_find
            pop dx
            jc .none
            test byte [si + DE_ATTR], A_DIR
            jnz .denied
            mov al, dl
            and al, 0Fh
            cmp al, 1
            je .open
            cmp al, 2
            je .repl
            mov ax, E_EXISTS
            stc
            ret
.open:      test dh, 3
            jz .o2
            call writable
            jc .x
.o2:        mov word [r_cx], 1
            jmp .sft
.repl:      call writable
            jc .x
            mov al, [stkword]
            push dx
            call trunc_ent
            pop dx
            mov word [r_cx], 3
            jmp .sft
.none:      cmp byte [ioerr], 0
            jne .denied
            mov al, dl
            and al, 0F0h
            cmp al, 10h
            jne .nf
            mov eax, [p_dir]
            mov [f_dir], eax
            push dx
            call dir_alloc
            pop dx
            jc .denied
            mov al, [stkword]
            and al, A_RO | A_HID | A_SYS
            or al, A_ARC
            xor ebx, ebx
            push dx
            call mk_ent
            pop dx
            mov word [r_cx], 2
.sft:       mov es, [r_es]
            mov di, [r_di]
            mov al, dh
            call fill_sft
            clc
.x:         ret
.nf:        mov ax, E_NOFILE
            stc
            ret
.np:        mov ax, E_NOPATH
            stc
            ret
.denied:    mov ax, E_DENIED
            stc
            ret

; write the SFT at ES:DI's size, first cluster and the time now into its
; directory entry
upd_ent:    mov eax, [es:di + SFT_DLBA]
            call sec_get
            cmp byte [ioerr], 0
            jne .x
            movzx si, byte [es:di + SFT_DENT]
            and si, 15
            shl si, 5
            add si, secbuf
            mov ax, [es:di + SFT_CLO]
            mov [si + DE_CLO], ax
            mov ax, [es:di + SFT_CHI]
            mov [si + DE_CHI], ax
            mov eax, [es:di + SFT_SIZE]
            mov [si + DE_SIZE], eax
            call now
            mov [si + DE_TIME], ax
            mov [si + DE_DATE], dx
            mov [es:di + SFT_TIME], ax
            mov [es:di + SFT_DATE], dx
            or byte [si + DE_ATTR], A_ARC
            mov byte [sec_dirty], 1
.x:         ret

sft_first:  mov ax, [es:di + SFT_CHI]
            shl eax, 16
            mov ax, [es:di + SFT_CLO]
            ret

; Make the chain of the SFT at ES:DI's file ECX clusters long (at least).
; CF if the card filled up (the chain is then as long as it could be made).
grow:       pushad
            test ecx, ecx
            jz .ok
            call sft_first
            test eax, eax
            jnz .have
            xor eax, eax
            call alloc
            jc .full
            mov [es:di + SFT_CLO], ax
            push eax
            shr eax, 16
            mov [es:di + SFT_CHI], ax
            pop eax
.have:      dec ecx
            push ecx
            call walk
            pop ecx
            jnc .ok
            mov eax, [w_clus]
            mov edx, [w_n]
.more:      call alloc
            jc .full
            inc edx
            mov [w_n], edx
            mov [w_clus], eax
            cmp edx, ecx
            jb .more
.ok:        popad
            clc
            ret
.full:      popad
            stc
            ret

; Move x_left bytes between the file (from x_pos, chain from x_first) and
; the buffer at x_buf; x_wr = 1 writes. x_done counts what was moved.
xfer:       mov dword [x_done], 0
.l:         cmp dword [x_left], 0
            je .x
            cmp byte [ioerr], 0
            jne .x
            mov eax, [x_pos]
            mov cl, [cshift]
            shr eax, cl
            mov ecx, eax                    ; cluster number in the file
            mov eax, [x_first]
            call walk
            jc .x                           ; (no cluster: past the end)
            call clus_lba
            mov ebx, [x_pos]
            shr ebx, 9
            movzx ecx, byte [spc]
            dec ecx
            and ebx, ecx                    ; block in the cluster
            add eax, ebx
            mov [x_lba], eax
            mov edx, [x_pos]
            and edx, 511                    ; offset in the block
            jnz .part
            cmp dword [x_left], 512
            jb .part
            ; whole blocks straight to or from the caller's buffer
            inc ecx
            sub ecx, ebx                    ; blocks left in this cluster
            mov eax, [x_left]
            shr eax, 9
            cmp eax, ecx
            jbe .n
            mov eax, ecx
.n:         cmp eax, 64
            jbe .n2
            mov eax, 64
.n2:        mov cx, ax
            mov eax, [x_lba]
            lgs bx, [x_buf]
            cmp byte [x_wr], 0
            jne .w
            call card_rd
            jmp .wd
.w:         call card_wr
.wd:        movzx eax, cx
            shl eax, 9
            jmp .adv
.part:      ; part of a block, through iobuf
            mov eax, [x_lba]
            mov bx, iobuf
            call rd_own
            mov eax, 512
            sub eax, edx
            cmp eax, [x_left]
            jbe .p2
            mov eax, [x_left]
.p2:        mov cx, ax
            push si
            push di
            push ds
            push es
            cmp byte [x_wr], 0
            jne .pw
            lea si, [iobuf + edx]
            les di, [x_buf]
            rep movsb
            jmp .pd
.pw:        lea di, [iobuf + edx]
            push ds
            pop es
            lds si, [x_buf]
            rep movsb
.pd:        pop es
            pop ds
            pop di
            pop si
            push eax
            cmp byte [x_wr], 0
            je .nw
            mov eax, [x_lba]
            mov bx, iobuf
            call wr_own
.nw:        pop eax
.adv:       add [x_pos], eax
            add [x_done], eax
            sub [x_left], eax
            ; move the buffer pointer on, keeping its offset small
            add ax, [x_buf]
            mov bx, ax
            shr bx, 4
            add [x_buf + 2], bx
            and ax, 15
            mov [x_buf], ax
            jmp .l
.x:         ret

h_read:     mov es, [r_es]
            mov di, [r_di]
            mov al, [es:di + SFT_MODE]
            and al, 3
            cmp al, 1
            je .denied
            mov eax, [es:di + SFT_SIZE]
            sub eax, [es:di + SFT_POS]
            jbe .zero
            movzx ecx, word [r_cx]
            cmp eax, ecx
            jbe .n
            mov eax, ecx
.n:         mov [x_left], eax
            mov eax, [es:di + SFT_POS]
            mov [x_pos], eax
            call sft_first
            mov [x_first], eax
            mov bx, [sdao]
            mov eax, [fs:bx + SDA_DTA]
            mov [x_buf], eax
            mov byte [x_wr], 0
            push es
            push di
            call xfer
            pop di
            pop es
            mov eax, [x_done]
            add [es:di + SFT_POS], eax
            mov [r_cx], ax
            clc
            ret
.zero:      mov word [r_cx], 0
            clc
            ret
.denied:    mov ax, E_DENIED
            stc
            ret

h_write:    mov es, [r_es]
            mov di, [r_di]
            mov al, [es:di + SFT_MODE]
            and al, 3
            jz .denied
            and byte [es:di + SFT_DEV], 0BFh    ; written
            movzx ecx, word [r_cx]
            jecxz .setlen
            mov eax, [es:di + SFT_POS]
            mov [x_pos], eax
            mov [x_left], ecx
            add eax, ecx                    ; the end
            call clusters
            call grow                       ; (if the card fills, xfer stops
            mov bx, [sdao]                  ;  where the chain ends)
            mov eax, [fs:bx + SDA_DTA]
            mov [x_buf], eax
            call sft_first
            mov [x_first], eax
            mov byte [x_wr], 1
            push es
            push di
            call xfer
            pop di
            pop es
            mov eax, [x_done]
            mov [r_cx], ax
            add eax, [es:di + SFT_POS]
            mov [es:di + SFT_POS], eax
            cmp eax, [es:di + SFT_SIZE]
            jbe .u
            mov [es:di + SFT_SIZE], eax
.u:         call upd_ent
            clc
            ret
.denied:    mov ax, E_DENIED
            stc
            ret
            ; a write of nothing sets the file's length to its position
.setlen:    mov eax, [es:di + SFT_POS]
            cmp eax, [es:di + SFT_SIZE]
            ja .longer
            ; shorter: free what is past the new end
            call clusters                   ; ECX = clusters still needed
            jecxz .none
            call sft_first
            dec ecx
            call walk
            jc .done
            mov ebx, eax
            call fat_get
            call is_clus
            jc .cut
            call free_chain
.cut:       mov eax, ebx
            mov edx, 0FFFFFFFh
            call fat_set
            jmp .done
.none:      call sft_first
            call free_chain
            mov word [es:di + SFT_CLO], 0
            mov word [es:di + SFT_CHI], 0
            jmp .done
.longer:    call clusters
            call grow
            jc .full
.done:      mov eax, [es:di + SFT_POS]
            mov [es:di + SFT_SIZE], eax
            mov dword [w_first], 0
            call upd_ent
            clc
            ret
.full:      mov ax, E_DENIED
            stc
            ret

; EAX = bytes -> ECX = clusters to hold them
clusters:   push eax
            push edx
            mov cl, [cshift]
            mov edx, 1
            shl edx, cl
            dec edx
            add eax, edx
            jnc .nc
            mov eax, -1
.nc:        shr eax, cl
            mov ecx, eax
            pop edx
            pop eax
            ret

h_seekend:  mov es, [r_es]
            mov di, [r_di]
            mov ax, [r_cx]
            shl eax, 16
            mov ax, [r_dx]
            add eax, [es:di + SFT_SIZE]
            mov [es:di + SFT_POS], eax
            mov [r_ax], ax
            shr eax, 16
            mov [r_dx], ax
            clc
            ret

h_space:    call fresh
            call fsi_load
            cmp dword [free_cnt], -1
            jne .have
            call count_free
.have:      mov eax, [nclus]
            mov ebx, [free_cnt]
            movzx edx, byte [spc]
.fit:       cmp eax, 65535
            jbe .fits
            shr eax, 1
            shr ebx, 1
            shl edx, 1
            jmp .fit
.fits:      ; keep the sizes under 2 GB, which old programs expect
            push eax
            push edx
            mov ecx, edx
            shl ecx, 9                      ; bytes per (reported) cluster
            mov eax, 7FFF0000h
            xor edx, edx
            div ecx
            mov ecx, eax                    ; most clusters to report
            pop edx
            pop eax
            cmp eax, ecx
            jbe .t
            mov eax, ecx
.t:         cmp ebx, ecx
            jbe .f
            mov ebx, ecx
.f:         mov [r_ax], dx
            mov [r_bx], ax
            mov word [r_cx], 512
            mov [r_dx], bx
            clc
            ret

h_getattr:  call fresh
            mov si, [sdao]
            add si, SDA_FN1
            call resolve
            jc .x
            call is_root
            je .root
            call has_wild
            je .nf
            mov byte [fmode], 1
            mov eax, [p_dir]
            xor ecx, ecx
            call dir_find
            jc .nf
            movzx ax, byte [si + DE_ATTR]
            mov [r_ax], ax
            mov ax, [si + DE_TIME]
            mov [r_cx], ax
            mov ax, [si + DE_DATE]
            mov [r_dx], ax
            mov ax, [si + DE_SIZE]
            mov [r_di], ax
            mov ax, [si + DE_SIZE + 2]
            mov [r_bx], ax
            clc
.x:         ret
.root:      mov word [r_ax], A_DIR
            clc
            ret
.nf:        mov ax, E_NOFILE
            stc
            ret

h_setattr:  call fresh
            call find_fn1
            jc .x
            mov al, [stkword]
            and al, A_RO | A_HID | A_SYS | A_ARC
            mov ah, [si + DE_ATTR]
            and ah, A_DIR
            or al, ah
            mov [si + DE_ATTR], al
            mov byte [sec_dirty], 1
            clc
.x:         ret

h_delete:   call fresh
            mov si, [sdao]
            add si, SDA_FN1
            call resolve
            jc .x
            call is_root
            je .nf
            mov byte [fmode], 0
            mov byte [sattr], 0             ; plain files only
            xor bp, bp                      ; deleted so far
            xor ecx, ecx
.l:         mov eax, [p_dir]
            call dir_find
            jc .end
            call writable
            jc .x
            push ecx
            call ent_clus
            cmp eax, [root_clus]
            je .nc
            call free_chain
.nc:        call del_ent
            pop ecx
            inc bp
            inc ecx
            jmp .l
.end:       test bp, bp
            jz .nf
            clc
.x:         ret
.nf:        mov ax, E_NOFILE
            stc
            ret

h_rename:   call fresh
            mov si, [sdao]
            mov al, [fs:si + SDA_FN1]
            cmp al, [fs:si + SDA_FN2]
            jne .notsame
            ; the new name: its directory must exist, the name must not
            add si, SDA_FN2
            call resolve
            jc .x
            call is_root
            je .np
            call has_wild
            je .np
            mov byte [fmode], 1
            mov eax, [p_dir]
            xor ecx, ecx
            call dir_find
            jnc .denied
            cmp byte [ioerr], 0
            jne .denied
            mov eax, [p_dir]
            push eax                        ; new directory
            push dword [pat]                ; new name
            push dword [pat + 4]
            push dword [pat + 7]
            ; the old one
            call find_fn1
            pop dword [pat2 + 7]
            pop dword [pat2 + 4]
            pop dword [pat2]
            pop edx                         ; new directory
            jc .x
            call writable
            jc .x
            cmp edx, [f_dir]
            jne .move
            ; same directory: just the name (and drop any long name)
            push si
            push di
            push es
            push ds
            pop es
            mov di, si
            mov si, pat2
            mov cx, 11
            rep movsb
            pop es
            pop di
            pop si
            mov byte [sec_dirty], 1
            mov eax, [f_lfn]
            cmp eax, -1
            je .ok
            mov ecx, [f_idx]
            dec ecx
            mov [f_idx], ecx
            call del_ent
.ok:        clc
.x:         ret
.move:      ; another directory: a copy of the entry there, then the old one goes
            push si
            push di
            push es
            push ds
            pop es
            mov di, ent
            mov cx, 32
            rep movsb
            mov si, pat2
            mov di, ent
            mov cx, 11
            rep movsb
            pop es
            pop di
            pop si
            push dword [f_dir]
            push dword [f_idx]
            push dword [f_lfn]
            mov eax, edx
            push edx
            call dir_alloc
            pop edx
            jc .full
            push si
            push di
            push es
            push ds
            pop es
            mov di, si
            mov si, ent
            mov cx, 32
            rep movsb
            pop es
            pop di
            pop si
            mov byte [sec_dirty], 1
            pop dword [f_lfn]
            pop dword [f_idx]
            pop dword [f_dir]
            call del_ent
            ; a directory moved: its '..' changes
            test byte [ent + DE_ATTR], A_DIR
            jz .ok
            mov si, ent
            call ent_clus
            mov ecx, 1
            call dir_ent
            jc .ok
            cmp word [si], '..'
            jne .ok
            cmp edx, [root_clus]
            jne .dd
            xor edx, edx
.dd:        mov [si + DE_CLO], dx
            shr edx, 16
            mov [si + DE_CHI], dx
            mov byte [sec_dirty], 1
            clc
            ret
.full:      add sp, 12
.denied:    mov ax, E_DENIED
            stc
            ret
.np:        mov ax, E_NOPATH
            stc
            ret
.nf:        mov ax, E_NOFILE
            stc
            ret
.notsame:   mov ax, E_NOTSAME
            stc
            ret

; copy the entry at SI to the SDA's found-file entry
found:      push si
            push di
            push cx
            mov di, [sdao]
            add di, SDA_FOUND
            mov cx, 32
.c:         mov al, [si]
            mov [fs:di], al
            inc si
            inc di
            loop .c
            pop cx
            pop di
            pop si
            ret

h_ffirst:   call fresh
            mov si, [sdao]
            mov al, [fs:si + SDA_ATTR]
            mov [sattr], al
            add si, SDA_FN1
            call resolve
            jc .x
            call is_root
            jne .s
            mov ax, E_NOFILE
            stc
            ret
.s:         mov byte [fmode], 0
            mov eax, [p_dir]
            xor ecx, ecx
            call dir_find
            jc .nf
            call found
            ; the search block in the DTA
            mov bx, [sdao]
            les di, [fs:bx + SDA_DTA]
            mov al, [drive]
            or al, 80h
            mov [es:di], al
            push si
            push di
            inc di
            mov si, pat
            mov cx, 11
            rep movsb
            pop di
            pop si
            mov al, [sattr]
            mov [es:di + 12], al
            jmp fn_save
.nf:        cmp byte [ioerr], 0
            jne .x
            mov ax, E_NOFILE
            stc
.x:         ret

; the search block at ES:DI: where to go on from (entry f_idx + 1 of f_dir)
fn_save:    mov eax, [f_idx]
            inc eax
            mov [es:di + 13], ax
            mov eax, [f_dir]
            mov [es:di + 15], ax
            shr eax, 16
            mov [es:di + 17], ax
            mov word [es:di + 19], 0
            clc
            ret

h_fnext:    mov es, [r_es]
            mov di, [r_di]
            push di
            mov si, di
            inc si
            mov di, pat
            mov cx, 11
.c:         mov al, [es:si]
            mov [di], al
            inc si
            inc di
            loop .c
            pop di
            mov al, [es:di + 12]
            mov [sattr], al
            mov byte [fmode], 0
            mov ax, [es:di + 17]
            shl eax, 16
            mov ax, [es:di + 15]
            movzx ecx, word [es:di + 13]
            push es
            push di
            call dir_find
            pop di
            pop es
            jc .none
            call found
            jmp fn_save
.none:      cmp byte [ioerr], 0
            jne .x
            mov ax, E_NOMORE
            stc
.x:         ret


%ifdef DEBUG
; trace to port E9h (QEMU -debugcon)
dbg_in:     pusha
            mov al, '['
            out 0E9h, al
            mov al, bl
            call dbg_hex
            mov al, ' '
            out 0E9h, al
            mov si, [sdao]
            add si, SDA_FN1
            mov cx, 64
.n:         mov al, [fs:si]
            test al, al
            jz .x
            out 0E9h, al
            inc si
            loop .n
.x:         mov al, ' '
            out 0E9h, al
            popa
            ret
dbg_out:    pusha
            mov al, '-'
            out 0E9h, al
            mov al, [r_cf]
            add al, '0'
            out 0E9h, al
            mov al, ' '
            out 0E9h, al
            mov ax, [r_ax]
            xchg al, ah
            call dbg_hex
            xchg al, ah
            call dbg_hex
            mov al, ' '
            out 0E9h, al
            mov ax, [r_cx]
            xchg al, ah
            call dbg_hex
            xchg al, ah
            call dbg_hex
            mov al, ']'
            out 0E9h, al
            mov al, 10
            out 0E9h, al
            popa
            ret
dbg_rd:     pushad
            mov edx, eax
            mov al, 'r'
            out 0E9h, al
            mov cx, 4
.l:         rol edx, 8
            mov al, dl
            call dbg_hex
            loop .l
            mov al, ' '
            out 0E9h, al
            popad
            ret
dbg_sec:    pusha
            mov al, [ioerr]
            add al, '0'
            out 0E9h, al
            mov al, '<'
            out 0E9h, al
            mov si, secbuf
            mov cx, 12
.l:         lodsb
            cmp al, ' '
            jae .p
            mov al, '.'
.p:         out 0E9h, al
            loop .l
            mov al, '>'
            out 0E9h, al
            popa
            ret
dbg_hex:    push ax
            shr al, 4
            call .d
            pop ax
            and al, 0Fh
.d:         add al, '0'
            cmp al, '9'
            jbe .o
            add al, 7
.o:         out 0E9h, al
            ret
%endif
; ---------------------------------------------------------------------------
            align 16
secbuf:     times 512 db 0
fatbuf:     times 512 db 0
iobuf:      times 512 db 0
            times 640 db 0
stack_top:
resident_end:

; ===========================================================================
; Installation (not kept in memory)

install:    cld
            mov si, msg_title
            call puts
            ; options
            mov si, 81h
            xor bl, bl                      ; drive letter asked for
            xor bh, bh                      ; 1: /U
.opt:       lodsb
            cmp al, 13
            je .optx
            cmp al, ' '
            je .opt
            cmp al, 9
            je .opt
            cmp al, '/'
            jne .let
            lodsb
            and al, 0DFh
            cmp al, 'U'
            jne usage
            mov bh, 1
            jmp .opt
.let:       and al, 0DFh
            cmp al, 'A'
            jb usage
            cmp al, 'Z'
            ja usage
            mov bl, al
            cmp byte [si], ':'
            jne .opt
            inc si
            jmp .opt
.optx:      mov [want], bl
            mov [unload], bh
            mov ah, 30h
            int 21h
            cmp al, 4
            jb .olddos
            mov ax, MPX * 256
            xor bx, bx
            push es
            int 2Fh
            mov dx, es
            pop es
            cmp al, 0FFh
            jne .notin
            cmp bx, 'ZX'
            jne .notin
            cmp byte [unload], 0
            jne uninstall                   ; DX = the resident copy
            mov si, msg_already
            jmp fail
.notin:     cmp byte [unload], 0
            je .load
            mov si, msg_notin
            jmp fail
.olddos:    mov si, msg_dos
            jmp fail

.load:      ; the disk ROM's card information
            mov ah, 0E0h
            mov dl, 80h
            xor bx, bx
            push es
            int 13h
            jc .norom
            cmp bx, 'ZX'
            jne .norom
            mov [rom_ci], di
            mov [rom_ci + 2], es
            mov eax, [es:di]
            mov [part_lba], eax
            mov eax, [es:di + 4]
            test eax, eax
            jz .nocard
            mov [fat_lba], eax
            mov eax, [es:di + 8]
            mov [fat_size], eax
            mov eax, [es:di + 12]
            mov [data_lba], eax
            mov eax, [es:di + 16]
            mov [root_clus], eax
            mov eax, [es:di + 20]
            mov [zx_clus], eax
            mov eax, [es:di + 24]
            mov [fsinfo], eax
            mov eax, [es:di + 28]
            mov [nclus], eax
            mov al, [es:di + 32]
            mov [spc], al
            mov al, [es:di + 33]
            mov [nfats], al
            mov al, [es:di + 34]
            mov [fat32], al
            mov eax, [es:di + 36]
            mov [root_lba], eax
            mov ax, [es:di + 40]
            mov [root_secs], ax
            pop es
%ifdef DEBUG
            mov si, part_lba
            mov cx, 12
.dbgci:     lodsd
            call dbg_rd
            loop .dbgci
%endif
            ; cluster size as a shift
            mov al, [spc]
            mov cl, 9
.sh:        shr al, 1
            jz .shx
            inc cl
            jmp .sh
.shx:       mov [cshift], cl

            ; DOS's swappable data area and drive table
            push ds
            mov ax, 5D06h
            int 21h
            mov ax, ds
            pop ds
            jc .nosda
            mov [sdao], si
            mov [sdas], ax
            mov ah, 52h
            push es
            int 21h
            mov ax, [es:bx + 16h]
            mov [cds], ax
            mov ax, [es:bx + 18h]
            mov [cds + 2], ax
            mov al, [es:bx + 21h]
            mov [lastdrive], al
            pop es

            ; which drive
            mov al, [want]
            test al, al
            jz .first
            sub al, 'A'
            cmp al, [lastdrive]
            jae .nodrive
            call cds_of
            cmp word [es:di + 43h], 0
            jne .used
            jmp .got
.first:     mov al, 4                       ; E:
.f:         cmp al, [lastdrive]
            jae .nodrive
            call cds_of
            cmp word [es:di + 43h], 0
            je .got
            inc al
            jmp .f
.got:       mov [drive], al
            ; the drive's CDS: a network drive, D:\
            push di
            push ax
            mov cx, 43h
            push di
            xor al, al
            rep stosb
            pop di
            pop ax
            push ax
            add al, 'A'
            mov [es:di], al
            mov word [es:di + 1], ':\'
            mov word [es:di + 43h], 0C000h
            mov dword [es:di + 45h], 0
            mov dword [es:di + 49h], 0
            mov word [es:di + 4Dh], 0
            mov word [es:di + 4Fh], 2
            pop ax
            pop di
            push ds
            pop es
            ; hook INT 2Fh
            mov ax, 352Fh
            push es
            int 21h
            mov [old2f], bx
            mov [old2f + 2], es
            pop es
            mov ax, 252Fh
            mov dx, int2f
            int 21h

            mov si, msg_ok
            call puts
            mov al, [drive]
            add al, 'A'
            call putc
            mov si, msg_ok2
            call puts
            ; free the environment, stay resident
            mov es, [2Ch]
            mov ah, 49h
            int 21h
            mov dx, (resident_end - $$ + 100h + 15) / 16
            mov ax, 3100h
            int 21h

.norom:     pop es
            mov si, msg_norom
            jmp fail
.nocard:    pop es
            mov si, msg_nocard
            jmp fail
.nosda:     mov si, msg_dos
            jmp fail
.nodrive:   mov si, msg_nodrive
            jmp fail
.used:      mov si, msg_used
            jmp fail

; AL = drive -> ES:DI = its CDS entry
cds_of:     push ax
            les di, [cds]
            mov ah, 58h
            mul ah
            add di, ax
            pop ax
            ret

; DX = the resident copy's segment
uninstall:  mov bp, dx
            mov ax, 352Fh
            push es
            int 21h
            mov ax, es
            cmp bx, int2f
            pop es
            jne .cant
            cmp ax, dx
            jne .cant
            push ds
            mov ds, dx
            lds dx, [old2f]
            mov ax, 252Fh
            int 21h
            pop ds
            ; the drive: no longer in use
            mov es, bp
            mov ah, 52h
            push es
            int 21h
            les di, [es:bx + 16h]
            mov [cds], di
            mov [cds + 2], es
            pop es
            mov al, [es:drive]
            push es
            call cds_of
            mov word [es:di + 43h], 0
            pop es
            mov ah, 49h                     ; ES = the resident copy
            int 21h
            mov si, msg_unloaded
            call puts
            mov ax, 4C00h
            int 21h
.cant:      mov si, msg_cant
            jmp fail

usage:      mov si, msg_usage
fail:       call puts
            mov ax, 4C01h
            int 21h

puts:       lodsb
            test al, al
            jz .x
            call putc
            jmp puts
.x:         ret
putc:       push ax
            push dx
            mov dl, al
            mov ah, 02h
            int 21h
            pop dx
            pop ax
            ret

want:       db 0
unload:     db 0
lastdrive:  db 0
cds:        dd 0

msg_title:  db 'SDDRIVE: the SD card as a DOS drive (ZX386)', 13, 10, 0
msg_usage:  db 'Usage: SDDRIVE [d:]   the card as drive d: (default: the first free from E:)', 13, 10
            db '       SDDRIVE /U     remove it', 13, 10, 0
msg_ok:     db 'The SD card is drive ', 0
msg_ok2:    db ':', 13, 10, 0
msg_already: db 'Already loaded (SDDRIVE /U removes it).', 13, 10, 0
msg_notin:  db 'Not loaded.', 13, 10, 0
msg_dos:    db 'Needs DOS 4 or later.', 13, 10, 0
msg_norom:  db 'No ZX386 disk ROM (v2 or later) found.', 13, 10, 0
msg_nocard: db 'The disk ROM found no SD card with a FAT file system.', 13, 10, 0
msg_nodrive: db 'No free drive letter: add LASTDRIVE=Z to CONFIG.SYS.', 13, 10, 0
msg_used:   db 'That drive letter is in use.', 13, 10, 0
msg_unloaded: db 'Removed.', 13, 10, 0
msg_cant:   db 'Cannot remove it: another program has hooked INT 2Fh since.', 13, 10, 0
