import USDKit
import RealityKit

public extension CompatibleGaussianSplatResourceComponent {
    nonisolated init(splatPrim: USDFile.SplatPrim) async throws {
        guard let count = splatPrim.count,
              let positions = splatPrim.positions, positions.count == count,
              let scales = splatPrim.scales, scales.count == count,
              let orientations = splatPrim.orientations, orientations.count == count,
              let opacities = splatPrim.opacities, opacities.count == count,
              let shCoeffs = splatPrim.radianceSphericalHarmonicsCoefficients,
              let shDegrees = splatPrim.radianceSphericalHarmonicsDegree else {
            // TODO: currently supports only floats, not for half floats version yet
            throw USDFile.SplatPrim.Error.invalid
        }
        let shCoeffsCount = count * Int((shDegrees + 1) * (shDegrees + 1))
        guard shCoeffs.count == shCoeffsCount else {
            throw USDFile.SplatPrim.Error.invalid
        }

        func aligned(_ byteCount: Int) -> Int { (byteCount + 15) & ~0xF }

        let positionsBuffer = try LowLevelBuffer(descriptor: .init(capacity: aligned(count * MemoryLayout<SIMD3<Float>>.stride), sizeMultiple: 16))
        positionsBuffer.withUnsafeMutableBytes {
            let p = $0.baseAddress!.assumingMemoryBound(to: Float.self)
            for i in 0..<count {
                p[i * 3 + 0] = positions[i].x
                p[i * 3 + 1] = positions[i].y
                p[i * 3 + 2] = positions[i].z
            }
        }

        let scaleBuffer = try LowLevelBuffer(descriptor: .init(capacity: aligned(count * MemoryLayout<SIMD3<Float>>.stride), sizeMultiple: 16))
        scaleBuffer.withUnsafeMutableBytes {
            let p = $0.baseAddress!.assumingMemoryBound(to: Float.self)
            for i in 0..<count {
                p[i * 3 + 0] = scales[i].x
                p[i * 3 + 1] = scales[i].y
                p[i * 3 + 2] = scales[i].z
            }
        }

        let rotationBuffer = try LowLevelBuffer(descriptor: .init(capacity: aligned(count * MemoryLayout<SIMD4<Float>>.stride), sizeMultiple: 16))
        rotationBuffer.withUnsafeMutableBytes {
            let p = $0.baseAddress!.assumingMemoryBound(to: Float.self)
            for i in 0..<count {
                p[i * 4 + 0] = orientations[i].real
                p[i * 4 + 1] = orientations[i].imaginary.x
                p[i * 4 + 2] = orientations[i].imaginary.y
                p[i * 4 + 3] = orientations[i].imaginary.z
            }
        }

        let opacityBuffer = try LowLevelBuffer(descriptor: .init(capacity: aligned(count * MemoryLayout<Float>.stride), sizeMultiple: 16))
        opacityBuffer.withUnsafeMutableBytes {
            let p = $0.baseAddress!.assumingMemoryBound(to: Float.self)
            for i in 0..<count {
                p[i] = opacities[i]
            }
        }

        let shBuffer = try LowLevelBuffer(descriptor: .init(capacity: aligned(shCoeffsCount * MemoryLayout<SIMD3<Float>>.stride), sizeMultiple: 16))
        shBuffer.withUnsafeMutableBytes {
            let p = $0.baseAddress!.assumingMemoryBound(to: Float.self)
            for i in 0..<shCoeffsCount {
                p[i * 3 + 0] = shCoeffs[i].x
                p[i * 3 + 1] = shCoeffs[i].y
                p[i * 3 + 2] = shCoeffs[i].z
            }
        }

        self.init(
            count: count,
            position: positionsBuffer,
            scale: scaleBuffer,
            rotation: rotationBuffer,
            opacity: opacityBuffer,
            sh: shBuffer,
            degreeSH: UInt8(shDegrees),
            isLinear: true)
    }
}
