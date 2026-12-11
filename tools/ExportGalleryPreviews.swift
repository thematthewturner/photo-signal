import AppKit
import Photos

let args = CommandLine.arguments
guard args.count == 3 else { exit(2) }
let identifiers = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
let output = URL(fileURLWithPath: args[2], isDirectory: true)
var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
if status == .notDetermined {
    let ready = DispatchSemaphore(value: 0)
    PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in ready.signal() }
    while ready.wait(timeout: .now()) == .timedOut {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
}
guard status == .authorized || status == .limited else {
    fputs("PhotoKit access unavailable to this exporter (status \(status.rawValue)).\n", stderr)
    exit(3)
}
let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
let options = PHImageRequestOptions()
options.isSynchronous = true
options.isNetworkAccessAllowed = true
options.deliveryMode = .highQualityFormat
options.resizeMode = .exact
for index in 0..<assets.count {
    autoreleasepool {
        let asset = assets.object(at: index)
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 2048, height: 2048),
                                              contentMode: .aspectFit, options: options) { image, _ in
            guard let image, let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.87]) else { return }
            let name = asset.localIdentifier.replacingOccurrences(of: "/", with: "_") + ".jpg"
            try? jpeg.write(to: output.appendingPathComponent(name), options: .atomic)
        }
    }
}
