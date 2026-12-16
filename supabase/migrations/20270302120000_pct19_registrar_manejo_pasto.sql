-- PCT-19 (REB-16, REB-19): manejo de pastagem com produto, dose, área, custo e baixa de estoque.
-- registrar_manejo_pasto(payload jsonb): numa transação grava o manejo em pasto_manejos, baixa o insumo do estoque
-- pelo CUSTO MÉDIO NA DATA do manejo (D-10; mesma fn_trato_custo_em do trato: depósito de terceiros custa zero),
-- e atualiza pastos (última adubação, carência, status) com as regras que estavam em PastureManejoForm.
-- Depende de 20270302100000. NUNCA aplicar com `supabase db push`.
-- Reverter: DROP FUNCTION public.registrar_manejo_pasto(jsonb). A saída de estoque lançada fica no razão (imutável).
--
-- payload: tenant_id, pasto_id, tipo (ADUBACAO|CALAGEM|ROCADA|HERBICIDA|DEFENSIVO|MEDICAO_ALTURA|OUTRO), data_manejo,
--   area_tratada_ha (padrão: área do pasto), produto_id + deposito_id (opcionais), quantidade OU dose_por_ha,
--   maquina_id + horas_maquina, carencia_dias (herbicida/defensivo), altura_cm (+ momento ROTINA|ENTRADA|SAIDA),
--   novo_status (grazing|resting|degraded), observacoes, chave (idempotência, opcional).

CREATE OR REPLACE FUNCTION public.registrar_manejo_pasto(p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := NULLIF(p_payload->>'tenant_id', '')::uuid;
    v_pasto_id uuid := NULLIF(p_payload->>'pasto_id', '')::uuid;
    v_tipo     text := upper(btrim(COALESCE(p_payload->>'tipo', '')));
    v_data     date := NULLIF(p_payload->>'data_manejo', '')::date;
    v_hoje     date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_area_pasto numeric;
    v_area     numeric;
    v_produto  uuid := NULLIF(p_payload->>'produto_id', '')::uuid;
    v_deposito uuid := NULLIF(p_payload->>'deposito_id', '')::uuid;
    v_qtd      numeric := NULLIF(p_payload->>'quantidade', '')::numeric;
    v_dose     numeric := NULLIF(p_payload->>'dose_por_ha', '')::numeric;
    v_maquina  uuid := NULLIF(p_payload->>'maquina_id', '')::uuid;
    v_horas    numeric := NULLIF(p_payload->>'horas_maquina', '')::numeric;
    v_carencia int := NULLIF(p_payload->>'carencia_dias', '')::int;
    v_altura   numeric := NULLIF(p_payload->>'altura_cm', '')::numeric;
    v_momento  text := upper(NULLIF(btrim(COALESCE(p_payload->>'momento', '')), ''));
    v_status_novo text := NULLIF(btrim(COALESCE(p_payload->>'novo_status', '')), '');
    v_obs      text := NULLIF(btrim(COALESCE(p_payload->>'observacoes', '')), '');
    v_chave    text := NULLIF(btrim(COALESCE(p_payload->>'chave', '')), '');
    v_pasto    RECORD;
    v_prod     RECORD;
    v_dep      RECORD;
    v_custo_un numeric := NULL;
    v_custo_total numeric := 0;
    v_mov_id   uuid;
    v_manejo_id uuid := gen_random_uuid();
    v_n        int;
    v_res      jsonb;
    v_unidade  text;
    v_fim      date;
    v_atual_fim date;
BEGIN
    IF auth.uid() IS NULL OR auth_helpers.get_auth_tenant() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_tenant) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
    END IF;
    IF NOT public.fn_pode_modulo('bovinocultura_pastos', 'write') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para lançar manejo de pastagem.');
    END IF;
    IF v_tipo NOT IN ('ADUBACAO', 'CALAGEM', 'ROCADA', 'HERBICIDA', 'DEFENSIVO', 'MEDICAO_ALTURA', 'OUTRO') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tipo de manejo inválido.');
    END IF;
    IF v_data IS NULL OR v_data > v_hoje OR v_data < DATE '2000-01-01' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Data do manejo inválida (não pode ser futura).');
    END IF;

    SELECT id, nome, fazenda_id, area, status, data_ultima_fertilizacao, carencia_ate INTO v_pasto
      FROM public.pastos WHERE id = v_pasto_id AND tenant_id = v_tenant AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Pasto não encontrado.');
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_pasto.fazenda_id);
    v_area_pasto := v_pasto.area;

    IF v_tipo = 'MEDICAO_ALTURA' THEN
        IF v_altura IS NULL OR v_altura <= 0 THEN
            RETURN jsonb_build_object('success', false, 'error', 'Informe a altura do capim em centímetros.');
        END IF;
        v_produto := NULL; v_deposito := NULL; v_qtd := NULL; v_dose := NULL; v_maquina := NULL; v_horas := NULL;
        v_momento := COALESCE(v_momento, 'ROTINA');
    ELSE
        v_altura := NULL; v_momento := NULL;
    END IF;
    IF v_momento IS NOT NULL AND v_momento NOT IN ('ROTINA', 'ENTRADA', 'SAIDA') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Momento da medição inválido.');
    END IF;

    -- Área tratada: padrão a do pasto; nunca maior que ela.
    v_area := COALESCE(NULLIF(p_payload->>'area_tratada_ha', '')::numeric, v_area_pasto);
    IF v_area IS NOT NULL AND (v_area <= 0 OR (v_area_pasto IS NOT NULL AND v_area > v_area_pasto * 1.0001)) THEN
        RETURN jsonb_build_object('success', false, 'error', 'A área tratada precisa ser maior que zero e não pode passar da área do pasto.');
    END IF;
    IF v_maquina IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = v_maquina AND m.tenant_id = v_tenant) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Máquina inválida para esta empresa.');
    END IF;
    IF v_horas IS NOT NULL AND v_horas < 0 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Horas de máquina inválidas.');
    END IF;
    IF v_status_novo IS NOT NULL AND v_status_novo NOT IN ('grazing', 'resting', 'degraded') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Status do pasto inválido.');
    END IF;
    IF v_status_novo IS NOT NULL AND v_pasto.status = 'em_reforma' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Este pasto está em reforma. Conclua a reforma para alterar o status.');
    END IF;

    IF v_chave IS NOT NULL THEN
        INSERT INTO public.operacao_idempotencia (tenant_id, chave, operacao)
        VALUES (v_tenant, v_chave, 'registrar_manejo_pasto') ON CONFLICT DO NOTHING;
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n = 0 THEN
            SELECT resultado INTO v_res FROM public.operacao_idempotencia WHERE tenant_id = v_tenant AND chave = v_chave;
            RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('duplicado', true);
        END IF;
    END IF;

    -- Insumo do estoque (opcional): quantidade OU dose/ha × área tratada; baixa no depósito pelo custo médio da data.
    IF v_produto IS NOT NULL THEN
        SELECT p.id, p.nome, COALESCE(NULLIF(p.unidade_medida, ''), p.unidade) AS un, COALESCE(p.is_storable, true) AS storable
          INTO v_prod FROM public.produtos p WHERE p.id = v_produto AND p.tenant_id = v_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Produto inválido para esta empresa.';
        END IF;
        v_unidade := v_prod.un;
        IF v_qtd IS NULL AND v_dose IS NOT NULL AND v_dose > 0 AND v_area IS NOT NULL THEN
            v_qtd := round(v_dose * v_area, 4);
        END IF;
        IF v_qtd IS NULL OR v_qtd <= 0 THEN
            RAISE EXCEPTION 'Informe a quantidade do produto (ou a dose por hectare e a área tratada).';
        END IF;
        IF v_dose IS NULL AND v_area IS NOT NULL AND v_area > 0 THEN
            v_dose := round(v_qtd / v_area, 4);
        END IF;
        IF v_prod.storable THEN
            IF v_deposito IS NULL THEN
                RAISE EXCEPTION 'Escolha o depósito de onde sai o produto.';
            END IF;
            SELECT id, fazenda_id INTO v_dep FROM public.depositos WHERE id = v_deposito AND tenant_id = v_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Depósito inválido para esta empresa.';
            END IF;
            PERFORM auth_helpers.exige_fazenda(v_dep.fazenda_id);
            v_custo_un := public.fn_trato_custo_em(v_tenant, v_produto, v_deposito, v_data);
            -- A saída leva o custo médio DA DATA do manejo (D-10); o sinal faz o gatilho do razão manter esse custo.
            PERFORM set_config('tauze.manter_custo', '1', true);
            INSERT INTO public.movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel, motivo, centro_custo, detalhe_centro_custo, pasto_id, maquina_id, usuario_id)
            -- maquina_id fica NULL de propósito: o insumo não é consumo da máquina (o custo/hora dela não leva o adubo).
            VALUES (
                v_tenant, COALESCE(v_dep.fazenda_id, v_pasto.fazenda_id), v_produto, v_deposito, 'SAIDA', v_qtd,
                COALESCE(v_custo_un, 0), v_data,
                'Manejo de pastagem [REF:' || v_manejo_id || ']: ' || v_tipo || ' — ' || v_pasto.nome,
                COALESCE((SELECT full_name FROM public.profiles WHERE id = auth.uid()), 'Sistema'),
                'CONSUMO', 'pasto', v_pasto.nome, v_pasto_id, NULL, auth.uid())
            RETURNING id INTO v_mov_id;
            PERFORM set_config('tauze.manter_custo', '', true);
            v_custo_total := round(v_qtd * COALESCE(v_custo_un, 0), 2);
        END IF;
    END IF;

    INSERT INTO public.pasto_manejos (
        id, tenant_id, fazenda_id, pasto_id, tipo, data_manejo, area_tratada_ha, produto_id, deposito_id, quantidade,
        unidade, dose_por_ha, custo_unitario, custo_total, maquina_id, horas_maquina, carencia_dias, altura_cm, momento,
        movimentacao_id, observacoes, created_by)
    VALUES (
        v_manejo_id, v_tenant, v_pasto.fazenda_id, v_pasto_id, v_tipo, v_data,
        CASE WHEN v_tipo = 'MEDICAO_ALTURA' THEN NULL ELSE v_area END, v_produto, v_deposito, v_qtd,
        v_unidade, v_dose, v_custo_un, v_custo_total, v_maquina, v_horas,
        CASE WHEN v_tipo IN ('HERBICIDA', 'DEFENSIVO') THEN v_carencia END,
        v_altura, v_momento, v_mov_id, v_obs, auth.uid());

    -- Regras do pasto (as mesmas que estavam no formulário):
    --  * a última adubação nunca volta no tempo; * carência de herbicida/defensivo nunca encurta; * status só se pedido.
    IF v_tipo = 'ADUBACAO' AND (v_pasto.data_ultima_fertilizacao IS NULL OR v_data >= v_pasto.data_ultima_fertilizacao) THEN
        UPDATE public.pastos SET data_ultima_fertilizacao = v_data WHERE id = v_pasto_id AND tenant_id = v_tenant;
    END IF;
    IF v_tipo IN ('HERBICIDA', 'DEFENSIVO') AND COALESCE(v_carencia, 0) > 0 THEN
        v_fim := v_data + v_carencia;
        v_atual_fim := v_pasto.carencia_ate;
        IF v_atual_fim IS NULL OR v_fim > v_atual_fim THEN
            UPDATE public.pastos SET carencia_ate = v_fim WHERE id = v_pasto_id AND tenant_id = v_tenant;
        END IF;
    END IF;
    IF v_status_novo IS NOT NULL AND v_status_novo IS DISTINCT FROM v_pasto.status THEN
        UPDATE public.pastos SET status = v_status_novo WHERE id = v_pasto_id AND tenant_id = v_tenant;
    END IF;

    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, entity_id, description, new_data)
    VALUES (v_tenant, auth.uid(), 'MANEJO', 'pastos', v_pasto_id,
            format('Manejo de pastagem: %s em %s no pasto "%s"%s%s. Obs: %s',
                   v_tipo, to_char(v_data, 'DD/MM/YYYY'), v_pasto.nome,
                   CASE WHEN v_produto IS NOT NULL THEN format(' | %s %s de produto, custo R$ %s', v_qtd, COALESCE(v_unidade, ''), v_custo_total) ELSE '' END,
                   CASE WHEN v_altura IS NOT NULL THEN format(' | altura %s cm', v_altura) ELSE '' END,
                   COALESCE(v_obs, 'Nenhuma')),
            jsonb_build_object('manejo_id', v_manejo_id, 'tipo', v_tipo, 'data_manejo', v_data,
                               'custo_total', v_custo_total, 'movimentacao_id', v_mov_id,
                               'novo_status', v_status_novo));

    v_res := jsonb_build_object('success', true, 'manejo_id', v_manejo_id, 'custo_total', v_custo_total,
                                'quantidade', v_qtd, 'dose_por_ha', v_dose, 'movimentacao_id', v_mov_id);
    IF v_chave IS NOT NULL THEN
        UPDATE public.operacao_idempotencia SET resultado = v_res WHERE tenant_id = v_tenant AND chave = v_chave;
    END IF;
    RETURN v_res || jsonb_build_object('duplicado', false);
END;
$function$;
REVOKE ALL ON FUNCTION public.registrar_manejo_pasto(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_manejo_pasto(jsonb) TO authenticated, service_role;
