; self-modifying code, A20 and coherency test, as a BIOS image. E4: FD pass, FC fail
bits 16
org 0
start: cli
 cld
 xor ax,ax
 mov ss,ax
 mov sp,0x7000
 mov al,0
 out 0x64,al
 mov al,2
 out 0x92,al          ; A20 on
 push cs
 pop ds
 mov ax,0x3000
 mov es,ax
 xor si,si
 xor di,di
 mov cx,0x1000
 rep movsd
 jmp 0x3000:ram
ram: push cs
 pop ds
 push cs
 pop es
; 1: patch an immediate right before executing it, after a short jump
 mov cx,2000
 xor dx,dx
.a: inc dx
 mov [.p+1],dx
 jmp short $+2
.p: mov ax,0
 cmp ax,dx
 jne fail
 loop .a
; 2: patch with a near jump to another line, store pair back to back
 mov cx,2000
.b: inc dx
 mov [q1+1],dx
 mov [q2+1],dx
 call q1
 cmp ax,dx
 jne fail
 cmp bx,dx
 jne fail
 loop .b
; 3: overwrite a routine with rep movsb, call it, at different alignments
 mov bp,64
.c: mov si,r1
 test bp,1
 jz .c1
 mov si,r2
.c1: mov di,0x3000
 add di,bp
 mov bx,di
 mov cx,r2-r1
 rep movsb
 call bx
 mov dx,0x1111
 test bp,1
 jz .c2
 mov dx,0x2222
.c2: cmp ax,dx
 jne fail
 dec bp
 jnz .c
; 4: A20: FFFF:0010+x against 0000:x with the gate on and off
 xor ax,ax
 mov ds,ax
 mov ax,0xFFFF
 mov es,ax
 mov bp,50
.d: mov al,2
 out 0x92,al
 in al,0x92
 mov word [0x600],0x1234
 mov word [es:0x610],0x5678
 cmp word [0x600],0x1234
 jne fail
 cmp word [es:0x610],0x5678
 jne fail
 mov al,0
 out 0x92,al
 in al,0x92
 cmp word [es:0x610],0x1234
 jne fail
 mov word [es:0x610],bp
 cmp [0x600],bp
 jne fail
 mov al,2
 out 0x92,al
 in al,0x92
 cmp word [es:0x610],0x5678
 jne fail
 dec bp
 jnz .d
; 5: writes to ROM must not show
 mov ax,0xF000
 mov ds,ax
 mov ax,[0x100]
 mov dx,ax
 not ax
 mov [0x100],ax
 cmp [0x100],dx
 jne fail
; 6: random reads/writes, sizes and conflicts: fill 64K at 40000, alias at 48000
 mov ax,0x4000
 mov ds,ax
 mov ax,0x5000
 mov es,ax
 mov cx,8000
 mov ebx,0x12345
.e: imul ebx,ebx,69069
 inc ebx
 mov eax,ebx
 shr eax,14
 mov si,ax
 and si,0x7FFC
 mov [si],ebx
 mov [es:si],bl
 mov [si+0x8001],bx
 mov dl,[si]
 cmp dl,[es:si]
 jne fail
 cmp [si],ebx
 jne fail
 cmp [si+0x8001],bx
 jne fail
 dec cx
 jnz .e
 mov al,0xFD
 out 0xE4,al
 jmp $
fail: mov al,0xFC
 out 0xE4,al
 jmp $
align 16
q1: mov ax,0
 jmp near q2
 times 40 nop
q2: mov bx,0
 ret
r1: mov ax,0x1111
 ret
r2: mov ax,0x2222
 ret
r3:
 times 0xFFF0-($-$$) db 0
 jmp 0xF000:start
 times 0x10000-($-$$) db 0
