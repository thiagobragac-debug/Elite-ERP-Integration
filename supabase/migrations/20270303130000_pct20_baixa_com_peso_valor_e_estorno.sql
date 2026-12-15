-- PCT-20 / REB-12 — baixa completa de animal: peso, valor, documento, estorno e "descarte" como decisão.
--
-- Antes: a baixa gravava status/data/tipo/causa, sem peso, sem valor, sem desfazer, e "Descarte" virava
-- baixa (o animal sumia do rebanho sem receita). Agora:
--   * animais.baixa_peso_kg, baixa_valor, baixa_documento (laudo / B.O.), baixa_pasto_id (para o estorno);
--   * rpc_baixar_animal ganha p_peso_kg, p_valor e p_documento; abate interno exige o peso; a data não pode
--     ser anterior à entrada, à última pesagem, ao último manejo realizado nem ao último evento reprodutivo;
--     tipos: MORTE, ABATE_INTERNO, ROUBO_EXTRAVIO e DOACAO (status VENDIDO, valor zero). DESCARTE deixa de ser baixa;
--   * rpc_estornar_baixa: desfaz baixa manual (MORTO/EXTRAVIADO/ABATIDO/doação, sem romaneio), volta ao lote e
--     pasto de antes se ainda aceitarem (senão fica sem lote), grava histórico "ESTORNO DE BAIXA". Mês fechado
--     do rebanho recusa sozinho (gatilho fn_rebanho_periodo_baixa_animal);
--   * rpc_marcar_descarte: descarte é marca (finalidade = 'Descarte'), o animal continua no rebanho.
-- A rpc_baixar_animal antiga (6 parâmetros) é removida: duas assinaturas com valores padrão ficariam ambíguas.

ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS baixa_peso_kg numeric;
ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS baixa_valor numeric;
ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS baixa_documento text;
ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS baixa_pasto_id uuid;
ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS finalidade_antes_descarte text;

ALTER TABLE public.animais DROP CONSTRAINT IF EXISTS animais_baixa_valores_check;
ALTER TABLE public.animais
  ADD CONSTRAINT animais_baixa_valores_check
  CHECK ((baixa_peso_kg IS NULL OR baixa_peso_kg > 0) AND (baixa_valor IS NULL OR baixa_valor >= 0)) NOT VALID;

DROP FUNCTION IF EXISTS public.rpc_baixar_animal(uuid, uuid[], text, date, text, text);

CREATE OR REPLACE FUNCTION public.rpc_baixar_animal(
    p_tenant_id  uuid,
    p_animal_ids uuid[],
    p_tipo       text,
    p_data       date,
    p_motivo     text DEFAULT NULL::text,
    p_causa      text DEFAULT NULL::text,
    p_peso_kg    numeric DEFAULT NULL::numeric,
    p_valor      numeric DEFAULT NULL::numeric,
    p_documento  text DEFAULT NULL::text
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo    text := upper(btrim(coalesce(p_tipo, '')));
    v_status  text;
    v_n       int;
    v_achados int;
    v_fora    int;
    v_antes   int;
    v_motivo  text := nullif(btrim(coalesce(p_motivo, '')), '');
    v_causa   text := nullif(btrim(coalesce(p_causa, '')), '');
    v_doc     text := nullif(btrim(coalesce(p_documento, '')), '');
    v_valor   numeric := p_valor;
    v_minima  date;
    v_brinco  text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar baixa de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    v_status := CASE v_tipo
                  WHEN 'MORTE'          THEN 'MORTO'
                  WHEN 'ABATE_INTERNO'  THEN 'ABATIDO'
                  WHEN 'ROUBO_EXTRAVIO' THEN 'EXTRAVIADO'
                  WHEN 'DOACAO'         THEN 'VENDIDO'
                  ELSE NULL
                END;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Tipo de baixa inválido (use MORTE, ABATE_INTERNO, ROUBO_EXTRAVIO ou DOACAO). Descarte é uma marca no animal, não uma baixa.'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal.' USING ERRCODE = 'P0001';
    END IF;
    IF array_length(p_animal_ids, 1) > 2000 THEN
        RAISE EXCEPTION 'Baixa limitada a 2000 animais por operação.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data IS NULL THEN
        RAISE EXCEPTION 'Informe a data da baixa.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data > v_hoje THEN
        RAISE EXCEPTION 'A data da baixa não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    -- Mortalidade sem causa não serve para análise sanitária nem para auditoria.
    IF v_tipo = 'MORTE' AND (v_causa IS NULL OR char_length(v_causa) < 3) THEN
        RAISE EXCEPTION 'Informe a causa da morte (ex.: timpanismo, picada de cobra, pneumonia, desconhecida).'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_peso_kg IS NOT NULL AND (p_peso_kg <= 0 OR p_peso_kg > 1500) THEN
        RAISE EXCEPTION 'Peso da baixa fora da faixa aceita (1 a 1500 kg).' USING ERRCODE = 'P0001';
    END IF;
    IF v_valor IS NOT NULL AND v_valor < 0 THEN
        RAISE EXCEPTION 'O valor da baixa não pode ser negativo.' USING ERRCODE = 'P0001';
    END IF;
    -- Abate para consumo é saída com peso (rancho de funcionários); doação não tem valor.
    IF v_tipo = 'ABATE_INTERNO' AND p_peso_kg IS NULL THEN
        RAISE EXCEPTION 'Informe o peso do animal abatido.' USING ERRCODE = 'P0001';
    END IF;
    IF v_tipo = 'DOACAO' THEN
        v_valor := 0;
    END IF;
    -- Em lote o peso e o valor valem por cabeça; uma baixa de vários animais com peso único não faz sentido.
    IF array_length(p_animal_ids, 1) > 1 AND (p_peso_kg IS NOT NULL OR v_doc IS NOT NULL) THEN
        IF (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x) > 1 THEN
            RAISE EXCEPTION 'Peso e documento são por animal: registre a baixa com esses campos animal por animal.'
                USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Trava os animais e confere tenant/estado
    SELECT count(*) INTO v_achados
      FROM (SELECT a.id FROM public.animais a
             WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
             FOR UPDATE) t;
    v_n := (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x);
    IF v_achados <> v_n THEN
        RAISE EXCEPTION '% animal(is) não encontrado(s) neste tenant (ou já excluídos).', v_n - v_achados
            USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_fora
      FROM public.animais a
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
       AND upper(coalesce(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA');
    IF v_fora > 0 THEN
        RAISE EXCEPTION '% animal(is) selecionado(s) não podem receber baixa: já baixados, vendidos, abatidos ou em embarque/trânsito.', v_fora
            USING ERRCODE = 'P0001';
    END IF;

    -- Abate na fazenda para consumo respeita a carência de abate como qualquer outro abate.
    IF v_tipo = 'ABATE_INTERNO' THEN
        SELECT count(DISTINCT c.animal_id) INTO v_fora
          FROM public.fn_animais_em_carencia_abate(p_tenant_id, p_data) c
         WHERE c.animal_id = ANY (p_animal_ids);
        IF v_fora > 0 THEN
            RAISE EXCEPTION '% animal(is) estão em carência de abate (vacina/medicamento recente) e não podem ser abatidos para consumo em %.',
                v_fora, to_char(p_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;
    END IF;

    IF EXISTS (SELECT 1 FROM public.animais a
                WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
                  AND a.data_nascimento IS NOT NULL AND p_data < a.data_nascimento) THEN
        RAISE EXCEPTION 'A data da baixa é anterior ao nascimento de algum animal selecionado.'
            USING ERRCODE = 'P0001';
    END IF;

    -- A baixa não pode vir antes do último fato registrado do animal (entrada, pesagem, manejo, evento reprodutivo):
    -- brinco trocado e data errada são os erros mais comuns e deixam o histórico incoerente.
    SELECT x.brinco, x.ultima
      INTO v_brinco, v_minima
      FROM (
        SELECT a.brinco,
               greatest(
                 public.fn_data_entrada_animal(a.id),
                 (SELECT max(p.data_pesagem) FROM public.pesagens p
                   WHERE p.animal_id = a.id AND p.deleted_at IS NULL AND p.data_pesagem <= v_hoje),
                 (SELECT max(s.data_manejo) FROM public.sanidade s
                   WHERE s.animal_id = a.id AND s.deleted_at IS NULL AND s.status = 'REALIZADO'
                     AND s.data_manejo <= v_hoje),
                 (SELECT max(e.data_evento::date) FROM public.eventos_reprodutivos e
                   WHERE e.animal_id = a.id AND e.deleted_at IS NULL
                     AND coalesce(lower(e.status), 'completed') NOT IN ('cancelled', 'draft', 'scheduled', 'planned')
                     AND e.data_evento::date <= v_hoje)
               ) AS ultima
          FROM public.animais a
         WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
      ) x
     WHERE x.ultima IS NOT NULL AND p_data < x.ultima
     ORDER BY x.ultima DESC
     LIMIT 1;
    IF v_minima IS NOT NULL THEN
        RAISE EXCEPTION 'A data da baixa (%) é anterior ao último registro do animal %: % (entrada, pesagem, manejo ou evento reprodutivo). Confira o brinco ou a data.',
            to_char(p_data, 'DD/MM/YYYY'), v_brinco, to_char(v_minima, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

    -- Histórico de movimentação (de onde o animal saiu), antes de limpar lote/pasto
    INSERT INTO public.historico_movimentacao_animal
        (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
         motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
    SELECT p_tenant_id, a.fazenda_id, a.id, a.lote_id, NULL,
           (p_data::timestamp AT TIME ZONE 'America/Sao_Paulo'),
           'BAIXA ' || v_tipo || coalesce(' — ' || v_motivo, ''),
           false, false, auth.uid(), a.fazenda_id
      FROM public.animais a
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;

    UPDATE public.animais a
       SET status          = v_status,
           baixa_pasto_id  = a.pasto_id,
           lote_id         = NULL,
           pasto_id        = NULL,
           baixa_data      = p_data,
           baixa_tipo      = v_tipo,
           baixa_motivo    = v_motivo,
           baixa_causa     = v_causa,
           baixa_peso_kg   = p_peso_kg,
           baixa_valor     = v_valor,
           baixa_documento = v_doc
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;
    GET DIAGNOSTICS v_antes = ROW_COUNT;

    -- Resumo da operação na auditoria (o trigger de animais já registra cada UPDATE)
    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, description, new_data, created_at)
    VALUES (p_tenant_id, auth.uid(), 'BAIXA', 'animais',
            'Baixa (' || v_tipo || ') de ' || v_antes || ' animal(is) em ' || to_char(p_data, 'DD/MM/YYYY'),
            jsonb_build_object('tipo', v_tipo, 'status', v_status, 'data', p_data, 'motivo', v_motivo,
                               'causa', v_causa, 'peso_kg', p_peso_kg, 'valor', v_valor, 'documento', v_doc,
                               'animais', to_jsonb(p_animal_ids)), now());

    RETURN jsonb_build_object('baixados', v_antes, 'status', v_status);
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_baixar_animal(uuid, uuid[], text, date, text, text, numeric, numeric, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_baixar_animal(uuid, uuid[], text, date, text, text, numeric, numeric, text) TO authenticated, service_role;

-- ── Estorno ─────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.rpc_estornar_baixa(
    p_tenant_id  uuid,
    p_animal_ids uuid[],
    p_motivo     text
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_motivo   text := nullif(btrim(coalesce(p_motivo, '')), '');
    v_n        int;
    v_achados  int;
    v_invalidos int;
    a          record;
    v_lote     uuid;
    v_pasto    uuid;
    v_feitos   int := 0;
    v_sem_lote int := 0;
    v_antes_baixa jsonb;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para desfazer baixa de animais.' USING ERRCODE = '42501';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal.' USING ERRCODE = 'P0001';
    END IF;
    IF array_length(p_animal_ids, 1) > 2000 THEN
        RAISE EXCEPTION 'Estorno limitado a 2000 animais por operação.' USING ERRCODE = 'P0001';
    END IF;
    IF v_motivo IS NULL OR char_length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_achados
      FROM (SELECT x.id FROM public.animais x
             WHERE x.id = ANY (p_animal_ids) AND x.tenant_id = p_tenant_id AND x.deleted_at IS NULL
             FOR UPDATE) t;
    v_n := (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x);
    IF v_achados <> v_n THEN
        RAISE EXCEPTION '% animal(is) não encontrado(s) neste tenant (ou já excluídos).', v_n - v_achados
            USING ERRCODE = 'P0001';
    END IF;

    -- Só baixa manual: venda e abate de romaneio se desfazem pelo estorno do romaneio.
    SELECT count(*) INTO v_invalidos
      FROM public.animais x
     WHERE x.id = ANY (p_animal_ids) AND x.tenant_id = p_tenant_id
       AND NOT ( x.romaneio_id IS NULL
                 AND x.baixa_data IS NOT NULL
                 AND ( (upper(coalesce(x.status, '')) = 'MORTO'      AND x.baixa_tipo = 'MORTE')
                    OR (upper(coalesce(x.status, '')) = 'EXTRAVIADO' AND x.baixa_tipo = 'ROUBO_EXTRAVIO')
                    OR (upper(coalesce(x.status, '')) = 'ABATIDO'    AND x.baixa_tipo = 'ABATE_INTERNO')
                    OR (upper(coalesce(x.status, '')) = 'VENDIDO'    AND x.baixa_tipo = 'DOACAO') ) );
    IF v_invalidos > 0 THEN
        RAISE EXCEPTION '% animal(is) não têm baixa manual para desfazer (venda e abate de romaneio se desfazem pelo romaneio).', v_invalidos
            USING ERRCODE = 'P0001';
    END IF;

    SELECT jsonb_agg(jsonb_build_object('animal_id', x.id, 'tipo', x.baixa_tipo, 'data', x.baixa_data,
                                        'peso_kg', x.baixa_peso_kg, 'valor', x.baixa_valor,
                                        'lote_id', x.lote_saida_id, 'pasto_id', x.baixa_pasto_id))
      INTO v_antes_baixa
      FROM public.animais x
     WHERE x.id = ANY (p_animal_ids) AND x.tenant_id = p_tenant_id;

    FOR a IN
        SELECT x.* FROM public.animais x
         WHERE x.id = ANY (p_animal_ids) AND x.tenant_id = p_tenant_id
         ORDER BY x.brinco
    LOOP
        -- Lote e pasto de antes só voltam se ainda existirem, forem da mesma fazenda e aceitarem o animal
        v_lote := NULL; v_pasto := NULL;
        IF a.lote_saida_id IS NOT NULL AND EXISTS (
             SELECT 1 FROM public.lotes l
              WHERE l.id = a.lote_saida_id AND l.tenant_id = a.tenant_id AND l.deleted_at IS NULL
                AND upper(coalesce(l.status, 'ATIVO')) IN ('ATIVO', 'PENDENTE')
                AND (l.fazenda_id IS NULL OR l.fazenda_id IS NOT DISTINCT FROM a.fazenda_id)) THEN
            v_lote := a.lote_saida_id;
        END IF;
        IF a.baixa_pasto_id IS NOT NULL AND EXISTS (
             SELECT 1 FROM public.pastos ps
              WHERE ps.id = a.baixa_pasto_id AND ps.tenant_id = a.tenant_id AND ps.deleted_at IS NULL
                AND (ps.fazenda_id IS NULL OR ps.fazenda_id IS NOT DISTINCT FROM a.fazenda_id)) THEN
            v_pasto := a.baixa_pasto_id;
        END IF;

        INSERT INTO public.historico_movimentacao_animal
            (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
             motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
        VALUES (a.tenant_id, a.fazenda_id, a.id, NULL, v_lote, now(),
                'ESTORNO DE BAIXA ' || coalesce(a.baixa_tipo, '') || ' — ' || v_motivo,
                false, false, auth.uid(), a.fazenda_id);

        BEGIN
            UPDATE public.animais x
               SET status = 'ATIVO', lote_id = v_lote, pasto_id = v_pasto,
                   baixa_data = NULL, baixa_tipo = NULL, baixa_motivo = NULL, baixa_causa = NULL,
                   baixa_peso_kg = NULL, baixa_valor = NULL, baixa_documento = NULL, baixa_pasto_id = NULL,
                   lote_saida_id = CASE WHEN v_lote IS NOT NULL THEN NULL ELSE x.lote_saida_id END
             WHERE x.id = a.id;
        EXCEPTION WHEN OTHERS THEN
            -- o lote ou o pasto de antes não aceitaram o animal de volta (capacidade, sexo, status): volta sem eles
            IF v_lote IS NULL AND v_pasto IS NULL THEN
                RAISE;
            END IF;
            v_lote := NULL; v_pasto := NULL;
            UPDATE public.animais x
               SET status = 'ATIVO', lote_id = NULL, pasto_id = NULL,
                   baixa_data = NULL, baixa_tipo = NULL, baixa_motivo = NULL, baixa_causa = NULL,
                   baixa_peso_kg = NULL, baixa_valor = NULL, baixa_documento = NULL, baixa_pasto_id = NULL
             WHERE x.id = a.id;
        END;
        IF v_lote IS NULL THEN v_sem_lote := v_sem_lote + 1; END IF;
        v_feitos := v_feitos + 1;
    END LOOP;

    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, description, old_data, new_data, created_at)
    VALUES (p_tenant_id, auth.uid(), 'ESTORNO_BAIXA', 'animais',
            'Estorno de baixa de ' || v_feitos || ' animal(is): ' || v_motivo,
            v_antes_baixa,
            jsonb_build_object('motivo', v_motivo, 'animais', to_jsonb(p_animal_ids), 'sem_lote', v_sem_lote), now());

    RETURN jsonb_build_object('estornados', v_feitos, 'sem_lote', v_sem_lote);
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_estornar_baixa(uuid, uuid[], text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_estornar_baixa(uuid, uuid[], text) TO authenticated, service_role;

-- ── Descarte como decisão: o animal continua no rebanho, com selo ───────────
CREATE OR REPLACE FUNCTION public.rpc_marcar_descarte(
    p_tenant_id  uuid,
    p_animal_ids uuid[],
    p_marcar     boolean,
    p_motivo     text DEFAULT NULL
)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
    v_n      int;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para marcar animais para descarte.' USING ERRCODE = '42501';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal.' USING ERRCODE = 'P0001';
    END IF;
    IF array_length(p_animal_ids, 1) > 2000 THEN
        RAISE EXCEPTION 'Limitado a 2000 animais por operação.' USING ERRCODE = 'P0001';
    END IF;
    IF coalesce(p_marcar, true) AND (v_motivo IS NULL OR char_length(v_motivo) < 3) THEN
        RAISE EXCEPTION 'Informe o motivo do descarte (ex.: vaca vazia, touro velho, problema de aprumo).' USING ERRCODE = 'P0001';
    END IF;

    IF coalesce(p_marcar, true) THEN
        UPDATE public.animais a
           SET finalidade_antes_descarte = CASE WHEN lower(coalesce(a.finalidade, '')) = 'descarte'
                                                THEN a.finalidade_antes_descarte ELSE a.finalidade END,
               finalidade = 'Descarte'
         WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
           AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA');
    ELSE
        UPDATE public.animais a
           SET finalidade = a.finalidade_antes_descarte,
               finalidade_antes_descarte = NULL
         WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
           AND lower(coalesce(a.finalidade, '')) = 'descarte';
    END IF;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, description, new_data, created_at)
    VALUES (p_tenant_id, auth.uid(), CASE WHEN coalesce(p_marcar, true) THEN 'MARCA_DESCARTE' ELSE 'DESMARCA_DESCARTE' END,
            'animais',
            CASE WHEN coalesce(p_marcar, true) THEN 'Marcação de descarte de ' ELSE 'Descarte desmarcado em ' END
              || v_n || ' animal(is)' || coalesce(': ' || v_motivo, ''),
            jsonb_build_object('motivo', v_motivo, 'animais', to_jsonb(p_animal_ids)), now());

    RETURN jsonb_build_object('atualizados', v_n);
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_marcar_descarte(uuid, uuid[], boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_marcar_descarte(uuid, uuid[], boolean, text) TO authenticated, service_role;
