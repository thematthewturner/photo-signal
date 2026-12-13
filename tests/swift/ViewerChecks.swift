import Foundation
import PhotoSignalCore
import SQLite3

private actor TextFixture: ModelTransport {
    let content: String
    var calls = 0
    init(_ content: String) { self.content = content }
    func send(_ body: Data) throws -> Data {
        calls += 1
        let object = try JSONSerialization.jsonObject(with: body) as! [String:Any]
        let messages = object["messages"] as! [[String:String]]
        precondition(messages.count == 2 && messages[1]["content"] == "favorite lakes")
        precondition(!body.contains(Data("image_url".utf8)))
        return try JSONSerialization.data(withJSONObject: [
            "usage":["prompt_tokens":100,"completion_tokens":12],
            "choices":[["message":["content":content],"finish_reason":"stop"]]
        ])
    }
}

func checkViewerAI(root: URL) async throws {
    let good = TextFixture(#"{"terms":["lake"],"favorites":true}"#)
    let request = try SearchRequest(question: "favorite lakes", model: .lightning)
    let alternate = try SearchRequest(question: "favorite lakes", model: .flash)
    precondition(request.estimate > 0 && request.estimate < alternate.estimate)
    do {
        _ = try await request.interpret(base: root, confirmed: false, transport: good)
        fatalError("Consent bypass")
    } catch IndexIssue.consent {}
    let calls = await good.calls
    precondition(calls == 0)
    let filters = try await request.interpret(base: root, confirmed: true, transport: good)
    precondition(filters.terms == ["lake"] && filters.favorites)
    for bad in [#"{"terms":["lake"],"favorites":true,"action":"createAlbum"}"#,
                #"{"terms":["SELECT *"],"favorites":false}"#, "bad"] {
        do {
            _ = try await alternate.interpret(base: root, confirmed: true, transport: TextFixture(bad))
            fatalError("Invalid plan accepted")
        } catch {}
    }
    var db: OpaquePointer?
    precondition(sqlite3_open_v2(root.appendingPathComponent("viewer-usage.sqlite").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
    defer { sqlite3_close(db) }
    var stmt: OpaquePointer?
    precondition(sqlite3_prepare_v2(db,"SELECT sum(input),sum(output),sum(status='validated') FROM requests",-1,&stmt,nil) == SQLITE_OK)
    defer { sqlite3_finalize(stmt) }
    precondition(sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int(stmt,0) == 400 &&
                 sqlite3_column_int(stmt,1) == 48 && sqlite3_column_int(stmt,2) == 1)
}

import ImageIO

private actor PickFixture: ModelTransport {
    let response: String
    var calls = 0
    init(_ response: String) { self.response = response }
    func send(_ body: Data) throws -> Data {
        calls += 1
        precondition(!String(decoding: body, as: UTF8.self).contains("PRIVATE"))
        let object = try JSONSerialization.jsonObject(with: body) as! [String:Any]
        let messages = object["messages"] as! [[String:Any]]
        let parts = messages[1]["content"] as! [[String:Any]]
        precondition(parts.count == 3 && parts[1]["text"] as? String == "Photo 1")
        let uri = (parts[2]["image_url"] as! [String:String])["url"]!
        let bytes = Data(base64Encoded: String(uri.split(separator: ",")[1]))!
        let source = CGImageSourceCreateWithData(bytes as CFData, nil)!
        let fields = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString:Any]
        precondition(fields[kCGImagePropertyGPSDictionary] == nil && !bytes.contains(Data("PRIVATE".utf8)))
        precondition((fields[kCGImagePropertyPixelWidth] as! Int) <= 384)
        return try JSONSerialization.data(withJSONObject: [
            "usage":["prompt_tokens":1200,"completion_tokens":35],
            "choices":[["message":["content":response],"finish_reason":"stop"]]
        ])
    }
}

func checkPicks(library: Library, rows: [Photo], month: String) async throws {
    let request = try VisualReview(photos: rows, month: month, prompt: "Find strong composition", limit: 1)
    let fixture = PickFixture(#"{"picks":[{"number":1,"reason":"strong lines"}]}"#)
    do {
        _ = try await request.choose(library: library, confirmed: false, transport: fixture)
        fatalError("Unconfirmed transmission")
    } catch IndexIssue.consent {}
    let picks = try await request.choose(library: library, confirmed: true, transport: fixture)
    let calls = await fixture.calls
    precondition(calls == 1 && picks.map(\.photo) == rows && picks[0].reason == "strong lines")
    for bad in [#"{"picks":[{"number":2,"reason":"x"}]}"#,
                #"{"picks":[{"number":1,"reason":" "}]}"#,
                #"{"picks":[{"number":1,"reason":"x","action":"createAlbum"}]}"#,
                #"{"picks":[{"number":1,"reason":"x"},{"number":1,"reason":"y"}]}"#] {
        do {
            _ = try await request.choose(library: library, confirmed: true, transport: PickFixture(bad))
            fatalError("Invalid picks accepted")
        } catch {}
    }
}
