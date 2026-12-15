-- PCT-15 · fechamento dos itens adiados:
--  1. VIVO-03 (animal solto vivo): quando o animal sai do lote vivo para "sem lote" (soltura do confinamento), o lote de origem
--     fica gravado em lote_saida_id e o custo dele continua no lote; o resultado mostra "cabecas_soltas".
--  2. resultado_lote: custo fixo por cabeça-dia (parâmetro custoFixoCabDia) e diária operacional do confinamento fechado
--     entram no custo da @ produzida, no custo cabeça-dia e na margem (campos custo_fixo_lote e custo_operacional_confinamento).
--  3. get_dashboard_custeio: usa o mesmo custo fixo e os mesmos custos extras (painel = lote); a margem passa a ser só de
--     animais de engorda (animais_engorda). Mantém a assinatura de 6 argumentos.
--  4. get_dashboard_custo_arroba_produzida(tenant, fazenda, dias=90): custo da @ produzida no período (PNL-01, item 1).
-- Idempotente.

-- ── 1. Animal solto vivo ────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.trg_animais_lote_saida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $fn$
BEGIN
    -- O animal deixa o lote E é baixado na mesma gravação (venda, abate, morte, descarte, extravio).
    IF OLD.lote_id IS NOT NULL AND NEW.lote_id IS NULL
       AND (NEW.baixa_data IS NOT NULL
            OR upper(coalesce(NEW.status, '')) IN ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO')) THEN
        NEW.lote_saida_id := OLD.lote_id;
    -- PCT-15: solto vivo (sem lote novo): o custo até aqui continua sendo do lote de origem.
    ELSIF OLD.lote_id IS NOT NULL AND NEW.lote_id IS NULL AND NEW.lote_saida_id IS NOT DISTINCT FROM OLD.lote_saida_id THEN
        NEW.lote_saida_id := OLD.lote_id;
    END IF;
    RETURN NEW;
END
$fn$;

-- ── 2. Resultado do lote com custos fora dos animais ────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_resultado_lote_json(c public.resultado_lote_calc, p_sem_perdas boolean, p_lote public.lotes)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    WITH ex AS (
        -- custos do lote fora dos animais: custo fixo por cabeça-dia (parâmetro da fazenda) e diária operacional do confinamento já fechado
        SELECT public.fn_pecuaria_parametro(p_lote.tenant_id, 'custoFixoCabDia', 0, 1000, 0) * c.cabeca_dias AS fixo,
               COALESCE((SELECT sum(cf.custo_operacional) FROM public.confinamento cf
                          WHERE cf.tenant_id = p_lote.tenant_id AND cf.lote_id = p_lote.id), 0) AS oper
    )
    SELECT jsonb_build_object(
        'lote_id', p_lote.id,
        'lote_nome', p_lote.nome,
        'status', p_lote.status,
        'cabecas_entraram', c.cabecas_entraram,
        'cabecas_atuais', c.cabecas_atuais,
        'vendidas', c.vendidas,
        'perdas_qtd', c.perdas_qtd,
        'custo_aquisicao', c.custo_aquisicao,
        'custo_nutricao', c.custo_nutricao,
        'custo_sanidade', c.custo_sanidade,
        'custo_outros', c.custo_outros,
        'custo_total_com_perdas', c.custo_total_com_perdas,
        'custo_perdas', c.custo_perdas,
        'custo_vendidos', c.custo_vendidos,
        'receita', c.receita,
        'receita_estimada', c.receita_estimada,
        'arrobas_entrada', c.arrobas_entrada,
        'arrobas_saida', c.arrobas_saida,
        'arrobas_vendidas', c.arrobas_vendidas,
        'arrobas_produzidas', c.arrobas_produzidas,
        'rendimento_saida_pct', c.rendimento_saida_pct,
        'cabeca_dias', c.cabeca_dias,
        -- D-06: os dois números sempre calculados; o principal vem do parâmetro por fazenda (padrão: com perdas).
        'custo_arroba_produzida_com_perdas',
            CASE WHEN c.arrobas_produzidas > 0 THEN round((c.custo_producao_com_perdas + ex.fixo + ex.oper) / c.arrobas_produzidas, 2) END,
        'custo_arroba_produzida_sem_perdas',
            CASE WHEN c.arrobas_produzidas > 0 THEN round((c.custo_producao_sem_perdas + ex.fixo + ex.oper) / c.arrobas_produzidas, 2) END,
        'custo_arroba_produzida',
            CASE WHEN c.arrobas_produzidas > 0
                 THEN round(CASE WHEN p_sem_perdas THEN (c.custo_producao_sem_perdas + ex.fixo + ex.oper) ELSE (c.custo_producao_com_perdas + ex.fixo + ex.oper) END
                            / c.arrobas_produzidas, 2) END,
        'principal_sem_perdas', p_sem_perdas,
        'custo_arroba_vendida', CASE WHEN c.arrobas_vendidas > 0 THEN round(c.custo_vendidos / c.arrobas_vendidas, 2) END,
        'custo_cabeca_dia', CASE WHEN c.cabeca_dias > 0 THEN round((c.custo_producao_com_perdas + ex.fixo + ex.oper) / c.cabeca_dias, 2) END,
        'margem', round(c.receita - c.custo_vendidos - c.custo_perdas - ex.fixo - ex.oper, 2),
        'margem_pct', CASE WHEN c.receita > 0 THEN round((c.receita - c.custo_vendidos - c.custo_perdas - ex.fixo - ex.oper) / c.receita * 100, 1) END,
        'margem_cabeca', CASE WHEN c.vendidas > 0 THEN round((c.receita - c.custo_vendidos - c.custo_perdas - ex.fixo - ex.oper) / c.vendidas, 2) END,
        'margem_arroba', CASE WHEN c.arrobas_vendidas > 0 THEN round((c.receita - c.custo_vendidos - c.custo_perdas - ex.fixo - ex.oper) / c.arrobas_vendidas, 2) END,
        'custo_producao_com_perdas', (c.custo_producao_com_perdas + ex.fixo + ex.oper),
        'custo_producao_sem_perdas', (c.custo_producao_sem_perdas + ex.fixo + ex.oper),
        'custo_fixo_lote', round(ex.fixo, 2),
        'custo_operacional_confinamento', round(ex.oper, 2),
        'cabecas_soltas', (SELECT count(*) FROM public.animais a WHERE a.tenant_id = p_lote.tenant_id AND a.lote_saida_id = p_lote.id AND a.lote_id IS NULL AND a.baixa_data IS NULL AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA')),
        'fechado', false
    )
    FROM ex
$fn$;

-- ── 3. Painel ─────────────────────────────────────────────────────────────────────────────────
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
                OR (upper(coalesce(a.sexo, '')) = 'M' AND a.data_nascimento IS NOT NULL AND a.data_nascimento <= CURRENT_DATE - 365)) AS engorda,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((CURRENT_DATE - a.created_at::date), 0)) AS custo
          FROM public.animais a
          JOIN custo c ON c.animal_id = a.id
          LEFT JOIN public.lotes l ON l.id = a.lote_id
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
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

REVOKE ALL ON FUNCTION public.get_dashboard_custeio(uuid, uuid, numeric, numeric, numeric, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_dashboard_custeio(uuid, uuid, numeric, numeric, numeric, uuid) TO authenticated, service_role;

-- ── 4. Custo da @ produzida no período (janela de dias) ─────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_dashboard_custo_arroba_produzida(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 90)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje  date := (timezone('America/Sao_Paulo', now()))::date;
    v_dias  int  := LEAST(GREATEST(COALESCE(p_dias, 90), 1), 730);
    v_rc    numeric;
    v_fixo  numeric;
    v_res   jsonb;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;
    v_rc   := public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52);
    v_fixo := public.fn_pecuaria_parametro(p_tenant_id, 'custoFixoCabDia', 0, 1000, 0);

    WITH pares AS (
        -- mesmos pares de pesagem do get_dashboard_gmd
        SELECT p.animal_id,
               p.data_pesagem,
               p.peso - LAG(p.peso) OVER w AS ganho,
               (p.data_pesagem - LAG(p.data_pesagem) OVER w) AS dias
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
                               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ), validos AS (
        SELECT * FROM pares
         WHERE dias > 0 AND data_pesagem > v_hoje - v_dias AND data_pesagem <= v_hoje
           AND (ganho / dias::numeric) BETWEEN -5 AND 5
    ), tot AS (
        SELECT sum(ganho) AS ganho_kg, sum(dias) AS animal_dias, count(DISTINCT animal_id) AS animais
          FROM validos
    ), custos AS (
        -- custos do período dos animais com pesagem na janela (a compra do animal não é custo de produção)
        SELECT COALESCE(sum(l.valor), 0) AS valor
          FROM public.vw_custo_animal_lancamentos l
         WHERE l.animal_id IN (SELECT animal_id FROM validos)
           AND l.componente <> 'AQUISICAO'
           AND l.data > v_hoje - v_dias AND l.data <= v_hoje
    )
    SELECT jsonb_build_object(
        'janela_dias', v_dias,
        'animais_com_pesagem', t.animais,
        'animal_dias', COALESCE(t.animal_dias, 0),
        'ganho_kg', round(COALESCE(t.ganho_kg, 0), 1),
        'arrobas_produzidas', round(COALESCE(t.ganho_kg, 0) * v_rc / 100.0 / 15.0, 3),
        'custos_periodo', round(c.valor, 2),
        'custo_fixo_periodo', round(v_fixo * COALESCE(t.animal_dias, 0), 2),
        'custo_arroba_produzida',
            CASE WHEN COALESCE(t.ganho_kg, 0) > 0
                 THEN round((c.valor + v_fixo * COALESCE(t.animal_dias, 0)) / (t.ganho_kg * v_rc / 100.0 / 15.0), 2) END,
        'rendimento_pct', v_rc
    ) INTO v_res
    FROM tot t, custos c;

    RETURN v_res;
END
$function$;

REVOKE ALL ON FUNCTION public.get_dashboard_custo_arroba_produzida(uuid, uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_dashboard_custo_arroba_produzida(uuid, uuid, integer) TO authenticated, service_role;

COMMENT ON FUNCTION public.get_dashboard_custo_arroba_produzida(uuid, uuid, integer) IS
    'PCT-15/PNL-01: custo da @ produzida no período = (custos do período sem a compra + custo fixo × animal-dias) ÷ (ganho de peso × rendimento ÷ 15), com os mesmos pares de pesagem do GMD. Exige financeiro:read.';
