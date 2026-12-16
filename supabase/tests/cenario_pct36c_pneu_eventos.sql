-- PCT-36c (FRO-17) — eventos do pneu (migration 20270310190000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_a uuid; v_b uuid; v_p uuid; v_x record; v_n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status) VALUES (T, F, 'ZZ36C Pneu A', 'Trator', 'horimetro', 500, 'active') RETURNING id INTO v_a;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status) VALUES (T, F, 'ZZ36C Pneu B', 'Trator', 'horimetro', 900, 'active') RETURNING id INTO v_b;
  INSERT INTO frota_pneus (tenant_id, maquina_id, posicao, status, medidor_instalacao, vida_util_prevista, custo, numero_fogo)
    VALUES (T, v_a, 'Dianteiro esquerdo', 'EM_USO', 100, 4000, 3000, 'ZZ36C-01') RETURNING id INTO v_p;
  PERFORM frota_pneu_evento(v_p, 'RODIZIO', NULL, NULL, 'Traseiro direito');
  SELECT * INTO v_x FROM frota_pneus WHERE id = v_p;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.posicao = 'Traseiro direito' AND v_x.status = 'EM_USO', 'E1 rodizio muda a posicao', v_x.posicao);
  BEGIN PERFORM frota_pneu_evento(v_p, 'TROCA_MAQUINA', NULL, NULL, 'Dianteiro direito', v_b);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'E2 troca de maquina exige a leitura', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%leitura%', 'E2 troca de maquina exige a leitura', left(SQLERRM, 50)); END;
  PERFORM frota_pneu_evento(v_p, 'TROCA_MAQUINA', NULL, 900, 'Dianteiro direito', v_b);
  SELECT * INTO v_x FROM frota_pneus WHERE id = v_p;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.maquina_id = v_b AND v_x.medidor_instalacao = 900, 'E3 troca de maquina move o pneu e reinicia a contagem na leitura da nova', v_x.medidor_instalacao::text);
  PERFORM frota_pneu_evento(v_p, 'RECAPAGEM', NULL, NULL, NULL, NULL, 800, 3000);
  SELECT * INTO v_x FROM frota_pneus WHERE id = v_p;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.status = 'RECAPADO' AND v_x.custo = 3800 AND v_x.vida_util_prevista = 3000, 'E4 recapagem soma o custo (R$ 3.800) e define nova vida util', v_x.custo::text);
  PERFORM frota_pneu_evento(v_p, 'INSTALACAO', NULL, 910, 'Traseiro esquerdo', v_b);
  SELECT count(*) INTO v_n FROM frota_pneu_eventos WHERE pneu_id = v_p;
  SELECT * INTO v_x FROM frota_pneus WHERE id = v_p;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 4 AND v_x.status = 'EM_USO' AND v_x.medidor_instalacao = 910, 'E5 reinstalar apos recapagem: 4 eventos no historico, em uso desde a leitura 910', v_n::text);
  PERFORM frota_pneu_evento(v_p, 'DESCARTE');
  BEGIN PERFORM frota_pneu_evento(v_p, 'RODIZIO', NULL, NULL, 'X');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'E6 pneu descartado nao recebe evento', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%descartado%', 'E6 pneu descartado nao recebe evento', left(SQLERRM, 50)); END;
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c pneus (revertido)\n%', v;
END $t$;
