# Finup

App iOS pessoal (Swift, SwiftUI hospedado no UIKit, Core Data) para centralizar extratos de bancos brasileiros. Plano completo em `PLANO.md`.

## Regras do projeto

- Alvo de deploy: sempre o iOS mais recente (hoje 27.0). UI nova em SwiftUI com Liquid Glass; sem `#available` para versões antigas.
- Sem intermediário de integração bancária. Open Finance direto não é viável sem participação regulada; usar importação OFX/CSV até existir API oficial elegível por banco.
- Nunca apagar/recriar o store do Core Data nem mudar chaves de dedupe sem autorização.
- Testes no simulador com dados sintéticos e bundle id separado (não misturar com dados reais).
- Tasks no GitHub (`IgorPRibeiro/finup`): toda task nova identificada vira issue na hora, sem pedir confirmação (`gh issue create --milestone "<marco>" --label <tipo>,<área>`). Uma issue por task, título curto; corpo com **Problema**, **Abordagem** (bullets), **Pronto quando** (checklist `- [ ]`), **Pendência**/**Depende de #N** quando houver e **Arquivos**. Milestone = marco do `PLANO.md`. Labels: `bug`, `feature`, `chore` + `ios`, `api`, `web`. PR fecha a issue com `Closes #N`.

## Estrutura (primeiro marco)

- `finup/Services/Import/` — parsers CSV/OFX/PDF (fatura Itaú), `TransactionImporter`, dedupe. A regra do PDF é a mesma de `web/src/lib/import/itau.ts`: as descrições têm de sair iguais (entram na `dedupeKey`), e os dois testam o mesmo `web/test/fatura-itau.pdf` (sintético, gerado por `web/test/make-fatura.ts`).
- `finup/Persistence/PersistenceController.swift` — stack Core Data (modelo compartilhado).
- `finup/Controllers/StatementImportCoordinator.swift` — fluxo: banco + conta/cartão → seletor de arquivo → revisão → salvar.
- `finup/SceneDelegate.swift` — janela com `RootView` (SwiftUI) e o coordinator de importação.
- `finup/Views/RootView.swift` — tema "Finup — Dark", barra flutuante Início/Extrato e menu + em Liquid Glass.
- `finup/Views/FinanceStore.swift` — dados das telas: a conta quando há uma, senão o Core Data (só grava a marcação manual de transferência, no mesmo lugar de onde lê); recarrega em `StatementImported` e `Account.changed`.
- `finup/Services/Account/` — conta do Finup Web (leitura e gravação por `Account.commit`; com conta, nada é gravado no Core Data; envio do que está no iPhone em `LocalUpload` (puro) e `LocalUploadModel`, que guarda a marca do aviso em UserDefaults): API pelo endereço do site, cookie no Keychain (`KeychainItem`, também usado pela voz), última leitura em `AccountCache`; decisões no `PLANO.md` (Marco 4).
- `finup/Views/LoginView.swift`, `AccountView.swift`, `AccountComponents.swift` — Entrar, Conta, estado da atualização, erro de gravação, saldos e ícones de categoria.
- `finup/Views/LocalUploadView.swift` — revisão, progresso e resultado do envio para a conta.
- `finup/Views/NewBankView.swift` — novo banco da conta e o seletor de banco usado na importação e na voz.
- `finup/Views/HomeView.swift`, `LedgerView.swift`, `ImportHubView.swift` — Início, Extrato, Importar (dados reais).
- `finup/Services/BankList.swift` + `finup/Views/MyBanksView.swift` — lista "Meus bancos" (UserDefaults `myBanks`) usada nos seletores de banco; "Editar bancos…" abre a tela.
- `finup/Views/ManualEntryView.swift` (`ManualEntryForm`), `DailyLimitView.swift` — receita/gasto manual e limite diário: gravam só na conta (`saveManualEntry`, também da voz, e `saveDailyLimit`); sem conta, "Entrar para salvar" (`AccountSaveButton`).
- `finup/Views/ShoppingListView.swift` — lista de compras, só com conta; aberta pelo cartão do Início. Na web, `web/src/views/Shopping.tsx`.
- `finup/Views/VoiceEntryView.swift` + `finup/Services/Voice/` — gravação (≤ 15 s), envio à finup-api, revisão editável e gravação no Core Data ou na conta (com banco e categoria); URL/token no Keychain (tela "Configurar API").
- `finup/Services/SpendingSummary.swift` — agregação pura (UTC, semanas pt_BR começando no domingo); estorno abate o gasto.
- `finup/Services/TransferMatcher.swift` — regras de transferência própria, pagamento de fatura e estorno (no cartão, todo crédito que não é pagamento). Recalculadas a cada importação, exceto o que foi marcado à mão (`transferSetByUser`).
- `api/` — finup-api (Node 26, sem deps): transcrição por voz via OpenRouter e dados do Finup Web em SQLite (`src/db.js`, `src/auth.js`; conta criada com `src/create-user.js`); `npm test` em `api/`. Deploy: `.github/workflows/api.yml` → VM OCI (Docker Compose atrás do nginx do host, `api/nginx.conf`). Segredos só no `api/.env` da VM.
- `web/` — Finup Web (Vite + React + TypeScript); decisões e contrato da API em `PLANO.md` (Marco 3). Deploy: integração da Vercel com o GitHub (`web/vercel.json`), `master` = produção; `.github/workflows/web.yml` só testa.
- `finupTests/` — XCTests (parsers, dedupe, importer, SQLite reaberto, limite mensal).

## Verificação

```bash
xcodebuild test -project finup.xcodeproj -scheme finup \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
```

## Simulador (QA)

Scheme compartilhado `finup QA` (configuração QA: bundle `com.igorpr.finup.qa`, DEBUG, já passa `-seedDemoData`). O seed (`finup/Persistence/DemoData.swift`) só roda em bundle `.qa` e importa 6 meses sintéticos pelo importador CSV real.

## Limitações conhecidas

- "Inverter sinais" (fatura com compra positiva) troca só o valor salvo; a `dedupeKey` sai sempre do valor original do arquivo.
- Transferências entre contas próprias (par de mesmo valor, sinais opostos, contas diferentes, ≤ 2 dias; pareamento guloso) e pagamento de fatura ficam fora de receita/despesa; marcação manual no menu de contexto do Extrato. Boleto com "pagamento fatura" na descrição (ex.: conta de luz) é tratado como fatura até ser desmarcado à mão.
- Sem FITID/ID, lançamentos idênticos no mesmo arquivo são contados por ocorrência (chave com sufixo `#n`); reimportar um arquivo editado com menos repetições não remove nada.
- Mês do extrato é inferido pelas datas (sem conta, só ele é importado; a fatura em PDF entra inteira, porque cobre dois meses).
- PDF: só a fatura do cartão Itaú, lida no aparelho/navegador. Compra parcelada entra no mês da fatura (data da compra + n-1 meses); "próximas faturas" fica de fora; compra internacional e repasse de IOF ainda não foram conferidos com um exemplo real. Total impresso diferente do lido vira aviso na revisão, não erro.
- OFX rejeita moeda diferente de BRL. Datas são dias civis guardados à meia-noite UTC e exibidas em UTC (corretas); "hoje" e lançamentos manuais/por voz usam o dia civil local (`FinanceStore.today`).
