-- PCT-31 (REB-45) — cenário de ensaio da idempotência de campo. Rodar DENTRO de BEGIN ... ROLLBACK, depois da
-- migration 20270323180000. Dados próprios (prefixo ZZ31) no tenant Elite Agro; devolve uma linha por verificação.
-- Ensaio antes de aplicar (tudo vira rollback pelo erro final):
--   (echo 'BEGIN;'; cat supabase/migrations/20270323180000_pct31_idempotencia_campo.sql supabase/tests/cenario_pct31_idempotencia.sql;
--    echo "DO \$\$ BEGIN RAISE EXCEPTION 'RESULTADO: %', (SELECT string_agg(CASE WHEN ok THEN 'OK' ELSE 'FALHA' END || ' ' || teste || ' | ' || coalesce(detalhe,''), E'\n' ORDER BY n) FROM _r); END \$\$;") > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicar: (echo 'BEGIN;'; cat supabase/tests/cenario_pct31_idempotencia.sql; echo 'ROLLBACK;') > t.sql
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  PA uuid; PB uuid; LA uuid;
  a1 uuid; a2 uuid; a3 uuid;
  r1 jsonb; r2 jsonb; n int; s text; k text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);

  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, F, 'ZZ31 PA', 10, 5, 'grazing') RETURNING id INTO PA;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, F, 'ZZ31 PB', 10, 5, 'grazing') RETURNING id INTO PB;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, pasto_id) VALUES (T, F, 'ZZ31 LA', 'ATIVO', PA) RETURNING id INTO LA;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F, 'ZZ31-1', 'M', 'ATIVO', 450) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F, 'ZZ31-2', 'M', 'ATIVO', 450) RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F, 'ZZ31-3', 'M', 'ATIVO', 450) RETURNING id INTO a3;

  -- estrutura ─────────────────────────────────────────────────────────
  SELECT count(*) INTO n FROM pg_proc WHERE pronamespace = 'public'::regnamespace
     AND proname IN ('rpc_baixar_animal_idem','assign_animals_idem','mover_lote_de_pasto_idem','idem_reservar_chave','idem_concluir_chave','idem_liberar_chave');
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 6, 'seis funções novas, uma assinatura cada', n::text);
  SELECT count(*) INTO n FROM pg_proc WHERE pronamespace = 'public'::regnamespace
     AND proname IN ('rpc_baixar_animal_idem','assign_animals_idem','mover_lote_de_pasto_idem','idem_reservar_chave','idem_concluir_chave','idem_liberar_chave')
     AND NOT has_function_privilege('anon', oid, 'EXECUTE') AND NOT has_function_privilege('public', oid, 'EXECUTE')
     AND has_function_privilege('authenticated', oid, 'EXECUTE');
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 6, 'novas: sem EXECUTE para anon/PUBLIC, com para authenticated', n::text);
  SELECT count(*) INTO n FROM pg_proc WHERE proname IN ('rpc_baixar_animal','assign_animals','mover_lote_de_pasto','mover_animais_de_pasto','relocate_animals_idem') AND pronamespace = 'public'::regnamespace;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 5, 'funções originais continuam com a assinatura antiga (nada recriado)', n::text);

  -- baixa ─────────────────────────────────────────────────────────────
  k := 'zz31-baixa-1';
  r1 := public.rpc_baixar_animal_idem(k, T, ARRAY[a1], 'MORTE', h, 'teste ZZ31', 'timpanismo');
  r2 := public.rpc_baixar_animal_idem(k, T, ARRAY[a1], 'MORTE', h, 'teste ZZ31', 'timpanismo');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r1->>'baixados')::int = 1 AND (r1->>'duplicado')::boolean = false, 'baixa: 1a chamada baixa 1 animal', r1::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r2->>'duplicado')::boolean = true AND (r2->>'baixados')::int = 1, 'baixa: 2a chamada com a mesma chave devolve o resultado guardado', r2::text);
  SELECT count(*) INTO n FROM historico_movimentacao_animal WHERE animal_id = a1 AND motivo LIKE 'BAIXA MORTE%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'baixa: histórico gravado uma vez só', n::text);
  SELECT status INTO s FROM animais WHERE id = a1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'MORTO', 'baixa: animal ficou MORTO', s);
  SELECT count(*) INTO n FROM audit_logs WHERE tenant_id = T AND action = 'BAIXA' AND new_data->'animais' @> to_jsonb(a1::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'baixa: auditoria gravada uma vez só', n::text);
  BEGIN
    PERFORM public.rpc_baixar_animal_idem(NULL, T, ARRAY[a2], 'MORTE', h, NULL, 'x causa');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'baixa: sem chave é recusada', 'ACEITOU');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM ILIKE '%Chave de idempot%', 'baixa: sem chave é recusada', left(SQLERRM,120));
  END;
  BEGIN
    PERFORM public.rpc_baixar_animal_idem('zz31-baixa-2', T, ARRAY[a1], 'MORTE', h, NULL, 'x causa');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'baixa: animal já baixado com chave nova é recusado', 'ACEITOU');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM ILIKE '%não podem receber baixa%', 'baixa: animal já baixado com chave nova é recusado', left(SQLERRM,120));
  END;
  SELECT count(*) INTO n FROM operacao_idempotencia WHERE tenant_id = T AND chave = 'zz31-baixa-2';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 0, 'baixa: recusa por exceção não deixa a chave reservada', n::text);
  -- mesma chave com outro animal: devolve o resultado guardado (duplicado) e NÃO baixa o outro
  r2 := public.rpc_baixar_animal_idem(k, T, ARRAY[a2], 'ABATE_INTERNO', h, NULL, NULL, 400);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r2->>'duplicado')::boolean = true, 'baixa: chave repetida é tratada como duplicada, sem erro', r2::text);
  SELECT status INTO s FROM animais WHERE id = a2;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'ATIVO', 'baixa: chave repetida com outro animal NÃO baixa o outro animal', s);

  -- associar a lote ───────────────────────────────────────────────────
  k := 'zz31-assign-1';
  r1 := public.assign_animals_idem(k, ARRAY[a2, a3], LA, h, 'ZZ31 teste', T, U);
  r2 := public.assign_animals_idem(k, ARRAY[a2, a3], LA, h, 'ZZ31 teste', T, U);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r1->>'success')::boolean AND (r1->>'assigned')::int = 2 AND (r1->>'duplicado')::boolean = false, 'associar: 1a chamada associa 2 animais', r1::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r2->>'duplicado')::boolean = true AND (r2->>'assigned')::int = 2, 'associar: 2a chamada devolve o resultado guardado', r2::text);
  SELECT count(*) INTO n FROM historico_movimentacao_animal WHERE animal_id IN (a2, a3) AND lote_destino_id = LA;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 2, 'associar: histórico gravado uma vez por animal', n::text);
  -- recusa sem exceção (animais já têm lote) não guarda a chave
  r1 := public.assign_animals_idem('zz31-assign-2', ARRAY[a2], LA, h, 'ZZ31 teste', T, U);
  SELECT count(*) INTO n FROM operacao_idempotencia WHERE tenant_id = T AND chave = 'zz31-assign-2';
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r1->>'success')::boolean IS NOT TRUE AND n = 0, 'associar: recusa (success=false) não guarda a chave', r1::text);

  -- trocar lote de pasto ──────────────────────────────────────────────
  k := 'zz31-pasto-1';
  r1 := public.mover_lote_de_pasto_idem(k, LA, PB, h, 'ZZ31 teste');
  r2 := public.mover_lote_de_pasto_idem(k, LA, PB, h, 'ZZ31 teste');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r1->>'success')::boolean AND (r1->>'duplicado')::boolean = false, 'pasto do lote: 1a chamada move', r1::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r2->>'duplicado')::boolean = true AND (r2->>'success')::boolean, 'pasto do lote: 2a chamada devolve o resultado guardado', r2::text);
  SELECT count(*) INTO n FROM audit_logs WHERE tenant_id = T AND action = 'LOTE_PASTO' AND entity_id = LA;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'pasto do lote: auditoria gravada uma vez só', n::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT pasto_id = PB FROM lotes WHERE id = LA), 'pasto do lote: lote ficou no pasto de destino', NULL);
  r1 := public.mover_lote_de_pasto_idem('zz31-pasto-2', LA, PB, h, 'ZZ31 teste');
  SELECT count(*) INTO n FROM operacao_idempotencia WHERE tenant_id = T AND chave = 'zz31-pasto-2';
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r1->>'success')::boolean IS NOT TRUE AND n = 0, 'pasto do lote: recusa ("já está nesse pasto") não guarda a chave', r1::text);

  -- troca de pasto por animais (já tinha chave): confirma que segue idempotente ──
  k := 'zz31-pasto-animais-1';
  r1 := public.mover_animais_de_pasto(k, T, ARRAY[a2, a3], PB, PA, h, 'ZZ31 teste');
  r2 := public.mover_animais_de_pasto(k, T, ARRAY[a2, a3], PB, PA, h, 'ZZ31 teste');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r1->>'success')::boolean AND (r2->>'duplicado')::boolean = true, 'mover_animais_de_pasto (já existente): mesma chave não duplica', left(r1::text,80) || ' / ' || left(r2::text,80));
END $t$;
