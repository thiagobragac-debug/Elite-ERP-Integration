-- Etapa 7, acertos depois do teste pela tela (migration 20270520100000_haras_acertos).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Animais e adicional daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); rel text := ''; falhas int := 0; msg text; r record; j jsonb; x uuid; adic uuid; ev uuid; ctl uuid; emb uuid; env uuid; foto uuid;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  CREATE TEMP TABLE eq(nome text PRIMARY KEY, id uuid) ON COMMIT DROP;
  GRANT ALL ON zz, eq TO authenticated; GRANT ALL ON SEQUENCE zz_o_seq TO authenticated;
  DELETE FROM saas_tenant_addons k USING saas_addons q WHERE k.tenant_id = t AND q.id = k.addon_id AND q.metadata ->> 'module_id' = 'Haras';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  INSERT INTO zz(n, obt, esp) SELECT 'visitante não chama ' || q.proname, has_function_privilege('anon', q.oid, 'execute')::text, 'false' FROM pg_proc q WHERE q.pronamespace = 'public'::regnamespace
     AND q.proname IN ('haras_controle_excluir', 'haras_embriao_acao', 'haras_registro_desfazer', 'haras_foto_principal');

  UPDATE especies SET situacao = 'lancada' WHERE id = 'equino';
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT q.id, 'tropa', 60 FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) q WHERE k.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 60, sem_limite = false;
  INSERT INTO saas_addons (name, description, type, price, billing_cycle, is_active, metadata)
    VALUES ('ZZQ Haras', 'teste', 'module', 1, 'monthly', false, '{"module_id":"Haras","animals":40,"criacao":"haras"}') RETURNING id INTO adic;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, adic, 'active');
  FOR r IN SELECT * FROM (VALUES
      ('Trovão', 'M', 'garanhao', 2500, NULL), ('Aurora', 'F', 'matriz', 2500, NULL), ('Pérola', 'F', 'doadora', 2500, NULL), ('Receptora', 'F', 'receptora', 2500, NULL), ('Jasmim', 'F', NULL, 180, 'Aurora')
    ) v(nome, sexo, papel, dias, mae) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso, haras_papel, mae_id)
      VALUES (t, f, 'ZZQ-' || upper(r.nome), r.nome, r.sexo, 'ATIVO', 'Quarto de Milha', hoje - r.dias, hoje - least(r.dias, 390), 'equino', 'lida', 'cavalo', 'criacao', r.papel, (SELECT id FROM eq WHERE nome = r.mae)) RETURNING id INTO x;
    INSERT INTO eq VALUES (r.nome, x);
  END LOOP;
  FOR r IN SELECT * FROM (VALUES ('Vaca', 'F', 2000, NULL), ('Bezerro', 'M', 200, 'ZZQ-VACA'), ('Orfao', 'M', 200, NULL)) v(nome, sexo, dias, mae) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, data_entrada, especie_id, mae_brinco)
      VALUES (t, f, 'ZZQ-' || upper(r.nome), r.sexo, 'ATIVO', 'Nelore', hoje - r.dias, hoje - least(r.dias, 390), 'bovino', r.mae) RETURNING id INTO x;
    INSERT INTO eq VALUES (r.nome, x);
  END LOOP;

  -- ── o que vai ser desfeito ──
  PERFORM public.haras_controle_salvar('zzq-c1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Aurora'), 'data', hoje - 3, 'feito', 'nada', 'foliculo_mm', 38));
  SELECT id INTO ctl FROM eguas_controles WHERE animal_id = (SELECT id FROM eq WHERE nome = 'Aurora') AND deleted_at IS NULL;
  PERFORM public.haras_controle_salvar('zzq-c2', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', hoje - 9, 'feito', 'cobriu', 'ovulou', true, 'garanhao_id', (SELECT id FROM eq WHERE nome = 'Trovão')));
  j := public.haras_coleta_salvar('zzq-k1', jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', hoje - 2, 'embrioes', 1, 'confirmar', true));
  SELECT m.id INTO emb FROM embrioes m JOIN embrioes_coletas k ON k.id = m.coleta_id WHERE k.id = (j ->> 'id')::uuid;
  INSERT INTO registro_envios (tenant_id, animal_id, tipo, enviado_em) VALUES (t, (SELECT id FROM eq WHERE nome = 'Jasmim'), 'nascimento', hoje) RETURNING id INTO env;
  INSERT INTO animais_arquivos (tenant_id, animal_id, tipo, caminho, nome) VALUES (t, (SELECT id FROM eq WHERE nome = 'Jasmim'), 'foto', t || '/zzq.png', 'zzq.png') RETURNING id INTO foto;

  -- ── sem o módulo não desfaz; com ele, desfaz ──
  UPDATE saas_tenant_addons SET status = 'canceled' WHERE addon_id = adic;
  FOR i IN 1 .. 2 LOOP
    FOR r IN SELECT * FROM (VALUES ('foto', 'haras_foto_principal(' || quote_literal(foto) || ')'), ('envio', 'haras_registro_desfazer(' || quote_literal(env) || ')'),
        ('embrião', 'haras_embriao_acao(' || quote_literal(emb) || ', ''congelar'')'), ('controle', 'haras_controle_excluir(' || quote_literal(ctl) || ')')) v(caso, sql) LOOP
      BEGIN EXECUTE 'SELECT public.' || r.sql; msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
      INSERT INTO zz(n, obt, esp) VALUES (CASE i WHEN 1 THEN 'sem Haras: ' ELSE 'com Haras: ' END || r.caso, msg, CASE i WHEN 1 THEN 'O módulo Haras não está contratado.' ELSE 'aceitou' END);
    END LOOP;
    UPDATE saas_tenant_addons SET status = 'active' WHERE addon_id = adic;
  END LOOP;
  INSERT INTO zz(n, obt, esp) SELECT 'desfez de verdade', concat_ws(' ', (SELECT deleted_at IS NOT NULL FROM eguas_controles WHERE id = ctl), (SELECT deleted_at IS NOT NULL FROM registro_envios WHERE id = env),
      (SELECT congelado_em IS NOT NULL FROM embrioes WHERE id = emb), (SELECT principal FROM animais_arquivos WHERE id = foto)), 't t t t';

  -- ── desmama: mãe ligada no cadastro, mãe pelo brinco, sem mãe ──
  j := public.registrar_desmama(t, f, hoje, jsonb_build_array(jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Jasmim'), 'peso', '150')), NULL, true);
  INSERT INTO zz(n, obt, esp) SELECT 'potra com mãe só no cadastro', concat_ws(' ', j ->> 'sem_mae', count(*)), '[] 1' FROM eventos_reprodutivos WHERE animal_id = (SELECT id FROM eq WHERE nome = 'Aurora') AND tipo_evento = 'Desmama' AND deleted_at IS NULL;
  j := public.registrar_desmama(t, f, hoje, (SELECT jsonb_agg(jsonb_build_object('animal_id', id, 'peso', '180')) FROM eq WHERE nome IN ('Bezerro', 'Orfao')), NULL, true);
  INSERT INTO zz(n, obt, esp) SELECT 'gado: brinco da mãe continua valendo', concat_ws(' ', j ->> 'sem_mae', count(*)), '["ZZQ-ORFAO"] 1' FROM eventos_reprodutivos WHERE animal_id = (SELECT id FROM eq WHERE nome = 'Vaca') AND tipo_evento = 'Desmama' AND deleted_at IS NULL;

  -- ── nome da cria ──
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, resultado) VALUES (t, f, (SELECT id FROM eq WHERE nome = 'Aurora'), 'Parto', hoje - 1, 'completed', 'Normal') RETURNING id INTO ev;
  PERFORM public.reproducao_criar_cria(ev, t, '{"brinco":" Estrela zzq ","sexo":"F"}', NULL);
  PERFORM public.reproducao_criar_cria(ev, t, '{"sexo":"M"}', NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'potros do parto', string_agg(concat_ws('/', a.nome, a.brinco, a.brinco_provisorio), ' ' ORDER BY a.brinco_provisorio), 'Estrela zzq/ESTRELA ZZQ/f CRIA-ZZQ-AURORA-' || to_char(hoje - 1, 'YY') || '/t' FROM animais a WHERE a.parto_evento_id = ev;
  BEGIN PERFORM public.reproducao_criar_cria(ev, t, '{"brinco":"estrela ZZQ","sexo":"F"}', NULL); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('nome repetido', msg, 'Já existe um animal com o nome ou a marca estrela ZZQ. Informe outro nome para a cria.');
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, resultado) VALUES (t, f, (SELECT id FROM eq WHERE nome = 'Vaca'), 'Parto', hoje - 1, 'completed', 'Normal') RETURNING id INTO ev;
  PERFORM public.reproducao_criar_cria(ev, t, '{"brinco":"zzq-b1","sexo":"F"}', NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'bezerra: brinco como digitado, sem nome', concat_ws('/', a.brinco, coalesce(a.nome, 'nulo')), 'zzq-b1/nulo' FROM animais a WHERE a.parto_evento_id = ev;
  BEGIN PERFORM public.reproducao_criar_cria(ev, t, '{"brinco":"ZZQ-B1","sexo":"F"}', NULL); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('brinco repetido no gado', msg, 'O brinco ZZQ-B1 já está em uso por outro animal. Informe outro brinco para a cria.');

  INSERT INTO zz(n, obt, esp) VALUES ('comissão sem zeros', (pg_get_functiondef('public.fn_romaneio_sync_comissao(uuid)'::regprocedure) LIKE '%replace(trim_scale(r.comissao_percentual)::text%')::text, 'true');

  PERFORM set_config('request.jwt.claims', '', true);
  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': [' || coalesce(r.obt, 'nulo') || '] esperado [' || r.esp || ']'; END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 7 ACERTOS (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END
$caso$;
