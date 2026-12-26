-- Lote 15 (G18): a morte durante o ciclo aberto aparece na ficha do curral. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + 20270505100000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Com a função antiga falham: a morte e a pesagem de quem morreu. O encerramento (que não mudou) entra como conferência.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  fa uuid; lo uuid; outro uuid; cu uuid; a1 uuid; a2 uuid; a3 uuid; a4 uuid; velho uuid;
  k jsonb; msg text; rel text; falhas int;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ15M A') RETURNING id INTO fa;
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, fa, 'ZZ15M LOTE') RETURNING id INTO lo;
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, fa, 'ZZ15M OUTRO') RETURNING id INTO outro;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, fa, lo, 'ZZ15M1', 'M', 'Nelore', hoje - 900, hoje - 90, 'Compra', 380, 380, 'ATIVO') RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, fa, lo, 'ZZ15M2', 'M', 'Nelore', hoje - 900, hoje - 90, 'Compra', 380, 380, 'ATIVO') RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, fa, lo, 'ZZ15M3', 'M', 'Nelore', hoje - 900, hoje - 90, 'Compra', 380, 380, 'ATIVO') RETURNING id INTO a3;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, fa, outro, 'ZZ15M4', 'M', 'Nelore', hoje - 900, hoje - 90, 'Compra', 380, 380, 'ATIVO') RETURNING id INTO a4;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, fa, lo, 'ZZ15M5', 'M', 'Nelore', hoje - 900, hoje - 90, 'Compra', 380, 380, 'ATIVO') RETURNING id INTO velho;
  -- morreu antes de o ciclo começar: é de outro ciclo
  PERFORM rpc_baixar_animal(t, ARRAY[velho], 'MORTE', hoje - 40, NULL, 'raio');
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, lote_id, data_inicio, status, dof_alvo, peso_entrada, cabecas_entrada, capacidade_animais)
    VALUES (t, fa, 'ZZ15M CURRAL', lo, hoje - 30, 'active', 90, 380, 3, 10) RETURNING id INTO cu;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (t, fa, a1, 400, hoje - 10), (t, fa, a2, 420, hoje - 10);

  k := get_confinamento_ficha(cu);
  INSERT INTO zz(n, obt, esp) SELECT 'antes da baixa: nenhuma morte', count(*)::text, '0' FROM jsonb_array_elements(k->'eventos') e WHERE e->>'tipo' = 'morte';
  PERFORM rpc_baixar_animal(t, ARRAY[a2], 'MORTE', hoje, NULL, 'picada de cobra');
  PERFORM rpc_baixar_animal(t, ARRAY[a4], 'MORTE', hoje, NULL, 'outro lote');
  PERFORM rpc_baixar_animal(t, ARRAY[a3], 'ROUBO_EXTRAVIO', hoje, 'sumiu do curral');
  INSERT INTO zz(n, obt, esp) SELECT 'a baixa tira do lote e guarda o lote de saída', (lote_id IS NULL)::text || '/' || (lote_saida_id = lo)::text, 'true/true' FROM animais WHERE id = a2;

  k := get_confinamento_ficha(cu);
  INSERT INTO zz(n, obt, esp) SELECT 'ciclo aberto: a morte aparece, só a deste lote e deste ciclo', count(*) || '/' || coalesce(max(e->>'detalhe'), '-'), '1/ZZ15M2 — picada de cobra'
    FROM jsonb_array_elements(k->'eventos') e WHERE e->>'tipo' = 'morte';
  INSERT INTO zz(n, obt, esp) SELECT 'a pesagem de quem morreu continua na ficha', max(e->>'detalhe'), '2 animais, média 410.0 kg'
    FROM jsonb_array_elements(k->'eventos') e WHERE e->>'tipo' = 'pesagem';
  INSERT INTO zz(n, obt, esp) VALUES ('o encerramento conta a mesma morte (não mudou)', fn_confinamento_fechamento(t, cu, hoje, 440)->>'mortes', '1');
  INSERT INTO zz(n, obt, esp) VALUES ('sem login não abre', has_function_privilege('anon', 'public.get_confinamento_ficha(uuid)', 'execute')::text, 'false');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || zz.n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY zz.k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'LOTE 15 G18: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
