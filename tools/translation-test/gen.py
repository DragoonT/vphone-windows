"""Write random ARM64 test routines (see run.sh): python gen.py <seed> <count> [share of vector and floating-point instructions, 0 to 1] > t.S"""
import random,sys
seed,N=int(sys.argv[1]),int(sys.argv[2]);VEC=float(sys.argv[3]) if len(sys.argv)>3 else 0;R=random.Random(seed)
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
def vec():
    # vector and floating-point instructions on v0 to v7, whose elements start as whatever came before
    C=R.choice;v=lambda:R.randrange(8);d,n,m,a=v(),v(),v(),v()
    I=C(['8b','16b','4h','8h','2s','4s']);I2=C([I,I,'2d']);F=C(['2s','4s','2d']);B=C(['8b','16b'])
    bits={'b':8,'h':16,'s':32,'d':64};el=I2[-1];w=bits[el]
    E=C(['4h','8h','2s','4s']);ei=f'v{m}.{E[-1]}[{R.randrange(8 if E[-1]=="h" else 4)}]'
    fe=f'v{m}.{F[-1]}[{R.randrange(4 if F[-1]=="s" else 2)}]'
    k=R.random()
    if k<.12: return C(['mul','mla','mls'])+f' v{d}.{E},v{n}.{E},{ei}'
    if k<.24: return C(['add','sub','cmeq','cmgt','cmge','cmhi','cmhs','cmtst','addp','sshl','ushl','sqadd','uqadd','sqsub','uqsub','zip1','zip2','uzp1','uzp2','trn1','trn2'])+f' v{d}.{I2},v{n}.{I2},v{m}.{I2}'
    if k<.34: return C(['mul','mla','mls','smax','umax','smin','umin','sabd','uabd','saba','uaba','shadd','uhadd','urhadd','smaxp','uminp'])+f' v{d}.{I},v{n}.{I},v{m}.{I}'
    if k<.40: return C(['and','orr','eor','bic','orn','bsl','bit','bif'])+f' v{d}.{B},v{n}.{B},v{m}.{B}'
    if k<.48: return C(['sshr','ushr','ssra','usra','sri','srshr','urshr'])+f' v{d}.{I2},v{n}.{I2},#{R.randrange(1,w+1)}' if R.random()<.6 else C(['shl','sli'])+f' v{d}.{I2},v{n}.{I2},#{R.randrange(w)}'
    if k<.53: return C([f'neg v{d}.{I2},v{n}.{I2}',f'abs v{d}.{I2},v{n}.{I2}',f'not v{d}.{B},v{n}.{B}',f'cnt v{d}.{B},v{n}.{B}',f'clz v{d}.{I},v{n}.{I}',f'rev64 v{d}.{I},v{n}.{I}',f'cmlt v{d}.{I2},v{n}.{I2},#0',f'cmeq v{d}.{I2},v{n}.{I2},#0'])
    if k<.58: return C([f'ext v{d}.16b,v{n}.16b,v{m}.16b,#{R.randrange(16)}',f'tbl v{d}.{B},{{v{n}.16b}},v{m}.{B}',f'dup v{d}.4s,w{r()}',f'dup v{d}.8h,v{n}.h[{R.randrange(8)}]',f'mov v{d}.d[{R.randrange(2)}],x{r()}',f'umov w{r()},v{n}.b[{R.randrange(16)}]',f'movi v{d}.4s,#{R.randrange(256)}',f'addv s{d},v{n}.4s',f'uminv h{d},v{n}.8h'])
    if k<.64: return C([f'xtn v{d}.4h,v{n}.4s',f'xtn2 v{d}.16b,v{n}.8h',f'sxtl v{d}.4s,v{n}.4h',f'uxtl2 v{d}.8h,v{n}.16b',f'smull v{d}.4s,v{n}.4h,v{m}.4h',f'umlal2 v{d}.2d,v{n}.4s,v{m}.4s',f'saddw v{d}.8h,v{n}.8h,v{m}.8b',f'sqxtn v{d}.2s,v{n}.2d',f'smlsl v{d}.4s,v{n}.4h,v{m}.h[3]'])
    if k<.74: return C(['fadd','fsub','fmul','fdiv','fmla','fmls','fmax','fmin','fmaxnm','fminnm','fabd','faddp','fcmeq','fcmgt','fcmge','facgt','fmulx'])+f' v{d}.{F},v{n}.{F},v{m}.{F}'
    if k<.78: return C(['fmul','fmla','fmls','fmulx'])+f' v{d}.{F},v{n}.{F},{fe}'
    if k<.84: return C(['fneg','fabs','fsqrt','frintn','frintm','frintp','frintz','frinta','frintx','fcvtzs','fcvtzu','fcvtns','scvtf','ucvtf'])+f' v{d}.{F},v{n}.{F}'
    if k<.87: return C([f'fcvtl v{d}.2d,v{n}.2s',f'fcvtn v{d}.2s,v{n}.2d',f'fcvtl v{d}.4s,v{n}.4h',f'fcvtn v{d}.4h,v{n}.4s',f'fcmgt v{d}.{F},v{n}.{F},#0.0'])
    t=C('sd')
    if k<.93: return C([C(['fadd','fsub','fmul','fdiv','fmax','fmin','fmaxnm','fnmul'])+f' {t}{d},{t}{n},{t}{m}',C(['fmadd','fmsub','fnmadd','fnmsub'])+f' {t}{d},{t}{n},{t}{m},{t}{a}',C(['fneg','fabs','fsqrt','fmov','frintn','frintz','frintm','frinta'])+f' {t}{d},{t}{n}',f'fcsel {t}{d},{t}{n},{t}{m},{C(CC)}'])
    if k<.98: return C([f'fcmp {t}{n},{t}{m}',f'fcmp {t}{n},#0.0',f'fccmp {t}{n},{t}{m},#{R.randrange(16)},{C(CC)}',f'fcvt d{d},s{n}',f'fcvt s{d},d{n}',f'fcvt h{d},{t}{n}',f'fcvt {t}{d},h{n}',f'fcvtzs x{r()},{t}{n}',f'fcvtzu w{r()},{t}{n}',f'scvtf {t}{d},x{r()}',f'ucvtf {t}{d},w{r()}',f'fmov x{r()},d{n}',f'fmov s{d},w{r()}'])
    return f'str q{n},[x18,#{16*R.randrange(32)}]\n ldr q{d},[x18,#{16*R.randrange(32)}]'
def insn():
    if VEC and R.random()<VEC: return vec()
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
