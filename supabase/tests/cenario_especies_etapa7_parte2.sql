-- Etapa 7, parte 2: plantel, genealogia, fotos e documentos (proposta 20270516100000_haras_ficha_e_genealogia).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Animais, adicional e arquivos daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); rel text := ''; falhas int := 0; msg text; r record; j jsonb;
  adic uuid; ta uuid; pai uuid; mae uuid; egua uuid; potra uuid; peao uuid; boi uuid; outro uuid; ft1 uuid; ft2 uuid; antes int;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_o_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  INSERT INTO zz(n, obt, esp) VALUES
    ('visitante não lê a genealogia', has_function_privilege('anon', 'public.haras_genealogia(uuid)', 'execute')::text, 'false'),
    ('visitante não lê os arquivos', has_table_privilege('anon', 'public.animais_arquivos', 'select')::text, 'false'),
    ('cliente não grava parente direto na tabela', has_table_privilege('authenticated', 'public.animais_ancestrais', 'insert')::text, 'false'),
    ('cliente não altera arquivo direto na tabela', has_table_privilege('authenticated', 'public.animais_arquivos', 'update')::text, 'false');
  INSERT INTO zz(n, obt, esp) SELECT 'nenhum animal existente mudou', count(*)::text, '0' FROM animais WHERE haras_papel IS NOT NULL OR haras_dono IS NOT NULL;
  INSERT INTO zz(n, obt, esp) SELECT 'no gado o papel fica vazio', count(*)::text, '0' FROM vw_animais_metricas_dashboard WHERE tenant_id = t AND especie_id <> 'equino' AND haras_papel_atual IS NOT NULL;

  UPDATE especies SET situacao = 'lancada' WHERE id = 'equino';
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT p.id, 'tropa', 20 FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) p WHERE k.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 20, sem_limite = false;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso, registro_associacao, pai_nome_externo)
    VALUES (t, f, 'ZZF-PAI', 'Trovão', 'M', 'ATIVO', 'Quarto de Milha', hoje - 3000, hoje, 'equino', 'lida', 'cavalo', 'criacao', 'P-1', 'Dom Aurélio') RETURNING id INTO pai;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso, haras_dono)
    VALUES (t, f, 'ZZF-MAE', 'Guia', 'F', 'ATIVO', 'Quarto de Milha', hoje - 3000, hoje, 'equino', 'lida', 'cavalo', 'criacao', 'Dono de Fora') RETURNING id INTO mae;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso)
    VALUES (t, f, 'ZZF-EGUA', 'Estrela', 'F', 'ATIVO', 'Quarto de Milha', hoje - 2000, hoje, 'equino', 'lida', 'cavalo', 'criacao') RETURNING id INTO egua;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, castrado, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id)
    VALUES (t, f, 'ZZF-LIDA', 'Canário', 'M', true, 'ATIVO', 'Crioulo', hoje - 2000, hoje, 'equino', 'lida', 'cavalo') RETURNING id INTO peao;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, mae_id, pai_id)
    VALUES (t, f, 'ZZF-POTRA', 'Jasmim', 'F', 'ATIVO', 'Quarto de Milha', hoje - 200, hoje, 'equino', 'lida', 'cavalo', mae, pai) RETURNING id INTO potra;

  -- papel
  INSERT INTO zz(n, obt, esp) SELECT 'papel sai sozinho', string_agg(haras_papel_atual, ',' ORDER BY brinco), 'matriz,lida,matriz,garanhao,potro' FROM vw_animais_metricas_dashboard WHERE brinco LIKE 'ZZF-%' AND tenant_id = t;
  INSERT INTO zz(n, obt, esp) SELECT 'potra fica na criação e com o dono da mãe', haras_uso || ' ' || haras_dono, 'criacao Dono de Fora' FROM animais WHERE id = potra;
  UPDATE animais SET data_nascimento = hoje - 1200 WHERE id = potra;
  INSERT INTO zz(n, obt, esp) SELECT 'com 3 anos passa a matriz sem ninguém mexer', haras_papel_atual, 'matriz' FROM vw_animais_metricas_dashboard WHERE id = potra;
  UPDATE animais SET data_nascimento = hoje - 200 WHERE id = potra;
  UPDATE animais SET haras_papel = 'doadora' WHERE id = egua;
  INSERT INTO zz(n, obt, esp) SELECT 'papel escolhido vale', haras_papel_atual, 'doadora' FROM vw_animais_metricas_dashboard WHERE id = egua;
  BEGIN UPDATE animais SET haras_papel = 'doadora' WHERE id = pai; msg := 'aceitou'; EXCEPTION WHEN check_violation THEN msg := 'recusou'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('macho não é doadora', msg, 'recusou');
  BEGIN UPDATE animais SET haras_papel = 'garanhao' WHERE id = peao; msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('castrado não é garanhão', msg, 'Cavalo castrado não pode ser garanhão.');
  UPDATE animais SET haras_papel = 'garanhao' WHERE id = pai;
  UPDATE animais SET castrado = true WHERE id = pai;
  INSERT INTO zz(n, obt, esp) SELECT 'castrar tira o papel de garanhão', coalesce(haras_papel, 'vazio'), 'vazio' FROM animais WHERE id = pai;
  UPDATE animais SET castrado = false WHERE id = pai;

  -- sem contratar, a família não é gravada
  BEGIN PERFORM public.haras_genealogia_salvar(egua, '[{"posicao":"P","nome":"Relâmpago Velho"}]'); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('sem Haras não grava genealogia', msg, 'O módulo Haras não está contratado.');
  INSERT INTO saas_addons (name, description, type, price, billing_cycle, is_active, metadata)
    VALUES ('ZZF Haras', 'teste', 'module', 1, 'monthly', false, '{"module_id":"Haras","animals":10,"criacao":"haras"}') RETURNING id INTO adic;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, adic, 'active') RETURNING id INTO ta;
  SELECT id INTO boi FROM animais WHERE tenant_id = t AND especie_id = 'bovino' AND deleted_at IS NULL LIMIT 1;
  SELECT id INTO outro FROM animais WHERE tenant_id <> t AND deleted_at IS NULL LIMIT 1;

  -- daqui em diante como o usuário logado, com as travas de leitura e gravação valendo
  SET LOCAL ROLE authenticated;
  PERFORM public.haras_genealogia_salvar(egua, '[{"posicao":"P","nome":" Relâmpago Velho ","registro":"R-9"},{"posicao":"M","nome":"Estrela Guia"},{"posicao":"PP","nome":"Raio de Ouro"},{"posicao":"MM","nome":"Estrela Antiga"}]');
  j := public.haras_genealogia(egua);
  INSERT INTO zz(n, obt, esp) VALUES
    ('pai de fora com registro', concat_ws('/', j -> 'P' ->> 'nome', j -> 'P' ->> 'registro'), 'Relâmpago Velho/R-9'),
    ('mãe de fora', j -> 'M' ->> 'nome', 'Estrela Guia'),
    ('avós de fora e os que faltam', concat_ws('/', j -> 'PP' ->> 'nome', coalesce(j -> 'PM' ->> 'nome', '-'), coalesce(j -> 'MP' ->> 'nome', '-'), j -> 'MM' ->> 'nome'), 'Raio de Ouro/-/-/Estrela Antiga');
  INSERT INTO zz(n, obt, esp) SELECT 'o pai de fora entra no cadastro', pai_nome_externo, 'Relâmpago Velho' FROM animais WHERE id = egua;
  UPDATE animais SET pai_nome_externo = 'Outro Pai' WHERE id = egua;
  j := public.haras_genealogia(egua) -> 'P';
  INSERT INTO zz(n, obt, esp) VALUES ('trocou o pai na ficha: o registro antigo não acompanha', concat_ws('/', j ->> 'nome', coalesce(j ->> 'registro', '-')), 'Outro Pai/-');
  PERFORM public.haras_genealogia_salvar(egua, '[{"posicao":"P","nome":""}]');
  INSERT INTO zz(n, obt, esp) VALUES ('nome vazio apaga', coalesce(public.haras_genealogia(egua) -> 'P' ->> 'nome', 'vazio'), 'vazio');

  j := public.haras_genealogia(potra);
  INSERT INTO zz(n, obt, esp) VALUES
    ('pais cadastrados vêm do cadastro', concat_ws('/', j -> 'P' ->> 'nome', j -> 'P' ->> 'registro', j -> 'M' ->> 'nome'), 'Trovão/P-1/Guia'),
    ('o avô vem da ficha do pai', concat_ws('/', j -> 'PP' ->> 'nome', (j -> 'PP' ->> 'informar_em' = pai::text)::text), 'Dom Aurélio/true');
  BEGIN PERFORM public.haras_genealogia_salvar(potra, '[{"posicao":"PM","nome":"Lua"}]'); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('família de pai cadastrado é na ficha dele', msg, 'O pai está no cadastro: a família dele é informada na ficha dele.');
  BEGIN PERFORM public.haras_genealogia_salvar(boi, '[{"posicao":"P","nome":"Lua"}]'); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('boi não tem genealogia de haras', msg, 'Cavalo não encontrado. Atualize a tela e tente de novo.');
  BEGIN PERFORM public.haras_genealogia_salvar(egua, '[{"posicao":"PP","nome":"Novo"},{"posicao":"XX","nome":"Lua"}]'); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('erro em um não grava nenhum', msg || ' ' || (public.haras_genealogia(egua) -> 'PP' ->> 'nome'), 'Parente desconhecido. Raio de Ouro');

  -- números do plantel (a conta de teste não tem outros cavalos)
  j := public.haras_plantel_resumo(f);
  INSERT INTO zz(n, obt, esp) VALUES ('números do plantel', concat_ws('/', j ->> 'total', j ->> 'criacao', j ->> 'registrados', j ->> 'com_pais', j ->> 'eguas'), '5/4/1/1/2'),
    ('abas do plantel', (j -> 'papeis')::text, '{"lida": 1, "potro": 1, "matriz": 1, "doadora": 1, "garanhao": 1}');

  -- fotos e documentos
  INSERT INTO animais_arquivos (tenant_id, animal_id, tipo, nome, caminho) VALUES (t, egua, 'foto', 'a.jpg', t || '/' || egua || '/a.jpg') RETURNING id INTO ft1;
  INSERT INTO animais_arquivos (tenant_id, animal_id, tipo, nome, caminho) VALUES (t, egua, 'foto', 'b.jpg', t || '/' || egua || '/b.jpg') RETURNING id INTO ft2;
  INSERT INTO animais_arquivos (tenant_id, animal_id, tipo, nome, caminho) VALUES (t, egua, 'dna', 'dna.pdf', t || '/' || egua || '/dna.pdf');
  INSERT INTO zz(n, obt, esp) SELECT 'a primeira foto é a principal', string_agg(nome, ','), 'a.jpg' FROM animais_arquivos WHERE animal_id = egua AND principal;
  PERFORM public.haras_foto_principal(ft2);
  INSERT INTO zz(n, obt, esp) SELECT 'trocar a principal', string_agg(nome, ','), 'b.jpg' FROM animais_arquivos WHERE animal_id = egua AND principal;
  DELETE FROM animais_arquivos WHERE id = ft2;
  INSERT INTO zz(n, obt, esp) SELECT 'apagou a principal: outra assume', string_agg(nome, ','), 'a.jpg' FROM animais_arquivos WHERE animal_id = egua AND principal;
  BEGIN INSERT INTO animais_arquivos (tenant_id, animal_id, tipo, nome, caminho) VALUES (t, boi, 'foto', 'x', t || '/' || boi || '/x'); msg := 'aceitou'; EXCEPTION WHEN insufficient_privilege THEN msg := 'recusou'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('arquivo em boi é recusado', msg, 'recusou');
  BEGIN INSERT INTO animais_arquivos (tenant_id, animal_id, tipo, nome, caminho) VALUES (t, egua, 'foto', 'x', gen_random_uuid() || '/' || egua || '/x'); msg := 'aceitou'; EXCEPTION WHEN insufficient_privilege THEN msg := 'recusou'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('pasta de outra conta é recusada', msg, 'recusou');
  INSERT INTO storage.objects (bucket_id, name) VALUES ('animais-arquivos', t || '/' || egua || '/a.jpg');
  INSERT INTO zz(n, obt, esp) SELECT 'o arquivo guardado abre', count(*)::text, '1' FROM storage.objects WHERE bucket_id = 'animais-arquivos';
  FOR r IN SELECT * FROM (VALUES ('de outra conta', coalesce(outro, gen_random_uuid()) || '/' || egua), ('de animal alheio', t || '/' || coalesce(outro, gen_random_uuid())), ('com nome errado', t || '/abc')) v(n, pasta) LOOP
    BEGIN INSERT INTO storage.objects (bucket_id, name) VALUES ('animais-arquivos', r.pasta || '/z.jpg'); msg := 'aceitou'; EXCEPTION WHEN insufficient_privilege THEN msg := 'recusou'; END;
    INSERT INTO zz(n, obt, esp) VALUES ('pasta ' || r.n || ' não recebe arquivo', msg, 'recusou');
  END LOOP;
  RESET ROLE;

  -- pai excluído do cadastro deixa de travar o nome escrito
  UPDATE animais SET deleted_at = now() WHERE id = pai;
  SET LOCAL ROLE authenticated;
  PERFORM public.haras_genealogia_salvar(potra, '[{"posicao":"P","nome":"Trovão"}]');
  RESET ROLE;
  j := public.haras_genealogia(potra) -> 'P';
  INSERT INTO zz(n, obt, esp) VALUES ('pai excluído: o nome passa a ser de fora', concat_ws('/', j ->> 'nome', coalesce(j ->> 'animal_id', '-')), 'Trovão/-');

  -- cancelou: nada é apagado, mas não entra nada novo
  UPDATE saas_tenant_addons SET status = 'canceled', current_period_end = now() - interval '1 day' WHERE id = ta;
  SELECT count(*) INTO antes FROM animais_arquivos WHERE tenant_id = t;
  SET LOCAL ROLE authenticated;
  BEGIN INSERT INTO animais_arquivos (tenant_id, animal_id, tipo, nome, caminho) VALUES (t, egua, 'foto', 'c', t || '/' || egua || '/c'); msg := 'aceitou'; EXCEPTION WHEN insufficient_privilege THEN msg := 'recusou'; END;
  RESET ROLE;
  INSERT INTO zz(n, obt, esp) VALUES ('cancelado: guarda o que havia e não aceita novo', antes || ' ' || msg, '2 recusou');
  INSERT INTO zz(n, obt, esp) SELECT 'cancelado: genealogia guardada', count(*)::text, '3' FROM animais_ancestrais WHERE animal_id = egua;

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN
      falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': veio [' || coalesce(r.obt, 'nulo') || '], esperado [' || r.esp || ']';
    END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 7 PARTE 2 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
