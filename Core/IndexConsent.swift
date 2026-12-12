import Foundation

/// Only a clean shutdown may leave a watch preference for the next launch.
/// While a session is active, an interrupted restart must always land on Pause.
package struct IndexConsent {
    package init(file: URL) { self.file = file }

    package struct Settings: Codable, Equatable {
        package init(mode: String = "paused", backfill: Bool = false) {
            self.mode = mode
            self.backfill = backfill
        }
        package var mode = "paused"
        package var backfill = false
    }

    let file: URL
    package private(set) var epoch = UUID()
    package private(set) var active = false

    package func saved() -> Settings {
        guard let data = try? Data(contentsOf: file),
              let settings = try? JSONDecoder().decode(Settings.self, from: data),
              settings.mode == "watching" else { return Settings() }
        return settings
    }

    package mutating func begin(backfill: Bool) throws {
        invalidate()
        try write(Settings(mode: "paused", backfill: backfill))
        active = true
    }

    package mutating func invalidate() {
        epoch = UUID()
        active = false
    }

    package func permits(_ token: UUID) -> Bool { active && epoch == token }

    package mutating func finish(watching: Bool, backfill: Bool) throws {
        let resume = watching && active
        invalidate()
        try write(Settings(mode: resume ? "watching" : "paused", backfill: backfill))
    }

    private func write(_ settings: Settings) throws {
        try JSONEncoder().encode(settings).write(to: file, options: .atomic)
    }
}
