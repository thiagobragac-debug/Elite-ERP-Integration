-- PCT-19b (REB-16): (1) horas de máquina do manejo viram apontamento de uso da Frota (o custo/hora vem do motor da Frota:
-- fn_frota_apontamento_valida congela o custo do dia; o card do pasto já soma esses apontamentos, então o custo do manejo
-- continua só com o insumo e nada é contado duas vezes); (2) estornar_manejo_pasto: devolve o insumo ao estoque pelo
-- estornar_movimentacao (contra-lançamento, razão imutável), apaga o apontamento, marca o manejo como estornado e devolve
-- ao pasto a última adubação e a carência que este manejo tinha mudado (só se nenhum manejo posterior mexeu nelas).
-- Parte da definição VIVA de registrar_manejo_pasto (20270302120000, aplicada). NUNCA aplicar com `supabase db push`.
-- Reverter: restaurar a definição da 20270302120000, DROP FUNCTION public.estornar_manejo_pasto(uuid, text) e
-- ALTER TABLE pasto_manejos DROP COLUMN apontamento_id, pasto_antes, estornado_em, estornado_por, estorno_motivo.

DO $guarda$
BEGIN
    IF (SELECT prosrc FROM pg_proc WHERE proname = 'registrar_manejo_pasto' AND pronamespace = 'public'::regnamespace) NOT LIKE '%maquina_id fica NULL de propósito%' THEN
        RAISE EXCEPTION 'registrar_manejo_pasto vivo diferente do esperado (PCT-19 20270302120000): reconferir antes de recriar.';
    END IF;
END $guarda$;

ALTER TABLE public.pasto_manejos
    ADD COLUMN IF NOT EXISTS apontamento_id uuid,
    ADD COLUMN IF NOT EXISTS pasto_antes jsonb,
    ADD COLUMN IF NOT EXISTS estornado_em timestamptz,
    ADD COLUMN IF NOT EXISTS estornado_por uuid,
    ADD COLUMN IF NOT EXISTS estorno_motivo text;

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
    v_apont_id uuid;
    v_pasto_antes jsonb;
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

    -- PCT-19b: horas de máquina viram apontamento de uso da Frota (o custo/hora vem do motor da Frota, sem duplicar).
    IF v_maquina IS NOT NULL AND COALESCE(v_horas, 0) > 0 AND NOT public.fn_pode_modulo('frota', 'write') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para apontar uso de máquina. Lance o manejo sem as horas da máquina.');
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

    v_pasto_antes := jsonb_build_object('data_ultima_fertilizacao', v_pasto.data_ultima_fertilizacao, 'carencia_ate', v_pasto.carencia_ate);
    IF v_maquina IS NOT NULL AND COALESCE(v_horas, 0) > 0 THEN
        INSERT INTO public.frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, pasto_id, created_by)
        VALUES (v_tenant, v_maquina, v_data, v_horas, 'Manejo de pasto: ' || v_tipo, v_pasto_id, auth.uid())
        RETURNING id INTO v_apont_id;
    END IF;

    INSERT INTO public.pasto_manejos (
        id, tenant_id, fazenda_id, pasto_id, tipo, data_manejo, area_tratada_ha, produto_id, deposito_id, quantidade,
        unidade, dose_por_ha, custo_unitario, custo_total, maquina_id, horas_maquina, carencia_dias, altura_cm, momento,
        movimentacao_id, observacoes, created_by, apontamento_id, pasto_antes)
    VALUES (
        v_manejo_id, v_tenant, v_pasto.fazenda_id, v_pasto_id, v_tipo, v_data,
        CASE WHEN v_tipo = 'MEDICAO_ALTURA' THEN NULL ELSE v_area END, v_produto, v_deposito, v_qtd,
        v_unidade, v_dose, v_custo_un, v_custo_total, v_maquina, v_horas,
        CASE WHEN v_tipo IN ('HERBICIDA', 'DEFENSIVO') THEN v_carencia END,
        v_altura, v_momento, v_mov_id, v_obs, auth.uid(), v_apont_id, v_pasto_antes);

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
                                'quantidade', v_qtd, 'dose_por_ha', v_dose, 'movimentacao_id', v_mov_id,
                                'apontamento_id', v_apont_id);
    IF v_chave IS NOT NULL THEN
        UPDATE public.operacao_idempotencia SET resultado = v_res WHERE tenant_id = v_tenant AND chave = v_chave;
    END IF;
    RETURN v_res || jsonb_build_object('duplicado', false);
END;
$function$;
REVOKE ALL ON FUNCTION public.registrar_manejo_pasto(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_manejo_pasto(jsonb) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.estornar_manejo_pasto(p_manejo_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_m      RECORD;
    v_pasto  RECORD;
    v_motivo text := NULLIF(btrim(COALESCE(p_motivo, '')), '');
    v_res    jsonb;
    v_novo   date;
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NULL OR auth_helpers.get_auth_tenant() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('bovinocultura_pastos', 'write') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para estornar manejo de pastagem.');
    END IF;
    IF v_motivo IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Informe o motivo do estorno.');
    END IF;

    SELECT * INTO v_m FROM public.pasto_manejos WHERE id = p_manejo_id FOR UPDATE;
    IF NOT FOUND OR NOT auth_helpers.pode_acessar_tenant(v_m.tenant_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Manejo não encontrado.');
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_m.fazenda_id);
    IF v_m.deleted_at IS NOT NULL OR v_m.estornado_em IS NOT NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Este manejo já foi estornado.');
    END IF;

    -- Insumo: o contra-lançamento no razão (o próprio manejo é o documento que autoriza o estorno).
    IF v_m.movimentacao_id IS NOT NULL THEN
        PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
        v_res := public.estornar_movimentacao(v_m.movimentacao_id, v_m.tenant_id);
        PERFORM set_config('tauze.estorno_pelo_documento', '', true);
        IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN
            RETURN jsonb_build_object('success', false, 'error', COALESCE(v_res->>'error', 'Não foi possível devolver o insumo ao estoque.'));
        END IF;
    END IF;

    -- Horas de máquina: sai o apontamento de uso da Frota.
    IF v_m.apontamento_id IS NOT NULL THEN
        DELETE FROM public.frota_apontamentos WHERE id = v_m.apontamento_id AND tenant_id = v_m.tenant_id;
    END IF;

    UPDATE public.pasto_manejos
       SET deleted_at = now(), estornado_em = now(), estornado_por = auth.uid(), estorno_motivo = v_motivo
     WHERE id = v_m.id;

    -- Devolve ao pasto o que este manejo mudou, se ninguém mexeu depois.
    SELECT id, data_ultima_fertilizacao, carencia_ate INTO v_pasto FROM public.pastos WHERE id = v_m.pasto_id AND tenant_id = v_m.tenant_id FOR UPDATE;
    IF FOUND AND v_m.pasto_antes IS NOT NULL THEN
        IF v_m.tipo = 'ADUBACAO' AND v_pasto.data_ultima_fertilizacao = v_m.data_manejo THEN
            -- valor de antes só vale se foi digitado à mão (se veio de outro manejo, esse manejo é quem manda)
            v_novo := GREATEST(CASE WHEN NOT EXISTS (SELECT 1 FROM public.pasto_manejos x WHERE x.pasto_id = v_m.pasto_id AND x.tipo = 'ADUBACAO' AND x.data_manejo = NULLIF(v_m.pasto_antes->>'data_ultima_fertilizacao', '')::date)
                                    THEN NULLIF(v_m.pasto_antes->>'data_ultima_fertilizacao', '')::date END,
                               (SELECT max(x.data_manejo) FROM public.pasto_manejos x WHERE x.pasto_id = v_m.pasto_id AND x.tipo = 'ADUBACAO' AND x.deleted_at IS NULL));
            UPDATE public.pastos SET data_ultima_fertilizacao = v_novo WHERE id = v_m.pasto_id AND tenant_id = v_m.tenant_id;
        END IF;
        IF v_m.tipo IN ('HERBICIDA', 'DEFENSIVO') AND COALESCE(v_m.carencia_dias, 0) > 0
           AND v_pasto.carencia_ate = v_m.data_manejo + v_m.carencia_dias THEN
            v_novo := GREATEST(CASE WHEN NOT EXISTS (SELECT 1 FROM public.pasto_manejos x WHERE x.pasto_id = v_m.pasto_id AND x.tipo IN ('HERBICIDA', 'DEFENSIVO') AND x.carencia_dias > 0
                                                    AND x.data_manejo + x.carencia_dias = NULLIF(v_m.pasto_antes->>'carencia_ate', '')::date)
                                    THEN NULLIF(v_m.pasto_antes->>'carencia_ate', '')::date END,
                               (SELECT max(x.data_manejo + x.carencia_dias) FROM public.pasto_manejos x
                                 WHERE x.pasto_id = v_m.pasto_id AND x.tipo IN ('HERBICIDA', 'DEFENSIVO') AND x.deleted_at IS NULL AND COALESCE(x.carencia_dias, 0) > 0));
            UPDATE public.pastos SET carencia_ate = v_novo WHERE id = v_m.pasto_id AND tenant_id = v_m.tenant_id;
        END IF;
    END IF;

    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, entity_id, description, old_data)
    VALUES (v_m.tenant_id, auth.uid(), 'MANEJO_ESTORNO', 'pastos', v_m.pasto_id,
            format('Manejo de pastagem estornado: %s de %s. Motivo: %s%s', v_m.tipo, to_char(v_m.data_manejo, 'DD/MM/YYYY'), v_motivo,
                   CASE WHEN v_m.movimentacao_id IS NOT NULL THEN ' | insumo devolvido ao estoque' ELSE '' END),
            jsonb_build_object('manejo_id', v_m.id, 'tipo', v_m.tipo, 'data_manejo', v_m.data_manejo,
                               'movimentacao_id', v_m.movimentacao_id, 'apontamento_id', v_m.apontamento_id));

    RETURN jsonb_build_object('success', true, 'manejo_id', v_m.id, 'insumo_devolvido', v_m.movimentacao_id IS NOT NULL,
                              'apontamento_removido', v_m.apontamento_id IS NOT NULL);
END;
$function$;
REVOKE ALL ON FUNCTION public.estornar_manejo_pasto(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estornar_manejo_pasto(uuid, text) TO authenticated, service_role;
