-- Etapa 1, parte 4: categoria, meta de peso e UA pela espécie do animal (migration 20270509140000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); ins jsonb := jsonb_build_object('tenant_id', t, 'fazenda_id', f);
  r record; a uuid; m uuid; mb uuid; c uuid; p uuid; l uuid; lb uuid; j jsonb; antes jsonb; depois jsonb; rel text := ''; falhas int := 0;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  -- equino de mentira: outros nomes, idades e pesos
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(e) || '{"id":"zz_equino","nome":"ZZ Equinos","vende_por_arroba":false,
    "cria_max_meses":6,"jovem_max_meses":36,"matriz_idade_meses":48,"peso_terminado_kg":400,"peso_terminado_femea_kg":300,"peso_sem_pesagem_kg":360}')).* FROM especies e WHERE id = 'bovino';
  INSERT INTO especies_categorias VALUES ('zz_equino','cria_macho','Potro','^potr',0.2), ('zz_equino','cria_femea','Potra','^potr',0.2),
    ('zz_equino','jovem_inteiro','Potro de sobreano','^potro de',0.5), ('zz_equino','jovem_castrado','Potro castrado','^potro cas',0.5), ('zz_equino','jovem_femea','Potranca','^potranca',0.5),
    ('zz_equino','matriz','Égua','^égua',0.9), ('zz_equino','reprodutor','Garanhão','^garanh',1.1), ('zz_equino','terminado','Cavalo','^cavalo',1), ('zz_equino','magro','Cavalo','^cavalo',1);
  -- espécie sem nenhuma categoria cadastrada
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(e) || '{"id":"zz_vazia","nome":"ZZ Vazia"}')).* FROM especies e WHERE id = 'bovino';

  -- a mesma idade, sexo e peso dão a categoria da espécie de cada um
  FOR r IN SELECT * FROM (VALUES
      ('bovino','M',8,false,0,'',200,'Bezerro'), ('zz_equino','M',8,false,0,'',200,'Potro de sobreano'), ('zz_equino','M',6,false,0,'',100,'Potro'),
      ('bovino','F',12,false,0,'',200,'Bezerra'), ('bovino','F',13,false,0,'',200,'Novilha'), ('bovino','F',36,false,0,'',300,'Novilha'), ('bovino','F',37,false,0,'',300,'Vaca'),
      ('zz_equino','F',37,false,0,'',300,'Potranca'), ('zz_equino','F',49,false,0,'',300,'Égua'), ('zz_equino','F',20,false,1,'',300,'Égua'),
      ('bovino','M',24,false,0,'',300,'Garrote'), ('bovino','M',24,true,0,'',300,'Novilho'), ('bovino','M',30,false,0,'Reprodução',700,'Touro'), ('zz_equino','M',40,false,0,'Reprodução',500,'Garanhão'),
      ('bovino','M',30,true,0,'Reprodução',499,'Boi Magro'), ('bovino','M',30,false,0,'Corte',500,'Boi Gordo'), ('bovino','M',NULL,false,0,'',500,'Boi Gordo'), ('bovino','M',NULL,false,0,'',300,NULL),
      ('zz_equino','M',40,true,0,'',380,'Cavalo'), ('zz_vazia','M',30,false,0,'',600,NULL), ('nao_existe','F',30,false,0,'',600,NULL)
    ) x(e, s, meses, cast_, partos, fin, peso, esp) LOOP
    INSERT INTO zz(n, obt, esp) VALUES (concat_ws(' ', 'categoria', r.e, r.s, r.meses, 'meses', r.peso, 'kg'),
      public.fn_categoria_animal(r.e, r.s, (hoje - make_interval(months => r.meses))::date, r.cast_, r.partos, r.fin, r.peso, CASE r.e WHEN 'zz_equino' THEN 400 ELSE 500 END, CASE r.e WHEN 'zz_equino' THEN 48 ELSE 36 END, hoje), r.esp);
  END LOOP;

  -- peso presumido de quem nunca foi pesado
  FOR r IN SELECT * FROM (VALUES ('bovino','Bezerra',0.3), ('bovino','garrote',0.6), ('bovino','Novilho precoce',0.6), ('bovino','Touro',1.25), ('bovino','Vaca de descarte',1), ('bovino','Boi',1), ('bovino',NULL,1), ('bovino','Outra',1),
      ('zz_equino','Potra',0.2), ('zz_equino','Égua',0.9), ('zz_equino','Touro',0.8), ('zz_equino',NULL,0.8)) x(e, cat, ua) LOOP
    INSERT INTO zz(n, obt, esp) VALUES ('UA sem pesagem ' || r.e || ' ' || coalesce(r.cat, 'sem categoria'), round(public.fn_ua_sem_pesagem(r.e, r.cat), 4)::text, round(r.ua, 4)::text);
  END LOOP;
  INSERT INTO zz(n, obt, esp) VALUES ('categoria calculável é a da própria espécie', concat_ws(',', public.fn_categoria_calculavel('bovino','Vaca'), public.fn_categoria_calculavel('bovino',' Boi '), public.fn_categoria_calculavel('bovino',''), public.fn_categoria_calculavel('bovino','Descarte'),
    public.fn_categoria_calculavel('zz_equino','Vaca'), public.fn_categoria_calculavel('zz_equino','Égua')), 't,t,t,f,f,t');

  -- cadastro: o gatilho escreve a categoria da espécie; a escolhida à mão fica
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
    VALUES (t, f, 'ZZ4M', 'F', 'ATIVO', 'Crioulo', 380, hoje - 1200, hoje - 900, 'zz_equino', 'corte') RETURNING id INTO m;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
    VALUES (t, f, 'ZZ4MB', 'F', 'ATIVO', 'Nelore', 380, hoje - 1000, hoje - 900, 'bovino', 'corte') RETURNING id INTO mb;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id, categoria, categoria_manual)
    VALUES (t, f, 'ZZ4F', 'F', 'ATIVO', 'Crioulo', 380, hoje - 1200, hoje - 900, 'zz_equino', 'corte', 'Égua de sela', true) RETURNING id INTO a;
  INSERT INTO zz(n, obt, esp) SELECT 'cadastro: categoria pela espécie', string_agg(categoria, ',' ORDER BY brinco), 'Égua de sela,Potranca,Novilha' FROM animais WHERE id IN (m, mb, a);

  -- parto: a mãe vira matriz e a cria nasce com o nome da espécie
  FOR r IN SELECT * FROM (VALUES (m, 'zz_equino', 'Égua', 'Potro', 'Potra'), (mb, 'bovino', 'Vaca', 'Bezerro', 'Bezerra')) x(mae, e, matriz, cria_m, cria_f) LOOP
    PERFORM public.register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',hoje - 10,'status','completed','resultado','Normal'), r.mae, 'Lactação', '[]', ins);
    SELECT id INTO p FROM eventos_reprodutivos WHERE animal_id = r.mae AND tipo_evento = 'Parto' AND deleted_at IS NULL;
    PERFORM public.reproducao_registrar_crias(p, t, jsonb_build_array(jsonb_build_object('vivo',true,'sexo','Macho','brinco','ZZ4C' || r.e,'peso_nascimento',30)), true, NULL);
    SELECT id INTO c FROM animais WHERE parto_evento_id = p AND deleted_at IS NULL;
    INSERT INTO zz(n, obt, esp) SELECT r.e || ': parto', concat_ws(',', (SELECT categoria || '/' || coalesce(categoria_antes_parto, '-') FROM animais WHERE id = r.mae), (SELECT categoria || '/' || especie_id FROM animais WHERE id = c)),
      concat_ws(',', r.matriz || '/' || CASE r.e WHEN 'bovino' THEN 'Novilha' ELSE 'Potranca' END, r.cria_m || '/' || r.e);
    PERFORM public.reproducao_registrar_crias(p, t, jsonb_build_array(jsonb_build_object('vivo',true,'animal_id', c, 'sexo','Fêmea','brinco','ZZ4C' || r.e,'peso_nascimento',30)), true, NULL);
    INSERT INTO zz(n, obt, esp) SELECT r.e || ': sexo da cria corrigido', string_agg(categoria, ','), r.cria_f FROM animais WHERE parto_evento_id = p AND deleted_at IS NULL;
  END LOOP;

  -- rotina da noite: acerta quem ficou com o nome velho e não toca na escolhida à mão
  ALTER TABLE animais DISABLE TRIGGER trg_z_animal_categoria;
  UPDATE animais SET categoria = 'Potra' WHERE id = m;
  UPDATE animais SET categoria = 'Bezerra' WHERE id = mb;
  ALTER TABLE animais ENABLE TRIGGER trg_z_animal_categoria;
  PERFORM public.fn_atualizar_categorias();
  INSERT INTO zz(n, obt, esp) SELECT 'rotina da noite', string_agg(categoria, ',' ORDER BY brinco), 'Égua de sela,Égua,Vaca' FROM animais WHERE id IN (m, mb, a);

  -- pasto: soma as espécies pela UA, cada uma com o seu peso presumido
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, especie_id, aptidao_id) VALUES (t, f, 'ZZ4 Pasto', 10, 'bovino', 'corte') RETURNING id INTO p;
  antes := public.get_paddock_lotation_summary(t, f);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id, pasto_id, categoria, categoria_manual) VALUES
    (t, f, 'ZZ4P1', 'M', 'ATIVO', 'Nelore', 450, hoje - 1200, hoje - 5, 'bovino', 'corte', p, NULL, false),
    (t, f, 'ZZ4P2', 'M', 'ATIVO', 'Crioulo', 360, hoje - 1200, hoje - 5, 'zz_equino', 'corte', p, 'Zz sem par', true),
    (t, f, 'ZZ4P3', 'M', 'ATIVO', 'Crioulo', NULL, hoje - 1200, hoje - 5, 'zz_equino', 'corte', p, 'Zz outra', true),
    (t, f, 'ZZ4P4', 'M', 'ATIVO', 'Nelore', NULL, hoje - 1200, hoje - 5, 'bovino', 'corte', p, 'Zz outra', true);
  depois := public.get_paddock_lotation_summary(t, f);
  INSERT INTO zz(n, obt, esp) VALUES ('lotação da fazenda: 1 + 0,8 + 0,8 + 1 UA', round((depois->>'ua_total')::numeric - (antes->>'ua_total')::numeric, 4)::text, '3.6000');
  INSERT INTO zz(n, obt, esp) SELECT 'ocupação do pasto', concat_ws('/', cabecas, round(ua, 4), round(ua_ha, 4)), '4/3.6000/0.3600' FROM vw_pasto_ocupacao WHERE pasto_id = p;

  -- desempenho do lote: meta da fazenda só para o gado; outra espécie usa a dela
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, especie_id, aptidao_id) VALUES (t, f, 'ZZ4 Lote E', 'ativo', 'zz_equino', 'corte') RETURNING id INTO l;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, especie_id, aptidao_id) VALUES (t, f, 'ZZ4 Lote B', 'ativo', 'bovino', 'corte') RETURNING id INTO lb;
  FOR r IN SELECT * FROM (VALUES ('zz_equino', l, 'Crioulo'), ('bovino', lb, 'Nelore')) x(e, lote, raca) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, lote_id)
      VALUES (t, f, 'ZZ4L' || r.e, 'F', 'ATIVO', r.raca, hoje - 1200, hoje - 5, r.e, 'corte', r.lote) RETURNING id INTO c;
    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, lote_id, peso, data_pesagem, tipo) VALUES (t, f, c, r.lote, 310, hoje - 1, 'ROTINA');
    INSERT INTO zz(n, obt, esp) SELECT 'desempenho do lote ' || r.e || ': fêmea de 310 kg', (public.get_lot_weight_performance(t, r.lote, f)->'classes')::text::jsonb::text,
      CASE r.e WHEN 'bovino' THEN '{"light": 1, "ready": 0, "recria": 0, "termination": 0}' ELSE '{"light": 0, "ready": 1, "recria": 0, "termination": 0}' END;
  END LOOP;

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': obtido=' || coalesce(r.obt, 'nulo') || ' esperado=' || coalesce(r.esp, 'nulo'); END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO PARTE 4 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
