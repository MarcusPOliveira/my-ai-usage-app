import Dispatch
import Foundation
import Darwin

public enum FileWatcher {
  public static func changes(to file: URL, debounce: Duration = .milliseconds(250)) -> AsyncStream<Void> {
    let (events, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    let watch = Watch(file: file, debounce: debounce, continuation: continuation)
    continuation.onTermination = { _ in watch.stop() }
    watch.start()
    return events
  }

  // All mutable state is confined to queue.
  private final class Watch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.myaiusage.mac.filewatcher")
    private let file: URL
    private let debounce: Duration
    private let continuation: AsyncStream<Void>.Continuation
    private var directorySource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var directory: URL?
    private var identity: FileIdentity?
    private var pending: Task<Void, Never>?
    private var stopped = false

    private struct FileIdentity: Equatable {
      let device: dev_t
      let inode: ino_t
    }

    init(file: URL, debounce: Duration, continuation: AsyncStream<Void>.Continuation) {
      self.file = file
      self.debounce = debounce
      self.continuation = continuation
    }

    func start() {
      queue.async {
        guard !self.stopped else { return }
        self.rearm()
        self.signal()
      }
    }

    func stop() {
      queue.async {
        self.stopped = true
        self.pending?.cancel()
        self.fileSource?.cancel()
        self.directorySource?.cancel()
        self.fileSource = nil
        self.directorySource = nil
      }
    }

    private func rearm() {
      var parent = file.deletingLastPathComponent()
      while parent.path != "/", !FileManager.default.fileExists(atPath: parent.path) {
        parent.deleteLastPathComponent()
      }
      if parent != directory || directorySource == nil {
        directorySource?.cancel()
        directory = parent
        directorySource = source(for: parent) { [weak self] events in
          guard let self, !stopped else { return }
          if !events.intersection([.delete, .rename, .revoke]).isEmpty {
            directorySource?.cancel()
            directorySource = nil
          }
          let before = identity
          rearm()
          if before != identity { signal() }
        }
      }
      var info = stat()
      let current = stat(file.path, &info) == 0 ? FileIdentity(device: info.st_dev, inode: info.st_ino) : nil
      if current != identity || (current != nil && fileSource == nil) {
        identity = current
        fileSource?.cancel()
        fileSource = current.flatMap { _ in
          source(for: file) { [weak self] _ in
            guard let self, !stopped else { return }
            rearm()
            signal()
          }
        }
      }
    }

    private func source(
      for url: URL, handler: @escaping @Sendable (DispatchSource.FileSystemEvent) -> Void
    ) -> DispatchSourceFileSystemObject? {
      let descriptor = open(url.path, O_EVTONLY | O_CLOEXEC)
      guard descriptor >= 0 else { return nil }
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: descriptor, eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke],
        queue: queue
      )
      source.setEventHandler { [weak source = source as AnyObject] in
        if let object = source as? DispatchSourceFileSystemObject { handler(object.data) }
      }
      source.setCancelHandler { close(descriptor) }
      source.resume()
      return source
    }

    private func signal() {
      pending?.cancel()
      pending = Task { [debounce, continuation] in
        try? await Task.sleep(for: debounce)
        if !Task.isCancelled { continuation.yield(()) }
      }
    }
  }
}
