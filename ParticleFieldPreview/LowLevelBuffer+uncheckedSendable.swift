import USD3DGS
/// This type uses `@unchecked Sendable` because `LowLevelBuffer` does not
/// conform to `Sendable`.
extension USD3DGS.CompatibleGaussianSplatResourceComponent: @retroactive @unchecked Sendable {}
