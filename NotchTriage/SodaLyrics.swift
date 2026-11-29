import Foundation

/// Searches Soda Music's catalogue and reads its timed web lyric payload.
enum SodaLyrics {
    enum LookupError: Error {
        case emptyResponse, invalidResponse, httpError, unexpectedStatus(Int)

        var statusMessage: String {
            switch self {
            case .emptyResponse: "汽水音乐接口返回空响应"
            case .invalidResponse, .unexpectedStatus: "汽水音乐接口响应异常"
            case .httpError: "汽水音乐接口返回 HTTP 错误"
            }
        }
    }

    private struct Track {
        let id: String
        let title: String
        let artist: String
        let album: String
        let duration: Double

        func matches(_ media: MediaSnapshot) -> Bool {
            LyricsProvider.matches(title: title, artist: artist, duration: duration, media: media)
        }
    }

    private typealias JSON = [String: Any]

    static func lookup(_ media: MediaSnapshot) async throws -> LyricsDocument? {
        try await lookup(media, fetch: json)
    }

    static func lookup(
        _ media: MediaSnapshot,
        fetch: (URL) async throws -> [String: Any]
    ) async throws -> LyricsDocument? {
        let keyword = "\(media.title) \(media.artist)"
        let searchResults = try await search(keyword, fetch: fetch)
        let album = LyricsProvider.normalized(media.album)
        let ranked = searchResults.filter { $0.matches(media) }.sorted {
            let leftAlbum = !album.isEmpty && LyricsProvider.normalized($0.album) == album
            let rightAlbum = !album.isEmpty && LyricsProvider.normalized($1.album) == album
            if leftAlbum != rightAlbum { return leftAlbum }
            guard media.duration > 0 else { return false }
            return abs($0.duration - media.duration) < abs($1.duration - media.duration)
        }
        var found: [LyricsDocument] = []
        var checked = Set<String>()
        var detailFailures: [Error] = []
        for track in ranked {
            guard checked.insert(track.id).inserted else { continue }
            try Task.checkCancellation()
            do {
                if let document = try await lyrics(for: track.id, media: media, fetch: fetch) {
                    found.append(document)
                }
            } catch {
                try Task.checkCancellation()
                detailFailures.append(error)
            }
            if checked.count == 3 { break }
        }
        if !checked.isEmpty, detailFailures.count == checked.count, let error = detailFailures.first {
            throw error
        }
        return LyricsProvider.best(found)
    }

    private static func search(
        _ keyword: String,
        fetch: (URL) async throws -> JSON
    ) async throws -> [Track] {
        do {
            // The generic web search and catalogue use different duration units.
            let url = endpoint("https://api-vehicle.volcengine.com/v2/search/type", [
                "keyword": keyword, "search_source": "qishui", "search_type": "music",
                "real_offset": "0", "limit": "20"
            ])
            let result = try await fetch(url)
            try checkStatus(result["errno"])
            guard let data = result["data"] as? JSON, let rows = data["list"] as? [JSON] else {
                throw LookupError.invalidResponse
            }
            return rows.compactMap { row in
                guard let id = identifier(row["item_id"]),
                      let title = row["title"] as? String,
                      let artist = (row["author_info"] as? JSON)?["name"] as? String else { return nil }
                return Track(id: id, title: title, artist: artist, album: "",
                             duration: (row["duration"] as? NSNumber)?.doubleValue ?? 0)
            }
        } catch {
            try Task.checkCancellation()
            // Retain the older catalogue search for environments where it still responds.
            let url = endpoint("https://api.qishui.com/luna/search/track", [
                "q": keyword, "cursor": "0", "count": "20", "aid": "386088"
            ])
            let result = try await fetch(url)
            try checkStatus(result["status_code"])
            guard let groups = result["result_groups"] as? [JSON] else { throw LookupError.invalidResponse }
            return groups.flatMap { $0["data"] as? [JSON] ?? [] }.compactMap { row in
                ((row["entity"] as? JSON)?["track"] as? JSON).flatMap(catalogueTrack)
            }
        }
    }

    private static func lyrics(
        for id: String,
        media: MediaSnapshot,
        fetch: (URL) async throws -> JSON
    ) async throws -> LyricsDocument? {
        let query = ["track_id": id, "device_platform": "web"]
        let detail: (Track, JSON?)
        do {
            detail = try readDetail(await fetch(endpoint("https://beta-luna.douyin.com/luna/h5/seo_track", query)), id: id)
        } catch {
            try Task.checkCancellation()
            detail = try readDetail(await fetch(endpoint("https://api.qishui.com/luna/h5/seo_track", query)), id: id)
        }
        let (track, lyric) = detail
        guard track.matches(media), let lyric, let raw = lyric["content"] as? String,
              var document = LyricsKRC.parse(raw, duration: media.duration)
                ?? LyricsParser.parse(raw, source: "汽水音乐", duration: media.duration) else { return nil }
        document.source = "汽水音乐"
        if let translations = lyric["translations"] as? JSON, let translated = translations["cn"] as? String {
            LyricsParser.attach(translated, to: &document, as: .translation)
        }
        document.trackIdentifier = "soda:\(track.id)"
        document.matchedTitle = track.title
        document.matchedArtist = track.artist
        document.matchedAlbum = track.album
        document.matchedDuration = track.duration
        let album = LyricsProvider.normalized(media.album)
        document.matchScore = 7 + (!album.isEmpty && LyricsProvider.normalized(track.album) == album ? 2 : 0)
        return document
    }

    private static func readDetail(_ result: JSON, id: String) throws -> (Track, JSON?) {
        try checkStatus(result["status_code"])
        guard let seo = result["seo_track"] as? JSON, let metadata = seo["track"] as? JSON,
              let track = catalogueTrack(metadata), track.id == id else { throw LookupError.invalidResponse }
        return (track, result["lyric"] as? JSON ?? seo["lyric"] as? JSON)
    }

    private static func catalogueTrack(_ row: JSON) -> Track? {
        guard let id = identifier(row["id"]), let title = row["name"] as? String,
              let artists = row["artists"] as? [JSON] else { return nil }
        return Track(
            id: id,
            title: title,
            artist: artists.compactMap { $0["name"] as? String }.joined(separator: " / "),
            album: (row["album"] as? JSON)?["name"] as? String ?? "",
            duration: ((row["duration"] as? NSNumber)?.doubleValue ?? 0) / 1_000
        )
    }

    private static func identifier(_ value: Any?) -> String? {
        guard let id = value as? String ?? (value as? NSNumber)?.stringValue,
              !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return id
    }

    private static func checkStatus(_ value: Any?) throws {
        if let code = value as? Int, code != 0 { throw LookupError.unexpectedStatus(code) }
    }

    private static func endpoint(_ base: String, _ parameters: [String: String]) -> URL {
        var url = URLComponents(string: base)!
        url.queryItems = parameters.keys.sorted().map { URLQueryItem(name: $0, value: parameters[$0]) }
        return url.url!
    }

    private static func json(_ url: URL) async throws -> JSON {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/124 Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LookupError.httpError }
        guard !data.isEmpty else { throw LookupError.emptyResponse }
        guard data.count < 2_000_000,
              let root = try? JSONSerialization.jsonObject(with: data) as? JSON else {
            throw LookupError.invalidResponse
        }
        return root
    }
}
