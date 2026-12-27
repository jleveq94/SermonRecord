import SermonCore
import SwiftUI

/// Planning Center and Church Community Builder, one at a time.
struct PlanningSettings: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: PlanSource?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Service", selection: Binding { source } set: { chosen = $0 }) {
                ForEach(PlanSource.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding([.top, .horizontal], 20)
            switch source {
            case .planningCenter: PlanningCenterSettings()
            case .churchCommunityBuilder: ChurchCommunityBuilderSettings()
            }
        }
    }

    /// Opens at the one that is in use.
    private var source: PlanSource {
        chosen ?? (model.settings.churchCommunityBuilder.isConnected && !model.settings.planningCenter.isConnected ? .churchCommunityBuilder : .planningCenter)
    }
}
