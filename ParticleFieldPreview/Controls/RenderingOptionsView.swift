import SwiftUI
import Compatible3DGSRenderer

struct RenderingOptionsView: View {
    @Environment(PreviewModel.self) private var previewModel
    var body: some View {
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
            Slider(value: .init(get: {Float(previewModel.compatible3DGSOptions.maxSplatsPerEntity)}, set: {previewModel.compatible3DGSOptions.maxSplatsPerEntity = Int($0)}), in: Float(1)...Float(1_000_000))
            HStack {
                Toggle("SH0", isOn: previewModel.compatible3DGSOptionsRenderingOptionsBinding(.sh0))
                Toggle("SH1", isOn: previewModel.compatible3DGSOptionsRenderingOptionsBinding(.sh1))
                Toggle("SH2", isOn: previewModel.compatible3DGSOptionsRenderingOptionsBinding(.sh2))
                Toggle("SH3", isOn: previewModel.compatible3DGSOptionsRenderingOptionsBinding(.sh3))
            }
            LabeledContent("Cutoff Alpha", value: previewModel.compatible3DGSOptions.cutoffAlpha.formatted())
            Slider(value: $previewModel.compatible3DGSOptions.cutoffAlpha, in: Float(0)...Float(1))
            LabeledContent("Sharpen", value: previewModel.compatible3DGSOptions.sharpen.formatted())
            Slider(value: $previewModel.compatible3DGSOptions.sharpen, in: Float(0)...Float(2))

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
}
