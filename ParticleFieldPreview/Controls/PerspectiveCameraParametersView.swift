import Foundation
import SwiftUI
import RealityKit

struct PerspectiveCameraParametersView: View {
    @Binding var value: PerspectiveCameraComponent?
    var body: some View {
        if let value {
            let value: Binding<PerspectiveCameraComponent> = Binding(get: {self.value ?? value}, set: {self.value = $0})
            Grid(alignment: .trailing) {
                GridRow {
                    Text("Near")
                    Text(value.wrappedValue.near.formatted(.number.precision(.fractionLength(3))))
                    Slider(value: value.near, in: 0.001...1)
                }
                GridRow {
                    Text("Far")
                    Text(value.wrappedValue.far.formatted(.number.precision(.fractionLength(3))))
                    Slider(value: value.far, in: 0.1...100)
                }
                GridRow {
                    Text("Fov")
                    Text(value.wrappedValue.fieldOfViewInDegrees.formatted(.number.precision(.fractionLength(3))))
                    Slider(value: value.fieldOfViewInDegrees, in: 10...180)
                }
            }
            .monospacedDigit()
            .padding(.bottom)
        }
    }
}
