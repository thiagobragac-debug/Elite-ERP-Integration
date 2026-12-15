-- PCT-13 · REB-09 e REB-17 — Nada de evento depois da saída; troca de fazenda só pelo romaneio.
--
-- REB-09: pesagem e manejo sanitário REALIZADO são recusados depois da data de saída do animal (retroativo continua valendo).
-- O manejo é conferido por gatilho em `sanidade`, que pega registro, confirmação de agendado e edição de data.
-- REB-17: remanejar, associar e receber lote pendente recusam animal de outra fazenda (antes trocava a fazenda e deixava
-- o pasto antigo, com uma caixa "GTA confirmada"). Transferência é pelo Romaneio, que registra GTA e transporte.
-- Idempotente. Aplicar com: npx supabase db query --linked -f <este arquivo>

-- Troca um trecho da definição VIVA da função (não do arquivo do repositório): falha se o trecho não aparecer o
-- número esperado de vezes e não faz nada se a marca já estiver lá (pode rodar de novo).
CREATE OR REPLACE FUNCTION pg_temp.pct13_troca(p_fn regprocedure, p_de text, p_para text, p_vezes int, p_marca text)
RETURNS void LANGUAGE plpgsql AS $h$
DECLARE v_def text := pg_get_functiondef(p_fn); v_n int;
BEGIN
  IF position(p_marca IN v_def) > 0 THEN RETURN; END IF;
  v_n := (length(v_def) - length(replace(v_def, p_de, ''))) / length(p_de);
  IF v_n <> p_vezes THEN
    RAISE EXCEPTION 'PCT-13: trecho encontrado % vez(es) em % (esperado %): %', v_n, p_fn, p_vezes, p_de;
  END IF;
  EXECUTE replace(v_def, p_de, p_para);
END $h$;

CREATE OR REPLACE FUNCTION public.fn_exige_animal_no_rebanho(p_animal_id uuid, p_data date, p_evento text)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v record;
BEGIN
  SELECT brinco, upper(coalesce(status, '')) AS status, baixa_data INTO v FROM animais WHERE id = p_animal_id;
  IF NOT FOUND THEN RETURN; END IF;
  IF v.baixa_data IS NOT NULL AND p_data > v.baixa_data THEN
    RAISE EXCEPTION '% posterior à saída do animal: o brinco % saiu do rebanho em %. Confira o brinco ou a data.',
      p_evento, v.brinco, to_char(v.baixa_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  IF v.baixa_data IS NULL
     AND v.status IN ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO', 'EXCLUIDO') THEN
    RAISE EXCEPTION '% não registrada: o brinco % não está mais no rebanho. Confira o brinco.',
      p_evento, v.brinco USING ERRCODE = 'P0001';
  END IF;
END $function$;
REVOKE ALL ON FUNCTION public.fn_exige_animal_no_rebanho(uuid, date, text) FROM PUBLIC, anon, authenticated;

SELECT pg_temp.pct13_troca('public.fn_valida_data_pesagem()'::regprocedure,
  '    SELECT COALESCE(lc.data_compra,',
  '    PERFORM public.fn_exige_animal_no_rebanho(NEW.animal_id, NEW.data_pesagem, ''Pesagem'');

    SELECT COALESCE(lc.data_compra,', 1, 'fn_exige_animal_no_rebanho');

CREATE OR REPLACE FUNCTION public.trg_sanidade_animal_no_rebanho()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.animal_id IS NULL OR NEW.deleted_at IS NOT NULL OR NEW.data_manejo IS NULL
     OR upper(coalesce(NEW.status, '')) <> 'REALIZADO' THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.animal_id IS NOT DISTINCT FROM OLD.animal_id
     AND NEW.data_manejo IS NOT DISTINCT FROM OLD.data_manejo
     AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;
  PERFORM public.fn_exige_animal_no_rebanho(NEW.animal_id, NEW.data_manejo, 'Aplicação sanitária');
  RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION public.trg_sanidade_animal_no_rebanho() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_sanidade_animal_no_rebanho ON public.sanidade;
CREATE TRIGGER trg_sanidade_animal_no_rebanho
  BEFORE INSERT OR UPDATE OF animal_id, data_manejo, status ON public.sanidade
  FOR EACH ROW EXECUTE FUNCTION public.trg_sanidade_animal_no_rebanho();

-- Remanejar, associar e receber lote pendente passam por esta validação.
SELECT pg_temp.pct13_troca('public.fn_lote_validar_entrada(uuid,uuid,uuid[],text)'::regprocedure,
  '  -- Capacidade (0/nulo = sem limite).',
  '  -- PCT-13 (REB-17): troca de fazenda é trânsito de animais, só pelo romaneio.
  IF v_lote.fazenda_id IS NOT NULL THEN
    SELECT count(*) INTO v_viol
    FROM public.animais
    WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
      AND fazenda_id IS NOT NULL AND fazenda_id <> v_lote.fazenda_id;
    IF v_viol > 0 THEN
      RETURN format(''O lote "%s" é de outra fazenda (%s animal(is)). Transferência entre fazendas é feita pelo Romaneio (tipo Transferência), que registra GTA e transporte.'',
                    v_lote.nome, v_viol);
    END IF;
  END IF;

  -- Capacidade (0/nulo = sem limite).', 1, 'PCT-13 (REB-17)');

SELECT pg_temp.pct13_troca('public.relocate_animals(uuid[],uuid,uuid,date,text,uuid,uuid,boolean)'::regprocedure,
  'Movimentação entre fazendas requer confirmação de GTA.',
  'Transferência entre fazendas é feita pelo Romaneio (tipo Transferência), que registra GTA e transporte.', 1,
  'é feita pelo Romaneio (tipo Transferência)');
SELECT pg_temp.pct13_troca('public.relocate_animals(uuid[],uuid,uuid,date,text,uuid,uuid,boolean)'::regprocedure,
  'IF v_requer_gta AND NOT coalesce(p_gta_confirmada, false) THEN',
  'IF v_requer_gta THEN /*pct13-so-romaneio*/', 1, '/*pct13-so-romaneio*/');
