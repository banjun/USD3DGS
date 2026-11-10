import USDKit
import simd
import RealityKit

extension Transform {
    nonisolated init(_ matrix: USDValue.Matrix4d) {
        self.init(projectiveTransform: matrix.projectiveTransform)
    }
    nonisolated init(_ matrix: simd_double4x4) {
        self.init(matrix: .init(columns: (
            SIMD4<Float>(Float(matrix.columns.0.x), Float(matrix.columns.0.y), Float(matrix.columns.0.z), Float(matrix.columns.0.w)),
            SIMD4<Float>(Float(matrix.columns.1.x), Float(matrix.columns.1.y), Float(matrix.columns.1.z), Float(matrix.columns.1.w)),
            SIMD4<Float>(Float(matrix.columns.2.x), Float(matrix.columns.2.y), Float(matrix.columns.2.z), Float(matrix.columns.2.w)),
            SIMD4<Float>(Float(matrix.columns.3.x), Float(matrix.columns.3.y), Float(matrix.columns.3.z), Float(matrix.columns.3.w)),
        )))
    }
}

extension USDValue.Matrix4d {
    nonisolated init(_ transform: Transform) {
        self.init(.init(transform.matrix))
    }
}

extension simd_double4x4 {
    nonisolated init(_ matrix: USDValue.Matrix4d) {
        let c0 = matrix[column: 0]
        let c1 = matrix[column: 1]
        let c2 = matrix[column: 2]
        let c3 = matrix[column: 3]
        self.init(columns: (
            SIMD4<Double>(Double(c0[0]), Double(c0[1]), Double(c0[2]), Double(c0[3])),
            SIMD4<Double>(Double(c1[0]), Double(c1[1]), Double(c1[2]), Double(c1[3])),
            SIMD4<Double>(Double(c2[0]), Double(c2[1]), Double(c2[2]), Double(c2[3])),
            SIMD4<Double>(Double(c3[0]), Double(c3[1]), Double(c3[2]), Double(c3[3]))
        ))
    }
}

public extension USDPrim {
    func originFromPrimTransform(at timeCode: USDStage.TimeCode = .default) -> Transform {
        Transform(originFromPrimTransform(at: timeCode))
    }
    func originFromPrimTransform(at timeCode: USDStage.TimeCode = .default) -> simd_double4x4 {
        let local = transform(at: timeCode).map {simd_double4x4($0)} ?? matrix_identity_double4x4
        let parents = parent?.originFromPrimTransform(at: timeCode) ?? matrix_identity_double4x4
        return parents * local
    }
}
