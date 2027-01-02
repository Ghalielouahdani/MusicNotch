// Run offline from the repository root:
// swiftc -swift-version 6 Sources/MusicNotch/Media/{Models,Log,Lyrics}.swift Tests/LyricsChecks.swift -o build/lyrics-checks && build/lyrics-checks
import Foundation

@main
enum LyricsChecks {
    static func reply(_ request: URLRequest, _ status: Int, _ json: String = "") -> (Data, URLResponse) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                       headerFields: ["Retry-After": "30"])!
        return (Data(json.utf8), response)
    }

    static func main() async throws {
        let song = Track(id: "test", title: "Écho + Bleu featuring Guest", artist: "Alpha, Guest",
                         album: "Test", duration: 192, source: .spotify)
        let synced = Lyrics.synced([LyricLine(time: 1.5, text: "sample")])
        let exact = try await LyricsService.lyrics(for: song) { request in
            precondition(request.url!.path.hasSuffix("/get"))
            precondition(request.url!.absoluteString.contains("%2B"))
            return reply(request, 200, #"{"duration":192,"syncedLyrics":"[00:01.50] sample"}"#)
        }
        precondition(exact == synced)
        let fallback = try await LyricsService.lyrics(for: song) { request in
            if request.url!.path.hasSuffix("/get") { return reply(request, 404) }
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            guard items == [URLQueryItem(name: "track_name", value: "Echo Bleu")] else {
                return reply(request, 200, "[]")
            }
            return reply(request, 200, #"""
            [
              {"trackName":"Echo Bleu","artistName":"Someone Else","duration":192,"syncedLyrics":"[00:01] unrelated"},
              {"trackName":"Echo Bleu - Live","artistName":"Alpha","duration":192,"syncedLyrics":"[00:01] live"},
              {"trackName":"Echo Bleu","artistName":"Guest","duration":192,"syncedLyrics":"  [00:01,5] sample"}
            ]
            """#)
        }
        precondition(fallback == synced)
        let empty = try await LyricsService.lyrics(for: song) { request in
            if request.url!.path.hasSuffix("/get") { return reply(request, 404) }
            return reply(request, 200, #"[{"trackName":"Echo Bleu","artistName":"Other","plainLyrics":"unrelated"}]"#)
        }
        precondition(empty == nil)
        let plain = try await LyricsService.lyrics(for: song) { request in
            if request.url!.path.hasSuffix("/get") { return reply(request, 200, #"{"plainLyrics":"sample"}"#) }
            return reply(request, 503)
        }
        precondition(plain == .plain("sample"))
        do {
            _ = try await LyricsService.lyrics(for: song) { request in reply(request, 200, "<html>") }
            fatalError("Malformed responses are not a catalog miss")
        } catch is DecodingError {}
        do {
            _ = try await LyricsService.lyrics(for: song) { request in
                precondition(request.url!.path.hasSuffix("/get"))
                return reply(request, 429)
            }
            fatalError("Rate limit was ignored")
        } catch let error as LyricsService.Unavailable {
            precondition(error.retryAfter == 30)
        }
        let lines = LyricsService.parseLRC("\u{FEFF} [00:01.50] [00:02.00] sample")
        precondition(lines.map(\.time) == [1.5, 2])
        print("PASS exact, alternate credits, accents, versions, wrong artist, plain fallback, malformed data, rate limit and timestamps")
    }
}
