# 01 - Bovinocultura / Rebanho: auditoria de regras de negócio, integração e usabilidade

Data: 2026-12-18. Escopo: AnimalManagement, AnimalDetail, LotManagement, WeightManagement, PastureManagement,
ConfinementManagement, RomaneioManagement, PurchaseManagement, LivestockDashboard, RebanhoEvolucao, RebanhoIndicadores
e ModoCampo, mais RPCs e triggers relacionados. Somente leitura, a partir do código (sem consultar documentos de revisão
anteriores e sem acessar o banco vivo).

Limites desta auditoria (honestidade técnica):
- Li o código por amostragem dirigida (telas, handlers, RPCs e migrations centrais). Telas de 2 mil linhas não foram lidas linha a linha.
- Não consultei o banco vivo. Onde a migration do repositório pode divergir do que está em produção, o achado diz "verificar no banco".
- Migrations são cumulativas: citei a definição mais recente que encontrei. Onde há linha de base (pct40), citei o número de linha dela.

---

## 1. Visão do que existe

O módulo é maduro: validações no servidor (RPCs SECURITY DEFINER com checagem de permissão por tela, tenant e fazenda), histórico
imutável de movimentação, fila offline (IndexedDB) para pesagem, baixa, movimentação, cadastro, sanidade, nutrição e reprodução, e uma
camada de custo única (`custo_animais_resumo`) que alimenta resultado do lote, dashboard e confinamento.

| Tela | Rota / permissão | O que faz de fato |
|---|---|---|
| Animais (AnimalManagement.tsx, 2688 linhas) | /bovinocultura/animal, `bovinocultura_animais` | Cadastro/edição, brinco único por fazenda, RFID 15 dígitos com troca auditada via RPC (`trocar_brinco_eletronico`, linha 648), ID oficial (SISBOV/PNIB/OUTRO) com 15 dígitos, importação de planilha e de pesagens, baixa (morte, abate interno, extravio, doação), quarentena, exportação CSV/Excel/PDF com paginação até 100 mil. Cadastro vai para fila offline (linha ~484). |
| Ficha do animal (AnimalDetail.tsx) | /animal/:id | Linha do tempo (`get_animal_timeline`), edição com controle otimista por `updated_at` (linha 488-503), pesos, sanidade, reprodução, custo. |
| Lotes (LotManagement.tsx) | /lote | CRUD de lote, associar/remanejar animais (RPCs `assign_animals`, `relocate_animals` com histórico), arquivar, finalizar (`lote_finalizar` grava retrato do resultado), detalhes com resultado (custo da @ produzida, margem). |
| Pesagem (WeightManagement.tsx + BatchWeightModal) | /pesagem | Pesagem individual e em lote, bastão RFID, balança conectada (Web Serial/Bluetooth, BatchWeightModal ~495), importação CSV, tipo (ENTRADA/ROTINA/DESMAMA/SOBREANO/SAIDA), `em_jejum`, ECC, validação de data e variação de peso. |
| Pastos (PastureManagement.tsx) | /pasto | Cadastro de piquete (área, capacidade UA/ha), lotação em UA, capacidade reduzida na seca, manejos/adubação/reforma por etapas, mover animais e lotes de pasto. |
| Confinamento (ConfinementManagement.tsx) | /confinamento | Curral, ciclo (`iniciar_ciclo_confinamento` atômico), plano de dietas por etapa, DOF alvo, leitura de cocho, ficha do ciclo, encerramento (`encerrar_ciclo_confinamento`) com carência e GTA. |
| Romaneios (RomaneioManagement.tsx, 1425 linhas) | /romaneios | Embarque, trânsito (`transit_romaneio`), conclusão com chegada/mortes/peso (`conclude_romaneio`), acerto (`registrar_acerto_romaneio`: por carcaça, peso vivo, cabeça, valor, categoria ou animal, bonificações/descontos, Funrural), estorno, cancelamento, encerrar lote ao zerar. |
| Compras de animais (PurchaseManagement/index.tsx) | /compras | Compra por @ viva (30 kg), kg, cabeça ou total, frete CIF/FOB, comissão, Funrural, GTA, parcelas, trânsito, chegada com quebra de transporte, identificação dos animais por planilha, quarentena, exclusão/cancelamento transacional. |
| Dashboard (LivestockDashboard.tsx) | /dashboard | Carência de abate, silo (autonomia em dias), GMD semanal, custo da @ em estoque e produzida (90 dias), margem por cabeça, agenda sanitária. |
| Evolução / Indicadores | /evolucao, /indicadores | Estoque por era x sexo, mortalidade, desfrute, lotação média, @ produzidas por ha/ano (`rebanho_evolucao`, `rebanho_indicadores`). |
| Modo Campo (ModoCampo.tsx, 373 linhas) | /campo | Quatro botões grandes: Pesar, Mover de pasto, Nasceu, Morreu; status online/offline e fila pendente. |

---

## 2. Achados

Legenda: P0 = perde dinheiro/dado ou fere a lei agora; P1 = número de gestão errado ou regra que se burla; P2 = lacuna frente à prática; P3 = polimento.
Não encontrei P0 neste escopo (o servidor protege bem as operações críticas). Os P1 abaixo são os que mais afetam a confiança do pecuarista.

### BOV-A-01 (P1, verificar no banco) Dois triggers de peso atual podem coexistir em `pesagens`

- Evidência: `supabase/migrations/20260628000005_pecuaria_event_sourcing.sql:13-29` cria `trigger_update_animal_peso` (AFTER INSERT OR UPDATE) que faz `peso_atual = NEW.peso` sem olhar a data nem `deleted_at`. `20260628000015_pecuaria_realtime_aggregation.sql:63-66` e `20260628000054_pecuaria_phase5_fixes.sql:8-40` criam `trg_atualiza_peso_atual`/`trg_sincroniza_peso_animal`, que recalcula pela última pesagem não excluída. Em nenhuma migration seguinte encontrei `DROP TRIGGER trigger_update_animal_peso` (busca em todo `supabase/migrations`). Em PostgreSQL, triggers AFTER do mesmo evento disparam em ordem alfabética: `trg_atualiza_...` roda antes de `trigger_update_...`, então o cego rodaria por último e prevaleceria.
- Impacto: lançar pesagem retroativa (comum: lançar a planilha do curral dias depois, ou importar histórico) faria `peso_atual` virar o peso antigo; excluir (soft delete, UPDATE de `deleted_at`) manteria o peso da pesagem excluída. `peso_atual` alimenta custo/@, lotação em UA, dashboard e "prontos para abate".
- Correção: no banco vivo rodar `select tgname from pg_trigger where tgrelid='public.pesagens'::regclass and not tgisinternal;`. Se `trigger_update_animal_peso` existir, `DROP TRIGGER` + migration de linha de base versionando a remoção, e rodar o `UPDATE` de re-sincronização do phase5 (linhas 44-58). Regra: `peso_atual` = peso da pesagem não excluída de maior (data_pesagem, created_at); sem pesagem = `peso_inicial`.
- Aceite: inserir pesagem de 01/12 depois de uma de 10/12 mantém `peso_atual` da de 10/12; excluir a de 10/12 volta para a de 01/12.

### BOV-A-02 (P1) Rendimento de carcaça lido de fontes diferentes: tela de indicadores e resultado do lote usam a "primeira fazenda"

- Evidência: `20270323170000_pct31_indicadores_do_rebanho.sql:26,77-78` lê o rendimento da primeira fazenda do tenant (`ORDER BY f.created_at LIMIT 1`). `20261230100000_pct15_resultado_lote.sql:54` (`fn_resultado_lotes_calc`) usa `fn_pecuaria_parametro(p_tenant, ...)` de 5 argumentos, também no nível do tenant, ignorando `p_fazenda`. Já `20270403110000_pct35b_dre_rendimento_configuravel.sql:75` e `20270401130000_pct38_...:100` usam a versão por fazenda (6 argumentos, `20270306320000_pct32_parametro_por_fazenda.sql:4-27`). O dashboard ainda recebe `p_rendimento_pct` do navegador (`get_dashboard_custeio`, baseline `20270408300000_...:1767`).
- Impacto: tenant com fazenda de recria (rendimento 50%) e fazenda de confinamento (54%) vê @ produzida, custo/@ e @/ha calculados com número diferente em cada tela. O lote da segunda fazenda fecha com margem que não bate com o DRE.
- Correção: regra única `rendimento = parâmetro da fazenda do lote/animal; se vazio, o do tenant; se vazio, 52`. Trocar as chamadas de 5 argumentos nas funções de resultado do lote, indicadores, mercado (`20270129110000...:154`, `20270401100000...:947`) pela de 6 argumentos com a fazenda do lote. Para o dashboard global, agregar por fazenda e somar, não aplicar um único percentual.
- Aceite: duas fazendas com 50% e 54%, mesmo peso: @ produzida difere conforme a fazenda em todas as telas e o DRE fecha igual ao resultado do lote.

### BOV-A-03 (P1) "Custo da @ em estoque" do dashboard mistura todo o rebanho e usa a data de cadastro para o custo fixo

- Evidência: `get_dashboard_custeio`, baseline `20270408300000_pct40_linha_de_base_funcoes_p1.sql:1810,1821`: a base `base` inclui qualquer animal no rebanho com peso e custo (matrizes, bezerros, touros); só a margem filtra `engorda`. A @ é `peso * rendimento / 15` em peso vivo atual (um bezerro de 120 kg entra com 0,4 @). O custo fixo usa `fn_hoje() - a.created_at::date` (data do cadastro no sistema), não `data_entrada`.
- Impacto: o número exibido como "Custo da @ em estoque (carcaça)" (LivestockDashboard.tsx:504) não é um custo de produção de boi gordo; muda quando entra uma vaca. Animal migrado de planilha com `data_entrada` antiga recebe custo fixo de poucos dias (subestima), e o importado em lote no mesmo dia de implantação fica igual.
- Correção: (a) calcular custo/@ em estoque só sobre `engorda` (mesma definição já usada na margem) e rotular "engorda"; (b) mostrar separado "custo por cabeça de matriz/cria" para o rebanho de cria; (c) custo fixo desde `COALESCE(data_entrada, data_nascimento, created_at::date)`.
- Aceite: adicionar 50 matrizes com custo não altera o custo/@ de engorda; importar animal com `data_entrada` de 60 dias atrás gera 60 dias de custo fixo.

### BOV-A-04 (P1) Arquivar, excluir e finalizar lote são protegidos só no navegador

- Evidência: `LotManagement.tsx:221-225` (arquivar/reativar = `update lotes set status`), `:376-382` (excluir = `update status='FINALIZADO', deleted_at=now()`); as checagens de "lote com animais" estão em `:255-270`, `:386-400`, `:410-430` apenas no cliente. Não há trigger de BEFORE UPDATE em `lotes` que recuse isso (os únicos triggers em `lotes` são `trg_lotes_updated_at` e `trg_update_lot_and_animals_farm`, `20261220180000_versiona_funcoes_orfas_do_banco.sql:255-257`). A política de escrita por tela (`20261214600000_bovinocultura_permissao_por_tela.sql`) só exige `bovinocultura_lotes` write.
- Impacto: quem tem escrita em lotes, via API ou aba antiga, apaga/finaliza lote com animais vivos (animais ficam com `lote_id` de lote invisível) ou marca `FINALIZADO` sem passar por `lote_finalizar`, ficando sem o retrato de resultado (`lotes_fechamento`). O custo/@ deixa de bater.
- Correção: trigger BEFORE UPDATE em `lotes`: se `NEW.deleted_at` ou `NEW.status IN ('FINALIZADO','ARQUIVADO')` e existir animal com `fn_no_rebanho(status)` no lote, `RAISE EXCEPTION`; e só aceitar `status='FINALIZADO'` com o sinal `tauze.finalizar_lote` setado por `lote_finalizar` (mesmo padrão do sinal `tauze.mover_animal`, `20270420100000_pct20g_reb04...:1871`). Trocar a exclusão do cliente por RPC `lote_excluir`.
- Aceite: `update lotes set deleted_at=now()` em lote com 1 animal vivo falha com mensagem; finalizar só via RPC.

### BOV-A-05 (P1 de produto) Conversão alimentar, CMS e %PV não existem em lugar nenhum

- Evidência: `get_confinamento_ficha` (`20270407150000_pct33_confinamento_ficha_do_ciclo.sql:65-71`) devolve dias, DOF, GMD, custo de alimentação e kg fornecidos, mas não kg de MS, consumo de matéria seca por cabeça/dia, % do peso vivo, sobra, nem conversão alimentar (kg MS / kg ganho). `get_nutricao_indicadores_lote` (`20270328110000...`) tem diária, custo, GMD e @/dia, sem CA. `grep` por conversão alimentar/CMS em `pages/Bovinocultura`: só texto. `WeightManagement.tsx:754` promete "melhor taxa de conversão alimentar" em "Top Performance Individual", mas o ranking é por ganho (`topPerformers`, linha 233/758), não há dado de consumo individual.
- Impacto: em confinamento, conversão alimentar e CMS % PV são os dois indicadores que o nutricionista e o dono olham todos os dias para decidir dieta, ajustar trato e antecipar abate. Sem eles o módulo é um "controle de cocho", não de desempenho. O texto da tela induz a erro.
- Correção: calcular por lote/curral e por período: `CMS = kg MS fornecida - kg MS de sobra` (percMS da dieta, NutritionManagement.tsx:70) ÷ cabeças-dia; `%PV = CMS / peso médio * 100`; `CA = kg MS consumida / kg ganho de peso vivo` (e CA em carcaça); alerta quando `%PV` cai mais de 10% em 2 dias (queda de consumo = doença/mudança de clima). Corrigir o subtítulo do ranking para "melhor ganho de peso" até haver consumo individual.
- Aceite: ficha do ciclo mostra CMS, %PV e CA; teste com 100 cab, 12.000 kg MS fornecidos, 600 kg MS de sobra em 10 dias e ganho médio 15 kg/cab dá CA = 7,6.

### BOV-A-06 (P1) Encerrar ciclo de confinamento para ABATE/VENDA não baixa os animais nem liga ao romaneio

- Evidência: `encerrar_ciclo_confinamento` em `20270420100000_pct20g_reb04_trava_lote_pasto_so_por_rpc.sql:396-470`: exige GTA (linha 411-413) e verifica carência (420-430), grava o ciclo como `archived` com `peso_final` informado (um peso médio digitado, linha 405-407) e só solta animais do lote quando destino = PASTO (linhas ~460-466). Comentário do próprio código: "Abate e venda têm fluxo próprio (romaneio)". Não há vínculo `confinamento.romaneio_id` nem verificação de que exista romaneio.
- Impacto: o curral aparece encerrado (DOF, GMD e custo fechados) enquanto os animais continuam ATIVOS no lote, ainda recebendo custo fixo/nutrição, e o peso/GTA do ciclo não precisam bater com o romaneio. Dois lançamentos independentes para o mesmo evento (GTA digitada duas vezes).
- Correção: no destino ABATE/VENDA, o encerramento deve (a) exigir um romaneio em rascunho/embarque do lote ou criá-lo já com os animais do curral e a GTA; (b) calcular `peso_final` do ciclo a partir das pesagens de saída (`tipo='SAIDA'`) ou do peso de embarque do romaneio, e só aceitar peso digitado com justificativa; (c) fechar o custo do ciclo na data da saída do último animal.
- Aceite: encerrar curral para abate sem romaneio é recusado ou gera o romaneio; ao concluir o romaneio o ciclo fecha com o mesmo peso e a mesma GTA.

### BOV-A-07 (P2) GMD ignora tipo/jejum da pesagem e descarta silenciosamente pares acima de 3 kg/dia

- Evidência: `fn_gmd_animais` (`20270303140000_pct20_gmd_regra_unica.sql:29-80`) usa `pesagens.peso` sem filtrar `tipo` nem `em_jejum` (colunas criadas em `20270323100000_pct31_colunas_rebanho.sql:89-96`); janela padrão 120 dias; o par é descartado se `abs(ganho/dias) > 3` (linha 79) sem avisar. Não há GMD acumulado "desde a entrada" nem por fase.
- Impacto: a pesagem de ENTRADA no curral, depois de 6-10 horas de caminhão, vem com quebra de 3-8% (a própria tela de chegada de romaneio usa `quebraEmbarquePct`, RomaneioChegadaModal.test.tsx:8). A recuperação do peso nos primeiros 15-20 dias infla o GMD do lote recém-chegado; o oposto vale para pesagem em jejum de saída. O animal com ganho compensatório forte some do indicador sem aviso.
- Correção: (a) o GMD de desempenho usa como início a primeira pesagem `ROTINA` em jejum equivalente ou, se só houver ENTRADA, aplica a quebra configurada; (b) expor "GMD acumulado desde a entrada" e "GMD últimos 30 dias" lado a lado; (c) mostrar "N animais com GMD descartado por > 3 kg/dia" no cartão; (d) comparar pesagens com mesmo estado de jejum (aviso se misturar).
- Aceite: lote com entrada 380 kg pós-transporte e rotina 395 kg 20 dias depois não exibe GMD de 0,75 sem a nota "inclui recuperação de quebra".

### BOV-A-08 (P2) "Prontos para abate" usa faixas fixas de peso, ignora sexo e raça

- Evidência: `get_lot_weight_performance` (`20270303140000...:189-195`): `<350 leve`, `350-450 recria`, `450-520 terminação`, `>=520 pronto`; as mesmas faixas em `utils/zootecnia.ts:266`. Mas `zootecnia.ts:32-47` tem meta de abate por raça e sexo (ex.: Brangus macho 510, fêmea 450; Girolando macho 450, fêmea 380), usada só nas telas de pesagem/animal (`metaAbateKg`).
- Impacto: novilhas e machos de raças de ciclo curto nunca aparecem como "prontos", e o dashboard subestima oferta de arrobas para negociação; touro Nelore de 500 kg já pronto aparece como "terminação".
- Correção: classificar por `peso >= metaAbateKg(raça, sexo)` (com tolerância configurável) e usar a mesma função no SQL (tabela de metas por tenant em `fazendas.configuracoes.pecuaria`).
- Aceite: novilha cruzada de 450 kg é "pronta"; macho Nelore de 480 kg não.

### BOV-A-09 (P2) UA, capacidade de pasto e lotação: valores fixos e médias que misturam confinamento

- Evidência: UA = 450 fixo em SQL (`20270407110000_pct33_painel_lotacao_animal_sem_peso.sql:8,12` e `20270323170000_pct31_indicadores...:19`), embora `constants/livestock.ts:310` exporte `UA_KG`; sem peso usa 1 UA por padrão da categoria (0,3/0,6/1,25/1,0 - linhas 14-17). Capacidade em branco vira silenciosamente `CAPACIDADE_UA_HA_PADRAO = 1.0` (`constants/livestock.ts:333`, `PastureManagement.tsx:595`). `rebanho_indicadores` divide TODOS os animais (confinamento incluído) pela área de TODOS os pastos (doc do próprio SQL, linhas 24-25).
- Impacto: lotação média anual por ha fica superestimada em fazenda com confinamento; capacidade 1,0 UA/ha atribuída sem o usuário perceber (ele digita "capacidade" vazia e o sistema inventa); sem ajuste por época das águas/seca na lotação do relatório SQL (a tela usa capacidade da seca, o relatório de indicadores não).
- Correção: parametrizar UA por fazenda (padrão 450); no cadastro de pasto, capacidade obrigatória ou aviso explícito "usando 1,0 UA/ha"; no indicador de lotação, excluir animais em confinamento e usar área de pasto apenas dos pastos ocupados por rebanho de pasto; mostrar lotação nas águas e na seca separadas.
- Aceite: fazenda com 500 cab. em confinamento e 100 ha de pasto vazio não aparece com lotação de 5 UA/ha.

### BOV-A-10 (P2) Valor de compra do animal é editável na ficha, sem vínculo com a compra e o contas a pagar

- Evidência: `AnimalManagement.tsx:702` grava `valor_compra` em toda edição (e `camposEditaveis` do update, linhas 465-481, não o exclui); `custo_animais_resumo` lê `animais.valor_compra` como custo de aquisição (`20270201100000_pct15d_...:115,120`). Não encontrei trigger que recuse alteração de `valor_compra` quando `lote_compra_id` está preenchido.
- Impacto: alguém corrige o valor do animal e o custo/@, o DRE e o resultado do lote mudam sem alterar a nota de entrada nem o contas a pagar. A auditoria registra, mas o financeiro diverge da pecuária.
- Correção: se o animal tem `lote_compra_id`, bloquear edição de `valor_compra` (ou exigir RPC "reajustar compra" que ajusta parcelas/nota de entrada, como já existe em `20270325100000_pct25d_acerto_chegada_reajusta_nota_entrada.sql`). Animal sem compra (nascido, legado) pode editar com motivo.
- Aceite: editar valor de animal de compra recusa e aponta para a compra.

### BOV-A-11 (P2) Modo Campo cobre só 4 ações e a busca do "Morreu" é por brinco parcial

- Evidência: `ModoCampo.tsx:234,238,245,250` (Pesar, Mover, Nasceu, Morreu); lista limitada a 30 (linha 30) e filtro apenas por `brinco` contendo o texto (linha 151); só animais ATIVO/QUARENTENA (linha 108). "Nasceu" navega para a tela cheia de animais (`navigate('/bovinocultura/animal?novo=nascimento')`, linha 245), que só enfileira offline o cadastro, não a vinculação à mãe/lote.
- Impacto: no curral o peão precisa de: vacinar/tratar (sanidade offline existe em `JobKind` `health_event`, mas não há botão), apartar/trocar de lote (`remanejar_animais`/`associar_lote` existem na fila, sem botão), identificar o animal pelo brinco eletrônico (bastão) para dar baixa, registrar leitura de cocho (`leitura_cocho` existe na fila). Hoje ele tem de sair do Modo Campo e usar telas desktop, e a busca por "12" traz o brinco 112, 312, 1203.
- Correção: adicionar ao Modo Campo "Tratar/Vacinar", "Apartar (trocar de lote)", "Leitura de cocho" e busca por RFID (campo de bastão com foco, como `leitura-bastao` em BatchWeightModal), com preferência para correspondência exata do brinco e depois por prefixo. Mostrar a quantidade de itens da fila por tipo.
- Aceite: dar baixa por morte lendo o chip com o bastão, sem internet, em até 3 toques.

### BOV-A-12 (P2) Acerto de abate sem condenação/perdas de carcaça nem comparação rendimento esperado x real

- Evidência: `registrar_acerto_romaneio` (`20270320110000_pct18_acerto_abate_por_categoria_e_animal.sql`) guarda carcaça, rendimento, preço, bonificação/desconto e `classificacao` jsonb (`acabamento` só texto, RomaneioAcertoModal.tsx:47,451). A única menção a condenação é placeholder de justificativa de divergência de cabeças (`RomaneioAcertoModal.tsx:965`). `tipificação`, `hematoma` e `condenação parcial` não existem como campos.
- Impacto: a fazenda não consegue cobrar/contestar o frigorífico: a carcaça condenada parcial (hematoma, abscesso, cisticercose) reduz @ e valor e é rotina em lotes mal transportados; sem registro não se identifica qual fornecedor/lote/curral/caminhoneiro gera perda. A tela também não compara rendimento real x esperado (`rendimento_pct` existe por animal, mas sem alerta de desvio).
- Correção: por animal no acerto: campos `condenacao` (NENHUMA/PARCIAL/TOTAL), `kg_condenados`, `motivo`; desconto automático da @ condenada; relatório por lote e por transportador; alerta quando rendimento real difere do esperado em mais de 2 pontos percentuais.
- Aceite: acerto com condenação parcial de 18 kg reduz a carcaça paga e aparece no resultado do lote.

### BOV-A-13 (P2) GTA e identificação oficial com validação superficial

- Evidência: `utils/romaneio.ts:166-169`: GTA válida = 3 a 20 caracteres alfanuméricos; `encerrar_ciclo_confinamento` só exige "não vazio" (linha 411-413); `utils/sisbov.ts:3-7` declara que NÃO valida o número SISBOV/PNIB; não há lista de animais por GTA nem conferência de brincos entre GTA e romaneio.
- Impacto: a GTA é o documento fiscal-sanitário do trânsito; erro de digitação só aparece na fiscalização/frigorífico. Para exportação (SISBOV/rastreabilidade), o sistema não prova quais animais estão em qual GTA.
- Correção: validar GTA por UF (série+número, formato do estado do tenant), guardar data de emissão e validade (normalmente até a data de chegada prevista) e bloquear embarque depois da validade; permitir anexar o PDF/XML da e-GTA e conferir cabeças x GTA; tabela `gta_animais` para rastrear. Validar dígito do ID oficial quando o formato final do PNIB estiver estável.
- Aceite: embarque com GTA vencida é recusado; romaneio mostra "GTA 120 cab. x romaneio 118 cab.".

### BOV-A-14 (P2) Confinamento sem controle de espaço (baia/cocho) e com gravação "tolerante" a coluna ausente

- Evidência: `ConfinementManagement.tsx:118,411` só guarda `capacidade_animais` (número). Não há m²/cab nem cm de cocho/cab. `gravarCurral` (linhas 258-282) tenta de novo sem colunas opcionais quando o banco responde coluna inexistente e avisa só por toast que categoria/GMD projetado/observações "não foram salvos".
- Impacto: densidade (m²/cab, 10-15 em lote seco; 40-50 cm de cocho/cab) afeta consumo e GMD e é o primeiro item de auditoria de bem-estar. A gravação degradada mascara migration não aplicada em produção e entrega curral incompleto ao cliente.
- Correção: campos `area_baia_m2` e `cocho_linear_m`, com cálculo e alerta de densidade; remover o fallback silencioso (falhar alto e registrar erro).
- Aceite: curral 600 m² com 80 cab. mostra 7,5 m²/cab com alerta.

### BOV-A-15 (P3) Status do animal é texto livre com variantes de caixa espalhadas pelo código

- Evidência: `utils/zootecnia.ts:281-299` lista `VENDIDO`, `vendido`, `MORTO`, `morto`, etc.; `LotManagement.tsx:260,392,416` usa lista própria sem `EM_TRANSITO`/`EM_EMBARQUE`; no servidor `fn_no_rebanho` normaliza com `upper()` (`20270401100000_pct38_...:15-18`). Não encontrei `CHECK`/enum para `animais.status`.
- Impacto: cada tela decide o que é "no rebanho" por sua própria lista; uma divergência vira contagem diferente entre Lotes, Animais e Dashboard (já houve uma regra única no servidor, mas o cliente não a usa).
- Correção: enum ou CHECK em `animais.status`, e coluna gerada `no_rebanho`; o cliente só consulta essa coluna.

### BOV-A-16 (P3) Trânsito de compra por UPDATE direto

- Evidência: `PurchaseManagement/index.tsx:581-584`: `from('lotes_compra').update({status:'EM_TRANSITO'})`; conclusão/cancelamento/exclusão usam RPC transacional.
- Impacto: baixo (permissão por política RLS vale), mas o embarque não grava auditoria nem valida GTA válida/animais já cadastrados.
- Correção: RPC `rpc_embarcar_compra_animais` que valida GTA e grava a trilha.

### BOV-A-17 (P3) Estoque do painel de Pasto/Indicadores sem "dias de cocho" e previsão de saída de rebanho

- Evidência: `projectDaysToTarget` e `metaAbateKg` existem (`utils/zootecnia.ts`) e são usados em Pesagem/Animal/Lote, mas o Dashboard (`LivestockDashboard.tsx`) não mostra "animais/arrobas que ficam prontos em 30/60/90 dias". O alerta "sem pesagem há X dias" não existe no dashboard (a busca por `dias sem` só encontrou adubação de pasto, `PastureAlerts.tsx:121`).
- Impacto: o dono não vê na primeira tela o que vende no próximo mês nem quais lotes estão sem pesar.
- Correção: dois cartões: "Previsão de abate 30/60/90 dias (cab. e @)" e "Lotes sem pesagem há mais de N dias" (N configurável, padrão 35 em confinamento, 60 a pasto).

---

## 3. Integrações

Funcionam (vistas no código): compra -> lote -> animais (`rpc_concluir_compra_animais`, ajusta nota de entrada e contas a pagar, Funrural da compra); pesagem -> `peso_atual` (ver BOV-A-01); sanidade/nutrição/estoque -> custo do animal (`custo_animais_resumo`); carência sanitária bloqueia embarque (romaneio) e abate (confinamento); romaneio -> conta a receber (`registrar_acerto_romaneio`, `queryKey contas_receber`); frota -> frete rateado por animal (`vw_frota_frete_animal`); frete e maquinário entram no custo do lote.

Quebradas ou frágeis:
- Confinamento -> Romaneio: sem vínculo (BOV-A-06).
- Compra -> custo do animal: valor editável depois (BOV-A-10).
- Pecuária -> Financeiro: rendimento de carcaça por fazenda não é aplicado de forma única (BOV-A-02).
- Dashboard -> Financeiro: custo/@ de rebanho misto (BOV-A-03).
- Pesagem -> Nutrição: sem consumo individual nem por lote em kg MS, impedindo CA (BOV-A-05).
- Lote -> resultado: finalização sem RPC é possível (BOV-A-04).
- Quarentena de compra: há job diário (`20270419190000_pct33_quarentena_job_diario.sql:72`) além da chamada ao abrir tela; bom.

Segurança (o que está bem): permissões por tela no servidor (`20261214600000_bovinocultura_permissao_por_tela.sql`), leitura de `animais` restrita por módulo (`20270406110000_pct12_reb32_leitura_animais.sql`), custo/margem só com permissão de Financeiro (`get_dashboard_custeio` linhas ~33-36 da definição, `resultado_lote` linha 258), troca de lote/pasto só via RPC (trigger `a01_animal_lote_pasto_so_por_rpc`). Ponto de atenção: BOV-A-04 e BOV-A-16 (escritas diretas sem trigger de regra).

---

## 4. Usabilidade (campo, celular, lançamento)

Pontos fortes: bastão RFID com foco automático, balança conectada, pesagem em lote, rascunho de formulário (`hasDraftForKey`), fila offline com idempotência, exportação com paginação segura, mensagens de erro traduzidas (`friendlyWeightError`, `traduzirErroBanco`).

Melhorias:
1. Modo Campo completo (BOV-A-11): é a tela que vende o produto para o peão, e hoje atende só 4 tarefas.
2. Telas de gestão têm pouco CSS responsivo: `@media` ocorre 0 vezes em AnimalDetail.css, 3 em HealthManagement.css, 2 em LivestockDashboard.css e 2 em LotManagement.css (contagem por arquivo); as tabelas largas e modais de lote/confinamento exigem desktop. Prioridade: tablet no curral (pesagem e confinamento).
3. Confinamento, compras e romaneio não têm fila offline (`JobKind` em `lib/offlineJobs.ts:20-34` não inclui). Para leitura de cocho há fila, para encerramento e embarque não. Aceitável (operações de escritório), mas o embarque no curral sem sinal exige imprimir romaneio e lançar depois: oferecer "embarque offline com conferência posterior".
4. Lançamento do dia no confinamento: acessar "Trato do dia" e "Leitura de cocho" em um painel único por curral, com a nota de cocho (0 a 4) e a sobra em kg, em uma tela de 2 toques.
5. Mensagem de GMD: sempre mostrar o período e quantos animais entraram na média (a janela de 120 dias e o corte de 3 kg/dia hoje são invisíveis ao usuário).
6. Lote/pasto: "Mover de pasto" no campo deveria sugerir o pasto com melhor altura/descanso (existe `pasto_manejos`), mostrando dias de descanso e lotação resultante antes de confirmar.

---

## 5. Ideias de produto para vender o SaaS

1. Painel do pecuarista (WhatsApp/e-mail semanal): "boi pronto em 30 dias", lotes sem pesar, carência liberando, GTA vencendo, preço da @ vs custo da @ do lote (usa `get_dashboard_custeio` e CEPEA já integrado).
2. Simulador de venda antecipada/hedge: custo da @ produzida do lote + preço de mercado + dias para atingir peso alvo (já há `projectDaysToTarget`, resultado do lote e módulo de mercado). Faz a ponte com `pct26_contrato_pedido_hedge`.
3. Relatório de desempenho do fornecedor/origem: GMD, mortalidade, rendimento e condenação por fornecedor e por lote de compra (dados existem em compra, lote e romaneio; falta BOV-A-12 para condenação).
4. Benchmark entre fazendas do mesmo tenant e (opt-in anonimizado) entre clientes: GMD, CA, custo/@, mortalidade por região e sistema.
5. Selo de rastreabilidade/bem-estar para compradores e frigoríficos: dossiê do animal (linha do tempo, GTA, tratamentos, carências) em PDF/QR; apoia exportação e programas de carbono/ILPF.
6. Plano por tamanho: Campo gratuito (Modo Campo + pesagem) como porta de entrada, Gestão (lotes, custo, confinamento), Pro (indicadores, hedge, multi-fazenda). O limite de animais já existe (`limite_animais_status`).
7. Integração e-GTA/Sisbov e balança/bastão homologados (marca certificada) como diferencial comercial.
8. Importação guiada de planilhas e onboarding por template (recria, ciclo completo, confinamento) com metas pré-configuradas por raça/sexo (BOV-A-08).

---

## 6. Ordem de correção sugerida (menor esforço, maior ganho)

1. BOV-A-01 (consulta + um DROP TRIGGER) e BOV-A-04 (um trigger).
2. BOV-A-02 e BOV-A-03 (números de gestão coerentes).
3. BOV-A-06 e BOV-A-10 (integridade entre módulos).
4. BOV-A-05 e BOV-A-11 (valor percebido no confinamento e no curral).
5. BOV-A-07, 08, 09, 12, 13, 14.
6. BOV-A-15, 16, 17.
