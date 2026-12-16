-- PCT-36c (FRO-22): classe da maquina (lista fixa) separada da categoria livre (tipo).
-- As regras de implemento passam a olhar a classe. Funcoes recriadas das definicoes vivas
-- (fn_frota_apontamento_implemento_valida, fn_frota_abastecimento_sem_implemento).
ALTER TABLE public.maquinas ADD COLUMN IF NOT EXISTS classe text NOT NULL DEFAULT 'OUTRO';
ALTER TABLE public.maquinas DROP CONSTRAINT IF EXISTS maquinas_classe_check;
ALTER TABLE public.maquinas ADD CONSTRAINT maquinas_classe_check
    CHECK (classe IN ('TRATOR','COLHEDORA','MAQUINA_PESADA','IMPLEMENTO','CAMINHAO','UTILITARIO','MOTO','OUTRO'));

-- Sugere a classe pelo texto da categoria (so quando a classe veio como OUTRO).
CREATE OR REPLACE FUNCTION public.fn_frota_classe_sugerida(p_tipo text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE
        WHEN t ~ 'implement|grade|arado|plantadeira|carreta|pulveriz|distribuidor|roçadeira|rocadeira|subsolador|reboque' THEN 'IMPLEMENTO'
        WHEN t ~ 'colhedora|colheitadeira|ensiladeira' THEN 'COLHEDORA'
        WHEN t ~ 'trator' THEN 'TRATOR'
        WHEN t ~ 'caminh' THEN 'CAMINHAO'
        WHEN t ~ 'picape|pickup|utilit|carro|camioneta' THEN 'UTILITARIO'
        WHEN t ~ 'moto' THEN 'MOTO'
        WHEN t ~ 'pa carregadeira|escavadeira|retroescavadeira|motoniveladora|carregadeira|máquina|maquina' THEN 'MAQUINA_PESADA'
        ELSE 'OUTRO' END
    FROM (SELECT lower(COALESCE(p_tipo, '')) AS t) x;
$function$;

CREATE OR REPLACE FUNCTION public.fn_maquina_classe_infere()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.classe IS NULL OR NEW.classe = 'OUTRO' THEN
        NEW.classe := public.fn_frota_classe_sugerida(NEW.tipo);
    END IF;
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS tg_maquina_classe_infere ON public.maquinas;
CREATE TRIGGER tg_maquina_classe_infere BEFORE INSERT OR UPDATE OF tipo, classe ON public.maquinas
    FOR EACH ROW EXECUTE FUNCTION public.fn_maquina_classe_infere();

-- backfill (o gatilho de restricao por fazenda e a auditoria nao se aplicam a uma coluna nova; dispara so o de classe)
UPDATE public.maquinas SET classe = public.fn_frota_classe_sugerida(tipo) WHERE classe = 'OUTRO';

CREATE OR REPLACE FUNCTION public.fn_frota_apontamento_implemento_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.implemento_id IS NULL THEN
        RETURN NEW;
    END IF;
    IF NEW.implemento_id = NEW.maquina_id THEN
        RAISE EXCEPTION 'O implemento não pode ser a própria máquina apontada.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.maquinas i
                    WHERE i.id = NEW.implemento_id AND i.tenant_id = NEW.tenant_id AND i.classe = 'IMPLEMENTO') THEN
        RAISE EXCEPTION 'Implemento inválido: escolha uma máquina da classe Implemento deste cliente.' USING ERRCODE = '23503';
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_abastecimento_sem_implemento()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_classe text;
BEGIN
    SELECT m.classe INTO v_classe FROM public.maquinas m WHERE m.id = NEW.maquina_id;
    IF v_classe = 'IMPLEMENTO' THEN
        RAISE EXCEPTION 'Implemento não tem motor e não é abastecido: lance o abastecimento no trator ou veículo que o puxa.' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$function$;
