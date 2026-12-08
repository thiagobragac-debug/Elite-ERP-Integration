-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — documentos e vencimentos da máquina (licenciamento, seguro, tacógrafo, garantia)
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: nada controlava a validade dos documentos do ativo. Veículo com licenciamento vencido é
-- multa e apreensão; seguro vencido deixa o ativo sem cobertura; garantia que acaba sem ninguém
-- ver vira OS paga do próprio bolso.
--
-- Regras:
--   * documento é de UMA máquina do mesmo cliente (o gatilho confere); excluir a máquina leva os
--     documentos junto (a exclusão de máquina com histórico já é barrada em outra regra).
--   * tipo: LICENCIAMENTO, SEGURO, TACOGRAFO, GARANTIA, OUTRO. Validade obrigatória (não anterior
--     a 1990); emissão, se informada, não pode ser depois da validade; valor (prêmio/taxa) >= 0.
--   * situação na visão vw_frota_documentos: VENCIDO, VENCE_EM_BREVE (<= 30 dias), VALIDO.
--   * documento inativo (substituído por um novo) sai dos alertas e continua no histórico.
--   * escrita exige 'frota' write; exclusão exige 'frota' delete (mesma regra do resto da Frota).
-- Idempotente. Não apaga dados.

CREATE TABLE IF NOT EXISTS public.frota_documentos (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    maquina_id uuid NOT NULL REFERENCES public.maquinas(id) ON DELETE CASCADE,
    tipo text NOT NULL CHECK (tipo IN ('LICENCIAMENTO', 'SEGURO', 'TACOGRAFO', 'GARANTIA', 'OUTRO')),
    numero text,
    emissor text,
    data_emissao date,
    validade date NOT NULL,
    valor numeric CHECK (valor IS NULL OR valor >= 0),
    observacao text,
    ativo boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);

CREATE INDEX IF NOT EXISTS idx_frota_documentos_tenant ON public.frota_documentos (tenant_id, validade) WHERE ativo;
CREATE INDEX IF NOT EXISTS idx_frota_documentos_maquina ON public.frota_documentos (maquina_id);

COMMENT ON TABLE public.frota_documentos IS 'Documentos do ativo (licenciamento, seguro, tacógrafo, garantia) com validade.';

ALTER TABLE public.frota_documentos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS frota_documentos_select ON public.frota_documentos;
CREATE POLICY frota_documentos_select ON public.frota_documentos FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP POLICY IF EXISTS frota_documentos_insert ON public.frota_documentos;
CREATE POLICY frota_documentos_insert ON public.frota_documentos FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_documentos_update ON public.frota_documentos;
CREATE POLICY frota_documentos_update ON public.frota_documentos FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_documentos_delete ON public.frota_documentos;
CREATE POLICY frota_documentos_delete ON public.frota_documentos FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'delete')));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.frota_documentos TO authenticated;
GRANT ALL ON public.frota_documentos TO service_role;

CREATE OR REPLACE FUNCTION public.fn_frota_documento_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Máquina inválida para este cliente.' USING ERRCODE = '23503';
    END IF;
    NEW.numero := NULLIF(btrim(COALESCE(NEW.numero, '')), '');
    NEW.emissor := NULLIF(btrim(COALESCE(NEW.emissor, '')), '');
    IF NEW.validade < DATE '1990-01-01' THEN
        RAISE EXCEPTION 'A validade (%) não parece correta.', to_char(NEW.validade, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF NEW.data_emissao IS NOT NULL AND NEW.data_emissao > NEW.validade THEN
        RAISE EXCEPTION 'A emissão (%) não pode ser depois da validade (%).',
            to_char(NEW.data_emissao, 'DD/MM/YYYY'), to_char(NEW.validade, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_documento_valida ON public.frota_documentos;
CREATE TRIGGER tg_frota_documento_valida
    BEFORE INSERT OR UPDATE ON public.frota_documentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_documento_valida();

DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_documentos;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_documentos
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

CREATE OR REPLACE VIEW public.vw_frota_documentos
WITH (security_invoker = true) AS
SELECT d.*,
       m.nome AS maquina_nome,
       m.placa AS maquina_placa,
       m.fazenda_id AS fazenda_id,
       m.status AS maquina_status,
       CASE WHEN d.validade < (timezone('America/Sao_Paulo', now()))::date THEN 'VENCIDO'
            WHEN d.validade <= (timezone('America/Sao_Paulo', now()))::date + 30 THEN 'VENCE_EM_BREVE'
            ELSE 'VALIDO' END AS situacao,
       d.validade - (timezone('America/Sao_Paulo', now()))::date AS dias
  FROM public.frota_documentos d
  JOIN public.maquinas m ON m.id = d.maquina_id;

GRANT SELECT ON public.vw_frota_documentos TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
