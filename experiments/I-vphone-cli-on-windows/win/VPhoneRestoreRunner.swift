// vphone-windows: the restore engine is a program of its own, restore.exe, beside this one (or VPHONE_RESTORE_EXE).
import Foundation
import VPhoneCoreKit

public enum VPhoneRestoreRunner {
    public static func run(_ options: VPhoneRestoreOptions, onEvent: @escaping VPhoneRestoreEventHandler = { _ in }) throws {
        let program = ProcessInfo.processInfo.environment["VPHONE_RESTORE_EXE"].map { URL(fileURLWithPath: $0) }
            ?? VPhoneResources.runningExecutable().deletingLastPathComponent().appendingPathComponent("restore.exe")
        guard !options.shshOnly, options.ticketPath == nil else {
            throw VPhoneRestoreBackendError.restoreFailed(code: -1, reason: "not supported on Windows")
        }
        var arguments = [options.restoreDirectory.path, (options.cacheDirectory ?? options.restoreDirectory).path, String(options.ecid, radix: 16)]
        if options.noRestore { arguments.append("no-restore") }
        let code = try VPhoneProcessRunner.runStreaming(program, arguments)
        guard code == 0 else { throw VPhoneRestoreBackendError.restoreFailed(code: code, reason: "see the log above") }
    }
}
