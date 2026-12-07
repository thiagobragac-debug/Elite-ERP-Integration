-- Confinamento: alterar currais exige a permissão do módulo no SERVIDOR.
--
-- Antes: a única proteção era o isolamento por tenant (políticas ALL). Um usuário com
-- perfil de SOMENTE LEITURA conseguia, pela API, criar, encerrar (UPDATE) e excluir currais
-- — a tela escondia os botões, o banco aceitava. Verificado ao vivo com um usuário
-- descartável (pode_write = false): UPDATE e DELETE em `confinamento` passaram.
--
-- Agora (mesmo padrão da pesagem/estoque/pastos, via fn_pode_modulo):
--   SELECT : tenant + não excluído (leitura continua liberada a quem lê o módulo).
--   INSERT : tenant + 'write'.
--   UPDATE : tenant + 'write' (inclui encerrar ciclo e a exclusão lógica da tela).
--   DELETE : tenant + 'delete'.
-- SAAS_ADMIN mantém o acesso total.
--
-- NÃO cobre `animais` (políticas amplas, usadas por vários módulos): item separado.

DO $guard$
BEGIN
    IF to_regprocedure('public.fn_pode_modulo(text,text)') IS NULL THEN
        RAISE EXCEPTION 'fn_pode_modulo não existe; aplique antes 20260906150000_nutricao_estorno_exige_permissao.sql.';
    END IF;
END
$guard$;

ALTER TABLE public.confinamento ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "confinamento_tenant" ON public.confinamento;
DROP POLICY IF EXISTS "strict_global_tenant_isolation" ON public.confinamento;
DROP POLICY IF EXISTS "confinamento_select" ON public.confinamento;
DROP POLICY IF EXISTS "confinamento_insert" ON public.confinamento;
DROP POLICY IF EXISTS "confinamento_update" ON public.confinamento;
DROP POLICY IF EXISTS "confinamento_delete" ON public.confinamento;

CREATE POLICY "confinamento_select" ON public.confinamento
    FOR SELECT
    USING (
        (tenant_id = auth_helpers.get_auth_tenant() AND deleted_at IS NULL)
        OR auth_helpers.is_saas_admin()
    );

CREATE POLICY "confinamento_insert" ON public.confinamento
    FOR INSERT
    WITH CHECK (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND public.fn_pode_modulo('bovinocultura', 'write'))
        OR auth_helpers.is_saas_admin()
    );

-- A exclusão lógica da tela é um UPDATE (deleted_at/status): o WITH CHECK não exige
-- deleted_at nulo, senão ela seria barrada.
CREATE POLICY "confinamento_update" ON public.confinamento
    FOR UPDATE
    USING (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND deleted_at IS NULL
         AND public.fn_pode_modulo('bovinocultura', 'write'))
        OR auth_helpers.is_saas_admin()
    )
    WITH CHECK (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND public.fn_pode_modulo('bovinocultura', 'write'))
        OR auth_helpers.is_saas_admin()
    );

CREATE POLICY "confinamento_delete" ON public.confinamento
    FOR DELETE
    USING (
        (tenant_id = auth_helpers.get_auth_tenant()
         AND public.fn_pode_modulo('bovinocultura', 'delete'))
        OR auth_helpers.is_saas_admin()
    );

NOTIFY pgrst, 'reload schema';
