import Foundation

#if os(Linux)
import ArgumentParser
import Glibc
import FirmwarePatcher
import VPhoneCoreKit

/// Keep random cache I/O off SSHFS. The original patcher and undo format are
/// unchanged; publish the final local state after all optional verbs have run.
enum VPhoneLinuxCacheStage {
    static let recoveryMarker = "KEEP-CACHE-RECOVERY"
    private static let blockSize = 1 << 20
    /// A copy of the cache's files as the OS cryptex image has them, kept in
    /// the work folder by the run that copied that image into the guest.
    static let seedLeaf = "dyld-seed"
    static let seedRelative = "System/Library/Caches/com.apple.dyld"

    /// Called while the OS cryptex image is mounted, after its tree went into
    /// the guest. Reading the cache here is local; reading it back from the
    /// guest is the slowest transfer of the whole installation.
    static func keepSeed(from image: VPhoneConfinedDirectory, work: VPhoneConfinedDirectory) {
        dropSeed(work)
        do {
            let source = try image.directory(seedRelative)
            let seed = try work.directory(seedLeaf, create: true, mode: 0o700)
            var bytes: Int64 = 0
            for name in try source.entries() where try source.isRegularFile(name) {
                try source.copyFile(from: name, to: name, in: seed)
                bytes += Int64(try seed.openRegularFile(name).size)
            }
            print("  [*] Kept the image's dyld cache on the PC: \(bytes) bytes")
        } catch {
            dropSeed(work)
            print("  [·] The image's dyld cache was not kept; it will be read from the guest: \(error)")
        }
    }

    static func dropSeed(_ work: VPhoneConfinedDirectory) {
        _ = try? work.removeItem(seedLeaf)
    }

    /// The seed's file stands for the guest's only if the size and the first
    /// block agree. The guest's file was written from the same image by this run.
    private static func seeded(
        _ name: String, like metadata: stat, guest: VPhoneConfinedDirectory, seed: VPhoneConfinedDirectory
    ) -> Bool {
        guard let local = try? seed.status(name), local.st_size == metadata.st_size,
              local.st_mode & S_IFMT == S_IFREG else { return false }
        let count = Int(min(Int64(blockSize), Int64(metadata.st_size)))
        guard count > 0 else { return true }
        guard let a = try? handle(guest, name), let b = try? handle(seed, name) else { return false }
        defer { try? a.close(); try? b.close() }
        guard let x = try? read(a, count), let y = try? read(b, count) else { return false }
        return x == y
    }

    struct RollbackFailure: Error, CustomStringConvertible {
        let description: String
    }

    private struct Block: Codable {
        let name: String
        let offset: UInt64
        let length: Int
    }

    /// False means preparation failed before any verb ran; later errors propagate.
    static func run(
        cache source: () throws -> VPhoneConfinedDirectory, work: VPhoneConfinedDirectory,
        workURL: URL, undoLeaf: String,
        operation: (String, VPhoneConfinedDirectory) throws -> Void
    ) throws -> Bool {
        let total = VPhoneCFWPhaseTimer("cache stage total")
        defer { total.finish() }
        let folder = "dyld-cache-" + UUID().uuidString
        let rootURL = workURL.appendingPathComponent(folder)
        let patchedURL = rootURL.appendingPathComponent("patched")
        var retain = false
        defer { if !retain { try? work.removeItem(folder) } }
        let timer = VPhoneCFWPhaseTimer("cache download")
        defer { timer.finish() }
        let cache: VPhoneConfinedDirectory
        let root: VPhoneConfinedDirectory
        let original: VPhoneConfinedDirectory
        let patched: VPhoneConfinedDirectory
        let names: [String]
        let logs = [DyldSharedCacheUndoLog.wordsPath(forLog: undoLeaf), undoLeaf]
        var bytes: Int64 = 0
        var taken = 0
        defer { dropSeed(work) }
        do {
            cache = try source()
            // An undo log in the guest means its cache was patched before: not the image's.
            var seed: VPhoneConfinedDirectory?
            if try logs.allSatisfy({ try cache.status($0) == nil }) {
                seed = try? work.directory(seedLeaf)
            }
            root = try work.directory(folder, create: true, mode: 0o700)
            original = try root.directory("original", create: true, mode: 0o700)
            patched = try root.directory("patched", create: true, mode: 0o700)
            let chunks = try DyldSharedCacheChunkSet(directory: URL(fileURLWithPath: cache.path))
            names = chunks.chunkURLs.map(\.lastPathComponent)
            for name in names + logs {
                guard let metadata = try cache.status(name) else { continue }
                // Copies are bounded streams; no multi-GB Data buffer or remote mmap.
                if let seed, !logs.contains(name),
                   seeded(name, like: metadata, guest: cache, seed: seed),
                   (try? seed.rename(name, to: name, in: original)) != nil {
                    taken += 1
                } else {
                    try cache.copyFile(from: name, to: name, in: original)
                }
                try original.copyFile(from: name, to: name, in: patched)
                guard try original.openRegularFile(name).size == metadata.st_size,
                      try patched.openRegularFile(name).size == metadata.st_size else {
                    throw ValidationError("Short copy while staging cache: \(name)")
                }
                bytes += Int64(metadata.st_size)
                print("  [.] Cache stage \(name): \(metadata.st_size) bytes")
            }
            // Several patchers resolve stripped local symbols from this side file.
            // It is only read, so one local copy is enough and it is not written back.
            let symbols = chunks.localSymbolsURL.lastPathComponent
            if let metadata = try cache.status(symbols) {
                if let seed, seeded(symbols, like: metadata, guest: cache, seed: seed),
                   (try? seed.rename(symbols, to: symbols, in: patched)) != nil {
                    taken += 1
                } else {
                    try cache.copyFile(from: symbols, to: symbols, in: patched)
                }
                guard try patched.openRegularFile(symbols).size == metadata.st_size else {
                    throw ValidationError("Short copy while staging cache: \(symbols)")
                }
                print("  [.] Cache stage \(symbols): \(metadata.st_size) bytes, read only")
            }
        } catch {
            // No verb or guest write has run. Only preparation may fall back.
            print("  [!] Cache staging unavailable; using mounted cache: \(error)")
            return false
        }
        print("  [*] Local cache: \(names.count) chunks, \(bytes) bytes; two local copies; \(taken) files taken from the image on the PC, not read from the guest")
        timer.next("cache local patch")
        try operation(patchedURL.path, patched)

        timer.next("cache diff")
        var blocks: [Block] = []
        for name in names {
            let before = try original.openRegularFile(name)
            let after = try patched.openRegularFile(name)
            guard before.size == after.size else {
                throw ValidationError("Dyld cache patch changed the size of \(name)")
            }
            let input = try handle(original, name)
            let output = try handle(patched, name)
            defer { try? input.close(); try? output.close() }
            var offset: UInt64 = 0
            while offset < UInt64(before.size) {
                let count = Int(min(UInt64(blockSize), UInt64(before.size) - offset))
                if try read(input, count) != read(output, count) {
                    blocks.append(Block(name: name, offset: offset, length: count))
                }
                offset += UInt64(count)
            }
        }
        // Persist recovery copies and a block manifest before the first guest write.
        for name in names + logs where try original.exists(name) {
            let file = try handle(original, name)
            try file.synchronize()
            try file.close()
        }
        try root.writeFile("blocks.json", contents: JSONEncoder().encode(blocks), mode: 0o600)
        try root.writeFile("cache-path.txt", contents: Data((try cache.path + "\n").utf8), mode: 0o600)
        try work.writeFile(recoveryMarker, contents: Data((rootURL.path + "\n").utf8), mode: 0o600)
        retain = true
        timer.next("cache upload and verify")
        var touched: [Block] = []
        var touchedLogs: [String] = []
        do {
            // With many changed blocks, the changed files and the undo log go over the virtual disk
            // whole, if there is one; they are compared there too. If that fails part way, every
            // block and the log are written the ordinary way.
            var transferred = false
            if blocks.reduce(0, { $0 + $1.length }) >= VPhoneLinuxTransferDisk.minimum {
                do {
                    if let disk = try VPhoneLinuxTransferDisk(cache: cache.path, workURL: workURL) {
                        let changed = Set(blocks.map(\.name))
                        let files = try names.filter(changed.contains).map { ($0, try cache.status($0)) }
                            + logs.filter { try patched.exists($0) }.map { ($0, try patched.status($0)) }
                        touched = blocks
                        touchedLogs = logs
                        try disk.send(files.compactMap { name, metadata in
                            metadata.map { .init(
                                name: name, mode: $0.st_mode & 0o7777, uid: $0.st_uid, gid: $0.st_gid,
                                modified: $0.st_mtim.tv_sec) }
                        }, from: patched)
                        transferred = true
                        print("  [*] \(files.count) changed cache files went over the virtual disk, read-back verified")
                    }
                } catch {
                    print("  [!] The virtual disk did not take the changed cache files; they go over USB: \(error)")
                }
            }
            // Keep chunk inodes, permissions and extended attributes intact.
            // Record even the currently attempted block: a write can fail midway.
            for name in transferred ? [] : names {
                let changes = blocks.filter { $0.name == name }
                guard !changes.isEmpty else { continue }
                let guest = try handle(cache, name, updating: true)
                let local = try handle(patched, name)
                defer { try? guest.close(); try? local.close() }
                for block in changes {
                    touched.append(block)
                    try transfer(block, from: local, to: guest)
                }
                try guest.synchronize()
                for block in changes { try verify(block, local: local, guest: guest) }
            }
            timer.next("cache undo log")
            // Preserve the upstream words-before-JSON publication order.
            for name in logs where try !transferred || !patched.exists(name) {
                touchedLogs.append(name)
                try publish(name, from: patched, to: cache, sourceURL: patchedURL)
            }
            print("  [+] Dyld cache copy-back: \(blocks.count) changed blocks, \(blocks.reduce(0) { $0 + $1.length }) bytes, read-back verified")
        } catch {
            let failure = error
            timer.next("cache rollback")
            var errors: [String] = []
            // Attempt every restore, including after a preceding restore failed.
            for name in names {
                let changes = touched.filter { $0.name == name }
                guard !changes.isEmpty else { continue }
                do {
                    let guest = try handle(cache, name, updating: true)
                    let local = try handle(original, name)
                    defer { try? guest.close(); try? local.close() }
                    for block in changes {
                        do { try transfer(block, from: local, to: guest) }
                        catch { errors.append("\(name) at \(block.offset): \(error)") }
                    }
                    do { try guest.synchronize() }
                    catch { errors.append("\(name) sync: \(error)") }
                    for block in changes {
                        do { try verify(block, local: local, guest: guest) }
                        catch { errors.append("\(name) verify at \(block.offset): \(error)") }
                    }
                } catch { errors.append("\(name): \(error)") }
            }
            for name in touchedLogs {
                do {
                    try publish(name, from: original, to: cache,
                                sourceURL: rootURL.appendingPathComponent("original"))
                } catch { errors.append("\(name): \(error)") }
            }
            guard errors.isEmpty else {
                throw RollbackFailure(description: "Dyld cache copy-back failed: \(failure); rollback failed: \(errors.joined(separator: "; ")). Recovery copies and blocks.json retained at \(rootURL.path). Stop and recover before booting or retrying.")
            }
            try? work.removeItem(recoveryMarker)
            retain = (try? work.exists(recoveryMarker)) != false
            throw failure
        }
        try? work.removeItem(recoveryMarker)
        retain = (try? work.exists(recoveryMarker)) != false
        return true
    }

    private static func handle(_ directory: VPhoneConfinedDirectory, _ name: String, updating: Bool = false) throws -> FileHandle {
        let fd = openat(directory.descriptor, name,
                        (updating ? O_RDWR : O_RDONLY) | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw VPhoneConfinedDirectoryError.system(name, errno) }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
              metadata.st_nlink == 1, metadata.st_dev == directory.device else {
            close(fd)
            throw ValidationError("Dyld cache staging requires a plain single-link file: \(name)")
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private static func read(_ file: FileHandle, _ count: Int) throws -> Data {
        var data = Data()
        while data.count < count {
            let part = try file.read(upToCount: count - data.count) ?? Data()
            guard !part.isEmpty else { throw ValidationError("Short read during Dyld cache staging") }
            data.append(part)
        }
        return data
    }

    private static func transfer(_ block: Block, from local: FileHandle, to guest: FileHandle) throws {
        try local.seek(toOffset: block.offset)
        let data = try read(local, block.length)
        try guest.seek(toOffset: block.offset)
        try guest.write(contentsOf: data)
    }

    private static func verify(_ block: Block, local: FileHandle, guest: FileHandle) throws {
        try local.seek(toOffset: block.offset)
        try guest.seek(toOffset: block.offset)
        guard try read(local, block.length) == read(guest, block.length) else {
            throw ValidationError("Dyld cache read-back mismatch: \(block.name) at \(block.offset)")
        }
    }

    private static func publish(_ name: String, from local: VPhoneConfinedDirectory,
                                to guest: VPhoneConfinedDirectory, sourceURL: URL) throws {
        guard let metadata = try local.status(name) else {
            try guest.removeItem(name)
            guard try !guest.exists(name) else { throw ValidationError("Dyld undo removal failed: \(name)") }
            return
        }
        try guest.replaceFile(name, fromFileAt: sourceURL.appendingPathComponent(name),
                              mode: metadata.st_mode & 0o7777,
                              owner: (metadata.st_uid, metadata.st_gid))
        let input = try handle(local, name)
        let output = try handle(guest, name)
        defer { try? input.close(); try? output.close() }
        guard try guest.openRegularFile(name).size == metadata.st_size else {
            throw ValidationError("Dyld undo size mismatch: \(name)")
        }
        var remaining = Int64(metadata.st_size)
        while remaining > 0 {
            let count = Int(min(Int64(blockSize), remaining))
            guard try read(input, count) == read(output, count) else {
                throw ValidationError("Dyld undo read-back mismatch: \(name)")
            }
            remaining -= Int64(count)
        }
    }
}
#endif

/// Monotonic phase timings, including the unfinished phase on a thrown error.
final class VPhoneCFWPhaseTimer {
    private var label: String?
    private var start = ProcessInfo.processInfo.systemUptime

    init(_ label: String) { self.label = label }

    func next(_ label: String) {
        finish()
        self.label = label
        start = ProcessInfo.processInfo.systemUptime
    }

    func finish() {
        guard let label else { return }
        print(String(format: "[time] %@ %.1f s", label, ProcessInfo.processInfo.systemUptime - start))
        self.label = nil
    }
}
