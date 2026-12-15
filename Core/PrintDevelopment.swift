import Foundation
import ImageIO
import CoreGraphics

/// Match prepare_print.py's bounded corrections on the upright crop, before borders.
package struct PrintDevelopment {
    static let executable = URL(fileURLWithPath: "/Applications/RawTherapee.app/Contents/MacOS/rawtherapee-cli")
    package static var available: Bool { FileManager.default.isExecutableFile(atPath: executable.path) }
    package let exposure: Double
    package let shadows, highlights, contrast: Int
    package let red, blue: Double
    package let denoise: Bool

    package init(image: CGImage, faces: [CGRect]) throws {
        let scale = min(1, 384 / Double(max(image.width, image.height)))
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                  bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue |
                  CGBitmapInfo.byteOrder32Big.rawValue), let data = context.data else { throw PrintFailure.allocation }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        defer { withExtendedLifetime(context) {} }
        var histogram = [Int](repeating: 0, count: 256)
        var gray = [Int](), reds = [Double](), blues = [Double]()
        for i in 0..<(w*h) {
            let r = Int(pixels[4*i]), g = Int(pixels[4*i+1]), b = Int(pixels[4*i+2])
            let y = (299*r + 587*g + 114*b + 500) / 1000
            histogram[y] += 1
            gray.append(y)
            if g > 125, g < 238, max(r,g,b) - min(r,g,b) <= 18 {
                reds.append(Double(r-g))
                blues.append(Double(b-g))
            }
        }
        func percentile(_ q: Double) -> Double {
            var total = 0
            for (level, count) in histogram.enumerated() {
                total += count
                if Double(total) >= q * Double(w*h) { return Double(level) }
            }
            return 255
        }
        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            return (sorted[(sorted.count-1)/2] + sorted[sorted.count/2]) / 2
        }
        var subjects = [Double]()
        for face in faces {
            guard CGRect(x: 0, y: 0, width: image.width, height: image.height).contains(face),
                  face.width > 0, face.height > 0 else { throw PrintFailure.invalidFace }
            let box = face.insetBy(dx: face.width / 4, dy: face.height / 4)
            let sx = Double(w) / Double(image.width), sy = Double(h) / Double(image.height)
            let x0 = Int((box.minX*sx).rounded()), x1 = Int((box.maxX*sx).rounded())
            let y0 = Int((box.minY*sy).rounded()), y1 = Int((box.maxY*sy).rounded())
            guard x1 > x0, y1 > y0 else { continue }
            var sum = 0
            for y in y0..<y1 { for x in x0..<x1 { sum += gray[y*w+x] } }
            subjects.append(Double(sum) / Double((x1-x0)*(y1-y0)))
        }
        let dark = percentile(0.12), mid = percentile(0.5), bright = percentile(0.97)
        let subject = subjects.isEmpty ? mid : median(subjects)
        exposure = (100 * max(-0.18, min(bright < 232 ? 0.30 : 0.13, (122-subject)/170))).rounded(.toNearestOrEven) / 100
        shadows = Int(max(0,min(24,(46-dark)*0.48 + max(0,112-subject)*0.2)).rounded(.toNearestOrEven))
        highlights = Int(max(0,min(24,(bright-209)*0.60)).rounded(.toNearestOrEven))
        contrast = Int(max(0,min(7,(148-(bright-dark))/11)).rounded(.toNearestOrEven))
        func curve(_ values: [Double]) -> Double {
            guard Double(values.count) >= Double(w*h)*0.06 else { return 0.5 }
            return ((0.5 - min(0.018,max(-0.018,median(values)/420))) * 1000).rounded(.toNearestOrEven) / 1000
        }
        red = curve(reds)
        blue = curve(blues)
        denoise = mid < 100 && dark < 36 && exposure > 0.12
    }

    private var profile: String {
        """
        [Version]
        Version=357
        [Exposure]
        Auto=false
        Compensation=\(exposure)
        Contrast=\(contrast)
        [Shadows & Highlights]
        Enabled=true
        Shadows=\(shadows)
        Highlights=\(highlights)
        Radius=60
        [RGB Curves]
        Enabled=true
        LumaMode=false
        rCurve=1;0;0;0.5;\(red);1;1;
        gCurve=0;
        bCurve=1;0;0;0.5;\(blue);1;1;
        [Directional Pyramid Denoising]
        Enabled=\(denoise)
        Luma=6
        LMethod=SLI
        Chroma=8
        CMethod=MAN
        C2Method=MANU
        Method=Lab
        [Sharpening]
        Enabled=true
        Method=usm
        Radius=0.55
        Amount=\(denoise ? 58 : 74)
        [Color Management]
        OutputProfile=RTv4_sRGB
        OutputProfileIntent=Relative

        """
    }

    func render(_ crop: CGImage) throws -> CGImage {
        try Task.checkCancellation()
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let png = dir.appendingPathComponent("crop.png"), tif = dir.appendingPathComponent("proof.tif")
        let pp3 = dir.appendingPathComponent("auto.pp3")
        try profile.write(to: pp3, atomically: true, encoding: .utf8)
        guard let encoder = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)
        else { throw PrintFailure.development }
        CGImageDestinationAddImage(encoder, crop, nil)
        guard CGImageDestinationFinalize(encoder) else { throw PrintFailure.development }
        let job = Process()
        job.executableURL = Self.executable
        job.currentDirectoryURL = dir
        job.arguments = ["-o", tif.path, "-t", "-b8", "-p", pp3.path, "-c", png.path]
        job.environment = ["OMP_NUM_THREADS":"3", "HOME":dir.path, "TMPDIR":dir.path,
                           "XDG_CONFIG_HOME":dir.path, "XDG_CACHE_HOME":dir.path, "PATH":"/usr/bin:/bin"]
        job.standardOutput = FileHandle.nullDevice
        job.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        job.terminationHandler = { _ in finished.signal() }
        try job.run()
        let deadline = ContinuousClock.now.advanced(by: .seconds(180))
        while finished.wait(timeout: .now() + 0.25) == .timedOut {
            if Task.isCancelled || ContinuousClock.now >= deadline {
                if job.isRunning { job.terminate() }
                if finished.wait(timeout: .now() + 2) == .timedOut, job.isRunning {
                    kill(job.processIdentifier, SIGKILL)
                }
                job.waitUntilExit()
                throw PrintFailure.development
            }
        }
        guard job.terminationStatus == 0,
              let source = CGImageSourceCreateWithURL(tif as CFURL, nil),
              CGImageSourceGetType(source) as String? == "public.tiff",
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              props[kCGImagePropertyProfileName] != nil,
              props[kCGImagePropertyPixelWidth] as? Int == crop.width,
              props[kCGImagePropertyPixelHeight] as? Int == crop.height,
              let result = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              result.colorSpace?.model == .rgb else { throw PrintFailure.development }
        return result
    }
}
