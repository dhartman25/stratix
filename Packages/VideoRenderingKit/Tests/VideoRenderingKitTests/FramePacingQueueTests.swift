// FramePacingQueueTests.swift
// Exercises display-paced frame release.
//

import Foundation
import Testing
@testable import VideoRenderingKit

@Suite
struct FramePacingQueueTests {
    private let interval = 1.0 / 60.0

    /// Replays arrivals against a steady 60 Hz display and returns the frame shown at each refresh.
    private func shownFrames(
        arrivals: [TimeInterval], refreshes: Int, queue: inout FramePacingQueue<Int>
    ) -> [Int?] {
        var next = 0
        return (0..<refreshes).map { index in
            let now = Double(index) * interval
            while next < arrivals.count, arrivals[next] <= now {
                #expect(queue.enqueue(next, at: arrivals[next]) == nil)
                next += 1
            }
            return queue.refresh(at: now, interval: interval)
        }
    }

    @Test
    func unevenArrivalIsReleasedOnePerRefreshAfterTheFirstLateFrame() {
        // Every third frame is 12 ms late, so it misses the refresh it was meant for.
        let arrivals = (0..<300).map { (Double($0) + 0.5) * interval + ($0 % 3 == 2 ? 0.012 : 0) }
        var queue = FramePacingQueue<Int>()
        let shown = shownFrames(arrivals: arrivals, refreshes: 300, queue: &queue)

        // One repeat while the spare builds, then every refresh gets the next frame in order.
        #expect(shown.dropFirst().filter { $0 == nil }.count == 1)
        #expect(shown.compactMap { $0 } == Array(0..<298))
        #expect(queue.framesDropped == 0)
    }

    @Test
    func steadyArrivalWaitsLessThanOneRefresh() throws {
        let arrivals = (0..<300).map { (Double($0) + 0.5) * interval }
        var queue = FramePacingQueue<Int>()
        _ = shownFrames(arrivals: arrivals, refreshes: 300, queue: &queue)
        #expect(try #require(queue.averageWaitMs) < 17)
        #expect(queue.framesDropped == 0)
    }

    @Test
    func unusedSpareFramesAreDroppedToRecoverLag() throws {
        // A 60 ms stall delivers a burst; afterwards arrival is steady again.
        let arrivals = (0..<300).map { index -> TimeInterval in
            let onTime = (Double(index) + 0.5) * interval
            return (60..<64).contains(index) ? 63.5 * interval : onTime
        }
        var queue = FramePacingQueue<Int>()
        _ = shownFrames(arrivals: arrivals, refreshes: 300, queue: &queue)
        #expect(queue.framesDropped > 0)
        #expect(try #require(queue.averageWaitMs) < 17)
    }

    @Test
    func framesBypassTheQueueWhenTheDisplayIsNotRefreshing() {
        var queue = FramePacingQueue<Int>()
        #expect(queue.enqueue(1, at: 0) == 1)
        _ = queue.refresh(at: 0.01, interval: interval)
        #expect(queue.enqueue(2, at: 0.02) == nil)
        // The window was hidden: the stale frame goes, the new one shows at once.
        #expect(queue.enqueue(3, at: 0.5) == 3)
        #expect(queue.framesDropped == 1)
    }

    @Test
    func framesBypassTheQueueWhenTheDisplayIsSlowerThanTheStream() {
        var queue = FramePacingQueue<Int>()
        _ = queue.refresh(at: 0, interval: 1.0 / 50.0)
        #expect(queue.enqueue(1, at: 0.005) == 1)
        _ = queue.refresh(at: 0.02, interval: interval)
        #expect(queue.enqueue(2, at: 0.025) == nil)
    }

    @Test
    func unknownSettingFallsBackToLowestLag() {
        #expect(FramePacingMode(settingValue: "Smoothest") == .smoothest)
        #expect(FramePacingMode(settingValue: "nonsense") == .lowestLag)
    }
}
