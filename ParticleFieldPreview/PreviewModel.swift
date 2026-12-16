import SwiftUI
import RealityKit
import Observation
import USDKit
import USD3DGS
import ARKit
import Spatial
import Compatible3DGSRenderer
import PointCloudRenderer
internal import RendererCore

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
            mainCamera.components.set(DeviceAnchorFollowingComponent())
            DeviceAnchorFollowingUpdateSystem.registerSystem()
#endif
            realityViewContent.add(mainCamera)

            realityViewContent.add(otherCamerasRoot)
        }
    }

    var isLoading = false
    var usds: [USDFile] = [] {didSet {Task.immediate {await createEntities()}}}

    let axes: Entity

    private(set) var cameras: [Entity] = [] {didSet {updateCameras()}}
    var pointCloudTextures: [LowLevelTexture?] {
        cameras.map(\.observable).map {$0.components[PointCloudRenderer.CameraComponent.self]?.value.renderTargetTexture}
    }
    var compatible3DGSTextures: [LowLevelTexture?] {
        cameras.map(\.observable).map {$0.components[Compatible3DGSRenderer.CameraComponent.self]?.value.renderTargetTexture}
    }

    // example for compatible 3DGS renderer
    private(set) var compatible3DGSRenderer: Compatible3DGSRenderer?
    private(set) var compatible3DGSRendererTexture: TextureResource? {didSet {Task.immediate {await updateRenderedTexture()}}}
    private(set) var compatible3DGSRendererTextureBoard: ModelEntity? {
        didSet {
            oldValue?.removeFromParent()
            if let compatible3DGSRendererTextureBoard {
                rendererTextureBoardContainer.addChild(compatible3DGSRendererTextureBoard)
            }
        }
    }

    // example for simple use case
    private(set) var pointCloudRenderer: PointCloudRenderer?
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
    func compatible3DGSOptionsRenderingOptionsBinding(_ o: Compatible3DGSRenderer.RenderingOptions) -> Binding<Bool> {
        .init(get: {[weak self] in self?.compatible3DGSOptions.renderingOptions.contains(o) ?? false},
              set: {[weak self] in
            if $0 {self?.compatible3DGSOptions.renderingOptions.formUnion(o)}
            else {self?.compatible3DGSOptions.renderingOptions.subtract(o)}
        })
    }
    struct Compatible3DGSOptions: Hashable {
        var maxSplatsPerEntity: Int = 10_000
        var renderingOptions: Compatible3DGSRenderer.RenderingOptions = .all
        var cutoffAlpha: Float = 0.001 // = 0 ~ 0.005;
        var sharpen: Float = 0.999 // = 0.85 ~ 1;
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
    var boardExtentScale: SIMD2<Float> = .one {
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
        updateCameras()

        Task { [weak self] in
            var prev: LowLevelTexture?
            for await llTexture in Observations({[weak self] in self?.compatible3DGSTextures.first}) {
                guard let llTexture else { continue }
                guard prev !== llTexture else { continue }
                prev = llTexture
                guard let llTexture, let texture = try? await TextureResource(from: llTexture) else { continue }
                self?.compatible3DGSRendererTexture = texture
            }
        }

        Task { [weak self] in
            var prev: LowLevelTexture?
            for await llTexture in Observations({[weak self] in self?.pointCloudTextures.first}) {
                guard let llTexture else { continue }
                guard prev !== llTexture else { continue }
                prev = llTexture
                guard let llTexture, let texture = try? await TextureResource(from: llTexture) else { continue }
                self?.pointCloudRendererTexture = texture
            }
        }

        Task { [weak self] in
            do {
                while !Task.isCancelled, let self {
                    try await Task.sleep(for: .seconds(1))
                    gpuCommandBufferDurations = [compatible3DGSRenderer?.gpuCommandBufferDuration, pointCloudRenderer?.gpuCommandBufferDuration].compactMap(\.self)
                }
            } catch {}
        }
    }

    private(set) var gpuCommandBufferDurations: [Duration] = []

    func didAppear() async {
        isLoading = true
        defer { isLoading = false }

#if os(visionOS)
        root.position = [0, 0, -2]
#else
        root.position = [0, 0, 0]
#endif
        realityViewContent?.add(mainCamera)

        compatible3DGSRendererTexture = nil
        pointCloudRendererTexture = nil
        updateCameras()
        await createEntities()
        self.compatible3DGSRenderer = Compatible3DGSRenderer()
        self.pointCloudRenderer = PointCloudRenderer()

        CameraViewUpdateSystem.registerSystem()
        updateRenderingOptions()
    }

    func didDisappear() async {
        root.children.removeAll()
        isLoading = false
    }

    @ObservationIgnored private var dragGestureState: Transform?

    func createEntities() async {
        NSLog("%@", "\(#function), usds.count = \(usds.count)")

        let existingEntities = root.children.filter {usds.map(\.url.lastPathComponent).contains($0.name)}

        root.children.removeAll()
        root.addChild(axes)
        root.addChild(rendererTextureBoardContainer)
        if let compatible3DGSRendererTextureBoard {
            rendererTextureBoardContainer.addChild(compatible3DGSRendererTextureBoard)
        }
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
        func textureBoard(texture2DArray: TextureResource) async -> ModelEntity {
            var clearMaterial = UnlitMaterial(color: .clear)
            clearMaterial.opacityThreshold = 1
            let size = SIMD2<Float>.one
            let rendererTextureBoard = ModelEntity(mesh: .generatePlane(width: size.x, height: size.y), materials: [clearMaterial])
            rendererTextureBoard.components.set(CameraOrientationAlignedBillboardComponent(camera: mainCamera))
            rendererTextureBoard.components.set(CameraProjectionTargetBillboardComponent(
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
        
        if let compatible3DGSRendererTexture {
            compatible3DGSRendererTextureBoard = await textureBoard(texture2DArray: compatible3DGSRendererTexture)
            mainCamera.components.set(Compatible3DGSRenderer.CameraProjectionTargetComponent(value: .init(target: compatible3DGSRendererTextureBoard)))
        } else {
            compatible3DGSRendererTextureBoard = nil
            mainCamera.components.remove(Compatible3DGSRenderer.CameraProjectionTargetComponent.self)
        }

        if let pointCloudRendererTexture {
            pointCloudRendererTextureBoard = await textureBoard(texture2DArray: pointCloudRendererTexture)
            mainCamera.components.set(PointCloudRenderer.CameraProjectionTargetComponent(value: .init(target: pointCloudRendererTextureBoard)))
        } else {
            pointCloudRendererTextureBoard = nil
            mainCamera.components.remove(PointCloudRenderer.CameraProjectionTargetComponent.self)
        }

        self.boardExtentScale = boardExtentScale
        self.showsBoardExtent = showsBoardExtent
    }

    func addCamera(transform: Transform, perspectiveCamera: PerspectiveCameraComponent = .init()) {
        let camera = Entity(components: [WrappedPerspectiveCameraComponent(value: perspectiveCamera)])
        camera.transform = transform
        cameras.append(camera)
    }

    func updateCameras() {
        for camera in cameras {
            let c = camera.components[Compatible3DGSRenderer.CameraComponent.self] ?? Compatible3DGSRenderer.CameraComponent(value: .init(renderTargetTextureSize: [1024, 1024]))
            camera.components.set(c)
        }
        for camera in cameras {
            let c = camera.components[PointCloudRenderer.CameraComponent.self] ?? PointCloudRenderer.CameraComponent(value: .init(renderTargetTextureSize: [1024, 1024]))
            camera.components.set(c)
        }
        cameras.forEach {otherCamerasRoot.addChild($0)}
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

        if renderingOptions.isCompatible3DGSEnabled {
            compatible3DGSRenderer?.startRenderLoop(realityKitScene: root.scene)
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
    }

#if os(visionOS) || os(macOS)
    struct DeviceAnchorFollowingComponent: Component {
        var arkitSession: ARKitSession? {didSet {oldValue?.stop()}}
        var worldTrackingProvider: WorldTrackingProvider?
    }
#endif

#if os(visionOS)
    struct DeviceAnchorFollowingUpdateSystem: System {
        static let query = EntityQuery(where: .has(DeviceAnchorFollowingComponent.self))
        init(scene: RealityKit.Scene) {}
        func update(context: SceneUpdateContext) {
            context.entities(matching: Self.query, updatingSystemWhen: .rendering).filter(\.isEnabledInHierarchy).forEach { e in
                let c = e.components[DeviceAnchorFollowingComponent.self]!
                guard c.arkitSession != nil, let worldTrackingProvider = c.worldTrackingProvider else {
                    let arkitSession = ARKitSession()
                    let worldTrackingProvider = WorldTrackingProvider()
                    e.components.set(DeviceAnchorFollowingComponent(arkitSession: arkitSession, worldTrackingProvider: worldTrackingProvider))
                    Task {
                        do {
                            try await arkitSession.run([worldTrackingProvider])
                        } catch {
                            e.components.set(DeviceAnchorFollowingComponent()) // reset on failure
                        }
                    }
                    return
                }
                guard let deviceAnchor = worldTrackingProvider.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()) else { return }
                e.transform = Transform(matrix: deviceAnchor.originFromAnchorTransform)
            }
        }
    }
#endif

    struct CameraViewUpdateSystem: System {
        static let query = EntityQuery(where: .has(PointCloudRenderer.CameraComponent.self) || .has(Compatible3DGSRenderer.CameraComponent.self))
        static var dependencies: [SystemDependency] {[.after(CameraOrientationAlignedBillboardSystem.self)]}
        init(scene: RealityKit.Scene) {}
        func update(context: SceneUpdateContext) {
            context.entities(matching: Self.query, updatingSystemWhen: .rendering).filter(\.isEnabledInHierarchy).forEach { e in
                @MainActor func update(oldC: RendererCameraComponent, target: Entity?) -> RendererCameraComponent {
                    var c = oldC

                    let originFromCamera = e.transformMatrix(relativeTo: nil)
                    let cameraFromOrigin = originFromCamera.inverse

                    if let target, target.isEnabledInHierarchy,
                       let billboard = target.components[CameraProjectionTargetBillboardComponent.self] {
                        // camera has target billboard. project to the billboard
                        let lt = target.convert(transform: Transform(translation: billboard.lt), to: nil).translation
                        let lb = target.convert(transform: Transform(translation: billboard.lb), to: nil).translation
                        let rb = target.convert(transform: Transform(translation: billboard.rb), to: nil).translation
                        let zNear = billboard.zNear
                        let zFar = billboard.zFar
                        c.views = c.viewFromCameras.map { viewFromCamera in
                            let viewFromOrigin = viewFromCamera * cameraFromOrigin
                            let camera = viewFromOrigin.inverse.columns.3.xyz
                            let cameraToLB = lb - camera
                            let cameraToRB = rb - camera
                            let cameraToLT = lt - camera
                            let rightDir = normalize(rb - lb)
                            let upDir = normalize(lt - lb)
                            var normal = normalize(cross(rightDir, upDir))

                            var distance = -dot(cameraToLB, normal)
                            if distance < 0 {
                                normal = -normal
                                distance = -dot(cameraToLB, normal)
                            }
                            distance = max(1e-6, distance)

                            let left = zNear * dot(rightDir, cameraToLB) / distance
                            let right = zNear * dot(rightDir, cameraToRB) / distance
                            let bottom = zNear * dot(upDir, cameraToLB) / distance
                            let top = zNear * dot(upDir, cameraToLT) / distance
                            let scale = SIMD3<Float>(
                                2 * zNear / (right - left),
                                2 * zNear / (top - bottom),
                                zFar == .infinity ? 0 : zFar / (zNear - zFar),
                            )
                            let offset = SIMD2<Float>((right + left) / (right - left), (top + bottom) / (top - bottom))

                            let projectionFromView = simd_float4x4(
                                SIMD4<Float>(scale.x, 0, 0, 0),
                                SIMD4<Float>(0, scale.y, 0, 0),
                                SIMD4<Float>(offset.x, offset.y, scale.z, -1),
                                SIMD4<Float>(0, 0, (scale.z != 0 ? scale.z : 1) * zNear , 0),
                            )
                            return .init(
                                viewFromOrigin: viewFromOrigin,
                                projectionFromView: projectionFromView,
                            )
                        }
                    } else if let pc = e.components[PerspectiveCameraComponent.self] ?? e.components[WrappedPerspectiveCameraComponent.self]?.value {
                        c.views = c.viewFromCameras.map { viewFromCamera in
                            let aspect = c.viewportAspect
                            let fov = pc.fieldOfViewInDegrees
                            let fovY: Float = switch pc.fieldOfViewOrientation {
                            case .vertical: fov
                            case .horizontal: 2 * atan(tan(fov * .pi / 180 / 2) / aspect)
                            @unknown default: fov
                            }
                            return .init(
                                viewFromOrigin: viewFromCamera * cameraFromOrigin,
                                projectionFromView: ProjectiveTransform3DFloat(
                                    fovY: Angle2DFloat(degrees: fovY),
                                    aspectRatio: aspect,
                                    nearZ: pc.near,
                                    farZ: pc.far,
                                    reverseZ: true
                                ).matrix
                            )
                        }
                    } else {
                        c.views = [] // TODO
                    }

                    return c
                }

                if let wrapper = e.components[Compatible3DGSRenderer.CameraComponent.self] {
                    let target = e.components[Compatible3DGSRenderer.CameraProjectionTargetComponent.self]?.value.target
                    let c = update(oldC: wrapper.value, target: target)
                    if c != wrapper.value {e.components.set(Compatible3DGSRenderer.CameraComponent(value: c))}
                }
                if let wrapper = e.components[PointCloudRenderer.CameraComponent.self] {
                    let target = e.components[PointCloudRenderer.CameraProjectionTargetComponent.self]?.value.target
                    let c = update(oldC: wrapper.value, target: target)
                    if c != wrapper.value {e.components.set(PointCloudRenderer.CameraComponent(value: c))}
                }
            }
        }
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
