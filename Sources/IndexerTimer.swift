import Foundation

/// Main run loop only. A paused or one-shot session never schedules a future scan.
package final class IndexerTimer {
    private var timer: Timer?
    package init() {}
    package var scheduled: Bool { timer?.isValid == true }

    package func cancel() {
        timer?.invalidate()
        timer = nil
    }

    package func schedule(busy: Bool, watching: Bool, deadline: Date, action: @escaping () -> Void) {
        cancel()
        guard busy || watching else { return }
        let delay = busy ? 5.0 : max(0.1, deadline.timeIntervalSinceNow)
        let next = Timer(timeInterval: delay, repeats: busy) { _ in action() }
        next.tolerance = min(1, delay / 10)
        timer = next
        RunLoop.main.add(next, forMode: .default)
    }

    deinit { timer?.invalidate() }
}
