import SwiftUI
import RealityKit
import USD3DGS
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var appModel
    @State private var previewModel = PreviewModel()
    @State private var isDropTargeted = false
    @State private var isInspectorPresented = true
    @State private var inspectorDetent: PresentationDetent = .medium
    @State private var isFileImporterPresented = false

    var body: some View {
        NavigationStack {
#if os(visionOS)
            files()
#else
            preview()
#endif
        }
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

#if !os(visionOS)
    @ViewBuilder func preview() -> some View {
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
    }
#endif
}


