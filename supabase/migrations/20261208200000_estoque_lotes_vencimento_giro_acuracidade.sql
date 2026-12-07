-- Estoque: lotes e validade reais, vencimentos próximos, giro e acuracidade do dashboard.
--
-- Antes: "Vencimentos próximos" contava TODO produto de categoria Medicamento/Vacina (sem olhar
-- validade), o giro era fixo em 0 e a acuracidade fixa em 98,5. saldos_por_lote estava vazio.
-- Agora o saldo por lote é DERIVADO do razão imutável (movimentacoes_estoque), sem tabela nova.

-- ── 1. Saldo por lote (FEFO) derivado do razão ───────────────────────────────
-- Simula o razão em ordem cronológica, por produto+depósito, só para produtos que têm
-- movimentação com lote. Entrada com lote cria/soma o lote; saída com lote consome aquele
-- lote; saída sem lote consome primeiro o estoque sem lote e depois os lotes que existiam
-- NAQUELE momento por FEFO (menor validade primeiro, sem validade por último). Um lote que
-- entra depois nunca é consumido retroativamente.
CREATE OR REPLACE FUNCTION public.get_lotes_estoque(
    p_tenant_id uuid,
    p_fazenda_id uuid DEFAULT NULL::uuid,
    p_produto_id uuid DEFAULT NULL::uuid
)
RETURNS TABLE (
    produto_id uuid,
    produto_nome text,
    deposito_id uuid,
    lote text,
    validade date,
    quantidade numeric,
    dias_para_vencer integer
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    r RECORD;
    v_prod uuid;
    v_dep uuid;
    v_nome text;
    v_lotes text[] := ARRAY[]::text[];
    v_vals date[] := ARRAY[]::date[];
    v_qtds numeric[] := ARRAY[]::numeric[];
    v_pool numeric := 0;
    v_idx int;
    v_resto numeric;
    v_take numeric;
    v_best int;
    i int;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    FOR r IN
        SELECT m.produto_id AS pid, m.deposito_id AS did, p.nome AS pnome,
               NULLIF(NULLIF(btrim(m.lote), ''), 'GERAL') AS lote,
               m.data_validade AS val, m.quantidade AS qtd,
               CASE WHEN m.tipo = 'ENTRADA' THEN 1
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO') THEN -1 ELSE 0 END AS sinal
          FROM movimentacoes_estoque m
          JOIN produtos p ON p.id = m.produto_id AND p.deleted_at IS NULL
         WHERE m.tenant_id = p_tenant_id
           AND m.deposito_id IS NOT NULL
           AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
           AND m.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
           AND (p_produto_id IS NULL OR m.produto_id = p_produto_id)
           AND m.produto_id IN (SELECT x.produto_id FROM movimentacoes_estoque x
                                 WHERE x.tenant_id = p_tenant_id
                                   AND NULLIF(NULLIF(btrim(x.lote), ''), 'GERAL') IS NOT NULL
                                   AND (p_produto_id IS NULL OR x.produto_id = p_produto_id))
         ORDER BY m.produto_id, m.deposito_id, m.data_movimentacao, m.created_at,
                  (CASE WHEN m.tipo = 'ENTRADA' THEN 0 ELSE 1 END), m.id
    LOOP
        -- troca de grupo (produto+depósito): descarrega os lotes do grupo anterior
        IF v_prod IS DISTINCT FROM r.pid OR v_dep IS DISTINCT FROM r.did THEN
            IF v_prod IS NOT NULL THEN
                FOR i IN 1 .. COALESCE(array_length(v_lotes, 1), 0) LOOP
                    IF v_qtds[i] > 0 THEN
                        produto_id := v_prod; produto_nome := v_nome; deposito_id := v_dep;
                        lote := v_lotes[i]; validade := v_vals[i]; quantidade := v_qtds[i];
                        dias_para_vencer := CASE WHEN v_vals[i] IS NULL THEN NULL ELSE (v_vals[i] - v_hoje)::int END;
                        RETURN NEXT;
                    END IF;
                END LOOP;
            END IF;
            v_prod := r.pid; v_dep := r.did; v_nome := r.pnome;
            v_lotes := ARRAY[]::text[]; v_vals := ARRAY[]::date[]; v_qtds := ARRAY[]::numeric[];
            v_pool := 0;
        END IF;

        IF r.sinal = 0 THEN
            CONTINUE;
        END IF;

        IF r.sinal = 1 THEN
            IF r.lote IS NULL THEN
                v_pool := v_pool + r.qtd;
            ELSE
                v_idx := array_position(v_lotes, r.lote);
                IF v_idx IS NULL THEN
                    v_lotes := v_lotes || r.lote;
                    v_vals := v_vals || r.val;
                    v_qtds := v_qtds || r.qtd;
                ELSE
                    v_qtds[v_idx] := v_qtds[v_idx] + r.qtd;
                    IF v_vals[v_idx] IS NULL OR (r.val IS NOT NULL AND r.val < v_vals[v_idx]) THEN
                        v_vals[v_idx] := r.val;
                    END IF;
                END IF;
            END IF;
        ELSE
            v_idx := CASE WHEN r.lote IS NULL THEN NULL ELSE array_position(v_lotes, r.lote) END;
            IF v_idx IS NOT NULL THEN
                v_qtds[v_idx] := GREATEST(v_qtds[v_idx] - r.qtd, 0);
            ELSE
                -- sem lote (ou lote desconhecido): estoque sem lote primeiro, depois FEFO
                v_take := LEAST(v_pool, r.qtd);
                v_pool := v_pool - v_take;
                v_resto := r.qtd - v_take;
                WHILE v_resto > 0 LOOP
                    v_best := NULL;
                    FOR i IN 1 .. COALESCE(array_length(v_lotes, 1), 0) LOOP
                        IF v_qtds[i] > 0 AND (
                            v_best IS NULL
                            OR (v_vals[i] IS NOT NULL AND (v_vals[v_best] IS NULL OR v_vals[i] < v_vals[v_best]))
                        ) THEN
                            v_best := i;
                        END IF;
                    END LOOP;
                    EXIT WHEN v_best IS NULL;
                    v_take := LEAST(v_qtds[v_best], v_resto);
                    v_qtds[v_best] := v_qtds[v_best] - v_take;
                    v_resto := v_resto - v_take;
                END LOOP;
            END IF;
        END IF;
    END LOOP;

    -- último grupo
    IF v_prod IS NOT NULL THEN
        FOR i IN 1 .. COALESCE(array_length(v_lotes, 1), 0) LOOP
            IF v_qtds[i] > 0 THEN
                produto_id := v_prod; produto_nome := v_nome; deposito_id := v_dep;
                lote := v_lotes[i]; validade := v_vals[i]; quantidade := v_qtds[i];
                dias_para_vencer := CASE WHEN v_vals[i] IS NULL THEN NULL ELSE (v_vals[i] - v_hoje)::int END;
                RETURN NEXT;
            END IF;
        END LOOP;
    END IF;
    RETURN;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_lotes_estoque(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_lotes_estoque(uuid, uuid, uuid) TO authenticated, service_role;

-- ── 2. Stats do dashboard: vencimentos reais, giro e acuracidade ─────────────
CREATE OR REPLACE FUNCTION public.get_inventory_dashboard_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_capital numeric;
    v_rupturas integer;
    v_a_vencer integer;
    v_vencidos integer;
    v_saidas_90d numeric;
    v_giro numeric;
    v_acuracidade numeric;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    -- Capital imobilizado (valor do estoque)
    SELECT COALESCE(SUM(p.estoque_atual * p.custo_medio), 0) INTO v_capital
      FROM public.produtos p
     WHERE p.tenant_id = p_tenant_id AND p.is_storable = true
       AND p.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id);

    -- Rupturas (abaixo do mínimo)
    SELECT COUNT(*) INTO v_rupturas
      FROM public.produtos p
     WHERE p.tenant_id = p_tenant_id AND p.is_storable = true
       AND p.deleted_at IS NULL
       AND p.estoque_atual < p.estoque_minimo
       AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id);

    -- Vencimentos: produtos com saldo em lote que vence em até 30 dias (ou já venceu)
    SELECT COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade <= v_hoje + 30),
           COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade < v_hoje)
      INTO v_a_vencer, v_vencidos
      FROM public.get_lotes_estoque(p_tenant_id, p_fazenda_id, NULL) l
     WHERE l.validade IS NOT NULL;

    -- Giro anualizado: valor consumido nos últimos 90 dias (sem transferências e estornos)
    -- projetado para 365 dias, dividido pelo capital atual.
    SELECT COALESCE(SUM(m.quantidade * COALESCE(m.custo_unitario, 0)), 0) INTO v_saidas_90d
      FROM public.movimentacoes_estoque m
     WHERE m.tenant_id = p_tenant_id
       AND m.tipo IN ('SAIDA', 'CONSUMO')
       AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
       AND m.deleted_at IS NULL
       AND m.data_movimentacao >= v_hoje - 90
       AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                        WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT);
    v_giro := CASE WHEN v_capital > 0 THEN ROUND((v_saidas_90d * 365.0 / 90.0) / v_capital, 2) ELSE 0 END;

    -- Acuracidade: média das contagens (inventários) concluídas nos últimos 180 dias
    SELECT ROUND(AVG(a.accuracy), 1) INTO v_acuracidade
      FROM public.auditorias_estoque a
     WHERE a.tenant_id = p_tenant_id
       AND a.status = 'completed'
       AND a.accuracy IS NOT NULL
       AND a.data >= v_hoje - 180
       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id);

    RETURN json_build_object(
        'capital_imobilizado', v_capital,
        'itens_ruptura', v_rupturas,
        'itens_maturidade', COALESCE(v_a_vencer, 0),
        'itens_vencidos', COALESCE(v_vencidos, 0),
        'giro_anual', v_giro,
        'acuracidade', v_acuracidade
    );
END;
$function$;

-- ── 3. Resumo de saúde (relatório): acuracidade real em vez de 98,5 fixo ──────
CREATE OR REPLACE FUNCTION public.get_inventory_health(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'total_patrimonio', COALESCE(SUM(p.estoque_atual * p.custo_medio), 0),
    'itens_falta', COUNT(*) FILTER (WHERE p.estoque_atual <= p.estoque_minimo),
    'acuracidade', (SELECT ROUND(AVG(a.accuracy), 1)
                      FROM public.auditorias_estoque a
                     WHERE a.tenant_id = p_tenant_id
                       AND a.status = 'completed'
                       AND a.accuracy IS NOT NULL
                       AND a.data >= CURRENT_DATE - 180
                       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)))
    FROM public.produtos p
   WHERE p.tenant_id = p_tenant_id
     AND p.deleted_at IS NULL
     AND p.is_storable = true
     AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id);
$function$;
