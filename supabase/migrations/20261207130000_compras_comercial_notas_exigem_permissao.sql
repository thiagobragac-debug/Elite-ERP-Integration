-- =============================================================================
-- Compras, comercial e notas exigem permissão no servidor (onda 3 do hardening de
-- RLS, 2026-12-07)
--
-- Problema: pedidos_compra, solicitacoes_compra, mapas_cotacao, notas_entrada,
-- fornecedores, produto_fornecedor_de_para, pedidos_venda, contratos, notas_saida,
-- clientes, parceiros, notas_fiscais e nota_fiscal_itens só tinham RLS por tenant
-- (policy PERMISSIVE strict_global_tenant_isolation, fora das migrations, e
-- <tabela>_tenant). Qualquer usuário do tenant criava/alterava/apagava pedidos,
-- notas e contratos pela API, mesmo sem acesso ao módulo.
--
-- Regra nova (espelha usePermissions.can; admin e SAAS_ADMIN têm passe livre):
--   SELECT -> tenant (leitura continua aberta: formulários e relatórios de outros
--             módulos leem estas tabelas);
--   INSERT/UPDATE -> 'write' no módulo da tela; DELETE -> 'delete' no mesmo módulo.
--   fn_pode_modulo casa a chave do perfil com o módulo exato OU com o módulo pai,
--   então um perfil com 'compras' cobre 'compras_pedidos'.
--
-- Módulo por tabela (permissão exigida pela rota da tela que a escreve):
--   compras_pedidos     : pedidos_compra, solicitacoes_compra, mapas_cotacao
--   compras             : notas_entrada, notas_fiscais, nota_fiscal_itens,
--                         produto_fornecedor_de_para
--   compras_fornecedores: fornecedores
--   comercial_pedidos   : pedidos_venda, contratos
--   comercial           : notas_saida
--   comercial_clientes  : clientes
--   parceiros (clientes, fornecedores e transportadoras num só cadastro, gravado por
--     várias telas): qualquer um de compras_fornecedores, comercial_clientes,
--     logistica ou bovinocultura.
--
-- Funções que escrevem nestas tabelas (processar_entrada_nfe, geração automática de
-- solicitação de compra, RPCs de compra de animais) já são SECURITY DEFINER e não
-- dependem das policies. Gatilhos de auditoria e de período aberto também.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE OR REPLACE FUNCTION pg_temp.aplica_rls(t text, modulos text[]) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE
    pol record;
    ten text := 'tenant_id = auth_helpers.get_auth_tenant()';
    saas text := 'auth_helpers.is_saas_admin()';
    m text;
    w text := '';
    d text := '';
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                    WHERE table_schema='public' AND table_name=t AND column_name='tenant_id') THEN
        RAISE EXCEPTION 'Tabela % sem tenant_id', t;
    END IF;
    FOREACH m IN ARRAY modulos LOOP
        w := w || CASE WHEN w = '' THEN '' ELSE ' OR ' END || format('public.fn_pode_modulo(%L,''write'')', m);
        d := d || CASE WHEN d = '' THEN '' ELSE ' OR ' END || format('public.fn_pode_modulo(%L,''delete'')', m);
    END LOOP;
    -- derruba TODAS as policies existentes (permissivas somam por OR e anulariam as novas)
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP
        EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, t);
    END LOOP;
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING ((%s) OR %s)', t||'_select', t, ten, saas);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (%s OR ((%s) AND (%s)))', t||'_insert', t, saas, ten, w);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (%s OR ((%s) AND (%s))) WITH CHECK (%s OR ((%s) AND (%s)))', t||'_update', t, saas, ten, w, saas, ten, w);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (%s OR ((%s) AND (%s)))', t||'_delete', t, saas, ten, d);
END
$f$;

DO $mig$
BEGIN
    PERFORM pg_temp.aplica_rls('pedidos_compra',       ARRAY['compras_pedidos']);
    PERFORM pg_temp.aplica_rls('solicitacoes_compra',  ARRAY['compras_pedidos']);
    PERFORM pg_temp.aplica_rls('mapas_cotacao',        ARRAY['compras_pedidos']);
    PERFORM pg_temp.aplica_rls('notas_entrada',        ARRAY['compras']);
    PERFORM pg_temp.aplica_rls('notas_fiscais',        ARRAY['compras']);
    PERFORM pg_temp.aplica_rls('nota_fiscal_itens',    ARRAY['compras']);
    PERFORM pg_temp.aplica_rls('produto_fornecedor_de_para', ARRAY['compras']);
    PERFORM pg_temp.aplica_rls('fornecedores',         ARRAY['compras_fornecedores']);
    PERFORM pg_temp.aplica_rls('pedidos_venda',        ARRAY['comercial_pedidos']);
    PERFORM pg_temp.aplica_rls('contratos',            ARRAY['comercial_pedidos']);
    PERFORM pg_temp.aplica_rls('notas_saida',          ARRAY['comercial']);
    PERFORM pg_temp.aplica_rls('clientes',             ARRAY['comercial_clientes']);
    PERFORM pg_temp.aplica_rls('parceiros',            ARRAY['compras_fornecedores','comercial_clientes','logistica','bovinocultura']);
END
$mig$;

NOTIFY pgrst, 'reload schema';
