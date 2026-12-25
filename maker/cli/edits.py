# pre: before names are changed. edits: plain text, after. subs: regular expressions, after.
pre = {
 # One part of a cache file at a time, 200,000 times over: the file stays open between them.
 'DyldSharedCacheChunkSet.swift': [("""        let handle = try FileHandle(forUpdating: chunkURL)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(range.lowerBound))
        try handle.write(contentsOf: data)
""", """        let done = [UInt8](data).withUnsafeBytes { wp_part(chunkURL.path, UInt64(range.lowerBound), UnsafeMutableRawPointer(mutating: $0.baseAddress!), data.count, 1) }
        guard done == Int64(data.count) else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: chunkURL.path]) }
"""), ("""        return try autoreleasepool {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: offset)
            return try handle.read(upToCount: length) ?? Data()
        }
""", """        var data = Data(count: length)
        let done = data.withUnsafeMutableBytes { wp_part(url.path, offset, $0.baseAddress!, length, 0) }
        guard done >= 0 else { throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: url.path]) }
        return done == Int64(length) ? data : data.prefix(Int(done))
""")],
 # The one file it changes in the restore ramdisk (iPhone Duo's iOS 27.1): taken out and put back, where it would mount the image.
 'RestoreRamDiskSealPatcher.swift': [('    private static func attach(image: URL, at mount: URL) throws -> (device: String, mount: URL) {\n', '''    private static func apfsFile(_ what: String, _ image: String, _ mount: String) throws {
        let env = ProcessInfo.processInfo.environment
        guard let python = env["VPHONE_PYTHON"], let script = env["VPHONE_APFS_FILE"] else { throw PatcherError.invalidFormat("VPHONE_PYTHON and VPHONE_APFS_FILE are not set") }
        _ = try run(python, ["-B", script, what, image, "/" + sealVolumePath, mount + "/" + sealVolumePath])
    }

    private static func attach(image: URL, at mount: URL) throws -> (device: String, mount: URL) {
        if true { try apfsFile("get", image.path, mount.path); return (image.path + "|" + mount.path, mount) }
'''), ('    private static func detach(_ device: String) throws {\n', '''    private static func detach(_ device: String) throws {
        let part = device.split(separator: "|").map(String.init)
        if true { return try apfsFile("put", part[0], part[1]) }
''')],
 'VPhoneSigner.swift': [('    public init(\n        identifier: String? = nil,', '''    /// The Info.plist and CodeResources of the bundle whose executable this is.
    public var bundleInformation: Data?
    public var bundleResources: Data?

    public init(
        identifier: String? = nil,'''), ('signature.infoPlist = slice.infoPlist', 'signature.infoPlist = options.bundleInformation ?? slice.infoPlist\n        signature.resources = options.bundleResources')],
 'VPhoneCodeSignature.swift': [('    var infoPlist: Data?\n', '    var infoPlist: Data?\n    /// The bundle\'s CodeResources, hashed into slot 3.\n    var resources: Data?\n'), ('entitlements == nil ? 2 : 7', 'entitlements == nil ? (resources == nil ? 2 : 3) : 7'),
   ('let hashed = slot == 1 ? infoPlist : blobs', 'let hashed = slot == 1 ? infoPlist : slot == 3 ? resources : blobs')],
 'VPhoneLinuxTransferDisk.swift': [('FileHandle(fileDescriptor: descriptor', 'PosixHandle(fileDescriptor: descriptor'), ('-> FileHandle {', '-> PosixHandle {'), ('private let image: FileHandle', 'private let image: PosixHandle'), ('from file: FileHandle', 'from file: PosixHandle'), ('_ file: FileHandle', '_ file: PosixHandle'),
   ('URL(fileURLWithPath: "/usr/bin/timeout")', 'URL(fileURLWithPath: ProcessInfo.processInfo.environment["VPHONE_SSH"] ?? "ssh.exe")'),
   ('["900", "\\(vphoneLinuxRoot())/tools/ssh-ramdisk.sh", "/bin/sh -s"]', '(ProcessInfo.processInfo.environment["VPHONE_SSH_ARGS"] ?? "").split(separator: " ").map(String.init) + ["/bin/sh -s"]')],
 'VPhoneFirmwareCommand.swift': [('geteuid() == 0', 'false'), ('var workParent = "/var/tmp"', 'var workParent = windowsTemporaryFolder'), ('            VPhoneFirmwareOTAStageCommand.self,\n', '')],
 'VPhoneFirmwareSourceSelection.swift': [('FileHandle.standardInput.fileDescriptor', '0'), ('FileHandle.standardError.fileDescriptor', '2')],
 'VPhoneProgressBar.swift': [('FileHandle.standardError.fileDescriptor', '2')], 'VPhoneVirtualMachineSelection.swift': [('FileHandle.standardInput.fileDescriptor', '0')],
 'main.swift': [('signal(SIGPIPE, SIG_IGN)\n', '')],
 'VPhoneLinuxCacheStage.swift': [('FileHandle', 'PosixHandle'),
   ('let chunks = try DyldSharedCacheChunkSet(directory: URL(fileURLWithPath: cache.path))\n            names = chunks.chunkURLs.map(\\.lastPathComponent)', '''// The chunks are read from the copy on the PC: the guest's folder is not one Foundation can open.
            guard seed != nil else { throw ValidationError("no copy of the image's dyld cache on this PC") }
            let symbols: String
            (names, symbols) = try { () -> ([String], String) in
                let chunks = try DyldSharedCacheChunkSet(directory: workURL.appendingPathComponent(seedLeaf))
                return (chunks.chunkURLs.map(\\.lastPathComponent), chunks.localSymbolsURL.lastPathComponent)
            }()'''),
   ('            let symbols = chunks.localSymbolsURL.lastPathComponent\n', ''), ('$0.st_mtim.tv_sec', 'Int($0.st_mtimespec.tv_sec)')],
 'VPhoneCustomFirmwareInstaller.swift': [('setvbuf(stdout, nil, _IOLBF, 0)', 'setvbuf(stdout, nil, _IONBF, 0)'), ('guard privateDirectory || stickySharedDirectory else', 'guard true || privateDirectory || stickySharedDirectory else'),
   ('guard let mounts = fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) else', 'guard let mounts = Optional([URL]()) else'),
   ('''        _ = try tool(rcodesignPath(), [
            "sign", "--shallow", "--timestamp-url", "none",
            try system.directory(bundle).path,
        ])
''', rd(H + '/seal.swift.txt')), ('import VPhoneSign\n', 'import VPhoneSign\nimport VLCryptoKit\n'), ('static let defaultWorkParent = "/var/tmp"', 'static let defaultWorkParent = windowsTemporaryFolder'), ('links: nlink_t', 'links: UInt32')],
 'VPhoneCustomFirmwareInstallerLinux.swift': [('_ = try? tool("/usr/bin/fusermount3", ["-u", path], quiet: true)', '_ = wp_unmount(path)'),
   ('        // Launch through a shell, backgrounded, like the manual command that\n', '''        print("[*] sftp \\(guestPath) -> \\(hostPath.path)")
        guard wp_mount(hostPath.path, guestPath) == 0 else {
            throw ValidationError("The phone's \\(guestPath) cannot be reached over SFTP: \\(String(cString: strerror(errno)))")
        }
        if true { return }
'''), ('''    if let user = env["SUDO_USER"], let pw = getpwnam(user), let home = pw.pointee.pw_dir {
        candidates.append(String(cString: home) + "/.cargo/bin/rcodesign")
    }
''', '')],
 'VPhoneConfinedDirectory.swift': [('let n = readlink("/proc/self/fd/\\(descriptor)", &buffer, buffer.count - 1)\n            guard n >= 0 else', 'guard wp_fdpath(descriptor, &buffer, Int(MAXPATHLEN)) == 0 else'), ('            buffer[n] = 0\n            let bytes = buffer.prefix', '            let bytes = buffer.prefix'), ('guard absolutePath.hasPrefix("/"), !absolutePath', 'let drive = absolutePath.dropFirst().hasPrefix(":")\n        guard drive || absolutePath.hasPrefix("/"), !absolutePath'), ('VPhoneConfinedDirectory(root: "/")\n        for component in absolutePath.split', 'VPhoneConfinedDirectory(root: drive ? absolutePath.prefix(2) + "/" : "/")\n        for component in absolutePath.dropFirst(drive ? 2 : 0).split'), ('try open(name, in:', 'try openEntry(name, in:'), ('private func open(_ name: String, in', 'private func openEntry(_ name: String, in'), ('        try write(file)\n', '        try body(file)\n'), ('        write: (Int32) throws -> Void,\n', '        write body: (Int32) throws -> Void,\n')],
 'VPhoneFirmwareMatrix.swift': [('stdout.fileDescriptor', '1'), ('stderr.fileDescriptor', '2')],
 'VPhoneProcessRunner.swift': [('FileHandle.standardInput.fileDescriptor', 'Int32(0)'), ('let prevTTOU = signal(SIGTTOU, SIG_IGN)', ''), ('let prevTTIN = signal(SIGTTIN, SIG_IGN)', ''), ('signal(SIGTTOU, prevTTOU)', ''), ('signal(SIGTTIN, prevTTIN)', '')],
 'VPhoneManagedProcess.swift': [('kill(process.processIdentifier, SIGKILL)', 'process.terminate()')],
 'VPhoneInvokingUser.swift': [('getpwuid(uid), let directory = account.pointee.pw_dir', 'Optional(0), account != 0'), ('String(cString: directory)', '"/"')],
}
edits = {
 'KDKExportReferences.swift': [('w_write(', 'write(')], 'KDKLinkSymbols.swift': [('w_read(', 'read(')],
 'CustomFirmwareDaemonsLaunchd.swift': [(' as CFTypeRef', '')],
 'DyldSharedCacheArm64eX1BootstrapPatcher.swift': [('''            let locale = newlocale(LC_NUMERIC_MASK, "C", nil)
            let previous = uselocale(locale)
            defer {
                uselocale(previous)
                freelocale(locale)
            }
''', '')],
}
subs = {
 'VPhoneResources.swift': [(r'(public static func resolve\(executablePath: String\? = nil\) -> VPhoneResources \{\n)', r'''\1        if let base = ProcessInfo.processInfo.environment["VPHONE_RESOURCES"], !base.isEmpty {
            return VPhoneResources(base: URL(fileURLWithPath: base))
        }
''')],
 'VPhoneFirmwarePreparer.swift': [(r'(private static func makeUserWritable\(_ directory: URL\) throws \{\n)', r'\1        if true { return }   // Windows: files are writable\n')],
 'VPhoneIPSWCache.swift': [(r'let scheme = url\.scheme\?\.lowercased\(\) else', r'let scheme = url.scheme?.lowercased(), scheme.count > 1 else')],
 'VPhoneFirmwareOTACommand.swift': [(r'var stageArguments = [\s\S]*?try stage\.run\(\)', 'throw ValidationError("fw ota is not supported on Windows")')],
 'ARM64Disassembler.swift': [(r'\b(AARCH64_\w+|raw\.[\w.]+|CS_AC_WRITE)\.rawValue', r'UInt32(bitPattern: \1.rawValue)')],
 'VPhoneNetworking.swift': [(r'var buffer = \[CChar\]\(repeating: 0, count: 256\)\n.*\n.*\n.*return name.isEmpty \? nil : name', 'return nil'),
   (r'var list: UnsafeMutablePointer<ifaddrs>\?[\s\S]*?\n        return nil\n    \}', 'return nil\n    }')],
}
