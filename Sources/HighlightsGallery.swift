import SwiftUI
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
                Button("Refresh") { state.generation = UUID() }
                Button("Print (\(state.keep.count))") {
                    let selection = state.picks.filter { state.keep.contains($0.id) }.map(\.photo)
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
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()),GridItem(.flexible())], spacing: 20) {
                    ForEach(Array(state.picks.enumerated()), id: \.element.id) { index, pick in
                        HighlightCard(library: library, pick: pick, rank: index + 1,
                                      selected: Binding(get: { state.keep.contains(pick.id) }, set: { value in
                            if value { state.keep.insert(pick.id) } else { state.keep.remove(pick.id) }
                        }))
                        .id(pick.photo)
                    }
                }
            }
        }
        .padding(20)
        .frame(minWidth: 840, minHeight: 520)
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
                state.keep.formIntersection(result.map(\.id))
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
                try? library.thumbnail(pick.photo, month: pick.photo.month, size: 768)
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
    @Published var keep = Set<String>()
    @Published var status = "Ranking indexed photos…"
    @Published var loading = false
    @Published var printing = false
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
