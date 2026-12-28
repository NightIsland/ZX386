.section .text.start,"ax"
.globl _start
_start: call dhrystone_main
 movl %eax,%ebx
 movb $0xfd,%al
 testl %ebx,%ebx
 jz 1f
 movb $0xfc,%al
1: outb %al,$0xe4
2: jmp 2b
