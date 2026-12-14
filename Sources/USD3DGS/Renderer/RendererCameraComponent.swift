import Foundation
import Metal
import Synchronization
import RealityKit
import QuartzCore

public struct RendererCameraComponent: Component, Equatable {
    /// declare stereo properties, for use by the caller on calulation of views
    public var viewFromCameras: [float4x4]
    /// declare viewport aspect, for use by the caller on calulation of views
    public var viewportAspect: Float // width / height
    /// declare texture requirements
    public var renderTargetTextureSize: SIMD2<Int>

    /// caller of the renderer should update this periodically if needed
    public var views: [View]
    public struct View: Sendable, Equatable {
        public var viewFromOrigin: simd_float4x4
        public var projectionFromView: simd_float4x4

        public init(viewFromOrigin: simd_float4x4, projectionFromView: simd_float4x4) {
            self.viewFromOrigin = viewFromOrigin
            self.projectionFromView = projectionFromView
        }
    }

    public var renderTarget: RenderTarget
    public var renderTargetTexture: LowLevelTexture? {
        get {renderTarget.texture}
        set {renderTarget.texture = newValue}
    }
    public struct RenderTarget: Hashable {
        /// automatically created by the renderer when needed
        public var texture: LowLevelTexture?

        public init(texture: LowLevelTexture? = nil) {
            self.texture = texture
        }
        public func hash(into hasher: inout Hasher) {
            if let texture {
                hasher.combine(ObjectIdentifier(texture))
            } else {
                hasher.combine(0)
            }
        }
        public static func == (lhs: borrowing RenderTarget, rhs: borrowing RenderTarget) -> Bool {
            lhs.texture === rhs.texture
        }
    }

    public init(viewFromCameras: [float4x4] = [matrix_identity_float4x4], viewportAspect: Float = 1, renderTargetTextureSize: SIMD2<Int> = .init(1024, 1024), views: [View] = [], renderTarget: RenderTarget = .init()) {
        self.viewFromCameras = viewFromCameras
        self.viewportAspect = viewportAspect
        self.renderTargetTextureSize = renderTargetTextureSize
        self.views = views
        self.renderTarget = renderTarget
    }
}
