import Foundation
import Network

/// Sends finished overlay images from the broadcast extension to the app over the phone's own loopback address.
final class FrameSender {
    static let port: NWEndpoint.Port = 47321
    private let queue = DispatchQueue(label: "aimline.sender")
    private var connection: NWConnection?
    private var ready = false
    private var pending: Data?
    private var logQueue: [Data] = []   // turn logs wait here until the app is listening
    /// Called with the learned physics whenever the app sends an update.
    var onParams: ((PhysicsParams) -> Void)?

    func start() { queue.async { self.connect() } }

    func stop() {
        queue.async {
            self.connection?.cancel(); self.connection = nil; self.ready = false
        }
    }

    private func connect() {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        let c = NWConnection(host: "127.0.0.1", port: FrameSender.port, using: params)
        c.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.ready = true
                self.readLoop(c)
                if let p = self.pending { self.pending = nil; self.write(p, type: 1) }
                self.flushLogs()
            case .failed, .cancelled:
                self.ready = false
                if self.connection === c {
                    self.connection = nil
                    self.queue.asyncAfter(deadline: .now() + 1) { if self.connection == nil { self.connect() } }
                }
            case .waiting:
                c.cancel()
            default: break
            }
        }
        connection = c
        c.start(queue: queue)
    }

    private func readLoop(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, done, error in
            guard let self = self, let data = data, data.count == 4, error == nil else { return }
            let len = data.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self))) }
            guard len > 1 && len < 4_000_000 else { return }
            c.receive(minimumIncompleteLength: len, maximumLength: len) { body, _, _, err in
                guard let body = body, body.count == len, err == nil else { return }
                if body.first == 3, let p = try? JSONDecoder().decode(PhysicsParams.self, from: Data(body.dropFirst())) {
                    self.onParams?(p)
                }
                if !done { self.readLoop(c) }
            }
        }
    }

    func send(_ jpeg: Data) {
        queue.async {
            if self.ready { self.write(jpeg, type: 1) } else { self.pending = jpeg; if self.connection == nil { self.connect() } }
        }
    }

    func sendLog(_ line: Data) {
        queue.async {
            self.logQueue.append(line)
            if self.logQueue.count > 300 { self.logQueue.removeFirst(self.logQueue.count - 300) }
            if self.ready { self.flushLogs() } else if self.connection == nil { self.connect() }
        }
    }

    private func flushLogs() {
        guard ready, !logQueue.isEmpty else { return }
        let items = logQueue; logQueue.removeAll()
        for item in items { write(item, type: 2) }
    }

    /// Packet: 4-byte big-endian length of (type + payload), 1-byte type (1 = picture, 2 = turn log), payload.
    private func write(_ payload: Data, type: UInt8) {
        var len = UInt32(payload.count + 1).bigEndian
        var packet = Data(bytes: &len, count: 4)
        packet.append(type)
        packet.append(payload)
        connection?.send(content: packet, completion: .contentProcessed { _ in })
    }
}
