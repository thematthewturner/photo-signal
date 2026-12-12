import Foundation

@main
struct ConsentChecks {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("settings.json")
        var consent = IndexConsent(file: file)
        precondition(consent.saved().mode == "paused")
        try Data("invalid".utf8).write(to: file)
        precondition(consent.saved().mode == "paused")
        try consent.begin(backfill: true)
        let callback = consent.epoch
        precondition(consent.permits(callback))
        precondition(IndexConsent(file: file).saved().mode == "paused")
        try consent.finish(watching: false, backfill: true)
        try consent.begin(backfill: true)
        precondition(!consent.permits(callback))
        try consent.finish(watching: true, backfill: true)
        precondition(consent.saved() == .init(mode: "watching", backfill: true))
        try consent.begin(backfill: true)
        consent.invalidate()
        try consent.finish(watching: true, backfill: true)
        precondition(consent.saved().mode == "paused")
        var broken = IndexConsent(file: root)
        do {
            try broken.begin(backfill: false)
            fatalError("Unwritable preferences allowed work")
        } catch { precondition(!broken.active) }
    }
}
