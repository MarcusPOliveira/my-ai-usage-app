import Foundation
import OSLog
import Darwin

struct RPCError: Decodable, Error {
  let code: Int
  let message: String

  var status: ProviderStatus {
    let text = message.lowercased()
    if text.contains("not logged in") || text.contains("authentication required")
        || text.contains("401 unauthorized") || text.contains("chatgpt authentication") {
      return .unauthenticated
    }
    if text.contains("connection") || text.contains("sending request") || text.contains("network")
        || text.contains("dns") || text.contains("timed out") {
      return .offline
    }
    return .appServer
  }
}

struct RPCPayload: Sendable {
  let data: Data
  let receivedAt: Date
}

actor CodexRPC {
  private struct Pending {
    let reply: CheckedContinuation<RPCPayload, any Error>
    let timer: Task<Void, Never>
  }

  private let executable: @Sendable () throws -> CodexExecutable
  private let timeout: Duration
  private let version: String
  private let logger = Logger(subsystem: "com.myaiusage.mac", category: "codex")
  private var process: Process?
  private var retiring: Task<Void, Never>?
  private var input: FileHandle?
  private var output: FileHandle?
  private var reader: Task<Void, Never>?
  private var handshake: Task<Void, any Error>?
  private var pending: [Int: Pending] = [:]
  private var buffer = Data()
  private var nextID = 0
  private var generation = 0
  private var failures = 0
  private var retryAt: ContinuousClock.Instant?
  private var disconnectedStatus = ProviderStatus.appServer
  private let notifications: AsyncStream<RPCPayload>.Continuation

  init(
    executable: @escaping @Sendable () throws -> CodexExecutable,
    timeout: Duration, version: String, notifications: AsyncStream<RPCPayload>.Continuation
  ) {
    self.executable = executable
    self.timeout = timeout
    self.version = version
    self.notifications = notifications
  }

  func request(_ method: String, params: [String: String]? = nil) async throws -> RPCPayload {
    try await connect()
    return try await sendRequest(method, params: params)
  }

  private func connect() async throws {
    if let handshake { return try await handshake.value }
    if process != nil { return }
    if let retryAt, ContinuousClock.now < retryAt { throw disconnectedStatus }
    let target = try executable()
    generation += 1
    let current = generation
    let task = Task {
      do {
        try launch(target, generation: current)
        _ = try await sendRequest("initialize", params: [
          "clientInfo": ["name": "my_ai_usage", "title": "My AI Usage", "version": version]
        ])
        guard current == generation else { throw CancellationError() }
        try write(["method": "initialized"])
        handshake = nil
      } catch {
        let status = error as? ProviderStatus ?? .appServer
        if current == generation { disconnect(status, backoff: true) }
        throw status
      }
    }
    handshake = task
    try await task.value
  }

  private func launch(_ target: CodexExecutable, generation: Int) throws {
    let process = Process()
    let stdin = Pipe()
    let stdout = Pipe()
    process.executableURL = target.url
    process.arguments = ["app-server", "-c", "analytics.enabled=false"]
    process.environment = target.environment
    process.currentDirectoryURL = .homeDirectory
    process.standardInput = stdin
    process.standardOutput = stdout
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { throw ProviderStatus.invalidExecutable }

    input = stdin.fileHandleForWriting
    output = stdout.fileHandleForReading
    self.process = process
    _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    let (chunks, continuation) = AsyncStream.makeStream(of: Data.self)
    stdout.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        continuation.finish()
      } else {
        continuation.yield(data)
      }
    }
    reader = Task { [weak self] in
      for await chunk in chunks {
        await self?.receive(chunk, generation: generation)
      }
      await self?.ended(generation: generation)
    }
    logger.debug("Conexão stdio iniciada")
  }

  private func sendRequest(_ method: String, params: [String: Any]?) async throws -> RPCPayload {
    try Task.checkCancellation()
    nextID += 1
    let id = nextID
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { reply in
        let timer = Task { [weak self, timeout] in
          try? await Task.sleep(for: timeout)
          if !Task.isCancelled { await self?.expire(id) }
        }
        pending[id] = Pending(reply: reply, timer: timer)
        var message: [String: Any] = ["id": id, "method": method]
        if let params { message["params"] = params }
        do { try write(message) }
        catch { disconnect(.appServer, backoff: true) }
      }
    } onCancel: {
      Task { await self.finish(id, with: .failure(CancellationError())) }
    }
  }

  private func write(_ message: [String: Any]) throws {
    guard let input else { throw ProviderStatus.appServer }
    var data = try JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes)
    data.append(10)
    try input.write(contentsOf: data)
  }

  private func receive(_ chunk: Data, generation: Int) {
    guard generation == self.generation else { return }
    buffer.append(chunk)
    while let end = buffer.firstIndex(of: 10) {
      let line = Data(buffer[..<end])
      buffer.removeSubrange(...end)
      guard let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
        continue
      }
      if let method = message["method"] as? String {
        if let id = message["id"], id is String || id is NSNumber {
          try? write(["id": id, "error": ["code": -32601, "message": "Method not supported"]])
        } else if method == "account/rateLimits/updated", let params = message["params"],
                  JSONSerialization.isValidJSONObject(params),
                  let data = try? JSONSerialization.data(withJSONObject: params) {
          notifications.yield(RPCPayload(data: data, receivedAt: .now))
        }
      } else if let id = message["id"] as? Int, pending[id] != nil {
        if let error = message["error"], JSONSerialization.isValidJSONObject(error),
           let bytes = try? JSONSerialization.data(withJSONObject: error),
           let rpcError = try? JSONDecoder().decode(RPCError.self, from: bytes) {
          finish(id, with: .failure(rpcError))
        } else if let result = message["result"],
                  let data = try? JSONSerialization.data(withJSONObject: result, options: .fragmentsAllowed) {
          finish(id, with: .success(RPCPayload(data: data, receivedAt: .now)))
        } else {
          finish(id, with: .failure(ProviderStatus.appServer))
        }
      }
    }
    if buffer.count > 4_194_304 { disconnect(.appServer, backoff: true) }
  }

  private func finish(_ id: Int, with result: Result<RPCPayload, any Error>) {
    guard let request = pending.removeValue(forKey: id) else { return }
    request.timer.cancel()
    request.reply.resume(with: result)
  }

  private func expire(_ id: Int) {
    if pending[id] != nil { disconnect(.timeout, backoff: true) }
  }

  private func ended(generation: Int) {
    if generation == self.generation { disconnect(.appServer, backoff: true) }
  }

  func markHealthy() {
    failures = 0
    retryAt = nil
  }

  func reconnectDelay() -> Duration? {
    retryAt.map { max(.zero, ContinuousClock.now.duration(to: $0)) }
  }

  func close() async {
    disconnect(.appServer, backoff: false)
    await retiring?.value
  }

  private func disconnect(_ error: ProviderStatus, backoff: Bool) {
    generation += 1
    handshake?.cancel()
    handshake = nil
    reader?.cancel()
    reader = nil
    output?.readabilityHandler = nil
    try? input?.close()
    output = nil
    input = nil
    if let process, process.isRunning {
      // EOF is the normal shutdown. Retire children that ignore it.
      let previous = retiring
      retiring = Task.detached {
        try? await Task.sleep(for: .milliseconds(150))
        if process.isRunning {
          process.terminate()
          try? await Task.sleep(for: .milliseconds(600))
          if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        await previous?.value
      }
    }
    process = nil
    buffer = Data()
    for id in Array(pending.keys) { finish(id, with: .failure(error)) }
    if backoff {
      failures = min(failures + 1, 6)
      retryAt = ContinuousClock.now.advanced(by: .seconds(1 << (failures - 1)))
      disconnectedStatus = error
      logger.debug("Conexão interrompida; nova tentativa com espera progressiva")
    } else {
      failures = 0
      retryAt = nil
    }
  }
}
