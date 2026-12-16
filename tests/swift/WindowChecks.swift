import AppKit
import WebKit
import SwiftUI
import LegacyUI
import PhotoSignalCore

@MainActor private func controls(_ root: NSView) -> [NSView] {
    [root] + root.subviews.flatMap { controls($0) }
}

@MainActor private func until(_ label: String, _ condition: () -> Bool) async throws {
    for _ in 0..<250 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    fatalError("Timed out waiting for \(label)")
}

@discardableResult
@MainActor private func dismiss(_ title: String, entering: String? = nil, then next: String? = nil) -> Timer {
    let timer = Timer(timeInterval: 0.05, repeats: false) { _ in
        MainActor.assumeIsolated {
            guard let window = NSApp.modalWindow, let content = window.contentView else {
                fatalError("Expected modal dialog")
            }
            let all = controls(content)
            if let entering {
                let field = all.compactMap { $0 as? NSTextField }.first { $0.isEditable }!
                precondition(window.makeFirstResponder(field), "Could not focus dialog field")
                field.selectText(nil)
                if let editor = field.currentEditor() {
                    editor.string = entering
                    precondition(window.makeFirstResponder(nil), "Could not commit dialog field")
                } else {
                    field.stringValue = entering
                }
                precondition(field.stringValue == entering, "Dialog text was not committed")
            }
            let button = all.compactMap { $0 as? NSButton }.first { $0.title == title }!
            button.performClick(nil)
            if let next { dismiss(next) }
        }
    }
    RunLoop.main.add(timer, forMode: .modalPanel)
    return timer
}

@MainActor func runWindowChecks(root: URL, benchmark: Bool = false) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        do {
            if benchmark { try await measureGrid(root: root) }
            else {
                try await exerciseLibrary(root: root)
                try await exerciseTransferReview(root: root)
            }
        }
        catch { fatalError("Window exercise failed") }
        app.stop(nil)
        app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
    }
    app.run()
}

@MainActor private func exerciseFrameReview(root: URL) async throws {
    try await checkSingleRequest(root: root)
    let library = Library(base: root)
    let photos = try library.page(month: "2000-01", query: "", favorites: false)
    precondition(photos.count == 2)
    let editor = FrameReview(library: library, left: photos[0], right: photos[1])
    let window = NSWindow(contentViewController: NSHostingController(rootView: editor))
    window.makeKeyAndOrderFront(nil)
    defer { window.orderOut(nil) }
    try await until("frame comparison keyboard action") {
        if let choice = try? library.frameChoice(photos[0], photos[1]) { return choice == .tie }
        guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "t", charactersIgnoringModifiers: "t", isARepeat: false, keyCode: 17) else { return false }
        _ = window.performKeyEquivalent(with: key)
        return false
    }
    FileHandle.standardError.write(Data("Frame comparison tie saved\n".utf8))
}

@MainActor private func exerciseLibrary(root: URL) async throws {
    try await exerciseFrameReview(root: root.appendingPathComponent("comparison"))
    let timer = IndexerTimer()
    var ticks = 0
    timer.schedule(busy: true, watching: false, deadline: .distantPast) { ticks += 100 }
    precondition(timer.scheduled)
    timer.schedule(busy: false, watching: false, deadline: .distantPast) { ticks += 100 }
    precondition(!timer.scheduled)
    timer.schedule(busy: false, watching: true, deadline: .distantPast) { ticks += 1 }
    try await until("one watch deadline") { ticks == 1 }
    precondition(!timer.scheduled)
    timer.schedule(busy: false, watching: true, deadline: .distantPast) { ticks += 1 }
    timer.cancel()
    try await Task.sleep(for: .milliseconds(250))
    precondition(!timer.scheduled && ticks == 1)
    FileHandle.standardError.write(Data("Starting UI checks\n".utf8))
    let app = NSApplication.shared
    let controller = LibraryWindow(base: root)
    defer { withExtendedLifetime(controller) {} }
    controller.show()
    FileHandle.standardError.write(Data("Opened window\n".utf8))
    let window = app.windows.first { $0.title == "Photo Signal" }!
    defer { window.orderOut(nil) }
    let views = controls(window.contentView!)
    let grid = views.compactMap { $0 as? NSCollectionView }.first!
    let search = views.compactMap { $0 as? NSSearchField }.first!
    func button(_ title: String) -> NSButton {
        views.compactMap { $0 as? NSButton }.first { $0.title == title }!
    }
    func query(_ text: String) {
        search.stringValue = text
        search.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: search))
    }
    try await until("initial grid") { grid.numberOfItems(inSection: 0) == 1 }
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        window.appearance = NSAppearance(named: appearance)
        window.setContentSize(NSSize(width: 820, height: 540))
        window.contentView?.layoutSubtreeIfNeeded()
        for title in ["New Folder…", "New Tag…", "Folders & Tags", "Best Picks…", "AI Search…", "Save Collection…", "Collections…", "Create Album…"] {
            let control = button(title)
            precondition(!control.isHiddenOrHasHiddenAncestor && !control.visibleRect.isEmpty, "Control hidden")
        }
    }
    let profile = views.compactMap { $0 as? NSButton }.first { $0.toolTip == "Library profile" }!
    profile.performClick(nil)
    try await until("profile") { app.windows.contains { $0.isVisible && $0.title == "Photo Signal Profile" } }
    app.windows.first { $0.title == "Photo Signal Profile" }?.orderOut(nil)
    dismiss("Cancel")
    button("Filters…").performClick(nil)
    dismiss("Apply", entering: "Missing")
    button("Filters…").performClick(nil)
    try await until("local filters") {
        grid.numberOfItems(inSection: 0) == 0 && views.compactMap { $0 as? NSTextField }.contains {
            $0.stringValue.hasPrefix("No matching photos")
        }
    }
    dismiss("Reset Filters")
    button("Filters (1)…").performClick(nil)
    precondition(views.compactMap { $0 as? NSButton }.contains { $0.title == "Filters…" }, "Filter reset did not apply")
    try await until("reset filters") { grid.numberOfItems(inSection: 0) == 1 }
    query("absent")
    try await until("empty search") { grid.numberOfItems(inSection: 0) == 0 }
    try await until("empty state") { views.compactMap { $0 as? NSTextField }.contains { $0.stringValue.hasPrefix("No matching photos") } }
    query("blue")
    try await until("search") { grid.numberOfItems(inSection: 0) == 1 }
    grid.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
    controller.collectionView(grid, didSelectItemsAt: grid.selectionIndexPaths)
    precondition(views.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "blue" && !($0 is NSSearchField) })
    func key(_ target: NSWindow, _ value: String, _ code: UInt16, command: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: command ? .command : [],
                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                         context: nil, characters: value, charactersIgnoringModifiers: value,
                         isARepeat: false, keyCode: code)!
    }
    precondition(window.performKeyEquivalent(with: key(window, "f", 3, command: true)))
    precondition(search.currentEditor() != nil && search.accessibilityLabel() == "Search this month")
    precondition(window.makeFirstResponder(grid) && grid.accessibilityLabel() == "Photo grid")
    let tile = grid.item(at: IndexPath(item: 0, section: 0))!.view
    precondition(tile.accessibilityRole() == .image && tile.accessibilityLabel()?.contains("blue") == true)
    precondition(tile.accessibilityLabel()?.contains("Favorite") == true)
    for method in ["press", "space", "return"] {
        if method == "press" { precondition(tile.accessibilityPerformPress()) }
        else { grid.keyDown(with: method == "space" ? key(window, " ", 49) : key(window, "\r", 36)) }
        try await until("inspection sheet") { window.attachedSheet != nil }
        let sheet = window.attachedSheet!
        precondition(!tile.accessibilityPerformPress())
        precondition(sheet.performKeyEquivalent(with: key(sheet, "\u{1b}", 53)))
        try await until("keyboard focus restoration") { window.attachedSheet == nil && window.firstResponder === grid }
    }
    FileHandle.standardError.write(Data("Library keyboard and accessibility actions passed\n".utf8))
    let refresh = views.compactMap { $0 as? NSButton }.first { $0.toolTip == "Refresh library" }!
    let catalog = root.appendingPathComponent("catalog.sqlite")
    let offline = root.appendingPathComponent("offline.sqlite")
    let selection = grid.selectionIndexPaths
    try FileManager.default.moveItem(at: catalog, to: offline)
    refresh.performClick(nil)
    try await until("refresh failure") {
        views.compactMap { $0 as? NSTextField }.contains { $0.stringValue.hasPrefix("Refresh failed") }
    }
    precondition(grid.numberOfItems(inSection: 0) == 1 && grid.selectionIndexPaths == selection)
    try FileManager.default.moveItem(at: offline, to: catalog)
    precondition(window.performKeyEquivalent(with: key(window, "r", 15, command: true)))
    try await until("refresh recovery") {
        views.compactMap { $0 as? NSTextField }.contains { $0.stringValue.hasPrefix("1 photo") }
    }
    precondition(!selection.isEmpty && grid.selectionIndexPaths == selection && search.stringValue == "blue")
    for title in ["New Folder…", "New Tag…"] {
        dismiss("Create", entering: "Weekend")
        button(title).performClick(nil)
    }
    let groups = try Library(base: root).groups()
    precondition(groups.count == 2 && groups.allSatisfy { $0.count == 1 })
    try await until("inspector memberships") {
        views.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Weekend   ·   #Weekend" }
    }
    let rows = controls(window.contentView!).compactMap { $0 as? NSButton }.filter { $0.title == "Weekend" }
    precondition(rows.count == 2 && !rows[0].visibleRect.isEmpty)
    rows[0].performClick(nil)
    try await until("sidebar folder") { grid.numberOfItems(inSection: 0) == 1 }
    button("All in Month").performClick(nil)
    try await until("clear folder") { grid.numberOfItems(inSection: 0) == 1 }
    precondition(search.stringValue.isEmpty)
    query("blue")
    try await until("AI search scope") { grid.numberOfItems(inSection: 0) == 1 }
    grid.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
    let cancelSearch = dismiss("Cancel")
    button("AI Search…").performClick(nil)
    precondition(!cancelSearch.isValid, "Search confirmation was skipped")
    let cancelPicks = dismiss("Cancel")
    button("Best Picks…").performClick(nil)
    precondition(!cancelPicks.isValid, "Picks confirmation was skipped")
    FileHandle.standardError.write(Data("Cancelled search and picks\n".utf8))
    dismiss("Cancel")
    let printButton = button("Print…")
    printButton.performClick(nil)
    precondition(!printButton.isEnabled)
    try await until("print cancellation") { printButton.isEnabled }
    precondition(grid.selectionIndexPaths == [IndexPath(item: 0, section: 0)], "Selection lost before save")
    dismiss("Save", entering: "Synthetic collection")
    button("Save Collection…").performClick(nil)
    let saved = try Library(base: root).collections()
    precondition(saved.count == 1, "Expected one saved collection")
    precondition(saved.first?.title == "Synthetic collection", "Saved title changed")
    FileHandle.standardError.write(Data("Saved collection\n".utf8))
    dismiss("Open")
    button("Collections…").performClick(nil)
    try await until("collection") { search.stringValue.isEmpty && grid.numberOfItems(inSection: 0) == 1 }
    grid.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
    dismiss("Cancel")
    let album = button("Create Album…")
    album.performClick(nil)
    precondition(!album.isEnabled)
    try await until("album cancellation") { album.isEnabled }
    precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent("viewer-usage.sqlite").path))
    button("Highlights").performClick(nil)
    try await until("yearly highlights") { app.windows.contains { $0.title == "Photo Signal Highlights" && $0.isVisible } }
    let gallery = app.windows.first { $0.title == "Photo Signal Highlights" }!
    gallery.contentView?.layoutSubtreeIfNeeded()
    FileHandle.standardError.write(Data("Highlights window visible\n".utf8))
    try await Task.sleep(for: .milliseconds(300))
    gallery.orderOut(nil)
    try await checkPosition(root: root.appendingPathComponent("position"))
    try await checkHoldMenu(root: root.appendingPathComponent("review-fixture"))
    try await checkStorageBridge(root: root)
    FileHandle.standardError.write(Data("Synthetic Library UI checks passed\n".utf8))
}

@MainActor private func measureGrid(root: URL) async throws {
    let controller = LibraryWindow(base: root)
    defer { withExtendedLifetime(controller) {} }
    let start = DispatchTime.now().uptimeNanoseconds
    controller.show()
    let window = NSApp.windows.first { $0.title == "Photo Signal" }!
    defer { window.orderOut(nil) }
    let views = controls(window.contentView!)
    let grid = views.compactMap { $0 as? NSCollectionView }.first!
    let search = views.compactMap { $0 as? NSSearchField }.first!
    func elapsed(_ time: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - time) / 1e6
    }
    func decoded() async throws {
        let began = DispatchTime.now().uptimeNanoseconds
        while true {
            if grid.numberOfItems(inSection: 0) == 200,
               let item = grid.item(at: IndexPath(item: 0, section: 0)),
               item.view.subviews.contains(where: { $0.layer?.contents != nil && !($0 is NSTextField) }) {
                window.displayIfNeeded()
                CATransaction.flush()
                return
            }
            precondition(elapsed(began) < 5000, "No decoded thumbnail")
            try await Task.sleep(for: .milliseconds(1))
        }
    }
    try await decoded()
    if CommandLine.arguments.contains("--measure-launch") {
        print(DispatchTime.now().uptimeNanoseconds)
        return
    }
    if CommandLine.arguments.contains("--scroll") {
        try await measureScroll(grid, window: window)
        return
    }
    let first = elapsed(start)
    var broad = [Double](), selective = [Double]()
    for i in 0..<21 {
        for term in ["red","blue"] {
            let began = DispatchTime.now().uptimeNanoseconds
            search.stringValue = term
            search.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: search))
            try await decoded()
            let duration = elapsed(began)
            if i > 0 {
                if term == "blue" { broad.append(duration) } else { selective.append(duration) }
            }
        }
    }
    let hz = window.screen?.maximumFramesPerSecond ?? 0
    let summary = String(format: "Grid Hz %d first_ms %.2f selective_p95_ms %.2f broad_p95_ms %.2f\n",
                         hz, first, selective.sorted()[18], broad.sorted()[18])
    FileHandle.standardError.write(Data(summary.utf8))
}

@MainActor private func checkStorageBridge(root: URL) async throws {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let web = WKWebView(frame: .zero, configuration: config)
    let page = root.appendingPathComponent("index.html")
    try Data("<html><body>Fixture</body></html>".utf8).write(to: page)
    web.loadFileURL(page, allowingReadAccessTo: root)
    try await until("offline viewer page") { web.url != nil && !web.isLoading }
    _ = try await web.evaluateJavaScript("""
        localStorage.setItem("unrelated","excluded");
        localStorage.setItem("photosignal-viewer-2000-01-v2", JSON.stringify({ selected:["a"] }));
        localStorage.setItem("photosignal-viewer-2000-01-v2-draft","synthetic");
        """)
    let archive = try await ViewerStorage.capture(web, expected: page.standardizedFileURL)
    let state = try JSONDecoder().decode([String:String].self, from: archive.data)
    precondition(state.count == 2 && state["unrelated"] == nil)
    let review = try Library(base: root).reviewBrowser(archive)
    precondition(review.count == 1 && review.unavailable == 0 && review.archivedOnly == 1)
    do {
        _ = try await ViewerStorage.capture(web, expected: root.appendingPathComponent("wrong/index.html"))
        fatalError("Unexpected origin accepted")
    } catch CatalogIssue.unsafePath {}
    FileHandle.standardError.write(Data("Isolated browser archive bridge passed\n".utf8))
}

@MainActor private func checkHoldMenu(root: URL) async throws {
    let contract = IndexContract(prompt: Data("sample".utf8), schema: Data("fixture".utf8))
    do {
        let ledger = try IndexLedger(base: root, month: "2000-02", contract: contract)
        let input = IndexInput(asset: "sample", version: "1", preview: "hash", path: "unused", sample: "1")
        let id = try ledger.reserve(input) { true }
        try ledger.settle(id, usage: nil, classification: nil, seconds: 1)
    }
    let review = HoldReview(base: root)
    let before = try review.requests()
    precondition(before.count == 1 && !before[0].retained)
    // Simulate a coordinator resuming while the confirmation is on screen.
    var checks = 0
    let resumed = HoldReviewMenu(base: root, canReview: {
        checks += 1
        return checks < 3
    }, didRetain: { fatalError("Stale pause state accepted") })
    let resumedMenu = NSMenu()
    resumedMenu.addItem(resumed.item)
    let stale = dismiss("Review Selected…", then: "Keep Hold")
    resumedMenu.performActionForItem(at: 0)
    try await until("review invalidated on resume") { resumed.item.isEnabled }
    let unchanged = try review.requests()
    precondition(!stale.isValid && checks == 3 && unchanged == before)
    var decisions = 0
    let controller = HoldReviewMenu(base: root, canReview: { true }, didRetain: { decisions += 1 })
    defer { withExtendedLifetime(controller) {} }
    let menu = NSMenu()
    menu.addItem(controller.item)
    for choice in ["Cancel", "Keep Hold"] {
        let dialog = dismiss("Review Selected…", then: choice)
        menu.performActionForItem(at: 0)
        precondition(!controller.item.isEnabled && !controller.validateMenuItem(controller.item))
        try await until("held request review") { controller.item.isEnabled }
        precondition(!dialog.isValid)
        let after = try review.requests()
        if choice == "Cancel" {
            precondition(decisions == 0 && after == before)
        } else {
            precondition(decisions == 1 && after.count == 1 && after[0].retained)
            precondition(after[0].nanodollars == before[0].nanodollars)
        }
    }
    let close = dismiss("Close")
    menu.performActionForItem(at: 0)
    try await until("retained request list") { controller.item.isEnabled }
    precondition(!close.isValid && decisions == 1)
    FileHandle.standardError.write(Data("Paused Indexer review menu passed\n".utf8))
}

@MainActor private func checkPosition(root: URL) async throws {
    try benchmarkLibrary(root: root, seedOnly: true)
    let position = root.appendingPathComponent("library-position-v1.json")
    try Data("broken".utf8).write(to: position)
    func open() -> (LibraryWindow, NSWindow, NSCollectionView, NSSlider) {
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        let library = LibraryWindow(base: root)
        library.show()
        let window = NSApp.windows.first { $0.title == "Photo Signal" && !existing.contains(ObjectIdentifier($0)) }!
        let views = controls(window.contentView!)
        return (library, window, views.compactMap { $0 as? NSCollectionView }.first!,
                views.compactMap { $0 as? NSSlider }.first!)
    }
    let (first, window, grid, zoom) = open()
    defer { withExtendedLifetime(first) {} }
    try await until("first position page") { grid.numberOfItems(inSection: 0) >= 200 }
    precondition(zoom.doubleValue == 186)
    zoom.doubleValue = 240
    zoom.sendAction(zoom.action, to: zoom.target)
    grid.layoutSubtreeIfNeeded()
    grid.scrollToItems(at: [IndexPath(item: 195, section: 0)], scrollPosition: .top)
    try await until("second position page") { grid.numberOfItems(inSection: 0) >= 400 }
    let target = IndexPath(item: 300, section: 0)
    grid.scrollToItems(at: [target], scrollPosition: .top)
    try await until("position before close") { grid.indexPathsForVisibleItems().contains(target) }
    window.close()
    let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: position)) as! [String:Any]
    precondition(Set(saved.keys) == ["month","size","index"] && (saved["index"] as! Int) > 200)
    let later = root.appendingPathComponent("cloud-index/2000-02")
    try FileManager.default.createDirectory(at: later, withIntermediateDirectories: true)
    try Data().write(to: later.appendingPathComponent("run.sqlite"))
    let (second, restored, reopened, scale) = open()
    defer { restored.close(); withExtendedLifetime(second) {} }
    try await until("restore month and second page") { reopened.indexPathsForVisibleItems().contains(target) }
    precondition(scale.doubleValue == 240)
    FileHandle.standardError.write(Data("Library position restored across pages\n".utf8))
}

@MainActor private func exerciseTransferReview(root: URL) async throws {
    let fixture = root.appendingPathComponent("transfer-fixture")
    let directory = fixture.appendingPathComponent("published")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let generation = String(repeating: "a", count: 32)
    let scope: [String: Any] = ["generation": generation, "month": "2000-01", "ids": ["a", "b"],
                                "curationSHA256": String(repeating: "b", count: 64)]
    try JSONSerialization.data(withJSONObject: scope).write(to: directory.appendingPathComponent("scope.json"))
    let html = """
    <script>
    window.nativeSearchResult = window.nativeCurationResult = result => {
        document.title = result.ok ? 'unexpected' : result.mode + ':' + result.error;
    };
    </script>
    """
    try Data(html.utf8).write(to: directory.appendingPathComponent("index.html"))
    var transfers: [String] = []
    let viewer = OctoberViewer(fixture: fixture) { transfers.append($0) }
    viewer.show()
    let web = viewer.web!
    defer {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "photoSignal")
        web.window?.close()
    }
    try await until("transfer fixture") { web.url != nil && !web.isLoading }
    for (action, mode) in [("search","search"), ("dreamAlbum","album"), ("curatePhotos","curation")] {
        let script = """
        window.webkit.messageHandlers.photoSignal.postMessage({
            generation:'\(generation)', action:'\(action)', query:'Synthetic', ids:['a','b'], limit:1
        }); true
        """
        let before = transfers
        dismiss("Cancel")
        _ = try await web.evaluateJavaScript(script)
        try await until("cancellation callback") { web.title == mode + ":Cancelled. Nothing sent." }
        precondition(transfers == before)
        dismiss("Send")
        _ = try await web.evaluateJavaScript(script)
        try await until("offline approval") { transfers == before + [mode] }
    }
    FileHandle.standardError.write(Data("WebKit transfer dialogs passed offline\n".utf8))
}
