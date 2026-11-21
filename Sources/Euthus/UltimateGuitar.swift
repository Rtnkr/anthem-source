import Foundation

/// Search and import chord sheets from Ultimate Guitar, as the church's chords-pro-convertor does (api/ug-search.js,
/// api/ug-tab.js). UG has no public API: both pages carry their data as JSON in a `js-store` element, which is read here.
/// shortcut: depends on UG's page layout; if UG changes it, search fails with a clear message and paste still works.
enum UltimateGuitar {
    struct Result: Identifiable, Hashable {
        let id: Int
        let song: String
        let artist: String
        let rating: Double
        let votes: Int
        let key: String
        let url: URL
    }

    struct Sheet { let content: String; let song: String; let artist: String; let key: String }

    enum Failure: LocalizedError {
        case layoutChanged, notFound, badURL
        var errorDescription: String? {
            switch self {
            case .layoutChanged: "Ultimate Guitar's page has changed, so Euthus can't read it. Copy the chords from the website and paste them instead."
            case .notFound: "That page has no chords Euthus can read (it may need Ultimate Guitar Pro)."
            case .badURL: "That isn't an Ultimate Guitar link."
            }
        }
    }

    /// A sheet as a library song, the way the Import button makes it.
    static func song(_ sheet: Sheet) -> Song {
        let meta = ChordPro.meta(ChordPro.decodeEntities(sheet.content))
        return Song(title: sheet.song.isEmpty ? "Imported song" : sheet.song, author: sheet.artist,
                    key: sheet.key.isEmpty ? meta.key : sheet.key, ccli: meta.ccli, lyrics: ChordPro.normalize(sheet.content))
    }

    static func search(_ query: String) async throws -> [Result] {
        var c = URLComponents(string: "https://www.ultimate-guitar.com/search.php")!
        c.queryItems = [URLQueryItem(name: "search_type", value: "title"), URLQueryItem(name: "value", value: query)]
        let store = try await jsStore(c.url!)
        let page = (store["store"] as? [String: Any])?["page"] as? [String: Any]
        let results = ((page?["data"] as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        return results.compactMap { r -> Result? in
            // Only free chord sheets; UG mixes in "Pro" adverts and tab/ukulele versions.
            guard r["type"] as? String == "Chords", let s = r["tab_url"] as? String, let url = URL(string: s),
                  isUG(url), !url.path.hasPrefix("/pro") else { return nil }
            return Result(id: r["id"] as? Int ?? s.hashValue, song: r["song_name"] as? String ?? "", artist: r["artist_name"] as? String ?? "",
                          rating: r["rating"] as? Double ?? 0, votes: r["votes"] as? Int ?? 0, key: r["tonality_name"] as? String ?? "", url: url)
        }
        .sorted { $0.votes > $1.votes }
        .prefix(20).map { $0 }
    }

    static func sheet(_ url: URL) async throws -> Sheet {
        guard isUG(url) else { throw Failure.badURL }
        let store = try await jsStore(url)
        let data = ((store["store"] as? [String: Any])?["page"] as? [String: Any])?["data"] as? [String: Any]
        let wiki = (data?["tab_view"] as? [String: Any])?["wiki_tab"] as? [String: Any]
        guard let content = wiki?["content"] as? String else { throw Failure.notFound }
        let tab = data?["tab"] as? [String: Any]
        let cleaned = content.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: #"\[/?tab\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[/?ch\]"#, with: "", options: .regularExpression)
        return Sheet(content: cleaned, song: tab?["song_name"] as? String ?? "", artist: tab?["artist_name"] as? String ?? "",
                     key: tab?["tonality_name"] as? String ?? "")
    }

    /// Only ultimate-guitar.com is ever fetched.
    static func isUG(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "ultimate-guitar.com" || host.hasSuffix(".ultimate-guitar.com")
    }

    private static func jsStore(_ url: URL) async throws -> [String: Any] {
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (body, _) = try await URLSession.shared.data(for: req)
        let html = String(decoding: body, as: UTF8.self)
        guard let r = html.range(of: #"class="js-store" data-content="([^"]*)""#, options: .regularExpression) else { throw Failure.layoutChanged }
        let attr = html[r].dropFirst(#"class="js-store" data-content=""#.count).dropLast()
        guard let json = try? JSONSerialization.jsonObject(with: Data(decodeEntities(String(attr)).utf8)) as? [String: Any] else {
            throw Failure.layoutChanged
        }
        return json
    }

    static func decodeEntities(_ s: String) -> String {
        var out = s
        if let re = try? NSRegularExpression(pattern: "&#(\\d+);") {
            for m in re.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
                guard let r = Range(m.range, in: out), let n = Int(out[Range(m.range(at: 1), in: out)!]), let u = Unicode.Scalar(n) else { continue }
                out.replaceSubrange(r, with: String(Character(u)))
            }
        }
        // &amp; last, so "&amp;quot;" stays the literal text "&quot;".
        return out.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
    }
}
