-- PCT-13 · REB-17 (fecho) — Animal do rebanho só troca de fazenda na chegada do romaneio de transferência.
--
-- Fecha os atalhos que sobraram: editar a fazenda do animal (tela ou API) e editar a fazenda ou o pasto de um lote com
-- animais. Só a fazenda: o lote mudava e os animais ficavam na antiga; com pasto: todos iam junto, sem GTA.
-- Lote vazio continua podendo mudar de fazenda.
-- Os nomes trg_z_* precisam vir depois dos gatilhos que definem a fazenda pelo lote e pelo pasto.
-- Idempotente. Aplicar com: npx supabase db query --linked -f <este arquivo>

CREATE OR REPLACE FUNCTION public.trg_animal_fazenda_so_romaneio()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NULL                                   -- migration, rotina interna
     OR OLD.fazenda_id IS NULL                            -- animal ainda sem fazenda: pode receber a primeira
     OR NEW.fazenda_id IS NOT DISTINCT FROM OLD.fazenda_id
     OR OLD.deleted_at IS NOT NULL
     OR upper(coalesce(OLD.status, '')) NOT IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO') THEN
    RETURN NEW;
  END IF;
  IF upper(OLD.status) = 'EM_TRANSITO' AND EXISTS (
       SELECT 1 FROM romaneios r
        WHERE r.id = OLD.romaneio_id AND r.tenant_id = OLD.tenant_id
          AND r.tipo_destino = 'TRANSFERENCIA' AND r.fazenda_destino_id = NEW.fazenda_id) THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'O animal % não pode trocar de fazenda por aqui. Transferência entre fazendas é feita pelo Romaneio (tipo Transferência), que registra GTA e transporte.', OLD.brinco
    USING ERRCODE = 'P0001';
END $function$;
REVOKE ALL ON FUNCTION public.trg_animal_fazenda_so_romaneio() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_z_animal_fazenda_so_romaneio ON public.animais;
CREATE TRIGGER trg_z_animal_fazenda_so_romaneio
  BEFORE UPDATE ON public.animais
  FOR EACH ROW EXECUTE FUNCTION public.trg_animal_fazenda_so_romaneio();

CREATE OR REPLACE FUNCTION public.trg_lote_com_animais_nao_troca_fazenda()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_n int;
BEGIN
  IF auth.uid() IS NULL OR NEW.fazenda_id IS NULL OR NEW.fazenda_id IS NOT DISTINCT FROM OLD.fazenda_id THEN
    RETURN NEW;
  END IF;
  SELECT count(*) INTO v_n FROM animais
   WHERE lote_id = NEW.id AND deleted_at IS NULL AND fazenda_id IS NOT NULL AND fazenda_id <> NEW.fazenda_id
     AND upper(coalesce(status, '')) IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO');
  IF v_n > 0 THEN
    RAISE EXCEPTION 'O lote "%" tem % animal(is) e não pode trocar de fazenda. Transferência entre fazendas é feita pelo Romaneio (tipo Transferência), que registra GTA e transporte.', NEW.nome, v_n
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION public.trg_lote_com_animais_nao_troca_fazenda() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_z_lote_com_animais_nao_troca_fazenda ON public.lotes;
CREATE TRIGGER trg_z_lote_com_animais_nao_troca_fazenda
  BEFORE UPDATE ON public.lotes
  FOR EACH ROW EXECUTE FUNCTION public.trg_lote_com_animais_nao_troca_fazenda();
