import SwiftUI
import RealityKit

struct Preview: View {
    @Environment(PreviewModel.self) private var previewModel
    @GestureState private var gestureState: Transform?
    var body: some View {
        RealityView {previewModel.realityViewContent = $0}
            .onAppear {Task {await previewModel.didAppear()}}
            .onDisappear {Task {await previewModel.didDisappear()}}
            .overlay {
                if previewModel.isLoading {
                    ProgressView().controlSize(.extraLarge)
                }
            }
#if !os(visionOS)
//            .realityViewCameraControls(.orbit)
            .gesture(previewModel.cameraControlGesture($gestureState))
#endif
#if os(macOS)
            .trackpadTwoFingerScroll(previewModel.twoFingerScrollGesture())
#endif
    }
}
