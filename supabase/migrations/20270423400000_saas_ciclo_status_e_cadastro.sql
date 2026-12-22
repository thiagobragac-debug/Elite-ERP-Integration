-- Lote 5 da análise de 22/12/2026 (A-04 e A-06).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270423400000_saas_ciclo_status_e_cadastro.sql
-- NUNCA usar db push.

-- O motor de cobrança só entende mensal e anual ("annual").
UPDATE public.saas_plans SET billing_cycle = 'annual' WHERE billing_cycle IN ('yearly', 'anual');
ALTER TABLE public.saas_plans DROP CONSTRAINT IF EXISTS saas_plans_billing_cycle_valido;
ALTER TABLE public.saas_plans ADD CONSTRAINT saas_plans_billing_cycle_valido
  CHECK (billing_cycle IN ('monthly', 'annual'));

-- Status mudado direto pelo painel é decisão manual: sem isso o agendador reativava o cliente à noite.
CREATE OR REPLACE FUNCTION public.trg_tenant_status_manual()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_pilha text;
BEGIN
  GET DIAGNOSTICS v_pilha = PG_CONTEXT;
  IF NEW.status IS DISTINCT FROM OLD.status
     AND public.fn_escrita_direta(v_pilha, current_user::text) THEN
    NEW.status_motivo := CASE WHEN NEW.status = 'ativo' THEN NULL ELSE 'manual' END;
  END IF;
  RETURN NEW;
END
$fn$;
DROP TRIGGER IF EXISTS zz_tenant_status_manual ON public.tenants;
CREATE TRIGGER zz_tenant_status_manual
  BEFORE UPDATE OF status ON public.tenants
  FOR EACH ROW EXECUTE FUNCTION public.trg_tenant_status_manual();

-- Cadastro: só para o próprio usuário; a fazenda nasce com o nome digitado e a UF.
DO $m$
DECLARE
  v_def  text := replace(pg_get_functiondef(
    'public.register_new_tenant(uuid,text,text,text,text,text,text,text,text)'::regprocedure), E'\r', '');
  v_novo text;
BEGIN
  IF v_def LIKE '%/*lote5*/%' THEN
    RETURN;
  END IF;
  v_novo := regexp_replace(v_def, '(\mBEGIN\M)', E'\\1 /*lote5*/\n    IF coalesce(auth.role(), '''') <> ''service_role'' AND auth.uid() IS DISTINCT FROM p_user_id THEN\n        RAISE EXCEPTION ''Cadastro inválido.'' USING ERRCODE = ''42501'';\n    END IF;');
  v_novo := regexp_replace(v_novo,
    'area_total, area_ha, peso_abate_kg\)(\s+)VALUES \(v_tenant_id, v_unidade_id, ''Fazenda Principal'', 0, 0, 450\)',
    'area_total, area_ha, peso_abate_kg, uf)\1VALUES (v_tenant_id, v_unidade_id, coalesce(nullif(btrim(p_company_name), ''''), ''Fazenda Principal''), 0, 0, 450, nullif(upper(btrim(p_estado)), ''''))');
  IF v_novo NOT LIKE '%/*lote5*/%' OR v_novo NOT LIKE '%peso_abate_kg, uf)%' THEN
    RAISE EXCEPTION 'register_new_tenant mudou: trechos não encontrados.';
  END IF;
  EXECUTE v_novo;
END
$m$;
REVOKE EXECUTE ON FUNCTION public.register_new_tenant(uuid,text,text,text,text,text,text,text,text) FROM anon, PUBLIC;
GRANT EXECUTE ON FUNCTION public.register_new_tenant(uuid,text,text,text,text,text,text,text,text) TO authenticated, service_role;

-- Cadastro pelo assistente (Google ou e-mail confirmado): mesmo teste grátis da tela de cadastro.
DO $m$
DECLARE
  v_def  text := replace(pg_get_functiondef(
    'public.create_initial_tenant_and_farm(uuid,text,text,text,text,text,numeric)'::regprocedure), E'\r', '');
  v_novo text;
BEGIN
  IF v_def LIKE '%/*lote5*/%' THEN
    RETURN;
  END IF;
  v_novo := regexp_replace(v_def,
    'nome,\s+document,\s+created_at,\s+updated_at\s+\) VALUES \(\s+(COALESCE\(p_razao_social, p_nome_fantasia, ''Nova Empresa''\)),\s+p_cpf_cnpj,\s+NOW\(\),\s+NOW\(\)\s+\)',
    E'nome, document, status, plano, email, created_at, updated_at /*lote5*/\n  ) VALUES (\n    \\1,\n    nullif(p_cpf_cnpj, ''''), ''ativo'', ''Plano Prenhez (Trial 14 Dias)'',\n    (SELECT lower(u.email) FROM auth.users u WHERE u.id = p_user_id), NOW(), NOW()\n  )');
  IF v_novo = v_def THEN
    RAISE EXCEPTION 'create_initial_tenant_and_farm mudou: trecho não encontrado.';
  END IF;
  EXECUTE v_novo;
END
$m$;
