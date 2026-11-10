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
            VStack(alignment: .leading) {
#if os(visionOS)
                files()
                let textureHeight: Float = 0.1
#else
                preview()
                    .overlay(alignment: .topLeading) {
                        Text("RealityKit RealityView").font(.headline).padding()
                    }
                let textureHeight: Float = 1
#endif
                Divider()
                Text("Custom Renderers").font(.headline).padding()
                Cameras(textureHeight: textureHeight)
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
#if os(visionOS)
        .ornament(attachmentAnchor: .scene(.top), contentAlignment: .bottom) {
            @Bindable var previewModel = previewModel
            HStack {
                GroupBox {
                    Toggle("RealityKit.3DGS", systemImage: "circle.dotted", isOn: $previewModel.renderingOptions.isRealityKit3DGSEnabled)
                    Toggle("Compatible.3DGS", systemImage: "circle.dashed", isOn: $previewModel.renderingOptions.isCompatible3DGSEnabled)
                    Toggle("PointCloud", systemImage: "circle.hexagongrid", isOn: $previewModel.renderingOptions.isPointCloudEnabled)
                }
                Button("Open...", systemImage: "square.and.arrow.down") {
                    isFileImporterPresented = true
                }
                ToggleImmersiveSpaceButton()
            }
            .toggleStyle(.switch)
            .padding()
            .padding(.horizontal)
            .glassBackgroundEffect()
        }
#else
        .toolbar {
            ToolbarItem {
                Toggle("RealityKit.3DGS", systemImage: "circle.dotted", isOn: $previewModel.renderingOptions.isRealityKit3DGSEnabled)
            }
            ToolbarItem {
                Toggle("Compatible.3DGS", systemImage: "circle.dashed", isOn: $previewModel.renderingOptions.isCompatible3DGSEnabled)
            }
            ToolbarItem {
                Toggle("PointCloud", systemImage: "circle.hexagongrid", isOn: $previewModel.renderingOptions.isPointCloudEnabled)
            }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button("Open", systemImage: "square.and.arrow.down") {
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

    @ViewBuilder func preview() -> some View {
        Preview()
            .environment(previewModel)
            .onChange(of: appModel.usds.map(\.url), initial: true) {
                previewModel.usds = appModel.usds
            }
    }

    struct Cameras: View {
        @Environment(PreviewModel.self) private var previewModel
        var textureHeight: Float = 1
        var body: some View {
            ScrollView(.horizontal) {
                HStack(alignment: .top) {
                    ForEach(previewModel.textures.enumerated(), id: \.offset) { i, texture in
                        VStack(alignment: .leading) {
                            if let texture {
                                RealityView { content in
                                    let aspect = Float(texture.descriptor.width) / Float(texture.descriptor.height)
                                    let width = textureHeight / aspect

                                    let board = ModelEntity(mesh: .generatePlane(width: width, height: textureHeight))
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


