-- Dashboard de Bovinocultura — P1: GMD semanal por animal e autonomia do silo com consumo real.
--
-- 1) get_herd_weekly_performance
--    Antes: comparava a MÉDIA DE PESO de quem foi pesado em cada semana com a da semana
--    anterior (animais diferentes a cada semana => o "GMD" media quem foi pesado, não o
--    ganho), não filtrava pesagens/animais excluídos, mascarava valores > 2 com 0 e o
--    rótulo era "Semana MM/DD" (formato americano).
--    Agora: para cada semana (encerrada em dd/mm), média dos GMDs INDIVIDUAIS das pesagens
--    daquela semana contra a pesagem anterior do MESMO animal. Ignora excluídos e GMDs
--    fora de [-5, 5] kg/dia (erro de digitação). Semana sem pesagem => value NULL (lacuna).
--    Mesma assinatura (CREATE OR REPLACE); só o dashboard usa.
--
-- 2) get_dashboard_silo (nova)
--    Antes: dias = estoque ÷ (animais × 10 kg fixos), somando unidades diferentes sem
--    converter. Agora: estoque convertido p/ kg (fn_fator_kg) ÷ consumo médio REGISTRADO
--    dos últimos 14 dias (custos_animal.quantidade_consumida, kg). Sem consumo registrado
--    => dias NULL (a tela diz "sem consumo registrado" em vez de inventar).
--
-- Rodar em C:\Saas:
--   npx supabase db query --linked -f supabase/migrations/20261206180000_dashboard_bovinocultura_gmd_coorte_e_silo.sql
-- (NÃO usar `supabase db push`.) Rollback do item 1: reexecutar a definição de
-- get_herd_weekly_performance em 20260905120000_pecuaria_critical_audit_fixes.sql.

CREATE OR REPLACE FUNCTION public.get_herd_weekly_performance(
    p_tenant_id UUID,
    p_fazenda_id UUID DEFAULT NULL,
    p_days INT DEFAULT 30
)
RETURNS JSON
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_semanas INT;
    v_result JSON;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    v_semanas := CASE WHEN p_days >= 90 THEN 12 ELSE 6 END;

    WITH pares AS (
        SELECT p.animal_id,
               p.data_pesagem,
               (p.peso - LAG(p.peso) OVER w)
                 / NULLIF((p.data_pesagem - LAG(p.data_pesagem) OVER w), 0)::NUMERIC AS gmd
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
         WHERE p.tenant_id = v_auth_tenant
           AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    validos AS (
        SELECT animal_id, data_pesagem, gmd FROM pares
         WHERE gmd IS NOT NULL AND gmd BETWEEN -5 AND 5
    ),
    semanas AS (
        SELECT i, (v_hoje - 7 * (v_semanas - 1 - i)) AS fim
          FROM generate_series(0, v_semanas - 1) AS i
    )
    SELECT COALESCE(json_agg(q.item ORDER BY q.i), '[]'::json) INTO v_result
      FROM (
        SELECT s.i,
               json_build_object(
                   'label',   to_char(s.fim, 'DD/MM'),
                   'value',   ROUND(AVG(v.gmd)::NUMERIC, 3),
                   'animais', COUNT(DISTINCT v.animal_id)
               ) AS item
          FROM semanas s
          LEFT JOIN validos v
            ON v.data_pesagem >  s.fim - 7
           AND v.data_pesagem <= s.fim
         GROUP BY s.i, s.fim
      ) q;

    RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_dashboard_silo(p_tenant_id UUID, p_fazenda_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_estoque_kg NUMERIC := 0;
    v_sem_conversao INT := 0;
    v_consumo_total NUMERIC := 0;
    v_primeiro DATE;
    v_base_dias INT := 0;
    v_consumo_dia NUMERIC := 0;
    v_dias NUMERIC;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT COALESCE(SUM(pr.estoque_atual * public.fn_fator_kg(pr.unidade_medida))
                    FILTER (WHERE public.fn_fator_kg(pr.unidade_medida) IS NOT NULL), 0),
           COUNT(*) FILTER (WHERE public.fn_fator_kg(pr.unidade_medida) IS NULL AND COALESCE(pr.estoque_atual, 0) > 0)
      INTO v_estoque_kg, v_sem_conversao
      FROM public.produtos pr
     WHERE pr.tenant_id = v_auth_tenant
       AND pr.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR pr.fazenda_id = p_fazenda_id)
       AND (pr.is_nutrition_feed = TRUE
            OR (SELECT cs.nome FROM public.categorias_sistema cs WHERE cs.id = pr.categoria_id) = 'Nutrição');

    SELECT COALESCE(SUM(c.quantidade_consumida), 0), MIN(c.data_consumo)
      INTO v_consumo_total, v_primeiro
      FROM public.custos_animal c
     WHERE c.tenant_id = v_auth_tenant
       AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
       AND c.data_consumo >  v_hoje - 14
       AND c.data_consumo <= v_hoje;

    IF v_primeiro IS NOT NULL AND v_consumo_total > 0 THEN
        -- Janela efetiva: quem começou a lançar há 3 dias não pode ter o consumo diluído em 14.
        v_base_dias := GREATEST(1, LEAST(14, v_hoje - v_primeiro + 1));
        v_consumo_dia := v_consumo_total / v_base_dias;
    END IF;

    v_dias := CASE WHEN v_consumo_dia > 0 AND v_estoque_kg > 0
                   THEN FLOOR(v_estoque_kg / v_consumo_dia) END;

    RETURN jsonb_build_object(
        'estoque_kg',          ROUND(v_estoque_kg, 1),
        'consumo_kg_dia',      ROUND(v_consumo_dia, 1),
        'base_dias',           v_base_dias,
        'dias',                v_dias,
        'produtos_sem_conversao', v_sem_conversao
    );
END;
$$;

REVOKE ALL ON FUNCTION public.get_herd_weekly_performance(uuid, uuid, int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_herd_weekly_performance(uuid, uuid, int) TO authenticated;
REVOKE ALL ON FUNCTION public.get_dashboard_silo(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_dashboard_silo(uuid, uuid) TO authenticated;
