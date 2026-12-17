-- PCT-32 REP-23: ficha reprodutiva do animal.
--   Femea: situacao, partos, ultimo parto, intervalo entre partos (medio e ultimo), dias em aberto, previsao de parto e crias
--          (brinco, sexo, nascimento, peso ao nascer, peso a desmama, ajustado 205, status).
--   Macho reprodutor: coberturas, prenhas, vazias, taxa de concepcao e filhos.
-- Funcao nova (somente leitura); anon sem acesso; respeita modulo e fazenda do chamador.
BEGIN;

CREATE OR REPLACE FUNCTION public.animal_ficha_reprodutiva(p_animal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_an RECORD;
    v_hoje date := public.fn_hoje_tenant();
    v_res jsonb;
    v_ult_parto date; v_ult_palp_data date; v_ult_palp_res text; v_ult_cob date; v_conc_cob date;
    v_sit text := 'SEM_HISTORICO'; v_prev date; v_aberto int;
    v_partos int; v_iep_medio numeric; v_iep_ultimo int; v_crias jsonb; v_kg_desm numeric; v_n_desm int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
    END IF;
    SELECT id, brinco, sexo, fazenda_id, categoria, data_nascimento, deleted_at INTO v_an
      FROM animais WHERE id = p_animal_id AND tenant_id = v_tenant;
    IF NOT FOUND OR v_an.deleted_at IS NOT NULL THEN
        RAISE EXCEPTION 'Animal não encontrado.';
    END IF;
    IF v_an.fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_an.fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui a fazenda deste animal.' USING ERRCODE = '42501';
    END IF;

    IF upper(COALESCE(v_an.sexo, '')) IN ('M', 'MACHO') THEN
        WITH cob AS (
            SELECT e.id, e.animal_id, e.data_evento,
                   lead(e.data_evento) OVER (PARTITION BY e.animal_id ORDER BY e.data_evento, e.created_at, e.id) AS prox
              FROM eventos_reprodutivos e
             WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
               AND e.tipo_evento IN ('IATF', 'Monta')
        ),
        meus AS (
            SELECT c.*,
                   (SELECT p.resultado FROM eventos_reprodutivos p
                     WHERE p.animal_id = c.animal_id AND p.tenant_id = v_tenant AND p.deleted_at IS NULL
                       AND (p.status = 'completed' OR p.status IS NULL) AND p.tipo_evento = 'Palpação' AND p.resultado IN ('Prenha', 'Vazia')
                       AND p.data_evento >= c.data_evento AND (c.prox IS NULL OR p.data_evento < c.prox)
                     ORDER BY p.data_evento, p.created_at LIMIT 1) AS diag
              FROM cob c
             WHERE c.id IN (SELECT e.id FROM eventos_reprodutivos e
                             WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL
                               AND (e.touro_animal_id = p_animal_id OR (e.touro_animal_id IS NULL AND lower(btrim(e.touro)) = lower(v_an.brinco))))
        )
        SELECT jsonb_build_object(
                   'coberturas', count(*), 'prenhas', count(*) FILTER (WHERE diag = 'Prenha'),
                   'vazias', count(*) FILTER (WHERE diag = 'Vazia'), 'sem_diagnostico', count(*) FILTER (WHERE diag IS NULL),
                   'taxa_pct', CASE WHEN count(*) FILTER (WHERE diag IS NOT NULL) > 0
                                    THEN round(count(*) FILTER (WHERE diag = 'Prenha')::numeric / count(*) FILTER (WHERE diag IS NOT NULL) * 100, 1) END)
          INTO v_res FROM meus;
        SELECT COALESCE(jsonb_agg(jsonb_build_object('id', f.id, 'brinco', f.brinco, 'sexo', f.sexo,
                   'data_nascimento', f.data_nascimento, 'status', f.status) ORDER BY f.data_nascimento DESC NULLS LAST), '[]'::jsonb)
          INTO v_crias
          FROM animais f
         WHERE f.tenant_id = v_tenant AND f.deleted_at IS NULL AND (f.pai_id = p_animal_id OR (f.pai_id IS NULL AND lower(btrim(f.pai_brinco)) = lower(v_an.brinco)));
        RETURN jsonb_build_object('tipo', 'MACHO', 'brinco', v_an.brinco, 'monta', COALESCE(v_res, '{}'::jsonb), 'filhos', v_crias);
    END IF;

    -- Femea
    SELECT max(e.data_evento) INTO v_ult_parto FROM eventos_reprodutivos e
     WHERE e.animal_id = p_animal_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
       AND e.tipo_evento = 'Parto' AND COALESCE(e.resultado, '') <> 'Aborto';
    SELECT e.data_evento, e.resultado INTO v_ult_palp_data, v_ult_palp_res FROM eventos_reprodutivos e
     WHERE e.animal_id = p_animal_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
       AND e.tipo_evento = 'Palpação' AND e.resultado IN ('Prenha', 'Vazia')
     ORDER BY e.data_evento DESC, e.created_at DESC LIMIT 1;
    SELECT max(e.data_evento) INTO v_ult_cob FROM eventos_reprodutivos e
     WHERE e.animal_id = p_animal_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
       AND e.tipo_evento IN ('IATF', 'Monta');

    IF v_ult_palp_res = 'Prenha' AND v_ult_palp_data >= COALESCE(v_ult_parto, '0001-01-01'::date) THEN
        v_sit := 'PRENHA';
        SELECT max(e.data_evento) INTO v_conc_cob FROM eventos_reprodutivos e
         WHERE e.animal_id = p_animal_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
           AND e.tipo_evento IN ('IATF', 'Monta') AND e.data_evento <= v_ult_palp_data;
        v_prev := COALESCE((SELECT e.data_parto_previsto FROM eventos_reprodutivos e
                             WHERE e.animal_id = p_animal_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL AND e.data_parto_previsto IS NOT NULL
                               AND e.data_evento >= COALESCE(v_conc_cob, v_ult_palp_data)
                             ORDER BY e.data_evento DESC LIMIT 1),
                          v_conc_cob + 283);
    ELSIF v_ult_cob IS NOT NULL AND v_ult_cob >= COALESCE(v_ult_parto, '0001-01-01'::date)
          AND (v_ult_palp_data IS NULL OR v_ult_palp_data < v_ult_cob) THEN
        v_sit := 'COBERTA_SEM_DIAGNOSTICO';
    ELSIF v_ult_palp_res = 'Vazia' AND v_ult_palp_data >= COALESCE(v_ult_parto, '0001-01-01'::date) THEN
        v_sit := 'VAZIA';
    ELSIF v_ult_parto IS NOT NULL THEN
        v_sit := 'PARIDA';
    END IF;

    IF v_ult_parto IS NOT NULL THEN
        v_aberto := CASE WHEN v_sit = 'PRENHA' AND v_conc_cob IS NOT NULL THEN GREATEST(v_conc_cob - v_ult_parto, 0)
                         ELSE GREATEST(v_hoje - v_ult_parto, 0) END;
    END IF;

    WITH p AS (
        SELECT e.data_evento, lag(e.data_evento) OVER (ORDER BY e.data_evento) AS ant
          FROM (SELECT DISTINCT e0.data_evento FROM eventos_reprodutivos e0
                 WHERE e0.animal_id = p_animal_id AND e0.tenant_id = v_tenant AND e0.deleted_at IS NULL
                   AND (e0.status = 'completed' OR e0.status IS NULL) AND e0.tipo_evento = 'Parto' AND COALESCE(e0.resultado, '') <> 'Aborto') e
    )
    SELECT count(*), round(avg(data_evento - ant) FILTER (WHERE ant IS NOT NULL), 0),
           (SELECT (p2.data_evento - p2.ant) FROM p p2 WHERE p2.ant IS NOT NULL ORDER BY p2.data_evento DESC LIMIT 1)
      INTO v_partos, v_iep_medio, v_iep_ultimo FROM p;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', f.id, 'brinco', f.brinco, 'sexo', f.sexo, 'data_nascimento', f.data_nascimento,
               'peso_nascimento', COALESCE((SELECT e.peso_nascimento FROM eventos_reprodutivos e WHERE e.id = f.parto_evento_id), f.peso_inicial),
               'peso_desmama', COALESCE(f.peso_desmama, f.peso_desmama_kg), 'peso_ajustado_205', f.peso_ajustado_205, 'status', f.status)
               ORDER BY f.data_nascimento DESC NULLS LAST), '[]'::jsonb),
           COALESCE(sum(COALESCE(f.peso_desmama, f.peso_desmama_kg)), 0), count(COALESCE(f.peso_desmama, f.peso_desmama_kg))
      INTO v_crias, v_kg_desm, v_n_desm
      FROM animais f
     WHERE f.tenant_id = v_tenant AND f.deleted_at IS NULL
       AND (f.mae_id = p_animal_id OR (f.mae_id IS NULL AND lower(btrim(f.mae_brinco)) = lower(v_an.brinco)));

    RETURN jsonb_build_object(
        'tipo', 'FEMEA', 'brinco', v_an.brinco, 'situacao', v_sit, 'previsao_parto', v_prev,
        'partos', COALESCE(v_partos, 0), 'ultimo_parto', v_ult_parto, 'iep_medio_dias', v_iep_medio, 'iep_ultimo_dias', v_iep_ultimo,
        'dias_em_aberto', v_aberto, 'ultima_cobertura', v_ult_cob, 'crias', v_crias,
        'kg_desmamados', v_kg_desm, 'crias_desmamadas', v_n_desm);
END;
$function$;

REVOKE ALL ON FUNCTION public.animal_ficha_reprodutiva(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.animal_ficha_reprodutiva(uuid) TO authenticated;

COMMIT;
