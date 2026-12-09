-- PCT-04 / REB-03: as RPCs que movem animais entre lotes e as que excluem registros conferem a
-- permissão do perfil no servidor (módulo × ação), não só a tela.
--
--  * assign_animals, relocate_animals (e, por herança, relocate_animals_idem) e processar_lote_pendente
--    conferiam só o tenant e rodam como SECURITY DEFINER: um perfil só-leitura movia animais pela API.
--    Passam a exigir bovinocultura_lotes:write (devolvem success:false com a mensagem, como já faziam
--    nos outros erros). Sem EXECUTE para anon.
--  * rpc_bulk_animal_management e rpc_apply_bulk_management: ninguém chama (src/, supabase/functions/),
--    só conferiam o tenant e gravavam lote, pesagem e sanidade por cima de qualquer política. Removidas.
--  * rpc_soft_delete_pasto e rpc_delete_reproduction_event (DEFINER): passam a exigir "delete" do módulo
--    logo na entrada (antes só a gravação final era barrada pelo gatilho, depois de estornar produtos).
--  * rpc_soft_delete_animal, rpc_soft_delete_confinamento e rpc_soft_delete_dieta (INVOKER): excluir é
--    "delete", mas a política de UPDATE só pedia "write": perfil que só grava excluía pela RPC.

-- assign_animals
CREATE OR REPLACE FUNCTION public.assign_animals(p_animal_ids uuid[], p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_target_fazenda_id uuid;
  v_elegiveis         uuid[];
  v_erro              text;
  v_count             int;
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Nenhum animal informado.');
  END IF;
  IF p_target_lot_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de destino não informado.');
  END IF;

  -- Só animais ATIVOS, da empresa, sem lote (idempotência do fluxo de associação).
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id IS NULL AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal válido encontrado. Os animais já podem estar vinculados a um lote.');
  END IF;

  v_erro := public.fn_lote_validar_entrada(p_target_lot_id, p_tenant_id, v_elegiveis, 'ATIVO');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_target_fazenda_id
  FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;

  -- Move e registra histórico APENAS dos animais realmente movidos.
  WITH movidos AS (
    UPDATE public.animais
    SET lote_id = p_target_lot_id, updated_at = now()
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id IS NULL
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal (
    animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo,
    tenant_id, fazenda_id, fazenda_origem_id, requer_gta, gta_confirmada, user_id
  )
  SELECT id, NULL, p_target_lot_id, (p_date::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         p_tenant_id, v_target_fazenda_id, NULL, false, false, coalesce(auth.uid(), p_user_id)
  FROM movidos;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  RETURN jsonb_build_object('success', true, 'assigned', v_count);
END;
$function$;

-- relocate_animals
CREATE OR REPLACE FUNCTION public.relocate_animals(p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_source_fazenda_id uuid;
  v_target_fazenda_id uuid;
  v_requer_gta        boolean := false;
  v_elegiveis         uuid[];
  v_erro              text;
  v_count             int;
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Nenhum animal informado.');
  END IF;
  IF p_source_lot_id IS NULL OR p_target_lot_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe o lote de origem e o de destino.');
  END IF;
  IF p_source_lot_id = p_target_lot_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de origem e destino são iguais.');
  END IF;

  SELECT fazenda_id INTO v_source_fazenda_id
  FROM public.lotes WHERE id = p_source_lot_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de origem não encontrado ou sem permissão.');
  END IF;

  -- Só animais ATIVOS que estão de fato no lote de origem.
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id = p_source_lot_id AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal ativo do lote de origem foi encontrado. Verifique a seleção.');
  END IF;

  v_erro := public.fn_lote_validar_entrada(p_target_lot_id, p_tenant_id, v_elegiveis, 'ATIVO');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_target_fazenda_id
  FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;

  v_requer_gta := (v_source_fazenda_id IS DISTINCT FROM v_target_fazenda_id)
                  AND v_source_fazenda_id IS NOT NULL
                  AND v_target_fazenda_id IS NOT NULL;

  IF v_requer_gta AND NOT coalesce(p_gta_confirmada, false) THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Movimentação entre fazendas requer confirmação de GTA.',
      'requer_gta', true);
  END IF;

  WITH movidos AS (
    UPDATE public.animais
    SET lote_id = p_target_lot_id, updated_at = now()
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id = p_source_lot_id
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal (
    animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo,
    tenant_id, fazenda_id, fazenda_origem_id, requer_gta, gta_confirmada, user_id
  )
  SELECT id, p_source_lot_id, p_target_lot_id, (p_date::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         p_tenant_id, v_target_fazenda_id, v_source_fazenda_id, v_requer_gta,
         coalesce(p_gta_confirmada, false), coalesce(auth.uid(), p_user_id)
  FROM movidos;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  RETURN jsonb_build_object('success', true, 'transferred', v_count, 'requer_gta', v_requer_gta);
END;
$function$;

-- processar_lote_pendente
CREATE OR REPLACE FUNCTION public.processar_lote_pendente(p_lote_id uuid, p_animal_ids uuid[], p_peso_medio_entrada numeric, p_data_recebimento date, p_motivo text, p_tenant_id uuid, p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_fazenda_id uuid;
  v_elegiveis  uuid[];
  v_erro       text;
  v_activated  int := 0;
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Selecione ao menos um animal.');
  END IF;
  IF p_data_recebimento IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe a data de recebimento.');
  END IF;
  IF p_peso_medio_entrada IS NOT NULL AND p_peso_medio_entrada <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Peso médio de entrada inválido.');
  END IF;

  -- Só animais ATIVOS, da empresa, ainda sem lote.
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id IS NULL AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal válido: já estão em outro lote ou não estão ativos.');
  END IF;

  -- Lote precisa estar PENDENTE (aqui sim; reprocessar um lote ativo reiniciaria a data de início).
  v_erro := public.fn_lote_validar_entrada(p_lote_id, p_tenant_id, v_elegiveis, 'PENDENTE');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_fazenda_id
  FROM public.lotes WHERE id = p_lote_id AND tenant_id = p_tenant_id;

  WITH vinculados AS (
    UPDATE public.animais
    SET lote_id    = p_lote_id,
        peso_atual = CASE WHEN peso_atual IS NULL OR peso_atual = 0
                          THEN p_peso_medio_entrada ELSE peso_atual END
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id IS NULL
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal
    (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id,
     data_movimentacao, motivo, user_id)
  SELECT p_tenant_id, v_fazenda_id, id, NULL, p_lote_id,
         (p_data_recebimento::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         coalesce(auth.uid(), p_user_id)
  FROM vinculados;

  GET DIAGNOSTICS v_activated = ROW_COUNT;

  UPDATE public.lotes
  SET status              = 'ATIVO',
      data_inicio         = p_data_recebimento,
      quantidade_recebida = v_activated,
      updated_at          = now()
  WHERE id = p_lote_id AND tenant_id = p_tenant_id;

  RETURN jsonb_build_object('success', true, 'activated', v_activated, 'lote_id', p_lote_id);

EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

DROP FUNCTION IF EXISTS public.rpc_bulk_animal_management(uuid, uuid[], uuid, numeric, date);
DROP FUNCTION IF EXISTS public.rpc_apply_bulk_management(uuid, uuid, uuid[], text, jsonb);

-- rpc_soft_delete_pasto
CREATE OR REPLACE FUNCTION public.rpc_soft_delete_pasto(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_pastos', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir pastos.' USING ERRCODE = '42501';
    END IF;
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    UPDATE public.pastos
    SET deleted_at = NOW()
    WHERE id = p_id AND tenant_id = v_auth_tenant;
END;
$function$;

-- rpc_delete_reproduction_event
CREATE OR REPLACE FUNCTION public.rpc_delete_reproduction_event(p_event_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_animal_id UUID;
    v_ev RECORD;
    v_mae_brinco TEXT;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir registros de reprodução.' USING ERRCODE = '42501';
    END IF;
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
$function$;

-- rpc_soft_delete_animal
CREATE OR REPLACE FUNCTION public.rpc_soft_delete_animal(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_linhas integer;
  v_status text;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'delete') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir animais.' USING ERRCODE = '42501';
  END IF;
  SELECT upper(coalesce(status, '')) INTO v_status
    FROM public.animais
   WHERE id = p_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;

  -- Animal que saiu (venda, abate, transferência) ou está em embarque tem lançamento financeiro e
  -- histórico atrelados: excluir apagava a venda do resultado. Erro de cadastro continua podendo
  -- ser excluído (ativo, quarentena, morto, descartado, extraviado).
  IF v_status IN ('VENDIDO', 'ABATIDO', 'TRANSFERIDO', 'EM_EMBARQUE', 'EM_TRANSITO') THEN
    RAISE EXCEPTION 'Este animal está % e não pode ser excluído: ele faz parte de um romaneio/venda. Cancele o romaneio (se ainda não concluído) ou mantenha o histórico.',
      CASE v_status WHEN 'EM_EMBARQUE' THEN 'em embarque' WHEN 'EM_TRANSITO' THEN 'em trânsito' ELSE lower(v_status) END
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.animais
     SET deleted_at = NOW(), status = 'EXCLUIDO'
   WHERE id = p_id AND tenant_id = p_tenant_id;
  GET DIAGNOSTICS v_linhas = ROW_COUNT;
  IF v_linhas = 0 THEN
    RAISE EXCEPTION 'Animal não encontrado ou sem permissão para excluir.' USING ERRCODE = '42501';
  END IF;

  -- marca as pesagens do animal (uma vez só: não repete o prefixo em chamadas repetidas)
  UPDATE public.pesagens
     SET observacao = '[EXCLUIDO] ' || COALESCE(observacao, '')
   WHERE animal_id = p_id AND tenant_id = p_tenant_id
     AND COALESCE(observacao, '') NOT LIKE '[EXCLUIDO]%';
END;
$function$;

-- rpc_soft_delete_confinamento
CREATE OR REPLACE FUNCTION public.rpc_soft_delete_confinamento(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_linhas integer;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'delete') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir confinamentos.' USING ERRCODE = '42501';
  END IF;
  UPDATE public.confinamento
     SET status = 'INATIVO', deleted_at = NOW()
   WHERE id = p_id AND tenant_id = p_tenant_id;
  GET DIAGNOSTICS v_linhas = ROW_COUNT;
  IF v_linhas = 0 THEN
    RAISE EXCEPTION 'Confinamento não encontrado ou sem permissão para excluir.' USING ERRCODE = '42501';
  END IF;
END;
$function$;

-- rpc_soft_delete_dieta
CREATE OR REPLACE FUNCTION public.rpc_soft_delete_dieta(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_linhas integer;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'delete') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir dietas.' USING ERRCODE = '42501';
  END IF;
  UPDATE public.dietas
     SET deleted_at = NOW()
   WHERE id = p_id AND tenant_id = p_tenant_id;
  GET DIAGNOSTICS v_linhas = ROW_COUNT;
  IF v_linhas = 0 THEN
    RAISE EXCEPTION 'Dieta não encontrada ou sem permissão para excluir.' USING ERRCODE = '42501';
  END IF;
END;
$function$;

-- Sem EXECUTE para anon (a sessão do usuário é sempre authenticated).
REVOKE EXECUTE ON FUNCTION public.assign_animals(uuid[], uuid, date, text, uuid, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.relocate_animals(uuid[], uuid, uuid, date, text, uuid, uuid, boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.processar_lote_pendente(uuid, uuid[], numeric, date, text, uuid, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.rpc_soft_delete_pasto(uuid, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.rpc_delete_reproduction_event(uuid, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.rpc_soft_delete_animal(uuid, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.rpc_soft_delete_confinamento(uuid, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.rpc_soft_delete_dieta(uuid, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.rpc_soft_delete_evento_reprodutivo(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assign_animals(uuid[], uuid, date, text, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.relocate_animals(uuid[], uuid, uuid, date, text, uuid, uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.processar_lote_pendente(uuid, uuid[], numeric, date, text, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_soft_delete_pasto(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_delete_reproduction_event(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_soft_delete_animal(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_soft_delete_confinamento(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_soft_delete_dieta(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_soft_delete_evento_reprodutivo(uuid, uuid) TO authenticated;
