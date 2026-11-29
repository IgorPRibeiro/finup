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

Arquitetura: `api/` neste repositório. Node 26 LTS sem dependências (http/fetch nativos), imagem `node:26-alpine` multi-arch, Docker Compose numa VM OCI, atrás do nginx do host (HTTPS via certbot; config em `api/nginx.conf`, a API só escuta em 127.0.0.1:3000). Stateless: a API só transcreve e interpreta; quem salva é o app, depois da revisão do usuário.

- `POST /v1/voice-entries` — corpo = áudio M4A (máx. 15 s, conferido no cabeçalho MP4 antes de chamar a OpenRouter), `Authorization: Bearer <API_TOKEN>`.
- Provedor: OpenRouter (chave dedicada presa ao guardrail `finup-api`: só os dois modelos, sem retenção de dados, teto de gasto). Transcrição: `openai/whisper-large-v3` (pt, `/audio/transcriptions`). Interpretação: `openai/gpt-6-luna` (`/chat/completions`) com saída estruturada → `{ kind: expense|income, amount, description, date }`.
- Respostas: 200 com `transcript` + `entry`; 422 `audio_too_long` ou `not_an_entry` (com transcrição); 401/413/415/400/502.
- CI/CD: `.github/workflows/api.yml` — testes + build da imagem em todo PR; no push para `master`, envia `api/` por SSH e roda `docker compose up -d --build --wait` na VM.

### Próximos passos no app (entrada por voz)

1. Botão de microfone na Home; `AVAudioRecorder` AAC mono 16 kHz com `record(forDuration: 15)`; `NSMicrophoneUsageDescription`.
2. Enviar para a API (URL e token fora do repositório: xcconfig ignorado + Keychain).
3. Revisão editável (tipo, valor, descrição, data) e salvar como `ImportedTransaction` com dedupe por UUID.
4. Mostrar a transcrição nos erros 422 para o usuário entender o que foi ouvido.
