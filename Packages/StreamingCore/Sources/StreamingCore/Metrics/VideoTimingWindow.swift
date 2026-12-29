// VideoTimingWindow.swift
// Turns WebRTC's running video totals into per-interval averages.
//

import Foundation

/// WebRTC's cumulative inbound-video timing counters at one point in time.
public struct VideoTimingTotals: Sendable, Equatable {
    public var framesDecoded: Double?
    public var decodeSeconds: Double?
    public var bufferDelaySeconds: Double?
    public var bufferEmittedCount: Double?

    public init(
        framesDecoded: Double? = nil,
        decodeSeconds: Double? = nil,
        bufferDelaySeconds: Double? = nil,
        bufferEmittedCount: Double? = nil
    ) {
        self.framesDecoded = framesDecoded
        self.decodeSeconds = decodeSeconds
        self.bufferDelaySeconds = bufferDelaySeconds
        self.bufferEmittedCount = bufferEmittedCount
    }
}

/// Averages decode time and buffer delay over the frames handled since the previous sample, so a
/// brief stall is visible instead of being diluted by the whole session.
public struct VideoTimingWindow: Sendable {
    private var previous: VideoTimingTotals?

    public init() {}

    public mutating func consume(_ totals: VideoTimingTotals) -> (decodeTimeMs: Double?, bufferDelayMs: Double?) {
        defer { previous = totals }
        guard let previous else { return (nil, nil) }
        return (
            Self.averageMs(
                seconds: totals.decodeSeconds, previousSeconds: previous.decodeSeconds,
                count: totals.framesDecoded, previousCount: previous.framesDecoded
            ),
            Self.averageMs(
                seconds: totals.bufferDelaySeconds, previousSeconds: previous.bufferDelaySeconds,
                count: totals.bufferEmittedCount, previousCount: previous.bufferEmittedCount
            )
        )
    }

    /// Returns nil when nothing was handled, or when the counters restarted after a reconnect.
    private static func averageMs(
        seconds: Double?, previousSeconds: Double?,
        count: Double?, previousCount: Double?
    ) -> Double? {
        guard let seconds, let previousSeconds, let count, let previousCount,
              seconds >= previousSeconds, count > previousCount else { return nil }
        return (seconds - previousSeconds) / (count - previousCount) * 1_000
    }
}
