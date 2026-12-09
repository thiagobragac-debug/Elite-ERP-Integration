-- PCT-03d · audit_logs so com sessao de suporte vigente (fecha o "audit_logs segue legivel" do PCT-03b)
--
-- audit_logs guarda old_data/new_data com o conteudo dos registros dos clientes. No PCT-03b o SELECT ficou isento
-- para a auditoria global do painel; agora:
--   1. public.fn_saas_auditoria_global(limite, tenant): RPC so para super admin que devolve apenas o RESUMO
--      (quando, cliente, acao, entidade) e NUNCA old_data/new_data nem description (a descricao traz o
--      identificador do registro: brinco, nome, numero do pedido). A auditoria global e a linha do tempo
--      da ficha do cliente, no painel do dono, passam a ler por ela.
--   2. audit_logs volta a seguir a regra das demais tabelas na restritiva: super admin so le/grava no proprio cliente,
--      no cliente da sessao vigente ou no cliente em provisionamento (cliente novo sem usuario, 30 min).
--      O conteudo (payload) de um cliente so aparece com acesso de suporte aberto (motivo + prazo + trilha).
-- Idempotente. Reaplica suporte_aplicar_restricao() (corpo do PCT-03b sem o caso especial de audit_logs).

-- (o formato de retorno mudou durante o PCT-03d: sem description)
DROP FUNCTION IF EXISTS public.fn_saas_auditoria_global(integer, uuid);

CREATE OR REPLACE FUNCTION public.fn_saas_auditoria_global(p_limite integer DEFAULT 100, p_tenant_id uuid DEFAULT NULL)
RETURNS TABLE (
  id uuid,
  created_at timestamptz,
  tenant_id uuid,
  tenant_nome text,
  action text,
  entity text,
  tem_usuario boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT COALESCE(auth_helpers.is_saas_admin(), false) THEN
    RAISE EXCEPTION 'Acesso negado: somente a administração da plataforma.' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT l.id, l.created_at, l.tenant_id, t.nome, l.action, l.entity, (l.user_id IS NOT NULL)
    FROM public.audit_logs l
    LEFT JOIN public.tenants t ON t.id = l.tenant_id
   WHERE p_tenant_id IS NULL OR l.tenant_id = p_tenant_id
   ORDER BY l.created_at DESC
   LIMIT LEAST(GREATEST(COALESCE(p_limite, 100), 1), 200);
END;
$$;

REVOKE ALL ON FUNCTION public.fn_saas_auditoria_global(integer, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_saas_auditoria_global(integer, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION auth_helpers.suporte_aplicar_restricao()
RETURNS integer
LANGUAGE plpgsql
SET search_path TO 'public', 'auth_helpers'
AS $fn$
DECLARE
  -- Super admin passa so no proprio cliente, no cliente da sessao vigente ou em dado global (sem cliente).
  c_regra constant text :=
    '(NOT (SELECT auth_helpers.is_saas_admin()) OR tenant_id IS NULL'
    || ' OR tenant_id = (SELECT auth_helpers.get_auth_tenant())'
    || ' OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])%s)';
  c_nome  constant text := 'suporte_restringe_super_admin';
  v_rel   record;
  v_regra text;
  v_n     integer := 0;
BEGIN
  FOR v_rel IN
    SELECT c.relname::text AS nome
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped
     WHERE n.nspname = 'public'
       AND c.relkind IN ('r', 'p')
       AND c.relname NOT LIKE 'saas\_%'
     ORDER BY c.relname
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_rel.nome);

    -- Tabelas em que o painel cria o cliente novo (sem sessao): aceitam tambem cliente criado ha ate 30 min.
    v_regra := CASE WHEN v_rel.nome IN ('perfis_usuario', 'categorias_sistema', 'audit_logs')
                    THEN format(c_regra, ' OR auth_helpers.tenant_em_provisionamento(tenant_id)')
                    ELSE format(c_regra, '') END;

    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', c_nome, v_rel.nome);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', c_nome || '_ins', v_rel.nome);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', c_nome || '_upd', v_rel.nome);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', c_nome || '_del', v_rel.nome);

    EXECUTE format('CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING (%s) WITH CHECK (%s)',
                   c_nome, v_rel.nome, v_regra, v_regra);
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END;
$fn$;

REVOKE ALL ON FUNCTION auth_helpers.suporte_aplicar_restricao() FROM PUBLIC, anon, authenticated;

SELECT auth_helpers.suporte_aplicar_restricao();
