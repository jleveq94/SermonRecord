import AppKit
import SermonCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var trimming: Recording?
    @State private var editing: Recording?
    @State private var deleting: Recording?
    @State private var isCleaning = false

    var body: some View {
        VStack(spacing: 12) {
            let old = model.oldRecordings
            if !old.isEmpty {
                HStack {
                    Image(systemName: "clock.arrow.circlepath")
                    Text("^[\(old.count) recording](inflect: true) older than \(model.settings.cleanupWeeks) weeks (\(model.size(of: old).formatted(.byteCount(style: .file))))")
                    Spacer()
                    Button("Move to Trash…") { isCleaning = true }
                }
                .padding(12).card()
                .confirmationDialog("Move \(old.count) old recordings to the Trash?", isPresented: $isCleaning) {
                    Button("Move to Trash", role: .destructive) { model.moveToTrash(old.map(\.id)) }
                } message: { Text(old.prefix(8).map(\.baseName).joined(separator: "\n") + (old.count > 8 ? "\n…and \(old.count - 8) more" : "")) }
            }
            if model.recordings.isEmpty {
                ContentUnavailableView("No recordings yet", systemImage: "film", description: Text("Finished recordings appear here, ready to trim."))
            } else {
                List(model.recordings) { row($0) }.listStyle(.inset).padding(.vertical, 4).card()
            }
        }
        .padding(20)
        .sheet(item: $trimming) { TrimView(recording: $0) }
        .sheet(item: $editing) { DetailsEditor(recording: $0) }
        .confirmationDialog("Move this recording to the Trash?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { recording in
            Button("Move to Trash", role: .destructive) { model.moveToTrash([recording.id]) }
        } message: { Text($0.baseName + "\n\nBackup copies are kept.") }
    }

    private func row(_ recording: Recording) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(recording.details.title.isEmpty ? (recording.serviceName.isEmpty ? "Recording" : recording.serviceName) : recording.details.title).font(Brand.title(18))
                Text([recording.startedAt.formatted(date: .abbreviated, time: .shortened), clockText(recording.duration), recording.details.speaker, recording.details.scripture]
                    .filter { !$0.isEmpty }.joined(separator: "  ·  ")).foregroundStyle(Brand.softInk)
                HStack(spacing: 10) {
                    if recording.files.contains(.trimmed) { Label("Trimmed", systemImage: "scissors") }
                    if recording.files.contains(.audio) { Label("Audio", systemImage: "waveform") }
                    if model.settings.backupPath != nil {
                        recording.pendingBackup.isEmpty ? Label("Backed up", systemImage: "checkmark.circle") : Label("Not backed up yet", systemImage: "clock")
                    }
                }
                .font(.caption).foregroundStyle(Brand.softInk)
            }
            Spacer()
            if recording.id == model.current?.id {
                Label("Recording", systemImage: "record.circle").foregroundStyle(.red)
            } else if let job = model.jobs[recording.id] {
                VStack(alignment: .trailing) {
                    Text(job.label).font(.caption)
                    if job.progress >= 0 { ProgressView(value: min(job.progress, 1)).frame(width: 160) } else { ProgressView().controlSize(.small) }
                }
            } else {
                Button("Trim…") { trimming = recording }.buttonStyle(BrandButtonStyle(isMain: true))
                Button("Save Audio") { model.saveAudio(recording.id) }
                Menu {
                    Button("Title and Speaker…") { editing = recording }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(recording.files.map(recording.url)) }
                    Divider()
                    Button("Move to Trash…", role: .destructive) { deleting = recording }
                } label: {
                    HStack(spacing: 6) { Text("More"); Image(systemName: "chevron.down").imageScale(.small) }
                }
                .menuIndicator(.hidden).fixedSize()
            }
        }
        .controlSize(.large)
        .padding(.vertical, 8)
        .listRowSeparatorTint(Brand.line)
    }
}

struct DetailsEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let recording: Recording
    @State private var details: SermonDetails
    @State private var isLookingUp = false

    init(recording: Recording) {
        self.recording = recording
        _details = State(initialValue: recording.details)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Title and Speaker").font(Brand.title(24))
            Form {
                TextField("Title", text: $details.title)
                TextField("Speaker", text: $details.speaker)
                TextField("Scripture", text: $details.scripture)
            }
            Text("The files are renamed to match.").font(.caption).foregroundStyle(Brand.softInk)
            HStack {
                if recording.plan != nil, model.settings.planningCenter.isConnected {
                    Button("Use Planning Center") { lookUp() }.disabled(isLookingUp)
                    if isLookingUp { ProgressView().controlSize(.small) }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do { try model.rename(recording.id, details: details) } catch { model.errorMessage = error.localizedDescription }
                    dismiss()
                }.keyboardShortcut(.defaultAction).buttonStyle(BrandButtonStyle(isMain: true))
            }
        }
        .padding(20).frame(width: 440).branded()
    }

    private func lookUp() {
        isLookingUp = true
        Task {
            do { details = try await model.plannedDetails(of: recording).completed(from: details) } catch { model.errorMessage = error.localizedDescription }
            isLookingUp = false
        }
    }
}
