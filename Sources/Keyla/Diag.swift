import Cocoa

/// Local log of what went wrong: words Keyla missed or got wrong (per app), slow keys, a disabled event tap.
/// Stays on this Mac (~/Library/Logs/Keyla/keyla.log), capped at 512 KB. Settings → Основное → «Журнал».
enum Diag {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Keyla/keyla.log")
    private static let queue = DispatchQueue(label: "keyla.diag")
    private static let stamp: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f }()

    static var app: String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?" }

    static func log(_ line: String) {
        let text = "\(stamp.string(from: Date()))  \(line)\n"
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = try? fm.attributesOfItem(atPath: url.path)[.size] as? Int, size > 512_000 {
                try? fm.removeItem(at: url.appendingPathExtension("old"))
                try? fm.moveItem(at: url, to: url.appendingPathExtension("old"))
            }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close()
            } else {
                try? Data(text.utf8).write(to: url)
            }
        }
    }
}
