import CueCore
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

enum ATEMNetwork {
    // A connected UDP socket filters packets by the selected peer. No discovery,
    // automatic reconnect, or fallback from a failed subscription.
    static func events(address: String, port: UInt16 = 9910) -> AsyncThrowingStream<Input, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingOldest(256)) { output in
            let task = Task.detached {
                do {
                    try listen(address, port: port, output: output)
                    output.finish()
                } catch { output.finish(throwing: error) }
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    private static func listen(_ address: String, port: UInt16,
                               output: AsyncThrowingStream<Input, Error>.Continuation) throws {
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_DGRAM.rawValue), 0)
        #endif
        guard fd >= 0 else { throw Device.Failure.connection }
        defer { _ = close(fd) }
        var peer = sockaddr_in()
        peer.sin_family = sa_family_t(AF_INET)
        peer.sin_port = port.bigEndian
        guard inet_pton(AF_INET, address, &peer.sin_addr) == 1 else { throw Device.Failure.connection }
        let result = withUnsafePointer(to: &peer) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else { throw Device.Failure.connection }
        var size: Int32 = 1024 * 1024
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout.size(ofValue: size)))
        func write(_ data: [UInt8]) throws {
            guard data.withUnsafeBytes({ send(fd, $0.baseAddress, data.count, 0) }) == data.count
            else { throw Device.Failure.interrupted }
        }
        var parser = ATEMWire()
        try write(ATEMWire.hello)
        let start = DispatchTime.now().uptimeNanoseconds
        var last = start
        var ready = false
        var buffer = [UInt8](repeating: 0, count: 2048)
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while !Task.isCancelled {
            let count = poll(&descriptor, 1, 100)
            let now = DispatchTime.now().uptimeNanoseconds
            guard count >= 0, now - last < 3_000_000_000, ready || now - start < 10_000_000_000 else {
                throw ready ? Device.Failure.interrupted : Device.Failure.connection
            }
            if count == 0 { continue }
            let n = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            guard n > 0 else { throw Device.Failure.interrupted }
            let update = try parser.receive(Array(buffer.prefix(n)))
            guard let ack = update.ack else { continue }
            try write(ack)
            last = now
            if let capacity = update.capacity {
                ready = true
                output.yield(.connected(capacity))
            }
            if let profile = update.profile {
                guard case .enqueued = output.yield(.profile(profile)) else { throw Device.Failure.overflow }
            }
            for reading in update.readings {
                let us = (now - start) / 1000
                // Stream notifications are snapshots, not a second SDK read.
                let sample = Sample(first: reading, second: reading, readUS: us,
                                    notifiedUS: us, signals: 1)
                guard case .enqueued = output.yield(.sample(sample)) else { throw Device.Failure.overflow }
            }
        }
    }
}
