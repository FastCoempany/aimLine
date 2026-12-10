import Foundation
import Network
import UIKit

/// Listens on the phone's loopback address for overlay pictures from the broadcast extension.
final class FrameReceiver {
    private let queue = DispatchQueue(label: "aimline.receiver")
    private var listener: NWListener?
    var onImage: ((UIImage) -> Void)?
    var onLog: ((Data) -> Void)?
    var onConnect: (() -> Void)?
    var onStatus: ((Int) -> Void)?
    var onListening: ((Bool) -> Void)?   // number of live connections from the screen reader
    private var connections: [NWConnection] = []

    func start() {
        guard listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.requiredInterfaceType = .loopback
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: 47321)
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] state in
                if case .ready = state { self?.onListening?(true) }
                if case .failed = state {
                    self?.onListening?(false)
                    self?.listener?.cancel(); self?.listener = nil
                    self?.queue.asyncAfter(deadline: .now() + 1) { self?.start() }
                }
            }
            listener = l
            l.start(queue: queue)
        } catch {
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.start() }
        }
    }

    private func accept(_ c: NWConnection) {
        connections.append(c)
        c.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.onConnect?(); self?.onStatus?(self?.connections.count ?? 0)
            case .failed, .cancelled: self?.connections.removeAll { $0 === c }; self?.onStatus?(self?.connections.count ?? 0)
            default: break
            }
        }
        c.start(queue: queue)
        readHeader(c)
    }

    /// Sends a typed message to the screen reader (3 = learned physics).
    func send(type: UInt8, _ payload: Data) {
        queue.async {
            var len = UInt32(payload.count + 1).bigEndian
            var packet = Data(bytes: &len, count: 4)
            packet.append(type); packet.append(payload)
            for c in self.connections { c.send(content: packet, completion: .contentProcessed { _ in }) }
        }
    }

    private func readHeader(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, done, error in
            guard let self = self, let data = data, data.count == 4, error == nil else { c.cancel(); return }
            let len = data.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self))) }
            guard len > 1 && len < 32_000_000 else { c.cancel(); return }
            c.receive(minimumIncompleteLength: len, maximumLength: len) { body, _, _, err in
                guard let body = body, body.count == len, err == nil else { c.cancel(); return }
                let type = body.first ?? 0
                let payload = body.dropFirst()
                if type == 1, let img = UIImage(data: Data(payload)) { self.onImage?(img) }
                if type == 2 { self.onLog?(Data(payload)) }
                if !done { self.readHeader(c) }
            }
        }
    }
}
