-- PCT-36c (FRO-25 item 6): multas e sinistros por maquina (com valor e conta a pagar) e garantia da maquina.
-- Garantia: maquinas.garantia_ate; a tela de OS avisa quando a maquina ainda esta em garantia.
ALTER TABLE public.maquinas ADD COLUMN IF NOT EXISTS garantia_ate date;
ALTER TABLE public.maquinas ADD COLUMN IF NOT EXISTS garantia_obs text;

CREATE TABLE IF NOT EXISTS public.frota_ocorrencias (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    maquina_id uuid NOT NULL REFERENCES public.maquinas(id) ON DELETE CASCADE,
    operador_id uuid REFERENCES public.frota_operadores(id) ON DELETE SET NULL,
    tipo text NOT NULL CHECK (tipo IN ('MULTA', 'SINISTRO', 'OUTRO')),
    data date NOT NULL DEFAULT (timezone('America/Sao_Paulo', now()))::date,
    valor numeric NOT NULL DEFAULT 0 CHECK (valor >= 0),
    descricao text NOT NULL CHECK (btrim(descricao) <> ''),
    fornecedor_id uuid,
    conta_pagar_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);
CREATE INDEX IF NOT EXISTS idx_frota_ocorrencias_maquina ON public.frota_ocorrencias (maquina_id, data DESC);
ALTER TABLE public.frota_ocorrencias ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS frota_ocorrencias_select ON public.frota_ocorrencias;
CREATE POLICY frota_ocorrencias_select ON public.frota_ocorrencias FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS frota_ocorrencias_insert ON public.frota_ocorrencias;
CREATE POLICY frota_ocorrencias_insert ON public.frota_ocorrencias FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));
DROP POLICY IF EXISTS frota_ocorrencias_delete ON public.frota_ocorrencias;
CREATE POLICY frota_ocorrencias_delete ON public.frota_ocorrencias FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));
GRANT SELECT, INSERT, DELETE ON public.frota_ocorrencias TO authenticated;
GRANT ALL ON public.frota_ocorrencias TO service_role;
DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_ocorrencias;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_ocorrencias
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- A maquina e o operador tem de ser do mesmo cliente do registro
CREATE OR REPLACE FUNCTION public.fn_frota_ocorrencia_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Máquina não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF NEW.operador_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.frota_operadores o WHERE o.id = NEW.operador_id AND o.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Operador não encontrado.' USING ERRCODE = '23503';
    END IF;
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS tg_frota_ocorrencia_valida ON public.frota_ocorrencias;
CREATE TRIGGER tg_frota_ocorrencia_valida BEFORE INSERT ON public.frota_ocorrencias
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_ocorrencia_valida();

CREATE OR REPLACE FUNCTION public.fn_frota_ocorrencia_exclui_titulo()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF OLD.conta_pagar_id IS NOT NULL THEN
        PERFORM public.fn_frota_titulo_remove(OLD.conta_pagar_id, OLD.tenant_id, 'excluir a ocorrência', false);
    END IF;
    RETURN OLD;
END;
$function$;
DROP TRIGGER IF EXISTS tg_frota_ocorrencia_exclui_titulo ON public.frota_ocorrencias;
CREATE TRIGGER tg_frota_ocorrencia_exclui_titulo BEFORE DELETE ON public.frota_ocorrencias
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_ocorrencia_exclui_titulo();

CREATE OR REPLACE FUNCTION public.gerar_conta_pagar_ocorrencia(p_id uuid, p_tenant_id uuid, p_fornecedor_id uuid,
    p_vencimento date, p_metodo text DEFAULT NULL, p_documento text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_o record;
    v_nome text;
    v_fazenda uuid;
    v_conta uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para gerar conta a pagar da frota.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;
    SELECT o.* INTO v_o FROM public.frota_ocorrencias o WHERE o.id = p_id AND o.tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ocorrência não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF COALESCE(v_o.valor, 0) <= 0 THEN
        RAISE EXCEPTION 'Informe o valor da ocorrência antes de gerar a conta a pagar.' USING ERRCODE = '22023';
    END IF;
    SELECT m.nome, m.fazenda_id INTO v_nome, v_fazenda FROM public.maquinas m WHERE m.id = v_o.maquina_id;
    v_conta := public.fn_frota_titulo_grava(
        v_o.conta_pagar_id, p_tenant_id, v_fazenda, p_fornecedor_id,
        left(initcap(lower(v_o.tipo)) || ' — ' || COALESCE(v_nome, 'frota'), 200),
        v_o.valor, p_vencimento, NULLIF(btrim(COALESCE(p_metodo, '')), ''),
        public.fn_frota_categoria_financeira(p_tenant_id, 'Multas e Sinistros de Frota'),
        'Frota: ' || COALESCE(v_nome, 'frota'), NULLIF(btrim(COALESCE(p_documento, '')), ''), v_o.data);
    UPDATE public.frota_ocorrencias SET fornecedor_id = p_fornecedor_id, conta_pagar_id = v_conta WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'conta_pagar_id', v_conta, 'valor', round(v_o.valor, 2));
END;
$function$;
REVOKE ALL ON FUNCTION public.gerar_conta_pagar_ocorrencia(uuid, uuid, uuid, date, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.gerar_conta_pagar_ocorrencia(uuid, uuid, uuid, date, text, text) TO authenticated;
