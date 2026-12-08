-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — fecha as lacunas que a primeira fase da revisão deixou de fora
-- ════════════════════════════════════════════════════════════════════════════════════════════
--   1. Propriedade (Próprio/Alugado/Comodato/Terceiro) era coletada no formulário e NUNCA gravada:
--      não havia a coluna. Passa a existir em maquinas.
--   2. Placa e patrimônio aceitavam duplicados no mesmo cliente. Agora são únicos (sem caixa e sem
--      espaços nas pontas) entre as máquinas NÃO baixadas; baixada libera a placa/patrimônio.
--   3. Excluir máquina com histórico dava o erro cru de chave estrangeira. Agora o servidor recusa
--      com mensagem clara e manda dar baixa na máquina em vez de excluir.
--   4. Abastecimentos, apontamentos, operadores e itens do plano não tinham trilha de auditoria
--      (maquinas e manutencao_frota já tinham). Passam a usar o mesmo gatilho (process_audit_log).
-- Idempotente. Não apaga dados.

-- 1 ──────────────────────────────────────────────────────────────────────────────────────────
ALTER TABLE public.maquinas ADD COLUMN IF NOT EXISTS propriedade text NOT NULL DEFAULT 'Próprio';
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_maquinas_propriedade') THEN
        ALTER TABLE public.maquinas ADD CONSTRAINT chk_maquinas_propriedade
            CHECK (propriedade IN ('Próprio', 'Alugado', 'Comodato', 'Terceiro'));
    END IF;
END $$;

-- 2 ──────────────────────────────────────────────────────────────────────────────────────────
CREATE UNIQUE INDEX IF NOT EXISTS ux_maquinas_placa
    ON public.maquinas (tenant_id, lower(btrim(placa)))
    WHERE nullif(btrim(placa), '') IS NOT NULL AND status <> 'inactive';
CREATE UNIQUE INDEX IF NOT EXISTS ux_maquinas_patrimonio
    ON public.maquinas (tenant_id, lower(btrim(patrimonio)))
    WHERE nullif(btrim(patrimonio), '') IS NOT NULL AND status <> 'inactive';

-- 3 ──────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_maquina_protege_exclusao()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_ab int; v_os int; v_ap int; v_rf int;
BEGIN
    SELECT count(*) INTO v_ab FROM public.abastecimentos WHERE maquina_id = OLD.id;
    SELECT count(*) INTO v_os FROM public.manutencao_frota WHERE maquina_id = OLD.id;
    SELECT count(*) INTO v_ap FROM public.frota_apontamentos WHERE maquina_id = OLD.id;
    SELECT count(*) INTO v_rf FROM public.reforma_etapas WHERE maquina_id = OLD.id;
    IF v_ab + v_os + v_ap + v_rf > 0 THEN
        RAISE EXCEPTION 'A máquina "%" tem histórico (% abastecimento(s), % ordem(ns) de serviço, % apontamento(s), % etapa(s) de reforma) e não pode ser excluída. Dê baixa nela: o histórico e os custos ficam preservados.',
            OLD.nome, v_ab, v_os, v_ap, v_rf USING ERRCODE = '23503';
    END IF;
    RETURN OLD;
END;
$function$;

DROP TRIGGER IF EXISTS tg_maquina_protege_exclusao ON public.maquinas;
CREATE TRIGGER tg_maquina_protege_exclusao
    BEFORE DELETE ON public.maquinas
    FOR EACH ROW EXECUTE FUNCTION public.fn_maquina_protege_exclusao();

-- 4 ──────────────────────────────────────────────────────────────────────────────────────────
DROP TRIGGER IF EXISTS tr_audit_elite ON public.abastecimentos;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.abastecimentos
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();
DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_apontamentos;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_apontamentos
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();
DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_operadores;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_operadores
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();
DROP TRIGGER IF EXISTS tr_audit_elite ON public.manutencao_planos;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.manutencao_planos
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

NOTIFY pgrst, 'reload schema';
