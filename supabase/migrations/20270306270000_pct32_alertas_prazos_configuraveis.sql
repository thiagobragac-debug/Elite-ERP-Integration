-- PCT-32 (REP-13): limites dos alertas reprodutivos configuráveis na fazenda (configuracoes.pecuaria), mesmos valores na tela e no servidor.
-- reproducao_painel recriada da definição viva; só os 4 números fixos viraram parâmetros (padrões iguais aos antigos: 15, 30, 21, 60).
-- Aplicar com: npx supabase db query --linked -f <este arquivo> (nunca db push).
CREATE OR REPLACE FUNCTION public.reproducao_painel(p_fazenda_id uuid DEFAULT NULL::uuid, p_busca text DEFAULT NULL::text, p_perto_parto boolean DEFAULT false, p_limite integer DEFAULT 20, p_offset integer DEFAULT 0, p_event_ids uuid[] DEFAULT '{}'::uuid[], p_hoje date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := COALESCE(p_hoje, public.fn_hoje_tenant());
    v_cfg jsonb;
    v_gest_over jsonb;
    v_alertar boolean := true;
    v_tem_estacao boolean;
    v_estacao_atual boolean;
    v_res jsonb;
    v_d_parto int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaPartoProximo', 1, 60, 15)::int;
    v_d_diag  int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaDiagnosticoPendente', 15, 90, 30)::int;
    v_d_vazia int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaVaziaSemCobertura', 7, 120, 21)::int;
    v_d_pos   int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaPosPartoSemCobertura', 15, 180, 60)::int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(p_fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    -- Dias de gestação editados pela fazenda (primeira fazenda do tenant, como fetchParametrosPecuaria).
    SELECT f.configuracoes->'pecuaria'->'gestacaoPorRaca' INTO v_gest_over
      FROM fazendas f WHERE f.tenant_id = v_tenant ORDER BY f.created_at ASC, f.id ASC LIMIT 1;
    v_gest_over := COALESCE(v_gest_over, '{}'::jsonb);
    IF jsonb_typeof(v_gest_over) <> 'object' THEN v_gest_over := '{}'::jsonb; END IF;

    -- REP-17: com estações cadastradas, "sem recobertura" só vale com uma estação em andamento.
    SELECT count(*) > 0, COALESCE(bool_or(e.data_inicio <= v_hoje AND (e.data_fim IS NULL OR e.data_fim >= v_hoje)), false)
      INTO v_tem_estacao, v_estacao_atual
      FROM estacoes_monta e
     WHERE e.deleted_at IS NULL
       AND ((p_fazenda_id IS NOT NULL AND e.fazenda_id = p_fazenda_id) OR (p_fazenda_id IS NULL AND e.tenant_id = v_tenant));
    IF v_tem_estacao THEN v_alertar := v_estacao_atual; END IF;

    WITH
    gest(raca_norm, dias) AS (
        SELECT lower(translate(k, 'áàâãäéèêëíìîïóòôõöúùûüçÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ', 'aaaaaeeeeiiiiooooouuuucAAAAAEEEEIIIIOOOOOUUUUC')), (v)::numeric
          FROM jsonb_each_text(v_gest_over) AS t(k, v)
         WHERE v ~ '^[0-9]+(\.[0-9]+)?$' AND v::numeric BETWEEN 250 AND 320
    ),
    ref(raca_norm, dias) AS (
        VALUES ('nelore',290),('gir',289),('guzera',289),('brahman',292),('tabapua',289),('indubrasil',290),('sindi',288),
               ('angus',283),('hereford',285),('charoles',287),('limousin',289),('simental',287),('senepol',285),
               ('brangus',287),('braford',288),('santa gertrudis',289),('cruzado (corte)',286),
               ('girolando',281),('holandes',279),('jersey',279),('pardo-suico',284)
    ),
    ev AS (
        SELECT e.id, e.animal_id, e.tipo_evento, e.resultado, e.data_evento, e.dias_gestacao, e.data_cobertura, e.created_at,
               a.brinco, a.status AS animal_status, a.deleted_at AS animal_deleted,
               lower(translate(btrim(COALESCE(a.raca, '')), 'áàâãäéèêëíìîïóòôõöúùûüçÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ', 'aaaaaeeeeiiiiooooouuuucAAAAAEEEEIIIIOOOOOUUUUC')) AS raca_norm,
               CASE
                 WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Prenha' THEN 'PRENHA'
                 WHEN e.tipo_evento = 'Palpação' AND e.resultado = 'Vazia' THEN 'VAZIA'
                 WHEN e.tipo_evento = 'Parto' AND e.resultado = 'Aborto' THEN 'ABORTO'
                 WHEN e.tipo_evento = 'Parto' THEN 'PARTO'
               END AS tipo,
               row_number() OVER (PARTITION BY e.animal_id ORDER BY e.data_evento NULLS FIRST, e.created_at, e.id) AS ord,
               (a.deleted_at IS NULL AND upper(COALESCE(a.status, 'ATIVO')) IN ('ATIVO', 'QUARENTENA')) AS animal_ativo
          FROM eventos_reprodutivos e
          JOIN animais a ON a.id = e.animal_id
         WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
           AND e.animal_id IS NOT NULL
           AND (p_fazenda_id IS NULL OR e.fazenda_id = p_fazenda_id)
           AND auth_helpers.pode_fazenda(e.fazenda_id)
    ),
    ev2 AS (
        SELECT ev.*, COALESCE((SELECT g.dias FROM gest g WHERE g.raca_norm = ev.raca_norm LIMIT 1),
                              (SELECT r.dias FROM ref r WHERE r.raca_norm = ev.raca_norm LIMIT 1), 285) AS gest_dias
          FROM ev
    ),
    conc AS (
        SELECT ev2.*,
               row_number() OVER (PARTITION BY animal_id ORDER BY ord) AS cord,
               lead(tipo) OVER (PARTITION BY animal_id ORDER BY ord) AS prox_tipo,
               lead(data_evento) OVER (PARTITION BY animal_id ORDER BY ord) AS prox_data
          FROM ev2 WHERE tipo IS NOT NULL
    ),
    prenhas AS (
        SELECT c.*,
               x.concepcao, x.estimada,
               (CASE WHEN c.prox_tipo IS NULL THEN 'ATIVA' WHEN c.prox_tipo = 'PARTO' THEN 'PARTO' WHEN c.prox_tipo = 'ABORTO' THEN 'ABORTO'
                     WHEN c.prox_tipo = 'VAZIA' THEN 'REVERTIDA' ELSE 'RECONFIRMADA' END) AS situacao
          FROM conc c
          CROSS JOIN LATERAL (
              SELECT CASE
                       WHEN c.data_cobertura IS NOT NULL THEN c.data_cobertura
                       WHEN c.data_evento IS NOT NULL AND COALESCE(c.dias_gestacao, 0) > 0 THEN c.data_evento - c.dias_gestacao::int
                       WHEN c.data_evento IS NOT NULL THEN COALESCE(
                           (SELECT b.data_evento FROM ev b
                             WHERE b.animal_id = c.animal_id AND b.tipo_evento IN ('IATF', 'Monta')
                               AND b.data_evento IS NOT NULL AND b.data_evento <= c.data_evento AND c.data_evento - b.data_evento <= 330
                             ORDER BY b.ord DESC LIMIT 1), c.data_evento)
                     END AS concepcao,
                     (c.data_cobertura IS NULL AND c.data_evento IS NOT NULL AND COALESCE(c.dias_gestacao, 0) <= 0
                      AND NOT EXISTS (SELECT 1 FROM ev b
                             WHERE b.animal_id = c.animal_id AND b.tipo_evento IN ('IATF', 'Monta')
                               AND b.data_evento IS NOT NULL AND b.data_evento <= c.data_evento AND c.data_evento - b.data_evento <= 330)) AS estimada
          ) x
         WHERE c.tipo = 'PRENHA'
    ),
    info AS (
        SELECT p.id, p.animal_id, p.brinco, p.animal_ativo, p.situacao, p.data_evento, p.estimada,
               CASE WHEN p.prox_tipo IS NOT NULL THEN p.prox_data END AS data_desfecho,
               p.concepcao + p.gest_dias::int AS previsao,
               CASE WHEN p.concepcao IS NULL THEN 0 ELSE greatest(0, v_hoje - p.concepcao) END AS dias_gest,
               CASE WHEN p.concepcao IS NULL THEN 0 ELSE least(100, greatest(0, v_hoje - p.concepcao)::numeric / p.gest_dias * 100) END AS progresso,
               (p.situacao = 'ATIVA' AND p.concepcao IS NOT NULL AND p.concepcao + p.gest_dias::int < v_hoje) AS atrasada
          FROM prenhas p
    ),
    ativas AS (SELECT * FROM info WHERE situacao = 'ATIVA' AND animal_ativo),
    ativas_f AS (
        SELECT * FROM ativas
         WHERE (p_busca IS NULL OR btrim(p_busca) = '' OR lower(COALESCE(brinco, '')) LIKE '%' || lower(btrim(p_busca)) || '%')
           AND (NOT p_perto_parto OR (progresso > 80 AND progresso < 100))
    ),
    -- último conclusivo, última cobertura e última palpação duvidosa por matriz ATIVA
    por_animal AS (
        SELECT a.animal_id, max(a.brinco) AS brinco,
               (SELECT c.tipo FROM conc c WHERE c.animal_id = a.animal_id ORDER BY c.cord DESC LIMIT 1) AS ult_tipo,
               (SELECT c.data_evento FROM conc c WHERE c.animal_id = a.animal_id ORDER BY c.cord DESC LIMIT 1) AS ult_data,
               (SELECT b.data_evento FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento IN ('IATF', 'Monta') ORDER BY b.ord DESC LIMIT 1) AS cob_data,
               (SELECT b.data_evento FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento = 'Palpação' AND b.resultado = 'Duvidosa' ORDER BY b.ord DESC LIMIT 1) AS duv_data,
               EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento = 'Palpação' AND b.resultado = 'Duvidosa') AS tem_duv,
               EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = a.animal_id AND b.tipo_evento IN ('IATF', 'Monta')) AS tem_cob
          FROM ev a WHERE a.animal_ativo GROUP BY a.animal_id
    ),
    flags AS (
        SELECT pa.*,
               (pa.tem_duv AND (pa.ult_tipo IS NULL OR COALESCE(pa.ult_data::text, '') < COALESCE(pa.duv_data::text, ''))
                AND pa.duv_data IS NOT NULL AND v_hoje - pa.duv_data <= 120) AS pede_retoque
          FROM por_animal pa
    ),
    alertas AS (
        SELECT 'PARTO_ATRASADO' AS tipo, i.animal_id, COALESCE(i.brinco, '—') AS brinco, (v_hoje - i.previsao) AS dias, i.data_evento AS data
          FROM ativas i WHERE i.previsao IS NOT NULL AND i.previsao < v_hoje
        UNION ALL
        SELECT 'PARTO_PROXIMO', i.animal_id, COALESCE(i.brinco, '—'), (i.previsao - v_hoje), i.data_evento
          FROM ativas i WHERE i.previsao IS NOT NULL AND i.previsao >= v_hoje AND i.previsao - v_hoje <= v_d_parto
        UNION ALL
        SELECT 'RETOQUE', f.animal_id, COALESCE(f.brinco, '—'), greatest(0, v_hoje - f.duv_data), f.duv_data
          FROM flags f WHERE f.pede_retoque
        UNION ALL
        SELECT 'DIAGNOSTICO_PENDENTE', f.animal_id, COALESCE(f.brinco, '—'), (v_hoje - f.cob_data), f.cob_data
          FROM flags f
         WHERE NOT f.pede_retoque AND f.cob_data IS NOT NULL
           AND (f.ult_tipo IS NULL OR COALESCE(f.ult_data::text, '') < f.cob_data::text)
           AND v_hoje - f.cob_data BETWEEN v_d_diag AND 120
        UNION ALL
        SELECT 'SEM_RECOBERTURA', f.animal_id, COALESCE(f.brinco, '—'), (v_hoje - f.ult_data), f.ult_data
          FROM flags f
         WHERE v_alertar AND f.ult_tipo IS NOT NULL AND f.ult_tipo <> 'PRENHA' AND f.ult_data IS NOT NULL
           AND NOT (f.cob_data IS NOT NULL AND f.cob_data >= f.ult_data)
           AND v_hoje - f.ult_data > CASE WHEN f.ult_tipo = 'VAZIA' THEN v_d_vazia ELSE v_d_pos END
    ),
    intervalos AS (
        SELECT (c.data_evento - lag(c.data_evento) OVER (PARTITION BY c.animal_id ORDER BY c.cord)) AS dias
          FROM conc c WHERE c.tipo = 'PARTO'
    ),
    iv AS (SELECT dias FROM intervalos WHERE dias IS NOT NULL AND dias > 0),
    expostas AS (
        SELECT b.animal_id, max(b.data_evento) AS cob
          FROM ev b
         WHERE b.animal_ativo AND b.tipo_evento IN ('IATF', 'Monta') AND b.data_evento IS NOT NULL
           AND b.data_evento <= v_hoje - 30 AND b.data_evento >= v_hoje - 365
         GROUP BY b.animal_id
    ),
    expostas_p AS (
        SELECT x.animal_id FROM expostas x
         WHERE EXISTS (SELECT 1 FROM ev b WHERE b.animal_id = x.animal_id AND b.tipo_evento = 'Palpação' AND b.resultado = 'Prenha'
                          AND b.data_evento >= x.cob)
    ),
    pagina AS (
        SELECT * FROM ativas_f
         ORDER BY previsao NULLS LAST, id
         OFFSET greatest(p_offset, 0) LIMIT greatest(least(p_limite, 200), 0)
    ),
    por_evento AS (
        SELECT * FROM info WHERE id = ANY(COALESCE(p_event_ids, '{}'::uuid[]))
    )
    SELECT jsonb_build_object(
        'hoje', v_hoje,
        'alertar_sem_recobertura', v_alertar,
        'total_eventos', (SELECT count(*) FROM ev),
        'ultimo_evento', (SELECT max(data_evento) FROM ev),
        'total_prenhas', (SELECT count(*) FROM ativas),
        'vazias', (SELECT count(*) FROM por_animal WHERE ult_tipo = 'VAZIA'),
        'partos_proximos_30d', (SELECT count(*) FROM ativas WHERE previsao IS NOT NULL AND previsao >= v_hoje AND previsao <= v_hoje + 30),
        'atrasadas', (SELECT count(*) FROM ativas WHERE atrasada),
        'intervalo_entre_partos', (SELECT CASE WHEN count(*) > 0 THEN jsonb_build_object('dias', round(avg(dias))::int, 'amostra', count(*)) END FROM iv),
        'expostas', (SELECT count(*) FROM expostas),
        'expostas_prenhas', (SELECT count(*) FROM expostas_p),
        'alertas', COALESCE((SELECT jsonb_agg(jsonb_build_object('tipo', tipo, 'animal_id', animal_id, 'brinco', brinco, 'dias', dias, 'data', data)) FROM alertas), '[]'::jsonb),
        'ativas_total', (SELECT count(*) FROM ativas_f),
        'ativas_pagina', COALESCE((SELECT jsonb_agg(jsonb_build_object(
              'id', id, 'animal_id', animal_id, 'brinco', brinco, 'previsao_parto', previsao, 'dias_gestacao', dias_gest,
              'progresso', round(progresso, 2), 'atrasada', atrasada, 'concepcao_estimada', estimada) ORDER BY previsao NULLS LAST, id) FROM pagina), '[]'::jsonb),
        'por_evento', COALESCE((SELECT jsonb_object_agg(id::text, jsonb_build_object(
              'situacao', situacao, 'data_desfecho', data_desfecho, 'previsao_parto', previsao, 'dias_gestacao', dias_gest,
              'progresso', round(progresso, 2), 'atrasada', atrasada, 'concepcao_estimada', estimada)) FROM por_evento), '{}'::jsonb),
        'por_dia', COALESCE((SELECT jsonb_agg(jsonb_build_object('d', d, 'n', n) ORDER BY d) FROM (SELECT data_evento AS d, count(*) AS n FROM ev WHERE data_evento IS NOT NULL GROUP BY data_evento) q), '[]'::jsonb)
    ) INTO v_res;

    RETURN v_res;
END;
$function$;
