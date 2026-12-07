-- Valida no SERVIDOR (RLS) a permissão 'bovinocultura' para INSERIR e EDITAR pesagem.
-- Nada persiste: termina com RAISE EXCEPTION (rollback total).
-- Usa uma pesagem real como molde: copia (INSERT) e atualiza (UPDATE) dentro da transação.
DO $$
DECLARE
    v_user   CONSTANT UUID := '4e46f198-1c90-4356-81cd-9a13492ff61c';
    v_tenant CONSTANT UUID := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_perfil UUID;
    v_out    TEXT := '';
    v_nivel  TEXT;
    v_perm   JSONB;
    v_row    JSONB;
    v_id     UUID;
    v_animal UUID;
    v_fazenda UUID;
    v_n      INT;
    v_i      INT := 0;
    v_msg    TEXT;
BEGIN
    -- molde criado aqui (como dono do banco, dentro da transação que será desfeita)
    SELECT a.id, a.fazenda_id INTO v_animal, v_fazenda FROM public.animais a
     WHERE a.tenant_id = v_tenant LIMIT 1;
    IF v_animal IS NULL THEN RAISE EXCEPTION 'sem animal para o molde'; END IF;
    INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem)
    VALUES (v_tenant, v_fazenda, v_animal, 400, CURRENT_DATE)
    RETURNING id INTO v_id;
    SELECT to_jsonb(p) INTO v_row FROM public.pesagens p WHERE p.id = v_id;

    PERFORM set_config('request.jwt.claim.sub', v_user::text, true);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);

    INSERT INTO public.perfis_usuario (tenant_id, nome, permissoes)
    VALUES (v_tenant, 'ZZ-TESTE-PESAGEM-IU (rollback)', '[]'::jsonb)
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

        BEGIN
            INSERT INTO public.pesagens
            SELECT (jsonb_populate_record(null::public.pesagens,
                    v_row || jsonb_build_object('id', gen_random_uuid(),
                        'data_pesagem', (CURRENT_DATE - (1 + v_i))::text))).*;
            v_i := v_i + 1;
            v_msg := 'PASSOU';
        EXCEPTION WHEN OTHERS THEN
            v_msg := 'NEGADO (' || left(SQLERRM, 60) || ')';
        END;
        v_out := v_out || format(E'%-17s inserir pesagem -> %s\n', v_nivel, v_msg);

        BEGIN
            UPDATE public.pesagens SET tenant_id = tenant_id WHERE id = v_id;
            GET DIAGNOSTICS v_n = ROW_COUNT;
            v_msg := CASE WHEN v_n > 0 THEN 'PASSOU' ELSE 'NEGADO (0 linhas)' END;
        EXCEPTION WHEN OTHERS THEN
            v_msg := 'NEGADO (' || left(SQLERRM, 60) || ')';
        END;
        v_out := v_out || format(E'%-17s editar pesagem  -> %s\n', v_nivel, v_msg);

        PERFORM set_config('role', 'postgres', true);
    END LOOP;

    RAISE EXCEPTION E'RESULTADO (tudo desfeito):\n%', v_out;
END $$;
