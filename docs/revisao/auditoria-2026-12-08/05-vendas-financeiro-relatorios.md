# Auditoria 05 — Vendas, Financeiro, Relatórios e Painel Executivo

Data: 08/12/2026. Método: leitura do código em `src/` e das migrations em `supabase/migrations`, com conferência do esquema real por `SELECT` no banco vinculado (colunas, gatilhos, restrições, políticas e chaves estrangeiras). Nada foi alterado, nenhum teste de clique foi feito.

Convenções: "confirmada no código" = lido no arquivo/linha indicado (ou no banco, quando dito); "suspeita" = a lógica indica o defeito, mas falta teste ao vivo. Regras fiscais e alíquotas não são afirmadas aqui: onde aparecem, o texto diz onde o sistema as define e marca o que depende do contador.

Não lido em detalhe (fora da amostra): arquivos `.css`, modais de filtro (`*FilterModal.tsx`), `LgpdTitularModal.tsx`, `FinancialCalendarModal.tsx`, o corpo do gerador `lcdprFileBuilder.ts`, `Dashboard.tsx` (só o cabeçalho), o Copilot do painel de vendas e parte do `OutputInvoiceForm.tsx`.

---

## Resumo

- **Vendas: 5/10.** Pedido, nota (registro interno honesto, "sem valor fiscal"), cancelamento com motivo, limite de crédito, numeração atômica, alçada de contrato, barter e adiantamento existem e gravam no servidor. Faltam o essencial do gado: o contrato a termo não enxerga as entregas feitas por romaneio (VEN-01), o pedido vira "entregue" por um clique sem nota (VEN-03) e o contrato não tem janela, tolerância, multa nem base de peso (VEN-04).
- **Financeiro: 6/10.** A base é boa: baixa e estorno no servidor com extrato imutável, transferência, importação de OFX/CSV, carteira por idade, parcelado, anexos. Dois defeitos derrubam o uso diário: adiantamento em dinheiro não grava no banco atual (FIN-01) e o Fluxo de Caixa mostra só 20 títulos, com saldo projetado errado (FIN-02). Não há baixa parcial (FIN-04), o fechamento de período trava pelo vencimento (FIN-03) e a conciliação não casa com o que já foi pago pelo sistema (FIN-06).
- **Relatórios: 3/10.** Dos 31 cartões do catálogo, cerca de metade abre uma listagem que não é o que o título promete ("Balanço Patrimonial" abre a lista de contas bancárias; "Custo p/ @ Produzida" abre contas a pagar). Período e agendamento são decorativos. O DRE existe, mas com período fixo e receita líquida rotulada como bruta.
- **Painel executivo: 3/10.** Vários indicadores estão conceitualmente errados (rebanho conta animais baixados, "EBITDA" soma títulos de qualquer situação, ECC lê tabela que não existe).
- **Integração:** os títulos chegam uma única vez ao Financeiro (não achei duplicidade), mas chegam sem categoria, sem data de emissão e sem documento (FIN-08), e podem ser editados ou apagados no Financeiro sem a origem saber (FIN-09).
- **SaaS:** a escrita está protegida por perfil no servidor; a leitura não. Qualquer usuário do tenant lê títulos e saldos bancários, e `/relatorios` e `/painel` não têm guarda de permissão (FIN-13).
- **Contagem:** 40 achados — P0: 2 · P1: 18 · P2: 16 · P3: 4.

---

## Inventário de telas, modais e botões

Situação: **ok** (tem handler, grava, valida, respeita permissão), **com defeito**, **incompleto**, **decorativo**.

### Vendas

| Tela | Modal / ação | O que faz | Situação | Achado |
|---|---|---|---|---|
| `/vendas/dashboard` | Cartões Faturamento / Pipeline / Carteira / Entregues | Somam `pedidos_venda` do ano civil | com defeito | VEN-03, VEN-15 |
| `/vendas/dashboard` | Botões RELATÓRIOS e PEDIDOS DE VENDA | Navegação | ok | — |
| `/vendas/dashboard` | Alertas de preço disparados, cotação CEPEA | Leitura de `market_alerts` / `market_quotes` | ok | — |
| `/vendas/parceiros` | Novo cliente / Editar (`ClientForm`) | `insert`/`update` em `parceiros`; unifica com fornecedor de mesmo CPF/CNPJ | incompleto | VEN-08 |
| `/vendas/parceiros` | Excluir | Bloqueia se houver pedido, nota, contrato ou título; confirma antes | ok | — |
| `/vendas/parceiros` | Histórico | Títulos reais do cliente, limite e adiantamento | ok (valor afetado por FIN-05) | FIN-05 |
| `/vendas/parceiros` | LGPD do titular | RPCs `lgpd_exportar_parceiro`, `lgpd_registrar_consentimento`, `lgpd_anonimizar_parceiro` | não auditado em detalhe | — |
| `/vendas/parceiros` | Exportar CSV/Excel/PDF | Lista filtrada | ok | — |
| `/vendas/pedido` | Novo / Editar (`SalesOrderForm`) | RPC `criar_pedido_venda` / `atualizar_pedido_venda` (itens, número, limite de crédito) | ok | — |
| `/vendas/pedido` | Marcar como entregue | `update status='delivered'` direto | com defeito | VEN-03 |
| `/vendas/pedido` | Cancelar / Reabrir | `update status` | ok | — |
| `/vendas/pedido` | Excluir | `delete` com confirmação; nota ligada fica sem pedido (FK `SET NULL`) | incompleto | VEN-03 |
| `/vendas/pedido` | Histórico | `audit_logs` reais | ok | — |
| `/vendas/pedido` | Comissão (%) no formulário | Grava o percentual; não gera nada | decorativo | VEN-09 |
| `/vendas/contrato` | Novo / Editar (`ContractForm`) | `insert`/`update` em `contratos` | incompleto | VEN-04, VEN-05 |
| `/vendas/contrato` | Excluir | `delete`; apaga fixações/hedge em cascata e solta notas | com defeito | VEN-11 |
| `/vendas/contrato` | ALÇADA, Aprovar, Rejeitar | RPCs `definir_alcada_contrato`, `decidir_contrato` | ok (fluxo duplicado) | VEN-10 |
| `/vendas/contrato` › Execução | Entregas (saldo do contrato) | Soma itens das notas ligadas | com defeito | VEN-01 |
| `/vendas/contrato` › Execução | Fixações de preço | `insert`/`delete` em `contratos_fixacoes` | incompleto | VEN-05, VEN-14 |
| `/vendas/contrato` › Execução | Cronograma de recebimento | `insert`/`update`/`delete` em `contratos_cronograma` | incompleto | VEN-05, VEN-14 |
| `/vendas/contrato` › Execução | Barter (cadastrar, receber, remover) | `contratos_barter` + RPC `receber_barter` (estoque + adiantamento) | ok | VEN-14 |
| `/vendas/contrato` › Execução | Hedge (registrar, encerrar, remover) | `contratos_hedge`; resultado contra CEPEA à vista | incompleto | VEN-06 |
| `/vendas/contrato` | Simulação de hedge | Tabela de 5 cenários; não grava nada (o subtítulo avisa) | decorativo (simulador) | VEN-06 |
| `/vendas/notas` | Registrar nota (`OutputInvoiceForm`) | RPC `registrar_nota_saida` (nota + itens + estoque + títulos + pedido) | incompleto | VEN-02, VEN-09, VEN-12 |
| `/vendas/notas` | Cancelar nota (motivo) | RPC `cancelar_nota_saida` | com defeito para perfil sem Financeiro | VEN-02 |
| `/vendas/notas` | Excluir nota | 3–4 chamadas do navegador, sem transação | com defeito | VEN-07 |
| `/vendas/notas` | Dossiê, Imprimir espelho | Leitura; espelho marcado "sem valor fiscal" | ok | — |
| `/vendas/notas` | Exportar | Lista filtrada | ok | — |

### Financeiro

| Tela | Modal / ação | O que faz | Situação | Achado |
|---|---|---|---|---|
| `/financeiro/intelligence` | Cartões saldo / resultado 90 dias / fôlego / liquidez | Calculados no navegador sobre todos os títulos | incompleto | FIN-17, FIN-19 |
| `/financeiro/intelligence` | Custo por lote | RPC `financeiro_custo_por_lote` | com defeito | FIN-10 |
| `/financeiro/intelligence` | Atualizar, Exportar resumo, atalhos | Recarrega / CSV / navegação | ok | — |
| `/financeiro/pagar` | Nova conta (`TransactionForm`) | `salvarTitulo` (único, parcelado, "já pago") + fila de aprovação | incompleto | FIN-07 |
| `/financeiro/pagar` | Liquidar / Liquidar em lote | RPC `financeiro_baixar_titulos` (conta, data, juros, desconto) | incompleto | FIN-04, FIN-03 |
| `/financeiro/pagar` | Estornar pagamento | RPC `financeiro_estornar_baixa` (motivo) | ok | FIN-16 |
| `/financeiro/pagar` | Editar / Excluir | `update`/`delete` direto, inclusive título de origem | com defeito | FIN-09 |
| `/financeiro/pagar` | Ratear entre lotes | RPC `financeiro_ratear_titulo` (percentual manual) | incompleto | FIN-14 |
| `/financeiro/pagar` | Dossiê, Anexos, Por idade, Exportar | Leitura real; exportação busca todos os títulos | ok | — |
| `/financeiro/pagar` | Calendário | Recebe só a página aberta (25 títulos) | com defeito | FIN-19 |
| `/financeiro/receber` | Mesmas ações do Pagar | Mesmas RPCs | idem | FIN-03, FIN-04, FIN-09 |
| `/financeiro/adiantamentos` | Novo adiantamento | RPC `registrar_adiantamento` | **com defeito (não grava)** | FIN-01 |
| `/financeiro/adiantamentos` | Compensar contra título | RPC `compensar_adiantamento` | com defeito | FIN-05 |
| `/financeiro/adiantamentos` | Ver compensações / Estornar | RPC `estornar_compensacao` | ok | — |
| `/financeiro/adiantamentos` | Cancelar adiantamento | RPC `cancelar_adiantamento` | ok (só após FIN-01) | FIN-01 |
| `/financeiro/adiantamentos` | Posição em (CSV) | Monta no navegador | ok | — |
| `/financeiro/contas` | Nova conta / Editar | `contas_bancarias`; saldo muda por ajuste registrado | incompleto | FIN-19 |
| `/financeiro/contas` | Excluir | Bloqueado se houver extrato (FK) | ok | — |
| `/financeiro/contas` | Extrato da conta | `movimentos_bancarios` | ok | — |
| `/financeiro/contas` | Transferência / Estornar | RPCs `financeiro_transferir` / `financeiro_estornar_transferencia` | ok hoje; quebra em banco novo | FIN-01 |
| `/financeiro/conciliacao` | Importar OFX/CSV | RPC `financeiro_importar_extrato` (sem duplicar) | ok | — |
| `/financeiro/conciliacao` | Confirmar sugestão / Conciliar | RPC `financeiro_conciliar_linha` | incompleto | FIN-06 |
| `/financeiro/conciliacao` | Lançar direto (tarifa, rendimento) | RPC `financeiro_conciliar_linha_nova` | incompleto | FIN-07 |
| `/financeiro/conciliacao` | Ignorar / Desfazer | RPCs próprias | ok | — |
| `/financeiro/fluxo` | Lista e saldo projetado | Handler `fluxo-caixa` | **com defeito** | FIN-02 |
| `/financeiro/fluxo` | Nova entrada / saída | `salvarTitulo` sem fila de aprovação | com defeito | FIN-07 |
| `/financeiro/fluxo` | Vendas previstas, Parcelas dos contratos | RPC `financeiro_projecao_vendas`, `contratos_cronograma` | ok (estimativa marcada) | VEN-05 |
| `/financeiro/fluxo` | Livro caixa (Excel) | RPC `financeiro_livro_caixa` | ok | FIN-08 |
| `/financeiro/credito-rural` | Novo contrato | RPC `financeiro_contratar_financiamento` | incompleto | FIN-11 |
| `/financeiro/credito-rural` | Editar, cancelar, liquidar antecipado | Não existem | incompleto | FIN-11 |
| `/financeiro/lcdpr` | Importar do Financeiro | Copia baixas do ano para `lcdpr_lancamentos` | incompleto | FIN-12 |
| `/financeiro/lcdpr` | Novo, Editar, Excluir lançamento | `lcdpr_lancamentos`; botões sem `can()` | ok no servidor | FIN-19 |
| `/financeiro/lcdpr` | Gerar arquivo | `.txt` marcado "Pré-visualização" | incompleto | FIN-12 |

### Relatórios e painel

| Tela | Modal / ação | O que faz | Situação | Achado |
|---|---|---|---|---|
| `/relatorios` | Catálogo (31 cartões) | Abre o handler do id | com defeito | REL-01 |
| `/relatorios` | Visualizar / Exportar CSV / PDF / Imprimir / Compartilhar | Leitura real do handler | ok | REL-06 |
| `/relatorios` | Seletor de período | Guarda um estado que ninguém usa | decorativo | REL-04 |
| `/relatorios` | Filtros avançados | Filtram o catálogo por etiquetas fixas no código | decorativo | REL-04 |
| `/relatorios` | Agendar | Grava em `profiles.settings`; nada envia | decorativo | REL-04 |
| `/relatorios` | GERAR DOSSIÊ | Só mostra um aviso | decorativo | REL-04 |
| `/relatorios` | Favoritos | Grava em `profiles.settings` | ok | — |
| `/relatorios` | DRE Gerencial (id 31) | Títulos por emissão e categoria | incompleto | REL-02 |
| `/painel` | Cartões e gráfico | 17 consultas | com defeito | REL-03 |

---

## Achados

### VEN-01 — Contrato de gado nunca registra entrega
- Severidade: P1
- Tipo: integração
- Onde: `src/pages/Sales/components/ContractExecutionModal.tsx:164-183` e `:536-538`; `src/pages/Sales/Invoices.tsx:462-496`; função `registrar_nota_saida` em `supabase/migrations/20261212140000_vendas_cronograma_gado_margem.sql:208-264`; coluna `contratos.volume_entregue`.
- Hoje: o saldo do contrato é a soma de `notas_saida_itens` das notas ligadas. A nota de venda de animais (romaneio) não grava itens: o navegador só monta itens quando não há romaneio, e o ramo do romaneio no servidor insere apenas em `pedidos_venda_itens`. A própria tela mostra "sem itens (venda de animais)". `contratos.volume_entregue` existe e nunca é atualizada.
- Na fazenda: contrato a termo de boi gordo é entregue por embarques. Sem saldo, o escritório não sabe quanto falta entregar, não vê atraso e pode vender duas vezes o mesmo boi.
- Correção:
  1. Migration `20261218100000_nota_romaneio_grava_item.sql`: em `registrar_nota_saida`, dentro do ramo `v_romaneio IS NOT NULL` e fora do bloco `BEGIN…EXCEPTION` do pedido, inserir uma linha em `notas_saida_itens` com `produto_id NULL`, a mesma descrição, quantidade, unidade e preço calculados pelo `LATERAL` já existente (`@` quando `acerto_base='CARCACA'`, `kg` quando `'PESO_VIVO'`, `cab` nos demais casos) e `total = valor_total` da nota.
  2. Na mesma migration, preencher o histórico: para cada `notas_saida` com `romaneio_id` e sem item, inserir o item com a mesma regra.
  3. Gatilho `AFTER INSERT OR UPDATE OF status` em `notas_saida`: recalcular `contratos.volume_entregue` (soma dos itens das notas não canceladas na unidade do contrato; `kg`/`t`/`@` convertidos como já faz a tela; outras unidades só somam quando iguais à do contrato).
  4. `ContractExecutionModal.tsx`: aceitar `cab` quando a unidade do contrato for cabeça e ler `volume_entregue` como fonte única.
  5. A conversão kg→@ só vale para kg de carcaça. Item em kg vivo não deve ser convertido para contrato em `@`: mostrar "unidade diferente do contrato" e não somar.
- Critério de aceite: contrato de 200 @ aprovado; romaneio com acerto de 1.500 kg de carcaça e nota ligada ao contrato → painel mostra 100 @ entregues, saldo 100 @; cancelar a nota devolve o saldo a 200 @.
- Esforço: M — Confiança: confirmada no código

### VEN-02 — Registrar e cancelar nota dependem da permissão do Financeiro, e falham em silêncio
- Severidade: P1
- Tipo: SaaS
- Onde: `registrar_nota_saida` (`20261212140000…:146-150`, sem `SECURITY DEFINER`; `:213-214`; `:288-293`); `cancelar_nota_saida` (`20261212120000_vendas_credito_numeracao_transacao_cancelamento.sql:330-389`, em especial `:358-363`); políticas `contas_receber_insert` e `contas_receber_update` (exigem `fn_pode_modulo('financeiro','write')`, lidas no banco).
- Hoje: as duas funções rodam com a permissão de quem chama. Para um perfil com Vendas e sem escrita no Financeiro: (a) nota com título falha inteira com erro de política; (b) nota de romaneio é gravada, mas o `UPDATE` que liga o título à nota afeta zero linhas, sem erro; (c) no cancelamento, o `UPDATE` que marca os títulos como `CANCELADO` afeta zero linhas, sem erro: a nota fica cancelada e o título continua em aberto para cobrança.
- Na fazenda: título a receber de venda cancelada é dinheiro que não existe aparecendo no fluxo de caixa e na carteira do cliente. Compras já resolveu o mesmo caso (`20261214200000_nota_entrada_titulos_com_privilegio_elevado.sql`).
- Correção:
  1. Migration `20261218110000_nota_saida_titulos_com_privilegio_elevado.sql`: recriar `registrar_nota_saida` e `cancelar_nota_saida` como `SECURITY DEFINER SET search_path TO 'public'`.
  2. No início de cada uma: exigir `auth.uid()` não nulo, `v_tenant = auth_helpers.get_auth_tenant()` (ou `is_saas_admin()`), `fn_pode_modulo('comercial','write')`, e que `fazenda_id` pertença ao tenant.
  3. Depois de cada `UPDATE`/`INSERT` em `contas_receber`, usar `GET DIAGNOSTICS` e levantar exceção se o número de linhas for diferente do esperado.
  4. Mesma revisão em `criar_pedido_venda` e `atualizar_pedido_venda` (leem `contas_receber` via `verificar_credito_cliente`; ver FIN-13).
- Critério de aceite: usuário com perfil só de Vendas registra nota a prazo (título nasce), cancela (título vira `CANCELADO`) e registra nota de romaneio (`contas_receber.nota_saida_id` preenchido).
- Esforço: P — Confiança: suspeita (lógica confirmada no código e nas políticas; falta rodar com perfil sem Financeiro)

### VEN-03 — Pedido vira "entregue" por um clique, sem nota, e o painel chama pedido de faturamento
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/pages/Sales/SalesOrders/useSalesMutations.ts:172-199`; `OrdersKanban.tsx:189-194`; `SalesDashboard.tsx:110-116`, `:257-269`, `:338-347`, `:402-418`.
- Hoje: o botão de entregar faz `update status='delivered'` direto, sem nota, sem baixa de estoque e sem título. O cartão "Faturamento Bruto" soma `valor_total` de todos os pedidos não cancelados do ano, inclusive os pendentes, com o rótulo "Acumulado Safra". Venda de gado por romaneio sem nota registrada não entra.
- Na fazenda: "entregue" sem documento é mercadoria que saiu e ninguém cobra. Faturamento é o que foi faturado (nota ou acerto), não o que foi pedido.
- Correção:
  1. Trocar o botão "Marcar como entregue" por "Faturar": navegar para `/vendas/notas?pedido=<id>` abrindo o formulário de nota com cliente, itens e contrato do pedido.
  2. Gatilho `BEFORE UPDATE OF status` em `pedidos_venda`: recusar `delivered` quando não existir `notas_saida` não cancelada com aquele `pedido_id` ("Registre a nota do pedido para marcá-lo como entregue").
  3. `SalesDashboard.tsx`: "Faturamento" = soma de `notas_saida.valor_total` com `status <> 'canceled'` e `data_emissao` no ano, mais os acertos de romaneio (`romaneios.valor_bruto` com `acerto_data` no ano) que ainda não têm nota. Rótulo "Faturado no ano". "Pipeline" = pedidos `pending`.
  4. Excluir pedido: bloquear quando houver nota não cancelada ligada.
- Critério de aceite: pedido pendente não tem mais botão que mude a situação sem nota; a soma do cartão bate com a lista de notas do ano mais acertos sem nota.
- Esforço: M — Confiança: confirmada no código

### VEN-04 — Contrato a termo sem os campos que definem a obrigação
- Severidade: P1
- Tipo: lacuna funcional
- Onde: `src/pages/Sales/Contracts.tsx:379-398`; `src/components/Forms/ContractForm.tsx`; tabela `contratos` (colunas lidas no banco: número, tipo, início, fim, valor, produto, quantidade, unidade, preço, moeda, mecanismo, aprovação).
- Hoje: o contrato guarda produto, volume, preço, duas datas e o mecanismo (`fixed`, `to_fix`, `exchange`). Não guarda janela de entrega, tolerância de volume, multa, base do preço (carcaça, peso vivo ou cabeça), rendimento mínimo, praça, indexador do preço a fixar, diferencial de base, prazo de pagamento nem categoria do animal.
- Na fazenda: é isso que se discute com o frigorífico. Sem base de peso e tolerância, o saldo do contrato (VEN-01) não fecha; sem janela e multa, não há alerta de descumprimento; sem indexador, "a fixar" é um campo de texto.
- Correção:
  1. Migration `20261218120000_contratos_termos_comerciais.sql`, colunas novas em `contratos`, todas anuláveis: `entrega_inicio date`, `entrega_fim date`, `tolerancia_pct numeric(5,2)`, `multa_pct numeric(5,2)`, `base_preco text CHECK IN ('CARCACA','PESO_VIVO','CABECA')`, `rendimento_minimo_pct numeric(5,2)`, `praca text`, `indexador text CHECK IN ('CEPEA','B3','MANUAL')`, `indexador_vencimento text`, `diferencial_base numeric(10,2)`, `prazo_pagamento_dias int`, `categoria_animal text`.
  2. `ContractForm.tsx`: seção "Entrega e preço" com esses campos; `entrega_fim >= entrega_inicio`; percentuais entre 0 e 100. Nenhum valor padrão.
  3. `ContractExecutionModal.tsx`: saldo "dentro da tolerância" quando `|contratado − entregue| <= contratado × tolerancia_pct/100`; faixa vermelha "janela vencida com saldo" quando hoje > `entrega_fim` e saldo fora da tolerância; mostrar a multa estimada (`saldo × preço × multa_pct/100`) como informação, sem gerar título.
  4. Incluir as colunas novas nas que reabrem a aprovação (`trg_contratos_aprovacao`).
- Critério de aceite: contrato de 300 @, tolerância 5%, janela vencida ontem, 280 @ entregues → "dentro da tolerância"; com 200 @ → alerta e multa estimada.
- Esforço: M — Confiança: confirmada no código

### VEN-05 — Contrato "a fixar" fica com valor zero para sempre
- Severidade: P2
- Tipo: regra de negócio
- Onde: `Contracts.tsx:373`; gatilho `trg_contratos_cronograma_limite` (`20261212140000…:53-70`); `ContractExecutionModal.tsx:176-189` e `:220-228`.
- Hoje: contrato que não é de preço fixo é gravado com `valor_total = 0`. As fixações calculam preço médio na tela, mas não alimentam o valor. O cronograma tem como teto `valor_total`, então não aceita parcela; o cartão "Valor Contratado" ignora o contrato; o fluxo de caixa não recebe previsão.
- Na fazenda: depois de fixar 100% do volume, o contrato vale dinheiro certo e precisa aparecer na previsão de recebimento.
- Correção:
  1. Migration: `contratos.valor_fixado numeric(14,2) NOT NULL DEFAULT 0`, mantida por gatilho `AFTER INSERT OR UPDATE OR DELETE` em `contratos_fixacoes` (`Σ quantidade × preco_unitario`), gravando com uma variável de sessão para não reabrir a aprovação.
  2. `trg_contratos_cronograma_limite`: teto = `GREATEST(valor_total, valor_fixado)`.
  3. Tela: "Valor contratado" = `valor_total` nos de preço fixo e `valor_fixado` nos demais, com a nota "X% do volume fixado".
- Critério de aceite: contrato a fixar de 200 @; fixar 100 @ a R$ 300 → valor fixado R$ 30.000; cronograma aceita até R$ 30.000 e recusa acima.
- Esforço: P — Confiança: confirmada no código

### VEN-06 — Hedge mede o resultado contra o preço à vista e ignora contrato, ajuste e base
- Severidade: P2
- Tipo: regra de negócio
- Onde: `ContractExecutionModal.tsx:132-137` e `:279-284`; tabela `contratos_hedge` (`20261212190000_contratos_hedge.sql`); `HedgeSimulationModal.tsx:27-36` e `:48-104`.
- Hoje: resultado = (preço travado − último CEPEA à vista) × arrobas. Não há número de contratos nem tamanho do contrato, preço de ajuste do vencimento, ajustes diários, margem de garantia, corretagem ou base regional. O simulador é uma tabela de cinco variações percentuais sobre o preço atual, igual para soja, milho, boi e dólar.
- Na fazenda: o hedge na bolsa é liquidado contra o preço do contrato futuro do vencimento, não contra o físico de hoje; o que sobra entre os dois é a base, que varia por praça. Volume protegido é múltiplo do tamanho do contrato. O ajuste diário mexe no caixa.
- Correção:
  1. Migration em `contratos_hedge`: `contratos_qtd int`, `tamanho_contrato_arroba numeric` (configurável por tenant em `vendas_config.hedge_tamanho_contrato_arroba`; preencher conforme a especificação vigente da B3 — confirmar, não fixar no código), `preco_ajuste_atual numeric`, `preco_ajuste_data date`, `custos numeric DEFAULT 0`.
  2. Tabela `contratos_hedge_ajustes (hedge_id, data, preco_ajuste, valor)` para o ajuste diário digitado; opção de gerar o movimento na conta bancária pela mesma função da baixa.
  3. Resultado = `(preco_travado − preco_ajuste_atual) × quantidade_arroba − custos`; sem preço de ajuste informado, mostrar "informe o preço de ajuste", em vez de usar o CEPEA.
  4. Base: `vendas_config.diferencial_base_praca` (R$/@, com sinal); preço líquido esperado = preço travado + base.
  5. Simulador: para boi, pedir arrobas, calcular número de contratos (arredondado para baixo) e mostrar o volume descoberto.
- Critério de aceite: 660 @ com tamanho configurado em 330 → 2 contratos; travado 320, ajuste 310, custos 200 → resultado R$ 6.400.
- Esforço: M — Confiança: confirmada no código

### VEN-07 — "Excluir nota" é um caminho paralelo ao cancelamento, sem transação
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Sales/Invoices.tsx:564-702` e botão em `:1292-1296`.
- Hoje: a lixeira estorna o estoque, apaga os títulos e apaga a nota em chamadas separadas do navegador. Se a última falhar, o estoque já voltou (a própria mensagem avisa). Não devolve o pedido para pendente, não registra evento nem motivo, e funciona para nota não cancelada.
- Na fazenda: documento de venda não se apaga; cancela-se com motivo. Dois caminhos com efeitos diferentes geram estoque e financeiro divergentes.
- Correção: mostrar a lixeira só para nota já cancelada (`status === 'canceled'`) e, nesse caso, fazer apenas o `delete` da nota. Para as demais, apenas "Cancelar nota". Remover de `deleteMutation` os passos de estorno e de exclusão de títulos.
- Critério de aceite: nota ativa não tem lixeira; nota cancelada pode ser apagada e não altera estoque nem títulos.
- Esforço: P — Confiança: confirmada no código

### VEN-08 — Cadastro de cliente não diferencia frigorífico, leiloeira e produtor
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/pages/Sales/ClientManagement.tsx:408-431`; tabela `parceiros` (colunas `tipo_pessoa`, `produtor_rural`, `condicao_pagamento`, `banco`, `agencia`, `conta`, `chave_pix` existem no banco e não são gravadas por esta tela).
- Hoje: grava nome, CPF/CNPJ, contato, endereço, situação e limite de crédito. Não há tipo de cliente, pessoa física ou jurídica, produtor rural, prazo padrão de pagamento nem dados bancários. A unicidade do CPF/CNPJ é conferida só no navegador.
- Na fazenda: o tipo do comprador decide quem recolhe o Funrural, se há comissão (leilão) e o prazo de pagamento. PF ou PJ muda o documento fiscal.
- Correção:
  1. Migration: `parceiros.tipo_cliente text CHECK IN ('FRIGORIFICO','LEILOEIRA','PRODUTOR','CONFINADOR','COOPERATIVA','OUTRO')`; índice único parcial em `(tenant_id, regexp_replace(cnpj_cpf,'\D','','g'))` onde o documento não é vazio (conferir duplicados antes de criar).
  2. `ClientForm`: campos tipo de cliente, pessoa (derivar de 11 ou 14 dígitos), "é produtor rural", prazo padrão (dias), banco/agência/conta/PIX. Validar dígito verificador de CPF e CNPJ.
  3. `OutputInvoiceForm` e `SalesOrderForm`: pré-preencher a condição de pagamento com o prazo do cliente.
- Critério de aceite: cadastrar dois clientes com o mesmo CNPJ por duas abas → o segundo é recusado pelo servidor; cliente "Leiloeira" aparece com o tipo na lista e na exportação.
- Esforço: M — Confiança: confirmada no código

### VEN-09 — Comissão, frete e Funrural da nota de produtos não chegam ao Financeiro
- Severidade: P2
- Tipo: integração
- Onde: `useSalesMutations.ts:55-58` e `:90`; `Invoices.tsx:362-375` (frete, placa e peso viram texto em `observacoes`) e `:420-425` (Funrural só quando há romaneio); `registrar_nota_saida` (`20261212140000…:288-293`).
- Hoje: `comissao_percentual` é gravada no pedido e nada mais acontece. O frete da nota é texto. Retenções (ISS, IRRF etc.) são digitadas à mão. `funrural_retido` só é preenchido na nota de romaneio; venda de produção própria (grãos, silagem, leite) não tem Funrural.
- Na fazenda: comissão de corretor e frete por conta do vendedor são contas a pagar da venda; sem elas a margem está errada. O Funrural na venda de produção depende do enquadramento do produtor e do comprador — regra a confirmar com o contador; o percentual deve vir de Administração › Configuração fiscal (`tenant_config_fiscal`), nunca do código.
- Correção:
  1. Migration: `pedidos_venda.comissionado_id uuid REFERENCES parceiros`; `notas_saida.valor_frete numeric`, `notas_saida.transportadora_id uuid`, `notas_saida.frete_por_conta text CHECK IN ('EMITENTE','DESTINATARIO')`.
  2. `registrar_nota_saida`: se o pedido tem comissão e comissionado, criar `contas_pagar` (valor = `valor_total × comissao/100`, categoria "Comissões sobre Vendas" por `fn_categoria_financeira`, vencimento = o da primeira parcela, `centro_custo` da venda). Se frete por conta do emitente com valor e transportadora, criar `contas_pagar` na categoria "Fretes sobre Vendas". Guardar a origem em `contas_pagar.nota_saida_id` (coluna nova) para FIN-09.
  3. `OutputInvoiceForm`: caixa "Comprador retém Funrural"; quando marcada, sugerir `valor_total × percentual` lido de `tenant_config_fiscal` (editável), gravar em `funrural_retido` e gerar o título pelo líquido.
- Critério de aceite: pedido de R$ 10.000 com 2% de comissão → ao faturar nasce conta a pagar de R$ 200 ligada à nota; cancelar a nota cancela essa conta.
- Esforço: M — Confiança: confirmada no código (a regra do Funrural precisa do contador)

### VEN-10 — Dois fluxos de aprovação de contrato ao mesmo tempo
- Severidade: P2
- Tipo: regra de negócio
- Onde: `Contracts.tsx:431-440` (`submitForApproval('Contratos de Venda', …)` → `approval_queue`) e `:580-628` (`decidir_contrato`, alçada própria em `vendas_config`); gatilho `trg_contratos_aprovacao`.
- Hoje: o contrato novo entra na Central de Aprovações (se houver regra para o módulo) e, em paralelo, na alçada própria do contrato. Só a segunda bloqueia fixação e nota. Um item aprovado na Central não muda `contratos.aprovacao`.
- Na fazenda: o gerente aprova na Central, o contrato continua "pendente" e ninguém entende por quê.
- Correção: retirar a chamada de `submitForApproval` do contrato e manter só a alçada do servidor. Na Central de Aprovações, listar os contratos com `aprovacao='PENDENTE'` e decidir pela RPC `decidir_contrato`.
- Critério de aceite: com regra ativa para "Contratos de Venda" e alçada de contrato ligada, um contrato novo gera uma única pendência.
- Esforço: P — Confiança: confirmada no código

### VEN-11 — Excluir contrato apaga fixações e hedge e solta as notas
- Severidade: P2
- Tipo: regra de negócio
- Onde: `Contracts.tsx:476-520`; chaves estrangeiras lidas no banco: `contratos_fixacoes`, `contratos_hedge`, `contratos_barter` com `ON DELETE CASCADE`; `notas_saida.contrato_id` e `pedidos_venda.contrato_id` com `ON DELETE SET NULL`.
- Hoje: a confirmação diz só "Deseja excluir este contrato?". A exclusão leva junto fixações e hedge, e as notas já emitidas perdem o vínculo. O contrato só tem as situações `active` e `completed`; não há "cancelado" nem conclusão automática.
- Na fazenda: contrato executado é documento; o que se faz é encerrar ou distratar, com motivo.
- Correção:
  1. Gatilho `BEFORE DELETE` em `contratos`: recusar quando houver nota não cancelada, pedido, fixação, hedge, barter ou adiantamento ligados.
  2. Situação `canceled` com `cancelamento_motivo` e `cancelado_em`; botão "Encerrar contrato" (concluído ou distratado, motivo obrigatório).
  3. Marcar `completed` automaticamente quando `volume_entregue` (VEN-01) atingir o contratado dentro da tolerância (VEN-04).
- Critério de aceite: contrato com nota não pode ser excluído; "Encerrar" exige motivo e o contrato sai da aba de vigentes.
- Esforço: P — Confiança: confirmada no código

### VEN-12 — A nota interna não guarda os dados do documento fiscal emitido fora
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `Invoices.tsx:355-388` (o que é enviado); `src/components/Forms/OutputInvoiceForm.tsx` (sem campo de chave de acesso); colunas `notas_saida.chave_acesso`, `protocolo_sefaz`, `cfop`, `xml_url`, `danfe_url`, `data_autorizacao` existem no banco e ficam vazias.
- Hoje: a tela avisa que a SEFAZ não está integrada e que a nota é registro interno. Não há onde anotar a chave, o número e a série da nota emitida no emissor externo, nem anexar o XML ou o PDF. A natureza da operação é um texto; o código do CFOP não é gravado.
- Na fazenda: o contador pede a chave e o número da nota. O livro caixa pede o número do documento (ver FIN-12). A emissão em si está adiada por decisão do dono; anotar o documento não depende dela.
- Correção:
  1. `OutputInvoiceForm`: seção "Documento fiscal emitido no emissor (opcional)": chave de acesso (44 dígitos, com conferência do dígito verificador), número, série, data de autorização, CFOP (código de 4 dígitos) e anexo de XML/PDF (bucket já usado em `titulos_anexos`).
  2. `registrar_nota_saida`: gravar esses campos; recusar chave repetida no tenant. Permitir completar depois por uma RPC `anotar_documento_fiscal(nota, …)`.
  3. Lista de notas: selo "Com documento fiscal" / "Só registro interno" e filtro.
  4. Copiar número e série para `contas_receber.documento` dos títulos da nota.
- Critério de aceite: colar uma chave de 44 dígitos válida grava; com dígito errado é recusada; o título da nota passa a ter o número no campo documento.
- Esforço: M — Confiança: confirmada no código

### VEN-13 — Não existe devolução de venda
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `cancelar_nota_saida` (`20261212120000…:330-389`) é tudo ou nada e recusa nota com título recebido.
- Hoje: a única forma de desfazer uma venda é cancelar a nota inteira, e só se nada foi recebido.
- Na fazenda: devolução parcial de insumo vendido, descarte de carcaça ou acerto a menor depois do recebimento acontecem e precisam de registro (entrada no estoque e crédito para o cliente).
- Correção: RPC `registrar_devolucao_venda(p_nota, p_itens jsonb, p_motivo)`: entrada no estoque com origem "DEVOLUCAO_VENDA" pelo custo da saída original; valor devolvido abate títulos em aberto da nota (do último para o primeiro) e o excedente vira adiantamento do cliente com origem "OUTRO"; evento em `notas_saida_eventos`. Botão "Devolução" na linha da nota.
- Critério de aceite: nota de 10 sacos já recebida; devolver 2 → estoque +2, adiantamento do cliente no valor dos 2 sacos, evento registrado.
- Esforço: M — Confiança: confirmada no código

### VEN-14 — Remoções sem confirmação e erro cru no painel de execução do contrato
- Severidade: P3
- Tipo: usabilidade
- Onde: `ContractExecutionModal.tsx:255-266`, `:334-345`, `:410-421`, `:447-458`; mensagens `toast.error(\`❌ ${error.message}\`)` em `:198`, `:303`, `:375`, `:399`, `:439`.
- Hoje: remover parcela, hedge, barter e fixação acontece no primeiro clique. Os erros mostram a mensagem do banco.
- Na fazenda: um clique errado apaga uma fixação de preço.
- Correção: usar `useConfirm` (variante `danger`) antes de cada remoção e passar os erros por `traduzErroVendas`.
- Critério de aceite: clicar na lixeira de uma fixação abre a confirmação; cancelar mantém a linha.
- Esforço: P — Confiança: confirmada no código

### VEN-15 — Indicadores enfeitados no painel de vendas
- Severidade: P3
- Tipo: defeito
- Onde: `SalesDashboard.tsx:369-382` (série da carteira fabricada com `total−6 … total`), `:345` ("Acumulado Safra" sobre o ano civil, consulta em `:113`).
- Hoje: o minigráfico de "Carteira de Parceiros" é uma rampa inventada; "safra" é o ano civil.
- Na fazenda: número inventado tira a confiança dos demais.
- Correção: remover o minigráfico da carteira (ou montar por `parceiros.created_at`) e trocar o rótulo para "No ano".
- Critério de aceite: nenhum cartão mostra série que não venha de dado gravado.
- Esforço: P — Confiança: confirmada no código

### FIN-01 — Adiantamento em dinheiro não grava: a restrição do extrato perdeu a origem "ADIANTAMENTO"
- Severidade: P0
- Tipo: defeito
- Onde: `supabase/migrations/20261213150000_financeiro_aging_transferencia_rateio_plano.sql:51-53` e `20261214170000_adiantamentos_clientes_fornecedores.sql:15-28`; `registrar_adiantamento` (`:150-153`); `financeiro_transferir` (`20261213150000…:88-93`). Restrição lida no banco em 08/12/2026: `movimentos_bancarios_origem_check = ('PAGAR','RECEBER','AJUSTE','SALDO_INICIAL','ESTORNO','TRANSFERENCIA')`.
- Hoje: cada uma das duas migrations apaga e recria a restrição com a própria lista, sem o valor da outra. No banco atual vale a lista da transferência, sem "ADIANTAMENTO": `registrar_adiantamento` insere `origem='ADIANTAMENTO'` e é recusada (erro 23514, que a tela traduz como "Algum dos dados informados não é válido"). Num banco criado do zero, na ordem dos arquivos, vale a lista do adiantamento e quem quebra é a transferência entre contas.
- Na fazenda: adiantamento de frigorífico e a fornecedor é rotina; a tela existe e não funciona. Num cliente novo, a transferência entre contas não funcionaria.
- Correção: migration `20261218090000_movimentos_bancarios_origens_unificadas.sql`:
  ```sql
  ALTER TABLE public.movimentos_bancarios DROP CONSTRAINT IF EXISTS movimentos_bancarios_origem_check;
  ALTER TABLE public.movimentos_bancarios ADD CONSTRAINT movimentos_bancarios_origem_check
    CHECK (origem IN ('PAGAR','RECEBER','AJUSTE','SALDO_INICIAL','ESTORNO','TRANSFERENCIA','ADIANTAMENTO'));
  ```
  Não mexer em `movimentos_bancarios_titulo_tipo_check` (já aceita "ADIANTAMENTO"). Acrescentar em `supabase/tests` (ou no script de verificação do projeto) um teste que insere um movimento de cada origem.
- Critério de aceite: registrar adiantamento de cliente de R$ 1.000 em uma conta → saldo +1.000 e linha "Adiantamento recebido" no extrato; transferir R$ 100 entre duas contas continua funcionando.
- Esforço: P — Confiança: confirmada no código e no banco (falta só o clique)

### FIN-02 — Fluxo de Caixa mostra só 20 títulos e o saldo projetado sai errado
- Severidade: P0
- Tipo: defeito
- Onde: `src/pages/Finance/CashFlow.tsx:69-76` (chama `useReportData('fluxo-caixa')` sem página nem tamanho) e `:612-626`; `src/hooks/useReportData.ts:74-75` (padrão: página 1, 20 linhas); `src/hooks/report-handlers/financeiro.ts:39-40`, `:58`, `:67`, `:123-124`.
- Hoje: o handler busca os 20 primeiros títulos a pagar e os 20 primeiros a receber em ordem decrescente de vencimento, junta, ordena de novo e corta em 20. A tela não tem paginação. O "Saldo projetado" parte do saldo real das contas e soma apenas os títulos em aberto dessas 20 linhas — que são os de vencimento mais distante. Os vencidos e os que vencem nos próximos dias ficam de fora. A busca por texto e os filtros também mudam o saldo, porque ele é calculado depois do filtro.
- Na fazenda: é a tela que responde "vai faltar dinheiro?". Com mais de 20 títulos ela mostra um saldo futuro maior do que o real e esconde o aperto da semana.
- Correção:
  1. RPC `financeiro_fluxo_caixa(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL)` (`SECURITY DEFINER`, exige `fn_pode_modulo('financeiro','read')`), devolvendo: (a) realizado = `movimentos_bancarios` do período (data, descrição, valor com sinal, origem, categoria do título quando houver); (b) previsto = todos os títulos `PENDENTE` com vencimento até `p_fim`, sem piso de data, para incluir os vencidos.
  2. `CashFlow.tsx`: período padrão de hoje−30 a hoje+90, com seletor. Saldo projetado = saldo atual das contas + previstos em ordem crescente de data; título vencido entra na data de hoje, marcado "atrasado". Calcular o saldo sobre a lista completa do período, antes da busca e dos filtros de exibição.
  3. Visão resumida por semana ou mês: entradas previstas, saídas previstas, saldo final, com destaque para o primeiro período negativo.
  4. As estimativas (vendas previstas, parcelas de contrato) continuam opcionais e marcadas.
- Critério de aceite: com 30 títulos a pagar de R$ 1.000 vencendo um por dia a partir de amanhã e saldo de R$ 10.000, a tela lista os 30 e o saldo projetado fica negativo a partir do 11º dia.
- Esforço: M — Confiança: confirmada no código

### FIN-03 — Fechamento de período trava o título pelo vencimento
- Severidade: P1
- Tipo: regra de negócio
- Onde: função `check_periodo_aberto_fn` (`supabase/migrations/20261207210000_check_periodo_aberto_notas_fiscais_company_id.sql`; definição lida no banco: usa `data_vencimento`); gatilhos `check_periodo_aberto_trigger_cp` e `_cr` (`BEFORE INSERT OR DELETE OR UPDATE`); `financeiro_baixar_titulos` (`20261213100000_financeiro_baixa_estorno_movimento_bancario.sql:236-252`); `fn_movimento_bancario_regras` (`20261213130000…:7-25`).
- Hoje: qualquer gravação em `contas_pagar`/`contas_receber` confere o período do mês do vencimento. Fechado novembro, uma conta vencida em novembro e ainda em aberto não pode ser paga em dezembro: o `UPDATE` da baixa esbarra em `PERIOD_CLOSED`. No sentido inverso, um título emitido num mês fechado com vencimento futuro é aceito. A regra do extrato (pela data do dinheiro) está correta, mas só olha períodos sem fazenda, enquanto a dos títulos aceita período por fazenda.
- Na fazenda: fechar o mês serve para congelar o que já aconteceu. Conta atrasada é justamente a que sobra de um mês fechado para pagar no seguinte.
- Correção: migration `20261218130000_periodo_fechado_por_competencia_e_caixa.sql`:
  1. Em `check_periodo_aberto_fn`, para títulos: se `current_setting('app.fin_baixa', true) = '1'` (baixa, estorno, compensação), devolver sem conferir; a data do dinheiro já é conferida no extrato.
  2. `INSERT` e `DELETE`: conferir o mês de competência `COALESCE(data_emissao, (created_at AT TIME ZONE 'America/Sao_Paulo')::date, CURRENT_DATE)`.
  3. `UPDATE`: conferir a competência só quando mudar `valor_total`, `data_emissao`, `categoria_id`, o parceiro ou `status` para `CANCELADO`. Mudança de vencimento, centro de custo, lote, forma de pagamento ou anexo não é barrada.
  4. Usar a mesma busca de período nas duas funções: primeiro o da fazenda, depois o geral (`ORDER BY fazenda_id NULLS LAST`).
- Critério de aceite: fechar o mês passado; pagar hoje um título vencido naquele mês funciona; alterar o valor de um título emitido naquele mês é recusado; lançar hoje um título com emissão naquele mês é recusado.
- Esforço: P — Confiança: confirmada no código (gatilho e função lidos no banco)

### FIN-04 — Não existe baixa parcial
- Severidade: P1
- Tipo: lacuna funcional
- Onde: `financeiro_baixar_titulos` (`20261213100000…:226-252`); restrições `contas_pagar_status_chk` e `contas_receber_status_chk` (`:41`, `:45`); `src/components/Modals/BatchLiquidationModal.tsx:109-137`.
- Hoje: o título só tem as situações `PENDENTE`, `PAGO`/`RECEBIDO` e `CANCELADO`. A baixa quita o valor inteiro, com juros e desconto apenas na baixa de um único título. Não há como registrar "recebi metade".
- Na fazenda: frigorífico paga em duas vezes, fornecedor aceita parte agora e parte no mês seguinte, cliente paga a menor. Hoje a saída é editar o valor do título e criar outro à mão, o que desfaz o vínculo com a nota.
- Correção:
  1. Migration `20261218140000_titulos_baixas_parciais.sql`: tabela `titulos_baixas (id, tenant_id, titulo_tipo, titulo_id, data, valor_principal, juros_multa, desconto, valor_movimento, conta_bancaria_id, movimento_id, tipo CHECK IN ('DINHEIRO','COMPENSACAO'), estornada boolean, estorno_motivo, created_by, created_at)`; leitura por `fn_pode_modulo('financeiro','read')`, escrita só por função.
  2. Colunas `valor_pago numeric(14,2) NOT NULL DEFAULT 0` em `contas_pagar` e `contas_receber` (principal quitado + desconto concedido). Saldo = `valor_total − valor_pago`.
  3. RPC `financeiro_baixar_parcial(p_tipo, p_id, p_conta, p_data, p_valor_principal, p_juros, p_desconto)`: valida `0 < principal + desconto <= saldo`; grava a baixa e o movimento (`principal + juros`); soma em `valor_pago`; saldo zero → `PAGO`/`RECEBIDO`, senão continua `PENDENTE`.
  4. `financeiro_baixar_titulos` passa a chamar a função acima com o saldo inteiro. `financeiro_estornar_baixa` estorna a última baixa não estornada (uma por vez).
  5. `financeiro_resumo_titulos`, `financeiro_aging`, `verificar_credito_cliente` e os handlers em `financeiroTitulos.ts`: usar o saldo no lugar de `valor_total` para o que está em aberto.
  6. `BatchLiquidationModal`: campo "Valor pago agora" (padrão = saldo) quando houver um só título; lista mostra "Parcial: R$ X de R$ Y".
- Critério de aceite: título de R$ 10.000; baixar R$ 4.000 → saldo R$ 6.000, em aberto, extrato −4.000; baixar R$ 6.000 → pago; estornar duas vezes devolve ao estado inicial com quatro movimentos no extrato.
- Esforço: G — Confiança: confirmada no código
- **Implementado (desenho híbrido, migration `20261218140000_titulos_baixas_parciais.sql`):** `titulos_baixas` + `valor_pago` + `financeiro_baixar_parcial`; `financeiro_baixar_titulos` passa a chamá-la com o saldo inteiro; `financeiro_estornar_baixa(p_tipo,p_id,p_motivo,p_baixa=null)` desfaz uma baixa em dinheiro por vez. **Divergência do texto:** `valor_total` continua sendo o SALDO enquanto o título está pendente (convenção lida por ~10 funções SQL e ~25 arquivos do front); `valor_original` é o valor cheio; `valor_pago` = principal + desconto + compensado. Título pago volta a ter `valor_total` = valor cheio. Item 5 (leitores) ficou intacto por isso; só `financeiro_custo_por_lote` mudou. `BatchLiquidationModal` tem "Valor pago agora"; as tabelas mostram "Parcial: R$ X de R$ Y" e o botão de estorno da última baixa parcial.

### FIN-05 — Compensar adiantamento reescreve o valor do título
- Severidade: P1
- Tipo: regra de negócio
- Onde: `compensar_adiantamento` (`20261214170000…:255-272`); efeitos em `src/hooks/report-handlers/financeiroDre.ts:63`, `src/pages/Sales/ClientManagement.tsx:197-203` e `lcdprImportacao.ts:164-166` (opção `TITULO`).
- Hoje: compensação parcial faz `valor_total = valor_total − compensado`. A compensação que quita grava `valor_total = valor desta compensação`. Um título de R$ 100 compensado em R$ 60 e depois em R$ 40 termina "recebido" com `valor_total = 40`. O valor original não fica em lugar nenhum da linha.
- Na fazenda: o título deixa de bater com a nota. O DRE, que soma `valor_total` pela emissão, e o faturamento por cliente perdem a parte compensada: a venda de R$ 100 aparece como R$ 40.
- Correção (junto com FIN-04):
  1. A compensação vira uma linha em `titulos_baixas` com `tipo='COMPENSACAO'`, sem conta e sem movimento, somando em `valor_pago`. `valor_total` não é mais alterado.
  2. `estornar_compensacao` marca a baixa como estornada e subtrai de `valor_pago`.
  3. Reparo dos dados: para cada título com compensação não estornada, somar de volta ao `valor_total` as compensações parciais; nos quitados por compensação, `valor_total` = soma de todas as compensações mais o que foi baixado em dinheiro. Rodar primeiro como `SELECT` de conferência.
  4. LCDPR: continua ignorando a parte compensada (sem dinheiro), agora lendo o tipo da baixa em vez de `valor_baixado = 0`.
- Critério de aceite: título de R$ 100; compensar R$ 60 e depois R$ 40 → `valor_total` continua 100, situação recebido, DRE mostra receita de 100.
- Esforço: M — Confiança: confirmada no código
- **Implementado junto com FIN-04:** compensação é linha `tipo='COMPENSACAO'` do livro (sem conta e sem movimento) e soma em `valor_pago`; `estornar_compensacao` marca a linha e recalcula; reparo dos dados feito na migration (quitado por compensação passa a ter `valor_total` = valor cheio, como pede o critério: 60 + 40 num título de 100 → recebido, `valor_total` 100, DRE 100). Em título ainda aberto, `valor_total` é o saldo (divergência acima). LCDPR segue ignorando compensação porque `valor_baixado` agora é só o dinheiro do livro.

### FIN-06 — A conciliação só casa o extrato com título em aberto
- Severidade: P1
- Tipo: integração
- Onde: `financeiro_conciliar_linha` (`20261213110000_financeiro_conciliacao_extrato_importado.sql:99-120`); `src/pages/Finance/BankReconciliation.tsx:137-150` (carrega só títulos `PENDENTE`) e `:243-268`.
- Hoje: conciliar uma linha do extrato é baixar um título pendente. Se a conta já foi paga pelo botão Liquidar, a linha do banco não encontra par: sobra ignorar ou lançar de novo, o que duplica. Transferência, adiantamento, liberação de crédito e ajuste também não podem ser casados. O casamento é sempre uma linha para um título.
- Na fazenda: o uso normal num escritório pequeno é pagar durante o mês e conferir com o extrato no fim. Assim todas as linhas ficam "pendentes" e a conciliação não cumpre a função de dizer o que falta.
- Correção:
  1. Migration: `extrato_linhas.status` aceita `CONCILIADA` com `movimento_id` preenchido e sem título criado; índice único em `extrato_linhas(movimento_id)` onde não nulo.
  2. RPC `financeiro_conciliar_linha_movimento(p_linha, p_movimento)`: mesma conta, mesmo sinal (crédito para valor positivo), `abs(valor)` igual, movimento sem estorno e sem outra linha; só vincula, não mexe em saldo.
  3. `BankReconciliation.tsx`: carregar também os movimentos da conta ainda sem linha (de 10 dias antes da linha mais antiga até a mais recente). Sugestão em duas etapas: primeiro movimento com mesmo valor e data a até 3 dias; depois título em aberto, como hoje.
  4. Rodapé: saldo do extrato importado x saldo do sistema na data, diferença, e a lista "no sistema e não no banco".
  5. Segunda fase: uma linha para vários títulos (depósito único de vários recebíveis), por tabela de vínculo.
- Critério de aceite: pagar um título de R$ 500 pelo Liquidar; importar OFX com débito de R$ 500 no dia seguinte → sugestão "já lançado"; confirmar não altera o saldo e a linha fica conciliada.
- Esforço: M — Confiança: confirmada no código

### FIN-07 — A alçada do contas a pagar é pulada por vários caminhos
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/pages/Finance/AccountsPayable/usePaymentMutation.ts:23-45`; `src/pages/Finance/titulos.ts:179-225`; `src/pages/Finance/CashFlow.tsx:286-316`; `financeiro_conciliar_linha_nova` (`20261213110000…:166-176`); gatilho `fn_conta_pagar_exige_aprovacao` (`20261213500000_aprovacao_segregacao_baixa_e_fazenda_car.sql:40-60`).
- Hoje: quem coloca o título na fila de aprovação é o navegador, depois de gravar, e só na tela Contas a Pagar. O servidor apenas impede a baixa se existir item pendente ou rejeitado na fila. Ficam de fora: lançamento pelo Fluxo de Caixa; "lançar direto" da conciliação; parcelado (só a primeira parcela entra); lançamento marcado "já pago" (a baixa acontece antes de o item entrar na fila); títulos de nota de entrada, frota e financiamento.
- Na fazenda: alçada que depende da tela usada não é controle. Quem quiser pagar sem aprovação lança pelo Fluxo de Caixa.
- Correção:
  1. Gatilho `AFTER INSERT` em `contas_pagar` (`SECURITY DEFINER`): buscar `approval_rules` ativas do módulo "Contas a Pagar" em que `min_amount <= valor_total` e (`max_amount` nulo ou `>= valor_total`); se houver, inserir em `approval_queue` com `reference_table='contas_pagar'`, `reference_id`, valor, descrição e o e-mail de quem lançou.
  2. Títulos com origem em documento que já passou por aprovação (pedido de compra aprovado) não entram: pular quando `nota_entrada_id` ou `compra_id` estiverem preenchidos. Confirmar com o dono se frota e financiamento entram.
  3. Remover `submitForApproval` de `usePaymentMutation.ts`.
  4. Em `salvarTitulo`, a baixa imediata passa a ser recusada pelo gatilho existente quando o título caiu na fila: mostrar "lançado; aguarda aprovação para registrar o pagamento".
- Critério de aceite: com regra de R$ 5.000, lançar R$ 8.000 pelo Fluxo de Caixa, pelo parcelado (2 × R$ 8.000) e como "já pago": todos aparecem na Central e nenhum é baixado antes da aprovação.
- Esforço: M — Confiança: confirmada no código

### FIN-08 — Títulos vindos de outros módulos chegam sem categoria, emissão e documento
- Severidade: P1
- Tipo: integração
- Onde: nota de entrada: `20261214200000_nota_entrada_titulos_com_privilegio_elevado.sql:25-31`; nota de saída: `20261212140000…:288-293`; romaneio: `20261210140000_romaneio_acerto_de_venda.sql:286-292`; compra de animais: `20261210150000_compra_entrada_idade_pasto_mortes_e_categoria.sql:391-399`. Consumidores: `financeiroDre.ts:44-47` e `:67`; `lcdprImportacao.ts:187`, `:191`; `financeiro_livro_caixa` (`20261213150000…:303-305`).
- Hoje: cada origem cria o título uma única vez (não achei duplicidade), mas incompleto:

  | Origem | categoria | emissão | documento | centro de custo | lote |
  |---|---|---|---|---|---|
  | Nota de entrada | não | não | não | sim | não |
  | Nota de saída | não | não | não | não | não |
  | Romaneio (acerto) | sim | não | não | não | não |
  | Compra de animais | sim | não | não | não | não |
  | Frota (OS, posto) | sim | — | — | sim | — |
  | Financiamento | sim | não | não | fixo "administrativo" | não |

  No DRE esses títulos caem em "Sem categoria" e a competência vira a data de criação do registro. No LCDPR a natureza cai no padrão (01 ou 29) e o número do documento sai vazio. No livro caixa as colunas ficam em branco.
- Na fazenda: a compra de ração aparece como "Sem categoria" e a venda de gado é lançada no dia em que alguém digitou o acerto.
- Correção (uma migration por origem, mesmo padrão):
  1. Nota de entrada: `categoria_id` pela categoria financeira do item de maior valor (ou parâmetro `p_categoria`; se nulo, `fn_categoria_financeira(tenant,'Insumos Agrícolas',…)` — confirmar o padrão com o dono), `data_emissao` = emissão da nota, `documento` = número e série.
  2. Nota de saída: `categoria_id = fn_categoria_financeira(tenant,'Receita Operacional',…)` (ou a do produto), `data_emissao` = emissão da nota, `documento` = número da nota.
  3. Romaneio: `data_emissao = acerto_data`, `documento` = código do romaneio (e a GTA no texto), `centro_custo = 'bovinocultura'`; `lote_id` quando todos os animais embarcados forem do mesmo lote, senão ratear em `titulos_rateio_lotes` pela contagem de cabeças por lote.
  4. Compra de animais: `data_emissao` = data da compra, `documento` = nota ou GTA, `centro_custo = 'bovinocultura'`, `lote_id` = lote de destino.
  5. Um `UPDATE` de preenchimento para os títulos já existentes, a partir das tabelas de origem.
  6. Aviso no DRE e no LCDPR: "N títulos sem categoria", com link para a lista filtrada.
- Critério de aceite: lançar uma nota de entrada de ração e um acerto de romaneio; no DRE do mês aparecem nas categorias corretas e na data de emissão; no livro caixa saem com documento.
- Esforço: M — Confiança: confirmada no código

### FIN-09 — Título de origem pode ser editado ou apagado no Financeiro sem a origem saber
- Severidade: P1
- Tipo: integração
- Onde: `src/pages/Finance/AccountsPayable/AccountsTable.tsx:254-300`; `src/pages/Finance/AccountsReceivable.tsx:717-727`; `usePaymentMutation.ts:62-80`; gatilhos de `contas_pagar` e `contas_receber` lidos no banco (nenhum protege a origem); chaves `contas_receber.romaneio_id` e `nota_saida_id` com `ON DELETE SET NULL`.
- Hoje: qualquer título em aberto tem "Editar" e "Excluir", inclusive os do romaneio, de notas, de compra de animais e de financiamento. Dá para mudar o valor do recebível do acerto ou apagar a conta de uma nota de entrada; a origem continua mostrando o valor antigo. Só a Frota confere (gatilhos `tg_*_confere_titulo`). A baixa não volta para a origem: romaneio, nota e pedido não mostram "recebido".
- Na fazenda: o valor do acerto do frigorífico e o do título têm de ser o mesmo; a correção se faz no acerto.
- Correção:
  1. Gatilho `BEFORE UPDATE OR DELETE` em `contas_pagar` e `contas_receber`: quando `nota_entrada_id`, `compra_id`, `romaneio_id`, `nota_saida_id` ou `financiamento_id` não for nulo e `current_setting('app.origem_titulo', true) <> '1'`, recusar o `DELETE` e a mudança de `valor_total` ou do parceiro ("Este título veio de <origem>: altere por lá"). Vencimento, categoria, centro de custo, lote e forma de pagamento continuam livres. Não barrar quando `app.fin_baixa = '1'`.
  2. As funções de origem (acerto do romaneio, cancelamento de nota, estorno de nota de entrada, compensação) passam a ligar `app.origem_titulo` antes de mexer no título.
  3. Tela: para título de origem, esconder "Excluir", travar o campo valor e mostrar "Abrir origem" (o texto de `origemDoTitulo` em `titulos.ts:273-297` já existe).
  4. Retorno da baixa: visões `vw_nota_saida_recebimento`, `vw_romaneio_recebimento` e `vw_nota_entrada_pagamento` (total, pago, em aberto) e selo "Recebido" / "Parcial" / "Em aberto" nas listas de notas, romaneios e notas de entrada.
- Critério de aceite: tentar excluir no Contas a Receber o título de um romaneio → recusado com a mensagem; refazer o acerto altera o valor do título; a lista de notas mostra "Recebido" após a baixa.
- Esforço: M — Confiança: confirmada no código

### FIN-10 — Custo por lote divide pelas cabeças de hoje e não existe custo por arroba produzida
- Severidade: P1
- Tipo: regra de negócio
- Onde: `financeiro_custo_por_lote` (`20261213150000…:205-251`); `src/pages/Finance/components/CustoPorLote.tsx`; cartão "Custo p/ @ Produzida" do painel com "Disponível em breve" (`ExecutiveDashboard.tsx:546-557`); relatório de id 8 (ver REL-01).
- Hoje: soma títulos com `lote_id` ou rateio e divide pelo número de animais ativos no lote hoje. Não entram a compra dos animais (título sem lote), a nutrição e a sanidade consumidas do estoque, nem o rateio de maquinário (que existe em outra visão). Lote vendido tem zero cabeças e o custo por cabeça some. A outra conta de resultado (`margem_romaneio`) usa base diferente e as duas não fecham.
- Na fazenda: o número que orienta a venda é o custo da arroba produzida. Custo por cabeça sobre o rebanho de hoje sobe quando se vende metade do lote, sem que nada tenha ficado mais caro.
- Correção:
  1. RPC `custo_lote_periodo(p_lote, p_inicio, p_fim)` com uma só base gerencial: (a) aquisição: `animais.valor_compra` dos animais que passaram pelo lote; (b) nutrição: saídas de estoque com `lote_pecuario_id`; (c) sanidade: custo por animal e por lote, como em `margem_romaneio`; (d) maquinário e frete: `vw_frota_rateio`; (e) despesas diretas e rateadas: títulos com `lote_id` ou `titulos_rateio_lotes`, pela competência. Para não contar duas vezes, excluir de (e) os títulos de origem que já viraram estoque ou aquisição (`nota_entrada_id` ou `compra_id` preenchidos).
  2. Denominadores: cabeças-dia do período (por `historico_movimentacao_animal`) e arrobas produzidas = `Σ (peso final − peso inicial) × rendimento ÷ 100 ÷ 15`, onde peso final é o de saída ou a última pesagem no período, peso inicial o de entrada ou a primeira pesagem, e o rendimento é `fazendas.rendimento_carcaca` (o mesmo campo que `financeiro_projecao_vendas` usa; @ = 15 kg de carcaça, convenção do projeto).
  3. Saídas: custo total, custo por cabeça-dia, custo por arroba produzida, receita (acertos dos animais do lote) e margem; lista de animais sem peso inicial ou final, para a conta não sair calada.
  4. `CustoPorLote.tsx`, `margem_romaneio` e o cartão do painel passam a ler essa função.
- Critério de aceite: lote com 2 animais, entrada a 300 kg, última pesagem a 450 kg, rendimento 52% → 10,4 @ produzidas; custos somados de R$ 2.080 → R$ 200 por arroba; vender um animal não altera o custo por arroba do período.
- Esforço: G — Confiança: confirmada no código

### FIN-11 — Crédito rural só com parcelas mensais, sem carência, garantias, edição ou cancelamento
- Severidade: P1
- Tipo: lacuna funcional
- Onde: `financeiro_contratar_financiamento` (`20261213120000_financeiro_regras_de_fazenda.sql:171-263`; vencimentos em `:247`, capitalização em `:219-221`, liberação em `:253-260`); `src/pages/Finance/CreditoRural.tsx` (única ação: novo contrato, `:170` e `:275-276`); `financeiroDre.ts:56-58`.
- Hoje: gera parcelas pelo sistema SAC, PRICE ou parcela única, sempre de mês em mês. A carência é só a distância entre contratação e primeiro vencimento, com juros capitalizados. A parcela é um título único (juros e amortização juntos): o DRE descarta a parcela inteira e o LCDPR a importa inteira. A liberação entra no extrato como "AJUSTE". Não há garantias, número da cédula, linha, finalidade nem banco estruturado. Não se edita, cancela nem liquida antes; a tabela não tem escrita fora da função.
- Na fazenda: custeio pecuário costuma vencer em parcela única ou anual, e investimento em parcelas anuais ou semestrais com carência. Um contrato digitado errado não tem conserto. Juro é despesa; amortização não é.
- Correção:
  1. Migration em `financiamentos`: `periodicidade text CHECK IN ('MENSAL','TRIMESTRAL','SEMESTRAL','ANUAL','UNICA') DEFAULT 'MENSAL'`, `carencia_meses int DEFAULT 0`, `juros_carencia text CHECK IN ('CAPITALIZA','PAGA') DEFAULT 'CAPITALIZA'`, `numero_cedula text`, `linha_credito text`, `finalidade text`, `garantias text`, `status text CHECK IN ('ATIVO','LIQUIDADO','CANCELADO') DEFAULT 'ATIVO'`. Em `contas_pagar`: `valor_juros numeric(14,2)` e `valor_amortizacao numeric(14,2)`.
  2. Função: intervalo entre parcelas pela periodicidade (1, 3, 6 ou 12 meses) e taxa do período `(1 + taxa_ano/100)^(meses/12) − 1`; na carência com `PAGA`, gerar títulos só de juros; gravar juros e amortização de cada parcela.
  3. Liberação no extrato com origem própria "FINANCIAMENTO" (acrescentar à lista de FIN-01), ligada ao contrato.
  4. RPCs `financeiro_cancelar_financiamento(id, motivo)` (só sem parcela paga: cancela as parcelas e estorna a liberação) e `financeiro_liquidar_financiamento(id, data, valor, conta)` (cancela as parcelas futuras e baixa o valor negociado).
  5. DRE: lançar `valor_juros` das parcelas na categoria "Juros e Encargos Financeiros" pela competência do vencimento; a amortização continua fora.
  6. LCDPR: como tratar liberação, juros e amortização é decisão do contador (acrescentar à lista de `docs/pergunta-contador-barter-lcdpr.md`); até lá, não importar a amortização por padrão e mostrar o aviso.
  7. `CreditoRural.tsx`: campos novos, saldo devedor por contrato, botões Cancelar e Liquidar com confirmação.
- Critério de aceite: custeio de R$ 100.000 a 12% ao ano, parcela única em 12 meses → um título de R$ 112.000 (juros 12.000, amortização 100.000); investimento em 5 parcelas anuais pelo SAC com 12 meses de carência → 5 títulos, um por ano; cancelar um contrato sem parcela paga desfaz a liberação no extrato.
- Esforço: G — Confiança: confirmada no código

### FIN-12 — O LCDPR é uma cópia que não acompanha estorno, sem número de documento, e nunca foi validado
- Severidade: P1
- Tipo: integração
- Onde: `src/pages/Finance/LCDPR/utils/lcdprImportacao.ts:141-145` (pula o que já foi importado), `:191` (`num_documento: null`), `:195` (`tipo_documento: 6` para tudo); `LCDPRPage.tsx:409-440` e `:514-534`; avisos de pré-visualização em `:769`, `:1166`, `:1267`; `docs/conformidade-lgpd-lcdpr-sisbov.md` seção 7.1.
- Hoje: "Importar do Financeiro" copia as baixas do ano para `lcdpr_lancamentos`. Se depois a baixa é estornada, o título cancelado ou a data corrigida, o lançamento copiado fica como estava; a reimportação o pula por já existir. Todos os lançamentos saem sem número de documento e com o mesmo tipo. Título sem categoria (FIN-08) sai com a natureza padrão. O arquivo é corretamente rotulado como pré-visualização, mas nunca passou pelo validador da Receita.
- Na fazenda: o livro caixa é declaração fiscal. Um recebimento estornado que continua no livro é receita a mais.
- Correção:
  1. Na importação, comparar cada lançamento de origem `CONTAS_RECEBER`, `CONTAS_PAGAR` ou `ADIANTAMENTO` com a origem atual e classificar em: novo; igual; divergente (data, valor ou conta mudou); órfão (título não está mais baixado, ou adiantamento cancelado). Mostrar o resumo e oferecer "Sincronizar": apagar órfãos, regravar divergentes, inserir novos. Lançamentos manuais não são tocados.
  2. `num_documento` = `documento` do título (preenchido por FIN-08 e VEN-12). `tipo_documento` conforme a origem, usando a tabela de tipos do leiaute oficial — conferir os códigos no leiaute 1.3 antes de fixar o mapa.
  3. Faixa na aba "Gerar" com as contagens: sem categoria, sem participante, sem documento.
  4. Validar um arquivo real no validador oficial com o contador e registrar o resultado no documento de conformidade; só então retirar o rótulo.
  5. Pendências do contador: barter (pergunta já redigida), parcela de financiamento (FIN-11), adiantamentos.
- Critério de aceite: importar; estornar uma baixa; importar de novo → a tela mostra "1 lançamento sem baixa correspondente" e, ao sincronizar, ele sai.
- Esforço: M — Confiança: confirmada no código

### FIN-13 — Qualquer usuário do tenant lê títulos, saldos bancários e notas; relatórios e painel sem guarda
- Severidade: P1
- Tipo: SaaS
- Onde: políticas lidas no banco: `contas_pagar_select`, `contas_receber_select`, `contas_bancarias_select`, `lcdpr_lancamentos_select`, `notas_saida_select`, `contratos_select`, `pedidos_venda_select` (todas só `tenant_id = get_auth_tenant()`); `src/App.tsx:407-441` (rotas `relatorios` e `painel` sem `PermissionGuard`); `src/pages/Reports/Reports.tsx:598-624` (filtra por plano, não por perfil); `calculate_cash_flow_summary` e `calculate_ebitda` (`20261213100000…:437-474`, `SECURITY DEFINER` que conferem só o tenant).
- Hoje: a escrita exige permissão do módulo; a leitura, só pertencer ao tenant. Um usuário com perfil apenas de Bovinocultura abre `/relatorios` e vê Fluxo de Caixa, DRE e contas a pagar; abre `/painel` e vê o saldo bancário. Também não há isolamento de leitura por fazenda: quem é restrito a uma fazenda lê os títulos das outras pela API.
- Na fazenda: o peão não deve ver o saldo do patrão. Num SaaS, perfil que não restringe leitura não é perfil.
- Correção:
  1. Migration `20261218150000_leitura_exige_permissao_do_modulo.sql`: políticas de `SELECT` com `fn_pode_modulo('financeiro','read')` em `contas_pagar`, `contas_receber`, `contas_bancarias`, `lcdpr_lancamentos`, `lcdpr_terceiros`; com `fn_pode_modulo('comercial','read')` em `notas_saida`, `notas_saida_itens`, `contratos`, `pedidos_venda`, `pedidos_venda_itens`.
  2. Antes de aplicar, listar as funções `SECURITY INVOKER` de outros módulos que leem essas tabelas e torná-las `DEFINER` com conferência própria (conhecidas: `verificar_credito_cliente`, `registrar_nota_saida`, `criar_pedido_venda`, `atualizar_pedido_venda`, o acerto do romaneio, `fn_frota_documento_confere_titulo`, as funções de nota de entrada). Testar cada uma com perfil sem Financeiro, em transação revertida.
  3. `calculate_cash_flow_summary`, `calculate_ebitda` e `get_banking_consolidated_balance`: exigir `fn_pode_modulo('financeiro','read')`.
  4. `App.tsx`: envolver `relatorios` e `painel` em guarda; em `Reports.tsx`, filtrar o catálogo também por `can()` (finanças → `financeiro`, vendas → `comercial`, frota → `frota`, e assim por diante).
  5. `/painel`: esconder os cartões financeiros de quem não tem `financeiro`.
  6. Decisão do dono: restringir leitura por fazenda quando o usuário tiver lista de fazendas permitidas.
- Critério de aceite: usuário com perfil só de Bovinocultura: `select` em `contas_pagar` pela API devolve zero linhas; o catálogo não mostra os relatórios financeiros; o painel não mostra saldo; lançar pesagem e romaneio continua funcionando.
- Esforço: M — Confiança: confirmada no código e no banco

### FIN-14 — Rateio entre lotes só por percentual digitado
- Severidade: P2
- Tipo: regra de negócio
- Onde: `financeiro_ratear_titulo` (`20261213150000…:158-202`); `src/pages/Finance/components/RatearLotesPanel.tsx`.
- Hoje: o usuário escolhe os lotes e digita percentuais que somem 100.
- Na fazenda: despesa indireta (sal, mão de obra, energia, arrendamento) se rateia por critério: cabeça-dia no mês, peso ou área ocupada. Digitado, ninguém faz todo mês.
- Correção: botão "Sugerir por…" em `RatearLotesPanel.tsx`, com a RPC `financeiro_sugerir_rateio(p_fazenda, p_inicio, p_fim, p_criterio)` devolvendo lote e percentual:
  - `CABECA_DIA`: cabeças-dia de cada lote no mês de competência do título ÷ total (por `historico_movimentacao_animal`; reaproveitar `vw_frota_estadias_lote`, que já calcula permanência).
  - `PESO`: soma de `peso_atual` dos animais ativos de cada lote ÷ total.
  - `AREA`: área dos pastos ocupados por cada lote ÷ total.
  - `CABECAS`: contagem atual.
  Arredondar para 3 casas e jogar a diferença no maior lote. Guardar o critério usado em `titulos_rateio_lotes.criterio`.
- Critério de aceite: dois lotes com 30 e 10 cabeças o mês inteiro → sugestão por cabeça-dia de 75% e 25%.
- Esforço: M — Confiança: confirmada no código

### FIN-15 — Centro de custo é uma lista fixa de cinco textos
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/pages/Finance/titulos.ts:13-19`; colunas `contas_pagar.centro_custo` e `contas_receber.centro_custo` (texto livre; a Frota grava "Frota: <máquina>").
- Hoje: cinco opções fixas no código (bovinocultura, lavoura, frota, infra, administrativo), sem cadastro, sem hierarquia e sem ligação com fazenda, pasto ou máquina.
- Na fazenda: quem tem duas fazendas ou duas atividades precisa do resultado por unidade e por atividade.
- Correção:
  1. Tabela `centros_custo (id, tenant_id, nome, tipo CHECK IN ('FAZENDA','ATIVIDADE','LOTE','PASTO','MAQUINA','ADMINISTRATIVO'), ref_id uuid, pai_id uuid, ativo boolean)`, com as políticas padrão.
  2. Carga inicial por tenant: os cinco centros atuais como `ATIVIDADE`, mais um por fazenda.
  3. `centro_custo_id uuid` nos dois títulos; preencher a partir do texto atual (o que começa com "Frota:" liga à máquina); manter o texto por compatibilidade.
  4. `TransactionForm`: seletor pesquisável com "criar novo". DRE: quebra por centro de custo.
- Critério de aceite: criar o centro "Fazenda Santa Clara › Cria"; lançar despesa nele; o DRE filtrado por esse centro mostra só ela.
- Esforço: M — Confiança: confirmada no código

### FIN-16 — Estorno de baixa e de transferência sempre com a data de hoje
- Severidade: P2
- Tipo: regra de negócio
- Onde: `financeiro_estornar_baixa` (`20261213100000…:313-316`); `financeiro_estornar_transferencia` (`20261213150000…:122-124`); `cancelar_adiantamento` (`20261214170000…:193-195`).
- Hoje: o movimento de estorno é datado de hoje, seja qual for a data do original.
- Na fazenda: para desfazer um pagamento real, a data de hoje está certa. Para corrigir um erro de digitação (baixei na conta errada), o extrato fica com um pagamento num mês e a devolução em outro, e os dois meses saem errados no livro caixa.
- Correção: parâmetro opcional `p_data_estorno date` nas três funções; padrão hoje; aceitar a data do movimento original quando o período dela estiver aberto. No `EstornoBaixaModal`, a opção "Foi erro de lançamento: desfazer na data original" (desabilitada, com explicação, quando o mês original estiver fechado).
- Critério de aceite: baixa lançada no dia 28 do mês passado (aberto), estornada hoje com a opção marcada → o extrato do mês passado termina com saldo igual ao de antes da baixa.
- Esforço: P — Confiança: confirmada no código

### FIN-17 — Indicadores somados no navegador podem truncar sem aviso
- Severidade: P2
- Tipo: defeito
- Onde: `src/hooks/report-handlers/financeiro.ts:363-374` (`financeOverview`, sem limite nem paginação); `financeiroDre.ts:138-149` (`.limit(20000)`); `src/pages/Sales/ClientManagement.tsx:173-177` (`.limit(10000)`); `src/pages/Sales/SalesDashboard.tsx:110-114`.
- Hoje: resultado de 90 dias, fôlego, liquidez, DRE e faturamento por cliente são calculados no navegador sobre todas as linhas da tabela. A API do Supabase devolve no máximo o limite de linhas configurado no projeto, mesmo quando se pede mais (o `supabase/config.toml` não define `max_rows`; o valor do projeto hospedado não foi conferido).
- Na fazenda: passou do limite de títulos, o DRE e os indicadores encolhem sem aviso algum.
- Correção: levar as somas para o servidor: `financeiro_dre(p_inicio, p_fim, p_fazenda, p_regime)` (ver REL-02), `financeiro_indicadores(p_fazenda)` (em aberto, vencido, realizado em 90 dias, saldo) e `vendas_carteira_clientes()` (faturado, em aberto e maior atraso por cliente). Os handlers passam a chamar essas funções.
- Critério de aceite: com 1.500 títulos de teste num tenant descartável, o total do DRE é igual a `SELECT sum(valor_total)` com os mesmos filtros.
- Esforço: M — Confiança: suspeita (depende do limite de linhas configurado no projeto)

### FIN-18 — Sem cobrança nem pagamento eletrônico e sem saída para a contabilidade
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `titulos.ts:21-28` (forma de pagamento é só um rótulo); não há em `src/` nem em `supabase/functions` emissão de boleto, cobrança PIX, DDA, remessa/retorno CNAB, Open Finance nem exportação contábil.
- Hoje: "Boleto" e "PIX" são texto. A conciliação depende de baixar o extrato no banco e importar o arquivo. Não há lançamento contábil nem arquivo para o sistema do contador além do livro caixa em planilha e do LCDPR em pré-visualização.
- Na fazenda: para o produtor pessoa física o que pesa é pagar e conciliar rápido e entregar o livro caixa. Para a pessoa jurídica, o contador pede os lançamentos.
- Correção (em fases; cada uma é decisão de produto e de custo):
  1. Sem custo: ler a linha digitável ou código de barras do boleto no lançamento (preenche valor e vencimento) e gerar o "copia e cola" do PIX a partir de `parceiros.chave_pix`, já no cadastro.
  2. Exportar a lista de pagamentos do dia para pagar no banco, com marcação "enviado ao banco".
  3. Remessa e retorno CNAB 240 de pagamentos, banco a banco.
  4. Exportação contábil em planilha no leiaute do contador (data, débito, crédito, histórico, valor), usando as contas contábeis de `tenant_config_fiscal`.
  5. Boleto ou PIX de cobrança por provedor e Open Finance para extrato automático: só com provedor definido.
- Critério de aceite (fases 1 e 2): colar uma linha digitável preenche valor e vencimento; "Exportar pagamentos de hoje" gera planilha com favorecido, documento, banco, PIX e valor.
- Esforço: G — Confiança: confirmada no código

### FIN-19 — Acabamentos do Financeiro
- Severidade: P3
- Tipo: usabilidade
- Onde e correção:
  1. `src/pages/Finance/AccountsPayable/index.tsx:396-401` (e o equivalente em `AccountsReceivable.tsx`): o calendário recebe só a página aberta (25 títulos). Buscar os títulos do mês exibido no próprio `FinancialCalendarModal`.
  2. `src/pages/Finance/BankAccounts.tsx:355-392`: conta bancária não pode ser desativada e o saldo inicial é datado de hoje. Acrescentar `contas_bancarias.ativa boolean DEFAULT true` e o campo "Saldo em (data)" passado para o movimento de saldo inicial; esconder as inativas dos seletores.
  3. `src/hooks/report-handlers/financeiro.ts:323-332`: cartão "Bancos Conectados — Sincronizado" sugere integração bancária que não existe. Trocar por "Contas cadastradas".
  4. `financeiro.ts:494-547`: "Runway", "Índice de Liquidez — Meta > 1.50", `healthScore`. Trocar por linguagem de escritório: "Dá para pagar as contas por N meses" e "A receber + saldo ÷ a pagar", sem meta fixa no código.
  5. `src/pages/Finance/LCDPR/LCDPRPage.tsx:776-781`, `:965`, `:982`: botões de escrita aparecem para perfil só-leitura (o servidor recusa). Esconder com `can('financeiro','write')`.
  6. `src/pages/Finance/CashFlow.tsx:78-95`: `insertTransactionMutation` é código morto que insere direto em tabela; remover.
- Critério de aceite: cada item verificado na tela correspondente.
- Esforço: P — Confiança: confirmada no código

### REL-01 — Metade do catálogo de relatórios abre algo diferente do que o título promete
- Severidade: P1
- Tipo: defeito
- Onde: `src/pages/Reports/Reports.tsx:129-514`; `src/hooks/report-handlers/index.ts:54-86`.
- Hoje:

  | Id | Título no catálogo | O que abre de fato |
  |---|---|---|
  | 2 | Heatmap de Ocupação de Pasto | lista de pastos |
  | 5 | Projeção de Abate (Predição) — "baseada em IA" | lista do confinamento |
  | 7 | Balanço Patrimonial Agro | lista de contas bancárias |
  | 8 | Custo p/ @ Produzida | lista de contas a pagar |
  | 9 | Fluxo de Caixa Projetado | lista de contas a receber |
  | 13 e 15 | Giro de Estoque / Acuracidade de Inventário | a mesma lista de estoque |
  | 14 | ABC de Compras Agro | lista de pedidos de compra |
  | 16 e 17 | Ticket Médio de Venda / Pipeline de Contratos Futuros | a mesma lista de pedidos de venda |
  | 19 e 26 | KPIs de Sustentabilidade / Balanço de Carbono (ESG) | lista de perfis de usuário |
  | 20 e 25 | Consolidado de Unidades / Benchmarking | visão geral da administração |
  | 23 e 28 | Sensibilidade (@ x Dólar) / Variância (Plano x Real) | o mesmo fluxo de caixa do id 6 |
  | 24 | IPB (Índice de Produtividade Biológica) | o mesmo relatório de GMD do id 1 |
  | 27 | Conformidade Socioambiental | log de auditoria |

  Todos têm `integrity: 100` fixo e etiquetas como "Fiscal" e "Auditoria".
- Na fazenda: o dono abre "Custo por arroba produzida" e recebe a lista de boletos. Num produto à venda, isso vira reclamação na primeira demonstração.
- Correção:
  1. Imediato: em `Reports.tsx`, deixar só os relatórios cujo conteúdo corresponde ao título, renomeados para o que são: 1 "Ganho de peso (GMD)", 3 "Inventário do rebanho", 4 "Sanidade", 6 "Fluxo de caixa", 31 "DRE gerencial", 10 "Custo da frota", 11 "Consumo de diesel", 12 "Plano de manutenção", 13 "Posição de estoque", 14 "Pedidos de compra", 16 "Pedidos de venda", 18 "Log de auditoria", 29 e 30, mais "Pastos", "Confinamento", "Contas a pagar", "Contas a receber" e "Contas bancárias" com esses nomes. Retirar 7, 8, 9, 15, 17, 19, 20, 21–28 até existirem.
  2. Retirar `integrity` e `complexity` (e os filtros correspondentes do `ReportFilterModal`).
  3. Em `index.ts`, apagar os apelidos numéricos que apontam para handler alheio, para que id sem relatório caia em "não encontrado".
  4. Os relatórios de verdade entram pela ordem de REL-05.
- Critério de aceite: nenhum cartão abre conteúdo diferente do título; a contagem por categoria bate com a lista.
- Esforço: P — Confiança: confirmada no código

### REL-02 — DRE gerencial com período fixo, "receita bruta" que é líquida e sem custo do gado vendido
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/hooks/report-handlers/financeiroDre.ts:44-47`, `:56-58`, `:63-67`, `:128-130`; título do romaneio pelo líquido em `20261210140000_romaneio_acerto_de_venda.sql:234` e `:286-292`.
- Hoje: soma títulos por categoria, pela data de emissão (ou de criação), sempre de 1º de janeiro até hoje, sem escolha de período, sem comparação entre meses e sem quebra por fazenda, lote ou centro de custo. O título do romaneio é o valor líquido (bruto + bonificações − descontos − Funrural), mas a linha se chama "RECEITA BRUTA"; Funrural e descontos do frigorífico não aparecem em lugar nenhum. A compra de gado entra inteira como despesa do mês da compra. Parcelas de financiamento ficam todas fora, inclusive os juros. Depende ainda de FIN-05 (valor do título alterado por compensação), FIN-08 (sem categoria) e FIN-17 (truncamento).
- Na fazenda: na recria e engorda, o mês da compra da boiada "dá prejuízo" e o mês da venda "dá lucro" que não é lucro. O que o produtor precisa é da margem da venda (receita menos custo do animal vendido) e das despesas do período.
- Correção: RPC `financeiro_dre(p_inicio date, p_fim date, p_fazenda uuid, p_regime text)` com `p_regime` em (`COMPETENCIA`, `CAIXA`), devolvendo linhas por grupo, categoria e mês:
  1. Receita bruta de vendas: para romaneio, `valor_bruto + valor_bonificacoes` do acerto; para notas, `valor_total`.
  2. (−) Deduções: `valor_funrural` e `valor_descontos` dos acertos; `funrural_retido` e retenções das notas.
  3. (=) Receita líquida.
  4. (−) Custo dos animais vendidos: custo de aquisição dos animais embarcados no período (a mesma base de `margem_romaneio`). Para não contar duas vezes, a categoria "Compra de Animais" sai das despesas no regime de competência e aparece numa linha informativa "Compras de animais no período (investimento em rebanho)".
  5. (−) Despesas por categoria (nutrição, sanidade, mão de obra, frota, administrativas…).
  6. (−) Despesas financeiras: `valor_juros` das parcelas (FIN-11) e juros e multas das baixas; (+) descontos obtidos.
  7. (=) Resultado. No regime `CAIXA`: a mesma estrutura sobre `movimentos_bancarios` do período, sem o item 4.
  Tela: seletor de período (mês, trimestre, ano, safra de julho a junho, personalizado), colunas por mês, filtro de fazenda e de centro de custo, linha "Sem categoria" com link para corrigir.
  Depreciação e variação do valor do rebanho ficam de fora nesta fase e isso deve estar escrito no rodapé.
- Critério de aceite: acerto de romaneio com bruto de R$ 100.000, Funrural de R$ 1.500 e título de R$ 98.500 → receita bruta 100.000, deduções 1.500, receita líquida 98.500; trocar o período muda os números; o total em regime de caixa bate com entradas menos saídas do livro caixa no mesmo período.
- Esforço: G — Confiança: confirmada no código

### REL-03 — Painel executivo com indicadores errados
- Severidade: P1
- Tipo: defeito
- Onde: `src/pages/Dashboard/ExecutiveDashboard.tsx`.
- Hoje:
  1. `:126-131`: "Total de Rebanho" conta todas as linhas de `animais`, sem `deleted_at IS NULL` nem `status = 'ATIVO'`: vendidos, mortos e excluídos entram.
  2. `:167-173`: o ECC lê a tabela `manejo_reproducao`, que não existe no banco (lista de tabelas conferida); o erro é engolido e o cartão mostra "0.00 avg".
  3. `:411-420`: "EBITDA Projetado" = (soma de todos os títulos a receber − soma de todos a pagar) ÷ a receber, de qualquer situação (em aberto, pagos e cancelados) e de todo o histórico. A busca por `status === 'PAGO'` nunca encontra recebimento, porque o status é `RECEBIDO`.
  4. `:478-490`: o cartão "Fluxo de Caixa" mostra o saldo bancário.
  5. `:523-533`: o minigráfico de "Eficiência Diesel" usa as pesagens dos animais.
  6. `:365` e `:390`: peso-alvo de 500 kg e meta de GMD de 1,0 kg/dia fixos no código; `:1005`: "IA" que é `base × 1,15` sobre números fixos.
  7. `:535-557`: "Taxa de Mortalidade" e "Custo p/ @ Produzida" com "Disponível em breve".
  8. `:407-408`: lotação = animais ÷ área, rotulada "UA/ha" (cabeça não é UA; a convenção do projeto é UA = 450 kg).
- Na fazenda: é a primeira tela que o dono abre.
- Correção:
  1. Rebanho: `.is('deleted_at', null).eq('status', 'ATIVO')`.
  2. ECC: ler da fonte real do módulo de reprodução (a definir com a auditoria da Bovinocultura) ou retirar o cartão.
  3. Trocar "EBITDA Projetado" por "Resultado do mês (caixa)" = recebido − pago no mês, por `calculate_cash_flow_summary`.
  4. "Fluxo de Caixa" → "Saldo em contas".
  5. Diesel: série por `abastecimentos`.
  6. Peso-alvo de `fazendas.peso_meta_abate`; meta de GMD de `lotes.gmd_alvo`; sem cadastro, mostrar "defina a meta". Retirar o texto "IA".
  7. Mortalidade = baixas por morte nos últimos 12 meses ÷ rebanho médio (função já existente da Bovinocultura); custo por arroba por FIN-10; enquanto não houver, esconder os cartões.
  8. Lotação em UA/ha = `Σ peso_atual ÷ 450 ÷ área`.
  9. Guarda de permissão: FIN-13.
- Critério de aceite: fazenda com 10 animais ativos e 5 vendidos mostra 10; nenhum cartão exibe "Disponível em breve"; "Resultado do mês" bate com o cartão do Financeiro.
- Esforço: M — Confiança: confirmada no código

### REL-04 — Período, agendamento, dossiê e filtros do catálogo são decorativos
- Severidade: P2
- Tipo: defeito
- Onde: `Reports.tsx:73`, `:714-719`, `:972-978` (o período escolhido não é passado a nenhuma consulta); `components/ScheduleModal.tsx:35-83` (grava em `profiles.settings.reportSchedules`; não existe rotina nem função que envie); `Reports.tsx:668-678` ("GERAR DOSSIÊ" só exibe um aviso); `components/ReportViewer.tsx:172-176` (sem período nem filtro).
- Hoje: o usuário escolhe "Safra atual" ou um intervalo e os relatórios não mudam. Agenda envio semanal por e-mail ou WhatsApp, vê "sucesso" e nunca recebe nada.
- Na fazenda: promessa de envio que não acontece é pior do que não ter o botão.
- Correção:
  1. Período: `fetchReportDataById` já aceita `filters`; passar `{ inicio, fim }` do seletor ao `ReportViewer` e aplicar nos handlers que têm data (títulos, fluxo, DRE, pesagens, abastecimentos, pedidos). Mostrar o período no cabeçalho e no PDF. Nos que não têm data, exibir "posição de hoje".
  2. Agendamento: retirar o botão até existir envio; ou implementar com tabela `report_schedules`, função agendada e provedor de e-mail (decisão de custo). WhatsApp fora.
  3. "GERAR DOSSIÊ": retirar.
  4. Filtros avançados: trocar por filtro de módulo; retirar "integridade" e "complexidade".
- Critério de aceite: escolher o mês passado e abrir "Contas a pagar" lista só os vencimentos do mês passado; não há botão que não faça nada.
- Esforço: M — Confiança: confirmada no código

### REL-05 — Relatórios que o escritório de fazenda usa e não existem
- Severidade: P2
- Tipo: lacuna funcional
- Onde: catálogo em `Reports.tsx:129-514`; handlers em `src/hooks/report-handlers/`.
- Hoje: há listagens e o DRE. Faltam os relatórios de fechamento de mês.
- Na fazenda (ordem sugerida):
  1. Extrato por conta com saldo inicial, movimentos e saldo final do período (base: `movimentos_bancarios`).
  2. Fluxo de caixa mensal, previsto x realizado, com saldo (depende de FIN-02).
  3. Razão por categoria e centro de custo (títulos e baixas do período).
  4. Vendas de gado por comprador: cabeças, kg de carcaça, arrobas, R$/@ médio, rendimento médio, Funrural retido, prazo (base: `romaneios` com acerto).
  5. Resultado por lote vendido (FIN-10).
  6. Posição de contratos: contratado, entregue, a entregar, fixado, a fixar (depende de VEN-01 e VEN-05).
  7. Posição de financiamentos: saldo devedor, próximas parcelas, juros do ano (FIN-11).
  8. Funrural e retenções do período, em compras e vendas, para conferência do contador.
  9. Inadimplência: a carteira por idade da tela Contas a Receber, em relatório exportável.
- Correção: um handler por relatório, com somas no servidor e período obrigatório, registrado em `index.ts` com id textual (sem apelido numérico).
- Critério de aceite: por relatório, o total bate com a tela de origem no mesmo período (extrato x saldo da conta; vendas x soma dos acertos).
- Esforço: G — Confiança: confirmada no código

### REL-06 — Exportação do visualizador usa o tenant do perfil e chama CSV de Excel
- Severidade: P3
- Tipo: defeito
- Onde: `src/pages/Reports/components/ReportViewer.tsx:236-249` (`userProfile?.tenant_id` e `activeFarm?.id` em vez de `activeTenantId`/`activeFarmId`); `:251-260` (`handleExportExcel` chama `exportToBrazilianCSV`); teto de 10.000 linhas em `:245`.
- Hoje: quem opera outro tenant (administrador do SaaS em suporte) vê um tenant na tela e exporta o do próprio perfil. O botão "Excel" baixa um CSV.
- Correção: usar `useFarmFilter()` como o restante da tela; renomear o botão para "CSV" ou usar `exportToExcel`; avisar quando o resultado atingir o teto.
- Critério de aceite: a exportação tem as mesmas linhas da tela.
- Esforço: P — Confiança: confirmada no código

---

## Integrações

| Ação | Efeito esperado em outro módulo | O que acontece hoje | Achado |
|---|---|---|---|
| Acerto do romaneio (venda de gado) | Um título a receber com categoria, emissão, documento e lote | Um título (único por romaneio), pelo valor líquido, com categoria; sem emissão, documento e lote | FIN-08 |
| Acerto do romaneio | Funrural e descontos visíveis no resultado | Ficam só no romaneio; o DRE mostra o líquido como "bruto" | REL-02 |
| Nota de saída de romaneio | Liga-se ao título existente (sem duplicar) e baixa o saldo do contrato | Liga-se ao título (falha em silêncio para perfil sem Financeiro); não baixa o contrato | VEN-02, VEN-01 |
| Nota de saída de produtos | Baixa o estoque e gera títulos | Faz as duas coisas em uma transação; títulos sem categoria, emissão e documento | FIN-08 |
| Cancelar nota de saída | Devolve o estoque, cancela títulos, reabre o pedido | Faz; para perfil sem Financeiro os títulos continuam em aberto | VEN-02 |
| Excluir nota de saída | — (não deveria existir para nota ativa) | Estorno e exclusão em chamadas separadas; o pedido continua "entregue" | VEN-07 |
| Pedido de venda → entrega | Só com nota | "Entregue" por clique, sem nota, estoque ou título | VEN-03 |
| Comissão do pedido, frete da nota | Conta a pagar da venda | Nada | VEN-09 |
| Contrato → fluxo de caixa | Parcelas previstas | Funciona para preço fixo; contrato a fixar não entra | VEN-05 |
| Barter recebido | Entrada no estoque e adiantamento do cliente | Funciona (`receber_barter`) | — |
| Adiantamento em dinheiro | Movimento no extrato e crédito do parceiro | **Não grava** (restrição do extrato) | FIN-01 |
| Compensação de adiantamento | Baixa o título sem dinheiro | Altera o valor do título | FIN-05 |
| Nota de entrada (Compras) | Títulos com categoria, emissão e documento | Títulos sem os três | FIN-08 |
| Compra de animais | Títulos com categoria e lote | Categoria sim; sem lote, emissão e documento | FIN-08 |
| OS e abastecimento (Frota) | Título com categoria e centro de custo, mantido em sincronia | Funciona (gatilhos de sincronia e conferência) | — |
| Financiamento | Liberação identificada e parcelas com juros separados | Liberação como "AJUSTE"; parcela única; fora do DRE | FIN-11 |
| Baixa de título | Volta para a origem (nota, romaneio, pedido "recebido") | Não volta | FIN-09 |
| Edição ou exclusão de título de origem | Bloqueada, ou refletida na origem | Livre no Financeiro (exceto Frota) | FIN-09 |
| Baixa → fluxo de caixa | Realizado na data do dinheiro | A lista usa o vencimento e mostra só 20 títulos | FIN-02 |
| Baixa → livro caixa | Linha com categoria, parceiro e documento | Funciona pelo extrato; colunas vazias quando o título veio incompleto; adiantamento, transferência e liberação saem sem categoria | FIN-08 |
| Baixa → LCDPR | Lançamento na data do dinheiro, acompanhando estorno | Cópia por importação manual; não acompanha estorno | FIN-12 |
| Baixa → DRE (caixa) | Regime de caixa disponível | O DRE só existe por competência | REL-02 |
| Extrato importado → títulos | Casar com o que já foi pago e com títulos em aberto | Só com títulos em aberto | FIN-06 |
| Fechamento de período | Trava competência e data do dinheiro | Trava pelo vencimento do título | FIN-03 |
| Alçada do contas a pagar | Vale para qualquer origem do título | Só para lançamento feito na tela Contas a Pagar | FIN-07 |
| Lotes → custo | Custo por lote e por arroba com compra, nutrição, sanidade e rateios | Só títulos com lote ou rateio, divididos pelas cabeças de hoje | FIN-10 |
| Perfil de acesso → leitura | Sem Financeiro não vê Financeiro | Vê tudo pela API, por `/relatorios` e por `/painel` | FIN-13 |

Duplicidade: não encontrei título gerado duas vezes pela mesma origem. O romaneio tem índice único por `romaneio_id` e a nota do romaneio apenas se liga ao título existente; a Frota sincroniza por gatilho. O único ponto de contagem dupla possível é o custo por lote/DRE somar a despesa do título e o custo que já virou estoque ou aquisição; a regra para evitar está descrita em FIN-10 e REL-02.

---

## Precisa de teste ao vivo

Usar tenant de teste e dados descartáveis. O extrato bancário é imutável: o que for baixado só se desfaz por estorno.

1. **FIN-01 — adiantamento não grava.** Financeiro › Adiantamentos › Novo adiantamento › cliente, R$ 10, conta de teste › Salvar. Esperado hoje: erro "Algum dos dados informados não é válido". Depois da correção: grava e aparece no extrato da conta.
2. **FIN-02 — fluxo de caixa cortado.** Lançar 25 contas a pagar de R$ 100 com vencimentos em dias seguidos a partir de amanhã. Abrir Financeiro › Fluxo de Caixa. Conferir quantas linhas aparecem, se as de vencimento mais próximo estão na lista e se o saldo projetado da última linha é o saldo das contas menos R$ 2.500.
3. **FIN-03 — período fechado x conta atrasada.** Lançar conta a pagar com vencimento no mês passado. Administração › Períodos › fechar o mês passado. Contas a Pagar › Liquidar com data de hoje. Esperado hoje: "O período contábil dessa data está fechado". Reabrir o período ao final.
4. **VEN-02 — perfil só de Vendas.** Com usuário de perfil Vendas (sem Financeiro): (a) registrar nota a prazo; (b) com administrador, criar nota a prazo, e com o usuário de Vendas cancelar; conferir em Contas a Receber se o título ficou "Cancelado" ou "Em aberto"; (c) registrar nota de romaneio e conferir se `contas_receber.nota_saida_id` foi preenchido.
5. **VEN-01 — saldo do contrato de gado.** Contrato de venda em @, aprovado. Romaneio concluído com acerto por carcaça e GTA. Vendas › Notas › registrar nota escolhendo o romaneio e o contrato. Abrir a execução do contrato: conferir se "entregue" continua em zero e a nota aparece como "sem itens (venda de animais)".
6. **FIN-05 — compensação muda o valor.** Depois de FIN-01 corrigido: título a receber de R$ 100; adiantamento de R$ 100 do mesmo cliente; compensar R$ 60 e depois R$ 40. Conferir o valor do título em Contas a Receber e o "Faturado" do cliente em Vendas › Parceiros (esperado hoje: R$ 40).
7. **FIN-06 — conciliação de conta já paga.** Liquidar um título de R$ 50 em uma conta. Importar um CSV com um débito de R$ 50 na mesma data. Conferir se há sugestão de casamento (esperado hoje: nenhuma; a linha fica pendente).
8. **FIN-07 — alçada.** Com regra ativa para "Contas a Pagar" a partir de R$ 1.000: lançar R$ 2.000 pelo Fluxo de Caixa (Nova saída) e depois em Contas a Pagar em 2 parcelas. Conferir na Central de Aprovações quantos itens entraram (esperado hoje: nenhum do Fluxo e só a primeira parcela).
9. **FIN-09 — título de origem.** Em Contas a Receber, editar o valor do título de um romaneio com acerto e depois excluí-lo. Conferir se o romaneio continua mostrando o valor do acerto e se a venda ficou sem recebível.
10. **FIN-13 — leitura sem permissão.** Com usuário de perfil só de Bovinocultura: abrir `/relatorios` e `/painel` pela barra de endereço; abrir "Fluxo de Caixa Consolidado" e "DRE Gerencial". Conferir se mostram valores.
11. **FIN-17 — truncamento.** `select count(*) from contas_pagar` no maior tenant. Se passar do limite de linhas da API do projeto, comparar o total de despesas do DRE com `select sum(valor_total)` no mesmo período.
12. **REL-01 e REL-03.** Abrir cada cartão do catálogo e anotar o que aparece. No painel, comparar "Total de Rebanho" com `select count(*) from animais where deleted_at is null and status = 'ATIVO'`.
13. **FIN-11 — crédito rural.** Contratar custeio de R$ 1.000, parcela única, primeiro vencimento em 12 meses, com conta bancária de teste. Conferir o título gerado, a linha "Liberação de crédito" no extrato e que não há como cancelar o contrato.
14. **VEN-03 — pedido entregue sem nota.** Criar pedido e clicar em entregar no quadro. Conferir estoque, Contas a Receber e o cartão "Faturamento Bruto" do painel de vendas.
