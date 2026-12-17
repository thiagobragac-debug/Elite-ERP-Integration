-- Cenário PCT-38 / INT-17 · gatilho de custo da sanidade respeita o custo pela data. Rodar DEPOIS do _pct04_preambulo.sql.
-- Ensaio: bash scripts/ensaio-pct38.sh "supabase/migrations/20270402300000_*.sql" supabase/tests/cenario_pct38_gatilho_sanidade.sql
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_p uuid; v_a uuid; v_s uuid; v_sa uuid; v_sa2 uuid;
  u numeric; tot numeric;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, custo_medio) VALUES (v_t, 'ZZ38 Vacina', 'ml', true, 4) RETURNING id INTO v_p;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual) VALUES (v_t, v_f, 'ZZ38-S1', 'ATIVO', 300) RETURNING id INTO v_a;
  INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, titulo, status, data_manejo) VALUES (v_t, v_f, v_a, 'ZZ38 manejo', 'REALIZADO', current_date - 30) RETURNING id INTO v_s;

  -- 1) INSERT sem valor: calcula pelo custo atual (cadastro = 4)
  INSERT INTO sanidade_animais (tenant_id, sanidade_id, animal_id, produto_id, quantidade_dose) VALUES (v_t, v_s, v_a, v_p, 2) RETURNING id INTO v_sa;
  SELECT valor_unitario_aplicado, valor_total_aplicado INTO u, tot FROM sanidade_animais WHERE id = v_sa;
  PERFORM zz04_log('INT-17 insert sem valor usa o custo atual (4 x 2 = 8)', u = 4 AND tot = 8, u || ' / ' || tot);

  -- 2) o RPC corrige pelo custo da data (UPDATE só de valor, não redispara o gatilho)
  UPDATE sanidade_animais SET valor_unitario_aplicado = 2.5, valor_total_aplicado = 5 WHERE id = v_sa;
  SELECT valor_unitario_aplicado, valor_total_aplicado INTO u, tot FROM sanidade_animais WHERE id = v_sa;
  PERFORM zz04_log('INT-17 custo da data gravado (2,5)', u = 2.5 AND tot = 5, u || ' / ' || tot);

  -- 3) editar a dose NÃO pode voltar ao custo de hoje: mantém 2,5 e refaz o total
  UPDATE sanidade_animais SET quantidade_dose = 3 WHERE id = v_sa;
  SELECT valor_unitario_aplicado, valor_total_aplicado INTO u, tot FROM sanidade_animais WHERE id = v_sa;
  PERFORM zz04_log('INT-17 editar a dose mantém o custo da data (2,5 x 3 = 7,5; antes dava 12)', u = 2.5 AND tot = 7.5, u || ' / ' || tot);

  -- 4) INSERT que já traz o custo da data: mantém, e o total usa a dose
  INSERT INTO sanidade_animais (tenant_id, sanidade_id, animal_id, produto_id, quantidade_dose, valor_unitario_aplicado, valor_total_aplicado)
    VALUES (v_t, v_s, v_a, v_p, 2, 1.5, 0) RETURNING id INTO v_sa2;
  SELECT valor_unitario_aplicado, valor_total_aplicado INTO u, tot FROM sanidade_animais WHERE id = v_sa2;
  PERFORM zz04_log('INT-17 insert com custo informado mantém (1,5 x 2 = 3)', u = 1.5 AND tot = 3, u || ' / ' || tot);

  -- 5) trocar o produto recalcula pelo custo atual do novo produto
  UPDATE sanidade_animais SET produto_id = (SELECT id FROM produtos WHERE id <> v_p AND tenant_id = v_t AND custo_medio > 0 LIMIT 1) WHERE id = v_sa2
    AND EXISTS (SELECT 1 FROM produtos WHERE id <> v_p AND tenant_id = v_t AND custo_medio > 0);
  SELECT valor_unitario_aplicado INTO u FROM sanidade_animais WHERE id = v_sa2;
  PERFORM zz04_log('INT-17 trocar o produto recalcula (unitário deixa de ser 1,5 se houver outro produto com custo)', u <> 1.5 OR NOT EXISTS (SELECT 1 FROM produtos WHERE id <> v_p AND tenant_id = v_t AND custo_medio > 0), coalesce(u::text, 'null'));
END $c$;

SELECT public.zz04_fim();
