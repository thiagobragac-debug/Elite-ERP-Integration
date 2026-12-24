-- Lote 11 (REL-03): relatórios de caixa contam a baixa parcial, na data em que o dinheiro andou.
-- Antes só entrava título totalmente quitado: um recebimento parcial de R$ 1.000 aparecia no extrato e no
-- Fluxo de Caixa, mas faltava na Razão por Categoria, no Fluxo Mensal, no Resultado por Centro e no gasto
-- dos últimos 90 dias. Título quitado em duas vezes ia inteiro para o mês da última baixa, e o quitado com
-- adiantamento contava como saída de dinheiro de novo. O previsto do Fluxo Mensal encolhia a cada baixa.

CREATE OR REPLACE FUNCTION public.fn_caixa_por_baixa(p_tenant uuid, p_fazenda uuid, p_inicio date, p_fim date)
 RETURNS TABLE(titulo_tipo text, titulo_id uuid, categoria_id uuid, centro_custo_id uuid, centro_custo text, data date, valor numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    WITH t AS (
        SELECT 'PAGAR'::text AS tp, c.id, c.categoria_id, c.centro_custo_id, c.centro_custo::text AS centro,
               c.status = 'PAGO' AS quitado, (c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date AS quitado_em,
               COALESCE(c.valor_baixado, c.valor_total) AS valor
          FROM public.contas_pagar c
         WHERE c.tenant_id = p_tenant AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND c.status <> 'CANCELADO'
        UNION ALL
        SELECT 'RECEBER', c.id, c.categoria_id, c.centro_custo_id, c.centro_custo::text,
               c.status = 'RECEBIDO', (c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date,
               COALESCE(c.valor_baixado, c.valor_total)
          FROM public.contas_receber c
         WHERE c.tenant_id = p_tenant AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND c.status <> 'CANCELADO'
    )
    SELECT t.tp, t.id, t.categoria_id, t.centro_custo_id, t.centro, b.data, b.valor_movimento
      FROM public.titulos_baixas b
      JOIN t ON t.id = b.titulo_id AND t.tp = b.titulo_tipo
     WHERE b.tenant_id = p_tenant AND b.tipo = 'DINHEIRO' AND NOT COALESCE(b.estornada, false)
       AND b.data BETWEEN p_inicio AND p_fim
    UNION ALL
    -- título antigo, quitado antes de existir o registro de baixas
    SELECT t.tp, t.id, t.categoria_id, t.centro_custo_id, t.centro, t.quitado_em, t.valor
      FROM t
     WHERE t.quitado AND t.quitado_em BETWEEN p_inicio AND p_fim
       AND NOT EXISTS (SELECT 1 FROM public.titulos_baixas b
                        WHERE b.tenant_id = p_tenant AND b.titulo_tipo = t.tp AND b.titulo_id = t.id
                          AND NOT COALESCE(b.estornada, false));
$function$;
-- só as funções de relatório (que conferem permissão e fazenda) podem chamar
REVOKE ALL ON FUNCTION public.fn_caixa_por_baixa(uuid, uuid, date, date) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.relatorio_razao_categoria(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid)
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
        SELECT CASE b.titulo_tipo WHEN 'PAGAR' THEN 'DESPESA' ELSE 'RECEITA' END AS nat,
               COALESCE(cs.nome, 'Sem categoria') AS cat,
               COALESCE(cc.nome, NULLIF(btrim(b.centro_custo), ''), 'Sem centro de custo') AS centro,
               b.valor AS v
          FROM public.fn_caixa_por_baixa(v_t, p_fazenda, p_inicio, p_fim) b
          LEFT JOIN public.categorias_sistema cs ON cs.id = b.categoria_id
          LEFT JOIN public.centros_custo cc ON cc.id = b.centro_custo_id
    )
    SELECT d.nat, d.cat, d.centro, count(*), sum(d.v) FROM d GROUP BY d.nat, d.cat, d.centro ORDER BY d.nat DESC, 5 DESC;
END
$function$;

CREATE OR REPLACE FUNCTION public.relatorio_fluxo_previsto_realizado(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS TABLE(r_mes date, r_prev_entradas numeric, r_prev_saidas numeric, r_real_entradas numeric, r_real_saidas numeric, r_saldo_previsto numeric, r_saldo_realizado numeric, r_acum_previsto numeric, r_acum_realizado numeric)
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
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 1100 THEN
        RAISE EXCEPTION 'Informe o período (até 3 anos).' USING ERRCODE = '22023';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    WITH meses AS (
        SELECT generate_series(date_trunc('month', p_inicio)::date, date_trunc('month', p_fim)::date, interval '1 month')::date AS m
    ), pe AS (
        SELECT date_trunc('month', data_vencimento)::date AS m, sum(valor_total + CASE WHEN status = 'PENDENTE' THEN COALESCE((
                   SELECT sum(b.valor_principal + b.desconto) FROM public.titulos_baixas b
                    WHERE b.tenant_id = v_t AND b.titulo_tipo = 'RECEBER' AND b.titulo_id = contas_receber.id AND NOT COALESCE(b.estornada, false)), 0) ELSE 0 END) AS v
          FROM public.contas_receber
         WHERE tenant_id = v_t AND (p_fazenda IS NULL OR fazenda_id = p_fazenda) AND status <> 'CANCELADO'
           AND data_vencimento BETWEEN date_trunc('month', p_inicio)::date AND p_fim GROUP BY 1
    ), ps AS (
        SELECT date_trunc('month', data_vencimento)::date AS m, sum(valor_total + CASE WHEN status = 'PENDENTE' THEN COALESCE((
                   SELECT sum(b.valor_principal + b.desconto) FROM public.titulos_baixas b
                    WHERE b.tenant_id = v_t AND b.titulo_tipo = 'PAGAR' AND b.titulo_id = contas_pagar.id AND NOT COALESCE(b.estornada, false)), 0) ELSE 0 END) AS v
          FROM public.contas_pagar
         WHERE tenant_id = v_t AND (p_fazenda IS NULL OR fazenda_id = p_fazenda) AND status <> 'CANCELADO'
           AND data_vencimento BETWEEN date_trunc('month', p_inicio)::date AND p_fim GROUP BY 1
    ), caixa AS (
        SELECT date_trunc('month', b.data)::date AS m, b.titulo_tipo AS tp, sum(b.valor) AS v
          FROM public.fn_caixa_por_baixa(v_t, p_fazenda, date_trunc('month', p_inicio)::date, p_fim) b GROUP BY 1, 2
    ), re AS (SELECT c.m, c.v FROM caixa c WHERE c.tp = 'RECEBER'
    ), rs AS (SELECT c.m, c.v FROM caixa c WHERE c.tp = 'PAGAR'
    ), base AS (
        SELECT me.m, COALESCE(pe.v, 0) AS pe, COALESCE(ps.v, 0) AS ps, COALESCE(re.v, 0) AS re, COALESCE(rs.v, 0) AS rs
          FROM meses me LEFT JOIN pe ON pe.m = me.m LEFT JOIN ps ON ps.m = me.m LEFT JOIN re ON re.m = me.m LEFT JOIN rs ON rs.m = me.m
    )
    SELECT b.m, b.pe, b.ps, b.re, b.rs, b.pe - b.ps, b.re - b.rs,
           sum(b.pe - b.ps) OVER (ORDER BY b.m), sum(b.re - b.rs) OVER (ORDER BY b.m)
      FROM base b ORDER BY b.m;
END
$function$;

CREATE OR REPLACE FUNCTION public.financeiro_resultado_por_centro(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS TABLE(centro_id uuid, centro_nome text, tipo text, receita_realizada numeric, despesa_realizada numeric, resultado_realizado numeric, receita_prevista numeric, despesa_prevista numeric)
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
    WITH mov AS (
        SELECT b.centro_custo_id AS cid,
               sum(b.valor) FILTER (WHERE b.titulo_tipo = 'RECEBER') AS rr,
               sum(b.valor) FILTER (WHERE b.titulo_tipo = 'PAGAR') AS dr,
               0::numeric AS rp, 0::numeric AS dp
          FROM public.fn_caixa_por_baixa(v_t, p_fazenda, p_inicio, p_fim) b
         GROUP BY b.centro_custo_id
        UNION ALL
        SELECT cp.centro_custo_id, 0, 0, 0, sum(cp.valor_total)
          FROM public.contas_pagar cp
         WHERE cp.tenant_id = v_t AND (p_fazenda IS NULL OR cp.fazenda_id = p_fazenda)
           AND cp.status = 'PENDENTE' AND cp.data_vencimento BETWEEN p_inicio AND p_fim
         GROUP BY cp.centro_custo_id
        UNION ALL
        SELECT cr.centro_custo_id, 0, 0, sum(cr.valor_total), 0
          FROM public.contas_receber cr
         WHERE cr.tenant_id = v_t AND (p_fazenda IS NULL OR cr.fazenda_id = p_fazenda)
           AND cr.status = 'PENDENTE' AND cr.data_vencimento BETWEEN p_inicio AND p_fim
         GROUP BY cr.centro_custo_id
    )
    SELECT m.cid, COALESCE(c.nome, 'Sem centro de custo'), COALESCE(c.tipo, '-'),
           COALESCE(sum(m.rr), 0), COALESCE(sum(m.dr), 0), COALESCE(sum(m.rr), 0) - COALESCE(sum(m.dr), 0),
           COALESCE(sum(m.rp), 0), COALESCE(sum(m.dp), 0)
      FROM mov m LEFT JOIN public.centros_custo c ON c.id = m.cid
     GROUP BY m.cid, c.nome, c.tipo
    HAVING COALESCE(sum(m.rr), 0) + COALESCE(sum(m.dr), 0) + COALESCE(sum(m.rp), 0) + COALESCE(sum(m.dp), 0) <> 0
     ORDER BY 6 DESC, 2;
END $function$;

CREATE OR REPLACE FUNCTION public.financeiro_indicadores(p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := public.fn_hoje_tenant();
    v_desde date;
    r jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    v_desde := v_hoje - 90;

    SELECT jsonb_build_object(
        'a_pagar_aberto',      COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE'), 0),
        'a_pagar_vencidos',    count(*) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje),
        'pago_90',             (SELECT COALESCE(sum(b.valor), 0) FROM public.fn_caixa_por_baixa(v_t, p_fazenda, v_desde, v_hoje) b WHERE b.titulo_tipo = 'PAGAR'),
        'a_receber_aberto',    0, 'a_receber_vencidos', 0, 'recebido_90', 0,
        'titulos_pagar',       count(*)
    ) INTO r
      FROM public.contas_pagar WHERE tenant_id = v_t AND (p_fazenda IS NULL OR fazenda_id = p_fazenda);

    r := r || (SELECT jsonb_build_object(
        'a_receber_aberto',    COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE'), 0),
        'a_receber_vencidos',  count(*) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje),
        'recebido_90',         (SELECT COALESCE(sum(b.valor), 0) FROM public.fn_caixa_por_baixa(v_t, p_fazenda, v_desde, v_hoje) b WHERE b.titulo_tipo = 'RECEBER'),
        'titulos_receber',     count(*))
      FROM public.contas_receber WHERE tenant_id = v_t AND (p_fazenda IS NULL OR fazenda_id = p_fazenda));
    RETURN r;
END
$function$;

-- Posição de Financiamentos: parcela paga em parte continuava com a amortização inteira no saldo devedor
CREATE OR REPLACE FUNCTION public.relatorio_posicao_financiamentos(p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS TABLE(r_financiamento text, r_instituicao text, r_cedula text, r_valor_contratado numeric, r_parcelas_total integer, r_parcelas_pagas integer, r_saldo_devedor numeric, r_total_em_aberto numeric, r_proxima_data date, r_proxima_valor numeric, r_juros_ano numeric, r_estimado boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo(); v_ano int := extract(year FROM public.fn_hoje_tenant())::int;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    SELECT f.descricao, f.instituicao, f.numero_cedula, f.valor,
           count(cp.id) FILTER (WHERE cp.status <> 'CANCELADO')::int,
           count(cp.id) FILTER (WHERE cp.status NOT IN ('PENDENTE', 'CANCELADO'))::int,
           -- saldo devedor = amortização ainda a pagar; parcela legada sem a divisão juros/amortização entra pelo valor cheio (r_estimado)
           -- parcela paga em parte: valor_total já é o que falta, e o pagamento cobre os juros primeiro
           COALESCE(sum(LEAST(COALESCE(cp.valor_amortizacao, cp.valor_total), cp.valor_total)) FILTER (WHERE cp.status = 'PENDENTE'), 0),
           COALESCE(sum(cp.valor_total) FILTER (WHERE cp.status = 'PENDENTE'), 0),
           min(cp.data_vencimento) FILTER (WHERE cp.status = 'PENDENTE'),
           (array_agg(cp.valor_total ORDER BY cp.data_vencimento) FILTER (WHERE cp.status = 'PENDENTE'))[1],
           COALESCE(sum(cp.valor_juros) FILTER (WHERE cp.status <> 'CANCELADO' AND extract(year FROM cp.data_vencimento) = v_ano), 0),
           COALESCE(bool_or(cp.valor_amortizacao IS NULL) FILTER (WHERE cp.status = 'PENDENTE'), false)
      FROM public.financiamentos f
      LEFT JOIN public.contas_pagar cp ON cp.financiamento_id = f.id
     WHERE f.tenant_id = v_t AND (p_fazenda IS NULL OR f.fazenda_id = p_fazenda)
       AND COALESCE(f.status, 'ATIVO') NOT IN ('CANCELADO', 'LIQUIDADO')
     GROUP BY f.id, f.descricao, f.instituicao, f.numero_cedula, f.valor
     ORDER BY min(cp.data_vencimento) FILTER (WHERE cp.status = 'PENDENTE') NULLS LAST, f.descricao;
END
$function$;
