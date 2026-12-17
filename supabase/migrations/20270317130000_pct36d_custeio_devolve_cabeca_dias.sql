-- PCT-36d (MER-12): o simulador "segurar ou vender" passa a mostrar com base em quantos animais E quantos dias.
-- get_dashboard_custeio devolve tambem `cabeca_dias` (soma dos dias que cada animal esta na base do custo/dia);
-- dias medios por animal = cabeca_dias / animais_na_base. Nada mais muda (definicao viva + uma chave).
-- Guarda: a definicao viva precisa ter md5 587a5d2d291ff75959f9b8d9451e0395.
DO $guarda$
BEGIN
    IF md5(pg_get_functiondef('get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid)'::regprocedure)) <> '587a5d2d291ff75959f9b8d9451e0395' THEN
        RAISE EXCEPTION 'get_dashboard_custeio mudou desde o ensaio (md5 diferente): refazer a partir da definicao viva.';
    END IF;
END
$guarda$;

CREATE OR REPLACE FUNCTION public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_preco_arroba numeric DEFAULT NULL::numeric, p_custo_fixo_dia numeric DEFAULT 0, p_lote_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_rend NUMERIC;
    v_fixo NUMERIC;
    v_pfixo NUMERIC;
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
    v_pfixo := public.fn_pecuaria_parametro(v_auth_tenant, 'custoFixoCabDia', 0, 1000, 0);
    v_fixo := GREATEST(COALESCE(p_custo_fixo_dia, 0), v_pfixo, 0);
    v_sem := public.fn_pecuaria_parametro(v_auth_tenant, 'custoArrobaSemPerdas', 0, 1, 0) >= 1;

    WITH custo AS (
        -- Motor único (custo_animais_resumo): aquisição, trato, sanidade, reprodução, estoque, maquinário, frete.
        SELECT r.animal_id, r.total, r.e_perda, r.lote_id
          FROM public.custo_animais_resumo(v_auth_tenant, NULL, p_lote_id, p_fazenda_id) r
    ),
    animal_custo AS (
        SELECT a.id,
               a.lote_id,
               -- PNL-01: margem só de animal de engorda (lote de engorda/corte/terminação/confinamento ou macho com 12+ meses)
               (l.finalidade ILIKE ANY (ARRAY['%engorda%', '%corte%', '%termina%', '%confin%'])
                OR EXISTS (SELECT 1 FROM public.confinamento cf WHERE cf.lote_id = a.lote_id AND cf.tenant_id = v_auth_tenant AND cf.status = 'active')
                OR (upper(coalesce(a.sexo, '')) = 'M' AND a.data_nascimento IS NOT NULL AND a.data_nascimento <= public.fn_hoje() - 365)) AS engorda,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((public.fn_hoje() - a.created_at::date), 0)) AS custo
          FROM public.animais a
          JOIN custo c ON c.animal_id = a.id
          LEFT JOIN public.lotes l ON l.id = a.lote_id
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND public.fn_no_rebanho(a.status)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, engorda, (peso * v_rend / 100.0 / 15.0) AS arrobas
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
               sum(x.arrobas_produzidas) AS ap, sum(x.cabeca_dias) AS cd, count(*) AS n,
               -- custos do lote fora dos animais: custo fixo por cabeça-dia + diária operacional do confinamento (a mesma soma do resultado_lote)
               sum(x.cabeca_dias) * v_pfixo + COALESCE((SELECT sum(cf.custo_operacional) FROM public.confinamento cf
                    WHERE cf.tenant_id = v_auth_tenant AND cf.lote_id = ANY (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)), 0) AS ex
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
                                  ELSE (SELECT (SUM(arrobas * p_preco_arroba - custo) - COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(COUNT(*), 0) FROM base WHERE engorda) END,
        'margem_cabeca_sem_perdas', CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base WHERE engorda) END,
        'custo_frete_lotes', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),
        'custo_maquinario_lotes', COALESCE((SELECT SUM(ap.custo_total) FROM public.frota_apontamentos ap
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        -- PCT-15: custo da @ produzida (D-06: o principal segue o parâmetro custoArrobaSemPerdas, padrão "com perdas").
        'custo_arroba_estoque', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_produzida', (SELECT CASE WHEN ap > 0 THEN round((CASE WHEN v_sem THEN ps ELSE pc END + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_com_perdas', (SELECT CASE WHEN ap > 0 THEN round((pc + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_sem_perdas', (SELECT CASE WHEN ap > 0 THEN round((ps + ex) / ap, 2) END FROM rl),
        'arrobas_produzidas', (SELECT round(ap, 3) FROM rl),
        'cabeca_dias',       (SELECT round(cd, 0) FROM rl),
        'custo_cabeca_dia',  (SELECT CASE WHEN cd > 0 THEN round((pc + ex) / cd, 2) END FROM rl),
        'animais_engorda',   (SELECT COUNT(*) FROM base WHERE engorda),
        'custo_fixo_cab_dia', v_fixo,
        'custos_extra_lotes', (SELECT round(ex, 2) FROM rl),
        'lotes_na_conta',    (SELECT n FROM rl),
        'principal_sem_perdas', v_sem,
        'rendimento_pct',    v_rend,
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$function$;
