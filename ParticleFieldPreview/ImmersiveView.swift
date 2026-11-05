import SwiftUI
import RealityKit
import USD3DGS

struct ImmersiveView: View {
    @Environment(AppModel.self) private var appModel
    @State private var previewModel = PreviewModel()
    var body: some View {
        Preview().environment(previewModel)
            .onChange(of: appModel.usds.map(\.url), initial: true) { _, _ in
                previewModel.usds = appModel.usds
            }
    }
}
