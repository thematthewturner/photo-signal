import Foundation
import ImageIO
import CoreGraphics
import PhotoSignalCore

func checkPrint(root: URL) throws {
    func sample(_ red: Int, width: Int = 100) throws -> PrintSimilarity {
        let bitmap = CGContext(data: nil, width: width, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        bitmap.setFillColor(red: CGFloat(red) / 255, green: 0.3, blue: 0.8, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: 100))
        return try PrintSimilarity(bitmap.makeImage()!)
    }
    var saved = PrintSimilarity.Saved()
    let first = try sample(100), close = try sample(104), other = try sample(105)
    let differentAspect = try sample(100, width: 103), almost = try sample(101)
    let day = "2000-01-02"
    precondition(saved.matchingRank(first, date: day) == nil)
    saved.record(first, rank: 3, date: day + "T08:00:00Z")
    precondition(saved.matchingRank(close, date: day) == 3)
    precondition(saved.matchingRank(other, date: day) == nil)
    precondition(saved.matchingRank(close, date: "2000-01-03") == nil)
    precondition(saved.matchingRank(almost, date: "2000-01-03") == 3)
    precondition(saved.matchingRank(differentAspect, date: day) == nil)
    precondition(saved.matchingRank(close, date: "") == nil)
    let left = CGRect(x: 2, y: 200, width: 200, height: 100)
    let right = CGRect(x: 1620, y: 300, width: 150, height: 140)
    let shifted = try PrintFrame(width: 1800, height: 1000, faces: [right])
    precondition(!shifted.bordered && shifted.crop.contains(right) && shifted.belowOptimal)
    let portrait = try PrintFrame(width: 2400, height: 3600, faces: [])
    precondition(!portrait.belowOptimal && portrait.crop.height == 3000)
    do {
        _ = try PrintFrame(width: 799, height: 1200, faces: [], fit: true)
        fatalError("Undersized image accepted")
    } catch PrintFailure.undersized {}
    do {
        _ = try PrintFrame(width: 1200, height: 1000, faces: [right])
        fatalError("Bad detection accepted")
    } catch PrintFailure.invalidFace {}
    let ctx = CGContext(data: nil, width: 1800, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let dark = try PrintDevelopment(image: ctx.makeImage()!, faces: [])
    precondition(dark.exposure == 0.30 && dark.denoise && dark.shadows == 24 && dark.contrast == 7)
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 1800, height: 1000))
    let bright = try PrintDevelopment(image: ctx.makeImage()!, faces: [])
    precondition(bright.exposure == -0.18 && !bright.denoise && bright.highlights == 24)
    ctx.setFillColor(gray: 0, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 700, width: 300, height: 300))
    let subject = try PrintDevelopment(image: ctx.makeImage()!, faces: [left])
    precondition(subject.exposure == 0.13 && !subject.denoise)
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("tools/print/vendor/smartcrop.js")
    let focus = try PrintComposition.center(image: ctx.makeImage()!, faces: [left], script: script)
    precondition(focus.x < 900)
    let composed = try PrintProof(image: ctx.makeImage()!, faces: [right], composition: script)
    precondition(composed.frame.crop.contains(right))
    let corrupt = root.appendingPathComponent("tampered.js")
    try Data("throw 1".utf8).write(to: corrupt)
    do {
        _ = try PrintComposition.center(image: ctx.makeImage()!, faces: [], script: corrupt)
        fatalError("Unverified script accepted")
    } catch PrintFailure.composition {}
    if CommandLine.arguments.contains("--rawtherapee") {
        let edited = try PrintProof(image: ctx.makeImage()!, faces: [left,right], autoEdit: true, composition: script)
        precondition(edited.frame.bordered && edited.edit != nil)
        try PrintProof.verify(edited.jpeg)
        ctx.setFillColor(red: 0.25, green: 0.25, blue: 0.25, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 1800, height: 1000))
        let plain = try PrintProof(image: ctx.makeImage()!, faces: [], fit: true)
        let corrected = try PrintProof(image: ctx.makeImage()!, faces: [], fit: true, autoEdit: true)
        func luminance(_ proof: PrintProof, y: Int) -> Int {
            let source = CGImageSourceCreateWithData(proof.jpeg as CFData, nil)!
            let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            let patch = decoded.cropping(to: CGRect(x: 900, y: y, width: 8, height: 8))!
            let gray = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                 space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            gray.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Int(gray.data!.load(as: UInt8.self))
        }
        precondition(luminance(corrected, y: 720) > luminance(plain, y: 720))
        precondition(luminance(corrected, y: 50) >= 253)
        print("RawTherapee synthetic proof passed")
    }
    let proof = try PrintProof(image: ctx.makeImage()!, faces: [left,right])
    precondition(proof.frame.bordered && proof.frame.canvas.height == 1440)
    var hashes = Set<Data>()
    try proof.publish(rank: 1, folder: root, hashes: &hashes)
    do {
        try proof.publish(rank: 2, folder: root, hashes: &hashes)
        fatalError("Duplicate accepted")
    } catch PrintFailure.duplicate {}
    precondition(!FileManager.default.fileExists(atPath: root.appendingPathComponent("002_8x10.jpg").path))
    do {
        try PrintProof.verify(Data(proof.jpeg.prefix(64)))
        fatalError("Truncated JPEG accepted")
    } catch PrintFailure.corrupt {}
}
