import SwiftUI

struct RendererPicker: View {
    @Environment(PreviewModel.self) private var previewModel
    var rt: PreviewModel.RenderTarget
    var body: some View {
        var rt = rt // use observable mutable accessors
        Menu("Renderer: \(rt.renderer.map {previewModel.rendererName($0)} ?? "-")") {
            ForEach(previewModel.availableRenderers.enumerated(), id: \.offset) { _, r in
                Button {rt.renderer = r} label: {
                    let name = previewModel.rendererName(r)
                    if rt.renderer === r {
                        Label(name, systemImage: "checkmark")
                            .labelStyle(.titleAndIcon)
                    } else {
                        Text(name)
                    }
                }
            }
        }
    }
}
