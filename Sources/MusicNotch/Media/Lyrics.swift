import Foundation
import Observation

/// One line of time-synced lyrics.
struct LyricLine: Equatable, Sendable {
    /// When the line starts, in seconds into the song.
    var time: TimeInterval
    /// Empty for an instrumental gap.
    var text: String
}

enum Lyrics: Equatable, Sendable {
    case synced([LyricLine])
    case plain(String)
    case instrumental
}

/// Looks lyrics up on LRCLIB, a free, open lyrics database with time-synced lines.
enum LyricsService {
    private struct Record: Decodable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    /// LRCLIB is busy or down.
    struct Unavailable: Error {
        /// How long it asks to wait, in seconds.
        var retryAfter: TimeInterval?
    }

    private static let base = URL(string: "https://lrclib.net/api/")!

    typealias Request = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Only a completed search can establish that the catalog has no match.
    static func lyrics(for track: Track, request: Request = { try await URLSession.shared.data(for: $0) }) async throws -> Lyrics? {
        var found: [Record] = []
        var failure: Error?
        let queries = searches(for: track)
        for (path, query) in queries {
            try Task.checkCancellation()
            do {
                if path == "get" {
                    if let exact = try await fetch(path, query: query, as: Record.self, request: request) {
                        found.append(exact)
                    }
                } else {
                    let hits = try await fetch(path, query: query, as: [Record].self, request: request) ?? []
                    found += hits.filter { isUsable($0, for: track) }
                }
                if let lines = synced(ofSameLengthIn: found, for: track) { return .synced(lines) }
            } catch {
                try Task.checkCancellation()
                // Keep a usable plain result if a later search fails. Don't issue
                // more requests on a network outage or while rate limited.
                failure = error
                if error is Unavailable || error is URLError { break }
            }
        }
        if let result = best(in: found, for: track) { return result }
        if let failure { throw failure }
        return nil
    }

    private static func searches(for track: Track) -> [(String, [URLQueryItem])] {
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty else { return [] }
        let name = URLQueryItem(name: "track_name", value: title)
        let credit = URLQueryItem(name: "artist_name", value: artist)
        var queries: [(String, [URLQueryItem])] = []
        if track.duration > 0, !track.album.isEmpty {
            queries.append(("get", [name, credit, URLQueryItem(name: "album_name", value: track.album),
                URLQueryItem(name: "duration", value: String(Int(track.duration.rounded())))]))
        }
        queries.append(("search", [name, credit]))
        let short = cleaned(title)
        let first = artists(in: artist).first ?? artist
        if !short.isEmpty, short != title || first != artist {
            queries.append(("search", [URLQueryItem(name: "track_name", value: short),
                                       URLQueryItem(name: "artist_name", value: first)]))
        }
        // Alternate credits and punctuation can prevent a server-side match.
        // Keep the title and artist checks below even on a title-only search.
        let words = bare(title).folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        if !words.isEmpty {
            queries.append(("search", [URLQueryItem(name: "q", value: "\(words) \(first)")]))
            queries.append(("search", [URLQueryItem(name: "track_name", value: words)]))
        }
        return queries
    }

    /// A search also returns other songs with a similar title. The wrong lyrics are worse than none.
    private static func isUsable(_ record: Record, for track: Track) -> Bool {
        guard let name = record.trackName, version(name) == version(track.title) else { return false }
        if isSameSong(record, as: track) { return true }
        return track.duration > 0 && record.duration != nil && isSameLength(record, as: track)
            && isSameSong(record, as: track, by: bare)
    }

    /// Synced before plain, and the right length before another one.
    private static func best(in records: [Record], for track: Track) -> Lyrics? {
        if let lines = synced(ofSameLengthIn: records, for: track) { return .synced(lines) }
        let sameLength = records.filter { isSameLength($0, as: track) }
        // The same song in another length, like a single with a longer ending.
        let others = track.duration <= 0 ? [] : records
            .filter { !isSameLength($0, as: track) && isSameSong($0, as: track) }
            .sorted { gap($0, track) < gap($1, track) }

        // Its lines still fall in the right place when it's close, unless it's a live take or
        // a remix. Lines past the end mean it's another cut.
        for record in others where gap(record, track) <= 15 && isSameSong(record, as: track, by: withoutGuests) {
            if let lines = syncedLines(of: record), let last = lines.last, last.time < track.duration { return .synced(lines) }
        }
        if let text = (sameLength + others).lazy.compactMap(words(of:)).first { return .plain(text) }
        return sameLength.contains { $0.instrumental == true } ? .instrumental : nil
    }

    /// Those that say their length first.
    private static func synced(ofSameLengthIn records: [Record], for track: Track) -> [LyricLine]? {
        let usable = records.filter { isSameLength($0, as: track) && syncedLines(of: $0) != nil }
        return (usable.first { $0.duration != nil } ?? usable.first).flatMap(syncedLines(of:))
    }

    private static func isSameLength(_ record: Record, as track: Track) -> Bool {
        gap(record, track) <= 3
    }

    /// In seconds. None when either length isn't known.
    private static func gap(_ record: Record, _ track: Track) -> TimeInterval {
        guard track.duration > 0, let length = record.duration else { return 0 }
        return abs(length - track.duration)
    }

    /// The title has to be the same once simplified, and one artist in common is enough.
    private static func isSameSong(_ record: Record, as track: Track, by simplify: (String) -> String = cleaned) -> Bool {
        let credits = Set(artists(in: record.artistName ?? "").map(key))
        var name = record.trackName ?? ""
        // Some are filed as "Artist - Song".
        if let dash = name.range(of: " - "), credits.contains(key(String(name[..<dash.lowerBound]))) {
            name = String(name[dash.upperBound...])
        }
        let title = key(simplify(track.title))
        return !title.isEmpty && title == key(simplify(name))
            && !credits.isDisjoint(with: artists(in: track.artist).map(key))
    }

    /// Don't let a broad title search substitute a different recording.
    private static func version(_ title: String) -> String? {
        let folded = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let pattern = #"\b(instrumental|karaoke|live|remix|acoustic|acoustique|sped up|slowed)\b"#
        guard let range = folded.range(of: pattern, options: .regularExpression) else { return nil }
        return String(folded[range])
    }

    /// Each artist of a credit, then the credit as a whole: some names hold a comma or an "&".
    private static func artists(in credit: String) -> [String] {
        let separator = #"\s*[,;/&+]\s*|\s+(x|and|et|vs\.?|feat\.?|ft\.?|featuring)\s+"#
        let names = credit.replacingOccurrences(of: separator, with: "\n", options: [.regularExpression, .caseInsensitive])
            .components(separatedBy: "\n")
        return (names + [credit]).filter { !key($0).isEmpty }
    }

    /// Lowercase letters and digits only, without accents, so spellings can be compared.
    private static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func syncedLines(of record: Record) -> [LyricLine]? {
        guard let lines = record.syncedLyrics.map(parseLRC), !lines.isEmpty else { return nil }
        return lines
    }

    private static func words(of record: Record) -> String? {
        if let plain = record.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty { return plain }
        return syncedLines(of: record)?.map(\.text).joined(separator: "\n")
    }

    /// Nil when nothing matches.
    private static func fetch<Response: Decodable>(_ path: String, query: [URLQueryItem], as type: Response.Type, request send: Request) async throws -> Response? {
        var components = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = query
        // URLComponents leaves literal plus signs unescaped in a query.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        // LRCLIB asks clients to say who they are.
        request.setValue("MusicNotch (macOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await send(request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        switch http.statusCode {
        case 200: return try JSONDecoder().decode(type, from: data)
        case 404: return nil
        case 429, 500...: throw Unavailable(retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
        case 400, 422: return nil // Incomplete metadata. Try a less restrictive query.
        default: throw Unavailable(retryAfter: nil)
        }
    }

    /// "Song (feat. Someone) - Remastered 2011" → "Song".
    static func cleaned(_ title: String) -> String {
        withoutGuests(title).replacingOccurrences(of: #"\s+-\s+.*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// "Song (From a Film) [Deluxe]" → "Song". Titles that are all note, like "(Interlude)", stay.
    private static func bare(_ title: String) -> String {
        let bare = cleaned(title).replacingOccurrences(of: #"\s*[\(\[].*$"#, with: "", options: .regularExpression)
        return bare.isEmpty ? title : bare
    }

    /// "Song (feat. Someone) - Live" → "Song - Live".
    private static func withoutGuests(_ title: String) -> String {
        let guests = #"(?i)\s*[\(\[]\s*(?:feat(?:uring)?|ft|with)\.?\s+[^\)\]]*[\)\]]|\s+(?:feat(?:uring)?|ft)\.?\s+.*$"#
        return title.replacingOccurrences(of: guests, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Parses `[mm:ss.xx] text` lines. A line may carry several timestamps; tags like `[ar:…]` are skipped.
    static func parseLRC(_ text: String) -> [LyricLine] {
        let stamp = /\[(\d+):(\d+(?:[.,]\d+)?)\]/
        var lines: [LyricLine] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = raw.drop(while: { $0.isWhitespace || $0 == "\u{FEFF}" })
            var times: [TimeInterval] = []
            while let match = rest.prefixMatch(of: stamp) {
                if let minutes = Double(match.1), let seconds = Double(match.2.replacingOccurrences(of: ",", with: ".")) {
                    times.append(minutes * 60 + seconds)
                }
                rest = rest[match.range.upperBound...].drop(while: \.isWhitespace)
            }
            let words = rest.trimmingCharacters(in: .whitespaces)
            lines += times.map { LyricLine(time: $0, text: words) }
        }
        lines.sort { $0.time < $1.time }
        // Drop the gap that often opens the file, so the panel starts on the first sung line.
        while lines.first?.text.isEmpty == true { lines.removeFirst() }
        return lines
    }
}

/// Shared by the full-screen player and the optional sleep wallpaper.
@MainActor
@Observable
final class LyricsController {
    enum State: Equatable {
        case idle
        case loading
        /// LRCLIB didn't answer. It's asked again in a moment.
        case retrying
        case loaded(Lyrics)
        case missing
    }

    /// Seconds before asking again, longer each time. The last one repeats while the song is on.
    private static let retryDelays: [TimeInterval] = [3, 10, 30, 60]

    private(set) var state: State = .idle

    @ObservationIgnored private var currentTrack: Track?
    private var loadedKey: String? { currentTrack.map(Self.key(for:)) }
    @ObservationIgnored private var cache: [String: Lyrics] = [:]
    @ObservationIgnored private var lookup: Task<Void, Never>?

    func request(_ track: Track?) {
        guard track.map(Self.key(for:)) != loadedKey else { return }
        lookup?.cancel()
        currentTrack = track
        guard let track else {
            state = .idle
            return
        }
        let key = Self.key(for: track)
        if let cached = cache[key] {
            state = .loaded(cached)
            return
        }
        state = .loading
        lookup = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                do {
                    let lyrics = try await LyricsService.lyrics(for: track)
                    guard let self, loadedKey == key, !Task.isCancelled else { return }
                    if let lyrics {
                        if cache.count >= 48 { cache.removeAll(keepingCapacity: true) }
                        cache[key] = lyrics
                    }
                    state = lyrics.map(State.loaded) ?? .missing
                    return
                } catch {
                    guard let self, loadedKey == key, !Task.isCancelled else { return }
                    Log.media.error("lyrics failed: \(String(describing: error), privacy: .private)")
                    state = .retrying
                    try? await Task.sleep(for: .seconds(Self.delay(after: error, failures: failures)))
                    failures += 1
                }
            }
        }
    }

    func retry() {
        guard state == .missing, let track = currentTrack else { return }
        currentTrack = nil
        request(track)
    }

    private static func delay(after error: Error, failures: Int) -> TimeInterval {
        let asked = (error as? LyricsService.Unavailable)?.retryAfter ?? 0
        // Some luck keeps many Macs from all coming back at once.
        return max(asked, retryDelays[min(failures, retryDelays.count - 1)]) * Double.random(in: 1...1.3)
    }

    static func key(for track: Track) -> String {
        "\(track.source.rawValue):\(track.id):\(track.title):\(track.artist):\(track.album):\(Int(track.duration.rounded()))"
    }
}
