import Foundation

enum ClaudeModel: String, CaseIterable, Identifiable {
    case opus = "claude-opus-5-6", sonnet = "claude-sonnet-5-6", haiku = "claude-haiku-5-5"
    var id: String { rawValue }
    var name: String { switch self { case .opus: "Opus 5.6"; case .sonnet: "Sonnet 5.6"; case .haiku: "Haiku 5.5" } }
    var about: String {
        switch self {
        case .opus: "Most careful with hard questions"
        case .sonnet: "Half the price of Opus"
        case .haiku: "Cheapest, for quick things"
        }
    }
    static var current: ClaudeModel { UserDefaults.standard.string(forKey: "model").flatMap(Self.init) ?? .opus }
}

/// What write_on_page receives, in pixels of the picture Claude was sent.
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

/// Talks to Claude only while a question is being answered. Nothing is sent at any other time.
struct ClaudeClient {
    enum Event { case text(String), writing(PageWriting) }
    struct Failure: LocalizedError { var errorDescription: String? }

    static let newPageSize = (w: 1000, h: 1414)

    private static var tool: [String: Any] {
        let num: [String: Any] = ["type": "number"]
        return [
            "name": "write_on_page",
            "description": "Write and draw on the student's page. All positions are absolute pixels in the most recent picture, from its top left. With place new_page, positions are on an empty \(newPageSize.w) x \(newPageSize.h) page instead. Types: note = movable text block (x, y, width, steps); the app wraps it and shows each calc in a gray box, so use one note for one explanation. label = a few characters on a figure, such as an angle (x, y, text). hint = a closed chip the student taps to open (x, y, text). ellipse, rect, highlight = opposite corners (x, y, x2, y2). line, arrow = from (x, y) to (x2, y2). path = points, for curves and graphs.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "place": ["type": "string", "enum": ["here", "new_page"]],
                    "items": ["type": "array", "items": [
                        "type": "object",
                        "properties": [
                            "type": ["type": "string", "enum": ["note", "label", "hint", "ellipse", "rect", "highlight", "line", "arrow", "path"]],
                            "x": num, "y": num, "x2": num, "y2": num, "width": num,
                            "points": ["type": "array", "items": ["type": "array", "items": num]],
                            "text": ["type": "string"],
                            "steps": ["type": "array", "items": [
                                "type": "object",
                                "properties": [
                                    "say": ["type": "string", "description": "One short plain sentence. No LaTeX."],
                                    "calc": ["type": "string", "description": "One calculation, no words. Simple LaTeX: \\frac{a}{b}, \\sqrt{x}, x^2, a_{1}, \\cdot"],
                                ],
                            ] as [String: Any]],
                        ] as [String: Any],
                        "required": ["type"],
                    ] as [String: Any]],
                ] as [String: Any],
                "required": ["place", "items"],
            ] as [String: Any],
        ]
    }

    /// Streams one answer. Returns Claude's turn exactly as received, for follow-up questions.
    static func ask(messages: [[String: Any]], key: String, model: ClaudeModel, notes: String,
                    on event: @escaping @MainActor (Event) -> Void) async throws -> [[String: Any]] {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 180)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model.rawValue, "max_tokens": 16000, "stream": true,
            "system": Prompt.system(notes: notes), "tools": [tool], "messages": messages,
        ] as [String: Any])

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var body = Data()
            for try await b in bytes { body.append(b); if body.count > 20_000 { break } }
            throw Failure(errorDescription: explain(status, body))
        }

        var reader = StreamReader()
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            for e in try reader.read(Data(line.dropFirst(5).utf8)) { await event(e) }
        }
        guard reader.finished else { throw Failure(errorDescription: "The connection dropped before Claude finished. Try again.") }
        if reader.stop == "max_tokens" { throw Failure(errorDescription: "The answer was too long to finish. Select one question and try again.") }
        if reader.stop == "refusal" { throw Failure(errorDescription: "Claude didn't answer this one. Try asking in a different way.") }
        return reader.blocks
    }

    private static func explain(_ status: Int, _ body: Data) -> String {
        let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let detail = (j?["error"] as? [String: Any])?["message"] as? String ?? ""
        switch status {
        case 401: return "Claude didn't accept your API key. Check it in Settings."
        case 429: return "You've reached your API limit for now. Wait a minute and try again."
        case 500...599: return "Claude is busy right now. Try again in a moment."
        default: return detail.isEmpty ? "Claude couldn't be reached (error \(status))." : detail
        }
    }
}

/// Puts the streamed pieces back together.
struct StreamReader {
    private(set) var blocks: [[String: Any]] = []
    private(set) var stop: String?
    private(set) var finished = false
    private var json = ""

    mutating func read(_ data: Data) throws -> [ClaudeClient.Event] {
        guard let e = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        switch e["type"] as? String {
        case "content_block_start":
            blocks.append(e["content_block"] as? [String: Any] ?? [:])
            json = ""
        case "content_block_delta":
            guard let d = e["delta"] as? [String: Any], !blocks.isEmpty else { break }
            let i = blocks.count - 1
            func add(_ field: String) { blocks[i][field] = (blocks[i][field] as? String ?? "") + (d[field] as? String ?? "") }
            switch d["type"] as? String {
            case "text_delta": add("text"); return [.text(d["text"] as? String ?? "")]
            case "thinking_delta": add("thinking")
            case "signature_delta": add("signature")
            case "input_json_delta": json += d["partial_json"] as? String ?? ""
            default: break
            }
        case "content_block_stop":
            guard let i = blocks.indices.last, blocks[i]["type"] as? String == "tool_use" else { break }
            let raw = Data((json.isEmpty ? "{}" : json).utf8)
            blocks[i]["input"] = (try? JSONSerialization.jsonObject(with: raw)) ?? [String: Any]()
            if let w = try? JSONDecoder().decode(PageWriting.self, from: raw) { return [.writing(w)] }
        case "message_delta":
            stop = (e["delta"] as? [String: Any])?["stop_reason"] as? String ?? stop
        case "message_stop": finished = true
        case "error":
            throw ClaudeClient.Failure(errorDescription: (e["error"] as? [String: Any])?["message"] as? String ?? "Claude stopped unexpectedly. Try again.")
        default: break
        }
        return []
    }
}
