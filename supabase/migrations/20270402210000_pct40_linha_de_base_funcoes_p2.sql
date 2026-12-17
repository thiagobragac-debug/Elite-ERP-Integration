-- PCT-40 / INT-29: LINHA DE BASE das funcoes (parte 2 de 2).
-- Recria, POR INTEIRO, o corpo VIVO (capturado do banco em 2026-12-16) de 25 funcoes cujo
-- corpo divergia de supabase/migrations (ou que so existiam no banco). Nao muda comportamento: o corpo e o que ja roda.
-- Reaplicar sobre o banco vivo e inocuo (md5 de pg_get_functiondef e ACLs identicos - ver relatorio INT-29).
-- GUARDA: aborta se alguma destas funcoes mudou depois da captura (nem a definicao capturada, nem a ja-recriada).
do $guarda$
declare
  v record;
  v_oid oid;
  v_md5 text;
begin
  for v in select * from (values
    ('get_ia_monte_carlo_projection', 'uuid, uuid', 'f3ad1eb7ed12b64ca4e0cb61ad5ac144'),
    ('get_lotes_estoque', 'uuid, uuid, uuid', '9f2026cec85e7edfe6a398d715b427c9'),
    ('get_manutencao_stats', 'uuid, uuid', 'c543e4dbb6798b52799e35e1725dc75b'),
    ('get_paddock_lotation_summary', 'uuid, uuid', '4b41b8775521438ef7fe87a1453d8ac9'),
    ('get_paddock_support_capacity', 'uuid, uuid', '02a20533a6f6fc4bebf6fba1234e70c9'),
    ('get_saas_global_metrics', '', '56da4e23b0d34e536854099521174315'),
    ('get_saldo_insumos_deposito', 'uuid, uuid, uuid[]', 'a298b6083c2683e4f30240152e34e05e'),
    ('get_silo_autonomy', 'uuid, uuid', 'b0afeb3c3e9cdca948eb050ed5a4f9cc'),
    ('get_total_bank_balance', 'uuid', '485f6dd367fb6eeed122afb6244a8ee2'),
    ('get_total_inventory_value', 'uuid, uuid', 'c365e4c74e2aa2c144e80e10e054dd4f'),
    ('inherit_especie_aptidao_from_animal', '', '5122688f79dba511d18a72fb64b5da63'),
    ('periodo_contabil_fechar', 'uuid, integer, integer', '873bec84aa098feec60be95bb8840740'),
    ('periodo_contabil_resumo', 'uuid, integer, integer', 'c882c1fc2da7ba68c6b50c851b01079c'),
    ('previa_encerramento_confinamento', 'uuid, uuid, date, numeric', 'a74e0fee6028d7be80cda7572c466c9a'),
    ('processar_lote_pendente', 'uuid, uuid[], numeric, date, text, uuid, uuid, boolean', '694549cc936b99f63648a6277dada2f3'),
    ('register_health_event', 'json, uuid, uuid', '0e671cae461fa6e76b4babfa5ad295ac'),
    ('registrar_adiantamento', 'uuid, text, numeric, date, uuid, text, uuid, uuid', 'e8be243bc32ee1df0221285103760904'),
    ('relocate_animals_idem', 'text, uuid[], uuid, uuid, date, text, uuid, uuid, boolean, boolean', '578371cd3ba17d2d2eb8ad2cd56c2b73'),
    ('relocate_animals', 'uuid[], uuid, uuid, date, text, uuid, uuid, boolean, boolean', '5dc8edffd214006c11a7a4de10c160bf'),
    ('reproducao_criar_cria', 'uuid, uuid, jsonb, text', 'b1f4146614d431d16b64a21cbd4666a1'),
    ('romaneio_lotes_zerados', 'uuid', '21ba94dc26130ffad6bcc316184a3297'),
    ('rpc_estoque_disponivel', 'uuid, uuid, uuid', '04e4061091e347bf1826e1c66335cbf5'),
    ('trg_inherit_animal_especie_aptidao', '', '276a0aac349ae2f66ac41aba712432ca'),
    ('trg_pastos_exige_permissao', '', '636d28002e383ae4f542b95a377816e2'),
    ('trg_reproducao_exige_permissao', '', 'f2ce5e20ffe4cbdc4c70dbcb09b4f664')
  ) as t(nome, tipos, md5_esperado)
  loop
    v_oid := to_regprocedure('public.' || v.nome || '(' || v.tipos || ')');
    if v_oid is null then
      raise exception 'baseline PCT-40: funcao public.%(%) nao existe mais', v.nome, v.tipos;
    end if;
    v_md5 := md5(pg_get_functiondef(v_oid));
    if v_md5 <> v.md5_esperado then
      raise exception 'baseline PCT-40: public.%(%) mudou desde a captura (md5 % <> %); regenere com scripts/gerar-linha-de-base-funcoes.cjs', v.nome, v.tipos, v_md5, v.md5_esperado;
    end if;
  end loop;
end
$guarda$;

-- get_ia_monte_carlo_projection(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo f3ad1eb7ed12b64ca4e0cb61ad5ac144
CREATE OR REPLACE FUNCTION public.get_ia_monte_carlo_projection(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_revenue NUMERIC := 0;
    v_expenses NUMERIC := 0;
    v_base_profit NUMERIC := 0;
    v_sharpe NUMERIC := 0;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
 /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(valor_total), 0) INTO v_revenue
    FROM public.contas_receber
    WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    SELECT COALESCE(SUM(valor_total), 0) INTO v_expenses
    FROM public.contas_pagar
    WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    v_base_profit := v_revenue - v_expenses;

    -- Sharpe = margem liq / desvio estimado (15%)
    IF v_revenue > 0 THEN
        v_sharpe := ROUND((v_base_profit / v_revenue) / 0.15, 2);
    END IF;

    RETURN jsonb_build_object(
        'base_profit', v_base_profit,
        'total_receitas', v_revenue,
        'total_despesas', v_expenses,
        'var_95', ROUND(v_revenue * 0.15, 2),
        'sharpe_ratio', v_sharpe
    );
END;
$function$;
revoke all on function public.get_ia_monte_carlo_projection(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_ia_monte_carlo_projection(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_lotes_estoque(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid)  [logica]  md5 vivo 9f2026cec85e7edfe6a398d715b427c9
CREATE OR REPLACE FUNCTION public.get_lotes_estoque(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_produto_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(produto_id uuid, produto_nome text, deposito_id uuid, lote text, validade date, quantidade numeric, dias_para_vencer integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar lotes de estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT g.pid, g.pnome, g.did, s.lote, s.validade, s.quantidade,
           CASE WHEN s.validade IS NULL THEN NULL ELSE (s.validade - v_hoje)::int END
      FROM (
            SELECT DISTINCT m.produto_id AS pid, m.deposito_id AS did, p.nome AS pnome
              FROM movimentacoes_estoque m
              JOIN produtos p ON p.id = m.produto_id AND p.deleted_at IS NULL
             WHERE m.tenant_id = p_tenant_id
               AND m.deposito_id IS NOT NULL
               AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
               AND m.deleted_at IS NULL
               AND NULLIF(NULLIF(btrim(m.lote), ''), 'GERAL') IS NOT NULL
               AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
               AND (p_produto_id IS NULL OR m.produto_id = p_produto_id)
           ) g
     CROSS JOIN LATERAL public.fn_simula_lotes(p_tenant_id, g.pid, g.did) s
     WHERE s.papel = 'SALDO'
     ORDER BY g.pid, g.did, s.validade NULLS LAST, s.lote;
END;
$function$;
revoke all on function public.get_lotes_estoque(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_lotes_estoque(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid) to authenticated, service_role;

-- get_manutencao_stats(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo c543e4dbb6798b52799e35e1725dc75b
CREATE OR REPLACE FUNCTION public.get_manutencao_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_total_custo NUMERIC := 0;
    v_total_intervencoes INT := 0;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('frota')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores da frota.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
 /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(custo), 0), COUNT(*)
    INTO v_total_custo, v_total_intervencoes
    FROM public.manutencao_frota
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    RETURN json_build_object(
        'total_custo', v_total_custo,
        'total_intervencoes', v_total_intervencoes,
        'custo_medio', CASE WHEN v_total_intervencoes > 0 THEN v_total_custo / v_total_intervencoes ELSE 0 END
    );
END;
$function$;
revoke all on function public.get_manutencao_stats(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_manutencao_stats(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo 4b41b8775521438ef7fe87a1453d8ac9
CREATE OR REPLACE FUNCTION public.get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores de pastagem.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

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
revoke all on function public.get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_paddock_support_capacity(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo 02a20533a6f6fc4bebf6fba1234e70c9
CREATE OR REPLACE FUNCTION public.get_paddock_support_capacity(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_area_total NUMERIC := 0;
    v_capacidade_total NUMERIC := 0;
    v_animais_ativos INT := 0;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores de pastagem.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
 /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(area), 0), COALESCE(SUM(capacidade_ua), 0)
    INTO v_area_total, v_capacidade_total
    FROM public.pastos
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    -- Se capacidade_ua não estiver preenchida, estima 2.5 UA/ha
    IF v_capacidade_total = 0 AND v_area_total > 0 THEN
        v_capacidade_total := v_area_total * 2.5;
    END IF;

    SELECT COUNT(*) INTO v_animais_ativos
    FROM public.animais
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND LOWER(status) = 'ativo';

    RETURN json_build_object(
        'capacidade_total', ROUND(v_capacidade_total),
        'area_total', v_area_total,
        'animais_ativos', v_animais_ativos,
        'taxa_ocupacao', CASE WHEN v_capacidade_total > 0 THEN ROUND((v_animais_ativos::NUMERIC / v_capacidade_total) * 100, 1) ELSE 0 END,
        'ndvi_medio', 0.72
    );
END;
$function$;
revoke all on function public.get_paddock_support_capacity(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_paddock_support_capacity(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_saas_global_metrics()  [so-banco]  md5 vivo 56da4e23b0d34e536854099521174315
CREATE OR REPLACE FUNCTION public.get_saas_global_metrics()
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_total_tenants int;
    v_total_users int;
    v_mrr numeric;
    v_active_tenants int;
    v_suspended_tenants int;
    v_new_tenants_this_month int;
    v_current_month int;
    v_current_year int;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: operacao restrita a administracao da plataforma.' USING ERRCODE = '42501'; END IF; 
    v_current_month := EXTRACT(MONTH FROM CURRENT_DATE);
    v_current_year := EXTRACT(YEAR FROM CURRENT_DATE);

    SELECT COUNT(*) INTO v_total_tenants FROM tenants;
    
    SELECT COUNT(*) INTO v_total_users FROM profiles;
    
    SELECT COUNT(*) INTO v_active_tenants FROM tenants WHERE status ILIKE 'Ativo';
    
    SELECT COUNT(*) INTO v_suspended_tenants FROM tenants WHERE status ILIKE 'Suspenso';
    
    SELECT COUNT(*) INTO v_new_tenants_this_month 
    FROM tenants 
    WHERE EXTRACT(MONTH FROM created_at) = v_current_month 
      AND EXTRACT(YEAR FROM created_at) = v_current_year;

    -- Cálculo do MRR cruzando Tenants com saas_plans
    -- Assumindo que t.plano / t.plan faz match com p.name (baseado no hook useSaaSAdminState)
    SELECT COALESCE(SUM(p.price), 0) INTO v_mrr
    FROM tenants t
    JOIN saas_plans p ON (LOWER(t.plano) = LOWER(p.name))
    WHERE t.status ILIKE 'Ativo' 
      AND LOWER(p.name) NOT LIKE '%trial%' 
      AND LOWER(p.name) NOT LIKE '%demo%'
      AND t.is_demo IS NOT TRUE;

    RETURN json_build_object(
        'totalTenants', v_total_tenants,
        'totalUsers', v_total_users,
        'mrr', v_mrr,
        'activeTenants', v_active_tenants,
        'suspendedTenants', v_suspended_tenants,
        'newTenantsThisMonth', v_new_tenants_this_month
    );
END;
$function$;
revoke all on function public.get_saas_global_metrics() from public, anon, authenticated, service_role;
grant execute on function public.get_saas_global_metrics() to authenticated, service_role;

-- get_saldo_insumos_deposito(p_tenant_id uuid, p_deposito_id uuid, p_produto_ids uuid[])  [logica]  md5 vivo a298b6083c2683e4f30240152e34e05e
CREATE OR REPLACE FUNCTION public.get_saldo_insumos_deposito(p_tenant_id uuid, p_deposito_id uuid, p_produto_ids uuid[])
 RETURNS TABLE(produto_id uuid, saldo numeric, unidade text, fator_kg numeric, saldo_kg numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_deposito(p_deposito_id);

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
revoke all on function public.get_saldo_insumos_deposito(p_tenant_id uuid, p_deposito_id uuid, p_produto_ids uuid[]) from public, anon, authenticated, service_role;
grant execute on function public.get_saldo_insumos_deposito(p_tenant_id uuid, p_deposito_id uuid, p_produto_ids uuid[]) to authenticated, service_role;

-- get_silo_autonomy(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo b0afeb3c3e9cdca948eb050ed5a4f9cc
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
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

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
revoke all on function public.get_silo_autonomy(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_silo_autonomy(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_total_bank_balance(p_tenant_id uuid)  [logica]  md5 vivo 485f6dd367fb6eeed122afb6244a8ee2
CREATE OR REPLACE FUNCTION public.get_total_bank_balance(p_tenant_id uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    total numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o saldo bancário.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(saldo_atual), 0) INTO total
    FROM public.contas_bancarias WHERE tenant_id = p_tenant_id /*pct05-fazenda*/ AND (fazenda_id IS NULL OR auth_helpers.pode_fazenda(fazenda_id));
    
    RETURN total;
END;
$function$;
revoke all on function public.get_total_bank_balance(p_tenant_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_total_bank_balance(p_tenant_id uuid) to authenticated, service_role;

-- get_total_inventory_value(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo c365e4c74e2aa2c144e80e10e054dd4f
CREATE OR REPLACE FUNCTION public.get_total_inventory_value(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    total numeric;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o valor do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(estoque_atual * custo_medio), 0) INTO total
    FROM public.produtos
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
      
    RETURN total;
END;
$function$;
revoke all on function public.get_total_inventory_value(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_total_inventory_value(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- inherit_especie_aptidao_from_animal()  [so-banco]  md5 vivo 5122688f79dba511d18a72fb64b5da63
CREATE OR REPLACE FUNCTION public.inherit_especie_aptidao_from_animal()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF NEW.animal_id IS NOT NULL THEN
    IF NEW.especie_id IS NULL OR NEW.aptidao_id IS NULL THEN
      SELECT
        COALESCE(NEW.especie_id, especie_id),
        COALESCE(NEW.aptidao_id, aptidao_id)
      INTO
        NEW.especie_id,
        NEW.aptidao_id
      FROM public.animais
      WHERE id = NEW.animal_id;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;
-- public.inherit_especie_aptidao_from_animal(): ACL com PUBLIC preservada pelo CREATE OR REPLACE (nada concedido ou revogado)

-- periodo_contabil_fechar(p_fazenda uuid, p_ano integer, p_mes integer)  [logica]  md5 vivo 873bec84aa098feec60be95bb8840740
CREATE OR REPLACE FUNCTION public.periodo_contabil_fechar(p_fazenda uuid, p_ano integer, p_mes integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_id uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda);

  IF auth.uid() IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501'; END IF;
  IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para fechar o período contábil.' USING ERRCODE = '42501';
  END IF;
  IF p_mes NOT BETWEEN 1 AND 12 OR p_ano NOT BETWEEN 2000 AND 2100 THEN
    RAISE EXCEPTION 'Mês ou ano inválido.';
  END IF;
  IF p_fazenda IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda AND f.tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
  END IF;

  SELECT p.id INTO v_id FROM public.periodos_contabeis p
   WHERE p.tenant_id = v_tenant AND p.fazenda_id IS NOT DISTINCT FROM p_fazenda
     AND p.ano = p_ano AND p.mes = p_mes
   ORDER BY p.created_at LIMIT 1 FOR UPDATE;

  IF v_id IS NULL THEN
    INSERT INTO public.periodos_contabeis (tenant_id, fazenda_id, ano, mes, status, fechado_em, fechado_por)
    VALUES (v_tenant, p_fazenda, p_ano, p_mes, 'FECHADO', now(), auth.uid())
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.periodos_contabeis
       SET status = 'FECHADO', fechado_em = now(), fechado_por = auth.uid(),
           reaberto_em = NULL, reaberto_por = NULL, motivo_reabertura = NULL, updated_at = now()
     WHERE id = v_id;
  END IF;
  RETURN v_id;
END $function$;
revoke all on function public.periodo_contabil_fechar(p_fazenda uuid, p_ano integer, p_mes integer) from public, anon, authenticated, service_role;
grant execute on function public.periodo_contabil_fechar(p_fazenda uuid, p_ano integer, p_mes integer) to authenticated, service_role;

-- periodo_contabil_resumo(p_fazenda uuid, p_ano integer, p_mes integer)  [logica]  md5 vivo c882c1fc2da7ba68c6b50c851b01079c
CREATE OR REPLACE FUNCTION public.periodo_contabil_resumo(p_fazenda uuid, p_ano integer, p_mes integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_ini date; v_fim date;
BEGIN /*pct05-fazenda*/ p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);

  IF auth.uid() IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501'; END IF;
  IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
    RAISE EXCEPTION 'Sem permissão.' USING ERRCODE = '42501';
  END IF;
  IF p_mes NOT BETWEEN 1 AND 12 OR p_ano NOT BETWEEN 2000 AND 2100 THEN
    RAISE EXCEPTION 'Mês ou ano inválido.';
  END IF;
  v_ini := make_date(p_ano, p_mes, 1);
  v_fim := (v_ini + interval '1 month')::date;
  RETURN jsonb_build_object(
    'pagar_abertos', (SELECT count(*) FROM public.contas_pagar c
        WHERE c.tenant_id = v_tenant AND upper(coalesce(c.status,'PENDENTE')) NOT IN ('PAGO','CANCELADO','ESTORNADO')
          AND c.data_vencimento >= v_ini AND c.data_vencimento < v_fim
          AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)),
    'receber_abertos', (SELECT count(*) FROM public.contas_receber c
        WHERE c.tenant_id = v_tenant AND upper(coalesce(c.status,'PENDENTE')) NOT IN ('RECEBIDO','CANCELADO','ESTORNADO')
          AND c.data_vencimento >= v_ini AND c.data_vencimento < v_fim
          AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)),
    'extrato_nao_conciliado', (SELECT count(*) FROM public.extrato_linhas e
        WHERE e.tenant_id = v_tenant AND e.status = 'PENDENTE'
          AND e.data >= v_ini AND e.data < v_fim),
    'notas_entrada_sem_titulo', (SELECT count(*) FROM public.notas_entrada n
        WHERE n.tenant_id = v_tenant
          AND coalesce(n.data_entrada, n.data_emissao) >= v_ini AND coalesce(n.data_entrada, n.data_emissao) < v_fim
          AND (p_fazenda IS NULL OR n.fazenda_id = p_fazenda)
          AND NOT EXISTS (SELECT 1 FROM public.contas_pagar c WHERE c.nota_entrada_id = n.id))
  );
END $function$;
revoke all on function public.periodo_contabil_resumo(p_fazenda uuid, p_ano integer, p_mes integer) from public, anon, authenticated, service_role;
grant execute on function public.periodo_contabil_resumo(p_fazenda uuid, p_ano integer, p_mes integer) to authenticated, service_role;

-- previa_encerramento_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric)  [logica]  md5 vivo a74e0fee6028d7be80cda7572c466c9a
CREATE OR REPLACE FUNCTION public.previa_encerramento_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_j jsonb;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT c.fazenda_id FROM public.confinamento c WHERE c.id = p_id));

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o confinamento.' USING ERRCODE = '42501';
    END IF;
    IF p_data_fim IS NULL THEN
        RAISE EXCEPTION 'Informe a data de saída.';
    END IF;
    v_j := public.fn_confinamento_fechamento(p_tenant_id, p_id, p_data_fim, p_peso_final);
    -- Custo é dado financeiro: sem a permissão, só os números zootécnicos.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        v_j := v_j - ARRAY['custo_aquisicao', 'custo_nutricao', 'custo_sanidade', 'custo_operacional', 'custo_outros',
                           'custo_total_ciclo', 'custo_cabeca_dia', 'receita', 'margem', 'margem_cabeca'];
    END IF;
    RETURN v_j;
END
$function$;
revoke all on function public.previa_encerramento_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric) from public, anon, authenticated, service_role;
grant execute on function public.previa_encerramento_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric) to authenticated, service_role;

-- processar_lote_pendente(p_lote_id uuid, p_animal_ids uuid[], p_peso_medio_entrada numeric, p_data_recebimento date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean)  [so-banco]  md5 vivo 694549cc936b99f63648a6277dada2f3
CREATE OR REPLACE FUNCTION public.processar_lote_pendente(p_lote_id uuid, p_animal_ids uuid[], p_peso_medio_entrada numeric, p_data_recebimento date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_fazenda_id uuid;
  v_elegiveis  uuid[];
  v_erro       text;
  v_activated  int := 0;
  v_pasto_lote        uuid;
  v_pasto_erro        text;
  v_pasto_mov         jsonb;
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Selecione ao menos um animal.');
  END IF;
  IF p_data_recebimento IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe a data de recebimento.');
  END IF;
  IF p_peso_medio_entrada IS NOT NULL AND p_peso_medio_entrada <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Peso médio de entrada inválido.');
  END IF;

  -- Só animais ATIVOS, da empresa, ainda sem lote.
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id IS NULL AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal válido: já estão em outro lote ou não estão ativos.');
  END IF;

  -- Lote precisa estar PENDENTE (aqui sim; reprocessar um lote ativo reiniciaria a data de início).
  v_erro := public.fn_lote_validar_entrada(p_lote_id, p_tenant_id, v_elegiveis, 'PENDENTE');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_fazenda_id
  FROM public.lotes WHERE id = p_lote_id AND tenant_id = p_tenant_id;

  SELECT pasto_id INTO v_pasto_lote FROM public.lotes WHERE id = p_lote_id AND tenant_id = p_tenant_id;
  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN
    v_pasto_erro := public.fn_pasto_bloqueio(p_tenant_id, v_pasto_lote);
    IF v_pasto_erro IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', v_pasto_erro);
    END IF;
  END IF;
  WITH vinculados AS (
    UPDATE public.animais
    SET lote_id    = p_lote_id,
        peso_atual = CASE WHEN peso_atual IS NULL OR peso_atual = 0
                          THEN p_peso_medio_entrada ELSE peso_atual END
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id IS NULL
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal
    (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id,
     data_movimentacao, motivo, user_id)
  SELECT p_tenant_id, v_fazenda_id, id, NULL, p_lote_id,
         (p_data_recebimento::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         coalesce(auth.uid(), p_user_id)
  FROM vinculados;

  GET DIAGNOSTICS v_activated = ROW_COUNT;

  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN
    PERFORM public.fn_mover_animais_pasto(p_tenant_id, v_elegiveis, v_pasto_lote, p_data_recebimento, p_motivo);
  END IF;

  UPDATE public.lotes
  SET status              = 'ATIVO',
      data_inicio         = p_data_recebimento,
      quantidade_recebida = v_activated,
      updated_at          = now()
  WHERE id = p_lote_id AND tenant_id = p_tenant_id;

  RETURN jsonb_build_object('success', true, 'activated', v_activated, 'lote_id', p_lote_id);

EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;
revoke all on function public.processar_lote_pendente(p_lote_id uuid, p_animal_ids uuid[], p_peso_medio_entrada numeric, p_data_recebimento date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean) from public, anon, authenticated, service_role;
grant execute on function public.processar_lote_pendente(p_lote_id uuid, p_animal_ids uuid[], p_peso_medio_entrada numeric, p_data_recebimento date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean) to authenticated, service_role;

-- register_health_event(p_payload json, p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo 0e671cae461fa6e76b4babfa5ad295ac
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
    v_sel UUID[];
    v_servico NUMERIC := 0;
    v_n_alvos INT;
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
    v_tipo TEXT;
    v_origem TEXT;
    v_proto_id UUID;
    v_cal_id UUID;
    v_caso_id UUID;
    v_caso_novo UUID;
    v_lote_prod TEXT;
    v_lote_ok BOOLEAN;
    v_tem_lotes BOOLEAN;
    v_sem_baixa BOOLEAN;
    v_caso JSON;
    v_client UUID;
    v_ids UUID[] := ARRAY[]::UUID[];
    v_pos INT := 0;
    v_origem_id UUID;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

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
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Selecione uma fazenda para lançar o manejo sanitário (o modo "todas as fazendas" só consulta).' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    FOR item IN SELECT * FROM json_array_elements(p_payload)
    LOOP
        v_pos := v_pos + 1;
        v_status    := COALESCE(NULLIF(item->>'status', ''), 'REALIZADO');
        v_data      := (item->>'data_manejo')::DATE;
        v_animal_id := NULLIF(item->>'animal_id', '')::UUID;
        v_lote_id   := NULLIF(item->>'lote_id', '')::UUID;
        -- SAN-13: manejo de uma SELEÇÃO de animais = 1 linha em sanidade, N em sanidade_animais, 1 movimento de estoque.
        -- O item da seleção tem um client_uuid só (bloco do PCT-30 abaixo), então o reenvio não duplica linha nem estoque.
        v_sel := NULL;
        -- SAN-25: custo de serviço (honorário, exame) sem insumo de estoque; rateado igualmente entre os animais atendidos.
        v_servico := COALESCE(NULLIF(item->>'custo_servico', '')::NUMERIC, 0);
        IF v_servico < 0 THEN
            RAISE EXCEPTION 'O custo do serviço não pode ser negativo.';
        END IF;
        IF json_typeof(item->'animal_ids') = 'array' AND json_array_length(item->'animal_ids') > 0 THEN
            SELECT array_agg(DISTINCT x::UUID) INTO v_sel FROM json_array_elements_text(item->'animal_ids') x;
        END IF;

        -- PCT-30 (UX-03): reenvio da fila offline. Item com client_uuid já gravado é pulado ANTES de qualquer
        -- efeito (estoque, custo, caso clínico): reenviar o mesmo trabalho nunca baixa o frasco duas vezes.
        -- O id existente entra em v_ids para o "reforco_de" dos itens seguintes continuar apontando certo.
        v_client := NULLIF(item->>'client_uuid', '')::UUID;
        IF v_client IS NOT NULL THEN
            SELECT id INTO v_sanidade_id FROM sanidade WHERE tenant_id = v_auth_tenant AND client_uuid = v_client;
            IF v_sanidade_id IS NOT NULL THEN
                v_ids := v_ids || v_sanidade_id;
                CONTINUE;
            END IF;
        END IF;

        IF v_status NOT IN ('REALIZADO', 'PENDENTE') THEN
            RAISE EXCEPTION 'Status sanitário inválido: %. Use REALIZADO ou PENDENTE.', v_status;
        END IF;
        IF v_data IS NULL THEN
            RAISE EXCEPTION 'Informe a data do manejo sanitário.';
        END IF;
        IF v_status = 'REALIZADO' AND v_data > v_hoje THEN
            RAISE EXCEPTION 'Data futura não permitida para manejo REALIZADO (%). Use o status PENDENTE para agendar.', v_data;
        END IF;
        IF v_sel IS NOT NULL AND (v_animal_id IS NOT NULL OR v_lote_id IS NOT NULL) THEN
            RAISE EXCEPTION 'Informe apenas um alvo: animal, lote OU seleção de animais.';
        END IF;
        IF v_sel IS NOT NULL AND (SELECT count(*) FROM animais WHERE id = ANY(v_sel) AND tenant_id = v_auth_tenant
                                   AND deleted_at IS NULL AND status IN ('ATIVO', 'QUARENTENA')) <> cardinality(v_sel) THEN
            RAISE EXCEPTION 'A seleção tem animal inexistente, de outra conta ou já baixado.';
        END IF;
        IF v_animal_id IS NULL AND v_lote_id IS NULL AND v_sel IS NULL THEN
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

        -- PCT-21 (SAN-05): "tipo" é a NATUREZA do manejo (vacina, vermífugo...); a origem vai em coluna própria.
        v_tipo := item->>'tipo';
        v_origem := upper(COALESCE(NULLIF(btrim(item->>'origem'), ''), ''));
        IF v_origem = '' THEN
            v_origem := CASE
                WHEN COALESCE(item->>'observacao', item->>'observacoes', '') LIKE '%[PROTOCOLO:%' THEN 'PROTOCOLO_REPRODUTIVO'
                WHEN COALESCE(item->>'observacao', item->>'observacoes', '') LIKE '%[REF:%' THEN 'EVENTO_REPRODUTIVO'
                WHEN upper(COALESCE(v_tipo, '')) = 'PROTOCOLO' THEN 'PROTOCOLO_SANITARIO'
                ELSE 'MANUAL' END;
        END IF;
        IF v_origem NOT IN ('MANUAL', 'PROTOCOLO_SANITARIO', 'PROTOCOLO_REPRODUTIVO', 'EVENTO_REPRODUTIVO', 'CALENDARIO') THEN
            RAISE EXCEPTION 'Origem do manejo inválida: %.', v_origem;
        END IF;
        IF upper(COALESCE(v_tipo, '')) = 'PROTOCOLO' THEN
            v_tipo := CASE WHEN lower(COALESCE(item->>'titulo', '') || ' ' || COALESCE(item->>'produto', '')) LIKE '%vacin%'
                           THEN 'vacina' ELSE 'medicamento' END;
        END IF;
        v_proto_id := NULLIF(item->>'protocolo_sanitario_id', '')::UUID;
        IF v_proto_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM protocolo_sanitario_templates WHERE id = v_proto_id AND (is_sistema OR tenant_id = v_auth_tenant)
        ) THEN
            RAISE EXCEPTION 'Protocolo sanitário não encontrado neste tenant.';
        END IF;
        v_origem_id := NULL;
        IF COALESCE(item->>'reforco_de', '') ~ '^[0-9]+$' THEN
            v_origem_id := v_ids[(item->>'reforco_de')::INT + 1];
        END IF;
        v_cal_id := NULLIF(item->>'calendario_item_id', '')::UUID;
        IF v_cal_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM calendario_sanitario WHERE id = v_cal_id AND tenant_id = v_auth_tenant
        ) THEN
            RAISE EXCEPTION 'Item do calendário sanitário não encontrado neste tenant.';
        END IF;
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

        -- PCT-21 (SAN-04): etapa de protocolo sem produto do estoque só passa com "sem baixa de estoque" marcado e
        -- a carência de abate informada: do contrário o animal ficaria liberado para o embarque no dia seguinte.
        IF v_origem = 'PROTOCOLO_SANITARIO' AND v_produto_id IS NULL THEN
            v_sem_baixa := lower(COALESCE(item->>'sem_baixa', 'false')) IN ('true', 't', '1');
            IF NOT v_sem_baixa OR COALESCE(item->>'carencia_abate_dias', '') !~ '^[0-9]+$' THEN
                RAISE EXCEPTION 'A etapa "%" do protocolo não tem produto do estoque: escolha o produto ou marque "sem baixa de estoque" e informe a carência de abate em dias.',
                    COALESCE(NULLIF(item->>'produto', ''), item->>'titulo', '—') USING ERRCODE = 'P0001';
            END IF;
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

        -- PCT-21 (SAN-08): caso clínico. "caso_id" continua um caso aberto do animal; "caso_novo" abre um (uma vez por
        -- chamada, mesmo com vários fármacos) na mesma transação do manejo.
        v_caso_id := NULLIF(item->>'caso_id', '')::UUID;
        v_caso := item->'caso_novo';
        IF v_caso_id IS NOT NULL OR (v_caso IS NOT NULL AND v_caso::text NOT IN ('null', '{}')) THEN
            IF v_animal_id IS NULL THEN
                RAISE EXCEPTION 'Caso clínico é por animal: escolha um animal (não um lote) para tratar um caso.';
            END IF;
        END IF;
        IF v_caso_id IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM sanidade_casos WHERE id = v_caso_id AND tenant_id = v_auth_tenant
                              AND animal_id = v_animal_id AND status IN ('ABERTO', 'CRONICO')) THEN
                RAISE EXCEPTION 'O caso clínico informado não está aberto para este animal.';
            END IF;
        ELSIF v_caso IS NOT NULL AND v_caso::text NOT IN ('null', '{}') THEN
            IF v_caso_novo IS NULL THEN
                INSERT INTO sanidade_casos (tenant_id, fazenda_id, animal_id, lote_id_na_abertura, doenca_id,
                                            descricao, data_inicio, gravidade, status, created_by)
                VALUES (v_auth_tenant, p_fazenda_id, v_animal_id,
                        (SELECT lote_id FROM animais WHERE id = v_animal_id),
                        NULLIF(v_caso->>'doenca_id', '')::UUID,
                        NULLIF(btrim(COALESCE(v_caso->>'descricao', '')), ''),
                        v_data, COALESCE(NULLIF(v_caso->>'gravidade', '')::SMALLINT, 1), 'ABERTO', auth.uid())
                RETURNING id INTO v_caso_novo;
            END IF;
            v_caso_id := v_caso_novo;
        END IF;

        -- SAN-12: produto que exige responsável técnico / receituário (cadastro do produto) só é aplicado com eles informados.
        IF v_status = 'REALIZADO' AND v_produto_id IS NOT NULL THEN
            IF EXISTS (SELECT 1 FROM produtos pr WHERE pr.id = v_produto_id AND pr.exige_veterinario)
               AND COALESCE(btrim(COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', ''), '')), '') = '' THEN
                RAISE EXCEPTION 'O produto "%" exige o veterinário responsável. Informe-o no manejo.', COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
            END IF;
            IF EXISTS (SELECT 1 FROM produtos pr WHERE pr.id = v_produto_id AND pr.exige_receituario)
               AND COALESCE(btrim(COALESCE(item->>'receituario', '')), '') = '' THEN
                RAISE EXCEPTION 'O produto "%" exige o número do receituário veterinário. Informe-o no manejo.', COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
            END IF;
        END IF;
        INSERT INTO sanidade (
            tenant_id, fazenda_id, lote_id, animal_id, data_manejo,
            titulo, produto, produto_id, dose,
            tipo, status, veterinario, observacao,
            via_aplicacao, local_aplicacao, aplicador, receituario,
            data_revisao, temperatura_aplicacao, custo,
            carencia_dias, carencia_abate_dias, carencia_leite_dias,
            deposito_id, lote_produto, validade_produto, created_at, updated_at,
            origem, protocolo_sanitario_id, calendario_item_id, caso_id, manejo_origem_id, client_uuid,
            alvo_tipo, alvo_qtd, custo_servico, prestador_id
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_lote_id, v_animal_id, v_data,
            item->>'titulo', item->>'produto', v_produto_id, item->>'dose',
            v_tipo, v_status,
            COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', '')),
            COALESCE(item->>'observacao', item->>'observacoes'),
            NULLIF(item->>'via_aplicacao', ''), NULLIF(item->>'local_aplicacao', ''),
            NULLIF(item->>'aplicador', ''), NULLIF(item->>'receituario', ''),
            NULLIF(item->>'data_revisao', '')::DATE, NULLIF(item->>'temperatura_aplicacao', ''),
            COALESCE(NULLIF(item->>'custo', '')::NUMERIC, 0),
            v_carencia_abate, v_carencia_abate, v_carencia_leite,
            v_deposito_req, NULLIF(btrim(item->>'lote_produto'), ''), v_validade, NOW(), NOW(),
            v_origem, v_proto_id, v_cal_id, v_caso_id, v_origem_id, v_client,
            CASE WHEN v_sel IS NOT NULL THEN 'SELECAO' END, cardinality(v_sel),
            v_servico, NULLIF(item->>'prestador_id', '')::UUID
        ) ON CONFLICT (tenant_id, client_uuid) WHERE client_uuid IS NOT NULL DO NOTHING
        RETURNING id INTO v_sanidade_id;
        -- corrida entre dois reenvios: quem perdeu o índice único não repete os efeitos
        IF v_sanidade_id IS NULL THEN
            SELECT id INTO v_sanidade_id FROM sanidade WHERE tenant_id = v_auth_tenant AND client_uuid = v_client;
            v_ids := v_ids || v_sanidade_id;
            CONTINUE;
        END IF;
        v_ids := v_ids || v_sanidade_id;

        IF v_status <> 'REALIZADO' THEN
            -- Agendado: já valida a conversão de unidade p/ o erro aparecer no agendamento,
            -- não só quando o manejo for confirmado.
            -- (peso fictício de 1 kg: aqui só interessa se a UNIDADE converte.)
            IF v_produto_id IS NOT NULL THEN
                PERFORM public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, 1, v_produto_nome, v_produto_id);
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

        -- PCT-32 (SAN-24): produto estocável sem depósito gravaria o manejo e o custo sem nenhuma saída de estoque.
        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NULL THEN
            RAISE EXCEPTION 'Nenhum depósito encontrado para dar baixa de "%". Cadastre um depósito nesta fazenda ou escolha o depósito no lançamento.',
                COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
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

        -- EST-29: depósito de terceiros (boitel/parceria): o produto é do dono do gado, a saída do razão já sai a custo zero;
        -- o custo do animal acompanha o razão (zero), em vez do custo médio do cadastro. Reaproveita o caminho do custo
        -- retroativo, que grava por UPDATE (não dispara o gatilho) e pede à saída para manter o custo informado.
        IF v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND public.fn_deposito_de_terceiros(v_deposito_id) THEN
            v_custo_medio := 0;
            v_retro := TRUE;
        END IF;

        v_total_qty := 0;
        -- Fase do custo pela DATA do manejo, não pelo dia em que foi digitado (PCT-14): CONFINAMENTO se o lote tinha
        -- confinamento aberto naquele dia. Manejo de um animal só usa o lote em que ele está.
        v_fase := public.fn_fase_custo_em(v_auth_tenant,
                      COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = COALESCE(v_animal_id, v_sel[1]) AND a.tenant_id = v_auth_tenant)),
                      v_data);
        IF v_sel IS NOT NULL THEN
        FOR v_animal IN (SELECT a.id, a.peso_atual FROM animais a WHERE a.id = ANY(v_sel) AND a.tenant_id = v_auth_tenant)
            LOOP
                v_dose := CASE WHEN v_produto_id IS NOT NULL
                               THEN public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, v_animal.peso_atual, v_produto_nome, v_produto_id)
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
        ELSIF v_lote_id IS NOT NULL THEN

            IF NOT EXISTS (SELECT 1 FROM public.fn_animais_do_lote_em(v_auth_tenant, v_lote_id, v_data)) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT c.id, c.peso_atual FROM public.fn_animais_do_lote_em(v_auth_tenant, v_lote_id, v_data) c)
            LOOP
                v_dose := CASE WHEN v_produto_id IS NOT NULL
                               THEN public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, v_animal.peso_atual, v_produto_nome, v_produto_id)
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
                           THEN public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, v_dose, v_produto_nome, v_produto_id)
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

        -- PCT-21 (SAN-07 / VIVO-05): o lote do frasco é o lote do ESTOQUE de onde a saída baixa, e a validade vem do
        -- razão. Produto sem lote controlado mantém o texto digitado (só rastreio no manejo).
        v_lote_prod := NULLIF(btrim(item->>'lote_produto'), '');
        v_lote_ok := FALSE;
        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL THEN
            SELECT COALESCE(bool_or(s.lote IS NOT NULL), FALSE) INTO v_tem_lotes
              FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, v_deposito_id) s WHERE s.papel = 'SALDO';
            IF v_lote_prod IS NOT NULL AND v_tem_lotes THEN
                SELECT s.validade INTO v_validade
                  FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, v_deposito_id) s
                 WHERE s.papel = 'SALDO' AND s.lote = v_lote_prod LIMIT 1;
                IF NOT FOUND THEN
                    RAISE EXCEPTION 'O lote "%" não existe no estoque de "%" neste depósito. Escolha um lote da lista.',
                        v_lote_prod, COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
                END IF;
                v_lote_ok := TRUE;
                IF v_validade IS NOT NULL AND v_validade < v_data THEN
                    RAISE EXCEPTION 'Frasco vencido: o lote % venceu em % (manejo em %).',
                        v_lote_prod, to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
                END IF;
                UPDATE sanidade SET validade_produto = v_validade WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
            END IF;
        END IF;

        -- EST-29: reserva de estoque e receituário veterinário (vale para manejo agendado e realizado).
        IF v_produto_id IS NOT NULL THEN
            UPDATE sanidade SET reserva_id = NULLIF(item->>'reserva_id', '')::uuid WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
            PERFORM public.fn_sanidade_saida_controles(v_auth_tenant, v_sanidade_id, v_produto_id, v_deposito_id,
                CASE WHEN v_lote_ok THEN v_lote_prod END, v_total_qty, v_data);
        END IF;

        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel, lote, data_validade
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, 'SAIDA',
                v_total_qty, v_custo_medio, v_data,
                'Manejo Sanitário [REF:' || v_sanidade_id || ']: ' || COALESCE(item->>'titulo', item->>'produto', 'Aplicação'),
                COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', ''), 'Sistema Automático'),
                CASE WHEN v_lote_ok THEN v_lote_prod END, CASE WHEN v_lote_ok THEN v_validade END
            );
        END IF;

        PERFORM set_config('tauze.manter_custo', '', true);

        IF v_servico > 0 THEN
            SELECT count(*) INTO v_n_alvos FROM sanidade_animais WHERE sanidade_id = v_sanidade_id;
            IF v_n_alvos > 0 THEN
                UPDATE sanidade_animais
                   SET valor_servico = round(v_servico / v_n_alvos, 4),
                       valor_total_aplicado = COALESCE(valor_total_aplicado, 0) + round(v_servico / v_n_alvos, 4)
                 WHERE sanidade_id = v_sanidade_id;
            END IF;
        END IF;
        -- Custo TOTAL do manejo (soma dos animais atendidos); antes era o de um animal só.
        IF v_produto_id IS NOT NULL OR v_servico > 0 THEN
            UPDATE sanidade
               SET custo = COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                      WHERE sanidade_id = v_sanidade_id), custo)
             WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
        END IF;
    END LOOP;
END;
$function$;
revoke all on function public.register_health_event(p_payload json, p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.register_health_event(p_payload json, p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- registrar_adiantamento(p_parceiro uuid, p_tipo text, p_valor numeric, p_data date, p_conta uuid, p_descricao text, p_contrato uuid, p_fazenda uuid)  [logica]  md5 vivo e8be243bc32ee1df0221285103760904
CREATE OR REPLACE FUNCTION public.registrar_adiantamento(p_parceiro uuid, p_tipo text, p_valor numeric, p_data date, p_conta uuid, p_descricao text DEFAULT NULL::text, p_contrato uuid DEFAULT NULL::uuid, p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_id     uuid := gen_random_uuid();
    v_mov    uuid := gen_random_uuid();
    v_nome   text;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda);

    IF v_tipo NOT IN ('CLIENTE', 'FORNECEDOR') THEN RAISE EXCEPTION 'Tipo de adiantamento inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode registrar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'O valor do adiantamento deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje THEN RAISE EXCEPTION 'A data do adiantamento não pode ser futura.' USING ERRCODE = '22023'; END IF;
    SELECT nome INTO v_nome FROM public.parceiros WHERE id = p_parceiro AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Cliente/fornecedor não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = p_conta AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a conta bancária (ou caixa) do adiantamento.' USING ERRCODE = '22023'; END IF;
    IF p_contrato IS NOT NULL THEN
        PERFORM 1 FROM public.contratos WHERE id = p_contrato AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '23503'; END IF;
    END IF;

    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (id, tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id)
    VALUES (v_mov, v_tenant, p_conta, v_data, CASE WHEN v_tipo = 'CLIENTE' THEN 'CREDITO' ELSE 'DEBITO' END, v_valor,
            left(CASE WHEN v_tipo = 'CLIENTE' THEN 'Adiantamento recebido: ' ELSE 'Adiantamento pago: ' END || COALESCE(v_nome, 'parceiro'), 200),
            'ADIANTAMENTO', 'ADIANTAMENTO', v_id);
    UPDATE public.contas_bancarias
       SET saldo_atual = round(saldo_atual + CASE WHEN v_tipo = 'CLIENTE' THEN v_valor ELSE -v_valor END, 2)
     WHERE id = p_conta;
    PERFORM set_config('app.fin_saldo', '', true);

    INSERT INTO public.adiantamentos (id, tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, data, conta_bancaria_id, movimento_id, contrato_id, descricao)
    VALUES (v_id, v_tenant, p_fazenda, p_parceiro, v_tipo, 'DINHEIRO', v_valor, v_data, p_conta, v_mov, p_contrato, NULLIF(btrim(p_descricao), ''));
    RETURN jsonb_build_object('id', v_id, 'valor', v_valor);
END $function$;
revoke all on function public.registrar_adiantamento(p_parceiro uuid, p_tipo text, p_valor numeric, p_data date, p_conta uuid, p_descricao text, p_contrato uuid, p_fazenda uuid) from public, anon, authenticated, service_role;
grant execute on function public.registrar_adiantamento(p_parceiro uuid, p_tipo text, p_valor numeric, p_data date, p_conta uuid, p_descricao text, p_contrato uuid, p_fazenda uuid) to authenticated, service_role;

-- relocate_animals_idem(p_chave text, p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean, p_manter_pasto boolean)  [so-banco]  md5 vivo 578371cd3ba17d2d2eb8ad2cd56c2b73
CREATE OR REPLACE FUNCTION public.relocate_animals_idem(p_chave text, p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean DEFAULT false, p_manter_pasto boolean DEFAULT false)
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
                                     p_tenant_id, p_user_id, p_gta_confirmada, p_manter_pasto);

    IF COALESCE((v_out->>'success')::boolean, false) IS NOT TRUE THEN
        -- recusado sem exceção: não guarda a chave (nada mudou; o usuário corrige e reenvia)
        DELETE FROM public.operacao_idempotencia WHERE tenant_id = v_tenant AND chave = p_chave;
        RETURN v_out;
    END IF;

    UPDATE public.operacao_idempotencia SET resultado = v_out WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_out || jsonb_build_object('duplicado', false);
END $function$;
revoke all on function public.relocate_animals_idem(p_chave text, p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean, p_manter_pasto boolean) from public, anon, authenticated, service_role;
grant execute on function public.relocate_animals_idem(p_chave text, p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean, p_manter_pasto boolean) to authenticated, service_role;

-- relocate_animals(p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean, p_manter_pasto boolean)  [so-banco]  md5 vivo 5dc8edffd214006c11a7a4de10c160bf
CREATE OR REPLACE FUNCTION public.relocate_animals(p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean DEFAULT false, p_manter_pasto boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_source_fazenda_id uuid;
  v_target_fazenda_id uuid;
  v_requer_gta        boolean := false;
  v_elegiveis         uuid[];
  v_erro              text;
  v_count             int;
  v_pasto_lote        uuid;
  v_pasto_erro        text;
  v_pasto_mov         jsonb;
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Nenhum animal informado.');
  END IF;
  IF p_source_lot_id IS NULL OR p_target_lot_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe o lote de origem e o de destino.');
  END IF;
  IF p_source_lot_id = p_target_lot_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de origem e destino são iguais.');
  END IF;

  SELECT fazenda_id INTO v_source_fazenda_id
  FROM public.lotes WHERE id = p_source_lot_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de origem não encontrado ou sem permissão.');
  END IF;

  -- Só animais ATIVOS que estão de fato no lote de origem.
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id = p_source_lot_id AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal ativo do lote de origem foi encontrado. Verifique a seleção.');
  END IF;

  v_erro := public.fn_lote_validar_entrada(p_target_lot_id, p_tenant_id, v_elegiveis, 'ATIVO');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_target_fazenda_id
  FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;

  v_requer_gta := (v_source_fazenda_id IS DISTINCT FROM v_target_fazenda_id)
                  AND v_source_fazenda_id IS NOT NULL
                  AND v_target_fazenda_id IS NOT NULL;

  IF v_requer_gta THEN /*pct13-so-romaneio*/
    RETURN jsonb_build_object('success', false,
      'error', 'Transferência entre fazendas é feita pelo Romaneio (tipo Transferência), que registra GTA e transporte.',
      'requer_gta', true);
  END IF;

  SELECT pasto_id INTO v_pasto_lote FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;
  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN
    v_pasto_erro := public.fn_pasto_bloqueio(p_tenant_id, v_pasto_lote);
    IF v_pasto_erro IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', v_pasto_erro);
    END IF;
  END IF;
  WITH movidos AS (
    UPDATE public.animais
    SET lote_id = p_target_lot_id, updated_at = now()
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id = p_source_lot_id
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal (
    animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo,
    tenant_id, fazenda_id, fazenda_origem_id, requer_gta, gta_confirmada, user_id
  )
  SELECT id, p_source_lot_id, p_target_lot_id, (p_date::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         p_tenant_id, v_target_fazenda_id, v_source_fazenda_id, v_requer_gta,
         coalesce(p_gta_confirmada, false), coalesce(auth.uid(), p_user_id)
  FROM movidos;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN
    v_pasto_mov := public.fn_mover_animais_pasto(p_tenant_id, v_elegiveis, v_pasto_lote, p_date, p_motivo);
  END IF;
  RETURN jsonb_build_object('success', true, 'transferred', v_count, 'requer_gta', v_requer_gta,
    'pasto_movidos', COALESCE((v_pasto_mov->>'movidos')::int, 0));
END;
$function$;
revoke all on function public.relocate_animals(p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean, p_manter_pasto boolean) from public, anon, authenticated, service_role;
grant execute on function public.relocate_animals(p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean, p_manter_pasto boolean) to authenticated, service_role;

-- reproducao_criar_cria(p_evento_id uuid, p_tenant_id uuid, p_cria jsonb, p_touro text)  [logica]  md5 vivo b1f4146614d431d16b64a21cbd4666a1
CREATE OR REPLACE FUNCTION public.reproducao_criar_cria(p_evento_id uuid, p_tenant_id uuid, p_cria jsonb, p_touro text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ev       RECORD;
    v_mae      RECORD;
    v_pai      RECORD;
    v_lot      RECORD;
    v_brinco   text := NULLIF(btrim(COALESCE(p_cria->>'brinco', '')), '');
    v_sexo     text := CASE WHEN p_cria->>'sexo' ILIKE 'F%' THEN 'F' ELSE 'M' END;
    v_peso     numeric := NULLIF(p_cria->>'peso_nascimento', '')::numeric;
    v_prov     boolean := false;
    v_base     text;
    v_i        int := 1;
    v_lote     uuid;
    v_ocupacao int;
    v_aviso    text;
    v_raca     text;
    v_comp     text;
    v_confirma boolean := false;
    v_id       uuid;
    v_cob      RECORD;
    v_doadora  RECORD;
    v_conc     text;
    v_raca_base text;
    v_mae_id   uuid;
BEGIN
    SELECT id, animal_id, data_evento, resultado INTO v_ev
      FROM eventos_reprodutivos WHERE id = p_evento_id AND tenant_id = p_tenant_id;
    SELECT id, brinco, raca, fazenda_id, lote_id, pasto_id, especie_id, aptidao_id, finalidade INTO v_mae
      FROM animais WHERE id = v_ev.animal_id AND tenant_id = p_tenant_id;
    IF v_mae.id IS NULL THEN
        RAISE EXCEPTION 'Matriz não encontrada para cadastrar a cria.';
    END IF;

    IF v_brinco IS NULL THEN
        -- Provisório: BZ-<mãe>-<ano>; a segunda cria do ano (gemelar) ganha -2.
        v_prov := true;
        v_base := 'BZ-' || v_mae.brinco || '-' || to_char(v_ev.data_evento, 'YY');
        v_brinco := v_base;
        WHILE public.fn_brinco_ocupado(p_tenant_id, v_mae.fazenda_id, v_brinco) LOOP
            v_i := v_i + 1;
            v_brinco := v_base || '-' || v_i;
        END LOOP;
    ELSIF public.fn_brinco_ocupado(p_tenant_id, v_mae.fazenda_id, v_brinco) THEN
        RAISE EXCEPTION 'O brinco % já está em uso por outro animal. Informe outro brinco para a cria.', v_brinco;
    END IF;

    SELECT * INTO v_pai FROM public.fn_pai_da_gestacao(p_tenant_id, v_mae.id, v_ev.data_evento, p_touro);
    v_raca := v_mae.raca;
    v_conc := v_pai.tipo_concepcao;
    v_raca_base := v_mae.raca;
    v_mae_id := v_mae.id; -- PCT-31: mae_id; em TE/FIV passa a ser a doadora cadastrada (sem ela, fica a receptora)
    -- REP-11: em TE/FIV quem pariu é a RECEPTORA; a mãe genética da cria é a doadora (e a raça-base é a dela).
    SELECT e.metodo_cobertura, e.doadora_brinco INTO v_cob
      FROM eventos_reprodutivos e
     WHERE e.animal_id = v_mae.id AND e.tenant_id = p_tenant_id AND e.deleted_at IS NULL
       AND (e.status = 'completed' OR e.status IS NULL) AND e.tipo_evento IN ('IATF', 'Monta')
       AND e.data_evento <= v_ev.data_evento AND e.data_evento >= v_ev.data_evento - 330
     ORDER BY e.data_evento DESC, e.created_at DESC LIMIT 1;
    IF FOUND AND v_cob.metodo_cobertura IN ('TE', 'FIV') AND NULLIF(btrim(COALESCE(v_cob.doadora_brinco, '')), '') IS NOT NULL THEN
        v_conc := v_cob.metodo_cobertura;
        SELECT a.id, a.raca INTO v_doadora FROM animais a
         WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND upper(btrim(a.brinco)) = upper(btrim(v_cob.doadora_brinco)) LIMIT 1;
        IF v_doadora.id IS NOT NULL THEN
            v_mae_id := v_doadora.id;
        END IF;
        IF NULLIF(btrim(COALESCE(v_doadora.raca, '')), '') IS NOT NULL THEN
            v_raca := v_doadora.raca;
            v_raca_base := v_doadora.raca;
        END IF;
    ELSIF FOUND AND v_cob.metodo_cobertura = 'IA' THEN
        v_conc := 'IA';
    END IF;
    IF NULLIF(btrim(COALESCE(v_pai.raca, '')), '') IS NOT NULL THEN
        IF NULLIF(btrim(COALESCE(v_raca, '')), '') IS NULL THEN
            v_raca := v_pai.raca; v_confirma := true;
        ELSIF lower(btrim(v_pai.raca)) <> lower(btrim(v_raca)) THEN
            v_raca := 'Cruzado (corte)';
            v_comp := '½ ' || btrim(v_pai.raca) || ' × ½ ' || btrim(v_raca_base);
        END IF;
    ELSIF v_pai.touro IS NOT NULL THEN
        -- Pai só com nome (sêmen) ou touro sem raça no cadastro: fica a da mãe até confirmarem.
        v_confirma := true;
    END IF;

    -- Lote da mãe: herda só se existir, aceitar o sexo da cria e tiver vaga (aviso, não bloqueio).
    v_lote := v_mae.lote_id;
    IF v_lote IS NOT NULL THEN
        SELECT capacidade, sexo_permitido, deleted_at, nome INTO v_lot
          FROM lotes WHERE id = v_lote AND tenant_id = p_tenant_id;
        IF NOT FOUND OR v_lot.deleted_at IS NOT NULL THEN
            v_lote := NULL; v_aviso := 'lote da mãe não existe mais';
        ELSIF COALESCE(upper(v_lot.sexo_permitido), 'MISTO') NOT IN ('MISTO', '')
              AND left(upper(v_lot.sexo_permitido), 1) <> v_sexo THEN
            v_lote := NULL; v_aviso := 'o lote "' || COALESCE(v_lot.nome, '?') || '" não aceita este sexo';
        ELSIF COALESCE(v_lot.capacidade, 0) > 0 THEN
            SELECT count(*) INTO v_ocupacao FROM animais
             WHERE lote_id = v_lote AND tenant_id = p_tenant_id AND deleted_at IS NULL
               AND upper(status) IN ('ATIVO', 'QUARENTENA');
            IF v_ocupacao >= v_lot.capacidade THEN
                v_lote := NULL;
                v_aviso := 'o lote "' || COALESCE(v_lot.nome, '?') || '" está lotado (' || v_ocupacao || '/' || v_lot.capacidade || ')';
            END IF;
        END IF;
    END IF;

    INSERT INTO animais (
        tenant_id, fazenda_id, brinco, sexo, raca, categoria, status, data_nascimento,
        peso_inicial, peso_atual, lote_id, pasto_id, especie_id, aptidao_id, finalidade,
        origem, mae_brinco, pai_brinco, tipo_parto, tipo_concepcao, receptora_brinco,
        parto_evento_id, brinco_provisorio, composicao_racial, raca_a_confirmar, mae_id
    ) VALUES (
        p_tenant_id, v_mae.fazenda_id, v_brinco, v_sexo, v_raca,
        CASE WHEN v_sexo = 'F' THEN 'Bezerra' ELSE 'Bezerro' END, 'ATIVO', v_ev.data_evento,
        v_peso, v_peso, v_lote, v_mae.pasto_id, v_mae.especie_id, v_mae.aptidao_id, v_mae.finalidade,
        'Nascimento na fazenda', CASE WHEN v_conc IN ('TE', 'FIV') AND v_cob.doadora_brinco IS NOT NULL THEN btrim(v_cob.doadora_brinco) ELSE v_mae.brinco END,
        v_pai.touro, v_ev.resultado, v_conc,
        CASE WHEN v_conc IN ('TE', 'FIV') AND v_cob.doadora_brinco IS NOT NULL THEN v_mae.brinco END,
        p_evento_id, v_prov, v_comp, v_confirma, v_mae_id
    ) RETURNING id INTO v_id;

    -- Peso ao nascer é a primeira pesagem: sem ela o GMD da cria começa sem ponto inicial.
    IF v_peso >= 5 THEN
        INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
        VALUES (p_tenant_id, v_mae.fazenda_id, v_id, v_peso, v_ev.data_evento, 'Peso ao nascer');
    END IF;

    IF v_aviso IS NOT NULL THEN
        UPDATE eventos_reprodutivos
           SET observacoes = btrim(COALESCE(observacoes, '') || ' [Aviso: cria ' || v_brinco || ' cadastrada sem lote — ' || v_aviso || '.]')
         WHERE id = p_evento_id;
    END IF;
    RETURN v_brinco;
END;
$function$;
revoke all on function public.reproducao_criar_cria(p_evento_id uuid, p_tenant_id uuid, p_cria jsonb, p_touro text) from public, anon, authenticated, service_role;
grant execute on function public.reproducao_criar_cria(p_evento_id uuid, p_tenant_id uuid, p_cria jsonb, p_touro text) to service_role;

-- romaneio_lotes_zerados(p_romaneio uuid)  [logica]  md5 vivo 21ba94dc26130ffad6bcc316184a3297
CREATE OR REPLACE FUNCTION public.romaneio_lotes_zerados(p_romaneio uuid)
 RETURNS TABLE(lote_id uuid, lote_nome text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT r.fazenda_id FROM public.romaneios r WHERE r.id = p_romaneio));

    SELECT r.tenant_id INTO v_t FROM public.romaneios r WHERE r.id = p_romaneio;
    IF v_t IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_t) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver lotes.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT l.id, l.nome
      FROM public.lotes l
     WHERE l.tenant_id = v_t AND l.deleted_at IS NULL AND upper(coalesce(l.status, 'ATIVO')) = 'ATIVO'
       AND l.id IN (SELECT DISTINCT COALESCE(a.lote_id, a.lote_saida_id)
                      FROM public.animais a
                     WHERE a.tenant_id = v_t AND a.romaneio_id = p_romaneio
                       AND COALESCE(a.lote_id, a.lote_saida_id) IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = v_t AND a.lote_id = l.id AND a.deleted_at IS NULL
                          AND upper(coalesce(a.status, '')) NOT IN ('ABATIDO', 'MORTO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'EXCLUIDO', 'TRANSFERIDO'));
END
$function$;
revoke all on function public.romaneio_lotes_zerados(p_romaneio uuid) from public, anon, authenticated, service_role;
grant execute on function public.romaneio_lotes_zerados(p_romaneio uuid) to authenticated, service_role;

-- rpc_estoque_disponivel(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid)  [logica]  md5 vivo 04e4061091e347bf1826e1c66335cbf5
CREATE OR REPLACE FUNCTION public.rpc_estoque_disponivel(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid)
 RETURNS TABLE(saldo numeric, reservado numeric, disponivel numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_s numeric; v_r numeric;
BEGIN /*pct05-fazenda*/ IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;

    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    v_s := public.fn_estoque_saldo_deposito(p_tenant_id, p_produto_id, p_deposito_id);
    v_r := public.fn_estoque_reservado(p_tenant_id, p_produto_id, p_deposito_id);
    RETURN QUERY SELECT v_s, v_r, GREATEST(v_s - v_r, 0);
END;
$function$;
revoke all on function public.rpc_estoque_disponivel(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.rpc_estoque_disponivel(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid) to authenticated, service_role;

-- trg_inherit_animal_especie_aptidao()  [logica]  md5 vivo 276a0aac349ae2f66ac41aba712432ca
CREATE OR REPLACE FUNCTION public.trg_inherit_animal_especie_aptidao()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF NEW.animal_id IS NOT NULL THEN
    SELECT 
      COALESCE(NEW.especie_id, especie_id), 
      COALESCE(NEW.aptidao_id, aptidao_id),
      COALESCE(NEW.fazenda_id, fazenda_id)
    INTO 
      NEW.especie_id, 
      NEW.aptidao_id,
      NEW.fazenda_id
    FROM public.animais
    WHERE id = NEW.animal_id;
  END IF;
  RETURN NEW;
END;
$function$;
-- public.trg_inherit_animal_especie_aptidao(): ACL com PUBLIC preservada pelo CREATE OR REPLACE (nada concedido ou revogado)

-- trg_pastos_exige_permissao()  [logica]  md5 vivo 636d28002e383ae4f542b95a377816e2
CREATE OR REPLACE FUNCTION public.trg_pastos_exige_permissao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_acao TEXT;
    v_desc TEXT;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN COALESCE(NEW, OLD);
    END IF;

    IF TG_OP = 'DELETE' THEN
        v_acao := 'delete';
        v_desc := 'excluir pastos';
    ELSIF TG_OP = 'UPDATE' AND OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL THEN
        v_acao := 'delete';
        v_desc := 'excluir pastos';
    ELSE
        v_acao := 'write';
        v_desc := 'criar ou alterar pastos';
    END IF;

    IF NOT public.fn_pode_modulo('bovinocultura_pastos', v_acao) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para %.', v_desc;
    END IF;

    RETURN COALESCE(NEW, OLD);
END
$function$;
-- public.trg_pastos_exige_permissao(): ACL com PUBLIC preservada pelo CREATE OR REPLACE (nada concedido ou revogado)

-- trg_reproducao_exige_permissao()  [logica]  md5 vivo f2ce5e20ffe4cbdc4c70dbcb09b4f664
CREATE OR REPLACE FUNCTION public.trg_reproducao_exige_permissao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_acao  TEXT := 'write';
    v_desc  TEXT := 'criar ou alterar registros de reprodução';
    v_old   JSONB;
    v_new   JSONB;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN COALESCE(NEW, OLD);
    END IF;

    IF TG_OP = 'DELETE' THEN
        v_acao := 'delete';
    ELSIF TG_OP = 'UPDATE' THEN
        v_old := to_jsonb(OLD);
        v_new := to_jsonb(NEW);
        -- exclusão lógica: deleted_at passando de NULL para valor (nem toda tabela tem a coluna)
        IF (v_old->>'deleted_at') IS NULL AND (v_new->>'deleted_at') IS NOT NULL THEN
            v_acao := 'delete';
            -- descartar evento agendado de protocolo (pulo de animal) conta como escrita
            IF TG_TABLE_NAME = 'eventos_reprodutivos'
               AND (v_old->>'protocolo_etapa_id') IS NOT NULL
               AND COALESCE(v_old->>'status', '') <> 'completed' THEN
                v_acao := 'write';
            END IF;
        END IF;
    END IF;

    IF v_acao = 'delete' THEN
        v_desc := 'excluir registros de reprodução';
    END IF;

    IF NOT public.fn_pode_modulo('bovinocultura_reproducao', v_acao) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para %.', v_desc;
    END IF;

    RETURN COALESCE(NEW, OLD);
END
$function$;
-- public.trg_reproducao_exige_permissao(): ACL com PUBLIC preservada pelo CREATE OR REPLACE (nada concedido ou revogado)

