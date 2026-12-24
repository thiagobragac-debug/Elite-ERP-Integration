-- LOTE 7 / V-11: animal sem valor de compra vendido aparecia com margem cheia, sem aviso.
--   * margem_romaneio devolve quantos dos vendidos estão sem custo de origem (compra; ou formação, no nascido).
--   * vendas_sem_custo_origem conta o mesmo no período do DRE. No DRE o nascido na fazenda não conta: o gasto para
--     criá-lo já entrou nas despesas do período em que aconteceu.
SET LOCAL lock_timeout = '8s';

do $guarda$
begin
  if md5(pg_get_functiondef('public.margem_romaneio(uuid)'::regprocedure)) <> '300d117b4ef4352005499aac6a9d73d0' then
    raise exception 'margem_romaneio mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.margem_romaneio(p_romaneio uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    r           public.romaneios%ROWTYPE;
    v_receita   numeric;
    v_total     int := 0;
    v_sem       int := 0;
    v_vend      int := 0;
    v_sem_orig  int := 0;
    v_aquis     numeric := 0;
    v_nut       numeric := 0;
    v_san       numeric := 0;
    v_maq       numeric := 0;
    v_outros    numeric := 0;
    v_custo     numeric := 0;
    v_perdas    numeric := 0;
    v_ids       uuid[];
    v_lotes     jsonb;
BEGIN
    -- Custo e margem são dado financeiro (PCT-04).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o resultado da venda.' USING ERRCODE = '42501';
    END IF;

    SELECT * INTO r FROM public.romaneios WHERE id = p_romaneio;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    v_receita := COALESCE(r.valor_liquido, r.valor_bruto, r.valor_estimado, 0);

    SELECT array_agg(ra.animal_id) INTO v_ids
      FROM public.romaneios_animais ra
      JOIN public.animais a ON a.id = ra.animal_id AND a.tenant_id = r.tenant_id
     WHERE ra.romaneio_id = p_romaneio;

    -- Motor único: o custo do animal é o mesmo do painel, do dossiê e do Financeiro, antes e depois de concluir.
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE NOT c.e_perda AND c.total <= 0),
           COALESCE(SUM(c.aquisicao), 0),
           COALESCE(SUM(c.nutricao), 0),
           COALESCE(SUM(c.sanidade), 0),
           COALESCE(SUM(c.maquinario + c.frete), 0),
           COALESCE(SUM(c.estoque + c.despesas + c.reproducao), 0),
           COALESCE(SUM(c.total), 0),
           COALESCE(SUM(c.total) FILTER (WHERE c.e_perda), 0)
      INTO v_total, v_sem, v_aquis, v_nut, v_san, v_maq, v_outros, v_custo, v_perdas
      FROM public.custo_animais_resumo(r.tenant_id, COALESCE(v_ids, ARRAY[]::uuid[])) c;

    -- V-11: vendidos sem custo de origem (a margem deles está superestimada)
    SELECT count(*),
           count(*) FILTER (WHERE COALESCE(a.valor_compra, 0) <= 0
                              AND NOT (lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                                       AND public.fn_pecuaria_parametro(r.tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) > 0))
      INTO v_vend, v_sem_orig
      FROM public.animais a
     WHERE a.id = ANY (COALESCE(v_ids, ARRAY[]::uuid[])) AND a.tenant_id = r.tenant_id
       AND upper(coalesce(a.status, '')) NOT IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO');

    -- PCT-15: o resultado do(s) lote(s) de onde os animais saíram (a mesma conta do detalhe do lote e do Financeiro).
    SELECT jsonb_agg(jsonb_build_object(
               'lote_id', x.lid, 'lote_nome', rl->>'lote_nome',
               'custo_arroba_produzida', rl->'custo_arroba_produzida', 'custo_cabeca_dia', rl->'custo_cabeca_dia',
               'margem', rl->'margem', 'margem_arroba', rl->'margem_arroba', 'fechado', rl->'fechado'))
      INTO v_lotes
      FROM (SELECT DISTINCT c.lote_id AS lid
              FROM public.custo_animais_resumo(r.tenant_id, COALESCE(v_ids, ARRAY[]::uuid[])) c
             WHERE c.lote_id IS NOT NULL) x
     CROSS JOIN LATERAL (SELECT public.resultado_lote(x.lid) AS rl) y;

    RETURN jsonb_build_object(
        'lotes', COALESCE(v_lotes, '[]'::jsonb),
        'receita', v_receita,
        'custo_aquisicao', round(v_aquis, 2),
        'margem', v_receita - v_aquis,
        'margem_pct', CASE WHEN v_receita > 0 THEN round((v_receita - v_aquis) / v_receita * 100, 1) END,
        'custo_sanidade', round(v_san, 2),
        'custo_nutricao', round(v_nut, 2),
        'custo_maquinario', round(v_maq, 2),
        'custo_outros', round(v_outros, 2),
        'custo_perdas', round(v_perdas, 2),
        'custo_total', round(v_custo, 2),
        'margem_completa', round(v_receita - v_custo, 2),
        'margem_completa_pct', CASE WHEN v_receita > 0
              THEN round((v_receita - v_custo) / v_receita * 100, 1) END,
        'animais', v_total,
        'animais_sem_custo', v_sem,
        'animais_vendidos', v_vend,
        'animais_sem_origem', v_sem_orig
    );
END
$function$;

CREATE OR REPLACE FUNCTION public.vendas_sem_custo_origem(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_tenant_efetivo();
    j   jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    -- mesmo recorte de venda do financeiro_dre (data do acerto; sem acerto, a da saída)
    SELECT jsonb_build_object(
             'vendidos', count(*),
             'sem_custo', count(*) FILTER (WHERE COALESCE(a.valor_compra, 0) <= 0
                            AND lower(coalesce(a.origem, '')) NOT IN ('nascido', 'nascimento', 'nascimento na fazenda')))
      INTO j
      FROM public.animais a
      LEFT JOIN public.romaneios r ON r.id = a.romaneio_id AND r.acerto_em IS NOT NULL
     WHERE a.tenant_id = v_t AND a.deleted_at IS NULL AND (p_fazenda IS NULL OR a.fazenda_id = p_fazenda)
       AND upper(COALESCE(a.status, '')) IN ('VENDIDO', 'ABATIDO')
       AND COALESCE(r.acerto_data, a.baixa_data) BETWEEN p_inicio AND p_fim;
    RETURN j;
END
$function$;
REVOKE ALL ON FUNCTION public.vendas_sem_custo_origem(date, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.vendas_sem_custo_origem(date, date, uuid) TO authenticated, service_role;
