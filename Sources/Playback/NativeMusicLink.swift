import Foundation

/// Native routes observed in each provider's own song-sharing page.
/// The canonical HTTPS identity remains the fallback and the stored destination.
enum NativeMusicLink {
    static func url(for canonical: URL, platform: PlaybackPlatform) -> URL? {
        guard let link = PlatformSongLink.parse(canonical), link.platform == platform else { return nil }
        switch platform {
        case .apple: return nil
        case .netease:
            return URL(string: "orpheus://song/" + link.identifier)
        case .qq:
            let key = UInt64(link.identifier) == nil ? "songmid" : "songid"
            let payload: [String: Any] = ["song": [[key: link.identifier, "type": 0]],
                                         "action": "play", "hideLoading": "1"]
            guard let data = try? JSONSerialization.data(withJSONObject: payload, options: .sortedKeys),
                  let value = String(data: data, encoding: .utf8) else { return nil }
            var components = URLComponents(string: "qqmusic://qq.com/media/playSonglist")!
            components.queryItems = [.init(name: "p", value: value)]
            return components.url
        }
    }
}
