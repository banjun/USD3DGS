import Foundation
import SwiftUI
import RealityKit

struct PerspectiveCameraParametersView: View {
    @Binding var value: PerspectiveCameraComponent?
    var body: some View {
        Group {
            if let value {
                let value: Binding<PerspectiveCameraComponent> = Binding(get: {self.value ?? value}, set: {self.value = $0})
                Slider(value: value.near, in: 0.001...1, label: {Text("Near \(value.wrappedValue.near.formatted(.number.precision(.fractionLength(3))))")})
                Slider(value: value.far, in: 0.1...100, label: {Text("Far \(value.wrappedValue.far.formatted(.number.precision(.fractionLength(3))))")})
                Slider(value: value.fieldOfViewInDegrees, in: 10...180, label: {Text("Fov \(value.wrappedValue.fieldOfViewInDegrees.formatted(.number.precision(.fractionLength(3))))")})
            }
        }
        .monospacedDigit()
    }
}
