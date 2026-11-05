import SwiftUI
import RealityKit
import Observation
import USDKit
import USD3DGS

@Observable @MainActor final class PreviewModel {
    let root = Entity()
    var realityViewContent: (any RealityViewContentProtocol)? {
        didSet {
            realityViewContent?.add(root)
        }
    }

    var isLoading = false
    var usds: [USDFile] = [] {didSet {Task.immediate {await createEntities()}}}

    let axes: Entity

    init() {
        axes = Entity()
        axes.name = "axes"
        var axisMaterial = UnlitMaterial(color: .init(white: 0.5, alpha: 1))
        axisMaterial.faceCulling = .none
        axes.addChild(ModelEntity(mesh: .generatePlane(width: 100, depth: 0.1), materials: [axisMaterial]))
        axes.addChild(ModelEntity(mesh: .generatePlane(width: 0.1, depth: 100), materials: [axisMaterial]))
    }

    func didAppear() async {
        isLoading = true
        defer { isLoading = false }

        root.position = [0, 0, -1]

        await createEntities()
    }

    func didDisappear() async {
        root.children.removeAll()
        isLoading = false
    }

    func createEntities() async {
        NSLog("%@", "\(#function), usds.count = \(usds.count)")
        root.children.removeAll()
        root.addChild(axes)

        for usd in usds {
            for splatPrim in usd.splatPrims {
                let e = Entity()
                e.name = usd.url.lastPathComponent
                e.position = SIMD3<Float>(.random(in: -1...1),
                                          -(splatPrim.extent.flatMap { extent in
                    extent.map(\.y).min()
                } ?? 0),
                                          .random(in: -1...1))
                e.transform.rotation = .init(angle: .pi, axis: [1, 0, 0])
                root.addChild(e)

                do {
                    let c = try await Task.detached {
                        try await CompatibleGaussianSplatResourceComponent(splatPrim: splatPrim)
                    }.value
                    e.components.set(c)
#if !targetEnvironment(simulator)
                    e.components.set(try GaussianSplatComponent(c))
#endif
                } catch _ {
                    e.addChild(ModelEntity(mesh: .generateBox(size: 0.05))) // error box
                }
            }
        }
    }
}
