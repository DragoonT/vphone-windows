// vphone-windows: there is no sudo and no other user to go back to.
import Foundation

public extension VPhoneInvokingUser {
    enum CredentialsError: Error { case notRoot }
    func withUserCredentials<T>(_ body: () throws -> T) throws -> T { try body() }
}
