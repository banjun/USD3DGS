import RealityKit

public struct CameraProjectionTargetComponent: Component {
    public var target: Entity?
    public init(target: Entity? = nil) {
        self.target = target
    }
}
public struct CameraProjectionTargetBillboardComponent: Component {
    public var lt: SIMD3<Float>
    public var lb: SIMD3<Float>
    public var rb: SIMD3<Float>
    public var rt: SIMD3<Float>
    public var zNear: Float
    public var zFar: Float
    public init(lt: SIMD3<Float>, lb: SIMD3<Float>, rb: SIMD3<Float>, rt: SIMD3<Float>, zNear: Float = 0.097, zFar: Float = .infinity) {
        self.lt = lt
        self.lb = lb
        self.rb = rb
        self.rt = rt
        self.zNear = zNear
        self.zFar = zFar
    }
}
