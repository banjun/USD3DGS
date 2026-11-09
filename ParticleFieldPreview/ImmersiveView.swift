import SwiftUI
import RealityKit
import USD3DGS

#if os(visionOS)
struct ImmersiveView: View {
    @Environment(AppModel.self) private var appModel
    private var previewModel: PreviewModel {appModel.previewModel}
    var body: some View {
        Preview().environment(previewModel)
            .onChange(of: appModel.usds.map(\.url), initial: true) { _, _ in
                previewModel.usds = appModel.usds
            }
    }
}
#endif
