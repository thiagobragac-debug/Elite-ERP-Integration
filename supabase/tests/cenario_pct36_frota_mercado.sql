-- PCT-36 — cenário de ensaio (FRO-11, FRO-12, FRO-13, FRO-14, MER-11).
-- Uso (ensaia as migrations 20270307100000..130000 e termina em erro = rollback; dados ZZ36 próprios):
--   cat supabase/migrations/20270307{10,11,12,13}0000_*.sql supabase/tests/cenario_pct36_frota_mercado.sql > t.sql
--   npx supabase db query --linked -f t.sql
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_trator uuid; v_impl uuid; v_caminhao uuid;
  v_diesel uuid; v_gasol uuid; v_arla uuid;
  v_r jsonb; v_ab record; v_m record; v_n int; v_os uuid; v_os2 uuid; v_ap uuid; v_cl uuid; v_msg text; v_txt text; v_f1 uuid;
  v_base jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);

  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, combustivel, capacidade_tanque, horimetro_atual, status)
    VALUES (T, F, 'ZZ36 Trator', 'Trator', 'horimetro', 'Diesel S10', 300, 100, 'active') RETURNING id INTO v_trator;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status)
    VALUES (T, F, 'ZZ36 Grade', 'Implemento', 'horimetro', 10, 'active') RETURNING id INTO v_impl;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida) VALUES (T, F, 'ZZ36 Diesel S10', 'L', 'L') RETURNING id INTO v_diesel;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida) VALUES (T, F, 'ZZ36 Gasolina comum', 'L', 'L') RETURNING id INTO v_gasol;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, unidade_medida) VALUES (T, F, 'ZZ36 Arla 32', 'L', 'L') RETURNING id INTO v_arla;

  -- FRO-11: classificação
  INSERT INTO _r(ok,teste,detalhe) VALUES (
    fn_frota_classe_combustivel('Diesel S10') = 'DIESEL_S10' AND fn_frota_classe_combustivel('Arla 32') = 'ARLA'
    AND fn_frota_classe_combustivel('Óleo lubrificante 15W40') = 'LUBRIFICANTE' AND fn_frota_classe_combustivel('Álcool') = 'ETANOL'
    AND NOT fn_frota_combustivel_diverge('DIESEL', 'DIESEL_S500') AND fn_frota_combustivel_diverge('DIESEL_S10', 'DIESEL_S500'),
    '11a classe e divergência de combustível', NULL);

  -- 11b) 100 L de diesel + 5 L de Arla: litros = 100, litros_arla = 5
  v_r := registrar_abastecimento(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_trator, 'data', v_hoje,
      'is_interno', false, 'itens', jsonb_build_array(
        jsonb_build_object('produto_id', v_diesel, 'quantidade', 100, 'custo_unitario', 6),
        jsonb_build_object('produto_id', v_arla, 'quantidade', 5, 'custo_unitario', 4))));
  SELECT litros, litros_arla, valor_total INTO v_ab FROM abastecimentos WHERE id = (v_r->>'id')::uuid;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_ab.litros = 100 AND v_ab.litros_arla = 5 AND v_ab.valor_total = 620,
    '11b diesel + Arla: litros só do combustível', v_ab.litros || ' / ' || v_ab.litros_arla || ' / ' || v_ab.valor_total);

  -- 11c) gasolina em trator a diesel pede confirmação; com confirmar_combustivel passa
  BEGIN
    PERFORM registrar_abastecimento(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_trator, 'data', v_hoje,
      'is_interno', false, 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_gasol, 'quantidade', 10, 'custo_unitario', 6))));
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, '11c gasolina em trator diesel recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'COMBUSTIVEL_DIVERGENTE%', '11c gasolina em trator diesel recusada', left(SQLERRM, 90));
  END;
  v_r := registrar_abastecimento(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_trator, 'data', v_hoje,
      'is_interno', false, 'confirmar_combustivel', true,
      'itens', jsonb_build_array(jsonb_build_object('produto_id', v_gasol, 'quantidade', 10, 'custo_unitario', 6))));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'success')::boolean, '11d com confirmação o lançamento passa', v_r::text);

  -- 11e) 500 L em tanque de 300 L é recusado pelo servidor
  BEGIN
    PERFORM registrar_abastecimento(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_trator, 'data', v_hoje,
      'is_interno', false, 'itens', jsonb_build_array(jsonb_build_object('produto_id', v_diesel, 'quantidade', 500, 'custo_unitario', 6))));
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, '11e 500 L em tanque de 300 L recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'CAPACIDADE_TANQUE%', '11e 500 L em tanque de 300 L recusado', left(SQLERRM, 90));
  END;

  -- FRO-12: checklist atualiza o medidor; leitura menor só marca suspeita
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, leitura_medidor, itens)
    VALUES (T, F, v_trator, v_hoje, 150, '[{"item":"Óleo","ok":true}]'::jsonb) RETURNING id INTO v_cl;
  SELECT horimetro_atual INTO v_n FROM maquinas WHERE id = v_trator;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 150, '12a checklist com leitura maior atualiza o horímetro', v_n::text);
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, leitura_medidor, itens)
    VALUES (T, F, v_trator, v_hoje, 120, '[{"item":"Óleo","ok":true}]'::jsonb) RETURNING id INTO v_cl;
  SELECT m.horimetro_atual, c.leitura_suspeita INTO v_m FROM maquinas m, frota_checklists c WHERE m.id = v_trator AND c.id = v_cl;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_m.horimetro_atual = 150 AND v_m.leitura_suspeita, '12b leitura menor: não bloqueia, marca suspeita', v_m::text);

  -- FRO-12: implemento acumula as horas do apontamento
  INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, data, uso, atividade, implemento_id)
    VALUES (T, F, v_trator, v_hoje, 6, 'ZZ36 gradagem', v_impl) RETURNING id INTO v_ap;
  SELECT horimetro_atual INTO v_n FROM maquinas WHERE id = v_impl;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 16, '12c apontar 6 h com a grade soma 6 h no horímetro dela (10 + 6)', v_n::text);
  UPDATE frota_apontamentos SET uso = 4 WHERE id = v_ap;
  SELECT horimetro_atual INTO v_n FROM maquinas WHERE id = v_impl;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 14, '12d corrigir o apontamento ajusta a diferença', v_n::text);
  DELETE FROM frota_apontamentos WHERE id = v_ap;
  SELECT horimetro_atual INTO v_n FROM maquinas WHERE id = v_impl;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 10, '12e apagar o apontamento devolve as horas', v_n::text);

  -- FRO-14: checklist reprovado acrescenta a falha nova na OS existente (inclusive aguardando peças)
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens)
    VALUES (T, F, v_trator, v_hoje, '[{"item":"Freios","ok":false,"critico":true}]'::jsonb);
  SELECT id INTO v_os FROM manutencao_frota WHERE maquina_id = v_trator AND checklist_id IS NOT NULL;
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens)
    VALUES (T, F, v_trator, v_hoje, '[{"item":"Direção","ok":false,"critico":true}]'::jsonb);
  SELECT count(*), max(descricao) INTO v_n, v_txt FROM manutencao_frota WHERE maquina_id = v_trator AND checklist_id IS NOT NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1 AND v_txt LIKE '%Freios%' AND v_txt LIKE '%Direção%', '14a segunda falha entra na mesma OS', v_n || ' | ' || replace(v_txt, E'\n', ' // '));
  UPDATE manutencao_frota SET status = 'waiting_parts' WHERE id = v_os;
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens)
    VALUES (T, F, v_trator, v_hoje, '[{"item":"Embreagem","ok":false,"critico":true}]'::jsonb);
  SELECT count(*), max(descricao) INTO v_n, v_txt FROM manutencao_frota WHERE maquina_id = v_trator AND checklist_id IS NOT NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1 AND v_txt LIKE '%Embreagem%', '14b OS aguardando peças recebe a falha, sem segunda OS', v_n::text);
  -- 14c) repetir a mesma falha não duplica o texto
  INSERT INTO frota_checklists (tenant_id, fazenda_id, maquina_id, data, itens)
    VALUES (T, F, v_trator, v_hoje, '[{"item":"Direção","ok":false,"critico":true}]'::jsonb);
  SELECT descricao INTO v_txt FROM manutencao_frota WHERE id = v_os;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((length(v_txt) - length(replace(v_txt, 'Direção', ''))) / length('Direção') = 1,
    '14c repetir a mesma falha no dia não duplica o texto', replace(v_txt, E'\n', ' // '));

  -- FRO-13: concluir exige responsável e, na preventiva, a leitura do medidor
  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status)
    VALUES (T, F, v_trator, 'preventiva', 'ZZ36 revisão', v_hoje, 'open') RETURNING id INTO v_os2;
  BEGIN
    UPDATE manutencao_frota SET status = 'completed' WHERE id = v_os2;
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, '13a concluir sem responsável recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Informe o responsável%', '13a concluir sem responsável recusado', left(SQLERRM, 90));
  END;
  BEGIN
    UPDATE manutencao_frota SET status = 'completed', responsavel = 'ZZ36' WHERE id = v_os2;
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, '13b preventiva sem leitura recusada', 'aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'Informe a leitura%', '13b preventiva sem leitura recusada', left(SQLERRM, 90));
  END;
  UPDATE manutencao_frota SET status = 'completed', responsavel = 'ZZ36', valor_medidor = 160 WHERE id = v_os2;
  SELECT count(*) INTO v_n FROM manutencao_frota WHERE id = v_os2 AND status = 'completed';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1, '13c com responsável e leitura conclui', v_n::text);

  -- MER-11: taxa de prazo é parâmetro do cliente
  SELECT id INTO v_f1 FROM fazendas WHERE tenant_id = T ORDER BY created_at ASC, id ASC LIMIT 1;
  v_base := fn_preco_boi_praca(T, v_f1);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_base->>'taxa_mensal_pct')::numeric = 1, 'MER-11a padrão 1% ao mês', v_base->>'taxa_mensal_pct');
  UPDATE fazendas SET configuracoes = jsonb_set(COALESCE(configuracoes, '{}'::jsonb), '{pecuaria,taxaDescontoPrazoMes}', '2.5', true) WHERE id = v_f1;
  v_base := fn_preco_boi_praca(T, v_f1);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v_base->>'taxa_mensal_pct')::numeric = 2.5, 'MER-11b taxa do cliente vale', v_base->>'taxa_mensal_pct');
EXCEPTION WHEN OTHERS THEN
  INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'ERRO no cenário', SQLERRM);
END $t$;

DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-36 (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
