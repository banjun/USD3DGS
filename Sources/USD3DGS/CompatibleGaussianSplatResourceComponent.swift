import RealityKit
import Metal
import Synchronization

/// store splat data even for Simulator, for any urther use case.
/// for devices, use `GaussianSplatComponent.init(CompatibleGaussianSplatResourceComponent)`
/// ```swift
/// let c = CompatibleGaussianSplatResourceComponent(...buffers...)
/// entity.components.set(c)
/// #if targetEnvironment(simulator)
/// print("skipping for Simulator: `entity.components.set(try GaussianSplatComponent(c))`")
/// #else
/// entity.components.set(try GaussianSplatComponent(c))
/// #endif
/// ```
public struct CompatibleGaussianSplatResourceComponent: Component {
    public var bufferResource: CompatibleGaussianSplatResource.BufferResource
    public var isLinear: Bool
}

public extension CompatibleGaussianSplatResourceComponent {
    init(count: Int, position: LowLevelBuffer, scale: LowLevelBuffer, rotation: LowLevelBuffer, opacity: LowLevelBuffer, sh: LowLevelBuffer, degreeSH: UInt8, isLinear: Bool) {
        self.init(bufferResource: .init(
            count: count,
            position: .init(buffer: position, format: .float3, stride: 3 * 4),
            scale: .init(buffer: scale, format: .float3, stride: 3 * 4),
            rotation: .init(buffer: rotation, format: .float4, stride: 4 * 4),
            opacity: .init(buffer: opacity, format: .float, stride: 1 * 4),
            sphericalHarmonics: (.init(sh: sh, degreeSH: degreeSH), degreeSH),
        ), isLinear: isLinear)
    }
}

public struct CompatibleGaussianSplatResource {
    /// all properties are copied from  ``GaussianSplatResource.BufferResource.init``
    public struct BufferResource {
        public var count: Int
        public var position: BufferDescriptor
        public var scale: BufferDescriptor
        public var rotation: BufferDescriptor
        public var opacity: BufferDescriptor
        public var sphericalHarmonics: (bufferDescriptor: BufferDescriptor, degree: UInt8)
    }
    public struct BufferDescriptor { // non-Sendable, as LowLevelBuffer is non-Sendable
        public var buffer: LowLevelBuffer
        public var format: MTLAttributeFormat
        public var stride: Int
        public var offset: Int = 0
    }
}

public extension CompatibleGaussianSplatResource.BufferDescriptor {
    init(sh buffer: LowLevelBuffer, degreeSH: UInt8) {
        self.init(buffer: buffer, format: .float3, stride: 3 * 4 * Int((degreeSH + 1) * (degreeSH + 1)))
    }
}

#if targetEnvironment(simulator)
#else

public extension GaussianSplatComponent {
    @MainActor init(_ c: CompatibleGaussianSplatResourceComponent) throws {
        self.init(try .init(c.bufferResource, isLinear: c.isLinear))
    }
}

public extension GaussianSplatResource {
    @MainActor convenience init(_ r: CompatibleGaussianSplatResource.BufferResource, isLinear: Bool) throws {
        let r = try BufferResource(
            count: r.count,
            position: .init(r.position),
            scale: .init(r.scale),
            rotation: .init(r.rotation),
            opacity: .init(r.opacity),
            sphericalHarmonics: (.init(r.sphericalHarmonics.bufferDescriptor), .init(rawValue: r.sphericalHarmonics.degree) ?? .zero),
        )
        self.init(r)

        scaleActivation = isLinear ? .identity : .exponential
        opacityActivation = isLinear ? .identity : .sigmoid
    }
}

public extension GaussianSplatResource.BufferDescriptor {
    init(_ d: CompatibleGaussianSplatResource.BufferDescriptor) {
        self.init(buffer: d.buffer, format: d.format, stride: d.stride, offset: d.offset)
    }
}

#endif
