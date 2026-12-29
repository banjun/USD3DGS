import SwiftUI
import MetalRenderTarget
import RealityKit

struct CameraPicker: View {
    @Environment(PreviewModel.self) private var previewModel
    var rt: PreviewModel.RenderTarget
    var body: some View {
        var rt = rt // use observable mutable accessors
        Menu("Camera: \(rt.camera?.name ?? "-")") {
            ForEach(previewModel.cameras, id: \.self) { camera in
                Button {rt.camera = camera} label: {
                    if rt.camera == camera {
                        Label(camera.name, systemImage: "checkmark")
                            .labelStyle(.titleAndIcon)
                    } else {
                        Text(camera.name)
                    }
                }
            }
            Divider()
            Button("Add Camera") {
                rt.camera = previewModel.addCamera(transform: .identity)
            }
        }
    }
}
