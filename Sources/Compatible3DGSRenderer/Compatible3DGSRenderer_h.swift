import Metal
import simd

// should match with metal file, or use bridging header contained in another target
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

// should match with metal file
public struct FragmentUniforms: Hashable, Sendable {
    public var cutoffAlpha: Float // = 0 ~ 0.005;
    public var sharpen: Float // = 0.85 ~ 1;
}
