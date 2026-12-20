using System;
using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace VPhone {
    // All connect/read/write/wait/close operations belong to background threads.
    public sealed class WindowControl : IDisposable {
        [DllImport("user32.dll", EntryPoint = "PostMessageW")]
        static extern bool PostMessage(IntPtr h, int m, IntPtr w, IntPtr l);
        static readonly char[] newlineChars = new char[] { '\r', '\n' };
        public readonly ConcurrentQueue<string> Replies = new ConcurrentQueue<string>();
        sealed class Request { public string Line; public int Generation; }
        readonly ConcurrentQueue<Request> outgoing = new ConcurrentQueue<Request>();
        volatile int generation;
        readonly AutoResetEvent wake = new AutoResetEvent(false);
        readonly int port;
        volatile bool stopped, connected;
        long notifyHwnd;
        int notifyMsg;
        public WindowControl(int port) {
            this.port = port;
            new Thread(Run) { IsBackground = true, Name = "vphone control" }.Start();
        }
        public void SetNotify(IntPtr hwnd, int msg) {
            notifyMsg = msg;
            Interlocked.Exchange(ref notifyHwnd, hwnd.ToInt64());
        }
        void EnqueueReply(string line) {
            Replies.Enqueue(line);
            long h = Interlocked.Read(ref notifyHwnd);
            if (h != 0) PostMessage(new IntPtr(h), notifyMsg, IntPtr.Zero, IntPtr.Zero);
        }
        public bool Send(string line, int expectedGeneration) {
            if (!connected || stopped || generation != expectedGeneration || line.IndexOfAny(newlineChars) >= 0) return false;
            outgoing.Enqueue(new Request { Line = line, Generation = expectedGeneration });
            try { wake.Set(); } catch (ObjectDisposedException) { return false; }
            return true;
        }
        public void Dispose() { if (stopped) return; stopped = true; Interlocked.Exchange(ref notifyHwnd, 0); wake.Set(); } // Never join on the UI thread.
        void Run() {
            while (!stopped) {
                using (var client = new TcpClient()) {
                    Thread reader = null;
                    try {
                        client.Connect(IPAddress.Loopback, port);
                        client.NoDelay = true;
                        var stream = client.GetStream(); stream.WriteTimeout = 1000;
                        generation++; connected = true; EnqueueReply("connected " + generation);
                        reader = new Thread(() => {
                            try {
                                // Bound incoming lines; read in chunks and decode UTF-8 only once a full line arrives.
                                byte[] chunk = new byte[4096];
                                byte[] lineBuf = new byte[256];
                                int lineLen = 0;
                                bool overflow = false;
                                while (!stopped && !overflow) {
                                    int n = stream.Read(chunk, 0, chunk.Length);
                                    if (n <= 0) break;
                                    int pos = 0;
                                    while (pos < n) {
                                        int nl = Array.IndexOf(chunk, (byte)10, pos, n - pos);
                                        if (nl >= 0) {
                                            int part = nl - pos;
                                            if (lineLen + part > 65536) { overflow = true; break; }
                                            string decoded;
                                            if (lineLen == 0) {
                                                int end = part > 0 && chunk[nl - 1] == 13 ? part - 1 : part;
                                                decoded = Encoding.UTF8.GetString(chunk, pos, end);
                                            } else {
                                                if (part > 0) {
                                                    if (lineLen + part > lineBuf.Length) {
                                                        int cap = lineBuf.Length;
                                                        while (cap < lineLen + part) cap = Math.Min(65536, cap * 2);
                                                        Array.Resize(ref lineBuf, cap);
                                                    }
                                                    Buffer.BlockCopy(chunk, pos, lineBuf, lineLen, part);
                                                    lineLen += part;
                                                }
                                                int end = lineLen;
                                                while (end > 0 && lineBuf[end - 1] == 13) end--;
                                                decoded = Encoding.UTF8.GetString(lineBuf, 0, end);
                                                lineLen = 0;
                                            }
                                            EnqueueReply(decoded.TrimEnd('\r'));
                                            pos = nl + 1;
                                        } else {
                                            int part = n - pos;
                                            if (lineLen + part > 65536) { overflow = true; break; }
                                            if (lineLen + part > lineBuf.Length) {
                                                int cap = lineBuf.Length;
                                                while (cap < lineLen + part) cap = Math.Min(65536, cap * 2);
                                                Array.Resize(ref lineBuf, cap);
                                            }
                                            Buffer.BlockCopy(chunk, pos, lineBuf, lineLen, part);
                                            lineLen += part;
                                            pos = n;
                                        }
                                    }
                                }
                            } catch { } finally { connected = false; wake.Set(); }
                        }) { IsBackground = true, Name = "vphone control reader" };
                        reader.Start();
                        while (!stopped && connected) {
                            Request request;
                            while (connected && outgoing.TryDequeue(out request)) {
                                if (request.Generation != generation) continue;
                                byte[] bytes = Encoding.UTF8.GetBytes(request.Line + "\n");
                                stream.Write(bytes, 0, bytes.Length);
                            }
                            if (stopped || !connected) break;
                            wake.WaitOne();
                        }
                    } catch { } finally {
                        connected = false; client.Close();
                        if (reader != null) reader.Join();
                        Request ignored; while (outgoing.TryDequeue(out ignored)) { }
                        EnqueueReply("disconnected");
                    }
                }
                if (!stopped) wake.WaitOne(500);
            }
            wake.Dispose();
        }
    }
}
