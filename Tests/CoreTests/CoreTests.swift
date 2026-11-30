import Foundation
import Testing
@testable import UsageCore

@Test func formatsRealWindowDurationsAndCountdown() {
  #expect(UsageFormatting.window(300) == "5 horas")
  #expect(UsageFormatting.window(10_080) == "Semanal")
  #expect(UsageFormatting.window(43_200) == "30 dias")
  #expect(UsageFormatting.window(45) == "45 min")
  let now = Date(timeIntervalSince1970: 1000)
  #expect(UsageFormatting.countdown(to: now.addingTimeInterval(2 * 3600 + 34 * 60), from: now) == "2h 34min")
  #expect(UsageFormatting.countdown(to: now.addingTimeInterval(3.5 * 86_400), from: now) == "3d 12h")
  #expect(UsageFormatting.countdown(to: now, from: now) == nil)
  #expect(UsageFormatting.countdown(to: now.addingTimeInterval(1), from: now) == "1min")
}

@Test func calculatesResetReminderDatesAndStableIdentifiers() {
  let expiry = Date(timeIntervalSince1970: 100_000)
  let start = expiry.addingTimeInterval(-90_000)
  let reminders = ResetReminder.allCases
  let dates = reminders.compactMap { $0.scheduledDate(for: expiry, after: start) }
  #expect(dates.map { expiry.timeIntervalSince($0) } == [86_400, 28_800, 3600, 600])
  let atOneHour = expiry.addingTimeInterval(-3600)
  #expect(reminders.compactMap { $0.scheduledDate(for: expiry, after: atOneHour) }
    == [expiry.addingTimeInterval(-600)])
  let ids = reminders.map { $0.identifier(for: expiry) }
  #expect(Set(ids).count == 4)
  #expect(ids == reminders.map { $0.identifier(for: expiry) })
  let next = expiry.addingTimeInterval(600)
  #expect(Set(ids).isDisjoint(with: reminders.map { $0.identifier(for: next) }))
}

@Test func preferencesRoundTrip() throws {
  let suite = "myaiusage.test.\(UUID())"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  #expect(AppSettings.load(defaults) == AppSettings())
  var settings = AppSettings()
  settings.theme = .dark
  settings.codex.selection = "codex/10080"
  settings.antigravityPath = "/tmp/custom.json"
  settings.antigravity.enabled = false
  settings.staleMinutes = 95
  settings.thresholds = [.exhausted]
  settings.save(defaults)
  #expect(AppSettings.load(defaults) == settings)
  defaults.set(Data("incomplete".utf8), forKey: "settings")
  #expect(AppSettings.load(defaults) == AppSettings())
}

@Test func snapshotsExpireAndCacheRoundTrips() async throws {
  let path = try temporaryDirectory()
  defer { try? FileManager.default.removeItem(at: path) }
  let cache = SnapshotCache(directory: path)
  let now = Date(timeIntervalSince1970: 1000)
  let snapshot = sample(remaining: 72, observed: now, reset: now.addingTimeInterval(3600))
  #expect(!snapshot.isStale(at: now.addingTimeInterval(1799), after: 1800))
  #expect(snapshot.isStale(at: now.addingTimeInterval(1800), after: 1800))
  #expect(await cache.load(.antigravity) == nil)
  await cache.save(snapshot)
  #expect(await cache.load(.antigravity) == snapshot)
  #expect(await cache.load(.codex) == nil)
  await cache.remove(.antigravity)
  #expect(await cache.load(.antigravity) == nil)
}

@Test func alertsChooseMostSevereAndWaitForConfirmedRenewal() throws {
  let now = Date(timeIntervalSince1970: 1000)
  let reset = now.addingTimeInterval(150)
  let thresholds = Set(NotificationThreshold.allCases)
  var history = AlertHistory()
  func evaluate(_ value: Double, at date: Date = now, resetAt: Date? = nil) -> [NotificationThreshold] {
    history.evaluate(sample(remaining: value, observed: date, reset: resetAt ?? reset),
                     thresholds: thresholds, now: date, maxAge: 60).map { $0.1 }
  }
  #expect(evaluate(90).isEmpty)
  #expect(evaluate(8) == [.veryLow])
  #expect(evaluate(8).isEmpty)
  history = try JSONDecoder().decode(AlertHistory.self, from: JSONEncoder().encode(history))
  #expect(evaluate(28).isEmpty)
  #expect(evaluate(8).isEmpty)
  #expect(evaluate(0) == [.exhausted])
  #expect(evaluate(1, at: reset).isEmpty)
  #expect(evaluate(3, at: reset.addingTimeInterval(1), resetAt: reset.addingTimeInterval(150)) == [.critical])
  let stale = sample(remaining: 0, observed: now, reset: now.addingTimeInterval(600))
  #expect(history.evaluate(stale, thresholds: thresholds, now: now.addingTimeInterval(180), maxAge: 60).isEmpty)
}

private func sample(remaining: Double, observed: Date, reset: Date) -> UsageSnapshot {
  UsageSnapshot(provider: .antigravity, observedAt: observed, limits: [
    UsageLimit(id: "gemini-5h", group: "Gemini", window: UsageWindow(minutes: 300, resetsAt: reset), remaining: remaining)
  ])
}

func temporaryDirectory() throws -> URL {
  let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
  return dir
}

func fixture(_ name: String) throws -> URL {
  let base = try #require(Bundle.module.resourceURL)
  return base.appending(path: "Fixtures/\(name)")
}
