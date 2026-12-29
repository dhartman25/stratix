// FramePacingRenderer.swift
// Sits between the WebRTC video track and the active renderer to pace frames to the display.
//

#if WEBRTC_AVAILABLE && (canImport(UIKit) || canImport(AppKit))
import Foundation
import os
import QuartzCore
import VideoRenderingKit
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Forwards decoded frames to one target renderer.
///
/// In lowest-lag mode frames pass straight through on WebRTC's thread. In smoothest mode they wait
/// in a `FramePacingQueue` and one is released per display refresh.
final class FramePacingRenderer: NSObject, RTCVideoRenderer, Sendable {
    struct Telemetry: Equatable, Sendable {
        let averageWaitMs: Double?
        let framesDropped: Int
    }

    private struct State {
        var mode: FramePacingMode = .lowestLag
        var target: (any RTCVideoRenderer)?
        var queue = FramePacingQueue<RTCVideoFrame>()
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    /// Keeps the bypass path (WebRTC's thread) and paced path from entering the target together.
    private let deliveryLock = NSLock()
    /// Paced frames leave the main thread at once; targets may do slow setup work on first use.
    private let deliveryQueue = DispatchQueue(label: "com.stratix.frame-pacing", qos: .userInteractive)
    @MainActor private var displayLink: CADisplayLink?

    /// Nil in lowest-lag mode, where nothing is queued.
    var telemetry: Telemetry? {
        state.withLockUnchecked { state in
            guard state.mode == .smoothest else { return nil }
            return Telemetry(averageWaitMs: state.queue.averageWaitMs, framesDropped: state.queue.framesDropped)
        }
    }

    func setTarget(_ target: (any RTCVideoRenderer)?) {
        state.withLockUnchecked { $0.target = target }
    }

    /// Applies the pacing mode, following refreshes of the display that shows `view`.
    @MainActor
    func setMode(_ mode: FramePacingMode, view: PlatformView) {
        let changed = state.withLockUnchecked { state in
            guard state.mode != mode else { return false }
            state.mode = mode
            state.queue.reset()
            return true
        }
        if mode == .lowestLag {
            stopDisplayLink()
        } else if changed || displayLink == nil {
            startDisplayLink(view: view)
        }
    }

    /// Stops pacing and releases held frames and the target.
    @MainActor
    func stop() {
        stopDisplayLink()
        state.withLockUnchecked { $0 = State() }
    }

    // MARK: - RTCVideoRenderer

    func setSize(_ size: CGSize) {
        state.withLockUnchecked { $0.target }?.setSize(size)
    }

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        let now = CACurrentMediaTime()
        deliver { state in
            state.mode == .lowestLag ? frame : state.queue.enqueue(frame, at: now)
        }
    }

    // MARK: - Display refresh

    fileprivate func displayDidRefresh(interval: TimeInterval) {
        let now = CACurrentMediaTime()
        deliveryQueue.async { [weak self] in
            self?.deliver { state in
                guard state.mode == .smoothest else { return nil }
                return state.queue.refresh(at: now, interval: interval)
            }
        }
    }

    private func deliver(_ nextFrame: (inout State) -> RTCVideoFrame?) {
        deliveryLock.lock()
        defer { deliveryLock.unlock() }
        let (frame, target) = state.withLockUnchecked { state in (nextFrame(&state), state.target) }
        guard let frame else { return }
        target?.renderFrame(frame)
    }

    @MainActor
    private func startDisplayLink(view: PlatformView) {
        stopDisplayLink()
        let proxy = DisplayLinkProxy(owner: self)
        #if canImport(UIKit)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.refresh(_:)))
        #else
        // A view's link follows its window between displays and pauses while it is hidden.
        let link = view.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.refresh(_:)))
        #endif
        // Xbox streams at up to 60 fps, so a 120 Hz panel would only add empty refreshes.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @MainActor
    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }
}

/// Breaks the retain cycle between a display link and its owner.
@MainActor
private final class DisplayLinkProxy: NSObject {
    private weak var owner: FramePacingRenderer?

    init(owner: FramePacingRenderer) {
        self.owner = owner
    }

    @objc func refresh(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.displayDidRefresh(interval: link.targetTimestamp - link.timestamp)
    }
}
#endif
