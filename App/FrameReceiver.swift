import Foundation
import Network
import UIKit

/// Listens on the phone's loopback address for overlay pictures from the broadcast extension.
final class FrameReceiver {
    private let queue = DispatchQueue(label: "aimline.receiver")
    private var listener: NWListener?
    var onImage: ((UIImage) -> Void)?

    func start() {
        guard listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.requiredInterfaceType = .loopback
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: 47321)
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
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
        c.start(queue: queue)
        readHeader(c)
    }

    private func readHeader(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, done, error in
            guard let self = self, let data = data, data.count == 4, error == nil else { c.cancel(); return }
            let len = data.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self))) }
            guard len > 0 && len < 8_000_000 else { c.cancel(); return }
            c.receive(minimumIncompleteLength: len, maximumLength: len) { body, _, _, err in
                guard let body = body, body.count == len, err == nil else { c.cancel(); return }
                if let img = UIImage(data: body) { self.onImage?(img) }
                if !done { self.readHeader(c) }
            }
        }
    }
}
