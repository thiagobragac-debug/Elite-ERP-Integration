-- Teste de 24/12/2026, T-02, T-10, T-12 e T-13. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; +
-- 20270507110000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo. Tenant ZZ FAZENDA TESTE 1224.
DO $caso$
DECLARE
  t uuid := '7eb3c454-2aec-45c3-9470-a9788ee1c08a'; f uuid := '2156d100-8f9a-41b4-a3ea-dca2c93c80aa';
  u uuid := 'edef4997-5a52-4cbc-8446-4b4637305362'; hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  lote uuid := 'c5467b08-4118-47c6-9dd2-34595d325619'; pasto uuid := 'ff65f44e-07f9-4041-a382-25d603a9d927';
  linhas jsonb; ruins jsonb; r jsonb; t0 timestamptz; ms_val int; ms_grava int; rel text; falhas int; antes int; erro text;
BEGIN
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  SELECT count(*) INTO antes FROM pesagens WHERE tenant_id = t;
  SELECT jsonb_agg(jsonb_build_object('linha', x.i, 'brinco', lower(x.brinco), 'data_pesagem', hoje, 'peso', 400 + x.i, 'jejum', 'S')) INTO linhas
    FROM (SELECT a.brinco, row_number() OVER (ORDER BY a.brinco) i FROM animais a WHERE a.tenant_id = t AND a.fazenda_id = f AND a.deleted_at IS NULL AND a.status = 'ATIVO'
           AND NOT EXISTS (SELECT 1 FROM pesagens p WHERE p.animal_id = a.id AND p.data_pesagem = hoje AND p.deleted_at IS NULL) ORDER BY a.brinco LIMIT 60) x;
  SET LOCAL ROLE authenticated;
  t0 := clock_timestamp(); r := rpc_importar_pesagens(t, f, linhas, true); ms_val := extract(epoch FROM clock_timestamp() - t0) * 1000;
  INSERT INTO zz(n, obt, esp) VALUES ('conferir não grava', (r->>'ok') || ' ' || (SELECT count(*) FROM pesagens WHERE tenant_id = t), 'true ' || antes);
  t0 := clock_timestamp(); r := rpc_importar_pesagens(t, f, linhas); ms_grava := extract(epoch FROM clock_timestamp() - t0) * 1000;
  INSERT INTO zz(n, obt, esp) VALUES ('grava as 60', r->>'importados', '60'), ('60 pesagens cabem com folga no limite de 8 s', (ms_grava < 5000)::text, 'true');
  r := rpc_importar_pesagens(t, f, linhas);
  INSERT INTO zz(n, obt, esp) VALUES ('reenviar a mesma planilha não duplica nem dá erro', (r->>'importados') || '/' || (r->>'ja_existiam'), '0/60');
  ruins := jsonb_build_array(linhas->0 || '{"peso": 999, "linha": 1}', '{"linha": 2, "brinco": "NAO-EXISTE", "data_pesagem": "2026-12-01", "peso": 300}'::jsonb,
    linhas->1 || '{"peso": 2, "linha": 3}', linhas->2 || '{"linha": 4, "data_pesagem": "2099-01-01"}', linhas->3 || '{"linha": 5, "data_pesagem": "2026-12-02"}', linhas->3 || '{"linha": 6, "data_pesagem": "2026-12-02"}');
  r := rpc_importar_pesagens(t, f, ruins, true);
  INSERT INTO zz(n, obt, esp) VALUES ('aponta cada linha errada', (SELECT string_agg(e->>'linha', ',' ORDER BY (e->>'linha')::int) FROM jsonb_array_elements(r->'erros') e), '1,2,3,4,5,6');
  BEGIN r := rpc_importar_pesagens(t, f, ruins); erro := 'aceitou'; EXCEPTION WHEN OTHERS THEN erro := split_part(SQLERRM, ':', 1); END;
  INSERT INTO zz(n, obt, esp) VALUES ('gravar com erro é recusado', erro, 'IMPORTACAO_PESAGENS');

  -- a conta de teste está no limite do plano: abre vagas (desfeito no fim)
  RESET ROLE;
  UPDATE animais SET deleted_at = now() WHERE id IN (SELECT id FROM animais WHERE tenant_id = t AND deleted_at IS NULL ORDER BY created_at DESC LIMIT 30);
  SET LOCAL ROLE authenticated;
  r := rpc_importar_animais(t, f, jsonb_build_array(
    jsonb_build_object('linha', 2, 'brinco', 'ZZ24I-1', 'sexo', 'M', 'raca', 'Nelore', 'lote_id', lote, 'data_entrada', hoje - 40, 'peso_atual', 250, 'data_pesagem', hoje - 40),
    jsonb_build_object('linha', 3, 'brinco', 'ZZ24I-2', 'sexo', 'M', 'raca', 'Nelore', 'lote_id', lote)));
  INSERT INTO zz(n, obt, esp) VALUES ('importa com lote e sem pasto', (r->>'ok') || ' ' || (r->>'importados') || coalesce(' ' || (r->>'codigo'), ''), 'true 2');
  INSERT INTO zz(n, obt, esp) SELECT 'herda o pasto do lote', count(*)::text, '2' FROM animais WHERE tenant_id = t AND brinco LIKE 'ZZ24I-%' AND pasto_id = pasto;
  INSERT INTO zz(n, obt, esp) SELECT 'entrada no lote ' || a.brinco, (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date::text, CASE a.brinco WHEN 'ZZ24I-1' THEN hoje - 40 ELSE hoje END::text
    FROM animais a JOIN historico_movimentacao_animal h ON h.animal_id = a.id WHERE a.tenant_id = t AND a.brinco LIKE 'ZZ24I-%' ORDER BY a.brinco;
  RESET ROLE;
  UPDATE pastos SET carencia_ate = hoje + 10 WHERE id = pasto;
  SET LOCAL ROLE authenticated;
  r := rpc_importar_animais(t, f, jsonb_build_array(jsonb_build_object('linha', 2, 'brinco', 'ZZ24I-3', 'sexo', 'M', 'raca', 'Nelore', 'lote_id', lote)));
  INSERT INTO zz(n, obt, esp) VALUES ('pasto em carência não barra a importação e é contado', (r->>'importados') || ' ' || (r->>'sem_pasto_do_lote'), '1 1');
  RESET ROLE;
  -- a trava só existe em plano com limite
  INSERT INTO zz(n, obt, esp) SELECT 'trava do limite do plano tomada nesta transação', (count(*) > 0)::text, (SELECT (coalesce(animals_limit, 0) > 0)::text FROM fn_plano_limites((SELECT plano FROM tenants WHERE id = t)))
    FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid() AND classid = (hashtext('limite_animais')::bigint & 4294967295)::oid;
  INSERT INTO zz(n, obt, esp) VALUES ('anon não importa', has_function_privilege('anon', 'public.rpc_importar_pesagens(uuid,uuid,jsonb,boolean)', 'execute')::text, 'false');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'IMPORTACOES: % conferências, % falha(s) — conferir % ms, gravar 60 % ms\n%', (SELECT count(*) FROM zz), falhas, ms_val, ms_grava, rel;
END $caso$;
