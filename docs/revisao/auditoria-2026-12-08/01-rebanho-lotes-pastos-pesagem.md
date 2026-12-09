# Auditoria 2026-12-08 — Bloco 01: Rebanho, Lotes, Pastos e Pesagem

Escopo: `src/pages/Bovinocultura/` (Animais, Lotes, Pastos, Pesagem), formulários e modais que essas telas abrem,
utilitários zootécnicos e tudo o que essas telas gravam no banco (RPCs, gatilhos, views).
Método: leitura do código atual (branch `main`, HEAD `3edf8b4`) e das definições **vivas** do banco
(`pg_get_functiondef`, `pg_policies`, `pg_indexes`, `information_schema`), só com SELECT. Nada foi alterado.
Onde o texto diz "banco vivo", a evidência veio da definição lida no banco em 2026-12-08, não das migrations.

## Resumo

- **Nota de prontidão do bloco: 5,5 / 10.**
- O que está sólido: importação de rebanho (validação linha a linha, limite do plano no servidor), baixa com causa
  obrigatória, pesagem (faixas, variação, duplicidade no dia, exclusão lógica, fila offline), regras de lote no servidor
  (sexo, capacidade, rastreabilidade), carência de pasto no gatilho, permissão por tela na interface e nas tabelas.
- O que impede vender como ERP pecuário sério:
  1. **Lote e pasto são dimensões desligadas** (REB-02): pôr o animal no lote não o põe no pasto do lote; a lotação em
     UA/ha fica errada sem ninguém perceber (10 dos 14 animais do banco já estão divergentes).
  2. **Custo do animal no dossiê é calculado errado** (REB-01): rateio pelo número de cabeças de hoje e sem olhar o
     período em que o animal esteve no lote.
  3. **Não existe data de entrada** (REB-05): rebanho já existente não consegue lançar pesagens antigas e "dias na
     fazenda" conta a partir do dia do cadastro.
  4. **Curral**: o campo "Bastão RFID" procura pelo brinco visual (REB-07); não há apartação, castração nem desmama.
  5. **Furos de permissão no servidor** (REB-03): cinco RPCs de movimentação aceitam perfil só-leitura.
  6. **Não há evolução de rebanho** (REB-15, REB-42): o fechamento mensal só conta eventos; falta saldo inicial +
     nascimentos + compras − mortes − vendas = saldo final, por categoria e era.
- Parte do que as memórias de 06–07/12 davam como corrigido **não está no código** (castração, categoria manual,
  validação de genealogia, flags de modal não persistentes, "Pronto p/ abate" só para animal de corte): entram aqui
  como achados.
- Contagem: 2 P0, 17 P1, 22 P2, 5 P3 (46 achados).

## Inventário de telas, modais e botões

Situação: **ok** (funciona e a regra está correta) · **com defeito** (faz algo errado) · **incompleto** (funciona, mas
falta regra/integração para uso sério) · **decorativo** (existe na tela e não produz efeito real).

### Animais (`/bovinocultura/animal`)

| Tela | Modal / ação | O que faz | Situação | Achado |
| --- | --- | --- | --- | --- |
| AnimalManagement | KPIs (Total, Peso médio, Saídas, GMD) | `get_animal_stats` + `calculate_herd_gmd` | incompleto (GMD de 30 dias) | REB-14 |
| AnimalManagement | Abas Todos / Ativos / Em Embarque / Em Trânsito / Abatidos | filtro de status no servidor | com defeito ("Todos" mistura mortos e vendidos; sem aba de baixas) | REB-20 |
| AnimalManagement | Busca | `ilike` em brinco, raça, categoria, RFID | com defeito (placeholder promete "lote"; não busca nome) | REB-39 |
| AnimalManagement | Chip "Ocultando animais em carência" | filtro `em_carencia_abate=false`, ligado por padrão | com defeito (inventário esconde animais por padrão) | REB-20 |
| AnimalManagement | Botão Novo Animal → `AnimalForm` | INSERT em `animais` + pesagem de entrada | com defeito (nome/fornecedor/NF/doador não gravam; sem data de entrada; categoria manual ignorada) | REB-05, REB-21, REB-22, REB-23 |
| AnimalManagement | Editar → `AnimalForm` | UPDATE direto em `animais` | com defeito (muda lote/pasto sem histórico nem regra) | REB-04 |
| AnimalManagement | Manejo (linha) → `QuickManejoModal` | pesagem ou manejo sanitário | com defeito (aceita animal morto/vendido) e incompleto (só 2 tipos) | REB-09, REB-35 |
| AnimalManagement | Manejo em Massa (seleção) | idem, até 500 animais | incompleto | REB-35 |
| AnimalManagement | Registrar baixa → `AnimalBaixaModal` | `rpc_baixar_animal` | incompleto (sem estorno, sem peso/valor, sem integração) | REB-12 |
| AnimalManagement | Excluir | `rpc_soft_delete_animal` | com defeito (RPC não confere permissão `delete`) | REB-31 |
| AnimalManagement | Importar rebanho → `AnimalImportModal` | `rpc_importar_animais` em blocos de 200 | incompleto | REB-37 |
| AnimalManagement | Romaneio → `RomaneioEmbarqueModal` | cria romaneio (outro bloco) | com defeito (toast afirma NF emitida) | REB-38 |
| AnimalManagement | Filtros avançados → `AnimalFilterModal` | status, sexo, lote, raça, peso mínimo, carência | incompleto (sem categoria, pasto, idade, origem, TRANSFERIDO) | REB-39 |
| AnimalManagement | Exportar CSV / XLSX / PDF | todas as páginas do filtro | ok | — |
| AnimalManagement | Selecionar todos do filtro | carrega todas as páginas | ok | — |
| AnimalManagement | Dossiê (olho) | navega para `/animal/:id` | ok | — |
| AnimalForm | Seção Identificação | brinco, nome, RFID, sexo, nascimento/idade, status, raça, pelagem, peso | com defeito (nome não grava; Quarentena sem saída; sem castrado) | REB-08, REB-10, REB-21, REB-40 |
| AnimalForm | Seção Localização | fazenda, lote, pasto | com defeito | REB-02, REB-04 |
| AnimalForm | Seção Origem e Genealogia | nascido / comprado / doação | com defeito (fornecedor, NF e doador descartados; genealogia sem validação) | REB-21, REB-24 |
| AnimalForm | Seção Classificação | categoria (auto ou manual), finalidade | com defeito (manual não vale) | REB-11, REB-22 |
| AnimalDetail | KPIs (Peso, GMD, Previsão de abate, Segurança sanitária) | cálculo no cliente | com defeito (GMD com outra janela; carência com outra regra) | REB-14, REB-26 |
| AnimalDetail | Selo "Pronto p/ Abate" | mostra para todo animal sem carência | com defeito | REB-27 |
| AnimalDetail | Editar | UPDATE direto, lista fechada de campos | com defeito (lote/pasto/nome mudados no formulário são descartados sem aviso) | REB-04, REB-21 |
| AnimalDetail | Novo manejo → `QuickManejoModal` | pesagem / sanidade | com defeito (animal fora do rebanho) | REB-09 |
| AnimalDetail | Rastreabilidade (QR) → `RastreabilidadeModal` | genealogia e QR interno | incompleto (genealogia é texto) | REB-24 |
| AnimalDetail | Exportar PDF | jsPDF | com defeito (fazenda sempre "Visão Geral"; "BRINCO ATIVO" em animal morto) | REB-44 |
| AnimalDetail | Bloco financeiro / Extrato → `CostStatementModal` | custo por categoria e resultado | com defeito (rateio errado) | REB-01 |
| AnimalDetail | Linha do tempo | `get_animal_timeline` | com defeito (mostra eventos excluídos; não mostra movimentações nem baixa) | REB-28 |
| AnimalBaixaModal | Tipo (Morte / Descarte / Abate interno / Roubo-extravio), data, causa, observação | grava status e `baixa_*` | incompleto | REB-12 |
| AnimalImportModal | Baixar modelo, escolher arquivo, prévia, importar, relatório de erros | validação local + RPC | incompleto | REB-37 |
| OnboardingChecklist | 6 passos calculados (só no Dashboard) | contagens `head:true` | ok | — |

### Lotes (`/bovinocultura/lote`)

| Tela | Modal / ação | O que faz | Situação | Achado |
| --- | --- | --- | --- | --- |
| LotManagement | KPIs e abas Ativos / Pendentes / Finalizados / Arquivados | handler `lotes` | ok | — |
| LotManagement | Novo lote / Editar → `LotForm` | INSERT/UPDATE em `lotes` | incompleto (pasto do lote não move animais; campos de NF duplicam Compras) | REB-02, REB-36 |
| LotManagement | Associar animais → `AssignToLoteForm` | RPC `assign_animals` | com defeito (sem permissão no servidor; lista corta em 1.000; não põe no pasto do lote) | REB-02, REB-03, REB-29 |
| LotManagement | Remanejar → `RelocateForm` | RPC `relocate_animals_idem` (fila offline) | com defeito (idem; entre fazendas deixa pasto antigo; carência com regra própria) | REB-02, REB-03, REB-17, REB-26, REB-29, REB-30 |
| LotManagement | Processar lote pendente → `ProcessarLoteModal` | RPC `processar_lote_pendente` | com defeito (sem permissão; quantidade recebida digitada é descartada) | REB-03, REB-36 |
| LotManagement | Detalhes → `LoteDetalhesModal` | resumo, alertas, 30 movimentações, maquinário | incompleto (sem resultado econômico) | REB-18 |
| LotManagement | Ver animais → `AnimalListModal` | lista do lote | ok | — |
| LotManagement | Finalizar lote | UPDATE status FINALIZADO (lote vazio) | incompleto (sem fechamento) | REB-18 |
| LotManagement | Arquivar / Reativar | UPDATE status | ok | — |
| LotManagement | Excluir | exclusão lógica (bloqueada com animais) | ok | — |
| LotManagement | Filtros → `LotFilterModal`, Exportar | datas, finalidade, ocupação, uniformidade | ok | — |

### Pastos (`/bovinocultura/pasto`)

| Tela | Modal / ação | O que faz | Situação | Achado |
| --- | --- | --- | --- | --- |
| PastureManagement | KPIs (Área, Média lotação, Descanso, Capacidade) | `get_paddock_lotation_summary` | com defeito na origem (lotação depende de `animais.pasto_id`) | REB-02 |
| PastureManagement | `PastureAlerts` | superlotação, seca, troca de piquete, carência, adubação | incompleto (rotação teórica; alerta de 90 dias sem adubo é ruído) | REB-19, REB-33 |
| PastureManagement | Novo pasto / Editar → `PastureForm` | INSERT/UPDATE em `pastos`, KML | ok | — |
| PastureManagement | Associar animais → `AssignToPastoForm` | UPDATE direto em `animais` em blocos + histórico + auditoria | com defeito (não atômico; exige permissão de outra tela) | REB-13 |
| PastureManagement | Remanejar → `PastureRelocateForm` | idem | com defeito (idem; não move por lote) | REB-02, REB-13 |
| PastureManagement | Manejo / Rotação → `PastureManejoForm` | UPDATE status/datas + linha em `audit_logs` | incompleto (sem insumo, dose, custo, estoque) | REB-16 |
| PastureManagement | Reforma → `PastureRenovationForm` | RPC `register_pasture_renovation_step` | incompleto (baixa de estoque direta; custo não chega ao pasto) | REB-41 |
| PastureManagement | Histórico → `HistoryModal` | lê `audit_logs` | incompleto (não usa `pasto_movimentacoes`) | REB-13, REB-19 |
| PastureManagement | Excluir | exclusão lógica (gatilho bloqueia com animais) | ok | — |
| PastureManagement | Filtros → `PastureFilterModal`, Exportar | status, capim, área, UA, adubação | ok | — |
| PastureDetalhesManejo | Linhas do card (piquete, degradação, seca, custo, maquinário) | cálculo puro | incompleto (piquete é calendário teórico) | REB-19 |

### Pesagem (`/bovinocultura/pesagem`)

| Tela | Modal / ação | O que faz | Situação | Achado |
| --- | --- | --- | --- | --- |
| WeightManagement | KPIs e lista com GMD vs. pesagem anterior | handler `pesagens` | incompleto (janela de GMD) | REB-14 |
| WeightManagement | Aba Performance do lote | `get_lot_weight_performance` | com defeito (lote atual do animal; média simples; só ATIVO) | REB-14, REB-34 |
| WeightManagement | Nova pesagem / Editar → `WeightForm` | INSERT/UPDATE `pesagens` (com ECC) | incompleto (sem jejum/tipo; data anterior ao cadastro recusada) | REB-05, REB-34 |
| WeightManagement | Pesagem em massa → `BatchWeightModal` | lista do lote, balança, CSV, fila offline | com defeito ("Bastão RFID" procura brinco visual) e incompleto (sem apartação) | REB-07, REB-35 |
| WeightManagement | Balança → `ScaleConfigModal` | Bluetooth / serial, 4 marcas | incompleto (não validado em aparelho) | REB-46 |
| WeightManagement | Excluir | `rpc_soft_delete_pesagem` | ok | — |
| WeightManagement | Histórico do animal, Filtros → `WeightFilterModal`, Exportar | — | ok | — |

---

## Achados

### REB-01 — Custo do animal no dossiê é rateado pelo número de cabeças de hoje e ignora o período em que ele esteve no lote

- Severidade: P0
- Tipo: regra de negócio
- Onde: `src/pages/Bovinocultura/AnimalDetail.tsx:247-317` (montagem de `miscellaneous`), `:1530-1545` e `:1655-1682` (totais e "Resultado (Lucro)"); tabela `movimentacoes_estoque`; view `vw_frota_estadias_lote`; view `vw_custeio_cabeca_diario`.
- Hoje: o dossiê busca todas as saídas de estoque (`tipo='SAIDA'`) de **todos os lotes por onde o animal já passou**, sem filtro de data (`:251-267`), e divide cada uma pelo número de animais que estão no lote **agora** (`loteCounts`, `:285-304`; `custoFinal / heads`, `:306-312`). Um animal que entrou no lote em novembro paga o sal consumido em março; um lote que tinha 100 cabeças e hoje tem 10 joga em cada animal 10 vezes o custo real; lote vazio divide por 1. A view `vw_custeio_cabeca_diario` do banco vivo, que seria a alternativa, usa `quantidade_consumida * 1` como custo de nutrição, `sum(0)` como sanidade e R$ 1,50 fixo por dia como custo fixo — não serve de fonte.
- Na fazenda: custo por cabeça e por arroba é o número que decide vender ou segurar o boi. Rateio de consumo coletivo é por **cabeça-dia de permanência** no período do consumo; qualquer outra base distorce o resultado de quem entrou tarde ou ficou num lote que encolheu.
- Correção:
  1. Migration `20261218100000_custo_do_animal_por_estadia.sql`: criar a view `vw_estadias_lote` com o corpo atual de `vw_frota_estadias_lote` (animal, lote, `ini`, `fim`) e fazer `vw_frota_estadias_lote` virar `SELECT * FROM vw_estadias_lote` (mantém a Frota funcionando).
  2. Na mesma migration, criar `get_custo_animal(p_animal_id uuid) RETURNS jsonb` (`SECURITY DEFINER`, confere `auth_helpers.get_auth_tenant()` e `fn_pode_modulo('bovinocultura_animais','read')`) devolvendo `{compra, nutricao, sanidade, reproducao, diversos, total, itens:[...]}`:
     - `compra` = `animais.valor_compra`;
     - `nutricao` = `sum(nutricao_animais.valor_total_consumido)` do animal;
     - `sanidade` = `sum(sanidade_animais.valor_total_aplicado)` cujo `sanidade.deleted_at IS NULL` e `status <> 'CANCELADO'`;
     - `reproducao` = `sum(eventos_reprodutivos.custo)` com `deleted_at IS NULL`, excluindo eventos referenciados por `[REF:<id>]` em `sanidade.observacao` (regra que hoje está em `AnimalDetail.tsx:319-333`);
     - `diversos` = saídas de estoque com `animal_id = p_animal_id` (valor integral) **mais**, para cada saída com `lote_pecuario_id` e sem `animal_id`, `quantidade * custo_unitario / N`, onde a saída só entra se existir estadia do animal naquele lote com `ini <= data_movimentacao::date <= fim`, e `N` = número de animais com estadia naquele lote cobrindo a mesma data (mínimo 1).
  3. `AnimalDetail.tsx`: apagar as consultas de `movimentacoes_estoque`/contagem (`:247-317`) e os dois `reduce` de total; usar `supabase.rpc('get_custo_animal')` em uma `useQuery` e exibir os valores devolvidos. `CostStatementModal` recebe `itens` da RPC.
  4. Não usar `vw_custeio_cabeca_diario` em tela nenhuma; registrar no relatório de custeio (outro bloco) que ela tem constantes inventadas.
- Critério de aceite: lote L com 10 animais; saída de estoque de R$ 1.000 para o lote em D; em D+5 remanejar 8 animais para outro lote; em D+6 associar o animal X ao lote L. Dossiê de um dos 2 que ficaram: diversos = R$ 100 (não R$ 500). Dossiê de X: diversos = R$ 0. Dossiê de um dos 8 que saíram: R$ 100.
- Esforço: M — Confiança: confirmada no código

### REB-02 — Lote e pasto são dimensões desligadas: a lotação em UA/ha fica errada

- Severidade: P0
- Tipo: integração
- Onde: RPCs `assign_animals`, `relocate_animals`, `processar_lote_pendente` (banco vivo: só fazem `UPDATE animais SET lote_id`); gatilho `update_lot_and_animals_farm` (só propaga `fazenda_id`); `src/components/Forms/AssignToLoteForm.tsx:661`, `RelocateForm.tsx:849`, `PastureRelocateForm.tsx:776-800`, `AssignToPastoForm.tsx:806-822`; `src/pages/Bovinocultura/LotManagement.tsx:505` (`lotes.pasto_id`); handler `pastagens` em `src/hooks/report-handlers/bovinocultura.ts:482-516`.
- Hoje: o lote tem "pasto do lote" (`lotes.pasto_id`), mostrado nos formulários de Associar e Remanejar, mas pôr o animal no lote não altera `animais.pasto_id`; trocar o pasto do lote também não move os animais; remanejar de pasto não olha lote. A lotação (UA/ha, superlotação, capacidade na seca) é calculada por `animais.pasto_id`. No banco vivo, 10 dos 14 animais ativos estão num pasto diferente do pasto do seu lote (`lote_pasto_dif=10`). Para piorar, "Rotação de pasto" aparece como **motivo de remanejamento de lote** (`RelocateForm.tsx:52`), induzindo a trocar o animal de lote para representar troca de pasto.
- Na fazenda: o lote é o grupo de manejo e anda junto; "o lote 3 saiu do Mangueirão e foi para o Retiro" é a movimentação mais frequente da fazenda. Se o vaqueiro lança só o lote (o que o sistema sugere), todo indicador de pasto fica zerado ou velho e o alerta de superlotação nunca dispara.
- Correção (decisão de modelo: **o pasto do animal acompanha o lote, salvo exceção explícita**):
  1. Migration `20261218110000_lote_e_pasto_andam_juntos.sql`:
     - função interna `fn_mover_animais_pasto(p_tenant uuid, p_animal_ids uuid[], p_pasto_destino uuid, p_data date, p_motivo text)`: atualiza `animais.pasto_id` (o gatilho `trg_valida_pasto_animal` continua validando reforma/carência) e grava `pasto_movimentacoes` (origem, destino, `data_saida = data_entrada = p_data`), tudo na mesma transação;
     - em `assign_animals`, `relocate_animals` e `processar_lote_pendente`: depois do `UPDATE ... SET lote_id`, se o lote de destino tem `pasto_id` e o parâmetro novo `p_manter_pasto boolean DEFAULT false` é falso, chamar `fn_mover_animais_pasto` para os animais movidos cujo pasto difere;
     - nova RPC `mover_lote_de_pasto(p_lote_id uuid, p_pasto_destino uuid, p_data date, p_motivo text)`: confere tenant e `fn_pode_modulo('bovinocultura_pastos','write')`, atualiza `lotes.pasto_id`, move todos os animais ATIVO/QUARENTENA do lote com `fn_mover_animais_pasto`, põe o pasto de destino em `grazing` se estava `resting`, e devolve `{movidos, pasto_origem_vazio}`;
     - trocar o gatilho `update_lot_and_animals_farm` para **não** alterar mais `fazenda_id` dos animais em silêncio quando `lotes.pasto_id` muda por UPDATE direto: nesse caso levantar erro "Use Mover lote de pasto" se o lote tiver animais.
  2. `LotManagement.tsx`: novo botão "Mover de pasto" no card e na linha do lote ativo (permissão `bovinocultura_pastos` write), abrindo modal simples (pasto de destino com os mesmos bloqueios de `motivoPastoBloqueado`, data ≤ hoje, motivo de `MOTIVOS_REMANEJAMENTO`) que chama `mover_lote_de_pasto`.
  3. `LotForm.tsx`: em edição de lote com animais, o campo "Pasto" fica somente leitura com o texto "Use Mover de pasto".
  4. `AssignToLoteForm.tsx` / `RelocateForm.tsx`: quando o lote de destino tem pasto, mostrar "Os animais irão para o pasto <nome>" e uma caixa "Manter no pasto atual" (envia `p_manter_pasto`). Remover "Rotação de pasto" da lista de motivos de lote.
  5. `PastureRelocateForm.tsx`: acrescentar filtro por lote na lista de animais e um aviso quando a seleção cobre o lote inteiro ("Mover o lote inteiro atualiza também o pasto do lote"), chamando `mover_lote_de_pasto` nesse caso.
  6. Script de saneamento (só SELECT + relatório para o dono decidir): listar animais com `pasto_id` diferente do `lotes.pasto_id`.
- Critério de aceite: associar 5 animais sem pasto a um lote com pasto P → card do pasto P mostra +5 cabeças e a UA correspondente; "Mover de pasto" do lote para Q → P perde e Q ganha os 5, `pasto_movimentacoes` tem 5 linhas com origem P e destino Q, `lotes.pasto_id = Q`; mover para pasto em reforma é recusado sem alterar nada.
- Esforço: G — Confiança: confirmada no código

### REB-03 — Cinco RPCs de movimentação não conferem a permissão do perfil (perfil só-leitura move animais e grava pesagem)

- Severidade: P1
- Tipo: SaaS
- Onde: banco vivo: `assign_animals`, `relocate_animals`, `relocate_animals_idem`, `processar_lote_pendente`, `rpc_bulk_animal_management`, `rpc_apply_bulk_management` — todas `SECURITY DEFINER`, com `EXECUTE` para `authenticated` (as cinco primeiras também para `anon`).
- Hoje: as quatro RPCs de lote conferem só `fn_tenant_autorizado(p_tenant_id)`. `rpc_bulk_animal_management` e `rpc_apply_bulk_management` conferem só o tenant e fazem `UPDATE animais SET lote_id/pasto_id`, `INSERT pesagens` e `INSERT sanidade` (com status `'Concluído'`, fora do padrão `REALIZADO`, sem baixa de estoque). Como são `SECURITY DEFINER`, passam por cima das políticas das tabelas. Nenhuma tela chama as duas últimas (código morto no banco).
- Na fazenda: o perfil "peão/consulta" com leitura consegue, pela API, trocar animais de lote e inserir pesagens; a segregação de função vendida no plano não existe para essas operações.
- Correção: migration `20261218120000_rpcs_de_movimentacao_exigem_permissao.sql`:
  1. `DROP FUNCTION` de `rpc_bulk_animal_management(uuid, uuid[], uuid, numeric, date)` e `rpc_apply_bulk_management(uuid, uuid, uuid[], text, jsonb)` (conferir antes com `grep -rn` em `src/` e `supabase/functions/` que ninguém chama; hoje não há chamada em `src/`).
  2. No início de `assign_animals`, `relocate_animals` e `processar_lote_pendente`: `IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes','write') THEN RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.'); END IF;` (`relocate_animals_idem` herda por chamar `relocate_animals`).
  3. `REVOKE EXECUTE ... FROM anon, public` e `GRANT EXECUTE ... TO authenticated` nas quatro.
- Critério de aceite: com usuário de perfil `{"bovinocultura":["read"]}`, `supabase.rpc('assign_animals', …)` devolve `success:false` com a mensagem; com `write` funciona; `supabase.rpc('rpc_apply_bulk_management', …)` devolve "function not found".
- Esforço: P — Confiança: confirmada no código

### REB-04 — Editar o animal muda lote e pasto por UPDATE direto (sem histórico e sem regra); no dossiê a mesma edição é descartada em silêncio

- Severidade: P1
- Tipo: defeito
- Onde: `src/pages/Bovinocultura/AnimalManagement.tsx:377-395` (UPDATE com `camposEditaveis`, que inclui `lote_id`, `pasto_id`, `fazenda_id`); `src/components/Forms/AnimalFormSections/LocationSection.tsx:61-132` (campos habilitados em edição); `src/pages/Bovinocultura/AnimalDetail.tsx:495-534` (payload sem `lote_id`/`pasto_id`).
- Hoje: pela lista, trocar o lote ou o pasto no formulário de edição grava direto em `animais`: não cria linha em `historico_movimentacao_animal` nem em `pasto_movimentacoes`, não passa por `fn_lote_validar_entrada` (sexo, capacidade, rastreabilidade, status do lote). Pelo dossiê, o mesmo formulário aceita a troca, mostra "Animal atualizado com sucesso" e não grava lote nem pasto.
- Na fazenda: o histórico de permanência é a base do rateio de custo (REB-01, e do maquinário por cabeça-dia em `vw_frota_estadias_lote`) e da rastreabilidade. Movimentação sem registro deixa buraco no histórico e custo no lote errado.
- Correção:
  1. `LocationSection.tsx`: nova prop `isEdit`; quando verdadeira, Fazenda, Lote e Pasto ficam `disabled` com a legenda "Para mudar, use Remanejar (Lotes) ou Remanejar (Pastos)". `AnimalForm.tsx` passa `isEdit={!!initialData}`.
  2. `AnimalManagement.tsx:380-386`: acrescentar `lote_id`, `pasto_id` e `fazenda_id` à lista de campos removidos na edição.
  3. `AnimalDetail.tsx:517-519`: remover o bloco que grava `fazenda_id`.
  4. Unificar as duas edições: extrair de `AnimalManagement.handleSubmit` uma função `montarPayloadAnimal(formData, modo)` em `src/utils/animalUtils.ts` e usá-la nas duas telas (resolve também REB-21 e REB-22 no dossiê).
  5. Migration `20261218130000_animais_movimentacao_so_por_rpc.sql`: gatilho `BEFORE UPDATE OF lote_id, pasto_id ON animais` que, quando `auth.uid() IS NOT NULL` e `pg_trigger_depth() = 1` (UPDATE vindo direto do cliente, não de RPC), levanta "Mudança de lote/pasto só pelas telas de remanejamento". Depende de REB-13 (pasto passar a usar RPC) — aplicar depois dela.
- Critério de aceite: abrir Editar de um animal: Lote e Pasto desabilitados; `supabase.from('animais').update({lote_id: X})` pelo console é recusado; Remanejar continua funcionando e gera histórico.
- Esforço: M — Confiança: confirmada no código

### REB-05 — Não existe data de entrada do animal: pesagem antiga é recusada e "dias na fazenda" conta do dia do cadastro

- Severidade: P1
- Tipo: regra de negócio
- Onde: tabela `animais` (banco vivo: não há coluna `data_entrada`); gatilho `fn_valida_data_pesagem` (entrada = `lotes_compra.data_compra` ou `animais.created_at`); view `vw_animais_metricas_dashboard` (`computed_days_on_farm = now() - created_at`); `rpc_importar_animais` (grava `created_at = data_pesagem` para contornar); `src/pages/Bovinocultura/AnimalManagement.tsx:405-425` (pesagem de entrada com a data de hoje); `WeightManagement.tsx:1071-1119`.
- Hoje: fazenda que adota o sistema com o gado já no pasto cadastra o animal hoje; qualquer pesagem com data anterior é recusada ("anterior à entrada do animal na fazenda"). "Dias na fazenda" começa em zero para o rebanho inteiro. A importação falsifica `created_at` com a data da pesagem da planilha, e o cadastro manual grava a pesagem de entrada sempre com a data de hoje. `computed_gain` (peso atual − peso inicial) é exibido como ganho desde uma entrada que não é a real.
- Na fazenda: data de entrada é dado básico de ficha (nascimento para o nascido, chegada para o comprado). Sem ela não há GMD de permanência, custo por dia, idade de entrada, nem migração do histórico de pesagens da planilha — a primeira coisa que o cliente novo tenta fazer.
- Correção:
  1. Migration `20261218140000_animais_data_entrada.sql`: `ALTER TABLE animais ADD COLUMN data_entrada date`; backfill = `COALESCE(lotes_compra.data_chegada, lotes_compra.data_compra, CASE WHEN origem ILIKE 'nasc%' THEN data_nascimento END, (created_at AT TIME ZONE 'America/Sao_Paulo')::date)`; `CHECK (data_entrada IS NULL OR data_nascimento IS NULL OR data_entrada >= data_nascimento) NOT VALID`.
  2. `fn_valida_data_pesagem`: `v_entrada := COALESCE(a.data_entrada, lc.data_compra, created_at::date)`; manter a regra de alargar pela primeira pesagem existente.
  3. Recriar `vw_animais_metricas_dashboard` trocando `computed_days_on_farm` para `((now() AT TIME ZONE 'America/Sao_Paulo')::date - COALESCE(a.data_entrada, a.created_at::date))` e expondo `a.data_entrada`.
  4. `rpc_importar_animais`: aceitar `data_entrada` por linha (padrão: `data_nascimento` se origem começa com "nasc", senão `data_pesagem`, senão hoje); gravar em `data_entrada` e **parar** de sobrescrever `created_at`. `rpc_concluir_compra_animais` grava `data_entrada = p_data_chegada`; `reproducao_criar_bezerro` grava `data_entrada = data do parto`.
  5. `AnimalForm`: novo campo "Data de entrada na fazenda *" (padrão hoje; ao escolher origem "Nascido" copia a data de nascimento; `max = hoje`; `min = data_nascimento`). `AnimalManagement.handleSubmit` envia `data_entrada` e usa essa data (não hoje) na pesagem de entrada (`:409-418`).
  6. `animalImport.ts`: coluna `data_entrada` em `IMPORT_COLUMNS`, aliases `entrada`, `data_de_entrada`, `chegada`; validação: não futura, não anterior ao nascimento, `data_pesagem >= data_entrada`.
  7. `WeightManagement.buscarEntradaAnimal`: ler `data_entrada`.
- Critério de aceite: cadastrar animal com data de entrada 01/03/2025 e peso 200; lançar pesagem de 01/06/2025 com 260 kg: aceita; "dias na fazenda" na lista bate com hoje − 01/03/2025; pesagem de 01/02/2025 é recusada citando 01/03/2025.
- Esforço: M — Confiança: confirmada no código

### REB-06 — Brinco de manejo é único para sempre no tenant (vendidos e mortos seguram o número)

- Severidade: P1
- Tipo: regra de negócio
- Onde: banco vivo: índice `ux_animais_tenant_brinco ON animais (tenant_id, brinco) WHERE deleted_at IS NULL`; `src/components/Forms/AnimalForm.tsx:654-677` (checagem de duplicidade); `rpc_importar_animais` (erro "Já existe um animal com este brinco no rebanho").
- Hoje: um brinco usado por animal VENDIDO, ABATIDO ou MORTO continua bloqueado; e o mesmo número não pode existir em duas fazendas do mesmo tenant.
- Na fazenda: brinco de manejo é numeração interna que se repete a cada safra (bezerros 001–800 todo ano) e entre fazendas. Único de verdade é a identificação oficial (SISBOV/PNIB) e o chip. Depois de dois anos de uso o cliente não consegue cadastrar a bezerrada sem inventar prefixo.
- Correção: migration `20261218150000_brinco_unico_so_no_rebanho_vivo.sql`:
  1. `DROP INDEX ux_animais_tenant_brinco`; criar `ux_animais_brinco_rebanho_vivo ON animais (tenant_id, COALESCE(fazenda_id, '00000000-0000-0000-0000-000000000000'::uuid), upper(btrim(brinco))) WHERE deleted_at IS NULL AND status IN ('ATIVO','QUARENTENA','EM_EMBARQUE','EM_TRANSITO')`. Rodar antes um SELECT de duplicados nesse novo critério.
  2. `rpc_importar_animais` e `AnimalForm.handleBrincoBlur`: mesma condição (status do rebanho vivo e mesma fazenda).
  3. Onde a tela identifica animal fora do rebanho só pelo brinco (dossiê, histórico, busca), mostrar brinco + ano de nascimento ou data de saída para desambiguar.
- Critério de aceite: baixar o animal 100 como morto; cadastrar novo animal 100 na mesma fazenda: aceito; cadastrar um terceiro 100 com o segundo ainda ativo: recusado; RFID repetido continua recusado.
- Esforço: P — Confiança: confirmada no código

### REB-07 — O campo "Bastão RFID" da pesagem em massa procura pelo brinco visual; a leitura do bastão nunca encontra o animal

- Severidade: P1
- Tipo: defeito
- Onde: `src/components/Modals/BatchWeightModal.tsx:522-561` (`handleRfidScan` compara só `r.brinco`), `:313-315` (o SELECT nem traz `brinco_eletronico`), rótulo em `:1467`.
- Hoje: o texto lido é comparado com o brinco visual (igual ou "contém"). O bastão envia os 15 dígitos do chip (ex.: `076000012345678`), que não estão em `brinco`: resultado "Brinco RFID … não encontrado neste lote".
- Na fazenda: o bastão é justamente o que elimina a leitura visual no tronco. Anunciar "Curral Smart (Balança / RFID)" e não casar o chip derruba a demonstração na primeira pesagem.
- Correção:
  1. `BatchWeightModal.tsx:313-315`: incluir `brinco_eletronico` no SELECT e no tipo da linha (também no cache offline de animais).
  2. `handleRfidScan`: `const digitos = soDigitos(query)` (de `utils/sisbov.ts`); se `digitos.length === 15`, procurar `soDigitos(r.brinco_eletronico) === digitos`; senão, regra atual por brinco. Aceitar também leitura com espaços ou prefixo de leitor.
  3. Não encontrado no lote selecionado: consultar `animais` do tenant por RFID/brinco (pesáveis) e, se existir, oferecer "Animal do lote <nome>. Incluir nesta pesagem?" (acrescenta a linha).
  4. Com balança conectada e peso estável, ao casar o animal preencher o peso e manter o foco no campo do bastão (fluxo ler → pesar → próximo, sem mouse).
  5. Teste unitário de `handleRfidScan` extraído para função pura (`localizarAnimalPorLeitura(rows, texto)`).
- Critério de aceite: animal com `brinco_eletronico = 076 0000 1234 5678` no lote; colar `076000012345678` no campo e Enter: foco vai para a linha dele; chip de animal de outro lote: aparece a oferta de inclusão.
- Esforço: P — Confiança: confirmada no código

### REB-08 — Animal cadastrado manualmente como "Quarentena" nunca sai da quarentena

- Severidade: P1
- Tipo: defeito
- Onde: `src/components/Forms/AnimalFormSections/BasicInfoSection.tsx:239-277` (status de entrada Ativo/Quarentena; travado na edição "Apenas via Manejo"); `AnimalManagement.tsx:380-386` (edição descarta `status`); banco vivo `liberar_quarentena_vencida` (só libera animal com `lote_compra_id` de compra concluída); `assign_animals`/`relocate_animals` (exigem `status = 'ATIVO'`).
- Hoje: quem escolhe "Quarentena" no cadastro manual não tem como voltar o animal para ATIVO: a edição não grava status, o Manejo Rápido só tem pesagem e sanidade, e a liberação automática ignora animal sem compra. O animal não entra em lote nem em romaneio.
- Na fazenda: quarentena é período com prazo (entrada de animal de fora, suspeita sanitária); precisa de data de fim e de liberação por quem responde pela sanidade.
- Correção:
  1. Migration `20261218160000_quarentena_com_prazo.sql`: `ALTER TABLE animais ADD COLUMN quarentena_ate date`; RPC `rpc_definir_quarentena(p_tenant_id, p_animal_ids uuid[], p_ate date, p_motivo text)` e `rpc_liberar_quarentena(p_tenant_id, p_animal_ids uuid[], p_motivo text)` (permissão `bovinocultura_sanidade` write; só ATIVO↔QUARENTENA; grava `audit_logs`); estender `liberar_quarentena_vencida` para também liberar `status='QUARENTENA' AND lote_compra_id IS NULL AND quarentena_ate <= hoje`.
  2. `AnimalForm`: ao escolher "Quarentena", exigir "Quarentena até" (padrão hoje + 14 dias).
  3. `AnimalManagement`: na barra de seleção e na linha, botões "Colocar em quarentena" e "Liberar da quarentena" (visíveis conforme o status), chamando as RPCs com confirmação.
- Critério de aceite: cadastrar animal em quarentena até amanhã; hoje "Associar ao lote" não o lista; clicar "Liberar da quarentena": vira ATIVO e passa a ser listado; outro animal com prazo vencido é liberado sozinho ao abrir a tela.
- Esforço: M — Confiança: confirmada no código

### REB-09 — Pesagem e manejo sanitário são aceitos em animal morto, vendido ou abatido

- Severidade: P1
- Tipo: defeito
- Onde: `src/pages/Bovinocultura/AnimalManagement.tsx:1311-1322` e `:1498-1510` (botão Manejo sem condição de status), `:791-804` (manejo em massa); `AnimalDetail.tsx:1156-1160` (Novo manejo); `QuickManejoModal.tsx:187-275`; banco vivo: gatilhos de `pesagens` (`fn_valida_data_pesagem`, `fn_valida_tenant_do_animal`) não olham `animais.status` nem `baixa_data`.
- Hoje: na aba "Todos" (que lista mortos e vendidos, REB-20) o botão Manejo abre para qualquer linha; a pesagem é gravada e o gatilho `trg_sincroniza_peso_animal` altera `peso_atual` de um animal que já saiu. Para sanidade individual, `register_health_event` não mostra checagem de status do animal (precisa de teste), o que baixaria estoque para animal morto. `WeightForm` e `BatchWeightModal` já filtram com `FILTRO_ANIMAL_PESAVEL`; o Manejo Rápido não.
- Na fazenda: evento depois da saída é erro de digitação (brinco trocado). Tem que ser barrado na origem, senão o peso de venda e o custo do animal mudam depois de fechado.
- Correção:
  1. `AnimalManagement.tsx`: mostrar o botão Manejo só se `animalPodeReceberBaixa(item.status)` (ATIVO/QUARENTENA); em `abrirManejoEmMassa`, filtrar a seleção pelo mesmo critério e avisar quantos foram desconsiderados. `AnimalDetail.tsx`: esconder "Novo manejo" quando o animal está fora do rebanho (mesma condição do selo "Saiu em…").
  2. Migration `20261218170000_eventos_so_em_animal_no_rebanho.sql`: em `fn_valida_data_pesagem` (INSERT, ou UPDATE que muda data/animal), buscar `status, baixa_data` do animal e recusar quando `baixa_data IS NOT NULL AND NEW.data_pesagem > baixa_data` ("Pesagem posterior à saída do animal em dd/mm/aaaa") ou quando o status é VENDIDO/ABATIDO/MORTO/DESCARTADO/EXTRAVIADO/TRANSFERIDO sem `baixa_data`. Mesma regra em `register_health_event` para `animal_id` informado e manejo `REALIZADO`.
- Critério de aceite: baixar animal como morto em 05/12; tentar pesagem em 06/12 pela API: recusada; pesagem retroativa em 01/12: aceita; botão Manejo não aparece na linha dele.
- Esforço: P — Confiança: confirmada no código (pesagem); suspeita (sanidade individual)

### REB-10 — Castração não tem tela: a coluna `castrado` nunca é gravada

- Severidade: P1
- Tipo: lacuna funcional
- Onde: coluna `animais.castrado` (banco vivo: 0 animais marcados); `src/utils/animalUtils.ts:55-65` (regra de Touro depende de `castrado`); nenhum formulário grava o campo (busca por `castrado` em `src/components` e `src/pages` sem escrita).
- Hoje: a regra de categoria e a view leem `castrado`, mas nenhuma tela o altera. Castração só pode ser descrita como texto livre de cirurgia na Sanidade.
- Na fazenda: inteiro x castrado define categoria (touro, garrote inteiro, boi), manejo (não mistura inteiro com fêmea), preço (bonificação de castrado) e idade de abate. É manejo de curral feito em massa, na desmama ou na entrada da recria.
- Correção:
  1. `AnimalForm` (seção Classificação): para macho, alternador "Inteiro / Castrado" e "Data da castração" (opcional).
  2. Migration `20261218180000_castracao_e_manejos_de_curral.sql`: `ALTER TABLE animais ADD COLUMN data_castracao date`; RPC `rpc_registrar_castracao(p_tenant_id, p_animal_ids uuid[], p_data date, p_metodo text, p_observacao text)` — permissão `bovinocultura_animais` write; só machos ATIVO/QUARENTENA; grava `castrado=true`, `data_castracao`; insere um registro em `sanidade` (tipo `CIRURGIA`, título "Castração", status `REALIZADO`, sem produto) por animal para aparecer na linha do tempo.
  3. `QuickManejoModal`: terceira aba "Castração" (data, método: cirúrgica / burdizzo / elastrador / imunocastração), visível quando a seleção tem machos inteiros; fêmeas e castrados são desconsiderados com aviso.
  4. Importação: coluna `castrado` (S/N).
  5. `calculateAnimalCategory` (ver REB-11) passa a usar o campo.
- Critério de aceite: selecionar 3 machos e 1 fêmea → Manejo em massa → Castração: 3 gravados, 1 ignorada com aviso; a lista mostra a categoria recalculada; a linha do tempo de cada um mostra "Castração".
- Esforço: M — Confiança: confirmada no código

### REB-11 — Categorização: novilha pesada vira "Vaca", macho inteiro de corte vira "Boi Magro" e não há faixa etária (era)

- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/utils/animalUtils.ts:43-94` (`calculateAnimalCategory`), `:122-138` (`categoriaDoAnimal`); padrões em `src/constants/livestock.ts:441-443` (`pesoBoiGordo` 500, `pesoVaca` 450, `idadeVaca` 36).
- Hoje: (a) fêmea com peso acima de `pesoVaca` vira "Vaca" mesmo com 14 meses e sem parto (`:85`); (b) macho acima de 24 meses só é "Touro" se a finalidade começar com "Reprod"; inteiro com finalidade Corte vira "Boi Magro"/"Boi Gordo"; (c) macho de 12–24 meses é sempre "Garrote", castrado ou não; não existem "Novilho" nem "Bezerro desmamado"; (d) não há a classificação por faixa etária (0–12, 13–24, 25–36, acima de 36 meses, por sexo) usada na declaração de rebanho, na GTA e na conversa com comprador.
- Na fazenda: novilha gorda e vaca têm preço e destino diferentes; chamar novilha de vaca pelo peso estraga estoque por categoria e projeção de receita. Vaca é quem pariu; na falta de registro de parto, o critério defensável é idade. A era é a língua comum de órgão de defesa, frigorífico e leilão.
- Correção (regra exata, em `calculateAnimalCategory`):
  - Fêmea: `partos > 0` → **Vaca**; senão `idade > idadeVaca` (padrão 36 meses) → **Vaca**; senão `idade <= 12` → **Bezerra**; senão **Novilha**. Remover o critério de peso para fêmea. Sem idade conhecida: `N/I`.
  - Macho: `idade <= 12` → **Bezerro**; `12 < idade <= 24` → **Garrote** (inteiro) ou **Novilho** (castrado); `idade > 24`: inteiro com finalidade de reprodução → **Touro**; castrado → **Boi Gordo** se `peso >= pesoBoiGordo`, senão **Boi Magro**; inteiro com finalidade diferente de reprodução → **Boi Gordo**/**Boi Magro** pelo mesmo critério de peso, mas exposto com o sufixo "(inteiro)" na lista. Sem idade: `peso >= pesoBoiGordo` → Boi Gordo; senão `N/I`.
  - Acrescentar `eraDoAnimal(sexo, idadeMeses)` → `'0-12' | '13-24' | '25-36' | '+36'` e exibir "Era" na lista, na exportação e como filtro (REB-39).
  - Atualizar `CATEGORIAS_CALCULADAS`, `CATEGORIAS_MASCULINAS` em `animalImport.ts` ("novilho") e os testes de `animalUtils`.
  - Remover `pesoVaca` de `BovinoculturaSettingsTab` (ou manter só como referência de descarte) e do texto de ajuda.
- Critério de aceite: fêmea de 14 meses com 470 kg e sem parto aparece como Novilha; macho de 18 meses castrado aparece como Novilho; macho de 30 meses inteiro com finalidade Reprodução aparece como Touro; exportação traz a coluna Era.
- Esforço: M — Confiança: confirmada no código

### REB-12 — Baixa de animal: sem estorno, sem peso nem valor, "Descarte" tratado como saída e nenhum reflexo em custo, estoque ou financeiro

- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/pages/Bovinocultura/components/AnimalBaixaModal.tsx:22-32`, `:86-111`, `:250-252`; `src/utils/animalUtils.ts:155-160` (`TIPOS_BAIXA`); banco vivo `rpc_baixar_animal`.
- Hoje: a baixa grava status, data, tipo, causa e observação e tira o animal do lote e do pasto. Não há: desfazer ("A baixa não tem botão de desfazer nesta tela"); peso na baixa; valor (abate para consumo, indenização de seguro); laudo/foto; validação da data contra o último evento do animal (só contra nascimento e futuro); doação; e "Descarte" é um tipo de saída que vira status `DESCARTADO`.
- Na fazenda: (a) descarte é **decisão** (vaca vazia, touro velho) e o animal continua no pasto até ser vendido ou abatido — baixar como "descartado" some com o animal do rebanho sem receita; (b) morte errada precisa ser desfeita (acontece toda semana: brinco trocado); (c) o custo acumulado do animal morto é perda do lote e tem que aparecer no resultado; (d) abate para consumo é saída com peso e valor (rancho de funcionários); (e) roubo exige boletim de ocorrência, morte de animal segurado exige laudo.
- Correção:
  1. `TIPOS_BAIXA`: remover `DESCARTE`; acrescentar `DOACAO` (status `VENDIDO`, valor zero). "Descarte" passa a ser marcação: botão "Marcar para descarte" que grava `finalidade = 'Descarte'` (campo já existe) com motivo; a lista ganha selo "DESCARTE" e filtro. Para os registros antigos `DESCARTADO`, manter leitura.
  2. Migration `20261218190000_baixa_com_peso_valor_e_estorno.sql`: `ALTER TABLE animais ADD COLUMN baixa_peso_kg numeric, baixa_valor numeric, baixa_documento text`; `rpc_baixar_animal` ganha `p_peso_kg`, `p_valor`, `p_documento`; valida `p_data >=` maior data entre última pesagem, último manejo `REALIZADO`, último evento reprodutivo e `data_entrada`; guarda em `audit_logs.old_data` o `lote_id`/`pasto_id` de cada animal. Nova `rpc_estornar_baixa(p_tenant_id, p_animal_ids uuid[], p_motivo text)`: permissão `bovinocultura_animais` delete; só para status MORTO/EXTRAVIADO/ABATIDO com `baixa_tipo` preenchido e sem romaneio; mês não fechado; volta para ATIVO, limpa `baixa_*`, devolve ao lote/pasto anteriores se ainda estiverem ativos e aceitarem (senão deixa sem lote), grava histórico "ESTORNO DE BAIXA".
  3. `AnimalBaixaModal`: campos "Peso (kg)" (obrigatório no abate interno), "Valor (R$)" (abate interno e indenização), "Nº do laudo / B.O."; lista de causas de morte configurável em `categorias_sistema` (módulo `causas_morte`).
  4. Dossiê do animal fora do rebanho: botão "Desfazer baixa" (com confirmação e motivo).
  5. Integração de custo: em `financeiro_custo_por_lote` (bloco Financeiro) e no fechamento do lote (REB-18), somar o custo acumulado (`get_custo_animal`, REB-01) dos animais com `baixa_tipo IN ('MORTE','ROUBO_EXTRAVIO')` como linha "Perdas (mortes e extravios)" do último lote do animal.
- Critério de aceite: baixar por morte e desfazer: animal volta ATIVO no mesmo lote e pasto, com duas linhas de histórico; baixa com data anterior à última pesagem é recusada; "Descarte" não aparece mais como tipo de baixa e "Marcar para descarte" mantém o animal no rebanho com selo.
- Esforço: G — Confiança: confirmada no código

### REB-13 — Movimentação de pasto é feita no navegador, em várias gravações soltas, e depende de permissão de outra tela; o histórico gravado nunca é lido

- Severidade: P1
- Tipo: defeito
- Onde: `src/components/Forms/AssignToPastoForm.tsx:796-900`, `PastureRelocateForm.tsx:770-880`, `pastureOccupancy.ts:74-122`; políticas de `animais` (escrita exige `bovinocultura_animais` write); tabela `pasto_movimentacoes` (banco vivo: 0 linhas; só há INSERT em `pastureOccupancy.ts:86`, nenhuma leitura em `src/`).
- Hoje: associar ou remanejar de pasto faz, em sequência e sem transação: UPDATE em `animais` em blocos de 100, INSERT em `pasto_movimentacoes`, UPDATE do status do pasto, um `logAudit` geral e **um `logAudit` por animal** em paralelo (500 animais = 500 requisições, além do gatilho `tr_audit_elite` que já audita). Falha no meio deixa animais movidos sem histórico (o código só avisa). A tela libera o botão com `bovinocultura_pastos` write, mas o UPDATE em `animais` exige `bovinocultura_animais` write: com perfil só de pastos, a política devolve zero linhas sem erro e a tela diz "eles já foram alocados em outro pasto". E o histórico em `pasto_movimentacoes` não aparece em tela nenhuma (o "Histórico" do pasto lê `audit_logs`).
- Na fazenda: movimentação é o lançamento mais frequente e é feito do curral, com sinal ruim. Tem que ser uma operação só, que entra inteira ou não entra, e o histórico de ocupação é o que mede descanso do pasto.
- Correção:
  1. Migration `20261218200000_mover_animais_de_pasto_rpc.sql`: RPC `mover_animais_de_pasto(p_chave text, p_tenant_id uuid, p_animal_ids uuid[], p_pasto_origem uuid, p_pasto_destino uuid, p_data date, p_motivo text)` — `SECURITY DEFINER`; confere tenant e `fn_pode_modulo('bovinocultura_pastos','write')`; idempotente por `operacao_idempotencia` (mesmo padrão de `relocate_animals_idem`); valida `p_data <= hoje`, destino diferente da origem, destino do mesmo tenant e fazenda dos animais; usa `fn_mover_animais_pasto` (REB-02); ajusta status do destino (`resting` → `grazing`) e devolve `{movidos, ignorados, origem_vazia}`. Um único `audit_logs` de resumo.
  2. `AssignToPastoForm` e `PastureRelocateForm`: trocar o laço de UPDATE + `registrarMovimentacoesPasto` + `logAudit` por animal por uma chamada à RPC; manter confirmações e a pergunta de "colocar a origem em descanso"; ligar à fila offline como o remanejamento de lote (`guardarRemanejamento`).
  3. `HistoryModal` do pasto e dossiê do animal: nova consulta em `pasto_movimentacoes` (entradas e saídas com data, quantidade agrupada por dia/motivo) — ver REB-19 e REB-28.
  4. Remover `registrarMovimentacoesPasto` e `atualizarStatusPasto` de `pastureOccupancy.ts` quando não houver mais uso.
- Critério de aceite: remanejar 300 animais gera 1 requisição de gravação; com perfil `bovinocultura_pastos:["read","write"]` e sem escrita em animais, o remanejamento funciona; derrubar a rede no meio não deixa movimentação parcial; `pasto_movimentacoes` tem 300 linhas.
- Esforço: M — Confiança: confirmada no código

### REB-14 — GMD tem quatro janelas e fórmulas diferentes; a de 30 dias não serve para gado a pasto e não há intervalo mínimo

- Severidade: P1
- Tipo: regra de negócio
- Onde: banco vivo `calculate_herd_gmd` e `calculate_lotes_gmd` (pares cuja pesagem final caiu nos últimos **30** dias); `vw_animais_metricas_dashboard` (últimos **90** dias, `dias > 0`, faixa ±5 kg/dia); `get_lot_weight_performance` (último par de cada animal, **média simples**, faixa ±3, só `status='ATIVO'`); `src/pages/Bovinocultura/AnimalDetail.tsx:696-709` (primeira × última pesagem); handler `lotes` (`bovinocultura.ts:2085-2110`, média simples do GMD de 90 dias de cada animal); `src/utils/zootecnia.ts:121` (limite 3) x view (limite 5).
- Hoje: o mesmo rebanho mostra GMD diferente em Animais (KPI de 30 dias e coluna de 90), Lotes (média de 90), Pesagem (último par) e dossiê (vida toda). Fazenda que pesa a cada 60–90 dias (o normal na recria a pasto) fica com "---" no KPI na maior parte do ano. Duas pesagens com 1 dia de diferença geram GMD (basta `dias > 0`).
- Na fazenda: variação de enchimento do trato digestivo é de 3% a 5% do peso vivo; GMD individual com intervalo menor que ~21 dias é ruído. O indicador do lote é ganho total ÷ animal-dias (ponderado), no período entre as duas últimas pesagens coletivas, e precisa dizer de quando a quando.
- Correção:
  1. Migration `20261218210000_gmd_regra_unica.sql`: função `fn_gmd_animais(p_tenant uuid, p_animal_ids uuid[], p_janela_dias int, p_min_intervalo int)` que devolve por animal `ganho_kg`, `dias`, `data_ini`, `data_fim` somando os pares consecutivos com `dias >= p_min_intervalo`, `abs(ganho/dias) <= 3` e pesagem final dentro da janela; reescrever `calculate_herd_gmd`, `calculate_lotes_gmd`, a lateral da view e `get_lot_weight_performance` para usá-la, sempre com **GMD do grupo = soma(ganho) ÷ soma(dias)**.
  2. Parâmetros em `fazendas.configuracoes.pecuaria` (e em `resolverParametrosPecuaria`): `gmdJanelaDias` (padrão **120**, faixa 30–365) e `gmdIntervaloMinimoDias` (padrão **21**, faixa 1–60; confinamento pode baixar para 14). Campo novo em `BovinoculturaSettingsTab`.
  3. `utils/zootecnia.ts`: `computeGmd` devolve `null` quando o intervalo é menor que o mínimo; `GMD_MAX_PLAUSIVEL` passa a ser a única constante (3), usada também no SQL.
  4. Dossiê: manter "desde a entrada" como segundo número, rotulado ("GMD de permanência"), e mostrar como principal o da janela.
  5. Todo KPI/coluna de GMD mostra o período usado ("GMD · 12/09 a 05/12 · 84 dias"). Remover os textos fixos "30 dias"/"90d".
- Critério de aceite: lote pesado em 01/09 e 01/12: Animais, Lotes, Pesagem e dossiê mostram o mesmo GMD para o mesmo recorte; duas pesagens com 3 dias de intervalo não geram GMD; KPI do rebanho não fica "---" 31 dias depois da última pesagem.
- Esforço: G — Confiança: confirmada no código

### REB-15 — O fechamento mensal do rebanho não é uma evolução de rebanho e trava pouca coisa

- Severidade: P1
- Tipo: regra de negócio
- Onde: banco vivo `rebanho_fechar_periodo` (resumo: `cabecas_ativas`, `pesagens_mes`, `manejos_mes`, `eventos_reprodutivos_mes`), gatilhos `fn_rebanho_periodo_aberto` (só em `pesagens`, `sanidade`, `eventos_reprodutivos`) e `fn_rebanho_periodo_baixa_animal`; `src/pages/Admin/RebanhoPeriodTab.tsx`.
- Hoje: fechar o mês guarda quantos animais estão ATIVO **no momento do clique** (não no último dia do mês; QUARENTENA fica fora) e a contagem de eventos. Não guarda saldo inicial, nascimentos, compras, transferências, mortes, vendas, abates nem mudança de era. O mês fechado não trava cadastro de animal com entrada retroativa, movimentação de lote/pasto, compra nem romaneio.
- Na fazenda: evolução de rebanho (saldo inicial + nascimentos + compras + transferências recebidas − mortes − vendas − abates − transferências enviadas = saldo final), por categoria/era e por fazenda, é o relatório que fecha o estoque de animais com o contador, o banco (penhor pecuário) e o órgão de defesa. Sem ele o fechamento é carimbo.
- Correção (depende de REB-05 para a data de entrada):
  1. Migration `20261218220000_evolucao_de_rebanho.sql`: função `rebanho_evolucao(p_fazenda_id uuid, p_ini date, p_fim date) RETURNS jsonb` com, por sexo e era (era calculada na data final): `saldo_inicial` (animais com `data_entrada < p_ini` e sem saída antes de `p_ini`), `nascimentos` (`origem` nascido e `data_entrada` no período), `compras` (com `lote_compra_id`), `outras_entradas`, `transferencias_entrada/saida`, `mortes`, `vendas`, `abates`, `extravios` (por `baixa_tipo`/status e `baixa_data` no período), `saldo_final`, e `diferenca = saldo_inicial + entradas − saídas − saldo_final` (tem de ser 0). Data de saída = `baixa_data`.
  2. `rebanho_fechar_periodo`: gravar em `resumo` o resultado de `rebanho_evolucao` do mês e recusar o fechamento se `diferenca <> 0`.
  3. Estender a trava de mês fechado: gatilho em `animais` (INSERT/UPDATE de `data_entrada`), `historico_movimentacao_animal` (`data_movimentacao`), `pasto_movimentacoes` (`data_entrada`), usando `fn_rebanho_periodo_aberto`.
  4. Tela nova "Evolução do rebanho" em Bovinocultura (rota `/bovinocultura/evolucao`, permissão `bovinocultura_animais` read): período, fazenda, tabela por era × sexo com as colunas acima, exportação CSV/XLSX/PDF. `RebanhoPeriodTab` mostra o resumo gravado.
- Critério de aceite: mês com 100 no início, 10 nascimentos, 20 compras, 2 mortes e 30 vendas: tela e resumo do fechamento mostram 98 no final e diferença 0; lançar movimentação de lote com data no mês fechado é recusado.
- Esforço: G — Confiança: confirmada no código

### REB-16 — Manejo de pastagem só grava uma linha de auditoria: sem produto, dose, área, custo nem baixa de estoque

- Severidade: P1
- Tipo: integração
- Onde: `src/components/Forms/PastureManejoForm.tsx:164-222` (UPDATE de `status`/`data_ultima_fertilizacao`/`carencia_ate` em `pastos` + `logAudit`); não existe tabela de manejos de pasto.
- Hoje: "Lançar manejo" (Adubação, Calagem, Roçada, Herbicida, Defensivo) registra tipo, data, carência e observação dentro de `audit_logs`. Não informa produto, quantidade, dose por hectare, área tratada, máquina, custo; não baixa o insumo do estoque; não gera custo para o pasto. Só a Reforma tem insumo e custo.
- Na fazenda: adubação de manutenção e controle de invasoras são os maiores custos da pastagem. Sem eles o custo por hectare e por UA é digitado à mão (`custo_manutencao_ha_ano`) e o estoque de adubo/herbicida nunca baixa.
- Correção:
  1. Migration `20261218230000_pasto_manejos.sql`: tabela `pasto_manejos (id, tenant_id, fazenda_id, pasto_id, tipo, data_manejo, area_tratada_ha, produto_id, deposito_id, quantidade, unidade, dose_por_ha, custo_unitario, custo_total, maquina_id, horas_maquina, carencia_dias, observacoes, created_by, created_at, deleted_at)` com políticas por `fn_pode_modulo('bovinocultura_pastos', …)`; RPC `registrar_manejo_pasto(p_payload jsonb)` transacional: insere o manejo; se há `produto_id`, baixa o estoque pela mesma rotina usada pelas outras saídas (`registrar_movimentacao_estoque`, origem `MANEJO_PASTO`, custo = custo médio do produto); atualiza `pastos.data_ultima_fertilizacao`/`carencia_ate`/`status` com as regras que hoje estão em `PastureManejoForm.tsx:164-185`; grava um resumo em `audit_logs`.
  2. `PastureManejoForm`: campos Produto (do estoque, opcional), Depósito, Quantidade (ou Dose/ha × Área tratada, padrão = área do pasto), Máquina e horas (opcional), custo calculado; passar a chamar a RPC.
  3. `custoDoPasto` (`utils/pastagem.ts`): somar `pasto_manejos.custo_total` dos últimos 12 meses como "manutenção realizada" ao lado do valor digitado; `PastureDetalhesManejo` mostra os dois.
  4. Histórico do pasto lê `pasto_manejos`.
- Critério de aceite: lançar adubação de 2.000 kg de ureia do depósito X num pasto de 20 ha: estoque baixa 2.000 kg, o manejo aparece no histórico com 100 kg/ha e custo total, e o card mostra o custo de manutenção realizado.
- Esforço: G — Confiança: confirmada no código

### REB-17 — Remanejar para lote de outra fazenda deixa o animal no pasto da fazenda antiga e só pede uma caixa "GTA confirmada"

- Severidade: P1
- Tipo: regra de negócio
- Onde: banco vivo `relocate_animals` (só `UPDATE animais SET lote_id`), gatilho `update_animal_farm_from_lot` (troca `fazenda_id`), `historico_movimentacao_animal.requer_gta/gta_confirmada`; `src/components/Forms/RelocateForm.tsx:626-644`, `:791-794`.
- Hoje: no modo "todas as fazendas", remanejar para lote de outra fazenda troca `fazenda_id` pelo gatilho, mas `pasto_id` continua apontando para o pasto da fazenda de origem (o gatilho de pasto só roda quando `pasto_id` muda). A exigência de GTA é um booleano; não se guarda número, série, emissão, validade, nem peso ou transporte. Existe um segundo caminho para o mesmo fato: romaneio do tipo TRANSFERENCIA.
- Na fazenda: transferência entre propriedades é trânsito de animais: exige GTA (com número e validade), nota de remessa quando as inscrições são diferentes, e muda o saldo de rebanho das duas fazendas. Dois caminhos com regras diferentes garantem divergência entre saldo e documentos.
- Correção:
  1. `relocate_animals`: quando `v_requer_gta` for verdadeiro, **recusar** com "Transferência entre fazendas é feita pelo Romaneio (tipo Transferência), que registra GTA e transporte." `RelocateForm`: no modo global, listar no destino só lotes da mesma fazenda do lote de origem e mostrar essa orientação com link para Romaneios. Remover o estado `requerGTA/gtaConfirmada` do formulário.
  2. Enquanto a correção não entra, saneamento (SELECT) de animais com `fazenda_id` diferente da fazenda do seu pasto (hoje: 0 no banco).
  3. Na migration de REB-02, `fn_mover_animais_pasto` recusa pasto de fazenda diferente da do animal.
  4. No fluxo de transferência do romaneio (outro bloco): confirmar que o animal chega com `pasto_id = NULL` e `data_entrada` preservada, e que a evolução de rebanho (REB-15) conta saída numa fazenda e entrada na outra.
- Critério de aceite: tentar remanejar para lote de outra fazenda: recusado com a orientação; romaneio de transferência move o animal, limpa o pasto e aparece na evolução das duas fazendas.
- Esforço: P — Confiança: confirmada no código

### REB-18 — Lote não tem fechamento: "Finalizar" só troca o status

- Severidade: P1
- Tipo: lacuna funcional
- Onde: `src/pages/Bovinocultura/LotManagement.tsx:292-357` (`finalizeLotMutation`/`handleFinalize`); `components/LoteDetalhesModal.tsx` (resumo sem custo nem receita); `src/pages/Finance/components/CustoPorLote.tsx` (custo por lote existe só no Financeiro).
- Hoje: lote vazio pode ser finalizado; nada é apurado nem guardado. O detalhe do lote mostra alertas, movimentações e maquinário, mas não custo de aquisição, nutrição, sanidade, receita, mortes, GMD do ciclo, arrobas produzidas, custo da arroba produzida nem margem.
- Na fazenda: o lote é a unidade de resultado da recria e da engorda. O pecuarista quer, no dia em que o último boi embarca, uma folha: entraram N cabeças com X kg a R$ Y, saíram M com Z kg, morreram K, D dias, GMD, @ produzidas, custo/@, receita, margem por cabeça e por @. É o relatório que justifica a mensalidade.
- Correção:
  1. Migration `20261218240000_fechamento_de_lote.sql`: tabela `lotes_fechamento (lote_id PK, tenant_id, fechado_em, fechado_por, dados jsonb)`; função `lote_apurar_resultado(p_lote_id uuid) RETURNS jsonb` (permissão `bovinocultura_lotes` read; valores financeiros só se `fn_pode_modulo('financeiro','read')`, senão `null`) com: cabeças que passaram pelo lote (`vw_estadias_lote`), entradas/saídas por tipo, mortes, dias médios de permanência, peso médio de entrada e de saída (pesagem mais próxima de `ini` e de `fim` de cada estadia), GMD ponderado, arrobas produzidas (`arrobasProduzidasPorAnimal` espelhada em SQL com o rendimento das Configurações), custos por natureza (soma de `get_custo_animal` limitada ao período da estadia + títulos rateados ao lote), perdas por morte (REB-12), receita (romaneios concluídos dos animais do lote, valor do acerto quando houver), margem total, por cabeça e por @. RPC `lote_finalizar(p_lote_id)` que apura, grava em `lotes_fechamento` e muda o status.
  2. `LoteDetalhesModal`: seção "Resultado" chamando `lote_apurar_resultado` (lote ativo = parcial; finalizado = o gravado), com exportação em PDF.
  3. `handleFinalize` passa a chamar `lote_finalizar`.
- Critério de aceite: lote de teste com compra, duas pesagens, um trato, uma morte e venda de todos os demais: "Resultado" mostra os números conferíveis à mão; finalizar grava o retrato e ele não muda se um custo for lançado depois.
- Esforço: G — Confiança: confirmada no código

### REB-19 — Rotação de piquetes é um calendário teórico; ocupação e descanso reais não são medidos; não há altura de entrada e saída

- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/utils/pastagem.ts:154-191` (`calendarioRotacao` a partir de `data_inicio_rotacao`, `num_piquetes`, `dias_ocupacao`); `components/PastureAlerts.tsx:76-85` ("mover o gado para o piquete N hoje"); `PastureManagement.tsx:205-263` (histórico lê `audit_logs`); tabela `pastos` (sem altura do capim; `dias_descanso` informativo).
- Hoje: num pasto "Rotacionado" o sistema supõe que o gado troca de piquete religiosamente a cada `dias_ocupacao` desde a data inicial e avisa "troca amanhã". Os piquetes não existem como áreas (são um número dentro do pasto); nenhum animal está "no piquete 3". O descanso mostrado é (N−1) × ocupação, não os dias desde a última saída. Não se registra altura de entrada/saída nem massa de forragem.
- Na fazenda: manejo rotacionado se decide por altura (entrada e saída por forrageira: marandu ~30/15 cm, mombaça ~90/45 cm, tifton ~25/10 cm) e por dias de descanso reais; o que o gerente quer ver é "pasto X vazio há 28 dias, pronto" e "lote Y há 5 dias no pasto Z, passou do planejado".
- Correção:
  1. Tratar **cada piquete como um pasto** (a tela já chama "Pasto / Piquete"): migration `20261218250000_pastos_modulo_e_altura.sql` com `ALTER TABLE pastos ADD COLUMN modulo text, altura_entrada_cm numeric, altura_saida_cm numeric, dias_descanso_alvo int, dias_ocupacao_alvo int`; view `vw_pasto_ocupacao` (por pasto: `ocupado_desde` = menor `data_entrada` dos animais atuais em `pasto_movimentacoes`; `vazio_desde` = maior `data_saida` quando sem animais; `dias_ocupado`, `dias_descanso`).
  2. `PastureForm`: campo "Módulo de rotação" (texto com sugestão dos existentes) e as duas alturas; tabela de referência por forrageira em `utils/pastagem.ts` (`ALTURA_MANEJO_CM`) pré-preenchendo, editável. Assistente "Dividir em piquetes" para pastos com `num_piquetes > 1`: cria N pastos "Nome – P1…PN" com área igual e mesmo módulo (confirmando com o usuário).
  3. Cards e alertas: trocar `calendarioRotacao` por dados reais — "Ocupado há X dias (alvo Y)" e "Em descanso há X dias (alvo Y) — pronto para entrar"; alerta quando `dias_ocupado > dias_ocupacao_alvo` ou quando há pasto do módulo com descanso cumprido e o lote passou do prazo. Manter `calendarioRotacao` só como sugestão quando não há movimentações.
  4. `PastureManejoForm`: tipo "Medição de altura" (cm) gravando em `pasto_manejos` (REB-16); card mostra a última medição.
  5. Histórico do pasto: linha do tempo de ocupação a partir de `pasto_movimentacoes` (entrada, saída, cabeças, UA, lote).
- Critério de aceite: mover lote para o piquete P2 em 01/12 e tirar em 06/12: P2 mostra "Ocupado 5 dias" e depois "Em descanso há N dias"; alerta dispara quando passa do alvo; nenhum texto "troca amanhã" aparece para pasto com movimentações.
- Esforço: G — Confiança: confirmada no código

### REB-20 — A lista de animais abre misturando mortos e vendidos e escondendo quem está em carência

- Severidade: P2
- Tipo: usabilidade
- Onde: `src/pages/Bovinocultura/AnimalManagement.tsx:183-185` (aba padrão `TODOS`), `:194-201` (`sanidadeOk: true`), `:1067-1087` (abas); handler `animais` em `bovinocultura.ts:1695-1702` (sem filtro de status em "all") e `:1718-1720`.
- Hoje: a primeira visão da tela lista todo animal não excluído, incluindo MORTO, VENDIDO, ABATIDO e DESCARTADO, ao lado do KPI "Total Rebanho" que conta só os vivos; ao mesmo tempo os animais em carência de abate ficam ocultos por padrão (o chip avisa). Não há aba para saídas (existe "Abatidos", mas não vendidos, mortos, transferidos).
- Na fazenda: inventário é o rebanho que está no pasto hoje — todo ele, inclusive os vacinados ontem. Saídas são consulta à parte.
- Correção: abas `No rebanho` (padrão; status ATIVO, QUARENTENA, EM_EMBARQUE, EM_TRANSITO), `Quarentena`, `Em embarque / trânsito`, `Saídas` (VENDIDO, ABATIDO, MORTO, DESCARTADO, EXTRAVIADO, TRANSFERIDO) e `Todos`; o handler aceita `status` como lista (`r.in('status', [...])`). `sanidadeOk` passa a `false` por padrão (em `filterValues` e em `AnimalFilterModal.handleClear`), e o filtro vira "Somente aptos a embarque". Trocar a chave do estado persistido (`AnimalManagement_filterValues_v3`, `AnimalManagement_activeTab_v2`) para não herdar o padrão antigo. Coluna "Saída" (data e tipo) na aba Saídas.
- Critério de aceite: com 10 vivos (2 em carência), 3 vendidos e 1 morto, a tela abre com 10 linhas e o total da paginação 10; aba Saídas mostra 4.
- Esforço: P — Confiança: confirmada no código

### REB-21 — Nome do animal, fornecedor, nota fiscal e doador são digitados e não são gravados

- Severidade: P2
- Tipo: defeito
- Onde: `src/components/Forms/AnimalFormSections/BasicInfoSection.tsx:57-71` (Nome), `OriginSection.tsx:108-214` (Fornecedor, NF, Doador); `src/pages/Bovinocultura/AnimalManagement.tsx:472-498` e `AnimalDetail.tsx:498-512` (payloads sem `nome`); tabela `animais` (banco vivo: tem `nome`; não tem `fornecedor`, `nota_fiscal`, `doador`).
- Hoje: o formulário mostra e valida esses campos, a gravação dá sucesso e o conteúdo some.
- Na fazenda: nome é como se identifica touro, matriz de elite e animal de lida; fornecedor e nota da compra avulsa são a rastreabilidade de origem.
- Correção: (1) incluir `nome: formData.nome?.trim() || null` nos dois payloads (via `montarPayloadAnimal`, REB-04); exibir o nome na lista (abaixo do brinco) e no cabeçalho do dossiê; incluir `nome` na busca (REB-39). (2) Migration `20261218260000_animais_origem_fornecedor.sql`: `ALTER TABLE animais ADD COLUMN fornecedor_id uuid REFERENCES parceiros(id), origem_documento text, origem_parceiro_nome text`; o formulário grava o parceiro escolhido (id) ou o nome digitado, e o número da nota; "Doador" usa os mesmos campos. (3) Texto de ajuda na origem "Comprado": "Para gerar contas a pagar e custo de aquisição, use Compras de animais" com link.
- Critério de aceite: cadastrar "Mimosa" com fornecedor e NF, salvar, reabrir: os três campos voltam preenchidos; a lista mostra o nome.
- Esforço: P — Confiança: confirmada no código

### REB-22 — Categoria escolhida à mão no cadastro é ignorada pela lista

- Severidade: P2
- Tipo: defeito
- Onde: `src/components/Forms/AnimalForm.tsx:633-651` (marca só o estado local `categoriaEditadaManualmente`); `AnimalManagement.tsx:472-498` (não envia `categoria_manual`); `src/utils/animalUtils.ts:122-138` (só respeita a categoria gravada se `categoria_manual` for verdadeiro); banco vivo: 0 animais com `categoria_manual = true`.
- Hoje: o formulário mostra o selo "Manual", grava o texto em `categoria`, mas a lista, a busca e a exportação recalculam e exibem outra coisa. Só a importação marca `categoria_manual`.
- Na fazenda: há categorias que a regra não deduz (rufião, receptora, doadora, tourinho de central). Se o sistema aceita a escolha, tem de honrá-la.
- Correção: enviar `categoria_manual: categoriaEditadaManualmente` no payload (o `AnimalForm` devolve o indicador junto com `formData`); em edição, iniciar o indicador com `initialData.categoria_manual` (hoje começa sempre `true`, `AnimalForm.tsx:275`); botão "Voltar ao automático" ao lado do selo; na lista, selo discreto "manual" ao lado da categoria.
- Critério de aceite: cadastrar macho de 30 meses como "Rufião": a lista mostra Rufião; clicar "Voltar ao automático": mostra a categoria calculada.
- Esforço: P — Confiança: confirmada no código

### REB-23 — Falha ao salvar o animal apaga o rascunho

- Severidade: P2
- Tipo: defeito
- Onde: `src/components/Forms/AnimalForm.tsx:721-728` (`await onSubmit(formData); clearDraft()`); `src/pages/Bovinocultura/AnimalManagement.tsx:500` (`saveAnimalMutation.mutate(payload)`, que não devolve promessa) e `:466-470` (retorno antecipado na validação de RFID); `AnimalDetail.tsx:533`.
- Hoje: `onSubmit` retorna antes de a gravação terminar; o formulário limpa o rascunho sempre, inclusive quando o servidor recusa (brinco duplicado, limite do plano, pasto em carência) ou quando a validação de RFID barra.
- Na fazenda: o cadastro tem 20 campos; perder tudo por um brinco repetido irrita na primeira semana de uso.
- Correção: `handleSubmit` das duas telas passa a `await saveAnimalMutation.mutateAsync(payload)` e a **lançar erro** nas validações locais (como já fazem `WeightManagement.handleSubmit` e `PastureManagement.handleSubmit`); `AnimalForm.handleSubmit` envolve em `try/catch` e só chama `clearDraft()` no sucesso.
- Critério de aceite: tentar salvar com brinco já existente: erro aparece, painel continua aberto com os campos; fechar e reabrir "Novo animal" restaura o rascunho.
- Esforço: P — Confiança: confirmada no código

### REB-24 — Genealogia é texto livre: sem validação e sem vínculo com os animais

- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/components/Forms/AnimalFormSections/OriginSection.tsx:49-106`; `AnimalForm.tsx` (não há validação de `mae_brinco`/`pai_brinco`); colunas `animais.mae_brinco`, `pai_brinco` (texto); `RastreabilidadeModal.tsx`.
- Hoje: mãe e pai são dois textos. Aceita brinco inexistente, mãe macho, o próprio animal, mãe mais nova que o filho. Com reuso de brinco (REB-06), o texto deixa de apontar para um animal definido. Só aparecem quando a origem é "Nascido" (animal comprado com genealogia conhecida não tem onde informar).
- Na fazenda: ranking de matrizes (peso ajustado aos 205 dias por vaca), consanguinidade e descarte por produção dependem de filho ligado à mãe.
- Correção: migration `20261218270000_animais_genealogia_vinculada.sql`: `ADD COLUMN mae_id uuid REFERENCES animais(id), pai_id uuid REFERENCES animais(id), pai_nome_externo text` (sêmen/touro de fora) e backfill por brinco quando houver exatamente um candidato do sexo certo no tenant. Formulário: busca assíncrona de matriz (fêmeas, nascidas ao menos 18 meses antes do filho) e de reprodutor (machos) com opção "touro de fora / sêmen"; campos visíveis para qualquer origem; validações: mãe fêmea, diferente do próprio, mais velha. `reproducao_criar_bezerro` grava `mae_id`. Dossiê da matriz: lista de filhos com peso ajustado aos 205 dias (`pesoAjustado205`).
- Critério de aceite: não é possível salvar com mãe macho ou igual ao próprio animal; o dossiê da vaca lista os filhos cadastrados.
- Esforço: M — Confiança: confirmada no código

### REB-25 — Identificação oficial: não há campo SISBOV/PNIB separado, o chip não confere padrão e não há foto

- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/utils/sisbov.ts` (só conta 15 dígitos); `BasicInfoSection.tsx:73-142` (um campo, prefixo 076); tabela `animais` (só `brinco` e `brinco_eletronico`); `lotes.exige_rastreabilidade` (confere apenas se há chip).
- Hoje: existe brinco de manejo e "brinco eletrônico". Número oficial de identificação individual (SISBOV hoje; identificação individual obrigatória prevista no plano nacional) não tem campo próprio; não há data de identificação, certificadora, situação do animal em lista de exportação, nem foto/resenha.
- Na fazenda: animal rastreado tem número oficial distinto do número de manejo e do chip (que pode ser trocado em caso de perda). Lote com bonificação de exportação precisa saber quem está apto.
- Correção: migration `20261218280000_animais_identificacao_oficial.sql`: `ADD COLUMN id_oficial text, id_oficial_tipo text CHECK (id_oficial_tipo IN ('SISBOV','PNIB','OUTRO')), id_oficial_data date, foto_url text`; índice único `(tenant_id, id_oficial) WHERE id_oficial IS NOT NULL AND deleted_at IS NULL`. Formulário e importação ganham os campos (sem validar formato além de "somente dígitos, 15 posições" até o dono confirmar a norma — pendência já registrada em `docs/conformidade-lgpd-lcdpr-sisbov.md`). `fn_lote_validar_entrada`: `exige_rastreabilidade` passa a exigir `id_oficial` **ou** chip. Busca da lista e do bastão aceitam `id_oficial`. Histórico de troca de chip: ao alterar `brinco_eletronico` de um animal que já tinha, exigir motivo (perda/defeito) e gravar em `audit_logs`.
- Critério de aceite: cadastrar animal com número oficial; busca pelo número encontra; segundo animal com o mesmo número é recusado; lote com rastreabilidade aceita animal com número oficial e sem chip.
- Esforço: M — Confiança: confirmada no código

### REB-26 — Carência de abate é calculada por três regras diferentes

- Severidade: P2
- Tipo: regra de negócio
- Onde: regra do banco `fn_animais_em_carencia_abate` (maior entre `carencia_dias` e `carencia_abate_dias`, só manejo `REALIZADO`); `src/pages/Bovinocultura/AnimalDetail.tsx:198-203` e `:538-586` (só `carencia_dias`, qualquer status diferente de CANCELADO); `src/components/Forms/RelocateForm.tsx:551-600` (`produtos.carencia_dias` via `sanidade_animais`, com `new Date(data_aplicacao)` em UTC).
- Hoje: o mesmo animal pode aparecer "LIBERADO" no dossiê e bloqueado na lista e no romaneio (quando a carência veio só em `carencia_abate_dias`), e o Remanejar mostra uma terceira resposta.
- Na fazenda: carência é segurança de alimento; resposta diferente em cada tela leva a embarque indevido ou a boi segurado à toa.
- Correção: dossiê passa a ler `carencia_abate_ate` e `em_carencia_abate` de `vw_animais_metricas_dashboard` (uma consulta por id) e a formatar com `calcLiberacaoCarencia`; apagar o cálculo local (`:538-586`). `RelocateForm`: trocar `fetchCarencias` por `fetchCarenciaAbate(tenantId, fazendaId)` e marcar os animais cujo id está no conjunto; a informação fica como aviso (carência não impede troca de lote).
- Critério de aceite: manejo REALIZADO com `carencia_abate_dias = 30` e `carencia_dias = 0`: lista, dossiê, remanejar e romaneio concordam que o animal está em carência até a mesma data.
- Esforço: P — Confiança: confirmada no código

### REB-27 — "Pronto p/ Abate" aparece para bezerro, vaca e touro

- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Bovinocultura/AnimalDetail.tsx:540-545` e `:580-585` (texto devolvido sempre que não há carência), exibido em `:1114-1126`.
- Hoje: todo animal vivo sem carência ganha o selo verde "Pronto p/ Abate", qualquer que seja peso, idade, sexo ou finalidade.
- Na fazenda: pronto para abate é animal de corte acima do peso-meta e fora de carência. Dizer isso de uma bezerra de 4 meses desacredita a tela.
- Correção: três estados: "Em carência até dd/mm" (regra de REB-26); "Pronto para abate" somente se `finalidade` não começa com "Reprod"/"Leite", `peso_atual >= metaAbateKg(raca, sexo, pesoBoiGordo)` e sem carência; nos demais casos não mostrar selo de abate (mostrar "Sem carência sanitária" em cinza). O mesmo critério de finalidade vale para o selo "PRONTO" da lista (`AnimalManagement.tsx:824-832`).
- Critério de aceite: bezerra de 120 kg: sem selo de abate; boi de 520 kg sem carência: "Pronto para abate"; touro de reprodução de 800 kg: sem selo.
- Esforço: P — Confiança: confirmada no código

### REB-28 — A linha do tempo do animal mostra eventos excluídos e não mostra movimentações, baixa nem entrada

- Severidade: P2
- Tipo: defeito
- Onde: view `animal_events_timeline` (banco vivo: três SELECTs sem `deleted_at IS NULL`; só pesagens, sanidade e reprodução); `get_animal_timeline` (`SECURITY DEFINER`, limite 50); `src/pages/Bovinocultura/AnimalDetail.tsx:424-472` (entrada montada com `created_at`).
- Hoje: pesagem, manejo ou evento reprodutivo excluído continua na linha do tempo do dossiê. Troca de lote, troca de pasto, compra, baixa e trato não aparecem. O evento "Entrada na fazenda" usa `created_at`.
- Na fazenda: a ficha do animal é o documento de rastreabilidade mostrado ao comprador e ao auditor; tem de contar a vida inteira, sem fantasma.
- Correção: migration `20261218290000_linha_do_tempo_completa.sql`: recriar a view com `deleted_at IS NULL` nos três blocos e acrescentar: `historico_movimentacao_animal` ("Lote: A → B", motivo), `pasto_movimentacoes` ("Pasto: A → B"), entrada (`animais.data_entrada`, origem), baixa (`baixa_data`, tipo, causa), castração (REB-10) e sanidade aplicada por lote via `sanidade_animais`. Manter `security_invoker = true` e sem leitura para `anon`. Dossiê: remover a entrada sintética (`:460-467`) e acrescentar filtro por tipo de evento.
- Critério de aceite: excluir uma pesagem: some da linha do tempo; remanejar de lote e de pasto: duas linhas novas; animal baixado mostra a baixa como último evento.
- Esforço: M — Confiança: confirmada no código

### REB-29 — Associar, Remanejar e Processar lote cortam a lista em 1.000 animais e erram a ocupação

- Severidade: P2
- Tipo: defeito
- Onde: `src/components/Forms/AssignToLoteForm.tsx:477-487` (contagem por lote) e `:503-520` (animais sem lote); `RelocateForm.tsx:505-513` e `:526-539`; `src/components/Modals/ProcessarLoteModal.tsx:131-141`. Nenhuma dessas consultas pagina (o padrão do servidor devolve no máximo 1.000 linhas); as telas de pasto já usam `fetchAllRows`.
- Hoje: fazenda com mais de 1.000 animais sem lote (logo após importar o rebanho) vê só os primeiros 1.000, sem ordem definida; a barra de capacidade do lote de destino conta no máximo 1.000 animais no total de todos os lotes.
- Na fazenda: é exatamente depois de importar 3.000 cabeças que o cliente vai distribuir em lotes.
- Correção: usar `fetchAllRows` (de `utils/supabasePaging`) com `.order('brinco').order('id')` nas três listas; contagem por lote com `select('id', {count:'exact', head:true})` por lote selecionado ou com uma RPC `lotes_ocupacao(p_tenant_id, p_lote_ids)`; lista com rolagem virtual (o componente `VirtualGrid` já existe) e busca. Acrescentar `.is('deleted_at', null)` e incluir QUARENTENA na contagem de ocupação (mesmo critério de `fn_lote_validar_entrada`, que conta todo status diferente de ABATIDO/MORTO/VENDIDO).
- Critério de aceite: com 2.500 animais sem lote, "Selecionar todos" marca 2.500 e a associação move os 2.500 (ou é recusada pela capacidade com a contagem certa).
- Esforço: P — Confiança: confirmada no código

### REB-30 — Data de movimentação não é validada no servidor e o histórico de movimentação pode ser alterado e apagado

- Severidade: P2
- Tipo: regra de negócio
- Onde: banco vivo `assign_animals`, `relocate_animals`, `processar_lote_pendente` (gravam `p_date` sem conferir); políticas `historico_movimentacao_animal_update` e `_delete` (quem tem escrita/exclusão em animais altera e apaga histórico); validação de data só no cliente (`max` do campo).
- Hoje: pela API a movimentação aceita data futura, data anterior à entrada do animal e data anterior à movimentação anterior do mesmo animal (o que inverte a ordem das estadias em `vw_frota_estadias_lote`).
- Na fazenda: lançamento retroativo é necessário (o vaqueiro anota no caderno e lança na sexta), mas tem de respeitar a ordem dos fatos; e histórico que pode ser editado não é histórico.
- Correção: migration `20261218300000_movimentacao_data_valida_e_historico_imutavel.sql`: nas três RPCs, recusar `p_date > hoje`, `p_date <` data de entrada de algum animal e `p_date <` última `data_movimentacao` de algum animal (mensagem com o brinco e a data); `DROP POLICY` de UPDATE e DELETE em `historico_movimentacao_animal` (correção de erro passa a ser por estorno: RPC `estornar_movimentacao_lote(p_historico_id, p_motivo)` que só desfaz a **última** movimentação do animal e grava linha inversa); trava de mês fechado (REB-15).
- Critério de aceite: remanejar com data de amanhã pela API: recusado; remanejar com data anterior à última movimentação do animal: recusado citando a data; `DELETE` em `historico_movimentacao_animal` pelo cliente: 0 linhas.
- Esforço: M — Confiança: confirmada no código

### REB-31 — Excluir animal: a RPC não confere a permissão de exclusão

- Severidade: P2
- Tipo: SaaS
- Onde: banco vivo `rpc_soft_delete_animal` (`SECURITY INVOKER`, sem `fn_pode_modulo`; o UPDATE passa pela política `animais_update`, que exige só `write`); `EXECUTE` concedido a `anon`.
- Hoje: a tela esconde o botão para quem não tem `delete`, mas quem tem `write` exclui pela API. A exclusão também aceita animal MORTO/DESCARTADO/EXTRAVIADO (apaga a baixa do histórico) e não confere mês fechado.
- Na fazenda: excluir animal é corrigir erro de cadastro; não pode servir para sumir com morte já lançada.
- Correção: na mesma migration de REB-03: no início da função, `IF auth.uid() IS NOT NULL AND NOT fn_pode_modulo('bovinocultura_animais','delete') THEN RAISE EXCEPTION ...`; recusar exclusão de animal com `baixa_data` preenchida (orientar "Desfaça a baixa antes", REB-12) e de animal com eventos em mês fechado; `REVOKE EXECUTE FROM anon`. Mensagem de confirmação da tela passa a citar o brinco (`AnimalManagement.tsx:666-672`).
- Critério de aceite: perfil com `write` e sem `delete` chama a RPC: recusado; animal morto: recusado com a orientação.
- Esforço: P — Confiança: confirmada no código

### REB-32 — Restrição do usuário por fazenda só existe no navegador; leitura é liberada para o tenant inteiro

- Severidade: P2
- Tipo: SaaS
- Onde: `src/components/Forms/UserForm.tsx:45-82`, `:266-269` (`fazendas_permitidas`); `src/hooks/useFarmFilter.ts` (filtro aplicado na consulta do cliente); políticas `*_select` de `animais`, `lotes`, `pastos`, `pesagens`, `historico_movimentacao_animal`, `pasto_movimentacoes` (só `tenant_id = get_auth_tenant()`); políticas de escrita (só `fn_pode_modulo`, sem fazenda).
- Hoje: usuário limitado à Fazenda A lê e grava dados da Fazenda B pela API; usuário sem nenhuma permissão de Bovinocultura lê todo o rebanho do tenant.
- Na fazenda: grupo com várias fazendas e gerentes distintos (ou parceria/arrendamento dentro do mesmo cadastro) precisa que o gerente de uma não veja nem altere a outra.
- Correção (decisão transversal; alinhar com o bloco de Administração): função `fn_pode_fazenda(p_fazenda_id uuid) RETURNS boolean` (`STABLE SECURITY DEFINER`): verdadeiro para ADMIN/SAAS_ADMIN, para usuário sem lista de fazendas e para fazenda contida em `profiles.fazendas_permitidas`; acrescentar `AND fn_pode_fazenda(fazenda_id)` às políticas de SELECT/INSERT/UPDATE/DELETE das seis tabelas e `AND fn_pode_modulo('<tela>','read')` às de SELECT; conferir antes, por SELECT, que não há linhas com `fazenda_id` nulo que ficariam invisíveis.
- Critério de aceite: usuário restrito à Fazenda A: `supabase.from('animais').select()` devolve só animais da A; INSERT de pesagem para animal da B é recusado.
- Esforço: M — Confiança: confirmada no código (precisa de teste ao vivo com usuário restrito para medir impacto)

### REB-33 — Adubação bloqueia o pasto por 30 dias por padrão e gera alerta de "adubação vencida" aos 90 dias

- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/constants/livestock.ts:180-181` (`CARENCIA_QUIMICA_DIAS = 30`, `CARENCIA_ATENCAO_DIAS = 90`), `:221-252` (`carenciaDoPasto`); gatilho `trg_valida_pasto_animal` + `fn_carencia_adubacao_dias` (padrão 30); `components/PastureAlerts.tsx:92-95`.
- Hoje: lançar "Adubação" impede qualquer entrada de animal no pasto por 30 dias (bloqueio no servidor). Todo pasto com mais de 90 dias sem adubar entra no alerta. O prazo é configurável (0–180), mas o padrão vale para quem não mexeu.
- Na fazenda: adubo de cobertura não tem carência de 30 dias — a recomendação é esperar a incorporação (chuva) e, com ureia, evitar que o gado coma o grânulo: questão de dias. Em rotacionado adubado, aduba-se na saída do lote e o descanso é de 25–30 dias: com bloqueio de 30 o pasto nunca libera. Carência de verdade é a do herbicida/defensivo, pela bula (já tratada em `carencia_ate`). E a maior parte dos pastos do país é adubada uma vez por ano ou nunca: alerta aos 90 dias em todos os pastos é ruído.
- Correção: padrão de `carenciaAdubacaoDias` = **3** (cliente e `fn_carencia_adubacao_dias`); texto de ajuda na Configuração; `PastureManejoForm`: para Adubação, campo "Aguardar quantos dias para o gado entrar" pré-preenchido com o padrão e gravado em `carencia_ate` (deixando `data_ultima_fertilizacao` só como informação). Alerta de adubação: trocar a regra fixa por `pastos.intervalo_adubacao_dias` (novo, opcional) — só alerta pasto que tem intervalo definido.
- Critério de aceite: adubar hoje com o padrão: pasto libera em 3 dias; pasto sem intervalo de adubação definido não aparece em "adubação vencida".
- Esforço: P — Confiança: confirmada no código

### REB-34 — Pesagem não registra condição (jejum), tipo nem o lote do dia; a performance por lote usa o lote atual do animal

- Severidade: P2
- Tipo: regra de negócio
- Onde: tabela `pesagens` (banco vivo: `peso`, `data_pesagem`, `observacao`, `ecc`, `custo`; sem tipo, jejum, lote, origem da leitura); `get_lot_weight_performance` (junta pelo `animais.lote_id` atual, só `status='ATIVO'`, classes fixas 350/450/520 kg); `BatchWeightModal` (sem ECC).
- Hoje: toda pesagem é igual; não se sabe se foi em jejum, de entrada, de desmama ou de saída, nem em que lote o animal estava. Trocar o animal de lote leva o histórico de pesagens dele para o lote novo. O campo `custo` de `pesagens` não é usado.
- Na fazenda: peso cheio x peso em jejum difere 4–6%; comparar um com o outro produz GMD falso. Desmama, sobreano e saída são pesagens-marco (peso ajustado aos 205 dias, peso de venda). Desempenho de lote é do grupo que estava no lote naquele período.
- Correção: migration `20261218310000_pesagens_tipo_jejum_lote.sql`: `ADD COLUMN tipo text DEFAULT 'ROTINA' CHECK (tipo IN ('ENTRADA','ROTINA','DESMAMA','SOBREANO','SAIDA')), em_jejum boolean DEFAULT false, lote_id uuid, origem text DEFAULT 'MANUAL' CHECK (origem IN ('MANUAL','BALANCA','IMPORTACAO'))`; gatilho `BEFORE INSERT` preenche `lote_id` com o lote do animal na data (via `vw_estadias_lote`, senão o atual); backfill do `lote_id`. Parâmetro `quebraJejumPct` (padrão 4) nas Configurações; no cálculo de GMD (REB-14), quando o par mistura jejum e cheio, converter o peso cheio para equivalente em jejum (`peso × (1 − quebra/100)`) e marcar o GMD como "ajustado". `WeightForm` e `BatchWeightModal`: seletor de tipo e caixa "Em jejum" (por sessão na pesagem em massa) e ECC opcional por linha. `get_lot_weight_performance`: usar `pesagens.lote_id`, incluir QUARENTENA, e montar as classes a partir de `pesoBoiGordo` (leve < 70%, recria 70–90%, terminação 90–100%, pronto ≥ 100%). Pesagem tipo `DESMAMA` alimenta o peso ajustado aos 205 dias do dossiê.
- Critério de aceite: pesar o lote A, remanejar um animal para B: a performance de A naquele período continua contando o animal; pesagem cheia seguida de pesagem em jejum mostra GMD marcado como ajustado.
- Esforço: M — Confiança: confirmada no código

### REB-35 — Trabalho de curral: sem apartação, sem manejo combinado e o Manejo Rápido só faz pesagem e vacina

- Severidade: P2
- Tipo: usabilidade
- Onde: `src/components/Modals/BatchWeightModal.tsx` (lista do lote, digitação por linha); `src/pages/Bovinocultura/components/QuickManejoModal.tsx:63` (abas `PESO` e `SANIDADE`); `AnimalManagement.tsx:117` (limite de 500 por operação).
- Hoje: a pesagem em massa parte de um lote e preenche pesos. Não permite, na mesma passada, destinar o animal a outro lote pela faixa de peso (apartação), aplicar o manejo sanitário do dia, castrar, registrar desmama ou incluir animal que apareceu no tronco e não estava no lote. O Manejo Rápido aplica um manejo por vez.
- Na fazenda: o tronco é passado uma vez. Na mesma passada pesa-se, vacina-se, vermifuga-se, aparta-se (cabeceira, meio, fundo) e troca-se brinco perdido. Sistema que exige quatro telas para um manejo não é usado no curral: vira caderno e digitação no escritório.
- Correção (uma "Sessão de curral" sobre o que já existe):
  1. `BatchWeightModal`: painel "Nesta passada" com (a) regras de apartação — até 4 faixas de peso, cada uma com lote de destino (ex.: `< 330 → Fundo`, `330–380 → Meio`, `> 380 → Cabeceira`), mostrando o destino sugerido em cada linha e permitindo trocar; (b) manejo sanitário único para todos (mesmos campos de `QuickManejoModal`, produto do estoque); (c) caixas por linha "castrar" (machos inteiros) e "desmamar".
  2. Ao salvar, enfileirar na ordem: pesagens (`salvarPesagens`), manejo sanitário (`salvarManejoSanitario`), castração (REB-10), remanejamentos por destino (`relocate_animals_idem` agrupado por lote de destino) — todos já têm (ou passam a ter) chave de idempotência e fila offline; mostrar um resumo final por operação com o que entrou e o que ficou pendente.
  3. Inclusão de animal fora do lote pelo bastão/brinco (REB-07 item 3) e atalho "Trocar brinco" (novo brinco de manejo ou chip, com motivo).
  4. Teclado: Enter confirma e vai para o próximo; foco permanente no campo de leitura quando a balança está conectada.
  5. Desmama: migration `ADD COLUMN data_desmama date, peso_desmama_kg numeric` em `animais`; marcar "desmamar" grava a data, cria a pesagem tipo `DESMAMA` (REB-34) e, se informado, move para o lote de desmama.
- Critério de aceite: sessão com 20 animais, duas faixas de apartação e vermífugo: ao salvar há 20 pesagens, 20 aplicações com baixa de estoque e os animais nos dois lotes de destino com histórico; cortar a rede no meio e voltar não duplica nada.
- Esforço: G — Confiança: confirmada no código

### REB-36 — Lote "Pendente (aguardando NF)" é uma segunda entrada de compra, sem financeiro

- Severidade: P2
- Tipo: integração
- Onde: `src/pages/Bovinocultura/LotManagement.tsx:513-519` (grava `data_limite`, `fornecedor`, `nf_numero`, `quantidade_nota`, `custo_total_aquisicao`, `custo_por_cabeca` em `lotes`); `src/components/Forms/LotForm.tsx:646-648`; `src/components/Modals/ProcessarLoteModal.tsx:175-204`; RPC `processar_lote_pendente`.
- Hoje: o lote pode nascer "Pendente" com fornecedor, NF, quantidade e custo; "Processar" vincula animais já cadastrados e ativa o lote. Esse custo não vira contas a pagar, não vai para `animais.valor_compra` nem para o custo do lote; a "quantidade recebida" digitada no passo 1 é descartada (a RPC grava o número de animais vinculados) e não é comparada com a quantidade da nota. O módulo Compras de animais faz tudo isso de verdade.
- Na fazenda: duas portas para a mesma compra geram lote com custo "de enfeite" e compra sem lote.
- Correção: retirar do `LotForm` o status "Pendente" e os campos de NF/custo para lotes novos; lotes pendentes passam a nascer só da Compra (`rpc_registrar_compra_animais` já cria/associa `lote_destino_id`). Para os pendentes existentes, manter "Processar" com: comparação quantidade recebida × `quantidade_nota` (aviso de divergência) e link "Abrir a compra". Em uma migration posterior, depois de conferir por SELECT que as colunas estão vazias ou migradas, marcar `lotes.fornecedor`, `nf_numero`, `custo_total_aquisicao`, `custo_por_cabeca` como obsoletas (comentário) e remover da tela.
- Critério de aceite: "Novo lote" não oferece mais "Pendente"; uma compra de animais com lote de destino cria o lote pendente e a chegada o ativa.
- Esforço: M — Confiança: confirmada no código

### REB-37 — Importação de rebanho: faltam data de entrada, finalidade, castrado, nome, status e pesagens anteriores; não aplica as regras do lote

- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/utils/animalImport.ts:12-28` (colunas), `:224-262` (modelo com origem "Compra"); banco vivo `rpc_importar_animais` (origem padrão `'IMPORTACAO'`; INSERT direto com `lote_id`/`pasto_id`; sem `fn_lote_validar_entrada`; sem histórico de movimentação).
- Hoje: a planilha aceita 15 colunas. Não aceita nome, finalidade (sem ela o touro só é touro se a categoria vier preenchida), castrado, pelagem, status (quarentena), data de entrada, número oficial. A origem vira texto livre ("Compra", "IMPORTACAO", "Nascido") — o formulário só reconhece "Nascido", "Comprado" e "Doação". Animal importado direto num lote não passa pela regra de sexo/capacidade e não gera histórico nem movimentação de pasto. Só uma pesagem por animal.
- Na fazenda: a importação é o primeiro contato do cliente com o sistema; quanto mais da ficha entrar de uma vez, menor a chance de abandono.
- Correção: novas colunas opcionais `nome`, `finalidade`, `castrado`, `pelagem`, `data_entrada`, `id_oficial`, `status` (ATIVO/QUARENTENA); normalizar `origem` para `Nascido | Comprado | Doação | Outro` (aliases: compra/comprado, nascido/nascimento/cria); na RPC, validar lote com `fn_lote_validar_entrada` por lote distinto do bloco, gravar `historico_movimentacao_animal` (origem nula → lote, motivo "Importação de rebanho") e `pasto_movimentacoes`; segunda aba do modal "Importar pesagens" (colunas `brinco` ou `rfid`, `data`, `peso`, `jejum`), reaproveitando a leitura de CSV de `BatchWeightModal` e respeitando a data de entrada (REB-05). Atualizar o modelo e o teste `animalImport.test.ts`.
- Critério de aceite: planilha com 3 pesagens históricas por animal é importada em duas etapas (animais, depois pesagens) e o dossiê mostra a curva; fêmea importada para lote "só machos" é recusada na linha.
- Esforço: M — Confiança: confirmada no código

### REB-38 — O aviso do Romaneio diz "Nota Fiscal de Saída emitida com sucesso"

- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Bovinocultura/AnimalManagement.tsx:1921-1925`.
- Hoje: ao criar o romaneio pela tela de Animais aparece "Romaneio de Embarque criado para <comprador>! Nota Fiscal de Saída emitida com sucesso." Nenhuma nota é emitida nesse fluxo (a emissão fiscal depende de provedor e certificado, pendência conhecida do módulo de Vendas).
- Na fazenda: o motorista sai sem nota achando que ela existe; é multa e carga retida.
- Correção: trocar o texto por "Romaneio <código> criado para <comprador>. A nota fiscal de saída é emitida em Vendas > Notas de saída." e, se existir a rota, acrescentar botão "Abrir romaneio".
- Critério de aceite: criar romaneio pela tela de Animais: o aviso não menciona nota emitida.
- Esforço: P — Confiança: confirmada no código

### REB-39 — Busca, ordenação e filtros da lista de animais

- Severidade: P3
- Tipo: usabilidade
- Onde: `src/pages/Bovinocultura/AnimalManagement.tsx:1095` (placeholder "brinco, raça ou lote"); handler `animais` em `bovinocultura.ts:1783-1787` (busca em brinco, raça, categoria, RFID) e `:1793-1796` (ordem fixa por `created_at`); `components/AnimalFilterModal.tsx:66-77`.
- Hoje: a busca não procura lote nem nome; a lista só ordena por data de cadastro; não há filtro por categoria/era, pasto, faixa de idade, peso máximo, origem, finalidade, "sem pesagem há N dias", "sem lote", "sem pasto"; o status TRANSFERIDO não está na lista de filtros; a lista e o card não mostram o pasto nem a fazenda do animal (o card mostra a fazenda ativa, `:1789`).
- Na fazenda: as perguntas do dia são "quem está sem pesar há 90 dias", "quais novilhas de 13–24 estão no Retiro", "quem está sem lote".
- Correção: busca também em `nome`, `id_oficial` e nome do lote (pré-busca de `lotes.id` por `ilike` e `or` com `lote_id.in.(…)`); cabeçalhos ordenáveis (brinco, peso, idade, GMD, dias na fazenda) enviando `orderBy` ao handler; novos filtros na lista acima; view expõe `pasto_id` (já tem) e o handler embute `pastos(nome)` e `fazendas(nome)`; coluna "Lote / Pasto"; card mostra a fazenda do animal.
- Critério de aceite: buscar o nome de um lote lista os animais dele; filtro "sem pesagem há 90 dias" devolve só quem tem `data_ultima_pesagem` anterior; ordenar por peso funciona entre páginas.
- Esforço: M — Confiança: confirmada no código

### REB-40 — Acertos do cadastro: peso sem faixa, idade digitada não marca nascimento estimado, datas em UTC

- Severidade: P3
- Tipo: defeito
- Onde: `src/components/Forms/AnimalForm.tsx:62-83` (`peso_inicial` só `min(0)`), `:532-545` (`handleIdadeChange` usa `toISOString()` e não marca estimativa), `:76-80` (`new Date(val)`); `src/utils/animalUtils.ts:10-16` (`calculateIdadeMeses` com `new Date('AAAA-MM-DD')` e mês de 30,44 dias); `AnimalManagement.tsx:484` (`parseFloat(...) || 0` grava peso 0).
- Hoje: aceita peso de entrada 0 ou 5.000 kg; idade "18 meses" grava uma data de nascimento exata sem marcar `data_nascimento_estimada`; depois das 21h a data calculada pode sair com um dia de diferença.
- Na fazenda: nascimento estimado não pode servir para peso ajustado aos 205 dias nem para idade em documento; peso zero vira animal de 1 UA na lotação.
- Correção: `peso_inicial` opcional, mas se informado entre 5 e 1.500 kg (mesma faixa do CHECK de `pesagens`), gravando `null` quando vazio; `handleIdadeChange` usa `toLocalISODate` e fixa o dia 15 do mês calculado, e o payload envia `data_nascimento_estimada = true` quando a data veio da idade (campo `idadeDigitada` no estado); mostrar "(estimada)" ao lado da idade na lista e no dossiê; `calculateIdadeMeses` com `parseLocalDate` e diferença de calendário (ano×12 + mês, ajustando pelo dia), igual a `handleDataNascimentoChange`.
- Critério de aceite: digitar idade 18 → salvar → banco com `data_nascimento_estimada = true`; peso 3.000 é recusado no formulário.
- Esforço: P — Confiança: confirmada no código

### REB-41 — Reforma de pasto: baixa de estoque gravada direto, com custo vindo do navegador, e o custo não chega ao pasto

- Severidade: P2
- Tipo: integração
- Onde: banco vivo `register_pasture_renovation_step` (INSERT direto em `movimentacoes_estoque` com `custo_unitario = valor_unitario` do payload, quantidade `COALESCE(…, 0)`, `deposito_id` opcional, `custo_etapa` do payload); `src/components/Forms/PastureRenovationForm.tsx`; `pastos.custo_formacao_ha` (digitado).
- Hoje: a etapa de reforma baixa insumo sem passar pela rotina de saída do estoque (saldo, lote/validade, depósito obrigatório são regras do bloco de Estoque — conferir lá se o gatilho do razão cobre este INSERT); o custo unitário é o que o cliente mandar; a soma das etapas fica em `reformas_pasto.custo_total` e não alimenta `custo_formacao_ha` nem o financeiro (serviço de terceiros da reforma não gera título).
- Na fazenda: reforma é investimento amortizado em anos; o custo real por hectare é o que entra no custo da arroba produzida a pasto.
- Correção: na RPC, trocar o INSERT direto pela rotina padrão de saída (`registrar_movimentacao_estoque` ou a equivalente vigente), exigindo `deposito_id` e quantidade > 0 e usando o custo médio do produto; `custo_etapa` recalculado no servidor (insumos + horas × custo/hora de `vw_frota_custo_maquina`); ao concluir a reforma, gravar `pastos.custo_formacao_ha = custo_total / area` e `data_formacao` (nova coluna), mostrando no card "Formação: R$/ha em mm/aaaa"; campo opcional "Serviço de terceiros (R$)" na etapa que cria conta a pagar com categoria "Reforma de pastagem" (usar `fn_categoria_financeira`).
- Critério de aceite: etapa com 500 kg de semente de um depósito com saldo 300: recusada por saldo; reforma concluída de R$ 40.000 em 20 ha grava R$ 2.000/ha no pasto.
- Esforço: M — Confiança: confirmada no código (comportamento do saldo: suspeita, depende do gatilho do razão)

### REB-42 — Faltam os relatórios zootécnicos básicos do rebanho

- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/pages/Bovinocultura/` (não há tela de relatórios do rebanho); `src/pages/Reports/Reports.tsx`; busca por "mortalidade", "desfrute", "evolução do rebanho" em `src/pages` sem resultado no módulo.
- Hoje: os indicadores existentes são KPIs de tela (total, peso médio, GMD, lotação). Não há: estoque por categoria e era (base da declaração de rebanho ao órgão de defesa); taxa de mortalidade por categoria e causa; taxa de desfrute; taxa de lotação média do período (UA/ha) e produção de arrobas por hectare/ano; idade e peso médios ao abate; histórico mensal de cabeças.
- Na fazenda: são os números com que o pecuarista se compara com o vizinho e com o benchmarking da consultoria — arrobas/ha/ano, lotação, desfrute, mortalidade, idade ao abate.
- Correção: página "Indicadores do rebanho" (`/bovinocultura/indicadores`, permissão `bovinocultura_dashboard` read) alimentada por uma RPC `rebanho_indicadores(p_fazenda_id, p_ini, p_fim)` construída sobre `rebanho_evolucao` (REB-15): estoque por era × sexo na data final; mortalidade = mortes ÷ (saldo inicial + entradas) por categoria, com quebra por `baixa_causa`; desfrute = (vendas + abates em cabeças) ÷ rebanho médio; lotação média = média das UA no fim de cada mês ÷ área de pasto; arrobas produzidas = (peso final do estoque + peso das saídas − peso inicial − peso das entradas) × rendimento ÷ 15, e por hectare; idade e peso médios dos animais saídos por venda/abate. Exportação e botão "Declaração de rebanho" (estoque por era e sexo em PDF, sem formato de órgão específico).
- Critério de aceite: com dados de teste conhecidos, os seis indicadores batem com a conta manual; a soma do estoque por era é igual ao "Total Rebanho" da tela de Animais.
- Esforço: G — Confiança: confirmada no código

### REB-43 — Aviso de limite do plano no navegador compara o rebanho da fazenda ativa com o limite do tenant

- Severidade: P3
- Tipo: SaaS
- Onde: `src/pages/Bovinocultura/AnimalManagement.tsx:319-323` (`totalCount >= animalsLimit`), `:1896-1897` (importação); o servidor aplica o limite correto (`enforce_tenant_animal_limit`, `fn_animais_vagas`).
- Hoje: com uma fazenda selecionada, `totalCount` é o rebanho vivo daquela fazenda; o botão "Novo animal" e o aviso da importação só reagem quando uma fazenda sozinha atinge o limite. O servidor recusa na hora de gravar, com mensagem correta, então não há furo — só aviso tardio. Não há indicador de uso ("1.840 de 2.000 animais").
- Na fazenda: o cliente quer saber antes de trazer o caminhão que vai estourar o plano.
- Correção: `useQuery(['animais-vagas', tenantId])` chamando `fn_animais_vagas` e usar `usados/limite` para o bloqueio do botão, para a prévia da importação e para uma barra "X de Y animais do plano" no topo da tela (aviso a partir de 90%).
- Critério de aceite: tenant com limite 500 e 499 animais em duas fazendas: com a fazenda de 200 selecionada, a prévia de importação de 5 linhas avisa que só cabe 1.
- Esforço: P — Confiança: confirmada no código

### REB-44 — Acabamento do dossiê, dos cards e dos modais

- Severidade: P3
- Tipo: defeito
- Onde e correção, item a item:
  - `AnimalDetail.tsx:805`: o PDF imprime `animal.fazendas?.name`, que não é consultado (sai sempre "Visão Geral"). Embutir `fazendas(nome)` na consulta do animal (`:129-134`) e usar `fazendas.nome`.
  - `AnimalDetail.tsx:815`: "BRINCO ATIVO" fixo. Imprimir o status real (`statusRotulo`).
  - `AnimalDetail.tsx:1195-1204`: meta de GMD fixa em 0,8 ("Meta atingida"). Usar `lotes.gmd_alvo` do lote do animal; sem lote/meta, não mostrar comparação.
  - `AnimalManagement.tsx:1462-1467` e `:1678`: faixas 350/450 kg e barra até 700 kg fixas. Usar percentuais de `metaAbateKg` (mesmas faixas de REB-34).
  - `AnimalManagement.tsx:170-173`, `:186-193`; `AnimalDetail.tsx:104-119`; `PastureManagement.tsx:174-181`: indicadores de modal aberto persistidos (`usePersistentState`): depois de recarregar, o modal reabre vazio (Manejo sem animais, Romaneio, Remanejar). Trocar por `useState`.
  - `AnimalForm.tsx:428-444`: lista de lotes do cadastro inclui arquivados, finalizados e excluídos. Filtrar `deleted_at IS NULL` e status ATIVO.
  - `AnimalForm.tsx:731-740`: comentário diz "1 arroba = 15 kg (peso vivo)" e o código divide por 30. Corrigir o comentário e rotular o valor como "R$/@ viva (30 kg)".
  - `ProcessarLoteModal.tsx`: quantidade recebida digitada e não usada (ver REB-36).
  - `LotForm.tsx:1013`: campo `peso_carcaca_alvo` guarda arrobas com rótulo "Peso de Carcaça (@)". Rotular "Carcaça-alvo (@)" e exibir ao lado os kg (`@ × 15`).
  - `WeightManagement.tsx:1262-1279`: filtro de nível de GMD aplicado só na página carregada (paginação e contagem não acompanham). Levar o filtro ao handler (calcular o GMD do par no servidor) ou avisar "filtro aplicado nesta página".
- Critério de aceite: cada item verificado na tela correspondente; recarregar a página com o Manejo Rápido aberto não reabre o modal.
- Esforço: P — Confiança: confirmada no código

### REB-45 — Uso em celular e sem sinal cobre só parte do trabalho de campo

- Severidade: P2
- Tipo: usabilidade
- Onde: fila offline em `src/lib/offlineJobs.ts`/`offlineJobHandlers.ts` (pesagem, manejo sanitário rápido, remanejamento de lote); demais gravações deste bloco são diretas (`AssignToPastoForm`, `PastureRelocateForm`, `AnimalBaixaModal`, `AnimalForm`, `PastureManejoForm`, `assign_animals`).
- Hoje: sem sinal, pesagem, vacina e remanejamento de lote ficam guardados no aparelho; cadastro de bezerro nascido, baixa por morte, troca de pasto e manejo de pasto falham. O relato das revisões anteriores é de que o layout estoura em tela estreita em todo o aplicativo (não reavaliado nesta auditoria, que foi só de leitura).
- Na fazenda: nascimento, morte e troca de pasto acontecem no pasto, longe do roteador. São exatamente os lançamentos que hoje dependem de sinal.
- Correção: (1) dar chave de idempotência e handler de fila a `rpc_baixar_animal` (`p_chave`), `mover_animais_de_pasto` (REB-13, já nasce com chave), `mover_lote_de_pasto` (REB-02), `assign_animals` e ao cadastro de animal (chave = uuid gerado no cliente e enviado como `id` do animal); (2) cache local de lotes, pastos e animais do lote/pasto para esses formulários (como `carregarAnimaisDoCache` da pesagem); (3) modo "Campo" no celular com quatro ações grandes: Pesar, Mover, Nasceu, Morreu, cada uma em uma tela de coluna única.
- Critério de aceite: com a rede cortada, registrar uma morte e uma troca de pasto; religar: os dois lançamentos sobem uma vez só e aparecem no histórico.
- Esforço: G — Confiança: confirmada no código (fila); suspeita (layout em celular)

### REB-46 — Integração de balança e leitor não foi validada em aparelho

- Severidade: P2
- Tipo: usabilidade
- Onde: `src/contexts/ScaleContext.tsx` (protocolos Tru-Test, Gallagher, Coimma, Digistar por Bluetooth e serial); `src/pages/Bovinocultura/components/ScaleConfigModal.tsx`; bastão tratado como teclado (`BatchWeightModal.tsx:1467-1475`).
- Hoje: os formatos de leitura foram escritos a partir de documentação; não há registro de teste com indicador real. Bluetooth e serial pelo navegador só existem em Chrome/Edge (não em iPhone nem Firefox). O bastão depende de estar configurado como teclado e do foco no campo certo.
- Na fazenda: balança que não conecta no primeiro dia mata a venda; o técnico precisa de um modo de diagnóstico para ver o que o indicador está mandando.
- Correção: (1) tela de diagnóstico no `ScaleConfigModal`: mostrar as últimas 20 linhas cruas recebidas e o peso interpretado, com botão "Copiar para o suporte"; (2) marca "Outro" com expressão configurável (separador, posição do peso, unidade) guardada por aparelho; (3) aviso claro quando o navegador não suporta ("Use Chrome ou Edge no computador ou Android"); (4) lista de aparelhos homologados na documentação, preenchida só depois de teste real; (5) testes unitários do interpretador com amostras reais coletadas no diagnóstico.
- Critério de aceite: conectar um indicador real de cada marca anunciada e ver o peso estável preencher a linha; para marca não homologada, o diagnóstico mostra a linha crua.
- Esforço: M — Confiança: suspeita (precisa de aparelho)

---

## Integrações

| Ação | Efeito esperado em outro módulo | O que acontece hoje | ID |
| --- | --- | --- | --- |
| Cadastrar animal "Comprado" com valor | Custo de aquisição no animal e no lote; origem rastreável | Grava só `valor_compra`; fornecedor e NF são descartados; sem título (esperado: orientar para Compras) | REB-21 |
| Associar / remanejar animal de lote | Animal passa a ocupar o pasto do lote; histórico de permanência; custo por cabeça-dia | Só muda `lote_id` e grava histórico de lote; pasto não muda | REB-02 |
| Editar animal trocando lote ou pasto | Mesmo efeito do remanejamento | UPDATE direto sem histórico (lista) ou descartado (dossiê) | REB-04 |
| Trocar o pasto no cadastro do lote | Mover os animais do lote | Só muda `lotes.pasto_id` (e a fazenda) | REB-02 |
| Remanejar de pasto | Histórico de ocupação/descanso do pasto; lotação | Lotação atualiza; histórico gravado em `pasto_movimentacoes` e nunca lido | REB-13, REB-19 |
| Remanejar para lote de outra fazenda | Trânsito com GTA, saída/entrada no saldo das fazendas | Troca a fazenda, mantém o pasto antigo, GTA é uma caixa de seleção | REB-17 |
| Baixa por morte | Perda no resultado do lote; mortalidade por causa; evolução de rebanho | Só status e campos `baixa_*` | REB-12, REB-15, REB-42 |
| Baixa por abate interno | Saída com peso e valor (consumo) | Só status (confere carência — correto) | REB-12 |
| Venda / abate (romaneio) | Baixa completa, receita, resultado do lote | Baixa e conta a receber feitas pelo romaneio (outro bloco); resultado do lote não é apurado | REB-18 |
| Pesagem | Peso atual, GMD, lotação em UA, projeção de abate | Peso atual e UA atualizam; GMD com quatro regras | REB-14 |
| Pesagem em massa | Apartação por peso, manejo do dia | Só pesagem | REB-35 |
| Manejo sanitário rápido | Baixa de estoque, custo no animal, carência | Usa a RPC da Sanidade (ok); aceita animal fora do rebanho | REB-09 |
| Manejo de pastagem (adubação, herbicida) | Baixa de insumo, custo do pasto, carência | Só status/datas e uma linha de auditoria | REB-16 |
| Reforma de pasto | Baixa de estoque pela rotina padrão, custo de formação por hectare, título de serviço | Baixa direta, custo fica só na reforma | REB-41 |
| Apontamento de máquina no pasto/lote (Frota) | Custo no pasto e no lote | Exibido no card do pasto e no detalhe do lote (ok); o rateio por estadia depende do histórico de lote estar íntegro | REB-04, REB-30 |
| Custo do animal (dossiê) | Mesmo número do custo por lote do Financeiro | Cálculo próprio no navegador, com rateio errado | REB-01 |
| Finalizar lote | Fechamento com resultado gravado | Só muda o status | REB-18 |
| Fechar mês do rebanho | Evolução por era, trava de lançamentos retroativos | Conta eventos; trava só pesagem, sanidade, reprodução e data de baixa | REB-15 |
| Nascimento (Reprodução) | Bezerro no rebanho, no pasto e no lote da mãe, com mãe vinculada | Cria o bezerro com `mae_brinco` (texto); sem `mae_id` nem data de entrada | REB-05, REB-24 |
| Castração / desmama | Categoria, lote de destino, peso de desmama | Não existem como manejo | REB-10, REB-35 |
| Limite de animais do plano | Bloqueio e aviso antecipado | Servidor bloqueia corretamente; aviso da tela conta por fazenda | REB-43 |

---

## Precisa de teste ao vivo

Use dados descartáveis com prefixo `ZZA-` no tenant de teste e limpe ao final.

1. **Lotação desligada do lote (REB-02).** Pastos → anotar cabeças do pasto P. Lotes → criar lote `ZZA-L1` com pasto P → Associar animais → escolher 3 animais sem lote e sem pasto → confirmar. Voltar a Pastos: esperado hoje, P continua com a mesma contagem.
2. **Edição muda lote sem histórico (REB-04).** Animais → Editar um animal do `ZZA-L1` → trocar Lote para outro → Salvar. Lotes → Detalhes do `ZZA-L1`: esperado hoje, nenhuma movimentação nova. Dossiê do mesmo animal → Editar → trocar o lote → Salvar: aviso de sucesso e o lote não muda.
3. **Bastão (REB-07).** Cadastrar `ZZA-RF1` com chip `076 0000 1234 5678` no `ZZA-L1`. Pesagem → Pesagem em massa → lote `ZZA-L1` → no campo "Bastão RFID" colar `076000012345678` + Enter: esperado hoje, "não encontrado neste lote". Colar `ZZA-RF1`: encontra.
4. **Pesagem retroativa (REB-05).** Cadastrar `ZZA-P1` hoje com peso 200. Pesagem → Nova pesagem → `ZZA-P1`, data de 30 dias atrás, 180 kg: esperado hoje, recusa "anterior à entrada do animal".
5. **Quarentena sem saída (REB-08).** Novo animal `ZZA-Q1` com status de entrada "Quarentena". Lotes → Associar animais: `ZZA-Q1` não aparece. Animais → Editar `ZZA-Q1`: status travado. Conferir que não há botão que o torne Ativo.
6. **Manejo em animal morto (REB-09).** Baixar `ZZA-P1` por morte com data de ontem. Aba "Todos" → linha do `ZZA-P1` → Manejo → Pesagem → hoje, 210 kg → Registrar: esperado hoje, aceita e o peso atual muda. Repetir com a aba Sanitário e um produto com saldo: conferir se o estoque baixa (confirma ou derruba a suspeita).
7. **Brinco de animal morto (REB-06).** Com `ZZA-P1` morto, Novo animal com brinco `ZZA-P1`: esperado hoje, "Brinco já cadastrado".
8. **Campos que somem (REB-21, REB-22).** Novo animal `ZZA-N1`, nome "Teste", origem Comprado, fornecedor e NF preenchidos, categoria escolhida à mão "Touro" para macho de 10 meses. Salvar e reabrir: nome, fornecedor e NF vazios; a lista mostra "Bezerro".
9. **Rascunho apagado no erro (REB-23).** Novo animal repetindo um brinco existente **sem sair do campo brinco** (clicar direto em Salvar): erro do servidor; fechar e clicar em Novo animal: conferir se o rascunho voltou.
10. **Custo no dossiê (REB-01).** Lote `ZZA-L2` com 4 animais; Estoque → saída de um produto para o lote (R$ 400); remanejar 3 animais para outro lote; abrir o dossiê do que ficou: esperado hoje, custos diversos R$ 400 (o certo seria R$ 100). Associar um animal novo ao `ZZA-L2` e abrir o dossiê dele: recebe parte do custo anterior à entrada.
11. **Permissão nas RPCs (REB-03).** Com o usuário de leitura do tenant de QA (ver memória `saas-tenant-qa-compras-usuarios-teste`), no console do navegador: `supabase.rpc('assign_animals', {p_animal_ids:[<id>], p_target_lot_id:<lote>, p_date:'<hoje>', p_motivo:'teste', p_tenant_id:<tenant>, p_user_id:null})`. Esperado hoje: `success: true`.
12. **Movimentação de pasto com perfil só de pastos (REB-13).** Usuário com `bovinocultura_pastos: read+write` e sem escrita em animais → Pastos → Associar animais → confirmar: esperado hoje, "Nenhum animal foi associado: eles já foram alocados em outro pasto".
13. **Linha do tempo com excluídos (REB-28).** Excluir uma pesagem de `ZZA-N1` e abrir o dossiê: conferir se a pesagem excluída ainda aparece na linha do tempo.
14. **Transferência pelo remanejamento (REB-17).** No modo "todas as fazendas", remanejar um animal com pasto para lote de outra fazenda marcando "GTA": conferir no dossiê/lista que a fazenda mudou e o pasto continua o da fazenda antiga.
15. **Lista cortada (REB-29).** Só se houver base com mais de 1.000 animais sem lote: Lotes → Associar animais → contar a lista.
16. **Carência divergente (REB-26).** Sanidade → manejo REALIZADO em `ZZA-N1` com carência de abate 30 e "carência (dias)" 0: lista mostra "Carência sanitária ativa"; dossiê: conferir se mostra "LIBERADO".
17. **Balança e bastão reais (REB-46).** Com indicador Tru-Test/Coimma e bastão: Pesagem → Balança → conectar → Pesagem em massa → modo "Curral Smart": peso estável preenche a linha; bastão posiciona o animal.
18. **Celular (REB-45).** Em tela de 375 px: abrir Animais, Pesagem em massa, Remanejar de pasto e Baixa; anotar o que estoura ou fica inacessível.
