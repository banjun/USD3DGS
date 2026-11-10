import SwiftUI
import RealityKit
import USD3DGS
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var appModel
#if os(visionOS)
    private var previewModel: PreviewModel {appModel.previewModel}
#else
    @State private var previewModel = PreviewModel()
#endif
    @State private var isDropTargeted = false
    @State private var isInspectorPresented = true
    @State private var inspectorDetent: PresentationDetent = .medium
    @State private var isFileImporterPresented = false

    var body: some View {
        NavigationStack {
            HStack {
#if os(visionOS)
                files()
#endif
                VStack(alignment: .leading) {
                    preview()
                        .overlay(alignment: .topLeading) {
                            Text("RealityKit RealityView").font(.headline).padding()
                        }
                    Divider()
                    Text("Custom Renderers").font(.headline).padding()
                    Cameras()
                }
            }
        }
        .onAppear {}
#if !os(visionOS)
        .inspector(isPresented: $isInspectorPresented) {
            files()
                .presentationDragIndicator(.visible)
                .presentationDetents([.large, .medium, .height(64)], selection: $inspectorDetent)
                .presentationBackgroundInteraction(.enabled)
        }
#endif
        .fileImporter(isPresented: $isFileImporterPresented, allowedContentTypes: [.usd, .usdz], allowsMultipleSelection: true) {
            appModel.openFileImporterResult($0)
        }
        .dropDestination(for: USDTransferable.self, action: { items, session in
            appModel.openURLs(items.map(\.url))
            return true
        }, isTargeted: {isDropTargeted = $0})
        .overlay {
            ConcentricRectangle().stroke(isDropTargeted ? Color.accentColor : .clear, lineWidth: 4)
        }
        .windowStatusBar {
            LabeledContent("GPU Duration", value: previewModel.gpuCommandBufferDuration?.formatted(.units(allowed: [.milliseconds], width: .abbreviated)) ?? "-")
        }
        .environment(previewModel)
    }

    @ViewBuilder func files() -> some View {
        VStack {
            if appModel.usds.isEmpty {
                ContentUnavailableView("Open USD (Drag & Drop)", systemImage: "document")
            } else {
                VStack(alignment: .leading) {
                    Text("Entities").font(.caption)
                    List(appModel.usds, id: \.url) { usd in
                        Text(usd.url.lastPathComponent).font(.headline)
                        VStack {
                            ForEach(usd.splatPrims, id: \.self) { splatPrim in
                                LabeledContent("PrimPath", value: splatPrim.primPath)
                                LabeledContent("Splats", value: splatPrim.count?.formatted() ?? "-")
                                LabeledContent("SH Degress", value: splatPrim.radianceSphericalHarmonicsDegree?.formatted() ?? "-")
                            }
                            .font(.body)
                        }
                        .padding(.horizontal)
                    }
                }
            }

#if os(visionOS)
            HStack {
                Button("Open Files...") {
                    isFileImporterPresented = true
                }
                .padding()
                ToggleImmersiveSpaceButton()
                    .padding()
            }
#endif

            if !appModel.errors.isEmpty {
                VStack(alignment: .leading) {
                    Text("Load Errors").font(.caption)
                    List(appModel.errors.enumerated(), id: \.offset) { offset, error in
                        Text("❌ \(String(describing: error))")
                    }
                }
            }
        }
    }

    @State private var textureViewEntityRoot = Entity()
    @ViewBuilder func preview() -> some View {
#if os(visionOS)
        RealityView { content in
            content.add(textureViewEntityRoot)
            let layoutGuide = ModelEntity(mesh: .generateBox(width: 0.5, height: 0.5, depth: 0.001), materials: [])
            layoutGuide.isEnabled = false
            content.add(layoutGuide)
        }
        .realityViewLayoutBehavior(.fixedSize)
        .onChange(of: previewModel.pointCloudRendererTexture, initial: true) {_, texture in
            if let texture {
                Task.immediate {
                    let aspect = if let projection = previewModel.pointCloudRenderer?.viewProjectionMatrixProvider?.queryViewProjectionMatrix(at: CACurrentMediaTime()).views.first?.projectionFromView {
                        projection.columns.0.x / projection.columns.1.y
                    } else {
                        Float(texture.width) / Float(texture.height)
                    }
                    textureViewEntityRoot.children.removeAll()
                    let m = try! await ShaderGraphMaterial.unlit(texture2DArray: texture, premultipliedAlpha: true, rgbGamma: 2.2, edgeFalloff: 0)
                    let board = ModelEntity(mesh: .generateBox(width: 0.5, height: 0.5 / aspect, depth: 0.001), materials: [m])
                    textureViewEntityRoot.addChild(board)
                }
            }
        }
#else
        Preview()
            .environment(previewModel)
            .onChange(of: appModel.usds.map(\.url), initial: true) {
                previewModel.usds = appModel.usds
            }
            .toolbar {
                ToolbarItem {
                    Button("Open") {
#if !os(macOS)
                        isInspectorPresented = false
#endif
                        isFileImporterPresented = true
                    }
                }
                ToolbarSpacer(.fixed)
                ToolbarItem {
                    Button("Entities", systemImage: "slider.horizontal.3") {isInspectorPresented.toggle()}
                        .buttonBorderShape(.circle)
                }
            }
#endif
    }

    struct Cameras: View {
        @Environment(PreviewModel.self) private var previewModel
        var body: some View {
            ScrollView(.horizontal) {
                HStack(alignment: .top) {
                    let height: Float = 1
                    ForEach(previewModel.textures.enumerated(), id: \.offset) { i, texture in
                        VStack(alignment: .leading) {
                            if let texture {
                                RealityView { content in
                                    let aspect = Float(texture.descriptor.width) / Float(texture.descriptor.height)
                                    let width = height / aspect

                                    let board = ModelEntity(mesh: .generatePlane(width: width, height: height))
                                    content.add(board)
                                    var m = try! await ShaderGraphMaterial.unlit(texture2DArray: TextureResource(from: texture))
                                    m.readsDepth = false
                                    m.writesDepth = false
                                    board.model!.materials = [m]
                                }
                            }
                            TransformMatrixField3D(transform: previewModel.cameraTransformBinding(at: i))
                            PerspectiveCameraParametersView(value: previewModel.cameraPerspectiveCameraComponentBinding(at: i))
                        }
                        .font(.body.scaled(by: 0.75))
                        .overlay(alignment: .topLeading) {
                            Text("Camera \(i)").font(.caption).padding(2)
                        }
                    }
                    .realityViewLayoutBehavior(.fixedSize)
                    // .border(.gray)
                    GroupBox {
                        Button("Add Camera", systemImage: "plus") {
                            previewModel.addCamera(transform: .init(translation: [0, 0, 5]))
                        }
                    }
                    .frame(minHeight: 256)
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
        }
    }
}


