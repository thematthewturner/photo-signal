import Foundation
import Security
import os

package enum FireworksCredential {
    package static let service = "photosignal-fireworks"

    package static func store(_ value: String) throws {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4096, !text.contains(where: \.isWhitespace) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service]
        var lookup = query
        lookup[kSecReturnAttributes] = true
        lookup[kSecMatchLimit] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        let bytes = Data(text.utf8)
        let saved: OSStatus
        if status == errSecItemNotFound {
            var item = query
            item[kSecAttrAccount] = "Photo Signal"
            item[kSecValueData] = bytes
            saved = SecItemAdd(item as CFDictionary, nil)
        } else if status == errSecSuccess, let matches = result as? [[CFString: Any]],
                  matches.count == 1, let account = matches.first?[kSecAttrAccount] as? String {
            var existing = query
            existing[kSecAttrAccount] = account
            saved = SecItemUpdate(existing as CFDictionary, [kSecValueData: bytes] as CFDictionary)
        } else {
            throw CocoaError(.fileWriteNoPermission)
        }
        guard saved == errSecSuccess else { throw CocoaError(.fileWriteNoPermission) }
    }
}

package struct Diagnostics: Encodable, Sendable {
    private let format = 1
    private let productVersion = "2.0"
    private let runtimeAvailable: Bool
    private let catalogPresent: Bool
    private let snapshotPresent: Bool

    package init(base: URL) {
        let fm = FileManager.default
        runtimeAvailable = fm.isExecutableFile(atPath: base.appendingPathComponent("benchmark-venv/bin/python").path)
        catalogPresent = fm.fileExists(atPath: base.appendingPathComponent("catalog.sqlite").path)
        snapshotPresent = fm.fileExists(atPath: base.appendingPathComponent("october-viewer/published/index.html").path)
            || fm.fileExists(atPath: base.appendingPathComponent("october-viewer/index.html").path)
    }

    package func report() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    package static let logger = Logger(subsystem: "local.photosignal.reader", category: "lifecycle")
}
