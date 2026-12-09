# Auditoria 02 — Bovinocultura: Sanidade, Reprodução e Protocolos (IATF)

Data: 2026-12-08. Método: leitura do código (`src/`) e das definições **vivas** do banco (somente `SELECT` em
`pg_get_functiondef`, `pg_trigger`, `pg_policies`, `information_schema.columns` do projeto ligado). Nenhum código,
dado ou migration foi alterado. Onde o texto diz "função viva", a evidência é a definição que está no banco hoje
(que pode divergir do arquivo de migration de mesmo nome).

Convenções de leitura: `arquivo:linha` é relativo a `C:\Saas`. "Confirmada no código" inclui a definição viva do banco.

---

## Resumo

1. **Nota de prontidão do bloco: 5,5 / 10** (Sanidade 6,0 · Reprodução 5,5 · Protocolos 5,5).
2. O que já está sólido: gravação transacional no servidor (RPCs), baixa de estoque com conversão ml↔L e dose por peso,
   carência por animal tratado com regra única no romaneio/abate interno, permissão conferida no servidor, exclusão com
   estorno, idempotência e fila offline em parte dos lançamentos, fechamento mensal bloqueando retroativo.
3. O que impede vender como produto sério hoje: **2 caminhos que gravam estoque/rastreio errado** (editar manejo trocando
   produto; confirmar agendado sem dose baixa 1 unidade por cabeça) e **indicadores da estação de monta errados** em
   rebanho com mais de ~1.000 eventos ou mais de uma estação registrada.
4. A estação de monta é só uma janela de datas: não tem matrizes expostas, touros nem lotes. O denominador "vaca
   exposta" é deduzido de quem tem evento de cobertura, o que exclui a monta natural a campo (o caso mais comum em corte).
5. O ciclo reprodutivo para no parto: **não existe desmama**, a matriz fica "Lactação" para sempre, novilha não vira
   vaca, e faltam natalidade, taxa de desmama, kg de bezerro desmamado por vaca exposta e idade ao primeiro parto.
6. Sanidade registra aplicação de produto, mas **não registra doença**: não há diagnóstico, caso clínico, desfecho,
   morbidade nem mortalidade por lote; não há exame (brucelose/tuberculose) como tipo de evento.
7. O calendário sanitário configurável existe, mas casa manejo pelo **texto do título**, usa o **lote atual** do animal e
   **some com a bezerra que passou da idade máxima sem vacinar** (o alerta mais importante).
8. Lote e validade do frasco são texto digitado; o estoque (que tem controle real de lote/FEFO) baixa de outro lote.
9. A permissão por tela ficou cruzada: o gatilho da tabela `sanidade` exige permissão de **Reprodução**, e a etapa de
   fármaco do protocolo exige permissão de **Sanidade**. Perfil "só sanidade" ou "só reprodução" trava.
10. Curral: há lançamento em massa por lote e fila offline no Manejo Rápido, mas não há sequência de tronco, leitura de
    bastão/brinco eletrônico, nem tela pensada para celular (o app é desktop).

Contagem: **P0 = 3 · P1 = 17 · P2 = 21 · P3 = 6** (47 achados: 25 SAN, 22 REP).

---

## Inventário de telas, modais e botões

Situação: **ok** · **com defeito** · **incompleto** · **decorativo**.

### Sanidade (`/bovinocultura/sanidade`)

| Tela | Modal / ação | O que faz | Situação | Achado |
| --- | --- | --- | --- | --- |
| HealthManagement | Cartões de KPI (4) | Cobertura, aplicações do mês, custo/UA, em carência (RPC `get_sanitary_coverage` + `get_animais_em_carencia`) | incompleto | SAN-16 |
| HealthManagement | Aba "Manejos Sanitários" | Lista paginada no servidor (`sanidade_listar_filtrado`) | ok (acabamento) | SAN-20 |
| HealthManagement | Aba "Protocolos Ativos" | Só filtra `tipo = protocolo`; não mostra protocolos ativos | decorativo | SAN-20 |
| HealthManagement | Busca | Título, produto, brinco, nome, lote (servidor) | ok | — |
| HealthManagement | Botão Filtros → HealthFilterModal | Tipo, status, bloqueados, período, carência mínima, limpar | com defeito (tipos) | SAN-11 |
| HealthManagement | Exportar CSV / XLSX / PDF | Exporta o filtro inteiro em blocos de 500 (teto 20.000) | incompleto (colunas) | SAN-20 |
| HealthManagement | CALENDÁRIO → CalendarioSanitarioModal | Itens configuráveis + pendências (RPC `sanidade_calendario_pendencias`) | com defeito | SAN-06 |
| CalendarioSanitarioModal | Adicionar item | INSERT em `calendario_sanitario` (RLS com permissão) | incompleto (sem editar, sem campanha/mês) | SAN-06 |
| CalendarioSanitarioModal | Remover item | DELETE com confirmação | ok | — |
| CalendarioSanitarioModal | Lista de pendências | Só leitura; sem agendar/lançar a partir dela | incompleto | SAN-06 |
| HealthManagement | PROTOCOLOS → HealthProtocolsModal | Biblioteca de protocolos sanitários (sistema + fazenda) | ok | — |
| HealthProtocolsModal | Novo / Editar / Copiar do sistema | RPC `salvar_protocolo_sanitario_template` (transacional) | incompleto (dose não obrigatória) | SAN-02 |
| HealthProtocolsModal | Excluir protocolo | DELETE com confirmação; sistema é protegido | ok | — |
| HealthProtocolsModal | Aplicar (animal ou lote) | `apply_health_protocol` → `register_health_event`; D0 REALIZADO, demais PENDENTE | com defeito | SAN-04, SAN-05 |
| HealthManagement | NOVO REGISTRO → HealthForm (3 etapas) | `register_health_event` (estoque, custo, carência) | incompleto | SAN-07, SAN-08, SAN-12, SAN-14 |
| HealthForm | Carrinho de fármacos (dose por animal ou por 100 kg PV, depósito, via, lote) | Monta linhas do manejo | incompleto (lote texto livre) | SAN-07, SAN-19 |
| HealthForm | Reforço agendado (dias) | Cria manejo PENDENTE em D+N | ok (sem vínculo com a 1ª dose) | SAN-18 |
| HealthManagement | Editar (lápis) | UPDATE direto em `sanidade`; PENDENTE→REALIZADO chama `rpc_confirm_health_event` | **com defeito** | SAN-01, SAN-02, SAN-10 |
| HealthManagement | Excluir (lixeira) | `rpc_delete_health_event` (estorno de estoque, idempotente) com confirmação | ok | — |
| HealthManagement | Detalhes (relógio) → HistoryModal "Dossiê Sanitário" | Mostra manejo, fármaco, carências, frasco, responsável | ok | — |
| AnimalManagement / AnimalDetail | NOVO MANEJO → QuickManejoModal (aba Sanidade) | `register_health_event` por animal, com fila offline | incompleto | SAN-11, SAN-13 |
| AnimalDetail | Selo "Em carência / Pronto p/ abate" | Calculado no navegador só com `carencia_dias` | com defeito | SAN-10 |

### Reprodução (`/bovinocultura/reproducao`)

| Tela | Modal / ação | O que faz | Situação | Achado |
| --- | --- | --- | --- | --- |
| ReproductionManagement | Cartões de KPI (4) | Taxa de prenhez, partos 30 d, prenhas, IEP (calculados no navegador sobre todo o histórico) | incompleto | REP-06, REP-19 |
| ReproductionManagement | ReproductionAlerts | Parto atrasado/próximo, diagnóstico pendente, sem recobertura (4 por tipo, sem clique) | incompleto | REP-17 |
| ReproductionManagement | Aba "Estação de Monta" + EstacaoMontaPanel | Estações (CRUD) e indicadores da estação escolhida | **com defeito** | REP-01, REP-02 |
| EstacaoMontaPanel | Nova / Editar / Excluir estação | INSERT/UPDATE/soft delete em `estacoes_monta` com validação e confirmação | ok (entidade pobre) | REP-02 |
| ReproductionManagement | Aba "Previsão de Partos" | Gestações ativas ordenadas por previsão | ok | REP-03 |
| ReproductionManagement | Aba "Protocolos" / "Templates" | ProtocolManagement embutido | ok | — |
| ReproductionManagement | Filtros → ReproductionFilterModal | Tipo, resultado, ECC, período, parto próximo | ok | — |
| ReproductionManagement | Exportar CSV / XLSX / PDF | Até 5.000 linhas do filtro | ok | — |
| ReproductionManagement | NOVO EVENTO → ReproductionForm (3 etapas) | `register_reproduction_event_idem` (idempotente, fila offline) | incompleto | REP-05, REP-07, REP-11, REP-12, REP-14 |
| ReproductionForm | Etapa Fármacos | Baixa estoque, grava sanidade com carência | ok | — |
| ReproductionManagement | Editar | `register_reproduction_event` com `substituir_produtos` (estorna e relança) | ok | — |
| ReproductionManagement | Excluir | `rpc_delete_reproduction_event` (estorno, bezerro, fase) com confirmação | ok | REP-07 |
| ReproductionManagement | Dossiê (HistoryModal) | Linha do tempo com "próximo passo" | ok (prazos cravados) | REP-13 |
| ReproductionManagement | LANÇAR EM LOTE → BatchReproModal | `register_reproduction_events_batch` (atômico, até 500) | incompleto | REP-07, REP-10, REP-22 |
| ProtocolManagement | KPIs de protocolo | Ativos, animais, etapas 7 dias, "taxa de concepção" | ok (denominador) | REP-20 |
| ProtocolManagement | NOVO PROTOCOLO → ProtocolForm (assistente) | `iniciar_protocolo_reprodutivo` | incompleto | REP-04, REP-14, SAN-19 |
| ProtocolManagement | Ver detalhes / Executar próxima etapa | Navega para ProtocolDetail | ok | — |
| ProtocolManagement | Cancelar protocolo | `cancelar_protocolo_reprodutivo` (cascata) com confirmação; não pede motivo | incompleto | REP-15 |
| ProtocolManagement | Filtros → ProtocolFilterModal | Status, tipo, período; opção "Rascunho" nunca existe | decorativo (opção) | REP-21 |
| ProtocolManagement | Templates: Novo / Editar / Duplicar / Excluir → TemplateForm | `salvar_protocolo_template`; sistema é somente leitura | ok | REP-21 |
| ProtocolDetail | Linha do tempo de etapas + lista de matrizes | Leitura | incompleto (sem editar/remover matriz, sem desfazer etapa) | REP-15 |
| ProtocolStepExecutor | Registrar etapa (fármaco / IA / diagnóstico / observação) | `executar_etapa_protocolo` | incompleto | REP-03, REP-04, REP-12, SAN-03, SAN-19 |
| AnimalDetail | Custos e linha do tempo com sanidade e reprodução | Leitura | incompleto (sem ficha reprodutiva) | REP-23 |

---

## Achados — Sanidade

### SAN-01 — Editar manejo trocando o produto grava nome de um produto e estoque/custo de outro

- **Severidade:** P0
- **Tipo:** defeito
- **Onde:** `src/pages/Bovinocultura/HealthManagement.tsx:573-578` (`delete updatePayload.produto_id`), `src/components/Forms/HealthForm.tsx:1388-1396` e `1461-1471` (campo "Fármaco / Insumo" editável na edição); função viva `trg_sanidade_protege_realizado` (compara `produto_id` e `dose`, não compara `produto`); função viva `rpc_confirm_health_event` (lê `produto_id` da linha).
- **Hoje:** na edição o usuário pode escolher outro produto. O formulário atualiza `produto` (nome) e `produto_id`, mas a tela apaga `produto_id` do UPDATE. Resultado: (a) manejo **PENDENTE**: a linha passa a mostrar o produto novo e, ao marcar "Realizado", a RPC baixa do estoque o produto **antigo** e mantém a carência do antigo; (b) manejo **REALIZADO**: o gatilho deixa passar (o `produto_id` não mudou), o nome muda, e estoque, custo e carência continuam os do produto antigo.
- **Na fazenda:** o registro sanitário é documento de rastreabilidade. Trocar "Ivermectina 3,15% (carência 122 d)" por "Vacina clostridiose" na tela e manter a baixa e a carência do outro produto gera resíduo não detectado ou bloqueio indevido, além de estoque divergente da prateleira.
- **Correção:**
  1. `HealthForm.tsx`: na edição de manejo com `initialData.status === 'REALIZADO'`, deixar **somente leitura** os campos produto, dose, animal e lote, com o texto "Para trocar produto, dose ou alvo: exclua o manejo (o estoque é estornado) e lance de novo".
  2. `HealthManagement.tsx`: para manejo PENDENTE, **não** apagar `produto_id`; enviar `produto` e `produto_id` juntos. Se `produto` foi digitado sem escolher da lista (`produto_id` vazio), recusar com "Selecione o produto na lista do estoque".
  3. Migration nova `sanidade_edicao_coerente.sql`: (a) em `trg_sanidade_protege_realizado`, incluir `btrim(coalesce(NEW.produto,'')) IS DISTINCT FROM btrim(coalesce(OLD.produto,''))` e `NEW.data_manejo IS DISTINCT FROM OLD.data_manejo` na lista de campos protegidos de manejo REALIZADO; (b) novo gatilho `BEFORE UPDATE` para linha PENDENTE: quando `NEW.produto_id IS DISTINCT FROM OLD.produto_id` e não nulo, gravar `NEW.produto := produtos.nome`, `NEW.carencia_abate_dias := GREATEST(coalesce(carencia_abate_dias,0), coalesce(carencia_dias,0))` do produto, `NEW.carencia_dias := NEW.carencia_abate_dias`, `NEW.carencia_leite_dias := coalesce(produtos.carencia_leite_dias,0)`; conferir que o produto é do mesmo tenant.
- **Critério de aceite:** (1) criar manejo PENDENTE com produto A (carência 28), editar para produto B (carência 0), marcar Realizado → movimento de SAÍDA é do produto B e a carência é 0. (2) Editar manejo REALIZADO: campos de produto/dose/alvo desabilitados; UPDATE direto de `produto` via API devolve o erro do gatilho.
- **Esforço:** M — **Confiança:** confirmada no código

### SAN-02 — Confirmar manejo agendado sem dose baixa 1 unidade de estoque por animal

- **Severidade:** P0
- **Tipo:** defeito
- **Onde:** função viva `rpc_confirm_health_event` (usa `fn_dose_para_estoque`, que devolve `1` quando a dose não tem número); a trava "Informe a dose" só existe em `register_health_event` para `status = 'REALIZADO'`. Origens de PENDENTE sem dose: `HealthProtocolsModal.tsx:286-291` (salvar protocolo só exige produto), `QuickManejoModal.tsx:279` (dose só é exigida quando não é PENDENTE), `iniciar_protocolo_reprodutivo` (fármaco planejado sem dose). Edição: `HealthForm.tsx:451-452` (na edição basta ter `produto`).
- **Hoje:** um manejo PENDENTE de lote com produto do estoque e dose vazia, ao ser marcado "Realizado", gera `quantidade_dose = 1` para cada animal e uma SAÍDA de N unidades (N = cabeças do lote), com custo N × custo médio. A confirmação também não revalida a validade do frasco, não recalcula a carência pelo cadastro atual do produto e não grava `fase` em `sanidade_animais` (o registro novo grava RECRIA/CONFINAMENTO).
- **Na fazenda:** lote de 300 cabeças com vacina estocada em frasco de 50 doses: a confirmação baixa 300 frascos e joga o custo de 300 frascos no lote. É o mesmo defeito que já foi fechado no registro novo, mas ficou aberto na confirmação.
- **Correção:** migration `sanidade_confirmar_com_as_mesmas_travas.sql` recriando `rpc_confirm_health_event` (partir da definição viva, mantendo a guarda `fn_pode_modulo('bovinocultura_sanidade','write')`):
  1. Se `v_produto_id IS NOT NULL` e `coalesce(v_dose_txt,'') !~ '[0-9]'` → `RAISE EXCEPTION 'Informe a dose do produto antes de confirmar: sem ela o sistema baixaria 1 unidade do estoque por animal.'`.
  2. Ler `validade_produto` da linha; se `< v_data_manejo` → erro "Frasco vencido".
  3. Recalcular carência: `carencia_abate_dias = GREATEST(valor da linha, carência atual do produto)`, espelhar em `carencia_dias`; idem leite.
  4. Gravar `fase` em `sanidade_animais` com a mesma regra do registro (CONFINAMENTO se o lote tem ciclo de confinamento aberto, senão RECRIA).
  5. Trocar `CURRENT_DATE` por `(now() AT TIME ZONE 'America/Sao_Paulo')::date` (ver SAN-22).
  No front: `HealthProtocolsModal.tsx` exigir dose numérica em toda etapa com produto; `QuickManejoModal.tsx` exigir dose também em PENDENTE quando há produto.
- **Critério de aceite:** agendar manejo de lote (3 animais) com produto e sem dose; editar → Realizado → erro claro, nenhum movimento de estoque, status continua PENDENTE. Preencher "2 ml" e confirmar → SAÍDA de 6 ml.
- **Esforço:** P — **Confiança:** confirmada no código (definição viva)

### SAN-03 — Permissão por tela cruzada entre Sanidade e Reprodução

- **Severidade:** P1
- **Tipo:** SaaS
- **Onde:** gatilho vivo `trg_exige_permissao` em `public.sanidade` → função `trg_reproducao_exige_permissao` (checa `fn_pode_modulo('bovinocultura_reproducao', ...)`); `supabase/migrations/20261214600000_bovinocultura_permissao_por_tela.sql:46-47` (a função do gatilho foi convertida para a chave de reprodução, mas ela também é o gatilho da tabela `sanidade`); função viva `executar_etapa_protocolo` → `register_health_event` (exige `bovinocultura_sanidade` write).
- **Hoje:** (a) perfil com `bovinocultura_sanidade: [read, write]` e `bovinocultura_reproducao: [read]` não consegue gravar nenhum manejo: a RPC passa, o INSERT em `sanidade` é barrado pelo gatilho com "Acesso Negado: ... registros de reprodução". (b) Perfil com reprodução write e sanidade read não executa a etapa de fármaco do protocolo (a RPC interna de sanidade recusa). (c) Excluir manejo sanitário exige também `delete` de reprodução.
- **Na fazenda:** o caso real é exatamente esse: o técnico de IATF terceirizado com acesso só à reprodução, e o vacinador com acesso só à sanidade. Com a permissão por tela ligada, os dois travam, com mensagem que cita o módulo errado.
- **Correção:** migration `sanidade_gatilho_de_permissao_proprio.sql`:
  1. Criar `trg_sanidade_exige_permissao()` igual à atual, trocando a chave por `bovinocultura_sanidade` e os textos por "registros de sanidade"; liberar quando `pg_trigger_depth() > 1` **ou** quando `current_setting('tauze.origem_reproducao', true) = '1'`.
  2. `DROP TRIGGER trg_exige_permissao ON public.sanidade; CREATE TRIGGER trg_exige_permissao BEFORE INSERT OR UPDATE OR DELETE ON public.sanidade FOR EACH ROW EXECUTE FUNCTION trg_sanidade_exige_permissao();`
  3. Em `register_health_event`: aceitar a chamada vinda do protocolo sem exigir a permissão de sanidade: no início, `IF current_setting('tauze.origem_reproducao', true) = '1' THEN (pula a guarda de fn_pode_modulo) END IF`. Em `executar_etapa_protocolo`, `iniciar_protocolo_reprodutivo`, `cancelar_protocolo_reprodutivo` e `register_reproduction_event`: `PERFORM set_config('tauze.origem_reproducao', '1', true);` logo após validar a permissão de reprodução (o `true` limita à transação).
- **Critério de aceite:** com um usuário de perfil só-sanidade (write): novo registro, confirmar e excluir funcionam. Com perfil só-reprodução (write): executar etapa de fármaco funciona e gera a baixa. Perfil só leitura nas duas: tudo recusado.
- **Esforço:** M — **Confiança:** confirmada no código (definição viva); efeito a validar ao vivo com perfil restrito

### SAN-04 — Etapa de protocolo sanitário sem produto vinculado grava manejo sem carência, sem estoque e sem custo

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** `src/pages/Bovinocultura/components/HealthProtocolsModal.tsx:342-379` (vínculo é opcional), `src/pages/Bovinocultura/HealthManagement.tsx:1051-1070` (payload do protocolo não leva `carencia_abate_dias`, lote, validade, veterinário); função viva `register_health_event` (carência = maior entre payload e cadastro do produto; sem produto = 0).
- **Hoje:** os protocolos do sistema vêm com o nome do produto em texto. Se o usuário aplicar sem vincular um produto do estoque, o D0 nasce REALIZADO com carência 0, sem baixa e sem custo; a tela avisa só de estoque/custo. Com produto vinculado, lote e validade do frasco não são pedidos.
- **Na fazenda:** vermifugação estratégica com avermectina aplicada "pelo protocolo" deixa o animal liberado para embarque no dia seguinte. É o cenário clássico de resíduo em frigorífico.
- **Correção:**
  1. `HealthProtocolsModal.tsx`: tornar **obrigatório** em cada etapa: produto do estoque **ou** marcação explícita "sem baixa de estoque" acompanhada de `carencia_abate_dias` (número ≥ 0, obrigatório) informado na tela. Bloquear "Aplicar" enquanto houver etapa sem uma das duas coisas.
  2. Adicionar à tela de aplicação: veterinário/responsável, aplicador, lote do frasco (ver SAN-07) do D0.
  3. `HealthManagement.tsx` (onApply): enviar `carencia_abate_dias`, `carencia_leite_dias`, `veterinario`, `aplicador`, `lote_produto`, `validade_produto` no payload de cada etapa.
  4. Migration: `ALTER TABLE protocolo_sanitario_etapas ADD COLUMN carencia_abate_dias integer, ADD COLUMN tipo text` (ver SAN-05) e gravar/ler em `salvar_protocolo_sanitario_template`.
- **Critério de aceite:** aplicar "Vermifugação Estratégica" sem vincular produto → botão bloqueado com a mensagem. Marcar "sem baixa" + carência 35 → manejo com carência 35 e animal aparece em "Em carência ativa".
- **Esforço:** M — **Confiança:** confirmada no código

### SAN-05 — Manejo aplicado por protocolo perde a natureza (vacina/vermífugo) e some da cobertura vacinal

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** `src/pages/Bovinocultura/HealthManagement.tsx:1058` (`tipo: 'PROTOCOLO'`); função viva `get_sanitary_coverage` (`lower(tipo) = 'vacina'`).
- **Hoje:** todo manejo vindo da Central de Protocolos é gravado com `tipo = 'PROTOCOLO'`. A cobertura vacinal conta só `tipo = 'vacina'`.
- **Na fazenda:** a vacinação do rebanho é feita justamente por protocolo (clostridiose D0 + D30, raiva anual). Com isso a fazenda que usa o recurso "certo" aparece com cobertura menor do que a que digita vacina por vacina.
- **Correção:** `tipo` deve dizer a natureza do manejo; a origem vai em coluna própria.
  1. Migration: `ALTER TABLE sanidade ADD COLUMN origem text` (valores: `MANUAL`, `PROTOCOLO_SANITARIO`, `PROTOCOLO_REPRODUTIVO`, `EVENTO_REPRODUTIVO`, `CALENDARIO`) e `ADD COLUMN protocolo_sanitario_id uuid`. Backfill: `origem = 'PROTOCOLO_SANITARIO'` onde `upper(tipo) = 'PROTOCOLO'`; `PROTOCOLO_REPRODUTIVO` onde `observacao LIKE '%[PROTOCOLO:%'`; `EVENTO_REPRODUTIVO` onde `observacao LIKE '%[REF:%'`.
  2. Cada etapa do protocolo sanitário ganha `tipo` (ver domínio em SAN-11); padrão pela categoria do protocolo (VACINAÇÃO → `vacina`; VERMIFUGAÇÃO → `vermifugo`; demais → `medicamento`).
  3. `HealthManagement.tsx:1058`: enviar `tipo: step.tipo`, `origem: 'PROTOCOLO_SANITARIO'`, `protocolo_sanitario_id`.
  4. `sanidade_listar_filtrado`: `p_aba_protocolos` passa a filtrar `origem LIKE 'PROTOCOLO%'`.
  5. Backfill do `tipo` das linhas antigas `PROTOCOLO`: `vacina` quando o título contém "vacin", senão `medicamento`.
- **Critério de aceite:** aplicar protocolo de vacinação num lote → KPI "Cobertura Sanitária" sobe; filtro Tipo = Vacina mostra o manejo; aba de protocolos continua mostrando-o.
- **Esforço:** M — **Confiança:** confirmada no código

### SAN-06 — Calendário sanitário: casa por texto, usa o lote atual e esconde quem passou da idade sem vacinar

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** função viva `sanidade_calendario_pendencias` (migration `20261213440000_calendario_sanitario_configuravel.sql`); `src/pages/Bovinocultura/components/CalendarioSanitarioModal.tsx:67-79, 88-129, 189-208`; tabela `calendario_sanitario` (colunas: nome, titulo_busca, categoria, sexo, idade_min_meses, idade_max_meses, intervalo_dias, obrigatoria, ativo).
- **Hoje:**
  1. "Feito" = existe manejo REALIZADO cujo **título contém** `titulo_busca`. Título livre "Vac. B19" não casa com "brucelose".
  2. Manejo de lote é atribuído por `s.lote_id = a.lote_id` (lote **atual** do animal), não por `sanidade_animais`: animal que mudou de lote aparece como nunca vacinado; animal que entrou depois aparece como vacinado.
  3. Animal nunca vacinado só aparece **enquanto está na faixa de idade**. Bezerra que passou de `idade_max_meses` sem a dose sai da lista em silêncio.
  4. Só considera status `ATIVO` (QUARENTENA fora); `categoria` é texto livre comparado por igualdade.
  5. Não há mês de campanha, nem edição de item, nem botão para agendar/lançar a partir das pendências; a lista vem animal a animal, sem agrupar por lote.
- **Na fazenda:** o caso que o calendário precisa pegar é exatamente a fêmea que saiu da janela sem vacinar (situação irregular perante a defesa agropecuária, com consequência na emissão de GTA). A regra da faixa e a obrigatoriedade continuam **configuradas pelo responsável técnico** (não cravar 3–8 meses no código), mas o motor precisa apontar o "fora do prazo".
- **Correção:** migration `calendario_sanitario_v2.sql`:
  1. `ALTER TABLE calendario_sanitario ADD COLUMN produto_id uuid, ADD COLUMN tipo text, ADD COLUMN mes_campanha int[] CHECK (mes_campanha <@ ARRAY[1,2,3,4,5,6,7,8,9,10,11,12]), ADD COLUMN bloqueia_embarque boolean NOT NULL DEFAULT false;` e `ALTER TABLE sanidade ADD COLUMN calendario_item_id uuid`.
  2. Recriar `sanidade_calendario_pendencias`:
     - "Feito" para o animal = existe `sanidade` REALIZADO, não excluído, ligado ao animal por `s.animal_id = a.id` **ou** `EXISTS (sanidade_animais sa WHERE sa.sanidade_id = s.id AND sa.animal_id = a.id)` (manter o legado por lote apenas quando o manejo não tem `sanidade_animais`), e que case por, nesta ordem: `s.calendario_item_id = c.id` → `c.produto_id IS NOT NULL AND s.produto_id = c.produto_id` → texto (`titulo` ou `produto` contém `titulo_busca`, sem acento/caixa).
     - Situações: `NUNCA` (na faixa, sem registro), **`FORA_DO_PRAZO`** (sem registro e `idade_meses > idade_max_meses`), `VENCIDA`, `A_VENCER`. `FORA_DO_PRAZO` aparece sempre, no topo.
     - Com `mes_campanha` preenchido e `intervalo_dias` nulo: vencimento = dia 1 do próximo mês de campanha em que o animal está na faixa.
     - Incluir status `QUARENTENA`. Devolver `lote_id` e nome do lote para agrupar.
  3. `CalendarioSanitarioModal.tsx`: seletor de produto do estoque (opcional), mês(es) de campanha, botão Editar item, pendências agrupadas por lote com contagem, e botão **"Agendar para estes animais"** que cria um manejo PENDENTE (um por lote, `calendario_item_id` preenchido) via `register_health_event`.
  4. `HealthForm`: campo opcional "Item do calendário" (preenche `calendario_item_id` e sugere título/produto).
- **Critério de aceite:** item "Brucelose" (fêmeas, 3 a 8 meses, dose única, obrigatória). Bezerra de 10 meses sem registro → aparece como "Fora do prazo". Vacinar um lote, mover uma bezerra para outro lote → continua como feita. Vacinar com título "B19" escolhendo o item do calendário → conta como feita.
- **Esforço:** G — **Confiança:** confirmada no código (definição viva)

### SAN-07 — Lote e validade do frasco são texto livre; o estoque baixa de outro lote

- **Severidade:** P1
- **Tipo:** integração
- **Onde:** `src/components/Forms/ConsumptionCart.tsx:808-815` (campo "Lote Fab." é `input` de texto no modo sanidade; o seletor de lote do estoque `SeletorLoteSaida` só existe no modo `movement`, linhas 879-886); `src/pages/Bovinocultura/HealthManagement.tsx:737-738` (validade única para todos os itens; `p.data_validade` da linha é ignorada); função viva `register_health_event` (INSERT em `movimentacoes_estoque` sem `lote` nem `data_validade`); `supabase/migrations/20261210160000_estoque_lote_vencido_e_inventario_sem_contagem.sql:12-15` (saída sem lote consome por FEFO).
- **Hoje:** o manejo guarda `lote_produto`/`validade_produto` digitados. A saída no estoque vai sem lote e a simulação do estoque consome o lote que o FEFO escolher. O lote que a sanidade diz ter aplicado pode não ser o que o estoque baixou. A coluna antiga `sanidade.lote_fabricante` continua na tabela, sem uso.
- **Na fazenda:** recall de partida de vacina, reação adversa ou auditoria de protocolo (ex.: boi Europa) pedem a resposta "quais animais receberam a partida X". Hoje ela depende do que o vaqueiro digitou, e o saldo por lote do almoxarifado fica errado.
- **Correção:**
  1. `ConsumptionCart.tsx`: no modo `showHealthFields`, quando o produto tem lotes com saldo no depósito, trocar o `input` por `SeletorLoteSaida` (já existe) e guardar `lote` + `data_validade` na linha; manter o campo livre só quando o produto não tem lote controlado.
  2. `HealthManagement.tsx:737-738`: `lote_produto: p.lote`, `validade_produto: p.data_validade || data.validade_produto`.
  3. Migration: em `register_health_event` e `rpc_confirm_health_event`, incluir `lote` e `data_validade` no INSERT de `movimentacoes_estoque` (`NULLIF(btrim(item->>'lote_produto'),'')`, validade). Como o estoque já recusa lote vencido (`LOTE_VENCIDO`), a checagem manual de validade vira redundância segura.
  4. Remover do passo 3 do formulário os campos "Lote do frasco (padrão)" e "Validade do frasco (todos os itens)" quando todas as linhas têm lote escolhido.
  5. Relatório novo (RPC `sanidade_animais_por_lote_de_produto(p_produto_id, p_lote)`): lista animal, data, manejo.
- **Critério de aceite:** produto com dois lotes em estoque (L1 vence antes de L2). Lançar manejo escolhendo L2 → saldo de L2 cai, L1 intacto; dossiê mostra L2 e a validade vinda do estoque; consulta por lote lista os animais.
- **Esforço:** M — **Confiança:** confirmada no código

### SAN-08 — Não existe caso clínico: sem diagnóstico, desfecho, morbidade nem mortalidade por lote

- **Severidade:** P1
- **Tipo:** lacuna funcional
- **Onde:** `src/components/Forms/HealthForm.tsx:802-806` (tipos: vacina, medicamento/vermífugo, cirurgia); tabela `sanidade` (sem coluna de doença, sintoma ou desfecho); função viva `rpc_baixar_animal` (causa da morte em texto livre, sem vínculo com sanidade).
- **Hoje:** o módulo registra "apliquei o produto X". Não registra por que tratou, se curou, se repetiu, se morreu. Não há exame (brucelose, tuberculose, OPG, andrológico) como tipo de evento.
- **Na fazenda:** o que decide dinheiro no confinamento e na cria é morbidade e mortalidade por lote, taxa de retratamento, dias em enfermaria e custo por caso. Sem a doença registrada não há como comparar lotes, fornecedores de gado ou protocolos de entrada. É item básico de qualquer software de confinamento.
- **Correção:** migration `sanidade_casos_clinicos.sql`:
  1. Tabela `sanidade_doencas (id, tenant_id NULL = sistema, nome, grupo)` com semente de sistema (grupos: respiratório, digestivo, podal, reprodutivo, parasitário, metabólico, traumático, outros).
  2. Tabela `sanidade_casos (id, tenant_id, fazenda_id, animal_id NOT NULL, lote_id_na_abertura, doenca_id, descricao, data_inicio, gravidade smallint 1–3, status text CHECK IN ('ABERTO','CURADO','CRONICO','MORTE','DESCARTE'), data_desfecho, observacao, created_by)`; RLS por tenant + `fn_pode_modulo('bovinocultura_sanidade', ...)`.
  3. `ALTER TABLE sanidade ADD COLUMN caso_id uuid REFERENCES sanidade_casos(id)`.
  4. `ALTER TABLE animais ADD COLUMN baixa_caso_id uuid`; em `rpc_baixar_animal`, parâmetro opcional `p_caso_id` que fecha o caso como `MORTE` (ou `DESCARTE`).
  5. RPC `sanidade_indicadores_lote(p_lote_id, p_inicio, p_fim)`: morbidade = animais distintos com caso aberto no período ÷ animais-dia médios do lote; mortalidade = mortes ÷ cabeças iniciais; retratamento = casos com mais de 1 manejo ÷ casos; custo por caso = Σ `sanidade_animais.valor_total_aplicado` dos manejos do caso.
  6. Front: no `HealthForm` (tipo "Tratamento clínico"), bloco "Caso clínico" (doença, gravidade, abrir novo ou continuar caso aberto do animal) e ação "Encerrar caso" na lista (desfecho + data). No `LoteDetalhesModal`, cartões de morbidade e mortalidade.
  7. Acrescentar o tipo `exame` (resultado: negativo/positivo/inconclusivo, laboratório, nº do laudo) ao domínio de SAN-11.
- **Critério de aceite:** abrir caso de pneumonia em 2 animais de um lote de 10, tratar, curar 1 e registrar morte do outro pela baixa → lote mostra morbidade 20%, mortalidade 10%, custo por caso; a ficha do animal mostra o caso com início, tratamentos e desfecho.
- **Esforço:** G — **Confiança:** confirmada no código

### SAN-09 — Carência × embarque: referência é "hoje" (UTC), não a data do embarque; animal já em romaneio pode ser tratado

- **Severidade:** P2
- **Tipo:** integração
- **Onde:** função viva `process_romaneio_embarque` (`... >= CURRENT_DATE`); `transit_romaneio` (não reconfere carência); `register_health_event` (para animal individual confere só tenant e `deleted_at`, não o status); `fn_animais_em_carencia_abate(p_tenant, p_ref)` já aceita data de referência e não é usada pelo embarque.
- **Hoje:** (a) embarque com data futura (programação de escala) é recusado se o animal está em carência hoje, mesmo que libere antes do dia do embarque; (b) o animal que já está `EM_EMBARQUE` aceita manejo individual com carência, e a saída do caminhão não reconfere; (c) `CURRENT_DATE` do servidor é UTC: depois das 21h (Brasília) a carência "vence" um dia antes.
- **Na fazenda:** a escala do frigorífico é marcada com dias de antecedência; e a carência conta até o abate, não até a criação do romaneio.
- **Correção:** migration `romaneio_carencia_na_data_do_embarque.sql`:
  1. Em `process_romaneio_embarque`, substituir o `EXISTS` próprio por `EXISTS (SELECT 1 FROM fn_animais_em_carencia_abate(v_auth_tenant, v_data_embarque) c WHERE c.animal_id = v_animal_id)`, com `v_data_embarque := COALESCE((formData.data_embarque)::date, hoje em São Paulo)`; mensagem com a data de liberação.
  2. Em `transit_romaneio`, repetir a checagem na data de hoje (São Paulo) para destino ABATE/VENDA e recusar listando brincos.
  3. Em `register_health_event` (alvo individual), recusar `REALIZADO` para animal com status fora de `ATIVO`/`QUARENTENA`: "Animal em embarque/trânsito ou fora do rebanho".
  4. `RomaneioEmbarqueModal`: passar a data do embarque para a consulta de carência exibida na tela.
- **Critério de aceite:** animal com carência até dia 20; criar romaneio em 15 com embarque em 22 → aceito; com embarque em 19 → recusado citando a liberação em 21. Tentar lançar vacina para animal `EM_EMBARQUE` → recusado.
- **Esforço:** M — **Confiança:** confirmada no código (definição viva); romaneio é de outro bloco, coordenar

### SAN-10 — Carência editada depois de realizado: baixar não vale, subir vale, e a ficha do animal lê outra coluna

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** `src/pages/Bovinocultura/HealthManagement.tsx:598-602` (UPDATE direto de `carencia_abate_dias`); função viva `fn_animais_em_carencia_abate` (usa `GREATEST(carencia_dias, carencia_abate_dias)`); `src/pages/Bovinocultura/AnimalDetail.tsx:200, 555-561` (lê só `carencia_dias` e usa `data_aplicacao`).
- **Hoje:** `register_health_event` grava as duas colunas iguais. A edição altera só `carencia_abate_dias`. Reduzir de 30 para 0: a tela de edição aceita, mas o bloqueio continua em 30 (pelo `GREATEST`). Aumentar de 0 para 30: o romaneio bloqueia, mas a ficha do animal mostra "Pronto p/ Abate" (lê `carencia_dias` = 0).
- **Na fazenda:** carência é trava de segurança alimentar; o operador precisa ver o mesmo resultado em todas as telas, e reduzir carência de manejo já feito deve deixar rastro.
- **Correção:**
  1. Migration: gatilho `BEFORE INSERT OR UPDATE` em `sanidade` que mantém `carencia_dias := carencia_abate_dias` (coluna única efetiva). Para manejo REALIZADO, **redução** de `carencia_abate_dias` por usuário logado só com `fn_pode_modulo('bovinocultura_sanidade','approve')` e `observacao` alterada contendo o motivo; senão `RAISE EXCEPTION`. A redução fica na auditoria (`tr_audit_elite` já existe).
  2. `AnimalDetail.tsx`: trocar o cálculo local por `supabase.rpc('get_animais_em_carencia', { p_tenant_id, p_fazenda_id })` filtrando o animal (ou nova RPC `get_carencia_do_animal(p_animal_id)` que devolve `liberacao` e `manejo`), para usar a mesma regra do servidor.
  3. `HealthForm` (edição de REALIZADO): campo de carência somente leitura para quem não tem `approve`.
- **Critério de aceite:** manejo realizado com carência 30; editar para 0 sem permissão de aprovação → erro. Com aprovação e motivo → romaneio, lista de sanidade e ficha do animal mostram liberado. Editar para 45 → as três telas mostram bloqueado até a mesma data.
- **Esforço:** M — **Confiança:** confirmada no código

### SAN-11 — Tipos de manejo sem domínio único (filtros perdem registros)

- **Severidade:** P2
- **Tipo:** defeito
- **Onde:** `src/components/Forms/HealthForm.tsx:802-806` (`vacina`, `medicamento`, `cirurgia`); `src/pages/Bovinocultura/components/QuickManejoModal.tsx:601-606` (`VACINA`, `VERMIFUGO`, `MEDICAMENTO`, `TRATAMENTO`); `HealthManagement.tsx:1058` (`PROTOCOLO`); `src/hooks/report-handlers/bovinocultura.ts:239-245` (apelidos do filtro não incluem `vermifugo`); tabela `sanidade` sem CHECK de `tipo`.
- **Hoje:** manejo lançado pelo Manejo Rápido como "Vermífugo" não aparece em nenhum filtro de tipo; "Medicamento / Vermífugo" do formulário grande grava `medicamento`. Não existe `exame`.
- **Na fazenda:** vermifugação, vacinação e tratamento clínico têm calendários e análises diferentes; misturar vermífugo com antibiótico impede medir custo de controle parasitário.
- **Correção:**
  1. Criar `src/constants/sanidade.ts` com o domínio único (valor gravado em minúsculas): `vacina`, `vermifugo` (endo/ectoparasiticida), `medicamento` (tratamento clínico), `exame`, `cirurgia` (procedimento), `outro`. Rótulos em PT-BR num só lugar; usar em `HealthForm`, `QuickManejoModal`, `HealthFilterModal`, protocolos.
  2. Migration: backfill `UPDATE sanidade SET tipo = CASE lower(tipo) WHEN 'vacina' ... WHEN 'vermifugo' ... WHEN 'tratamento' THEN 'medicamento' WHEN 'curativo' THEN 'medicamento' ... END` (o `protocolo` é tratado em SAN-05); depois `ALTER TABLE sanidade ADD CONSTRAINT sanidade_tipo_check CHECK (tipo IS NULL OR tipo IN (...)) NOT VALID` e `VALIDATE`.
  3. `register_health_event`: normalizar `lower(btrim(tipo))` e mapear sinônimos antes do INSERT.
  4. `bovinocultura.ts`: remover `TIPOS_ALIAS`; filtro passa o valor do domínio.
- **Critério de aceite:** lançar vermífugo pelo Manejo Rápido → aparece no filtro "Vermífugo" da tela de Sanidade; `SELECT DISTINCT tipo FROM sanidade` devolve só valores do domínio.
- **Esforço:** P — **Confiança:** confirmada no código

### SAN-12 — Responsável técnico e receituário: campo só existe em "cirurgia" e nunca é exigido

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** `src/components/Forms/HealthForm.tsx:1339-1363` (veterinário e aplicador só no ramo cirurgia de registro novo), `1711-1722` (receituário opcional, rótulo "Agronômico / Veterinário"), `1583-1596` ("Temp. Aplicação (°C) ex.: 38.5" só na edição); `QuickManejoModal.tsx` (sem veterinário/aplicador); tabela `produtos` (sem marcação de produto controlado).
- **Hoje:** em vacina/medicamento novos não há onde informar veterinário nem aplicador; receituário nunca é obrigatório; "temperatura de aplicação" é ambíguo (temperatura retal do animal? da vacina?).
- **Na fazenda:** antimicrobianos, hormônios e alguns antiparasitários exigem prescrição; vacina de brucelose exige médico-veterinário cadastrado e atestado. Quais produtos exigem o quê depende de norma, então a exigência deve ser **configurada por produto**, não cravada.
- **Correção:**
  1. Migration: `ALTER TABLE produtos ADD COLUMN exige_receituario boolean NOT NULL DEFAULT false, ADD COLUMN exige_veterinario boolean NOT NULL DEFAULT false;` (editáveis no cadastro do produto, categoria Medicamentos/Vacinas).
  2. `register_health_event` e `rpc_confirm_health_event`: para REALIZADO, se o produto tem `exige_veterinario` e `veterinario` vazio → erro; se `exige_receituario` e `receituario` vazio → erro.
  3. `HealthForm`: mover "Veterinário responsável" e "Aplicador" para a etapa 1 (todos os tipos); mostrar asterisco quando algum item do carrinho exige. Renomear o rótulo para "Nº do receituário veterinário". Trocar "Temp. Aplicação" por "Temperatura retal (°C)" e mostrar só para `medicamento`/caso clínico, com faixa 35–43.
  4. Opcional (configuração): cadastro de veterinários (`responsaveis_tecnicos`: nome, CRMV, UF) em Configurações > Bovinocultura, usado como lista de escolha.
- **Critério de aceite:** marcar um antibiótico como "exige receituário" → salvar manejo REALIZADO sem receituário é recusado no servidor (inclusive via Manejo Rápido).
- **Esforço:** M — **Confiança:** confirmada no código

### SAN-13 — Manejo Rápido em vários animais grava uma linha de sanidade e um movimento de estoque por cabeça

- **Severidade:** P2
- **Tipo:** usabilidade
- **Onde:** `src/pages/Bovinocultura/components/QuickManejoModal.tsx:293-317` (um item por animal), `140-147` (lista todos os produtos estocáveis, sem filtro de categoria), ausência de seletor de depósito e de veterinário.
- **Hoje:** selecionar 120 animais na lista e aplicar uma vacina gera 120 linhas na tela de Sanidade e 120 movimentos de SAÍDA no razão do estoque. O depósito é o mais antigo da fazenda (escolha do servidor); se o produto está em outro depósito a operação falha por saldo. A lista de produtos mostra ração, sal e diesel.
- **Na fazenda:** o manejo é um só ("vacinei os 120 do curral 3"); a lista de sanidade fica ilegível e o kardex, poluído.
- **Correção:**
  1. Migration: `register_health_event` passa a aceitar `animal_ids` (array) no item: grava **uma** linha em `sanidade` (com `animal_id` e `lote_id` nulos e nova coluna `alvo_tipo = 'SELECAO'`, `alvo_qtd`), N linhas em `sanidade_animais` e **um** movimento de estoque com a soma. `fn_animais_em_carencia_abate` já cobre esse caso pelo ramo de `sanidade_animais`.
  2. `sanidade_listar_filtrado`: devolver `alvo_qtd`; a tela mostra "Seleção (120 animais)".
  3. `QuickManejoModal`: enviar um item com `animal_ids`; adicionar seletor de depósito (o mesmo do carrinho, pré-escolhendo o de maior saldo) e filtrar produtos por categoria ligada a `bovinocultura_sanidade` (mesma regra de `ConsumptionCart.tsx:283-295`).
  4. `offlineJobHandlers.ts` (`executarManejoSanitario`): ajustar a reconciliação para a linha única.
- **Critério de aceite:** selecionar 5 animais, aplicar 2 ml → 1 linha em Sanidade ("Seleção (5)"), 5 linhas em `sanidade_animais`, 1 SAÍDA de 10 ml; excluir estorna 10 ml.
- **Esforço:** M — **Confiança:** confirmada no código

### SAN-14 — Com "todas as fazendas" selecionado, os botões de lançar aparecem e a gravação falha

- **Severidade:** P2
- **Tipo:** defeito
- **Onde:** `src/pages/Bovinocultura/HealthManagement.tsx:80` (`canCreate` é lido e nunca usado), `861-872`, `608-612`, `631-635`; funções vivas `register_health_event` e `rpc_confirm_health_event` (`p_fazenda_id IS NULL` → "Fazenda não encontrada neste tenant").
- **Hoje:** em modo global, NOVO REGISTRO, PROTOCOLOS e a confirmação de agendado abrem normalmente e falham ao salvar com mensagem que não orienta.
- **Na fazenda:** gestor com várias fazendas trabalha em modo global; precisa de mensagem clara ou de poder escolher a fazenda no formulário.
- **Correção:** em `HealthManagement.tsx`, usar `canCreate`: esconder/desabilitar NOVO REGISTRO e PROTOCOLOS com dica "Selecione uma fazenda para lançar". Na confirmação e edição de um registro existente, usar `selectedEvent.fazenda_id` em vez de `activeFarmId` como `p_fazenda_id`.
- **Critério de aceite:** em modo global os botões ficam desabilitados com a dica; editar PENDENTE → Realizado funciona usando a fazenda do próprio registro.
- **Esforço:** P — **Confiança:** confirmada no código (falta ver ao vivo o modo global)

### SAN-15 — Fármacos de protocolo reprodutivo aparecem soltos na Sanidade e podem ser confirmados lá (baixa em dobro)

- **Severidade:** P2
- **Tipo:** integração
- **Onde:** função viva `iniciar_protocolo_reprodutivo` (um `sanidade` PENDENTE por animal por fármaco); `executar_etapa_protocolo` (cancela só os PENDENTES e registra de novo para todos os aplicados); `HealthManagement.tsx:999-1007` (Editar disponível para qualquer linha).
- **Hoje:** protocolo com 100 matrizes e 4 fármacos cria 400 linhas PENDENTES na lista de Sanidade. Se alguém editar uma delas para "Realizado" ali, o estoque baixa; depois, ao executar a etapa no protocolo, a matriz recebe outro registro REALIZADO e outra baixa.
- **Na fazenda:** o fármaco do D0/D8 pertence ao protocolo; a tela de sanidade deve mostrar, não deixar dar baixa por fora.
- **Correção:**
  1. `HealthManagement.tsx`: para linha com `origem = 'PROTOCOLO_REPRODUTIVO'` (coluna de SAN-05; até lá, `observacao` contendo `[PROTOCOLO:`), trocar Editar/Excluir por um botão "Abrir protocolo" (`/bovinocultura/reproducao/protocolos/<id>`).
  2. Migration: em `rpc_confirm_health_event`, recusar linha de protocolo reprodutivo: "Este manejo pertence a um protocolo reprodutivo; registre a etapa pelo protocolo."
  3. Em `executar_etapa_protocolo`, antes de registrar, pular o animal que já tem `sanidade` REALIZADO com `[ETAPA:<id>]` para o mesmo produto.
  4. `sanidade_listar_filtrado`: parâmetro para ocultar por padrão os PENDENTES de protocolo reprodutivo (mostrar em filtro "Agenda de protocolos").
- **Critério de aceite:** iniciar protocolo com 2 matrizes; na Sanidade as linhas não têm botão Editar; chamada direta de `rpc_confirm_health_event` na linha é recusada; executar a etapa gera uma baixa só.
- **Esforço:** P — **Confiança:** confirmada no código (definição viva)

### SAN-16 — Indicadores sanitários rasos: cobertura genérica, sem planejado × realizado, sem custo por cabeça e por lote

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** função viva `get_sanitary_coverage`; `src/hooks/report-handlers/bovinocultura.ts:378-438`.
- **Hoje:** "Cobertura" = animais com **qualquer** vacina nos últimos 365 dias. "Custo sanitário/UA" = custo do mês ÷ UA, com animal sem peso contando 1 UA. "Aplicações" conta linhas (um manejo de lote = 1). Não há contagem de agendados vencidos, custo por cabeça, custo por lote nem comparação com orçamento. Os mini-gráficos usam só a página atual.
- **Na fazenda:** quem decide quer: o que estava planejado e não foi feito, quanto custa a sanidade por cabeça/ano e por lote, e a cobertura **de cada vacina** do calendário.
- **Correção:** migration com RPC `sanidade_painel(p_tenant_id, p_fazenda_id, p_inicio, p_fim)` devolvendo: (a) `atrasados` = PENDENTE com `data_manejo < hoje`; `proximos_7d`; (b) `custo_periodo` = Σ `sanidade_animais.valor_total_aplicado`; `custo_por_cabeca` = custo ÷ média de cabeças vivas no período; `custo_por_lote[]` (lote, cabeças, custo, custo/cab); (c) `cobertura_por_item[]` = para cada item ativo do calendário: elegíveis, em dia, % (reusar a regra de SAN-06); (d) `animais_tratados` (distintos) e `doses` (Σ `sanidade_animais`). Trocar os 4 cartões por: Atrasados, Cobertura do calendário (pior item), Custo por cabeça no período, Em carência. Custo por lote vai para `LoteDetalhesModal`.
- **Critério de aceite:** criar manejo PENDENTE com data de ontem → cartão "Atrasados" = 1; aplicar vacina em 5 de 10 fêmeas elegíveis de um item → cobertura do item 50%.
- **Esforço:** M — **Confiança:** confirmada no código

### SAN-17 — Manejo de lote com data retroativa usa a composição do lote de hoje

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** função viva `register_health_event` (loop em `animais WHERE lote_id = v_lote_id AND status IN ('ATIVO','QUARENTENA')`, sem considerar `v_data`).
- **Hoje:** lançar hoje a vacinação "do dia 10" de um lote atribui dose, custo e carência a quem está no lote agora: entra quem chegou depois do dia 10 e fica de fora quem saiu (vendido, morto, remanejado).
- **Na fazenda:** digitação atrasada é rotina (caderneta de campo lançada no fim da semana). O erro gera carência em animal que não recebeu o produto e libera animal que recebeu.
- **Correção:** migration: quando `v_data < hoje (São Paulo)`, montar a lista por composição **na data**: animais cujo `lote_id` atual é o lote e que não têm movimentação de entrada posterior a `v_data` em `historico_movimentacao_animal`, **mais** os que saíram do lote depois de `v_data` (lote_origem = lote, `data_movimentacao > v_data`), excluindo os que já estavam baixados em `v_data` (`baixa_data <= v_data`). No front (`HealthForm`), ao escolher lote com data anterior a hoje, mostrar "Composição do lote em dd/mm: N animais" com link para conferir/desmarcar (enviar `animal_ids` — ver SAN-13).
- **Critério de aceite:** lote com A e B; mover C para o lote hoje; lançar manejo do lote com data de ontem → `sanidade_animais` tem A e B, não C.
- **Esforço:** M — **Confiança:** confirmada no código (definição viva)

### SAN-18 — Reforço e "data de revisão" não fecham o ciclo

- **Severidade:** P3
- **Tipo:** lacuna funcional
- **Onde:** `src/pages/Bovinocultura/HealthManagement.tsx:661-679` (reforço vira PENDENTE independente); `HealthForm.tsx:1699-1709` (`data_revisao` gravada, sem uso em alerta ou lista).
- **Hoje:** o reforço não guarda de qual dose veio; excluir a primeira dose deixa o reforço órfão. `data_revisao` é campo morto.
- **Na fazenda:** a revisão de um caso (reavaliar em 3 dias) e o reforço vacinal são a agenda do curral.
- **Correção:** `ALTER TABLE sanidade ADD COLUMN manejo_origem_id uuid` (preenchido no reforço; `rpc_delete_health_event` cancela reforços PENDENTES do manejo excluído, perguntando na confirmação). `data_revisao` passa a alimentar o cartão "Atrasados/Próximos" de SAN-16 e um filtro "Revisões".
- **Critério de aceite:** vacina com reforço em 21 dias; excluir a vacina → o reforço pendente é cancelado junto (com aviso).
- **Esforço:** P — **Confiança:** confirmada no código

### SAN-19 — Dose em UI/mg/µg não converte para o estoque (falta concentração e apresentação do produto)

- **Severidade:** P2
- **Tipo:** integração
- **Onde:** funções vivas `fn_dose_para_estoque`, `fn_unidade_canonica`, `fn_unidade_familia` (só volume ml/L e massa mg/g/kg/t); `src/pages/Bovinocultura/components/ProtocolStepExecutor.tsx:27` e `ProtocolForm.tsx:1666-1671` (oferecem mL, mg, UI, µg, doses, comprimido); tabela `produtos` (sem concentração nem volume da embalagem).
- **Hoje:** "300 UI" de eCG com o produto estocado em ml ou em frasco gera erro "A dose não converte..." e a etapa não é registrada; a saída é usar "Outro — sem baixa de estoque" (perde custo e carência do produto) ou cadastrar a dose em ml. Vacina estocada em frasco de 50 doses não aceita "1 dose".
- **Na fazenda:** hormônio é prescrito em UI, mg ou µg; vacina, em dose; o almoxarifado compra em frasco. A conversão precisa da apresentação.
- **Correção:** migration `produtos_apresentacao_farmaco.sql`:
  1. `ALTER TABLE produtos ADD COLUMN conteudo_embalagem numeric, ADD COLUMN unidade_conteudo text, ADD COLUMN concentracao numeric, ADD COLUMN unidade_concentracao text;` (ex.: frasco de 50 `ml`; 200 `UI/ml`; frasco de 50 `dose`).
  2. `fn_dose_para_estoque` ganha `p_produto_id` e passa a: (a) dose em UI/mg/µg com `concentracao` informada → converte para volume (`dose ÷ concentração`); (b) unidade do estoque `un`/`frasco` com `conteudo_embalagem` → converte volume ou doses para fração de embalagem (`qtd ÷ conteudo_embalagem`); (c) `mcg`/`µg` = 0,001 mg. Sem os dados, mantém o erro atual com a instrução "preencha a apresentação do produto".
  3. Cadastro do produto (módulo Estoque, categoria Medicamentos/Vacinas): campos "Conteúdo da embalagem" e "Concentração".
- **Critério de aceite:** eCG 200 UI/ml estocado em ml: etapa com 300 UI baixa 1,5 ml por matriz. Vacina em frasco de 50 doses: 1 dose × 100 animais baixa 2 frascos.
- **Esforço:** M — **Confiança:** confirmada no código (definição viva)

### SAN-20 — Acabamento da lista de sanidade

- **Severidade:** P3
- **Tipo:** usabilidade
- **Onde:** `src/pages/Bovinocultura/HealthManagement.tsx:451-519` (PENDENTE mostra "LIBERADO"), `553-555` (CANCELADO com estilo de pendente), `892-897` (aba "Protocolos Ativos"), `816-829` (exportação sem tipo, via, lote/validade, veterinário, custo), `223-225` (`handleDeleteConfirmed` sem uso), `177-190` (atualização otimista com chave `['report']` que não corresponde à consulta); `HealthFilterModal.tsx:143` (sem CANCELADO).
- **Hoje:** manejo agendado aparece como "LIBERADO" na coluna de carência; cancelado parece pendente; agendado vencido não tem destaque; a aba chama "Protocolos Ativos" mas só filtra por tipo.
- **Na fazenda:** a lista é a agenda do curral; vencido precisa saltar aos olhos.
- **Correção:** coluna de carência mostra "—" para não REALIZADO; pílula própria para CANCELADO e "ATRASADO" (PENDENTE com data < hoje, em vermelho); renomear a aba para "De protocolos"; exportar também Tipo, Via, Lote do frasco, Validade, Veterinário, Custo, Qtd. de animais; remover código morto; ocultar CANCELADO por padrão com opção no filtro.
- **Critério de aceite:** agendado de ontem aparece como ATRASADO; CSV traz as colunas novas.
- **Esforço:** P — **Confiança:** confirmada no código

### SAN-21 — Curral: não há sequência de tronco nem leitura de bastão/brinco eletrônico

- **Severidade:** P2
- **Tipo:** usabilidade
- **Onde:** `src/components/Forms/HealthForm.tsx` (painel `xlarge` em 3 etapas, alvo = 1 animal **ou** 1 lote); `QuickManejoModal.tsx` (parte de uma seleção feita antes na lista); nenhum campo com foco contínuo para leitura de brinco.
- **Hoje:** para tratar 80 animais apartados de vários lotes é preciso selecioná-los na lista de Animais e abrir o Manejo Rápido, ou lançar um a um. Não há modo "passa no tronco, lê o brinco, confirma, próximo". A fila offline existe só no Manejo Rápido.
- **Na fazenda:** o manejo acontece no tronco, com mão suja, sinal ruim e leitor de bastão que "digita" o número e manda Enter.
- **Correção:** tela nova "Sessão de curral" (`src/pages/Bovinocultura/components/CurralSessaoModal.tsx`), aberta pela Sanidade e pela Pesagem:
  1. Cabeçalho fixo da sessão: data, manejos da sessão (um ou mais produtos com dose), depósito, responsável.
  2. Campo único com foco permanente: aceita brinco visual ou eletrônico (busca em `animais.brinco` e `animais.brinco_eletronico`), Enter confirma. Mostra o último animal lido (categoria, lote, peso, carência ativa, pendências do calendário) e permite: peso, desmarcar um produto, anotar observação/caso clínico.
  3. Lista "lidos nesta sessão" com desfazer; contador; aviso sonoro/visual para brinco não encontrado ou repetido.
  4. Ao encerrar: envia um manejo por produto com `animal_ids` (SAN-13) e as pesagens, usando a fila offline existente (`salvarManejoSanitario`, `salvarPesagens`).
  5. Layout de coluna única, botões ≥ 48 px, utilizável em 360 px.
- **Critério de aceite:** com o teclado, digitar 5 brincos seguidos de Enter → 5 lidos; encerrar → 1 manejo com 5 animais; repetir com a rede desligada → fica na fila e sobe ao reconectar sem duplicar.
- **Esforço:** G — **Confiança:** confirmada no código

### SAN-22 — "Hoje" do servidor é UTC em parte das regras de sanidade

- **Severidade:** P3
- **Tipo:** defeito
- **Onde:** funções vivas `register_health_event`, `rpc_confirm_health_event`, `rpc_delete_health_event`, `get_dashboard_carencia_animais`, `get_sanitary_coverage`, `process_romaneio_embarque` (`CURRENT_DATE`); as demais usam `(now() AT TIME ZONE 'America/Sao_Paulo')::date`.
- **Hoje:** entre 21h e meia-noite (Brasília) o servidor já está no dia seguinte: aceita REALIZADO com data de amanhã, o painel de carência libera um dia antes e o estorno de exclusão leva a data de amanhã.
- **Na fazenda:** manejo e fechamento de dia acontecem à noite com frequência.
- **Correção:** migration que cria `fn_hoje_tenant()` (`(now() AT TIME ZONE 'America/Sao_Paulo')::date`; preparado para ler fuso da fazenda no futuro) e substitui `CURRENT_DATE` nessas funções.
- **Critério de aceite:** teste em transação com `SET LOCAL TIME ZONE 'UTC'` e relógio simulado: REALIZADO com data de amanhã (São Paulo) é recusado.
- **Esforço:** P — **Confiança:** confirmada no código (definição viva)

### SAN-23 — Plano contratado não é conferido no servidor (transversal: vale para Reprodução)

- **Severidade:** P2
- **Tipo:** SaaS
- **Onde:** função viva `fn_pode_modulo` (confere papel, perfil e trial vencido; não lê os módulos do plano); `src/utils/planModules.ts` (plano só esconde menu e rota no navegador).
- **Hoje:** tenant em plano sem a tela de Reprodução/Sanidade não vê o menu, mas as RPCs e tabelas aceitam chamadas diretas. Também não há limite por plano para protocolos ativos, estações ou modelos.
- **Na fazenda / no negócio:** quem empacota por plano (ex.: IATF só no plano intermediário) precisa que o servidor respeite o pacote.
- **Correção:** em `fn_pode_modulo`, depois do teste de trial: carregar `saas_plans.modules` do plano do tenant; se a lista não é vazia e não contém a tela (usar no banco o mesmo mapa chave→nome de tela de `planModules.ts`, numa tabela `plano_tela_chave`), devolver `false` para `write`/`delete`/`approve` (leitura continua, para não esconder histórico em downgrade). Plano sem lista = sem restrição (comportamento atual).
- **Critério de aceite:** tenant de teste em plano sem "Bovinocultura:Reprodução" → `register_reproduction_event` devolve "Acesso Negado"; em plano com a tela → grava.
- **Esforço:** M — **Confiança:** confirmada no código (definição viva); decisão comercial do dono

### SAN-24 — Manejo realizado com produto estocável e fazenda sem depósito: grava sem baixa e sem avisar

- **Severidade:** P2
- **Tipo:** integração
- **Onde:** função viva `register_health_event` (`IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND v_total_qty > 0`) e `rpc_confirm_health_event` (mesma condição).
- **Hoje:** sem depósito informado e sem depósito na fazenda, o manejo é gravado REALIZADO, com custo, e nenhuma saída de estoque. Não há erro nem aviso.
- **Na fazenda:** estoque fica maior que a prateleira; o custo sai sem o movimento correspondente.
- **Correção:** nas duas funções, se `v_is_storable` e `v_deposito_id IS NULL` → `RAISE EXCEPTION 'Nenhum depósito encontrado para dar baixa de "%". Cadastre um depósito nesta fazenda ou escolha o depósito no lançamento.'` (mesma regra que `register_reproduction_event` já aplica).
- **Critério de aceite:** fazenda sem depósito: lançar manejo com produto estocável → erro claro, nada gravado.
- **Esforço:** P — **Confiança:** confirmada no código (definição viva)

### SAN-25 — Custo de serviço (honorário, exame de laboratório) não entra no custo sanitário

- **Severidade:** P2
- **Tipo:** integração
- **Onde:** `src/pages/Bovinocultura/HealthManagement.tsx:772` (`custo: parseFloat(data.custo || 0)`; o formulário não tem campo de custo); `register_health_event` (custo por animal só existe com `produto_id`).
- **Hoje:** cirurgia, exame ou visita do veterinário sem insumo do estoque ficam com custo zero; não há ligação com contas a pagar.
- **Na fazenda:** exame de brucelose/tuberculose do lote, andrológico dos touros e honorário de IATF são custo sanitário/reprodutivo relevante e são pagos por nota de serviço, não por estoque.
- **Correção:**
  1. `HealthForm`: campo "Custo do serviço (R$)" (opcional) e "Prestador" (parceiro) na etapa 1.
  2. Migration: `ALTER TABLE sanidade ADD COLUMN custo_servico numeric NOT NULL DEFAULT 0, ADD COLUMN prestador_id uuid, ADD COLUMN conta_pagar_id uuid`. Em `register_health_event`, ratear `custo_servico` igualmente entre os animais atendidos em `sanidade_animais` (nova coluna `valor_servico`), somando ao custo do animal/lote nas visões de custeio.
  3. Opção "Gerar conta a pagar" (desligada por padrão): cria título em `contas_pagar` com categoria financeira "Serviços veterinários" (usar `fn_categoria_financeira`), vencimento informado; exclusão do manejo só é permitida se o título não foi baixado.
- **Critério de aceite:** exame com custo de serviço R$ 300 em lote de 10 → R$ 30 no custo de cada animal; com "gerar conta a pagar" → título de R$ 300 no financeiro ligado ao manejo.
- **Esforço:** M — **Confiança:** confirmada no código

---

## Achados — Reprodução e Protocolos

### REP-01 — Indicadores da estação de monta errados: consulta cortada em 1.000 linhas e toque de anos seguintes contado

- **Severidade:** P0
- **Tipo:** defeito
- **Onde:** `src/pages/Bovinocultura/components/EstacaoMontaPanel.tsx:84-97` (consulta de eventos `.gte('data_evento', inicio)` sem limite superior e sem paginação; o PostgREST corta em 1.000 linhas); `src/utils/reproducao.ts:449-462` (`indicadoresEstacao` escolhe o **último** toque conclusivo com data ≥ cobertura, sem teto).
- **Hoje:** (a) a consulta traz todos os eventos IATF/Monta/Palpação da fazenda desde o início da estação até hoje; passando de 1.000 linhas, o restante é descartado sem aviso e expostas/prenhas/taxa saem errados; (b) para estação antiga, o toque "Prenha" da estação **seguinte** (mesma vaca) conta como prenhez da estação anterior, então a taxa de uma estação encerrada muda sozinha com o tempo.
- **Na fazenda:** a taxa de prenhez da estação é o número que define descarte, compra de touro e bônus de equipe. Um rebanho de 400 matrizes passa de 1.000 eventos em uma estação (IATF + toque + ressincronização).
- **Correção:**
  1. `EstacaoMontaPanel.tsx`: buscar com `fetchAllRows` (`src/utils/supabasePaging`), ordenado por `data_evento, id`, com `.gte('data_evento', inicio)` **e** `.lte('data_evento', fim + 150 dias)`; trazer também `dias_gestacao` e `data_cobertura`.
  2. `indicadoresEstacao` (`src/utils/reproducao.ts`): para cada matriz, o toque válido é o **último toque conclusivo** com `data > data da última cobertura da janela` e `data <= min(fim + 150 dias, data da próxima cobertura posterior ao fim da estação − 1)`. Toque no mesmo dia da cobertura não conta.
  3. Acrescentar testes em `src/utils/reproducao.test.ts`: (i) vaca vazia em 2025 e prenha em 2026 → vazia na estação 2025; (ii) 1.500 eventos → todos contados.
  4. Médio prazo (ver REP-19): mover o cálculo para uma RPC `estacao_monta_indicadores(p_estacao_id)`.
- **Critério de aceite:** duas estações cadastradas; matriz com IATF + toque Vazia na primeira e IATF + toque Prenha na segunda → primeira estação mostra 0 prenhas / 1 vazia. Fazenda com mais de 1.000 eventos na janela → "Expostas" igual à contagem por SQL.
- **Esforço:** P — **Confiança:** confirmada no código

### REP-02 — Estação de monta não tem matrizes expostas, lotes nem touros: "vaca exposta" é deduzida do evento de cobertura

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** tabela viva `estacoes_monta` (nome, data_inicio, data_fim, meta_prenhez_pct, observacoes); `src/utils/reproducao.ts:397-444` (exposta = tem IATF/Monta na janela) e `326-370` (KPI geral: idem, janela de 365 dias); modelo de sistema "Monta Natural" (etapas do tipo `observacao`, não gera evento `Monta`).
- **Hoje:** só entra no denominador a matriz com um evento individual de IATF ou Monta. Vaca colocada com touro a campo, sem cobertura observada, não é "exposta". Protocolo do tipo Monta registra entrada/retirada do touro como observação, sem criar exposição. Não há relação touro:vaca, nem período de touro por lote.
- **Na fazenda:** em corte, a maior parte das fêmeas é exposta por lote (touro solto ou repasse após IATF) e a cobertura não é vista. Taxa de prenhez = prenhas ÷ **todas as fêmeas colocadas em reprodução na estação**. Sem a lista de expostas, a taxa fica inflada (só entra quem foi manejada) e não há como listar a "falhada" (exposta, sem prenhez) para descarte.
- **Correção:** migration `estacao_monta_exposicao.sql`:
  1. `estacao_monta_matrizes (id, tenant_id, estacao_id, animal_id, lote_id_na_entrada, categoria_na_entrada, data_entrada, data_saida, motivo_saida, UNIQUE(estacao_id, animal_id))`.
  2. `estacao_monta_touros (id, tenant_id, estacao_id, animal_id NULL, identificacao text, lote_id, data_entrada, data_saida)`.
  3. RPC `estacao_monta_incluir_lote(p_estacao_id, p_lote_id, p_data)`: inclui as fêmeas ATIVAS do lote com idade ≥ `idadeMinimaCoberturaMeses`, devolvendo quantas entraram e quantas foram recusadas (motivo, usando `fn_matrizes_inaptas_cobertura`). RPC para incluir/remover matriz individual e touro.
  4. `register_reproduction_event` e `executar_etapa_protocolo` (etapa de IA): ao gravar cobertura concluída dentro da janela de uma estação da fazenda, inserir a matriz em `estacao_monta_matrizes` se ainda não estiver (`ON CONFLICT DO NOTHING`).
  5. Regra dos indicadores: **expostas** = matrizes em `estacao_monta_matrizes` (menos as que saíram antes de 21 dias de exposição por venda/morte); **prenhas** = expostas com toque Prenha válido (regra de REP-01); **vazias/falhadas** = expostas com toque Vazia ou sem toque após `fim + 60 dias`; **relação touro:vaca** por lote = fêmeas expostas do lote ÷ touros do lote no período (alerta configurável, padrão 1:25 a 1:30 em `fazendas.configuracoes.pecuaria.relacaoTouroVaca`, sem cravar).
  6. `EstacaoMontaPanel.tsx`: abas "Matrizes" (incluir por lote/individual, remover com motivo) e "Touros"; cartões Expostas, Inseminadas, Prenhas (IATF / repasse), Falhadas, Touro:vaca; botão "Lista de descarte (falhadas)" exportável.
- **Critério de aceite:** estação com lote de 30 fêmeas incluído e 1 touro; 10 inseminadas, 8 prenhas por toque, mais 12 prenhas de repasse com idade gestacional → expostas 30, prenhas 20 (66,7%), falhadas 10; relação touro:vaca 1:30.
- **Esforço:** G — **Confiança:** confirmada no código

### REP-03 — Diagnóstico de gestação dentro do protocolo não registra idade gestacional nem método: previsão de parto errada em monta/repasse

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** `src/pages/Bovinocultura/components/ProtocolStepExecutor.tsx:78, 239-242, 266` (resultado só `Prenha`/`Vazia`); função viva `executar_etapa_protocolo` (cobertura = última IATF/Monta **do próprio protocolo**; sem ela `data_cobertura` e `data_parto_previsto` ficam nulos); `src/utils/reproducao.ts:160-166` (sem cobertura, a concepção é assumida na **data do toque**); `BatchReproModal.tsx:264-275` (toque em lote tem dias de gestação, mas não método).
- **Hoje:** no protocolo de monta natural (ou IATF com repasse de touro), a matriz diagnosticada prenha fica sem data de cobertura; a tela calcula a previsão como data do toque + gestação da raça, o que atrasa a previsão em 30 a 120 dias. Não há "Duvidosa/re-toque", método (palpação/ultrassom) nem sexagem.
- **Na fazenda:** a previsão de parto organiza maternidade, vacina pré-parto e desmama; o veterinário informa a idade da gestação no toque exatamente para isso, e é ela que separa prenhez de IATF de prenhez de repasse.
- **Correção:**
  1. `ProtocolStepExecutor.tsx`: na etapa de diagnóstico, por matriz: resultado (`Prenha`, `Vazia`, `Duvidosa`), **dias de gestação** (obrigatório para Prenha quando a matriz não tem IATF/Monta nos 150 dias anteriores; opcional caso tenha) e, no cabeçalho da etapa, método (Palpação retal / Ultrassonografia) e técnico. Atalhos "todas prenhas de IATF" e "idade padrão".
  2. Migration em `executar_etapa_protocolo`: `p_resultados` aceita `{ "<animal_id>": { "resultado": "...", "dias_gestacao": n, "metodo": "..." } }` (manter compatibilidade com o formato antigo em texto). Regra da cobertura: se `dias_gestacao` informado → `data_cobertura = p_data_realizada − dias_gestacao`; senão a última IATF/Monta concluída **do animal** (qualquer origem) nos 150 dias anteriores; gravar `dias_gestacao`, `metodo_diagnostico`, `data_parto_previsto = data_cobertura + fn_dias_gestacao(raca)`. `Duvidosa` não altera a fase e mantém a matriz no protocolo com alerta de re-toque. Validar `dias_gestacao` entre 25 e 300.
  3. `BatchReproModal.tsx`: adicionar método do diagnóstico no cabeçalho.
- **Critério de aceite:** protocolo de monta natural, toque no D120 com "Prenha, 75 dias" → `data_cobertura` = toque − 75 e previsão = cobertura + gestação da raça; a aba "Previsão de Partos" mostra a data correta e sem o selo de concepção estimada.
- **Esforço:** M — **Confiança:** confirmada no código (definição viva)

### REP-04 — Ressincronização não é executável: o motor não tem etapa condicionada ao resultado do diagnóstico

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** modelo de sistema "Ressincronização D22 (P4 + BE)" (`supabase/migrations/20261207105000_protocolos_corte_templates.sql:55-71`); função viva `executar_etapa_protocolo` (diagnóstico só grava `resultado_final`; a matriz prenha continua `ativo`; a etapa seguinte exige que **todos** os ativos sejam aplicados ou pulados; a etapa de IA não passa por `fn_matrizes_inaptas_cobertura`).
- **Hoje:** no D30 o modelo manda retirar o implante de todas e aplicar PGF2α + eCG + cipionato **só nas vazias**, e inseminar no D32 só as vazias. O motor: (a) não tem fármaco na etapa de diagnóstico (a aplicação fica só no texto, sem baixa, custo nem carência); (b) mantém as prenhas ativas, e o operador precisa "pular" uma a uma no D32; se marcar "todas aplicadas", o sistema grava uma IATF em matriz diagnosticada prenha dois dias antes, sem trava.
- **Na fazenda:** ressincronização é o padrão das fazendas que fazem 2 ou 3 IATF. PGF2α em fêmea prenha provoca aborto: o sistema precisa separar os grupos sozinho, não confiar na memória do operador.
- **Correção:** migration `protocolo_etapa_condicional.sql`:
  1. `ALTER TABLE protocolo_template_etapas ADD COLUMN publico text NOT NULL DEFAULT 'TODAS' CHECK (publico IN ('TODAS','VAZIAS','PRENHAS'));` e o mesmo em `protocolo_etapas`; `ADD COLUMN encerra_prenhas boolean NOT NULL DEFAULT false` (na etapa de diagnóstico).
  2. `executar_etapa_protocolo`: (a) em etapa de diagnóstico com `encerra_prenhas`, a matriz Prenha recebe `protocolo_animais.status = 'concluido'` (ampliar o CHECK de status), `motivo_saida = 'Prenha'`, e seus eventos/sanidades pendentes das etapas seguintes são cancelados; (b) etapa com `publico = 'VAZIAS'` considera ativos apenas os que têm `resultado_final = 'Vazia'` no último diagnóstico do protocolo; (c) permitir etapa de diagnóstico **com fármacos** aplicados só às vazias (tipo de ação novo `diagnostico_farmaco`, ou dividir o D30 em duas etapas: "D30 — Diagnóstico" e "D30 — Retirada + PGF + eCG (vazias)" com `publico = 'VAZIAS'`); (d) antes de gravar a IATF da etapa de IA, chamar `fn_matrizes_inaptas_mensagem(..., ARRAY['PRENHA'])` e recusar.
  3. Atualizar o modelo de sistema da ressincronização: D0 IA (TODAS) · D22 fármaco (TODAS) · D30 diagnóstico (`encerra_prenhas`) · D30 fármaco (VAZIAS) · D32 IA (VAZIAS) · D62 diagnóstico (VAZIAS).
  4. `TemplateForm.tsx` e `ProtocolForm.tsx`: seletor "Aplica-se a: todas / só vazias / só prenhas" por etapa; `ProtocolStepExecutor.tsx`: listar só o público da etapa e mostrar "N prenhas encerradas no diagnóstico".
- **Critério de aceite:** protocolo de ressincronização com 4 matrizes; D30 com 2 prenhas e 2 vazias → no D30-fármaco e no D32 aparecem só as 2 vazias; as prenhas ficam "Concluído — Prenha"; estoque baixa PGF/eCG de 2 doses.
- **Esforço:** G — **Confiança:** confirmada no código (definição viva)

### REP-05 — Não existe desmama: a matriz fica "Lactação" para sempre e o bezerro nunca é desmamado

- **Severidade:** P1
- **Tipo:** lacuna funcional
- **Onde:** `src/components/Forms/ReproductionForm.tsx:742-746` (tipos: IATF, Palpação, Parto, Monta, Secagem); função viva `recalcular_fase_reprodutiva` (Parto → `Lactação`, sem saída; Natimorto também → `Lactação`); `src/pages/Bovinocultura/AnimalDetail.tsx:360-378` (peso ajustado aos 205 dias é só um cálculo na ficha do bezerro, a partir de pesagem comum).
- **Hoje:** não há evento, data nem peso de desmama. A fase da matriz parida nunca volta a "solteira/vazia". "Secagem" (conceito de leite) é oferecida num sistema de corte. Vaca com natimorto fica como lactante.
- **Na fazenda:** desmama é o fechamento do ciclo da cria: define o lote de recria, libera a vaca para recuperar condição, e é a base de taxa de desmama e kg de bezerro por vaca exposta (o indicador que resume a cria).
- **Correção:** migration `reproducao_desmama.sql`:
  1. `ALTER TABLE animais ADD COLUMN data_desmama date, ADD COLUMN peso_desmama numeric, ADD COLUMN peso_ajustado_205 numeric;`
  2. RPC `registrar_desmama(p_tenant_id, p_fazenda_id, p_data, p_itens jsonb [{animal_id, peso}], p_lote_destino_id uuid NULL)`: valida que o animal é cria (tem `mae_brinco` ou `data_nascimento`), idade na data entre 90 e 365 dias (fora disso exige confirmação `forcar`), grava pesagem na data (se não houver), `data_desmama`, `peso_desmama`, `peso_ajustado_205 = ((peso − peso_nascimento) ÷ idade_dias) × 205 + peso_nascimento` (peso ao nascer do animal; se ausente, 30 kg, marcando "estimado"), muda categoria `Bezerro/Bezerra` → `Desmamado/Desmamada` (ou a categoria de recria usada em `src/constants/livestock.ts`), move para o lote destino (via rotina de movimentação existente) e cria evento `Desmama` em `eventos_reprodutivos` da **mãe** (localizada por `mae_brinco` no tenant), com `id_cria` e peso.
  3. `recalcular_fase_reprodutiva`: ordem de decisão passa a incluir `Desmama` → `Vazia` (solteira) quando não há toque Prenha posterior; Parto com resultado `Natimorto` → `Vazia`. Parto com cria viva continua `Lactação`.
  4. Front: tipo "Desmama" no `ReproductionForm` (escolhe a matriz e a(s) cria(s)) e, principalmente, ação "Desmamar lote" em `BatchReproModal`/Pesagem em lote (lista os bezerros do lote com campo de peso, calcula o ajustado e mostra a mãe). Esconder "Secagem" quando a aptidão da fazenda é corte (`aptidao_id`), mantendo para leite.
- **Critério de aceite:** parto com bezerro de 32 kg; 200 dias depois, desmamar com 190 kg → bezerro com `peso_ajustado_205` = ((190 − 32) ÷ 200) × 205 + 32 = 193,95 kg, categoria de desmamado e novo lote; mãe passa a "Vazia" e ganha evento Desmama.
- **Esforço:** G — **Confiança:** confirmada no código (definição viva)

### REP-06 — Faltam os indicadores que resumem a cria (natalidade, desmama, kg desmamado por vaca exposta, idade ao primeiro parto, concepção, serviço, perdas)

- **Severidade:** P1
- **Tipo:** lacuna funcional
- **Onde:** `src/hooks/report-handlers/bovinocultura.ts:2477-2570` (KPIs: taxa de prenhez, partos 30 d, total de prenhas, IEP); `src/utils/reproducao.ts`.
- **Hoje:** só prenhez (com o problema de denominador de REP-02) e intervalo entre partos.
- **Na fazenda:** o produtor de cria é avaliado por bezerro desmamado por vaca exposta. Sem esses números o módulo não substitui a planilha do consultor.
- **Correção:** RPC `reproducao_indicadores(p_tenant_id, p_fazenda_id, p_estacao_id)` (depende de REP-02 e REP-05), todas por estação, com numerador e denominador devolvidos:
  - **Taxa de serviço** = matrizes com ao menos uma IA/IATF na estação ÷ expostas.
  - **Taxa de concepção** = prenhezes atribuídas a IA/IATF ÷ inseminações realizadas (por serviço: 1ª IATF, 2ª IATF...). Atribuição: ver REP-20.
  - **Taxa de prenhez** = prenhas ÷ expostas.
  - **Perda gestacional** = (prenhas no diagnóstico − partos − ainda em gestação) ÷ prenhas no diagnóstico; abortos registrados à parte.
  - **Taxa de natalidade** = bezerros nascidos vivos ÷ expostas.
  - **Mortalidade até a desmama** = crias da estação baixadas por morte antes de `data_desmama` ÷ nascidos vivos.
  - **Taxa de desmama** = bezerros desmamados ÷ expostas.
  - **Kg de bezerro desmamado por vaca exposta** = Σ `peso_desmama` ÷ expostas (mostrar também com `peso_ajustado_205`).
  - **Intervalo entre partos** (já existe) e **Idade ao primeiro parto** = (data do 1º parto − `data_nascimento`) em meses, só matrizes com nascimento informado; mediana e média.
  - Quebras: por categoria (novilha, primípara, multípara), por lote, por touro/partida e por inseminador.
  Front: aba "Indicadores" na Reprodução com a estação escolhida, meta ao lado (`meta_prenhez_pct` já existe; acrescentar metas de desmama) e exportação.
- **Critério de aceite:** estação com 30 expostas, 24 prenhas, 22 partos (21 vivos), 20 desmamados somando 3.800 kg → prenhez 80%, natalidade 70%, desmama 66,7%, 126,7 kg por vaca exposta.
- **Esforço:** G — **Confiança:** confirmada no código

### REP-07 — Bezerro gerado no parto: gemelar cria um só, raça copia a da mãe, sem pesagem de nascimento, e parto em lote não cria bezerro

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** função viva `reproducao_criar_bezerro` (um `id_cria`; `raca = v_mae.raca`; grava `peso_inicial`/`peso_atual` sem linha em `pesagens`); `register_reproduction_event` (cria só com `criar_bezerro` e `id_cria`); `src/pages/Bovinocultura/components/BatchReproModal.tsx:276-286` (parto em lote sem `id_cria`); `rpc_delete_reproduction_event` (bezerro já pesado fica órfão do parto, sem aviso).
- **Hoje:** parto gemelar cadastra uma cria; bezerro de vaca Nelore com touro Angus nasce "Nelore"; o peso ao nascer não vira pesagem (o GMD da cria começa sem ponto inicial); partos lançados em lote não geram bezerro algum; sem brinco informado, o parto fica sem cria no rebanho.
- **Na fazenda:** o nascimento é a entrada mais importante do inventário da cria. Raça errada distorce gestação por raça, meta de abate e seleção; bezerro não cadastrado some do estoque de animais e do limite do plano.
- **Correção:** migration `parto_crias.sql`:
  1. `register_reproduction_event` aceita `crias` (array de `{brinco, sexo, peso_nascimento, vivo}`); manter `id_cria`/`sexo_cria`/`peso_nascimento` como atalho de cria única. Para `numero_fetos`/gemelar, criar uma linha por cria viva.
  2. Brinco provisório: se a cria viva vier sem brinco, gerar `BZ-<brinco da mãe>-<AA>` (+ sufixo `-2` no gemelar), marcando `brinco_provisorio = true` para troca na marcação.
  3. Raça da cria: pai = touro da cobertura que originou a gestação (regra de REP-20). Se o pai é animal cadastrado com raça diferente da mãe → `raca = 'Cruzado (corte)'` e gravar `composicao_racial` texto `½ <raça pai> × ½ <raça mãe>`; se o pai só tem nome (sêmen), usar a raça informada na partida (REP-12) ou deixar a da mãe marcando `raca_a_confirmar`.
  4. Inserir a pesagem de nascimento em `pesagens` (data do parto, observação "Peso ao nascer") quando houver peso.
  5. `rpc_delete_reproduction_event`: se a cria não puder ser removida (já pesada/movimentada), devolver aviso no retorno (`jsonb`) e a tela mostra "O bezerro #X continua no rebanho; ajuste-o no cadastro".
  6. `BatchReproModal.tsx` (Parto): colunas por matriz para sexo, peso e brinco da cria (opcional, com provisório automático) e "nasceu morto".
- **Critério de aceite:** parto gemelar com duas crias → dois animais com mãe/pai, cada um com pesagem de nascimento; parto em lote de 3 matrizes → 3 bezerros com brinco provisório; cria de mãe Nelore e touro Angus cadastrado → raça "Cruzado (corte)".
- **Esforço:** M — **Confiança:** confirmada no código (definição viva)

### REP-08 — Parto não promove a categoria da matriz (novilha continua novilha) nem conta partos

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** função viva `register_reproduction_event` (só chama `recalcular_fase_reprodutiva`, que mexe em `fase_atual`); nenhuma rotina de categoria por evento reprodutivo nas migrations.
- **Hoje:** depois do primeiro parto a fêmea segue com `categoria = 'Novilha'`. `fase_atual` mistura fase produtiva (padrão `RECRIA`) com situação reprodutiva: matriz sem diagnóstico aparece como "RECRIA".
- **Na fazenda:** primípara é a categoria de pior reconcepção e recebe manejo e protocolo próprios (mais eCG, lote separado). Categoria errada distorce inventário por categoria e os filtros do calendário sanitário.
- **Correção:** migration:
  1. `ALTER TABLE animais ADD COLUMN situacao_reprodutiva text, ADD COLUMN numero_partos int NOT NULL DEFAULT 0, ADD COLUMN data_ultimo_parto date;` — `situacao_reprodutiva` em (`NAO_EXPOSTA`, `EM_PROTOCOLO`, `COBERTA`, `PRENHA`, `PARIDA`, `VAZIA`, `DESCARTE`).
  2. `recalcular_fase_reprodutiva` passa a calcular: `numero_partos` (partos com resultado ≠ Aborto), `data_ultimo_parto`, `situacao_reprodutiva` (último evento: cobertura sem toque → `COBERTA`; em protocolo ativo → `EM_PROTOCOLO`; demais como hoje) e a categoria: `numero_partos = 1` e categoria atual Novilha → `Vaca` com `ordem_parto = 'Primípara'`; `>= 2` → `Multípara` (usar os nomes de categoria de `src/constants/livestock.ts`; não criar nome novo sem conferir a lista). Manter `fase_atual` como está para não quebrar telas, mas parar de gravar nela os valores reprodutivos numa segunda etapa.
  3. Backfill pelas contagens de parto existentes.
- **Critério de aceite:** novilha com primeiro parto → categoria Vaca, 1 parto, situação PARIDA; excluir o parto → volta a Novilha, 0 partos.
- **Esforço:** M — **Confiança:** confirmada no código (definição viva)

### REP-09 — Limite de animais do plano pode impedir o registro de um nascimento

- **Severidade:** P2
- **Tipo:** SaaS
- **Onde:** função viva `enforce_tenant_animal_limit` (gatilho de INSERT em `animais`); `reproducao_criar_bezerro` insere dentro da transação do parto.
- **Hoje:** tenant no limite do plano recebe "Limite de N animais no rebanho atingido" ao lançar um parto com cria, e o parto inteiro não é gravado.
- **Na fazenda:** nascimento é fato biológico; o sistema não pode recusar o registro na estação de parição. O limite deve cobrar, não apagar o evento.
- **Correção:** em `enforce_tenant_animal_limit`, quando `NEW.origem = 'Nascimento na fazenda'`: não bloquear; gravar aviso em tabela de alertas do tenant (`tenant_avisos`: tipo `LIMITE_ANIMAIS`, quantidade excedente) e seguir. O bloqueio continua para compra e cadastro manual. Mostrar faixa "Você passou do limite do plano em X animais (nascimentos)" no Shell da Bovinocultura, com link para add-on.
- **Critério de aceite:** tenant de teste no limite: parto com cria é gravado e aparece o aviso; cadastro manual de animal continua recusado.
- **Esforço:** P — **Confiança:** confirmada no código (definição viva); decisão comercial do dono

### REP-10 — `register_reproduction_events_batch` existe no banco e não está em nenhuma migration

- **Severidade:** P1
- **Tipo:** SaaS
- **Onde:** `src/pages/Bovinocultura/ReproductionManagement.tsx:388-391` (chamada); busca em `supabase/migrations/*.sql` por `register_reproduction_events_batch` devolve zero arquivos; a função existe no banco vivo (32 linhas, `SECURITY INVOKER`).
- **Hoje:** o lançamento em lote depende de uma função que só existe no banco atual. Um ambiente novo (homologação, restauração, novo projeto para cliente dedicado) montado a partir das migrations não terá a função e o botão "Lançar em lote" quebra.
- **Na fazenda / no negócio:** SaaS precisa reconstruir o banco de forma reprodutível; isso também é pré-requisito de teste automatizado.
- **Correção:** criar `supabase/migrations/<data>_reproducao_lote_versiona_funcao.sql` com a definição viva (copiar de `pg_get_functiondef`), `REVOKE ALL ... FROM PUBLIC, anon; GRANT EXECUTE ... TO authenticated;`. Aproveitar para rodar uma varredura geral: listar funções de `public` cujo nome não aparece em nenhum arquivo de `supabase/migrations` e versionar as que faltarem (script de conferência em `scripts/`).
- **Critério de aceite:** `grep -l register_reproduction_events_batch supabase/migrations/*.sql` devolve o arquivo; o script de conferência lista zero funções órfãs do bloco.
- **Esforço:** P — **Confiança:** confirmada no código

### REP-11 — Só existem dois tipos de cobertura (IATF e Monta); faltam IA convencional e TE/FIV

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** `src/components/Forms/ReproductionForm.tsx:742-746`; função viva `register_reproduction_event` (`v_tipo IN ('IATF','Monta')`); `ReproductionManagement.tsx:309-313` (na IATF, `resultado` guarda o **nome do protocolo**).
- **Hoje:** IA por observação de cio é lançada como "IATF"; transferência de embrião e FIV não têm onde entrar (doadora, receptora, embrião, laboratório). O campo `resultado` da cobertura é reaproveitado para o nome do protocolo.
- **Na fazenda:** rebanho de seleção e cria comercial de ponta usam TE/FIV com receptoras; a genealogia do bezerro é a da doadora, não a da receptora que pariu.
- **Correção:** migration:
  1. `ALTER TABLE eventos_reprodutivos ADD COLUMN metodo_cobertura text CHECK (metodo_cobertura IN ('MONTA_NATURAL','MONTA_CONTROLADA','IA','IATF','TE','FIV')), ADD COLUMN doadora_brinco text, ADD COLUMN embriao_identificacao text, ADD COLUMN protocolo_nome text;` Backfill: `IATF` → `IATF` (com `protocolo_nome = resultado` e `resultado = NULL`), `Monta` → `MONTA_NATURAL`.
  2. `register_reproduction_event`: tratar como cobertura qualquer evento com `metodo_cobertura` preenchido; em TE/FIV, `reproducao_criar_bezerro` usa `mae_brinco = doadora_brinco`, grava `receptora_brinco` (nova coluna em `animais`) e `tipo_concepcao = 'TE'/'FIV'`.
  3. Front: no formulário, "Cobertura" com o método como subcampo; campos de doadora/embrião só em TE/FIV; filtros e exportação usando o método.
- **Critério de aceite:** lançar TE na receptora R1 com doadora D1 e touro T1; parto → bezerro com mãe D1, receptora R1, pai T1; a taxa de concepção separa IATF de TE.
- **Esforço:** M — **Confiança:** confirmada no código

### REP-12 — Touro e sêmen são texto livre: sem estoque de doses, sem exame andrológico, sem resultado por touro/partida/inseminador

- **Severidade:** P2
- **Tipo:** integração
- **Onde:** `eventos_reprodutivos.touro`, `partida_semen`, `tecnico` (texto); `ReproductionForm.tsx:286-311, 953-967` (lista de sugestão com touros da fazenda, aceita qualquer texto); função viva `executar_etapa_protocolo` (etapa de IA grava touro/partida/inseminador e **não** baixa estoque).
- **Hoje:** a dose de sêmen e o material de IA não saem do estoque nem entram no custo da matriz/lote; não existe registro de exame andrológico; não há relatório de concepção por touro, partida ou inseminador, embora os três campos sejam gravados.
- **Na fazenda:** sêmen é o insumo mais caro da IATF; concepção por touro, partida e inseminador é a primeira análise que o técnico faz depois do diagnóstico; touro de repasse sem andrológico aprovado é a causa mais comum de estação ruim.
- **Correção:**
  1. Sêmen como produto do estoque (categoria "Sêmen", unidade `dose`, lote = partida). Na etapa de IA (`ProtocolStepExecutor`) e na cobertura por IA/IATF do `ReproductionForm`: seletor "Sêmen (estoque)" + depósito (botijão) + lote/partida; `executar_etapa_protocolo`/`register_reproduction_event` geram SAÍDA de 1 dose por matriz inseminada, com `lote = partida`, e somam o custo em `eventos_reprodutivos.custo`. Manter o campo de texto para sêmen não controlado.
  2. `ALTER TABLE eventos_reprodutivos ADD COLUMN touro_animal_id uuid, ADD COLUMN semen_produto_id uuid;` preencher quando o touro escolhido é animal cadastrado.
  3. Exame andrológico: tabela `exames_andrologicos (id, tenant_id, fazenda_id, animal_id, data, resultado CHECK IN ('APTO','APTO_COM_RESTRICAO','INAPTO'), circunferencia_escrotal_cm, motilidade_pct, vigor, defeitos_totais_pct, veterinario, validade_ate, observacao)`. Ao incluir touro numa estação (REP-02), avisar se não há exame `APTO` válido (validade configurável, padrão 12 meses, em `configuracoes.pecuaria`).
  4. RPC `reproducao_concepcao_por(p_dimensao IN ('touro','partida','inseminador','protocolo'), p_estacao_id)`: inseminações, prenhezes atribuídas, taxa.
- **Critério de aceite:** IATF de 10 matrizes com sêmen do estoque (partida P1) → saída de 10 doses do lote P1 e custo no evento; relatório por touro mostra 10 inseminações e, após o toque, a taxa.
- **Esforço:** G — **Confiança:** confirmada no código (definição viva)

### REP-13 — Prazos reprodutivos cravados no código e diferentes entre telas e servidor

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** `src/pages/Bovinocultura/components/BatchReproModal.tsx:44` (pós-parto 45); `src/components/Forms/ReproductionForm.tsx:511` (45), `519` (18), `530` (28), `469` (30); `src/pages/Bovinocultura/ReproductionManagement.tsx:545, 582` (30 e 45–60); `src/utils/reproducao.ts:221, 242, 258, 313, 315` (15, 30–120, 21/60, 30, 365); servidor: `fn_matrizes_inaptas_cobertura` usa `diasMinimosPosParto` configurável (padrão **30**); `fn_dias_gestacao` e `fn_pecuaria_parametro` leem a configuração da **fazenda mais antiga** do tenant.
- **Hoje:** o lote em massa desmarca a vaca parida há 40 dias (regra de 45), o servidor aceita (regra de 30); os alertas usam limites fixos; ECC só aceita inteiros de 1 a 5.
- **Na fazenda:** período de espera voluntário, dia mínimo do diagnóstico (ultrassom ~28–30 d, palpação ~45–60 d) e limites de alerta variam por sistema e por veterinário; têm de ser um parâmetro só, usado em toda parte.
- **Correção:**
  1. Acrescentar em `useParametrosPecuaria`/`BovinoculturaSettingsTab.tsx` (e ler no servidor via `fn_pecuaria_parametro`): `diasMinimosPosParto` (já existe), `diasMinDiagnosticoUltrassom` (28), `diasMinDiagnosticoPalpacao` (45), `diasAlertaDiagnosticoPendente` (30), `diasAlertaVaziaSemCobertura` (21), `diasAlertaPartoProximo` (15), `escalaEcc` (`1-5` com passo 0,25 ou `1-9`).
  2. Substituir todas as constantes listadas pelos parâmetros (passar como argumento em `analisarCiclo`, `taxaPrenhezSobreExpostas`, `indicadoresEstacao`).
  3. Servidor: em `register_reproduction_event`, recusar toque Prenha concluído com menos dias desde a cobertura que o mínimo do método informado (mensagem com o parâmetro); permitir `forcar` com permissão `approve`.
  4. `fn_pecuaria_parametro` e `fn_dias_gestacao`: aceitar `p_fazenda_id` opcional e, quando informado, ler a configuração daquela fazenda.
  5. ECC: seletor com meio ponto (ou escala escolhida) no `ReproductionForm` e no lote em massa.
- **Critério de aceite:** configurar pós-parto = 40 → o lote em massa, o formulário e o servidor usam 40 e mostram o mesmo número na mensagem.
- **Esforço:** M — **Confiança:** confirmada no código

### REP-14 — Lançar reprodução com "todas as fazendas" grava evento e protocolo sem fazenda

- **Severidade:** P2
- **Tipo:** defeito
- **Onde:** `src/pages/Bovinocultura/ReproductionManagement.tsx:99` (`canCreate` lido e não usado), `246-253`; `src/pages/Bovinocultura/ProtocolForm.tsx:286-304` (busca individual só por tenant) e `376-381` (`p_farm_id: activeFarmId`); funções vivas `register_reproduction_event` (`v_fazenda` nulo é aceito) e `iniciar_protocolo_reprodutivo` (`p_farm_id` nulo é aceito).
- **Hoje:** em modo global, o evento é gravado com `fazenda_id` nulo e deixa de aparecer quando uma fazenda é selecionada (a lista filtra por fazenda); o protocolo pode misturar matrizes de fazendas diferentes e nasce sem fazenda (a etapa de fármaco falha depois com "O protocolo não tem fazenda definida").
- **Na fazenda:** evento "sumido" é pior que erro: o usuário relança e duplica.
- **Correção:** servidor: em `register_reproduction_event`, quando `v_fazenda` vier nulo, usar `animais.fazenda_id` do animal; em `iniciar_protocolo_reprodutivo`, exigir que todas as matrizes sejam da mesma fazenda e usar essa fazenda quando `p_farm_id` for nulo. Front: usar `canCreate` para desabilitar NOVO EVENTO / LANÇAR EM LOTE / NOVO PROTOCOLO em modo global com a dica "Selecione uma fazenda"; aplicar `applyFarmFilter` na busca individual do `ProtocolForm`. Backfill: `UPDATE eventos_reprodutivos e SET fazenda_id = a.fazenda_id FROM animais a WHERE e.animal_id = a.id AND e.fazenda_id IS NULL`.
- **Critério de aceite:** em modo global os botões ficam desabilitados; chamada direta da RPC sem fazenda grava o evento com a fazenda do animal.
- **Esforço:** P — **Confiança:** confirmada no código (falta ver ao vivo o modo global)

### REP-15 — Protocolo em andamento não aceita correção: sem desfazer etapa, sem incluir/retirar matriz, cancelamento sem motivo

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** `src/pages/Bovinocultura/ProtocolDetail.tsx` (só "Registrar etapa"); `ProtocolManagement.tsx:395-399` (`p_motivo: null`); função viva `executar_etapa_protocolo` (etapa `realizada` não volta).
- **Hoje:** etapa registrada com data, produto ou lista de animais errada não tem como ser desfeita (os manejos sanitários podem ser excluídos um a um na Sanidade, mas a etapa segue "realizada"); não dá para incluir a vaca esquecida nem retirar a que morreu sem executar etapa; o motivo do cancelamento nunca é perguntado, embora a RPC aceite.
- **Na fazenda:** erro de digitação no D0 de 200 vacas hoje obriga a cancelar o protocolo inteiro e recomeçar.
- **Correção:**
  1. RPC `desfazer_etapa_protocolo(p_etapa_id, p_motivo)`: só a **última** etapa realizada; exige permissão `delete`; estorna os manejos da etapa (reusar a lógica de `rpc_delete_health_event` para as linhas com `[ETAPA:<id>]`), volta os eventos da etapa para `pending` (ou remove os criados na execução), limpa `resultado_final` se era diagnóstico, reativa matrizes excluídas naquela etapa, recalcula fase, e volta a etapa e o protocolo para `pendente`/`ativo`. Registrar em auditoria.
  2. RPC `protocolo_incluir_matriz` (só antes da primeira etapa obrigatória ser realizada; passa por `fn_matrizes_inaptas_mensagem`) e `protocolo_retirar_matriz(p_motivo)`.
  3. `ProtocolDetail.tsx`: botões "Desfazer última etapa", "Incluir matriz", "Retirar" por linha; `ProtocolManagement.tsx`: pedir motivo no cancelamento (campo obrigatório no diálogo) e enviá-lo.
- **Critério de aceite:** executar o D0 com fármaco, desfazer → estoque estornado, etapa pendente, sem evento concluído; cancelar pedindo motivo → `motivo_cancelamento` gravado.
- **Esforço:** M — **Confiança:** confirmada no código (definição viva)

### REP-16 — Coerência do parto não é validada no servidor

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** função viva `register_reproduction_event` (para `Parto` só valida peso ao nascer e fêmea viva); `ReproductionForm.tsx:536-538` (apenas aviso quando a matriz não consta como Prenha).
- **Hoje:** aceita parto sem gestação registrada, parto a 60 dias da cobertura como "Normal", dois partos da mesma matriz com 100 dias de intervalo, e parto com data anterior à cobertura que o originou.
- **Na fazenda:** esses lançamentos contaminam IEP, natalidade e previsão; quase sempre são erro de brinco.
- **Correção:** em `register_reproduction_event`, para `Parto` novo e concluído:
  1. Se existe parto anterior (não aborto) a menos de 270 dias → recusar ("Intervalo de X dias desde o último parto: confira o brinco"), salvo `forcar = true` com permissão `approve`.
  2. Se há cobertura conhecida da gestação em curso e `data_evento − data_cobertura < 240` dias e resultado ∈ (Normal, Distocia) → recusar pedindo classificar como Aborto ou parto prematuro (novo valor `Prematuro`), ou corrigir a data.
  3. Se não há toque Prenha nem cobertura nos 310 dias anteriores → aceitar só com `confirmar_sem_gestacao = true` (o formulário pergunta "Esta matriz não tem cobertura nem diagnóstico registrados. Lançar o parto mesmo assim?").
  O `BatchReproModal` mostra as recusas por matriz antes de enviar (reusar uma RPC de pré-checagem `reproducao_prechecar_lote`).
- **Critério de aceite:** lançar segundo parto 120 dias depois do primeiro → recusado com a mensagem; parto 200 dias após IATF marcado como Normal → recusado; como Aborto → aceito.
- **Esforço:** M — **Confiança:** confirmada no código (definição viva)

### REP-17 — Alertas reprodutivos são só leitura e ignoram a estação de monta

- **Severidade:** P2
- **Tipo:** usabilidade
- **Onde:** `src/pages/Bovinocultura/components/ReproductionAlerts.tsx:38-95` (4 itens por tipo, "e mais N", sem clique); `src/utils/reproducao.ts:207-269` (alerta "sem recobertura" independe de haver estação em andamento); não há lista de descarte.
- **Hoje:** o painel mostra até 4 brincos por tipo, sem abrir a lista completa, sem filtrar a tabela e sem ação (lançar toque, parto). Fora da estação, toda vaca parida há mais de 60 dias vira alerta.
- **Na fazenda:** alerta bom vira lista de trabalho do dia ("tocar estas 37", "apartar estas 12 para maternidade"). Em sistema com estação definida, vaca não coberta fora da estação não é pendência.
- **Correção:** cada grupo vira botão que abre um painel lateral com a lista completa (brinco, lote, pasto, dias), exportável e com ações em massa: "Lançar toque em lote" (abre `BatchReproModal` já com essas matrizes), "Lançar parto". `analisarCiclo` recebe as estações da fazenda: `SEM_RECOBERTURA` só é gerado quando há estação `EM_ANDAMENTO` (ou quando a fazenda não usa estação). Novo grupo "Falhadas da estação" (REP-02) como lista de descarte. Publicar a contagem no sino/dashboard do módulo.
- **Critério de aceite:** clicar em "Diagnóstico pendente (12)" abre as 12; "Lançar toque em lote" abre o modal com as 12 marcadas; sem estação em andamento não há "sem recobertura".
- **Esforço:** M — **Confiança:** confirmada no código

### REP-18 — Parâmetros de aptidão à cobertura não cobrem a monta natural nem a etapa de IA do protocolo

- **Severidade:** P3
- **Tipo:** regra de negócio
- **Onde:** função viva `register_reproduction_event` (Monta: só regra `PRENHA`; IATF: `PRENHA`, `POS_PARTO`, `IDADE`, `PESO`); `executar_etapa_protocolo` (etapa de IA sem checagem).
- **Hoje:** novilha de 9 meses aceita "Monta"; a matriz que emprenhou entre o início do protocolo e a IA não é barrada na execução.
- **Na fazenda:** cobertura precoce de novilha leve é causa de distocia e de primípara que não reconcebe.
- **Correção:** aplicar `IDADE` e `PESO` também na Monta (como aviso que exige confirmação, não bloqueio: touro a campo cobre sem pedir licença) e a regra `PRENHA` na etapa de IA (bloqueio, já previsto em REP-04).
- **Critério de aceite:** monta em novilha abaixo da idade mínima → o formulário pede confirmação com o motivo; etapa de IA em matriz com toque Prenha → recusada.
- **Esforço:** P — **Confiança:** confirmada no código (definição viva)

### REP-19 — Tela de Reprodução carrega todo o histórico e calcula no navegador

- **Severidade:** P2
- **Tipo:** SaaS
- **Onde:** `src/hooks/report-handlers/bovinocultura.ts:2360-2389` (`fetchAllRows` de `eventos_reprodutivos` a cada carga/página); `src/pages/Bovinocultura/ProtocolManagement.tsx:162-184` (todos os protocolos com etapas e animais embutidos).
- **Hoje:** cada troca de página, filtro ou aba relê todos os eventos do tenant/fazenda e recalcula ciclo, KPIs e alertas em JavaScript. Em fazenda com 5.000 matrizes e 5 anos de histórico são dezenas de milhares de linhas por clique.
- **Na fazenda / no negócio:** vai ficar lento justamente no cliente grande; e regra de indicador no navegador não serve para relatório, API nem aplicativo.
- **Correção:** RPC `reproducao_painel(p_tenant_id, p_fazenda_id)` (SQL) que devolve gestações ativas (com previsão), contagens dos KPIs e alertas; a lista continua paginada no servidor. Os cálculos de `analisarCiclo` passam a existir em SQL (visão `vw_gestacoes` com a mesma regra: concepção = `data_cobertura` → toque − dias → última cobertura em 330 dias). Manter `src/utils/reproducao.ts` só para o formulário. Cache de 60 s no React Query para o painel. Em `ProtocolManagement`, paginar no servidor e trazer contagens agregadas em vez de `protocolo_animais` inteiro.
- **Critério de aceite:** com 20.000 eventos de teste, a troca de página faz 2 requisições (lista + painel em cache) e responde em menos de 1 s.
- **Esforço:** G — **Confiança:** confirmada no código

### REP-20 — Prenhez atribuída à última cobertura: IATF e repasse se misturam; "taxa de concepção" dos protocolos usa diagnosticadas

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** `src/utils/reproducao.ts:428-470` (grupo IATF/Monta pela **última** cobertura da janela); `src/pages/Bovinocultura/ProtocolManagement.tsx:330-339` ("Taxa Concepção Média" = prenhas ÷ diagnosticadas); função viva `reproducao_criar_bezerro` (pai = touro da última cobertura antes do parto).
- **Hoje:** vaca inseminada e depois colocada com touro de repasse (com evento Monta) tem a prenhez creditada ao repasse, mesmo que a idade gestacional indique a IATF; o pai do bezerro segue a mesma regra. Nos protocolos, o denominador são as diagnosticadas, não as inseminadas (quem saiu antes do toque some).
- **Na fazenda:** separar prenhez de IATF de prenhez de touro é o que mede o protocolo e o inseminador, e define a paternidade (valor do bezerro de IA).
- **Correção:** regra única de atribuição (função SQL `fn_cobertura_da_gestacao(p_animal_id, p_data_toque, p_dias_gestacao)` e equivalente em `src/utils/reproducao.ts`): data estimada da concepção = `data_toque − dias_gestacao`; a gestação pertence à cobertura do animal com menor diferença absoluta para essa data, dentro de ±10 dias (IA/IATF) ou ±15 dias (monta); sem `dias_gestacao`, vale a última cobertura anterior ao toque com ao menos o mínimo de dias do método; sem cobertura na tolerância → "repasse/monta não observada". Usar em: `indicadoresEstacao`, RPC de indicadores (REP-06), `reproducao_criar_bezerro` (pai e `tipo_concepcao`). Protocolos: "Taxa de concepção" = prenhezes atribuídas à IA do protocolo ÷ matrizes inseminadas na etapa de IA.
- **Critério de aceite:** IATF em 01/11, monta em 20/11, toque em 10/01 com 70 dias → prenhez e paternidade da IATF; com 50 dias → do touro de repasse.
- **Esforço:** M — **Confiança:** confirmada no código

### REP-21 — Modelos de sistema: protocolos de rebanho leiteiro, "J-Synch" com etapas que não correspondem ao protocolo, e sobras de interface

- **Severidade:** P3
- **Tipo:** regra de negócio
- **Onde:** tabela viva `protocolo_templates` (sistema): Ovsynch, Presynch-Ovsynch, CO-Synch 72h, J-Synch (D0 GnRH · D7 PGF2α + remoção · D9 cipionato · D11 IA), Monta Natural, Protocolo Livre, 3 de corte; `ProtocolFilterModal.tsx:35` (status "Rascunho" que nunca é gravado); função viva `executar_etapa_protocolo` (cria evento `Protocolo` por matriz em toda etapa que não é IA nem diagnóstico).
- **Hoje:** metade dos modelos de sistema é de manejo de leite; o "J-Synch" cadastrado não segue o protocolo conhecido por esse nome (base estradiol + progesterona com proestro prolongado e IATF às 72 h); o filtro oferece um status inexistente; cada etapa de fármaco gera N eventos "Protocolo" na lista de eventos.
- **Na fazenda:** modelo de sistema é recomendação técnica com a marca do produto; precisa ser revisado por responsável técnico. Os eventos "Protocolo" enchem a lista sem informar nada que a Sanidade já não mostre.
- **Correção:** (1) revisão dos modelos de sistema por médico-veterinário responsável (não alterar dose por conta própria): marcar os de leite com `aptidao = 'LEITE'` (nova coluna em `protocolo_templates`) e mostrar só os da aptidão da fazenda; corrigir ou retirar o "J-Synch"; (2) remover "Rascunho" do filtro; (3) em `executar_etapa_protocolo`, não criar evento `Protocolo` para etapa de fármaco (a sanidade já registra) e, para `observacao`, criar um único registro por etapa em `protocolo_etapas.notas`; (4) ocultar `tipo_evento = 'Protocolo'` da lista padrão.
- **Critério de aceite:** fazenda de corte vê só os modelos de corte + Monta Natural + Livre; executar etapa de fármaco não cria linha na aba de eventos.
- **Esforço:** P — **Confiança:** confirmada no código (conteúdo técnico do J-Synch: revisar com o responsável técnico)

### REP-22 — Lançamento em lote: teto de 500 sem divisão, sem leitura de brinco, sem ECC

- **Severidade:** P3
- **Tipo:** usabilidade
- **Onde:** função viva `register_reproduction_events_batch` (máximo 500); `src/pages/Bovinocultura/components/BatchReproModal.tsx:147-215` (só por lote, lista inteira) e `232-306`.
- **Hoje:** lote com mais de 500 fêmeas é recusado inteiro; o toque em lote é uma tabela para marcar linha a linha, sem campo de leitura do brinco para pular direto à matriz; não registra ECC, que é coletado justamente no toque e na IATF.
- **Na fazenda:** no toque o veterinário grita "prenha, 60 dias, escore 3" animal a animal, na ordem em que entram no tronco, não na ordem da tela.
- **Correção:** (1) dividir no front em blocos de 500 dentro de uma RPC única `..._batch_v2` que aceite até 5.000 (uma transação); (2) campo "Ler brinco" com foco permanente que localiza a linha, marca e posiciona o cursor em resultado → dias → ECC, com Enter avançando (mesma mecânica de SAN-21); (3) coluna ECC opcional; (4) contador "tocadas X de Y" e destaque das não lidas ao finalizar.
- **Critério de aceite:** lote de 600 fêmeas é gravado; digitar um brinco + Enter leva à linha certa.
- **Esforço:** M — **Confiança:** confirmada no código

### REP-23 — Ficha do animal não tem a vida reprodutiva da matriz nem a progênie do touro

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** `src/pages/Bovinocultura/AnimalDetail.tsx:222-232` (eventos reprodutivos usados só para custo e linha do tempo), `1745-1749` (pai e mãe em texto).
- **Hoje:** na ficha de uma vaca não há resumo de partos, crias (com link), intervalo entre partos, dias em aberto, situação atual e previsão de parto; na do touro não há filhos nem resultado de monta; pai e mãe não são clicáveis.
- **Na fazenda:** decisão de descarte e de seleção é por matriz: quantos bezerros desmamou, com que peso, com que intervalo.
- **Correção:** RPC `animal_ficha_reprodutiva(p_animal_id)` devolvendo: situação reprodutiva, nº de partos, último parto, IEP médio e último, dias em aberto, previsão de parto, lista de crias (brinco, sexo, nascimento, peso ao nascer, peso à desmama, ajustado 205, status) e, para macho reprodutor, nº de coberturas, taxa de concepção e lista de filhos. Em `AnimalDetail.tsx`, aba "Reprodução" (só para fêmea acima da idade mínima de cobertura ou macho reprodutor); pai e mãe viram links quando o brinco existe no tenant.
- **Critério de aceite:** vaca com 2 partos mostra as 2 crias com link, IEP e kg desmamados; touro mostra a progênie.
- **Esforço:** M — **Confiança:** confirmada no código

---

## Integrações

| Ação | Efeito esperado em outro módulo | O que acontece hoje | Achado |
| --- | --- | --- | --- |
| Manejo sanitário REALIZADO (animal ou lote) | Saída de estoque do produto, na unidade do cadastro | Acontece (`register_health_event`): converte ml↔L, g↔kg, dose por peso; recusa sem dose | ok |
| Manejo sanitário REALIZADO | Saída do **lote** do frasco aplicado, com validade | Saída vai sem lote (FEFO escolhe); lote/validade da sanidade são texto | SAN-07 |
| Dose em UI/mg ou produto estocado em frasco | Conversão pela apresentação do produto | Erro "não converte" ou caminho "sem baixa" | SAN-19 |
| Manejo REALIZADO sem depósito na fazenda | Erro pedindo depósito | Grava sem movimento de estoque | SAN-24 |
| Confirmar manejo agendado | Mesmas travas do lançamento novo | Baixa 1 unidade por animal quando a dose está vazia | SAN-02 |
| Editar manejo trocando produto | Estoque/carência do produto novo | Mantém os do produto antigo | SAN-01 |
| Excluir manejo sanitário | Estorno do estoque e do custo por animal | Acontece e é idempotente (`rpc_delete_health_event`) | ok |
| Manejo sanitário | Custo no animal e no lote | Acontece via `sanidade_animais.valor_total_aplicado` (custo médio do dia) | ok |
| Serviço veterinário / exame | Custo no lote e título no contas a pagar | Não existe campo; custo zero | SAN-25 |
| Manejo com carência | Bloqueio no romaneio (venda/abate) e no abate interno | Acontece por animal tratado, regra única; referência é "hoje" UTC, não a data do embarque; a saída do caminhão não reconfere | SAN-09 |
| Manejo com carência | Mesma situação na ficha do animal | Ficha calcula no navegador com outra coluna | SAN-10 |
| Etapa de protocolo sanitário sem produto vinculado | Carência informada | Carência zero | SAN-04 |
| Vacina aplicada por protocolo | Entrar na cobertura vacinal e no calendário | Gravada como tipo PROTOCOLO: fora da cobertura | SAN-05 |
| Calendário sanitário | Agenda de manejos e bloqueio opcional de embarque | Só lista pendências; casa por texto; não gera agenda | SAN-06 |
| Morte de animal (baixa) | Fechar caso clínico e alimentar mortalidade por causa/lote | Causa em texto livre, sem vínculo com sanidade | SAN-08 |
| Fármaco em evento reprodutivo | Estoque, custo e carência da matriz | Acontece (`register_reproduction_event`), com estorno na edição/exclusão | ok |
| Etapa de fármaco do protocolo de IATF | Estoque, custo e carência por matriz | Acontece via `register_health_event`; exige permissão de Sanidade; pode duplicar se confirmado pela tela de Sanidade | SAN-03, SAN-15 |
| Etapa de IA (sêmen) | Baixa da dose de sêmen e custo da inseminação | Não baixa nada | REP-12 |
| Parto com cria viva | Cadastro do bezerro com mãe, pai, lote e pasto | Acontece para **uma** cria com brinco; gemelar, parto em lote e cria sem brinco ficam sem bezerro; raça copia a da mãe; sem pesagem de nascimento | REP-07 |
| Parto | Categoria da matriz (novilha → vaca), nº de partos | Não acontece | REP-08 |
| Parto com cria | Respeitar o limite do plano sem perder o evento | Parto inteiro é recusado no limite | REP-09 |
| Desmama | Peso e data da cria, lote de recria, fase da mãe, indicadores | Não existe | REP-05, REP-06 |
| Diagnóstico de gestação | Previsão de parto e alertas | Acontece no evento avulso; no protocolo fica sem idade gestacional | REP-03 |
| Cobertura / IATF | Inclusão da matriz como exposta na estação | Estação não tem matrizes; exposição é deduzida | REP-02 |
| Excluir parto | Remover a cria (se intacta) e recalcular a fase | Acontece; cria já pesada fica sem aviso | REP-07 |
| Animal sai do rebanho | Sair do protocolo e da agenda | Acontece na execução da etapa seguinte | ok |
| Fechamento mensal do rebanho | Bloquear lançamento retroativo de sanidade e reprodução | Acontece (`fn_rebanho_periodo_aberto` nas duas tabelas) | ok |
| Plano contratado | Recusar escrita em tela fora do plano | Só esconde menu/rota | SAN-23 |

---

## Precisa de teste ao vivo

Usar tenant de teste, dados com prefixo próprio e limpar com estorno pelas RPCs antes de apagar linhas.

1. **SAN-01 (produto trocado na edição).** Sanidade → Novo Registro → Status "Pendente", animal de teste, produto A (com carência cadastrada), dose 2 ml → Salvar. Editar o registro → no campo de fármaco apagar, digitar e **clicar** no produto B → mudar Status para "Realizado" → Salvar. Conferir em Estoque > Movimentações qual produto saiu e, no dossiê do manejo, qual carência ficou. Esperado hoje: sai o produto A.
2. **SAN-02 (confirmar sem dose).** Sanidade → Protocolos → Novo protocolo com 2 etapas (D0 e D7), produto do estoque, **dose vazia** na D7 → aplicar a um lote de 3 animais com data de 8 dias atrás → editar a linha D7 pendente → Status "Realizado" → Salvar. Conferir a quantidade da SAÍDA (esperado hoje: 3 unidades).
3. **SAN-03 (permissão cruzada).** Administração → Perfis: criar perfil com `bovinocultura_sanidade` leitura+escrita e `bovinocultura_reproducao` só leitura; entrar com um usuário desse perfil → Sanidade → Novo Registro → Salvar. Esperado hoje: "Acesso Negado ... registros de reprodução". Inverter o perfil e tentar executar etapa de fármaco de um protocolo.
4. **SAN-04 (carência zero por protocolo).** Sanidade → Protocolos → escolher um protocolo do sistema de vermifugação → na aplicação, deixar a etapa **sem** produto vinculado → aplicar em 1 animal hoje → conferir se o animal aparece em "Em carência ativa" e tentar incluí-lo num romaneio de abate.
5. **SAN-06 (calendário).** Calendário → item "Teste" (fêmeas, 3 a 8 meses, dose única, texto "brucelose"). Ter uma fêmea de 10 meses sem manejo: conferir se aparece (esperado hoje: não). Vacinar um lote com título "Vacinação brucelose", mover uma bezerra para outro lote e reabrir o calendário (esperado hoje: volta a "Sem registro").
6. **SAN-07 (lote do estoque).** Estoque: produto com dois lotes (um vencendo antes). Sanidade: lançar manejo digitando o lote que vence **depois** → conferir em Estoque > Lotes qual saldo caiu.
7. **SAN-14 / REP-14 (todas as fazendas).** Selecionar "Todas as fazendas" → Sanidade → Novo Registro → Salvar (esperado: "Fazenda não encontrada"). Reprodução → Novo evento de Palpação → Salvar → selecionar a fazenda da matriz e procurar o evento (esperado: não aparece); conferir `fazenda_id` do evento no banco.
8. **SAN-15 (baixa em dobro).** Reprodução → Protocolos → Novo protocolo IATF com fármaco do estoque no D0, 2 matrizes → ir em Sanidade, editar uma das linhas pendentes para "Realizado" → voltar ao protocolo e executar o D0 marcando as 2 → conferir duas saídas para a mesma matriz.
9. **REP-01 (estação).** Criar Estação A (ano passado) e Estação B (este ano). Matriz M: IATF dentro de A + toque "Vazia"; IATF dentro de B + toque "Prenha". Abrir a Estação A (esperado hoje: 1 prenha, 0 vazia). Em fazenda com muitos eventos, comparar "Expostas" da tela com `select count(distinct animal_id) ...` no banco.
10. **REP-03 (previsão sem idade gestacional).** Protocolo com o modelo "Monta Natural", 1 matriz, executar até o "Toque de Diagnóstico" marcando Prenha → aba "Previsão de Partos": conferir a data (esperado hoje: data do toque + gestação, com selo de concepção estimada).
11. **REP-04 (ressincronização).** Protocolo com o modelo "Ressincronização D22", 2 matrizes; D30: uma Prenha, uma Vazia; abrir o D32: conferir se a prenha continua na lista e se, marcada como aplicada, o sistema grava a IATF.
12. **REP-07 (parto).** Parto com "Gemelar" e um brinco de cria → conferir quantos bezerros nasceram no cadastro. Lançar em lote → Parto para 2 matrizes → conferir se surgiu algum bezerro. Parto de vaca Nelore coberta por touro Angus cadastrado → raça do bezerro.
13. **REP-09 (limite do plano).** Em tenant de plano com limite, deixar o rebanho no limite e lançar parto com cria (esperado hoje: erro de limite e parto não gravado).
14. **REP-16 (coerência do parto).** Lançar parto "Normal" 60 dias depois de uma IATF da mesma matriz, e um segundo parto 100 dias depois do primeiro (esperado hoje: ambos aceitos).
15. **SAN-09 (embarque futuro).** Animal com carência vencendo em 3 dias → Romaneio com data de embarque daqui a 5 dias (esperado hoje: recusado). Com o romaneio de outro animal já "Pendente", lançar pelo Manejo Rápido uma vacina com carência nesse animal e confirmar a saída do romaneio.
