import SwiftUI

extension View {
    func windowStatusBar<Bar: View>(@ViewBuilder content: () -> Bar) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            content()
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 24)
#if canImport(AppKit)
                .background(Color(nsColor: .windowBackgroundColor))
#endif
                .overlay(alignment: .top) {
                    Divider()
                }
        }
    }
}
