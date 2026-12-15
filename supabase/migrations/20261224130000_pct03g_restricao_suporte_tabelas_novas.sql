-- PCT-03g (continuacao do PCT-03b): cobre com a politica restritiva da sessao de suporte as tabelas com tenant_id
-- criadas depois da ultima aplicacao de auth_helpers.suporte_aplicar_restricao().
-- Achado: public.approval_aviso_log (PCT-06c) ficou sem a politica `suporte_restringe_super_admin`, o que reprovava
-- o item "[cobertura] tabelas com tenant_id sem a restritiva" do cenario pct03b. Hoje a tabela nao vaza nada
-- (RLS ligado, sem politica e sem GRANT para anon/authenticated: so o service_role a usa), mas a regra do PCT-03b e
-- "toda tabela com tenant_id tem a restritiva", para nao depender de um GRANT futuro.
-- A funcao e idempotente (refaz a politica de todas as tabelas) e nao muda a regra: so alcanca a tabela nova.
-- Regra para o futuro: migration que crie tabela com tenant_id deve terminar com `SELECT auth_helpers.suporte_aplicar_restricao();`
SELECT auth_helpers.suporte_aplicar_restricao();

-- Trava: nenhuma tabela com tenant_id (fora do painel saas_*) sem a restritiva.
DO $$
DECLARE v_sobra text;
BEGIN
  SELECT string_agg(c.relname, ', ' ORDER BY c.relname) INTO v_sobra
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped
   WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') AND c.relname NOT LIKE 'saas\_%'
     AND NOT EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = c.relname
                       AND p.policyname LIKE 'suporte\_restringe\_super\_admin%' AND p.permissive = 'RESTRICTIVE');
  IF v_sobra IS NOT NULL THEN
    RAISE EXCEPTION 'PCT-03g: tabelas com tenant_id ainda sem a restritiva de suporte: %', v_sobra;
  END IF;
END $$;
