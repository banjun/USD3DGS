import SwiftUI
import RealityKit
import Observation
import USDKit
import USD3DGS
import ARKit
import Spatial
import Compatible3DGSRenderer
import PointCloudRenderer
import MetalRenderTarget

@Observable @MainActor final class PreviewModel {
    let root = Entity()
    private let mainCamera = PerspectiveCamera()
    let otherCamerasRoot = Entity()
    private var subscriptions: [EventSubscription] = []
    var realityViewContent: (any RealityViewContentProtocol)? {
        didSet {
            subscriptions.removeAll()
            guard let realityViewContent else { return }
            realityViewContent.add(root)

            // on macOS, a PerspectiveCameraComponent entity in the scene is manipulable by realityViewCameraControls, and also is used as camera for RealityView rendering. (note that multiple PerspectiveCameraComponent in a scene cause problems). on visionOS, it doesn't affect for RealityView.
            mainCamera.transform = .init(translation: [0, 1, 2])
#if os(visionOS)
            // update camera pose by device pose
            mainCamera.components.set(DeviceAnchorFollowingComponent())
            DeviceAnchorFollowingSystem.registerSystem()
            // update cameraFromViews (stereoscopic) by device values
            mainCamera.components.set(DeviceViewpointComponent())
            DeviceViewpointFollowingCameraSystem.registerSystem()
#endif
            mainCamera.name = "Main"
            realityViewContent.add(mainCamera)

            realityViewContent.add(otherCamerasRoot)
        }
    }

    var isLoading = false
    var usds: [USDFile] = [] {didSet {Task.immediate {await createEntities()}}}

    let axes: Entity

    private(set) var cameras: [Entity] = []
    // TODO: let pointCloudRenderer support renderTargets property
//    var pointCloudTextures: [LowLevelTexture?] {
//        renderTargetEntities.map(\.observable)
//            .compactMap {$0.components[RenderTargetComponent.self]?.texture}
//            .filter {t in pointCloudRenderer?.renderTargets.contains {$0.texture === t} == true}
//    }

    // example for compatible 3DGS renderer
    private(set) var compatible3DGSRenderer: Compatible3DGSRenderer? {didSet {oldValue?.stopRenderLoop()}}
    private(set) var compatible3DGSRendererTextureBoard: ModelEntity? {
        didSet {
            oldValue?.removeFromParent()
            if let compatible3DGSRendererTextureBoard {
                rendererTextureBoardContainer.addChild(compatible3DGSRendererTextureBoard)
            }
        }
    }

    // example for simple use case
    private(set) var pointCloudRenderer: PointCloudRenderer? {didSet {oldValue?.stopRenderLoop()}}
    private(set) var pointCloudRendererTexture: TextureResource? {didSet {Task.immediate {await updateRenderedTexture()}}}
    private let rendererTextureBoardContainer = Entity()
    private(set) var pointCloudRendererTextureBoard: ModelEntity? {
        didSet {
            oldValue?.removeFromParent()
            if let pointCloudRendererTextureBoard {
                rendererTextureBoardContainer.addChild(pointCloudRendererTextureBoard)
            }
        }
    }

    var renderingOptions: RenderingOptions = .init() {didSet {updateRenderingOptions()}}
    struct RenderingOptions: Hashable {
        var isRealityKit3DGSEnabled = false // only applicable for devices
        var isCompatible3DGSEnabled = true
        var isPointCloudEnabled = false
    }

    var compatible3DGSOptions: Compatible3DGSOptions = .init() {
        didSet {
            compatible3DGSRenderer?.maxSplatsPerEntity = compatible3DGSOptions.maxSplatsPerEntity
            compatible3DGSRenderer?.renderingOptions = compatible3DGSOptions.renderingOptions
            compatible3DGSRenderer?.fragmentUniforms.cutoffAlpha = compatible3DGSOptions.cutoffAlpha
            compatible3DGSRenderer?.fragmentUniforms.sharpen = compatible3DGSOptions.sharpen
        }
    }
    func compatible3DGSOptionsRenderingOptionsBinding(_ o: Compatible3DGSRenderer::RenderingOptions) -> Binding<Bool> {
        .init(get: {[weak self] in self?.compatible3DGSOptions.renderingOptions.contains(o) ?? false},
              set: {[weak self] in
            if $0 {self?.compatible3DGSOptions.renderingOptions.formUnion(o)}
            else {self?.compatible3DGSOptions.renderingOptions.subtract(o)}
        })
    }
    struct Compatible3DGSOptions: Hashable {
        var maxSplatsPerEntity: Int = 30_000
        var renderingOptions: Compatible3DGSRenderer::RenderingOptions = .all
        var cutoffAlpha: Float = 0.001 // = 0 ~ 0.005;
        var sharpen: Float = 0.999 // = 0.85 ~ 2;
    }

    var pointCloudOptions: PointCloudOptions = .init() {
        didSet {
            pointCloudRenderer?.maxPointsPerEntity = pointCloudOptions.maxPoints
            pointCloudRenderer?.randomSample = pointCloudOptions.randomSample
            pointCloudRenderer?.circleRadius = pointCloudOptions.circleRadius
            pointCloudRenderer?.isScaleAndRotationEnabled = pointCloudOptions.isScaleAndRotationEnabled
        }
    }
    struct PointCloudOptions: Hashable {
        var maxPoints: Int = 10_000
        var randomSample = true
        var circleRadius: Float = 1
        var isScaleAndRotationEnabled = true
    }

    var showsBoardExtent: Bool = false {
        didSet {
            let v = showsBoardExtent ? ModelDebugOptionsComponent(visualizationMode: .textureCoordinates) : nil
            compatible3DGSRendererTextureBoard?.modelDebugOptions = v
            pointCloudRendererTextureBoard?.modelDebugOptions = v
        }
    }
    var boardExtentScale: SIMD2<Float> = .init(repeating: 3) {
        didSet {
            let s = SIMD3<Float>(boardExtentScale, 1)
            compatible3DGSRendererTextureBoard?.transform.scale = s
            pointCloudRendererTextureBoard?.transform.scale = s
        }
    }

    init() {
        axes = Entity()
        axes.name = "axes"
        var axisMaterial = UnlitMaterial(color: .init(white: 0.5, alpha: 1))
        axisMaterial.faceCulling = .none
        axisMaterial.writesDepth = false
        axes.addChild(ModelEntity(mesh: .generatePlane(width: 100, depth: 0.1), materials: [axisMaterial]))
        axes.addChild(ModelEntity(mesh: .generatePlane(width: 0.1, depth: 100), materials: [axisMaterial]))

        cameras.append(mainCamera)

        addCamera(transform: Transform(matrix: Transform(rotation: .init(angle: 0, axis: [0, 1, 0])).matrix * Transform(translation: [0, 0, 5]).matrix))
        addCamera(transform: Transform(matrix: Transform(rotation: .init(angle: .pi / 2, axis: [0, 1, 0])).matrix * Transform(translation: [0, 0, 5]).matrix))
        addCamera(transform: Transform(matrix: Transform(rotation: .init(angle: -.pi / 2, axis: [1, 0, 0])).matrix * Transform(translation: [0, 0, 5]).matrix))

        Task { [weak self] in
            do {
                while !Task.isCancelled, let self {
                    try await Task.sleep(for: .seconds(1))
                    gpuCommandBufferDurations = [compatible3DGSRenderer?.metrics.gpuCommandBufferDuration, pointCloudRenderer?.gpuCommandBufferDuration].compactMap(\.self)
                    metrics = [
                        (compatible3DGSRenderer?.metrics).map {
                            [
                                "\($0.fps.formatted(.number.precision(.fractionLength(1)))) fps",
                                "cpu " + $0.cpuRenderFrameDuration.formatted(.units(allowed: [.milliseconds], width: .abbreviated)),
                                "gpu " + $0.gpuCommandBufferDuration.formatted(.units(allowed: [.milliseconds], width: .abbreviated)),
                            ].joined(separator: ", ")
                        },
                        (pointCloudRenderer?.gpuCommandBufferDuration).map {
                            [
                                "gpu " + $0.formatted(.units(allowed: [.milliseconds], width: .abbreviated)),
                            ].joined(separator: ", ")
                        },
                    ].compactMap(\.self)
                }
            } catch {}
        }
    }

    private(set) var gpuCommandBufferDurations: [Duration] = []
    private(set) var metrics: [String] = []

    func rendererName(_ r: RenderTargetComponent.AnyRenderer) -> String {
        String(describing: type(of: r))
    }
    var availableRenderers: [RenderTargetComponent.AnyRenderer] {
        var rs: [RenderTargetComponent.AnyRenderer] = []
        if let r = compatible3DGSRenderer {rs.append(r)}
        if let r = pointCloudRenderer {rs.append(r)}
        return rs
    }

    var availableBillboards: [Entity] {
        [compatible3DGSRendererTextureBoard, pointCloudRendererTextureBoard].compactMap(\.self)
    }

    func didAppear() async {
        NSLog("%@", "\(#fileID):\(#function)")
        isLoading = true
        defer { isLoading = false }

#if os(visionOS)
        root.position = [0, 0, -2]
#else
        root.position = [0, 0, 0]
#endif
        realityViewContent?.add(mainCamera)

        pointCloudRendererTexture = nil
        await createEntities()
        self.compatible3DGSRenderer = Compatible3DGSRenderer()
        self.pointCloudRenderer = PointCloudRenderer()

        if !(renderTargets.contains {$0.camera === mainCamera}) {
            addRenderTarget(camera: mainCamera, renderer: compatible3DGSRenderer)
        }
        let mainCameraRenderTargetComponent = renderTargets.last!.component!
        compatible3DGSRendererTextureBoard = await textureBoard(texture2DArray: try! TextureResource(from:  mainCameraRenderTargetComponent.texture))
        compatible3DGSRendererTextureBoard?.name = "Compatible 3DGS board"
        mainCamera.components.set(RenderCameraComponent(cameraFromViews: [matrix_identity_float4x4], projectionType: .billboard(compatible3DGSRendererTextureBoard!)))
        await updateRenderedTexture()

        updateRenderingOptions()

        root.addChild(Entity.renderingSystemHelperEntities(registerSystems: true, registerStandaloneRenderingSystems: false, registerDebugSystems: true))
    }

    func didDisappear() async {
        NSLog("%@", "\(#fileID):\(#function)")
        root.children.removeAll()
        rendererTextureBoardContainer.children.removeAll()
        otherCamerasRoot.children.removeAll()
        isLoading = false

        self.renderTargetEntities.removeAll()
        self.compatible3DGSRenderer = nil
        self.compatible3DGSRendererTextureBoard = nil
        self.pointCloudRenderer = nil
    }

    @ObservationIgnored private var dragGestureState: Transform?

    func createEntities() async {
        NSLog("%@", "\(#fileID):\(#function), usds.count = \(usds.count)")

        let existingEntities = root.children.filter {usds.map(\.url.lastPathComponent).contains($0.name)}

        root.children.removeAll()
        root.addChild(axes)
        root.addChild(rendererTextureBoardContainer)
        renderTargetEntities.forEach {root.addChild($0)}

        if let pointCloudRendererTextureBoard {
            rendererTextureBoardContainer.addChild(pointCloudRendererTextureBoard)
        }

        for usd in usds {
            for splatPrim in usd.splatPrims {
                let name = usd.url.lastPathComponent
                let e = existingEntities.first {$0.name == name} ?? {
                    let e = Entity()
                    e.name = name
                    e.transform = splatPrim.prim.originFromPrimTransform()
                    return e
                }()
                root.addChild(e)

                // placing the billboard to the entity center much reduces unstability on moving device anchor cameras
                // here we place to the last entity
                e.addChild(rendererTextureBoardContainer)

                do {
                    let c = try await Task.detached {
                        try await CompatibleGaussianSplatResourceComponent(splatPrim: splatPrim)
                    }.value
                    e.components.set(c)

                    e.components.set(InputTargetComponent(allowedInputTypes: .indirect))
                    var extent: SIMD3<Float> = .init(repeating: 0.1)
                    if let extents = splatPrim.extent, !extents.isEmpty {
                        // assuming centered
                        extent.x = extents.map(\.x).max()! - extents.map(\.x).min()!
                        extent.y = extents.map(\.y).max()! - extents.map(\.y).min()!
                        extent.z = extents.map(\.z).max()! - extents.map(\.z).min()!
                    }
                    let collision = ShapeResource.generateBox(size: extent)
                    e.components.set(HoverEffectComponent())
#if os(visionOS)
                    ManipulationComponent.configureEntity(e, collisionShapes: [collision])
                    e.components[ManipulationComponent.self]!.releaseBehavior = .stay
#else
                    e.components.set(CollisionComponent(shapes: [collision], isStatic: true))
#endif
                } catch _ {
                    e.addChild(ModelEntity(mesh: .generateBox(size: 0.05))) // error box
                }
            }
        }
    }

    func updateRenderedTexture() async {
        if let pointCloudRendererTexture {
            pointCloudRendererTextureBoard = await textureBoard(texture2DArray: pointCloudRendererTexture)
            mainCamera.components.set(CameraProjectionTargetComponent(target: pointCloudRendererTextureBoard))
        } else {
            pointCloudRendererTextureBoard = nil
            mainCamera.components.remove(CameraProjectionTargetComponent.self)
        }

        self.boardExtentScale = boardExtentScale
        self.showsBoardExtent = showsBoardExtent
    }

    @discardableResult func addCamera(transform: Transform, perspectiveCamera: PerspectiveCameraComponent = .init(), name: String = String(UUID().uuidString.suffix(4))) -> Entity {
        let rcc = RenderCameraComponent(cameraFromViews: [matrix_identity_float4x4], projectionType: .perspective(.init(viewportAspect: 1)))
        let camera = Entity(components: [rcc, perspectiveCamera])
        camera.transform = transform
        camera.name = name
        cameras.append(camera)
        return camera
    }

    private func textureBoard(texture2DArray: TextureResource) async -> ModelEntity {
        var clearMaterial = UnlitMaterial(color: .clear)
        clearMaterial.opacityThreshold = 1
        let size = SIMD2<Float>.one
        let rendererTextureBoard = ModelEntity(mesh: .generatePlane(width: size.x, height: size.y), materials: [clearMaterial])
        rendererTextureBoard.name = "rendererTextureBoard"
        rendererTextureBoard.components.set(CameraOrientationAlignedBillboardComponent(camera: mainCamera))
//        rendererTextureBoard.components.set(CameraOrientationAlignedBillboardComponent())
        rendererTextureBoard.components.set(CameraProjectionBillBoardComponent(
            lt: SIMD3(size, 0) * [-0.5, 0.5, 0],
            lb: SIMD3(size, 0) * [-0.5, -0.5, 0],
            rb: SIMD3(size, 0) * [0.5, -0.5, 0],
            rt: SIMD3(size, 0) * [0.5, 0.5, 0],
        ))
        CameraOrientationAlignedBillboardSystem.registerSystem()

        var m = try! await ShaderGraphMaterial.unlit(texture2DArray: texture2DArray, premultipliedAlpha: true, rgbGamma: 2.2, edgeFalloff: 0.1)
        m.faceCulling = .none
        m.readsDepth = true
        m.writesDepth = false
        rendererTextureBoard.model!.materials = [m]
        return rendererTextureBoard
    }

    // to render, assign a camera & renderer to render target
    // for example:
    // RT1 (Compatible 3DGS) <- main camera (targeting Compatible3DGS billboard)
    // RT2 (Point Cloud) <- main camera (targeting PointCloud billboard)
    // RT3 (Compatible 3DGS) <- (nothing: add camera to render)
    // RT4 (Point Cloud) <- (nothing: add camera to render)
    private(set) var renderTargetEntities: [Entity] = [] {didSet {updateRenderTargetEntities()}}
    var renderTargets: [RenderTarget] {
        renderTargetEntities.map {RenderTarget(entity: $0)}
    }
    struct RenderTarget: Hashable {
        var entity: Entity // should have RenderTargetComponent
        var component: RenderTargetComponent? {
            get {entity.observable.components[RenderTargetComponent.self]}
            set {entity.components[RenderTargetComponent.self] = newValue}
        }
        var texture: LowLevelTexture? {component?.texture}
        var camera: Entity? {
            get {component?.camera}
            set {component?.camera = newValue}
        }
        var renderer: RenderTargetComponent.AnyRenderer? {
            get {component?.renderer.value}
            set {component?.renderer.value = newValue}
        }
    }

    func updateRenderTargetEntities() {
        NSLog("%@", "\(#fileID):\(#function), renderTargets.count = \(renderTargets.count)")
        func isDescendant(of parent: Entity, entity: Entity) -> Bool {
            entity === parent ? true : parent.children.contains {isDescendant(of: $0, entity: entity)}
        }
        renderTargets.filter {!isDescendant(of: root, entity: $0.entity)}.forEach {
            NSLog("%@", "adding render target entity \($0)")
            root.addChild($0.entity)
        }
    }

    func addRenderTarget(camera: Entity?, renderer: RenderTargetComponent.AnyRenderer?) {
        let textureSize = SIMD2<Int>(1024, 1024)// &* 4
        let rtc = try! RenderTargetComponent(textureSize: textureSize, camera: camera, renderer: renderer)
        renderTargetEntities.append(Entity(components: [rtc]))
    }

    func cameraTransformBinding(at i: Int) -> Binding<Transform> {
        var camera = cameras[i].observable
        return .init(get: {camera.transform}, set: {camera.transform = $0})
    }

    func cameraPerspectiveCameraComponentBinding(at i: Int) -> Binding<PerspectiveCameraComponent?> {
        var camera = cameras[i].observable
        return if camera.components[PerspectiveCameraComponent.self] != nil {
            .init(get: {camera.components[PerspectiveCameraComponent.self]},
                  set: {if let v = $0 {
                      camera.components[PerspectiveCameraComponent.self] = v
                  } else {camera.components[PerspectiveCameraComponent.self] = nil}})
        } else {
            .init(get: {camera.components[WrappedPerspectiveCameraComponent.self]?.value},
                  set: {if let v = $0 {
                      camera.components[WrappedPerspectiveCameraComponent.self]?.value = v
                  } else {camera.components[WrappedPerspectiveCameraComponent.self] = nil}})
        }
    }

    func updateRenderingOptions() {
#if !targetEnvironment(simulator)
        if renderingOptions.isRealityKit3DGSEnabled {
            root.scene?.performQuery(.init(where: .has(CompatibleGaussianSplatResourceComponent.self))).forEach { e in
                guard let c = try? GaussianSplatComponent(e.components[CompatibleGaussianSplatResourceComponent.self]!) else { return }
                e.components.set(c)
            }
        } else {
            root.scene?.performQuery(.init(where: .has(GaussianSplatComponent.self))).forEach { e in
                e.components.remove(GaussianSplatComponent.self)
            }
        }
#endif

        if renderingOptions.isCompatible3DGSEnabled, let scene = root.scene {
            compatible3DGSRenderer?.startRenderLoop(realityKitScene: scene)
        } else {
            compatible3DGSRenderer?.stopRenderLoop()
        }

        if renderingOptions.isPointCloudEnabled {
            pointCloudRenderer?.startRenderLoop(realityKitScene: root.scene)
        } else {
            pointCloudRenderer?.stopRenderLoop()
        }

        rendererTextureBoardContainer.isEnabled = renderingOptions.isCompatible3DGSEnabled || renderingOptions.isPointCloudEnabled
        compatible3DGSRendererTextureBoard?.isEnabled = renderingOptions.isCompatible3DGSEnabled
        pointCloudRendererTextureBoard?.isEnabled = renderingOptions.isPointCloudEnabled

        compatible3DGSOptions = compatible3DGSOptions
    }

    var controlType: ControlType = .orbit
    enum ControlType: String, Hashable, Identifiable, CaseIterable {
        var id: String {rawValue}
        case select
        case orbit
        case flip

        var systemImage: String {
            switch self {
            case .select: "pointer.arrow.click"
            case .orbit: "rotate.3d"
            case .flip: "arrow.trianglehead.up.and.down.righttriangle.up.righttriangle.down"
            }
        }
    }

#if !os(visionOS)
    func selectGesture(_ gestureState: GestureState<Transform?>) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global).targetedToAnyEntity().updating(gestureState) { value, state, transaction in
            if state == nil {
                state = value.entity.transform
            }
            let cameraPlane = matrix_identity_float4x4 // TODO
            guard let location3D = value.unproject(value.location, from: .global, to: .scene, ontoPlane: cameraPlane),
                  let startLocation3D = value.unproject(value.startLocation, from: .global, to: .scene, ontoPlane: cameraPlane) else { return }
            value.entity.transform = Transform(matrix: Transform(translation: location3D - startLocation3D).matrix * state!.matrix)
        }
        .exclusively(before: MagnifyGesture(minimumScaleDelta: 0).targetedToAnyEntity().updating(gestureState) { value, state, transaction in
            if state == nil {
                state = value.entity.transform
            }
            value.entity.transform = Transform(matrix: state!.matrix * Transform(scale: .init(repeating: Float(value.magnification))).matrix)
        })
    }
#endif

    func orbitGesture(_ gestureState: GestureState<Transform?>, orbitSensitivity: Float = 0.005) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global).updating(gestureState) { [weak self] value, state, transaction in
            guard let self else { return }
            if state == nil {
                state = mainCamera.transform
            }

            let targetDistance: Float = 2
            // let origin = mainCamera.parent
            let originFromCameraAtDragStart = state!.matrix
            let cameraAtDragStartFromTarget = Transform(translation: [0, 0, -targetDistance]).matrix
            let originFromTarget = originFromCameraAtDragStart * cameraAtDragStartFromTarget

            let yawInTarget = simd_quatf(angle: Float(value.translation.width) * orbitSensitivity, axis: [0, 1, 0])
            let pitchInTarget = simd_quatf(angle: Float(value.translation.height) * orbitSensitivity, axis: [1, 0, 0])
            let rotationInTarget = Transform(rotation: pitchInTarget * yawInTarget).matrix
            let cameraFromTarget = cameraAtDragStartFromTarget * rotationInTarget
            let originFromCamera = originFromTarget * cameraFromTarget.inverse
            mainCamera.transform = Transform(matrix: originFromCamera)
        }
        .exclusively(before: cameraZoomGesture(gestureState))
    }

    func cameraZoomGesture(_ gestureState: GestureState<Transform?>) -> some Gesture {
        MagnifyGesture(minimumScaleDelta: 0).updating(gestureState) { [weak self] value, state, transaction in
            guard let self else { return }
            if state == nil {
                state = mainCamera.transform
            }
            let metersPerMagnification: Float = 1.5
            let dolly = (Float(value.magnification) - 1) * metersPerMagnification
            let forward = simd_act(state!.rotation, SIMD3<Float>(0, 0, -1))
            var transform = state!
            transform.translation = state!.translation + forward * dolly
            mainCamera.transform = transform
        }
    }

    private var flipAnimation: (AnimationPlaybackController, FromToByAnimation<Transform>)?
    func flipGesture(_ gestureState: GestureState<Transform?>) -> some Gesture {
        TapGesture().targetedToAnyEntity().onEnded { [weak self] value in
            guard let self else { return }
            flipAnimation?.0.stop()
            let from = (flipAnimation?.0.isComplete == false ? flipAnimation?.1.toValue : nil) ?? value.entity.transform
            let to = Transform(matrix: from.matrix * Transform(rotation: .init(angle: .pi, axis: [1, 0, 0])).matrix)

            let a = FromToByAnimation(from: from, to:to, duration: 0.2, timing: .easeOut, bindTarget: .transform)
            flipAnimation = (value.entity.playAnimation(try! .generate(with: a)), a)
        }
        .exclusively(before: cameraZoomGesture(gestureState))
    }

    func twoFingerScrollGesture(sensitivity: Float = 0.005) -> (CGSize) -> Void {
        { [weak self] value in
            guard let self else { return }
            let right = simd_act(mainCamera.transform.rotation, SIMD3<Float>(-1, 0, 0))
            let up = simd_act(mainCamera.transform.rotation, SIMD3<Float>(0, 1, 0))
            mainCamera.transform.translation += (right * Float(value.width) + Float(value.height) * up) * sensitivity
        }
    }
}

/// existence of PerspectiveCameraComponent can cause realityViewCameraControl failure. wrap to avoid it
struct WrappedPerspectiveCameraComponent: Component {
    var value: PerspectiveCameraComponent
}
