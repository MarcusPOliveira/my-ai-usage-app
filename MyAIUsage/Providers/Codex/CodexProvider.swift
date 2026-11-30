import Foundation

public actor CodexProvider: UsageProvider {
  public nonisolated let id = ProviderID.codex
  public nonisolated let name = "Codex"
  private let rpc: CodexRPC
  private let rawUpdates: AsyncStream<RPCPayload>
  private var request: Task<UsageSnapshot, any Error>?

  public init(path: String, version: String) {
    self.init(executable: { try CodexExecutable.locate(override: path) }, version: version)
  }

  init(
    executable: @escaping @Sendable () throws -> CodexExecutable,
    version: String = "1.0.0", timeout: Duration = .seconds(12)
  ) {
    let (stream, continuation) = AsyncStream.makeStream(of: RPCPayload.self, bufferingPolicy: .bufferingNewest(16))
    rawUpdates = stream
    rpc = CodexRPC(executable: executable, timeout: timeout, version: version, notifications: continuation)
  }

  public func notifications() -> AsyncStream<UsageSnapshot> {
    AsyncStream { continuation in
      let task = Task {
        for await raw in rawUpdates {
          if let update = try? CodexParser.parse(raw.data, at: raw.receivedAt) { continuation.yield(update) }
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  public func fetchUsage() async throws -> UsageSnapshot {
    if let request { return try await request.value }
    let task = Task {
      do {
        return try await read()
      } catch let status as ProviderStatus where status == .appServer || status == .timeout {
        guard let delay = await rpc.reconnectDelay() else { throw status }
        try await Task.sleep(for: delay)
        return try await read()
      }
    }
    request = task
    defer { request = nil }
    return try await task.value
  }

  private func read() async throws -> UsageSnapshot {
    do {
      let payload = try await rpc.request("account/rateLimits/read")
      await rpc.markHealthy()
      do { return try CodexParser.parse(payload.data, at: payload.receivedAt) }
      catch let status as ProviderStatus { throw status }
      catch { throw ProviderStatus.appServer }
    } catch let error as RPCError {
      let status = error.status
      if status == .appServer {
        struct AccountState: Decodable {
          let account: Account?
          struct Account: Decodable {
            let type: String?
          }
        }
        if let raw = try? await rpc.request("account/read"),
           let state = try? JSONDecoder().decode(AccountState.self, from: raw.data),
           state.account == nil || state.account?.type == "apiKey" {
          throw ProviderStatus.unauthenticated
        }
      }
      throw status
    }
  }

  public func stop() async {
    request?.cancel()
    await rpc.close()
  }
}
