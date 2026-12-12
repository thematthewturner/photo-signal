import Foundation
import ImageIO
import Security
import CoreGraphics

package enum ServiceFailure: Error, Sendable {
    case missingKey, invalidPreview, invalidContract, invalidResponse, unavailable
}

extension FireworksCredential {
    static func read() throws -> String {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service,
            kSecMatchLimit: kSecMatchLimitOne, kSecReturnData: true
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let key = String(data: data, encoding: .utf8),
              !key.isEmpty, !key.contains(where: \.isWhitespace) else { throw ServiceFailure.missingKey }
        return key
    }
}

package struct RenderedPreview: Sendable {
    package let jpeg: Data

    // Decode and draw into an empty bitmap. Never attach source properties, EXIF or thumbnails.
    package init(_ bytes: Data, limit: Int) throws {
        guard [384, 768].contains(limit), bytes.count <= 4 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.jpeg",
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              (1...768).contains(width), (1...768).contains(height),
              let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: limit
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: frame.width, height: frame.height,
                                     bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ServiceFailure.invalidPreview }
        bitmap.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        let output = NSMutableData()
        guard let image = bitmap.makeImage(),
              let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil)
        else { throw ServiceFailure.invalidPreview }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ServiceFailure.invalidPreview }
        jpeg = output as Data
    }

    var content: [String: Any] {
        ["type":"image_url", "image_url":["url":"data:image/jpeg;base64," + jpeg.base64EncodedString()]]
    }
}

/// Injected fixtures see only the encoded prompt and preview, never a credential.
package protocol ModelTransport: Sendable {
    func send(_ body: Data) async throws -> Data
}

private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct Fireworks: ModelTransport {
    private let key: String
    init() throws { key = try FireworksCredential.read() }

    func send(_ body: Data) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 120
        let session = URLSession(configuration: configuration, delegate: RejectRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let url = URL(string: "https://api.fireworks.ai/inference/v1/chat/completions")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (stream, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ServiceFailure.unavailable }
        var data = Data()
        for try await byte in stream {
            guard data.count < 2_097_152 else { throw ServiceFailure.invalidResponse }
            data.append(byte)
        }
        return data
    }
}

extension IndexContract {
    package func payload(preview: RenderedPreview) throws -> Data {
        guard let instruction = String(data: prompt, encoding: .utf8), !instruction.isEmpty else {
            throw ServiceFailure.invalidContract
        }
        let format: [String:Any] = ["type":"json_schema","json_schema":[
            "name":"PhotoClassification","schema":try JSONSerialization.jsonObject(with: schema)
        ]]
        let content: [[String:Any]] = [["type":"text","text":instruction], preview.content]
        let messages: [[String:Any]] = [
            ["role":"system","content":"You are a JSON-only image classifier. Output one JSON object and nothing else."],
            ["role":"user","content":content]
        ]
        return try JSONSerialization.data(withJSONObject: [
            "model":model,"temperature":0,"reasoning_effort":"low","max_tokens":4096,
            "prompt_truncate_len":8192,"messages":messages,"response_format":format
        ] as [String:Any])
    }

    package func validate(_ raw: String) throws -> String {
        guard raw.utf8.count <= 262_144,
              let descriptor = try JSONSerialization.jsonObject(with: schema) as? [String:Any] else {
            throw ServiceFailure.invalidContract
        }
        let object = try JSONSerialization.jsonObject(with: Data(raw.utf8))
        try check(object, descriptor)
        return raw
    }

    /// Closed subset used by the bundled classification contract.
    private func check(_ value: Any, _ rule: [String:Any]) throws {
        let invalid = ServiceFailure.invalidResponse
        if let allowed = rule["enum"] as? [String] {
            guard let text = value as? String, allowed.contains(text) else { throw invalid }
            return
        }
        if let exact = rule["const"] as? String {
            guard value as? String == exact else { throw invalid }
            return
        }
        let types = rule["type"] as? [String] ?? [rule["type"] as? String ?? ""]
        if value is NSNull, types.contains("null") { return }
        switch types.first {
        case "object":
            guard let fields = value as? [String:Any], let expected = rule["properties"] as? [String:[String:Any]],
                  Set(fields.keys) == Set(expected.keys) else { throw invalid }
            for (key, field) in fields { try check(field, expected[key]!) }
        case "array":
            guard let list = value as? [Any], let item = rule["items"] as? [String:Any],
                  list.count <= (rule["maxItems"] as? Int ?? 4096) else { throw invalid }
            for entry in list { try check(entry, item) }
        case "string":
            guard let text = value as? String, !text.utf8.contains(0),
                  text.unicodeScalars.count >= (rule["minLength"] as? Int ?? 0),
                  text.unicodeScalars.count <= (rule["maxLength"] as? Int ?? 262144) else { throw invalid }
        case "integer":
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  let integer = value as? Int, integer >= (rule["minimum"] as? Int ?? Int.min) else { throw invalid }
        case "boolean":
            guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw invalid }
        default: throw ServiceFailure.invalidContract
        }
    }
}

struct Completion: Decodable {
    struct Usage: Decodable {
        struct Details: Decodable { let cached_tokens: Int? }
        let prompt_tokens: Int
        let completion_tokens: Int
        let prompt_tokens_details: Details?
    }
    struct Choice: Decodable {
        struct Message: Decodable { let content: String? }
        let finish_reason: String?
        let message: Message?
    }
    let usage: Usage?
    let choices: [Choice]?
    var content: String? {
        guard let choices, choices.count == 1, choices[0].finish_reason == "stop" else { return nil }
        return choices[0].message?.content
    }
}

extension IndexLedger {
    /// The caller owns the lease across the await. No retry loop or detached dispatch.
    package func classify(_ input: IndexInput, bytes: Data, transport: any ModelTransport,
                          authorized: () -> Bool) async throws -> String {
        guard sha256(bytes) == input.preview else { throw ServiceFailure.invalidPreview }
        let body = try contract.payload(preview: RenderedPreview(bytes, limit: 768))
        try Task.checkCancellation()
        let id = try reserve(input, authorized: authorized)
        let start = ContinuousClock.now
        let response: Completion
        let price: Pricing
        do {
            guard authorized() else { throw IndexIssue.consent }
            let result = try await transport.send(body)
            response = try JSONDecoder().decode(Completion.self, from: result)
            guard let usage = response.usage else { throw IndexIssue.invalidUsage }
            price = try Pricing(input: usage.prompt_tokens, output: usage.completion_tokens,
                                cached: usage.prompt_tokens_details?.cached_tokens ?? 0)
        } catch {
            try settle(id, usage: nil, classification: nil, seconds: elapsed(start))
            throw IndexIssue.review
        }
        let valid = price.input < 8192 ? response.content.flatMap { try? contract.validate($0) } : nil
        try settle(id, usage: price, classification: valid, seconds: elapsed(start))
        guard let valid else { throw ServiceFailure.invalidResponse }
        return valid
    }

    private func elapsed(_ start: ContinuousClock.Instant) -> Double {
        let duration = start.duration(to: .now).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }
}
