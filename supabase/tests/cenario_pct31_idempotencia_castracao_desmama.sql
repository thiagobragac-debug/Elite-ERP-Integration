-- PCT-31 (REB-45) — cenário das envoltórias idempotentes de castração e desmama. Termina em RAISE EXCEPTION (desfaz tudo sozinho, sem BEGIN)
-- (ver cabeçalho da migration 20270323220000). Prefixo ZZ31ID.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  m uuid; cria uuid; j jsonb; j2 jsonb; n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada, data_nascimento) VALUES (T, F, 'ZZ31ID-M', 'M', 'ATIVO', 'Nelore', h - 100, h - 300) RETURNING id INTO m;
  j := rpc_registrar_castracao_idem('zz31id-c1', T, ARRAY[m], h, 'CIRURGICA', NULL);
  j2 := rpc_registrar_castracao_idem('zz31id-c1', T, ARRAY[m], h, 'CIRURGICA', NULL);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'duplicado')::boolean AND (j2->>'duplicado')::boolean, 'castração: mesma chave não repete', j::text || ' / ' || j2::text);

  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada, data_nascimento) VALUES (T, F, 'ZZ31ID-CRIA', 'M', 'ATIVO', 'Nelore', h - 200, h - 200) RETURNING id INTO cria;
  j := registrar_desmama_idem('zz31id-d1', T, F, h, jsonb_build_array(jsonb_build_object('animal_id', cria, 'peso', 190)));
  j2 := registrar_desmama_idem('zz31id-d1', T, F, h, jsonb_build_array(jsonb_build_object('animal_id', cria, 'peso', 190)));
  SELECT count(*) INTO n FROM pesagens WHERE animal_id = cria AND observacao = 'Desmama' AND deleted_at IS NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'duplicado')::boolean AND (j2->>'duplicado')::boolean AND n = 1, 'desmama: mesma chave não repete nem duplica pesagem', j::text || ' / ' || j2::text || ' pesagens=' || n);
  INSERT INTO _r(ok,teste) VALUES (NOT has_function_privilege('anon','public.registrar_desmama_idem(text,uuid,uuid,date,jsonb,uuid,boolean)','EXECUTE') AND NOT has_function_privilege('anon','public.rpc_registrar_castracao_idem(text,uuid,uuid[],date,text,text)','EXECUTE'), 'envoltórias sem EXECUTE para anon');
END $t$;

-- Auto-reversão: o erro final desfaz tudo o que o cenário criou e devolve o resultado na mensagem.
DO $t$
BEGIN
  RAISE EXCEPTION 'RESULTADO (rollback automático): %',
    (SELECT string_agg(CASE WHEN ok THEN 'OK' ELSE 'FALHA' END || ' ' || teste || ' | ' || coalesce(detalhe, ''), E'\n' ORDER BY n) FROM _r);
END $t$;
