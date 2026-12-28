import Foundation

public struct Trace: Sendable {
    public enum Source: String, Sendable { case demo, device, udp, virtual }
    public let source: Source
    public let capacity: UInt32
    public private(set) var detections = 0
    public private(set) var rows: [String] = []
    public private(set) var omitted = 0
    private var observer: Observer
    private let limit: Int

    public init(source: Source, capacity: UInt32, allowed: Set<UInt32>, limit: Int = 5000) {
        precondition(limit > 0)
        self.source = source
        self.capacity = capacity
        self.observer = Observer(count: capacity, allowed: allowed)
        self.limit = limit
    }

    public mutating func record(_ first: Reading, _ second: Reading,
                                at microseconds: UInt64, notified: UInt64?, signals: UInt32) -> Verdict {
        let verdict = observer.observe(first, confirmedBy: second)
        if verdict == .detected { detections += 1 }
        if rows.count == limit {
            rows.removeFirst()
            omitted += 1
        }
        let prefix = [source.rawValue, String(capacity), String(omitted + rows.count + 1),
                      notified.map(String.init) ?? "", String(signals), String(microseconds)]
        rows.append((prefix + first.fields + second.fields + [verdict.rawValue]).joined(separator: ","))
        return verdict
    }

    public var csv: String {
        let fields = "state,index,number,loop,recording"
        return "source,capacity,sequence,last_notify_us,signals,read_us," + fields
            + ",check_" + fields.replacingOccurrences(of: ",", with: ",check_")
            + ",verdict\n" + rows.joined(separator: "\n") + "\n"
    }
}

private extension Reading {
    var fields: [String] {
        [state.rawValue, index.map(String.init) ?? "", number.map(String.init) ?? "",
         String(loop), String(recording)]
    }
}
