-- registrar_desmama: mensagem correta para desmama no mesmo dia do nascimento (LIVE-38).
--
-- Antes: idade 0 caía em "não pode ser antes do nascimento", mensagem errada (a data era a mesma, não anterior).
-- Agora: antes do nascimento mantém o texto; no mesmo dia diz que não pode desmamar no dia do nascimento.
-- A regra não mudou (idade <= 0 continua recusada); só o texto. Definição extraída do banco em 2026-12-19.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f supabase/migrations/20270408120000_desmama_mensagem_mesmo_dia.sql

CREATE OR REPLACE FUNCTION public.registrar_desmama(p_tenant_id uuid, p_fazenda_id uuid, p_data date, p_itens jsonb, p_lote_destino_id uuid DEFAULT NULL::uuid, p_forcar boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje      date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_item      jsonb;
    v_a         RECORD;
    v_lote      RECORD;
    v_peso      numeric;
    v_do_dia    numeric;
    v_nascer    numeric;
    v_estimado  boolean;
    v_idade     int;
    v_ajustado  numeric;
    v_mae       uuid;
    v_confirmar text[] := '{}';
    v_sem_mae   text[] := '{}';
    v_ids       uuid[] := '{}';
    v_r         jsonb;
    v_n         int := 0;
BEGIN
    IF auth.uid() IS NOT NULL THEN
        IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
            RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
        END IF;
        IF NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar a desmama.' USING ERRCODE = '42501';
        END IF;
        PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Escolha a fazenda antes de lançar a desmama.';
    END IF;
    IF p_data IS NULL OR p_data > v_hoje THEN
        RAISE EXCEPTION 'Informe a data da desmama (hoje ou uma data passada).';
    END IF;
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um bezerro.';
    END IF;
    IF jsonb_array_length(p_itens) > 1000 THEN
        RAISE EXCEPTION 'Desmame no máximo 1.000 bezerros por lançamento.';
    END IF;

    FOR v_item IN SELECT DISTINCT ON (e->>'animal_id') e FROM jsonb_array_elements(p_itens) e ORDER BY e->>'animal_id' LOOP
        SELECT id, brinco, sexo, status, deleted_at, data_nascimento, mae_brinco, parto_evento_id,
               peso_inicial, fazenda_id, lote_id, data_desmama
          INTO v_a
          FROM animais WHERE id = NULLIF(v_item->>'animal_id', '')::uuid AND tenant_id = p_tenant_id FOR UPDATE;
        IF v_a.id IS NULL OR v_a.deleted_at IS NOT NULL OR upper(COALESCE(v_a.status, '')) NOT IN ('ATIVO', 'QUARENTENA') THEN
            RAISE EXCEPTION 'O animal % não está mais no rebanho. Atualize a lista.', COALESCE(v_a.brinco, '?');
        END IF;
        IF v_a.fazenda_id IS DISTINCT FROM p_fazenda_id THEN
            RAISE EXCEPTION 'O animal % está em outra fazenda.', v_a.brinco;
        END IF;
        IF v_a.data_nascimento IS NULL THEN
            RAISE EXCEPTION 'O animal % está sem data de nascimento. Informe no cadastro antes de desmamar.', v_a.brinco;
        END IF;
        v_idade := p_data - v_a.data_nascimento;
        IF v_idade < 0 THEN
            RAISE EXCEPTION 'A desmama do animal % não pode ser antes do nascimento (%).', v_a.brinco, to_char(v_a.data_nascimento, 'DD/MM/YYYY');
        ELSIF v_idade = 0 THEN
            RAISE EXCEPTION 'O animal % nasceu em % e não pode ser desmamado no mesmo dia do nascimento. Informe uma data posterior.', v_a.brinco, to_char(v_a.data_nascimento, 'DD/MM/YYYY');
        END IF;
        IF NOT p_forcar THEN
            IF v_a.data_desmama IS NOT NULL THEN
                v_confirmar := v_confirmar || (v_a.brinco || ': já desmamado em ' || to_char(v_a.data_desmama, 'DD/MM/YYYY'))::text;
            ELSIF v_idade NOT BETWEEN 90 AND 365 THEN
                v_confirmar := v_confirmar || (v_a.brinco || ': ' || v_idade || ' dias de idade')::text;
            END IF;
        END IF;

        v_peso := NULLIF(v_item->>'peso', '')::numeric;
        IF v_peso IS NOT NULL AND v_peso NOT BETWEEN 30 AND 500 THEN
            RAISE EXCEPTION 'Peso de desmama inválido para o animal % (30 a 500 kg).', v_a.brinco;
        END IF;
        v_do_dia := NULL;
        SELECT peso INTO v_do_dia FROM pesagens
         WHERE animal_id = v_a.id AND deleted_at IS NULL AND data_pesagem = p_data ORDER BY created_at DESC LIMIT 1;
        IF v_do_dia IS NULL AND v_peso IS NOT NULL THEN
            INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao, tipo)
            VALUES (p_tenant_id, v_a.fazenda_id, v_a.id, v_peso, p_data, 'Desmama', 'DESMAMA');
        ELSIF v_do_dia <> v_peso THEN
            -- Correção da própria desmama acerta a pesagem dela; pesagem feita à parte não é mexida.
            UPDATE pesagens SET peso = v_peso, tipo = 'DESMAMA'
             WHERE animal_id = v_a.id AND deleted_at IS NULL AND data_pesagem = p_data AND observacao = 'Desmama';
        END IF;
        v_peso := COALESCE(v_peso, v_do_dia);

        -- Peso ajustado aos 205 dias; sem peso ao nascer usa 30 kg e marca como estimado.
        v_nascer := CASE WHEN v_a.peso_inicial > 0 AND v_a.peso_inicial < 60 AND v_a.peso_inicial < v_peso THEN v_a.peso_inicial END;
        v_estimado := v_nascer IS NULL;
        v_nascer := COALESCE(v_nascer, 30);
        v_ajustado := CASE WHEN v_peso > v_nascer THEN round((v_peso - v_nascer) / v_idade * 205 + v_nascer, 2) END;

        UPDATE animais
           SET data_desmama = p_data, peso_desmama = v_peso, peso_ajustado_205 = v_ajustado,
               peso_ajustado_estimado = v_ajustado IS NOT NULL AND v_estimado, updated_at = now()
         WHERE id = v_a.id;

        -- Mãe: pelo parto que gerou a cria; sem ele, pelo brinco informado no cadastro.
        v_mae := NULL;
        IF v_a.parto_evento_id IS NOT NULL THEN
            SELECT animal_id INTO v_mae FROM eventos_reprodutivos WHERE id = v_a.parto_evento_id AND tenant_id = p_tenant_id;
        END IF;
        IF v_mae IS NULL AND NULLIF(btrim(COALESCE(v_a.mae_brinco, '')), '') IS NOT NULL THEN
            SELECT m.id INTO v_mae FROM animais m
             WHERE m.tenant_id = p_tenant_id AND m.brinco = v_a.mae_brinco AND m.deleted_at IS NULL
               AND upper(left(COALESCE(m.sexo::text, ''), 1)) = 'F' AND m.id <> v_a.id
             ORDER BY (m.fazenda_id IS NOT DISTINCT FROM v_a.fazenda_id) DESC, (m.status = 'ATIVO') DESC, m.created_at DESC LIMIT 1;
        END IF;
        IF v_mae IS NULL THEN
            v_sem_mae := v_sem_mae || v_a.brinco;
        ELSE
            UPDATE eventos_reprodutivos SET data_evento = p_data, peso_desmama = v_peso, id_cria = v_a.brinco
             WHERE cria_id = v_a.id AND tenant_id = p_tenant_id AND tipo_evento = 'Desmama' AND deleted_at IS NULL;
            IF NOT FOUND THEN
                INSERT INTO eventos_reprodutivos (
                    tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, id_cria, cria_id, sexo_cria, peso_desmama)
                SELECT p_tenant_id, COALESCE(m.fazenda_id, v_a.fazenda_id), m.id, 'Desmama', p_data, 'completed', v_a.brinco, v_a.id,
                       CASE WHEN upper(left(COALESCE(v_a.sexo::text, ''), 1)) = 'F' THEN 'Fêmea' ELSE 'Macho' END, v_peso
                  FROM animais m WHERE m.id = v_mae;
            END IF;
            PERFORM public.recalcular_fase_reprodutiva(v_mae, p_tenant_id);
        END IF;
        v_ids := v_ids || v_a.id;
        v_n := v_n + 1;
    END LOOP;

    -- Confere tudo antes de perguntar; o RAISE desfaz o que foi gravado acima.
    IF cardinality(v_confirmar) > 0 THEN
        RAISE EXCEPTION 'DESMAMA_CONFIRMAR: %', array_to_string(v_confirmar[1:15], '; ')
            || CASE WHEN cardinality(v_confirmar) > 15 THEN ' e mais ' || (cardinality(v_confirmar) - 15) ELSE '' END;
    END IF;

    -- Muda de lote pelas rotinas de movimentação (capacidade, sexo, permissão e histórico; outra fazenda só por romaneio).
    IF p_lote_destino_id IS NOT NULL THEN
        FOR v_lote IN SELECT lote_id, array_agg(id) AS ids FROM animais
                       WHERE id = ANY (v_ids) AND lote_id IS DISTINCT FROM p_lote_destino_id GROUP BY lote_id LOOP
            IF v_lote.lote_id IS NULL THEN
                v_r := public.assign_animals(v_lote.ids, p_lote_destino_id, p_data, 'Desmama', p_tenant_id, auth.uid());
            ELSE
                v_r := public.relocate_animals(v_lote.ids, v_lote.lote_id, p_lote_destino_id, p_data, 'Desmama', p_tenant_id, auth.uid());
            END IF;
            IF NOT COALESCE((v_r->>'success')::boolean, false) THEN
                RAISE EXCEPTION 'A desmama não foi gravada: %', COALESCE(v_r->>'error', 'não foi possível mover os bezerros de lote.');
            END IF;
            IF COALESCE((v_r->>'transferred')::int, (v_r->>'assigned')::int, 0) <> cardinality(v_lote.ids) THEN
                RAISE EXCEPTION 'A desmama não foi gravada: há bezerro em quarentena na seleção, que não pode mudar de lote agora.';
            END IF;
        END LOOP;
    END IF;

    RETURN jsonb_build_object('desmamados', v_n, 'sem_mae', to_jsonb(v_sem_mae));
END;
$function$
;
