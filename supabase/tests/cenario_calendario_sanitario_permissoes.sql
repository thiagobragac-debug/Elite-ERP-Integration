-- Permissões do calendário sanitário com usuário NÃO-admin (perfil simulado). Termina em RAISE (rollback).
-- Rodar: npx supabase db query --linked -f supabase/tests/cenario_calendario_sanitario_permissoes.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  p_leitura uuid := 'cccccccc-0000-4000-8000-0000000000f1';
  p_escrita uuid := 'cccccccc-0000-4000-8000-0000000000f2';
  p_nada    uuid := 'cccccccc-0000-4000-8000-0000000000f3';
  v_item uuid := 'cccccccc-0000-4000-8000-0000000000e9';
  v_res text := ''; v_n int; v_ok boolean;
BEGIN
  INSERT INTO perfis_usuario (id, tenant_id, nome, permissoes) VALUES
    (p_leitura, v_t, 'ZZ leitura', '{"bovinocultura":["read"]}'::jsonb),
    (p_escrita, v_t, 'ZZ escrita', '{"bovinocultura":["read","write"]}'::jsonb),
    (p_nada,    v_t, 'ZZ nada',    '{"financeiro":["read"]}'::jsonb);
  INSERT INTO calendario_sanitario (id, tenant_id, nome, titulo_busca) VALUES (v_item, v_t, 'ZZ item perm', 'zzperm');

  -- ── só leitura ──
  UPDATE profiles SET role = 'OPERADOR', perfil_id = p_leitura WHERE id = v_u;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT count(*) INTO v_n FROM calendario_sanitario WHERE id = v_item;
  v_res := v_res || E'\nP1 leitura enxerga o item: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  BEGIN PERFORM count(*) FROM sanidade_calendario_pendencias(30); v_res := v_res || E'\nP2 leitura consulta pendencias: OK';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nP2 leitura consulta pendencias: FALHA ' || SQLERRM; END;
  BEGIN INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca) VALUES (v_t, 'ZZ novo', 'zznovo');
        v_res := v_res || E'\nP3 leitura NAO cria item: FALHA';
  EXCEPTION WHEN insufficient_privilege THEN v_res := v_res || E'\nP3 leitura NAO cria item: OK'; END;
  UPDATE calendario_sanitario SET nome = 'ZZ mudou' WHERE id = v_item; GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\nP4 leitura NAO edita: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  DELETE FROM calendario_sanitario WHERE id = v_item; GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\nP5 leitura NAO remove: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  EXECUTE 'RESET ROLE';

  -- ── leitura + escrita (sem delete) ──
  UPDATE profiles SET perfil_id = p_escrita WHERE id = v_u;
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca) VALUES (v_t, 'ZZ novo2', 'zznovo2');
        v_res := v_res || E'\nP6 escrita cria item: OK';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nP6 escrita cria item: FALHA ' || SQLERRM; END;
  UPDATE calendario_sanitario SET observacao = 'x' WHERE id = v_item; GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\nP7 escrita edita: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  DELETE FROM calendario_sanitario WHERE id = v_item; GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\nP8 escrita (sem delete) NAO remove: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  EXECUTE 'RESET ROLE';

  -- ── sem permissão em bovinocultura ──
  UPDATE profiles SET perfil_id = p_nada WHERE id = v_u;
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN PERFORM count(*) FROM sanidade_calendario_pendencias(30); v_res := v_res || E'\nP9 sem permissao consulta pendencias: FALHA';
  EXCEPTION WHEN insufficient_privilege THEN v_res := v_res || E'\nP9 sem permissao NAO consulta pendencias: OK'; END;
  EXECUTE 'RESET ROLE';

  RAISE EXCEPTION 'SENTINELA%', v_res;
END $cenario$;
