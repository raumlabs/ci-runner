import Foundation
import RunnerCore

/// The status folder: any program can show a section in the menu by writing a JSON file here
/// (see ProviderStatus), and take it away by deleting the file.
enum StatusFolder {
    static func read(now: Date) -> [ProviderEntry] {
        try? FileManager.default.createDirectory(at: Paths.status, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.status, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url), let status = ProviderStatus.decode(data),
                      status.isLive(now: now, pidAlive: processAlive) else { return nil }
                return ProviderEntry(id: url.deletingPathExtension().lastPathComponent, status: status)
            }
    }

    /// A button in a status file was clicked: append it to `<id>.signals` for the program that wrote the
    /// file to read. The app runs nothing itself.
    static func signal(provider id: String, _ signal: String) {
        let url = Paths.status.appendingPathComponent("\(id).signals")
        let record: [String: Any] = ["signal": signal, "at": Int(Date().timeIntervalSince1970)]
        guard let json = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
        let line = String(decoding: json, as: UTF8.self) + "\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
