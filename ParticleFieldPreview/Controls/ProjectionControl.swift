import SwiftUI
import MetalRenderTarget
import RealityKit

struct ProjectionControl: View {
    @Environment(PreviewModel.self) private var previewModel
    var rt: PreviewModel.RenderTarget
    var body: some View {
        let rcc = rt.camera?.observable.components[RenderCameraComponent.self]
        let pcc = rt.camera?.observable.components[PerspectiveCameraComponent.self]
        LabeledContent("Views", value: rcc?.cameraFromViews.count.formatted() ?? "-")
        if let rcc {
            Picker("Projection", selection: .init(get: {rcc.projectionType}, set: {rt.camera?.components[RenderCameraComponent.self]?.projectionType = $0})) {
                ForEach(previewModel.availableBillboards, id: \.self) { b in
                    Text("Billboard(\(b.name))").tag(RenderCameraComponent.ProjectionType.billboard(b))
                }
                if case let .perspective(p) = rcc.projectionType {
                    Text("Perspective(\(pcc?.fieldOfViewInDegrees.formatted() ?? "-"), aspect = \(p.viewportAspect))").tag(RenderCameraComponent.ProjectionType.perspective(p))
                }
                let perspectiveAspects: [Float] = [
                    1, 1.333, 1.778,
                ]
                ForEach(perspectiveAspects, id: \.self) { aspect in
                    Text("Perspective(aspect = \(aspect.formatted()))").tag(RenderCameraComponent.ProjectionType.perspective(.init(viewportAspect: aspect)))
                }
            }
            .pickerStyle(.menu)

            if case .perspective = rcc.projectionType, let pcc {
                Slider(value: .init(get: {pcc.fieldOfViewInDegrees}, set: {rt.camera?.components[PerspectiveCameraComponent.self]?.fieldOfViewInDegrees = $0}), in: 10...180)
            }
        }
    }
}
