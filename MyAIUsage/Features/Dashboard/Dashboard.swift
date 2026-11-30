import SwiftUI
#if SWIFT_PACKAGE
import UsageCore
#endif

struct Dashboard: View {
  let store: UsageStore
  let openSettings: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @StateObject private var layout = LayoutMetrics()

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      VStack(spacing: 0) {
        header
        Divider()
        ScrollView {
          sections(now: context.date)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { layout.height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(440, layout.height))
        Divider()
        footer(now: context.date)
      }
    }
    .frame(width: 364)
  }

  private final class LayoutMetrics: ObservableObject {
    @Published var height: CGFloat = 280
  }

  private var header: some View {
    HStack(spacing: 12) {
      Text("AI Usage").font(.headline)
      Spacer()
      Button { store.refreshAll() } label: {
        Image(systemName: "arrow.clockwise").frame(width: 23, height: 23)
      }
      .help("Atualizar cotas")
      .accessibilityLabel("Atualizar cotas")
      .disabled(!store.settings.codex.enabled && !store.settings.antigravity.enabled)
      Button(action: openSettings) {
        Image(systemName: "gearshape").frame(width: 23, height: 23)
      }
      .help("Abrir configurações")
      .accessibilityLabel("Abrir configurações")
    }
    .buttonStyle(.borderless)
    .font(.system(size: 14))
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  private func sections(now: Date) -> some View {
    VStack(spacing: 0) {
      section(.codex, now: now)
      Divider().padding(.horizontal, 16)
      section(.antigravity, now: now)
    }
  }

  private func section(_ provider: ProviderPresentation, now: Date) -> some View {
    let reading = store.readings[provider.id]
    let status = store.status(provider.id, now: now)
    let old = store.showsOldData(provider.id, now: now)
    return VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 9) {
        Image(nsImage: ProviderArtwork.image(provider.id))
          .resizable().scaledToFit().frame(width: 19, height: 19)
          .foregroundStyle(ProviderArtwork.tint(provider.id))
          .accessibilityHidden(true)
          .frame(width: 30, height: 30)
          .background(ProviderArtwork.tint(provider.id).opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
        VStack(alignment: .leading, spacing: 2) {
          Text(provider.name).font(.system(size: 13, weight: .semibold))
          Text(provider.subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        Spacer()
        if reading?.refreshing == true {
          ProgressView().controlSize(.small).accessibilityLabel("Atualizando \(provider.name)")
        }
        if provider.id == .antigravity, status != .disabled {
          Button { store.copy(UsageStore.command) } label: {
            Image(systemName: "terminal").font(.system(size: 13))
          }
          .buttonStyle(.borderless)
          .help("Copiar agy-usage")
          .accessibilityLabel("Copiar agy-usage")
        }
      }
      if status != .disabled, let snapshot = reading?.snapshot {
        ForEach(snapshot.limits) { limit in
          row(limit, provider: provider.id, now: now)
        }
        if provider.id == .codex {
          resetCredits(snapshot.resetCredits, now: now)
        } else if provider.id == .antigravity {
          Text("Arquivo de \(UsageFormatting.date(snapshot.observedAt))")
            .font(.caption2).foregroundStyle(.secondary)
        }
      }
      if status != .updated || old {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
          Image(systemName: old || status == .partial ? "exclamationmark.circle" : "info.circle")
            .accessibilityHidden(true)
          Text(status == .loading && old ? "Último registro · Atualizando…" : status.text)
          if old && status != .stale && status != .loading { Text("· Dados antigos") }
        }
        .font(.caption)
        .foregroundStyle(old || status == .partial ? Color.orange : Color.secondary)
        .fixedSize(horizontal: false, vertical: true)
        if status == .missingFile {
          Text("Adicione o alias ao ~/.zshrc e execute agy-usage no Terminal.")
            .font(.caption).foregroundStyle(.secondary)
          Button("Copiar configuração do alias") { store.copy(UsageStore.alias) }
            .controlSize(.small)
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
  }

  private func resetCredits(_ credits: ResetCredits?, now: Date) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline) {
        Text("Resets gratuitos").font(.subheadline)
        Spacer()
        Text(credits.map { String($0.available(at: now)) } ?? "—")
          .font(.subheadline.weight(.semibold)).monospacedDigit()
          .accessibilityLabel(credits.map { "\($0.available(at: now)) disponíveis" } ?? "Saldo indisponível")
      }
      if let credits, credits.available(at: now) > 0 {
        Text(resetExpiration(credits, now: now))
          .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
      } else if credits == nil {
        Text("Saldo indisponível").font(.caption2).foregroundStyle(.secondary)
          .accessibilityHidden(true)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private func resetExpiration(_ credits: ResetCredits, now: Date) -> String {
    if let expiry = credits.nextExpiration(after: now) {
      let label = credits.hasCompleteDetails ? "Próximo vencimento" : "Vencimento informado mais próximo"
      return "\(label) · \(UsageFormatting.date(expiry))"
    }
    return credits.hasCompleteDetails ? "Sem vencimento informado" : "Vencimento indisponível"
  }

  private func row(_ limit: UsageLimit, provider: ProviderID, now: Date) -> some View {
    let percentage = store.settings.showsUsed ? limit.used : limit.remaining
    let tint = limit.remaining <= 5 ? Color.red : limit.remaining <= 10 ? Color.orange : ProviderArtwork.tint(provider)
    let label = UsageFormatting.title(limit, provider: provider)
    let value = UsageFormatting.percentile(percentage) + (store.settings.showsUsed ? " utilizado" : " restante")
    return VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(label).font(.subheadline)
        Spacer(minLength: 4)
        Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize()
      }
      GeometryReader { geometry in
        Capsule().fill(.secondary.opacity(0.15))
          .overlay(alignment: .leading) {
            Capsule().fill(tint).frame(width: geometry.size.width * percentage / 100)
          }
      }
      .frame(height: 6)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: percentage)
      .accessibilityHidden(true)
      Text(resetMessage(limit, provider: provider, now: now))
        .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
    }
    .accessibilityElement(children: .combine)
  }

  private func resetMessage(_ limit: UsageLimit, provider: ProviderID, now: Date) -> String {
    guard let reset = limit.window.resetsAt else { return "Renovação indisponível" }
    if let time = UsageFormatting.countdown(to: reset, from: now) { return "Renova em \(time)" }
    return provider == .antigravity
      ? "Renovação atingida · Atualize o arquivo manualmente"
      : "Renovação atingida · Aguardando confirmação"
  }

  private func footer(now: Date) -> some View {
    let ids = ProviderPresentation.panelOrder.map(\.id).filter { store.settings.provider($0).enabled }
    let dates = ids.compactMap { store.readings[$0]?.snapshot?.observedAt }
    let healthy = !ids.isEmpty && ids.allSatisfy { store.status($0, now: now) == .updated }
    return HStack(spacing: 6) {
      Circle().fill(healthy ? Color.green : dates.isEmpty ? Color.secondary : Color.orange)
        .frame(width: 6, height: 6).accessibilityHidden(true)
      Text(dates.max().map { "Última atualização · \(UsageFormatting.date($0))" } ?? "Aguardando dados")
      Spacer()
    }
    .font(.caption2).foregroundStyle(.secondary)
    .padding(.horizontal, 16).padding(.vertical, 9)
    .accessibilityLabel(healthy ? "Dados atualizados" : "Consulte o status de cada provedor")
    .accessibilityValue(dates.max().map(UsageFormatting.date) ?? "Sem atualização")
  }
}
