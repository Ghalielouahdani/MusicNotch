import Foundation

/// Finds covers in Apple's public catalog for songs Music won't hand over artwork for.
///
/// A song streamed from Apple Music that isn't in the library reaches AppleScript with
/// no artwork at all, so the cover has to come from the catalog instead.
enum MusicCatalog {
    private struct Response: Decodable {
        struct Result: Decodable {
            var trackName: String?
            var artistName: String?
            var collectionName: String?
            var artworkUrl100: String?
        }
        var results: [Result]
    }

    static func artworkURL(for track: Track) async -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(track.artist) \(track.title)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "10"),
        ]
        if let region = Locale.current.region?.identifier {
            components.queryItems?.append(URLQueryItem(name: "country", value: region))
        }
        guard let url = components.url,
              let data = try? await URLSession.shared.data(from: url).0,
              let response = try? JSONDecoder().decode(Response.self, from: data)
        else { return nil }

        let byArtist = response.results.filter { matches($0.artistName, track.artist) }
        let best = byArtist.first { matches($0.trackName, track.title) && matches($0.collectionName, track.album) }
            ?? byArtist.first { matches($0.collectionName, track.album) }
            ?? byArtist.first { matches($0.trackName, track.title) }
        // The search returns 100px thumbnails; the same path serves any size.
        return best?.artworkUrl100
            .map { $0.replacingOccurrences(of: "100x100bb", with: "600x600bb") }
            .flatMap(URL.init(string:))
    }

    private static func matches(_ found: String?, _ wanted: String) -> Bool {
        guard let found, !wanted.isEmpty else { return false }
        return found.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
