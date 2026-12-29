// FramePacingQueue.swift
// Decides which decoded frame to show on each display refresh.
//

import Foundation

/// How decoded frames are handed to the screen.
public enum FramePacingMode: String, CaseIterable, Sendable {
    /// Show every frame the moment it is decoded.
    case lowestLag = "Lowest Lag"
    /// Release one frame per display refresh, absorbing uneven arrival.
    case smoothest = "Smoothest"

    /// Resolves a stored setting, falling back to the lowest-lag behavior.
    public init(settingValue: String) {
        self = Self(rawValue: settingValue) ?? .lowestLag
    }
}

/// A small queue drained once per display refresh.
///
/// It never waits to fill up: a spare frame only accumulates after a late frame, and is dropped
/// again once it has gone unused for a full history window. Not thread safe; callers must lock.
public struct FramePacingQueue<Frame> {
    private struct Entry {
        let frame: Frame
        let arrivedAt: TimeInterval
    }

    /// Hard limit on waiting frames; the oldest is dropped beyond it.
    static var maximumDepth: Int { 3 }
    /// How long a spare frame must go unused before it is dropped.
    static var historyDuration: TimeInterval { 0.5 }
    /// With no refresh for this long (hidden window, paused link), frames bypass the queue.
    static var stallThreshold: TimeInterval { 0.1 }

    private let streamFramesPerSecond: Double
    private var entries: [Entry] = []
    private var lastRefreshAt: TimeInterval?
    private var displayIsTooSlow = false
    private var windowStart: TimeInterval?
    private var minimumDepthInWindow = Int.max

    public private(set) var framesDropped = 0
    /// Smoothed time frames spend waiting for a refresh.
    public private(set) var averageWaitMs: Double?

    public init(streamFramesPerSecond: Double = 60) {
        self.streamFramesPerSecond = streamFramesPerSecond
    }

    /// Accepts a decoded frame. Returns a frame when it must be shown right away because the
    /// display is not refreshing or cannot keep up with the stream.
    public mutating func enqueue(_ frame: Frame, at now: TimeInterval) -> Frame? {
        let refreshesAreRunning = lastRefreshAt.map { now - $0 <= Self.stallThreshold } ?? false
        guard refreshesAreRunning, !displayIsTooSlow else {
            framesDropped += entries.count
            entries.removeAll()
            restartWindow()
            averageWaitMs = nil
            return frame
        }
        entries.append(Entry(frame: frame, arrivedAt: now))
        if entries.count > Self.maximumDepth {
            entries.removeFirst()
            framesDropped += 1
        }
        return nil
    }

    /// Called once per display refresh; returns the frame to show, or nil to keep the current one.
    public mutating func refresh(at now: TimeInterval, interval: TimeInterval) -> Frame? {
        if let lastRefreshAt, now - lastRefreshAt > Self.stallThreshold { restartWindow() }
        lastRefreshAt = now
        displayIsTooSlow = interval > 1 / (streamFramesPerSecond * 0.9)

        if displayIsTooSlow {
            let excess = max(0, entries.count - 1)
            entries.removeFirst(excess)
            framesDropped += excess
            restartWindow()
        } else {
            trimUnusedSpare(at: now)
        }

        guard !entries.isEmpty else { return nil }
        let entry = entries.removeFirst()
        let waitMs = max(0, now - entry.arrivedAt) * 1_000
        averageWaitMs = averageWaitMs.map { $0 * 0.95 + waitMs * 0.05 } ?? waitMs
        return entry.frame
    }

    /// Discards waiting frames and measurements.
    public mutating func reset() {
        self = Self(streamFramesPerSecond: streamFramesPerSecond)
    }

    private mutating func trimUnusedSpare(at now: TimeInterval) {
        let start = windowStart ?? now
        windowStart = start
        minimumDepthInWindow = min(minimumDepthInWindow, entries.count)
        guard now - start >= Self.historyDuration else { return }
        if minimumDepthInWindow > 1 {
            entries.removeFirst()
            framesDropped += 1
        }
        restartWindow()
    }

    private mutating func restartWindow() {
        windowStart = nil
        minimumDepthInWindow = Int.max
    }
}
