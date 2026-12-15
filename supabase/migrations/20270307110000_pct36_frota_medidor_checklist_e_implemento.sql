-- PCT-36 (FRO-12, itens 2 e 3) — medidor da máquina.
--  * A leitura do checklist diário passa a alimentar o horímetro/hodômetro da máquina (como o
--    abastecimento e a OS já faziam). Leitura menor que a atual não bloqueia o checklist: só marca
--    `leitura_suspeita` (painel trocado, digitação errada) para a gestão olhar.
--  * O implemento (sem motor, sem abastecimento) acumula as horas do apontamento em que foi puxado
--    pela máquina de horas, para o plano preventivo e a vida útil de pneu dele poderem vencer.
-- Fora desta migration (encaminhado): troca de horímetro com deslocamento (item 1 do achado).
-- Idempotente.

ALTER TABLE public.frota_checklists ADD COLUMN IF NOT EXISTS leitura_suspeita boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public.fn_frota_checklist_leitura()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_km boolean;
    v_atual numeric;
BEGIN
    IF NEW.leitura_medidor IS NULL THEN
        RETURN NEW;
    END IF;
    SELECT public.fn_maquina_usa_km(m.tipo_medidor),
           CASE WHEN public.fn_maquina_usa_km(m.tipo_medidor)
                THEN COALESCE(m.quilometragem_atual, 0) ELSE COALESCE(m.horimetro_atual, 0) END
      INTO v_km, v_atual
      FROM public.maquinas m
     WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id;
    IF NOT FOUND THEN
        RETURN NEW;   -- a validação do checklist recusa máquina de outro cliente
    END IF;

    IF NEW.leitura_medidor > v_atual THEN
        UPDATE public.maquinas m
           SET quilometragem_atual = CASE WHEN v_km THEN NEW.leitura_medidor ELSE m.quilometragem_atual END,
               horimetro_atual = CASE WHEN NOT v_km THEN NEW.leitura_medidor ELSE m.horimetro_atual END
         WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id;
    ELSIF NEW.leitura_medidor < v_atual THEN
        NEW.leitura_suspeita := true;
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_checklist_leitura ON public.frota_checklists;
CREATE TRIGGER tg_frota_checklist_leitura
    BEFORE INSERT ON public.frota_checklists
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_checklist_leitura();

-- Horas do implemento: soma o uso do apontamento no horímetro do implemento acoplado.
CREATE OR REPLACE FUNCTION public.fn_frota_apontamento_horas_implemento()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_horas_antes boolean := false;
    v_horas_depois boolean := false;
BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') AND OLD.implemento_id IS NOT NULL THEN
        SELECT NOT public.fn_maquina_usa_km(m.tipo_medidor) INTO v_horas_antes
          FROM public.maquinas m WHERE m.id = OLD.maquina_id;
        IF COALESCE(v_horas_antes, false) AND COALESCE(OLD.uso, 0) <> 0 THEN
            UPDATE public.maquinas i
               SET horimetro_atual = GREATEST(COALESCE(i.horimetro_atual, 0) - OLD.uso, 0)
             WHERE i.id = OLD.implemento_id AND i.tenant_id = OLD.tenant_id;
        END IF;
    END IF;
    IF TG_OP IN ('INSERT', 'UPDATE') AND NEW.implemento_id IS NOT NULL THEN
        SELECT NOT public.fn_maquina_usa_km(m.tipo_medidor) INTO v_horas_depois
          FROM public.maquinas m WHERE m.id = NEW.maquina_id;
        IF COALESCE(v_horas_depois, false) AND COALESCE(NEW.uso, 0) <> 0 THEN
            UPDATE public.maquinas i
               SET horimetro_atual = COALESCE(i.horimetro_atual, 0) + NEW.uso
             WHERE i.id = NEW.implemento_id AND i.tenant_id = NEW.tenant_id;
        END IF;
    END IF;
    RETURN COALESCE(NEW, OLD);
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_apontamento_horas_implemento ON public.frota_apontamentos;
CREATE TRIGGER tg_frota_apontamento_horas_implemento
    AFTER INSERT OR UPDATE OF uso, implemento_id, maquina_id OR DELETE ON public.frota_apontamentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_apontamento_horas_implemento();
