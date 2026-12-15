-- ============================================================================
-- PCT-22 / REP-03 e REP-04 — Diagnóstico com idade gestacional e método; etapa condicionada ao toque
-- ----------------------------------------------------------------------------
-- REP-03: no protocolo, o toque passa a aceitar Duvidosa, idade da gestação (obrigatória para prenha
--   sem IATF/monta nos 150 dias anteriores), método e técnico. data_cobertura = toque − dias.
-- REP-04: cada etapa tem público (TODAS, VAZIAS, PRENHAS) e o diagnóstico pode encerrar as prenhas.
--   IA e fármaco "só nas vazias" recusam matriz com toque positivo. O modelo de ressincronização
--   separa o diagnóstico do D30 da retirada + PGF2α, aplicada só nas vazias.
-- As três funções partem da definição viva de 15/12/2026. Protocolos em andamento seguem como estão
-- (etapas antigas = TODAS). Idempotente.
-- ============================================================================

ALTER TABLE public.protocolo_template_etapas ADD COLUMN IF NOT EXISTS publico text NOT NULL DEFAULT 'TODAS';
ALTER TABLE public.protocolo_template_etapas ADD COLUMN IF NOT EXISTS encerra_prenhas boolean NOT NULL DEFAULT false;
ALTER TABLE public.protocolo_template_etapas DROP CONSTRAINT IF EXISTS chk_template_etapas_publico;
ALTER TABLE public.protocolo_template_etapas ADD CONSTRAINT chk_template_etapas_publico CHECK (publico IN ('TODAS', 'VAZIAS', 'PRENHAS'));

ALTER TABLE public.protocolo_etapas ADD COLUMN IF NOT EXISTS publico text NOT NULL DEFAULT 'TODAS';
ALTER TABLE public.protocolo_etapas ADD COLUMN IF NOT EXISTS encerra_prenhas boolean NOT NULL DEFAULT false;
ALTER TABLE public.protocolo_etapas DROP CONSTRAINT IF EXISTS chk_protocolo_etapas_publico;
ALTER TABLE public.protocolo_etapas ADD CONSTRAINT chk_protocolo_etapas_publico CHECK (publico IN ('TODAS', 'VAZIAS', 'PRENHAS'));

ALTER TABLE public.protocolo_animais DROP CONSTRAINT IF EXISTS chk_protocolo_animais_status;
ALTER TABLE public.protocolo_animais ADD CONSTRAINT chk_protocolo_animais_status
    CHECK (status IN ('ativo', 'excluido', 'cancelado', 'concluido'));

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

        IF v_n = 0 THEN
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

CREATE OR REPLACE FUNCTION public.iniciar_protocolo_reprodutivo(p_tenant_id uuid, p_farm_id uuid, p_template_id uuid, p_nome text, p_tipo text, p_data_inicio date, p_tecnico_resp text, p_touro_id text, p_data_fim_monta date, p_observacoes text, p_etapas jsonb, p_animais uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   uuid := p_tenant_id;
    v_protocolo_id  uuid;
    v_etapa         jsonb;
    v_animal_id     uuid;
    v_etapa_id      uuid;
    v_tipo_evento   text;
    v_ref_label     text;
    v_farmacos      jsonb;
    v_f             jsonb;
    v_prod          RECORD;
    v_produto_id    uuid;
    v_dose          text;
    v_tecnico       text := NULL;
    v_invalidos     text;
    v_conflito      text;
    v_total_animais int;
    v_inaptas       text;
    v_publico       text;
    v_tem_diag      boolean := false;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_farm_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para iniciar protocolos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do protocolo.';
    END IF;
    IF p_farm_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM fazendas WHERE id = p_farm_id AND tenant_id = v_auth_tenant) THEN
        RAISE EXCEPTION 'Fazenda não pertence ao seu tenant.';
    END IF;

    v_tecnico := NULLIF(btrim(COALESCE(p_tecnico_resp, '')), '');
    p_etapas  := COALESCE(p_etapas, '[]'::jsonb);
    IF jsonb_typeof(p_etapas) <> 'array' OR jsonb_array_length(p_etapas) = 0 THEN
        RAISE EXCEPTION 'Informe ao menos uma etapa para o protocolo.';
    END IF;

    -- Seleção sem repetição e sem nulos.
    SELECT COALESCE(array_agg(DISTINCT x), ARRAY[]::uuid[]) INTO p_animais
      FROM unnest(COALESCE(p_animais, ARRAY[]::uuid[])) AS x WHERE x IS NOT NULL;
    v_total_animais := COALESCE(array_length(p_animais, 1), 0);
    IF v_total_animais = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal para o protocolo.';
    END IF;

    -- Serializa a criação de protocolos do tenant (evita o mesmo animal em dois protocolos
    -- ativos por requisições simultâneas).
    PERFORM pg_advisory_xact_lock(hashtext('protocolo_animais:' || v_auth_tenant::text));

    -- Só fêmeas vivas (ATIVO), não excluídas.
    SELECT string_agg(COALESCE(a.brinco, sel.id::text), ', ' ORDER BY COALESCE(a.brinco, sel.id::text))
      INTO v_invalidos
      FROM unnest(p_animais) sel(id)
      LEFT JOIN animais a ON a.id = sel.id AND a.tenant_id = v_auth_tenant
     WHERE a.id IS NULL
        OR a.deleted_at IS NOT NULL
        OR upper(COALESCE(a.status, '')) <> 'ATIVO'
        OR upper(COALESCE(a.sexo::text, '')) NOT IN ('F', 'FEMEA', 'FÊMEA');
    IF v_invalidos IS NOT NULL THEN
        RAISE EXCEPTION 'Só fêmeas ATIVAS (não excluídas) entram no protocolo. Remova da seleção: %', v_invalidos;
    END IF;

    -- Já em outro protocolo ativo.
    SELECT string_agg(DISTINCT COALESCE(a.brinco, a.id::text), ', ')
      INTO v_conflito
      FROM protocolo_animais pa
      JOIN protocolos_reprodutivos p ON p.id = pa.protocolo_id
      JOIN animais a ON a.id = pa.animal_id
     WHERE pa.animal_id = ANY (p_animais)
       AND pa.status = 'ativo'
       AND p.status = 'ativo'
       AND p.tenant_id = v_auth_tenant;
    IF v_conflito IS NOT NULL THEN
        RAISE EXCEPTION 'Estes animais já participam de outro protocolo ativo: %', v_conflito;
    END IF;

    -- Aptidão reprodutiva: prenha, recém-parida ou novilha abaixo do mínimo não entra em
    -- protocolo hormonal (prostaglandina em fêmea prenha provoca aborto).
    v_inaptas := public.fn_matrizes_inaptas_mensagem(
        v_auth_tenant, p_animais,
        COALESCE(p_data_inicio, (now() AT TIME ZONE 'America/Sao_Paulo')::date),
        ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO']);
    IF v_inaptas IS NOT NULL THEN
        RAISE EXCEPTION 'Estas fêmeas não podem entrar no protocolo. % Remova-as da seleção ou corrija o histórico reprodutivo delas (toque "Vazia", parto ou aborto).', v_inaptas;
    END IF;

    INSERT INTO protocolos_reprodutivos (
        tenant_id, fazenda_id, template_id, nome, tipo, data_inicio, tecnico_resp,
        touro_id, data_fim_monta, observacoes, status
    ) VALUES (
        v_auth_tenant, p_farm_id, p_template_id, btrim(p_nome), COALESCE(NULLIF(btrim(COALESCE(p_tipo, '')), ''), 'IATF'),
        COALESCE(p_data_inicio, (now() AT TIME ZONE 'America/Sao_Paulo')::date), v_tecnico,
        NULLIF(btrim(COALESCE(p_touro_id, '')), ''), p_data_fim_monta,
        NULLIF(btrim(COALESCE(p_observacoes, '')), ''), 'ativo'
    ) RETURNING id INTO v_protocolo_id;

    v_ref_label := '[PROTOCOLO:' || v_protocolo_id || ']';

    FOR v_etapa IN SELECT * FROM jsonb_array_elements(p_etapas)
    LOOP
        IF btrim(COALESCE(v_etapa->>'nome_etapa', '')) = '' THEN
            RAISE EXCEPTION 'Toda etapa precisa de um nome.';
        END IF;
        IF (v_etapa->>'data_prevista') IS NULL THEN
            RAISE EXCEPTION 'A etapa "%" está sem data prevista.', v_etapa->>'nome_etapa';
        END IF;
        v_publico := COALESCE(NULLIF(v_etapa->>'publico', ''), 'TODAS');
        IF v_publico <> 'TODAS' AND NOT v_tem_diag THEN
            RAISE EXCEPTION 'A etapa "%" vale só para vazias ou prenhas: coloque um diagnóstico antes dela.', v_etapa->>'nome_etapa';
        END IF;
        v_tem_diag := v_tem_diag OR v_etapa->>'tipo_acao' = 'diagnostico';

        -- Fármacos planejados: normaliza e resolve o produto do estoque (id válido do tenant ou nome).
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
                   'nome',       btrim(f->>'nome'),
                   'dose',       NULLIF(btrim(COALESCE(f->>'dose', '')), ''),
                   'unidade',    NULLIF(btrim(COALESCE(f->>'unidade', '')), ''),
                   'produto_id', COALESCE(
                        (SELECT pr.id FROM produtos pr
                          WHERE pr.tenant_id = v_auth_tenant AND pr.deleted_at IS NULL
                            AND pr.id = NULLIF(f->>'produto_id', '')::uuid),
                        (SELECT pr.id FROM produtos pr
                          WHERE pr.tenant_id = v_auth_tenant AND pr.deleted_at IS NULL
                            AND lower(pr.nome) = lower(btrim(f->>'nome'))
                          ORDER BY pr.created_at LIMIT 1))
               )), '[]'::jsonb)
          INTO v_farmacos
          FROM jsonb_array_elements(COALESCE(v_etapa->'farmacos', '[]'::jsonb)) f
         WHERE btrim(COALESCE(f->>'nome', '')) <> '';

        INSERT INTO protocolo_etapas (
            protocolo_id, nome_etapa, dia_relativo, data_prevista, tipo_acao,
            instrucao, obrigatorio, ordem, status, farmacos, publico, encerra_prenhas
        ) VALUES (
            v_protocolo_id,
            btrim(v_etapa->>'nome_etapa'),
            COALESCE((v_etapa->>'dia_relativo')::int, 0),
            (v_etapa->>'data_prevista')::date,
            v_etapa->>'tipo_acao',
            v_etapa->>'instrucao',
            COALESCE((v_etapa->>'obrigatorio')::boolean, true),
            COALESCE((v_etapa->>'ordem')::int, 0),
            'pendente',
            v_farmacos,
            v_publico,
            v_etapa->>'tipo_acao' = 'diagnostico' AND COALESCE((v_etapa->>'encerra_prenhas')::boolean, false)
        ) RETURNING id INTO v_etapa_id;

        v_tipo_evento := CASE v_etapa->>'tipo_acao'
            WHEN 'ia' THEN 'IATF'
            WHEN 'diagnostico' THEN 'Palpação'
            ELSE NULL
        END;

        IF v_tipo_evento IS NOT NULL THEN
            INSERT INTO eventos_reprodutivos (
                tenant_id, fazenda_id, animal_id, protocolo_etapa_id, tipo_evento,
                data_evento, status, observacoes, tecnico
            )
            SELECT v_auth_tenant, p_farm_id, a, v_etapa_id, v_tipo_evento,
                   (v_etapa->>'data_prevista')::date, 'pending',
                   (v_etapa->>'nome_etapa') || ' — ' || v_ref_label, v_tecnico
              FROM unnest(p_animais) a;
        END IF;

        IF v_etapa->>'tipo_acao' = 'farmaco' THEN
            IF jsonb_array_length(v_farmacos) > 0 THEN
                FOR v_f IN SELECT * FROM jsonb_array_elements(v_farmacos)
                LOOP
                    v_produto_id := NULLIF(v_f->>'produto_id', '')::uuid;
                    SELECT nome,
                           COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0) AS abate,
                           COALESCE(carencia_leite_dias, 0) AS leite
                      INTO v_prod
                      FROM produtos WHERE id = v_produto_id;
                    v_dose := NULLIF(btrim(COALESCE(v_f->>'dose', '') || ' ' || COALESCE(v_f->>'unidade', '')), '');

                    INSERT INTO sanidade (
                        tenant_id, fazenda_id, animal_id, titulo, tipo, produto, produto_id, dose,
                        data_manejo, status, observacao, veterinario,
                        carencia_dias, carencia_abate_dias, carencia_leite_dias
                    )
                    SELECT v_auth_tenant, p_farm_id, a, btrim(v_etapa->>'nome_etapa'), 'medicamento',
                           COALESCE(v_prod.nome, v_f->>'nome'), v_produto_id, v_dose,
                           (v_etapa->>'data_prevista')::date, 'PENDENTE',
                           'Protocolo Reprodutivo: ' || btrim(p_nome) || ' ' || v_ref_label
                               || ' [ETAPA:' || v_etapa_id || ']',
                           v_tecnico,
                           COALESCE(v_prod.abate, 0), COALESCE(v_prod.abate, 0), COALESCE(v_prod.leite, 0)
                      FROM unnest(p_animais) a;
                END LOOP;
            ELSE
                -- Sem fármaco informado: mantém o lembrete da etapa (a execução pede o produto).
                INSERT INTO sanidade (
                    tenant_id, fazenda_id, animal_id, titulo, tipo, produto, data_manejo,
                    status, observacao, veterinario
                )
                SELECT v_auth_tenant, p_farm_id, a, btrim(v_etapa->>'nome_etapa'), 'medicamento',
                       NULLIF(SPLIT_PART(COALESCE(v_etapa->>'instrucao', ''), E'\n', 1), ''),
                       (v_etapa->>'data_prevista')::date, 'PENDENTE',
                       'Protocolo Reprodutivo: ' || btrim(p_nome) || ' ' || v_ref_label
                           || ' [ETAPA:' || v_etapa_id || ']',
                       v_tecnico
                  FROM unnest(p_animais) a;
            END IF;
        END IF;
    END LOOP;

    INSERT INTO protocolo_animais (protocolo_id, animal_id, lote_id, status)
    SELECT v_protocolo_id, a.id, a.lote_id, 'ativo'
      FROM animais a
     WHERE a.id = ANY (p_animais) AND a.tenant_id = v_auth_tenant;

    -- Monta natural: entrar no protocolo é ser exposta ao touro, mesmo sem cobertura vista (REP-02).
    IF p_tipo = 'Monta' THEN
        FOREACH v_animal_id IN ARRAY p_animais LOOP
            PERFORM public.fn_estacao_monta_expor(
                v_auth_tenant, p_farm_id, v_animal_id,
                COALESCE(p_data_inicio, (now() AT TIME ZONE 'America/Sao_Paulo')::date), 'PROTOCOLO');
        END LOOP;
    END IF;

    RETURN jsonb_build_object('success', true, 'protocolo_id', v_protocolo_id, 'animais', v_total_animais);
END;
$function$;

CREATE OR REPLACE FUNCTION public.salvar_protocolo_template(p_template_id uuid, p_nome text, p_tipo text, p_descricao text, p_etapas jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_tenant_efetivo();
    v_id      uuid;
    v_sistema boolean;
    v_dono    uuid;
    v_etapa   jsonb;
    v_idx     int := 0;
    v_publico text;
    v_tem_diag boolean := false;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para salvar templates de protocolo.';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão sem tenant.';
    END IF;
    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do template.';
    END IF;
    p_etapas := COALESCE(p_etapas, '[]'::jsonb);
    IF jsonb_typeof(p_etapas) <> 'array' THEN
        RAISE EXCEPTION 'Etapas inválidas.';
    END IF;

    IF p_template_id IS NULL THEN
        INSERT INTO protocolo_templates (tenant_id, nome, tipo, descricao, is_sistema)
        VALUES (v_tenant, btrim(p_nome), COALESCE(NULLIF(btrim(COALESCE(p_tipo, '')), ''), 'IATF'),
                NULLIF(btrim(COALESCE(p_descricao, '')), ''), false)
        RETURNING id INTO v_id;
    ELSE
        SELECT is_sistema, tenant_id INTO v_sistema, v_dono
          FROM protocolo_templates WHERE id = p_template_id FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Template não encontrado.';
        END IF;
        IF v_sistema THEN
            IF NOT auth_helpers.is_saas_admin() THEN
                RAISE EXCEPTION 'Templates do sistema são somente leitura. Duplique para personalizar.';
            END IF;
        ELSIF v_dono IS DISTINCT FROM v_tenant THEN
            RAISE EXCEPTION 'Template não pertence ao seu tenant.';
        END IF;
        v_id := p_template_id;
        UPDATE protocolo_templates
           SET nome = btrim(p_nome),
               tipo = COALESCE(NULLIF(btrim(COALESCE(p_tipo, '')), ''), tipo),
               descricao = NULLIF(btrim(COALESCE(p_descricao, '')), '')
         WHERE id = v_id;
        DELETE FROM protocolo_template_etapas WHERE template_id = v_id;
    END IF;

    FOR v_etapa IN SELECT * FROM jsonb_array_elements(p_etapas)
    LOOP
        v_idx := v_idx + 1;
        IF btrim(COALESCE(v_etapa->>'nome_etapa', '')) = '' THEN
            RAISE EXCEPTION 'A etapa % está sem nome.', v_idx;
        END IF;
        v_publico := COALESCE(NULLIF(v_etapa->>'publico', ''), 'TODAS');
        IF v_publico <> 'TODAS' AND NOT v_tem_diag THEN
            RAISE EXCEPTION 'A etapa "%" vale só para vazias ou prenhas: coloque um diagnóstico antes dela.', v_etapa->>'nome_etapa';
        END IF;
        v_tem_diag := v_tem_diag OR v_etapa->>'tipo_acao' = 'diagnostico';
        INSERT INTO protocolo_template_etapas (
            template_id, nome_etapa, dia_relativo, tipo_acao, instrucao, obrigatorio, ordem, publico, encerra_prenhas
        ) VALUES (
            v_id, btrim(v_etapa->>'nome_etapa'),
            COALESCE((v_etapa->>'dia_relativo')::int, 0),
            COALESCE(NULLIF(v_etapa->>'tipo_acao', ''), 'farmaco'),
            NULLIF(btrim(COALESCE(v_etapa->>'instrucao', '')), ''),
            COALESCE((v_etapa->>'obrigatorio')::boolean, true),
            v_idx,
            v_publico,
            v_etapa->>'tipo_acao' = 'diagnostico' AND COALESCE((v_etapa->>'encerra_prenhas')::boolean, false)
        );
    END LOOP;

    RETURN v_id;
END;
$function$;

-- Modelo de sistema: D0 IA · D22 fármaco · D30 diagnóstico (encerra prenhas) · D30 fármaco (vazias) ·
-- D32 IA (vazias) · D62 diagnóstico (vazias).
DO $tpl$
DECLARE
    v_id uuid;
BEGIN
    SELECT id INTO v_id FROM protocolo_templates WHERE is_sistema AND nome = 'Ressincronização D22 (P4 + BE)';
    IF v_id IS NULL OR EXISTS (SELECT 1 FROM protocolo_template_etapas WHERE template_id = v_id AND encerra_prenhas) THEN
        RETURN;
    END IF;
    UPDATE protocolo_template_etapas SET ordem = ordem + 1, publico = 'VAZIAS' WHERE template_id = v_id AND ordem >= 4;
    UPDATE protocolo_template_etapas
       SET nome_etapa = 'D30 — Diagnóstico', encerra_prenhas = true,
           instrucao = 'Ultrassonografia 30 dias após a 1ª IATF. Retirar o implante das gestantes: elas encerram o protocolo aqui. Vazias seguem para a etapa seguinte no mesmo dia.'
     WHERE template_id = v_id AND ordem = 3;
    INSERT INTO protocolo_template_etapas (template_id, nome_etapa, dia_relativo, tipo_acao, instrucao, obrigatorio, ordem, publico)
    VALUES (v_id, 'D30 — Retirada + PGF + eCG + CE (vazias)', 30, 'farmaco',
            'Somente nas vazias: retirar o implante e aplicar PGF2α (150 µg de D-cloprostenol), eCG (300 UI) e cipionato de estradiol (0,5–1,0 mg) IM. PGF2α em fêmea prenha provoca aborto.',
            true, 4, 'VAZIAS');
END
$tpl$;
