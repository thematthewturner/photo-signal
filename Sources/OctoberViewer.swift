import Cocoa
import Photos
import WebKit

package final class OctoberViewer: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private var window: NSWindow?
    private var highlightsWindow: NSWindow?
    package private(set) var web: WKWebView?
    private var allowed = Set<String>()
    private let root: URL
    private let offlineTransfer: ((String) -> Void)?

    override init() {
        root = CatalogScan.base.appendingPathComponent("october-viewer")
        offlineTransfer = nil
        super.init()
    }

    package init(fixture: URL, offlineTransfer: @escaping (String) -> Void) {
        root = fixture
        self.offlineTransfer = offlineTransfer
        super.init()
    }
    private lazy var folder = root
    private var curationSHA256: String?
    private var generation: String?
    private var displayedMonth: String?
    private var published: URL { root.appendingPathComponent("published") }

    private struct Scope: Decodable {
        let curationSHA256: String?
        let generation: String
        let month: String
        let ids: [String]
    }

    private func readScope() throws {
        if FileManager.default.fileExists(atPath: published.path) {
            let scope = try JSONDecoder().decode(Scope.self, from: Data(contentsOf: published.appendingPathComponent("scope.json")))
            guard scope.generation.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil,
                  scope.month.range(of: "^[0-9]{4}-(0[1-9]|1[0-2])$", options: .regularExpression) != nil,
                  Set(scope.ids).count == scope.ids.count else { throw CatalogIssue.invalid }
            folder = published
            curationSHA256 = scope.curationSHA256
            generation = scope.generation
            displayedMonth = scope.month
            allowed = Set(scope.ids)
        } else {
            guard generation == nil else { throw CatalogIssue.missing }
            let data = try Data(contentsOf: root.appendingPathComponent("allowed-assets.json"))
            allowed = Set(try JSONDecoder().decode([String].self, from: data))
            displayedMonth = try? String(contentsOf: root.appendingPathComponent("current-month.txt"), encoding: .utf8)
        }
    }
    private var creating = false
    private var searching = false

    private func approveTransfer(query: String, mode: String, previews: Int = 0) -> Bool {
        let visual = previews > 0
        let ready = generation != nil && (!visual || curationSHA256?.count == 64)
        if ready {
            let alert = NSAlert()
            alert.messageText = visual ? "Send \(previews) previews to Fireworks?" : "Send this request to Fireworks?"
            let details = visual ? "Your request and \(previews) reduced photo previews" : "Your request, selected month and today’s date"
            alert.informativeText = "\(details) will be sent for a paid AI request. Viewer charges are separate from the indexing budget.\n\n\(query)"
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Send")
            if alert.runModal() == .alertSecondButtonReturn { return true }
        }
        searching = false
        let error = ready ? "Cancelled. Nothing sent." : "Refresh this snapshot before using AI."
        let callback = visual ? "nativeCurationResult" : "nativeSearchResult"
        let result: [String: Any] = ["ok": false, "mode": mode, "query": query, "error": error]
        web?.callAsyncJavaScript("window.\(callback)(result)", arguments: ["result": result], in: nil, in: .page, completionHandler: nil)
        return false
    }
    private var refreshing = false

    package func show() {
        if !FileManager.default.fileExists(atPath: published.appendingPathComponent("index.html").path),
           !FileManager.default.fileExists(atPath: root.appendingPathComponent("index.html").path), !refreshing {
            guard offlineTransfer == nil else { return }
            let runs = (try? FileManager.default.contentsOfDirectory(at: CatalogScan.base.appendingPathComponent("cloud-index"), includingPropertiesForKeys: nil)) ?? []
            if let month = runs.filter({ FileManager.default.fileExists(atPath: $0.appendingPathComponent("run.sqlite").path) }).map({ $0.lastPathComponent }).sorted().last {
                refreshing = true
                DispatchQueue.global(qos: .userInitiated).async {
                    var built = false
                    do {
                        let p = Process(); p.executableURL = CatalogScan.base.appendingPathComponent("benchmark-venv/bin/python")
                        p.arguments = [Bundle.main.url(forResource: "build_october_viewer", withExtension: "py")!.path, "--month", month]
                        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                        try p.run(); p.waitUntilExit(); built = p.terminationStatus == 0
                    } catch { }
                    let success = built
                    DispatchQueue.main.async {
                        self.refreshing = false
                        if success { self.show() } else { let alert = NSAlert(); alert.messageText = "Snapshot needs attention"; alert.informativeText = "Check the Python runtime and indexed results, then reopen Photo Signal."; alert.runModal() }
                    }
                }
                return
            }
        }
        if let window { window.makeKeyAndOrderFront(nil); return }
        do {
            try readScope()
            let config = WKWebViewConfiguration()
            if offlineTransfer != nil { config.websiteDataStore = .nonPersistent() }
            config.userContentController.add(self, name: "photoSignal")
            let view = WKWebView(frame: .zero, configuration: config)
            view.navigationDelegate = self
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 820), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Photo Signal — Library"; w.isReleasedWhenClosed = false; w.minSize = NSSize(width: 720, height: 580)
            w.contentView = view; web = view; window = w
            view.loadFileURL(folder.appendingPathComponent("index.html"), allowingReadAccessTo: folder)
            w.center(); w.makeKeyAndOrderFront(nil)
        } catch {
            let alert = NSAlert(); alert.messageText = "Your library is getting ready"
            alert.informativeText = "Open Photo Signal Indexer and index your first month. Then reopen Browse indexed photos to build its local snapshot. \(error.localizedDescription)"
            alert.runModal()
        }
    }
    package func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let expected = folder.appendingPathComponent("index.html").standardizedFileURL.path
        decisionHandler(action.request.url?.isFileURL == true && action.request.url?.standardizedFileURL.path == expected ? .allow : .cancel)
    }
    private func reply(_ result: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: result), let text = String(data: data, encoding: .utf8) else { return }
        web?.evaluateJavaScript("window.nativeAlbumResult(\(text));", completionHandler: nil)
    }
    package func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.frameInfo.isMainFrame, message.webView === web,
           message.webView?.url?.standardizedFileURL.path == folder.appendingPathComponent("index.html").standardizedFileURL.path,
           let body = message.body as? [String: Any], body["action"] as? String == "refreshViewer",
           let month = body["month"] as? String, month.range(of: #"^\d{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil,
           !searching, !creating, !refreshing {
            guard offlineTransfer == nil else { return }
            refreshing = true
            DispatchQueue.global(qos: .userInitiated).async {
                var success = false
                do {
                    let p = Process()
                    p.executableURL = CatalogScan.base.appendingPathComponent("benchmark-venv/bin/python")
                    p.arguments = [Bundle.main.url(forResource: "build_october_viewer", withExtension: "py")!.path, "--month", month]
                    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                    try p.run(); p.waitUntilExit(); success = p.terminationStatus == 0
                } catch { }
                let completed = success
                DispatchQueue.main.async {
                    self.refreshing = false
                    if completed, (try? self.readScope()) != nil {
                        self.web?.loadFileURL(self.folder.appendingPathComponent("index.html"), allowingReadAccessTo: self.folder)
                    } else { self.web?.evaluateJavaScript("window.nativeRefreshResult({error:'Could not rebuild this month. Check the local Python runtime and indexed results.'});", completionHandler: nil) }
                }
            }
            return
        }
        guard let payload = message.body as? [String: Any],
              (payload["generation"] as? String) == generation else { return }
        if message.frameInfo.isMainFrame, message.webView === web,
           message.webView?.url?.standardizedFileURL.path == folder.appendingPathComponent("index.html").standardizedFileURL.path,
           let body = message.body as? [String: Any], body["action"] as? String == "openTop25" {
            if let highlightsWindow { highlightsWindow.makeKeyAndOrderFront(nil); return }
            let target = CatalogScan.base.appendingPathComponent("top25-2026/index.html")
            guard FileManager.default.fileExists(atPath: target.path) else { return }
            let view = WKWebView(frame: .zero)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Photo Signal — Top 25 of 2026"; w.isReleasedWhenClosed = false
            w.contentView = view; highlightsWindow = w
            view.loadFileURL(target, allowingReadAccessTo: target.deletingLastPathComponent())
            w.center(); w.makeKeyAndOrderFront(nil); return
        }
        if message.frameInfo.isMainFrame, message.webView === web,
           message.webView?.url?.standardizedFileURL.path == folder.appendingPathComponent("index.html").standardizedFileURL.path,
           let body = message.body as? [String: Any], ["search", "dreamAlbum"].contains(body["action"] as? String ?? ""),
           let query = body["query"] as? String, !query.isEmpty, query.count <= 1000, !searching, !refreshing {
            searching = true
            let scope = displayedMonth ?? ""
            let mode = body["action"] as? String == "dreamAlbum" ? "album" : "search"
            guard approveTransfer(query: query, mode: mode) else { return }
            if let offlineTransfer { searching = false; offlineTransfer(mode); return }
            DispatchQueue.global(qos: .userInitiated).async {
                var response: [String: Any] = ["ok": false, "query": query, "error": "Search interpreter unavailable."]
                do {
                    let process = Process(), input = Pipe(), output = Pipe()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                    process.arguments = [Bundle.main.url(forResource: "interpret_search", withExtension: "py")!.path]
                    process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
                    try process.run()
                    input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: ["query": query, "mode": mode, "month": scope]))
                    try input.fileHandleForWriting.close()
                    let data = output.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
                    response = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? response
                    response["query"] = query
                    response["mode"] = mode
                } catch { }
                let result = response
                DispatchQueue.main.async {
                    self.searching = false
                    if let data = try? JSONSerialization.data(withJSONObject: result), let text = String(data: data, encoding: .utf8) {
                        self.web?.evaluateJavaScript("window.nativeSearchResult(\(text));", completionHandler: nil)
                    }
                }
            }
            return
        }
        if message.frameInfo.isMainFrame, message.webView === web,
           message.webView?.url?.standardizedFileURL.path == folder.appendingPathComponent("index.html").standardizedFileURL.path,
           let body = message.body as? [String: Any], body["action"] as? String == "curatePhotos",
           let query = body["query"] as? String, !query.isEmpty, query.count <= 1000,
           let ids = body["ids"] as? [String], !ids.isEmpty, ids.count <= 60,
           Set(ids).count == ids.count, Set(ids).isSubset(of: allowed),
           let limit = body["limit"] as? Int, (1...25).contains(limit), !searching, !refreshing {
            searching = true
            guard approveTransfer(query: query, mode: "curation", previews: ids.count),
                  let snapshot = generation, let digest = curationSHA256 else { return }
            if let offlineTransfer { searching = false; offlineTransfer("curation"); return }
            DispatchQueue.global(qos: .userInitiated).async {
                var response: [String: Any] = ["ok": false, "mode": "curation", "error": "Visual review unavailable. Your selection is unchanged."]
                do {
                    let process = Process(), input = Pipe(), output = Pipe()
                    process.executableURL = CatalogScan.base.appendingPathComponent("benchmark-venv/bin/python")
                    process.arguments = [Bundle.main.url(forResource: "curate_photos", withExtension: "py")!.path]
                    process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
                    try process.run()
                    input.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: ["query": query, "ids": ids, "limit": limit, "generation": snapshot, "curationSHA256": digest]))
                    try input.fileHandleForWriting.close()
                    let data = output.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
                    response = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? response
                } catch { }
                let result = response
                DispatchQueue.main.async {
                    self.searching = false
                    if let data = try? JSONSerialization.data(withJSONObject: result), let text = String(data: data, encoding: .utf8) {
                        self.web?.evaluateJavaScript("window.nativeCurationResult(\(text));", completionHandler: nil)
                    }
                }
            }
            return
        }
        guard offlineTransfer == nil, message.frameInfo.isMainFrame, message.webView === web,
              message.webView?.url?.standardizedFileURL.path == folder.appendingPathComponent("index.html").standardizedFileURL.path,
              let body = message.body as? [String: Any], body["action"] as? String == "createAlbum",
              let name = body["name"] as? String, let ids = body["ids"] as? [String],
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 100,
              !ids.isEmpty, ids.count <= allowed.count, Set(ids).count == ids.count, Set(ids).isSubset(of: allowed), !creating, !refreshing else {
            reply(["ok": false, "error": "Invalid album selection."]); return
        }
        guard let month = displayedMonth
        else { reply(["ok": false, "error": "Refresh the current month."]); return }
        creating = true
        Task { @MainActor in
            defer { creating = false }
            if let title = await AlbumCreation.review(month: month, ids: ids, proposed: name) {
                reply(["ok": true, "name": title, "count": ids.count])
            } else {
                reply(["ok": false, "error": "Album cancelled or unavailable. Check access and refresh the selection."])
            }
        }
    }
}

import PhotoSignalCore
import UniformTypeIdentifiers

extension OctoberViewer {
    @MainActor private func capturedState() async throws -> BrowserArchive {
        let expected = folder.appendingPathComponent("index.html").standardizedFileURL
        guard let web, !web.isLoading, !refreshing, web.url?.standardizedFileURL == expected else {
            throw CatalogIssue.missing
        }
        let archive = try await ViewerStorage.capture(web, expected: expected)
        guard !refreshing, self.web === web else { throw CatalogIssue.invalid }
        return archive
    }

    @MainActor private func transferMessage(_ text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
    }

    @MainActor func exportViewerState() {
        Task { @MainActor in
            do {
                let archive = try await capturedState()
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.json]
                panel.nameFieldStringValue = "Photo Signal Viewer Archive.json"
                panel.message = "Private data including identifiers, drafts and feedback. Choose a new local file."
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try archive.data.write(to: url, options: .withoutOverwriting)
                transferMessage("Viewer archive saved.")
            } catch {
                transferMessage("Open the original viewer with saved data and choose a new writable file.")
            }
        }
    }

    @MainActor func transferViewerState(fromFile: Bool) {
        Task { @MainActor in
            do {
                let archive: BrowserArchive
                if fromFile {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.json]
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 16 * 1024 * 1024 else {
                        throw CatalogIssue.invalid
                    }
                    archive = try BrowserArchive(Data(contentsOf: url))
                } else {
                    archive = try await capturedState()
                }
                let library = Library(base: CatalogScan.base)
                let preview = try await Task.detached { try library.reviewBrowser(archive) }.value
                let confirm = NSAlert()
                confirm.messageText = "Import \(preview.count) collections and selections?"
                confirm.informativeText = """
                \(preview.references) references, including \(preview.unavailable) unavailable. The old viewer saved identifiers without revisions. Available matches will use the current indexed versions.

                \(preview.archivedOnly) other entries will be archived only. The original viewer stays unchanged. No Photos or AI actions will run.
                """
                confirm.addButton(withTitle: "Cancel")
                confirm.addButton(withTitle: "Import")
                guard confirm.runModal() == .alertSecondButtonReturn else { return }
                let changed = try await Task.detached { try library.importBrowser(preview) }.value
                transferMessage(changed ? "Import saved. Open Library and choose Collections." : "This archive was already imported.")
            } catch {
                transferMessage("Could not import. Check the archive or open the original viewer with saved data.")
            }
        }
    }
}

package enum ViewerStorage {
    @MainActor package static func capture(_ web: WKWebView, expected: URL) async throws -> BrowserArchive {
        guard expected.isFileURL, expected.lastPathComponent == "index.html",
              !web.isLoading, web.url?.standardizedFileURL == expected else { throw CatalogIssue.unsafePath }
        let script = #"""
        (() => {
            const archive = Object.create(null);
            const allowed = /^photosignal-(october-viewer-v1|viewer-[0-9]{4}-(0[1-9]|1[0-2])-v2(-draft)?|top25-[0-9]{4}-v1|human-grades-v2|review-[a-zA-Z0-9_.-]{1,100})$/;
            for (let i = 0; i < localStorage.length; i++) {
                const key = localStorage.key(i);
                if (allowed.test(key)) archive[key] = localStorage.getItem(key);
            }
            return JSON.stringify(archive);
        })()
        """#
        guard let text = try await web.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient) as? String,
              web.url?.standardizedFileURL == expected, !web.isLoading else { throw CatalogIssue.invalid }
        return try BrowserArchive(Data(text.utf8))
    }

}
