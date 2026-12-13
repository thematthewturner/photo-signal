import AppKit
import PhotoSignalCore

@MainActor
enum PickReview {
    static func request(photos: [Photo], month: String) -> VisualReview? {
        let setup = NSAlert()
        setup.messageText = "Choose best photos"
        setup.informativeText = "Describe what to look for in these \(photos.count) photos."
        let prompt = NSTextField(string: "Choose a varied set with strong composition and natural expressions.")
        prompt.widthAnchor.constraint(equalToConstant: 400).isActive = true
        let limit = NSPopUpButton()
        limit.addItems(withTitles: (1...min(25, photos.count)).map { "Up to \($0)" })
        limit.selectItem(at: min(10, photos.count) - 1)
        let controls = NSStackView(views: [prompt, limit])
        controls.orientation = .vertical
        controls.frame.size = controls.fittingSize
        setup.accessoryView = controls
        setup.addButton(withTitle: "Review Request")
        setup.addButton(withTitle: "Cancel")
        guard setup.runModal() == .alertFirstButtonReturn else { return nil }
        guard let request = try? VisualReview(photos: photos, month: month, prompt: prompt.stringValue,
                                              limit: limit.indexOfSelectedItem + 1) else {
            let warning = NSAlert()
            warning.messageText = "Use a prompt between 1 and 500 characters."
            warning.runModal()
            return nil
        }
        let confirm = NSAlert()
        confirm.messageText = "Send \(photos.count) previews to Fireworks?"
        confirm.informativeText = """
        GLM 5.3 Flash · \(month) · \(limit.titleOfSelectedItem ?? "") picks
        Estimated USD \(String(format: "$%.5f", request.estimate)) using 1,024 input tokens per preview and the full output allowance. Actual billing may vary.

        Only this prompt, instructions and metadata-free previews up to 384 pixels are sent. Typed text and visible details may identify people.

        “\(prompt.stringValue)”
        """
        confirm.addButton(withTitle: "Cancel")
        confirm.addButton(withTitle: "Send Once")
        return confirm.runModal() == .alertSecondButtonReturn ? request : nil
    }

    static func review(_ picks: [VisualReview.Pick], library: Library, month: String) -> Set<String>? {
        let alert = NSAlert()
        alert.messageText = "Review suggested picks"
        alert.informativeText = "Uncheck any suggestions to drop them. Apply replaces the current selection. You can adjust it in the grid before saving."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: min(360, picks.count * 96)))
        scroll.hasVerticalScroller = true
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 430, height: picks.count * 96))
        var checks = [NSButton]()
        for (i, pick) in picks.enumerated() {
            let y = CGFloat((picks.count - i - 1) * 96)
            let check = NSButton(checkboxWithTitle: "", target: nil, action: nil)
            check.setAccessibilityLabel("Keep pick \(i + 1)")
            check.frame = NSRect(x: 0, y: y + 36, width: 24, height: 24)
            check.state = .on
            checks.append(check)
            let image = NSImageView(frame: NSRect(x: 26, y: y + 4, width: 88, height: 88))
            guard let cg = try? library.thumbnail(pick.photo, month: month, size: 176) else { return nil }
            image.image = NSImage(cgImage: cg, size: .zero)
            let reason = NSTextField(wrappingLabelWithString: pick.reason)
            reason.frame = NSRect(x: 124, y: y + 4, width: 302, height: 88)
            reason.toolTip = pick.reason
            document.addSubview(check)
            document.addSubview(image)
            document.addSubview(reason)
        }
        scroll.documentView = document
        document.scroll(NSPoint(x: 0, y: document.frame.height))
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Apply Selection")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return Set(zip(picks, checks).compactMap { $1.state == .on ? $0.photo.id : nil })
    }
}
