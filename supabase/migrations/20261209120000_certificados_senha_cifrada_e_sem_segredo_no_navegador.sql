-- Certificado digital A1: a senha deixa de ser texto puro e o segredo deixa de ir ao navegador.
--
-- Problemas corrigidos:
--  1. `get_certificados_digitais` fazia SELECT * (SECURITY DEFINER, sem checar permissão de módulo):
--     qualquer usuário do tenant recebia o .pfx e a senha em texto no navegador.
--  2. `certificados_digitais.senha` guardada em texto puro.
--
-- Como fica:
--  * A senha é cifrada (pgcrypto, AES) com uma chave que mora no Vault, fora da tabela.
--    Um trigger cifra QUALQUER escrita em `senha` (RPC, SQL direto, importação) e deixa a coluna vazia.
--  * A listagem devolve só metadados (sem pfx, sem senha) e exige permissão `admin_config`.
--  * O segredo decifrado só sai por `certificado_segredos`, restrita ao service_role (Edge Functions).
--  * O papel `authenticated` não lê mais as colunas pfx_base64/senha/senha_cifrada.
--  * Editar sem reenviar arquivo/senha mantém os atuais (campo vazio = manter).

-- ─── Chave no Vault ──────────────────────────────────────────────────────────
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'certificados_chave') THEN
    PERFORM vault.create_secret(
      encode(extensions.gen_random_bytes(32), 'hex'),
      'certificados_chave',
      'Chave de cifragem das senhas de certificados digitais A1'
    );
  END IF;
END $$;

ALTER TABLE public.certificados_digitais ADD COLUMN IF NOT EXISTS senha_cifrada bytea;

CREATE OR REPLACE FUNCTION public._certificados_chave()
RETURNS text
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, vault
AS $$
  SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'certificados_chave' LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public._certificados_chave() FROM PUBLIC, anon, authenticated;

-- ─── Trigger: nunca grava senha em texto ─────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_certificados_cifra_senha()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_chave text;
BEGIN
  IF NEW.senha IS NOT NULL AND NEW.senha <> '' THEN
    v_chave := public._certificados_chave();
    IF v_chave IS NULL THEN
      RAISE EXCEPTION 'Chave de cifragem de certificados não configurada';
    END IF;
    NEW.senha_cifrada := extensions.pgp_sym_encrypt(NEW.senha, v_chave);
    NEW.senha := '';
  ELSIF TG_OP = 'UPDATE' THEN
    -- senha vazia na edição = manter a atual
    NEW.senha_cifrada := OLD.senha_cifrada;
    NEW.senha := '';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.fn_certificados_cifra_senha() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_certificados_cifra_senha ON public.certificados_digitais;
CREATE TRIGGER trg_certificados_cifra_senha
  BEFORE INSERT OR UPDATE ON public.certificados_digitais
  FOR EACH ROW EXECUTE FUNCTION public.fn_certificados_cifra_senha();

-- Converte o que já existe em texto puro.
UPDATE public.certificados_digitais SET senha = senha WHERE senha IS NOT NULL AND senha <> '';

-- ─── Listagem sem segredos ───────────────────────────────────────────────────
DROP FUNCTION IF EXISTS public.get_certificados_digitais(uuid);

CREATE FUNCTION public.get_certificados_digitais(p_tenant_id uuid)
RETURNS TABLE (
  id uuid,
  tenant_id uuid,
  company_id uuid,
  titular varchar,
  cnpj_cpf varchar,
  data_vencimento timestamptz,
  created_at timestamptz,
  updated_at timestamptz,
  tem_senha boolean,
  tem_arquivo boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT (
    auth_helpers.is_saas_admin()
    OR (p_tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'read'))
  ) THEN
    RAISE EXCEPTION 'Acesso negado aos certificados deste tenant';
  END IF;

  RETURN QUERY
    SELECT c.id, c.tenant_id, c.company_id, c.titular, c.cnpj_cpf, c.data_vencimento,
           c.created_at, c.updated_at,
           (c.senha_cifrada IS NOT NULL) AS tem_senha,
           (c.pfx_base64 IS NOT NULL AND c.pfx_base64 <> '') AS tem_arquivo
    FROM public.certificados_digitais c
    WHERE c.tenant_id = p_tenant_id
    ORDER BY c.created_at DESC;
END;
$$;
REVOKE ALL ON FUNCTION public.get_certificados_digitais(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_certificados_digitais(uuid) TO authenticated;

-- ─── Gravação: exige permissão de escrita; vazio = manter ─────────────────────
CREATE OR REPLACE FUNCTION public.upsert_certificado_digital(
  p_tenant_id uuid,
  p_company_id uuid,
  p_titular text,
  p_cnpj_cpf text,
  p_senha text,
  p_pfx_base64 text,
  p_data_vencimento timestamptz,
  p_existing_id uuid DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_result_id uuid;
BEGIN
  IF NOT (
    auth_helpers.is_saas_admin()
    OR (p_tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write'))
  ) THEN
    RAISE EXCEPTION 'Acesso negado: sem permissão para gravar certificados deste tenant';
  END IF;

  IF p_existing_id IS NOT NULL THEN
    UPDATE public.certificados_digitais SET
      company_id      = p_company_id,
      titular         = p_titular,
      cnpj_cpf        = p_cnpj_cpf,
      senha           = COALESCE(p_senha, ''),
      pfx_base64      = COALESCE(NULLIF(p_pfx_base64, ''), pfx_base64),
      data_vencimento = p_data_vencimento,
      updated_at      = now()
    WHERE id = p_existing_id AND tenant_id = p_tenant_id
    RETURNING id INTO v_result_id;
  ELSE
    IF COALESCE(p_senha, '') = '' OR COALESCE(p_pfx_base64, '') = '' THEN
      RAISE EXCEPTION 'Informe o arquivo do certificado e a senha';
    END IF;
    INSERT INTO public.certificados_digitais
      (tenant_id, company_id, titular, cnpj_cpf, senha, pfx_base64, data_vencimento)
    VALUES
      (p_tenant_id, p_company_id, p_titular, p_cnpj_cpf, p_senha, p_pfx_base64, p_data_vencimento)
    ON CONFLICT (tenant_id, company_id)
      DO UPDATE SET
        titular         = EXCLUDED.titular,
        cnpj_cpf        = EXCLUDED.cnpj_cpf,
        senha           = EXCLUDED.senha,
        pfx_base64      = EXCLUDED.pfx_base64,
        data_vencimento = EXCLUDED.data_vencimento,
        updated_at      = now()
    RETURNING id INTO v_result_id;
  END IF;

  IF v_result_id IS NULL THEN
    RAISE EXCEPTION 'Certificado não encontrado para atualizar';
  END IF;
  RETURN v_result_id;
END;
$$;
REVOKE ALL ON FUNCTION public.upsert_certificado_digital(uuid, uuid, text, text, text, text, timestamptz, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.upsert_certificado_digital(uuid, uuid, text, text, text, text, timestamptz, uuid) TO authenticated;

-- ─── Segredo decifrado: só Edge Function (service_role) ──────────────────────
CREATE OR REPLACE FUNCTION public.certificado_segredos(p_tenant_id uuid, p_company_id uuid)
RETURNS TABLE (pfx_base64 text, senha text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  RETURN QUERY
    SELECT c.pfx_base64,
           extensions.pgp_sym_decrypt(c.senha_cifrada, public._certificados_chave())
    FROM public.certificados_digitais c
    WHERE c.tenant_id = p_tenant_id AND c.company_id = p_company_id AND c.senha_cifrada IS NOT NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.certificado_segredos(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.certificado_segredos(uuid, uuid) TO service_role;

-- ─── O navegador não lê mais pfx/senha pela API de tabelas ────────────────────
REVOKE SELECT ON public.certificados_digitais FROM anon, authenticated;
GRANT SELECT (id, tenant_id, company_id, titular, cnpj_cpf, data_vencimento, created_at, updated_at)
  ON public.certificados_digitais TO authenticated;

-- Rascunhos antigos do formulário do certificado guardavam senha e .pfx na nuvem.
DELETE FROM public.user_drafts WHERE draft_key ILIKE '%CertificateSettingsTab%';
