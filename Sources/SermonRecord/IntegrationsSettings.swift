import SermonCore
import SwiftUI

/// Planning Center and Church Community Builder. One is shown at a time, but both can be in use.
struct IntegrationsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: PlanSource?

    var body: some View {
        VStack(spacing: 0) {
            header
            switch source {
            case .planningCenter: PlanningCenterSettings()
            case .churchCommunityBuilder: ChurchCommunityBuilderSettings()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Which service does your church use?").font(Brand.title(18))
            Picker("Service", selection: Binding { source } set: { chosen = $0 }) {
                ForEach(PlanSource.allCases, id: \.self) { Text($0.name + (isConnected($0) ? " ✓" : "")).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.large)
            Text(status).font(.caption).foregroundStyle(Brand.softInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding([.top, .horizontal], 20)
    }

    private func isConnected(_ source: PlanSource) -> Bool {
        source == .planningCenter ? model.settings.planningCenter.isConnected : model.settings.churchCommunityBuilder.isConnected
    }

    private var status: String {
        let connected = PlanSource.allCases.filter(isConnected).map(\.name)
        return connected.isEmpty ? "Choose one, then connect it below. This is optional." : "Connected: \(connected.joined(separator: " and "))."
    }

    /// Opens at the one that is in use.
    private var source: PlanSource {
        chosen ?? PlanSource.allCases.first(where: isConnected) ?? .planningCenter
    }
}
