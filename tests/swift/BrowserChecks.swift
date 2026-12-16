import Foundation
import PhotoSignalCore
import SQLite3

func checkBrowserImport(root: URL) throws {
    try checkLibrary(root: root, preserve: true)
    let library = Library(base: root)
    let key = "photosignal-viewer-2000-01-v2"
    let raw = """
    {"snapshot":"old","selected":["a"],"collections":[{"id":"old","name":"Ordered",
    "ids":["missing","a"],"recipe":{"prompt":"synthetic","reasons":{"a":["Light","Mood"]}}}]}
    """
    let fields = [key:raw, key + "-draft":"draft", "photosignal-october-viewer-v1":"{\"selected\":[\"gone\"]}",
                  "photosignal-human-grades-v2":"{\"reviews\":[]}"]
    let archive = try BrowserArchive(JSONEncoder().encode(fields))
    let preview = try library.reviewBrowser(archive)
    precondition(preview.count == 3 && preview.unavailable == 2 && preview.references == 4 && preview.archivedOnly == 2)
    let before = try library.collections()
    precondition(before.isEmpty)
    let first = try library.importBrowser(preview)
    let second = try library.importBrowser(preview)
    let groups = try library.collections()
    precondition(first && !second && groups.count == 3)
    let ordered = groups.first { $0.title == "Ordered" }!
    let photos = try library.resolve(ordered)
    precondition(ordered.count == 2 && photos.map(\.id) == ["a"])
    precondition(ordered.reasons(for: photos)["a"] == "Light · Mood")
    let folder = root.appendingPathComponent("browser-imports-v1")
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    precondition(files.count == 1)
    let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: files[0])) as! [String:Any]
    precondition(saved["storage"] as? [String:String] == fields)
    for invalid in [["other":raw], [key:"{\"selected\":[\"a\",\"a\"]}"], [key:"{\"collections\":true}"]] {
        do {
            _ = try library.reviewBrowser(BrowserArchive(JSONEncoder().encode(invalid)))
            fatalError("Invalid browser data accepted")
        } catch CatalogIssue.invalid {}
    }
    let edited = try BrowserArchive(JSONEncoder().encode([key:raw, key + "-draft":"revised"]))
    let pending = try library.reviewBrowser(edited)
    var db: OpaquePointer?
    precondition(sqlite3_open(root.appendingPathComponent("catalog.sqlite").path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    precondition(sqlite3_exec(db,"UPDATE assets SET active=0",nil,nil,nil) == SQLITE_OK)
    do {
        _ = try library.importBrowser(pending)
        fatalError("Changed membership was accepted")
    } catch CatalogIssue.invalid {}
    let after = try library.collections()
    precondition(after == groups)
}
