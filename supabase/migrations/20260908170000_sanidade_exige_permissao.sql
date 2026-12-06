-- =============================================================================
-- Sanidade: o servidor também exige a permissão do perfil (revisão 2026-12-06)
--
-- A matriz de permissões por perfil (profiles.perfil_id -> perfis_usuario.permissoes)
-- só era avaliada no navegador (usePermissions.can). Quem chamasse as RPCs de
-- sanidade direto (supabase.rpc) burlava a tela. Mesmo padrão de
-- 20260906150000_nutricao_estorno_exige_permissao.sql: usa public.fn_pode_modulo.
--
--   register_health_event       -> 'write'  em 'bovinocultura'
--   rpc_confirm_health_event    -> 'write'
--   rpc_delete_health_event     -> 'delete'
--   apply_health_protocol       -> herda (delega a register_health_event)
--
-- Só é cobrado quando há usuário logado (auth.uid() não nulo); chamadas internas
-- (service_role, jobs) seguem funcionando. Idempotente: se a função já contém a
-- guarda, não faz nada. Em vez de duplicar o corpo das funções (que já vivem nas
-- migrations 130000/140000), a guarda é inserida logo após o primeiro
-- BEGIN do corpo atual da função.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

DO $patch$
DECLARE
    r        RECORD;
    v_def    TEXT;
    v_guard  TEXT;
    v_pos    INT;
BEGIN
    IF to_regprocedure('public.fn_pode_modulo(text,text)') IS NULL THEN
        RAISE EXCEPTION 'fn_pode_modulo não existe; aplique antes 20260906150000.';
    END IF;

    FOR r IN
        SELECT * FROM (VALUES
            ('public.register_health_event(json,uuid,uuid)',   'write',  'registrar manejos sanitários'),
            ('public.rpc_confirm_health_event(uuid,uuid,uuid)', 'write',  'confirmar manejos sanitários'),
            ('public.rpc_delete_health_event(uuid,uuid)',       'delete', 'excluir manejos sanitários')
        ) AS t(assinatura, acao, descricao)
    LOOP
        v_def := pg_get_functiondef(r.assinatura::regprocedure);

        IF position('fn_pode_modulo' IN v_def) > 0 THEN
            RAISE NOTICE '% já tem a guarda de permissão.', r.assinatura;
            CONTINUE;
        END IF;

        v_guard := format(
            E'    -- Matriz de perfis também no servidor (só para usuário logado).\n'
            || E'    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo(''bovinocultura'', %L) THEN\n'
            || E'        RAISE EXCEPTION ''Acesso Negado: seu perfil não tem permissão para %s.'';\n'
            || E'    END IF;\n',
            r.acao, r.descricao);

        -- Insere a guarda logo depois do PRIMEIRO "BEGIN" (início do corpo da função).
        v_pos := strpos(v_def, E'\nBEGIN\n');
        IF v_pos = 0 THEN
            RAISE EXCEPTION 'Não achei o BEGIN do corpo de %.', r.assinatura;
        END IF;
        v_def := left(v_def, v_pos + 6) || v_guard || substr(v_def, v_pos + 7);
        EXECUTE v_def;
    END LOOP;
END
$patch$;
