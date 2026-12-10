import Foundation
import Network

/// Sends finished overlay images from the broadcast extension to the app over the phone's own loopback address.
final class FrameSender {
    static let port: NWEndpoint.Port = 47321
    private let queue = DispatchQueue(label: "aimline.sender")
    private var connection: NWConnection?
    private var ready = false
    private var pending: Data?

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
                if let p = self.pending { self.pending = nil; self.write(p) }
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

    func send(_ jpeg: Data) {
        queue.async {
            if self.ready { self.write(jpeg) } else { self.pending = jpeg; if self.connection == nil { self.connect() } }
        }
    }

    private func write(_ jpeg: Data) {
        var len = UInt32(jpeg.count).bigEndian
        var packet = Data(bytes: &len, count: 4)
        packet.append(jpeg)
        connection?.send(content: packet, completion: .contentProcessed { _ in })
    }
}
