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
                Toggle("Show Controls During Gameplay", isOn: $presentation.controlsRequested)
                    .keyboardShortcut("t", modifiers: [.command, .option])
            }
            CommandGroup(replacing: .help) {
                Button("Connection Help") { presentation.showConnectionHelp = true }
                Button("Audio Status and Help…") { audio.showHelp = true }
            }
        }
    }
}
