import SwiftUI

extension View {
    @ViewBuilder func windowStatusBar<Bar: View>(@ViewBuilder content: () -> Bar) -> some View {
        let bar = content()
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 24)
#if canImport(AppKit)
            .background(Color(nsColor: .windowBackgroundColor))
#endif
#if os(visionOS)
        ornament(attachmentAnchor: .parent(.bottom)) {bar.padding().glassBackgroundEffect()}
#else
        safeAreaInset(edge: .bottom, spacing: 0) {bar.overlay(alignment: .top) {
            Divider()
        }}
#endif
    }
}
