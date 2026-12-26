# Como contribuir

## Fluxo

1. Crie a sua branch `feature/<assunto>` a partir de `develop`.
2. Abra o PR para `develop`. A `master` é a versão publicada.
3. Se o PR resolve uma issue, escreva `Closes #N`.

## Testes

Rode os testes das partes que você alterou.

```bash
# API
(cd api && npm test)

# Web (o build inclui a checagem de tipos)
(cd web && npm ci && npm test && npm run build)

# iOS
xcodebuild test -project finup.xcodeproj -scheme finup \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
```

## Commits

Commits convencionais em português, um assunto por commit. Exemplo:

```
fix(web): gravação vazia avisa que o microfone não gravou (#41)
```

## Regras que não se quebram

- Nunca apagar ou recriar o store do Core Data.
- Nunca mudar as chaves de dedupe.
- Só dados sintéticos em código, testes, capturas de tela, issues e PRs. Nada de extrato real.
- Sem intermediário de integração bancária.
