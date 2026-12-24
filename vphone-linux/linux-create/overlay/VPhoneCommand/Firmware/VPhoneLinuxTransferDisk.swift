import Foundation

#if os(Linux)
import Glibc
import VPhoneCoreKit

/// Large files, brought into the guest over a virtual disk.
///
/// The SSH ramdisk sees one more disk (tools/cryptex-disk.sh). Its last partition holds no file
/// system: the host writes a tar archive into the image file, the guest unpacks it from the raw
/// device, then packs the same files onto the device again, and the host compares every byte. QEMU
/// and this process use the image through the same page cache. An iPhone Duo's dyld cache has 4 GB
/// of changed blocks, 22 minutes over sshfs and the emulated USB cable; whole files over the disk
/// take about a second for 500 MB. One tar each way, because starting any program takes the
/// ramdisk over half a second.
struct VPhoneLinuxTransferDisk {
    struct File {
        let name: String
        let mode: mode_t
        let uid: uid_t
        let gid: gid_t
        let modified: Int
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// Fewer changed bytes than this are as well sent the ordinary way.
    static let minimum = 64 << 20
    private static let unit = 1 << 20
    private static let block = 512

    private let image: FileHandle
    private let offset: UInt64
    private let size: UInt64
    private let device: String
    private let directory: String
    private let scratch: URL

    /// From VPHONE_TRANSFER_DISK, "<image>|<offset>|<size>|<guest raw device>"; nil without it.
    /// `cache` is a folder of the guest's System volume as sshfs mounted it at `<work>/system`.
    init?(cache: String, workURL: URL) throws {
        let environment = ProcessInfo.processInfo.environment
        guard let text = environment["VPHONE_TRANSFER_DISK"], !text.isEmpty else { return nil }
        let fields = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 4, let offset = UInt64(fields[1]), let size = UInt64(fields[2]),
              offset % UInt64(Self.unit) == 0, size >= UInt64(Self.unit), size % UInt64(Self.unit) == 0,
              fields[3].range(of: "^/dev/rdisk[0-9]+s[0-9]+$", options: .regularExpression) != nil
        else { throw Failure("VPHONE_TRANSFER_DISK is not as expected") }
        let mount = workURL.resolvingSymlinksInPath().path + "/system/"
        guard cache.hasPrefix(mount) else { throw Failure("\(cache) is not on the guest's System volume") }
        let directory = (environment["VPHONE_GUEST_SYSTEM"] ?? "/mnt1") + "/" + cache.dropFirst(mount.count)
        guard Self.plain(directory, extra: "/") else { throw Failure("unexpected guest path \(directory)") }
        let descriptor = open(fields[0], O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw Failure("cannot open \(fields[0]) (errno \(errno))") }
        image = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard try image.seekToEnd() >= offset + size else { throw Failure("\(fields[0]) is too short") }
        self.offset = offset
        self.size = size
        device = fields[3]
        self.directory = directory
        scratch = workURL.appendingPathComponent("transfer.sh")
    }

    private static func plain(_ text: String, extra: String = "") -> Bool {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-" + extra)
        return !text.isEmpty && !text.hasPrefix("-") && text.allSatisfy(allowed.contains)
            && !text.split(separator: "/").contains("..")
    }

    /// Replace the guest's files of these names with those in `local`, and compare.
    /// Throws with some files replaced and others not; the caller then writes them another way.
    func send(_ files: [File], from local: VPhoneConfinedDirectory) throws {
        guard !files.isEmpty else { return }
        var used = UInt64(2 * Self.block)
        for file in files {
            guard Self.plain(file.name), file.name.utf8.count < 100 else { throw Failure("unexpected name \(file.name)") }
            used += UInt64(Self.block) + Self.padded(UInt64(try local.openRegularFile(file.name).size))
        }
        // tar writes whole records of 1 MiB, with some headers of its own.
        guard used + UInt64(4 * Self.unit) <= size else { throw Failure("the files do not fit on the disk") }

        try image.seek(toOffset: offset)
        for file in files {
            let source = try openLocal(file.name, in: local)
            let count = try source.seekToEnd()
            try source.seek(toOffset: 0)
            try image.write(contentsOf: Self.header(file, size: count))
            try Self.copy(count, from: source) { try image.write(contentsOf: $0) }
            try image.write(contentsOf: Data(count: Int(Self.padded(count) - count)))
        }
        try image.write(contentsOf: Data(count: 2 * Self.unit))
        try guest("tar -b 2048 -xpf \(device)")

        // Nothing of the host's archive stays: what is compared below, the guest has written.
        try image.seek(toOffset: offset)
        var blank = used + UInt64(2 * Self.unit)
        while blank > 0 {
            let count = Int(min(blank, UInt64(Self.unit)))
            try image.write(contentsOf: Data(count: count))
            blank -= UInt64(count)
        }
        try guest("sync && tar -b 2048 -cf \(device) \(files.map(\.name).joined(separator: " "))")
        try compare(files, with: local)
    }

    private func compare(_ files: [File], with local: VPhoneConfinedDirectory) throws {
        var missing = Dictionary(uniqueKeysWithValues: files.map { ($0.name, $0) })
        var position = offset
        while !missing.isEmpty {
            guard position + UInt64(Self.block) <= offset + size else { throw Failure("the guest's archive has no end") }
            try image.seek(toOffset: position)
            let header = try Self.read(image, Self.block)
            guard header.contains(where: { $0 != 0 }), Self.checksum(header) == Self.octal(header, 148, 8),
                  let count = Self.octal(header, 124, 12)
            else { throw Failure("\(missing.count) files are not in the guest's archive") }
            let name = String(decoding: header.prefix(100).prefix { $0 != 0 }, as: UTF8.self)
            let kind = header[header.startIndex + 156]
            if kind == 0 || kind == UInt8(ascii: "0"), let file = missing.removeValue(forKey: name) {
                let source = try openLocal(name, in: local)
                guard try source.seekToEnd() == count, Self.octal(header, 100, 8).map({ $0 & 0o7777 }) == UInt64(file.mode),
                      Self.octal(header, 108, 8) == UInt64(file.uid), Self.octal(header, 116, 8) == UInt64(file.gid)
                else { throw Failure("\(name) has another size, mode or owner in the guest") }
                try source.seek(toOffset: 0)
                try Self.copy(count, from: source) { data in
                    guard try Self.read(image, data.count) == data else { throw Failure("\(name) differs in the guest") }
                }
            }
            position += UInt64(Self.block) + Self.padded(count)
        }
    }

    // MARK: - tar

    private static func padded(_ count: UInt64) -> UInt64 {
        (count + UInt64(block) - 1) / UInt64(block) * UInt64(block)
    }

    private static func header(_ file: File, size: UInt64) -> Data {
        var data = Data(count: block)
        func put(_ text: String, _ at: Int) {
            data.replaceSubrange(at ..< at + text.utf8.count, with: Data(text.utf8))
        }
        func number(_ value: UInt64, _ at: Int, _ width: Int) {
            let digits = String(value, radix: 8)
            put(String(repeating: "0", count: max(0, width - 1 - digits.count)) + digits, at)
        }
        put(file.name, 0)
        number(UInt64(file.mode), 100, 8)
        number(UInt64(file.uid), 108, 8)
        number(UInt64(file.gid), 116, 8)
        number(size, 124, 12)
        number(UInt64(max(0, file.modified)), 136, 12)
        put("0", 156)
        put("ustar", 257)
        put("00", 263)
        number(checksum(data), 148, 7)
        data[155] = UInt8(ascii: " ")
        return data
    }

    private static func checksum(_ header: Data) -> UInt64 {
        header.enumerated().reduce(0) { $0 + UInt64((148 ..< 156).contains($1.offset) ? 32 : $1.element) }
    }

    private static func octal(_ header: Data, _ at: Int, _ width: Int) -> UInt64? {
        let field = header.dropFirst(at).prefix(width).filter { $0 != 0 && $0 != UInt8(ascii: " ") }
        return UInt64(String(decoding: field, as: UTF8.self), radix: 8)
    }

    // MARK: - files and the guest

    private func openLocal(_ name: String, in local: VPhoneConfinedDirectory) throws -> FileHandle {
        let descriptor = openat(local.descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw Failure("cannot open \(name) (errno \(errno))") }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private static func copy(_ count: UInt64, from file: FileHandle, _ body: (Data) throws -> Void) throws {
        var left = count
        while left > 0 {
            let data = try read(file, Int(min(left, UInt64(unit))))
            try body(data)
            left -= UInt64(data.count)
        }
    }

    private static func read(_ file: FileHandle, _ count: Int) throws -> Data {
        var data = Data()
        while data.count < count {
            guard let part = try file.read(upToCount: count - data.count), !part.isEmpty else {
                throw Failure("a file ended early")
            }
            data.append(part)
        }
        return data
    }

    private func guest(_ command: String) throws {
        let script = "cd \(directory) && \(command) && echo transfer-done\n"
        try Data(script.utf8).write(to: scratch)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let input = try FileHandle(forReadingFrom: scratch)
        defer { try? input.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/timeout")
        process.arguments = ["900", "\(vphoneLinuxRoot())/tools/ssh-ramdisk.sh", "/bin/sh -s"]
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0, said.contains("transfer-done") else {
            throw Failure("the guest could not copy (exit \(process.terminationStatus))")
        }
    }
}
#endif
