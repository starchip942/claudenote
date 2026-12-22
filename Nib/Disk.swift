import Foundation
import PencilKit

/// Files on the iPad. Writes happen one after another on a background queue, so saving never holds up the pen.
enum Disk {
    static let queue = DispatchQueue(label: "nib.disk", qos: .utility)
    static let root: URL = {
        let base = URL.documentsDirectory.appending(path: "Nib", directoryHint: .isDirectory)
        for d in ["pages", "pdfs", "images", "index"] {
            try? FileManager.default.createDirectory(at: base.appending(path: d, directoryHint: .isDirectory), withIntermediateDirectories: true)
        }
        return base
    }()
    static var libraryURL: URL { root.appending(path: "library.json") }
    static func inkURL(_ id: String) -> URL { root.appending(path: "pages/\(id).ink") }
    static func marksURL(_ id: String) -> URL { root.appending(path: "pages/\(id).marks") }
    static func pdfURL(_ name: String) -> URL { root.appending(path: "pdfs/\(name)") }

    static func imageURL(_ name: String) -> URL { root.appending(path: "images/\(name)") }
    static func indexURL(_ id: String, _ kind: String) -> URL { root.appending(path: "index/\(id).\(kind)") }

    /// Pictures nothing uses any more. Runs once at launch, when nothing can be undone.
    static func tidyImages() {
        queue.async {
            let fm = FileManager.default
            guard let marks = try? fm.contentsOfDirectory(at: root.appending(path: "pages"), includingPropertiesForKeys: nil),
                  let images = try? fm.contentsOfDirectory(at: root.appending(path: "images"), includingPropertiesForKeys: nil), !images.isEmpty else { return }
            var used = Set<String>()
            for u in marks where u.pathExtension == "marks" {
                // If one page can't be read, keep everything.
                guard let d = try? Data(contentsOf: u), let m = try? JSONDecoder().decode([Mark].self, from: d) else { return }
                used.formUnion(m.compactMap(\.file))
            }
            for u in images where !used.contains(u.lastPathComponent) { try? fm.removeItem(at: u) }
        }
    }

    static func loadInk(_ id: String) -> PKDrawing {
        let data = queue.sync { try? Data(contentsOf: inkURL(id)) }
        return data.flatMap { try? PKDrawing(data: $0) } ?? PKDrawing()
    }

    static func loadMarks(_ id: String) -> [Mark] {
        let data = queue.sync { try? Data(contentsOf: marksURL(id)) }
        return data.flatMap { try? JSONDecoder().decode([Mark].self, from: $0) } ?? []
    }

    static func save(ink: PKDrawing, _ id: String) {
        // Only file work goes on the queue. PencilKit may need the main thread, which could be waiting for us.
        let data = ink.dataRepresentation()
        queue.async { try? data.write(to: inkURL(id), options: .atomic) }
    }

    static func save(marks: [Mark], _ id: String) {
        queue.async { try? JSONEncoder().encode(marks).write(to: marksURL(id), options: .atomic) }
    }

    static func copyPage(from: String, to: String) {
        queue.async {
            try? FileManager.default.copyItem(at: inkURL(from), to: inkURL(to))
            try? FileManager.default.copyItem(at: marksURL(from), to: marksURL(to))
            for k in ["pdf", "ink"] { try? FileManager.default.copyItem(at: indexURL(from, k), to: indexURL(to, k)) }
        }
    }

    static func remove(pages: [String]) {
        queue.async { for id in pages { for u in [inkURL(id), marksURL(id), indexURL(id, "pdf"), indexURL(id, "ink")] { try? FileManager.default.removeItem(at: u) } } }
    }

    /// Wait for everything queued so far, before the app is put away.
    static func finish() { queue.sync {} }
}

enum Keychain {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                              kSecAttrService as String: "nib.claude", kSecAttrAccount as String: "key"]
    static var key: String {
        get {
            var q = base
            q[kSecReturnData as String] = true
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
            return String(data: d, encoding: .utf8) ?? ""
        }
        set {
            SecItemDelete(base as CFDictionary)
            guard !newValue.isEmpty else { return }
            var q = base
            q[kSecValueData as String] = Data(newValue.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}
