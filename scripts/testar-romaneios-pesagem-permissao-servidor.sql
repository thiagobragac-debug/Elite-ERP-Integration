-- Valida no SERVIDOR a guarda de permissão 'bovinocultura' das RPCs de Romaneios e da
-- exclusão de pesagem. Nada persiste: termina com RAISE EXCEPTION (rollback total).
-- "NEGADO" = barrado por permissão do perfil; "passou" = passou da guarda (falha depois,
-- esperado, pois os argumentos são inexistentes).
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
    v_chamada TEXT;
    v_sql    TEXT;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', v_user::text, true);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);

    INSERT INTO public.perfis_usuario (tenant_id, nome, permissoes)
    VALUES (v_tenant, 'ZZ-TESTE-PERMISSAO-ROM (rollback)', '[]'::jsonb)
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

        FOR v_chamada, v_sql IN
            SELECT * FROM (VALUES
                ('romaneio criar (write)',    'SELECT public.process_romaneio_embarque(''{}''::jsonb, gen_random_uuid(), gen_random_uuid())::text'),
                ('romaneio editar (write)',   'SELECT public.update_romaneio_dados(gen_random_uuid(), gen_random_uuid(), ''{}''::jsonb)::text'),
                ('romaneio saida (write)',    'SELECT public.transit_romaneio(gen_random_uuid(), gen_random_uuid())::text'),
                ('romaneio concluir (write)', 'SELECT public.conclude_romaneio(gen_random_uuid(), ''x'', gen_random_uuid())::text'),
                ('romaneio cancelar (delete)','SELECT public.cancel_romaneio(gen_random_uuid(), gen_random_uuid(), ''x'')::text'),
                ('pesagem excluir (delete)',  'SELECT public.rpc_soft_delete_pesagem(gen_random_uuid(), ' || quote_literal(v_tenant) || '::uuid)::text')
            ) c(nome, sql)
        LOOP
            BEGIN
                EXECUTE v_sql INTO v_res;
                v_msg := CASE WHEN v_res ~* '(perfil|Sem permiss)' THEN 'NEGADO' ELSE 'passou' END;
            EXCEPTION WHEN OTHERS THEN
                v_msg := CASE WHEN SQLERRM ~* '(perfil n.o tem|Sem permiss)' THEN 'NEGADO'
                              ELSE 'passou (' || left(SQLERRM, 40) || ')' END;
            END;
            v_out := v_out || format(E'%-17s %-27s -> %s\n', v_nivel, v_chamada, v_msg);
        END LOOP;

        PERFORM set_config('role', 'postgres', true);
    END LOOP;

    RAISE EXCEPTION E'RESULTADO (tudo desfeito):\n%', v_out;
END $$;
