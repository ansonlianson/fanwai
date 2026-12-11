import Foundation
import os
#if targetEnvironment(simulator)
import UIKit
import ObjectiveC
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

    /// `after`: how long past the call the window stays open (an animation with no completion to hang it on).
    func finish(after delay: Double = 0.3) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            Self.poster.endInterval(name, state)
            #if targetEnvironment(simulator)
            sample?.finish()
            #endif
        }
    }

    /// Simulator probe: counts how often a view's body ran inside each action window. Compiles to nothing on a phone.
    @inline(__always) static func body(_ name: StaticString) {
        #if targetEnvironment(simulator)
        if SimulatorFrameWindow.enabled { SimulatorFrameWindow.bodies[String(describing: name), default: 0] += 1 }
        #endif
    }
}

#if targetEnvironment(simulator)
/// Simulator Instruments has no Animation Hitches provider. Count missed main-thread refreshes
/// in the same action windows, and time every stretch the main run loop stayed busy (0.5.70): a stretch
/// longer than one 120 Hz refresh (8.3 ms) is a dropped frame on the phone even when the 60 Hz simulator
/// display still made its deadline. Never include the probe in an iPhone archive.
@MainActor private final class SimulatorFrameWindow {
    static let enabled = ProcessInfo.processInfo.arguments.contains("--measure-simulator-frames")
    static var bodies: [String: Int] = [:]
    /// Each time SwiftUI rasterises a surface itself (RenderBox: blend modes, masks, blurs, Canvas, shapes) instead of
    /// handing Core Animation plain image layers, keyed by the surface's size in points. A surface drawn again on every
    /// frame of a motion is drawn on the main thread, inside the commit — the cost the phone shows as dropped frames.
    nonisolated(unsafe) static var surfaces: [String: Int] = [:]
    private static let watchSurfaces: Void = {
        guard let type = NSClassFromString("RBLayer"), let method = class_getInstanceMethod(type, NSSelectorFromString("display")) else { return }
        typealias Display = @convention(c) (AnyObject, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Display.self)
        let counted: @convention(block) (AnyObject) -> Void = { layer in
            if let layer = layer as? CALayer {
                // Size, and where it is on the screen when it is drawn (the first time it is seen there).
                let size = layer.bounds.size, at = layer.convert(CGPoint.zero, to: nil)
                surfaces["\(Int(size.width.rounded()))x\(Int(size.height.rounded()))@\(Int(at.x.rounded())),\(Int((at.y / 20).rounded()) * 20)", default: 0] += 1
            }
            original(layer, NSSelectorFromString("display"))
        }
        method_setImplementation(method, imp_implementationWithBlock(counted))
    }()
    private let name: String
    private let start = CACurrentMediaTime()
    private var previous: CFTimeInterval
    private var displayLink: CADisplayLink?
    private var gaps: [Double] = []
    private var gapAt: [Double] = []
    private var frames = 0
    private var worstFrame = 0.0
    private let period = 1.0 / 60
    private var wake: CFTimeInterval?
    private var busy: [[Double]] = []
    private var observers: [CFRunLoopObserver] = []
    private let bodiesAtStart: [String: Int]
    private let surfacesAtStart: [String: Int]

    init(name: String) {
        _ = Self.watchSurfaces
        surfacesAtStart = Self.surfaces
        self.name = name
        previous = start
        // The action starts inside the run-loop turn that handles the tap: count that turn from here.
        wake = start
        bodiesAtStart = Self.bodies
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
        // The closing observer runs after Core Animation's own commit observer, so a turn includes the commit.
        let woke = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.wake = CACurrentMediaTime() }
        }
        let slept = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, true, CFIndex.max) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.closeTurn(at: CACurrentMediaTime()) }
        }
        for observer in [woke, slept] {
            guard let observer else { continue }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            observers.append(observer)
        }
    }

    private func closeTurn(at time: CFTimeInterval) {
        guard let began = wake else { return }
        wake = nil
        let length = (time - began) * 1000
        if length >= 2 { busy.append([(began - start) * 1000, length]) }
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
        closeTurn(at: end)
        for observer in observers { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observers = []
        var ran: [String: Int] = [:]
        for (key, count) in Self.bodies where count != bodiesAtStart[key, default: 0] { ran[key] = count - bodiesAtStart[key, default: 0] }
        var drawn: [String: Int] = [:]
        for (key, count) in Self.surfaces where count != surfacesAtStart[key, default: 0] { drawn[key] = count - surfacesAtStart[key, default: 0] }
        let row: [String: Any] = ["action": name, "start": start, "duration": end - start,
                                   "frames": frames, "hitches_ms": gaps, "hitch_at_ms": gapAt, "worst_frame_ms": worstFrame,
                                   "busy_ms": busy, "bodies": ran, "surfaces": drawn]
        let file = URL.documentsDirectory.appending(path: "sim-frames-" + UUID().uuidString + ".json")
        try? JSONSerialization.data(withJSONObject: row).write(to: file, options: .atomic)
    }
}
#endif
