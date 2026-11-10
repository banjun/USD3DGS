import Foundation
import simd

public struct RendererViewProjectionMatrix: Sendable {
    public var views: [View]
    public struct View: Sendable {
        public var viewFromOrigin: simd_float4x4
        public var projectionFromView: simd_float4x4
    }

    public protocol Provider: Sendable {
        nonisolated func queryViewProjectionMatrix(at timestamp: TimeInterval) -> RendererViewProjectionMatrix
        nonisolated func run() async throws
    }
}

#if os(visionOS) || os(macOS)
import ARKit

public final class DeviceAnchorViewProjectionMatrixProvider: RendererViewProjectionMatrix.Provider {
    let arkitSession: ARKitSession
    let worldTrackingProvider: WorldTrackingProvider
    let viewProjectionMatrix: @Sendable (DeviceAnchor) -> RendererViewProjectionMatrix

    public init(arkitSession: ARKitSession, viewProjectionMatrix: @Sendable @escaping (DeviceAnchor) -> RendererViewProjectionMatrix) {
        self.arkitSession = arkitSession
        self.worldTrackingProvider = WorldTrackingProvider()
        self.viewProjectionMatrix = viewProjectionMatrix
    }

    public func run() async throws {
        try await arkitSession.run([worldTrackingProvider])
    }

    public func queryViewProjectionMatrix(at timestamp: TimeInterval) -> RendererViewProjectionMatrix {
        if let deviceAnchor = worldTrackingProvider.queryDeviceAnchor(atTimestamp: timestamp) {
            viewProjectionMatrix(deviceAnchor)
        } else {
            .init(views: [])
        }
    }
}

public extension DeviceAnchorViewProjectionMatrixProvider {
    static func visionOSSimulator(arkitSession: ARKitSession, fakeIPD: Float = 0.064, fakeShiftY: Float = -0.026, fakeShiftZ: Float = -0.021) -> Self {
        self.init(arkitSession: arkitSession) { deviceAnchor in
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
        }
    }
}
#endif
