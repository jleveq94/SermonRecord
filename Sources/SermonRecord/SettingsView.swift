import AppKit
import CaptureBridge
import SermonCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            VideoSettings().tabItem { Label("Video", systemImage: "video") }
            FileSettings().tabItem { Label("Files", systemImage: "folder") }
            RemoteSettings().tabItem { Label("Companion", systemImage: "square.grid.3x3") }
        }
        .frame(width: 560)
    }
}

private struct VideoSettings: View {
    @Environment(AppModel.self) private var model
    @State private var deckLinks: [String] = []
    @State private var ndiSources: [String] = []
    @State private var modes: [DeckLinkMode] = []
    @State private var hasDeckLinkDriver = true
    @State private var hasNDI = true
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Video source", selection: $model.settings.source) {
                    Text("None").tag(SourceChoice.none)
                    if !deckLinks.isEmpty { Section("Blackmagic") { ForEach(deckLinks, id: \.self) { Text($0).tag(SourceChoice.deckLink(name: $0)) } } }
                    if !ndiSources.isEmpty { Section("NDI") { ForEach(ndiSources, id: \.self) { Text($0).tag(SourceChoice.ndi(name: $0)) } } }
                    Section { Text(SourceChoice.testPattern.label).tag(SourceChoice.testPattern) }
                    if isMissing { Text("\(model.settings.source.label) (not found)").tag(model.settings.source) }
                }
                if case .deckLink = model.settings.source {
                    Picker("Video format", selection: $model.settings.deckLinkMode) {
                        Text("Automatic").tag(UInt32(0))
                        ForEach(modes, id: \.identifier) { Text($0.name).tag($0.identifier) }
                    }
                }
                if !hasDeckLinkDriver { Link("To use Blackmagic devices, install Desktop Video", destination: URL(string: "https://www.blackmagicdesign.com/support/family/capture-and-playback")!) }
                if !hasNDI { Link("To use NDI, install NDI Tools", destination: URL(string: "https://ndi.video/tools/")!) }
            } footer: { Text("NDI sources can take a few seconds to appear.").font(.caption).foregroundStyle(.secondary) }
            Section {
                Picker("Size", selection: $model.settings.resolution) { ForEach(ResolutionLimit.allCases) { Text($0.label).tag($0) } }
                Picker("Quality", selection: $model.settings.quality) { ForEach(QualityPreset.allCases) { Text($0.label).tag($0) } }
                LabeledContent("File size", value: "About \(model.estimatedBytesPerHour.formatted(.byteCount(style: .file))) per hour")
            } footer: { if model.isRecording { Text("Changes to size and quality apply to the next recording.").font(.caption) } }
            Section {
                Toggle("Open SermonRecord when this Mac starts", isOn: Binding(get: { opensAtLogin }, set: { isOn in
                    do { if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { model.errorMessage = error.localizedDescription }
                    opensAtLogin = SMAppService.mainApp.status == .enabled
                }))
            } footer: { Text("Scheduled recordings only run while the app is open and the Mac is on.").font(.caption).foregroundStyle(.secondary) }
            Text("NDI® is a registered trademark of Vizrt NDI AB. [ndi.video](https://ndi.video)").font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .disabled(model.isFinishing)
        .task(id: model.settings.source) {
            if case .deckLink(let name) = model.settings.source { modes = DeckLinkSource.modes(forDevice: name) }
            while !Task.isCancelled {
                hasDeckLinkDriver = DeckLinkSource.isDriverInstalled
                hasNDI = NDISource.isRuntimeInstalled
                deckLinks = DeckLinkSource.deviceNames()
                ndiSources = NDISource.sourceNames()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var isMissing: Bool {
        switch model.settings.source {
        case .deckLink(let name): return !deckLinks.contains(name)
        case .ndi(let name): return !ndiSources.contains(name)
        default: return false
        }
    }
}

private struct FileSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Form {
            Section("Recordings") {
                LabeledContent("Save to") {
                    Text(model.settings.folderPath).lineLimit(1).truncationMode(.middle)
                    Button("Choose…") { if let path = chooseFolder() { model.settings.folderPath = path } }
                }
                if let hours = model.hoursFree { LabeledContent("Room for", value: "About \(Int(hours)) hours") }
            }
            Section {
                LabeledContent("Copy to") {
                    Text(model.settings.backupPath ?? "Off").lineLimit(1).truncationMode(.middle)
                    if model.settings.backupPath != nil { Button("Turn Off") { model.settings.backupPath = nil } }
                    Button("Choose…") {
                        guard let path = chooseFolder() else { return }
                        if path == model.settings.folderPath { model.errorMessage = "Choose a different folder from the recordings folder." } else { model.settings.backupPath = path }
                    }
                }
            } header: { Text("Backup") } footer: {
                Text("Choose an external drive, a shared folder, or a Dropbox or Google Drive folder. Copies are made after each recording.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("Offer to remove recordings after", selection: $model.settings.cleanupWeeks) {
                    Text("Never").tag(0)
                    ForEach([4, 8, 12, 26, 52], id: \.self) { Text("\($0) weeks").tag($0) }
                }
            } header: { Text("Old recordings") } footer: {
                Text("Nothing is removed without asking. Backup copies are never removed.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

private struct RemoteSettings: View {
    @Environment(AppModel.self) private var model
    @State private var port = ""
    @State private var passcode = ""
    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Allow control from Bitfocus Companion", isOn: $model.settings.remoteEnabled)
                LabeledContent("Status", value: model.remoteStatus)
                LabeledContent("This Mac's address", value: addresses)
            }
            Section {
                TextField("Port", text: $port)
                TextField("Passcode", text: $passcode, prompt: Text("Optional"))
                Button("Apply") {
                    guard let number = UInt16(port), number >= 1024 else { model.errorMessage = "Choose a port from 1024 to 65535."; return }
                    model.settings.remotePort = number
                    model.settings.remotePasscode = passcode
                }
                .disabled(port == String(model.settings.remotePort) && passcode == model.settings.remotePasscode)
            } footer: {
                Text("Without a passcode, anyone on this network can start and stop recordings. The passcode is sent unencrypted, so use one you don't use elsewhere.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { port = String(model.settings.remotePort); passcode = model.settings.remotePasscode }
    }

    private var addresses: String {
        let list = Host.current().addresses.filter { $0.contains(".") && !$0.hasPrefix("127.") && !$0.hasPrefix("169.254.") }
        return list.isEmpty ? "Not connected to a network" : list.joined(separator: ", ")
    }
}
