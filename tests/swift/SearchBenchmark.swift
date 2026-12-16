import Foundation
import PhotoSignalCore
import SQLite3
import CryptoKit
import CoreGraphics
import ImageIO

private func texturedJPEG(_ seed: Int) -> Data {
    let (width, height) = seed.isMultiple(of: 2) ? (768, 512) : (512, 768)
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
    var state = UInt32(seed + 1)
    for y in 0..<height {
        for x in 0..<width {
            state = state &* 1664525 &+ 1013904223
            let grain = Int(state >> 26)
            let offset = (y * width + x) * 4
            pixels[offset] = UInt8(truncatingIfNeeded: x / 4 + grain + seed * 7)
            pixels[offset+1] = UInt8(truncatingIfNeeded: y / 4 + grain + seed * 3)
            pixels[offset+2] = UInt8(truncatingIfNeeded: (x + y) / 6 + grain + seed)
            pixels[offset+3] = 255
        }
    }
    let buffer = NSMutableData()
    let destination = CGImageDestinationCreateWithData(buffer, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!,
        [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
    precondition(CGImageDestinationFinalize(destination))
    return buffer as Data
}


func benchmarkLibrary(root: URL, seedOnly: Bool = false) throws {
    let images = root.appendingPathComponent("sandbox-cache/2000-01/images-768")
    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    let variants = CommandLine.arguments.contains("--textured") ? 127 : 1
    var rows = [String]()
    var bytes = 0
    for index in 0..<variants {
        let jpeg = variants == 1 ? try fixtureJPEG() : texturedJPEG(index)
        let hash = SHA256.hash(data: jpeg).map { String(format: "%02x", $0) }.joined()
        try jpeg.write(to: images.appendingPathComponent("\(index).jpg"))
        bytes += jpeg.count
        rows.append("(\(index),'\(hash)')")
    }
    if variants > 1 {
        FileHandle.standardError.write(Data("JPEG variants=\(variants) mean_bytes=\(bytes / variants)\n".utf8))
    }
    let lookup = "CREATE TEMP TABLE fixture(n INTEGER PRIMARY KEY,digest); INSERT INTO fixture VALUES " + rows.joined(separator: ",") + ";"
    let month = root.appendingPathComponent("cloud-index/2000-01")
    try FileManager.default.createDirectory(at: month, withIntermediateDirectories: true)
    func seed(_ url: URL, _ sql: String) {
        var db: OpaquePointer?
        precondition(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
    seed(root.appendingPathComponent("catalog.sqlite"), """
        \(lookup)
        CREATE TABLE assets(asset_id TEXT PRIMARY KEY,created_at TEXT,favorite,width,height,media_type,active,modified_at);
        CREATE INDEX assets_order ON assets(active,created_at DESC,asset_id);
        CREATE TABLE semantic_metadata(asset_id TEXT PRIMARY KEY,source_modified_at,input_sha256,classification_json);
        CREATE VIRTUAL TABLE search_fts USING fts5(asset_id UNINDEXED,text);
        WITH RECURSIVE ids(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM ids WHERE i<49999)
        INSERT INTO assets SELECT i,printf('2000-01-%02d',1+i%28),0,8,8,1,1,'v1' FROM ids;
        INSERT INTO semantic_metadata SELECT asset_id,'v1',digest,'{"caption":"test"}' FROM assets JOIN fixture ON n=asset_id%\(variants);
        INSERT INTO search_fts SELECT asset_id,CASE WHEN asset_id%10=0 THEN 'red' ELSE 'blue' END FROM assets;
        """)
    seed(month.appendingPathComponent("run.sqlite"), """
        \(lookup)
        CREATE TABLE jobs(asset_id TEXT,active,status,path,input_sha256,source_modified_at,analysis_input_sha256);
        CREATE INDEX jobs_asset_version ON jobs(asset_id,source_modified_at);
        WITH RECURSIVE ids(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM ids WHERE i<49999)
        INSERT INTO jobs SELECT i,1,'success','/unused/images-768/'||n||'.jpg',digest,'v1',NULL FROM ids JOIN fixture ON n=i%\(variants);
        """)
    if seedOnly { return }
    let library = Library(base: root)
    for term in ["", "red", "blue"] {
        var times = [Double]()
        for i in 0...20 {
            let start = DispatchTime.now().uptimeNanoseconds
            let page = try library.page(month: "2000-01", query: term, favorites: false)
            precondition(page.count == 200)
            if i > 0 { times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
        }
        times.sort()
        print(term, "median ms", (times[9]+times[10])/2, "p95 ms", times[18])
    }
}
