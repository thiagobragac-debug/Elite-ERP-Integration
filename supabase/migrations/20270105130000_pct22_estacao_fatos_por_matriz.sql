-- ============================================================================
-- PCT-22 / REP-02 e REP-06 — O que aconteceu com cada matriz exposta na estação
-- ----------------------------------------------------------------------------
-- estacao_monta_fatos(estação) devolve UMA linha por matriz exposta: inseminações, último toque válido,
-- de qual cobertura é a prenhez, parto, crias e desmama. Os indicadores (prenhez, concepção, natalidade,
-- desmama, kg por vaca exposta) e as quebras por categoria, lote, touro e inseminador são somas dessas
-- linhas, feitas em src/utils/estacaoMonta.ts (com testes).
-- Regras:
--   toque válido = último Prenha/Vazia depois da última cobertura da janela (ou da entrada) e até o
--     menor entre fim + 150 dias e a véspera da próxima cobertura depois do fim (REP-01);
--   parto da estação = primeiro parto depois do toque positivo (ou, sem toque, a partir de 240 dias do
--     início) e até fim + 310 dias, antes da próxima cobertura depois do fim.
-- Somente leitura. Idempotente.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.estacao_monta_fatos(p_estacao_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_est public.estacoes_monta%ROWTYPE;
    v_mat jsonb;
    v_tou jsonb;
BEGIN
    v_est := public.fn_estacao_monta_autoriza(p_estacao_id, 'read');

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', m.id, 'animal_id', m.animal_id, 'brinco', a.brinco, 'raca', a.raca,
               'categoria', m.categoria_na_entrada, 'lote_id', m.lote_id_na_entrada, 'lote', l.nome,
               'data_entrada', m.data_entrada, 'data_saida', m.data_saida, 'motivo_saida', m.motivo_saida,
               'origem', m.origem,
               'status_animal', a.status, 'baixa_data', a.baixa_data,
               'partos_antes', h.partos, 'ultimo_parto_antes', h.ultimo,
               'data_nascimento', CASE WHEN a.data_nascimento_estimada THEN NULL ELSE a.data_nascimento END,
               'inseminacoes', COALESCE(i.lista, '[]'::jsonb),
               'ultima_cobertura', cob.ultima,
               'toque', t.resultado, 'toque_data', t.data_evento,
               'toque_prenha_data', pp.data_evento,
               'concepcao', g.concepcao,
               'prenhez_evento_id', g.evento_id, 'prenhez_tipo', g.tipo_evento,
               'prenhez_touro', g.touro, 'prenhez_partida', g.partida, 'prenhez_tecnico', g.tecnico,
               'parto_data', p.data_evento, 'parto_resultado', p.resultado,
               'crias_vivas', p.vivas, 'crias_mortas', p.mortas,
               'crias_desmamadas', COALESCE(c.desmamadas, 0), 'crias_mortas_ate_desmama', COALESCE(c.mortas, 0),
               'crias_ao_pe', COALESCE(c.ao_pe, 0), 'crias_desmamadas_com_peso', COALESCE(c.com_peso, 0),
               'kg_desmamado', COALESCE(c.kg, 0), 'kg_ajustado_205', COALESCE(c.kg205, 0)
           ) ORDER BY a.brinco), '[]'::jsonb)
      INTO v_mat
      FROM estacao_monta_matrizes m
      JOIN animais a ON a.id = m.animal_id
      LEFT JOIN lotes l ON l.id = m.lote_id_na_entrada
      -- histórico antes de entrar: novilha, primípara ou multípara
      LEFT JOIN LATERAL (
          SELECT count(*) AS partos, max(x.data_evento) AS ultimo FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento = 'Parto'
             AND COALESCE(x.resultado, '') <> 'Aborto' AND x.data_evento < m.data_entrada) h ON true
      -- coberturas na janela e a próxima depois do fim
      LEFT JOIN LATERAL (
          SELECT max(x.data_evento) FILTER (WHERE x.data_evento BETWEEN v_est.data_inicio AND v_est.data_fim) AS ultima,
                 min(x.data_evento) FILTER (WHERE x.data_evento > v_est.data_fim) AS proxima
            FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento IN ('IATF', 'Monta')) cob ON true
      LEFT JOIN LATERAL (
          SELECT x.resultado, x.data_evento FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed'
             AND x.tipo_evento = 'Palpação' AND x.resultado IN ('Prenha', 'Vazia')
             AND x.data_evento > COALESCE(cob.ultima, m.data_entrada)
             AND x.data_evento <= LEAST(v_est.data_fim + 150, COALESCE(cob.proxima - 1, v_est.data_fim + 150))
           ORDER BY x.data_evento DESC, x.created_at DESC LIMIT 1) t ON true
      -- último toque positivo da estação (mesmo que depois tenha perdido a prenhez)
      LEFT JOIN LATERAL (
          SELECT x.data_evento, x.dias_gestacao, x.data_cobertura FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed'
             AND x.tipo_evento = 'Palpação' AND x.resultado = 'Prenha'
             AND x.data_evento > m.data_entrada
             AND x.data_evento <= LEAST(v_est.data_fim + 150, COALESCE(cob.proxima - 1, v_est.data_fim + 150))
           ORDER BY x.data_evento DESC, x.created_at DESC LIMIT 1) pp ON true
      LEFT JOIN LATERAL (
          SELECT x.id, x.data_evento, x.resultado,
                 COALESCE(x.crias_vivas, CASE WHEN x.resultado IN ('Aborto', 'Natimorto') THEN 0 ELSE 1 END) AS vivas,
                 COALESCE(x.crias_mortas, CASE WHEN x.resultado = 'Natimorto' THEN 1 ELSE 0 END) AS mortas
            FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento = 'Parto'
             AND x.data_evento > CASE
                   WHEN pp.data_evento IS NOT NULL THEN pp.data_evento
                   WHEN x.resultado = 'Aborto' THEN COALESCE(cob.ultima, m.data_entrada)
                   ELSE v_est.data_inicio + 240 END
             AND x.data_evento <= v_est.data_fim + 310
             AND (cob.proxima IS NULL OR x.data_evento < cob.proxima)
           ORDER BY x.data_evento LIMIT 1) p ON true
      -- de qual cobertura é a gestação (toque positivo; sem toque, conta a gestação da raça a partir do parto)
      LEFT JOIN LATERAL public.fn_cobertura_da_gestacao(
          v_est.tenant_id, m.animal_id,
          COALESCE(pp.data_evento, p.data_evento),
          CASE WHEN pp.data_evento IS NOT NULL THEN pp.dias_gestacao
               WHEN p.resultado = 'Aborto' THEN NULL
               ELSE public.fn_dias_gestacao(a.raca, v_est.tenant_id) END,
          pp.data_cobertura) g ON COALESCE(pp.data_evento, p.data_evento) IS NOT NULL
      LEFT JOIN LATERAL (
          SELECT jsonb_agg(jsonb_build_object(
                     'id', x.id, 'data', x.data_evento, 'touro', NULLIF(btrim(COALESCE(x.touro, '')), ''),
                     'partida', NULLIF(btrim(COALESCE(x.partida_semen, '')), ''),
                     'tecnico', NULLIF(btrim(COALESCE(x.tecnico, '')), '')) ORDER BY x.data_evento, x.created_at) AS lista
            FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento = 'IATF'
             AND x.data_evento BETWEEN v_est.data_inicio AND v_est.data_fim) i ON true
      LEFT JOIN LATERAL (
          SELECT count(*) FILTER (WHERE k.data_desmama IS NOT NULL) AS desmamadas,
                 count(*) FILTER (WHERE k.data_desmama IS NOT NULL AND k.peso_desmama IS NOT NULL) AS com_peso,
                 count(*) FILTER (WHERE k.data_desmama IS NULL AND upper(COALESCE(k.status, '')) = 'MORTO') AS mortas,
                 count(*) FILTER (WHERE k.data_desmama IS NULL AND upper(COALESCE(k.status, '')) IN ('ATIVO', 'QUARENTENA')) AS ao_pe,
                 sum(k.peso_desmama) FILTER (WHERE k.data_desmama IS NOT NULL) AS kg,
                 sum(k.peso_ajustado_205) FILTER (WHERE k.data_desmama IS NOT NULL) AS kg205
            FROM animais k
           WHERE k.parto_evento_id = p.id AND k.tenant_id = v_est.tenant_id AND k.deleted_at IS NULL) c ON true
     WHERE m.estacao_id = v_est.id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', t.id, 'animal_id', t.animal_id, 'identificacao', t.identificacao,
               'lote_id', t.lote_id, 'lote', l.nome, 'data_entrada', t.data_entrada, 'data_saida', t.data_saida)
               ORDER BY l.nome NULLS FIRST, t.data_entrada, t.identificacao), '[]'::jsonb)
      INTO v_tou
      FROM estacao_monta_touros t LEFT JOIN lotes l ON l.id = t.lote_id
     WHERE t.estacao_id = v_est.id;

    RETURN jsonb_build_object('matrizes', v_mat, 'touros', v_tou);
END;
$function$;

REVOKE ALL ON FUNCTION public.estacao_monta_fatos(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estacao_monta_fatos(uuid) TO authenticated, service_role;
