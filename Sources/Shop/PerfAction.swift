import Foundation
import os
#if targetEnvironment(simulator)
import UIKit
#endif

/// Keep the actual animation window independent of the UI test driver's waits.
@MainActor struct PerfAction {
    private static let poster = OSSignposter(subsystem: "xyz.fanwai.app", category: "PerfAction")
    private let name: StaticString
    private let state: OSSignpostIntervalState

    #if targetEnvironment(simulator)
    private let sample: SimulatorFrameWindow?
    #endif

    init(_ name: StaticString) {
        #if targetEnvironment(simulator)
        sample = SimulatorFrameWindow.enabled ? SimulatorFrameWindow(name: String(describing: name)) : nil
        #endif
        self.name = name
        state = Self.poster.beginInterval(name, id: Self.poster.makeSignpostID())
    }

    func finish() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            Self.poster.endInterval(name, state)
            #if targetEnvironment(simulator)
            sample?.finish()
            #endif
        }
    }
}

#if targetEnvironment(simulator)
/// Simulator Instruments has no Animation Hitches provider. Count missed main-thread refreshes
/// in the same action windows. Never include the probe in an iPhone archive.
@MainActor private final class SimulatorFrameWindow {
    static let enabled = ProcessInfo.processInfo.arguments.contains("--measure-simulator-frames")
    private let name: String
    private let start = CACurrentMediaTime()
    private var previous: CFTimeInterval
    private var displayLink: CADisplayLink?
    private var gaps: [Double] = []
    private var gapAt: [Double] = []
    private var frames = 0
    private var worstFrame = 0.0
    private let period = 1.0 / 60

    init(name: String) {
        self.name = name
        previous = start
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func record(until time: CFTimeInterval) {
        guard time > previous else { return }
        let delta = time - previous
        let missed = max(0, Int((delta / period).rounded()) - 1)
        if missed > 0 { gaps.append(Double(missed) * period * 1000); gapAt.append((previous - start) * 1000) }
        previous = time
        worstFrame = max(worstFrame, delta * 1000)
    }

    @objc private func tick(_ link: CADisplayLink) {
        record(until: link.timestamp)
        frames += 1
    }

    func finish() {
        displayLink?.invalidate()
        displayLink = nil
        let end = CACurrentMediaTime()
        record(until: end)
        let row: [String: Any] = ["action": name, "start": start, "duration": end - start,
                                   "frames": frames, "hitches_ms": gaps, "hitch_at_ms": gapAt, "worst_frame_ms": worstFrame]
        let file = URL.documentsDirectory.appending(path: "sim-frames-" + UUID().uuidString + ".json")
        try? JSONSerialization.data(withJSONObject: row).write(to: file, options: .atomic)
    }
}
#endif
