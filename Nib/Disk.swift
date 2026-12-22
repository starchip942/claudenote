import Foundation
import PencilKit

/// Files on the iPad. Writes happen one after another on a background queue, so saving never holds up the pen.
enum Disk {
    static let queue = DispatchQueue(label: "nib.disk", qos: .utility)
    static let root: URL = {
        let base = URL.documentsDirectory.appending(path: "Nib", directoryHint: .isDirectory)
        for d in ["pages", "pdfs"] {
            try? FileManager.default.createDirectory(at: base.appending(path: d, directoryHint: .isDirectory), withIntermediateDirectories: true)
        }
        return base
    }()
    static var libraryURL: URL { root.appending(path: "library.json") }
    static func inkURL(_ id: String) -> URL { root.appending(path: "pages/\(id).ink") }
    static func marksURL(_ id: String) -> URL { root.appending(path: "pages/\(id).marks") }
    static func pdfURL(_ name: String) -> URL { root.appending(path: "pdfs/\(name)") }

    static func loadInk(_ id: String) -> PKDrawing {
        queue.sync { (try? Data(contentsOf: inkURL(id))).flatMap { try? PKDrawing(data: $0) } ?? PKDrawing() }
    }

    static func loadMarks(_ id: String) -> [Mark] {
        queue.sync { (try? Data(contentsOf: marksURL(id))).flatMap { try? JSONDecoder().decode([Mark].self, from: $0) } ?? [] }
    }

    static func save(ink: PKDrawing, _ id: String) {
        queue.async { try? ink.dataRepresentation().write(to: inkURL(id), options: .atomic) }
    }

    static func save(marks: [Mark], _ id: String) {
        queue.async { try? JSONEncoder().encode(marks).write(to: marksURL(id), options: .atomic) }
    }

    static func copyPage(from: String, to: String) {
        queue.async {
            try? FileManager.default.copyItem(at: inkURL(from), to: inkURL(to))
            try? FileManager.default.copyItem(at: marksURL(from), to: marksURL(to))
        }
    }

    static func remove(pages: [String]) {
        queue.async { for id in pages { for u in [inkURL(id), marksURL(id)] { try? FileManager.default.removeItem(at: u) } } }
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
