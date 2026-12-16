import SwiftUI
import RealityKit
import USD3DGS
import UniformTypeIdentifiers
import Compatible3DGSRenderer
import PointCloudRenderer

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
                HStack(alignment: .top) {
                    VStack(alignment: .leading) {
                        files()
                        let textureHeight: Float = 0.1
                        Divider()
                        Text("Custom Renderers").font(.headline).padding()
                        Cameras(textureHeight: textureHeight)
                    }
                    Divider()
                    VStack {
                        GroupBox {
                            @Bindable var previewModel = previewModel
                            Toggle("RealityKit.3DGS", systemImage: "circle.dotted", isOn: $previewModel.renderingOptions.isRealityKit3DGSEnabled)
                            Toggle("Compatible.3DGS", systemImage: "circle.dashed", isOn: $previewModel.renderingOptions.isCompatible3DGSEnabled)
                            Toggle("PointCloud", systemImage: "circle.hexagongrid", isOn: $previewModel.renderingOptions.isPointCloudEnabled)
                        }
                        GroupBox {
                            renderingOptions()
                        }
                    }
                    .padding()
                }
#else
                preview()
                    .overlay(alignment: .topLeading) {
                        Text("RealityKit RealityView").font(.headline).padding()
                    }
                let textureHeight: Float = 1
                Divider()
                Text("Custom Renderers").font(.headline).padding()
                Cameras(textureHeight: textureHeight)
#endif
            }
#if os(visionOS)
        .ornament(attachmentAnchor: .scene(.top), contentAlignment: .bottom) {
            @Bindable var previewModel = previewModel
            HStack {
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
        }
        .onAppear {}
#if !os(visionOS)
        .inspector(isPresented: $isInspectorPresented) {
            ScrollView(.vertical) {
                GroupBox {
                    renderingOptions()
                }
                .padding()
                Divider()
                files()
                    .presentationDragIndicator(.visible)
                    .presentationDetents([.large, .medium, .height(64)], selection: $inspectorDetent)
                    .presentationBackgroundInteraction(.enabled)
                    .frame(maxHeight: .infinity)
            }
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
            LabeledContent("GPU Duration", value: previewModel.gpuCommandBufferDurations.map {$0.formatted(.units(allowed: [.milliseconds], width: .abbreviated))}.joined(separator: ", "))
        }
        .environment(previewModel)
    }

    @ViewBuilder func renderingOptions() -> some View {
        @Bindable var previewModel = previewModel
        VStack(alignment: .leading) {
            Toggle("Show Board Extent", isOn: $previewModel.showsBoardExtent)
            LabeledContent("Board Width", value: previewModel.boardExtentScale.x.formatted())
            Slider(value: $previewModel.boardExtentScale.x, in: Float(0.1)...Float(10))
            LabeledContent("Board Height", value: previewModel.boardExtentScale.y.formatted())
            Slider(value: $previewModel.boardExtentScale.y, in: Float(0.1)...Float(10))

            Divider()

            Text("Compatible 3DGS Options").font(.subheadline)
            LabeledContent("Max Splats", value: previewModel.compatible3DGSOptions.maxSplatsPerEntity.formatted())
            Slider(value: .init(get: {Float(previewModel.compatible3DGSOptions.maxSplatsPerEntity)}, set: {previewModel.compatible3DGSOptions.maxSplatsPerEntity = Int($0)}), in: Float(1)...Float(100_000))
            HStack {
                Toggle("SH0", isOn: previewModel.compatible3DGSOptionsRenderingOptionsBinding(.sh0))
                Toggle("SH1", isOn: previewModel.compatible3DGSOptionsRenderingOptionsBinding(.sh1))
                Toggle("SH2", isOn: previewModel.compatible3DGSOptionsRenderingOptionsBinding(.sh2))
                Toggle("SH3", isOn: previewModel.compatible3DGSOptionsRenderingOptionsBinding(.sh3))
            }
            LabeledContent("Cutoff Alpha", value: previewModel.compatible3DGSOptions.cutoffAlpha.formatted())
            Slider(value: $previewModel.compatible3DGSOptions.cutoffAlpha, in: Float(0)...Float(1))
            LabeledContent("Sharpen", value: previewModel.compatible3DGSOptions.sharpen.formatted())
            Slider(value: $previewModel.compatible3DGSOptions.sharpen, in: Float(0)...Float(1))

            Divider()

            Text("PointCloud Options").font(.subheadline)
            LabeledContent("Max Points", value: previewModel.pointCloudOptions.maxPoints.formatted())
            Slider(value: .init(get: {Float(previewModel.pointCloudOptions.maxPoints)}, set: {previewModel.pointCloudOptions.maxPoints = Int($0)}), in: Float(1)...Float(100_000))
            Toggle("Random Sample", isOn: $previewModel.pointCloudOptions.randomSample)
            LabeledContent("Circle Radius", value: previewModel.pointCloudOptions.circleRadius.formatted())
            Slider(value: $previewModel.pointCloudOptions.circleRadius, in: Float(0.01)...Float(10))
            Toggle("Scale & Rotation", isOn: $previewModel.pointCloudOptions.isScaleAndRotationEnabled)
        }
    }

    @ViewBuilder func files() -> some View {
        VStack {
            if appModel.usds.isEmpty {
                ContentUnavailableView("Open USD (Drag & Drop)", systemImage: "document")
            } else {
                VStack(alignment: .leading) {
                    Text("Entities").font(.caption)
                    ForEach(appModel.usds, id: \.url) { usd in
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
                    ForEach(appModel.errors.enumerated(), id: \.offset) { offset, error in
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
        @State private var showsParameters: Bool = false // may cause heavy SwiftUI layout updates
        @Environment(PreviewModel.self) private var previewModel
        var textureHeight: Float = 1
        var body: some View {
            Toggle("Camera Params", isOn: $showsParameters).padding(.horizontal).fixedSize()
            ScrollView(.horizontal) {
                HStack(alignment: .top) {
                    let t: (_ i: Int, _ texture: LowLevelTexture?) -> some View = { i, texture in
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
                            if showsParameters {
                                TransformMatrixField3D(transform: previewModel.cameraTransformBinding(at: i))
                                PerspectiveCameraParametersView(value: previewModel.cameraPerspectiveCameraComponentBinding(at: i))
                            }
                        }
                        .font(.body.scaled(by: 0.75))
                        .overlay(alignment: .topLeading) {
                            Text("Camera \(i)").font(.caption).padding(2)
                        }
                    }
                    ForEach(previewModel.compatible3DGSTextures.enumerated(), id: \.offset, content: t)
                        .realityViewLayoutBehavior(.fixedSize)
                    ForEach(previewModel.pointCloudTextures.enumerated(), id: \.offset, content: t)
                        .realityViewLayoutBehavior(.fixedSize)
                    // .border(.gray)
                    GroupBox {
                        Button("Add Camera", systemImage: "plus") {
                            previewModel.addCamera(transform: .init(translation: [0, 0, 5]))
                        }
                    }
                    .frame(minHeight: 128)
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
        }
    }
}


