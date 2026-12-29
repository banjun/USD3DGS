import SwiftUI

struct MetricsView: View {
    var metrics: [String]
    var body: some View {
        Text(metrics.joined(separator: " | "))
    }
}
