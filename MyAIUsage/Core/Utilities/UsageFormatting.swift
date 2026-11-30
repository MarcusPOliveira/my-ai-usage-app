import Foundation

public enum UsageFormatting {
  public static func window(_ minutes: Int) -> String {
    if minutes == 10_080 { return "Semanal" }
    if minutes >= 1440, minutes.isMultiple(of: 1440) {
      let days = minutes / 1440
      return days == 1 ? "1 dia" : "\(days) dias"
    }
    if minutes.isMultiple(of: 60) {
      let hours = minutes / 60
      return hours == 1 ? "1 hora" : "\(hours) horas"
    }
    return "\(minutes) min"
  }

  public static func title(_ limit: UsageLimit, provider: ProviderID) -> String {
    let duration = limit.window.minutes.map(window)
    if provider == .codex, limit.group == nil {
      if limit.window.minutes == 10_080 { return "Limite semanal" }
      if let duration { return "Sessão · \(duration)" }
    }
    let label = duration ?? limit.window.name
    return [limit.group, label].compactMap { $0 }.joined(separator: " · ").nonEmpty ?? "Cota"
  }

  public static func countdown(to reset: Date, from now: Date) -> String? {
    let seconds = reset.timeIntervalSince(now)
    guard seconds > 0 else { return nil }
    let minutes = Int(min(ceil(seconds / 60), Double(Int32.max)))
    if minutes >= 1440 { return "\(minutes / 1440)d \(minutes % 1440 / 60)h" }
    if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)min" }
    return "\(minutes)min"
  }

  public static func percentile(_ value: Double) -> String {
    if value > 0 && value < 0.05 { return "<0,1%" }
    if value > 99.95 && value < 100 { return ">99,9%" }
    return value.formatted(.number.locale(Locale(identifier: "pt_BR")).precision(.fractionLength(0...1))) + "%"
  }

  public static func date(_ value: Date) -> String {
    value.formatted(.dateTime.day().month().hour().minute().locale(Locale(identifier: "pt_BR")))
  }
}

private extension String {
  var nonEmpty: String? { isEmpty ? nil : self }
}
