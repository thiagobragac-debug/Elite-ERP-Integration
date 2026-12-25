-- PCT-32 REP-23: ficha reprodutiva. Rodar SEMPRE dentro de BEGIN ... ROLLBACK (termina em RAISE).
-- Ensaio: concatenar o corpo da migration 20270404110000 (sem BEGIN/COMMIT) antes deste bloco.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c'; v_m uuid; v_p uuid; v_c1 uuid; v_c2 uuid; v_j jsonb; v_res text := '';
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual)
    VALUES (v_t, v_f, 'ZZ32-FM', 'F', 'ATIVO', 'Nelore', public.fn_hoje_tenant() - 1500, 400) RETURNING id INTO v_m;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual)
    VALUES (v_t, v_f, 'ZZ32-FT', 'M', 'ATIVO', 'Nelore', public.fn_hoje_tenant() - 1500, 600) RETURNING id INTO v_p;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual, mae_id, pai_id, peso_desmama)
    VALUES (v_t, v_f, 'ZZ32-FC1', 'M', 'ATIVO', 'Nelore', public.fn_hoje_tenant() - 700, 250, v_m, v_p, 190) RETURNING id INTO v_c1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual, mae_brinco, pai_brinco, peso_desmama)
    VALUES (v_t, v_f, 'ZZ32-FC2', 'F', 'ATIVO', 'Nelore', public.fn_hoje_tenant() - 300, 150, 'ZZ32-FM', 'ZZ32-FT', 170) RETURNING id INTO v_c2;
  -- parto há 700 dias, parto há 300 dias (IEP 400), cobertura há 150 (touro FT) e toque prenha há 100
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, resultado, status) VALUES
    (v_t, v_f, v_m, 'Parto', public.fn_hoje_tenant() - 700, 'Normal', 'completed'),
    (v_t, v_f, v_m, 'Parto', public.fn_hoje_tenant() - 300, 'Normal', 'completed'),
    (v_t, v_f, v_m, 'IATF', public.fn_hoje_tenant() - 150, 'P', 'completed');
  UPDATE eventos_reprodutivos SET touro_animal_id = v_p WHERE animal_id = v_m AND tipo_evento = 'IATF';
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, resultado, status, dias_gestacao)
    VALUES (v_t, v_f, v_m, 'Palpação', public.fn_hoje_tenant() - 100, 'Prenha', 'completed', 50);
  v_j := animal_ficha_reprodutiva(v_m);
  v_res := v_res || CASE WHEN v_j->>'situacao' = 'PRENHA' THEN 'OK' ELSE 'FALHA ' || (v_j->>'situacao') END || ' situacao prenha' || E'\n';
  v_res := v_res || CASE WHEN (v_j->>'partos')::int = 2 AND (v_j->>'iep_ultimo_dias')::int = 400 THEN 'OK' ELSE 'FALHA ' || v_j::text END || ' 2 partos e IEP 400' || E'\n';
  v_res := v_res || CASE WHEN (v_j->>'dias_em_aberto')::int = 150 THEN 'OK' ELSE 'FALHA ' || (v_j->>'dias_em_aberto') END || ' dias em aberto parto->cobertura fertil (300-150)' || E'\n';
  v_res := v_res || CASE WHEN jsonb_array_length(v_j->'crias') = 2 AND (v_j->>'kg_desmamados')::numeric = 360 THEN 'OK' ELSE 'FALHA ' || (v_j->'crias')::text END || ' 2 crias (por id e por brinco) e 360 kg desmamados' || E'\n';
  v_res := v_res || CASE WHEN (v_j->>'previsao_parto')::date = public.fn_hoje_tenant() - 150 + 290 THEN 'OK' ELSE 'FALHA ' || (v_j->>'previsao_parto') END || ' previsao = cobertura + 290 (Nelore)' || E'\n';
  v_j := animal_ficha_reprodutiva(v_p);
  v_res := v_res || CASE WHEN v_j->>'tipo' = 'MACHO' AND (v_j#>>'{monta,coberturas}')::int = 1 AND (v_j#>>'{monta,prenhas}')::int = 1 AND jsonb_array_length(v_j->'filhos') = 2 THEN 'OK' ELSE 'FALHA ' || v_j::text END || ' touro: 1 cobertura prenha e 2 filhos' || E'\n';
  v_res := v_res || CASE WHEN has_function_privilege('anon', 'public.animal_ficha_reprodutiva(uuid)', 'EXECUTE') THEN 'FALHA' ELSE 'OK' END || ' anon sem acesso' || E'\n';
  RAISE EXCEPTION E'RESULTADO (rollback)\n%', v_res;
END
$cenario$;
