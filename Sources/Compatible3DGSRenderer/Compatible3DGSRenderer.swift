import Foundation
import MetalRenderTarget
import Metal
import Synchronization
import RealityKit
import QuartzCore
import USD3DGS

/// one of the simple renderers
@MainActor public final class Compatible3DGSRenderer {
    private var renderThread: Thread? {didSet {oldValue?.cancel()}}
    fileprivate let renderThreadSemaphore = DispatchSemaphore(value: 0)
    private var realitykitContext = RealitykitContext()

    public init() {
    }

    /// frontToBack is faster, because early cut for almost opaque value, reducing overdraw around 30%
    /// Because this is used in shader function constant, runtime change is not yet supported (requires shader compilation, and the caller should re-init renderer with init)
    nonisolated let _sortOrder: Mutex<Order> = .init(.default)
    public enum Order: Sendable {
        case backToFront
#if !targetEnvironment(simulator)
        case frontToBack
        static let `default`: Order = .frontToBack
#else
        static let `default`: Order = .backToFront
#endif
    }
    nonisolated let _fragmentUniforms: Mutex<FragmentUniforms> = .init(.init(cutoffAlpha: 0.001, sharpen: 0.99))
    public var fragmentUniforms: FragmentUniforms {
        get {_fragmentUniforms.withLock {$0}}
        set {_fragmentUniforms.withLock {$0 = newValue}}
    }

    nonisolated let _renderingOptions: Mutex<RenderingOptions> = .init(.all)
    public var renderingOptions: RenderingOptions {
        get {_renderingOptions.withLock {$0}}
        set {_renderingOptions.withLock {$0 = newValue}}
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

    nonisolated private let _metrics = Mutex(Metrics())
    public var metrics: Metrics {
        get {_metrics.withLock {$0}}
        set {_metrics.withLock {$0 = newValue}}
    }
    public struct Metrics: Hashable, Sendable {
        public var cpuRenderFrameDuration: Duration = .zero
        public var gpuCommandBufferDuration: Duration = .zero
        public var fps: Float = 0
        public var recentRenderTimes: [TimeInterval] = .init(repeating: 0, count: 100)
        var recentRenderTimesIndex = 0
        mutating func noteRenderTime() {
            let a = recentRenderTimesIndex
            let b = (a + 1) % recentRenderTimes.count
            recentRenderTimes[a] = Date().timeIntervalSince1970
            recentRenderTimesIndex = b
            fps = Float(recentRenderTimes.count) / Float(recentRenderTimes[a] - recentRenderTimes[b])
        }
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
#if DEBUG
            var sorter: CPUVDSPSorter? // vDSP is faster on debug build
#else
            var sorter: CPURadixSorter? // radix is faster on release build
#endif
            var lastSorted: (date: Date, viewFromModel: simd_float4x4, indices: [UInt32].SubSequence) = (.distantPast, .init(diagonal: .one), [])
            var minimumSortTimeInterval: TimeInterval? // for nil, use renderer setting
            var minimumSortAngleDot: Float? // for nil, use renderer setting

            var sigmaModelBuffer: LowLevelBuffer?
            var needsUpdateSigmaWorldBuffer: Bool = true
        }

        var pipelineValues: [PipelineKey: PipelineValue] = [:]
        struct PipelineKey: Hashable {
            var fcs: FCSParam
            struct FCSParam: Hashable {var isBackToFront: Bool}
            var pixelFormat: MTLPixelFormat
            var blending: MetalRenderTarget.RenderingTargetComponent.Blending
        }
        struct PipelineValue {
            var lastUsed: Date = .distantPast

            var pso: any MTLRenderPipelineState
        }

        var textureValues: [TextureKey: any MTLTexture] = [:]
        typealias TextureKey = ObjectIdentifier
    }

    public func startRenderLoop(device: any MTLDevice = MTLCreateSystemDefaultDevice()!, threadQoS: QualityOfService = .default, realityKitScene: RealityKit.Scene) {
        guard let commandQueue = device.makeCommandQueue() else { return }
        commandQueue.label = "Compatible3DGSRenderer"
        renderThread = Thread { [weak self] in
            var threadLocalCache = ThreadLocalCache()
            while !Thread.current.isCancelled, let self {
                autoreleasepool {
                    renderThreadSemaphore.wait()
                    self.renderFrame(commandQueue: commandQueue, realityKitScene: realityKitScene, threadLocalCache: &threadLocalCache, realitykitContext: nil)
                }
            }
        }
        renderThread?.name = commandQueue.label
        renderThread?.qualityOfService = threadQoS
        renderThread?.start()
        RenderingSystem.registerSystem()
    }

    public func stopRenderLoop() {
        renderThread = nil
    }

    nonisolated func functionConstantValues(isBackToFront: Bool) -> MTLFunctionConstantValues {
        let fcs = MTLFunctionConstantValues()
        var isBackToFront = isBackToFront
        fcs.setConstantValue(&isBackToFront, type: .bool, withName: "isBackToFront")
        var supports_render_target_array_index = true
#if targetEnvironment(simulator)
        supports_render_target_array_index = false
#endif
        fcs.setConstantValue(&supports_render_target_array_index, type: .bool, withName: "supports_render_target_array_index")
        return fcs
    }
    nonisolated func loadShaders(device: any MTLDevice, fcs: MTLFunctionConstantValues) throws -> (vertex: any MTLFunction, fragment: any MTLFunction) {
        let lib = device.makeBundleDefaultLibrary()!
        let vertex = try lib.makeFunction(name: "Compatible3DGSRenderer_vertexShader", constantValues: fcs)
#if targetEnvironment(simulator)
        let fragment = try! lib.makeFunction(name: "Compatible3DGSRenderer_fragmentShaderSim", constantValues: fcs)
#else
        let fragment = try lib.makeFunction(name: "Compatible3DGSRenderer_fragmentShaderDevice", constantValues: fcs)
#endif
        return (vertex, fragment)
    }

    /// might be heavy call, should be cached with the key
    nonisolated func makeRenderPipelineState(device: any MTLDevice, key: ThreadLocalCache.PipelineKey) -> any MTLRenderPipelineState {
        makeRenderPipelineState(device: device, pixelFormat: key.pixelFormat, fcs: functionConstantValues(isBackToFront: key.fcs.isBackToFront), blending: key.blending)
    }
    /// might be heavy call, should be cached with the key
    nonisolated func makeRenderPipelineState(device: any MTLDevice, pixelFormat: MTLPixelFormat, fcs: MTLFunctionConstantValues, blending: RenderingTargetComponent.Blending) -> any MTLRenderPipelineState {
        let (vertex, fragment) = try! loadShaders(device: device, fcs: fcs)
        return try! device.makeRenderPipelineState(vertexFunction: vertex, fragmentFunction: fragment, pixelFormat: pixelFormat, blending: blending)
    }

    /// should be light call and can be called on every texture on every frame
    nonisolated func makeRenderPassDescriptor(_ texture: any MTLTexture) -> MTLRenderPassDescriptor {
        let d = MTLRenderPassDescriptor()
#if !targetEnvironment(simulator)
        d.renderTargetArrayLength = texture.arrayLength
#endif
        d.colorAttachments[0].texture = texture
        d.colorAttachments[0].loadAction = .clear
        d.colorAttachments[0].storeAction = .store
        d.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
        return d
    }

    public func updateRealityKitContext(scene: RealityKit.Scene, entities: [Entity]? = nil, renderTargets: [RenderTargetComponent]? = nil, originFromDeviceTransform: float4x4? = nil) -> RealitykitContext {
        realitykitContext.entities = (entities ?? scene.performQuery(EntityQuery(where: .has(CompatibleGaussianSplatResourceComponent.self))).filter(\.isEnabledInHierarchy)).map { e in
            RealitykitContext.Entity(id: e.id,
                                     originFromEntity: e.transformMatrix(relativeTo: nil),
                                     component: e.components[CompatibleGaussianSplatResourceComponent.self]!,
            )
        }

        let renderTargets = renderTargets ?? scene.performQuery(.init(where: .has(RenderTargetComponent.self)))
            .filter(\.isEnabledInHierarchy)
            .map {$0.components[RenderTargetComponent.self]!}
            .filter {$0.renderer.value === self}

        realitykitContext.textureAndCameras = renderTargets.compactMap { target in
            guard let camera = target.camera, camera.isEnabledInHierarchy else { return nil }
            let originFromCamera = camera.transformMatrix(relativeTo: nil)
            guard let rcc = camera.components[RenderCameraComponent.self] else { return nil }
            let views = rcc.cameraFromViews.map {originFromCamera * $0}
            let projections = target.projections(originFromCamera: originFromCamera)
            return (target, .init(id: camera.id, views: zip(views, projections).map {.init(originFromView: $0, projectionFromView: $1)}))
        }

        return realitykitContext
    }

    nonisolated private func renderFrame(commandQueue: any MTLCommandQueue, realityKitScene: RealityKit.Scene, threadLocalCache: inout ThreadLocalCache, realitykitContext: RealitykitContext?) {
        // TODO: some appropriate sleep
        //Thread.sleep(forTimeInterval: 0.010)
        let now = Date()
        defer {_metrics.withLock {$0.cpuRenderFrameDuration = Duration.seconds(Date().timeIntervalSince(now))}}

        // cleanup thread local cache, based on last access
        defer {
            threadLocalCache.values.filter {now.timeIntervalSince($1.lastUsed) > 1}.keys.forEach {
                threadLocalCache.values.removeValue(forKey: $0)
            }
            threadLocalCache.pipelineValues.filter {now.timeIntervalSince($1.lastUsed) > 1}.keys.forEach {
                threadLocalCache.pipelineValues.removeValue(forKey: $0)
            }
        }

        let sortOrder = _sortOrder.withLock {$0}
        let blending: RenderingTargetComponent.Blending = switch sortOrder {
        case .backToFront: .preMultiplied
#if !targetEnvironment(simulator)
        case .frontToBack: .preMultipliedFrontToBack
#endif
        }
        let maxSplatsPerEntity = _maxSplatsPerEntity.withLock {$0}
        let minimumSortTimeInterval = _minimumSortTimeInterval.withLock {$0}
        let minimumSortAngleDot = _minimumSortAngleDot.withLock {$0}
        var fragmentUniforms = _fragmentUniforms.withLock {$0}
        let renderingOptions = _renderingOptions.withLock {$0}.rawValue

        // MARK: - startUpdate
        let signpostUpdate = signposter.beginInterval("updateRealityKitContext")
        let realitykitContext = realitykitContext ?? DispatchQueue.main.sync {
            // do any MainActor isolated tasks
            updateRealityKitContext(scene: realityKitScene)
        }
        signposter.endInterval("updateRealityKitContext", signpostUpdate)
        // MARK: - endUpdate
        // MARK: - startSubmission
        let signpostSubmission = signposter.beginInterval("startSubmission/completed")
        let device = commandQueue.device
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        defer {commandBuffer.commit()}
        commandBuffer.addCompletedHandler { commandBuffer in
            signposter.endInterval("startSubmission/completed", signpostSubmission)
            let start = commandBuffer.gpuStartTime
            let end = commandBuffer.gpuEndTime
            self._metrics.withLock {
                $0.gpuCommandBufferDuration = Duration.seconds(end - start)
                $0.noteRenderTime()
            }
        }
        var vertexUniforms = VertexUniforms(
            worldFromModel: .init(diagonal: .one), // fill for each entity
            shStride: 16, // fill for each entity (should be taken from GaussianSplatBuffersComponent)
            projection: (matrix_identity_float4x4, matrix_identity_float4x4), // fill for each (camera, texture)
            viewFromWorld: (matrix_identity_float4x4, matrix_identity_float4x4), // fill for each (camera, texture)
            viewFromModel: (.init(diagonal: .one), .init(diagonal: .one)), // fill for each entity
            modelFromView: (.init(diagonal: .one), .init(diagonal: .one)), // fill for each entity
            renderingOptions: renderingOptions,
            cutoffAlpha: fragmentUniforms.cutoffAlpha,
            isLinear: true, // fill for each entity
        )

        for (target, camera) in realitykitContext.textureAndCameras {
            // possibly performant way:
//            let cachedTexture = threadLocalCache.textureValues[ObjectIdentifier(target.texture)]
//            let texture: any MTLTexture
//            if let cachedTexture { texture = cachedTexture } else {
//                threadLocalCache.textureValues[ObjectIdentifier(target.texture)] = DispatchQueue.main.sync {target.texture.read()}
//                texture = threadLocalCache.textureValues[ObjectIdentifier(target.texture)]!
//            }
            // stable way:
            nonisolated(unsafe) let b = commandBuffer
            let texture = DispatchQueue.main.sync {target.texture.replace(using: b)}

            let views = camera.views
            let viewCount = views.count
            guard viewCount >= 1 else { continue }
            let pipelineKey = ThreadLocalCache.PipelineKey(fcs: .init(isBackToFront: sortOrder == .backToFront), pixelFormat: texture.pixelFormat, blending: blending)
            var pipelineValue = threadLocalCache.pipelineValues[pipelineKey] ?? .init(pso: makeRenderPipelineState(device: device, key: pipelineKey))
            pipelineValue.lastUsed = now
            defer {threadLocalCache.pipelineValues[pipelineKey] = pipelineValue}
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: makeRenderPassDescriptor(texture)) else { continue }
            defer {encoder.endEncoding()}
            encoder.setRenderPipelineState(pipelineValue.pso)
            vertexUniforms.viewFromWorld = (views.first!.originFromView.inverse,
                                            views.last!.originFromView.inverse)
            vertexUniforms.projection = (views.first!.projectionFromView,
                                         views.last!.projectionFromView)
            render(using: commandBuffer, in: encoder, entities: realitykitContext.entities, camera: camera, vertexUniforms: &vertexUniforms, fragmentUniforms: &fragmentUniforms, threadLocalCache: &threadLocalCache, maxSplatsPerEntity: maxSplatsPerEntity, minimumSortAngleDot: minimumSortAngleDot, minimumSortTimeInterval: minimumSortTimeInterval, sortOrder: sortOrder)
        }
    }

    nonisolated private func render(using commandBuffer: any MTLCommandBuffer, in encoder: any MTLRenderCommandEncoder, entities: [RealitykitContext.Entity], camera: RealitykitContext.Camera, vertexUniforms: inout VertexUniforms, fragmentUniforms: inout FragmentUniforms, threadLocalCache: inout ThreadLocalCache, maxSplatsPerEntity: Int, minimumSortAngleDot: Float, minimumSortTimeInterval: TimeInterval, sortOrder: Order) {
        for entity in entities {
            let cacheKey = ThreadLocalCache.Key(entityID: entity.id, cameraID: camera.id)
            var cache = threadLocalCache.values[cacheKey] ?? .init()
            defer {threadLocalCache.values[cacheKey] = cache}
            render(using: commandBuffer, in: encoder, entity: entity, vertexUniforms: &vertexUniforms, fragmentUniforms: &fragmentUniforms, viewCount: camera.views.count, cache: &cache, maxSplatsPerEntity: maxSplatsPerEntity, minimumSortAngleDot: minimumSortAngleDot, minimumSortTimeInterval: minimumSortTimeInterval, sortOrder: sortOrder)
        }
    }

    nonisolated private func render(using commandBuffer: any MTLCommandBuffer, in encoder: any MTLRenderCommandEncoder, entity: RealitykitContext.Entity, vertexUniforms: inout VertexUniforms, fragmentUniforms: inout FragmentUniforms, viewCount: Int, cache: inout ThreadLocalCache.Value, maxSplatsPerEntity: Int, minimumSortAngleDot: Float, minimumSortTimeInterval: TimeInterval, sortOrder: Order) {
        cache.lastUsed = Date()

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
        vertexUniforms.isLinear = entity.component.isLinear

        // filter by importance
        if cache.importanceOrderedIndices.count != UInt32(allSplatCount) {
            cache.importanceOrderedIndices = Array(0..<UInt32(allSplatCount))
            bufferResource.opacity.buffer.withUnsafeBytes {
                let opacityBuffer = $0.assumingMemoryBound(to: Float.self)
                cache.importanceOrderedIndices.sort {opacityBuffer[Int($0)] > opacityBuffer[Int($1)]}
            }
            cache.lastSorted.indices = [] // clear cached indices, as it depends only on splat count
        }
        let splatIndices = cache.importanceOrderedIndices.prefix(Int(splatCount))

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
            cache.lastSorted.indices.count != splatIndices.count { // assuming splatIndices only depend on its count
            cache.lastSorted = (now, viewFromModel, splatIndices)

            //NSLog("%@", "sort required")
            // let start = Date()

            // sort partial indices
            if cache.sorter?.capacity != Int(splatCount) {
                cache.sorter = .init(capacity: Int(splatCount), order: {
                    switch sortOrder {
                    case .backToFront: .backToFront
#if !targetEnvironment(simulator)
                    case .frontToBack: .frontToBack
#endif
                    }
                }())
            }

            bufferResource.position.buffer.withUnsafeBytes { p in
                cache.sortedIndices?.replaceUnsafeMutableBytes { s in
                    splatIndices.withUnsafeBufferPointer { i in
                        cache.sorter?.sort(indices: i, posPtr: p.assumingMemoryBound(to: Float.self), viewFromModel: viewFromModel, outPtr: s.assumingMemoryBound(to: UInt32.self))
                    }
                }
            }
            // NSLog("%@", "sort time = \(Date().timeIntervalSince(start))")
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
#if !targetEnvironment(simulator)
        if encoder.device.supportsVertexAmplificationCount(viewCount) {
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

    // MARK: - endSubmission

    /// streamline the render threads, by the timings of RealityKit rendering, awaiting dependencies to make sure other component values are updated right before the render pass encoding
    final class RenderingSystem: PerFrameRenderingSystem {
        static let query = EntityQuery(where: .has(RenderTargetComponent.self))
        static var dependencies: [SystemDependency] {
        //    [.after(DeviceAnchorFollowingSystem.self)]
            [.after(CameraOrientationAlignedBillboardSystem.self)]
        }
        var lastRendered: Date = .distantPast
        init(scene: Scene) {}
        func render(context: SceneUpdateContext, entities: QueryResult<Entity>) -> Bool {
            let signpostName: StaticString = "RenderingSystem.update"
            let signpost = signposter.beginInterval(signpostName, "\(String(describing: ObjectIdentifier(context.scene)))")
            defer {signposter.endInterval(signpostName, signpost)}

            let ss = Set(entities.compactMap {
                $0.components[RenderTargetComponent.self]!.renderer.value as? Compatible3DGSRenderer
            }.map(\.renderThreadSemaphore))
            guard !ss.isEmpty else { return false }
            ss.forEach {$0.signal()}
            return true
        }
    }
}


