-- PCT-31 / REB-25 e REB-34: rastreabilidade aceita número oficial OU chip; desempenho do lote pela pesagem
-- (lote em que o animal estava no dia, e não o lote de hoje) e classes de peso a partir do peso do boi gordo.
-- Trechos trocados na definição VIVA de fn_lote_validar_entrada e get_lot_weight_performance (15/12/2026).
CREATE OR REPLACE FUNCTION public.fn_lote_validar_entrada(p_lote_id uuid, p_tenant_id uuid, p_animal_ids uuid[], p_status_esperado text DEFAULT 'ATIVO'::text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_lote      public.lotes%ROWTYPE;
  v_ocupacao  int;
  v_entrando  int;
  v_viol      int;
BEGIN
  SELECT * INTO v_lote
  FROM public.lotes
  WHERE id = p_lote_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;

  IF NOT FOUND THEN
    RETURN 'Lote não encontrado ou sem permissão.';
  END IF;

  IF upper(coalesce(v_lote.status, 'ATIVO')) <> p_status_esperado THEN
    RETURN format('O lote "%s" está %s e não pode receber animais por esta operação.',
                  v_lote.nome, coalesce(v_lote.status, 'ATIVO'));
  END IF;

  -- PCT-13 (REB-17): troca de fazenda é trânsito de animais, só pelo romaneio.
  IF v_lote.fazenda_id IS NOT NULL THEN
    SELECT count(*) INTO v_viol
    FROM public.animais
    WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
      AND fazenda_id IS NOT NULL AND fazenda_id <> v_lote.fazenda_id;
    IF v_viol > 0 THEN
      RETURN format('O lote "%s" é de outra fazenda (%s animal(is)). Transferência entre fazendas é feita pelo Romaneio (tipo Transferência), que registra GTA e transporte.',
                    v_lote.nome, v_viol);
    END IF;
  END IF;

  -- Capacidade (0/nulo = sem limite). Ocupam vaga todos os animais do lote que
  -- não saíram (abatido/morto/vendido não contam).
  IF coalesce(v_lote.capacidade, 0) > 0 THEN
    SELECT count(*) INTO v_ocupacao
    FROM public.animais
    WHERE tenant_id = p_tenant_id AND lote_id = p_lote_id AND deleted_at IS NULL
      AND status NOT IN ('ABATIDO', 'MORTO', 'VENDIDO');

    SELECT count(*) INTO v_entrando
    FROM public.animais
    WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
      AND lote_id IS DISTINCT FROM p_lote_id;

    IF v_ocupacao + v_entrando > v_lote.capacidade THEN
      RETURN format('Capacidade excedida no lote "%s": %s de %s cabeças ocupadas e %s solicitadas.',
                    v_lote.nome, v_ocupacao, v_lote.capacidade, v_entrando);
    END IF;
  END IF;

  -- Sexo permitido (MACHO/FEMEA no lote; M/F no animal). Animal sem sexo
  -- cadastrado não é barrado (mesmo critério da tela).
  IF upper(coalesce(v_lote.sexo_permitido, 'MISTO')) IN ('MACHO', 'FEMEA') THEN
    SELECT count(*) INTO v_viol
    FROM public.animais
    WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
      AND sexo IS NOT NULL AND btrim(sexo) <> ''
      AND upper(left(sexo, 1)) <> upper(left(v_lote.sexo_permitido, 1));
    IF v_viol > 0 THEN
      RETURN format('O lote "%s" aceita apenas %s: %s animal(is) selecionado(s) não atendem.',
                    v_lote.nome,
                    CASE WHEN upper(v_lote.sexo_permitido) = 'MACHO' THEN 'machos' ELSE 'fêmeas' END,
                    v_viol);
    END IF;
  END IF;

  -- Rastreabilidade (brinco eletrônico/SISBOV).
  IF coalesce(v_lote.exige_rastreabilidade, false) THEN
    SELECT count(*) INTO v_viol
    FROM public.animais
    WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
      AND coalesce(btrim(brinco_eletronico), '') = ''
      AND coalesce(btrim(id_oficial), '') = '';
    IF v_viol > 0 THEN
      RETURN format('O lote "%s" exige número oficial (SISBOV/PNIB) ou brinco eletrônico: %s animal(is) selecionado(s) sem identificação.',
                    v_lote.nome, v_viol);
    END IF;
  END IF;

  RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_lot_weight_performance(p_tenant_id uuid, p_lote_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_result json;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH meta AS (
        -- peso do boi gordo da fazenda (Configurações > Bovinocultura); padrão 520 kg
        SELECT COALESCE((SELECT CASE WHEN (f.configuracoes->'pecuaria'->>'pesoBoiGordo') ~ '^[0-9]+([.][0-9]+)?$'
                                     THEN (f.configuracoes->'pecuaria'->>'pesoBoiGordo')::numeric END
                           FROM public.fazendas f
                          WHERE f.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR f.id = p_fazenda_id)
                          ORDER BY f.created_at ASC, f.id ASC LIMIT 1), 520) AS p
    ),
    an AS (
        -- REB-34: o lote responde pelo animal que ESTAVA nele quando foi pesado (pesagens.lote_id),
        -- mesmo que hoje esteja em outro lote; QUARENTENA conta.
        SELECT a.id, a.brinco, a.nome, a.raca
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id
           AND a.deleted_at IS NULL
           AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
           AND (p_lote_id IS NULL OR a.lote_id = p_lote_id
                OR EXISTS (SELECT 1 FROM public.pesagens pl
                            WHERE pl.animal_id = a.id AND pl.lote_id = p_lote_id AND pl.deleted_at IS NULL))
    ),
    ultima AS (
        SELECT DISTINCT ON (pe.animal_id) pe.animal_id, pe.peso
          FROM public.pesagens pe
          JOIN an ON an.id = pe.animal_id
         WHERE pe.tenant_id = p_tenant_id AND pe.deleted_at IS NULL
           AND (p_lote_id IS NULL OR pe.lote_id = p_lote_id)
         ORDER BY pe.animal_id, pe.data_pesagem DESC, pe.created_at DESC
    ),
    gmd AS (
        SELECT g.animal_id, g.ganho_kg, g.dias, g.data_ini, g.data_fim,
               g.ganho_kg / NULLIF(g.dias, 0)::numeric AS gmd
          FROM public.fn_gmd_animais(p_tenant_id, ARRAY(SELECT id FROM an)) g
    ),
    lote AS (
        SELECT an.id AS animal_id, an.brinco, an.nome, an.raca, u.peso, g.gmd
          FROM an
          JOIN ultima u ON u.animal_id = an.id
          LEFT JOIN gmd g ON g.animal_id = an.id
    ),
    stats AS (
        SELECT
            COUNT(*)                                        AS total_animais,
            COALESCE(AVG(peso), 0)                          AS avg_weight,
            MODE() WITHIN GROUP (ORDER BY raca)             AS dominant_breed,
            COUNT(*) FILTER (WHERE peso <  0.70 * (SELECT p FROM meta))                                    AS count_light,
            COUNT(*) FILTER (WHERE peso >= 0.70 * (SELECT p FROM meta) AND peso < 0.90 * (SELECT p FROM meta)) AS count_recria,
            COUNT(*) FILTER (WHERE peso >= 0.90 * (SELECT p FROM meta) AND peso < (SELECT p FROM meta))        AS count_termination,
            COUNT(*) FILTER (WHERE peso >= (SELECT p FROM meta))                                                AS count_ready
        FROM lote
    ),
    gmd_grupo AS (
        SELECT COALESCE(ROUND(SUM(ganho_kg) / NULLIF(SUM(dias), 0)::numeric, 3), 0) AS avg_gmd,
               COUNT(*)      AS com_gmd,
               MIN(data_ini) AS d_ini,
               MAX(data_fim) AS d_fim
          FROM gmd
    ),
    top5 AS (
        SELECT COALESCE(json_agg(t), '[]'::json) AS arr
        FROM (
            SELECT animal_id, brinco, raca, nome, gmd, peso
            FROM lote
            WHERE gmd IS NOT NULL
            ORDER BY gmd DESC
            LIMIT 5
        ) t
    )
    SELECT json_build_object(
        'avgWeight',     s.avg_weight,
        'avgGmd',        gg.avg_gmd,
        'gmdAnimais',    gg.com_gmd,
        'gmdDataIni',    gg.d_ini,
        'gmdDataFim',    gg.d_fim,
        'totalCount',    s.total_animais,
        'dominantBreed', s.dominant_breed,
        'topPerformers', top5.arr,
        'classes', json_build_object(
            'light',       s.count_light,
            'recria',      s.count_recria,
            'termination', s.count_termination,
            'ready',       s.count_ready
        )
    )
    INTO v_result
    FROM stats s, gmd_grupo gg, top5;

    RETURN v_result;
END;
$function$;

