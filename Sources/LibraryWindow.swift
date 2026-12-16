import AppKit
import SwiftUI
import PhotoSignalCore

private final class LibraryPanel: NSWindow {
    var focusSearch: (() -> Void)?
    var refreshLibrary: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, event.type == .keyDown,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "f": focusSearch?(); return true
            case "r": if !event.isARepeat { refreshLibrary?() }; return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private final class PhotoTile: NSView {
    var inspect: (() -> Bool)?
    override func accessibilityPerformPress() -> Bool { inspect?() ?? false }
}

private final class PhotoCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("Photo")
    let image = NSView()
    let badge = NSTextField(labelWithString: "")
    var operation: Operation?
    var token = UUID()

    override func loadView() {
        view = PhotoTile()
        view.wantsLayer = true
        view.layer?.cornerRadius = 7
        view.layer?.masksToBounds = true
        view.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        image.wantsLayer = true
        image.layer?.contentsGravity = .resizeAspectFill
        image.setAccessibilityElement(false)
        badge.setAccessibilityElement(false)
        badge.font = .systemFont(ofSize: 15, weight: .medium)
        badge.textColor = .white
        badge.shadow = NSShadow()
        for child in [image, badge] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            image.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            image.topAnchor.constraint(equalTo: view.topAnchor),
            image.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            badge.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 9),
            badge.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8)
        ])
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
    }

    override var isSelected: Bool {
        didSet {
            view.setAccessibilitySelected(isSelected)
            view.layer?.borderColor = NSColor.controlAccentColor.cgColor
            view.layer?.borderWidth = isSelected ? 4 : 0
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        operation?.cancel()
        token = UUID()
        image.layer?.contents = nil
        badge.stringValue = ""
        (view as? PhotoTile)?.inspect = nil
        view.setAccessibilityLabel(nil)
        view.setAccessibilitySelected(false)
    }
}

private final class GroupList: NSView {
    override var isFlipped: Bool { true }
}

private final class GroupButton: NSButton {
    var group: PhotoGroup?
}

private final class PhotoGrid: NSCollectionView {
    var openDetail: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if [36, 49, 76].contains(event.keyCode) { openDetail?() }
        else { super.keyDown(with: event) }
    }
}

@MainActor
package final class LibraryWindow: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate, NSSearchFieldDelegate {
    private let window = LibraryPanel(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 820),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    private let library: Library
    private let base: URL
    private var highlightsWindow: NSWindow?
    private var profileWindow: NSWindow?

    @objc private func showLocalProfile(_ sender: NSButton) {
        sender.isEnabled = false
        status.stringValue = "Reading local catalog…"
        Task { [base] in
            defer { sender.isEnabled = true }
            do {
                let profile = try await Task.detached(priority: .userInitiated) {
                    try LibraryProfile(base: base)
                }.value
                let panel = profileWindow ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 510, height: 620),
                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                panel.contentView = NSHostingView(rootView: LibraryProfileView(profile: profile))
                panel.title = "Photo Signal Profile"
                panel.appearance = window.appearance
                panel.isReleasedWhenClosed = false
                if profileWindow == nil { panel.center() }
                profileWindow = panel
                panel.makeKeyAndOrderFront(nil)
                status.stringValue = "Local profile ready."
            } catch { status.stringValue = "Could not read this catalog’s profile." }
        }
    }
    private let grid = PhotoGrid()
    private let layout = NSCollectionViewFlowLayout()
    private let search = NSSearchField()
    private let monthPicker = NSPopUpButton()
    private let favorites = NSButton(checkboxWithTitle: "Favorites", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private let loading = NSProgressIndicator()
    private let cache = NSCache<NSString, NSImage>()
    private let queue = OperationQueue()
    private var photos = [Photo]()
    private var reasons = [String:String]()
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var more = false
    private var month = ""

    private struct Position: Codable, Equatable {
        var month = ""
        var index = 0
        var size = 186.0
    }
    private var position = Position()
    private var restoring: Int?
    private var showingCollection = false
    private var browsingMonth = false
    private var positionURL: URL { base.appendingPathComponent("library-position-v1.json") }

    private func restorePreferences() {
        guard let attributes = try? positionURL.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              attributes.isSymbolicLink == false, attributes.isRegularFile == true,
              let length = attributes.fileSize, length <= 1024,
              let bytes = try? Data(contentsOf: positionURL),
              let saved = try? JSONDecoder().decode(Position.self, from: bytes),
              (110...320).contains(saved.size), (0...1_000_000).contains(saved.index),
              saved.month.count == 7 else { return }
        position = saved
    }

    @objc private func rememberPosition() {
        guard browsingMonth, restoring == nil, !photos.isEmpty,
              let first = grid.indexPathsForVisibleItems().filter({ path in
                  guard let item = grid.item(at: path) else { return false }
                  return item.view.frame.intersects(grid.visibleRect)
              }).map(\.item).min() else { return }
        let current = Position(month: month, index: first, size: layout.itemSize.width)
        guard current != position else { return }
        do {
            try JSONEncoder().encode(current).write(to: positionURL, options: .atomic)
            position = current
        } catch { status.stringValue = "Could not save the Library position." }
    }
    private let inspectorPreview = NSImageView()
    private let inspectorCaption = NSTextField(wrappingLabelWithString: "Select a photo to see its caption.")
    private let inspectorInfo = NSTextField(labelWithString: "No selection")
    private var inspection: Task<Void, Never>?

    private let filterButton = NSButton(title: "Filters…", target: nil, action: nil)
    private var filters = LibraryFilters() {
        didSet {
            filterButton.title = filters.count == 0 ? "Filters…" : "Filters (\(filters.count))…"
            filterButton.contentTintColor = filters.count == 0 ? nil : .systemTeal
        }
    }

    @objc private func editFilters() {
        let panel = NSAlert()
        panel.messageText = "Filter this month"
        panel.informativeText = "Match all selected filters. Names and camera models stay on this Mac. People matches confirmed names and imported Apple Photos labels."
        let kind = NSPopUpButton()
        let shape = NSPopUpButton()
        let kinds = LibraryFilters.Kind.allCases
        let shapes = LibraryFilters.Shape.allCases
        kind.addItems(withTitles: kinds.map { $0.rawValue.capitalized })
        shape.addItems(withTitles: shapes.map { $0.rawValue.capitalized })
        kind.selectItem(at: kinds.firstIndex(of: filters.kind)!)
        shape.selectItem(at: shapes.firstIndex(of: filters.shape)!)
        let person = NSTextField(string: filters.person)
        let camera = NSTextField(string: filters.camera)
        person.placeholderString = "Exact name"
        camera.placeholderString = "Exact camera model"
        let fields: [(String, NSControl)] = [("Image type", kind), ("Orientation", shape),
                                            ("Person", person), ("Camera", camera)]
        let form = NSGridView(views: fields.map { title, field -> [NSView] in
            field.setAccessibilityLabel(title)
            field.widthAnchor.constraint(equalToConstant: 210).isActive = true
            return [NSTextField(labelWithString: title), field]
        })
        form.rowSpacing = 10
        form.rowAlignment = .firstBaseline
        form.layoutSubtreeIfNeeded()
        form.setFrameSize(form.fittingSize)
        panel.accessoryView = form
        panel.addButton(withTitle: "Apply")
        panel.addButton(withTitle: "Cancel")
        panel.addButton(withTitle: "Reset Filters")
        let response = panel.runModal()
        var next = LibraryFilters()
        if response == .alertFirstButtonReturn {
            next.kind = kinds[kind.indexOfSelectedItem]
            next.shape = shapes[shape.indexOfSelectedItem]
            next.person = person.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            next.camera = camera.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard next.person.count <= 200, next.camera.count <= 200 else {
                status.stringValue = "Use up to 200 characters per filter."
                return
            }
        } else if response != .alertThirdButtonReturn { return }
        filters = next
        reload()
    }

    @objc private func showAll() {
        filters = LibraryFilters()
        favorites.state = .off
        search.stringValue = ""
        filterGroup(NSMenuItem())
    }

    package func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        inspectSelection()
    }

    package func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        inspectSelection()
    }

    private func inspectSelection() {
        inspection?.cancel()
        membership.stringValue = ""
        membership.toolTip = nil
        inspectorPreview.image = nil
        let selection = selectedPhotos
        guard selection.count == 1, let photo = selection.first else {
            inspectorInfo.stringValue = selection.isEmpty ? "No selection" : "\(selection.count) selected"
            inspectorCaption.stringValue = selection.isEmpty ? "Select a photo to see its caption." : "Use Folders & Tags to organize this selection."
            return
        }
        inspectorInfo.stringValue = "\(photo.date.prefix(10))  ·  \(photo.width) × \(photo.height)"
        inspectorCaption.stringValue = photo.caption.isEmpty ? "No caption available." : photo.caption
        inspection = Task { [library] in
            let image = await Task.detached { try? library.displayThumbnail(photo, month: photo.month, size: 480) }.value
            guard !Task.isCancelled else { return }
            if let image { inspectorPreview.image = NSImage(cgImage: image, size: .zero) }
            let names = await Task.detached { try? library.memberships(of: photo) }.value
            guard !Task.isCancelled else { return }
            membership.stringValue = names?.joined(separator: "   ·   ") ?? "Groups unavailable"
            membership.toolTip = names?.joined(separator: "\n")
        }
    }

    private let groupList = GroupList()
    private let membership = NSTextField(wrappingLabelWithString: "")

    @objc private func browseGroup(_ sender: GroupButton) {
        let item = NSMenuItem()
        item.representedObject = sender.group
        filterGroup(item)
    }

    private func refreshGroups() {
        do {
            let groups = try library.groups()
            for view in groupList.subviews { view.removeFromSuperview() }
            groupList.setFrameSize(NSSize(width: 142, height: max(26, CGFloat(groups.count * 27))))
            for (index, group) in groups.enumerated() {
                let button = GroupButton(title: group.name, target: self, action: #selector(browseGroup(_:)))
                button.group = group
                button.frame = NSRect(x: 0, y: index * 27, width: 141, height: 26)
                button.isBordered = false
                button.alignment = .left
                button.image = NSImage(systemSymbolName: group.tag ? "tag.fill" : "folder.fill", accessibilityDescription: nil)
                button.imagePosition = .imageLeading
                button.font = .systemFont(ofSize: 12, weight: .medium)
                button.cell?.lineBreakMode = .byTruncatingTail
                button.toolTip = "\(group.name) · \(group.count) across all months"
                button.setAccessibilityLabel((group.tag ? "Tag " : "Folder ") + group.name)
                groupList.addSubview(button)
            }
            highlightGroup()
        } catch { status.stringValue = "Could not read folders and tags." }
    }

    private func highlightGroup() {
        for case let button as GroupButton in groupList.subviews {
            let active = button.group?.id == groupFilter?.id
            button.contentTintColor = active ? .systemTeal : .secondaryLabelColor
            button.setAccessibilitySelected(active)
        }
    }

    private var groupFilter: PhotoGroup? { didSet { highlightGroup() } }
    private let organize = NSButton(title: "Folders & Tags", target: nil, action: nil)

    @objc private func organizePhotos() {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ group: PhotoGroup? = nil) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = group
        }
        add("New Folder…", #selector(createFolder))
        add("New Tag…", #selector(createTag))
        if groupFilter != nil { add("Clear Filter", #selector(filterGroup(_:))) }
        do {
            for group in try library.groups() {
                let title = (group.tag ? "# " : "Folder · ") + group.name
                menu.addItem(.separator())
                add("Show " + title + " (\(group.count) total)", #selector(filterGroup(_:)), group)
                if !selectedPhotos.isEmpty {
                    add("Add Selection to " + title, #selector(addGroup(_:)), group)
                    add("Remove Selection from " + title, #selector(removeGroup(_:)), group)
                }
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: organize.bounds.height), in: organize)
        } catch { status.stringValue = "Could not load folders and tags." }
    }

    @objc private func filterGroup(_ sender: NSMenuItem) {
        groupFilter = sender.representedObject as? PhotoGroup
        organize.title = groupFilter.map { ($0.tag ? "# " : "Folder · ") + String($0.name.prefix(16)) } ?? "Folders & Tags"
        reload()
    }

    @objc private func addGroup(_ sender: NSMenuItem) { editGroup(sender, remove: false) }
    @objc private func removeGroup(_ sender: NSMenuItem) { editGroup(sender, remove: true) }

    private func editGroup(_ sender: NSMenuItem, remove: Bool) {
        guard let group = sender.representedObject as? PhotoGroup else { return }
        do {
            try library.updateGroup(group, photos: selectedPhotos, remove: remove)
            refreshGroups()
            inspectSelection()
            if remove && group.id == groupFilter?.id { reload() }
            else { status.stringValue = "Updated " + group.name }
        } catch { status.stringValue = "Could not update " + group.name }
    }

    @objc private func createFolder() { createGroup(tag: false) }
    @objc private func createTag() { createGroup(tag: true) }

    private func createGroup(tag: Bool) {
        let selected = selectedPhotos
        let alert = NSAlert()
        alert.messageText = tag ? "New Tag" : "New Folder"
        alert.informativeText = "Includes \(selected.count) selected photos. Saved locally in Photo Signal. Originals stay in Apple Photos."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 310, height: 26))
        field.placeholderString = tag ? "Tag name" : "Folder name"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try library.createGroup(field.stringValue, tag: tag, photos: selected)
            refreshGroups()
            inspectSelection()
            status.stringValue = "Created " + field.stringValue
        } catch { status.stringValue = "Could not save. Use a unique name of 1–100 characters." }
    }



    override convenience init() { self.init(base: CatalogScan.base) }

    package init(base: URL, reviewOnly: Bool = false) {
        self.base = base
        library = Library(base: base)
        super.init()
        restorePreferences()
        cache.totalCostLimit = 64 * 1024 * 1024
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        window.title = "Photo Signal"
        window.minSize = NSSize(width: 820, height: 540)
        window.isReleasedWhenClosed = false
        window.center()
        let heading = NSButton(title: "Highlights", target: self, action: #selector(openHighlights))
        heading.toolTip = "Yearly picks and keeper ratings"
        monthPicker.target = self
        monthPicker.action = #selector(reload)
        monthPicker.setAccessibilityLabel("Indexed month")
        favorites.target = self
        favorites.action = #selector(reload)
        search.placeholderString = "Search this month"
        search.delegate = self
        search.setAccessibilityLabel("Search this month")
        search.toolTip = "Search this month (⌘F)"
        window.focusSearch = { [weak self] in self?.search.selectText(nil) }
        window.refreshLibrary = { [weak self] in self?.refreshMonths() }
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 190).isActive = true
        let refresh = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh library")!,
                               target: self, action: #selector(refreshMonths))
        refresh.toolTip = "Refresh library"
        refresh.setAccessibilityLabel("Refresh library")
        refresh.setAccessibilityHelp("Press Command R to refresh the current month.")
        let zoom = NSSlider(value: position.size, minValue: 110, maxValue: 320, target: self, action: #selector(resize(_:)))
        zoom.setAccessibilityLabel("Thumbnail size")
        zoom.widthAnchor.constraint(equalToConstant: 96).isActive = true
        let printButton = NSButton(title: "Print…", target: self, action: #selector(reviewPrints))
        organize.target = self
        organize.action = #selector(organizePhotos)
        organize.setAccessibilityLabel("Folders and tags")
        let bar = NSStackView()
        bar.spacing = 8
        loading.style = .spinning
        loading.controlSize = .small
        loading.isDisplayedWhenStopped = false
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        let save = NSButton(title: "Save Collection…", target: self, action: #selector(saveCollection))
        let browse = NSButton(title: "Collections…", target: self, action: #selector(browseCollections))
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let album = NSButton(title: "Create Album…", target: self, action: #selector(createAlbum))
        let ai = NSButton(title: "AI Search…", target: self, action: #selector(interpretSearch))
        let picks = NSButton(title: "Best Picks…", target: self, action: #selector(chooseBest))
        let footer = NSStackView(views: [loading, status, NSView()])
        if reviewOnly {
            window.title = "Photo Signal · Private Library"
            for button in [heading, printButton, ai, picks, album] {
                button.isEnabled = false
                button.toolTip = "Unavailable in the private preview"
            }
        }
        grid.collectionViewLayout = layout
        layout.itemSize = NSSize(width: position.size, height: position.size)
        layout.minimumInteritemSpacing = 5
        layout.minimumLineSpacing = 5
        layout.sectionInset = NSEdgeInsets(top: 8, left: 20, bottom: 12, right: 20)
        grid.register(PhotoCell.self, forItemWithIdentifier: PhotoCell.identifier)
        grid.setAccessibilityLabel("Photo grid")
        grid.setAccessibilityHelp("Use arrow keys to navigate. Press Space or Return to inspect the selected photo.")
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.dataSource = self
        grid.delegate = self
        grid.backgroundColors = [.windowBackgroundColor]
        grid.openDetail = { [weak self] in self?.openDetail() }
        let click = NSClickGestureRecognizer(target: self, action: #selector(openDetail))
        click.numberOfClicksRequired = 2
        grid.addGestureRecognizer(click)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = grid
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(rememberPosition), name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        notifications.addObserver(self, selector: #selector(rememberPosition), name: NSWindow.willCloseNotification, object: window)
        notifications.addObserver(self, selector: #selector(rememberPosition), name: NSApplication.willTerminateNotification, object: NSApp)
        let root = window.contentView!
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(srgbRed: 0.085, green: 0.09, blue: 0.106, alpha: 1)
        let surface = NSColor(srgbRed: 0.126, green: 0.132, blue: 0.155, alpha: 1)
        let accent = NSColor(srgbRed: 0.60, green: 0.81, blue: 1, alpha: 1)
        func label(_ title: String, _ size: CGFloat, _ color: NSColor) -> NSTextField {
            let text = NSTextField(labelWithString: title)
            text.font = .systemFont(ofSize: size, weight: .semibold)
            text.textColor = color
            return text
        }
        func style(_ button: NSButton, _ icon: String, _ tint: NSColor = .labelColor) -> NSButton {
            button.isBordered = false
            button.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.contentTintColor = tint
            button.font = .systemFont(ofSize: 13, weight: .medium)
            button.alignment = .left
            button.heightAnchor.constraint(equalToConstant: 25).isActive = true
            return button
        }
        func rail(_ views: [NSView], width: CGFloat) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 7
            stack.edgeInsets = NSEdgeInsets(top: 18, left: 16, bottom: 14, right: 16)
            stack.wantsLayer = true
            stack.layer?.backgroundColor = surface.cgColor
            stack.widthAnchor.constraint(equalToConstant: width).isActive = true
            return stack
        }
        let newFolder = NSButton(title: "New Folder…", target: self, action: #selector(createFolder))
        let newTag = NSButton(title: "New Tag…", target: self, action: #selector(createTag))
        let all = NSButton(title: "All in Month", target: self, action: #selector(showAll))
        let groupScroll = NSScrollView()
        groupScroll.documentView = groupList
        groupScroll.hasVerticalScroller = true
        groupScroll.autohidesScrollers = true
        groupScroll.drawsBackground = false
        groupScroll.widthAnchor.constraint(equalToConstant: 150).isActive = true
        groupScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        groupScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        let sidebar = rail([
            label("Photo Signal", 20, .white), label("L I B R A R Y", 10, accent),
            monthPicker, style(all, "square.grid.2x2"), favorites,
            style(heading, "sparkles.rectangle.stack"), style(browse, "rectangle.stack"),
            label("O R G A N I Z E", 10, accent),
            style(newFolder, "folder.badge.plus"), style(newTag, "tag"),
            style(organize, "line.3.horizontal.decrease.circle", accent),
            groupScroll, style(save, "plus.square.on.square"), style(album, "photo.on.rectangle"),
            style(printButton, "printer")
        ], width: 182)
        for button in [organize, save, browse, album] {
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 150).isActive = true
        }
        sidebar.setCustomSpacing(22, after: sidebar.arrangedSubviews[0])
        sidebar.setCustomSpacing(17, after: browse)
        inspectorPreview.imageScaling = .scaleProportionallyUpOrDown
        inspectorPreview.wantsLayer = true
        inspectorPreview.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.3).cgColor
        inspectorPreview.layer?.cornerRadius = 6
        inspectorPreview.layer?.masksToBounds = true
        inspectorPreview.widthAnchor.constraint(equalToConstant: 184).isActive = true
        inspectorPreview.heightAnchor.constraint(equalToConstant: 152).isActive = true
        inspectorCaption.font = .systemFont(ofSize: 13)
        inspectorCaption.textColor = .secondaryLabelColor
        inspectorCaption.maximumNumberOfLines = 7
        inspectorCaption.widthAnchor.constraint(equalToConstant: 184).isActive = true
        inspectorInfo.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        inspectorInfo.textColor = .secondaryLabelColor
        membership.font = .systemFont(ofSize: 12, weight: .medium)
        membership.textColor = accent
        membership.maximumNumberOfLines = 2
        membership.widthAnchor.constraint(equalToConstant: 184).isActive = true
        let inspector = rail([label("Inspector", 16, .white), inspectorPreview, inspectorInfo,
                              label("✦  AI CAPTION", 11, accent), inspectorCaption, membership, NSView(),
                              style(ai, "sparkle.magnifyingglass", accent), style(picks, "wand.and.stars", accent)], width: 216)
        inspector.setCustomSpacing(15, after: inspectorInfo)
        bar.addArrangedSubview(search)
        filterButton.target = self
        filterButton.action = #selector(editFilters)
        bar.addArrangedSubview(filterButton)
        let profile = NSButton(image: NSImage(systemSymbolName: "chart.bar", accessibilityDescription: "Library profile")!,
                               target: self, action: #selector(showLocalProfile(_:)))
        profile.toolTip = "Library profile"
        bar.addArrangedSubview(profile)
        bar.addArrangedSubview(refresh)
        footer.addArrangedSubview(zoom)
        grid.backgroundColors = [window.backgroundColor!]
        scroll.drawsBackground = false
        for item in [sidebar, inspector] {
            item.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(item)
            item.topAnchor.constraint(equalTo: root.topAnchor).isActive = true
            item.bottomAnchor.constraint(equalTo: root.bottomAnchor).isActive = true
        }
        sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor).isActive = true
        inspector.trailingAnchor.constraint(equalTo: root.trailingAnchor).isActive = true
        for item in [bar, scroll, footer] {
            item.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(item)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            bar.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: inspector.leadingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            scroll.trailingAnchor.constraint(equalTo: inspector.leadingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -6),
            footer.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            footer.heightAnchor.constraint(equalToConstant: 32),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -7)
        ])
    }

    package func show() {
        window.makeKeyAndOrderFront(nil)
        refreshMonths()
    }

    @objc private func refreshMonths() {
        refreshGroups()
        rememberPosition()
        let previous = monthPicker.titleOfSelectedItem ?? position.month
        do {
            let months = try library.months()
            if !photos.isEmpty && !months.contains(previous) {
                status.stringValue = "Month unavailable. Showing previous photos. Refresh to retry."
                return
            }
            monthPicker.removeAllItems()
            monthPicker.addItems(withTitles: months)
            if months.contains(previous) { monthPicker.selectItem(withTitle: previous) }
            if !showingCollection, !photos.isEmpty, previous == month, restoring == nil {
                task?.cancel()
                task = nil
                status.stringValue = "Refreshing photos…"
                loadPage(replacing: true)
            } else {
                reloadMonth(restore: true)
            }
        } catch { status.stringValue = "Could not read the library. Check access and refresh." }
    }

    private var selectedPhotos: [Photo] {
        grid.selectionIndexPaths.map(\.item).sorted().compactMap { photos.indices.contains($0) ? photos[$0] : nil }
    }

    @objc private func chooseBest(_ button: NSButton) {
        let selected = selectedPhotos
        guard (1...60).contains(selected.count) else {
            status.stringValue = "Select 1–60 photos for visual review."
            return
        }
        guard let request = PickReview.request(photos: selected, month: month) else { return }
        button.isEnabled = false
        let current = generation
        status.stringValue = "Reviewing \(selected.count) photos…"
        Task { [month] in
            defer { button.isEnabled = true }
            do {
                let picks = try await request.choose(library: library, confirmed: true)
                guard generation == current else { return }
                guard selectedPhotos == selected else {
                    status.stringValue = "Selection changed. Suggestions discarded."
                    return
                }
                guard let keep = PickReview.review(picks, library: library, month: month) else {
                    status.stringValue = "Suggestions not applied."
                    return
                }
                reasons = Dictionary(uniqueKeysWithValues: picks.filter { keep.contains($0.photo.id) }.map { ($0.photo.id, $0.reason) })
                grid.selectionIndexPaths = Set(photos.indices.filter { keep.contains(photos[$0].id) }
                    .map { IndexPath(item: $0, section: 0) })
                status.stringValue = "\(keep.count) picks selected"
            } catch {
                if generation == current { status.stringValue = "Review unavailable. Selection preserved. No automatic retry." }
            }
        }
    }

    @objc private func interpretSearch(_ button: NSButton) {
        let question = search.stringValue
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status.stringValue = "Type a question in Search first."
            return
        }
        let options = ViewerModel.allCases.compactMap { try? SearchRequest(question: question, model: $0) }
        guard !options.isEmpty else { status.stringValue = "Use at most 500 characters."; return }
        let alert = NSAlert()
        alert.messageText = "Send this search to Fireworks?"
        alert.informativeText = "Only your typed text and filter instructions are sent. No photos or catalog data. Estimated USD per request, billed separately from indexing.\n\n“\(question)”"
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 350, height: 30))
        for option in options {
            picker.addItem(withTitle: option.model.label + String(format: " · ~$%.6f", option.estimate))
        }
        alert.accessoryView = picker
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Send Once")
        guard alert.runModal() == .alertSecondButtonReturn, options.indices.contains(picker.indexOfSelectedItem) else { return }
        let request = options[picker.indexOfSelectedItem]
        let current = generation
        button.isEnabled = false
        Task {
            defer { button.isEnabled = true }
            do {
                let plan = try await request.interpret(base: base, confirmed: true)
                guard generation == current, question == search.stringValue else { return }
                let preview = NSAlert()
                preview.messageText = "Review search filters"
                preview.informativeText = plan.terms.joined(separator: " + ") + (plan.favorites ? " · Favorites only" : " · Current month and local filters")
                preview.addButton(withTitle: "Apply")
                preview.addButton(withTitle: "Cancel")
                guard preview.runModal() == .alertFirstButtonReturn else { return }
                search.stringValue = plan.terms.joined(separator: " ")
                favorites.state = plan.favorites ? .on : .off
                reload()
            } catch {
                if generation == current { status.stringValue = "AI search unavailable. No automatic retry." }
            }
        }
    }

    @objc private func openHighlights() {
        let years = Set(monthPicker.itemTitles.map { String($0.prefix(4)) }).sorted(by: >)
        guard !years.isEmpty else { status.stringValue = "No indexed years available."; return }
        if let existing = highlightsWindow, existing.isVisible { existing.makeKeyAndOrderFront(nil); return }
        let gallery = HighlightsGallery(library: library, years: years, year: String(month.prefix(4)))
        let panel = NSWindow(contentViewController: NSHostingController(rootView: gallery))
        panel.title = "Photo Signal Highlights"
        panel.isReleasedWhenClosed = false
        panel.setContentSize(NSSize(width: 1050, height: 740))
        panel.center()
        highlightsWindow = panel
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func reviewPrints(_ button: NSButton) {
        let selection = selectedPhotos
        guard !selection.isEmpty else { status.stringValue = "Select photos for printing."; return }
        button.isEnabled = false
        Task {
            defer { button.isEnabled = true }
            await PrintReview.start(selection, library: library)
        }
    }

    @objc private func createAlbum(_ button: NSButton) {
        let selection = selectedPhotos
        guard !selection.isEmpty else { status.stringValue = "Select photos first."; return }
        button.isEnabled = false
        let current = generation
        Task { [month] in
            defer { button.isEnabled = true }
            let result = await AlbumCreation.review(library: library, month: month, ids: selection.map(\.id), proposed: "", selected: selection)
            if generation == current {
                status.stringValue = result == nil ? "Album cancelled or unavailable. Check access and selection." : "Album created in Photos."
            }
        }
    }

    @objc private func saveCollection() {
        let selected = selectedPhotos
        guard !selected.isEmpty else {
            status.stringValue = "Select photos first. Command-click to select several."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Save selection (\(selected.count))"
        alert.informativeText = "This collection stays in Photo Signal. Apple Photos won’t change."
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        name.placeholderString = "Collection name"
        alert.accessoryView = name
        alert.window.initialFirstResponder = name
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try library.saveCollection(title: name.stringValue, month: month, photos: selected, reasons: reasons)
            status.stringValue = "Saved \(selected.count) photos to Collections."
        } catch CatalogIssue.invalid {
            status.stringValue = "Use a collection name between 1 and 120 characters."
        } catch { status.stringValue = "Could not save. Your selection is still available." }
    }

    @objc private func browseCollections() {
        do {
            let items = try library.collections()
            guard !items.isEmpty else {
                status.stringValue = "Select photos and choose Save Collection to get started."
                return
            }
            let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 340, height: 28))
            for (i, item) in items.enumerated() {
                picker.addItem(withTitle: "\(i+1). \(item.title) · \(item.month) · \(item.count)")
            }
            let alert = NSAlert()
            alert.messageText = "Saved collections"
            alert.accessoryView = picker
            alert.addButton(withTitle: "Open")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn, items.indices.contains(picker.indexOfSelectedItem) else { return }
            let item = items[picker.indexOfSelectedItem]
            let current = generation
            Task {
                do {
                    let found = try await Task.detached(priority: .userInitiated) { [library] in
                        try library.resolve(item)
                    }.value
                    guard generation == current else { return }
                    task?.cancel()
                    task = nil
                    queue.cancelAllOperations()
                    loading.stopAnimation(nil)
                    generation = UUID()
                    filters = LibraryFilters()
                    groupFilter = nil
                    organize.title = "Folders & Tags"
                    rememberPosition()
                    showingCollection = true
                    browsingMonth = false
                    restoring = nil
                    month = item.month
                    monthPicker.selectItem(withTitle: month)
                    search.stringValue = ""
                    favorites.state = .off
                    more = false
                    grid.deselectAll(nil)
                    reasons = item.reasons(for: found)
                    photos = found
                    inspectSelection()
                    grid.reloadData()
                    grid.enclosingScrollView?.contentView.scroll(to: .zero)
                    status.stringValue = "\(item.title) · \(found.count) of \(item.count) available · Refresh to exit"
                } catch {
                    if generation == current { status.stringValue = "Could not open this collection. Try refreshing." }
                }
            }
        } catch { status.stringValue = "Could not read saved collections." }
    }

    @objc private func resize(_ slider: NSSlider) {
        layout.itemSize = NSSize(width: slider.doubleValue, height: slider.doubleValue)
    }

    package func controlTextDidChange(_ obj: Notification) { reload() }

    @objc private func reload() { reloadMonth(restore: false) }

    private func reloadMonth(restore: Bool) {
        rememberPosition()
        task?.cancel()
        task = nil
        queue.cancelAllOperations()
        generation = UUID()
        month = monthPicker.titleOfSelectedItem ?? ""
        more = !month.isEmpty
        showingCollection = false
        browsingMonth = more && filters.count == 0 && groupFilter == nil && search.stringValue.isEmpty && favorites.state != .on
        restoring = restore && browsingMonth && position.month == month && position.index > 0 ? position.index : nil
        reasons.removeAll()
        photos = []
        inspectSelection()
        grid.reloadData()
        grid.enclosingScrollView?.contentView.scroll(to: .zero)
        loading.stopAnimation(nil)
        status.stringValue = more ? "Loading photos…" : "No indexed months yet. Open Photo Signal Indexer to get started."
        loadPage()
    }

    private func loadPage(replacing: Bool = false) {
        guard more || replacing, task == nil else { return }
        let current = generation
        let query = search.stringValue
        let onlyFavorites = favorites.state == .on
        let activeFilters = filters
        let group = groupFilter?.id
        let start = replacing ? 0 : photos.count
        let limit = replacing ? max(200, photos.count) : restoring.map { min(50000, max(200, $0 - start + 200)) } ?? 200
        loading.startAnimation(nil)
        task = Task { [library, month] in
            let work = Task.detached(priority: .userInitiated) {
                var results = [Photo]()
                while results.count < limit {
                    try Task.checkCancellation()
                    let count = min(50000, limit - results.count)
                    let chunk = try library.page(month: month, query: query, favorites: onlyFavorites,
                                                 offset: start + results.count, group: group, filters: activeFilters, limit: count)
                    results += chunk
                    if chunk.count < count { break }
                }
                return results
            }
            do {
                let page = try await withTaskCancellationHandler(operation: { try await work.value },
                                                                 onCancel: { work.cancel() })
                guard !Task.isCancelled, generation == current else { return }
                if replacing {
                    let selected = Set(selectedPhotos)
                    generation = UUID()
                    queue.cancelAllOperations()
                    reasons.removeAll()
                    var seen = Set<String>()
                    photos = page.filter { seen.insert($0.id).inserted }
                    grid.reloadData()
                    grid.selectionIndexPaths = Set(photos.indices.filter { selected.contains(photos[$0]) }
                        .map { IndexPath(item: $0, section: 0) })
                    inspectSelection()
                } else {
                    let known = Set(photos.map(\.id))
                    photos += page.filter { !known.contains($0.id) }
                    grid.insertItems(at: Set((start..<photos.count).map { IndexPath(item: $0, section: 0) }))
                }
                more = page.count == limit && photos.count > start
                task = nil
                if let target = restoring {
                    if target >= photos.count && more {
                        loadPage()
                        return
                    }
                    restoring = nil
                    if !photos.isEmpty {
                        grid.layoutSubtreeIfNeeded()
                        grid.scrollToItems(at: [IndexPath(item: min(target, photos.count - 1), section: 0)], scrollPosition: .top)
                    }
                }
                status.stringValue = photos.isEmpty ? "No matching photos. Try a different month or clear the filters." :
                    "\(photos.count) \(photos.count == 1 ? "photo" : "photos")\(more ? " loaded" : "")    •    Double-click or press Space to inspect"
            } catch {
                guard !Task.isCancelled, generation == current else { return }
                task = nil
                more = false
                status.stringValue = replacing ? "Refresh failed. Showing previous photos. Check the catalog and retry." :
                    "Could not read this month. Check the catalog and refresh."
            }
            loading.stopAnimation(nil)
        }
    }

    package func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        photos.count
    }

    package func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = grid.makeItem(withIdentifier: PhotoCell.identifier, for: indexPath) as! PhotoCell
        let photo = photos[indexPath.item]
        cell.view.setAccessibilityLabel("\(photo.date.prefix(10)) \(photo.caption) \(photo.favorite ? "Favorite" : "")")
        cell.view.setAccessibilityHelp("Press to inspect this photo.")
        (cell.view as? PhotoTile)?.inspect = { [weak self, weak cell] in
            guard let self, let cell, self.window.attachedSheet == nil,
                  let path = self.grid.indexPath(for: cell), self.photos.indices.contains(path.item),
                  self.photos[path.item] == photo else { return false }
            self.grid.selectionIndexPaths = [path]
            self.inspectSelection()
            self.openDetail()
            return true
        }
        cell.view.toolTip = reasons[photo.id]
        cell.badge.stringValue = photo.favorite ? "♥" : ""
        let key = "\(generation)-\(photo.id)"
        if let cached = cache.object(forKey: key as NSString) {
            cell.image.layer?.contents = cached.cgImage(forProposedRect: nil, context: nil, hints: nil)
        } else {
            decode(photo, into: cell, key: key, draft: true)
        }
        if indexPath.item >= photos.count - 24 {
            DispatchQueue.main.async { [weak self] in self?.loadPage() }
        }
        return cell
    }

    private func decode(_ photo: Photo, into cell: PhotoCell, key: String, draft: Bool) {
        let token = cell.token
        let current = generation
        let op = BlockOperation()
        op.addExecutionBlock { [weak op, weak cell, weak self, library, month] in
            guard op?.isCancelled == false else { return }
            let cg = try? library.displayThumbnail(photo, month: month, size: draft ? 192 : 480)
            guard op?.isCancelled == false else { return }
            DispatchQueue.main.async {
                guard let cell, cell.token == token, let self, self.generation == current else { return }
                guard let cg else {
                    cell.image.layer?.contents = nil
                    cell.badge.stringValue = "Preview unavailable"
                    return
                }
                cell.image.layer?.contents = cg
                if draft {
                    // Skip the larger decode for cells recycled during a fast scroll.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak cell, weak self] in
                        guard let cell, cell.token == token, let self, self.generation == current else { return }
                        self.decode(photo, into: cell, key: key, draft: false)
                    }
                } else {
                    self.cache.setObject(NSImage(cgImage: cg, size: .zero), forKey: key as NSString,
                                         cost: cg.bytesPerRow * cg.height)
                }
            }
        }
        cell.operation = op
        queue.addOperation(op)
    }

    @objc private func openDetail() {
        guard window.attachedSheet == nil, let index = grid.selectionIndexPaths.map(\.item).min(), photos.indices.contains(index) else { return }
        let photo = photos[index]
        let panel = NSAlert()
        panel.messageText = String(photo.date.prefix(10)) + "  ·  \(photo.width) × \(photo.height)"
        panel.informativeText = photo.caption + (reasons[photo.id].map { "\n\nWhy it was picked\n" + $0 } ?? "")
        let preview = NSImageView(frame: NSRect(x: 0, y: 0, width: 560, height: 390))
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.setAccessibilityLabel(photo.caption)
        panel.accessoryView = preview
        panel.addButton(withTitle: "Done").keyEquivalent = "\u{1b}"
        panel.beginSheetModal(for: window) { [weak self] _ in
            guard let self else { return }
            self.window.makeFirstResponder(self.grid)
        }
        queue.addOperation { [library, month] in
            let cg = try? library.displayThumbnail(photo, month: month, size: 768)
            DispatchQueue.main.async {
                if let cg { preview.image = NSImage(cgImage: cg, size: .zero) }
                else { preview.image = NSImage(systemSymbolName: "photo.badge.exclamationmark", accessibilityDescription: "Preview unavailable") }
            }
        }
    }
}
