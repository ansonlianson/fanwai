import Foundation
import SwiftUI
import UIKit

enum LookupArtworkFiles {
    static let group = "group.xyz.fanwai.app.systemlookup"
    static func file(_ name: String) -> URL? {
        guard UUID(uuidString: name) != nil else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent(name + ".jpg")
    }
}

private struct LookupTaskIDKey: EnvironmentKey { static let defaultValue = "" }
private struct LookupArtworkFileKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var lookupTaskID: String {
        get { self[LookupTaskIDKey.self] }
        set { self[LookupTaskIDKey.self] = newValue }
    }
    var lookupArtworkFile: String? {
        get { self[LookupArtworkFileKey.self] }
        set { self[LookupArtworkFileKey.self] = newValue }
    }
}

/// The extension reads a bounded local thumbnail. It does not fetch artwork or
/// receive arbitrary filesystem paths / remote URLs in ActivityKit state.
struct LookupArtworkView: View {
    @Environment(\.lookupArtworkFile) private var filename
    private var image: Image {
        if let filename, let file = LookupArtworkFiles.file(filename),
           let image = UIImage(contentsOfFile: file.path) { Image(uiImage: image) }
        else { Image("LookupVinyl") }
    }
    var body: some View { image.resizable().interpolation(.high).scaledToFill() }
}
