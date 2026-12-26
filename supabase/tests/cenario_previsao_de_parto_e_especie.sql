-- Previsão de parto igual nas duas telas e espécie sempre preenchida (migration 20270508110000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  l uuid := '51cba3dd-5754-4fad-9603-3d05bc3c4a79';
  v uuid := '14e4d05e-9501-4533-b636-b9ab6d93cc47';
  c uuid := gen_random_uuid(); e uuid; m uuid; j jsonb;
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  r record; rel text := ''; falhas int := 0;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"sub":"bce32e35-aa2b-4700-b265-95ec06afab4c","role":"authenticated"}', true);
  CREATE TEMP TABLE zz(n text, obt text, esp text) ON COMMIT DROP;

  -- Datas longe das outras coberturas da fazenda; cada raça em um dia, para o mês previsto ser conferível.
  FOR r IN SELECT * FROM (VALUES ('Nelore'), ('Angus'), (NULL), ('Raça que não existe')) x(raca) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual)
      VALUES (t, f, 'ZZPP-' || coalesce(left(r.raca, 5), 'SEM'), 'F', 'ATIVO', r.raca, hoje - 1500, 420) RETURNING id INTO m;
    INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, resultado, status)
      VALUES (t, f, m, 'IATF', hoje - 100, 'P', 'completed');
    INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, resultado, status, dias_gestacao)
      VALUES (t, f, m, 'Palpação', hoje - 50, 'Prenha', 'completed', 50);
    UPDATE eventos_reprodutivos SET data_parto_previsto = NULL WHERE animal_id = m;
    j := public.animal_ficha_reprodutiva(m);
    INSERT INTO zz VALUES ('ficha: ' || coalesce(r.raca, 'sem raça'), j->>'previsao_parto', (hoje - 100 + public.fn_dias_gestacao(r.raca, t, 'bovino'))::text);
    INSERT INTO zz SELECT 'espécie preenchida sem informar: ' || coalesce(r.raca, 'sem raça'), especie_id || '/' || aptidao_id, 'bovino/corte' FROM animais WHERE id = m;
  END LOOP;

  INSERT INTO estacoes_monta (tenant_id, fazenda_id, nome, data_inicio, data_fim)
    VALUES (t, f, 'ZZ previsão', hoje - 101, hoje - 99) RETURNING id INTO e;
  j := public.reproducao_estacao_ciclos(e);
  INSERT INTO zz SELECT 'estação: soma dos previstos', (SELECT sum((x->>'previstos')::int) FROM jsonb_array_elements(j->'paricao') x)::text,
    (SELECT count(DISTINCT ev.animal_id) FROM eventos_reprodutivos ev WHERE ev.tenant_id = t AND ev.fazenda_id = f AND ev.deleted_at IS NULL
       AND ev.tipo_evento IN ('IATF', 'Monta') AND ev.data_evento BETWEEN hoje - 101 AND hoje - 99
       AND EXISTS (SELECT 1 FROM eventos_reprodutivos p WHERE p.animal_id = ev.animal_id AND p.deleted_at IS NULL AND p.tipo_evento = 'Palpação'
                      AND p.resultado = 'Prenha' AND p.data_evento >= ev.data_evento))::text;
  -- mês a mês: a estação tem que prever o que a ficha de cada vaca prevê
  INSERT INTO zz SELECT 'estação igual às fichas em ' || k.mes, coalesce((SELECT x->>'previstos' FROM jsonb_array_elements(j->'paricao') x WHERE x->>'mes' = k.mes), '0'), k.n::text
    FROM (SELECT to_char((public.animal_ficha_reprodutiva(a.id)->>'previsao_parto')::date, 'YYYY-MM') AS mes, count(*) AS n
            FROM animais a WHERE a.tenant_id = t AND a.brinco LIKE 'ZZPP-%' GROUP BY 1) k
   WHERE NOT EXISTS (SELECT 1 FROM eventos_reprodutivos o JOIN animais a ON a.id = o.animal_id
                      WHERE o.tenant_id = t AND o.data_evento BETWEEN hoje - 101 AND hoje - 99 AND a.brinco NOT LIKE 'ZZPP-%');

  PERFORM public.rpc_registrar_compra_animais(t,
    jsonb_build_object('id', c, 'fazenda_id', f, 'fornecedor_id', v, 'data_compra', hoje, 'quantidade_cabecas', 1, 'peso_total_kg', 200, 'valor_total', 3000),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZPPC1', 'sexo', 'F', 'peso_inicial', 200, 'fazenda_id', f, 'lote_id', l, 'valor_compra', 3000)));
  INSERT INTO zz SELECT 'animal comprado com espécie', especie_id || '/' || aptidao_id, 'bovino/corte' FROM animais WHERE lote_compra_id = c;
  INSERT INTO zz SELECT 'pesagem da compra com espécie', p.especie_id, 'bovino' FROM pesagens p JOIN animais a ON a.id = p.animal_id WHERE a.lote_compra_id = c;
  INSERT INTO zz SELECT 'nada sem espécie em ' || q.t, q.n::text, '0' FROM (
    SELECT 'animais' t, count(*) n FROM animais WHERE especie_id IS NULL OR aptidao_id IS NULL
    UNION ALL SELECT 'lotes', count(*) FROM lotes WHERE especie_id IS NULL OR aptidao_id IS NULL
    UNION ALL SELECT 'pastos', count(*) FROM pastos WHERE especie_id IS NULL OR aptidao_id IS NULL
    UNION ALL SELECT 'pesagens', count(*) FROM pesagens WHERE especie_id IS NULL
    UNION ALL SELECT 'eventos', count(*) FROM eventos_reprodutivos WHERE especie_id IS NULL AND animal_id IS NOT NULL
    UNION ALL SELECT 'sanidade_animais', count(*) FROM sanidade_animais WHERE especie_id IS NULL AND animal_id IS NOT NULL) q;
  INSERT INTO zz SELECT 'gatilhos religados', count(*)::text, '0' FROM pg_trigger
    WHERE NOT tgisinternal AND tgenabled = 'D' AND tgrelid::regclass::text IN ('animais', 'lotes', 'pastos', 'pesagens', 'eventos_reprodutivos', 'sanidade_animais', 'nutricao_animais', 'protocolo_animais');

  FOR r IN SELECT * FROM zz LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; END IF;
    rel := rel || CASE WHEN r.obt IS NOT DISTINCT FROM r.esp THEN 'OK    ' ELSE 'FALHA ' END || r.n || ': ' || coalesce(r.obt, 'nulo') || CASE WHEN r.obt IS DISTINCT FROM r.esp THEN ' (esperado ' || r.esp || ')' ELSE '' END || E'\n';
  END LOOP;
  RAISE EXCEPTION E'CENARIO (rollback) falhas=%\n%', falhas, rel;
END
$caso$;
