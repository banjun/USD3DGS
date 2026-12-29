import SwiftUI
import RealityKit
import MetalRenderTarget

struct TexturePreview: View {
    var texture: LowLevelTexture
    var textureHeight: Float = 1
    var premultipliedAlpha: Bool = true
    var rgbGamma: Float = 2.2
    var body: some View {
        RealityView { content in
            let aspect = Float(texture.descriptor.width) / Float(texture.descriptor.height)
            let width = textureHeight / aspect

            let board = ModelEntity(mesh: .generatePlane(width: width, height: textureHeight))
            content.add(board)
            var m = try! await ShaderGraphMaterial.unlit(texture2DArray: TextureResource(from: texture), premultipliedAlpha: premultipliedAlpha, rgbGamma: rgbGamma)
            m.readsDepth = false
            m.writesDepth = false
            board.model!.materials = [m]

            let camera = Entity()
            camera.components.set(OrthographicCameraComponent())
            camera.components[OrthographicCameraComponent.self]!.scale = 0.5
//            camera.position.z = 2
            content.add(camera)
        }
    }
}
