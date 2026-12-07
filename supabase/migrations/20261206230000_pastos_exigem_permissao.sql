-- =============================================================================
-- Pastos: criar/editar/excluir passa a exigir permissão no servidor
-- (revisão 2026-12-06, tela /bovinocultura/pasto; depende de 20260906150000)
--
-- Antes: a política RLS "pastos_tenant" só confere o tenant, e a matriz de perfis
-- (profiles.perfil_id -> perfis_usuario.permissoes) era avaliada apenas no navegador
-- (usePermissions.can). Quem escrevesse direto na API contornava a tela.
--
-- Agora um gatilho confere public.fn_pode_modulo no mesmo padrão de sanidade/nutrição/romaneios:
--   INSERT e UPDATE  -> 'write'  em 'bovinocultura'
--   DELETE e exclusão lógica (deleted_at passando de NULL para valor) -> 'delete'
--
-- Só é cobrado com usuário logado (auth.uid() não nulo): service_role, jobs e RPCs internas
-- sem sessão seguem funcionando. Idempotente.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

DO $check$
BEGIN
    IF to_regprocedure('public.fn_pode_modulo(text,text)') IS NULL THEN
        RAISE EXCEPTION 'fn_pode_modulo não existe; aplique antes 20260906150000.';
    END IF;
END
$check$;

CREATE OR REPLACE FUNCTION public.trg_pastos_exige_permissao()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_acao TEXT;
    v_desc TEXT;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN COALESCE(NEW, OLD);
    END IF;

    IF TG_OP = 'DELETE' THEN
        v_acao := 'delete';
        v_desc := 'excluir pastos';
    ELSIF TG_OP = 'UPDATE' AND OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL THEN
        v_acao := 'delete';
        v_desc := 'excluir pastos';
    ELSE
        v_acao := 'write';
        v_desc := 'criar ou alterar pastos';
    END IF;

    IF NOT public.fn_pode_modulo('bovinocultura', v_acao) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para %.', v_desc;
    END IF;

    RETURN COALESCE(NEW, OLD);
END
$$;

DROP TRIGGER IF EXISTS trg_pastos_exige_permissao ON public.pastos;
CREATE TRIGGER trg_pastos_exige_permissao
    BEFORE INSERT OR UPDATE OR DELETE ON public.pastos
    FOR EACH ROW EXECUTE FUNCTION public.trg_pastos_exige_permissao();
