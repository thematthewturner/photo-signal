import Foundation
import PhotoSignalCore

func checkFingerprint() {
    let fingerprint = AssetRevision.fingerprint
    let date = Date(timeIntervalSince1970: 100)
    let first = AssetRevision(id: "one", modified: date, favorite: false)
    let second = AssetRevision(id: "two", modified: date, favorite: false)
    precondition(fingerprint([first,second]) == fingerprint([second,first]))
    for rows in [[], [second], [first, second], [.init(id: "one", modified: date, favorite: true)],
                 [.init(id: "one", modified: date.addingTimeInterval(0.001), favorite: false)],
                 [.init(id: "one", modified: nil, favorite: false)]] {
        precondition(fingerprint(rows) != fingerprint([first]))
    }
    let months = AssetRevision.months(found: ["2000-02"], recorded: ["2000-01","1999-01","2000-00"],
                                      from: "2000-01", through: "2000-03")
    precondition(months == ["2000-02","2000-01"])
}
