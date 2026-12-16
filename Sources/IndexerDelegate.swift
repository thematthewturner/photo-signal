import Cocoa

final class IndexerDelegate: NSObject, NSApplicationDelegate {
    let coordinator = HistoryIndexer()
    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        coordinator.openViewer = {
            let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Photo Signal.app")
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
        coordinator.install()
        if !CommandLine.arguments.contains("--background") {
            DispatchQueue.main.async { self.coordinator.showPopover() }
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { coordinator.showPopover(); return true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        coordinator.prepareToQuit {
            DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@MainActor package func launchIndexer() {
    if CommandLine.arguments.contains("--offline-self-check") {
        Task {
            do {
                try await IndexerSelfCheck.run()
                print("Offline Indexer check passed. Two paused passes, zero attempts and no holds.")
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Offline Indexer check failed.\n".utf8))
                exit(1)
            }
        }
        dispatchMain()
    }
    let app = NSApplication.shared
    if CommandLine.arguments.contains("--offline-idle-check") {
        app.setActivationPolicy(.accessory)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions:0o700])
        } catch { exit(2) }
        let coordinator = HistoryIndexer(offlineRoot: root)
        coordinator.install()
        let duration = CommandLine.arguments.contains("--half-hour") ? 1820.0 : 2.0
        guard coordinator.idleCheckPassed else { exit(3) }
        print("Isolated Indexer paused")
        fflush(stdout)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            guard coordinator.idleCheckPassed else { exit(4) }
            do { try fm.removeItem(at: root) } catch { exit(5) }
            print("Isolated Indexer stayed paused")
            exit(0)
        }
        app.run()
        exit(6)
    }
    if CommandLine.arguments.contains("--preview-dashboard") {
        app.setActivationPolicy(.accessory)
        let display = IndexerDisplay()
        display.snapshot = IndexerSnapshot(phase: "Paused", month: "April 2025", scope: "Recent photos",
            message: "Paused. No photos are being sent. This preview uses sample data.",
            saved: 846, waiting: 82, unavailable: 9, uncertain: 3, failed: 0, total: 940,
            months: 18, gaps: 2, requests: 24, spent: 14.68, held: 0.13,
            details: "Offline preview. No Photos access, scheduling or network requests.")
        let preview = dashboardWindow(display: display, preview: true) { _ in }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "Demo"
        item.button?.image = NSImage(systemSymbolName: "photo.stack", accessibilityDescription: "Photo Signal preview")
        item.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.addItem(withTitle: "Quit Preview", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = app
        let panel = IndexerPopover(item: item, menu: menu, display: display, preview: true) { _ in
            preview.makeKeyAndOrderFront(nil)
            app.activate(ignoringOtherApps: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { panel.show() }
        if CommandLine.arguments.contains("--verify-popover") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                guard panel.verifyPreview() else { exit(3) }
                print("Offline menu bar popover rendered")
                exit(0)
            }
        }
        withExtendedLifetime(panel) { app.run() }
        return
    }
    let delegate = IndexerDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
