# ADR-0001: Proteção do store Core Data (file protection e abertura sem crash)

**Date**: 2026-11-14
**Status**: accepted
**Deciders**: Igor (dono), Alicerce (arquitetura), Sentinela (auditoria f5d7786)

## Context

O store guarda extratos bancários completos (`rawLine` inclusive). Na auditoria f5d7786 ele não tinha file protection e qualquer falha ao abrir chamava `fatalError`, o que, com proteção ligada, derrubaria o app num prewarm antes do primeiro desbloqueio. Regra do projeto: nunca apagar/recriar o store.

## Decision

Usamos `NSPersistentStoreFileProtectionKey = .complete` (NSFileProtectionComplete) em cada descrição antes de `loadPersistentStores` e reaplicamos `.complete` em `.sqlite/-wal/-shm` existentes a cada launch. Falha ao abrir vira `PersistenceController.loadError` + `loadStores()` para retry (no início da importação e em `protectedDataDidBecomeAvailable`); a importação lança `storeUnavailable` e a UI mostra erro sem botão de apagar dados. `saveContext` faz rollback e loga só domínio/código.

## Alternatives Considered

### `.completeUnlessOpen`
- **Pros**: um store já aberto continua gravável se o aparelho bloquear no meio de uma importação.
- **Cons**: arquivos abertos ficam acessíveis com o aparelho bloqueado.
- **Why not**: o limite de 10 MB / 50 mil lançamentos mantém a importação curta, então o risco de bloquear no meio é pequeno e, se ocorrer, o save atômico falha sem gravar nada e a reimportação é segura pelo dedupe.

### `.completeUntilFirstUserAuthentication`
- **Pros**: store acessível em background após o 1º desbloqueio.
- **Cons**: dados legíveis com o aparelho bloqueado.
- **Why not**: o app não roda nada em background; dados financeiros pedem o nível mais alto.

### Mover o store para um diretório novo já protegido
- **Why not**: exige migrar/copiar o store, o que viola a regra de nunca recriá-lo.

## Consequences

### Positive
- Store cifrado com o aparelho bloqueado.
- Nenhum caminho de crash ou de perda de dados na abertura ou no salvamento.

### Negative
- Nenhuma tarefa em background com o aparelho bloqueado acessa o store.

### Risks
- Prewarm antes do desbloqueio cai em `loadError`; mitigado pelo retry automático e pelo estado de erro na UI (Prisma).
- Se o limite de 10 MB subir, reavaliar `.completeUnlessOpen`.
