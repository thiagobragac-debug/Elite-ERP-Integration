-- PCT-36c (FRO-24 b/c) — limite de maquinas e permissao de frete/bomba (migration 20270310210000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_plano text; v_uso int; v_lim int; v_j jsonb; v_perf uuid; v_u uuid;
BEGIN
  SELECT plano INTO v_plano FROM tenants WHERE id = T;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  SELECT count(*) INTO v_uso FROM maquinas WHERE tenant_id = T AND status IS DISTINCT FROM 'inactive';
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status) VALUES (T, F, 'ZZ36C Sem limite', 'Trator', 'horimetro', 0, 'active');
  INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'L1 plano sem limite (0 = ilimitado) segue cadastrando', COALESCE(v_plano, '?'));
  UPDATE saas_plans SET maquinas_limit = v_uso + 1 WHERE name = v_plano;
  BEGIN INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status) VALUES (T, F, 'ZZ36C Passou', 'Trator', 'horimetro', 0, 'active');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'L2 passou do limite do plano: cadastro recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Seu plano%', 'L2 passou do limite do plano: cadastro recusado', left(SQLERRM, 70)); END;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status) VALUES (T, F, 'ZZ36C Baixada', 'Trator', 'horimetro', 0, 'inactive');
  INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'L3 maquina ja baixada nao conta no limite', 'ok');
  v_j := fn_saas_uso_frota(T);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_j->'maquinas'->>'limite')::int = v_uso + 1 AND (v_j->'maquinas'->>'usados')::int = v_uso + 1, 'L4 uso x limite para a tela', v_j::text);
  -- permissao: o usuario do ensaio vira um perfil comum (revertido no fim)
  INSERT INTO perfis_usuario (tenant_id, nome, permissoes) VALUES (T, 'ZZ36C Perfil', '{"frota":["read","write","delete"],"frota_fretes":["read"]}'::jsonb) RETURNING id INTO v_perf;
  UPDATE profiles SET role = 'USER', perfil_id = v_perf WHERE id = '4e46f198-1c90-4356-81cd-9a13492ff61c';
  BEGIN INSERT INTO frota_fretes (tenant_id, tipo, fazenda_id) VALUES (T, 'INTERNO', F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'P1 perfil com frota_fretes so leitura nao grava frete', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Acesso Negado%frete%', 'P1 perfil com frota_fretes so leitura nao grava frete', left(SQLERRM, 60)); END;
  UPDATE perfis_usuario SET permissoes = '{"frota":["read","write","delete"]}'::jsonb WHERE id = v_perf;
  INSERT INTO frota_fretes (tenant_id, tipo, fazenda_id) VALUES (T, 'INTERNO', F);
  INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'P2 perfil so com frota (sem chave propria) continua gravando frete', 'ok');
  BEGIN INSERT INTO frota_fretes (tenant_id, tipo, fazenda_id, valor_cobrado) VALUES (T, 'PRESTACAO', F, 500);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'P3 prestacao sem permissao no Financeiro e recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Acesso Negado%Financeiro%', 'P3 prestacao sem permissao no Financeiro e recusada', left(SQLERRM, 60)); END;
  UPDATE perfis_usuario SET permissoes = '{"frota":["read","write","delete"],"financeiro":["read","write"]}'::jsonb WHERE id = v_perf;
  INSERT INTO frota_fretes (tenant_id, tipo, fazenda_id, valor_cobrado) VALUES (T, 'PRESTACAO', F, 500);
  INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'P4 prestacao com permissao no Financeiro e gravada', 'ok');
  UPDATE perfis_usuario SET permissoes = '{"frota":["read","write"],"frota_bomba":["read"]}'::jsonb WHERE id = v_perf;
  BEGIN INSERT INTO frota_bomba_fechamentos (tenant_id, fazenda_id) VALUES (T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'P5 perfil com frota_bomba so leitura nao fecha bomba', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Acesso Negado%bomba%', 'P5 perfil com frota_bomba so leitura nao fecha bomba', left(SQLERRM, 60)); END;
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c limite (revertido)\n%', v;
END $t$;
