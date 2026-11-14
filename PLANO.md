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
