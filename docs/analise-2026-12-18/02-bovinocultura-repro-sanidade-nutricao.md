# Análise 02 — Bovinocultura: Reprodução, Sanidade e Nutrição (2026-12-18)

Escopo: ReproductionManagement (+ protocolos IATF), HealthManagement (sanidade), NutritionManagement, componentes/utilitários associados e RPCs/triggers das migrations. Partiu-se só do código atual (sem docs de revisão anteriores, sem memória). Somente leitura.

Convenção de evidência: `arquivo:linha`. Migrations citadas são a definição MAIS RECENTE da função que encontrei no repositório (a linha de base `20270402*`/`20270408*` repete muitas funções; conferir qual está viva no banco antes de corrigir).

---------------------------------------------------------------------------------------------------

## 1. Visão do que existe

### 1.1 Reprodução (`src/pages/Bovinocultura/ReproductionManagement.tsx`)
Abas: **Estação de Monta** (padrão), **Previsão de Partos**, **Protocolos** (sub-aba Templates). Cabeçalho (`:935-988`): DESMAMAR LOTE, LANÇAMENTO LOTE, NOVO REGISTRO / NOVO PROTOCOLO / NOVO TEMPLATE conforme a aba; todos sob `can('bovinocultura_reproducao','write')` e `canCreate` (exige fazenda selecionada).
- KPIs (`:992-998`) vindos de `useReportData('reproducao')`; alertas (`ReproductionAlerts`: parto atrasado/próximo, diagnóstico pendente, retoque, sem recobertura) com atalho "lançar em lote" para os animais do alerta (`:1000-1008`).
- `ConcepcaoPorPainel` (concepção por touro/sêmen/partida/inseminador + registro andrológico), `EstacaoMontaPanel` com abas Indicadores/Matrizes/Touros (`components/estacao/*`): serviço, concepção por serviço, prenhez, perda gestacional, natalidade, mortalidade até desmama, desmama, metas por estação, relação touro:vaca, lista de falhadas.
- Tabela paginada no servidor (15/pág.), busca por brinco com debounce, filtro avançado (`ReproductionFilterModal`), exportação CSV/Excel/PDF de TODOS os registros do filtro (`:508-556`), dossiê da matriz (`:558-683`, "próximo passo" por evento), editar, excluir (RPC com remoção da cria sem pesagem/manejo, `:452-506`). Desmama não é editável aqui (`:1169`).
- `ReproductionForm` (SidePanel em 3 etapas: Dados / Resultados / Produtos): tipos IATF, Palpação, Parto, Monta, Secagem (só aptidão leite); método de cobertura (IA, IATF, TE, FIV, monta), touro cadastrado, partida de sêmen, doadora/embrião, método e dias do diagnóstico, nº de fetos, crias (uma linha por cria, gemelar, natimorto), ECC, fármacos com baixa de estoque, rascunho automático, aviso de touro sem andrológico válido.
- `BatchReproModal` (lote de matrizes), `DesmamaModal` (peso, peso ajustado 205 d, lote de recria), `CriasDoParto`.
- Servidor: `register_reproduction_event` (idempotente via `_idem` + fila offline para evento novo), `register_reproduction_events_batch`, `rpc_delete_reproduction_event`, `recalcular_fase_reprodutiva`, `reproducao_painel`, `estacao_monta_fatos`, `reproducao_concepcao_por`.

### 1.2 Protocolos IATF
`ProtocolManagement` (lista + resumo `protocolos_resumo` + cancelar), `ProtocolForm` (inicia via `iniciar_protocolo_reprodutivo`, `ProtocolForm.tsx:426`), `ProtocolDetail`, `ProtocolStepExecutor` (`executar_etapa_protocolo`, `:362`), `TemplateForm` (`salvar_protocolo_template`). Etapas tipadas (`ia`, `diagnostico`, `farmaco`, observação), público TODAS/VAZIAS/PRENHAS, `encerra_prenhas` (ressincronização), reagendar etapas seguintes (padrão ligado, `ProtocolStepExecutor.tsx:81`), pular com motivo (obrigatória ⇒ matriz sai do protocolo).

### 1.3 Sanidade (`src/pages/Bovinocultura/HealthManagement.tsx`)
Abas MANEJOS / PROTOCOLOS; botões para Central de Protocolos (`HealthProtocolsModal`, templates sanitários), Calendário Sanitário, Sessão de Curral (`CurralSessaoModal`: leitura de brinco + pesagem + manejo), Casos Clínicos, Reservas e Receitas, Quarentena, Castração/Descarte, Estornar. Painel (`SanidadePainelResumo`): atrasados, próximos 7 d, custo por cabeça, cobertura por item.
- `HealthForm`: tipo (vacina, vermífugo, medicamento, cirurgia), alvo animal/lote/seleção, carrinho multiproduto, dose, via, local, lote/validade do frasco, veterinário, receituário, custo de serviço, caso clínico, agendado (PENDENTE) x realizado, reforço.
- Servidor: `register_health_event` (idempotência por `client_uuid`, dose obrigatória, validade do frasco/lote do estoque, depósito, custo médio NA DATA, fase do custo, receituário/veterinário se o produto exige, reserva de estoque, rateio de custo de serviço), `rpc_confirm_health_event`, `rpc_delete_health_event`, trigger de carência única (`trg_sanidade_carencia_unica`: reduzir carência de manejo realizado exige aprovação + motivo), `fn_animais_em_carencia_abate` (alimenta romaneio, venda viva, confinamento, dashboards), `sanidade_calendario_pendencias` (v2: por `calendario_item_id`/produto/texto, campanha por mês, `bloqueia_embarque`).

### 1.4 Nutrição (`src/pages/Bovinocultura/NutritionManagement.tsx`)
Abas DIETAS / INSUMOS / TRATOS / COCHO. `DietForm` (ingredientes em % da matéria natural; MS, PB, NDT calculados dos insumos; consumo esperado em % PV-MS, g/cab/dia ou g/kg PV; vigência bloqueante; versionamento da fórmula ao editar dieta com trato), `BatchFeedForm` (planilha de trato em lote/animal; nº do trato 1-6, horário, previsto pelo cocho ou pela dieta, "ficha do dia", saldo por insumo antes de salvar), `LeituraCochoModal/Panel` (nota -1..4 ajusta o próximo trato), `SobraTratoModal`, `EstornoTratoModal`, `DataTratoModal`, `NutritionSimulatorModal` (margem/@, CA, custo por @), indicadores CA/consumo MS/suplemento.
- Servidor: `apply_nutrition_feed` (idempotente; baixa estoque por insumo a custo médio da data; grava `tratos`, `custos_animal`, `nutricao_animais` com rateio por animal; permissão `bovinocultura_nutricao`), estorno com permissão, `get_cocho_dia`, `get_nutricao_indicadores`.

---------------------------------------------------------------------------------------------------

## 2. Achados

Severidade: P0 = perda/corrupção de dado ou risco legal/segurança alimentar já ativo; P1 = regra de negócio quebrada ou lacuna que gera prejuízo no dia a dia; P2 = correção importante, com contorno; P3 = refinamento. Não encontrei P0 neste escopo: as travas críticas (carência, prenhez x IA, estoque, permissão no servidor, idempotência) estão no servidor.

### BOV-B-01 — P1 — IA dentro do protocolo IATF não baixa sêmen, não vincula touro cadastrado e não reaplica as regras de aptidão
- Evidência: `executar_etapa_protocolo` (`20270306260000_pct32_modelos_e_etapa_sem_evento.sql`): o evento IATF recebe só `touro`/`partida_semen` em texto (`:286`, e o INSERT logo abaixo); nenhuma baixa de `produtos` de sêmen, nenhum `touro_animal_id`/`semen_produto_id`/`metodo_cobertura`. Um único touro/partida para TODAS as matrizes da etapa (`ProtocolStepExecutor.tsx:401-402`, campos livres `:534-543`). A checagem na etapa é só `ARRAY['PRENHA']` (`:212`); idade/peso/pós-parto só são conferidos ao INICIAR o protocolo.
- Impacto: o fluxo mais comum da pecuária de corte (IATF em lote) deixa o estoque de sêmen furado (a lógica de sêmen como insumo existe no lançamento manual), a concepção por touro/partida (`ConcepcaoPorPainel`) fica sem chave estável (texto digitado), e uma novilha/recém-parida que atingiu o D10 do protocolo sem aptidão passa. Na prática a IATF usa partidas diferentes por técnico/dia/lote de matrizes.
- Correção: (1) `p_ia` passa a ser lista `[{animal_id|grupo, touro_animal_id, semen_produto_id, partida, tecnico, metodo_cobertura}]` (padrão único para todas + exceção por matriz); (2) no servidor, para `tipo_acao='ia'`, repetir a baixa de sêmen de `register_reproduction_event` (depósito obrigatório se `is_storable`, custo médio na data, 1 dose por matriz), gravar `touro_animal_id`, `semen_produto_id`, `metodo_cobertura='IATF'`; (3) trocar `ARRAY['PRENHA']` por `ARRAY['PRENHA','POS_PARTO','IDADE','PESO']` na etapa `ia` com a data realizada.
- Aceite: executar etapa de IA com 20 matrizes e 2 partidas baixa 20 doses do estoque nas 2 partidas, cria 20 eventos IATF com `touro_animal_id` preenchido e aparecem em "Concepção por touro"; matriz com parto há <`diasMinimosPosParto` é recusada com mensagem (ou marcada como "pular").

### BOV-B-02 — P1 — Lançamento em lote da Reprodução descarta campos e não tem estoque, "forçar" nem fila offline
- Evidência: o payload do lote (`ReproductionManagement.tsx:403-425`) envia só animal, tipo, data, resultado, status, técnico, touro (texto), dias, método de diagnóstico, ECC, crias, secagem. Faltam `partida_semen`, `metodo_cobertura`, `touro_animal_id`, `data_parto_previsto`, `forcar`, `produtos`. A RPC de lote repassa `'[]'` para produtos (`20270404130000_pct32_rep13_demais_caminhos_lote_5000.sql:~217-224`). `onError` mostra `err.message` cru (`:442`), sem tradução nem o caminho "Lançar mesmo assim" que o evento individual tem (`:307-326`). Sem chave de idempotência/fila offline (o evento individual novo tem, `:234-277`).
- Impacto: IATF/monta em lote (caso real: 150-300 vacas no brete) perde partida do sêmen e método; um parto "fora da regra" ou toque antes do prazo derruba o lote INTEIRO (transação única) sem que o gerente com permissão de aprovação possa forçar; sem sinal no curral o lote falha; duplo clique reenvia.
- Correção: enviar `partida_semen`, `metodo_cobertura`, `touro_animal_id`; aceitar `forcar` por item (só com `approve`); mensagem com brinco da matriz que barrou e opção "retirar esta matriz e salvar as demais"; `p_chave` de idempotência + `guardarEventoReprodutivo` em fila (como no individual); campo de fármaco/sêmen do lote (uma dose por matriz) chamando a mesma baixa de BOV-B-01.
- Aceite: lote de 100 matrizes com 1 inapta salva 99 e lista a 1; reenvio da mesma tentativa não duplica; offline guarda e sincroniza.

### BOV-B-03 — P2 — `semen_produto_id` nunca é enviado pela tela e a edição do evento o zera
- Evidência: nenhuma ocorrência de `semen_produto_id` em `src/` (fora de tipos/teste); o payload de `handleSubmit` (`ReproductionManagement.tsx:348-387`) não o inclui; no UPDATE da edição `semen_produto_id = NULLIF(p_repro_payload->>'semen_produto_id','')::UUID` (`20270306320000_pct32_parametro_por_fazenda.sql:266`) grava NULL se o campo não vier. Idem `doadora_brinco`/`embriao_identificacao` só são preservados quando `metodo_cobertura` vem no payload (`:262-264`).
- Impacto: a coluna que ligaria o evento ao produto de sêmen fica sempre vazia (o relatório "por sêmen" depende de texto livre) e qualquer integração futura que preencha o campo será apagada em uma edição simples de observação.
- Correção: UI envia `semen_produto_id` quando a dose sai do estoque; no UPDATE usar `CASE WHEN p_repro_payload ? 'semen_produto_id' THEN ... ELSE semen_produto_id END` (mesmo padrão já usado para doadora/embrião).
- Aceite: editar só a observação de uma IATF com sêmen vinculado mantém `semen_produto_id`.

### BOV-B-04 — P2 — Editar um evento contorna as regras do servidor (parto, toque, cobertura)
- Evidência: todas as travas (`inaptas`, intervalo mínimo de parto, parto < 240 d da cobertura, toque antes do mínimo por método) têm `p_event_id IS NULL` na condição (`20270306320000...sql:125,142,167`). Editar não exige `approve`.
- Impacto: quem tem só `write` lança um parto correto e depois edita a data para 100 dias após o parto anterior, ou troca "Vazia" por "Prenha" com 10 dias de gestação, sem passar por validação nem por aprovação; o ciclo (`analisarCiclo`) e o intervalo entre partos ficam contaminados.
- Correção: na edição, reaplicar as mesmas regras quando mudarem `data_evento`, `resultado`, `tipo_evento` ou `dias_gestacao` (comparar com a linha atual); `forcar` continua exigindo `approve`. Registrar o antes/depois na auditoria.
- Aceite: editar a data de um Parto para <270 d do anterior é recusado sem `forcar`; com `forcar` e perfil sem `approve` é recusado.

### BOV-B-05 — P2 — Alertas de diagnóstico/retoque "somem" depois de 120 dias
- Evidência: `utils/reproducao.ts:264` (`diffDias(dDuvidosa,hoje) <= 120`) e `:281` (`desde >= lim.diagnosticoPendente && desde <= 120`).
- Impacto: a matriz coberta há 121+ dias sem toque (a que o rebanho "perdeu de vista", exatamente a mais cara) deixa de aparecer em qualquer alerta; só a lista de "falhadas" da estação a reencontra, e apenas dentro de uma estação cadastrada.
- Correção: manter o alerta até haver desfecho, subindo a severidade (`>120 d: CRÍTICO – sem diagnóstico`), e limitar a lista por fazenda/lote para não poluir. Teto de 120 vira parâmetro opcional.
- Aceite: matriz com IATF há 150 dias sem toque aparece como "diagnóstico atrasado 150 d".

### BOV-B-06 — P2 — Aborto não dispara nenhum fluxo sanitário (brucelose é doença de notificação)
- Evidência: o "próximo passo" de aborto é só "Investigar a causa do aborto e recobrir" (`ReproductionManagement.tsx:639-641`); `register_reproduction_event` não cria manejo/exame nem alerta para `resultado='Aborto'`; `QuarentenaModal` só tem texto livre.
- Impacto: aborto em matriz é suspeita sanitária (brucelose, leptospirose, BVD, neosporose); a fazenda perde o gancho de coleta/exame, isolamento da placenta e da matriz, e o histórico para o veterinário/defesa.
- Correção: ao registrar Aborto (e retenção de placenta/natimorto), oferecer um clique "Abrir caso clínico + agendar exame (brucelose/leptospirose) + sugerir quarentena da matriz" usando `sanidade_casos`, manejo `tipo='exame'` PENDENTE e `rpc_definir_quarentena`. Alerta no painel: "≥ 2 abortos no lote em 30 dias" (surto).
- Aceite: ao salvar um Aborto aparece o atalho; aceitar cria o caso e o exame pendente na Sanidade.

### BOV-B-07 — P2 — Busca de matriz limita a 50 registros ANTES de filtrar sexo
- Evidência: `ReproductionForm.tsx:84-118`: query sem filtro de sexo, `.limit(50)`, e só depois `data.filter(...)` por sexo/categoria no cliente.
- Impacto: ao abrir o seletor sem digitar, em fazenda com muitos machos/bois a lista vem com poucas ou nenhuma fêmea; o usuário acha que a matriz "não existe". Com texto o problema diminui.
- Correção: filtrar no servidor (`sexo.ilike.F%,sexo.ilike.fem%` + categoria Vaca/Novilha), ordenar por brinco, `limit(50)` depois; excluir fêmeas fora da fazenda ativa.
- Aceite: com 2.000 bois e 300 vacas, a lista inicial só mostra fêmeas.

### BOV-B-08 — P2 — Duas "taxas de prenhez" e duas implementações do ciclo
- Evidência: KPI do cabeçalho usa janela móvel de 365 d e mínimo 30 d (`utils/reproducao.ts:355-412`, chamado em `hooks/report-handlers/bovinocultura.ts:2955`); o painel da Estação usa matrizes expostas por estação (`utils/estacaoMonta.ts`). O ciclo é calculado no cliente (fallback `bovinocultura.ts:2781-2850`, `analisarCiclo`) e no servidor (`reproducao_painel`, `20270306320000...sql:470`).
- Impacto: o produtor vê "Prenhez 78%" no card e "64%" na estação para o mesmo rebanho; qualquer ajuste de regra precisa ser feito em dois lugares e diverge.
- Correção: rotular o card ("últimos 12 m, expostas ≥30 d") ou trocar o card pela taxa da estação em andamento; manter UMA fonte (servidor) e deixar o cliente só como fallback marcado como "aproximado" (ou remover).
- Aceite: teste que compara a saída do SQL com `analisarCiclo` em dataset fixo.

### BOV-B-09 — P2 — Diagnóstico dentro do protocolo aceita 25 dias; o lançamento manual exige o mínimo do método
- Evidência: `executar_etapa_protocolo`: `v_dias NOT BETWEEN 25 AND 300` (`20270306260000...sql:178`) e nenhuma leitura de `diasMinDiagnosticoUltrassom` (28) / `Palpacao` (45), que o lançamento manual aplica (`20270306320000...sql:165-193`).
- Impacto: o diagnóstico precoce falso-positivo entra como "Prenha" via protocolo e encerra a ressincronização (`encerra_prenhas`), cancelando a agenda de ressincronia da vaca que ainda podia ser vazia.
- Correção: mesma checagem por método/dias desde a IA (lida da etapa `ia` do protocolo ou da última cobertura), com `forcar` só para `approve`.
- Aceite: etapa de diagnóstico a 22 dias da IA com ultrassom é recusada; com 30 dias passa.

### BOV-B-10 — P2 — Cancelar protocolo não trata implante/dispositivo já inserido nem exige motivo
- Evidência: `cancelar_protocolo_reprodutivo` (`20270408300000_pct40_linha_de_base_funcoes_p1.sql`, ~:1195-1245 na seção): cancela etapas pendentes, `protocolo_animais` ativos, agenda e manejos PENDENTES; `p_motivo` é opcional.
- Impacto: após D0 (implante de progesterona), cancelar apaga a etapa "retirada do implante" sem alerta: a matriz fica com dispositivo no corpo (bem-estar, infecção) e com resíduo hormonal que o sistema não mostra.
- Correção: no cancelamento, listar matrizes com etapa `farmaco` já realizada e etapa de retirada pendente; exigir confirmar "retirar dispositivo" (criar manejo realizado/pendente de retirada) e motivo obrigatório.
- Aceite: cancelar protocolo com D0 realizada mostra "N matrizes com implante" e só conclui após confirmação.

### BOV-B-11 — P1 — Sanidade: lista de animais do formulário sem paginação (corte de 1.000)
- Evidência: `HealthForm.tsx:184-195` carrega `animais` com `applyFarmFilter` sem `.range()`/`fetchAllRows`; no mesmo arquivo a contagem do lote já pagina de 1.000 em 1.000 (`:380-393`), mostrando que o autor conhecia o limite. `supabase/config.toml` não define `max_rows` (padrão PostgREST 1.000; confirmar no projeto hospedado).
- Impacto: fazenda com >1.000 cabeças não consegue escolher individualmente animais além do milésimo (manejo individual, caso clínico, cirurgia). Em lote/seleção funciona. Silencioso.
- Correção: busca remota por brinco (`ilike`, `limit(50)`) como já faz a Reprodução, ou `fetchAllRows`.
- Aceite: tenant de teste com 1.500 animais acha o brinco do 1.400º.

### BOV-B-12 — P2 — Carência: "libera hoje" no painel enquanto o servidor ainda bloqueia
- Evidência: `fn_animais_em_carencia_abate` considera em carência até `data_manejo + dias` INCLUSIVE (`20261208150000_carencia_unica...sql`, filtro `>= p_ref`); `get_animais_em_carencia` devolve `liberacao = data+dias` e `dias_restantes = liberacao - hoje`. A tela de manejo já trata o 1º dia livre como `+1` (`utils/zootecnia.ts:176-190`). O dashboard mostra "hoje" quando `dias_restantes === 0` (`LivestockDashboard.tsx:428`).
- Impacto: o gerente lê "libera hoje", programa o caminhão e o romaneio recusa o animal (bloqueado até o fim do dia). Risco de multa/rejeição no frigorífico por resíduo.
- Correção: devolver `primeiro_dia_livre = liberacao + 1` e `dias_restantes = primeiro_dia_livre - hoje` no servidor; rotular "livre a partir de dd/mm". Revisar `LotManagement.tsx:1565`.
- Aceite: manejo com carência 28 d dado em 01/03: dia 29/03 mostra "bloqueado, livre em 30/03"; dia 30/03 livre.

### BOV-B-13 — P2 — Vacina não é validada contra sexo/idade/categoria do alvo
- Evidência: `register_health_event` (`20270402210000_pct40_linha_de_base_funcoes_p2.sql:697-1196`) valida alvo, estoque, dose, validade, receituário, mas não cruza `tipo='vacina'` com categoria; só o Calendário (`sanidade_calendario_pendencias`) conhece faixa/sexo, e apenas informa.
- Impacto: vacina de brucelose B19 em fêmea fora de 3-8 meses ou em macho (o modelo sugerido já define "bezerras 3-8 m", `utils/sanidadeProtocolo.ts:100-109`) é aceita sem aviso. B19 em adulto é erro regulatório; RB51 é outro produto/protocolo. O mesmo vale para vacinar prenha com vacina vivo-atenuada.
- Correção: se o produto tiver `faixa_aplicacao` (sexo, idade mín/máx, "não aplicar em prenhes"), o servidor devolve aviso por animal e exige confirmação com motivo; registrar no manejo quem confirmou.
- Aceite: aplicar B19 em lote com 3 machos e 2 vacas adultas lista as 5 exceções e só grava com confirmação.

### BOV-B-14 — P2 — Dose por kg usa `peso_atual` sem checar defasagem da pesagem
- Evidência: `register_health_event` usa `animais.peso_atual` (`...p2.sql:1074,1093,1108`) em `fn_dose_para_estoque_produto`.
- Impacto: dose "mL/50 kg" calculada com peso de 6 meses atrás (boi ganhou 120 kg) sub-dosa antimicrobiano/antiparasitário (resistência) e baixa estoque a menos; no sentido inverso, desperdiça.
- Correção: usar peso da última pesagem + alerta quando >60 d (parâmetro) ou estimar por GMD; permitir "peso médio do lote" informado no brete.
- Aceite: manejo com peso defasado exibe aviso com a idade da pesagem.

### BOV-B-15 — P2 — Carência de leite só é exibida; nada a consome
- Evidência: `carencia_leite_dias` é gravada (`...p2.sql:922-923,993`) e mostrada no dossiê (`HealthManagement.tsx:313-333`), mas `fn_animais_em_carencia_abate` só trata abate; não encontrei consumidor de leite no escopo lido.
- Impacto: em matriz leiteira/dupla aptidão, o descarte do leite (e de colostro para bezerro de venda) depende de memória.
- Correção: expor `fn_animais_em_carencia_leite` e mostrar selo "leite em descarte" em Reprodução/ordenha; entrada em alertas do dia.
- Aceite: vaca tratada com carência de leite 4 d aparece na lista de descarte por 4 d.

### BOV-B-16 — P1 — Trato sem verificação de plausibilidade no servidor nem alerta de desvio no cliente
- Evidência: `apply_nutrition_feed` (`20270408300000_pct40_linha_de_base_funcoes_p1.sql`) só valida `quantidade > 0`, estoque, vigência e se o insumo pertence à dieta; as quantidades vêm do cliente (`BatchFeedForm.tsx:960-980`) e o previsto é só informativo (`previsto_kg`). Busca por "desvio"/"acima do previsto" em `BatchFeedForm.tsx`, `utils/cocho.ts` e `NutritionManagement.tsx` retorna nada.
- Impacto: erro de digitação (1.200 em vez de 120 kg) baixa o estoque, distorce o custo/cabeça/dia, o CMS e a conversão alimentar daquele lote, e só aparece no inventário. É o erro mais frequente em planilha de trato feita no celular.
- Correção: calcular no servidor `cms_kg_cab_dia = Σ(kg MN × MS%) ÷ cabeças`; se `> 3,5 % do PV médio` (ou fora de ±30 % do previsto) exigir confirmação explícita (`confirmar_desvio=true`) e gravar o desvio; no cliente, destacar a linha em amarelo/vermelho e mostrar "x,x % PV" ao digitar.
- Aceite: trato de 10× o previsto é recusado sem confirmação; com confirmação grava e marca o desvio no histórico.

### BOV-B-17 — P2 — Dieta sem exigência nutricional, adaptação nem limites de segurança
- Evidência: `DietForm.tsx` valida custo, MS, PB 0-100, NDT ≤ 75 (`:305-321`, `:404-405`) e calcula MS/PB/NDT (`utils/dietaComposicao.ts`); não há comparação com exigência por categoria/GMD, fibra (FDN) ou relação volumoso:concentrado, limite de ureia/NNP, ionóforo (monensina/lasalocida), nem fase de adaptação. O simulador usa GMD digitado (`NutritionSimulatorModal.tsx:105,137`), sem relação com a energia da dieta.
- Impacto: a dieta é "um cadastro de ingredientes e custo", não uma ferramenta de formulação; acidose por adaptação mal feita é a principal perda de entrada de confinamento e nada no sistema avisa (nem marca os 14-21 dias de step-up).
- Correção (incremental): (1) tabela de exigências por categoria/peso/GMD alvo (NASEM/BR-Corte) para comparar PB/NDT/MS e sinalizar; (2) campos "adaptação" na dieta (passos de 3-4 dietas com dias) e criação automática do cronograma por lote; (3) travas de ureia (≤1 % MS na dieta total, parâmetro), ionóforo com letalidade para equinos (aviso) e carência cruzada com o produto.
- Aceite: dieta de terminação com NDT abaixo da exigência do GMD alvo mostra alerta; lote novo no confinamento sugere cronograma de adaptação.

### BOV-B-18 — P2 — Registro de trato aceita 1 depósito para todo o trato e permite trato duplicado só com aviso
- Evidência: `apply_nutrition_feed` exige `deposito_id` único por item (insumos podem ter o seu) e a duplicidade de nº de trato é só aviso (`v_avisos`).
- Impacto: baixo no caso comum; em rotina de fábrica de ração própria + fazenda com depósitos múltiplos, o usuário precisa escolher depósito por insumo (existe `depositoPorInsumo`, `BatchFeedForm.tsx:~960`) mas a tela não impede esquecer. O aviso de duplicidade pode ser ignorado e dobrar o consumo do dia (o estorno existe, mas é manual).
- Correção: tornar bloqueio configurável por fazenda ("trato repetido exige confirmação com motivo") e padronizar depósito do insumo pelo último usado.
- Aceite: repetir o mesmo trato exige confirmação.

### BOV-B-19 — P3 — Pequenos pontos de usabilidade/robustez
- `window.confirm` nativo para monta de matriz jovem (`ReproductionForm.tsx:589`): usar `useConfirm` (o resto do módulo usa); em PWA/mobile o diálogo nativo é bloqueante e fora do padrão visual.
- ECC só avisa (<2,5, `ReproductionForm.tsx:731-735`); nenhum parâmetro opcional de ECC mínimo para entrar em protocolo/estação.
- Calendário sanitário ainda casa por texto do título quando o item não tem produto/`calendario_item_id` (`20261231120000_pct21_calendario_sanitario_v2.sql`, bloco `ultima`): digitar "Brucelose" no título ou "B-19" muda o resultado. Preferir sempre vínculo por produto.
- Modelos de calendário (`utils/sanidadeProtocolo.ts:71-200`) vêm inativos e sem aftosa/raiva em cria; é coerente com "o sistema não traz calendário oficial" (a obrigatoriedade varia por estado), mas falta um "pacote por UF" mantido pelo produto (ver Ideias).
- `Desmama` não é editável na lista (`ReproductionManagement.tsx:1169`) e o RPC recusa evento solto (`20270306320000...sql:114-118`): correto, mas o usuário não sabe onde corrigir; botão "Corrigir desmama" apontando para o bezerro.

---------------------------------------------------------------------------------------------------

## 3. Integrações (o que está ligado e o que falta)

| De → Para | Situação observada |
|---|---|
| Reprodução (fármaco) → Estoque + Sanidade + custo do evento | Ligado: baixa por depósito, custo médio NA DATA, carência de abate/leite da matriz (`register_reproduction_event`). |
| Reprodução (sêmen) → Estoque | Ligado só no lançamento manual (`v_eh_semen`); **não** em protocolo (BOV-B-01) nem em lote (BOV-B-02). Vínculo `semen_produto_id` não é gravado pela tela (BOV-B-03). |
| Protocolo IATF → Sanidade/Estoque | Etapa `farmaco` chama `register_health_event` (baixa, custo, carência por animal); etapa `ia` não (BOV-B-01). |
| Parto → Animais (cria) | Ligado: `reproducao_registrar_crias` cadastra cria com pai/raça/peso; exclusão remove cria sem pesagem/manejo. |
| Desmama → Lote/GMD | Ligado (`DesmamaModal`, `registrar_desmama_idem`, peso ajustado 205 d). |
| Sanidade → Estoque | Ligado: lote/validade do frasco do estoque, FEFO por lote, reserva, receituário. |
| Sanidade (carência) → Romaneio, Venda viva, Confinamento, Dashboard | Ligado via `fn_animais_em_carencia_abate`; divergência de rótulo no dashboard (BOV-B-12). |
| Sanidade → Custo do animal/lote | Ligado: `sanidade_animais.valor_total_aplicado`, fase do custo pela data, custo de serviço rateado, caso clínico por lote. |
| Calendário sanitário → Embarque | `bloqueia_embarque` existe no retorno da função; confirmar consumo no romaneio (não verifiquei o consumidor). |
| Nutrição (trato) → Estoque | Ligado, idempotente, custo médio na data, estorno com permissão. |
| Nutrição → Custo do animal/lote/confinamento | Ligado (`custos_animal`, `nutricao_animais`, fase na data). |
| Nutrição ← Cocho (nota) | Ligado: nota ajusta previsto do próximo trato; sobra descontada no consumo MS (`pct12_conversao_alimentar.sql:43`). |
| Nutrição → Financeiro | Só indireto (compra do insumo → estoque → custo médio). Não há contas a pagar por trato (correto). |
| Alertas → usuário | Alertas aparecem dentro das telas e painéis; não vi push/e-mail/WhatsApp para parto próximo, vacina vencida, carência liberando (Ideias). |
| Permissões | Servidor guarda `bovinocultura_reproducao`/`sanidade`/`nutricao` (write/delete/approve) nas RPCs lidas; dietas gravam direto na tabela sob RLS por tela (`NutritionManagement.tsx:232-240,385`). |

---------------------------------------------------------------------------------------------------

## 4. Usabilidade no dia a dia

O que já ajuda: rascunho automático dos formulários, busca/filtro no servidor, exportação completa, fila offline para pesagem, manejo sanitário, trato, leitura de cocho, sobra, desmama, castração, remanejamento e evento reprodutivo individual (`lib/offlineJobHandlers.ts`), "ficha do dia" e previsto no trato, sessão de curral por leitura de brinco.

Lacunas:
1. **Modo Campo** (`pages/Bovinocultura/ModoCampo.tsx`) cobre pesagem, pasto, nascimento e baixa; não tem toque/diagnóstico, IATF, vacinação nem trato. As rotinas mais frequentes do curral ficam fora do atalho (a sessão de curral cobre manejo + pesagem, mas está dentro da Sanidade).
2. Lote reprodutivo sem offline/idempotência e tudo-ou-nada (BOV-B-02).
3. Seletor de matriz traz machos e corta em 50 (BOV-B-07); seletor de animais da Sanidade corta em 1.000 (BOV-B-11).
4. Toque em lote por brete: faltam "leitura de brinco → resultado com um toque na tela" (Prenha/Vazia/Duvidosa + dias) como na sessão de curral; hoje é planilha de lote.
5. Mensagens de erro do lote são cruas (`ReproductionManagement.tsx:442`, `HealthManagement.tsx:245`).
6. Dossiê reprodutivo mostra próximo passo por evento, mas não resume a vida da matriz (nº de partos, IEP individual, última cria, status de carência); ver Ideias.

---------------------------------------------------------------------------------------------------

## 5. Ideias de produto (SaaS)

1. **Estação de monta guiada**: assistente que cria estação, lista aptas (aptidão por idade/peso/ECC/pós-parto), gera protocolos por lote, agenda toques (D30/D60) e fecha com relatório (prenhez, concepção por touro/partida/inseminador, custo por prenhez).
2. **Custo por prenhez e por bezerro desmamado**: somar hormônios, sêmen, honorário, mão de obra e comparar IATF x repasse com touro; hoje só há custo do evento.
3. **Calendário por UF** mantido pelo produto (pacote "oficial" por estado, versionado e assinado pelo veterinário responsável; brucelose, raiva em área de foco, clostridioses, etc.), opt-in e sempre revisável, com a data de vigência.
4. **Receituário e rastreabilidade**: emitir PDF de receita/ficha de aplicação com lote, validade, carência e veterinário (CRMV); lista de antimicrobianos com receituário obrigatório por padrão no cadastro de produto.
5. **Alertas push/WhatsApp** diários por perfil: partos nos próximos 7 d, vacina vencendo, carência liberando, estoque de ração < N dias, cocho sem nota.
6. **Cartão da matriz** (ficha completa): partos, IEP, taxa de parição, última cria e peso ao desmame, sanidade ativa, carência, ECC; critério de descarte sugerido (3 vazias seguidas, IEP > 18 m, aborto recorrente).
7. **Cálculo de dieta de verdade**: formulação por custo mínimo com exigências (NASEM/BR-Corte), cronograma de adaptação e previsão de dias de estoque da ração por lote (consumo previsto x saldo).
8. **Painel de desvio de trato** (fornecido x previsto x consumido) com ranking por tratador/turno e relatório semanal.
9. **Integração de balança/ vagão misturador** (CSV/arquivo) para importar o trato pesado em vez de digitar.
10. **Checklist de GTA/embarque**: tela única juntando carência, vacinas obrigatórias em dia e exames para o trânsito.

---------------------------------------------------------------------------------------------------

## 6. Limites desta análise

- Li integralmente `ReproductionManagement.tsx`, `utils/reproducao.ts`, `constants/sanidade.ts`, `utils/sanidadeProtocolo.ts`, trechos de `ReproductionForm`, `HealthManagement`, `HealthForm`, `BatchFeedForm`, `NutritionManagement`, `NutritionSimulatorModal`, `utils/dietaComposicao.ts`, `utils/indicadoresNutricao.ts`, `utils/cocho.ts`, e as RPCs `register_reproduction_event`, `register_health_event`, `apply_nutrition_feed`, `executar_etapa_protocolo`, `cancelar_protocolo_reprodutivo`, `register_reproduction_events_batch`, `sanidade_calendario_pendencias`, `fn_animais_em_carencia_abate`.
- Não li linha a linha: `ProtocolForm.tsx`, `ProtocolDetail.tsx`, `TemplateForm.tsx`, `HealthProtocolsModal.tsx`, `DietForm.tsx` (inteiro), `EstacaoMontaPanel`/`estacao_monta_fatos`, `CasosClinicosModal`, `ReservasReceitasModal`, `fn_matrizes_inaptas_*` (regras de IDADE/PESO), `reproducao_painel`. Nada neste relatório afirma sobre o interior deles além do que as chamadas e comentários mostram.
- Não executei o app nem consultei o banco: o estado vivo das funções pode diferir do repositório (as migrations de linha de base repetem funções; confirmar a versão ativa).
- Não verifiquei onde `bloqueia_embarque` do calendário é consumido nem a configuração `max_rows` do projeto hospedado (BOV-B-11 depende dela).
