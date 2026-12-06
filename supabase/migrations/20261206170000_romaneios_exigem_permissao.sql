-- =============================================================================
-- Romaneios: o servidor também exige a permissão do perfil (revisão 2026-12-06)
--
-- A matriz de permissões (profiles.perfil_id -> perfis_usuario.permissoes) só era
-- avaliada no navegador (usePermissions.can). Testado com um usuário somente
-- leitura: ele conseguia criar, colocar em trânsito e cancelar romaneios chamando
-- as RPCs direto (supabase.rpc). Mesmo padrão de
-- 20260908170000_sanidade_exige_permissao.sql (usa public.fn_pode_modulo):
--
--   process_romaneio_embarque -> 'write'  em 'bovinocultura'
--   update_romaneio_dados     -> 'write'
--   transit_romaneio          -> 'write'
--   conclude_romaneio         -> 'write'
--   cancel_romaneio           -> 'delete'  (igual ao botão "Cancelar" da tela)
--
-- Só é cobrado quando há usuário logado (auth.uid() não nulo); chamadas internas
-- (service_role, jobs) seguem funcionando. Idempotente: se a função já contém a
-- guarda, não faz nada.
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
            ('public.process_romaneio_embarque(jsonb,uuid,uuid)', 'write',  'criar romaneios'),
            ('public.update_romaneio_dados(uuid,uuid,jsonb)',      'write',  'editar romaneios'),
            ('public.transit_romaneio(uuid,uuid)',                 'write',  'confirmar a saída de romaneios'),
            ('public.conclude_romaneio(uuid,text,uuid)',           'write',  'concluir romaneios'),
            ('public.cancel_romaneio(uuid,uuid,text)',             'delete', 'cancelar romaneios')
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

NOTIFY pgrst, 'reload schema';
