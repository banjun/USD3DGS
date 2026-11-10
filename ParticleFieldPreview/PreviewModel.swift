import SwiftUI
import RealityKit
import Observation
import USDKit
import USD3DGS
import ARKit
import Spatial

@Observable @MainActor final class PreviewModel {
    let root = Entity()
    let mainCamera = PerspectiveCamera()
    let otherCamerasRoot = Entity()
    private var subscriptions: [EventSubscription] = []
    var realityViewContent: (any RealityViewContentProtocol)? {
        didSet {
            subscriptions.removeAll()
            guard let realityViewContent else { return }
            realityViewContent.add(root)
            #if os(macOS)
            mainCamera.transform = .init(translation: [0, 1, 5])
            realityViewContent.add(mainCamera)
            #endif
            realityViewContent.add(otherCamerasRoot)
        }
    }

    var isLoading = false
    var usds: [USDFile] = [] {didSet {Task.immediate {await createEntities()}}}

    let axes: Entity

    private(set) var cameras: [Entity] = [] {didSet {updateCameras()}}
    var textures: [LowLevelTexture?] {
        cameras.map(\.observable).map {$0.components[PointCloudRenderer.CameraComponent.self]?.renderTargetTexture}
    }

    // example for simple use case
    private(set) var pointCloudRenderer: PointCloudRenderer?
    private(set) var pointCloudRendererTexture: TextureResource? {didSet {Task.immediate {await updateRenderedTexture()}}}
    private(set) var pointCloudRendererTextureBoard: ModelEntity? {
        didSet {
            oldValue?.removeFromParent()
            if let pointCloudRendererTextureBoard {
                root.addChild(pointCloudRendererTextureBoard)
            }
        }
    }

    init() {
        axes = Entity()
        axes.name = "axes"
        var axisMaterial = UnlitMaterial(color: .init(white: 0.5, alpha: 1))
        axisMaterial.faceCulling = .none
        axes.addChild(ModelEntity(mesh: .generatePlane(width: 100, depth: 0.1), materials: [axisMaterial]))
        axes.addChild(ModelEntity(mesh: .generatePlane(width: 0.1, depth: 100), materials: [axisMaterial]))

        cameras.append(mainCamera)

        addCamera(transform: Transform(matrix: Transform(rotation: .init(angle: 0, axis: [0, 1, 0])).matrix * Transform(translation: [0, 0, 5]).matrix))
        addCamera(transform: Transform(matrix: Transform(rotation: .init(angle: .pi / 2, axis: [0, 1, 0])).matrix * Transform(translation: [0, 0, 5]).matrix))
        addCamera(transform: Transform(matrix: Transform(rotation: .init(angle: -.pi / 2, axis: [1, 0, 0])).matrix * Transform(translation: [0, 0, 5]).matrix))
        updateCameras()

        Task { [weak self] in
            var prev: LowLevelTexture?
            for await llTexture in Observations({[weak self] in self?.textures.first}) {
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
                        gpuCommandBufferDuration = pointCloudRenderer?.gpuCommandBufferDuration
                }
            } catch {}
        }
    }

    private(set) var gpuCommandBufferDuration: Duration?

    func didAppear() async {
        isLoading = true
        defer { isLoading = false }

//        root.position = [0, 0, -1]
        realityViewContent?.add(mainCamera)

        pointCloudRendererTexture = nil
        updateCameras()
        await createEntities()
#if os(visionOS) && targetEnvironment(simulator)
        let pointCloudRenderer = PointCloudRenderer(viewProjectionMatrixProvider: DeviceAnchorViewProjectionMatrixProvider.visionOSSimulator(arkitSession: ARKitSession()))
#else
        let pointCloudRenderer = PointCloudRenderer(viewProjectionMatrixProvider: nil)
#endif
        self.pointCloudRenderer = pointCloudRenderer
        try! await pointCloudRenderer.viewProjectionMatrixProvider?.run()
        pointCloudRenderer.startRenderLoop(realityKitScene: root.scene)
//        #endif

        CameraViewUpdateSystem.registerSystem()
    }

    func didDisappear() async {
        root.children.removeAll()
        isLoading = false
    }

    func createEntities() async {
        NSLog("%@", "\(#function), usds.count = \(usds.count)")
        root.children.removeAll()
        root.addChild(axes)
        if let pointCloudRendererTextureBoard {
            root.addChild(pointCloudRendererTextureBoard)
        }

        for usd in usds {
            for splatPrim in usd.splatPrims {
                let e = Entity()
                e.name = usd.url.lastPathComponent
                e.position = SIMD3<Float>(.random(in: -1...1),
                                          -(splatPrim.extent.flatMap { extent in
                    extent.map(\.y).min()
                } ?? 0),
                                          .random(in: -1...1))
                e.transform.rotation = .init(angle: .pi, axis: [1, 0, 0])
                root.addChild(e)

                do {
                    let c = try await Task.detached {
                        try await CompatibleGaussianSplatResourceComponent(splatPrim: splatPrim)
                    }.value
                    e.components.set(c)
#if !targetEnvironment(simulator)
                    e.components.set(try GaussianSplatComponent(c))
#endif
                } catch _ {
                    e.addChild(ModelEntity(mesh: .generateBox(size: 0.05))) // error box
                }
            }
        }
    }

    func updateRenderedTexture() async {
        if let pointCloudRendererTexture {
            var m = try! await ShaderGraphMaterial.unlit(texture2DArray: pointCloudRendererTexture, premultipliedAlpha: true, rgbGamma: 2.2, edgeFalloff: 0.1)
            m.faceCulling = .none
            m.readsDepth = true
            m.writesDepth = true
            pointCloudRendererTextureBoard = ModelEntity(
                mesh: .generatePlane(width: 1.78 * 10,
                                     height: 1 * 10),
                materials: [m])
        } else {
            pointCloudRendererTextureBoard = nil
        }
    }

    func addCamera(transform: Transform, perspectiveCamera: PerspectiveCameraComponent = .init()) {
        let camera = Entity(components: [WrappedPerspectiveCameraComponent(value: perspectiveCamera)])
        camera.transform = transform
        cameras.append(camera)
    }

    func updateCameras() {
        for camera in cameras {
            let c = camera.components[PointCloudRenderer.CameraComponent.self] ?? PointCloudRenderer.CameraComponent(views: [])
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

    struct CameraViewUpdateSystem: System {
        static let query = EntityQuery(where: .has(PointCloudRenderer.CameraComponent.self))
        init(scene: RealityKit.Scene) {}
        func update(context: SceneUpdateContext) {
            context.entities(matching: Self.query, updatingSystemWhen: .rendering).forEach { e in
                let oldC = e.components[PointCloudRenderer.CameraComponent.self]!
                var c = oldC
                defer {
                    if c != oldC {
                        e.components.set(c)
                    }
                }
                let originFromCamera = e.transformMatrix(relativeTo: nil)
                let cameraFromOrigin = originFromCamera.inverse

                if let pc = e.components[PerspectiveCameraComponent.self] ?? e.components[WrappedPerspectiveCameraComponent.self]?.value {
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
            }
        }
    }

    func cameraControlGesture(_ gestureState: GestureState<Transform?>, orbitSensitivity: Float = 0.005) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global).updating(gestureState) { [weak self] value, state, transaction in
            guard let self else { return }
            if state == nil {
                state = mainCamera.transform
            }
            let forward = simd_act(state!.rotation, SIMD3<Float>(0, 0, -1))
            let right = simd_act(state!.rotation, SIMD3<Float>(1, 0, 0))
            let up = simd_act(state!.rotation, SIMD3<Float>(0, 1, 0))

            let targetDistance: Float = 5
            let target = state!.translation + forward * targetDistance

            let pitch = Transform(rotation: .init(angle: -Float(value.translation.height) * orbitSensitivity, axis: right)).matrix
            let yaw = Transform(rotation: .init(angle: -Float(value.translation.width) * orbitSensitivity, axis: up)).matrix
            mainCamera.transform = Transform(matrix: pitch * yaw * state!.matrix)
            mainCamera.look(at: target, from: mainCamera.transform.translation, upVector: up, relativeTo: mainCamera.parent)
        }
        .exclusively(before: MagnifyGesture(minimumScaleDelta: 0).updating(gestureState) { [weak self] value, state, transaction in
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
        })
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
