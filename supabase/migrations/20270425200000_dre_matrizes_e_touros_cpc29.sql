-- DRE pelo CPC 29: matrizes (a preço de vaca) e touros (a preço de boi) voltam à variação do rebanho.
-- O ponto de equilíbrio segue sem eles: só conta o gado que vai para venda.

CREATE OR REPLACE FUNCTION public.financeiro_dre_economico(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid, p_centro_custo text DEFAULT NULL::text)
 RETURNS TABLE(grupo text, linha text, mes date, valor numeric, qtd bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_t  uuid := auth_helpers.get_tenant_efetivo();
    v_cc text := NULLIF(lower(btrim(COALESCE(p_centro_custo, ''))), '');
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;

    -- depreciação: só sem filtro de centro de custo
    IF v_cc IS NULL THEN
        RETURN QUERY
        WITH leituras AS (
            SELECT a.maquina_id, date_trunc('month', a.data)::date AS mes, a.valor_medidor AS v
              FROM public.abastecimentos a WHERE a.tenant_id = v_t AND a.valor_medidor > 0 AND a.data BETWEEN p_inicio AND p_fim
            UNION ALL
            SELECT o.maquina_id, date_trunc('month', o.data_inicio)::date, o.valor_medidor
              FROM public.manutencao_frota o WHERE o.tenant_id = v_t AND o.valor_medidor > 0 AND o.status <> 'cancelled'
               AND o.data_inicio BETWEEN p_inicio AND p_fim
            UNION ALL
            SELECT c.maquina_id, date_trunc('month', c.data)::date, c.leitura_medidor
              FROM public.frota_checklists c WHERE c.tenant_id = v_t AND c.leitura_medidor > 0 AND c.data BETWEEN p_inicio AND p_fim
            UNION ALL
            SELECT p.maquina_id, date_trunc('month', p.data)::date, p.medidor_inicial
              FROM public.frota_apontamentos p WHERE p.tenant_id = v_t AND p.medidor_inicial > 0 AND p.data BETWEEN p_inicio AND p_fim
            UNION ALL
            SELECT p.maquina_id, date_trunc('month', p.data)::date, p.medidor_final
              FROM public.frota_apontamentos p WHERE p.tenant_id = v_t AND p.medidor_final > 0 AND p.data BETWEEN p_inicio AND p_fim
        ), medido AS (
            SELECT l.maquina_id, l.mes, max(l.v) - min(l.v) AS uso FROM leituras l GROUP BY 1, 2
        )
        SELECT 'DEPRECIACAO'::text, 'Depreciação de máquinas (pelo uso)'::text, md.mes,
               round(sum(md.uso * public.fn_frota_depreciacao_unidade(m.id)), 2), count(DISTINCT m.id)
          FROM medido md JOIN public.maquinas m ON m.id = md.maquina_id
         WHERE m.tenant_id = v_t AND (p_fazenda IS NULL OR m.fazenda_id = p_fazenda) AND md.uso > 0
         GROUP BY md.mes
        HAVING round(sum(md.uso * public.fn_frota_depreciacao_unidade(m.id)), 2) <> 0;
    END IF;

    -- variação do valor do rebanho (bovinocultura)
    IF v_cc IS NULL OR v_cc = 'bovinocultura' THEN
        RETURN QUERY
        WITH meses AS (
            SELECT gs::date AS m_ini,
                   LEAST((gs + interval '1 month - 1 day')::date, p_fim) AS m_fim,
                   GREATEST(gs::date, p_inicio) - 1 AS ref
              FROM generate_series(date_trunc('month', p_inicio::timestamp), date_trunc('month', p_fim::timestamp), interval '1 month') gs
        ), preco AS (
            SELECT mo.m_ini, mo.m_fim, mo.ref,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= mo.m_fim ORDER BY q.date DESC LIMIT 1) AS p_fim,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= mo.ref ORDER BY q.date DESC LIMIT 1) AS p_ref,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= mo.m_fim ORDER BY q.date DESC LIMIT 1) AS bz_fim,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= mo.ref ORDER BY q.date DESC LIMIT 1) AS bz_ref
              FROM meses mo
        ), base AS (
            SELECT pr.m_ini, a.id AS animal_id,
                   -- rendimento de carcaça configurável por fazenda (parâmetro rendimentoCarcaca; padrão 52%); @ = 15 kg de carcaça
                   public.fn_pecuaria_parametro(v_t, 'rendimentoCarcaca', 40, 65, 52, a.fazenda_id) / 100.0 / 15.0 AS k, a.peso_inicial, a.valor_compra, COALESCE(a.data_entrada, a.created_at::date) AS entrada,
                   pr.m_fim, pr.ref, pr.p_fim, pr.p_ref, pr.bz_fim, pr.bz_ref,
                   -- categoria (mesma regra de utils/valorRebanho): vaca gorda com 12% de deságio; bezerro por cabeça
                   CASE WHEN lower(COALESCE(a.categoria, '')) ~ '^(vaca|matriz)' THEN 0.88 ELSE 1 END AS f_cat,
                   lower(COALESCE(a.categoria, '')) ~ '^bezerr' AS bezerro
              FROM preco pr
              JOIN public.animais a ON a.tenant_id = v_t AND a.deleted_at IS NULL AND a.status <> 'EXCLUIDO'
               AND (p_fazenda IS NULL OR a.fazenda_id = p_fazenda)
               AND COALESCE(a.data_entrada, a.created_at::date) <= pr.m_fim
               AND (a.baixa_data > pr.m_fim OR (a.baixa_data IS NULL AND a.status IN ('ATIVO', 'QUARENTENA')))
             WHERE pr.p_fim IS NOT NULL
               -- CPC 29: matrizes e touros também são ativo biológico e variam o resultado
        ), val AS (
            SELECT b.m_ini, b.animal_id,
                   CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN b.bz_fim
                        ELSE COALESCE((SELECT p.peso FROM public.pesagens p WHERE p.animal_id = b.animal_id AND p.deleted_at IS NULL AND p.peso > 0
                                    AND p.data_pesagem <= b.m_fim ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1),
                                NULLIF(b.peso_inicial, 0)) * b.k * b.p_fim * b.f_cat
                   END AS v_fim,
                   CASE WHEN b.entrada <= b.ref THEN
                            CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN b.bz_ref
                                 ELSE COALESCE((SELECT p.peso FROM public.pesagens p WHERE p.animal_id = b.animal_id AND p.deleted_at IS NULL AND p.peso > 0
                                    AND p.data_pesagem <= b.ref ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1),
                                NULLIF(b.peso_inicial, 0)) * b.k * b.p_ref * b.f_cat END
                        ELSE
                            COALESCE(NULLIF(b.valor_compra, 0),
                                     CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= b.entrada ORDER BY q.date DESC LIMIT 1)
                                          ELSE NULLIF(b.peso_inicial, 0) * b.k * b.f_cat *
                                               (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= b.entrada ORDER BY q.date DESC LIMIT 1)
                                     END)
                   END AS v_ref
              FROM base b
        )
        SELECT 'VAR_REBANHO'::text, 'Variação do valor do rebanho (a mercado, não realizada)'::text, v.m_ini,
               round(sum(v.v_fim - v.v_ref), 2), count(*)
          FROM val v
         WHERE v.v_fim IS NOT NULL AND v.v_ref IS NOT NULL
         GROUP BY v.m_ini
        HAVING round(sum(v.v_fim - v.v_ref), 2) <> 0;
    END IF;
END $function$;
