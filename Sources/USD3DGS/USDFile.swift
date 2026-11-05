import Foundation
import USDKit

extension USDToken {
    static let particleField3DGaussianSplatSchema: USDToken = "ParticleField3DGaussianSplat"
}

public struct USDFile {
    public var url: URL
    public var stage: USDStage
    public var splatPrims: [SplatPrim]
    // see also this and the sibling pages https://openusd.org/dev/user_guides/schemas/usdVol/ParticleField.html
    public struct SplatPrim: Hashable {
        /// underlying prim
        public var prim: USDPrim
        public var primPath: String {String(describing: prim.path)} // no api for prim as String?

        public var extent: USDArray<USDValue.Vec3f>? {prim["extent", as: USDArray<USDValue.Vec3f>.self]}

        // https://openusd.org/dev/user_guides/schemas/usdVol/ParticleFieldPositionAttributeAPI.html
        public var positions: USDArray<USDValue.Vec3f>? {prim["positions", as: USDArray<USDValue.Vec3f>.self]}
        public var positionsh: USDArray<USDValue.Vec3h>? {prim["positionsh", as: USDArray<USDValue.Vec3h>.self]}

        // https://openusd.org/dev/user_guides/schemas/usdVol/ParticleFieldOrientationAttributeAPI.html
        public var orientations: USDArray<USDValue.Quatf>? {prim["orientations", as: USDArray<USDValue.Quatf>.self]}
        public var orientationsh: USDArray<USDValue.Quath>? {prim["orientationsh", as: USDArray<USDValue.Quath>.self]}

        // https://openusd.org/dev/user_guides/schemas/usdVol/ParticleFieldScaleAttributeAPI.html
        public var scales: USDArray<USDValue.Vec3f>? {prim["scales", as: USDArray<USDValue.Vec3f>.self]}
        public var scalesh: USDArray<USDValue.Vec3h>? {prim["scalesh", as: USDArray<USDValue.Vec3h>.self]}

        // https://openusd.org/dev/user_guides/schemas/usdVol/ParticleFieldOpacityAttributeAPI.html
        public var opacities: USDArray<Float>? {prim["opacities", as: USDArray<Float>.self]}
        public var opacitiesh: USDArray<Float16>? {prim["opacitiesh", as: USDArray<Float16>.self]}

        // https://openusd.org/dev/user_guides/schemas/usdVol/ParticleFieldSphericalHarmonicsAttributeAPI.html
        public var radianceSphericalHarmonicsCoefficients: USDArray<USDValue.Vec3f>? {prim["radiance:sphericalHarmonicsCoefficients", as: USDArray<USDValue.Vec3f>.self]}
        public var radianceSphericalHarmonicsCoefficientsh: USDArray<USDValue.Vec3h>? {prim["radiance:sphericalHarmonicsCoefficientsh", as: USDArray<USDValue.Vec3h>.self]}
        public var radianceSphericalHarmonicsDegree: Int32? {prim["radiance:sphericalHarmonicsDegree", as: Int32.self]}

        public init(_ prim: USDPrim) {
            self.prim = prim
        }

        public var count: Int? {
            positions?.count ?? positionsh?.count
        }

        public enum Error: Swift.Error {
            case invalid
        }
    }

    public init(url: URL) async throws {
        self.url = url
        self.stage = try USDStage.open(url, loadingPayloads: .all)

        splatPrims = stage.descendants.filter {$0.isSchema(.particleField3DGaussianSplatSchema)}.map(SplatPrim.init)
    }
}

