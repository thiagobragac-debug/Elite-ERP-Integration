-- PCT-32 (REP-13 demais caminhos + REP-22): o prazo/parametro da fazenda tambem vale no exame andrologico e na checagem de aptidao
--   (usada por cobertura, lote e protocolo); lote de reproducao aceita ate 5.000 matrizes (uma transacao).
-- Cada funcao e recriada por inteiro a partir da definicao VIVA; a migration aborta se o corpo vivo mudou (md5).
BEGIN;

DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.andrologico_registrar(uuid,date,text,text,date,text)'::regprocedure)) <> 'f5eb280462956c0ee4d8467e1e7063cc' THEN
    RAISE EXCEPTION 'PCT32: o corpo vivo de public.andrologico_registrar(uuid,date,text,text,date,text) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.andrologico_registrar(p_animal_id uuid, p_data date, p_resultado text, p_veterinario text DEFAULT NULL::text, p_validade date DEFAULT NULL::date, p_observacoes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_an RECORD;
    v_meses int;
    v_validade date;
    v_id uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar exame andrológico.' USING ERRCODE = '42501';
    END IF;
    IF p_resultado NOT IN ('APTO', 'APTO_COM_RESTRICAO', 'INAPTO') THEN
        RAISE EXCEPTION 'Resultado inválido: use APTO, APTO_COM_RESTRICAO ou INAPTO.';
    END IF;
    IF p_data IS NULL OR p_data > public.fn_hoje_tenant() THEN
        RAISE EXCEPTION 'A data do exame não pode estar no futuro.';
    END IF;
    SELECT id, brinco, sexo, fazenda_id, deleted_at INTO v_an FROM animais WHERE id = p_animal_id AND tenant_id = v_tenant;
    IF NOT FOUND OR v_an.deleted_at IS NOT NULL THEN
        RAISE EXCEPTION 'Animal não encontrado.';
    END IF;
    IF upper(COALESCE(v_an.sexo, '')) NOT IN ('M', 'MACHO') THEN
        RAISE EXCEPTION 'O exame andrológico é do touro: o animal escolhido não é macho.';
    END IF;
    IF v_an.fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_an.fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui a fazenda deste touro.' USING ERRCODE = '42501';
    END IF;
    v_meses := public.fn_pecuaria_parametro(v_tenant, 'validadeAndrologicoMeses', 1, 36, 12, v_an.fazenda_id)::int;
    v_validade := COALESCE(p_validade, (p_data + make_interval(months => v_meses))::date);
    IF v_validade < p_data THEN
        RAISE EXCEPTION 'A validade não pode ser anterior à data do exame.';
    END IF;
    INSERT INTO exames_andrologicos (tenant_id, fazenda_id, animal_id, data_exame, resultado, validade, veterinario, observacoes)
    VALUES (v_tenant, v_an.fazenda_id, p_animal_id, p_data, p_resultado, v_validade, NULLIF(btrim(p_veterinario), ''), NULLIF(btrim(p_observacoes), ''))
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$function$;

DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.fn_matrizes_inaptas_cobertura(uuid,uuid[],date,text[])'::regprocedure)) <> 'a61b1f3da512d72f7bd5150478e22d73' THEN
    RAISE EXCEPTION 'PCT32: o corpo vivo de public.fn_matrizes_inaptas_cobertura(uuid,uuid[],date,text[]) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.fn_matrizes_inaptas_cobertura(p_tenant uuid, p_animais uuid[], p_data date, p_regras text[] DEFAULT ARRAY['PRENHA'::text, 'POS_PARTO'::text, 'IDADE'::text, 'PESO'::text])
 RETURNS TABLE(animal_id uuid, brinco text, motivo text, detalhe text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
#variable_conflict use_column
BEGIN
    RETURN QUERY
    WITH par AS (
        -- REP-13: o parametro e o da fazenda de cada matriz (uma leitura por fazenda).
        SELECT f.fid,
               public.fn_pecuaria_parametro(p_tenant, 'diasMinimosPosParto', 0, 120, 30, f.fid)::int AS pos_parto,
               public.fn_pecuaria_parametro(p_tenant, 'idadeMinimaCoberturaMeses', 0, 48, 12, f.fid)::int AS idade_min,
               public.fn_pecuaria_parametro(p_tenant, 'pesoMinimoCoberturaKg', 0, 700, 0, f.fid) AS peso_min
          FROM (SELECT DISTINCT a.fazenda_id AS fid FROM animais a
                 WHERE a.tenant_id = p_tenant AND a.id = ANY (p_animais)) f
    ),
    sel AS (
        SELECT a.id,
               COALESCE(a.brinco, a.id::text) AS brinco,
               a.data_nascimento,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0)) AS peso,
               pr.pos_parto, pr.idade_min, pr.peso_min
          FROM animais a
          JOIN par pr ON pr.fid IS NOT DISTINCT FROM a.fazenda_id
         WHERE a.tenant_id = p_tenant AND a.id = ANY (p_animais)
    ),
    conclusivo AS (
        -- Último evento que decide a situação da matriz até a data.
        SELECT DISTINCT ON (e.animal_id)
               e.animal_id AS aid, e.tipo_evento, e.resultado, e.data_evento
          FROM eventos_reprodutivos e
         WHERE e.tenant_id = p_tenant
           AND e.animal_id = ANY (p_animais)
           AND e.deleted_at IS NULL
           AND COALESCE(e.status, 'completed') = 'completed'
           AND e.data_evento <= p_data
           AND ((e.tipo_evento = 'Palpação' AND e.resultado IN ('Prenha', 'Vazia'))
                OR e.tipo_evento = 'Parto')
         ORDER BY e.animal_id, e.data_evento DESC, e.created_at DESC
    ),
    parto AS (
        SELECT e.animal_id AS aid, max(e.data_evento) AS data_parto
          FROM eventos_reprodutivos e
         WHERE e.tenant_id = p_tenant
           AND e.animal_id = ANY (p_animais)
           AND e.deleted_at IS NULL
           AND COALESCE(e.status, 'completed') = 'completed'
           AND e.tipo_evento = 'Parto'
           AND e.data_evento <= p_data
         GROUP BY e.animal_id
    )
    SELECT s.id, s.brinco, 'PRENHA'::text,
           'toque positivo em ' || to_char(c.data_evento, 'DD/MM/YYYY')
      FROM sel s JOIN conclusivo c ON c.aid = s.id
     WHERE 'PRENHA' = ANY (p_regras)
       AND c.tipo_evento = 'Palpação' AND c.resultado = 'Prenha'
       AND c.data_evento >= p_data - 330
    UNION ALL
    SELECT s.id, s.brinco, 'POS_PARTO'::text,
           (p_data - p.data_parto)::text || ' dia(s) do parto'
      FROM sel s JOIN parto p ON p.aid = s.id
     WHERE 'POS_PARTO' = ANY (p_regras)
       AND s.pos_parto > 0
       AND (p_data - p.data_parto) < s.pos_parto
    UNION ALL
    SELECT s.id, s.brinco, 'IDADE'::text,
           'nascida em ' || to_char(s.data_nascimento, 'DD/MM/YYYY')
      FROM sel s
     WHERE 'IDADE' = ANY (p_regras)
       AND s.idade_min > 0
       AND s.data_nascimento IS NOT NULL
       AND p_data < (s.data_nascimento + make_interval(months => s.idade_min))::date
    UNION ALL
    SELECT s.id, s.brinco, 'PESO'::text,
           round(s.peso)::text || ' kg'
      FROM sel s
     WHERE 'PESO' = ANY (p_regras)
       AND s.peso_min > 0
       AND s.peso IS NOT NULL
       AND s.peso < s.peso_min;
END;
$function$;

DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.fn_matrizes_inaptas_mensagem(uuid,uuid[],date,text[])'::regprocedure)) <> '3ee17e360fc3f1bb17aff0b37d3d1d96' THEN
    RAISE EXCEPTION 'PCT32: o corpo vivo de public.fn_matrizes_inaptas_mensagem(uuid,uuid[],date,text[]) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.fn_matrizes_inaptas_mensagem(p_tenant uuid, p_animais uuid[], p_data date, p_regras text[])
 RETURNS text
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    -- REP-13: o texto cita o parametro da fazenda das matrizes (a da primeira matriz da lista).
    v_faz       uuid    := (SELECT a.fazenda_id FROM animais a WHERE a.tenant_id = p_tenant AND a.id = ANY (p_animais) ORDER BY a.id LIMIT 1);
    v_pos_parto int     := public.fn_pecuaria_parametro(p_tenant, 'diasMinimosPosParto', 0, 120, 30, v_faz)::int;
    v_idade     int     := public.fn_pecuaria_parametro(p_tenant, 'idadeMinimaCoberturaMeses', 0, 48, 12, v_faz)::int;
    v_peso      numeric := public.fn_pecuaria_parametro(p_tenant, 'pesoMinimoCoberturaKg', 0, 700, 0, v_faz);
    v_msg       text;
BEGIN
    SELECT string_agg(g.rotulo || ': ' || g.lista || CASE WHEN g.total > 12 THEN ' e mais ' || (g.total - 12) ELSE '' END || '.',
                      ' ' ORDER BY g.ordem)
      INTO v_msg
      FROM (
        SELECT CASE i.motivo
                 WHEN 'PRENHA'    THEN 1 WHEN 'POS_PARTO' THEN 2 WHEN 'IDADE' THEN 3 ELSE 4 END AS ordem,
               CASE i.motivo
                 WHEN 'PRENHA'    THEN 'Prenhas (último toque positivo)'
                 WHEN 'POS_PARTO' THEN 'Paridas há menos de ' || v_pos_parto || ' dias'
                 WHEN 'IDADE'     THEN 'Abaixo da idade mínima de ' || v_idade || ' meses'
                 ELSE                  'Abaixo do peso mínimo de ' || round(v_peso) || ' kg'
               END AS rotulo,
               count(*) AS total,
               (SELECT string_agg(x.b, ', ')
                  FROM (SELECT i2.brinco AS b
                          FROM public.fn_matrizes_inaptas_cobertura(p_tenant, p_animais, p_data, p_regras) i2
                         WHERE i2.motivo = i.motivo
                         ORDER BY i2.brinco
                         LIMIT 12) x) AS lista
          FROM public.fn_matrizes_inaptas_cobertura(p_tenant, p_animais, p_data, p_regras) i
         GROUP BY i.motivo
      ) g;
    RETURN v_msg;
END;
$function$;

DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.register_reproduction_events_batch(jsonb,jsonb)'::regprocedure)) <> '8a965c7b145452ff6b4ff96004f32d59' THEN
    RAISE EXCEPTION 'PCT32: o corpo vivo de public.register_reproduction_events_batch(jsonb,jsonb) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.register_reproduction_events_batch(p_eventos jsonb, p_insert_payload jsonb)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_item JSONB;
    v_total INT := 0;
BEGIN
    IF p_eventos IS NULL OR jsonb_typeof(p_eventos) <> 'array' OR jsonb_array_length(p_eventos) = 0 THEN
        RAISE EXCEPTION 'Nenhum evento informado para o lote.';
    END IF;
    IF jsonb_array_length(p_eventos) > 5000 THEN
        RAISE EXCEPTION 'Lote muito grande (máximo 5.000 matrizes por lançamento).';
    END IF;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_eventos)
    LOOP
        PERFORM public.register_reproduction_event(
            v_item - 'animal_id',
            (v_item->>'animal_id')::UUID,
            v_item->>'resultado',
            '[]'::jsonb,
            p_insert_payload,
            NULL
        );
        v_total := v_total + 1;
    END LOOP;

    RETURN v_total;
END;
$function$;

COMMIT;
