-- PCT-31 / REB-30 (restante): movimentação de lote em mês já fechado do rebanho é recusada no servidor
-- (a exclusão já tinha essa trava; a movimentação alterava a evolução de um mês fechado).
-- Parte da definição aplicada de trg_historico_mov_data_valida (20270323120000), acrescentando só a trava.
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
  -- REB-30: mês já fechado do rebanho não recebe movimentação nova (reabrir o período antes)
  IF auth.uid() IS NOT NULL AND EXISTS (
       SELECT 1 FROM public.periodos_rebanho p
        WHERE p.tenant_id = NEW.tenant_id AND p.status = 'FECHADO'
          AND (p.fazenda_id IS NULL OR p.fazenda_id = NEW.fazenda_id)
          AND p.ano = extract(year FROM v_data)::int AND p.mes = extract(month FROM v_data)::int) THEN
    RAISE EXCEPTION 'REBANHO_PERIODO_FECHADO: % está em mês já fechado do rebanho. Peça a reabertura a quem tem permissão de administração.',
      to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_historico_mov_data_valida() FROM PUBLIC, anon;
