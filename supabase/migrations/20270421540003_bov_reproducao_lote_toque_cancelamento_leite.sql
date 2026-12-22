-- BOV-B-02 (lote: matriz que barrou + idempotência), B-09 (mínimo de dias no toque do protocolo),
-- B-10 (cancelar protocolo com implante) e B-15 (carência de leite).
-- Feito sobre a definição VIVA das funções em 2026-12-22.

CREATE OR REPLACE FUNCTION public.register_reproduction_events_batch(p_eventos jsonb, p_insert_payload jsonb)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_item JSONB;
    v_total INT := 0;
    v_brinco TEXT;
BEGIN
    IF p_eventos IS NULL OR jsonb_typeof(p_eventos) <> 'array' OR jsonb_array_length(p_eventos) = 0 THEN
        RAISE EXCEPTION 'Nenhum evento informado para o lote.';
    END IF;
    IF jsonb_array_length(p_eventos) > 5000 THEN
        RAISE EXCEPTION 'Lote muito grande (máximo 5.000 matrizes por lançamento).';
    END IF;

    BEGIN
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
    EXCEPTION WHEN OTHERS THEN
        -- BOV-B-02: nada é gravado; a mensagem diz qual matriz barrou o lote
        SELECT a.brinco INTO v_brinco FROM public.animais a WHERE a.id = (v_item->>'animal_id')::UUID;
        RAISE EXCEPTION 'Matriz %: %', COALESCE(v_brinco, '?'), SQLERRM USING ERRCODE = SQLSTATE;
    END;

    RETURN v_total;
END;
$function$;

CREATE OR REPLACE FUNCTION public.register_reproduction_events_batch_idem(p_chave text, p_eventos jsonb, p_insert_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_n      int;
    v_res    jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF p_chave IS NULL OR length(btrim(p_chave)) = 0 THEN
        RAISE EXCEPTION 'Chave de idempotência obrigatória.';
    END IF;

    INSERT INTO public.operacao_idempotencia (tenant_id, chave, operacao)
    VALUES (v_tenant, p_chave, 'reproducao_lote')
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    IF v_n = 0 THEN
        SELECT resultado INTO v_res FROM public.operacao_idempotencia
         WHERE tenant_id = v_tenant AND chave = p_chave;
        RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('duplicado', true);
    END IF;

    v_res := jsonb_build_object('total', public.register_reproduction_events_batch(p_eventos, p_insert_payload), 'duplicado', false);
    UPDATE public.operacao_idempotencia SET resultado = v_res WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_res;
END $function$
;
REVOKE ALL ON FUNCTION public.register_reproduction_events_batch_idem(text, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_reproduction_events_batch_idem(text, jsonb, jsonb) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.executar_etapa_protocolo(p_etapa_id uuid, p_tenant_id uuid, p_fazenda_id uuid, p_data_realizada date, p_notas text, p_aplicados uuid[], p_pulados jsonb DEFAULT '[]'::jsonb, p_resultados jsonb DEFAULT '{}'::jsonb, p_farmacos jsonb DEFAULT NULL::jsonb, p_reagendar boolean DEFAULT false, p_ia jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant        uuid := p_tenant_id;
    v_hoje          date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_etapa         RECORD;
    v_ativos        uuid[];
    v_aplicados     uuid[];
    v_pulados_ids   uuid[];
    v_animal        uuid;
    v_tipo_evento   text;
    v_diag          boolean;
    v_res           text;
    v_motivo        text;
    v_n             int;
    v_cobertura     date;
    v_farm          jsonb;
    v_payload       json;
    v_fazenda       uuid;
    v_restantes     int;
    v_ativos_rest   int;
    v_concluido     boolean := false;
    v_ref           text;
    v_dias_gest     int;
    v_touro         text;
    v_partida       text;
    v_tec_ia        text;
    v_resj          jsonb;
    v_dias          int;
    v_metodo        text;
    v_tec_diag      text;
    v_dados         jsonb := '{}'::jsonb;
    v_inaptas       text;
    v_encerradas    int := 0;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para executar etapas de protocolo.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT e.id, e.protocolo_id, e.nome_etapa, e.dia_relativo, e.data_prevista, e.tipo_acao,
           e.obrigatorio, e.ordem, e.status AS etapa_status, e.farmacos, e.publico, e.encerra_prenhas,
           p.nome AS prot_nome, p.status AS prot_status, p.fazenda_id AS prot_fazenda,
           p.tecnico_resp, p.data_inicio AS prot_inicio
      INTO v_etapa
      FROM protocolo_etapas e
      JOIN protocolos_reprodutivos p ON p.id = e.protocolo_id
     WHERE e.id = p_etapa_id AND p.tenant_id = v_tenant
       FOR UPDATE OF e;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Etapa não encontrada.';
    END IF;
    IF v_etapa.prot_status <> 'ativo' THEN
        RAISE EXCEPTION 'O protocolo não está ativo (status: %).', v_etapa.prot_status;
    END IF;
    IF v_etapa.etapa_status <> 'pendente' THEN
        RAISE EXCEPTION 'Etapa já foi executada ou cancelada por outro usuário.';
    END IF;
    IF p_data_realizada IS NULL THEN
        RAISE EXCEPTION 'Informe a data de realização.';
    END IF;
    IF p_data_realizada > v_hoje THEN
        RAISE EXCEPTION 'Data futura não permitida (%). Execute a etapa no dia em que ela acontecer.', p_data_realizada;
    END IF;
    IF p_data_realizada < v_etapa.prot_inicio THEN
        RAISE EXCEPTION 'A data de realização não pode ser anterior ao início do protocolo (%).', v_etapa.prot_inicio;
    END IF;
    IF EXISTS (SELECT 1 FROM protocolo_etapas x
                WHERE x.protocolo_id = v_etapa.protocolo_id AND x.ordem < v_etapa.ordem
                  AND x.status = 'pendente' AND x.obrigatorio) THEN
        RAISE EXCEPTION 'Execute antes as etapas anteriores do protocolo.';
    END IF;

    v_fazenda := COALESCE(p_fazenda_id, v_etapa.prot_fazenda);
    -- Dados da inseminação (só etapa de IA): touro, partida do sêmen e inseminador de verdade.
    -- Sem eles o bezerro nascia sem pai e não havia como medir concepção por touro/partida.
    IF v_etapa.tipo_acao = 'ia' AND p_ia IS NOT NULL AND jsonb_typeof(p_ia) = 'object' THEN
        v_touro   := NULLIF(btrim(COALESCE(p_ia->>'touro', '')), '');
        v_partida := NULLIF(btrim(COALESCE(p_ia->>'partida', '')), '');
        v_tec_ia  := NULLIF(btrim(COALESCE(p_ia->>'tecnico', '')), '');
        IF char_length(COALESCE(v_touro, '')) > 80 OR char_length(COALESCE(v_partida, '')) > 60
           OR char_length(COALESCE(v_tec_ia, '')) > 80 THEN
            RAISE EXCEPTION 'Touro, partida ou inseminador longo demais (máximo 80, 60 e 80 caracteres).';
        END IF;
    END IF;
    v_diag := v_etapa.tipo_acao = 'diagnostico';
    v_ref  := '[PROTOCOLO:' || v_etapa.protocolo_id || ']';
    v_tipo_evento := CASE v_etapa.tipo_acao WHEN 'ia' THEN 'IATF' WHEN 'diagnostico' THEN 'Palpação' ELSE 'Protocolo' END;

    -- Animal que saiu do rebanho (vendido, morto, excluído...) sai do protocolo: não entra na lista
    -- e não deixa agenda pendente para trás.
    UPDATE protocolo_animais pa
       SET status = 'excluido', motivo_saida = 'Saiu do rebanho', etapa_saida_id = p_etapa_id,
           observacoes = 'Saiu do rebanho antes da etapa "' || v_etapa.nome_etapa || '"'
      FROM animais a
     WHERE pa.protocolo_id = v_etapa.protocolo_id AND pa.status = 'ativo'
       AND a.id = pa.animal_id
       AND (a.deleted_at IS NOT NULL OR upper(COALESCE(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA'));
    UPDATE eventos_reprodutivos ev SET deleted_at = now()
     WHERE ev.tenant_id = v_tenant AND ev.deleted_at IS NULL AND COALESCE(ev.status, 'pending') <> 'completed'
       AND ev.protocolo_etapa_id IN (SELECT id FROM protocolo_etapas WHERE protocolo_id = v_etapa.protocolo_id)
       AND ev.animal_id IN (SELECT animal_id FROM protocolo_animais
                             WHERE protocolo_id = v_etapa.protocolo_id AND status = 'excluido'
                               AND etapa_saida_id = p_etapa_id AND motivo_saida = 'Saiu do rebanho');
    UPDATE sanidade s SET status = 'CANCELADO', updated_at = now()
     WHERE s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
       AND s.observacao LIKE '%' || v_ref || '%'
       AND s.animal_id IN (SELECT animal_id FROM protocolo_animais
                            WHERE protocolo_id = v_etapa.protocolo_id AND status = 'excluido'
                              AND etapa_saida_id = p_etapa_id AND motivo_saida = 'Saiu do rebanho');

    -- Animais ainda no protocolo × listas informadas. Etapa condicionada ao diagnóstico (REP-04):
    -- fármaco e IA "só nas vazias" exigem toque Vazia (duvidosa não recebe prostaglandina); o
    -- re-diagnóstico "das vazias" inclui também a duvidosa e a que ficou sem resultado.
    SELECT COALESCE(array_agg(pa.animal_id), ARRAY[]::uuid[]) INTO v_ativos
      FROM protocolo_animais pa
     WHERE pa.protocolo_id = v_etapa.protocolo_id AND pa.status = 'ativo'
       AND CASE v_etapa.publico
             WHEN 'VAZIAS'  THEN CASE WHEN v_diag THEN COALESCE(pa.resultado_final, '') <> 'Prenha'
                                      ELSE pa.resultado_final = 'Vazia' END
             WHEN 'PRENHAS' THEN pa.resultado_final = 'Prenha'
             ELSE true END;

    SELECT COALESCE(array_agg(DISTINCT x), ARRAY[]::uuid[]) INTO v_aplicados
      FROM unnest(COALESCE(p_aplicados, ARRAY[]::uuid[])) x WHERE x IS NOT NULL;
    SELECT COALESCE(array_agg(DISTINCT (e->>'animal_id')::uuid), ARRAY[]::uuid[]) INTO v_pulados_ids
      FROM jsonb_array_elements(COALESCE(NULLIF(p_pulados, 'null'::jsonb), '[]'::jsonb)) e
     WHERE NULLIF(e->>'animal_id', '') IS NOT NULL;

    IF EXISTS (SELECT 1 FROM unnest(v_aplicados) x WHERE x <> ALL (v_ativos))
       OR EXISTS (SELECT 1 FROM unnest(v_pulados_ids) x WHERE x <> ALL (v_ativos)) THEN
        RAISE EXCEPTION 'A lista contém animais que não estão mais ativos ou não fazem parte desta etapa. Atualize a tela.';
    END IF;
    IF v_aplicados && v_pulados_ids THEN
        RAISE EXCEPTION 'Um animal não pode ser aplicado e pulado ao mesmo tempo.';
    END IF;
    IF EXISTS (SELECT 1 FROM unnest(v_ativos) x WHERE x <> ALL (v_aplicados) AND x <> ALL (v_pulados_ids)) THEN
        RAISE EXCEPTION 'Todos os animais ativos do protocolo precisam ser marcados como aplicados ou pulados.';
    END IF;

    -- Diagnóstico: resultado obrigatório por animal.
    IF v_diag THEN
        FOREACH v_animal IN ARRAY v_aplicados LOOP
            -- Formato novo: {"<animal>": {"resultado","dias_gestacao","metodo","tecnico"}}; o antigo (texto) continua valendo.
            v_resj := p_resultados->(v_animal::text);
            IF v_resj IS NULL OR jsonb_typeof(v_resj) <> 'object' THEN
                v_resj := jsonb_build_object('resultado', p_resultados->>(v_animal::text));
            END IF;
            v_res := COALESCE(v_resj->>'resultado', '');
            IF v_res NOT IN ('Prenha', 'Vazia', 'Duvidosa') THEN
                RAISE EXCEPTION 'Informe o resultado (Prenha, Vazia ou Duvidosa) de todos os animais diagnosticados.';
            END IF;
            v_dias := CASE WHEN v_res = 'Prenha' THEN NULLIF(btrim(COALESCE(v_resj->>'dias_gestacao', '')), '')::int END;
            IF v_dias IS NOT NULL AND v_dias NOT BETWEEN 25 AND 300 THEN
                RAISE EXCEPTION 'Idade da gestação inválida para a matriz % (25 a 300 dias).',
                    (SELECT brinco FROM animais WHERE id = v_animal);
            END IF;
            -- Cobertura: idade informada pelo veterinário; sem ela, a última IATF/monta do animal (qualquer
            -- origem) nos 150 dias anteriores. Sem nenhuma das duas a previsão de parto seria chute.
            v_cobertura := NULL;
            IF v_res = 'Prenha' THEN
                IF v_dias IS NOT NULL THEN
                    v_cobertura := p_data_realizada - v_dias;
                ELSE
                    SELECT max(ev.data_evento) INTO v_cobertura
                      FROM eventos_reprodutivos ev
                     WHERE ev.animal_id = v_animal AND ev.tenant_id = v_tenant AND ev.deleted_at IS NULL
                       AND ev.tipo_evento IN ('IATF', 'Monta') AND COALESCE(ev.status, 'completed') = 'completed'
                       AND ev.data_evento BETWEEN p_data_realizada - 150 AND p_data_realizada;
                    IF v_cobertura IS NULL THEN
                        RAISE EXCEPTION 'Informe a idade da gestação (dias) da matriz %: ela está prenha e não tem inseminação nem monta lançada nos últimos 150 dias.',
                            (SELECT brinco FROM animais WHERE id = v_animal);
                    END IF;
                    v_dias := p_data_realizada - v_cobertura;
                END IF;
            END IF;
            -- BOV-B-09: toque prenha antes do mínimo de dias do método (mesma regra do lançamento manual).
            IF v_res = 'Prenha' AND NULLIF(btrim(COALESCE(v_resj->>'metodo', '')), '') IS NOT NULL THEN
                DECLARE
                    v_met text := lower(v_resj->>'metodo');
                    v_min int;
                    v_desde int;
                BEGIN
                    v_min := CASE WHEN v_met LIKE '%ultra%' THEN public.fn_pecuaria_parametro(v_tenant, 'diasMinDiagnosticoUltrassom', 14, 60, 28, p_fazenda_id)::int
                                  WHEN v_met LIKE '%palpa%' THEN public.fn_pecuaria_parametro(v_tenant, 'diasMinDiagnosticoPalpacao', 30, 90, 45, p_fazenda_id)::int END;
                    SELECT p_data_realizada - max(ev.data_evento) INTO v_desde
                      FROM eventos_reprodutivos ev
                     WHERE ev.animal_id = v_animal AND ev.tenant_id = v_tenant AND ev.deleted_at IS NULL
                       AND ev.tipo_evento IN ('IATF', 'Monta') AND COALESCE(ev.status, 'completed') = 'completed'
                       AND ev.data_evento BETWEEN p_data_realizada - 150 AND p_data_realizada;
                    v_desde := COALESCE(v_desde, v_dias);
                    IF v_min IS NOT NULL AND v_desde < v_min THEN
                        IF COALESCE(v_resj->>'forcar', '') <> 'true' THEN
                            RAISE EXCEPTION 'Matriz %: toque prenha com % dias desde a cobertura; o mínimo para este método é % dias. Aguarde, ou peça a quem tem permissão de aprovação para lançar forçado.',
                                (SELECT brinco FROM animais WHERE id = v_animal), v_desde, v_min;
                        ELSIF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'approve') THEN
                            RAISE EXCEPTION 'Acesso Negado: lançar toque fora da regra exige permissão de aprovação em Reprodução.';
                        END IF;
                    END IF;
                END;
            END IF;
            v_dados := v_dados || jsonb_build_object(v_animal::text, jsonb_build_object(
                'resultado', v_res, 'dias', v_dias, 'cobertura', v_cobertura,
                'metodo', left(NULLIF(btrim(COALESCE(v_resj->>'metodo', '')), ''), 60),
                'tecnico', left(NULLIF(btrim(COALESCE(v_resj->>'tecnico', '')), ''), 80)));
        END LOOP;
    END IF;

    -- Prostaglandina e inseminação em fêmea prenha são perda certa: confere pelo histórico da matriz,
    -- não só pelo diagnóstico deste protocolo.
    IF cardinality(v_aplicados) > 0
       AND (v_etapa.tipo_acao = 'ia' OR (v_etapa.tipo_acao = 'farmaco' AND v_etapa.publico = 'VAZIAS')) THEN
        v_inaptas := public.fn_matrizes_inaptas_mensagem(v_tenant, v_aplicados, p_data_realizada, ARRAY['PRENHA']);
        IF v_inaptas IS NOT NULL THEN
            RAISE EXCEPTION 'Esta etapa não pode ser aplicada em matriz prenha. % Marque-as como puladas ou corrija o toque.', v_inaptas;
        END IF;
    END IF;

    -- Fármacos (etapa de fármaco): produto/dose do que foi realmente aplicado.
    IF v_etapa.tipo_acao = 'farmaco' THEN
        v_farm := CASE WHEN p_farmacos IS NOT NULL AND jsonb_typeof(p_farmacos) = 'array'
                            AND jsonb_array_length(p_farmacos) > 0
                       THEN p_farmacos ELSE v_etapa.farmacos END;
        IF cardinality(v_aplicados) > 0 AND (v_farm IS NULL OR jsonb_array_length(v_farm) = 0) THEN
            RAISE EXCEPTION 'Informe o fármaco (produto, dose e depósito) aplicado nesta etapa.';
        END IF;

        -- Lembretes PENDENTES desta etapa saem de cena (aplicados ganham registro real abaixo;
        -- pulados ficam cancelados). Só status: excluir logicamente exigiria permissão 'delete'.
        UPDATE sanidade s
           SET status = 'CANCELADO', updated_at = now()
         WHERE s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
           AND (s.observacao LIKE '%[ETAPA:' || p_etapa_id || ']%'
                OR (s.observacao LIKE '%' || v_ref || '%' AND s.observacao NOT LIKE '%[ETAPA:%'
                    AND s.titulo = v_etapa.nome_etapa));

        IF cardinality(v_aplicados) > 0 THEN
            IF v_fazenda IS NULL THEN
                RAISE EXCEPTION 'O protocolo não tem fazenda definida; selecione uma fazenda.';
            END IF;
            SELECT json_agg(json_build_object(
                       'animal_id',    a,
                       'titulo',       v_etapa.nome_etapa,
                       'tipo',         'medicamento',
                       'status',       'REALIZADO',
                       'data_manejo',  p_data_realizada,
                       'produto',      f->>'nome',
                       'produto_id',   NULLIF(f->>'produto_id', ''),
                       'dose',         NULLIF(btrim(COALESCE(f->>'dose', '') || ' ' || COALESCE(f->>'unidade', '')), ''),
                       'deposito_id',  NULLIF(f->>'deposito_id', ''),
                       'veterinario',  v_etapa.tecnico_resp,
                       'observacao',   'Protocolo Reprodutivo: ' || v_etapa.prot_nome || ' ' || v_ref
                                       || ' [ETAPA:' || p_etapa_id || '] (executada)'))
              INTO v_payload
              FROM unnest(v_aplicados) a
             CROSS JOIN jsonb_array_elements(v_farm) f
             WHERE btrim(COALESCE(f->>'nome', '')) <> '';
            IF v_payload IS NOT NULL THEN
                -- baixa de estoque, custo e carência por animal (mesma regra do manejo sanitário)
                PERFORM public.register_health_event(v_payload, v_tenant, v_fazenda);
            END IF;
        END IF;
    END IF;

    -- Aplicados: conclui o evento agendado ou cria o evento realizado.
    FOREACH v_animal IN ARRAY v_aplicados LOOP
        -- Gestação da RAÇA do animal (config da fazenda > referência > 285), igual à tela de Reprodução.
        SELECT public.fn_dias_gestacao(a.raca, v_tenant) INTO v_dias_gest FROM animais a WHERE a.id = v_animal;
        v_dias_gest := COALESCE(v_dias_gest, 285);
        v_resj      := v_dados->(v_animal::text);
        v_res       := v_resj->>'resultado';
        v_dias      := (v_resj->>'dias')::int;
        v_cobertura := (v_resj->>'cobertura')::date;
        v_metodo    := v_resj->>'metodo';
        v_tec_diag  := v_resj->>'tecnico';

        UPDATE eventos_reprodutivos
           SET status = 'completed',
               data_evento = p_data_realizada,
               resultado = COALESCE(v_res, resultado),
               data_cobertura = CASE WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada
                                     ELSE COALESCE(v_cobertura, data_cobertura) END,
               dias_gestacao = COALESCE(v_dias, dias_gestacao),
               metodo_diagnostico = COALESCE(v_metodo, metodo_diagnostico),
               data_parto_previsto = CASE WHEN v_cobertura IS NOT NULL THEN v_cobertura + v_dias_gest ELSE data_parto_previsto END,
               tecnico = COALESCE(v_tec_ia, v_tec_diag, tecnico, v_etapa.tecnico_resp),
               touro = COALESCE(v_touro, touro),
               partida_semen = COALESCE(v_partida, partida_semen)
         WHERE protocolo_etapa_id = p_etapa_id AND animal_id = v_animal AND tenant_id = v_tenant
           AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed';
        GET DIAGNOSTICS v_n = ROW_COUNT;

        -- PCT-32 (REP-21): etapa de fármaco/observação não gera mais um evento "Protocolo" por matriz (a Sanidade e as notas da etapa já registram).
        IF v_n = 0 AND v_tipo_evento <> 'Protocolo' THEN
            INSERT INTO eventos_reprodutivos (
                tenant_id, fazenda_id, animal_id, protocolo_etapa_id, tipo_evento, data_evento,
                status, resultado, observacoes, tecnico, data_cobertura, dias_gestacao, data_parto_previsto,
                touro, partida_semen, metodo_diagnostico
            ) VALUES (
                v_tenant, v_fazenda, v_animal, p_etapa_id, v_tipo_evento, p_data_realizada,
                'completed', v_res,
                'Etapa "' || v_etapa.nome_etapa || '" do protocolo "' || v_etapa.prot_nome || '" ' || v_ref,
                COALESCE(v_tec_ia, v_tec_diag, v_etapa.tecnico_resp),
                CASE WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada ELSE v_cobertura END,
                v_dias,
                CASE WHEN v_cobertura IS NOT NULL THEN v_cobertura + v_dias_gest END,
                v_touro, v_partida, v_metodo
            );
        END IF;

        IF v_diag THEN
            UPDATE protocolo_animais
               SET resultado_final = v_res, data_diagnostico = p_data_realizada
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;
            PERFORM public.recalcular_fase_reprodutiva(v_animal, v_tenant);

            -- Ressincronização: a prenha termina aqui; a agenda dela nas etapas seguintes é cancelada.
            IF v_etapa.encerra_prenhas AND v_res = 'Prenha' THEN
                UPDATE protocolo_animais
                   SET status = 'concluido', motivo_saida = 'Prenha', etapa_saida_id = p_etapa_id
                 WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;
                UPDATE eventos_reprodutivos SET deleted_at = now()
                 WHERE animal_id = v_animal AND tenant_id = v_tenant AND deleted_at IS NULL
                   AND COALESCE(status, 'pending') <> 'completed'
                   AND protocolo_etapa_id IN (SELECT id FROM protocolo_etapas
                                               WHERE protocolo_id = v_etapa.protocolo_id AND ordem > v_etapa.ordem);
                UPDATE sanidade SET status = 'CANCELADO', updated_at = now()
                 WHERE animal_id = v_animal AND tenant_id = v_tenant AND status = 'PENDENTE' AND deleted_at IS NULL
                   AND observacao LIKE '%' || v_ref || '%';
                v_encerradas := v_encerradas + 1;
            END IF;
        END IF;
    END LOOP;

    -- Etapa condicionada: quem não era do público não fica com evento agendado para trás.
    IF v_etapa.publico <> 'TODAS' THEN
        UPDATE eventos_reprodutivos SET deleted_at = now()
         WHERE protocolo_etapa_id = p_etapa_id AND tenant_id = v_tenant AND deleted_at IS NULL
           AND COALESCE(status, 'pending') <> 'completed'
           AND animal_id <> ALL (v_aplicados) AND animal_id <> ALL (v_pulados_ids);
    END IF;

    -- Pulados: descarta o evento desta etapa; em etapa obrigatória o animal sai do protocolo
    -- (não recebe as etapas seguintes: vaca sem implante no D0 não deve receber D8/IA).
    FOREACH v_animal IN ARRAY v_pulados_ids LOOP
        SELECT NULLIF(btrim(e->>'motivo'), '') INTO v_motivo
          FROM jsonb_array_elements(COALESCE(NULLIF(p_pulados, 'null'::jsonb), '[]'::jsonb)) e
         WHERE (e->>'animal_id')::uuid = v_animal LIMIT 1;
        v_motivo := COALESCE(v_motivo, 'Outro');

        UPDATE eventos_reprodutivos SET deleted_at = now()
         WHERE protocolo_etapa_id = p_etapa_id AND animal_id = v_animal AND tenant_id = v_tenant
           AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed';

        IF v_etapa.obrigatorio THEN
            UPDATE protocolo_animais
               SET status = 'excluido', motivo_saida = v_motivo, etapa_saida_id = p_etapa_id,
                   observacoes = 'Pulado na etapa "' || v_etapa.nome_etapa || '" — motivo: ' || v_motivo
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;

            UPDATE eventos_reprodutivos SET deleted_at = now()
             WHERE animal_id = v_animal AND tenant_id = v_tenant AND deleted_at IS NULL
               AND COALESCE(status, 'pending') <> 'completed'
               AND protocolo_etapa_id IN (SELECT id FROM protocolo_etapas
                                           WHERE protocolo_id = v_etapa.protocolo_id AND ordem > v_etapa.ordem);

            UPDATE sanidade SET status = 'CANCELADO', updated_at = now()
             WHERE animal_id = v_animal AND tenant_id = v_tenant AND status = 'PENDENTE' AND deleted_at IS NULL
               AND observacao LIKE '%' || v_ref || '%';
        ELSE
            UPDATE protocolo_animais
               SET observacoes = 'Pulado (etapa opcional) "' || v_etapa.nome_etapa || '" — motivo: ' || v_motivo
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;
        END IF;
    END LOOP;

    -- Etapa realizada.
    UPDATE protocolo_etapas
       SET status = 'realizada', data_realizada = p_data_realizada, notas = NULLIF(btrim(COALESCE(p_notas, '')), '')
     WHERE id = p_etapa_id;

    -- Etapa atrasada: reagenda as seguintes mantendo os intervalos entre elas.
    IF p_reagendar AND p_data_realizada > v_etapa.data_prevista THEN
        UPDATE protocolo_etapas e
           SET data_prevista = GREATEST(p_data_realizada, p_data_realizada + (e.dia_relativo - v_etapa.dia_relativo))
         WHERE e.protocolo_id = v_etapa.protocolo_id AND e.status = 'pendente' AND e.ordem > v_etapa.ordem;

        UPDATE eventos_reprodutivos ev
           SET data_evento = e.data_prevista
          FROM protocolo_etapas e
         WHERE ev.protocolo_etapa_id = e.id AND e.protocolo_id = v_etapa.protocolo_id
           AND e.status = 'pendente' AND e.ordem > v_etapa.ordem
           AND ev.tenant_id = v_tenant AND ev.deleted_at IS NULL AND COALESCE(ev.status, 'pending') <> 'completed';

        UPDATE sanidade s
           SET data_manejo = e.data_prevista, updated_at = now()
          FROM protocolo_etapas e
         WHERE e.protocolo_id = v_etapa.protocolo_id AND e.status = 'pendente' AND e.ordem > v_etapa.ordem
           AND s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
           AND (s.observacao LIKE '%[ETAPA:' || e.id || ']%'
                OR (s.observacao LIKE '%' || v_ref || '%' AND s.observacao NOT LIKE '%[ETAPA:%'
                    AND s.titulo = e.nome_etapa));
    END IF;

    -- Conclusão do protocolo: última etapa feita ou nenhum animal restante.
    SELECT count(*) INTO v_restantes FROM protocolo_etapas
     WHERE protocolo_id = v_etapa.protocolo_id AND status = 'pendente';
    SELECT count(*) INTO v_ativos_rest FROM protocolo_animais
     WHERE protocolo_id = v_etapa.protocolo_id AND status = 'ativo';
    IF v_restantes = 0 OR v_ativos_rest = 0 THEN
        UPDATE protocolo_etapas SET status = 'cancelada'
         WHERE protocolo_id = v_etapa.protocolo_id AND status = 'pendente';
        UPDATE protocolos_reprodutivos
           SET status = 'concluido', data_conclusao = p_data_realizada
         WHERE id = v_etapa.protocolo_id;
        v_concluido := true;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'aplicados', cardinality(v_aplicados),
        'pulados', cardinality(v_pulados_ids),
        'prenhas_encerradas', v_encerradas,
        'protocolo_concluido', v_concluido
    );
END;
$function$;

DROP FUNCTION IF EXISTS public.cancelar_protocolo_reprodutivo(uuid, uuid, text);
CREATE OR REPLACE FUNCTION public.cancelar_protocolo_reprodutivo(p_protocolo_id uuid, p_tenant_id uuid, p_motivo text DEFAULT NULL::text, p_retirada_confirmada boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := p_tenant_id;
    v_status   text;
    v_eventos  int;
    v_sanidade int;
    v_fazenda  uuid;
    v_implante int := 0;
    v_animais  uuid[];
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzp.fazenda_id FROM public.protocolos_reprodutivos zzp WHERE zzp.id = p_protocolo_id));

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar protocolos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT status, fazenda_id INTO v_status, v_fazenda FROM protocolos_reprodutivos
     WHERE id = p_protocolo_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Protocolo não encontrado.';
    END IF;
    IF v_status NOT IN ('ativo', 'rascunho') THEN
        RAISE EXCEPTION 'Só protocolos ativos ou em rascunho podem ser cancelados (status atual: %).', v_status;
    END IF;

    -- BOV-B-10: implante/dispositivo colocado (etapa de fármaco realizada) e ainda sem retirada realizada.
    IF EXISTS (
        SELECT 1 FROM protocolo_etapas i
         WHERE i.protocolo_id = p_protocolo_id AND i.status = 'realizada' AND i.tipo_acao = 'farmaco'
           AND concat_ws(' ', i.nome_etapa, i.instrucao, i.farmacos::text) ~* '(implante|dispositivo|progesterona|\mP4\M)'
           AND NOT EXISTS (
               SELECT 1 FROM protocolo_etapas r
                WHERE r.protocolo_id = p_protocolo_id AND r.status = 'realizada' AND r.dia_relativo > i.dia_relativo
                  AND concat_ws(' ', r.nome_etapa, r.instrucao) ~* '(retir|remo[cç])')
           AND NOT (COALESCE(i.nome_etapa, '') ~* '(retir|remo[cç])')
    ) THEN
        SELECT array_agg(animal_id), count(*) INTO v_animais, v_implante
          FROM protocolo_animais WHERE protocolo_id = p_protocolo_id AND status = 'ativo';
    END IF;
    IF v_implante > 0 THEN
        IF NOT COALESCE(p_retirada_confirmada, false) THEN
            RAISE EXCEPTION '% matriz(es) estão com implante/dispositivo: confirme a retirada para cancelar o protocolo.', v_implante;
        END IF;
        IF NULLIF(btrim(COALESCE(p_motivo, '')), '') IS NULL THEN
            RAISE EXCEPTION 'Informe o motivo do cancelamento.';
        END IF;
    END IF;

    UPDATE protocolos_reprodutivos
       SET status = 'cancelado', cancelado_em = now(),
           motivo_cancelamento = NULLIF(btrim(COALESCE(p_motivo, '')), '')
     WHERE id = p_protocolo_id;

    UPDATE protocolo_etapas SET status = 'cancelada'
     WHERE protocolo_id = p_protocolo_id AND status = 'pendente';

    UPDATE protocolo_animais SET status = 'cancelado'
     WHERE protocolo_id = p_protocolo_id AND status = 'ativo';

    -- Agenda reprodutiva ainda não realizada sai da lista.
    UPDATE eventos_reprodutivos SET deleted_at = now()
     WHERE tenant_id = v_tenant AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed'
       AND protocolo_etapa_id IN (SELECT id FROM protocolo_etapas WHERE protocolo_id = p_protocolo_id);
    GET DIAGNOSTICS v_eventos = ROW_COUNT;

    -- Manejos sanitários agendados pelo protocolo (o que já foi REALIZADO fica no histórico).
    UPDATE sanidade SET status = 'CANCELADO', updated_at = now()
     WHERE tenant_id = v_tenant AND status = 'PENDENTE' AND deleted_at IS NULL
       AND observacao LIKE '%[PROTOCOLO:' || p_protocolo_id || ']%';
    GET DIAGNOSTICS v_sanidade = ROW_COUNT;

    -- manejo de retirada fica PENDENTE na Sanidade (criado depois do cancelamento dos manejos do protocolo)
    IF v_implante > 0 AND v_fazenda IS NOT NULL THEN
        PERFORM public.register_health_event(
            (SELECT json_agg(json_build_object(
                        'animal_id', x, 'titulo', 'Retirar implante/dispositivo (protocolo cancelado)', 'tipo', 'medicamento',
                        'status', 'PENDENTE', 'data_manejo', (now() AT TIME ZONE 'America/Sao_Paulo')::date,
                        'observacao', 'Protocolo cancelado: ' || btrim(p_motivo)))
               FROM unnest(v_animais) x),
            v_tenant, v_fazenda);
    END IF;

    RETURN jsonb_build_object('retiradas_pendentes', v_implante,'success', true, 'eventos_cancelados', v_eventos, 'manejos_cancelados', v_sanidade);
END;
$function$
;
REVOKE ALL ON FUNCTION public.cancelar_protocolo_reprodutivo(uuid, uuid, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancelar_protocolo_reprodutivo(uuid, uuid, text, boolean) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.fn_animais_em_carencia_leite(p_tenant_id uuid, p_ref date DEFAULT NULL::date)
 RETURNS TABLE(animal_id uuid, brinco text, liberacao date, manejo text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    WITH m AS (
        SELECT s.id, s.tenant_id, s.animal_id, s.lote_id,
               COALESCE(NULLIF(s.produto, ''), s.titulo) AS manejo,
               (s.data_manejo + s.carencia_leite_dias)::date AS liberacao
          FROM public.sanidade s
         WHERE s.deleted_at IS NULL AND s.status = 'REALIZADO' AND s.tenant_id = p_tenant_id
           AND COALESCE(s.carencia_leite_dias, 0) > 0
           AND s.data_manejo + s.carencia_leite_dias >= COALESCE(p_ref, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
    ), alvo AS (
        SELECT m.animal_id, m.liberacao, m.manejo FROM m WHERE m.animal_id IS NOT NULL
        UNION ALL
        SELECT sa.animal_id, m.liberacao, m.manejo FROM m JOIN public.sanidade_animais sa ON sa.sanidade_id = m.id
         WHERE sa.animal_id IS NOT NULL
        UNION ALL
        SELECT a.id, m.liberacao, m.manejo
          FROM m JOIN public.animais a ON a.lote_id = m.lote_id AND a.tenant_id = m.tenant_id AND a.deleted_at IS NULL
         WHERE m.animal_id IS NULL AND m.lote_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = m.id)
    )
    SELECT a.id, a.brinco::text, max(x.liberacao), string_agg(DISTINCT x.manejo, ', ')
      FROM alvo x JOIN public.animais a ON a.id = x.animal_id AND a.deleted_at IS NULL
     WHERE upper(coalesce(a.sexo, '')) LIKE 'F%' AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA')
     GROUP BY a.id, a.brinco
     ORDER BY 3, 2;
$function$
;
REVOKE ALL ON FUNCTION public.fn_animais_em_carencia_leite(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_animais_em_carencia_leite(uuid, date) TO authenticated, service_role;

-- BOV-B-05: alerta de toque/diagnóstico não some mais depois de 120 dias.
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
    v_d_parto int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaPartoProximo', 1, 60, 15, p_fazenda_id)::int;
    v_d_diag  int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaDiagnosticoPendente', 15, 90, 30, p_fazenda_id)::int;
    v_d_vazia int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaVaziaSemCobertura', 7, 120, 21, p_fazenda_id)::int;
    v_d_pos   int := public.fn_pecuaria_parametro(auth_helpers.get_tenant_efetivo(), 'diasAlertaPosPartoSemCobertura', 15, 180, 60, p_fazenda_id)::int;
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
                AND pa.duv_data IS NOT NULL) AS pede_retoque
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
           AND v_hoje - f.cob_data >= v_d_diag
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
