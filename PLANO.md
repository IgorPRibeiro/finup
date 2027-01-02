# Plano de retomada do Finup

## Objetivo e escopo

Centralizar informações de bancos brasileiros para organizar as finanças pessoais e acompanhar os gastos mensais, mantendo o aplicativo em Swift e sem contratar um provedor intermediário de integração bancária.

## Condição de viabilidade

O Open Finance é o sistema de compartilhamento de dados, não um fornecedor. O Finup não pode consumir diretamente suas APIs apenas com a autorização do correntista: o acesso exige participação no ecossistema regulado.

Sem intermediário, o plano depende de verificar as APIs próprias de cada banco. Onde não houver acesso oficial disponível, a alternativa será importar extratos OFX ou CSV. A sincronização automática via Open Finance permanece condicionada à existência de uma forma de acesso compatível com essas restrições.

Referência: [Banco Central — Open Finance](https://www.bcb.gov.br/meubc/faqs/s/open-finance).

## 1. Mapear os bancos e validar o acesso

- Listar bancos, cartões e tipos de conta: PF, MEI ou PJ.
- Verificar APIs oficiais, elegibilidade, custos, autenticação e dados disponíveis.
- Definir por banco se haverá integração direta ou importação de OFX/CSV.
- Só avançar com automação onde existir acesso oficial permitido.

Resultado esperado: uma lista de bancos com a forma de acesso e suas limitações documentadas.

## 2. Preparar a base financeira

- Modelar bancos, contas, cartões, transações e categorias.
- Representar valores com precisão monetária e utilizar datas reais.
- Salvar os dados localmente.
- Identificar os lançamentos para evitar duplicações em novas importações ou sincronizações.

Resultado esperado: uma base persistente capaz de consolidar dados de diferentes bancos.

## 3. Entregar a primeira versão útil

- Exibir um extrato unificado com filtros por banco e mês.
- Apresentar receitas, despesas e categorias editáveis.
- Permitir importação de extratos com revisão antes de salvar.
- Separar transferências entre contas próprias das despesas.
- Evitar contar compras no cartão e pagamento da fatura como duas despesas.

Resultado esperado: acompanhar um mês de movimentações com totais conferidos contra o extrato original.

## 4. Adicionar integrações diretas viáveis

- Começar por um banco com API oficialmente acessível ao tipo de conta utilizado.
- Proteger as credenciais e respeitar as exigências de autenticação do banco.
- Tratar falhas sem apagar o histórico já importado.
- Mostrar a última atualização e eventuais pendências de autorização.
- Adicionar os demais bancos conforme a viabilidade comprovada.

Resultado esperado: atualização automática nos bancos que permitirem integração direta, mantendo importação por arquivo para os demais.

## 5. Validar antes de ampliar

- Comparar lançamentos e totais com os extratos originais.
- Testar reimportação, duplicações, estornos, parcelas e virada do mês.
- Validar transferências próprias e pagamento de faturas.
- Conferir persistência e exclusão dos dados.

## Primeiro marco

Importar e conferir um mês de movimentações de um banco no Finup. Depois, consolidar vários bancos e automatizar os que oferecerem acesso oficial compatível.

## Pendências e riscos

- A lista de bancos e os tipos de conta ainda precisam ser informados.
- APIs, custos e cobertura ainda precisam ser verificados para cada banco.
- Se os bancos não oferecerem API direta elegível, a atualização dependerá da importação de arquivos enquanto permanecer a decisão de não utilizar intermediários.
- Este plano não representa uma integração implementada ou uma garantia de acesso ao Open Finance.

## API (finup-api) e lançamento por voz

Arquitetura: `api/` neste repositório. Node 26 LTS sem dependências (http/fetch nativos), imagem `node:26-alpine` multi-arch, Docker Compose numa VM OCI, atrás do nginx do host (HTTPS via certbot; config em `api/nginx.conf`, a API só escuta em 127.0.0.1:3000). No lançamento por voz a API só transcreve e interpreta; quem salva é o app, depois da revisão do usuário. Os dados da web ficam na API (ver Finup Web).

- `POST /v1/voice-entries` — corpo = áudio M4A (máx. 15 s, conferido no cabeçalho MP4 antes de chamar a OpenRouter), `Authorization: Bearer <API_TOKEN>`.
- Provedor: OpenRouter (chave dedicada presa ao guardrail `finup-api`: só os dois modelos, sem retenção de dados, teto de gasto). Transcrição: `openai/whisper-large-v3-turbo` (pt, `/audio/transcriptions`). Interpretação: `deepseek/deepseek-v4.1-flash` (`/chat/completions`) com saída estruturada → `{ kind: expense|income, amount, description, date }`.
- Respostas: 200 com `transcript` + `entry`; 422 `audio_too_long` ou `not_an_entry` (com transcrição); 401/413/415/400/502.
- CI/CD: `.github/workflows/api.yml` — testes + build da imagem em todo PR; no push para `master`, envia `api/` por SSH e roda `docker compose up -d --build --wait` na VM.

### Próximos passos no app (entrada por voz)

1. Botão de microfone na Home; `AVAudioRecorder` AAC mono 16 kHz com `record(forDuration: 15)`; `NSMicrophoneUsageDescription`.
2. Enviar para a API (URL e token fora do repositório: xcconfig ignorado + Keychain).
3. Revisão editável (tipo, valor, descrição, data) e salvar como `ImportedTransaction` com dedupe por UUID.
4. Mostrar a transcrição nos erros 422 para o usuário entender o que foi ouvido.

## Finup Web (Marco 3)

Versão web do Finup para uso no computador, com as telas do design "Finup — Dark" (páginas Web): Entrar, Início, Extrato, Importar, Bancos e categorias e Limite diário.

Resultado esperado: entrar no navegador, importar um extrato, organizar por banco e categoria e acompanhar o mês com os mesmos critérios de gasto do app iOS.

### Decisões

- **Dados no servidor:** a `finup-api` passa a guardar os dados da web em SQLite (`node:sqlite`, sem dependências), num volume Docker. O lançamento por voz do iOS continua igual (Bearer, sem gravar nada).
- **Backup:** o próprio processo copia o banco (`VACUUM INTO`) para `/data/backups` ao subir, antes de abrir o banco, e a cada 24 h; por dia e versão do schema, a primeira cópia e a mais recente, 14 dias guardados, só o dono lê, sem as sessões (depois de restaurar é preciso entrar de novo). Restauração por comando (`api/src/backup.js`), com a API parada: ela segura uma trava em `finup.db.lock` enquanto roda, e a restauração é recusada. Restaurar traz de volta a senha daquela data. As cópias ficam no mesmo volume: não protegem contra perda da VM.
- **Uma conta só:** app pessoal. A conta é criada por comando na VM; "Criar conta" e "Esqueci a senha" do design não entram (trocar a senha = rodar o comando de novo).
- **Sem "Conectar banco":** o design prevê conexão automática por um provedor, o que contraria a regra de não usar intermediário. Entram o cadastro manual e a importação OFX/CSV (e a fatura do cartão Itaú em PDF). O aviso "parou de atualizar" também fica fora.
- **Stack:** `web/` com Vite, React e TypeScript. Sem biblioteca de UI, gráfico, rota ou estado: o design já traz SVG e CSS próprios. Lógica pura em `web/src/lib/`, testada com `node --test`.
- **Site na Vercel, dados na VM:** a Vercel publica `web/` a cada push na `master` (nas outras branches, uma prévia) e encaminha `/v1` para a API (`web/vercel.json`). Para o navegador é a mesma origem: sem CORS e com o cookie `__Host-`. A API é pública, então a Vercel acrescenta em toda chamada a `/v1` o cabeçalho secreto `X-Origin-Secret` (variável `ORIGIN_SECRET`, só em Production, e o mesmo valor no `api/.env` da VM). O endereço da API vem da variável `API_ORIGIN` da Vercel (só em Production, sem barra no final). Em desenvolvimento, o proxy do Vite faz o mesmo. Os testes rodam no build da Vercel, então código quebrado não é publicado. As prévias não têm o segredo e não chegam aos dados.
- **Fora do marco:** sincronizar com o app iOS (virou o Marco 4).

### Contrato da API

Dinheiro em centavos inteiros com sinal (negativo = gasto). Datas são dias civis `YYYY-MM-DD`. Ids são strings `[A-Za-z0-9-]{1,64}` geradas pelo cliente. Erros: `{ "error": "<codigo>" }`, sem repetir o conteúdo enviado.

| Rota | Resposta |
|---|---|
| `POST /v1/session` `{ email, password }` | 204 + cookie; 401 `invalid_credentials`; 429 `too_many_attempts` |
| `GET /v1/session` | 200 `{ email }`; 401 `unauthorized` |
| `DELETE /v1/session` | 204 |
| `GET /v1/state` | 200 `{ banks, categories, transactions, shopping, settings }` |
| `POST /v1/changes` | 200 `{ skipped: [ids] }`; 400 `invalid_change`; 413 `too_large` |
| `POST /v1/voice-entries` | a mesma do iOS (Bearer). Na web usa a sessão e exige `Sec-Fetch-Site: same-origin`; sem ele, 403 `forbidden` |

```ts
type Bank = { id: string; name: string; type: 'Conta corrente' | 'Conta digital' | 'Poupança' | 'Cartão de crédito' | 'Dinheiro'; color: string /* #RRGGBB */; initialCents: number; main: boolean }
type Category = { id: string; name: string; icon: string; color: string; kind: 'gasto' | 'receita' | 'ambos' }
type Transaction = { id: string; date: string; name: string; categoryId: string; bankId: string; cents: number; source: 'Manual' | 'Importado'; isTransfer: boolean; transferSetByUser: boolean; dedupeKey: string | null }
type ShoppingItem = { id: string; name: string /* até 100 */; quantity: string /* até 20; '' = não informada */; done: boolean }
type Settings = { dailyLimitCents: number; monthBudgetCents: number } // 0 = não definido

type Changes = {
  put?: { banks?: Bank[]; categories?: Category[]; transactions?: Transaction[]; shopping?: ShoppingItem[] } // cria ou substitui pelo id
  delete?: { banks?: string[]; categories?: string[]; transactions?: string[]; shopping?: string[] }
  settings?: Settings
}
```

- `POST /v1/changes` é atômico: aplica tudo ou nada. Uma ação da tela é uma chamada, e **Desfazer** é a mudança inversa.
- Lançamento novo com `dedupeKey` já existente não é gravado e volta em `skipped`.
- Depois de aplicar: todo lançamento aponta para banco e categoria existentes; havendo bancos, exatamente um é `main`; a categoria `outros` sempre existe. Se não, 400 e nada muda. Excluir um banco exige mover os lançamentos dele na mesma chamada.
- Limites: 2 MB e 5.000 lançamentos por chamada, somando `put` e `delete`. Consequência: um banco com mais de 5.000 lançamentos não pode ser excluído numa chamada só.
- Outros erros: 400 `invalid_request` (login malformado), 403 `forbidden` (outro site), 415 `unsupported_media_type`, 500 `internal`. Sair sem sessão também dá 204.
- A resposta de `POST /v1/changes` não pode ganhar campos que não sejam listas de textos: o app já instalado recusaria a resposta. Campo novo em `GET /v1/state` é ignorado por ele.
- O schema tem versão (`PRAGMA user_version`) e migra ao abrir, em sequência (`MIGRATIONS` em `api/src/db.js`); a API copia o banco antes. Uma migração publicada não se edita.
- Banco de dados novo já vem com as 11 categorias do design (`alim`, `transp`, … `outros`) e nenhum banco.
- `dedupeKey` segue as regras do iOS (`DedupeKey.swift`), mas usa o id do banco no lugar do nome, para renomear não duplicar: `ext:<bankId>|<FITID>` ou `hash:<sha256 de bankId|data|centavos|descrição normalizada>`, com sufixo `#n` na enésima repetição dentro do arquivo.

### Sessão

- Rotas da web (sessão, dados e voz por cookie) só respondem com o `X-Origin-Secret` certo, comparado em tempo constante; sem ele, 403 `forbidden`. Segredo ausente ou com menos de 32 caracteres na API fecha essas rotas sem derrubar o processo. A voz do iOS (Bearer) e `/health` não dependem dele. `INSECURE_COOKIES=1` dispensa o segredo.
- Senha com `scrypt` (`node:crypto`). Token aleatório de 32 bytes no cookie, só o hash no banco, validade de 30 dias.
- Cookie `__Host-finup`: `HttpOnly; Secure; SameSite=Strict; Path=/`. Só com `INSECURE_COOKIES=1` (desenvolvimento) vira `finup`, sem `Secure`, porque o WebKit recusa `Secure` em `http://localhost`.
- `SameSite` não basta em `*.sslip.io` (subdomínios de terceiros podem contar como o mesmo site). Por isso toda escrita exige `Content-Type: application/json` e recusa `Sec-Fetch-Site` diferente de `same-origin`.
- Limite de tentativas de login em 15 minutos: 5 por visitante (`x-real-ip`, que a Vercel envia; IPv6 agrupado por /64), em memória, sem teto global, para que estranhos não bloqueiem o dono. No máximo 2 senhas conferidas ao mesmo tempo, com 20 na espera; fila cheia dá 429. Senha de 12 a 200 caracteres.

### Fases

1. **Base:** projeto web, componentes, login, menu e API com dados e sessão.
2. **Telas:** Início, Extrato, lançamento, Bancos e categorias, Limite diário, Importar.
3. **Paridade e entrega:** transferências/fatura/estorno, voz, acessibilidade, auditoria de segurança e deploy.

## Marco 4 — App e site com os mesmos dados

A conta do site passa a ser a fonte dos dados do app.

### Decisões

- **Entrar é opcional.** Sem conta, o app usa o Core Data como antes. Com conta, Início, Extrato e saldos mostram só a conta; o Core Data fica intacto, fora dessas telas, e um aviso diz quantos lançamentos estão só no iPhone.
- **Pelo endereço do site**, como o navegador: as rotas de dados exigem o `X-Origin-Secret`, que só a Vercel acrescenta e não pode ir dentro do app. O cookie de sessão fica no Keychain; a senha não é guardada.
- **Última leitura no aparelho** (`Application Support/Conta/estado.json`, proteção completa, fora do backup), para abrir sem internet, com a hora da atualização.
- **Sessão vencida** volta para Entrar sem apagar nada; ali, "Sair da conta" volta aos dados do iPhone, mesmo que o site não exista mais. **Sair** apaga o cookie e a cópia da conta, nunca o Core Data.
- **Totais** com os mesmos critérios de `web/src/lib/summary.ts`; o mês mostrado é o de hoje, como no site.
- **Com conta, grava só na conta** (importação, voz, lançamento manual, limite diário, marcação de transferência e novo banco); sem conta, só no Core Data (lançamento manual e limite diário não têm versão local: pedem para entrar). A escolha é feita ao abrir o fluxo: se a sessão vencer no meio, o erro aparece no formulário, com "Entrar", e nada vai para o iPhone.
- **Limite diário**: vai junto com o orçamento do mês lido na hora, para não mudá-lo; 0 remove o limite.
- **Ler antes de gravar**: cada gravação lê o estado atual do servidor e monta a mudança sobre ele, para não desfazer o que mudou no site.
- **Tentar de novo não duplica**: os ids nascem com o formulário (ou a revisão) e a importação descarta as chaves que a leitura já traz.
- **Importação na conta** segue o site: arquivo inteiro (sem corte por mês), mesma chave de repetido, categoria sugerida (trocar na revisão ainda não há no app).

### Etapas

1. Ler a conta ([#5](https://github.com/IgorPRibeiro/finup/issues/5)).
2. Gravar na conta ([#61](https://github.com/IgorPRibeiro/finup/issues/61)). Lançamento manual ([#20](https://github.com/IgorPRibeiro/finup/issues/20)) e limite diário ([#21](https://github.com/IgorPRibeiro/finup/issues/21)) usam o mesmo caminho. Repetir todo mês ficou para a [#74](https://github.com/IgorPRibeiro/finup/issues/74).
3. Enviar para a conta o que está no iPhone ([#62](https://github.com/IgorPRibeiro/finup/issues/62)), pela tela Conta ou pelo aviso do Início, com revisão antes. O Core Data só é lido.
   - Cada banco/conta do iPhone vai para um banco da conta, existente ou criado no envio. A sugestão é o criado por um envio anterior; senão o que tiver 3 lançamentos iguais a mais (mesma data, valor e descrição) que o de mesmo nome; senão o de mesmo nome.
   - Já está na conta se tiver, nesta ordem: o mesmo id; a mesma chave do site; ou mesma data, centavos e descrição (sem acento e maiúsculas), no mesmo banco ou quando um dos dois foi digitado ou falado.
   - Vai em blocos de 1.000; parar no meio e continuar não duplica.
   - O aviso "só neste iPhone" conta o que é mais novo (`createdAt`) que o último envio completo, guardado por conta em UserDefaults.

## Marco 5 — Novidades no app e no site

Funções novas e ajustes visuais, depois que app e site usam os mesmos dados.

- Lançamento que se repete todo mês ([#74](https://github.com/IgorPRibeiro/finup/issues/74)).
- Novo logo no app e no site ([#84](https://github.com/IgorPRibeiro/finup/issues/84)).
- Lista de compras ([#85](https://github.com/IgorPRibeiro/finup/issues/85)).
- Cor do ícone de saída na lista de lançamentos do iOS ([#88](https://github.com/IgorPRibeiro/finup/issues/88)).

### Lista de compras

- Uma lista só por conta, a mesma no app e no site: item, quantidade em texto livre ("2", "500 g") e marcado ou não.
- No iOS exige conta e não tem versão local. Cada ação lê a conta antes de gravar: marcar não desfaz um nome mudado no site, e item excluído lá não volta.
- Sem preço estimado e sem criar o gasto ao concluir: o valor certo só existe no caixa, e o gasto já entra pelo lançamento manual, pela voz ou pelo extrato. Rever se a falta aparecer no uso.

## Marco 6 — App Android

App em React Native com a mesma conta do iOS e do site ([#83](https://github.com/IgorPRibeiro/finup/issues/83)). O app iOS continua em Swift.
