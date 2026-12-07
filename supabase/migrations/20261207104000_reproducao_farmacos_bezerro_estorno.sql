-- ============================================================================
-- Reprodução: fármacos (baixa/estorno de estoque), bezerro a partir do parto
-- ----------------------------------------------------------------------------
-- Problemas confirmados:
--  1) register_reproduction_event chamava processar_saida_estoque(), função que
--     NÃO existe no banco: qualquer evento com fármaco de estoque falhava.
--  2) Editar um evento com fármacos reaplicava tudo (duplicava sanidade e estoque)
--     e o estorno da exclusão procurava uma referência que nunca era gravada.
--  3) O parto guardava sexo/brinco da cria mas não cadastrava o bezerro.
--
-- Correção:
--  - Baixa de estoque = linha SAIDA no razão (imutável) com '[REF:<evento>]'
--    em origem_destino, igual ao módulo de sanidade. Estorno = ENTRADA ligada à
--    linha original por '[REFMOV:<id da saída>]' (idempotente por linha, sobrevive
--    a várias edições).
--  - Editar com "substituir_produtos" = true: estorna os fármacos antigos e aplica
--    a lista nova (o formulário carrega os fármacos já aplicados). Sem a flag, os
--    fármacos existentes não são tocados.
--  - Parto com id_cria + "criar_bezerro" = true cadastra o bezerro (mãe, lote,
--    pasto, genealogia por brinco, peso ao nascer). Idempotente na edição; a
--    exclusão do parto remove o bezerro só se ele ainda não tiver sido pesado.
-- ============================================================================

-- ── Estorno dos fármacos de um evento (interna) ─────────────────────────────
CREATE OR REPLACE FUNCTION public.reproducao_estornar_produtos(p_event_id uuid, p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    INSERT INTO movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo,
        quantidade, custo_unitario, data_movimentacao,
        origem_destino, responsavel, created_at
    )
    SELECT m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
           m.quantidade, m.custo_unitario, CURRENT_DATE,
           '[ESTORNO] [REFMOV:' || m.id || '] ' || m.origem_destino, m.responsavel, NOW()
      FROM movimentacoes_estoque m
     WHERE m.tenant_id = p_tenant_id
       AND m.tipo = 'SAIDA'
       AND m.origem_destino LIKE '%[REF:' || p_event_id || ']%'
       AND m.origem_destino NOT LIKE '[ESTORNO%'
       AND NOT EXISTS (
           SELECT 1 FROM movimentacoes_estoque e
            WHERE e.tenant_id = p_tenant_id
              AND e.tipo = 'ENTRADA'
              AND e.origem_destino LIKE '[ESTORNO] [REFMOV:' || m.id || ']%'
       );

    DELETE FROM sanidade_animais
     WHERE tenant_id = p_tenant_id
       AND sanidade_id IN (
           SELECT id FROM sanidade
            WHERE tenant_id = p_tenant_id
              AND deleted_at IS NULL
              AND observacao LIKE '%[REF:' || p_event_id || ']%'
       );

    UPDATE sanidade
       SET deleted_at = NOW(), status = 'CANCELADO'
     WHERE tenant_id = p_tenant_id
       AND deleted_at IS NULL
       AND observacao LIKE '%[REF:' || p_event_id || ']%';
END;
$$;
REVOKE ALL ON FUNCTION public.reproducao_estornar_produtos(uuid, uuid) FROM PUBLIC, anon, authenticated;

-- ── Cadastro do bezerro a partir do parto (interna) ─────────────────────────
CREATE OR REPLACE FUNCTION public.reproducao_criar_bezerro(
    p_animal_id uuid,
    p_tenant_id uuid,
    p_payload jsonb,
    p_data date
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_mae RECORD;
    v_brinco text := btrim(p_payload->>'id_cria');
    v_sexo text := CASE WHEN p_payload->>'sexo_cria' ILIKE 'F%' THEN 'F' ELSE 'M' END;
    v_peso numeric := NULLIF(p_payload->>'peso_nascimento', '')::numeric;
    v_existente RECORD;
    v_concepcao text;
    v_touro text := NULLIF(btrim(COALESCE(p_payload->>'touro', '')), '');
BEGIN
    SELECT brinco, raca, fazenda_id, lote_id, pasto_id, especie_id, aptidao_id, finalidade
      INTO v_mae
      FROM animais WHERE id = p_animal_id AND tenant_id = p_tenant_id;

    IF v_mae.brinco IS NULL THEN
        RAISE EXCEPTION 'Matriz não encontrada para cadastrar o bezerro.';
    END IF;

    -- touro e tipo de concepção vêm da última cobertura da matriz
    SELECT tipo_evento, COALESCE(v_touro, touro)
      INTO v_concepcao, v_touro
      FROM eventos_reprodutivos
     WHERE animal_id = p_animal_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
       AND tipo_evento IN ('IATF', 'Monta')
       AND COALESCE(status, 'completed') = 'completed'
       AND data_evento <= p_data
     ORDER BY data_evento DESC
     LIMIT 1;
    v_concepcao := CASE v_concepcao WHEN 'IATF' THEN 'IATF' WHEN 'Monta' THEN 'Monta Natural' ELSE NULL END;

    SELECT id, mae_brinco, data_nascimento, origem, peso_inicial, peso_atual
      INTO v_existente
      FROM animais
     WHERE tenant_id = p_tenant_id AND brinco = v_brinco AND deleted_at IS NULL
     LIMIT 1;

    IF v_existente.id IS NOT NULL THEN
        -- Reedição do mesmo parto: atualiza sexo/peso se o bezerro ainda não foi pesado de novo.
        IF v_existente.mae_brinco = v_mae.brinco
           AND v_existente.data_nascimento = p_data
           AND v_existente.origem = 'Nascimento na fazenda' THEN
            UPDATE animais
               SET sexo = v_sexo,
                   categoria = CASE WHEN v_sexo = 'F' THEN 'Bezerra' ELSE 'Bezerro' END,
                   peso_inicial = COALESCE(v_peso, peso_inicial),
                   peso_atual = CASE WHEN peso_atual IS NOT DISTINCT FROM peso_inicial
                                     THEN COALESCE(v_peso, peso_atual) ELSE peso_atual END
             WHERE id = v_existente.id;
            RETURN;
        END IF;
        RAISE EXCEPTION 'O brinco % já está em uso por outro animal. Informe outro brinco para a cria.', v_brinco;
    END IF;

    INSERT INTO animais (
        tenant_id, fazenda_id, brinco, sexo, raca, categoria, status, data_nascimento,
        peso_inicial, peso_atual, lote_id, pasto_id, especie_id, aptidao_id, finalidade,
        origem, mae_brinco, pai_brinco, tipo_parto, tipo_concepcao
    ) VALUES (
        p_tenant_id, v_mae.fazenda_id, v_brinco, v_sexo, v_mae.raca,
        CASE WHEN v_sexo = 'F' THEN 'Bezerra' ELSE 'Bezerro' END,
        'ATIVO', p_data,
        v_peso, v_peso, v_mae.lote_id, v_mae.pasto_id, v_mae.especie_id, v_mae.aptidao_id, v_mae.finalidade,
        'Nascimento na fazenda', v_mae.brinco, v_touro,
        p_payload->>'resultado', v_concepcao
    );
END;
$$;
REVOKE ALL ON FUNCTION public.reproducao_criar_bezerro(uuid, uuid, jsonb, date) FROM PUBLIC, anon, authenticated;

-- ── register_reproduction_event ─────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.register_reproduction_event(
    p_repro_payload JSONB,
    p_animal_id UUID,
    p_resultado TEXT,
    p_produtos JSONB,
    p_insert_payload JSONB,
    p_event_id UUID DEFAULT NULL
) RETURNS UUID AS $$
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
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    p_produtos := COALESCE(p_produtos, '[]'::jsonb);
    v_tem_produtos := jsonb_array_length(p_produtos) > 0;
    v_responsavel := COALESCE(NULLIF(p_repro_payload->>'tecnico', ''), 'Sistema Automático');

    IF (p_insert_payload->>'tenant_id')::UUID IS NOT NULL AND (p_insert_payload->>'tenant_id')::UUID != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM animais WHERE id = p_animal_id AND tenant_id = v_auth_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: animal não pertence ao tenant da sessão.';
    END IF;

    IF v_data_evento IS NULL THEN
        RAISE EXCEPTION 'A data do evento é obrigatória.';
    END IF;

    IF v_dias IS NOT NULL AND (v_dias < 0 OR v_dias > 300) THEN
        RAISE EXCEPTION 'Dias de gestação inválidos (0 a 300).';
    END IF;
    IF NULLIF(p_repro_payload->>'peso_nascimento', '') IS NOT NULL
       AND ((p_repro_payload->>'peso_nascimento')::NUMERIC <= 0 OR (p_repro_payload->>'peso_nascimento')::NUMERIC > 90) THEN
        RAISE EXCEPTION 'Peso ao nascer inválido (0 a 90 kg).';
    END IF;

    -- Data de cobertura inferida (nunca sobrescreve o que o app mandou).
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

    -- Custo do evento: custo médio do cadastro (o mesmo que a baixa de estoque usa).
    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Quantidade do fármaco deve ser maior que zero.';
            END IF;
            SELECT COALESCE(NULLIF(custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0)
              INTO v_custo_unit
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Fármaco não encontrado no cadastro de produtos.';
            END IF;
            v_total_custo_repro := v_total_custo_repro + v_qtd * COALESCE(v_custo_unit, 0);
        END LOOP;
    END IF;

    -- Edição que substitui os fármacos: desfaz a aplicação anterior (estoque + sanidade).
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
            observacoes = p_repro_payload->>'observacoes',
            data_evento = v_data_evento,
            data_cobertura = v_cobertura,
            data_parto_previsto = NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            -- sem mexer nos fármacos, o custo já apurado é preservado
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
            sexo_cria = p_repro_payload->>'sexo_cria',
            id_cria = p_repro_payload->>'id_cria'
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
            v_auth_tenant,
            v_fazenda
        ) RETURNING id INTO v_event_id;
    END IF;

    -- Fase do animal derivada do histórico (não do último lançamento).
    PERFORM public.recalcular_fase_reprodutiva(p_animal_id, v_auth_tenant);

    -- Bezerro a partir do parto (só parto vivo e concluído, com brinco informado).
    IF v_tipo = 'Parto'
       AND COALESCE(p_repro_payload->>'resultado', '') <> 'Aborto'
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND COALESCE((p_repro_payload->>'criar_bezerro')::BOOLEAN, false)
       AND NULLIF(btrim(COALESCE(p_repro_payload->>'id_cria', '')), '') IS NOT NULL THEN
        PERFORM public.reproducao_criar_bezerro(p_animal_id, v_auth_tenant, p_repro_payload, v_data_evento);
    END IF;

    -- Fármacos: sanidade + baixa no estoque (razão imutável, SAIDA com referência).
    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            SELECT id, is_storable, nome, custo_medio INTO v_produto_db
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;

            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            v_custo_unit := COALESCE(NULLIF(v_produto_db.custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0);

            INSERT INTO sanidade (
                produto, produto_id, dose, data_manejo, animal_id, status, observacao, tenant_id, fazenda_id
            ) VALUES (
                COALESCE(v_produto_db.nome, 'Produto'),
                v_produto_db.id,
                v_qtd || ' un',
                v_data_evento,
                p_animal_id,
                'REALIZADO',
                'Fármaco aplicado em manejo reprodutivo [REF:' || v_event_id || ']',
                v_auth_tenant,
                v_fazenda
            ) RETURNING id INTO v_sanidade_id;

            INSERT INTO sanidade_animais (
                sanidade_id, animal_id, produto_id, quantidade_dose, valor_unitario_aplicado,
                data_aplicacao, valor_total_aplicado, tenant_id, fazenda_id
            ) VALUES (
                v_sanidade_id, p_animal_id, v_produto_db.id, v_qtd, v_custo_unit,
                v_data_evento, v_qtd * v_custo_unit, v_auth_tenant, v_fazenda
            );

            IF v_produto_db.is_storable = TRUE AND NULLIF(v_produto->>'deposito_id', '') IS NOT NULL THEN
                IF NOT EXISTS (SELECT 1 FROM depositos WHERE id = (v_produto->>'deposito_id')::UUID AND tenant_id = v_auth_tenant) THEN
                    RAISE EXCEPTION 'Depósito inválido para a baixa de estoque.';
                END IF;

                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, v_fazenda, v_produto_db.id, (v_produto->>'deposito_id')::UUID, 'SAIDA',
                    v_qtd, v_custo_unit, v_data_evento,
                    'Manejo Reprodutivo [REF:' || v_event_id || ']: ' || COALESCE(v_produto_db.nome, 'Fármaco'),
                    v_responsavel
                );
            END IF;
        END LOOP;
    END IF;

    RETURN v_event_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- ── rpc_delete_reproduction_event ───────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.rpc_delete_reproduction_event(p_event_id UUID, p_tenant_id UUID)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_animal_id UUID;
    v_ev RECORD;
    v_mae_brinco TEXT;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT animal_id, tipo_evento, resultado, id_cria, data_evento INTO v_ev
      FROM eventos_reprodutivos
     WHERE id = p_event_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    v_animal_id := v_ev.animal_id;

    IF v_animal_id IS NULL THEN
        RAISE EXCEPTION 'Evento reprodutivo não encontrado ou já excluído.';
    END IF;

    PERFORM public.reproducao_estornar_produtos(p_event_id, v_auth_tenant);

    -- Bezerro cadastrado por este parto: sai junto, mas só se ainda não foi pesado de novo.
    IF v_ev.tipo_evento = 'Parto' AND NULLIF(btrim(COALESCE(v_ev.id_cria, '')), '') IS NOT NULL THEN
        SELECT brinco INTO v_mae_brinco FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
        UPDATE animais
           SET deleted_at = NOW(), status = 'EXCLUIDO'
         WHERE tenant_id = v_auth_tenant
           AND brinco = btrim(v_ev.id_cria)
           AND mae_brinco = v_mae_brinco
           AND data_nascimento = v_ev.data_evento
           AND origem = 'Nascimento na fazenda'
           AND deleted_at IS NULL
           AND status = 'ATIVO'
           AND peso_atual IS NOT DISTINCT FROM peso_inicial;
    END IF;

    UPDATE public.eventos_reprodutivos
       SET deleted_at = NOW(), status = 'CANCELADO'
     WHERE tenant_id = v_auth_tenant AND id = p_event_id;

    PERFORM public.recalcular_fase_reprodutiva(v_animal_id, v_auth_tenant);
END;
$$;
