import Foundation

/// Read only a user-selected text document. A provider may deliver short
/// reads. Don't accept a truncated prefix as the complete original.
public enum PhoneTextFile {
    public static func read(_ url: URL, fromOpenURL: Bool = false) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
                throw WatchCoreError.invalidText
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if fromOpenURL {
                let inbox = URL.documentsDirectory.appending(path: "Inbox").resolvingSymlinksInPath().standardizedFileURL
                let parent = url.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL
                // A successful startAccessing call alone doesn't prove a URL
                // came from Files. Never treat our own caches or vault as an import.
                let privateRoots = [FileManager.default.temporaryDirectory, URL.libraryDirectory, URL.documentsDirectory]
                let internalFile = privateRoots.contains { root in
                    let path = root.resolvingSymlinksInPath().standardizedFileURL.path
                    return parent.path == path || parent.path.hasPrefix(path + "/")
                }
                guard ["txt", "text", "md", "markdown"].contains(url.pathExtension.lowercased()),
                      (scoped && !internalFile) || parent.path == inbox.path else { throw WatchCoreError.invalidText }
            }
            let metadata = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
            guard metadata.isRegularFile == true, metadata.isSymbolicLink != true else { throw WatchCoreError.invalidText }
            let cap = 4000 * 4
            guard (metadata.fileSize ?? 0) <= cap else { throw WatchCoreError.textTooLong }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var bytes = Data()
            while let chunk = try handle.read(upToCount: cap + 1 - bytes.count), !chunk.isEmpty {
                bytes.append(chunk)
                guard bytes.count <= cap else { throw WatchCoreError.textTooLong }
            }
            guard let value = String(data: bytes, encoding: .utf8), !bytes.contains(0),
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw WatchCoreError.invalidText }
            guard value.unicodeScalars.count <= 4000 else { throw WatchCoreError.textTooLong }
            return value
        }.value
    }
}
