# 08 — Integrações entre módulos (auditoria de 2026-12-08)

Escopo: seguir o dado de ponta a ponta, pelo banco, atravessando módulos. Somente leitura.
Método: (1) leitura das telas e utilitários do front; (2) definição **viva** de 338 funções, 170 gatilhos, 25 visões e 156 tabelas do banco real (`pg_get_functiondef`, `pg_trigger`, `pg_get_viewdef`, `information_schema.columns`), extraída em 2026-12-08; (3) confronto com os 326 arquivos de `supabase/migrations`.

Legenda de evidência: **[BANCO]** conferido na definição viva do banco real · **[MIGRATION]** só no arquivo do repositório · **[FRONT]** código da tela/utilitário · **[SUSPEITA]** inferência não executada.

Aviso para quem for implementar: o repositório **não** reproduz o banco. 18 migrations reescrevem funções por substituição de texto (`pg_get_functiondef` + `replace`), 49 funções têm corpo diferente do último `CREATE` do repositório e 25 existem só no banco (ver seção "Migrations e drift"). Para qualquer função citada aqui, parta de `select pg_get_functiondef('public.<nome>'::regproc)` e nunca do arquivo da migration. Não usar `supabase db push` (histórico dessincronizado); aplicar com `npx supabase db query --linked -f <arquivo>`, depois de testar em transação desfeita.

---

## 1. Resumo

1. A cadeia **operacional** fecha bem: compra, nota de entrada, trato, manejo sanitário, abastecimento, OS, baixa de título e estoque são RPCs transacionais, com estorno por contra-lançamento e razão de estoque imutável. Não encontrei duplicidade de título nem de baixa de estoque no caminho normal.
2. A cadeia **de custo e resultado não fecha**. Existem seis fórmulas de custo, cada tela usa uma, e nenhuma soma tudo: painel de Bovinocultura, margem do romaneio (Vendas), Custo por Lote (Financeiro), dossiê do animal, fechamento de confinamento e a visão antiga `vw_custeio_cabeca_diario`.
3. A margem exibida em Vendas (`margem_romaneio`) diz "com sanidade e nutrição", mas não lê os tratos (`custos_animal`) e, depois da venda, zera o rateio de lote porque o animal vendido perde o `lote_id`.
4. Não existe "resultado do lote": os títulos da compra e da venda nascem sem `lote_id`, e Financeiro > Custo por Lote só enxerga títulos com lote.
5. O "custo por arroba" do painel é custo acumulado ÷ arrobas em estoque do rebanho inteiro (inclui a arroba comprada). Custo por arroba **produzida** só existe no fechamento de confinamento, calculado no navegador.
6. Animal morto leva o custo embora: o painel só soma animais vivos, então a perda não é absorvida pelos sobreviventes.
7. No Financeiro, a baixa, o estorno, a conta bancária e o livro caixa fecham entre si. Fora disso há três furos de caixa/competência: compensação parcial de adiantamento reduz o valor do título (DRE subavaliado), posto externo à vista não gera lançamento, e os títulos automáticos nascem sem data de emissão (competência cai no dia do lançamento).
8. O DRE gerencial trata compra de gado e de insumo como despesa do mês da compra; não há CPV nem estoque (ativo biológico).
9. O fechamento de período é parcial: o contábil trava por vencimento, não cobre Frota, e é independente do fechamento do rebanho.
10. **Nota de confiabilidade: custo por arroba 3/10; margem do lote 2/10.** Os componentes existem e são bem gravados (aquisição por cabeça, trato por animal, dose por animal, hora-máquina por cabeça-dia), mas nenhuma tela os soma de forma única, e a única margem mostrada omite o maior custo (nutrição). Com o motor único de custo (INT-02) e os vínculos de lote (INT-07), a nota vai a 7–8 sem mudar a operação de curral.

---

## 2. Mapa das cadeias

### Cadeia 1 — Compra de animais → rebanho → financeiro → custo: **fecha com ressalva**
```
PurchaseForm.tsx:1111  rpc_registrar_compra_animais (1 transação)
  → lotes_compra, notas_entrada (sem itens), animais (QUARENTENA, valor_compra = custo/cabeça com frete FOB e comissão),
    pesagens ("Pesagem de entrada — compra"), lotes (custo_total_aquisicao, quantidade_recebida, peso_entrada),
    contas_pagar (compra_id, categoria "Compra de Animais"; SEM lote_id, SEM data_emissao)
index.tsx:593  rpc_concluir_compra_animais → mortes (rpc_baixar_animal + custo redistribuído nos vivos), pesagem de chegada,
    quebra, pasto (pasto_movimentacoes), status ATIVO, lotes_compra CONCLUIDO
index.tsx:542/507  rpc_cancelar/excluir_compra_animais → fn_compra_desfazer_efeitos (recusa com título PAGO, animal fora
    do rebanho ou com histórico; apaga títulos; exclusão lógica de animais e pesagens; devolve o que somou no lote)
```
Ressalvas: INT-05, INT-07, INT-09, INT-13, INT-16.

### Cadeia 2 — Nota de entrada → estoque → contas a pagar: **fecha**
```
EntryInvoice.tsx:449  rpc_registrar_nota_entrada (1 transação)
  → notas_entrada, notas_entrada_itens (custo_unitario_estoque com frete/despesa/desconto rateados),
    movimentacoes_estoque ENTRADA (lote, validade) → trigger_kardex_rebuild_after → saldos_estoque / produtos.custo_medio,
    contas_pagar via fn_nota_entrada_gerar_titulo (nota_entrada_id, centro_custo; SEM categoria, SEM data_emissao),
    títulos de Funrural (INSS/RAT/SENAR), status do pedido
EntryInvoice.tsx:539  rpc_excluir_nota_entrada → recusa com parcela PAGA; estornar_movimentacoes_por_origem (recusa se já
    consumido); apaga títulos e nota; recalcula pedido e custo da última compra
```
Ressalvas menores: INT-05 (título parcialmente compensado), INT-09 (sem categoria/emissão).

### Cadeia 3 — Sanidade → estoque → custo: **fecha com ressalva**
```
HealthManagement.tsx:631  register_health_event → sanidade, sanidade_animais (dose convertida por fn_dose_para_estoque,
    custo por animal), movimentacoes_estoque SAIDA "[REF:<id>]", sanidade.custo = soma dos animais
HealthManagement.tsx:608  rpc_confirm_health_event (agendado → realizado: mesma baixa)
HealthManagement.tsx:169  rpc_delete_health_event → sanidade CANCELADO + deleted_at, ENTRADA de estorno, apaga sanidade_animais
trg_02_sanidade_protege_realizado → edição de manejo realizado recusada (excluir e lançar de novo)
```
Ressalvas: INT-19 (estorno pelo Estoque sem guarda no servidor), INT-26 (custo de serviço fora do custo do animal), INT-01 (margem soma manejo excluído).

### Cadeia 4 — Nutrição → estoque → custo do lote: **fecha com ressalva**
```
NutritionManagement.tsx:264  apply_nutrition_feed (idempotente por chave) → movimentacoes_estoque SAIDA (observacao
    'trato_id:<id>', SEM lote_pecuario_id), custos_animal (por animal e insumo), nutricao_animais (por animal)
NutritionManagement.tsx:635  estornar_trato → ENTRADA de devolução, nutricao_estornos (foto), apaga custos_animal e nutricao_animais
```
Ressalva: o custo é gravado certo, mas só o painel de Bovinocultura o lê (INT-01, INT-02).

### Cadeia 5 — Frota → estoque/financeiro → custo do lote: **fecha com ressalva**
```
FuelManagement.tsx:380  registrar_abastecimento[_com_titulo] → abastecimentos; bomba interna: movimentacoes_estoque SAIDA
    ('abastecimento_id:<id>'); posto a prazo: contas_pagar (categoria "Combustível")
useMaintenanceData.ts:235/176  salvar_manutencao_frota + gerar_conta_pagar_manutencao; peça: tg_os_item_baixa_estoque
    ('manutencao_item:<id>'); cancelamento devolve peças e remove título
useUsageLog / useFreights  frota_apontamentos (custo_unitario congelado de vw_frota_custo_maquina; custo_total gerado)
    → vw_frota_maquinario_animal / vw_frota_frete_animal (rateio por cabeça-dia) → get_dashboard_custeio
```
Ressalvas: INT-10 (posto à vista), INT-13 (frete em dobro), INT-19 (estorno do diesel pelo Estoque), INT-27 (pasto).

### Cadeia 6 — Custo do lote: **quebrada**
Não há tabela nem visão única. O que cada tela soma hoje (✔ entra, ✘ fica fora):

| Componente | Painel Bovinocultura / Mercado (`get_dashboard_custeio`) | Vendas (`margem_romaneio`) | Financeiro (`financeiro_custo_por_lote`) | Dossiê do animal (`AnimalDetail.tsx:168-342`) | Confinamento (`bovinocultura.ts:817-870` + `CheckOutModal.tsx:140`) |
|---|---|---|---|---|---|
| Aquisição (`animais.valor_compra`) | ✔ | ✔ | ✘ (título sem lote) | ✔ | ✘ |
| Trato (`custos_animal` / `nutricao_animais`) | ✔ | ✘ | ✘ | ✔ | ✔ (por `lote_id`) |
| Sanidade com produto (`sanidade_animais`) | ✔ | parcial (`sanidade.custo`, inclui excluídos) | ✘ | ✔ | só manejo de lote |
| Sanidade só serviço (`sanidade.custo` sem produto) | ✘ | ✔ | ✘ | ✘ | só manejo de lote |
| Saída de estoque apropriada (`lote_pecuario_id`/`animal_id`) | ✘ | ✔ (÷ cabeças atuais) | ✘ | ✔ (÷ cabeças atuais) | ✘ |
| Maquinário apontado | ✔ | ✘ | ✘ | ✘ | ✘ |
| Frete de transportadora (Frota) | ✔ | ✘ | ✘ | ✘ | ✘ |
| Títulos rateados (mão de obra, arrendamento) | ✘ (`p_custo_fixo_dia` nunca é enviado) | ✘ | ✔ | ✘ | ✘ |
| Reprodução (`eventos_reprodutivos.custo`) | ✘ | ✘ | ✘ | ✔ | ✘ |
| Animais considerados | só vivos | os do romaneio | vivos no lote hoje | o animal | vivos no lote hoje |

Custo por cabeça-dia: só no confinamento (janela de 30 dias, no navegador). Custo por arroba produzida: só no confinamento. Achados: INT-01, INT-02, INT-04, INT-07, INT-08.

### Cadeia 7 — Venda de gado: **fecha com ressalva**
```
RomaneioEmbarqueModal.tsx:1038  process_romaneio_embarque → romaneios (Pendente), romaneios_animais, animais EM_EMBARQUE (carência conferida)
RomaneioManagement.tsx:390  transit_romaneio → Em Trânsito / EM_TRANSITO
RomaneioManagement.tsx:411  conclude_romaneio → animais VENDIDO/ABATIDO (baixa_data/tipo, lote_id e pasto_id = NULL),
    historico_movimentacao_animal, contas_receber única (valor ESTIMADO, vencimento chegada+30, romaneio_id; SEM lote, SEM emissão)
RomaneioManagement.tsx:473  registrar_acerto_romaneio → valores reais, Funrural, atualiza o título, rateia valor_venda por animal
Invoices.tsx:498  registrar_nota_saida (romaneio_id) → liga o título existente à nota (não duplica) e cria pedido "entregue"
RomaneioManagement.tsx:504  cancel_romaneio → só Pendente / Em Trânsito
```
Ressalvas: INT-01 (margem), INT-07 (receita sem lote), INT-11 (venda concluída sem estorno), INT-22, INT-25.

### Cadeia 8 — Baixas e transferências: **fecha com ressalva**
```
AnimalBaixaModal.tsx:94  rpc_baixar_animal → status MORTO/DESCARTADO/ABATIDO/EXTRAVIADO, baixa_*, lote e pasto NULL, histórico
RelocateForm.tsx:849  relocate_animals_idem → animais.lote_id/fazenda_id + historico_movimentacao_animal (custo segue o animal)
conclude_romaneio (TRANSFERENCIA com fazenda destino) → animal ATIVO na outra fazenda, lote e pasto NULL (sem linha de histórico)
reproducao_criar_bezerro → animal com valor_compra NULL (custo zero)
```
Ressalvas: INT-04 (custo do morto some), INT-25, e custo de cria inexistente (INT-08, nota).

### Cadeia 9 — Financeiro → caixa → livro caixa/LCDPR → DRE: **fecha com ressalva**
```
titulos.ts:237  financeiro_baixar_titulos → título PAGO/RECEBIDO, movimentos_bancarios, contas_bancarias.saldo_atual
titulos.ts:248  financeiro_estornar_baixa → contra-movimento e título PENDENTE
LivroCaixaPanel.tsx:47  financeiro_livro_caixa ← movimentos_bancarios (+ categoria/lote do título)
LCDPRPage.tsx:398-520  importa títulos baixados + adiantamentos para lcdpr_lancamentos (cópia)
financeiroDre.ts:118-228  DRE ← contas_pagar/contas_receber por data_emissao (ou created_at)
```
Cada título entra uma vez (romaneio↔nota e compra↔NF têm guarda). Ressalvas: INT-03, INT-05, INT-09, INT-10, INT-12, INT-23.

### Cadeia 10 — Mercado → decisão: **fecha com ressalva**
`PontoEquilibrioPanel.tsx:55` usa o custo real (`get_dashboard_custeio`) e a cotação CEPEA; custo diário sugerido = `custos_animal` dos últimos 30 dias. Mas a base é o rebanho inteiro (sem recorte de lote), com o custo incompleto de INT-02. `financeiro_projecao_vendas` usa preço digitado (`fazendas.valor_arroba_venda`) e GMD-alvo do lote. Achado: INT-28.

### Cadeia 11 — Relatórios e painéis: **quebrada**
Rebanho tem cinco definições, custo tem seis, receita tem três (títulos, pedidos entregues, romaneios). O Painel executivo conta todas as linhas de `animais`. Achados: INT-06, INT-21, INT-22, INT-23.

### Cadeia 12 — Consistência transversal: **fecha com ressalva**
Tenant e fazenda presentes em todas as tabelas da cadeia; status de animal e de título normalizados por gatilho; razão de estoque imutável; RPCs atômicas nas operações principais. Ressalvas: INT-12 (período), INT-18 (fuso), INT-19, INT-20 (idempotência), INT-29 (drift), INT-30.

---

## 3. Matriz de integração (origem → destino)

| Origem ↓ / Destino → | Bovinocultura | Estoque | Compras | Vendas | Financeiro | Frota | Mercado | Relatórios |
|---|---|---|---|---|---|---|---|---|
| **Bovinocultura** | — | existe (trato, sanidade, reprodução baixam) | parcial (compra de gado cria nota sem itens) | parcial (romaneio → nota/pedido; margem errada INT-01) | parcial (títulos sem lote/emissão INT-07, INT-09) | não existe | parcial (custo incompleto INT-28) | parcial (INT-21) |
| **Estoque** | parcial (apropriação manual fora do custo INT-02) | — | existe (solicitação automática) | existe (baixa na nota de saída) | não existe direto (por desenho) | existe (diesel e peças) | não existe | existe |
| **Compras** | não existe (insumo só vira custo ao consumir) | existe | — | não existe | existe (títulos, Funrural) | não existe | não existe | parcial |
| **Vendas** | parcial (nota não baixa animal; baixa é do romaneio) | existe | não existe | — | existe (títulos; INT-03, INT-05) | não existe | parcial (contratos/hedge) | parcial (INT-22) |
| **Financeiro** | parcial (rateio por lote não entra no custo zootécnico INT-14) | não existe | existe (pagamento de título) | existe (recebimento, crédito) | — | existe (título pago trava o documento) | não existe | parcial (INT-09, INT-23) |
| **Frota** | existe (maquinário/frete por cabeça-dia) | existe | não existe | não existe | parcial (posto à vista fora INT-10) | — | não existe | existe (CPV informativo) |
| **Mercado** | não existe | não existe | não existe | parcial (ofertas, alertas) | parcial (projeção usa preço digitado INT-28) | não existe | — | não existe |
| **Relatórios** | lê fontes diferentes das telas (INT-06, INT-21) | ok | ok | INT-22 | INT-09, INT-23 | ok | — | — |

---

## 4. Achados

### INT-01 — Margem do romaneio em Vendas omite nutrição e sanidade de lote
- Severidade: P0
- Cadeia: 6, 7
- Onde: função `margem_romaneio(p_romaneio uuid)` **[BANCO]** (última no repo: `supabase/migrations/20261212160000_margem_romaneio_completa.sql:30`); tela `src/pages/Sales/Invoices.tsx:893-916`.
- Hoje: (a) `LEFT JOIN public.lotes l ON l.id = a.lote_compra_id` cruza `lotes` com o id de `lotes_compra`: nunca casa, o reserva `l.custo_por_cabeca` nunca vale; (b) nutrição = `movimentacoes_estoque` com `lote_pecuario_id = a.lote_id`, mas `apply_nutrition_feed` não grava `lote_pecuario_id` (só `observacao = 'trato_id:…'`), então o trato nunca entra; (c) `conclude_romaneio` grava `lote_id = NULL` no animal vendido e o acerto só é possível com romaneio Concluído, logo, quando a margem é exibida, `a.lote_id IS NOT NULL` é falso e os dois rateios de lote valem zero; (d) `SUM(s.custo) FROM sanidade` sem `deleted_at IS NULL` nem `status = 'REALIZADO'` soma manejo excluído; (e) divisor `COUNT(*) FROM animais x WHERE x.lote_id = a.lote_id` conta excluídos e não filtra tenant; (f) não soma maquinário nem frete.
- Na fazenda: lote de 100 bois comprado a R$ 3.000, 120 dias de cocho a R$ 12/dia e R$ 40 de sanidade de lote. Custo real R$ 4.480/cab. A tela mostra "margem sobre o custo de aquisição" e, se houver, "margem com sanidade e nutrição" calculada com R$ 3.000: venda a R$ 4.600 aparece com margem de R$ 1.600 em vez de R$ 120.
- Correção: depois de INT-02, reescrever a função (mesma assinatura, `SECURITY INVOKER`, mantendo as chaves atuais do JSON):
  1. `receita := COALESCE(r.valor_liquido, r.valor_bruto, r.valor_estimado, 0)`.
  2. Animais: `romaneios_animais ra JOIN animais a` com `a.tenant_id = r.tenant_id`.
  3. Custos: `SELECT sum(aquisicao), sum(nutricao), sum(sanidade), sum(maquinario + frete), sum(estoque + despesas + reproducao), sum(total), count(*) FILTER (WHERE total <= 0) FROM public.custo_animais_resumo(r.tenant_id, <ids>)`.
  4. Devolver também `custo_maquinario`, `custo_outros`, `custo_total`, `margem_completa = receita − custo_total`, `margem_completa_pct`.
  5. Front: em `Invoices.tsx:907-916` mostrar a linha "Margem sobre o custo total" sempre que `custo_total > custo_aquisicao`, com o detalhamento por componente no subtítulo.
- Critério de aceite: para um romaneio de teste, `select (margem_romaneio('<id>')->>'custo_nutricao')::numeric = (select coalesce(sum(c.valor_total_aplicado),0) from custos_animal c join romaneios_animais ra on ra.animal_id = c.animal_id where ra.romaneio_id = '<id>')` devolve `true`, antes e depois de concluir o romaneio.
- Esforço: P (depois de INT-02) — Confiança: alta.

### INT-02 — Não existe custo único do animal; seis fórmulas divergentes
- Severidade: P0
- Cadeia: 6 (afeta 7, 10, 11)
- Onde: `get_dashboard_custeio` **[BANCO]**; `margem_romaneio` **[BANCO]**; `financeiro_custo_por_lote` **[BANCO]**; `src/pages/Bovinocultura/AnimalDetail.tsx:168-342`; `src/hooks/report-handlers/bovinocultura.ts:817-870`; `src/pages/Bovinocultura/components/CheckOutModal.tsx:137-146`; visão `vw_custeio_cabeca_diario` **[BANCO]** (sem uso no front).
- Hoje: ver a tabela da Cadeia 6. Além dela: saída de estoque apropriada a lote é dividida pelas cabeças **de hoje**, não pelas presentes na data; `AnimalDetail.tsx:265` soma SAIDA já estornada; `encerrar_ciclo_confinamento` recebe `p_custo_total_ciclo` calculado no navegador.
- Na fazenda: o mesmo boi aparece com R$ 4.480 no painel, R$ 3.000 em Vendas, R$ 4.250 no dossiê e não aparece no Custo por Lote do Financeiro. Ninguém sabe qual número vale.
- Correção (uma migration, por exemplo `20261218100000_custo_unico_do_animal.sql`):
  1. **Coluna** `animais.lote_saida_id uuid` (lote de onde o animal saiu). Preencher em `conclude_romaneio` e `rpc_baixar_animal` com o `lote_id` antes de zerar. Retroativo: `UPDATE animais a SET lote_saida_id = (SELECT h.lote_origem_id FROM historico_movimentacao_animal h WHERE h.animal_id = a.id AND h.lote_destino_id IS NULL AND h.lote_origem_id IS NOT NULL ORDER BY h.data_movimentacao DESC LIMIT 1) WHERE a.lote_id IS NULL AND a.baixa_data IS NOT NULL`.
  2. **Visão** `public.vw_custo_animal_lancamentos` (`WITH (security_invoker = true)`), colunas `tenant_id, animal_id, lote_id, data, componente, valor, origem, origem_id`, união de:
     - `AQUISICAO`: `animais` com `valor_compra > 0` (data = `created_at` em America/Sao_Paulo).
     - `NUTRICAO`: `custos_animal` (`valor_total_aplicado`, `data_consumo`, `lote_id`).
     - `SANIDADE`: `sanidade_animais sa JOIN sanidade s ON s.id = sa.sanidade_id` com `s.deleted_at IS NULL AND s.status = 'REALIZADO'` (`sa.valor_total_aplicado`).
     - `SANIDADE_SERVICO`: `sanidade s` com `s.produto_id IS NULL AND s.custo > 0`, mesmo filtro; valor = `s.custo ÷ nº de linhas de sanidade_animais do manejo`, uma linha por animal tratado; sem linhas e com `s.animal_id`, tudo para esse animal.
     - `REPRODUCAO`: `eventos_reprodutivos` com `deleted_at IS NULL AND custo > 0` e sem manejo sanitário ligado (`NOT EXISTS (SELECT 1 FROM sanidade s WHERE s.tenant_id = e.tenant_id AND s.deleted_at IS NULL AND s.observacao LIKE '%[REF:' || e.id || ']%')`, mesma regra de `AnimalDetail.tsx:319-333`).
     - `ESTOQUE`: `movimentacoes_estoque m` com `tipo IN ('SAIDA','CONSUMO')`, `COALESCE(observacao,'') NOT LIKE 'estorno_de:%'`, `NOT LIKE 'trato_id:%'`, `origem_destino NOT LIKE '%[REF:%'`, sem estorno (`NOT EXISTS (… e.observacao = 'estorno_de:' || m.id)`): com `animal_id` vai direto ao animal; com `lote_pecuario_id` e sem `animal_id`, `quantidade × custo_unitario` dividido igualmente entre os animais presentes no lote na data (`vw_frota_estadias_lote es ON es.lote_id = m.lote_pecuario_id AND m.data_movimentacao BETWEEN es.ini AND es.fim`).
     - `MAQUINARIO`: `vw_frota_maquinario_animal v JOIN frota_apontamentos ap ON ap.id = v.apontamento_id` (data = `ap.data`).
     - `FRETE`: `vw_frota_frete_animal v JOIN frota_fretes f ON f.id = v.frete_id`.
     - `DESPESA`: títulos a pagar elegíveis (INT-14), rateados por cabeça presente no lote na competência.
  3. **Função** `public.custo_animais_resumo(p_tenant_id uuid, p_animal_ids uuid[] DEFAULT NULL, p_lote_id uuid DEFAULT NULL, p_fazenda_id uuid DEFAULT NULL) RETURNS TABLE (animal_id uuid, aquisicao numeric, nutricao numeric, sanidade numeric, reproducao numeric, estoque numeric, maquinario numeric, frete numeric, despesas numeric, total numeric)`, `STABLE SECURITY DEFINER`, exigindo `p_tenant_id = auth_helpers.get_auth_tenant()` e `fn_pode_modulo('financeiro','read')`. `p_lote_id` filtra `COALESCE(a.lote_id, a.lote_saida_id)`.
  4. Trocar os leitores: `get_dashboard_custeio` (CTE `animal_custo` passa a ler a função; manter `p_custo_fixo_dia`), `margem_romaneio` (INT-01), `AnimalDetail.tsx` (uma chamada à função no lugar das quatro consultas de custo), `bovinocultura.ts:817-870` e `encerrar_ciclo_confinamento` (o servidor calcula `custo_total_ciclo` como soma dos componentes, exceto aquisição, com `data` entre `data_inicio` e `p_data_fim`, e ignora o valor enviado).
  5. `DROP VIEW public.vw_custeio_cabeca_diario` (custo de nutrição = quantidade × R$ 1, sanidade 0, R$ 1,50/dia fixo, arroba = peso ÷ 30).
- Critério de aceite: para qualquer animal, `select total from custo_animais_resumo(:t, array[:a])` = `select sum(valor) from vw_custo_animal_lancamentos where animal_id = :a`; painel, dossiê e margem do mesmo animal mostram o mesmo total; `select count(*) from pg_views where viewname = 'vw_custeio_cabeca_diario'` = 0.
- Esforço: G — Confiança: alta (todas as fontes lidas no banco real).

### INT-03 — Compensação parcial de adiantamento reduz o valor do título
- Severidade: P0
- Cadeia: 9
- Onde: `compensar_adiantamento` **[BANCO]** (`UPDATE contas_receber SET valor_total = v_resta` / idem `contas_pagar`); `estornar_compensacao` **[BANCO]**; leitores: `src/hooks/report-handlers/financeiroDre.ts:63`, `financeiro_custo_por_lote`.
- Hoje: na compensação parcial o `valor_total` vira o saldo; o adiantamento não é título. DRE e custo por lote leem `valor_total`, então a parte adiantada desaparece da competência.
- Na fazenda: venda de R$ 100.000 com adiantamento de R$ 30.000 compensado: o título fica em R$ 70.000 e o DRE mostra receita de R$ 70.000.
- Correção: migration `…_titulo_valor_original.sql`:
  1. `ALTER TABLE contas_pagar ADD COLUMN valor_original numeric;` idem `contas_receber`.
  2. Retroativo: `valor_original = valor_total + COALESCE((SELECT sum(c.valor) FROM adiantamentos_compensacoes c WHERE c.titulo_tipo = '<PAGAR|RECEBER>' AND c.titulo_id = t.id AND NOT c.estornada AND NOT c.quitou_titulo), 0)`.
  3. Gatilho `BEFORE INSERT OR UPDATE OF valor_total` nas duas tabelas (`fn_titulo_valor_original`): no INSERT, `NEW.valor_original := NEW.valor_total`; no UPDATE, só quando `COALESCE(current_setting('app.fin_baixa', true), '') <> '1'` (edição do usuário ou de documento de origem), `NEW.valor_original := NEW.valor_total`. Compensação e estorno rodam com `app.fin_baixa = '1'` e não mexem.
  4. Leitores de competência usam `COALESCE(valor_original, valor_total)`: `financeiroDre.ts` (incluir a coluna no select e em `agrupar`), `financeiro_custo_por_lote` (coluna `vt`), a despesa rateada de INT-02 e `titulos.ts:305`. Carteira, aging e baixa continuam em `valor_total`.
- Critério de aceite: criar título de 100, compensar 30, baixar 70 → `valor_original = 100`, `valor_total = 70`, DRE soma 100; estornar a compensação → `valor_total = 100`.
- Esforço: M — Confiança: alta.

### INT-04 — Custo do animal morto ou baixado some do custo por arroba
- Severidade: P0
- Cadeia: 6, 8
- Onde: `get_dashboard_custeio` **[BANCO]** (`WHERE UPPER(a.status) IN ('ATIVO','QUARENTENA')`); `rpc_baixar_animal` **[BANCO]** (não redistribui custo); contraste: `rpc_concluir_compra_animais` **[BANCO]** redistribui `valor_compra` só nas mortes do transporte da compra.
- Hoje: morte, descarte ou extravio tiram o animal da base; aquisição, trato e sanidade dele deixam de existir em qualquer total.
- Na fazenda: 100 cabeças a R$ 3.000; morrem 3. O painel passa a somar 97 × R$ 3.000 = R$ 291.000. O lote custou R$ 300.000: faltam R$ 9.000 (mais o que os mortos comeram), cerca de R$ 5/@ a menos em 97 bois de 19 @.
- Correção: em `resultado_lote` (INT-07) e em `get_dashboard_custeio`, somar a parcela "perdas": `sum(total)` de `custo_animais_resumo` para animais com `status IN ('MORTO','DESCARTADO','EXTRAVIADO')` e `lote_saida_id` no lote (ou, no painel por fazenda, `fazenda_id` e `baixa_data` dentro do ciclo dos lotes ativos). Devolver `custo_perdas` e `custo_total_com_perdas`; o custo por arroba usa o total com perdas. Não alterar `valor_compra` dos vivos (a redistribuição feita na chegada da compra fica como está). No painel, exibir "inclui R$ X de perdas (N cabeças)".
- Critério de aceite: lote com 10 animais de R$ 1.000, baixar 1 por morte → `resultado_lote(...)->>'custo_perdas' = '1000.00'` e `custo_total_com_perdas = 10000.00`.
- Esforço: M (depois de INT-02) — Confiança: alta.

### INT-05 — Apagar ou cancelar título com adiantamento compensado deixa o adiantamento consumido
- Severidade: P0
- Cadeia: 1, 2, 5, 7, 9
- Onde: `fn_compra_desfazer_efeitos`, `rpc_excluir_nota_entrada`, `fn_frota_titulo_remove`, `cancelar_nota_saida` **[BANCO]**: todas só recusam título `PAGO`/`RECEBIDO`; `adiantamentos_compensacoes(titulo_tipo, titulo_id)` é vínculo polimórfico sem chave estrangeira; gatilhos de `contas_pagar`/`contas_receber` **[BANCO]** não olham compensações no `DELETE`.
- Hoje: título PENDENTE com compensação parcial pode ser apagado (ou marcado CANCELADO) por essas rotinas; a linha de compensação fica órfã e `adiantamentos.valor_utilizado` continua abatido.
- Na fazenda: adiantei R$ 20.000 ao vendedor de gado, compensei R$ 20.000 numa parcela de R$ 50.000 e depois cancelei a compra: o adiantamento aparece como usado e o fornecedor "não deve nada".
- Correção: gatilho `BEFORE DELETE` e `BEFORE UPDATE OF status` (quando o novo status é `CANCELADO`) em `contas_pagar` e `contas_receber` (`fn_titulo_com_compensacao_protegido`): `IF EXISTS (SELECT 1 FROM adiantamentos_compensacoes c WHERE c.titulo_tipo = <tipo> AND c.titulo_id = OLD.id AND NOT c.estornada) THEN RAISE EXCEPTION 'TITULO_COM_ADIANTAMENTO: este título tem adiantamento compensado. Estorne a compensação em Financeiro > Adiantamentos antes de excluir ou cancelar.' USING ERRCODE = '22023'`. Traduzir a mensagem em `src/lib/estoqueErros.ts`, `src/lib/vendasErros.ts` e no tratamento de erro de `PurchaseManagement/index.tsx`.
- Critério de aceite: compensar parte de um título e chamar `rpc_cancelar_compra_animais` → erro `TITULO_COM_ADIANTAMENTO` e nada alterado (`select valor_utilizado from adiantamentos` igual ao de antes).
- Esforço: P — Confiança: média-alta (lido no banco; não executado).

### INT-06 — Painel executivo: rebanho, recebido e "EBITDA" lidos errado
- Severidade: P0
- Cadeia: 11
- Onde: `src/pages/Dashboard/ExecutiveDashboard.tsx:126-131` (contagem de `animais` sem `deleted_at` nem status), `:169` (tabela `manejo_reproducao`, que não existe no banco **[BANCO]**), `:407` (lotação = cabeças ÷ ha rotulada "UA/ha"), `:410-412` (`financeReceber.find(x => x.status === 'PAGO')`; o status de recebido é `RECEBIDO`), `:414-420` ("EBITDA" = soma de todos os títulos, de qualquer status, inclusive `CANCELADO`).
- Hoje: o card de rebanho conta vendidos, mortos e excluídos; recebido é sempre zero; o "EBITDA Projetado" mistura pendente, pago e cancelado.
- Na fazenda: fazenda com 800 cabeças vivas e 1.200 já vendidas mostra 2.000 cabeças e lotação 2,5 vezes maior.
- Correção: (1) contagem: `supabase.rpc('get_animal_stats', …)` e usar `total_live`; (2) lotação: usar `media_lotacao` de `get_paddock_lotation_summary` (já consultada) em vez de `animalCount / area`; (3) recebido: `'RECEBIDO'`; (4) renomear para "Resultado financeiro (títulos)" e somar só `status <> 'CANCELADO'`, ou ler o DRE (`montarDre`); (5) ECC: `supabase.rpc('get_average_ecc_latest', …)` (existe no banco) e remover a consulta a `manejo_reproducao`.
- Critério de aceite: `animalCount` do painel = `(get_animal_stats(...)->>'total_live')::int`; nenhum 404 de `manejo_reproducao` na rede.
- Esforço: P — Confiança: alta (front lido; tabela ausente conferida no banco).

### INT-07 — Não existe resultado do lote; títulos automáticos nascem sem lote
- Severidade: P1
- Cadeia: 1, 6, 7
- Onde: `rpc_registrar_compra_animais` **[BANCO]** (insere `contas_pagar` sem `lote_id`); `conclude_romaneio` e `registrar_acerto_romaneio` **[BANCO]** (`contas_receber` sem `lote_id`); `financeiro_custo_por_lote` **[BANCO]** (só títulos com `lote_id` ou rateio; cabeças = `status = 'ATIVO'` hoje); `src/pages/Finance/components/CustoPorLote.tsx:31`.
- Hoje: no fluxo padrão (compra → trato → venda) o lote nem aparece em Custo por Lote; se aparecer por rateio manual, depois da venda `cabecas = 0` e `custo_por_cabeca` fica vazio. Receita e custo de consumo nunca se encontram.
- Na fazenda: fechado o lote, o pecuarista não tem onde ver "recebi R$ 460.000, gastei R$ 448.000, sobraram R$ 12.000, R$ 6,30/@".
- Correção:
  1. Função `public.resultado_lote(p_lote_id uuid) RETURNS jsonb` (`STABLE SECURITY DEFINER`, tenant + `fn_pode_modulo('financeiro','read')`). População: animais com `COALESCE(lote_id, lote_saida_id) = p_lote_id`. Devolve: `cabecas_entraram`, `cabecas_atuais`, `vendidas`, `perdas_qtd`; custos por componente (soma de `custo_animais_resumo`); `custo_perdas` (INT-04); `receita` = Σ `animais.valor_venda` dos VENDIDO/ABATIDO; `arrobas_entrada` = Σ `peso_inicial × rc_entrada ÷ 15`; `arrobas_saida` = para vendidos, `romaneios_animais.peso_embarque × rc_saida ÷ 15` (ou a carcaça real rateada quando o romaneio tem `peso_carcaca_kg`), para vivos `peso_atual × rc_saida ÷ 15`; `arrobas_produzidas = arrobas_saida − arrobas_entrada`; `custo_arroba_produzida = (custo_total_com_perdas − aquisicao) ÷ arrobas_produzidas`; `custo_arroba_vendida = custo dos vendidos ÷ arrobas vendidas`; `cabeca_dias` (Σ dias de `vw_frota_estadias_lote`); `custo_cabeca_dia = (custo_total − aquisicao) ÷ cabeca_dias`; `margem = receita − custo dos vendidos − custo_perdas`. `rc_saida` = `fn_pecuaria_parametro(tenant,'rendimentoCarcaca',40,65,52)` (conferir a chave usada em `fazendas.configuracoes.pecuaria`); `rc_entrada = rc_saida − 4` (constante `DIFERENCA_RENDIMENTO_ENTRADA_PP` de `src/utils/zootecnia.ts:378`).
  2. `rpc_registrar_compra_animais`: gravar `lote_id = v_lote_dest` e `data_emissao = v_data_compra` nos títulos; `conclude_romaneio`/`registrar_acerto_romaneio`: `data_emissao = v_chegada` e `lote_id` quando todos os animais do romaneio saem do mesmo lote (senão, linhas em `titulos_rateio_lotes` proporcionais às cabeças por lote).
  3. Tela: `CustoPorLote.tsx` passa a chamar `resultado_lote` por lote (ou uma função de lista `resultado_lotes(p_fazenda_id)` que a aplica a todos os lotes com animais ou saídas nos últimos 24 meses); e `LotManagement.tsx` ganha o bloco "Resultado" no detalhe do lote, só para quem tem `can('financeiro','read')`.
- Critério de aceite: roteiro da seção 6; `select resultado_lote(:lote)->>'margem'` = receita do acerto − custos lançados no teste.
- Esforço: G — Confiança: alta.

### INT-08 — "Custo por arroba" do painel não é custo por arroba produzida
- Severidade: P1
- Cadeia: 6, 10
- Onde: `get_dashboard_custeio` **[BANCO]** (`custo_arroba = SUM(custo) / SUM(peso × rend ÷ 100 ÷ 15)` sobre todos os animais vivos com custo e peso); `src/pages/Bovinocultura/LivestockDashboard.tsx:173-200`; `src/lib/pontoEquilibrio.ts:38-52`. `arrobasProduzidasPorAnimal` (`src/utils/zootecnia.ts:~390`) só é usada no confinamento.
- Hoje: o indicador mistura a arroba comprada com a produzida e o rebanho de cria com o de engorda (bezerro nascido tem custo quase zero e puxa a média para baixo).
- Na fazenda: boi magro comprado a R$ 300/@ viva e engordado a R$ 220/@ produzida aparece como "custo de R$ 270/@". O pecuarista conclui que a engorda custa mais do que custa.
- Correção: em `get_dashboard_custeio` devolver três números com nomes distintos: `custo_arroba_estoque` (o atual, renomeado), `custo_arroba_produzida` = Σ(custo − aquisição) ÷ Σ((peso_atual × rc_saida − peso_inicial × rc_entrada) ÷ 15) só para animais com `peso_inicial > 0` e ganho positivo, e `custo_cabeca_dia` = Σ(custo − aquisição) ÷ Σ dias na fazenda. Aceitar `p_lote_id uuid DEFAULT NULL` e `p_finalidade text DEFAULT NULL` para recortar. No front, trocar o rótulo "Custo/@" por "Custo da @ em estoque" e acrescentar "Custo da @ produzida"; em `PontoEquilibrioPanel.tsx` permitir escolher o lote. Custo de cria (bezerro nascido) continua zero: registrar como limitação conhecida no rótulo ("não inclui custo de cria").
- Critério de aceite: animal de 300 kg comprado por R$ 3.000, hoje com 450 kg e R$ 900 de custos operacionais, rc 52/48: `custo_arroba_produzida = 900 ÷ ((450×0,52 − 300×0,48) ÷ 15) = 900 ÷ 6 = 150,00`.
- Esforço: M — Confiança: alta.

### INT-09 — DRE: compra de gado e de insumo vira despesa do mês; competência cai no dia do lançamento
- Severidade: P1
- Cadeia: 9, 11
- Onde: `src/hooks/report-handlers/financeiroDre.ts:44-75` (todo `contas_pagar` exceto financiamento é despesa; competência = `data_emissao` ou `created_at`). Títulos automáticos sem `data_emissao` **[BANCO]**: `rpc_registrar_compra_animais`, `fn_nota_entrada_gerar_titulo`, `fn_frota_titulo_grava`, `fn_frota_recebivel_grava`, `conclude_romaneio`, `registrar_acerto_romaneio`, `registrar_nota_saida`, `financeiro_conciliar_linha_nova`, `financeiro_contratar_financiamento`. Sem categoria: `fn_nota_entrada_gerar_titulo`, `registrar_nota_saida`.
- Hoje: (a) comprar 500 bois em dezembro lança R$ 1,5 milhão como despesa de dezembro; (b) nota de novembro lançada em 5 de dezembro entra em dezembro; (c) notas de entrada e de saída caem em "Sem categoria".
- Na fazenda: o resultado do ano fica negativo no ano em que se repõe o rebanho e positivo no ano em que se vende, sem relação com o desempenho.
- Correção:
  1. Preencher `data_emissao` em todas as rotinas acima: compra = `data_compra`; nota de entrada = `v_emissao`; Frota = data do documento (`abastecimentos.data`, `manutencao_frota.data_inicio`, `frota_fretes.data`); romaneio = `v_chegada`; nota de saída = `data_emissao` da nota; conciliação = `l.data`; financiamento = data do contrato. Retroativo: `UPDATE … SET data_emissao = <data do documento de origem>` onde `data_emissao IS NULL` e houver vínculo (`compra_id`, `nota_entrada_id`, `romaneio_id`, `nota_saida_id`, `conta_pagar_id` nos documentos da Frota).
  2. Categoria: nota de entrada usa a categoria financeira ligada à categoria do produto de maior valor (`categorias_sistema.categoria_financeira_id`), senão `fn_categoria_financeira(tenant, 'Compra de Insumos', …)`; nota de saída usa `fn_categoria_financeira(tenant, 'Venda de Produtos', …)`.
  3. DRE: separar a linha "(−) Aquisição de animais (investimento em rebanho)" abaixo do resultado operacional, marcando a categoria por `contas_pagar.compra_id IS NOT NULL` (incluir `compra_id` no select). Mostrar "Resultado operacional" (sem aquisição) e "Resultado após reposição". CPV por animal vendido fica para depois de INT-07.
  4. `financeiroDre.ts:130`: trocar `new Date().toISOString().slice(0,10)` por data local (America/Sao_Paulo).
- Critério de aceite: `select count(*) from contas_pagar where data_emissao is null and (compra_id is not null or nota_entrada_id is not null)` = 0; teste unitário de `montarDre` com um título `compra_id` preenchido fora das despesas operacionais.
- Esforço: M — Confiança: alta.

### INT-10 — Abastecimento em posto pago à vista não entra no Financeiro
- Severidade: P1
- Cadeia: 5, 9
- Onde: `src/pages/Fleet/FuelManagement.tsx:371-381` (só chama `registrar_abastecimento_com_titulo` quando "a prazo"); `registrar_abastecimento` **[BANCO]** não cria título nem movimento bancário.
- Hoje: abastecimento externo sem conta a pagar grava só `abastecimentos.valor_total`. A despesa entra no custo da máquina, mas não no caixa, no livro caixa, no LCDPR nem no DRE.
- Na fazenda: R$ 8.000 por mês de diesel em posto, pagos no cartão ou em dinheiro, não aparecem em lugar nenhum do Financeiro; o saldo da conta no sistema fica R$ 8.000 acima do extrato.
- Correção: no formulário, para posto externo, exigir uma das duas opções: "a prazo" (como hoje) ou "à vista" com conta bancária/caixa. Nova função `registrar_abastecimento_a_vista(payload jsonb)` (`SECURITY INVOKER`): chama `registrar_abastecimento`, depois `gerar_conta_pagar_abastecimento(id, tenant, <data do abastecimento>, <método>)` e em seguida `financeiro_baixar_titulos('PAGAR', ARRAY[conta], <conta_bancaria_id>, <data>, 0, 0)`; tudo na mesma transação. Exige `fornecedor_id` (posto). Quem não tem `financeiro:write` não vê a opção à vista e precisa lançar a prazo.
- Critério de aceite: abastecimento externo à vista de R$ 500 → `select count(*) from movimentos_bancarios where titulo_id = (select conta_pagar_id from abastecimentos where id = :id)` = 1 e saldo da conta − 500.
- Esforço: M — Confiança: alta.

### INT-11 — Venda concluída não tem estorno
- Severidade: P1
- Cadeia: 7
- Onde: `cancel_romaneio` **[BANCO]** (`status IN ('Pendente','Em Trânsito')`); não existe função que desfaça `conclude_romaneio`.
- Hoje: romaneio concluído por engano (lote errado, destino errado, animais a mais) só se corrige por SQL: os animais ficam VENDIDO/ABATIDO sem lote, com título a receber e sem caminho de volta. `rpc_soft_delete_animal` recusa animal vendido.
- Na fazenda: concluí o romaneio do lote 3 no lugar do lote 2; 40 bois que estão no pasto constam como abatidos e o rebanho e a lotação ficam errados.
- Correção: `public.estornar_conclusao_romaneio(p_id uuid, p_tenant_id uuid, p_motivo text) RETURNS jsonb` (`SECURITY DEFINER`, `fn_pode_modulo('bovinocultura_romaneios','delete')`, motivo ≥ 5 caracteres). Recusa se: título do romaneio `RECEBIDO` ou com compensação (INT-05); nota de saída não cancelada ligada (`notas_saida.romaneio_id` com `status <> 'canceled'`); período do rebanho fechado na `data_chegada`. Efeitos: título `PENDENTE` apagado; animais VENDIDO/ABATIDO/TRANSFERIDO do romaneio voltam a `EM_TRANSITO`, `baixa_* = NULL`, `valor_venda = NULL`, `lote_id = lote_saida_id` (INT-02), mortos no transporte voltam a `EM_TRANSITO` também; apaga as linhas de `historico_movimentacao_animal` criadas na conclusão (motivo `LIKE 'SAÍDA % — Romaneio <codigo>'`); limpa campos de acerto; romaneio volta a "Em Trânsito"; grava em `romaneio_historico`. Botão "Desfazer conclusão" em `RomaneioManagement.tsx`, com confirmação.
- Critério de aceite: concluir e estornar → `select count(*) from animais where romaneio_id = :id and status <> 'EM_TRANSITO'` = 0; `select count(*) from contas_receber where romaneio_id = :id` = 0.
- Esforço: M — Confiança: alta.

### INT-12 — Período fechado não bloqueia todos os módulos de origem
- Severidade: P1
- Cadeia: 9, 12
- Onde: `check_periodo_aberto_fn` **[BANCO]** (gatilhos em `contas_pagar`, `contas_receber` pela **data de vencimento**, `movimentacoes_estoque`, `notas_fiscais`); `fn_movimento_bancario_regras` (só período com `fazenda_id IS NULL`); `fn_rebanho_periodo_aberto` (gatilhos em `pesagens`, `sanidade`, `eventos_reprodutivos`, `animais.baixa_data`). Sem gatilho de período **[BANCO]**: `abastecimentos`, `manutencao_frota`, `frota_apontamentos`, `frota_fretes`, `lotes_compra`, `notas_entrada`, `notas_saida`, `romaneios`, `historico_movimentacao_animal`, `custos_animal`.
- Hoje: com novembro fechado no contábil ainda dá para (a) criar título emitido em novembro com vencimento em dezembro, mudando o DRE de novembro; (b) lançar abastecimento externo, OS, frete e apontamento datados de novembro, mudando o custo do lote; (c) lançar compra de gado com data de novembro (os títulos vencem depois). Período contábil e período do rebanho são independentes.
- Na fazenda: o contador fecha novembro; em 12 de dezembro alguém aponta 40 horas de trator em novembro e o custo do lote já "fechado" sobe R$ 6.000.
- Correção:
  1. `check_periodo_aberto_fn`: para `contas_pagar`/`contas_receber`, testar duas datas, `COALESCE(data_emissao, created_at::date)` e `data_vencimento` (INSERT e DELETE: as duas; UPDATE: só se mudou valor, emissão, vencimento, categoria ou lote). Usar `(now() AT TIME ZONE 'America/Sao_Paulo')::date` no lugar de `CURRENT_DATE`.
  2. Função genérica `fn_periodo_contabil_por_coluna()` (argumento = nome da coluna de data, mesma técnica de `fn_rebanho_periodo_aberto` com `to_jsonb(NEW)`), ligada por gatilho `BEFORE INSERT OR UPDATE OR DELETE` a: `abastecimentos(data)`, `manutencao_frota(data_inicio)`, `frota_apontamentos(data)`, `frota_fretes(data)`, `lotes_compra(data_compra)`, `notas_entrada(data_entrada)`, `notas_saida(data_emissao)`, `romaneios(data)`.
  3. `fn_movimento_bancario_regras`: considerar também período da fazenda da conta (`contas_bancarias.fazenda_id`).
  4. `rebanho_fechar_periodo`: recusar se o período contábil do mesmo mês estiver aberto? Não: apenas avisar na tela (`RebanhoPeriodTab.tsx`) quando um dos dois está fechado e o outro aberto.
- Critério de aceite: com `periodos_contabeis` de 11/2026 `FECHADO`, `insert into frota_apontamentos (…, data) values (…, '2026-11-20')` falha com `PERIOD_CLOSED`; título com `data_emissao = '2026-11-28'` e vencimento em dezembro falha.
- Esforço: M — Confiança: alta.

### INT-13 — Frete da compra pode entrar duas vezes no custo e no contas a pagar
- Severidade: P1
- Cadeia: 1, 5, 6
- Onde: `PurchaseForm.tsx:711-721, 1006, 1076` (frete FOB entra em `valor_compra` e gera conta do frete); `frota_frete_salvar` **[BANCO]** (frete tipo `COMPRA` com `lote_id` gera outro título); `vw_frota_frete_animal` + `get_dashboard_custeio` **[BANCO]** somam `valor_terceiro` por cabeça. `frota_fretes` não tem coluna de vínculo com `lotes_compra` **[BANCO]**.
- Hoje: nada impede lançar o mesmo frete na compra (FOB) e em Frota > Fretes; o custo por cabeça recebe o frete duas vezes e o Financeiro fica com dois títulos.
- Na fazenda: frete de R$ 6.000 para 100 cabeças vira R$ 120/cab no custo e R$ 12.000 a pagar.
- Correção: `ALTER TABLE frota_fretes ADD COLUMN compra_id uuid REFERENCES lotes_compra(id)`. Em `frota_frete_salvar`, tipo `COMPRA`: aceitar `compra_id`; se a compra tem `frete_por_conta = 'FOB'` e `valor_frete > 0`, recusar `valor_terceiro > 0` com a mensagem "O frete desta compra já foi lançado na compra (FOB). Registre aqui só o transporte próprio, sem valor de terceiro." Em `vw_frota_frete_animal`, excluir fretes cujo `compra_id` aponta para compra FOB com frete. No formulário de frete (`src/pages/Fleet/components/Freights.tsx`), campo "Compra de animais" (lista de `lotes_compra` dos últimos 90 dias) quando o tipo é compra. Na compra, texto de ajuda no campo de frete FOB: "não lance este frete de novo em Frota".
- Critério de aceite: compra FOB com frete de 6.000 + frete `COMPRA` ligado a ela com `valor_terceiro = 6000` → erro; `select count(*) from contas_pagar where descricao ilike '%frete%' and created_at > :inicio` = 1.
- Esforço: M — Confiança: alta quanto à ausência de guarda; depende do uso.

### INT-14 — Mão de obra e despesas rateadas não chegam ao custo zootécnico; rateio aceita título que já é custo por outro caminho
- Severidade: P1
- Cadeia: 6, 9
- Onde: `financeiro_ratear_titulo` **[BANCO]** (aceita qualquer título não cancelado); `get_dashboard_custeio` **[BANCO]** (parâmetro `p_custo_fixo_dia` nunca enviado: `LivestockDashboard.tsx:173-178`, `PontoEquilibrioPanel.tsx:55-60`; nenhuma leitura de `titulos_rateio_lotes`); `RatearLotesPanel.tsx:41-93`.
- Hoje: salário de vaqueiro, arrendamento e energia rateados por lote só aparecem em Financeiro > Custo por Lote. E o rateio aceita o título da compra do gado, da nota de ração e do posto, que já viram custo por `valor_compra`, por consumo e por hora-máquina.
- Na fazenda: R$ 18.000/mês de mão de obra em 600 cabeças = R$ 1,00/cab/dia que o custo por arroba ignora; em 120 dias são R$ 120/cab, cerca de R$ 20/@ produzida.
- Correção:
  1. Regra de elegibilidade (função `fn_titulo_rateavel(p_id uuid) RETURNS boolean`): `compra_id IS NULL AND financiamento_id IS NULL AND` não referenciado por `abastecimentos.conta_pagar_id`, `manutencao_frota.conta_pagar_id`, `frota_fretes.conta_pagar_id`, `frota_documentos` (se tiver coluna de título) `AND` (`nota_entrada_id IS NULL OR NOT EXISTS (item da nota com is_storable)`).
  2. `financeiro_ratear_titulo` e o gatilho de `contas_pagar.lote_id` recusam título não elegível: "Este título já entra no custo do lote por outro caminho (compra de animais, consumo de estoque ou máquina)."
  3. Componente `DESPESA` de `vw_custo_animal_lancamentos` (INT-02): para cada título elegível com lote (direto ou por `titulos_rateio_lotes`), `COALESCE(valor_original, valor_total) × percentual ÷ 100`, dividido igualmente entre os animais presentes no lote em `COALESCE(data_emissao, created_at::date)`; sem animal presente, a despesa fica fora e aparece em `resultado_lote` como `despesas_sem_animais`.
  4. Rateio recorrente: fora do escopo; documentar que mão de obra mensal precisa ser rateada a cada mês.
- Critério de aceite: título de R$ 3.000 "Mão de obra" com lote de 30 animais → `select sum(despesas) from custo_animais_resumo(:t, null, :lote)` = 3000; `financeiro_ratear_titulo('PAGAR', <título com compra_id>, …)` falha.
- Esforço: M — Confiança: alta.

### INT-15 — Saída manual de estoque apropriada ao lote usa as cabeças de hoje e ignora estorno
- Severidade: P2
- Cadeia: 6
- Onde: `src/lib/movimentacaoEstoque.ts:58-63`, `src/components/Forms/MovementForm.tsx:620-655` (grava `lote_pecuario_id`); leitores `margem_romaneio` **[BANCO]** e `AnimalDetail.tsx:257-317`.
- Hoje: a saída apropriada ao lote é dividida pelas cabeças vivas hoje; SAIDA estornada continua somando; `registrar_movimentacao_estoque` não valida se o lote é do tenant.
- Na fazenda: 20 sacos de sal apropriados quando o lote tinha 100 cabeças; hoje restam 10: cada uma aparece com o custo de 2 sacos.
- Correção: coberto por INT-02 (componente `ESTOQUE`, rateio por presença na data e exclusão de estornadas). Em `registrar_movimentacao_estoque`, validar `lote_pecuario_id`/`animal_id` contra o tenant e recusar os dois ao mesmo tempo.
- Critério de aceite: saída de R$ 1.000 apropriada ao lote com 10 animais presentes na data → cada animal recebe R$ 100 em `vw_custo_animal_lancamentos`, mesmo depois de 5 saírem do lote; após estornar a saída, zero.
- Esforço: P (dentro de INT-02) — Confiança: alta.

### INT-16 — Morte no transporte da compra não corrige os números do lote
- Severidade: P2
- Cadeia: 1
- Onde: `rpc_concluir_compra_animais` **[BANCO]** (redistribui `animais.valor_compra`; não toca `lotes.quantidade_recebida`, `custo_por_cabeca`, `peso_entrada`); exibição em `src/pages/Bovinocultura/LotManagement.tsx:1418-1449`.
- Hoje: compra de 10 com 1 morte: animais vivos ficam com custo ÷ 9, mas o cartão do lote mostra custo ÷ 10 e 10 recebidos. Os campos `lotes.custo_total_aquisicao`/`custo_por_cabeca` também não mudam em transferência entre lotes, baixa ou venda, e podem ser digitados à mão (`LotForm.tsx:1283`).
- Na fazenda: o cartão do lote diz R$ 3.000/cab; o custo real dos vivos é R$ 3.333.
- Correção: parar de exibir os campos gravados. `LotManagement.tsx` passa a mostrar aquisição = Σ `valor_compra` dos animais do lote (vem de `resultado_lote`/`custo_animais_resumo`) e cabeças = contagem viva. Manter as colunas só como registro da nota (rótulo "Valor da nota" no `LotForm`), sem cálculo. Em `rpc_concluir_compra_animais`, quando houver mortos, atualizar `lotes.custo_por_cabeca = round(custo_total_aquisicao ÷ (quantidade_recebida − mortos), 2)` para o intervalo até a tela mudar.
- Critério de aceite: após chegada com 1 morto em 10, o cartão do lote mostra 9 cabeças e o mesmo custo por cabeça de `select avg(valor_compra) from animais where lote_id = :l and status in ('ATIVO','QUARENTENA')`.
- Esforço: P — Confiança: alta.

### INT-17 — Custo de sanidade usa custo médio diferente do que o estoque baixou
- Severidade: P2
- Cadeia: 3
- Onde: `register_health_event` **[BANCO]** (lê `produtos.custo_medio`); gatilho `trg_auto_custo_sanidade_animais` → `fn_calcular_custo_sanidade_animal` **[BANCO]** (regrava com a média de todos os depósitos em `saldos_estoque`, e roda também em `UPDATE OF produto_id, quantidade_dose`); a SAIDA usa o custo médio **do depósito** (`fn_movimentacao_prepara` **[BANCO]**).
- Hoje: com dois depósitos de custos médios diferentes, o custo gravado no animal difere do valor que saiu do razão; e qualquer UPDATE futuro de dose reprecifica pelo custo de hoje.
- Na fazenda: vacina a R$ 2,00 no depósito da sede e R$ 2,60 no retiro; manejo no retiro de 500 doses baixa R$ 1.300 do estoque e grava R$ 1.150 no custo dos animais.
- Correção: em `register_health_event` e `rpc_confirm_health_event`, inserir a SAIDA **antes** das linhas de `sanidade_animais`, com `RETURNING custo_unitario INTO v_custo_medio`, e gravar esse valor em `valor_unitario_aplicado` (para produto não estocável, manter `produtos.custo_medio`). Alterar `fn_calcular_custo_sanidade_animal` para só calcular quando `NEW.valor_unitario_aplicado IS NULL` e remover o `OR UPDATE` do gatilho (`CREATE TRIGGER … BEFORE INSERT`).
- Critério de aceite: após um manejo, `select sum(valor_total_aplicado) from sanidade_animais where sanidade_id = :s` = `select quantidade * custo_unitario from movimentacoes_estoque where origem_destino like '%[REF:' || :s || ']%' and tipo = 'SAIDA'` (tolerância de R$ 0,01).
- Esforço: P — Confiança: alta.

### INT-18 — Datas em UTC: depois das 21h o servidor já está no dia seguinte
- Severidade: P2
- Cadeia: 12
- Onde: fuso do banco = `UTC` **[BANCO]** (`current_setting('TimeZone')`). `CURRENT_DATE` em: `conclude_romaneio` (chegada padrão, checagem de data futura, vencimento), `register_health_event` (data futura), `rpc_delete_health_event` (data do estorno), `fn_os_item_baixa_estoque` (data da saída da peça), `registrar_nota_saida` (emissão padrão, crédito), `check_periodo_aberto_fn` (bloqueio automático), `get_dashboard_custeio` (dias na fazenda), `get_dashboard_resumo` (carência). No front: `financeiroDre.ts:130`, `financeiro.ts:40` (`toISOString`).
- Hoje: entre 21h e meia-noite (horário de Brasília) essas rotinas tratam "hoje" como amanhã: aceitam data de amanhã como não futura e gravam chegada/estorno com a data do dia seguinte. As rotinas mais novas já usam `(now() AT TIME ZONE 'America/Sao_Paulo')::date`.
- Na fazenda: romaneio concluído às 22h de 30/11 grava chegada e baixa em 01/12: a venda cai em dezembro e o título vence um dia depois.
- Correção: criar `public.fn_hoje() RETURNS date LANGUAGE sql STABLE AS $$ SELECT (now() AT TIME ZONE 'America/Sao_Paulo')::date $$` e substituir `CURRENT_DATE` por `public.fn_hoje()` nas funções listadas (partindo da definição viva de cada uma). No front, usar o utilitário de data local já existente (`getTodayStr`, usado em `bovinocultura.ts:815`).
- Critério de aceite: `select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and pg_get_functiondef(p.oid) ~* '\mcurrent_date\M' and p.prokind = 'f'` cai para as funções que só comparam prazos de dias (listar as remanescentes e justificar).
- Esforço: M — Confiança: alta.

### INT-19 — Estorno pelo Estoque desfaz a baixa de outro módulo sem desfazer o documento
- Severidade: P1
- Cadeia: 3, 4, 5, 7
- Onde: `estornar_movimentacao` **[BANCO]** (aceita qualquer ENTRADA/SAIDA; a única guarda é `trg_03_frota_protege_saida_da_os`, para `manutencao_item:`); tela `src/pages/Inventory/MovementManagement.tsx:902-907` esconde o botão só para origem contendo `[REF:`, `Nota Fiscal`, `Manejo` ou `Trato`.
- Hoje: a saída de diesel de um abastecimento (`origem_destino = 'Abastecimento: <máquina>'`) e a entrada de barter mostram o botão "Estornar": o combustível volta ao tanque e o abastecimento continua com custo. Pela API, o mesmo vale para trato e manejo (e um `estornar_trato` posterior devolveria o estoque de novo). O estorno de `rpc_delete_health_event` não usa o marcador `estorno_de:`, então a saída original continua "estornável".
- Na fazenda: estorno de 300 L pelo Estoque: tanque volta, mas a máquina segue com R$ 1.800 de combustível e o custo do lote não muda.
- Correção: generalizar a guarda. Substituir `fn_frota_protege_saida_da_os` por `fn_movimentacao_protege_documento()` no mesmo gatilho (`BEFORE INSERT … WHEN (NEW.observacao LIKE 'estorno_de:%')`): buscar a linha original e recusar, salvo `current_setting('tauze.estorno_pelo_documento', true) = '1'`, quando `observacao` começa com `manutencao_item:`, `abastecimento_id:`, `trato_id:` ou quando `origem_destino` contém `[REF:`, começa com `Nota Fiscal ` ou `Nota Fiscal Saída `. Mensagem por tipo ("exclua o abastecimento em Frota > Abastecimentos", "estorne o trato em Nutrição", "exclua o manejo em Sanidade", "exclua/cancele a nota"). Em `rpc_delete_health_event`, gravar o estorno com `observacao = 'estorno_de:' || m.id` (definindo `tauze.estorno_pelo_documento`), como já fazem `excluir_abastecimento` e as notas. Na tela, esconder o botão também para `Abastecimento:` e barter.
- Critério de aceite: `select estornar_movimentacao(<saída de abastecimento>, :t)` devolve `success = false` com a mensagem; `excluir_abastecimento` continua funcionando.
- Esforço: P — Confiança: alta.

### INT-20 — Operações sem idempotência no servidor
- Severidade: P2
- Cadeia: 12
- Onde **[BANCO]**: `registrar_abastecimento`, `registrar_nota_saida` (número automático quando vazio), `rpc_registrar_compra_animais` sem NF (a duplicidade só é barrada por NF + fornecedor; não há índice único em `lotes_compra`), `financeiro_criar_parcelado`, `frota_frete_salvar`, `registrar_adiantamento`, `rpc_baixar_animal` (este é idempotente pelo status). Têm chave: `apply_nutrition_feed`, `register_reproduction_event_idem`, `relocate_animals_idem` (tabelas `nutricao_idempotencia`, `operacao_idempotencia`).
- Hoje: duplo clique com rede lenta ou reenvio após queda cria dois abastecimentos (duas baixas de diesel), duas notas de saída ou duas compras sem NF. A proteção hoje é só o botão desabilitado.
- Na fazenda: 400 L abastecidos uma vez baixam 800 L do tanque.
- Correção: reutilizar `operacao_idempotencia (tenant_id, chave, resultado)`. Criar invólucros `*_idem(p_chave text, …)` no padrão de `relocate_animals_idem` para abastecimento, nota de saída, compra de animais, título parcelado, frete e adiantamento; o front gera `crypto.randomUUID()` ao abrir o formulário e reenvia a mesma chave. Índice único parcial em `lotes_compra (tenant_id, fornecedor_id, nota_fiscal) WHERE nota_fiscal IS NOT NULL AND status <> 'CANCELADO'`.
- Critério de aceite: duas chamadas com a mesma chave devolvem o mesmo id e `count(*)` de `abastecimentos` sobe 1.
- Esforço: M — Confiança: alta.

### INT-21 — "Rebanho" tem cinco definições
- Severidade: P2
- Cadeia: 11, 12
- Onde: `get_animal_stats.total_live` = ATIVO, QUARENTENA, EM_EMBARQUE, EM_TRANSITO; `get_dashboard_resumo` e `get_dashboard_custeio` = ATIVO, QUARENTENA; `financeiro_custo_por_lote`, `financeiro_projecao_vendas`, `rebanho_fechar_periodo`, `vw_lotes_simulador` = só ATIVO; `ExecutiveDashboard.tsx:126` = todas as linhas **[BANCO]/[FRONT]**.
- Hoje: o número de cabeças muda conforme a tela; animal em embarque existe para a lista e não existe para o custo.
- Na fazenda: 1.000 cabeças, 40 em embarque e 20 em quarentena: as telas mostram 1.000, 960 e 940.
- Correção: `public.fn_no_rebanho(p_status text) RETURNS boolean IMMUTABLE` = `upper(p_status) IN ('ATIVO','QUARENTENA','EM_EMBARQUE','EM_TRANSITO')` e `public.fn_no_pasto(p_status text)` = `IN ('ATIVO','QUARENTENA')`. Usar `fn_no_rebanho` em toda contagem de cabeças e custo (animal embarcado ainda é da fazenda até a conclusão) e `fn_no_pasto` em lotação e destinatários de trato/manejo. Trocar os filtros nas funções listadas e em `ExecutiveDashboard` (INT-06).
- Critério de aceite: `get_animal_stats->total_live`, `get_dashboard_resumo->cabecas` e a foto de `rebanho_fechar_periodo` devolvem o mesmo número para a mesma fazenda.
- Esforço: M — Confiança: alta.

### INT-22 — Faturamento de Vendas, receita do Financeiro e valor dos romaneios não batem
- Severidade: P2
- Cadeia: 7, 11
- Onde: `get_sales_performance` **[BANCO]** e `SalesDashboard.tsx:93-111` (pedidos `delivered`); DRE (títulos); `RomaneioManagement` (`valorDoRomaneio`). O pedido da venda de gado só nasce em `registrar_nota_saida`, e a nota ligada ao romaneio não confere o valor com o título.
- Hoje: venda de gado sem nota de saída não entra no faturamento comercial; com nota de valor diferente do acerto, cada tela mostra um número.
- Na fazenda: três romaneios de R$ 400.000 no mês, um deles sem nota: Vendas mostra R$ 800.000, Financeiro R$ 1.200.000.
- Correção: (1) em `registrar_nota_saida` com `romaneio_id`, recusar `valor_total` diferente de `COALESCE(valor_bruto, valor_estimado)` do romaneio além de R$ 0,05, com mensagem pedindo o acerto antes; (2) `get_sales_performance` soma também romaneios Concluídos de ABATE/VENDA sem pedido (`NOT EXISTS pedidos_venda.romaneio_id`), pelo `COALESCE(valor_liquido, valor_estimado)`; (3) `registrar_acerto_romaneio` atualiza `pedidos_venda.valor_total` do pedido ligado.
- Critério de aceite: `faturamento_total` do mês = soma dos títulos a receber emitidos no mês com `romaneio_id` ou `nota_saida_id`.
- Esforço: M — Confiança: média (regra de desconto/Funrural entre bruto e líquido precisa de decisão do dono).

### INT-23 — Indicador de fluxo de caixa lê títulos; livro caixa lê movimentos
- Severidade: P2
- Cadeia: 9, 11
- Onde: `calculate_cash_flow_summary`, `financeiro_resumo_titulos` **[BANCO]**; `financeiro.ts:95-98`; contraste `financeiro_livro_caixa` (movimentos).
- Hoje: adiantamento em dinheiro, transferência entre contas, ajuste de saldo, crédito de financiamento e estorno em mês diferente entram no saldo e no livro caixa, mas não em "entradas/saídas do mês". Título quitado por adiantamento conta como recebido no mês da compensação com valor zero.
- Na fazenda: recebi R$ 200.000 de adiantamento em novembro: o saldo sobe, "entradas do mês" não.
- Correção: reescrever `calculate_cash_flow_summary` sobre `movimentos_bancarios` do mês (America/Sao_Paulo), excluindo `transferencia_id IS NOT NULL`: `inMonth = Σ CREDITO`, `outMonth = Σ DEBITO`, mais `por_origem` (PAGAR, RECEBER, ADIANTAMENTO, AJUSTE, ESTORNO). Filtro de fazenda pela conta (mesma regra de `get_banking_consolidated_balance`).
- Critério de aceite: `inMonth − outMonth` = variação de `Σ saldo_atual` no mês (sem transferências), conferida contra `financeiro_livro_caixa`.
- Esforço: P — Confiança: alta.

### INT-24 — Fechamento do rebanho grava a foto do dia do clique
- Severidade: P2
- Cadeia: 8, 9
- Onde: `rebanho_fechar_periodo` **[BANCO]** (`cabecas_ativas` = contagem atual de ATIVO).
- Hoje: fechar novembro em 10 de dezembro grava o rebanho de 10 de dezembro; não guarda entradas, saídas, mortes, peso nem valor do rebanho.
- Na fazenda: o "estoque final de novembro" inclui 60 bois comprados em 5 de dezembro.
- Correção: calcular na data-limite (`v_fim − 1`): cabeças = animais com `created_at::date < v_fim AND (baixa_data IS NULL OR baixa_data >= v_fim) AND deleted_at IS NULL`; incluir no `resumo`: `entradas_compra`, `nascimentos`, `vendas_abates`, `mortes`, `outras_baixas` do mês, `peso_total_kg` (última pesagem até a data) e, depois de INT-02, `custo_acumulado`. Conferência: estoque inicial + entradas − saídas = estoque final; divergência vira aviso na tela.
- Critério de aceite: fechar um mês antigo duas vezes em dias diferentes produz o mesmo `resumo`.
- Esforço: M — Confiança: alta.

### INT-25 — Transferência sem fazenda de destino é gravada como abate
- Severidade: P2
- Cadeia: 7, 8
- Onde: `conclude_romaneio` **[BANCO]**: no ramo geral, `baixa_tipo = CASE v_destino WHEN 'VENDA' THEN 'VENDA' ELSE 'ABATE' END` e `baixa_motivo = 'Abate — Romaneio …'` também para `TRANSFERENCIA` sem `fazenda_destino_id` (status `TRANSFERIDO`). No ramo com fazenda destino não há linha em `historico_movimentacao_animal`.
- Hoje: animal transferido para fora aparece com tipo de baixa "ABATE"; transferência interna não deixa registro de saída do lote, e o animal sem linha de entrada no lote antigo perde a estadia (fica fora do rateio de maquinário daquele lote).
- Na fazenda: 30 novilhas transferidas para a fazenda do sócio entram na estatística de abate.
- Correção: `baixa_tipo = CASE v_destino WHEN 'VENDA' THEN 'VENDA' WHEN 'TRANSFERENCIA' THEN 'TRANSFERENCIA' ELSE 'ABATE' END` e motivo "Transferência — Romaneio …"; gravar o histórico (lote de origem, fazenda de origem e destino) também na transferência interna. Conferir se algum `CHECK` em `animais.baixa_tipo` limita os valores.
- Critério de aceite: romaneio de transferência concluído → `select distinct baixa_tipo from animais where romaneio_id = :id` = `TRANSFERENCIA` (ou `NULL` na interna) e existe linha de histórico por animal.
- Esforço: P — Confiança: alta no banco; a tela pode impedir o destino vazio (não verifiquei).

### INT-26 — Custo de serviço do manejo e da reprodução fora do custo do animal
- Severidade: P2
- Cadeia: 3, 6
- Onde: `register_health_event` **[BANCO]** (com produto, `sanidade.custo` é sobrescrito pela soma dos animais; sem produto, o valor digitado fica só em `sanidade.custo`); `get_dashboard_custeio` **[BANCO]** lê só `sanidade_animais`; `eventos_reprodutivos.custo` só no dossiê.
- Hoje: honorário de veterinário, exame e IATF lançados como custo do manejo não entram no custo por arroba; e, quando há produto, o campo de custo digitado é descartado sem aviso.
- Na fazenda: R$ 2.500 de honorário num manejo de 500 cabeças (R$ 5/cab) fora do custo.
- Correção: componentes `SANIDADE_SERVICO` e `REPRODUCAO` de INT-02. Em `sanidade`, nova coluna `custo_servico numeric DEFAULT 0` preenchida pelo campo da tela (hoje `custo`) também quando há produto; `sanidade.custo` = produtos + serviço. `HealthForm` rotula o campo "Custo de serviço (honorário, exame)".
- Critério de aceite: manejo com produto (R$ 300) e serviço (R$ 200) em 10 animais → cada animal com R$ 50 em `vw_custo_animal_lancamentos`.
- Esforço: P — Confiança: alta.

### INT-27 — Custo de pasto não chega ao animal
- Severidade: P2
- Cadeia: 5, 6
- Onde: `vw_frota_rateio` **[BANCO]** (destino `PASTO` quando o apontamento não tem lote); `vw_frota_maquinario_animal` só `lote_id IS NOT NULL`; reforma (`reformas_pasto`, `register_pasture_renovation_step`) sem ligação com custo de animal.
- Hoje: roçada, adubação e reforma apontadas ao pasto ficam num relatório da Frota e do pasto; quem pastejou não recebe o custo.
- Na fazenda: R$ 40.000 de adubação num pasto que engordou 200 bois: R$ 200/cab fora do custo.
- Correção: visão `vw_pasto_estadias` a partir de `pasto_movimentacoes` (entrada/saída por animal); componente `PASTO` em INT-02: apontamento com `pasto_id` e sem lote rateado por cabeça-dia entre os animais presentes no pasto nos 365 dias seguintes à data (diferimento simples; parâmetro `pecuaria.diasDiferimentoPasto`, padrão 365). Decisão de negócio pendente: prazo de diferimento da reforma.
- Critério de aceite: apontamento de R$ 3.650 em pasto com 10 animais presentes o ano todo → R$ 1,00/cab/dia.
- Esforço: G — Confiança: média (depende da qualidade de `pasto_movimentacoes`).

### INT-28 — Projeção de venda usa preço digitado; ponto de equilíbrio não recorta por lote
- Severidade: P2
- Cadeia: 10
- Onde: `financeiro_projecao_vendas` **[BANCO]** (`f.valor_arroba_venda`, `gmd_alvo` ou 0,8, `rendimento_carcaca` da fazenda ou 52); `src/pages/Market/components/PontoEquilibrioPanel.tsx:43-112`.
- Hoje: a projeção do fluxo de caixa ignora a cotação que o próprio Mercado coleta e o GMD real; o ponto de equilíbrio usa custo real, mas do rebanho inteiro.
- Na fazenda: preço cadastrado de R$ 300 com a arroba a R$ 330: o caixa projetado de 200 bois sai R$ 114.000 abaixo.
- Correção: `financeiro_projecao_vendas`: preço = `COALESCE(f.valor_arroba_venda, <última cotação de boi gordo em market_quotes>)` e devolver `preco_fonte` ('fazenda' | 'mercado'); GMD = `COALESCE(GMD real do lote por calculate_lotes_gmd, l.gmd_alvo, 0.8)`; rendimento = parâmetro `fazendas.configuracoes.pecuaria` (mesma fonte de `useParametrosPecuaria`). Ponto de equilíbrio: seletor de lote, chamando `get_dashboard_custeio(…, p_lote_id)` (INT-08).
- Critério de aceite: sem preço na fazenda, `preco_arroba` = cotação mais recente e `preco_fonte = 'mercado'`.
- Esforço: M — Confiança: alta.

### INT-29 — O repositório não reconstrói o banco
- Severidade: P2
- Cadeia: 12
- Onde: 18 migrations com `pg_get_functiondef` + `replace` (lista na seção 5); comparação de corpo: 261 funções iguais, 49 diferentes do último `CREATE` do repositório; 25 funções só no banco.
- Hoje: "a última migration vence" não é verdade para funções críticas (`rpc_registrar_compra_animais`, `conclude_romaneio`, `apply_nutrition_feed`, `register_health_event`, `get_dashboard_custeio`, `estornar_movimentacao`…). Quem corrigir a partir do arquivo perde guardas de permissão e de tenant aplicadas depois.
- Na fazenda: risco de regressão de segurança ou de regra em toda correção de servidor.
- Correção: gerar uma linha de base: `supabase/migrations/20261218090000_baseline_funcoes.sql` com `pg_get_functiondef` de todas as funções públicas (script `scripts/dump-funcoes.cjs` usando `npx supabase db query --linked`), e adotar a regra "toda alteração de função é um `CREATE OR REPLACE` completo, nunca `replace` em texto". Incluir as 25 funções órfãs. Teste de CI opcional comparando corpo normalizado repo × banco.
- Critério de aceite: o script de comparação (corpo normalizado) devolve 0 diferenças.
- Esforço: M — Confiança: alta.

### INT-30 — Acabamento
- Severidade: P3
- Cadeia: 12
- Onde / Hoje / Correção:
  - Três convenções de status: animais e títulos em MAIÚSCULAS; romaneios "Concluído"/"Em Trânsito"; Frota e Vendas em inglês minúsculo (`cancelled`, `canceled`, `delivered`). `get_sales_performance` já aceita três grafias de cancelado. Correção: documentar em `docs/` e padronizar novos campos em MAIÚSCULAS.
  - Funções sem uso no front e com regra antiga **[BANCO]**: `rpc_apply_bulk_management` (sanidade com status "Concluído", sem baixa nem custo), `processar_entrada_nfe` (título sem vínculo), `recalcular_custos_animal`/`trigger_recalcular_custeio_animal` (reescrevem custo histórico; sem gatilho hoje), `process_fifo_movement`, `execute_stock_transfer`, `transfer_inventory_transaction`. Correção: `REVOKE EXECUTE … FROM authenticated` e remover após conferir que não há chamada.
  - `rpc_delete_health_event` deixa `sanidade.custo` preenchido na linha excluída. Correção: zerar no cancelamento.
  - Compra de animais cria `notas_entrada` sem itens; apagá-la pela tela de Compras não desfaz a compra. Correção: `rpc_excluir_nota_entrada` recusa nota referenciada por `lotes_compra.nota_entrada_id` ("exclua a compra em Bovinocultura > Compras").
  - Soma das parcelas da nota de entrada só é conferida com Funrural. Correção: avisar (não bloquear) quando `Σ parcelas ≠ valor_total − retenções`.
  - Colunas da migration `20260627000000_add_carencia_leite_to_sanidade.sql` (`bloquear_romaneio`, `data_liberacao`, `gerar_documento`, `notificar_fim_carencia`) não existem no banco e não são usadas.
- Critério de aceite: cada item conferido por `grep` e por consulta ao catálogo.
- Esforço: P — Confiança: alta.

---

## 5. Migrations e drift

**Escritas e não aplicadas:** nenhuma função, visão ou tabela das migrations recentes (20261208 a 20261217) está ausente no banco. As migrations que a memória do projeto marcava como pendentes (`20261210100000`–`190000`, `20261209100000`/`110000` do LCDPR, permissão `logistica` do Estoque) estão aplicadas (funções e colunas presentes).

Ausências antigas, sem impacto:

| Objeto | Arquivo | Situação |
|---|---|---|
| `sanidade.bloquear_romaneio`, `data_liberacao`, `gerar_documento`, `notificar_fim_carencia` | `20260627000000_add_carencia_leite_to_sanidade.sql` | colunas não existem; sem uso no código |
| função `process_billing_status` | `20260620000000_billing_cron.sql` | não existe no banco |
| função `trg_valida_femea_reproducao` | `20260628000010_pecuaria_security_and_performance_audit.sql` | não existe (substituída por `trg_reproducao_exige_permissao`) |
| função `update_animal_peso_atual` | `20260628000005_pecuaria_event_sourcing.sql` | não existe (substituída por `trg_sincroniza_peso_animal`) |
| tabela `pesagens_animal` | `20260629000003_pecuaria_bi_engine_fixes.sql` | não existe |
| gatilho `update_estoque_ncms_modtime` | `20260524000001_create_estoque_ncms.sql` | não existe |
| tabela `manejo_reproducao` | (nenhuma migration) | consultada em `ExecutiveDashboard.tsx:169`; não existe |

**Drift inverso (no banco, sem migration):** `check_deposito_compatibilidade`, `delete_demo_tenant`, `get_auth_tenant`, `get_average_ecc_latest`, `get_average_weight_latest`, `get_company_global_metrics`, `get_default_tenant`, `get_esg_carbon_balance`, `get_fleet_fuel_kpis`, `get_ia_monte_carlo_projection`, `get_livestock_metrics`, `get_manutencao_stats`, `get_my_tenant_id`, `get_paddock_support_capacity`, `get_saas_global_metrics`, `get_total_bank_balance`, `get_total_inventory_value`, `is_admin_check`, `process_fifo_movement`, `register_reproduction_events_batch`, `rpc_execute_protocol_step`, `set_lotes_updated_at`, `update_animal_farm_from_lot`, `update_lot_and_animals_farm`, `update_user_views_modtime`.

**Migrations que reescrevem funções por texto** (o corpo vivo difere do último `CREATE` do repositório): `20260908170000`, `20260908180000`, `20261206170000`, `20261206210000` (duas), `20261207103000`, `20261207108000`, `20261207110000`, `20261207170000`, `20261207210000`, `20261208100000`, `20261211140000` (duas), `20261213200000`, `20261214160000`, `20261214200000`, `20261214600000`, `20261215100000`.

Funções com corpo vivo diferente do repositório que este relatório manda alterar: `apply_nutrition_feed`, `cancel_romaneio`, `conclude_romaneio`, `encerrar_ciclo_confinamento`, `estornar_movimentacao`, `get_dashboard_custeio`, `register_health_event`, `registrar_acerto_romaneio`, `rpc_baixar_animal`, `rpc_concluir_compra_animais`, `rpc_confirm_health_event`, `rpc_delete_health_event`, `rpc_registrar_compra_animais`, `check_periodo_aberto_fn`.

---

## 6. Roteiro de teste ao vivo de ponta a ponta

Ambiente: tenant de QA (`ad7620c4…`, ver memória do projeto), fazenda de teste, prefixo `ZZI` em tudo. Substituir `:t` (tenant), `:lote`, `:compra`, `:rom` nas consultas. Depois de INT-02 e INT-07, cada passo ganha a conferência de `resultado_lote`.

| # | Ação na tela | O que conferir | Consulta |
|---|---|---|---|
| 0 | Criar lote "ZZI Engorda", depósito com 1.000 kg de ração a R$ 2,00 e 50 doses de vacina a R$ 3,00 (nota de entrada em Compras, 2 parcelas) | 2 entradas no razão; saldo = razão; 2 títulos PENDENTE ligados à nota | `select tipo, quantidade, custo_unitario from movimentacoes_estoque where origem_destino like 'Nota Fiscal ZZI%';` · `select count(*), sum(valor_total) from contas_pagar where nota_entrada_id = :nota;` |
| 1 | Compra de 10 cabeças (R$ 30.000, frete FOB R$ 1.000, comissão R$ 500, 2 parcelas, lote ZZI) | 10 animais QUARENTENA com `valor_compra = 3150`; 10 pesagens de entrada; 4 títulos somando R$ 31.500 | `select count(*), min(valor_compra), max(valor_compra), min(status) from animais where lote_compra_id = :compra;` · `select count(*), sum(valor_total) from contas_pagar where compra_id = :compra;` |
| 2 | Registrar chegada com peso total e 1 morte no transporte | 9 ATIVO com `valor_compra = 3500`; 1 MORTO com causa "Transporte"; quebra calculada | `select status, count(*), avg(valor_compra) from animais where lote_compra_id = :compra group by 1;` |
| 3 | Lançar trato de 90 kg no lote | 1 SAIDA de 90 kg (R$ 180); 9 linhas em `custos_animal` de R$ 20 | `select sum(valor_total_aplicado), count(*) from custos_animal where lote_id = :lote;` · `select quantidade, custo_unitario from movimentacoes_estoque where observacao like 'trato_id:%' order by created_at desc limit 1;` |
| 4 | Vacinar o lote (1 dose por animal) | 9 linhas em `sanidade_animais` de R$ 3; SAIDA de 9 doses; `sanidade.custo = 27` | `select sum(sa.valor_total_aplicado), s.custo from sanidade s join sanidade_animais sa on sa.sanidade_id = s.id where s.lote_id = :lote group by s.custo;` |
| 5 | Apontar 2 h de trator ao lote (Frota) e abastecer a máquina na bomba interna | apontamento com `custo_total` preenchido; rateio em 9 animais; SAIDA de diesel | `select count(*), sum(custo_rateado) from vw_frota_maquinario_animal where lote_id = :lote;` |
| 6 | Pesar os 9 animais 30 dias depois (+30 kg) | `peso_atual` atualizado; GMD 1,0 | `select avg(peso_atual - peso_inicial) from animais where lote_id = :lote;` |
| 7 | Conferir o custo no painel de Bovinocultura | custo total = 9 × 3.500 + 180 + 27 + maquinário | `select get_dashboard_custeio(:t, :fazenda, 52, 300);` (logado) |
| 8 | Romaneio de abate com os 9, embarcar, transitar, concluir | animais ABATIDO, `baixa_data`, `lote_id` nulo; 1 título a receber pelo estimado | `select status, count(*) from animais where romaneio_id = :rom group by 1;` · `select valor_total, status, data_vencimento from contas_receber where romaneio_id = :rom;` |
| 9 | Lançar o acerto (carcaça, preço, Funrural) | título atualizado para o líquido; `valor_venda` por animal somando o líquido | `select (select sum(valor_venda) from animais where romaneio_id = :rom) = (select valor_liquido from romaneios where id = :rom);` |
| 10 | Emitir a nota de saída do romaneio e abrir os detalhes | **hoje**: margem só sobre aquisição (INT-01). **Depois**: margem = líquido − (31.500 + 180 + 27 + maquinário) | `select margem_romaneio(:rom);` |
| 11 | Baixar o título a receber e as parcelas da compra numa conta bancária | movimentos de crédito e débito; saldo da conta = saldo anterior + líquido − 31.500 | `select tipo, sum(valor) from movimentos_bancarios where data = current_date and tenant_id = :t group by 1;` · `select saldo_atual from contas_bancarias where id = :conta;` |
| 12 | Livro caixa e DRE do período | livro caixa com as mesmas linhas do passo 11; DRE com a venda e as compras (hoje a compra de gado entra como despesa, INT-09) | `select * from financeiro_livro_caixa(current_date - 1, current_date, :conta);` |
| 13 | Estornos, na ordem inversa: estornar baixas; cancelar nota; (depois de INT-11) desfazer a conclusão; estornar trato; excluir manejo; excluir abastecimento | estoque volta ao saldo do passo 0; `custos_animal` e `sanidade_animais` vazios para o lote; títulos removidos | `select p.nome, s.quantidade, (select sum(case when tipo = 'ENTRADA' then quantidade else -quantidade end) from movimentacoes_estoque m where m.produto_id = s.produto_id and m.deposito_id = s.deposito_id) as razao from saldos_estoque s join produtos p on p.id = s.produto_id where p.nome like 'ZZI%';` |
| 14 | Limpeza | sem resíduo `ZZI` | script de limpeza no padrão de `scripts/limpar-zzb-teste.sql` (termina em ROLLBACK; o dono troca por COMMIT) |

Conferências de fechamento (valem a qualquer momento):
```sql
-- 1) estoque: saldo = razão
select s.produto_id, s.deposito_id, s.quantidade,
       sum(case when m.tipo = 'ENTRADA' then m.quantidade else -m.quantidade end) as razao
  from saldos_estoque s join movimentacoes_estoque m
    on m.produto_id = s.produto_id and m.deposito_id = s.deposito_id
 where s.tenant_id = :t group by 1, 2, 3 having s.quantidade <> sum(case when m.tipo = 'ENTRADA' then m.quantidade else -m.quantidade end);

-- 2) caixa: toda baixa tem movimento (e vice-versa)
select 'pagar sem movimento', count(*) from contas_pagar c where c.tenant_id = :t and c.status = 'PAGO' and coalesce(c.valor_baixado, 1) > 0
   and not exists (select 1 from movimentos_bancarios m where m.titulo_tipo = 'PAGAR' and m.titulo_id = c.id)
union all
select 'receber sem movimento', count(*) from contas_receber c where c.tenant_id = :t and c.status = 'RECEBIDO' and coalesce(c.valor_baixado, 1) > 0
   and not exists (select 1 from movimentos_bancarios m where m.titulo_tipo = 'RECEBER' and m.titulo_id = c.id);

-- 3) custo: trato no razão = trato no custo dos animais
select (select coalesce(sum(quantidade * custo_unitario), 0) from movimentacoes_estoque where tenant_id = :t and observacao like 'trato_id:%' and tipo = 'SAIDA')
     - (select coalesce(sum(valor_total_aplicado), 0) from custos_animal where tenant_id = :t) as diferenca_inclui_tratos_estornados;

-- 4) rebanho: animal fora do rebanho sem data de baixa, ou baixado ainda em lote
select status, count(*) from animais where tenant_id = :t and deleted_at is null
   and ((upper(status) in ('MORTO','VENDIDO','ABATIDO','DESCARTADO','EXTRAVIADO') and baixa_data is null)
     or (upper(status) not in ('ATIVO','QUARENTENA','EM_EMBARQUE','EM_TRANSITO') and lote_id is not null)) group by 1;

-- 5) adiantamentos: compensação apontando para título inexistente (INT-05)
select count(*) from adiantamentos_compensacoes c where c.tenant_id = :t and not c.estornada
   and not exists (select 1 from contas_pagar p where c.titulo_tipo = 'PAGAR' and p.id = c.titulo_id)
   and not exists (select 1 from contas_receber r where c.titulo_tipo = 'RECEBER' and r.id = c.titulo_id);
```
A consulta 3 conta também saídas de tratos já estornados (o razão é imutável); para o número limpo, excluir os `trato_id` presentes em `nutricao_estornos`.

---

## 7. Ordem sugerida de implementação

1. INT-05, INT-19, INT-06 (guardas e leituras erradas; pequenos, sem dependência).
2. INT-03, INT-09 (valor original e data de emissão dos títulos).
3. INT-02 (motor único) → INT-01, INT-04, INT-15, INT-26 → INT-07, INT-08, INT-14.
4. INT-10, INT-11, INT-12, INT-13.
5. INT-18, INT-20, INT-21, INT-23, INT-24, INT-25, INT-17, INT-22, INT-28.
6. INT-27, INT-29, INT-30.

Limites desta auditoria: nada foi executado contra dados (só catálogo); não abri o percurso das telas no navegador; LCDPR, contratos/hedge/barter e aprovações de Compras foram lidos só nas bordas com outros módulos; `process_romaneio_embarque`, `registrar_acerto_romaneio` e `frota_frete_salvar` foram lidos por trechos, não linha a linha.
