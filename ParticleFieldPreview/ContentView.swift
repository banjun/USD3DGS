import SwiftUI
import RealityKit
import USD3DGS
import UniformTypeIdentifiers
import Compatible3DGSRenderer
import PointCloudRenderer
import MetalRenderTarget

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
                            RenderingOptionsView()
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
                ToolbarItem(placement: .principal) {
                    Button("Open", systemImage: "square.and.arrow.down") {
#if !os(macOS)
                        isInspectorPresented = false
#endif
                        isFileImporterPresented = true
                    }
                }
                ToolbarSpacer(.fixed)
                ToolbarItemGroup {
                    Toggle("RealityKit.3DGS", systemImage: "circle.dotted", isOn: $previewModel.renderingOptions.isRealityKit3DGSEnabled)
                    Toggle("Compatible.3DGS", systemImage: "circle.dashed", isOn: $previewModel.renderingOptions.isCompatible3DGSEnabled)
                    Toggle("PointCloud", systemImage: "circle.hexagongrid", isOn: $previewModel.renderingOptions.isPointCloudEnabled)
                }
                ToolbarSpacer(.fixed)
                ToolbarItem {
                    Button("Options", systemImage: "slider.horizontal.3") {isInspectorPresented.toggle()}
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
                    RenderingOptionsView()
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
            MetricsView(metrics: previewModel.metrics)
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
                HStack(alignment: .center) {
                    HStack(alignment: .top) {
                        ForEach(previewModel.renderTargets.enumerated(), id: \.offset) { i, rt in
                            VStack(alignment: .leading, spacing: 4) {
                                CameraPicker(rt: rt)
                                ProjectionControl(rt: rt)
                                RendererPicker(rt: rt)
                                if let texture = rt.texture {
                                    LabeledContent("Texture", value: "\(texture.descriptor.width)×\(texture.descriptor.height)")
                                    TexturePreview(texture: texture, textureHeight: textureHeight)
                                        .realityViewLayoutBehavior(.fixedSize)
                                        //.border(.cyan)
                                }
                                if showsParameters {
                                    TransformMatrixField3D(transform: previewModel.cameraTransformBinding(at: i))
                                    PerspectiveCameraParametersView(value: previewModel.cameraPerspectiveCameraComponentBinding(at: i))
                                }
                            }
                            .font(.body.scaled(by: 0.75))
                        }
                        .controlSize(.mini)
                        .padding(2)
                        .border(.gray, width: 1)
                        .padding(.bottom, 8)
                    }

                    Button("Add Render Target") {
                        previewModel.addRenderTarget(camera: nil, renderer: nil)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
        }
    }
}


