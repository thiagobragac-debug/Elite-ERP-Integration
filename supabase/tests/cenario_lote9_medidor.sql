-- Lote 9 (FRO-02 e FRO-04): leitura absurda do medidor e máquina bloqueada pelo checklist. NÃO roda sozinho e NÃO tem
-- BEGIN/ROLLBACK: monte BEGIN; + migration 20270501100000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  tr uuid; cam uuid; nova uuid; p uuid; d uuid; a1 uuid; a2 uuid; os uuid; ck uuid; msg text; j jsonb; rel text; falhas int;
  bom jsonb := '[{"item":"Freios","ok":true,"critico":true}]'; ruim jsonb := '[{"item":"Freios","ok":false,"critico":true}]';
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO' WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, combustivel, created_at)
    VALUES (t, f, 'ZZ9 TRATOR', 'Trator', 'TRATOR', 'Horímetro', 4500, 'Diesel', now() - interval '30 days') RETURNING id INTO tr;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, quilometragem_atual, combustivel, placa, created_at)
    VALUES (t, f, 'ZZ9 CAMINHAO', 'Caminhão', 'CAMINHAO', 'Odômetro', 100000, 'Diesel', 'ZZZ9Z99', now() - interval '30 days') RETURNING id INTO cam;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual)
    VALUES (t, f, 'ZZ9 NOVA', 'Trator', 'TRATOR', 'Horímetro', 0) RETURNING id INTO nova;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';

  -- ── abastecimento ──
  INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor) VALUES (t, f, tr, hoje - 4, 50, 300, 4520) RETURNING id INTO a1;
  INSERT INTO zz(n, obt, esp) SELECT 'leitura normal avança', trim_scale(horimetro_atual)::text, '4520' FROM maquinas WHERE id = tr;
  BEGIN INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor) VALUES (t, f, tr, hoje, 50, 300, 45300); msg := 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN msg := SQLSTATE || ' ' || left(SQLERRM, 85); END;
  INSERT INTO zz(n, obt, esp) VALUES ('10x maior é recusada', msg, '22023 LEITURA_SUSPEITA: a leitura 45.300 h de "ZZ9 TRATOR" está 40.780 h acima da última co');
  INSERT INTO zz(n, obt, esp) SELECT 'recusada não mexe na máquina', trim_scale(horimetro_atual)::text, '4520' FROM maquinas WHERE id = tr;
  BEGIN INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor) VALUES (t, f, tr, hoje, 50, 300, 4640); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('no limite exato (5 dias x 24 h) aceita', msg, 'ACEITOU');
  BEGIN INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor, leitura_motivo) VALUES (t, f, tr, hoje, 50, 300, 9000, '  '); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 16); END;
  INSERT INTO zz(n, obt, esp) VALUES ('motivo em branco não vale', msg, 'LEITURA_SUSPEITA');
  INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor, leitura_motivo) VALUES (t, f, tr, hoje, 50, 300, 9000, 'ficou um ano sem lançar') RETURNING id INTO a2;
  INSERT INTO zz(n, obt, esp) SELECT 'com motivo entra e fica gravado', trim_scale(m.horimetro_atual) || '/' || a.leitura_motivo, '9000/ficou um ano sem lançar' FROM maquinas m, abastecimentos a WHERE m.id = tr AND a.id = a2;
  BEGIN UPDATE abastecimentos SET valor_medidor = 90000 WHERE id = a2; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 16); END;
  INSERT INTO zz(n, obt, esp) VALUES ('motivo antigo não serve para outra leitura', msg, 'LEITURA_SUSPEITA');
  UPDATE abastecimentos SET valor_medidor = 4650 WHERE id = a2;
  INSERT INTO zz(n, obt, esp) SELECT 'corrigir volta o medidor e limpa o motivo', trim_scale(m.horimetro_atual) || '/' || coalesce(a.leitura_motivo, '-'), '4650/-' FROM maquinas m, abastecimentos a WHERE m.id = tr AND a.id = a2;
  UPDATE abastecimentos SET responsavel = 'JOAO' WHERE id = a2;
  INSERT INTO zz(n, obt, esp) SELECT 'mudar outro campo não pede nada', responsavel, 'JOAO' FROM abastecimentos WHERE id = a2;
  BEGIN INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor) VALUES (t, f, nova, hoje, 50, 300, 3800); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('primeira leitura de máquina cadastrada com zero', msg, 'ACEITOU');

  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual) VALUES (t, f, 'ZZ9 ESTIMADA', 'Trator', 'TRATOR', 'Horímetro', 4500) RETURNING id INTO d;
  INSERT INTO zz(n, obt, esp) VALUES ('cadastro de hoje estimado: 4.900 h passa, 45.000 h não', (frota_leitura_suspeita(d, hoje, 4900) IS NULL) || '/' || (frota_leitura_suspeita(d, hoje, 45000) IS NULL), 'true/false');

  -- ── quilômetros ──
  BEGIN INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade) VALUES (t, cam, hoje, 8000, 'Transporte'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 100); END;
  INSERT INTO zz(n, obt, esp) VALUES ('8.000 km num dia é recusado', msg, 'LEITURA_SUSPEITA: 8.000 km de uso em "ZZ9 CAMINHAO" é mais do que um veículo roda num dia (até 1.200');
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade) VALUES (t, cam, hoje, 800, 'Transporte');
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, observacao) VALUES (t, cam, hoje, 3000, 'Frete longo', 'Gerado pelo frete');
  INSERT INTO zz(n, obt, esp) SELECT '800 km e frete de 3.000 km entram', sum(uso)::text, '3800' FROM frota_apontamentos WHERE maquina_id = cam;
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, atividade, medidor_inicial, medidor_final, uso) VALUES (t, cam, hoje, 'Telemetria', 100000, 110000, 1);
  INSERT INTO zz(n, obt, esp) SELECT '10.000 km desde o cadastro de 30 dias: aceita', quilometragem_atual::text, '110000' FROM maquinas WHERE id = cam;
  BEGIN INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, atividade, medidor_inicial, medidor_final, uso) VALUES (t, cam, hoje, 'Viagem', 11000, 110200, 1); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 37); END;
  INSERT INTO zz(n, obt, esp) VALUES ('hodômetro inicial com dígito a menos', msg, 'LEITURA_SUSPEITA: 99.200 km de uso em');

  -- ── ordem de serviço ──
  BEGIN PERFORM salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'maquina_id', tr, 'tipo', 'corretiva', 'descricao', 'x', 'valor_medidor', 46500)); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 16); END;
  INSERT INTO zz(n, obt, esp) VALUES ('OS com leitura absurda', msg, 'LEITURA_SUSPEITA');
  os := (salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'maquina_id', tr, 'tipo', 'corretiva', 'descricao', 'troca de oleo', 'valor_medidor', 4650))->>'id')::uuid;
  BEGIN PERFORM concluir_manutencao_frota(jsonb_build_object('id', os, 'tenant_id', t, 'responsavel', 'MEC', 'valor_medidor', 46600)); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 16); END;
  INSERT INTO zz(n, obt, esp) VALUES ('concluir OS com leitura absurda', msg, 'LEITURA_SUSPEITA');
  PERFORM concluir_manutencao_frota(jsonb_build_object('id', os, 'tenant_id', t, 'responsavel', 'MEC', 'valor_medidor', 5200, 'leitura_motivo', 'rodou em outra fazenda'));
  INSERT INTO zz(n, obt, esp) SELECT 'concluir com motivo', trim_scale(m.horimetro_atual) || '/' || o.leitura_motivo, '5200/rodou em outra fazenda' FROM maquinas m, manutencao_frota o WHERE m.id = tr AND o.id = os;
  DELETE FROM manutencao_frota WHERE id = os;
  INSERT INTO zz(n, obt, esp) SELECT 'excluir a OS volta o medidor', trim_scale(horimetro_atual)::text, '4650' FROM maquinas WHERE id = tr;

  -- ── checklist: nunca recusado pela leitura ──
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens, leitura_medidor) VALUES (t, f, tr, hoje, bom, 46520) RETURNING id INTO ck;
  INSERT INTO zz(n, obt, esp) SELECT 'checklist absurdo entra, leitura não conta', c.leitura_suspeita || '/' || trim_scale(m.horimetro_atual), 'true/4650' FROM frota_checklists c, maquinas m WHERE c.id = ck AND m.id = tr;
  INSERT INTO zz(n, obt, esp) SELECT 'nem entra no custo por hora', count(*)::text, '0' FROM vw_frota_leituras WHERE maquina_id = tr AND valor_medidor = 46520;
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens, leitura_medidor) VALUES (t, f, tr, hoje - 2, bom, 4560) RETURNING id INTO ck;
  INSERT INTO zz(n, obt, esp) SELECT 'checklist de anteontem que subiu hoje não é suspeito', leitura_suspeita::text, 'false' FROM frota_checklists WHERE id = ck;
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens, leitura_medidor) VALUES (t, f, tr, hoje - 2, bom, 456) RETURNING id INTO ck;
  INSERT INTO zz(n, obt, esp) SELECT 'dígito a menos continua suspeito', leitura_suspeita::text, 'true' FROM frota_checklists WHERE id = ck;

  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens, leitura_medidor) VALUES (t, f, tr, hoje, bom, 4642) RETURNING id INTO ck;
  INSERT INTO zz(n, obt, esp) SELECT 'checklist da manhã que subiu depois do abastecimento do dia', leitura_suspeita::text, 'false' FROM frota_checklists WHERE id = ck;
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens, leitura_medidor) VALUES (t, f, tr, hoje, bom, 4600) RETURNING id INTO ck;
  INSERT INTO zz(n, obt, esp) SELECT 'bem menor que a do mesmo dia é suspeito', leitura_suspeita::text, 'true' FROM frota_checklists WHERE id = ck;

  -- ── troca do medidor ──
  DELETE FROM frota_checklists WHERE maquina_id = tr;   -- os de hoje são do painel velho, e a troca vai ser de ontem
  DELETE FROM abastecimentos WHERE maquina_id = tr AND valor_medidor = 4640;
  UPDATE abastecimentos SET data = hoje - 2 WHERE id = a2;
  PERFORM frota_trocar_medidor(tr, 0, 'painel novo', hoje - 1);
  INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor) VALUES (t, f, tr, hoje, 50, 300, 8) RETURNING id INTO a1;
  BEGIN INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor) VALUES (t, f, tr, hoje, 50, 300, 4660); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 16); END;
  INSERT INTO zz(n, obt, esp) VALUES ('leitura do painel velho depois da troca', msg, 'LEITURA_SUSPEITA');
  INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor) VALUES (t, f, tr, hoje - 2, 50, 300, 4660);
  INSERT INTO zz(n, obt, esp) SELECT 'abastecimento de antes da troca que chegou depois', trim_scale(horimetro_atual)::text, '8' FROM maquinas WHERE id = tr;
  UPDATE abastecimentos SET valor_medidor = 20 WHERE id = a1;
  UPDATE abastecimentos SET valor_medidor = 12 WHERE id = a1;
  INSERT INTO zz(n, obt, esp) SELECT 'corrigir leitura em máquina que já trocou de painel', trim_scale(horimetro_atual)::text, '12' FROM maquinas WHERE id = tr;
  DELETE FROM abastecimentos WHERE id = a1;
  INSERT INTO zz(n, obt, esp) SELECT 'excluir volta à leitura da troca', trim_scale(horimetro_atual)::text, '0' FROM maquinas WHERE id = tr;

  -- ── bloqueio pelo checklist (FRO-04) ──
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens, leitura_medidor) VALUES (t, tr, hoje, ruim, 99999) RETURNING id INTO ck;
  INSERT INTO zz(n, obt, esp) SELECT 'checklist sem fazenda fica na da máquina, e a OS também', (c.fazenda_id = f) || '/' || (o.fazenda_id = f), 'true/true' FROM frota_checklists c JOIN manutencao_frota o ON o.checklist_id = c.id WHERE c.id = ck;
  INSERT INTO zz(n, obt, esp) SELECT 'freio reprovado bloqueia mesmo com leitura absurda', m.status || '/' || count(o.id) || '/' || coalesce(max(o.valor_medidor)::text, '-'), 'broken/1/-' FROM maquinas m LEFT JOIN manutencao_frota o ON o.maquina_id = m.id WHERE m.id = tr GROUP BY m.status;
  BEGIN INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade) VALUES (t, tr, hoje, 8, 'Roçada'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 55); END;
  INSERT INTO zz(n, obt, esp) VALUES ('máquina bloqueada não recebe apontamento', msg, 'A máquina "ZZ9 TRATOR" foi reprovada no checklist de ' || to_char(hoje, 'DD'));
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade) VALUES (t, tr, hoje - 1, 6, 'Roçada');
  INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor) VALUES (t, f, tr, hoje, 20, 100, 9);
  INSERT INTO zz(n, obt, esp) SELECT 'serviço de ontem e abastecimento entram', (SELECT count(*) FROM frota_apontamentos WHERE maquina_id = tr) || '/' || trim_scale(horimetro_atual), '1/9' FROM maquinas WHERE id = tr;
  PERFORM frota_liberar_maquina(tr, 'dono autorizou');
  UPDATE maquinas SET status = 'broken' WHERE id = tr;
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade) VALUES (t, tr, hoje, 2, 'Roçada');
  INSERT INTO zz(n, obt, esp) SELECT 'depois de liberada, o checklist antigo não bloqueia', count(*)::text, '2' FROM frota_apontamentos WHERE maquina_id = tr;
  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  INSERT INTO zz(n, obt, esp) VALUES ('outro cliente não descobre a leitura', coalesce(frota_leitura_suspeita(tr, hoje, 999999), 'nada'), 'nada');
  PERFORM set_config('request.jwt.claims', NULL, true);
  INSERT INTO zz(n, obt, esp) VALUES ('visitante sem login não executa', has_function_privilege('anon', 'public.frota_leitura_suspeita(uuid,date,numeric,uuid,numeric)', 'execute') || '/' || has_function_privilege('authenticated', 'public.fn_frota_leitura_referencia(uuid,date,uuid)', 'execute'), 'false/false');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok ' END || n || ' => ' || coalesce(obt, 'NULO') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || esp || ')' ELSE '' END, E'\n' ORDER BY k) INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'RELATORIO (% falha(s) de %)\n%', falhas, (SELECT count(*) FROM zz), rel;
END $caso$;
