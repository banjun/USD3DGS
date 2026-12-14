import SwiftUI
import RealityKit

struct TransformMatrixField3D: View {
    @Binding var transform: Transform

    var body: some View {
        Grid(alignment: .trailing) {
            GridRow {
                Text("Translation")
                HStack {
                    field("X", value: vectorBinding(\.translation.x))
                    field("Y", value: vectorBinding(\.translation.y))
                    field("Z", value: vectorBinding(\.translation.z))
                }
            }

            GridRow {
                Text("Rotation")
                HStack {
                    field("Pitch", value: rotationBinding(index: 0))
                    field("Yaw", value: rotationBinding(index: 1))
                    field("Roll", value: rotationBinding(index: 2))
                }
            }

            GridRow {
                Text("Scale")
                HStack {
                    field("X", value: vectorBinding(\.scale.x))
                    field("Y", value: vectorBinding(\.scale.y))
                    field("Z", value: vectorBinding(\.scale.z))
                }
            }
        }
        .textFieldStyle(.automatic)
    }

    struct FormattedField: View, Equatable {
        static let format: FloatingPointFormatStyle<Float> = .number.precision(.fractionLength(2))
        static func == (lhs: borrowing Self, rhs: borrowing Self) -> Bool {
            lhs.title == rhs.title && lhs.value.formatted(format) == rhs.value.formatted(format)
        }
        var title: String
        @Binding var value: Float
        var body: some View {
            TextField(title, value: $value, format: Self.format)
        }
    }

    private func field(_ title: String, value: Binding<Float>) -> some View {
        FormattedField(title: title, value: value)
            .frame(width: 50)
    }

    private func vectorBinding(_ keyPath: WritableKeyPath<Transform, Float>) -> Binding<Float> {
        Binding(get: {transform[keyPath: keyPath]}, set: {transform[keyPath: keyPath] = $0})
    }

    private func rotationBinding(index: Int) -> Binding<Float> {
        Binding(get: {eulerDegrees[index]},
                set: { newValue in
            var angles = eulerDegrees
            angles[index] = newValue

            var updated = transform
            let radiansPerDegree = Float.pi / 180
            updated.rotation = Transform(
                pitch: angles.x * radiansPerDegree,
                yaw: angles.y * radiansPerDegree,
                roll: angles.z * radiansPerDegree
            ).rotation
            transform = updated
        })
    }

    private var eulerDegrees: SIMD3<Float> {
        let matrix = Transform(rotation: transform.rotation).matrix

        let sinPitch = min(max(-matrix.columns.2.y, -1), 1)
        let pitch = asin(sinPitch)
        let cosPitch = cos(pitch)

        let yaw: Float
        let roll: Float

        if abs(cosPitch) > 1e-6 {
            yaw = atan2(matrix.columns.2.x, matrix.columns.2.z)
            roll = atan2(matrix.columns.0.y, matrix.columns.1.y)
        } else {
            yaw = atan2(-matrix.columns.0.z, matrix.columns.0.x)
            roll = 0
        }

        let degreesPerRadian = 180 / Float.pi
        return SIMD3<Float>(pitch, yaw, roll) * degreesPerRadian
    }
}
