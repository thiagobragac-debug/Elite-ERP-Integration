-- Etapa 7, parte 6: contratar o Haras, usar todas as partes, cancelar e contratar de novo. Não traz migration.
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Animais, adicional e pagamento daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); rel text := ''; falhas int := 0; msg text; r record; j jsonb; x uuid; adic uuid; ta uuid; dep uuid; sem uuid; emb uuid; env jsonb;
  gado int; tropa0 int; cont text; q text; v_n int; v_md text; fim timestamptz;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  CREATE TEMP TABLE eq(nome text PRIMARY KEY, id uuid) ON COMMIT DROP;
  CREATE TEMP TABLE foto(quando text, tabela text, n int, md text) ON COMMIT DROP;
  GRANT ALL ON zz, eq TO authenticated; GRANT ALL ON SEQUENCE zz_o_seq TO authenticated;
  -- a conta de teste tem o Haras ligado desde 25/12/2026: o cenário começa sem ele
  DELETE FROM saas_tenant_addons k USING saas_addons a WHERE k.tenant_id = t AND a.id = k.addon_id AND (a.metadata ->> 'module_id' = 'Haras' OR a.metadata -> 'combo_modules' ? 'Haras');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  -- conta com plano pago em dia, para a contratação de verdade ser aceita
  DELETE FROM saas_invoices WHERE tenant_id = t;
  UPDATE saas_plans p SET price = 100 FROM tenants k WHERE k.id = t AND lower(p.name) = lower(k.plano) AND COALESCE(p.price, 0) <= 0;
  UPDATE tenants SET valid_until = now() + interval '10 days', status = 'ativo', status_motivo = NULL, plano_pendente = NULL,
         settings = COALESCE(settings, '{}'::jsonb) - 'troca_plano_em' - 'troca_plano_para' WHERE id = t RETURNING valid_until INTO fim;
  UPDATE especies SET situacao = 'lancada' WHERE id = 'equino';
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT p.id, 'tropa', 60 FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) p WHERE k.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 60, sem_limite = false;
  gado := public.fn_animais_na_criacao(t, 'bovinos'); tropa0 := public.fn_animais_na_criacao(t, 'tropa');

  -- cavalos que já estavam na tropa antes de contratar
  FOR r IN SELECT * FROM (VALUES ('Trovão', 'M', 2500), ('Aurora', 'F', 2500), ('Brisa', 'F', 2500), ('Pérola', 'F', 2500), ('Lua', 'F', 2500), ('Duque', 'M', 420), ('Peão', 'M', 2500)) v(nome, sexo, dias) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, data_desmama)
      VALUES (t, f, 'ZZC-' || upper(r.nome), r.nome, r.sexo, 'ATIVO', 'Quarto de Milha', hoje - r.dias, hoje - 390, 'equino', 'lida', 'cavalo', CASE r.nome WHEN 'Duque' THEN hoje - 200 END) RETURNING id INTO x;
    INSERT INTO eq VALUES (r.nome, x);
  END LOOP;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status, de_terceiros) VALUES (t, f, 'ZZC Botijão', 'ativo', false) RETURNING id INTO dep;
  INSERT INTO saas_addons (name, description, type, price, billing_cycle, is_active, metadata)
    VALUES ('ZZC Haras', 'teste', 'module', 50, 'monthly', true, '{"module_id":"Haras","animals":40,"criacao":"haras"}') RETURNING id INTO adic;

  -- ── contratar ──
  j := public.fn_saas_contratar_addon(t, adic); ta := (j ->> 'tenant_addon_id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'pedido espera o pagamento, com o Haras desligado', concat_ws(' ', k.status, public.haras_modulo_ativo()), 'pending f' FROM saas_tenant_addons k WHERE k.id = ta;
  UPDATE saas_tenant_addons SET status = 'active' WHERE id = ta;  -- o que o aviso de pagamento faz
  INSERT INTO zz(n, obt, esp) VALUES ('pago: ligado', public.haras_modulo_ativo()::text, 'true'),
    ('contratar não tira ninguém da tropa', concat_ws('/', public.fn_animais_na_criacao(t, 'tropa') - tropa0, public.fn_animais_na_criacao(t, 'haras')), '7/0');

  -- ── usar todas as partes, como o usuário logado ──
  SET LOCAL ROLE authenticated;
  PERFORM public.haras_separar((SELECT jsonb_agg(jsonb_build_object('id', id, 'uso', CASE nome WHEN 'Peão' THEN 'lida' ELSE 'criacao' END)) FROM eq));
  UPDATE animais a SET haras_papel = v.papel, haras_dono = v.dono FROM (VALUES ('Pérola', 'doadora', 'Haras da Serra'), ('Lua', 'receptora', NULL)) v(nome, papel, dono) WHERE a.id = (SELECT id FROM eq WHERE nome = v.nome);
  PERFORM public.haras_genealogia_salvar((SELECT id FROM eq WHERE nome = 'Trovão'), '[{"posicao":"P","nome":"Relâmpago Velho","registro":"P-1"},{"posicao":"MM","nome":"Serena"}]');
  sem := (public.haras_semen_guardar('zzc-s', jsonb_build_object('garanhao_id', (SELECT id FROM eq WHERE nome = 'Trovão'), 'doses', 10, 'deposito_id', dep, 'valor_dose', 150, 'data', hoje - 60)) ->> 'produto_id')::uuid;
  PERFORM public.haras_controle_salvar('zzc-c1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Aurora'), 'data', hoje - 40, 'foliculo_mm', 41, 'ovulou', true, 'feito', 'inseminou', 'semen_produto_id', sem, 'semen_deposito_id', dep, 'semen_doses', 1));
  PERFORM public.haras_ultrassom_salvar('zzc-u1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Aurora'), 'data', hoje - 20, 'prenhe', true));
  PERFORM public.haras_controle_salvar('zzc-c2', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Brisa'), 'data', hoje - 1, 'foliculo_mm', 38, 'edema', 'forte'));
  PERFORM public.haras_controle_salvar('zzc-c3', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', hoje - 8, 'ovulou', true, 'feito', 'cobriu', 'garanhao_id', (SELECT id FROM eq WHERE nome = 'Trovão')));
  PERFORM public.haras_controle_salvar('zzc-c4', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Lua'), 'data', hoje - 6, 'ovulou', true));
  j := public.haras_coleta_salvar('zzc-k', jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', hoje, 'embrioes', 2, 'confirmar', true));
  SELECT m.id INTO emb FROM embrioes m WHERE m.tenant_id = t AND m.codigo = j -> 'codigos' ->> 0;
  PERFORM public.haras_embriao_transferir('zzc-t', jsonb_build_object('embriao_id', emb, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Lua'), 'data', hoje, 'confirmar', true));
  PERFORM public.haras_doma_salvar((SELECT id FROM eq WHERE nome = 'Duque'), jsonb_build_object('inicio', hoje - 5));
  PERFORM public.haras_regra_salvar('Crioulo', '{"associacao":"ABCCC","nascimento_como":"dias","nascimento_prazo":90}');
  SELECT jsonb_build_array(jsonb_build_object('tipo', k ->> 'tipo', 'animal_id', k ->> 'animal_id', 'evento_id', k ->> 'evento_id')) INTO env
    FROM jsonb_array_elements(public.haras_registros(f) -> 'pendencias') k WHERE k ->> 'tipo' = 'nascimento' AND k ->> 'nome' = 'Duque';
  PERFORM public.haras_registro_enviar(env, jsonb_build_object('enviado_em', hoje, 'protocolo', 'ZZC'));
  INSERT INTO zz(n, obt, esp) VALUES ('em uso: seis na criação e um na lida', concat_ws('/', (public.haras_plantel_resumo(f) ->> 'criacao')::int - (SELECT count(*) FROM animais a WHERE a.tenant_id = t AND a.fazenda_id = f AND a.haras_uso = 'criacao' AND a.deleted_at IS NULL AND a.id NOT IN (SELECT id FROM eq)),
      (SELECT count(*) FROM animais a WHERE a.id IN (SELECT id FROM eq) AND a.haras_uso = 'lida')), '6/1');
  RESET ROLE;
  -- tudo o que o painel, a Reprodução, os Potros e os Registros mostram deste grupo
  cont := $q$SELECT concat_ws(' ', (SELECT count(*) FROM jsonb_array_elements(public.haras_acompanhamento($1) -> 'eguas') k WHERE (k ->> 'id')::uuid IN (SELECT id FROM eq)),
      (SELECT count(*) FROM jsonb_array_elements(public.haras_prenhezes($1)) k WHERE (k ->> 'id')::uuid IN (SELECT id FROM eq)),
      (SELECT count(*) FROM jsonb_array_elements(public.haras_potros($1) -> 'potros') k WHERE (k ->> 'id')::uuid IN (SELECT id FROM eq)),
      (SELECT count(*) FROM jsonb_array_elements(public.haras_registros($1) -> 'enviados') k WHERE (k ->> 'animal_id')::uuid IN (SELECT id FROM eq)))$q$;
  EXECUTE cont INTO msg USING f;
  INSERT INTO zz(n, obt, esp) VALUES ('em uso: acompanhadas, prenhes, potros e enviados', msg, '3 1 1 1');

  -- ── cancelar: vale até o fim do que já foi pago ──
  j := public.fn_saas_cancelar_addon(t, adic);
  INSERT INTO zz(n, obt, esp) SELECT 'cancelado vale até o fim do período pago', concat_ws(' ', k.status, k.current_period_end = fim, public.haras_modulo_ativo()), 'canceled t t' FROM saas_tenant_addons k WHERE k.id = ta;
  SET LOCAL ROLE authenticated;
  PERFORM public.haras_controle_salvar('zzc-c5', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Brisa'), 'data', hoje, 'foliculo_mm', 41));
  RESET ROLE;

  -- retrato de tudo o que o Haras guarda, antes de o período acabar
  FOR r IN SELECT * FROM (VALUES ('antes'), ('depois'), ('de volta')) v(quando) LOOP
    IF r.quando = 'depois' THEN
      UPDATE saas_tenant_addons SET current_period_end = now() - interval '1 minute' WHERE id = ta;
      INSERT INTO zz(n, obt, esp) VALUES ('acabou o período: desligado', public.haras_modulo_ativo()::text, 'false'),
        ('os cavalos voltam a contar na tropa', concat_ws('/', public.fn_animais_na_criacao(t, 'tropa') - tropa0, public.fn_animais_na_criacao(t, 'haras')), '7/0');
    ELSIF r.quando = 'de volta' THEN
      -- contratar outra vez é uma contratação nova, não um segundo pedido em cima do primeiro
      j := public.fn_saas_contratar_addon(t, adic);
      INSERT INTO zz(n, obt, esp) VALUES ('contratar de novo', concat_ws(' ', j ->> 'tipo', (j ->> 'tenant_addon_id')::uuid <> ta, public.haras_modulo_ativo()), 'contratar t f');
      UPDATE saas_tenant_addons SET status = 'active' WHERE id = (j ->> 'tenant_addon_id')::uuid;
      INSERT INTO zz(n, obt, esp) VALUES ('de volta: cada um no lugar de antes', concat_ws('/', public.fn_animais_na_criacao(t, 'tropa') - tropa0, public.haras_modulo_ativo()), '1/t');
      EXECUTE cont INTO msg USING f;
      INSERT INTO zz(n, obt, esp) VALUES ('de volta: as telas mostram o mesmo', msg, '3 1 1 1');
    END IF;
    FOREACH q IN ARRAY ARRAY['animais', 'animais_ancestrais', 'eguas_controles', 'embrioes', 'embrioes_coletas', 'eventos_reprodutivos', 'animais_domas', 'registro_regras', 'registro_envios', 'produtos', 'movimentacoes_estoque'] LOOP
      EXECUTE format('SELECT count(*), md5(coalesce(string_agg((to_jsonb(k) - ''updated_at'')::text, '','' ORDER BY (to_jsonb(k) - ''updated_at'')::text), '''')) FROM public.%I k WHERE k.tenant_id = $1', q) INTO v_n, v_md USING t;
      INSERT INTO foto VALUES (r.quando, q, v_n, v_md);
    END LOOP;

    IF r.quando = 'depois' THEN
      -- sem o módulo ninguém grava nada do Haras
      SET LOCAL ROLE authenticated;
      FOR r IN SELECT * FROM (VALUES
          ('separar', $q$SELECT public.haras_separar(jsonb_build_array(jsonb_build_object('id', (SELECT id FROM eq WHERE nome = 'Peão'), 'uso', 'criacao')))$q$),
          ('genealogia', $q$SELECT public.haras_genealogia_salvar((SELECT id FROM eq WHERE nome = 'Trovão'), '[{"posicao":"P","nome":"Outro"}]')$q$),
          ('controle', $q$SELECT public.haras_controle_salvar('zzc-n1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Brisa'), 'data', public.fn_hoje(), 'foliculo_mm', 30))$q$),
          ('ultrassom', $q$SELECT public.haras_ultrassom_salvar('zzc-n2', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Aurora'), 'data', public.fn_hoje(), 'prenhe', true))$q$),
          ('sêmen', $q$SELECT public.haras_semen_guardar('zzc-n3', '{"garanhao_nome":"Outro","doses":1,"valor_dose":1}')$q$),
          ('coleta', $q$SELECT public.haras_coleta_salvar('zzc-n4', jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', public.fn_hoje(), 'embrioes', 1))$q$),
          ('transferência', $q$SELECT public.haras_embriao_transferir('zzc-n5', jsonb_build_object('receptora_id', (SELECT id FROM eq WHERE nome = 'Lua'), 'data', public.fn_hoje()))$q$),
          ('doma', $q$SELECT public.haras_doma_salvar((SELECT id FROM eq WHERE nome = 'Duque'), jsonb_build_object('inicio', public.fn_hoje()))$q$),
          ('prazo', $q$SELECT public.haras_regra_salvar('Crioulo', '{"associacao":"ABCCC","nascimento_como":"dias","nascimento_prazo":30}')$q$),
          ('envio', $q$SELECT public.haras_registro_enviar('[{"tipo":"nascimento"}]', jsonb_build_object('enviado_em', public.fn_hoje()))$q$)) v(caso, sql) LOOP
        BEGIN EXECUTE r.sql; msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
        INSERT INTO zz(n, obt, esp) VALUES ('cancelado não grava ' || r.caso, msg, 'O módulo Haras não está contratado.');
      END LOOP;
      -- mas o cavalo continua na mão do dono, pelo Rebanho
      UPDATE animais SET pelagem = 'Alazã' WHERE id = (SELECT id FROM eq WHERE nome = 'Pérola');
      INSERT INTO zz(n, obt, esp) SELECT 'editar no Rebanho não perde papel nem dono', concat_ws('/', haras_uso, haras_papel, haras_dono), 'criacao/doadora/Haras da Serra' FROM animais WHERE id = (SELECT id FROM eq WHERE nome = 'Pérola');
      UPDATE animais SET pelagem = NULL WHERE id = (SELECT id FROM eq WHERE nome = 'Pérola');
      RESET ROLE;
    END IF;
  END LOOP;
  INSERT INTO zz(n, obt, esp) SELECT 'nada se perdeu em ' || a.tabela || ' (' || a.n || ')', concat_ws(' ', d.n, d.md = a.md), a.n || ' t' FROM foto a JOIN foto d ON d.tabela = a.tabela AND d.quando = 'depois' WHERE a.quando = 'antes';
  INSERT INTO zz(n, obt, esp) SELECT 'igual ao voltar em ' || a.tabela, concat_ws(' ', d.n, d.md = a.md), a.n || ' t' FROM foto a JOIN foto d ON d.tabela = a.tabela AND d.quando = 'de volta' WHERE a.quando = 'antes';
  INSERT INTO zz(n, obt, esp) SELECT 'o retrato tinha o que perder em ' || a.tabela, (a.n > 0)::text, 'true' FROM foto a WHERE a.quando = 'antes';
  INSERT INTO zz(n, obt, esp) VALUES ('gado continua com a mesma conta', public.fn_animais_na_criacao(t, 'bovinos')::text, gado::text);

  PERFORM set_config('request.jwt.claims', '', true);
  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': [' || coalesce(r.obt, 'nulo') || '] esperado [' || r.esp || ']'; END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 7 PARTE 6 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END
$caso$;
