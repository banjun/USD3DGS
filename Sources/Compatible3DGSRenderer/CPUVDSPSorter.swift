// NOTE: use faster one, from radix sort (CPURadixSorter) / vDSP sort (CPUVDSPSorter)
// LLM generated, possibly can be replaced with a compute shader
import Accelerate
import simd

final class CPUVDSPSorter {
    enum Order {
        case backToFront
        case frontToBack
    }

    let capacity: Int
    let order: Order

    private var depths: [Float]
    private var sortedLocalIndices: [vDSP_Length]

    init(capacity: Int, order: Order) {
        precondition(capacity >= 0)

        self.capacity = capacity
        self.order = order

        depths = [Float](repeating: 0, count: capacity)
        sortedLocalIndices = [vDSP_Length](repeating: 0, count: capacity)
    }

    func sort(
        indices: UnsafeBufferPointer<UInt32>,
        posPtr: UnsafeBufferPointer<Float>,
        viewFromModel: simd_float4x4,
        outPtr: UnsafeMutableBufferPointer<UInt32>
    ) {
        let count = indices.count
        guard count > 0 else { return }

        precondition(count <= capacity)
        precondition(outPtr.count >= count)
        precondition(capacity <= posPtr.count / 3)

        if count == 1 {
            outPtr[0] = indices[0]
            return
        }

        let m = viewFromModel
        let zX = m.columns.0.z
        let zY = m.columns.1.z
        let zZ = m.columns.2.z
        let zW = m.columns.3.z

        let direction: Int32
        switch order {
        case .backToFront:
            direction = 1
        case .frontToBack:
            direction = -1
        }

        for i in 0..<count {
            let splatIndex = Int(indices[i])
            let p = splatIndex * 3

            depths[i] =
                posPtr[p]     * zX +
                posPtr[p + 1] * zY +
                posPtr[p + 2] * zZ +
                zW

            sortedLocalIndices[i] = vDSP_Length(i)
        }

        depths.withUnsafeBufferPointer { depthBuffer in
            sortedLocalIndices.withUnsafeMutableBufferPointer { indexBuffer in
                vDSP_vsorti(
                    depthBuffer.baseAddress!,
                    indexBuffer.baseAddress!,
                    nil,
                    vDSP_Length(count),
                    direction
                )
            }
        }

        for i in 0..<count {
            outPtr[i] = indices[Int(sortedLocalIndices[i])]
        }
    }
}
