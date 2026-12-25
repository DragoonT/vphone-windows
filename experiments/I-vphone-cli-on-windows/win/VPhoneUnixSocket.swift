// vphone-windows: no machine here has a control socket.
import Foundation
import VLDarwin

public enum VPhoneUnixSocket {
    public enum ConnectError: Error, Equatable {
        case pathTooLong
        case socket(Int32)
        case connect(Int32)
    }
    public static func connect(to path: String) -> Result<Int32, ConnectError> { .failure(.connect(ENOENT)) }
    public static let maximumPathLength = 104
    public static func withAddressablePath<T>(_ path: String, _ body: (String) throws -> T) rethrows -> T { try body(path) }
}
