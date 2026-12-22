-- BOV-A-02: rendimento de carcaça = fazenda do lote/animal; vazio, o da organização; vazio, 52.
-- BOV-A-03: "custo da @ em estoque" só do gado de engorda; custo fixo conta desde a entrada/nascimento.
-- Feito sobre a definição VIVA das funções em 2026-12-22.

CREATE OR REPLACE FUNCTION public.fn_resultado_lotes_calc(p_tenant uuid, p_lote_ids uuid[], p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS SETOF resultado_lote_calc
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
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
               public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52, lt.fazenda_id) AS rc
          FROM public.custo_animais_resumo(p_tenant, NULL, NULL, p_fazenda) r
          JOIN public.animais a ON a.id = r.animal_id
          LEFT JOIN public.romaneios rx ON rx.id = a.romaneio_id
          LEFT JOIN public.lotes lt ON lt.id = r.lote_id
         WHERE r.lote_id = ANY (p_lote_ids)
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
               count(*) FILTER (WHERE b.lote_atual = b.lid AND b.st IN ('ATIVO', 'QUARENTENA', 'EM_TRANSITO'))::int AS atuais,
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

CREATE OR REPLACE FUNCTION public.fn_confinamento_fechamento(p_tenant uuid, p_id uuid, p_data_fim date, p_peso_final numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_c       public.confinamento%ROWTYPE;
    v_rend    numeric;
    v_diaria  numeric := public.fn_pecuaria_parametro(p_tenant, 'diariaOperacionalConfinamento', 0, 500, 0);
    v_dof     int;
    v_gmd     numeric;
    v_vivos   int;
    v_entrada int;
    v_saida   int;
    v_mortes  int;
    v_arrobas numeric;
    v_dias    numeric;
    v_aq      numeric;
    v_nu      numeric;
    v_sa      numeric;
    v_ou      numeric;
    v_op      numeric;
    v_tem     boolean;
    v_custo   numeric;
    v_pode_fin boolean := (auth.uid() IS NULL OR public.fn_pode_modulo('financeiro', 'read'));
    cr        public.resultado_lote_calc;
    v_margem  numeric;
BEGIN
    SELECT * INTO v_c FROM public.confinamento WHERE id = p_id AND tenant_id = p_tenant AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;
    -- BOV-A-02: rendimento da fazenda do lote do curral (senão o da organização, senão 52).
    v_rend := public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52, COALESCE((SELECT l.fazenda_id FROM public.lotes l WHERE l.id = v_c.lote_id AND l.tenant_id = p_tenant), v_c.fazenda_id));

    v_dof := GREATEST(1, p_data_fim - COALESCE(v_c.data_inicio, p_data_fim));
    IF COALESCE(v_c.peso_entrada, 0) > 0 AND p_peso_final IS NOT NULL THEN
        v_gmd := round((p_peso_final - v_c.peso_entrada) / v_dof, 3);
        IF v_gmd > 5 THEN
            RAISE EXCEPTION 'GMD de % kg/dia é impossível (máximo 5). Confira o peso de entrada (%), o peso de saída (%) e as datas.',
                replace(v_gmd::text, '.', ','), v_c.peso_entrada, p_peso_final;
        END IF;
    END IF;

    IF v_c.lote_id IS NULL THEN
        v_vivos := 0; v_mortes := 0; v_saida := 0;
    ELSE
        SELECT count(*) FILTER (WHERE a.lote_id = v_c.lote_id AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA')),
               count(*) FILTER (WHERE upper(coalesce(a.baixa_tipo, '')) = 'MORTE'
                                  AND (v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.baixa_data <= p_data_fim),
               count(*) FILTER (WHERE upper(coalesce(a.status, '')) NOT IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO'))
          INTO v_vivos, v_mortes, v_saida
          FROM public.animais a
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id;
    END IF;
    v_entrada := COALESCE(v_c.cabecas_entrada, v_saida + v_mortes);

    IF COALESCE(v_c.peso_entrada, 0) > 0 AND p_peso_final IS NOT NULL THEN
        v_arrobas := round(v_vivos * (p_peso_final * v_rend / 100.0 - v_c.peso_entrada * (v_rend - 4) / 100.0) / 15.0, 3);
    END IF;

    -- Animal-dias: presença de cada animal no lote dentro do ciclo (vw_frota_estadias_lote).
    SELECT COALESCE(sum(GREATEST(LEAST(e.fim, p_data_fim) - GREATEST(e.ini, COALESCE(v_c.data_inicio, e.ini)), 0)), 0)
      INTO v_dias
      FROM public.vw_frota_estadias_lote e
     WHERE e.tenant_id = p_tenant AND e.lote_id = v_c.lote_id;

    -- Custo do ciclo: tudo que o lote consumiu entre a entrada e a saída (motor único), por natureza.
    -- Aquisição à parte (não entra no custo do ciclo, PCT-14). Sem nenhum lançamento: desconhecido (NULL), não R$ 0.
    IF v_c.lote_id IS NOT NULL THEN
        SELECT sum(l.valor) FILTER (WHERE l.componente = 'AQUISICAO'),
               sum(l.valor) FILTER (WHERE l.componente = 'NUTRICAO' AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               sum(l.valor) FILTER (WHERE l.componente IN ('SANIDADE', 'SANIDADE_SERVICO') AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               sum(l.valor) FILTER (WHERE l.componente NOT IN ('AQUISICAO', 'NUTRICAO', 'SANIDADE', 'SANIDADE_SERVICO')
                                      AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               bool_or(l.componente <> 'AQUISICAO' AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim)
          INTO v_aq, v_nu, v_sa, v_ou, v_tem
          FROM public.vw_custo_animal_lancamentos l
          JOIN public.animais a ON a.id = l.animal_id AND a.tenant_id = p_tenant
         WHERE l.tenant_id = p_tenant AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id;
    END IF;
    -- bezerro nascido entra com o custo de formação, como se fosse o preço de compra
    IF v_c.lote_id IS NOT NULL THEN
        SELECT CASE WHEN COALESCE(sum(f.valor), 0) > 0 THEN COALESCE(v_aq, 0) + sum(f.valor) ELSE v_aq END
          INTO v_aq
          FROM public.animais a
         CROSS JOIN LATERAL (SELECT public.fn_pecuaria_parametro(p_tenant, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) AS valor) f
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id
           AND lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
           AND (COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant, 'diasDesmama', 90, 365, 205)::int) <= p_data_fim
                OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'));
    END IF;
    v_op := round(v_diaria * v_dias, 2);
    IF COALESCE(v_tem, false) OR v_op > 0 THEN
        v_custo := round(COALESCE(v_nu, 0) + COALESCE(v_sa, 0) + COALESCE(v_ou, 0) + v_op, 2);
    END IF;

    -- Receita e margem (só com permissão do Financeiro): lê o MESMO resultado do lote (resultado_lote).
    IF v_pode_fin AND v_c.lote_id IS NOT NULL THEN
        SELECT * INTO cr FROM public.fn_resultado_lotes_calc(p_tenant, ARRAY[v_c.lote_id],
               CASE WHEN auth_helpers.fazendas_do_usuario() IS NULL THEN NULL ELSE v_c.fazenda_id END);
        IF cr.lote_id IS NOT NULL THEN
            v_margem := round(cr.receita - cr.custo_vendidos - cr.custo_perdas - v_op, 2);
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'dof_real', v_dof,
        'gmd_realizado', v_gmd,
        'cabecas', v_vivos,
        'arrobas_produzidas', v_arrobas,
        'rendimento_pct', v_rend,
        'cabecas_entrada', v_entrada,
        'cabecas_saida', v_saida,
        'mortes', v_mortes,
        'mortalidade_pct', CASE WHEN v_entrada > 0 THEN round(v_mortes::numeric / v_entrada * 100, 2) END,
        'animal_dias', v_dias,
        'custo_aquisicao', round(v_aq, 2),
        'custo_nutricao', round(v_nu, 2),
        'custo_sanidade', round(v_sa, 2),
        'custo_operacional', CASE WHEN v_diaria > 0 THEN v_op END,
        'custo_outros', round(v_ou, 2),
        'custo_total_ciclo', v_custo,
        'custo_cabeca_dia', CASE WHEN v_custo IS NOT NULL AND v_dias > 0 THEN round(v_custo / v_dias, 2) END,
        'diaria_operacional', v_diaria,
        'receita', CASE WHEN cr.lote_id IS NOT NULL THEN cr.receita END,
        'resultado_pendente_acerto', CASE WHEN cr.lote_id IS NOT NULL THEN (cr.vendidas = 0 OR cr.receita_estimada) END,
        'margem', v_margem,
        'margem_cabeca', CASE WHEN v_margem IS NOT NULL AND cr.vendidas > 0 THEN round(v_margem / cr.vendidas, 2) END
    );
END
$function$;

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
    v_rc   := public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);
    v_fixo := public.fn_pecuaria_parametro(p_tenant_id, 'custoFixoCabDia', 0, 1000, 0);

    WITH pares AS (
        -- mesmos pares de pesagem do get_dashboard_gmd
        SELECT p.animal_id,
               p.data_pesagem,
               a.fazenda_id,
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
        -- BOV-A-02: o ganho de cada animal vira @ pelo rendimento da fazenda dele
        SELECT sum(ganho) AS ganho_kg, sum(dias) AS animal_dias, count(DISTINCT animal_id) AS animais,
               sum(ganho * public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, v.fazenda_id)) / 100.0 / 15.0 AS arrobas
          FROM validos v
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
        'arrobas_produzidas', round(COALESCE(t.arrobas, 0), 3),
        'custos_periodo', round(c.valor, 2),
        'custo_fixo_periodo', round(v_fixo * COALESCE(t.animal_dias, 0), 2),
        'custo_arroba_produzida',
            CASE WHEN COALESCE(t.ganho_kg, 0) > 0
                 THEN round((c.valor + v_fixo * COALESCE(t.animal_dias, 0)) / NULLIF(t.arrobas, 0), 2) END,
        'rendimento_pct', COALESCE(round(t.arrobas * 15.0 * 100.0 / NULLIF(t.ganho_kg, 0), 1), v_rc)
    ) INTO v_res
    FROM tot t, custos c;

    RETURN v_res;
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
               -- BOV-A-02: rendimento da fazenda do animal (senão o da organização, senão 52)
               public.fn_pecuaria_parametro(v_auth_tenant, 'rendimentoCarcaca', 40, 65, 52, a.fazenda_id) AS rc,
               -- PNL-01: margem só de animal de engorda (lote de engorda/corte/terminação/confinamento ou macho com 12+ meses)
               COALESCE(l.finalidade ILIKE ANY (ARRAY['%engorda%', '%corte%', '%termina%', '%confin%'])
                OR EXISTS (SELECT 1 FROM public.confinamento cf WHERE cf.lote_id = a.lote_id AND cf.tenant_id = v_auth_tenant AND cf.status = 'active')
                OR (upper(coalesce(a.sexo, '')) = 'M' AND a.data_nascimento IS NOT NULL AND a.data_nascimento <= public.fn_hoje() - 365), false) AS engorda,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((public.fn_hoje() - COALESCE(a.data_entrada, a.data_nascimento, a.created_at::date)), 0)) AS custo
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
          FROM public.fn_resultado_lotes_calc(v_auth_tenant,
                   (SELECT array_agg(DISTINCT ac.lote_id) FROM animal_custo ac WHERE ac.lote_id IS NOT NULL),
                   p_fazenda_id) x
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
        'custo_maquinario_lotes', COALESCE((SELECT SUM(ap.custo_total) FROM public.frota_apontamentos ap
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

CREATE OR REPLACE FUNCTION public.rebanho_indicadores(p_fazenda_id uuid, p_ini date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := auth_helpers.get_tenant_efetivo();
    v_evo      jsonb;
    v_tot      jsonb;
    v_rend     numeric;
    v_area     numeric;
    v_dias     int;
    v_saldo_i  numeric;
    v_saldo_f  numeric;
    v_entradas numeric;
    v_mortes   numeric;
    v_vendas   numeric;
    v_abates   numeric;
    v_medio    numeric;
    v_mort_cat jsonb;
    v_anim     jsonb;
    v_ua_media numeric;
    v_ua_conf  numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
    END IF;
    /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
         SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
    END IF;

    -- contagens por sexo x era (valida o período: data final não pode ser anterior à inicial)
    v_evo := public.fn_rebanho_evolucao_calc(v_tenant, p_fazenda_id, p_ini, p_fim);
    v_tot := v_evo->'totais';
    v_dias := (p_fim - p_ini) + 1;

    -- BOV-A-02: cada animal entra com o rendimento da fazenda dele; na visão consolidada o percentual
    -- informado é a média ponderada pelo peso.
    v_rend := public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);

    SELECT coalesce(sum(p.area), 0) INTO v_area
      FROM public.pastos p
     WHERE p.tenant_id = v_tenant AND p.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id);

    v_saldo_i  := (v_tot->>'saldo_inicial')::numeric;
    v_saldo_f  := (v_tot->>'saldo_final')::numeric;
    v_entradas := (v_tot->>'nascimentos')::numeric + (v_tot->>'compras')::numeric
                  + (v_tot->>'transferencias_entrada')::numeric + (v_tot->>'outras_entradas')::numeric;
    v_mortes   := (v_tot->>'mortes')::numeric;
    v_vendas   := (v_tot->>'vendas')::numeric;
    v_abates   := (v_tot->>'abates')::numeric;
    v_medio    := (v_saldo_i + v_saldo_f) / 2;

    -- mortalidade por sexo x era
    SELECT coalesce(jsonb_agg(jsonb_build_object(
               'sexo', l->>'sexo', 'era', l->>'era',
               'mortes', (l->>'mortes')::int,
               'base', b.base,
               'taxa_pct', CASE WHEN b.base > 0 THEN round((l->>'mortes')::numeric / b.base * 100, 2) END)
             ORDER BY l->>'sexo', l->>'era'), '[]'::jsonb)
      INTO v_mort_cat
      FROM jsonb_array_elements(v_evo->'linhas') l
      CROSS JOIN LATERAL (SELECT ((l->>'saldo_inicial')::int + (l->>'nascimentos')::int + (l->>'compras')::int
                                  + (l->>'transferencias_entrada')::int + (l->>'outras_entradas')::int) AS base) b
     WHERE (l->>'mortes')::int > 0 OR b.base > 0;

    -- por animal: pesos, lotação, causas, idade e peso de quem saiu por venda/abate
    WITH an AS (
        SELECT a.id, a.data_nascimento, a.baixa_tipo, a.baixa_causa,
               a.peso_atual, a.peso_inicial, a.baixa_peso_kg, a.lote_id,
               public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52, a.fazenda_id) AS rc,
               COALESCE(a.baixa_data,
                        CASE WHEN upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
                             THEN (a.updated_at AT TIME ZONE 'America/Sao_Paulo')::date END) AS saida,
               COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra,
                        CASE WHEN a.origem ILIKE 'nasc%' THEN a.data_nascimento END,
                        (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS entrada
          FROM public.animais a
          LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
         WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL
           AND upper(coalesce(a.status, '')) <> 'EXCLUIDO'
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    -- mesma proteção da evolução: entrada nunca depois da saída
    an2 AS (
        SELECT an.*, LEAST(an.entrada, COALESCE(an.saida, an.entrada)) AS ini_c FROM an
    ),
    fin AS (
        SELECT x.id, x.rc,
               COALESCE(nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= p_fim
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c <= p_fim AND (x.saida IS NULL OR x.saida > p_fim)
    ),
    ini AS (
        SELECT x.id, x.rc,
               COALESCE(nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= p_ini - 1
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_inicial, 0), nullif(x.peso_atual, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c <= p_ini - 1 AND (x.saida IS NULL OR x.saida > p_ini - 1)
    ),
    ent AS (
        SELECT x.id, x.rc,
               COALESCE(nullif(x.peso_inicial, 0),
                        nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0
                                 ORDER BY p.data_pesagem ASC, p.created_at ASC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c BETWEEN p_ini AND p_fim
    ),
    sai AS (
        SELECT x.id, x.rc, x.baixa_tipo, x.baixa_causa, x.data_nascimento, x.saida,
               COALESCE(nullif(x.baixa_peso_kg, 0),
                        nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= x.saida
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0) AS w
          FROM an2 x
         WHERE x.saida BETWEEN p_ini AND p_fim
    ),
    meses AS (
        SELECT LEAST((date_trunc('month', m) + interval '1 month - 1 day')::date, p_fim) AS d
          FROM generate_series(date_trunc('month', p_ini)::date, p_fim, interval '1 month') m
    ),
    -- quem está em confinamento não ocupa pasto: fica fora da lotação por hectare
    ua AS (
        SELECT ms.d,
               coalesce(sum(coalesce(nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0))
                        FILTER (WHERE NOT x.confinado), 0) / 450.0 AS ua,
               coalesce(sum(coalesce(nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0))
                        FILTER (WHERE x.confinado), 0) / 450.0 AS ua_conf
          FROM meses ms
          LEFT JOIN LATERAL (
              SELECT a2.*, EXISTS (
                         SELECT 1 FROM public.confinamento c
                          WHERE c.tenant_id = v_tenant AND c.deleted_at IS NULL AND c.lote_id = a2.lote_id
                            AND c.data_inicio <= ms.d AND (c.data_fim IS NULL OR c.data_fim >= ms.d)) AS confinado
                FROM an2 a2
               WHERE a2.ini_c <= ms.d AND (a2.saida IS NULL OR a2.saida > ms.d)
          ) x ON true
         GROUP BY ms.d
    ),
    com AS (
        SELECT * FROM sai WHERE baixa_tipo IN ('VENDA', 'ABATE', 'ABATE_INTERNO')
    )
    SELECT jsonb_build_object(
        'peso_final_kg',   (SELECT coalesce(sum(w), 0) FROM fin),
        'peso_inicial_kg', (SELECT coalesce(sum(w), 0) FROM ini),
        'peso_entradas_kg',(SELECT coalesce(sum(w), 0) FROM ent),
        'peso_saidas_kg',  (SELECT coalesce(sum(w), 0) FROM sai),
        'carcaca_kg',      (SELECT coalesce(sum(w * rc), 0) FROM fin) / 100.0 + (SELECT coalesce(sum(w * rc), 0) FROM sai) / 100.0
                           - (SELECT coalesce(sum(w * rc), 0) FROM ini) / 100.0 - (SELECT coalesce(sum(w * rc), 0) FROM ent) / 100.0,
        'rend_medio',      (SELECT round(sum(w * rc) / NULLIF(sum(w), 0), 1)
                              FROM (SELECT w, rc FROM fin UNION ALL SELECT w, rc FROM sai) r),
        'ua_media',        (SELECT avg(ua) FROM ua),
        'ua_conf_media',   (SELECT avg(ua_conf) FROM ua),
        'ua_meses',        (SELECT coalesce(jsonb_agg(jsonb_build_object('data', d, 'ua', round(ua, 3)) ORDER BY d), '[]'::jsonb) FROM ua),
        'causas',          (SELECT coalesce(jsonb_agg(jsonb_build_object('causa', c.causa, 'cabecas', c.n) ORDER BY c.n DESC, c.causa), '[]'::jsonb)
                              FROM (SELECT coalesce(nullif(btrim(s.baixa_causa), ''), 'Não informada') AS causa, count(*) AS n
                                      FROM sai s WHERE s.baixa_tipo = 'MORTE' GROUP BY 1) c),
        'com_cabecas',     (SELECT count(*) FROM com),
        'com_com_idade',   (SELECT count(*) FROM com WHERE data_nascimento IS NOT NULL),
        'com_idade_meses', (SELECT round(avg((saida - data_nascimento) / 30.4375), 1) FROM com WHERE data_nascimento IS NOT NULL),
        'com_peso_kg',     (SELECT round(avg(w), 1) FROM com WHERE w > 0)
    ) INTO v_anim;

    v_ua_media := (v_anim->>'ua_media')::numeric;
    v_ua_conf := (v_anim->>'ua_conf_media')::numeric;
    v_rend := COALESCE((v_anim->>'rend_medio')::numeric, v_rend);

    RETURN jsonb_build_object(
        'fazenda_id', p_fazenda_id, 'ini', p_ini, 'fim', p_fim, 'dias', v_dias,
        'rendimento_carcaca_pct', v_rend,
        'area_pastos_ha', v_area,
        'sem_data_saida', (v_evo->>'sem_data_saida')::int,
        'estoque', jsonb_build_object(
            'linhas', (SELECT coalesce(jsonb_agg(jsonb_build_object('sexo', l->>'sexo', 'era', l->>'era',
                                                                    'cabecas', (l->>'saldo_final')::int)
                                                 ORDER BY l->>'sexo', l->>'era'), '[]'::jsonb)
                         FROM jsonb_array_elements(v_evo->'linhas') l
                        WHERE (l->>'saldo_final')::int > 0),
            'total', v_saldo_f),
        'mortalidade', jsonb_build_object(
            'mortes', v_mortes,
            'base', v_saldo_i + v_entradas,
            'taxa_pct', CASE WHEN v_saldo_i + v_entradas > 0 THEN round(v_mortes / (v_saldo_i + v_entradas) * 100, 2) END,
            'por_categoria', v_mort_cat,
            'por_causa', v_anim->'causas'),
        'desfrute', jsonb_build_object(
            'vendas', v_vendas, 'abates', v_abates,
            'saldo_inicial', v_saldo_i, 'saldo_final', v_saldo_f,
            'rebanho_medio', v_medio,
            'taxa_pct', CASE WHEN v_medio > 0 THEN round((v_vendas + v_abates) / v_medio * 100, 2) END),
        'lotacao', jsonb_build_object(
            'ua_media', round(v_ua_media, 3),
            'ua_confinada_media', round(v_ua_conf, 3),
            'area_ha', v_area,
            'ua_por_ha', CASE WHEN v_area > 0 THEN round(v_ua_media / v_area, 4) END,
            'meses', v_anim->'ua_meses'),
        'arrobas', jsonb_build_object(
            'peso_final_kg', round((v_anim->>'peso_final_kg')::numeric, 1),
            'peso_saidas_kg', round((v_anim->>'peso_saidas_kg')::numeric, 1),
            'peso_inicial_kg', round((v_anim->>'peso_inicial_kg')::numeric, 1),
            'peso_entradas_kg', round((v_anim->>'peso_entradas_kg')::numeric, 1),
            'ganho_kg', round((v_anim->>'peso_final_kg')::numeric + (v_anim->>'peso_saidas_kg')::numeric
                              - (v_anim->>'peso_inicial_kg')::numeric - (v_anim->>'peso_entradas_kg')::numeric, 1),
            'total', round((v_anim->>'carcaca_kg')::numeric / 15, 2),
            'por_ha', CASE WHEN v_area > 0 THEN round((v_anim->>'carcaca_kg')::numeric / 15 / v_area, 3) END,
            'por_ha_ano', CASE WHEN v_area > 0 THEN round((v_anim->>'carcaca_kg')::numeric / 15 / v_area * 365.0 / v_dias, 3) END),
        'saidas_comerciais', jsonb_build_object(
            'cabecas', (v_anim->>'com_cabecas')::int,
            'cabecas_com_idade', (v_anim->>'com_com_idade')::int,
            'idade_media_meses', v_anim->'com_idade_meses',
            'peso_medio_kg', v_anim->'com_peso_kg')
    );
END
$function$;

CREATE OR REPLACE FUNCTION public.get_nutricao_indicadores_lote(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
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

    -- BOV-A-02: cada lote usa o rendimento da própria fazenda (senão o da organização, senão 52).
    v_rend := public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);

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
               CASE WHEN g.gmd > 0 THEN round(g.gmd * public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, l.fazenda_id) / 100 / 15, 6) END AS arrobas_dia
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

CREATE OR REPLACE FUNCTION public.mercado_base_sugerida(p_fazenda_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid; v_rend numeric; v_out jsonb;
BEGIN
    SELECT f.tenant_id INTO v_tenant FROM fazendas f WHERE f.id = p_fazenda_id;
    IF v_tenant IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada.' USING ERRCODE = '42501';
    END IF;
    PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    IF NOT fn_mercado_coleta_ativa() OR NOT (fn_pode_modulo('vendas', 'read') OR fn_pode_modulo('financeiro', 'read')) THEN
        RETURN jsonb_build_object('base', NULL, 'vendas', 0);
    END IF;
    v_rend := fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);

    SELECT jsonb_build_object('base', round(avg(v.preco - q.value), 2), 'vendas', count(*),
                              'de', min(v.data), 'ate', max(v.data))
      INTO v_out
      FROM (SELECT r.data,
                   -- @ viva (30 kg) convertida para @ de carcaça (15 kg), a unidade do indicador
                   CASE r.acerto_base WHEN 'CARCACA' THEN r.preco_acerto
                                      ELSE r.preco_acerto * 0.5 / (v_rend / 100) END AS preco
              FROM romaneios r
             WHERE r.tenant_id = v_tenant AND r.fazenda_id = p_fazenda_id
               AND r.status = 'Concluído' AND COALESCE(r.tipo_destino, 'ABATE') IN ('ABATE', 'VENDA')
               AND r.acerto_base IN ('CARCACA', 'PESO_VIVO') AND r.preco_acerto > 0
               AND r.data >= public.fn_hoje() - 365
               AND NOT EXISTS (SELECT 1 FROM romaneios_animais ra JOIN animais a ON a.id = ra.animal_id
                                WHERE ra.romaneio_id = r.id AND upper(COALESCE(a.sexo, '')) LIKE 'F%')) v
     CROSS JOIN LATERAL (SELECT m.value FROM market_quotes m
                          WHERE m.indicator = 'boi_gordo_cepea' AND m.date BETWEEN v.data - 6 AND v.data
                          ORDER BY m.date DESC LIMIT 1) q;
    RETURN v_out;
END $function$;
