import Foundation

public enum AntigravityParser {
  private struct Envelope: Decodable {
    let status: String
    let command: Command?
    let timestamp: String?

    struct Command: Decodable {
      let name: String
      let data: Payload?
    }
  }

  private struct Payload: Decodable {
    let groups: [QuotaEntry<Group>]
  }

  private struct Group: Decodable {
    let name: String?
    let buckets: [QuotaEntry<Bucket>]
  }

  private struct Bucket: Decodable {
    let id: String?
    let name: String?
    let window: String?
    let remaining_fraction: Double?
    let reset_time: String?
    let disabled: Bool?
  }

  public static func parse(_ data: Data, modifiedAt: Date) throws -> UsageSnapshot {
    let decoder = JSONDecoder()
    if let envelope = try? decoder.decode(Envelope.self, from: data) {
      return try normalize(envelope, modifiedAt: modifiedAt)
    }
    guard let text = String(data: data, encoding: .utf8) else { throw ProviderStatus.invalidFile }
    // agy can emit a compact envelope alongside diagnostic lines.
    let envelopes = text.split(whereSeparator: \.isNewline).compactMap { line -> Envelope? in
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard trimmed.first == "{" else { return nil }
      return try? decoder.decode(Envelope.self, from: Data(trimmed.utf8))
    }
    guard let envelope = envelopes.last else { throw ProviderStatus.invalidFile }
    return try normalize(envelope, modifiedAt: modifiedAt)
  }

  private static func normalize(_ envelope: Envelope, modifiedAt: Date) throws -> UsageSnapshot {
    guard envelope.status == "SUCCESS", envelope.command?.name == "usage",
          let payload = envelope.command?.data
    else { throw ProviderStatus.invalidFile }

    var limits: [UsageLimit] = []
    var seen = Set<String>()
    var partial = false
    for entry in payload.groups {
      guard let group = entry.value, let name = group.name, !name.isEmpty else {
        partial = true
        continue
      }
      for entry in group.buckets {
        let bucket = entry.value
        if bucket?.disabled == true { continue }
        guard let bucket, let id = bucket.id, !id.isEmpty, let fraction = bucket.remaining_fraction,
              (0...1).contains(fraction), seen.insert(id).inserted
        else {
          partial = true
          continue
        }
        let minutes: Int? = switch bucket.window {
        case "5h": 300
        case "weekly": 10_080
        default: nil
        }
        let reset = bucket.reset_time.flatMap(parseDate)
        if reset == nil || (minutes == nil && bucket.name == nil && bucket.window == nil) { partial = true }
        limits.append(UsageLimit(
          id: id, group: name,
          window: UsageWindow(minutes: minutes, name: bucket.name ?? bucket.window, resetsAt: reset),
          remaining: fraction * 100
        ))
      }
    }
    if limits.isEmpty, partial { throw ProviderStatus.invalidFile }
    if limits.isEmpty { throw ProviderStatus.noLimits }
    let timestamp = envelope.timestamp.flatMap(parseDate).flatMap {
      $0 <= modifiedAt.addingTimeInterval(60) ? min($0, modifiedAt) : nil
    }
    return UsageSnapshot(
      provider: .antigravity, observedAt: timestamp ?? modifiedAt, limits: limits, partial: partial
    )
  }

  private static func parseDate(_ string: String) -> Date? {
    (try? Date(string, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon)))
      ?? (try? Date(string, strategy: .iso8601))
  }
}
