-- Peso por unidade (kg) do insumo: permite lançar trato com insumo cadastrado em saco.
--
-- Antes: insumo em saco/litro/dose/un era recusado no trato ("sem conversão para kg") porque o
-- cadastro não guarda quanto pesa uma unidade. Agora o produto tem um campo opcional
-- `peso_unitario_kg` (kg por saco/unidade). A conversão para kg é:
--   * kg/g/tonelada: como antes;
--   * outra unidade COM peso_unitario_kg informado: quantidade_kg = quantidade * peso;
--   * outra unidade SEM o peso: continua recusada, com mensagem que diz como resolver.
-- A baixa de estoque continua na unidade do produto (saco); só a quantidade do trato (em kg) é
-- convertida, e o custo por kg aplicado ao animal = custo por saco / peso do saco.
--
-- Atenção: NUNCA aplicar com `supabase db push`.

ALTER TABLE public.produtos
  ADD COLUMN IF NOT EXISTS peso_unitario_kg numeric(12,4);

ALTER TABLE public.produtos DROP CONSTRAINT IF EXISTS produtos_peso_unitario_kg_positivo;
ALTER TABLE public.produtos
  ADD CONSTRAINT produtos_peso_unitario_kg_positivo CHECK (peso_unitario_kg IS NULL OR peso_unitario_kg > 0);

COMMENT ON COLUMN public.produtos.peso_unitario_kg IS
  'Peso em kg de uma unidade do estoque quando a unidade não é de massa (saco, fardo, un). Usado para converter o trato da nutrição para kg.';

CREATE OR REPLACE FUNCTION public.fn_fator_kg_produto(p_unidade text, p_peso_unitario_kg numeric)
RETURNS numeric
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $function$
    SELECT COALESCE(
        public.fn_fator_kg(p_unidade),
        CASE WHEN p_peso_unitario_kg IS NOT NULL AND p_peso_unitario_kg > 0 THEN p_peso_unitario_kg END
    )
$function$;

GRANT EXECUTE ON FUNCTION public.fn_fator_kg_produto(text, numeric) TO authenticated, service_role;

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
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar tratos de nutrição.';
    END IF;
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

CREATE OR REPLACE FUNCTION public.get_saldo_insumos_deposito(p_tenant_id uuid, p_deposito_id uuid, p_produto_ids uuid[])
 RETURNS TABLE(produto_id uuid, saldo numeric, unidade text, fator_kg numeric, saldo_kg numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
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
