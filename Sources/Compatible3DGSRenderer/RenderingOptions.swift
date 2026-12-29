import Foundation

public struct RenderingOptions: OptionSet, Hashable, Sendable {
    public var rawValue: UInt32
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
    public static let sh0 = Self(rawValue: 1 << 0)
    public static let sh1 = Self(rawValue: 1 << 1)
    public static let sh2 = Self(rawValue: 1 << 2)
    public static let sh3 = Self(rawValue: 1 << 3)
    public static let all: RenderingOptions = [.sh0, .sh1, .sh2, .sh3]
}
