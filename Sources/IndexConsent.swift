import Foundation

/// Only a clean shutdown may leave a watch preference for the next launch.
/// While a session is active, an interrupted restart must always land on Pause.
struct IndexConsent {
    struct Settings: Codable, Equatable {
        var mode = "paused"
        var backfill = false
    }

    let file: URL
    private(set) var epoch = UUID()
    private(set) var active = false

    func saved() -> Settings {
        guard let data = try? Data(contentsOf: file),
              let settings = try? JSONDecoder().decode(Settings.self, from: data),
              settings.mode == "watching" else { return Settings() }
        return settings
    }

    mutating func begin(backfill: Bool) throws {
        invalidate()
        try write(Settings(mode: "paused", backfill: backfill))
        active = true
    }

    mutating func invalidate() {
        epoch = UUID()
        active = false
    }

    func permits(_ token: UUID) -> Bool { active && epoch == token }

    mutating func finish(watching: Bool, backfill: Bool) throws {
        let resume = watching && active
        invalidate()
        try write(Settings(mode: resume ? "watching" : "paused", backfill: backfill))
    }

    private func write(_ settings: Settings) throws {
        try JSONEncoder().encode(settings).write(to: file, options: .atomic)
    }
}
