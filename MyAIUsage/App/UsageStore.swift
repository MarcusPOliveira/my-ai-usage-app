import AppKit
import Foundation
import Observation
import OSLog
import ServiceManagement
import UserNotifications
#if SWIFT_PACKAGE
import UsageCore
#endif

struct ProviderPresentation {
  let id: ProviderID
  let name: String
  let subtitle: String

  static let codex = Self(id: .codex, name: "Codex", subtitle: "ChatGPT Plus")
  static let antigravity = Self(id: .antigravity, name: "Antigravity", subtitle: "Google AI Pro")
  static let panelOrder: [Self] = [.codex, .antigravity]
  static let menuOrder: [Self] = [.antigravity, .codex]
}

@MainActor
@Observable
final class UsageStore {
  struct Reading {
    var snapshot: UsageSnapshot?
    var status = ProviderStatus.loading
    var refreshing = false
  }

  static let command = "agy-usage"
  static let alias = "alias agy-usage='agy -p /usage --output-format json > ~/.agy-usage.json'"
  static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"

  var settings: AppSettings {
    didSet {
      settings.save(defaults)
      if ready { apply(oldValue) }
    }
  }
  private(set) var readings: [ProviderID: Reading] = [:]
  private(set) var permission = UNAuthorizationStatus.notDetermined
  private(set) var loginStatus = SMAppService.Status.notRegistered
  var testMessage: String?
  var loginMessage: String?

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let cache: SnapshotCache
  @ObservationIgnored private let notifications: Notifications
  @ObservationIgnored private let makeCodex: (String) -> any UsageProvider
  @ObservationIgnored private let makeAntigravity: (String) -> any UsageProvider
  @ObservationIgnored private let logger = Logger(subsystem: "com.myaiusage.mac", category: "refresh")
  @ObservationIgnored private var providers: [ProviderID: any UsageProvider] = [:]
  @ObservationIgnored private var active: [ProviderID: Task<Void, Never>] = [:]
  @ObservationIgnored private var epochs: [ProviderID: Int] = [:]
  @ObservationIgnored private var rerun = Set<ProviderID>()
  @ObservationIgnored private var saveTask: Task<Void, Never>?
  @ObservationIgnored private var resetReminderTask: Task<Void, Never>?
  @ObservationIgnored private var resetExpiryTask: Task<Void, Never>?
  @ObservationIgnored private var timer: Task<Void, Never>?
  @ObservationIgnored private var fileEvents: Task<Void, Never>?
  @ObservationIgnored private var codexEvents: Task<Void, Never>?
  @ObservationIgnored private var ready = false
  @ObservationIgnored private var sleeping = false
  @ObservationIgnored private var lastCodexRead: Date?
  @ObservationIgnored private var codexPushes: [String: (UsageLimit, Date)] = [:]

  init(
    defaults: UserDefaults = .standard, cache: SnapshotCache = SnapshotCache(),
    makeCodex: @escaping (String) -> any UsageProvider = { CodexProvider(path: $0, version: UsageStore.version) },
    makeAntigravity: @escaping (String) -> any UsageProvider = { AntigravityProvider(path: $0) }
  ) {
    self.defaults = defaults
    self.cache = cache
    self.makeCodex = makeCodex
    self.makeAntigravity = makeAntigravity
    settings = AppSettings.load(defaults)
    notifications = Notifications(defaults: defaults)
  }

  func start() async {
    for id in ProviderPresentation.panelOrder.map(\.id) {
      readings[id] = Reading(snapshot: await cache.load(id))
    }
    ready = true
    configure(.codex)
    configure(.antigravity)
    scheduleCodex()
    await updatePermissions()
    if settings.notifications {
      permission = await notifications.authorize()
      updateResetReminders()
    }
  }

  func shutdown() async {
    timer?.cancel()
    resetExpiryTask?.cancel()
    fileEvents?.cancel()
    codexEvents?.cancel()
    for task in active.values { task.cancel() }
    if let codex = providers[.codex] as? CodexProvider { await codex.stop() }
    await saveTask?.value
    await resetReminderTask?.value
  }

  func suspend() {
    sleeping = true
    timer?.cancel()
    resetExpiryTask?.cancel()
  }

  func resume() {
    sleeping = false
    scheduleCodex()
    refresh(.codex)
    refresh(.antigravity)
  }

  func refreshAll() {
    refresh(.codex)
    refresh(.antigravity)
  }

  func refresh(_ id: ProviderID, queueIfBusy: Bool = false) {
    guard let provider = providers[id], id != .codex || !sleeping else { return }
    if active[id] != nil {
      if queueIfBusy { rerun.insert(id) }
      return
    }
    let epoch = epochs[id, default: 0]
    readings[id, default: Reading()].refreshing = true
    if readings[id]?.snapshot == nil { readings[id]?.status = .loading }
    active[id] = Task { [weak self] in
      defer {
        if let self, epochs[id] == epoch {
          active[id] = nil
          readings[id]?.refreshing = false
          if rerun.remove(id) != nil { refresh(id) }
        }
      }
      do {
        let snapshot = try await provider.fetchUsage()
        guard let self, !Task.isCancelled, epochs[id] == epoch else { return }
        if id == .codex { acceptCodexRead(snapshot) }
        else { accept(snapshot) }
      } catch {
        guard let self, !Task.isCancelled, epochs[id] == epoch else { return }
        let status = error as? ProviderStatus ?? (id == .codex ? .appServer : .invalidFile)
        readings[id]?.status = status
        logger.debug("Atualização indisponível para \(id.rawValue, privacy: .public)")
      }
    }
  }

  private func accept(_ snapshot: UsageSnapshot, alertsFrom alertSnapshot: UsageSnapshot? = nil) {
    let id = snapshot.provider
    let previous = readings[id]?.snapshot
    readings[id]?.snapshot = snapshot
    readings[id]?.status = snapshot.partial ? .partial : .updated
    guard snapshot != previous else { return }
    let queued = saveTask
    let alert = settings.notifications && settings.provider(id).notifications
    let name = providers[id]?.name ?? id.rawValue
    let source = alertSnapshot ?? snapshot
    let epoch = epochs[id]
    let thresholds = settings.thresholds
    let age = maxAge(id)
    saveTask = Task { [weak self, cache] in
      await queued?.value
      await cache.save(snapshot)
      if let self, alert, epochs[id] == epoch, settings.notifications,
         settings.provider(id).enabled, settings.provider(id).notifications {
        await notifications.evaluate(source, name: name, thresholds: thresholds, maxAge: age)
      }
    }
  }

  private func apply(_ old: AppSettings) {
    if old.codexPath != settings.codexPath || old.codex.enabled != settings.codex.enabled {
      configure(.codex, clear: old.codexPath != settings.codexPath)
    }
    if old.codexMinutes != settings.codexMinutes || old.codex.enabled != settings.codex.enabled {
      scheduleCodex()
      scheduleResetExpiry()
    }
    if old.antigravityPath != settings.antigravityPath || old.antigravity.enabled != settings.antigravity.enabled {
      configure(.antigravity, clear: old.antigravityPath != settings.antigravityPath)
    }
    if !old.notifications, settings.notifications {
      Task {
        permission = await notifications.authorize()
        updateResetReminders()
      }
    }
    if old.notifications != settings.notifications || old.codex.notifications != settings.codex.notifications {
      updateResetReminders()
    }
  }

  private func configure(_ id: ProviderID, clear: Bool = false) {
    let epoch = epochs[id, default: 0] + 1
    epochs[id] = epoch
    active[id]?.cancel()
    active[id] = nil
    rerun.remove(id)
    let previous = providers.removeValue(forKey: id)
    if id == .codex {
      codexEvents?.cancel()
      resetExpiryTask?.cancel()
      codexPushes.removeAll()
      lastCodexRead = nil
      if clear || !settings.codex.enabled { queueResetReminders(for: nil) }
      if let codex = previous as? CodexProvider { Task { await codex.stop() } }
    } else {
      fileEvents?.cancel()
    }
    if clear {
      readings[id]?.snapshot = nil
      let queued = saveTask
      saveTask = Task { [cache, notifications] in
        await queued?.value
        await cache.remove(id)
        notifications.clear(id)
      }
    }
    let enabled = settings.provider(id).enabled
    readings[id]?.status = enabled ? .loading : .disabled
    readings[id]?.refreshing = false
    guard enabled else { return }
    let provider = id == .codex ? makeCodex(settings.codexPath) : makeAntigravity(settings.antigravityPath)
    providers[id] = provider
    if let codex = provider as? CodexProvider {
      codexEvents = Task { [weak self] in
        let events = await codex.notifications()
        for await update in events {
          guard let self, !Task.isCancelled, epochs[id] == epoch else { break }
          acceptUpdate(update)
        }
      }
    } else if let antigravity = provider as? AntigravityProvider {
      fileEvents = Task { [weak self] in
        for await _ in FileWatcher.changes(to: antigravity.file) {
          guard let self, !Task.isCancelled, epochs[id] == epoch else { break }
          refresh(id, queueIfBusy: true)
        }
      }
      return // The watcher delivers an initial event after arming both sources.
    }
    refresh(id)
  }

  private func acceptCodexRead(_ snapshot: UsageSnapshot) {
    lastCodexRead = snapshot.observedAt
    codexPushes = codexPushes.filter { $0.value.1 > snapshot.observedAt }
    let newer = Set(codexPushes.keys)
    let unmodified = snapshot.limits.filter { !newer.contains($0.id) }
    let alerts = UsageSnapshot(
      provider: .codex, observedAt: snapshot.observedAt, limits: unmodified
    )
    let combined = UsageSnapshot(
      provider: .codex, observedAt: codexPushes.values.map { $0.1 }.max() ?? snapshot.observedAt,
      limits: sortedCodexLimits(unmodified + codexPushes.values.map { $0.0 }),
      partial: snapshot.partial, plan: snapshot.plan, resetCredits: snapshot.resetCredits
    )
    accept(combined, alertsFrom: alerts)
    scheduleResetExpiry()
    updateResetReminders()
  }

  private func acceptUpdate(_ update: UsageSnapshot) {
    if let lastCodexRead, update.observedAt <= lastCodexRead { return }
    let previous = readings[.codex]?.snapshot
    for limit in update.limits { codexPushes[limit.id] = (limit, update.observedAt) }
    let replaced = Set(update.limits.map(\.id))
    let other = previous?.limits.filter { !replaced.contains($0.id) } ?? []
    let combined = UsageSnapshot(
      provider: .codex, observedAt: update.observedAt,
      limits: sortedCodexLimits(update.limits + other),
      partial: update.partial || (lastCodexRead == nil && !other.isEmpty),
      plan: update.plan ?? previous?.plan, resetCredits: previous?.resetCredits
    )
    accept(combined, alertsFrom: update)
  }

  private func sortedCodexLimits(_ limits: [UsageLimit]) -> [UsageLimit] {
    limits.sorted {
      let left = $0.group ?? ""
      let right = $1.group ?? ""
      if left != right { return left < right }
      return ($0.window.minutes ?? Int.max, $0.id) < ($1.window.minutes ?? Int.max, $1.id)
    }
  }

  private func scheduleCodex() {
    timer?.cancel()
    guard settings.codex.enabled, !sleeping else { return }
    let minutes = min(max(1, settings.codexMinutes), 120)
    timer = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(60 * minutes), tolerance: .seconds(5)) }
        catch { break }
        self?.refresh(.codex)
      }
    }
  }

  private func scheduleResetExpiry() {
    resetExpiryTask?.cancel()
    let now = Date.now
    let interval = 60 * Double(min(max(1, settings.codexMinutes), 120))
    guard !sleeping, lastCodexRead != nil,
          let expiry = readings[.codex]?.snapshot?.resetCredits?.nextExpiration(after: now),
          expiry.timeIntervalSince(now) <= interval else { return }
    resetExpiryTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(expiry.timeIntervalSince(now))) }
      catch { return }
      self?.refresh(.codex, queueIfBusy: true)
    }
  }

  private func updateResetReminders() {
    guard settings.notifications, settings.codex.enabled, settings.codex.notifications else {
      queueResetReminders(for: nil)
      return
    }
    guard lastCodexRead != nil else { return }
    let now = Date.now
    let credits = readings[.codex]?.snapshot?.resetCredits
    guard let credits else {
      queueResetReminders(for: nil)
      return
    }
    guard now.timeIntervalSince(credits.observedAt) < maxAge(.codex) else { return }
    queueResetReminders(for: credits.nextExpiration(after: now))
  }

  private func queueResetReminders(for expiration: Date?) {
    let previous = resetReminderTask
    previous?.cancel()
    resetReminderTask = Task { [notifications] in
      await previous?.value
      guard !Task.isCancelled else { return }
      await notifications.scheduleResetReminders(for: expiration)
    }
  }

  func maxAge(_ id: ProviderID) -> TimeInterval {
    if id == .antigravity { return 60 * Double(min(max(settings.staleMinutes, 1), 1440)) }
    return 120 * Double(min(max(settings.codexMinutes, 1), 120))
  }

  func status(_ id: ProviderID, now: Date) -> ProviderStatus {
    let reading = readings[id] ?? Reading()
    if reading.status == .updated || reading.status == .partial,
       reading.snapshot?.isStale(at: now, after: maxAge(id)) == true { return .stale }
    return reading.status
  }

  func showsOldData(_ id: ProviderID, now: Date) -> Bool {
    guard readings[id]?.snapshot != nil else { return false }
    return ![.updated, .partial, .disabled].contains(status(id, now: now))
  }

  func updatePermissions() async {
    permission = await notifications.permission()
    loginStatus = SMAppService.mainApp.status
    if ready { updateResetReminders() }
  }

  func testNotification() async {
    do {
      try await notifications.test()
      testMessage = "Notificação de teste enviada."
    } catch Notifications.TestError.denied {
      testMessage = "Autorize o My AI Usage em Ajustes do Sistema › Notificações."
    } catch {
      testMessage = "O macOS não aceitou a notificação de teste."
    }
    permission = await notifications.permission()
    updateResetReminders()
  }

  func setLogin(_ enabled: Bool) {
    loginMessage = nil
    do {
      if enabled {
        if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
      } else if [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) {
        try SMAppService.mainApp.unregister()
      }
    } catch {
      loginMessage = "Revise o registro em Ajustes do Sistema › Geral › Itens de Início de Sessão."
    }
    loginStatus = SMAppService.mainApp.status
    if loginStatus == .requiresApproval {
      loginMessage = "Autorize o aplicativo em Ajustes do Sistema › Geral › Itens de Início de Sessão."
    }
  }

  func restoreDefaults() {
    setLogin(false)
    settings = AppSettings()
  }

  func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}
