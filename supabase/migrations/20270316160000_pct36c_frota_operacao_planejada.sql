-- PCT-36c (FRO-25 item 5): operacao agricola planejada x realizada. Planeja maquina (e implemento/pasto opcionais),
-- janela de datas, horas e diesel previstos; o realizado vem do apontamento de uso e do abastecimento da maquina na janela.
-- Registro de acompanhamento: nao gera apontamento, custo nem movimento de estoque.
CREATE TABLE IF NOT EXISTS public.frota_operacoes_planejadas (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid REFERENCES public.fazendas(id),
    maquina_id uuid NOT NULL REFERENCES public.maquinas(id) ON DELETE CASCADE,
    implemento_id uuid REFERENCES public.maquinas(id) ON DELETE SET NULL,
    pasto_id uuid REFERENCES public.pastos(id) ON DELETE SET NULL,
    atividade text NOT NULL CHECK (btrim(atividade) <> ''),
    data_inicio date NOT NULL,
    data_fim date NOT NULL,
    horas_previstas numeric NOT NULL CHECK (horas_previstas > 0),
    diesel_previsto_l numeric CHECK (diesel_previsto_l IS NULL OR diesel_previsto_l >= 0),
    observacao text,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid(),
    CONSTRAINT frota_operacoes_planejadas_janela CHECK (data_fim >= data_inicio)
);
CREATE INDEX IF NOT EXISTS idx_frota_op_plan_tenant ON public.frota_operacoes_planejadas (tenant_id, data_inicio DESC);
ALTER TABLE public.frota_operacoes_planejadas ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS frota_op_plan_select ON public.frota_operacoes_planejadas;
CREATE POLICY frota_op_plan_select ON public.frota_operacoes_planejadas FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS frota_op_plan_insert ON public.frota_operacoes_planejadas;
CREATE POLICY frota_op_plan_insert ON public.frota_operacoes_planejadas FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));
DROP POLICY IF EXISTS frota_op_plan_delete ON public.frota_operacoes_planejadas;
CREATE POLICY frota_op_plan_delete ON public.frota_operacoes_planejadas FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));
GRANT SELECT, INSERT, DELETE ON public.frota_operacoes_planejadas TO authenticated;
GRANT ALL ON public.frota_operacoes_planejadas TO service_role;
DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_operacoes_planejadas;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_operacoes_planejadas
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

CREATE OR REPLACE FUNCTION public.fn_frota_op_plan_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Máquina não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF NEW.implemento_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.implemento_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Implemento não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF NEW.pasto_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.pastos p WHERE p.id = NEW.pasto_id AND p.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Pasto inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS tg_frota_op_plan_valida ON public.frota_operacoes_planejadas;
CREATE TRIGGER tg_frota_op_plan_valida BEFORE INSERT ON public.frota_operacoes_planejadas
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_op_plan_valida();

-- Realizado na janela: horas/uso dos apontamentos da maquina (no pasto, quando o plano tem pasto) e litros abastecidos.
CREATE OR REPLACE VIEW public.vw_frota_planejado_realizado WITH (security_invoker = true) AS
SELECT o.id, o.tenant_id, o.fazenda_id, o.maquina_id, o.implemento_id, o.pasto_id, o.atividade,
       o.data_inicio, o.data_fim, o.horas_previstas, o.diesel_previsto_l,
       COALESCE((SELECT sum(a.uso) FROM public.frota_apontamentos a
                  WHERE a.maquina_id = o.maquina_id AND a.data BETWEEN o.data_inicio AND o.data_fim
                    AND (o.pasto_id IS NULL OR a.pasto_id = o.pasto_id)), 0) AS horas_realizadas,
       COALESCE((SELECT sum(b.litros) FROM public.abastecimentos b
                  WHERE b.maquina_id = o.maquina_id AND b.data BETWEEN o.data_inicio AND o.data_fim), 0) AS diesel_realizado_l
  FROM public.frota_operacoes_planejadas o;
GRANT SELECT ON public.vw_frota_planejado_realizado TO authenticated;
