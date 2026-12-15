import Foundation
import CoreGraphics
import ImageIO
import PhotoSignalCore

private actor BlockedTransport: ModelTransport {
    private(set) var calls = 0
    func send(_ body: Data) async throws -> Data {
        calls += 1
        throw IndexIssue.consent
    }
}

/// Runs before creating the app delegate, login service, Photos client or scheduler.
enum IndexerSelfCheck {
    static func run() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let month = "2000-01"
        let directory = root.appendingPathComponent("sandbox-cache/" + month)
        let images = directory.appendingPathComponent("images-768")
        try fm.createDirectory(at: images, withIntermediateDirectories: true)
        let url = images.appendingPathComponent("sample.jpg")
        guard let buffer = CGContext(data: nil, width: 16, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let image = buffer.makeImage(),
              let target = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil),
              let resources = Bundle.main.resourceURL else { throw IndexIssue.incompatible }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw IndexIssue.incompatible }
        let row: [String:Any] = ["asset_id":"fixture", "sample_id":"unit", "width":16, "height":8,
                                 "modified_at":"test", "created_at":"2000-01-01", "favorite":false,
                                 "files":["768":"images-768/sample.jpg"]]
        try JSONSerialization.data(withJSONObject: row).write(to: directory.appendingPathComponent("manifest.jsonl"))
        let contract = try IndexContract(
            prompt: Data(contentsOf: resources.appendingPathComponent("photo-classification-prompt.txt")),
            schema: Data(contentsOf: resources.appendingPathComponent("photo-classification.schema.json")))
        let transport = BlockedTransport()
        for _ in 0..<2 {
            let settings = IndexConsent(file: root.appendingPathComponent("settings.json")).saved()
            let phase = try await NativeIndex.run(base: root, month: month, contract: contract,
                                                  transport: transport, authorized: { settings.mode == "watching" })
            let report = try CatalogInspection(copy: root)
            guard phase == .paused, report.assets == 1, report.attempts == 0,
                  report.totals.spent == 0, report.totals.held == 0,
                  await transport.calls == 0 else { throw IndexIssue.consent }
        }
    }
}
