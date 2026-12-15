import CoreGraphics
import Foundation

/// Compare upright source renders before framing or adding a white border.
package struct PrintSimilarity: Sendable {
    private let aspect: Double
    private let pixels: [UInt8]

    package init(_ image: CGImage) throws {
        aspect = Double(image.width) / Double(image.height)
        guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
              let sample = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
                                     bytesPerRow: 128, space: rgb,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let bytes = sample.data else { throw PrintFailure.allocation }
        sample.interpolationQuality = .high
        sample.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        pixels = Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: 4096))
    }

    private func matches(_ other: Self, sameDay: Bool) -> Bool {
        guard abs(aspect - other.aspect) < 0.02 else { return false }
        let limit = sameDay ? 4096 : 1536
        for channel in 0..<3 {
            var sum = 0
            for index in stride(from: channel, to: pixels.count, by: 4) {
                sum += abs(Int(pixels[index]) - Int(other.pixels[index]))
                if sum > limit { return false }
            }
        }
        return true
    }

    package struct Saved: Sendable {
        private var entries: [(Int, String, PrintSimilarity)] = []
        package init() {}

        package mutating func record(_ sample: PrintSimilarity, rank: Int, date: String) {
            entries.append((rank, String(date.prefix(10)), sample))
        }

        package func matchingRank(_ sample: PrintSimilarity, date: String) -> Int? {
            let day = String(date.prefix(10))
            let dated = day.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil
            return entries.first { sample.matches($0.2, sameDay: dated && day == $0.1) }?.0
        }
    }
}
