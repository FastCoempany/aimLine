import Foundation

/// Saves each recorded turn as one line of JSON in the app's Documents folder, which shows up in the Files app.
final class LogStore: ObservableObject {
    @Published private(set) var turnsToday = 0
    @Published private(set) var totalBytes: Int64 = 0
    private let queue = DispatchQueue(label: "aimline.logstore")
    private let folder: URL

    init() {
        folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        refresh()
    }

    var todayFile: URL {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return folder.appendingPathComponent("aimline-turns-\(f.string(from: Date())).jsonl")
    }

    var allFiles: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("aimline-turns-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }   // newest day first
    }

    func append(_ line: Data) {
        queue.async {
            let url = self.todayFile
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(line); try? h.close()
            }
            self.refresh()
        }
    }

    private func refresh() {
        let today = todayFile
        let lines = (try? String(contentsOf: today, encoding: .utf8))?.split(separator: "\n").count ?? 0
        let bytes = allFiles.reduce(Int64(0)) { acc, u in
            acc + Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        DispatchQueue.main.async { self.turnsToday = lines; self.totalBytes = bytes }
    }
}
