-- PCT-31 / REB-30 e REB-31
-- REB-30: a data da movimentação de lote é validada no servidor (não pode ser futura, nem anterior à entrada
-- do animal, nem anterior à movimentação anterior dele) e o histórico deixa de poder ser editado/apagado
-- pelo cliente; correção de erro passa por estornar_movimentacao_lote (só a ÚLTIMA movimentação do animal).
-- A validação é um gatilho em historico_movimentacao_animal: vale para assign_animals, relocate_animals,
-- processar_lote_pendente, romaneio e qualquer outra gravação, sem recriar nenhuma dessas funções.
-- REB-31: rpc_soft_delete_animal (definição VIVA, que já confere 'delete') passa a recusar animal baixado
-- por morte/descarte/extravio (apagaria a baixa do histórico) e a exigir mês aberto.

CREATE OR REPLACE FUNCTION public.trg_historico_mov_data_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_data    date := (NEW.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date;
  v_entrada date;
  v_ultima  date;
  v_brinco  text;
BEGIN
  IF NEW.data_movimentacao IS NULL OR NEW.animal_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT a.brinco, COALESCE(a.data_entrada, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date)
    INTO v_brinco, v_entrada
    FROM public.animais a WHERE a.id = NEW.animal_id;

  -- tolerância de fuso: rotinas do servidor que usam CURRENT_DATE (UTC) gravam o dia seguinte depois das 21h em Brasília
  IF v_data > GREATEST(v_hoje, (now() AT TIME ZONE 'UTC')::date) THEN
    RAISE EXCEPTION 'Data da movimentação (%) está no futuro. Informe hoje ou uma data passada.',
      to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  IF v_entrada IS NOT NULL AND v_data < v_entrada THEN
    RAISE EXCEPTION 'Animal %: a data da movimentação (%) é anterior à entrada dele na fazenda (%).',
      v_brinco, to_char(v_data, 'DD/MM/YYYY'), to_char(v_entrada, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;

  SELECT max((h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date)
    INTO v_ultima
    FROM public.historico_movimentacao_animal h
   WHERE h.animal_id = NEW.animal_id AND h.id IS DISTINCT FROM NEW.id;
  -- a ordem vale para entrada/troca de lote; a saída (baixa, romaneio) tem a data do fato e já é conferida por quem baixa
  IF NEW.lote_destino_id IS NOT NULL AND v_ultima IS NOT NULL AND v_data < v_ultima THEN
    RAISE EXCEPTION 'Animal %: a data da movimentação (%) é anterior à última movimentação dele (%). Use uma data igual ou posterior.',
      v_brinco, to_char(v_data, 'DD/MM/YYYY'), to_char(v_ultima, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_historico_mov_data_valida() FROM PUBLIC, anon;

DROP TRIGGER IF EXISTS trg_historico_mov_data_valida ON public.historico_movimentacao_animal;
CREATE TRIGGER trg_historico_mov_data_valida
  BEFORE INSERT ON public.historico_movimentacao_animal
  FOR EACH ROW EXECUTE FUNCTION public.trg_historico_mov_data_valida();

-- Histórico não se edita nem se apaga pelo cliente (as funções SECURITY DEFINER seguem gravando)
DROP POLICY IF EXISTS historico_movimentacao_animal_update ON public.historico_movimentacao_animal;
DROP POLICY IF EXISTS historico_movimentacao_animal_delete ON public.historico_movimentacao_animal;

-- Estorno da última movimentação de lote do animal: devolve o animal ao lote anterior e grava a linha inversa
CREATE OR REPLACE FUNCTION public.estornar_movimentacao_lote(p_historico_id uuid, p_motivo text, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  h        public.historico_movimentacao_animal%ROWTYPE;
  a        public.animais%ROWTYPE;
  v_erro   text;
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.');
  END IF;
  IF btrim(coalesce(p_motivo, '')) = '' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe o motivo do estorno.');
  END IF;

  SELECT * INTO h FROM public.historico_movimentacao_animal
   WHERE id = p_historico_id AND tenant_id = p_tenant_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Movimentação não encontrada.');
  END IF;
  SELECT * INTO a FROM public.animais WHERE id = h.animal_id AND tenant_id = p_tenant_id FOR UPDATE;
  IF NOT FOUND OR a.deleted_at IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Animal não encontrado.');
  END IF;
  IF a.status NOT IN ('ATIVO', 'QUARENTENA') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Só se estorna movimentação de animal que está no rebanho.');
  END IF;
  IF h.lote_destino_id IS NULL OR h.lote_destino_id IS DISTINCT FROM a.lote_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'O animal não está mais no lote desta movimentação: só a última pode ser estornada.');
  END IF;
  IF EXISTS (SELECT 1 FROM public.historico_movimentacao_animal x
              WHERE x.animal_id = h.animal_id AND x.id <> h.id
                AND (x.data_movimentacao, x.created_at) > (h.data_movimentacao, h.created_at)) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Há movimentação mais recente deste animal: estorne a última primeiro.');
  END IF;
  IF h.requer_gta OR h.fazenda_origem_id IS DISTINCT FROM h.fazenda_id AND h.fazenda_origem_id IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Movimentação entre fazendas não se estorna aqui (use o romaneio).');
  END IF;
  IF h.lote_origem_id IS NOT NULL THEN
    v_erro := public.fn_lote_validar_entrada(h.lote_origem_id, p_tenant_id, ARRAY[a.id], a.status);
    IF v_erro IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', v_erro);
    END IF;
  END IF;

  INSERT INTO public.historico_movimentacao_animal (
    animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo,
    tenant_id, fazenda_id, fazenda_origem_id, requer_gta, gta_confirmada, user_id
  ) VALUES (
    a.id, h.lote_destino_id, h.lote_origem_id, now(), 'Estorno: ' || btrim(p_motivo),
    p_tenant_id, h.fazenda_origem_id, h.fazenda_id, false, false, auth.uid()
  );
  UPDATE public.animais SET lote_id = h.lote_origem_id, updated_at = now()
   WHERE id = a.id AND tenant_id = p_tenant_id;

  RETURN jsonb_build_object('success', true, 'animal_id', a.id, 'lote_id', h.lote_origem_id);
END;
$function$;
REVOKE ALL ON FUNCTION public.estornar_movimentacao_lote(uuid, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estornar_movimentacao_lote(uuid, text, uuid) TO authenticated;

-- REB-31: exclusão de animal (parte da definição viva; só acrescenta as duas recusas novas)
CREATE OR REPLACE FUNCTION public.rpc_soft_delete_animal(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_linhas integer;
  v_status text;
  v_baixa  date;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'delete') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir animais.' USING ERRCODE = '42501';
  END IF;
  SELECT upper(coalesce(status, '')), baixa_data INTO v_status, v_baixa
    FROM public.animais
   WHERE id = p_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;

  -- Animal que saiu (venda, abate, transferência) ou está em embarque tem lançamento financeiro e
  -- histórico atrelados: excluir apagava a venda do resultado. Erro de cadastro continua podendo
  -- ser excluído (ativo, quarentena).
  IF v_status IN ('VENDIDO', 'ABATIDO', 'TRANSFERIDO', 'EM_EMBARQUE', 'EM_TRANSITO') THEN
    RAISE EXCEPTION 'Este animal está % e não pode ser excluído: ele faz parte de um romaneio/venda. Cancele o romaneio (se ainda não concluído) ou mantenha o histórico.',
      CASE v_status WHEN 'EM_EMBARQUE' THEN 'em embarque' WHEN 'EM_TRANSITO' THEN 'em trânsito' ELSE lower(v_status) END
      USING ERRCODE = 'P0001';
  END IF;
  -- REB-31: excluir é para corrigir erro de cadastro, não para sumir com morte/descarte já lançados
  IF v_status IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO') OR v_baixa IS NOT NULL THEN
    RAISE EXCEPTION 'Este animal tem baixa lançada (%). Desfaça a baixa antes de excluir o cadastro.',
      CASE WHEN v_status IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO') THEN lower(v_status) ELSE 'baixa' END
      USING ERRCODE = 'P0001';
  END IF;
  -- Mês fechado do rebanho: a exclusão tiraria o animal de uma evolução já fechada
  IF auth.uid() IS NOT NULL AND EXISTS (
       SELECT 1 FROM public.animais a
         JOIN public.periodos_rebanho p
           ON p.tenant_id = a.tenant_id AND p.status = 'FECHADO'
          AND (p.fazenda_id IS NULL OR p.fazenda_id = a.fazenda_id)
          AND (p.ano, p.mes) >= (extract(year FROM COALESCE(a.data_entrada, a.created_at::date))::int,
                                 extract(month FROM COALESCE(a.data_entrada, a.created_at::date))::int)
        WHERE a.id = p_id AND a.tenant_id = p_tenant_id) THEN
    RAISE EXCEPTION 'REBANHO_PERIODO_FECHADO: o animal existe em mês já fechado do rebanho e não pode ser excluído. Peça a reabertura a quem tem permissão de administração.'
      USING ERRCODE = '42501';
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
REVOKE ALL ON FUNCTION public.rpc_soft_delete_animal(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_soft_delete_animal(uuid, uuid) TO authenticated;
