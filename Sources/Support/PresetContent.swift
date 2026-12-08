import Foundation

/// 0.5.46 (anson 11-30 「把原来 ChatGPT 搞的那些所有预设故事和关系发现全部去掉…只放唯一一首
/// 预设的海街日记」): the app ships no pre-written stories or hand-made relations. Every song is
/// looked up; the one exception is the 海街日记 welcome song (BundledWelcomeCase) shown on an
/// otherwise empty first visit.
///
/// The seed demo graph (in the pool, JANE DOE, …), the editorial starter pack, the SPY×FAMILY
/// recording patch, the reviewed relations and the identity anchors remain only as simulator test
/// fixtures: release builds never load them, and copies an older version saved into the catalog
/// are removed on launch (CatalogStore.purgePresets).
enum PresetContent {
    #if DEBUG
    /// Unit tests switch the release behavior on for one test at a time.
    nonisolated(unsafe) static var testingReleaseBehavior = false
    #endif
    static var enabled: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if testingReleaseBehavior { return false }
        // `--ui-no-presets` previews the release behavior in the simulator.
        return !ProcessInfo.processInfo.arguments.contains("--ui-no-presets")
        #else
        return false
        #endif
    }
}
