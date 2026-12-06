-- =============================================================================
-- Nutrição: lançar trato passa a exigir permissão de escrita no servidor
-- (revisão 2026-12-06, 5ª parte; depende de 20260906150000 e 20260906140000)
--
-- A matriz de permissões por perfil (profiles.perfil_id -> perfis_usuario.permissoes)
-- só era avaliada no navegador (usePermissions.can). Quem chamasse
-- supabase.rpc('apply_nutrition_feed') direto burlava a tela e baixava estoque
-- sem ter permissão de escrita. Mesmo padrão das migrations de sanidade/romaneios:
-- usa public.fn_pode_modulo.
--
--   apply_nutrition_feed(json, uuid, uuid, text) -> 'write' em 'bovinocultura'
--
-- Só é cobrado quando há usuário logado (auth.uid() não nulo); chamadas internas
-- (service_role, jobs) seguem funcionando. Idempotente: se a função já contém a
-- guarda, não faz nada. Em vez de duplicar o corpo da função (que vive na
-- migration 20260906140000), a guarda é inserida logo após o primeiro BEGIN do
-- corpo atual.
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
            ('public.apply_nutrition_feed(json,uuid,uuid,text)', 'write', 'lançar tratos de nutrição')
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
