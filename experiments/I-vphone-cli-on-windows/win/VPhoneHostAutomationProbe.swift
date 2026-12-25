// vphone-windows: no machine here has a control socket.
import Foundation
import VPhoneCoreKit

enum VPhoneHostAutomationProbe {
    static func ping(socketPath: String) -> Bool { false }
    static func rpc(_ method: String, params: [String: Any], socketPath: String, timeout: Int) throws -> [String: Any] {
        throw VPhoneGuestCallError(kind: .transport, message: "no answer from vphone.sock")
    }
    static func send(_ request: [String: Any], socketPath: String, timeout seconds: Int = 2, maximumReply: Int = 1 << 20) -> [String: Any]? { nil }
}
