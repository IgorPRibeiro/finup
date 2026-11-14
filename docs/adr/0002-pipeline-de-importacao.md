# ADR-0002: Pipeline de importação async, limitado e com erros tipados

**Date**: 2026-11-14
**Status**: accepted
**Deciders**: Igor (dono), Alicerce (arquitetura), Prisma (UI)

## Context

A importação lia o arquivo inteiro na main thread sem limite, escrevia num contexto main-queue fora de `perform`, consultava `IN` com milhares de chaves e devolvia erros com trechos crus do extrato. A UI nova (SwiftUI) precisa de progresso, erros tipados e da conta declarada no OFX. As chaves de dedupe já gravadas não podem mudar.

## Decision

`TransactionImporter(container:)` expõe `preview(fileURL:…, progress:) async throws` e `commit(_:progress:) async throws`, ambos `@concurrent`, com background contexts via `perform`, um único save atômico e consultas em lotes de 500. Parsers devolvem `ParsedStatement` (lançamentos + `StatementAccount?` de `BANKACCTFROM`/`CCACCTFROM`) e lançam `StatementImportError` (só nº de linha/código ISO). Limites: 10 MB, 50 mil lançamentos, datas 2000…hoje+1 ano, 13 dígitos inteiros. Decodificação: UTF-8 primeiro (idêntico ao anterior), senão CP1252; NUL rejeitado. Linhas gravadas por versões antigas (Latin-1, ano 0025) casam por aliases de chave calculados na consulta, sem reescrever o que está gravado.

## Alternatives Considered

### Salvar em lotes (um save a cada 500)
- **Pros**: progresso real do save e menor pico de memória.
- **Cons**: falha no meio deixa importação parcial.
- **Why not**: preferimos atomicidade; com o limite de 50 mil o pico é aceitável.

### Migrar chaves antigas para a decodificação nova
- **Pros**: um só formato de chave.
- **Cons**: reescreve chaves gravadas.
- **Why not**: proibido sem autorização; os aliases resolvem sem tocar no store.

### Actor dedicado para o importador
- **Why not**: `NSManagedObjectContext.perform` já serializa o acesso; um actor só adicionaria hops.

## Consequences

### Positive
- Main thread livre durante leitura, parse, dedupe e gravação; a UI acompanha `ImportStage`.
- Mensagens de erro nunca vazam conteúdo do extrato.
- Pronto para Swift 6 (`@concurrent` explícito, tipos `Sendable`).

### Negative
- Progresso de `saving` só avança durante a inserção; o save final é um passo único.
- `progress` chega fora da main: a UI precisa fazer hop para o MainActor.

### Risks
- Um alias pode marcar como duplicada uma linha distinta só se data, valor, banco, conta e descrição coincidirem, o mesmo risco já aceito do dedupe por conteúdo.
