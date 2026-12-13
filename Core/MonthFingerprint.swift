import Foundation
import CryptoKit

package struct AssetRevision: Sendable, Equatable {
    package let id: String
    package let modified: Date?
    package let favorite: Bool
    package init(id: String, modified: Date?, favorite: Bool) {
        self.id = id
        self.modified = modified
        self.favorite = favorite
    }

    package static func fingerprint(_ assets: [AssetRevision]) -> String {
        var hash = SHA256()
        for asset in assets.sorted(by: { $0.id < $1.id }) {
            withUnsafeBytes(of: UInt64(asset.id.utf8.count).bigEndian) { hash.update(bufferPointer: $0) }
            hash.update(data: Data(asset.id.utf8))
            hash.update(data: Data([asset.favorite ? 1 : 0, asset.modified == nil ? 0 : 1]))
            if let time = asset.modified?.timeIntervalSince1970 {
                withUnsafeBytes(of: time.bitPattern.bigEndian) { hash.update(bufferPointer: $0) }
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    package static func months(found: Set<String>, recorded: Set<String>, from: String, through: String) -> [String] {
        found.union(recorded).filter { month in
            month >= from && month <= through && month.count == 7 &&
            month.range(of: #"^[0-9]{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil
        }.sorted(by: >)
    }
}
