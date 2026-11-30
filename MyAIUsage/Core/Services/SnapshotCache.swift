import Foundation
import OSLog

public actor SnapshotCache {
  private let directory: URL
  private let logger = Logger(subsystem: "com.myaiusage.mac", category: "cache")

  public init(directory: URL = URL.applicationSupportDirectory.appending(path: "MyAIUsage")) {
    self.directory = directory
  }

  public func load(_ id: ProviderID) -> UsageSnapshot? {
    guard let data = try? Data(contentsOf: location(id)),
          let snapshot = try? JSONDecoder().decode(UsageSnapshot.self, from: data),
          snapshot.provider == id
    else { return nil }
    return snapshot
  }

  public func save(_ snapshot: UsageSnapshot) {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try JSONEncoder().encode(snapshot).write(to: location(snapshot.provider), options: .atomic)
    } catch {
      logger.error("Falha ao gravar snapshot normalizado")
    }
  }

  public func remove(_ id: ProviderID) {
    try? FileManager.default.removeItem(at: location(id))
  }

  private func location(_ id: ProviderID) -> URL {
    let name = Data(id.rawValue.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
    return directory.appending(path: "\(name).json")
  }
}
