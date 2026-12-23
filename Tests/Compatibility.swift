import Foundation

@main struct Compatibility {
    static func main() throws {
        let store = Archive()
        let items = store.list()
        for file in items {
            let s = try Archive.load(file.url)
            let fast = try Archive.load(file.url,roundsOnly:true)
            precondition(s.skipped == 0 && s.trace.rounds.count == fast.trace.rounds.count)
            if s.info.bench == nil { precondition(SpeedRow(s)==nil) }
            print(day.string(from:file.info.start),s.trace.rounds.count,"rounds",s.skipped,"skipped")
        }
        print("PASS ·",items.count,"archived sessions")
    }
}
