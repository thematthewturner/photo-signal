import Foundation

/// Coordinator activity and the timestamp on a saved monthly report are independent.
package struct IndexActivity: Sendable {
    package let title: String
    package let reportDate: Date?
    package let hasReport: Bool

    package init(phase: String, busy: Bool, watching: Bool, draining: Bool,
                 hasReport: Bool, heartbeat: String?) {
        if draining { title = "Pausing" }
        else if !busy { title = watching ? "Watching" : "Paused" }
        else {
            switch phase {
            case "scanning": title = "Scanning"
            case "exporting": title = "Preparing previews"
            case "downloading": title = "Downloading"
            case "apple_people": title = "Reading labels"
            case "indexing": title = "Indexing"
            default: title = "Finishing"
            }
        }
        self.hasReport = hasReport
        guard hasReport, let heartbeat else { reportDate = nil; return }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        reportDate = formatter.date(from: heartbeat) ?? ISO8601DateFormatter().date(from: heartbeat)
    }

    package var reportLabel: String {
        guard hasReport else { return "No saved report for this month" }
        guard let reportDate else { return "Saved report · Date unavailable" }
        return "Saved report · " + reportDate.formatted(date: .abbreviated, time: .shortened)
    }
}
