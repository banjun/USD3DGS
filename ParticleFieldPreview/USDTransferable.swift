import CoreTransferable
import UniformTypeIdentifiers

struct USDTransferable: Transferable {
    var url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .usd, importing: self.init)
        FileRepresentation(importedContentType: .usdz, importing: self.init)
    }
}
extension USDTransferable {
    static var tmpDir: URL {FileManager.default.temporaryDirectory.appendingPathComponent("USDTransferable")}
    static func removeTmpFiles() {try? FileManager.default.removeItem(at: tmpDir)}

    init(importing received: ReceivedTransferredFile) throws {
        let uniqueDir = Self.tmpDir.appendingPathComponent(UUID().uuidString)
        let tmpFile = uniqueDir.appendingPathComponent(received.file.lastPathComponent)
        try FileManager.default.createDirectory(at: uniqueDir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: received.file, to: tmpFile)
        self.init(url: tmpFile)
    }
}
