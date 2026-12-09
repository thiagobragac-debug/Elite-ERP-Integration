-- PCT-14 · Fase do custo pela DATA do manejo (pedido do dono, 09/12/2026).
-- Depende de 20261223100000_pct14_motor_custo_animal.sql (fn_fase_custo_em).
--
-- Antes: register_health_event e rpc_confirm_health_event gravavam sanidade_animais.fase = CONFINAMENTO se o lote
-- tinha confinamento aberto AGORA, senão RECRIA. Agora: CONFINAMENTO se existe confinamento do lote com
-- data_inicio <= data do manejo e (data_fim nula ou >= data); senão RECRIA. Vale ao lançar, ao confirmar um manejo
-- agendado e ao editar a data (trg_sanidade_data_move_filhos reclassifica as linhas do manejo).
-- Manejo de um animal só (sem lote no manejo) usa o lote em que o animal está.
-- Em 09/12/2026 havia 26 linhas, todas RECRIA: sem retroativo. A visão vw_custo_animal_lancamentos já calcula a fase
-- pela data. Nutrição (apply_nutrition_feed) segue a mesma regra no PCT-23.
--
-- Cada função foi reescrita a partir da definição VIVA no banco; só mudou o trecho da fase. As guardas de permissão
-- (PCT-04), de sessão de suporte (PCT-03c) e o custo pela data (PCT-10/D-10) estão como no banco.

CREATE OR REPLACE FUNCTION public.register_health_event(p_payload json, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    item JSON;
    v_sanidade_id UUID;
    v_produto_id UUID;
    v_produto_nome TEXT;
    v_unidade TEXT;
    v_custo_medio NUMERIC;
    v_is_storable BOOLEAN;
    v_deposito_id UUID;
    v_animal RECORD;
    v_fase TEXT;
    v_dose NUMERIC;
    v_total_qty NUMERIC;
    v_status TEXT;
    v_data DATE;
    v_animal_id UUID;
    v_lote_id UUID;
    v_carencia_abate INT;
    v_carencia_leite INT;
    v_prod_abate INT;
    v_prod_leite INT;
    v_deposito_req UUID;
    v_validade DATE;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL
          AND current_setting('tauze.origem_reproducao', true) IS DISTINCT FROM '1'
          AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    FOR item IN SELECT * FROM json_array_elements(p_payload)
    LOOP
        v_status    := COALESCE(NULLIF(item->>'status', ''), 'REALIZADO');
        v_data      := (item->>'data_manejo')::DATE;
        v_animal_id := NULLIF(item->>'animal_id', '')::UUID;
        v_lote_id   := NULLIF(item->>'lote_id', '')::UUID;

        IF v_status NOT IN ('REALIZADO', 'PENDENTE') THEN
            RAISE EXCEPTION 'Status sanitário inválido: %. Use REALIZADO ou PENDENTE.', v_status;
        END IF;
        IF v_data IS NULL THEN
            RAISE EXCEPTION 'Informe a data do manejo sanitário.';
        END IF;
        IF v_status = 'REALIZADO' AND v_data > CURRENT_DATE THEN
            RAISE EXCEPTION 'Data futura não permitida para manejo REALIZADO (%). Use o status PENDENTE para agendar.', v_data;
        END IF;
        IF v_animal_id IS NULL AND v_lote_id IS NULL THEN
            RAISE EXCEPTION 'Informe o animal ou o lote alvo do manejo sanitário.';
        END IF;
        IF v_animal_id IS NOT NULL AND v_lote_id IS NOT NULL THEN
            RAISE EXCEPTION 'Informe apenas um alvo: animal OU lote.';
        END IF;
        IF v_animal_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL
        ) THEN
            RAISE EXCEPTION 'Animal não encontrado neste tenant.';
        END IF;
        IF v_lote_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM lotes WHERE id = v_lote_id AND tenant_id = v_auth_tenant
        ) THEN
            RAISE EXCEPTION 'Lote não encontrado neste tenant.';
        END IF;

        v_produto_id := NULLIF(item->>'produto_id', '')::UUID;
        v_produto_nome := item->>'produto';
        v_unidade := NULL;
        v_custo_medio := 0;
        v_is_storable := FALSE;
        v_deposito_id := NULL;
        v_prod_abate := 0;
        v_prod_leite := 0;

        IF v_produto_id IS NULL AND COALESCE(item->>'produto', '') <> '' THEN
            SELECT id INTO v_produto_id FROM produtos
            WHERE nome = (item->>'produto') AND tenant_id = v_auth_tenant AND deleted_at IS NULL
            ORDER BY created_at LIMIT 1;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            SELECT nome, custo_medio, is_storable,
                   COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un'),
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0),
                   COALESCE(carencia_leite_dias, 0)
            INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade, v_prod_abate, v_prod_leite
            FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Produto não encontrado neste tenant.';
            END IF;
            v_custo_medio := COALESCE(v_custo_medio, 0);
        END IF;

        -- Produto do estoque sem dose: a conversão devolvia "1 unidade" e baixava 1 frasco/litro/kg
        -- POR ANIMAL (300 cabeças = 300 frascos). Só vale para manejo realizado: o agendado pode
        -- ser completado na confirmação.
        IF v_status = 'REALIZADO' AND v_produto_id IS NOT NULL
           AND COALESCE(item->>'dose', '') !~ '[0-9]' THEN
            RAISE EXCEPTION 'Informe a dose do produto "%": sem ela o sistema baixaria 1 unidade do estoque por animal.',
                COALESCE(v_produto_nome, item->>'produto', '—') USING ERRCODE = 'P0001';
        END IF;

        -- Frasco vencido não pode ser aplicado: rastreabilidade do produto (lote e validade).
        v_validade := NULLIF(item->>'validade_produto', '')::DATE;
        IF v_status = 'REALIZADO' AND v_validade IS NOT NULL AND v_validade < v_data THEN
            RAISE EXCEPTION 'Frasco vencido: a validade informada (%) é anterior à data do manejo (%).',
                to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;

        v_carencia_abate := GREATEST(COALESCE(NULLIF(item->>'carencia_abate_dias', '')::INT, 0), v_prod_abate, 0);
        v_carencia_leite := GREATEST(COALESCE(NULLIF(item->>'carencia_leite_dias', '')::INT, 0), v_prod_leite, 0);

        v_deposito_req := NULLIF(item->>'deposito_id', '')::UUID;
        IF v_deposito_req IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM depositos
             WHERE id = v_deposito_req AND tenant_id = v_auth_tenant AND deleted_at IS NULL
               AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ) THEN
            RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
        END IF;

        INSERT INTO sanidade (
            tenant_id, fazenda_id, lote_id, animal_id, data_manejo,
            titulo, produto, produto_id, dose,
            tipo, status, veterinario, observacao,
            via_aplicacao, local_aplicacao, aplicador, receituario,
            data_revisao, temperatura_aplicacao, custo,
            carencia_dias, carencia_abate_dias, carencia_leite_dias,
            deposito_id, lote_produto, validade_produto, created_at, updated_at
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_lote_id, v_animal_id, v_data,
            item->>'titulo', item->>'produto', v_produto_id, item->>'dose',
            item->>'tipo', v_status,
            COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', '')),
            COALESCE(item->>'observacao', item->>'observacoes'),
            NULLIF(item->>'via_aplicacao', ''), NULLIF(item->>'local_aplicacao', ''),
            NULLIF(item->>'aplicador', ''), NULLIF(item->>'receituario', ''),
            NULLIF(item->>'data_revisao', '')::DATE, NULLIF(item->>'temperatura_aplicacao', ''),
            COALESCE(NULLIF(item->>'custo', '')::NUMERIC, 0),
            v_carencia_abate, v_carencia_abate, v_carencia_leite,
            v_deposito_req, NULLIF(btrim(item->>'lote_produto'), ''), v_validade, NOW(), NOW()
        ) RETURNING id INTO v_sanidade_id;

        IF v_status <> 'REALIZADO' THEN
            -- Agendado: já valida a conversão de unidade p/ o erro aparecer no agendamento,
            -- não só quando o manejo for confirmado.
            -- (peso fictício de 1 kg: aqui só interessa se a UNIDADE converte.)
            IF v_produto_id IS NOT NULL THEN
                PERFORM public.fn_dose_para_estoque(item->>'dose', v_unidade, 1, v_produto_nome);
            END IF;
            CONTINUE;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            v_deposito_req := NULLIF(item->>'deposito_id', '')::UUID;
            IF v_deposito_req IS NOT NULL THEN
                SELECT id INTO v_deposito_id
                FROM depositos
                WHERE id = v_deposito_req
                  AND tenant_id = v_auth_tenant
                  AND deleted_at IS NULL
                  AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL);
                IF v_deposito_id IS NULL THEN
                    RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
                END IF;
            ELSE
            SELECT id INTO v_deposito_id
            FROM depositos
            WHERE tenant_id = v_auth_tenant
              AND deleted_at IS NULL
              AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
            ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
            LIMIT 1;
            END IF;
        END IF;

        -- Custo pelo custo médio do produto NA DATA do manejo (lançamento retroativo). Sem histórico de
        -- entradas até a data, vale o custo atual (nunca recalcula com zero).
        v_retro := FALSE;
        IF v_produto_id IS NOT NULL AND v_data < v_hoje THEN
            SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
              FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_id, v_deposito_id, v_data) i;
            IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                v_custo_medio := v_cm_data;
                v_retro := TRUE;
            END IF;
        END IF;

        v_total_qty := 0;
        -- Fase do custo pela DATA do manejo, não pelo dia em que foi digitado (PCT-14): CONFINAMENTO se o lote tinha
        -- confinamento aberto naquele dia. Manejo de um animal só usa o lote em que ele está.
        v_fase := public.fn_fase_custo_em(v_auth_tenant,
                      COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = v_animal_id AND a.tenant_id = v_auth_tenant)),
                      v_data);
        IF v_lote_id IS NOT NULL THEN

            IF NOT EXISTS (SELECT 1 FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant
                          AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
            LOOP
                v_dose := CASE WHEN v_produto_id IS NOT NULL
                               THEN public.fn_dose_para_estoque(item->>'dose', v_unidade, v_animal.peso_atual, v_produto_nome)
                               ELSE public.parse_dose_numeric(item->>'dose') END;
                v_total_qty := v_total_qty + v_dose;
                INSERT INTO sanidade_animais (
                    tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                    quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal.id, v_produto_id,
                    v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
                );
            END LOOP;
        ELSE
            SELECT peso_atual INTO v_dose FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque(item->>'dose', v_unidade, v_dose, v_produto_nome)
                           ELSE public.parse_dose_numeric(item->>'dose') END;
            v_total_qty := v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal_id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
            );
        END IF;

        -- O gatilho do INSERT em sanidade_animais grava o custo ATUAL do saldo: corrige para o custo da data
        -- (UPDATE só das colunas valor_* não dispara aquele gatilho) e pede à saída para manter o custo informado.
        IF v_retro THEN
            UPDATE sanidade_animais
               SET valor_unitario_aplicado = v_custo_medio,
                   valor_total_aplicado = COALESCE(quantidade_dose, 0) * v_custo_medio
             WHERE sanidade_id = v_sanidade_id AND tenant_id = v_auth_tenant;
            PERFORM set_config('tauze.manter_custo', '1', true);
        END IF;

        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, 'SAIDA',
                v_total_qty, v_custo_medio, v_data,
                'Manejo Sanitário [REF:' || v_sanidade_id || ']: ' || COALESCE(item->>'titulo', item->>'produto', 'Aplicação'),
                COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', ''), 'Sistema Automático')
            );
        END IF;

        PERFORM set_config('tauze.manter_custo', '', true);

        -- Custo TOTAL do manejo (soma dos animais atendidos); antes era o de um animal só.
        IF v_produto_id IS NOT NULL THEN
            UPDATE sanidade
               SET custo = COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                      WHERE sanidade_id = v_sanidade_id), custo)
             WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
        END IF;
    END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_confirm_health_event(p_id uuid, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_animal_id UUID;
    v_lote_id UUID;
    v_data_manejo DATE;
    v_produto_id UUID;
    v_dose_txt TEXT;
    v_produto_nome TEXT;
    v_unidade TEXT;
    v_dose NUMERIC;
    v_total_qty NUMERIC := 0;
    v_custo_medio NUMERIC := 0;
    v_is_storable BOOLEAN := FALSE;
    v_animal RECORD;
    p_deposito_id UUID;
    v_deposito_sel UUID;
    v_validade DATE;
    v_fase TEXT := 'RECRIA';
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_car_abate INT;
    v_car_leite INT;
    v_prod_abate INT := 0;
    v_prod_leite INT := 0;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN := FALSE;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para confirmar manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    SELECT animal_id, lote_id, data_manejo, produto_id, dose, deposito_id, validade_produto,
           GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
           coalesce(carencia_leite_dias, 0)
    INTO v_animal_id, v_lote_id, v_data_manejo, v_produto_id, v_dose_txt, v_deposito_sel, v_validade,
         v_car_abate, v_car_leite
    FROM sanidade
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'PENDENTE' AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou não está mais PENDENTE.';
    END IF;
    IF v_data_manejo > v_hoje THEN
        RAISE EXCEPTION 'Não é possível confirmar como REALIZADO um manejo com data futura (%).', v_data_manejo;
    END IF;

    IF v_produto_id IS NOT NULL THEN
        SELECT nome, custo_medio, is_storable,
               COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un'),
               GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
               coalesce(carencia_leite_dias, 0)
        INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade, v_prod_abate, v_prod_leite
        FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Produto não encontrado neste tenant.';
        END IF;
        v_custo_medio := COALESCE(v_custo_medio, 0);

        -- Mesmas travas do lançamento novo (register_health_event): sem dose a conversão devolve
        -- 1 unidade e baixaria 1 frasco por animal; frasco vencido não pode ser aplicado.
        IF coalesce(v_dose_txt, '') !~ '[0-9]' THEN
            RAISE EXCEPTION 'Informe a dose do produto antes de confirmar: sem ela o sistema baixaria 1 unidade do estoque por animal.'
                USING ERRCODE = 'P0001';
        END IF;
        IF v_validade IS NOT NULL AND v_validade < v_data_manejo THEN
            RAISE EXCEPTION 'Frasco vencido: a validade informada (%) é anterior à data do manejo (%).',
                to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data_manejo, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;
        -- Carência: vale a maior entre a da linha e a do cadastro atual do produto.
        v_car_abate := GREATEST(v_car_abate, v_prod_abate);
        v_car_leite := GREATEST(v_car_leite, v_prod_leite);

        IF v_deposito_sel IS NOT NULL THEN
            SELECT id INTO p_deposito_id
            FROM depositos
            WHERE id = v_deposito_sel AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
        END IF;
        IF p_deposito_id IS NULL THEN
        SELECT id INTO p_deposito_id
        FROM depositos
        WHERE tenant_id = v_auth_tenant
          AND deleted_at IS NULL
          AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
        LIMIT 1;
        END IF;
    END IF;

    -- Custo pelo custo médio do produto NA DATA do manejo (confirmação de manejo agendado com data passada).
    IF v_produto_id IS NOT NULL AND v_data_manejo < v_hoje THEN
        SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
          FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_id, p_deposito_id, v_data_manejo) i;
        IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
            v_custo_medio := v_cm_data;
            v_retro := TRUE;
        END IF;
    END IF;

    -- A conversão roda ANTES de gravar REALIZADO: se falhar, nada é alterado.
    -- Fase do custo pela DATA do manejo, não pelo dia da confirmação (PCT-14).
    v_fase := public.fn_fase_custo_em(v_auth_tenant,
                  COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = v_animal_id AND a.tenant_id = v_auth_tenant)),
                  v_data_manejo);
    IF v_lote_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant
                          AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
        LOOP
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque(v_dose_txt, v_unidade, v_animal.peso_atual, v_produto_nome)
                           ELSE public.parse_dose_numeric(v_dose_txt) END;
            v_total_qty := v_total_qty + v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, p_id, v_animal.id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo, v_fase
            );
        END LOOP;
    ELSIF v_animal_id IS NOT NULL THEN
        SELECT peso_atual INTO v_dose FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
        v_dose := CASE WHEN v_produto_id IS NOT NULL
                       THEN public.fn_dose_para_estoque(v_dose_txt, v_unidade, v_dose, v_produto_nome)
                       ELSE public.parse_dose_numeric(v_dose_txt) END;
        v_total_qty := v_dose;
        INSERT INTO sanidade_animais (
            tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
            quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
        ) VALUES (
            v_auth_tenant, p_fazenda_id, p_id, v_animal_id, v_produto_id,
            v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo, v_fase
        );
    END IF;

    -- O gatilho do INSERT em sanidade_animais grava o custo ATUAL do saldo: corrige para o custo da data
    -- (UPDATE só das colunas valor_* não dispara aquele gatilho).
    IF v_retro THEN
        UPDATE sanidade_animais
           SET valor_unitario_aplicado = v_custo_medio,
               valor_total_aplicado = COALESCE(quantidade_dose, 0) * v_custo_medio
         WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
    END IF;

    UPDATE sanidade
       SET status = 'REALIZADO',
           carencia_abate_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_abate_dias END,
           carencia_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_dias END,
           carencia_leite_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_leite ELSE carencia_leite_dias END,
           custo = CASE WHEN v_produto_id IS NOT NULL
                        THEN COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                        WHERE sanidade_id = p_id), custo)
                        ELSE custo END,
           updated_at = NOW()
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    IF v_retro THEN
        PERFORM set_config('tauze.manter_custo', '1', true);
    END IF;
    IF v_is_storable AND v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
        INSERT INTO movimentacoes_estoque (
            tenant_id, fazenda_id, produto_id, deposito_id, tipo,
            quantidade, custo_unitario, data_movimentacao,
            origem_destino, responsavel
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_produto_id, p_deposito_id, 'SAIDA',
            v_total_qty, v_custo_medio, v_data_manejo,
            'Manejo Sanitário confirmado [REF:' || p_id || ']', 'Sistema Automático'
        );
    END IF;
    PERFORM set_config('tauze.manter_custo', '', true);
END;
$function$;

CREATE OR REPLACE FUNCTION public.trg_sanidade_data_move_filhos()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_ref RECORD;
    v_m TEXT[];
    v_dias INT;
    v_antiga TEXT := to_char(OLD.data_manejo, 'DD/MM/YYYY');
    v_nova TEXT := to_char(NEW.data_manejo, 'DD/MM/YYYY');
    v_mov RECORD;
    v_parte RECORD;
    v_soma NUMERIC;
    v_dep UUID;
    v_custo NUMERIC;
    v_tem BOOLEAN;
    v_recalc BOOLEAN := FALSE;
    v_tem_saida BOOLEAN;
    v_move_saida BOOLEAN;
BEGIN
    IF NEW.data_manejo IS NOT DISTINCT FROM OLD.data_manejo OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;

    -- Custo na NOVA data (calculado ANTES de lançar qualquer coisa, para o estorno não entrar na média).
    -- Só recalcula se há histórico de entradas até a nova data (senão mantém o custo atual do manejo) e se a saída
    -- de estoque, quando existe, é a que vai ser movida (senão custo e saída ficariam em datas diferentes).
    SELECT EXISTS (SELECT 1 FROM movimentacoes_estoque m
                    WHERE m.tenant_id = NEW.tenant_id AND m.tipo = 'SAIDA'
                      AND m.origem_destino LIKE '%[REF:' || NEW.id || ']%' AND m.origem_destino NOT LIKE '[ESTORNO%'
                      AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                                       WHERE x.tenant_id = NEW.tenant_id AND x.observacao = 'estorno_de:' || m.id::text)),
           EXISTS (SELECT 1 FROM movimentacoes_estoque m
                    WHERE m.tenant_id = NEW.tenant_id AND m.tipo = 'SAIDA'
                      AND m.origem_destino LIKE '%[REF:' || NEW.id || ']%' AND m.origem_destino NOT LIKE '[ESTORNO%'
                      AND m.data_movimentacao::date = OLD.data_manejo
                      AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                                       WHERE x.tenant_id = NEW.tenant_id AND x.observacao = 'estorno_de:' || m.id::text))
      INTO v_tem_saida, v_move_saida;
    IF upper(coalesce(NEW.status, '')) = 'REALIZADO' AND NEW.produto_id IS NOT NULL AND (v_move_saida OR NOT v_tem_saida) THEN
        SELECT m.deposito_id INTO v_dep FROM movimentacoes_estoque m
         WHERE m.tenant_id = NEW.tenant_id AND m.tipo = 'SAIDA'
           AND m.origem_destino LIKE '%[REF:' || NEW.id || ']%' AND m.origem_destino NOT LIKE '[ESTORNO%'
           AND m.data_movimentacao::date = OLD.data_manejo
         ORDER BY m.created_at LIMIT 1;
        v_dep := COALESCE(v_dep, NEW.deposito_id);
        SELECT i.custo_medio, i.tem_historico INTO v_custo, v_tem
          FROM public.fn_custo_medio_em_info(NEW.tenant_id, NEW.produto_id, v_dep, NEW.data_manejo) i;
        v_recalc := COALESCE(v_tem, FALSE) AND COALESCE(v_custo, 0) > 0;
    END IF;

    -- Saída de estoque do manejo: o razão é imutável, então estorna na data antiga e lança de novo na data nova.
    -- Só as saídas que estão na data antiga do manejo (a baixa nasce na data do manejo) e ainda não estornadas.
    IF EXISTS (SELECT 1 FROM movimentacoes_estoque m
                WHERE m.tenant_id = NEW.tenant_id AND m.tipo = 'SAIDA'
                  AND m.origem_destino LIKE '%[REF:' || NEW.id || ']%' AND m.origem_destino NOT LIKE '[ESTORNO%'
                  AND m.data_movimentacao::date = OLD.data_manejo
                  AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                                   WHERE x.tenant_id = NEW.tenant_id AND x.observacao = 'estorno_de:' || m.id::text)) THEN
        PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
        PERFORM set_config('tauze.manter_custo', '1', true);
        FOR v_mov IN
            SELECT m.* FROM movimentacoes_estoque m
             WHERE m.tenant_id = NEW.tenant_id AND m.tipo = 'SAIDA'
               AND m.origem_destino LIKE '%[REF:' || NEW.id || ']%' AND m.origem_destino NOT LIKE '[ESTORNO%'
               AND m.data_movimentacao::date = OLD.data_manejo
               AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                                WHERE x.tenant_id = NEW.tenant_id AND x.observacao = 'estorno_de:' || m.id::text)
             ORDER BY m.created_at
        LOOP
            -- estorno na data ANTIGA (se o mês dela estiver fechado, o servidor recusa)
            IF NULLIF(NULLIF(btrim(COALESCE(v_mov.lote, '')), ''), 'GERAL') IS NULL THEN
                v_soma := 0;
                FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(v_mov.tenant_id, v_mov.id) LOOP
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                        data_movimentacao, origem_destino, responsavel, lote, data_validade, observacao
                    ) VALUES (
                        v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, 'ENTRADA', v_parte.quantidade, v_mov.custo_unitario,
                        v_mov.data_movimentacao, 'Estorno de movimentação ' || left(v_mov.id::TEXT, 8), 'Sistema Automático',
                        v_parte.lote, v_parte.validade, 'estorno_de:' || v_mov.id::TEXT
                    );
                    v_soma := v_soma + v_parte.quantidade;
                END LOOP;
                IF v_soma < v_mov.quantidade THEN
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                        data_movimentacao, origem_destino, responsavel, lote, data_validade, observacao
                    ) VALUES (
                        v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, 'ENTRADA', v_mov.quantidade - v_soma, v_mov.custo_unitario,
                        v_mov.data_movimentacao, 'Estorno de movimentação ' || left(v_mov.id::TEXT, 8), 'Sistema Automático',
                        NULL, NULL, 'estorno_de:' || v_mov.id::TEXT
                    );
                END IF;
            ELSE
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                    data_movimentacao, origem_destino, responsavel, lote, data_validade, observacao
                ) VALUES (
                    v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, 'ENTRADA', v_mov.quantidade, v_mov.custo_unitario,
                    v_mov.data_movimentacao, 'Estorno de movimentação ' || left(v_mov.id::TEXT, 8), 'Sistema Automático',
                    v_mov.lote, v_mov.data_validade, 'estorno_de:' || v_mov.id::TEXT
                );
            END IF;

            -- a mesma saída, na data NOVA, com o mesmo custo
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                data_movimentacao, origem_destino, responsavel, lote, data_validade, observacao,
                animal_id, lote_pecuario_id
            ) VALUES (
                v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, 'SAIDA', v_mov.quantidade, CASE WHEN v_recalc THEN v_custo ELSE v_mov.custo_unitario END,
                NEW.data_manejo, v_mov.origem_destino, v_mov.responsavel, v_mov.lote, v_mov.data_validade, v_mov.observacao,
                v_mov.animal_id, v_mov.lote_pecuario_id
            );
        END LOOP;
        PERFORM set_config('tauze.estorno_pelo_documento', '', true);
        PERFORM set_config('tauze.manter_custo', '', true);
    END IF;

    -- A fase do custo acompanha a nova data (PCT-14): CONFINAMENTO se o lote tinha confinamento aberto nela.
    UPDATE sanidade_animais
       SET data_aplicacao = NEW.data_manejo,
           fase = public.fn_fase_custo_em(NEW.tenant_id,
                      COALESCE(NEW.lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = NEW.animal_id AND a.tenant_id = NEW.tenant_id)),
                      NEW.data_manejo)
     WHERE sanidade_id = NEW.id AND tenant_id = NEW.tenant_id;

    -- Custo do manejo pelo custo médio da NOVA data (só atualiza as colunas de valor: não dispara o gatilho que
    -- recalcula o custo pelo saldo atual, que só roda ao trocar produto/dose).
    IF v_recalc THEN
        UPDATE sanidade_animais
           SET valor_unitario_aplicado = v_custo,
               valor_total_aplicado = quantidade_dose * v_custo
         WHERE sanidade_id = NEW.id AND tenant_id = NEW.tenant_id;
        IF FOUND THEN
            UPDATE sanidade
               SET custo = COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                      WHERE sanidade_id = NEW.id AND tenant_id = NEW.tenant_id), custo),
                   updated_at = now()
             WHERE id = NEW.id AND tenant_id = NEW.tenant_id;
        END IF;
    END IF;

    FOR v_ref IN
        SELECT r.id, r.observacao
          FROM sanidade r
         WHERE r.tenant_id = NEW.tenant_id
           AND r.id <> NEW.id
           AND r.deleted_at IS NULL
           AND upper(coalesce(r.status, '')) = 'PENDENTE'
           AND r.produto_id IS NOT DISTINCT FROM NEW.produto_id
           AND r.animal_id IS NOT DISTINCT FROM NEW.animal_id
           AND r.lote_id IS NOT DISTINCT FROM NEW.lote_id
           AND r.observacao LIKE 'Reforço agendado (D+%) do manejo de ' || v_antiga
    LOOP
        v_m := regexp_match(v_ref.observacao, '^Reforço agendado \(D\+([0-9]+)\) do manejo de ');
        IF v_m IS NULL THEN
            CONTINUE;
        END IF;
        v_dias := v_m[1]::INT;
        UPDATE sanidade
           SET data_manejo = NEW.data_manejo + v_dias,
               observacao = 'Reforço agendado (D+' || v_dias || ') do manejo de ' || v_nova,
               updated_at = now()
         WHERE id = v_ref.id AND tenant_id = NEW.tenant_id;
    END LOOP;
    RETURN NEW;
END;
$function$;
