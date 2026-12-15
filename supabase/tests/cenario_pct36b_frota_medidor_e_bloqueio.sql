-- PCT-36b — cenário de ensaio (troca de medidor, bloqueio da máquina no checklist, liberação).
-- Uso (migrations ainda não aplicadas; termina em erro = rollback):
--   cat supabase/migrations/20270310{10,11}0000_*.sql supabase/tests/cenario_pct36b_frota_medidor_e_bloqueio.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- Contra migrations já aplicadas: rodar só o cenário. Dados ZZ36B próprios, tudo revertido.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_m2 uuid; v_m3 uuid; v_prod uuid; v_plano uuid; v_pneu uuid; v_r jsonb; v_x record; v_n int; v_txt text; v_f1 uuid; v_os uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);

  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, combustivel, horimetro_atual, ultimo_medidor_revisao, valor_compra, vida_util_uso, medidor_aquisicao, status)
    VALUES (T, F, 'ZZ36B Trator', 'Trator', 'horimetro', 'Diesel', 5200, 5000, 100000, 5000, 0, 'active') RETURNING id INTO v_m;
  INSERT INTO manutencao_planos (tenant_id, fazenda_id, maquina_id, descricao, intervalo_medidor, ultimo_medidor)
    VALUES (T, F, v_m, 'ZZ36B Filtro', 250, 5100) RETURNING id INTO v_plano;
  INSERT INTO frota_pneus (tenant_id, maquina_id, posicao, status, medidor_instalacao)
    VALUES (T, v_m, 'DE', 'EM_USO', 5150) RETURNING id INTO v_pneu;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida) VALUES (T, F, 'ZZ36B Diesel', 'L', 'L') RETURNING id INTO v_prod;
  PERFORM registrar_abastecimento(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_m, 'data', v_hoje - 5, 'valor_medidor', 5190,
      'is_interno', false, 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'quantidade', 50, 'custo_unitario', 6))));

  -- sem troca registrada, leitura menor é recusada (regra antiga preservada)
  BEGIN
    PERFORM registrar_abastecimento(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_m, 'data', v_hoje, 'valor_medidor', 12,
      'is_interno', false, 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'quantidade', 50, 'custo_unitario', 6))));
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'A1 leitura menor sem troca recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%menor que a do abastecimento anterior%', 'A1 leitura menor sem troca recusada', left(SQLERRM, 80));
  END;

  -- validações da RPC
  BEGIN PERFORM frota_trocar_medidor(v_m, 0, '  ', v_hoje);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'A2 troca sem motivo recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Informe o motivo%', 'A2 troca sem motivo recusada', left(SQLERRM, 60)); END;
  BEGIN PERFORM frota_trocar_medidor(v_m, 5200, 'x', v_hoje);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'A3 leitura igual à atual recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'A leitura nova é igual%', 'A3 leitura igual à atual recusada', left(SQLERRM, 60)); END;

  -- troca: 5.200 h → painel novo em 0 h
  v_r := frota_trocar_medidor(v_m, 0, 'ZZ36B painel trocado', v_hoje);
  SELECT horimetro_atual, medidor_deslocamento, ultimo_medidor_revisao INTO v_x FROM maquinas WHERE id = v_m;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.horimetro_atual = 0 AND v_x.medidor_deslocamento = 5200 AND v_x.ultimo_medidor_revisao = -200,
    'A4 troca: leitura 0, deslocamento 5200, revisão deslocada (5000 → -200)', v_x::text);
  SELECT ultimo_medidor INTO v_n FROM manutencao_planos WHERE id = v_plano;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = -100, 'A5 plano do filtro deslocado (5100 → -100)', v_n::text);
  SELECT ultimo_medidor INTO v_n FROM manutencao_planos WHERE maquina_id = v_m AND revisao_base;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = -200, 'A6 revisão geral espelhada uma vez só (-200)', v_n::text);
  SELECT medidor_instalacao INTO v_n FROM frota_pneus WHERE id = v_pneu;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = -50, 'A7 pneu em uso deslocado (5150 → -50)', v_n::text);

  -- abastecimento com a leitura nova do painel é aceito
  v_r := registrar_abastecimento(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_m, 'data', v_hoje, 'valor_medidor', 12,
      'is_interno', false, 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_prod, 'quantidade', 50, 'custo_unitario', 6))));
  SELECT horimetro_atual INTO v_n FROM maquinas WHERE id = v_m;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'success')::boolean AND v_n = 12, 'A8 abastecimento com leitura 12 h aceito depois da troca', v_n::text);

  -- custo por hora: só a leitura da escala atual; depreciação usa o deslocamento
  SELECT leituras, depreciada INTO v_x FROM vw_frota_custo_maquina WHERE maquina_id = v_m;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.leituras = 1 AND v_x.depreciada, 'A9 custo/h só lê a escala nova; uso desde a compra contínuo (5.212 h ≥ vida útil 5.000)', v_x::text);

  -- ── bloqueio no checklist reprovado ──
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status)
    VALUES (T, F, 'ZZ36B Caminhão', 'Caminhão', 'hodometro', 10, 'active') RETURNING id INTO v_m2;
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens)
    VALUES (T, F, v_m2, v_hoje, '[{"item":"Freios","ok":false,"critico":true},{"item":"Retrovisor","ok":false,"critico":false}]'::jsonb);
  SELECT status INTO v_txt FROM maquinas WHERE id = v_m2;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_txt = 'broken', 'B1 checklist com item crítico reprovado: máquina fica Quebrada', v_txt);
  SELECT count(*) INTO v_n FROM manutencao_frota WHERE maquina_id = v_m2 AND descricao LIKE 'Checklist reprovado:%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1, 'B2 uma OS do item crítico', v_n::text);
  SELECT count(*), max(descricao) INTO v_n, v_txt FROM manutencao_frota WHERE maquina_id = v_m2 AND descricao LIKE 'Pendências do checklist%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1 AND v_txt LIKE '%Retrovisor%', 'B3 item não crítico vira OS de pendências', v_n || ' | ' || v_txt);
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens)
    VALUES (T, F, v_m2, v_hoje, '[{"item":"Luz de ré","ok":false,"critico":false}]'::jsonb);
  SELECT count(*), max(descricao) INTO v_n, v_txt FROM manutencao_frota WHERE maquina_id = v_m2 AND descricao LIKE 'Pendências do checklist%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1 AND v_txt LIKE '%Luz de ré%', 'B4 nova pendência entra na mesma OS', v_n || ' | ' || replace(v_txt, E'\n', ' // '));
  SELECT status INTO v_txt FROM maquinas WHERE id = v_m2;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_txt = 'broken', 'B4b pendência não crítica não muda a situação (segue Quebrada pelo item crítico)', v_txt);

  -- liberar sem concluir a OS
  BEGIN PERFORM frota_liberar_maquina(v_m2, ' ');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'B5 liberar sem motivo recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Informe o motivo%', 'B5 liberar sem motivo recusado', left(SQLERRM, 60)); END;
  PERFORM frota_liberar_maquina(v_m2, 'ZZ36B liberado pelo gerente');
  SELECT status INTO v_txt FROM maquinas WHERE id = v_m2;
  SELECT count(*) INTO v_n FROM frota_liberacoes WHERE maquina_id = v_m2;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_txt = 'active' AND v_n = 1, 'B6 liberar volta a Operacional e registra o motivo', v_txt || ' / ' || v_n);
  BEGIN PERFORM frota_liberar_maquina(v_m2, 'de novo');
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'B7 liberar máquina que não está bloqueada recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%não está bloqueada%', 'B7 liberar máquina que não está bloqueada recusado', left(SQLERRM, 60)); END;

  -- concluir a OS corretiva devolve a máquina quebrada a Operacional
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens)
    VALUES (T, F, v_m2, v_hoje, '[{"item":"Direção","ok":false,"critico":true}]'::jsonb);
  SELECT status INTO v_txt FROM maquinas WHERE id = v_m2;
  SELECT id INTO v_os FROM manutencao_frota WHERE maquina_id = v_m2 AND status IN ('open','in_progress','waiting_parts') AND descricao LIKE 'Checklist reprovado:%' ORDER BY created_at DESC LIMIT 1;
  UPDATE manutencao_frota SET status = 'completed', responsavel = 'ZZ36B' WHERE id = v_os;
  SELECT status INTO v_x FROM maquinas WHERE id = v_m2;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_txt = 'broken' AND v_x.status = 'active', 'B8 bloqueia de novo e concluir a OS devolve a Operacional', v_txt || ' → ' || v_x.status);

  -- parâmetro do cliente desliga o bloqueio
  SELECT id INTO v_f1 FROM fazendas WHERE tenant_id = T ORDER BY created_at ASC, id ASC LIMIT 1;
  UPDATE fazendas SET configuracoes = jsonb_set(COALESCE(configuracoes, '{}'::jsonb), '{pecuaria,frotaChecklistBloqueia}', '0', true) WHERE id = v_f1;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status)
    VALUES (T, F, 'ZZ36B Pá', 'Pá carregadeira', 'horimetro', 10, 'active') RETURNING id INTO v_m3;
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens)
    VALUES (T, F, v_m3, v_hoje, '[{"item":"Freios","ok":false,"critico":true}]'::jsonb);
  SELECT status INTO v_txt FROM maquinas WHERE id = v_m3;
  SELECT count(*) INTO v_n FROM manutencao_frota WHERE maquina_id = v_m3;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_txt = 'active' AND v_n = 1, 'B9 com frotaChecklistBloqueia = 0 abre a OS e não bloqueia', v_txt || ' / ' || v_n);
EXCEPTION WHEN OTHERS THEN
  INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'ERRO no cenário', SQLERRM);
END $t$;

DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-36b (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
