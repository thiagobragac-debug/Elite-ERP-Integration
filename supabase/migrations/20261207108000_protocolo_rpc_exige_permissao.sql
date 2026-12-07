-- Protocolos: o servidor também exige a permissão do perfil (teste ao vivo 2026-12-06).
-- Com um usuário SOMENTE LEITURA, iniciar_protocolo_reprodutivo (chamada direto via supabase.rpc)
-- criava protocolo; a matriz de perfis só era avaliada no navegador. Mesmo padrão das RPCs de
-- romaneio (fn_pode_modulo). Só cobra com usuário logado (auth.uid() não nulo). Idempotente.
-- NUNCA aplicar com `supabase db push`; usar `supabase db query --linked -f`.
DO $patch$
DECLARE
    v_sig   CONSTANT text := 'public.iniciar_protocolo_reprodutivo(uuid,uuid,uuid,text,text,date,text,uuid,date,text,jsonb,uuid[])';
    v_def   text;
    v_pos   int;
    v_guard text := E'    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo(''bovinocultura'', ''write'') THEN\n'
                 || E'        RAISE EXCEPTION ''Acesso Negado: seu perfil não tem permissão para iniciar protocolos.'';\n'
                 || E'    END IF;\n';
BEGIN
    IF to_regprocedure('public.fn_pode_modulo(text,text)') IS NULL THEN
        RAISE EXCEPTION 'fn_pode_modulo não existe.';
    END IF;
    v_def := pg_get_functiondef(v_sig::regprocedure);
    IF position('fn_pode_modulo' IN v_def) > 0 THEN
        RAISE NOTICE 'já tem a guarda.';
        RETURN;
    END IF;
    v_pos := strpos(v_def, E'\nBEGIN\n');
    IF v_pos = 0 THEN RAISE EXCEPTION 'não achei o BEGIN da função.'; END IF;
    v_def := substr(v_def, 1, v_pos + 6) || v_guard || substr(v_def, v_pos + 7);
    EXECUTE v_def;
END
$patch$;
