import AppKit
import SwiftUI
import PhotoSignalCore

private final class PhotoCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("Photo")
    let image = NSView()
    let badge = NSTextField(labelWithString: "")
    var operation: Operation?
    var token = UUID()

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 7
        view.layer?.masksToBounds = true
        view.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        image.wantsLayer = true
        image.layer?.contentsGravity = .resizeAspectFill
        image.setAccessibilityElement(false)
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
    }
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
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    private let library: Library
    private let base: URL
    private var highlightsWindow: NSWindow?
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

    override convenience init() { self.init(base: CatalogScan.base) }

    package init(base: URL) {
        self.base = base
        library = Library(base: base)
        super.init()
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
        search.widthAnchor.constraint(greaterThanOrEqualToConstant: 190).isActive = true
        let refresh = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh library")!,
                               target: self, action: #selector(refreshMonths))
        let zoom = NSSlider(value: 186, minValue: 110, maxValue: 320, target: self, action: #selector(resize(_:)))
        zoom.setAccessibilityLabel("Thumbnail size")
        zoom.widthAnchor.constraint(equalToConstant: 96).isActive = true
        let printButton = NSButton(title: "Print…", target: self, action: #selector(reviewPrints))
        let bar = NSStackView(views: [heading, monthPicker, favorites, printButton, NSView(), zoom, search, refresh])
        bar.spacing = 14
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
        let footer = NSStackView(views: [loading, status, NSView(), ai, picks, save, browse, album])
        grid.collectionViewLayout = layout
        layout.itemSize = NSSize(width: 186, height: 186)
        layout.minimumInteritemSpacing = 5
        layout.minimumLineSpacing = 5
        layout.sectionInset = NSEdgeInsets(top: 8, left: 20, bottom: 12, right: 20)
        grid.register(PhotoCell.self, forItemWithIdentifier: PhotoCell.identifier)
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
        let root = window.contentView!
        for item in [bar, scroll, footer] {
            item.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(item)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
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
        let previous = monthPicker.titleOfSelectedItem
        do {
            let months = try library.months()
            monthPicker.removeAllItems()
            monthPicker.addItems(withTitles: months)
            if let previous, months.contains(previous) { monthPicker.selectItem(withTitle: previous) }
            reload()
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
                preview.informativeText = plan.terms.joined(separator: " + ") + (plan.favorites ? " · Favorites only" : " · All photos this month")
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
                    month = item.month
                    monthPicker.selectItem(withTitle: month)
                    search.stringValue = ""
                    favorites.state = .off
                    more = false
                    grid.deselectAll(nil)
                    reasons = item.reasons(for: found)
                    photos = found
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

    @objc private func reload() {
        task?.cancel()
        task = nil
        queue.cancelAllOperations()
        generation = UUID()
        month = monthPicker.titleOfSelectedItem ?? ""
        more = !month.isEmpty
        reasons.removeAll()
        photos = []
        grid.reloadData()
        grid.enclosingScrollView?.contentView.scroll(to: .zero)
        loading.stopAnimation(nil)
        status.stringValue = more ? "Loading photos…" : "No indexed months yet. Open Photo Signal Indexer to get started."
        loadPage()
    }

    private func loadPage() {
        guard more, task == nil else { return }
        let current = generation
        let query = search.stringValue
        let onlyFavorites = favorites.state == .on
        let start = photos.count
        loading.startAnimation(nil)
        task = Task { [library, month] in
            let work = Task.detached(priority: .userInitiated) {
                try library.page(month: month, query: query, favorites: onlyFavorites, offset: start)
            }
            do {
                let page = try await withTaskCancellationHandler(operation: { try await work.value },
                                                                 onCancel: { work.cancel() })
                guard generation == current else { return }
                let known = Set(photos.map(\.id))
                photos += page.filter { !known.contains($0.id) }
                more = page.count == 200 && photos.count > start
                task = nil
                grid.insertItems(at: Set((start..<photos.count).map { IndexPath(item: $0, section: 0) }))
                status.stringValue = photos.isEmpty ? "No matching photos. Try a different month or clear the filters." :
                    "\(photos.count) photos\(more ? " loaded" : "")    •    Double-click or press Space to inspect"
            } catch {
                guard generation == current else { return }
                task = nil
                more = false
                status.stringValue = "Could not read this month. Check the catalog and refresh."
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
        cell.view.toolTip = reasons[photo.id]
        cell.badge.stringValue = photo.favorite ? "♥" : ""
        let key = "\(generation)-\(photo.id)"
        if let cached = cache.object(forKey: key as NSString) {
            cell.image.layer?.contents = cached.cgImage(forProposedRect: nil, context: nil, hints: nil)
        } else {
            let token = cell.token
            let op = BlockOperation()
            op.addExecutionBlock { [weak op, weak cell, weak self, library, month] in
                guard op?.isCancelled == false else { return }
                let cg = try? library.thumbnail(photo, month: month, size: 480)
                DispatchQueue.main.async {
                    guard let cell, cell.token == token, let self else { return }
                    guard let cg else { cell.badge.stringValue = "Preview unavailable"; return }
                    self.cache.setObject(NSImage(cgImage: cg, size: .zero), forKey: key as NSString, cost: cg.bytesPerRow * cg.height)
                    cell.image.layer?.contents = cg
                }
            }
            cell.operation = op
            queue.addOperation(op)
        }
        if indexPath.item >= photos.count - 24 {
            DispatchQueue.main.async { [weak self] in self?.loadPage() }
        }
        return cell
    }

    @objc private func openDetail() {
        guard let index = grid.selectionIndexPaths.first?.item, photos.indices.contains(index) else { return }
        let photo = photos[index]
        let panel = NSAlert()
        panel.messageText = String(photo.date.prefix(10)) + "  ·  \(photo.width) × \(photo.height)"
        panel.informativeText = photo.caption + (reasons[photo.id].map { "\n\nWhy it was picked\n" + $0 } ?? "")
        let preview = NSImageView(frame: NSRect(x: 0, y: 0, width: 560, height: 390))
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.setAccessibilityLabel(photo.caption)
        panel.accessoryView = preview
        panel.addButton(withTitle: "Done")
        panel.beginSheetModal(for: window)
        queue.addOperation { [library, month] in
            let cg = try? library.thumbnail(photo, month: month, size: 768)
            DispatchQueue.main.async {
                if let cg { preview.image = NSImage(cgImage: cg, size: .zero) }
                else { preview.image = NSImage(systemSymbolName: "photo.badge.exclamationmark", accessibilityDescription: "Preview unavailable") }
            }
        }
    }
}
