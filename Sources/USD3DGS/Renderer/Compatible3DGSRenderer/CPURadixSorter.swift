// LLM generated
import Foundation
import Accelerate
import Metal
import simd

final class CPURadixSorter {
    let capacity: Int
    let order: Order

    enum Order {
        case backToFront
        case frontToBack
    }

    private var depths: [Float]
    private var radixKeys: [UInt32]

    private var indicesCurrent: [UInt32]
    private var indicesNext: [UInt32]

    private var histogram = [Int](repeating: 0, count: 65536)
    private var offsets = [Int](repeating: 0, count: 65536)

    init(capacity: Int, order: Order) {
        self.capacity = capacity
        self.order = order

        depths = [Float](repeating: 0, count: capacity)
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

        guard count > 0 else {
            return
        }

        precondition(count <= capacity)
        precondition(outPtr.count >= count)
        precondition(posPtr.count >= capacity * 3)

        let m = viewFromModel

        let zX = m.columns.0.z
        let zY = m.columns.1.z
        let zZ = m.columns.2.z
        let zW = m.columns.3.z

        for i in 0..<count {
            let splatIndex = Int(indices[i])
            let p = splatIndex * 3

            let x = posPtr[p]
            let y = posPtr[p + 1]
            let z = posPtr[p + 2]

            depths[i] =
            x * zX +
            y * zY +
            z * zZ +
            zW
        }

        for i in 0..<count {
            let rawBits = depths[i].bitPattern

            let radixKey =
            (rawBits & 0x8000_0000 != 0)
            ? ~rawBits
            : (rawBits ^ 0x8000_0000)

            radixKeys[i] = switch order {
            case .backToFront:
                radixKey
            case .frontToBack:
                ~radixKey
            }
        }

        for i in 0..<count {
            indicesCurrent[i] = UInt32(i)
        }

        histogram.withUnsafeMutableBufferPointer {
            $0.initialize(repeating: 0)
        }

        for i in 0..<count {
            let key = Int(radixKeys[i] & 0xFFFF)
            histogram[key] += 1
        }

        var sum = 0

        for i in 0..<65536 {
            offsets[i] = sum
            sum += histogram[i]
        }

        for i in 0..<count {
            let key = Int(radixKeys[i] & 0xFFFF)
            let dest = offsets[key]

            indicesNext[dest] = indicesCurrent[i]

            offsets[key] += 1
        }

        histogram.withUnsafeMutableBufferPointer {
            $0.initialize(repeating: 0)
        }

        for i in 0..<count {
            let localIndex = Int(indicesNext[i])
            let key = Int((radixKeys[localIndex] >> 16) & 0xFFFF)

            histogram[key] += 1
        }

        sum = 0

        for i in 0..<65536 {
            offsets[i] = sum
            sum += histogram[i]
        }

        for i in 0..<count {
            let localIndex = indicesNext[i]
            let key = Int(
                (radixKeys[Int(localIndex)] >> 16) & 0xFFFF
            )

            let dest = offsets[key]

            indicesCurrent[dest] = localIndex

            offsets[key] += 1
        }

        for i in 0..<count {
            let localIndex = Int(indicesCurrent[i])
            outPtr[i] = indices[localIndex]
        }
    }
}
