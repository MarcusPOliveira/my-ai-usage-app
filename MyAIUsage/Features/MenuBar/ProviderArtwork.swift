import AppKit
import SwiftUI
#if SWIFT_PACKAGE
import UsageCore
#endif

@MainActor
enum ProviderArtwork {
  private static var images: [ProviderID: NSImage] = [:]

  static func image(_ id: ProviderID) -> NSImage {
    if let existing = images[id] { return existing }
    let image = Bundle.main.url(forResource: id.rawValue, withExtension: "pdf")
      .flatMap(NSImage.init(contentsOf:))
      ?? NSImage(systemSymbolName: id == .codex ? "circle.hexagongrid.fill" : "sparkle", accessibilityDescription: nil)
      ?? NSImage(size: NSSize(width: 16, height: 16))
    image.isTemplate = true
    images[id] = image
    return image
  }

  static func tint(_ id: ProviderID) -> Color {
    id == .codex ? Color(red: 59/255, green: 168/255, blue: 135/255)
      : Color(red: 115/255, green: 151/255, blue: 237/255)
  }
}

extension AppTheme {
  var appearance: NSAppearance? {
    switch self {
    case .system: nil
    case .light: NSAppearance(named: .aqua)
    case .dark: NSAppearance(named: .darkAqua)
    }
  }
}
