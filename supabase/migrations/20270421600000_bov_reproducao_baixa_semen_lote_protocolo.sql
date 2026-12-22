-- BOV-B-01 / BOV-B-02: baixa de sêmen e hormônio no lote reprodutivo e na etapa de IA do protocolo.
-- Gerado a partir de pg_get_functiondef do banco.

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
            v_item - 'animal_id' - 'produtos',
            (v_item->>'animal_id')::UUID,
            v_item->>'resultado',
            COALESCE(v_item->'produtos', '[]'::jsonb),  -- BOV-B-02: hormônio/sêmen do lote, por matriz
            p_insert_payload,
            NULL
        );
        v_total := v_total + 1;
    END LOOP;
    EXCEPTION WHEN OTHERS THEN
        -- BOV-B-02: nada é gravado; a mensagem diz qual matriz barrou o lote
        SELECT a.brinco INTO v_brinco FROM public.animais a WHERE a.id = (v_item->>'animal_id')::UUID
           AND auth_helpers.pode_acessar_tenant(a.tenant_id);
        RAISE EXCEPTION 'Matriz %: %', COALESCE(v_brinco, '?'), SQLERRM USING ERRCODE = SQLSTATE;
    END;

    RETURN v_total;
END;
$function$
;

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
    v_ia            jsonb;
    v_ia_exc        jsonb;
    v_touro_id      uuid;
    v_touro_brinco  text;
    v_semen_id      uuid;
    v_semen         RECORD;
    v_deposito      uuid;
    v_evento_id     uuid;
    v_custo         numeric;
    v_cm_data       numeric;
    v_tem_hist      boolean;
    v_retro         boolean;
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
        -- BOV-B-01: na inseminação valem as mesmas regras do lançamento de IATF (prenhez, pós-parto, idade e peso).
        v_inaptas := public.fn_matrizes_inaptas_mensagem(v_tenant, v_aplicados, p_data_realizada,
            CASE WHEN v_etapa.tipo_acao = 'ia' THEN ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO'] ELSE ARRAY['PRENHA'] END);
        IF v_inaptas IS NOT NULL THEN
            RAISE EXCEPTION 'Esta etapa não pode ser aplicada nestas matrizes. % Marque-as como puladas ou corrija o histórico.', v_inaptas;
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

        -- BOV-B-01: touro, sêmen, partida e inseminador desta matriz (padrão da etapa + exceção).
        v_touro := NULL; v_partida := NULL; v_tec_ia := NULL; v_touro_id := NULL; v_semen_id := NULL; v_deposito := NULL;
        IF v_etapa.tipo_acao = 'ia' AND p_ia IS NOT NULL AND jsonb_typeof(p_ia) = 'object' THEN
            v_ia     := p_ia - 'excecoes';
            v_ia_exc := jsonb_strip_nulls(COALESCE(p_ia->'excecoes'->(v_animal::text), '{}'::jsonb));
            IF v_ia_exc ? 'touro_animal_id' OR v_ia_exc ? 'touro' THEN
                v_ia := v_ia - 'touro' - 'touro_animal_id';
            END IF;
            IF v_ia_exc ? 'semen_produto_id' THEN
                v_ia := v_ia - 'partida';
            END IF;
            v_ia := v_ia || v_ia_exc;
            v_touro    := NULLIF(btrim(COALESCE(v_ia->>'touro', '')), '');
            v_partida  := NULLIF(btrim(COALESCE(v_ia->>'partida', '')), '');
            v_tec_ia   := NULLIF(btrim(COALESCE(v_ia->>'tecnico', '')), '');
            v_touro_id := NULLIF(v_ia->>'touro_animal_id', '')::uuid;
            v_semen_id := NULLIF(v_ia->>'semen_produto_id', '')::uuid;
            v_deposito := NULLIF(v_ia->>'deposito_id', '')::uuid;
            IF v_touro_id IS NOT NULL THEN
                SELECT brinco INTO v_touro_brinco FROM animais
                 WHERE id = v_touro_id AND tenant_id = v_tenant AND deleted_at IS NULL
                   AND upper(left(COALESCE(sexo::text, ''), 1)) = 'M';
                IF NOT FOUND THEN
                    RAISE EXCEPTION 'Touro inválido: escolha um macho do rebanho.';
                END IF;
                v_touro := COALESCE(v_touro, v_touro_brinco);
            END IF;
            IF char_length(COALESCE(v_touro, '')) > 80 OR char_length(COALESCE(v_partida, '')) > 60
               OR char_length(COALESCE(v_tec_ia, '')) > 80 THEN
                RAISE EXCEPTION 'Touro, partida ou inseminador longo demais (máximo 80, 60 e 80 caracteres).';
            END IF;
        END IF;

        UPDATE eventos_reprodutivos
           SET status = 'completed',
               data_evento = p_data_realizada,
               resultado = COALESCE(v_res, resultado),
               data_cobertura = CASE WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada
                                     ELSE COALESCE(v_cobertura, data_cobertura) END,
               dias_gestacao = COALESCE(v_dias, dias_gestacao),
               metodo_diagnostico = COALESCE(v_metodo, metodo_diagnostico),
               data_parto_previsto = CASE WHEN v_cobertura IS NOT NULL THEN v_cobertura + v_dias_gest
                                          WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada + v_dias_gest
                                          ELSE data_parto_previsto END,
               touro_animal_id = COALESCE(v_touro_id, touro_animal_id),
               semen_produto_id = COALESCE(v_semen_id, semen_produto_id),
               metodo_cobertura = CASE WHEN v_etapa.tipo_acao = 'ia' THEN 'IATF' ELSE metodo_cobertura END,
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
                touro, partida_semen, metodo_diagnostico, touro_animal_id, semen_produto_id, metodo_cobertura
            ) VALUES (
                v_tenant, v_fazenda, v_animal, p_etapa_id, v_tipo_evento, p_data_realizada,
                'completed', v_res,
                'Etapa "' || v_etapa.nome_etapa || '" do protocolo "' || v_etapa.prot_nome || '" ' || v_ref,
                COALESCE(v_tec_ia, v_tec_diag, v_etapa.tecnico_resp),
                CASE WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada ELSE v_cobertura END,
                v_dias,
                CASE WHEN v_cobertura IS NOT NULL THEN v_cobertura + v_dias_gest
                     WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada + v_dias_gest END,
                v_touro, v_partida, v_metodo, v_touro_id, v_semen_id,
                CASE WHEN v_etapa.tipo_acao = 'ia' THEN 'IATF' END
            );
        END IF;

        -- BOV-B-01: uma dose de sêmen por matriz sai do estoque (mesma regra de register_reproduction_event:
        -- depósito obrigatório no item estocável, custo médio na data, [REF:evento] para o estorno).
        IF v_semen_id IS NOT NULL THEN
            SELECT pr.id, pr.nome, pr.is_storable, pr.custo_medio INTO v_semen
              FROM produtos pr
             WHERE pr.id = v_semen_id AND pr.tenant_id = v_tenant AND pr.deleted_at IS NULL
               AND EXISTS (SELECT 1 FROM categorias_sistema cs
                            WHERE cs.id IN (pr.categoria_id, pr.subcategoria_id)
                              AND lower(translate(cs.nome, 'êéÊÉ', 'eeEE')) LIKE 'semen%');
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Sêmen não encontrado: escolha um produto da categoria Sêmen.';
            END IF;
            IF v_semen.is_storable AND v_deposito IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito de onde sai o sêmen "%" para dar baixa no estoque.', v_semen.nome;
            END IF;
            IF v_deposito IS NOT NULL AND NOT EXISTS (SELECT 1 FROM depositos WHERE id = v_deposito AND tenant_id = v_tenant) THEN
                RAISE EXCEPTION 'Depósito inválido para a baixa de estoque.';
            END IF;

            SELECT id INTO v_evento_id FROM eventos_reprodutivos
             WHERE protocolo_etapa_id = p_etapa_id AND animal_id = v_animal AND tenant_id = v_tenant AND deleted_at IS NULL
             ORDER BY created_at DESC LIMIT 1;

            v_custo := COALESCE(v_semen.custo_medio, 0);
            v_retro := FALSE;
            IF v_deposito IS NOT NULL AND public.fn_deposito_de_terceiros(v_deposito) THEN
                v_custo := 0;
            ELSIF p_data_realizada < v_hoje THEN
                SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
                  FROM public.fn_custo_medio_em_info(v_tenant, v_semen_id, v_deposito, p_data_realizada) i;
                IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                    v_custo := v_cm_data;
                    v_retro := TRUE;
                END IF;
            END IF;

            IF v_semen.is_storable AND v_deposito IS NOT NULL THEN
                IF v_retro THEN
                    PERFORM set_config('tauze.manter_custo', '1', true);
                END IF;
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel
                ) VALUES (
                    v_tenant, v_fazenda, v_semen_id, v_deposito, 'SAIDA',
                    1, v_custo, p_data_realizada,
                    'Manejo Reprodutivo [REF:' || v_evento_id || ']: ' || v_semen.nome,
                    COALESCE(v_tec_ia, v_etapa.tecnico_resp, 'Sistema Automático')
                );
                PERFORM set_config('tauze.manter_custo', '', true);
                SELECT m.custo_unitario INTO v_custo FROM movimentacoes_estoque m
                 WHERE m.tenant_id = v_tenant AND m.tipo = 'SAIDA' AND m.produto_id = v_semen_id
                   AND m.origem_destino LIKE '%[REF:' || v_evento_id || ']%'
                 ORDER BY m.created_at DESC LIMIT 1;
            END IF;
            UPDATE eventos_reprodutivos SET custo = COALESCE(v_custo, 0)
             WHERE id = v_evento_id AND tenant_id = v_tenant;
        END IF;

        IF v_etapa.tipo_acao = 'ia' THEN
            PERFORM public.recalcular_fase_reprodutiva(v_animal, v_tenant);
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
$function$
;

-- A tela só manda hormônio/sêmen em lote e sêmen na etapa de IA quando esta função existe: sem ela o
-- servidor antigo ignoraria a lista e o estoque ficaria sem baixa, sem aviso.
CREATE OR REPLACE FUNCTION public.reproducao_baixa_estoque_disponivel()
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$ SELECT true $function$;
REVOKE ALL ON FUNCTION public.reproducao_baixa_estoque_disponivel() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reproducao_baixa_estoque_disponivel() TO authenticated, service_role;
NOTIFY pgrst, 'reload schema';
