import Foundation

public enum NotificationThreshold: Int, Codable, CaseIterable, Hashable, Sendable {
  case low = 25, veryLow = 10, critical = 5, exhausted = 0
}

public enum AppTheme: String, Codable, CaseIterable, Sendable {
  case system, light, dark

  public var label: String {
    switch self {
    case .system: "Automático"
    case .light: "Claro"
    case .dark: "Escuro"
    }
  }
}

public struct ProviderSettings: Codable, Equatable, Sendable {
  public var enabled = true
  public var showsIndicator = true
  public var selection: String?
  public var notifications = true

  public init() {}
}

public struct AppSettings: Codable, Equatable, Sendable {
  public var codex = ProviderSettings()
  public var antigravity = ProviderSettings()
  public var showsUsed = false
  public var showsIcons = true
  public var theme = AppTheme.system
  public var codexPath = ""
  public var codexMinutes = 5
  public var antigravityPath = "~/.agy-usage.json"
  public var staleMinutes = 30
  public var notifications = false
  public var thresholds = Set(NotificationThreshold.allCases)

  public init() {}

  public func provider(_ id: ProviderID) -> ProviderSettings {
    id == .codex ? codex : antigravity
  }

  public static func load(_ defaults: UserDefaults = .standard) -> Self {
    guard let data = defaults.data(forKey: "settings"),
          let value = try? JSONDecoder().decode(Self.self, from: data)
    else { return Self() }
    return value
  }

  public func save(_ defaults: UserDefaults = .standard) {
    if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: "settings") }
  }
}
