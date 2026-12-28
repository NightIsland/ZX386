; bench BIOS image, F000:0000, 64K
bits 16
org 0
%macro T 1
 mov al,%1
 out 0xE4,al
%endmacro
start: cli
 cld
 xor ax,ax
 mov ss,ax
 mov sp,0x7000
 mov ds,ax
 mov es,ax
 xor di,di
 mov cx,0x400
 rep stosw
 call 0xC000:3
 mov ax,0x13
 int 0x10
 cli
 mov ax,0x2000      ; RAM source buffers
 mov ds,ax
 mov ax,0x4000
 mov es,ax
 ; copy benches to RAM segment 0x3000 so they run from ordinary RAM
 push ds
 push es
 push cs
 pop ds
 mov ax,0x3000
 mov es,ax
 xor si,si
 xor di,di
 mov cx,0x4000
 rep movsd
 pop es
 pop ds
 jmp 0x3000:ram
ram:
; fill source with small data
 xor si,si
.f: mov ax,si
 and ax,0x3f3f
 mov [si],ax
 add si,2
 jnz .f
 T 0
 T 1        ; ALU
 mov bp,1000
align 16
.a: add ax,bx
 xor dx,ax
 add cx,dx
 and bx,cx
 or  ax,dx
 sub dx,cx
 add bx,ax
 xor cx,bx
 dec bp
 jnz .a
 T 0
 xor si,si
 xor di,di
 T 2        ; load
 mov bp,1000
align 16
.b: mov ax,[si+2]
 mov bx,[si+4]
 mov cx,[si+6]
 mov dx,[si+8]
 mov ax,[si+10]
 mov bx,[si+12]
 mov cx,[si+14]
 mov dx,[si+16]
 dec bp
 jnz .b
 T 0
 T 3        ; store
 mov bp,1000
align 16
.c: mov [di+0x102],ax
 mov [di+0x104],bx
 mov [di+0x106],cx
 mov [di+0x108],dx
 mov [di+0x10a],ax
 mov [di+0x10c],bx
 mov [di+0x10e],cx
 mov [di+0x110],dx
 dec bp
 jnz .c
 T 0
 T 4        ; rep movsd RAM-RAM 8000 dwords
 xor si,si
 xor di,di
 mov cx,8000
 rep movsd
 T 0
 T 5
 xor di,di
 xor eax,eax
 mov cx,8000
 rep stosd
 T 0
 T 6        ; call/ret
 mov bp,300
align 16
.d: call sub1
 call sub1
 call sub1
 call sub1
 call sub1
 call sub1
 call sub1
 call sub1
 dec bp
 jnz .d
 T 0
 T 7        ; imul
 mov bp,1000
 mov cx,0x4123
 mov bx,0x5321
align 16
.e: mov ax,bx
 imul cx
 mov ax,bx
 imul cx
 mov ax,bx
 imul cx
 mov ax,bx
 imul cx
 dec bp
 jnz .e
 T 0
 T 8        ; textured span through a light table into a back buffer
 mov cx,20
.s0: push cx
 xor si,si
 xor di,di
 xor dx,dx
 mov bx,0x4000
 mov cx,0x5000
 mov bp,160
align 16
.s: mov bl,[si]
 add dx,cx
 adc si,1
 mov al,[bx]
 mov [es:di],al
 inc di
 dec bp
 jnz .s
 pop cx
 loop .s0
 T 0
 T 9        ; 3x3 rotate of 200 points, 16-bit fixed point
 mov cx,200
 xor si,si
 mov di,0x8000
align 16
.r: push cx
%assign m 0
%rep 3
 mov ax,[si]
 imul word [0x7000+m]
 mov bx,ax
 mov cx,dx
 mov ax,[si+2]
 imul word [0x7002+m]
 add bx,ax
 adc cx,dx
 mov ax,[si+4]
 imul word [0x7004+m]
 add bx,ax
 adc cx,dx
 shl bx,1
 rcl cx,1
 mov [di],cx
 add di,2
%assign m m+6
%endrep
 add si,6
 pop cx
 dec cx
 jnz .r
 T 0
 mov ax,0xA000
 mov es,ax
 T 10       ; frame copy to VGA mode 13h (quarter frame)
 xor si,si
 xor di,di
 mov cx,4000
 rep movsd
 T 0
 T 11       ; byte writes to VGA
 xor di,di
 mov bp,2000
align 16
.v: mov [es:di],al
 inc di
 dec bp
 jnz .v
 T 0
 T 12       ; big code: 16 KB of straight-line mixed code, 4 passes
 mov ax,0x4000
 mov es,ax
 mov cx,4
.w: push cx
 call bigcode
 pop cx
 loop .w
 T 0
; ---- Dhrystone in flat 32-bit protected mode, base 10000
 cs lgdt [gdtr]
 push cs
 pop ds
 mov ax,0x1000
 mov es,ax
 mov si,dhry
 xor di,di
 mov cx,(dhry_end-dhry+3)/4
 rep movsd
 xor eax,eax
 mov cx,0x2000
 rep stosd
 mov eax,cr0
 or al,1
 mov cr0,eax
 jmp dword 8:(0x30000+pm-0x10000)
align 16
sub1: ret
align 4
gdt: dq 0
 dq 0x00CF9B010000FFFF
 dq 0x00CF93010000FFFF
gdtr: dw 23
 dd 0x30000+gdt
bits 32
pm: mov ax,16
 mov ds,ax
 mov es,ax
 mov ss,ax
 mov esp,0xF000
 jmp 8:0
bits 16
align 16
bigcode:
%assign k 0
%rep 640
 mov ax,[si+k]
 add bx,ax
 mov [di+k],bx
 shr ax,3
 cmp ax,dx
 je near $+4
 xor dx,bx
 add ax,[si+k+64]
 mov cx,ax
%assign k k+32
%if k >= 16384
 %assign k 0
%endif
%endrep
 ret
bigend:
align 16
dhry: incbin "dhry.bin"
dhry_end:
 times 0xFFF0-($-$$) db 0
 jmp 0xF000:start
 times 0x10000-($-$$) db 0
