# Auditoria 03 — Financeiro, Estoque e Compras (Tauze ERP)

Data: 23/12/2026. Somente leitura de código (C:\Saas\src) e do retrato atual do banco (funções/gatilhos).
Nada foi executado. "Confirmado no código" = lido nas funções/telas; "hipótese" = testar ao vivo.

## P0

### EST-01 — P0 — Estornar a perna de uma transferência EM TRÂNSITO duplica o estoque

- Evidência: `enviar_transferencia_estoque` grava a SAIDA com `observacao='transfer_id:<doc>'`; `estornar_movimentacao` aceita essa linha (devolve à origem) e não olha `transferencias_estoque.status`; `fn_movimentacao_documento_origem` não reconhece "Transferência ..."; `src/lib/estoqueDeposito.ts:93-137` (`podeEstornarPelaTela` devolve true para `transfer_id:`). Confirmado no código.
- Hoje: enviar 100 sc da fazenda A para B; em Movimentações (aba Transferências) clicar Estornar: os 100 voltam para A, o documento segue EM_TRANSITO e pode ser "Recebido" em B (ou "Cancelado", que devolve outra vez) → 200 sc no sistema, custo e DRE errados.
- Deveria: documento em trânsito só se desfaz por "Cancelar transferência"; estoque não nasce do nada (inventário físico nunca vai fechar).
- Correção: em `estornar_movimentacao`, se `v_alvo.observacao LIKE 'transfer_id:%'` e existir `transferencias_estoque.id = substr(observacao,13)::uuid` com status <> 'RECEBIDA', `RAISE EXCEPTION 'TRANSFERENCIA_EM_TRANSITO: cancele em Estoque > Transferências em trânsito.'`. Se status 'RECEBIDA', ao estornar marcar o documento como 'ESTORNADA' e tratar a perda de trânsito (`fn_transferencia_lanca_perda`). Em `documentoDeOrigem` devolver `{modulo:'Transferências'}` quando od contém "[Em trânsito".
- Como verificar: enviar entre fazendas, tentar estornar a saída: deve recusar; saldo A+B+trânsito constante.

### FIN-01 — P0 — Baixa parcial ignora a alçada de aprovação (o dinheiro sai sem aprovar)

- Evidência: `fn_conta_pagar_exige_aprovacao` só levanta quando `NEW.status='PAGO'`; `financeiro_baixar_parcial` não consulta `approval_queue` e, sendo parcial, o título fica PENDENTE (`fn_titulo_recalcula_baixas`). Não há gatilho em `titulos_baixas`/`movimentos_bancarios` para isso. Confirmado no código.
- Hoje: título de R$ 80.000 aguardando aprovação (ou REJEITADO): "valor pago agora" = 79.999,99 debita o banco normalmente; só o último centavo trava.
- Deveria: nenhuma saída de caixa (total, parcial, compensação de adiantamento) de título pendente/rejeitado. Segregação de função é o motivo de existir a alçada.
- Correção: criar `fn_titulo_exigir_aprovado(p_id)` (mesma consulta do gatilho, incluindo grupo de parcelas) e chamá-la em `financeiro_baixar_parcial` (quando p_tipo='PAGAR'), em `compensar_adiantamento` (PAGAR), `financeiro_conciliar_linha*` e `financeiro_liquidar_financiamento` antes de inserir o movimento.
- Como verificar: criar regra de alçada, lançar título acima, tentar baixa parcial: deve recusar.

### FIN-02 — P0 — LCDPR lê só as primeiras 1.000 linhas; "Sincronizar" pode apagar lançamentos válidos

- Evidência: `src/pages/Finance/LCDPR/LCDPRPage.tsx:126-134` (livro que vira o arquivo, sem paginação), `:480-530` e `:552-559` (contas pagas/recebidas, `lcdpr_lancamentos` existentes, `titulos_baixas`, sem `.range`), `:865-871` (exporta essa lista); existe `utils/supabasePaging.ts fetchAllRows` e não é usado. Órfão = existe no livro e não está no desejado (`utils/lcdprSincronizacao.ts:106`), apagado por `lcdpr_sincronizar`. Código confirmado; o teto depende do "Max rows" do projeto (padrão 1000) — testar.
- Hoje: fazenda com mais de 1.000 baixas/lançamentos no ano gera LCDPR incompleto sem aviso; com o conjunto "desejado" truncado, lançamentos corretos são classificados como sem baixa e excluídos.
- Deveria: livro fiscal completo (entrega à Receita; omissão de receita gera multa).
- Correção: trocar todas essas consultas por `fetchAllRows` com `order` estável (data, id); no sincronizar, abortar se qualquer fonte vier com exatamente o tamanho de página sem ter paginado. Fazer o mesmo em `LivroCaixaPanel.tsx:47` (RPC `financeiro_livro_caixa` RETURNS TABLE também é truncada) e `ContabilidadeExport.tsx:42-47`.
- Como verificar: massa de 1.200 baixas; contar linhas do arquivo e rodar Conferir (0 órfãos).

## P1

### FIN-03 — P1 — Alçada de contas a pagar contornável por parcelamento, edição, exclusão e troca de favorecido

- Evidência: `fn_nota_entrada_gerar_titulo` grava a parcela 1 com `parcela_total = v_num = 1` (só corrige depois); `fn_conta_pagar_enfileira_aprovacao` calcula `valor*parcela_total` no INSERT e retorna sem avaliar para `parcela_num > 1` (inclusive em UPDATE), e só dispara em INSERT/`valor_total`; `fn_conta_pagar_limpa_aprovacao` apaga o item ao excluir a parcela 1. Confirmado no código.
- Hoje: (a) nota de R$ 100 mil em 10x é comparada como R$ 10 mil; (b) editar a parcela 2 de 1 mil para 1 milhão não pede aprovação; (c) excluir a parcela 1 libera as demais; (d) após aprovado, trocar fornecedor ou linha digitável não volta para a fila.
- Deveria: a aprovação cobre o compromisso total e o favorecido.
- Correção: calcular o valor como `SUM(valor_original)` do `grupo_parcelas` (gatilho AFTER por statement, ou a RPC da nota chamar o enfileiramento ao final); em UPDATE de qualquer parcela reavaliar o grupo; ao excluir a parcela portadora, mover `reference_id` para outra parcela; reabrir o item (`status='pending'`) quando mudar `fornecedor_id`/`linha_digitavel`.
- Como verificar: os quatro roteiros acima devem gerar/manter pendência.

### FIN-04 — P1 — Liquidação antecipada e cancelamento de crédito rural travam

- Evidência: `financeiro_liquidar_financiamento` insere o título e baixa na mesma transação: com regra de alçada, o gatilho enfileira e `fn_conta_pagar_exige_aprovacao` aborta (nunca há como aprovar). Ela e `financeiro_cancelar_financiamento` mudam parcelas para CANCELADO sem `app.fin_baixa`; `check_periodo_aberto_fn` exige aberto o mês da `data_emissao` = data da contratação. Confirmado.
- Hoje: com o mês da contratação fechado (normal em custeio/investimento plurianual) não dá para liquidar nem cancelar; com alçada ativa, liquidar é impossível.
- Deveria: liquidar/cancelar é fato de hoje, não altera o mês passado.
- Correção: em `check_periodo_aberto_fn`, para `financiamento_id IS NOT NULL` e transição para CANCELADO feita por essas RPCs (flag própria `app.fin_contrato`), exigir aberto só o mês corrente; na liquidação, exigir `fn_pode_modulo('financeiro','approve')` e não enfileirar (ou criar pendência e concluir a baixa depois).
- Como verificar: fechar o mês da contratação e liquidar; repetir com alçada de R$ 1.

### CMP-01 — P1 — Mês fechado pela data de EMISSÃO impede lançar nota que chega atrasada e devolver compra

- Evidência: `fn_nota_entrada_gerar_titulo` usa `coalesce(data_emissao, data_entrada)` como emissão do título; `check_periodo_aberto_fn` valida essa data no INSERT e em mudança de valor/cancelamento; `fn_compras_abater` (devolução/crédito) altera `valor_total`/status. Já `notas_entrada` é validada por `data_entrada`. Confirmado.
- Hoje: NF emitida 30/11, recebida 03/12, novembro fechado: a nota inteira é recusada. Devolução em dezembro de compra de novembro também falha.
- Deveria: entrada e devolução são competência da data em que ocorrem.
- Correção: se o mês da emissão estiver fechado, gravar o título com `data_emissao = data_entrada` (e avisar); em `fn_compras_abater` não reeditar a competência antiga: flag própria no gatilho ou lançar o abatimento como crédito datado de hoje.
- Como verificar: fechar novembro, lançar NF emitida em novembro com entrada hoje; devolver item de nota antiga.

### CMP-02 — P1 — Devolução ao fornecedor entra no DRE como consumo de insumo

- Evidência: `rpc_devolver_compra` gera SAIDA `origem='DEVOLUCAO_COMPRA'`, motivo DEVOLUCAO; `financeiro_dre` (CTE `mov`) classifica toda SAIDA que não é VENDA/INVENTARIO/descarte como `INSUMO`. Confirmado.
- Hoje: devolver R$ 20 mil de ração aumenta o custo de produção em R$ 20 mil (a compra já não era despesa).
- Deveria: devolução é neutra no resultado; infla custo por cabeça/@.
- Correção: em `financeiro_dre`, excluir `m.origem='DEVOLUCAO_COMPRA'` da CTE `mov`; conferir também custo por lote, curva ABC e cobertura (`get_abc_curve`, `get_stock_coverage`) para não contar como demanda.
- Como verificar: devolver item e comparar DRE antes/depois.

### CMP-03 — P1 — Devolução não mexe nos títulos de retenção (Funrural/SENAR, ISS, IRRF)

- Evidência: `fn_compras_abater` filtra `tipo_retencao IS NULL`; `rpc_devolver_compra` não recalcula retenções. Confirmado.
- Hoje: devolução total de compra de produtor PF deixa as guias de Funrural em aberto; o comprador recolhe sobre mercadoria devolvida e o crédito calculado (valor bruto) não fecha com as parcelas líquidas.
- Correção: ratear `v_valor/valor_nota` sobre os títulos com `tipo_retencao` PENDENTES sem baixa (reduzir/cancelar) e abater do fornecedor só a parte líquida; se a guia já foi paga, avisar para compensar com a contabilidade.
- Como verificar: nota PF com Funrural, devolver 100%: nenhum título pendente.

### FIN-05 — P1 — Exportação para a contabilidade sai errada

- Evidência: `src/pages/Admin/ContabilidadeExport.tsx:42-47` e `src/utils/contabilidade.ts`. Confirmado.
- Hoje: não filtra CANCELADO (nota excluída, financiamento liquidado etc. saem como despesa); competência usa `valor_total`, que em título com baixa parcial é o SALDO; caixa só vê título quitado, com o total acumulado na data da última baixa (parciais somem/mudam de mês); corta em 1.000 linhas; sem categoria, parceiro/CPF-CNPJ, fazenda ou centro de custo.
- Correção: `.neq('status','CANCELADO')`; competência = `valor_original ?? valor_total`; caixa a partir de `titulos_baixas` (não estornadas, por `data`, com juros/desconto) ou da RPC `financeiro_livro_caixa`; paginar; incluir colunas categoria, parceiro, documento fiscal, fazenda.
- Como verificar: comparar com DRE caixa e competência do mesmo mês.

### FIN-06 — P1 — Títulos de origem sem proteção: excluir/editar no Financeiro deixa o módulo de origem incoerente

- Evidência: `fn_titulo_origem` só reconhece financiamento, nota de entrada, compra de animais, Frota (pagar) e romaneio, nota de saída, frete (receber). Ficam de fora: comissão e frete de venda (`contas_pagar.nota_saida_id/romaneio_id`, `fn_gerar_comissao_pagar`, `registrar_nota_saida`), serviço sanitário (`sanidade.conta_pagar_id`), venda de imobilizado (`frota_baixar_maquina`), indenização (`rpc_registrar_indenizacao`). Confirmado.
- Hoje: podem ser excluídos, cancelados ou ter valor/parceiro trocados; a origem segue dizendo que há título.
- Correção: acrescentar esses vínculos em `fn_titulo_origem` (PAGAR: `nota_saida_id`/`romaneio_id`, `EXISTS sanidade`; RECEBER: `maquinas`/indenização — gravar coluna de origem no título se não houver vínculo).
- Como verificar: tentar excluir cada um em Contas a Pagar/Receber.

### FIN-07 — P1 — Estorno feito fora da conciliação trava a linha do extrato ou estorna a baixa errada

- Evidência: `financeiro_estornar_baixa` não toca `extrato_linhas`; `financeiro_desfazer_linha` chama o estorno sem `p_baixa` (pega a ÚLTIMA baixa em dinheiro do título) e com data de hoje. Confirmado.
- Hoje: estornar pelo Contas a Pagar deixa a linha CONCILIADA; "Desfazer" depois falha ("não tem baixa") para sempre, ou, se o título foi pago de novo por outra conta, estorna essa outra baixa.
- Correção: em `financeiro_estornar_baixa`, voltar para PENDENTE a `extrato_linhas` cujo `movimento_id = m.id` (e tratar `extrato_linha_titulos`); em `desfazer_linha` passar o `p_baixa` ligado ao `movimento_id` e `p_data_estorno = data original` se o mês estiver aberto.
- Como verificar: conciliar, estornar pelo título, reconciliar a mesma linha.

## P2 (uma linha cada)

- FIN-08 (confirmado) Conciliação não tem baixa parcial: valor menor que o título só pode virar "desconto" e quita o título (`financeiro_conciliar_linha`).
- FIN-09 (confirmado) Recorrência que cai em mês fechado faz `EXIT` sem avançar `gerado_ate`: nenhuma ocorrência posterior é gerada e só há `RAISE WARNING` (`fn_recorrencias_gerar`).
- FIN-10 (confirmado) Compensação de adiantamento aceita data em mês fechado (sem movimento bancário e sob `app.fin_baixa`); lançamento manual do LCDPR também não respeita período.
- FIN-11 (confirmado) Visão do hub financeiro soma pendentes sem paginar (`FinanceIntelligenceHub.tsx:75-90`, teto de 1.000).
- FIN-12 (confirmado) Fluxo de caixa mostra estorno como entrada e saída brutas (`financeiro_fluxo_caixa` não anula o par).
- FIN-13 (confirmado) Prorrogação com juros soma ao principal (`financeiro_prorrogar_titulo`): o DRE não mostra como despesa financeira.
- FIN-14 (hipótese) Contas bancárias gravam `unidade_id` e não `fazenda_id` (`BankAccounts.tsx:300-315`): restrição por fazenda e período por fazenda não se aplicam; testar usuário restrito.
- FIN-15 (hipótese) Configuração fiscal é uma por empresa (`tenant_config_fiscal`): grupo com produtores PF/CPFs distintos não separa LCDPR/Funrural por declarante.
- EST-02 (confirmado) Unidade do item só é bloqueada na tela (`ProductForm.tsx:1535`); o banco aceita trocar kg por sc com saldo (`trg_produtos_protege_saldo_e_exclusao` não cobre `unidade`).
- EST-03 (confirmado) Estornar saída de requisição atendida devolve o estoque e a requisição segue ATENDIDA (`documentoDeOrigem` não reconhece "requisição").
- EST-04 (confirmado) Movimentação com destinos mistos grava as diretas e depois envia a transferência: falha na segunda deixa metade gravada (`lib/movimentacaoEstoque.ts:120-175`).
- EST-05 (confirmado) Recebimento físico não dá entrada; o insumo só fica disponível quando a nota é lançada, e o trato/sanidade do dia trava por saldo. Oferecer entrada provisória ou alerta.
- EST-06 (confirmado) Entrada manual de compra (sem NF) + título manual conta em dobro no DRE (despesa e consumo); oferecer "gerar conta a pagar ligada à entrada".
- EST-07 (hipótese) Telas com RPC `RETURNS TABLE` (lotes/validades, posição, kardex) podem truncar em 1.000 linhas; testar item com muito histórico.
- CMP-04 (confirmado) Pedido recebido pode ser excluído pela API (só a tela impede, `PurchaseOrder.tsx:495`); `trg_pedido_exclusao_protegida` olha nota de saída. Notas ficam sem pedido.
- CMP-05 (confirmado) Conferência mostra a quantidade do pedido, não o saldo a receber em pedido parcial (`rpc_pedidos_a_receber`).
- CMP-06 (hipótese) Nada no banco impede dois pedidos da mesma cotação/solicitação; testar duplo clique/duas abas em "Gerar pedido".
- CMP-07 (confirmado) RPC legada `processar_entrada_nfe` segue exposta, grava estoque e contas a pagar sem vínculo, duplicidade ou alçada de nota; a tela não usa. Remover ou revogar EXECUTE.
- CMP-08 (confirmado) Encerrar/cancelar pedido usa `window.prompt` (`PurchaseOrder.tsx:515`), ruim no celular e fora do padrão.

## P3

- EST-08 Transferência em trânsito some do saldo da empresa; mostrar "em trânsito" na posição.
- FIN-16 Cancelar título não remove a pendência da Central (`financeiro_cancelar_titulo`); fica aprovação fantasma.

## Integrações verificadas

- Nota de entrada → estoque/custo médio (frete, despesas, desconto, IPI/ST do XML rateados): OK.
- Nota → contas a pagar + retenções, ligados por `nota_entrada_id`: OK; alçada em parcelas: FALHA (FIN-03); mês da emissão: FALHA (CMP-01).
- Excluir nota → estorna estoque, cancela títulos, bloqueia se pago/baixa parcial/compensação/devolução: OK.
- Devolução → estoque e abatimento/crédito: OK; DRE e retenções: FALHA (CMP-02/03).
- Pedido → recebimento → nota → status do pedido: OK.
- Baixa/estorno → extrato e saldo da conta, mesma transação: OK; alçada na parcial: FALHA (FIN-01).
- Transferência bancária e estorno: OK. Transferência de estoque: FALHA no estorno em trânsito (EST-01).
- Conciliação → baixa: OK; desfazer após estorno externo: FALHA (FIN-07).
- Baixas → LCDPR: parciais e adiantamentos tratados, mas sincronização manual e sem paginação: FALHA (FIN-02).
- DRE competência: compra para estoque não duplica com consumo (via NF): OK.
- Financiamento → parcelas/liberação: OK; liquidar/cancelar: FALHA (FIN-04).
- Períodos: baixa, estorno, extrato, movimentação e nota checados; compensação e LCDPR manual: FALHA (FIN-10).
- Saldo do banco, saldo/custo de estoque: protegidos contra escrita direta: OK.

## Pontos fortes a preservar

- Razão de estoque imutável, estorno por contra-lançamento e bloqueio de estorno fora do documento de origem (frota, trato, manejo, nota, inventário).
- Travas de saldo negativo retroativo, lote vencido (FEFO), saldo por lote, depósito em contagem, segunda contagem e proibição de autoaprovação/autorrecebimento.
- Entrada sem custo barrada na tela para não diluir o custo médio; conversão de embalagem explícita no XML.
- Baixa sempre com conta e data, saldo só muda por extrato, baixa parcial com livro `titulos_baixas`; título baixado/compensado protegido.
- Cancelamentos com motivo e trilha em vez de exclusão; idempotência em parcelado e adiantamento.

## Testes ao vivo sugeridos (tenant de teste, com ROLLBACK quando for SQL)

1. Transferir entre fazendas → estornar a saída → receber (EST-01).
2. Alçada de R$ 1.000: baixa parcial; nota em 10x; editar parcela 2; excluir parcela 1 (FIN-01/03).
3. Fechar o mês anterior: NF atrasada, devolução, liquidação de financiamento (CMP-01, FIN-04).
4. 1.200 baixas no ano: Conferir/Sincronizar LCDPR e exportar (FIN-02).
5. Devolver item e conferir DRE e guias de Funrural (CMP-02/03).
6. Conciliar, estornar pelo título, desfazer a linha (FIN-07).
7. Exportar contabilidade com título cancelado e baixa parcial (FIN-05).
