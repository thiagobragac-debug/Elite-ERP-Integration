-- =============================================================================
-- Demais tabelas exigem permissão no servidor (onda 4 do hardening de RLS,
-- 2026-12-07)
--
-- Problema: estas tabelas só tinham RLS por tenant (policy PERMISSIVE
-- strict_global_tenant_isolation, fora das migrations, e <tabela>_tenant).
-- Qualquer usuário do tenant escrevia nelas pela API, sem a permissão do módulo.
-- (animais, pesagens, financeiro, administração, compras e comercial já foram
-- tratados nas migrations anteriores.)
--
-- Regra (espelha usePermissions.can; admin e SAAS_ADMIN têm passe livre):
--   SELECT -> tenant (leitura continua aberta: outros módulos leem estas tabelas);
--   INSERT/UPDATE -> 'write' no módulo; DELETE -> 'delete' no módulo.
--
-- Módulo por grupo (o mesmo que as migrations de nutrição, sanidade, romaneios,
-- pasto e reprodução já usam no servidor):
--   bovinocultura: lotes, pastos, reformas_pasto, reforma_etapas, dietas,
--     nutricao_animais, eventos_reprodutivos, protocolos, protocolos_reprodutivos,
--     protocolo_templates, sanidade, sanidade_animais, romaneios, custos_animal,
--     historico_movimentacao_animal
--   logistica: depositos, deposito_categorias_permitidas, produto_embalagens,
--     estoque_ncms, auditorias_estoque, auditoria_itens, saldos_estoque,
--     saldos_por_lote
--   logistica OU compras: produtos (Inventário e Notas de Entrada gravam)
--   logistica OU compras OU comercial: movimentacoes_estoque (Notas de Entrada e
--     de Saída gravam a movimentação)
--   frota: maquinas; frota_abastecimento: abastecimentos;
--     frota_manutencao: manutencao_frota
--   admin_config: fazendas, unidades
--   mercado: market_alerts
--   ninguém (só SAAS_ADMIN/service_role): saas_tenant_addons
--
-- FORA desta onda (precisam de lógica própria ou são de baixo risco): approval_queue,
-- banned_ips, user_views, categorias_sistema (catálogo criado por vários formulários),
-- perfis_usuario e profiles (travados por trigger, migration 20261206210000).
--
-- Funções e gatilhos que escrevem nestas tabelas e são SECURITY DEFINER não dependem
-- das policies; as INVOKER passam a exigir a mesma permissão do chamador.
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
    IF w = '' THEN w := 'false'; d := 'false'; END IF;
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
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['lotes','pastos','reformas_pasto','reforma_etapas','dietas','nutricao_animais',
        'eventos_reprodutivos','protocolos','protocolos_reprodutivos','protocolo_templates','sanidade',
        'sanidade_animais','romaneios','custos_animal','historico_movimentacao_animal'] LOOP
        PERFORM pg_temp.aplica_rls(t, ARRAY['bovinocultura']);
    END LOOP;

    FOREACH t IN ARRAY ARRAY['depositos','deposito_categorias_permitidas','produto_embalagens','estoque_ncms',
        'auditorias_estoque','auditoria_itens','saldos_estoque','saldos_por_lote'] LOOP
        PERFORM pg_temp.aplica_rls(t, ARRAY['logistica']);
    END LOOP;
    PERFORM pg_temp.aplica_rls('produtos', ARRAY['logistica','compras']);
    PERFORM pg_temp.aplica_rls('movimentacoes_estoque', ARRAY['logistica','compras','comercial']);

    PERFORM pg_temp.aplica_rls('maquinas', ARRAY['frota']);
    PERFORM pg_temp.aplica_rls('abastecimentos', ARRAY['frota_abastecimento']);
    PERFORM pg_temp.aplica_rls('manutencao_frota', ARRAY['frota_manutencao']);

    PERFORM pg_temp.aplica_rls('fazendas', ARRAY['admin_config']);
    PERFORM pg_temp.aplica_rls('unidades', ARRAY['admin_config']);
    PERFORM pg_temp.aplica_rls('market_alerts', ARRAY['mercado']);
    PERFORM pg_temp.aplica_rls('saas_tenant_addons', ARRAY[]::text[]);
END
$mig$;

NOTIFY pgrst, 'reload schema';
