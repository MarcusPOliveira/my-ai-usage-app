import SwiftUI
import UserNotifications
#if SWIFT_PACKAGE
import UsageCore
#endif

struct SettingsView: View {
  @Bindable var store: UsageStore

  var body: some View {
    TabView {
      form { general }.tabItem { Label("Geral", systemImage: "gearshape") }
      form { providers }.tabItem { Label("Provedores", systemImage: "chart.bar.xaxis") }
      form { alerts }.tabItem { Label("Notificações", systemImage: "bell") }
      form { about }.tabItem { Label("Sobre", systemImage: "info.circle") }
    }
    .frame(width: 565, height: 490)
    .onAppear { Task { await store.updatePermissions() } }
  }

  private func form<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    Form(content: content).formStyle(.grouped)
  }

  private var general: some View {
    Group {
      Section("Aplicativo") {
        Toggle("Iniciar com o macOS", isOn: Binding(
          get: { store.loginStatus == .enabled || store.loginStatus == .requiresApproval },
          set: store.setLogin
        ))
        if let message = store.loginMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
        LabeledContent("Tema") {
          Picker("Tema", selection: $store.settings.theme) {
            ForEach(AppTheme.allCases, id: \.self) { Text($0.label).tag($0) }
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .fixedSize()
        }
      }
      Section("Barra de menus") {
        Picker("Percentual", selection: $store.settings.showsUsed) {
          Text("Restante").tag(false)
          Text("Utilizado").tag(true)
        }
        Toggle("Mostrar ícones dos provedores", isOn: $store.settings.showsIcons)
        indicator(.antigravity, visible: $store.settings.antigravity.showsIndicator, selection: $store.settings.antigravity.selection)
        indicator(.codex, visible: $store.settings.codex.showsIndicator, selection: $store.settings.codex.selection)
      }
      Section {
        Button("Encerrar aplicativo") { NSApp.terminate(nil) }
      }
    }
  }

  private func indicator(
    _ provider: ProviderPresentation, visible: Binding<Bool>, selection: Binding<String?>
  ) -> some View {
    let limits = store.readings[provider.id]?.snapshot?.limits ?? []
    return Group {
      Toggle("Mostrar \(provider.name) na barra de menus", isOn: visible)
      Picker("Cota de \(provider.name)", selection: selection) {
        Text("Menor duração disponível").tag(nil as String?)
        ForEach(limits) { limit in
          Text(UsageFormatting.title(limit, provider: provider.id)).tag(Optional(limit.id))
        }
        if let id = selection.wrappedValue, !limits.contains(where: { $0.id == id }) {
          Text("Cota selecionada indisponível").tag(Optional(id))
        }
      }
      .disabled(!visible.wrappedValue)
    }
  }

  private var providers: some View {
    Group {
      Section("Codex") {
        Toggle("Habilitar Codex", isOn: $store.settings.codex.enabled)
        PathField(label: "Executável", prompt: "Detectar automaticamente", value: $store.settings.codexPath)
        Stepper("Atualizar a cada \(store.settings.codexMinutes) min", value: $store.settings.codexMinutes, in: 1...120)
        integrationStatus(.codex)
      }
      Section("Antigravity") {
        Toggle("Habilitar Antigravity", isOn: $store.settings.antigravity.enabled)
        PathField(label: "Arquivo JSON", prompt: "~/.agy-usage.json", value: $store.settings.antigravityPath)
        Stepper("Considerar desatualizado após \(store.settings.staleMinutes) min",
                value: $store.settings.staleMinutes, in: 1...1440)
        HStack {
          Button("Copiar configuração do alias") { store.copy(UsageStore.alias) }
          Button("Copiar agy-usage") { store.copy(UsageStore.command) }
        }
        integrationStatus(.antigravity)
      }
      Section {
        Button("Restaurar configurações padrão") { store.restoreDefaults() }
      }
    }
  }

  private func integrationStatus(_ id: ProviderID) -> some View {
    TimelineView(.periodic(from: .now, by: 30)) { timeline in
      LabeledContent("Status") {
        VStack(alignment: .trailing, spacing: 3) {
          Text(store.status(id, now: timeline.date).text)
          Text(store.readings[id]?.snapshot.map {
            "Última atualização · \(UsageFormatting.date($0.observedAt))"
          } ?? "Sem atualização")
          .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
  }

  private var alerts: some View {
    Group {
      Section("Alertas") {
        Toggle("Habilitar notificações", isOn: $store.settings.notifications)
        Toggle("Codex", isOn: $store.settings.codex.notifications).disabled(!store.settings.notifications)
        Toggle("Antigravity", isOn: $store.settings.antigravity.notifications).disabled(!store.settings.notifications)
        LabeledContent("Percentuais restantes") {
          HStack {
            ForEach(NotificationThreshold.allCases, id: \.self) { threshold in
              Toggle("\(threshold.rawValue)%", isOn: Binding(
                get: { store.settings.thresholds.contains(threshold) },
                set: { enabled in
                  if enabled { store.settings.thresholds.insert(threshold) }
                  else { store.settings.thresholds.remove(threshold) }
                }
              ))
            }
          }
          .toggleStyle(.checkbox).disabled(!store.settings.notifications)
        }
        Text("O Codex também avisa 24 h, 8 h, 1 h e 10 min antes de vencer o próximo reset gratuito.")
          .font(.caption).foregroundStyle(.secondary)
      }
      Section("Permissão do macOS") {
        LabeledContent("Permissão", value: permissionLabel)
        if store.permission == .denied {
          Text("Autorize o My AI Usage em Ajustes do Sistema › Notificações.")
            .font(.caption).foregroundStyle(.secondary)
        }
        Button("Enviar notificação de teste") { Task { await store.testNotification() } }
        if let message = store.testMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
      }
    }
  }

  private var permissionLabel: String {
    switch store.permission {
    case .authorized: "Autorizada"
    case .provisional: "Provisória"
    case .denied: "Negada"
    case .notDetermined: "Ainda não solicitada"
    default: "Indisponível"
    }
  }

  private var about: some View {
    Group {
      Section("My AI Usage") {
        LabeledContent("Versão", value: UsageStore.version)
        Text("Monitor local de cotas para macOS.")
      }
      Section("Fontes de dados") {
        LabeledContent("Codex", value: "Codex App Server oficial")
        LabeledContent("Antigravity", value: "Arquivo JSON gerado manualmente")
      }
      Section("Privacidade") {
        Text("Sem telemetria. As preferências, cotas normalizadas e o histórico de alertas ficam neste Mac. O Codex CLI gerencia a própria autenticação.")
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

private struct PathField: View {
  let label: String
  let prompt: String
  @Binding var value: String
  @StateObject private var fields = Fields()
  @FocusState private var editing: Bool

  var body: some View {
    HStack {
      TextField(label, text: $fields.draft, prompt: Text(prompt))
        .focused($editing)
        .onSubmit(commit)
      Button("Aplicar", action: commit).disabled(fields.draft == value)
    }
    .onAppear { fields.draft = value }
    .onChange(of: value) { _, new in fields.draft = new }
  }

  private final class Fields: ObservableObject {
    @Published var draft = ""
  }

  private func commit() {
    value = fields.draft.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.isEmpty, label == "Arquivo JSON" { value = "~/.agy-usage.json" }
    fields.draft = value
    editing = false
  }
}
