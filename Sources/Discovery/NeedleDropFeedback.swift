import CoreHaptics

/// The tip makes contact, then settles more softly into the groove.
@MainActor final class NeedleDropFeedback {
    static let shared = NeedleDropFeedback()
    private var engine: CHHapticEngine?
    private var player: CHHapticPatternPlayer?

    static func pattern() throws -> CHHapticPattern {
        func tap(at time: TimeInterval, intensity: Float, sharpness: Float) -> CHHapticEvent {
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                .init(parameterID: .hapticIntensity, value: intensity),
                .init(parameterID: .hapticSharpness, value: sharpness)
            ], relativeTime: time)
        }
        return try CHHapticPattern(events: [
            tap(at: 0, intensity: 0.32, sharpness: 0.37),
            tap(at: 0.072, intensity: 0.16, sharpness: 0.10)
        ], parameters: [])
    }

    func play() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let active = try engine ?? CHHapticEngine()
            active.playsHapticsOnly = true
            active.isMutedForAudio = true
            active.isAutoShutdownEnabled = true
            engine = active
            try active.start()
            let next = try active.makePlayer(with: Self.pattern())
            try next.start(atTime: CHHapticTimeImmediate)
            player = next
        } catch {
            // A background transition or unavailable engine must never replay a late success.
            player = nil
            engine = nil
        }
    }
}
