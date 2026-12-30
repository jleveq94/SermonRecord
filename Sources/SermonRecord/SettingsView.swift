import AppKit
import CaptureBridge
import SermonCore
import SermonMedia
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    /// The tests can open the window at the Updates page.
    @State private var tab = ProcessInfo.processInfo.environment["SERMONRECORD_TAB"] == "settings-updates" ? "updates" : "video"

    var body: some View {
        TabView(selection: $tab) {
            VideoSettings().tabItem { Label("Video", systemImage: "video") }.tag("video")
            SoundSettings().tabItem { Label("Sound", systemImage: "speaker.wave.2") }.tag("sound")
            FileSettings().tabItem { Label("Files", systemImage: "folder") }.tag("files")
            IntegrationsSettings().tabItem { Label("Integrations", systemImage: "link") }.tag("integrations")
            RemoteSettings().tabItem { Label("Companion", systemImage: "square.grid.3x3") }.tag("companion")
            UpdateSettings().tabItem { Label("Updates", systemImage: "arrow.down.circle") }.tag("updates")
            SupportSettings().tabItem { Label("Support", systemImage: "lifepreserver") }.tag("support")
        }
        .frame(width: 600)
        .branded()
    }
}

private struct VideoSettings: View {
    @Environment(AppModel.self) private var model
    @State private var deckLinks: [String] = []
    @State private var ndiSources: [String] = []
    @State private var modes: [String: [DeckLinkMode]] = [:]
    @State private var hasDeckLinkDriver = true
    @State private var hasNDI = true
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var model = model
        Form {
            ForEach(Array(model.settings.sources.enumerated()), id: \.element.id) { index, config in
                sourceSection(binding(config), index: index)
            }
            Section {
                if model.settings.sources.count < AppSettings.maxSources {
                    Button("Add Another Source") {
                        model.settings.sources.append(SourceConfig(name: model.settings.sources.count == 1 ? "Slides" : ""))
                    }
                }
                if !hasDeckLinkDriver { Link("To use Blackmagic devices, install Desktop Video", destination: URL(string: "https://www.blackmagicdesign.com/support/family/capture-and-playback")!).brandLink() }
                if !hasNDI { Link("To use NDI, install NDI Tools", destination: URL(string: "https://ndi.video/tools/")!).brandLink() }
            } footer: {
                Text("With two or more sources, the Record screen can show a picture in picture. NDI sources can take a few seconds to appear.").font(.caption).foregroundStyle(Brand.softInk)
            }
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
            } footer: { Text("Scheduled recordings only run while the app is open and the Mac is on.").font(.caption).foregroundStyle(Brand.softInk) }
            Text("NDI® is a registered trademark of Vizrt NDI AB. [ndi.video](https://ndi.video)").font(.caption).foregroundStyle(Brand.softInk)
        }
        .formStyle(.grouped)
        .frame(minHeight: 520)
        .disabled(model.isFinishing)
        .task {
            while !Task.isCancelled {
                hasDeckLinkDriver = DeckLinkSource.isDriverInstalled
                hasNDI = NDISource.isRuntimeInstalled
                deckLinks = DeckLinkSource.deviceNames()
                ndiSources = NDISource.sourceNames()
                for name in deckLinks where modes[name] == nil { modes[name] = DeckLinkSource.modes(forDevice: name) }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Looks the source up by ID, so a field that is still on screen can't refer to a removed source.
    private func binding(_ config: SourceConfig) -> Binding<SourceConfig> {
        Binding {
            model.settings.sources.first { $0.id == config.id } ?? config
        } set: { value in
            if let index = model.settings.sources.firstIndex(where: { $0.id == config.id }) { model.settings.sources[index] = value }
        }
    }

    private func sourceSection(_ config: Binding<SourceConfig>, index: Int) -> some View {
        let value = config.wrappedValue
        return Section {
            Picker("Video source", selection: config.choice) {
                Text("None").tag(SourceChoice.none)
                if !deckLinks.isEmpty { Section("Blackmagic") { ForEach(deckLinks, id: \.self) { Text($0).tag(SourceChoice.deckLink(name: $0)) } } }
                if !ndiSources.isEmpty { Section("NDI") { ForEach(ndiSources, id: \.self) { Text($0).tag(SourceChoice.ndi(name: $0)) } } }
                Section { Text(SourceChoice.testPattern.label).tag(SourceChoice.testPattern) }
                if isMissing(value.choice) { Text("\(value.choice.label) (not found)").tag(value.choice) }
            }
            if case .deckLink(let name) = value.choice {
                Picker("Video format", selection: config.deckLinkMode) {
                    Text("Automatic").tag(UInt32(0))
                    ForEach(modes[name] ?? [], id: \.identifier) { Text($0.name).tag($0.identifier) }
                }
            }
            if value.choice != .none, model.settings.sources.contains(where: { $0.id != value.id && $0.choice == value.choice }), value.choice != .testPattern {
                Text("This is already used by another source.").foregroundStyle(.red)
            }
            if model.settings.sources.count > 1 {
                TextField("Name", text: config.name, prompt: Text("Source \(index + 1)"))
                Button("Remove This Source", role: .destructive) { model.settings.sources.removeAll { $0.id == value.id } }
            }
        } header: { Text(model.settings.sources.count > 1 ? value.label(index) : "Source") }
    }

    private func isMissing(_ choice: SourceChoice) -> Bool {
        switch choice {
        case .deckLink(let name): return !deckLinks.contains(name)
        case .ndi(let name): return !ndiSources.contains(name)
        default: return false
        }
    }
}

private struct SoundSettings: View {
    private enum Choice: Hashable { case source(UUID), device(String) }
    @Environment(AppModel.self) private var model
    @State private var devices: [AudioDevice] = []
    @State private var embeddedChannels: [String: Int] = [:]

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Record sound from", selection: choice) {
                    Section("Sound in the video signal") {
                        ForEach(Array(model.settings.sources.enumerated()), id: \.element.id) { index, config in
                            Text("With the video: \(config.label(index))").tag(Choice.source(config.id))
                        }
                    }
                    Section("Sound devices on this Mac") {
                        ForEach(devices) { Text($0.name).tag(Choice.device($0.uid)) }
                        if let chosen = model.settings.soundDevice, !devices.contains(where: { $0.uid == chosen.uid }) {
                            Text("\(chosen.name) (not found)").tag(Choice.device(chosen.uid))
                        }
                    }
                }
                if model.settings.soundDevice != nil {
                    channelPicker("Left channel", \.left)
                    channelPicker("Right channel", \.right)
                    Stepper(value: device(\.delayMilliseconds, 0), in: -500...500, step: 10) {
                        LabeledContent("Sound timing", value: timingText)
                    }
                }
                if let source = blackmagicSource {
                    embeddedPicker("Left channel", source, \.leftChannel, 1)
                    embeddedPicker("Right channel", source, \.rightChannel, 2)
                }
                if let problem = model.soundProblem {
                    Text(problem).foregroundStyle(.red)
                    if problem.contains("Privacy") {
                        Link("Open Microphone Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!).brandLink()
                    }
                }
            } footer: {
                Text(model.settings.soundDevice == nil ? embeddedAdvice
                     : "For a mono feed, choose the same channel for left and right. If people's lips move after you hear them, make the sound later. If they move before, make it earlier.")
                    .font(.caption).foregroundStyle(Brand.softInk)
            }
            Section {
                HStack { Spacer(); LevelMeters(left: model.status.left, right: model.status.right).frame(height: 110); Spacer() }
                LevelSlider()
                Toggle("Reduce low rumble", isOn: $model.settings.reducesRumble)
            } header: { Text("Level") } footer: {
                Text(LevelSlider.advice + " If the sound is already distorted when it arrives, turn it down at the sound board instead. The level is remembered for each sound source. Reducing rumble takes out the lowest tones, such as air conditioning and bumped microphones, and a little of the deepest bass and organ notes.")
                    .font(.caption).foregroundStyle(Brand.softInk)
            }
            Section {
                HeadphoneControls()
            } header: { Text("Listen") } footer: {
                Text("Plays exactly what is recorded, a moment later. Use headphones, because loudspeakers near a microphone can make it howl. The volume here doesn't change the recording.")
                    .font(.caption).foregroundStyle(Brand.softInk)
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 560)
        .task {
            while !Task.isCancelled {
                devices = AudioDevice.inputs().sorted { $0.name < $1.name }
                if case .deckLink(let name)? = blackmagicSource?.choice { embeddedChannels[name] = DeckLinkSource.audioChannels(forDevice: name) }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var embeddedAdvice: String {
        let advice = "This is the sound that comes with the video, such as the sound embedded in an SDI signal or in NDI."
        guard blackmagicSource != nil else { return advice }
        return advice + " Most cameras and switchers use channels 1 and 2. For a mono feed, choose the same channel twice. Channels can't be changed during a recording."
    }

    /// The source whose own sound is recorded, if it is a Blackmagic device.
    private var blackmagicSource: SourceConfig? {
        guard model.settings.soundDevice == nil, let source = model.settings.sources.first(where: { $0.id == model.settings.audioSource }),
              case .deckLink = source.choice else { return nil }
        return source
    }

    private func embeddedPicker(_ title: String, _ source: SourceConfig, _ path: WritableKeyPath<SourceConfig, Int?>, _ usual: Int) -> some View {
        var name = ""
        if case .deckLink(let device) = source.choice { name = device }
        let count = max(embeddedChannels[name] ?? 2, source.leftChannel ?? 1, source.rightChannel ?? 2)
        let choice = Binding<Int> {
            source[keyPath: path] ?? usual
        } set: { channel in
            guard let index = model.settings.sources.firstIndex(where: { $0.id == source.id }) else { return }
            model.settings.sources[index][keyPath: path] = channel
        }
        return Picker(title, selection: choice) {
            ForEach(Array(1...count), id: \.self) { Text("Channel \($0)").tag($0) }
        }
        .disabled(model.isRecording)
    }

    private var timingText: String {
        let delay = model.settings.soundDevice?.delayMilliseconds ?? 0
        return delay == 0 ? "No change" : "\(abs(delay)) ms \(delay > 0 ? "later" : "earlier")"
    }

    private var choice: Binding<Choice> {
        Binding {
            if let device = model.settings.soundDevice { return .device(device.uid) }
            return .source(model.settings.audioSource ?? model.settings.sources[0].id)
        } set: { new in
            switch new {
            case .source(let id):
                var settings = model.settings
                (settings.soundDevice, settings.audioSource) = (nil, id)
                model.settings = settings
            case .device(let uid):
                guard uid != model.settings.soundDevice?.uid, let device = devices.first(where: { $0.uid == uid }) else { return }
                model.settings.soundDevice = SoundDevice(uid: uid, name: device.name, left: 1, right: min(2, device.channels))
            }
        }
    }

    private func device(_ path: WritableKeyPath<SoundDevice, Int>, _ fallback: Int) -> Binding<Int> {
        Binding { model.settings.soundDevice?[keyPath: path] ?? fallback } set: { model.settings.soundDevice?[keyPath: path] = $0 }
    }

    private func channelPicker(_ title: String, _ path: WritableKeyPath<SoundDevice, Int>) -> some View {
        let chosen = model.settings.soundDevice
        let found = devices.first { $0.uid == chosen?.uid }?.channels ?? 0
        let count = max(found, chosen?.left ?? 1, chosen?.right ?? 1)
        return Picker(title, selection: device(path, 1)) {
            ForEach(Array(1...count), id: \.self) { Text("Channel \($0)").tag($0) }
        }
    }
}

private struct SupportSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Form {
            Section {
                Button("Save Troubleshooting Log…") { model.saveLog() }
                Button("Show Log Files in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.log.file]) }
            } header: { Text("Troubleshooting") } footer: {
                Text("SermonRecord keeps a log of what it does: sources, recordings, warnings and errors, along with details about this Mac. It stays on this Mac until you save it and send it to someone. It has no video, sound, passcode or logins for Planning Center or Church Community Builder, but it does include service names, sermon titles, speaker names, file names and the names of your video sources and sound devices.")
                    .font(.caption).foregroundStyle(Brand.softInk)
            }
        }
        .formStyle(.grouped)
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
                Text("Choose an external drive, a shared folder, or a Dropbox or Google Drive folder. Copies are made after each recording.").font(.caption).foregroundStyle(Brand.softInk)
            }
            Section {
                Toggle("Even out the volume", isOn: $model.settings.evensVolume)
            } header: { Text("Trimmed videos and audio files") } footer: {
                Text("Brings every sermon to the volume that podcast and video services use. The full recording is never changed.").font(.caption).foregroundStyle(Brand.softInk)
            }
            Section {
                Picker("Offer to remove recordings after", selection: $model.settings.cleanupWeeks) {
                    Text("Never").tag(0)
                    ForEach([4, 8, 12, 26, 52], id: \.self) { Text("\($0) weeks").tag($0) }
                }
            } header: { Text("Old recordings") } footer: {
                Text("Nothing is removed without asking. Backup copies are never removed.").font(.caption).foregroundStyle(Brand.softInk)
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
                Text("Without a passcode, anyone on this network can start and stop recordings. The passcode is sent unencrypted, so use one you don't use elsewhere.").font(.caption).foregroundStyle(Brand.softInk)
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
