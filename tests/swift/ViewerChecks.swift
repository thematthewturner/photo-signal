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
