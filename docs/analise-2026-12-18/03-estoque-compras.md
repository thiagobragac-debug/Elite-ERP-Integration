# Análise 03 — Módulos Estoque e Compras & Cotação (ERP agropecuário Tauze)

Data: 2026-12-18. Escopo: `src/pages/Inventory`, `src/pages/Purchasing`, `src/routes/EstoqueRoutes.tsx`, `src/routes/ComprasRoutes.tsx`, formulários e modais ligados a eles e as RPCs/triggers correspondentes nas migrations.

Método: somente leitura, partindo do código atual. Não li docs de revisões anteriores nem memória, e não executei nada ao vivo. As referências `arquivo:linha` apontam para a definição mais recente de cada função (migrations são cumulativas, então citei o arquivo que a define por último). Onde não tive certeza, escrevi "não verifiquei".

Abreviações de caminho: `mig/` = `C:\Saas\supabase\migrations\`, `src/` = `C:\Saas\src\`.

---

## 1. Visão do que existe

### 1.1 Estoque (rota `/estoque`, guarda `logistica`, `src/routes/EstoqueRoutes.tsx:52-59`)

| Aba / tela | Arquivo | O que faz |
|---|---|---|
| Dashboard | `src/pages/Inventory/InventoryDashboard.tsx` | KPIs (capital imobilizado, ruptura, vencimentos, giro), curva ABC, cobertura em dias, itens críticos, botão "gerar solicitação de reposição". Dados vêm de `get_inventory_dashboard_stats`, `get_abc_curve`, `get_stock_coverage`. |
| Requisições de materiais | `RequisicoesMateriais.tsx` | Campo cria requisição (`criar_requisição_estoque`, idempotente); almoxarife atende (`atender_requisicao_estoque`) ou recusa. |
| Insumos (cadastro) | `InventoryManagement.tsx` + `components/Forms/ProductForm.tsx` | Cadastro de produto: unidade, embalagens/fator, mín/ponto de pedido/máx, múltiplo de compra, carência (abate/leite), exige receita, lote, fiscal (NCM/CST/IBS-CBS), estoque inicial, parâmetros por fazenda. |
| Saldo inicial | `SaldoInicialEstoque.tsx` + `src/lib/saldoInicialEstoque.ts` | Carga em planilha (produto;depósito;quantidade;custo) para onboarding. |
| Depósitos | `WarehouseManagement.tsx` | Tipos Galpão/Silo/Tanque/Câmara Fria/Defensivos; capacidade, categorias aceitas, responsável técnico, depósito de terceiros, custo operacional. |
| Movimentações | `MovementManagement.tsx` + `MovementForm.tsx` | Entrada, saída, transferência; estorno; abas internas: consumo por centro de custo, transferências em trânsito, relatório de perdas; anexos. |
| Lotes e validades | `LotesValidades.tsx` | Lista de lotes por faixa de validade; baixa por vencimento em um clique. |
| Ficha do item / Posição / Rastreabilidade | `FichaItem.tsx`, `PosicaoEstoque.tsx`, `RastreabilidadeLote.tsx` | Kardex (`get_kardex`), posição por data (`get_posicao_estoque`), onde um lote foi aplicado (`get_rastreabilidade_lote`). |
| Inventário | `AuditManagement.tsx`, `AuditForm.tsx`, `components/Modals/AuditExecutionModal.tsx` | Cria inventário (sugere contagem cíclica ABC), contagem cega com salvar parcial, revisão de divergências, aprovação, recontagem, ajuste automático. |
| Parâmetros do estoque | `src/pages/Admin/EstoqueParametrosTab.tsx` | Saldo negativo, consumo de vencido, limite de aprovação de inventário e de perda, dias retroativos, transferência com recebimento, dias de alerta de vencimento. |

### 1.2 Compras & Cotação (rota `/compras`, `src/routes/ComprasRoutes.tsx`)

| Aba / tela | Arquivo | O que faz |
|---|---|---|
| Dashboard | `PurchasingDashboard.tsx` | Funil, KPIs, últimos pedidos, top fornecedores. |
| Solicitações | `PurchaseRequest.tsx` + `PurchaseRequestForm.tsx` | Abas Pendentes / Em cotação / Atendidas / Recusadas. Aprovar/recusar (triagem) com motivo. Cria/edita/exclui. |
| Cotações | `QuotationMap.tsx`, `QuotationForm.tsx`, `QuotationMatrixModal.tsx`, `QuotationGroupModal.tsx`, `utils/cotacao.ts`, `utils/cotacaoGrupo.ts` | Mapa comparativo por item ou grupo; critério de custo total (preço x qtd + frete); "Contratar" encerra o mapa. |
| Pedidos | `PurchaseOrder.tsx` + `PurchaseOrderForm.tsx` | Pedido a partir da cotação vencedora ou avulso; alçada no servidor (`approval_rules`, fila `approval_queue`); status ordered/partial/received/pending_approval/cancelled. |
| Nota de entrada | `EntryInvoice.tsx` + `EntryInvoiceForm.tsx` (2.465 linhas) | Importa XML NF-e, vincula fornecedor/produto/embalagem, confere contra pedido, ratea frete/despesas no custo, gera parcelas e retenções (Funrural/SENAR, ISS, IRRF etc.) e dá entrada no estoque, tudo em `rpc_registrar_nota_entrada`. |
| Fornecedores | `SupplierManagement.tsx` + `SupplierForm.tsx` | Cadastro, status ATIVO/INATIVO/BLOQUEADO com motivo, dados bancários, adiantamentos, mapa de rede. |
| Análise de preço | `PriceAnalysis.tsx` | **Não está roteada** (ver EST-16). |

### 1.3 O que está bem feito (confirmado no código)

- Custo médio ponderado por depósito, mantido por replay do razão (`mig/20270106100001_est29_estoque_de_terceiros.sql:108-195`). Saída leva o custo médio do depósito na hora do lançamento e o razão é imutável (`mig/20270103110000_pct34_est13_14_16_20_21_22_23_28_estoque.sql:125-137`).
- Estoque negativo barrado por padrão (parâmetro do tenant). FEFO e bloqueio de lote vencido no servidor (`mig/20261210160000_estoque_lote_vencido_e_inventario_sem_contagem.sql:39-...`, `mig/20270103110000_...sql:158-...`).
- Unidade de compra x consumo: embalagens com fator, conversão na entrada (`rpc_registrar_nota_entrada`: `v_qe := v_q * v_fator`, linha 403 de `mig/20270402110000_int30_compras_nota_de_compra_e_aviso_parcelas.sql`).
- Transferência entre fazendas em trânsito com perda de trânsito (`mig/20270204110000_pct03h_suporte_estoque_e_restritiva.sql:394-436`), depósito de terceiros, regras de depósito (categoria e capacidade).
- Inventário cego com aprovação e trava de autoaprovação (`mig/20270101120000_pct24_inventario_aprovacao.sql:83-266, 279-296`).
- Nota x pedido com tolerância e aceite de divergência só por aprovador, com registro de quem aceitou (`mig/20270304100000_pct25_compras_conferencia_custo_retencoes.sql:38-88`; `rpc_registrar_nota_entrada` 310-317).
- Alçada de pedido no servidor, com trava de "quem lançou não aprova" (`mig/20261221700000_pct06_alcadas_no_servidor.sql:204-360, 470-584`).
- IPI e ICMS-ST do XML entram no custo do item, salvo empresa que credita (`EntryInvoiceForm.tsx:772-785`).
- Tenant e permissão de módulo conferidos dentro das RPCs (`fn_pode_modulo`, `mig/20270324130000_pct37_plano_no_servidor.sql:7-...`).

Resumo: não encontrei P0 (perda de dados, vazamento entre tenants, bypass de permissão). Os problemas são de controle interno, regra de negócio incompleta e métricas enganosas. Os P1 abaixo são os que mais afetam dinheiro e confiança do cliente.

---

## 2. Achados

Severidade: P0 = perda de dado/segurança; P1 = dinheiro ou controle interno; P2 = regra incompleta ou prática de fazenda não atendida; P3 = polimento.

### Compras

**EST-01 (P1) Solicitação aprovada continua editável e excluível sem perder a aprovação**
- Evidência: `PurchaseRequest.tsx:306` grava `status: selectedRequest?.status || 'pending'` ao editar, então itens e valor mudam mantendo `approved`. Os botões Editar e Excluir aparecem sempre (`PurchaseRequest.tsx:1048-1065`, só condicionados à permissão). O trigger do servidor só protege `decidido_por/decidido_em` (`mig/20261221700000_pct06_alcadas_no_servidor.sql:988-1027`); nada reabre a aprovação quando o conteúdo muda.
- Impacto: quem tem `compras:write` troca quantidade ou item depois da triagem e segue para cotação já "aprovado". Solicitação recusada ou já atendida também pode ser editada ou apagada.
- Correção: trigger BEFORE UPDATE em `solicitacoes_compra`: se `OLD.status` in (`approved`,`ordered`,`rejected`) e mudarem `itens`, `valor_estimado`, `titulo` ou `departamento`, então (a) `approved` volta para `pending` limpando `decidido_*`, e (b) `ordered` e `rejected` são imutáveis. DELETE só quando `pending` ou `rejected` e sem mapa/pedido vinculado. UI: esconder Editar/Excluir conforme o status.
- Aceite: editar quantidade de uma solicitação aprovada por usuário sem `approve` devolve a solicitação para "Pendente"; excluir solicitação com cotação vinculada falha com mensagem clara.

**EST-02 (P1) Sem segregação de funções na solicitação, e solicitante é texto livre**
- Evidência: o trigger de decisão não compara decisor com criador (`pct06:988-1027`); a trava "quem lançou não aprova" existe só para a fila de pedidos (`pct06:~284-290`, mensagem "Quem lançou o documento não pode aprovar"). O campo solicitante é digitado (`PurchaseRequestForm.tsx:52,81,120`) e gravado como texto (`PurchaseRequest.tsx:311`). Alçada por valor só existe para "Pedidos de Compra" (`pct06:122-135`); a solicitação é aprovada por qualquer `approve` com qualquer valor.
- Correção: gravar `solicitante_id = auth.uid()` (default e imutável); no trigger, recusar decisão quando `decidido_por = solicitante_id` e o tenant tiver mais de um usuário com `compras:approve` (mesmo critério de `AUTOAPROVACAO` do inventário, `pct24_inventario_aprovacao.sql:295`). Opcional: reutilizar `approval_rules` com módulo "Solicitações de Compra".
- Aceite: usuário A cria e tenta aprovar a própria solicitação e recebe erro; usuário B aprova.

**EST-03 (P1) Cotação sem regras de governança**
- Evidência: mínimo de 2 propostas fixo no código (`QuotationForm.tsx:279,349`), sem configuração. `motivoNaoAprovar` só valida preço, prazo e status do fornecedor (`utils/cotacao.ts:98-111`). A validade da proposta é guardada (`cotacao.ts:76`) mas nunca conferida. Contratar um fornecedor que não é o de menor custo total não pede justificativa (`QuotationMap.tsx:495-548`). O mapa fechado é irreversível por design (`QuotationMap.tsx:536-538`, mensagem "não poderá ser reaberto"). O comparativo ignora condição de pagamento (`payment_terms` é texto, `cotacao.ts:75`), então 30 dias e à vista valem o mesmo.
- Impacto: na prática de fazenda, 3 cotações acima de certo valor, justificativa de exceção e proposta vencida são o mínimo de auditoria (e do que o contador/banco pede em crédito rural).
- Correção: parâmetros do tenant `cotacao_min_propostas` (padrão 2, sugerir 3 acima de R$ X) e `cotacao_exige_justificativa_nao_menor` (padrão ligado). Ao contratar proposta que não é a de menor custo, ou com menos propostas que o mínimo, exigir `justificativa` (>= 15 caracteres) gravada no mapa. Bloquear proposta com `validade` < hoje. Calcular custo total com valor presente pelo prazo (taxa configurável) ou ao menos exibir a condição lado a lado. Permitir reabrir mapa por `approve` se ainda não houver pedido.
- Aceite: contratar a segunda mais barata sem justificativa falha; proposta vencida aparece desabilitada.

**EST-04 (P1) Pedido avulso, preço livre, número manual e duplicidade só no navegador**
- Evidência: cotação é opcional (`PurchaseOrderForm.tsx:392-399`, `quotation_id` vazio permitido). Após aplicar a cotação vencedora, preço e quantidade seguem editáveis (`PurchaseOrderForm.tsx:139-215`), sem comparação com o preço cotado. Número do pedido é digitado (`PurchaseOrderForm.tsx:354, 502`) e a duplicidade é checada por SELECT no cliente (`PurchaseOrder.tsx:398-408`); não encontrei índice único em `pedidos_compra(tenant_id, numero_pedido)` nas migrations (busca por `numero_pedido` só achou vendas). O vínculo embalagem↔item cotado compara `descricao === unidade` por texto (`PurchaseOrderForm.tsx:188-191`), frágil.
- Correção: (a) numeração automática por tenant (`PC-000123`) em função server-side, com índice único; (b) trigger: se `quotation_id` nulo, exigir `justificativa_sem_cotacao` quando valor > limite do tenant; se há cotação, recusar `preco_unitario > preco_cotado * (1 + compras_tolerancia_preco_pct)` sem aprovador; (c) guardar `embalagem_id` no mapa de cotação em vez de comparar texto.
- Aceite: dois pedidos simultâneos nunca recebem o mesmo número; subir o preço 10% sobre a cotação sem `approve` retorna erro.

**EST-05 (P1) Pedido parcial nunca fecha e não há como cancelar ou encerrar saldo**
- Evidência: o status só vira `received` quando todas as quantidades chegam (`pct06:424-441`: `if v_rec + 0.0001 < r.qtd_base then 'partial'`). Não há ação "Cancelar pedido" nem "Encerrar saldo" na tela (`PurchaseOrder.tsx:1026-1043` só tem histórico, editar, excluir). Pedido parcial não pode ser editado nem excluído (`PurchaseOrder.tsx:333-336, 529-531`). A API só aceita cancelar de `ordered`/`pending_approval` (`pct06:~500-510`, "a API aceita apenas cancelar"), então o parcial fica aberto para sempre e entra na "Exposição de caixa" (EST-09).
- Impacto: fornecedor entregou 98% e encerrou; o pedido fica "Recebido parcial" eternamente, polui reposição e KPIs.
- Correção: RPC `rpc_pedido_encerrar_saldo(p_pedido, p_motivo)` (permissão `approve`): status `received` com `saldo_encerrado = true` e motivo; RPC `rpc_pedido_cancelar(p_pedido, p_motivo)` para `ordered`/`pending_approval`/`partial` sem nota. Botões na tela. Considerar fechar automaticamente quando recebido >= pedido menos tolerância (usar `compras_tolerancia_qtd_pct`).
- Aceite: pedido com 98% recebido pode ser encerrado com motivo e some de "abertos".

**EST-06 (P1) Não existe etapa de recebimento físico; o 3-way match é pedido x NF, sem contagem**
- Evidência: o estoque só entra por `rpc_registrar_nota_entrada` (insert em `movimentacoes_estoque`, `int30...sql:453-461`), ou seja, pela quantidade da NF digitada/importada. `fn_conferir_nota_pedido` compara apenas nota com pedido (preço, quantidade, produto fora do pedido, frete) (`pct25:38-88`). Não há registro do que o almoxarife conferiu na descarga (avaria, falta, lote/validade reais, foto, quem recebeu).
- Impacto: na fazenda quem recebe o caminhão não é quem lança a NF (financeiro/escritório). Falta ou avaria só aparece depois, no inventário, sem culpado ou crédito do fornecedor.
- Correção: tabela `recebimentos` (pedido_id, conferente_id, data, itens[{produto_id, qtd_recebida, avaria, lote, validade}], anexos) e tela "Recebimento" (mobile) para o almoxarife. A NF passa a referenciar o recebimento: o estoque entra pela quantidade recebida, e a diferença NF x recebido gera divergência com opção "pedir crédito/devolução". Manter o fluxo atual como "recebimento direto" para quem tem um usuário só.
- Aceite: pedido com 100 sc, recebimento 98 sc, NF 100 sc: estoque entra 98, divergência de 2 sc registrada e visível ao comprador.

**EST-07 (P1) Sem devolução ao fornecedor nem nota de crédito/ajuste**
- Evidência: único caminho para desfazer compra é excluir a nota inteira (`mig/20270408300000_pct40_linha_de_base_funcoes_p1.sql:2545-2670`), que estorna entradas e apaga as contas a pagar; se parte já foi consumida, o servidor recusa tudo (linha 2621-2623). Os motivos de saída não incluem "Devolução ao fornecedor" (`src/lib/estoqueDeposito.ts:194-198`; o "Devolução" listado em entrada é devolução de cliente). `rpc_excluir_nota_entrada` apaga títulos com `delete` físico (linha 2639).
- Correção: RPC `rpc_devolver_compra(nota_id, itens[{produto_id, qtd, lote}], motivo)`: saída ao custo da entrada, cria nota de devolução vinculada e abate ou cancela parcelas pendentes (ou cria crédito com o fornecedor via `adiantamentos`). Substituir `delete` de títulos por cancelamento com trilha.
- Aceite: devolver 10 de 100 sacos já parcialmente consumidos reduz saldo, ajusta a parcela em aberto e mantém a nota.

**EST-08 (P1) Financeiro da nota é opcional e silencioso**
- Evidência: parcelas só são criadas quando `data.generate_financial` (`EntryInvoice.tsx:430-456`), e o servidor só avisa (não bloqueia) quando soma das parcelas difere do líquido (`int30...sql:489-498`). Nota lançada sem títulos não gera nenhum alerta.
- Impacto: despesa entra no estoque e nunca vai a contas a pagar; descoberta só na conciliação.
- Correção: campo obrigatório "Condição de pagamento" (à vista, parcelado, "já paga/outro meio" com motivo). Lista e KPI "Notas sem título a pagar" no dashboard de Compras e no Financeiro.
- Aceite: não é possível salvar nota sem escolher uma das três condições; relatório lista as marcadas "sem título".

**EST-09 (P1) Dashboard de Compras mostra números enganosos**
- Evidência (`PurchasingDashboard.tsx`): "Saving Acumulado" soma (maior - menor) do preço unitário de cada mapa, sem quantidade, sem frete e sem saber qual proposta foi contratada (linhas 151-160); o rótulo diz "Economia Real" (linha ~172). As sparklines são séries inventadas por fator fixo (0.45, 0.55, ... 1.0; linhas 180-210). "Exposição de Caixa" soma todo pedido diferente de `received`, incluindo `cancelled` e `pending_approval` (linhas 167-169). Top fornecedores e funil contam pedidos cancelados (linhas 144-150, 243-250). "Agilidade de Fluxo" e "Acuracidade Orç." são `'---'` fixos (linhas 214-231). Todas as consultas limitam a 500 registros (linhas 92-103).
- Correção: saving real = (preço de referência - preço contratado) x quantidade, onde referência = média das propostas ou última compra, por mapa fechado; sparklines por mês de dados reais; exposição = saldo dos pedidos `ordered|partial` ainda não recebidos (valor x % pendente), excluindo cancelados; calcular em RPC SQL, não no cliente; remover cartões sem dado ou implementar (SLA = decidido_em - created_at da solicitação; acurácia = nota x pedido).
- Aceite: com 1 mapa contratado a R$ 90 contra propostas de R$ 100 e 120, quantidade 10, saving mostra R$ 100 (referência média 110) e o gráfico não tem pontos sintéticos.

**EST-10 (P1) "Rating" do fornecedor é fabricado e não há homologação**
- Evidência: `rating = min(5, 3 + gasto/100000)` (`SupplierManagement.tsx:275`); alimenta filtros, média e exportação (linhas 323-340, 751, 778, 921). O cartão diz "Homologados" (linha 830) mas não há processo de homologação (documentos, certidões, validade). A checagem de CNPJ duplicado compara o texto formatado (`.eq('cnpj_cpf', formData.cnpj)`, linha 525) embora calcule `cleanCnpj` na linha 519, então "12.345..." e "12345..." passam como diferentes.
- Correção: rating real por fornecedor: pontualidade (data_entrada x previsão do pedido), conformidade (divergências aceitas / notas), variação de preço, avaliação manual 1-5 pelo recebedor; mostrar "sem avaliação" quando não houver dado. Comparar CNPJ normalizado (somente dígitos, coluna normalizada com índice único por tenant).
- Aceite: fornecedor com 3 entregas atrasadas de 3 não aparece com nota 4,8; cadastrar o mesmo CNPJ com e sem máscara é recusado.

**EST-11 (P2) Centro de custo e campos da solicitação inconsistentes e perdidos**
- Evidência: a solicitação oferece só "Manutenção Frota, Lavoura/Plantio, Administrativo, Infraestrutura", sem pecuária (`PurchaseRequestForm.tsx:225-238`), enquanto a nota oferece outro vocabulário com "Bovinocultura (lotes/animais)" (`EntryInvoiceForm.tsx:1738-1750`). "Safra/Projeto" e "Empresa/Unidade" do formulário não entram no payload gravado (`PurchaseRequest.tsx:299-312` só grava título, departamento, prioridade, valor, descrição, status, solicitante, itens, data limite). O centro de custo não acompanha solicitação, cotação, pedido e nota.
- Correção: um único cadastro de centros de custo (com fazenda, atividade, lote/pasto/máquina) usado nos quatro documentos e propagado; gravar `projeto/safra`. A nota deve permitir apropriação rateada (ver EST-31).
- Aceite: centro de custo escolhido na solicitação chega preenchido no pedido e na nota.

**EST-12 (P2) Solicitação fica "Atendida" para sempre**
- Evidência: `trg_solicitacao_atendida` roda apenas AFTER INSERT em `pedidos_compra` (`pct25:103-126`). Se o pedido for excluído, cancelado ou rejeitado na alçada (`pct06:367-399` só altera o pedido), a solicitação continua `ordered`.
- Correção: trigger AFTER UPDATE/DELETE que recalcula o status da solicitação (volta a `approved` quando não restar pedido ativo). Cobrir também pedido `pending_approval`: hoje a solicitação já aparece atendida antes da aprovação do pedido.
- Aceite: cancelar o único pedido de uma solicitação a devolve para "Em cotação".

**EST-13 (P2) Tolerâncias de recebimento sem tela**
- Evidência: padrões 5% quantidade e 0% preço lidos de `tenants.settings.compras_tolerancia_qtd_pct/preco_pct` (`pct25:50-53`); não há nenhuma referência a essas chaves em `src/` e a tela de parâmetros do estoque não as expõe (`EstoqueParametrosTab.tsx:73-85`).
- Correção: expor na Central de Aprovações ou em Parâmetros de Compras, com explicação (ex.: ração a granel 1-2%).
- Aceite: alterar tolerância na tela altera o resultado da conferência da próxima nota.

**EST-14 (P2) Padrões de alçada permissivos**
- Evidência: sem regra ativa, pedido nasce `ordered` sem aprovação (`pct06:122-135, 494-497`); nota sem pedido só é limitada se o tenant definir limite (`int30...sql:300-306`); solicitação não tem alçada (EST-02).
- Correção: no onboarding oferecer modelos de alçada ("fazenda pequena: tudo com dono acima de R$ 5 mil; média: gerente até R$ 20 mil, dono acima") e limite padrão de nota sem pedido. Mostrar no dashboard "pedidos liberados sem alçada configurada".
- Aceite: novo tenant sai do onboarding com um modelo escolhido ou com aviso permanente de "sem controle de alçada".

### Estoque

**EST-15 (P1) Entrada manual com custo digitado, sem aprovação, contorna Compras e altera o custo médio**
- Evidência: o formulário oferece entrada com motivo "Compra sem NF", "Ajuste de Estoque", "Doação", "Devolução" (`estoqueDeposito.ts:195`), com valor unitário livre (`MovementForm.tsx:365-371`). No servidor, só entrada retroativa e perda/vencimento têm aprovação (`pct34...sql:95-109, 139-151`), e o limite de perda vem desligado por padrão (0 = sem limite, linha 146). O custo digitado entra na média do depósito (`rebuild_kardex_fn`, `est29...sql:138-148`). Perfil `logistica:write` basta.
- Impacto: inflar ou derrubar custo médio (e, por consequência, custo do lote/animal na sanidade/nutrição) sem rastro de aprovador; aquisição de insumo sem NF vira "invisível" para Contas a Pagar.
- Correção: (a) entrada manual com valor acima de R$ X (parâmetro) exige `logistica:approve` e anexo obrigatório (já existe `AnexosMovimentacaoPanel`); (b) alerta/bloqueio quando o custo digitado fugir mais de Y% do custo médio atual; (c) relatório "Entradas sem NF" por período; (d) opção "gerar conta a pagar" no próprio lançamento.
- Aceite: entrada sem NF de R$ 8.000 por operador sem `approve` fica pendente de aprovação; custo 3x a média gera aviso exigindo justificativa.

**EST-16 (P1) Ajuste e doação sem limite de aprovação**
- Evidência: `fn_movimentacao_prepara` aplica o limite apenas a `PERDA` e `VENCIMENTO` (`pct34...sql:139-151`); "Ajuste de Estoque" e "Doação" como saída passam livres (`estoqueDeposito.ts:195`). `perda_aprovacao_acima_de` padrão 0 (`EstoqueParametrosTab.tsx:46`).
- Correção: aplicar o limite a `AJUSTE` e `DOACAO`; padrão sugerido não nulo na criação do tenant; justificativa obrigatória também para ajuste.
- Aceite: saída "Ajuste" de R$ 5.000 por operador exige aprovador e justificativa de 10+ caracteres.

**EST-17 (P1) Reposição automática calcula "em aberto" de forma incompleta**
- Evidência: `fn_reposicao_item` (`mig/20270402200000_pct40_linha_de_base_funcoes_p1.sql:1195-1209`): (a) conta pedidos só com `status = 'ordered'`, ignorando `pending_approval` (já comprometido) e o saldo a receber de `partial`; (b) soma `e->>'quantidade'` sem multiplicar por `embalagem_fator`, misturando saco com kg; (c) compara com `'canceled'` enquanto o sistema grava `'cancelled'` (`pct06:379-386, 492-510`). Resultado: duplica solicitações enquanto o pedido espera aprovação e erra a falta quando o pedido está em sacos.
- Correção: `em_aberto` = soma por produto de (quantidade x fator) dos pedidos `ordered|pending_approval` + (pedido - recebido) dos `partial`, mais solicitações `pending|approved` sem pedido ativo; usar `NOT IN ('cancelled','canceled','rejected')`.
- Aceite: pedido de 40 sc de 25 kg em aprovação reduz a falta em 1.000 kg; pedido parcial 60% recebido conta só os 40% restantes.

**EST-18 (P1) Painel marca ruptura com mínimo global, divergindo da reposição (que usa mínimo por fazenda)**
- Evidência: `get_inventory_dashboard_stats` compara saldo do escopo com `p.estoque_minimo` global (`est29...sql:723-734`), ignorando `produto_parametros_fazenda`, que `fn_reposicao_item` usa (`...p1.sql:1181-1188`). Tela de itens críticos idem (`InventoryDashboard.tsx:256-275`). `dias_alerta_vencimento` também é único para todo item.
- Impacto: em tenant com 2+ fazendas, o painel acusa ruptura (ou esconde) diferente da reposição; vacina e sal mineral têm janelas de alerta diferentes.
- Correção: usar a mesma função de limites (`COALESCE(pf.estoque_minimo, p.estoque_minimo)`) no painel, e `alerta_vencimento_dias` por produto com fallback no tenant.
- Aceite: produto com mínimo 100 na fazenda A e 10 na B mostra ruptura somente onde o saldo está abaixo do mínimo daquela fazenda.

**EST-19 (P2) Reposição sem consumo médio nem prazo de entrega**
- Evidência: `prazo_reposicao_dias` é gravado (`InventoryManagement.tsx:359-362`, `pct24_estoque_colunas.sql:20`) e nunca usado em cálculo (busca em `src/` e `mig/` só acha cadastro). A reposição vai ao máximo informado (ou 2x o mínimo, `...p1.sql:1211`). `get_stock_coverage` calcula consumo diário de 30 dias (`est29...sql:858-873`) mas não alimenta o ponto de pedido.
- Correção: sugerir ponto de pedido = consumo diário x (prazo de reposição + dias de segurança) e exibir ao lado do informado; cobertura em dias no card do item. Sazonalidade (vacinação, safra) via fator por mês, opcional.
- Aceite: item com consumo 5 un/dia e prazo 10 dias sugere ponto de pedido >= 50.

**EST-20 (P2) Cadeia fria e farmácia veterinária só no rótulo**
- Evidência: depósito "Câmara Fria" tem o campo `possui_termometria` apenas como caixa de seleção (`WarehouseManagement.tsx:411-415, 1565`); não há registro de temperatura, alarme ou leitura. Não existe tipo "Farmácia veterinária/controlados"; só "Defensivos (Controlado)" com responsável técnico (`WarehouseManagement.tsx:362, 1465`).
- Impacto: vacinas e biológicos (aftosa, brucelose) dependem de cadeia fria; auditoria de programa de qualidade (certificação, protocolos de exportação) pede registro.
- Correção: leitura de temperatura manual/diária (e futura integração com sensor) por depósito com faixa permitida e alerta; tipo de depósito "Farmácia veterinária" com receita obrigatória para classes controladas; lote exposto a excursão de temperatura vira "quarentena".
- Aceite: leitura fora da faixa gera alerta e marca lotes do depósito como "em análise" até liberação.

**EST-21 (P2) Rastreabilidade de lote cobre só sanidade e depende de lote digitado**
- Evidência: `get_rastreabilidade_lote` consulta somente `sanidade` por `lote_produto` (`pct34_est17...sql:892-901`), e o `lote_produto` do manejo vem do item digitado (`register_health_event`, `item->>'lote_produto'`). Não encontrei no trecho que li vínculo desse campo com o lote efetivamente baixado pela simulação FEFO. Nutrição (ração, sal) e vendas de animais não entram.
- Correção: gravar no manejo o lote que a baixa de estoque efetivamente consumiu (devolvido por `fn_consumo_por_lote`), estender o relatório a nutrição e a produto transferido/vendido; botão "Recall": dado um lote, lista animais, lotes pecuários, depósitos e destino final.
- Aceite: recall de um lote de vacina lista todos os animais vacinados com esse lote e os saldos remanescentes por depósito.

**EST-22 (P2) Saída para pecuária em texto livre não apropria custo**
- Evidência: com centro "Bovinocultura", se o usuário digitar texto em vez de escolher animal/lote, a tela avisa "Texto livre. Custo não será rateado automaticamente." (`MovementForm.tsx:879`). Também "Retirado por" é texto livre (`MovementForm.tsx:403`) e o receituário é texto (`MovementForm.tsx:357-361`), restrito a defensivos.
- Impacto: insumo sai do estoque e o custo não chega ao lote/animal, distorcendo custo por @ produzida.
- Correção: no centro Bovinocultura, exigir lote/animal ou escolher explicitamente "Despesa geral da fazenda (não apropriar)" com justificativa; "Retirado por" como lista de usuários/colaboradores; receita veterinária (número, veterinário, validade) para fármacos com `exige_receita`.
- Aceite: não é possível salvar saída de bovinocultura sem destino estruturado.

**EST-23 (P2) Saldo inicial não serve para insumo com lote e permite 1 lançamento por produto, não por depósito**
- Evidência: itens que controlam lote são recusados (`saldoInicialEstoque.ts:171-173`); o conjunto `comSaldo` é por `produto_id`, então segundo depósito do mesmo produto também é recusado (`SaldoInicialEstoque.tsx:63-70` e `saldoInicialEstoque.ts:174-176`).
- Impacto: onboarding do cliente SaaS trava justamente nos medicamentos e vacinas (que controlam lote) e em quem tem o mesmo insumo em dois galpões.
- Correção: colunas lote e validade opcionais por linha na planilha (obrigatórias quando o item controla lote); chave de unicidade produto+depósito.
- Aceite: importar vacina com lote e validade em dois depósitos cria duas entradas "Estoque inicial".

**EST-24 (P2) Requisição atendida parcialmente perde o saldo pendente**
- Evidência: `atender_requisicao_estoque` só aceita status `ABERTA` (`pct03h...sql:43-45`) e grava `PARCIAL` ou `ATENDIDA`; não há segunda rodada para o restante. Quando falta saldo não há ação "gerar solicitação de compra" a partir da requisição.
- Correção: status `PARCIAL` continua atendível; botão "Faltou? Gerar solicitação de compra" chamando `gerar_solicitacao_reposicao` por item.
- Aceite: requisição de 10, atendida 6, permite atender 4 depois ou abrir solicitação dos 4.

**EST-25 (P2) Escala: replay completo do razão a cada lançamento e a cada painel**
- Evidência: `rebuild_kardex_fn` percorre todo o histórico do produto+depósito (`est29...sql:130-170`) e é chamada por trigger AFTER INSERT (`mig/20260611000007_create_kardex_engine.sql:144-147`). `fn_simula_lotes` também faz replay completo, por produto/depósito (`...lote_vencido...sql:65-82`), e é chamada em cada saída com lote e por `get_lotes_estoque`, que o dashboard invoca (`est29...sql:736-741`).
- Impacto: custo cresce com o histórico; fazendas com anos de lançamentos e SaaS multi-tenant sentirão lentidão e travas (há advisory lock por produto+depósito, `pct34...sql:122`).
- Correção: tabela `saldos_lote` (produto, depósito, lote, validade, quantidade) mantida por trigger incremental; recálculo de custo médio incremental (só reprocessa a partir da data do lançamento retroativo); manter replay como rotina de auditoria noturna.
- Aceite: lançar saída em produto com 50 mil movimentos leva menos de 100 ms; dashboard abre em menos de 1 s com 1 milhão de movimentos no tenant.

**EST-26 (P2) Transferências: recebedor pode ser o remetente e não há alerta de atraso**
- Evidência: `receber_transferencia_estoque` exige só `logistica:write` (`pct03h...sql:405-407`), sem checar remetente diferente; sem prazo nem alerta para transferência `EM_TRANSITO` antiga.
- Correção: aviso/trava configurável de remetente != recebedor; alerta quando em trânsito > N dias.
- Aceite: transferência em trânsito há 5 dias aparece em alerta no dashboard.

**EST-27 (P3) Inventário: sem dupla contagem automática**
- Evidência: contagem cega existe (tela oculta o saldo e há folha impressa, `AuditExecutionModal.tsx:716, 757-790`), com recontagem solicitada pelo aprovador (`AuditManagement.tsx:195-212`). Não há segunda contagem automática por divergência acima de limite nem agendamento recorrente (a curva ABC só sugere, `AuditForm.tsx:76`).
- Correção: parâmetro "divergência acima de X% exige segunda contagem por outro usuário"; criar inventários rotativos agendados (A mensal, B trimestral, C semestral).
- Aceite: divergência de 8% abre automaticamente recontagem atribuída a outro usuário.

**EST-28 (P3) Exportações e agregações no cliente**
- Evidência: exportação de movimentações limitada em 5.000 linhas sem aviso (`MovementManagement.tsx:496`); "Consumo por centro de custo" pagina e soma no navegador (`ConsumoPorCentroCusto.tsx:81-120`).
- Correção: exportação por RPC/streaming com aviso quando truncar; agregações em SQL.
- Aceite: exportar 20 mil linhas gera arquivo completo ou mensagem explícita de limite.

**EST-29 (P2) Fornecedor/nota: custo de serviços e despesas não é rateado a lote, animal ou máquina**
- Evidência: a nota guarda só `centro_custo` em texto com 5 opções (`EntryInvoiceForm.tsx:1738-1750`; `rpc_registrar_nota_entrada` grava `centro_custo` como texto, `int30...sql:370`). Itens não estocáveis (serviço, frete de gado, honorário) não geram saída nem apropriação; o valor só vai para a categoria financeira da parcela.
- Correção: apropriação estruturada na nota (lote pecuário, pasto, máquina, talhão) com rateio por item e por percentual, aproveitando as colunas já existentes em movimentações.
- Aceite: NF de serviço veterinário apropriada a 3 lotes por cabeça aparece no custo desses lotes.

**EST-30 (P3) Nota de entrada: pequenos problemas de robustez**
- Evidência: embalagem nova é inserida antes do RPC; se a nota falhar, a embalagem fica (`EntryInvoiceForm.tsx:931-948`). Usa `window.confirm` nativo (linhas 726 e 923), fora do padrão `useConfirm`. Ícone corrompido `'âš ï¸'` (linha 737). Edição da nota só altera série, emissão, chave, observações e modelo (`EntryInvoice.tsx:407-414`), sem trilha; alterar série/modelo muda a chave de unicidade usada na duplicidade (`rpc_registrar_nota_entrada` 252-260).
- Correção: criar a embalagem dentro do RPC (parâmetro por item), usar `useConfirm`, corrigir encoding, registrar auditoria da edição.
- Aceite: falha na nota não deixa embalagem órfã; nenhum diálogo nativo do navegador.

**EST-31 (P3) `custo_padrao` do produto é sobrescrito pela última compra**
- Evidência: `rpc_registrar_nota_entrada` atualiza `custo_ultima_compra` e `custo_padrao` com o mesmo valor (`int30...sql:463-467`) e o excluir repõe (`p1.sql:2648-2661`). O formulário chama de "custo padrão" o valor usado para estimar solicitação e estoque inicial (`ProductForm.tsx:503`).
- Correção: manter `custo_padrao` como valor definido pelo usuário (orçamento) e usar `custo_ultima_compra` só como referência; ou renomear.
- Aceite: compra a R$ 12 não altera o custo padrão R$ 10 definido no cadastro.

**EST-32 (P2) Análise de preço é código morto e quebrada**
- Evidência: `PriceAnalysis.tsx` não é importado em nenhuma rota (busca em `src/` não encontra referência, e `ComprasRoutes.tsx` não a registra). Lê `mov.valor_unitario` e `produtos.categoria` (`PriceAnalysis.tsx:80-110`); não achei coluna `valor_unitario` em `movimentacoes_estoque` nas migrations (o razão usa `custo_unitario`).
- Correção: remover ou reconstruir sobre `notas_entrada_itens.custo_unitario_estoque`: histórico de preço por produto e fornecedor, alerta no pedido quando o preço supera a última compra em mais de X%.
- Aceite: ao digitar preço 15% acima da última compra, o pedido mostra o alerta com a referência.

**EST-33 (P3) Permissões: nomes divergentes entre rota e tela**
- Evidência: rotas de compras guardam por `compras_pedidos` e `compras_fornecedores` (`ComprasRoutes.tsx:70-110`), mas as telas decidem por `can('compras', ...)` (`PurchaseRequest.tsx:91-93`, `PurchaseOrder.tsx`, `SupplierManagement.tsx:104-108`). `fn_pode_modulo` deriva o módulo-pai por prefixo (`pct37...sql:19`), então pode funcionar, mas não verifiquei se um perfil com só `compras_pedidos` enxerga os botões esperados.
- Correção: teste de matriz perfil x ação por tela; usar a mesma chave na rota e na tela.
- Aceite: perfil "Comprador" só com `compras_pedidos:write` consegue criar pedido e não vê fornecedores.

---

## 3. Integrações (mapa observado)

| Origem | Destino | Como acontece hoje | Lacuna |
|---|---|---|---|
| Estoque (item abaixo do ponto) | Solicitação de compra | `generate_auto_purchase_request` / `gerar_solicitacao_reposicao` (`pct24_reposicao_e_listagem.sql:58-134`), com "em aberto" | EST-17, EST-19 |
| Solicitação aprovada | Cotação | Trigger exige solicitação aprovada ao criar mapa (`pct06:1029-1057`) | EST-01 (edição pós-aprovação) |
| Cotação vencedora | Pedido | `aplicarCotacao` preenche fornecedor, itens, frete, prazo (`PurchaseOrderForm.tsx:139-215`) | EST-04 (preço livre depois) |
| Pedido | Alçada / Central de Aprovações | Triggers e `approval_queue` (`pct06:470-584`) | EST-14; solicitação sem alçada |
| Pedido | Nota de entrada | `pedido_id` na NF, conferência e status (`pct25:38-88`; `pct06:402-451`) | EST-05, EST-06 |
| Nota | Estoque | `rpc_registrar_nota_entrada` insere ENTRADA com custo rateado (`int30...sql:453-461`) | Sem recebimento físico (EST-06) |
| Nota | Contas a pagar | `fn_nota_entrada_gerar_titulo` (`pct16...sql:58-110`), retenções, Funrural | Opcional/silencioso (EST-08); exclusão apaga títulos (EST-07) |
| Estoque | Custo do lote/animal | Sanidade e nutrição baixam estoque e gravam custo por animal (`register_health_event`, `sanidade_animais.valor_unitario_aplicado`; `apply_nutrition_feed`); saída manual com animal/lote (`registrar_movimentacao_estoque`, `pct38...sql:390-413`) | Texto livre não apropria (EST-22); NF de serviço não ratea (EST-29) |
| Estoque | Frota | Peças da OS e abastecimento baixam estoque (migrations `frota_pecas_da_os...`, `pct36d_abastecimento_baixa_na_fazenda_do_tanque`) | Não aprofundei (fora do recorte) |
| Inventário | Financeiro/DRE | Ajustes entram como saída/entrada de inventário, perdas aparecem no relatório de perdas e no DRE (migrations `pct16_dre_perdas...`) | Dependem de aprovador configurado |
| Sanidade | Estoque (validade) | "Frasco vencido não pode ser aplicado" com a validade informada (`register_health_event`) | Lote digitado pode diferir do lote baixado (EST-21) |

Ponto de atenção: o cadastro de produto aceita `carencia_abate_dias/carencia_leite_dias` e a sanidade as usa, mas saídas manuais no estoque de fármaco para animais não geram evento sanitário nem carência. O usuário que baixa vacina pelo estoque em vez de pelo manejo perde a carência e a rastreabilidade (relacionado a EST-21/EST-22; não validei ao vivo).

---

## 4. Usabilidade

1. **XML da NF-e escondido**: a importação é "duplo clique no campo da chave" (`EntryInvoiceForm.tsx:667, 830-832, 1456-1459, 1499-1505`). Precisa de botão visível "Importar XML" e arrastar-soltar; e leitura em lote de vários XMLs.
2. **Formulários gigantes em painel lateral** (NF com 2.465 linhas, produto com 1.756): cadastro de produto mistura fiscal (CST, cClassTrib, IBS/CBS) com operação. Separar "Cadastro rápido" (nome, unidade, categoria, mínimo) de "Dados fiscais e avançados".
3. **Validação só ao salvar e por toast**: erros somem em poucos segundos; destacar o campo e rolar até ele. Mensagens de servidor passam por `traduzErroEstoque`, boa prática; replicar em Compras (hoje `err.message` cru em vários pontos, ex.: `PurchaseRequest.tsx:363, 395`).
4. **Jargão de painel de BI** ("Intelligence Hub", "Saving", "Exposição de caixa", "Risco Concentração") em telas operacionais; para o produtor, preferir "Economia na compra", "Pedidos a receber", "Dependência de poucos fornecedores".
5. **Mobile/campo**: requisição, recebimento e contagem de inventário precisam funcionar no celular com leitor de código de barras (já existe `LeitorCodigoBarras.tsx`, usado no inventário e no formulário de movimento); falta modo offline com fila (a fazenda raramente tem sinal no depósito).
6. **Numeração e identificação**: pedido com número digitado, solicitação sem número visível. Numerar tudo automaticamente (SC-, CT-, PC-, NE-) e mostrar nos dossiês.
7. **Consistência**: três vocabulários de centro de custo, dois estilos de confirmação (modal do sistema e `window.confirm`), ícones com encoding quebrado.
8. **Filtros**: toda lista tem modal de filtro próprio (`PurchasingFilterModal`, `PurchaseRequestFilterModal`...); unificar com filtros salvos por usuário.
9. **Alertas que fazem falta**: pedido atrasado já tem KPI (`PurchaseOrder.tsx:300-312`); faltam alertas ativos (notificação/WhatsApp) para vencimento próximo, ruptura, transferência parada e nota sem título.

---

## 5. Ideias de produto (SaaS)

1. **Recebimento no celular** (EST-06): fila "Caminhões do dia" por pedido, conferência por código de barras, foto da avaria, assinatura do motorista; gera divergência e pedido de crédito ao fornecedor.
2. **Pedido por WhatsApp/e-mail ao fornecedor**: PDF do pedido com número, condições e previsão; hoje só há exportação da lista (`PurchaseOrder.tsx:546-560`) e não existe impressão do pedido individual.
3. **Cotação por link**: fornecedor recebe um link, informa preço/prazo/condição e a proposta cai no mapa (substitui digitação).
4. **Preço de referência e alertas**: histórico de preço por insumo e fornecedor (reconstruir EST-32) e alerta de compra acima do histórico; "melhor momento de compra" cruzando com o módulo Mercado (cotação de insumos/commodities).
5. **Plano de compras por safra/estação**: previsão de consumo por categoria (vacinas por calendário sanitário, sal e ração por lotação do rebanho, adubo por área) gerando solicitações programadas. Os dados já existem nos módulos de bovinocultura e pasto.
6. **Contratos e preço combinado com fornecedor** (ração em contrato, sal, combustível): preço travado por período, pedido automático dentro do contrato.
7. **Score de fornecedor real** (EST-10) e ranking que alimenta o comparativo da cotação (peso de prazo e qualidade).
8. **Kit de insumos por protocolo**: o protocolo sanitário ou de dieta reserva insumos (reserva de estoque), indicando quando faltará antes de a data de manejo chegar.
9. **Painel de custos do almoxarifado para o dono**: compras sem NF, ajustes e perdas por usuário e por mês, com limites configuráveis (EST-15/16), pensado como "controle interno pronto" para vender o plano.
10. **Integração fiscal**: manifestação do destinatário e consulta automática de NF-e emitidas contra o CNPJ da fazenda (já há leitura de XML e campo de certificado previsto em `EntryInvoiceForm.tsx:828-832`); reduz digitação e garante que toda nota recebida tenha destino.
11. **Onboarding de estoque**: planilha modelo com lote/validade, importação de catálogo padrão (vacinas, vermífugos, sais, rações) com NCM e carência preenchidos, para o cliente novo começar em minutos.

---

## 6. Ordem sugerida de correção (para o plano de implementação)

1. Controle interno barato e de alto valor: EST-01, EST-02, EST-15, EST-16 (triggers + UI).
2. Números que o dono lê: EST-09, EST-10, EST-17, EST-18.
3. Regra de compra completa: EST-04, EST-05, EST-12, EST-03, EST-13.
4. Fluxo de recebimento e devolução: EST-06, EST-07, EST-08.
5. Onboarding e campo: EST-23, EST-24, EST-22, EST-29.
6. Escala e polimento: EST-25, EST-19, EST-20, EST-21, EST-26 a EST-33.
