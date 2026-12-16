import AppKit
import Photos
import PhotoSignalCore

extension Library {
    /// Display only. A fresh render cannot substitute for hash-verified AI input.
    func displayThumbnail(_ photo: Photo, month: String, size: Int) throws -> CGImage {
        do { return try thumbnail(photo, month: month, size: size) }
        catch CatalogIssue.missing {
            guard base.standardizedFileURL.path == CatalogScan.base.standardizedFileURL.path,
                  !Thread.isMainThread else { throw CatalogIssue.missing }
            let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard access == .authorized || access == .limited else { throw CatalogIssue.missing }
            let asset = try CurrentRender.asset(photo)
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            options.version = .current
            options.resizeMode = .fast
            options.deliveryMode = .highQualityFormat
            final class Box: @unchecked Sendable {
                let lock = NSLock()
                var image: CGImage?
            }
            let box = Box(), ready = DispatchSemaphore(value: 0)
            let manager = PHImageManager.default()
            let request = manager.requestImage(for: asset, targetSize: CGSize(width: size, height: size),
                                               contentMode: .aspectFit, options: options) { image, info in
                guard info?[PHImageResultIsDegradedKey] as? Bool != true else { return }
                if info?[PHImageErrorKey] == nil, info?[PHImageCancelledKey] as? Bool != true {
                    box.lock.withLock { box.image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
                }
                ready.signal()
            }
            guard ready.wait(timeout: .now() + 3) == .success else {
                manager.cancelImageRequest(request)
                throw CatalogIssue.missing
            }
            guard let image = box.lock.withLock({ box.image }),
                  PHPhotoLibrary.authorizationStatus(for: .readWrite) == access,
                  try CurrentRender.asset(photo).localIdentifier == photo.id else { throw CatalogIssue.missing }
            return image
        }
    }
}
