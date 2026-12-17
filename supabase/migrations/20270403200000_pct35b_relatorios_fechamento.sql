-- PCT-35b / REL-05: relatórios de fechamento somados NO SERVIDOR, com período obrigatório. Funções NOVAS (nada vivo é reescrito):
-- extrato por conta (saldo inicial, movimentos, saldo final), razão por categoria e centro de custo, vendas por comprador,
-- Funrural do período e inadimplência por idade. Depende de 20270403190000 (centros_custo). Cenário: supabase/tests/cenario_pct35b_relatorios.sql
-- Todas: SECURITY DEFINER, tenant efetivo, REVOKE de PUBLIC/anon, GRANT a authenticated.

-- 1. Extrato por conta ---------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.relatorio_extrato_conta(p_conta uuid, p_inicio date, p_fim date)
 RETURNS TABLE(r_conta text, r_seq bigint, r_data date, r_linha text, r_descricao text, r_origem text,
               r_credito numeric, r_debito numeric, r_saldo numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo(); v_hoje date := public.fn_hoje_tenant();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 1100 THEN
        RAISE EXCEPTION 'Informe o período (até 3 anos).' USING ERRCODE = '22023';
    END IF;
    RETURN QUERY
    WITH contas AS (
        SELECT c.id AS cid, trim(COALESCE(c.banco, '') || ' ' || COALESCE(c.descricao, '')) AS nome, c.saldo_atual AS cadastro
          FROM public.contas_bancarias c
         WHERE c.tenant_id = v_t AND (p_conta IS NULL OR c.id = p_conta)
    ), ab AS (
        SELECT c.cid, COALESCE(sum(CASE m.tipo WHEN 'CREDITO' THEN m.valor ELSE -m.valor END), 0) AS saldo
          FROM contas c LEFT JOIN public.movimentos_bancarios m
            ON m.conta_bancaria_id = c.cid AND m.tenant_id = v_t AND m.data < p_inicio
         GROUP BY c.cid
    ), mv AS (
        SELECT c.cid, m.data AS d, m.descricao AS descr, m.origem AS orig, m.tipo, m.valor,
               row_number() OVER (PARTITION BY c.cid ORDER BY m.data, m.created_at, m.id) AS seq,
               sum(CASE m.tipo WHEN 'CREDITO' THEN m.valor ELSE -m.valor END)
                   OVER (PARTITION BY c.cid ORDER BY m.data, m.created_at, m.id) AS acum
          FROM contas c JOIN public.movimentos_bancarios m ON m.conta_bancaria_id = c.cid AND m.tenant_id = v_t
         WHERE m.data BETWEEN p_inicio AND p_fim
    ), tot AS (
        SELECT mv.cid, COALESCE(sum(CASE WHEN mv.tipo = 'CREDITO' THEN mv.valor END), 0) AS cr,
               COALESCE(sum(CASE WHEN mv.tipo = 'DEBITO' THEN mv.valor END), 0) AS db, max(mv.seq) AS n
          FROM mv GROUP BY mv.cid
    )
    SELECT c.nome, 0::bigint, p_inicio, 'SALDO INICIAL'::text, NULL::text, NULL::text, NULL::numeric, NULL::numeric, ab.saldo
      FROM contas c JOIN ab ON ab.cid = c.cid
    UNION ALL
    SELECT c.nome, mv.seq, mv.d, 'MOVIMENTO', mv.descr, mv.orig,
           CASE WHEN mv.tipo = 'CREDITO' THEN mv.valor END, CASE WHEN mv.tipo = 'DEBITO' THEN mv.valor END, ab.saldo + mv.acum
      FROM mv JOIN contas c ON c.cid = mv.cid JOIN ab ON ab.cid = c.cid
    UNION ALL
    SELECT c.nome, COALESCE(t.n, 0) + 1, p_fim, 'SALDO FINAL', NULL, NULL,
           COALESCE(t.cr, 0), COALESCE(t.db, 0), ab.saldo + COALESCE(t.cr, 0) - COALESCE(t.db, 0)
      FROM contas c JOIN ab ON ab.cid = c.cid LEFT JOIN tot t ON t.cid = c.cid
    UNION ALL
    -- só quando o período vai até hoje: avisa se o saldo cadastrado na conta não bate com o extrato
    SELECT c.nome, COALESCE(t.n, 0) + 2, p_fim, 'CONFERÊNCIA',
           'O saldo cadastrado na conta (R$ ' || to_char(c.cadastro, 'FM999G999G990D00') || ') difere do extrato (R$ '
             || to_char(ab.saldo + COALESCE(t.cr, 0) - COALESCE(t.db, 0), 'FM999G999G990D00') || ').',
           NULL, NULL, NULL, c.cadastro
      FROM contas c JOIN ab ON ab.cid = c.cid LEFT JOIN tot t ON t.cid = c.cid
     WHERE p_fim >= v_hoje AND c.cadastro IS DISTINCT FROM (ab.saldo + COALESCE(t.cr, 0) - COALESCE(t.db, 0))
    ORDER BY 1, 2;
END
$function$;

-- 2. Razão por categoria e centro de custo (realizado no período) ------------------------------------------------------
CREATE OR REPLACE FUNCTION public.relatorio_razao_categoria(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL)
 RETURNS TABLE(r_natureza text, r_categoria text, r_centro text, r_qtd bigint, r_total numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio THEN
        RAISE EXCEPTION 'Informe o período.' USING ERRCODE = '22023';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    WITH d AS (
        SELECT 'DESPESA'::text AS nat, COALESCE(cs.nome, 'Sem categoria') AS cat,
               COALESCE(cc.nome, NULLIF(btrim(cp.centro_custo), ''), 'Sem centro de custo') AS centro,
               COALESCE(cp.valor_baixado, cp.valor_total) AS v
          FROM public.contas_pagar cp
          LEFT JOIN public.categorias_sistema cs ON cs.id = cp.categoria_id
          LEFT JOIN public.centros_custo cc ON cc.id = cp.centro_custo_id
         WHERE cp.tenant_id = v_t AND (p_fazenda IS NULL OR cp.fazenda_id = p_fazenda)
           AND cp.status = 'PAGO' AND cp.data_pagamento::date BETWEEN p_inicio AND p_fim
        UNION ALL
        SELECT 'RECEITA', COALESCE(cs.nome, 'Sem categoria'),
               COALESCE(cc.nome, NULLIF(btrim(cr.centro_custo), ''), 'Sem centro de custo'),
               COALESCE(cr.valor_baixado, cr.valor_total)
          FROM public.contas_receber cr
          LEFT JOIN public.categorias_sistema cs ON cs.id = cr.categoria_id
          LEFT JOIN public.centros_custo cc ON cc.id = cr.centro_custo_id
         WHERE cr.tenant_id = v_t AND (p_fazenda IS NULL OR cr.fazenda_id = p_fazenda)
           AND cr.status = 'RECEBIDO' AND cr.data_recebimento::date BETWEEN p_inicio AND p_fim
    )
    SELECT d.nat, d.cat, d.centro, count(*), sum(d.v) FROM d GROUP BY d.nat, d.cat, d.centro ORDER BY d.nat DESC, 5 DESC;
END
$function$;

-- 3. Inadimplência por idade (posição de hoje) ------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.relatorio_inadimplencia(p_fazenda uuid DEFAULT NULL)
 RETURNS TABLE(r_cliente text, r_a_vencer numeric, r_d1_30 numeric, r_d31_60 numeric, r_d61_90 numeric, r_d90_mais numeric,
               r_vencido numeric, r_total numeric, r_maior_atraso integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo(); v_hoje date := public.fn_hoje_tenant();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    SELECT COALESCE(p.nome, 'Sem cliente'),
           COALESCE(sum(cr.valor_total) FILTER (WHERE cr.data_vencimento >= v_hoje), 0),
           COALESCE(sum(cr.valor_total) FILTER (WHERE v_hoje - cr.data_vencimento BETWEEN 1 AND 30), 0),
           COALESCE(sum(cr.valor_total) FILTER (WHERE v_hoje - cr.data_vencimento BETWEEN 31 AND 60), 0),
           COALESCE(sum(cr.valor_total) FILTER (WHERE v_hoje - cr.data_vencimento BETWEEN 61 AND 90), 0),
           COALESCE(sum(cr.valor_total) FILTER (WHERE v_hoje - cr.data_vencimento > 90), 0),
           COALESCE(sum(cr.valor_total) FILTER (WHERE cr.data_vencimento < v_hoje), 0),
           sum(cr.valor_total),
           COALESCE(max(v_hoje - cr.data_vencimento) FILTER (WHERE cr.data_vencimento < v_hoje), 0)::integer
      FROM public.contas_receber cr LEFT JOIN public.parceiros p ON p.id = cr.cliente_id
     WHERE cr.tenant_id = v_t AND (p_fazenda IS NULL OR cr.fazenda_id = p_fazenda) AND cr.status = 'PENDENTE'
     GROUP BY COALESCE(p.nome, 'Sem cliente')
     ORDER BY 7 DESC, 8 DESC;
END
$function$;

-- 4. Vendas de gado por comprador (romaneios com acerto) ----------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.relatorio_vendas_por_comprador(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL)
 RETURNS TABLE(r_comprador text, r_romaneios bigint, r_cabecas bigint, r_kg_carcaca numeric, r_arrobas numeric,
               r_preco_medio_arroba numeric, r_rendimento_medio numeric, r_valor_bruto numeric, r_funrural numeric,
               r_valor_liquido numeric, r_prazo_medio_dias numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT (public.fn_pode_modulo('financeiro', 'read') OR public.fn_pode_modulo('comercial', 'read')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver vendas.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio THEN
        RAISE EXCEPTION 'Informe o período.' USING ERRCODE = '22023';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    SELECT COALESCE(NULLIF(btrim(r.comprador), ''), 'Sem comprador'),
           count(*),
           COALESCE(sum(COALESCE(r.cabecas_abatidas, r.animais_qtd)), 0)::bigint,
           COALESCE(sum(r.peso_carcaca_kg), 0),
           round(COALESCE(sum(r.peso_carcaca_kg), 0) / 15, 2),
           round(sum(r.valor_bruto) / NULLIF(sum(r.peso_carcaca_kg) / 15, 0), 2),
           round(sum(r.peso_carcaca_kg) / NULLIF(sum(r.peso_vivo_acerto_kg), 0) * 100, 2),
           COALESCE(sum(r.valor_bruto), 0),
           COALESCE(sum(r.valor_funrural), 0),
           COALESCE(sum(r.valor_liquido), 0),
           round(avg((r.acerto_vencimento - r.acerto_data)::numeric), 1)
      FROM public.romaneios r
     WHERE r.tenant_id = v_t AND (p_fazenda IS NULL OR r.fazenda_id = p_fazenda)
       AND r.acerto_data BETWEEN p_inicio AND p_fim AND COALESCE(r.status, '') NOT ILIKE 'cancel%'
     GROUP BY COALESCE(NULLIF(btrim(r.comprador), ''), 'Sem comprador')
     ORDER BY 8 DESC;
END
$function$;

-- 5. Funrural retido no período (por romaneio, para o contador) ----------------------------------------------------------
CREATE OR REPLACE FUNCTION public.relatorio_funrural_periodo(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL)
 RETURNS TABLE(r_data date, r_romaneio text, r_comprador text, r_cnpj text, r_valor_bruto numeric, r_base numeric,
               r_aliquota numeric, r_funrural numeric, r_valor_liquido numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT (public.fn_pode_modulo('financeiro', 'read') OR public.fn_pode_modulo('comercial', 'read')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver vendas.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio THEN
        RAISE EXCEPTION 'Informe o período.' USING ERRCODE = '22023';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    SELECT r.acerto_data, r.codigo, r.comprador, r.comprador_cnpj, r.valor_bruto,
           COALESCE(r.funrural_base, r.valor_bruto), r.funrural_pct, COALESCE(r.valor_funrural, 0), r.valor_liquido
      FROM public.romaneios r
     WHERE r.tenant_id = v_t AND (p_fazenda IS NULL OR r.fazenda_id = p_fazenda)
       AND r.acerto_data BETWEEN p_inicio AND p_fim AND COALESCE(r.status, '') NOT ILIKE 'cancel%'
     ORDER BY r.acerto_data, r.codigo;
END
$function$;

REVOKE ALL ON FUNCTION public.relatorio_extrato_conta(uuid, date, date) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.relatorio_razao_categoria(date, date, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.relatorio_inadimplencia(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.relatorio_vendas_por_comprador(date, date, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.relatorio_funrural_periodo(date, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.relatorio_extrato_conta(uuid, date, date) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.relatorio_razao_categoria(date, date, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.relatorio_inadimplencia(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.relatorio_vendas_por_comprador(date, date, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.relatorio_funrural_periodo(date, date, uuid) TO authenticated, service_role;
