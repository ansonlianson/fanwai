#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

enum RecognitionSample: String {
    case exact, several, absent, noMatch, timeout
    static var active: Self? {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--ui-isolate-data"),
              let arg = args.first(where: { $0.hasPrefix("--ui-recognition=") }) else { return nil }
        return Self(rawValue: String(arg.dropFirst("--ui-recognition=".count)))
    }
    var song: RecognizedSong {
        if self == .several {
            return .init(shazamID: nil, appleID: "535824738", appleURL: URL(string: "https://music.apple.com/tw/song/535824738"), title: "晴天", artist: "周杰倫", isrc: nil, artwork: "", album: "葉惠美", seconds: 269.747)
        }
        return .init(shazamID: nil, appleID: "1837522108", appleURL: URL(string: "https://music.apple.com/us/song/1837522108"),
              title: "in the pool", artist: "牛尾憲輔", isrc: nil, artwork: "",
              album: self == .exact ? "CHAINSAW MAN THE MOVIE: REZE ARC original soundtrack -summer's end-" : "", seconds: 245)
    }
    @MainActor func warmCover(for rows: [PlatformRecording]) {
        guard self == .exact, let image = UIImage(named: "pool") else { return }
        for row in rows where ["qq:song:605086504", "netease:song:3372716764"].contains(row.id) {
            if let url = URL(string: row.artwork) { ArtworkImageCache.shared.remember(image, for: url) }
        }
    }
    func candidates(_ platform: PlaybackPlatform) -> [PlatformRecording]? {
        switch self {
        case .absent: return []

        default: return nil
        }
    }
}
#endif
