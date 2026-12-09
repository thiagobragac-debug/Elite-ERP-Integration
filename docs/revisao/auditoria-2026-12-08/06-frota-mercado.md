# Auditoria 2026-12-08 — Bloco 06: Frota & Máquinas + Mercado

Escopo: `src/pages/Fleet/**`, `src/utils/manutencaoFrota.ts`, `src/hooks/useFrotaAlerts.ts`, `src/routes/FrotaRoutes.tsx`, `src/pages/Market/**`, `src/lib/market*.ts`, `src/lib/pontoEquilibrio.ts`, `src/lib/tauze_historical_engine.ts`, `src/lib/pushNotifications.ts`, `src/hooks/useMarketData.ts`, `supabase/functions/cepea-widget-scraper`, `supabase/functions/market-push-alerta`, `src/routes/MercadoRoutes.tsx` e as migrations que cada gravação alcança.

Método: leitura do código na `main` (HEAD `3edf8b4`) e das migrations; conferência de esquema e de dados no banco ligado **somente com SELECT** (`npx supabase db query --linked`). Nada foi editado, gravado ou executado na interface. Onde está escrito "conferido no banco" houve consulta ao vivo; onde está "suspeita" falta teste de tela.

Itens já corrigidos nas rodadas de 06–08/12 (status único da OS, peças com baixa de estoque, conta a pagar da OS/posto, plano preventivo, operadores, permissão nos botões, alertas no servidor, chaves fora do código, aviso de falha de coleta) foram conferidos no código e **não** aparecem como achado.

---

## Resumo

- **Frota — prontidão 6/10.** O esqueleto está completo e é honesto na maior parte: cadastro, abastecimento com baixa do tanque, OS com peças e título, plano preventivo, checklist, documentos, pneus, bomba, fretes, apontamento e rateio por cabeça-dia existem e gravam. O que derruba a nota é a **qualidade do número**: o custo por hora/km (base de todo o rateio, do custo/@ e da margem de frete) é calculado com numerador e denominador de períodos diferentes e sai inflado (FRO-01); a depreciação usa 5 anos fixos sem campo na tela (FRO-03); a média de consumo é calculada de três formas, duas erradas (FRO-02).
- Na integração, o frete não conversa com compra, romaneio nem GTA e pode contar duas vezes (FRO-05); frete de venda com caminhão próprio cai no custo de quem ficou no lote (FRO-04); o que é pago à vista não chega ao Financeiro (FRO-06).
- No campo, a fila offline joga fora o registro quando o erro não é de rede (FRO-09) e o abastecimento — a operação mais frequente — não tem fila nem tela de poucos toques (FRO-21).
- **Mercado — prontidão 4/10.** As telas não inventam cotação (o futuro da B3 é digitado, a série tem aviso de lacuna e de falha de coleta), mas o módulo depende de **raspagem do widget do CEPEA sem licença** para revenda (MER-01), só tem o indicador de São Paulo usado como se fosse o preço do cliente (MER-02), tem um buraco de 70 dias na série (conferido no banco, MER-06) e a coleta grava "sucesso" sem ter trazido a cotação do dia (conferido no banco, MER-05).
- O ponto de equilíbrio compara o custo do rebanho inteiro (vacas e bezerros incluídos) com a arroba do boi gordo, sem lote, sem base e sem despesa de venda (MER-03); a calculadora da B3 transforma hedge em contrato de venda (MER-04).
- O "motor histórico" (`tauze_historical_engine.ts`) lê colunas que não existem (rebanho e caixa ficam sempre zerados) e desenha lotação e estoque como linha plana com datas passadas (MER-07).
- Total: **40 achados** — P0: 2 · P1: 15 · P2: 20 · P3: 3.

---

## Inventário de telas, modais e botões

### Frota

| Tela | Modal / ação | O que faz | Situação | Achado |
|---|---|---|---|---|
| `/frota/dashboard` | Cartões (Disponibilidade, Custo lançado, MTBF, Preço do litro) | `calculate_fleet_kpis` + `get_fleet_fuel_kpis`, tudo sem período | incompleto | FRO-19 |
| `/frota/dashboard` | RELATÓRIOS, "ver manutenção", VER PLANO, "ver abastecimentos" | Só navegam | ok | — |
| `/frota/maquina` › Máquinas | NOVO ATIVO / Editar (`MachineForm`) | insert/update em `maquinas` | incompleto | FRO-03, FRO-22, FRO-23 |
| `/frota/maquina` › Máquinas | Excluir | delete; servidor recusa com histórico | ok | — |
| `/frota/maquina` › Máquinas | Histórico ("Dossiê") | 10 últimos eventos | incompleto | FRO-23 |
| `/frota/maquina` › Máquinas | Cartões de KPI | Calculados só com a página carregada (20) | com defeito | FRO-19 |
| `/frota/maquina` › Máquinas | Coluna "Custo por hora/km" | Lê `vw_frota_custo_maquina` | com defeito | FRO-01, FRO-03 |
| `/frota/maquina` › Máquinas | Exportar CSV/XLSX/PDF | Exporta só a página atual | incompleto | FRO-19 |
| `/frota/maquina` › Máquinas | Filtros avançados | Status/marca/ano filtram; "uso máximo" não filtra | decorativo (parte) | FRO-23 |
| `/frota/maquina` › Máquinas | Visão "Kanban de Manutenção" (`MaintenanceBoard`) | Arrastar muda status direto | com defeito | FRO-13 |
| `/frota/maquina` › Máquinas | `MaintenanceForm` embutido | Nenhum botão abre; grava fora da RPC | decorativo (código morto) | FRO-23 |
| › Apontamento de uso | Novo / editar / excluir | `frota_apontamentos`; custo congelado | ok com ressalva | FRO-10, FRO-12 |
| › Apontamento de uso | "Enviar agora" (fila offline) | Reenvia a fila do aparelho | com defeito | FRO-09 |
| › Fretes | Novo / editar / excluir | RPC `frota_frete_salvar/excluir` | com defeito | FRO-04, FRO-05, FRO-06 |
| › Fretes | Relatório + Exportar CSV | Agrupa os 500 fretes carregados | incompleto | FRO-19 |
| › Operadores | Novo / editar / arquivar / excluir | `frota_operadores` | ok | FRO-18 (CNH não bloqueia) |
| › Documentos | Novo / editar / arquivar / excluir | `frota_documentos` | incompleto | FRO-18 |
| › Pneus | Novo / editar / excluir | `frota_pneus` | incompleto | FRO-17 |
| › Bomba interna | Novo fechamento / excluir (não há editar) | `frota_bomba_fechamentos` | incompleto | FRO-08 |
| › Checklist | Novo checklist / ver itens / excluir | `frota_checklists`, fila offline | incompleto | FRO-14, FRO-09 |
| › Checklist | Modelos (salvar / restaurar padrão) | `frota_checklist_modelos` | ok | FRO-22 (tipo é texto) |
| `/frota/abastecimento` | NOVO REGISTRO (`FuelForm`, 2 etapas) | RPC `registrar_abastecimento[_com_titulo]` | ok com ressalva | FRO-11, FRO-20, FRO-21 |
| `/frota/abastecimento` | Editar | Só medidor, responsável, recibo, tanque cheio, posto | ok | — |
| `/frota/abastecimento` | Excluir | RPC `excluir_abastecimento` (estorna tanque) | ok | — |
| `/frota/abastecimento` | Coluna "Desempenho de consumo" | L por unidade contra a média da própria máquina | com defeito | FRO-02 |
| `/frota/abastecimento` | Aba "Análise por Ativo" (`FuelAnalysisView`) | Consumo médio e "status de eficiência" | com defeito | FRO-02 |
| `/frota/abastecimento` | KPI AUTONOMIA (painel) | Consumo por máquina, rótulo "GARGALO" | ok com ressalva | FRO-23 |
| `/frota/abastecimento` | Filtro "eficiente / alto consumo" e Exportar | Dois critérios diferentes entre tabela e exportação | com defeito | FRO-02 |
| `/frota/manutencao` | NOVA ORDEM / editar (`MaintenanceForm` + peças) | RPC `salvar_manutencao_frota` | ok | FRO-15 |
| `/frota/manutencao` | Quadro: avançar / aguardando peças | update de status | ok | — |
| `/frota/manutencao` | Concluir (`OSClosingPanel`) | RPC `concluir_manutencao_frota` | ok com ressalva | FRO-15 |
| `/frota/manutencao` | Gerar conta a pagar (`OSPayablePanel`) | RPC `gerar_conta_pagar_manutencao` | ok com ressalva | FRO-06, FRO-07 |
| `/frota/manutencao` | Excluir OS | delete (peças voltam, título em aberto sai) | ok | FRO-07 |
| `/frota/manutencao` | Cartões de KPI | Calculados só com a página (20) | com defeito | FRO-19 |
| `/frota/manutencao` | Exportar (Excel) | Só a página | incompleto | FRO-19 |
| `/frota/manutencao` › Preventivas | Novo item / plano padrão / abrir OS / pausar / retirar | `manutencao_planos`, RPC `abrir_os_do_plano` | ok | FRO-12 (implemento) |

### Mercado

| Tela | Modal / ação | O que faz | Situação | Achado |
|---|---|---|---|---|
| `/mercado/indicadores` | Seletor de indicador e período | Lê `market_quotes` paginado | ok | MER-02, MER-08 |
| `/mercado/indicadores` | Cartões (última, máxima, mínima, média) | Reais; barra de progresso fixa (85/100/40/75) | ok com ressalva | MER-14 |
| `/mercado/indicadores` | Gráfico de evolução | Eixo por ponto: buraco não aparece | incompleto | MER-06 |
| `/mercado/indicadores` | Exportar CSV/XLSX/PDF | Exporta a série carregada | ok | — |
| `/mercado/indicadores` | Painel "Ponto de equilíbrio" | RPC `get_dashboard_custeio` (rebanho todo) | com defeito | MER-03, MER-12 |
| `/mercado/indicadores` | Painel "Relação de troca" | Boi × bezerro MS/SP, 12 meses | incompleto | MER-08 |
| `PriceAlertModal` | Criar alerta | insert em `market_alerts` (regras no servidor) | ok | MER-10 |
| `PriceAlertModal` | Ativar/desativar aviso no navegador | `push_subscriptions` + service worker | incompleto (sem prova em produção) | MER-10 |
| `PriceAlertModal` | Excluir alerta | delete sem confirmação | ok com ressalva | MER-10 |
| `/mercado/analise` | Indicador, ano, datas, Bollinger, médias | Cálculo no navegador | ok com ressalva | MER-06 |
| `/mercado/analise` | Exportar CSV/XLSX/PDF | Série + médias + bandas | ok | — |
| `/mercado/analise` | 4º cartão (volatilidade) | Sparkline lê campos inexistentes | decorativo (sparkline) | MER-14 |
| `/mercado/sazonalidade` | Indicador, seleção de anos | Sobreposição de anos em valor nominal | incompleto | MER-09, MER-06 |
| `/mercado/sazonalidade` | Exportação | Não existe | incompleto | MER-09 |
| `/mercado/ofertas` | Registrar oferta | insert em `market_ofertas` | ok | MER-11 |
| `/mercado/ofertas` | Excluir (`window.confirm`) | delete | ok | — |
| `/mercado/ofertas` | Editar | Não existe | incompleto | MER-11 |
| `/mercado/ofertas` | Cartão "Oferta contra CEPEA" | Maior preço − indicador, sem prazo nem praça | com defeito | MER-11, MER-02 |
| `/mercado/b3` | Contrato, preço do futuro, arrobas | Digitados; base = CEPEA − futuro | incompleto | MER-04 |
| `/mercado/b3` | "Registrar contrato de hedge" | Abre contrato de **venda** pré-preenchido em `/vendas/contrato` | com defeito | MER-04 |
| Coleta CEPEA | `cepea-widget-scraper` + 3 agendamentos | Raspa o widget e grava `market_quotes` | com defeito | MER-01, MER-05, MER-06 |
| Push | `market-push-alerta` | Envia Web Push a quem criou o alerta | incompleto | MER-10 |
| Painel Executivo | Sparklines do `tauze_historical_engine` | Rebanho/caixa sempre vazios; lotação/estoque linha plana | com defeito | MER-07 |

---

## Achados — Frota

### FRO-01 — Custo por hora/km sai inflado: custo de 365 dias dividido pelo uso entre duas leituras
- Severidade: P0
- Tipo: regra de negócio
- Onde: `supabase/migrations/20261211170000_frota_custo_por_hora_da_maquina.sql:27-63` (visão `vw_frota_custo_maquina`); consumidores: `supabase/migrations/20261211180000_frota_apontamento_de_uso.sql:119-123` (custo congelado), `src/pages/Fleet/FleetManagement.tsx:277-312`, fretes (`vw_frota_fretes.custo_proprio`), `get_dashboard_custeio` (custo/@), reforma de pasto.
- Hoje: a visão soma combustível, OS e depreciação de toda a janela (`dias_janela` = até 365 dias, linhas 27-38 e 52) e divide por `max(valor_medidor) − min(valor_medidor)` dos abastecimentos da mesma janela (linhas 43-44, 56-57). Bastam 2 leituras (linha 55). O combustível do primeiro abastecimento com leitura — que repôs o que foi gasto **antes** dessa leitura — entra no numerador.
- Na fazenda: se o trator foi cadastrado há um ano e só passou a ter horímetro anotado nos últimos dois meses, a depreciação e a oficina de 12 meses são divididas pelas horas de 2 meses. Exemplo: trator de R$ 300.000, leituras 1.000 h (há 60 dias), 1.100 h e 1.200 h, três abastecimentos de R$ 1.200, R$ 3.600 e R$ 3.600. A visão devolve (8.400 + 60.000) ÷ 200 = **R$ 342/h**; o correto é combustível do trecho R$ 7.200 ÷ 200 h = R$ 36/h mais a depreciação por hora (FRO-03). Esse número é congelado em cada apontamento e em cada frete e vai para o custo do lote, o custo por arroba, o CPV dos vendidos e a margem do serviço a terceiros. Erro para cima de várias vezes em máquina com poucas leituras.
- Correção:
  1. Nova migration `frota_custo_por_hora_trecho_medido.sql` recriando `vw_frota_custo_maquina` (mesmas colunas, mais `data_ini_trecho`, `data_fim_trecho`, `dias_trecho`, `motivo_sem_custo`).
  2. Dentro da janela de 365 dias, achar por máquina a **primeira** e a **última** leitura (`ORDER BY data, valor_medidor, created_at`): `t0`, `m0`, `t1`, `m1`. `uso = m1 − m0`.
  3. `combustivel` = Σ `valor_total` dos abastecimentos com `(data > t0 OR (data = t0 AND valor_medidor > m0)) AND data <= t1` — o primeiro fica de fora. `litros` idem.
  4. `manutencao` = Σ `custo` das OS não canceladas com `data_inicio > t0 AND data_inicio <= t1`.
  5. `depreciacao` = `uso × depreciacao_por_unidade` da regra de FRO-03 (por hora/km, não por dia).
  6. Só devolver `custo_por_unidade` quando `leituras >= 3` **e** `(t1 − t0) >= 30` dias **e** `uso >= 50` (horas) ou `>= 1000` (km). Caso contrário `NULL` e `motivo_sem_custo` = `'POUCAS_LEITURAS' | 'TRECHO_CURTO' | 'USO_BAIXO'`.
  7. `FleetManagement.tsx` (`dicaCusto`, linhas 302-312): trocar o texto para "Entre dd/mm e dd/mm: combustível … + oficina … + depreciação … sobre N h" e mostrar o motivo quando não houver custo.
  8. Não reescrever apontamentos antigos automaticamente. Entregar script `supabase/scripts/recalcular_custo_apontamentos.sql` com simulação (lista apontamento, custo antigo, custo novo) e um `--apply` que só o dono roda.
- Critério de aceite: com os dados do exemplo, a visão devolve combustível 7.200, uso 200 e `custo_variavel_por_unidade` = 36,00; com só 2 leituras devolve `custo_por_unidade` NULL e `motivo_sem_custo = 'POUCAS_LEITURAS'`; a tela mostra "Sem dados de uso suficientes".
- Esforço: M — Confiança: confirmada no código

### FRO-02 — Média de consumo calculada de três formas, duas erradas; caminhão nunca aparece com consumo alto
- Severidade: P0
- Tipo: defeito
- Onde: `src/pages/Fleet/components/FuelAnalysisView.tsx:18,40-48,98-150`; `src/pages/Fleet/FuelManagement.tsx:191-216` (coluna), `:612-648` (faixa), `:913-918` (filtro), `:444-448` (exportação), `:651-719` (painel de autonomia).
- Hoje:
  - Aba "Análise por Ativo": `consumoReal = litrosTotais ÷ (maior − menor leitura)` — inclui os litros do primeiro abastecimento; a unidade vem de `tipo_combustivel === 'Especial'` (linha 18), valor que nenhuma gravação produz, então **tudo é tratado como hora** e rotulado "L/h"; para caminhão compara L/km (ex.: 0,33) com a meta cadastrada em km/L (ex.: 3,0) → desvio de −89% → sempre "Dentro do Padrão".
  - Coluna "Desempenho de consumo": usa o lançamento anterior qualquer (não o tanque cheio anterior) e só os litros do lançamento atual; abastecimento parcial no meio some da conta. A referência é a média da própria máquina incluindo o ponto avaliado (linhas 616-622): com uma medição o desvio é sempre 0%. A meta do cadastro (`consumo_estimado`) nunca é usada.
  - Filtro "alto consumo": compara com a meta do cadastro (linha 913), critério diferente do da coluna; para máquina em km a unidade não bate.
  - Exportação: chama de "eficiente" quando `litros ÷ valor_total < 0,2` (linha 444), que é litros por real, sem relação com consumo.
  - O painel "KPI Autonomia" (linhas 686-719) é o único correto na exclusão do primeiro litro, mas não exige tanque cheio.
- Na fazenda: a média só vale de tanque cheio a tanque cheio, somando os abastecimentos parciais do intervalo. É o indicador que denuncia desvio de diesel, bico injetor ruim e operador pesado. Hoje a tela principal de análise mostra número errado e a faixa de status não acusa nada em veículo de hodômetro.
- Correção:
  1. Criar `src/pages/Fleet/utils/consumo.ts` com `trechosDeConsumo(logs, usaKm)`: ordenar por `data`, `valor_medidor`, `created_at`; a cada lançamento com `tanque_cheio = true` e leitura, fechar um trecho desde o tanque cheio anterior: `litros = Σ litros dos lançamentos depois do cheio anterior até este (inclusive)`, `distancia = leitura atual − leitura do cheio anterior`. Resultado por trecho: horas → `L/h = litros ÷ distancia`; km → `km/L = distancia ÷ litros`. Trecho com `distancia <= 0` é descartado. Teste unitário com parcial no meio.
  2. Média da máquina = Σ litros ÷ Σ distância dos trechos (ou o inverso em km), nunca média de médias.
  3. Referência: `consumo_estimado` do cadastro (L/h ou km/L, a unidade do formulário). Sem meta, usar a mediana dos trechos anteriores (mínimo 3). Desvio "pior" = L/h acima da meta ou km/L abaixo. Faixas: até 10% "Dentro do esperado"; 10–20% "Atenção"; acima de 20% "Consumo alto".
  4. Usar a mesma função em `FuelAnalysisView`, na coluna, no filtro, na exportação e no painel; apagar os quatro cálculos locais. A unidade vem de `usaKm(log.maquinas?.tipo_medidor)`.
  5. Corrigir os rótulos ("Consumo médio (L/h ou km/L)").
  6. Opcional (melhor): visão `vw_frota_consumo_trechos` no servidor com a mesma regra, para tela e relatórios lerem do mesmo lugar (o relatório 11 de `logistica.ts` já usa pares tanque cheio → tanque cheio).
- Critério de aceite: caminhão com meta 3,0 km/L e trechos de 2,2 km/L aparece como "Consumo alto" na tabela, na aba, no filtro e na exportação. Trator com cheio (1.000 h) → parcial 50 L → cheio 150 L (1.020 h) mostra 10 L/h, não 7,5.
- Esforço: M — Confiança: confirmada no código

### FRO-03 — Depreciação: 5 anos fixos para tudo, sem campo na tela, sem valor residual e sem fim
- Severidade: P1
- Tipo: regra de negócio
- Onde: `supabase/migrations/20260630000007_fleet_enterprise_refactoring.sql` (`vida_util_anos numeric DEFAULT 5`); `20261211170000_…custo_por_hora_da_maquina.sql:26,52`; `20261211120000_…:414-417`; `src/components/Forms/MachineForm.tsx:119-146` (não há campo de vida útil, valor residual nem data de aquisição); `src/utils/manutencaoFrota.ts:310-341` (não grava `vida_util_anos`).
- Hoje: toda máquina deprecia `valor_compra ÷ 5 ÷ 365` por dia, para sempre, contada desde `created_at` (data do cadastro no sistema, não da compra). O usuário não consegue mudar os 5 anos. Trator de 2012 cadastrado hoje com o valor pago na época deprecia 20% ao ano como se fosse novo.
- Na fazenda: trator dura 10–12 mil horas, caminhão 800 mil a 1 milhão de km, implemento 10–15 anos; todos têm valor de revenda. O que entra no custo da hora é (valor − residual) ÷ vida útil **em horas ou km**, e isso para quando a máquina está toda depreciada. Depreciar por dia e dividir pelas horas pune a máquina pouco usada com um custo/h que ninguém pratica.
- Correção:
  1. Migration `frota_depreciacao_por_uso.sql`: `ALTER TABLE maquinas ADD COLUMN data_aquisicao date, ADD COLUMN medidor_aquisicao numeric DEFAULT 0, ADD COLUMN valor_residual_pct numeric CHECK (valor_residual_pct BETWEEN 0 AND 90), ADD COLUMN vida_util_uso numeric CHECK (vida_util_uso > 0)`.
  2. Padrões sugeridos quando o campo ficar vazio (editáveis; são referências usuais de mercado, o dono deve confirmar): tipo de medidor horas → 10 anos, 10.000 h, residual 25%; implemento → 10 anos, 5.000 h, residual 10%; km (caminhão) → 10 anos, 800.000 km, residual 30%; km (picape/utilitário) → 8 anos, 300.000 km, residual 30%; moto → 5 anos, 80.000 km, residual 20%.
  3. Função `fn_frota_depreciacao_unidade(maquina)` = `valor_compra × (1 − residual/100) ÷ vida_util_uso`. Se `medidor_atual − medidor_aquisicao >= vida_util_uso`, devolve 0 (totalmente depreciada). Sem `valor_compra`, 0.
  4. `vw_frota_custo_maquina` e `calculate_fleet_kpis` passam a usar essa função (FRO-01, passo 5). `depreciation_month` do painel = Σ depreciação por unidade × uso médio mensal dos últimos 12 meses.
  5. `MachineForm.tsx`, seção "Indicadores Financeiros": acrescentar "Data da compra", "Leitura na compra (h/km)", "Vida útil (h ou km)", "Valor de revenda esperado (%)", com os padrões como placeholder e uma linha "Depreciação: R$ X por hora". `camposEdicaoMaquina` grava os novos campos.
- Critério de aceite: trator R$ 300.000, residual 25%, 10.000 h → depreciação R$ 22,50/h na dica do custo; ao passar de 10.000 h de uso desde a compra, a depreciação mostrada é R$ 0,00.
- Esforço: M — Confiança: confirmada no código

### FRO-04 — Frete de venda feito com caminhão próprio é cobrado dos animais que ficaram no lote
- Severidade: P1
- Tipo: regra de negócio
- Onde: `supabase/migrations/20261215100000_frota_fretes_a_b_c_e_cpv_de_vendidos.sql:269-287` (apontamento criado com `lote_id = v_lote` para qualquer tipo), `:494-496` (`venda_mes` soma só `valor_terceiro`); `20261214160000_rateio_maquinario_por_cabeca_dia.sql` (`vw_frota_maquinario_animal`).
- Hoje: a regra escrita no cabeçalho da migration é "VENDA fica fora do custo do rebanho". Isso vale para a transportadora de fora. Para o caminhão próprio, o frete de VENDA gera um apontamento com o `lote_id` informado; a visão de rateio distribui esse apontamento entre os animais presentes no lote na data, e a `despesa_frete_venda` do CPV não inclui o custo próprio.
- Na fazenda: boi embarcado para o frigorífico no caminhão da fazenda — o custo dessa viagem é despesa da venda daquela carga. Ficar no custo/@ dos bois que continuaram no lote encarece quem não viajou e some da margem da venda.
- Correção:
  1. Na `frota_frete_salvar`: quando `v_tipo = 'VENDA'`, criar/atualizar o apontamento com `lote_id = NULL` (o lote continua gravado em `frota_fretes.lote_id` para consulta).
  2. Em `vw_frota_cpv_vendidos`, `venda_mes`: `sum(f.valor_terceiro + COALESCE(a.custo_total, 0))` com `LEFT JOIN frota_apontamentos a ON a.id = f.apontamento_id`.
  3. Migration de correção dos dados: `UPDATE frota_apontamentos a SET lote_id = NULL FROM frota_fretes f WHERE f.apontamento_id = a.id AND f.tipo = 'VENDA' AND a.lote_id IS NOT NULL` — entregar com contagem prévia; o dono aplica.
  4. Texto de ajuda do tipo VENDA em `useFreights.ts:14-18` já diz o certo; nada a mudar.
- Critério de aceite: lote com 10 animais ativos; lançar frete VENDA com caminhão próprio (custo R$ 500) e esse lote → `custo_maquinario_lotes` e o custo/@ do lote não mudam; `despesa_frete_venda` do mês sobe R$ 500.
- Esforço: P — Confiança: confirmada no código

### FRO-05 — Frete é um lançamento solto: sem vínculo com compra, romaneio, venda ou GTA, e pode contar duas vezes
- Severidade: P1
- Tipo: integração
- Onde: `frota_fretes` (colunas em `20261215100000_…:28-55` — não há `compra_id`, `romaneio_id`, `gta`); `src/pages/Bovinocultura/PurchaseManagement/components/PurchaseForm.tsx:133-134,711-720,955-956` (`valor_frete` + CIF/FOB já entra no custo de aquisição); `src/components/Modals/RomaneioEmbarqueModal.tsx` (nenhum campo de frete); `src/pages/Fleet/components/Freights.tsx`.
- Hoje: a compra de animais tem o seu próprio "valor do frete" (FOB soma ao custo do animal). A aba Fretes tem o tipo COMPRA, que rateia `valor_terceiro` entre os animais do lote. Nada liga um ao outro: quem lançar nos dois lugares paga o frete duas vezes no custo/@. O frete de VENDA não aponta para o romaneio de embarque; não há número de GTA, nota, CT-e, placa ou motorista do terceiro.
- Na fazenda: frete de gado nasce de um evento — compra (entrada), embarque (romaneio) ou transferência entre fazendas — e é cobrado por km, por cabeça ou por viagem. Sem o vínculo não se confere a transportadora contra o romaneio (cabeças embarcadas × cobradas), não se tem frete por arroba vendida e a GTA fica sem rastro do transporte.
- Correção:
  1. Migration: `ALTER TABLE frota_fretes ADD COLUMN compra_id uuid REFERENCES compras_gado(id) ON DELETE SET NULL, ADD COLUMN romaneio_id uuid REFERENCES romaneios(id) ON DELETE SET NULL, ADD COLUMN gta_numero text, ADD COLUMN documento text, ADD COLUMN km numeric, ADD COLUMN base_cobranca text CHECK (base_cobranca IN ('VIAGEM','KM','CABECA','ARROBA')), ADD COLUMN valor_unitario numeric` (conferir os nomes reais das tabelas de compra e romaneio antes de criar as FKs).
  2. `frota_frete_salvar`: aceitar os campos; quando `base_cobranca` ≠ `VIAGEM`, `valor_terceiro = valor_unitario × (km | cabecas | arrobas)`. Recusar COMPRA com `compra_id` cuja compra já tenha `valor_frete > 0` e `frete_por_conta = 'FOB'` ("O frete desta compra já está no custo de aquisição. Zere o frete na compra ou não lance aqui.").
  3. `PurchaseForm`: ao lado do campo de frete, botão "Lançar frete na Frota" (abre o formulário de frete com `tipo = COMPRA`, `compra_id`, lote, cabeças e data preenchidos) e, se já existir frete vinculado, mostrar o valor e bloquear o campo local.
  4. `RomaneioEmbarqueModal`: seção "Frete do embarque" com o mesmo botão (`tipo = VENDA`, `romaneio_id`, cabeças e destino do romaneio).
  5. `Freights.tsx`: colunas "Origem do frete" (Compra nº / Romaneio nº) e "R$/cab · R$/@".
- Critério de aceite: compra com frete FOB de R$ 2.000 → tentar lançar frete COMPRA vinculado a ela é recusado com a mensagem; romaneio de 36 cabeças → "Lançar frete" abre o formulário com 36 cabeças e o destino; o frete salvo aparece no romaneio.
- Esforço: G — Confiança: confirmada no código (nomes das tabelas de compra/romaneio a conferir)

### FRO-06 — O que a frota paga à vista não chega ao Financeiro; título nasce sem documento e sem data de emissão
- Severidade: P1
- Tipo: integração
- Onde: `supabase/migrations/20261211150000_frota_conta_a_pagar_da_os_e_do_posto.sql:12-13,99-105`; `src/pages/Fleet/FuelManagement.tsx:370-398` (só `a_prazo` gera título); `20261215100000_…:295-301` (frete só gera título com vencimento); `OSClosingPanel.tsx` (caixa "Gerar conta a pagar" desmarcada por padrão).
- Hoje: posto "pago na hora", OS concluída sem marcar a caixa e frete de transportadora sem vencimento gravam o custo só na Frota. O título, quando existe, é inserido com `descricao, valor_total, data_vencimento, status, metodo_pagamento, categoria_id, centro_custo` — sem `documento`, `data_emissao`, `conta_bancaria_id` nem `lote_id` (colunas que existem em `contas_pagar`, conferido no banco). A categoria é buscada pelo nome ("Manutenção de Frota", "Combustível", "Frete"); se o cliente não tiver uma categoria com esse nome, o título fica sem categoria.
- Na fazenda: diesel no cartão, peça paga no balcão e frete pago no embarque são saída de caixa. Como o fluxo de caixa e a DRE do sistema leem `contas_pagar`, tudo isso fica de fora do resultado. E o relatório por competência usa `data_emissao`; sem ela o título cai na data em que foi digitado.
- Correção:
  1. Em `fn_frota_titulo_grava`, novos parâmetros `p_documento text`, `p_emissao date`, `p_pago boolean DEFAULT false`, `p_conta_bancaria uuid DEFAULT NULL`, `p_lote uuid DEFAULT NULL`; gravar `documento`, `data_emissao`, `lote_id`. Quando `p_pago`, inserir já com `status = 'PAGO'`, `data_pagamento = p_emissao`, `valor_baixado = valor_total`, `conta_bancaria_id = p_conta_bancaria` (seguir a mesma rotina de baixa que o Financeiro usa — conferir a RPC de baixa antes, para não pular gatilho de saldo bancário).
  2. Abastecimento em posto: trocar o seletor "a prazo" por três opções — "Pago na hora" (gera título já pago, pede conta bancária/caixa), "A prazo" (como hoje), "Não lançar no Financeiro" (exige `can('financeiro','write')` e fica registrado em `observacao`). `data_emissao = abastecimentos.data`, `documento = numero_recibo`.
  3. OS: caixa "Gerar conta a pagar" marcada por padrão quando `custo_pecas_externas + custo_mao_obra_terceiros > 0`; campo "Nota/recibo nº"; `data_emissao = data_fim`.
  4. Frete: mesma regra das três opções; `lote_id` do frete vai para o título.
  5. Categoria: `fn_frota_categoria_financeira` cria a categoria (modulo `financeiro`, tipo despesa) quando não existir, em vez de devolver NULL.
- Critério de aceite: abastecer R$ 600 em posto "pago na hora" → aparece em Contas a Pagar como PAGO, categoria Combustível, emissão = data do abastecimento, e entra na DRE do mês do abastecimento. Tenant sem a categoria "Frete" → primeiro frete cria a categoria.
- Esforço: M — Confiança: confirmada no código

### FRO-07 — Título com baixa parcial pode ser alterado ou apagado pelo documento da frota
- Severidade: P1
- Tipo: defeito
- Onde: `supabase/migrations/20261211150000_…:82-97` (`fn_frota_titulo_grava`), `:111-135` (`fn_frota_titulo_remove`), `:265-282` (sincronização); `20261215100000_…:107-121,130-152` (recebível). Coluna `valor_baixado` em `contas_pagar` e `contas_receber` (conferido no banco).
- Hoje: as funções só travam quando `status = 'PAGO'` (ou `'RECEBIDO'`). Um título `PENDENTE` com `valor_baixado > 0` tem o `valor_total` regravado quando o custo da OS muda e é **apagado** quando a OS é cancelada/excluída, o abastecimento é excluído ou o frete é editado sem vencimento.
- Na fazenda: oficina que recebeu metade adiantada. Cancelar a OS apaga o título e o pagamento parcial some do Financeiro sem estorno.
- Correção: nas quatro funções, tratar como travado quando `upper(status) IN ('PAGO','RECEBIDO') OR COALESCE(valor_baixado, 0) > 0`. Mensagem: "Esta conta já tem pagamento registrado (R$ X). Estorne no Financeiro antes de alterar/cancelar." Em `fn_frota_titulo_grava`, se nada mudou (mesmo fornecedor, valor e vencimento), devolver o id sem erro — hoje editar a observação de um frete com título pago é recusado.
- Critério de aceite: OS com título de R$ 1.000 e baixa parcial de R$ 400 → cancelar a OS é recusado com a mensagem; editar só a observação de um frete com título pago salva normalmente.
- Esforço: P — Confiança: suspeita (a trava só por status está confirmada no código; falta confirmar na tela que o Financeiro mantém `PENDENTE` com `valor_baixado > 0`)

### FRO-08 — Fechamento da bomba não confere sequência de leitura nem saldo físico do tanque
- Severidade: P1
- Tipo: regra de negócio
- Onde: `supabase/migrations/20261216120000_frota_bomba_interna_fechamento.sql:66-90` (validação), `:100-128` (visão); `src/pages/Fleet/hooks/useFleetControls.ts:447-464` (lista todos os depósitos); `src/pages/Fleet/components/PumpClosing.tsx:225-233,184-190`.
- Hoje: o servidor só impede períodos sobrepostos. A leitura inicial é sugerida pela tela a partir do último fechamento, mas pode ser digitada livremente; períodos podem ficar sem fechamento. `litros_estoque` soma todas as saídas de abastecimento do depósito, de qualquer produto. Não há medição do tanque (régua/visor) nem comparação com o saldo do sistema. Diferença só vira selo ("Saiu sem lançamento"); não há ação. Tolerância fixa de 2%. A lista "Tanque" traz todos os depósitos (almoxarifado, farmácia). Não há editar, só excluir.
- Na fazenda: o desvio de diesel acontece justamente no intervalo que ninguém fecha. A conferência completa tem três pernas: (1) medidor da bomba × lançamentos; (2) saldo físico do tanque × saldo do sistema; (3) litros da nota × litros recebidos. Sem leitura encadeada, basta "pular" 300 L entre um fechamento e outro.
- Correção:
  1. Migration: em `frota_bomba_fechamentos` acrescentar `produto_id uuid`, `saldo_fisico numeric`, `saldo_sistema numeric` (fotografado no ato), `tolerancia_pct numeric DEFAULT 2`, `ajuste_movimentacao_id uuid`.
  2. `fn_frota_bomba_valida`: (a) `deposito.tipo = 'Tanque'`; (b) se existe fechamento anterior do mesmo tanque, exigir `data_inicio = anterior.data_fim + 1` e `leitura_inicial = anterior.leitura_final`; diferença só com `observacao` preenchida e `can('frota','delete')` (troca de bomba/medidor); (c) gravar `saldo_sistema` = saldo do produto no depósito em `data_fim`.
  3. Visão: filtrar as saídas por `produto_id`; novas colunas `diferenca_fisica = saldo_fisico − saldo_sistema` e `situacao_fisica` (`OK | FALTA | SOBRA`) com a mesma tolerância.
  4. RPC `frota_bomba_ajustar(p_id)`: com `can('logistica','write')`, gera a movimentação de ajuste de inventário pela diferença física e grava `ajuste_movimentacao_id`. Sem permissão, só registra a ocorrência.
  5. Tela: campo "Saldo medido no tanque (L)", lista só de tanques, botão Editar (enquanto não houver fechamento posterior), botão "Gerar ajuste de estoque", aviso "Há N dias sem fechamento neste tanque".
- Critério de aceite: fechamento 1 termina em 12.500 L; tentar o fechamento 2 com leitura inicial 12.800 é recusado sem justificativa; saldo do sistema 3.000 L e medido 2.700 L → "Falta 300 L (10%)" e o botão de ajuste aparece.
- Esforço: M — Confiança: confirmada no código

### FRO-09 — Fila offline joga fora o registro quando o erro não é de rede; abastecimento não tem fila
- Severidade: P1
- Tipo: defeito
- Onde: `src/pages/Fleet/hooks/useFleetControls.ts:684-690` (checklist); `src/pages/Fleet/hooks/useUsageLog.ts:160-169` (apontamento); `src/pages/Fleet/utils/filaApontamentos.ts:62-74` (`ehFalhaDeRede`); `src/pages/Fleet/FuelManagement.tsx:325-428` (sem fila).
- Hoje: ao reenviar a fila, qualquer erro que não seja "falha de rede" remove o item e mostra um aviso que some em segundos. Sessão vencida (401), servidor fora (5xx), limite de requisições (429) e permissão alterada caem nesse caminho. O registro não fica em lugar nenhum. A fila existe só para checklist e apontamento; o abastecimento, que é feito na bomba, não tem.
- Na fazenda: operador fica dois dias sem sinal, o login expira; quando o celular reconecta, os checklists e as horas do período são descartados. Para o dono, o trator "não trabalhou".
- Correção:
  1. Em `filaOffline.ts`, novo estado por item: `tentativas`, `ultimoErro`, `situacao: 'PENDENTE' | 'RECUSADO'`.
  2. Classificar o erro: rede/401/403 por JWT/408/429/5xx → manter `PENDENTE` e parar o laço; `23505` → entregue; erro de regra (códigos `22023`, `23503`, `23502`, `P0001`) → `RECUSADO`, **mantém** o item.
  3. Unificar `filaApontamentos.ts` na fila genérica (hoje são duas implementações).
  4. Tela "Pendências do aparelho" (componente único usado nas abas): lista os itens com o motivo, botões "Corrigir e reenviar" (abre o formulário preenchido) e "Descartar" (com confirmação).
  5. Abastecimento na bomba interna: mesma fila, com `id` gerado no aparelho; a RPC `registrar_abastecimento` passa a aceitar `payload.id` e a responder sucesso se o `id` já existir (idempotência). Saldo insuficiente no tanque vira item `RECUSADO` visível, não descarte.
- Critério de aceite: com a aba aberta, desligar a rede, lançar 1 checklist e 1 apontamento, invalidar a sessão (apagar o token) e religar a rede → os 2 itens continuam na lista com "Sessão expirada, entre de novo"; após o login são enviados.
- Esforço: M — Confiança: confirmada no código (o comportamento exato do erro 401 do Supabase precisa de teste ao vivo)

### FRO-10 — Apontamento não fecha com o horímetro nem com o custo real da máquina
- Severidade: P1
- Tipo: regra de negócio
- Onde: `supabase/migrations/20261211180000_frota_apontamento_de_uso.sql:16-17,110-123,134-150`; `src/pages/Fleet/components/UsageLog.tsx`; `src/pages/Fleet/hooks/useUsageLog.ts`.
- Hoje: o apontamento é "horas digitadas × custo/h congelado". Não pede horímetro inicial/final, não altera o medidor, e nada compara as horas apontadas com as horas que o medidor andou. Horas não apontadas simplesmente não são distribuídas. O total distribuído no mês não é confrontado com o que a máquina custou de fato.
- Na fazenda: se o trator rodou 180 h no mês e só 110 h foram apontadas, 70 h de custo ficam sem dono e o custo/@ do confinamento sai barato. O gestor precisa ver "horas medidas × apontadas" e "custo real × custo distribuído", por máquina e por mês, e decidir se a sobra vai para "geral" ou é rateada.
- Correção:
  1. Migration: `frota_apontamentos ADD COLUMN medidor_inicial numeric, ADD COLUMN medidor_final numeric`. Quando os dois vêm, `uso = medidor_final − medidor_inicial` (o servidor calcula e recusa `final <= inicial`), e o gatilho atualiza o medidor da máquina se `medidor_final` for maior que o atual (mesma regra de `update_machine_meter_on_fueling`).
  2. Visão `vw_frota_conciliacao_mensal` (máquina × mês): `uso_medido` (maior − menor leitura do mês em abastecimentos, OS, checklists e apontamentos), `uso_apontado`, `nao_apontado = uso_medido − uso_apontado`, `custo_real` (combustível + OS do mês + depreciação por uso), `custo_distribuido` (Σ `custo_total` dos apontamentos), `diferenca`.
  3. `UsageLog.tsx`: campos "Horímetro inicial/final" (opcionais; quando preenchidos, o campo "uso" fica calculado) e um quadro "Conciliação do mês" com as colunas acima e selo quando `nao_apontado > 10%`.
  4. Decisão do dono (padrão sugerido): a diferença fica visível como "Não distribuído"; não ratear automaticamente.
- Critério de aceite: máquina com abastecimentos em 1.000 h e 1.180 h no mês e 110 h apontadas → conciliação mostra medido 180, apontado 110, não apontado 70 (39%) com selo.
- Esforço: M — Confiança: confirmada no código

### FRO-11 — Abastecimento soma qualquer produto em litros, não confere o combustível da máquina e só valida o tanque no navegador
- Severidade: P2
- Tipo: regra de negócio
- Onde: `supabase/migrations/20261210170000_estoque_saida_retroativa_e_deposito_com_saldo.sql:347-363` (`registrar_abastecimento`); `src/components/Forms/ConsumptionCart.tsx:283-297`; `src/components/Forms/FuelForm.tsx:228-234,686`.
- Hoje: o carrinho aceita vários itens de categorias "geral", "frota_abastecimento", "frota_geral" ou sem módulo; a RPC soma em `litros` tudo que converte para litro e grava como `tipo_combustivel` o nome do primeiro item. Arla 32 ou óleo lubrificante lançados junto entram na média de consumo. Não há conferência entre o produto e `maquinas.combustivel`. O limite da capacidade do tanque é checado só no formulário.
- Na fazenda: diesel S10 em motor que pede S500 (ou gasolina em máquina a diesel) é erro de lançamento ou de bomba; Arla e óleo são outros consumos, com outra métrica (L de Arla por 100 L de diesel; reposição de óleo entre trocas).
- Correção:
  1. `produtos`: coluna `tipo_combustivel text CHECK (IN ('DIESEL_S10','DIESEL_S500','GASOLINA','ETANOL','ARLA','LUBRIFICANTE'))` (ou usar a categoria, se já houver campo equivalente — conferir).
  2. `registrar_abastecimento`: `litros` soma só itens de combustível; Arla e lubrificante vão para novas colunas `abastecimentos.litros_arla` e `litros_lubrificante` (baixam estoque e somam no valor, não na média). Recusar combustível diferente do cadastro da máquina (mensagem com os dois nomes), salvo `payload.confirmar_combustivel = true`.
  3. Recusar no servidor `litros > capacidade_tanque × 1,05` quando a capacidade estiver cadastrada.
  4. `MachineForm`: tirar "Arla 32" da lista de combustíveis (FRO-23).
- Critério de aceite: abastecer 100 L de diesel + 5 L de Arla → `litros = 100`, `litros_arla = 5`; lançar gasolina em trator diesel pede confirmação; 500 L em tanque de 300 L é recusado pela RPC.
- Esforço: M — Confiança: confirmada no código

### FRO-12 — Medidor: não há troca de horímetro, o checklist não atualiza a leitura e o implemento nunca acumula horas
- Severidade: P2
- Tipo: regra de negócio
- Onde: `supabase/migrations/20261211120000_…:309-339` (leitura menor é recusada, sem exceção); `20261216130000_frota_checklist_diario.sql:27` (`leitura_medidor` só guardada); `20261211180000_…:16-17`; `20261216110000_…:14-18,148,170` (implemento não abastece; `implemento_id` é só histórico).
- Hoje: o medidor da máquina só avança por abastecimento e por OS concluída. Painel trocado ou horímetro que zerou não tem como ser registrado: toda leitura nova, menor que a antiga, é recusada. A leitura diária do checklist não vai para a máquina. O implemento (sem motor, sem abastecimento) fica com horímetro parado: plano preventivo por horas e vida útil de pneu do implemento nunca vencem.
- Na fazenda: horímetro quebra e é trocado; a leitura do operador de manhã é a fonte mais frequente; grade, plantadeira e vagão forrageiro têm manutenção por horas de trabalho, contadas pelas horas do trator que os puxa.
- Correção:
  1. Tabela `frota_medidor_ajustes (maquina_id, data, leitura_anterior, leitura_nova, motivo)` + RPC `frota_trocar_medidor` (`can('frota','write')`): grava o ajuste, atualiza `horimetro_atual/quilometragem_atual`, soma `deslocamento = leitura_anterior − leitura_nova` em `maquinas.medidor_deslocamento`. `fn_abastecimento_valida` só compara com leituras posteriores ao último ajuste. `ultimo_medidor_revisao`, `manutencao_planos.ultimo_medidor` e `frota_pneus.medidor_instalacao` da máquina são deslocados no mesmo valor, na mesma transação.
  2. Checklist: gatilho AFTER INSERT atualiza o medidor quando `leitura_medidor` é maior que a atual (igual ao do abastecimento); leitura menor que a atual não bloqueia o checklist, só marca `leitura_suspeita = true`.
  3. Implemento: gatilho em `frota_apontamentos` (insert/update/delete) soma/abate `uso` em `maquinas.horimetro_atual` do `implemento_id` quando a máquina apontada é de horas.
  4. Botão "Trocar horímetro/hodômetro" na edição da máquina.
- Critério de aceite: máquina em 5.200 h, troca de painel para 0 h → abastecimento com leitura 12 h é aceito e a próxima revisão continua contando certo; apontar 6 h com a grade acoplada soma 6 h no horímetro da grade.
- Esforço: M — Confiança: confirmada no código

### FRO-13 — Quadro de manutenção da tela de Máquinas conclui e reabre OS só arrastando o cartão
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Fleet/components/MaintenanceBoard.tsx:52-75` (carrega todas as OS, sem limite), `:97-108,143-160` (update direto do status); contraste com `MaintenanceKanban.tsx:104-110` (concluir abre o painel de fechamento).
- Hoje: em `/frota/maquina`, visão "Kanban de Manutenção", soltar o cartão em "Concluída" grava `status = 'completed'` sem custo, data, leitura do medidor nem responsável. Preventiva concluída assim zera a contagem com a leitura atual da máquina. Arrastar de "Concluída" para "Aberta" reabre a OS. O quadro lê o histórico inteiro a cada abertura e não funciona com toque.
- Na fazenda: OS fechada sem custo fura o custo/h; preventiva "feita" por engano some dos avisos até o próximo intervalo.
- Correção: remover `MaintenanceBoard` e usar `MaintenanceKanban` na visão da tela de Máquinas (mesmos callbacks de `MaintenanceManagement`: `onOpenClosingPanel`, `onUpdateStatus`), ou, mantendo o componente: (a) recusar soltar em `completed` e abrir `OSClosingPanel`; (b) recusar sair de `completed`/`cancelled`; (c) filtrar `status IN ('open','in_progress','waiting_parts')` e concluídas dos últimos 30 dias. No servidor, `fn_manutencao_frota_normaliza`: ao passar para `completed`, exigir `responsavel` e, se `tipo = 'preventiva'`, `valor_medidor` — a regra hoje é só da tela.
- Critério de aceite: arrastar um cartão para "Concluída" abre o painel de fechamento; `update manutencao_frota set status='completed'` em preventiva sem leitura é recusado pelo servidor.
- Esforço: P — Confiança: confirmada no código

### FRO-14 — Checklist reprovado: a OS automática não recebe a falha nova, ignora OS aguardando peça e a máquina continua "Operacional"
- Severidade: P2
- Tipo: regra de negócio
- Onde: `supabase/migrations/20261217100000_frota_checklist_modelo_e_os_automatica.sql:118-125` (existência só em `'open','in_progress'`; `RETURN NEW` sem atualizar a OS), `:127-138`; `20261216130000_…` (cabeçalho: "o checklist não altera o status da máquina").
- Hoje: havendo OS corretiva de checklist aberta, um novo checklist com outro item crítico reprovado não acrescenta nada à OS (o comentário diz que "a falha repetida entra na OS existente", o código só retorna). Se a OS anterior está "aguardando peças", abre-se uma segunda OS. Item não crítico reprovado não gera nada. A máquina com checklist "Não deve operar" segue `active`: pode ser abastecida e apontada.
- Na fazenda: freio ou direção reprovados são condição de parada. O sistema precisa pelo menos avisar na hora de abastecer/apontar e deixar a decisão de liberar registrada por alguém.
- Correção:
  1. Na função: incluir `'waiting_parts'` na busca; quando existir OS, `UPDATE manutencao_frota SET descricao = descricao || E'\n' || to_char(NEW.data,'DD/MM') || ': ' || <itens críticos>` (sem duplicar texto idêntico).
  2. Itens não críticos reprovados: criar/atualizar uma OS corretiva `open` "Pendências do checklist" por máquina (uma só aberta), com os itens.
  3. Parâmetro por cliente `frota_checklist_bloqueia` (padrão `true`): com `BLOQUEIO`, `maquinas.status = 'broken'` (o gatilho existente devolve a `active` quando a corretiva é concluída). Liberar sem concluir a OS: RPC `frota_liberar_maquina(maquina_id, motivo)` com `can('frota_manutencao','write')`, registrada na auditoria.
  4. `FuelForm` e `UsageLog`: aviso (não bloqueio) quando a máquina escolhida tem checklist `BLOQUEIO` nos últimos 7 dias sem OS concluída depois.
- Critério de aceite: checklist 1 reprova "Freios" → OS aberta e máquina "Quebrada"; checklist 2 reprova "Direção" → a mesma OS ganha a linha "Direção"; concluir a OS devolve a máquina a "Operacional".
- Esforço: M — Confiança: confirmada no código

### FRO-15 — OS: mão de obra em um campo só, parada em dias e um único título por fornecedor
- Severidade: P2
- Tipo: regra de negócio
- Onde: `manutencao_frota` (colunas `custo_mao_obra`, `data_inicio date`, `data_fim`); `20261211150000_…:172-185` (título = peças de fora + mão de obra, um fornecedor); `src/pages/Fleet/components/OSClosingPanel.tsx`; `src/pages/Fleet/components/MaintenanceKPIs.tsx`.
- Hoje: "mão de obra" é um valor em reais. Se for do mecânico da fazenda (folha), o sistema gera conta a pagar para a oficina com esse valor junto. Não há horas trabalhadas, valor/hora nem quem executou. O tempo de reparo é diferença de datas (sem hora). O título é único: peças de uma loja e serviço de outra oficina não se separam; não há parcelas.
- Na fazenda: oficina própria × terceiros é a decisão de custo mais comum; disponibilidade mecânica se mede em horas paradas, não em dias; peça e serviço quase sempre são notas diferentes.
- Correção:
  1. Migration: `manutencao_frota ADD COLUMN mao_obra_propria_horas numeric, ADD COLUMN mao_obra_propria_valor_hora numeric, ADD COLUMN custo_mao_obra_propria numeric GENERATED …, ADD COLUMN parada_inicio timestamptz, ADD COLUMN parada_fim timestamptz, ADD COLUMN mecanico text`. `custo_mao_obra` passa a significar "mão de obra de terceiros"; `custo = estoque + externas + terceiros + própria`.
  2. Título da OS = `custo_pecas_externas + custo_mao_obra` (terceiros); a própria não entra.
  3. Tabela `manutencao_frota_titulos (manutencao_id, conta_pagar_id, descricao)` para permitir mais de um título (peças × serviço) e parcelas (`grupo_parcelas`, `parcela_num` já existem em `contas_pagar`).
  4. `OSClosingPanel`: blocos "Peças e serviços de fora", "Mão de obra de terceiros", "Mão de obra da fazenda (horas × R$/h)", "Máquina parada de … até …".
  5. KPIs: "Horas paradas no mês" e disponibilidade = 1 − horas paradas ÷ horas do período (FRO-19).
- Critério de aceite: OS com R$ 800 de peça de fora, 5 h de mecânico próprio a R$ 40 → custo R$ 1.000, título R$ 800.
- Esforço: M — Confiança: confirmada no código

### FRO-16 — Custo por hora não inclui operador, seguro/licenciamento, pneus, aluguel nem juros do capital
- Severidade: P2
- Tipo: regra de negócio
- Onde: `20261211170000_…` (cabeçalho: "Não inclui operador nem seguro"); `frota_documentos.valor`, `frota_pneus.custo`, `maquinas.propriedade` existem e não entram; `frota_operadores` sem custo.
- Hoje: custo = combustível + OS + depreciação. O valor dos documentos (seguro, licenciamento), o custo dos pneus cadastrados e o salário do operador ficam fora. Máquina "Alugada" não tem onde informar o aluguel.
- Na fazenda: em trator, operador e pneus pesam de 20% a 35% do custo horário; em máquina alugada o aluguel é o próprio custo fixo. Sem eles o preço do serviço a terceiros e a decisão "comprar ou terceirizar" saem errados.
- Correção (depois de FRO-01 e FRO-03):
  1. `frota_operadores ADD COLUMN custo_hora numeric` (salário + encargos ÷ horas/mês, digitado). No apontamento, se houver operador com custo, `custo_operador = uso × custo_hora` em coluna própria.
  2. `maquinas ADD COLUMN aluguel_mensal numeric, ADD COLUMN taxa_juros_aa numeric` (padrão 6% a.a. sobre o valor médio `(valor_compra + residual) ÷ 2`, editável; 0 desliga).
  3. Visão: `custo_fixo_ano = Σ frota_documentos.valor ativos no ano + aluguel × 12 + juros`; `pneus_por_unidade = Σ custo dos pneus EM_USO ÷ vida_util_prevista`. Colunas separadas (`combustivel_un`, `manutencao_un`, `depreciacao_un`, `pneus_un`, `fixos_un`, `operador_un`) e total.
  4. Dica do custo na tela com a decomposição.
- Critério de aceite: máquina com seguro de R$ 6.000/ano e 600 h de uso → R$ 10/h de custo fixo aparece na decomposição.
- Esforço: M — Confiança: confirmada no código

### FRO-17 — Pneus: sem histórico de posição, recapagem é só um status e não há custo por km/hora
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `supabase/migrations/20261216110000_frota_pneus_e_implemento_acoplado.sql` (`frota_pneus`, `vw_frota_pneus`); `src/pages/Fleet/components/Tires.tsx`; `useFleetControls.ts:274-367`.
- Hoje: um registro por pneu, preso a uma máquina (`maquina_id NOT NULL`, inclusive em estoque). Trocar de posição ou de máquina é editar o registro: o rodado anterior se perde. "Recapado" é um status, sem data, custo nem número de recapagens. Não há sulco (mm), pressão, motivo de descarte, custo por km. Não baixa do estoque nem entra no custo da máquina.
- Na fazenda: em caminhão boiadeiro pneu é o segundo custo variável. O controle útil é por número de fogo: onde rodou, quanto rodou em cada vida, quanto custou por km, quando recapar.
- Correção:
  1. `frota_pneus`: `maquina_id` passa a aceitar NULL (em estoque/recapadora); `ADD COLUMN vida integer DEFAULT 1, sulco_mm numeric, sulco_minimo_mm numeric DEFAULT 3, produto_id uuid`.
  2. `frota_pneu_eventos (pneu_id, data, tipo IN ('INSTALACAO','RODIZIO','RETIRADA','RECAPAGEM','DESCARTE','MEDICAO'), maquina_id, posicao, medidor, sulco_mm, custo, observacao)`; RPCs `frota_pneu_movimentar` e `frota_pneu_recapar` (soma o custo, `vida += 1`, zera o rodado da vida).
  3. Visão: `rodado_total` e `rodado_vida` somando os trechos entre INSTALACAO/RODIZIO e RETIRADA; `custo_por_unidade = (custo de compra + recapagens) ÷ rodado_total`.
  4. Tela: ações "Rodízio", "Retirar", "Enviar para recapagem", "Medir sulco"; aviso quando `sulco_mm <= sulco_minimo_mm`.
- Critério de aceite: pneu instalado a 100.000 km, rodízio a 130.000 km, retirado a 160.000 km → rodado 60.000 km com os dois trechos no histórico; recapagem de R$ 900 sobe o custo total e abre a vida 2.
- Esforço: G — Confiança: confirmada no código

### FRO-18 — Documentos: sem anexo, sem renovação assistida, valor não vai ao Financeiro e CNH vencida só avisa
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `supabase/migrations/20261216100000_frota_documentos_e_vencimentos.sql` (tipos `LICENCIAMENTO, SEGURO, TACOGRAFO, GARANTIA, OUTRO`); `src/pages/Fleet/components/Documents.tsx`; `src/components/Forms/FuelForm.tsx:574-590` e `UsageLog.tsx` (aviso de CNH por toast).
- Hoje: cadastro de validade com avisos (30 dias). Não guarda o arquivo (CRLV, apólice), não tem "renovar" (cria o novo e arquiva o antigo), o valor do documento não gera conta a pagar nem entra no custo (FRO-16). Tipos fixos: faltam IPVA, RNTRC/ANTT, laudo de inspeção, curso/treinamento do operador (NR-31), exame toxicológico (categorias C, D, E). CNH vencida gera aviso; o apontamento e o abastecimento são gravados do mesmo jeito.
- Na fazenda: caminhão com tacógrafo vencido ou motorista com CNH/toxicológico vencido é autuação e problema de seguro em caso de sinistro. O documento precisa estar no celular na hora da fiscalização.
- Correção:
  1. `frota_documentos ADD COLUMN arquivo_path text, ADD COLUMN operador_id uuid REFERENCES frota_operadores(id), ADD COLUMN substitui_id uuid`; `maquina_id` aceita NULL quando `operador_id` vem. Ampliar o CHECK: `+ 'IPVA','RNTRC','INSPECAO','TREINAMENTO','TOXICOLOGICO'`.
  2. Bucket privado `frota-documentos/<tenant_id>/…` com policy por tenant; upload no formulário; botão "Abrir".
  3. Ação "Renovar": abre o formulário copiando tipo/emissor, grava o novo com `substitui_id` e arquiva o anterior na mesma transação.
  4. Caixa "Gerar conta a pagar" (fornecedor, vencimento) reutilizando `fn_frota_titulo_grava` (FRO-06).
  5. Parâmetro por cliente `frota_bloqueia_cnh_vencida` (padrão `false`): quando ligado, frete e apontamento de máquina em km com operador de CNH vencida são recusados no servidor.
- Critério de aceite: renovar um seguro cria o novo, arquiva o antigo e some o aviso; o PDF anexado abre só para usuários do mesmo cliente.
- Esforço: M — Confiança: confirmada no código

### FRO-19 — Indicadores calculados sobre a página carregada e sem período; MTBF inflado; exportações parciais
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Fleet/FleetManagement.tsx:131,333-443` (KPIs com `machines` = página de 20), `:314-329` (todos os abastecimentos, sem período, sujeitos ao teto de linhas da API), `:607-631` (exporta a página); `src/pages/Fleet/hooks/useMaintenanceData.ts:23` + `components/MaintenanceKPIs.tsx:57-110` (KPIs da página); `supabase/migrations/20261211120000_…:405-432` (`calculate_fleet_kpis`: custos de todo o histórico; MTBF = Σ horímetro atual ÷ nº de corretivas); `src/pages/Fleet/components/FreightReport.tsx` + `useFreights.ts:114` (relatório sobre os 500 fretes mais recentes; "custo por km/h" soma km com horas; custo por cabeça divide também o custo de fretes sem cabeças informadas).
- Hoje: com mais de 20 máquinas, "Frota cadastrada", "Paradas" e "Disponibilidade" mostram só a página. "Custo Manutenção" e "% corretivas" idem. O MTBF usa o horímetro inteiro da máquina (inclusive as horas de antes de entrar no sistema) dividido pelas corretivas lançadas desde a implantação. Nenhum cartão tem período.
- Na fazenda: o gestor lê o cartão como o mês ou a safra. Número de todo o histórico não serve para decidir, e número da página é simplesmente errado.
- Correção:
  1. RPC `frota_indicadores(p_tenant, p_fazenda, p_de, p_ate)` devolvendo: total/baixadas/paradas (frota inteira), combustível e oficina **do período**, horas paradas do período (FRO-15), disponibilidade = 1 − horas paradas ÷ (máquinas úteis × horas do período), MTBF = horas trabalhadas no período (diferença de leituras) ÷ corretivas do período (NULL sem corretiva), MTTR = média de horas de reparo.
  2. Seletor de período (mês atual, 30/90 dias, safra, personalizado) no painel, em Máquinas e em Manutenções; os cartões leem a RPC, não a lista.
  3. Exportações: buscar todas as linhas do filtro (laço de `range` de 1.000 em 1.000) antes de exportar; avisar o total.
  4. `FreightReport`: buscar pelo período no servidor; separar "R$/km" (máquinas em km) de "R$/h"; custo por cabeça só com fretes que têm cabeças.
- Critério de aceite: 45 máquinas cadastradas → cartão mostra 45 em qualquer página; exportar gera 45 linhas; mudar o período muda custo e MTBF.
- Esforço: M — Confiança: confirmada no código

### FRO-20 — Multi-fazenda: na Visão Global o abastecimento não salva e não avisa; máquina de outra fazenda não aparece na bomba
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Fleet/FuelManagement.tsx:430-435` (`if (!activeFarm) return;`), `:386` (`fazenda_id: activeFarm?.id`); `src/components/Forms/FuelForm.tsx:111-113,128-133` (máquinas e tanques filtrados pela fazenda ativa).
- Hoje: em Visão Global o botão "Novo registro" abre o formulário, o usuário preenche e, ao salvar, nada acontece (retorno silencioso; vale também para a edição). Com fazenda selecionada, só aparecem as máquinas dessa fazenda; o abastecimento é gravado na fazenda ativa, não na da máquina.
- Na fazenda: grupo com duas fazendas e uma bomba — o caminhão da fazenda B abastece na bomba da A toda semana.
- Correção: (a) em Visão Global, pedir a fazenda (do tanque, se interno) no formulário em vez de abortar; nunca retornar sem mensagem; (b) lista de máquinas: todas as não baixadas do cliente, com a fazenda no rótulo, as da fazenda ativa primeiro; (c) `fazenda_id` do abastecimento = fazenda da máquina (centro de custo); a baixa de estoque continua na fazenda do tanque (a RPC já grava a movimentação com o depósito escolhido — passar `fazenda_id` do depósito para a movimentação).
- Critério de aceite: em Visão Global, salvar um abastecimento grava e fecha o formulário; máquina da fazenda B abastecida no tanque da A aparece no custo da B e baixa o estoque da A.
- Esforço: P — Confiança: confirmada no código

### FRO-21 — Operador no celular: abastecer e apontar exigem formulário de escritório
- Severidade: P2
- Tipo: usabilidade
- Onde: `src/components/Forms/FuelForm.tsx` (painel `xlarge`, 2 etapas, carrinho de itens com depósito/lote); `src/pages/Fleet/FleetManagement.tsx:911-960` (8 abas dentro de "Máquinas & Equipamentos"); `src/routes/FrotaRoutes.tsx` (não há rota de campo).
- Hoje: para abastecer na bomba o operador abre Abastecimentos → Novo registro → etapa 1 (origem, máquina, medidor, data, tanque cheio, responsável) → etapa 2 (carrinho: produto, depósito, quantidade) → salvar. Checklist e apontamento ficam escondidos como abas da tela de cadastro de máquinas. Rótulos como "Intelligence Hub", "Consumo Energético", "Log de Abastecimento", "KPI Autonomia".
- Na fazenda: frentista e tratorista usam o celular com a mão suja, sem sinal, em 30 segundos. Precisam de três botões grandes e do último valor já preenchido.
- Correção:
  1. Rota `/frota/campo` (guardas `frota`), tela única com três botões: "Abastecer", "Checklist", "Apontar horas", mais "Pendências do aparelho" (FRO-09).
  2. "Abastecer": máquina (busca ou leitura de QR — FRO-25), litros (teclado numérico), horímetro/km (mostra a última leitura), "Encheu o tanque?" (sim/não). Tanque e produto vêm de um padrão por aparelho (`localStorage`: último tanque usado e o combustível da máquina). Responsável = operador vinculado ao usuário logado (`frota_operadores.profile_id`, coluna nova). Um toque em "Salvar".
  3. "Apontar horas": máquina, atividade (botões das 6 mais usadas), horímetro inicial/final ou horas, lote/pasto opcional.
  4. Fila offline nas três ações; listas (máquinas, tanques, operadores, modelos) guardadas em `localStorage` a cada carga bem-sucedida para abrir sem sinal.
  5. Renomear: "Intelligence Hub" → "Painel da frota"; "Log de Abastecimento" → "Abastecimentos"; "Consumo Energético" → "Litros abastecidos"; "KPI Autonomia" → "Consumo por máquina".
- Critério de aceite: com a tela aberta no celular (375 px) e sem rede, abastecer leva no máximo 5 toques depois de escolher a máquina e o registro aparece em "Pendências".
- Esforço: G — Confiança: confirmada no código (comportamento sem sinal na abertura a frio precisa de teste em aparelho)

### FRO-22 — Tipo de máquina é texto livre, mas várias regras dependem do nome exato
- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/components/Forms/MachineForm.tsx:214-231,405-416` (categoria criável, grava em `maquinas.tipo`), `:89-94` (chassi obrigatório para toda máquina de horas, inclusive implemento); `src/pages/Fleet/FleetManagement.tsx:884` (filtro fixo: Trator, Caminhão, Implemento, Picape, Máquina); `20261216110000_…:148,170` (`tipo = 'Implemento'`); `useFleetControls.ts:44-45,586-612` (checklist por `'Implemento'`, `'Caminhão'`, `'Picape'`).
- Hoje: o usuário cria a categoria que quiser ("Implementos", "Grade aradora", "Moto"). O servidor só reconhece implemento quando o texto é exatamente `Implemento`; o checklist só acrescenta "Documentos a bordo" para `Caminhão`/`Picape`; o filtro da lista não mostra as categorias criadas. Não há classe padrão para utilitário e moto. Implemento é obrigado a escolher "horas" e a informar chassi.
- Na fazenda: a classe (trator, colhedora, implemento, caminhão, utilitário, moto, outros) define medidor, se abastece, checklist e vida útil. O nome que o cliente dá ("MF 4292 traçado") é outra coisa.
- Correção:
  1. `maquinas ADD COLUMN classe text NOT NULL DEFAULT 'OUTRO' CHECK (classe IN ('TRATOR','COLHEDORA','MAQUINA_PESADA','IMPLEMENTO','CAMINHAO','UTILITARIO','MOTO','OUTRO'))`; backfill por semelhança do `tipo` atual (lista no script; o que não casar fica `OUTRO`).
  2. Trocar todas as comparações `tipo = 'Implemento'` por `classe = 'IMPLEMENTO'` (2 gatilhos, `useMaquinasOpcoes`, `FuelForm.tsx:461`), e o checklist/modelo por classe.
  3. `MachineForm`: campo "Classe" (obrigatório, lista fixa) + "Categoria" livre como hoje. Classe define o medidor sugerido (caminhão/utilitário/moto → km; implemento → "sem medidor próprio", horas vindas do apontamento — FRO-12) e dispensa chassi para implemento.
  4. Filtro da lista por classe.
- Critério de aceite: cadastrar "Grade 28 discos" com classe Implemento e categoria "Grades" sem chassi → aparece em "Implemento acoplado" e não aparece na lista de abastecimento.
- Esforço: M — Confiança: confirmada no código

### FRO-23 — Itens decorativos e acabamento
- Severidade: P3
- Tipo: defeito
- Onde e correção (cada linha é um ajuste independente):
  1. `src/components/Forms/MachineForm.tsx:861-903` — seção "Integração & Telemetria" com provedores (Solis, John Deere Operations Center, Trimble, API customizada). Não existe integração; grava `telemetry_provider/telemetry_id` e nada lê. **Remover a seção** (e os dois campos de `camposEdicaoMaquina`, `manutencaoFrota.ts:333-334`) até existir integração (FRO-25).
  2. `MachineForm.tsx:844-854` — "Data Próx. Revisão" é gravada (`data_proxima_revisao`) e nenhuma tela ou visão lê. Remover o campo; a data do plano preventivo (por tempo) cumpre o papel.
  3. `src/pages/Fleet/components/FleetFilterModal.tsx:191-205` + `FleetManagement.tsx:192-199` — filtro "uso máximo" não entra na consulta. Aplicar (`.lte` no medidor da unidade) ou remover.
  4. `FleetManagement.tsx:176-179,531-569,1600-1605` — `MaintenanceForm` e `maintenanceMutation` sem botão que os abra; o estado é persistido e, se estiver `true` no navegador, abre um formulário que grava fora da RPC (sem peças). Apagar o bloco.
  5. `MachineForm.tsx:562-568` — "Arla 32" como combustível da máquina. Remover (é aditivo — FRO-11).
  6. `MachineForm.tsx:214-231` — criar categoria mostra "criada com sucesso" sem conferir `error` do insert. Conferir e mostrar a falha.
  7. `FleetManagement.tsx:678-680` — "Rastreabilidade completa" mostra 10 eventos. Paginar ou trocar o subtítulo e acrescentar "ver tudo".
  8. `FuelManagement.tsx:1114,1159-1171` — selo "GARGALO" para as duas máquinas que mais gastaram acima de R$ 5.000 (valor fixo). Trocar por "Maior gasto" e ordenar por desvio de consumo (FRO-02).
  9. `FuelManagement.tsx:506-518`, `FleetManagement.tsx:593-605` — confirmações genéricas ("Deseja excluir este ativo?"). Dizer o que acontece: "O combustível volta ao tanque e a conta a pagar em aberto é excluída."
  10. `FleetManagement.tsx:233-237` — a busca monta o filtro `or()` com o texto cru; vírgula ou parêntese quebra a consulta. Usar o mesmo saneamento de `useMaintenanceData.ts:52-56`.
  11. Peças da OS saem com `CURRENT_DATE` (UTC) — `20261211140000_…:158`; depois das 21 h de Brasília a saída cai no dia seguinte. Usar `(timezone('America/Sao_Paulo', now()))::date` em conjunto com o estorno do Estoque (mudar os dois juntos).
- Critério de aceite: nenhuma das telas acima exibe campo que não grava ou não é lido; busca por "trator, 4x4" não dá erro.
- Esforço: P — Confiança: confirmada no código

### FRO-24 — SaaS: sem limite por plano, RPC de indicadores sem checagem de permissão e fretes mexendo no Financeiro só com permissão de Frota
- Severidade: P2
- Tipo: SaaS
- Onde: `calculate_fleet_kpis` e `get_fleet_fuel_kpis` (só conferem o tenant — conferido no banco); `frota_frete_salvar` (`fn_pode_modulo('frota','write')` cria conta a pagar **e** a receber); `src/utils/planModules.ts` (plano liga/desliga módulo, não há quantidade); `FrotaRoutes.tsx` (fretes, bomba, documentos sob a permissão genérica `frota`).
- Hoje: qualquer usuário autenticado do cliente chama as duas RPCs e lê custo de combustível e oficina mesmo sem acesso à Frota. Quem tem `frota:write` gera conta a receber (prestação a terceiros). Não há teto de máquinas, operadores ou aparelhos por plano. O isolamento por cliente está correto (RLS por `tenant_id`, visões `security_invoker`).
- Na fazenda / no negócio: o plano de entrada costuma limitar ativos; custo é dado sensível; faturar serviço a terceiros é ato do financeiro.
- Correção: (a) nas duas RPCs, `IF auth.uid() IS NOT NULL AND NOT fn_pode_modulo('frota','read') THEN RAISE …`; (b) permissões novas `frota_fretes` e `frota_bomba` (subitens, com queda para `frota` como o `can()` já faz), e exigir `fn_pode_modulo('financeiro','write')` para o frete PRESTACAO gerar conta a receber — ou manter a decisão já tomada para OS/posto e registrar a decisão no cabeçalho da função; (c) `saas_plans.limites jsonb` (`{"maquinas": 15}`) + gatilho BEFORE INSERT em `maquinas` contando as não baixadas ("Seu plano permite N máquinas ativas"); tela de planos mostra o uso.
- Critério de aceite: usuário com perfil só de Bovinocultura recebe erro ao chamar `calculate_fleet_kpis`; plano com limite 3 recusa a 4ª máquina com a mensagem.
- Esforço: M — Confiança: confirmada no código

### FRO-25 — Lacunas frente a um ERP agro atual (em ordem de valor para a venda)
- Severidade: P2
- Tipo: lacuna funcional
- Onde: módulo inteiro (não existe hoje).
- Hoje / Na fazenda / Correção, por item:
  1. **QR code da máquina** — etiqueta com `maquinas.id`; a tela de campo (FRO-21) abre a câmera e já escolhe a máquina. Esforço P.
  2. **Recebimento de diesel** — entrada no tanque com litros da nota × litros medidos (régua antes/depois), densidade/temperatura opcionais, diferença registrada; hoje a entrada é só a nota de compra do Estoque. Esforço M.
  3. **Comboio / tanque móvel** — depósito do tipo "Comboio": transferência tanque → comboio e abastecimento a partir do comboio (já funciona como depósito; falta o tipo, o fechamento próprio e o medidor do comboio). Esforço P.
  4. **Lubrificantes por compartimento** — motor, transmissão, hidráulico, diferencial: reposição entre trocas (L) como indicador de desgaste. Esforço M.
  5. **Ordem de serviço agrícola (planejado × realizado)** — planejar operação (talhão/pasto, máquina, implemento, horas e diesel previstos) e comparar com o apontamento. Esforço G.
  6. **Multas, sinistros e garantia** — ocorrência por máquina/motorista, com valor e conta a pagar; garantia em vigor avisa ao abrir OS corretiva ("peça em garantia até dd/mm"). Esforço M.
  7. **Telemetria** — importar horímetro/posição por arquivo (CSV) ou API de rastreador; só depois recolocar os campos removidos em FRO-23. Esforço G.
  8. **Comprar × terceirizar e hora de troca** — relatório por máquina: custo/h dos últimos 12 meses × preço de mercado da hora-máquina (digitado) e custo de manutenção acumulado ÷ valor de revenda. Esforço M.
- Critério de aceite: definido item a item quando entrar no plano.
- Esforço: G (conjunto) — Confiança: confirmada no código (ausência)

---

## Achados — Mercado

### MER-01 — Cotações vêm de raspagem do widget do CEPEA, sem contrato para revenda em SaaS
- Severidade: P1
- Tipo: SaaS
- Onde: `supabase/functions/cepea-widget-scraper/index.ts:9-14,35-38,50` (GET em `cepea.org.br/br/widgetproduto.js.php`, User-Agent `TauzeBot/1.0`, leitura das células por expressão regular); agendamentos `cepea-diario`, `cepea-retry-noite`, `cepea-retry-madrugada` (conferidos no banco, ativos); `market_quotes` com 2.674 pontos por indicador desde 2016 (conferido no banco); não há coluna de fonte nem tela de termos.
- Hoje: a plataforma copia diariamente quatro indicadores do widget público, guarda a série histórica e a exibe a todos os clientes pagantes como parte do produto, com gráficos, alertas e exportação em CSV/XLSX/PDF.
- Na fazenda / no negócio: o widget é oferecido para ser **embutido** em sites, com a marca do CEPEA. Copiar o dado, armazenar a série e redistribuir dentro de um produto pago é outro uso; indicadores de preço costumam exigir licença para redistribuição comercial. Risco: notificação, bloqueio do robô (o módulo para no mesmo dia) e passivo. Tecnicamente a leitura também é frágil: qualquer mudança no HTML do widget quebra a coleta. **Este ponto precisa de parecer jurídico e de contato com o CEPEA antes de vender o módulo**; o que está confirmado aqui é o mecanismo, não a conclusão legal.
- Correção (em ordem; as três primeiras não dependem do contrato):
  1. `market_quotes ADD COLUMN fonte text NOT NULL DEFAULT 'CEPEA_WIDGET'`, `ADD COLUMN tenant_id uuid NULL` (cotação própria do cliente) e ajustar a chave única para `(indicator, date, COALESCE(tenant_id, '000…'))`.
  2. Chave de plataforma `mercado_fonte_cepea` (tabela de configuração global, só `SAAS_ADMIN`): `LICENCIADO | WIDGET_EMBUTIDO | DESLIGADO`. Em `WIDGET_EMBUTIDO`, as telas mostram o widget oficial (iframe/script do CEPEA) para a cotação do dia e o sistema trabalha com as cotações **digitadas pelo cliente** (item 3) para gráficos, alertas e exportação; em `DESLIGADO`, só as do cliente.
  3. Tela "Minhas cotações" (em `/mercado/indicadores`): o cliente lança o preço do dia por indicador e praça (grava `market_quotes` com `tenant_id` e `fonte = 'MANUAL'`). É também a base de MER-02.
  4. Rodapé fixo em todas as telas e exportações do Mercado: "Fonte: CEPEA/ESALQ-USP. Indicador de dd/mm/aaaa." (hoje a fonte aparece só nos rótulos).
  5. Com contrato: trocar a raspagem pela entrega que o contrato definir (arquivo/API) e registrar número e validade da licença na configuração.
  6. A série histórica já carregada deve ser tratada no mesmo parecer (manter, restringir ou apagar).
- Critério de aceite: com a chave em `DESLIGADO`, nenhuma tela mostra dado com `fonte = 'CEPEA_WIDGET'` e o agendamento não chama o CEPEA; com cotações manuais do cliente, gráficos e alertas funcionam.
- Esforço: M (técnico) — Confiança: mecanismo confirmado no código e no banco; enquadramento legal é suspeita a validar

### MER-02 — Só existe o indicador de São Paulo, usado como se fosse o preço da praça do cliente
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/lib/marketIndicators.ts:15-35` (quatro indicadores: boi gordo CEPEA, bezerro MS, bezerro SP, milho); `market_alerts_indicador_valido` (CHECK com os mesmos quatro); usos como preço do cliente em `PontoEquilibrioPanel.tsx:34-35,126`, `MarketOfertas.tsx:59,162-163`, `MarketB3Calculator.tsx:41-42,73`.
- Hoje: o indicador do boi gordo CEPEA/B3 (referência do estado de São Paulo, à vista) é o único preço de boi do sistema. O ponto de equilíbrio, a comparação com ofertas e a base da calculadora usam esse número direto.
- Na fazenda: quem vende em Mato Grosso, Pará, Rondônia ou Tocantins recebe a arroba com diferencial (base) negativo frente a São Paulo, que varia ao longo do ano e não é pequeno. Margem calculada com o preço de SP é margem que não existe. A "base" que interessa ao hedge é praça do produtor − futuro, não SP − futuro.
- Correção:
  1. `fazendas ADD COLUMN praca_uf char(2), ADD COLUMN praca_nome text, ADD COLUMN base_boi_gordo numeric` (R$/@, pode ser negativo; diferencial da praça frente ao indicador).
  2. Função `fn_preco_boi_praca(p_tenant, p_fazenda)` → `{ valor, data, origem }`, na ordem: (a) cotação manual do cliente para a praça nos últimos 5 dias (MER-01, item 3); (b) média das ofertas vigentes de boi gordo da praça, trazidas a valor à vista (MER-11); (c) indicador + `base_boi_gordo`; (d) indicador puro, com `origem = 'INDICADOR_SP_SEM_BASE'`.
  3. `PontoEquilibrioPanel`, `MarketOfertas` e a calculadora passam a usar a função e a mostrar a origem ("Preço da sua praça: R$ X — indicador SP R$ Y com base −R$ Z"). Quando a origem for (d), aviso amarelo: "Sem base da praça cadastrada: a margem considera o preço de São Paulo."
  4. Calculadora: "Base da praça = preço da praça − futuro" e, ao lado, "Base SP = indicador − futuro".
  5. Sugerir a base: média de `(preço de venda do cliente em @ de carcaça − indicador do dia)` dos romaneios dos últimos 12 meses (o componente `ComparativoCepea` já calcula essa diferença por venda).
- Critério de aceite: fazenda com base −18,00 → o ponto de equilíbrio mostra a arroba R$ 18 abaixo do indicador e a margem cai na mesma medida; sem base, aparece o aviso.
- Esforço: M — Confiança: confirmada no código

### MER-03 — Ponto de equilíbrio compara o custo do rebanho inteiro com a arroba do boi gordo, sem lote e sem despesas de venda
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/pages/Market/components/PontoEquilibrioPanel.tsx:43-66,114-126,180-199`; `src/lib/pontoEquilibrio.ts:38-52`; RPC `get_dashboard_custeio` (definição conferida no banco: todos os animais `ATIVO`/`QUARENTENA` da fazenda; custo = compra + nutrição + sanidade + maquinário + frete; `p_custo_fixo_dia` existe e a tela não envia).
- Hoje: `custo por @ = custo acumulado de todos os animais com custo ÷ (peso atual × rendimento ÷ 15)`, rotulado "Custo por @ produzida". Entram matrizes, bezerros, touros e bois, juntos. A comparação é com o indicador do boi gordo de SP. Não há seletor de lote ou categoria. Não entram mão de obra, arrendamento, depreciação nem as despesas da venda (contribuição sobre a comercialização, frete, comissão). O peso é o da última pesagem, sem data.
- Na fazenda: ponto de equilíbrio se calcula por lote de terminação (ou de recria), que é o que vai ser vendido. Somar vaca de cria com boi de cocho dá um número sem uso. O termo também está errado: custo acumulado ÷ arrobas em estoque é "preço de equilíbrio da arroba" (quanto precisa vender para empatar), não "custo da arroba produzida" (custo do período ÷ arrobas ganhas). E quem vende a R$ 300 recebe menos que R$ 300.
- Correção:
  1. `get_dashboard_custeio`: novo parâmetro `p_lote_id uuid DEFAULT NULL` (filtra `a.lote_id`), e devolver também `peso_medio`, `data_peso_mais_antiga`, `custo_compra`, `custo_operacional` (tudo menos compra) e `arrobas_ganhas` (Σ (peso atual − peso inicial) × rendimento ÷ 15).
  2. Painel: seletor "Lote" (lotes ativos da fazenda; padrão = lote com maior peso médio) e opção "Fazenda inteira" com aviso "inclui todas as categorias".
  3. Dois números, com nome certo: **"Preço de equilíbrio"** = custo total ÷ arrobas atuais; **"Custo da @ produzida"** = custo operacional ÷ arrobas ganhas (mostrar "—" se arrobas ganhas ≤ 0).
  4. Receita líquida por arroba = preço da praça (MER-02) × (1 − `despesa_venda_pct`/100) − `frete_venda_por_arroba`. `despesa_venda_pct`: ler da configuração fiscal do cliente (a retenção sobre a comercialização já é parametrizada em Compras/Vendas); sem configuração, 1,5% editável no painel. `frete_venda_por_arroba`: média dos fretes de VENDA dos últimos 12 meses ÷ arrobas vendidas, editável.
  5. Campo "Custo fixo por cabeça/dia (R$)" enviado em `p_custo_fixo_dia` (padrão 0, com texto "mão de obra, arrendamento, estrutura").
  6. Mostrar "pesos de dd/mm" e aviso quando a pesagem mais antiga do lote tiver mais de 60 dias.
- Critério de aceite: lote com 100 bois, custo total R$ 520.000, peso médio 540 kg, rendimento 52% → arrobas 1.872, preço de equilíbrio R$ 277,78; com arroba da praça a R$ 300 e 1,5% de despesa → receita líquida R$ 295,50 e margem R$ 17,72/@. Trocar para "Fazenda inteira" muda o número e mostra o aviso.
- Esforço: M — Confiança: confirmada no código e no banco

### MER-04 — Calculadora da B3: hedge vira contrato de venda; faltam vencimento, margem, ajuste e custo
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/pages/Market/MarketB3Calculator.tsx:22-23,73-86,196-218`; `src/pages/Sales/Contracts.tsx:307-334` (pré-preenche um contrato `tipo: 'Venda de Gado (Futuro)'`, `status: 'active'`, `numero_contrato: HEDGE-<ticker>`).
- Hoje: a tela é honesta — o preço do futuro é digitado e aparece "Informado por você". O que ela calcula: base = físico (CEPEA) − futuro; contratos = `floor(arrobas ÷ 330)`. O botão "Registrar contrato de hedge" abre um **contrato de venda** pré-preenchido; ao salvar, a posição na bolsa passa a ser uma venda física vigente na carteira de Vendas (quantidade em @, preço, valor total).
- Na fazenda: travar preço na B3 não é vender boi. A posição tem vencimento, lado (vendido), número de contratos, corretora, margem depositada, ajuste diário (que entra e sai do caixa) e custos; o resultado do hedge soma-se ao da venda física, que acontece depois, com outro comprador. Misturar os dois infla a carteira de vendas e esconde o risco de caixa do ajuste. O tamanho do contrato (330 @) está certo.
- Correção:
  1. Tabela `hedge_posicoes (tenant_id, fazenda_id, ativo 'BGI'|'CCM', ticker, vencimento date, lado 'VENDIDO'|'COMPRADO', contratos int, arrobas_por_contrato int, preco_entrada numeric, data_entrada, corretora text, margem_depositada numeric, custo_operacao numeric, lote_id uuid NULL, status 'ABERTA'|'ENCERRADA', preco_saida, data_saida)` e `hedge_ajustes (posicao_id, data, preco_ajuste, valor)`; RLS por tenant e permissão `vendas`/`mercado` write.
  2. O botão passa a abrir "Registrar posição na B3" (formulário próprio, na calculadora ou em Vendas › Hedge) em vez do contrato de venda. Remover o caminho `createHedge` de `Contracts.tsx:307-334`.
  3. Calculadora: campos "Vencimento", "Corretagem + taxas por contrato (R$)", "Margem exigida por contrato (R$)" — digitados, sem valor padrão (mudam e são da corretora). Saídas: contratos para cobrir X% (seletor 50/70/100%, arredondando para baixo e mostrando as arrobas descobertas), margem total a depositar, preço travado líquido = futuro + base esperada da praça (MER-02) − custos ÷ arrobas.
  4. Tabela de cenários (−10%, −5%, 0, +5%, +10% no preço): resultado no físico, ajuste acumulado na bolsa e resultado líquido por arroba. A conta já existe em `HedgeSimulationModal.tsx:66-105` — extrair para `src/lib/hedge.ts` e reutilizar.
  5. Lançar o ajuste do dia (manual) na posição; saldo de ajustes aparece no painel de Vendas como "Caixa de ajuste da B3".
  6. Rodapé: "Simulação. Não é recomendação de investimento. Preços da B3 informados por você."
- Critério de aceite: 1.500 @ a proteger, 100% → 4 contratos (1.320 @), 180 @ descobertas; registrar a posição não cria linha em contratos de venda; a carteira de Vendas não muda.
- Esforço: G — Confiança: confirmada no código

### MER-05 — Coleta grava "sucesso" sem ter trazido a cotação do dia; dado velho só é avisado depois de 5–6 dias
- Severidade: P1
- Tipo: defeito
- Onde: `supabase/functions/cepea-widget-scraper/index.ts:26-28,63-82,124-141,196-198`; `src/lib/marketIndicators.ts:143-150` (`LIMITE_COTACAO_VELHA_DIAS = 5`), `:81-113` (tolerância de 6 dias); `src/pages/Market/components/MarketDataNotice.tsx:28-56`.
- Hoje: a função aceita a data que o widget devolver e conta como `ok`. Conferido no banco: a execução de 08/12/2026 21:00 UTC registrou `success`, 4 indicadores, e a cotação mais recente de todos os indicadores continuava 07/12/2026. "Hoje" é calculado em UTC (`todayISO`), então a repescagem das 02:00 UTC procura a data do dia seguinte. Não há calendário de dias úteis. O aviso vermelho só aparece quando o status é `error`/`partial`; o de dado velho, depois de 5 dias (cartões) ou 6 (lacunas).
- Na fazenda: na sexta à tarde o usuário vê "Última cotação" de quinta sem nenhum sinal de que a de sexta não entrou, e o alerta de preço não dispara. Dado de ontem apresentado como o de hoje é o caso que não pode acontecer.
- Correção:
  1. Na função: `hojeSP = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Sao_Paulo' }).format(new Date())`. `diaUtilEsperado` = hoje se for dia útil e já passou das 18h30 de Brasília, senão o dia útil anterior (segunda a sexta menos a tabela `market_feriados(date)` — carregar os feriados nacionais do ano e permitir cadastro).
  2. Para cada indicador: se `date < diaUtilEsperado` → `details[ind] = { status: 'stale', date }` e conta em `indicators_stale` (coluna nova em `market_import_logs`); status final `stale` quando nenhum indicador veio com a data esperada, `partial` quando só alguns.
  3. A repescagem (`retry_only_missing`) busca os que não têm linha em `diaUtilEsperado`, não em "hoje UTC".
  4. `market_ultima_coleta()` devolve também `data_mais_recente` por indicador e `dia_util_esperado`.
  5. `MarketDataNotice`: aviso âmbar sempre que `data_mais_recente < dia_util_esperado`: "Cotação de dd/mm (a de dd/mm ainda não foi publicada/coletada)". `LIMITE_COTACAO_VELHA_DIAS` passa a ser 0 dias úteis de atraso para o aviso e continua 5 para o texto "desatualizada".
  6. Cartão "Última cotação": título vira "Cotação de dd/mm" (a data no título, não só no subtítulo).
  7. Alerta operacional para o `SAAS_ADMIN` (e-mail/notificação) quando houver 2 execuções seguidas `stale`/`error`.
- Critério de aceite: simular o widget devolvendo a data de ontem às 19h → log `stale`, tela mostra o aviso âmbar com as duas datas; às 02:00 UTC a repescagem busca o dia útil certo.
- Esforço: M — Confiança: confirmada no código e no banco

### MER-06 — Buraco de 70 dias na série (25/09 a 04/12/2026) e gráficos que escondem a lacuna
- Severidade: P1
- Tipo: defeito
- Onde: `market_quotes` (conferido no banco: nos quatro indicadores a cotação seguinte a 25/09/2026 é 04/12/2026); `src/pages/Market/MarketIntelligenceDashboard.tsx:377-384` e `MarketAdvancedAnalytics.tsx:713-720` (eixo X por ponto, `dataKey="displayDate"`); `MarketSeasonality.tsx:549` (`connectNulls`); `MarketAdvancedAnalytics.tsx:190-225` (médias e Bollinger por número de pontos); `RelacaoTrocaPanel.tsx` e `resumoRelacao` (média de "12 meses" sem os 70 dias).
- Hoje: existe o aviso de lacuna (`MarketDataNotice`), o que é bom. Mas nos gráficos o dia 25/09 fica colado no dia 04/12, como se fossem consecutivos; na sazonalidade a linha de 2026 atravessa outubro e novembro em reta; a "média de 30 dias" de dezembro é feita com pontos de agosto e setembro; a volatilidade anualizada trata o salto de 70 dias como um retorno diário.
- Na fazenda: outubro–novembro é a entressafra, o período de preço mais alto do ano. A reta no gráfico é um preço que ninguém coletou; a média móvel e a posição na faixa de 12 meses ficam distorcidas exatamente quando o pecuarista decide a venda.
- Correção:
  1. Preencher a série: o importador `scripts/importar-cotacoes.cjs` já existe (simulação e `--apply`); depende da planilha do período (pendência do dono) e do parecer de MER-01.
  2. Gráficos de linha/área: trocar o eixo para tempo real (`XAxis type="number" dataKey="ts" scale="time" domain={['dataMin','dataMax']}` com `ts = Date.parse(date)`) e inserir um ponto `value: null` no início de cada lacuna maior que 6 dias (usar `acharLacunas`) para a linha **quebrar**; `connectNulls={false}`. Na sazonalidade, manter `connectNulls` só para vãos de até 6 dias (preencher os nulos curtos antes de entregar ao gráfico e deixar nulos os longos).
  3. Sombrear a lacuna (`ReferenceArea`) com o rótulo "sem coleta".
  4. Médias móveis, Bollinger e volatilidade: calcular por janela de **dias corridos** (7 e 30 dias) e devolver `null` quando a janela tiver menos de 60% dos dias úteis esperados; retornos que atravessam lacuna maior que 6 dias ficam fora da volatilidade.
  5. `resumoRelacao`: devolver `diasCobertos` e a tela mostrar "média de N dias com cotação nos últimos 12 meses".
- Critério de aceite: no período 6M do boi gordo, a linha se interrompe em 25/09 e recomeça em 04/12 com a faixa sombreada; a média de 30 dias não aparece nos primeiros dias de dezembro.
- Esforço: M — Confiança: confirmada no código e no banco

### MER-07 — "Motor histórico": rebanho e caixa sempre vazios por coluna inexistente; lotação e estoque são o valor de hoje repetido em datas passadas
- Severidade: P1
- Tipo: defeito
- Onde: `src/lib/tauze_historical_engine.ts:33-58` (`animais.data_saida`), `:61-101` (`valor_pago`, `data_pagamento` e `status = 'PAGO'` em `contas_receber`), `:171-202` (lotação), `:204-231` (estoque); consumidor `src/pages/Dashboard/ExecutiveDashboard.tsx:229-257`.
- Hoje (colunas conferidas no banco): `animais` não tem `data_saida` (tem `baixa_data`) → a consulta dá erro e o gráfico do rebanho cai sempre em "Sem Histórico". `contas_pagar`/`contas_receber` não têm `valor_pago` (têm `valor_baixado`); `contas_receber` não tem `data_pagamento` (tem `data_recebimento`) e seu status de quitação é `RECEBIDO` → o erro é engolido (`const { data } = await q`) e o gráfico de caixa fica sempre vazio. Lotação e estoque calculam o valor **atual** e o repetem em 15 pontos com rótulos de datas passadas ("1,20 UA/ha em 12/11"). A lotação é cabeças ÷ hectare, rotulada como UA/ha, e ignora a fazenda selecionada. O rebanho usa `created_at` (data de digitação) como data de entrada.
- Na fazenda: o comentário do arquivo diz "nunca usa variações artificiais", e de fato não sorteia números — mas afirmar que a lotação em 12/11 era a de hoje é um dado que o sistema não tem. E cabeça não é UA (1 UA = 450 kg de peso vivo).
- Correção:
  1. Rebanho: selecionar `created_at, data_entrada (se existir; senão created_at), baixa_data, status`; saída = `baixa_data`. Melhor: se houver fechamento mensal do rebanho (migration `fechamento_mensal_do_rebanho`), ler o saldo dos fechamentos.
  2. Caixa: `contas_pagar` → `status = 'PAGO'`, `data_pagamento`, `valor_baixado` (ou `valor_total` quando nulo); `contas_receber` → `status = 'RECEBIDO'`, `data_recebimento`, `valor_baixado`. Tratar `error` (lançar, não engolir).
  3. Lotação: UA = Σ peso atual ÷ 450 dos animais ativos; filtrar pela fazenda. Sem histórico de movimentação por data, **devolver um ponto só** (hoje) e o cartão mostra o valor sem sparkline e sem datas passadas.
  4. Estoque: reconstruir o valor por data a partir de `movimentacoes_estoque` (saldo acumulado × custo) ou, enquanto isso não existir, um ponto só.
  5. Renomear o arquivo/função para algo neutro (`serieHistoricaKpi`) e tirar "motor histórico" dos comentários.
- Critério de aceite: fazenda com 100 animais cadastrados há 60 dias e 10 baixados há 10 dias → o gráfico mostra 100 e depois 90; cartão de lotação mostra UA/ha calculado por peso e nenhuma data anterior a hoje.
- Esforço: M — Confiança: confirmada no código e no banco (colunas)

### MER-08 — Faltam indicadores e relações de troca que o pecuarista usa
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/lib/marketIndicators.ts:15-35`; CHECK `market_alerts_indicador_valido` (`20261211100000_…`); `src/pages/Market/components/RelacaoTrocaPanel.tsx:18,74-81` (só boi × bezerro, boi de 18 @ fixo); listas de indicadores repetidas à mão em `MarketAdvancedAnalytics.tsx:468-473` e `MarketSeasonality.tsx:402-407`; indicador órfão `bezerro_cepea` no banco (1.000 linhas até 20/05/2026, não usado em tela).
- Hoje: boi gordo, bezerro MS, bezerro SP e milho. A relação boi × milho existe só na Análise Avançada; não há diesel, farelo de soja, vaca gorda, boi magro/garrote nem dólar.
- Na fazenda: as contas do dia a dia são: quantas arrobas pagam um bezerro (reposição), quantas sacas de milho uma arroba compra (confinar ou não), quantos litros de diesel uma arroba compra, e o ágio do bezerro por quilo. Quem faz cria olha vaca gorda (descarte); quem recria olha boi magro.
- Correção:
  1. Tabela `market_indicadores (id text PK, nome, rotulo, unidade, fonte, ativo, origem 'COLETA'|'MANUAL'|'INTERNO')` substituindo a constante e o CHECK (FK em `market_alerts.indicator`). As três telas leem dessa tabela (acaba a lista repetida).
  2. Indicadores novos de origem `MANUAL` (o cliente ou a plataforma digitam, conforme MER-01): vaca gorda, boi magro, farelo de soja, dólar. Origem `INTERNO`: **diesel** = preço médio pago pelo cliente nos últimos 30 dias (`abastecimentos.valor_total ÷ litros`, que já existe em `get_fleet_fuel_kpis`), **milho do cliente** e **ração** = custo médio do estoque.
  3. `RelacaoTrocaPanel`: cartões "1 @ compra N sacas de milho", "1 @ compra N litros de diesel", "bezerro: R$/kg e ágio sobre o boi" (precisa do peso do bezerro — campo com padrão 200 kg, editável), além do boi × bezerro. Peso do boi gordo vem dos parâmetros da fazenda (peso de abate) em vez de 18 @ fixo.
  4. Apagar ou migrar o indicador órfão `bezerro_cepea` (decisão do dono).
- Critério de aceite: com arroba a R$ 300 e diesel médio do cliente a R$ 6,00 → "1 @ compra 50 L de diesel" com a origem "seus abastecimentos dos últimos 30 dias".
- Esforço: M — Confiança: confirmada no código e no banco

### MER-09 — "Sazonalidade" é só sobreposição de anos em valor nominal
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/pages/Market/MarketSeasonality.tsx` (inteiro; título da página "Comparativo Ano a Ano", menu "Sazonalidade"); sem exportação; `:488` ("Processando milhares de dados...").
- Hoje: uma linha por ano, em reais correntes. A comparação "2026 × 2025" é a média do período em valor nominal.
- Na fazenda: sazonalidade é o padrão dentro do ano — safra (preço baixo no primeiro semestre) e entressafra. Mede-se com índice sazonal: média de cada mês ÷ média do ano, tirada de vários anos. Comparar R$ 250 de 2021 com R$ 320 de 2026 sem tirar a inflação diz pouco.
- Correção:
  1. Aba "Índice sazonal": para cada ano completo selecionado, `indice(mês) = média do mês ÷ média do ano × 100`; mostrar a média, o mínimo e o máximo do índice por mês (barras com faixa) e a posição do mês atual. Mínimo de 3 anos completos.
  2. Opção "Valores corrigidos pela inflação": série de índice de preços mensal como indicador `MANUAL`/importado (`ipca` ou `igp_di`); valor real = nominal × índice do último mês ÷ índice do mês. Sem a série, a opção fica desabilitada com explicação.
  3. Exportar (CSV/XLSX) a tabela de índices e a série por ano.
  4. Alinhar os nomes (menu e título "Sazonalidade") e tirar o texto de carregamento.
- Critério de aceite: com 2021–2025 selecionados, a aba mostra 12 barras com índice médio e a leitura "maio costuma ficar X% abaixo da média do ano; outubro, Y% acima".
- Esforço: M — Confiança: confirmada no código

### MER-10 — Alertas de preço: só navegador, 20 por empresa, sem alerta de margem e push sem prova em produção
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `supabase/migrations/20261211100000_…` (`fn_market_alerts_antes_de_criar`: limite fixo de 20 ativos por cliente; CHECK de indicador); `supabase/functions/market-push-alerta/index.ts:63-68` (envia só às inscrições de quem criou); `src/lib/pushNotifications.ts:31-38` (depende do service worker, que só existe no build de produção); `src/pages/Market/components/PriceAlertModal.tsx:300-310` (excluir sem confirmação), `:114-115` (alerta atingido não pode ser reativado).
- Hoje: o alerta é avaliado no servidor quando a cotação entra (correto) e aparece no sino para todos do cliente; o push vai só para o navegador de quem criou. Não há e-mail nem WhatsApp. O limite de 20 não depende do plano. Só se alerta sobre os quatro indicadores, por valor absoluto. Segundo o registro das sessões anteriores, o recebimento real do push nunca foi testado em ambiente publicado.
- Na fazenda: o dono quer ser avisado no celular (WhatsApp/e-mail), não com o sistema aberto; e o aviso útil é "a arroba da minha praça passou do meu preço de equilíbrio + R$ 15" ou "a relação de troca caiu abaixo de 7 @ por bezerro".
- Correção:
  1. `market_alerts ADD COLUMN tipo text DEFAULT 'PRECO' CHECK (IN ('PRECO','MARGEM_LOTE','RELACAO_TROCA','BASE')), ADD COLUMN lote_id uuid, ADD COLUMN canais text[] DEFAULT '{sino,push}', ADD COLUMN destinatarios uuid[]`. Avaliação de `MARGEM_LOTE` e `RELACAO_TROCA` na mesma função do gatilho (margem = preço da praça − preço de equilíbrio do lote, via `get_dashboard_custeio`).
  2. Canal e-mail: função `market-alerta-email` (mesmo gatilho, mesmo segredo), com o provedor de e-mail que o projeto já usa para convites; WhatsApp fica para quando houver provedor contratado (deixar o canal previsto, desabilitado).
  3. Limite por plano (`saas_plans.limites.alertas_ativos`, padrão 20).
  4. Push para todos os `destinatarios` (não só o criador).
  5. Tela: confirmação ao excluir alerta ativo; botão "Reativar" no alerta atingido (cria outro com o mesmo alvo se ainda fizer sentido).
  6. Teste de recebimento do push em build publicado (roteiro na última seção) antes de anunciar o recurso.
- Critério de aceite: alerta `MARGEM_LOTE` de R$ 15/@ no lote X dispara quando entra a cotação que leva a margem a R$ 15 ou mais; e-mail chega ao destinatário; excluir pede confirmação.
- Esforço: M — Confiança: confirmada no código (push em produção: suspeita)

### MER-11 — Ofertas: "melhor oferta" ignora prazo e praça, não há edição nem ligação com parceiros e Vendas
- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/pages/Market/MarketOfertas.tsx:154-163` (maior preço vigente × indicador), `:89-132` (comprador e praça em texto livre), `:71-87` (limite de 200, sem fazenda); `market_ofertas` (`20261212120000_…`).
- Hoje: é um caderno de preços por cliente (cada cliente vê só as próprias ofertas) — não é classificado de gado nem tem troca entre clientes, portanto não há o que moderar. A melhor oferta é a de maior preço nominal, mesmo que seja para 30 dias contra outra à vista; a comparação com o indicador (à vista, praça de SP) é direta. Não dá para editar. O comprador não é ligado ao cadastro de parceiros. Não se registra se o preço é com ou sem a contribuição sobre a comercialização, o padrão (comum, "boi China"), nem a escala de abate.
- Na fazenda: R$ 312 para 30 dias vale menos que R$ 308 à vista dependendo do juro; frigorífico a 400 km tem frete e quebra que anulam R$ 5 de ágio. O registro serve para negociar: "o frigorífico X pagou em média R$ 4 abaixo do indicador nos últimos 3 meses".
- Correção:
  1. `market_ofertas ADD COLUMN parceiro_id uuid REFERENCES parceiros(id), ADD COLUMN fazenda_id uuid, ADD COLUMN padrao text, ADD COLUMN livre_de_retencao boolean DEFAULT true, ADD COLUMN distancia_km numeric, ADD COLUMN escala_dias integer`. Comprador: seletor de parceiros (clientes) com opção de texto livre.
  2. Valor à vista equivalente = `preco ÷ (1 + taxa_mensal/100)^(prazo_dias/30)`; `taxa_mensal` = parâmetro do cliente (padrão 1,0% a.m., editável na tela). Valor líquido na fazenda = à vista − frete por arroba (`distancia_km × R$/km ÷ arrobas da carga`, usando o custo/km do caminhão próprio ou valor digitado).
  3. "Melhor oferta" passa a ordenar pelo valor líquido à vista; a tabela ganha as colunas "À vista equivalente" e "Líquido na fazenda"; o cartão compara com o preço da praça (MER-02).
  4. Botão Editar (o servidor já tem policy de UPDATE); histórico por comprador (média do diferencial frente ao indicador em 90 dias).
  5. Botão "Fechar negócio" → abre o contrato/pedido de venda com comprador, preço e prazo preenchidos (Vendas).
  6. Trocar o título para "Preços dos compradores" se não houver intenção de marketplace; se houver, é outro projeto (tabela entre clientes, denúncia, moderação, termos).
- Critério de aceite: oferta A R$ 312 em 30 dias e B R$ 309 à vista com taxa de 1,5% a.m. → A equivale a R$ 307,39 e a melhor é B.
- Esforço: M — Confiança: confirmada no código

### MER-12 — "Custo por dia" sugerido no simulador pode sair subestimado
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Market/components/PontoEquilibrioPanel.tsx:89-112,128-130`.
- Hoje: soma `custos_animal.valor_total_aplicado` dos últimos 30 dias com `.limit(20000)` e divide por `animais_total` (todos os ativos, inclusive os sem custo) ÷ 30. A API do Supabase corta a resposta no teto de linhas do projeto (padrão 1.000) independentemente do `limit` pedido; trato diário por animal gera muito mais que isso em 30 dias. O denominador inclui animais que não receberam trato.
- Na fazenda: custo/dia baixo demais faz o simulador responder "vale a pena segurar" quando não vale.
- Correção: RPC `custo_dia_cabeca(p_tenant, p_fazenda, p_lote, p_dias default 30)` que devolve `Σ valor_total_aplicado ÷ Σ cabeça-dia dos animais que receberam custo` (cabeça-dia = dias de presença no período), somando nutrição e sanidade, calculada no servidor; o painel chama a RPC (com o lote de MER-03) e mostra "com base em N animais e D dias".
- Critério de aceite: lote com 200 animais e 6.000 lançamentos de trato em 30 dias devolve o mesmo valor que a conta feita em SQL sobre todas as linhas.
- Esforço: P — Confiança: suspeita (o teto de linhas do projeto publicado precisa ser conferido; o denominador está confirmado no código)

### MER-13 — Mercado não alimenta a projeção de venda do lote nem a marcação dos contratos a fixar
- Severidade: P2
- Tipo: integração
- Onde: saídas do módulo: `MarketB3Calculator.tsx:207-215` (único `navigate` com dados para Vendas) e os componentes `src/components/Market/ComparativoCepea.tsx` (usado em `PurchaseForm.tsx:2063` e `RomaneioEmbarqueModal.tsx:2884`). No escopo do Mercado não há gravação nem leitura de lotes além do custeio agregado.
- Hoje: existe a comparação da compra e do embarque com o indicador (bom). Não existe, a partir do Mercado, a projeção "este lote, vendido em D dias, a tal preço, rende tanto", nem o valor a mercado dos contratos de venda "a fixar".
- Na fazenda: a pergunta do dono é por lote: "se eu vender o lote 12 hoje, quanto sobra? E daqui a 30 dias?" — juntando peso projetado (GMD), custo diário, preço da praça e escala.
- Correção:
  1. Em Bovinocultura › Lotes, cartão "Venda projetada" por lote, reutilizando `simularSegurar` (`src/lib/pontoEquilibrio.ts`) com os dados do lote (MER-03) e o preço da praça (MER-02): margem hoje, margem em 30/60/90 dias e data em que o lote atinge o peso de abate dos parâmetros.
  2. Em Vendas › Contratos, coluna "A mercado" para contratos sem preço fixado = quantidade × preço da praça do dia, com a data da cotação.
  3. No simulador, acrescentar o custo do frete e a quebra de embarque (parâmetro, padrão 0) — o texto da tela já avisa que não considera.
- Critério de aceite: lote com GMD 1,2 kg, custo R$ 14/dia e arroba a R$ 300 mostra margem hoje e em 30 dias com os mesmos números do painel do Mercado para o mesmo lote.
- Esforço: M — Confiança: suspeita (não foram lidas as telas de Lotes e Contratos, fora deste bloco; conferir se algo parecido já existe antes de implementar)

### MER-14 — Acabamento das telas do Mercado
- Severidade: P3
- Tipo: defeito
- Onde e correção:
  1. `MarketAdvancedAnalytics.tsx:377` e `MarketSeasonality.tsx:310` — sparkline do 4º cartão lê campos `data`/`preco`, que não existem nos pontos (são `date`/`value` e chaves por ano): sempre vazio. Usar os campos certos ou tirar o sparkline.
  2. `MarketIntelligenceDashboard.tsx:295,305,315,325` — barras de progresso com valores fixos (85, 100, 40, 75) que não representam nada. Usar a posição do valor entre mínimo e máximo do período ou remover.
  3. `PontoEquilibrioPanel.tsx:161-163` e `RelacaoTrocaPanel.tsx:83-85` — sem dados, sem permissão ou com erro, o painel some. Mostrar o motivo ("Sem animais com custo e peso nesta fazenda", "Seu perfil não vê custos", "Não foi possível carregar").
  4. `MarketAdvancedAnalytics.tsx:118-127,132-134,403` — datas por `toISOString()` (UTC): depois das 21 h de Brasília o período padrão termina "amanhã". Usar `hojeISO()` de `marketIndicators.ts`.
  5. `MarketIntelligenceDashboard.tsx:84-86` e equivalentes — erro de consulta vai só para o console; a tela mostra "Nenhum dado histórico", igual a quando não há dado. Distinguir erro de vazio.
  6. `MarketAdvancedAnalytics.tsx:625-631` — menu de exportação aberto por `document.getElementById(...).classList.toggle`; não fecha ao clicar fora. Usar estado, como em `MarketIntelligenceDashboard.tsx:246-272`.
  7. Dois "Intelligence Hub" no menu (Frota e Mercado). Mercado → "Cotações"; "Análise Avançada" → "Gráficos e médias"; "Calculadora B3" (menu) × "Calculadora de Base" (título) → um nome só.
  8. `MarketOfertas.tsx` usa estilos próprios (sem `Breadcrumb`, sem cartões padrão). Alinhar ao layout das outras telas.
- Critério de aceite: nenhum cartão com gráfico vazio ou barra sem significado; painel ausente sempre explica o motivo.
- Esforço: P — Confiança: confirmada no código

### MER-15 — SaaS: cotações legíveis por qualquer usuário autenticado, independentemente do plano
- Severidade: P3
- Tipo: SaaS
- Onde: `supabase/migrations/20260521123200_create_market_quotes.sql` (policy de SELECT `USING (true)` para `authenticated`); `market_ultima_coleta()` (EXECUTE para `authenticated`); bloqueio do módulo só na interface (`PermissionGuard permission="mercado"` em `MercadoRoutes.tsx:35`, `planoTemModulo`).
- Hoje: cliente de plano sem Mercado (Cria, Recria) não vê o menu, mas lê `market_quotes` pela API com o próprio login. O isolamento entre clientes está correto nas tabelas com dados de cliente (`market_alerts`, `market_ofertas`, `push_subscriptions`).
- No negócio: o dado é o produto do módulo; além disso, quanto mais gente recebe o dado, maior a exposição de MER-01.
- Correção: função `fn_plano_tem_modulo(p_modulo text)` (lê o plano do tenant da sessão) e policy `USING (auth_helpers.is_saas_admin() OR (fn_plano_tem_modulo('Mercado') AND fn_pode_modulo('mercado','read')))`. Atenção aos consumidores fora do módulo (cartão "Boi Gordo (CEPEA)" do Painel Executivo, `ComparativoCepea` em Compras e Romaneio): decidir com o dono se entram em todos os planos; se entrarem, expor só a última cotação por uma função própria.
- Critério de aceite: usuário de plano sem Mercado recebe lista vazia ao consultar `market_quotes`; o comparativo da compra segue a decisão tomada.
- Esforço: P — Confiança: confirmada no código

---

## Integrações

| Ação | Efeito esperado em outro módulo | O que acontece hoje | Achado |
|---|---|---|---|
| Abastecer na bomba interna | Baixa do diesel no tanque (Estoque), custo no abastecimento | Funciona: SAIDA ao custo médio, estorno ao excluir | — |
| Abastecer com Arla/óleo no mesmo lançamento | Baixas separadas, sem contaminar a média | Soma tudo em `litros` | FRO-11 |
| Abastecer em posto, a prazo | Conta a pagar (Financeiro) | Funciona; sem documento e data de emissão | FRO-06 |
| Abastecer em posto, pago na hora | Saída de caixa / despesa na DRE | Nada no Financeiro | FRO-06 |
| Abastecer máquina de outra fazenda | Custo na fazenda da máquina, baixa na do tanque | Máquina não aparece; em Visão Global não salva | FRO-20 |
| Lançar peça do almoxarifado na OS | Baixa no Estoque, custo na OS | Funciona (data em UTC) | FRO-23 |
| Concluir OS com serviço de fora | Conta a pagar | Funciona se marcar a caixa; mão de obra própria vai junto | FRO-06, FRO-15 |
| Cancelar/excluir OS ou frete com título parcialmente pago | Bloquear até estornar | Só bloqueia com status PAGO | FRO-07 |
| Fechar a bomba com diferença | Ajuste de inventário / ocorrência | Só um selo na lista | FRO-08 |
| Apontar horas em lote | Custo do maquinário no custo/@ do lote (cabeça-dia) | Funciona, com custo/h inflado | FRO-01, FRO-10 |
| Apontar horas em pasto | Custo no pasto (reforma/manutenção) | Fica só na visão de rateio da Frota; Pastagem não lê | FRO-10 |
| Apontar com implemento | Horas e manutenção do implemento | Só histórico; horímetro do implemento não anda | FRO-12 |
| Frete de compra | Custo do animal comprado, vínculo com a compra | Rateio por lote sem vínculo; pode duplicar o frete FOB da compra | FRO-05 |
| Frete de venda (transportadora) | Despesa da venda, vínculo com romaneio | Entra no CPV do mês; sem vínculo com romaneio/GTA | FRO-05 |
| Frete de venda (caminhão próprio) | Despesa da venda | Vai para o custo dos animais que ficaram no lote | FRO-04 |
| Frete a terceiros | Conta a receber e margem | Funciona (com `frota:write`) | FRO-24 |
| Checklist reprovado em item crítico | OS corretiva e máquina parada | Abre OS; máquina continua operacional | FRO-14 |
| Checklist com leitura do medidor | Atualiza horímetro | Só guarda | FRO-12 |
| Seguro/licenciamento com valor | Conta a pagar e custo fixo da máquina | Só o cadastro | FRO-18, FRO-16 |
| Pneu novo | Baixa de estoque/compra e custo por km | Cadastro isolado | FRO-17 |
| Cotação nova (coleta) | Dispara alertas, atualiza painéis | Funciona; pode gravar "sucesso" sem o dia | MER-05 |
| Alerta atingido | Sino, push, e-mail/WhatsApp | Sino e push do criador (push sem prova) | MER-10 |
| Calculadora B3 → "Registrar hedge" | Posição de derivativo | Cria contrato de venda física | MER-04 |
| Custo do lote → ponto de equilíbrio | Margem por lote com preço da praça | Rebanho inteiro × indicador de SP | MER-02, MER-03 |
| Indicador → compra e romaneio | Comparar preço negociado com a referência | Funciona (`ComparativoCepea`) | — |
| Preço → projeção de venda do lote / contratos a fixar | Margem projetada, marcação a mercado | Não existe a partir do Mercado | MER-13 |
| Oferta de comprador → venda | Abrir contrato/pedido | Não existe | MER-11 |
| Preço do diesel pago → relação de troca | "1 @ compra N litros" | Não existe | MER-08 |

---

## Precisa de teste ao vivo

Todos em tenant de teste, com dados de prefixo próprio e limpeza ao final.

1. **Custo por hora inflado (FRO-01).** Máquinas › Novo ativo (trator, horas, valor R$ 300.000). Abastecimentos › 3 lançamentos internos com tanque cheio: 1.000 h (200 L), 1.100 h (600 L), 1.200 h (600 L), em três datas. Voltar a Máquinas e passar o mouse em "Custo por hora/km": conferir se o valor é próximo de (soma dos 3 abastecimentos + depreciação dos dias desde o cadastro) ÷ 200. Apontamento de uso › Novo (4 h no lote X) e ver o custo gravado.
2. **Consumo de caminhão (FRO-02).** Cadastrar caminhão (km), meta 3,0 km/L. Lançar cheio a 100.000 km; depois cheio a 100.440 km com 200 L (2,2 km/L). Abastecimentos › aba "Análise por Ativo": ver a unidade exibida e o status. Aba "Log": ver a faixa "Dentro da Média / Consumo Elevado". Filtro "alto consumo": ver se a linha aparece. Exportar e comparar.
3. **Frete de venda com caminhão próprio (FRO-04).** Lote com animais ativos; anotar o custo/@ no painel de Bovinocultura. Fretes › Novo › Venda de animais, caminhão próprio, 300 km, esse lote. Recarregar o painel: o custo/@ do lote subiu? Fretes › quadro de CPV: a "despesa de frete de venda" mudou?
4. **Frete em dobro (FRO-05).** Compra de animais com frete FOB de R$ 2.000 (lote Y). Depois Fretes › Novo › Compra, transportadora, R$ 2.000, lote Y. Ver o custo por cabeça do lote antes e depois.
5. **Título com baixa parcial (FRO-07).** Concluir OS com R$ 1.000 de serviço de fora gerando conta a pagar. No Financeiro, baixar R$ 400 (se a tela permitir baixa parcial). Voltar e cancelar a OS: o título e a baixa somem?
6. **Fila offline (FRO-09).** Abrir Checklist no celular; modo avião; lançar 1 checklist e 1 apontamento (aparecem como pendentes). Sem sair do modo avião, apagar o token de sessão do `localStorage` (ou esperar expirar). Religar a rede e tocar em "Enviar agora": os itens continuam na fila ou somem com um aviso?
7. **Abrir sem sinal (FRO-21).** Com o app instalado/publicado, fechar o navegador, modo avião, abrir direto em `/frota/maquina?aba=checklist`: a lista de máquinas carrega (cache do service worker) e dá para preencher?
8. **Quadro da tela de Máquinas (FRO-13).** Máquinas › ícone do Kanban › arrastar uma OS preventiva aberta para "Concluída". Conferir em Manutenções › Histórico: custo, leitura e responsável vazios? A contagem da revisão zerou?
9. **Bomba com salto de leitura (FRO-08).** Bomba interna › fechamento de 01 a 07 com leituras 10.000 → 10.500. Novo fechamento de 10 a 14 trocando a leitura inicial sugerida para 10.900: é aceito? Conferir também se almoxarifados aparecem na lista "Tanque".
10. **Visão Global (FRO-20).** Selecionar "todas as fazendas" › Abastecimentos › Novo registro › preencher › Salvar: fecha e grava, ou não acontece nada?
11. **Checklist repetido (FRO-14).** Checklist 1 reprovando "Freios" (crítico): abre OS? Mover a OS para "Aguardando peças". Checklist 2 reprovando "Direção": abriu segunda OS? A primeira recebeu o item? A máquina aparece como "Operacional" no formulário de abastecimento?
12. **Coleta sem o dia (MER-05).** Em dia útil, entre 18h05 e 19h de Brasília, abrir `/mercado/indicadores`: comparar a data do cartão "Última cotação" com a data de hoje e ver se há algum aviso. Conferir no banco `market_import_logs` da execução das 21:00 UTC.
13. **Lacuna no gráfico (MER-06).** `/mercado/indicadores`, boi gordo, 6M: localizar 25/09 e 04/12 no gráfico (estão colados?). `/mercado/sazonalidade`: a linha de 2026 atravessa outubro e novembro? `/mercado/analise` com Média 30d ligada: há média nos primeiros dias de dezembro?
14. **Ponto de equilíbrio em fazenda de cria (MER-03).** Tenant com matrizes e bezerros com custo: `/mercado/indicadores` › painel "Ponto de equilíbrio" — o número mistura as categorias? Mudar a fazenda e ver se muda.
15. **Hedge vira venda (MER-04).** `/mercado/b3` › BGIF27, R$ 320,00, 1.500 @ › "Registrar contrato de hedge" › salvar o contrato. Conferir em Vendas › Contratos e no painel de Vendas se a carteira/valor contratado aumentou.
16. **Push real (MER-10).** No ambiente publicado (com service worker e `VITE_VAPID_PUBLIC_KEY`), Alertas › Ativar aviso no navegador › criar alerta R$ 0,05 acima da última cotação. Quando a próxima cotação entrar acima do alvo, conferir sino e notificação do sistema operacional com o navegador fechado.
17. **Painel Executivo (MER-07).** Painel principal com as métricas rebanho, caixa, lotação e estoque ligadas: os gráficos pequenos de rebanho e caixa aparecem vazios? O de lotação é uma reta com rótulos de datas passadas?
18. **Custo/dia sugerido (MER-12).** Em tenant com mais de 1.000 lançamentos de trato em 30 dias, comparar o "Custo/dia" sugerido no simulador com `select sum(valor_total_aplicado) from custos_animal where data_consumo >= current_date - 30` ÷ animais ÷ 30.
