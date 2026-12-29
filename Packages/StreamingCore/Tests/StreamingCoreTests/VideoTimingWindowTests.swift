// VideoTimingWindowTests.swift
// Exercises per-interval video timing averages.
//

import Testing
@testable import StreamingCore

@Suite
struct VideoTimingWindowTests {
    @Test
    func averagesOnlyFramesSinceThePreviousSample() throws {
        var window = VideoTimingWindow()
        let first = window.consume(.init(framesDecoded: 100, decodeSeconds: 1, bufferDelaySeconds: 2, bufferEmittedCount: 100))
        #expect(first.decodeTimeMs == nil)
        #expect(first.bufferDelayMs == nil)

        let second = window.consume(.init(framesDecoded: 150, decodeSeconds: 1.25, bufferDelaySeconds: 4, bufferEmittedCount: 150))
        #expect(abs(try #require(second.decodeTimeMs) - 5) < 0.001)
        #expect(abs(try #require(second.bufferDelayMs) - 40) < 0.001)
    }

    @Test
    func reportsNothingWhenVideoStallsOrCountersRestart() {
        var window = VideoTimingWindow()
        let totals = VideoTimingTotals(framesDecoded: 100, decodeSeconds: 1, bufferDelaySeconds: 2, bufferEmittedCount: 100)
        _ = window.consume(totals)
        let stalled = window.consume(totals)
        #expect(stalled.decodeTimeMs == nil)
        #expect(stalled.bufferDelayMs == nil)
        let restarted = window.consume(.init(framesDecoded: 5, decodeSeconds: 0.1, bufferDelaySeconds: 0.1, bufferEmittedCount: 5))
        #expect(restarted.decodeTimeMs == nil)
        #expect(restarted.bufferDelayMs == nil)
    }
}
