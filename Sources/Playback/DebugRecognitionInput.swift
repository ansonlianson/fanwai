#if DEBUG
import AVFAudio
import ShazamKit

/// Optional diagnostic input. Only the owner of the matching engine releases its audio session.
@MainActor final class DebugRecognitionInput {
    static let preference = "recognition.debug.mixingInput"
    private let engine = AVAudioEngine()
    private let matcher = SHSession()
    private var installed = false
    private var activated = false

    func result() async throws -> SHSession.Result? {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
        try session.setActive(true)
        activated = true
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.fileReadUnknown) }
        var results = matcher.results.makeAsyncIterator()
        Self.install(input, format: format, matcher: matcher)
        installed = true
        engine.prepare()
        try engine.start()
        return await results.next()
    }

    private nonisolated static func install(_ input: AVAudioInputNode, format: AVAudioFormat, matcher: SHSession) {
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, time in
            matcher.matchStreamingBuffer(buffer, at: time)
        }
    }

    func stop() {
        engine.stop()
        if installed { engine.inputNode.removeTap(onBus: 0); installed = false }
        if activated {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            activated = false
        }
    }
}
#endif
