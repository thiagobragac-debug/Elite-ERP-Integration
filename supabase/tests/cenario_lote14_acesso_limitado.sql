-- Lote 14: o que um funcionário com perfil limitado, restrito a uma fazenda, alcança pela API.
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migrations pendentes + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f1 uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  adm uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  f2 uuid := gen_random_uuid(); tb uuid := gen_random_uuid();
  pf uuid := gen_random_uuid(); tudo uuid := gen_random_uuid(); u uuid := gen_random_uuid(); colega uuid := gen_random_uuid();
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  a1 uuid; a2 uuid; ab uuid; l1 uuid; ped uuid; msg text; rel text; falhas int; n int; ok boolean; cat uuid;
BEGIN
  UPDATE tenants SET plano = NULL, status = 'ativo' WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  INSERT INTO fazendas (id, tenant_id, nome, area_total) VALUES (f2, t, 'ZZ14 F2', 10);
  INSERT INTO perfis_usuario (id, tenant_id, nome, permissoes) VALUES
    (pf, t, 'ZZ14 limitado', '{"admin_users":["read","write"],"admin_config":["read","write"],"bovinocultura":["read","write"]}'),
    (tudo, t, 'ZZ14 tudo', '{"admin":["read","write"],"financeiro":["read","write"],"bovinocultura":["read","write"]}');
  INSERT INTO auth.users (id, email, aud, role) VALUES (u, 'zz14-u@exemplo.test', 'authenticated', 'authenticated'), (colega, 'zz14-c@exemplo.test', 'authenticated', 'authenticated');
  INSERT INTO profiles (id, full_name, role) VALUES (u, 'ZZ14 U', 'USER'), (colega, 'ZZ14 C', 'USER') ON CONFLICT DO NOTHING;
  UPDATE profiles SET tenant_id = t, role = 'USER', perfil_id = pf, fazendas_permitidas = ARRAY[f2] WHERE id IN (u, colega);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, f1, 'ZZ14F1', 'M', 'Nelore', hoje - 900, hoje - 300, 'Compra', 300, 400, 'ATIVO') RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, f2, 'ZZ14F2', 'M', 'Nelore', hoje - 900, hoje - 300, 'Compra', 300, 400, 'ATIVO') RETURNING id INTO a2;
  SELECT id INTO l1 FROM lotes WHERE tenant_id = t AND fazenda_id = f1 LIMIT 1;
  INSERT INTO categorias_sistema (tenant_id, modulo, nome) VALUES (t, 'financeiro', 'ZZ14 cat') RETURNING id INTO cat;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;

  -- 1. conceder acesso
  BEGIN PERFORM admin_atualizar_membro(colega, tudo, NULL, ARRAY[f2], 'USER'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 36); END;
  INSERT INTO zz(n, obt, esp) VALUES ('perfil maior que o meu é recusado', msg, 'Você não pode atribuir um perfil com');
  BEGIN PERFORM admin_atualizar_membro(colega, pf, NULL, NULL, 'USER'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 30); END;
  INSERT INTO zz(n, obt, esp) VALUES ('liberar todas as fazendas é recusado', msg, 'Você só pode dar acesso às faz');
  BEGIN UPDATE profiles SET fazendas_permitidas = ARRAY[f1, f2] WHERE id = colega; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 30); END;
  INSERT INTO zz(n, obt, esp) VALUES ('nem direto na tabela', msg, 'Você só pode dar acesso às faz');
  BEGIN PERFORM admin_atualizar_membro(colega, NULL, NULL, ARRAY[f2], 'USER'); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('tirar o perfil do colega continua podendo', msg, 'ok');

  -- 5 e 6. manejo e custo
  BEGIN INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, valor_total_aplicado) VALUES (t, f2, a2, 5000); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLSTATE; END;
  INSERT INTO zz(n, obt, esp) VALUES ('custo do animal não se grava direto', msg, '42501');
  BEGIN INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, titulo, tipo, status, data_manejo, carencia_abate_dias) VALUES (t, f2, a1, 'ZZ14', 'Vacina', 'REALIZADO', hoje, 300); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 21); END;
  INSERT INTO zz(n, obt, esp) VALUES ('manejo em animal de outra fazenda', msg, 'FAZENDA_NAO_PERMITIDA');
  BEGIN INSERT INTO sanidade (tenant_id, fazenda_id, lote_id, titulo, tipo, status, data_manejo) VALUES (t, f2, l1, 'ZZ14', 'Vacina', 'REALIZADO', hoje); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 21); END;
  INSERT INTO zz(n, obt, esp) VALUES ('manejo em lote de outra fazenda', msg, 'FAZENDA_NAO_PERMITIDA');
  BEGIN INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento) VALUES (t, f2, a1, 'Monta Natural', hoje); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 21); END;
  INSERT INTO zz(n, obt, esp) VALUES ('reprodução em animal de outra fazenda', msg, 'FAZENDA_NAO_PERMITIDA');
  BEGIN INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, titulo, tipo, status, data_manejo) VALUES (t, f2, a2, 'ZZ14 ok', 'Vacina', 'REALIZADO', hoje); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('manejo na própria fazenda segue valendo', msg, 'ok');

  -- 7. auditoria
  SELECT count(*) INTO n FROM audit_logs WHERE coalesce(new_data, old_data) ->> 'fazenda_id' = f1::text;
  INSERT INTO zz(n, obt, esp) VALUES ('auditoria de outra fazenda não aparece', n::text, '0');
  SELECT count(*) > 0 INTO ok FROM audit_logs WHERE new_data ->> 'fazenda_id' = f2::text;
  INSERT INTO zz(n, obt, esp) VALUES ('auditoria da própria fazenda aparece', ok::text, 'true');

  -- 8. chave de API
  BEGIN PERFORM api_key_criar('ZZ14', ARRAY['animais']); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 30); END;
  INSERT INTO zz(n, obt, esp) VALUES ('chave de API por quem tem uma fazenda só', msg, 'A chave de API lê todas as faze');
  RESET ROLE;
  UPDATE zz SET esp = left(esp, 30) WHERE esp LIKE 'A chave de API%';

  UPDATE profiles SET fazendas_permitidas = NULL WHERE id = u;
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM api_key_criar('ZZ14', ARRAY['contas-pagar']); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 30); END;
  INSERT INTO zz(n, obt, esp) VALUES ('chave do Financeiro por quem não tem Financeiro', msg, 'Seu perfil não pode ler esses ');
  BEGIN PERFORM api_key_criar('ZZ14 b', ARRAY['animais', 'contas-pagar']); SELECT array_to_string(escopos, ',') INTO msg FROM api_keys WHERE nome = 'ZZ14 b'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('a chave nasce só com o que o perfil lê', msg, 'animais');
  RESET ROLE;

  -- 3. manutenção e somente consulta valem para quem tem só uma tela
  UPDATE perfis_usuario SET permissoes = '{"frota_bomba":["read","write"],"bovinocultura_pesagem":["read","write"]}' WHERE id = pf;
  SET LOCAL ROLE authenticated;
  -- 4. categorias
  UPDATE categorias_sistema SET nome = 'ZZ14 mexida' WHERE id = cat; GET DIAGNOSTICS n = ROW_COUNT;
  INSERT INTO zz(n, obt, esp) VALUES ('categoria do Financeiro não muda por quem só tem rebanho', n::text, '0');
  DELETE FROM categorias_sistema WHERE id = cat; GET DIAGNOSTICS n = ROW_COUNT;
  INSERT INTO zz(n, obt, esp) VALUES ('nem é apagada', n::text, '0');
  INSERT INTO zz(n, obt, esp) VALUES ('uma tela só abre o módulo', fn_pode_ler_modulo_ou_tela('frota')::text || '/' || fn_pode_acao_modulo_ou_tela('bovinocultura', 'write')::text || '/' || fn_pode_ler_modulo_ou_tela('financeiro')::text, 'true/true/false');
  RESET ROLE;
  UPDATE tenants SET status = 'somente_leitura' WHERE id = t;
  SET LOCAL ROLE authenticated;
  INSERT INTO zz(n, obt, esp) VALUES ('somente consulta: lê e não grava', fn_pode_ler_modulo_ou_tela('bovinocultura')::text || '/' || fn_pode_gravar_cadastro_basico()::text, 'true/false');
  RESET ROLE;
  UPDATE tenants SET status = 'ativo' WHERE id = t;
  INSERT INTO tenant_security_settings (tenant_id, maintenance_mode) VALUES (t, true) ON CONFLICT (tenant_id) DO UPDATE SET maintenance_mode = true;
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO n FROM animais;
  INSERT INTO zz(n, obt, esp) VALUES ('manutenção: a tela filha não abre o rebanho', fn_pode_ler_modulo_ou_tela('bovinocultura')::text || '/' || n, 'false/0');
  RESET ROLE;
  UPDATE tenant_security_settings SET maintenance_mode = false WHERE tenant_id = t;

  -- 9. frete na alçada
  INSERT INTO zz(n, obt, esp) VALUES ('frete entra no valor da alçada', fn_pedido_valor_alcada(1, '[]', 49999)::text || '/' || fn_pedido_valor_alcada(1500, '[{"quantidade":10,"preco_unitario":100}]', 500)::text, '49999/1500');

  -- 2. pessoa inativada em duas empresas
  INSERT INTO tenants (id, nome) VALUES (tb, 'ZZ14 empresa B');
  INSERT INTO tenant_membros (user_id, tenant_id, role, ativo) VALUES (colega, tb, 'ADMIN', false);
  UPDATE tenant_membros SET ativo = false WHERE user_id = colega AND tenant_id = t;
  UPDATE profiles SET tenant_id = tb, role = 'ADMIN', perfil_id = NULL, fazendas_permitidas = NULL WHERE id = colega;
  UPDATE tenant_membros SET ativo = false WHERE user_id = colega;
  UPDATE auth.users SET banned_until = 'infinity' WHERE id = colega;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  PERFORM admin_set_user_ban(colega, false);
  INSERT INTO zz(n, obt, esp) SELECT 'reativado volta para a empresa que o reativou', (tenant_id = t)::text || '/' || role, 'true/USER' FROM profiles WHERE id = colega;
  UPDATE profiles SET tenant_id = tb WHERE id = colega;
  UPDATE tenant_membros SET ativo = false WHERE user_id = colega AND tenant_id = tb;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', colega, 'role', 'authenticated')::text, true);
  INSERT INTO zz(n, obt, esp) VALUES ('vínculo inativo não abre a empresa', coalesce(auth_helpers.get_auth_tenant()::text, 'nenhuma'), 'nenhuma');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || zz.n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'LOTE 14 D: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
