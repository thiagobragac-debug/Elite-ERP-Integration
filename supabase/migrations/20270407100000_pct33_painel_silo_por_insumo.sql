-- PNL-02: a autonomia do silo passa a ser a do insumo que acaba primeiro.
-- Antes: Σ estoque de todos os insumos de nutrição ÷ Σ consumo (500 t de silagem e 0 kg de núcleo = "60 dias").
-- Agora: por produto, dias_i = estoque_kg_i ÷ consumo_dia_i; dias = menor valor entre os insumos com consumo.
-- Mantém as chaves antigas (estoque_kg, consumo_kg_dia, base_dias, dias, produtos_sem_conversao) e acrescenta
-- `limitante` (nome do insumo que acaba primeiro) e `produtos` (lista ordenada por dias).
-- Parte da definição viva (md5 conferido): falha se a função mudou desde o ensaio.
DO $g$
BEGIN
  IF md5(pg_get_functiondef('public.get_dashboard_silo(uuid,uuid)'::regprocedure)) <> 'a05b8d808e07ea789c97f8613ad9e9be' THEN
    RAISE EXCEPTION 'get_dashboard_silo mudou desde o ensaio do PNL-02: refazer a partir da definição viva';
  END IF;
END
$g$;

CREATE OR REPLACE FUNCTION public.get_dashboard_silo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    v_limitante TEXT;
    v_lista JSONB := '[]'::jsonb;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT COALESCE(SUM(pr.estoque_atual * public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg))
                    FILTER (WHERE public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg) IS NOT NULL), 0),
           COUNT(*) FILTER (WHERE public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg) IS NULL AND COALESCE(pr.estoque_atual, 0) > 0)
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

    -- PNL-02: autonomia por insumo; vale a do que acaba primeiro.
    WITH est AS (
        SELECT pr.id, pr.nome,
               SUM(pr.estoque_atual * public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg)) AS estoque_kg
          FROM public.produtos pr
         WHERE pr.tenant_id = v_auth_tenant
           AND pr.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR pr.fazenda_id = p_fazenda_id)
           AND (pr.is_nutrition_feed = TRUE
                OR (SELECT cs.nome FROM public.categorias_sistema cs WHERE cs.id = pr.categoria_id) = 'Nutrição')
           AND public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg) IS NOT NULL
         GROUP BY pr.id, pr.nome
    ), con AS (
        SELECT c.produto_id, SUM(c.quantidade_consumida) AS total, MIN(c.data_consumo) AS primeiro
          FROM public.custos_animal c
         WHERE c.tenant_id = v_auth_tenant
           AND c.produto_id IS NOT NULL
           AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
           AND c.data_consumo >  v_hoje - 14
           AND c.data_consumo <= v_hoje
         GROUP BY c.produto_id
    ), calc AS (
        SELECT e.id, e.nome, COALESCE(e.estoque_kg, 0) AS estoque_kg,
               k.total / GREATEST(1, LEAST(14, v_hoje - k.primeiro + 1)) AS consumo_dia
          FROM est e JOIN con k ON k.produto_id = e.id
         WHERE k.total > 0
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
                'produto_id', id, 'nome', nome,
                'estoque_kg', ROUND(estoque_kg, 1),
                'consumo_kg_dia', ROUND(consumo_dia, 1),
                'dias', FLOOR(GREATEST(estoque_kg, 0) / consumo_dia)
           ) ORDER BY FLOOR(GREATEST(estoque_kg, 0) / consumo_dia), nome), '[]'::jsonb)
      INTO v_lista
      FROM calc;

    IF jsonb_array_length(v_lista) > 0 THEN
        v_dias := (v_lista->0->>'dias')::numeric;
        v_limitante := v_lista->0->>'nome';
    END IF;

    RETURN jsonb_build_object(
        'estoque_kg',          ROUND(v_estoque_kg, 1),
        'consumo_kg_dia',      ROUND(v_consumo_dia, 1),
        'base_dias',           v_base_dias,
        'dias',                v_dias,
        'limitante',           v_limitante,
        'produtos',            v_lista,
        'produtos_sem_conversao', v_sem_conversao
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_dashboard_silo(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_dashboard_silo(uuid, uuid) TO authenticated;
