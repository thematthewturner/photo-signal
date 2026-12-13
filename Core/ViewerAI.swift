import Foundation

package enum ViewerModel: String, CaseIterable, Sendable {
    case lightning = "nemotron-lightning-3p5-30b-a3b"
    case flash = "glm-5p3-flash"

    package var label: String { self == .lightning ? "Nemotron Lightning 3.5" : "GLM 5.3 Flash" }
    // Standard serverless USD per million tokens. https://fireworks.ai/pricing
    func estimate(input: Int, output: Int) -> Double {
        (Double(input) * (self == .lightning ? 0.05 : 0.15) +
         Double(output) * (self == .lightning ? 0.20 : 0.50)) / 1_000_000
    }
}

package struct SearchRequest: Sendable {
    package let model: ViewerModel
    private let payload: Data
    package var estimate: Double { model.estimate(input: payload.count + 128, output: 512) }

    package init(question: String, model: ViewerModel) throws {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 500 else { throw CatalogIssue.invalid }
        self.model = model
        let instruction = """
        Translate this photo search into a JSON object with exactly two keys: terms (one to eight single
        keywords that must all occur in the photo description) and favorites (true only when explicitly
        requested). Return no commands, SQL, identifiers, markup or explanations.
        """
        payload = try JSONSerialization.data(withJSONObject: [
            "model":"accounts/fireworks/models/" + model.rawValue, "temperature":0, "max_tokens":512,
            "messages":[["role":"system","content":instruction],["role":"user","content":text]],
            "response_format":["type":"json_object"]
        ])
    }

    package struct Filters: Decodable, Sendable {
        package let terms: [String]
        package let favorites: Bool
    }

    package func interpret(base: URL, confirmed: Bool, transport: (any ModelTransport)? = nil) async throws -> Filters {
        guard confirmed else { throw IndexIssue.consent }
        return try await model.request(payload, base: base, kind: "search", maximum: 512, transport: transport) { bytes in
            guard let object = try JSONSerialization.jsonObject(with: bytes) as? [String:Any],
                  Set(object.keys) == ["terms","favorites"] else { throw ServiceFailure.invalidResponse }
            let filters = try JSONDecoder().decode(Filters.self, from: bytes)
            guard (1...8).contains(filters.terms.count), filters.terms.allSatisfy({ term in
                (1...48).contains(term.count) && term.allSatisfy { $0.isLetter || $0.isNumber }
            }) else { throw ServiceFailure.invalidResponse }
            return filters
        }
    }
}

extension ViewerModel {
    private struct Envelope: Decodable { let usage: Completion.Usage }
    func request<T: Sendable>(_ payload: Data, base: URL, kind: String, maximum: Int,
                              transport: (any ModelTransport)?, validate: (Data) throws -> T) async throws -> T {
        let model = self
        try Task.checkCancellation()
        let client = try transport ?? Fireworks()
        let db = try Store(base.appendingPathComponent("viewer-usage.sqlite"))
        try db.script("""
            CREATE TABLE IF NOT EXISTS requests(id TEXT PRIMARY KEY,created TEXT,model TEXT,kind TEXT,
              status TEXT,input INTEGER,output INTEGER,estimated_usd REAL);
            """)
        let id = UUID().uuidString
        try db.execute("INSERT INTO requests(id,created,model,kind,status) VALUES(?,?,?,?,'unknown')",
                       [.text(id),.text(Date().ISO8601Format()),.text(model.rawValue),.text(kind)])
        let data = try await client.send(payload)
        let usage = try JSONDecoder().decode(Envelope.self, from: data).usage
        guard (1...1_048_576).contains(usage.prompt_tokens), (0...maximum).contains(usage.completion_tokens)
        else { throw IndexIssue.invalidUsage }
        try db.execute("UPDATE requests SET status='received',input=?,output=?,estimated_usd=? WHERE id=?",
            [.int(Int64(usage.prompt_tokens)),.int(Int64(usage.completion_tokens)),
             .double(model.estimate(input: usage.prompt_tokens, output: usage.completion_tokens)),.text(id)])
        guard let content = try JSONDecoder().decode(Completion.self, from: data).content else {
            throw ServiceFailure.invalidResponse
        }
        let bytes = Data(content.utf8)
        let result = try validate(bytes)
        try db.execute("UPDATE requests SET status='validated' WHERE id=?", [.text(id)])
        return result
    }
}
