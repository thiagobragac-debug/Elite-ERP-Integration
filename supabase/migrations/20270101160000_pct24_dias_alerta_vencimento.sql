-- PCT-24 (EST-19 item 1): dias de alerta de vencimento configuráveis (tenants.settings.dias_alerta_vencimento, padrão 30).
-- Partiu da definição viva de get_inventory_dashboard_stats; só mudam o prazo e o campo devolvido.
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
    v_dias_alerta integer;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    SELECT COALESCE(NULLIF((settings->>'dias_alerta_vencimento')::integer, 0), 30) INTO v_dias_alerta
      FROM tenants WHERE id = p_tenant_id;
    v_dias_alerta := COALESCE(v_dias_alerta, 30);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar os indicadores do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    -- Capital imobilizado (valor do estoque)
    -- Com fazenda: valor dos depósitos DELA (saldos_estoque x depositos.fazenda_id). Antes filtrava pela
    -- fazenda de cadastro do produto e somava o saldo da empresa inteira.
    SELECT COALESCE(SUM(s.quantidade * s.custo_medio), 0) INTO v_capital
      FROM public.saldos_estoque s
      JOIN public.produtos p ON p.id = s.produto_id AND p.deleted_at IS NULL AND p.is_storable = true
      JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL
     WHERE s.tenant_id = p_tenant_id
       AND s.quantidade > 0
       AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id);

    -- Rupturas (abaixo do mínimo)
    SELECT COUNT(*) INTO v_rupturas
      FROM public.produtos p
     WHERE p.tenant_id = p_tenant_id AND p.is_storable = true
       AND p.deleted_at IS NULL
       AND COALESCE(p.estoque_minimo, 0) > 0
       AND (SELECT COALESCE(SUM(s.quantidade), 0)
              FROM public.saldos_estoque s
              JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL
             WHERE s.produto_id = p.id
               AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)) < p.estoque_minimo;

    -- Vencimentos: produtos com saldo em lote que vence em até 30 dias (ou já venceu)
    SELECT COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade <= v_hoje + v_dias_alerta),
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
       AND COALESCE(m.origem, '') NOT IN ('INVENTARIO', 'AJUSTE')
       AND COALESCE(m.origem_destino, '') !~* '^[[:space:]]*(Perda|Quebra|Ajuste|Vencimento|Doa[cç][aã]o|Descarte)'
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
        'dias_alerta_vencimento', v_dias_alerta,
        'giro_anual', v_giro,
        'acuracidade', v_acuracidade
    );
END;
$function$;

-- Parâmetros do estoque (EST-19): só chaves conhecidas.
CREATE OR REPLACE FUNCTION public.atualizar_parametros_estoque(p_settings jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_novo jsonb := '{}'::jsonb;
    v_chave text;
    v_val jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('admin_config', 'write') THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não pode alterar os parâmetros do estoque.' USING ERRCODE = '42501';
    END IF;
    IF p_settings IS NULL OR jsonb_typeof(p_settings) <> 'object' THEN
        RAISE EXCEPTION 'Parâmetros inválidos.';
    END IF;
    FOR v_chave, v_val IN SELECT * FROM jsonb_each(p_settings) LOOP
        IF v_chave IN ('allow_negative_stock', 'permitir_consumo_vencido') THEN
            IF jsonb_typeof(v_val) <> 'boolean' THEN RAISE EXCEPTION 'O parâmetro "%" aceita só sim ou não.', v_chave; END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave = 'dias_alerta_vencimento' THEN
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < 1 OR (v_val #>> '{}')::numeric > 365
               OR (v_val #>> '{}')::numeric <> trunc((v_val #>> '{}')::numeric) THEN
                RAISE EXCEPTION 'Os dias de alerta de vencimento devem ser um número inteiro de 1 a 365.';
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave = 'inventario_aprovacao_acima_de' THEN
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < 0 THEN
                RAISE EXCEPTION 'O limite de aprovação do inventário deve ser um valor em reais, zero ou maior.';
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSE
            RAISE EXCEPTION 'Parâmetro desconhecido: %', v_chave;
        END IF;
    END LOOP;
    UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || v_novo WHERE id = v_tenant;
    RETURN v_novo;
END;
$function$;
REVOKE ALL ON FUNCTION public.atualizar_parametros_estoque(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.atualizar_parametros_estoque(jsonb) TO authenticated;
