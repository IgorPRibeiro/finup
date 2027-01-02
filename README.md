# Finup

Finup is a personal finance app for Brazilian bank statements (OFX/CSV, and Itaú credit card bills in PDF), with an iOS app (SwiftUI, Core Data), a web app (React) and a small Node API. It does not use any bank aggregator. The rest of this document is in Portuguese.

O Finup reúne extratos de bancos brasileiros para acompanhar os gastos do mês. Os arquivos OFX e CSV (ou a fatura do cartão Itaú em PDF) são exportados no banco e importados por você.

## Telas

Os dados das imagens são inventados.

<p>
  <img src="docs/telas/ios-inicio.png" width="300" alt="Início no iOS: saldo do mês, receitas, gastos, gasto de hoje e gráfico dos últimos 7 dias">
  <img src="docs/telas/ios-extrato.png" width="300" alt="Extrato no iOS: mês, filtro por banco, saldo, entradas e saídas">
</p>

<p>
  <img src="docs/telas/web-inicio.png" width="100%" alt="Início na web: saldo do mês, gráfico de gastos, limite diário e gastos por categoria">
</p>

<p>
  <img src="docs/telas/web-extrato.png" width="100%" alt="Extrato na web: filtros por mês, banco e categoria e a lista de lançamentos">
</p>

## O que faz hoje

App iOS:

- Importa OFX, CSV e a fatura do cartão Itaú em PDF, com revisão antes de salvar, e não duplica lançamentos já importados.
- Entra (opcional) com a conta da web e mostra os lançamentos, saldos, categorias e limite diário dela, com a última leitura disponível sem internet. Com a conta, o que é importado, falado, digitado ou marcado como transferência é gravado nela (e não no aparelho), e dá para adicionar bancos.
- Envia para a conta o que já estava no iPhone, com revisão antes (banco de destino, novos e repetidos, totais por mês), sem apagar nada do aparelho.
- Mostra o resumo do mês, os gastos por período e o extrato com filtro por mês e banco.
- Deixa transferências entre contas próprias e pagamento de fatura fora de receita e despesa, e abate estornos.
- Lança por voz: grava até 15 segundos, envia à API, abre a revisão e salva no aparelho ou, com a conta, nela (com banco e categoria).
- Salva na conta o lançamento manual (com banco e categoria) e o limite diário; sem conta, essas duas telas pedem para entrar. Categorias só aparecem com a conta.
- Lista de compras na conta, a mesma do site.

Web:

- Entrar com e-mail e senha (uma conta só).
- Início, Extrato, lançamento manual, por texto e por voz.
- Importação de OFX, CSV e da fatura do cartão Itaú em PDF, com revisão.
- Bancos, categorias, limite diário e orçamento do mês.
- Lista de compras.

## Arquitetura

- `finup/`: app iOS. SwiftUI hospedado no UIKit, dados em Core Data no aparelho ou na conta da web. Testes em `finupTests/`.
- `web/`: Vite, React e TypeScript. Chama a API na mesma origem (`/v1`).
- `api/`: Node 26 sem dependências. Guarda os dados da conta em SQLite e interpreta os lançamentos por voz pela [OpenRouter](https://openrouter.ai).

Sem conta, o que é importado ou lançado no iPhone fica só no iPhone. Com conta, vai para a conta; o que já estava no iPhone só vai quando você envia.

Antes do primeiro envio, faça uma cópia do banco da API (o SQLite no volume do servidor): o que é enviado passa a fazer parte dos dados da conta.

## Como rodar

### API

Precisa de Node 26 ou mais recente.

```bash
cd api
cp .env.example .env
```

No `.env`, preencha `API_TOKEN` (`openssl rand -hex 32`) e `OPENROUTER_API_KEY`, e descomente `INSECURE_COOKIES=1`, usado só em desenvolvimento. Para testar sem voz, qualquer valor serve nas duas chaves. Depois:

```bash
node --env-file=.env src/server.js
```

Em outro terminal, crie a conta (a senha tem de 12 a 200 caracteres):

```bash
cd api
read -rs SENHA   # digite a senha e tecle Enter; ela não aparece
printf '%s' "$SENHA" | node src/create-user.js voce@exemplo.com
unset SENHA
```

### Web

Com a API no ar:

```bash
cd web
npm ci
npm run dev
```

Abra o endereço que o Vite mostrar (normalmente `http://localhost:5173`). Se a API estiver em outra porta (`PORT` no `.env`), use `API_URL=http://localhost:PORTA npm run dev`.

### App iOS

Precisa do Xcode 27 e do iOS 27. Abra `finup.xcodeproj` e rode o scheme `finup QA` no simulador: ele usa um bundle id separado e carrega dados sintéticos. Para instalar num aparelho, troque o time de assinatura e o bundle id pelos seus.

Para usar a conta da web, toque no ícone de conta no Início e informe o endereço do seu site (o da web, não o da API), o e-mail e a senha. Para já vir preenchido, defina `FINUP_SITE_URL` no `Config/Secrets.local.xcconfig`.

Para a voz, informe a URL e o `API_TOKEN` da sua API na tela "Configurar API". Em build de desenvolvimento também dá para copiar `Config/Secrets.local.xcconfig.example` para `Config/Secrets.local.xcconfig`; `http://localhost` só é aceito nesses builds.

### Testes

```bash
(cd api && npm test)
(cd web && npm ci && npm test && npm run build)
xcodebuild test -project finup.xcodeproj -scheme finup \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
```

## Publicar a sua própria instância

1. **API:** num servidor com Docker, copie `api/`, crie o `.env` a partir do `.env.example` (sem `INSECURE_COOKIES`) e rode `docker compose up -d --build`. A API escuta só em `127.0.0.1:3000`; coloque um proxy com HTTPS na frente (`api/nginx.conf` é um modelo, troque o `server_name` pelo seu domínio). A conta é criada como descrito no topo de `api/src/create-user.js`.
2. **Web:** crie um projeto na Vercel com `web/` como diretório raiz e defina, no ambiente Production:
   - `API_ORIGIN`: o endereço da sua API, com `https` e sem barra final.
   - `ORIGIN_SECRET`: o mesmo valor de `ORIGIN_SECRET` no `api/.env` (`openssl rand -hex 32`, no mínimo 32 caracteres).

O workflow `.github/workflows/api.yml` publica a API por SSH a cada push na `master`. Num fork, configure os segredos que ele lê ou remova o job `deploy`.

## Onde ficam os dados e privacidade

- **iOS:** sem conta, os lançamentos importados e por voz ficam no aparelho, em Core Data, com proteção de arquivo completa e fora do backup do iCloud. Com a conta, o que você importa, fala ou marca é enviado à sua API (do arquivo do extrato vão só os lançamentos confirmados; o que já estava no aparelho só vai quando você pede o envio); o app guarda também uma cópia da última leitura (mesma proteção) e o cookie da sessão no Keychain, nunca a senha; sair apaga os dois. Na voz, o áudio vai para a sua API, que o envia à OpenRouter para transcrever e interpretar, pedindo provedores que não coletem os dados. A API não grava o áudio nem a transcrição.
- **Web:** o arquivo do extrato é lido no navegador; os lançamentos confirmados vão para a API e ficam em SQLite no seu servidor, com cópias diárias no mesmo volume. Os dados não têm criptografia de ponta a ponta: quem administra o servidor consegue lê-los.
- Não há intermediário de integração bancária: o Finup não pede a senha do seu banco.

## Limitações conhecidas

- O iOS não troca a categoria na revisão da importação nem na do envio.
- Não há conexão automática com bancos; só importação de arquivo ([plano](PLANO.md), [#19](https://github.com/IgorPRibeiro/finup/issues/19)).
- A detecção de transferência e fatura usa regras e pode errar; dá para corrigir à mão.
- OFX só em BRL.
- PDF: só a fatura do cartão Itaú, sem senha ([#82](https://github.com/IgorPRibeiro/finup/issues/82)). A soma lida é comparada com o total impresso, e a revisão avisa quando não bate.

A lista completa está em [CLAUDE.md](CLAUDE.md#limitações-conhecidas).

## Mais

- [Como contribuir](CONTRIBUTING.md)
- [Segurança](SECURITY.md)
- [Plano do produto](PLANO.md)
- [Decisões de arquitetura](docs/adr/README.md)
- [Licença MIT](LICENSE)
