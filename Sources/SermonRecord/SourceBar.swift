import SermonCore
import SermonMedia
import SwiftUI

/// Chooses how two sources are combined. Shown only when there is more than one source. Works while recording.
struct SourceBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let scene = model.settings.scene
        HStack(alignment: .top, spacing: 14) {
            ForEach(Array(model.settings.sources.enumerated()), id: \.element.id) { index, config in tile(config, index) }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                Picker("Layout", selection: Binding(get: { scene.mode }, set: { mode in model.changeScene { $0.mode = mode } })) {
                    ForEach(LayoutMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if scene.mode != .single {
                    HStack {
                        if scene.mode == .pictureInPicture {
                            Picker("Position", selection: Binding(get: { scene.corner }, set: { corner in model.changeScene { $0.corner = corner } })) {
                                ForEach(InsetCorner.allCases) { Text($0.label).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                            Picker("Size", selection: Binding(get: { scene.size }, set: { size in model.changeScene { $0.size = size } })) {
                                ForEach(InsetSize.allCases) { Text($0.label).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                        }
                        Button { model.changeScene { $0.swap() } } label: { Label("Swap", systemImage: "arrow.left.arrow.right") }
                    }
                }
            }
        }
    }

    private func tile(_ config: SourceConfig, _ index: Int) -> some View {
        let scene = model.settings.scene
        let isMain = scene.main == config.id, isInset = scene.visibleInset == config.id
        let isSide = scene.mode == .sideBySide
        return VStack(spacing: 4) {
            Button { model.changeScene { $0.setMain(config.id) } } label: {
                ZStack {
                    Color.black
                    if let input = model.inputs[config.id] { PreviewView(layer: input.preview.layer) }
                    if model.sourceStates[config.id]?.hasVideo != true { Image(systemName: "video.slash").foregroundStyle(.white) }
                }
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(isMain ? Brand.accent : isInset ? Brand.honey : Color.clear, lineWidth: 3) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Make this the main picture")
            .accessibilityLabel("Make \(config.label(index)) the main picture")
            Text(config.label(index)).font(.caption).lineLimit(1)
            Group {
                if isMain {
                    Text(isSide ? "Left" : "Main").font(.caption.bold()).foregroundStyle(Brand.accent)
                } else if isInset {
                    Text(isSide ? "Right" : "Small picture").font(.caption.bold()).foregroundStyle(Brand.highlight)
                } else if scene.mode != .single {
                    Button(isSide ? "Use on Right" : "Use as Small") { model.changeScene { $0.setInset(config.id) } }.controlSize(.small)
                }
            }
            .frame(height: 20) // the same for every layout, so that the picture above keeps its size
        }
        .frame(width: 128)
    }
}
