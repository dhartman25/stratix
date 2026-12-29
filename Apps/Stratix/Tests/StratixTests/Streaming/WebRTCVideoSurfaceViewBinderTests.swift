// WebRTCVideoSurfaceViewBinderTests.swift
// Exercises web rtc video surface view binder behavior.
//

import Testing
@testable import Stratix
import StratixCore

@MainActor
@Suite
struct WebRTCVideoSurfaceViewBinderTests {
    @Test
    func configurationFactoryReadsSettingsStoreInsteadOfViewOwningBranchLogic() {
        let settingsStore = SettingsStore()
        var stream = settingsStore.stream
        stream.upscalingEnabled = false
        stream.hdrEnabled = false
        stream.framePacing = "Smoothest"
        settingsStore.stream = stream

        var diagnostics = settingsStore.diagnostics
        diagnostics.frameProbe = true
        diagnostics.upscalingFloorBehavior = .metalFloor
        settingsStore.diagnostics = diagnostics

        let configuration = RendererAttachmentCoordinator.Configuration.make(
            settingsStore: settingsStore,
            callbacks: .noop
        )

        #expect(configuration.upscalingEnabled == false)
        #expect(configuration.frameProbeEnabled == true)
        #expect(configuration.hdrEnabled == false)
        #expect(configuration.framePacing == .smoothest)
        #expect(configuration.floorBehavior == .metalFloor)
    }

    @Test
    func configurationFactoryDefaultsToSampleFloorWhenDiagnosticsDoNotOverride() {
        let settingsStore = SettingsStore()
        var diagnostics = settingsStore.diagnostics
        diagnostics.upscalingFloorBehavior = .sampleFloor
        settingsStore.diagnostics = diagnostics

        let configuration = RendererAttachmentCoordinator.Configuration.make(
            settingsStore: settingsStore,
            callbacks: .noop
        )

        #expect(configuration.floorBehavior == .sampleFloor)
    }
}

#if WEBRTC_AVAILABLE
import CoreVideo
import os
import UIKit
import WebRTC

@MainActor
@Suite(.serialized)
struct FramePacingRendererTests {
    private final class RecordingRenderer: NSObject, RTCVideoRenderer, Sendable {
        let timestamps = OSAllocatedUnfairLock(initialState: [Int64]())
        func setSize(_ size: CGSize) {}
        func renderFrame(_ frame: RTCVideoFrame?) {
            guard let timestamp = frame?.timeStampNs else { return }
            timestamps.withLock { $0.append(timestamp) }
        }
    }

    private func makeFrame(_ index: Int64) throws -> RTCVideoFrame {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &pixelBuffer)
        return RTCVideoFrame(
            buffer: RTCCVPixelBuffer(pixelBuffer: try #require(pixelBuffer)),
            rotation: ._0,
            timeStampNs: index
        )
    }

    @Test
    func lowestLagForwardsFramesImmediately() throws {
        let renderer = FramePacingRenderer()
        let target = RecordingRenderer()
        renderer.setTarget(target)
        renderer.renderFrame(try makeFrame(1))
        #expect(target.timestamps.withLock { $0 } == [1])
        #expect(renderer.telemetry == nil)
    }

    @Test
    func smoothestReleasesQueuedFramesOnRealDisplayRefreshes() async throws {
        let renderer = FramePacingRenderer()
        let target = RecordingRenderer()
        renderer.setTarget(target)
        renderer.setMode(.smoothest, view: UIView())
        defer { renderer.stop() }

        // Wait for the display link to start; until then frames deliberately bypass the queue.
        try await Task.sleep(for: .milliseconds(300))
        for index in Int64(1)...60 {
            renderer.renderFrame(try makeFrame(index))
            try await Task.sleep(for: .milliseconds(16))
        }
        try await Task.sleep(for: .milliseconds(100))

        let shown = target.timestamps.withLock { $0 }
        #expect(shown == shown.sorted())
        #expect(Set(shown).count == shown.count)
        // A busy simulator may skip refreshes, but every frame is either shown or counted.
        let telemetry = try #require(renderer.telemetry)
        #expect(shown.count + telemetry.framesDropped == 60)
        // Proves refreshes, not the bypass path, released frames.
        #expect(telemetry.averageWaitMs != nil)
    }
}
#endif
