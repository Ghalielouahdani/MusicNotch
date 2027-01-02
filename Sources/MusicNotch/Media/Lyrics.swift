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

    private static let base = URL(string: "https://lrclib.net/api/")!

    static func lyrics(for track: Track) async -> Lyrics? {
        // The exact lookup first, then a looser search, then one without "(feat. …)" or "- Remastered".
        if let record = await exactMatch(for: track), let lyrics = lyrics(from: record) {
            return lyrics
        }
        let title = cleaned(track.title)
        for name in Set([track.title, title]) {
            let results = await search(title: name, artist: track.artist)
            if let lyrics = bestMatch(in: results, duration: track.duration).flatMap(lyrics(from:)) {
                return lyrics
            }
        }
        return nil
    }

    private static func exactMatch(for track: Track) async -> Record? {
        var query = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist),
            URLQueryItem(name: "album_name", value: track.album),
        ]
        if track.duration > 0 {
            query.append(URLQueryItem(name: "duration", value: String(Int(track.duration.rounded()))))
        }
        return await fetch("get", query: query, as: Record.self)
    }

    private static func search(title: String, artist: String) async -> [Record] {
        await fetch("search", query: [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
        ], as: [Record].self) ?? []
    }

    /// The closest length wins, synced lyrics first. Anything more than a few seconds off is another version.
    private static func bestMatch(in records: [Record], duration: TimeInterval) -> Record? {
        let usable = records.filter { record in
            guard duration > 0, let length = record.duration else { return true }
            return abs(length - duration) <= 3
        }
        return usable.first { $0.syncedLyrics?.isEmpty == false }
            ?? usable.first { $0.plainLyrics?.isEmpty == false }
            ?? usable.first { $0.instrumental == true }
    }

    private static func lyrics(from record: Record) -> Lyrics? {
        if let synced = record.syncedLyrics.map(parseLRC), !synced.isEmpty {
            return .synced(synced)
        }
        if let plain = record.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines), !plain.isEmpty {
            return .plain(plain)
        }
        return record.instrumental == true ? .instrumental : nil
    }

    private static func fetch<Response: Decodable>(_ path: String, query: [URLQueryItem], as type: Response.Type) async -> Response? {
        guard !Task.isCancelled else { return nil }
        var components = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = query
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        // LRCLIB asks clients to say who they are.
        request.setValue("MusicNotch (macOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// "Song (feat. Someone) - Remastered 2011" → "Song".
    static func cleaned(_ title: String) -> String {
        var title = title
        for pattern in [#"\s*[\(\[](feat\.?|ft\.?|with)\s[^\)\]]*[\)\]]"#, #"\s+-\s+.*$"#] {
            title = title.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return title.trimmingCharacters(in: .whitespaces)
    }

    /// Parses `[mm:ss.xx] text` lines. A line may carry several timestamps; tags like `[ar:…]` are skipped.
    static func parseLRC(_ text: String) -> [LyricLine] {
        let stamp = /\[(\d+):(\d+(?:\.\d+)?)\]/
        var lines: [LyricLine] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var times: [TimeInterval] = []
            while let match = rest.prefixMatch(of: stamp) {
                if let minutes = Double(match.1), let seconds = Double(match.2) {
                    times.append(minutes * 60 + seconds)
                }
                rest = rest[match.range.upperBound...]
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
        case loaded(Lyrics)
        case missing
    }

    private(set) var state: State = .idle

    @ObservationIgnored private var loadedKey: String?
    @ObservationIgnored private var cache: [String: Lyrics?] = [:]
    @ObservationIgnored private var lookup: Task<Void, Never>?

    func request(_ track: Track?) {
        guard track.map(Self.key(for:)) != loadedKey else { return }
        lookup?.cancel()
        guard let track else {
            loadedKey = nil
            state = .idle
            return
        }
        let key = Self.key(for: track)
        loadedKey = key
        if let cached = cache[key] {
            state = cached.map(State.loaded) ?? .missing
            return
        }
        state = .loading
        lookup = Task { [weak self] in
            let lyrics = await LyricsService.lyrics(for: track)
            guard let self, loadedKey == key, !Task.isCancelled else { return }
            if cache.count >= 48 { cache.removeAll(keepingCapacity: true) }
            cache[key] = lyrics
            state = lyrics.map(State.loaded) ?? .missing
        }
    }

    static func key(for track: Track) -> String {
        "\(track.source.rawValue):\(track.id):\(track.title):\(track.artist)"
    }
}
