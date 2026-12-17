-- PCT-19b — cenário (REB-16): horas de máquina viram apontamento da Frota; estorno de manejo. Rodar dentro de BEGIN ... ROLLBACK
-- depois da 20270311100000 (ou, antes de aplicar, com a migration colada antes do cenário). Dados ZZ19 no tenant Elite Agro.
--   (echo 'BEGIN;'; cat supabase/migrations/20270311100000_*.sql supabase/tests/cenario_pct19b_estorno_e_maquina.sql;
--    echo "DO \$\$ BEGIN RAISE EXCEPTION 'RESULTADO: %', (SELECT string_agg(CASE WHEN ok THEN 'OK' ELSE 'FALHA' END || ' ' || teste || ' | ' || coalesce(detalhe,''), E'\n' ORDER BY n) FROM _r); END \$\$;") > t.sql
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  PA uuid; PH uuid; dep uuid; prod uuid; maq uuid; j jsonb; j2 jsonb; j3 jsonb; x numeric; d date; n int;
  m1 uuid; m2 uuid; mh uuid; ap uuid; saldo0 numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, F, 'ZZ19 EA', 10, 2, 'grazing') RETURNING id INTO PA;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status, carencia_ate) VALUES (T, F, 'ZZ19 EH', 10, 2, 'grazing', h + 3) RETURNING id INTO PH;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ19 Dep B', 'ativo') RETURNING id INTO dep;
  INSERT INTO produtos (tenant_id, nome, unidade, unidade_medida, is_storable) VALUES (T, 'ZZ19 Ureia B', 'kg', 'kg', true) RETURNING id INTO prod;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao)
    VALUES (T, F, prod, dep, 'ENTRADA', 1000, 2, h - 20);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, status) VALUES (T, F, 'ZZ19 Trator', 'Trator', 'Horímetro', 'active') RETURNING id INTO maq;

  -- 1) manejo com produto + máquina: baixa o estoque e cria o apontamento de uso na Frota
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PA, 'tipo', 'ADUBACAO', 'data_manejo', h - 3,
         'produto_id', prod, 'deposito_id', dep, 'quantidade', 100, 'maquina_id', maq, 'horas_maquina', 3));
  m1 := (j->>'manejo_id')::uuid; ap := (j->>'apontamento_id')::uuid;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND ap IS NOT NULL, 'REB-16 manejo com máquina e horas devolve o apontamento', left(j::text, 160));
  SELECT uso INTO x FROM frota_apontamentos WHERE id = ap AND pasto_id = PA AND maquina_id = maq AND data = h - 3;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = 3, 'REB-16 apontamento de uso da Frota: 3 h no pasto, na data do manejo', x::text);
  SELECT count(*) INTO n FROM pasto_manejos WHERE id = m1 AND apontamento_id = ap;
  INSERT INTO _r(ok,teste) VALUES (n = 1, 'manejo guarda o vínculo com o apontamento');
  SELECT coalesce(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO saldo0 FROM movimentacoes_estoque WHERE produto_id = prod AND deposito_id = dep;
  INSERT INTO _r(ok,teste,detalhe) VALUES (saldo0 = 900, 'saldo após o manejo = 900', saldo0::text);
  SELECT data_ultima_fertilizacao INTO d FROM pastos WHERE id = PA;
  INSERT INTO _r(ok,teste,detalhe) VALUES (d = h - 3, 'última adubação do pasto = data do manejo', d::text);

  -- horas de máquina sem permissão na Frota são recusadas (testado no cenário de perfil limitado)
  -- 2) segundo manejo, mais novo
  j2 := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PA, 'tipo', 'ADUBACAO', 'data_manejo', h - 1,
          'produto_id', prod, 'deposito_id', dep, 'quantidade', 50));
  m2 := (j2->>'manejo_id')::uuid;

  -- 3) estornar o primeiro: insumo volta, apontamento sai, adubação do pasto fica com a do manejo mais novo
  j3 := estornar_manejo_pasto(m1, 'ZZ19 teste');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j3->>'success')::boolean AND (j3->>'insumo_devolvido')::boolean AND (j3->>'apontamento_removido')::boolean, 'estorno devolve insumo e remove apontamento', left(j3::text, 160));
  SELECT coalesce(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO x FROM movimentacoes_estoque WHERE produto_id = prod AND deposito_id = dep;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = 950, 'saldo após estornar 100 = 950 (900 - 50 + 100)', x::text);
  SELECT count(*) INTO n FROM movimentacoes_estoque WHERE produto_id = prod AND observacao LIKE 'estorno_de:%' AND tipo = 'ENTRADA' AND quantidade = 100 AND custo_unitario = 2;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'contra-lançamento de 100 kg ao custo original (R$ 2,00)', n::text);
  SELECT count(*) INTO n FROM frota_apontamentos WHERE id = ap;
  INSERT INTO _r(ok,teste) VALUES (n = 0, 'apontamento da Frota apagado');
  SELECT count(*) INTO n FROM pasto_manejos WHERE id = m1 AND deleted_at IS NOT NULL AND estornado_em IS NOT NULL AND estorno_motivo = 'ZZ19 teste';
  INSERT INTO _r(ok,teste) VALUES (n = 1, 'manejo marcado como estornado, com motivo');
  SELECT data_ultima_fertilizacao INTO d FROM pastos WHERE id = PA;
  INSERT INTO _r(ok,teste,detalhe) VALUES (d = h - 1, 'adubação mais nova continua valendo', d::text);
  SELECT count(*) INTO n FROM audit_logs WHERE entity_id = PA AND action = 'MANEJO_ESTORNO';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'uma linha de auditoria do estorno', n::text);

  -- 4) segundo estorno do mesmo manejo é recusado; estornar o segundo devolve a adubação ao que era antes de tudo
  j3 := estornar_manejo_pasto(m1, 'de novo');
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j3->>'success')::boolean AND j3->>'error' ILIKE '%já foi estornado%', 'estornar de novo: recusado', j3->>'error');
  j3 := estornar_manejo_pasto(m2, 'ZZ19 teste 2');
  SELECT data_ultima_fertilizacao INTO d FROM pastos WHERE id = PA;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j3->>'success')::boolean AND d IS NULL, 'sem manejo vivo: a adubação volta a vazia (não herda data de manejo estornado)', coalesce(d::text, 'NULL'));
  SELECT coalesce(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO x FROM movimentacoes_estoque WHERE produto_id = prod AND deposito_id = dep;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = 1000, 'saldo volta aos 1000 kg', x::text);
  j3 := estornar_manejo_pasto(m1, '   ');
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j3->>'success')::boolean, 'estorno sem motivo: recusado', j3->>'error');
  j3 := estornar_manejo_pasto(gen_random_uuid(), 'x');
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j3->>'success')::boolean, 'manejo inexistente: recusado', j3->>'error');

  -- 5) carência: herbicida com carência de 10 dias sobre uma carência manual maior; estorno devolve a manual
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PH, 'tipo', 'HERBICIDA', 'data_manejo', h, 'carencia_dias', 30));
  mh := (j->>'manejo_id')::uuid;
  SELECT carencia_ate INTO d FROM pastos WHERE id = PH;
  INSERT INTO _r(ok,teste,detalhe) VALUES (d = h + 30, 'herbicida de 30 dias alonga a carência', d::text);
  j3 := estornar_manejo_pasto(mh, 'ZZ19 carência');
  SELECT carencia_ate INTO d FROM pastos WHERE id = PH;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j3->>'success')::boolean AND d = h + 3, 'estorno devolve a carência manual de antes (hoje + 3)', d::text);

  -- 6) o razão não foi alterado: nenhuma linha apagada ou editada (só contra-lançamento somado)
  SELECT count(*) INTO n FROM movimentacoes_estoque WHERE produto_id = prod;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 5, 'razão: 1 entrada + 2 saídas + 2 estornos = 5 linhas', n::text);
  -- 7) anon sem EXECUTE
  INSERT INTO _r(ok,teste) VALUES (NOT has_function_privilege('anon', 'public.estornar_manejo_pasto(uuid, text)', 'EXECUTE'), 'estornar_manejo_pasto sem EXECUTE para anon');
END $t$;

SELECT n, CASE WHEN ok THEN 'OK' ELSE 'FALHA' END AS r, teste, detalhe FROM _r ORDER BY n;
