import AppKit
import SermonCore
import SwiftUI

/// Looks for a newer version when it is opened, and leads to its disk image. It never installs anything by itself.
struct UpdateSettings: View {
    enum Status: Equatable { case checking, current, available(AppUpdate), failed }

    @Environment(AppModel.self) private var model
    @State private var status: Status
    @State private var hasDownloaded = false
    private let isLive: Bool
    private let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"

    /// Tests set the status themselves.
    init(status: Status = .checking, isLive: Bool = true) {
        _status = State(initialValue: status)
        self.isLive = isLive
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("On this Mac", value: "SermonRecord \(installed)")
                HStack(alignment: .firstTextBaseline) {
                    message
                    Spacer()
                    if status == .checking { ProgressView().controlSize(.small) } else { Button("Check Again") { Task { await check() } } }
                }
            } header: { Text("Updates") }
            Section {
                HStack {
                    Button(isAvailable ? "Download Update" : "Download the Latest Version") { download() }
                        .buttonStyle(BrandButtonStyle(isMain: isAvailable)).controlSize(.large)
                    Spacer()
                    Link("See what's new", destination: update?.page ?? AppUpdate.latestPage).brandLink()
                }
                if hasDownloaded { Text("Your web browser is downloading SermonRecord.dmg.") }
                if model.isRecording { Text("A recording is running. You can download now, but wait until it is saved before you install.").foregroundStyle(.red) }
                NumberedList(items: Self.steps)
            } header: { Text("Download and install") } footer: {
                Text("The disk image also has the Companion modules and a readme. Your recordings, settings and schedule stay as they are. SermonRecord looks for updates on GitHub when you open this page, and sends nothing about you or your church.")
                    .font(.caption).foregroundStyle(Brand.softInk)
            }
        }
        .formStyle(.grouped)
        .frame(minHeight: 470)
        .task { if isLive { await check() } }
    }

    static let steps = [
        "Open SermonRecord.dmg from your Downloads folder.",
        "Quit SermonRecord. Do this when no service is about to start.",
        "Drag SermonRecord onto Applications, and choose Replace.",
        "Double-click Allow SermonRecord to Open.",
    ]

    private var update: AppUpdate? { if case .available(let update) = status { return update } else { return nil } }
    private var isAvailable: Bool { update != nil }

    @ViewBuilder private var message: some View {
        switch status {
        case .checking: Text("Looking for updates…")
        case .current: Label("SermonRecord is up to date.", systemImage: "checkmark.circle.fill")
        case .available(let update):
            VStack(alignment: .leading, spacing: 3) {
                Label("Version \(update.version.description) is available", systemImage: "arrow.down.circle.fill").font(.headline)
                if !update.title.isEmpty { Text(update.title).foregroundStyle(Brand.softInk).fixedSize(horizontal: false, vertical: true) }
            }
        case .failed: Label("Couldn't look for updates. Check this Mac's internet connection.", systemImage: "wifi.exclamationmark").fixedSize(horizontal: false, vertical: true)
        }
    }

    private func check() async {
        status = .checking
        do {
            guard let newest = try await Self.newest() else { throw URLError(.fileDoesNotExist) }
            let isNewer = AppVersion(installed).map { $0 < newest.version } ?? true
            status = isNewer ? .available(newest) : .current
            model.log.write("updates", "This is \(installed), and the newest is \(newest.version)")
        } catch {
            guard !Task.isCancelled else { return }
            status = .failed
            model.log.write("updates", "Couldn't look for updates: \(error.localizedDescription)")
        }
    }

    private func download() {
        NSWorkspace.shared.open(update?.diskImage ?? AppUpdate.latestDiskImage)
        hasDownloaded = true
    }

    private static func newest() async throws -> AppUpdate? {
        // Used by scripts/smoke-test.mjs: a file to read in place of GitHub's answer.
        if let path = ProcessInfo.processInfo.environment["SERMONRECORD_UPDATES_TEST"] { return try AppUpdate.newest(in: Data(contentsOf: URL(fileURLWithPath: path))) }
        var request = URLRequest(url: AppUpdate.list, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try AppUpdate.newest(in: data)
    }
}
