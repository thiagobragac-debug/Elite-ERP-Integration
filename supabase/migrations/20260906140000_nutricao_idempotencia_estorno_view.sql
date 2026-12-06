-- =============================================================================
-- Nutrição — idempotência do trato, estorno e correção da view de saldo
-- (revisão 2026-12-06, 2ª parte; depende de 20260906120000 e 20260906130000)
--
--  A. apply_nutrition_feed ganha p_idempotency_key (mesma chave = trato aplicado
--     uma só vez, no servidor) e devolve JSONB {duplicado, tratos[]}. Cada item
--     do payload recebe um trato_id (nutricao_animais.trato_id já existia sem uso;
--     custos_animal ganha a coluna) e a movimentação de estoque leva
--     observacao = 'trato_id:<uuid>' para rastreio.
--  B. estornar_trato(): devolve o estoque (movimentação de ENTRADA ao custo
--     original — movimentacoes_estoque é imutável, então não há UPDATE/DELETE),
--     remove o registro do trato (nutricao_animais/custos_animal) e guarda um
--     instantâneo em nutricao_estornos (auditoria).
--  C. get_tratos_resumo: devolve trato_id e filtra por busca no servidor.
--  D. vw_estoque_deposito_saldo usava tipo='in' (valor que não existe: tudo virava
--     saída). Passa a usar a mesma fórmula do trigger de estoque negativo.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

-- ── A0. Estruturas ───────────────────────────────────────────────────────────
ALTER TABLE public.custos_animal ADD COLUMN IF NOT EXISTS trato_id UUID;
CREATE INDEX IF NOT EXISTS idx_custos_animal_trato_id ON public.custos_animal (trato_id) WHERE trato_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_nutricao_animais_trato_id ON public.nutricao_animais (trato_id) WHERE trato_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.nutricao_idempotencia (
    tenant_id  UUID NOT NULL,
    chave      TEXT NOT NULL,
    resultado  JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, chave)
);
-- sem policy: só as RPCs (SECURITY DEFINER) acessam
ALTER TABLE public.nutricao_idempotencia ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.nutricao_estornos (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id     UUID NOT NULL,
    fazenda_id    UUID,
    trato_id      UUID NOT NULL,
    motivo        TEXT NOT NULL,
    estornado_por UUID DEFAULT auth.uid(),
    estornado_em  TIMESTAMPTZ NOT NULL DEFAULT now(),
    snapshot      JSONB NOT NULL
);
ALTER TABLE public.nutricao_estornos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS nutricao_estornos_select ON public.nutricao_estornos;
CREATE POLICY nutricao_estornos_select ON public.nutricao_estornos
    FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant());

-- ── A1. apply_nutrition_feed (nova assinatura) ───────────────────────────────
-- A assinatura mudou (4º parâmetro e retorno JSONB): remove a versão antiga para
-- não deixar duas funções sobrecarregadas (o PostgREST recusaria a chamada).
DROP FUNCTION IF EXISTS public.apply_nutrition_feed(JSON, UUID, UUID);

CREATE OR REPLACE FUNCTION public.apply_nutrition_feed(
    p_payload JSON,
    p_tenant_id UUID,
    p_fazenda_id UUID,
    p_idempotency_key TEXT DEFAULT NULL
)
RETURNS JSONB AS $$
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
    v_auth_tenant := auth_helpers.get_auth_tenant();

    SELECT COALESCE((t.settings->>'allow_negative_stock')::BOOLEAN, FALSE)
      INTO v_permite_neg FROM tenants t WHERE t.id = v_auth_tenant;
    v_permite_neg := COALESCE(v_permite_neg, FALSE);
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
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

            SELECT p.id, p.nome, p.unidade_medida,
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

            v_fator := public.fn_fator_kg(v_prod.unidade_medida);
            IF v_fator IS NULL THEN
                RAISE EXCEPTION 'O produto "%" usa a unidade "%", sem conversão para kg. Cadastre o insumo em kg para lançar trato.',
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
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

REVOKE ALL ON FUNCTION public.apply_nutrition_feed(JSON, UUID, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.apply_nutrition_feed(JSON, UUID, UUID, TEXT) TO authenticated, service_role;

-- ── B. Estorno de trato ──────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.estornar_trato(p_tenant_id UUID, p_trato_id UUID, p_motivo TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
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
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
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
$$;

REVOKE ALL ON FUNCTION public.estornar_trato(UUID, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estornar_trato(UUID, UUID, TEXT) TO authenticated, service_role;

-- ── C. get_tratos_resumo com trato_id e busca no servidor ────────────────────
DROP FUNCTION IF EXISTS public.get_tratos_resumo(UUID, UUID, UUID, INT);

CREATE OR REPLACE FUNCTION public.get_tratos_resumo(
    p_tenant_id UUID,
    p_fazenda_id UUID DEFAULT NULL,
    p_dieta_id UUID DEFAULT NULL,
    p_limit INT DEFAULT 200,
    p_busca TEXT DEFAULT NULL
)
RETURNS TABLE (
    trato_id UUID,
    created_at TIMESTAMPTZ,
    data_consumo DATE,
    dieta_id UUID,
    dieta_nome TEXT,
    lote_id UUID,
    lote_nome TEXT,
    animal_id UUID,
    brinco TEXT,
    raca TEXT,
    deposito_id UUID,
    deposito_nome TEXT,
    animais BIGINT,
    quantidade_kg NUMERIC,
    valor_total NUMERIC
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_busca TEXT;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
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
$$;

GRANT EXECUTE ON FUNCTION public.get_tratos_resumo(UUID, UUID, UUID, INT, TEXT) TO authenticated;

-- ── D. View de saldo por depósito (corrige tipo='in') ────────────────────────
CREATE OR REPLACE VIEW public.vw_estoque_deposito_saldo
WITH (security_invoker = true) AS
SELECT
    fazenda_id,
    deposito_id,
    produto_id,
    SUM(
        CASE
            WHEN tipo = 'ENTRADA'                     THEN quantidade
            WHEN tipo = 'AJUSTE' AND quantidade > 0   THEN quantidade
            WHEN tipo = 'SAIDA'                       THEN -quantidade
            WHEN tipo = 'TRANSFERENCIA'               THEN -quantidade
            ELSE 0
        END
    ) AS saldo
FROM public.movimentacoes_estoque
GROUP BY fazenda_id, deposito_id, produto_id;
