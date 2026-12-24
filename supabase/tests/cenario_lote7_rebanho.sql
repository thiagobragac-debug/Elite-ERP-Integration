-- Lote 7 / REB-01 e REB-02. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte: BEGIN; + migrations 20270429050000 a 20270429800000 (se não aplicadas) + este arquivo. O RAISE do fim desfaz tudo.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := gen_random_uuid(); fa uuid; fb uuid; lo uuid; r uuid;
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  m0 date := (date_trunc('month', now() AT TIME ZONE 'America/Sao_Paulo') - interval '3 months')::date;
  rel text; falhas int; j jsonb; k jsonb; a uuid; x record; n_mes int := 0; dif int := 0; lin int := 0;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"sub":"bce32e35-aa2b-4700-b265-95ec06afab4c","role":"authenticated"}', true);
  PERFORM set_config('tauze.mover_animal', '1', true);
  UPDATE tenants SET plano = NULL WHERE id = t;
  CREATE TEMP TABLE zz(n text, obt text, esp text) ON COMMIT DROP;

  -- Todas as organizações, 14 meses: a linha final de um mês é a inicial do mês seguinte, faixa por faixa
  FOR x IN SELECT DISTINCT an.tenant_id AS tn FROM animais an WHERE an.deleted_at IS NULL LOOP
    FOR i IN 0..13 LOOP
      j := fn_rebanho_evolucao_calc(x.tn, NULL, (date_trunc('month', hoje) - make_interval(months => i + 1))::date, (date_trunc('month', hoje) - make_interval(months => i))::date - 1);
      k := fn_rebanho_evolucao_calc(x.tn, NULL, (date_trunc('month', hoje) - make_interval(months => i))::date, (date_trunc('month', hoje) - make_interval(months => i - 1))::date - 1);
      n_mes := n_mes + 1;
      SELECT lin + count(*) INTO lin FROM (
        SELECT l->>'sexo' s, l->>'era' e, (l->>'saldo_final')::int q FROM jsonb_array_elements(j->'linhas') l WHERE (l->>'saldo_final')::int > 0
        EXCEPT SELECT l->>'sexo', l->>'era', (l->>'saldo_inicial')::int FROM jsonb_array_elements(k->'linhas') l) d;
      SELECT lin + count(*) INTO lin FROM (
        SELECT l->>'sexo' s, l->>'era' e, (l->>'saldo_inicial')::int q FROM jsonb_array_elements(k->'linhas') l WHERE (l->>'saldo_inicial')::int > 0
        EXCEPT SELECT l->>'sexo', l->>'era', (l->>'saldo_final')::int FROM jsonb_array_elements(j->'linhas') l) d;
      SELECT dif + count(*) INTO dif FROM jsonb_array_elements(j->'linhas') l WHERE (l->>'diferenca')::int <> 0;
    END LOOP;
  END LOOP;
  INSERT INTO zz VALUES ('linhas que não batem entre um mês e o seguinte (' || n_mes || ' pares de meses)', lin::text, '0'), ('linhas com diferença', dif::text, '0');

  -- Fazenda nova, 1 bezerra que faz 13 meses no meio do mês
  UPDATE tenants SET plano = NULL WHERE id = t;  -- o plano de teste só permite uma fazenda
  INSERT INTO fazendas (id, tenant_id, nome) VALUES (f, t, 'ZZL7 REBANHO');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, data_entrada, peso_inicial, origem)
    VALUES (t, f, 'ZZL7-1', 'F', 'ATIVO', (m0 + 14 - interval '13 months')::date, m0 - 60, 200, 'Compra');
  j := fn_rebanho_evolucao_calc(t, f, m0, (m0 + interval '1 month')::date - 1);
  INSERT INTO zz SELECT 'virou de faixa: abre em 0-12, passa e fecha em 13-24',
    string_agg((l->>'era') || ' i' || (l->>'saldo_inicial') || ' e' || (l->>'mudanca_entrada') || ' s' || (l->>'mudanca_saida') || ' f' || (l->>'saldo_final') || ' d' || (l->>'diferenca'), ' | ' ORDER BY l->>'era'),
    '0-12 i1 e0 s1 f0 d0 | 13-24 i0 e1 s0 f1 d0' FROM jsonb_array_elements(j->'linhas') l;
  INSERT INTO zz SELECT 'totais fecham', (j->'totais'->>'saldo_inicial') || '/' || (j->'totais'->>'saldo_final') || '/' || (j->'totais'->>'diferenca'), '1/1/0';

  -- REB-01: só morte no período
  DELETE FROM animais WHERE fazenda_id = f;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, data_entrada, peso_inicial, peso_atual, origem)
    VALUES (t, f, 'ZZL7-2', 'M', 'ATIVO', m0 - 900, m0 - 60, 300, 300, 'Compra') RETURNING id INTO a;
  PERFORM rpc_baixar_animal(t, ARRAY[a], 'MORTE', hoje - 1, NULL, 'raio', 400);
  j := rebanho_indicadores(f, m0, hoje)->'arrobas';
  INSERT INTO zz SELECT 'só um animal que morreu: arrobas produzidas <= 0', ((j->>'total')::numeric <= 0)::text, 'true';
  INSERT INTO zz SELECT 'perda por morte à parte (400 kg x 52% / 15)', j->>'perdidas_morte', '13.87';
  INSERT INTO zz SELECT 'peso das saídas não soma o morto', (j->>'peso_saidas_kg')::numeric::int::text, '0';
  -- abate interno conta como produção
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, data_entrada, peso_inicial, peso_atual, origem)
    VALUES (t, f, 'ZZL7-3', 'M', 'ATIVO', m0 - 900, m0 - 60, 300, 300, 'Compra') RETURNING id INTO a;
  PERFORM rpc_baixar_animal(t, ARRAY[a], 'ABATE_INTERNO', hoje - 1, NULL, NULL, 450);
  k := rebanho_indicadores(f, m0, hoje)->'arrobas';
  INSERT INTO zz SELECT 'abate de 450 kg que abriu com 300: soma 5,2 @', ((k->>'total')::numeric - (j->>'total')::numeric)::text, '5.20';
  j := rebanho_indicadores(f, m0, hoje);
  INSERT INTO zz SELECT 'mortalidade continua contando a morte', j->'mortalidade'->>'mortes', '1';
  INSERT INTO zz SELECT 'causa da morte continua listada', j->'mortalidade'->'por_causa'->0->>'causa', 'raio';

  -- Transferência entre fazendas (migration 20270429800000): sai de uma, entra na outra, na data da chegada
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZL7 ORIGEM') RETURNING id INTO fa;
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZL7 DESTINO') RETURNING id INTO fb;
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, fa, 'ZZL7 LOTE') RETURNING id INTO lo;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    SELECT t, fa, CASE WHEN n = 1 THEN lo END, 'ZZ7T' || n, 'M', 'Nelore', hoje - 700, m0, 'Compra', 300, 300, 'ATIVO' FROM generate_series(1, 2) n;
  r := process_romaneio_embarque(jsonb_build_object('tipo_destino', 'TRANSFERENCIA', 'valorTotal', 0, 'preco_por_arroba', 0,
         'formData', jsonb_build_object('comprador', 'ZZ', 'destino', 'ZZ', 'gta_numero', 'ZZL7T', 'data_embarque', hoje - 41, 'fazenda_destino_id', fb),
         'composicaoCarga', (SELECT jsonb_agg(jsonb_build_object('animal_id', id, 'peso_kg', 300, 'brinco', brinco)) FROM animais WHERE fazenda_id = fa)), t, fa);
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) SELECT t, fa, id, 400, hoje - 42 FROM animais WHERE fazenda_id = fa;
  PERFORM transit_romaneio(r, t);
  PERFORM conclude_romaneio(r, 'TRANSFERENCIA', t, jsonb_build_object('data_chegada', hoje - 40));
  j := rebanho_evolucao(fa, m0, hoje)->'totais'; k := rebanho_evolucao(fb, m0, hoje)->'totais';
  INSERT INTO zz VALUES ('transferência: origem entra 2, sai 2, fecha 0', concat_ws('/', j->>'outras_entradas', j->>'transferencias_saida', j->>'saldo_final'), '2/2/0'),
    ('transferência: destino recebe 2 e fecha 2', concat_ws('/', k->>'transferencias_entrada', k->>'compras', k->>'outras_entradas', k->>'saldo_final'), '2/0/0/2'),
    ('transferência: um dia antes da chegada o gado é da origem', concat_ws('/', rebanho_evolucao(fa, m0, hoje - 41)->'totais'->>'saldo_final', rebanho_evolucao(fb, m0, hoje - 41)->'totais'->>'saldo_final'), '2/0');
  INSERT INTO zz SELECT 'transferência: presença no lote de origem termina na chegada', string_agg((hoje - e.fim)::text, ','), '40' FROM vw_frota_estadias_lote e WHERE e.lote_id = lo;
  -- ganho de 100 kg na origem (pesagem na saída) e de 50 kg no destino: cada fazenda com o seu
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) SELECT t, fb, id, 450, hoje FROM animais WHERE fazenda_id = fb;
  INSERT INTO zz VALUES ('arrobas por fazenda: ganho fica onde aconteceu', concat_ws('/', rebanho_indicadores(fa, m0, hoje)->'arrobas'->>'ganho_kg', rebanho_indicadores(fb, m0, hoje)->'arrobas'->>'ganho_kg'), '200.0/100.0');
  PERFORM estornar_conclusao_romaneio(r, t, 'ZZL7 desfazendo');
  j := rebanho_evolucao(fa, m0, hoje)->'totais'; k := rebanho_evolucao(fb, m0, hoje)->'totais';
  INSERT INTO zz VALUES ('transferência estornada: tudo volta à origem', concat_ws('/', j->>'transferencias_saida', j->>'saldo_final', k->>'transferencias_entrada', k->>'saldo_final'), '0/2/0/0');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp),
         string_agg(CASE WHEN obt IS NOT DISTINCT FROM esp THEN 'OK    ' ELSE 'FALHA ' END || n || ' = ' || coalesce(obt, 'nulo') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || esp || ')' ELSE '' END, E'\n')
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'RELATORIO (% falha(s))\n%', falhas, rel;
END $caso$;
