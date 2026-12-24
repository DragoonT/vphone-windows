// Bare-metal runner for the routines gen.py writes: maps memory, runs each routine 24 times from
// known registers and memory, and prints a hash of registers, flags and memory (semihosting).
.section .boot,"ax"
.globl _start
_start: adr x0,vec
 msr vbar_el1,x0
 mov x0,#(3<<20)
 msr cpacr_el1,x0
 isb
 ldr x0,=stack
 mov sp,x0
 // identity map with the MMU on (4 KiB granule, 1 GiB blocks)
 ldr x0,=pt
 ldr x1,=0x00000000000401
 orr x1,x1,#0x4
 str x1,[x0]
 ldr x1,=0x40000701
 str x1,[x0,#8]
 msr ttbr0_el1,x0
 ldr x1,=0x0000000000ff
 msr mair_el1,x1
 ldr x1,=0x0000000200803519
 msr tcr_el1,x1
 isb
 tlbi vmalle1
 dsb sy
 isb
 mrs x1,sctlr_el1
 orr x1,x1,#1
 msr sctlr_el1,x1
 isb
 ldr x21,=tests
 ldr x22,=ntests
 ldr x22,[x22]
 mov x23,#0
 ldr x28,=0x9e3779b97f4a7c15
next: ldr x24,[x21,x23,lsl #3]
 mov x25,#0
 mov x26,#0          // hash
run: ldr x18,=scratch
 // registers from a generator seeded by test and run
 add x27,x23,#1
 mul x27,x27,x28
 eor x27,x27,x25
 .irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
 mul x27,x27,x28
 eor x27,x27,x27,lsr #29
 mov x\n,x27
 .endr
 tst x25,#1
 b.eq 1f
 and x0,x0,#3
 and x1,x1,#3
 mov x2,x1
 sxtb x3,w3
 mov x4,#0
 neg x5,x1
 mov w6,#0x80000000
1: mov x16,#64
2: sub x16,x16,#1
 mul x27,x27,x28
 eor x27,x27,x27,lsr #29
 str x27,[x18,x16,lsl #3]
 cbnz x16,2b
 .irp n,0,1,2,3,4,5,6,7
 scvtf d\n,w\n
 .endr
 mov x20,#12
 msr nzcv,xzr
 blr x24
 mrs x17,nzcv
 add x26,x26,x17
 .irp n,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15
 eor x26,x26,x\n
 mul x26,x26,x28
 eor x26,x26,x26,lsr #32
 .endr
 .irp n,0,1,2,3,4,5,6,7
 fmov x17,d\n
 eor x26,x26,x17
 mul x26,x26,x28
 eor x26,x26,x26,lsr #32
 mov x17,v\n\().d[1]
 eor x26,x26,x17
 mul x26,x26,x28
 eor x26,x26,x26,lsr #32
 .endr
 mov x16,#64
3: sub x16,x16,#1
 ldr x17,[x18,x16,lsl #3]
 eor x26,x26,x17
 mul x26,x26,x28
 eor x26,x26,x26,lsr #32
 cbnz x16,3b
 add x25,x25,#1
 cmp x25,#24
 b.ne run
 // print the hash
 ldr x1,=buf
 mov x2,#16
4: sub x2,x2,#1
 and x3,x26,#15
 lsr x26,x26,#4
 cmp x3,#10
 add x4,x3,#'0'
 add x5,x3,#'a'-10
 csel x4,x4,x5,lo
 strb w4,[x1,x2]
 cbnz x2,4b
 mov w0,#4
 hlt #0xf000
 add x23,x23,#1
 cmp x23,x22
 b.ne next
 b done
.align 11
vec: .rept 16
 b fault
 .align 7
 .endr
fault: ldr x1,=fbuf
 mov w0,#4
 hlt #0xf000
done: ldr x1,=ex
 mov w0,#0x18
 hlt #0xf000
 b .
.data
.align 4
ex: .quad 0x20026,0
buf: .ascii "0123456789abcdef\n\0"
fbuf: .ascii "FAULT\n\0"
.bss
.align 12
pt: .skip 4096
scratch: .skip 4096
.skip 16384
stack:
