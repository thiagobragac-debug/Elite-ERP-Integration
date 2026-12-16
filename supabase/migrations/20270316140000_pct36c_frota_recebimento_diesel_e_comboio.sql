-- PCT-36c (FRO-25 itens 2 e 3). Modelo escolhido: so REGISTRO de conferencia e de marcacao, sem alterar o Estoque nem as funcoes
-- de abastecimento (a entrada do diesel continua sendo a nota de compra do Estoque; o abastecimento continua baixando ao custo medio).
--  * frota_recebimentos_diesel: conferencia do recebimento no tanque (litros da nota x litros medidos pela regua antes/depois,
--    densidade e temperatura opcionais); a diferenca e calculada e fica registrada.
--  * frota_comboios: marca um deposito do tipo Tanque como comboio (tanque movel) e diz qual veiculo o carrega. Transferencia
--    tanque -> comboio e abastecimento a partir do comboio ja funcionam como qualquer deposito; o fechamento da bomba e por tanque.
CREATE TABLE IF NOT EXISTS public.frota_recebimentos_diesel (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    deposito_id uuid NOT NULL REFERENCES public.depositos(id),
    data date NOT NULL DEFAULT (timezone('America/Sao_Paulo', now()))::date,
    nota_numero text,
    litros_nota numeric NOT NULL CHECK (litros_nota > 0),
    regua_antes numeric NOT NULL CHECK (regua_antes >= 0),
    regua_depois numeric NOT NULL CHECK (regua_depois >= 0),
    densidade numeric CHECK (densidade IS NULL OR (densidade > 0 AND densidade < 2)),
    temperatura_c numeric CHECK (temperatura_c IS NULL OR (temperatura_c > -20 AND temperatura_c < 80)),
    observacao text,
    litros_medidos numeric GENERATED ALWAYS AS (regua_depois - regua_antes) STORED,
    diferenca_litros numeric GENERATED ALWAYS AS ((regua_depois - regua_antes) - litros_nota) STORED,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid(),
    CONSTRAINT frota_receb_diesel_regua CHECK (regua_depois >= regua_antes)
);
CREATE INDEX IF NOT EXISTS idx_frota_receb_diesel_dep ON public.frota_recebimentos_diesel (deposito_id, data DESC);

CREATE TABLE IF NOT EXISTS public.frota_comboios (
    deposito_id uuid PRIMARY KEY REFERENCES public.depositos(id) ON DELETE CASCADE,
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    maquina_id uuid REFERENCES public.maquinas(id) ON DELETE SET NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);

ALTER TABLE public.frota_recebimentos_diesel ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.frota_comboios ENABLE ROW LEVEL SECURITY;
DO $p$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['frota_recebimentos_diesel', 'frota_comboios'] LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_select', t);
        EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin())', t || '_select', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_insert', t);
        EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo(''frota_bomba'', ''write'')))', t || '_insert', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_delete', t);
        EXECUTE format('CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo(''frota_bomba'', ''write'')))', t || '_delete', t);
        EXECUTE format('GRANT SELECT, INSERT, DELETE ON public.%I TO authenticated', t);
        EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
        EXECUTE format('DROP TRIGGER IF EXISTS tr_audit_elite ON public.%I', t);
    END LOOP;
END
$p$;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_recebimentos_diesel
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- O deposito tem de ser um Tanque do mesmo cliente; o veiculo do comboio, do mesmo cliente
CREATE OR REPLACE FUNCTION public.fn_frota_tanque_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.depositos d
                    WHERE d.id = NEW.deposito_id AND d.tenant_id = NEW.tenant_id AND d.tipo = 'Tanque' AND d.deleted_at IS NULL) THEN
        RAISE EXCEPTION 'O depósito escolhido não é um tanque deste cliente.' USING ERRCODE = '22023';
    END IF;
    IF TG_TABLE_NAME = 'frota_comboios' THEN
        -- campo so existe em frota_comboios: ler pelo to_jsonb evita o erro de campo inexistente nas outras tabelas
        IF NULLIF(to_jsonb(NEW)->>'maquina_id', '') IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM public.maquinas m WHERE m.id = (to_jsonb(NEW)->>'maquina_id')::uuid AND m.tenant_id = NEW.tenant_id) THEN
            RAISE EXCEPTION 'Veículo não encontrado.' USING ERRCODE = '23503';
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS tg_frota_receb_diesel_valida ON public.frota_recebimentos_diesel;
CREATE TRIGGER tg_frota_receb_diesel_valida BEFORE INSERT ON public.frota_recebimentos_diesel
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_tanque_valida();
DROP TRIGGER IF EXISTS tg_frota_comboio_valida ON public.frota_comboios;
CREATE TRIGGER tg_frota_comboio_valida BEFORE INSERT ON public.frota_comboios
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_tanque_valida();
