-- PCT-15 · O mesmo número em todo lugar (INT-08 = PNL-01, parte de INT-07): painel e margem do romaneio leem o resultado do lote.
-- Partido da definição VIVA no banco (14/12/2026; inclui a guarda de fazenda do PCT-05).
--  · get_dashboard_custeio — acrescenta custo_arroba_produzida (principal + com/sem perdas, D-06), custo_cabeca_dia,
--    arrobas_produzidas e custo_arroba_estoque (o antigo "custo/@", agora com nome honesto); aceita p_lote_id.
--    Mantém todas as chaves anteriores. A assinatura muda (p_lote_id no fim): a antiga é removida para não gerar
--    ambiguidade nas chamadas por nome.
--  · margem_romaneio — acrescenta "lotes": resultado do lote de origem (custo da @ produzida, cabeça-dia, margem).
-- Fora do pacote (adiado): custo fixo por cabeça/dia no painel, margem só de animais de engorda e janela de 90 dias (PNL-01).
-- Idempotente.

DROP FUNCTION IF EXISTS public.get_dashboard_custeio(uuid, uuid, numeric, numeric, numeric);

CREATE FUNCTION public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_preco_arroba numeric DEFAULT NULL::numeric, p_custo_fixo_dia numeric DEFAULT 0, p_lote_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_rend NUMERIC;
    v_fixo NUMERIC;
    v_sem BOOLEAN;
    v_result JSONB;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Custo e margem são dado financeiro: sem a permissão, nada é calculado nem devolvido.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    v_rend := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_fixo := GREATEST(COALESCE(p_custo_fixo_dia, 0), 0);
    v_sem := public.fn_pecuaria_parametro(v_auth_tenant, 'custoArrobaSemPerdas', 0, 1, 0) >= 1;

    WITH custo AS (
        -- Motor único (custo_animais_resumo): aquisição, trato, sanidade, reprodução, estoque, maquinário, frete.
        SELECT r.animal_id, r.total, r.e_perda, r.lote_id
          FROM public.custo_animais_resumo(v_auth_tenant, NULL, p_lote_id, p_fazenda_id) r
    ),
    animal_custo AS (
        SELECT a.id,
               a.lote_id,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((CURRENT_DATE - a.created_at::date), 0)) AS custo
          FROM public.animais a
          JOIN custo c ON c.animal_id = a.id
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, (peso * v_rend / 100.0 / 15.0) AS arrobas
          FROM animal_custo
         WHERE peso > 0 AND custo > 0
    ),
    perdas AS (
        -- Animal morto, descartado ou extraviado de um lote que ainda tem animal vivo: o custo dele é do lote.
        SELECT c.animal_id, c.total
          FROM custo c
         WHERE c.e_perda AND c.lote_id IS NOT NULL
           AND c.lote_id IN (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)
    ),
    rl AS (
        -- PCT-15 (INT-08): custo da @ PRODUZIDA e custo cabeça-dia, pela mesma conta do resultado_lote() dos lotes com
        -- animal vivo (custo sem a aquisição ÷ @ ganhas). Não depende do p_rendimento_pct: vale o parâmetro da fazenda.
        SELECT sum(x.custo_producao_com_perdas) AS pc, sum(x.custo_producao_sem_perdas) AS ps,
               sum(x.arrobas_produzidas) AS ap, sum(x.cabeca_dias) AS cd, count(*) AS n
          FROM public.fn_resultado_lotes_calc(v_auth_tenant,
                   (SELECT array_agg(DISTINCT ac.lote_id) FROM animal_custo ac WHERE ac.lote_id IS NOT NULL),
                   p_fazenda_id) x
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM base), 0),
        'custo_perdas',      COALESCE((SELECT SUM(total) FROM perdas), 0),
        'animais_perdas',    (SELECT COUNT(*) FROM perdas),
        'custo_total_com_perdas', COALESCE((SELECT SUM(custo) FROM base), 0) + COALESCE((SELECT SUM(total) FROM perdas), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM base), 0),
        -- D-06: os dois números sempre calculados; o principal (padrão "com perdas") é custo_arroba.
        'custo_arroba',      (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_com_perdas', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_sem_perdas', (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM base),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT (SUM(arrobas * p_preco_arroba - custo) - COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(COUNT(*), 0) FROM base) END,
        'margem_cabeca_sem_perdas', CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base) END,
        'custo_frete_lotes', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),
        'custo_maquinario_lotes', COALESCE((SELECT SUM(ap.custo_total) FROM public.frota_apontamentos ap
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        -- PCT-15: custo da @ produzida (D-06: o principal segue o parâmetro custoArrobaSemPerdas, padrão "com perdas").
        'custo_arroba_estoque', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_produzida', (SELECT CASE WHEN ap > 0 THEN round(CASE WHEN v_sem THEN ps ELSE pc END / ap, 2) END FROM rl),
        'custo_arroba_produzida_com_perdas', (SELECT CASE WHEN ap > 0 THEN round(pc / ap, 2) END FROM rl),
        'custo_arroba_produzida_sem_perdas', (SELECT CASE WHEN ap > 0 THEN round(ps / ap, 2) END FROM rl),
        'arrobas_produzidas', (SELECT round(ap, 3) FROM rl),
        'custo_cabeca_dia',  (SELECT CASE WHEN cd > 0 THEN round(pc / cd, 2) END FROM rl),
        'lotes_na_conta',    (SELECT n FROM rl),
        'principal_sem_perdas', v_sem,
        'rendimento_pct',    v_rend,
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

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
        'animais_sem_custo', v_sem
    );
END
$function$;

REVOKE ALL ON FUNCTION public.get_dashboard_custeio(uuid, uuid, numeric, numeric, numeric, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_dashboard_custeio(uuid, uuid, numeric, numeric, numeric, uuid) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.margem_romaneio(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.margem_romaneio(uuid) TO authenticated, service_role;
