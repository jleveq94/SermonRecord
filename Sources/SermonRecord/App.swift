import AppKit
import SwiftUI

@main
struct SermonRecordApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("SermonRecord", id: "main") {
            ContentView().environment(AppModel.shared).frame(minWidth: 860, minHeight: 620)
        }
        .defaultSize(width: 1040, height: 760)
        .commands {
            CommandGroup(replacing: .help) {
                Button("Save Troubleshooting Log…") { AppModel.shared.saveLog() }
                Link("SermonRecord Help", destination: URL(string: "https://github.com/jleveq94/SermonRecord#readme")!)
            }
        }
        Settings { SettingsView().environment(AppModel.shared) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { AppModel.shared.launch() }

    // The schedule must keep running when someone closes the window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppModel.shared
        if model.isRecording, !model.isFinishing {
            let alert = NSAlert()
            alert.messageText = "A recording is in progress"
            alert.informativeText = "Quitting stops the recording and saves it."
            alert.addButton(withTitle: "Keep Recording")
            alert.addButton(withTitle: "Stop and Quit")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        } else if model.jobs.values.contains(where: { $0.progress >= 0 }) {
            let alert = NSAlert()
            alert.messageText = "A video is still being saved"
            alert.addButton(withTitle: "Wait")
            alert.addButton(withTitle: "Quit Anyway")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        Task {
            await model.finishBeforeQuitting()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = ProcessInfo.processInfo.environment["SERMONRECORD_TAB"] ?? "record"

    var body: some View {
        @Bindable var model = model
        TabView(selection: $tab) {
            RecordView().tabItem { Text("Record") }.tag("record")
            LibraryView().tabItem { Text("Recordings") }.tag("library")
            ScheduleView().tabItem { Text("Schedule") }.tag("schedule")
        }
        .padding()
        .alert("SermonRecord", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(model.errorMessage ?? "") }
    }
}

func clockText(_ seconds: Double) -> String {
    let s = max(0, Int(seconds))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
