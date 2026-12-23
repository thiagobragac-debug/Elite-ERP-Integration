# Plano de implementação para a Sonnet — Tauze ERP (base: análise de 22/12/2026)

Objetivo: transformar os achados em tarefas pequenas, autossuficientes e verificáveis, para serem executadas por um modelo de custo menor com pouco contexto. Cada tarefa diz **o que mudar, onde, como provar**. A Sonnet só precisa ler as linhas citadas dos levantamentos, nunca o relatório inteiro.

## 0. Regras de operação (ler antes de qualquer tarefa)

1. **Projeto**: `C:\Saas` (React 19 + Vite + TypeScript + Supabase; projeto `nmirpozhgcoabcjwgvqk`). Dev server: `npm run dev -- --port 3000 --strictPort` (Site URL do Supabase aponta para `localhost:3000`). Não misturar com `C:\classificado - claude` nem `C:\github\galohub`.
2. **Banco**: nunca `supabase db push`. Toda mudança de banco vira arquivo em `supabase/migrations/<timestamp>_<slug>.sql` (timestamps a partir de `20270423000000`), idempotente (`CREATE OR REPLACE`, `DROP ... IF EXISTS`, `ADD COLUMN IF NOT EXISTS`), com `-- Como aplicar: supabase db query --linked -f <arquivo>` no cabeçalho. A aplicação no banco é feita pelo dono (o classificador bloqueia). Antes de reescrever uma função, copiar a **última** definição do repo (`grep -l "FUNCTION public.<nome>" supabase/migrations | tail -1`) e alterar só o delta.
3. **Commits**: a árvore é compartilhada por várias sessões e o hook `lint-staged` já reverteu edições alheias. Commitar em worktree isolado (`git worktree add --detach C:/Saas_wt HEAD`, copiar só os arquivos da tarefa, `git add -A`, commit com hook rodando — nunca `--no-verify` —, `git update-ref refs/heads/main <novo> <pai>` se a main não andou, `git worktree remove`). Nunca usar junction de `node_modules` dentro do worktree (já apagou o `node_modules` real); rodar `npm ci` no worktree ou commitar sem rodar build. Sem push: o dono faz.
4. **Validação**: `npm run type-check` e `npx vitest run <arquivo>` nos testes tocados; para UI, subir o dev server e conferir no Browser pane com o tenant de teste **"ZZ FAZENDA REVISAO 1222"** (admin `zzrev1222@sharklasers.com`; a senha está com o dono — pedir; dados prefixados ZZ: 3 pastos, 3 lotes, 64 animais, estoque, 1 compra, 1 romaneio, 1 máquina). Nunca testar em tenant real. Cenários SQL de teste sempre dentro de `BEGIN; ... ROLLBACK;`.
5. **Mensagens ao usuário em PT-BR, sem jargão** ("Painel", "Fazenda", "Lote", "Conta a pagar"). Nada de "Intelligence Hub", "Governança", "Health Index", "Seats".
6. **Padrões obrigatórios nas correções de UI**: erro do servidor **nunca fecha o modal** (mostra a mensagem traduzida e mantém os campos); confirmação com `useConfirm` (nunca `window.confirm/prompt`); rascunho (`useFormDraft`) com chave `<tela>_<tipo>_<tenant>_<userId>` e só para campos de cabeçalho (nunca itens que geram movimento de estoque/dinheiro); seletor com uma única opção já pré-selecionado; nomes gravados como digitados (sem `toUpperCase()`).
7. **Formato de entrega por tarefa**: commit com mensagem `fix(<módulo>): <o quê> (<ID da tarefa>)`, lista de arquivos, como foi validado, e — se houver migration — o caminho dela e o SQL de verificação para o dono rodar depois de aplicar.
8. **Não fazer**: redesenhos amplos, renomear tabelas, mexer em gateway/cobrança sem o dono, criar NF-e/SEFAZ (adiado por decisão), apagar dados de tenants.

Legenda de esforço: P ≤ 2 h · M ≤ 1 dia · G > 1 dia. Referências `L##` = `levantamento/10-testes-ao-vivo.md`; `01-D-04` = relatório 01, defeito D-04, etc.

---

## Onda 0 — Bloqueios (fazer primeiro, em ordem)

### A-01 · Compra de gado com chegada futura (P0, confirmado L28) · M

- **Onde**: `src/pages/Bovinocultura/PurchaseManagement/PurchaseForm.tsx:1082`; RPC de compra em `supabase/migrations/20270320100000*.sql:272-290`; gatilho `trg_animal_data_entrada` em `20270303100000*.sql:55-83`. Ref.: 02-6.1.
- **Mudança**: a previsão de chegada deixa de ser `data_chegada`. Na RPC, inserir os animais com `data_entrada = p_data_compra` (ou `LEAST(previsão, hoje)`) e guardar a previsão em `lotes_compra.data_prevista_chegada` (criar coluna se não existir); `data_chegada` só é preenchida em `rpc_concluir_compra_animais`. O gatilho continua recusando futuro para `data_entrada` (regra correta).
- **Aceite**: registrar compra com previsão = hoje+6 → "Compra registrada", animais em QUARENTENA, título criado; concluir a chegada atualiza `data_chegada`. Registrar com previsão passada continua funcionando. Teste de regressão em `PurchaseManagement`.

### A-02 · Categoria zootécnica calculada no banco (P1, confirmado L09/L31) · G

- **Onde**: regra do cliente em `src/utils/animalUtils.ts` / `src/constants/livestock.ts` (idade × sexo × castrado × partos × finalidade); `rpc_importar_animais`; `AnimalForm.tsx:279, 687-699`; `CastracaoDescarteModal.tsx:230`; romaneio `composicao_carga`. Ref.: 01-D-04, 01-§4.1, 02-4.5.
- **Mudança**: (1) criar `fn_categoria_animal(sexo, data_nascimento, castrado, numero_partos, finalidade, peso_atual, p_em date default current_date)` em SQL **com a mesma tabela única de faixas** do cliente (decidir e documentar a tabela: Bezerro(a) 0-12 m; Garrote/Novilha 13-24 m; Novilho(a)/Boi magro 25-36 m; Boi/Vaca > 36 m; Touro = macho inteiro > 24 m com finalidade reprodução; Vaca = fêmea com ≥ 1 parto; "Boi gordo" é **estado**, não categoria); (2) coluna gerada ou view `vw_animais_categoria` com `categoria_calculada`; (3) `rpc_importar_animais`, compra e cadastro gravam `categoria` pela função; (4) job diário (`pg_cron`) ou recálculo em `UPDATE OF data_nascimento, castrado, numero_partos` mantendo `categoria` quando `categoria_manual=false`; (5) edição no cliente deriva `idade_meses` de `data_nascimento` e usa `peso_atual`; (6) romaneio/relatórios usam `categoria_calculada`; (7) exportar `fase_atual` coerente (CRIA/RECRIA/ENGORDA/MATRIZ/REPRODUTOR).
- **Aceite**: no tenant ZZ, `SELECT brinco, categoria FROM animais` sem nulos; ZZ-0003 = Vaca, ZZ-0002 = Touro, ZZ-0033 = Boi (35 m), ZZ-0023 = Garrote; a lista do romaneio e a composição da carga mostram o mesmo texto que a lista de animais; teste SQL com 10 casos de borda em `BEGIN/ROLLBACK`.

### A-03 · Escrita direta pela API nas tabelas de negócio (P0 de código) · M

- **Onde**: `animais` (01-D-02, policy `20261206250000:51-63`), `notas_entrada`/`notas_saida` (04-#1/#2, policy RLS1:72/79), `produtos`/`movimentacoes_estoque` (03-D-03), `produto_embalagens` (03-D-01, `20260614000000:17-19` compara `tenant_id = auth.uid()`).
- **Mudança**: uma migration por tabela. `animais`: gatilho BEFORE UPDATE que recusa alteração de `status, baixa_*, deleted_at, valor_venda, romaneio_id, tenant_id, peso_atual` quando `current_setting('tauze.rpc', true) IS DISTINCT FROM 'on'` (as RPCs passam a `PERFORM set_config('tauze.rpc','on',true)`); `notas_entrada`: BEFORE DELETE recusa fora da RPC e a RPC passa a marcar `status='CANCELADA'` + motivo/autor em vez de apagar; `notas_saida`: BEFORE UPDATE OF status / BEFORE DELETE idem; `produtos`/`movimentacoes_estoque`: policies de INSERT/UPDATE/DELETE exigem `fn_pode_modulo('logistica','write'|'delete')`; `produto_embalagens`: reescrever as 3 policies com `auth_helpers.get_auth_tenant()` + `fn_pode_modulo('logistica','write')`.
- **Aceite**: com a sessão do admin ZZ, `PATCH /rest/v1/animais?id=eq.<id> {"status":"MORTO"}` → 4xx; excluir nota pela UI continua funcionando e deixa linha CANCELADA; salvar item com embalagem "saco = 40 kg" grava sem erro de RLS.

### A-04 · SaaS: `billing_cycle` e status do tenant (P0, 07-B-D2/B-D3/C-D2) · P/M

- **Onde**: `src/pages/Admin/SaaSAdminPanel/**/PlanForm.tsx:423-424`, `useSaaSAdminPlans.ts:59-81`, `useSaaSAdminTenants.ts:110-144`, `TenantForm.tsx:316-321`; servidor `fn_saas_processar_evento` (`20270405100000:417-425`), `fn_saas_definir_status_tenant` (`20261222100000:284-320`), `create_initial_tenant_and_farm` (`20270402200000:678-686`).
- **Mudança**: (1) `CHECK (billing_cycle IN ('monthly','annual'))` com migração `yearly→annual`, `quarterly` removido do form; (2) tirar `status` do TenantForm e chamar `fn_saas_definir_status_tenant` (aceitando `somente_leitura` com `status_motivo='manual'`); (3) `create_initial_tenant_and_farm` grava `plano='Plano Prenhez (Trial 14 Dias)', status='ativo', email` e, melhor, reutiliza `register_new_tenant` com `user_metadata` (empresa, telefone, UF, plano) — ver A-06; (4) payload do PlanForm inclui `farms_limit, depositos_limit, produtos_limit, maquinas_limit`.
- **Aceite**: plano anual pago estende `valid_until` 12 meses (simular com `fn_saas_processar_evento` em ROLLBACK); tenant suspenso manualmente permanece suspenso após `process_billing_status()`; tenant criado pelo wizard nasce com trial de 14 dias.

### A-05 · Rascunho cruzado pagar/receber e demais rascunhos perigosos (P1, confirmado L36/L38) · P

- **Onde**: `src/components/Forms/TransactionForm.tsx:81` (`transaction_form_${tenant}`), `AccountsPayable/index.tsx:84`, `CashFlow.tsx:242`, `AccountsReceivable.tsx:126`; `src/pages/Fleet/**/FuelForm.tsx` (itens do carrinho restaurados); `Reports.tsx:59-67` (modal aberto persistido).
- **Mudança**: chave `transaction_form_${tipo}_${tenant}_${userId}`; no abastecimento e no manejo sanitário o rascunho **não** restaura o carrinho de produtos (só cabeçalho); `Reports` deixa de persistir `isPeriodModalOpen/isFilterModalOpen`.
- **Aceite**: digitar em Nova Receita, fechar, abrir Nova Conta a Pagar → vazio; abrir Novo abastecimento depois de um salvo → passo 2 vazio.

### A-06 · Cadastro/onboarding: aceite de termos, dados do cadastro e trial (P1, confirmado L01/L02; 07-C-D1/C-D3/C-D4, 08-D2) · M

- **Onde**: `src/contexts/AuthContext.tsx:237-293`, `src/pages/Auth/TenantRegistration.tsx`, `src/pages/Onboarding/OnboardingWizard.tsx:19-107`, `src/components/Lgpd/ReaceiteTermos.tsx:26-30`, RPC `register_new_tenant` (`20261222150000:138-202`).
- **Mudança**: (1) após `signUp` com sessão, chamar `registrar_aceite_termos` (grava em `termos_aceites`); (2) gravar `company_name, telefone, estado, plano_preferido` em `user_metadata` e, quando não houver sessão (confirmação de e-mail ligada), o primeiro login chama `register_new_tenant` com esses dados em vez de cair no wizard; (3) wizard pré-preenchido e CPF/CNPJ opcional (pedido no checkout); (4) `register_new_tenant` cria a fazenda com o **nome digitado**, `uf` da UF informada, `peso_meta_abate` 540 e `peso_abate_kg` 480 (ou pergunta "sistema de produção" — ver E-02); (5) `register_new_tenant` revogado de `anon` e exigindo `auth.uid() = p_user_id`.
- **Aceite**: criar conta nova → painel sem modal de termos; `fazendas.nome` = digitado, `uf` preenchida; `termos_aceites` com 1 linha.

### A-07 · Frota: medidor recalculado e aviso que bloqueia (P1, confirmado L38/L39; 06-D-F01/F09/F16) · M

- **Onde**: `update_machine_meter_on_fueling` (`20261211120000:44-64`), `excluir_abastecimento`, edição em `FuelManagement.tsx:491-501`, `FuelForm.tsx` (validação do medidor), `fn_abastecimento_valida` (`20270310100000:168-192`).
- **Mudança**: função `fn_maquina_recalcular_medidor(maquina_id)` = máximo das leituras válidas de abastecimentos (não excluídos), OS, checklists e apontamentos; chamada em AFTER UPDATE/DELETE de cada fonte; o aviso "leitura menor que a última" vira erro do servidor (ou confirmação explícita com motivo "troca de medidor" já existente); data máxima = hoje.
- **Aceite**: lançar leitura 1.500 e excluir → `horimetro_atual` volta a 1.050; lançar 1.020 com última 1.050 → recusa com mensagem clara; notificação "preventiva vencida" some.

### A-08 · E-mails transacionais e páginas legais (P0 comercial; 08-D3/D5) · P

- **Onde**: `supabase/functions/notify/index.ts`; `src/pages/Legal/*.tsx`, `src/lib/legal.ts`, `scripts/prerender-landing.mjs` / `validateEnv`.
- **Mudança**: migration com `cron.schedule('notify-horario', '0 * * * *', net.http_post(... /functions/v1/notify, header x-cron-secret do cofre))` nos moldes de `aprovacao-push-aviso`; incluir tipo `lead_novo`; build de produção falha sem `VITE_PRIVACY_EMAIL`, razão social, CNPJ e foro (variáveis novas); remover a faixa "minuta" quando as variáveis existirem.
- **Aceite**: `select * from cron.job where jobname='notify-horario'`; `notificacoes_enviadas` recebe boas-vindas do tenant ZZ; `/termos` sem faixa de minuta no build de produção.

### A-09 · Segurança multi-tenant pendente (P0/P1 de código; 09-R2/R3/R4, 06-D-F03, 07-B-D8) · M

- **Onde**: `estacao_monta_*` (`20270105100000:257/356/398/467`), `saas_estado_plataforma`/`saas_indicadores_receita` (`20270324140000:46/73`), tabelas sem RLS localizada (`estacao_monta_matrizes/touros, exames_andrologicos, responsaveis_tecnicos, protocolo_template_revisoes`), tabelas-mãe da Frota sem `restricao_fazenda` (`maquinas, abastecimentos, manutencao_frota, frota_apontamentos`), `is_saas_admin()`/`saas_exige_admin()` sem `is_aal2()`, `fn_pode_modulo` (`20270421200000:35-42`).
- **Mudança**: uma migration "hardening 2026-12" com: guardas `fn_pode_modulo('bovinocultura','write')` + `pode_acessar_tenant` nas RPCs de estação; `is_saas_admin()` exigindo aal2 e passe livre do SAAS_ADMIN só depois da checagem de MFA; `ENABLE RLS` + policies por tenant nas 5 tabelas; política restritiva por fazenda nas 4 tabelas da Frota. Antes de escrever, rodar (ROLLBACK) `SELECT relname, relrowsecurity FROM pg_class WHERE relname IN (...)` e `SELECT tgname FROM pg_trigger WHERE tgrelid='public.pesagens'::regclass` e registrar no commit o que já estava aplicado no vivo.
- **Aceite**: usuário restrito à fazenda A não lista máquinas da B; `rpc estacao_monta_excluir_touro` com id de outro tenant → erro; `select saas_estado_plataforma()` como usuário comum → erro.

---

## Onda 1 — Regra de negócio zootécnica (B) e integrações (C)

### B-01 → ver A-02 (categoria).

### B-02 · Compra: castração e validações de GTA no servidor (02-4.5/6.18, L29) · P

- Campo "castrados?" (ou nº de inteiros/castrados) na compra; `rpc_registrar_compra` e `rpc_embarcar`/`rpc_concluir_romaneio` validam GTA (número, validade ≥ data do movimento). Aceite: compra sem GTA válida recusada pelo servidor; animais machos castrados gravam `castrado=true`.

### B-03 · Pesagem de cadastro com data certa (P1, L07) · P

- `src/pages/Bovinocultura/AnimalManagement.tsx:520-575` e `src/components/Forms/AnimalForm.tsx`: a pesagem de entrada recebe **data da pesagem** (padrão hoje, mínimo `data_entrada`), não a data de nascimento; `data_entrada` continua = nascimento para nascidos na fazenda. Mover a dupla escrita animal+pesagem para a RPC existente (09-§3.1 item 10). Aceite: cadastrar fêmea de 30 meses, 420 kg → `pesagens.data_pesagem = hoje`.

### B-04 · Pesagem retroativa pela UI (P1, L12; 01-§5) · P

- `src/components/Modals/BatchWeightModal.tsx:24-29` e `WeightForm.tsx`: `row.entrada` deve ser `animais.data_entrada`, não a última pesagem; permitir data anterior à última pesagem com aviso "não altera o peso atual". Aceite: lançar 15/09 para os bois comprados em 15/09 → grava; GMD recalculado.

### B-05 · Prontidão de abate por finalidade (P2, L11/L13; 01-D-12) · M

- Uma única função `fn_pronto_para_abate(animal)` (servidor) e `prontoParaAbate()` (cliente, `src/utils/zootecnia.ts`): só machos de engorda/boi magro e fêmeas com finalidade descarte/engorda; nunca matriz prenha, touro ou lote de cria; meta de abate única por fazenda (`fazendas.peso_meta_abate`), aposentando `metaAbateKg` 500/520 e `getSlaughterTarget` por raça (ou tornando raça um ajuste da mesma meta). Aceite: vacas do LOTE MATRIZES não mostram "Abate: Pronto"; ZZ-0044 (518 kg, engorda) mostra.

### B-06 · IATF em lote: filtro de aptas e data do evento (P1/P2, L21-L23; 02-6.10) · M

- `BatchReproModal.tsx`: excluir da lista fêmeas abaixo da idade mínima (parâmetro por fazenda, padrão 14 m) e lactentes, listando-as num aviso único em vez de 4 diálogos; confirmar com digitação real se a data escolhida chega à RPC (L23) e corrigir se necessário (`eventDate` × máscara); parto só com ≥ 240 d desde a última cobertura também no lote e no servidor. Aceite: lote MATRIZES mostra 13 aptas e aviso "4 bezerras fora da idade"; evento gravado com a data digitada.

### B-07 · Cadastros reprodutivos (P2; 02-4.1) · M

- Touro/sêmen (central, partida, raça) e técnico/inseminador/veterinário com CRMV como cadastros (`responsaveis_tecnicos` já existe) usados em reprodução e sanidade; "Técnico" deixa de ser texto livre. Aceite: concepção por touro agrupa pelo cadastro.

### B-08 · Indicadores reprodutivos (P2; 02-4.1) · M

- Prenhez por ciclo de 21 d da estação e curva de parição na aba Estação de Monta (RPC + gráfico). Aceite: estação com 13 IATF mostra 1º ciclo = 13 expostas.

### B-09 · Sanidade: receita e `exige_receita` (P1, L15/L18/L19) · P

- `ProductForm.tsx:101-115` (unificar `exige_receita`/`exige_receituario`, padrão **falso**, marcado só para antimicrobianos/controlados); no manejo, "Nº receituário" com botão "cadastrar receita agora" inline; erro do servidor mantém o modal aberto (regra 0.6). Aceite: ivermectina nova não exige receita; erro de receita não fecha o modal.

### B-10 · Carência por via e "não usar em lactação" (P1; 03-§4.1, 02-4.2) · M

- `produtos`: tabela filha `produto_carencias(produto_id, via, especie, carencia_abate_dias, carencia_leite_dias, proibido_lactacao)`; manejo usa a via escolhida; servidor usa o **maior** entre informado e cadastrado (já faz) e avisa quando o informado é menor. Aceite: oxitetraciclina IM 28 d × SC 35 d refletem no bloqueio.

### B-11 · Sessão de curral sem produto grava carência zero (P1; 02-6.9) · P

- `src/lib/curralSessao.ts:444-473` + `register_health_event` (`20270402210000:922`): exigir produto do estoque ou carência informada (mesma regra SAN-04). Aceite: sessão com "Ivermectina" sem produto → recusa ou pede carência.

### B-12 · Dieta incompleta e MS (P2, L25; 02-6.6) · P

- `DietForm.tsx:263-273, 345-360`: formulação < 100 % salva como **Bloqueada/rascunho** (não "Liberada") e custo/kg proporcional; trocar o tipo não sobrescreve MS calculada; confirmar por que milho (Rações, sem MS) não aparece no seletor e exibir todos os insumos de Rações/Suplementos com aviso "sem MS cadastrada". Aceite: dieta a 30 % não aparece em "Lançar trato".

### B-13 · Trato: depósito, desvios e dieta vigente (P1; 02-6.7/6.8/6.17) · P

- `BatchFeedForm.tsx:271, 1043-1048, 630-640`; `apply_nutrition_feed` (`20270421640000:371, 387-394`): depósito do cabeçalho vence; dois flags de confirmação (±30 % e MS > 3,5 % PV); sal/suplemento não troca `lotes.dieta_id`; previsto calculado ao adicionar lote. Aceite: lançar sal no LOTE ENGORDA mantém a dieta ZZ como vigente.

### B-14 · Nutrição em % MS e derivados (P2; 02-4.3) · M

- Alternar formulação % MN ↔ % MS; FDN/volumoso derivados dos insumos quando cadastrados; teto plausível de consumo (2-3 % PV) com aviso. Aceite: dieta com 70 % milho + 30 % ração mostra MS calculada e FDN derivado.

### B-15 · Romaneio: comprador como parceiro, prazo e peso de chegada (P1/P2; 04-#4/#5, L32/L33) · M

- `RomaneioEmbarqueModal.tsx`, `conclude_romaneio`, `registrar_acerto_romaneio`: comprador = `cliente_id` obrigatório (criar inline como na compra); valida bloqueio/limite de crédito; prazo/parcelas da venda (padrão do cliente); peso de chegada entra no valor quando a base é destino; `baixa_peso_kg` gravado; novo acerto recusado com nota ativa. Aceite: concluir romaneio para cliente BLOQUEADO → recusa; título com vencimento do prazo escolhido.

### B-16 · Lotação e UA (P2; 01-§4.6, 08-§4.4) · M

- Fator de UA por categoria único (cliente = servidor), lotação por estação (águas/seca) e excluir pastos em reforma/descanso do UA/ha do painel. Aceite: painel e Indicadores mostram o mesmo UA/ha.

### B-17 · Rendimento de abate por lote e acerto por animal → resultado do lote (P1; 02-6.5) · P

- `vw_rendimento_abate` com `COALESCE(a.lote_id, a.lote_saida_id)`. Aceite: romaneio concluído aparece agrupado pelo lote de origem.

### B-18 · Confinamento check-out coerente (P1; 02-6.4) · M

- `CheckOutModal.tsx:65, 650-655, 1080-1098` × RPC `20270421540002:56-65`: botão "Montar romaneio" antes de encerrar; texto e destino padrão conforme situação. Aceite: fechar lote com animais ativos leva ao romaneio em vez de erro.

### C-01 · Saídas de estoque com centro de custo/lote/máquina (P1; 03-D-05/D-10/D-11) · M

- `apply_nutrition_feed`, `register_health_event`, `registrar_abastecimento`, `fn_os_item_baixa_estoque`, `atender_requisicao_estoque`: preencher `centro_custo`, `lote_pecuario_id`, `maquina_id`, `animal_id` e `fazenda_id` do **depósito**. Aceite: relatório "Consumo por centro de custo" do tenant ZZ mostra ração em bovinocultura/LOTE ENGORDA e diesel em frota/ZZ TRATOR.

### C-02 · Morte/indenização → Financeiro (P1; 05-§4.3, 09-§3.1) · M

- `rpc_registrar_indenizacao` cria conta a receber (categoria "Indenizações e Seguros Recebidos", natureza LCDPR 05); morte gera lançamento de perda opcional no DRE por lote. Aceite: indenização de R$ 3.000 aparece em Receber e no DRE.

### C-03 · Venda de gado só por romaneio (P1; 09-§3.1 item 2) · P

- `criar_pedido_venda`/`registrar_nota_saida`: item de categoria "animal" exige `romaneio_id`. Aceite: NF de saída de "bois" sem romaneio → recusa.

### C-04 · Compras: cotação fechada gera pedido; cancelar pedido reabre solicitação; via RPC (P1; 09-§5.4) · M

- Mover `QuotationMap.tsx:317`, `PurchaseRequest.tsx:338`, `PurchaseOrder.tsx:458/583` para RPCs transacionais; status `cancelled` único (04-#10). Aceite: fechar mapa com vencedor cria pedido rascunho; cancelar pedido reabre solicitação.

### C-05 · Diesel recebido → entrada no tanque (P1; 09-§3.1 item 4) · P

- `frota_recebimentos_diesel` gera ENTRADA no depósito (ou documenta que a NF faz isso e remove a tela). Aceite: receber 1.000 L → saldo do diesel +1.000.

### C-06 · Serviço veterinário → conta a pagar automática e cancelável (P2; 09-§3.1 item 5) · P

### C-07 · Fechamento do rebanho cobre tratos e manejos de pasto (P2; 09-§3.1 item 7) · P

---

## Onda 2 — Financeiro (G), Estoque (D), Frota (F), Mercado (H)

### G-01 · Falha de carga nunca vira "lista vazia" (P1; 05-6.2) · P

- `src/hooks/report-handlers/financeiroTitulos.ts:243`, `financeiro.ts:194,335,572` (e padrão repetido em `bovinocultura.ts:692-698`, `PastureManagement.tsx:1000`): propagar erro; `EmptyState` só sem erro; estado de erro com "tentar de novo". Aceite: revogar temporariamente `financeiro_dre` em ROLLBACK não é possível — simular com rede offline no DevTools e ver faixa de erro.

### G-02 · Editar conta bancária não mexe no saldo (P1; 05-6.3) · P

- `BankAccounts.tsx:375-384`, `BankAccountForm.tsx:74`: saldo sai do form de edição; ação "Ajustar saldo" com motivo e releitura do saldo no servidor.

### G-03 · DRE por centro de custo (P1; 05-6.4) · P

- `financeiro_dre` (`20270322100000:503-571`): comparar por `centro_custo_id` ou prefixo (`split_part(centro_custo, ':', 1)`). Aceite: DRE com "Frota" mostra o abastecimento do ZZ TRATOR.

### G-04 · KPIs de caixa com uma fonte (P2; 05-6.7, 08-D6/D7) · M

- View única "títulos em atraso" e `titulos_baixas` do mês para Hub, Pagar, Receber, Fluxo, Home e sidebar. Aceite: Home e badge da sidebar mostram o mesmo número de vencidos.

### G-05 · LCDPR sem retrabalho (P1; 05-6.6/6.15) · M

- RPC transacional `lcdpr_sincronizar(ano)`; `lcdpr_cod_conta` fixo; Q200 para 12 meses (confirmar no validador RFB); tipo de documento e participante obrigatórios quando `usa_lcdpr`; TIPO_LANC 3 na compensação de adiantamento de ano anterior.

### G-06 · Variação do rebanho por categoria (P2; 05-§4.2, 06-D-M02, 08-§4.1) · M

- `financeiro_dre_economico`, `useExecutiveData.ts:570-596`, `mercado_ponto_equilibrio`: boi gordo a @ CEPEA/praça; vaca gorda com @ própria (ou −12 %); bezerro R$/cab (CEPEA/MS já existe); novilha/garrote por kg vivo; matrizes/touros como imobilizado (fora da variação). Aceite: "Valor do rebanho" do tenant ZZ separa 12 vacas + 1 touro das categorias de venda.

### G-07 · Títulos: "Cancelar" com motivo, nº do documento e fazenda na lista, prorrogação/recorrência no Receber (P1; 05-§5) · M

### G-08 · Restrição por fazenda nas RPCs de baixa/estorno/prorrogação; adiantamento com fazenda e data de compensação (P2; 05-6.9/6.10/6.13) · P

### D-01 · Saldo inicial: linha vencida como lote bloqueado, 2 lotes do mesmo item, importar substitui (P2, L16) · P

- `src/lib/saldoInicialEstoque.ts`, `SaldoInicialEstoque.tsx`: validade vencida entra como lote BLOQUEADO/descarte (ou é pulada com aviso, à escolha do usuário); chave de "repetido" = produto+depósito+**lote**; "Importar CSV" pergunta substituir/acrescentar; produto criado ali recebe categoria obrigatória (03-D-06); motivo `ESTOQUE_INICIAL` isento da trava de retroativo (03-D-13); tirar exemplos "ZZ" do modelo.

### D-02 · Dashboard de reposição e saída futura (P1; 03-D-02/D-04) · P

- `InventoryDashboard.tsx:247-250` → `listar_insumos(p_status='critico')`; gatilho recusa SAÍDA/TRANSFERÊNCIA com data futura; `max` no input.

### D-03 · Custo com IPI/ST para produtor PF; perda em trânsito como perda; inventário `completed` protegido (P1/P2; 03-D-07/D-14/D-15) · M

### D-04 · Saldo por lote materializado (P1 de escala; 03-D-08) · G — só depois de medir no vivo (tenant com > 20k movimentos).

### F-01 · Custo-hora completo (P1; 06-D-F02/F04/F13) · M

- `vw_frota_custo_maquina`, `vw_frota_rateio`, `vw_frota_conciliacao_mensal`: todas as fontes de leitura; + operador, aluguel, juros; depreciação mínima linear. Aceite: ZZ TRATOR com 2 abastecimentos mostra custo-hora.

### F-02 · Consumo L/h por intervalo sem exigir "tanque cheio" (P1; 06-A4.1) · M

### F-03 · KPIs da Frota no servidor com período; OS só conclui pelo painel; máquina baixada não recebe OS (P2; 06-D-F05/F06/F07/F14) · M

### F-04 · Form de máquina "simples × avançado" (4 campos obrigatórios) (P2; 06-A5) · P

### H-01 · Mercado: fonte das cotações e landing (P0 comercial; 06-D-M01) · M

- Decisão do dono: contratar fonte licenciada ou tornar "cotação própria/importada" o padrão; enquanto isso, **tirar o letreiro CEPEA da landing pública** e marcar a origem no app. Implementar o adaptador `LICENCIADO` previsto em `coleta.ts:252-262` quando houver contrato.

### H-02 · Preço da praça: padrão/bonificação/retenção/escala das ofertas; praça por município IBGE (P1; 06-D-M03/M07) · M

### H-03 · Um modelo de hedge (posição ↔ contrato ↔ lote) (P1; 06-D-M05, 04-§8) · G — adiar até H-01/H-02.

---

## Onda 3 — Produto, UX e SaaS (E)

### E-01 · Faxina de jargão e métricas decorativas (P1 de credibilidade; 07-B-D7/A-P1-7, 08-§5, L03/L40/L42) · M

- Lista fechada de textos a trocar: "Centro de Comando/Dashboard Executivo" → "Painel"; "Intelligence Hub" (5 módulos) → nome da tela; "Governança & Segurança de Acesso" → "Usuários e permissões"; "Empresas & Fazendas: Governança organizacional de instâncias produtivas…" → "Cadastro da empresa e das fazendas"; remover cartões "Health Index", "Score operacional", "Fidelity Score", "Integridade Audit", "Licenças x/25 Plano Enterprise", "GitHub Sincronizado", sparklines sintéticas (`CompanyManagement.tsx:201-349`, `useUserManagementState.tsx:391-534`, `BillingTab.tsx:362-425`, `AnalyticsTab.tsx`), aba "Políticas" com controles mortos (`SystemSettingsTab.tsx:851-913`), "IA Agrobovinocultura"/"RFID Integrado" da tela de cadastro, "Análise preditiva baseada em IA" do Hub financeiro, Copilot (manter oculto), "CENTRAL DE BI" (`Reports.tsx:244`). Corrigir "Contas Bancária"/"Conciliações Bancária". Aceite: grep sem os termos; captura das telas antes/depois.

### E-02 · Onboarding por sistema de produção (P2; 07-§4.2, L02-L06) · M

- Pergunta "o que você faz" (cria / recria / engorda / ciclo completo / confinamento) no cadastro ou no 1º acesso, pré-configurando: categorias e lotes padrão, peso de abate (540/480), calendário sanitário (E-05), metas de GMD e lotação; checklist "Editar fazenda" abre a aba Fazendas; fazenda única pré-selecionada em todos os formulários; trial com limites do **maior** plano (ou aviso explícito na landing).

### E-03 · Importação de rebanho: lactentes no lote de matrizes, genealogia por brinco, categoria gravada (P2, L08/L10) · P

- Regra de sexo do lote ignora animais < 8 meses com mãe no lote; `mae_brinco/pai_brinco` resolvidos para `mae_id/pai_id` quando o brinco existe no tenant (inclusive na mesma carga, em 2 passagens); depende de A-02.

### E-04 · Padrão único de modal e erro (P1; 08-D15/D16, 01-§5, L19) · M

- `ConfirmContext` com `role=alertdialog`, Esc, foco; botão destrutivo vermelho e nunca primário para "forçar"; migrar os 7 `window.confirm` e os `window.prompt` (protocolos, cancelamentos); `SidePanel` com trap de foco; erro do servidor mantém o modal.

### E-05 · Calendário sanitário por UF/categoria (P2; 02-4.2, 01-§4.8, L20) · G

- Modelos: brucelose B19/RB51 fêmeas 3-8 m (obrigatória, exige vet + lote da vacina), clostridioses 2-6 m + reforço, raiva em área de risco, vermifugação estratégica, aftosa só para UFs com vacinação; gera pendências por animal (Modo Campo) e "Cobertura sanitária" passa a ser % do calendário cumprido.

### E-06 · Notificações persistentes e sem ruído (P1; 08-D12, L43) · M

- Tabela `notificacoes_usuario` (lidas/dispensadas), agrupar "Nova pesagem" ×N em uma, push para carência/estoque mínimo/manutenção.

### E-07 · Relatórios: XLSX real, PDF oficial (razão social/CNPJ/IE, sem "Intelligence v5.0"), GMD com período, catálogo zootécnico (desfrute, natalidade/desmame, IEP, evolução por categoria, carência vigente) (P1; 08-D19/D20/§4.7) · G

### E-08 · Auditoria com autor real e filtros; System Guard do tenant (P1; 07-A-P1-4/A-P1-3) · P

- `governanca.ts:141` usa `user_email`/nome; filtros aplicados no handler; botões de bloqueio removidos ou com RPC por tenant.

### E-09 · Landing honesta (P2; 08-D17/D18/D21, 00) · P

- "Ilimitados" para 0; ciclo anual; nuance "balança Bluetooth no Android/Chrome"; "Ver módulo completo" → /cadastro; lead avisa o comercial (A-08); página 404 real; `<title>` de SEO mantido após hidratar; logo do header em 1 linha no mobile.

### E-10 · Mobile das telas de campo que faltam (P3) · G — trato, sanidade e romaneio em cards; depois do resto.

---

## Onda 4 — Validação ao vivo do que não foi coberto (executar após cada onda)

Roteiro (usar o tenant ZZ, dados prefixados ZZ, nada em tenant real):

1. Compras: solicitação → cotação (2 fornecedores) → pedido → NF de entrada (XML ou manual, com IPI) → estoque e título; cancelar pedido; devolução parcial. Conferir seções 7 de `04`.
2. Vendas: pedido de venda de produto (milho) → NF de saída → receber; tentar vender "animal" sem romaneio (C-03).
3. Financeiro: baixa parcial com juros, estorno, conciliação OFX (arquivo BB/Sicoob CP-1252), DRE por centro, LCDPR gerar e validar no validador da Receita.
4. Confinamento: check-in do LOTE ENGORDA, 3 tratos, leitura de cocho, check-out → romaneio (B-18).
5. Mercado: ofertas, ponto de equilíbrio do LOTE ENGORDA, alerta de preço.
6. Admin: convidar usuário "Capataz/Vaqueiro", entrar com ele em `127.0.0.1:3000` (sessão separada) e tentar escrever em financeiro pela API (deve falhar); perfil "só leitura" tentando lançar trato.
7. Modo Campo offline: pesagem e manejo com rede desligada e volta (01-D-06/D-09).
8. Checkout de plano em **sandbox** (confirmar com o dono antes).

Cada item gera uma linha `L##` nova em `levantamento/10-testes-ao-vivo.md` com o resultado.

---

## Ordem sugerida de execução (lotes para a Sonnet)

| Lote | Tarefas                                              | Por quê juntos                                                |
| ---- | ---------------------------------------------------- | ------------------------------------------------------------- |
| 1    | A-01, B-02, B-03, B-04                               | tudo em compra/pesagem; destrava uso diário                   |
| 2    | A-02, E-03, B-05, B-17                               | categoria é pré-requisito de prontidão, romaneio e importação |
| 3    | A-03, A-09                                           | hardening do banco numa só migration revisável pelo dono      |
| 4    | A-05, A-07, G-01, G-02, G-03                         | correções pequenas de dinheiro/dado                           |
| 5    | A-04, A-06, A-08                                     | SaaS/cadastro/e-mails                                         |
| 6    | B-09, B-10, B-11, B-12, B-13, C-01                   | sanidade/nutrição/estoque integrados                          |
| 7    | B-06, B-07, B-08, B-15, B-18, C-02, C-03, C-04, C-05 | reprodução, romaneio e integrações                            |
| 8    | E-01, E-04, E-08, E-09                               | credibilidade e padrão de UI                                  |
| 9    | G-04..G-08, D-01..D-03, F-01..F-04, H-01, H-02       | módulos de apoio                                              |
| 10   | E-02, E-05, E-06, E-07, B-14, B-16                   | produto (onboarding, calendário, relatórios)                  |
| 11   | Onda 4 completa                                      | validação                                                     |

Depois de cada lote: `npm run type-check`, testes dos arquivos tocados, captura das telas afetadas no tenant ZZ, linha nova em `10-testes-ao-vivo.md`, commit isolado, lista de migrations para o dono aplicar com `db query`.
