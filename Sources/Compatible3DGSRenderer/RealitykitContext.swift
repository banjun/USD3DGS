import Foundation
import RealityKit
import MetalRenderTarget
import USD3DGS

nonisolated public struct RealitykitContext {
    var entities: [Entity] = []
    nonisolated struct Entity {
        var id: RealityKit.Entity.ID
        var originFromEntity: simd_float4x4
        var component: CompatibleGaussianSplatResourceComponent // NOTE: underlying LowLevelBuffer is not sendable. mutating during rendering may lead to a data-race or a race-condition
    }

    var textureAndCameras: [(RenderTargetComponent, Camera)] = []
    nonisolated struct Camera {
        var id: RealityKit.Entity.ID
        var views: [View]
        struct View {
            var originFromView: float4x4
            var projectionFromView: float4x4
        }
    }
}
