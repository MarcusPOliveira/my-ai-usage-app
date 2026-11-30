# My AI Usage

## Produto

Aplicativo de barra de menus para consultar cotas pessoais. O painel de 364 pontos prioriza percentuais e renovação. As preferências ficam em uma janela nativa com quatro abas.

## Fundamentos

- Tipografia de sistema com números monoespaçados.
- Verde Codex `#3BA887` e azul Antigravity `#7397ED`.
- Laranja para atenção e vermelho para criticidade, com texto de status.
- Superfícies e contraste seguem a aparência do macOS.
- Barras arredondadas de 6 pontos. A lista rola quando há muitas cotas.

## Estados

Carregamento, atualizado, parcial, desatualizado, renovação atingida, indisponível e desabilitado. Erros preservam o último valor válido com indicação de desatualização. Um traço representa percentual desconhecido.

## Decisões verificadas

- O painel ajusta a altura ao conteúdo até o limite de rolagem. A primeira captura mostrou espaço em excesso em volta das seções.
- Os ícones são PDFs vetoriais empacotados. A primeira renderização do SVG do Gemini recortava a marca.
- O tema usa seleção segmentada nativa nas preferências e contempla as aparências clara e escura.
