import Foundation

/// Reads whole regular files through POSIX descriptors, so the size is known from `fstat` before
/// a byte is read and nothing but a regular file is ever read.
enum FileReader {
    /// Opens `url` (following symlinks: the caller chose this file) and reads it whole.
    static func read(_ url: URL, maxBytes: Int) throws(ModelLoadError) -> Data {
        let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        }
        guard fd >= 0 else { throw .unreadable }
        defer { close(fd) }
        return try read(descriptor: fd, maxBytes: maxBytes, notRegular: .unreadable, unreadable: { _ in .unreadable })
    }

    /// Reads the regular file open on `fd`, refusing one larger than `maxBytes` before reading.
    /// `notRegular` is thrown for a directory, FIFO, device or socket; `unreadable(errno)` when a
    /// read fails, with errno 0 for a file that shrank while it was read.
    static func read(
        descriptor fd: Int32, maxBytes: Int, notRegular: ModelLoadError, unreadable: (Int32) -> ModelLoadError
    ) throws(ModelLoadError) -> Data {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw unreadable(errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw notRegular }
        guard info.st_size >= 0, info.st_size <= Int64(maxBytes) else {
            throw .overBudget("file of \(info.st_size) bytes over \(maxBytes)")
        }
        let size = Int(info.st_size)
        var data = Data(count: size)
        var readError: Int32 = 0
        let filled = data.withUnsafeMutableBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return 0 }
            var total = 0
            while total < size {
                let result = Darwin.read(fd, base + total, size - total)
                if result > 0 {
                    total += result
                } else if result < 0 && errno == EINTR {
                    continue
                } else {
                    if result < 0 { readError = errno }
                    break
                }
            }
            return total
        }
        // A file that shrank between `fstat` and `read` is not the file that was measured.
        guard filled == size else { throw unreadable(readError) }
        return data
    }
}
