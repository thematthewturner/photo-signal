import Foundation
import SQLite3

package enum BatchPhase: String, Sendable {
    case complete, paused, singleSaved
    case gaps = "complete_with_gaps"
    case more = "batch_complete"
    case review = "attention_required"
    case budget = "budget_paused"
}

/// Only the worker holding the cross-process lease may publish monthly results.
package enum NativeIndex {
    private struct Record {
        let input: IndexInput
        let metadata: [String:Any]
    }

    private struct Saved {
        let value: String
        let analyzed: String
        let source: String
    }

    private static func loadRecords(source: URL, manifest: Data) throws -> [Record] {
        var seen = Set<String>()
        let records = try manifest.split(separator: 10).map { line -> Record in
            guard let metadata = try JSONSerialization.jsonObject(with: Data(line)) as? [String:Any],
                  let asset = metadata["asset_id"] as? String, !asset.isEmpty, seen.insert(asset).inserted,
                  let sample = metadata["sample_id"] as? String, !sample.isEmpty else { throw CatalogIssue.invalid }
            let version = metadata["modified_at"] as? String
            var digest = "", path = ""
            if let files = metadata["files"] as? [String:String], let relative = files["768"] {
                let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
                guard parts.count == 2, parts[0] == "images-768", parts[1].hasSuffix(".jpg"),
                      !relative.utf8.contains(0) else { throw CatalogIssue.unsafePath }
                let file = source.appendingPathComponent(relative)
                if FileManager.default.fileExists(atPath: file.path) {
                    guard file.resolvingSymlinksInPath().path == source.resolvingSymlinksInPath()
                        .appendingPathComponent(relative).path else { throw CatalogIssue.unsafePath }
                    digest = sha256(try image(at: file))
                    path = file.path
                }
            }
            return Record(input: IndexInput(asset: asset, version: version, preview: digest, path: path, sample: sample),
                          metadata: metadata)
        }
        guard !records.isEmpty else { throw CatalogIssue.invalid }
        return records
    }

    private static func image(at file: URL) throws -> Data {
        guard try file.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey]).isRegularFile == true,
              try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { throw CatalogIssue.unsafePath }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let limit = 4 * 1024 * 1024
        guard let data = try handle.read(upToCount: limit + 1), !data.isEmpty, data.count <= limit else {
            throw ServiceFailure.invalidPreview
        }
        return data
    }

    private static func people(directory: URL, manifest: Data) -> [String:[String]]? {
        guard let bytes = try? Data(contentsOf: directory.appendingPathComponent("apple-people.json")),
              let object = try? JSONSerialization.jsonObject(with: bytes) as? [String:Any],
              object["status"] as? String == "complete", object["manifest_sha256"] as? String == sha256(manifest)
        else { return nil }
        return object["associations"] as? [String:[String]]
    }

    private static func savedResults(ledger: IndexLedger, records: [Record]) throws -> [String:Saved] {
        let versions = Dictionary(uniqueKeysWithValues: records.map { ($0.input.asset, $0.input) })
        let directory = ledger.directory.deletingLastPathComponent()
        var saved: [String:Saved] = [:]
        for month in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard FileManager.default.fileExists(atPath: month.appendingPathComponent("run.sqlite").path) else { continue }
            guard let config = try? Data(contentsOf: month.appendingPathComponent("config.json")),
                  let object = try? JSONSerialization.jsonObject(with: config) as? [String:Any],
                  object["pipeline_sha256"] as? String == ledger.contract.pipeline else { continue }
            try CatalogReader.read(month.appendingPathComponent("run.sqlite")) { reader in
                var canonical = "input_sha256"
                try reader.rows("PRAGMA table_info(jobs)") { stmt in
                    if Store.text(stmt, 1) == "analysis_input_sha256" {
                        canonical = "coalesce(analysis_input_sha256,input_sha256)"
                    }
                }
                let ids = Array(versions.keys)
                for start in stride(from: 0, to: ids.count, by: 400) {
                    let batch = Array(ids[start..<min(start + 400, ids.count)])
                    let slots = Array(repeating: "?", count: batch.count).joined(separator: ",")
                    try reader.rows("""
                        SELECT asset_id,source_modified_at,input_sha256,classification_json,\(canonical)
                        FROM jobs WHERE status='success' AND asset_id IN (\(slots))
                        """, parameters: batch) { row in
                        guard let id = Store.text(row, 0), let input = versions[id],
                              input.version == Store.text(row, 1),
                              let previous = Store.text(row, 2),
                              input.preview == previous,
                              let raw = Store.text(row, 3), let analyzed = Store.text(row, 4),
                              analyzed == input.preview else { return }
                        let value = try ledger.contract.validate(raw)
                        saved[id] = Saved(value: value, analyzed: analyzed, source: month.lastPathComponent)
                    }
                }
            }
        }
        return saved
    }

    private static func prepare(_ records: [Record], ledger: IndexLedger, catalog: IndexCatalog,
                                people: [String:[String]]?, saved: [String:Saved]) throws {
        try catalog.db.transaction {
            for record in records {
                try catalog.importMetadata(record.metadata, input: record.input,
                                           people: people.map { $0[record.input.asset] ?? [] })
            }
        }
        try ledger.store.transaction {
            try ledger.store.script("UPDATE jobs SET active=0 WHERE active=1")
            for record in records {
                let input = record.input
                let job = input.key(pipeline: ledger.contract.pipeline)
                let prior = saved[input.asset]
                let missing = input.preview.isEmpty
                var state = missing ? "unavailable" : (prior == nil ? "waiting" : "success")
                if !missing && prior == nil {
                    let unverified = try catalog.db.integer("""
                        SELECT EXISTS(SELECT 1 FROM semantic_metadata WHERE input_sha256=? OR asset_id=?)
                        """, [.text(input.preview),.text(input.asset)])
                    if unverified == 1 || ledger.requiresReview(input) { state = "unknown" }
                }
                try ledger.store.execute("""
                    INSERT INTO jobs(job_id,asset_id,sample_id,input_sha256,source_modified_at,path,status,classification_json,
                                     analysis_input_sha256,reuse_source,active)
                    VALUES(?,?,?,?,?,?,?,?,?,?,1)
                    ON CONFLICT(job_id) DO UPDATE SET active=1,path=excluded.path,sample_id=excluded.sample_id,
                    status=CASE WHEN jobs.status='waiting' THEN excluded.status ELSE jobs.status END,
                    classification_json=coalesce(jobs.classification_json,excluded.classification_json),
                    analysis_input_sha256=coalesce(jobs.analysis_input_sha256,excluded.analysis_input_sha256)
                    """, [.text(job),.text(input.asset),.text(input.sample),.text(input.preview),.optional(input.version),
                          .text(input.path),.text(state),.optional(prior?.value),.optional(prior?.analyzed),.optional(prior?.source)])
            }
        }
        for record in records {
            let input = record.input
            if let hit = saved[input.asset], !input.preview.isEmpty {
                try catalog.save(input: input, classification: hit.value, analyzed: hit.analyzed, contract: ledger.contract)
            }
        }
    }

    private static func report(_ ledger: IndexLedger, phase: String, people: Bool, reused: Int, limit: Int = 100) throws -> [String:Int] {
        var counts: [String:Int] = [:]
        try ledger.store.execute("SELECT status,count(*) FROM jobs WHERE active=1 GROUP BY status") { row in
            guard let key = Store.text(row, 0) else { throw CatalogIssue.invalid }
            counts[key] = Int(sqlite3_column_int64(row, 1))
        }
        var progress: [String:Any] = [
            "phase":phase, "month":ledger.directory.lastPathComponent, "model":ledger.contract.model, "counts":counts,
            "total":counts.values.reduce(0,+), "heartbeat_at":Date().ISO8601Format(), "reused_results":reused,
            "people":["status":people ? "complete" : "unavailable"], "batch_new_requests":ledger.batchCount,
            "global_budget_usd":35, "budget_usd":35, "concurrency":1, "batch_limit":limit
        ]
        try ledger.store.execute("""
            SELECT count(*),coalesce(sum(cost),0),coalesce(sum(CASE WHEN cost IS NULL THEN reservation ELSE 0 END),0),
                   coalesce(sum(input_tokens),0),coalesce(sum(output_tokens),0),coalesce(sum(cached_tokens),0)
            FROM attempts
            """) { row in
            for (i, key) in ["requests","calculated_usd","reserved_usd","input_tokens","output_tokens","cached_tokens"].enumerated() {
                progress[key] = sqlite3_column_double(row, Int32(i))
            }
        }
        try JSONSerialization.data(withJSONObject: progress).write(to: ledger.directory.appendingPathComponent("progress.json"), options: .atomic)
        return counts
    }

    package static func run(base: URL, month: String, contract: IndexContract, transport: (any ModelTransport)? = nil,
                            singleRequest: Bool = false, authorized: @Sendable () -> Bool) async throws -> BatchPhase {
        let ledger = try IndexLedger(base: base, month: month, contract: contract)
        let limit = singleRequest ? 1 : 100
        let source = base.appendingPathComponent("sandbox-cache/" + month)
        let manifest = try Data(contentsOf: source.appendingPathComponent("manifest.jsonl"))
        let records = try loadRecords(source: source, manifest: manifest)
        let catalog = try IndexCatalog(base: base)
        let labels = people(directory: ledger.directory, manifest: manifest)
        let saved = try savedResults(ledger: ledger, records: records)
        try prepare(records, ledger: ledger, catalog: catalog, people: labels, saved: saved)
        func finish(_ phase: BatchPhase) throws -> BatchPhase {
            _ = try report(ledger, phase: phase.rawValue, people: labels != nil, reused: saved.count, limit: limit)
            return phase
        }
        if ledger.interrupted { return try finish(.review) }
        var waiting = Set<String>()
        try ledger.store.execute("SELECT job_id FROM jobs WHERE active=1 AND status='waiting'") { row in
            guard let job = Store.text(row, 0) else { throw CatalogIssue.invalid }
            waiting.insert(job)
        }
        var client = transport
        for record in records where waiting.contains(record.input.key(pipeline: contract.pipeline)) {
            guard authorized() else { return try finish(.paused) }
            if ledger.batchCount >= limit { return try finish(.more) }
            guard let free = try FileManager.default.attributesOfFileSystem(forPath: base.path)[.systemFreeSize] as? NSNumber,
                  free.int64Value >= 2_147_483_648 else { throw IndexIssue.lowSpace }
            _ = try report(ledger, phase: "indexing", people: labels != nil, reused: saved.count, limit: limit)
            if client == nil { client = try Fireworks() }
            guard let client else { throw ServiceFailure.missingKey }
            let input = record.input
            do {
                let raw = try await ledger.classify(input, bytes: image(at: URL(fileURLWithPath: input.path)),
                                                    transport: client, authorized: authorized)
                try catalog.save(input: input, classification: raw, analyzed: input.preview, contract: contract)
            } catch IndexIssue.budget { return try finish(.budget) }
            catch IndexIssue.consent { return try finish(.paused) }
            catch { return try finish(.review) }
            if singleRequest { return try finish(.singleSaved) }
        }
        let counts = try report(ledger, phase: "finishing", people: labels != nil, reused: saved.count, limit: limit)
        let gaps = ["unknown","failed","unavailable"].contains { counts[$0, default: 0] > 0 }
        return try finish(gaps || labels == nil ? .gaps : .complete)
    }
}

extension NativeIndex {
    /// Keep historical attempts and previews. Only remove the old month from
    /// active browse results after an authoritative PhotoKit scan.
    package static func retireEmptyMonth(base: URL, month: String, contract: IndexContract) throws {
        let ledger = try IndexLedger(base: base, month: month, contract: contract)
        guard !ledger.interrupted else { throw IndexIssue.interrupted }
        try ledger.store.transaction {
            try ledger.store.script("UPDATE jobs SET active=0 WHERE active=1")
        }
        _ = try report(ledger, phase: "complete", people: true, reused: 0)
    }
}
