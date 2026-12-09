-- PCT-03c (2a parte) · RPCs com p_tenant_id que recusavam a sessao de suporte vigente
--
-- Achado ao vivo no PCT-03b: com sessao de suporte aberta em um cliente, 50 RPCs de dado do cliente respondiam
-- P0001 "Acesso Negado: tenant_id nao corresponde a sessao" (ou "tenant invalido para este usuario"), porque comparavam o
-- p_tenant_id recebido com auth_helpers.get_auth_tenant() (o tenant do PROPRIO usuario) e negavam. O super admin em suporte
-- via a tela, mas os cards (dashboard, lotacao, GMD, reprodutivo, financeiro) e as acoes (romaneio, compra de animais,
-- estoque, manejo sanitario) davam 400. Nao e regressao do PCT-03b: ja era assim antes. Funcoes do cliente, entao classe (b).
--
-- Troca, mantendo o resto do corpo (definicao VIVA em 09/12/2026):
--   * guarda "p_tenant_id IS DISTINCT FROM v_auth_tenant"  ->  "NOT auth_helpers.pode_acessar_tenant(p_tenant_id)"
--     (proprio cliente OU sessao de suporte vigente nele; sem sessao o super admin segue negado em outro cliente).
--   * onde o corpo usava "v_auth_tenant := get_auth_tenant()" depois da guarda, passa a "v_auth_tenant := p_tenant_id":
--     a guarda ja provou o acesso, e as escritas/leituras seguintes precisam cair no cliente da sessao, nao no do super admin.
--   * guardas com "!=" (p_tenant_id != v_auth_tenant) nunca negavam com auth.uid() nulo (service_role/cron): mantido com
--     "auth.uid() IS NOT NULL AND NOT pode_acessar_tenant(...)".
--   * SECURITY INVOKER (liberar_quarentena_vencida, rpc_baixar_animal, rpc_importar_animais): so a guarda muda; a RLS continua
--     valendo por baixo.
--   * relocate_animals_idem (DEFINER, devolve JSON 'Acesso negado.'): v_tenant (chave de idempotencia) passa a ser o p_tenant_id.
--   * Especiais: registrar_movimentacao_estoque (guarda sobre o tenant do payload), register_reproduction_event (tenant
--     efetivo = tenant do p_insert_payload quando informado, senao o do usuario; guarda confere o acesso) e
--     get_finance_summary(text,uuid,uuid) (compara com o tenant lido do perfil; mensagem cita o acesso de suporte).
--
-- FORA desta migration (listado no registro do plano): ~45 funcoes SEM parametro de tenant (financeiro_*, periodo_contabil_*,
-- rebanho_*, frota_frete_*, adiantamentos, admin_atualizar_membro, admin_set_user_ban, salvar_protocolo_sanitario_template,
-- get_animal_timeline...). Agem sempre sobre o tenant do chamador; nao ha buraco (o super admin so mexe no proprio cliente),
-- apenas nao servem ao suporte. Precisam de um "tenant efetivo" (get_auth_tenant ciente da sessao) - decisao de arquitetura
-- separada. Tambem fora: Edge Function admin-invite-user (PCT-07) e audit_logs (PCT-03d).
--
-- Idempotente (CREATE OR REPLACE). Pre-requisito: auth_helpers.pode_acessar_tenant (migration 20261221500000).
-- Depois de aplicar: supabase/tests/cenario_pct03c_definer_suporte.sql.

-- apply_nutrition_feed(json,uuid,uuid,text)
CREATE OR REPLACE FUNCTION public.apply_nutrition_feed(p_payload json, p_tenant_id uuid, p_fazenda_id uuid, p_idempotency_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   UUID;
    item            JSON;
    insumo          JSON;
    v_dieta         RECORD;
    v_prod          RECORD;
    v_lote_nome     TEXT;
    v_animal_id     UUID;
    v_lote_id       UUID;
    v_lote_efetivo  UUID;
    v_deposito_id   UUID;
    v_data          DATE;
    v_animal_ids    UUID[];
    v_aid           UUID;
    v_num_animais   INT;
    v_fase          TEXT;
    v_produto_id    UUID;
    v_qty_kg        NUMERIC;
    v_fator         NUMERIC;
    v_qty_un        NUMERIC;
    v_custo_un      NUMERIC;
    v_valor         NUMERIC;
    v_total_kg      NUMERIC;
    v_total_valor   NUMERIC;
    v_saldo_dep     NUMERIC;
    v_custo_dep     NUMERIC;
    v_permite_neg   BOOLEAN;
    v_hoje          DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_trato_id      UUID;
    v_trato_ids     UUID[] := ARRAY[]::UUID[];
    v_ins           INT;
    v_prev          JSONB;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar tratos de nutrição.';
    END IF;
    v_auth_tenant := p_tenant_id;

    SELECT COALESCE((t.settings->>'allow_negative_stock')::BOOLEAN, FALSE)
      INTO v_permite_neg FROM tenants t WHERE t.id = v_auth_tenant;
    v_permite_neg := COALESCE(v_permite_neg, FALSE);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Acesso Negado: fazenda não pertence ao tenant da sessão.';
    END IF;

    IF p_payload IS NULL OR json_typeof(p_payload) <> 'array' OR json_array_length(p_payload) = 0 THEN
        RAISE EXCEPTION 'Nenhum trato informado.';
    END IF;
    IF json_array_length(p_payload) > 500 THEN
        RAISE EXCEPTION 'Trato com itens demais (máximo 500 por lançamento).';
    END IF;

    -- Idempotência: a mesma chave não aplica o trato duas vezes (clique duplo,
    -- reenvio após queda de rede). A chave é gravada na MESMA transação do trato:
    -- se o trato falhar, a chave some junto e o reenvio é permitido. Um 2º envio
    -- simultâneo espera o 1º terminar e então devolve o resultado dele.
    IF p_idempotency_key IS NOT NULL THEN
        IF length(p_idempotency_key) > 200 THEN
            RAISE EXCEPTION 'Chave de idempotência inválida.';
        END IF;
        INSERT INTO nutricao_idempotencia (tenant_id, chave)
        VALUES (v_auth_tenant, p_idempotency_key)
        ON CONFLICT (tenant_id, chave) DO NOTHING;
        GET DIAGNOSTICS v_ins = ROW_COUNT;
        IF v_ins = 0 THEN
            SELECT i.resultado INTO v_prev
              FROM nutricao_idempotencia i
             WHERE i.tenant_id = v_auth_tenant AND i.chave = p_idempotency_key;
            RETURN COALESCE(v_prev, '{}'::JSONB) || jsonb_build_object('duplicado', TRUE);
        END IF;
    END IF;

    FOR item IN SELECT * FROM json_array_elements(p_payload)
    LOOP
        v_animal_id   := NULLIF(item->>'animal_id', '')::UUID;
        v_lote_id     := NULLIF(item->>'lote_id', '')::UUID;
        v_deposito_id := NULLIF(item->>'deposito_id', '')::UUID;
        v_data        := (item->>'data_trato')::DATE;
        v_trato_id    := gen_random_uuid();
        v_trato_ids   := v_trato_ids || v_trato_id;

        IF v_animal_id IS NULL AND v_lote_id IS NULL THEN
            RAISE EXCEPTION 'Informe o lote ou o animal que recebeu o trato.';
        END IF;
        IF v_deposito_id IS NULL THEN
            RAISE EXCEPTION 'Informe o depósito de origem do trato.';
        END IF;
        IF v_data IS NULL THEN
            RAISE EXCEPTION 'Informe a data do trato.';
        END IF;
        IF v_data > v_hoje THEN
            RAISE EXCEPTION 'A data do trato (%) está no futuro. Lance o trato na data em que ele foi fornecido.',
                to_char(v_data, 'DD/MM/YYYY');
        END IF;
        IF NOT EXISTS (SELECT 1 FROM depositos WHERE id = v_deposito_id AND tenant_id = v_auth_tenant) THEN
            RAISE EXCEPTION 'Acesso Negado: depósito não pertence ao tenant da sessão.';
        END IF;

        -- Dieta: existe, é do tenant, não foi excluída, está liberada e vigente.
        SELECT d.id, d.nome, d.status, d.data_vigencia, d.vigencia_bloqueante, d.ingredientes
          INTO v_dieta
          FROM dietas d
         WHERE d.id = (item->>'dieta_id')::UUID
           AND d.tenant_id = v_auth_tenant
           AND d.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Dieta não encontrada ou excluída.';
        END IF;
        IF v_dieta.status IS DISTINCT FROM 'active' THEN
            RAISE EXCEPTION 'A dieta "%" não está liberada para uso.', v_dieta.nome;
        END IF;
        IF COALESCE(v_dieta.vigencia_bloqueante, FALSE)
           AND v_dieta.data_vigencia IS NOT NULL
           AND v_data < v_dieta.data_vigencia THEN
            RAISE EXCEPTION 'A dieta "%" só pode ser usada a partir de % (vigência bloqueante).',
                v_dieta.nome, to_char(v_dieta.data_vigencia, 'DD/MM/YYYY');
        END IF;
        IF v_dieta.ingredientes IS NULL OR jsonb_typeof(v_dieta.ingredientes) <> 'array' THEN
            RAISE EXCEPTION 'A dieta "%" não tem ingredientes cadastrados.', v_dieta.nome;
        END IF;

        IF COALESCE(json_array_length(CASE WHEN json_typeof(item->'insumos') = 'array' THEN item->'insumos' END), 0) = 0 THEN
            RAISE EXCEPTION 'A dieta "%" não possui ingredientes vinculados a produtos: nada a baixar do estoque.', v_dieta.nome;
        END IF;

        -- Destinatários do trato (animal único ou todos os ativos do lote).
        IF v_animal_id IS NOT NULL THEN
            SELECT a.lote_id INTO v_lote_efetivo
              FROM animais a
             WHERE a.id = v_animal_id
               AND a.tenant_id = v_auth_tenant
               AND UPPER(a.status) = 'ATIVO'
               AND a.deleted_at IS NULL;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'O animal informado não está ativo ou não pertence ao tenant da sessão.';
            END IF;
            v_animal_ids  := ARRAY[v_animal_id];
            v_lote_efetivo := COALESCE(v_lote_efetivo, v_lote_id);   -- só p/ detectar a fase
        ELSE
            SELECT COALESCE(array_agg(a.id), ARRAY[]::UUID[]) INTO v_animal_ids
              FROM animais a
             WHERE a.lote_id = v_lote_id
               AND a.tenant_id = v_auth_tenant
               AND UPPER(a.status) = 'ATIVO'
               AND a.deleted_at IS NULL;
            v_lote_efetivo := v_lote_id;
        END IF;

        v_num_animais := COALESCE(array_length(v_animal_ids, 1), 0);
        IF v_num_animais = 0 THEN
            SELECT l.nome INTO v_lote_nome FROM lotes l WHERE l.id = v_lote_id AND l.tenant_id = v_auth_tenant;
            RAISE EXCEPTION 'O lote "%" não tem animais ativos: trato não lançado e estoque não alterado.',
                COALESCE(v_lote_nome, v_lote_id::TEXT);
        END IF;

        v_fase := 'RECRIA';
        IF v_lote_efetivo IS NOT NULL AND EXISTS (
            SELECT 1 FROM confinamento
             WHERE lote_id = v_lote_efetivo AND tenant_id = v_auth_tenant
               AND status <> 'archived' AND deleted_at IS NULL
        ) THEN
            v_fase := 'CONFINAMENTO';
        END IF;

        v_total_kg    := 0;
        v_total_valor := 0;

        FOR insumo IN SELECT * FROM json_array_elements(item->'insumos')
        LOOP
            v_produto_id := NULLIF(insumo->>'produto_id', '')::UUID;
            IF v_produto_id IS NULL THEN
                RAISE EXCEPTION 'A dieta "%" tem ingrediente sem produto vinculado. Edite a dieta e selecione o insumo no estoque.', v_dieta.nome;
            END IF;

            v_qty_kg := (insumo->>'quantidade')::NUMERIC;
            IF v_qty_kg IS NULL OR v_qty_kg <= 0 THEN
                RAISE EXCEPTION 'Quantidade inválida para um insumo da dieta "%".', v_dieta.nome;
            END IF;

            SELECT p.id, p.nome, p.unidade_medida, p.peso_unitario_kg,
                   COALESCE(NULLIF(p.custo_medio, 0), NULLIF(p.custo_ultima_compra, 0), NULLIF(p.preco_custo, 0), 0) AS custo_un
              INTO v_prod
              FROM produtos p
             WHERE p.id = v_produto_id
               AND p.tenant_id = v_auth_tenant
               AND p.deleted_at IS NULL;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Acesso Negado: produto não pertence ao tenant da sessão.';
            END IF;

            -- O insumo precisa ser ingrediente da dieta (cliente não escolhe produto livre).
            IF NOT EXISTS (
                SELECT 1 FROM jsonb_array_elements(v_dieta.ingredientes) e
                 WHERE e->>'produto_id' = v_produto_id::TEXT
            ) THEN
                RAISE EXCEPTION 'O produto "%" não faz parte da dieta "%".', v_prod.nome, v_dieta.nome;
            END IF;

            v_fator := public.fn_fator_kg_produto(v_prod.unidade_medida, v_prod.peso_unitario_kg);
            IF v_fator IS NULL THEN
                RAISE EXCEPTION 'O produto "%" usa a unidade "%", sem conversão para kg. Cadastre o insumo em kg ou informe o peso por unidade (kg) no cadastro do insumo para lançar trato.',
                    v_prod.nome, v_prod.unidade_medida;
            END IF;

            v_qty_un := v_qty_kg / v_fator;            -- quantidade na unidade do estoque

            -- Saldo e custo médio DO DEPÓSITO (mantidos pelo kardex). O custo da saída
            -- precisa ser igual ao custo médio corrente do depósito: o kardex recalcula
            -- o custo das saídas e a tabela de movimentações é imutável, então um custo
            -- diferente (ex.: média global do produto) faria o lançamento falhar.
            SELECT s.quantidade, s.custo_medio INTO v_saldo_dep, v_custo_dep
              FROM saldos_estoque s
             WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id;
            v_custo_un := COALESCE(v_custo_dep, v_prod.custo_un);   -- R$ por unidade do estoque
            v_valor    := v_qty_un * v_custo_un;

            IF NOT v_permite_neg AND v_qty_un > COALESCE(v_saldo_dep, 0) THEN
                RAISE EXCEPTION 'Estoque insuficiente de "%" no depósito selecionado: saldo % kg, necessário % kg.',
                    v_prod.nome,
                    round(COALESCE(v_saldo_dep, 0) * v_fator, 2),
                    round(v_qty_kg, 2);
            END IF;

            BEGIN
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel, observacao
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, 'SAIDA',
                    v_qty_un, v_custo_un, v_data,
                    'Trato Animal [Dieta: ' || v_dieta.nome || ']', 'Sistema Automático',
                    'trato_id:' || v_trato_id::TEXT
                );
            EXCEPTION WHEN OTHERS THEN
                -- Trato retroativo: o kardex tentaria reprecificar saídas posteriores
                -- (tabela imutável). Explica em vez de mostrar o erro técnico.
                IF SQLERRM LIKE '%imutável%' THEN
                    RAISE EXCEPTION 'Não foi possível lançar o trato de "%" com data % : já existem movimentações posteriores desse insumo no depósito e o histórico de estoque é imutável. Lance com a data de hoje ou faça um ajuste de inventário.',
                        v_prod.nome, to_char(v_data, 'DD/MM/YYYY');
                END IF;
                RAISE;
            END;

            FOREACH v_aid IN ARRAY v_animal_ids
            LOOP
                INSERT INTO custos_animal (
                    tenant_id, fazenda_id, animal_id, dieta_id, produto_id, lote_id,
                    quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado,
                    data_consumo, fase, trato_id
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_aid, v_dieta.id, v_produto_id, v_lote_id,
                    v_qty_kg / v_num_animais,                 -- kg por animal
                    v_custo_un / v_fator,                     -- R$/kg aplicado
                    v_valor / v_num_animais,
                    v_data, v_fase, v_trato_id
                );
            END LOOP;

            v_total_kg    := v_total_kg + v_qty_kg;
            v_total_valor := v_total_valor + v_valor;
        END LOOP;

        -- Registro do trato por animal: alimenta histórico, dossiê, KPIs e a
        -- verificação "dieta em uso" antes de excluir.
        FOREACH v_aid IN ARRAY v_animal_ids
        LOOP
            INSERT INTO nutricao_animais (
                tenant_id, fazenda_id, animal_id, dieta_id, lote_id, deposito_id,
                quantidade_kg, valor_unitario_kg, valor_total_consumido,
                data_consumo, fase, trato_id
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_aid, v_dieta.id, v_lote_id, v_deposito_id,
                v_total_kg / v_num_animais,
                CASE WHEN v_total_kg > 0 THEN v_total_valor / v_total_kg ELSE 0 END,
                v_total_valor / v_num_animais,
                v_data, v_fase, v_trato_id
            );
        END LOOP;
    END LOOP;

    v_prev := jsonb_build_object('duplicado', FALSE, 'tratos', to_jsonb(v_trato_ids));
    IF p_idempotency_key IS NOT NULL THEN
        UPDATE nutricao_idempotencia
           SET resultado = v_prev
         WHERE tenant_id = v_auth_tenant AND chave = p_idempotency_key;
    END IF;
    RETURN v_prev;
END;
$function$;

-- calculate_herd_gmd(uuid,uuid)
CREATE OR REPLACE FUNCTION public.calculate_herd_gmd(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_gmd NUMERIC;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH pares AS (
      SELECT p.data_pesagem,
             p.peso - LAG(p.peso) OVER w                   AS ganho,
             (p.data_pesagem - LAG(p.data_pesagem) OVER w) AS dias
        FROM public.pesagens p
        JOIN public.animais a
          ON a.id = p.animal_id AND a.tenant_id = p.tenant_id AND a.deleted_at IS NULL
         AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
       WHERE p.tenant_id = v_auth_tenant
         AND p.deleted_at IS NULL
         AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
      WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    )
    SELECT COALESCE(ROUND(SUM(ganho) / NULLIF(SUM(dias), 0)::NUMERIC, 3), 0) INTO v_gmd
      FROM pares
     WHERE dias > 0
       AND data_pesagem >  v_hoje - 30
       AND data_pesagem <= v_hoje
       AND (ganho / dias::NUMERIC) BETWEEN -5 AND 5;

    RETURN v_gmd;
END;
$function$;

-- calculate_lotes_gmd(uuid,uuid[])
CREATE OR REPLACE FUNCTION public.calculate_lotes_gmd(p_tenant_id uuid, p_lote_ids uuid[])
 RETURNS TABLE(lote_id uuid, gmd numeric, animais_pesados integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_auth_tenant uuid;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    RETURN QUERY
    WITH pares AS (
      SELECT a.lote_id AS lote,
             p.animal_id,
             p.data_pesagem,
             p.peso - LAG(p.peso) OVER w                   AS ganho,
             (p.data_pesagem - LAG(p.data_pesagem) OVER w) AS dias
        FROM public.pesagens p
        JOIN public.animais a ON a.id = p.animal_id
       WHERE p.tenant_id = v_auth_tenant
         AND a.tenant_id = v_auth_tenant
         AND p.deleted_at IS NULL
         AND a.deleted_at IS NULL
         AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         AND a.lote_id = ANY (p_lote_ids)
      WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    validos AS (
      SELECT * FROM pares
       WHERE dias > 0
         AND data_pesagem >  v_hoje - 30
         AND data_pesagem <= v_hoje
         AND (ganho / dias::NUMERIC) BETWEEN -5 AND 5
    )
    SELECT v.lote,
           ROUND(SUM(v.ganho) / NULLIF(SUM(v.dias), 0)::numeric, 3)::numeric,
           COUNT(DISTINCT v.animal_id)::integer
      FROM validos v
     GROUP BY v.lote;
END;
$function$;

-- cancel_romaneio(uuid,uuid,text)
CREATE OR REPLACE FUNCTION public.cancel_romaneio(p_id uuid, p_tenant_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant uuid;
    v_motivo text := btrim(coalesce(p_motivo, ''));
    v_count int;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar romaneios.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF char_length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo de 5 caracteres).';
    END IF;
    IF char_length(v_motivo) > 300 THEN
        RAISE EXCEPTION 'O motivo do cancelamento deve ter no máximo 300 caracteres.';
    END IF;

    UPDATE romaneios
       SET status = 'Cancelado', motivo_cancelamento = v_motivo
     WHERE id = p_id AND tenant_id = v_auth_tenant AND status IN ('Pendente', 'Em Trânsito');
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Romaneio não encontrado ou já está Concluído/Cancelado — não é possível cancelar.';
    END IF;

    UPDATE animais
       SET status = 'ATIVO', romaneio_id = NULL
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
END;
$function$;

-- cancelar_protocolo_reprodutivo(uuid,uuid,text)
CREATE OR REPLACE FUNCTION public.cancelar_protocolo_reprodutivo(p_protocolo_id uuid, p_tenant_id uuid, p_motivo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := p_tenant_id;
    v_status   text;
    v_eventos  int;
    v_sanidade int;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar protocolos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT status INTO v_status FROM protocolos_reprodutivos
     WHERE id = p_protocolo_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Protocolo não encontrado.';
    END IF;
    IF v_status NOT IN ('ativo', 'rascunho') THEN
        RAISE EXCEPTION 'Só protocolos ativos ou em rascunho podem ser cancelados (status atual: %).', v_status;
    END IF;

    UPDATE protocolos_reprodutivos
       SET status = 'cancelado', cancelado_em = now(),
           motivo_cancelamento = NULLIF(btrim(COALESCE(p_motivo, '')), '')
     WHERE id = p_protocolo_id;

    UPDATE protocolo_etapas SET status = 'cancelada'
     WHERE protocolo_id = p_protocolo_id AND status = 'pendente';

    UPDATE protocolo_animais SET status = 'cancelado'
     WHERE protocolo_id = p_protocolo_id AND status = 'ativo';

    -- Agenda reprodutiva ainda não realizada sai da lista.
    UPDATE eventos_reprodutivos SET deleted_at = now()
     WHERE tenant_id = v_tenant AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed'
       AND protocolo_etapa_id IN (SELECT id FROM protocolo_etapas WHERE protocolo_id = p_protocolo_id);
    GET DIAGNOSTICS v_eventos = ROW_COUNT;

    -- Manejos sanitários agendados pelo protocolo (o que já foi REALIZADO fica no histórico).
    UPDATE sanidade SET status = 'CANCELADO', updated_at = now()
     WHERE tenant_id = v_tenant AND status = 'PENDENTE' AND deleted_at IS NULL
       AND observacao LIKE '%[PROTOCOLO:' || p_protocolo_id || ']%';
    GET DIAGNOSTICS v_sanidade = ROW_COUNT;

    RETURN jsonb_build_object('success', true, 'eventos_cancelados', v_eventos, 'manejos_cancelados', v_sanidade);
END;
$function$;

-- conclude_romaneio(uuid,text,uuid,jsonb)
CREATE OR REPLACE FUNCTION public.conclude_romaneio(p_id uuid, p_tipo_destino text, p_tenant_id uuid, p_chegada jsonb DEFAULT NULL::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant uuid;
    v_destino     text;
    v_data_emb    date;
    v_qtd         integer;
    novo_status   text;
    v_chegada     date;
    v_peso        numeric;
    v_obs         text;
    v_mortos      uuid[] := '{}';
    v_mortos_ok   integer := 0;
    -- financeiro / transferência
    v_rom         record;
    v_vivos       integer;
    v_valor       numeric;
    v_valor_cab   numeric;
    v_cliente     uuid;
    v_categoria   uuid;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para concluir romaneios.';
    END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT * INTO v_rom
    FROM romaneios
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'Em Trânsito'
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado ou não está mais no status Em Trânsito.';
    END IF;
    v_destino  := v_rom.tipo_destino;
    v_data_emb := v_rom.data;
    v_qtd      := v_rom.animais_qtd;

    -- p_tipo_destino (vindo do navegador) é ignorado: vale o que foi gravado no embarque.
    IF v_destino IS NULL THEN
        RAISE EXCEPTION 'Este romaneio é anterior ao campo "Tipo de destino". Edite o romaneio e informe o destino (Abate, Venda ou Transferência) antes de concluir.';
    END IF;

    -- Dados da chegada (todos opcionais; sem eles vale o comportamento antigo).
    v_chegada := coalesce(nullif(p_chegada->>'data_chegada', '')::date, CURRENT_DATE);
    IF v_chegada > CURRENT_DATE THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.';
    END IF;
    IF v_data_emb IS NOT NULL AND v_chegada < v_data_emb THEN
        RAISE EXCEPTION 'A data de chegada não pode ser anterior à data do embarque (%).', to_char(v_data_emb, 'DD/MM/YYYY');
    END IF;

    v_peso := nullif(p_chegada->>'peso_chegada_kg', '')::numeric;
    IF v_peso IS NOT NULL AND (v_peso <= 0 OR v_peso > 1500 * greatest(coalesce(v_qtd, 1), 1)) THEN
        RAISE EXCEPTION 'Peso na chegada inválido: informe o peso total do lote em kg (maior que zero).';
    END IF;

    v_obs := nullif(btrim(coalesce(p_chegada->>'observacao', '')), '');
    IF v_obs IS NOT NULL AND char_length(v_obs) > 300 THEN
        RAISE EXCEPTION 'A observação da chegada deve ter no máximo 300 caracteres.';
    END IF;

    IF jsonb_typeof(p_chegada->'animais_mortos') = 'array' THEN
        SELECT coalesce(array_agg(DISTINCT e::uuid), '{}') INTO v_mortos
        FROM jsonb_array_elements_text(p_chegada->'animais_mortos') AS t(e);
    END IF;

    IF coalesce(array_length(v_mortos, 1), 0) > 0 THEN
        SELECT count(*) INTO v_mortos_ok
        FROM animais
        WHERE id = ANY (v_mortos) AND romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
        IF v_mortos_ok <> array_length(v_mortos, 1) THEN
            RAISE EXCEPTION 'Há animal informado como morto que não pertence a este romaneio (ou já foi baixado).';
        END IF;
        IF v_mortos_ok >= coalesce(v_qtd, 0) AND coalesce(v_qtd, 0) > 0 THEN
            RAISE NOTICE 'Todos os animais do romaneio foram informados como mortos.';
        END IF;
    END IF;

    novo_status := CASE v_destino
        WHEN 'TRANSFERENCIA' THEN 'TRANSFERIDO'
        WHEN 'VENDA'         THEN 'VENDIDO'
        ELSE 'ABATIDO'
    END;

    -- Transferência com destino informado: o animal continua no rebanho (ATIVO),
    -- agora na fazenda destino.
    IF v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM fazendas f
                        WHERE f.id = v_rom.fazenda_destino_id AND f.tenant_id = v_auth_tenant) THEN
            RAISE EXCEPTION 'Fazenda de destino inválida para este tenant.';
        END IF;
        novo_status := 'ATIVO';
    END IF;

    UPDATE romaneios
    SET status = 'Concluído',
        data_chegada = v_chegada,
        peso_chegada_kg = v_peso,
        mortos_qtd = v_mortos_ok,
        observacao_chegada = v_obs
    WHERE id = p_id AND tenant_id = v_auth_tenant;

    -- Histórico de movimentação (de que lote o animal saiu), antes de limpar lote/pasto.
    IF NOT (v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL) THEN
        INSERT INTO historico_movimentacao_animal
            (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
             motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
        SELECT v_auth_tenant, a.fazenda_id, a.id, a.lote_id, NULL,
               (v_chegada::timestamp AT TIME ZONE 'America/Sao_Paulo'),
               'SAÍDA ' || v_destino || ' — Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8)),
               false, false, auth.uid(), a.fazenda_id
          FROM animais a
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = 'EM_TRANSITO'
           AND a.lote_id IS NOT NULL;
    END IF;

    -- Primeiro os mortos; depois os demais recebem o status final do destino.
    -- Todo animal que sai ganha data e tipo de saída e deixa lote e pasto (antes o vendido seguia
    -- ocupando lote e lotação, e o morto no caminhão ficava sem data nem causa).
    IF v_mortos_ok > 0 THEN
        UPDATE animais
           SET status = 'MORTO', lote_id = NULL, pasto_id = NULL,
               baixa_data = v_chegada, baixa_tipo = 'MORTE', baixa_causa = 'Transporte',
               baixa_motivo = 'Morte no transporte — Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        WHERE id = ANY (v_mortos) AND romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
    END IF;

    IF v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        UPDATE animais
        SET status = 'ATIVO',
            fazenda_id = v_rom.fazenda_destino_id,
            romaneio_id = NULL,
            lote_id = NULL,
            pasto_id = NULL
        WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
    ELSE
        UPDATE animais
        SET status = novo_status,
            lote_id = NULL,
            pasto_id = NULL,
            baixa_data = v_chegada,
            baixa_tipo = CASE v_destino WHEN 'VENDA' THEN 'VENDA' ELSE 'ABATE' END,
            baixa_motivo = CASE v_destino WHEN 'VENDA' THEN 'Venda' ELSE 'Abate' END
                           || ' — Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
    END IF;

    -- ── Financeiro: venda/abate gera a conta a receber e o valor por animal ──
    IF v_destino IN ('ABATE', 'VENDA') AND coalesce(v_rom.valor_estimado, 0) > 0 THEN
        v_vivos := greatest(coalesce(v_qtd, 0) - v_mortos_ok, 0);
        IF v_vivos > 0 AND coalesce(v_qtd, 0) > 0 THEN
            v_valor     := round(v_rom.valor_estimado * v_vivos / v_qtd, 2);
            v_valor_cab := round(v_valor / v_vivos, 2);

            UPDATE animais
            SET valor_venda = v_valor_cab
            WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = novo_status;

            -- Cliente: parceiro do tenant pelo CNPJ ou, na falta, pelo nome do comprador.
            SELECT pa.id INTO v_cliente
            FROM parceiros pa
            WHERE pa.tenant_id = v_auth_tenant
              AND (
                    (nullif(regexp_replace(coalesce(v_rom.comprador_cnpj, ''), '\D', '', 'g'), '') IS NOT NULL
                     AND regexp_replace(coalesce(pa.cnpj_cpf, ''), '\D', '', 'g')
                         = regexp_replace(v_rom.comprador_cnpj, '\D', '', 'g'))
                 OR lower(btrim(pa.nome)) = lower(btrim(coalesce(v_rom.comprador, '')))
              )
            ORDER BY pa.is_customer DESC NULLS LAST, pa.created_at
            LIMIT 1;

            SELECT c.id INTO v_categoria
            FROM categorias_sistema c
            WHERE c.tenant_id = v_auth_tenant AND c.modulo = 'financeiro'
              AND lower(c.nome) IN ('venda de animais', 'receita operacional')
            ORDER BY (lower(c.nome) = 'venda de animais') DESC
            LIMIT 1;

            INSERT INTO contas_receber (
                tenant_id, fazenda_id, cliente_id, descricao, valor_total,
                data_vencimento, status, categoria_id, romaneio_id
            ) VALUES (
                v_auth_tenant, v_rom.fazenda_id, v_cliente,
                'Venda de animais - Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
                    || ' (' || CASE v_destino WHEN 'ABATE' THEN 'abate' ELSE 'venda' END
                    || ') - ' || coalesce(nullif(btrim(v_rom.comprador), ''), 'comprador não informado')
                    || ' - ' || v_vivos || ' cab. (valor estimado; ajuste após o acerto)',
                v_valor, v_chegada + 30, 'PENDENTE', v_categoria, p_id
            )
            ON CONFLICT (romaneio_id) WHERE romaneio_id IS NOT NULL DO NOTHING;
        END IF;
    END IF;
END;
$function$;

-- encerrar_ciclo_confinamento(uuid,uuid,date,numeric,text,numeric,integer,numeric,numeric,text,boolean)
CREATE OR REPLACE FUNCTION public.encerrar_ciclo_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric, p_destino text, p_gmd_realizado numeric, p_dof_real integer, p_arrobas_produzidas numeric, p_custo_total_ciclo numeric, p_gta text, p_liberar_animais boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := p_tenant_id;
    v_hoje     date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_ciclo    RECORD;
    v_destino  text := upper(btrim(COALESCE(p_destino, '')));
    v_bloq     int;
    v_lib      date;
    v_liberados int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para encerrar ciclos de confinamento.';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, lote_id, data_inicio, status INTO v_ciclo
      FROM confinamento
     WHERE id = p_id AND tenant_id = v_tenant AND deleted_at IS NULL
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;
    IF v_ciclo.status = 'archived' THEN
        RAISE EXCEPTION 'Este curral não está mais ativo (já foi encerrado). Atualize a página.';
    END IF;

    IF p_data_fim IS NULL OR p_data_fim > v_hoje THEN
        RAISE EXCEPTION 'A data de saída não pode ser futura.';
    END IF;
    IF v_ciclo.data_inicio IS NOT NULL AND p_data_fim < v_ciclo.data_inicio THEN
        RAISE EXCEPTION 'A data de saída não pode ser anterior à entrada (%).', v_ciclo.data_inicio;
    END IF;
    IF p_peso_final IS NULL OR p_peso_final <= 0 OR p_peso_final > 1500 THEN
        RAISE EXCEPTION 'Peso médio de saída inválido (informe entre 1 e 1500 kg).';
    END IF;
    IF v_destino NOT IN ('ABATE', 'PASTO', 'VENDA', 'OUTRO') THEN
        RAISE EXCEPTION 'Destino inválido: %.', COALESCE(p_destino, '(vazio)');
    END IF;
    IF v_destino IN ('ABATE', 'VENDA') AND NULLIF(btrim(COALESCE(p_gta, '')), '') IS NULL THEN
        RAISE EXCEPTION 'A GTA é obrigatória para o destino selecionado.';
    END IF;

    -- Abate: animal em carência de abate na data de saída não pode sair (mesma regra do embarque).
    IF v_destino = 'ABATE' AND v_ciclo.lote_id IS NOT NULL THEN
        SELECT count(DISTINCT a.id), max(c.liberacao) INTO v_bloq, v_lib
          FROM public.fn_animais_em_carencia_abate(v_tenant, p_data_fim) c
          JOIN animais a ON a.id = c.animal_id AND a.tenant_id = v_tenant AND a.deleted_at IS NULL
                        AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE a.lote_id = v_ciclo.lote_id;
        IF v_bloq > 0 THEN
            RAISE EXCEPTION 'Bloqueio sanitário: % animal(is) do lote estão em carência de abate (liberação em %). Aguarde a liberação ou escolha outro destino.',
                v_bloq, to_char(v_lib, 'DD/MM/YYYY');
        END IF;
    END IF;

    UPDATE confinamento
       SET data_fim = p_data_fim,
           peso_final = p_peso_final,
           destino = v_destino,
           status = 'archived',
           gmd_realizado = p_gmd_realizado,
           dof_real = p_dof_real,
           arrobas_produzidas = p_arrobas_produzidas,
           custo_total_ciclo = p_custo_total_ciclo,
           gta = NULLIF(btrim(COALESCE(p_gta, '')), '')
     WHERE id = p_id;

    -- Recria/Pasto: só os animais VIVOS do lote saem do confinamento (vendido/morto/excluído ficam
    -- como estão). Abate e venda têm fluxo próprio (romaneio).
    IF v_destino = 'PASTO' AND COALESCE(p_liberar_animais, false) AND v_ciclo.lote_id IS NOT NULL THEN
        UPDATE animais SET lote_id = NULL
         WHERE tenant_id = v_tenant AND lote_id = v_ciclo.lote_id AND deleted_at IS NULL
           AND upper(status) IN ('ATIVO', 'QUARENTENA');
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object('success', true, 'animais_liberados', v_liberados);
END;
$function$;

-- estornar_movimentacao(uuid,uuid)
CREATE OR REPLACE FUNCTION public.estornar_movimentacao(p_movimentacao_id uuid, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_alvo RECORD;
    v_mov RECORD;
    v_detalhe RECORD;
    v_saldo_lote NUMERIC;
    v_tag TEXT;
    v_contra_tipo TEXT;
    v_n INT := 0;
    v_parte RECORD;
    v_soma NUMERIC;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND COALESCE(current_setting('tauze.estorno_pelo_documento', true), '') <> '1' AND NOT (public.fn_pode_modulo('logistica', 'delete') OR public.fn_pode_modulo('compras', 'delete')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para estornar movimentações de estoque.';
    END IF;
    -- Segurança multi-tenant: a função é SECURITY DEFINER, então a sessão precisa bater.
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;

    -- Trava a linha: dois estornos simultâneos não devolvem estoque duas vezes.
    SELECT * INTO v_alvo
      FROM movimentacoes_estoque
     WHERE id = p_movimentacao_id AND tenant_id = p_tenant_id
       FOR UPDATE;
    -- (FOR UPDATE não dispara o gatilho de UPDATE; só trava.)
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Movimentação não encontrada.';
    END IF;

    IF COALESCE(v_alvo.observacao, '') LIKE 'estorno_de:%' THEN
        RAISE EXCEPTION 'Esta linha já é um estorno e não pode ser estornada.';
    END IF;
    IF v_alvo.tipo NOT IN ('ENTRADA', 'in', 'SAIDA', 'out', 'TRANSFERENCIA', 'transfer') THEN
        RAISE EXCEPTION 'Movimentações do tipo % não são estornáveis; corrija com um novo ajuste de inventário.', v_alvo.tipo;
    END IF;

    -- Transferência nova: estornar uma perna estorna as duas.
    v_tag := CASE WHEN COALESCE(v_alvo.observacao, '') LIKE 'transfer_id:%' THEN v_alvo.observacao ELSE NULL END;

    FOR v_mov IN
        SELECT *
          FROM movimentacoes_estoque
         WHERE tenant_id = p_tenant_id
           AND ( (v_tag IS NULL AND id = p_movimentacao_id) OR (v_tag IS NOT NULL AND observacao = v_tag) )
         -- ENTRADA primeiro: devolver o destino antes de repor a origem
         ORDER BY CASE WHEN tipo IN ('ENTRADA', 'in') THEN 0 ELSE 1 END, created_at
    LOOP
        IF EXISTS (SELECT 1 FROM movimentacoes_estoque
                    WHERE tenant_id = p_tenant_id AND observacao = 'estorno_de:' || v_mov.id::TEXT) THEN
            RAISE EXCEPTION 'Movimentação já estornada.';
        END IF;

        v_contra_tipo := CASE WHEN v_mov.tipo IN ('ENTRADA', 'in') THEN 'SAIDA' ELSE 'ENTRADA' END;

        -- ENTRADA com detalhe de lote: só estorna se o lote ainda tem saldo
        IF v_mov.tipo IN ('ENTRADA', 'in') THEN
            FOR v_detalhe IN (SELECT * FROM movimentacoes_lote_detalhe WHERE movimentacao_id = v_mov.id)
            LOOP
                SELECT quantidade INTO v_saldo_lote FROM saldos_por_lote
                 WHERE produto_id = v_detalhe.produto_id AND lote = v_detalhe.lote AND deposito_id = v_mov.deposito_id;
                IF COALESCE(v_saldo_lote, 0) < v_detalhe.quantidade THEN
                    RAISE EXCEPTION 'BLOQUEIO DE ESTORNO: O lote % já sofreu consumo parcial ou total e não pode ser estornado diretamente. É necessário recompor o saldo.', v_detalhe.lote;
                END IF;
            END LOOP;
        END IF;

        -- Contra-lançamento (o razão é imutável: nada é alterado, só somado)
        BEGIN
            IF v_mov.tipo = 'SAIDA' AND NULLIF(NULLIF(btrim(COALESCE(v_mov.lote, '')), ''), 'GERAL') IS NULL THEN
                -- Saída sem lote informado: o estoque volta aos lotes que ela consumiu
                -- (mesma simulação FEFO de get_lotes_estoque), com a validade de cada um.
                v_soma := 0;
                FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(p_tenant_id, v_mov.id) LOOP
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                        custo_unitario, data_movimentacao, origem_destino, responsavel,
                        lote, data_validade, observacao
                    ) VALUES (
                        v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, v_contra_tipo, v_parte.quantidade,
                        v_mov.custo_unitario, NOW(),
                        'Estorno de movimentação ' || left(v_mov.id::TEXT, 8),
                        'Sistema Automático',
                        v_parte.lote, v_parte.validade,
                        'estorno_de:' || v_mov.id::TEXT
                    );
                    v_soma := v_soma + v_parte.quantidade;
                END LOOP;
                -- o que a simulação não atribuiu a nenhum lote volta como estoque sem lote
                IF v_soma < v_mov.quantidade THEN
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                        custo_unitario, data_movimentacao, origem_destino, responsavel,
                        lote, data_validade, observacao
                    ) VALUES (
                        v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, v_contra_tipo, v_mov.quantidade - v_soma,
                        v_mov.custo_unitario, NOW(),
                        'Estorno de movimentação ' || left(v_mov.id::TEXT, 8),
                        'Sistema Automático',
                        v_mov.lote, v_mov.data_validade,
                        'estorno_de:' || v_mov.id::TEXT
                    );
                END IF;
            ELSE
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                    custo_unitario, data_movimentacao, origem_destino, responsavel,
                    lote, data_validade, observacao
                ) VALUES (
                    v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, v_contra_tipo, v_mov.quantidade,
                    v_mov.custo_unitario, NOW(),
                    'Estorno de movimentação ' || left(v_mov.id::TEXT, 8),
                    'Sistema Automático',
                    v_mov.lote, v_mov.data_validade,
                    'estorno_de:' || v_mov.id::TEXT
                );
            END IF;
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM LIKE '%NEGATIVE_STOCK_PREVENTION%' THEN
                RAISE EXCEPTION 'BLOQUEIO DE ESTORNO: o estoque desse insumo no depósito já foi consumido e não cobre o estorno. Recomponha o saldo ou faça um ajuste de inventário.';
            END IF;
            RAISE;
        END;

        -- saldos_estoque / estoque_atual: recalculados pelo gatilho do kardex a partir do
        -- contra-lançamento acima (não somar à mão: duplicaria). Só o saldo por lote,
        -- que o kardex não cobre, é ajustado aqui.
        IF v_mov.tipo IN ('ENTRADA', 'in') THEN
            FOR v_detalhe IN (SELECT * FROM movimentacoes_lote_detalhe WHERE movimentacao_id = v_mov.id)
            LOOP
                UPDATE saldos_por_lote SET quantidade = quantidade - v_detalhe.quantidade
                 WHERE produto_id = v_detalhe.produto_id AND lote = v_detalhe.lote AND deposito_id = v_mov.deposito_id;
            END LOOP;
        ELSIF v_mov.tipo IN ('SAIDA', 'out') THEN
            FOR v_detalhe IN (SELECT * FROM movimentacoes_lote_detalhe WHERE movimentacao_id = v_mov.id)
            LOOP
                UPDATE saldos_por_lote SET quantidade = quantidade + v_detalhe.quantidade
                 WHERE produto_id = v_detalhe.produto_id AND lote = v_detalhe.lote AND deposito_id = v_mov.deposito_id;
            END LOOP;
        END IF;

        v_n := v_n + 1;
    END LOOP;

    RETURN jsonb_build_object('success', true, 'movimentacoes_estornadas', v_n);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- estornar_trato(uuid,uuid,text)
CREATE OR REPLACE FUNCTION public.estornar_trato(p_tenant_id uuid, p_trato_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje        DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_fazenda     UUID;
    v_dieta_nome  TEXT;
    v_snap        JSONB;
    v_n_nutri     INT;
    v_n_mov       INT := 0;
    m             RECORD;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    -- A matriz de perfis só era conferida na tela; aqui o servidor também exige
    -- a permissão de exclusão do módulo (quem chama a RPC direto não a burla).
    IF NOT public.fn_pode_modulo('bovinocultura_nutricao', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para estornar tratos.';
    END IF;
    IF p_trato_id IS NULL THEN
        RAISE EXCEPTION 'Informe o trato a estornar.';
    END IF;
    IF p_motivo IS NULL OR length(btrim(p_motivo)) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).';
    END IF;

    -- Trava as linhas do trato: dois estornos simultâneos não devolvem o estoque duas vezes.
    PERFORM 1 FROM nutricao_animais
     WHERE tenant_id = v_auth_tenant AND trato_id = p_trato_id
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Trato não encontrado ou já estornado.';
    END IF;

    SELECT n.fazenda_id, d.nome INTO v_fazenda, v_dieta_nome
      FROM nutricao_animais n LEFT JOIN dietas d ON d.id = n.dieta_id
     WHERE n.tenant_id = v_auth_tenant AND n.trato_id = p_trato_id
     LIMIT 1;

    SELECT jsonb_build_object(
               'nutricao_animais', COALESCE((SELECT jsonb_agg(to_jsonb(n)) FROM nutricao_animais n
                                              WHERE n.tenant_id = v_auth_tenant AND n.trato_id = p_trato_id), '[]'::jsonb),
               'custos_animal',    COALESCE((SELECT jsonb_agg(to_jsonb(c)) FROM custos_animal c
                                              WHERE c.tenant_id = v_auth_tenant AND c.trato_id = p_trato_id), '[]'::jsonb),
               'movimentacoes',    COALESCE((SELECT jsonb_agg(to_jsonb(x)) FROM movimentacoes_estoque x
                                              WHERE x.tenant_id = v_auth_tenant AND x.tipo = 'SAIDA'
                                                AND x.observacao = 'trato_id:' || p_trato_id::TEXT), '[]'::jsonb)
           ) INTO v_snap;

    -- Devolve ao estoque exatamente o que saiu (mesma quantidade, mesmo depósito,
    -- mesmo custo): a média ponderada do depósito não se altera.
    FOR m IN
        SELECT x.produto_id, x.deposito_id, x.fazenda_id, x.quantidade, x.custo_unitario
          FROM movimentacoes_estoque x
         WHERE x.tenant_id = v_auth_tenant
           AND x.tipo = 'SAIDA'
           AND x.observacao = 'trato_id:' || p_trato_id::TEXT
    LOOP
        BEGIN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel, observacao
            ) VALUES (
                v_auth_tenant, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
                m.quantidade, m.custo_unitario, v_hoje,
                'Estorno de Trato Animal [Dieta: ' || COALESCE(v_dieta_nome, '?') || ']',
                'Sistema Automático',
                'estorno_trato_id:' || p_trato_id::TEXT || ' | ' || left(btrim(p_motivo), 200)
            );
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM LIKE '%imutável%' THEN
                RAISE EXCEPTION 'Não foi possível estornar: o histórico de estoque desse insumo já tem movimentações posteriores e é imutável. Faça um ajuste de inventário.';
            END IF;
            RAISE;
        END;
        v_n_mov := v_n_mov + 1;
    END LOOP;

    INSERT INTO nutricao_estornos (tenant_id, fazenda_id, trato_id, motivo, snapshot)
    VALUES (v_auth_tenant, v_fazenda, p_trato_id, btrim(p_motivo), v_snap);

    DELETE FROM custos_animal WHERE tenant_id = v_auth_tenant AND trato_id = p_trato_id;
    DELETE FROM nutricao_animais WHERE tenant_id = v_auth_tenant AND trato_id = p_trato_id;
    GET DIAGNOSTICS v_n_nutri = ROW_COUNT;

    RETURN jsonb_build_object('estornado', TRUE, 'registros', v_n_nutri, 'movimentacoes_devolvidas', v_n_mov);
END;
$function$;

-- executar_etapa_protocolo(uuid,uuid,uuid,date,text,uuid[],jsonb,jsonb,jsonb,boolean,jsonb)
CREATE OR REPLACE FUNCTION public.executar_etapa_protocolo(p_etapa_id uuid, p_tenant_id uuid, p_fazenda_id uuid, p_data_realizada date, p_notas text, p_aplicados uuid[], p_pulados jsonb DEFAULT '[]'::jsonb, p_resultados jsonb DEFAULT '{}'::jsonb, p_farmacos jsonb DEFAULT NULL::jsonb, p_reagendar boolean DEFAULT false, p_ia jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant        uuid := p_tenant_id;
    v_hoje          date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_etapa         RECORD;
    v_ativos        uuid[];
    v_aplicados     uuid[];
    v_pulados_ids   uuid[];
    v_animal        uuid;
    v_tipo_evento   text;
    v_diag          boolean;
    v_res           text;
    v_motivo        text;
    v_n             int;
    v_cobertura     date;
    v_farm          jsonb;
    v_payload       json;
    v_fazenda       uuid;
    v_restantes     int;
    v_ativos_rest   int;
    v_concluido     boolean := false;
    v_ref           text;
    v_dias_gest     int;
    v_touro         text;
    v_partida       text;
    v_tec_ia        text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para executar etapas de protocolo.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT e.id, e.protocolo_id, e.nome_etapa, e.dia_relativo, e.data_prevista, e.tipo_acao,
           e.obrigatorio, e.ordem, e.status AS etapa_status, e.farmacos,
           p.nome AS prot_nome, p.status AS prot_status, p.fazenda_id AS prot_fazenda,
           p.tecnico_resp, p.data_inicio AS prot_inicio
      INTO v_etapa
      FROM protocolo_etapas e
      JOIN protocolos_reprodutivos p ON p.id = e.protocolo_id
     WHERE e.id = p_etapa_id AND p.tenant_id = v_tenant
       FOR UPDATE OF e;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Etapa não encontrada.';
    END IF;
    IF v_etapa.prot_status <> 'ativo' THEN
        RAISE EXCEPTION 'O protocolo não está ativo (status: %).', v_etapa.prot_status;
    END IF;
    IF v_etapa.etapa_status <> 'pendente' THEN
        RAISE EXCEPTION 'Etapa já foi executada ou cancelada por outro usuário.';
    END IF;
    IF p_data_realizada IS NULL THEN
        RAISE EXCEPTION 'Informe a data de realização.';
    END IF;
    IF p_data_realizada > v_hoje THEN
        RAISE EXCEPTION 'Data futura não permitida (%). Execute a etapa no dia em que ela acontecer.', p_data_realizada;
    END IF;
    IF p_data_realizada < v_etapa.prot_inicio THEN
        RAISE EXCEPTION 'A data de realização não pode ser anterior ao início do protocolo (%).', v_etapa.prot_inicio;
    END IF;
    IF EXISTS (SELECT 1 FROM protocolo_etapas x
                WHERE x.protocolo_id = v_etapa.protocolo_id AND x.ordem < v_etapa.ordem
                  AND x.status = 'pendente' AND x.obrigatorio) THEN
        RAISE EXCEPTION 'Execute antes as etapas anteriores do protocolo.';
    END IF;

    v_fazenda := COALESCE(p_fazenda_id, v_etapa.prot_fazenda);
    -- Dados da inseminação (só etapa de IA): touro, partida do sêmen e inseminador de verdade.
    -- Sem eles o bezerro nascia sem pai e não havia como medir concepção por touro/partida.
    IF v_etapa.tipo_acao = 'ia' AND p_ia IS NOT NULL AND jsonb_typeof(p_ia) = 'object' THEN
        v_touro   := NULLIF(btrim(COALESCE(p_ia->>'touro', '')), '');
        v_partida := NULLIF(btrim(COALESCE(p_ia->>'partida', '')), '');
        v_tec_ia  := NULLIF(btrim(COALESCE(p_ia->>'tecnico', '')), '');
        IF char_length(COALESCE(v_touro, '')) > 80 OR char_length(COALESCE(v_partida, '')) > 60
           OR char_length(COALESCE(v_tec_ia, '')) > 80 THEN
            RAISE EXCEPTION 'Touro, partida ou inseminador longo demais (máximo 80, 60 e 80 caracteres).';
        END IF;
    END IF;
    v_diag := v_etapa.tipo_acao = 'diagnostico';
    v_ref  := '[PROTOCOLO:' || v_etapa.protocolo_id || ']';
    v_tipo_evento := CASE v_etapa.tipo_acao WHEN 'ia' THEN 'IATF' WHEN 'diagnostico' THEN 'Palpação' ELSE 'Protocolo' END;

    -- Animal que saiu do rebanho (vendido, morto, excluído...) sai do protocolo: não entra na lista
    -- e não deixa agenda pendente para trás.
    UPDATE protocolo_animais pa
       SET status = 'excluido', motivo_saida = 'Saiu do rebanho', etapa_saida_id = p_etapa_id,
           observacoes = 'Saiu do rebanho antes da etapa "' || v_etapa.nome_etapa || '"'
      FROM animais a
     WHERE pa.protocolo_id = v_etapa.protocolo_id AND pa.status = 'ativo'
       AND a.id = pa.animal_id
       AND (a.deleted_at IS NOT NULL OR upper(COALESCE(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA'));
    UPDATE eventos_reprodutivos ev SET deleted_at = now()
     WHERE ev.tenant_id = v_tenant AND ev.deleted_at IS NULL AND COALESCE(ev.status, 'pending') <> 'completed'
       AND ev.protocolo_etapa_id IN (SELECT id FROM protocolo_etapas WHERE protocolo_id = v_etapa.protocolo_id)
       AND ev.animal_id IN (SELECT animal_id FROM protocolo_animais
                             WHERE protocolo_id = v_etapa.protocolo_id AND status = 'excluido'
                               AND etapa_saida_id = p_etapa_id AND motivo_saida = 'Saiu do rebanho');
    UPDATE sanidade s SET status = 'CANCELADO', updated_at = now()
     WHERE s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
       AND s.observacao LIKE '%' || v_ref || '%'
       AND s.animal_id IN (SELECT animal_id FROM protocolo_animais
                            WHERE protocolo_id = v_etapa.protocolo_id AND status = 'excluido'
                              AND etapa_saida_id = p_etapa_id AND motivo_saida = 'Saiu do rebanho');

    -- Animais ainda no protocolo × listas informadas.
    SELECT COALESCE(array_agg(pa.animal_id), ARRAY[]::uuid[]) INTO v_ativos
      FROM protocolo_animais pa WHERE pa.protocolo_id = v_etapa.protocolo_id AND pa.status = 'ativo';

    SELECT COALESCE(array_agg(DISTINCT x), ARRAY[]::uuid[]) INTO v_aplicados
      FROM unnest(COALESCE(p_aplicados, ARRAY[]::uuid[])) x WHERE x IS NOT NULL;
    SELECT COALESCE(array_agg(DISTINCT (e->>'animal_id')::uuid), ARRAY[]::uuid[]) INTO v_pulados_ids
      FROM jsonb_array_elements(COALESCE(NULLIF(p_pulados, 'null'::jsonb), '[]'::jsonb)) e
     WHERE NULLIF(e->>'animal_id', '') IS NOT NULL;

    IF EXISTS (SELECT 1 FROM unnest(v_aplicados) x WHERE x <> ALL (v_ativos))
       OR EXISTS (SELECT 1 FROM unnest(v_pulados_ids) x WHERE x <> ALL (v_ativos)) THEN
        RAISE EXCEPTION 'A lista contém animais que não estão mais ativos neste protocolo. Atualize a tela.';
    END IF;
    IF v_aplicados && v_pulados_ids THEN
        RAISE EXCEPTION 'Um animal não pode ser aplicado e pulado ao mesmo tempo.';
    END IF;
    IF EXISTS (SELECT 1 FROM unnest(v_ativos) x WHERE x <> ALL (v_aplicados) AND x <> ALL (v_pulados_ids)) THEN
        RAISE EXCEPTION 'Todos os animais ativos do protocolo precisam ser marcados como aplicados ou pulados.';
    END IF;

    -- Diagnóstico: resultado obrigatório por animal.
    IF v_diag THEN
        FOREACH v_animal IN ARRAY v_aplicados LOOP
            IF COALESCE(p_resultados->>(v_animal::text), '') NOT IN ('Prenha', 'Vazia') THEN
                RAISE EXCEPTION 'Informe o resultado (Prenha ou Vazia) de todos os animais diagnosticados.';
            END IF;
        END LOOP;
    END IF;

    -- Fármacos (etapa de fármaco): produto/dose do que foi realmente aplicado.
    IF v_etapa.tipo_acao = 'farmaco' THEN
        v_farm := CASE WHEN p_farmacos IS NOT NULL AND jsonb_typeof(p_farmacos) = 'array'
                            AND jsonb_array_length(p_farmacos) > 0
                       THEN p_farmacos ELSE v_etapa.farmacos END;
        IF cardinality(v_aplicados) > 0 AND (v_farm IS NULL OR jsonb_array_length(v_farm) = 0) THEN
            RAISE EXCEPTION 'Informe o fármaco (produto, dose e depósito) aplicado nesta etapa.';
        END IF;

        -- Lembretes PENDENTES desta etapa saem de cena (aplicados ganham registro real abaixo;
        -- pulados ficam cancelados). Só status: excluir logicamente exigiria permissão 'delete'.
        UPDATE sanidade s
           SET status = 'CANCELADO', updated_at = now()
         WHERE s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
           AND (s.observacao LIKE '%[ETAPA:' || p_etapa_id || ']%'
                OR (s.observacao LIKE '%' || v_ref || '%' AND s.observacao NOT LIKE '%[ETAPA:%'
                    AND s.titulo = v_etapa.nome_etapa));

        IF cardinality(v_aplicados) > 0 THEN
            IF v_fazenda IS NULL THEN
                RAISE EXCEPTION 'O protocolo não tem fazenda definida; selecione uma fazenda.';
            END IF;
            SELECT json_agg(json_build_object(
                       'animal_id',    a,
                       'titulo',       v_etapa.nome_etapa,
                       'tipo',         'medicamento',
                       'status',       'REALIZADO',
                       'data_manejo',  p_data_realizada,
                       'produto',      f->>'nome',
                       'produto_id',   NULLIF(f->>'produto_id', ''),
                       'dose',         NULLIF(btrim(COALESCE(f->>'dose', '') || ' ' || COALESCE(f->>'unidade', '')), ''),
                       'deposito_id',  NULLIF(f->>'deposito_id', ''),
                       'veterinario',  v_etapa.tecnico_resp,
                       'observacao',   'Protocolo Reprodutivo: ' || v_etapa.prot_nome || ' ' || v_ref
                                       || ' [ETAPA:' || p_etapa_id || '] (executada)'))
              INTO v_payload
              FROM unnest(v_aplicados) a
             CROSS JOIN jsonb_array_elements(v_farm) f
             WHERE btrim(COALESCE(f->>'nome', '')) <> '';
            IF v_payload IS NOT NULL THEN
                -- baixa de estoque, custo e carência por animal (mesma regra do manejo sanitário)
                PERFORM public.register_health_event(v_payload, v_tenant, v_fazenda);
            END IF;
        END IF;
    END IF;

    -- Aplicados: conclui o evento agendado ou cria o evento realizado.
    FOREACH v_animal IN ARRAY v_aplicados LOOP
        -- Gestação da RAÇA do animal (config da fazenda > referência > 285), igual à tela de Reprodução.
        SELECT public.fn_dias_gestacao(a.raca, v_tenant) INTO v_dias_gest FROM animais a WHERE a.id = v_animal;
        v_dias_gest := COALESCE(v_dias_gest, 285);
        v_res := CASE WHEN v_diag THEN p_resultados->>(v_animal::text) END;

        v_cobertura := NULL;
        IF v_diag AND v_res = 'Prenha' THEN
            SELECT max(ev.data_evento) INTO v_cobertura
              FROM eventos_reprodutivos ev
              JOIN protocolo_etapas pe ON pe.id = ev.protocolo_etapa_id
             WHERE ev.animal_id = v_animal AND ev.tenant_id = v_tenant AND ev.deleted_at IS NULL
               AND ev.tipo_evento IN ('IATF', 'Monta') AND COALESCE(ev.status, 'completed') = 'completed'
               AND pe.protocolo_id = v_etapa.protocolo_id AND ev.data_evento <= p_data_realizada;
        END IF;

        UPDATE eventos_reprodutivos
           SET status = 'completed',
               data_evento = p_data_realizada,
               resultado = COALESCE(v_res, resultado),
               data_cobertura = CASE WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada
                                     ELSE COALESCE(v_cobertura, data_cobertura) END,
               dias_gestacao = CASE WHEN v_cobertura IS NOT NULL THEN p_data_realizada - v_cobertura ELSE dias_gestacao END,
               data_parto_previsto = CASE WHEN v_cobertura IS NOT NULL THEN v_cobertura + v_dias_gest ELSE data_parto_previsto END,
               tecnico = COALESCE(v_tec_ia, tecnico, v_etapa.tecnico_resp),
               touro = COALESCE(v_touro, touro),
               partida_semen = COALESCE(v_partida, partida_semen)
         WHERE protocolo_etapa_id = p_etapa_id AND animal_id = v_animal AND tenant_id = v_tenant
           AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed';
        GET DIAGNOSTICS v_n = ROW_COUNT;

        IF v_n = 0 THEN
            INSERT INTO eventos_reprodutivos (
                tenant_id, fazenda_id, animal_id, protocolo_etapa_id, tipo_evento, data_evento,
                status, resultado, observacoes, tecnico, data_cobertura, dias_gestacao, data_parto_previsto,
                touro, partida_semen
            ) VALUES (
                v_tenant, v_fazenda, v_animal, p_etapa_id, v_tipo_evento, p_data_realizada,
                'completed', v_res,
                'Etapa "' || v_etapa.nome_etapa || '" do protocolo "' || v_etapa.prot_nome || '" ' || v_ref,
                COALESCE(v_tec_ia, v_etapa.tecnico_resp),
                CASE WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada ELSE v_cobertura END,
                CASE WHEN v_cobertura IS NOT NULL THEN p_data_realizada - v_cobertura END,
                CASE WHEN v_cobertura IS NOT NULL THEN v_cobertura + v_dias_gest END,
                v_touro, v_partida
            );
        END IF;

        IF v_diag THEN
            UPDATE protocolo_animais
               SET resultado_final = v_res, data_diagnostico = p_data_realizada
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;
            PERFORM public.recalcular_fase_reprodutiva(v_animal, v_tenant);
        END IF;
    END LOOP;

    -- Pulados: descarta o evento desta etapa; em etapa obrigatória o animal sai do protocolo
    -- (não recebe as etapas seguintes: vaca sem implante no D0 não deve receber D8/IA).
    FOREACH v_animal IN ARRAY v_pulados_ids LOOP
        SELECT NULLIF(btrim(e->>'motivo'), '') INTO v_motivo
          FROM jsonb_array_elements(COALESCE(NULLIF(p_pulados, 'null'::jsonb), '[]'::jsonb)) e
         WHERE (e->>'animal_id')::uuid = v_animal LIMIT 1;
        v_motivo := COALESCE(v_motivo, 'Outro');

        UPDATE eventos_reprodutivos SET deleted_at = now()
         WHERE protocolo_etapa_id = p_etapa_id AND animal_id = v_animal AND tenant_id = v_tenant
           AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed';

        IF v_etapa.obrigatorio THEN
            UPDATE protocolo_animais
               SET status = 'excluido', motivo_saida = v_motivo, etapa_saida_id = p_etapa_id,
                   observacoes = 'Pulado na etapa "' || v_etapa.nome_etapa || '" — motivo: ' || v_motivo
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;

            UPDATE eventos_reprodutivos SET deleted_at = now()
             WHERE animal_id = v_animal AND tenant_id = v_tenant AND deleted_at IS NULL
               AND COALESCE(status, 'pending') <> 'completed'
               AND protocolo_etapa_id IN (SELECT id FROM protocolo_etapas
                                           WHERE protocolo_id = v_etapa.protocolo_id AND ordem > v_etapa.ordem);

            UPDATE sanidade SET status = 'CANCELADO', updated_at = now()
             WHERE animal_id = v_animal AND tenant_id = v_tenant AND status = 'PENDENTE' AND deleted_at IS NULL
               AND observacao LIKE '%' || v_ref || '%';
        ELSE
            UPDATE protocolo_animais
               SET observacoes = 'Pulado (etapa opcional) "' || v_etapa.nome_etapa || '" — motivo: ' || v_motivo
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;
        END IF;
    END LOOP;

    -- Etapa realizada.
    UPDATE protocolo_etapas
       SET status = 'realizada', data_realizada = p_data_realizada, notas = NULLIF(btrim(COALESCE(p_notas, '')), '')
     WHERE id = p_etapa_id;

    -- Etapa atrasada: reagenda as seguintes mantendo os intervalos entre elas.
    IF p_reagendar AND p_data_realizada > v_etapa.data_prevista THEN
        UPDATE protocolo_etapas e
           SET data_prevista = GREATEST(p_data_realizada, p_data_realizada + (e.dia_relativo - v_etapa.dia_relativo))
         WHERE e.protocolo_id = v_etapa.protocolo_id AND e.status = 'pendente' AND e.ordem > v_etapa.ordem;

        UPDATE eventos_reprodutivos ev
           SET data_evento = e.data_prevista
          FROM protocolo_etapas e
         WHERE ev.protocolo_etapa_id = e.id AND e.protocolo_id = v_etapa.protocolo_id
           AND e.status = 'pendente' AND e.ordem > v_etapa.ordem
           AND ev.tenant_id = v_tenant AND ev.deleted_at IS NULL AND COALESCE(ev.status, 'pending') <> 'completed';

        UPDATE sanidade s
           SET data_manejo = e.data_prevista, updated_at = now()
          FROM protocolo_etapas e
         WHERE e.protocolo_id = v_etapa.protocolo_id AND e.status = 'pendente' AND e.ordem > v_etapa.ordem
           AND s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
           AND (s.observacao LIKE '%[ETAPA:' || e.id || ']%'
                OR (s.observacao LIKE '%' || v_ref || '%' AND s.observacao NOT LIKE '%[ETAPA:%'
                    AND s.titulo = e.nome_etapa));
    END IF;

    -- Conclusão do protocolo: última etapa feita ou nenhum animal restante.
    SELECT count(*) INTO v_restantes FROM protocolo_etapas
     WHERE protocolo_id = v_etapa.protocolo_id AND status = 'pendente';
    SELECT count(*) INTO v_ativos_rest FROM protocolo_animais
     WHERE protocolo_id = v_etapa.protocolo_id AND status = 'ativo';
    IF v_restantes = 0 OR v_ativos_rest = 0 THEN
        UPDATE protocolo_etapas SET status = 'cancelada'
         WHERE protocolo_id = v_etapa.protocolo_id AND status = 'pendente';
        UPDATE protocolos_reprodutivos
           SET status = 'concluido', data_conclusao = p_data_realizada
         WHERE id = v_etapa.protocolo_id;
        v_concluido := true;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'aplicados', cardinality(v_aplicados),
        'pulados', cardinality(v_pulados_ids),
        'protocolo_concluido', v_concluido
    );
END;
$function$;

-- fn_animais_vagas(uuid)
CREATE OR REPLACE FUNCTION public.fn_animais_vagas(p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_plano  text;
    v_limit  int;
    v_count  int;
BEGIN
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT t.plano INTO v_plano FROM public.tenants t WHERE t.id = p_tenant_id;
    IF v_plano IS NULL THEN
        RETURN jsonb_build_object('ilimitado', true);
    END IF;

    BEGIN
        SELECT sp.animals_limit INTO v_limit FROM public.saas_plans sp WHERE sp.name = v_plano LIMIT 1;
    EXCEPTION WHEN undefined_table OR undefined_column THEN
        v_limit := NULL;
    END;
    -- Mesma regra do gatilho enforce_tenant_animal_limit: sem limite cadastrado ou 0 = ilimitado.
    v_limit := coalesce(v_limit, 0);
    IF v_limit <= 0 THEN
        RETURN jsonb_build_object('ilimitado', true);
    END IF;
    v_limit := v_limit + public.fn_addon_total(p_tenant_id, 'animals');

    v_count := public.fn_animais_no_rebanho(p_tenant_id);

    RETURN jsonb_build_object('limite', v_limit, 'usados', v_count, 'vagas', greatest(v_limit - v_count, 0));
END;
$function$;

-- fn_categoria_financeira(uuid,text,text)
CREATE OR REPLACE FUNCTION public.fn_categoria_financeira(p_tenant uuid, p_nome text, p_cor text DEFAULT '#64748b'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_id   uuid;
    v_nome text := btrim(coalesce(p_nome, ''));
BEGIN
    IF p_tenant IS NULL OR v_nome = '' THEN
        RETURN NULL;
    END IF;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_gravar_cadastro_basico() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para criar categorias.' USING ERRCODE = '42501';
    END IF;

    SELECT c.id INTO v_id
      FROM categorias_sistema c
     WHERE c.tenant_id = p_tenant AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(v_nome)
     ORDER BY c.created_at
     LIMIT 1;
    IF v_id IS NOT NULL THEN
        RETURN v_id;
    END IF;

    -- Duas compras simultâneas não criam a categoria em dobro.
    PERFORM pg_advisory_xact_lock(hashtext('categoria_financeira:' || p_tenant::text || ':' || lower(v_nome)));
    SELECT c.id INTO v_id
      FROM categorias_sistema c
     WHERE c.tenant_id = p_tenant AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(v_nome)
     ORDER BY c.created_at
     LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO categorias_sistema (tenant_id, modulo, nome, cor, is_active, tipo_item)
        VALUES (p_tenant, 'financeiro', v_nome, p_cor, true, 'ambos')
        RETURNING id INTO v_id;
    END IF;
    RETURN v_id;
END;
$function$;

-- get_animais_em_carencia(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_animais_em_carencia(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(animal_id uuid, brinco text, lote_id uuid, fazenda_id uuid, manejo text, liberacao date, dias_restantes integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_auth_tenant uuid := p_tenant_id;
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Um registro por animal vivo (a liberação mais distante vence), ordenado de forma estável
    -- para a paginação por .range() não repetir/pular linhas.
    RETURN QUERY
    SELECT x.id, x.brinco::text, x.lote_id, x.fazenda_id, x.manejo, x.liberacao, (x.liberacao - v_hoje)::integer
      FROM (
          SELECT DISTINCT ON (a.id)
                 a.id, a.brinco, a.lote_id, a.fazenda_id, c.manejo, c.liberacao
            FROM public.fn_animais_em_carencia_abate(v_auth_tenant, v_hoje) c
            JOIN public.animais a
              ON a.id = c.animal_id
             AND a.tenant_id = v_auth_tenant
             AND a.deleted_at IS NULL
             AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
           WHERE (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
           ORDER BY a.id, c.liberacao DESC
      ) x
     ORDER BY x.liberacao, x.brinco, x.id;
END;
$function$;

-- get_animal_stats(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_animal_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT jsonb_build_object(
      'active',      COUNT(*) FILTER (WHERE status = 'ATIVO'),
      'quarantine',  COUNT(*) FILTER (WHERE status = 'QUARENTENA'),
      'dead',        COUNT(*) FILTER (WHERE status = 'MORTO'),
      'sold',        COUNT(*) FILTER (WHERE status = 'VENDIDO'),
      'slaughtered', COUNT(*) FILTER (WHERE status = 'ABATIDO'),
      'discarded',   COUNT(*) FILTER (WHERE status = 'DESCARTADO'),
      'lost',        COUNT(*) FILTER (WHERE status = 'EXTRAVIADO'),
      -- rebanho vivo na propriedade (inclui o que está embarcando/em trânsito)
      'total_live',  COUNT(*) FILTER (WHERE status IN ('ATIVO','QUARENTENA','EM_EMBARQUE','EM_TRANSITO')),
      'avg_weight',  COALESCE(
                       AVG(COALESCE(peso_atual, peso_inicial))
                         FILTER (WHERE status IN ('ATIVO','QUARENTENA')
                                   AND COALESCE(peso_atual, peso_inicial, 0) > 0),
                       0)
    ) INTO v_result
    FROM public.animais
    WHERE tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND deleted_at IS NULL;

    RETURN v_result;
END;
$function$;

-- get_dashboard_carencia_animais(uuid,uuid,integer)
CREATE OR REPLACE FUNCTION public.get_dashboard_carencia_animais(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_limite integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH rebanho AS (
        SELECT a.id, a.brinco, a.lote_id
          FROM public.animais a
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    manejos AS (
        SELECT s.id, s.animal_id, s.lote_id,
               COALESCE(NULLIF(s.produto, ''), s.titulo) AS manejo,
               (s.data_manejo
                + (GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) * interval '1 day'))::DATE
                 AS liberacao
          FROM public.sanidade s
         WHERE s.tenant_id = v_auth_tenant
           AND s.deleted_at IS NULL
           AND s.status = 'REALIZADO'
           AND GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) > 0
           AND s.data_manejo
               + (GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) * interval '1 day')
               >= CURRENT_DATE
    ),
    vinculos AS (
        SELECT m.animal_id, m.manejo, m.liberacao FROM manejos m WHERE m.animal_id IS NOT NULL
        UNION ALL
        SELECT sa.animal_id, m.manejo, m.liberacao
          FROM manejos m JOIN public.sanidade_animais sa ON sa.sanidade_id = m.id
        UNION ALL
        SELECT r.id, m.manejo, m.liberacao
          FROM manejos m JOIN rebanho r ON r.lote_id = m.lote_id
         WHERE m.animal_id IS NULL
           AND m.lote_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = m.id)
    ),
    por_animal AS (
        SELECT DISTINCT ON (r.id)
               r.id, r.brinco, v.manejo, v.liberacao
          FROM rebanho r
          JOIN vinculos v ON v.animal_id = r.id
         ORDER BY r.id, v.liberacao DESC
    )
    SELECT jsonb_build_object(
        'total', (SELECT COUNT(*) FROM por_animal),
        'animais', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'id', x.id,
                       'brinco', x.brinco,
                       'manejo', x.manejo,
                       'liberacao', x.liberacao,
                       'dias_restantes', (x.liberacao - CURRENT_DATE)
                   ) ORDER BY x.liberacao, x.brinco)
              FROM (SELECT * FROM por_animal ORDER BY liberacao, brinco LIMIT GREATEST(COALESCE(p_limite, 50), 1)) x
        ), '[]'::jsonb)
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

-- get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric)
CREATE OR REPLACE FUNCTION public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_preco_arroba numeric DEFAULT NULL::numeric, p_custo_fixo_dia numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_rend NUMERIC;
    v_fixo NUMERIC;
    v_result JSONB;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Custo e margem são dado financeiro: sem a permissão, nada é calculado nem devolvido.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    v_rend := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_fixo := GREATEST(COALESCE(p_custo_fixo_dia, 0), 0);

    WITH maq_lote AS (
        -- maquinário apontado por lote, rateado por cabeça-dia (animais presentes na data)
        SELECT v.animal_id, SUM(v.custo_rateado) AS por_cabeca
        FROM public.vw_frota_maquinario_animal v
        WHERE v.tenant_id = v_auth_tenant
        GROUP BY v.animal_id
    ),
    frete_lote AS (
        -- frete de transportadora (compra/interno) rateado por cabeça-dia
        SELECT v.animal_id, SUM(v.custo_rateado) AS por_cabeca
        FROM public.vw_frota_frete_animal v
        WHERE v.tenant_id = v_auth_tenant
        GROUP BY v.animal_id
    ),
    animal_custo AS (
        SELECT a.id,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               COALESCE(a.valor_compra, 0)
                 + COALESCE((SELECT SUM(c.valor_total_aplicado) FROM public.custos_animal c
                              WHERE c.animal_id = a.id AND c.tenant_id = v_auth_tenant), 0)
                 + COALESCE((SELECT SUM(sa.valor_total_aplicado) FROM public.sanidade_animais sa
                              WHERE sa.animal_id = a.id AND sa.tenant_id = v_auth_tenant), 0)
                 + COALESCE((SELECT m.por_cabeca FROM maq_lote m WHERE m.animal_id = a.id), 0)
                 + COALESCE((SELECT f.por_cabeca FROM frete_lote f WHERE f.animal_id = a.id), 0)
                 + (v_fixo * GREATEST((CURRENT_DATE - a.created_at::date), 0)) AS custo
        FROM public.animais a
        WHERE a.tenant_id = v_auth_tenant
          AND a.deleted_at IS NULL
          AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
          AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, (peso * v_rend / 100.0 / 15.0) AS arrobas
        FROM animal_custo
        WHERE peso > 0 AND custo > 0
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM base), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM base), 0),
        'custo_arroba',      (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM base),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base) END,
        'custo_frete_lotes', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),
        'custo_maquinario_lotes', COALESCE((SELECT SUM(ap.custo_total) FROM public.frota_apontamentos ap
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        'rendimento_pct',    v_rend,
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

-- get_dashboard_gmd(uuid,uuid,integer)
CREATE OR REPLACE FUNCTION public.get_dashboard_gmd(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_dias INT := GREATEST(COALESCE(p_dias, 30), 1);
    v_result JSONB;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH pares AS (
        SELECT p.animal_id,
               p.data_pesagem,
               p.peso - LAG(p.peso) OVER w                          AS ganho,
               (p.data_pesagem - LAG(p.data_pesagem) OVER w)        AS dias
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
         WHERE p.tenant_id = v_auth_tenant
           AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    validos AS (
        SELECT * FROM pares
         WHERE dias > 0
           AND data_pesagem >  v_hoje - v_dias
           AND data_pesagem <= v_hoje
           AND (ganho / dias::NUMERIC) BETWEEN -5 AND 5
    )
    SELECT jsonb_build_object(
        'gmd',         ROUND(SUM(ganho) / NULLIF(SUM(dias), 0)::NUMERIC, 3),
        'animais',     COUNT(DISTINCT animal_id),
        'intervalos',  COUNT(*),
        'dias_animal', COALESCE(SUM(dias), 0),
        'janela_dias', v_dias
    ) INTO v_result
    FROM validos;

    RETURN v_result;
END;
$function$;

-- get_dashboard_resumo(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_dashboard_resumo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH rebanho AS (
        SELECT a.id, a.lote_id, UPPER(a.status) AS status
        FROM public.animais a
        WHERE a.tenant_id = v_auth_tenant
          AND a.deleted_at IS NULL
          AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
          AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    manejos_em_carencia AS (
        SELECT s.id, s.animal_id, s.lote_id
        FROM public.sanidade s
        WHERE s.tenant_id = v_auth_tenant
          AND s.deleted_at IS NULL
          AND s.status = 'REALIZADO'
          AND GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) > 0
          AND s.data_manejo
              + (GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) * interval '1 day')
              >= CURRENT_DATE
    ),
    animais_em_carencia AS (
        -- animal direto no manejo
        SELECT m.animal_id AS animal_id FROM manejos_em_carencia m WHERE m.animal_id IS NOT NULL
        UNION
        -- animais tratados (sanidade_animais)
        SELECT sa.animal_id
        FROM manejos_em_carencia m
        JOIN public.sanidade_animais sa ON sa.sanidade_id = m.id
        UNION
        -- manejo de lote sem lista de animais: vale para o lote todo
        SELECT r.id
        FROM manejos_em_carencia m
        JOIN rebanho r ON r.lote_id = m.lote_id
        WHERE m.animal_id IS NULL
          AND m.lote_id IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = m.id)
    )
    SELECT jsonb_build_object(
        'cabecas',    (SELECT COUNT(*) FROM rebanho),
        'ativos',     (SELECT COUNT(*) FROM rebanho WHERE status = 'ATIVO'),
        'quarentena', (SELECT COUNT(*) FROM rebanho WHERE status = 'QUARENTENA'),
        'carencia_animais', (SELECT COUNT(*) FROM rebanho r WHERE r.id IN (SELECT animal_id FROM animais_em_carencia))
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

-- get_dashboard_silo(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_dashboard_silo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_estoque_kg NUMERIC := 0;
    v_sem_conversao INT := 0;
    v_consumo_total NUMERIC := 0;
    v_primeiro DATE;
    v_base_dias INT := 0;
    v_consumo_dia NUMERIC := 0;
    v_dias NUMERIC;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT COALESCE(SUM(pr.estoque_atual * public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg))
                    FILTER (WHERE public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg) IS NOT NULL), 0),
           COUNT(*) FILTER (WHERE public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg) IS NULL AND COALESCE(pr.estoque_atual, 0) > 0)
      INTO v_estoque_kg, v_sem_conversao
      FROM public.produtos pr
     WHERE pr.tenant_id = v_auth_tenant
       AND pr.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR pr.fazenda_id = p_fazenda_id)
       AND (pr.is_nutrition_feed = TRUE
            OR (SELECT cs.nome FROM public.categorias_sistema cs WHERE cs.id = pr.categoria_id) = 'Nutrição');

    SELECT COALESCE(SUM(c.quantidade_consumida), 0), MIN(c.data_consumo)
      INTO v_consumo_total, v_primeiro
      FROM public.custos_animal c
     WHERE c.tenant_id = v_auth_tenant
       AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
       AND c.data_consumo >  v_hoje - 14
       AND c.data_consumo <= v_hoje;

    IF v_primeiro IS NOT NULL AND v_consumo_total > 0 THEN
        -- Janela efetiva: quem começou a lançar há 3 dias não pode ter o consumo diluído em 14.
        v_base_dias := GREATEST(1, LEAST(14, v_hoje - v_primeiro + 1));
        v_consumo_dia := v_consumo_total / v_base_dias;
    END IF;

    v_dias := CASE WHEN v_consumo_dia > 0 AND v_estoque_kg > 0
                   THEN FLOOR(v_estoque_kg / v_consumo_dia) END;

    RETURN jsonb_build_object(
        'estoque_kg',          ROUND(v_estoque_kg, 1),
        'consumo_kg_dia',      ROUND(v_consumo_dia, 1),
        'base_dias',           v_base_dias,
        'dias',                v_dias,
        'produtos_sem_conversao', v_sem_conversao
    );
END;
$function$;

-- get_finance_summary(text,uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_finance_summary(p_table_name text, p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(status text, total_value numeric, record_count bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_tenant_id uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o resumo financeiro.' USING ERRCODE = '42501';
    END IF;
  -- 1. Whitelist de tabelas autorizadas para evitar injeções dinâmicas
  IF p_table_name NOT IN ('contas_pagar', 'contas_receber') THEN
    RAISE EXCEPTION 'A tabela % não é permitida para agregações financeiras.', p_table_name;
  END IF;

  -- 2. Busca o tenant_id associado ao usuário autenticado (auth.uid())
  v_user_tenant_id := auth_helpers.get_auth_tenant();

  -- 3. Validação de Segurança: Bloqueia caso o tenant_id solicitado seja diferente do tenant do usuário conectado
  IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
    RAISE EXCEPTION 'Acesso negado. Você só pode consultar resumos financeiros do seu próprio Tenant (Inquilino) ou de um cliente com acesso de suporte vigente.';
  END IF;

  -- 4. Executa a query dinâmica com segurança (utilizando %I e %L para prevenir injeções de SQL)
  RETURN QUERY EXECUTE format(
    'SELECT status, SUM(valor_total) as total_value, COUNT(*) as record_count 
     FROM %I 
     WHERE tenant_id = %L 
     AND (%L::uuid IS NULL OR fazenda_id = %L::uuid)
     GROUP BY status',
    p_table_name, p_tenant_id, p_fazenda_id, p_fazenda_id
  );
END;
$function$;

-- get_herd_total_weight(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_herd_total_weight(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant uuid;
    v_total numeric;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Última pesagem VÁLIDA de cada animal ATIVO (uma linha por animal).
    SELECT COALESCE(SUM(u.peso), 0)
      INTO v_total
      FROM (
        SELECT DISTINCT ON (p.animal_id) p.peso
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id
         WHERE p.tenant_id = v_auth_tenant
           AND p.deleted_at IS NULL
           AND a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND a.status = 'ATIVO'
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
         ORDER BY p.animal_id, p.data_pesagem DESC, p.created_at DESC
      ) u;

    RETURN v_total;
END;
$function$;

-- get_herd_weekly_performance(uuid,uuid,integer)
CREATE OR REPLACE FUNCTION public.get_herd_weekly_performance(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_days integer DEFAULT 30)
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_semanas INT;
    v_result JSON;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    v_semanas := CASE WHEN p_days >= 90 THEN 12 ELSE 6 END;

    WITH pares AS (
        SELECT p.animal_id,
               p.data_pesagem,
               (p.peso - LAG(p.peso) OVER w)
                 / NULLIF((p.data_pesagem - LAG(p.data_pesagem) OVER w), 0)::NUMERIC AS gmd
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
         WHERE p.tenant_id = v_auth_tenant
           AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    validos AS (
        SELECT animal_id, data_pesagem, gmd FROM pares
         WHERE gmd IS NOT NULL AND gmd BETWEEN -5 AND 5
    ),
    semanas AS (
        SELECT i, (v_hoje - 7 * (v_semanas - 1 - i)) AS fim
          FROM generate_series(0, v_semanas - 1) AS i
    )
    SELECT COALESCE(json_agg(q.item ORDER BY q.i), '[]'::json) INTO v_result
      FROM (
        SELECT s.i,
               json_build_object(
                   'label',   to_char(s.fim, 'DD/MM'),
                   'value',   ROUND(AVG(v.gmd)::NUMERIC, 3),
                   'animais', COUNT(DISTINCT v.animal_id)
               ) AS item
          FROM semanas s
          LEFT JOIN validos v
            ON v.data_pesagem >  s.fim - 7
           AND v.data_pesagem <= s.fim
         GROUP BY s.i, s.fim
      ) q;

    RETURN v_result;
END;
$function$;

-- get_lot_weight_performance(uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_lot_weight_performance(p_tenant_id uuid, p_lote_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant uuid;
    v_result json;
    -- Mesmo limite de utils/zootecnia.ts (GMD_MAX_PLAUSIVEL), em kg/dia.
    c_gmd_max constant numeric := 3;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH janela AS (
        SELECT
            p.animal_id,
            p.peso,
            p.data_pesagem,
            p.created_at,
            LAG(p.peso)         OVER w AS peso_anterior,
            LAG(p.data_pesagem) OVER w AS data_anterior
        FROM public.pesagens p
        WHERE p.tenant_id = v_auth_tenant
          AND p.deleted_at IS NULL
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    ultima AS (
        SELECT DISTINCT ON (j.animal_id)
            j.animal_id,
            j.peso,
            CASE
                WHEN j.peso_anterior IS NOT NULL AND j.data_pesagem > j.data_anterior
                THEN (j.peso - j.peso_anterior) / (j.data_pesagem - j.data_anterior)::numeric
                ELSE NULL
            END AS gmd
        FROM janela j
        ORDER BY j.animal_id, j.data_pesagem DESC, j.created_at DESC
    ),
    lote AS (
        SELECT
            u.animal_id,
            a.brinco,
            a.nome,
            a.raca,
            u.peso,
            u.gmd
        FROM ultima u
        JOIN public.animais a ON a.id = u.animal_id
        WHERE a.tenant_id = v_auth_tenant
          AND a.deleted_at IS NULL
          AND a.status = 'ATIVO'
          AND (p_lote_id    IS NULL OR a.lote_id    = p_lote_id)
          AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    stats AS (
        SELECT
            COUNT(*)                                        AS total_animais,
            COALESCE(AVG(peso), 0)                          AS avg_weight,
            COALESCE(AVG(gmd) FILTER (WHERE ABS(gmd) <= c_gmd_max), 0) AS avg_gmd,
            MODE() WITHIN GROUP (ORDER BY raca)             AS dominant_breed,
            COUNT(*) FILTER (WHERE peso <  350)             AS count_light,
            COUNT(*) FILTER (WHERE peso >= 350 AND peso < 450) AS count_recria,
            COUNT(*) FILTER (WHERE peso >= 450 AND peso < 520) AS count_termination,
            COUNT(*) FILTER (WHERE peso >= 520)             AS count_ready
        FROM lote
    ),
    top5 AS (
        SELECT COALESCE(json_agg(t), '[]'::json) AS arr
        FROM (
            SELECT animal_id, brinco, raca, nome, gmd, peso
            FROM lote
            WHERE gmd IS NOT NULL AND ABS(gmd) <= c_gmd_max
            ORDER BY gmd DESC
            LIMIT 5
        ) t
    )
    SELECT json_build_object(
        'avgWeight',     s.avg_weight,
        'avgGmd',        s.avg_gmd,
        'totalCount',    s.total_animais,
        'dominantBreed', s.dominant_breed,
        'topPerformers', top5.arr,
        'classes', json_build_object(
            'light',       s.count_light,
            'recria',      s.count_recria,
            'termination', s.count_termination,
            'ready',       s.count_ready
        )
    )
    INTO v_result
    FROM stats s, top5;

    RETURN v_result;
END;
$function$;

-- get_paddock_lotation_summary(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH pastos_ativos AS (
      SELECT p.id, p.area, p.status, p.capacidade_ua
      FROM public.pastos p
      WHERE p.tenant_id = v_auth_tenant
        AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        AND p.deleted_at IS NULL
    ),
    animais_ativos AS (
      SELECT a.pasto_id,
             CASE WHEN COALESCE(a.peso_atual, 0) > 0 THEN a.peso_atual / 450.0 ELSE 1 END AS ua
      FROM public.animais a
      WHERE a.tenant_id = v_auth_tenant
        AND a.deleted_at IS NULL
        AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
        AND a.pasto_id IN (SELECT id FROM pastos_ativos)
    )
    SELECT jsonb_build_object(
      'pastos_total',    (SELECT COUNT(*) FROM pastos_ativos),
      'area_total',      COALESCE((SELECT SUM(area) FROM pastos_ativos), 0),
      'ua_total',        COALESCE((SELECT SUM(ua) FROM animais_ativos), 0),
      'cabecas_total',   (SELECT COUNT(*) FROM animais_ativos),
      'media_lotacao',   COALESCE((SELECT SUM(ua) FROM animais_ativos)
                                  / NULLIF((SELECT SUM(area) FROM pastos_ativos WHERE area > 0), 0), 0),
      'capacidade_total', COALESCE((SELECT SUM(area * COALESCE(NULLIF(capacidade_ua, 0), 1.0)) FROM pastos_ativos), 0),
      'pastos_descanso', (SELECT COUNT(*) FROM pastos_ativos WHERE status = 'resting'),
      'pastos_reforma',  (SELECT COUNT(*) FROM pastos_ativos WHERE status = 'em_reforma')
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

-- get_reproductive_stats(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_reproductive_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT jsonb_build_object(
      'eventos_total', COUNT(*),
      'ias_mes', COUNT(*) FILTER (WHERE tipo_evento='IATF' AND data_evento >= date_trunc('month',CURRENT_DATE)),
      'taxa_sucesso', ROUND(100.0*COUNT(*) FILTER (WHERE resultado='Positivo') / NULLIF(COUNT(*) FILTER (WHERE resultado IS NOT NULL),0),1)
    ) INTO v_result
    FROM public.eventos_reprodutivos
    WHERE tenant_id = v_auth_tenant AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    RETURN v_result;
END;
$function$;

-- get_saldo_insumos_deposito(uuid,uuid,uuid[])
CREATE OR REPLACE FUNCTION public.get_saldo_insumos_deposito(p_tenant_id uuid, p_deposito_id uuid, p_produto_ids uuid[])
 RETURNS TABLE(produto_id uuid, saldo numeric, unidade text, fator_kg numeric, saldo_kg numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o saldo de insumos.' USING ERRCODE = '42501';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    RETURN QUERY
    SELECT
        p.id,
        COALESCE(s.saldo, 0),
        p.unidade_medida,
        public.fn_fator_kg_produto(p.unidade_medida, p.peso_unitario_kg),
        COALESCE(s.saldo, 0) * public.fn_fator_kg_produto(p.unidade_medida, p.peso_unitario_kg)
    FROM produtos p
    LEFT JOIN LATERAL (
        SELECT SUM(
            CASE
                WHEN m.tipo = 'ENTRADA'                      THEN m.quantidade
                WHEN m.tipo = 'AJUSTE' AND m.quantidade > 0  THEN m.quantidade
                WHEN m.tipo = 'SAIDA'                        THEN -m.quantidade
                WHEN m.tipo = 'TRANSFERENCIA'                THEN -m.quantidade
                ELSE 0
            END
        ) AS saldo
        FROM movimentacoes_estoque m
        WHERE m.tenant_id = v_auth_tenant
          AND m.produto_id = p.id
          AND m.deposito_id = p_deposito_id
    ) s ON TRUE
    WHERE p.tenant_id = v_auth_tenant
      AND p.id = ANY (p_produto_ids);
END;
$function$;

-- get_sanitary_coverage(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_sanitary_coverage(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_total INT := 0;
    v_vacinados INT := 0;
    v_ua NUMERIC := 0;
    v_custo_mes NUMERIC := 0;
    v_aplicacoes_mes INT := 0;
    v_mes DATE := date_trunc('month', CURRENT_DATE)::date;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT COUNT(*),
           COALESCE(SUM(COALESCE(NULLIF(a.peso_atual, 0), 450) / 450.0), 0),
           COUNT(*) FILTER (WHERE EXISTS (
               SELECT 1 FROM sanidade s
               WHERE s.tenant_id = v_auth_tenant
                 AND s.deleted_at IS NULL
                 AND s.status = 'REALIZADO'
                 AND lower(COALESCE(s.tipo, '')) = 'vacina'
                 AND s.data_manejo >= CURRENT_DATE - INTERVAL '365 days'
                 AND (
                       s.animal_id = a.id
                    OR EXISTS (SELECT 1 FROM sanidade_animais sa
                               WHERE sa.sanidade_id = s.id AND sa.animal_id = a.id)
                    OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id
                        AND NOT EXISTS (SELECT 1 FROM sanidade_animais sa2 WHERE sa2.sanidade_id = s.id))
                 )
           ))
    INTO v_total, v_ua, v_vacinados
    FROM animais a
    WHERE a.tenant_id = v_auth_tenant
      AND a.deleted_at IS NULL
      AND a.status IN ('ATIVO', 'QUARENTENA')
      AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id);

    SELECT COUNT(*) INTO v_aplicacoes_mes
    FROM sanidade s
    WHERE s.tenant_id = v_auth_tenant
      AND s.deleted_at IS NULL
      AND s.status = 'REALIZADO'
      AND s.data_manejo >= v_mes
      AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id);

    SELECT COALESCE(SUM(sa.valor_total_aplicado), 0) INTO v_custo_mes
    FROM sanidade_animais sa
    JOIN sanidade s ON s.id = sa.sanidade_id AND s.deleted_at IS NULL AND s.status = 'REALIZADO'
    WHERE sa.tenant_id = v_auth_tenant
      AND sa.data_aplicacao >= v_mes
      AND (p_fazenda_id IS NULL OR sa.fazenda_id = p_fazenda_id);

    RETURN jsonb_build_object(
        'cobertura',      CASE WHEN v_total > 0 THEN round(100.0 * v_vacinados / v_total, 1) ELSE 0 END,
        'aplicacoes_mes', v_aplicacoes_mes,
        'custo_ua',       CASE WHEN v_ua > 0 THEN round(v_custo_mes / v_ua, 2) ELSE 0 END,
        'animais_total',  v_total,
        'animais_vacinados', v_vacinados
    );
END;
$function$;

-- get_silo_autonomy(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_silo_autonomy(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    total_feed NUMERIC := 0;
    total_animals INT := 0;
    daily_consumption NUMERIC := 0;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT COALESCE(SUM(estoque_atual), 0)
    INTO total_feed
    FROM produtos
    WHERE tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND (is_nutrition_feed = true OR (SELECT nome FROM categorias_sistema WHERE id = categoria_id) = 'Nutrição');

    SELECT COUNT(id)
    INTO total_animals
    FROM animais
    WHERE tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND status = 'ATIVO';

    daily_consumption := total_animals * 10;

    IF daily_consumption > 0 AND total_feed > 0 THEN
        RETURN CEIL(total_feed / daily_consumption);
    ELSE
        RETURN 0;
    END IF;
END;
$function$;

-- get_tratos_resumo(uuid,uuid,uuid,integer,text)
CREATE OR REPLACE FUNCTION public.get_tratos_resumo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dieta_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 200, p_busca text DEFAULT NULL::text)
 RETURNS TABLE(trato_id uuid, created_at timestamp with time zone, data_consumo date, dieta_id uuid, dieta_nome text, lote_id uuid, lote_nome text, animal_id uuid, brinco text, raca text, deposito_id uuid, deposito_nome text, animais bigint, quantidade_kg numeric, valor_total numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_busca TEXT;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    v_busca := NULLIF(btrim(COALESCE(p_busca, '')), '');

    RETURN QUERY
    SELECT
        n.trato_id,
        n.created_at,
        n.data_consumo,
        n.dieta_id,
        d.nome,
        n.lote_id,
        l.nome,
        CASE WHEN n.lote_id IS NULL THEN n.animal_id END,
        CASE WHEN n.lote_id IS NULL THEN a.brinco END,
        CASE WHEN n.lote_id IS NULL THEN a.raca END,
        n.deposito_id,
        dp.nome,
        COUNT(*)::BIGINT,
        COALESCE(SUM(n.quantidade_kg), 0),
        COALESCE(SUM(n.valor_total_consumido), 0)
    FROM nutricao_animais n
    LEFT JOIN dietas d     ON d.id = n.dieta_id
    LEFT JOIN lotes l      ON l.id = n.lote_id
    LEFT JOIN animais a    ON a.id = n.animal_id
    LEFT JOIN depositos dp ON dp.id = n.deposito_id
    WHERE n.tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
      AND (p_dieta_id IS NULL OR n.dieta_id = p_dieta_id)
      AND (v_busca IS NULL
           OR d.nome   ILIKE '%' || v_busca || '%'
           OR l.nome   ILIKE '%' || v_busca || '%'
           OR a.brinco ILIKE '%' || v_busca || '%')
    GROUP BY n.trato_id, n.created_at, n.data_consumo, n.dieta_id, d.nome, n.lote_id, l.nome,
             CASE WHEN n.lote_id IS NULL THEN n.animal_id END,
             CASE WHEN n.lote_id IS NULL THEN a.brinco END,
             CASE WHEN n.lote_id IS NULL THEN a.raca END,
             n.deposito_id, dp.nome
    ORDER BY n.data_consumo DESC, n.created_at DESC
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 200), 1), 1000);
END;
$function$;

-- iniciar_protocolo_reprodutivo(uuid,uuid,uuid,text,text,date,text,text,date,text,jsonb,uuid[])
CREATE OR REPLACE FUNCTION public.iniciar_protocolo_reprodutivo(p_tenant_id uuid, p_farm_id uuid, p_template_id uuid, p_nome text, p_tipo text, p_data_inicio date, p_tecnico_resp text, p_touro_id text, p_data_fim_monta date, p_observacoes text, p_etapas jsonb, p_animais uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   uuid := p_tenant_id;
    v_protocolo_id  uuid;
    v_etapa         jsonb;
    v_animal_id     uuid;
    v_etapa_id      uuid;
    v_tipo_evento   text;
    v_ref_label     text;
    v_farmacos      jsonb;
    v_f             jsonb;
    v_prod          RECORD;
    v_produto_id    uuid;
    v_dose          text;
    v_tecnico       text := NULL;
    v_invalidos     text;
    v_conflito      text;
    v_total_animais int;
    v_inaptas       text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para iniciar protocolos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do protocolo.';
    END IF;
    IF p_farm_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM fazendas WHERE id = p_farm_id AND tenant_id = v_auth_tenant) THEN
        RAISE EXCEPTION 'Fazenda não pertence ao seu tenant.';
    END IF;

    v_tecnico := NULLIF(btrim(COALESCE(p_tecnico_resp, '')), '');
    p_etapas  := COALESCE(p_etapas, '[]'::jsonb);
    IF jsonb_typeof(p_etapas) <> 'array' OR jsonb_array_length(p_etapas) = 0 THEN
        RAISE EXCEPTION 'Informe ao menos uma etapa para o protocolo.';
    END IF;

    -- Seleção sem repetição e sem nulos.
    SELECT COALESCE(array_agg(DISTINCT x), ARRAY[]::uuid[]) INTO p_animais
      FROM unnest(COALESCE(p_animais, ARRAY[]::uuid[])) AS x WHERE x IS NOT NULL;
    v_total_animais := COALESCE(array_length(p_animais, 1), 0);
    IF v_total_animais = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal para o protocolo.';
    END IF;

    -- Serializa a criação de protocolos do tenant (evita o mesmo animal em dois protocolos
    -- ativos por requisições simultâneas).
    PERFORM pg_advisory_xact_lock(hashtext('protocolo_animais:' || v_auth_tenant::text));

    -- Só fêmeas vivas (ATIVO), não excluídas.
    SELECT string_agg(COALESCE(a.brinco, sel.id::text), ', ' ORDER BY COALESCE(a.brinco, sel.id::text))
      INTO v_invalidos
      FROM unnest(p_animais) sel(id)
      LEFT JOIN animais a ON a.id = sel.id AND a.tenant_id = v_auth_tenant
     WHERE a.id IS NULL
        OR a.deleted_at IS NOT NULL
        OR upper(COALESCE(a.status, '')) <> 'ATIVO'
        OR upper(COALESCE(a.sexo::text, '')) NOT IN ('F', 'FEMEA', 'FÊMEA');
    IF v_invalidos IS NOT NULL THEN
        RAISE EXCEPTION 'Só fêmeas ATIVAS (não excluídas) entram no protocolo. Remova da seleção: %', v_invalidos;
    END IF;

    -- Já em outro protocolo ativo.
    SELECT string_agg(DISTINCT COALESCE(a.brinco, a.id::text), ', ')
      INTO v_conflito
      FROM protocolo_animais pa
      JOIN protocolos_reprodutivos p ON p.id = pa.protocolo_id
      JOIN animais a ON a.id = pa.animal_id
     WHERE pa.animal_id = ANY (p_animais)
       AND pa.status = 'ativo'
       AND p.status = 'ativo'
       AND p.tenant_id = v_auth_tenant;
    IF v_conflito IS NOT NULL THEN
        RAISE EXCEPTION 'Estes animais já participam de outro protocolo ativo: %', v_conflito;
    END IF;

    -- Aptidão reprodutiva: prenha, recém-parida ou novilha abaixo do mínimo não entra em
    -- protocolo hormonal (prostaglandina em fêmea prenha provoca aborto).
    v_inaptas := public.fn_matrizes_inaptas_mensagem(
        v_auth_tenant, p_animais,
        COALESCE(p_data_inicio, (now() AT TIME ZONE 'America/Sao_Paulo')::date),
        ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO']);
    IF v_inaptas IS NOT NULL THEN
        RAISE EXCEPTION 'Estas fêmeas não podem entrar no protocolo. % Remova-as da seleção ou corrija o histórico reprodutivo delas (toque "Vazia", parto ou aborto).', v_inaptas;
    END IF;

    INSERT INTO protocolos_reprodutivos (
        tenant_id, fazenda_id, template_id, nome, tipo, data_inicio, tecnico_resp,
        touro_id, data_fim_monta, observacoes, status
    ) VALUES (
        v_auth_tenant, p_farm_id, p_template_id, btrim(p_nome), COALESCE(NULLIF(btrim(COALESCE(p_tipo, '')), ''), 'IATF'),
        COALESCE(p_data_inicio, (now() AT TIME ZONE 'America/Sao_Paulo')::date), v_tecnico,
        NULLIF(btrim(COALESCE(p_touro_id, '')), ''), p_data_fim_monta,
        NULLIF(btrim(COALESCE(p_observacoes, '')), ''), 'ativo'
    ) RETURNING id INTO v_protocolo_id;

    v_ref_label := '[PROTOCOLO:' || v_protocolo_id || ']';

    FOR v_etapa IN SELECT * FROM jsonb_array_elements(p_etapas)
    LOOP
        IF btrim(COALESCE(v_etapa->>'nome_etapa', '')) = '' THEN
            RAISE EXCEPTION 'Toda etapa precisa de um nome.';
        END IF;
        IF (v_etapa->>'data_prevista') IS NULL THEN
            RAISE EXCEPTION 'A etapa "%" está sem data prevista.', v_etapa->>'nome_etapa';
        END IF;

        -- Fármacos planejados: normaliza e resolve o produto do estoque (id válido do tenant ou nome).
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
                   'nome',       btrim(f->>'nome'),
                   'dose',       NULLIF(btrim(COALESCE(f->>'dose', '')), ''),
                   'unidade',    NULLIF(btrim(COALESCE(f->>'unidade', '')), ''),
                   'produto_id', COALESCE(
                        (SELECT pr.id FROM produtos pr
                          WHERE pr.tenant_id = v_auth_tenant AND pr.deleted_at IS NULL
                            AND pr.id = NULLIF(f->>'produto_id', '')::uuid),
                        (SELECT pr.id FROM produtos pr
                          WHERE pr.tenant_id = v_auth_tenant AND pr.deleted_at IS NULL
                            AND lower(pr.nome) = lower(btrim(f->>'nome'))
                          ORDER BY pr.created_at LIMIT 1))
               )), '[]'::jsonb)
          INTO v_farmacos
          FROM jsonb_array_elements(COALESCE(v_etapa->'farmacos', '[]'::jsonb)) f
         WHERE btrim(COALESCE(f->>'nome', '')) <> '';

        INSERT INTO protocolo_etapas (
            protocolo_id, nome_etapa, dia_relativo, data_prevista, tipo_acao,
            instrucao, obrigatorio, ordem, status, farmacos
        ) VALUES (
            v_protocolo_id,
            btrim(v_etapa->>'nome_etapa'),
            COALESCE((v_etapa->>'dia_relativo')::int, 0),
            (v_etapa->>'data_prevista')::date,
            v_etapa->>'tipo_acao',
            v_etapa->>'instrucao',
            COALESCE((v_etapa->>'obrigatorio')::boolean, true),
            COALESCE((v_etapa->>'ordem')::int, 0),
            'pendente',
            v_farmacos
        ) RETURNING id INTO v_etapa_id;

        v_tipo_evento := CASE v_etapa->>'tipo_acao'
            WHEN 'ia' THEN 'IATF'
            WHEN 'diagnostico' THEN 'Palpação'
            ELSE NULL
        END;

        IF v_tipo_evento IS NOT NULL THEN
            INSERT INTO eventos_reprodutivos (
                tenant_id, fazenda_id, animal_id, protocolo_etapa_id, tipo_evento,
                data_evento, status, observacoes, tecnico
            )
            SELECT v_auth_tenant, p_farm_id, a, v_etapa_id, v_tipo_evento,
                   (v_etapa->>'data_prevista')::date, 'pending',
                   (v_etapa->>'nome_etapa') || ' — ' || v_ref_label, v_tecnico
              FROM unnest(p_animais) a;
        END IF;

        IF v_etapa->>'tipo_acao' = 'farmaco' THEN
            IF jsonb_array_length(v_farmacos) > 0 THEN
                FOR v_f IN SELECT * FROM jsonb_array_elements(v_farmacos)
                LOOP
                    v_produto_id := NULLIF(v_f->>'produto_id', '')::uuid;
                    SELECT nome,
                           COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0) AS abate,
                           COALESCE(carencia_leite_dias, 0) AS leite
                      INTO v_prod
                      FROM produtos WHERE id = v_produto_id;
                    v_dose := NULLIF(btrim(COALESCE(v_f->>'dose', '') || ' ' || COALESCE(v_f->>'unidade', '')), '');

                    INSERT INTO sanidade (
                        tenant_id, fazenda_id, animal_id, titulo, tipo, produto, produto_id, dose,
                        data_manejo, status, observacao, veterinario,
                        carencia_dias, carencia_abate_dias, carencia_leite_dias
                    )
                    SELECT v_auth_tenant, p_farm_id, a, btrim(v_etapa->>'nome_etapa'), 'medicamento',
                           COALESCE(v_prod.nome, v_f->>'nome'), v_produto_id, v_dose,
                           (v_etapa->>'data_prevista')::date, 'PENDENTE',
                           'Protocolo Reprodutivo: ' || btrim(p_nome) || ' ' || v_ref_label
                               || ' [ETAPA:' || v_etapa_id || ']',
                           v_tecnico,
                           COALESCE(v_prod.abate, 0), COALESCE(v_prod.abate, 0), COALESCE(v_prod.leite, 0)
                      FROM unnest(p_animais) a;
                END LOOP;
            ELSE
                -- Sem fármaco informado: mantém o lembrete da etapa (a execução pede o produto).
                INSERT INTO sanidade (
                    tenant_id, fazenda_id, animal_id, titulo, tipo, produto, data_manejo,
                    status, observacao, veterinario
                )
                SELECT v_auth_tenant, p_farm_id, a, btrim(v_etapa->>'nome_etapa'), 'medicamento',
                       NULLIF(SPLIT_PART(COALESCE(v_etapa->>'instrucao', ''), E'\n', 1), ''),
                       (v_etapa->>'data_prevista')::date, 'PENDENTE',
                       'Protocolo Reprodutivo: ' || btrim(p_nome) || ' ' || v_ref_label
                           || ' [ETAPA:' || v_etapa_id || ']',
                       v_tecnico
                  FROM unnest(p_animais) a;
            END IF;
        END IF;
    END LOOP;

    INSERT INTO protocolo_animais (protocolo_id, animal_id, lote_id, status)
    SELECT v_protocolo_id, a.id, a.lote_id, 'ativo'
      FROM animais a
     WHERE a.id = ANY (p_animais) AND a.tenant_id = v_auth_tenant;

    RETURN jsonb_build_object('success', true, 'protocolo_id', v_protocolo_id, 'animais', v_total_animais);
END;
$function$;

-- liberar_quarentena_vencida(uuid)
CREATE OR REPLACE FUNCTION public.liberar_quarentena_vencida(p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n    int  := 0;
BEGIN
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    -- Chamada ao abrir as telas: quem só lê não recebe erro, apenas não libera nada.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RETURN jsonb_build_object('liberados', 0, 'sem_permissao', true);
    END IF;

    UPDATE public.animais a
       SET status = 'ATIVO'
      FROM public.lotes_compra c
     WHERE a.tenant_id = p_tenant_id
       AND c.tenant_id = p_tenant_id
       AND a.lote_compra_id = c.id
       AND a.deleted_at IS NULL
       AND a.status = 'QUARENTENA'
       AND upper(coalesce(c.status, '')) IN ('CONCLUIDO', 'CONCLUÍDO')
       AND coalesce(c.exige_quarentena, false)
       AND c.data_chegada IS NOT NULL
       AND c.data_chegada + coalesce(c.dias_quarentena, 14) <= v_hoje
       -- outro bloqueio: evento sanitário de quarentena ainda em aberto para o animal
       AND NOT EXISTS (
            SELECT 1 FROM public.sanidade s
             WHERE s.animal_id = a.id AND s.deleted_at IS NULL
               AND upper(coalesce(s.tipo, '')) LIKE 'QUARENTENA%'
               AND upper(coalesce(s.status, '')) NOT IN ('REALIZADO', 'CANCELADO', 'CONCLUIDO'));
    GET DIAGNOSTICS v_n = ROW_COUNT;

    RETURN jsonb_build_object('liberados', v_n);
END;
$function$;

-- process_romaneio_embarque(jsonb,uuid,uuid)
CREATE OR REPLACE FUNCTION public.process_romaneio_embarque(p_payload jsonb, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   UUID;
    v_romaneio_id   UUID;
    v_item          JSONB;
    v_animal_id     UUID;
    v_animal_row    RECORD;
    v_tipo_destino  TEXT;
    v_comprador     TEXT;
    v_destino       TEXT;
    v_gta           TEXT;
    v_serie         TEXT;
    v_qtd           INT;
    v_distintos     INT;
    v_peso          NUMERIC;
    v_valor         NUMERIC;
    v_preco         NUMERIC;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para criar romaneios.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    v_tipo_destino := upper(coalesce(p_payload->>'tipo_destino', ''));
    IF v_tipo_destino NOT IN ('VENDA', 'ABATE', 'TRANSFERENCIA') THEN
        RAISE EXCEPTION 'Informe o tipo de destino do embarque (Venda, Abate ou Transferência).';
    END IF;

    v_comprador := nullif(btrim(p_payload->'formData'->>'comprador'), '');
    v_destino   := nullif(btrim(p_payload->'formData'->>'destino'), '');
    v_gta       := nullif(btrim(p_payload->'formData'->>'gta_numero'), '');
    v_serie     := nullif(btrim(p_payload->'formData'->>'gta_serie'), '');
    IF v_comprador IS NULL THEN RAISE EXCEPTION 'Informe o comprador / destinatário.'; END IF;
    IF v_destino   IS NULL THEN RAISE EXCEPTION 'Informe o destino do embarque.'; END IF;
    IF v_gta       IS NULL THEN RAISE EXCEPTION 'O número da GTA é obrigatório para confirmar o embarque.'; END IF;

    IF jsonb_typeof(p_payload->'composicaoCarga') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Selecione ao menos um animal para o embarque.';
    END IF;
    v_qtd := jsonb_array_length(p_payload->'composicaoCarga');
    IF v_qtd = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal para o embarque.';
    END IF;

    SELECT count(DISTINCT e->>'animal_id') INTO v_distintos
    FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e;
    IF v_distintos <> v_qtd THEN
        RAISE EXCEPTION 'A carga contém o mesmo animal mais de uma vez.';
    END IF;

    v_valor := (p_payload->>'valorTotal')::NUMERIC;
    v_preco := (p_payload->>'preco_por_arroba')::NUMERIC;
    IF v_valor IS NULL OR v_valor < 0 THEN
        RAISE EXCEPTION 'Valor estimado da carga inválido.';
    END IF;
    IF v_preco IS NULL OR v_preco < 0 THEN
        RAISE EXCEPTION 'Preço por arroba inválido.';
    END IF;

    IF EXISTS (
        SELECT 1 FROM romaneios r
        WHERE r.tenant_id = v_auth_tenant
          AND r.gta_numero = v_gta
          AND coalesce(r.gta_serie, '') = coalesce(v_serie, '')
          AND r.status <> 'Cancelado'
    ) THEN
        RAISE EXCEPTION 'Já existe um romaneio ativo com a GTA % (série %). Cancele-o antes de reaproveitar o número.',
            v_gta, coalesce(v_serie, '—');
    END IF;

    -- Validação + trava dos animais (ordem por id evita deadlock entre embarques simultâneos).
    FOR v_item IN
        SELECT e FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e
        ORDER BY e->>'animal_id'
    LOOP
        v_animal_id := (v_item->>'animal_id')::UUID;
        v_peso := (v_item->>'peso_kg')::NUMERIC;
        IF v_peso IS NULL OR v_peso <= 0 OR v_peso > 1500 THEN
            RAISE EXCEPTION 'Peso inválido para o animal % (informe entre 1 e 1500 kg).', v_item->>'brinco';
        END IF;

        SELECT id, brinco, status, lote_id, fazenda_id INTO v_animal_row
        FROM animais
        WHERE id = v_animal_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Animal % não encontrado neste tenant.', v_animal_id;
        END IF;
        IF v_animal_row.fazenda_id IS DISTINCT FROM p_fazenda_id THEN
            RAISE EXCEPTION 'O animal % (Brinco: %) pertence a outra fazenda e não pode ser embarcado aqui.',
                v_animal_id, v_animal_row.brinco;
        END IF;
        IF v_animal_row.status <> 'ATIVO' THEN
            RAISE EXCEPTION 'Animal % (Brinco: %) está com status % e não pode ser embarcado — só animais ATIVOS.',
                v_animal_id, v_animal_row.brinco, v_animal_row.status;
        END IF;

        IF v_tipo_destino IN ('ABATE', 'VENDA') AND EXISTS (
            SELECT 1 FROM sanidade s
            WHERE s.tenant_id = v_auth_tenant
              AND s.deleted_at IS NULL
              AND s.status = 'REALIZADO'
              AND GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) > 0
              AND s.data_manejo
                  + (GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) * interval '1 day')
                  >= CURRENT_DATE
              AND (
                    s.animal_id = v_animal_id
                 OR EXISTS (SELECT 1 FROM sanidade_animais sa
                            WHERE sa.sanidade_id = s.id AND sa.animal_id = v_animal_id)
                 OR (s.animal_id IS NULL
                     AND s.lote_id IS NOT NULL AND s.lote_id = v_animal_row.lote_id
                     AND NOT EXISTS (SELECT 1 FROM sanidade_animais sa2 WHERE sa2.sanidade_id = s.id))
              )
        ) THEN
            RAISE EXCEPTION 'Bloqueio sanitário: o animal % (Brinco: %) está em período de carência de abate ativo e não pode ser embarcado.',
                v_animal_id, v_animal_row.brinco;
        END IF;
    END LOOP;

    -- codigo fica por conta do default da coluna (RM-AAAA-NNNN); a GTA vai em gta_numero.
    INSERT INTO romaneios (
        tenant_id, fazenda_id, comprador, comprador_cnpj, destino,
        data, status, animais_qtd, valor_estimado, nfe, gta_numero, gta_serie,
        placa, motorista, preco_por_arroba, tipo_veiculo, observacoes,
        especie_id, aptidao_id, tipo_destino
    ) VALUES (
        v_auth_tenant,
        p_fazenda_id,
        v_comprador,
        nullif(btrim(p_payload->'formData'->>'comprador_cnpj'), ''),
        v_destino,
        COALESCE((p_payload->'formData'->>'data_embarque')::DATE, CURRENT_DATE),
        'Pendente',
        v_qtd,
        v_valor,
        nullif(btrim(p_payload->'formData'->>'nfe_numero'), ''),
        v_gta,
        v_serie,
        nullif(btrim(p_payload->'formData'->>'placa_veiculo'), ''),
        nullif(btrim(p_payload->'formData'->>'motorista'), ''),
        v_preco,
        COALESCE(nullif(p_payload->'formData'->>'tipo_veiculo', ''), 'TRUCK'),
        nullif(btrim(p_payload->'formData'->>'observacoes'), ''),
        p_payload->>'especie_id',
        p_payload->>'aptidao_id',
        v_tipo_destino
    ) RETURNING id INTO v_romaneio_id;

    FOR v_item IN SELECT e FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e
    LOOP
        INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque)
        VALUES (v_auth_tenant, v_romaneio_id, (v_item->>'animal_id')::UUID, (v_item->>'peso_kg')::NUMERIC);

        UPDATE animais
        SET status = 'EM_EMBARQUE', romaneio_id = v_romaneio_id
        WHERE id = (v_item->>'animal_id')::UUID AND tenant_id = v_auth_tenant AND status = 'ATIVO';
    END LOOP;

    -- Composição agregada (categoria + raça) para o PDF e o painel de detalhes.
    UPDATE romaneios r
    SET composicao_carga = (
        SELECT jsonb_agg(
                   jsonb_build_object(
                       'categoria',  g.categoria,
                       'raca',       g.raca,
                       'qtd',        g.qtd,
                       'peso_medio', g.peso_medio,
                       'peso_total', g.peso_total
                   )
                   ORDER BY g.qtd DESC, g.categoria
               )
        FROM (
            SELECT coalesce(a.categoria, 'Sem categoria') AS categoria,
                   coalesce(a.raca, 'Não informada')      AS raca,
                   count(*)                               AS qtd,
                   round(avg(ra.peso_embarque), 1)        AS peso_medio,
                   round(sum(ra.peso_embarque), 1)        AS peso_total
            FROM romaneios_animais ra
            JOIN animais a ON a.id = ra.animal_id
            WHERE ra.romaneio_id = v_romaneio_id
            GROUP BY 1, 2
        ) g
    )
    WHERE r.id = v_romaneio_id;

    RETURN v_romaneio_id;
END;
$function$;

-- register_health_event(json,uuid,uuid)
CREATE OR REPLACE FUNCTION public.register_health_event(p_payload json, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    item JSON;
    v_sanidade_id UUID;
    v_produto_id UUID;
    v_produto_nome TEXT;
    v_unidade TEXT;
    v_custo_medio NUMERIC;
    v_is_storable BOOLEAN;
    v_deposito_id UUID;
    v_animal RECORD;
    v_fase TEXT;
    v_dose NUMERIC;
    v_total_qty NUMERIC;
    v_status TEXT;
    v_data DATE;
    v_animal_id UUID;
    v_lote_id UUID;
    v_carencia_abate INT;
    v_carencia_leite INT;
    v_prod_abate INT;
    v_prod_leite INT;
    v_deposito_req UUID;
    v_validade DATE;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL
          AND current_setting('tauze.origem_reproducao', true) IS DISTINCT FROM '1'
          AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    FOR item IN SELECT * FROM json_array_elements(p_payload)
    LOOP
        v_status    := COALESCE(NULLIF(item->>'status', ''), 'REALIZADO');
        v_data      := (item->>'data_manejo')::DATE;
        v_animal_id := NULLIF(item->>'animal_id', '')::UUID;
        v_lote_id   := NULLIF(item->>'lote_id', '')::UUID;

        IF v_status NOT IN ('REALIZADO', 'PENDENTE') THEN
            RAISE EXCEPTION 'Status sanitário inválido: %. Use REALIZADO ou PENDENTE.', v_status;
        END IF;
        IF v_data IS NULL THEN
            RAISE EXCEPTION 'Informe a data do manejo sanitário.';
        END IF;
        IF v_status = 'REALIZADO' AND v_data > CURRENT_DATE THEN
            RAISE EXCEPTION 'Data futura não permitida para manejo REALIZADO (%). Use o status PENDENTE para agendar.', v_data;
        END IF;
        IF v_animal_id IS NULL AND v_lote_id IS NULL THEN
            RAISE EXCEPTION 'Informe o animal ou o lote alvo do manejo sanitário.';
        END IF;
        IF v_animal_id IS NOT NULL AND v_lote_id IS NOT NULL THEN
            RAISE EXCEPTION 'Informe apenas um alvo: animal OU lote.';
        END IF;
        IF v_animal_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL
        ) THEN
            RAISE EXCEPTION 'Animal não encontrado neste tenant.';
        END IF;
        IF v_lote_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM lotes WHERE id = v_lote_id AND tenant_id = v_auth_tenant
        ) THEN
            RAISE EXCEPTION 'Lote não encontrado neste tenant.';
        END IF;

        v_produto_id := NULLIF(item->>'produto_id', '')::UUID;
        v_produto_nome := item->>'produto';
        v_unidade := NULL;
        v_custo_medio := 0;
        v_is_storable := FALSE;
        v_deposito_id := NULL;
        v_prod_abate := 0;
        v_prod_leite := 0;

        IF v_produto_id IS NULL AND COALESCE(item->>'produto', '') <> '' THEN
            SELECT id INTO v_produto_id FROM produtos
            WHERE nome = (item->>'produto') AND tenant_id = v_auth_tenant AND deleted_at IS NULL
            ORDER BY created_at LIMIT 1;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            SELECT nome, custo_medio, is_storable,
                   COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un'),
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0),
                   COALESCE(carencia_leite_dias, 0)
            INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade, v_prod_abate, v_prod_leite
            FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Produto não encontrado neste tenant.';
            END IF;
            v_custo_medio := COALESCE(v_custo_medio, 0);
        END IF;

        -- Produto do estoque sem dose: a conversão devolvia "1 unidade" e baixava 1 frasco/litro/kg
        -- POR ANIMAL (300 cabeças = 300 frascos). Só vale para manejo realizado: o agendado pode
        -- ser completado na confirmação.
        IF v_status = 'REALIZADO' AND v_produto_id IS NOT NULL
           AND COALESCE(item->>'dose', '') !~ '[0-9]' THEN
            RAISE EXCEPTION 'Informe a dose do produto "%": sem ela o sistema baixaria 1 unidade do estoque por animal.',
                COALESCE(v_produto_nome, item->>'produto', '—') USING ERRCODE = 'P0001';
        END IF;

        -- Frasco vencido não pode ser aplicado: rastreabilidade do produto (lote e validade).
        v_validade := NULLIF(item->>'validade_produto', '')::DATE;
        IF v_status = 'REALIZADO' AND v_validade IS NOT NULL AND v_validade < v_data THEN
            RAISE EXCEPTION 'Frasco vencido: a validade informada (%) é anterior à data do manejo (%).',
                to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;

        v_carencia_abate := GREATEST(COALESCE(NULLIF(item->>'carencia_abate_dias', '')::INT, 0), v_prod_abate, 0);
        v_carencia_leite := GREATEST(COALESCE(NULLIF(item->>'carencia_leite_dias', '')::INT, 0), v_prod_leite, 0);

        v_deposito_req := NULLIF(item->>'deposito_id', '')::UUID;
        IF v_deposito_req IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM depositos
             WHERE id = v_deposito_req AND tenant_id = v_auth_tenant AND deleted_at IS NULL
               AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ) THEN
            RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
        END IF;

        INSERT INTO sanidade (
            tenant_id, fazenda_id, lote_id, animal_id, data_manejo,
            titulo, produto, produto_id, dose,
            tipo, status, veterinario, observacao,
            via_aplicacao, local_aplicacao, aplicador, receituario,
            data_revisao, temperatura_aplicacao, custo,
            carencia_dias, carencia_abate_dias, carencia_leite_dias,
            deposito_id, lote_produto, validade_produto, created_at, updated_at
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_lote_id, v_animal_id, v_data,
            item->>'titulo', item->>'produto', v_produto_id, item->>'dose',
            item->>'tipo', v_status,
            COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', '')),
            COALESCE(item->>'observacao', item->>'observacoes'),
            NULLIF(item->>'via_aplicacao', ''), NULLIF(item->>'local_aplicacao', ''),
            NULLIF(item->>'aplicador', ''), NULLIF(item->>'receituario', ''),
            NULLIF(item->>'data_revisao', '')::DATE, NULLIF(item->>'temperatura_aplicacao', ''),
            COALESCE(NULLIF(item->>'custo', '')::NUMERIC, 0),
            v_carencia_abate, v_carencia_abate, v_carencia_leite,
            v_deposito_req, NULLIF(btrim(item->>'lote_produto'), ''), v_validade, NOW(), NOW()
        ) RETURNING id INTO v_sanidade_id;

        IF v_status <> 'REALIZADO' THEN
            -- Agendado: já valida a conversão de unidade p/ o erro aparecer no agendamento,
            -- não só quando o manejo for confirmado.
            -- (peso fictício de 1 kg: aqui só interessa se a UNIDADE converte.)
            IF v_produto_id IS NOT NULL THEN
                PERFORM public.fn_dose_para_estoque(item->>'dose', v_unidade, 1, v_produto_nome);
            END IF;
            CONTINUE;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            v_deposito_req := NULLIF(item->>'deposito_id', '')::UUID;
            IF v_deposito_req IS NOT NULL THEN
                SELECT id INTO v_deposito_id
                FROM depositos
                WHERE id = v_deposito_req
                  AND tenant_id = v_auth_tenant
                  AND deleted_at IS NULL
                  AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL);
                IF v_deposito_id IS NULL THEN
                    RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
                END IF;
            ELSE
            SELECT id INTO v_deposito_id
            FROM depositos
            WHERE tenant_id = v_auth_tenant
              AND deleted_at IS NULL
              AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
            ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
            LIMIT 1;
            END IF;
        END IF;

        -- Custo pelo custo médio do produto NA DATA do manejo (lançamento retroativo). Sem histórico de
        -- entradas até a data, vale o custo atual (nunca recalcula com zero).
        v_retro := FALSE;
        IF v_produto_id IS NOT NULL AND v_data < v_hoje THEN
            SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
              FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_id, v_deposito_id, v_data) i;
            IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                v_custo_medio := v_cm_data;
                v_retro := TRUE;
            END IF;
        END IF;

        v_fase := 'RECRIA';
        v_total_qty := 0;
        IF v_lote_id IS NOT NULL THEN
            IF EXISTS (SELECT 1 FROM confinamento WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status <> 'archived' AND deleted_at IS NULL) THEN
                v_fase := 'CONFINAMENTO';
            END IF;

            IF NOT EXISTS (SELECT 1 FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant
                          AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
            LOOP
                v_dose := CASE WHEN v_produto_id IS NOT NULL
                               THEN public.fn_dose_para_estoque(item->>'dose', v_unidade, v_animal.peso_atual, v_produto_nome)
                               ELSE public.parse_dose_numeric(item->>'dose') END;
                v_total_qty := v_total_qty + v_dose;
                INSERT INTO sanidade_animais (
                    tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                    quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal.id, v_produto_id,
                    v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
                );
            END LOOP;
        ELSE
            SELECT peso_atual INTO v_dose FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque(item->>'dose', v_unidade, v_dose, v_produto_nome)
                           ELSE public.parse_dose_numeric(item->>'dose') END;
            v_total_qty := v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal_id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
            );
        END IF;

        -- O gatilho do INSERT em sanidade_animais grava o custo ATUAL do saldo: corrige para o custo da data
        -- (UPDATE só das colunas valor_* não dispara aquele gatilho) e pede à saída para manter o custo informado.
        IF v_retro THEN
            UPDATE sanidade_animais
               SET valor_unitario_aplicado = v_custo_medio,
                   valor_total_aplicado = COALESCE(quantidade_dose, 0) * v_custo_medio
             WHERE sanidade_id = v_sanidade_id AND tenant_id = v_auth_tenant;
            PERFORM set_config('tauze.manter_custo', '1', true);
        END IF;

        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, 'SAIDA',
                v_total_qty, v_custo_medio, v_data,
                'Manejo Sanitário [REF:' || v_sanidade_id || ']: ' || COALESCE(item->>'titulo', item->>'produto', 'Aplicação'),
                COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', ''), 'Sistema Automático')
            );
        END IF;

        PERFORM set_config('tauze.manter_custo', '', true);

        -- Custo TOTAL do manejo (soma dos animais atendidos); antes era o de um animal só.
        IF v_produto_id IS NOT NULL THEN
            UPDATE sanidade
               SET custo = COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                      WHERE sanidade_id = v_sanidade_id), custo)
             WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
        END IF;
    END LOOP;
END;
$function$;

-- register_pasture_renovation_step(json,uuid,uuid)
CREATE OR REPLACE FUNCTION public.register_pasture_renovation_step(p_payload json, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_reforma     JSON := p_payload->'reforma';
    v_etapa       JSON := p_payload->'nova_etapa';
    v_reforma_id  UUID;
    v_item        JSON;
    v_pasto_id    UUID := NULLIF(v_reforma->>'pasto_id', '')::UUID;
    v_fazenda_id  UUID;
    v_data_etapa  DATE := COALESCE(NULLIF(v_etapa->>'data_registro', '')::DATE, CURRENT_DATE);
    v_concluida   BOOLEAN := (v_reforma->>'status') = 'concluida';
BEGIN
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_pastos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: sem permissão de escrita em Bovinocultura.';
    END IF;

    IF v_pasto_id IS NULL THEN
        RAISE EXCEPTION 'Pasto não informado para a reforma.';
    END IF;

    -- A fazenda é a do PASTO (o cliente pode mandar NULL no modo global ou outra fazenda).
    SELECT fazenda_id INTO v_fazenda_id
    FROM pastos
    WHERE id = v_pasto_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Acesso Negado: pasto não pertence ao tenant da sessão.';
    END IF;
    v_fazenda_id := COALESCE(v_fazenda_id, p_fazenda_id);

    -- Reaproveita a reforma enviada; sem id, reaproveita a em andamento do pasto
    v_reforma_id := NULLIF(v_reforma->>'id', '')::UUID;
    IF v_reforma_id IS NULL THEN
        SELECT id INTO v_reforma_id
        FROM reformas_pasto
        WHERE pasto_id = v_pasto_id AND tenant_id = v_auth_tenant AND status = 'em_andamento'
        ORDER BY created_at DESC
        LIMIT 1;
    END IF;

    IF v_reforma_id IS NOT NULL THEN
        UPDATE reformas_pasto SET
            status            = COALESCE(NULLIF(v_reforma->>'status', ''), status),
            objetivo          = COALESCE(NULLIF(v_reforma->>'objetivo', ''), objetivo),
            analise_v_percent = COALESCE(NULLIF(v_reforma->>'analise_v_percent', '')::NUMERIC, analise_v_percent),
            analise_p_mgdm3   = COALESCE(NULLIF(v_reforma->>'analise_p_mgdm3', '')::NUMERIC, analise_p_mgdm3),
            analise_ca_cmolc  = COALESCE(NULLIF(v_reforma->>'analise_ca_cmolc', '')::NUMERIC, analise_ca_cmolc),
            foto_antes_url    = COALESCE(NULLIF(v_reforma->>'foto_antes_url', ''), foto_antes_url),
            foto_depois_url   = COALESCE(NULLIF(v_reforma->>'foto_depois_url', ''), foto_depois_url),
            observacoes       = COALESCE(NULLIF(v_reforma->>'observacoes', ''), observacoes),
            updated_at        = now()
        WHERE id = v_reforma_id AND tenant_id = v_auth_tenant AND pasto_id = v_pasto_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Reforma não encontrada para este pasto.';
        END IF;
    ELSE
        INSERT INTO reformas_pasto (
            pasto_id, tenant_id, fazenda_id, data_inicio, status, objetivo,
            analise_v_percent, analise_p_mgdm3, analise_ca_cmolc,
            foto_antes_url, foto_depois_url, observacoes
        ) VALUES (
            v_pasto_id, v_auth_tenant, v_fazenda_id,
            COALESCE(NULLIF(v_reforma->>'data_inicio', '')::DATE, v_data_etapa),
            COALESCE(NULLIF(v_reforma->>'status', ''), 'em_andamento'),
            NULLIF(v_reforma->>'objetivo', ''),
            NULLIF(v_reforma->>'analise_v_percent', '')::NUMERIC,
            NULLIF(v_reforma->>'analise_p_mgdm3', '')::NUMERIC,
            NULLIF(v_reforma->>'analise_ca_cmolc', '')::NUMERIC,
            NULLIF(v_reforma->>'foto_antes_url', ''),
            NULLIF(v_reforma->>'foto_depois_url', ''),
            NULLIF(v_reforma->>'observacoes', '')
        ) RETURNING id INTO v_reforma_id;
    END IF;

    INSERT INTO reforma_etapas (
        tenant_id, reforma_id, tipo_etapa, data_registro, maquina_id,
        horas_trabalhadas, custo_hora, itens_consumidos, custo_etapa, observacoes
    ) VALUES (
        v_auth_tenant, v_reforma_id, v_etapa->>'tipo_etapa', v_data_etapa,
        NULLIF(v_etapa->>'maquina_id', '')::UUID,
        NULLIF(v_etapa->>'horas_trabalhadas', '')::NUMERIC,
        NULLIF(v_etapa->>'custo_hora', '')::NUMERIC,
        COALESCE((v_etapa->'itens_consumidos')::JSONB, '[]'::JSONB),
        COALESCE(NULLIF(v_etapa->>'custo_etapa', '')::NUMERIC, 0),
        NULLIF(v_etapa->>'observacoes', '')
    );

    -- Baixa de estoque dos insumos (na data da etapa, na fazenda do pasto)
    IF json_typeof(v_etapa->'itens_consumidos') = 'array' THEN
        FOR v_item IN SELECT * FROM json_array_elements(v_etapa->'itens_consumidos')
        LOOP
            IF NULLIF(v_item->>'produto_id', '') IS NOT NULL THEN
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, v_fazenda_id, (v_item->>'produto_id')::UUID,
                    NULLIF(v_item->>'deposito_id', '')::UUID, 'SAIDA',
                    COALESCE(NULLIF(v_item->>'quantidade', '')::NUMERIC, 0),
                    COALESCE(NULLIF(v_item->>'valor_unitario', '')::NUMERIC, 0),
                    v_data_etapa, 'REFORMA_PASTO', 'Sistema Automático'
                );
            END IF;
        END LOOP;
    END IF;

    -- Custo acumulado e encerramento da reforma
    UPDATE reformas_pasto SET
        custo_total = COALESCE((SELECT SUM(custo_etapa) FROM reforma_etapas WHERE reforma_id = v_reforma_id), 0),
        data_fim    = CASE WHEN v_concluida THEN COALESCE(data_fim, v_data_etapa) ELSE data_fim END
    WHERE id = v_reforma_id AND tenant_id = v_auth_tenant;

    -- Reforma concluída libera o pasto em DESCANSO (estabelecimento da forrageira);
    -- a volta ao pastejo é decisão manual depois do descanso.
    IF v_concluida THEN
        UPDATE pastos SET status = 'resting' WHERE id = v_pasto_id AND tenant_id = v_auth_tenant;
    ELSE
        UPDATE pastos SET status = 'em_reforma' WHERE id = v_pasto_id AND tenant_id = v_auth_tenant;
    END IF;
END;
$function$;

-- register_reproduction_event(jsonb,uuid,text,jsonb,jsonb,uuid)
CREATE OR REPLACE FUNCTION public.register_reproduction_event(p_repro_payload jsonb, p_animal_id uuid, p_resultado text, p_produtos jsonb, p_insert_payload jsonb, p_event_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_event_id UUID := p_event_id;
    v_total_custo_repro NUMERIC := 0;
    v_produto JSONB;
    v_sanidade_id UUID;
    v_produto_db RECORD;
    v_custo_unit NUMERIC;
    v_qtd NUMERIC;
    v_tem_produtos BOOLEAN;
    v_substituir BOOLEAN := COALESCE((p_repro_payload->>'substituir_produtos')::BOOLEAN, false);
    v_fazenda UUID := NULLIF(p_insert_payload->>'fazenda_id', '')::UUID;
    v_tipo TEXT := p_repro_payload->>'tipo_evento';
    v_data_evento DATE := (p_repro_payload->>'data_evento')::DATE;
    v_dias INT := NULLIF(p_repro_payload->>'dias_gestacao', '')::INT;
    v_cobertura DATE := NULLIF(p_repro_payload->>'data_cobertura', '')::DATE;
    v_responsavel TEXT;
    v_animal RECORD;
    v_carencia INT;
    v_deposito UUID;
    v_is_storable BOOLEAN;
    v_prod_nome TEXT;
    v_inapta TEXT;
BEGIN
    -- PCT-03c: o tenant efetivo e o do payload quando informado (sessao de suporte), senao o do usuario; a guarda confere o acesso.
    v_auth_tenant := COALESCE((p_insert_payload->>'tenant_id')::UUID, auth_helpers.get_auth_tenant());
    p_produtos := COALESCE(p_produtos, '[]'::jsonb);
    v_tem_produtos := jsonb_array_length(p_produtos) > 0;
    v_responsavel := COALESCE(NULLIF(p_repro_payload->>'tecnico', ''), 'Sistema Automático');

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar eventos reprodutivos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);

    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(v_auth_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, brinco, sexo, status, deleted_at INTO v_animal
      FROM animais WHERE id = p_animal_id AND tenant_id = v_auth_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Acesso Negado: animal não pertence ao tenant da sessão.';
    END IF;
    -- Evento reprodutivo é da matriz: fêmea, e viva (animal vendido/morto/excluído não recebe
    -- lançamento novo; a edição de um evento antigo continua permitida).
    IF upper(COALESCE(v_animal.sexo::text, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN
        RAISE EXCEPTION 'O animal % não é fêmea: eventos reprodutivos só podem ser lançados para matrizes.', COALESCE(v_animal.brinco, p_animal_id::text);
    END IF;
    IF p_event_id IS NULL AND (v_animal.deleted_at IS NOT NULL
                               OR upper(COALESCE(v_animal.status, '')) NOT IN ('ATIVO', 'QUARENTENA')) THEN
        RAISE EXCEPTION 'O animal % não está mais no rebanho (status: %); não é possível lançar novo evento.',
            COALESCE(v_animal.brinco, p_animal_id::text), COALESCE(v_animal.status, 'excluído');
    END IF;

    IF v_data_evento IS NULL THEN
        RAISE EXCEPTION 'A data do evento é obrigatória.';
    END IF;

    -- Cobertura nova e concluída em matriz inapta. Antes só o formulário avisava (e só para
    -- prenhez); o lançamento em lote e qualquer outra tela passavam direto.
    --   Monta: recusa se o último diagnóstico é Prenha.
    --   IATF : também recusa recém-parida e novilha abaixo da idade/peso mínimos.
    -- Editar um evento antigo continua livre (p_event_id preenchido).
    IF p_event_id IS NULL
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND v_tipo IN ('IATF', 'Monta') THEN
        v_inapta := public.fn_matrizes_inaptas_mensagem(
            v_auth_tenant, ARRAY[p_animal_id], v_data_evento,
            CASE WHEN v_tipo = 'IATF'
                 THEN ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO']
                 ELSE ARRAY['PRENHA'] END);
        IF v_inapta IS NOT NULL THEN
            RAISE EXCEPTION 'Não é possível lançar % para esta matriz. % Corrija o histórico reprodutivo (toque "Vazia", parto ou aborto) antes de uma nova cobertura.',
                CASE WHEN v_tipo = 'IATF' THEN 'a inseminação' ELSE 'a monta' END, v_inapta;
        END IF;
    END IF;

    IF v_dias IS NOT NULL AND (v_dias < 0 OR v_dias > 300) THEN
        RAISE EXCEPTION 'Dias de gestação inválidos (0 a 300).';
    END IF;
    IF NULLIF(p_repro_payload->>'peso_nascimento', '') IS NOT NULL
       AND ((p_repro_payload->>'peso_nascimento')::NUMERIC <= 0 OR (p_repro_payload->>'peso_nascimento')::NUMERIC > 90) THEN
        RAISE EXCEPTION 'Peso ao nascer inválido (0 a 90 kg).';
    END IF;

    IF v_cobertura IS NULL THEN
        IF v_tipo IN ('IATF', 'Monta') THEN
            v_cobertura := v_data_evento;
        ELSIF v_tipo = 'Palpação' AND p_resultado = 'Prenha' THEN
            IF v_dias IS NOT NULL AND v_dias > 0 THEN
                v_cobertura := v_data_evento - v_dias;
            ELSE
                SELECT data_evento INTO v_cobertura
                  FROM eventos_reprodutivos
                 WHERE animal_id = p_animal_id
                   AND tenant_id = v_auth_tenant
                   AND deleted_at IS NULL
                   AND tipo_evento IN ('IATF', 'Monta')
                   AND COALESCE(status, 'completed') = 'completed'
                   AND data_evento <= v_data_evento
                   AND data_evento >= v_data_evento - 330
                   AND (v_event_id IS NULL OR id <> v_event_id)
                 ORDER BY data_evento DESC
                 LIMIT 1;
            END IF;
        END IF;
    END IF;

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Quantidade do fármaco deve ser maior que zero.';
            END IF;
            SELECT COALESCE(NULLIF(custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0),
                   is_storable, nome
              INTO v_custo_unit, v_is_storable, v_prod_nome
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Fármaco não encontrado no cadastro de produtos.';
            END IF;
            -- Baixa de estoque só acontece com depósito: sem ele o fármaco seria "aplicado" sem sair do estoque.
            IF v_is_storable = TRUE AND NULLIF(v_produto->>'deposito_id', '') IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito de onde sai o fármaco "%" para dar baixa no estoque.', COALESCE(v_prod_nome, 'selecionado');
            END IF;
            v_total_custo_repro := v_total_custo_repro + v_qtd * COALESCE(v_custo_unit, 0);
        END LOOP;
    END IF;

    IF v_event_id IS NOT NULL AND v_substituir THEN
        PERFORM public.reproducao_estornar_produtos(v_event_id, v_auth_tenant);
    END IF;

    IF v_event_id IS NOT NULL THEN
        UPDATE eventos_reprodutivos
        SET
            tipo_evento = v_tipo,
            status = p_repro_payload->>'status',
            resultado = p_repro_payload->>'resultado',
            ecc = NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            touro = p_repro_payload->>'touro',
            observacoes = p_repro_payload->>'observacoes',
            data_evento = v_data_evento,
            data_cobertura = v_cobertura,
            data_parto_previsto = NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            custo = CASE WHEN v_tem_produtos OR v_substituir THEN v_total_custo_repro ELSE custo END,
            dias_gestacao = v_dias,
            tecnico = p_repro_payload->>'tecnico',
            partida_semen = p_repro_payload->>'partida_semen',
            metodo_diagnostico = p_repro_payload->>'metodo_diagnostico',
            numero_fetos = p_repro_payload->>'numero_fetos',
            peso_nascimento = NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            retencao_placenta = COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            dificuldade_parto = NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            teat_sealant = COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            periodo_secagem = NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            sexo_cria = p_repro_payload->>'sexo_cria',
            id_cria = p_repro_payload->>'id_cria'
        WHERE id = v_event_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Evento reprodutivo não encontrado ou já excluído.';
        END IF;
    ELSE
        INSERT INTO eventos_reprodutivos (
            animal_id, tipo_evento, status, resultado, ecc, touro, observacoes,
            data_evento, data_cobertura, data_parto_previsto, custo,
            dias_gestacao, tecnico, partida_semen, metodo_diagnostico, numero_fetos,
            peso_nascimento, retencao_placenta, dificuldade_parto, teat_sealant,
            periodo_secagem, sexo_cria, id_cria,
            tenant_id, fazenda_id
        )
        VALUES (
            p_animal_id,
            v_tipo,
            COALESCE(p_repro_payload->>'status', 'completed'),
            p_repro_payload->>'resultado',
            NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            p_repro_payload->>'touro',
            p_repro_payload->>'observacoes',
            v_data_evento,
            v_cobertura,
            NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            v_total_custo_repro,
            v_dias,
            p_repro_payload->>'tecnico',
            p_repro_payload->>'partida_semen',
            p_repro_payload->>'metodo_diagnostico',
            p_repro_payload->>'numero_fetos',
            NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            p_repro_payload->>'sexo_cria',
            p_repro_payload->>'id_cria',
            v_auth_tenant,
            v_fazenda
        ) RETURNING id INTO v_event_id;
    END IF;

    PERFORM public.recalcular_fase_reprodutiva(p_animal_id, v_auth_tenant);

    IF v_tipo = 'Parto'
       AND COALESCE(p_repro_payload->>'resultado', '') NOT IN ('Aborto', 'Natimorto')
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND COALESCE((p_repro_payload->>'criar_bezerro')::BOOLEAN, false)
       AND NULLIF(btrim(COALESCE(p_repro_payload->>'id_cria', '')), '') IS NOT NULL THEN
        PERFORM public.reproducao_criar_bezerro(p_animal_id, v_auth_tenant, p_repro_payload, v_data_evento);
    END IF;

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            SELECT id, is_storable, nome, custo_medio,
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0) AS carencia_abate,
                   COALESCE(carencia_leite_dias, 0) AS carencia_leite
              INTO v_produto_db
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;

            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            v_custo_unit := COALESCE(NULLIF(v_produto_db.custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0);
            v_carencia := COALESCE(v_produto_db.carencia_abate, 0);
            v_deposito := NULLIF(v_produto->>'deposito_id', '')::UUID;

            IF v_deposito IS NOT NULL AND NOT EXISTS (
                SELECT 1 FROM depositos WHERE id = v_deposito AND tenant_id = v_auth_tenant
            ) THEN
                RAISE EXCEPTION 'Depósito inválido para a baixa de estoque.';
            END IF;

            -- A carência do produto vale para a matriz tratada (abate e leite), como no manejo sanitário.
            INSERT INTO sanidade (
                produto, produto_id, dose, data_manejo, animal_id, status, observacao, tenant_id, fazenda_id,
                tipo, titulo, carencia_dias, carencia_abate_dias, carencia_leite_dias, deposito_id, veterinario
            ) VALUES (
                COALESCE(v_produto_db.nome, 'Produto'),
                v_produto_db.id,
                v_qtd || ' un',
                v_data_evento,
                p_animal_id,
                'REALIZADO',
                'Fármaco aplicado em manejo reprodutivo [REF:' || v_event_id || ']',
                v_auth_tenant,
                v_fazenda,
                'medicamento',
                'Manejo reprodutivo — ' || COALESCE(v_tipo, 'evento'),
                v_carencia, v_carencia, COALESCE(v_produto_db.carencia_leite, 0),
                v_deposito,
                NULLIF(p_repro_payload->>'tecnico', '')
            ) RETURNING id INTO v_sanidade_id;

            INSERT INTO sanidade_animais (
                sanidade_id, animal_id, produto_id, quantidade_dose, valor_unitario_aplicado,
                data_aplicacao, valor_total_aplicado, tenant_id, fazenda_id
            ) VALUES (
                v_sanidade_id, p_animal_id, v_produto_db.id, v_qtd, v_custo_unit,
                v_data_evento, v_qtd * v_custo_unit, v_auth_tenant, v_fazenda
            );

            IF v_produto_db.is_storable = TRUE AND v_deposito IS NOT NULL THEN
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, v_fazenda, v_produto_db.id, v_deposito, 'SAIDA',
                    v_qtd, v_custo_unit, v_data_evento,
                    'Manejo Reprodutivo [REF:' || v_event_id || ']: ' || COALESCE(v_produto_db.nome, 'Fármaco'),
                    v_responsavel
                );
            END IF;
        END LOOP;
    END IF;

    RETURN v_event_id;
END;
$function$;

-- registrar_acerto_romaneio(uuid,uuid,jsonb)
CREATE OR REPLACE FUNCTION public.registrar_acerto_romaneio(p_id uuid, p_tenant_id uuid, p_acerto jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   uuid;
    v_hoje          date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_rom           record;
    v_status_final  text;
    v_vivos         integer;
    v_peso_emb      numeric;
    v_todos_peso    boolean;
    v_base          text;
    v_data          date;
    v_venc          date;
    v_preco         numeric;
    v_carcaca       numeric;
    v_peso_vivo     numeric;
    v_bruto         numeric;
    v_bonus         numeric;
    v_desc          numeric;
    v_funrural      numeric;
    v_funrural_pct  numeric;
    v_liquido       numeric;
    v_rend          numeric;
    v_arrobas       numeric;
    v_obs           text;
    v_titulo        record;
    v_cliente       uuid;
    v_categoria     uuid;
    v_descricao     text;
    v_dif           numeric;
    v_ajuste        uuid;
    v_titulo_novo   boolean := false;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar o acerto de romaneios.';
    END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_acerto IS NULL OR jsonb_typeof(p_acerto) <> 'object' THEN
        RAISE EXCEPTION 'Informe os dados do acerto.';
    END IF;

    SELECT * INTO v_rom
      FROM romaneios
     WHERE id = p_id AND tenant_id = v_auth_tenant
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    IF v_rom.status IS DISTINCT FROM 'Concluído' THEN
        RAISE EXCEPTION 'O acerto só pode ser lançado depois da chegada (romaneio Concluído). Status atual: %.', coalesce(v_rom.status, '—');
    END IF;
    IF v_rom.tipo_destino IS NULL OR v_rom.tipo_destino NOT IN ('ABATE', 'VENDA') THEN
        RAISE EXCEPTION 'Só romaneios de abate ou venda têm acerto (transferência entre fazendas não gera receita).';
    END IF;
    v_status_final := CASE v_rom.tipo_destino WHEN 'VENDA' THEN 'VENDIDO' ELSE 'ABATIDO' END;

    -- Animais que chegaram vivos (os mortos no transporte ficaram como MORTO) e o peso de embarque.
    SELECT count(*), coalesce(sum(coalesce(ra.peso_embarque, 0)), 0), coalesce(bool_and(coalesce(ra.peso_embarque, 0) > 0), false)
      INTO v_vivos, v_peso_emb, v_todos_peso
      FROM animais a
      LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final;
    IF v_vivos = 0 THEN
        RAISE EXCEPTION 'Este romaneio não tem animais % para acertar.', lower(v_status_final);
    END IF;

    -- ── Dados informados ─────────────────────────────────────────────────────
    v_base := upper(btrim(coalesce(p_acerto->>'base', '')));
    IF v_base NOT IN ('CARCACA', 'PESO_VIVO', 'CABECA', 'VALOR') THEN
        RAISE EXCEPTION 'Forma de apuração inválida. Use carcaça, peso vivo, por cabeça ou valor fechado.';
    END IF;

    v_data := coalesce(nullif(p_acerto->>'data_acerto', '')::date, v_hoje);
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data do acerto não pode ser futura.';
    END IF;
    IF v_rom.data_chegada IS NOT NULL AND v_data < v_rom.data_chegada THEN
        RAISE EXCEPTION 'A data do acerto não pode ser anterior à chegada (%).', to_char(v_rom.data_chegada, 'DD/MM/YYYY');
    END IF;

    v_venc := nullif(p_acerto->>'data_vencimento', '')::date;
    IF v_venc IS NOT NULL AND v_rom.data IS NOT NULL AND v_venc < v_rom.data THEN
        RAISE EXCEPTION 'O vencimento não pode ser anterior ao embarque (%).', to_char(v_rom.data, 'DD/MM/YYYY');
    END IF;

    v_preco        := nullif(p_acerto->>'preco', '')::numeric;
    v_carcaca      := nullif(p_acerto->>'peso_carcaca_kg', '')::numeric;
    v_peso_vivo    := nullif(p_acerto->>'peso_vivo_kg', '')::numeric;
    v_bonus        := coalesce(nullif(p_acerto->>'bonificacoes', '')::numeric, 0);
    v_desc         := coalesce(nullif(p_acerto->>'descontos', '')::numeric, 0);
    v_funrural     := coalesce(nullif(p_acerto->>'funrural', '')::numeric, 0);
    v_funrural_pct := nullif(p_acerto->>'funrural_pct', '')::numeric;
    v_obs          := nullif(btrim(coalesce(p_acerto->>'observacao', '')), '');

    IF v_bonus < 0 OR v_desc < 0 OR v_funrural < 0 THEN
        RAISE EXCEPTION 'Bonificações, descontos e Funrural não podem ser negativos.';
    END IF;
    IF v_funrural_pct IS NOT NULL AND (v_funrural_pct < 0 OR v_funrural_pct > 10) THEN
        RAISE EXCEPTION 'Percentual de Funrural/Senar inválido (0 a 10%%).';
    END IF;
    IF v_obs IS NOT NULL AND char_length(v_obs) > 500 THEN
        RAISE EXCEPTION 'A observação do acerto deve ter no máximo 500 caracteres.';
    END IF;

    -- ── Valor bruto conforme a forma de apuração ─────────────────────────────
    IF v_base = 'CARCACA' THEN
        IF coalesce(v_carcaca, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de carcaça total do lote (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço da arroba no acerto.';
        END IF;
        v_arrobas := v_carcaca / 15;
        v_bruto   := round(v_arrobas * v_preco, 2);
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
            IF v_rend < 35 OR v_rend > 70 THEN
                RAISE EXCEPTION 'Rendimento de % %% fora do plausível (35 a 70%%): peso de carcaça % kg para % kg embarcados. Informe o peso de carcaça TOTAL do lote, em kg.',
                    replace(v_rend::text, '.', ','), round(v_carcaca), round(v_peso_emb);
            END IF;
        END IF;
        v_peso_vivo := NULL;
    ELSIF v_base = 'PESO_VIVO' THEN
        IF coalesce(v_peso_vivo, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso vivo total de balança (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço por kg vivo.';
        END IF;
        IF v_peso_vivo > 1500 * v_vivos THEN
            RAISE EXCEPTION 'Peso vivo de % kg é incompatível com % animal(is).', round(v_peso_vivo), v_vivos;
        END IF;
        v_arrobas := v_peso_vivo / 30;
        v_bruto   := round(v_peso_vivo * v_preco, 2);
        v_carcaca := NULL;
    ELSIF v_base = 'CABECA' THEN
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço por cabeça.';
        END IF;
        v_bruto     := round(v_preco * v_vivos, 2);
        v_carcaca   := NULL;
        v_peso_vivo := NULL;
    ELSE
        v_bruto := nullif(p_acerto->>'valor_bruto', '')::numeric;
        IF coalesce(v_bruto, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o valor bruto do acerto.';
        END IF;
        v_bruto     := round(v_bruto, 2);
        v_preco     := NULL;
        v_carcaca   := NULL;
        v_peso_vivo := NULL;
    END IF;

    v_bonus    := round(v_bonus, 2);
    v_desc     := round(v_desc, 2);
    v_funrural := round(v_funrural, 2);
    v_liquido  := v_bruto + v_bonus - v_desc - v_funrural;
    IF v_liquido <= 0 THEN
        RAISE EXCEPTION 'O valor líquido do acerto precisa ser maior que zero (bruto % + bonificações % - descontos % - Funrural %).',
            v_bruto, v_bonus, v_desc, v_funrural;
    END IF;

    -- ── Conta a receber ──────────────────────────────────────────────────────
    v_descricao := 'Venda de animais - Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        || ' (' || CASE v_rom.tipo_destino WHEN 'ABATE' THEN 'abate' ELSE 'venda' END
        || ') - ' || coalesce(nullif(btrim(v_rom.comprador), ''), 'comprador não informado')
        || ' - ' || v_vivos || ' cab. (acerto de ' || to_char(v_data, 'DD/MM/YYYY') || ')';

    SELECT * INTO v_titulo
      FROM contas_receber
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant
     ORDER BY created_at
     LIMIT 1
       FOR UPDATE;

    IF FOUND THEN
        IF upper(coalesce(v_titulo.status, '')) <> 'PENDENTE' THEN
            RAISE EXCEPTION 'A conta a receber deste romaneio já foi baixada (status %). Estorne o recebimento no Financeiro antes de lançar ou refazer o acerto.',
                coalesce(v_titulo.status, '—');
        END IF;
        UPDATE contas_receber
           SET valor_total     = v_liquido,
               data_vencimento = coalesce(v_venc, data_vencimento),
               descricao       = v_descricao
         WHERE id = v_titulo.id;
        v_venc := coalesce(v_venc, v_titulo.data_vencimento);
    ELSE
        -- Romaneio concluído sem valor estimado (ou com o título apagado): o acerto cria o título.
        SELECT pa.id INTO v_cliente
          FROM parceiros pa
         WHERE pa.tenant_id = v_auth_tenant
           AND (
                 (nullif(regexp_replace(coalesce(v_rom.comprador_cnpj, ''), '\D', '', 'g'), '') IS NOT NULL
                  AND regexp_replace(coalesce(pa.cnpj_cpf, ''), '\D', '', 'g')
                      = regexp_replace(v_rom.comprador_cnpj, '\D', '', 'g'))
              OR lower(btrim(pa.nome)) = lower(btrim(coalesce(v_rom.comprador, '')))
           )
         ORDER BY pa.is_customer DESC NULLS LAST, pa.created_at
         LIMIT 1;

        SELECT c.id INTO v_categoria
          FROM categorias_sistema c
         WHERE c.tenant_id = v_auth_tenant AND c.modulo = 'financeiro'
           AND lower(c.nome) IN ('venda de animais', 'receita operacional')
         ORDER BY (lower(c.nome) = 'venda de animais') DESC
         LIMIT 1;

        v_venc := coalesce(v_venc, v_data + 30);
        INSERT INTO contas_receber (
            tenant_id, fazenda_id, cliente_id, descricao, valor_total,
            data_vencimento, status, categoria_id, romaneio_id
        ) VALUES (
            v_auth_tenant, v_rom.fazenda_id, v_cliente, v_descricao, v_liquido,
            v_venc, 'PENDENTE', v_categoria, p_id
        );
        v_titulo_novo := true;
    END IF;

    -- ── Valor de venda por animal ────────────────────────────────────────────
    -- Proporcional ao peso de embarque (animal mais pesado vale mais). Venda por cabeça, ou
    -- romaneio antigo sem peso por animal, divide igualmente.
    WITH base AS (
        SELECT a.id, coalesce(ra.peso_embarque, 0) AS peso
          FROM animais a
          LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
    )
    UPDATE animais a
       SET valor_venda = CASE
               WHEN v_base <> 'CABECA' AND v_todos_peso AND v_peso_emb > 0
                    THEN round(v_liquido * b.peso / v_peso_emb, 2)
               ELSE round(v_liquido / v_vivos, 2)
           END
      FROM base b
     WHERE a.id = b.id;

    -- Centavos do arredondamento vão para um animal (o de maior valor): a soma fecha com o título.
    SELECT v_liquido - coalesce(sum(a.valor_venda), 0) INTO v_dif
      FROM animais a
     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final;
    IF v_dif <> 0 THEN
        SELECT a.id INTO v_ajuste
          FROM animais a
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
         ORDER BY a.valor_venda DESC, a.id
         LIMIT 1;
        UPDATE animais SET valor_venda = valor_venda + v_dif WHERE id = v_ajuste;
    END IF;

    -- ── Romaneio ─────────────────────────────────────────────────────────────
    UPDATE romaneios
       SET acerto_data         = v_data,
           acerto_base         = v_base,
           peso_carcaca_kg     = v_carcaca,
           peso_vivo_acerto_kg = v_peso_vivo,
           rendimento_real_pct = v_rend,
           preco_acerto        = v_preco,
           valor_bruto         = v_bruto,
           valor_bonificacoes  = v_bonus,
           valor_descontos     = v_desc,
           funrural_pct        = v_funrural_pct,
           valor_funrural      = v_funrural,
           valor_liquido       = v_liquido,
           acerto_vencimento   = v_venc,
           acerto_observacao   = v_obs,
           acerto_por          = auth.uid(),
           acerto_em           = now()
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    RETURN jsonb_build_object(
        'valor_bruto', v_bruto,
        'valor_liquido', v_liquido,
        'valor_estimado', v_rom.valor_estimado,
        'arrobas', round(coalesce(v_arrobas, 0), 2),
        'rendimento_real_pct', v_rend,
        'animais', v_vivos,
        'vencimento', v_venc,
        'titulo_criado', v_titulo_novo
    );
END;
$function$;

-- registrar_movimentacao_estoque(jsonb)
CREATE OR REPLACE FUNCTION public.registrar_movimentacao_estoque(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_produto_id UUID;
    v_deposito_id UUID;
    v_deposito_destino UUID;
    v_fazenda_destino UUID;
    v_quantidade NUMERIC;
    v_tipo TEXT;
    v_tenant_id UUID;
    v_custo_unitario NUMERIC;
    v_movimentacao_id UUID;
    v_mov_entrada_id UUID;
    v_entrada_ids UUID[] := ARRAY[]::UUID[];
    v_auth_tenant UUID;
    v_custo_medio_db NUMERIC;
    v_transfer_id UUID;
    v_lote TEXT;
    v_validade DATE;
    v_parte RECORD;
    v_soma NUMERIC;
    v_data TIMESTAMP;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar movimentações de estoque.';
    END IF;
    v_auth_tenant := auth_helpers.get_auth_tenant();
    v_tenant_id := (payload->>'tenant_id')::UUID;

    IF NOT auth_helpers.pode_acessar_tenant(v_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada. Ação bloqueada pelo Security Definer.';
    END IF;

    v_produto_id := (payload->>'produto_id')::UUID;
    v_deposito_id := (payload->>'deposito_id')::UUID;
    v_deposito_destino := NULLIF(payload->>'deposito_destino_id', '')::UUID;
    v_quantidade := (payload->>'quantidade')::NUMERIC;
    v_tipo := upper(btrim(COALESCE(payload->>'tipo', '')));
    v_tipo := CASE v_tipo WHEN 'IN' THEN 'ENTRADA' WHEN 'OUT' THEN 'SAIDA' WHEN 'TRANSFER' THEN 'TRANSFERENCIA' ELSE v_tipo END;

    IF v_tipo NOT IN ('ENTRADA', 'SAIDA', 'TRANSFERENCIA') THEN
        RAISE EXCEPTION 'TIPO_INVALIDO: tipo de movimentação "%" não é aceito (use entrada, saída ou transferência).', payload->>'tipo';
    END IF;
    IF v_quantidade IS NULL OR v_quantidade <= 0 THEN
        RAISE EXCEPTION 'Quantidade inválida: informe um valor maior que zero.';
    END IF;

    SELECT custo_medio INTO v_custo_medio_db
      FROM produtos WHERE id = v_produto_id AND tenant_id = v_tenant_id;

    v_data := COALESCE(payload->>'data_movimentacao', NOW()::TEXT)::TIMESTAMP;

    -- ── TRANSFERÊNCIA: SAIDA na origem + ENTRADA(s) no destino (atômico) ─────
    IF v_tipo = 'TRANSFERENCIA' THEN
        IF v_deposito_destino IS NULL THEN
            RAISE EXCEPTION 'Informe o depósito de destino da transferência.';
        END IF;
        IF v_deposito_destino = v_deposito_id THEN
            RAISE EXCEPTION 'Origem e destino da transferência não podem ser o mesmo depósito.';
        END IF;
        SELECT fazenda_id INTO v_fazenda_destino
          FROM depositos WHERE id = v_deposito_destino AND tenant_id = v_tenant_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Depósito de destino inválido.';
        END IF;

        v_transfer_id := gen_random_uuid();
        -- O estoque que muda de lugar leva o custo médio do depósito de ORIGEM.
        SELECT NULLIF(s.custo_medio, 0) INTO v_custo_unitario
          FROM saldos_estoque s WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id LIMIT 1;
        v_custo_unitario := COALESCE(v_custo_unitario, v_custo_medio_db, 0);

        v_lote := NULLIF(NULLIF(btrim(COALESCE(payload->>'lote', '')), ''), 'GERAL');
        v_validade := NULLIF(payload->>'data_validade', '')::DATE;

        IF v_lote IS NOT NULL THEN
            -- Lote escolhido: a saída leva o lote; a validade vem da tela ou, se faltar, do lote na origem.
            IF v_validade IS NULL THEN
                SELECT s.validade INTO v_validade
                  FROM public.fn_simula_lotes(v_tenant_id, v_produto_id, v_deposito_id) s
                 WHERE s.papel = 'SALDO' AND s.lote = v_lote;
            END IF;

            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao
            ) VALUES (
                v_produto_id, v_deposito_id, v_quantidade, 'SAIDA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
                payload->>'responsavel', v_custo_unitario,
                payload->>'lote', v_validade, v_tenant_id, (payload->>'fazenda_id')::UUID,
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT
            ) RETURNING id INTO v_movimentacao_id;

            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao
            ) VALUES (
                v_produto_id, v_deposito_destino, v_quantidade, 'ENTRADA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                payload->>'responsavel', v_custo_unitario,
                payload->>'lote', v_validade, v_tenant_id,
                COALESCE(v_fazenda_destino, (payload->>'fazenda_id')::UUID),
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT
            ) RETURNING id INTO v_mov_entrada_id;
            v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
        ELSE
            -- Automático: a saída sai sem lote (como sempre); o destino recebe cada parte com o lote
            -- e a validade do que foi consumido (mesma simulação FEFO de get_lotes_estoque).
            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao
            ) VALUES (
                v_produto_id, v_deposito_id, v_quantidade, 'SAIDA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
                payload->>'responsavel', v_custo_unitario,
                NULL, NULL, v_tenant_id, (payload->>'fazenda_id')::UUID,
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT
            ) RETURNING id INTO v_movimentacao_id;

            v_soma := 0;
            FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(v_tenant_id, v_movimentacao_id) LOOP
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                    origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                    especie_id, aptidao_id, observacao
                ) VALUES (
                    v_produto_id, v_deposito_destino, v_parte.quantidade, 'ENTRADA', v_data,
                    COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                    payload->>'responsavel', v_custo_unitario,
                    v_parte.lote, v_parte.validade, v_tenant_id,
                    COALESCE(v_fazenda_destino, (payload->>'fazenda_id')::UUID),
                    payload->>'especie_id', payload->>'aptidao_id',
                    'transfer_id:' || v_transfer_id::TEXT
                ) RETURNING id INTO v_mov_entrada_id;
                v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
                v_soma := v_soma + v_parte.quantidade;
            END LOOP;

            -- o que a simulação não atribuiu a nenhum lote entra sem lote
            IF v_soma < v_quantidade THEN
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                    origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                    especie_id, aptidao_id, observacao
                ) VALUES (
                    v_produto_id, v_deposito_destino, v_quantidade - v_soma, 'ENTRADA', v_data,
                    COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                    payload->>'responsavel', v_custo_unitario,
                    NULL, NULL, v_tenant_id,
                    COALESCE(v_fazenda_destino, (payload->>'fazenda_id')::UUID),
                    payload->>'especie_id', payload->>'aptidao_id',
                    'transfer_id:' || v_transfer_id::TEXT
                ) RETURNING id INTO v_mov_entrada_id;
                v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
            END IF;
        END IF;

        RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id,
                                  'movimentacao_entrada_id', v_entrada_ids[1],
                                  'movimentacoes_entrada_ids', to_jsonb(v_entrada_ids),
                                  'transfer_id', v_transfer_id);
    END IF;

    -- ── ENTRADA / SAIDA ──────────────────────────────────────────────────────
    -- (o custo da SAIDA é redefinido pelo gatilho fn_movimentacao_prepara)
    IF v_tipo = 'SAIDA' THEN
        v_custo_unitario := COALESCE(v_custo_medio_db, 0);
    ELSE
        v_custo_unitario := COALESCE(NULLIF(payload->>'custo_unitario', '')::NUMERIC, 0);
        IF v_custo_unitario <= 0 THEN
            IF COALESCE(payload->>'origem_destino', '') ~* '^\s*doa[cç][aã]o' THEN
                -- Doação não tem preço: entra pelo custo médio atual e não mexe no custo médio do depósito.
                SELECT NULLIF(s.custo_medio, 0) INTO v_custo_unitario
                  FROM saldos_estoque s WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id LIMIT 1;
                v_custo_unitario := COALESCE(v_custo_unitario, NULLIF(v_custo_medio_db, 0), 0);
            ELSE
                RAISE EXCEPTION 'CUSTO_OBRIGATORIO: informe o valor unitário da entrada. Entrada sem custo baixa o custo médio do produto.';
            END IF;
        END IF;
    END IF;

    INSERT INTO movimentacoes_estoque (
        produto_id, deposito_id, quantidade, tipo, data_movimentacao,
        origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
        especie_id, aptidao_id, animal_id, lote_pecuario_id
    ) VALUES (
        v_produto_id, v_deposito_id, v_quantidade, v_tipo, v_data,
        payload->>'origem_destino', payload->>'responsavel', v_custo_unitario,
        payload->>'lote', (payload->>'data_validade')::DATE, v_tenant_id, (payload->>'fazenda_id')::UUID,
        payload->>'especie_id', payload->>'aptidao_id',
        (payload->>'animal_id')::UUID, (payload->>'lote_pecuario_id')::UUID
    ) RETURNING id INTO v_movimentacao_id;

    RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- relocate_animals_idem(text,uuid[],uuid,uuid,date,text,uuid,uuid,boolean)
CREATE OR REPLACE FUNCTION public.relocate_animals_idem(p_chave text, p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_n      int;
    v_res    jsonb;
    v_out    jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
    END IF;
    -- PCT-03c: tenant efetivo = o do parametro (proprio cliente ou cliente de sessao de suporte vigente)
    v_tenant := p_tenant_id;
    IF p_chave IS NULL OR length(btrim(p_chave)) = 0 THEN
        RAISE EXCEPTION 'Chave de idempotência obrigatória.';
    END IF;

    INSERT INTO public.operacao_idempotencia (tenant_id, chave, operacao)
    VALUES (v_tenant, p_chave, 'remanejar_animais')
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    IF v_n = 0 THEN
        SELECT resultado INTO v_res FROM public.operacao_idempotencia
         WHERE tenant_id = v_tenant AND chave = p_chave;
        RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('duplicado', true);
    END IF;

    v_out := public.relocate_animals(p_animal_ids, p_source_lot_id, p_target_lot_id, p_date, p_motivo,
                                     p_tenant_id, p_user_id, p_gta_confirmada);

    IF COALESCE((v_out->>'success')::boolean, false) IS NOT TRUE THEN
        -- recusado sem exceção: não guarda a chave (nada mudou; o usuário corrige e reenvia)
        DELETE FROM public.operacao_idempotencia WHERE tenant_id = v_tenant AND chave = p_chave;
        RETURN v_out;
    END IF;

    UPDATE public.operacao_idempotencia SET resultado = v_out WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_out || jsonb_build_object('duplicado', false);
END $function$;

-- rpc_baixar_animal(uuid,uuid[],text,date,text,text)
CREATE OR REPLACE FUNCTION public.rpc_baixar_animal(p_tenant_id uuid, p_animal_ids uuid[], p_tipo text, p_data date, p_motivo text DEFAULT NULL::text, p_causa text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo    text := upper(btrim(coalesce(p_tipo, '')));
    v_status  text;
    v_n       int;
    v_achados int;
    v_fora    int;
    v_antes   int;
    v_motivo  text := nullif(btrim(coalesce(p_motivo, '')), '');
    v_causa   text := nullif(btrim(coalesce(p_causa, '')), '');
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar baixa de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    v_status := CASE v_tipo
                  WHEN 'MORTE'          THEN 'MORTO'
                  WHEN 'DESCARTE'       THEN 'DESCARTADO'
                  WHEN 'ABATE_INTERNO'  THEN 'ABATIDO'
                  WHEN 'ROUBO_EXTRAVIO' THEN 'EXTRAVIADO'
                  ELSE NULL
                END;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Tipo de baixa inválido (use MORTE, DESCARTE, ABATE_INTERNO ou ROUBO_EXTRAVIO).'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal.' USING ERRCODE = 'P0001';
    END IF;
    IF array_length(p_animal_ids, 1) > 2000 THEN
        RAISE EXCEPTION 'Baixa limitada a 2000 animais por operação.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data IS NULL THEN
        RAISE EXCEPTION 'Informe a data da baixa.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data > v_hoje THEN
        RAISE EXCEPTION 'A data da baixa não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    -- Mortalidade sem causa não serve para análise sanitária nem para auditoria.
    IF v_tipo = 'MORTE' AND (v_causa IS NULL OR char_length(v_causa) < 3) THEN
        RAISE EXCEPTION 'Informe a causa da morte (ex.: timpanismo, picada de cobra, pneumonia, desconhecida).'
            USING ERRCODE = 'P0001';
    END IF;

    -- Trava os animais e confere tenant/estado
    SELECT count(*) INTO v_achados
      FROM (SELECT a.id FROM public.animais a
             WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
             FOR UPDATE) t;
    v_n := (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x);
    IF v_achados <> v_n THEN
        RAISE EXCEPTION '% animal(is) não encontrado(s) neste tenant (ou já excluídos).', v_n - v_achados
            USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_fora
      FROM public.animais a
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
       AND upper(coalesce(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA');
    IF v_fora > 0 THEN
        RAISE EXCEPTION '% animal(is) selecionado(s) não podem receber baixa: já baixados, vendidos, abatidos ou em embarque/trânsito.', v_fora
            USING ERRCODE = 'P0001';
    END IF;

    -- Abate na fazenda para consumo respeita a carência de abate como qualquer outro abate.
    IF v_tipo = 'ABATE_INTERNO' THEN
        SELECT count(DISTINCT c.animal_id) INTO v_fora
          FROM public.fn_animais_em_carencia_abate(p_tenant_id, p_data) c
         WHERE c.animal_id = ANY (p_animal_ids);
        IF v_fora > 0 THEN
            RAISE EXCEPTION '% animal(is) estão em carência de abate (vacina/medicamento recente) e não podem ser abatidos para consumo em %.',
                v_fora, to_char(p_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;
    END IF;

    IF EXISTS (SELECT 1 FROM public.animais a
                WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
                  AND a.data_nascimento IS NOT NULL AND p_data < a.data_nascimento) THEN
        RAISE EXCEPTION 'A data da baixa é anterior ao nascimento de algum animal selecionado.'
            USING ERRCODE = 'P0001';
    END IF;

    -- Histórico de movimentação (de onde o animal saiu), antes de limpar lote/pasto
    INSERT INTO public.historico_movimentacao_animal
        (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
         motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
    SELECT p_tenant_id, a.fazenda_id, a.id, a.lote_id, NULL,
           (p_data::timestamp AT TIME ZONE 'America/Sao_Paulo'),
           'BAIXA ' || v_tipo || coalesce(' — ' || v_motivo, ''),
           false, false, auth.uid(), a.fazenda_id
      FROM public.animais a
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;

    UPDATE public.animais a
       SET status       = v_status,
           lote_id      = NULL,
           pasto_id     = NULL,
           baixa_data   = p_data,
           baixa_tipo   = v_tipo,
           baixa_motivo = v_motivo,
           baixa_causa  = v_causa
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;
    GET DIAGNOSTICS v_antes = ROW_COUNT;

    -- Resumo da operação na auditoria (o trigger de animais já registra cada UPDATE)
    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, description, new_data, created_at)
    VALUES (p_tenant_id, auth.uid(), 'BAIXA', 'animais',
            'Baixa (' || v_tipo || ') de ' || v_antes || ' animal(is) em ' || to_char(p_data, 'DD/MM/YYYY'),
            jsonb_build_object('tipo', v_tipo, 'status', v_status, 'data', p_data, 'motivo', v_motivo,
                               'causa', v_causa, 'animais', to_jsonb(p_animal_ids)), now());

    RETURN jsonb_build_object('baixados', v_antes, 'status', v_status);
END;
$function$;

-- rpc_cancelar_compra_animais(uuid,uuid)
CREATE OR REPLACE FUNCTION public.rpc_cancelar_compra_animais(p_tenant_id uuid, p_lote_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_status text;
    v_ef     jsonb;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT l.status INTO v_status
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;
    IF upper(coalesce(v_status, '')) = 'CANCELADO' THEN
        RAISE EXCEPTION 'Esta compra já está cancelada.' USING ERRCODE = 'P0001';
    END IF;

    v_ef := public.fn_compra_desfazer_efeitos(p_tenant_id, p_lote_id);

    UPDATE public.lotes_compra SET status = 'CANCELADO'
     WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    RETURN v_ef;
END;
$function$;

-- rpc_concluir_compra_animais(uuid,uuid,date,numeric,uuid,uuid[])
CREATE OR REPLACE FUNCTION public.rpc_concluir_compra_animais(p_tenant_id uuid, p_lote_id uuid, p_data_chegada date DEFAULT NULL::date, p_peso_chegada_kg numeric DEFAULT NULL::numeric, p_pasto_id uuid DEFAULT NULL::uuid, p_mortos uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_status      text;
    v_exige       boolean;
    v_prev        date;
    v_data_compra date;
    v_peso_compra numeric;
    v_chegada     date;
    v_liberados   int := 0;
    v_n           int;
    v_base        numeric;
    v_quebra_pct  numeric := NULL;
    v_n_pes       int := 0;
    v_fator       numeric;
    -- mortes no transporte
    v_mortos      uuid[] := '{}';
    v_n_mortos    int := 0;
    v_ok          int;
    v_total       int;
    v_custo_total numeric;
    v_vivos       int;
    -- pasto
    v_pasto_faz   uuid;
    v_no_pasto    int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar a chegada de compras.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT l.status, coalesce(l.exige_quarentena, false), l.data_chegada, l.data_compra, l.peso_total_kg
      INTO v_status, v_exige, v_prev, v_data_compra, v_peso_compra
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;
    IF upper(coalesce(v_status, '')) NOT IN ('PENDENTE', 'EM_TRANSITO') THEN
        RAISE EXCEPTION 'Só é possível registrar a chegada de compras Pendentes ou Em Trânsito (status atual: %).', v_status
            USING ERRCODE = 'P0001';
    END IF;

    -- A data informada na chegada prevalece sobre a "previsão" gravada na compra.
    v_chegada := coalesce(p_data_chegada, v_prev, v_hoje);
    IF v_chegada > v_hoje THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_compra IS NOT NULL AND v_chegada < v_data_compra THEN
        RAISE EXCEPTION 'A chegada não pode ser anterior à data da compra (%).',
            to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

    -- ── Mortes no transporte ────────────────────────────────────────────────
    SELECT coalesce(array_agg(DISTINCT x), '{}') INTO v_mortos
      FROM unnest(coalesce(p_mortos, '{}'::uuid[])) AS x
     WHERE x IS NOT NULL;
    v_n_mortos := coalesce(array_length(v_mortos, 1), 0);

    IF v_n_mortos > 0 THEN
        SELECT count(*) INTO v_ok
          FROM public.animais a
         WHERE a.id = ANY (v_mortos) AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
        IF v_ok <> v_n_mortos THEN
            RAISE EXCEPTION 'Há animal informado como morto que não pertence a esta compra (ou já foi baixado).'
                USING ERRCODE = 'P0001';
        END IF;

        SELECT count(*), coalesce(sum(coalesce(a.valor_compra, 0)), 0)
          INTO v_total, v_custo_total
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

        PERFORM public.rpc_baixar_animal(p_tenant_id, v_mortos, 'MORTE', v_chegada,
                                         'Morte no transporte da compra', 'Transporte');

        -- O que foi pago pelo lote é absorvido por quem chegou vivo.
        v_vivos := v_total - v_n_mortos;
        IF v_vivos > 0 AND v_custo_total > 0 THEN
            UPDATE public.animais a
               SET valor_compra = round(v_custo_total / v_vivos, 2)
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
            UPDATE public.animais a
               SET valor_compra = 0
             WHERE a.id = ANY (v_mortos) AND a.tenant_id = p_tenant_id;
        END IF;
    END IF;

    -- ── Peso de chegada (opcional): quebra de transporte + pesagem de chegada por animal ──
    IF p_peso_chegada_kg IS NOT NULL THEN
        IF p_peso_chegada_kg <= 0 THEN
            RAISE EXCEPTION 'O peso de chegada deve ser maior que zero.' USING ERRCODE = 'P0001';
        END IF;

        SELECT count(*), coalesce(sum(coalesce(a.peso_inicial, a.peso_atual, 0)), 0)
          INTO v_n, v_base
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

        IF v_n > 0 THEN
            IF p_peso_chegada_kg / v_n < 5 OR p_peso_chegada_kg / v_n > 1500 THEN
                RAISE EXCEPTION 'Peso de chegada incompatível com % animais (média de % kg).',
                    v_n, round(p_peso_chegada_kg / v_n, 1) USING ERRCODE = 'P0001';
            END IF;

            -- Base da quebra: peso da balança da compra; sem ele (ou com mortes, quando o peso
            -- da compra inclui quem não chegou), a soma dos pesos de entrada dos vivos.
            IF coalesce(v_peso_compra, 0) > 0 AND v_n_mortos = 0 THEN
                v_quebra_pct := round((v_peso_compra - p_peso_chegada_kg) / v_peso_compra * 100, 2);
            ELSIF v_base > 0 THEN
                v_quebra_pct := round((v_base - p_peso_chegada_kg) / v_base * 100, 2);
            END IF;

            v_fator := CASE WHEN v_base > 0 THEN p_peso_chegada_kg / v_base ELSE NULL END;

            -- Peso rateado pela proporção de cada animal na entrada (sem base: média igual).
            -- Mesmo dia da pesagem de entrada: atualiza a pesagem existente.
            INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
            SELECT p_tenant_id, a.fazenda_id, a.id,
                   least(1500, greatest(5, round(
                       CASE WHEN v_fator IS NOT NULL
                            THEN coalesce(a.peso_inicial, a.peso_atual, 0) * v_fator
                            ELSE p_peso_chegada_kg / v_n END, 1))),
                   v_chegada, 'Pesagem de chegada — compra'
              FROM public.animais a
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
            ON CONFLICT (tenant_id, animal_id, data_pesagem) WHERE deleted_at IS NULL
            DO UPDATE SET peso = EXCLUDED.peso, observacao = EXCLUDED.observacao;
            GET DIAGNOSTICS v_n_pes = ROW_COUNT;

            -- O peso de ENTRADA na fazenda é o de chegada: o desempenho (ganho, GMD) passa a ser
            -- medido a partir dele. O peso da balança do vendedor fica guardado em peso_origem_kg.
            UPDATE public.animais a
               SET peso_origem_kg = coalesce(a.peso_origem_kg, a.peso_inicial),
                   peso_inicial   = p.peso
              FROM public.pesagens p
             WHERE p.animal_id = a.id AND p.tenant_id = p_tenant_id
               AND p.data_pesagem = v_chegada AND p.deleted_at IS NULL
               AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

            -- A "pesagem de entrada" gerada na compra (balança do vendedor, outra data) sai do
            -- histórico: junto com a de chegada ela virava perda de peso e derrubava o GMD.
            UPDATE public.pesagens p
               SET deleted_at = now()
              FROM public.animais a
             WHERE p.animal_id = a.id AND p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
               AND p.observacao = 'Pesagem de entrada — compra'
               AND p.data_pesagem < v_chegada
               AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id;
        END IF;
    END IF;

    -- ── Pasto de destino (opcional) ─────────────────────────────────────────
    IF p_pasto_id IS NOT NULL THEN
        SELECT pa.fazenda_id INTO v_pasto_faz
          FROM public.pastos pa
         WHERE pa.id = p_pasto_id AND pa.tenant_id = p_tenant_id AND pa.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Pasto de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF EXISTS (SELECT 1 FROM public.animais a
                    WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
                      AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
                      AND a.fazenda_id IS DISTINCT FROM v_pasto_faz) THEN
            RAISE EXCEPTION 'O pasto escolhido é de outra fazenda: os animais desta compra entram na fazenda de destino.'
                USING ERRCODE = 'P0001';
        END IF;

        INSERT INTO public.pasto_movimentacoes
            (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, motivo, user_id)
        SELECT p_tenant_id, a.fazenda_id, a.id, a.pasto_id, p_pasto_id, v_chegada, 'Chegada de compra', auth.uid()
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
           AND a.pasto_id IS DISTINCT FROM p_pasto_id;

        -- O gatilho de animais recusa pasto em reforma/carência com a mensagem própria.
        UPDATE public.animais a
           SET pasto_id = p_pasto_id
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
           AND a.pasto_id IS DISTINCT FROM p_pasto_id;
        GET DIAGNOSTICS v_no_pasto = ROW_COUNT;
    END IF;

    IF NOT v_exige THEN
        UPDATE public.animais a
           SET status = 'ATIVO'
         WHERE a.tenant_id = p_tenant_id
           AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL
           AND a.status = 'QUARENTENA';
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    UPDATE public.lotes_compra
       SET status                = 'CONCLUIDO',
           data_chegada          = v_chegada,
           peso_chegada_kg       = coalesce(p_peso_chegada_kg, peso_chegada_kg),
           quebra_transporte_pct = coalesce(v_quebra_pct, quebra_transporte_pct),
           pasto_destino_id      = coalesce(p_pasto_id, pasto_destino_id),
           mortos_transporte     = CASE WHEN v_n_mortos > 0 THEN v_n_mortos ELSE mortos_transporte END
     WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'animais_liberados', v_liberados,
        'mantidos_em_quarentena', v_exige,
        'peso_chegada_kg', p_peso_chegada_kg,
        'quebra_transporte_pct', v_quebra_pct,
        'pesagens', v_n_pes,
        'mortos', v_n_mortos,
        'no_pasto', v_no_pasto
    );
END;
$function$;

-- rpc_confirm_health_event(uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION public.rpc_confirm_health_event(p_id uuid, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_animal_id UUID;
    v_lote_id UUID;
    v_data_manejo DATE;
    v_produto_id UUID;
    v_dose_txt TEXT;
    v_produto_nome TEXT;
    v_unidade TEXT;
    v_dose NUMERIC;
    v_total_qty NUMERIC := 0;
    v_custo_medio NUMERIC := 0;
    v_is_storable BOOLEAN := FALSE;
    v_animal RECORD;
    p_deposito_id UUID;
    v_deposito_sel UUID;
    v_validade DATE;
    v_fase TEXT := 'RECRIA';
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_car_abate INT;
    v_car_leite INT;
    v_prod_abate INT := 0;
    v_prod_leite INT := 0;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN := FALSE;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para confirmar manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    SELECT animal_id, lote_id, data_manejo, produto_id, dose, deposito_id, validade_produto,
           GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
           coalesce(carencia_leite_dias, 0)
    INTO v_animal_id, v_lote_id, v_data_manejo, v_produto_id, v_dose_txt, v_deposito_sel, v_validade,
         v_car_abate, v_car_leite
    FROM sanidade
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'PENDENTE' AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou não está mais PENDENTE.';
    END IF;
    IF v_data_manejo > v_hoje THEN
        RAISE EXCEPTION 'Não é possível confirmar como REALIZADO um manejo com data futura (%).', v_data_manejo;
    END IF;

    IF v_produto_id IS NOT NULL THEN
        SELECT nome, custo_medio, is_storable,
               COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un'),
               GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
               coalesce(carencia_leite_dias, 0)
        INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade, v_prod_abate, v_prod_leite
        FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Produto não encontrado neste tenant.';
        END IF;
        v_custo_medio := COALESCE(v_custo_medio, 0);

        -- Mesmas travas do lançamento novo (register_health_event): sem dose a conversão devolve
        -- 1 unidade e baixaria 1 frasco por animal; frasco vencido não pode ser aplicado.
        IF coalesce(v_dose_txt, '') !~ '[0-9]' THEN
            RAISE EXCEPTION 'Informe a dose do produto antes de confirmar: sem ela o sistema baixaria 1 unidade do estoque por animal.'
                USING ERRCODE = 'P0001';
        END IF;
        IF v_validade IS NOT NULL AND v_validade < v_data_manejo THEN
            RAISE EXCEPTION 'Frasco vencido: a validade informada (%) é anterior à data do manejo (%).',
                to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data_manejo, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;
        -- Carência: vale a maior entre a da linha e a do cadastro atual do produto.
        v_car_abate := GREATEST(v_car_abate, v_prod_abate);
        v_car_leite := GREATEST(v_car_leite, v_prod_leite);

        IF v_deposito_sel IS NOT NULL THEN
            SELECT id INTO p_deposito_id
            FROM depositos
            WHERE id = v_deposito_sel AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
        END IF;
        IF p_deposito_id IS NULL THEN
        SELECT id INTO p_deposito_id
        FROM depositos
        WHERE tenant_id = v_auth_tenant
          AND deleted_at IS NULL
          AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
        LIMIT 1;
        END IF;
    END IF;

    -- Custo pelo custo médio do produto NA DATA do manejo (confirmação de manejo agendado com data passada).
    IF v_produto_id IS NOT NULL AND v_data_manejo < v_hoje THEN
        SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
          FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_id, p_deposito_id, v_data_manejo) i;
        IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
            v_custo_medio := v_cm_data;
            v_retro := TRUE;
        END IF;
    END IF;

    -- A conversão roda ANTES de gravar REALIZADO: se falhar, nada é alterado.
    IF v_lote_id IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM confinamento WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant
                      AND status <> 'archived' AND deleted_at IS NULL) THEN
            v_fase := 'CONFINAMENTO';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant
                          AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
        LOOP
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque(v_dose_txt, v_unidade, v_animal.peso_atual, v_produto_nome)
                           ELSE public.parse_dose_numeric(v_dose_txt) END;
            v_total_qty := v_total_qty + v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, p_id, v_animal.id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo, v_fase
            );
        END LOOP;
    ELSIF v_animal_id IS NOT NULL THEN
        SELECT peso_atual INTO v_dose FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
        v_dose := CASE WHEN v_produto_id IS NOT NULL
                       THEN public.fn_dose_para_estoque(v_dose_txt, v_unidade, v_dose, v_produto_nome)
                       ELSE public.parse_dose_numeric(v_dose_txt) END;
        v_total_qty := v_dose;
        INSERT INTO sanidade_animais (
            tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
            quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
        ) VALUES (
            v_auth_tenant, p_fazenda_id, p_id, v_animal_id, v_produto_id,
            v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo, v_fase
        );
    END IF;

    -- O gatilho do INSERT em sanidade_animais grava o custo ATUAL do saldo: corrige para o custo da data
    -- (UPDATE só das colunas valor_* não dispara aquele gatilho).
    IF v_retro THEN
        UPDATE sanidade_animais
           SET valor_unitario_aplicado = v_custo_medio,
               valor_total_aplicado = COALESCE(quantidade_dose, 0) * v_custo_medio
         WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
    END IF;

    UPDATE sanidade
       SET status = 'REALIZADO',
           carencia_abate_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_abate_dias END,
           carencia_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_dias END,
           carencia_leite_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_leite ELSE carencia_leite_dias END,
           custo = CASE WHEN v_produto_id IS NOT NULL
                        THEN COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                        WHERE sanidade_id = p_id), custo)
                        ELSE custo END,
           updated_at = NOW()
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    IF v_retro THEN
        PERFORM set_config('tauze.manter_custo', '1', true);
    END IF;
    IF v_is_storable AND v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
        INSERT INTO movimentacoes_estoque (
            tenant_id, fazenda_id, produto_id, deposito_id, tipo,
            quantidade, custo_unitario, data_movimentacao,
            origem_destino, responsavel
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_produto_id, p_deposito_id, 'SAIDA',
            v_total_qty, v_custo_medio, v_data_manejo,
            'Manejo Sanitário confirmado [REF:' || p_id || ']', 'Sistema Automático'
        );
    END IF;
    PERFORM set_config('tauze.manter_custo', '', true);
END;
$function$;

-- rpc_delete_health_event(uuid,uuid)
CREATE OR REPLACE FUNCTION public.rpc_delete_health_event(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_count INT;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    UPDATE sanidade
    SET deleted_at = NOW(), status = 'CANCELADO', updated_at = NOW()
    WHERE id = p_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou já excluído.';
    END IF;

    INSERT INTO movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo,
        quantidade, custo_unitario, data_movimentacao,
        origem_destino, responsavel, created_at
    )
    SELECT
        m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
        m.quantidade, m.custo_unitario, CURRENT_DATE,
        '[ESTORNO EXCLUSÃO] [REF:' || p_id || '] ' || m.origem_destino, m.responsavel, NOW()
    FROM movimentacoes_estoque m
    WHERE m.tenant_id = v_auth_tenant
      AND m.tipo = 'SAIDA'
      AND m.origem_destino LIKE '%[REF:' || p_id || ']%'
      AND m.origem_destino NOT LIKE '[ESTORNO%'
      AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                       WHERE x.tenant_id = v_auth_tenant AND x.observacao = 'estorno_de:' || m.id::text)
      AND NOT EXISTS (
          SELECT 1 FROM movimentacoes_estoque e
          WHERE e.tenant_id = v_auth_tenant
            AND e.tipo = 'ENTRADA'
            AND e.origem_destino LIKE '[ESTORNO EXCLUSÃO] [REF:' || p_id || ']%'
      );

    DELETE FROM sanidade_animais
    WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
END;
$function$;

-- rpc_delete_reproduction_event(uuid,uuid)
CREATE OR REPLACE FUNCTION public.rpc_delete_reproduction_event(p_event_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_animal_id UUID;
    v_ev RECORD;
    v_mae_brinco TEXT;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir registros de reprodução.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT animal_id, tipo_evento, resultado, id_cria, data_evento INTO v_ev
      FROM eventos_reprodutivos
     WHERE id = p_event_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    v_animal_id := v_ev.animal_id;

    IF v_animal_id IS NULL THEN
        RAISE EXCEPTION 'Evento reprodutivo não encontrado ou já excluído.';
    END IF;

    PERFORM public.reproducao_estornar_produtos(p_event_id, v_auth_tenant);

    -- Bezerro cadastrado por este parto: sai junto, mas só se ainda não foi pesado de novo.
    IF v_ev.tipo_evento = 'Parto' AND NULLIF(btrim(COALESCE(v_ev.id_cria, '')), '') IS NOT NULL THEN
        SELECT brinco INTO v_mae_brinco FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
        UPDATE animais
           SET deleted_at = NOW(), status = 'EXCLUIDO'
         WHERE tenant_id = v_auth_tenant
           AND brinco = btrim(v_ev.id_cria)
           AND mae_brinco = v_mae_brinco
           AND data_nascimento = v_ev.data_evento
           AND origem = 'Nascimento na fazenda'
           AND deleted_at IS NULL
           AND status = 'ATIVO'
           AND peso_atual IS NOT DISTINCT FROM peso_inicial;
    END IF;

    UPDATE public.eventos_reprodutivos
       SET deleted_at = NOW(), status = 'CANCELADO'
     WHERE tenant_id = v_auth_tenant AND id = p_event_id;

    PERFORM public.recalcular_fase_reprodutiva(v_animal_id, v_auth_tenant);
END;
$function$;

-- rpc_excluir_compra_animais(uuid,uuid)
CREATE OR REPLACE FUNCTION public.rpc_excluir_compra_animais(p_tenant_id uuid, p_lote_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_nota_id uuid;
    v_ef      jsonb;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT l.nota_entrada_id INTO v_nota_id
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;

    v_ef := public.fn_compra_desfazer_efeitos(p_tenant_id, p_lote_id);

    DELETE FROM public.lotes_compra WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    IF v_nota_id IS NOT NULL THEN
        DELETE FROM public.notas_entrada WHERE id = v_nota_id AND tenant_id = p_tenant_id;
    END IF;

    RETURN v_ef;
END;
$function$;

-- rpc_importar_animais(uuid,uuid,jsonb)
CREATE OR REPLACE FUNCTION public.rpc_importar_animais(p_tenant_id uuid, p_fazenda_id uuid, p_linhas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n       int;
    v_erros   jsonb;
    v_vagas   jsonb;
    v_imp     int := 0;
    v_id      uuid;
    v_faz     uuid;
    v_created timestamptz;
    r         record;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para importar animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Selecione uma fazenda para importar os animais.' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Fazenda inválida para este usuário.' USING ERRCODE = 'P0001';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'Nenhuma linha para importar.' USING ERRCODE = 'P0001';
    END IF;
    v_n := jsonb_array_length(p_linhas);
    IF v_n > 500 THEN
        RAISE EXCEPTION 'Envie no máximo 500 linhas por chamada (recebidas: %).', v_n USING ERRCODE = 'P0001';
    END IF;

    -- ── Passo 1: valida tudo sem gravar ────────────────────────────────────────
    WITH l AS (
        SELECT x.*, count(*) OVER (PARTITION BY btrim(x.brinco)) AS repetido
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text)
    ), e AS (
        SELECT l.linha, l.brinco, 'Brinco obrigatório.' AS erro
          FROM l WHERE nullif(btrim(l.brinco), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco muito longo (máximo 40 caracteres).'
          FROM l WHERE length(btrim(l.brinco)) > 40
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco repetido neste lote de linhas.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL AND l.repetido > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este brinco no rebanho.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          AND a.brinco = btrim(l.brinco))
        UNION ALL
        SELECT l.linha, l.brinco, 'Sexo inválido (use M ou F).'
          FROM l WHERE l.sexo IS NULL OR upper(btrim(l.sexo)) NOT IN ('M', 'F')
        UNION ALL
        SELECT l.linha, l.brinco, 'Raça obrigatória.'
          FROM l WHERE nullif(btrim(l.raca), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de nascimento no futuro.'
          FROM l WHERE l.data_nascimento > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Peso fora da faixa aceita (5 a 1500 kg).'
          FROM l WHERE l.peso_atual IS NOT NULL AND (l.peso_atual < 5 OR l.peso_atual > 1500)
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem no futuro.'
          FROM l WHERE l.data_pesagem > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior ao nascimento.'
          FROM l WHERE l.data_pesagem IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_pesagem < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Valor de compra negativo.'
          FROM l WHERE l.valor_compra < 0
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) deve ter 15 dígitos.'
          FROM l WHERE nullif(btrim(l.brinco_eletronico), '') IS NOT NULL
           AND length(regexp_replace(l.brinco_eletronico, '\D', '', 'g')) <> 15
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) repetido neste lote de linhas.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND (SELECT count(*) FROM l l2
                 WHERE regexp_replace(coalesce(l2.brinco_eletronico, ''), '\D', '', 'g')
                     = regexp_replace(l.brinco_eletronico, '\D', '', 'g')) > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este brinco eletrônico (RFID) no rebanho.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          AND regexp_replace(coalesce(a.brinco_eletronico, ''), '\D', '', 'g')
                            = regexp_replace(l.brinco_eletronico, '\D', '', 'g'))
        UNION ALL
        SELECT l.linha, l.brinco, 'Lote não encontrado, encerrado ou de outra fazenda.'
          FROM l WHERE l.lote_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.lotes lt
                            WHERE lt.id = l.lote_id AND lt.tenant_id = p_tenant_id AND lt.deleted_at IS NULL
                              AND upper(coalesce(lt.status, 'ATIVO')) IN ('ATIVO', 'PENDENTE')
                              AND (lt.fazenda_id IS NULL OR lt.fazenda_id = p_fazenda_id))
        UNION ALL
        SELECT l.linha, l.brinco, 'Pasto não encontrado ou de outra fazenda.'
          FROM l WHERE l.pasto_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.pastos ps
                            WHERE ps.id = l.pasto_id AND ps.tenant_id = p_tenant_id AND ps.deleted_at IS NULL
                              AND (ps.fazenda_id IS NULL OR ps.fazenda_id = p_fazenda_id))
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object('linha', e.linha, 'brinco', e.brinco, 'erro', e.erro)
                              ORDER BY e.linha), '[]'::jsonb)
      INTO v_erros
      FROM e;

    IF jsonb_array_length(v_erros) > 0 THEN
        RETURN jsonb_build_object('ok', false, 'importados', 0, 'erros', v_erros);
    END IF;

    -- ── Limite do plano ────────────────────────────────────────────────────────
    v_vagas := public.fn_animais_vagas(p_tenant_id);
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_n THEN
        RETURN jsonb_build_object(
            'ok', false,
            'importados', 0,
            'codigo', 'LIMITE_PLANO',
            'limite', (v_vagas->>'limite')::int,
            'usados', (v_vagas->>'usados')::int,
            'vagas', (v_vagas->>'vagas')::int,
            'erros', '[]'::jsonb
        );
    END IF;

    -- ── Passo 2: grava ─────────────────────────────────────────────────────────
    FOR r IN
        SELECT x.*
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text)
         ORDER BY x.linha
    LOOP
        BEGIN
            v_created := CASE
                           WHEN r.peso_atual IS NOT NULL AND r.data_pesagem IS NOT NULL
                             THEN (r.data_pesagem::timestamp AT TIME ZONE 'America/Sao_Paulo')
                           ELSE now()
                         END;

            INSERT INTO public.animais
                (tenant_id, fazenda_id, lote_id, pasto_id, brinco, brinco_eletronico, sexo, raca,
                 data_nascimento, peso_inicial, peso_atual, categoria, categoria_manual,
                 mae_brinco, pai_brinco, origem, valor_compra, observacao, status,
                 especie_id, aptidao_id, created_at)
            VALUES
                (p_tenant_id, p_fazenda_id, r.lote_id, r.pasto_id, btrim(r.brinco),
                 nullif(btrim(r.brinco_eletronico), ''), upper(btrim(r.sexo)), btrim(r.raca),
                 r.data_nascimento, r.peso_atual, r.peso_atual,
                 nullif(btrim(r.categoria), ''), nullif(btrim(r.categoria), '') IS NOT NULL,
                 nullif(btrim(r.mae_brinco), ''), nullif(btrim(r.pai_brinco), ''),
                 coalesce(nullif(btrim(r.origem), ''), 'IMPORTACAO'), r.valor_compra,
                 nullif(btrim(r.observacao), ''), 'ATIVO', 'bovino', 'corte', v_created)
            RETURNING id, fazenda_id INTO v_id, v_faz;

            IF r.peso_atual IS NOT NULL THEN
                INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
                VALUES (p_tenant_id, v_faz, v_id, r.peso_atual, coalesce(r.data_pesagem, v_hoje),
                        'Pesagem inicial — importação de rebanho');
            END IF;

            v_imp := v_imp + 1;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Linha % (brinco %): %', r.linha, r.brinco, SQLERRM USING ERRCODE = 'P0001';
        END;
    END LOOP;

    RETURN jsonb_build_object('ok', true, 'importados', v_imp, 'erros', '[]'::jsonb);
END;
$function$;

-- rpc_registrar_compra_animais(uuid,jsonb,jsonb,jsonb,jsonb)
CREATE OR REPLACE FUNCTION public.rpc_registrar_compra_animais(p_tenant_id uuid, p_lote jsonb, p_animais jsonb, p_nota jsonb DEFAULT NULL::jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_lote_id     uuid;
    v_nota_id     uuid := NULL;
    v_qtd         int;
    v_nf          text;
    v_forn        uuid;
    v_n_animais   int;
    v_n_contas    int := 0;
    v_n_pes       int := 0;
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data_compra date;
    v_data_pes    date;
    v_data_ent    date;
    v_created     timestamptz;
    v_n_sem_lote  int;
    v_n_lotes     int;
    v_lote_dest   uuid := NULL;
    v_lt          public.lotes%ROWTYPE;
    v_vagas       jsonb;
    v_custo       numeric;
    v_forn_nome   text;
    v_n_exist     int;
    v_qtd_antes   int;
    v_kg_antes    numeric;
    v_n_peso      int;
    v_kg_novo     numeric;
    v_qtd_rec     int;
    v_custo_tot   numeric;
    v_nf_lote     text;
    v_forn_lote   text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_lote IS NULL OR jsonb_typeof(p_lote) <> 'object' THEN
        RAISE EXCEPTION 'Dados da compra ausentes.';
    END IF;
    IF p_animais IS NULL OR jsonb_typeof(p_animais) <> 'array' OR jsonb_array_length(p_animais) = 0 THEN
        RAISE EXCEPTION 'Informe os animais da compra.';
    END IF;
    IF p_contas IS NULL THEN
        p_contas := '[]'::jsonb;
    END IF;
    IF jsonb_typeof(p_contas) <> 'array' THEN
        RAISE EXCEPTION 'Contas a pagar em formato inválido.';
    END IF;

    v_lote_id     := coalesce(nullif(p_lote->>'id', '')::uuid, gen_random_uuid());
    v_qtd         := (p_lote->>'quantidade_cabecas')::int;
    v_nf          := nullif(btrim(p_lote->>'nota_fiscal'), '');
    v_forn        := nullif(p_lote->>'fornecedor_id', '')::uuid;
    v_data_compra := nullif(p_lote->>'data_compra', '')::date;
    v_data_pes    := nullif(p_lote->>'data_pesagem', '')::date;

    IF v_qtd IS NULL OR v_qtd < 1 THEN
        RAISE EXCEPTION 'Quantidade de cabeças inválida.';
    END IF;
    IF jsonb_array_length(p_animais) <> v_qtd THEN
        RAISE EXCEPTION 'A compra informa % cabeças, mas % animais foram enviados.', v_qtd, jsonb_array_length(p_animais);
    END IF;
    IF v_data_compra IS NULL THEN
        RAISE EXCEPTION 'Informe a data da compra.';
    END IF;
    IF v_data_compra > v_hoje THEN
        RAISE EXCEPTION 'A data da compra não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_pes IS NOT NULL AND v_data_pes > v_hoje THEN
        RAISE EXCEPTION 'A data da pesagem não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;

    -- Data da pesagem de entrada = data da pesagem da compra (senão a data da compra).
    -- A trigger fn_valida_data_pesagem (20261208110000) toma como ENTRADA do animal a
    -- data_compra do lote de compra: a pesagem não pode ser anterior a ela.
    -- animais.created_at também é a data da compra (a entrada nunca fica depois da pesagem).
    v_data_ent := coalesce(v_data_pes, v_data_compra);
    IF v_data_ent < v_data_compra THEN
        RAISE EXCEPTION 'A data da pesagem (%) não pode ser anterior à data da compra (%).',
            to_char(v_data_ent, 'DD/MM/YYYY'), to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    v_created  := (v_data_compra::timestamp AT TIME ZONE 'America/Sao_Paulo');

    -- Sexo obrigatório (antes: lote fechado gravava NULL)
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(sexo text)
                WHERE a.sexo IS NULL OR upper(btrim(a.sexo)) NOT IN ('M', 'F')) THEN
        RAISE EXCEPTION 'Informe o sexo (macho ou fêmea) de todos os animais da compra.' USING ERRCODE = 'P0001';
    END IF;

    -- Peso individual na mesma faixa do CHECK de pesagens
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(peso_inicial numeric)
                WHERE a.peso_inicial IS NOT NULL AND (a.peso_inicial < 5 OR a.peso_inicial > 1500)) THEN
        RAISE EXCEPTION 'Peso individual fora da faixa aceita (5 a 1500 kg).' USING ERRCODE = 'P0001';
    END IF;

    -- Lote destino: um só para todos os animais; do tenant; ATIVO/PENDENTE
    SELECT count(*) FILTER (WHERE a.lote_id IS NULL),
           count(DISTINCT a.lote_id),
           (array_agg(DISTINCT a.lote_id) FILTER (WHERE a.lote_id IS NOT NULL))[1]
      INTO v_n_sem_lote, v_n_lotes, v_lote_dest
      FROM jsonb_to_recordset(p_animais) AS a(lote_id uuid);
    IF v_n_lotes > 1 OR (v_n_lotes = 1 AND v_n_sem_lote > 0) THEN
        RAISE EXCEPTION 'Todos os animais da compra devem ir para o mesmo lote de destino.' USING ERRCODE = 'P0001';
    END IF;
    IF v_lote_dest IS NOT NULL THEN
        SELECT l.* INTO v_lt
          FROM public.lotes l
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
         FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Lote de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF upper(coalesce(v_lt.status, 'ATIVO')) NOT IN ('ATIVO', 'PENDENTE') THEN
            RAISE EXCEPTION 'O lote de destino está % e não recebe animais. Escolha um lote Ativo ou Pendente.',
                upper(v_lt.status) USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Limite do plano (o trigger só conta linha a linha; aqui conferimos a compra inteira)
    v_vagas := public.fn_animais_vagas(p_tenant_id);
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_qtd THEN
        RAISE EXCEPTION 'Limite de % animais do plano seria ultrapassado: restam % vaga(s) e a compra tem % cabeças.',
            v_vagas->>'limite', v_vagas->>'vagas', v_qtd USING ERRCODE = 'P0001';
    END IF;

    -- NF duplicada para o mesmo fornecedor (corrida entre dois cliques/usuários)
    IF v_nf IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM public.lotes_compra l
                    WHERE l.tenant_id = p_tenant_id AND l.fornecedor_id IS NOT DISTINCT FROM v_forn
                      AND l.nota_fiscal = v_nf) THEN
            RAISE EXCEPTION 'Já existe uma compra com a NF % para este fornecedor.', v_nf USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Nota de entrada (opcional)
    IF p_nota IS NOT NULL AND jsonb_typeof(p_nota) = 'object' THEN
        IF EXISTS (SELECT 1 FROM public.notas_entrada n
                    WHERE n.tenant_id = p_tenant_id
                      AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_nota->>'fornecedor_id', '')::uuid
                      AND n.numero_nota = p_nota->>'numero_nota') THEN
            RAISE EXCEPTION 'A NF % deste fornecedor já foi lançada em Notas de Entrada.', p_nota->>'numero_nota'
                USING ERRCODE = 'P0001';
        END IF;
        INSERT INTO public.notas_entrada
            (tenant_id, fazenda_id, fornecedor_id, numero_nota, data_emissao, data_entrada,
             valor_liquido, valor_total, observacoes)
        SELECT p_tenant_id, r.fazenda_id, r.fornecedor_id, r.numero_nota, r.data_emissao,
               coalesce(r.data_entrada, r.data_emissao), r.valor_liquido, r.valor_total, r.observacoes
          FROM jsonb_to_record(p_nota) AS r(
                fazenda_id uuid, fornecedor_id uuid, numero_nota text, data_emissao date,
                data_entrada date, valor_liquido numeric, valor_total numeric, observacoes text)
        RETURNING id INTO v_nota_id;
    END IF;

    -- Lote de compra
    INSERT INTO public.lotes_compra
        (id, tenant_id, fazenda_id, fornecedor_id, data_compra, data_chegada, data_pesagem,
         nota_fiscal, gta_numero, gta_serie, gta_emissao, gta_validade, municipio_origem, uf_origem,
         nome_corretor, comissao_corretor, observacoes, quantidade_cabecas, valor_total,
         valor_desconto, peso_total_kg, peso_medio_kg, preco_arroba, total_arrobas,
         fazenda_destino_id, raca_predominante, categoria_predominante, finalidade,
         transportadora, motorista, placa_veiculo, valor_frete, frete_por_conta,
         exige_quarentena, dias_quarentena, status, integracao_financeira, forma_pagamento,
         valor_entrada, num_parcelas, intervalo_parcelas_dias, data_primeiro_vencimento,
         nota_entrada_id)
    SELECT v_lote_id, p_tenant_id, r.fazenda_id, r.fornecedor_id, r.data_compra, r.data_chegada, r.data_pesagem,
           v_nf, r.gta_numero, r.gta_serie, r.gta_emissao, r.gta_validade, r.municipio_origem, r.uf_origem,
           r.nome_corretor, coalesce(r.comissao_corretor, 0), r.observacoes, v_qtd, coalesce(r.valor_total, 0),
           coalesce(r.valor_desconto, 0), r.peso_total_kg, r.peso_medio_kg, r.preco_arroba, r.total_arrobas,
           r.fazenda_destino_id, r.raca_predominante, r.categoria_predominante, r.finalidade,
           r.transportadora, r.motorista, r.placa_veiculo, r.valor_frete, coalesce(r.frete_por_conta, 'CIF'),
           coalesce(r.exige_quarentena, false), coalesce(r.dias_quarentena, 14), coalesce(r.status, 'PENDENTE'),
           coalesce(r.integracao_financeira, 'new'), coalesce(r.forma_pagamento, 'prazo'),
           r.valor_entrada, coalesce(r.num_parcelas, 1), coalesce(r.intervalo_parcelas_dias, 30),
           r.data_primeiro_vencimento, v_nota_id
      FROM jsonb_to_record(p_lote) AS r(
            fazenda_id uuid, fornecedor_id uuid, data_compra date, data_chegada date, data_pesagem date,
            gta_numero text, gta_serie text, gta_emissao date, gta_validade date, municipio_origem text,
            uf_origem text, nome_corretor text, comissao_corretor numeric, observacoes text,
            valor_total numeric, valor_desconto numeric, peso_total_kg numeric, peso_medio_kg numeric,
            preco_arroba numeric, total_arrobas numeric, fazenda_destino_id uuid, raca_predominante text,
            categoria_predominante text, finalidade text, transportadora text, motorista text,
            placa_veiculo text, valor_frete numeric, frete_por_conta text, exige_quarentena boolean,
            dias_quarentena int, status text, integracao_financeira text, forma_pagamento text,
            valor_entrada numeric, num_parcelas int, intervalo_parcelas_dias int,
            data_primeiro_vencimento date);

    -- Animais (brinco repetido no rebanho estoura o índice único e desfaz tudo)
    INSERT INTO public.animais
        (tenant_id, lote_compra_id, fazenda_id, lote_id, raca, categoria, finalidade, valor_compra,
         origem, status, brinco, brinco_eletronico, sexo, peso_inicial, peso_atual, created_at,
         data_nascimento, data_nascimento_estimada)
    SELECT p_tenant_id, v_lote_id, a.fazenda_id, a.lote_id, a.raca, a.categoria, a.finalidade, a.valor_compra,
           coalesce(a.origem, 'COMPRA'), coalesce(a.status, 'ATIVO'), btrim(a.brinco), a.brinco_eletronico,
           upper(btrim(a.sexo)), a.peso_inicial, a.peso_atual, v_created,
           -- nascimento estimado pela idade média informada na compra (nunca depois da compra)
           CASE WHEN a.data_nascimento IS NOT NULL
                 AND a.data_nascimento <= coalesce(v_data_compra, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
                THEN a.data_nascimento END,
           coalesce(a.data_nascimento IS NOT NULL AND a.data_nascimento_estimada, false)
      FROM jsonb_to_recordset(p_animais) AS a(
            brinco text, brinco_eletronico text, sexo text, peso_inicial numeric, peso_atual numeric,
            fazenda_id uuid, lote_id uuid, raca text, categoria text, finalidade text,
            valor_compra numeric, status text, origem text,
            data_nascimento date, data_nascimento_estimada boolean);
    GET DIAGNOSTICS v_n_animais = ROW_COUNT;

    -- Pesagem de entrada: uma por animal com peso (dá base ao GMD). Instrução separada da
    -- dos animais para os triggers de pesagens enxergarem as linhas já gravadas.
    INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
    SELECT p_tenant_id, an.fazenda_id, an.id, an.peso_inicial, v_data_ent, 'Pesagem de entrada — compra'
      FROM public.animais an
     WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id
       AND an.deleted_at IS NULL AND an.peso_inicial IS NOT NULL AND an.peso_inicial > 0;
    GET DIAGNOSTICS v_n_pes = ROW_COUNT;

    -- Lote destino: soma custo, quantidade e peso de entrada
    IF v_lote_dest IS NOT NULL THEN
        SELECT greatest(0, coalesce(c.valor_total, 0) - coalesce(c.valor_desconto, 0))
               + CASE WHEN c.frete_por_conta = 'FOB' THEN coalesce(c.valor_frete, 0) ELSE 0 END
               + coalesce(c.comissao_corretor, 0)
          INTO v_custo
          FROM public.lotes_compra c WHERE c.id = v_lote_id;

        SELECT count(*) INTO v_n_exist
          FROM public.animais an
         WHERE an.lote_id = v_lote_dest AND an.tenant_id = p_tenant_id AND an.deleted_at IS NULL
           AND an.lote_compra_id IS DISTINCT FROM v_lote_id
           AND upper(coalesce(an.status, '')) NOT IN
               ('ABATIDO','MORTO','VENDIDO','EXCLUIDO','TRANSFERIDO','DESCARTADO','EXTRAVIADO');

        SELECT count(*) FILTER (WHERE an.peso_inicial > 0),
               coalesce(sum(an.peso_inicial) FILTER (WHERE an.peso_inicial > 0), 0)
          INTO v_n_peso, v_kg_novo
          FROM public.animais an
         WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id AND an.deleted_at IS NULL;

        v_qtd_antes := greatest(coalesce(v_lt.quantidade_recebida, 0), v_n_exist);
        v_kg_antes  := coalesce(v_lt.peso_entrada, 0) * v_qtd_antes;
        v_qtd_rec   := coalesce(v_lt.quantidade_recebida, 0) + v_n_animais;
        v_custo_tot := coalesce(v_lt.custo_total_aquisicao, 0) + coalesce(v_custo, 0);

        SELECT p.nome INTO v_forn_nome FROM public.parceiros p WHERE p.id = v_forn;
        v_nf_lote   := v_nf;
        v_forn_lote := v_forn_nome;

        UPDATE public.lotes l
           SET custo_total_aquisicao = v_custo_tot,
               quantidade_recebida   = v_qtd_rec,
               custo_por_cabeca      = round(v_custo_tot / nullif(v_qtd_rec, 0), 2),
               peso_entrada          = CASE
                                         WHEN v_n_peso > 0 AND (v_qtd_antes + v_n_peso) > 0
                                           THEN round((v_kg_antes + v_kg_novo) / (v_qtd_antes + v_n_peso), 2)
                                         ELSE l.peso_entrada
                                       END,
               data_inicio           = coalesce(l.data_inicio,
                                                nullif(p_lote->>'data_chegada', '')::date, v_data_compra),
               finalidade            = CASE WHEN nullif(btrim(l.finalidade), '') IS NULL
                                            THEN nullif(btrim(p_lote->>'finalidade'), '')
                                            ELSE l.finalidade END,
               nf_numero             = CASE
                                         WHEN v_nf_lote IS NULL THEN l.nf_numero
                                         WHEN nullif(btrim(l.nf_numero), '') IS NULL THEN v_nf_lote
                                         WHEN position(v_nf_lote IN l.nf_numero) > 0 THEN l.nf_numero
                                         ELSE l.nf_numero || ', ' || v_nf_lote
                                       END,
               fornecedor            = CASE
                                         WHEN v_forn_lote IS NULL THEN l.fornecedor
                                         WHEN nullif(btrim(l.fornecedor), '') IS NULL THEN v_forn_lote
                                         WHEN position(v_forn_lote IN l.fornecedor) > 0 THEN l.fornecedor
                                         ELSE l.fornecedor || ' / ' || v_forn_lote
                                       END
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;

        UPDATE public.lotes_compra
           SET lote_destino_id       = v_lote_dest,
               lote_custo_aplicado   = coalesce(v_custo, 0),
               lote_qtd_aplicada     = v_n_animais,
               lote_peso_aplicado_kg = v_kg_novo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- Contas a pagar (parcelas do vendedor + frete FOB), já vinculadas à compra
    IF jsonb_array_length(p_contas) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric, data_vencimento date)
                    WHERE c.valor_total IS NULL OR c.valor_total <= 0 OR c.data_vencimento IS NULL) THEN
            RAISE EXCEPTION 'Conta a pagar com valor ou vencimento inválido.';
        END IF;
        INSERT INTO public.contas_pagar
            (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
             categoria_id)
        SELECT p_tenant_id, c.fazenda_id, c.fornecedor_id, c.descricao, c.valor_total, c.data_vencimento,
               'PENDENTE', v_lote_id,
               -- parcelas do vendedor, frete e comissão são custo de aquisição do gado
               public.fn_categoria_financeira(p_tenant_id, 'Compra de Animais', '#0ea5e9')
          FROM jsonb_to_recordset(p_contas) AS c(
                fazenda_id uuid, fornecedor_id uuid, descricao text, valor_total numeric, data_vencimento date);
        GET DIAGNOSTICS v_n_contas = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object(
        'lote_id', v_lote_id,
        'nota_entrada_id', v_nota_id,
        'animais', v_n_animais,
        'pesagens', v_n_pes,
        'contas', v_n_contas,
        'lote_destino_atualizado', v_lote_dest IS NOT NULL
    );
END;
$function$;

-- rpc_soft_delete_pasto(uuid,uuid)
CREATE OR REPLACE FUNCTION public.rpc_soft_delete_pasto(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_pastos', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir pastos.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    UPDATE public.pastos
    SET deleted_at = NOW()
    WHERE id = p_id AND tenant_id = v_auth_tenant;
END;
$function$;

-- transit_romaneio(uuid,uuid)
CREATE OR REPLACE FUNCTION public.transit_romaneio(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_count INT;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para confirmar a saída de romaneios.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    UPDATE romaneios
    SET status = 'Em Trânsito'
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'Pendente';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Romaneio não encontrado ou não está mais no status Pendente.';
    END IF;

    UPDATE animais
    SET status = 'EM_TRANSITO'
    WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
END;
$function$;

-- update_romaneio_dados(uuid,uuid,jsonb)
CREATE OR REPLACE FUNCTION public.update_romaneio_dados(p_id uuid, p_tenant_id uuid, p_dados jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_row         RECORD;
    v_tipo        TEXT;
    v_veiculo     TEXT;
    v_comprador   TEXT;
    v_destino     TEXT;
    v_gta         TEXT;
    v_serie       TEXT;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para editar romaneios.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT * INTO v_row FROM romaneios WHERE id = p_id AND tenant_id = v_auth_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    IF v_row.status NOT IN ('Pendente', 'Em Trânsito') THEN
        RAISE EXCEPTION 'Só é possível editar romaneio Pendente ou Em Trânsito (este está %).', v_row.status;
    END IF;

    -- tipo_destino só pode ser definido se ainda estiver nulo (romaneios antigos).
    v_tipo := v_row.tipo_destino;
    IF v_tipo IS NULL THEN
        v_tipo := upper(nullif(btrim(p_dados->>'tipo_destino'), ''));
        IF v_tipo IS NOT NULL AND v_tipo NOT IN ('VENDA', 'ABATE', 'TRANSFERENCIA') THEN
            RAISE EXCEPTION 'Tipo de destino inválido.';
        END IF;
    END IF;

    v_veiculo := upper(nullif(btrim(p_dados->>'tipo_veiculo'), ''));
    IF v_veiculo IS NOT NULL AND v_veiculo NOT IN ('TRUCK', 'CARRETA', 'BITREM', 'RODOTREM', 'OUTRO') THEN
        RAISE EXCEPTION 'Tipo de veículo inválido.';
    END IF;
    v_veiculo := coalesce(v_veiculo, v_row.tipo_veiculo, 'TRUCK');

    IF v_row.status = 'Pendente' THEN
        v_comprador := nullif(btrim(p_dados->>'comprador'), '');
        v_destino   := nullif(btrim(p_dados->>'destino'), '');
        v_gta       := nullif(btrim(p_dados->>'gta_numero'), '');
        v_serie     := nullif(btrim(p_dados->>'gta_serie'), '');
        IF v_comprador IS NULL THEN RAISE EXCEPTION 'Informe o comprador / destinatário.'; END IF;
        IF v_destino   IS NULL THEN RAISE EXCEPTION 'Informe o destino do embarque.'; END IF;
        IF v_gta       IS NULL THEN RAISE EXCEPTION 'O número da GTA é obrigatório.'; END IF;

        IF EXISTS (
            SELECT 1 FROM romaneios r
            WHERE r.tenant_id = v_auth_tenant AND r.id <> p_id
              AND r.gta_numero = v_gta
              AND coalesce(r.gta_serie, '') = coalesce(v_serie, '')
              AND r.status <> 'Cancelado'
        ) THEN
            RAISE EXCEPTION 'Já existe outro romaneio ativo com a GTA % (série %).', v_gta, coalesce(v_serie, '—');
        END IF;

        UPDATE romaneios SET
            comprador      = v_comprador,
            comprador_cnpj = nullif(btrim(p_dados->>'comprador_cnpj'), ''),
            destino        = v_destino,
            data           = COALESCE((p_dados->>'data_embarque')::DATE, v_row.data),
            gta_numero     = v_gta,
            gta_serie      = v_serie,
            nfe            = nullif(btrim(p_dados->>'nfe_numero'), ''),
            placa          = nullif(btrim(p_dados->>'placa_veiculo'), ''),
            motorista      = nullif(btrim(p_dados->>'motorista'), ''),
            tipo_veiculo   = v_veiculo,
            observacoes    = nullif(btrim(p_dados->>'observacoes'), ''),
            tipo_destino   = v_tipo,
            updated_at     = now()
        WHERE id = p_id AND tenant_id = v_auth_tenant;
    ELSE
        UPDATE romaneios SET
            nfe          = nullif(btrim(p_dados->>'nfe_numero'), ''),
            placa        = nullif(btrim(p_dados->>'placa_veiculo'), ''),
            motorista    = nullif(btrim(p_dados->>'motorista'), ''),
            tipo_veiculo = v_veiculo,
            observacoes  = nullif(btrim(p_dados->>'observacoes'), ''),
            tipo_destino = v_tipo,
            updated_at   = now()
        WHERE id = p_id AND tenant_id = v_auth_tenant;
    END IF;
END;
$function$;
