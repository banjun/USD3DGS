import Foundation
import Metal
import Synchronization
import RealityKit
import CompositorServices
import QuartzCore

/// one of the simple renderers
@MainActor public final class PointCloudRenderer {
    private var renderThread: Thread? {didSet {oldValue?.cancel()}}

    private var realitykitContext = RealitykitContext()
    nonisolated public struct RealitykitContext {
        var entities: [Entity] = []
        struct Entity {
            var originFromEntity: simd_float4x4
            var component: CompatibleGaussianSplatResourceComponent // NOTE: underlying LowLevelBuffer is not sendable. mutating during rendering may lead to a data-race or a race-condition
        }

        var cameras: [Camera] = []
        struct Camera {
            var component: CameraComponent
        }
    }

    public struct CameraComponent: Component, Equatable {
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
            public static func == (lhs: borrowing PointCloudRenderer.CameraComponent.RenderTarget, rhs: borrowing PointCloudRenderer.CameraComponent.RenderTarget) -> Bool {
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

    nonisolated private let _viewProjectionMatrixProvider = Mutex<RendererViewProjectionMatrix.Provider?>(nil)
    public var viewProjectionMatrixProvider: RendererViewProjectionMatrix.Provider? {
        get {_viewProjectionMatrixProvider.withLock(\.self)}
        set {_viewProjectionMatrixProvider.withLock {$0 = newValue}}
    }

    nonisolated private let _gpuCommandBufferDuration = Mutex<Duration>(.zero)
    public var gpuCommandBufferDuration: Duration {
        get {_gpuCommandBufferDuration.withLock(\.self)}
        set {_gpuCommandBufferDuration.withLock {$0 = newValue}}
    }

    public init(viewProjectionMatrixProvider: RendererViewProjectionMatrix.Provider?) {
        self.viewProjectionMatrixProvider = viewProjectionMatrixProvider
    }

    public func updateRealityKitContext(scene: RealityKit.Scene) -> RealitykitContext {
        realitykitContext.entities = scene.performQuery(EntityQuery(where: .has(CompatibleGaussianSplatResourceComponent.self))).filter(\.isEnabledInHierarchy).map { e in
            RealitykitContext.Entity(originFromEntity: e.transformMatrix(relativeTo: nil),
                                     component: e.components[CompatibleGaussianSplatResourceComponent.self]!)
        }
        realitykitContext.cameras = scene.performQuery(EntityQuery(where: .has(CameraComponent.self))).filter(\.isEnabledInHierarchy).map { e in
            let oldC = e.components[CameraComponent.self]!
            var c = oldC
            defer {
                if c != oldC {
                    e.components.set(c)
                }
            }
            if c.renderTargetTexture == nil
                || c.renderTargetTexture?.descriptor.width != c.renderTargetTextureSize.x
                || c.renderTargetTexture?.descriptor.height != c.renderTargetTextureSize.y {
                NSLog("%@", "creating texture for \(e.id), c.views.count = \( c.views.count)")
                if c.views.count > 0 {
                    c.renderTargetTexture = try! LowLevelTexture(descriptor: {
                        var d = LowLevelTexture.Descriptor()
                        d.arrayLength = c.views.count
                        d.textureType = .type2DArray
                        d.pixelFormat = .rgba16Float
                        d.width = c.renderTargetTextureSize.x
                        d.height = c.renderTargetTextureSize.y
                        d.mipmapLevelCount = 1
                        d.textureUsage = [.renderTarget, .shaderRead]
                        return d
                    }())
                }
            }
            return RealitykitContext.Camera(component: c)
        }
        return realitykitContext
    }

    public func startRenderLoop(device: any MTLDevice = MTLCreateSystemDefaultDevice()!, threadQoS: QualityOfService = .default, realityKitScene: RealityKit.Scene? = nil) {
        guard let commandQueue = device.makeCommandQueue() else { return }
        commandQueue.label = "PointCloudRenderer"
        guard let renderPipelineState: any MTLRenderPipelineState = try? device.makeRenderPipelineState(descriptor: {
            let d = MTLRenderPipelineDescriptor()
            d.inputPrimitiveTopology = .triangle
            if device.supportsVertexAmplificationCount(2) {
                d.maxVertexAmplificationCount = 2
            }
            let lib = device.makeBundleDefaultLibrary()!
            d.vertexFunction = lib.makeFunction(name: "PointCloudRenderer_vertexShader")
            d.fragmentFunction = lib.makeFunction(name: "PointCloudRenderer_fragmentShader")
            d.colorAttachments[0].pixelFormat = .rgba16Float
            d.colorAttachments[0].isBlendingEnabled = true
            d.colorAttachments[0].rgbBlendOperation = .add
            d.colorAttachments[0].alphaBlendOperation = .add
            d.colorAttachments[0].sourceRGBBlendFactor = .one
            d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            d.colorAttachments[0].sourceAlphaBlendFactor = .one
            d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return d
        }()) else { return }
        renderThread = Thread { [weak self] in
            while !Thread.current.isCancelled, let self {
                autoreleasepool {
                    self.renderFrame(device: device, commandQueue: commandQueue, renderPipelineState: renderPipelineState, realityKitScene: realityKitScene)
                }
            }
        }
        renderThread?.qualityOfService = threadQoS
        renderThread?.start()
    }

    public func stopRenderLoop() {
        renderThread = nil
    }

    nonisolated private func renderFrame(device: any MTLDevice, commandQueue: any MTLCommandQueue, renderPipelineState: any MTLRenderPipelineState, realityKitScene: RealityKit.Scene?) {
        // TODO: some appropriate sleep
        Thread.sleep(forTimeInterval: 0.01)

        // MARK: - startUpdate
        var entities: [RealitykitContext.Entity] = []
        var cameraAndTextures: [(RealitykitContext.Camera, (any MTLTexture)?)] = []
        if let realityKitScene {
            (entities, cameraAndTextures)  = DispatchQueue.main.sync {
                let context = updateRealityKitContext(scene: realityKitScene)
                return (context.entities, context.cameras.map {($0, $0.component.renderTargetTexture?.read())})
            }
        }
        // MARK: - endUpdate
        // MARK: - startSubmission

        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        defer {commandBuffer.commit()}

        for (camera, texture) in cameraAndTextures {
            guard let texture else { continue }
            let views = camera.component.views
            let viewCount = views.count
            guard viewCount >= 1 else { return }

            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: {
                let d = MTLRenderPassDescriptor()
                d.renderTargetArrayLength = texture.arrayLength
                d.colorAttachments[0].texture = texture
                d.colorAttachments[0].loadAction = .clear
                d.colorAttachments[0].storeAction = .store
                d.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
                return d
            }()) else { return }
            defer {encoder.endEncoding()}

            encoder.setRenderPipelineState(renderPipelineState)

            if device.supportsVertexAmplificationCount(viewCount) {
                encoder.setVertexAmplificationCount(viewCount, viewMappings: nil)
            }

            for entity in entities {
                let bufferResource = entity.component.bufferResource

                struct VertexUniforms {
                    var originFromModel: float4x4
                    var viewFromOrigin: (float4x4, float4x4)
                    var projectionFromView: (float4x4, float4x4)
                    var circleCount: UInt32
                    var circleSegments: UInt32 = 16
                    var circleRadius: Float = 0.1
                }
                var vertexUniforms = VertexUniforms(
                    originFromModel: entity.originFromEntity,
                    viewFromOrigin: (views.first!.viewFromOrigin,
                                     views.last!.viewFromOrigin),
                    projectionFromView: (views.first!.projectionFromView,
                                         views.last!.projectionFromView),
                    circleCount: UInt32(entity.component.bufferResource.count),
                )
                encoder.setVertexBytes(&vertexUniforms, length: MemoryLayout.stride(ofValue: vertexUniforms), index: 0)

                struct FragmentUniforms {
                    var shStride: UInt32
                }
                var fragmentUniforms = FragmentUniforms(shStride: UInt32(bufferResource.sphericalHarmonics.degree + 1) * UInt32(bufferResource.sphericalHarmonics.degree + 1))
                encoder.setFragmentBytes(&fragmentUniforms, length: MemoryLayout.stride(ofValue: fragmentUniforms), index: 0)

                // set buffers ignoring scale & rotation to keep the renderer simple example
                encoder.setVertexBuffer(bufferResource.position.buffer.read(using: commandBuffer), offset: 0, index: 1)
                encoder.setFragmentBuffer(bufferResource.opacity.buffer.read(using: commandBuffer), offset: 0, index: 2)
                encoder.setFragmentBuffer(bufferResource.sphericalHarmonics.bufferDescriptor.buffer.read(using: commandBuffer), offset: 0, index: 3)

                let circleCount = Int(vertexUniforms.circleCount)
                let verticesPerCircle = 2 * (Int(vertexUniforms.circleSegments) + 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: verticesPerCircle, instanceCount: circleCount)
            }
        }

        commandBuffer.addCompletedHandler { commandBuffer in
            let start = commandBuffer.gpuStartTime
            let end = commandBuffer.gpuEndTime
            self._gpuCommandBufferDuration.withLock {$0 = Duration.seconds(end - start)}
        }

        // MARK: - endSubmission
    }
}


