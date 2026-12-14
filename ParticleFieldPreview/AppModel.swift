import SwiftUI
import USD3DGS

/// Maintains app-wide state
@MainActor
@Observable
class AppModel {
    let immersiveSpaceID = "ImmersiveSpace"
    enum ImmersiveSpaceState {
        case closed
        case inTransition
        case open
    }
    var immersiveSpaceState = ImmersiveSpaceState.closed

    var usds: [USDFile] = []
    var errors: [(file: String, error: any Error)] = []

#if os(visionOS)
    // currently visionOS has a singleton PreviewModel
    var previewModel: PreviewModel = .init()
#endif

    init() {
        Task {
            //openURLs([Bundle.main.url(forResource: "strawberry-cc-danylyon-1500k-reduce0.03-scaled", withExtension: "usda")!])
        }
    }

    func openURLs(_ urls: [URL]) {
        NSLog("%@", "openURLs: \(urls)")
        Task {
            for url in urls {
                do {
                    _ = url.startAccessingSecurityScopedResource()
                    defer {url.stopAccessingSecurityScopedResource()}
                    usds.append(try await USDFile(url: url))
                } catch {
                    NSLog("%@", "error = \(String(describing: error))")
                    errors.append((url.lastPathComponent, error))
                }
            }
        }
    }

    func openFileImporterResult(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls): openURLs(urls)
        case .failure(let error): errors.append(("openFileImporterResult", error))
        }
    }
}
