# My AI Usage

Aplicativo nativo para macOS que mostra o consumo das assinaturas ChatGPT Plus no Codex e Google AI Pro no Antigravity. Na barra de menus, os indicadores aparecem na ordem Antigravity, Codex. Clique em qualquer indicador para ver as cotas, os prazos de renovação e a última leitura. O painel se fecha ao clicar fora dele. O app fica na barra de menus, sem janela ao iniciar e sem ícone no Dock.

## Requisitos

- macOS 14 ou superior em Apple Silicon ou Intel.
- Swift 6 e Xcode 16 ou superior para o projeto Xcode. O script também gera o bundle com Swift Package Manager quando o Xcode completo estiver indisponível.
- Codex CLI instalado e autenticado com a conta ChatGPT.
- Para o Antigravity, um arquivo JSON exportado manualmente pelo usuário.

## Compilar, instalar e executar

    ./scripts/test.sh
    ./scripts/build.sh
    ./scripts/install.sh
    open "$HOME/Applications/My AI Usage.app"

O Release fica em `build/My AI Usage.app`. O instalador verifica a assinatura, encerra uma instância anterior do mesmo app e atualiza a cópia em `~/Applications`. Abra **My AI Usage** no Finder. Para recompilar e abrir o bundle de desenvolvimento, execute `./scripts/run.sh`.

Com Xcode completo, compile diretamente.

    xcodebuild -project MyAIUsage.xcodeproj -scheme MyAIUsage \
      -configuration Release -derivedDataPath build/DerivedData build
    codesign --verify --strict --verbose=2 "build/DerivedData/Build/Products/Release/My AI Usage.app"

O bundle usa `com.myaiusage.mac`, `LSUIElement`, Hardened Runtime e assinatura ad hoc. O app acessa o executável e o JSON local fora do App Sandbox. A instalação dispensa conta paga, equipe de desenvolvimento, provisioning, notarização e permissões administrativas.

### Desinstalar

    ./scripts/uninstall.sh

As preferências e o cache sobrevivem à desinstalação. Para removê-los, execute `defaults delete com.myaiusage.mac` e remova, pelo Finder, a pasta `~/Library/Application Support/MyAIUsage`. Se tiver habilitado a inicialização automática, desative-a no app antes de desinstalar ou remova a entrada em **Ajustes do Sistema › Geral › Itens de Início de Sessão**.

## Codex

O app inicia o `codex app-server` instalado no Mac e usa o protocolo JSON-RPC oficial por stdin/stdout. Ele envia `initialize` e `initialized`, consulta `account/rateLimits/read` e processa `account/rateLimits/updated`. A duração vem de `windowDurationMins`, e categorias adicionais são lidas de `rateLimitsByLimitId`. O percentual restante é calculado a partir de `usedPercent`. A integração usa a sessão gerenciada pelo CLI. As chamadas de conta são de leitura, para cotas e diagnóstico de autenticação. [Documentação do App Server](https://developers.openai.com/codex/app-server/) · [Repositório oficial](https://github.com/openai/codex)

A atualização ocorre na abertura, a cada cinco minutos por padrão, após o repouso e pelo botão circular do painel. Configure o intervalo em **Configurações › Provedores**. O app reúne requisições simultâneas e reconecta após perda do transporte.

**Resets gratuitos** mostra o saldo promocional e a data e hora locais do próximo vencimento. O saldo vem de `rateLimitResetCredits` e os vencimentos vêm dos créditos disponíveis em `credits`. Quando o Codex só envia a quantidade ou limita a lista, o painel indica a disponibilidade dos detalhes. Depois de usar um reset no Codex, clique em atualizar para refletir o novo saldo imediatamente ou aguarde a próxima consulta automática. [Como funcionam os resets no Codex](https://help.openai.com/en/articles/20001498-how-resets-work-in-codex)

Se o app pedir autenticação, execute no Terminal e depois atualize o painel.

    codex login

Se o binário não for localizado, rode `command -v codex` e informe o caminho absoluto em **Provedores › Codex › Executável**. A descoberta inclui Homebrew, `~/.local/bin`, npm, pnpm, NVM, Volta, asdf, mise e fnm. Para wrappers que usam Node, mantenha o interpretador disponível no diretório do Codex ou em um dos caminhos de descoberta.

Para conferir o contrato da versão instalada do App Server, gere o schema em um diretório temporário.

    codex app-server generate-json-schema --out "$(mktemp -d)"

## Antigravity

Os planos pessoais do Google não suportam aplicativos de terceiros que executem o Antigravity CLI para consultar cotas, inclusive em atualizações por botão. O app só lê um arquivo produzido manualmente no Terminal. O botão do painel relê o arquivo local. [Orientação do Google](https://discuss.ai.google.dev/t/policy-clarification-using-agy-p-usage-output-format-json-for-a-personal-local-dashboard-google-ai-pro/203369) · [FAQ do Antigravity](https://antigravity.google/docs/faq/) · [Remoção da consulta automatizada no Orca](https://github.com/stablyai/orca/pull/50137)

Adicione manualmente a seguinte linha ao seu `~/.zshrc`. O painel e as preferências oferecem botões para copiá-la.

    alias agy-usage='agy -p /usage --output-format json > ~/.agy-usage.json'

Abra uma nova aba do Terminal ou carregue novamente a configuração do zsh. Execute o alias sempre que quiser uma leitura nova.

    source ~/.zshrc
    agy-usage

Se alterar o destino, ajuste o caminho em **Configurações › Provedores › Antigravity**. O app monitora o arquivo e seu diretório, inclusive antes da criação e após substituições. A leitura espera brevemente por gravações em andamento. Em caso de arquivo incompleto ou inválido, o painel preserva a leitura anterior e indica a falha.

### Atualização atômica manual

Execute este bloco **manualmente no Terminal**. O temporário fica no mesmo diretório e só substitui o destino se o comando terminar com sucesso e a saída for um envelope JSON de uso com grupos.

    usage_temp="$(mktemp "$HOME/.agy-usage.XXXXXXXX")" && {
      if agy -p /usage --output-format json > "$usage_temp" &&
         /usr/bin/plutil -extract status raw -o - "$usage_temp" | /usr/bin/grep -qx SUCCESS &&
         /usr/bin/plutil -extract command.name raw -o - "$usage_temp" | /usr/bin/grep -qx usage &&
         /usr/bin/plutil -type command.data.groups -expect array "$usage_temp" >/dev/null; then
        mv -f -- "$usage_temp" "$HOME/.agy-usage.json" || rm -f -- "$usage_temp"
      else
        rm -f -- "$usage_temp"
      fi
    }

O parser usa os grupos, IDs, frações e prazos presentes em `command.data.groups[].buckets[]`. A estrutura de referência vem do parser histórico do Orca, que registrava verificação com o CLI 1.2.11. Campos adicionais são ignorados, e janelas desconhecidas preservam os nomes recebidos. O horário usa um timestamp plausível do envelope, quando disponível, e a data de modificação nos demais casos. Após 30 minutos por padrão, o painel marca a leitura como desatualizada. Quando alcança um prazo de renovação, o percentual segue como foi gravado e o painel pede uma nova exportação manual. [Parser e testes históricos](https://github.com/stablyai/orca/pull/50137/files)

## Notificações

Abra **Configurações › Notificações** e ative os alertas. Autorize o envio no aviso do macOS. É possível selecionar os provedores e os patamares de 25%, 10%, 5% e 0% restante. Use **Enviar notificação de teste** para testar a entrega. O app guarda os cruzamentos já avisados e escolhe o patamar mais crítico quando a mesma cota cruza vários de uma vez. Uma renovação confirmada pelos dados reabilita os alertas. Snapshots antigos e janelas com renovação vencida ficam fora da avaliação.

Com as notificações do Codex habilitadas, o macOS agenda lembretes locais para 24 h, 8 h, 1 h e 10 min antes do próximo vencimento informado. O app agenda os horários que ainda estão por vir e substitui os lembretes pendentes quando uma consulta confirma outro vencimento. Se você usar um reset com o app fechado, os lembretes já agendados continuam usando o último saldo confirmado até a próxima leitura.

Se o aviso tiver sido negado, abra **Ajustes do Sistema › Notificações › My AI Usage**, habilite as notificações e selecione **Banners** ou **Alertas**. Verifique o modo Foco se o sistema aceitar o envio sem exibir um banner. Uma recompilação ad hoc pode mudar a identidade reconhecida pelo macOS. Se isso ocorrer, abra a versão de `~/Applications` e verifique ou autorize novamente a permissão. As notificações são locais, via UserNotifications. [Permissões de notificações da Apple](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications)

## Inicialização automática

Em **Configurações › Geral**, ative **Iniciar com o macOS**. O registro usa `SMAppService.mainApp` e é administrado pelo sistema. Se precisar de aprovação ou o registro ad hoc falhar, abra **Ajustes do Sistema › Geral › Itens de Início de Sessão** e adicione manualmente `~/Applications/My AI Usage.app` à lista de apps que abrem no início da sessão. [Service Management da Apple](https://developer.apple.com/documentation/servicemanagement/smappservice)

## Arquitetura e privacidade

| Diretório | Responsabilidade |
| --- | --- |
| `MyAIUsage/App` | Ciclo de vida, coordenação em MainActor, alertas e login |
| `MyAIUsage/Core` | UsageProvider, modelos normalizados, formatação, cache e histórico |
| `MyAIUsage/Providers` | Integrações do Codex e do Antigravity |
| `MyAIUsage/Features` | Indicadores AppKit, painel SwiftUI e configurações |
| `MyAIUsage/Resources` | Info.plist e marcas vetoriais |
| `Tests` | Swift Testing, fixtures sintéticas e subprocesso simulado do Codex |

Cada ator de provedor obtém e normaliza sua fonte. A interface consome snapshots compartilhados. O coordenador recebe fábricas de provedores injetáveis. O app registra eventos operacionais em OSLog. Preferências e deduplicação ficam em UserDefaults. O cache grava cotas normalizadas, nomes de categorias, tipo de plano e timestamps. Tokens, respostas brutas, cookies e dados de identificação da conta ficam fora do cache e dos logs. A integração com a rede é feita pelo Codex CLI via App Server oficial.

Para adicionar outro provedor, implemente `UsageProvider` com um `ProviderID` próprio e traduza os dados para `UsageSnapshot` e `UsageLimit` com IDs de cota estáveis. Registre a fábrica, a política de atualização, as preferências e a apresentação no app. Cubra o parser com fixtures. As linhas de cotas, o cache e o motor de alertas são reutilizáveis.

As marcas OpenAI e Gemini identificam os provedores. Os vetores locais foram preparados a partir dos recursos monocromáticos do Lobe Icons. [OpenAI](https://openai.com/brand/) · [Lobe Icons](https://github.com/lobehub/lobe-icons) · [Licença dos vetores](MyAIUsage/Resources/Lobe-Icons-LICENSE.txt)

## Solução de problemas

| Sintoma | O que verificar |
| --- | --- |
| Nenhum percentual aparece | Abra o painel e leia o status de cada provedor. Um traço indica que a cota selecionada está indisponível. |
| Codex App Server falhou ou atingiu o tempo limite | Confira `codex --version`, autenticação e conectividade. Se houver um wrapper, confira o Node no PATH. Tente atualizar pelo painel. |
| O percentual é antigo depois de uma falha | O painel combina o último snapshot válido e o status da falha. Confira a data da leitura. |
| O Antigravity permanece com o mesmo valor | Confira se executou o alias manualmente, se o caminho corresponde ao redirecionamento e se o arquivo contém um envelope `usage` completo. |
| O item sumiu da barra de menus | O macOS pode ocultar itens quando falta espaço. Procure o item com outro app ativo ou reduza os indicadores em **Geral**. |
| O instalador pede para encerrar o app | Use **Configurações › Geral › Encerrar aplicativo** e rode o instalador novamente. |

## Testes e validação

Execute `./scripts/test.sh` para rodar a suíte Swift Testing. Ela cobre os parsers, formatação, cache, preferências, cruzamentos de alerta, timeouts, reconexão e monitoramento de mudanças no arquivo local.

Para conferir as duas integrações, instale e abra o app. Após autenticar o Codex, acione a atualização no painel e confira o horário da leitura. Execute `agy-usage` manualmente no Terminal e verifique se o painel detecta a mudança do arquivo e atualiza as cotas do Antigravity.

### Validações que dependem da sessão do usuário

1. **Banner de teste.** Abra **Configurações › Notificações › Enviar notificação de teste**. Autorize o app quando o macOS solicitar e confirme o banner ou a entrega na Central de Notificações.
2. **Retorno do repouso.** Coloque o Mac em repouso e reative-o. Abra o painel e confira se a data da leitura do Codex avançou após a consulta.
3. **Início de sessão.** Ative a opção em **Geral**, aprove a entrada nos Ajustes do Sistema se necessário e verifique a presença dos indicadores no próximo login.
