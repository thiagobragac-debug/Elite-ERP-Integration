# 05 · Frota, Mercado, Relatórios e Dashboard geral (análise de código, 18/12/2026)

Método: leitura direta do código atual (`C:\Saas\src`, `C:\Saas\supabase\migrations`, `supabase\functions`), sem consultar docs de revisões anteriores nem memória. Somente leitura; nada foi executado ao vivo. Onde a afirmação depende de dado/config que não vi (ex.: `max_rows` do PostgREST), está marcada **[verificar]**.

Severidade: P0 = perde dinheiro/dado ou número errado em decisão crítica; P1 = regra de negócio errada ou integração quebrada que o usuário percebe; P2 = inconsistência/lacuna relevante; P3 = polimento.

---

## 1. Visão do que existe

### 1.1 Frota (`routes/FrotaRoutes.tsx:27-76`, guard `frota`; sub-guards `frota_abastecimento`, `frota_manutencao`, `frota_fretes`, `frota_bomba`)

| Rota / aba | Arquivo | O que faz |
|---|---|---|
| `/frota/dashboard` | `pages/Fleet/FleetDashboard.tsx` | 4 KPIs (disponibilidade, custo lançado, MTBF, preço do litro) via RPC `calculate_fleet_kpis` e `get_fleet_fuel_kpis`; "máquinas que pedem atenção"; preventivas vencidas/a vencer (`vw_frota_plano_preventivo`); 6 últimas atividades; bloco "Indicadores do período" (`FleetPeriodIndicators`, RPC `frota_indicadores`). |
| `/frota/maquina` | `FleetManagement.tsx` (1625 l.) | Cadastro de máquinas/veículos (`MachineForm`), cards, filtros, QR, e abas: Quadro de OS (`MaintenanceBoard`), Operadores, Apontamento de uso (`UsageLog`), Plano preventivo (`PreventivePlan`), Documentos, Pneus, Checklist, Fretes (`Freights`), Fechamento de bomba (`PumpClosing`), Lubrificantes, Ocorrências/garantia, Operações planejadas, Telemetria (import CSV), Troca de medidor/liberar máquina. |
| `/frota/abastecimento` | `FuelManagement.tsx` (1464 l.) | Lançamento interno (baixa o tanque/estoque) e externo (posto), edição restrita, exclusão com estorno (`excluir_abastecimento`), KPIs, análise de consumo L/h, recibo de diesel e comboio (`DieselReceiptPanel`). |
| `/frota/manutencao` | `MaintenanceManagement.tsx` | OS: abrir/editar com peças (RPC `salvar_manutencao_frota`, baixa de estoque), concluir (RPC `concluir_manutencao_frota`: custo, mão de obra própria, horário de parada, conta a pagar), gerar conta a pagar, kanban, KPIs. |
| `/frota/campo` | `CampoFrota.tsx` | Tela de celular para tratorista: só **Abastecer** (tanque→máquina, fila offline) e **Apontar horas**. |

Servidor: regras fortes (triggers de status da OS `fn_manutencao_frota_normaliza`, baixa/estorno de peças, título no financeiro, trava de exclusão `fn_maquina_protege_exclusao`, plano preventivo que espelha a "revisão geral", custo congelado no apontamento, validação de 24 h/dia, combustível divergente, capacidade do tanque, idempotência da fila offline `registrar_abastecimento`).

### 1.2 Mercado (`routes/MercadoRoutes.tsx`, guard `mercado`)

`/mercado/indicadores` (CEPEA, série, exportação, alertas de preço + push, relação de troca, ponto de equilíbrio, preço da praça, "Minhas cotações", "Outros preços"), `/mercado/analise` (MMA7/30, Bollinger, volatilidade, relações bezerro/boi e boi/milho), `/mercado/sazonalidade`, `/mercado/ofertas` (ofertas de frigoríficos com valor à vista/líquido de frete e diferencial por comprador), `/mercado/b3` (calculadora de base e cobertura BGI + `HedgePosicoes`). Coleta: edge function `cepea-widget-scraper` com cron; alertas avaliados por trigger em `market_quotes`; push por `market-push-alerta`.

### 1.3 Relatórios (`pages/Reports`, `hooks/report-handlers/*`)

Catálogo único (`catalogo.ts`) com 30 relatórios em 6 categorias; período global com 5 predefinidos + personalizado (`periodo.ts`); download direto CSV; favoritos e "última geração" no `profiles.settings`; filtro por permissão e por módulo do plano (`catalogo.ts:316-336`). Fleet: 10 Custo da Frota, 11 Consumo de Diesel, 12 Plano Preventivo, 29 OS, 30 Abastecimentos.

### 1.4 Dashboard geral (`pages/Dashboard`, `hooks/useExecutiveData.ts`)

"Home": 13 KPIs escolhíveis (`kpiCatalog.ts`), painel "Hoje", ações rápidas, projeção de abate por lote, série semanal GMD/peso/@, feed de atividades, modo TV, filtros por permissão (financeiro/estoque/pecuária/frota) e por plano. Agrega rebanho, financeiro (DRE do mês via `financeiro_dre`), estoque, diesel, custeio (`get_dashboard_custeio`) e cotação CEPEA.

Não encontrei dados mock/fixos de negócio no dashboard, em Mercado ou nos relatórios de frota. O que existe de "fixo" são escalas de barras de progresso (FRO-12) e o fallback vazio do timeout dos relatórios (`utils/resilience.ts:8-30`, retorna lista vazia com `error`).

---

## 2. Achados

### FRO-01 · P1 · Relatório "Custo da Frota" diz "Últimos 12 meses" mas soma só o trecho entre a 1ª e a última leitura de medidor em abastecimento; máquina com <2 leituras mostra custo R$ 0
- **Evidência:** `hooks/report-handlers/logistica.ts:632-728` (subtítulo "Últimos 12 meses (ou desde o cadastro)", linhas ~697-706) lê `vw_frota_custo_maquina`. Na view (`migrations/20270310100000_pct36b_frota_troca_de_medidor.sql:219-383`) `combustivel`, `manutencao`, `insumos`, `deprec` só são somados `WHEN leituras >= 2` e só entre `t0` e `t1` (primeira e última leitura de abastecimento na janela de 365 dias). Com 0 ou 1 leitura tudo vale 0; OS fora do trecho ficam de fora.
- **Contraste:** o Painel da frota (`FleetDashboard.tsx:303-306`, RPC `calculate_fleet_kpis`, `20270310130000...:38-45`) soma **todo o histórico** de combustível + OS. O mesmo "custo da frota" aparece com dois valores diferentes, e nenhum é "12 meses".
- **Impacto:** o gestor compara relatório x painel e não bate; máquina nova ou sem horímetro nos abastecimentos parece "grátis"; decisão de vender/trocar máquina com base em número subestimado.
- **Correção (regra exata):** separar duas visões com nomes distintos: (a) **Custo realizado no período** = Σ abastecimentos + Σ OS (não canceladas, por `data_inicio`) + Σ saídas de estoque com `maquina_id` + depreciação por uso, tudo com filtro `data BETWEEN p_de AND p_ate` (parâmetro de período como em `frota_indicadores`), independente de leitura de medidor; (b) **Custo por hora/km** = (a) ÷ uso medido do trecho, só quando houver ≥2 leituras (mantém `motivo_sem_custo`). O painel e o relatório passam a usar a mesma função. Rotular o período no cabeçalho.
- **Aceite:** máquina com 1 abastecimento de R$ 500 e 0 leituras mostra R$ 500 de custo e "custo/h: sem 2 leituras"; soma do relatório de 12 meses = soma do painel filtrado nos mesmos 12 meses (diferença 0,00).

### FRO-02 · P1 · Apontamento feito no celular (Campo) nunca vai para pasto ou lote: o custo da máquina não chega ao custo do lote
- **Evidência:** `CampoFrota.tsx:215-228` grava `pasto_id: null, lote_id: null`. A view de rateio (`20261211180000_frota_apontamento_de_uso.sql:~120-148`) classifica isso como `SEM_DESTINO`; o custeio do lote só pega apontamentos com `lote_id` (`20261214160000_rateio_maquinario_por_cabeca_dia.sql:63-95`, `WHERE ap.lote_id IS NOT NULL`).
- **Impacto:** o tratorista (quem realmente sabe onde trabalhou) não consegue indicar; o escritório teria de reeditar um a um. O "custo por @ produzida" subestima maquinário (trato, silagem, distribuição de ração) e as margens ficam otimistas.
- **Correção:** no modo "Apontar" do Campo, adicionar seletor de destino (Pasto / Lote / Sem destino com motivo: manutenção, estrada, infraestrutura) com último destino lembrado (`lembrar`). Regra no servidor: atividades "trato do gado", "silagem" e "distribuição" exigem `lote_id` ou `pasto_id`; sem destino só para atividades marcadas como "geral". Relatório "Horas sem destino" no mês.
- **Aceite:** apontamento de trato lançado no Campo com lote X aparece em `vw_frota_rateio` como `LOTE` e aumenta o custo de maquinário do lote X; tentar salvar "trato" sem destino é recusado.

### FRO-03 · P1 · Apontamento sem custo: custo/h nulo gera custo NULL e o rateio ao lote ignora em silêncio
- **Evidência:** trigger `fn_frota_apontamento_valida` (`20261211180000...:119-124`) congela `custo_unitario := custo_por_unidade` da view; a view devolve NULL quando `motivo` ≠ NULL (POUCAS_LEITURAS, TRECHO_CURTO, USO_BAIXO; `20270310100000...:373-378`). `custo_total` é coluna gerada = `uso × custo_unitario` (linha 33) = NULL. O rateio filtra `ap.custo_total IS NOT NULL` (`20261214160000...:67,78,95`). Só aparece `sem_custo` na visão de rateio.
- **Impacto:** nos primeiros meses de uma máquina (ou com troca de medidor) todas as horas ficam sem custo; o lote não recebe nada e ninguém é avisado na tela do lote.
- **Correção:** (1) quando a view não tiver custo, usar fallback em cascata: custo/h manual cadastrado na máquina (novo campo `custo_hora_referencia`) → padrão por classe (tabela de referência); (2) não deixar NULL: gravar `custo_unitario` = fallback e `custo_origem` ∈ {MEDIDO, REFERENCIA, MANUAL}; (3) recalcular os apontamentos `REFERENCIA` quando o custo medido existir (job mensal), com log; (4) selo "custo estimado" no custeio do lote.
- **Aceite:** máquina nova com 0 abastecimentos aceita apontamento e o lote recebe o custo de referência marcado como estimado; ao surgir custo medido, o recálculo substitui sem duplicar.

### FRO-04 · P1 · Baixa/venda de máquina não existe como processo (só o rádio "Inativa")
- **Evidência:** `components/Forms/MachineForm.tsx:112,1078-1103` (status = ativo/manutenção/quebrada/reforma/inativa); `utils/manutencaoFrota.ts:310-333` (`camposEdicaoMaquina`) não leva data, motivo nem valor da baixa; não há RPC de baixa (`grep data_baixa|motivo_baixa|valor_venda` em máquinas: nenhum).
- **Impacto:** venda de trator não gera conta a receber nem lucro/prejuízo contábil (valor residual x venda); sucata, perda total e devolução de aluguel não se distinguem; `valor_compra` editável a qualquer momento reescreve a depreciação retroativa (`vw_frota_custo_maquina` usa `fn_frota_depreciacao_unidade`).
- **Correção:** RPC `frota_baixar_maquina(p_id, p_data, p_motivo ∈ {VENDA, SUCATA, PERDA_TOTAL, DEVOLUCAO, DOACAO}, p_valor, p_comprador_id, p_gerar_receber)`: bloqueia se houver OS aberta; grava `data_baixa`, `motivo_baixa`, `valor_baixa`; calcula valor contábil = compra − depreciação acumulada; resultado = venda − valor contábil; se `VENDA`, cria conta a receber na categoria "Venda de imobilizado". `valor_compra` e `data_aquisicao` passam a ser travados após o primeiro apontamento/abastecimento (alteração só por perfil com justificativa auditada).
- **Aceite:** baixar trator por venda de R$ 120.000 gera um título a receber de R$ 120.000 e o relatório de custo mostra a máquina como "baixada em dd/mm" com resultado da venda.

### FRO-05 · P1 · Aviso de exclusão de máquina contradiz a regra do servidor, e a trava não cobre todas as tabelas filhas
- **Evidência:** texto em `FleetManagement.tsx:550` ("deixam de aparecer… Não dá para desfazer"); o gatilho `fn_maquina_protege_exclusao` (`20261214170000_frota_fecha_lacunas_da_revisao.sql:34-52`) bloqueia se houver abastecimento, OS, apontamento ou etapa de reforma. Mas só checa essas 4 tabelas. Outras filhas têm `ON DELETE CASCADE`: plano preventivo (`20261211160000...:25`), documentos (`20261216100000...:21`), pneus (`20261216110000...:24`), checklists (`20261216130000...:24`, `20270310110000...:16`), ocorrências/garantia (`20270316100000...:9`), lubrificantes (`20270316130000...:7`), operações planejadas (`20270316160000...:8`), trocas de medidor (`20270310100000...:27`). Já `movimentacoes_estoque.maquina_id` (`20270101100000...:8`) e `pasto_manejos.maquina_id` (`20270302100000...:39`) não têm ação: a exclusão vira erro cru de FK.
- **Impacto:** máquina "limpa" (só cadastrada) pode ser excluída apagando em silêncio documentos (CRLV, seguro), pneus e checklists já lançados; para máquinas com histórico a mensagem de confirmação é enganosa, e o erro de FK é ilegível.
- **Correção:** o gatilho deve contar também documentos, pneus, checklists, ocorrências, lubrificantes, trocas de medidor, saídas de estoque e manejos de pasto; texto do modal: "Máquinas com histórico não podem ser excluídas; dê baixa (Inativa)". Preferir soft-delete (`deleted_at`) em `maquinas`.
- **Aceite:** excluir máquina com um checklist lançado é recusado com a mensagem do servidor; máquina sem nenhum registro exclui normalmente.

### FRO-06 · P1 · Dashboard geral: "Saldo em Caixa" ignora a fazenda selecionada e soma contas encerradas
- **Evidência:** `useExecutiveData.ts:322` usa `applyTenantFilter(... 'contas_bancarias' .select('saldo_atual'))`: filtro só por empresa, sem `ativa` (coluna criada em `20270403160000_pct35b_contratos_valor_fixado_exclusao_clientes.sql:123`). A tabela tem `fazenda_id` (`001_elite_erp_full_schema.sql:204`). Os demais cards (resultado do mês, títulos) filtram por fazenda.
- **Impacto:** com a Fazenda A selecionada, o caixa mostra a soma das contas de todas as fazendas, enquanto "Resultado do mês" mostra só a A; contas encerradas com saldo residual inflam o caixa. Controle gerencial por fazenda fica incoerente.
- **Correção:** `applyFarmFilter(...).eq('ativa', true)` (contas sem `fazenda_id` = "conta da empresa" entram só na visão global, com rótulo). Mesmo filtro em `movimentos_bancarios` (linha ~323-329) para o sparkline.
- **Aceite:** soma das contas ativas da fazenda A = valor do card com A selecionada; conta encerrada nunca entra.

### FRO-07 · P2 · Dashboard e relatórios fixam rendimento de carcaça em 52% ignorando o parâmetro da fazenda
- **Evidência:** `useExecutiveData.ts:290` (`const rend = RENDIMENTO_CARCACA_PADRAO`), `:529` (custeio) e `:561` (valor do rebanho); o parâmetro existe (`hooks/useParametrosPecuaria.ts:497`, `rendimentoCarcacaPct`) e já é carregado na linha 267 (`fetchParametrosPecuaria`), só que usado apenas para `pesoBoiGordo`.
- **Impacto:** quem configurou 54% (Nelore em confinamento) ou 50% (recria a pasto) vê "Valor do rebanho" e "@ do gráfico" em desacordo com as telas de Bovinocultura.
- **Correção:** usar `parametros.rendimentoCarcacaPct` nas três contas e passar o mesmo valor ao RPC de custeio.
- **Aceite:** alterar o rendimento para 54% muda o valor do rebanho proporcionalmente (54/52) sem recarregar código.

### FRO-08 · P2 · "Valor do rebanho" e "margem por @" usam sempre a CEPEA/SP, não o preço da praça configurado em Mercado
- **Evidência:** `useExecutiveData.ts:488-499` (`boi_gordo_cepea`, `principal = true`) alimenta `cotacaoValor`; o módulo Mercado permite ajustar a base/praça do cliente (`PrecoPracaPanel.tsx:102-118`, RPC `mercado_salvar_praca`, `mercado_base_sugerida`).
- **Impacto:** a fazenda em MS/GO/MT vende com base negativa de R$ 10-20/@ sobre SP; o valor do rebanho e a margem por @ no dashboard ficam superestimados.
- **Correção:** o dashboard usa "preço da praça" (indicador + base do cliente, e quando houver, a melhor oferta vigente de `market_ofertas`) com rótulo "Praça: X (CEPEA SP − base)". Fallback: CEPEA SP com aviso "sem base cadastrada".
- **Aceite:** com base −15 R$/@, o card mostra cotação da praça = CEPEA − 15 e a margem recalculada.

### FRO-09 · P2 · "Margem por @ produzida" compara preço da @ inteira com custo apenas da @ ganha
- **Evidência:** `kpiCatalog.ts:405-440` ("@ cotação X · margem Y/@ produzida" = `cot − produzida`); `produzida` é o custo sem a compra do animal ÷ @ ganhas (`useExecutiveData.ts:61-65`).
- **Impacto:** o resultado de uma engorda depende do diferencial compra x venda; mostrar R$ 250 de "margem" porque o custo operacional é R$ 50/@ induz a ler lucro que não existe (o boi magro custou o grosso do valor).
- **Correção:** trocar a linha por "Ponto de equilíbrio de venda: R$ X/@ (custo total ÷ @ de carcaça projetada)" usando o RPC de equilíbrio já existente (`mercado_lotes_equilibrio`), ou renomear para "Preço da @ − custo operacional por @ ganha (não é lucro)".
- **Aceite:** lote comprado a R$ 280/@ e custo operacional de R$ 60/@ mostra equilíbrio perto de R$ 340/@, nunca margem de R$ 240.

### FRO-10 · P2 · Preço médio do litro e KPI "Diesel" inflados por Arla/lubrificante e misturando combustíveis
- **Evidência:** `registrar_abastecimento` (`20270317120000_pct36d_abastecimento_baixa_na_fazenda_do_tanque.sql:155-181`) soma no `valor_total` o custo de **todos** os itens (inclusive Arla e óleo), mas `litros` = só combustível quando há combustível (o Arla fica em `litros_arla`). `get_fleet_fuel_kpis` (`20270402200000_pct40_linha_de_base_funcoes_p1.sql:1690-1700`) calcula `SUM(valor_total)/SUM(litros)` sobre todo o histórico; `kpiCatalog.ts:376-402` e `precoMedioDiesel` (`lib/marketIndicators.ts:306-322`) repetem a conta. O card da Home chama "Diesel" mas soma gasolina/etanol (`useExecutiveData.ts:424-444` sem filtro de tipo).
- **Impacto:** o R$/L aparece maior que o preço real do diesel quando se abastece Arla junto; o "diesel_cliente" que alimenta a Relação de Troca e o Ponto de Equilíbrio do Mercado herda o erro.
- **Correção:** guardar `valor_combustivel` (só itens de combustível) em `abastecimentos` (ou calcular nas RPCs excluindo Arla/lubrificante via `tipo_combustivel`/`litros_arla`); `preco_medio` por classe de combustível e por período; renomear o card para "Combustível (30 dias)" com quebra diesel/gasolina.
- **Aceite:** lançamento de 100 L diesel a R$ 6,00 + 10 L Arla a R$ 5,00 mostra R$ 6,00/L, não R$ 6,50.

### FRO-11 · P2 · Duas "Disponibilidade" e dois "MTBF" no mesmo painel, com definições diferentes
- **Evidência:** cartões do topo: disponibilidade = (máquinas úteis − paradas) ÷ úteis, foto do momento; MTBF = horas acumuladas da vida ÷ corretivas da vida (`20270310130000...:57-71`). Bloco "Indicadores do período" logo abaixo (`FleetDashboard.tsx:426`, `FleetPeriodIndicators.tsx:60-135`, SQL `20270316120000...`): disponibilidade em horas e MTBF do período. Os dois contam só OS **corretiva** como parada.
- **Impacto:** o gestor vê, por exemplo, 90% e 97% na mesma tela com o mesmo nome; parada preventiva/de reforma não derruba a disponibilidade em horas (na prática da fazenda máquina na oficina não trabalha, qualquer que seja o tipo).
- **Correção:** manter um único conjunto (o do período, com seletor) e remover os cartões do topo ou rotulá-los "Situação agora". Disponibilidade física = 1 − (horas paradas corretiva + preventiva + reforma) ÷ (horas calendário). MTBF e MTTR só de corretivas (correto).
- **Aceite:** um só valor de "Disponibilidade" por período; preventiva de 8 h reduz a disponibilidade em horas.

### FRO-12 · P3 · Painel da frota: sparklines e barras sem sentido
- **Evidência:** `FleetDashboard.tsx:113,121` (`limit(5)` alimenta `buildSparkline(fuelings…)` nas linhas 344, 375, e `maintenance` na 357); barras de progresso com divisores fixos: R$ 500.000 (linha 340), 1000 h (352), R$ 10/L (368); `trend: 'up'` sempre que há custo (342); o sparkline do "Preço médio do litro" plota litros (375) e o do MTBF plota custo de OS (357).
- **Impacto:** gráficos de 5 pontos parecem histórico; a barra de custo "enche" em R$ 500 mil para qualquer porte de fazenda; setas verdes/vermelhas sem comparação real.
- **Correção:** sparklines das RPCs de período (12 semanas) com a série correta de cada KPI; remover barras com escala fixa ou usar meta cadastrada; seta só com comparação com o período anterior.
- **Aceite:** o sparkline do R$/L mostra preço semanal; sem meta cadastrada a barra não aparece.

### FRO-13 · P2 · Painel da frota pode perder OS aberta (consulta sem ordem nem paginação)
- **Evidência:** `FleetDashboard.tsx:127-132` busca **todas** as OS sem `order` nem faixa; o PostgREST devolve no máximo 1000 linhas **[verificar `max_rows`]**; a lista `maintStats` decide "máquina parada" (`:200-204`) e as `.limit(500)` de máquinas (linha 105) também truncam.
- **Impacto:** com >1000 OS no histórico, uma OS aberta pode ficar de fora e a máquina parada não aparece em "pedem atenção" nem na disponibilidade da lista.
- **Correção:** filtrar no servidor por `status IN (open, in_progress, waiting_parts)` (só abertas) e deixar custo/MTBF para a RPC; usar `fetchAllRows` onde precisar de tudo.
- **Aceite:** tenant com 1.500 OS fechadas e 1 aberta mostra a aberta.

### FRO-14 · P2 · Plano padrão de preventiva "zera" o atraso de máquinas antigas
- **Evidência:** `usePreventivePlan.ts:165-193`: ao "Aplicar plano padrão", cada item entra com `ultimo_medidor = medidor atual` e `ultima_data = hoje` (linhas ~185-186). `PLANO_PADRAO` (`utils/manutencaoFrota.ts:283-303`) é único para "horas" (6 itens) e para "km", sem diferenciar trator, colheitadeira, caminhão, pá-carregadeira ou implemento.
- **Impacto:** trator com 4.800 h e óleo nunca trocado aparece "em dia"; o alerta de vencidas na barra lateral (`hooks/useFrotaAlerts.ts`) não dispara quando mais importa.
- **Correção:** ao aplicar o plano, pedir para cada item "última realização (leitura/data)" com opção "Não sei: considerar vencido" (default para máquinas com horímetro > intervalo); modelos por classe (`maquinas.classe`: trator, colhedora, caminhão, implemento…) com intervalos do manual (ex.: trator 250 h óleo; hidráulico 1.000 h; colheitadeira com correias/facas por safra).
- **Aceite:** máquina com 4.800 h aplicando o plano com "não sei" gera 6 itens VENCIDOS e o contador da barra lateral sobe.

### FRO-15 · P2 · Operador é texto livre: CNH vencida não bloqueia e o custo do operador pode ser zerado por erro de digitação
- **Evidência:** Campo e apontamento gravam `operador` como string (`CampoFrota.tsx:222-224`, `responsavel`); o custo do operador é achado por nome (`fn_frota_apontamento_custo_operador`, `20270310170000...:13-22`: `lower(btrim(o.nome)) = lower(btrim(NEW.operador))`, senão `0`). O cadastro de Operadores calcula CNH vencida (`useOperators.ts:6-40`) mas nada o consulta ao lançar abastecimento ou apontar.
- **Impacto:** "Zé" ≠ "José da Silva": custo/h do operador some do custeio; máquina pesada operada por quem está com CNH vencida (risco trabalhista e de seguro) sem alerta.
- **Correção:** `operador_id` (FK) em `frota_apontamentos` e `abastecimentos`, seletor com busca nos formulários e no Campo (nome do usuário logado pré-selecionado quando vinculado); alerta (não bloqueio) "CNH vencida" no lançamento; bloqueio configurável por empresa. Restringir leitura de `custo_hora` a quem tem `financeiro:read` (hoje qualquer usuário com Frota lê o custo/hora de cada funcionário: `useOperators.ts:64-71`) **[verificar RLS de `frota_operadores`]**.
- **Aceite:** apontamento do operador cadastrado sempre traz `custo_operador` > 0; escolher operador com CNH vencida mostra aviso.

### FRO-16 · P2 · Campo (tratorista) sem checklist, sem ocorrência/quebra e sem leitura obrigatória
- **Evidência:** `CampoFrota.tsx:278-290` só tem "Abastecer" e "Apontar"; leitura do medidor é opcional (`:136`, `leitura === '' ? null`). O checklist diário e as ocorrências existem só nas telas do escritório (`Checklist.tsx`, `MachineOccurrences.tsx`).
- **Impacto:** o dado de campo nasce no escritório; sem leitura de horímetro o custo/h, a depreciação por uso e o plano preventivo não evoluem (tudo se alimenta de `valor_medidor`).
- **Correção:** adicionar "Checklist de saída" e "Avisar defeito/quebra" (abre OS corretiva em rascunho com foto e leitura) ao menu; leitura do medidor obrigatória no abastecimento interno (com aviso se menor que a anterior, como a validação já faz no servidor); tornar `window.confirm` (`:173`) um diálogo do app.
- **Aceite:** tratorista abre OS corretiva pelo celular e o gestor vê a máquina "aguardando análise" no painel.

### FRO-17 · P2 · Relatórios de Frota: lacunas e estatísticas com rótulo de período sem filtro
- **Evidência:** catálogo de frota tem 5 relatórios (`catalogo.ts`, ids 10, 11, 12, 29, 30). Fora do catálogo: fretes (`vw_frota_fretes`, só tela), apontamento/rateio por lote e pasto (`vw_frota_rateio`), documentos a vencer, checklists, pneus, operadores/CNH, fechamento de bomba, lubrificantes, planejado x realizado. Relatórios 29/30 não estão em `RELATORIOS_COM_PERIODO` (`catalogo.ts:282-294`); o handler de abastecimentos (`logistica.ts:29-143`) chama as estatísticas de "Total período" mas `calculate_fleet_consumption` devolve o total de todo o histórico. Além disso, o `catch` devolve lista vazia sem erro (`:136-139`).
- **Impacto:** o relatório de diesel do mês traz total acumulado; erro de servidor aparece como "Este relatório não possui dados" (`Reports.tsx:~167-170`), o usuário acha que não há lançamentos.
- **Correção:** (1) incluir 10, 11, 29, 30 em `RELATORIOS_COM_PERIODO` e aplicar `dateStart/dateEnd` nos handlers; (2) propagar `error` do handler ao visualizador e ao download direto (hoje `handleDirectDownload` ignora `result.error` do timeout); (3) novos relatórios: "Custo de maquinário por lote/pasto (rateio)", "Fretes (receita/despesa/margem)", "Vencimentos da frota (CRLV, seguro, CNH)", "Disponibilidade e paradas por máquina", "Consumo por operador". 
- **Aceite:** diesel de "Mês atual" soma só o mês; falha de rede mostra "Não foi possível gerar" e não "sem dados".

### FRO-18 · P2 · Exportação direta pede 10.000 linhas; o servidor entrega no máximo uma página **[verificar `max_rows`]**
- **Evidência:** `Reports.tsx:~138-146` chama `fetchReportDataById(..., 1, 10000, ...)`; handlers como `consumoFrotas` usam `.range(from, to)` direto, sem laço de paginação (`logistica.ts:52-57`), enquanto o Mercado já tem laço de 1000 em 1000 (`lib/marketQueries.ts:48-90`). Não há `max_rows` em `supabase/config.toml`; o padrão da plataforma é 1000.
- **Impacto:** CSV para o contador sai truncado em 1000 linhas sem aviso (e o total mostrado vem de `count: exact`, então a diferença passa despercebida).
- **Correção:** helper `fetchAllRows` (já existe em `utils/supabasePaging`) em todos os handlers usados em exportação; comparar `linhas exportadas` x `totalCount` e avisar.
- **Aceite:** exportar 3.500 abastecimentos gera 3.500 linhas.

### FRO-19 · P2 · Ofertas de frigorífico: valor "líquido" ignora Funrural, rendimento/bonificação e não liga à venda
- **Evidência:** `lib/ofertasMercado.ts:26-34` (líquido = à vista − frete); o flag `livre_de_retencao` só é exibido (`MarketOfertas.tsx:669`), nunca descontado. Não há ação "aceitar oferta" que crie pedido/romaneio/lote de venda; a tabela é só por empresa (`MarketOfertas.tsx:134-146`, `limit(200)`), sem fazenda/lote; o frete (R$/km e @ da carga) fica no `localStorage` do aparelho (`:113-120`).
- **Impacto:** o produtor compara ofertas "com retenção" e "livre" como se fossem iguais; a melhor oferta pode estar errada em 1,5%/@ (R$ 4-5 por @). Nada conecta a oferta aceita ao contrato/romaneio de Vendas.
- **Correção:** líquido = à vista × (1 − Funrural%/Senar% quando houver retenção) − frete(CIF/FOB) ± bonificação por padrão; campo "tipo de preço" (gancho/carcaça, peso vivo com rendimento); botão "Fechar negócio" que pré-preenche contrato de venda/romaneio e marca a oferta como `ACEITA`; guardar frete padrão na empresa, não no aparelho.
- **Aceite:** oferta R$ 300 com retenção de 1,5% e outra R$ 296 livre aparecem com o mesmo valor líquido correto; "Fechar negócio" abre o contrato com comprador, preço, prazo e praça preenchidos.

### FRO-20 · P2 · Push de alerta vai para todos os aparelhos da empresa, inclusive usuário removido ou sem permissão, e inclui margem do lote
- **Evidência:** `supabase/functions/market-push-alerta/index.ts:68-71` (`push_subscriptions` filtrado só por `tenant_id`); o texto traz "Margem do lote … por @" (`:79-80`). `push_subscriptions.user_id` não tem FK nem é limpo quando o usuário é removido (`20261212140000_market_push_alertas.sql:12-24`; `admin-remove-user` não toca na tabela).
- **Impacto:** ex-funcionário continua recebendo a margem dos lotes da empresa no celular dele; usuários sem acesso a Financeiro/Mercado veem valores sensíveis.
- **Correção:** enviar só para `user_id` com `mercado:read` (e `financeiro:read` para `MARGEM_LOTE`) e perfil ativo; apagar assinaturas ao remover/bloquear o usuário (FK `ON DELETE CASCADE` para `auth.users` ou limpeza na função de remoção); opção de "só o criador" por alerta.
- **Aceite:** usuário bloqueado não recebe push; alerta de margem só chega a quem lê Financeiro.

### FRO-21 · P2 · B3 e outros indicadores do pacote "CEPEA/B3" são digitados à mão; licença da fonte
- **Evidência:** o futuro BGI é "Informado por você" (`MarketB3Calculator.tsx:165-167`, `futuroTxt`); só 4 indicadores CEPEA são coletados (`market_alerts_indicador_valido`, `20261211100000...:47-49`); a coleta é por scraping de widget (`functions/cepea-widget-scraper`).
- **Impacto:** a calculadora de base e a cobertura não refletem o futuro do dia; **risco comercial/jurídico**: revender indicadores CEPEA/ESALQ em SaaS pago exige licença da fonte; o rodapé "Fonte: CEPEA/ESALQ-USP" (`FonteRodape.tsx`) atribui mas não licencia.
- **Correção:** confirmar com o jurídico a licença de redistribuição de dados CEPEA e de eventual feed B3 (ou fornecedor licenciado: Scot, Datagro, B3 market data); até lá manter o modo "preços lançados pela equipe" como opção e informar na página de planos o que é indicador próprio x de terceiros.
- **Aceite:** documento de licença anexado ao projeto antes de divulgar "cotações CEPEA/B3" como funcionalidade de venda.

### FRO-22 · P3 · Análise avançada: erro silencioso, divisão por zero e relações com junção exata por data
- **Evidência:** `MarketAdvancedAnalytics.tsx:~186-188` (`catch` só `console.error`, mantém dados antigos); progresso do cartão "Cotação atual" `((atual−mín)/(máx−mín))×100` (`:~268-271`) divide por zero quando há um só ponto ou série constante; relações bezerro/boi e boi/milho exigem a **mesma data** nas duas séries (`:120-148`), o que reduz muito os pontos quando as séries têm periodicidades diferentes.
- **Correção:** estado de erro visível; proteger a divisão; usar a última cotação anterior (`forward fill`) para casar datas.
- **Aceite:** com série de um ponto não aparece NaN; erro de rede mostra mensagem.

### FRO-23 · P3 · Indicadores internos do Mercado casam produto por nome
- **Evidência:** `lib/marketIndicators.ts:377-404` (`custoMedioEstoque` com `/milho/i` e `/ra[cç][aã]o/i` em `OutrosPrecosPanel.tsx:84-86`): "Semente de milho", "Silagem de milho" e "Ração de bezerro" entram na mesma média; janela do diesel usa UTC no painel e Brasília em outro (`OutrosPrecosPanel.tsx:48` x `RelacaoTrocaPanel.tsx:~48`).
- **Correção:** campo `categoria_mercado` no produto (milho grão, farelo de soja, ração) em vez de regex; usar sempre `hojeMaisDiasBrasilia`.

### FRO-24 · P3 · Mensagens e acessos
- `Reports.tsx:~167-170` não mostra o erro do timeout no download direto (ver FRO-17).
- `FleetDashboard.tsx:125,135` envia `p_fazenda_id = null` em visão global; a proteção está no servidor (`auth_helpers.fazenda_efetiva`), correto, mas o cliente não mostra ao usuário limitado por fazenda que o total é só das suas fazendas (diferente da Home, que trata em `useHomeScope`).
- Edição do cadastro da máquina permite voltar o status para "Operacional" manualmente com OS aberta (`MachineForm.tsx:1078-1103`; o servidor só recalcula nos eventos da OS). Correção: travar status quando houver OS aberta ou checklist bloqueante; oferecer "Liberar máquina" (já existe: `MachineMeterAndRelease.tsx:82`).

---

## 3. Integrações (resultado da conferência)

| Fluxo | Situação | Observação |
|---|---|---|
| Abastecimento interno → estoque (baixa do tanque, custo médio) | OK | `registrar_abastecimento` grava saída em `movimentacoes_estoque` na fazenda do tanque; exclusão exige estorno. |
| Abastecimento externo → conta a pagar do posto | OK | migration `20261211150000_frota_conta_a_pagar_da_os_e_do_posto.sql`. |
| OS → peças (baixa/estorno de estoque) → custo da OS → conta a pagar | OK | triggers `tg_os_item_*`, `tg_manutencao_frota_sincroniza_titulo`. |
| OS concluída → situação da máquina, leitura de medidor, reinício do plano | OK | `fn_maquina_recalcula_situacao`, `concluir_manutencao_frota`. |
| Frota → custo do lote | **Parcial** | só apontamento com `lote_id` e custo não nulo (FRO-02, FRO-03); abastecimento/OS não entram diretamente (só via custo/h). |
| Frota → depreciação/baixa → financeiro | **Falta** | FRO-04. |
| Frota → Mercado (diesel do cliente na relação de troca/equilíbrio) | Parcial | usa preço inflado (FRO-10). |
| Mercado (praça/base/ofertas) → Dashboard/Vendas | **Falta** | FRO-08, FRO-19. |
| Dashboard x módulos de origem | Parcial | caixa por empresa (FRO-06), rendimento fixo (FRO-07), diesel (FRO-10). Rebanho, GMD, estoque, títulos e resultado do mês usam as mesmas RPCs/fórmulas das telas de origem (`financeiro_dre`, `calculate_herd_gmd`). |
| Relatórios x telas de origem | **Divergente na Frota** | FRO-01, FRO-17. Financeiro/Vendas usam RPCs de servidor compartilhadas (OK). |

Fórmulas verificadas e corretas: GMD ponderado por dias-animal com descarte de |GMD|>5 (`homeCalc.ts:72-98`); arroba de carcaça = peso × rendimento ÷ 15 (`useExecutiveData.ts:290`, `homeCalc.ts:129`); mortalidade 12 m sobre rebanho médio (`homeCalc.ts:228-236`) incluindo animais embarcados no denominador final; valor do estoque ignora saldo negativo (`useExecutiveData.ts:~408-414`); títulos por saldo em aberto (total − baixado) (`:363`).
Pequena inconsistência: o rebanho do "valor a mercado" exclui EM_EMBARQUE/EM_TRANSITO (`:~569`) enquanto a mortalidade os inclui (`:~478`).

---

## 4. Usabilidade (dia a dia da fazenda)

1. **Frota é "desktop first"**: a rotina do tratorista é só Abastecer/Apontar no Campo; faltam checklist, aviso de defeito, foto e leitura obrigatória (FRO-16). Sem leitura de medidor, os números de custo/h, depreciação e plano preventivo ficam sem alimentação.
2. **Dois "Disponibilidade/MTBF" na mesma tela** (FRO-11) e gráficos de 5 pontos (FRO-12).
3. **Máquina sem baixa guiada** e confirmação enganosa (FRO-04/05).
4. **Relatórios**: erro vira "sem dados"; período não aplicado em Frota; sem relatório de rateio por lote, fretes e vencimentos (FRO-17).
5. **Mercado**: bom conjunto, mas a ação final (vender) está desconectada: sem "fechar negócio" (FRO-19); frete no `localStorage` some ao trocar de aparelho.
6. **Dashboard**: ótimo escopo por permissão/plano e modo TV; falta mostrar a fazenda e o rótulo de escopo nos valores financeiros globais (FRO-06) e a Frota só aparece com 1 card de diesel (sem "OS abertas", "preventivas vencidas", "documentos vencendo" no painel "Hoje", embora `useFrotaAlerts` já exista para a barra lateral).

---

## 5. Ideias de produto (para vender como SaaS)

1. **Custo real do maquinário por lote e por pasto** como relatório-vitrine: horas × custo/h medido + combustível + peças, com selo "medido/estimado" (FRO-02/03).
2. **Cartão do operador** (celular/QR da máquina, já existe `MachineQrLabel`): escaneia, checklist, abastece, aponta, avisa quebra; funciona offline com a fila já existente.
3. **Manutenção preventiva por manual**: biblioteca de planos por classe/marca com intervalos oficiais; alerta por WhatsApp/push ao gestor e ao mecânico quando faltar 10% (já há a regra `PROXIMA`).
4. **Indicadores de oficina**: custo de corretiva x preventiva, % de horas paradas, ranking de máquinas "sangradouro" com sugestão de troca (custo acumulado de reparo ÷ valor de reposição > 60%).
5. **Decisão de venda do lote**: junta ofertas (líquido de frete e Funrural), ponto de equilíbrio do lote, base da praça e hedge numa tela "Quando e para quem vender", com botão "Fechar negócio" (FRO-19).
6. **Resumo diário/semanal por e-mail/WhatsApp** com os mesmos KPIs do Dashboard (caixa, títulos vencidos, preventivas vencidas, @ cotação, lotes perto do abate).
7. **Comparativo entre fazendas (benchmark interno)** no Dashboard global: custo/@, GMD, custo/h de máquina por fazenda.
8. **Plano comercial**: ofertar "Mercado Pro" (feed licenciado B3/CEPEA) como add-on pago (já existe `saas-addon-subscribe`) depois de resolver a licença (FRO-21).
9. **Relatório "Pacote do contador"** mensal: ZIP com Funrural, extratos, razão por categoria, depreciação de máquinas e baixas (depende de FRO-04).

---

## 6. Ordem sugerida de correção (para o Sonnet)

1. FRO-06, FRO-07, FRO-10 (números errados no dashboard): pequenos, só front/SQL de RPC.
2. FRO-01 e FRO-11 (unificar custo e indicadores da frota).
3. FRO-02, FRO-03, FRO-15 (cadeia apontamento → custo do lote).
4. FRO-05, FRO-04 (exclusão e baixa de máquina).
5. FRO-17, FRO-18 (relatórios: período, erro, paginação) e novos relatórios.
6. FRO-19, FRO-08, FRO-09, FRO-20 (Mercado→venda, praça, push).
7. FRO-14, FRO-16, FRO-12, FRO-13 e P3.
8. FRO-21 (jurídico) em paralelo, antes do lançamento comercial.
