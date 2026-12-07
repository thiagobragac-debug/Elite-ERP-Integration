-- Animais: alterar animais exige a permissão do módulo no SERVIDOR.
--
-- Antes: as políticas `animais_tenant` e `strict_global_tenant_isolation` (ALL) só isolavam
-- por tenant. Um usuário com perfil de SOMENTE LEITURA conseguia, pela API, criar, alterar
-- (peso, lote, status...) e excluir animais — a tela escondia os botões, o banco aceitava.
-- Verificado ao vivo com usuário descartável (pode_write = false): UPDATE em `animais` passou.
--
-- Agora, por comando (fn_pode_modulo, mesmo padrão de pesagens/confinamento/estoque):
--   SELECT : tenant (inalterado: a leitura do módulo segue por tenant, sem filtro de excluídos,
--            como era — o histórico lê animais excluídos).
--   INSERT : tenant + 'write'.
--   UPDATE : tenant + 'write' (inclui exclusão lógica: status/deleted_at; movimentar lote/pasto).
--   DELETE : tenant + 'delete'.
-- SAAS_ADMIN mantém acesso total.
--
-- Funções SECURITY DEFINER (romaneio, processos internos) NÃO são afetadas: o dono da função
-- ignora RLS. Só o acesso direto pela API de quem não tem a permissão é barrado.

DO $guard$
BEGIN
    IF to_regprocedure('public.fn_pode_modulo(text,text)') IS NULL THEN
        RAISE EXCEPTION 'fn_pode_modulo não existe; aplique antes 20260906150000_nutricao_estorno_exige_permissao.sql.';
    END IF;
END
$guard$;

ALTER TABLE public.animais ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "animais_tenant" ON public.animais;
DROP POLICY IF EXISTS "strict_global_tenant_isolation" ON public.animais;
DROP POLICY IF EXISTS "animais_select" ON public.animais;
DROP POLICY IF EXISTS "animais_insert" ON public.animais;
DROP POLICY IF EXISTS "animais_update" ON public.animais;
DROP POLICY IF EXISTS "animais_delete" ON public.animais;

CREATE POLICY "animais_select" ON public.animais
    FOR SELECT
    USING (
        tenant_id = auth_helpers.get_auth_tenant()
        OR auth_helpers.is_saas_admin()
    );

CREATE POLICY "animais_insert" ON public.animais
    FOR INSERT
    WITH CHECK (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND public.fn_pode_modulo('bovinocultura', 'write'))
        OR auth_helpers.is_saas_admin()
    );

CREATE POLICY "animais_update" ON public.animais
    FOR UPDATE
    USING (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND public.fn_pode_modulo('bovinocultura', 'write'))
        OR auth_helpers.is_saas_admin()
    )
    WITH CHECK (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND public.fn_pode_modulo('bovinocultura', 'write'))
        OR auth_helpers.is_saas_admin()
    );

CREATE POLICY "animais_delete" ON public.animais
    FOR DELETE
    USING (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND public.fn_pode_modulo('bovinocultura', 'delete'))
        OR auth_helpers.is_saas_admin()
    );

NOTIFY pgrst, 'reload schema';
