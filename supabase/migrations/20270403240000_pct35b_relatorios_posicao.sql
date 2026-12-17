-- PCT-35b / REL-05 (itens 2, 5, 6 e 7): fluxo de caixa previsto x realizado por mês, resultado por lote vendido,
-- posição de contratos e posição de financiamentos. Funções NOVAS (nada vivo é reescrito), somas no servidor.
-- Cenário: supabase/tests/cenario_pct35b_relatorios_posicao.sql. SECURITY DEFINER, tenant efetivo, REVOKE PUBLIC/anon.

-- 1. Fluxo mensal previsto x realizado. Previsto = títulos pelo VENCIMENTO (não cancelados); realizado = o que foi baixado
--    (pago/recebido) pela DATA da baixa. Saldo = entradas - saídas; acumulado corre do 1º mês pedido.
CREATE OR REPLACE FUNCTION public.relatorio_fluxo_previsto_realizado(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL)
 RETURNS TABLE(r_mes date, r_prev_entradas numeric, r_prev_saidas numeric, r_real_entradas numeric, r_real_saidas numeric,
               r_saldo_previsto numeric, r_saldo_realizado numeric, r_acum_previsto numeric, r_acum_realizado numeric)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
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
        SELECT date_trunc('month', data_vencimento)::date AS m, sum(valor_total) AS v FROM public.contas_receber
         WHERE tenant_id = v_t AND (p_fazenda IS NULL OR fazenda_id = p_fazenda) AND status <> 'CANCELADO'
           AND data_vencimento BETWEEN date_trunc('month', p_inicio)::date AND p_fim GROUP BY 1
    ), ps AS (
        SELECT date_trunc('month', data_vencimento)::date AS m, sum(valor_total) AS v FROM public.contas_pagar
         WHERE tenant_id = v_t AND (p_fazenda IS NULL OR fazenda_id = p_fazenda) AND status <> 'CANCELADO'
           AND data_vencimento BETWEEN date_trunc('month', p_inicio)::date AND p_fim GROUP BY 1
    ), re AS (
        SELECT date_trunc('month', data_recebimento)::date AS m, sum(COALESCE(valor_pago, valor_baixado, valor_total)) AS v FROM public.contas_receber
         WHERE tenant_id = v_t AND (p_fazenda IS NULL OR fazenda_id = p_fazenda) AND status NOT IN ('PENDENTE', 'CANCELADO')
           AND data_recebimento BETWEEN date_trunc('month', p_inicio)::date AND p_fim GROUP BY 1
    ), rs AS (
        SELECT date_trunc('month', data_pagamento)::date AS m, sum(COALESCE(valor_pago, valor_baixado, valor_total)) AS v FROM public.contas_pagar
         WHERE tenant_id = v_t AND (p_fazenda IS NULL OR fazenda_id = p_fazenda) AND status NOT IN ('PENDENTE', 'CANCELADO')
           AND data_pagamento BETWEEN date_trunc('month', p_inicio)::date AND p_fim GROUP BY 1
    ), base AS (
        SELECT me.m, COALESCE(pe.v, 0) AS pe, COALESCE(ps.v, 0) AS ps, COALESCE(re.v, 0) AS re, COALESCE(rs.v, 0) AS rs
          FROM meses me LEFT JOIN pe ON pe.m = me.m LEFT JOIN ps ON ps.m = me.m LEFT JOIN re ON re.m = me.m LEFT JOIN rs ON rs.m = me.m
    )
    SELECT b.m, b.pe, b.ps, b.re, b.rs, b.pe - b.ps, b.re - b.rs,
           sum(b.pe - b.ps) OVER (ORDER BY b.m), sum(b.re - b.rs) OVER (ORDER BY b.m)
      FROM base b ORDER BY b.m;
END
$function$;

-- 2. Resultado por lote vendido: o resultado acumulado (receita, custo e margem) dos lotes que já tiveram venda.
--    Reaproveita a conta da tela de Custo por lote (resultado_lotes), para os dois sempre baterem.
CREATE OR REPLACE FUNCTION public.relatorio_resultado_lote_vendido(p_fazenda uuid DEFAULT NULL)
 RETURNS TABLE(r_lote text, r_situacao text, r_vendidas numeric, r_arrobas_vendidas numeric, r_receita numeric,
               r_custo_vendidos numeric, r_margem numeric, r_margem_pct numeric, r_custo_arroba numeric, r_margem_arroba numeric)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT x->>'lote_nome',
           CASE WHEN COALESCE((x->>'fechado')::boolean, false) THEN 'Fechado' ELSE 'Aberto' END,
           (x->>'vendidas')::numeric, (x->>'arrobas_vendidas')::numeric, (x->>'receita')::numeric,
           (x->>'custo_vendidos')::numeric, (x->>'margem')::numeric, (x->>'margem_pct')::numeric,
           (x->>'custo_arroba_vendida')::numeric, (x->>'margem_arroba')::numeric
      FROM public.resultado_lotes(p_fazenda) x
     WHERE COALESCE((x->>'vendidas')::numeric, 0) > 0
     ORDER BY (x->>'margem')::numeric DESC NULLS LAST;
END
$function$;

-- 3. Posição de contratos de venda: contratado, entregue, a entregar, fixado e a fixar (contratos aprovados e não encerrados).
CREATE OR REPLACE FUNCTION public.relatorio_posicao_contratos(p_fazenda uuid DEFAULT NULL)
 RETURNS TABLE(r_contrato text, r_contraparte text, r_produto text, r_unidade text, r_mecanismo text, r_contratado numeric,
               r_entregue numeric, r_a_entregar numeric, r_fixado numeric, r_a_fixar numeric, r_valor_fixado numeric, r_fim date)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT (public.fn_pode_modulo('comercial', 'read') OR public.fn_pode_modulo('financeiro', 'read')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver contratos.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    SELECT c.numero_contrato, COALESCE(p.nome, 'Sem contraparte'), c.produto_nome, c.unidade, c.mecanismo_preco,
           COALESCE(c.quantidade, 0), COALESCE(c.volume_entregue, 0), GREATEST(COALESCE(c.quantidade, 0) - COALESCE(c.volume_entregue, 0), 0),
           CASE WHEN c.mecanismo_preco = 'to_fix' THEN COALESCE(f.q, 0) END,
           CASE WHEN c.mecanismo_preco = 'to_fix' THEN GREATEST(COALESCE(c.quantidade, 0) - COALESCE(f.q, 0), 0) END,
           CASE WHEN c.mecanismo_preco = 'to_fix' THEN COALESCE(c.valor_fixado, 0) END,
           c.data_fim
      FROM public.contratos c
      LEFT JOIN public.parceiros p ON p.id = COALESCE(c.cliente_id, c.fornecedor_id)
      LEFT JOIN LATERAL (SELECT sum(x.quantidade) AS q FROM public.contratos_fixacoes x WHERE x.contrato_id = c.id) f ON true
     WHERE c.tenant_id = v_t AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)
       AND COALESCE(c.status, 'active') = 'active'
       AND c.encerrado_em IS NULL AND COALESCE(c.aprovacao, 'APROVADO') = 'APROVADO'
     ORDER BY c.data_fim NULLS LAST, c.numero_contrato;
END
$function$;

-- 4. Posição de financiamentos: saldo devedor (amortização ainda a pagar), próxima parcela, juros do ano e total em aberto.
CREATE OR REPLACE FUNCTION public.relatorio_posicao_financiamentos(p_fazenda uuid DEFAULT NULL)
 RETURNS TABLE(r_financiamento text, r_instituicao text, r_cedula text, r_valor_contratado numeric, r_parcelas_total int,
               r_parcelas_pagas int, r_saldo_devedor numeric, r_total_em_aberto numeric, r_proxima_data date,
               r_proxima_valor numeric, r_juros_ano numeric, r_estimado boolean)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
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
           COALESCE(sum(COALESCE(cp.valor_amortizacao, cp.valor_total)) FILTER (WHERE cp.status = 'PENDENTE'), 0),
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

REVOKE ALL ON FUNCTION public.relatorio_fluxo_previsto_realizado(date, date, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.relatorio_resultado_lote_vendido(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.relatorio_posicao_contratos(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.relatorio_posicao_financiamentos(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.relatorio_fluxo_previsto_realizado(date, date, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.relatorio_resultado_lote_vendido(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.relatorio_posicao_contratos(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.relatorio_posicao_financiamentos(uuid) TO authenticated, service_role;
