"""Write random ARM64 test routines (see run.sh): python gen.py <seed> <count> > t.S"""
import random,sys
seed,N=int(sys.argv[1]),int(sys.argv[2]);R=random.Random(seed)
CC='eq ne hs lo mi pl vs vc hi ls ge lt gt le'.split()
r=lambda:R.randrange(0,16)
def reg(n,w): return ('x' if w else 'w')+str(n)
o=[]
def mem():
    # atomics and unaligned accesses: x17 is a scratch address into the 512 bytes that are checked
    z=R.choice([1,2,4,8]);x=reg(r(),z==8);y=reg(r(),z==8);v=reg(r(),z==8);t={1:'b',2:'h'}.get(z,'')
    at=f'add x17,x18,#{z*R.randrange(504//z)}\n '
    k=R.random()
    if k<.55: return at+R.choice([f'{q}{R.choice(["","a","l","al"])}{t} {x},{y},[x17]' for q in ('ldadd','ldclr','ldset','ldeor','swp','cas','cas')])
    if k<.62: return at+f'{R.choice(["stadd","stclr","stset","steor"])}{t} {x},[x17]'
    if k<.66: return at+f'ldxr{t} {x},[x17]\n stxr{t} w16,{v},[x17]\n eor x{r()},x{r()},x16'
    u=f'add x17,x18,#{R.randrange(1,480)}\n '; a,b=R.sample(range(16),2)
    return u+R.choice([f'ldr{t} {x},[x17]',f'str{t} {x},[x17]',f'ldr{t} {x},[x17]',f'str{t} {x},[x17]',f'ldrsw x{r()},[x17]',f'ldrsh x{r()},[x17]',f'ldp x{a},x{b},[x17]',f'stp x{a},x{b},[x17]',f'ldr d{R.randrange(8)},[x17]',f'str d{R.randrange(8)},[x17]',f'str q{R.randrange(8)},[x17]'])
def insn():
    if R.random()<.12: return mem()
    k=R.random();w=R.random()<.6;a,b,c=[reg(r(),w) for _ in range(3)]
    if k<.16: return R.choice([f'cmp {a},{b}',f'cmp {a},#{R.choice([0,1,4095,R.randrange(4096)])}',f'subs {a},{b},{c}',f'subs {a},{a},#1',f'cmp {a},{b},lsl #{R.randrange(31)}',f'cmp {a},w{r()},sxtw' if w else f'cmp {a},{b},uxtb'])
    if k<.22: return R.choice([f'adds {a},{b},{c}',f'cmn {a},{b}',f'cmn {a},#1',f'adcs {a},{b},{c}',f'sbcs {a},{b},{c}',f'negs {a},{b}'])
    if k<.32: return R.choice([f'tst {a},{b}',f'tst {a},#{R.choice([1,0xff,0x80000000 if w else 0x80000000,0xf0])}',f'ands {a},{b},{c}',f'bics {a},{b},{c}',f'ands {a},{b},#0xff'])
    cc=R.choice(CC)
    if k<.45: return R.choice([f'csel {a},{b},{c},{cc}',f'csinc {a},{b},{c},{cc}',f'cset {a},{cc}',f'csetm {a},{cc}',f'csneg {a},{b},{c},{cc}',f'csinv {a},{b},{c},{cc}'])
    if k<.50: return R.choice([f'ccmp {a},{b},#{R.randrange(16)},{cc}',f'ccmn {a},#{R.randrange(32)},#{R.randrange(16)},{cc}'])
    if k<.54: return R.choice([f'mrs x{r()},nzcv',f'and x17,x{r()},#0xf0000000\n msr nzcv,x17','cfinv'])
    if k<.60: return R.choice([f'fcmp d{R.randrange(8)},d{R.randrange(8)}',f'fcsel d{R.randrange(8)},d{R.randrange(8)},d{R.randrange(8)},{cc}',f'fccmp d{R.randrange(8)},d{R.randrange(8)},#{R.randrange(16)},{cc}',f'fmov x{r()},d{R.randrange(8)}',f'fjcvtzs w{r()},d{R.randrange(8)}',f'scvtf d{R.randrange(8)},x{r()}'])
    if k<.74: return R.choice([f'ldr {a},[x18,#{8*R.randrange(64)}]',f'str {a},[x18,#{8*R.randrange(64)}]',f'ldp x{0},x{1},[x18,#{16*R.randrange(16)}]',f'strb w{r()},[x18,#{R.randrange(512)}]'])
    return R.choice([f'add {a},{b},{c}',f'sub {a},{b},#{R.randrange(4096)}',f'eor {a},{b},{c}',f'orr {a},{b},{c}',f'mul {a},{b},{c}',f'lsr {a},{b},#{R.randrange(31)}',f'asr {a},{b},{c}',f'mvn {a},{b}',f'sxtw x{r()},w{r()}',f'clz {a},{b}'])
print('.text\n.globl tests\n.globl ntests')
for f in range(N):
    n=R.randrange(10,70)
    print(f't{f}:\n mov x19,x30')
    for i in range(n):
        print(f'L{f}_{i}:')
        k=R.random()
        if k<.16: 
            t=min(n,i+1+R.randrange(0,8)); print(' '+R.choice([f'b.{R.choice(CC)} ',f'b.{R.choice(CC)} ',f'cbz {reg(r(),R.random()<.5)},',f'cbnz {reg(r(),1)},',f'tbz w{r()},#{R.randrange(32)},',f'tbnz x{r()},#{R.randrange(64)},'])+f'L{f}_{t}')
        elif k<.21: print(f' b L{f}_{min(n,i+1+R.randrange(0,10))}')
        elif k<.23 and i>3:   # bounded backward branch: x20 counts down
            print(f' subs x20,x20,#1\n b.mi L{f}_{i+1}\n {insn()}\n b.{R.choice(CC)} L{f}_{R.randrange(max(0,i-10),i)}')
        elif k<.25: print(f' bl leaf{R.randrange(8)}')
        else: print(' '+insn())
    print(f'L{f}_{n}:\n ret x19')
for i in range(8): print(f'leaf{i}:\n {insn()}\n {insn()}\n ret')
print('.section .rodata\n.align 3\ntests:'); 
for f in range(N): print(f' .quad t{f}')
print(f'ntests: .quad {N}')
