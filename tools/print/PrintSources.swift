import AppKit
import CoreImage
import Photos
import Vision

// Input is a JSON array of ranked PhotoKit identifiers. Keep rank even if an asset is unavailable.
let ids = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
if access == .notDetermined {
    let ready = DispatchSemaphore(value: 0)
    PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in ready.signal() }
    while ready.wait(timeout: .now()) == .timedOut { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
}
let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
guard [.authorized, .limited].contains(status) else {
    fputs("Full-resolution export requires Photos access (status \(status.rawValue)).\n", stderr)
    exit(3)
}
let context = CIContext(options: [.cacheIntermediates: false])
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let options = PHImageRequestOptions()
options.version = .current
options.deliveryMode = .highQualityFormat
options.isNetworkAccessAllowed = true
options.isSynchronous = true
for (index, id) in ids.enumerated() {
    do {
        try autoreleasepool {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
                throw NSError(domain: "Missing Photos asset at rank \(index + 1)", code: 1)
            }
            var received: CIImage?
            var failure: Error?
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, orientation, info in
                failure = info?[PHImageErrorKey] as? Error
                if let data = data { received = CIImage(data: data)?.oriented(orientation) }
            }
            if let failure = failure { throw failure }
            guard let image = received else { throw NSError(domain: "Missing full-resolution image at rank \(index + 1)", code: 1) }
            let prefix = String(format: "%03d", index + 1)
            try context.writePNGRepresentation(of: image, to: folder.appendingPathComponent(prefix + ".png"),
                                               format: .RGBA8, colorSpace: srgb)
            let detect = VNDetectFaceRectanglesRequest()
            try VNImageRequestHandler(ciImage: image).perform([detect])
            let boxes = (detect.results ?? []).map { face -> [Double] in
                let b = face.boundingBox
                return [b.minX, 1 - b.maxY, b.maxX, 1 - b.minY]
            }
            try JSONEncoder().encode(boxes).write(to: folder.appendingPathComponent(prefix + ".json"))
            print("Fetched rank \(index + 1): \(Int(image.extent.width)) × \(Int(image.extent.height))")
            fflush(stdout)
        }
    } catch {
        let rank = index + 1
        let message = "Rank \(rank): \(error.localizedDescription)"
        fputs(message + "\n", stderr)
    }
}
