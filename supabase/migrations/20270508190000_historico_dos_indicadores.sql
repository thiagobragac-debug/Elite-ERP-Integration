-- Barras dos cartões de indicador (24/12/2026). As barras de quase todas as telas somavam os cadastros da página
-- aberta, então os quatro cartões mostravam o mesmo desenho e nenhum era o histórico do número ao lado.
-- Estas funções só leem: devolvem, por área, o valor de cada indicador nos últimos 7 meses (fim de cada mês; no mês
-- corrente, hoje). Mês sem base de cálculo não vem: a tela não desenha barra inventada.
-- Regras iguais às dos cartões: GMD por fn_gmd_animais, caixa por fn_caixa_por_baixa, presença do rebanho como em
-- fn_rebanho_evolucao_calc. Nenhuma função existente é alterada.

set local lock_timeout = '3s';

-- Trechos em que cada animal esteve no rebanho da fazenda (ou da organização, sem fazenda).
create or replace function public.fn_rebanho_permanencia(p_tenant uuid, p_fazenda uuid)
returns table(animal_id uuid, ini date, fim date, saiu_do_rebanho boolean)
language sql
stable
security definer
set search_path to 'public'
as $function$
    WITH base AS (
        SELECT a.id, a.fazenda_id,
               COALESCE(a.baixa_data,
                        CASE WHEN upper(COALESCE(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
                             THEN (a.updated_at AT TIME ZONE 'America/Sao_Paulo')::date END) AS saida,
               COALESCE(CASE WHEN a.implantacao THEN COALESCE(a.implantacao_em, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) END,
                        a.data_entrada, lc.data_chegada, lc.data_compra,
                        CASE WHEN a.origem ILIKE 'nasc%' THEN a.data_nascimento END,
                        (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS entrada
          FROM public.animais a
          LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL
           AND upper(COALESCE(a.status, '')) NOT IN ('EXCLUIDO', 'A_CHEGAR')
    ),
    tr AS (
        SELECT h.animal_id, (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS d,
               h.fazenda_origem_id AS fo, h.fazenda_id AS fd,
               row_number() OVER w AS n,
               lead((h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date) OVER w AS proxima
          FROM public.historico_movimentacao_animal h
         WHERE p_fazenda IS NOT NULL AND h.tenant_id = p_tenant
           AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL
           AND h.fazenda_origem_id <> h.fazenda_id
        WINDOW w AS (PARTITION BY h.animal_id ORDER BY h.data_movimentacao, h.created_at)
    ),
    seg AS (
        SELECT b.id, COALESCE(t.fo, b.fazenda_id) AS faz, b.entrada AS ini, COALESCE(t.d, b.saida) AS fim, t.d IS NULL AS ultimo
          FROM base b LEFT JOIN tr t ON t.animal_id = b.id AND t.n = 1
        UNION ALL
        SELECT b.id, t.fd, t.d, COALESCE(t.proxima, b.saida), t.proxima IS NULL
          FROM base b JOIN tr t ON t.animal_id = b.id
    )
    SELECT s.id, LEAST(s.ini, COALESCE(s.fim, s.ini)), s.fim, s.ultimo AND s.fim IS NOT NULL
      FROM seg s
     WHERE p_fazenda IS NULL OR s.faz = p_fazenda;
$function$;

revoke all on function public.fn_rebanho_permanencia(uuid, uuid) from public, anon, authenticated;
grant execute on function public.fn_rebanho_permanencia(uuid, uuid) to service_role;

-- Animais presentes no fim de cada mês, com o último peso, o lote e o pasto daquela data.
create or replace function public.fn_rebanho_no_fim_do_mes(p_tenant uuid, p_fazenda uuid, p_meses integer)
returns table(mes date, fim date, animal_id uuid, peso numeric, peso_pesagem numeric, lote_id uuid, pasto_id uuid, ativo boolean)
language sql
stable
security definer
set search_path to 'public'
as $function$
    WITH meses AS (
        SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, public.fn_hoje_tenant()) AS fim
          FROM generate_series(date_trunc('month', public.fn_hoje_tenant()::timestamp) - make_interval(months => p_meses - 1),
                               date_trunc('month', public.fn_hoje_tenant()::timestamp), interval '1 month') g
    )
    SELECT m.mes, m.fim, a.id,
           -- no mês corrente vale o peso do cadastro, como no cartão
           CASE WHEN m.fim = public.fn_hoje_tenant() THEN COALESCE(a.peso_atual, a.peso_inicial)
                ELSE COALESCE(pe.peso, a.peso_inicial) END,
           pe.peso,
           CASE WHEN la.achou THEN la.lote WHEN ld.achou THEN ld.lote ELSE a.lote_id END,
           CASE WHEN pa.achou THEN pa.pasto WHEN pd.achou THEN pd.pasto ELSE a.pasto_id END,
           -- hoje, quem está embarcando conta no rebanho, mas não no peso, na lotação nem na sanidade (como nos cartões)
           m.fim < public.fn_hoje_tenant() OR upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA')
      FROM meses m
      JOIN public.fn_rebanho_permanencia(p_tenant, p_fazenda) r ON r.ini <= m.fim AND (r.fim IS NULL OR r.fim > m.fim)
      JOIN public.animais a ON a.id = r.animal_id
      LEFT JOIN LATERAL (
          SELECT p.peso FROM public.pesagens p
           WHERE p.tenant_id = p_tenant AND p.animal_id = a.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= m.fim
           ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1) pe ON true
      -- lote e pasto: o destino da última movimentação até a data; sem ela, a origem da primeira depois
      LEFT JOIN LATERAL (
          SELECT true AS achou, h.lote_destino_id AS lote FROM public.historico_movimentacao_animal h
           WHERE h.tenant_id = p_tenant AND h.animal_id = a.id AND m.fim < public.fn_hoje_tenant()
             AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date <= m.fim
           ORDER BY h.data_movimentacao DESC, h.created_at DESC LIMIT 1) la ON true
      LEFT JOIN LATERAL (
          SELECT true AS achou, h.lote_origem_id AS lote FROM public.historico_movimentacao_animal h
           WHERE h.tenant_id = p_tenant AND h.animal_id = a.id AND m.fim < public.fn_hoje_tenant()
             AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date > m.fim
           ORDER BY h.data_movimentacao, h.created_at LIMIT 1) ld ON true
      LEFT JOIN LATERAL (
          SELECT true AS achou, x.pasto_destino_id AS pasto FROM public.pasto_movimentacoes x
           WHERE x.tenant_id = p_tenant AND x.animal_id = a.id AND m.fim < public.fn_hoje_tenant()
             AND COALESCE(x.data_entrada, x.data_saida, (x.created_at AT TIME ZONE 'America/Sao_Paulo')::date) <= m.fim
           ORDER BY COALESCE(x.data_entrada, x.data_saida, (x.created_at AT TIME ZONE 'America/Sao_Paulo')::date) DESC, x.created_at DESC LIMIT 1) pa ON true
      LEFT JOIN LATERAL (
          SELECT true AS achou, x.pasto_origem_id AS pasto FROM public.pasto_movimentacoes x
           WHERE x.tenant_id = p_tenant AND x.animal_id = a.id AND m.fim < public.fn_hoje_tenant()
             AND COALESCE(x.data_entrada, x.data_saida, (x.created_at AT TIME ZONE 'America/Sao_Paulo')::date) > m.fim
           ORDER BY COALESCE(x.data_entrada, x.data_saida, (x.created_at AT TIME ZONE 'America/Sao_Paulo')::date), x.created_at LIMIT 1) pd ON true;
$function$;

revoke all on function public.fn_rebanho_no_fim_do_mes(uuid, uuid, integer) from public, anon, authenticated;
grant execute on function public.fn_rebanho_no_fim_do_mes(uuid, uuid, integer) to service_role;

-- { "<indicador>": [{ "mes": "2026-12", "valor": 1.23 }, ...] }
create or replace function public.indicadores_historico(p_area text, p_fazenda_id uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
DECLARE
    v_t     uuid := auth_helpers.get_tenant_efetivo();
    v_hoje  date := public.fn_hoje_tenant();
    v_mes0  date;
    v_uni   uuid;
    v_pode  boolean;
    r       jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL THEN
        RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
    END IF;
    v_pode := CASE
        WHEN p_area IN ('rebanho', 'lotes', 'pastos', 'sanidade', 'confinamento') THEN public.fn_pode_ler_modulo_ou_tela('bovinocultura')
        WHEN p_area = 'reproducao' THEN public.fn_pode_modulo('bovinocultura_reproducao', 'read')
        WHEN p_area = 'nutricao'   THEN public.fn_pode_modulo('bovinocultura_nutricao', 'read')
        WHEN p_area IN ('caixa', 'titulos') THEN public.fn_pode_modulo('financeiro', 'read')
    END;
    IF v_pode IS NULL THEN
        RAISE EXCEPTION 'Área de indicadores desconhecida.' USING ERRCODE = '22023';
    ELSIF NOT v_pode THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver estes indicadores.' USING ERRCODE = '42501';
    END IF;
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_fazenda_id IS NOT NULL THEN
        SELECT f.unidade_id INTO v_uni FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_t;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
        END IF;
    END IF;
    v_mes0 := (date_trunc('month', v_hoje::timestamp) - interval '6 months')::date;

    IF p_area = 'rebanho' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7)),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        por_mes AS (SELECT d.mes, d.fim, count(*) AS cabecas, avg(d.peso) FILTER (WHERE d.ativo AND d.peso > 0) AS peso_medio,
                           sum(d.peso_pesagem) FILTER (WHERE d.ativo) AS peso_total, avg(d.peso_pesagem) FILTER (WHERE d.ativo) AS peso_medio_pesados,
                           array_agg(d.animal_id) FILTER (WHERE d.ativo) AS ids
                      FROM dia d GROUP BY d.mes, d.fim),
        pontos(indicador, mes, valor) AS (
            SELECT 'cabecas', m.mes, COALESCE(p.cabecas, 0)::numeric FROM meses m LEFT JOIN por_mes p USING (mes)
            UNION ALL SELECT 'peso_medio', p.mes, p.peso_medio FROM por_mes p
            UNION ALL SELECT 'peso_total', p.mes, p.peso_total FROM por_mes p
            UNION ALL SELECT 'peso_medio_pesados', p.mes, p.peso_medio_pesados FROM por_mes p
            UNION ALL SELECT 'gmd', p.mes, (SELECT sum(g.ganho_kg) / NULLIF(sum(g.dias), 0)::numeric
                                              FROM public.fn_gmd_animais(v_t, p.ids, p_data_ref => p.fim) g) FROM por_mes p
            UNION ALL SELECT 'saidas', m.mes, (SELECT count(*) FROM public.fn_rebanho_permanencia(v_t, p_fazenda_id) x
                                                WHERE x.saiu_do_rebanho AND x.fim BETWEEN m.mes AND m.fim) FROM meses m
            UNION ALL SELECT 'pesagens', m.mes, (SELECT count(*) FROM public.pesagens x JOIN public.animais a ON a.id = x.animal_id AND a.deleted_at IS NULL
                                                  WHERE x.tenant_id = v_t AND x.deleted_at IS NULL AND x.data_pesagem BETWEEN m.mes AND m.fim
                                                    AND (p_fazenda_id IS NULL OR x.fazenda_id = p_fazenda_id)) FROM meses m
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'lotes' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7) x WHERE x.ativo),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        lt AS (SELECT l.id, l.capacidade, upper(COALESCE(l.status, '')) IN ('ATIVO', 'ACTIVE') AS ativo,
                      LEAST(l.data_inicio, (l.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS desde
                 FROM public.lotes l
                WHERE l.tenant_id = v_t AND l.deleted_at IS NULL AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)),
        no_lote AS (SELECT d.mes, d.lote_id, count(*) AS n, stddev_samp(d.peso) FILTER (WHERE d.peso > 0) AS desvio,
                           avg(d.peso) FILTER (WHERE d.peso > 0) AS media, count(*) FILTER (WHERE d.peso > 0) AS pesados
                      FROM dia d JOIN lt ON lt.id = d.lote_id AND lt.ativo GROUP BY d.mes, d.lote_id),
        pontos(indicador, mes, valor) AS (
            SELECT 'lotes', m.mes, (SELECT count(*) FROM lt WHERE lt.desde <= m.fim)::numeric FROM meses m
            UNION ALL SELECT 'animais', m.mes, COALESCE((SELECT sum(n.n) FROM no_lote n WHERE n.mes = m.mes), 0) FROM meses m
            UNION ALL SELECT 'ocupacao', m.mes,
                   100.0 * COALESCE((SELECT sum(n.n) FROM no_lote n JOIN lt ON lt.id = n.lote_id AND lt.capacidade > 0 AND lt.desde <= m.fim WHERE n.mes = m.mes), 0)
                   / NULLIF((SELECT sum(lt.capacidade) FROM lt WHERE lt.ativo AND lt.capacidade > 0 AND lt.desde <= m.fim), 0) FROM meses m
            UNION ALL SELECT 'uniformidade', n.mes, avg(100.0 * n.desvio / n.media) FROM no_lote n WHERE n.pesados >= 3 AND n.media > 0 GROUP BY n.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'pastos' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7)),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        pt AS (SELECT p.id, p.area, p.area * COALESCE(NULLIF(p.capacidade_ua, 0), 1.0) AS capacidade,
                      COALESCE(p.status, '') IN ('resting', 'em_reforma') AS parado, (p.created_at AT TIME ZONE 'America/Sao_Paulo')::date AS desde
                 FROM public.pastos p
                WHERE p.tenant_id = v_t AND p.deleted_at IS NULL AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)),
        cat AS (SELECT a.categoria, avg(a.peso_atual) / 450.0 AS ua FROM public.animais a
                 WHERE a.tenant_id = v_t AND a.deleted_at IS NULL AND a.peso_atual > 0 GROUP BY a.categoria),
        no_pasto AS (SELECT d.mes, d.pasto_id,
                            sum(CASE WHEN d.peso > 0 THEN d.peso / 450.0
                                     ELSE COALESCE(c.ua, CASE WHEN a.categoria ILIKE 'bezerr%' THEN 0.3
                                                              WHEN a.categoria ILIKE 'garrote%' OR a.categoria ILIKE 'novilh%' THEN 0.6
                                                              WHEN a.categoria ILIKE 'touro%' THEN 1.25 ELSE 1.0 END) END) AS ua
                       FROM dia d JOIN pt ON pt.id = d.pasto_id AND d.ativo JOIN public.animais a ON a.id = d.animal_id
                       LEFT JOIN cat c ON c.categoria IS NOT DISTINCT FROM a.categoria
                      GROUP BY d.mes, d.pasto_id),
        uso AS (SELECT m.mes, sum(pt.area) AS area_total,
                       sum(pt.area) FILTER (WHERE pt.area > 0 AND (NOT pt.parado OR n.ua IS NOT NULL)) AS area_em_uso,
                       sum(pt.capacidade) FILTER (WHERE NOT pt.parado OR n.ua IS NOT NULL) AS capacidade, sum(n.ua) AS ua
                  FROM meses m JOIN pt ON pt.desde <= m.fim LEFT JOIN no_pasto n ON n.mes = m.mes AND n.pasto_id = pt.id
                 GROUP BY m.mes),
        pontos(indicador, mes, valor) AS (
            SELECT 'area', u.mes, u.area_total FROM uso u
            UNION ALL SELECT 'lotacao', u.mes, COALESCE(u.ua, 0) / NULLIF(u.area_em_uso, 0) FROM uso u
            UNION ALL SELECT 'capacidade', u.mes, u.capacidade FROM uso u
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'sanidade' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7) x WHERE x.ativo),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        s AS (SELECT x.id, x.animal_id, x.lote_id, x.data_manejo, lower(COALESCE(x.tipo, '')) = 'vacina' AS vacina, x.fazenda_id,
                     GREATEST(COALESCE(x.carencia_dias, 0), COALESCE(x.carencia_abate_dias, 0)) AS carencia
                FROM public.sanidade x
               WHERE x.tenant_id = v_t AND x.deleted_at IS NULL AND x.status = 'REALIZADO' AND x.data_manejo IS NOT NULL),
        alvo AS (
            SELECT s.data_manejo, s.vacina, s.carencia, s.animal_id, NULL::uuid AS lote_id FROM s WHERE s.animal_id IS NOT NULL
            UNION ALL
            SELECT s.data_manejo, s.vacina, s.carencia, sa.animal_id, NULL FROM s JOIN public.sanidade_animais sa ON sa.sanidade_id = s.id
            UNION ALL
            SELECT s.data_manejo, s.vacina, s.carencia, NULL, s.lote_id FROM s
             WHERE s.animal_id IS NULL AND s.lote_id IS NOT NULL
               AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = s.id)),
        marcas AS (
            SELECT d.mes, d.animal_id, bool_or(al.vacina AND al.data_manejo >= d.fim - 365) AS vacinado,
                   bool_or(al.carencia > 0 AND al.data_manejo + al.carencia >= d.fim) AS em_carencia
              FROM dia d JOIN alvo al ON al.data_manejo <= d.fim AND (al.animal_id = d.animal_id OR al.lote_id = d.lote_id)
             GROUP BY d.mes, d.animal_id),
        -- animal nunca pesado conta 450 kg, como no cartão
        reb AS (SELECT d.mes, count(*) AS n,
                       sum(COALESCE(NULLIF(CASE WHEN d.fim = v_hoje THEN a.peso_atual ELSE d.peso_pesagem END, 0), 450) / 450.0) AS ua
                  FROM dia d JOIN public.animais a ON a.id = d.animal_id GROUP BY d.mes),
        pontos(indicador, mes, valor) AS (
            SELECT 'cobertura', b.mes, 100.0 * (SELECT count(*) FROM marcas k WHERE k.mes = b.mes AND k.vacinado) / b.n FROM reb b
            UNION ALL SELECT 'carencia', b.mes, (SELECT count(*) FROM marcas k WHERE k.mes = b.mes AND k.em_carencia)::numeric FROM reb b
            UNION ALL SELECT 'aplicacoes', m.mes, (SELECT count(*) FROM s WHERE s.data_manejo BETWEEN m.mes AND m.fim
                                                    AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id))::numeric FROM meses m
            UNION ALL SELECT 'custo_ua', m.mes,
                   COALESCE((SELECT sum(sa.valor_total_aplicado) FROM public.sanidade_animais sa JOIN s ON s.id = sa.sanidade_id
                              WHERE sa.data_aplicacao BETWEEN m.mes AND m.fim AND (p_fazenda_id IS NULL OR sa.fazenda_id = p_fazenda_id)), 0)
                   / NULLIF(b.ua, 0) FROM meses m JOIN reb b USING (mes)
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'confinamento' THEN
        WITH dia AS MATERIALIZED (SELECT * FROM public.fn_rebanho_no_fim_do_mes(v_t, p_fazenda_id, 7) x WHERE x.ativo),
        meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                    FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        c AS (SELECT x.* FROM public.confinamento x
               WHERE x.tenant_id = v_t AND x.deleted_at IS NULL AND x.data_inicio IS NOT NULL AND (p_fazenda_id IS NULL OR x.fazenda_id = p_fazenda_id)
                 AND (COALESCE(x.status, '') <> 'archived' OR x.data_fim IS NOT NULL)),
        curral AS (SELECT m.mes, m.fim, c.id, c.lote_id, c.data_inicio,
                          COALESCE(NULLIF((SELECT count(*) FROM dia d WHERE d.mes = m.mes AND d.lote_id = c.lote_id), 0),
                                   c.cabecas_entrada, c.capacidade_animais, 0) AS cabecas
                     FROM meses m JOIN c ON c.data_inicio <= m.fim AND (COALESCE(c.status, '') <> 'archived' OR c.data_fim > m.fim)),
        ids AS (SELECT d.mes, d.fim, array_agg(DISTINCT d.animal_id) AS ids FROM dia d JOIN curral k ON k.mes = d.mes AND k.lote_id = d.lote_id GROUP BY d.mes, d.fim),
        trato AS (SELECT k.mes, k.cabecas, k.fim - GREATEST(k.mes, k.data_inicio) + 1 AS dias,
                         (SELECT sum(n.valor_total_consumido) FROM public.nutricao_animais n
                           WHERE n.tenant_id = v_t AND n.lote_id = k.lote_id AND n.data_consumo BETWEEN GREATEST(k.mes, k.data_inicio) AND k.fim) AS custo
                    FROM curral k),
        pontos(indicador, mes, valor) AS (
            SELECT 'animais', m.mes, COALESCE((SELECT sum(k.cabecas) FROM curral k WHERE k.mes = m.mes), 0)::numeric FROM meses m
            UNION ALL SELECT 'currais', m.mes, (SELECT count(*) FROM curral k WHERE k.mes = m.mes)::numeric FROM meses m
            UNION ALL SELECT 'gmd', i.mes, (SELECT sum(g.ganho_kg) / NULLIF(sum(g.dias), 0)::numeric FROM public.fn_gmd_animais(v_t, i.ids, p_data_ref => i.fim) g) FROM ids i
            UNION ALL SELECT 'diaria', t.mes, sum(t.custo) / NULLIF(sum(t.cabecas * t.dias), 0) FROM trato t WHERE t.custo > 0 AND t.cabecas > 0 GROUP BY t.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'reproducao' THEN
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        reb AS MATERIALIZED (SELECT m.mes, x.animal_id FROM meses m
                              JOIN public.fn_rebanho_permanencia(v_t, p_fazenda_id) x ON x.ini <= m.fim AND (x.fim IS NULL OR x.fim > m.fim)),
        ev AS (SELECT e.*, CASE WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Prenha' THEN 'PRENHA'
                                WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Vazia' THEN 'VAZIA'
                                WHEN e.tipo_evento = 'Parto' AND e.resultado = 'Aborto' THEN 'ABORTO'
                                WHEN e.tipo_evento = 'Parto' THEN 'PARTO' END AS tipo
                 FROM public.eventos_reprodutivos e
                WHERE e.tenant_id = v_t AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
                  AND e.animal_id IS NOT NULL AND e.data_evento IS NOT NULL
                  AND (p_fazenda_id IS NULL OR e.fazenda_id = p_fazenda_id)),
        ultimo AS (SELECT DISTINCT ON (m.mes, e.animal_id) m.mes, m.fim, e.*
                     FROM meses m JOIN ev e ON e.tipo IS NOT NULL AND e.data_evento <= m.fim
                     JOIN reb ON reb.mes = m.mes AND reb.animal_id = e.animal_id
                    ORDER BY m.mes, e.animal_id, e.data_evento DESC, e.created_at DESC, e.id DESC),
        prenhas AS (SELECT u.mes, u.fim,
                           COALESCE(u.data_cobertura,
                                    CASE WHEN COALESCE(u.dias_gestacao, 0) > 0 THEN u.data_evento - u.dias_gestacao END,
                                    (SELECT b.data_evento FROM ev b WHERE b.animal_id = u.animal_id AND b.tipo_evento IN ('IATF', 'Monta')
                                        AND b.data_evento BETWEEN u.data_evento - 330 AND u.data_evento ORDER BY b.data_evento DESC LIMIT 1),
                                    u.data_evento) + public.fn_dias_gestacao(a.raca, v_t)::int AS previsao
                      FROM ultimo u JOIN public.animais a ON a.id = u.animal_id WHERE u.tipo = 'PRENHA'),
        exposta AS (SELECT m.mes, m.fim, e.animal_id, max(e.data_evento) AS cob
                      FROM meses m JOIN ev e ON e.tipo_evento IN ('IATF', 'Monta') AND e.data_evento BETWEEN m.fim - 365 AND m.fim - 30
                      JOIN reb ON reb.mes = m.mes AND reb.animal_id = e.animal_id
                     GROUP BY m.mes, m.fim, e.animal_id),
        partos AS (SELECT e.data_evento, e.data_evento - lag(e.data_evento) OVER (PARTITION BY e.animal_id ORDER BY e.data_evento, e.created_at) AS dias
                     FROM ev e WHERE e.tipo = 'PARTO'),
        pontos(indicador, mes, valor) AS (
            SELECT 'prenhez', x.mes, 100.0 * count(*) FILTER (WHERE EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = x.animal_id AND b.tipo = 'PRENHA'
                                                                             AND b.data_evento BETWEEN x.cob AND x.fim)) / count(*)
              FROM exposta x GROUP BY x.mes
            UNION ALL SELECT 'prenhas', m.mes, (SELECT count(*) FROM prenhas p WHERE p.mes = m.mes)::numeric FROM meses m WHERE EXISTS (SELECT 1 FROM ev)
            UNION ALL SELECT 'partos_previstos', m.mes, (SELECT count(*) FROM prenhas p WHERE p.mes = m.mes AND p.previsao BETWEEN m.fim AND m.fim + 30)::numeric
              FROM meses m WHERE EXISTS (SELECT 1 FROM ev)
            UNION ALL SELECT 'intervalo', m.mes, (SELECT avg(p.dias) FROM partos p WHERE p.dias > 0 AND p.data_evento <= m.fim) FROM meses m
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'nutricao' THEN
        -- Mesmas travas de get_nutricao_indicadores: intervalo de 21 dias, trato em 80% dos dias, GMD até 3 kg
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        linhas AS (
            SELECT n.animal_id, n.data_consumo AS dia, n.quantidade_kg AS kg, n.lote_id, n.valor_total_consumido AS valor,
                   n.quantidade_kg * COALESCE(NULLIF(d.percentual_ms, 0), 88) / 100.0
                     * CASE WHEN t.fornecido_kg > 0 THEN GREATEST(0, 1 - COALESCE(t.sobra_kg, 0) / t.fornecido_kg) ELSE 1 END AS ms,
                   COALESCE(d.tipo = 'Total Mix' OR (upper(n.fase) = 'CONFINAMENTO' AND d.tipo IS DISTINCT FROM 'Sal Mineral'), false) AS total
              FROM public.nutricao_animais n
              LEFT JOIN public.dietas d ON d.id = n.dieta_id
              LEFT JOIN public.tratos t ON t.id = n.trato_id
             WHERE n.tenant_id = v_t AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
               AND n.data_consumo > v_mes0 - 90 AND n.data_consumo <= v_hoje),
        por_dia AS (SELECT animal_id, dia, sum(ms) AS ms FROM linhas WHERE total AND animal_id IS NOT NULL AND kg > 0 GROUP BY 1, 2),
        pesos AS (SELECT m.mes, p.animal_id, min(p.data_pesagem) AS ini, max(p.data_pesagem) AS fim,
                         (array_agg(p.peso ORDER BY p.data_pesagem DESC, p.created_at DESC))[1] - (array_agg(p.peso ORDER BY p.data_pesagem, p.created_at))[1] AS ganho
                    FROM meses m JOIN public.pesagens p ON p.tenant_id = v_t AND p.deleted_at IS NULL AND p.peso > 0
                                                       AND p.data_pesagem > m.fim - 90 AND p.data_pesagem <= m.fim
                   WHERE p.animal_id IN (SELECT animal_id FROM por_dia) AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
                   GROUP BY m.mes, p.animal_id),
        pares AS (SELECT w.mes, w.ganho, w.fim - w.ini AS dias, c.ms, c.dias_trato
                    FROM pesos w CROSS JOIN LATERAL (SELECT sum(x.ms) AS ms, count(*) AS dias_trato FROM por_dia x
                                                      WHERE x.animal_id = w.animal_id AND x.dia >= w.ini AND x.dia < w.fim) c
                   WHERE w.fim - w.ini >= 21),
        sup AS (SELECT m.mes, l.animal_id, max(l.dia) - min(l.dia) AS dias,
                       sum(l.kg) - sum(l.kg) FILTER (WHERE l.dia = (SELECT max(y.dia) FROM linhas y WHERE y.animal_id = l.animal_id AND NOT y.total
                                                                       AND y.dia > m.fim - 90 AND y.dia <= m.fim)) AS kg
                  FROM meses m JOIN linhas l ON NOT l.total AND l.animal_id IS NOT NULL AND l.kg > 0 AND l.dia > m.fim - 90 AND l.dia <= m.fim
                 GROUP BY m.mes, l.animal_id),
        pontos(indicador, mes, valor) AS (
            SELECT 'diaria', m.mes, sum(l.valor) / NULLIF(count(DISTINCT (l.animal_id, l.dia)), 0)
              FROM meses m JOIN linhas l ON l.lote_id IS NOT NULL AND l.dia BETWEEN m.mes AND m.fim GROUP BY m.mes
            UNION ALL SELECT 'conversao', p.mes, CASE WHEN sum(p.ganho) > 0 THEN sum(p.ms) / sum(p.ganho) END
              FROM pares p WHERE p.dias_trato >= 0.8 * p.dias AND abs(p.ganho / p.dias) <= 3 GROUP BY p.mes
            UNION ALL SELECT 'consumo_ms', m.mes, sum(x.ms) / count(*) FROM meses m JOIN por_dia x ON x.dia BETWEEN m.mes AND m.fim GROUP BY m.mes
            UNION ALL SELECT 'suplemento', u.mes, 1000 * sum(u.kg) / NULLIF(sum(u.dias), 0) FROM sup u WHERE u.dias > 0 GROUP BY u.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSIF p_area = 'titulos' THEN
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        t AS (SELECT 'pagar' AS lado, c.valor_total AS valor, c.data_vencimento AS venc,
                     LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS desde,
                     CASE WHEN c.status = 'PAGO' THEN COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END AS quitado
                FROM public.contas_pagar c
               WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'PAGO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
              UNION ALL
              SELECT 'receber', c.valor_total, c.data_vencimento,
                     LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date),
                     CASE WHEN c.status = 'RECEBIDO' THEN COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END
                FROM public.contas_receber c
               WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'RECEBIDO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)),
        aberto AS (SELECT t.lado, m.mes, sum(t.valor) AS total, sum(t.valor) FILTER (WHERE t.venc < m.fim) AS vencido,
                          sum(t.valor) FILTER (WHERE t.venc BETWEEN m.fim AND m.fim + 30) AS em_30
                     FROM meses m JOIN t ON t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim) GROUP BY t.lado, m.mes),
        baixas AS (SELECT lower(b.titulo_tipo) AS lado, date_trunc('month', b.data::timestamp)::date AS mes, sum(b.valor) AS valor
                     FROM public.fn_caixa_por_baixa(v_t, p_fazenda_id, v_mes0, v_hoje) b GROUP BY 1, 2),
        lados AS (SELECT DISTINCT lado FROM t),
        pontos(indicador, mes, valor) AS (
            SELECT l.lado || '_' || i.nome, m.mes,
                   COALESCE(CASE i.nome WHEN 'aberto' THEN a.total WHEN 'vencido' THEN a.vencido WHEN 'em_30' THEN a.em_30 ELSE b.valor END, 0)
              FROM lados l CROSS JOIN meses m CROSS JOIN (VALUES ('aberto'), ('vencido'), ('em_30'), ('baixado')) i(nome)
              LEFT JOIN aberto a ON a.lado = l.lado AND a.mes = m.mes
              LEFT JOIN baixas b ON b.lado = l.lado AND b.mes = m.mes
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 2)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;

    ELSE -- caixa
        WITH meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, v_hoje) AS fim
                         FROM generate_series(v_mes0::timestamp, v_hoje::timestamp, interval '1 month') g),
        -- mesma regra de fazenda do saldo consolidado
        cb AS (SELECT c.* FROM public.contas_bancarias c
                WHERE c.tenant_id = v_t AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id OR COALESCE(c.is_global, false)
                                             OR (c.unidade_id IS NOT NULL AND c.unidade_id = v_uni)
                                             OR (c.fazenda_id IS NULL AND c.unidade_id IS NULL))),
        mv AS (SELECT x.conta_bancaria_id, x.data, CASE WHEN x.tipo = 'CREDITO' THEN x.valor ELSE -x.valor END AS v,
                      x.transferencia_id IS NULL AND COALESCE(x.origem, '') <> 'SALDO_INICIAL' AS fluxo,
                      CASE WHEN x.tipo = 'DEBITO' AND x.origem IS DISTINCT FROM 'ESTORNO' THEN x.valor
                           WHEN x.tipo = 'CREDITO' AND x.origem IS NOT DISTINCT FROM 'ESTORNO' THEN -x.valor ELSE 0 END AS saida
                 FROM public.movimentos_bancarios x JOIN cb ON cb.id = x.conta_bancaria_id
                WHERE x.tenant_id = v_t AND x.data >= v_mes0),
        -- título antigo já quitado, sem baixa nem movimento no extrato: entra pelo valor cheio, como no cartão
        legado AS (SELECT q.tipo, q.quitado, q.valor FROM (
                      SELECT 'RECEBER' AS tipo, c.id, COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) AS quitado,
                             COALESCE(c.valor_baixado, c.valor_total) AS valor
                        FROM public.contas_receber c WHERE c.tenant_id = v_t AND c.status = 'RECEBIDO' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
                      UNION ALL
                      SELECT 'PAGAR', c.id, COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento),
                             COALESCE(c.valor_baixado, c.valor_total)
                        FROM public.contas_pagar c WHERE c.tenant_id = v_t AND c.status = 'PAGO' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)) q
                    WHERE q.quitado BETWEEN v_mes0 AND v_hoje
                      AND NOT EXISTS (SELECT 1 FROM public.titulos_baixas z WHERE z.titulo_tipo = q.tipo AND z.titulo_id = q.id)
                      AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios z WHERE z.titulo_tipo = q.tipo AND z.titulo_id = q.id)),
        t AS (SELECT 'P' AS lado, c.valor_total AS valor, c.data_vencimento AS venc, LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS desde,
                     CASE WHEN c.status = 'PAGO' THEN COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END AS quitado
                FROM public.contas_pagar c WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'PAGO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
              UNION ALL
              SELECT 'R', c.valor_total, c.data_vencimento, LEAST(c.data_emissao, (c.created_at AT TIME ZONE 'America/Sao_Paulo')::date),
                     CASE WHEN c.status = 'RECEBIDO' THEN COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) END
                FROM public.contas_receber c WHERE c.tenant_id = v_t AND c.status IN ('PENDENTE', 'RECEBIDO') AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)),
        bx AS (SELECT b.titulo_tipo, b.data, b.valor FROM public.fn_caixa_por_baixa(v_t, p_fazenda_id, v_mes0 - 90, v_hoje) b),
        base AS (
            SELECT m.mes, m.fim,
                   (SELECT count(*) FROM cb WHERE (cb.created_at AT TIME ZONE 'America/Sao_Paulo')::date <= m.fim) AS contas,
                   (SELECT sum(cb.saldo_atual) FROM cb) - COALESCE((SELECT sum(mv.v) FROM mv WHERE mv.data > m.fim), 0) AS saldo,
                   COALESCE((SELECT sum(mv.v) FROM mv WHERE mv.fluxo AND mv.data BETWEEN m.mes AND m.fim), 0)
                     + COALESCE((SELECT sum(CASE WHEN g.tipo = 'RECEBER' THEN g.valor ELSE -g.valor END) FROM legado g WHERE g.quitado BETWEEN m.mes AND m.fim), 0) AS resultado,
                   COALESCE((SELECT sum(mv.saida) FROM mv WHERE mv.fluxo AND mv.data BETWEEN m.mes AND m.fim), 0)
                     + COALESCE((SELECT sum(g.valor) FROM legado g WHERE g.tipo = 'PAGAR' AND g.quitado BETWEEN m.mes AND m.fim), 0) AS saiu,
                   COALESCE((SELECT sum(bx.valor) FROM bx WHERE bx.titulo_tipo = 'PAGAR' AND bx.data BETWEEN m.fim - 90 AND m.fim), 0) AS pago_90,
                   COALESCE((SELECT sum(bx.valor) FROM bx WHERE bx.titulo_tipo = 'RECEBER' AND bx.data BETWEEN m.fim - 90 AND m.fim), 0) AS recebido_90,
                   COALESCE((SELECT sum(t.valor) FROM t WHERE t.lado = 'P' AND t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim)), 0) AS pagar,
                   COALESCE((SELECT sum(t.valor) FROM t WHERE t.lado = 'P' AND t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim) AND t.venc <= m.fim + 30), 0) AS pagar_30,
                   COALESCE((SELECT sum(t.valor) FROM t WHERE t.lado = 'R' AND t.desde <= m.fim AND (t.quitado IS NULL OR t.quitado > m.fim)), 0) AS receber
              FROM meses m),
        pontos(indicador, mes, valor) AS (
            SELECT 'saldo', b.mes, b.saldo FROM base b WHERE b.contas > 0
            UNION ALL SELECT 'resultado_mes', b.mes, b.resultado FROM base b
            UNION ALL SELECT 'folego', b.mes, GREATEST(0, b.saldo - b.pagar_30) / b.saiu FROM base b WHERE b.contas > 0 AND b.saiu > 0
            UNION ALL SELECT 'resultado_90', b.mes, b.recebido_90 - b.pago_90 FROM base b
            UNION ALL SELECT 'autonomia', b.mes, b.saldo / (b.pago_90 / 3) FROM base b WHERE b.contas > 0 AND b.pago_90 > 0
            UNION ALL SELECT 'folga', b.mes, (b.saldo + b.receber) / b.pagar FROM base b WHERE b.contas > 0 AND b.pagar > 0
            UNION ALL SELECT 'cpv', v.mes, v.cpv_total FROM public.vw_frota_cpv_vendidos v WHERE v.tenant_id = v_t AND v.mes BETWEEN v_mes0 AND v_hoje
        )
        SELECT jsonb_object_agg(q.indicador, q.serie) INTO r FROM (
            SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', round(valor, 4)) ORDER BY mes) AS serie
              FROM pontos WHERE valor IS NOT NULL GROUP BY indicador) q;
    END IF;

    RETURN COALESCE(r, '{}'::jsonb);
END
$function$;

revoke all on function public.indicadores_historico(text, uuid) from public, anon;
grant execute on function public.indicadores_historico(text, uuid) to authenticated, service_role;

-- Administração: SECURITY INVOKER de propósito. Quem decide o que cada um vê da auditoria e das aprovações
-- são as políticas das tabelas; a função só agrupa por mês o que a pessoa já pode ler.
create or replace function public.indicadores_historico_admin()
returns jsonb
language sql
stable
security invoker
set search_path to 'public'
as $function$
    WITH eu AS (SELECT auth_helpers.get_tenant_efetivo() AS t, public.fn_hoje_tenant() AS hoje),
    meses AS (SELECT g::date AS mes, LEAST((g + interval '1 month')::date - 1, eu.hoje) AS fim
                FROM eu, generate_series(date_trunc('month', eu.hoje::timestamp) - interval '6 months', eu.hoje::timestamp, interval '1 month') g),
    logs AS (SELECT date_trunc('month', l.created_at AT TIME ZONE 'America/Sao_Paulo')::date AS mes, count(*) AS n,
                    count(*) FILTER (WHERE l.action = 'INSERT') AS ins, count(*) FILTER (WHERE l.action = 'UPDATE') AS alt,
                    count(*) FILTER (WHERE l.action = 'DELETE') AS exc
               FROM public.audit_logs l
              WHERE l.tenant_id = (SELECT t FROM eu)
                AND l.created_at >= (SELECT min(mes) FROM meses)::timestamp AT TIME ZONE 'America/Sao_Paulo'
              GROUP BY 1),
    pontos(indicador, mes, valor) AS (
        SELECT i.nome, m.mes, COALESCE(CASE i.nome WHEN 'registros' THEN l.n WHEN 'inclusoes' THEN l.ins WHEN 'alteracoes' THEN l.alt ELSE l.exc END, 0)
          FROM meses m CROSS JOIN (VALUES ('registros'), ('inclusoes'), ('alteracoes'), ('exclusoes')) i(nome) LEFT JOIN logs l ON l.mes = m.mes
        UNION ALL
        SELECT 'aprovacoes', m.mes, (SELECT count(*) FROM public.approval_queue q
                                      WHERE q.tenant_id = (SELECT t FROM eu) AND (q.created_at AT TIME ZONE 'America/Sao_Paulo')::date <= m.fim
                                        AND (q.status = 'pending' OR (COALESCE(q.approved_at, q.updated_at) AT TIME ZONE 'America/Sao_Paulo')::date > m.fim))
          FROM meses m
        UNION ALL
        SELECT 'usuarios', m.mes, (SELECT count(*) FROM public.profiles_view p
                                    WHERE p.tenant_id = (SELECT t FROM eu) AND p.status IS DISTINCT FROM 'inactive'
                                      AND (p.created_at AT TIME ZONE 'America/Sao_Paulo')::date <= m.fim)
          FROM meses m
    )
    SELECT COALESCE(jsonb_object_agg(q.indicador, q.serie), '{}'::jsonb) FROM (
        SELECT indicador, jsonb_agg(jsonb_build_object('mes', to_char(mes, 'YYYY-MM'), 'valor', valor) ORDER BY mes) AS serie
          FROM pontos GROUP BY indicador) q;
$function$;

revoke all on function public.indicadores_historico_admin() from public, anon;
grant execute on function public.indicadores_historico_admin() to authenticated, service_role;

notify pgrst, 'reload schema';
