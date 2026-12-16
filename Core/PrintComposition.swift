import CoreGraphics
import Foundation
import JavaScriptCore
import CryptoKit

/// Execute the bundled Smartcrop distribution in an isolated JS context.
/// Only an upright 384px thumbnail and face rectangles enter the context.
package enum PrintComposition {
    package static func center(image: CGImage, faces: [CGRect], script: URL) throws -> CGPoint {
        let scale = min(1, 384 / Double(max(image.width, image.height)))
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        guard let rgb = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                  bytesPerRow: w * 4, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                    CGBitmapInfo.byteOrder32Big.rawValue),
              let js = JSContext() else { throw PrintFailure.composition }
        bitmap.interpolationQuality = .high
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        js.evaluateScript("var exports = {};")
        let code = try Data(contentsOf: script)
        guard SHA256.hash(data: code).map({ String(format: "%02x", $0) }).joined() ==
            "fbc74cd1edd245b335af2404b5b55e29dca3f0c22053a4b6027df1ae05c340c7" else { throw PrintFailure.composition }
        js.evaluateScript(String(decoding: code, as: UTF8.self))
        guard js.exception == nil, let pixels = js.evaluateScript("new Uint8ClampedArray(\(w*h*4))"),
              let buffer = JSObjectGetTypedArrayBytesPtr(js.jsGlobalContextRef, pixels.jsValueRef, nil),
              let bytes = bitmap.data else { throw PrintFailure.composition }
        memcpy(buffer, bytes, w*h*4)
        let sx = Double(w) / Double(image.width), sy = Double(h) / Double(image.height)
        let boosts = faces.map { box in
            ["x":floor(box.minX*sx), "y":floor(box.minY*sy),
             "width":ceil(box.width*sx), "height":ceil(box.height*sy), "weight":1.0]
        }
        let select = js.evaluateScript("""
            (function(bytes,w,h,wide,boost) {
                const smartcrop = exports.smartcrop;
                const input = new smartcrop.ImgData(w,h,bytes);
                const open = value => ({then: f => open(f(value))});
                let box;
                smartcrop.crop(input, {width:wide?5:4, height:wide?4:5, boost,
                    prescale:false, minScale:1, step:2,
                    imageOperations:{open,getData:open}}, result => {box=result.topCrop;});
                return [box.x+box.width/2, box.y+box.height/2];
            })
            """)
        guard let result = select?.call(withArguments: [pixels, w, h, image.width > image.height, boosts]),
              js.exception == nil, let point = result.toArray() as? [Double], point.count == 2,
              (0...Double(w)).contains(point[0]), (0...Double(h)).contains(point[1])
        else { throw PrintFailure.composition }
        return CGPoint(x: point[0]/sx, y: point[1]/sy)
    }
}
