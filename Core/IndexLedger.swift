import Foundation
import SQLite3
import CryptoKit
import Darwin

package enum IndexIssue: Error, Equatable, Sendable {
    case busy, budget, interrupted, consent, review, invalidUsage, batchFull, incompatible, lowSpace
}

package struct Pricing: Sendable {
    package static let model = "accounts/fireworks/models/glm-5p3-flash"
    // Integer nanodollars per token, corresponding to the legacy rate card.
    package static let cap: Int64 = 35_000_000_000
    package static let reservation: Int64 = 8192 * 150 + 4096 * 500 + 1_000_000
    package let input: Int
    package let output: Int
    package let cached: Int
    package let cost: Int64

    package init(input: Int, output: Int, cached: Int) throws {
        guard (0...8192).contains(input), (0...4096).contains(output), (0...input).contains(cached)
        else { throw IndexIssue.invalidUsage }
        self.input = input
        self.output = output
        self.cached = cached
        cost = Int64((input - cached) * 150 + cached * 30 + output * 500)
    }
}

package struct IndexInput: Sendable {
    package let asset: String
    package let version: String?
    package let preview: String
    package let path: String
    package let sample: String

    package init(asset: String, version: String?, preview: String, path: String, sample: String) {
        self.asset = asset
        self.version = version
        self.preview = preview
        self.path = path
        self.sample = sample
    }

    func key(pipeline: String) -> String {
        // Preserve the legacy ID for identical jobs.
        sha256(Data((asset + (version ?? "None") + preview + pipeline).utf8))
    }
}

func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

package struct IndexContract: Sendable {
    package let model: String
    package let prompt: Data
    package let schema: Data
    package let pipeline: String
    package init(model: String = Pricing.model, prompt: Data, schema: Data) {
        self.model = model
        self.prompt = prompt
        self.schema = schema
        pipeline = sha256(Data((model + sha256(prompt) + sha256(schema)).utf8))
    }
}

final class WorkerLease {
    private let fd: Int32
    init(_ directory: URL) throws {
        let path = directory.appendingPathComponent("global-worker.lock")
        let descriptor = open(path.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw CatalogIssue.unreadable }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            throw IndexIssue.busy
        }
        fd = descriptor
    }
    deinit { close(fd) }
}

package struct IndexTotals: Equatable, Sendable {
    package internal(set) var spent: Int64 = 0
    package internal(set) var held: Int64 = 0
    package internal(set) var requests = 0

    mutating func include(_ row: OpaquePointer) throws {
        let status = Store.text(row, 0)
        guard ["running","success","failed","unknown"].contains(status) else { throw CatalogIssue.invalid }
        let pending = sqlite3_column_type(row, 1) == SQLITE_NULL
        guard pending || (status != "unknown" && status != "running") else { throw CatalogIssue.invalid }
        let column: Int32 = pending ? 2 : 1
        guard [SQLITE_INTEGER, SQLITE_FLOAT].contains(sqlite3_column_type(row, column)) else {
            throw CatalogIssue.invalid
        }
        let dollars = sqlite3_column_double(row, column)
        guard dollars.isFinite, dollars >= 0, dollars <= 1_000_000, !pending || dollars > 0 else {
            throw CatalogIssue.invalid
        }
        // Round each historical charge outward, never a whole ledger down.
        let amount = Int64((dollars * 1e9).rounded(.up))
        let (total, overflow) = (pending ? held : spent).addingReportingOverflow(amount)
        guard !overflow else { throw CatalogIssue.invalid }
        if pending { held = total } else { spent = total }
        requests += 1
    }
}

/// One instance owns the catalog lock until the last response is committed.
/// Attempts remain in the original monthly files, including after a downgrade.
package final class IndexLedger {
    private let lease: WorkerLease
    let store: Store
    let contract: IndexContract
    let directory: URL
    package private(set) var totals = IndexTotals()
    package private(set) var batchCount = 0
    package private(set) var interrupted = false
    private let inventory: URL
    private let billing: BillingGuard
    private var counts: [String:Int] = [:]
    private var active: (id: Int64, job: String)?
    private var failed = false
    private var quarantinedAssets = Set<String>()
    private var quarantinedHashes = Set<String>()

    package init(base: URL, month: String, contract: IndexContract) throws {
        guard month.count == 7, month.range(of: #"^[0-9]{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil,
              contract.model == Pricing.model else { throw IndexIssue.incompatible }
        self.contract = contract
        let fm = FileManager.default
        guard !fm.fileExists(atPath: base.appendingPathComponent("READ_ONLY_RECOVERY").path)
        else { throw IndexIssue.consent }
        let root = base.appendingPathComponent("cloud-index")
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CatalogIssue.unsafePath
        }
        lease = try WorkerLease(root)
        directory = root.appendingPathComponent(month)
        inventory = root.appendingPathComponent("ledger-inventory.json")
        var previous: [String:Int] = [:]
        if fm.fileExists(atPath: inventory.path) {
            previous = try JSONDecoder().decode([String:Int].self, from: Data(contentsOf: inventory))
        }
        let required = previous.removeValue(forKey: "@billing-guard-v1") != nil
        let verifier = try BillingGuard(base: base, required: required)
        billing = verifier
        let months = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey,.isSymbolicLinkKey])
        var historical = IndexTotals()
        var blockedAssets = Set<String>()
        var blockedHashes = Set<String>()
        for folder in months {
            let attributes = try folder.resourceValues(forKeys: [.isDirectoryKey,.isSymbolicLinkKey])
            guard attributes.isSymbolicLink == false else { throw CatalogIssue.unsafePath }
            guard attributes.isDirectory == true else { continue }
            let file = folder.appendingPathComponent("run.sqlite")
            guard fm.fileExists(atPath: file.path) else {
                let names = Set(try fm.contentsOfDirectory(atPath: folder.path))
                guard names.isDisjoint(with: ["config.json","progress.json","run.sqlite-wal","run.sqlite-shm"]) else {
                    throw CatalogIssue.missing
                }
                continue
            }
            let before = historical.requests
            try CatalogReader.read(file) { reader in
                var entries = [BillingGuard.Entry]()
                try reader.rows(BillingGuard.query) { row in
                    try historical.include(row)
                    entries.append(try BillingGuard.Entry(row: row))
                }
                try verifier.check(entries, month: folder.lastPathComponent)
                try reader.rows("""
                    SELECT count(*) FROM attempts a LEFT JOIN jobs j ON a.job_id=j.job_id
                    WHERE j.job_id IS NULL
                    """) { row in
                    guard sqlite3_column_int64(row, 0) == 0 else { throw CatalogIssue.invalid }
                }
                var analyzed = "NULL"
                try reader.rows("PRAGMA table_info(jobs)") { row in
                    if Store.text(row, 1) == "analysis_input_sha256" { analyzed = "j.analysis_input_sha256" }
                }
                try reader.rows("""
                    SELECT j.asset_id,j.input_sha256,\(analyzed) FROM jobs j
                    WHERE j.status IN ('success','unknown','running','failed') OR j.classification_json IS NOT NULL
                       OR j.job_id IN (SELECT job_id FROM attempts)
                    """) { row in
                    guard let asset = Store.text(row, 0), let hash = Store.text(row, 1) else { throw CatalogIssue.invalid }
                    blockedAssets.insert(asset)
                    blockedHashes.insert(hash)
                    if let original = Store.text(row, 2), !original.isEmpty { blockedHashes.insert(original) }
                }
            }
            counts[folder.lastPathComponent] = historical.requests - before
        }
        try verifier.finish()
        for (name, count) in previous {
            guard let current = counts[name], current >= count else { throw CatalogIssue.missing }
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        store = try Store(directory.appendingPathComponent("run.sqlite"))
        totals = historical
        quarantinedAssets = blockedAssets
        quarantinedHashes = blockedHashes
        try migrate()
        counts[month, default: 0] += 0
        try saveInventory()
    }

    private func saveInventory() throws {
        var snapshot = counts
        snapshot["@billing-guard-v1"] = 1
        try JSONEncoder().encode(snapshot).write(to: inventory, options: .atomic)

    }

    private func migrate() throws {
        let config = directory.appendingPathComponent("config.json")
        let schema = try store.integer("PRAGMA user_version")
        guard (0...1).contains(schema) else { throw IndexIssue.incompatible }
        if FileManager.default.fileExists(atPath: config.path) {
            let existing = try JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String:Any]
            guard existing?["pipeline_sha256"] as? String == contract.pipeline else { throw IndexIssue.incompatible }
        } else {
            let tables = try store.integer("SELECT count(*) FROM sqlite_master WHERE type='table' AND name='jobs'")
            if tables > 0, try store.integer("SELECT count(*) FROM jobs") > 0 { throw IndexIssue.incompatible }
            let info = ["pipeline_sha256":contract.pipeline,"model":contract.model,
                        "prompt_sha256":sha256(contract.prompt),"schema_sha256":sha256(contract.schema)]
            try JSONEncoder().encode(info).write(to: config, options: .atomic)
        }
        try store.transaction {
            try store.script("""
                CREATE TABLE IF NOT EXISTS jobs(job_id TEXT PRIMARY KEY,asset_id TEXT,sample_id TEXT,
                  input_sha256 TEXT,source_modified_at TEXT,path TEXT,status TEXT,classification_json TEXT,error TEXT);
                CREATE TABLE IF NOT EXISTS attempts(id INTEGER PRIMARY KEY,job_id TEXT,status TEXT,started TEXT,
                  finished TEXT,wall_seconds REAL,input_tokens INTEGER,output_tokens INTEGER,cached_tokens INTEGER,
                  reasoning_tokens INTEGER,cost REAL,reservation REAL,error TEXT,response_json TEXT);
                CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY,value TEXT);
                CREATE INDEX IF NOT EXISTS jobs_input_hash ON jobs(input_sha256);
                CREATE INDEX IF NOT EXISTS jobs_asset_version ON jobs(asset_id,source_modified_at);
                CREATE INDEX IF NOT EXISTS attempts_job ON attempts(job_id);
                """)
            for (field, type) in [("active","INTEGER NOT NULL DEFAULT 1"),("analysis_input_sha256","TEXT"),("reuse_source","TEXT")] {
                if try store.integer("SELECT count(*) FROM pragma_table_info('jobs') WHERE name=?", [.text(field)]) == 0 {
                    try store.script("ALTER TABLE jobs ADD COLUMN \(field) \(type)")
                }
            }
            interrupted = try store.integer("SELECT count(*) FROM attempts WHERE status='running'") > 0
            try store.script("""
                UPDATE jobs SET status='unknown',error='Interrupted' WHERE status='running';
                UPDATE attempts SET status='unknown',error='Interrupted' WHERE status='running';
                PRAGMA user_version=1;
                """)
        }
    }

    func requiresReview(_ input: IndexInput) -> Bool {
        quarantinedAssets.contains(input.asset) || quarantinedHashes.contains(input.preview)
    }

    package func reserve(_ input: IndexInput, authorized: () -> Bool) throws -> Int64 {
        guard !interrupted, !failed else { throw IndexIssue.interrupted }
        guard active == nil else { throw IndexIssue.busy }
        guard batchCount < 100 else { throw IndexIssue.batchFull }
        guard !quarantinedAssets.contains(input.asset), !quarantinedHashes.contains(input.preview),
              !input.asset.isEmpty, !input.preview.isEmpty else { throw IndexIssue.review }
        guard totals.spent <= Pricing.cap - Pricing.reservation,
              totals.held <= Pricing.cap - Pricing.reservation - totals.spent else { throw IndexIssue.budget }
        let job = input.key(pipeline: contract.pipeline)
        let attempt = try store.transaction {
            guard authorized() else { throw IndexIssue.consent }
            try store.execute("""
                INSERT OR IGNORE INTO jobs(job_id,asset_id,sample_id,input_sha256,source_modified_at,path,status,active)
                VALUES(?,?,?,?,?,?,'waiting',1)
                """, [.text(job),.text(input.asset),.text(input.sample),.text(input.preview),.optional(input.version),.text(input.path)])
            try store.execute("UPDATE jobs SET status='running' WHERE job_id=? AND status='waiting' AND active=1", [.text(job)])
            guard sqlite3_changes(store.handle) == 1 else { throw IndexIssue.review }
            try store.execute("INSERT INTO attempts(job_id,status,started,reservation) VALUES(?,'running',?,?)",
                              [.text(job), .text(Date().ISO8601Format()), .double(Double(Pricing.reservation)/1e9)])
            return sqlite3_last_insert_rowid(store.handle)
        }
        // A failed inventory publication leaves a committed running hold. Never
        // deliver this request to the transport without both durable records.
        counts[directory.lastPathComponent, default: 0] += 1
        do {
            try billing.record(attempt, in: store, month: directory.lastPathComponent, settlement: false)
            try saveInventory()
        } catch { failed = true; throw error }
        // Never dispatch another version or copy of an attempted asset in this batch.
        quarantinedAssets.insert(input.asset)
        quarantinedHashes.insert(input.preview)
        active = (attempt, job)
        batchCount += 1
        totals.held += Pricing.reservation
        totals.requests += 1
        return attempt
    }

    package func settle(_ id: Int64, usage: Pricing?, classification: String?, seconds: Double) throws {
        guard let current = active, current.id == id else { throw IndexIssue.review }
        let status = usage == nil ? "unknown" : (classification == nil ? "failed" : "success")
        let error: Store.Value = status == "success" ? .null : .text(status)
        try store.transaction {
            try store.execute("""
                UPDATE attempts SET status=?,finished=?,wall_seconds=?,input_tokens=?,output_tokens=?,cached_tokens=?,
                cost=?,error=? WHERE id=? AND status='running'
                """, [.text(status), .text(Date().ISO8601Format()), .double(seconds),
                      usage.map { .int(Int64($0.input)) } ?? .null, usage.map { .int(Int64($0.output)) } ?? .null,
                      usage.map { .int(Int64($0.cached)) } ?? .null, usage.map { .double(Double($0.cost)/1e9) } ?? .null,
                      error, .int(id)])
            try store.requireChange()
            try store.execute("UPDATE jobs SET status=?,classification_json=?,error=? WHERE job_id=? AND status='running'",
                              [.text(status), .optional(status == "success" ? classification : nil), error, .text(current.job)])
            try store.requireChange()
        }
        do {
            try billing.record(id, in: store, month: directory.lastPathComponent, settlement: true)
        } catch {
            failed = true
            throw error
        }
        if let usage {
            totals.held -= Pricing.reservation
            totals.spent += usage.cost
        }
        failed = status != "success"
        active = nil
    }
}
