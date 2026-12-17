-- PCT-31 (REB-30) — movimentação de lote em mês fechado do rebanho. Termina em RAISE EXCEPTION (desfaz tudo sozinho, sem BEGIN).
-- Roda depois da migration 20270404100000 (para ensaio: (echo BEGIN; cat migration; cat cenario)). Prefixo ZZ31MF.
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
END $t$;

DO $t$
BEGIN
  RAISE EXCEPTION 'RESULTADO (rollback automático): %',
    (SELECT string_agg(CASE WHEN ok THEN 'OK' ELSE 'FALHA' END || ' ' || teste || ' | ' || coalesce(detalhe, ''), E'\n' ORDER BY n) FROM _r);
END $t$;
