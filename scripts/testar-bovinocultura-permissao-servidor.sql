-- Valida no SERVIDOR a guarda de permissão 'bovinocultura' das RPCs de Sanidade e Nutrição.
-- Nada persiste: termina com RAISE EXCEPTION (rollback total). Resultado na mensagem do erro.
-- "NEGADO" = barrado pela guarda; "passou" = passou da guarda e falhou/retornou depois (esperado,
-- pois os argumentos são inexistentes).
DO $$
DECLARE
    v_user   CONSTANT UUID := '4e46f198-1c90-4356-81cd-9a13492ff61c';
    v_tenant CONSTANT UUID := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_perfil UUID;
    v_out    TEXT := '';
    v_nivel  TEXT;
    v_perm   JSONB;
    v_msg    TEXT;
    v_res    TEXT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', v_user::text, true);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);

    INSERT INTO public.perfis_usuario (tenant_id, nome, permissoes)
    VALUES (v_tenant, 'ZZ-TESTE-PERMISSAO-BOV (rollback)', '[]'::jsonb)
    RETURNING id INTO v_perfil;
    UPDATE public.profiles SET role = 'OPERADOR', perfil_id = v_perfil WHERE id = v_user;

    FOR v_nivel, v_perm IN
        SELECT * FROM (VALUES
            ('sem bovinocultura', '{"logistica":["read","write","delete"]}'::jsonb),
            ('read',              '{"bovinocultura":["read"]}'::jsonb),
            ('read+write',        '{"bovinocultura":["read","write"]}'::jsonb),
            ('read+write+del',    '{"bovinocultura":["read","write","delete"]}'::jsonb)
        ) t(n, p)
    LOOP
        UPDATE public.perfis_usuario SET permissoes = v_perm WHERE id = v_perfil;
        PERFORM set_config('role', 'authenticated', true);

        -- 1) register_health_event (write)
        BEGIN
            v_res := public.register_health_event('[]'::json, v_tenant, gen_random_uuid())::text;
            v_msg := CASE WHEN v_res ILIKE '%Acesso Negado%' THEN 'NEGADO' ELSE 'passou' END;
        EXCEPTION WHEN OTHERS THEN
            v_msg := CASE WHEN SQLERRM LIKE 'Acesso Negado%' THEN 'NEGADO' ELSE 'passou (' || left(SQLERRM, 40) || ')' END;
        END;
        v_out := v_out || format(E'%-17s sanidade register -> %s\n', v_nivel, v_msg);

        -- 2) rpc_confirm_health_event (write)
        BEGIN
            v_res := public.rpc_confirm_health_event(gen_random_uuid(), v_tenant, gen_random_uuid())::text;
            v_msg := CASE WHEN v_res ILIKE '%Acesso Negado%' THEN 'NEGADO' ELSE 'passou' END;
        EXCEPTION WHEN OTHERS THEN
            v_msg := CASE WHEN SQLERRM LIKE 'Acesso Negado%' THEN 'NEGADO' ELSE 'passou (' || left(SQLERRM, 40) || ')' END;
        END;
        v_out := v_out || format(E'%-17s sanidade confirm  -> %s\n', v_nivel, v_msg);

        -- 3) rpc_delete_health_event (delete)
        BEGIN
            v_res := public.rpc_delete_health_event(gen_random_uuid(), v_tenant)::text;
            v_msg := CASE WHEN v_res ILIKE '%Acesso Negado%' THEN 'NEGADO' ELSE 'passou' END;
        EXCEPTION WHEN OTHERS THEN
            v_msg := CASE WHEN SQLERRM LIKE 'Acesso Negado%' THEN 'NEGADO' ELSE 'passou (' || left(SQLERRM, 40) || ')' END;
        END;
        v_out := v_out || format(E'%-17s sanidade delete   -> %s\n', v_nivel, v_msg);

        -- 4) estornar_trato (delete)
        BEGIN
            v_res := public.estornar_trato(v_tenant, gen_random_uuid(), 'teste')::text;
            v_msg := CASE WHEN v_res ILIKE '%Acesso Negado%' THEN 'NEGADO' ELSE 'passou' END;
        EXCEPTION WHEN OTHERS THEN
            v_msg := CASE WHEN SQLERRM LIKE 'Acesso Negado%' THEN 'NEGADO' ELSE 'passou (' || left(SQLERRM, 40) || ')' END;
        END;
        v_out := v_out || format(E'%-17s nutricao estorno  -> %s\n', v_nivel, v_msg);

        PERFORM set_config('role', 'postgres', true);
    END LOOP;

    RAISE EXCEPTION E'RESULTADO (tudo desfeito):\n%', v_out;
END $$;
