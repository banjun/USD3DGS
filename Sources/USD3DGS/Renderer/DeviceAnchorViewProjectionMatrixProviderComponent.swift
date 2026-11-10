import RealityKit
import ARKit

#if os(visionOS) || os(macOS)
public struct DeviceAnchorViewProjectionMatrixProviderComponent: Component {
    public var provider: (DeviceAnchor) -> RendererViewProjectionMatrix
    public static func visionOSSimulator(fakeIPD: Float = 0.064, fakeShiftY: Float = -0.026, fakeShiftZ: Float = -0.021) -> Self {
        self.init(provider: { deviceAnchor -> RendererViewProjectionMatrix in
            var left = deviceAnchor.originFromAnchorTransform
            left.columns.3.x -= fakeIPD / 2
            left.columns.3.y += fakeShiftY
            left.columns.3.z += fakeShiftZ
            var right = left
            right.columns.3.x += fakeIPD

            let fakeProjection = simd_float4x4(
                SIMD4<Float>(1, 0, 0, 0),
                SIMD4<Float>(0, 1.78, 0, 0),
                SIMD4<Float>(0, 0, 0, -1),
                SIMD4<Float>(0, 0, 0.097, 0),
            )

            return .init(views: [
                .init(viewFromOrigin: left.inverse, projectionFromView: fakeProjection),
                .init(viewFromOrigin: right.inverse, projectionFromView: fakeProjection)
            ])
        })
    }
}
#endif
