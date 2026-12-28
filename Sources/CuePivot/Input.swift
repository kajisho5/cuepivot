import ATEMBridge
import CueCore
import Foundation

struct Sample: Sendable {
    let received = ContinuousClock.now
    let first: Reading
    let second: Reading
    let readUS: UInt64
    let notifiedUS: UInt64?
    let signals: UInt32
}

enum Input: Sendable {
    case connected(UInt32)
    case profile(ATEMProfile)
    case sample(Sample)
}

enum Device {
    static let usesSDK = cp_has_sdk()

    enum Failure: Error { case connection, interrupted, overflow }

    static func events(address: String, port: UInt16) -> AsyncThrowingStream<Input, Error> {
        guard usesSDK else { return ATEMNetwork.events(address: address, port: port) }
        return AsyncThrowingStream(bufferingPolicy: .bufferingOldest(256)) { stream in
            let worker = Task.detached {
                var capacity: UInt32 = 0
                guard let session = cp_connect(address, &capacity) else {
                    stream.finish(throwing: Failure.connection)
                    return
                }
                defer { cp_close(session) }
                stream.yield(.connected(capacity))
                while !Task.isCancelled {
                    var pair = CPSample()
                    guard cp_next(session, &pair) == 1,
                          let first = reading(pair.first), let second = reading(pair.second) else {
                        stream.finish(throwing: Failure.interrupted)
                        return
                    }
                    let sample = Sample(first: first, second: second, readUS: pair.readUS,
                                        notifiedUS: pair.signals > 0 ? pair.notifiedUS : nil,
                                        signals: pair.signals)
                    guard case .enqueued = stream.yield(.sample(sample)) else {
                        stream.finish(throwing: Failure.overflow)
                        return
                    }
                }
                stream.finish()
            }
            stream.onTermination = { _ in worker.cancel() }
        }
    }

    private static func reading(_ raw: CPReading) -> Reading? {
        let state: Playback
        switch raw.state {
        case 0: state = .idle
        case 1: state = .running
        case 2: state = .waiting
        default: return nil
        }
        return Reading(state, index: raw.index, loop: raw.loop, recording: raw.recording)
    }
}

enum Demo {
    static let steps = [
        Reading(.waiting, index: 0), Reading(.idle), Reading(.running, index: 1),
        Reading(.waiting, index: 1), Reading(.waiting, index: 1),
        Reading(.running, index: 1), Reading(.idle), Reading(.waiting, index: 0)
    ]

    static func sample(_ step: Int) -> Sample {
        let reading = steps[step]
        let time = UInt64(step) * 1_000_000
        return Sample(first: reading, second: reading, readUS: time,
                      notifiedUS: step == 0 ? nil : time - 1000, signals: step == 0 ? 0 : 1)
    }
}
