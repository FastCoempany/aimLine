import Foundation

/// The learning side of AimLine. Runs in the app (which the floating window keeps awake) between shots:
/// analyses each recorded turn, refits the physics, counts the game's rules, and sends the result back
/// to the screen reader so the next shot uses it.
final class Brain: ObservableObject {
    @Published private(set) var params = PhysicsParams()
    @Published private(set) var rules = RuleStats()
    @Published private(set) var lastNote = ""
    @Published private(set) var lastFPS: Double?

    private var state = BrainState()
    private let queue = DispatchQueue(label: "aimline.brain", qos: .utility)
    private let file: URL
    var sendParams: ((Data) -> Void)?

    init() {
        file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("aimline-brain-v3.json")   // v3: fresh start after fixing false and split shots
        if let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(BrainState.self, from: data) { state = s }
        params = state.params; rules = state.rules
    }

    /// One JSON line from the recorder.
    func learn(from line: Data) {
        queue.async {
            guard let turn = try? JSONDecoder().decode(RecordedTurn.self, from: line) else { return }
            let before = self.state.params
            let used = self.state.learn(turn)
            if let data = try? JSONEncoder().encode(self.state) { try? data.write(to: self.file, options: .atomic) }
            let p = self.state.params, r = self.state.rules
            let fps = used ? self.state.history.last?.framesPerSecond : nil
            let note: String
            if !used { note = "Skipped a shot it couldn't read clearly" }
            else if p.ballRadius != before.ballRadius { note = String(format: "Adjusted ball size to %.2f of a square", p.ballRadius) }
            else { note = "Learned from shot \(p.shotsLearned)" }
            DispatchQueue.main.async { self.params = p; self.rules = r; self.lastNote = note; if let f = fps { self.lastFPS = f } }
            self.pushParams()
        }
    }

    /// Sends the current physics to the screen reader (also called whenever it reconnects).
    func pushParams() {
        queue.async {
            if let data = try? JSONEncoder().encode(self.state.params) { self.sendParams?(data) }
        }
    }

    func reset() {
        queue.async {
            self.state = BrainState()
            try? FileManager.default.removeItem(at: self.file)
            DispatchQueue.main.async { self.params = self.state.params; self.rules = self.state.rules; self.lastNote = "Started over" }
            self.pushParams()
        }
    }
}
