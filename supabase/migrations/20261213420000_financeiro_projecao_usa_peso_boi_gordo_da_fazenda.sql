-- A projeção de vendas usava fazendas.peso_meta_abate (500 fixo, coluna sem tela) como meta; o app configura
-- o peso do boi gordo em Configurações (fazendas.configuracoes.pecuaria.pesoBoiGordo). Agora a meta do lote vem:
-- peso-alvo do lote > peso do boi gordo configurado > peso_meta_abate > 500.
CREATE OR REPLACE FUNCTION public.financeiro_projecao_vendas(p_fazenda_id uuid DEFAULT NULL)
RETURNS TABLE (lote_id uuid, lote_nome text, fazenda_id uuid, data_prevista date, cabecas bigint, peso_atual_medio numeric,
               peso_projetado numeric, arrobas numeric, preco_arroba numeric, valor_previsto numeric,
               gmd_usado numeric, gmd_do_lote boolean, data_do_lote boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH base AS (
        SELECT l.id, l.nome, l.fazenda_id AS faz, l.data_fim_prevista,
               count(a.id) cab, avg(a.peso_atual) pm,
               COALESCE(l.gmd_alvo, 0.8) gmd, (l.gmd_alvo IS NOT NULL) gmd_lote,
               COALESCE(l.peso_alvo, NULLIF(f.configuracoes->'pecuaria'->>'pesoBoiGordo', '')::numeric, f.peso_meta_abate, 500) meta,
               COALESCE(f.rendimento_carcaca, 52) rend, f.valor_arroba_venda preco
          FROM public.lotes l
          JOIN public.fazendas f ON f.id = l.fazenda_id
          JOIN public.animais a ON a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO' AND COALESCE(a.peso_atual, 0) > 0
         WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
           AND (COALESCE(l.finalidade, '') ILIKE '%corte%' OR COALESCE(l.finalidade, '') ILIKE '%engorda%')
         GROUP BY l.id, l.nome, l.fazenda_id, l.data_fim_prevista, l.gmd_alvo, l.peso_alvo, f.configuracoes, f.peso_meta_abate, f.rendimento_carcaca, f.valor_arroba_venda
    ), calc AS (
        SELECT b.*, COALESCE(b.data_fim_prevista,
                             v_hoje + least(540, greatest(0, ceil((b.meta - b.pm) / NULLIF(b.gmd, 0))))::int) AS dt
          FROM base b
    )
    SELECT c.id, c.nome, c.faz, greatest(c.dt, v_hoje), c.cab, round(c.pm, 1),
           round(least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))), 1),
           round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15, 1),
           c.preco,
           CASE WHEN c.preco IS NOT NULL THEN round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15 * c.preco, 2) END,
           c.gmd, c.gmd_lote, (c.data_fim_prevista IS NOT NULL)
      FROM calc c ORDER BY 4;
END $$;

GRANT EXECUTE ON FUNCTION public.financeiro_projecao_vendas(uuid) TO authenticated;
NOTIFY pgrst, 'reload schema';
