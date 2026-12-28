import SermonCore
import SwiftUI

struct ChurchCommunityBuilderSettings: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var connectProblem: String?
    @State private var search = ""

    var body: some View {
        Form {
            if model.settings.churchCommunityBuilder.isConnected { connected } else { connect }
        }
        .formStyle(.grouped)
        .frame(minHeight: model.settings.churchCommunityBuilder.isConnected ? 520 : nil)
    }

    @ViewBuilder private var connect: some View {
        Section {
            Text("1. In Church Community Builder, an administrator opens Settings > API and creates an API user for SermonRecord. On its Services tab, tick only public_calendar_listing.")
            Text("2. Enter your church address and that API user here")
            TextField("Church address", text: $address, prompt: Text("yourchurch.ccbchurch.com"))
            TextField("API username", text: $username)
            SecureField("API password", text: $password)
            HStack {
                Button("Connect") { tryConnecting() }
                    .disabled(isConnecting || clean(address).isEmpty || clean(username).isEmpty || password.isEmpty)
                if isConnecting { ProgressView().controlSize(.small) }
            }
            if let connectProblem { Text(connectProblem).foregroundStyle(.red) }
        } header: { Text("Connect to Church Community Builder") } footer: {
            Text("SermonRecord reads the public calendar. It never changes anything in Church Community Builder. The API user is kept in this Mac's keychain. It is not the login you use yourself.")
                .font(.caption).foregroundStyle(Brand.softInk)
        }
    }

    @ViewBuilder private var connected: some View {
        @Bindable var model = model
        let sync = model.churchCommunityBuilder
        Section {
            LabeledContent("Status") {
                if sync.isBusy { ProgressView().controlSize(.small) }
                Text(sync.lastSuccess.map { "Updated at \($0.formatted(date: .omitted, time: .shortened))" } ?? "Not updated yet")
            }
            if let problem = sync.problem { Text(problem).foregroundStyle(.red) }
            HStack {
                Button("Check Now") { sync.checkNow() }.disabled(sync.isBusy)
                Button("Disconnect", role: .destructive) { model.disconnectChurchCommunityBuilder() }
            }
        } header: { Text("Connection") } footer: {
            Text("Event times are your church's local time, so this Mac must be set to the same time zone.").font(.caption).foregroundStyle(Brand.softInk)
        }
        Section {
            if choices.count > 10 { TextField("Search", text: $search, prompt: Text("Part of the name")) }
            ForEach(shownChoices) { event in
                Toggle(isOn: Binding {
                    model.settings.churchCommunityBuilder.uses(event.name)
                } set: { isOn in
                    model.settings.churchCommunityBuilder.setUses(event.name, isOn)
                }) {
                    Text(event.name)
                    Text(event.next.map { "Next: \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not in the calendar in the next six weeks")
                }
            }
        } header: { Text("Events to use") } footer: {
            if model.settings.churchCommunityBuilder.events.isEmpty {
                Text("Choose the events that take place in this room. Only approved public events are listed.").font(.caption).foregroundStyle(.orange)
            } else {
                Text("Every event with the same name is used. Only approved public events are listed.").font(.caption).foregroundStyle(Brand.softInk)
            }
        }
        Section {
            Toggle("Record at the times of these events", isOn: $model.settings.churchCommunityBuilder.recordsEventTimes)
            if model.settings.churchCommunityBuilder.recordsEventTimes {
                Stepper(value: $model.settings.churchCommunityBuilder.minutesEarly, in: 0...60) {
                    LabeledContent("Start early", value: "\(model.settings.churchCommunityBuilder.minutesEarly) min")
                }
                Stepper(value: $model.settings.churchCommunityBuilder.minutesLate, in: 0...120, step: 5) {
                    LabeledContent("Stop late", value: "\(model.settings.churchCommunityBuilder.minutesLate) min")
                }
            }
        } header: { Text("Recording times") } footer: {
            Text("Weekly services in the Schedule tab are still used when there is no matching event. Special services and dates you change by hand always win. If Planning Center has the same service, its times are used.")
                .font(.caption).foregroundStyle(Brand.softInk)
        }
        Section {
            Toggle("Fill in title, speaker and scripture", isOn: $model.settings.churchCommunityBuilder.fillsDetails)
            if model.settings.churchCommunityBuilder.fillsDetails {
                TextField("Sermon lines", text: $model.settings.churchCommunityBuilder.sermonLabels)
                TextField("Scripture lines", text: $model.settings.churchCommunityBuilder.scriptureLabels)
                TextField("Speaker lines", text: $model.settings.churchCommunityBuilder.speakerLabels)
                Picker("Without a sermon line, the title is", selection: $model.settings.churchCommunityBuilder.titleFallback) {
                    Text("Left empty").tag(ChurchCommunityBuilderOptions.TitleFallback.none)
                    Text("The event's name").tag(ChurchCommunityBuilderOptions.TitleFallback.name)
                    Text("The first line of the description").tag(ChurchCommunityBuilderOptions.TitleFallback.description)
                }
            }
        } header: { Text("Sermon details") } footer: {
            Text("Write each one on its own line in the event's description, such as “Sermon: The Title” and “Speaker: The Name”. Separate the words to look for with commas. Everyone who can see the calendar can read the description. Anything you type on the Record tab is kept.")
                .font(.caption).foregroundStyle(Brand.softInk)
        }
    }

    /// Includes chosen ones that aren't in the calendar now, so that they can be turned off.
    private var choices: [ChurchEvent] {
        let available = model.churchCommunityBuilder.available
        return available + model.settings.churchCommunityBuilder.events.map { ChurchEvent(name: $0) }.filter { chosen in !available.contains { $0.id == chosen.id } }
    }

    private var shownChoices: [ChurchEvent] {
        let text = clean(search)
        return text.isEmpty || choices.count <= 10 ? choices : choices.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    private func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func tryConnecting() {
        isConnecting = true
        connectProblem = nil
        Task {
            do {
                try await model.connectChurchCommunityBuilder(address: address, username: clean(username), password: password)
                (address, username, password) = ("", "", "")
            } catch { connectProblem = error.localizedDescription }
            isConnecting = false
        }
    }
}
