import PhotoSignalCore
import Foundation

@main
struct ConsentChecks {
    static func main() async throws {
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
