# pre: before names are changed. edits: plain text, after. subs: regular expressions, after.
pre = {
 'VPhoneFirmwareCommand.swift': [('geteuid() == 0', 'false'), ('var workParent = "/var/tmp"', 'var workParent = windowsTemporaryFolder'), ('            VPhoneFirmwareOTAStageCommand.self,\n', '')],
 'VPhoneFirmwareSourceSelection.swift': [('FileHandle.standardInput.fileDescriptor', '0'), ('FileHandle.standardError.fileDescriptor', '2')],
 'VPhoneProgressBar.swift': [('FileHandle.standardError.fileDescriptor', '2')], 'VPhoneVirtualMachineSelection.swift': [('FileHandle.standardInput.fileDescriptor', '0')],
 'main.swift': [('signal(SIGPIPE, SIG_IGN)\n', '')],
 'VPhoneLinuxCacheStage.swift': [('$0.st_mtim.tv_sec', 'Int($0.st_mtimespec.tv_sec)')],
 'VPhoneCustomFirmwareInstaller.swift': [('static let defaultWorkParent = "/var/tmp"', 'static let defaultWorkParent = windowsTemporaryFolder'), ('links: nlink_t', 'links: UInt32')],
 'VPhoneCustomFirmwareInstallerLinux.swift': [('''    if let user = env["SUDO_USER"], let pw = getpwnam(user), let home = pw.pointee.pw_dir {
        candidates.append(String(cString: home) + "/.cargo/bin/rcodesign")
    }
''', '')],
 'VPhoneConfinedDirectory.swift': [('guard absolutePath.hasPrefix("/"), !absolutePath', 'let drive = absolutePath.dropFirst().hasPrefix(":")\n        guard drive || absolutePath.hasPrefix("/"), !absolutePath'), ('VPhoneConfinedDirectory(root: "/")\n        for component in absolutePath.split', 'VPhoneConfinedDirectory(root: drive ? absolutePath.prefix(2) + "/" : "/")\n        for component in absolutePath.dropFirst(drive ? 2 : 0).split'), ('try open(name, in:', 'try openEntry(name, in:'), ('private func open(_ name: String, in', 'private func openEntry(_ name: String, in'), ('        try write(file)\n', '        try body(file)\n'), ('        write: (Int32) throws -> Void,\n', '        write body: (Int32) throws -> Void,\n')],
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
 'VPhoneFirmwarePreparer.swift': [(r'(private static func makeUserWritable\(_ directory: URL\) throws \{\n)', r'\1        if true { return }   // Windows: files are writable\n')],
 'VPhoneIPSWCache.swift': [(r'let scheme = url\.scheme\?\.lowercased\(\) else', r'let scheme = url.scheme?.lowercased(), scheme.count > 1 else')],
 'VPhoneFirmwareOTACommand.swift': [(r'var stageArguments = [\s\S]*?try stage\.run\(\)', 'throw ValidationError("fw ota is not supported on Windows")')],
 'ARM64Disassembler.swift': [(r'\b(AARCH64_\w+|raw\.[\w.]+|CS_AC_WRITE)\.rawValue', r'UInt32(bitPattern: \1.rawValue)')],
 'VPhoneNetworking.swift': [(r'var buffer = \[CChar\]\(repeating: 0, count: 256\)\n.*\n.*\n.*return name.isEmpty \? nil : name', 'return nil'),
   (r'var list: UnsafeMutablePointer<ifaddrs>\?[\s\S]*?\n        return nil\n    \}', 'return nil\n    }')],
}
