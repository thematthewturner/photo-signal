import Foundation
import CoreGraphics
import ImageIO
import CryptoKit

package enum PrintFailure: Error { case dimensions, undersized, invalidFace, allocation, profile, corrupt, duplicate, development, composition }

/// Pixel coordinates have a top-left origin. The source must already be upright.
package struct PrintFrame: Sendable {
    package let crop: CGRect
    package let canvas: CGRect
    package var bordered: Bool { canvas.size != crop.size }
    package var belowOptimal: Bool { min(canvas.width, canvas.height) < 2000 }

    package init(width: Int, height: Int, faces: [CGRect], fit: Bool = false, center: CGPoint? = nil) throws {
        guard (1...32000).contains(width), (1...32000).contains(height) else { throw PrintFailure.dimensions }
        guard min(width, height) >= 800 else { throw PrintFailure.undersized }
        let source = CGRect(x: 0, y: 0, width: width, height: height)
        guard faces.allSatisfy({ $0.size.width > 0 && $0.size.height > 0 && source.contains($0) })
        else { throw PrintFailure.invalidFace }
        let (across, down) = width > height ? (5, 4) : (4, 5)
        let unit = min(width / across, height / down)
        if let center, !source.contains(center) { throw PrintFailure.dimensions }
        func offset(_ length: Int, _ span: Int, _ focus: CGFloat?, _ ranges: [(CGFloat,CGFloat)]) -> Int? {
            let middle = focus.map { Int(($0 - Double(span)/2).rounded(.toNearestOrEven)) } ?? (length - span) / 2
            for margin in [Int((Double(span) * 0.03).rounded()), 0] {
                var low = 0, high = length - span
                for (start, end) in ranges {
                    low = max(low, Int(ceil(end)) + margin - span)
                    high = min(high, Int(floor(start)) - margin)
                }
                if low <= high { return min(high, max(low, middle)) }
            }
            return nil
        }
        if !fit, let x = offset(width, across * unit, center?.x, faces.map { ($0.minX, $0.maxX) }),
           let y = offset(height, down * unit, center?.y, faces.map { ($0.minY, $0.maxY) }) {
            crop = CGRect(x: x, y: y, width: across * unit, height: down * unit)
            canvas = CGRect(origin: .zero, size: crop.size)
        } else {
            let outer = max((width + across - 1) / across, (height + down - 1) / down)
            crop = source
            canvas = CGRect(x: 0, y: 0, width: outer * across, height: outer * down)
        }
        guard min(canvas.width, canvas.height) >= 800 else { throw PrintFailure.undersized }
        guard canvas.width * canvas.height <= 100_000_000 else { throw PrintFailure.allocation }
    }
}

package struct PrintProof: Sendable {
    package let frame: PrintFrame
    package let jpeg: Data
    package let edit: PrintDevelopment?
    package let similarity: PrintSimilarity

    package init(image: CGImage, faces: [CGRect], fit: Bool = false, autoEdit: Bool = false, composition: URL? = nil) throws {
        let center = try (fit ? nil : composition).map { try PrintComposition.center(image: image, faces: faces, script: $0) }
        let plan = try PrintFrame(width: image.width, height: image.height, faces: faces, fit: fit, center: center)
        similarity = try PrintSimilarity(image)
        guard let source = image.cropping(to: plan.crop),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: Int(plan.canvas.width), height: Int(plan.canvas.height),
                                     bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw PrintFailure.allocation }
        let translated = faces.map { $0.offsetBy(dx: -plan.crop.minX, dy: -plan.crop.minY) }
        edit = autoEdit ? try PrintDevelopment(image: source, faces: translated) : nil
        let developed = try edit?.render(source) ?? source
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(plan.canvas)
        bitmap.draw(developed, in: CGRect(x: floor((plan.canvas.width - plan.crop.width) / 2),
                                       y: floor((plan.canvas.height - plan.crop.height) / 2),
                                       width: plan.crop.width, height: plan.crop.height))
        let data = NSMutableData()
        guard let rendered = bitmap.makeImage(),
              let encoder = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)
        else { throw PrintFailure.allocation }
        CGImageDestinationAddImage(encoder, rendered, [kCGImageDestinationLossyCompressionQuality: 0.96] as CFDictionary)
        guard CGImageDestinationFinalize(encoder) else { throw PrintFailure.corrupt }
        frame = plan
        var encoded = data as Data
        // ImageIO may omit the default sRGB profile. Mpix needs an explicit ICC segment.
        if encoded.range(of: Data("ICC_PROFILE\0".utf8)) == nil {
            guard encoded.starts(with: [0xff, 0xd8]), let profile = space.copyICCData() as Data?,
                  profile.count <= 65519 else { throw PrintFailure.profile }
            let length = profile.count + 16
            var segment = Data([0xff, 0xe2, UInt8(length >> 8), UInt8(length & 255)])
            segment.append(Data("ICC_PROFILE\0".utf8))
            segment.append(contentsOf: [1, 1])
            segment.append(profile)
            encoded.insert(contentsOf: segment, at: 2)
        }
        jpeg = encoded
        try Self.verify(jpeg)
    }

    package static func verify(_ data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.jpeg", CGImageSourceGetCount(source) == 1,
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw PrintFailure.corrupt }
        let short = min(decoded.width, decoded.height), long = max(decoded.width, decoded.height)
        guard short >= 800, short * 5 == long * 4 else { throw PrintFailure.dimensions }
        guard decoded.colorSpace?.model == .rgb,
              let fields = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let profile = fields[kCGImagePropertyProfileName] as? String,
              profile.lowercased().contains("srgb"), fields[kCGImagePropertyGPSDictionary] == nil,
              data.range(of: Data("ICC_PROFILE\0".utf8)) != nil else { throw PrintFailure.profile }
    }

    package func publish(rank: Int, folder: URL, hashes: inout Set<Data>) throws {
        guard (1...9999).contains(rank) else { throw PrintFailure.dimensions }
        let digest = Data(SHA256.hash(data: jpeg))
        guard !hashes.contains(digest) else { throw PrintFailure.duplicate }
        let file = folder.appendingPathComponent(String(format: "%03d_8x10.jpg", rank))
        try jpeg.write(to: file, options: .withoutOverwriting)
        do {
            let saved = try Data(contentsOf: file)
            guard Data(SHA256.hash(data: saved)) == digest else { throw PrintFailure.corrupt }
            try Self.verify(saved)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        hashes.insert(digest)
    }
}
