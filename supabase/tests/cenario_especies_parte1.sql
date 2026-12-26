-- Etapa 1, parte 1: regras por espécie (migration 20270508120000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  a uuid; b uuid; l uuid; ev uuid; r record; rel text := ''; falhas int := 0; msg text; n int;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"sub":"bce32e35-aa2b-4700-b265-95ec06afab4c","role":"authenticated"}', true);
  CREATE TEMP TABLE zz(n text, obt text, esp text) ON COMMIT DROP;
  INSERT INTO zz SELECT 'só bovinos', string_agg(id, ','), 'bovino' FROM especies;

  -- uma segunda espécie, só dentro deste ensaio
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(e) || '{"id":"zz_equino","nome":"ZZ","vende_por_arroba":false}')).* FROM especies e WHERE id = 'bovino';
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, especie_id, aptidao_id) VALUES (t, f, 'ZZE1', 'F', 'ATIVO', 'zz_equino', 'lida') RETURNING id INTO a;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status) VALUES (t, f, 'ZZE2', 'F', 'ATIVO') RETURNING id INTO b;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, especie_id, aptidao_id) VALUES (t, f, 'ZZ lote equino', 'zz_equino', 'lida') RETURNING id INTO l;
  INSERT INTO zz SELECT 'animal sem informar espécie', especie_id || '/' || aptidao_id, 'bovino/corte' FROM animais WHERE id = b;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (t, f, a, 380, public.fn_hoje());
  INSERT INTO zz SELECT 'pesagem herda a espécie do animal', especie_id, 'zz_equino' FROM pesagens WHERE animal_id = a;

  FOREACH msg IN ARRAY ARRAY['''especie_que_nao_existe''', 'NULL'] LOOP
    BEGIN
      EXECUTE format('UPDATE animais SET especie_id = %s WHERE id = %L', msg, b);
      INSERT INTO zz VALUES ('animal recusa espécie ' || msg, 'ACEITOU', 'RECUSOU');
    EXCEPTION WHEN foreign_key_violation OR not_null_violation THEN
      INSERT INTO zz VALUES ('animal recusa espécie ' || msg, 'RECUSOU', 'RECUSOU');
    END;
  END LOOP;

  -- gatilho do estoque, isolado das outras travas de movimentação
  CREATE TEMP TABLE zz_mov(k text, animal_id uuid, lote_pecuario_id uuid, origem_destino text, especie_id text, aptidao_id text) ON COMMIT DROP;
  CREATE TRIGGER zz_t BEFORE INSERT ON zz_mov FOR EACH ROW EXECUTE FUNCTION public.trg_set_especie_estoque();
  INSERT INTO zz_mov(k, animal_id, lote_pecuario_id, origem_destino, especie_id) VALUES
    ('do animal', a, NULL, NULL, NULL), ('do lote', NULL, l, NULL, NULL), ('animal bovino', b, NULL, NULL, NULL),
    ('só pela origem', NULL, NULL, 'Nutrição', NULL), ('informada', b, NULL, NULL, 'zz_equino'), ('fora da pecuária', NULL, NULL, 'Compra', NULL);
  INSERT INTO zz SELECT 'estoque: ' || m.k, coalesce(m.especie_id, '-') || '/' || coalesce(m.aptidao_id, '-'), x.e
    FROM zz_mov m JOIN (VALUES ('do animal', 'zz_equino/lida'), ('do lote', 'zz_equino/lida'), ('animal bovino', 'bovino/corte'),
      ('só pela origem', 'bovino/corte'), ('informada', 'zz_equino/corte'), ('fora da pecuária', '-/-')) x(k, e) USING (k);

  -- caminhos do banco que criam animal, pasto e curral
  BEGIN
    PERFORM rpc_importar_animais(t, f, jsonb_build_array(jsonb_build_object('linha', 2, 'brinco', 'ZZE-IMP', 'sexo', 'M', 'raca', 'Nelore', 'peso_atual', 250)));
    INSERT INTO zz SELECT 'importação de animais', coalesce(max(especie_id || '/' || aptidao_id), 'não gravou'), 'bovino/corte' FROM animais WHERE tenant_id = t AND brinco = 'ZZE-IMP';
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES ('importação de animais', SQLERRM, 'bovino/corte');
  END;
  BEGIN
    PERFORM rpc_importar_cadastro(gen_random_uuid(), 'pastos', f, jsonb_build_array(jsonb_build_object('linha', 2, 'nome', 'ZZE pasto', 'area', 10)));
    INSERT INTO zz SELECT 'importação de pastos', coalesce(max(especie_id || '/' || aptidao_id), 'não gravou'), 'bovino/corte' FROM pastos WHERE tenant_id = t AND nome = 'ZZE pasto';
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES ('importação de pastos', SQLERRM, 'bovino/corte');
  END;
  BEGIN
    INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status)
      VALUES (t, f, b, 'Parto', current_date - 1, 'pending') RETURNING id INTO ev;
    PERFORM reproducao_criar_cria(ev, t, '{"brinco":"ZZE-CRIA","sexo":"M","peso_nascimento":32}'::jsonb, NULL);
    INSERT INTO zz SELECT 'cria herda da mãe', coalesce(max(especie_id || '/' || aptidao_id), 'não gravou'), 'bovino/corte' FROM animais WHERE tenant_id = t AND brinco = 'ZZE-CRIA';
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES ('cria herda da mãe', SQLERRM, 'bovino/corte');
  END;
  BEGIN
    INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, f, 'ZZE lote confinado') RETURNING id INTO l;
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, lote_id, peso_atual, data_entrada) VALUES (t, f, 'ZZE-CONF', 'M', 'ATIVO', l, 400, current_date - 9);
    PERFORM iniciar_ciclo_confinamento(t, jsonb_build_object('fazenda_id', f, 'nome_curral', 'ZZE curral', 'lote_id', l, 'capacidade_animais', 10, 'dof_alvo', 100,
      'data_inicio', (current_date - 1)::text, 'especie_id', 'bovino', 'aptidao_id', 'corte'), true);
    INSERT INTO zz SELECT 'ciclo de confinamento', coalesce(max(especie_id), 'não gravou'), 'bovino' FROM confinamento WHERE tenant_id = t AND lote_id = l;
  EXCEPTION WHEN OTHERS THEN INSERT INTO zz VALUES ('ciclo de confinamento', SQLERRM, 'bovino');
  END;

  INSERT INTO zz VALUES ('visitante não lê', has_table_privilege('anon', 'public.especies', 'SELECT')::text, 'false'),
    ('logado lê', has_table_privilege('authenticated', 'public.especies', 'SELECT')::text, 'true'),
    ('logado não grava', (has_table_privilege('authenticated', 'public.especies', 'INSERT') OR has_table_privilege('authenticated', 'public.especies', 'UPDATE')
      OR has_table_privilege('authenticated', 'public.especies', 'DELETE'))::text, 'false');
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO n FROM public.especies;
  RESET ROLE;
  INSERT INTO zz VALUES ('logado enxerga as linhas', n::text, '2');

  FOR r IN SELECT * FROM zz LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; END IF;
    rel := rel || CASE WHEN r.obt IS NOT DISTINCT FROM r.esp THEN 'OK    ' ELSE 'FALHA ' END || r.n || ': ' || coalesce(r.obt, 'nulo') || CASE WHEN r.obt IS DISTINCT FROM r.esp THEN ' (esperado ' || r.esp || ')' ELSE '' END || E'\n';
  END LOOP;
  RAISE EXCEPTION E'CENARIO (rollback) falhas=%\n%', falhas, rel;
END
$caso$;
