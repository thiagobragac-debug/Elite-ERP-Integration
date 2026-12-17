-- PCT-31 (REB-30) — movimentação de lote em mês fechado do rebanho. Termina em RAISE EXCEPTION (desfaz tudo sozinho, sem BEGIN).
-- Roda depois da migration 20270408130000 (para ensaio: (echo BEGIN; cat migration; cat cenario)). Prefixo ZZ31MF.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  a uuid; l uuid; msg text; ok1 boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ31MF-L', 'ATIVO') RETURNING id INTO l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_entrada) VALUES (T, F, 'ZZ31MF-A', 'M', 'ATIVO', 'Nelore', h - 5) RETURNING id INTO a;
  INSERT INTO periodos_rebanho (tenant_id, fazenda_id, ano, mes, status, fechado_em)
    VALUES (T, F, extract(year FROM h)::int, extract(month FROM h)::int, 'FECHADO', now());
  BEGIN
    INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_destino_id, data_movimentacao, motivo)
      VALUES (T, F, a, l, h::timestamptz, 'teste');
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; ok1 := (SQLSTATE = '42501' AND msg LIKE 'REBANHO_PERIODO_FECHADO%');
  END;
  INSERT INTO _r(ok,teste,detalhe) VALUES (ok1, 'mês fechado recusa a movimentação', coalesce(msg, 'não recusou'));
  UPDATE periodos_rebanho SET status = 'ABERTO' WHERE tenant_id = T AND fazenda_id = F AND ano = extract(year FROM h)::int AND mes = extract(month FROM h)::int;
  INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_destino_id, data_movimentacao, motivo)
    VALUES (T, F, a, l, h::timestamptz, 'teste');
  INSERT INTO _r(ok,teste) VALUES (true, 'mês reaberto aceita a movimentação');
  -- fuso: a tolerância (fn_hoje) está na função e data futura de 2 dias segue recusada
  ok1 := false; msg := NULL;
  BEGIN
    INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_destino_id, data_movimentacao, motivo)
      VALUES (T, F, a, l, (h + 2)::timestamptz, 'teste');
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; ok1 := (msg LIKE '%no futuro%');
  END;
  INSERT INTO _r(ok,teste,detalhe) VALUES (ok1, 'data futura (+2 dias) recusada', coalesce(msg,'não recusou'));
  INSERT INTO _r(ok,teste) VALUES (position('fn_hoje' in pg_get_functiondef('public.trg_historico_mov_data_valida'::regproc)) > 0, 'tolerância de fuso (fn_hoje) preservada');
END $t$;

DO $t$
BEGIN
  RAISE EXCEPTION 'RESULTADO (rollback automático): %',
    (SELECT string_agg(CASE WHEN ok THEN 'OK' ELSE 'FALHA' END || ' ' || teste || ' | ' || coalesce(detalhe, ''), E'\n' ORDER BY n) FROM _r);
END $t$;
