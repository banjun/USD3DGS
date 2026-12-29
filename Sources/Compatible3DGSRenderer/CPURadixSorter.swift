// NOTE: use faster one, from radix sort (CPURadixSorter) / vDSP sort (CPUVDSPSorter)
// LLM generated, possibly can be replaced with a compute shader
import Foundation
//import Accelerate
import Metal
import simd

final class CPURadixSorter {
    enum Order {
        case backToFront
        case frontToBack
    }

    let capacity: Int
    let order: Order

    private var radixKeys: [UInt32]
    private var indicesCurrent: [UInt32]
    private var indicesNext: [UInt32]
    private var histogram = [Int](repeating: 0, count: 2048)

    init(capacity: Int, order: Order) {
        self.capacity = capacity
        self.order = order
        radixKeys = [UInt32](repeating: 0, count: capacity)
        indicesCurrent = [UInt32](repeating: 0, count: capacity)
        indicesNext = [UInt32](repeating: 0, count: capacity)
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
        precondition(count <= Int(UInt32.max))
        precondition(outPtr.count >= count)
        precondition(posPtr.count >= capacity * 3)

        if count == 1 {
            outPtr[0] = indices[0]
            return
        }

        let m = viewFromModel
        let zX = m.columns.0.z
        let zY = m.columns.1.z
        let zZ = m.columns.2.z
        let zW = m.columns.3.z

        let reverse: Bool
        switch order {
        case .backToFront:
            reverse = false
        case .frontToBack:
            reverse = true
        }

        for i in 0..<count {
            let p = Int(indices[i]) * 3
            let depth =
                posPtr[p]     * zX +
                posPtr[p + 1] * zY +
                posPtr[p + 2] * zZ +
                zW

            let bits = depth.bitPattern
            let ascendingKey =
                (bits & 0x8000_0000) != 0
                ? ~bits
                : (bits ^ 0x8000_0000)

            radixKeys[i] = reverse ? ~ascendingKey : ascendingKey
            indicesCurrent[i] = UInt32(i)
        }

        radixKeys.withUnsafeBufferPointer { keys in
            indicesCurrent.withUnsafeMutableBufferPointer { current in
                indicesNext.withUnsafeMutableBufferPointer { next in
                    histogram.withUnsafeMutableBufferPointer { hist in
                        radixPass(
                            input: current, output: next, keys: keys,
                            histogram: hist, count: count, shift: 0, bits: 11
                        )
                        radixPass(
                            input: next, output: current, keys: keys,
                            histogram: hist, count: count, shift: 11, bits: 11
                        )
                        radixPass(
                            input: current, output: next, keys: keys,
                            histogram: hist, count: count, shift: 22, bits: 10
                        )

                        for i in 0..<count {
                            outPtr[i] = indices[Int(next[i])]
                        }
                    }
                }
            }
        }
    }

    private func radixPass(
        input: UnsafeMutableBufferPointer<UInt32>,
        output: UnsafeMutableBufferPointer<UInt32>,
        keys: UnsafeBufferPointer<UInt32>,
        histogram: UnsafeMutableBufferPointer<Int>,
        count: Int,
        shift: Int,
        bits: Int
    ) {
        let bucketCount = 1 << bits
        let mask = UInt32(bucketCount - 1)

        for bucket in 0..<bucketCount {
            histogram[bucket] = 0
        }

        for i in 0..<count {
            let localIndex = Int(input[i])
            let bucket = Int((keys[localIndex] >> shift) & mask)
            histogram[bucket] += 1
        }

        var sum = 0
        for bucket in 0..<bucketCount {
            let bucketCount = histogram[bucket]
            histogram[bucket] = sum
            sum += bucketCount
        }

        for i in 0..<count {
            let localIndex = input[i]
            let bucket = Int((keys[Int(localIndex)] >> shift) & mask)
            let destination = histogram[bucket]
            output[destination] = localIndex
            histogram[bucket] = destination + 1
        }
    }
}
