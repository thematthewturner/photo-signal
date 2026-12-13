import CryptoKit
import Foundation
import ImageIO
import PhotoSignalCore

actor OfflineService: ModelTransport {
    private(set) var calls = 0
    let response: Data?
    init(response: Data?) { self.response = response }

    func send(_ body: Data) async throws -> Data {
        calls += 1
        precondition(!String(decoding: body, as: UTF8.self).contains("PRIVATE"))
        let object = try JSONSerialization.jsonObject(with: body) as! [String:Any]
        let messages = object["messages"] as! [[String:Any]]
        let content = messages[1]["content"] as! [[String:Any]]
        precondition(content.count == 2)
        let uri = (content[1]["image_url"] as! [String:String])["url"]!
        let data = Data(base64Encoded: String(uri.split(separator: ",")[1]))!
        precondition(data.range(of: Data("PRIVATE".utf8)) == nil)
        let image = CGImageSourceCreateWithData(data as CFData, nil)!
        let fields = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as! [CFString:Any]
        precondition(fields[kCGImagePropertyGPSDictionary] == nil)
        guard let response else { throw URLError(.timedOut) }
        return response
    }
}

func fixtureJPEG() throws -> Data {
    let buffer = NSMutableData()
    let destination = CGImageDestinationCreateWithData(buffer, "public.jpeg" as CFString, 1, nil)!
    let image = CGContext(data: nil, width: 16, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    CGImageDestinationAddImage(destination, image.makeImage()!, [
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription:"PRIVATE"],
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 1.25, kCGImagePropertyGPSLatitudeRef:"N"]
    ] as CFDictionary)
    precondition(CGImageDestinationFinalize(destination))
    return buffer as Data
}

let syntheticClassification = """
{"schema_version":"1.0","caption":"Test frame","search_phrases":["frame"],
 "scene":{"indoor_outdoor":"unclear","settings":[],"background_elements":[],"lighting":[],"weather_visible":[]},
 "activities":[],"objects":[],"people":{"visible_count":null,"count_uncertain":true,"composition":[],"clothing_and_carried_items":[]},
 "animals":[],"relationships":[],"visible_text":[],"image_type":"photo",
 "quality":{"blur":"none","exposure_issue":"none","obstruction":"none"},
 "uncertainties":[],"needs_higher_resolution":false,"higher_resolution_reason":null}
"""

func fixtureContract() throws -> IndexContract {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("contracts")
    return try IndexContract(prompt: Data(contentsOf: root.appendingPathComponent("photo-classification-prompt.txt")),
                             schema: Data(contentsOf: root.appendingPathComponent("photo-classification.schema.json")))
}

func fixtureResponse(_ raw: String) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "usage":["prompt_tokens":100,"completion_tokens":80],
        "choices":[["finish_reason":"stop","message":["content":raw]]]
    ] as [String:Any])
}

func checkTransport(root: URL) async throws {
    let contract = try fixtureContract()
    let bytes = try fixtureJPEG()
    precondition(bytes.range(of: Data("PRIVATE".utf8)) != nil)
    let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    let input = IndexInput(asset: "PRIVATE-ID", version: "PRIVATE-DATE", preview: hash, path: "PRIVATE", sample: "PRIVATE")
    for bad in [
        syntheticClassification.replacingOccurrences(of: "null,", with: "true,"),
        syntheticClassification.replacingOccurrences(of: "\"caption\":", with: "\"identity\":\"PRIVATE\",\"caption\":"),
        syntheticClassification.replacingOccurrences(of: "\"photo\"", with: "\"unknown\"")
    ] {
        let result = try? contract.validate(bad)
        precondition(result == nil)
    }
    for test in ["success","timeout","malformed","invalid","pause","tamper"] {
        let ledger = try IndexLedger(base: root.appendingPathComponent(test), month: "2000-02", contract: contract)
        let reply: Data?
        switch test {
        case "timeout": reply = nil
        case "malformed": reply = Data("{}".utf8)
        case "invalid": reply = try fixtureResponse("{}")
        default: reply = try fixtureResponse(syntheticClassification)
        }
        let fake = OfflineService(response: reply)
        let result = try? await ledger.classify(input, bytes: test == "tamper" ? Data() : bytes,
                                                transport: fake, authorized: { test != "pause" })
        let calls = await fake.calls
        let skipped = ["pause","tamper"].contains(test)
        precondition(calls == (skipped ? 0 : 1))
        precondition((result == syntheticClassification) == (test == "success"))
        precondition(ledger.totals.requests == calls)
        let unknown = ["timeout","malformed"].contains(test)
        precondition(ledger.totals.held == (unknown ? Pricing.reservation : 0))
        precondition(ledger.totals.spent == (skipped || unknown ? 0 : 55000))
    }
}
