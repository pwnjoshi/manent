import Foundation
import CryptoKit

extension Data {
    /// Lowercase hex SHA-256 of these bytes (64 characters).
    var sha256Hex: String {
        SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined()
    }
}
