-- Liga apontamentos, abastecimentos e fretes ao cadastro de operadores. A tela continua gravando o
-- nome; o vínculo é preenchido pelo nome (sem diferenciar maiúsculas) e sobrevive à troca de nome.
ALTER TABLE public.frota_apontamentos ADD COLUMN IF NOT EXISTS operador_id uuid REFERENCES public.frota_operadores(id) ON DELETE SET NULL;
ALTER TABLE public.abastecimentos     ADD COLUMN IF NOT EXISTS operador_id uuid REFERENCES public.frota_operadores(id) ON DELETE SET NULL;
ALTER TABLE public.frota_fretes       ADD COLUMN IF NOT EXISTS operador_id uuid REFERENCES public.frota_operadores(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.trg_frota_vincular_operador()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE
    v_nome text := btrim(coalesce(to_jsonb(NEW)->>TG_ARGV[0], ''));
BEGIN
    -- nome não mudou numa edição: mantém o vínculo (o operador pode ter sido renomeado)
    IF TG_OP = 'UPDATE' AND v_nome = btrim(coalesce(to_jsonb(OLD)->>TG_ARGV[0], '')) THEN
        RETURN NEW;
    END IF;
    NEW.operador_id := (SELECT o.id FROM public.frota_operadores o
                         WHERE o.tenant_id = NEW.tenant_id AND lower(btrim(o.nome)) = lower(v_nome)
                         ORDER BY o.ativo DESC, o.created_at LIMIT 1);
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.trg_frota_vincular_operador() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS z50_vincular_operador ON public.frota_apontamentos;
CREATE TRIGGER z50_vincular_operador BEFORE INSERT OR UPDATE OF operador ON public.frota_apontamentos
    FOR EACH ROW EXECUTE FUNCTION public.trg_frota_vincular_operador('operador');
DROP TRIGGER IF EXISTS z50_vincular_operador ON public.abastecimentos;
CREATE TRIGGER z50_vincular_operador BEFORE INSERT OR UPDATE OF responsavel ON public.abastecimentos
    FOR EACH ROW EXECUTE FUNCTION public.trg_frota_vincular_operador('responsavel');
DROP TRIGGER IF EXISTS z50_vincular_operador ON public.frota_fretes;
CREATE TRIGGER z50_vincular_operador BEFORE INSERT OR UPDATE OF operador ON public.frota_fretes
    FOR EACH ROW EXECUTE FUNCTION public.trg_frota_vincular_operador('operador');

-- registros antigos (os gatilhos de usuário ficam desligados só durante o preenchimento)
ALTER TABLE public.frota_apontamentos DISABLE TRIGGER USER;
ALTER TABLE public.abastecimentos DISABLE TRIGGER USER;
ALTER TABLE public.frota_fretes DISABLE TRIGGER USER;
UPDATE public.frota_apontamentos x SET operador_id = o.id FROM public.frota_operadores o
 WHERE x.operador_id IS NULL AND o.tenant_id = x.tenant_id AND lower(btrim(o.nome)) = lower(btrim(x.operador));
UPDATE public.abastecimentos x SET operador_id = o.id FROM public.frota_operadores o
 WHERE x.operador_id IS NULL AND o.tenant_id = x.tenant_id AND lower(btrim(o.nome)) = lower(btrim(x.responsavel));
UPDATE public.frota_fretes x SET operador_id = o.id FROM public.frota_operadores o
 WHERE x.operador_id IS NULL AND o.tenant_id = x.tenant_id AND lower(btrim(o.nome)) = lower(btrim(x.operador));
ALTER TABLE public.frota_apontamentos ENABLE TRIGGER USER;
ALTER TABLE public.abastecimentos ENABLE TRIGGER USER;
ALTER TABLE public.frota_fretes ENABLE TRIGGER USER;
