# OpenGL ES mipmap fix for a phone folder, made while the phone is off (dot-sourced by vphone.ps1).
#
# Why: AppleMetalGLRenderer generates a small power-of-two texture's mipmaps on the CPU after
# asking the Metal texture -canGenerateMipmapLevels. The paravirtual GPU's texture class does not
# implement that method, so glGenerateMipmap raises an Objective-C exception. It unwinds through
# GLEngine with the context's share-group lock still held, and an app that catches it aborts on
# its next GL call ("Trying to recursively lock an os_unfair_lock"). Phira did so about seven
# minutes into play.
#
# What changes: the first two instructions of GLDTextureRec::canGenerateMipmapsWithCPU() in the
# phone's dyld shared cache become "mov w0, #0; ret", so every texture takes the renderer's own GPU
# (blit) path. The cache file lies unfragmented and uncompressed in the system volume of Disk.img,
# as the maker copied it. The function is found by its instructions (it must be found exactly once).
# iOS checks each 16 KiB page of the cache against a SHA-256 in that chunk's code directory, so that
# page's slot is replaced too: the slot is found by the page's current hash, also exactly once. The
# CFW kernel already accepts a changed code directory, as for the maker's own cache patches.

$script:GLFixSource = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;

public static class VPhoneGLFix {
    // GLDTextureRec::canGenerateMipmapsWithCPU() (iOS 27, arm64e), instruction words by offset.
    //   0x00 ldr x8, [x0, #0x30]        -> mov w0, #0
    //   0x04 ldrh w9, [x8, #0xc2]       -> ret
    //   0x0c ldrh w10, [x8, #0xc4]
    //   0x38 ldrh w8, [x8, #0xd6]
    //   0x3c tst w8, #0x1800
    //   0x44 ldr x8, [x0, #0x18]
    //   0x48 ldr x9, [x8, #0x18]
    //   0x4c cmp x9, #0x100, lsl #12    (the search key)
    //   0x54 mov w0, #0
    //   0x58 ret
    //   0x5c ldr x0, [x8, #0x20]
    //   0x60 b <objc_msgSend$canGenerateMipmapLevels>
    static readonly int[] Offsets = { 0x0c, 0x38, 0x3c, 0x44, 0x48, 0x4c, 0x54, 0x58, 0x5c };
    static readonly uint[] Words = { 0x7941890a, 0x7941ad08, 0x7215051f, 0xf9400c08, 0xf9400d09, 0xf144013f, 0x52800000, 0xd65f03c0, 0xf9401100 };
    const int KeyOffset = 0x4c; const uint Key = 0xf144013f;
    static readonly uint[] Original = { 0xf9401808, 0x79418509 };
    static readonly uint[] Patched = { 0x52800000, 0xd65f03c0 };
    const int Chunk = 64 << 20; const int Page = 0x4000; const long Window = 512L << 20;

    static uint W(byte[] b, int i) { return BitConverter.ToUInt32(b, i); }

    static bool Matches(byte[] b, int s) {
        if (s < 0 || s + 0x64 > b.Length) return false;
        for (int i = 0; i < Offsets.Length; i++) if (W(b, s + Offsets[i]) != Words[i]) return false;
        if ((W(b, s + 0x60) & 0xfc000000) != 0x14000000) return false;
        uint a = W(b, s), c = W(b, s + 4);
        return (a == Original[0] && c == Original[1]) || (a == Patched[0] && c == Patched[1]);
    }

    static bool AllZero(byte[] b, int n) {
        for (int i = 0; i < n; i += 8) if (BitConverter.ToInt64(b, i) != 0) return false;
        return true;
    }

    static byte[] Read(FileStream f, long at, int n) {
        byte[] b = new byte[n]; f.Position = at; int got = 0;
        while (got < n) { int r = f.Read(b, got, n - got); if (r <= 0) break; got += r; }
        if (got != n) throw new IOException("short read at " + at);
        return b;
    }

    // Every place in [from, to) where the function starts.
    static List<long> FindFunction(FileStream f, long from, long to, Action<double> progress) {
        var hits = new List<long>(); byte[] buf = new byte[Chunk + 0x100];
        const int lead = 0x80;
        for (long pos = from; pos < to; pos += Chunk) {
            int n = (int)Math.Min(Chunk, to - pos);
            long start = Math.Max(from, pos - lead); int pre = (int)(pos - start);
            f.Position = start; int got = 0, want = pre + n + 0x40;
            if (start + want > f.Length) want = (int)(f.Length - start);
            while (got < want) { int r = f.Read(buf, got, want - got); if (r <= 0) break; got += r; }
            if (!AllZero(buf, got & ~7)) {
                for (int i = pre; i + 4 <= pre + n && i + 4 <= got; i += 4) {
                    if (buf[i] != 0x3f || W(buf, i) != Key) continue;
                    int s = i - KeyOffset;
                    if (s >= 0 && s + 0x64 <= got) { if (Matches(buf, s)) hits.Add(start + s); }
                    else if (start + s >= 0 && start + s + 0x64 <= f.Length) { if (Matches(Read(f, start + s, 0x64), 0)) hits.Add(start + s); }
                }
            }
            if (progress != null) progress((double)(pos + n - from) / (to - from));
        }
        return hits;
    }

    static List<long> FindBytes(FileStream f, long from, long to, byte[] pat) {
        var hits = new List<long>(); byte[] buf = new byte[Chunk + 64];
        for (long pos = from; pos < to; pos += Chunk) {
            int want = (int)Math.Min(Chunk + pat.Length - 1, f.Length - pos); if (want <= 0) break;
            byte[] b = Read(f, pos, want);
            int last = Math.Min(Chunk, want - pat.Length + 1);
            for (int i = 0; i < last; i++) {
                if (b[i] != pat[0]) continue;
                int k = 1; while (k < pat.Length && b[i + k] == pat[k]) k++;
                if (k == pat.Length) hits.Add(pos + i);
            }
        }
        return hits;
    }

    static byte[] Sha(byte[] b) { using (var h = SHA256.Create()) return h.ComputeHash(b); }

    static void Put(byte[] b, int at, uint[] words) {
        for (int i = 0; i < words.Length; i++) BitConverter.GetBytes(words[i]).CopyTo(b, at + 4 * i);
    }

    // Find the slot holding one of the four possible hashes of the 16 KiB page around fn, with
    // the first two instructions as `words`. Returns the page start and the slot offset.
    static bool FindSlot(FileStream f, long fn, uint[] words, out long page, out long slot) {
        page = -1; slot = -1; int found = 0;
        long lo = Math.Max(0, fn - Window), hi = Math.Min(f.Length, fn + Window);
        for (int k = 0; k < 4; k++) {
            long p = (fn & ~0xfffL) - k * 0x1000L; if (p < 0) continue;
            byte[] b = Read(f, p, Page); Put(b, (int)(fn - p), words);
            foreach (long s in FindBytes(f, lo, hi, Sha(b))) { page = p; slot = s; found++; }
        }
        return found == 1;
    }

    // Returns "patched", "already" or "absent"; throws when the phone cannot be changed safely.
    public static string Run(string disk, bool dryRun, Action<double> progress) {
        using (var f = new FileStream(disk, FileMode.Open, dryRun ? FileAccess.Read : FileAccess.ReadWrite, FileShare.None)) {
            var hits = FindFunction(f, 0, f.Length, progress);
            if (hits.Count == 0) return "absent";
            if (hits.Count > 1) throw new InvalidOperationException("the graphics code is in " + hits.Count + " places on this phone's disk; nothing was changed");
            long fn = hits[0];
            byte[] head = Read(f, fn, 8);
            bool isPatched = W(head, 0) == Patched[0] && W(head, 4) == Patched[1];
            long page, slot;
            if (isPatched) {
                if (FindSlot(f, fn, Patched, out page, out slot)) return "already";
                // The code was changed but not its page hash (an earlier run was cut off).
                if (!FindSlot(f, fn, Original, out page, out slot)) throw new InvalidOperationException("the page hash of the graphics code was not found; nothing was changed");
            } else if (!FindSlot(f, fn, Original, out page, out slot)) {
                throw new InvalidOperationException("the page hash of the graphics code was not found; nothing was changed");
            }
            byte[] pg = Read(f, page, Page); Put(pg, (int)(fn - page), Patched);
            byte[] hash = Sha(pg);
            if (dryRun) return isPatched ? "already" : "patched";
            byte[] code = new byte[8]; Put(code, 0, Patched);
            f.Position = fn; f.Write(code, 0, 8);
            f.Position = slot; f.Write(hash, 0, hash.Length);
            f.Flush(true);
            byte[] back = Read(f, page, Page); byte[] slotBack = Read(f, slot, 32);
            if (Convert.ToBase64String(Sha(back)) != Convert.ToBase64String(hash) || Convert.ToBase64String(slotBack) != Convert.ToBase64String(hash))
                throw new IOException("the change did not read back");
            return "patched";
        }
    }
}
'@

function Initialize-VphoneGLFix {
    if (-not ('VPhoneGLFix' -as [type])) { Add-Type -TypeDefinition $script:GLFixSource -Language CSharp }
}

# True when the launcher should make the fix in $Folder before the phone starts: the phone asked
# for it (.gles-mipmap-pending, left by the maker and by Phone > Fix OpenGL ES mipmaps...), or its
# disk was never checked (a phone made before 0.5.58, at its first start with 0.5.59 or later).
# .gles-mipmap-checked records a check that ended; .gles-mipmap-failed one that could not be made.
function Test-VphoneGLMipmapsWanted([string]$Folder) {
    if (Test-Path -LiteralPath (Join-Path $Folder '.gles-mipmap-pending')) { return $true }
    if (-not (Test-Path -LiteralPath (Join-Path $Folder 'Disk.img'))) { return $false }
    foreach ($n in '.gles-mipmap-checked', '.gles-mipmap-failed') {
        if (Test-Path -LiteralPath (Join-Path $Folder $n)) { return $false }
    }
    return $true
}

# Applies the fix to $Folder's Disk.img when Test-VphoneGLMipmapsWanted says so. The phone must be
# off. $Progress gets 0..1. Answers a line for the user, or nothing when there was nothing to do.
function Repair-VphoneGLMipmaps([string]$Folder, [scriptblock]$Progress, [switch]$DryRun, [switch]$Force) {
    $pending = Join-Path $Folder '.gles-mipmap-pending'
    $checked = Join-Path $Folder '.gles-mipmap-checked'
    $failed = Join-Path $Folder '.gles-mipmap-failed'
    if (-not $Force -and -not (Test-VphoneGLMipmapsWanted $Folder)) { return }
    $disk = Join-Path $Folder 'Disk.img'
    Initialize-VphoneGLFix
    $report = $null
    if ($Progress) { $report = [Action[double]]$Progress }
    try {
        $result = [VPhoneGLFix]::Run($disk, [bool]$DryRun, $report)
    } catch {
        $why = $_.Exception.InnerException; if (-not $why) { $why = $_.Exception }
        # A disk that another program holds open (0x80070020) is tried again at the next start.
        if (-not $DryRun -and ($why.HResult -band 0xFFFF) -ne 0x20) {
            # Do not search the whole disk again at every start: keep the reason instead.
            Set-Content -LiteralPath $failed -Value $why.Message -Encoding UTF8
            Remove-Item -LiteralPath $pending -Force -ErrorAction SilentlyContinue
        }
        return "The OpenGL ES mipmap fix was not made: $($why.Message)"
    }
    if ($DryRun) { return "Dry run: $result" }
    Set-Content -LiteralPath $checked -Value ("{0} {1:yyyy-MM-dd}" -f $result, (Get-Date)) -Encoding ASCII
    Remove-Item -LiteralPath $pending, $failed -Force -ErrorAction SilentlyContinue
    switch ($result) {
        'patched' { 'OpenGL ES mipmap fix made: OpenGL ES apps now make mipmaps on the GPU' }
        'already' { 'This phone has the OpenGL ES mipmap fix already' }
        default { 'This phone does not have the graphics code the OpenGL ES mipmap fix changes; nothing was changed' }
    }
}
