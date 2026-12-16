import SwiftUI
import PhotoSignalCore

struct LibraryProfileView: View {
    let profile: LibraryProfile

    private func breakdown(_ title: String, _ values: [String:Int], _ total: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ForEach(values.keys.sorted(by: >), id: \.self) { key in
                let count = values[key] ?? 0
                HStack {
                    Text(key).frame(width: 95, alignment: .leading)
                    ProgressView(value: Double(count), total: Double(max(1, total))).tint(.teal)
                    Text(count.formatted()).monospacedDigit().frame(width: 85, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 21) {
                Text("Library profile").font(.largeTitle.bold())
                Text("\(profile.total.formatted()) photos   ·   \(profile.favorites.formatted()) favorites")
                    .font(.title3)
                ProgressView(value: Double(profile.classified), total: Double(max(1, profile.total))) {
                    Text("\(profile.classified.formatted()) classified   ·   \((profile.total - profile.classified).formatted()) missing or outdated")
                }
                Text("Across all months in this catalog. Counts use saved classifications matching each photo’s revision. Preview availability is checked separately.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if profile.classified > 0 {
                    Divider()
                    breakdown("Image types", profile.kinds, profile.classified)
                    breakdown("Scenes", profile.scenes, profile.classified)
                }
                if profile.total > 0 {
                    Divider()
                    breakdown("Photos by year", profile.years, profile.total)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(28)
        }.frame(minWidth: 440, idealWidth: 510, minHeight: 410, idealHeight: 620)
    }
}
