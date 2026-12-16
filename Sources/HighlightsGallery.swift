import SwiftUI
import UniformTypeIdentifiers
import PhotoSignalCore

struct HighlightsGallery: View {
    let library: Library
    let years: [String]
    @StateObject private var state = GalleryState()

    init(library: Library, years: [String], year: String) {
        self.library = library
        self.years = years
        _state = StateObject(wrappedValue: GalleryState(year: years.contains(year) ? year : years[0]))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Top 25").font(.title.bold())
                Picker("Year", selection: $state.year) {
                    ForEach(years, id: \.self) { Text($0) }
                }.frame(width: 122)
                Toggle("Personalized", isOn: $state.personalized)
                Toggle("Variety", isOn: $state.variety)
                Toggle("Dark", isOn: $state.dark)
                Spacer()
                Menu("Ratings") {
                    Button("Import Ratings…") { transfer(importing: true) }
                    Button("Review Legacy Ratings…") { reviewLegacyRatings() }
                    Button("Export Ratings…") { transfer(importing: false) }
                }.fixedSize().disabled(state.loading || state.transferring)
                Button("Refresh") { state.generation = UUID() }
                Button("Print (\(state.keep.count))") {
                    let selection = state.picks.filter { state.keep.contains($0.photo) }.map(\.photo)
                    state.printing = true
                    Task { @MainActor in
                        defer { state.printing = false }
                        await PrintReview.start(selection, library: library)
                    }
                }.disabled(state.keep.isEmpty || state.loading || state.printing)
            }
            HStack {
                if state.loading { ProgressView().controlSize(.small) }
                Text(state.status).foregroundStyle(.secondary)
                Spacer()
                if !state.frames.isEmpty {
                    Button("Clear") { state.frames.removeAll() }.buttonStyle(.link)
                }
                Button("Compare (\(state.frames.count)/2)") { state.comparing = true }
                    .disabled(state.frames.count != 2 || state.loading)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()),GridItem(.flexible())], spacing: 20) {
                    ForEach(Array(state.picks.enumerated()), id: \.element.id) { index, pick in
                        HighlightCard(library: library, pick: pick, rank: index + 1,
                                      frames: $state.frames,
                                      selected: Binding(get: { state.keep.contains(pick.photo) }, set: { value in
                            if value { state.keep.insert(pick.photo) } else { state.keep.remove(pick.photo) }
                        }))
                        .id(pick.photo)
                    }
                }
            }
        }
        .padding(20)
        .frame(minWidth: 840, minHeight: 520)
        .sheet(isPresented: $state.comparing) {
            if state.frames.count == 2 {
                FrameReview(library: library, left: state.frames[0], right: state.frames[1])
            }
        }
        .preferredColorScheme(state.dark ? .dark : .light)
        .task(id: "\(state.year)-\(state.personalized)-\(state.variety)-\(state.generation)") {
            state.loading = true
            state.status = "Ranking indexed photos…"
            let work = Task.detached(priority: .userInitiated) { [year = state.year, personalized = state.personalized, variety = state.variety, library] in
                try library.highlights(year: year, personalized: personalized, varied: variety)
            }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await work.value },
                                                                   onCancel: { work.cancel() })
                try Task.checkCancellation()
                state.picks = result
                let current = Set(result.map(\.photo))
                state.keep.formIntersection(current)
                state.frames.removeAll { !current.contains($0) }
                state.status = result.isEmpty ? "No eligible indexed photos." :
                    "\(result.count) picks · Rate photos and refresh to update personalized rankings."
            } catch {
                if Task.isCancelled { return }
                state.status = error is HighlightError ? "Rate at least two photos differently before personalizing. Previous results retained." :
                    "Could not rank this year. Previous results retained."
            }
            state.loading = false
        }
    }
}

private struct HighlightCard: View {
    let library: Library
    let pick: Highlight
    let rank: Int
    @Binding var frames: [Photo]
    @Binding var selected: Bool
    @StateObject private var state = CardState()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Color.black
                if let image = state.image { Image(nsImage: image).resizable().scaledToFit() }
                else if state.unavailable { Text("Preview unavailable").foregroundStyle(.white) }
                else { ProgressView() }
            }.frame(height: 260).clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("#\(rank)  ·  \(pick.photo.date.prefix(10))  ·  \(Int(pick.score.rounded())) pts").bold()
                Spacer()
                Toggle("Compare", isOn: Binding(get: { frames.contains(pick.photo) }, set: { enabled in
                    frames.removeAll { $0 == pick.photo }
                    if enabled && frames.count < 2 { frames.append(pick.photo) }
                })).disabled(frames.count == 2 && !frames.contains(pick.photo))
                Toggle("Print", isOn: $selected)
            }
            Text(pick.photo.caption).lineLimit(2)
            Text(pick.reasons.joined(separator: " · ")).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                Text("Keeper?")
                ForEach(0..<3, id: \.self) { value in
                    Button {
                        state.saving = true
                        Task { @MainActor in
                            defer { state.saving = false }
                            do {
                                try await Task.detached { [library, pick] in
                                    try library.rate(pick, keeper: value)
                                }.value
                                state.rating = value
                                state.failed = false
                            } catch { state.failed = true }
                        }
                    } label: {
                        Text((state.rating ?? pick.rating) == value ? "✓ " + ["No","Maybe","Yes"][value] : ["No","Maybe","Yes"][value])
                    }.disabled(state.saving)
                }
                if state.failed { Text("Not saved").foregroundStyle(.red) }
            }
        }.padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        .task(id: pick.photo) {
            let cg = await Task.detached { [library, pick] in
                try? library.displayThumbnail(pick.photo, month: pick.photo.month, size: 768)
            }.value
            guard !Task.isCancelled else { return }
            state.image = cg.map { NSImage(cgImage: $0, size: .zero) }
            state.unavailable = cg == nil
        }
    }
}

private final class GalleryState: ObservableObject {
    @Published var year: String = ""
    @Published var personalized = false
    @Published var variety = true
    @Published var dark = true
    @Published var picks = [Highlight]()
    @Published var keep = Set<Photo>()
    @Published var frames = [Photo]()
    @Published var comparing = false
    @Published var status = "Ranking indexed photos…"
    @Published var loading = false
    @Published var printing = false
    @Published var transferring = false
    @Published var generation = UUID()
    init(year: String = "") { self.year = year }
}

private final class CardState: ObservableObject {
    @Published var image: NSImage?
    @Published var unavailable = false
    @Published var rating: Int?
    @Published var failed = false
    @Published var saving = false
}

extension HighlightsGallery {
    @MainActor private func transfer(importing: Bool) {
        state.transferring = true
        Task { @MainActor in
            defer { state.transferring = false }
            let result = NSAlert()
            do {
                if importing {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.json]
                    panel.allowsMultipleSelection = false
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    let preview = try await Task.detached { [library] in
                        let info = try url.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey])
                        guard info.isRegularFile == true, let size = info.fileSize, size <= 16 * 1024 * 1024 else {
                            throw CatalogIssue.invalid
                        }
                        return try library.reviewTraining(Data(contentsOf: url))
                    }.value
                    let alert = NSAlert()
                    alert.messageText = "Import \(preview.count) keeper ratings and \(preview.voteCount) comparisons?"
                    alert.informativeText = """
                    \(preview.unversioned) matches lack full version information. These ratings will apply to the current indexed photo with the same identifier.

                    \(preview.existing) existing ratings preserved
                    \(preview.unavailable) unavailable or changed
                    \(preview.unrated) without a rating
                    \(preview.existingVotes) existing comparisons preserved
                    \(preview.unavailableVotes) comparisons with changed or missing photos

                    The source file stays unchanged.
                    """
                    alert.addButton(withTitle: "Cancel")
                    if preview.count + preview.voteCount > 0 { alert.addButton(withTitle: "Import") }
                    guard alert.runModal() == .alertSecondButtonReturn else { return }
                    let count = try await Task.detached { [library] in try library.importTraining(preview) }.value
                    result.messageText = "Imported \(count) of \(preview.count + preview.voteCount) reviewed entries"
                    state.generation = UUID()
                } else {
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.json]
                    panel.nameFieldStringValue = "Photo Signal Ratings.json"
                    panel.message = "Private export containing photo identifiers, revisions, hashes, scores, ratings and comparison votes. Choose a new local file."
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    try await Task.detached { [library] in
                        try library.exportTraining().write(to: url, options: .withoutOverwriting)
                    }.value
                    result.messageText = "Saved ratings and comparisons"
                }
            } catch HighlightError.insufficientRatings {
                result.messageText = "Rate or compare photos before exporting."
            } catch {
                result.messageText = importing ? "Import failed. Check the training file and current catalog." :
                    "Export failed. Choose a new writable file."
            }
            result.runModal()
        }
    }
}

extension HighlightsGallery {
    @MainActor private func reviewLegacyRatings() {
        func choose(_ type: UTType, _ message: String) -> URL? {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [type]
            panel.message = message
            return panel.runModal() == .OK ? panel.url : nil
        }
        guard let ratings = choose(.json, "Choose the ratings JSON exported from the ranking review."),
              let page = choose(.html, "Choose the exact ranking-review.html used for those ratings.") else { return }
        state.transferring = true
        Task { @MainActor in
            defer { state.transferring = false }
            let result = NSAlert()
            do {
                let archive = try await Task.detached { [library] in
                    func read(_ url: URL, limit: Int) throws -> Data {
                        let info = try url.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey])
                        guard info.isRegularFile == true, let size = info.fileSize, size <= limit else {
                            throw CatalogIssue.invalid
                        }
                        return try Data(contentsOf: url)
                    }
                    return try library.reviewRanking(ratings: read(ratings, limit: 16 << 20),
                                                     page: read(page, limit: 128 << 20))
                }.value
                let review = archive.review
                let alert = NSAlert()
                alert.messageText = "Review legacy ratings and frame choices"
                alert.informativeText = """
                The photo list matches. The old format cannot verify pair order or photo revisions. Check the choices below against the original page. A checkmark identifies the preferred frame.

                Only keeper ratings and frame choices transfer to current photos. Other labels stay in the original files. Existing choices are preserved.
                """
                let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 510, height: 260))
                scroll.hasVerticalScroller = true
                let text = NSTextView(frame: scroll.contentView.bounds)
                text.isEditable = false
                text.isVerticallyResizable = true
                text.textContainer?.widthTracksTextView = true
                text.font = .systemFont(ofSize: 13)
                text.string = """
                \(review.count) new keeper ratings · \(review.voteCount) new comparisons
                \(review.existing + review.existingVotes) already saved
                \(review.unavailable + review.unavailableVotes + archive.skippedPairs) unavailable · \(review.unrated) unrated

                Original review · Top ten per year
                \(archive.report)

                \(archive.pairings.joined(separator: "\n\n"))
                """
                scroll.documentView = text
                alert.accessoryView = scroll
                alert.addButton(withTitle: "Cancel")
                if review.count > 0 { alert.addButton(withTitle: "Import Keepers Only") }
                if review.voteCount > 0 { alert.addButton(withTitle: review.count > 0 ? "Import Both" : "Import Comparisons") }
                let decision = alert.runModal()
                guard decision == .alertSecondButtonReturn || decision == .alertThirdButtonReturn else { return }
                let includeVotes = review.count == 0 || decision == .alertThirdButtonReturn
                let added = try await Task.detached { [library] in
                    try library.importTraining(review, includeVotes: includeVotes)
                }.value
                state.generation = UUID()
                result.messageText = "Imported \(added) reviewed entries"
            } catch {
                result.messageText = "Could not import this review"
                result.informativeText = "Check that the ratings and original HTML match and that the indexed photos are still available."
            }
            result.runModal()
        }
    }
}
