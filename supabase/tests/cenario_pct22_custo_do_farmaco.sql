-- Cenário PCT-22 (D-10): custo do fármaco do manejo reprodutivo pela data do evento. Termina em RAISE: nada fica.
--   npx supabase db query --linked -f supabase/tests/cenario_pct22_custo_do_farmaco.sql
-- Antes de aplicar a migration 20270105140000: BEGIN; + migration + este arquivo + ROLLBACK;.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep uuid; v_terc uuid; v_p uuid; v_a uuid; v_ev uuid; v_ev2 uuid; v_ev3 uuid; v_ins jsonb;
  v_x numeric; v_y numeric; v_n int; v_txt text; v_ok int := 0; v_falha int := 0; v_res text := '';
  v_prod jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  v_ins := jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f);
  CREATE TEMP TABLE zz(ok boolean, txt text) ON COMMIT DROP;

  SELECT id INTO v_dep FROM depositos WHERE tenant_id = v_t AND deleted_at IS NULL AND fazenda_id = v_f AND COALESCE(de_terceiros, false) = false ORDER BY created_at LIMIT 1;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, de_terceiros, proprietario_nome) VALUES (v_t, v_f, 'ZZ22 Terceiros', true, 'ZZ22 Dono') RETURNING id INTO v_terc;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio) VALUES (v_t, 'ZZ22 Fármaco', 'ml', true, 4) RETURNING id INTO v_p;
  -- 10 dias atrás: 100 ml a R$ 2; 3 dias atrás: +100 ml a R$ 6 (média atual = 4)
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (v_t, v_f, v_p, v_dep, 'ENTRADA', 100, 2, v_hoje - 10, 'ZZ22 entrada 1'),
           (v_t, v_f, v_p, v_dep, 'ENTRADA', 100, 6, v_hoje - 3, 'ZZ22 entrada 2'),
           (v_t, v_f, v_p, v_terc, 'ENTRADA', 50, 0, v_hoje - 10, 'ZZ22 remessa do dono');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, data_nascimento) VALUES (v_t, v_f, 'ZZ22-C1', 'F', 'Nelore', 'ATIVO', v_hoje - 2000) RETURNING id INTO v_a;
  v_prod := jsonb_build_array(jsonb_build_object('produto_id', v_p, 'quantidade', 2, 'deposito_id', v_dep));

  -- Evento de 8 dias atrás: só havia a 1ª entrada, média R$ 2
  v_ev := register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',v_hoje - 8,'status','completed'), v_a, NULL, v_prod, v_ins);
  SELECT valor_unitario_aplicado, valor_total_aplicado INTO v_x, v_y FROM sanidade_animais sa JOIN sanidade s ON s.id = sa.sanidade_id WHERE s.observacao LIKE '%[REF:' || v_ev || ']%';
  INSERT INTO zz VALUES (v_x = 2 AND v_y = 4, format('D-10 retroativo: animal a R$ %s por ml, total %s (esperado 2 e 4)', v_x, v_y));
  SELECT custo_unitario INTO v_x FROM movimentacoes_estoque WHERE tipo = 'SAIDA' AND origem_destino LIKE '%[REF:' || v_ev || ']%';
  INSERT INTO zz VALUES (v_x = 2, 'D-10 retroativo: a saída do razão grava o mesmo custo (' || v_x || ')');
  SELECT custo INTO v_x FROM eventos_reprodutivos WHERE id = v_ev;
  INSERT INTO zz VALUES (v_x = 4, 'D-10 retroativo: custo do evento = 4 (' || v_x || ')');

  -- Evento de hoje: custo atual do depósito, igual no animal e no razão
  v_ev2 := register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',v_hoje,'status','completed'), v_a, NULL, v_prod, v_ins);
  SELECT sa.valor_unitario_aplicado INTO v_x FROM sanidade_animais sa JOIN sanidade s ON s.id = sa.sanidade_id WHERE s.observacao LIKE '%[REF:' || v_ev2 || ']%';
  SELECT custo_unitario INTO v_y FROM movimentacoes_estoque WHERE tipo = 'SAIDA' AND origem_destino LIKE '%[REF:' || v_ev2 || ']%';
  INSERT INTO zz VALUES (v_x = v_y AND v_x > 2, format('D-10 hoje: animal e razão com o mesmo custo (%s e %s)', v_x, v_y));

  -- Edição com troca de fármaco: estorna e grava de novo com o custo da data
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',v_hoje - 8,'status','completed','substituir_produtos',true), v_a, NULL,
    jsonb_build_array(jsonb_build_object('produto_id', v_p, 'quantidade', 3, 'deposito_id', v_dep)), v_ins, v_ev);
  SELECT sum(sa.valor_total_aplicado) INTO v_x FROM sanidade_animais sa JOIN sanidade s ON s.id = sa.sanidade_id WHERE s.observacao LIKE '%[REF:' || v_ev || ']%' AND s.deleted_at IS NULL;
  SELECT custo INTO v_y FROM eventos_reprodutivos WHERE id = v_ev;
  INSERT INTO zz VALUES (v_x = 6 AND v_y = 6, format('D-10 edição: 3 ml a R$ 2 = 6 no animal e no evento (%s e %s)', v_x, v_y));

  -- Depósito de terceiros: custo zero no razão e no animal
  v_ev3 := register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',v_hoje - 8,'status','completed'), v_a, NULL,
    jsonb_build_array(jsonb_build_object('produto_id', v_p, 'quantidade', 2, 'deposito_id', v_terc)), v_ins);
  SELECT sa.valor_unitario_aplicado INTO v_x FROM sanidade_animais sa JOIN sanidade s ON s.id = sa.sanidade_id WHERE s.observacao LIKE '%[REF:' || v_ev3 || ']%';
  SELECT custo_unitario INTO v_y FROM movimentacoes_estoque WHERE tipo = 'SAIDA' AND origem_destino LIKE '%[REF:' || v_ev3 || ']%';
  SELECT custo INTO v_n FROM eventos_reprodutivos WHERE id = v_ev3;
  INSERT INTO zz VALUES (v_x = 0 AND v_y = 0 AND v_n = 0, format('D-10 terceiros: custo zero no animal, no razão e no evento (%s, %s, %s)', v_x, v_y, v_n));

  -- Data antes de qualquer entrada: o estoque recusa (saldo retroativo) e nada é gravado
  BEGIN
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','IATF','data_evento',v_hoje - 20,'status','completed'), v_a, NULL, v_prod, v_ins);
    INSERT INTO zz VALUES (false, 'D-10 data antes da 1ª entrada deveria ser recusada');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO zz VALUES (SQLERRM LIKE '%SALDO_RETROATIVO%' OR SQLERRM ILIKE '%saldo%', 'D-10 data antes da 1ª entrada é recusada: ' || left(SQLERRM, 90));
  END;

  -- Evento sem fármaco continua funcionando
  PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',v_hoje - 1,'status','completed','resultado','Vazia'), v_a, 'Vazia', '[]', v_ins);
  INSERT INTO zz VALUES (true, 'evento sem fármaco segue funcionando');

  SELECT count(*) FILTER (WHERE ok), count(*) FILTER (WHERE ok IS NOT TRUE), string_agg(CASE WHEN ok THEN 'OK    ' ELSE 'FALHA ' END || coalesce(txt, '(nulo)'), E'\n') INTO v_ok, v_falha, v_res FROM zz;
  RAISE EXCEPTION E'RESULTADO: % OK, % FALHA (rollback)\n%', v_ok, v_falha, v_res;
END
$cenario$;
