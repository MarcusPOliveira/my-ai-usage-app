import AppKit
import Observation
import SwiftUI
#if SWIFT_PACKAGE
import UsageCore
#endif

@main
enum MyAIUsageApp {
  @MainActor static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
  private let store = UsageStore()
  private let popover = NSPopover()
  private var item: NSStatusItem?
  private var settingsWindow: NSWindow?
  private var localPopoverMonitor: Any?
  private var globalPopoverMonitor: Any?
  private var quitting = false

  func applicationDidFinishLaunching(_ notification: Notification) {
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item?.autosaveName = "MyAIUsage"
    item?.button?.target = self
    item?.button?.action = #selector(togglePopover)
    item?.button?.imagePosition = .imageOnly
    popover.behavior = .applicationDefined
    popover.delegate = self
    popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    popover.contentViewController = NSHostingController(rootView: Dashboard(
      store: store, openSettings: { [weak self] in self?.openSettings() }
    ))
    let workspace = NSWorkspace.shared.notificationCenter
    workspace.addObserver(self, selector: #selector(sleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
    workspace.addObserver(self, selector: #selector(wake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
    observe()
    Task { await store.start() }
  }

  func applicationDidBecomeActive(_ notification: Notification) {
    Task { await store.updatePermissions() }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if quitting { return .terminateLater }
    quitting = true
    popover.performClose(nil)
    Task {
      await store.shutdown()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  @objc private func sleep(_ notification: Notification) { store.suspend() }
  @objc private func wake(_ notification: Notification) { store.resume() }

  private func observe() {
    withObservationTracking {
      updateStatusItem()
      let appearance = store.settings.theme.appearance
      popover.appearance = appearance
      settingsWindow?.appearance = appearance
    } onChange: { [weak self] in
      Task { @MainActor in self?.observe() }
    }
  }

  private func updateStatusItem() {
    let settings = store.settings
    let indicators = ProviderPresentation.menuOrder.compactMap { provider -> Indicator? in
      let options = settings.provider(provider.id)
      guard options.showsIndicator, options.enabled else { return nil }
      let limit = store.readings[provider.id]?.snapshot?.selectedLimit(options.selection)
      let percentage = limit.map { settings.showsUsed ? $0.used : $0.remaining }
      return Indicator(
        title: provider.name,
        value: percentage.map(UsageFormatting.percentile) ?? "—",
        icon: settings.showsIcons ? ProviderArtwork.image(provider.id) : nil
      )
    }
    guard let button = item?.button else { return }
    if indicators.isEmpty {
      button.image = NSImage(systemSymbolName: "chart.bar", accessibilityDescription: "AI Usage")
    } else {
      button.image = indicatorImage(indicators)
    }
    let summary = ["AI Usage"] + indicators.map { "\($0.title) \($0.value)" }
    button.setAccessibilityLabel(summary.joined(separator: ", "))
    button.toolTip = summary.joined(separator: " · ")
  }

  private struct Indicator {
    let title: String
    let value: String
    let icon: NSImage?
  }

  private func indicatorImage(_ indicators: [Indicator]) -> NSImage {
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
      .foregroundColor: NSColor.black
    ]
    let pieces: [(NSAttributedString, NSImage?)] = indicators.map {
      (NSAttributedString(string: $0.value, attributes: attributes), $0.icon)
    }
    let widths = pieces.map { ceil($0.0.size().width) + ($0.1 == nil ? 0 : 17) }
    let size = NSSize(width: widths.reduce(0, +) + CGFloat(pieces.count - 1) * 10, height: 18)
    let image = NSImage(size: size, flipped: false) { _ in
      var x: CGFloat = 0
      for (index, piece) in pieces.enumerated() {
        let (text, icon) = piece
        if let icon {
          icon.draw(in: NSRect(x: x, y: 2, width: 13, height: 13))
        }
        text.draw(at: NSPoint(x: x + (icon == nil ? 0 : 17), y: (size.height - text.size().height) / 2))
        x += widths[index] + 10
      }
      return true
    }
    image.isTemplate = true
    return image
  }

  @objc private func togglePopover() {
    if popover.isShown {
      popover.performClose(nil)
    } else if let button = item?.button {
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
      if popover.isShown { monitorPopoverDismissal() }
    }
  }

  private func monitorPopoverDismissal() {
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    globalPopoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
      MainActor.assumeIsolated { self?.popover.performClose(nil) }
    }
    localPopoverMonitor = NSEvent.addLocalMonitorForEvents(matching: [clicks, .keyDown]) { [weak self] event in
      guard let self else { return event }
      if event.type == .keyDown {
        guard event.charactersIgnoringModifiers == "\u{1B}" else { return event } // Escape
        popover.performClose(nil)
        return nil
      }
      let panelWindow = popover.contentViewController?.view.window
      let anchorWindow = item?.button?.window
      if event.window == nil || (event.window !== panelWindow && event.window !== anchorWindow) {
        popover.performClose(nil)
      }
      return event
    }
  }

  func popoverWillClose(_ notification: Notification) {
    if let localPopoverMonitor { NSEvent.removeMonitor(localPopoverMonitor) }
    if let globalPopoverMonitor { NSEvent.removeMonitor(globalPopoverMonitor) }
    localPopoverMonitor = nil
    globalPopoverMonitor = nil
  }

  private func openSettings() {
    popover.performClose(nil)
    if settingsWindow == nil {
      let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: store)))
      window.title = "Configurações do My AI Usage"
      window.styleMask = [.titled, .closable, .miniaturizable]
      window.isReleasedWhenClosed = false
      window.appearance = store.settings.theme.appearance
      window.center()
      settingsWindow = window
    }
    NSApp.activate(ignoringOtherApps: true)
    settingsWindow?.makeKeyAndOrderFront(nil)
    Task { await store.updatePermissions() }
  }
}
