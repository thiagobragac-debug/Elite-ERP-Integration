-- PCT-20b: troca de pasto sempre com histórico. Rodar dentro de BEGIN…ROLLBACK (depois da migration 20270312100000).
DO $c$
DECLARE
  T uuid; F uuid; p1 uuid; p2 uuid; a uuid; n int; r jsonb;
BEGIN
  SELECT tenant_id, id INTO T, F FROM fazendas WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' LIMIT 1;
  INSERT INTO pastos (tenant_id, fazenda_id, nome) VALUES (T,F,'ZZ20 P1') RETURNING id INTO p1;
  INSERT INTO pastos (tenant_id, fazenda_id, nome) VALUES (T,F,'ZZ20 P2') RETURNING id INTO p2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, pasto_id) VALUES (T,F,'ZZ20B-1','M','ATIVO',p1) RETURNING id INTO a;
  SET CONSTRAINTS trg_animal_pasto_historico IMMEDIATE;
  SELECT count(*) INTO n FROM pasto_movimentacoes WHERE animal_id = a;
  IF n <> 0 THEN RAISE EXCEPTION 'FALHA: cadastro não deveria gerar histórico (%)', n; END IF;
  UPDATE animais SET pasto_id = p2 WHERE id = a;
  SET CONSTRAINTS trg_animal_pasto_historico IMMEDIATE;
  SELECT count(*) INTO n FROM pasto_movimentacoes WHERE animal_id = a AND pasto_origem_id = p1 AND pasto_destino_id = p2;
  IF n <> 1 THEN RAISE EXCEPTION 'FALHA: UPDATE direto sem histórico (%)', n; END IF;
  UPDATE animais SET pasto_id = p1, updated_at = now() WHERE id = a;
  UPDATE animais SET pasto_id = p2 WHERE id = a;
  SET CONSTRAINTS trg_animal_pasto_historico IMMEDIATE;
  SELECT count(*) INTO n FROM pasto_movimentacoes WHERE animal_id = a;
  RAISE EXCEPTION 'RESULTADO: OK historico=% (esperado 2: na mesma transação o mesmo destino conta uma vez)', n;
END $c$;
