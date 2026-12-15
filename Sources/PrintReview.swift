import AppKit
import CoreImage
import Photos
import Vision
import PhotoSignalCore

private enum RenderIssue: Error { case inaccessible, timedOut, unavailable, changed }

private enum CurrentRender {
    static func asset(_ photo: Photo) throws -> PHAsset {
        guard let revision = photo.revision, !revision.isEmpty,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [photo.id], options: nil).firstObject,
              !asset.isHidden, asset.mediaType == .image, let date = asset.modificationDate,
              ISO8601DateFormatter().string(from: date) == revision else { throw RenderIssue.changed }
        return asset
    }

    // A serial worker waits for the final current-version render, never a degraded preview.
    static func proof(_ photo: Photo, network: Bool, fit: Bool, autoEdit: Bool) throws -> PrintProof {
        let source = try asset(photo)
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = network
        let ready = DispatchSemaphore(value: 0)
        let manager = PHImageManager.default()
        final class Result: @unchecked Sendable {
            let lock = NSLock()
            var image: CIImage?
        }
        let result = Result()
        let request = manager.requestImageDataAndOrientation(for: source, options: options) { bytes, _, orientation, info in
            if info?[PHImageResultIsDegradedKey] as? Bool == true { return }
            if let bytes, info?[PHImageErrorKey] == nil, info?[PHImageCancelledKey] as? Bool != true {
                result.lock.withLock { result.image = CIImage(data: bytes)?.oriented(orientation) }
            }
            ready.signal()
        }
        guard ready.wait(timeout: .now() + 60) == .success else {
            manager.cancelImageRequest(request)
            throw RenderIssue.timedOut
        }
        guard let image = result.lock.withLock({ result.image }) else { throw RenderIssue.unavailable }
        _ = try asset(photo)
        let size = image.extent.size
        guard size.width * size.height <= 100_000_000 else { throw PrintFailure.allocation }
        let detector = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(ciImage: image).perform([detector])
        let boxes = (detector.results ?? []).map { face in
            let b = face.boundingBox
            return CGRect(x: b.minX * size.width, y: (1 - b.maxY) * size.height,
                          width: b.width * size.width, height: b.height * size.height)
                .intersection(CGRect(origin: .zero, size: size))
        }
        let context = CIContext(options: [.cacheIntermediates:false])
        guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: rgb)
        else { throw PrintFailure.allocation }
        let script = Bundle.main.url(forResource: "smartcrop", withExtension: "js")
        guard fit || script != nil else { throw PrintFailure.composition }
        return try PrintProof(image: cg, faces: boxes, fit: fit, autoEdit: autoEdit, composition: script)
    }
}

@MainActor enum PrintReview {
    static func start(_ photos: [Photo], library: Library) async {
        let setup = NSAlert()
        setup.messageText = "Review \(photos.count) prints for Mpix"
        setup.informativeText = "Read current full-resolution versions from Photos. Review each 8×10 proof before writing a local sRGB JPEG. No uploads, orders or edits to Photos."
        let cloud = NSButton(checkboxWithTitle: "Allow iCloud downloads for this batch", target: nil, action: nil)
        let full = NSButton(checkboxWithTitle: "Fit entire frames with white borders", target: nil, action: nil)
        let deduplicate = NSButton(checkboxWithTitle: "Skip near duplicates of saved prints", target: nil, action: nil)
        let edit = NSButton(checkboxWithTitle: "Auto edit with RawTherapee", target: nil, action: nil)
        edit.isEnabled = PrintDevelopment.available
        edit.toolTip = edit.isEnabled ? "Adjust tone, color and sharpness locally before proofing." :
            "Requires RawTherapee in Applications."
        let stack = NSStackView(views: [cloud,full,deduplicate,edit])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame.size = stack.fittingSize
        setup.accessoryView = stack
        setup.addButton(withTitle: "Cancel")
        setup.addButton(withTitle: "Choose Destination…")
        guard setup.runModal() == .alertSecondButtonReturn else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Create Print Folder Here"
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard access == .authorized || access == .limited else {
            message("Photos access required", "No prints were created.")
            return
        }
        let directory = parent.appendingPathComponent("Mpix 8x10 " + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                     attributes: [.posixPermissions: 0o700])
        } catch { message("Cannot create print folder", "Choose a writable destination."); return }
        var hashes = Set<Data>()
        var saved = PrintSimilarity.Saved()
        var bordered = 0, belowOptimal = 0, duplicates = 0
        let autoEdit = edit.state == .on
        let skipMatches = deduplicate.state == .on
        var report = [String]()
        let network = cloud.state == .on, fit = full.state == .on
        for (offset, photo) in photos.enumerated() {
            let rank = offset + 1
            do {
                let proof = try await Task.detached(priority: .userInitiated) {
                    guard try library.reviewedPhotos(month: photo.month, ids: [photo.id]) == [photo] else {
                        throw RenderIssue.changed
                    }
                    return try autoreleasepool { try CurrentRender.proof(photo, network: network, fit: fit, autoEdit: autoEdit) }
                }.value
                let frame = proof.frame
                var detail = "\(Int(frame.canvas.width)) × \(Int(frame.canvas.height)) · " +
                    (frame.bordered ? "White border" : "Crop") + (frame.belowOptimal ? " · Below optimal" : " · Optimal")
                if let adjustment = proof.edit {
                    detail += String(format: " · RawTherapee %+.2f EV", adjustment.exposure)
                    if adjustment.denoise { detail += " · Mild noise reduction" }
                }
                let match = saved.matchingRank(proof.similarity, date: photo.date)
                if let match, skipMatches {
                    duplicates += 1
                    report.append("\(rank) skipped · near duplicate of rank \(match)")
                    continue
                }
                let warning = match.map { "\nSimilar to saved rank \($0). Check before saving." } ?? ""
                let alert = NSAlert()
                alert.messageText = "Print \(rank) of \(photos.count)"
                alert.informativeText = detail + warning + "\nCheck the edges and faces before saving."
                guard let image = NSImage(data: proof.jpeg) else { throw PrintFailure.corrupt }
                let preview = NSImageView(frame: NSRect(x: 0, y: 0, width: 480, height: 380))
                preview.image = image
                preview.imageScaling = .scaleProportionallyUpOrDown
                alert.accessoryView = preview
                alert.addButton(withTitle: "Save JPEG")
                alert.addButton(withTitle: "Skip")
                alert.addButton(withTitle: "Stop Batch")
                let decision = alert.runModal()
                if decision == .alertThirdButtonReturn { report.append("\(rank)–\(photos.count) stopped"); break }
                guard decision == .alertFirstButtonReturn else { report.append("\(rank) skipped"); continue }
                let prior = hashes
                hashes = try await Task.detached {
                    _ = try CurrentRender.asset(photo)
                    var updated = prior
                    try proof.publish(rank: rank, folder: directory, hashes: &updated)
                    return updated
                }.value
                saved.record(proof.similarity, rank: rank, date: photo.date)
                if frame.bordered { bordered += 1 }
                if frame.belowOptimal { belowOptimal += 1 }
                report.append("\(rank) saved · " + detail)
            } catch PrintFailure.duplicate { duplicates += 1; report.append("\(rank) skipped · duplicate") }
            catch PrintFailure.composition { report.append("\(rank) skipped · Smartcrop unavailable. Try full-frame fit.") }
            catch PrintFailure.development { report.append("\(rank) skipped · RawTherapee edit failed") }
            catch PrintFailure.undersized { report.append("\(rank) skipped · below minimum resolution") }
            catch RenderIssue.timedOut { report.append("\(rank) skipped · request timed out") }
            catch RenderIssue.changed { report.append("\(rank) skipped · changed or inaccessible") }
            catch RenderIssue.unavailable { report.append("\(rank) skipped · render unavailable") }
            catch { report.append("\(rank) failed · check source and destination") }
        }
        report.insert("\(bordered) bordered · \(belowOptimal) below optimal · \(duplicates) duplicates skipped\n", at: 0)
        message("Saved \(hashes.count) of \(photos.count) prints", report.joined(separator: "\n"), folder: directory)
    }

    private static func message(_ title: String, _ text: String, folder: URL? = nil) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "Done")
        if folder != nil { alert.addButton(withTitle: "Show in Finder") }
        if alert.runModal() == .alertSecondButtonReturn, let folder { NSWorkspace.shared.open(folder) }
    }
}
