// Offline scheduling probe. Links only the production timer and Foundation.
import Foundation

@main
struct IdleWatch {
    static func main() {
        let timer = IndexerTimer()
        let start = Date()
        var fired = 0
        timer.schedule(busy: false, watching: true, deadline: start.addingTimeInterval(900)) {
            fired += 1
            print("synthetic_watch_seconds=\(Int(Date().timeIntervalSince(start)))")
            fflush(stdout)
        }
        withExtendedLifetime(timer) {
            RunLoop.main.run(until: start.addingTimeInterval(1810))
        }
        guard fired == 1, !timer.scheduled else { exit(1) }
    }
}
