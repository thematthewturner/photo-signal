import Foundation
import CoreGraphics
import PhotoSignalCore

func checkPrint(root: URL) throws {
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
