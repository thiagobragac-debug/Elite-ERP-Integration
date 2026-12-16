-- PCT-31 (REB-33, REB-35): carência de adubação por manejo e pesagem de desmama com tipo DESMAMA.
-- Parte das definições VIVAS (pg_get_functiondef) de registrar_manejo_pasto, estornar_manejo_pasto,
-- trg_valida_pasto_animal e registrar_desmama; reconferir a viva antes de aplicar.
-- Rollback: ALTER TABLE public.pastos DROP COLUMN adubacao_carencia_dias; e reaplicar as funções anteriores.
-- Ensaio: (echo 'BEGIN;'; cat esta; cat supabase/tests/cenario_pct31_adubacao_desmama.sql) em rollback.

ALTER TABLE public.pastos ADD COLUMN IF NOT EXISTS adubacao_carencia_dias integer;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_pastos_adubacao_carencia_dias') THEN
    ALTER TABLE public.pastos ADD CONSTRAINT chk_pastos_adubacao_carencia_dias
      CHECK (adubacao_carencia_dias IS NULL OR adubacao_carencia_dias BETWEEN 0 AND 180);
  END IF;
END $$;
COMMENT ON COLUMN public.pastos.adubacao_carencia_dias IS 'Dias que o gado espera após a ÚLTIMA adubação (informado no manejo); NULL = padrão do tenant (fn_carencia_adubacao_dias).';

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
    IF v_tipo = 'ADUBACAO' AND v_carencia IS NOT NULL AND (v_carencia < 0 OR v_carencia > 180) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Dias para o gado entrar após a adubação: de 0 a 180.');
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
        CASE WHEN v_tipo IN ('HERBICIDA', 'DEFENSIVO', 'ADUBACAO') THEN v_carencia END,
        v_altura, v_momento, v_mov_id, v_obs, auth.uid(), v_apont_id, v_pasto_antes);

    -- Regras do pasto (as mesmas que estavam no formulário):
    --  * a última adubação nunca volta no tempo; * carência de herbicida/defensivo nunca encurta; * status só se pedido.
    IF v_tipo = 'ADUBACAO' AND (v_pasto.data_ultima_fertilizacao IS NULL OR v_data >= v_pasto.data_ultima_fertilizacao) THEN
        UPDATE public.pastos SET data_ultima_fertilizacao = v_data, adubacao_carencia_dias = v_carencia WHERE id = v_pasto_id AND tenant_id = v_tenant;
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
$function$
;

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
            UPDATE public.pastos SET data_ultima_fertilizacao = v_novo,
                   adubacao_carencia_dias = (SELECT x.carencia_dias FROM public.pasto_manejos x
                                              WHERE x.pasto_id = v_m.pasto_id AND x.tipo = 'ADUBACAO' AND x.deleted_at IS NULL
                                                AND x.data_manejo = v_novo ORDER BY x.created_at DESC LIMIT 1)
             WHERE id = v_m.pasto_id AND tenant_id = v_m.tenant_id;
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
$function$
;

CREATE OR REPLACE FUNCTION public.trg_valida_pasto_animal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_pasto RECORD;
  v_fim   date;
  v_hoje  date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
  IF NEW.pasto_id IS NULL THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.pasto_id IS NOT DISTINCT FROM OLD.pasto_id THEN
    RETURN NEW;
  END IF;

  -- Nascimento na fazenda: a cria herda o pasto da mãe, que já está lá. Barrar o parto por
  -- carência/reforma do pasto da própria mãe só impediria o cadastro da cria.
  IF TG_OP = 'INSERT'
     AND NEW.mae_brinco IS NOT NULL
     AND EXISTS (
         SELECT 1 FROM public.animais m
          WHERE m.tenant_id = NEW.tenant_id
            AND m.brinco = NEW.mae_brinco
            AND m.deleted_at IS NULL
            AND m.pasto_id = NEW.pasto_id
     ) THEN
    RETURN NEW;
  END IF;

  SELECT tenant_id, status, deleted_at, data_ultima_fertilizacao, carencia_ate, adubacao_carencia_dias
    INTO v_pasto
    FROM public.pastos
   WHERE id = NEW.pasto_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pasto informado não existe.';
  END IF;
  IF v_pasto.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'Acesso Negado: pasto não pertence ao mesmo tenant do animal.';
  END IF;
  IF v_pasto.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Ação bloqueada: o pasto foi excluído e não aceita animais.';
  END IF;
  IF v_pasto.status = 'em_reforma' THEN
    RAISE EXCEPTION 'Ação bloqueada: pasto está em processo de Reforma e não aceita novos animais.';
  END IF;

  v_fim := public.pasto_carencia_fim(
    v_pasto.data_ultima_fertilizacao,
    v_pasto.carencia_ate,
    COALESCE(v_pasto.adubacao_carencia_dias, public.fn_carencia_adubacao_dias(v_pasto.tenant_id))
  );
  IF v_fim IS NOT NULL AND v_fim > v_hoje THEN
    RAISE EXCEPTION 'Ação bloqueada: pasto em carência química até % (faltam % dia(s)).',
      to_char(v_fim, 'DD/MM/YYYY'), (v_fim - v_hoje);
  END IF;

  RETURN NEW;
END;
$function$
;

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
        IF v_idade <= 0 THEN
            RAISE EXCEPTION 'A desmama do animal % não pode ser antes do nascimento (%).', v_a.brinco, to_char(v_a.data_nascimento, 'DD/MM/YYYY');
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

REVOKE ALL ON FUNCTION public.registrar_manejo_pasto(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_manejo_pasto(jsonb) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.estornar_manejo_pasto(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estornar_manejo_pasto(uuid, text) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.registrar_desmama(uuid, uuid, date, jsonb, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_desmama(uuid, uuid, date, jsonb, uuid, boolean) TO authenticated, service_role;
