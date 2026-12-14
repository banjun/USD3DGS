import SwiftUI
import RealityKit

struct Preview: View {
    @Environment(PreviewModel.self) private var previewModel
    var body: some View {
        RealityView {previewModel.realityViewContent = $0}
            .onAppear {Task {await previewModel.didAppear()}}
            .onDisappear {Task {await previewModel.didDisappear()}}
            .overlay {
                if previewModel.isLoading {
                    ProgressView().controlSize(.extraLarge)
                }
            }
            .previewModelGesture()
            .overlay(alignment: .bottomLeading) {
                HStack {
                    @Bindable var previewModel = previewModel
                    Picker("", selection: $previewModel.controlType) {
                        ForEach(PreviewModel.ControlType.allCases) {
                            Label($0.rawValue, systemImage: $0.systemImage).tag($0)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelStyle(.iconOnly)
                }
                .padding(4)
            }
    }
}

extension View {
    func previewModelGesture() -> some View {
        modifier(PreviewModelGestureModifier())
    }
}

struct PreviewModelGestureModifier: ViewModifier {
    @Environment(PreviewModel.self) private var previewModel
    @GestureState private var gestureState: Transform?
    func body(content: Content) -> some View {
        content
        // .realityViewCameraControls(.orbit)
#if !os(visionOS)
            .gesture(previewModel.selectGesture($gestureState), isEnabled: previewModel.controlType == .select)
            .gesture(previewModel.orbitGesture($gestureState), isEnabled: previewModel.controlType == .orbit)
            .gesture(previewModel.flipGesture($gestureState), isEnabled: previewModel.controlType == .flip)
#endif
#if os(macOS)
            .trackpadTwoFingerScroll(previewModel.twoFingerScrollGesture())
#endif
    }
}
