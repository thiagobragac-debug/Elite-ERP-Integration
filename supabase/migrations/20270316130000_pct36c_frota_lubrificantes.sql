-- PCT-36c (FRO-25 item 4): reposicao de lubrificante por compartimento (motor, transmissao, hidraulico, diferencial,
-- arrefecimento, outro) entre as trocas, com a leitura do medidor. A reposicao acima do normal e indicio de desgaste/vazamento.
-- Registro de acompanhamento: NAO baixa estoque nem gera custo (a compra do oleo segue pelo Estoque/OS).
CREATE TABLE IF NOT EXISTS public.frota_lubrificantes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    maquina_id uuid NOT NULL REFERENCES public.maquinas(id) ON DELETE CASCADE,
    compartimento text NOT NULL CHECK (compartimento IN ('MOTOR', 'TRANSMISSAO', 'HIDRAULICO', 'DIFERENCIAL', 'ARREFECIMENTO', 'OUTRO')),
    data date NOT NULL DEFAULT (timezone('America/Sao_Paulo', now()))::date,
    litros numeric NOT NULL CHECK (litros > 0),
    medidor numeric CHECK (medidor IS NULL OR medidor >= 0),
    tipo_registro text NOT NULL DEFAULT 'REPOSICAO' CHECK (tipo_registro IN ('REPOSICAO', 'TROCA')),
    observacao text,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);
CREATE INDEX IF NOT EXISTS idx_frota_lubrificantes_maquina ON public.frota_lubrificantes (maquina_id, compartimento, data DESC);
ALTER TABLE public.frota_lubrificantes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS frota_lubrificantes_select ON public.frota_lubrificantes;
CREATE POLICY frota_lubrificantes_select ON public.frota_lubrificantes FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS frota_lubrificantes_insert ON public.frota_lubrificantes;
CREATE POLICY frota_lubrificantes_insert ON public.frota_lubrificantes FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));
DROP POLICY IF EXISTS frota_lubrificantes_delete ON public.frota_lubrificantes;
CREATE POLICY frota_lubrificantes_delete ON public.frota_lubrificantes FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));
GRANT SELECT, INSERT, DELETE ON public.frota_lubrificantes TO authenticated;
GRANT ALL ON public.frota_lubrificantes TO service_role;
DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_lubrificantes;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_lubrificantes
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

CREATE OR REPLACE FUNCTION public.fn_frota_lubrificante_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Máquina não encontrada.' USING ERRCODE = '23503';
    END IF;
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS tg_frota_lubrificante_valida ON public.frota_lubrificantes;
CREATE TRIGGER tg_frota_lubrificante_valida BEFORE INSERT ON public.frota_lubrificantes
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_lubrificante_valida();

-- Reposicao por 100 unidades do medidor (h ou km) em cada compartimento: litros repostos desde a ultima troca
-- (ou desde o primeiro registro) / (maior leitura - leitura de partida) x 100.
CREATE OR REPLACE VIEW public.vw_frota_lubrificante_consumo WITH (security_invoker = true) AS
WITH base AS (
    SELECT l.maquina_id, l.tenant_id, l.compartimento, l.data, l.litros, l.medidor, l.tipo_registro,
           max(CASE WHEN l.tipo_registro = 'TROCA' THEN l.data END) OVER (PARTITION BY l.maquina_id, l.compartimento) AS ult_troca
      FROM public.frota_lubrificantes l
), janela AS (
    SELECT b.* FROM base b WHERE b.ult_troca IS NULL OR b.data >= b.ult_troca
)
SELECT j.maquina_id, j.tenant_id, j.compartimento,
       sum(j.litros) FILTER (WHERE j.tipo_registro = 'REPOSICAO') AS litros_repostos,
       count(*) FILTER (WHERE j.tipo_registro = 'REPOSICAO') AS reposicoes,
       min(j.medidor) AS medidor_inicial, max(j.medidor) AS medidor_final,
       round(sum(j.litros) FILTER (WHERE j.tipo_registro = 'REPOSICAO') * 100.0
             / NULLIF(max(j.medidor) - min(j.medidor), 0), 2) AS litros_por_100,
       max(j.data) AS ultimo_registro
  FROM janela j
 GROUP BY j.maquina_id, j.tenant_id, j.compartimento;
GRANT SELECT ON public.vw_frota_lubrificante_consumo TO authenticated;
