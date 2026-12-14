import AppKit
import QuartzCore

@MainActor private final class ScrollProbe: NSObject {
    let grid: NSCollectionView
    var cursor = 0
    var previous = 0.0
    var misses = 0
    var waiting = 0
    var frames = 0
    var worst = 0.0
    var done = false
    var visible = 0
    var decoded = 0

    func coverage(minimum: Int = 1) -> (Int, Int) {
        let items = grid.visibleItems().filter { grid.visibleRect.intersects($0.view.frame) }
        let ready = items.filter { item in
            item.view.subviews.contains { view in
                guard !(view is NSTextField), let contents = view.layer?.contents,
                      CFGetTypeID(contents as AnyObject) == CGImage.typeID else { return false }
                let image = contents as! CGImage
                return max(image.width, image.height) >= minimum
            }
        }
        return (ready.count, items.count)
    }

    init(_ grid: NSCollectionView) { self.grid = grid }

    @objc func frame(_ link: CADisplayLink) {
        let interval = link.targetTimestamp - link.timestamp
        if previous > 0, interval > 0 {
            let gap = link.timestamp - previous
            worst = max(worst, gap)
            misses += max(0, Int((gap / interval).rounded()) - 1)
        }
        previous = link.timestamp
        frames += 1
        let (ready, total) = coverage()
        decoded += ready
        visible += total
        if cursor == 50000 {
            link.invalidate()
            done = true
            return
        }
        let index = cursor + 24
        guard grid.numberOfItems(inSection: 0) > index else { waiting += 1; return }
        grid.scrollToItems(at: [IndexPath(item: index, section: 0)], scrollPosition: .centeredVertically)
        cursor += 25
    }
}

@MainActor func measureScroll(_ grid: NSCollectionView, window: NSWindow) async throws {
    for pass in 1...3 {
        let probe = ScrollProbe(grid)
        let link = window.displayLink(target: probe, selector: #selector(ScrollProbe.frame(_:)))
        link.add(to: .main, forMode: .common)
        var last = -1
        var stalled = 0
        while !probe.done {
            try await Task.sleep(for: .milliseconds(250))
            stalled = last == probe.cursor ? stalled + 1 : 0
            precondition(stalled < 80, "Grid stopped advancing")
            last = probe.cursor
        }
        try await Task.sleep(for: .seconds(1))
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        precondition(result == KERN_SUCCESS && grid.numberOfItems(inSection: 0) == 50000)
        let (ready, total) = probe.coverage(minimum: CommandLine.arguments.contains("--textured") ? 480 : 1)
        precondition(total > 0 && ready == total && probe.visible > 0, "Incomplete settled viewport")
        let line = "Ready_pct=\(100 * probe.decoded / probe.visible) settled=\(ready)/\(total) Scroll pass=\(pass) callbacks=\(probe.frames) waiting=\(probe.waiting) missed_intervals=\(probe.misses) max_gap_ms=\(Int(probe.worst * 1000)) rss_MiB=\(info.resident_size >> 20) peak_MiB=\(info.resident_size_max >> 20)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }
}
