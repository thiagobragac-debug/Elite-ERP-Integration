-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — cadastro de operadores (tratoristas e motoristas) com CNH e validade
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: o "responsável" do abastecimento vinha da lista de USUÁRIOS do sistema (tratorista sem
-- login não podia ser escolhido) e o operador do apontamento era texto livre. Ninguém controlava
-- a validade da CNH, exigência legal para quem conduz veículo e implemento em via pública.
--
-- Regras:
--   * frota_operadores é do cliente (tenant), não de uma fazenda: o operador circula entre elas.
--   * nome obrigatório e único por cliente (sem diferenciar maiúsculas); categoria da CNH e
--     validade opcionais (nem todo operador de máquina tem CNH); validade não pode ser anterior a 1990.
--   * operador inativo some das listas de escolha e continua no histórico (nome gravado como texto
--     nos abastecimentos e apontamentos; nada é reescrito).
--   * situação da CNH na visão vw_frota_operadores: SEM_CNH, VENCIDA, VENCE_EM_BREVE (≤ 30 dias), VALIDA.
-- Idempotente. Não apaga dados.

CREATE TABLE IF NOT EXISTS public.frota_operadores (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    nome text NOT NULL,
    cnh_categoria text,
    cnh_validade date,
    telefone text,
    observacao text,
    ativo boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_frota_operadores_nome ON public.frota_operadores (tenant_id, lower(btrim(nome)));
CREATE INDEX IF NOT EXISTS idx_frota_operadores_tenant ON public.frota_operadores (tenant_id) WHERE ativo;

COMMENT ON TABLE public.frota_operadores IS 'Operadores de máquinas e motoristas, com categoria e validade da CNH.';

ALTER TABLE public.frota_operadores ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS frota_operadores_select ON public.frota_operadores;
CREATE POLICY frota_operadores_select ON public.frota_operadores FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP POLICY IF EXISTS frota_operadores_insert ON public.frota_operadores;
CREATE POLICY frota_operadores_insert ON public.frota_operadores FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_operadores_update ON public.frota_operadores;
CREATE POLICY frota_operadores_update ON public.frota_operadores FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_operadores_delete ON public.frota_operadores;
CREATE POLICY frota_operadores_delete ON public.frota_operadores FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'delete')));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.frota_operadores TO authenticated;
GRANT ALL ON public.frota_operadores TO service_role;

CREATE OR REPLACE FUNCTION public.fn_frota_operador_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    NEW.nome := btrim(COALESCE(NEW.nome, ''));
    IF NEW.nome = '' THEN
        RAISE EXCEPTION 'Informe o nome do operador.' USING ERRCODE = '22023';
    END IF;
    NEW.cnh_categoria := NULLIF(upper(btrim(COALESCE(NEW.cnh_categoria, ''))), '');
    IF NEW.cnh_categoria IS NOT NULL AND NEW.cnh_categoria !~ '^(A|B|C|D|E|AB|AC|AD|AE)$' THEN
        RAISE EXCEPTION 'Categoria da CNH inválida: "%". Use A, B, C, D, E, AB, AC, AD ou AE.', NEW.cnh_categoria USING ERRCODE = '22023';
    END IF;
    IF NEW.cnh_validade IS NOT NULL AND NEW.cnh_validade < DATE '1990-01-01' THEN
        RAISE EXCEPTION 'A validade da CNH (%) não parece correta.', to_char(NEW.cnh_validade, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    NEW.telefone := NULLIF(btrim(COALESCE(NEW.telefone, '')), '');
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_operador_valida ON public.frota_operadores;
CREATE TRIGGER tg_frota_operador_valida
    BEFORE INSERT OR UPDATE ON public.frota_operadores
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_operador_valida();

CREATE OR REPLACE VIEW public.vw_frota_operadores
WITH (security_invoker = true) AS
SELECT o.*,
       CASE WHEN o.cnh_validade IS NULL THEN 'SEM_CNH'
            WHEN o.cnh_validade < (timezone('America/Sao_Paulo', now()))::date THEN 'VENCIDA'
            WHEN o.cnh_validade <= (timezone('America/Sao_Paulo', now()))::date + 30 THEN 'VENCE_EM_BREVE'
            ELSE 'VALIDA' END AS situacao_cnh,
       o.cnh_validade - (timezone('America/Sao_Paulo', now()))::date AS dias_cnh
  FROM public.frota_operadores o;

GRANT SELECT ON public.vw_frota_operadores TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
