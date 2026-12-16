-- PCT-31 (REB-33/35) — cenário: carência de adubação por manejo e pesagem de desmama com tipo DESMAMA.
-- Termina em RAISE EXCEPTION (desfaz tudo sozinho, sem BEGIN), depois da migration 20270323210000 (ver cabeçalho dela). Prefixo ZZ31AD.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  P uuid; a1 uuid; a2 uuid; cria uuid; j jsonb; m1 uuid; m2 uuid; d int; tp text; ok boolean;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, F, 'ZZ31AD PA', 10, 20, 'grazing') RETURNING id INTO P;

  -- 1) adubação com 0 dia de espera: o animal entra no mesmo dia (o padrão do tenant seria 3)
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', P, 'tipo', 'ADUBACAO', 'data_manejo', h, 'carencia_dias', 0));
  m1 := (j->>'manejo_id')::uuid;
  SELECT adubacao_carencia_dias INTO d FROM pastos WHERE id = P;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND d = 0, 'REB-33 adubação grava os dias de espera no pasto', j::text || ' dias=' || coalesce(d::text,'null'));
  BEGIN
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada, pasto_id) VALUES (T, F, 'ZZ31AD-1', 'M', 'ATIVO', 'Nelore', h, P) RETURNING id INTO a1;
    INSERT INTO _r(ok,teste) VALUES (true, 'REB-33 espera 0 dia: animal entra no pasto no mesmo dia');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'REB-33 espera 0 dia: animal entra no pasto no mesmo dia', SQLERRM);
  END;

  -- 2) adubação nova com 10 dias: servidor passa a bloquear
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', P, 'tipo', 'ADUBACAO', 'data_manejo', h, 'carencia_dias', 10));
  m2 := (j->>'manejo_id')::uuid;
  BEGIN
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada, pasto_id) VALUES (T, F, 'ZZ31AD-2', 'M', 'ATIVO', 'Nelore', h, P);
    INSERT INTO _r(ok,teste) VALUES (false, 'REB-33 espera 10 dias: entrada recusada');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM ILIKE '%carência química%', 'REB-33 espera 10 dias: entrada recusada', left(SQLERRM,140));
  END;

  -- 3) estorno da segunda adubação devolve o prazo da primeira
  j := estornar_manejo_pasto(m2, 'ZZ31AD teste');
  SELECT adubacao_carencia_dias INTO d FROM pastos WHERE id = P;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND d = 0, 'REB-33 estorno devolve os dias da adubação anterior', j::text || ' dias=' || coalesce(d::text,'null'));

  -- 4) validação 0..180
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', P, 'tipo', 'ADUBACAO', 'data_manejo', h, 'carencia_dias', 400));
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean, 'REB-33 dias de espera acima de 180 recusados', j::text);

  -- 5) desmama grava a pesagem com tipo DESMAMA
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada, data_nascimento) VALUES (T, F, 'ZZ31AD-CRIA', 'M', 'ATIVO', 'Nelore', h - 200, h - 200) RETURNING id INTO cria;
  PERFORM registrar_desmama(T, F, h, jsonb_build_array(jsonb_build_object('animal_id', cria, 'peso', 190)));
  SELECT tipo INTO tp FROM pesagens WHERE animal_id = cria AND data_pesagem = h AND deleted_at IS NULL AND observacao = 'Desmama';
  INSERT INTO _r(ok,teste,detalhe) VALUES (tp = 'DESMAMA', 'REB-35 pesagem da desmama sai com tipo DESMAMA', coalesce(tp,'sem pesagem'));
END $t$;

-- Auto-reversão: o erro final desfaz tudo o que o cenário criou e devolve o resultado na mensagem.
DO $t$
BEGIN
  RAISE EXCEPTION 'RESULTADO (rollback automático): %',
    (SELECT string_agg(CASE WHEN ok THEN 'OK' ELSE 'FALHA' END || ' ' || teste || ' | ' || coalesce(detalhe, ''), E'\n' ORDER BY n) FROM _r);
END $t$;
