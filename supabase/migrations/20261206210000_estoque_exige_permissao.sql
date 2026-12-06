-- =============================================================================
-- Estoque: o servidor também exige a permissão do perfil (2026-12-06)
--
-- A matriz de perfis chama o módulo de "Estoque & Armazéns" de 'logistica'
-- (ProfileForm: read/write/delete). Até aqui só a tela (e nem ela) a consultava:
-- quem chamasse as RPCs direto (supabase.rpc) lançava e estornava saldo sem perfil.
-- Mesmo padrão de 20260908170000_sanidade_exige_permissao.sql (usa fn_pode_modulo).
--
--   registrar_movimentacao_estoque(jsonb)  -> 'write'  em 'logistica'
--   estornar_movimentacao(uuid, uuid)      -> 'delete' em 'logistica'
--
-- Só é cobrado quando há usuário logado (auth.uid() não nulo); service_role/jobs
-- seguem funcionando. Idempotente: se a função já contém a guarda, não faz nada.
-- Depende de 20260906150000 (fn_pode_modulo) e de 20261206150000 (corpo atual das RPCs).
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
            ('public.registrar_movimentacao_estoque(jsonb)', 'write',  'lançar movimentações de estoque'),
            ('public.estornar_movimentacao(uuid,uuid)',      'delete', 'estornar movimentações de estoque')
        ) AS t(assinatura, acao, descricao)
    LOOP
        v_def := pg_get_functiondef(r.assinatura::regprocedure);

        IF position('fn_pode_modulo' IN v_def) > 0 THEN
            RAISE NOTICE '% já tem a guarda de permissão.', r.assinatura;
            CONTINUE;
        END IF;

        v_guard := format(
            E'    -- Matriz de perfis também no servidor (só para usuário logado).\n'
            || E'    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo(''logistica'', %L) THEN\n'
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
