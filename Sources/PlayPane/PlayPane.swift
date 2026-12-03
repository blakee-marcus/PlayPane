import SwiftUI

@main
struct PlayPaneApp: App {
    @StateObject private var capture = CaptureCoordinator()
    @StateObject private var audio = GameAudioCoordinator()
    @StateObject private var presentation = CaptureStagePresentation()
    @StateObject private var settings = UnifiedSettingsController()

    var body: some Scene {
        Window("PlayPane", id: "main") {
            CaptureStageView(
                coordinator: capture,
                audio: audio,
                presentation: presentation,
                settings: settings
            )
                .frame(minWidth: 480, minHeight: 320)
        }
        .defaultSize(width: 960, height: 600)
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { settings.open(capture: capture, audio: audio) }
                    .keyboardShortcut(",", modifiers: .command)
            }
            // macOS supplies Enter/Exit Full Screen and Control-Command-F for
            // this standard resizable window. Do not add a duplicate command.
            CommandGroup(replacing: .toolbar) {
                Button("Show Gameplay Controls") {
                    presentation.revealQuickControls(focusFirstControl: true)
                }
                    .keyboardShortcut("t", modifiers: [.command, .option])
            }
            CommandMenu("Audio") {
                Button(audio.model.isMuted ? "Unmute Game Audio" : "Mute Game Audio") {
                    audio.setMuted(!audio.model.isMuted)
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                Divider()
                Button("Increase Game Volume") { audio.setVolume(audio.model.volume + 0.05) }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .shift])
                Button("Decrease Game Volume") { audio.setVolume(audio.model.volume - 0.05) }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .help) {
                Button("Connection Help") { presentation.showConnectionHelp = true }
                Button("Audio Status and Help…") { audio.showHelp = true }
            }
        }
    }
}
