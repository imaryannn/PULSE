import Foundation

final class SyncedLyricsLookup {
    private struct Record: Decodable {
        let trackName: String
        let artistName: String
        let duration: Double
        let instrumental: Bool
        let syncedLyrics: String?
    }

    private let network: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 7
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config)
    }()

    @discardableResult
    func find(title: String, artist: String, duration: Double, reply: @escaping (LyricSheet?) -> Void) -> URLSessionDataTask? {
        guard (1...3600).contains(duration), let primary = Self.artistParts(artist).first,
              !title.isEmpty else {
            reply(nil)
            return nil
        }
        var requestURL = URLComponents()
        requestURL.scheme = "https"
        requestURL.host = "lrclib.net"
        requestURL.path = "/api/search"
        requestURL.queryItems = [URLQueryItem(name: "track_name", value: title),
                                 URLQueryItem(name: "artist_name", value: primary)]
        guard let url = requestURL.url else { reply(nil); return nil }
        var request = URLRequest(url: url)
        request.setValue("PULSE/1.0 (macOS Live Lyrics)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let wantedTitle = Self.normalized(title)
        let wantedArtists = Set(Self.artistParts(artist).map(Self.normalized))
        let task = network.dataTask(with: request) { data, response, _ in
            guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
                  let data, data.count <= 4_000_000,
                  let records = try? JSONDecoder().decode([Record].self, from: data) else {
                reply(nil)
                return
            }
            let matching = records.filter {
                !$0.instrumental && $0.syncedLyrics != nil &&
                abs($0.duration - duration) <= 2.5 && Self.normalized($0.trackName) == wantedTitle &&
                !wantedArtists.isDisjoint(with: Self.artistParts($0.artistName).map(Self.normalized))
            }.sorted { abs($0.duration - duration) < abs($1.duration - duration) }
            for match in matching {
                if let text = match.syncedLyrics {
                    let sheet = LyricSheet(text)
                    if !sheet.cues.isEmpty { reply(sheet); return }
                }
            }
            reply(nil)
        }
        task.resume()
        return task
    }

    private static func artistParts(_ artist: String) -> [String] {
        artist.components(separatedBy: CharacterSet(charactersIn: ",;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func normalized(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) || CharacterSet.nonBaseCharacters.contains($0) }
            .map(String.init).joined()
    }
}
