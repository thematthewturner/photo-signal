import SwiftUI
import AppKit

private struct IndexerCard: View {
    @ObservedObject var display: IndexerDisplay
    let preview: Bool
    let perform: (IndexerAction) -> Void
    let more: () -> Void
    private var info: IndexerSnapshot { display.snapshot }
    private let teal = Color(red: 0.36, green: 0.90, blue: 0.77)
    private let blue = Color(red: 0.50, green: 0.73, blue: 1)
    private var active: Bool { info.running || info.watching }
    private var fraction: Double { min(1, max(0, Double(info.saved) / Double(max(1, info.total)))) }

    private func stat(_ label: String, _ number: Int, _ color: Color) -> some View {
        VStack(spacing: 4) {
            Text(number.formatted()).font(.system(size: 19, weight: .semibold, design: .rounded)).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.monospacedDigit().frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "photo.stack.fill").font(.system(size: 17))
                    .foregroundStyle(blue).frame(width: 34, height: 34)
                    .background(blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Photo Signal").font(.system(size: 15, weight: .semibold))
                    Text(preview ? "Indexer preview  ·  Sample data" : "Indexer").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: more) { Image(systemName: "ellipsis.circle").font(.title2).foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("More commands").accessibilityLabel("More commands")
            }
            HStack(spacing: 20) {
                ZStack {
                    Circle().stroke(.white.opacity(0.09), lineWidth: 7)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(AngularGradient(colors: [blue, teal], center: .center), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(info.total > 0 ? fraction.formatted(.percent.precision(.fractionLength(0))) : "—")
                        .font(.system(size: 19, weight: .semibold, design: .rounded)).monospacedDigit()
                }.frame(width: 78, height: 78).accessibilityLabel("Month saved")
                VStack(alignment: .leading, spacing: 6) {
                    Label(info.phase, systemImage: info.draining ? "hourglass" : (active ? "waveform" : "pause.circle.fill"))
                        .foregroundStyle(info.draining ? .orange : (active ? teal : blue)).font(.headline)
                    Text(info.month).font(.title3.weight(.medium))
                    Text("\(info.saved.formatted()) of \(info.total.formatted()) saved").foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
            }.padding(.horizontal, 8)
            Label(info.reportLabel, systemImage: "clock")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                stat("Waiting", info.waiting, .primary)
                Divider()
                stat("Unavailable", info.unavailable, .primary)
                Divider()
                stat("Need review", info.uncertain + info.failed, info.uncertain + info.failed > 0 ? .orange : teal)
            }.frame(height: 41).padding(.vertical, 12)
                .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
            VStack(spacing: 9) {
                HStack {
                    Text("Indexing budget").font(.headline)
                    Spacer()
                    Text(String(format: "$%.2f left", max(0, 35 - info.spent - info.held))).monospacedDigit()
                }
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        blue.frame(width: geo.size.width * min(1, max(0, info.spent / 35)))
                        Color.orange.frame(width: geo.size.width * min(1, max(0, info.held / 35)))
                        Color.white.opacity(0.12)
                    }
                }.frame(height: 6).clipShape(Capsule()).accessibilityHidden(true)
                HStack {
                    Text(String(format: "$%.2f estimated", info.spent)).foregroundStyle(blue)
                    Spacer()
                    Text(String(format: "$%.2f held", info.held)).foregroundStyle(.orange)
                    Spacer()
                    Text("$35 cap").foregroundStyle(.secondary)
                }.font(.caption).monospacedDigit()
            }
            Text(info.message).lineLimit(3).font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 45, alignment: .leading).help(info.message)
            Button { perform(.single) } label: {
                Label("Index one new photo", systemImage: "photo.badge.plus")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large).tint(.indigo)
                .disabled(active || preview || info.draining)
            Text("Recent photos · 1 paid Fireworks request max")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button { perform(.library) } label: {
                    Label("Library", systemImage: "square.grid.2x2").frame(maxWidth: .infinity)
                }.disabled(preview)
                Button { perform(active ? .pause : .details) } label: {
                    Label(active ? "Pause" : "Dashboard", systemImage: active ? "pause.fill" : "chart.bar")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).tint(.indigo).disabled(info.draining || (preview && active))
            }.controlSize(.large)
            HStack {
                Button("Review holds…") { perform(.holds) }.disabled(active || preview || info.draining)
                Spacer()
                if active {
                    Button("Dashboard") { perform(.details) }
                } else {
                    Button("Backfill…") { perform(.backfill) }.disabled(preview || info.draining)
                }
            }.font(.callout).buttonStyle(.link)
        }
        .padding(20).frame(width: 356)
        .background(LinearGradient(colors: [Color(red: 0.13, green: 0.16, blue: 0.22),
                                             Color(red: 0.075, green: 0.08, blue: 0.11)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .preferredColorScheme(.dark)
    }
}

@MainActor final class IndexerPopover: NSObject {
    private let popover = NSPopover()
    private let item: NSStatusItem
    private let menu: NSMenu

    init(item: NSStatusItem, menu: NSMenu, display: IndexerDisplay, preview: Bool = false,
         perform: @escaping (IndexerAction) -> Void) {
        self.item = item
        self.menu = menu
        super.init()
        let card = IndexerCard(display: display, preview: preview, perform: { [weak self] action in
            self?.popover.performClose(nil)
            perform(action)
        }, more: { [weak self] in self?.showMenu() })
        let host = NSHostingController(rootView: card)
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func showMenu() {
        popover.performClose(nil)
        guard let button = item.button else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else { show() }
    }

    func verifyPreview() -> Bool {
        guard popover.isShown, let view = popover.contentViewController?.view else { return false }
        view.layoutSubtreeIfNeeded()
        guard view.bounds.width >= 350, view.bounds.height >= 400, view.bounds.height <= 650,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.pixelsWide > 0 && bitmap.pixelsHigh > 0
    }

    func show() {
        guard let button = item.button, !popover.isShown else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
}
