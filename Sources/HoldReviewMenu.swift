import AppKit
import PhotoSignalCore

@MainActor
package final class HoldReviewMenu: NSObject, NSMenuItemValidation {
    package let item = NSMenuItem(title: "Review held requests…", action: nil, keyEquivalent: "")
    private let base: URL
    private let canReview: () -> Bool
    private let didRetain: () -> Void
    private var reviewing = false

    package init(base: URL, canReview: @escaping () -> Bool, didRetain: @escaping () -> Void) {
        self.base = base
        self.canReview = canReview
        self.didRetain = didRetain
        super.init()
        item.target = self
        item.action = #selector(reviewHolds(_:))
    }

    package func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { !reviewing }

    @objc private func reviewHolds(_ item: NSMenuItem) {
        guard !reviewing else { return }
        NSApp.activate(ignoringOtherApps: true)
        guard canReview() else {
            let alert = NSAlert()
            alert.messageText = "Pause indexing and wait for the active request to finish before review."
            alert.runModal()
            return
        }
        reviewing = true
        item.isEnabled = false
        let review = HoldReview(base: base)
        Task {
            defer { reviewing = false; item.isEnabled = true }
            do {
                let requests = try await Task.detached { try review.requests() }.value
                guard canReview() else { return }
                let panel = NSAlert()
                let pending = requests.filter { !$0.retained }
                panel.messageText = "\(pending.count) awaiting review · \(requests.count) held"
                panel.informativeText = "A missing response may still have been billed. Keeping a hold counts it against the $35 cap indefinitely and leaves the photo blocked from automatic retry."
                let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 380, height: 28))
                for request in pending + requests.filter({ $0.retained }) {
                    let amount = String(format: "$%.9f", Double(request.nanodollars) / 1e9)
                    let state = request.retained ? "Kept" : "Unreviewed"
                    picker.addItem(withTitle: "\(request.month) · #\(request.number) · \(amount) · \(state)")
                }
                if !requests.isEmpty { panel.accessoryView = picker }
                panel.addButton(withTitle: "Close")
                if !pending.isEmpty { panel.addButton(withTitle: "Review Selected…") }
                guard panel.runModal() == .alertSecondButtonReturn,
                      pending.indices.contains(picker.indexOfSelectedItem) else { return }
                let selected = pending[picker.indexOfSelectedItem]
                let confirm = NSAlert()
                confirm.messageText = "Keep hold for \(selected.month) request #\(selected.number)?"
                confirm.informativeText = "Mark this request reviewed. The reservation stays in place. No request will be sent."
                confirm.addButton(withTitle: "Cancel")
                confirm.addButton(withTitle: "Keep Hold")
                guard confirm.runModal() == .alertSecondButtonReturn, canReview() else { return }
                try await Task.detached { try review.retain(selected, confirmed: true) }.value
                didRetain()
            } catch {
                let alert = NSAlert()
                alert.messageText = "Could not verify the held requests. Check the ledgers and try again while paused."
                alert.runModal()
            }
        }
    }
}
