import AppKit
import SwiftUI

struct IndexerSnapshot {
    var phase = "Paused"
    var month = "No active month"
    var scope = "Recent photos"
    var message = "Ready when you are."
    var saved = 0, waiting = 0, unavailable = 0, uncertain = 0, failed = 0, total = 0
    var months = 0, gaps = 0, requests = 0, batchLimit = 100
    var spent = 0.0, held = 0.0
    var running = false, watching = false, draining = false
    var details = ""
    var reportLabel = "Saved report · Sample data"
}

final class IndexerDisplay: ObservableObject {
    @Published var snapshot = IndexerSnapshot()
}

enum IndexerAction { case single, watch, resume, backfill, pause, holds, library, files, details }

struct IndexerDashboard: View {
    @ObservedObject var display: IndexerDisplay
    let preview: Bool
    let action: (IndexerAction) -> Void
    private let mint = Color(red: 0.35, green: 0.86, blue: 0.74)
    private let ice = Color(red: 0.52, green: 0.75, blue: 1)
    private var data: IndexerSnapshot { display.snapshot }
    private var tone: Color { data.draining ? .orange : (data.running || data.watching ? mint : ice) }

    private func metric(_ title: String, _ value: String, _ color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).foregroundStyle(.secondary).font(.callout)
            Text(value).font(.system(size: 23, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16, content: content)
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.08)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "photo.stack").font(.system(size: 28)).foregroundStyle(ice)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Photo Signal").font(.subheadline).foregroundStyle(.secondary)
                    Text("Indexer").font(.system(size: 26, weight: .semibold))
                }
                Spacer()
                if preview { Text("Sample data").foregroundStyle(.secondary) }
                Label(data.phase, systemImage: data.draining ? "hourglass" : (data.running ? "waveform" : (data.watching ? "eye" : "pause.fill")))
                    .font(.headline).foregroundStyle(tone).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(tone.opacity(0.12), in: Capsule())
            }.padding(.horizontal, 26).padding(.vertical, 15)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    panel {
                        HStack {
                            Text(data.month).font(.title2.weight(.semibold))
                            Spacer()
                            Text(data.scope).foregroundStyle(.secondary)
                        }
                        Label(data.reportLabel, systemImage: "clock")
                            .font(.callout).foregroundStyle(.secondary)
                        HStack(spacing: 18) {
                            metric("Saved", data.saved.formatted(), mint)
                            metric("Waiting", data.waiting.formatted())
                            metric("Unavailable", data.unavailable.formatted())
                            metric("Uncertain", data.uncertain.formatted(), data.uncertain > 0 ? .orange : .primary)
                            metric("Failed", data.failed.formatted())
                        }
                        ProgressView(value: Double(data.saved), total: Double(max(1, data.total)))
                            .tint(mint).accessibilityLabel("Photos saved")
                        HStack {
                            Text("\(data.saved.formatted()) of \(data.total.formatted()) saved")
                            Spacer()
                            Text("\(data.months) months complete   ·   \(data.gaps) with gaps")
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                    panel {
                        HStack {
                            Label("Indexing budget", systemImage: "gauge.with.dots.needle.50percent").font(.headline)
                            Spacer()
                            Text("$35 lifetime limit").foregroundStyle(.secondary)
                        }
                        HStack {
                            metric("Estimated spend", String(format: "$%.4f", data.spent), ice)
                            metric("Held", String(format: "$%.4f", data.held), .orange)
                            metric("Estimated remaining", String(format: "$%.4f", max(0, 35 - data.spent - data.held)))
                        }
                        GeometryReader { geo in
                            HStack(spacing: 0) {
                                ice.frame(width: geo.size.width * min(1, max(0, data.spent / 35)))
                                Color.orange.frame(width: geo.size.width * min(1, max(0, data.held / 35)))
                                Color.white.opacity(0.11)
                            }
                        }.frame(height: 7).clipShape(Capsule()).accessibilityHidden(true)
                        HStack {
                            Text("Reported batch  ·  \(data.requests) of \(data.batchLimit) requests")
                                .font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Button("Review holds…") { action(.holds) }
                                .disabled(data.running || data.watching || data.draining || preview)
                        }
                    }
                    Text(data.message).fixedSize(horizontal: false, vertical: true)
                    DisclosureGroup("Technical details") {
                        Text(data.details).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                    }.foregroundStyle(.secondary)
                }.padding(.horizontal, 26).padding(.bottom, 18)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Text("Only never-run photos are eligible. Starting sends small previews to Fireworks and may download from iCloud.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open Library") { action(.library) }
                    Button("Checkpoints") { action(.files) }
                    Spacer()
                    Group {
                        Button("Resume history") { action(.resume) }
                        Button("Backfill…") { action(.backfill) }
                        Button("Watch latest") { action(.watch) }
                    }.disabled(data.running || data.draining || data.watching)
                    Button(data.draining ? "Pausing…" : "Pause") { action(.pause) }
                        .buttonStyle(.borderedProminent).tint(ice)
                        .disabled(data.draining || !(data.running || data.watching))
                }.disabled(preview)
            }.padding(.horizontal, 26).padding(.vertical, 16)
        }.frame(minWidth: 780, minHeight: 560)
        .background(Color(red: 0.085, green: 0.09, blue: 0.106))
        .preferredColorScheme(.dark)
    }
}

@MainActor func dashboardWindow(display: IndexerDisplay, preview: Bool = false,
                                 action: @escaping (IndexerAction) -> Void) -> NSWindow {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 705),
                          styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
    window.title = preview ? "Photo Signal Indexer · Preview" : "Photo Signal Indexer"
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.titlebarAppearsTransparent = true
    window.contentView = NSHostingView(rootView: IndexerDashboard(display: display, preview: preview, action: action))
    window.contentMinSize = NSSize(width: 780, height: 560)
    window.center()
    return window
}
