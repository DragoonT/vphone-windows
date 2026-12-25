// vphone-windows: the names of Darwin's libc that vphone-cli uses, over WinPosix and the Windows C runtime.
@_exported import ucrt
@_exported import WinPosix
import Foundation

public typealias w_stat = wp_st
public typealias w_statfs = wp_fs
public typealias w_dirent = wp_dirent
public typealias w_off_t = Int64
public typealias w_mode_t = UInt32
public typealias w_uid_t = UInt32
public typealias w_gid_t = UInt32
public typealias w_dev_t = UInt64
public typealias w_ino_t = UInt64
public typealias w_pid_t = Int32
public typealias ssize_t = Int
public typealias CharP = UnsafePointer<CChar>

public let w_O_RDONLY: Int32 = 0, w_O_WRONLY: Int32 = 1, w_O_RDWR: Int32 = 2, w_O_APPEND: Int32 = 8
public let w_O_CREAT: Int32 = 0x100, w_O_TRUNC: Int32 = 0x200, w_O_EXCL: Int32 = 0x400
public let O_CLOEXEC: Int32 = 0x100_0000, O_NOFOLLOW: Int32 = 0x200_0000, O_DIRECTORY: Int32 = 0x400_0000, O_NONBLOCK: Int32 = 0x800_0000
public let AT_FDCWD: Int32 = -2, AT_SYMLINK_NOFOLLOW: Int32 = 0x20, AT_REMOVEDIR: Int32 = 0x80
public let w_S_IFMT: w_mode_t = 0o170000, w_S_IFDIR: w_mode_t = 0o040000, w_S_IFREG: w_mode_t = 0o100000, w_S_IFLNK: w_mode_t = 0o120000, w_S_IFSOCK: w_mode_t = 0o140000
public let S_ISUID: w_mode_t = 0o4000, S_ISGID: w_mode_t = 0o2000
public let S_IRWXU: w_mode_t = 0o700, S_IRUSR: w_mode_t = 0o400, S_IWUSR: w_mode_t = 0o200, S_IXUSR: w_mode_t = 0o100, S_IXGRP: w_mode_t = 0o010, S_IXOTH: w_mode_t = 0o001
public let SEEK_DATA: Int32 = 3, SEEK_HOLE: Int32 = 4
public let LOCK_SH: Int32 = 1, LOCK_EX: Int32 = 2, LOCK_NB: Int32 = 4, LOCK_UN: Int32 = 8
public let PATH_MAX: Int32 = 4096, MAXPATHLEN: Int32 = 4096
public let F_OK: Int32 = 0, R_OK: Int32 = 4, W_OK: Int32 = 2, X_OK: Int32 = 1
public let STDIN_FILENO: Int32 = 0, STDOUT_FILENO: Int32 = 1, STDERR_FILENO: Int32 = 2
public let DT_DIR: UInt8 = 4, DT_REG: UInt8 = 8, DT_LNK: UInt8 = 10

// `w_stat(path, &buffer)` is written vl_stat() when the sources are copied: a type and a function cannot share a name here.
public func vl_stat(_ p: CharP, _ s: UnsafeMutablePointer<wp_st>) -> Int32 { wp_fstatat(AT_FDCWD, p, s, 0) }
public func vl_statfs(_ p: CharP, _ s: UnsafeMutablePointer<wp_fs>) -> Int32 { wp_statfs(p, s) }
public func w_lstat(_ p: CharP, _ s: UnsafeMutablePointer<wp_st>) -> Int32 { wp_fstatat(AT_FDCWD, p, s, AT_SYMLINK_NOFOLLOW) }
public func w_fstat(_ fd: Int32, _ s: UnsafeMutablePointer<wp_st>) -> Int32 { wp_fstat(fd, s) }
public func fstatat(_ d: Int32, _ p: CharP, _ s: UnsafeMutablePointer<wp_st>, _ f: Int32) -> Int32 { wp_fstatat(d, p, s, f) }
public func fstatfs(_ fd: Int32, _ s: UnsafeMutablePointer<wp_fs>) -> Int32 { wp_fstatfs(fd, s) }
public func w_open(_ p: CharP, _ f: Int32, _ m: w_mode_t = 0) -> Int32 { wp_openat(AT_FDCWD, p, f, m) }
public func w_openat(_ d: Int32, _ p: CharP, _ f: Int32, _ m: w_mode_t = 0) -> Int32 { wp_openat(d, p, f, m) }
@discardableResult public func w_close(_ fd: Int32) -> Int32 { wp_close(fd) }
public func w_dup(_ fd: Int32) -> Int32 { wp_dup(fd) }
@discardableResult public func w_read(_ fd: Int32, _ b: UnsafeMutableRawPointer?, _ n: Int) -> Int { Int(wp_read(fd, b, n)) }
@discardableResult public func w_write(_ fd: Int32, _ b: UnsafeRawPointer?, _ n: Int) -> Int { Int(wp_write(fd, b, n)) }
public func pread(_ fd: Int32, _ b: UnsafeMutableRawPointer?, _ n: Int, _ o: w_off_t) -> Int { Int(wp_pread(fd, b, n, o)) }
public func pwrite(_ fd: Int32, _ b: UnsafeRawPointer?, _ n: Int, _ o: w_off_t) -> Int { Int(wp_pwrite(fd, b, n, o)) }
@discardableResult public func w_lseek(_ fd: Int32, _ o: w_off_t, _ w: Int32) -> w_off_t { wp_lseek(fd, o, w) }
@discardableResult public func fsync(_ fd: Int32) -> Int32 { wp_fsync(fd) }
@discardableResult public func ftruncate(_ fd: Int32, _ n: w_off_t) -> Int32 { wp_ftruncate(fd, n) }
@discardableResult public func w_mkdir(_ p: CharP, _ m: w_mode_t) -> Int32 { wp_mkdirat(AT_FDCWD, p, m) }
@discardableResult public func mkdirat(_ d: Int32, _ p: CharP, _ m: w_mode_t) -> Int32 { wp_mkdirat(d, p, m) }
@discardableResult public func w_unlink(_ p: CharP) -> Int32 { wp_unlinkat(AT_FDCWD, p, 0) }
@discardableResult public func w_rmdir(_ p: CharP) -> Int32 { wp_unlinkat(AT_FDCWD, p, AT_REMOVEDIR) }
@discardableResult public func unlinkat(_ d: Int32, _ p: CharP, _ f: Int32) -> Int32 { wp_unlinkat(d, p, f) }
@discardableResult public func w_rename(_ a: CharP, _ b: CharP) -> Int32 { wp_renameat(AT_FDCWD, a, AT_FDCWD, b, 0) }
@discardableResult public func renameat(_ x: Int32, _ a: CharP, _ y: Int32, _ b: CharP) -> Int32 { wp_renameat(x, a, y, b, 0) }
@discardableResult public func w_link(_ a: CharP, _ b: CharP) -> Int32 { wp_linkat(AT_FDCWD, a, AT_FDCWD, b) }
@discardableResult public func linkat(_ x: Int32, _ a: CharP, _ y: Int32, _ b: CharP, _ f: Int32) -> Int32 { wp_linkat(x, a, y, b) }
@discardableResult public func symlink(_ a: CharP, _ b: CharP) -> Int32 { wp_symlinkat(a, AT_FDCWD, b) }
@discardableResult public func symlinkat(_ a: CharP, _ d: Int32, _ b: CharP) -> Int32 { wp_symlinkat(a, d, b) }
public func readlink(_ p: CharP, _ b: UnsafeMutablePointer<CChar>, _ n: Int) -> Int { Int(wp_readlinkat(AT_FDCWD, p, b, n)) }
public func readlinkat(_ d: Int32, _ p: CharP, _ b: UnsafeMutablePointer<CChar>, _ n: Int) -> Int { Int(wp_readlinkat(d, p, b, n)) }
@discardableResult public func w_chmod(_ p: CharP, _ m: w_mode_t) -> Int32 { wp_fchmodat(AT_FDCWD, p, m) }
@discardableResult public func fchmod(_ fd: Int32, _ m: w_mode_t) -> Int32 { wp_fchmod(fd, m) }
@discardableResult public func fchmodat(_ d: Int32, _ p: CharP, _ m: w_mode_t, _ f: Int32) -> Int32 { wp_fchmodat(d, p, m) }
@discardableResult public func chown(_ p: CharP, _ u: w_uid_t, _ g: w_gid_t) -> Int32 { wp_fchownat(AT_FDCWD, p, u, g) }
@discardableResult public func lchown(_ p: CharP, _ u: w_uid_t, _ g: w_gid_t) -> Int32 { wp_fchownat(AT_FDCWD, p, u, g) }
@discardableResult public func fchown(_ fd: Int32, _ u: w_uid_t, _ g: w_gid_t) -> Int32 { wp_fchown(fd, u, g) }
@discardableResult public func fchownat(_ d: Int32, _ p: CharP, _ u: w_uid_t, _ g: w_gid_t, _ f: Int32) -> Int32 { wp_fchownat(d, p, u, g) }
public func opendir(_ p: CharP) -> OpaquePointer? { wp_opendir(p) }
public func fdopendir(_ fd: Int32) -> OpaquePointer? { wp_fdopendir(fd) }
public func readdir(_ d: OpaquePointer) -> UnsafeMutablePointer<wp_dirent>? { wp_readdir(d) }
@discardableResult public func closedir(_ d: OpaquePointer) -> Int32 { wp_closedir(d) }
public func rewinddir(_ d: OpaquePointer) { wp_rewinddir(d) }
public func w_realpath(_ p: CharP, _ o: UnsafeMutablePointer<CChar>?) -> UnsafeMutablePointer<CChar>? { wp_realpath(p, o) }
public func mkdtemp(_ t: UnsafeMutablePointer<CChar>) -> UnsafeMutablePointer<CChar>? { wp_mkdtemp(t) }
public func mkstemp(_ t: UnsafeMutablePointer<CChar>) -> Int32 { wp_mkstemp(t) }
@discardableResult public func flock(_ fd: Int32, _ o: Int32) -> Int32 { wp_flock(fd, o) }
public func w_access(_ p: CharP, _ m: Int32) -> Int32 { wp_access(p, m) }
public func w_isatty(_ fd: Int32) -> Int32 { _isatty(fd) }
public func w_getpid() -> w_pid_t { _getpid() }
@discardableResult public func usleep(_ us: UInt32) -> Int32 { Thread.sleep(forTimeInterval: Double(us) / 1e6); return 0 }
// Everything belongs to one user here; files in the phone get root, as when the Linux tool runs under sudo.
public func geteuid() -> w_uid_t { 0 }
public func getuid() -> w_uid_t { 0 }
public func getegid() -> w_gid_t { 0 }
public func getgid() -> w_gid_t { 0 }

public let CLONE_NOFOLLOW: Int32 = 1, CLONE_NOOWNERCOPY: Int32 = 2, RENAME_EXCL: Int32 = 4, RENAME_SWAP: Int32 = 2
public func clonefile(_ a: CharP, _ b: CharP, _ f: UInt32) -> Int32 { errno = ENOTSUP; return -1 }
public func fclonefileat(_ s: Int32, _ d: Int32, _ n: CharP, _ f: UInt32) -> Int32 { errno = ENOTSUP; return -1 }
@discardableResult public func renamex_np(_ a: CharP, _ b: CharP, _ f: UInt32) -> Int32 {
    wp_renameat(AT_FDCWD, a, AT_FDCWD, b, f & UInt32(RENAME_EXCL) != 0 ? 1 : 0)
}
@discardableResult public func renameatx_np(_ x: Int32, _ a: String, _ y: Int32, _ b: String, _ f: UInt32) -> Int32 { errno = ENOTSUP; return -1 }
public let F_GETFL: Int32 = 3, F_SETFL: Int32 = 4, F_NOCACHE: Int32 = 48, F_GETPATH: Int32 = 50, F_FULLFSYNC: Int32 = 51, F_PUNCHHOLE: Int32 = 99
public struct fpunchhole_t {
    public var fp_flags: UInt32 = 0, reserved: UInt32 = 0
    public var fp_offset: w_off_t = 0, fp_length: w_off_t = 0
    public init() {}
}
@discardableResult public func fcntl(_ fd: Int32, _ c: Int32) -> Int32 { c == F_FULLFSYNC ? wp_fsync(fd) : 0 }
@discardableResult public func fcntl(_ fd: Int32, _ c: Int32, _ v: Int32) -> Int32 { 0 }
public func fcntl(_ fd: Int32, _ c: Int32, _ b: inout [CChar]) -> Int32 { let n = b.count; return wp_fdpath(fd, &b, n) }
public func fcntl(_ fd: Int32, _ c: Int32, _ h: inout fpunchhole_t) -> Int32 { wp_punch(fd, h.fp_offset, h.fp_length) }

public typealias copyfile_flags_t = UInt32
public let COPYFILE_ACL: Int32 = 1, COPYFILE_STAT: Int32 = 2, COPYFILE_XATTR: Int32 = 4, COPYFILE_DATA: Int32 = 8
public let COPYFILE_SECURITY: Int32 = 3, COPYFILE_NOFOLLOW: Int32 = 1 << 18
public func fcopyfile(_ from: Int32, _ to: Int32, _ s: OpaquePointer?, _ f: copyfile_flags_t) -> Int32 {
    guard f & copyfile_flags_t(COPYFILE_DATA) != 0 else { return 0 }
    var b = [UInt8](repeating: 0, count: 1 << 20)
    while true {
        let r = w_read(from, &b, b.count)
        if r == 0 { return 0 }
        if r < 0 { return -1 }
        var done = 0
        while done < r {
            let w = b.withUnsafeBytes { w_write(to, $0.baseAddress! + done, r - done) }
            if w < 0 { return -1 }
            done += w
        }
    }
}
public func copyfile(_ a: CharP, _ b: CharP, _ s: OpaquePointer?, _ f: copyfile_flags_t) -> Int32 {
    var st = wp_st()
    guard w_lstat(a, &st) == 0 else { return -1 }
    if st.st_mode & w_S_IFMT == w_S_IFDIR { return w_mkdir(b, 0o755) != 0 && errno != EEXIST ? -1 : 0 }
    let i = w_open(a, w_O_RDONLY)
    guard i >= 0 else { return -1 }
    defer { w_close(i) }
    let o = w_open(b, w_O_WRONLY | w_O_CREAT | w_O_TRUNC, st.st_mode & 0o7777)
    guard o >= 0 else { return -1 }
    defer { w_close(o) }
    return fcopyfile(i, o, nil, copyfile_flags_t(COPYFILE_DATA))
}
public let XATTR_NOFOLLOW: Int32 = 1
public func listxattr(_ p: CharP, _ n: UnsafeMutablePointer<CChar>?, _ s: Int, _ o: Int32) -> Int { 0 }
public func getxattr(_ p: CharP, _ n: CharP, _ v: UnsafeMutableRawPointer?, _ s: Int, _ q: UInt32, _ o: Int32) -> Int { errno = ENOENT; return -1 }
public typealias acl_t = OpaquePointer
public let ACL_TYPE_EXTENDED: Int32 = 0x100
public func acl_get_link_np(_ p: CharP, _ t: Int32) -> acl_t? { nil }
public func acl_get_file(_ p: CharP, _ t: Int32) -> acl_t? { nil }
public func acl_to_text(_ a: acl_t, _ n: UnsafeMutablePointer<Int>?) -> UnsafeMutablePointer<CChar>? { nil }
@discardableResult public func acl_free(_ o: UnsafeMutableRawPointer?) -> Int32 { 0 }

public func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
public let PROT_READ: Int32 = 1, MAP_PRIVATE: Int32 = 2, MAP_SHARED: Int32 = 1
nonisolated(unsafe) public let MAP_FAILED = UnsafeMutableRawPointer(bitPattern: -1)
public func mmap(_ a: UnsafeMutableRawPointer?, _ n: Int, _ p: Int32, _ f: Int32, _ fd: Int32, _ o: w_off_t) -> UnsafeMutableRawPointer? {
    wp_mmap_ro(fd, n, o) ?? MAP_FAILED
}
@discardableResult public func munmap(_ p: UnsafeMutableRawPointer?, _ n: Int) -> Int32 { wp_munmap(p, n) }
public func CFBooleanGetTypeID() -> UInt { 1 }
public func CFGetTypeID(_ v: Any) -> UInt {
    if type(of: v) == Bool.self { return 1 }
    guard let n = v as? NSNumber else { return 2 }
    let t = String(cString: n.objCType)
    return t == "B" || t == "c" ? 1 : 2
}
public let DT_UNKNOWN: UInt8 = 0
// Patch sets as loadable bundles are not supported here.
public let RTLD_LAZY: Int32 = 1, RTLD_LOCAL: Int32 = 4, RTLD_NOW: Int32 = 2
public func dlopen(_ p: CharP?, _ f: Int32) -> UnsafeMutableRawPointer? { nil }
public func dlsym(_ h: UnsafeMutableRawPointer?, _ n: CharP) -> UnsafeMutableRawPointer? { nil }
public func dlerror() -> UnsafeMutablePointer<CChar>? { nil }
public func getpagesize() -> Int32 { 4096 }
public struct log2phys { public var l2p_flags: UInt32 = 0; public var l2p_contigbytes: w_off_t = 0, l2p_devoffset: w_off_t = 0; public init() {} }
public let F_LOG2PHYS_EXT: Int32 = 65
public func fcntl(_ fd: Int32, _ c: Int32, _ r: inout log2phys) -> Int32 { errno = ENOTSUP; return -1 }
public func futimens(_ fd: Int32, _ t: UnsafePointer<timespec>?) -> Int32 { 0 }
public func memmem(_ h: UnsafeRawPointer, _ n: Int, _ s: UnsafeRawPointer, _ m: Int) -> UnsafeMutableRawPointer? { wp_memmem(h, n, s, m) }
public func tcgetpgrp(_ fd: Int32) -> w_pid_t { -1 }
public func tcsetpgrp(_ fd: Int32, _ p: w_pid_t) -> Int32 { 0 }
public func _NSGetExecutablePath(_ b: UnsafeMutablePointer<CChar>?, _ n: UnsafeMutablePointer<UInt32>) -> Int32 { wp_exepath(b, Int(n.pointee)) }
public func vphoneUserCacheDir(_ buffer: UnsafeMutablePointer<CChar>?, _ length: Int) -> Int { 0 }
public let w_S_IFIFO: w_mode_t = 0o010000
/// fnmatch(3) without flags: * ? [set] and backslash.
public func fnmatch(_ p: CharP, _ s: CharP, _ flags: Int32) -> Int32 {
    func m(_ p: ArraySlice<UInt8>, _ s: ArraySlice<UInt8>) -> Bool {
        guard let c = p.first else { return s.isEmpty }
        let rest = p.dropFirst()
        switch c {
        case UInt8(ascii: "*"):
            var t = s
            while true {
                if m(rest, t) { return true }
                if t.isEmpty { return false }
                t = t.dropFirst()
            }
        case UInt8(ascii: "?"): return !s.isEmpty && m(rest, s.dropFirst())
        case UInt8(ascii: "["):
            guard let x = s.first, let end = rest.dropFirst().firstIndex(of: UInt8(ascii: "]")) else {
                return s.first == c && m(rest, s.dropFirst())
            }
            var set = Array(rest[rest.startIndex ..< end]), no = false, hit = false, i = 0
            if set.first == UInt8(ascii: "!") || set.first == UInt8(ascii: "^") { no = true; set.removeFirst() }
            while i < set.count {
                if i + 2 < set.count, set[i + 1] == UInt8(ascii: "-") {
                    if set[i] <= x, x <= set[i + 2] { hit = true }
                    i += 3
                } else {
                    if set[i] == x { hit = true }
                    i += 1
                }
            }
            return hit != no && m(p[(end + 1)...], s.dropFirst())
        case UInt8(ascii: "\\"):
            guard let e = rest.first else { return s.first == c && s.count == 1 }
            return s.first == e && m(rest.dropFirst(), s.dropFirst())
        default: return s.first == c && m(rest, s.dropFirst())
        }
    }
    return m(ArraySlice(String(cString: p).utf8), ArraySlice(String(cString: s).utf8)) ? 0 : 1
}
public let w_S_IFBLK: w_mode_t = 0o060000, w_S_IFCHR: w_mode_t = 0o020000
/// Stands for /var/tmp.
public let windowsTemporaryFolder: String = {
    let e = ProcessInfo.processInfo.environment
    return (e["VPHONE_WORK"] ?? e["TEMP"] ?? "C:/Windows/Temp").replacingOccurrences(of: "\\", with: "/")
}()
/// The part of FileHandle that is used on files which may be in the phone.
public final class PosixHandle {
    let fd: Int32
    var open = true
    public init(fileDescriptor: Int32, closeOnDealloc: Bool) { fd = fileDescriptor }
    deinit { if open { w_close(fd) } }
    struct Failure: Error { let code: Int32 }
    public func read(upToCount n: Int) throws -> Data? {
        var d = Data(count: n)
        let r = d.withUnsafeMutableBytes { w_read(fd, $0.baseAddress, n) }
        if r < 0 { throw Failure(code: errno) }
        return r == 0 ? nil : d.prefix(r)
    }
    public func write(contentsOf d: Data) throws {
        try d.withUnsafeBytes { b in
            var done = 0
            while done < b.count { let r = w_write(fd, b.baseAddress! + done, b.count - done); if r <= 0 { throw Failure(code: errno) }; done += r }
        }
    }
    @discardableResult public func seek(toOffset o: UInt64) throws -> UInt64 { if w_lseek(fd, Int64(o), 0) < 0 { throw Failure(code: errno) }; return o }
    @discardableResult public func seekToEnd() throws -> UInt64 { let r = w_lseek(fd, 0, 2); if r < 0 { throw Failure(code: errno) }; return UInt64(r) }
    public func synchronize() throws { if wp_fsync(fd) != 0 { throw Failure(code: errno) } }
    public func close() throws { if open { open = false; if w_close(fd) != 0 { throw Failure(code: errno) } } }
}
