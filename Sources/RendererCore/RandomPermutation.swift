import Foundation

/// A lightweight pseudorandom permutation over 0..<maxValue.
///
/// Uses an affine permutation modulo a power of two,
/// restricted to the requested range via cycle walking.
///
/// Cycle walking reference:
/// Black & Rogaway, "Ciphers with Arbitrary Finite Domains" (2002)
/// https://www.cs.ucdavis.edu/~rogaway/papers/subset.pdf
public struct CycleWalkingLCGPermutation {
    let maxValue: UInt32
    private let mask: UInt32
    private let multiplier: UInt32
    private let offset: UInt32

    public init(maxValue: UInt32, seed: UInt32 = .random(in: .min ... .max)) {
        precondition(maxValue > 0)

        self.maxValue = maxValue
        self.mask = UInt32.max >> (maxValue - 1).leadingZeroBitCount
        self.multiplier = (seed &* 0x9e3779b9) | 1
        self.offset = seed &* 0x85ebca6b
    }

    public func permute(_ index: UInt32) -> UInt32 {
        precondition(index < maxValue)

        var x = index
        repeat {
            x = (x &* multiplier &+ offset) & mask
        } while x >= maxValue

        return x
    }
}
