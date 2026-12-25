-- Custeio mais leve: mesmos valores, metade do trabalho.
-- 1. O motor de custo por animal (custo_animais_resumo) rodava duas vezes por pedido: no custeio e dentro do
--    resultado dos lotes. Agora roda uma vez e as linhas são reaproveitadas.
-- 2. O rendimento de carcaça era lido animal por animal; agora é lido uma vez por fazenda.
-- 3. Depois de alguns pedidos na mesma conexão, o banco trocava o plano do motor por um genérico, que relia todos os
--    animais da empresa para cada animal (508 animais: de 0,16 s para 2,7 s; cresce com o quadrado do rebanho).
--    Agora o plano é sempre montado para a empresa pedida.
-- Nenhuma fórmula mudou. Cenário: supabase/tests/cenario_custeio_mais_leve.sql

DO $g$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid)'::regprocedure) <> 'cec91d437dff12f472556fe5415d69e0'
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.fn_resultado_lotes_calc(uuid,uuid[],uuid)'::regprocedure) <> '2fc7f37294db83d8d795ef3067369e41' THEN
    RAISE EXCEPTION 'As funções do custeio mudaram depois que esta mudança foi escrita: refazer a partir do texto atual.';
  END IF;
END $g$;

CREATE TYPE public.custo_animal_linha AS (
    animal_id uuid, aquisicao numeric, nutricao numeric, sanidade numeric, reproducao numeric, estoque numeric,
    maquinario numeric, frete numeric, despesas numeric, total numeric, status text, lote_id uuid, e_perda boolean
);

CREATE OR REPLACE FUNCTION public.fn_resultado_lotes_das_linhas(p_tenant uuid, p_lote_ids uuid[], p_linhas public.custo_animal_linha[])
 RETURNS SETOF resultado_lote_calc
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_rc_org numeric := public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52);
BEGIN
    -- BOV-A-02: rendimento da fazenda do lote (senão o da organização, senão 52). Entrada = rendimento - 4
    -- (DIFERENCA_RENDIMENTO_ENTRADA_PP em src/utils/zootecnia.ts).

    RETURN QUERY
    WITH base AS (
        -- Motor único: uma linha por animal (lote = COALESCE(lote_id, lote_saida_id)), com o custo por componente.
        SELECT r.animal_id, r.lote_id AS lid, r.aquisicao, r.nutricao, r.sanidade,
               r.reproducao + r.estoque + r.maquinario + r.frete + r.despesas AS outros,
               r.total, r.e_perda,
               upper(coalesce(r.status, '')) AS st,
               a.peso_inicial, a.peso_atual, a.valor_venda, a.romaneio_id,
               a.lote_id AS lote_atual, rx.acerto_em,
               COALESCE(fz.rc, v_rc_org) AS rc
          FROM unnest(p_linhas) r
          JOIN public.animais a ON a.id = r.animal_id
          LEFT JOIN public.romaneios rx ON rx.id = a.romaneio_id
          LEFT JOIN public.lotes lt ON lt.id = r.lote_id
          LEFT JOIN (SELECT f.id, public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52, f.id) AS rc
                       FROM public.fazendas f WHERE f.tenant_id = p_tenant) fz ON fz.id = lt.fazenda_id
         WHERE r.lote_id = ANY (p_lote_ids) AND a.status IS DISTINCT FROM 'A_CHEGAR'
    ), rom AS (
        -- Carcaça real do acerto, para ratear entre os animais do romaneio pelo peso de embarque.
        SELECT ro.id AS rid, ro.peso_carcaca_kg AS carcaca,
               sum(ra.peso_embarque) FILTER (WHERE ra.peso_embarque > 0) AS peso_emb,
               count(*) AS n
          FROM public.romaneios ro
          JOIN public.romaneios_animais ra ON ra.romaneio_id = ro.id
         WHERE ro.tenant_id = p_tenant
           AND ro.id IN (SELECT romaneio_id FROM base WHERE romaneio_id IS NOT NULL)
         GROUP BY ro.id, ro.peso_carcaca_kg
    ), arr AS (
        SELECT b.lid,
               -- só animais com peso de entrada medem produção (sem ele, a @ de saída inteira viraria "produzida")
               sum(b.peso_inicial * (b.rc - 4) / 100.0 / 15.0)
                   FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS a_ent,
               sum(CASE
                       WHEN b.st IN ('VENDIDO', 'ABATIDO') THEN
                           CASE WHEN COALESCE(rm.carcaca, 0) > 0
                                THEN rm.carcaca / 15.0 * CASE WHEN COALESCE(rm.peso_emb, 0) > 0 AND COALESCE(ra.peso_embarque, 0) > 0
                                                              THEN ra.peso_embarque / rm.peso_emb
                                                              ELSE 1.0 / NULLIF(rm.n, 0) END
                                ELSE COALESCE(NULLIF(ra.peso_embarque, 0), NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * b.rc / 100.0 / 15.0
                           END
                       ELSE COALESCE(NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * b.rc / 100.0 / 15.0
                   END) FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS a_sai,
               sum(CASE
                       WHEN COALESCE(rm.carcaca, 0) > 0
                            THEN rm.carcaca / 15.0 * CASE WHEN COALESCE(rm.peso_emb, 0) > 0 AND COALESCE(ra.peso_embarque, 0) > 0
                                                          THEN ra.peso_embarque / rm.peso_emb
                                                          ELSE 1.0 / NULLIF(rm.n, 0) END
                       ELSE COALESCE(NULLIF(ra.peso_embarque, 0), NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * b.rc / 100.0 / 15.0
                   END) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO')) AS a_vend
          FROM base b
          LEFT JOIN public.romaneios_animais ra ON ra.animal_id = b.animal_id AND ra.romaneio_id = b.romaneio_id
          LEFT JOIN rom rm ON rm.rid = b.romaneio_id
         GROUP BY b.lid
    ), est AS (
        SELECT e.lote_id AS lid, sum(GREATEST(e.fim - e.ini, 0))::numeric AS dias
          FROM public.vw_frota_estadias_lote e
         WHERE e.tenant_id = p_tenant AND e.lote_id = ANY (p_lote_ids)
         GROUP BY e.lote_id
    ), soma AS (
        SELECT b.lid,
               max(b.rc) AS rc,
               count(*)::int AS entraram,
               count(*) FILTER (WHERE b.lote_atual = b.lid AND b.st IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'))::int AS atuais,
               count(*) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO'))::int AS vendidas,
               count(*) FILTER (WHERE b.e_perda)::int AS perdas,
               sum(b.aquisicao) AS aq, sum(b.nutricao) AS nu, sum(b.sanidade) AS sa, sum(b.outros) AS ou,
               sum(b.total) AS tot,
               sum(b.total) FILTER (WHERE b.e_perda) AS perd,
               sum(b.total) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO') AND NOT b.e_perda) AS vend,
               sum(b.valor_venda) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO')) AS rec,
               bool_or(b.st IN ('VENDIDO', 'ABATIDO') AND b.acerto_em IS NULL) AS rec_est,
               sum(b.total - b.aquisicao) AS prod_all,
               sum(b.total - b.aquisicao) FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS prod_ok
          FROM base b
         GROUP BY b.lid
    )
    SELECT s.lid, s.entraram, s.atuais, s.vendidas, s.perdas,
           round(COALESCE(s.aq, 0), 2), round(COALESCE(s.nu, 0), 2), round(COALESCE(s.sa, 0), 2), round(COALESCE(s.ou, 0), 2),
           round(COALESCE(s.tot, 0), 2), round(COALESCE(s.perd, 0), 2), round(COALESCE(s.vend, 0), 2),
           round(COALESCE(s.rec, 0), 2), COALESCE(s.rec_est, false),
           round(COALESCE(ar.a_ent, 0), 3), round(COALESCE(ar.a_sai, 0), 3), round(COALESCE(ar.a_vend, 0), 3),
           round(COALESCE(ar.a_sai, 0) - COALESCE(ar.a_ent, 0), 3),
           -- numerador do custo da @ produzida: custo sem a aquisição. Com perdas: o custo dos que morreram também entra.
           round(COALESCE(s.prod_all, 0), 2),
           round(COALESCE(s.prod_ok, 0), 2),
           COALESCE(es.dias, 0),
           s.rc
      FROM soma s
      LEFT JOIN arr ar ON ar.lid = s.lid
      LEFT JOIN est es ON es.lid = s.lid;
END
$function$;

-- Uso interno: quem chama já conferiu a organização e a permissão de ver custos.
REVOKE ALL ON FUNCTION public.fn_resultado_lotes_das_linhas(uuid, uuid[], public.custo_animal_linha[]) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.fn_resultado_lotes_calc(p_tenant uuid, p_lote_ids uuid[], p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS SETOF resultado_lote_calc
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    -- A conta fica em fn_resultado_lotes_das_linhas; aqui só se roda o motor de custo.
    RETURN QUERY
    SELECT x.* FROM public.fn_resultado_lotes_das_linhas(p_tenant, p_lote_ids,
        (SELECT array_agg(r::public.custo_animal_linha) FROM public.custo_animais_resumo(p_tenant, NULL, NULL, p_fazenda) r
          WHERE r.lote_id = ANY (p_lote_ids))) x;
END
$function$;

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
    v_linhas public.custo_animal_linha[];
    v_rc_org NUMERIC;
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

    v_rc_org := public.fn_pecuaria_parametro(v_auth_tenant, 'rendimentoCarcaca', 40, 65, 52);

    -- Motor único (custo_animais_resumo): aquisição, trato, sanidade, reprodução, estoque, maquinário, frete.
    -- Roda uma vez só; o custeio e o resultado dos lotes usam as mesmas linhas.
    SELECT array_agg(r::public.custo_animal_linha) INTO v_linhas
      FROM public.custo_animais_resumo(v_auth_tenant, NULL, p_lote_id, p_fazenda_id) r;

    WITH custo AS (
        SELECT r.animal_id, r.total, r.e_perda, r.lote_id FROM unnest(v_linhas) r
    ),
    animal_custo AS (
        SELECT a.id,
               a.lote_id,
               -- BOV-A-02: rendimento da fazenda do animal (senão o da organização, senão 52)
               COALESCE(fz.rc, v_rc_org) AS rc,
               -- PNL-01: margem só de animal de engorda (lote de engorda/corte/terminação/confinamento ou macho com 12+ meses)
               COALESCE(l.finalidade ILIKE ANY (ARRAY['%engorda%', '%corte%', '%termina%', '%confin%'])
                OR EXISTS (SELECT 1 FROM public.confinamento cf WHERE cf.lote_id = a.lote_id AND cf.tenant_id = v_auth_tenant AND cf.status = 'active')
                OR (upper(coalesce(a.sexo, '')) = 'M' AND a.data_nascimento IS NOT NULL AND a.data_nascimento <= public.fn_hoje() - 365), false) AS engorda,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((public.fn_hoje() - COALESCE(a.data_entrada, a.data_nascimento, a.created_at::date)), 0)) AS custo
          FROM public.animais a
          JOIN custo c ON c.animal_id = a.id
          LEFT JOIN public.lotes l ON l.id = a.lote_id
          LEFT JOIN (SELECT f.id, public.fn_pecuaria_parametro(v_auth_tenant, 'rendimentoCarcaca', 40, 65, 52, f.id) AS rc
                       FROM public.fazendas f WHERE f.tenant_id = v_auth_tenant) fz ON fz.id = a.fazenda_id
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND public.fn_no_rebanho(a.status)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, engorda, rc, (peso * rc / 100.0 / 15.0) AS arrobas
          FROM animal_custo
         WHERE peso > 0 AND custo > 0
    ),
    eng AS (
        -- BOV-A-03: o custo da @ em estoque é só do gado de engorda
        SELECT * FROM base WHERE engorda
    ),
    perdas AS (
        -- Animal morto, descartado ou extraviado de um lote que ainda tem animal vivo: o custo dele é do lote.
        SELECT c.animal_id, c.total
          FROM custo c
         WHERE c.e_perda AND c.lote_id IS NOT NULL
           AND c.lote_id IN (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL AND ac.engorda)
    ),
    rl AS (
        -- PCT-15 (INT-08): custo da @ PRODUZIDA e custo cabeça-dia, pela mesma conta do resultado_lote() dos lotes com
        -- animal vivo (custo sem a aquisição ÷ @ ganhas). Não depende do p_rendimento_pct: vale o parâmetro da fazenda.
        SELECT sum(x.custo_producao_com_perdas) AS pc, sum(x.custo_producao_sem_perdas) AS ps,
               sum(x.arrobas_produzidas) AS ap, sum(x.cabeca_dias) AS cd, count(*) AS n,
               -- custos do lote fora dos animais: custo fixo por cabeça-dia + diária operacional do confinamento (a mesma soma do resultado_lote)
               sum(x.cabeca_dias) * v_pfixo + COALESCE((SELECT sum(cf.custo_operacional) FROM public.confinamento cf
                    WHERE cf.tenant_id = v_auth_tenant AND cf.lote_id = ANY (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)), 0) AS ex
          FROM public.fn_resultado_lotes_das_linhas(v_auth_tenant,
                   (SELECT array_agg(DISTINCT ac.lote_id) FROM animal_custo ac WHERE ac.lote_id IS NOT NULL),
                   v_linhas) x
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM eng), 0),
        'base_engorda',      true,
        'custo_cabeca_cria', (SELECT round(AVG(custo), 2) FROM base WHERE NOT engorda),
        'animais_cria',      (SELECT COUNT(*) FROM base WHERE NOT engorda),
        'custo_perdas',      COALESCE((SELECT SUM(total) FROM perdas), 0),
        'animais_perdas',    (SELECT COUNT(*) FROM perdas),
        'custo_total_com_perdas', COALESCE((SELECT SUM(custo) FROM eng), 0) + COALESCE((SELECT SUM(total) FROM perdas), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM eng), 0),
        -- D-06: os dois números sempre calculados; o principal (padrão "com perdas") é custo_arroba.
        'custo_arroba',      (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_com_perdas', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_sem_perdas', (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM eng),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT (SUM(arrobas * p_preco_arroba - custo) - COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(COUNT(*), 0) FROM base WHERE engorda) END,
        'margem_cabeca_sem_perdas', CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base WHERE engorda) END,
        'custo_frete_lotes', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),
        'custo_maquinario_lotes', COALESCE((SELECT SUM(COALESCE(ap.custo_total, 0) + CASE WHEN fr.tenant_id IS NULL THEN ap.custo_operador ELSE 0 END)
                                                          FROM public.frota_apontamentos ap
                                                          LEFT JOIN public.vw_frota_folha_rateada fr ON fr.tenant_id = ap.tenant_id
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        -- PCT-15: custo da @ produzida (D-06: o principal segue o parâmetro custoArrobaSemPerdas, padrão "com perdas").
        'custo_arroba_estoque', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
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
        'rendimento_pct',    COALESCE((SELECT round(SUM(peso * rc) / NULLIF(SUM(peso), 0), 1) FROM eng), v_rend),
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

ALTER FUNCTION public.custo_animais_resumo(uuid, uuid[], uuid, uuid) SET plan_cache_mode TO 'force_custom_plan';
