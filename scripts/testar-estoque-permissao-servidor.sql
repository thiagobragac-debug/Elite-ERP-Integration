-- Valida no SERVIDOR a guarda de permissão 'logistica' das RPCs de estoque.
-- Nada persiste: o bloco termina com RAISE EXCEPTION, que desfaz TUDO (perfil de teste,
-- troca de papel do usuário e qualquer movimentação). Resultado vem na mensagem do erro.
DO $$
DECLARE
    v_user   CONSTANT UUID := '4e46f198-1c90-4356-81cd-9a13492ff61c';
    v_tenant CONSTANT UUID := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_perfil UUID;
    v_out    TEXT := '';
    v_nivel  TEXT;
    v_perm   JSONB;
    v_msg    TEXT;
    v_res    JSONB;
BEGIN
    -- Simula o usuário logado e o papel 'authenticated' (como o PostgREST faz)
    PERFORM set_config('request.jwt.claim.sub', v_user::text, true);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
    PERFORM set_config('role', 'authenticated', true);

    v_out := v_out || format(E'auth.uid() = %s | current_user = %s\n', coalesce(auth.uid()::text, 'NULL'), current_user);

    -- Troca de papel/perfil feita como dono (antes de virar authenticated não dá: já virou).
    -- Por isso o RESET temporário do role abaixo.
    PERFORM set_config('role', 'postgres', true);
    INSERT INTO public.perfis_usuario (tenant_id, nome, permissoes)
    VALUES (v_tenant, 'ZZ-TESTE-PERMISSAO (rollback)', '[]'::jsonb)
    RETURNING id INTO v_perfil;
    UPDATE public.profiles SET role = 'OPERADOR', perfil_id = v_perfil WHERE id = v_user;

    FOR v_nivel, v_perm IN
        SELECT * FROM (VALUES
            ('sem logistica',  '{"bovinocultura":["read","write","delete"]}'::jsonb),
            ('read',           '{"logistica":["read"]}'::jsonb),
            ('read+write',     '{"logistica":["read","write"]}'::jsonb),
            ('read+write+del', '{"logistica":["read","write","delete"]}'::jsonb)
        ) t(n, p)
    LOOP
        UPDATE public.perfis_usuario SET permissoes = v_perm WHERE id = v_perfil;
        PERFORM set_config('role', 'authenticated', true);

        v_out := v_out || format(E'%-15s fn_pode_modulo write=%s delete=%s (uid=%s)\n', v_nivel,
            public.fn_pode_modulo('logistica','write'), public.fn_pode_modulo('logistica','delete'),
            coalesce(auth.uid()::text,'NULL'));

        BEGIN
            v_res := public.registrar_movimentacao_estoque('{}'::jsonb);
            v_msg := 'passou da guarda (retorno ' || left(coalesce(v_res::text,'null'), 40) || ')';
        EXCEPTION WHEN OTHERS THEN
            v_msg := CASE WHEN SQLERRM LIKE 'Acesso Negado%' THEN 'NEGADO' ELSE 'passou da guarda (' || left(SQLERRM, 50) || ')' END;
        END;
        v_out := v_out || format(E'%-15s registrar -> %s\n', v_nivel, v_msg);

        BEGIN
            v_res := public.estornar_movimentacao(gen_random_uuid(), v_tenant);
            v_msg := 'passou da guarda (retorno ' || left(coalesce(v_res::text,'null'), 40) || ')';
        EXCEPTION WHEN OTHERS THEN
            v_msg := CASE WHEN SQLERRM LIKE 'Acesso Negado%' THEN 'NEGADO' ELSE 'passou da guarda (' || left(SQLERRM, 50) || ')' END;
        END;
        v_out := v_out || format(E'%-15s estornar  -> %s\n', v_nivel, v_msg);

        PERFORM set_config('role', 'postgres', true);
    END LOOP;

    RAISE EXCEPTION E'RESULTADO (tudo desfeito):\n%', v_out;
END $$;
