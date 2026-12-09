-- PCT-08 / FIN-02 — Fluxo de Caixa com TODOS os títulos e saldo projetado certo.
-- A tela buscava só os 20 primeiros títulos de cada lado (os de vencimento mais distante) e o saldo
-- projetado saía de uma lista cortada. Esta função devolve a lista completa do período:
--   realizado = movimentos do extrato entre p_inicio e hoje (data do dinheiro), sem transferência entre
--               contas e sem saldo inicial (não são entrada nem saída);
--   previsto  = TODOS os títulos PENDENTE com vencimento até p_fim, sem piso de data (inclui os vencidos).
-- O saldo projetado é calculado na tela sobre essa lista completa (src/utils/fluxoCaixaProjecao.ts).

CREATE OR REPLACE FUNCTION public.financeiro_fluxo_caixa(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_realizado jsonb;
    v_pagar     jsonb;
    v_receber   jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio THEN
        RAISE EXCEPTION 'Período inválido: a data final não pode ser anterior à inicial.' USING ERRCODE = '22023';
    END IF;

    -- Realizado: movimentos do extrato (mesmo critério de conta usado no saldo consolidado).
    SELECT COALESCE(jsonb_agg(
               COALESCE(tit.j, '{}'::jsonb) || jsonb_build_object(
                   'id', m.id,
                   'movimento_id', m.id,
                   'titulo_id', CASE WHEN m.titulo_tipo IN ('PAGAR', 'RECEBER') THEN m.titulo_id END,
                   'date', m.data,
                   'ordem', m.data,
                   'atrasado', false,
                   'amount', m.valor,
                   'type', CASE WHEN m.tipo = 'CREDITO' THEN 'inflow' ELSE 'outflow' END,
                   'category', COALESCE(tit.categoria,
                                 CASE m.origem WHEN 'ADIANTAMENTO' THEN 'Adiantamento'
                                               WHEN 'AJUSTE' THEN 'Ajuste de saldo'
                                               WHEN 'ESTORNO' THEN 'Estorno'
                                               ELSE 'Sem categoria' END),
                   'description', COALESCE(NULLIF(m.descricao, ''), '---'),
                   'status', 'paid',
                   'origem', m.origem,
                   'entity', CASE m.titulo_tipo WHEN 'PAGAR' THEN 'contas_pagar' WHEN 'RECEBER' THEN 'contas_receber' END
               ) ORDER BY m.data, m.created_at), '[]'::jsonb)
      INTO v_realizado
      FROM public.movimentos_bancarios m
      JOIN public.contas_bancarias cb ON cb.id = m.conta_bancaria_id
      LEFT JOIN LATERAL (
            SELECT to_jsonb(c) AS j, cs.nome AS categoria
              FROM public.contas_pagar c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
             WHERE m.titulo_tipo = 'PAGAR' AND c.id = m.titulo_id
            UNION ALL
            SELECT to_jsonb(c), cs.nome
              FROM public.contas_receber c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
             WHERE m.titulo_tipo = 'RECEBER' AND c.id = m.titulo_id
      ) tit ON true
     WHERE m.tenant_id = v_tenant
       AND m.data BETWEEN p_inicio AND LEAST(p_fim, v_hoje)
       AND m.origem NOT IN ('TRANSFERENCIA', 'SALDO_INICIAL')
       AND (p_fazenda IS NULL
            OR cb.fazenda_id = p_fazenda
            OR COALESCE(cb.is_global, false)
            OR (cb.unidade_id IS NOT NULL AND cb.unidade_id = (SELECT f.unidade_id FROM public.fazendas f WHERE f.id = p_fazenda))
            OR (cb.fazenda_id IS NULL AND cb.unidade_id IS NULL));

    -- Previsto: títulos em aberto, vencidos ou a vencer até p_fim. Vencido entra na data de hoje, marcado "atrasado".
    SELECT COALESCE(jsonb_agg(
               to_jsonb(c) || jsonb_build_object(
                   'id', c.id, 'titulo_id', c.id, 'date', c.data_vencimento,
                   'ordem', GREATEST(c.data_vencimento, v_hoje), 'atrasado', c.data_vencimento < v_hoje,
                   'amount', c.valor_total, 'type', 'outflow',
                   'category', COALESCE(cs.nome, 'Sem categoria'), 'description', COALESCE(NULLIF(c.descricao, ''), '---'),
                   'status', 'pending', 'entity', 'contas_pagar'
               ) ORDER BY c.data_vencimento, c.created_at), '[]'::jsonb)
      INTO v_pagar
      FROM public.contas_pagar c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
     WHERE c.tenant_id = v_tenant AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)
       AND upper(COALESCE(c.status, '')) = 'PENDENTE' AND c.data_vencimento IS NOT NULL AND c.data_vencimento <= p_fim;

    SELECT COALESCE(jsonb_agg(
               to_jsonb(c) || jsonb_build_object(
                   'id', c.id, 'titulo_id', c.id, 'date', c.data_vencimento,
                   'ordem', GREATEST(c.data_vencimento, v_hoje), 'atrasado', c.data_vencimento < v_hoje,
                   'amount', c.valor_total, 'type', 'inflow',
                   'category', COALESCE(cs.nome, 'Sem categoria'), 'description', COALESCE(NULLIF(c.descricao, ''), '---'),
                   'status', 'pending', 'entity', 'contas_receber'
               ) ORDER BY c.data_vencimento, c.created_at), '[]'::jsonb)
      INTO v_receber
      FROM public.contas_receber c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
     WHERE c.tenant_id = v_tenant AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)
       AND upper(COALESCE(c.status, '')) = 'PENDENTE' AND c.data_vencimento IS NOT NULL AND c.data_vencimento <= p_fim;

    RETURN v_realizado || v_pagar || v_receber;
END $function$;

GRANT EXECUTE ON FUNCTION public.financeiro_fluxo_caixa(date, date, uuid) TO authenticated;
