import RealityKit
import ARKit

public struct CameraOrientationAlignedBillboardComponent: Component {
    // set either of camera / deviceAnchor
    public var camera: Entity?
    public var deviceAnchor: DeviceAnchor?

    @MainActor public var originFromCamera: simd_float4x4? {
        (camera?.isEnabledInHierarchy == true ? camera?.transformMatrix(relativeTo: nil) : nil) ?? deviceAnchor?.originFromAnchorTransform
    }
    public init(camera: Entity? = nil) {
        self.camera = camera
    }
}
/// Provides camera orientation aligned billboard, which is stable around any view angle, but not always exactly facing to the camera.
/// Standard RealityKit.BillboardComponents provides view-facing billboard, which uses relative positions from camera to entity and might be unstable from top view angle, due to Hairy Ball Theorem.
public struct CameraOrientationAlignedBillboardSystem: System {
    static let billboardQuery = EntityQuery(where: .has(CameraOrientationAlignedBillboardComponent.self))
    public init(scene: Scene) {}
    public func update(context: SceneUpdateContext) {
        context.entities(matching: Self.billboardQuery, updatingSystemWhen: .rendering).forEach { e in
            guard e.isEnabledInHierarchy else { return }
            let c = e.components[CameraOrientationAlignedBillboardComponent.self]!
            guard let originFromCamera = c.originFromCamera else { return }
            e.setOrientation(simd_quatf(originFromCamera), relativeTo: nil)
        }
    }
}

