import SwiftUI
import ReplayKit
import AVFoundation

@main
struct AimLineApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct ContentView: View {
    @StateObject private var pip = PiPController()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("AimLine · build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")").font(.largeTitle.bold())

                PiPLayerView(layer: pip.displayLayer)
                    .frame(height: 260)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                step(1, "Start the floating window", "It stays on top of the game and shows the best shot.")
                Button(pip.isActive ? "Floating window is on" : "Start floating window") { pip.start() }
                    .buttonStyle(.borderedProminent)
                    .disabled(pip.isActive || !pip.isPossible)

                step(2, "Start the screen broadcast", "Tap the round button, then Start Broadcast. AimLine only reads the screen on your phone; nothing is uploaded.")
                ZStack {
                    Circle().fill(Color.white)
                    Image(systemName: "record.circle").font(.system(size: 34)).foregroundStyle(.red)
                    BroadcastButton().frame(width: 64, height: 64).opacity(0.02)
                }
                .frame(width: 64, height: 64)
                Text("Or: Control Center → hold Screen Recording → AimLine → Start Broadcast")
                    .font(.footnote).foregroundStyle(.secondary)

                step(3, "Open the game", "Drag the floating window below the board, over the Wave and Extra buttons, so it does not hide any blocks. The line updates each time the balls land.")

                BrainPanel(brain: pip.brain)
                RecorderPanel(logs: pip.logs)

                StatusPanel(pip: pip)
                Text("To stop: tap the red status bar or the Control Center record button, then close the floating window.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
    }

    private func step(_ n: Int, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(n). \(title)").font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

struct PiPLayerView: UIViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    func makeUIView(context: Context) -> LayerHost { let v = LayerHost(); v.hosted = layer; v.layer.addSublayer(layer); return v }
    func updateUIView(_ uiView: LayerHost, context: Context) {}
    final class LayerHost: UIView {
        var hosted: CALayer?
        override func layoutSubviews() { super.layoutSubviews(); hosted?.frame = bounds }
    }
}

struct BroadcastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let v = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        v.showsMicrophoneButton = false
        // Read the extension's real bundle id, since re-signing tools can change it.
        if let plugins = Bundle.main.builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil),
           let appex = items.first(where: { $0.pathExtension == "appex" }),
           let id = Bundle(url: appex)?.bundleIdentifier {
            v.preferredExtension = id
        }
        return v
    }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}


struct BrainPanel: View {
    @ObservedObject var brain: Brain
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What it has learned").font(.headline)
            Text("\(brain.params.shotsLearned) shots learned" + (brain.params.accuracy.map { " · predicts \(Int(($0 * 100).rounded()))% of blocks" } ?? ""))
                .font(.subheadline)
            if let c = brain.params.gameCountAccuracy {
                Text("Predicted damage matches the game's own hit count \(Int((c * 100).rounded()))% (\(brain.params.gameCountShots ?? 0) shots)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text(String(format: "Ball size %.2f of a square · aims allowed %.0f° to %.0f°", brain.params.ballRadius, brain.params.minAngle, brain.params.maxAngle))
                .font(.footnote).foregroundStyle(.secondary)
            if brain.rules.turns > 0 {
                Text("Rows dropped per turn: " + brain.rules.rowsDropped.sorted { $0.key < $1.key }.map { "\($0.key) row×\($0.value)" }.joined(separator: ", "))
                    .font(.footnote).foregroundStyle(.secondary)
                if !brain.rules.ballJumps.isEmpty {
                    Text("Big ball jumps seen: \(brain.rules.ballJumps.count), largest +\(brain.rules.ballJumps.max() ?? 0)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text("Special bricks: \(brain.rules.unknownLooks.count) looks seen, \(brain.params.learnedSpecials.count) worked out")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(Array(brain.params.learnedSpecials.enumerated()), id: \.offset) { _, sp in
                    Text(String(format: "• one special brick %@ (%.1f hits per ball, seen go off %d times)", sp.summary, sp.effect.perPass, sp.firings))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if brain.params.followedShots > 0 {
                Text("You took its suggested shot \(brain.params.followedShots) times" + (brain.params.followedAccuracy.map { " · predictions held on \(Int(($0 * 100).rounded()))% of blocks" } ?? ""))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text(brain.params.robust ? "Suggesting forgiving shots only until predictions pass 70%" : "Predictions are good enough for precise shots")
                .font(.footnote).foregroundStyle(.secondary)
            if let f = brain.lastFPS {
                Text(String(format: "Reading at %.0f frames/sec during your last shot", f)).font(.footnote).foregroundStyle(.secondary)
            }
            if !brain.lastNote.isEmpty { Text(brain.lastNote).font(.footnote).foregroundStyle(.secondary) }
            Button("Start learning over", role: .destructive) { brain.reset() }
                .font(.footnote)
        }
    }
}

struct RecorderPanel: View {
    @ObservedObject var logs: LogStore
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recorder").font(.headline)
            Text("\(logs.turnsToday) turns recorded today · \(ByteCountFormatter.string(fromByteCount: logs.totalBytes, countStyle: .file)) in total")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("Every shot is also saved as a backup in the Files app under On My iPhone → AimLine. You don't need to send these anywhere.")
                .font(.footnote).foregroundStyle(.secondary)
            // One button per day, newest first. Sharing them all at once let some apps take only the oldest file.
            ForEach(logs.allFiles, id: \.self) { url in
                ShareLink(item: url) {
                    Label("Send " + url.lastPathComponent.replacingOccurrences(of: "aimline-turns-", with: "")
                            .replacingOccurrences(of: ".jsonl", with: ""), systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
            }
        }
    }
}


struct StatusPanel: View {
    @ObservedObject var pip: PiPController
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(alignment: .leading, spacing: 4) {
                Text("Status").font(.headline)
                line(pip.listening, "App is ready for the screen reader", "App could not open its connection. Close and reopen AimLine.")
                line(pip.readerConnected, "Screen reader connected", "Screen reader not connected. Start (or stop and restart) the broadcast.")
                if let t = pip.lastUpdate {
                    let secs = Int(ctx.date.timeIntervalSince(t))
                    line(secs < 10, "Last picture \(secs)s ago", "Last picture \(secs)s ago. The broadcast may have stopped.")
                } else {
                    line(false, "", "No pictures from the screen reader yet")
                }
            }
        }
    }
    private func line(_ ok: Bool, _ good: String, _ bad: String) -> some View {
        Label(ok ? good : bad, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.footnote).foregroundStyle(ok ? .green : .orange)
    }
}
