# 07 — Frota / Máquinas: levantamento do zero (23/12/2026)

Auditoria feita só a partir do código atual (`C:\Saas\src`) e do retrato do banco (`scratchpad\db`: `funcoes\*.sql`, `views.sql`, `gatilhos.txt`, `tabelas.txt`, `constraints.txt`). Nada foi executado: não houve servidor, navegador nem gravação no banco. Não foram lidos documentos, testes nem histórico anteriores.

**Como ler a evidência**

- "db/…" = arquivo do retrato do banco (ex.: `db/funcoes/registrar_abastecimento.sql:146`).
- "confirmado no código" = li a linha citada. "hipótese a testar ao vivo" = a leitura indica, mas depende de comportamento que não executei.
- "leitura auxiliar" = trecho levantado por um agente de leitura que varreu as telas; quando não reli a linha, o achado está marcado como hipótese.

**Resumo:** 39 achados — P0: 2 · P1: 12 · P2: 19 · P3: 6.

---

## (a) Mapa do que existe

### Rotas (`src/routes/FrotaRoutes.tsx`)

| Rota                   | Tela                     | Guarda                |
| ---------------------- | ------------------------ | --------------------- |
| `/frota/dashboard`     | FleetDashboard           | `frota`               |
| `/frota/maquina`       | FleetManagement (8 abas) | `frota`               |
| `/frota/abastecimento` | FuelManagement           | `frota_abastecimento` |
| `/frota/manutencao`    | MaintenanceManagement    | `frota_manutencao`    |
| `/frota/campo`         | CampoFrota (celular)     | `frota`               |

### Painel (`FleetDashboard.tsx`)

- KPIs: Disponibilidade agora, Custo lançado (12 meses), MTBF (histórico), Preço médio do litro → RPCs `calculate_fleet_kpis`, `get_fleet_fuel_kpis`.
- "Indicadores do período" (`FleetPeriodIndicators`) → RPC `frota_indicadores` (mês, 30 ou 90 dias): combustível, oficina, disponibilidade, horas paradas, MTBF, MTTR.
- Monitor de saúde (máquinas paradas / revisão a vencer), atividade recente.
- Botões: Relatórios, Ver ordens de serviço, Ver plano, Ver abastecimentos (só navegação).

### Máquinas (`FleetManagement.tsx`, abas por `?aba=`)

| Aba                | Componentes                                                                                      | Grava em                                                                                                                                   |
| ------------------ | ------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------ |
| Máquinas           | lista / cards (padrão) / kanban (`MaintenanceBoard`), `MachineForm`, `BaixaMaquinaModal`, dossiê | `maquinas`; RPC `frota_baixar_maquina`, `frota_desfazer_baixa`                                                                             |
| Apontamento de uso | `UsageLog`, `PlannedOperations`, `TelemetryImport`, `PendenciasAparelho`                         | `frota_apontamentos`, `frota_operacoes_planejadas`; views `vw_frota_rateio`, `vw_frota_conciliacao_mensal`, `vw_frota_planejado_realizado` |
| Fretes             | `Freights`, `FreightReport`                                                                      | RPC `frota_frete_salvar_idem` → `frota_frete_salvar`, `frota_frete_excluir`; view `vw_frota_fretes`                                        |
| Operadores         | `Operators`                                                                                      | `frota_operadores`; view `vw_frota_operadores`; RPC `frota_operadores_custos`                                                              |
| Documentos         | `Documents`                                                                                      | `frota_documentos`; RPC `frota_documento_renovar`, `gerar_conta_pagar_documento`                                                           |
| Pneus              | `Tires`, `TireEventPanel`                                                                        | `frota_pneus`; RPC `frota_pneu_evento` → `frota_pneu_eventos`                                                                              |
| Bomba interna      | `PumpClosing`, `DieselReceiptPanel`                                                              | `frota_bomba_fechamentos` (RPC `frota_bomba_ajustar`), `frota_recebimentos_diesel`, `frota_comboios`                                       |
| Checklist          | `Checklist` (+ modelos)                                                                          | `frota_checklists`, `frota_checklist_modelos`                                                                                              |

Dentro da edição da máquina (passo 4 do `MachineForm`): `MachineMeterAndRelease` (RPC `frota_trocar_medidor`, `frota_liberar_maquina`), `MachineCostBreakdown` (`vw_frota_custo_composicao`), `MachineLubricants` (`frota_lubrificantes`), `MachineOccurrences` (`frota_ocorrencias`, RPC `gerar_conta_pagar_ocorrencia`), `MachineQrLabel`.

Botões por máquina: Logs/Dossiê, Editar, Dar baixa, Desfazer baixa, Excluir. Cabeçalho: Novo ativo, busca, classe, modos de visão, filtros, exportar CSV/Excel/PDF.

### Abastecimento (`FuelManagement.tsx` + `FuelForm.tsx`)

- Abas: Abastecimentos (lista) e Análise por Ativo (`FuelAnalysisView`). Painel lateral "Consumo por máquina".
- Novo registro: 2 etapas (dados gerais; combustível). Origem: bomba interna (baixa do tanque) ou posto (à vista, a prazo, não lançar).
- RPCs: `registrar_abastecimento`, `registrar_abastecimento_com_titulo` (→ `gerar_conta_pagar_abastecimento` + `financeiro_baixar_titulos`), `excluir_abastecimento`.
- Editar: só medidor, responsável, recibo, tanque cheio e fornecedor (`update` direto).
- Fila do aparelho (`frota_abastecimento_fila`) com Reenviar / Corrigir / Descartar.

### Manutenção (`MaintenanceManagement.tsx`)

- Abas: OS Ativas, Histórico (kanban padrão ou lista), Preventivas (`PreventivePlan`, `PlanItemForm`).
- `MaintenanceForm` (3 etapas; peças do almoxarifado pelo `ConsumptionCart`) → RPC `salvar_manutencao_frota`.
- `OSClosingPanel` → RPC `concluir_manutencao_frota` (custos, mão de obra própria, parada, leitura, conta a pagar).
- `OSPayablePanel` → RPC `gerar_conta_pagar_manutencao`. Plano → RPC `abrir_os_do_plano`.
- Status: aberta → na oficina ⇄ aguardando peças → concluída; cancelada.

### Campo (`CampoFrota.tsx`)

Menu com 4 botões grandes: Abastecer (só bomba interna), Apontar horas, Avisar defeito ou quebra (`DefeitoCampo` → OS corretiva), Checklist de saída (link para a tela de escritório). Leitor de QR da máquina.

### Banco — gatilhos que carregam as regras

- **Medidor:** `update_machine_meter_on_fueling`, `fn_frota_apontamento_atualiza_medidor`, `fn_frota_checklist_leitura`, `update_machine_status_on_maintenance` (sobem a leitura da máquina); `trg_frota_reverter_medidor` (desfaz ao excluir); `frota_trocar_medidor` (troca de painel, com deslocamento).
- **Estoque:** `registrar_abastecimento` (SAIDA `abastecimento_id:`), `fn_os_item_baixa_estoque` / `fn_os_item_devolve_estoque` (SAIDA `manutencao_item:`), `frota_bomba_ajustar` (ajuste `ajuste_bomba:`).
- **Financeiro:** `fn_frota_titulo_grava` / `fn_frota_titulo_remove` / `fn_frota_recebivel_grava` (títulos de posto, oficina, frete, documento, multa), sincronizadores de título de abastecimento e OS.
- **Custo:** `fn_frota_apontamento_valida` (congela custo/hora), `fn_frota_apontamento_custo_operador`, views `vw_frota_custo_maquina`, `vw_frota_custo_realizado`, `vw_frota_custo_composicao`, `vw_frota_maquinario_animal`, `vw_pasto_maquinario_animal`, `vw_frota_frete_animal`.
- **Outros:** `fn_frota_checklist_abre_os`, `fn_frota_cnh_bloqueia`, `fn_frota_bomba_valida`, `enforce_tenant_maquina_limit`, `fn_maquina_protege_exclusao`, `fn_periodo_contabil_por_coluna` (abastecimentos, apontamentos, fretes, OS).

---

## (b) Achados

### P0 — dado errado

#### FRO-01 · P0 · bug — No celular, "Apontar horas" grava horas como quilômetros em caminhão, picape e moto

- **Evidência (confirmado no código):** `CampoFrota.tsx:477` rótulo fixo "Horas trabalhadas"; `:250` envia `uso: h`. A lista de máquinas (`motorizadas`) inclui veículos de hodômetro. No banco, `uso` está na unidade do medidor da máquina: `vw_frota_rateio` (`db/views.sql:1772-1773`) soma `uso` como km quando `fn_maquina_usa_km`; o custo é `uso × custo_unitario` (coluna gerada, `types/database.types.ts:3037`). A tela de escritório trata certo (`UsageLog.tsx:407-433`).
- **Hoje:** o motorista digita "8" (horas) num caminhão; o sistema grava 8 km e o custo do serviço fica uma fração do real (8 × R$/km).
- **Deveria:** pedir a unidade da máquina (km para hodômetro, h para horímetro), como na tela de escritório.
- **Correção:** em `CampoFrota.tsx`, usar `emKm` (já calculado em `:129`) para trocar rótulo, mensagem e `placeholder`; para veículo, oferecer hodômetro inicial/final (o servidor calcula o uso). Aplicar o teto de 24 h só em horímetro.
- **Verificar:** apontar 8 num caminhão pelo campo e conferir unidade e custo em Apontamento de uso.

#### FRO-02 · P0 · regra de negócio — Leitura de horímetro/hodômetro não tem teste de salto; um dígito a mais contamina custo, depreciação e plano

- **Evidência (confirmado no código):** as quatro portas só sobem a leitura da máquina, sem teto: `db/funcoes/update_machine_meter_on_fueling.sql:9-18`, `fn_frota_apontamento_atualiza_medidor.sql:9-18`, `fn_frota_checklist_leitura.sql:24-28`, `update_machine_status_on_maintenance.sql:26-33`. `fn_abastecimento_valida.sql:45-61` só recusa leitura menor que a anterior. No cliente, `FuelForm.tsx:604-623` só avisa leitura menor. `MachineMeterAndRelease.tsx:22` lê "1.250" como 1,25.
- **Hoje:** digitar 45.200 em vez de 4.520 é aceito. Efeitos em cadeia:
  - plano preventivo passa a "vencido" (`db/views.sql:1667`);
  - a máquina vira "depreciada" e a depreciação zera (`fn_frota_depreciacao_unidade_calc.sql:8`);
  - o custo/hora é diluído e **fica congelado** nos apontamentos lançados nesse intervalo (`fn_frota_apontamento_valida.sql:72-74`);
  - as leituras certas seguintes são recusadas como "menor que a anterior".
- **Deveria:** recusar (ou pedir confirmação com motivo) leitura que implique mais de 24 h/dia ou um teto de km/dia desde a leitura anterior.
- **Correção:** função única `fn_frota_valida_leitura(maquina, data, leitura, confirmar)` chamada nos 4 gatilhos e em `registrar_abastecimento`; teto = (dias desde a última leitura + 1) × 24 h (horímetro) ou × parâmetro de km/dia (hodômetro, padrão 1.200); erro `LEITURA_SUSPEITA` com reenvio confirmado, no mesmo padrão de `COMBUSTIVEL_DIVERGENTE`. Usar `lerNumeroBR` em `MachineMeterAndRelease.tsx`.
- **Verificar:** abastecer com leitura 10× maior e ver a recusa; confirmar que apontamentos seguintes mantêm o custo/hora.

### P1 — regra errada ou lacuna que compromete o uso

#### FRO-03 · P1 · integração — Abastecimento guardado sem sinal no celular só é enviado quando alguém abre a tela de escritório

- **Evidência (confirmado no código):** `CampoFrota.tsx:196-202` enfileira e avisa "Envie em Abastecimentos"; a tela de campo não usa `useFilaPendencias`. O reenvio só existe em `FuelManagement.tsx:212-231`, rota que exige `frota_abastecimento`.
- **Hoje:** o diesel não baixa do tanque até alguém abrir `/frota/abastecimento` naquele mesmo aparelho; o operador de campo pode nem ter acesso à tela.
- **Deveria:** a tela de campo reenviar sozinha ao voltar o sinal e mostrar "N pendentes".
- **Correção:** usar `useFilaPendencias` com `filaAbastecimento` em `CampoFrota.tsx` e exibir `PendenciasAparelho` no menu.
- **Verificar:** abastecer offline no campo, voltar o sinal sem sair da tela e conferir a baixa do tanque.

#### FRO-04 · P1 · regra de negócio — Máquina bloqueada pelo checklist continua recebendo apontamento e abastecimento

- **Evidência (confirmado no código):** `fn_frota_apontamento_valida.sql:20` só recusa `inactive`; `registrar_abastecimento.sql` não olha a situação. O escritório apenas avisa (`FuelForm.tsx:557-561`, `UsageLog.tsx:496`). A tela de campo não avisa nada (lista `motorizadas`, sem checar `status`).
- **Hoje:** checklist reprova freio (item crítico), a máquina vira "Quebrada", e o operador aponta 8 h de trabalho nela no mesmo dia.
- **Deveria:** com o parâmetro `frotaChecklistBloqueia` ligado, recusar apontamento de máquina `broken` até a liberação (`frota_liberar_maquina`) ou a conclusão da OS; abastecer pode continuar com aviso.
- **Correção:** em `fn_frota_apontamento_valida`, `IF TG_OP='INSERT' AND status='broken' AND parâmetro>=1 THEN RAISE`; em `CampoFrota.tsx`, mostrar a situação ao escolher a máquina.
- **Verificar:** reprovar item crítico e tentar apontar pelo campo.

#### FRO-05 · P1 · regra de negócio — Apontamento lançado sem custo calculado fica zerado para sempre

- **Evidência (confirmado no código):** `vw_frota_custo_maquina` só devolve custo com ≥3 leituras, ≥30 dias e ≥50 h/1.000 km (`db/views.sql:1133-1142, 1163`). Sem isso e sem `custo_hora_referencia`, `custo_unitario` nasce nulo (`fn_frota_apontamento_valida.sql:72-80`). `fn_frota_recalcular_referencia.sql:9-12` só reprocessa `custo_origem='REFERENCIA'`; `fn_frota_referencia_preenche.sql` só age quando alguém preenche a referência.
- **Hoje:** cliente novo passa os primeiros 30 dias apontando com custo nulo; quando o custo medido passa a existir, o histórico não é corrigido. A tela mostra "⚠ sem custo" (`UsageLog.tsx:185-188`), mas o rateio para lote/pasto/animal ignora essas linhas.
- **Deveria:** preencher os apontamentos sem custo quando a máquina ganha custo medido, e sugerir a referência no cadastro.
- **Correção:** em `fn_frota_recalcular_referencia`, incluir `custo_unitario IS NULL AND custo_origem IS NULL`; no `MachineForm`, sugerir `custo_hora_referencia` por classe; botão "Recalcular apontamentos sem custo".
- **Verificar:** máquina nova, 5 apontamentos; depois de 3 leituras em 30 dias, conferir se o custo aparece.

#### FRO-06 · P1 · integração — O custo do operador entra no rateio por pasto/lote, mas não chega ao custo do animal

- **Evidência (confirmado no código):** `vw_frota_rateio` soma `custo_total + custo_operador` (`db/views.sql:1774`). Já `vw_frota_maquinario_animal` (`:1555, 1565, 1572`), `vw_pasto_maquinario_animal` (`:2097, 2114`) e `get_dashboard_custeio.sql:105` usam só `custo_total`.
- **Hoje:** o mesmo serviço custa um valor no rateio da Frota e outro (menor) no custo do animal e da arroba.
- **Deveria:** as três visões usarem `custo_total + custo_operador`.
- **Correção:** trocar a expressão nas duas views e no custeio; conferir quem mais lê essas views (`fn_resultado_lotes_calc`, `vw_frota_cpv_vendidos`).
- **Verificar:** operador com R$/h, apontamento em lote; comparar rateio × custo por animal.

#### FRO-07 · P1 · regra de negócio — Disponibilidade conta 24 h/dia de parada para qualquer OS corretiva em aberto

- **Evidência (confirmado no código):** `frota_indicadores.sql:46-53` — sem `parada_inicio`, toda corretiva não cancelada soma `(dias da OS no período) × 24`, inclusive `open`. O checklist cria OS corretiva `open` "Pendências do checklist" para item não crítico (`fn_frota_checklist_abre_os.sql:75-80`), e `fn_maquina_recalcula_situacao.sql:19-22` só considera parada `in_progress`/`waiting_parts`.
- **Hoje:** uma lanterna queimada registrada no checklist derruba a disponibilidade como se o trator estivesse parado até a OS ser concluída. Preventivas não entram nas horas paradas.
- **Deveria:** horas paradas = intervalo informado de parada; sem ele, só o tempo em "na oficina"/"aguardando peças"; incluir a parada de preventiva.
- **Correção:** gravar `parada_inicio` ao entrar em `in_progress` e `parada_fim` ao concluir (se vazios), em `fn_manutencao_frota_normaliza`; em `frota_indicadores`, ignorar OS `open` sem parada e incluir preventivas.
- **Verificar:** OS corretiva aberta há 10 dias, máquina operando; comparar disponibilidade antes/depois.

#### FRO-08 · P1 · integração — Conferência da bomba ignora o diesel que saiu para o comboio (e qualquer saída que não seja abastecimento)

- **Evidência (confirmado no código):** `vw_frota_bomba_fechamento` soma só saídas com `observacao LIKE 'abastecimento_id:%'` (`db/views.sql:642`). A transferência grava SAIDA com `transfer_id:` (`registrar_movimentacao_estoque.sql:153-161`).
- **Hoje:** fazenda que carrega o comboio pela bomba do tanque principal vê "Saiu sem lançamento" em todo fechamento — alarme falso que tira o crédito do controle de desvio.
- **Deveria:** litros lançados = abastecimentos + transferências de saída + requisições daquele tanque no período, descontados estornos.
- **Correção:** ampliar o filtro da view para toda SAIDA do depósito/produto, exceto `ajuste_bomba:%` e estornos; mostrar a composição na tela.
- **Verificar:** transferir 500 L para o comboio, abastecer 300 L, fechar com 800 L na bomba.

#### FRO-09 · P1 · integração — Depreciação no DRE: estoura no mês da troca de medidor e some para máquina parada ou sem leitura

- **Evidência (confirmado no código):** `financeiro_dre_economico.sql:23-40` calcula `max − min` das leituras do mês **sem** o filtro `fn_frota_leitura_na_escala_atual`, que as outras visões usam (`db/views.sql:733`). A depreciação é só por uso (`fn_frota_depreciacao_unidade_calc.sql`); `vida_util_anos` existe na tabela, mas não está no formulário e só é lida em `FleetDashboard.tsx:70`.
- **Hoje:** trocar o painel (8.000 h → 0) no meio do mês gera 8.000 h × R$/h de depreciação no DRE. Máquina sem leituras (gerador, moto sem hodômetro lançado) ou com uma leitura no mês deprecia zero.
- **Deveria:** usar a escala corrente do medidor e ter piso por tempo (linear pela vida em anos) quando o uso for baixo ou não medido.
- **Correção:** aplicar o filtro de escala no DRE; depreciação mensal = maior entre "por uso" e "linear por tempo" (`vida_util_anos` no `MachineForm`).
- **Verificar:** registrar troca de medidor e abrir o DRE do mês.

#### FRO-10 · P1 · regra de negócio (SaaS) — Limite de máquinas do plano só é conferido no cadastro; reativar burla

- **Evidência (confirmado no código):** `enforce_tenant_maquina_limit` é `BEFORE INSERT` (`db/gatilhos.txt:244`) e ignora `inactive`. `frota_desfazer_baixa.sql:27` volta a `active` sem conferir; o `MachineForm` permite marcar "Inativo" e depois "Operacional" (`MachineForm.tsx:1147-1150`).
- **Hoje:** inativa-se uma máquina, cadastra-se outra e reativa-se a primeira: a conta passa do limite. Implementos (grade, carreta) também contam como máquina.
- **Deveria:** conferir o limite em toda passagem de `inactive` para ativa; decidir comercialmente se implemento conta.
- **Correção:** gatilho `BEFORE INSERT OR UPDATE OF status` com a mesma regra; em `fn_saas_uso_frota` e no gatilho, excluir `classe='IMPLEMENTO'` se a decisão for essa.
- **Verificar (hipótese a testar ao vivo):** plano com limite N; inativar, cadastrar, reativar.

#### FRO-11 · P1 · bug — Visão padrão mostra só 20 registros: cards de máquinas e kanban de OS

- **Evidência (confirmado no código):** `FleetManagement.tsx:134` pagina de 20 e o paginador só existe na lista (`:1174`); cards é o modo padrão. Em manutenção, `useMaintenanceData.ts:25` pagina de 20 e o kanban recebe `orders` sem paginador (`MaintenanceManagement.tsx:376-390`).
- **Hoje:** da 21ª máquina/OS em diante nada aparece, sem aviso; os contadores das colunas contam só a página.
- **Deveria:** cards com paginação ou rolagem; kanban com todas as OS ativas.
- **Correção:** renderizar o paginador nos cards; no kanban, buscar as OS ativas sem página (`buscarTodasAsLinhas`).
- **Verificar:** tenant com 25 máquinas e 25 OS abertas.

#### FRO-12 · P1 · bug — Multa ou sinistro digitado "1.250,00" é gravado como R$ 0,00

- **Evidência (confirmado no código):** `MachineOccurrences.tsx:67` — `Number(String(valor).replace(',', '.')) || 0`. "1.250,00" vira "1.250.00" → `NaN` → 0; "1.250" vira 1,25.
- **Deveria:** usar o leitor de número brasileiro do projeto (`lerNumeroBR`, já usado em `DieselReceiptPanel.tsx:104`).
- **Verificar:** lançar multa de 1.250,00 e conferir o valor.

#### FRO-13 · P1 · bug — Editar máquina sem ano cadastrado falha, e a edição grava valores que ninguém informou

- **Evidência:** `FleetManagement.tsx:275-277` troca nulo por `'N/A'` em modelo e ano (confirmado). O bloqueio no validador e os padrões inventados (ano-modelo = ano atual, combustível = Diesel, juros = 6) vêm da leitura auxiliar (`MachineForm.tsx:279-290`) — **hipótese a testar ao vivo**.
- **Deveria:** formulário receber o valor real (nulo) e campos opcionais continuarem vazios.
- **Correção:** não mascarar nulos na lista que alimenta o formulário (formatar só na exibição).
- **Verificar:** editar máquina importada sem ano; conferir se salva e o que mudou.

#### FRO-14 · P1 · regra de negócio — Período fechado pode travar a conclusão de OS iniciada no mês anterior

- **Evidência (confirmado no código):** `trg_periodo_contabil_manutencao_frota` usa `data_inicio` como data e vigia `custo`, `custo_pecas_externas`, `custo_mao_obra`, `custo_pecas_estoque` (`db/gatilhos.txt:222`; `fn_periodo_contabil_por_coluna.sql:18-37`).
- **Hoje (hipótese a testar ao vivo):** OS aberta em novembro; mês fechado; em dezembro lança-se peça ou conclui-se com custo → mudança de custo com data em período fechado → recusa.
- **Deveria:** o custo da OS competir no mês em que a peça saiu ou o serviço foi concluído.
- **Correção:** período pela data de conclusão (ou do lançamento do item); a mesma regra nas views de custo, que hoje usam `data_inicio`.
- **Verificar:** fechar o mês e concluir OS antiga com mão de obra.

### P2 — usabilidade e melhorias relevantes

#### FRO-15 · P2 · regra de negócio — OS pode nascer ou virar "Concluída" pelo formulário, sem o fechamento

- **Evidência (confirmado no código):** status "Concluída" disponível no `MaintenanceForm`; `salvar_manutencao_frota.sql:23-34` não grava `data_fim`, parada nem mecânico; o gatilho põe `data_fim = now()` (`fn_manutencao_frota_normaliza.sql:81`). Leitura auxiliar: `MaintenanceForm.tsx:318-324` libera o botão antes da resposta (duplo clique duplica) e apaga o rascunho mesmo com erro.
- **Hoje:** registrar hoje um conserto de 10 dias atrás gera 11 dias de "reparo" no MTTR; não passa pela conta a pagar.
- **Correção:** tirar "Concluída" do formulário (concluir só pelo painel) ou abrir o `OSClosingPanel` ao escolhê-la; desabilitar Salvar com `isSaving`; limpar o rascunho só no sucesso.

#### FRO-16 · P2 · regra de negócio — Reabrir preventiva não desfaz o plano; fechamento retroativo é barrado

- **Evidência (confirmado no código):** `update_machine_status_on_maintenance.sql:17-60` só age ao concluir; reabrir ou cancelar mantém `ultimo_medidor_revisao`/`ultima_data`. `OSClosingPanel.tsx:170-175` exige leitura ≥ atual mesmo com data de conclusão passada.
- **Correção:** ao sair de `completed`, recalcular o último serviço pelo histórico; no painel, comparar com a leitura da data informada.

#### FRO-17 · P2 · regra de negócio — Custo/hora: juros de 6% embutidos por padrão, aluguel some, seguro e multa ficam fora

- **Evidência (confirmado no código):**
  - `maquinas.taxa_juros_aa` nasce 6 (`db/tabelas.txt`) e entra em "outros" (`db/views.sql:1095`), logo no custo congelado e no custo do animal — mas não no DRE.
  - O aluguel estimado zera se existir **qualquer** título com `maquina_id` na janela (`:1091-1094`).
  - Títulos gerados pela Frota não levam `maquina_id` (`fn_frota_titulo_grava.sql:54-61`): seguro, IPVA, licenciamento, multa e sinistro não entram no custo/hora; pneus só na composição. `custoMaquina.ts:71` admite "Sem operador nem seguro".
- **Hoje:** dois custos/hora diferentes para a mesma máquina (lista × composição) e custo econômico misturado com contábil sem o usuário saber.
- **Correção:** um custo só, com a composição visível (combustível, oficina, pneus, depreciação, fixos, juros, operador); juros opcional por parâmetro do cliente (padrão desligado para custo contábil); aluguel zerado só por título da categoria de aluguel.

#### FRO-18 · P2 · lacuna — Recebimento de diesel é só conferência de régua; não se liga à nota nem ao estoque

- **Evidência (confirmado no código):** `DieselReceiptPanel.tsx:114-122` grava só nota, litros e régua; o texto da tela diz "A entrada no estoque continua sendo a nota de compra" (`:171-173`). As colunas `densidade` e `temperatura_c` existem na tabela e não estão na tela. Leitura auxiliar: sem editar/excluir, aceita data futura.
- **Hoje:** dois lançamentos para o mesmo caminhão de diesel (compra + conferência) e a falta apurada não vira ocorrência nem ajuste.
- **Correção:** vincular à nota de entrada (escolher a NF pendente do tanque), mostrar a diferença antes de salvar, e oferecer "registrar falta" (ocorrência para o fornecedor) quando passar da tolerância.

#### FRO-19 · P2 · regra de negócio — Fechamento da bomba: exclui do meio, deixa ajuste órfão e ajusta sem confirmar

- **Evidência (confirmado no código):** `fn_frota_bomba_valida` só roda em INSERT/UPDATE (`db/gatilhos.txt:152`); o DELETE só confere permissão. `useFleetControls.ts:778-794` exclui direto, mesmo com `ajuste_movimentacao_id`. `:738` grava `fazenda_id` da fazenda ativa, não a do tanque. Leitura auxiliar: "Gerar ajuste" sem confirmação (`PumpClosing.tsx:309`).
- **Correção:** permitir excluir só o último fechamento e sem ajuste (ou estornar o ajuste junto); confirmar o ajuste mostrando litros e valor; `fazenda_id` do depósito.

#### FRO-20 · P2 · regra de negócio — Checklist: fazenda da sessão, exclusão que não desfaz, itens já "OK"

- **Evidência (confirmado no código):** `useFleetControls.ts:927` grava `fazenda_id: activeFarmId || null`; a OS automática herda esse valor (`fn_frota_checklist_abre_os.sql:46-51`) — na Visão Global nasce sem fazenda (**hipótese:** some das listas filtradas por fazenda). Excluir o checklist não cancela a OS nem libera a máquina (`manutencao_frota.checklist_id ON DELETE SET NULL`). Itens nascem `ok: true` (`:857`). Não há trava de um checklist por máquina/dia.
- **Correção:** fazenda sempre a da máquina (no gatilho `fn_frota_checklist_valida`); itens sem resposta até o operador tocar; ao excluir, perguntar o que fazer com a OS; aviso de "máquina saiu sem checklist hoje".

#### FRO-21 · P2 · regra de negócio — Habilitação: bloqueio desligado, só veículo de estrada, por nome, sem categoria

- **Evidência (confirmado no código):** `fn_frota_cnh_bloqueia.sql:13` (parâmetro padrão 0; `BovinoculturaSettingsTab.tsx:116`), `:17-20` (só máquina de km no apontamento), `:21-23` (busca por nome). Não há conferência categoria × classe (categoria B em caminhão). `fn_frota_apontamento_custo_operador.sql:10-12` também casa por nome: homônimos pegam o R$/h errado. O cadastro não tem CPF nem nº da CNH.
- **Correção:** telas enviarem `operador_id`; categoria mínima por classe (CAMINHAO → C/D/E; MOTO → A); bloquear também documento do operador vencido (toxicológico, NR-31) conforme parâmetro.

#### FRO-22 · P2 · lacuna — Pneus: sem sulco e pressão, vida não acumula, sem estoque nem financeiro

- **Evidência (confirmado no código):** `frota_pneus` não tem sulco/pressão (`db/tabelas.txt`); `frota_pneu_evento.sql:50-53` zera `medidor_instalacao` na remoção e na recapagem, e `vw_frota_pneus` só calcula "rodado" enquanto em uso (`db/views.sql:1726-1733`) — a vida anterior se perde. `maquina_id` é obrigatório até para pneu em estoque. Compra e recapagem não geram título nem movimentam estoque.
- **Correção:** coluna de uso acumulado (somar ao remover), medição de sulco por evento com alerta de mínimo, pneu de estoque sem máquina, recapagem com conta a pagar opcional.

#### FRO-23 · P2 · lacuna — Lubrificante registrado na máquina não baixa estoque nem entra no custo

- **Evidência (confirmado no código):** `frota_lubrificantes` só tem litros e compartimento; `fn_frota_lubrificante_valida.sql` só valida a máquina; a tela avisa que não baixa estoque (leitura auxiliar). Há dois caminhos para o mesmo óleo: aqui e como item do abastecimento (`registrar_abastecimento.sql:101-102`).
- **Correção:** um caminho só — reposição escolhe produto e depósito e gera SAIDA com `maquina_id`; ou remover o painel e orientar o lançamento pelo abastecimento/OS.

#### FRO-24 · P2 · integração — Alertas: só a preventiva vencida avisa; o resto depende de abrir a tela

- **Evidência (confirmado no código):** `useFrotaAlerts.ts:16-22` e `fn_alertas_operacionais_push.sql:41-44` contam só plano vencido. Documento/CNH a vencer, pneu no fim, consumo alto, bomba divergente e máquina bloqueada não geram aviso. Os hooks invalidam a chave `'frota-avisos'` (`useFleetControls.ts:170, 471, 715, 918`), que não existe — a chave real é `'frota-alerts'`.
- **Correção:** um resumo de avisos da Frota (view única) alimentando o sino, a barra lateral e o push; corrigir a chave e invalidar ao concluir OS.

#### FRO-25 · P2 · usabilidade — Modo campo incompleto para o dia a dia

- **Evidência (confirmado no código):** abastecer só da bomba interna (`CampoFrota.tsx:171`, `is_interno: true`) — sem posto na estrada; checklist é link `<a href>` para a tela de escritório, com recarga completa da página (`:325-331`); "Avisar defeito" não guarda offline (`DefeitoCampo.tsx:40-66`); apontar não tem implemento nem leitura do medidor; "Quem abasteceu" e "Operador" dividem o mesmo campo lembrado (`:72`).
- **Correção:** checklist e defeito dentro do modo campo com a mesma fila offline; abastecimento em posto com foto do cupom; implemento e medidor opcionais no apontamento.

#### FRO-26 · P2 · usabilidade — Editar abastecimento aceita mudar data e máquina, mas ignora em silêncio

- **Evidência (confirmado no código):** `FuelManagement.tsx:443-458` grava só 5 campos; `FuelForm.tsx:549-556` (máquina) e `:662-668` (data) seguem editáveis na edição.
- **Correção:** bloquear os campos não editáveis com a explicação "para mudar, exclua e lance de novo".

#### FRO-27 · P2 · regra de negócio — Planejado × realizado soma tudo que a máquina fez na janela

- **Evidência (confirmado no código):** `vw_frota_planejado_realizado` (`db/views.sql:1611-1616`) soma horas por máquina/pasto sem atividade nem implemento, e **todo** o diesel da máquina no período. Duas operações na mesma janela contam as mesmas horas.
- **Correção:** apontamento apontar para a operação planejada (`operacao_id`), e o diesel ser estimado por consumo × horas.

#### FRO-28 · P2 · regra de negócio — MTBF e MTTR com bases diferentes na mesma tela

- **Evidência (confirmado no código):** `calculate_fleet_kpis.sql:56-68` (horas de toda a vida ÷ todas as corretivas, incluindo as do checklist) × `frota_indicadores.sql:63-78` (horas por diferença de leituras no período; apontamento só com "uso" digitado não conta). MTTR sem horário de parada = dias × 24 (conserto no mesmo dia = 24 h).
- **Correção:** uma definição só; horas trabalhadas = maior entre leitura e soma dos apontamentos; não contar "Pendências do checklist" como falha.

#### FRO-29 · P2 · bug — Documentos e ocorrências: "pago na hora" é ignorado; renovar descarta o arquivo

- **Evidência (confirmado no código):** as RPCs não recebem conta bancária (`gerar_conta_pagar_documento.sql:1`, `gerar_conta_pagar_ocorrencia.sql:1`; chamada em `useFleetControls.ts:218-227`), embora o componente ofereça a opção. `frota_documento_renovar.sql:20-23` não leva arquivo, emissor nem fornecedor, e a renovação não gera a conta do novo valor.
- **Correção:** aceitar `p_conta_bancaria` como em `gerar_conta_pagar_manutencao`; renovar com arquivo e opção de conta a pagar.

#### FRO-30 · P2 · regra de negócio — Baixa de máquina por dois caminhos; venda sem comprador

- **Evidência (confirmado no código):** "Inativo" no cadastro (`MachineForm.tsx:1147-1150`) inativa sem data, motivo nem valor. `frota_baixar_maquina.sql:45-47` aceita venda com `p_comprador_id` nulo. O resultado (venda − valor contábil) só volta na resposta — **hipótese:** não vai ao DRE. A baixa não trata pneus em uso, documentos ativos nem itens do plano.
- **Correção:** tirar "Inativo" do formulário (só pela baixa); comprador obrigatório na venda; lançar ganho/perda; arquivar documentos e pausar plano na baixa.

#### FRO-31 · P2 · bug — "Limpar" do filtro de manutenção esconde OS acima de R$ 50 mil

- **Evidência (confirmado no código):** inicial `maxCost: 1000000` (`MaintenanceManagement.tsx:60`); limpar grava 50000 (`MaintenanceFilterModal.tsx:44`); qualquer valor < 1.000.000 filtra (`useMaintenanceData.ts:72-73`). Leitura auxiliar: trocar aba/busca não volta à página 1.
- **Correção:** "sem teto" como estado explícito; resetar a página ao mudar filtro.

#### FRO-32 · P2 · regra de negócio — Fretes: pontos soltos

- **Evidência (confirmado no código):** valor de transportadora sem vencimento não gera título (`frota_frete_salvar.sql:210-216`) — o custo existe na Frota e não no Financeiro; custo por arroba usa 0,52 fixo (`db/views.sql:1415`) enquanto a cobrança usa o parâmetro (`frota_frete_salvar.sql:105`); a aba exige `frota_fretes`, a RPC exige `frota` (`:53`) e o gatilho `frota_fretes` (`fn_frota_permissao_frete_bomba.sql:7`).
- **Correção:** avisar "frete sem lançamento financeiro" na lista; um parâmetro só para rendimento; uma permissão só.

#### FRO-33 · P2 · usabilidade — Painel transforma falha de consulta em zero

- **Evidência (leitura auxiliar, hipótese a testar):** `FleetDashboard.tsx:126-137, 222, 484` — erro das RPCs vira "0,0%" de disponibilidade e "Nenhuma máquina parada".
- **Correção:** estado de erro com "tentar de novo".

### P3 — acabamento

#### FRO-34 · P3 · bug — Exportar na aba "Análise por Ativo" sai vazio; KPIs falam em "período" sem período

- **Evidência (confirmado no código):** `FuelManagement.tsx:598` filtra `tipo_combustivel === 'Especial'`; `:408` "abastecimento(s) no período"; `get_fleet_fuel_kpis.sql` soma todo o histórico; lista cortada em 1.000 (`:290`).

#### FRO-35 · P3 · regra de negócio — Lançamento só de Arla/óleo conta como combustível no consumo

- **Evidência (confirmado no código):** `registrar_abastecimento.sql:141-144` põe Arla+óleo em `litros`; `consumo.ts:144` soma `litros`. Usar `litros_combustivel`. O cadastro de combustível não tem Flex, GNV nem "não se aplica" (leitura auxiliar).

#### FRO-36 · P3 · usabilidade — Jargão e números fixos

- "TCO", "MTBF", "MTTR", "Logs", "Tipologia Mecânica", "Teto Orçamentário", "Volume Queimado"; barras com teto fixo (gasto ÷ 50.000, preço ÷ 10 — `FuelManagement.tsx:394, 419`); "Frota & Máquinas" × "Máquina & Frota" (leitura auxiliar).

#### FRO-37 · P3 · regra de negócio — Permissões inconsistentes

- `frota_bomba_ajustar.sql:22` exige `frota`, o gatilho exige `frota_bomba`; liberar máquina exige `frota_manutencao`; a tela de campo mostra "Abastecer" para quem não tem `frota_abastecimento` (`FrotaRoutes.tsx:41-48`).

#### FRO-38 · P3 · usabilidade — Plano padrão: cancelar mostra sucesso; Esc grava como "vencido"

- **Evidência (leitura auxiliar, hipótese a testar):** `usePreventivePlan.ts:186-219`.

#### FRO-39 · P3 · usabilidade — Listas cortadas sem aviso

- Apontamentos 500 (`useUsageLog.ts:102`), checklists 300 (`useFleetControls.ts:905`), fechamentos 500 (`:682`), documentos 1.000 (`:154`), pneus 2.000 (`:458`).

---

## (c) Integrações verificadas

| Integração                                                       | Situação                                                      | Evidência                                                                                                                                                                        |
| ---------------------------------------------------------------- | ------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Abastecimento interno → baixa do tanque                          | **OK**                                                        | `registrar_abastecimento.sql:117-127` (SAIDA `abastecimento_id:`, custo médio do depósito)                                                                                       |
| Exclusão de abastecimento → estorno                              | **OK**                                                        | `excluir_abastecimento.sql:24-39`                                                                                                                                                |
| Abastecimento em posto → conta a pagar / pagamento à vista       | **OK**                                                        | `registrar_abastecimento_com_titulo.sql:23-31`; título pago trava alteração (`fn_abastecimento_sincroniza_titulo.sql:19-21`)                                                     |
| Abastecimento → custo da máquina                                 | **OK**, com ressalva                                          | `db/views.sql:1057-1061`; custo zero se o tanque não tem custo médio                                                                                                             |
| Abastecimento do campo offline → estoque                         | **FALHA**                                                     | FRO-03                                                                                                                                                                           |
| OS → peças do estoque (saída, devolução, cancelamento)           | **OK**                                                        | `fn_os_item_baixa_estoque.sql`, `fn_os_item_devolve_estoque.sql`, `fn_manutencao_frota_cancelada_devolve_pecas.sql`; estorno manual barrado (`fn_frota_protege_saida_da_os.sql`) |
| OS → conta a pagar (só peças de fora + mão de obra de terceiros) | **OK**                                                        | `gerar_conta_pagar_manutencao.sql:31-55`; sincronização em `fn_manutencao_frota_sincroniza_titulo.sql`                                                                           |
| OS → situação e medidor da máquina, plano preventivo             | **OK** ao concluir; **falha** ao reabrir                      | FRO-16                                                                                                                                                                           |
| Checklist → OS corretiva e bloqueio                              | **OK** na criação; bloqueio **não é aplicado**                | FRO-04, FRO-20                                                                                                                                                                   |
| Apontamento → rateio por pasto/lote                              | **OK**                                                        | `vw_frota_rateio`                                                                                                                                                                |
| Apontamento → custo do animal                                    | **PARCIAL** (sem operador; sem custo quando nulo)             | FRO-05, FRO-06                                                                                                                                                                   |
| Frete → compra de gado (sem duplicar frete FOB)                  | **OK**                                                        | `frota_frete_salvar.sql:114-128`, `fn_compra_frete_unico.sql`                                                                                                                    |
| Frete → romaneio, contas a pagar e a receber                     | **OK**                                                        | `frota_frete_salvar.sql:90-98, 208-227`                                                                                                                                          |
| Frete → custo do animal                                          | **OK**                                                        | `vw_frota_frete_animal` (terceiros) + apontamento do caminhão próprio                                                                                                            |
| Bomba → conferência com o estoque                                | **PARCIAL** (ignora transferências)                           | FRO-08                                                                                                                                                                           |
| Recebimento de diesel → estoque / nota                           | **NÃO EXISTE**                                                | FRO-18                                                                                                                                                                           |
| Depreciação → DRE                                                | **PARCIAL** (erro na troca de medidor; só por uso)            | FRO-09                                                                                                                                                                           |
| Documentos e multas → contas a pagar                             | **OK** a prazo; à vista ignorado                              | FRO-29                                                                                                                                                                           |
| Documentos, multas, pneus → custo/hora                           | **NÃO**                                                       | FRO-17                                                                                                                                                                           |
| Alertas → notificações                                           | **PARCIAL** (só preventiva)                                   | FRO-24                                                                                                                                                                           |
| Limite por plano                                                 | **PARCIAL** (só no cadastro)                                  | FRO-10                                                                                                                                                                           |
| Período fechado                                                  | **OK** em abastecimento, apontamento e frete; **risco** em OS | FRO-14                                                                                                                                                                           |

---

## (d) Pontos fortes a preservar

- **Consumo de tanque cheio a tanque cheio**, com parciais somados, média ponderada e referência por meta ou mediana (`utils/consumo.ts`).
- **Operações atômicas no servidor:** abastecimento + baixa + título; OS + peças; frete + apontamento + títulos. Reenvio seguro pelo mesmo id (`registrar_abastecimento.sql:46-50`, `frota_frete_salvar_idem`).
- **Fila offline que nunca descarta sozinha**, separa "recusado" de "pendente" e permite corrigir e reenviar (`utils/filaOffline.ts`).
- **Troca de medidor com deslocamento**, ajustando plano, pneus e depreciação (`frota_trocar_medidor.sql`).
- **Combustível divergente do cadastro pede confirmação**; implemento não é abastecido; teto pela capacidade do tanque.
- **Custo da OS em quatro parcelas** (estoque, de fora, terceiros, mão de obra própria), com título só do que é devido a terceiros.
- **Custo/hora congelado no apontamento** e marcado como medido / estimado / manual; conciliação mensal de horas medidas × apontadas com alerta de "sem dono".
- **Proteções do Financeiro:** título pago trava valor, fornecedor e exclusão da origem; fornecedor inativo não recebe título.
- **Frete de venda não rateia para os animais que ficaram**; frete FOB já lançado na compra não duplica.
- **Máquina com histórico não é excluída** (orienta a baixa); baixa calcula valor contábil e resultado.
- **Sequência dos fechamentos da bomba** (data e leitura encadeadas) e conferência física com tolerância.
- **Etiqueta QR** que abre a tela de campo na máquina certa.

---

## (e) Roteiro de testes ao vivo sugerido

Usar um tenant de teste; cada cenário em transação com rollback quando for SQL direto.

1. **Campo — horas em veículo (FRO-01):** apontar "8" num caminhão em `/frota/campo`; conferir unidade e custo em Apontamento de uso.
2. **Leitura absurda (FRO-02):** abastecer trator com horímetro 10× maior; ver plano preventivo, "depreciada", custo/hora do apontamento seguinte e a recusa da próxima leitura correta.
3. **Fila do campo (FRO-03):** abastecer no campo sem rede; religar; conferir se o tanque baixou sem abrir `/frota/abastecimento`.
4. **Bloqueio (FRO-04):** checklist com freio reprovado; tentar apontar e abastecer pela tela de campo e pelo escritório.
5. **Custo zerado (FRO-05) e operador (FRO-06):** máquina nova, operador com R$/h, apontamentos em lote; depois de formar custo medido, comparar rateio × custo por animal.
6. **Disponibilidade (FRO-07):** checklist com item não crítico reprovado; 10 dias depois olhar "Indicadores do período".
7. **Bomba com comboio (FRO-08):** transferir 500 L ao comboio, abastecer 300 L, fechar com 800 L; depois gerar ajuste e excluir o fechamento (FRO-19).
8. **Troca de medidor e DRE (FRO-09):** trocar o painel no meio do mês e abrir o DRE econômico.
9. **Limite do plano (FRO-10):** plano com limite N; inativar, cadastrar outra, desfazer a baixa.
10. **Mais de 20 (FRO-11):** 25 máquinas e 25 OS; conferir cards e kanban.
11. **Multa "1.250,00" (FRO-12)** e **troca de medidor "1.250" (FRO-02)**.
12. **Editar máquina sem ano (FRO-13).**
13. **Período fechado (FRO-14):** fechar novembro; concluir em dezembro uma OS aberta em novembro com mão de obra.
14. **OS concluída pelo formulário com data antiga (FRO-15)**; reabrir preventiva (FRO-16).
15. **Posto externo:** à vista, a prazo e "não lançar"; excluir com título pago (deve recusar).
16. **OS com peças:** saldo insuficiente (nada grava), trocar quantidade, cancelar (peças voltam), título pago e alteração de valor.
17. **Frete de compra FOB já com frete na compra** (deve recusar) e frete de venda ligado ao romaneio.
18. **Documento "pago na hora" (FRO-29)** e renovação com arquivo novo.
19. **Checklist na Visão Global (FRO-20):** conferir onde aparece a OS criada.
20. **Baixa por venda sem comprador (FRO-30)** e desfazer.
