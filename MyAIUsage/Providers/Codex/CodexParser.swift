import Foundation

public enum CodexParser {
  private struct Payload: Decodable {
    let rateLimits: QuotaEntry<Bucket>?
    let rateLimitsByLimitId: QuotaEntry<[String: QuotaEntry<Bucket>]>?
    let rateLimitResetCredits: QuotaEntry<CreditSummary>?
  }

  private struct CreditSummary: Decodable {
    let availableCount: Int
    let credits: QuotaEntry<[QuotaEntry<Credit>]>?

    func normalized(at date: Date) -> ResetCredits? {
      guard availableCount >= 0 else { return nil }
      var ids = Set<String>()
      var expirations: [Date] = []
      for entry in credits?.value ?? [] {
        guard let credit = entry.value, credit.status == "available", credit.resetType == "codexRateLimits",
              !credit.id.isEmpty, ids.insert(credit.id).inserted else { continue }
        if let timestamp = credit.expiresAt {
          expirations.append(Date(timeIntervalSince1970: Double(timestamp)))
        }
      }
      return ResetCredits(
        observedAt: date, hasCompleteDetails: ids.count == availableCount,
        availableCount: availableCount, expirations: ids.count <= availableCount ? expirations.sorted() : []
      )
    }
  }

  private struct Credit: Decodable {
    let id: String
    let resetType: String
    let status: String
    let expiresAt: Int64?
  }

  private struct Bucket: Decodable {
    let limitId: String?
    let limitName: String?
    let planType: String?
    let primary: QuotaEntry<Window>?
    let secondary: QuotaEntry<Window>?
  }

  private struct Window: Decodable {
    let usedPercent: Double?
    let windowDurationMins: Int?
    let resetsAt: Double?
  }

  public static func parse(_ data: Data, at date: Date = .now) throws -> UsageSnapshot {
    let payload = try JSONDecoder().decode(Payload.self, from: data)
    let resetCredits = payload.rateLimitResetCredits?.value?.normalized(at: date)
    var categories: [String: Bucket] = [:]
    var partial = (payload.rateLimits != nil && payload.rateLimits?.value == nil)
      || (payload.rateLimitsByLimitId != nil && payload.rateLimitsByLimitId?.value == nil)
    if let primary = payload.rateLimits?.value {
      categories[primary.limitId ?? "codex"] = primary
    }
    for (key, entry) in (payload.rateLimitsByLimitId?.value ?? [:]).sorted(by: { $0.key < $1.key }) {
      if let value = entry.value { categories[value.limitId ?? key] = value }
      else { partial = true }
    }
    var limits: [UsageLimit] = []
    for key in categories.keys.sorted() {
      guard let bucket = categories[key] else { continue }
      for (position, wrapped) in [("primary", bucket.primary), ("secondary", bucket.secondary)] {
        guard let wrapped else { continue }
        guard let entry = wrapped.value, let used = entry.usedPercent, (0...100).contains(used) else {
          partial = true
          continue
        }
        let window = UsageWindow(
          minutes: entry.windowDurationMins,
          resetsAt: entry.resetsAt.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        )
        if window.minutes == nil || window.resetsAt == nil { partial = true }
        let duration = window.minutes.map(String.init) ?? position
        let baseID = "\(key)/\(duration)"
        let id = limits.contains { $0.id == baseID } ? "\(baseID)/\(position)" : baseID
        limits.append(UsageLimit(
          id: id, group: key == "codex" ? nil : bucket.limitName ?? key,
          window: window, remaining: 100 - used
        ))
      }
    }
    guard !limits.isEmpty || resetCredits != nil else { throw ProviderStatus.noLimits }
    return UsageSnapshot(
      provider: .codex, observedAt: date,
      limits: limits.sorted {
        let left = $0.group ?? ""
        let right = $1.group ?? ""
        if left != right { return left < right }
        return ($0.window.minutes ?? Int.max, $0.id) < ($1.window.minutes ?? Int.max, $1.id)
      },
      partial: partial || limits.isEmpty,
      plan: payload.rateLimits?.value?.planType ?? categories["codex"]?.planType,
      resetCredits: resetCredits
    )
  }
}
