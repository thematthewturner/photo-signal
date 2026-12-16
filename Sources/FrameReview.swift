import SwiftUI
import PhotoSignalCore

private final class FrameState: ObservableObject {
    @Published var images = [NSImage]()
    @Published var choice: FrameChoice?
    @Published var saving = false
    @Published var message = "Loading both previews…"
}

package struct FrameReview: View {
    package init(library: Library, left: Photo, right: Photo) {
        self.library = library
        self.left = left
        self.right = right
    }
    let library: Library
    let left: Photo
    let right: Photo
    @Environment(\.dismiss) private var dismiss
    @StateObject private var state = FrameState()

    private func frame(_ photo: Photo, _ index: Int) -> some View {
        VStack(alignment: .leading) {
            ZStack {
                Color.black
                if state.images.count == 2 {
                    Image(nsImage: state.images[index]).resizable().scaledToFit()
                        .accessibilityLabel(photo.caption)
                }
            }.frame(height: 320).clipShape(RoundedRectangle(cornerRadius: 10))
            Text(photo.date.prefix(10)).font(.caption).foregroundStyle(.secondary)
            Text(photo.caption).lineLimit(2).frame(height: 38, alignment: .topLeading)
        }.frame(maxWidth: .infinity)
    }

    private func vote(_ option: FrameChoice, _ title: String, _ key: KeyEquivalent) -> some View {
        Button {
            state.saving = true
            Task { @MainActor in
                defer { state.saving = false }
                do {
                    try await Task.detached { [library, left, right] in
                        try library.chooseFrame(option, left, right)
                    }.value
                    state.choice = option
                    state.message = "Saved locally. Individual keeper ratings are unchanged."
                } catch {
                    state.message = "Could not save. Close this comparison and refresh Highlights."
                }
            }
        } label: {
            Text(state.choice == option ? "✓ " + title : title).frame(minWidth: 85)
        }.keyboardShortcut(key, modifiers: []).disabled(state.images.count != 2 || state.saving)
    }

    package var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Which frame would you keep?").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(state.saving)
            }
            HStack(spacing: 16) { frame(left, 0); frame(right, 1) }
            HStack {
                vote(.left, "Left", .leftArrow)
                vote(.tie, "Tie", "t")
                vote(.right, "Right", .rightArrow)
            }.controlSize(.large)
            Text(state.message).foregroundStyle(.secondary)
        }
        .padding(22).frame(width: 800)
        .interactiveDismissDisabled(state.saving)
        .task {
            do {
                let result = try await Task.detached(priority: .userInitiated) { [library, left, right] in
                    let previews = try [left,right].map { try library.displayThumbnail($0, month: $0.month, size: 768) }
                    return (previews, try library.frameChoice(left, right))
                }.value
                guard !Task.isCancelled else { return }
                state.images = result.0.map { NSImage(cgImage: $0, size: .zero) }
                state.choice = result.1
                state.message = "Use ← or → to choose a photo, or T for a tie. Choices stay on this Mac."
            } catch { state.message = "Both current previews are required. Refresh Highlights and try again." }
        }
    }
}
