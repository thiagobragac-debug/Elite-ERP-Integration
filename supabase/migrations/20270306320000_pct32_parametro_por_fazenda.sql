-- PCT-32 REP-13: parâmetros da pecuária lidos da FAZENDA do evento/painel (e não só da primeira fazenda do tenant).
-- fn_pecuaria_parametro ganha uma sobrecarga com p_fazenda; a assinatura de 5 argumentos continua igual (compatível).
-- Se a fazenda não tem o valor, vale o da primeira fazenda do tenant (comportamento anterior) e depois o padrão.
CREATE OR REPLACE FUNCTION public.fn_pecuaria_parametro(p_tenant uuid, p_chave text, p_min numeric, p_max numeric, p_padrao numeric, p_fazenda uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_txt text;
    v_num numeric;
BEGIN
    IF p_fazenda IS NOT NULL THEN
        SELECT f.configuracoes->'pecuaria'->>p_chave INTO v_txt
          FROM fazendas f WHERE f.tenant_id = p_tenant AND f.id = p_fazenda;
    END IF;
    IF v_txt IS NULL OR v_txt !~ '^[0-9]+(\.[0-9]+)?$' THEN
        RETURN public.fn_pecuaria_parametro(p_tenant, p_chave, p_min, p_max, p_padrao);
    END IF;
    v_num := v_txt::numeric;
    IF v_num < p_min OR v_num > p_max THEN
        RETURN p_padrao;
    END IF;
    RETURN v_num;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_pecuaria_parametro(uuid, text, numeric, numeric, numeric, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_pecuaria_parametro(uuid, text, numeric, numeric, numeric, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.register_reproduction_event(p_repro_payload jsonb, p_animal_id uuid, p_resultado text, p_produtos jsonb, p_insert_payload jsonb, p_event_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_event_id UUID := p_event_id;
    v_total_custo_repro NUMERIC := 0;
    v_produto JSONB;
    v_sanidade_id UUID;
    v_produto_db RECORD;
    v_custo_unit NUMERIC;
    v_qtd NUMERIC;
    v_tem_produtos BOOLEAN;
    v_substituir BOOLEAN := COALESCE((p_repro_payload->>'substituir_produtos')::BOOLEAN, false);
    v_fazenda UUID := NULLIF(p_insert_payload->>'fazenda_id', '')::UUID;
    v_tipo TEXT := p_repro_payload->>'tipo_evento';
    v_data_evento DATE := (p_repro_payload->>'data_evento')::DATE;
    v_dias INT := NULLIF(p_repro_payload->>'dias_gestacao', '')::INT;
    v_cobertura DATE := NULLIF(p_repro_payload->>'data_cobertura', '')::DATE;
    v_responsavel TEXT;
    v_animal RECORD;
    v_carencia INT;
    v_deposito UUID;
    v_is_storable BOOLEAN;
    v_prod_nome TEXT;
    v_inapta TEXT;
    v_crias JSONB;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_sa_id UUID;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN;
    v_terceiros BOOLEAN;
    v_custo_final NUMERIC;
    v_total_final NUMERIC := 0;
    v_ult_parto DATE;
    v_forcar BOOLEAN := COALESCE(lower(p_repro_payload->>'forcar') IN ('true', 't', '1'), false);
    v_eh_semen BOOLEAN;
BEGIN
    -- PCT-03c: o tenant efetivo e o do payload quando informado (sessao de suporte), senao o do usuario; a guarda confere o acesso.
    v_auth_tenant := COALESCE((p_insert_payload->>'tenant_id')::UUID, auth_helpers.get_auth_tenant());
    p_produtos := COALESCE(p_produtos, '[]'::jsonb);
    v_tem_produtos := jsonb_array_length(p_produtos) > 0;
    v_responsavel := COALESCE(NULLIF(p_repro_payload->>'tecnico', ''), 'Sistema Automático');

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar eventos reprodutivos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);

    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(v_auth_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, brinco, sexo, status, deleted_at, fazenda_id INTO v_animal
      FROM animais WHERE id = p_animal_id AND tenant_id = v_auth_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Acesso Negado: animal não pertence ao tenant da sessão.';
    END IF;
    -- PCT-32 (REP-14): sem fazenda no payload (modo "todas as fazendas"), o evento fica na fazenda do animal;
    -- evento sem fazenda some da lista assim que uma fazenda é escolhida.
    IF v_fazenda IS NULL THEN
        v_fazenda := v_animal.fazenda_id;
    END IF;
    -- Evento reprodutivo é da matriz: fêmea, e viva (animal vendido/morto/excluído não recebe
    -- lançamento novo; a edição de um evento antigo continua permitida).
    IF upper(COALESCE(v_animal.sexo::text, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN
        RAISE EXCEPTION 'O animal % não é fêmea: eventos reprodutivos só podem ser lançados para matrizes.', COALESCE(v_animal.brinco, p_animal_id::text);
    END IF;
    IF p_event_id IS NULL AND (v_animal.deleted_at IS NOT NULL
                               OR upper(COALESCE(v_animal.status, '')) NOT IN ('ATIVO', 'QUARENTENA')) THEN
        RAISE EXCEPTION 'O animal % não está mais no rebanho (status: %); não é possível lançar novo evento.',
            COALESCE(v_animal.brinco, p_animal_id::text), COALESCE(v_animal.status, 'excluído');
    END IF;

    IF v_data_evento IS NULL THEN
        RAISE EXCEPTION 'A data do evento é obrigatória.';
    END IF;
    -- Desmama tem rotina própria (peso, peso ajustado, lote da cria): evento solto não desmamaria ninguém.
    IF v_tipo = 'Desmama' OR EXISTS (
        SELECT 1 FROM eventos_reprodutivos e
         WHERE e.id = p_event_id AND e.tenant_id = v_auth_tenant AND e.tipo_evento = 'Desmama') THEN
        RAISE EXCEPTION 'A desmama é lançada e corrigida em "Desmamar lote", no bezerro, com data e peso.';
    END IF;

    -- Cobertura nova e concluída em matriz inapta. Antes só o formulário avisava (e só para
    -- prenhez); o lançamento em lote e qualquer outra tela passavam direto.
    --   Monta: recusa se o último diagnóstico é Prenha.
    --   IATF : também recusa recém-parida e novilha abaixo da idade/peso mínimos.
    -- Editar um evento antigo continua livre (p_event_id preenchido).
    IF p_event_id IS NULL
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND v_tipo IN ('IATF', 'Monta') THEN
        v_inapta := public.fn_matrizes_inaptas_mensagem(
            v_auth_tenant, ARRAY[p_animal_id], v_data_evento,
            CASE WHEN v_tipo = 'IATF'
                 THEN ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO']
                 ELSE ARRAY['PRENHA'] END);
        IF v_inapta IS NOT NULL THEN
            RAISE EXCEPTION 'Não é possível lançar % para esta matriz. % Corrija o histórico reprodutivo (toque "Vazia", parto ou aborto) antes de uma nova cobertura.',
                CASE WHEN v_tipo = 'IATF' THEN 'a inseminação' ELSE 'a monta' END, v_inapta;
        END IF;
    END IF;

    -- PCT-32 (REP-16): coerência do parto no servidor (parto novo e concluído; aborto não conta como parto).
    --   1. intervalo menor que 270 dias desde o último parto; 2. parto antes de 240 dias da cobertura informada.
    -- Quem tem permissão de aprovação pode forçar ("forcar": true) depois de conferir o brinco.
    IF v_tipo = 'Parto' AND p_event_id IS NULL
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND COALESCE(p_repro_payload->>'resultado', '') <> 'Aborto' THEN
        IF v_forcar AND auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'approve') THEN
            RAISE EXCEPTION 'Acesso Negado: lançar parto fora da regra exige permissão de aprovação em Reprodução.';
        END IF;
        IF NOT v_forcar THEN
            SELECT max(e.data_evento) INTO v_ult_parto FROM eventos_reprodutivos e
             WHERE e.tenant_id = v_auth_tenant AND e.animal_id = p_animal_id AND e.deleted_at IS NULL
               AND e.tipo_evento = 'Parto' AND COALESCE(e.status, 'completed') = 'completed'
               AND COALESCE(e.resultado, '') <> 'Aborto'
               AND e.data_evento > v_data_evento - 270 AND e.data_evento <> v_data_evento;
            IF v_ult_parto IS NOT NULL THEN
                RAISE EXCEPTION 'Intervalo de % dias desde o último parto desta matriz (menos de 270): confira o brinco e a data. Se estiver certo, peça a quem tem permissão de aprovação para lançar forçado.',
                    abs(v_data_evento - v_ult_parto) USING ERRCODE = 'P0001';
            END IF;
            IF v_cobertura IS NOT NULL AND v_data_evento - v_cobertura < 240 THEN
                RAISE EXCEPTION 'Parto com % dias desde a cobertura (menos de 240): classifique como Aborto ou corrija a data. Se estiver certo, peça a quem tem permissão de aprovação para lançar forçado.',
                    v_data_evento - v_cobertura USING ERRCODE = 'P0001';
            END IF;
        END IF;
    END IF;

    -- PCT-32 (REP-13): toque Prenha concluído antes do mínimo de dias desde a cobertura para o método (parâmetros da fazenda:
    -- diasMinDiagnosticoUltrassom 28 e diasMinDiagnosticoPalpacao 45). Aprovação pode forçar ("forcar": true).
    IF v_tipo = 'Palpação' AND p_resultado = 'Prenha' AND p_event_id IS NULL
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND (p_repro_payload->>'metodo_diagnostico') IS NOT NULL THEN
        DECLARE
            v_met_min int; v_desde int; v_met text := lower(p_repro_payload->>'metodo_diagnostico');
        BEGIN
            v_met_min := CASE WHEN v_met LIKE '%ultra%' THEN public.fn_pecuaria_parametro(v_auth_tenant, 'diasMinDiagnosticoUltrassom', 14, 60, 28, v_fazenda)::int
                              WHEN v_met LIKE '%palpa%' THEN public.fn_pecuaria_parametro(v_auth_tenant, 'diasMinDiagnosticoPalpacao', 30, 90, 45, v_fazenda)::int END;
            IF v_met_min IS NOT NULL THEN
                v_desde := CASE WHEN v_dias IS NOT NULL AND v_dias > 0 THEN v_dias
                                WHEN v_cobertura IS NOT NULL THEN v_data_evento - v_cobertura
                                ELSE (SELECT v_data_evento - max(e.data_evento) FROM eventos_reprodutivos e
                                       WHERE e.tenant_id = v_auth_tenant AND e.animal_id = p_animal_id AND e.deleted_at IS NULL
                                         AND e.tipo_evento IN ('IATF', 'Monta') AND COALESCE(e.status, 'completed') = 'completed'
                                         AND e.data_evento <= v_data_evento AND e.data_evento >= v_data_evento - 330) END;
                IF v_desde IS NOT NULL AND v_desde < v_met_min THEN
                    IF v_forcar AND auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'approve') THEN
                        RAISE EXCEPTION 'Acesso Negado: lançar toque fora da regra exige permissão de aprovação em Reprodução.';
                    END IF;
                    IF NOT v_forcar THEN
                        RAISE EXCEPTION 'Toque prenha com % dias desde a cobertura: o mínimo para este método é % dias (configurado na fazenda). Aguarde, ou peça a quem tem permissão de aprovação para lançar forçado.',
                            v_desde, v_met_min USING ERRCODE = 'P0001';
                    END IF;
                END IF;
            END IF;
        END;
    END IF;

    IF v_dias IS NOT NULL AND (v_dias < 0 OR v_dias > 300) THEN
        RAISE EXCEPTION 'Dias de gestação inválidos (0 a 300).';
    END IF;
    IF NULLIF(p_repro_payload->>'peso_nascimento', '') IS NOT NULL
       AND ((p_repro_payload->>'peso_nascimento')::NUMERIC <= 0 OR (p_repro_payload->>'peso_nascimento')::NUMERIC > 90) THEN
        RAISE EXCEPTION 'Peso ao nascer inválido (0 a 90 kg).';
    END IF;

    IF v_cobertura IS NULL THEN
        IF v_tipo IN ('IATF', 'Monta') THEN
            v_cobertura := v_data_evento;
        ELSIF v_tipo = 'Palpação' AND p_resultado = 'Prenha' THEN
            IF v_dias IS NOT NULL AND v_dias > 0 THEN
                v_cobertura := v_data_evento - v_dias;
            ELSE
                SELECT data_evento INTO v_cobertura
                  FROM eventos_reprodutivos
                 WHERE animal_id = p_animal_id
                   AND tenant_id = v_auth_tenant
                   AND deleted_at IS NULL
                   AND tipo_evento IN ('IATF', 'Monta')
                   AND COALESCE(status, 'completed') = 'completed'
                   AND data_evento <= v_data_evento
                   AND data_evento >= v_data_evento - 330
                   AND (v_event_id IS NULL OR id <> v_event_id)
                 ORDER BY data_evento DESC
                 LIMIT 1;
            END IF;
        END IF;
    END IF;

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Quantidade do fármaco deve ser maior que zero.';
            END IF;
            SELECT COALESCE(NULLIF(custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0),
                   is_storable, nome
              INTO v_custo_unit, v_is_storable, v_prod_nome
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Fármaco não encontrado no cadastro de produtos.';
            END IF;
            -- Baixa de estoque só acontece com depósito: sem ele o fármaco seria "aplicado" sem sair do estoque.
            IF v_is_storable = TRUE AND NULLIF(v_produto->>'deposito_id', '') IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito de onde sai o fármaco "%" para dar baixa no estoque.', COALESCE(v_prod_nome, 'selecionado');
            END IF;
            v_total_custo_repro := v_total_custo_repro + v_qtd * COALESCE(v_custo_unit, 0);
        END LOOP;
    END IF;

    IF v_event_id IS NOT NULL AND v_substituir THEN
        PERFORM public.reproducao_estornar_produtos(v_event_id, v_auth_tenant);
    END IF;

    IF v_event_id IS NOT NULL THEN
        UPDATE eventos_reprodutivos
        SET
            tipo_evento = v_tipo,
            status = p_repro_payload->>'status',
            resultado = p_repro_payload->>'resultado',
            ecc = NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            touro = p_repro_payload->>'touro',
            touro_animal_id = NULLIF(p_repro_payload->>'touro_animal_id', '')::UUID,
            metodo_cobertura = COALESCE(NULLIF(p_repro_payload->>'metodo_cobertura', ''), metodo_cobertura),
            doadora_brinco = CASE WHEN p_repro_payload ? 'metodo_cobertura' THEN NULLIF(btrim(p_repro_payload->>'doadora_brinco'), '') ELSE doadora_brinco END,
            embriao_identificacao = CASE WHEN p_repro_payload ? 'metodo_cobertura' THEN NULLIF(btrim(p_repro_payload->>'embriao_identificacao'), '') ELSE embriao_identificacao END,
            protocolo_nome = CASE WHEN p_repro_payload ? 'protocolo_nome' THEN NULLIF(btrim(p_repro_payload->>'protocolo_nome'), '') ELSE protocolo_nome END,
            semen_produto_id = NULLIF(p_repro_payload->>'semen_produto_id', '')::UUID,
            observacoes = p_repro_payload->>'observacoes',
            data_evento = v_data_evento,
            data_cobertura = v_cobertura,
            data_parto_previsto = NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            custo = CASE WHEN v_tem_produtos OR v_substituir THEN v_total_custo_repro ELSE custo END,
            dias_gestacao = v_dias,
            tecnico = p_repro_payload->>'tecnico',
            partida_semen = p_repro_payload->>'partida_semen',
            metodo_diagnostico = p_repro_payload->>'metodo_diagnostico',
            numero_fetos = p_repro_payload->>'numero_fetos',
            peso_nascimento = NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            retencao_placenta = COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            dificuldade_parto = NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            teat_sealant = COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            periodo_secagem = NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            -- A lista de crias cadastradas (id_cria) é mantida por reproducao_registrar_crias.
            sexo_cria = COALESCE(p_repro_payload->>'sexo_cria', CASE WHEN v_tipo = 'Parto' THEN sexo_cria END),
            id_cria = COALESCE(p_repro_payload->>'id_cria', CASE WHEN v_tipo = 'Parto' THEN id_cria END)
        WHERE id = v_event_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Evento reprodutivo não encontrado ou já excluído.';
        END IF;
    ELSE
        INSERT INTO eventos_reprodutivos (
            animal_id, tipo_evento, status, resultado, ecc, touro, observacoes,
            data_evento, data_cobertura, data_parto_previsto, custo,
            dias_gestacao, tecnico, partida_semen, metodo_diagnostico, numero_fetos,
            peso_nascimento, retencao_placenta, dificuldade_parto, teat_sealant,
            periodo_secagem, sexo_cria, id_cria,
            touro_animal_id, semen_produto_id,
            metodo_cobertura, doadora_brinco, embriao_identificacao, protocolo_nome,
            tenant_id, fazenda_id
        )
        VALUES (
            p_animal_id,
            v_tipo,
            COALESCE(p_repro_payload->>'status', 'completed'),
            p_repro_payload->>'resultado',
            NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            p_repro_payload->>'touro',
            p_repro_payload->>'observacoes',
            v_data_evento,
            v_cobertura,
            NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            v_total_custo_repro,
            v_dias,
            p_repro_payload->>'tecnico',
            p_repro_payload->>'partida_semen',
            p_repro_payload->>'metodo_diagnostico',
            p_repro_payload->>'numero_fetos',
            NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            p_repro_payload->>'sexo_cria',
            p_repro_payload->>'id_cria',
            NULLIF(p_repro_payload->>'touro_animal_id', '')::UUID,
            NULLIF(p_repro_payload->>'semen_produto_id', '')::UUID,
            NULLIF(p_repro_payload->>'metodo_cobertura', ''),
            NULLIF(btrim(p_repro_payload->>'doadora_brinco'), ''),
            NULLIF(btrim(p_repro_payload->>'embriao_identificacao'), ''),
            NULLIF(btrim(p_repro_payload->>'protocolo_nome'), ''),
            v_auth_tenant,
            v_fazenda
        ) RETURNING id INTO v_event_id;
    END IF;

    -- REP-07: uma linha por cria (gemelar, natimorto em parto gemelar, sem brinco). O atalho antigo de
    -- cria única (criar_bezerro + id_cria) continua valendo para quem ainda envia assim (fila offline).
    IF v_tipo = 'Parto' AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed' THEN
        v_crias := CASE
            WHEN jsonb_typeof(p_repro_payload->'crias') = 'array' THEN p_repro_payload->'crias'
            WHEN COALESCE((p_repro_payload->>'criar_bezerro')::BOOLEAN, false)
                 AND NULLIF(btrim(COALESCE(p_repro_payload->>'id_cria', '')), '') IS NOT NULL
                THEN jsonb_build_array(jsonb_build_object(
                        'brinco', p_repro_payload->>'id_cria', 'sexo', p_repro_payload->>'sexo_cria',
                        'peso_nascimento', p_repro_payload->>'peso_nascimento', 'vivo', true))
        END;
        PERFORM public.reproducao_registrar_crias(
            v_event_id, v_auth_tenant, v_crias,
            COALESCE((p_repro_payload->>'cadastrar_crias')::BOOLEAN, true),
            NULLIF(btrim(COALESCE(p_repro_payload->>'touro', '')), ''));
    END IF;

    PERFORM public.recalcular_fase_reprodutiva(p_animal_id, v_auth_tenant);

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            SELECT id, is_storable, nome, custo_medio,
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0) AS carencia_abate,
                   COALESCE(carencia_leite_dias, 0) AS carencia_leite
              INTO v_produto_db
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;

            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            v_custo_unit := COALESCE(NULLIF(v_produto_db.custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0);
            v_carencia := COALESCE(v_produto_db.carencia_abate, 0);
            v_deposito := NULLIF(v_produto->>'deposito_id', '')::UUID;
            v_sa_id := NULL;
            v_sanidade_id := NULL;
            -- REP-12: dose de sêmen sai do estoque e soma no custo do evento, mas NÃO é medicamento: sem linha de sanidade nem carência.
            SELECT EXISTS (
                SELECT 1 FROM produtos pr JOIN categorias_sistema cs ON cs.id IN (pr.categoria_id, pr.subcategoria_id)
                 WHERE pr.id = v_produto_db.id AND lower(translate(cs.nome, 'êéÊÉ', 'eeEE')) LIKE 'semen%'
            ) INTO v_eh_semen;

            IF v_deposito IS NOT NULL AND NOT EXISTS (
                SELECT 1 FROM depositos WHERE id = v_deposito AND tenant_id = v_auth_tenant
            ) THEN
                RAISE EXCEPTION 'Depósito inválido para a baixa de estoque.';
            END IF;

            -- D-10: o fármaco custa o custo médio do produto NA DATA do evento (lançamento retroativo),
            -- como no manejo sanitário. Sem histórico até a data, vale o custo atual (nunca zero).
            v_retro := FALSE;
            v_terceiros := v_deposito IS NOT NULL AND public.fn_deposito_de_terceiros(v_deposito);
            IF NOT v_terceiros AND v_data_evento < v_hoje THEN
                SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
                  FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_db.id, v_deposito, v_data_evento) i;
                IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                    v_custo_unit := v_cm_data;
                    v_retro := TRUE;
                END IF;
            END IF;

            IF NOT v_eh_semen THEN
                -- A carência do produto vale para a matriz tratada (abate e leite), como no manejo sanitário.
                INSERT INTO sanidade (
                    produto, produto_id, dose, data_manejo, animal_id, status, observacao, tenant_id, fazenda_id,
                    tipo, titulo, carencia_dias, carencia_abate_dias, carencia_leite_dias, deposito_id, veterinario
                ) VALUES (
                    COALESCE(v_produto_db.nome, 'Produto'),
                    v_produto_db.id,
                    v_qtd || ' un',
                    v_data_evento,
                    p_animal_id,
                    'REALIZADO',
                    'Fármaco aplicado em manejo reprodutivo [REF:' || v_event_id || ']',
                    v_auth_tenant,
                    v_fazenda,
                    'medicamento',
                    'Manejo reprodutivo — ' || COALESCE(v_tipo, 'evento'),
                    v_carencia, v_carencia, COALESCE(v_produto_db.carencia_leite, 0),
                    v_deposito,
                    NULLIF(p_repro_payload->>'tecnico', '')
                ) RETURNING id INTO v_sanidade_id;

                INSERT INTO sanidade_animais (
                    sanidade_id, animal_id, produto_id, quantidade_dose, valor_unitario_aplicado,
                    data_aplicacao, valor_total_aplicado, tenant_id, fazenda_id
                ) VALUES (
                    v_sanidade_id, p_animal_id, v_produto_db.id, v_qtd, v_custo_unit,
                    v_data_evento, v_qtd * v_custo_unit, v_auth_tenant, v_fazenda
                ) RETURNING id INTO v_sa_id;
            END IF;
            v_custo_final := v_custo_unit;

            IF v_produto_db.is_storable = TRUE AND v_deposito IS NOT NULL THEN
                IF v_retro THEN
                    PERFORM set_config('tauze.manter_custo', '1', true);
                END IF;
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, v_fazenda, v_produto_db.id, v_deposito, 'SAIDA',
                    v_qtd, v_custo_unit, v_data_evento,
                    'Manejo Reprodutivo [REF:' || v_event_id || ']: ' || COALESCE(v_produto_db.nome, 'Fármaco'),
                    v_responsavel
                );
                PERFORM set_config('tauze.manter_custo', '', true);
                -- O animal leva o MESMO custo que o razão gravou (o gatilho do estoque decide o custo da
                -- saída; em depósito de terceiros é zero).
                SELECT m.custo_unitario INTO v_custo_final
                  FROM movimentacoes_estoque m
                 WHERE m.tenant_id = v_auth_tenant AND m.tipo = 'SAIDA' AND m.produto_id = v_produto_db.id
                   AND m.origem_destino LIKE '%[REF:' || v_event_id || ']%'
                 ORDER BY m.created_at DESC LIMIT 1;
                v_custo_final := COALESCE(v_custo_final, v_custo_unit);
            ELSIF v_terceiros THEN
                v_custo_final := 0;
            END IF;

            -- O gatilho trg_auto_custo_sanidade_animais troca o valor do INSERT pela média atual dos
            -- saldos; este UPDATE só das colunas valor_* não o dispara e deixa o custo certo.
            UPDATE sanidade_animais
               SET valor_unitario_aplicado = v_custo_final, valor_total_aplicado = v_qtd * v_custo_final
             WHERE id = v_sa_id;
            v_total_final := v_total_final + v_qtd * v_custo_final;
        END LOOP;

        UPDATE eventos_reprodutivos SET custo = v_total_final WHERE id = v_event_id AND tenant_id = v_auth_tenant;
    END IF;

    RETURN v_event_id;
END;
$function$;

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
