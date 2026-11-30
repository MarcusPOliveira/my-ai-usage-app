import Darwin
import Foundation

public actor AntigravityProvider: UsageProvider {
  public nonisolated let id = ProviderID.antigravity
  public nonisolated let name = "Antigravity"
  public nonisolated let file: URL

  public init(path: String) {
    file = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
  }

  public func fetchUsage() async throws -> UsageSnapshot {
    for attempt in 0..<3 {
      try Task.checkCancellation()
      do { return try read() }
      catch let status as ProviderStatus where status == .invalidFile && attempt < 2 {
        try await Task.sleep(for: .milliseconds(attempt == 0 ? 150 : 350))
      }
    }
    throw ProviderStatus.invalidFile
  }

  private func read() throws -> UsageSnapshot {
    let descriptor = open(file.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
    guard descriptor >= 0 else {
      throw errno == ENOENT || errno == ENOTDIR ? ProviderStatus.missingFile : ProviderStatus.invalidFile
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { try? handle.close() }
    var before = stat()
    let maximum = 4_194_304
    guard fstat(descriptor, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
          (1...Int64(maximum)).contains(before.st_size)
    else { throw ProviderStatus.invalidFile }

    var data = Data()
    do {
      while data.count <= maximum {
        let chunk = try handle.read(upToCount: min(65_536, maximum + 1 - data.count)) ?? Data()
        if chunk.isEmpty { break }
        data.append(chunk)
      }
    } catch {
      throw ProviderStatus.invalidFile
    }

    var after = stat()
    guard stat(file.path, &after) == 0, before.st_dev == after.st_dev, before.st_ino == after.st_ino,
          before.st_size == after.st_size, data.count == before.st_size,
          before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
          before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec
    else { throw ProviderStatus.invalidFile }

    let modified = Date(timeIntervalSince1970:
      Double(before.st_mtimespec.tv_sec) + Double(before.st_mtimespec.tv_nsec) / 1_000_000_000
    )
    return try AntigravityParser.parse(data, modifiedAt: modified)
  }
}
