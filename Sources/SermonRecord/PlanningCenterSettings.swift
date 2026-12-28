import SermonCore
import SwiftUI

struct PlanningCenterSettings: View {
    @Environment(AppModel.self) private var model
    @State private var clientID = ""
    @State private var secret = ""
    @State private var isConnecting = false
    @State private var connectProblem: String?

    var body: some View {
        Form {
            if model.settings.planningCenter.isConnected { connected } else { connect }
        }
        .formStyle(.grouped)
        .frame(minHeight: model.settings.planningCenter.isConnected ? 520 : nil)
    }

    @ViewBuilder private var connect: some View {
        Section {
            Link("1. Open Planning Center and create a Personal Access Token", destination: URL(string: "https://api.planningcenteronline.com/personal_access_tokens")!).brandLink()
            Text("2. Copy both parts here")
            TextField("Client ID", text: $clientID)
            SecureField("Secret", text: $secret)
            HStack {
                Button("Connect") { tryConnecting() }
                    .disabled(isConnecting || clean(clientID).isEmpty || clean(secret).isEmpty)
                if isConnecting { ProgressView().controlSize(.small) }
            }
            if let connectProblem { Text(connectProblem).foregroundStyle(.red) }
        } header: { Text("Connect to Planning Center Services") } footer: {
            Text("SermonRecord reads service times, sermon titles, speakers and scripture. It never changes anything in Planning Center. The token gives the same access as signing in, so create it with an account that can only view plans. It is kept in this Mac's keychain.")
                .font(.caption).foregroundStyle(Brand.softInk)
        }
    }

    @ViewBuilder private var connected: some View {
        @Bindable var model = model
        let sync = model.planningCenter
        Section("Connection") {
            LabeledContent("Status") {
                if sync.isBusy { ProgressView().controlSize(.small) }
                Text(sync.lastSuccess.map { "Updated at \($0.formatted(date: .omitted, time: .shortened))" } ?? "Not updated yet")
            }
            if let problem = sync.problem { Text(problem).foregroundStyle(.red) }
            HStack {
                Button("Check Now") { sync.checkNow() }.disabled(sync.isBusy)
                Button("Disconnect", role: .destructive) { model.disconnectPlanningCenter() }
            }
        }
        Section {
            ForEach(choices) { type in
                Toggle(type.name, isOn: Binding {
                    model.settings.planningCenter.serviceTypes.contains { $0.id == type.id }
                } set: { isOn in
                    model.settings.planningCenter.serviceTypes.removeAll { $0.id == type.id }
                    if isOn { model.settings.planningCenter.serviceTypes.append(type) }
                })
            }
        } header: { Text("Service types") } footer: {
            if model.settings.planningCenter.serviceTypes.isEmpty { Text("Choose the service types that take place in this room.").font(.caption).foregroundStyle(.orange) }
        }
        Section {
            Toggle("Record at the service times in Planning Center", isOn: $model.settings.planningCenter.recordsPlannedTimes)
            if model.settings.planningCenter.recordsPlannedTimes {
                Stepper(value: $model.settings.planningCenter.minutesEarly, in: 0...60) {
                    LabeledContent("Start early", value: "\(model.settings.planningCenter.minutesEarly) min")
                }
                Stepper(value: $model.settings.planningCenter.minutesLate, in: 0...120, step: 5) {
                    LabeledContent("Stop late", value: "\(model.settings.planningCenter.minutesLate) min")
                }
            }
        } header: { Text("Recording times") } footer: {
            Text("Weekly services in the Schedule tab are still used when Planning Center has no matching service. Special services and dates you change by hand always win. Rehearsals are not recorded.")
                .font(.caption).foregroundStyle(Brand.softInk)
        }
        Section {
            Toggle("Fill in title, speaker and scripture", isOn: $model.settings.planningCenter.fillsDetails)
            if model.settings.planningCenter.fillsDetails {
                Picker("Sermon title is", selection: $model.settings.planningCenter.titleSource) {
                    Text("The title of the plan").tag(PlanningCenterOptions.TitleSource.plan)
                    Text("In the order of service").tag(PlanningCenterOptions.TitleSource.item)
                }
                TextField("Sermon items", text: $model.settings.planningCenter.sermonItems)
                TextField("Scripture items", text: $model.settings.planningCenter.scriptureItems)
                TextField("Speaker positions", text: $model.settings.planningCenter.speakerPositions)
            }
        } header: { Text("Sermon details") } footer: {
            Text("Separate names with commas. An item can be called “Sermon: The Title”, or just “Sermon” with the title as its description. Speakers are the people scheduled in these team positions. Anything you type on the Record tab is kept.")
                .font(.caption).foregroundStyle(Brand.softInk)
        }
    }

    /// Includes chosen ones that aren't in the list, so that they can be turned off.
    private var choices: [PlanningCenterServiceType] {
        let available = model.planningCenter.available
        return available + model.settings.planningCenter.serviceTypes.filter { chosen in !available.contains { $0.id == chosen.id } }
    }

    private func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func tryConnecting() {
        isConnecting = true
        connectProblem = nil
        Task {
            do {
                try await model.connectPlanningCenter(clientID: clean(clientID), secret: clean(secret))
                (clientID, secret) = ("", "")
            } catch { connectProblem = error.localizedDescription }
            isConnecting = false
        }
    }
}
