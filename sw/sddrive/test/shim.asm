; Test shim for SDDRIVE under QEMU: stands in for the ZX386 disk ROM's raw
; card functions (INT 13h DL=80h, AH=E0h-E2h), with BIOS disk 81h as the
; card. It reads the card's partition and BPB itself to fill the same card
; information block as the ROM. zx_clus (the \MACHINES\ZX386 cluster) is
; patched in by the test script (file offset 27).
; nasm -f bin shim.asm -o SHIM.COM
bits 16
cpu 386
org 100h
            jmp install

old13:      dd 0
ci:
ci_part:    dd 0
ci_fat:     dd 0
ci_fatsz:   dd 0
ci_data:    dd 0
ci_root:    dd 0
ci_zx:      dd 0                    ; (file offset 27: run_test.py patches it)
ci_fsi:     dd 0
ci_ncl:     dd 0
ci_spc:     db 0
ci_nfats:   db 0
ci_f32:     db 0
ci_hc:      db 1
ci_rlba:    dd 0
ci_rsec:    dw 0
            dw 0
ci_cache:   dd -1
            times 16 db 0

int13:      cmp dl, 80h
            jne .chain
            cmp ah, 0E0h
            je .info
            cmp ah, 0E1h
            je .rd
            cmp ah, 0E2h
            je .wr
.chain:     jmp far [cs:old13]
.info:      mov bx, 'ZX'
            mov cx, 0100h
            push cs
            pop es
            mov di, ci
            clc
            jmp .ret
.rd:        mov ah, 42h
            jmp .go
.wr:        mov ax, 4300h
.go:        mov dl, 81h
            pushf
            call far [cs:old13]
            mov dl, 80h
.ret:       push bp
            mov bp, sp
            jc .e
            and byte [bp + 6], 0FEh
            pop bp
            iret
.e:         or byte [bp + 6], 1
            pop bp
            iret

install:    mov [dapseg], ds
            mov ax, 3513h
            int 21h
            mov [old13], bx
            mov [old13 + 2], es
            push ds
            pop es
            ; MBR
            mov ah, 42h
            mov dl, 81h
            mov dword [dap + 8], 0
            mov si, dap
            int 13h
            jc fail
            mov eax, [buf + 1BEh + 8]       ; first partition
            mov [ci_part], eax
            mov [dap + 8], eax
            mov ah, 42h
            mov dl, 81h
            mov si, dap
            int 13h
            jc fail
            mov ebx, [ci_part]
            mov al, [buf + 13]
            mov [ci_spc], al
            movzx eax, word [buf + 14]
            add eax, ebx
            mov [ci_fat], eax
            movzx ecx, word [buf + 22]
            test ecx, ecx
            jnz .f16
            mov ecx, [buf + 36]
            mov byte [ci_f32], 1
            movzx edx, word [buf + 48]
            add edx, ebx
            mov [ci_fsi], edx
.f16:       mov [ci_fatsz], ecx
            movzx edx, byte [buf + 16]
            mov [ci_nfats], dl
            imul ecx, edx
            add eax, ecx
            mov [ci_rlba], eax
            movzx ecx, word [buf + 17]
            add ecx, 15
            shr ecx, 4
            mov [ci_rsec], cx
            add eax, ecx
            mov [ci_data], eax
            movzx edx, word [buf + 19]
            test edx, edx
            jnz .tot
            mov edx, [buf + 32]
.tot:       add edx, ebx
            sub edx, eax
            mov eax, edx
            xor edx, edx
            movzx ecx, byte [ci_spc]
            div ecx
            mov [ci_ncl], eax
            xor eax, eax
            cmp byte [ci_f32], 0
            je .r16
            mov eax, [buf + 44]
.r16:       mov [ci_root], eax
            mov ax, 2513h
            mov dx, int13
            int 21h
            mov dx, msg_ok
            mov ah, 9
            int 21h
            mov dx, (install - $$ + 100h + 15) / 16
            mov ax, 3100h
            int 21h
fail:       mov dx, msg_fail
            mov ah, 9
            int 21h
            mov ax, 4C01h
            int 21h

dap:        db 16, 0
            dw 1, buf
dapseg:     dw 0
            dd 0, 0
msg_ok:     db 'SHIM: card = BIOS disk 81h', 13, 10, '$'
msg_fail:   db 'SHIM: cannot read disk 81h', 13, 10, '$'
buf:
