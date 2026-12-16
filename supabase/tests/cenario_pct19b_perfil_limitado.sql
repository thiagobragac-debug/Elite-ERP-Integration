-- PCT-19b: usuário de perfil limitado nas rotinas de lote e pasto (tenant QA COMPRAS). Termina em RAISE: nada fica.
-- Troca, só dentro da transação, as permissões do perfil "QA Compras Leitura" e testa como ele, depois de 20270302* e 20270311100000:
--   sem pastos / pastos só leitura / pastos com escrita / pastos com escrita sem Frota (horas de máquina).
--   npx supabase db query --linked -f supabase/tests/cenario_pct19b_perfil_limitado.sql
DO $cenario$
DECLARE
  v_t uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';
  v_u uuid := '7ce7c9f0-3c56-4eac-8c32-e651e6c9e466';
  v_perfil uuid; v_f uuid; v_pa uuid; v_pb uuid; v_l uuid; v_a1 uuid; v_a2 uuid; v_maq uuid; v_mj uuid;
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_res text := ''; v_ok int := 0; v_falha int := 0; v_n int; r record; v_passou boolean; v_erro text; v_j jsonb;
BEGIN
  SELECT perfil_id INTO v_perfil FROM profiles WHERE id = v_u;
  SELECT id INTO v_f FROM fazendas WHERE tenant_id = v_t ORDER BY created_at LIMIT 1;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (v_t, v_f, 'ZZ19 LP A', 10, 5, 'grazing') RETURNING id INTO v_pa;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (v_t, v_f, 'ZZ19 LP B', 10, 5, 'grazing') RETURNING id INTO v_pb;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, pasto_id) VALUES (v_t, v_f, 'ZZ19 LP', 'ATIVO', v_pa) RETURNING id INTO v_l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, lote_id, pasto_id) VALUES (v_t, v_f, 'ZZ19-LP1', 'M', 'ATIVO', 450, v_l, v_pa) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (v_t, v_f, 'ZZ19-LP2', 'M', 'ATIVO', 450) RETURNING id INTO v_a2;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, status) VALUES (v_t, v_f, 'ZZ19 LP Trator', 'Trator', 'Horímetro', 'active') RETURNING id INTO v_maq;
  -- um manejo existente (criado como dono, sem passar pela matriz) para o teste de estorno
  PERFORM set_config('request.jwt.claims', '', true);
  UPDATE perfis_usuario SET permissoes = '{"bovinocultura_pastos":["read","write"],"frota":["read","write"]}'::jsonb WHERE id = v_perfil;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  v_j := registrar_manejo_pasto(jsonb_build_object('tenant_id', v_t, 'pasto_id', v_pa, 'tipo', 'ROCADA', 'data_manejo', v_hoje - 2));
  v_mj := (v_j->>'manejo_id')::uuid;
  IF v_mj IS NULL THEN RAISE EXCEPTION 'preparo falhou: %', v_j; END IF;

  FOR r IN SELECT * FROM (VALUES
      -- rótulo, permissões, mexer em pasto (manejo/mover/estornar), apontar máquina, associar a lote
      ('sem pastos',            '{"bovinocultura_lotes":["read","write"]}'::jsonb,                                                       false, false, true),
      ('pastos só leitura',     '{"bovinocultura_pastos":["read"],"bovinocultura_lotes":["read","write"]}'::jsonb,                       false, false, true),
      ('pastos com escrita',    '{"bovinocultura_pastos":["read","write"],"bovinocultura_lotes":["read"]}'::jsonb,                      true,  false, false),
      ('pastos + frota',        '{"bovinocultura_pastos":["read","write"],"frota":["read","write"],"bovinocultura_lotes":["read","write"]}'::jsonb, true, true, true)
    ) AS x(rotulo, perm, pasto, frota, lote) LOOP
    PERFORM set_config('request.jwt.claims', '', true);
    UPDATE perfis_usuario SET permissoes = r.perm WHERE id = v_perfil;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);

    FOR v_n IN 1..6 LOOP
      v_passou := true; v_erro := '';
      BEGIN
        CASE v_n
          WHEN 1 THEN v_j := registrar_manejo_pasto(jsonb_build_object('tenant_id', v_t, 'pasto_id', v_pb, 'tipo', 'ROCADA', 'data_manejo', v_hoje));
          WHEN 2 THEN v_j := registrar_manejo_pasto(jsonb_build_object('tenant_id', v_t, 'pasto_id', v_pb, 'tipo', 'ROCADA', 'data_manejo', v_hoje, 'maquina_id', v_maq, 'horas_maquina', 2));
          WHEN 3 THEN v_j := estornar_manejo_pasto(v_mj, 'ZZ19 perfil');
          WHEN 4 THEN v_j := mover_animais_de_pasto('ZZ19-lp-' || r.rotulo, v_t, ARRAY[v_a1], v_pa, v_pb, v_hoje, 'Rotação de Pastejo');
          WHEN 5 THEN v_j := mover_lote_de_pasto(v_l, v_pb, v_hoje, 'Rotação de Pastejo');
          WHEN 6 THEN v_j := assign_animals(ARRAY[v_a2], v_l, v_hoje, 'Reagrupamento', v_t, v_u);
        END CASE;
        IF v_j IS NOT NULL AND (v_j->>'success') IS NOT NULL AND NOT (v_j->>'success')::boolean THEN
          v_passou := false; v_erro := coalesce(v_j->>'error', '');
        END IF;
        RAISE EXCEPTION 'desfaz' USING ERRCODE = 'ZZ019';
      EXCEPTION WHEN SQLSTATE 'ZZ019' THEN NULL;
                WHEN OTHERS THEN v_passou := false; v_erro := SQLERRM;
      END;
      IF v_passou = (CASE WHEN v_n IN (1, 3, 4, 5) THEN r.pasto WHEN v_n = 2 THEN (r.pasto AND r.frota) ELSE r.lote END)
         AND (v_passou OR v_erro ILIKE '%não tem permissão%' OR v_erro ILIKE '%acesso negado%' OR v_erro ILIKE '%permissão%') THEN
        v_ok := v_ok + 1;
      ELSE
        v_falha := v_falha + 1;
        v_res := v_res || format(E'\nFALHA %s / ação %s: passou=%s %s', r.rotulo, v_n, v_passou, v_erro);
      END IF;
    END LOOP;
  END LOOP;
  RAISE EXCEPTION E'RESULTADO perfil limitado (lote e pasto): % OK, % FALHA (rollback)%', v_ok, v_falha, v_res;
END
$cenario$;
