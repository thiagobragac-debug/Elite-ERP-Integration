-- BOV-B-04 (2026-12-21): editar um evento reprodutivo contornava as travas do servidor (intervalo entre partos < 270 d,
-- parto < 240 d da cobertura, toque prenha antes do mínimo do método), porque todas exigiam p_event_id IS NULL.
-- Agora, na edição, as travas de PARTO e de TOQUE voltam a valer quando muda data, tipo, resultado, dias de gestação ou status;
-- editar só observação/técnico/custo segue livre (não trava correção de registros antigos). `forcar` continua exigindo 'approve'.
-- A busca do parto anterior e da cobertura ignora o próprio evento editado. Inaptidão de IATF/Monta NÃO foi reaplicada na
-- edição (a regra consulta o histórico inteiro e precisaria excluir o próprio evento): fica como pendência.
-- Também corrige a busca do parto vizinho: antes só tinha limite inferior, então um parto LANÇADO/EDITADO para uma data mais
-- de 270 dias ANTES de outro parto era recusado como "intervalo de 395 dias (menos de 270)"; agora o intervalo é medido nos dois sentidos.
-- O resto da função é idêntico à versão viva.

CREATE OR REPLACE FUNCTION public.register_reproduction_event(p_repro_payload jsonb, p_animal_id uuid, p_resultado text, p_produtos jsonb, p_insert_payload jsonb, p_event_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_event_id UUID := p_event_id;
    v_valida_regras BOOLEAN := (p_event_id IS NULL);   -- BOV-B-04: edição que muda data/resultado/tipo/gestação também é validada
    v_mudou BOOLEAN;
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
    -- BOV-B-04: editar só observação/técnico/custo continua livre; mas mudar data, tipo, resultado, dias de gestação ou
    -- status (parto e toque) reaplica as travas de parto e de toque, como num lançamento novo.
    IF p_event_id IS NOT NULL THEN
        SELECT (e.data_evento IS DISTINCT FROM v_data_evento
                OR e.tipo_evento IS DISTINCT FROM v_tipo
                OR COALESCE(e.resultado, '') IS DISTINCT FROM COALESCE(p_resultado, '')
                OR e.dias_gestacao IS DISTINCT FROM v_dias
                OR COALESCE(e.status, 'completed') IS DISTINCT FROM COALESCE(p_repro_payload->>'status', 'completed'))
          INTO v_mudou
          FROM eventos_reprodutivos e WHERE e.id = p_event_id AND e.tenant_id = v_auth_tenant;
        v_valida_regras := COALESCE(v_mudou, false);
    END IF;
    -- Editar um evento antigo continua livre para IATF/Monta (inaptidão) e para edições que não mudam os campos acima.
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
    IF v_tipo = 'Parto' AND v_valida_regras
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
               AND (v_event_id IS NULL OR e.id <> v_event_id)
               AND e.data_evento > v_data_evento - 270 AND e.data_evento < v_data_evento + 270
               AND e.data_evento <> v_data_evento;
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
    IF v_tipo = 'Palpação' AND p_resultado = 'Prenha' AND v_valida_regras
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
                                         AND (v_event_id IS NULL OR e.id <> v_event_id)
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
            semen_produto_id = CASE WHEN p_repro_payload ? 'semen_produto_id' THEN NULLIF(p_repro_payload->>'semen_produto_id', '')::UUID ELSE semen_produto_id END,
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
