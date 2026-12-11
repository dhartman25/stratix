// HapticsIntensityMappingTests.swift
// Exercises the rumble intensity curve applied before CoreHaptics playback.
//

import Testing
@testable import InputBridge

struct HapticsIntensityMappingTests {
    @Test
    func fullRumbleAtFullStrength_staysFull() {
        #expect(HapticsIntensityMapping.outputIntensity(raw: 1, strength: 1) == 1)
    }

    @Test
    func midRumble_isSofterThanLinear() {
        let mid = HapticsIntensityMapping.outputIntensity(raw: 0.5, strength: 1)
        #expect(mid > 0.25 && mid < 0.4)
    }

    @Test
    func intensityIsMonotonicInRawLevel() {
        var previous: Float = 0
        for step in 0...20 {
            let value = HapticsIntensityMapping.outputIntensity(raw: Float(step) / 20, strength: 0.7)
            #expect(value >= previous)
            previous = value
        }
    }

    @Test
    func strengthScalesOutput() {
        let full = HapticsIntensityMapping.outputIntensity(raw: 0.8, strength: 1)
        let half = HapticsIntensityMapping.outputIntensity(raw: 0.8, strength: 0.5)
        #expect(abs(half - full * 0.5) < 0.0001)
    }

    @Test
    func zeroOrNegligibleInput_isOff() {
        #expect(HapticsIntensityMapping.outputIntensity(raw: 0, strength: 1) == 0)
        #expect(HapticsIntensityMapping.outputIntensity(raw: 0.05, strength: 1) == 0)
        #expect(HapticsIntensityMapping.outputIntensity(raw: 1, strength: 0) == 0)
    }

    @Test
    func outOfRangeInputsAreClamped() {
        #expect(HapticsIntensityMapping.outputIntensity(raw: 3, strength: 2) == 1)
        #expect(HapticsIntensityMapping.outputIntensity(raw: -1, strength: 1) == 0)
    }
}
