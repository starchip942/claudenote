import Foundation
import UIKit

/// What write_on_page receives, in pixels of the picture Claude was shown.
struct PageWriting: Decodable {
    struct Item: Decodable {
        struct Step: Decodable { var say: String?; var calc: String? }
        var type: String
        var x: Double?, y: Double?, x2: Double?, y2: Double?, width: Double?
        var points: [[Double]]?
        var text: String?
        var steps: [Step]?
    }
    private struct Lenient: Decodable {
        var item: Item?
        init(from d: Decoder) throws { item = try? Item(from: d) }
    }
    var newPage: Bool
    var items: [Item]

    private enum Keys: String, CodingKey { case place, items }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        newPage = (try? c.decode(String.self, forKey: .place)) == "new_page"
        // One malformed item must not lose the rest of the answer.
        items = try c.decode([Lenient].self, forKey: .items).compactMap(\.item)
    }
}

/// Which page a picture showed, so Claude's writing lands in the right place even if you've moved on.
struct ScreenInfo: Codable {
    var id = UUID().uuidString
    var notebook: String
    var pageId: String
    var rect: CGRect
    var w: Int
    var h: Int
    var line: Int
    var title: String
    var page: Int
    var part: Bool
    var notes: String
}

/// The link between this iPad and your Claude account. Claude reaches it as a connector, so it uses your normal plan.
struct Bridge {
    static let server = URL(string: "https://nib.metesahin10.workers.dev")!

    struct Writing: Decodable {
        let seq: Int
        let meta: ScreenInfo?
        let input: PageWriting?
        private enum Keys: String, CodingKey { case seq, meta, input }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: Keys.self)
            seq = try c.decode(Int.self, forKey: .seq)
            meta = try? c.decode(ScreenInfo.self, forKey: .meta)
            input = try? c.decode(PageWriting.self, forKey: .input)
        }
    }

    let key: String

    /// Made once on this iPad and kept in its keychain. Whoever has it can see the page you're sharing.
    static var mine: Bridge {
        if Keychain.key.count != 43 { Keychain.key = newKey() }
        return Bridge(key: Keychain.key)
    }

    static func newKey() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { fatalError("No secure random numbers") }
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    var connectorLink: String { Self.server.appending(path: "mcp/\(key)").absoluteString }

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        var r = URLRequest(url: Self.server.appending(path: path).appending(queryItems: query), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.httpMethod = method
        r.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        if let body { r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "content-type") }
        let (data, response) = try await URLSession.shared.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    func share(_ info: ScreenInfo, jpeg: Data) async throws {
        struct Body: Encodable { let meta: ScreenInfo; let jpeg: String }
        _ = try await request("PUT", "app/screen", body: try JSONEncoder().encode(Body(meta: info, jpeg: jpeg.base64EncodedString())))
    }

    /// Asking for what comes after a number also tells the server that everything before it arrived.
    func writings(after seq: Int) async throws -> [Writing] {
        struct Reply: Decodable { let writes: [Writing] }
        return try JSONDecoder().decode(Reply.self, from: try await request("GET", "app/writes", query: [URLQueryItem(name: "after", value: String(seq))])).writes
    }

    func stop() async { _ = try? await request("DELETE", "app/screen") }

    /// Claude accepts connector pictures only up to a certain size, so dense pages are compressed harder.
    static func jpeg(_ image: UIImage, limit: Int = 104_000) -> Data? {
        for q in [0.82, 0.68, 0.55, 0.42, 0.3, 0.2] { if let d = image.jpegData(compressionQuality: q), d.count <= limit { return d } }
        return nil
    }
}
