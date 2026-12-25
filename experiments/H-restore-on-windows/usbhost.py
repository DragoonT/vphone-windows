"""usbhost.py QEMU_PORT [RPC_PORT] [MUX_PORT]: the USB host of a phone in DFU, recovery and restore mode, without a
USB driver. Serves fakeusb.c (recovery) and speaks usbmuxd's protocol (restore mode) on 127.0.0.1. Trial."""
import asyncio, errno, importlib.util, os, plistlib, struct, sys, time
os.environ.setdefault('VUSB_URB_TIMEOUT', '300')
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location('vu', os.path.join(HERE, "..", "..", 'vphone-linux', 'tools', 'vusb-usbip.py'))
vu = importlib.util.module_from_spec(spec); spec.loader.exec_module(vu)
T0 = time.time()
def log(*a): print('%6.1f' % (time.time() - T0), *a, file=sys.stderr, flush=True)
vu.log = log
MTU = 32768
SYN, RST, ACK = 2, 4, 16

class Host(vu.USBIPBridge):
    stage = 0; desc = None; mux = None
    async def control(self, setup, data=b''):
        if setup[:2] == b'\x00\x09' and setup[2] in (0, self.guest_config): return b''
        r = await self.usb.control(setup, data)
        if setup[:2] == b'\x00\x09': self.guest_config = setup[2]
        return r
    async def discover(self, reset_timeout=vu.CTRL_TIMEOUT):
        self.desc = None
        if self.mux: self.mux.close(); self.mux = None
        await super().discover(reset_timeout)
        get = lambda v, i, n: struct.pack('<BBHHH', 0x80, 6, v, i, n)
        dev = (await self.usb.control(get(0x100, 0, 18)))[:18]
        cfg = await self.usb.control(get(0x200, 0, 9)); cfg = await self.usb.control(get(0x200, 0, int.from_bytes(cfg[2:4], 'little')))
        eps, on, off = {}, False, 0
        while off + 2 <= len(cfg):
            n, t = cfg[off], cfg[off + 1]
            if n < 2: break
            if t == 4: on = tuple(cfg[off + 5:off + 8]) == (0xff, 0xfe, 2)
            if t == 5 and on: eps['in' if cfg[off + 2] & 0x80 else 'out'] = cfg[off + 2] & 0x7f
            off += n
        await self.control(struct.pack('<BBHHH', 0, 9, cfg[5], 0, 0))
        self.stage += 1; self.desc = dev
        if self.pci_stage and len(eps) == 2:
            lang = await self.usb.control(get(0x300, 0, 255)); s = await self.usb.control(get(0x300 | dev[16], int.from_bytes(lang[2:4], 'little'), 255))
            serial = s[2:s[0]].decode('utf-16-le').rstrip('\0')
            if len(serial) == 24: serial = serial[:8] + '-' + serial[8:]
            self.mux = Mux(self, eps, serial, self.pid)
    async def bulk(self, ep, data, want):
        if ep & 0x80: return await self.usb.transfer(ep & 0x7f, True, max_length=want)
        if not data: await self.usb.transfer(ep, False)
        size = vu.BULK_SIZE or 512
        for o in range(0, len(data), size): await self.usb.transfer(ep, False, data[o:o + size])
        return len(data)
    async def rpc(self, r, w):
        try:
            while True:
                op, stage, ep, to, want, n = struct.unpack('<6I', await r.readexactly(24)); body = await r.readexactly(n); setup, data = body[:8], body[8:]
                st, out = 0, b''
                try:
                    if op == 1:
                        if self.desc: out = struct.pack('<I', self.stage) + self.desc; st = len(out)
                    elif not self.desc or stage != self.stage: st = -4
                    else:
                        if op == 2: out = (await asyncio.wait_for(self.control(setup, data), to / 1000 or None))[:want] if setup[0] & 0x80 else (await self.control(setup, data), b'')[1]; st = len(out) if setup[0] & 0x80 else len(data)
                        elif op == 3:
                            x = await asyncio.wait_for(self.bulk(ep, data, want), to / 1000 or None)
                            if ep & 0x80: out, st = x, len(x)
                            else: st = x
                        elif op == 4: log('USB reset asked for'); await self.usb.reset(); self.guest_config = None
                except (asyncio.TimeoutError, TimeoutError): st, out = -7, b''
                except vu.Stall: st, out = -9, b''
                except OSError as e: st, out = (-4 if e.errno == errno.ENODEV else -1), b''; log('rpc', op, e)
                w.write(struct.pack('<iI', st, len(out)) + out); await w.drain()
        except (asyncio.IncompleteReadError, ConnectionError): pass
        finally: w.close()

class Mux:
    """usbmuxd's device side: TCP-like connections inside USB transfers (usbmuxd/src/device.c)."""
    ids = 0
    def __init__(self, host, eps, serial, pid):
        Mux.ids += 1; self.id = Mux.ids; self.h, self.eps, self.serial, self.pid = host, eps, serial, pid
        self.version = 0; self.tx = 0; self.rx = 0xffff; self.port = 1; self.conns = {}; self.lock = asyncio.Lock(); self.ready = False; self.bytes = 0
        self.task = asyncio.create_task(self.run())
    def close(self):
        log('mux device', self.id, 'gone'); self.ready = False; self.task.cancel()
        for c in list(self.conns.values()): c.dead()
        notify('Detached', self)
    async def packet(self, proto, body):
        async with self.lock:
            if self.version >= 2:
                if proto == 2: self.tx, self.rx = 0, 0xffff
                b = struct.pack('>IIIHH', proto, 16 + len(body), 0xfeedface, self.tx, self.rx) + body; self.tx = (self.tx + 1) & 0xffff
            else: b = struct.pack('>II', proto, 8 + len(body)) + body
            await self.h.usb.transfer(self.eps['out'], False, b)
            if len(b) % 512 == 0: await self.h.usb.transfer(self.eps['out'], False)
    async def run(self):
        try:
            await self.packet(0, struct.pack('>III', 2, 0, 0)); buf = b''
            while True:
                buf += await self.h.usb.transfer(self.eps['in'], True, max_length=65536)
                while len(buf) >= 8:
                    proto, n = struct.unpack_from('>II', buf)
                    if n < 8 or n > 1 << 20: log('bad mux packet', buf[:16].hex()); buf = b''; break
                    if len(buf) < n: break
                    p, buf = buf[:n], buf[n:]; hd = 16 if self.version >= 2 else 8
                    if self.version >= 2: self.rx = struct.unpack_from('>H', p, 14)[0]
                    await self.input(proto, p[hd:])
        except asyncio.CancelledError: raise
        except Exception as e: log('mux reader ended:', repr(e)); [c.dead() for c in list(self.conns.values())]
    async def input(self, proto, b):
        if proto == 0:
            self.version = struct.unpack_from('>I', b)[0]
            if self.version >= 2: await self.packet(2, b'\x07')
            self.ready = True; log('mux v%d device %d pid %04x serial %s' % (self.version, self.id, self.pid, self.serial)); notify('Attached', self)
        elif proto == 1: log('device says', b)
        elif proto == 6:
            sp, dp, seq, ack, off, fl, win = struct.unpack_from('>HHIIBBH', b); c = self.conns.get(dp); data = b[20:]
            if not c or c.dport != sp:
                if not fl & RST: await self.packet(6, struct.pack('>HHIIBBHHH', dp, sp, 0, seq, 0x50, RST, 0, 0, 0))
                return
            await c.input(fl, ack, win << 8, data)

class Conn:
    def __init__(self, mux, dport):
        self.m, self.dport = mux, dport
        while mux.port in mux.conns: mux.port = mux.port % 65535 + 1
        self.sport = mux.port; mux.port = mux.port % 65535 + 1; mux.conns[self.sport] = self
        self.seq = self.ack = self.their_ack = self.win = 0; self.state = 'syn'; self.up = asyncio.get_running_loop().create_future(); self.room = asyncio.Event(); self.out = asyncio.Queue()
    async def send(self, fl, data=b''):
        await self.m.packet(6, struct.pack('>HHIIBBHHH', self.sport, self.dport, self.seq & 0xffffffff, self.ack & 0xffffffff, 0x50, fl, 131072 >> 8, 0, 0) + data)
    def dead(self):
        self.state = 'dead'; self.m.conns.pop(self.sport, None); self.room.set(); self.out.put_nowait(None)
        if not self.up.done(): self.up.set_result(False)
    async def input(self, fl, ack, win, data):
        self.their_ack, self.win = ack, win
        if self.state == 'syn':
            if fl != SYN | ACK: self.dead(); return
            self.seq += 1; self.ack += 1; self.state = 'up'; await self.send(ACK); self.room.set(); self.up.set_result(True)
        elif fl != ACK: self.dead()
        else:
            self.room.set()
            if data: self.ack += len(data); self.out.put_nowait(data); await self.send(ACK)
    async def serve(self, r, w):
        async def down():
            while (d := await self.out.get()) is not None: w.write(d); await w.drain()
        t = asyncio.create_task(down()); rd = None
        try:
            while self.state == 'up':
                room = min(self.win - ((self.seq - self.their_ack) & 0xffffffff), MTU - 36)
                if room <= 0:
                    self.room.clear(); room = min(self.win - ((self.seq - self.their_ack) & 0xffffffff), MTU - 36)
                    if room <= 0: await self.room.wait(); continue
                rd = asyncio.ensure_future(r.read(room)); await asyncio.wait({rd, t}, return_when=asyncio.FIRST_COMPLETED)
                if not rd.done(): rd.cancel(); break
                d = rd.result()
                if not d: break
                n = len(d); s = self.seq; await self.send(ACK, d); self.seq += n; self.m.bytes += n
        except (ConnectionError, OSError) as e: log('connection', self.dport, e)
        if self.state == 'up':
            try: await self.send(RST)
            except Exception: pass
            self.dead()
        try: await asyncio.wait_for(t, 5)
        except Exception: pass

listeners = {}
def rec(kind, m):
    d = {'MessageType': kind, 'DeviceID': m.id}
    if kind == 'Attached': d['Properties'] = {'ConnectionSpeed': 480000000, 'ConnectionType': 'USB', 'DeviceID': m.id, 'LocationID': 0x10000 + m.id, 'ProductID': m.pid, 'SerialNumber': m.serial}
    return d
def frame(d, tag): b = plistlib.dumps(d); return struct.pack('<IIII', 16 + len(b), 1, 8, tag) + b
def notify(kind, m):
    for w, tag in list(listeners.items()):
        try: w.write(frame(rec(kind, m), 0))
        except Exception: listeners.pop(w, None)
async def client(host, r, w):
    try:
        while True:
            n, ver, typ, tag = struct.unpack('<4I', await r.readexactly(16)); q = plistlib.loads(await r.readexactly(n - 16)); mt = q.get('MessageType')
            res = lambda k: w.write(frame({'MessageType': 'Result', 'Number': k}, tag)); m = host.mux if host.mux and host.mux.ready else None
            if mt == 'Listen':
                res(0); listeners[w] = tag
                if m: w.write(frame(rec('Attached', m), 0))
            elif mt == 'ListDevices': w.write(frame({'DeviceList': [rec('Attached', m)] if m else []}, tag))
            elif mt == 'ReadBUID': w.write(frame({'BUID': '00000000-0000-0000-0000-000000000001'}, tag))
            elif mt == 'Connect':
                if not m or q['DeviceID'] != m.id: res(2)
                else:
                    c = Conn(m, struct.unpack('>H', struct.pack('<H', q['PortNumber'] & 0xffff))[0]); await c.send(SYN); ok = await c.up
                    res(0 if ok else 3); await w.drain(); log('connect to port', c.dport, 'ok' if ok else 'refused')
                    if ok: await c.serve(r, w); return
            else: res(2 if mt == 'ReadPairRecord' else 0)
            await w.drain()
    except (asyncio.IncompleteReadError, ConnectionError, OSError): pass
    finally: listeners.pop(w, None); w.close()
async def forward(host, r, w):
    """127.0.0.1:2222 is the phone's port 22."""
    try:
        if not (host.mux and host.mux.ready): return
        c = Conn(host.mux, 22); await c.send(SYN)
        if await c.up: await c.serve(r, w)
    except (ConnectionError, OSError): pass
    finally: w.close()
async def main():
    qp, rp, mp = (list(map(int, sys.argv[1:])) + [3241, 27015])[:3] if len(sys.argv) < 4 else map(int, sys.argv[1:4])
    r, w = await asyncio.open_connection('127.0.0.1', qp, limit=1 << 20); usb = vu.VUSB(r, w); pump = asyncio.create_task(usb.run()); host = Host(usb)
    s1 = await asyncio.start_server(host.rpc, '127.0.0.1', rp, limit=1 << 20); s2 = await asyncio.start_server(lambda a, b: client(host, a, b), '127.0.0.1', mp, limit=1 << 18)
    s3 = await asyncio.start_server(lambda a, b: forward(host, a, b), '127.0.0.1', 2222, limit=1 << 18)
    for _ in range(60):
        usb.detached.clear()
        try: await host.discover(20); break
        except Exception as e: log('not ready:', repr(e)); await asyncio.sleep(1)
    asyncio.create_task(host.follow_stages())
    async def stat():
        last = 0
        while True:
            await asyncio.sleep(30)
            if host.mux and host.mux.bytes != last: log('sent over mux: %.0f MB' % (host.mux.bytes / 1e6)); last = host.mux.bytes
    asyncio.create_task(stat()); await pump; log('QEMU is gone')
asyncio.run(main())
