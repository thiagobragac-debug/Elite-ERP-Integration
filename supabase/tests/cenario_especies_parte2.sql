-- Etapa 1, parte 2: um lote, confinamento ou embarque tem uma espécie só (migration 20270509120000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje();
  forn uuid; lb uuid; le uuid; lv uuid; p1 uuid; b1 uuid; b2 uuid; b3 uuid; e1 uuid; e2 uuid; ev uuid; c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid();
  j jsonb; r record; rel text := ''; falhas int := 0; msg text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(e) || '{"id":"zz_equino","nome":"ZZ Equinos","vende_por_arroba":false}')).* FROM especies e WHERE id = 'bovino';
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, f, 'ZZ2 bois') RETURNING id INTO lb;
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, f, 'ZZ2 vazio') RETURNING id INTO lv;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, especie_id, aptidao_id) VALUES (t, f, 'ZZ2 tropa', 'zz_equino', 'lida') RETURNING id INTO le;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area) VALUES (t, f, 'ZZ2 pasto', 50) RETURNING id INTO p1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, data_entrada, lote_id) VALUES (t, f, 'ZZ2B1', 'M', 'ATIVO', 400, hoje - 9, lb) RETURNING id INTO b1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, data_entrada) VALUES (t, f, 'ZZ2B2', 'F', 'ATIVO', 400, hoje - 9) RETURNING id INTO b2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, data_entrada) VALUES (t, f, 'ZZ2B3', 'M', 'ATIVO', 400, hoje - 9) RETURNING id INTO b3;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, data_entrada, especie_id, aptidao_id) VALUES (t, f, 'ZZ2E1', 'M', 'ATIVO', 400, hoje - 9, 'zz_equino', 'lida') RETURNING id INTO e1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, data_entrada, especie_id, aptidao_id, lote_id) VALUES (t, f, 'ZZ2E2', 'F', 'ATIVO', 400, hoje - 9, 'zz_equino', 'lida', le) RETURNING id INTO e2;

  BEGIN INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, lote_id) VALUES (t, f, 'ZZ2X', 'M', 'ATIVO', le); msg := 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('cadastro de boi em lote de tropa', msg, 'O lote "ZZ2 tropa" é só de zz equinos, e o animal ZZ2X é de outra espécie (bovinos). Escolha um lote da mesma espécie.');

  j := public.assign_animals(ARRAY[e1], lb, hoje, 'zz', t, u);
  INSERT INTO zz(n, obt, esp) VALUES ('associar cavalo a lote de boi: recado da função', j->>'error', 'O lote "ZZ2 bois" é só de bovinos: 1 animal(is) selecionado(s) de outra espécie.');
  j := public.assign_animals(ARRAY[b2], lb, hoje, 'zz', t, u);
  INSERT INTO zz(n, obt, esp) VALUES ('associar boi a lote de boi', j->>'success', 'true');
  j := public.assign_animals(ARRAY[e1], le, hoje, 'zz', t, u);
  INSERT INTO zz(n, obt, esp) VALUES ('associar cavalo a lote de tropa', j->>'success', 'true');
  j := public.relocate_animals(ARRAY[e1], le, lb, hoje, 'zz', t, u);
  INSERT INTO zz(n, obt, esp) VALUES ('remanejar cavalo para lote de boi', coalesce(j->>'error', 'ACEITOU'), 'O lote "ZZ2 bois" é só de bovinos: 1 animal(is) selecionado(s) de outra espécie.');

  -- caminho que não passa pela função de conferência: só a tabela segura
  PERFORM set_config('tauze.mover_animal', '1', true);
  BEGIN UPDATE animais SET lote_id = lb WHERE id = e2; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 32); END;
  INSERT INTO zz(n, obt, esp) VALUES ('gravação direta também é recusada', msg, 'O lote "ZZ2 bois" é só de bovino');
  BEGIN UPDATE animais SET especie_id = 'zz_equino' WHERE id = b1; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 32); END;
  INSERT INTO zz(n, obt, esp) VALUES ('trocar a espécie do animal dentro do lote', msg, 'O lote "ZZ2 bois" é só de bovino');

  BEGIN UPDATE lotes SET especie_id = 'zz_equino' WHERE id = lb; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('lote com animais não troca de espécie', msg, 'O lote "ZZ2 bois" tem animais e não pode trocar de espécie.');
  UPDATE lotes SET especie_id = 'zz_equino' WHERE id = lv;
  UPDATE lotes SET nome = 'ZZ2 bois editado' WHERE id = lb;
  INSERT INTO zz(n, obt, esp) SELECT 'lote vazio troca, e editar o nome segue livre', string_agg(nome || '=' || especie_id, ',' ORDER BY nome), 'ZZ2 bois editado=bovino,ZZ2 vazio=zz_equino' FROM lotes WHERE id IN (lb, lv);

  -- pasto pode misturar
  PERFORM set_config('tauze.mover_animal', '1', true);
  BEGIN UPDATE animais SET pasto_id = p1 WHERE id IN (b3, e1); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('pasto aceita boi e cavalo juntos', msg, 'ACEITOU');

  -- confinamento: vale a espécie do lote, mesmo que a tela mande outra
  PERFORM public.iniciar_ciclo_confinamento(t, jsonb_build_object('fazenda_id', f, 'nome_curral', 'ZZ2 curral', 'lote_id', lb, 'capacidade_animais', 10, 'dof_alvo', 100,
    'data_inicio', (hoje - 1)::text, 'especie_id', 'zz_equino', 'aptidao_id', 'lida'), true);
  INSERT INTO zz(n, obt, esp) SELECT 'confinamento pega a espécie do lote', max(especie_id || '/' || aptidao_id), 'bovino/corte' FROM confinamento WHERE lote_id = lb;

  -- cria no lote da mãe
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status) VALUES (t, f, e2, 'Parto', hoje - 1, 'pending') RETURNING id INTO ev;
  PERFORM public.reproducao_criar_cria(ev, t, '{"brinco":"ZZ2POTRO","sexo":"M","peso_nascimento":45}'::jsonb, NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'potro nasce equino, no lote da égua', max(especie_id || '/' || (lote_id = le)::text), 'zz_equino/true' FROM animais WHERE tenant_id = t AND brinco = 'ZZ2POTRO';

  -- compra
  SELECT id INTO forn FROM parceiros WHERE tenant_id = t ORDER BY created_at LIMIT 1;
  PERFORM public.rpc_registrar_compra_animais(t, jsonb_build_object('id', c1, 'fazenda_id', f, 'fornecedor_id', forn, 'data_compra', hoje - 1, 'quantidade_cabecas', 1, 'peso_total_kg', 200, 'valor_total', 3000),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ2C1', 'sexo', 'F', 'peso_inicial', 200, 'fazenda_id', f, 'valor_compra', 3000)));
  INSERT INTO zz(n, obt, esp) SELECT 'compra sem informar espécie', max(especie_id || '/' || aptidao_id), 'bovino/corte' FROM animais WHERE lote_compra_id = c1;
  PERFORM public.rpc_registrar_compra_animais(t, jsonb_build_object('id', c2, 'fazenda_id', f, 'fornecedor_id', forn, 'data_compra', hoje - 1, 'quantidade_cabecas', 1, 'peso_total_kg', 200, 'valor_total', 3000),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ2C2', 'sexo', 'F', 'peso_inicial', 200, 'fazenda_id', f, 'lote_id', le, 'valor_compra', 3000)));
  INSERT INTO zz(n, obt, esp) SELECT 'compra direto para o lote de tropa', max(especie_id || '/' || aptidao_id), 'zz_equino/lida' FROM animais WHERE lote_compra_id = c2;

  -- embarque
  BEGIN
    PERFORM public.process_romaneio_embarque(jsonb_build_object('tipo_destino', 'VENDA', 'valorTotal', 5000, 'preco_por_arroba', 300, 'confirma_carencia_venda', true,
      'formData', jsonb_build_object('comprador', 'ZZ2', 'destino', 'X', 'gta_numero', 'ZZ2-1', 'data_embarque', hoje),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id', b3, 'peso_kg', 400, 'brinco', 'ZZ2B3'), jsonb_build_object('animal_id', e1, 'peso_kg', 400, 'brinco', 'ZZ2E1'))), t, f);
    msg := 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 31); END;
  INSERT INTO zz(n, obt, esp) VALUES ('embarque com boi e cavalo juntos', msg, 'Um embarque leva uma espécie só');
  BEGIN
    PERFORM public.process_romaneio_embarque(jsonb_build_object('tipo_destino', 'VENDA', 'valorTotal', 5000, 'preco_por_arroba', 300, 'confirma_carencia_venda', true,
      'formData', jsonb_build_object('comprador', 'ZZ2', 'destino', 'X', 'gta_numero', 'ZZ2-2', 'data_embarque', hoje),
      'composicaoCarga', jsonb_build_array(jsonb_build_object('animal_id', b3, 'peso_kg', 400, 'brinco', 'ZZ2B3'), jsonb_build_object('animal_id', b2, 'peso_kg', 400, 'brinco', 'ZZ2B2'))), t, f);
    SELECT max(especie_id || '/' || aptidao_id) INTO msg FROM romaneios WHERE tenant_id = t AND gta_numero = 'ZZ2-2';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('embarque só de bois grava a espécie dos animais', msg, 'bovino/corte');

  INSERT INTO zz(n, obt, esp) SELECT 'registros antigos sem espécie', ((SELECT count(*) FROM confinamento WHERE especie_id IS NULL AND lote_id IS NOT NULL)
    + (SELECT count(*) FROM romaneios x WHERE especie_id IS NULL AND EXISTS (SELECT 1 FROM romaneios_animais ra WHERE ra.romaneio_id = x.id)))::text, '0';
  INSERT INTO zz(n, obt, esp) SELECT 'gatilhos ligados', count(*) FILTER (WHERE tgenabled <> 'O')::text, '0' FROM pg_trigger WHERE tgrelid IN ('confinamento'::regclass, 'romaneios'::regclass, 'animais'::regclass, 'lotes'::regclass) AND NOT tgisinternal;

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; END IF;
    rel := rel || CASE WHEN r.obt IS NOT DISTINCT FROM r.esp THEN 'OK    ' ELSE 'FALHA ' END || r.n || ': ' || left(coalesce(r.obt, 'nulo'), 150) || CASE WHEN r.obt IS DISTINCT FROM r.esp THEN ' (esperado ' || r.esp || ')' ELSE '' END || E'\n';
  END LOOP;
  RAISE EXCEPTION E'CENARIO (rollback) falhas=%\n%', falhas, rel;
END
$caso$;
