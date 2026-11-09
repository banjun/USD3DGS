import SwiftUI

@main
struct App: SwiftUI.App {
#if canImport(AppKit)
    final class AppDelegate: NSObject, NSApplicationDelegate {
        fileprivate let appModel = AppModel()
        func application(_ application: NSApplication, open urls: [URL]) {
            appModel.openURLs(urls)
        }
        func applicationWillTerminate(_ notification: Notification) {
            USDTransferable.removeTmpFiles()
        }
    }
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    private var appModel: AppModel {appDelegate.appModel}
#else
    @State private var appModel: AppModel = .init()
#endif

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appModel)
#if !canImport(AppKit)
                .onOpenURL {appModel.openURLs([$0])}
#endif
        }

#if os(visionOS)
        ImmersiveSpace(id: appModel.immersiveSpaceID) {
            ImmersiveView()
                .environment(appModel)
                .onAppear {
                    appModel.immersiveSpaceState = .open
                    if appModel.previewModel == nil {
                        appModel.previewModel = .init()
                    }
                }
                .onDisappear {
                    appModel.immersiveSpaceState = .closed
                }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
#endif
    }
}
