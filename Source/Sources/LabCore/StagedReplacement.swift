import Foundation
#if os(Linux)
import LinuxFileOps
#endif

extension FileManager {
    /// Caller keeps a deferred cleanup for the private staging path or its parent.
    func replaceStagedItem(at destination: URL, with staging: URL) throws {
        #if os(Linux)
        let error = studio_replace_staged(staging.path, destination.path)
        guard error == 0 else { throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO) }
        #else
        _ = try replaceItemAt(destination, withItemAt: staging)
        #endif
    }
}
