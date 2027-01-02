import SwiftUI
import CryptoKit

/// Describes the bytes actually exported or read through the system file picker.
/// It is not a receipt that a share destination saved the file.
struct BackupFileIntegrity {
    let filename: String
    let bytes: Int
    let version: Int
    let sha256: String
    init(url: URL, data: Data, version: Int) {
        filename = url.lastPathComponent
        bytes = data.count
        self.version = version
        sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

struct BackupFileIntegrityView: View {
    let integrity: BackupFileIntegrity
    let prefix: String
    var body: some View {
        DisclosureGroup {
            Text(integrity.filename).accessibilityIdentifier(prefix + "-filename")
            Text("v\(integrity.version)|\(integrity.bytes)|\(integrity.sha256)")
                .font(.caption.monospaced()).textSelection(.enabled)
                .accessibilityIdentifier(prefix + "-integrity")
            Text("SHA256用于核对文件字节；本机生成或打开分享不代表已外部另存。")
                .font(.caption).foregroundStyle(.secondary)
        } label: {
            Text("文件校验 · v\(integrity.version) · \(integrity.bytes)字节")
                .accessibilityIdentifier(prefix + "-details")
        }
    }
}
