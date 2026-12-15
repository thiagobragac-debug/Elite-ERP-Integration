# Plano — Home "Centro de Comando" (`/painel`) e LandingPage pública (`/`)

> **Parte A** (seções 1 a 7): Home logada `/painel`. **Parte B** (no fim): LandingPage pública `/`.

## Status da implementação (14/12/2026)

**Feito e verificado** (tsc, eslint, 215 arquivos de teste verdes, conferido no navegador):

- **L-F1** (L1–L13, L16–L18, L22, L24): promessas sem lastro removidas, estatísticas e depoimentos fictícios fora, cotações lidas do CEPEA (sem valor fixo), banner de cookies (rastreio só após aceite), rodapé com Termos/Privacidade, sem planos de fallback, sem WhatsApp/vídeo/foto padrão, JSON-LD sem nota inventada.
- **F0 + F1** (C1–C9, A1–A4, A6, A8, M1–M5, M7–M9, M11): Home dividida em `homeCalc.ts` (testado), `hooks/useExecutiveData.ts`, `kpiCatalog.ts` (catálogo único) e `components/HomeBlocks.tsx`; números agora iguais aos dos módulos (conferido: rebanho 6, GMD 0,919, lotação 0,00, carência 3); feed real; cartões clicáveis; preferência de indicadores por empresa+usuário.
- **F3 parcial**: painel "Hoje na fazenda", ações rápidas por permissão, checklist de implantação.
- **F2 parcial (no navegador, sem RPC nova)**: mortalidade 12 meses, custo por @ e margem (RPC existente `get_dashboard_custeio`), valor do rebanho a mercado, série semanal e projeção de abate por lote.
- **F4 parcial**: visão global para usuário restrito soma só as fazendas dele (A7), Studio esconde indicadores sem cálculo (M10).
- **L-F2 parcial**: layout responsivo e menu móvel, formulário de lead com consentimento, honeypot, intervalo entre envios e máscara de telefone. Descoberta: os tokens de cor `--landing-*` nunca tinham sido definidos (acento verde, fundo e modo claro não funcionavam) — definidos agora.
- **L-F3 parcial**: título, `og:image`, `robots`, `robots.txt`.

**Segunda rodada (mesmo dia):** planos da landing em grade com todos os preços visíveis e destaque por `is_featured` (L19/L20); eventos de funil da landing, só após aceite de cookies (L27); indicador de ECC das matrizes na Home (A4); regra única de GMD no servidor (item 12).

**Terceira rodada:** as 4 migrations foram aplicadas no banco (via `supabase db query --linked`, fora do histórico de migrations) e a landing ao vivo ficou limpa e com CEPEA real. Corrigidos N1 (formulário de pesagem usava o peso de ENTRADA como referência; agora usa o peso atual), N2 ("Peso Total Rebanho" diz quantos animais estão sem pesagem) e N3 (projeção de abate só para animal no rebanho; abatido/vendido/morto não mostra data futura).

**Migrations (histórico original, já aplicadas)** (precisam ser aplicadas no Supabase para o efeito aparecer):

- `20261224130000_gmd_dashboard_so_rebanho_presente.sql` — `get_dashboard_gmd` passa a contar só animais ATIVO/QUARENTENA, como `calculate_herd_gmd`; hoje o Intelligence Hub mostra 0,919 kg/dia calculado sobre animais já abatidos.
- `20261224120000_saas_plans_is_featured.sql` — coluna `is_featured` em `saas_plans`; sem ela nenhum plano recebe a etiqueta "Mais popular".
- `20261224100000_landing_cotacoes_publicas.sql` — função pública com CEPEA para a faixa da landing (sem ela a faixa mostra só dólar e euro).
- `20261224110000_landing_remove_conteudo_ficticio.sql` — o conteúdo falso estava **gravado no banco** (migrations de junho/2026 semearam depoimentos, "Agrícola & Solo", Open Finance, CT-e/MDF-e e WhatsApp 5511999999999 em `system_settings`); a página só fica correta depois disto. Só altera o que ainda é idêntico ao exemplo original.

**Pendente:** F2 em SQL (série e indicadores no servidor), seletor de período e comparação, Home por perfil, botões de IA (removidos, não religados), N4–N6, tabela comparativa e opção anual nos planos, CNPJ no rodapé, aviso de lead novo ao comercial, captcha, pré-renderização, testes e2e.

> Auditoria zootécnica + de produto da Home logada, com plano de execução em fases para ser
> implementado por um modelo executor (Sonnet). Data: 14/12/2026.
>
> **Escopo auditado:** `src/pages/Dashboard/ExecutiveDashboard.tsx` (1.489 linhas),
> `src/lib/tauze_historical_engine.ts`, RPCs `calculate_herd_gmd`, `get_paddock_lotation_summary`,
> `get_reproductive_stats`, `calculate_fleet_consumption`, `get_finance_summary`, e comparação com o
> painel de Bovinocultura (`src/hooks/report-handlers/livestockOverview.ts`), que já tem as regras certas.
>
> **Como foi auditado:** leitura de código e migrations (cada achado cita arquivo e linha) + teste
> ao vivo parcial em 14/12/2026 na Fazenda Santa Clara, com um lançamento real de pesagem
> (seção 6.1). Os passos do roteiro que ainda não rodaram estão marcados na seção 6.2.

---

## 1. Diagnóstico em uma frase

A Home tem boa casca visual, mas **quase todos os números divergem do que os módulos mostram** e
alguns são zootecnicamente errados ou inventados. O painel de Bovinocultura já foi corrigido
(`livestockOverview.ts`); a Home ficou para trás e calcula tudo de novo, por conta própria, errado.
Para um gestor de fazenda, número diferente em duas telas = sistema sem credibilidade.

A diretriz central do plano: **a Home não calcula nada sozinha — ela consome as mesmas fontes dos
módulos** (uma única verdade por indicador).

---

## 2. Achados — regras de negócio (por gravidade)

Linhas referem-se a `src/pages/Dashboard/ExecutiveDashboard.tsx`, salvo indicação.

### Críticos (informação falsa ou errada na tela)

| #   | Onde               | Problema                                                                                                                                                                                                                                                       | Correção                                                                                                                                                                            |
| --- | ------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| C1  | L1269-1291         | **"Atividades Recentes" inventa alertas sanitários.** A lista só traz pesagens, mas todo item de índice ímpar é exibido como "Alerta Sanitário: Vacinação pendente para este animal", com ícone vermelho. Brinco ausente vira `BR-001`.                        | Feed real de eventos (seção 4, F3). Nunca texto/brinco de fallback fictício.                                                                                                        |
| C2  | L141-146           | **Total de Rebanho conta vendidos, mortos, abatidos e excluídos** (sem filtro de `status` nem `deleted_at`). Bovinocultura usa `get_dashboard_resumo` (só ATIVO/QUARENTENA na fazenda).                                                                        | Usar `get_dashboard_resumo`.                                                                                                                                                        |
| C3  | L432-434, L494-500 | **Taxa de Lotação é cab/ha rotulada "UA/ha"**, usando o rebanho inflado do C2. A RPC já devolve `ua_total` (peso ÷ 450 kg), `media_lotacao` e `capacidade_total` — ignorados. Seta "para cima = bom" quando ≥ 1,5: lotação alta **não** é bom, é sobrepastejo. | Usar `media_lotacao` + % da capacidade com as faixas `PRESSAO_*` de `constants/livestock.ts` (igual ao `livestockOverview`).                                                        |
| C4  | L390-411           | **Projeção de Abate usa as pesagens mais antigas.** A consulta ordena ascendente com `limit(200)` (L167-174): com mais de 200 pesagens, os "últimos 10 pesos" são de meses/anos atrás. Mistura bezerro, matriz e boi; peso-alvo fixo 500 kg.                   | Projeção por lote de engorda/confinamento (peso médio atual do lote, GMD do lote via `calculate_lotes_gmd`, peso-alvo do lote/parâmetros). Na Home: "próximo lote a fechar" + data. |
| C5  | L936-955           | **Gráfico "Performance do Rebanho" não representa nada real.** Pega 7 pesagens individuais espaçadas e chama de "Sem 01…07"; "GMD" = diferença de peso entre **animais diferentes** ÷ 7; `gmd_periodo` nem é selecionado.                                      | Série semanal agregada no servidor (F2).                                                                                                                                            |
| C6  | L953               | **Arroba = peso vivo ÷ 15.** Arroba é 15 kg de **carcaça**; boi de 540 kg aparece com 36@ quando tem ~18–19@.                                                                                                                                                  | `@ = peso vivo × rendimento ÷ 15`, rendimento do lote/parâmetro (padrão 52% macho terminado, 50% fêmea; já existe `rendimento_carcaca` em `LotForm`/`constants/livestock.ts`).      |
| C7  | L440-445, L530-544 | **"EBITDA Projetado" não é EBITDA nem projeção**: (tudo a receber − tudo a pagar) ÷ a receber, de todo o histórico, incluindo títulos CANCELADOS e excluídos (`get_finance_summary` não filtra).                                                               | Trocar por "Resultado do mês (caixa)" vindo do DRE já existente (`financeiroDre.ts`). Remover o nome EBITDA até haver depreciação/competência.                                      |
| C8  | L447-448, L546-556 | **"Eficiência Diesel" em "L/h" é a média de litros por abastecimento** (não há horímetro na conta). O minigráfico desse card usa **pesagens**.                                                                                                                 | L/h real = litros ÷ Δ horímetro por máquina; sem horímetro, mostrar "litros no mês" e custo, sem "L/h".                                                                             |
| C9  | L450-451, L582-593 | **Taxa de Prenhez nunca aparece**: a RPC procura `resultado='Positivo'`, valor que não existe nos dados (documentado em `livestockOverview.ts` L29-31). Minigráfico usa pesagens.                                                                              | Reusar `calcularPrenhez` (prenhas ÷ matrizes diagnosticadas, último toque).                                                                                                         |

### Altos (conceito trocado ou indicador que esconde o problema)

| #   | Onde                 | Problema                                                                                                                                                                                                                                                                                                                                                         | Correção                                                                                                                                                     |
| --- | -------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| A1  | L436-438, L503-516   | "Fluxo de Caixa" mostra **saldo bancário** (posição, não fluxo). Se o saldo for ≤ 0, troca silenciosamente para "recebido − pago histórico" — **esconde conta negativa**. Barra de progresso é sempre 100%.                                                                                                                                                      | Renomear "Saldo em Caixa"; mostrar negativo em vermelho; subtítulo "a pagar 7d / a receber 7d".                                                              |
| A2  | L387-388, L485       | **GMD negativo vira "---"** (`gmdVal > 0`). Perda de peso na seca é justamente o alerta mais importante. Sem pesagem em 30 dias diz "Sem pesagens registradas" mesmo havendo histórico.                                                                                                                                                                          | Usar `get_dashboard_gmd` + `buscarUltimaPesagem`; exibir negativo em vermelho; "última pesagem em dd/mm".                                                    |
| A3  | L415, L485, L1033    | **Três metas de GMD diferentes** na mesma tela: 1,0 (desvio), 0,8 (seta), 0,85×1,15 ou `metric_targets` (gráfico). Meta única não serve para pasto e confinamento.                                                                                                                                                                                               | Uma fonte: `metric_targets.gmd` com valor por sistema (pasto/semi/confinamento); desvio, seta e linha do gráfico leem dela.                                  |
| A4  | L421-428, L1227-1251 | ECC médio dos últimos 100 eventos de qualquer categoria; sem dado mostra "0.00"; clique leva a Sanidade. Média de ECC não decide nada.                                                                                                                                                                                                                           | "% de matrizes com ECC < 3" (escala 1–5) na estação de monta; sem dado "---"; clique → Reprodução.                                                           |
| A5  | L558-580             | Mortalidade e Custo por @ estão como "Disponível em breve", mas **os dados existem** (`baixa_motivo`/status MORTO; motor de custo PCT-14 `custo_animais_resumo`).                                                                                                                                                                                                | Implementar (F2).                                                                                                                                            |
| A6  | L884-915             | Mapa KPI→módulo do plano com **ids que não batem** (`taxa_mortalidade`×`mortalidade`, `custo_arroba`×`arroba_custo`, `carbono`×`carbono_estoque`, `compliance`×`compliance_amb`): a restrição por plano contratado não se aplica a esses cards. `KPIS_FINANCEIROS` (L53-61) não cobre `arroba_custo`, `estoque` (valor em R$), `ticket_venda`, `saving_compras`. | Mover módulo e `financeiro: true` para dentro da definição de cada KPI (catálogo único), eliminando os dois mapas paralelos.                                 |
| A7  | L199-230 × L141      | Em Visão Global, usuário **sem** permissão global: as consultas diretas restringem às fazendas dele, mas as RPCs recebem `p_fazenda_id = null` e devolvem o **tenant inteiro**. Números incoerentes e exposição de dados de fazendas que ele não acessa.                                                                                                         | RPCs novas recebem `p_fazenda_ids uuid[]` e validam no servidor; até lá, somar por fazenda permitida. **Confirmar no teste ao vivo com um perfil restrito.** |
| A8  | L862-878             | Seleção de KPIs em `localStorage` (`tauze_selected_metrics`) **sem usuário/tenant na chave** e com prioridade sobre o banco: em computador compartilhado (escritório da fazenda) um usuário herda os cards do outro.                                                                                                                                             | Fonte = `userProfile.settings`; localStorage só como cache com chave `…:{tenantId}:{userId}`.                                                                |

### Médios (qualidade, desempenho, acabamento)

- **M1** L1107: todo card diz "Mês Atual", mas os valores são 30 dias, posição atual ou histórico total. Usar o `periodLabel` de cada KPI.
- **M2** L1069, L1073-1076: "(SISTEMA ATIVO)" e "LIVE SYNC ACTIVE" são enfeite estático, em inglês. Trocar por "Atualizado às HH:mm" real (`dataUpdatedAt` do React Query).
- **M3** L78-89, L1186-1246: botões "AJUDA IA / DIAGNÓSTICO / PLANO" **não fazem nada** — alteram `isCopilotOpen`/`copilotInput`, que ninguém lê. Ou abrem o `GlobalCopilot` com a pergunta, ou saem.
- **M4** L1017-1052, L86: `getTargetY`, `targetValue`, `chartMode`, `chatHistory` são código morto (a linha de meta nunca é desenhada).
- **M5** L1003-1006: refaz as 17 consultas **a cada foco da janela**, contrariando o `staleTime` de 5 min (L327-329). Listener de `storage` duplicado (L333-343 e L996-1001).
- **M6** `tauze_historical_engine.ts`: minigráfico do rebanho baixa **todos os animais** (até 20 mil linhas) para o navegador; o de GMD lê pesagens sem paginação (corta em 1.000, e como ordena ascendente corta as **mais recentes**); lotação e estoque são linha reta e ignoram a fazenda selecionada. Rebanho usa `created_at` (data de digitação) como entrada, não a data real de entrada/nascimento.
- **M7** L147-252: todo erro de consulta vira zero/"---" em silêncio. Usuário sem dado e usuário com erro veem a mesma coisa.
- **M8** L469, L505, L520: números sem padrão pt-BR (`R$ 12.3k`, `toLocaleString()` sem locale).
- **M9** L1304-1306: vazio diz "nas últimas 24 horas", mas não existe esse filtro.
- **M10** ~25 KPIs do catálogo são só "---" e podem ser escolhidos no Studio. Esconder do seletor o que não tem cálculo.
- **M11** `src/pages/Dashboard.tsx` ("Panorama Tauze") não está em nenhuma rota e tem "82% de ocupação" fixo no código. Remover junto com o handler `panorama-overview` se nada mais o usar.
- **M12** Estoque (L159-166): sem filtro de produto inativo/excluído; saldo negativo reduz o total sem aviso.

---

## 3. O que falta para o dia a dia da fazenda (usabilidade)

Hoje a Home é um mural de indicadores. Quem abre o sistema às 6h precisa saber **o que fazer hoje**
e **o que está fora do normal**. Propostas, em ordem de valor:

1. **Painel "Hoje na fazenda" (pendências acionáveis)** — cada linha com contagem e clique para a tela já filtrada:
   - Manejos sanitários atrasados / de hoje (`sanidade` PENDENTE/AGENDADO — lógica pronta em `buscarFila`).
   - Vacinas obrigatórias vencendo (`sanidade_calendario_pendencias`).
   - Animais em carência de abate (`get_dashboard_resumo.carencia_animais`) — bloqueia embarque.
   - Partos previstos nos próximos 15 dias e diagnósticos de gestação pendentes (`analisarCiclo`).
   - Lotes sem pesagem há mais de 60 dias.
   - Pastos acima da capacidade; pastos em descanso já liberados.
   - Insumos abaixo do estoque mínimo e lotes de medicamento/vacina a vencer (FEFO).
   - Contas a pagar e a receber vencidas / vencendo em 7 dias (só com `financeiro:read`).
   - Manutenções de frota vencidas.
2. **Ações rápidas** (um toque, pensando em celular no curral): Pesagem, Manejo sanitário, Movimentar lote, Nascimento, Baixa (morte/venda), Abastecimento, Conta a pagar. Respeitar `can(modulo,'create')` e `canCreate` (bloqueado em Visão Global, com aviso "selecione uma fazenda").
3. **Cards clicáveis** — `TauzeStatCard` já aceita `onClick`/`clickHint`; a Home não usa. Cada KPI abre o módulo de origem.
4. **Seletor de período** (30d / 90d / safra / 12 meses) com comparação ao período anterior — hoje a seta de tendência compara com limites fixos, não com o passado.
5. **Home por perfil**: proprietário (patrimônio, margem, caixa), gerente (pendências, GMD, lotação), financeiro (caixa, vencimentos), campo (só tarefas e ações rápidas). Default por `role`, ajustável no Studio.
6. **Checklist de implantação** para conta nova (essencial em SaaS para ativação): cadastrar fazenda → pastos → animais/importar planilha → primeira pesagem → conta bancária. Substitui a tela cheia de "---".
7. **Cartão de integração Mercado × Rebanho** (diferencial de venda): estoque em @ (peso × rendimento ÷ 15) × CEPEA = **valor do rebanho a mercado**; e **margem por @** = CEPEA − custo por @ produzida.

### Indicadores que um zootecnista espera na Home (catálogo alvo)

| Indicador             | Fórmula                                                   | Referência prática                                           |
| --------------------- | --------------------------------------------------------- | ------------------------------------------------------------ |
| Rebanho               | cabeças ATIVO+QUARENTENA; subtítulo em UA e por categoria | —                                                            |
| Lotação               | UA (peso ÷ 450) ÷ ha de pasto útil; % da capacidade       | ideal 70–100% da capacidade                                  |
| GMD                   | Σ ganho ÷ Σ dias-animal, 30 d, por sistema                | pasto águas 0,5–0,8; seca 0,2–0,4; confinamento 1,3–1,7 kg/d |
| Mortalidade           | mortes 12 m ÷ rebanho médio 12 m                          | adultos < 2%; bezerros até desmama < 5%                      |
| Taxa de desfrute      | (vendas + abates em cab. 12 m) ÷ rebanho médio            | ciclo completo 20–25%+                                       |
| Prenhez               | prenhas ÷ matrizes diagnosticadas (último toque)          | > 80%                                                        |
| Custo por @ produzida | custo do período (motor PCT-14) ÷ @ produzidas            | comparar com CEPEA                                           |
| @ produzidas/ha/ano   | (Δ peso do rebanho + saídas − entradas, em @) ÷ ha        | média BR ~4–6; intensivo 12+                                 |
| Valor do rebanho      | Σ @ em estoque × CEPEA                                    | —                                                            |
| Saldo em caixa        | Σ `contas_bancarias.saldo_atual`                          | —                                                            |
| Resultado do mês      | DRE caixa (`financeiroDre.ts`)                            | —                                                            |

---

## 4. Plano de execução (fases para o executor)

Regras gerais para todas as fases:

- **Não recalcular na Home o que um módulo já calcula.** Reusar: `get_dashboard_resumo`, `get_dashboard_gmd`, `get_paddock_lotation_summary`, `calculate_lotes_gmd`, `custo_animais_resumo`, `sanidade_calendario_pendencias`, e as funções `buscarFila`, `buscarLotacao`, `buscarUltimaPesagem`, `calcularPrenhez` de `livestockOverview.ts` (exportá-las).
- Toda RPC nova: `SECURITY DEFINER`, `SET search_path`, checar `auth_helpers.pode_acessar_tenant` e a permissão do módulo (`fn_pode_modulo`), `REVOKE … FROM PUBLIC, anon`, seguir o padrão de `20261221600000_pct03c2_rpcs_recusam_suporte.sql`. Cenário de teste em `supabase/tests/`.
- Datas em dia local (`getTodayStr`, `parseLocalDate`), números com `toLocaleString('pt-BR')`.
- Sem dado → "---" com motivo no subtítulo; erro → estado de erro visível. **Nunca valor ou texto fictício.**
- Cada fase termina com `npm run type-check`, `npm run lint`, `npm run test:run` verdes e commit próprio.

### F0 — Estrutura (sem mudança visual)

Quebrar o arquivo de 1.489 linhas:

- `src/pages/Dashboard/hooks/useExecutiveData.ts` — consultas (React Query, uma query por bloco para falhar/carregar independente).
- `src/pages/Dashboard/kpiCatalog.ts` — catálogo único: `{ id, label, modulo, financeiro, periodLabel, href, disponivel, build(data) }`. Elimina `kpiToModuleMap` e `KPIS_FINANCEIROS` (A6).
- `src/pages/Dashboard/components/` — `KpiGrid`, `HerdPerformanceChart`, `StrategicInsights`, `ActivityFeed`, `TodayPanel`, `QuickActions`.
- Mover o `<style>` embutido (L1314-1486) para `ExecutiveDashboard.css`.
- Remover código morto (M4), listener duplicado e refetch no foco (M5).
  **Aceite:** tela idêntica; nenhum `any` novo; testes unitários do catálogo (ids únicos, todo KPI com módulo).

### F1 — Corrigir os números (críticos C1–C9, A1–A4)

1. Rebanho → `get_dashboard_resumo` (C2). Subtítulo "N em quarentena".
2. Lotação → `media_lotacao`, `% da capacidade`, faixas `PRESSAO_*` (C3).
3. GMD → `get_dashboard_gmd` + última pesagem; negativo visível; meta única de `metric_targets` (A2, A3).
4. Prenhez → `calcularPrenhez` (C9).
5. Caixa → "Saldo em Caixa", negativo em vermelho, sem fallback (A1).
6. "EBITDA Projetado" → "Resultado do mês" via `financeiroDre.ts`; `get_finance_summary` passa a ignorar `deleted_at` e CANCELADO (migration) (C7).
7. Diesel → "Diesel no mês" (litros e R$); L/h só se houver horímetro (C8).
8. Arroba com rendimento de carcaça, em todo lugar que a Home converte (C6).
9. ECC → "% matrizes com ECC < 3", "---" sem dado, link para Reprodução (A4).
10. Atividades Recentes: remover a alternância par/ímpar e os textos fictícios **já nesta fase** (mostrar só pesagens reais, rotuladas como pesagem), até o feed da F3 (C1).
11. `periodLabel` real por card (M1); formatação pt-BR (M8); cabeçalho "Atualizado às HH:mm" (M2).
12. Unificar a regra do GMD do rebanho entre `calculate_herd_gmd` e `get_dashboard_gmd` (hoje divergem quanto a animais abatidos — ver 6.1) e usar a mesma em Home, Bovinocultura, Pesagens e Animais.
    **Aceite:** para o mesmo tenant/fazenda, Rebanho, GMD, Lotação e Prenhez da Home **iguais** aos do `/bovinocultura/dashboard`; Saldo igual à soma de `/financeiro` contas bancárias. Teste unitário para cada `build()` do catálogo com casos: sem dado, negativo, erro.

### F2 — Indicadores novos no servidor

Migration com RPC `get_home_serie_rebanho(p_tenant_id, p_fazenda_id, p_semanas int default 12)` devolvendo por semana: peso médio dos animais pesados, GMD (mesma regra de `calculate_herd_gmd`: ganho ÷ dias-animal, descarta |GMD| > 5), nº de animais. Substitui o gráfico (C5) e os minigráficos de rebanho/GMD feitos no navegador (M6).
RPC `get_home_indicadores(p_tenant_id, p_fazenda_id, p_de, p_ate)`:

- `mortalidade_pct` = baixas por morte no período ÷ rebanho médio (início+fim ÷ 2);
- `desfrute_pct` = (vendas + abates) ÷ rebanho médio;
- `arrobas_produzidas` e `arrobas_ha`;
- `custo_arroba` = Σ `custo_animais_resumo.total` do período ÷ @ produzidas (exige `financeiro:read`; retornar `null` sem permissão);
- `valor_rebanho` = Σ @ em estoque × última cotação `boi_gordo_cepea`.
  Histórico de rebanho pelo dia real de entrada (`data_entrada`/`data_nascimento`), não `created_at`.
  Projeção de abate por lote (C4): lista dos 3 lotes mais próximos do peso-alvo, com data estimada e aviso se há animal em carência.
  **Aceite:** cenário SQL em `supabase/tests/` com rebanho sintético e resultado esperado calculado à mão; KPIs "Disponível em breve" somem.

### F3 — "Hoje na fazenda", feed e ações rápidas

- `TodayPanel` com as pendências da seção 3.1 (uma RPC `get_home_pendencias` devolvendo contagens por tipo; itens financeiros só com permissão). Cada linha navega para a tela filtrada.
- `ActivityFeed` real: união dos últimos eventos de pesagens, sanidade, movimentações de lote/pasto, nascimentos, baixas, compras/vendas de animais — com tipo, alvo, quem lançou e quando. Preferir view `vw_home_atividades` a N consultas.
- `QuickActions` com permissão e bloqueio em Visão Global.
- Cards clicáveis (`onClick` + `clickHint`).
- Botões de IA: abrir o `GlobalCopilot` com a pergunta pré-preenchida (expor um evento/contexto no `Layout`) ou remover (M3).
  **Aceite:** lançar uma pesagem, um manejo atrasado e uma conta vencida faz cada um aparecer na Home sem recarregar manualmente (invalidação de query nas mutações dos módulos).

### F4 — Produto SaaS

- Seletor de período + comparação com período anterior (seta de tendência passa a ser variação real).
- Preferências por usuário no banco; localStorage só cache com chave por tenant+usuário (A8).
- Visão Global para usuário restrito: RPCs por lista de fazendas (A7).
- Layout padrão por perfil (proprietário / gerente / financeiro / campo).
- Checklist de implantação para tenant sem dados.
- Cartão Mercado × Rebanho (valor do rebanho e margem por @).
- Esconder do Studio KPIs sem cálculo (M10); remover `src/pages/Dashboard.tsx` e `panorama-overview` se órfãos (M11).
- Responsivo: KPIs em 2 colunas no celular, "Hoje na fazenda" primeiro; Modo TV preservado.
- Estados de erro por bloco com "tentar novamente" (M7).
  **Aceite:** e2e Playwright `tests/e2e/home.spec.ts` cobrindo: conta vazia (checklist), perfil sem financeiro (nenhum R$ na tela), troca de fazenda (números mudam), celular 375 px.

---

## 5. Integração entre módulos — o que a Home deve refletir

| Lançamento                      | Onde nasce              | Deve mover na Home                                                 |
| ------------------------------- | ----------------------- | ------------------------------------------------------------------ |
| Pesagem                         | Bovinocultura › Pesagem | GMD, gráfico semanal, @ em estoque, valor do rebanho, feed         |
| Compra de animais               | Bovinocultura › Compras | Rebanho, lotação, contas a pagar (pendência), custo de aquisição   |
| Venda / romaneio de embarque    | Romaneios / Vendas      | Rebanho ↓, desfrute, contas a receber, bloqueio se carência        |
| Baixa por morte                 | Animal                  | Rebanho ↓, mortalidade, custo absorvido pelo lote                  |
| Manejo sanitário                | Sanidade                | Estoque de insumo ↓, carência de abate, pendências, custo sanidade |
| Trato / nutrição                | Nutrição / Confinamento | Estoque ↓, custo nutrição → custo por @                            |
| Movimentação de pasto           | Pasto                   | Lotação por pasto, pastos sobrelotados                             |
| Diagnóstico de gestação / parto | Reprodução              | Prenhez, partos previstos, rebanho ↑ (nascimento)                  |
| Abastecimento                   | Frota                   | Estoque de diesel ↓, diesel no mês, custo maquinário               |
| Recebimento de compra           | Compras › Estoque       | Valor de estoque, contas a pagar                                   |
| Baixa de título                 | Financeiro              | Saldo em caixa, vencidos, resultado do mês                         |

Pontos de integração a conferir no código ao implementar (não validados ao vivo):

- As mutações dos módulos invalidam a query `executive_stats`? (hoje a Home depende de `staleTime` de 5 min ou do botão "SINC. DADOS").
- `get_finance_summary` soma títulos cancelados/excluídos.
- `calculate_fleet_consumption` não filtra período nem `deleted_at`.

---

## 6. Teste ao vivo

### 6.1 Resultado (14/12/2026, Fazenda Santa Clara, tela de 460 px)

| Indicador      | Home (`/painel`)                                                                                | Módulo de origem                                                             | Achado                                                                                                                                                                                                                                                                           |
| -------------- | ----------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Lotação        | **2,00 UA/ha** no valor e **0,63 UA/ha** no minigráfico do mesmo card                           | Pastos: **0,00 UA/ha**, 0 de 24 UA (nenhum animal alocado, 20 ha)            | C3 confirmado — três números para a mesma coisa. 2,00 × 20 ha = 40 registros: a Home conta inclusive excluídos.                                                                                                                                                                  |
| Rebanho        | (base do cálculo acima: ~40)                                                                    | Animais: **6 ativos**, 11 saídas (9 abatidos, 2 mortos)                      | C2 confirmado.                                                                                                                                                                                                                                                                   |
| GMD            | **"---" / "Sem pesagens registradas"**, mas o minigráfico do mesmo card marca 0,919 kg em 14/12 | Bovinocultura: **0,919 kg/dia** (9 animais); Pesagens: "---"; Animais: "---" | A2 confirmado, e há divergência **entre os próprios módulos**: os 9 animais do GMD estão ABATIDOS — `get_dashboard_gmd` os conta, `calculate_herd_gmd` não. Decidir a regra (sugestão: GMD do rebanho presente; abatidos entram só no fechamento do lote) e aplicar nas 4 telas. |
| Prenhez        | não aparece                                                                                     | Bovinocultura: 100% (2 de 2)                                                 | C9 confirmado.                                                                                                                                                                                                                                                                   |
| Score corporal | "0.00 avg" sem nenhum ECC lançado                                                               | —                                                                            | A4 confirmado.                                                                                                                                                                                                                                                                   |
| Arroba         | peso ÷ 15                                                                                       | Animais: "≈ 11,8@ viva (30 kg/@)"; Bovinocultura: "rend. 52%"                | C6 confirmado — o resto do sistema já converte certo.                                                                                                                                                                                                                            |
| Custo por @    | "Disponível em breve"                                                                           | Bovinocultura: R$ 56,83/@ e margem R$ 4.161,80/cab                           | A5 confirmado — o dado já existe e está na tela vizinha.                                                                                                                                                                                                                         |
| Atividades     | 20 linhas, metade "Alerta Sanitário: Vacinação pendente"                                        | Fila de manejo real: 2 vacinas, em 16 e 24 dias                              | C1 confirmado.                                                                                                                                                                                                                                                                   |

**Lançamento real feito:** pesagem do animal ZZ14-A1, 412 kg, 14/12/2026, observação
"TESTE AUDITORIA HOME - pode excluir" (excluir em Bovinocultura › Pesagens).

- A pesagem apareceu no topo de "Atividades Recentes" ao abrir a Home — a integração de leitura funciona.
- **Os rótulos dos demais itens se inverteram**: o animal COMPRA-…-009, que era "Pesagem", passou a "Alerta Sanitário: Vacinação pendente"; o …-001 fez o caminho contrário. Prova de que o alerta depende só da posição na lista (C1).
- GMD, projeção de abate e gráfico da Home não mudaram (esperado: primeira pesagem do animal).

**Achados novos, fora da Home, vistos durante o teste** (registrar como itens próprios):

- **N1 — peso atual incoerente:** a lista de Animais mostra ZZ14-A1 com "PESO ATUAL 400 kg (+100)", o seletor da pesagem mostra 300 kg, e a validação acusou "variação muito acentuada (+37,3%)" contra 300. Definir uma única fonte para peso atual.
- **N2 — "Peso total do rebanho 0,4 ton":** após a pesagem, Pesagens soma só o único animal pesado (1 de 6 ativos) e apresenta como peso do rebanho. Animais ativos com peso de cadastro mas sem registro em `pesagens` ficam fora. Mostrar "1 de 6 pesados" ou criar pesagem de entrada no cadastro.
- **N3 — abatido com data de abate futura:** animais com status ABATIDO exibem "Abate: 14/03/2027" e "21/02/2027". Ou é projeção (não deveria aparecer em abatido) ou data errada.
- **N4 — pasto "marcado como em pastejo, mas está vago"**: o sistema detecta, mas não corrige nem oferece ação.
- **N5 — celular:** o aviso de códigos de recuperação (MFA) fica fixo sobre os cards e a lista; há um vão grande entre o cabeçalho e o primeiro card; botões "MODO TV" e "SINC. DADOS" ocupam a primeira dobra inteira antes de qualquer número.
- **N6 — landing page:** cotações via `api.allorigins.win` falham por CORS (erros no console); precisa de proxy próprio.

### 6.2 Roteiro ainda não executado

Não rodei os passos 3, 4 e 6 a 12 abaixo: envolvem baixa por morte, cancelamento de título, saldo
negativo, segundo usuário e perfis restritos — alterações maiores nos dados ou outras contas.

Executar em uma fazenda de teste, anotando o valor da Home **antes e depois** de cada passo e
comparando com o módulo de origem:

1. Anotar Rebanho da Home × `/bovinocultura/dashboard` × lista de animais filtrada por ATIVO (espera-se divergência — C2).
2. Lançar pesagem em 3 animais com pesagem anterior há 30 dias → GMD da Home × Bovinocultura.
3. Lançar pesagem com perda de peso → Home mostra negativo ou "---"? (A2)
4. Dar baixa por morte em 1 animal → Rebanho cai? (C2) Feed mostra a baixa?
5. Abrir "Atividades Recentes" e conferir se os "Alertas Sanitários" correspondem a algum registro de Sanidade (C1).
6. Conta bancária com saldo negativo → card de caixa (A1).
7. Cancelar um título a receber → "EBITDA Projetado" muda? (C7)
8. Registrar abastecimento → card Diesel e estoque de combustível.
9. Trocar de fazenda e ir para Visão Global com um usuário de perfil restrito a uma fazenda (A7).
10. Entrar com perfil sem `financeiro:read` → nenhum valor em R$ na Home (incluindo Valor de Estoque).
11. Outro usuário no mesmo navegador → herda os cards escolhidos? (A8)
12. Celular 375 px e Modo TV.

---

## 7. Ordem recomendada e esforço

| Fase | Conteúdo                            | Risco                   | Tamanho |
| ---- | ----------------------------------- | ----------------------- | ------- |
| F0   | Refatoração estrutural              | baixo                   | médio   |
| F1   | Corrigir números (reuso)            | baixo                   | médio   |
| F2   | RPCs de indicadores e série         | médio (SQL + segurança) | grande  |
| F3   | Pendências, feed, ações rápidas     | médio                   | grande  |
| F4   | Período, perfis, onboarding, mobile | médio                   | grande  |

F0+F1 já eliminam toda informação falsa da tela e alinham a Home aos módulos — é o mínimo antes de
demonstrar o produto para venda. Uma fase por sessão do executor, cada uma com seu commit.

---

# PARTE B — LandingPage pública (`/`)

> Arquivos: `src/pages/LandingPage.tsx`, `src/pages/LandingPage/components/*`,
> `src/pages/LandingPage/hooks/useLandingPageData.tsx`, `index.html`, `public/`.
> **Como foi auditado:** leitura de código. Ao vivo só há uma captura em 400 px antes do login
> (título cortado e cartão flutuante sobrepondo o texto) e os erros de console das cotações. A
> página não foi percorrida no navegador porque, com a sessão logada, `/` redireciona para `/painel`.

## B1. Diagnóstico

A página é bonita e bem estruturada (cotações, herói, módulos, simulador, fluxo, planos,
depoimentos, FAQ, formulário), mas **promete mais do que o produto entrega e usa números e
depoimentos inventados**. Para um SaaS isso é risco jurídico (publicidade enganosa — CDC art. 37) e
comercial: o produtor testa por 14 dias, não encontra o que leu e cancela. A página também não foi
adaptada para celular, que é de onde o produtor rural acessa.

## B2. Achados

### Críticos — promessa sem lastro ou dado inventado

| #   | Onde                                                          | Problema                                                                                                                                                                                                                                                                                                          | Correção                                                                                                                                 |
| --- | ------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| L1  | `FeaturesSection.tsx` L63-64                                  | **Módulo "Agrícola & Solo"** (talhões, plantios, pulverizações, safra) anunciado como um dos "8 módulos". **Não existe** rota nem página agrícola no sistema (`src/pages`, `src/routes`).                                                                                                                         | Remover, ou marcar "em breve". Trocar "8 módulos" pelo número real.                                                                      |
| L2  | `FAQSection.tsx` L21-22; `FeaturesSection` L79; planos padrão | **"Conectamos via Open Finance com BB, Itaú, Bradesco, Sicredi, Cresol e BTG"**. No código a conciliação é por **importação de extrato (OFX)** (`extratoParser.ts`); não há integração Open Finance.                                                                                                              | Texto real: "Importe o extrato do banco (OFX) e o sistema concilia".                                                                     |
| L3  | `FAQSection.tsx` L33-34                                       | **"Emite NF-e, CT-e e MDF-e"**. Não encontrei transmissão à SEFAZ (nenhuma função de servidor em `supabase/functions`; `Invoices.tsx` L728 fala em "cancelamento interno, sem SEFAZ").                                                                                                                            | Confirmar com o dono do produto. Se não transmite: "Controle de notas de entrada e saída" e remover CT-e/MDF-e.                          |
| L4  | Features L59, Workflow L65, planos padrão, depoimento         | **"Pesagem RFID automática", "integração direta com balanças e bastões RFID"**. Há campo de RFID no cadastro e botão "Configurar balança", mas não há leitura por porta serial/Bluetooth no navegador.                                                                                                            | Verificar o que a configuração de balança faz de fato e descrever só isso.                                                               |
| L5  | Features L69; plano "Telemetria completa de frota JD/Case"    | Telemetria aparece só como campo de cadastro de máquina.                                                                                                                                                                                                                                                          | Remover "telemetria JD/Case"; manter "horímetro, abastecimento e ordens de serviço".                                                     |
| L6  | `WorkflowSection.tsx` L262-263                                | **"App mobile incluído — Android e iOS"**. O produto é PWA (`vite-plugin-pwa`); não há app nativo.                                                                                                                                                                                                                | "Instale no celular (PWA) — funciona em Android e iPhone".                                                                               |
| L7  | `FeaturesSection.tsx` L49-52                                  | **"430+ fazendas ativas", "280.000+ animais", "87%", "240 h/mês"** fixos no código.                                                                                                                                                                                                                               | Tirar, ou ler números reais agregados (RPC pública) quando forem defensáveis.                                                            |
| L8  | `FAQSection.tsx` L41-57                                       | **Depoimentos fictícios** com nome, estado e resultados em reais ("desvio de R$ 38 mil", "94% de acerto").                                                                                                                                                                                                        | Remover até ter depoimento real autorizado por escrito; seção oculta se a lista vier vazia.                                              |
| L9  | `index.html` L48-52                                           | **Nota 4,8 com 120 avaliações** em dado estruturado (JSON-LD) sem avaliações reais; `price: 0`. Viola a política do Google para dados estruturados.                                                                                                                                                               | Remover `aggregateRating`; preço conforme planos.                                                                                        |
| L10 | `HeroSection` L464-512; tela de login                         | Cartões "4.820 cab.", "1,42 kg/dia", "R$ 2,4M", "14,8 L/h" com selo "DADOS EM TEMPO REAL".                                                                                                                                                                                                                        | Rotular "Exemplo ilustrativo".                                                                                                           |
| L11 | `useLandingPageData.tsx` L17-25, L100-160                     | **Cotações falsas quando a busca falha** — e ela falha sempre (proxy público `allorigins` bloqueado por CORS, visto no console): a faixa mostra "Boi gordo R$ 286,40/@" fixo, enquanto o próprio sistema tem CEPEA a R$ 395,00. Além disso usa contrato futuro de 12 meses à frente rotulado como "Boi Gordo B3". | Ler de `market_quotes` (a mesma fonte do módulo Mercado) por RPC pública com cache; sem dado, esconder a faixa. Mostrar data da cotação. |
| L12 | `SystemSettingsContext` L70; `FAQSection` L283                | WhatsApp padrão **5511999999999** (número fictício) usado no botão "Agendar demonstração" quando o admin não configurou.                                                                                                                                                                                          | Sem número configurado, esconder o botão (o flutuante já faz isso).                                                                      |
| L13 | `LandingPage.tsx` (bloco vídeo)                               | Vídeo padrão é `youtube.com/embed/dQw4w9WgXcQ` (não é do produto); imagem padrão é foto de banco de imagens.                                                                                                                                                                                                      | Sem conteúdo configurado, não renderizar a seção.                                                                                        |

### Altos — conversão, LGPD e segurança

| #   | Onde                                        | Problema                                                                                                                                                                                                                                                                                                                    | Correção                                                                                                                                                                                                                                                                   |
| --- | ------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------- | ------------------------------------------------------------------------------ |
| L14 | toda a página                               | **Sem adaptação a celular**: zero `@media` em `LandingPage.css` e nos componentes; grades fixas `repeat(4,1fr)` e `1fr 1fr`, simulador com coluna de 280 px, seções com `padding: 100px 40px`, menu sem versão hambúrguer.                                                                                                  | Mover estilos inline para CSS com breakpoints (≤ 480, ≤ 768, ≤ 1024); menu móvel; grades 1–2 colunas.                                                                                                                                                                      |
| L15 | `LeadFormSection.tsx`                       | Formulário coleta nome, e-mail e telefone **sem aviso de privacidade nem consentimento** (LGPD); sem proteção contra robôs (política de inserção anônima `WITH CHECK (true)`, sem captcha, honeypot ou limite); telefone sem máscara/validação; erro técnico do banco exibido ao visitante; ninguém é avisado do lead novo. | Checkbox de consentimento com link para `/privacidade`; honeypot + Turnstile; limite por IP (função de servidor); máscara de telefone; mensagem de erro amigável; aviso por e-mail/push ao comercial; campo "nº de cabeças" para qualificar.                               |
| L16 | `LandingPage.tsx` L62-104                   | Google Analytics e Pixel do Facebook carregados **sem banner de consentimento de cookies**.                                                                                                                                                                                                                                 | Banner de cookies; só injetar após aceite.                                                                                                                                                                                                                                 |
| L17 | `FooterSection.tsx`                         | Rodapé **sem links para Termos e Privacidade** (as rotas `/termos` e `/privacidade` existem), sem CNPJ, razão social, e-mail ou endereço.                                                                                                                                                                                   | Incluir; são requisitos de confiança e do CDC para venda online.                                                                                                                                                                                                           |
| L18 | `useLandingPageData.tsx` L232-262, L266-322 | Se a consulta de planos falhar ou vier vazia, a página mostra **três planos com preços inventados** (R$ 499 / 999 / 2.499) e recursos que não existem.                                                                                                                                                                      | Em erro, mostrar "Consulte os planos" + contato. Nunca preço de fallback.                                                                                                                                                                                                  |
| L19 | `PricingSection.tsx` L262-301               | Trial promete "sem limitações" e "usuários e animais ilimitados"; conferir com a regra do servidor (`20261208180000_limites_do_plano_e_trial_expirado_no_servidor.sql`). Destaque "mais popular" é decidido por **nome contendo "pro"/"precision"/"diamond"** (um plano "Produtor" vira popular).                           | Alinhar texto ao limite real; coluna `is_featured` em `saas_plans`.                                                                                                                                                                                                        |
| L20 | `PricingSection.tsx`                        | Planos em carrossel horizontal com barra oculta: o visitante não vê todos os preços nem compara; sem opção anual; não diz o que acontece após os 14 dias; sem tabela comparativa.                                                                                                                                           | Grade com todos os planos visíveis, alternância mensal/anual, tabela de comparação, "sem fidelidade / cancele quando quiser" se for verdade.                                                                                                                               |
| L21 | `index.html` L64, `public/`                 | SEO fraco: título "Tauze ERP v5.0                                                                                                                                                                                                                                                                                           | Gestão Inteligente" (sem a palavra-chave), **sem `og:image`, `canonical`, `robots.txt`, `sitemap.xml`**; página renderizada só no navegador (buscadores e prévias de WhatsApp veem HTML vazio); descrição e palavras-chave trocadas por JavaScript depois do carregamento. | Título "Software de gestão de fazenda e pecuária de corte | Tauze"; imagem social 1200×630; pré-renderizar `/` no build; robots e sitemap. |

### Médios

- **L22** `src/pages/LandingPage.dark-premium.tsx` (2.041 linhas) é uma segunda landing não usada por nenhuma rota. Remover.
- **L23** Estilos inline em todos os componentes (3.800 linhas): sem `:hover`/`:focus` reais, difícil de manter. Botões do carrossel sem `aria-label`; emojis como ícones.
- **L24** `dangerouslySetInnerHTML` com o código de incorporação de vídeo vindo das configurações: aceitar só URL do YouTube/Vimeo e montar o `iframe` no código.
- **L25** "Suporte prioritário VIP 24/7", "Implantação em 7 dias com migração incluída", "Backup automático": compromissos operacionais — manter só o que a empresa consegue cumprir.
- **L26** Chamadas de ação inconsistentes: "Começar teste completo", "Teste gratuito", "Solicitar demonstração gratuita", "Acessar o ERP agora". Padronizar em duas: **"Testar grátis por 14 dias"** (principal) e **"Falar com especialista"** (secundária).
- **L27** Sem medição de funil: nenhum evento em clique de plano, envio de formulário ou WhatsApp.
- **L28** O plano escolhido viaja como **nome** na URL (`/cadastro?plan=<nome>`); renomear o plano no admin quebra o vínculo. Usar `id`/slug.

## B3. O que a página deveria vender (visão de quem vive a fazenda)

O produto real tem diferenciais fortes que a página **não mostra**, enquanto anuncia o que não tem:

1. **Custo por @ e margem por cabeça contra o CEPEA do dia** (visto ao vivo: R$ 56,83/@, margem R$ 4.161,80/cab). É o número que o pecuarista mais quer e quase nenhum concorrente entrega.
2. **Carência de abate que bloqueia o embarque** — segurança sanitária e de exportação.
3. **Lotação por pasto contra a capacidade de suporte**, com alerta de sobrepastejo.
4. **Confinamento com trato, custo de dieta e GMD por lote.**
5. **Reprodução**: prenhez por último diagnóstico, partos previstos.
6. **LCDPR** pronto para o contador.
7. **Compra → estoque → custo do animal → financeiro** sem redigitar.

Proposta de estrutura: herói com uma frase de resultado ("Saiba quanto custa cada arroba que você
produz") + captura **real** do sistema → 3 dores (planilha, não saber o custo, perder carência) →
módulos reais com capturas reais → como funciona a implantação → planos → perguntas → formulário.
Segmentar por perfil: cria, recria/engorda, confinamento.

## B4. Fases de execução (LandingPage)

**L-F1 — Verdade e conformidade (urgente, antes de divulgar o site)**
L1 a L13, L16, L17, L18. Tudo que é remoção ou troca de texto, mais banner de cookies e rodapé legal.
Regra para o executor: **cada afirmação da página precisa apontar para uma funcionalidade existente**;
na dúvida, remover e listar a pendência para o dono do produto.
_Aceite:_ nenhuma cotação, número, depoimento ou preço fixo no código; faixa de cotações lê
`market_quotes`; console sem erros na página pública.

**L-F2 — Celular e conversão**
L14, L15, L19, L20, L26, L28. CSS responsivo, formulário de lead completo, planos em grade.
_Aceite:_ Playwright em 375, 768 e 1280 px sem rolagem horizontal; envio de lead com e sem
consentimento; Lighthouse móvel ≥ 90 em desempenho e acessibilidade.

**L-F3 — Aquisição**
L21, L27 e a reestruturação de conteúdo da seção B3 com capturas reais.
_Aceite:_ prévia correta ao colar o link no WhatsApp; HTML da página contém o texto sem executar
JavaScript; eventos de funil registrados.

**L-F4 — Limpeza**
L22, L23, L24.

## B5. Ordem geral recomendada (Parte A + Parte B)

1. **L-F1** — tira do ar o que expõe a empresa (promessas e dados inventados).
2. **F0 + F1** — a Home para de mostrar informação falsa.
3. **L-F2** — a página passa a converter no celular.
4. **F2, F3** — a Home vira ferramenta de trabalho.
5. **L-F3, F4, L-F4**.

Pendências que dependem de resposta do dono do produto, não do executor: L3 (emissão fiscal), L4
(balança/RFID), L19 (limites reais do trial), L25 (compromissos de suporte e implantação).
