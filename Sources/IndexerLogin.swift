import AppKit
import ServiceManagement

/// Owned by the standalone indexer. Registration never changes indexing consent.
@MainActor
final class IndexerLogin: NSObject {
    private let service = SMAppService.mainApp
    let menuItem = NSMenuItem(title: "Open at Login", action: nil, keyEquivalent: "")

    override init() {
        super.init()
        menuItem.target = self
        menuItem.action = #selector(toggle)
        sync()
    }

    func sync() {
        menuItem.state = service.status == .enabled ? .on : .off
        menuItem.title = service.status == .requiresApproval ? "Review Login Permission…" : "Open at Login"
    }

    @objc private func toggle() {
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        let oldLauncher = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/local.photosignal.indexer.plist")
        if service.status != .enabled, FileManager.default.fileExists(atPath: oldLauncher.path) {
            show("The previous login item is still installed. Remove it before registering this copy to avoid two launchers.")
            return
        }
        Task { @MainActor in
            do {
                if service.status == .enabled { try await service.unregister() }
                else { try service.register() }
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } catch { show("macOS could not change the login item. Check Login Items in System Settings.") }
            sync()
        }
    }

    private func show(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Photo Signal Indexer"
        alert.informativeText = message
        alert.runModal()
    }
}
