import PhotoSignalCore
import Foundation

@main
struct ConsentChecks {
    static func main() async throws {
        let args = CommandLine.arguments
        if args.count >= 3, ["--seed-launch", "--measure-launch"].contains(args[1]) {
            let root = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath()
            let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            guard root.deletingLastPathComponent().path == temp.path,
                  root.lastPathComponent.hasPrefix("signal-grid-") else { exit(2) }
            let marker = root.appendingPathComponent("synthetic-grid")
            if args[1] == "--seed-launch" {
                guard try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty else { exit(2) }
                try benchmarkLibrary(root: root, seedOnly: true)
                try Data().write(to: marker)
            } else {
                guard FileManager.default.fileExists(atPath: marker.path) else { exit(2) }
                runWindowChecks(root: root, benchmark: true)
            }
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--verify-exclusions" {
            do {
                try checkExclusions(root: URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath())
            } catch { exit(47) }
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--verify-history" {
            let root = URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath()
            guard root.path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/")
            else { throw CatalogIssue.unsafePath }
            let report: CatalogInspection
            do { report = try CatalogInspection(copy: root) }
            catch { exit(41) }
            let expected = try JSONDecoder().decode([String:[Int64]].self, from:
                Data(contentsOf: root.appendingPathComponent("expected.json")))
            var actual = report.byMonth
            actual["*"] = [Int64(report.totals.requests),report.totals.spent,report.totals.held]
            guard Set(actual.keys) == Set(expected.keys) else { exit(42) }
            for (key, row) in actual {
                guard let values = expected[key], values.count == 3 else { exit(43) }
                for i in 0..<3 where values[i] != row[i] { exit(Int32(44+i)) }
            }
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--rehearse-copy" {
            try CatalogUpgrade.rehearse(in: URL(fileURLWithPath: CommandLine.arguments[2]))
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--crash-ledger-test" {
            try crashLedgerChild(root: URL(fileURLWithPath: CommandLine.arguments[2]))
            return
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        if CommandLine.arguments.contains("--grid-benchmark") {
            try benchmarkLibrary(root: root, seedOnly: true)
            runWindowChecks(root: root, benchmark: true)
            return
        }
        if CommandLine.arguments.contains("--ui-checks") {
            try checkLibrary(root: root, preserve: true)
            runWindowChecks(root: root)
            return
        }
        checkActivity()
        checkFingerprint()
        try checkPrint(root: root)
        try checkHighlights(root: root.appendingPathComponent("highlights"))
        try checkLedger(root: root.appendingPathComponent("ledger"))
        try await checkTransport(root: root.appendingPathComponent("transport"))
        try await checkViewerAI(root: root)
        try await checkBatch(root: root.appendingPathComponent("native-batch"))
        let report = try Diagnostics(base: root).report()
        let fields = try JSONSerialization.jsonObject(with: report) as? [String: Any]
        precondition(Set(fields!.keys) == ["format", "productVersion", "runtimeAvailable", "catalogPresent", "snapshotPresent"])
        precondition(!String(decoding: report, as: UTF8.self).contains(root.path))
        precondition(FireworksCredential.service == "photosignal-fireworks")
        if CommandLine.arguments.contains("--benchmark") { try benchmarkLibrary(root: root.appendingPathComponent("benchmark")) }
        try checkLibrary(root: root.appendingPathComponent("library"))
        try checkBrowserImport(root: root.appendingPathComponent("browser"))
        try checkInspection(root: root)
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

private func checkActivity() {
    func activity(_ phase: String, _ time: String?, busy: Bool = false, watching: Bool = false,
                  draining: Bool = false, hasReport: Bool = true) -> IndexActivity {
        IndexActivity(phase: phase, busy: busy, watching: watching, draining: draining,
                      hasReport: hasReport, heartbeat: time)
    }
    let prior = activity("indexing", "2000-01-02T08:01:02.000000+00:00")
    precondition(prior.title == "Paused" && prior.reportDate != nil)
    let scan = activity("scanning", "2000-01-02T08:01:02Z", busy: true)
    precondition(scan.title == "Scanning" && prior.reportDate == scan.reportDate)
    precondition(activity("indexing", nil, watching: true).title == "Watching")
    precondition(activity("indexing", nil, busy: true, draining: true).title == "Pausing")
    precondition(activity("indexing", nil, busy: true).title == "Indexing")
    precondition(activity("paused", "invalid").reportLabel.contains("unavailable"))
    precondition(activity("ready", nil, hasReport: false).reportLabel.contains("No saved"))
}
