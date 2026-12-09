# Auditoria 03 — Nutrição, Confinamento, Compra e Venda de Gado, Painel (Bovinocultura)

Data: 2026-12-08 · Somente leitura (código em `C:\Saas`, HEAD `3edf8b4`) · Banco conferido por `SELECT` no projeto ligado (definição viva das funções com `pg_get_functiondef`, políticas em `pg_policies`, `TimeZone = UTC`).
Convenção de evidência: `arquivo:linha` para o front; para o banco, nome da função **viva** + a migration mais recente que a define. "Confirmada no código" = lido no fonte/definição viva. "Suspeita" = precisa de teste ao vivo.

---

## Resumo

1. **Nota de prontidão do bloco: 5,5 / 10.**
2. O que está sólido: trato, compra, embarque, chegada e acerto rodam em RPC transacional, com idempotência (trato), permissão conferida no servidor (`fn_pode_modulo`) e isolamento por tenant. Convenções de @ (15 kg carcaça / 30 kg viva), rendimento e quebra são configuráveis e usadas de forma coerente.
3. O que derruba a nota: o **resultado econômico** ainda não fecha. A margem da venda (`margem_romaneio`) ignora o custo dos tratos e perde os custos de lote depois que o romaneio é concluído (ROM-01, P0); o fechamento do confinamento é calculado no navegador e não inclui aquisição, frete nem custo operacional (CONF-01/02); o "custo por @" do painel é custo acumulado ÷ @ em estoque, não custo da @ produzida (PNL-01).
4. Nutrição é um "lançador de consumo", não gestão de cocho: não há leitura de cocho, sobra, previsto × fornecido, nem trato por horário (NUT-02); lote em quarentena não consegue receber trato (NUT-01); a conversão alimentar mistura sal mineral com dieta total (NUT-03).
5. Venda: o acerto com o frigorífico é só pelo total do lote (sem peso de carcaça por animal, classificação ou preço por categoria — ROM-04), romaneio concluído não tem estorno (ROM-05), transferência sem fazenda de destino é baixada como "Abate" (ROM-02) e a seleção de animais corta em 1.000 cabeças (ROM-03).
6. Compra: falta o Funrural na compra de produtor pessoa física (CPA-01) e o acerto pelo peso de chegada (CPA-02); o custo é rateado igual por cabeça mesmo com pesos individuais (CPA-03).
7. Integração: estoque e contas a pagar/receber estão ligados e atômicos; **não** há ligação com Frota (frete próprio), com pedido/contrato de venda, e a nota fiscal só é alcançada pelo módulo Vendas.
8. SaaS: tenant e permissão por tela estão no servidor; fazenda ativa é ignorada na lista de compras (CPA-06), status de compra/romaneio pode ser alterado por `UPDATE` direto (CPA-05, ROM-14) e a regra de carência usa a data em UTC (ROM-06).
9. Contagem: **1 P0 · 13 P1 · 31 P2 · 8 P3** (53 achados).
10. Ordem sugerida: ROM-01 → ROM-02/03 → NUT-01 → CONF-01/02 → PNL-01 → CPA-01/02 → ROM-04/05 → NUT-02/03 → demais P2.

---

## Inventário de telas, modais e botões

| Tela | Modal / ação | O que faz | Situação | ID |
| --- | --- | --- | --- | --- |
| Nutrição | Aba "Dietas Ativas" (lista, busca, filtro) | Lista dietas pelo handler `dietas`, filtros no servidor | ok | — |
| Nutrição | NOVA DIETA / Editar (`DietForm`) | Insert/update direto em `dietas` (RLS exige `bovinocultura_nutricao:write`) | incompleto (MS/PB/NDT digitados, sem versão) | NUT-04, NUT-07 |
| Nutrição | Excluir dieta | Confere uso; oferece arquivar; `rpc_soft_delete_dieta` | ok | — |
| Nutrição | "Logs" (Dossiê Nutricional) | Agrupa `nutricao_animais` da dieta por data/lote (até 1.000 linhas) | ok | — |
| Nutrição | LANÇAR TRATO (`BatchFeedForm`) | RPC `apply_nutrition_feed`: baixa estoque, grava `custos_animal` e `nutricao_animais` | incompleto (sem cocho/sobra; quarentena barrada; 1 depósito) | NUT-01, NUT-02, NUT-05, NUT-06, NUT-09 |
| Nutrição | Aba "Histórico de Tratos" + Estornar (`EstornoTratoModal`) | `get_tratos_resumo` (200 últimos); `estornar_trato` devolve estoque e apaga custo | incompleto (sem período/paginação) | NUT-08 |
| Nutrição | Aba "Matérias Primas" | Lista `produtos.is_nutrition_feed` | com defeito (atalho "Ir para Estoque" aponta rota inexistente) | NUT-11 |
| Nutrição | SIMULADOR (`NutritionSimulatorModal`) | Projeção de consumo, custo, @ produzida, CA; PDF | ok (padrão R$ 240/@ desatualizado) | NUT-13 |
| Nutrição | Filtros (`NutritionFilterModal`) | Status, tipo, MS, custo/kg MS, ingredientes | ok | — |
| Nutrição | Exportar CSV/XLSX/PDF | Exporta só a página de dietas, em qualquer aba | incompleto | NUT-08 |
| Nutrição | KPIs (4 cartões) | Dietas, custo médio/kg MS, CA, consumo médio | com defeito (CA e consumo misturam suplemento) | NUT-03, NUT-10 |
| Confinamento | NOVO / Editar curral (`ConfinementForm`) | Insert/update direto em `confinamento`; tira animais do pasto | incompleto (curral = ciclo; não atômico) | CONF-04, CONF-06 |
| Confinamento | Check-out (`CheckOutModal`) | RPC `encerrar_ciclo_confinamento` | com defeito (resultado calculado no navegador; custo incompleto) | CONF-01, CONF-02 |
| Confinamento | Histórico do curral (ícone) | Monta 2–3 itens fixos com `setTimeout` | decorativo | CONF-08 |
| Confinamento | Excluir curral | `rpc_soft_delete_confinamento` com confirmação | ok | — |
| Confinamento | Busca, abas, filtros (`ConfinementFilterModal`) | Filtra no cliente a página de 12 | com defeito | CONF-07 |
| Confinamento | Exportar | Exporta a página carregada | incompleto | CONF-07 |
| Confinamento | KPIs | Animais confinados, GMD do rebanho, CPD, currais | incompleto | CONF-09 |
| Compras | NOVA COMPRA (`PurchaseForm`, 4 etapas) | RPC `rpc_registrar_compra_animais` (lote, animais, pesagem, nota, contas) | incompleto (sem Funrural; rateio igual) | CPA-01, CPA-03, CPA-04, CPA-08 |
| Compras | Editar compra | `UPDATE` direto em `lotes_compra` | incompleto | CPA-05 |
| Compras | Registrar embarque (caminhão) | `UPDATE status='EM_TRANSITO'` direto, com confirmação | incompleto | CPA-05 |
| Compras | Registrar chegada (`ChegadaModal`) | RPC `rpc_concluir_compra_animais` (peso, quebra, mortes, pasto) | incompleto (não recalcula valor) | CPA-02 |
| Compras | Cancelar / Excluir | RPCs transacionais, com confirmação detalhada | ok (nota de entrada fica no cancelamento) | CPA-08 |
| Compras | Detalhes / Imprimir (`CompraDetalheModal`) | Resumo + impressão HTML | ok | — |
| Compras | Filtros (`PurchaseFilterModal`), exportar | Filtro no cliente sobre todas as compras do tenant | incompleto (ignora fazenda) | CPA-06 |
| Compras | "Importar Planilha" (etapa 4) | Bloqueado com mensagem | decorativo | CPA-10 |
| Compras | `Step1Negotiation`, `Step2Destination`, `Step3Desmembramento` | Não são importados por ninguém | decorativo (código morto) | CPA-12 |
| Romaneios | NOVO EMBARQUE (`RomaneioEmbarqueModal`) | RPC `process_romaneio_embarque` (trava animais, carência, GTA) | com defeito (corte em 1.000 animais) | ROM-03, ROM-13, ROM-14 |
| Romaneios | Editar | RPC `update_romaneio_dados` + `UPDATE` direto da fazenda destino | incompleto | ROM-14 |
| Romaneios | Confirmar saída | RPC `transit_romaneio` com confirmação | ok | — |
| Romaneios | Confirmar chegada (`RomaneioChegadaModal`) | RPC `conclude_romaneio` (baixa, mortos, conta a receber) | com defeito (transferência sem destino vira "Abate") | ROM-02, ROM-08 |
| Romaneios | Acerto (`RomaneioAcertoModal`) | RPC `registrar_acerto_romaneio` | incompleto (só total do lote) | ROM-04, ROM-07 |
| Romaneios | Cancelar (`RomaneioCancelModal`) | RPC `cancel_romaneio` com motivo; só Pendente/Em Trânsito | incompleto (sem estorno de concluído) | ROM-05 |
| Romaneios | Detalhes (`RomaneioDetailsModal`) | Dados, acerto, linha do tempo | ok (sem resultado/margem) | ROM-01 |
| Romaneios | Baixar PDF | PDF gerado no navegador | incompleto | ROM-12 |
| Romaneios | Filtros (`RomaneioFilterModal`), exportar | Filtro no cliente | ok | ROM-11 |
| Romaneios | "Gerar NF" (callback `onGerarNF`) | Só fecha o modal | decorativo | ROM-10 |
| Painel | Cartões Estoque, GMD, Lotação, Carência | `livestock-overview` + RPCs `get_dashboard_*` | incompleto | PNL-03, PNL-04 |
| Painel | Custo por @ / Margem Est. | RPC `get_dashboard_custeio` | com defeito (conceito) | PNL-01 |
| Painel | Autonomia do silo | RPC `get_dashboard_silo` | com defeito | PNL-02 |
| Painel | Lista de carência (clique no cartão) | RPC `get_dashboard_carencia_animais` | ok | ROM-06 |
| Painel | SINCRONIZAR, GERENCIAR REBANHO, fila de manejo | Invalida consultas / navega | ok | — |

---

## Achados — Nutrição

### NUT-01 — Lote em quarentena não consegue receber trato
- Severidade: P1
- Tipo: regra de negócio
- Onde: função viva `apply_nutrition_feed` (migration `20261211230000_produto_peso_unitario_kg_para_trato.sql`), trechos `UPPER(a.status) = 'ATIVO'` nos dois ramos (animal e lote); `src/components/Forms/BatchFeedForm.tsx:291` (`.ilike('status', 'ativo')`); view `vw_lotes_simulador` (`upper(a.status) = 'ATIVO'`).
- Hoje: a compra cria os animais em `QUARENTENA` (`purchaseRules.ts:341`) e, com "exige quarentena", eles continuam assim por N dias depois da chegada (`rpc_concluir_compra_animais`, bloco `IF NOT v_exige`). O trato só enxerga `ATIVO`: o formulário mostra o lote com 0 animais ("não tem animais ativos", `BatchFeedForm.tsx:509-516`) e o servidor recusa.
- Na fazenda: animal em quarentena come desde o primeiro dia (e é justamente quando recebe a dieta de adaptação). O consumo e o custo dessas semanas ficam fora do estoque e do custo do lote; ou o usuário desliga a quarentena para conseguir lançar.
- Correção: (1) migration nova substituindo `apply_nutrition_feed` trocando as duas condições por `UPPER(a.status) IN ('ATIVO','QUARENTENA')`; manter fora `EM_EMBARQUE/EM_TRANSITO`. Para compra ainda não chegada (`lotes_compra.status IN ('PENDENTE','EM_TRANSITO')`), excluir os animais com `NOT EXISTS (SELECT 1 FROM lotes_compra c WHERE c.id = a.lote_compra_id AND upper(c.status) IN ('PENDENTE','EM_TRANSITO'))`. (2) `BatchFeedForm.tsx:291`: `.in('status', ['ATIVO','QUARENTENA'])` e o mesmo filtro de compra não chegada (buscar `lote_compra:lote_compra_id(status)`). (3) recriar `vw_lotes_simulador` com `upper(a.status) IN ('ATIVO','QUARENTENA') AND a.deleted_at IS NULL`.
- Critério de aceite: compra com quarentena de 14 dias → registrar chegada → lançar trato no lote: aceita, baixa estoque e grava `custos_animal` para cada animal em quarentena; compra ainda "Em Trânsito" continua fora do trato.
- Esforço: P — Confiança: confirmada no código

### NUT-02 — Não existe leitura de cocho, sobra, previsto × fornecido nem trato por horário
- Severidade: P1
- Tipo: lacuna funcional
- Onde: `src/components/Forms/BatchFeedForm.tsx:122-136` (sugestão), `:569-594` (payload sem previsto), função viva `apply_nutrition_feed` (grava só `quantidade_kg`), tabela `nutricao_animais`.
- Hoje: o trato é "data + dieta + depósito + kg por lote". A quantidade sugerida (`calcSugerido`: % PV em MS ÷ MS da dieta, ou g/cab/dia para sal) é calculada na tela e **não é gravada**. Não há número/horário do trato, nota de cocho, sobra pesada, nem ajuste do dia seguinte. Dois lançamentos do mesmo lote no mesmo dia entram sem aviso.
- Na fazenda: confinamento sério trabalha com 2–4 tratos/dia, leitura de cocho de manhã (nota 0 a 4 ou −1 a 3) e ajuste de ±5–10% do fornecido; a eficiência do trato (fornecido ÷ previsto, alvo 95–105%) e o consumo real (fornecido − sobra) são os indicadores do dia. Sem isso a CA calculada usa "fornecido" como se fosse "consumido".
- Correção: (1) migration: tabela `tratos` (cabeçalho, 1 linha por lote/trato): `id, tenant_id, fazenda_id, lote_id, confinamento_id null, dieta_id, deposito_id, data, numero_trato smallint (1..6), previsto_kg numeric, fornecido_kg numeric, sobra_kg numeric default 0, nota_cocho smallint null check (between -1 and 4), observacao, created_by, created_at`; `nutricao_animais.trato_id` passa a referenciá-la. (2) `apply_nutrition_feed`: aceitar no item `previsto_kg`, `numero_trato`, `nota_cocho`; inserir em `tratos`; avisar (não bloquear) se já existe trato com mesmo `lote_id+data+numero_trato` devolvendo `aviso_duplicado`. (3) nova RPC `registrar_sobra_trato(p_trato_id, p_sobra_kg)` que só grava a sobra (não devolve estoque; sobra é descarte) e recalcula `consumo_kg = fornecido − sobra`. (4) `BatchFeedForm`: coluna "Previsto" (preenchida por `calcSugerido`, editável), "Fornecido", seletor "Trato nº"; nova aba "Leitura de cocho" em `NutritionManagement` listando lotes confinados do dia com nota e sugestão de ajuste: nota ≤0 → +5%; 1 → manter; 2 → −5%; ≥3 → −10% (percentuais em `fazendas.configuracoes.pecuaria.ajusteCocho`, padrão acima). (5) KPI "Eficiência do trato" = Σ fornecido ÷ Σ previsto (7 dias).
- Critério de aceite: lançar trato 1 e 2 do mesmo lote no dia com previsto 1.000 kg e fornecido 980 kg → histórico mostra 98%; registrar nota de cocho 2 → no dia seguinte o previsto sugerido vem 5% menor; lançar de novo "trato 1" do mesmo lote/dia mostra aviso de duplicidade.
- Esforço: G — Confiança: confirmada no código

### NUT-03 — Conversão alimentar e consumo médio misturam sal mineral/suplemento com dieta total
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/hooks/report-handlers/bovinocultura.ts:1427-1545` (KPIs 3 e 4), `:1448-1457` (pesagens só dos últimos 30 dias).
- Hoje: a CA soma a MS de **todos** os tratos (inclusive sal mineral e proteinado, em kg) e divide pelo ganho de quem tem 2 pesagens dentro dos mesmos 30 dias. O "Consumo Médio DM" é a MS total ÷ animal-dias tratados, também de todos os tipos.
- Na fazenda: gado a pasto com 100 g/dia de sal e GMD 0,5 kg gera "CA 0,2 : 1 — Excelente"; misturado com o confinamento (CA 6–7) o número não significa nada. CA só existe quando a dieta lançada é a dieta total (confinamento/semiconfinamento com volumoso lançado). Exigir 2 pesagens em 30 dias quase nunca acontece (pesagem costuma ser a cada 28–60 dias), então o cartão fica "Sem dados".
- Correção: em `bovinocultura.ts` (handler `dietas`): (1) incluir `fase` no `select` de `nutricao_animais` e `tipo` no mapa de dietas; (2) CA e consumo usam só linhas com `fase === 'CONFINAMENTO'` **ou** dieta de `tipo === 'Total Mix'`; (3) janela de pesagem = 90 dias (constante `JANELA_CA_DIAS = 90`), janela de consumo = entre a 1ª e a última pesagem do animal (buscar `nutricao_animais` desde a menor data de pesagem considerada); (4) exigir intervalo ≥ 21 dias entre as pesagens usadas; (5) novo cartão separado "Suplemento a pasto" = Σ kg de dietas `Sal Mineral`/suplemento ÷ animal-dias, em **g/cab/dia**, comparado ao `consumo_esperado` da dieta; (6) trocar o rótulo "Consumo Médio DM" por "Consumo de MS (kg/cab/dia)".
- Critério de aceite: fazenda com um lote a pasto recebendo só sal e um lote confinado: a CA mostra o valor do confinado (conferir à mão: MS ÷ ganho) e o cartão de suplemento mostra g/cab/dia do lote a pasto.
- Esforço: M — Confiança: confirmada no código

### NUT-04 — Formulação não calcula MS, PB e NDT a partir dos ingredientes; faltam tipos de suplemento a pasto
- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/components/Forms/DietForm.tsx:70-82` (tipos e MS padrão por tipo), `:164-187` (custo ponderado), `:249-279` (validações), `:746` ("% na matéria natural"); tabela `produtos` (sem colunas de MS/PB/NDT — conferido em `information_schema`).
- Hoje: cada ingrediente tem só "quantidade" (proporção na matéria natural). O % de MS da dieta é digitado (padrão 88/99/45/30 pelo tipo); PB e NDT são digitados e opcionais. Tipos: Concentrado, Sal Mineral, Total Mix, Volumoso.
- Na fazenda: o teor de MS da dieta é consequência dos ingredientes (silagem 32% + milho 88%…). Um erro de 5 pontos na MS digitada muda consumo previsto, custo/kg MS e CA. Faltam proteinado (g/kg PV ou % PV), proteico-energético e ração de semiconfinamento (% PV), que são o grosso da recria a pasto.
- Correção: (1) migration: `produtos.ms_pct numeric`, `pb_pct_ms numeric`, `ndt_pct_ms numeric` (todas 0–100, nulas). (2) cadastro do insumo (tela de Estoque) ganha os 3 campos quando `is_nutrition_feed`. (3) `DietForm`: ao escolher o ingrediente, trazer `ms_pct/pb/ndt`; calcular `MS dieta = Σ(q_i × ms_i) ÷ Σ q_i`; `PB = Σ(q_i × ms_i × pb_i) ÷ Σ(q_i × ms_i)`; idem NDT; exibir também a inclusão em % da MS; campos da dieta ficam somente leitura quando todos os ingredientes têm MS (senão mantêm digitação, com aviso). (4) tipos novos: `Proteinado`, `Proteico-energético`, `Ração de semiconfinamento`; `consumo_esperado` ganha `consumo_unidade` (`PCT_PV` | `G_CAB_DIA` | `G_KG_PV`) em `dietas` (migration), e `calcSugerido` (`BatchFeedForm.tsx:122`) passa a tratar as 3 unidades: `G_KG_PV` → `consumo × peso_medio × cabeças ÷ 1000`.
- Critério de aceite: dieta com 70% silagem (32% MS) e 30% milho (88% MS) na MN mostra MS = 48,8%; proteinado a 1 g/kg PV para 100 cab de 300 kg sugere 30 kg/dia.
- Esforço: M — Confiança: confirmada no código

### NUT-05 — Trato rateado igual por cabeça e gravado linha a linha (uma linha por animal × ingrediente)
- Severidade: P2
- Tipo: regra de negócio
- Onde: função viva `apply_nutrition_feed`: `v_qty_kg / v_num_animais`, `v_valor / v_num_animais` e os dois laços `FOREACH v_aid IN ARRAY v_animal_ids`.
- Hoje: cada trato de lote grava `custos_animal` = animais × ingredientes e `nutricao_animais` = animais, com `INSERT` dentro de laço. Custo e kg são divididos igualmente.
- Na fazenda: lote de 5.000 cabeças com 6 ingredientes e 3 tratos/dia = ~105 mil linhas/dia; em um ciclo de 100 dias, >10 milhões. O laço linha a linha vai estourar o tempo da requisição bem antes disso. O rateio igual é aceitável para lote homogêneo, mas o consumo real acompanha o peso (animal de 550 kg come ~40% mais que o de 400 kg).
- Correção: (1) trocar os laços por `INSERT ... SELECT` sobre `unnest(v_animal_ids)`; (2) gravar `custos_animal` consolidado por animal e trato (uma linha por animal com o total do trato; o detalhe por ingrediente fica em `movimentacoes_estoque` pela `observacao = 'trato_id:…'`) — ajustar `estornar_trato` (já apaga por `trato_id`); (3) rateio proporcional ao peso metabólico quando todos os animais têm `peso_atual > 0`: `fração_i = peso_i^0,75 ÷ Σ peso^0,75`, senão igual; parâmetro `rateioTratoPorPeso` (padrão ligado) em `fazendas.configuracoes.pecuaria`.
- Critério de aceite: trato de 1.000 kg em lote de 2 animais (300 e 600 kg) grava ~373 kg e ~627 kg; trato em lote de 3.000 animais conclui em menos de 5 s (medir no banco de teste).
- Esforço: M — Confiança: confirmada no código (o limite de tempo é suspeita, medir)

### NUT-06 — Um único depósito por trato
- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/components/Forms/BatchFeedForm.tsx:152` (estado único), `:580` e `:590`; função viva `apply_nutrition_feed` (`v_deposito_id := item->>'deposito_id'`, usado para todos os insumos).
- Hoje: todos os ingredientes da dieta saem do depósito escolhido na etapa 1.
- Na fazenda: silagem está no silo, milho/núcleo na fábrica de ração, sal no galpão. Com depósito único o usuário é obrigado a "transferir" tudo para um depósito fictício ou a liberar estoque negativo.
- Correção: (1) `DietForm`: cada ingrediente guarda `deposito_id` padrão (o campo já existe no item, `DietForm.tsx:152`); (2) `BatchFeedForm` etapa 3: tabela de insumos com depósito por linha (padrão = o do ingrediente, senão o do cabeçalho); enviar `insumos[].deposito_id`; `get_saldo_insumos_deposito` passa a receber pares produto/depósito; (3) `apply_nutrition_feed`: usar `COALESCE(NULLIF(insumo->>'deposito_id','')::uuid, v_deposito_id)` por insumo, validando tenant; `nutricao_animais.deposito_id` fica com o do cabeçalho (ou nulo quando houver mais de um).
- Critério de aceite: dieta com silagem (depósito Silo) e milho (depósito Fábrica) baixa cada insumo do seu depósito num único lançamento; o estorno devolve a cada um.
- Esforço: M — Confiança: confirmada no código

### NUT-07 — Dieta sem versão: editar muda a fórmula em uso e o custo exibido é o do dia do cadastro
- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/pages/Bovinocultura/NutritionManagement.tsx:207-224` (update direto), `src/components/Forms/DietForm.tsx:164-187` (custo calculado ao salvar e gravado em `dietas.custo_por_kg`).
- Hoje: a dieta é um registro único; editar ingredientes altera a dieta que já tem tratos. `custo_por_kg` é uma foto do custo médio no momento do cadastro e é o que aparece na lista, no simulador e na estimativa do trato (`BatchFeedForm.tsx:463-466`); a baixa real usa o custo médio do depósito.
- Na fazenda: nutricionista ajusta a dieta toda semana; o histórico precisa dizer qual fórmula foi fornecida em cada dia. Milho sobe 15% e a tela continua mostrando o custo antigo.
- Correção: (1) migration `dietas_versoes(id, dieta_id, versao int, ingredientes jsonb, percentual_ms, pb, ndt, consumo_esperado, vigente_de date, created_by, created_at)`; `nutricao_animais.dieta_versao int`; (2) salvar dieta com tratos existentes cria nova versão (trigger `BEFORE UPDATE` em `dietas` quando `ingredientes` muda) e `apply_nutrition_feed` grava a versão vigente; (3) custo exibido: view `vw_dieta_custo_atual` = Σ(proporção × custo médio atual do produto em R$/kg) ÷ Σ proporção, usada na lista, no simulador e no formulário de trato (com "custo do cadastro" como referência secundária).
- Critério de aceite: alterar a proporção de um ingrediente de dieta com tratos → versão 2 criada, tratos antigos seguem na versão 1; mudar o custo médio do milho muda o "custo/kg atual" da dieta sem editar a dieta.
- Esforço: M — Confiança: confirmada no código

### NUT-08 — Histórico de tratos limitado aos 200 últimos, sem período; exportação só das dietas
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/pages/Bovinocultura/NutritionManagement.tsx:448-462` (`p_limit: 200`), `:602-622` (`handleExport` sempre exporta `diets`), `:975-984` (busca única para as 3 abas; a aba Insumos ignora a busca, `:511-538`).
- Hoje: a aba "Histórico de Tratos" mostra 200 linhas sem filtro de data, lote ou dieta e sem paginação; o botão Exportar, em qualquer aba, exporta a página de dietas.
- Na fazenda: quem confere o mês (ou o ciclo de um lote) não consegue ver nem exportar os tratos; em confinamento com 20 lotes e 3 tratos/dia, 200 linhas são 3 dias.
- Correção: (1) `get_tratos_resumo` ganha `p_data_ini`, `p_data_fim`, `p_lote_id`, `p_offset` e devolve `total_count` (window `count(*) OVER ()`); (2) filtros de período (padrão: últimos 7 dias), lote e dieta na aba; paginação do `ModernTable`; (3) `handleExport` exporta conforme `activeTab` (tratos: data, trato nº, dieta, lote, cabeças, depósito, kg, R$, R$/cab); para exportar, buscar todas as páginas do filtro; (4) aplicar a busca também na aba Insumos (`.ilike('nome', …)`).
- Critério de aceite: filtrar novembro de um lote e exportar CSV com todas as linhas do mês; total de kg do CSV = Σ saídas de estoque com `observacao LIKE 'trato_id:%'` do período.
- Esforço: P — Confiança: confirmada no código

### NUT-09 — Lançamento diário de trato pesado para o campo
- Severidade: P2
- Tipo: usabilidade
- Onde: `src/components/Forms/BatchFeedForm.tsx:97-111` (3 etapas), `:625-634` (coluna lateral fixa de 210 px), `:271-322` (dados de referência só com rede); `src/pages/Bovinocultura/NutritionManagement.tsx:258-261` (fila offline só no envio).
- Hoje: para lançar o trato do dia o tratador passa por 3 etapas num painel "xlarge" com stepper lateral; escolhe dieta e depósito toda vez; não há "repetir o trato de ontem". Sem rede, o envio vai para a fila, mas o formulário não carrega lotes/dietas (consultas diretas ao Supabase).
- Na fazenda: o tratador lança do celular, no vagão, com sinal ruim. O normal é "mesmos lotes, mesma dieta, ajusto os kg".
- Correção: (1) botão "Repetir último trato" por dieta: busca o último `tratos` (ou `get_tratos_resumo` do dia anterior) e preenche linhas e depósito; (2) modo "Ficha do dia" em tela única (≤ 640 px): lista dos lotes com dieta vigente, previsto e campo "fornecido", um botão "Lançar"; (3) guardar em cache local (React Query `persist` ou `localStorage`) lotes, dietas, depósitos e saldos da última carga para abrir o formulário sem rede, marcando "dados de dd/mm hh:mm"; (4) vincular dieta ao lote (`lotes.dieta_id` + `dieta_desde`) para o formulário já vir com a dieta.
- Critério de aceite: em 375 px, lançar o trato de 5 lotes com no máximo 1 toque por lote além de digitar os kg; em modo avião, abrir o formulário, lançar e ver o trato entrar quando a rede voltar (sem duplicar).
- Esforço: M — Confiança: confirmada no código

### NUT-10 — Não há custo da diária por cabeça nem custo da @ produzida apurados
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/hooks/report-handlers/bovinocultura.ts:1565-1620` (KPIs da Nutrição), `:1414-1418` ("Custo Médio/kg MS" = média simples das dietas ativas).
- Hoje: os KPIs são quantidade de dietas, média simples de custo/kg MS entre dietas (sal a R$ 3 e silagem a R$ 0,60 na mesma média), CA e consumo. Custo da diária só aparece no Confinamento (CPD) e o custo da @ produzida só no simulador.
- Na fazenda: os dois números que o dono olha na nutrição são "quanto custa a diária por cabeça" (por lote) e "quanto custa a @ que estou colocando".
- Correção: nova RPC `get_nutricao_indicadores_lote(p_tenant_id, p_fazenda_id, p_dias int default 30)` devolvendo por lote: `custo_nutricao`, `animal_dias` (Σ por dia de animais tratados), `diaria = custo ÷ animal_dias`, `gmd` (de `calculate_lotes_gmd`), `arrobas_produzidas_dia = gmd × rendimento ÷ 15` (rendimento de `fazendas.configuracoes.pecuaria`), `custo_arroba_produzida = diaria ÷ arrobas_produzidas_dia` (nulo se GMD ≤ 0). Substituir o cartão "Custo Médio/kg MS" por "Diária média (R$/cab/dia)" ponderada por animal-dias e acrescentar tabela "Por lote" na página.
- Critério de aceite: lote com R$ 12.000 de trato em 30 dias, 100 cabeças tratadas todo dia, GMD 1,5 kg e rendimento 52% → diária R$ 4,00; custo da @ produzida = 4,00 ÷ (1,5 × 0,52 ÷ 15) = R$ 76,92.
- Esforço: M — Confiança: confirmada no código

### NUT-11 — Atalho "Ir para Estoque" aponta para rota que não existe
- Severidade: P3
- Tipo: defeito
- Onde: `src/pages/Bovinocultura/NutritionManagement.tsx:1103` (`window.location.href = '/bovinocultura/estoque'`); rotas reais em `src/routes/EstoqueRoutes.tsx:32-50` (`/estoque/insumo`).
- Hoje: o estado vazio da aba Matérias Primas recarrega a aplicação numa rota inexistente.
- Na fazenda: primeiro uso do módulo cai em página de erro.
- Correção: trocar por `navigate('/estoque/insumo')` (usar `useNavigate`); mostrar o botão só com `can('logistica_armazens', 'read')`.
- Critério de aceite: tenant sem insumo de nutrição → clicar abre a lista de insumos do Estoque sem recarregar a página.
- Esforço: P — Confiança: confirmada no código (rota conferida em `BovinoculturaRoutes.tsx`)

### NUT-12 — Erro do relatório de dietas é engolido e vira "Nenhuma dieta formulada"
- Severidade: P3
- Tipo: defeito
- Onde: `src/hooks/report-handlers/bovinocultura.ts:1622-1625` (o `catch` devolve lista vazia sem `error`; o handler `confinamento`, `:1059-1068`, devolve `error`).
- Hoje: qualquer falha de rede/permissão na consulta mostra o estado vazio com o botão "Nova Dieta".
- Na fazenda: o usuário acha que perdeu as dietas e cadastra de novo.
- Correção: devolver `error: error?.message || 'Falha ao carregar as dietas'` no `catch`; em `NutritionManagement.tsx`, quando `error`, trocar o `EmptyState` por "Não foi possível carregar" com "Tentar novamente" (`refresh`).
- Critério de aceite: simular falha (bloquear a requisição `dietas` no navegador) → aparece a mensagem de erro, não o estado vazio.
- Esforço: P — Confiança: confirmada no código

### NUT-13 — Simulador com preço padrão de R$ 240/@ e sem cenário de suplementação
- Severidade: P3
- Tipo: usabilidade
- Onde: `src/pages/Bovinocultura/components/NutritionSimulatorModal.tsx:289` (`usePersistentState('sim_preco', '240')`), `:323` e `:332` (sal mineral ignorado no pré-preenchimento).
- Hoje: o preço de venda abre em 240 (o painel usa a cotação CEPEA); dieta "Sal Mineral" é simulada como % do PV.
- Na fazenda: margem simulada com preço muito abaixo do mercado induz a decisão errada; simular sal mineral como % PV dá consumo absurdo.
- Correção: valor inicial = `useCepea().live?.valorNum` quando não houver valor salvo; para dieta `Sal Mineral`/`G_CAB_DIA`, calcular `consumoMNDia = consumo_esperado ÷ 1000` (sem peso) e esconder CA e @ produzida (mostrar só custo/cab/dia e por período).
- Critério de aceite: abrir o simulador em navegador limpo mostra o preço CEPEA do dia; dieta de sal a 120 g/cab/dia e R$ 3,00/kg mostra R$ 0,36/cab/dia.
- Esforço: P — Confiança: confirmada no código

---

## Achados — Confinamento

### CONF-01 — O fechamento do ciclo é calculado no navegador e gravado sem conferência
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/pages/Bovinocultura/components/CheckOutModal.tsx:125-144` e `:169-180`; `src/pages/Bovinocultura/ConfinementManagement.tsx:425-439`; função viva `encerrar_ciclo_confinamento` (migration `20261208150000_carencia_unica_gmd_ocupacao_e_encerramento_confinamento.sql`), que grava `p_gmd_realizado`, `p_dof_real`, `p_arrobas_produzidas`, `p_custo_total_ciclo` como vieram.
- Hoje: GMD realizado, dias de cocho, @ produzidas e custo do ciclo são calculados em React com dados da página (peso médio de saída digitado, peso de entrada digitado no check-in, cabeças atuais) e o servidor só valida data, peso e GTA.
- Na fazenda: o fechamento é o documento de resultado do lote; não pode depender de aba desatualizada, de outra versão do front ou de chamada direta à RPC. Dois usuários fecham "o mesmo lote" com números diferentes.
- Correção: migration nova de `encerrar_ciclo_confinamento` com assinatura reduzida (`p_id, p_tenant_id, p_data_fim, p_peso_final, p_destino, p_gta, p_liberar_animais`), calculando no servidor: `dof_real = p_data_fim − data_inicio`; `gmd_realizado = (p_peso_final − peso_entrada) ÷ dof_real` (nulo sem peso de entrada; recusar > 5); `cabecas = count(animais vivos do lote)`; `arrobas_produzidas = cabecas × (p_peso_final × rend_saida − peso_entrada × (rend_saida − 4)) ÷ 100 ÷ 15` (mesma fórmula de `arrobasProduzidasPorAnimal`, rendimento lido de `fazendas.configuracoes->'pecuaria'->>'rendimentoCarcacaPct'`, padrão 52); `custo_total_ciclo` conforme CONF-02. Devolver os valores no JSON de retorno; `CheckOutModal` passa a mostrar a prévia chamando `rpc('previa_encerramento_confinamento', …)` (mesma conta, `STABLE`, sem gravar). Manter a assinatura antiga só até o front ser publicado (drop na mesma migration se o deploy for conjunto).
- Critério de aceite: chamar a RPC pelo console com peso de saída 520 kg num curral de 100 cabeças, entrada 400 kg, 100 dias → grava GMD 1,200 e @ = 100 × (520×0,52 − 400×0,48) ÷ 15 = 522,7; nenhum parâmetro do cliente altera esses números.
- Esforço: M — Confiança: confirmada no código

### CONF-02 — Custo do ciclo incompleto e sem resultado (margem por cabeça e por @)
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/hooks/report-handlers/bovinocultura.ts:961-981` (custo = nutrição com `lote_id` do curral + sanidade com `lote_id`), `:891-895` (CPD); `src/pages/Bovinocultura/components/CheckOutModal.tsx:137-144`.
- Hoje: `custo_total_ciclo` = tratos lançados **por lote** + manejos sanitários lançados **no lote**. Ficam fora: custo de aquisição dos animais, frete de entrada, trato lançado "por animal" (`lote_id` nulo em `nutricao_animais`), sanidade por animal (`sanidade_animais`), maquinário/frete apontados na Frota (que o painel já soma em `get_dashboard_custeio`) e custo operacional (mão de obra, depreciação — a "diária operacional"). Não há receita, margem por cabeça nem por @; ciclo arquivado mostra custo nulo na lista (`:963-981`, `!arquivado`).
- Na fazenda: resultado do confinamento = receita − (boi magro + alimentação + sanidade + operacional + frete + mortalidade). Sem o boi magro (60–70% do custo) e sem o operacional (R$ 1,50–3,00/cab/dia é o usual de mercado; o valor é do cliente), o número não serve para decidir o próximo giro.
- Correção: (1) função `fn_custo_ciclo_confinamento(p_confinamento_id) RETURNS jsonb` somando, para os animais que estiveram no lote entre `data_inicio` e `data_fim` (vivos + baixados no período): `aquisicao = Σ animais.valor_compra`; `nutricao = Σ custos_animal.valor_total_aplicado` com `data_consumo` no período (por `animal_id`, pega trato de lote e por animal); `sanidade = Σ sanidade_animais.valor_total_aplicado` + `sanidade.custo` direto por animal no período; `maquinario`/`frete` das views `vw_frota_maquinario_animal` e `vw_frota_frete_animal`; `operacional = diaria_operacional × animal_dias` (`diaria_operacional` novo parâmetro em `fazendas.configuracoes.pecuaria.diariaOperacionalConfinamento`, padrão 0 = "não informado", campo na aba Configurações > Bovinocultura). (2) colunas novas em `confinamento`: `custo_aquisicao, custo_nutricao, custo_sanidade, custo_operacional, custo_frete, custo_maquinario, cabecas_entrada, cabecas_saida, mortes` (migration), preenchidas no encerramento. (3) receita: quando houver romaneio com acerto dos animais do lote (`romaneios_animais` ⨝ `animais` ⨝ `romaneios.valor_liquido`), calcular `margem = receita − custo_total`, `margem_cab = margem ÷ cabecas_saida`, `custo_arroba_produzida = (custo_total − aquisicao) ÷ arrobas_produzidas`, `margem_arroba = margem ÷ arrobas_vendidas`; exibir em "Detalhes do ciclo" (CONF-08). Sem acerto, mostrar "resultado pendente do acerto do romaneio".
- Critério de aceite: lote ZZ de 10 animais comprados a R$ 3.000, R$ 5.000 de trato, R$ 300 de sanidade por animal, diária operacional R$ 2,00 × 100 dias → custo total = 30.000 + 5.000 + 300 + 2.000 = 37.300 gravado nas colunas; após acerto de R$ 45.000 → margem R$ 7.700 e R$ 770/cab.
- Esforço: G — Confiança: confirmada no código

### CONF-03 — Sem mortalidade, entradas e saídas parciais no ciclo
- Severidade: P1
- Tipo: lacuna funcional
- Onde: `src/hooks/report-handlers/bovinocultura.ts:808-813` (cabeças = vivos do lote hoje, senão a "capacidade"), `:891-895` (CPD ÷ animais de hoje × dias); função viva `encerrar_ciclo_confinamento` (não recebe nem apura mortes); `src/pages/Bovinocultura/ConfinementManagement.tsx:475` (histórico mostra só "cabeças").
- Hoje: o curral não guarda quantas cabeças entraram. Morte, refugo para enfermaria/pasto e embarque parcial só diminuem a contagem atual; o CPD divide o custo dos 30 dias pelas cabeças de hoje.
- Na fazenda: mortalidade do confinamento (alvo < 1%) e a taxa de refugo são indicadores de fechamento; embarque em 2–3 "puxadas" é o normal. Dividir o custo por quem sobrou infla a diária depois de cada embarque parcial.
- Correção: (1) `confinamento.cabecas_entrada` gravada no check-in (contagem dos vivos do lote na data); (2) view `vw_confinamento_presenca` (animal, confinamento_id, `ini`, `fim`) derivada de `historico_movimentacao_animal` + `animais.baixa_data` (a Frota já usa `vw_frota_estadias_lote` com a mesma ideia — reaproveitar); (3) `animal_dias` = Σ dias de presença; CPD = custo ÷ animal_dias; (4) no encerramento gravar `mortes` (animais do lote com `baixa_tipo='MORTE'` no período), `cabecas_saida`, `mortalidade_pct = mortes ÷ cabecas_entrada × 100`; (5) cartão "Mortalidade do ciclo" no card do curral e alerta acima de 1% (parâmetro `mortalidadeAlertaPct`, padrão 1).
- Critério de aceite: curral com 100 animais; baixar 2 por morte e embarcar 50 no dia 60 → card mostra "48 cab. (100 entraram · 2 mortes · 50 embarcados)", mortalidade 2%, CPD calculado sobre animal-dias.
- Esforço: M — Confiança: confirmada no código

### CONF-04 — Curral e ciclo são o mesmo registro; peso de entrada é digitado (padrão 420 kg)
- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/pages/Bovinocultura/ConfinementManagement.tsx:355-369` (payload), `src/components/Forms/ConfinementForm.tsx:75-79` (padrões 100 cab., 90 dias, 420 kg, GMD 1,5).
- Hoje: cada "check-in" cria uma linha em `confinamento` com nome do curral, capacidade, lote, peso de entrada digitado e meta. Encerrado o ciclo, o curral "some"; o próximo giro redigita nome e capacidade. O peso de entrada não vem das pesagens do lote.
- Na fazenda: baia é estrutura fixa (capacidade, m², metros de cocho, linha); o que gira é o lote. Peso de entrada digitado errado contamina GMD, @ produzidas e projeção de abate.
- Correção: (1) migration `currais(id, tenant_id, fazenda_id, nome, capacidade, area_m2, cocho_m, linha, status)`; `confinamento.curral_id` FK; migrar os nomes existentes (1 curral por nome+fazenda). (2) `ConfinementForm`: escolher o curral (com "novo curral" rápido); ao escolher o lote, preencher `peso_entrada` com a média das últimas pesagens dos animais vivos do lote (≤ 15 dias da data de entrada) e mostrar "N de M animais pesados"; campo editável com aviso se divergir > 5%. (3) lotação: alerta quando cabeças > capacidade do curral e exibir m²/cab e cm de cocho/cab (referência exibida como dica, sem bloquear).
- Critério de aceite: encerrar o ciclo do "Curral 3" e abrir novo ciclo → o curral aparece na lista para escolher, com capacidade; peso de entrada vem preenchido com a média das pesagens do lote.
- Esforço: M — Confiança: confirmada no código

### CONF-05 — Fases do ciclo fixas (15 dias / 90%) e sem ligação com a dieta
- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/pages/Bovinocultura/ConfinementManagement.tsx:61-72` (`faseDoCurral`: Adaptação ≤ 15 dias; Terminação quando progresso > 90%).
- Hoje: a fase é só um selo calculado por dias; nada indica qual dieta o curral deveria receber.
- Na fazenda: adaptação dura 14–21 dias com 2–3 dietas em escada; a troca de dieta no dia certo é o controle sanitário (acidose) mais importante do confinamento.
- Correção: (1) parâmetros em `fazendas.configuracoes.pecuaria`: `diasAdaptacao` (padrão 15) e `pctTerminacao` (padrão 90); `faseDoCurral` passa a recebê-los de `useParametrosPecuaria`; (2) "plano de dietas" opcional no check-in: lista `[{dieta_id, do_dia, ate_dia}]` em `confinamento.plano_dietas jsonb`; (3) o formulário de trato sugere a dieta do plano para o dia do ciclo e avisa "curral X deveria estar na dieta Y desde dd/mm" quando o trato usa outra.
- Critério de aceite: plano adaptação 1–7 / 8–14 / terminação 15+; no dia 9 o trato do lote já vem com a 2ª dieta; lançar a 1ª mostra o aviso.
- Esforço: M — Confiança: confirmada no código

### CONF-06 — Check-in não é atômico e não registra a saída do pasto
- Severidade: P2
- Tipo: integração
- Onde: `src/pages/Bovinocultura/ConfinementManagement.tsx:371-400` (insert do curral e depois `update animais set pasto_id = null` em blocos de 200, no navegador).
- Hoje: se a segunda parte falha, o curral fica criado e os animais continuam ocupando o pasto (a tela avisa com toast). A saída do pasto não gera `pasto_movimentacoes` (a chegada de compra gera, em `rpc_concluir_compra_animais`).
- Na fazenda: lotação do pasto e confinamento contando o mesmo gado; histórico de pastejo sem a saída.
- Correção: RPC `iniciar_ciclo_confinamento(p_tenant_id, p_dados jsonb, p_remover_do_pasto boolean)` (`fn_pode_modulo('bovinocultura_confinamento','write')`): valida nome/lote duplicado (hoje feito no cliente, `:281-318`), insere o ciclo, grava `cabecas_entrada`, insere `pasto_movimentacoes` (origem = pasto atual, destino nulo, motivo "Entrada em confinamento") e zera `pasto_id`, tudo na mesma transação. `handleAddPen` passa a só confirmar e chamar a RPC.
- Critério de aceite: forçar erro (pasto inexistente no payload de teste) → nada é gravado; no caminho feliz, cada animal tem a movimentação de saída do pasto na data de entrada.
- Esforço: M — Confiança: confirmada no código

### CONF-07 — Busca, fase e faixas filtram só a página de 12 currais; exportação idem
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Bovinocultura/ConfinementManagement.tsx:211` (`useReportData` com `page/pageSize`), `:533-579` (filtros em memória sobre `confinements`), `:510-522` (exporta `confinements`).
- Hoje: com mais de 12 currais ativos, a busca não acha curral de outra página e os filtros de fase/DOF/peso/CPD devolvem só o que está na página; o contador do rodapé fica incoerente.
- Na fazenda: confinamento médio tem 20–60 baias.
- Correção: enviar `search`, `fase`, `minDOF/maxDOF` no `filters` do `useReportData` e aplicar no handler `confinamento` (`bovinocultura.ts:698-717`): busca com `.or('nome_curral.ilike.%t%,lotes.nome.ilike.%t%')` (ou buscar ids de lote antes), DOF por `data_inicio` (`.lte/.gte` em datas calculadas); peso projetado e CPD (calculados) filtrados em memória **antes** de paginar (buscar até 500 ativos — o handler já carrega todos os ativos em `ativosRes`). Exportação: usar a lista completa filtrada.
- Critério de aceite: 15 currais ativos; buscar o nome do 14º encontra; exportação traz os 15.
- Esforço: P — Confiança: confirmada no código

### CONF-08 — "Histórico" do curral é montado com dados fixos
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/pages/Bovinocultura/ConfinementManagement.tsx:464-502` (`handleViewDetails` com `setTimeout` e 2–3 itens derivados da própria linha).
- Hoje: mostra "Início do ciclo", "Lote vinculado" e, se encerrado, "Check-out". Nenhum trato, pesagem, manejo, morte ou custo.
- Na fazenda: a ficha do curral é onde se acompanha o giro.
- Correção: trocar por painel "Ficha do ciclo" alimentado por RPC `get_confinamento_ficha(p_id)`: cabeçalho (entrada, dias, cabeças entrada/atual, mortes), curva de peso (pesagens médias por data), consumo diário (kg MN e MS/cab), CPD por semana, custos por grupo (CONF-02), eventos (tratos, pesagens, sanidade, baixas, embarques) em ordem de data; botão imprimir/exportar PDF do fechamento.
- Critério de aceite: curral com 3 tratos, 1 pesagem e 1 morte mostra os 5 eventos com data e o custo acumulado igual ao da lista.
- Esforço: M — Confiança: confirmada no código

### CONF-09 — KPI "GMD do Rebanho" na tela de confinamento não é dos animais confinados
- Severidade: P3
- Tipo: regra de negócio
- Onde: `src/hooks/report-handlers/bovinocultura.ts:719-724` e `:1019-1033` (`calculate_herd_gmd` da fazenda inteira).
- Hoje: o cartão mostra o GMD de todo o rebanho da fazenda (cria e recria a pasto incluídas).
- Na fazenda: GMD de confinamento (1,3–1,7 kg) misturado com recria (0,4–0,6 kg) não informa nada ao confinador.
- Correção: chamar `calculate_lotes_gmd` com os `lote_id` de todos os currais ativos (`ativos`) e calcular a média ponderada por `animais_pesados`; rótulo "GMD dos confinados (30 dias)"; sem pesagem → "Sem pesagens nos currais".
- Critério de aceite: fazenda com lote a pasto (GMD 0,5) e curral (GMD 1,5) mostra 1,5 no cartão.
- Esforço: P — Confiança: confirmada no código

---

## Achados — Compra de animais

### CPA-01 — Compra de gado não trata Funrural/Senar na aquisição de produtor pessoa física
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/pages/Bovinocultura/PurchaseManagement/components/PurchaseForm.tsx` (nenhuma ocorrência de "funrural"/"senar"); função viva `rpc_registrar_compra_animais` (migration `20261210150000_compra_entrada_idade_pasto_mortes_e_categoria.sql`); configuração existente em `tenant_config_fiscal` (`funrural_retem_compra`, `funrural_aliquota_compra`, `rat_aliquota_compra`, `senar_aliquota_compra` — migration `20261214200000_config_fiscal_tenant.sql`); a nota de entrada de insumos já retém (migration `20261214180000_funrural_retencao_independe_do_financeiro.sql`).
- Hoje: as parcelas da compra de animais somam o valor líquido inteiro ao vendedor; não há retenção nem títulos do tributo.
- Na fazenda: quando o comprador é pessoa jurídica e o vendedor é produtor rural pessoa física, o adquirente fica responsável por reter e recolher a contribuição (sub-rogação). A compra de gado é o caso mais comum. O sistema já decidiu **não** ter alíquota fixa: quem informa é o cliente/contador em Admin > Configuração Fiscal.
- Correção: (1) `PurchaseForm` etapa Financeiro: bloco "Retenção de Funrural/Senar" visível quando `useConfigFiscal().funrural_retem_compra` e o fornecedor é produtor PF (mesmo critério usado na nota de entrada: flag do parceiro); alíquota total pré-preenchida = soma das três alíquotas da configuração (editável, com o rótulo "conforme configuração fiscal"); sem configuração → campo vazio e aviso "informe em Admin > Configuração Fiscal". (2) `purchaseRules.ts`: `valorLiquidoVendedor` passa a subtrair `funrural_retido = round2(valor_total × aliquota ÷ 100)`; `gerarParcelasCompra` usa esse líquido; nova `gerarContasFunrural` (3 títulos sem fornecedor, descrição "Funrural INSS/RAT/Senar", proporcionais às alíquotas configuradas, vencimento = dia configurável do mês seguinte — reutilizar a regra/rotina da migration `20261214180000`). (3) migration: colunas `lotes_compra.funrural_aliquota`, `funrural_retido`; `rpc_registrar_compra_animais` valida `Σ contas do vendedor ≤ valor_total − desconto − funrural_retido + 0,01` e que a retenção só existe para fornecedor produtor PF. (4) custo de aquisição **não** muda (a retenção é parte do preço).
- Critério de aceite: compra de R$ 100.000 de produtor PF com alíquota total configurada X% → parcelas do vendedor somam 100.000 × (1 − X/100); 3 títulos de tributo somam 100.000 × X/100; `valor_compra` dos animais continua somando 100.000 (+ frete FOB + comissão).
- Esforço: M — Confiança: confirmada no código (a regra fiscal exata — quem retém e base — deve ser validada pelo contador do cliente)

### CPA-02 — Não há acerto da compra pelo peso de chegada nem tratamento de morte por conta do vendedor
- Severidade: P1
- Tipo: regra de negócio
- Onde: função viva `rpc_concluir_compra_animais` (grava `peso_chegada_kg`, `quebra_transporte_pct`, baixa mortos e redistribui `valor_compra` entre os vivos; não toca em `valor_total` nem em `contas_pagar`); `PurchaseForm.tsx:963-985` (edição com animais/contas trava valores).
- Hoje: o valor da compra é fechado no registro, com o peso informado antes do embarque. Na chegada o sistema só **informa** a quebra. Se o negócio foi "a pesar na balança da fazenda" ou "peso de origem com desconto de X%", não há como recalcular valor e parcelas; morte no transporte é sempre absorvida pelo comprador.
- Na fazenda: é comum comprar por kg/@ com peso de destino, ou com quebra combinada (2–4%); em frete CIF ou por combinação, a morte no caminhão é do vendedor. Hoje o usuário precisaria cancelar a compra e refazer.
- Correção: (1) campo novo na negociação: `base_peso` = `ORIGEM` | `DESTINO` | `ORIGEM_COM_QUEBRA` (+ `quebra_combinada_pct`) e `morte_transporte_por_conta` = `COMPRADOR` | `VENDEDOR` (colunas em `lotes_compra`, migration). (2) `ChegadaModal`: quando `forma_negociacao ∈ {ARROBA, KG}` e a base não é ORIGEM, mostrar "Valor recalculado" = preço × peso-base (`DESTINO`: peso de chegada; `ORIGEM_COM_QUEBRA`: peso origem × (1 − quebra%)); com morte por conta do vendedor, abater `mortos × valor por cabeça` (ou o peso deles). (3) `rpc_concluir_compra_animais` ganha `p_valor_final numeric`: recalcula `lotes_compra.valor_total`, reescreve as parcelas **pendentes** do vendedor proporcionalmente (recusa se já houver parcela paga maior que o novo total; diferença vai para a última parcela), atualiza `animais.valor_compra` dos vivos e `lotes.custo_total_aquisicao/custo_por_cabeca/quantidade_recebida` (hoje `quantidade_recebida` não desconta os mortos). (4) gravar `forma_negociacao` em `lotes_compra` (hoje só fica o `preco_arroba` equivalente, `PurchaseForm.tsx:942-946`).
- Critério de aceite: compra de 100 cab. por kg vivo a R$ 12, base DESTINO, 30.000 kg na origem; chegada com 29.100 kg → valor passa de 360.000 para 349.200, parcelas pendentes somam o novo valor (menos retenção), custo/cabeça atualizado; com 1 morte por conta do vendedor, o valor cai mais 1/100 e o custo dos vivos não sobe.
- Esforço: G — Confiança: confirmada no código

### CPA-03 — Custo de aquisição rateado igual por cabeça, mesmo com peso individual
- Severidade: P2
- Tipo: regra de negócio
- Onde: `PurchaseForm.tsx:1006` (`valorPorCabeca`), `:1033` e `:1041-1058` (mesmo `valor_compra` para todos, inclusive no modo grade com peso por animal).
- Hoje: `valor_compra = custo total ÷ cabeças`.
- Na fazenda: comprando por kg/@, o bezerro de 180 kg e o de 260 kg custaram valores diferentes; rateio igual distorce a margem individual e a análise por fornecedor.
- Correção: em `purchaseRules.ts`, nova `ratearCustoPorAnimal(custoTotal, pesos[], forma)`: se `forma ∈ {ARROBA, KG}` e todos os pesos > 0 → `custo_i = custoTotal × peso_i ÷ Σ pesos`; senão igual; arredondar a 2 casas e jogar a diferença no maior. Usar em `animaisPayload`. No servidor (`rpc_registrar_compra_animais`) validar `abs(Σ valor_compra − custo calculado do lote) ≤ 0,05` (ver CPA-04). Mortes na chegada: redistribuir proporcional ao `valor_compra` (hoje divide igual).
- Critério de aceite: grade com 2 animais (200 e 300 kg), compra por kg a R$ 10 sem frete → `valor_compra` 2.000 e 3.000.
- Esforço: P — Confiança: confirmada no código

### CPA-04 — O servidor aceita parcelas e custo por animal calculados no navegador sem conferir com o valor da compra
- Severidade: P2
- Tipo: integração
- Onde: função viva `rpc_registrar_compra_animais`, bloco "Contas a pagar" (valida só `valor_total > 0` e vencimento) e `INSERT INTO animais (... valor_compra ...)` vindo de `p_animais`; `PurchaseForm.tsx:1074-1109`.
- Hoje: `p_contas` e `valor_compra` são montados no cliente (`gerarParcelasCompra`, `gerarContaFrete`, `gerarContaComissao`). Um front desatualizado ou uma chamada direta cria contas a pagar que não fecham com a compra.
- Na fazenda: contas a pagar é dinheiro; a regra precisa estar onde não dá para burlar.
- Correção: na RPC, depois de inserir o lote: `v_devido := greatest(valor_total − valor_desconto − coalesce(funrural_retido,0), 0) + (frete se FOB) + comissao + coalesce(funrural_retido,0)`; se `integracao_financeira = 'new'` e `forma_pagamento <> 'troca'`, exigir `abs(Σ p_contas.valor_total − v_devido) ≤ 0,05`, senão `RAISE EXCEPTION 'As parcelas (R$ %) não fecham com o valor da compra (R$ %).'`; exigir `abs(Σ p_animais.valor_compra − (v_devido − funrural já incluso no preço)) ≤ 0,05 × cabeças` quando `valor_compra` vier preenchido.
- Critério de aceite: chamar a RPC com uma parcela a menos → erro e nada gravado; fluxo normal da tela continua passando (rodar os testes de `purchaseRules.test.ts`).
- Esforço: P — Confiança: confirmada no código

### CPA-05 — Status e edição da compra por `UPDATE` direto; `lotes_compra` sem gatilho de auditoria
- Severidade: P2
- Tipo: SaaS
- Onde: `PurchaseManagement/index.tsx:565-569` (`update({ status: 'EM_TRANSITO' })`), `PurchaseForm.tsx:986-990` (edição); política `lotes_compra_update` (qualquer perfil com `bovinocultura_compras:write`); consulta a `pg_trigger` não mostra nenhum gatilho em `lotes_compra` (em `dietas`, `animais`, `contas_pagar` existe `tr_audit_elite`).
- Hoje: quem tem escrita pode, pela API, pôr a compra em `CONCLUIDO` sem passar pela chegada (animais continuam em quarentena), alterar `valor_total` depois das parcelas geradas, ou voltar um cancelado para pendente. Nada disso fica no log de auditoria.
- Na fazenda/SaaS: compra de gado é o maior desembolso da fazenda; precisa de trilha e de transições controladas.
- Correção: migration: (1) `CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON lotes_compra … process_audit_log()`; (2) gatilho `trg_lotes_compra_protege` `BEFORE UPDATE`: quando `pg_trigger_depth() = 1` (update direto do usuário), recusar mudança de `status` exceto `PENDENTE → EM_TRANSITO` e recusar mudança de `valor_total, valor_desconto, quantidade_cabecas, fornecedor_id, nota_fiscal, valor_frete, frete_por_conta, comissao_corretor` se existir animal ou conta ligada (mesma regra de `edicaoBloqueiaFinanceiro`, `purchaseRules.ts:536`); as RPCs (`SECURITY DEFINER`) seguem livres por rodarem com profundidade > 1 ou por `set_config('app.compra_rpc','1',true)` conferido no gatilho.
- Critério de aceite: `supabase.from('lotes_compra').update({status:'CONCLUIDO'})` pelo console → erro; "Registrar embarque" e "Registrar chegada" pela tela continuam funcionando; alterações aparecem na auditoria.
- Esforço: P — Confiança: confirmada no código

### CPA-06 — Lista e indicadores de compras ignoram a fazenda selecionada
- Severidade: P2
- Tipo: SaaS
- Onde: `PurchaseManagement/index.tsx:95-107` (consulta só por `tenant_id`, chave `['lotes_compra', activeTenantId]`), `:211-223` (KPIs sobre todas).
- Hoje: com a fazenda A selecionada, a tela mostra e soma as compras de todas as fazendas do tenant; a lista inteira vem sem paginação no servidor.
- Na fazenda: grupo com 3 fazendas e gerentes distintos — cada um vê e exporta as compras das outras; KPIs não batem com o resto do módulo, que é por fazenda.
- Correção: usar `useFarmFilter()`: em modo fazenda, `.or('fazenda_destino_id.eq.<id>,and(fazenda_destino_id.is.null,fazenda_id.eq.<id>)')`; incluir `activeFarmId`/`isGlobalMode` na `queryKey`; ordenar e paginar no servidor (`.range`) com contagem exata; KPIs por consulta agregada separada (RPC `get_compras_resumo(p_tenant_id, p_fazenda_id, p_data_ini, p_data_fim)`), com seletor de período (padrão: ano corrente) no lugar do rótulo "Histórico".
- Critério de aceite: 2 fazendas com 1 compra cada → com a fazenda A selecionada aparece 1 compra e os KPIs são só dela; no modo "todas", aparecem 2.
- Esforço: P — Confiança: confirmada no código

### CPA-07 — Fim da quarentena depende de alguém com permissão de Sanidade abrir o módulo
- Severidade: P2
- Tipo: regra de negócio
- Onde: `PurchaseManagement/utils/quarentena.ts:9-22`, `src/pages/Bovinocultura/components/BovinoculturaShell.tsx:22-37`; função viva `liberar_quarentena_vencida` (`SECURITY INVOKER`; devolve `sem_permissao` sem `bovinocultura_sanidade:write`).
- Hoje: os animais só saem de `QUARENTENA` quando um usuário com escrita em Sanidade entra em qualquer tela da Bovinocultura. Perfil só de romaneio ou de nutrição não dispara; ninguém entra → animais ficam em quarentena indefinidamente.
- Na fazenda: no dia seguinte ao prazo o embarque e (hoje) o trato recusam os animais sem que ninguém saiba por quê.
- Correção: (1) `liberar_quarentena_vencida_job()` `SECURITY DEFINER` sem checagem de sessão, percorrendo todos os tenants, agendada com `pg_cron` diariamente às 03:00 de Brasília (o projeto já usa `pg_cron` para o CEPEA); (2) manter a chamada da tela como reforço, trocando a exigência para "qualquer escrita em `bovinocultura_*`"; (3) além disso, exibir no card da compra "quarentena até dd/mm" (`quarentenaAte`, `purchaseRules.ts:362`).
- Critério de aceite: compra com quarentena vencida ontem e nenhum acesso ao módulo → após a execução do job os animais estão `ATIVO`.
- Esforço: P — Confiança: confirmada no código

### CPA-08 — Nota de entrada da compra é só um cabeçalho; desconto ignorado; cancelamento mantém a nota; "NF já lançada" não vincula nada
- Severidade: P2
- Tipo: integração
- Onde: `PurchaseForm.tsx:1060-1072` (`valor_liquido = valor_total`, sem desconto; sem itens, série, chave, CFOP), `:1002` e `:2171` (opção `existing`), `PurchaseManagement/index.tsx:533` ("a nota de entrada, se houver, é mantida"); função viva `rpc_cancelar_compra_animais`/`fn_compra_desfazer_efeitos` (não tocam em `notas_entrada`).
- Hoje: a compra cria `notas_entrada` com número, datas e valor bruto. Não há chave de acesso, série, tipo de documento (NF-e × nota de produtor), nem itens (cabeças por categoria). Cancelar a compra deixa a nota ativa (entra em relatórios e na view de créditos fiscais `vw_creditos_fiscais_compras`). Com "NF já lançada", a compra fica sem `nota_entrada_id` e sem contas.
- Na fazenda: nota de produtor/NF-e e GTA são os documentos da entrada; a contabilidade precisa do documento certo e de que a compra cancelada não deixe nota "viva".
- Correção: (1) campos `tipo_documento` (`NFE` | `NOTA_PRODUTOR` | `SEM_NOTA`), `serie`, `chave_acesso` (44 dígitos, validar DV) no formulário e em `notas_entrada` (se as colunas não existirem, migration); `valor_liquido = valor_total − valor_desconto`; (2) gravar item único em `notas_entrada_itens` (descrição "Bovinos — N cab. <categoria>", quantidade = cabeças, valor) se a tabela de itens aceitar item sem produto (conferir o esquema antes; senão, criar produto de serviço "Animais vivos" por tenant); (3) `rpc_cancelar_compra_animais`: marcar a nota como cancelada (`status='CANCELADA'` ou o campo que o módulo Compras usa — conferir) em vez de manter; (4) opção `existing`: seletor obrigatório da nota de entrada já lançada do mesmo fornecedor e gravação de `nota_entrada_id` + `compra_id` nos títulos dessa nota.
- Critério de aceite: compra com desconto de R$ 1.000 gera nota com líquido = bruto − 1.000; cancelar a compra tira a nota dos relatórios de entrada; compra com "NF já lançada" mostra a nota vinculada nos detalhes.
- Esforço: M — Confiança: confirmada no código (esquema de `notas_entrada_itens` não conferido: suspeita no item 2)

### CPA-09 — Frete e comissão sem parceiro obrigatório, sem vínculo com a Frota e com risco de frete contado duas vezes
- Severidade: P2
- Tipo: integração
- Onde: `purchaseRules.ts:78-123` (contas "sem fornecedor", nome só na descrição), `PurchaseForm.tsx:1083-1104` (vínculo por nome exato); função viva `get_dashboard_custeio` (soma `valor_compra` **e** `vw_frota_frete_animal`); view viva `vw_frota_frete_animal` (fretes `tipo IN ('COMPRA','INTERNO')` com `lote_id`).
- Hoje: transportadora e corretor são texto livre; se não houver parceiro com o mesmo nome, o título nasce sem fornecedor. A compra não cria nem referencia `frota_fretes`. O frete FOB entra no `valor_compra` do animal; se o mesmo frete for lançado na Frota com o lote (fluxo que o módulo Frota oferece), o painel soma os dois.
- Na fazenda: frete de gado com caminhão próprio é custo da Frota (diesel, motorista), não título a pagar; com terceiro, o título precisa de fornecedor para pagar e para o informe de rendimentos.
- Correção: (1) transportadora e corretor viram seleção de parceiro (com cadastro rápido, como o comprador do romaneio); `fornecedor_id` obrigatório nos títulos de frete/comissão; (2) campo "Frete" com 3 opções: `CIF (vendedor)`, `FOB — terceiro` (gera título e um registro `frota_fretes` tipo `COMPRA` com `compra_id` e `lote_id`, `valor_terceiro`), `FOB — frota própria` (não gera título; cria `frota_fretes` com veículo/motorista e custo apurado pela Frota); (3) para não duplicar: `valor_compra` passa a **não** incluir frete quando existir `frota_fretes.compra_id` (o custo vem da view), ou a view exclui fretes com `compra_id` — escolher uma das duas e documentar na função (`recomendado: excluir da view`, pois `valor_compra` já está gravado nos animais).
- Critério de aceite: compra FOB com transportadora cadastrada gera título com fornecedor e 1 frete na Frota ligado à compra; o custo/@ do painel não muda ao abrir o frete na Frota.
- Esforço: M — Confiança: confirmada no código (dupla contagem depende do usuário lançar nos dois lugares: suspeita, testar)

### CPA-10 — Animais entram com brinco provisório e não há fluxo de identificação em massa; importação por planilha desligada
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `PurchaseForm.tsx:1052` (`COMPRA-<id8>-NNN`), `purchaseRules.ts:448-454` (planilha bloqueada), `PurchaseForm.tsx:2753` (aba "Importar Planilha").
- Hoje: no modo "lote fechado" os animais nascem com brinco provisório. Não encontrei tela para trocar esses brincos em lote (busca por `COMPRA-`/"provis" só retorna o próprio formulário).
- Na fazenda: a identificação acontece no primeiro manejo no curral (pesagem + brincagem + protocolo de entrada). Editar 200 animais um a um não é viável; SISBOV/rastreabilidade exige o número oficial.
- Correção: (1) na tela de Pesagem em lote (`BatchWeightModal`), modo "Identificar lote comprado": escolher a compra, e para cada animal passar pelo tronco digitando/lendo brinco e RFID + peso + sexo; grava brinco definitivo, pesagem e (opcional) categoria; (2) RPC `rpc_identificar_animais_compra(p_lote_compra_id, p_itens jsonb[{animal_id?, brinco, rfid, sexo, peso}])` que casa com os provisórios na ordem, valida duplicidade de brinco e substitui; (3) selo "provisório" na lista de animais (`brinco LIKE 'COMPRA-%'`) com contador na compra ("32 de 100 identificados"); (4) religar a importação por planilha reaproveitando `AnimalImportModal`.
- Critério de aceite: compra de 5 animais em lote fechado → identificar 5 brincos pela pesagem → nenhum animal com brinco `COMPRA-…`, pesagens gravadas na data.
- Esforço: M — Confiança: suspeita (ausência do fluxo em outras telas conferida só por busca textual)

### CPA-11 — Falta a entrada rápida de lote comprado
- Severidade: P2
- Tipo: usabilidade
- Onde: `docs/revisao/pendencias-proposta-2026-12-08.md` (item 1, proposta já escrita); `PurchaseForm.tsx` (4 etapas, ~3.800 linhas).
- Hoje: toda compra passa pelo assistente completo.
- Na fazenda: "chegou um caminhão, preciso dar entrada hoje" precisa caber em uma tela.
- Correção: implementar o modo "Entrada rápida" descrito na proposta, reaproveitando `validarCompra`, `gerarParcelasCompra`, `custoTotalAquisicao` e as duas RPCs (registrar + concluir na sequência quando "já chegou" estiver marcado). Campos: fornecedor, data, cabeças (machos/fêmeas), categoria, peso total ou médio, forma e preço, lote e pasto de destino, pagamento (à vista ou N parcelas), "mais opções" para frete/comissão/GTA. Decisões pendentes do dono estão na proposta (NF obrigatória? perfil?).
- Critério de aceite: registrar 50 cabeças com 8 campos preenchidos e ver lote, animais, pesagem de entrada e títulos criados; os testes de `purchaseRules.test.ts` continuam verdes.
- Esforço: M — Confiança: confirmada no código

### CPA-12 — Código morto e "Troca de gado" sem registro da contrapartida
- Severidade: P3
- Tipo: defeito
- Onde: `PurchaseManagement/components/Step1Negotiation.tsx`, `Step2Destination.tsx`, `Step3Desmembramento.tsx` (não importados em lugar nenhum); `purchaseRules.ts:148` (`troca` → nenhuma conta).
- Hoje: 381 linhas sem uso confundem a manutenção; compra por troca não gera título nem aponta quais animais saíram em troca.
- Na fazenda: troca de bezerros por vacas de descarte é comum; sem vínculo, o estoque de saída e o custo ficam soltos.
- Correção: apagar os três arquivos; na forma `troca`, exigir o romaneio de saída correspondente (seletor de romaneio do tipo VENDA para o mesmo parceiro) e gravar `lotes_compra.romaneio_troca_id`; a diferença de valor (torna) gera título a pagar ou a receber.
- Critério de aceite: `npm run build` e testes passam sem os arquivos; compra por troca mostra o romaneio vinculado e o título da torna.
- Esforço: P (remoção) / M (troca) — Confiança: confirmada no código

---

## Achados — Romaneios (embarque e venda)

### ROM-01 — A margem da venda ignora o custo dos tratos e perde os custos de lote depois da conclusão
- Severidade: P0
- Tipo: integração
- Onde: função viva `margem_romaneio` (migration `20261212160000_margem_romaneio_completa.sql`); `src/pages/Sales/Invoices.tsx:893-894` (consumidor); função viva `conclude_romaneio` (migration `20261210160000_venda_baixa_completa_numeracao_e_travas.sql`: `lote_id = NULL` em todos os animais ao concluir); função viva `apply_nutrition_feed` (o `INSERT INTO movimentacoes_estoque` não preenche `lote_pecuario_id`).
- Hoje: (a) nutrição = `movimentacoes_estoque.custo_total` com `lote_pecuario_id = a.lote_id` — coluna que só a saída manual de estoque preenche (`src/lib/movimentacaoEstoque.ts`); os tratos gravam o custo em `custos_animal` e não entram. No banco hoje há 0 movimentações com `lote_pecuario_id`. (b) nutrição e sanidade de lote dependem de `a.lote_id`, que `conclude_romaneio` zera; a nota só pode ser emitida depois do acerto, que exige romaneio Concluído → esses dois custos são sempre 0 na margem exibida. (c) o `JOIN lotes l ON l.id = a.lote_compra_id` compara com a tabela errada (`lote_compra_id` referencia `lotes_compra`), então o custo por cabeça do lote nunca é usado. (d) o rateio de sanidade divide por **todos** os animais que têm aquele `lote_id` (inclusive excluídos).
- Na fazenda: a margem mostrada na venda de um lote de confinamento é praticamente "receita − boi magro": infla o resultado em dezenas de reais por @ e pode levar a aceitar preço abaixo do custo.
- Correção: (1) função `fn_custo_animal(p_animal_id uuid) RETURNS TABLE(aquisicao, nutricao, sanidade, maquinario, frete)` com a mesma base de `get_dashboard_custeio`: `aquisicao = valor_compra`; `nutricao = Σ custos_animal.valor_total_aplicado`; `sanidade = Σ sanidade_animais.valor_total_aplicado` + `Σ sanidade.custo` com `animal_id` direto; `maquinario`/`frete` das views da Frota; refatorar `get_dashboard_custeio` para usá-la (uma regra só). (2) migration: colunas em `romaneios_animais`: `custo_aquisicao, custo_nutricao, custo_sanidade, custo_outros numeric` preenchidas dentro de `conclude_romaneio` **antes** de limpar lote/pasto (foto do custo na saída). (3) reescrever `margem_romaneio` somando essas colunas (para romaneios antigos sem a foto, cair em `fn_custo_animal`); manter `SECURITY INVOKER` e acrescentar a guarda `fn_pode_modulo('financeiro','read')`. (4) exibir o bloco "Resultado" também em `RomaneioDetailsModal` (receita líquida, custos por grupo, margem total, por cabeça e por @ vendida), só com `can('financeiro','read')`.
- Critério de aceite: animal ZZ com `valor_compra` 3.000, R$ 500 em tratos e R$ 50 em sanidade; embarcar, concluir e acertar por R$ 4.500 → margem = 950 (hoje a função devolve `margem_completa` = 1.500). Repetir a consulta depois da conclusão dá o mesmo número.
- Esforço: M — Confiança: confirmada no código

### ROM-02 — Transferência sem fazenda de destino é baixada como "Abate"
- Severidade: P1
- Tipo: defeito
- Onde: função viva `conclude_romaneio`: `baixa_tipo = CASE v_destino WHEN 'VENDA' THEN 'VENDA' ELSE 'ABATE' END` e `baixa_motivo = … 'Abate' || ' — Romaneio …'` no ramo que não é transferência interna; `src/components/Modals/RomaneioEmbarqueModal.tsx:955-962` (a fazenda de destino só é obrigatória quando `fazendasDestino.length > 0`) e `:1087-1098` (destino gravado por um segundo `UPDATE`, que pode falhar).
- Hoje: tenant com uma única fazenda (ou falha no segundo `UPDATE`) cria romaneio de TRANSFERÊNCIA sem `fazenda_destino_id`. Na conclusão os animais ficam `TRANSFERIDO` com `baixa_tipo = 'ABATE'` e motivo "Abate — Romaneio …" (é o que o dossiê mostra, `AnimalDetail.tsx:1108-1109`).
- Na fazenda: gado mandado para arrendamento, parceria ou outra propriedade do grupo (outro CPF) aparece como abatido no histórico e em qualquer relatório por tipo de baixa.
- Correção: migration em `conclude_romaneio`: `baixa_tipo = CASE v_destino WHEN 'VENDA' THEN 'VENDA' WHEN 'ABATE' THEN 'ABATE' ELSE 'TRANSFERENCIA' END`, motivo "Transferência — Romaneio …". Script de correção de dados: `UPDATE animais SET baixa_tipo='TRANSFERENCIA', baixa_motivo = replace(baixa_motivo,'Abate —','Transferência —') WHERE status='TRANSFERIDO' AND baixa_tipo='ABATE'`. No front: quando não houver outra fazenda, o campo vira "Destino externo (propriedade de terceiro)" com nome e município obrigatórios; mover a gravação de `fazenda_destino_id` para dentro de `process_romaneio_embarque` (ver ROM-14).
- Critério de aceite: tenant com 1 fazenda → transferência concluída → animal com `baixa_tipo = 'TRANSFERENCIA'` e dossiê "Saiu em dd/mm · transferência".
- Esforço: P — Confiança: confirmada no código

### ROM-03 — A lista de animais para embarque corta em 1.000 (sem paginação) e traz todas as pesagens de cada animal
- Severidade: P1
- Tipo: defeito
- Onde: `src/components/Modals/RomaneioEmbarqueModal.tsx:444-457` (consulta única a `animais` com `pesagens ( peso, data_pesagem )` embutido, sem `.range`), `:410-418` (todas as `sanidade` REALIZADAS da fazenda, sem limite de data nem paginação).
- Hoje: o PostgREST devolve no máximo 1.000 linhas. Fazenda com mais de 1.000 animais ativos não enxerga parte do rebanho na seleção (sem aviso), e a carência calculada na tela usa só as 1.000 primeiras linhas de sanidade (o servidor ainda bloqueia, mas a tela mostra "liberado").
- Na fazenda: confinamento de 3.000 cabeças não consegue montar o embarque do lote que ficou fora do corte.
- Correção: (1) trocar por `fetchAllRows` (mesmo utilitário do `BatchFeedForm`) com `.order('id')`; remover o embed de `pesagens` e usar `peso_atual` + a data da última pesagem via RPC `get_animais_embarque(p_tenant_id, p_fazenda_id, p_lote_id default null)` que devolve `id, brinco, raca, sexo, categoria, lote_id, lote_nome, peso_atual, data_ultima_pesagem, em_carencia, liberacao` usando `fn_animais_em_carencia_abate` (uma regra só, ver ROM-06); (2) carregar por lote: a lista só busca quando um lote é escolhido ou há busca por brinco (≥ 3 caracteres); "todos" pagina de 200 em 200 com rolagem.
- Critério de aceite: fazenda de teste com 1.200 animais ativos → filtrar o lote que contém o animal nº 1.150 (por ordem de id) e selecioná-lo; contador "em carência" igual a `select count(*) from get_animais_em_carencia(...)`.
- Esforço: M — Confiança: confirmada no código

### ROM-04 — Acerto com o frigorífico só pelo total do lote: sem peso de carcaça por animal, classificação nem preço por categoria
- Severidade: P1
- Tipo: lacuna funcional
- Onde: função viva `registrar_acerto_romaneio` (migration `20261210140000_romaneio_acerto_de_venda.sql`): um `peso_carcaca_kg` total, um `preco`, totais de bonificações/descontos; `src/utils/acertoRomaneio.ts:97-162`; `RomaneioEmbarqueModal.tsx:1051-1058` e `:3015` (preço por categoria vira texto nas observações; o romaneio guarda só o preço médio).
- Hoje: o acerto registra carcaça total × um preço, mais bonificações e descontos em valor único; o valor de venda por animal é rateado pelo peso de **embarque**. Não existe peso de carcaça por animal, rendimento individual, acabamento/dentição/sexo, condenações, nem preço diferente para boi, vaca e novilha.
- Na fazenda: o romaneio de abate do frigorífico vem por animal (sequência, sexo, dentição, acabamento, peso de carcaça) e paga preços diferentes por categoria, com bonificações (precoce, rastreado, cota) e descontos (contusão, condenação). Rendimento por animal/lote de origem/fornecedor é o que fecha o ciclo de melhoria (qual boi magro rendeu). Divergência de quantidade entre embarcado e abatido precisa aparecer.
- Correção: (1) migration: `romaneios_animais` ganha `peso_carcaca_kg, rendimento_pct, preco_arroba, valor_bruto, bonificacao, desconto, classificacao jsonb` (`{acabamento, denticao, conformacao, observacao}`), e tabela `romaneio_acerto_categorias(romaneio_id, categoria, cabecas, peso_carcaca_kg, preco_arroba, valor)`; `romaneio_acerto_ajustes(romaneio_id, tipo 'BONIFICACAO'|'DESCONTO', descricao, valor)`. (2) `RomaneioAcertoModal`: três níveis — "Total do lote" (atual), "Por categoria" (linhas boi/vaca/novilha… com cabeças, kg de carcaça e preço; soma = bruto) e "Por animal" (grade com colar de planilha/CSV do frigorífico: brinco ou sequência, kg de carcaça, preço, classificação). Bonificações e descontos em linhas nomeadas. (3) `registrar_acerto_romaneio` aceita `p_acerto.categorias[]`, `animais[]`, `ajustes[]`; valida `Σ categorias = bruto`, `Σ carcaça animais = carcaça total` (tolerância 0,5 kg), rendimento por animal entre 35 e 70% (`RENDIMENTO_PLAUSIVEL`); `valor_venda` por animal = seu valor bruto + rateio dos ajustes; divergência de cabeças (abatidos ≠ vivos na chegada) vira campo `divergencia_cabecas` com justificativa obrigatória. (4) relatório "Rendimento por lote/fornecedor de origem".
- Critério de aceite: romaneio com 2 bois e 1 vaca; acerto por categoria (bois 560 kg a R$ 320, vaca 230 kg a R$ 290) → bruto = 560/15×320 + 230/15×290 = 16.393,33; `valor_venda` da vaca reflete o preço dela; acerto por animal grava rendimento individual.
- Esforço: G — Confiança: confirmada no código

### ROM-05 — Romaneio concluído não pode ser estornado
- Severidade: P1
- Tipo: lacuna funcional
- Onde: função viva `cancel_romaneio` (migration `20261206160000_romaneio_motivo_cancelamento.sql`): só `status IN ('Pendente','Em Trânsito')`; `src/pages/Bovinocultura/RomaneioManagement.tsx:532-535` ("Romaneio concluído não pode ser cancelado").
- Hoje: concluiu por engano (romaneio errado, destino errado, animal marcado morto indevidamente, venda desfeita/devolução) → não há caminho pela tela. Animais ficam VENDIDO/ABATIDO sem lote nem pasto, título a receber criado.
- Na fazenda: erro de operação acontece; a correção hoje exige SQL (a exclusão lógica de animal vendido também é travada por `rpc_soft_delete_animal`).
- Correção: RPC `estornar_conclusao_romaneio(p_id, p_tenant_id, p_motivo)` (`fn_pode_modulo('bovinocultura_romaneios','delete')`): recusa se houver nota de saída ligada (`notas_saida.romaneio_id`) ou título `RECEBIDO` ("estorne o recebimento/cancele a nota antes"); apaga o título `PENDENTE` do romaneio; limpa os campos de acerto e de chegada; devolve os animais para `EM_TRANSITO` com `baixa_*` e `valor_venda` nulos, restaurando `lote_id` a partir de `historico_movimentacao_animal` (linha "SAÍDA … — Romaneio X" gravada na conclusão) e `pasto_id` nulo (com aviso para realocar); mortos no transporte voltam a `EM_TRANSITO` também; romaneio volta a "Em Trânsito"; grava `romaneio_historico`. Depois disso o usuário pode cancelar (volta a ATIVO) ou concluir de novo. Botão "Estornar conclusão" na linha do romaneio Concluído, com modal de motivo (reaproveitar `RomaneioCancelModal`).
- Critério de aceite: concluir um romaneio ZZ, estornar com motivo → animais `EM_TRANSITO` no lote de origem, sem título a receber, romaneio "Em Trânsito"; com título recebido, a RPC recusa com a mensagem.
- Esforço: M — Confiança: confirmada no código

### ROM-06 — Carência e datas calculadas com a data em UTC; a regra de carência existe em quatro cópias
- Severidade: P2
- Tipo: regra de negócio
- Onde: função viva `process_romaneio_embarque` (`… >= CURRENT_DATE` e `COALESCE(data_embarque, CURRENT_DATE)`); função viva `conclude_romaneio` (`v_chegada … CURRENT_DATE`); função viva `get_dashboard_resumo` (`>= CURRENT_DATE`); `RomaneioEmbarqueModal.tsx:422-433` (cópia no navegador); regra oficial em `fn_animais_em_carencia_abate` (usa `America/Sao_Paulo`). `SHOW TimeZone` no banco = `UTC`.
- Hoje: entre 21h e 24h de Brasília o `CURRENT_DATE` do banco já é o dia seguinte. O embarque libera um dia antes o animal cuja carência termina "hoje", o painel conta um animal a menos em carência, e chegada/embarque sem data assumem amanhã (e a "data futura" passa na validação).
- Na fazenda: embarque noturno é rotina (animais viajam de madrugada para abate cedo). Carência é segurança do alimento: não pode ter três relógios.
- Correção: migration: (1) em `process_romaneio_embarque`, trocar o `EXISTS` inline por `EXISTS (SELECT 1 FROM fn_animais_em_carencia_abate(v_auth_tenant, v_ref) c WHERE c.animal_id = v_animal_id)` com `v_ref := GREATEST(coalesce(data_embarque, v_hoje), v_hoje)` e `v_hoje := (now() AT TIME ZONE 'America/Sao_Paulo')::date`; (2) em `conclude_romaneio` e `get_dashboard_resumo`, trocar todo `CURRENT_DATE` por `v_hoje`; `get_dashboard_resumo` passa a contar via `fn_animais_em_carencia_abate`; (3) front: a marcação "em carência" vem da RPC `get_animais_embarque` (ROM-03); apagar o cálculo local. Varredura: `grep -n "CURRENT_DATE" supabase/migrations` nas funções vivas do bloco e corrigir as demais (ex.: `get_dashboard_custeio` usa `CURRENT_DATE - a.created_at::date`).
- Critério de aceite: teste em transação com `set local time zone 'UTC'` e relógio simulado às 02:00 UTC (23:00 de Brasília) do último dia de carência → embarque de ABATE recusado; o painel conta o animal.
- Esforço: P — Confiança: confirmada no código

### ROM-07 — Funrural/Senar do acerto é digitado à mão, não usa a configuração fiscal, e o título nasce pelo líquido
- Severidade: P2
- Tipo: integração
- Onde: `src/pages/Bovinocultura/components/RomaneioAcertoModal.tsx:86-87`, `:170-177`, `:423-446` (percentual livre de 0 a 10%); `src/utils/acertoRomaneio.ts:89-95`; função viva `registrar_acerto_romaneio` (`valor_total` do título = `v_liquido`); configuração `tenant_config_fiscal.funrural_aliquota_venda` (`20261214200000_config_fiscal_tenant.sql`) e hook `src/hooks/useConfigFiscal.ts` — não usados aqui.
- Hoje: o usuário digita o percentual a cada acerto; o sistema não sugere nada. A conta a receber é criada pelo valor líquido; bruto, bonificações, descontos e retenção ficam só nas colunas do romaneio.
- Na fazenda: a alíquota é da empresa (PF/PJ, opção pela folha), definida pelo contador — o sistema já tem onde guardar. Para o livro caixa (LCDPR) e a DRE, a receita é o bruto e a retenção é dedução/despesa tributária; registrar só o líquido subavalia a receita.
- Correção: (1) `RomaneioAcertoModal`: pré-preencher `funruralPct` com `useConfigFiscal().funrural_aliquota_venda` em acerto novo, rótulo "conforme Configuração Fiscal" e link para a tela quando vazio; se a empresa não sofre retenção (campo nulo/0), esconder o bloco atrás de "informar retenção". (2) servidor: se `p_acerto.funrural_pct` vier nulo e existir alíquota configurada, usar a configurada; gravar `funrural_origem` (`CONFIG` | `MANUAL`). (3) financeiro: manter o título a receber pelo líquido (é o que entra no banco) **e** gravar o detalhamento para a DRE/LCDPR: colunas `contas_receber.valor_bruto`, `valor_retencoes` (migration) preenchidas pelo acerto, e o relatório de DRE (`report-handlers/financeiroDre.ts`) passa a usar `valor_bruto` como receita e `valor_retencoes` como dedução quando preenchidos. Confirmar o tratamento com o contador antes de mudar a DRE.
- Critério de aceite: empresa com alíquota de venda configurada → abrir acerto novo já mostra o percentual e o valor retido; título com líquido, `valor_bruto` e `valor_retencoes` preenchidos; DRE mostra receita bruta e dedução.
- Esforço: M — Confiança: confirmada no código

### ROM-08 — Conta a receber da venda: um título, vencimento fixo em 30 dias, cliente achado pelo nome
- Severidade: P2
- Tipo: integração
- Onde: função viva `conclude_romaneio`, bloco "Financeiro" (`v_chegada + 30`, busca do cliente por CNPJ/CPF ou `lower(nome)`, só cria se `valor_estimado > 0`); `process_romaneio_embarque` grava `comprador` como texto.
- Hoje: o romaneio guarda o comprador como texto + documento; o título é um só, vence 30 dias após a chegada (ajustável só no acerto) e pode nascer sem `cliente_id` quando o nome não bate.
- Na fazenda: frigorífico paga à vista com desconto, a 30 dias, ou em 2 parcelas; venda de gado magro para outro produtor costuma ser parcelada. Título sem cliente não entra no limite de crédito nem na carteira por cliente.
- Correção: (1) `romaneios.cliente_id uuid REFERENCES parceiros` (migration) preenchido no embarque (o modal já tem autocomplete de comprador e cadastra o novo, `RomaneioEmbarqueModal.tsx:689-736`); manter `comprador` como nome de exibição; `conclude_romaneio`/`registrar_acerto_romaneio` usam `cliente_id` direto; (2) condição de pagamento no embarque e no acerto: `prazo_dias` (padrão do cadastro do cliente, senão 30) e `num_parcelas` (1–12) com intervalo; o acerto gera N títulos (`romaneio_id` deixa de ser único: trocar o índice único por `(romaneio_id, parcela)`), a última parcela absorve os centavos; (3) romaneio de venda sem valor estimado: criar o título no acerto (já faz).
- Critério de aceite: acerto de R$ 30.000 em 2 parcelas (30/60 dias) gera 2 títulos de R$ 15.000 ligados ao cliente do romaneio; refazer o acerto com tudo pendente substitui os 2.
- Esforço: M — Confiança: confirmada no código

### ROM-09 — Venda sem frete e sem vínculo com a Frota
- Severidade: P2
- Tipo: integração
- Onde: função viva `process_romaneio_embarque` (colunas gravadas: placa, motorista, tipo de veículo — sem valor de frete); `information_schema` não mostra `romaneios.valor_frete`/`frete_por_conta`; `supabase/migrations/20261215100000_frota_fretes_a_b_c_e_cpv_de_vendidos.sql` (sem referência a romaneio); `vw_frota_frete_animal` só considera fretes `COMPRA`/`INTERNO`.
- Hoje: placa e motorista são texto; não há quem paga o frete, valor, transportadora nem ligação com veículo/motorista da frota.
- Na fazenda: frete de venda por conta do vendedor é despesa da venda (entra na margem); com caminhão próprio é uma viagem da frota (diesel, hodômetro, motorista). Hoje nada disso chega ao resultado.
- Correção: (1) migration: `romaneios.frete_por_conta` (`COMPRADOR` | `VENDEDOR_TERCEIRO` | `VENDEDOR_FROTA`), `valor_frete`, `transportadora_id`, `veiculo_id`, `motorista_id`; (2) modal de embarque: bloco "Frete" — frota própria lista veículos/motoristas da Frota e preenche placa/nome; terceiro pede transportadora (parceiro) e valor; (3) na conclusão: `VENDEDOR_TERCEIRO` gera `contas_pagar` (categoria "Frete de venda", fornecedor = transportadora, vencimento = chegada) e `frota_fretes` tipo `VENDA` com `romaneio_id`; `VENDEDOR_FROTA` gera só o `frota_fretes` (custo apurado pela Frota); (4) `margem_romaneio` subtrai o frete de venda.
- Critério de aceite: romaneio com frete de terceiro de R$ 2.000 → título a pagar criado na conclusão e margem R$ 2.000 menor; cancelar o romaneio antes da conclusão não deixa título.
- Esforço: M — Confiança: confirmada no código

### ROM-10 — Do romaneio não se chega à nota fiscal; o "Gerar NF" não faz nada
- Severidade: P2
- Tipo: integração
- Onde: `src/pages/Bovinocultura/RomaneioManagement.tsx:1042-1050` (`onGerarNF` só fecha o modal); `src/pages/Sales/Invoices.tsx:386-419` (a nota de saída a partir do romaneio existe, mas só pela tela de Vendas); `RomaneioDetailsModal.tsx` (sem referência a nota).
- Hoje: o número da NF-e no romaneio é texto livre. A emissão/registro da nota de venda de animais é feita em Vendas > Notas escolhendo o romaneio (exige acerto e GTA). Nada na tela de romaneios indica isso nem mostra se o romaneio já tem nota.
- Na fazenda: gado não sai da porteira sem nota e GTA; a nota é emitida **antes** do embarque (com valor estimado/pauta), não depois do acerto. O fluxo atual só permite a nota depois do acerto.
- Correção: (1) coluna calculada na lista: selo "Nota nº X" / "Sem nota" via `notas_saida.romaneio_id` (consulta agregada); (2) botão "Emitir nota" na linha e nos detalhes → `navigate('/vendas/notas?romaneio=<id>')` abrindo o formulário com o romaneio escolhido (ajustar `Invoices.tsx` para ler o parâmetro); visível com `can('comercial','write')`; (3) permitir nota **antes** do acerto com o valor estimado (flag `valor_provisorio`) e ajuste por nota complementar/acerto depois — hoje `Invoices.tsx:403` bloqueia; decisão fiscal do dono/contador; (4) renomear `onGerarNF` para `onSalvo`.
- Critério de aceite: romaneio com acerto → "Emitir nota" abre Vendas com o romaneio carregado; depois de salvar, a lista de romaneios mostra o número da nota.
- Esforço: M — Confiança: confirmada no código

### ROM-11 — A tela exige fazenda selecionada e carrega todos os romaneios sem paginação
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Bovinocultura/RomaneioManagement.tsx:120-138` (`enabled: !!activeFarmId`, `select('*')` sem `.range`, sem `.eq('tenant_id')`).
- Hoje: no modo "todas as fazendas" (`isGlobalMode`) a consulta não roda: lista e KPIs vazios, sem explicação. Em fazenda com mais de 1.000 romaneios o histórico é cortado; filtros e KPIs são feitos em memória.
- Na fazenda: o dono com 3 fazendas olha o consolidado e acha que não há embarques.
- Correção: `enabled: !!activeTenantId && (isGlobalMode || !!activeFarmId)`; `.eq('tenant_id', activeTenantId)` + `applyFarmFilter`; paginação no servidor (`.range`, `count: 'exact'`) com filtros (status, período, busca) no servidor; KPIs por RPC `get_romaneios_resumo(p_tenant_id, p_fazenda_id, p_data_ini, p_data_fim)`; coluna "Fazenda" visível no modo global. "Novo embarque" continua exigindo fazenda (mensagem clara).
- Critério de aceite: modo "todas as fazendas" lista os romaneios das duas fazendas de teste com a coluna Fazenda.
- Esforço: P — Confiança: confirmada no código (comportamento do modo global: suspeita, testar)

### ROM-12 — PDF do romaneio sem a lista de animais e com a marca do sistema no cabeçalho
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/pages/Bovinocultura/RomaneioManagement.tsx:176-187` (cabeçalho "TAUZE PECUÁRIA / TECNOLOGIA E GESTÃO AGROPECUÁRIA PREMIUM" com o CNPJ do cliente), `:224` (`'Fazenda Modelo Tauze'`), `:277-299` (só composição por categoria/raça; valores "—"), `:377` ("PDF Oficial").
- Hoje: o documento sai com o nome do software como emitente, sem a relação de brincos, sem peso por animal, sem lote de origem, sem dados do acerto.
- Na fazenda: o romaneio que acompanha a carga (e que o frigorífico confere) é a lista de animais: brinco/SISBOV, sexo, idade/categoria, peso. O cabeçalho precisa ser o produtor (nome/razão, CPF/CNPJ, IE, fazenda, município).
- Correção: cabeçalho com `tenant.name`/razão social, documento, IE e `activeFarm.name` + município (sem texto promocional; rodapé pequeno "gerado pelo Tauze ERP"); buscar `romaneios_animais` ⨝ `animais` (brinco, brinco eletrônico, sexo, categoria, raça, lote, `peso_embarque`) e imprimir a relação paginada com total de cabeças e peso; bloco "Chegada e acerto" quando houver (peso de chegada, quebra, carcaça, rendimento, valor líquido); tirar a palavra "oficial"; mesma função usada pelo botão dos detalhes.
- Critério de aceite: romaneio com 30 animais gera PDF com 30 linhas, total de peso = Σ `peso_embarque`, cabeçalho com o nome do produtor.
- Esforço: P — Confiança: confirmada no código

### ROM-13 — Na venda o preço só pode ser informado por arroba
- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/components/Modals/RomaneioEmbarqueModal.tsx:563-606` (valor = @ × preço; para VENDA usa "@ viva" de 30 kg), `:973-977` (exige preço por @).
- Hoje: venda de gado magro/reposição precisa ser convertida para R$/@ viva. A compra aceita @, kg vivo, cabeça e valor fechado (`purchaseRules.ts:542`).
- Na fazenda: bezerro e garrote são vendidos por cabeça ou por kg vivo; vaca de descarte muitas vezes por valor fechado.
- Correção: reaproveitar `FormaNegociacao`/`valorPelaNegociacao` de `purchaseRules.ts` (mover para `src/utils/negociacaoGado.ts`): seletor "Forma de preço" no embarque de VENDA (`ARROBA`, `KG`, `CABECA`, `TOTAL`); ABATE segue por @ de carcaça; gravar `romaneios.forma_preco` e `preco_negociado` (migration) além do `preco_por_arroba` equivalente; `registrar_acerto_romaneio` sugere a base do acerto pela forma (`KG` → `PESO_VIVO`, `CABECA` → `CABECA`, `TOTAL` → `VALOR`).
- Critério de aceite: venda de 20 bezerros a R$ 2.800 por cabeça → valor estimado R$ 56.000 sem informar @; acerto abre na base "por cabeça".
- Esforço: P — Confiança: confirmada no código

### ROM-14 — Colunas sensíveis de `romaneios` alteráveis por `UPDATE` direto; fazenda de destino gravada fora da transação
- Severidade: P2
- Tipo: SaaS
- Onde: política `romaneios_update` (perfil com `bovinocultura_romaneios:write`); `RomaneioEmbarqueModal.tsx:1087-1098` e `:1184-1185` (`update({ fazenda_destino_id })`).
- Hoje: pela API, quem tem escrita pode mudar `status`, `valor_estimado`, `valor_liquido`, `tipo_destino`, `fazenda_destino_id` sem passar pelas RPCs (ex.: marcar "Concluído" sem baixar animais; trocar o destino de uma transferência em trânsito).
- Na fazenda/SaaS: o romaneio é documento de saída de patrimônio.
- Correção: migration: (1) `process_romaneio_embarque` e `update_romaneio_dados` passam a receber e gravar `fazenda_destino_id` (validando tenant e `≠ fazenda de origem`); remover os dois `UPDATE` do front; (2) gatilho `trg_romaneios_protege` `BEFORE UPDATE` recusando, em update direto (`pg_trigger_depth() = 1`), mudança de `status, tipo_destino, fazenda_destino_id, animais_qtd, valor_estimado, valor_bruto, valor_liquido, acerto_*, peso_chegada_kg, mortos_qtd`.
- Critério de aceite: `supabase.from('romaneios').update({status:'Concluído'})` → erro; criar transferência com destino grava tudo em uma chamada.
- Esforço: P — Confiança: confirmada no código

### ROM-15 — Limite de quebra fixo em 4% e peso de chegada não vira pesagem
- Severidade: P3
- Tipo: regra de negócio
- Onde: `src/pages/Bovinocultura/components/RomaneioChegadaModal.tsx:201-205` (`quebra > 4`); função viva `conclude_romaneio` (guarda `peso_chegada_kg` só no romaneio).
- Hoje: o alerta de quebra usa 4% fixo, enquanto o valor estimado usa `quebraEmbarquePct` configurável (padrão 3%). Em transferência entre fazendas próprias o peso de chegada não atualiza o peso dos animais.
- Na fazenda: a quebra aceitável depende da distância/jejum; o gado transferido chega mais leve e o GMD seguinte fica errado sem a pesagem de chegada.
- Correção: alerta quando `quebra > quebraEmbarquePct + 1` (ler de `useParametrosPecuaria`); em `conclude_romaneio`, para TRANSFERÊNCIA interna com peso de chegada, inserir pesagem por animal rateada pelo `peso_embarque` (mesma técnica de `rpc_concluir_compra_animais`), observação "Pesagem de chegada — transferência".
- Critério de aceite: transferência de 2 animais (400 e 600 kg) com chegada 970 kg → pesagens de 388 e 582 kg na data da chegada.
- Esforço: P — Confiança: confirmada no código

---

## Achados — Painel

### PNL-01 — "Custo por @" é custo acumulado ÷ arrobas em estoque; não existe custo da @ produzida; margem mistura categorias e ignora custo fixo
- Severidade: P1
- Tipo: regra de negócio
- Onde: função viva `get_dashboard_custeio` (base em `20261206220000_dashboard_custeio_exige_permissao_financeira.sql`, com as views de Frota das migrations `20261213200000`/`20261214160000`/`20261215100000`); `src/pages/Bovinocultura/LivestockDashboard.tsx:159-204` (não envia `p_custo_fixo_dia`), `:447-466` (cartões "Custo por @ (carcaça)" e "Margem Est. (Cab)").
- Hoje: custo = `valor_compra` + tratos + sanidade + maquinário + frete de **todos** os animais vivos com custo > 0; @ = peso atual × rendimento ÷ 15. `custo_arroba = Σ custo ÷ Σ @`; `margem_cabeca = média(@ × CEPEA − custo)`. Animais sem custo (nascidos na fazenda) ficam fora; matrizes, touros e bezerros entram com o rendimento de boi gordo e o preço do boi gordo. `p_custo_fixo_dia` existe na função mas a tela nunca envia (fica 0).
- Na fazenda: o número que se compara com o preço de venda é o **custo da @ produzida** (custos de produção do período ÷ @ ganhas no período). O que a tela mostra é "quanto custa a @ que tenho em pé", dominado pelo preço do boi magro; e a "margem" atribui preço de boi gordo a vaca de cria e bezerro. Sem custo fixo (mão de obra, arrendamento, depreciação) a margem é sempre otimista.
- Correção: (1) função `get_dashboard_custo_arroba_produzida(p_tenant_id, p_fazenda_id, p_dias int default 90)`: numerador = Σ `custos_animal` + Σ `sanidade_animais` + maquinário + frete interno no período + `custo_fixo_dia × animal_dias`; denominador = Σ ganho de peso dos animais com 2 pesagens no período × rendimento ÷ 15 (mesmos pares de `get_dashboard_gmd`); devolver também `animal_dias`, `arrobas_produzidas`, `animais_com_pesagem`. (2) parâmetro `custoFixoCabDia` em Configurações > Bovinocultura (`fazendas.configuracoes.pecuaria`), enviado às duas RPCs; alternativa mais precisa numa segunda etapa: ratear as despesas do Financeiro por centro de custo "Pecuária" ÷ animal-dias. (3) cartões: "Custo da @ produzida (90 dias)" e "Custo médio da @ em estoque" (rótulo honesto do cálculo atual); a margem passa a ser calculada **só** para animais de `finalidade`/categoria de engorda (macho ≥ 12 meses ou em lote de confinamento/terminação), com subtítulo "N animais de engorda"; demais categorias fora. (4) animais sem custo: mostrar contagem com link para a lista.
- Critério de aceite: cenário ZZ: 10 bois ganharam 600 kg no total em 90 dias, custos do período R$ 4.800, rendimento 52% → @ produzidas = 20,8; custo da @ produzida = R$ 230,77. Vacas de cria não entram na margem.
- Esforço: M — Confiança: confirmada no código

### PNL-02 — Autonomia do silo soma todos os insumos em um único estoque
- Severidade: P2
- Tipo: regra de negócio
- Onde: função viva `get_dashboard_silo` (migration `20261211230000_produto_peso_unitario_kg_para_trato.sql`): `Σ estoque de produtos de nutrição (kg)` ÷ `Σ consumo de custos_animal em 14 dias`.
- Hoje: 500 t de silagem e 0 kg de núcleo mostram "60 dias de autonomia".
- Na fazenda: a ração para no primeiro ingrediente que acaba; a autonomia é a do ingrediente limitante.
- Correção: reescrever para calcular por produto: `dias_i = estoque_kg_i ÷ (consumo_14d_i ÷ base_dias_i)` usando `custos_animal.produto_id` (ou as saídas com `observacao LIKE 'trato_id:%'`); devolver `dias = MIN(dias_i)` entre os produtos com consumo, `limitante = nome do produto`, e a lista ordenada. Cartão: "Autonomia: 6 dias (núcleo)" com clique abrindo a lista por insumo; limite de alerta configurável (`autonomiaAlertaDias`, padrão 15, hoje fixo em `LivestockDashboard.tsx:131`).
- Critério de aceite: silagem 10.000 kg (consumo 500 kg/dia) e núcleo 30 kg (consumo 10 kg/dia) → autonomia 3 dias, limitante "núcleo".
- Esforço: P — Confiança: confirmada no código

### PNL-03 — Faltam mortalidade, peso médio, movimentação do período e filtro por período/categoria
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/pages/Bovinocultura/LivestockDashboard.tsx:228-256` (4 cartões do handler + 2 de custo), `src/hooks/report-handlers/livestockOverview.ts` (Estoque, GMD, Lotação, Carência).
- Hoje: o painel não tem mortalidade, peso médio do rebanho, entradas (compras/nascimentos) e saídas (vendas/abates/mortes) do período, nem recorte por categoria ou período (só 30/90 dias no gráfico de GMD).
- Na fazenda: o "retrato do mês" do pecuarista é o inventário: saldo inicial + nascimentos + compras − vendas − mortes = saldo final, com peso médio e @ em estoque, e mortalidade acumulada no ano (alvos usuais: < 1–2% adultos, < 3–5% bezerros — parâmetros do cliente).
- Correção: RPC `get_dashboard_movimento_rebanho(p_tenant_id, p_fazenda_id, p_ini date, p_fim date)` devolvendo por categoria: saldo inicial, nascimentos (`origem='NASCIMENTO'`), compras (`origem='COMPRA'` com chegada no período), transferências entrada/saída, vendas, abates, mortes (por `baixa_tipo`/`baixa_data`), saldo final, peso médio e @ em estoque; `mortalidade_pct = mortes ÷ (saldo inicial + entradas) × 100`. Reaproveitar o fechamento mensal do rebanho (`20261214300000_fechamento_mensal_do_rebanho.sql`) como fonte quando o mês estiver fechado. Cartões "Peso médio" e "Mortalidade (ano)"; bloco "Movimentação do mês" com seletor de período; todos os cartões respeitam o mesmo filtro de fazenda.
- Critério de aceite: mês com 100 de saldo inicial, 20 compras, 10 vendas e 1 morte → saldo final 109 e mortalidade 0,83%.
- Esforço: M — Confiança: confirmada no código

### PNL-04 — "Estoque" conta animais comprados que ainda não chegaram; lotação assume 1 UA para animal sem peso
- Severidade: P2
- Tipo: regra de negócio
- Onde: função viva `get_dashboard_resumo` (rebanho = `ATIVO` + `QUARENTENA`); `PurchaseForm.tsx:1007-1008` (animais nascem `QUARENTENA` com a compra ainda `PENDENTE`/`EM_TRANSITO`); função viva `get_paddock_lotation_summary` (`CASE WHEN peso_atual > 0 THEN peso_atual/450 ELSE 1 END`).
- Hoje: uma compra registrada hoje para chegar em 10 dias já aumenta o "Estoque Biológico" e entra na base de custo/@. Bezerro sem peso conta 1 UA (450 kg) na lotação.
- Na fazenda: o que está no caminhão ou ainda no vendedor não é estoque da fazenda; bezerro ao pé conta ~0,25–0,4 UA.
- Correção: (1) em `get_dashboard_resumo`, `get_dashboard_custeio` e `get_dashboard_gmd`: excluir animais cuja compra está `PENDENTE`/`EM_TRANSITO` (`NOT EXISTS` em `lotes_compra`) e devolver `a_caminho` separado; cartão "Estoque: 1.250 cab. (+80 a caminho)"; (2) lotação: sem peso, usar o peso médio da categoria no rebanho (subconsulta `avg(peso_atual)` por categoria) e, na falta, `UA_PADRAO_CATEGORIA` (Bezerro 0,3; Garrote/Novilha 0,6; Boi/Vaca 1,0; Touro 1,25 — configurável); devolver `animais_sem_peso`.
- Critério de aceite: registrar compra de 10 cabeças sem chegada → estoque não muda e aparece "+10 a caminho"; 10 bezerros sem peso num pasto contam 3,0 UA.
- Esforço: P — Confiança: confirmada no código

### PNL-05 — O painel decide os módulos do plano por regra própria
- Severidade: P3
- Tipo: SaaS
- Onde: `src/pages/Bovinocultura/LivestockDashboard.tsx:53-66` (`planModules.includes('Bovinocultura:Reprodução')`, exceção para `BETA_FREE`); regra central em `src/utils/planModules.ts:35` (`planoTemModulo`, usada pelo menu e pela guarda de rota — commit `9f7edc5`).
- Hoje: nomes de tela divergentes (o motivo do commit `39ed0a2`) podem esconder cartões no painel mesmo com o módulo liberado no menu, ou o contrário.
- Na fazenda/SaaS: cliente vê o menu "Nutrição" mas o cartão do silo some.
- Correção: trocar `hasModule` por `planoTemModulo(planModules, 'Bovinocultura:<nome>')` (mesmos nomes usados em `PermissionGuard`), removendo a exceção local.
- Critério de aceite: plano de teste com Nutrição liberada mostra o cartão do silo; sem ela, some do menu e do painel.
- Esforço: P — Confiança: suspeita (equivalência dos nomes entre as duas regras não testada)

### PNL-06 — Linguagem distante do pecuarista
- Severidade: P3
- Tipo: usabilidade
- Onde: `src/pages/Bovinocultura/LivestockDashboard.tsx:262-271` ("Intelligence Hub", "Visão 360º da performance biológica…"), `:232` ("Estoque Biológico"); `bovinocultura.ts:1611` ("Consumo Médio DM"), `:669`/`:682` ("DOF", "CPD"); `NutritionManagement.tsx:1071` ("Logs"); `ConfinementManagement.tsx:255` ("Check-in"), `CheckOutModal` ("Check-out").
- Hoje: títulos em inglês e siglas de software/feedlot americano.
- Na fazenda: o usuário fala "painel", "rebanho", "dias de cocho", "diária", "entrada/saída do confinamento", "matéria seca".
- Correção: trocar rótulos: "Painel do rebanho"; "Rebanho (cabeças)"; "Consumo de matéria seca"; "Dias de cocho"; "Diária (R$/cab/dia)"; "Histórico"; "Entrada no confinamento" / "Fechamento do lote". Só texto; conferir testes que procuram os rótulos antigos (`CARD_CONFIG` em `LivestockDashboard.tsx:228-256` usa o rótulo como chave — trocar junto no handler).
- Critério de aceite: nenhuma das expressões antigas aparece nas 5 telas; cartões continuam com ícone e navegação.
- Esforço: P — Confiança: confirmada no código

---

## Integrações

| Ação | Efeito esperado em outro módulo | O que acontece hoje | ID |
| --- | --- | --- | --- |
| Lançar trato | Baixa de cada insumo no estoque (depósito certo), custo no animal/lote | Feito e atômico (`apply_nutrition_feed`): saída no razão + `custos_animal` + `nutricao_animais`; um depósito só; animais em quarentena ficam fora | NUT-01, NUT-06 |
| Estornar trato | Devolução ao estoque ao custo original, retirada do custo | Feito e atômico (`estornar_trato`), com permissão de exclusão e motivo | — |
| Lançar trato | Custo do ciclo do confinamento | Só entra o trato lançado por lote; trato por animal fica fora | CONF-02 |
| Check-in do confinamento | Saída do pasto (lotação e histórico) | `pasto_id` zerado em chamada separada, sem histórico; não atômico | CONF-06 |
| Check-out do confinamento | Fechamento com custo total e resultado; encaminhar para o romaneio | Custo parcial calculado no navegador; link para o romaneio com o lote pré-selecionado funciona | CONF-01, CONF-02 |
| Registrar compra | Animais, pesagem de entrada, lote, nota de entrada, contas a pagar | Feito e atômico (`rpc_registrar_compra_animais`); parcelas montadas no cliente sem conferência; sem Funrural | CPA-01, CPA-04 |
| Registrar compra | Frete na Frota / título da transportadora | Título sem fornecedor (nome na descrição); nada na Frota; risco de dupla contagem no painel | CPA-09 |
| Registrar chegada da compra | Peso de chegada, quebra, mortes, pasto, liberação da quarentena | Feito e atômico; não recalcula valor/parcelas; `lotes.quantidade_recebida` não desconta mortos | CPA-02 |
| Cancelar / excluir compra | Estorno de animais, títulos, lote e nota | Atômico; no cancelamento a nota de entrada permanece ativa | CPA-08 |
| Embarcar (romaneio) | Travar animais, conferir carência e GTA | Feito e atômico; carência com data UTC; destino da transferência gravado fora da transação | ROM-06, ROM-14 |
| Concluir romaneio | Baixa dos animais, histórico, conta a receber | Feito e atômico; 1 título em +30 dias, cliente por nome; transferência sem destino vira "Abate" | ROM-02, ROM-08 |
| Acerto do romaneio | Atualizar título, valor de venda por animal, rendimento | Feito e atômico, só no nível do lote; retenção digitada; título pelo líquido | ROM-04, ROM-07 |
| Venda concluída | Nota fiscal de saída | Só pelo módulo Vendas, depois do acerto; sem atalho nem indicação na tela de romaneios | ROM-10 |
| Venda concluída | Resultado (margem) do lote vendido | `margem_romaneio` ignora tratos e zera custos de lote após a conclusão | ROM-01 |
| Venda | Frete da venda (Frota / contas a pagar) | Não existe | ROM-09 |
| Venda | Pedido / contrato de venda (preço travado, cronograma) | Não há vínculo entre romaneio e pedido/contrato (existem em Vendas: migrations `20261212140000`, `20261212180000`) — fora do escopo de leitura deste bloco; registrar como lacuna a confirmar com o bloco de Vendas | ROM-10 |
| Estornar venda concluída | Reverter baixa, título e acerto | Não existe | ROM-05 |
| Painel | Custos de estoque, sanidade, frota e financeiro | Soma compra + trato + sanidade + maquinário + frete; sem custo fixo; conceito de custo/@ inadequado | PNL-01 |

---

## Precisa de teste ao vivo

Usar o tenant de QA (`ad7620c4…`) ou dados com prefixo `ZZ`, e limpar ao final.

1. **ROM-01 (margem):** comprar 2 animais ZZ (R$ 3.000 cada) → lançar 1 trato no lote (anotar o custo) → Romaneios > Novo embarque (ABATE) → Confirmar saída → Confirmar chegada → Acerto (carcaça total, preço) → Vendas > Notas > nova nota escolhendo o romaneio → conferir a margem exibida: o custo de nutrição aparece? (esperado hoje: 0).
2. **ROM-02 (transferência):** em tenant com uma só fazenda, Novo embarque > Transferência (sem campo de destino) → saída → chegada → abrir o dossiê do animal: aparece "abate"?
3. **NUT-01 (quarentena):** Nova compra marcando "exige quarentena 14 dias" com lote de destino → Registrar chegada → Nutrição > Lançar trato → o lote aparece com 0 animais / é recusado?
4. **ROM-03 (corte em 1.000):** só em base com >1.000 animais ativos numa fazenda: abrir Novo embarque e contar os disponíveis (comparar com `select count(*) from animais where fazenda_id=… and status='ATIVO' and deleted_at is null and romaneio_id is null`).
5. **ROM-06 (UTC):** entre 21h e 24h, com um manejo cuja carência termina hoje: tentar embarcar o animal para ABATE e olhar o contador de carência do painel.
6. **ROM-11 (modo global):** selecionar "todas as fazendas" e abrir Romaneios: a lista vem vazia?
7. **CPA-06:** com duas fazendas, registrar uma compra em cada e conferir se a lista/KPIs mudam ao trocar a fazenda ativa.
8. **CPA-05 / ROM-14:** logado com perfil só de escrita, no console: `supabase.from('lotes_compra').update({status:'CONCLUIDO'}).eq('id', …)` e `supabase.from('romaneios').update({status:'Concluído'}).eq('id', …)` — passam?
9. **CPA-09 (frete em dobro):** compra FOB com frete de R$ 1.000 → Frota > Fretes > novo frete tipo Compra com o mesmo lote e valor → conferir se o "Custo por @" do painel sobe duas vezes.
10. **NUT-05 (escala):** em base de teste, lote com 2.000+ animais e dieta de 5 ingredientes: medir o tempo de "Lançar trato" e do estorno.
11. **CONF-01:** abrir o check-out em duas abas, alterar o peso de entrada do curral em uma (Editar) e fechar na outra: qual GMD/@ fica gravado?
12. **CONF-07:** com 13+ currais ativos, buscar o nome de um curral da 2ª página.
13. **CPA-10:** depois de uma compra em "lote fechado", procurar na tela de Animais/Pesagem um caminho para trocar os brincos `COMPRA-…` em massa.
14. **PNL-05:** tenant em plano com Nutrição liberada: o cartão "Autonomia do silo" aparece? E com plano sem Pesagens, o cartão de GMD some?
15. **Não-admin:** repetir os fluxos de trato, compra, embarque, chegada e acerto com os 3 usuários do tenant de QA (leitura / operador / aprovador) — as guardas do servidor foram lidas, não exercitadas neste bloco.
