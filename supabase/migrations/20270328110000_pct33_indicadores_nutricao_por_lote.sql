-- PCT-33 (Nutrição P2) — NUT-10: diária por cabeça e custo da @ produzida, por lote.
--   custo_nutricao = Σ valor do trato no período · animal_dias = Σ (animal × dia com trato)
--   diária = custo ÷ animal_dias · @ produzida/dia = GMD × rendimento ÷ 15 (rendimento: fazenda, padrão 52%)
--   custo da @ produzida = diária ÷ @ produzida/dia (nulo se o GMD for zero ou negativo)
-- Função nova (nada a comparar com a viva). Só leitura; mesma regra de acesso da get_tratos_resumo.
CREATE OR REPLACE FUNCTION public.get_nutricao_indicadores_lote(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_rend   numeric;
    v_ini    date;
    v_fim    date := (timezone('America/Sao_Paulo', now()))::date;
    v_lotes  jsonb;
    v_custo  numeric;
    v_ad     numeric;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a nutrição.' USING ERRCODE = '42501';
    END IF;
    p_dias := LEAST(GREATEST(COALESCE(p_dias, 30), 1), 365);
    v_ini := v_fim - (p_dias - 1);

    SELECT COALESCE(LEAST(GREATEST(NULLIF(f.configuracoes->'pecuaria'->>'rendimentoCarcaca', '')::numeric, 40), 65), 52)
      INTO v_rend
      FROM (SELECT configuracoes FROM public.fazendas
             WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR id = p_fazenda_id)
             ORDER BY created_at, id LIMIT 1) f;
    v_rend := COALESCE(v_rend, 52);

    WITH base AS (
        SELECT n.lote_id,
               sum(n.valor_total_consumido) AS custo,
               count(DISTINCT (n.animal_id, n.data_consumo)) AS animal_dias
          FROM public.nutricao_animais n
         WHERE n.tenant_id = p_tenant_id AND n.lote_id IS NOT NULL
           AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
           AND n.data_consumo BETWEEN v_ini AND v_fim
         GROUP BY n.lote_id
    ), gmd AS (
        SELECT g.lote_id, g.gmd FROM public.calculate_lotes_gmd(p_tenant_id, (SELECT array_agg(lote_id) FROM base)) g
    ), calc AS (
        SELECT b.lote_id, l.nome, b.custo, b.animal_dias,
               round(b.custo / NULLIF(b.animal_dias, 0), 4) AS diaria,
               g.gmd,
               CASE WHEN g.gmd > 0 THEN round(g.gmd * v_rend / 100 / 15, 6) END AS arrobas_dia
          FROM base b
          JOIN public.lotes l ON l.id = b.lote_id
          LEFT JOIN gmd g ON g.lote_id = b.lote_id
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'lote_id', c.lote_id, 'nome', c.nome,
               'custo_nutricao', round(c.custo, 2), 'animal_dias', c.animal_dias, 'diaria', c.diaria,
               'gmd', c.gmd, 'arrobas_produzidas_dia', c.arrobas_dia,
               'custo_arroba_produzida', CASE WHEN c.arrobas_dia > 0 THEN round(c.diaria / c.arrobas_dia, 2) END)
               ORDER BY c.nome), '[]'::jsonb),
           COALESCE(sum(c.custo), 0), COALESCE(sum(c.animal_dias), 0)
      INTO v_lotes, v_custo, v_ad
      FROM calc c;

    RETURN jsonb_build_object(
        'dias', p_dias, 'data_ini', v_ini, 'data_fim', v_fim, 'rendimento_pct', v_rend,
        'lotes', v_lotes,
        'diaria_media', CASE WHEN v_ad > 0 THEN round(v_custo / v_ad, 4) END,
        'custo_total', round(v_custo, 2), 'animal_dias', v_ad);
END;
$function$;

REVOKE ALL ON FUNCTION public.get_nutricao_indicadores_lote(uuid, uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_nutricao_indicadores_lote(uuid, uuid, integer) TO authenticated, service_role;
