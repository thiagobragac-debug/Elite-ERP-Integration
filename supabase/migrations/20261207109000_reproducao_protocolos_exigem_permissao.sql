-- =============================================================================
-- Reprodução/Protocolos: gravação direta nas tabelas passa a exigir permissão no servidor
-- (teste ao vivo 2026-12-06/07 com usuário SOMENTE LEITURA; depende de 20260906150000)
--
-- Antes: as políticas RLS só conferem o tenant; a matriz de perfis
-- (profiles.perfil_id -> perfis_usuario.permissoes) era avaliada só no navegador. Com um usuário
-- só de leitura, PATCH/POST/DELETE direto na API alterava protocolos, etapas, animais do protocolo,
-- eventos reprodutivos e sanidade. Mesmo padrão de 20261206230000_pastos_exigem_permissao.sql:
--   INSERT e UPDATE                          -> 'write'  em 'bovinocultura'
--   DELETE e exclusão lógica (deleted_at)    -> 'delete'
--   exceção: descartar evento AGENDADO de protocolo (pulo de animal na execução da etapa) -> 'write'
--
-- Só é cobrado com usuário logado (auth.uid() não nulo): service_role, jobs e RPCs sem sessão
-- seguem funcionando. Idempotente.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: supabase db query --linked -f <este arquivo>
-- =============================================================================

DO $check$
BEGIN
    IF to_regprocedure('public.fn_pode_modulo(text,text)') IS NULL THEN
        RAISE EXCEPTION 'fn_pode_modulo não existe; aplique antes 20260906150000.';
    END IF;
END
$check$;

CREATE OR REPLACE FUNCTION public.trg_reproducao_exige_permissao()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_acao  TEXT := 'write';
    v_desc  TEXT := 'criar ou alterar registros de reprodução';
    v_old   JSONB;
    v_new   JSONB;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN COALESCE(NEW, OLD);
    END IF;

    IF TG_OP = 'DELETE' THEN
        v_acao := 'delete';
    ELSIF TG_OP = 'UPDATE' THEN
        v_old := to_jsonb(OLD);
        v_new := to_jsonb(NEW);
        -- exclusão lógica: deleted_at passando de NULL para valor (nem toda tabela tem a coluna)
        IF (v_old->>'deleted_at') IS NULL AND (v_new->>'deleted_at') IS NOT NULL THEN
            v_acao := 'delete';
            -- descartar evento agendado de protocolo (pulo de animal) conta como escrita
            IF TG_TABLE_NAME = 'eventos_reprodutivos'
               AND (v_old->>'protocolo_etapa_id') IS NOT NULL
               AND COALESCE(v_old->>'status', '') <> 'completed' THEN
                v_acao := 'write';
            END IF;
        END IF;
    END IF;

    IF v_acao = 'delete' THEN
        v_desc := 'excluir registros de reprodução';
    END IF;

    IF NOT public.fn_pode_modulo('bovinocultura', v_acao) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para %.', v_desc;
    END IF;

    RETURN COALESCE(NEW, OLD);
END
$$;

DROP TRIGGER IF EXISTS trg_exige_permissao ON public.protocolos_reprodutivos;
CREATE TRIGGER trg_exige_permissao BEFORE INSERT OR UPDATE OR DELETE ON public.protocolos_reprodutivos
    FOR EACH ROW EXECUTE FUNCTION public.trg_reproducao_exige_permissao();

DROP TRIGGER IF EXISTS trg_exige_permissao ON public.protocolo_etapas;
CREATE TRIGGER trg_exige_permissao BEFORE INSERT OR UPDATE OR DELETE ON public.protocolo_etapas
    FOR EACH ROW EXECUTE FUNCTION public.trg_reproducao_exige_permissao();

DROP TRIGGER IF EXISTS trg_exige_permissao ON public.protocolo_animais;
CREATE TRIGGER trg_exige_permissao BEFORE INSERT OR UPDATE OR DELETE ON public.protocolo_animais
    FOR EACH ROW EXECUTE FUNCTION public.trg_reproducao_exige_permissao();

DROP TRIGGER IF EXISTS trg_exige_permissao ON public.eventos_reprodutivos;
CREATE TRIGGER trg_exige_permissao BEFORE INSERT OR UPDATE OR DELETE ON public.eventos_reprodutivos
    FOR EACH ROW EXECUTE FUNCTION public.trg_reproducao_exige_permissao();

DROP TRIGGER IF EXISTS trg_exige_permissao ON public.sanidade;
CREATE TRIGGER trg_exige_permissao BEFORE INSERT OR UPDATE OR DELETE ON public.sanidade
    FOR EACH ROW EXECUTE FUNCTION public.trg_reproducao_exige_permissao();
