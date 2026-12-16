-- PCT-32 REP-13: parâmetro por fazenda. Rodar SEMPRE dentro de BEGIN ... ROLLBACK (termina em RAISE).
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c'; v_a numeric; v_b numeric; v_c numeric; v_res text := '';
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  v_a := fn_pecuaria_parametro(v_t, 'diasAlertaPartoProximo', 1, 60, 15);
  UPDATE fazendas SET configuracoes = jsonb_set(COALESCE(configuracoes, '{}'::jsonb), '{pecuaria,diasAlertaPartoProximo}', '"40"') WHERE id = v_f;
  v_b := fn_pecuaria_parametro(v_t, 'diasAlertaPartoProximo', 1, 60, 15, v_f);
  v_c := fn_pecuaria_parametro(v_t, 'diasAlertaPartoProximo', 1, 60, 15, NULL);
  v_res := v_res || CASE WHEN v_b = 40 THEN 'OK' ELSE 'FALHA ' || v_b END || ' fazenda escolhida usa o valor dela' || E'\n';
  v_res := v_res || CASE WHEN fn_pecuaria_parametro(v_t, 'chaveInexistenteZZ', 1, 60, 15, v_f) = 15 THEN 'OK' ELSE 'FALHA' END || ' sem valor cai no padrão' || E'\n';
  v_a := fn_pecuaria_parametro(v_t, 'diasAlertaPartoProximo', 1, 60, 15);
  v_res := v_res || CASE WHEN v_c = v_a THEN 'OK' ELSE 'FALHA' END || ' sem fazenda = comportamento antigo (' || v_a || ')' || E'\n';
  v_res := v_res || CASE WHEN has_function_privilege('anon', 'public.fn_pecuaria_parametro(uuid,text,numeric,numeric,numeric,uuid)', 'EXECUTE') THEN 'FALHA' ELSE 'OK' END || ' anon não executa a sobrecarga' || E'\n';
  v_res := v_res || CASE WHEN (reproducao_painel(v_f, NULL, false, 5, 0, NULL, NULL)) IS NOT NULL THEN 'OK' ELSE 'FALHA' END || ' reproducao_painel segue funcionando' || E'\n';
  RAISE EXCEPTION E'RESULTADO (rollback)\n%', v_res;
END
$cenario$;
