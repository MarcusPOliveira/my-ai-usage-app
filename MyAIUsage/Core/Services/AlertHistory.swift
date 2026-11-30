import Foundation

public struct AlertHistory: Codable, Sendable {
  private struct Reading: Codable, Sendable {
    var remaining: Double
    var reset: Date?
    var observed: Date?
    var sent: Set<NotificationThreshold> = []
  }

  private var readings: [String: Reading] = [:]

  public init() {}

  public mutating func evaluate(
    _ snapshot: UsageSnapshot, thresholds: Set<NotificationThreshold>, now: Date, maxAge: TimeInterval
  ) -> [(UsageLimit, NotificationThreshold)] {
    guard !snapshot.isStale(at: now, after: maxAge) else { return [] }
    return snapshot.limits.compactMap { limit in
      let reset = limit.window.resetsAt
      if let reset, reset <= now { return nil }
      let key = "\(snapshot.provider.rawValue)/\(limit.id)"
      var previous = readings[key]
      if let observed = previous?.observed, snapshot.observedAt < observed { return nil }
      if let oldReset = previous?.reset,
         let reset, snapshot.observedAt >= oldReset, reset > oldReset {
        previous = nil
      }
      var reading = Reading(
        remaining: limit.remaining, reset: reset ?? previous?.reset,
        observed: snapshot.observedAt, sent: previous?.sent ?? []
      )
      let crossed = thresholds.filter { threshold in
        limit.remaining <= Double(threshold.rawValue)
          && (previous?.remaining ?? 101) > Double(threshold.rawValue)
          && !reading.sent.contains(threshold)
      }
      reading.sent.formUnion(crossed)
      readings[key] = reading
      return crossed.min(by: { $0.rawValue < $1.rawValue }).map { (limit, $0) }
    }
  }

  public mutating func clear(_ id: ProviderID) {
    readings = readings.filter { !$0.key.hasPrefix("\(id.rawValue)/") }
  }
}
