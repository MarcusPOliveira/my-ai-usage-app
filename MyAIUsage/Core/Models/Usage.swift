import Foundation

public struct ProviderID: RawRepresentable, Codable, Hashable, Sendable, Identifiable {
  public let rawValue: String
  public var id: String { rawValue }

  public init(rawValue: String) { self.rawValue = rawValue }
  public static let codex = Self(rawValue: "codex")
  public static let antigravity = Self(rawValue: "antigravity")
}

public struct UsageWindow: Codable, Equatable, Sendable {
  public let minutes: Int?
  public let name: String?
  public let resetsAt: Date?

  public init(minutes: Int?, name: String? = nil, resetsAt: Date?) {
    self.minutes = minutes.flatMap { $0 > 0 ? $0 : nil }
    self.name = name
    self.resetsAt = resetsAt
  }
}

public struct UsageLimit: Codable, Equatable, Identifiable, Sendable {
  public let id: String
  public let group: String?
  public let window: UsageWindow
  public let remaining: Double

  public init(id: String, group: String? = nil, window: UsageWindow, remaining: Double) {
    self.id = id
    self.group = group
    self.window = window
    self.remaining = remaining
  }

  public var used: Double { 100 - remaining }
}

public struct ResetCredits: Codable, Equatable, Sendable {
  public let observedAt: Date
  public let hasCompleteDetails: Bool
  let availableCount: Int
  let expirations: [Date]

  public func available(at now: Date) -> Int {
    max(0, availableCount - expirations.filter { $0 <= now }.count)
  }

  public func nextExpiration(after now: Date) -> Date? {
    guard available(at: now) > 0 else { return nil }
    return expirations.filter { $0 > now }.min()
  }
}

public enum ResetReminder: Int, CaseIterable, Sendable {
  case oneDay = 1440, eightHours = 480, oneHour = 60, tenMinutes = 10

  public static let identifierPrefix = "codex.reset-expiration."

  public func identifier(for expiration: Date) -> String {
    "\(Self.identifierPrefix)\(expiration.timeIntervalSince1970).\(rawValue)"
  }

  public func scheduledDate(for expiration: Date, after now: Date) -> Date? {
    let date = expiration.addingTimeInterval(-60 * Double(rawValue))
    return date > now ? date : nil
  }
}

public struct UsageSnapshot: Codable, Equatable, Sendable {
  public let provider: ProviderID
  public let observedAt: Date
  public let limits: [UsageLimit]
  public let partial: Bool
  public let plan: String?
  public let resetCredits: ResetCredits?

  public init(
    provider: ProviderID, observedAt: Date, limits: [UsageLimit], partial: Bool = false,
    plan: String? = nil, resetCredits: ResetCredits? = nil
  ) {
    self.provider = provider
    self.observedAt = observedAt
    self.limits = limits
    self.partial = partial
    self.plan = plan
    self.resetCredits = resetCredits
  }

  public func isStale(at now: Date, after interval: TimeInterval) -> Bool {
    now.timeIntervalSince(observedAt) >= interval
  }

  public func selectedLimit(_ selection: String?) -> UsageLimit? {
    if let selection { return limits.first { $0.id == selection } }
    return limits.min {
      let left = $0.window.minutes ?? Int.max
      let right = $1.window.minutes ?? Int.max
      if left != right { return left < right }
      if $0.remaining != $1.remaining { return $0.remaining < $1.remaining }
      return $0.id < $1.id
    }
  }
}

public enum ProviderStatus: Error, Equatable, Sendable {
  case loading, updated, stale, partial, disabled, offline
  case missingExecutable, invalidExecutable, unauthenticated, appServer, timeout
  case missingFile, invalidFile, noLimits

  public var text: String {
    switch self {
    case .loading: "Carregando…"
    case .updated: "Atualizado"
    case .stale: "Desatualizado"
    case .partial: "Dados parciais"
    case .disabled: "Desabilitado"
    case .offline: "Sem conexão"
    case .missingExecutable: "Codex não instalado ou não encontrado"
    case .invalidExecutable: "Executável do Codex inválido"
    case .unauthenticated: "Entre no Codex com codex login no Terminal."
    case .appServer: "Falha no Codex App Server"
    case .timeout: "Codex App Server não respondeu a tempo"
    case .missingFile: "Arquivo JSON ainda não criado"
    case .invalidFile: "Arquivo JSON inválido ou incompleto"
    case .noLimits: "Nenhuma cota disponível"
    }
  }
}

// Decode quota collections element by element so one changed entry cannot hide valid siblings.
struct QuotaEntry<Value: Decodable>: Decodable {
  let value: Value?

  init(from decoder: any Decoder) {
    value = try? Value(from: decoder)
  }
}
