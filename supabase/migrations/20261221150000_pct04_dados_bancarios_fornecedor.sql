-- PCT-04 / COM-11 (item 3): dados bancários de fornecedor saem de `parceiros` (lida por todo o tenant)
-- para `parceiros_dados_bancarios`, que só enxerga quem tem Financeiro (leitura) ou escreve em Fornecedores.
--
-- Compatibilidade: as colunas antigas de `parceiros` ficam (sem dado) para o front que ainda não foi atualizado
-- não quebrar; um gatilho BEFORE redireciona qualquer valor gravado nelas para a tabela nova e exige a permissão
-- de escrita de fornecedor/financeiro. Hoje há 0 linhas com dado bancário; a cópia abaixo cobre o caso de ter.
-- Remover as colunas antigas fica para quando o front novo estiver publicado (nota no relatório do PCT-04).

CREATE TABLE IF NOT EXISTS public.parceiros_dados_bancarios (
    parceiro_id uuid PRIMARY KEY REFERENCES public.parceiros(id) ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED,
    tenant_id   uuid NOT NULL,
    banco       text,
    agencia     text,
    conta       text,
    chave_pix   text,
    updated_at  timestamptz NOT NULL DEFAULT now(),
    updated_by  uuid
);

CREATE INDEX IF NOT EXISTS idx_parceiros_dados_bancarios_tenant ON public.parceiros_dados_bancarios (tenant_id);

ALTER TABLE public.parceiros_dados_bancarios ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.parceiros_dados_bancarios FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.parceiros_dados_bancarios TO authenticated;

DROP POLICY IF EXISTS parceiros_dados_bancarios_select ON public.parceiros_dados_bancarios;
CREATE POLICY parceiros_dados_bancarios_select ON public.parceiros_dados_bancarios FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND ((SELECT public.fn_pode_modulo('financeiro', 'read')) OR (SELECT public.fn_pode_modulo('compras_fornecedores', 'write')))));

DROP POLICY IF EXISTS parceiros_dados_bancarios_insert ON public.parceiros_dados_bancarios;
CREATE POLICY parceiros_dados_bancarios_insert ON public.parceiros_dados_bancarios FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND ((SELECT public.fn_pode_modulo('compras_fornecedores', 'write')) OR (SELECT public.fn_pode_modulo('financeiro', 'write')))
        AND EXISTS (SELECT 1 FROM public.parceiros p WHERE p.id = parceiro_id AND p.tenant_id = auth_helpers.get_auth_tenant())));

DROP POLICY IF EXISTS parceiros_dados_bancarios_update ON public.parceiros_dados_bancarios;
CREATE POLICY parceiros_dados_bancarios_update ON public.parceiros_dados_bancarios FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND ((SELECT public.fn_pode_modulo('compras_fornecedores', 'write')) OR (SELECT public.fn_pode_modulo('financeiro', 'write')))))
    WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND ((SELECT public.fn_pode_modulo('compras_fornecedores', 'write')) OR (SELECT public.fn_pode_modulo('financeiro', 'write')))));

DROP POLICY IF EXISTS parceiros_dados_bancarios_delete ON public.parceiros_dados_bancarios;
CREATE POLICY parceiros_dados_bancarios_delete ON public.parceiros_dados_bancarios FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND ((SELECT public.fn_pode_modulo('compras_fornecedores', 'write')) OR (SELECT public.fn_pode_modulo('financeiro', 'write')))));

-- Quem alterou e quando (a trilha completa, com titular e tipo de conta, é o item 4 de COM-13).
CREATE OR REPLACE FUNCTION public.trg_parceiros_dados_bancarios_auditoria()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    NEW.updated_at := now();
    NEW.updated_by := auth.uid();
    RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_parceiros_dados_bancarios_auditoria ON public.parceiros_dados_bancarios;
CREATE TRIGGER trg_parceiros_dados_bancarios_auditoria BEFORE INSERT OR UPDATE ON public.parceiros_dados_bancarios
    FOR EACH ROW EXECUTE FUNCTION public.trg_parceiros_dados_bancarios_auditoria();

-- 1) Copia o que existir e zera as colunas antigas (antes de criar o gatilho de redirecionamento).
INSERT INTO public.parceiros_dados_bancarios (parceiro_id, tenant_id, banco, agencia, conta, chave_pix)
SELECT id, tenant_id, banco, agencia, conta, chave_pix
  FROM public.parceiros
 WHERE tenant_id IS NOT NULL
   AND (banco IS NOT NULL OR agencia IS NOT NULL OR conta IS NOT NULL OR chave_pix IS NOT NULL)
ON CONFLICT (parceiro_id) DO NOTHING;

UPDATE public.parceiros SET banco = NULL, agencia = NULL, conta = NULL, chave_pix = NULL
 WHERE banco IS NOT NULL OR agencia IS NOT NULL OR conta IS NOT NULL OR chave_pix IS NOT NULL;

COMMENT ON COLUMN public.parceiros.banco IS 'DESCONTINUADA (PCT-04/COM-11): use parceiros_dados_bancarios. Valor gravado aqui é redirecionado e a coluna volta NULL.';
COMMENT ON COLUMN public.parceiros.agencia IS 'DESCONTINUADA (PCT-04/COM-11): use parceiros_dados_bancarios.';
COMMENT ON COLUMN public.parceiros.conta IS 'DESCONTINUADA (PCT-04/COM-11): use parceiros_dados_bancarios.';
COMMENT ON COLUMN public.parceiros.chave_pix IS 'DESCONTINUADA (PCT-04/COM-11): use parceiros_dados_bancarios.';

-- 2) Atalho de compatibilidade: valor gravado nas colunas antigas vai para a tabela nova (com a permissão certa).
CREATE OR REPLACE FUNCTION public.trg_parceiros_redireciona_dados_bancarios()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.banco IS NULL AND NEW.agencia IS NULL AND NEW.conta IS NULL AND NEW.chave_pix IS NULL THEN
        RETURN NEW;
    END IF;

    IF auth.uid() IS NOT NULL
       AND NOT (public.fn_pode_modulo('compras_fornecedores', 'write') OR public.fn_pode_modulo('financeiro', 'write')) THEN
        RAISE EXCEPTION 'Seu perfil não tem permissão para gravar dados bancários de fornecedor.' USING ERRCODE = '42501';
    END IF;

    INSERT INTO public.parceiros_dados_bancarios (parceiro_id, tenant_id, banco, agencia, conta, chave_pix)
    VALUES (NEW.id, NEW.tenant_id, NEW.banco, NEW.agencia, NEW.conta, NEW.chave_pix)
    ON CONFLICT (parceiro_id) DO UPDATE SET
        banco     = COALESCE(EXCLUDED.banco, public.parceiros_dados_bancarios.banco),
        agencia   = COALESCE(EXCLUDED.agencia, public.parceiros_dados_bancarios.agencia),
        conta     = COALESCE(EXCLUDED.conta, public.parceiros_dados_bancarios.conta),
        chave_pix = COALESCE(EXCLUDED.chave_pix, public.parceiros_dados_bancarios.chave_pix)
        WHERE public.parceiros_dados_bancarios.tenant_id = EXCLUDED.tenant_id;

    NEW.banco := NULL;
    NEW.agencia := NULL;
    NEW.conta := NULL;
    NEW.chave_pix := NULL;
    RETURN NEW;
END $function$;

REVOKE EXECUTE ON FUNCTION public.trg_parceiros_redireciona_dados_bancarios() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_parceiros_redireciona_dados_bancarios ON public.parceiros;
CREATE TRIGGER trg_parceiros_redireciona_dados_bancarios BEFORE INSERT OR UPDATE ON public.parceiros
    FOR EACH ROW EXECUTE FUNCTION public.trg_parceiros_redireciona_dados_bancarios();

-- 3) Anonimização LGPD apaga também a conta bancária.
CREATE OR REPLACE FUNCTION public.fn_lgpd_anonimizar_core(p_tenant uuid, p_parceiro uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    UPDATE parceiros SET
        nome = 'Titular anonimizado (LGPD)', fantasia = NULL, cnpj_cpf = NULL, inscricao_estadual = NULL,
        inscricao_municipal = NULL, telefone = NULL, email = NULL, contato = NULL, cep = NULL, tipo_logradouro = NULL,
        logradouro = NULL, numero = NULL, complemento = NULL, bairro = NULL, car = NULL, banco = NULL, agencia = NULL,
        conta = NULL, chave_pix = NULL, status = 'INATIVO', motivo_status = 'Anonimizado (LGPD)',
        status_alterado_em = now(), anonimizado_em = now(), updated_at = now()
     WHERE id = p_parceiro AND tenant_id = p_tenant;
    DELETE FROM parceiros_dados_bancarios WHERE parceiro_id = p_parceiro AND tenant_id = p_tenant;
    DELETE FROM lgpd_consentimentos WHERE parceiro_id = p_parceiro AND tenant_id = p_tenant;
    DELETE FROM lgpd_anonimizacoes_agendadas WHERE parceiro_id = p_parceiro AND tenant_id = p_tenant;
    INSERT INTO lgpd_anonimizacoes (tenant_id, parceiro_id, motivo) VALUES (p_tenant, p_parceiro, btrim(p_motivo));
END $function$;
