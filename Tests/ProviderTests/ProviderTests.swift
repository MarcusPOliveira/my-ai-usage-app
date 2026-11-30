import Foundation
import Testing
@testable import UsageCore

@Test func parsesCodexMapAndLegacyWindows() throws {
  let snapshot = try CodexParser.parse(Data(contentsOf: fixture("codex.json")))
  #expect(snapshot.plan == "plus")
  #expect(snapshot.partial)
  #expect(snapshot.limits.map(\.remaining) == [85, 64, 40])
  #expect(snapshot.limits.map { $0.window.minutes } == [300, 10_080, 60])
  #expect(snapshot.selectedLimit(nil)?.id == "additional/60")
  #expect(snapshot.selectedLimit("codex/10080")?.remaining == 64)
  let old = Data(#"{"rateLimits":{"primary":{"usedPercent":100,"windowDurationMins":300,"resetsAt":1893556800}}}"#.utf8)
  #expect(try CodexParser.parse(old).limits.first?.remaining == 0)
  #expect(throws: ProviderStatus.noLimits) { try CodexParser.parse(Data("{}".utf8)) }
}

@Test func parsesAvailableCodexResetsAndFindsNextAfterUseOrExpiration() throws {
  let now = Date(timeIntervalSince1970: 1000)
  func parse(count: Int, credits: String) throws -> ResetCredits {
    let json = """
      {"rateLimits":{"primary":{"usedPercent":20}},"rateLimitResetCredits":{"availableCount":\(count),"credits":\(credits)}}
      """
    return try #require(CodexParser.parse(Data(json.utf8), at: now).resetCredits)
  }
  let first = #"{"id":"first","status":"available","resetType":"codexRateLimits","expiresAt":1010}"#
  let next = #"{"id":"next","status":"available","resetType":"codexRateLimits","expiresAt":1100}"#
  let redeemed = #"{"id":"used","status":"redeemed","resetType":"codexRateLimits","expiresAt":1001}"#
  let permanent = #"{"id":"permanent","status":"available","resetType":"codexRateLimits","expiresAt":null}"#
  let original = try parse(count: 3, credits: "[\(next),\(first),\(redeemed),\(permanent),\(first),false]")
  #expect(original.hasCompleteDetails)
  #expect(original.observedAt == now)
  #expect(original.available(at: now) == 3)
  #expect(original.nextExpiration(after: now) == Date(timeIntervalSince1970: 1010))
  let afterFirstExpiration = Date(timeIntervalSince1970: 1010)
  #expect(original.available(at: afterFirstExpiration) == 2)
  #expect(original.nextExpiration(after: afterFirstExpiration) == Date(timeIntervalSince1970: 1100))
  let afterUse = try parse(count: 2, credits: "[\(next),\(permanent)]")
  #expect(afterUse.available(at: now) == 2)
  #expect(afterUse.nextExpiration(after: now) == Date(timeIntervalSince1970: 1100))
  #expect(afterUse.nextExpiration(after: Date(timeIntervalSince1970: 1100)) == nil)

  let capped = try parse(count: 2, credits: "[\(next)]")
  #expect(!capped.hasCompleteDetails)
  #expect(capped.available(at: now) == 2)
  #expect(capped.nextExpiration(after: now) == Date(timeIntervalSince1970: 1100))
  let countOnly = try parse(count: 2, credits: "null")
  #expect(!countOnly.hasCompleteDetails)
  #expect(countOnly.nextExpiration(after: now) == nil)
  #expect(try parse(count: 0, credits: "[]").available(at: now) == 0)

  for extra in ["", #","rateLimitResetCredits":null"#, #","rateLimitResetCredits":false"#] {
    let json = """
      {"rateLimits":{"primary":{"usedPercent":20}}\(extra)}
      """
    let snapshot = try CodexParser.parse(Data(json.utf8), at: now)
    #expect(snapshot.resetCredits == nil)
    #expect(snapshot.limits.first?.remaining == 80)
  }
}

@Test func parsesObservedAntigravityEnvelopeWithoutInventingWindows() throws {
  let date = Date(timeIntervalSince1970: 1000)
  let snapshot = try AntigravityParser.parse(Data(contentsOf: fixture("antigravity.json")), modifiedAt: date)
  #expect(snapshot.observedAt == date)
  #expect(snapshot.limits.map(\.id) == ["gemini-5h", "gemini-weekly", "3p-weekly", "custom"])
  #expect(snapshot.limits.map(\.remaining) == [72, 51.5, 100, 15])
  #expect(snapshot.limits.map { $0.window.minutes } == [300, 10_080, 10_080, nil])
  #expect(snapshot.limits.first?.window.resetsAt != nil)
  #expect(snapshot.partial)

  let noisy = """
  diagnostic
  {"status":"SUCCESS","timestamp":"1970-01-01T00:10:00Z","command":{"name":"usage","data":{"groups":[{"name":"Gemini","buckets":[{"id":"g","remaining_fraction":0,"window":"5h","reset_time":"2030-01-01T12:00:00Z"}]}]}}}
  """
  let second = try AntigravityParser.parse(Data(noisy.utf8), modifiedAt: date)
  #expect(second.limits.first?.remaining == 0)
  #expect(second.observedAt == Date(timeIntervalSince1970: 600))
}

@Test func reportsMissingAndIncompleteJSON() async throws {
  let directory = try temporaryDirectory()
  defer { try? FileManager.default.removeItem(at: directory) }
  let file = directory.appending(path: "usage.json")
  let provider = AntigravityProvider(path: file.path)
  await #expect(throws: ProviderStatus.missingFile) { try await provider.fetchUsage() }
  try Data("{".utf8).write(to: file)
  await #expect(throws: ProviderStatus.invalidFile) { try await provider.fetchUsage() }
  try Data(contentsOf: fixture("antigravity.json")).write(to: file, options: .atomic)
  #expect(try await provider.fetchUsage().limits.count == 4)
}

@Test func watchesCreationRewriteReplacementDeletionAndRecreation() async throws {
  let folder = try temporaryDirectory()
  defer { try? FileManager.default.removeItem(at: folder) }
  let file = folder.appending(path: "usage.json")
  let stream = FileWatcher.changes(to: file, debounce: .milliseconds(50))
  let events = Task {
    return await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        var events = stream.makeAsyncIterator()
        for operation in ["initial", "create", "rewrite", "replace", "delete", "recreate"] {
          guard await events.next() != nil else { return false }
          do {
            switch operation {
            case "initial": try Data("one".utf8).write(to: file)
            case "create": try Data("updated".utf8).write(to: file)
            case "rewrite": try Data("atomic".utf8).write(to: file, options: .atomic)
            case "replace": try FileManager.default.removeItem(at: file)
            case "delete": try Data("again".utf8).write(to: file)
            default: break
            }
          } catch { return false }
        }
        return true
      }
      group.addTask {
        try? await Task.sleep(for: .seconds(5))
        return false
      }
      let result = await group.next() ?? false
      group.cancelAll()
      return result
    }
  }
  #expect(await events.value)
}

@Test func findsNodeForWrappersAndRejectsNonExecutablePaths() throws {
  let folder = try temporaryDirectory()
  defer { try? FileManager.default.removeItem(at: folder) }
  let bin = folder.appending(path: ".nvm/versions/node/v22/bin")
  try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
  for (name, contents) in [("codex", "#!/usr/bin/env node\n"), ("node", "#!/bin/sh\n")] {
    let url = bin.appending(path: name)
    try Data(contents.utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
  }
  let wrapper = bin.appending(path: "codex")
  let candidate = try CodexExecutable.locate(override: wrapper.path, home: folder)
  #expect(candidate.url == wrapper)
  #expect(candidate.environment["PATH"]?.hasPrefix(bin.path + ":") == true)
  #expect(throws: ProviderStatus.invalidExecutable) {
    try CodexExecutable.locate(override: bin.path, home: folder)
  }
}

@Test func codexReconnectsAndReceivesPushUpdates() async throws {
  let dir = try temporaryDirectory()
  defer { try? FileManager.default.removeItem(at: dir) }
  let provider = try fakeCodex(at: dir, mode: "reconnect")
  let stream = await provider.notifications()
  async let first = provider.fetchUsage()
  async let second = provider.fetchUsage()
  let (one, two) = try await (first, second)
  #expect(one == two)
  #expect(one.limits.first?.remaining == 79)
  let notification = await withTaskGroup(of: UsageSnapshot?.self) { group in
    group.addTask {
      var iterator = stream.makeAsyncIterator()
      return await iterator.next()
    }
    group.addTask {
      try? await Task.sleep(for: .seconds(3))
      return nil
    }
    let result = await group.next()
    group.cancelAll()
    return result ?? nil
  }
  #expect(notification?.limits.first?.remaining == 80)
  await provider.stop()
}

@Test(arguments: [("offline", ProviderStatus.offline), ("unauthenticated", .unauthenticated), ("timeout", .timeout)])
func codexReportsTransportAndAuthenticationErrors(mode: String, status: ProviderStatus) async throws {
  let directory = try temporaryDirectory()
  defer { try? FileManager.default.removeItem(at: directory) }
  let provider = try fakeCodex(at: directory, mode: mode)
  await #expect(throws: status) { try await provider.fetchUsage() }
  await provider.stop()
}

private func fakeCodex(at directory: URL, mode: String) throws -> CodexProvider {
  let executable = directory.appending(path: "codex")
  try FileManager.default.copyItem(at: fixture("fake-codex.sh"), to: executable)
  try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
  let marker = directory.appending(path: "first-launch")
  return CodexProvider(executable: {
    CodexExecutable(url: executable, environment: ["PATH": "/usr/bin:/bin", "MYAI_MOCK_MARKER": marker.path, "MYAI_MOCK_MODE": mode])
  }, timeout: .milliseconds(650))
}

@Test func parsersKeepValidSiblingsWhenOneQuotaChangesShape() throws {
  let codex = Data(#"{"rateLimits":{"primary":{"usedPercent":20},"secondary":"unexpected"},"rateLimitsByLimitId":{"malformed":20,"other":{"primary":{"usedPercent":41,"windowDurationMins":90}}}}"#.utf8)
  let codexSnapshot = try CodexParser.parse(codex)
  #expect(codexSnapshot.partial)
  #expect(codexSnapshot.limits.map(\.remaining) == [80, 59])
  #expect(codexSnapshot.selectedLimit("vanished") == nil)

  let antigravity = Data(#"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[false,{"name":"Gemini","buckets":[{"id":"valid","remaining_fraction":0.3,"window":"5h"},{"id":"malformed","remaining_fraction":"unknown"}]}]}}}"#.utf8)
  let antigravitySnapshot = try AntigravityParser.parse(antigravity, modifiedAt: .now)
  #expect(antigravitySnapshot.partial)
  #expect(antigravitySnapshot.limits.map(\.remaining) == [30])
}
