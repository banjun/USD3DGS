import Foundation
import Metal
import Synchronization
import RealityKit
//import CompositorServices
import QuartzCore
import RendererCore
internal import USD3DGS

/// one of the simple renderers
@MainActor public final class Compatible3DGSRenderer {
    private var renderThread: Thread? {didSet {oldValue?.cancel()}}

    // same as USD3DGS.RendererCameraComponent, but use another name for co-exist with other renderers
    public struct CameraComponent: Component {
        public var value: RendererCore.RendererCameraComponent
        public init(value: RendererCore.RendererCameraComponent) {self.value = value}
    }
    // same as USD3DGS.RendererCameraComponent, but use another name for co-exist with other renderers
    public struct CameraProjectionTargetComponent: Component {
        public var value: RendererCore.CameraProjectionTargetComponent
        public init(value: RendererCore.CameraProjectionTargetComponent) {self.value = value}
    }

    private var realitykitContext = RealitykitContext()
    nonisolated public struct RealitykitContext {
        var entities: [Entity] = []
        nonisolated struct Entity {
            var id: RealityKit.Entity.ID
            var originFromEntity: simd_float4x4
            var component: CompatibleGaussianSplatResourceComponent // NOTE: underlying LowLevelBuffer is not sendable. mutating during rendering may lead to a data-race or a race-condition
        }

        var cameras: [Camera] = []
        nonisolated struct Camera {
            var id: RealityKit.Entity.ID
            var component: RendererCameraComponent
        }
    }

    /// frontToBack is faster, because early cut for almost opaque value, reducing overdraw around 30%
    nonisolated let sortOrder: Order
    public enum Order: Sendable {
        case backToFront
#if !targetEnvironment(simulator)
        case frontToBack
#endif
    }
    var blending: RendererCameraComponent.RenderingTargetComponent.Blending {
        switch sortOrder {
        case .backToFront: .preMultiplied
#if !targetEnvironment(simulator)
        case .frontToBack: .preMultipliedFrontToBack
#endif
        }
    }

    nonisolated private let _gpuCommandBufferDuration = Mutex<Duration>(.zero)
    public var gpuCommandBufferDuration: Duration {
        get {_gpuCommandBufferDuration.withLock(\.self)}
        set {_gpuCommandBufferDuration.withLock {$0 = newValue}}
    }

    // should match with metal file
    struct VertexUniforms {
        var worldFromModel: float4x4
        var shStride: UInt16
        var projection: (matrix_float4x4, matrix_float4x4)
        var viewFromWorld: (matrix_float4x4, matrix_float4x4)
        var viewFromModel: (matrix_float4x4, matrix_float4x4)
        var modelFromView: (matrix_float4x4, matrix_float4x4)
        var renderingOptions: UInt32
        var cutoffAlpha: Float
        var isLinear: Bool
    }
    nonisolated let _fragmentUniforms: Mutex<FragmentUniforms> = .init(.init(cutoffAlpha: 0.001, sharpen: 0.99))
    public var fragmentUniforms: FragmentUniforms {
        get {_fragmentUniforms.withLock {$0}}
        set {_fragmentUniforms.withLock {$0 = newValue}}
    }
    // should match with metal file
    public struct FragmentUniforms: Hashable, Sendable {
        public var cutoffAlpha: Float // = 0 ~ 0.005;
        public var sharpen: Float // = 0.85 ~ 1;
    }

    nonisolated let _renderingOptions: Mutex<RenderingOptions> = .init(.all)
    public var renderingOptions: RenderingOptions {
        get {_renderingOptions.withLock {$0}}
        set {_renderingOptions.withLock {$0 = newValue}}
    }
    public struct RenderingOptions: OptionSet, Hashable, Sendable {
        public var rawValue: UInt32
        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }
        public static let sh0 = Self(rawValue: 1 << 0)
        public static let sh1 = Self(rawValue: 1 << 1)
        public static let sh2 = Self(rawValue: 1 << 2)
        public static let sh3 = Self(rawValue: 1 << 3)
        public static let all: RenderingOptions = [.sh0, .sh1, .sh2, .sh3]
    }

    nonisolated let _maxSplatsPerEntity: Mutex<Int> = .init(10_000)
    public var maxSplatsPerEntity: Int {
        get {_maxSplatsPerEntity.withLock {$0}}
        set {_maxSplatsPerEntity.withLock {$0 = newValue}}
    }

    nonisolated let _minimumSortTimeInterval: Mutex<TimeInterval> = .init(10)
    public var minimumSortTimeInterval: TimeInterval {
        get {_minimumSortTimeInterval.withLock {$0}}
        set {_minimumSortTimeInterval.withLock {$0 = newValue}}
    }
    nonisolated let _minimumSortAngleDot: Mutex<Float> = .init(cos(.pi / 32))
    public var minimumSortAngleDot: Float {
        get {_minimumSortAngleDot.withLock {$0}}
        set {_minimumSortAngleDot.withLock {$0 = newValue}}
    }

    struct ThreadLocalCache {
        /// entity×view dependent cache values
        var values: [Key: Value] = [:]
        struct Key: Hashable {
            var entityID: RealityKit.Entity.ID
            var cameraID: RealityKit.Entity.ID
        }
        struct Value {
            var lastUsed: Date = .distantPast

            var importanceOrderedIndices: [UInt32] = []
            var sortedIndices: LowLevelBuffer?
            var sorter: CPURadixSorter?
            var lastSorted: (date: Date, viewFromModel: simd_float4x4, indices: [UInt32]) = (.distantPast, .init(diagonal: .one), [])
            var minimumSortTimeInterval: TimeInterval? // for nil, use renderer setting
            var minimumSortAngleDot: Float? // for nil, use renderer setting

            var sigmaModelBuffer: LowLevelBuffer?
            var needsUpdateSigmaWorldBuffer: Bool = true
        }
    }

    public init(sortOrder: Order? = nil) {
        self.sortOrder = sortOrder ?? {
#if !targetEnvironment(simulator)
            .frontToBack
#else
            .backToFront
#endif
        }()
    }

    public func updateRealityKitContext(scene: RealityKit.Scene) -> RealitykitContext {
        realitykitContext.entities = scene.performQuery(EntityQuery(where: .has(CompatibleGaussianSplatResourceComponent.self))).filter(\.isEnabledInHierarchy).map { e in
            RealitykitContext.Entity(id: e.id,
                                     originFromEntity: e.transformMatrix(relativeTo: nil),
                                     component: e.components[CompatibleGaussianSplatResourceComponent.self]!,
            )
        }
        realitykitContext.cameras = scene.performQuery(EntityQuery(where: .has(CameraComponent.self))).filter(\.isEnabledInHierarchy).map { e in
            let oldC = e.components[CameraComponent.self]!.value
            var c = oldC
            defer {
                if c != oldC {
                    e.components.set(CameraComponent(value: c))
                }
            }
            if c.renderTargetTexture == nil
                || c.renderTargetTexture?.descriptor.width != c.renderTargetTextureSize.x
                || c.renderTargetTexture?.descriptor.height != c.renderTargetTextureSize.y {
                NSLog("%@", "creating texture for \(e.id), c.views.count = \(c.views.count)")
                if c.views.count > 0 {
                    let renderTargetTexture = try! LowLevelTexture(descriptor: {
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
                    c.renderTargetTexture = renderTargetTexture
                    c.renderTarget.renderPipelineState = {
                        let d = MTLRenderPipelineDescriptor()
                        d.inputPrimitiveTopology = .triangle
                        let device = MTLCreateSystemDefaultDevice()!
                        if device.supportsVertexAmplificationCount(2) {
                            d.maxVertexAmplificationCount = 2
                        }
                        let lib = device.makeBundleDefaultLibrary()!
                        let fcs = {
                            let fcs = MTLFunctionConstantValues()
                            var isBackToFront = sortOrder == .backToFront
                            fcs.setConstantValue(&isBackToFront, type: .bool, withName: "isBackToFront")
                            var supports_render_target_array_index = true
#if targetEnvironment(simulator)
                            supports_render_target_array_index = false
#endif
                            fcs.setConstantValue(&supports_render_target_array_index, type: .bool, withName: "supports_render_target_array_index")
                            return fcs
                        }()
                        d.vertexFunction = try! lib.makeFunction(name: "Compatible3DGSRenderer_vertexShader", constantValues: fcs)
#if targetEnvironment(simulator)
                        d.fragmentFunction = try! lib.makeFunction(name: "Compatible3DGSRenderer_fragmentShaderSim", constantValues: fcs)
#else
                        d.fragmentFunction = try! lib.makeFunction(name: "Compatible3DGSRenderer_fragmentShaderDevice", constantValues: fcs)
#endif
                        d.colorAttachments[0].pixelFormat = renderTargetTexture.descriptor.pixelFormat
                        switch blending {
                        case .over:
                            d.colorAttachments[0].isBlendingEnabled = true
                            d.colorAttachments[0].rgbBlendOperation = .add
                            d.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                            d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                            d.colorAttachments[0].alphaBlendOperation = .add
                            d.colorAttachments[0].sourceAlphaBlendFactor = .one
                            d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                        case .preMultiplied:
                            d.colorAttachments[0].isBlendingEnabled = true
                            d.colorAttachments[0].rgbBlendOperation = .add
                            d.colorAttachments[0].sourceRGBBlendFactor = .one
                            d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                            d.colorAttachments[0].alphaBlendOperation = .add
                            d.colorAttachments[0].sourceAlphaBlendFactor = .one
                            d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
#if !targetEnvironment(simulator)
                        case .preMultipliedFrontToBack:
                            // Simulator: Error Domain=CompilerError Code=2 "reading from a rendertarget is not supported
                            // related to the [[color(0)]] arg at the fragment shader
                            d.colorAttachments[0].isBlendingEnabled = true
                            d.colorAttachments[0].rgbBlendOperation = .add
                            d.colorAttachments[0].sourceRGBBlendFactor = .oneMinusDestinationAlpha
                            d.colorAttachments[0].destinationRGBBlendFactor = .one
                            d.colorAttachments[0].alphaBlendOperation = .add
                            d.colorAttachments[0].sourceAlphaBlendFactor = .oneMinusDestinationAlpha
                            d.colorAttachments[0].destinationAlphaBlendFactor = .one
#endif
                        }
                        // -
                        d.depthAttachmentPixelFormat = .invalid
                        return try! device.makeRenderPipelineState(descriptor: d)
                    }()
                }
            }
            return RealitykitContext.Camera(id: e.id, component: c)
        }
        return realitykitContext
    }

    public func startRenderLoop(device: any MTLDevice = MTLCreateSystemDefaultDevice()!, threadQoS: QualityOfService = .default, realityKitScene: RealityKit.Scene? = nil) {
        guard let commandQueue = device.makeCommandQueue() else { return }
        commandQueue.label = "Compatible3DGSRenderer"
        renderThread = Thread { [weak self] in
            var threadLocalCache = ThreadLocalCache()
            while !Thread.current.isCancelled, let self {
                autoreleasepool {
                    self.renderFrame(device: device, commandQueue: commandQueue, realityKitScene: realityKitScene, threadLocalCache: &threadLocalCache)
                }
            }
        }
        renderThread?.name = commandQueue.label
        renderThread?.qualityOfService = threadQoS
        renderThread?.start()
    }

    public func stopRenderLoop() {
        renderThread = nil
    }

    nonisolated private func renderFrame(device: any MTLDevice, commandQueue: any MTLCommandQueue, realityKitScene: RealityKit.Scene?, threadLocalCache: inout ThreadLocalCache) {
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

        let maxSplatsPerEntity = _maxSplatsPerEntity.withLock {$0}
        let minimumSortTimeInterval = _minimumSortTimeInterval.withLock {$0}
        let minimumSortAngleDot = _minimumSortAngleDot.withLock {$0}

        for (camera, texture) in cameraAndTextures {
            guard let texture else { continue }
            let views = camera.component.views
            let viewCount = views.count
            guard viewCount >= 1 else { continue }
            guard let renderPipelineState = camera.component.renderTarget.renderPipelineState else { continue }
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: {
                let d = MTLRenderPassDescriptor()
#if !targetEnvironment(simulator)
                d.renderTargetArrayLength = texture.arrayLength
#endif
                d.colorAttachments[0].texture = texture
                d.colorAttachments[0].loadAction = .clear
                d.colorAttachments[0].storeAction = .store
                d.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
                return d
            }()) else { continue }
            defer {encoder.endEncoding()}

            var vertexUniforms = VertexUniforms(
                worldFromModel: .init(diagonal: .one), // fill for each entity
                shStride: 16, // should be taken from GaussianSplatBuffersComponent
                projection: (views.first!.projectionFromView,
                             views.last!.projectionFromView),
                viewFromWorld: (views.first!.viewFromOrigin,
                                views.last!.viewFromOrigin),
                viewFromModel: (.init(diagonal: .one), // fill for each entity
                                .init(diagonal: .one)), // fill for each entity
                modelFromView: (.init(diagonal: .one), // fill for each entity
                                .init(diagonal: .one)), // fill for each entity
                renderingOptions: _renderingOptions.withLock {$0}.rawValue,
                cutoffAlpha: 0,
                isLinear: true, // fill for each entity
            )
            var fragmentUniforms = _fragmentUniforms.withLock {$0}

            // cleanup thread local cache, based on last access
            let now = Date()
            defer {
                threadLocalCache.values.filter {now.timeIntervalSince($1.lastUsed) > 1}.keys.forEach {
                    threadLocalCache.values.removeValue(forKey: $0)
                }
            }

            for entity in entities {
                var cache = threadLocalCache.values[.init(entityID: entity.id, cameraID: camera.id)] ?? .init()
                cache.lastUsed = Date()
                defer {threadLocalCache.values[.init(entityID: entity.id, cameraID: camera.id)] = cache}

                let bufferResource = entity.component.bufferResource
                let allSplatCount = entity.component.bufferResource.count
                let splatCount = min(allSplatCount, maxSplatsPerEntity)

                let worldFromModel = entity.originFromEntity
                vertexUniforms.worldFromModel = worldFromModel
                let modelFromWorld = worldFromModel.inverse
                vertexUniforms.viewFromModel = (vertexUniforms.viewFromWorld.0 * worldFromModel,
                                                vertexUniforms.viewFromWorld.1 * worldFromModel)
                vertexUniforms.modelFromView = (modelFromWorld * vertexUniforms.viewFromWorld.0.inverse,
                                          modelFromWorld * vertexUniforms.viewFromWorld.1.inverse)
                let viewFromModel = vertexUniforms.viewFromModel.0

                vertexUniforms.shStride = UInt16(bufferResource.sphericalHarmonics.degree + 1) * UInt16(bufferResource.sphericalHarmonics.degree + 1)
                vertexUniforms.cutoffAlpha = _fragmentUniforms.withLock {$0}.cutoffAlpha
                vertexUniforms.isLinear = entity.component.isLinear

                // filter by importance
                if cache.importanceOrderedIndices.count != UInt32(allSplatCount) {
                    cache.importanceOrderedIndices = Array(0..<UInt32(allSplatCount))
                    bufferResource.opacity.buffer.withUnsafeBytes {
                        let opacityBuffer = $0.assumingMemoryBound(to: Float.self)
                        cache.importanceOrderedIndices.sort {opacityBuffer[Int($0)] > opacityBuffer[Int($1)]}
                    }
                }
                let splatIndices = Array(cache.importanceOrderedIndices.prefix(Int(splatCount)))

                // MARK: - Sort
                let indicesCapacity = (MemoryLayout<UInt32>.stride * splatCount + 15) & ~15
                if (cache.sortedIndices?.descriptor.capacity ?? 0) < indicesCapacity {
                    cache.sortedIndices = try! LowLevelBuffer(descriptor: .init(capacity: indicesCapacity))
                }

                let now = Date()
                let dotDistance = min(dot(normalize(cache.lastSorted.viewFromModel * SIMD4<Float>(0, 0, 1, 0)),
                                          normalize(viewFromModel * SIMD4<Float>(0, 0, 1, 0))),
                                      dot(normalize(cache.lastSorted.viewFromModel * SIMD4<Float>(0, 1, 0, 0)),
                                          normalize(viewFromModel * SIMD4<Float>(0, 1, 0, 0))))
                // NSLog("%@", "dotDistance = \(dotDistance)")
                if now.timeIntervalSince(cache.lastSorted.date) >= (cache.minimumSortTimeInterval ?? minimumSortTimeInterval) ||
                    dotDistance <= (cache.minimumSortAngleDot ?? minimumSortAngleDot) ||
                    cache.lastSorted.indices != splatIndices {
                    cache.lastSorted = (now, viewFromModel, splatIndices)

                    // sort partial indices
                    if cache.sorter?.capacity != Int(splatCount) {
                        cache.sorter = CPURadixSorter(capacity: Int(splatCount), order: {
                            switch sortOrder {
                            case .backToFront: .backToFront
    #if !targetEnvironment(simulator)
                            case .frontToBack: .frontToBack
    #endif
                            }
                        }())
                    }
                    bufferResource.position.buffer.withUnsafeBytes { p in
                        cache.sortedIndices?.withUnsafeMutableBytes { s in
                            splatIndices.withUnsafeBufferPointer { i in
                                cache.sorter?.sort(indices: i, posPtr: p.assumingMemoryBound(to: Float.self), viewFromModel: viewFromModel, outPtr: s.assumingMemoryBound(to: UInt32.self))
                            }
                        }
                    }
                }

                // MARK: - Sigma (RSStRt)
                let sigmaModelBufferCapacity = Int(MemoryLayout<float3x3>.stride * Int(allSplatCount) + 15) & ~15
                if (cache.sigmaModelBuffer?.descriptor.capacity ?? 0) < sigmaModelBufferCapacity {
                    cache.sigmaModelBuffer = try! LowLevelBuffer(descriptor: .init(capacity: sigmaModelBufferCapacity))
                }
                if cache.needsUpdateSigmaWorldBuffer {
                    cache.needsUpdateSigmaWorldBuffer = false
                    bufferResource.scale.buffer.withUnsafeBytes {
                        let scales = $0.assumingMemoryBound(to: Float.self)
                        bufferResource.rotation.buffer.withUnsafeBytes {
                            let rotations = $0.assumingMemoryBound(to: Float.self)
                            //                            cache.sortedIndices?.withUnsafeBytes {
                            //                                let sortedIndices = $0.assumingMemoryBound(to: UInt32.self)
                            cache.sigmaModelBuffer!.withUnsafeMutableBytes {
                                let sigmaModels = $0.assumingMemoryBound(to: float3x3.self)
                                for i in 0..<allSplatCount {
                                    let si = i
                                    let q = simd_quatf(ix: rotations[si * 4 + 1], iy: rotations[si * 4 + 2], iz: rotations[si * 4 + 3], r: rotations[si * 4 + 0]).normalized // PLY: rot = (w, x, y, z)
                                    let r = float3x3(q)
                                    let s: float3x3
                                    if vertexUniforms.isLinear {
                                        s = float3x3(diagonal: [scales[si * 3 + 0], scales[si * 3 + 1], scales[si * 3 + 2]])
                                    } else {
                                        s = float3x3(diagonal: exp([scales[si * 3 + 0], scales[si * 3 + 1], scales[si * 3 + 2]]))
                                    }
                                    sigmaModels[i] = r * s * s * r.transpose // Sigma = SigmaModel, as R and S is in Model space
                                }
                            }
//                            }
                        }
                    }
                }

                // MARK: - Bind
                encoder.setRenderPipelineState(renderPipelineState)
    #if !targetEnvironment(simulator)
                if device.supportsVertexAmplificationCount(viewCount) {
                    // Simulator emits: invalid usage because device does not support vertex amplification.
                    encoder.setVertexAmplificationCount(viewCount, viewMappings: nil)
                }
    #endif
                encoder.setVertexBytes(&vertexUniforms, length: MemoryLayout.stride(ofValue: vertexUniforms), index: 0)
                encoder.setVertexBuffer(bufferResource.position.buffer.read(using: commandBuffer), offset: 0, index: 1)
                encoder.setVertexBuffer(cache.sigmaModelBuffer!.read(using: commandBuffer), offset: 0, index: 2)
                encoder.setVertexBuffer(bufferResource.sphericalHarmonics.bufferDescriptor.buffer.read(using: commandBuffer), offset: 0, index: 3)
                encoder.setVertexBuffer(bufferResource.opacity.buffer.read(using: commandBuffer), offset: 0, index: 4)
                encoder.setVertexBuffer(cache.sortedIndices!.read(using: commandBuffer), offset: 0, index: 5)
                encoder.setFragmentBytes(&fragmentUniforms, length: MemoryLayout.stride(ofValue: fragmentUniforms), index: 0)

                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: splatCount)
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


