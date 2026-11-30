import Foundation
import OSLog
import UserNotifications
#if SWIFT_PACKAGE
import UsageCore
#endif

@MainActor
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
  private let center = UNUserNotificationCenter.current()
  private let defaults: UserDefaults
  private var history: AlertHistory
  private let logger = Logger(subsystem: "com.myaiusage.mac", category: "notifications")

  init(defaults: UserDefaults) {
    self.defaults = defaults
    history = defaults.data(forKey: "alerts")
      .flatMap { try? JSONDecoder().decode(AlertHistory.self, from: $0) } ?? AlertHistory()
    super.init()
    center.delegate = self
  }

  func permission() async -> UNAuthorizationStatus {
    await center.notificationSettings().authorizationStatus
  }

  func authorize() async -> UNAuthorizationStatus {
    if await permission() == .notDetermined {
      _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }
    return await permission()
  }

  func clear(_ id: ProviderID) {
    history.clear(id)
    persist()
  }

  func evaluate(
    _ snapshot: UsageSnapshot, name: String, thresholds: Set<NotificationThreshold>, maxAge: TimeInterval
  ) async {
    let permission = await permission()
    guard !Task.isCancelled, permission == .authorized || permission == .provisional else { return }
    let now = Date.now
    let alerts = history.evaluate(snapshot, thresholds: thresholds, now: now, maxAge: maxAge)
    persist()
    for (limit, _) in alerts {
      let title = UsageFormatting.title(limit, provider: snapshot.provider)
      var body = "Restam \(UsageFormatting.percentile(limit.remaining)) da cota \(title)."
      if let reset = limit.window.resetsAt, let time = UsageFormatting.countdown(to: reset, from: now) {
        body += " Renova em \(time)."
      }
      do { try await send(title: "\(name) — Limite próximo", body: body) }
      catch { logger.error("Falha ao enviar notificação local") }
    }
  }

  func test() async throws {
    let status = await authorize()
    guard status == .authorized || status == .provisional else { throw TestError.denied }
    try await send(title: "My AI Usage", body: "Esta é uma notificação de teste.")
  }

  enum TestError: Error { case denied }

  private func persist() {
    if let data = try? JSONEncoder().encode(history) { defaults.set(data, forKey: "alerts") }
  }

  private func send(title: String, body: String) async throws {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .list, .sound]
  }
}
