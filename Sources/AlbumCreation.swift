import AppKit
import Photos
import PhotoSignalCore

enum AlbumCreation {
    @MainActor static func review(month: String, ids: [String], proposed: String,
                                  selected: [Photo]? = nil) async -> String? {
        let library = Library(base: CatalogScan.base)
        do {
            let photos = try await Task.detached { try library.reviewedPhotos(month: month, ids: ids) }.value
            guard selected == nil || selected == photos else { return nil }
            let alert = NSAlert()
            alert.messageText = "Create an album in Apple Photos?"
            alert.informativeText = "Add references to \(photos.count) selected photos from \(month). Originals will stay unchanged."
            let title = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
            title.placeholderString = "Album name"
            title.stringValue = proposed
            alert.accessoryView = title
            alert.window.initialFirstResponder = title
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Create Album")
            guard alert.runModal() == .alertSecondButtonReturn else { return nil }
            let review = try AlbumReview(title: title.stringValue, selected: photos, allowed: Set(photos))
            let auth = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard auth == .authorized || auth == .limited else { return nil }
            return try await Task.detached {
                let current = try library.reviewedPhotos(month: month, ids: ids)
                let options = PHFetchOptions()
                options.includeHiddenAssets = false
                let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: options)
                var assets = [String:PHAsset]()
                var revisions = [String:String]()
                let formatter = ISO8601DateFormatter()
                for i in 0..<fetched.count {
                    let asset = fetched.object(at: i)
                    guard !asset.isHidden, asset.mediaType == .image, let date = asset.modificationDate else {
                        throw CatalogIssue.invalid
                    }
                    assets[asset.localIdentifier] = asset
                    revisions[asset.localIdentifier] = formatter.string(from: date)
                }
                try review.commit(confirmed: true, current: current, accessible: revisions) { name, ordered in
                    let references = ordered.compactMap { assets[$0] }
                    guard references.count == ordered.count,
                          PHPhotoLibrary.authorizationStatus(for: .readWrite) == auth else { throw CatalogIssue.invalid }
                    try PHPhotoLibrary.shared().performChangesAndWait {
                        PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
                            .addAssets(references as NSArray)
                    }
                }
                return review.title
            }.value
        } catch { return nil }
    }
}
