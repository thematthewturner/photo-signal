import AppKit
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

@MainActor private func dismiss(_ title: String, entering: String? = nil) {
    let timer = Timer(timeInterval: 0.05, repeats: false) { _ in
        MainActor.assumeIsolated {
            guard let window = NSApp.modalWindow, let content = window.contentView else {
                fatalError("Expected modal dialog")
            }
            let all = controls(content)
            if let entering {
                let field = all.compactMap { $0 as? NSTextField }.first { $0.isEditable }!
                field.stringValue = entering
            }
            let button = all.compactMap { $0 as? NSButton }.first { $0.title == title }!
            button.performClick(nil)
        }
    }
    RunLoop.main.add(timer, forMode: .modalPanel)
}

@MainActor func runWindowChecks(root: URL) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        do { try await exerciseLibrary(root: root) }
        catch { fatalError("Window exercise failed") }
        app.stop(nil)
        app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
    }
    app.run()
}

@MainActor private func exerciseLibrary(root: URL) async throws {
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
        for title in ["Best Picks…", "AI Search…", "Save Collection…", "Collections…", "Create Album…"] {
            let control = button(title)
            precondition(!control.isHiddenOrHasHiddenAncestor && !control.visibleRect.isEmpty, "Control hidden")
        }
    }
    query("absent")
    try await until("empty search") { grid.numberOfItems(inSection: 0) == 0 }
    try await until("empty state") { views.compactMap { $0 as? NSTextField }.contains { $0.stringValue.hasPrefix("No matching photos") } }
    query("blue")
    try await until("search") { grid.numberOfItems(inSection: 0) == 1 }
    grid.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
    dismiss("Cancel")
    button("AI Search…").performClick(nil)
    dismiss("Cancel")
    button("Best Picks…").performClick(nil)
    FileHandle.standardError.write(Data("Cancelled search and picks\n".utf8))
    dismiss("Cancel")
    let printButton = button("Print…")
    printButton.performClick(nil)
    precondition(!printButton.isEnabled)
    try await until("print cancellation") { printButton.isEnabled }
    dismiss("Save", entering: "Synthetic collection")
    button("Save Collection…").performClick(nil)
    let saved = try Library(base: root).collections()
    precondition(saved.count == 1 && saved.first?.title == "Synthetic collection")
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
    FileHandle.standardError.write(Data("Synthetic Library UI checks passed\n".utf8))
}
