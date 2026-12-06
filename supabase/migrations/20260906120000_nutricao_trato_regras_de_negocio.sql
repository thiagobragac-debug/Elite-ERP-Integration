-- =============================================================================
-- Nutrição — regras de negócio do lançamento de trato (revisão 2026-12-06)
--
-- Corrige em apply_nutrition_feed:
--   1. passa a gravar nutricao_animais (a tela lê só essa tabela: histórico de
--      tratos, dossiê da dieta, bloqueio de exclusão e KPIs de CA/consumo);
--   2. lote sem animais ativos deixa de ser pulado em silêncio (erro explícito);
--   4. custo calculado NO SERVIDOR a partir do custo médio atual do produto
--      (antes vinha do navegador = custo congelado na formulação) e valida que
--      a dieta existe, está liberada e que cada insumo pertence à dieta;
--   5. vigência bloqueante da dieta passa a ser imposta (data do trato);
--   6. quantidades convertidas p/ a unidade do produto (kg/g/t) em vez de gravar
--      kg como se fosse a unidade do estoque; unidade sem conversão é recusada.
-- Cria get_saldo_insumos_deposito (saldo por produto+depósito, mesma fórmula do
-- trigger fn_check_negative_stock) para a tela comparar saldo de verdade.
--
-- Atenção: NUNCA aplicar com `supabase db push` (histórico dessincronizado).
-- Aplicar com: npx supabase db query --linked -f <este arquivo>   (no terminal)
-- =============================================================================

-- ── 0. nutricao_animais passa a registrar o depósito de origem ───────────────
ALTER TABLE public.nutricao_animais
    ADD COLUMN IF NOT EXISTS deposito_id UUID REFERENCES public.depositos(id) ON DELETE SET NULL;

-- ── 1. Fator de conversão unidade → kg (NULL = unidade sem conversão) ────────
CREATE OR REPLACE FUNCTION public.fn_fator_kg(p_unidade TEXT)
RETURNS NUMERIC
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE
        WHEN p_unidade IS NULL OR btrim(p_unidade) = ''                               THEN 1::numeric
        WHEN upper(btrim(p_unidade)) IN ('KG', 'KGS', 'QUILO', 'QUILOS')              THEN 1::numeric
        WHEN upper(btrim(p_unidade)) IN ('G', 'GR', 'GRAMA', 'GRAMAS')                THEN 0.001::numeric
        WHEN upper(btrim(p_unidade)) IN ('T', 'TON', 'TONELADA', 'TONELADAS')         THEN 1000::numeric
        ELSE NULL
    END
$$;

-- ── 2. Saldo por produto + depósito (fórmula idêntica à do trigger) ──────────
CREATE OR REPLACE FUNCTION public.get_saldo_insumos_deposito(
    p_tenant_id UUID,
    p_deposito_id UUID,
    p_produto_ids UUID[]
)
RETURNS TABLE (produto_id UUID, saldo NUMERIC, unidade TEXT, fator_kg NUMERIC, saldo_kg NUMERIC)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    RETURN QUERY
    SELECT
        p.id,
        COALESCE(s.saldo, 0),
        p.unidade_medida,
        public.fn_fator_kg(p.unidade_medida),
        COALESCE(s.saldo, 0) * public.fn_fator_kg(p.unidade_medida)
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
$$;

GRANT EXECUTE ON FUNCTION public.get_saldo_insumos_deposito(UUID, UUID, UUID[]) TO authenticated;

-- ── 3. apply_nutrition_feed ──────────────────────────────────────────────────
-- Payload (por item): lote_id | animal_id, dieta_id, data_trato, deposito_id,
-- insumos[{produto_id, quantidade (kg)}]. `custo_medio` e `dieta_nome`
-- eventualmente enviados pelo cliente são IGNORADOS: o servidor usa o cadastro.
CREATE OR REPLACE FUNCTION public.apply_nutrition_feed(p_payload JSON, p_tenant_id UUID, p_fazenda_id UUID)
RETURNS VOID AS $$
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

    FOR item IN SELECT * FROM json_array_elements(p_payload)
    LOOP
        v_animal_id   := NULLIF(item->>'animal_id', '')::UUID;
        v_lote_id     := NULLIF(item->>'lote_id', '')::UUID;
        v_deposito_id := NULLIF(item->>'deposito_id', '')::UUID;
        v_data        := (item->>'data_trato')::DATE;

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
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, 'SAIDA',
                    v_qty_un, v_custo_un, v_data,
                    'Trato Animal [Dieta: ' || v_dieta.nome || ']', 'Sistema Automático'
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
                    data_consumo, fase
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_aid, v_dieta.id, v_produto_id, v_lote_id,
                    v_qty_kg / v_num_animais,                 -- kg por animal
                    v_custo_un / v_fator,                     -- R$/kg aplicado
                    v_valor / v_num_animais,
                    v_data, v_fase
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
                data_consumo, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_aid, v_dieta.id, v_lote_id, v_deposito_id,
                v_total_kg / v_num_animais,
                CASE WHEN v_total_kg > 0 THEN v_total_valor / v_total_kg ELSE 0 END,
                v_total_valor / v_num_animais,
                v_data, v_fase
            );
        END LOOP;
    END LOOP;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- ── 4. Resumo dos tratos (1 linha por trato, não por animal) ─────────────────
-- A tela lista tratos; com o registro por animal, um lote de 100 cabeças geraria
-- 100 linhas. Agrupa por (momento do lançamento, data, dieta, lote|animal, depósito).
CREATE OR REPLACE FUNCTION public.get_tratos_resumo(
    p_tenant_id UUID,
    p_fazenda_id UUID DEFAULT NULL,
    p_dieta_id UUID DEFAULT NULL,
    p_limit INT DEFAULT 200
)
RETURNS TABLE (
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
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    RETURN QUERY
    SELECT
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
    GROUP BY n.created_at, n.data_consumo, n.dieta_id, d.nome, n.lote_id, l.nome,
             CASE WHEN n.lote_id IS NULL THEN n.animal_id END,
             CASE WHEN n.lote_id IS NULL THEN a.brinco END,
             CASE WHEN n.lote_id IS NULL THEN a.raca END,
             n.deposito_id, dp.nome
    ORDER BY n.data_consumo DESC, n.created_at DESC
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 200), 1), 1000);
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_tratos_resumo(UUID, UUID, UUID, INT) TO authenticated;
