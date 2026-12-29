// MacStreamWindowView.swift
// Hosts the shared StreamView in its own window. StreamView's `dismiss` closes this window,
// and closing the window tears the stream down through StreamView.onDisappear.
//

import AppKit
import SwiftUI
import StratixCore
import VideoRenderingKit
import XCloudAPI

struct MacStreamWindowView: View {
    let consoleID: String?

    @Environment(ConsoleController.self) private var consoleController
    @Environment(StreamController.self) private var streamController

    private var console: RemoteConsole? {
        guard let consoleID else { return nil }
        return consoleController.consoles.first { $0.serverId == consoleID }
    }

    var body: some View {
        Group {
            if let console {
                StreamControllerInputHost(onOverlayToggle: {
                    streamController.requestOverlayToggle()
                }) {
                    StreamView(context: .home(console: console))
                }
                .navigationTitle(console.deviceName)
            } else {
                ContentUnavailableView(
                    "Console Unavailable",
                    systemImage: "xbox.logo",
                    description: Text("Close this window and pick a console from the main window.")
                )
            }
        }
        .frame(minWidth: 640, minHeight: 360)
        .background(Color.black)
        .background(StreamWindowBehavior(onEscape: {
            streamController.requestOverlayToggle()
        }))
    }
}

/// Hooks the hosting NSWindow: enters native full screen on first appearance and maps Esc
/// (pressed while this stream window is key) to the stream overlay toggle. A local event
/// monitor is used because SwiftUI's onExitCommand needs keyboard focus inside the view tree,
/// which the video surface never takes.
private struct StreamWindowBehavior: NSViewRepresentable {
    let onEscape: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onEscape: onEscape)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            context.coordinator.attach(to: window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onEscape = onEscape
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        var onEscape: @MainActor () -> Void
        private weak var window: NSWindow?
        private var keyMonitor: Any?

        init(onEscape: @escaping @MainActor () -> Void) {
            self.onEscape = onEscape
        }

        func attach(to window: NSWindow) {
            guard self.window == nil else { return }
            self.window = window
            if !window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let isEscape = event.keyCode == 53
                let eventWindowNumber = event.windowNumber
                guard isEscape else { return event }
                let handled = MainActor.assumeIsolated { () -> Bool in
                    guard let self, eventWindowNumber == self.window?.windowNumber else { return false }
                    self.onEscape()
                    return true
                }
                return handled ? nil : event
            }
        }

        func detach() {
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
            }
            keyMonitor = nil
        }
    }
}

/// Menu commands for the active stream window.
struct StreamCommands: Commands {
    let streamController: StreamController
    let settingsStore: SettingsStore

    var body: some Commands {
        CommandMenu("Stream") {
            Button("Toggle Stream Overlay") {
                streamController.requestOverlayToggle()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Divider()

            Picker("Frame Pacing", selection: streamBinding(\.framePacing)) {
                ForEach(FramePacingMode.allCases, id: \.rawValue) { mode in
                    Text(mode.rawValue).tag(mode.rawValue)
                }
            }
            .pickerStyle(.inline)

            Toggle("Show Stream Stats", isOn: streamBinding(\.showStreamStats))
                .keyboardShortcut("i", modifiers: [.command, .shift])

            Divider()

            Picker("Controller Vibration", selection: vibrationLevelBinding) {
                ForEach(VibrationLevel.allCases) { level in
                    Text(level.title).tag(level)
                }
            }
            .pickerStyle(.inline)
        }
    }

    /// Reads and writes one stream setting; pacing and stats changes apply to a running stream.
    private func streamBinding<Value>(_ keyPath: WritableKeyPath<SettingsStore.StreamSettings, Value>) -> Binding<Value> {
        Binding(
            get: { settingsStore.stream[keyPath: keyPath] },
            set: { newValue in
                var stream = settingsStore.stream
                stream[keyPath: keyPath] = newValue
                settingsStore.stream = stream
            }
        )
    }

    /// Reads and writes the shared controller settings; rumble picks the change up immediately.
    private var vibrationLevelBinding: Binding<VibrationLevel> {
        Binding(
            get: {
                let controller = settingsStore.controller
                return VibrationLevel(enabled: controller.vibrationEnabled, intensity: controller.vibrationIntensity)
            },
            set: { level in
                var controller = settingsStore.controller
                controller.vibrationEnabled = level != .off
                if let intensity = level.intensity {
                    controller.vibrationIntensity = intensity
                }
                settingsStore.controller = controller
            }
        )
    }
}

/// Preset rumble strengths offered in the Stream menu (maps to the same 0–1 intensity the
/// Apple TV settings slider writes).
enum VibrationLevel: String, CaseIterable, Identifiable {
    case off, light, medium, strong, full

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Vibration Off"
        case .light: "Light Vibration"
        case .medium: "Medium Vibration"
        case .strong: "Strong Vibration"
        case .full: "Full Vibration"
        }
    }

    var intensity: Double? {
        switch self {
        case .off: nil
        case .light: 0.35
        case .medium: 0.6
        case .strong: 0.8
        case .full: 1.0
        }
    }

    init(enabled: Bool, intensity: Double) {
        guard enabled else {
            self = .off
            return
        }
        let onLevels = Self.allCases.filter { $0 != .off }
        self = onLevels.min { abs(($0.intensity ?? 0) - intensity) < abs(($1.intensity ?? 0) - intensity) } ?? .full
    }
}
