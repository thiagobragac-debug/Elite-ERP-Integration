-- PCT-31 — cenário de ensaio da RPC rebanho_indicadores (REB-42). Rodar DENTRO de BEGIN ... ROLLBACK, depois da
-- migration 20270323170000. Cria uma fazenda própria (ZZ31I) no tenant Elite Agro, com dados de conta conhecida, e
-- devolve uma linha por verificação.
-- Ensaio antes de aplicar (tudo vira rollback pelo erro final):
--   (echo 'BEGIN;'; cat supabase/migrations/20270323170000_pct31_indicadores_do_rebanho.sql supabase/tests/cenario_pct31_indicadores.sql;
--    echo "DO \$\$ BEGIN RAISE EXCEPTION 'RESULTADO: %', (SELECT string_agg(CASE WHEN ok THEN 'OK' ELSE 'FALHA' END || ' ' || teste || ' | ' || coalesce(detalhe,''), E'\n' ORDER BY n) FROM _r); END \$\$;") > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicar: (echo 'BEGIN;'; cat cenario_pct31_indicadores.sql; echo 'ROLLBACK;') > t.sql
--
-- Conta manual (período 01/01/2026 a 30/06/2026, 181 dias; pastos 10 ha + 20 ha = 30 ha):
--   saldo inicial 4 (A1 M, A2 F, A3 M, A4 F)   entradas 4 (A5 nasc., A6 compra, A7, A8)
--   mortes 2 (A4 "Timpanismo", A8 sem causa)   vendas 1 (A3)   abates 1 (A7)   saldo final 4 (A1, A2, A5, A6)
--   mortalidade = 2 / 8 = 25%      desfrute = 2 / ((4 + 4) / 2) = 50%
--   estoque: M 0-12 = 2 (A1 com 12 meses e 29 dias, A5), M 13-24 = 1 (A6), F 25-36 = 1 (A2)
--   UA no fim de cada mês (kg / 450): 1350, 1270, 1380, 1710, 1150, 1150 -> média 1335 kg = 2,967 UA = 0,0989 UA/ha
--   pesos: final 1150 (A1 pela pesagem de 10/06) + saídas 1270 - inicial 1060 (A1 pela pesagem de 15/12) - entradas 835 = 525 kg
--   arrobas = 525 x rendimento / 15 (52% => 18,2 @)
--   venda/abate: idade média = ((15/03/2026 - 01/01/2025) + (20/05/2026 - 01/01/2023)) / 2 / 30,4375 ; peso médio (450 + 560) / 2 = 505
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  NF uuid; a1 uuid; j jsonb; hj jsonb; rend numeric; esp numeric; ganho numeric; idade numeric; st jsonb; n numeric;
  cats jsonb; v_ok boolean;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);

  INSERT INTO fazendas (tenant_id, nome) VALUES (T, 'ZZ31I fazenda') RETURNING id INTO NF;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, NF, 'ZZ31I PA', 10, 2, 'grazing');
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, NF, 'ZZ31I PB', 20, 2, 'resting');

  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, peso_inicial, data_nascimento, data_entrada, origem)
    VALUES (T, NF, 'ZZ31I-1', 'M', 'ATIVO', 300, 40, '2025-06-01', '2025-06-01', 'Nascimento') RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, peso_inicial, data_nascimento, data_entrada, origem)
    VALUES (T, NF, 'ZZ31I-2', 'F', 'ATIVO', 400, 350, '2024-01-01', '2025-01-01', 'Compra');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, peso_inicial, data_nascimento, data_entrada, origem, baixa_tipo, baixa_data, baixa_peso_kg)
    VALUES (T, NF, 'ZZ31I-3', 'M', 'VENDIDO', 450, 300, '2025-01-01', '2025-02-01', 'Compra', 'VENDA', '2026-03-15', 450);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, peso_inicial, data_nascimento, data_entrada, origem, baixa_tipo, baixa_data, baixa_peso_kg, baixa_causa)
    VALUES (T, NF, 'ZZ31I-4', 'F', 'MORTO', 200, 150, '2025-03-01', '2025-03-01', 'Nascimento', 'MORTE', '2026-02-10', 200, 'Timpanismo');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, peso_inicial, data_nascimento, data_entrada, origem)
    VALUES (T, NF, 'ZZ31I-5', 'M', 'ATIVO', 120, 35, '2026-02-01', '2026-02-01', 'Nascimento');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, peso_inicial, data_nascimento, data_entrada, origem)
    VALUES (T, NF, 'ZZ31I-6', 'M', 'ATIVO', 330, 250, '2025-04-01', '2026-04-01', 'Compra');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, peso_inicial, data_nascimento, data_entrada, origem, baixa_tipo, baixa_data, baixa_peso_kg)
    VALUES (T, NF, 'ZZ31I-7', 'M', 'ABATIDO', 560, 500, '2023-01-01', '2026-03-01', 'Compra', 'ABATE', '2026-05-20', 560);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, peso_inicial, data_nascimento, data_entrada, origem, baixa_tipo, baixa_data, baixa_peso_kg)
    VALUES (T, NF, 'ZZ31I-8', 'F', 'MORTO', 60, 50, '2025-12-01', '2026-01-10', 'Compra', 'MORTE', '2026-01-20', 60);

  -- duas pesagens do A1 (o gatilho pode mexer em peso_atual: restaura depois)
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, NF, a1, 260, '2025-12-15');
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, NF, a1, 300, '2026-06-10');
  UPDATE animais SET peso_atual = 300 WHERE id = a1;

  SELECT (coalesce(nullif(f.configuracoes->'pecuaria'->>'rendimentoCarcaca', '')::numeric, 52)) INTO rend
    FROM fazendas f WHERE f.tenant_id = T ORDER BY f.created_at, f.id LIMIT 1;
  IF rend NOT BETWEEN 40 AND 65 THEN rend := 52; END IF;

  j := public.rebanho_indicadores(NF, '2026-01-01', '2026-06-30');

  -- 1. estoque por era x sexo
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->'estoque'->>'total')::int = 4, 'Estoque: total 4 cabeças no fim do período', j->'estoque'->>'total');
  INSERT INTO _r(ok,teste,detalhe) VALUES (
    (SELECT count(*) = 3 AND
            bool_and(CASE WHEN l->>'sexo' = 'M' AND l->>'era' = '13-24' THEN (l->>'cabecas')::int = 1
                          WHEN l->>'sexo' = 'F' AND l->>'era' = '25-36' THEN (l->>'cabecas')::int = 1
                          WHEN l->>'sexo' = 'M' AND l->>'era' = '0-12'  THEN (l->>'cabecas')::int = 2
                          ELSE false END)
       FROM jsonb_array_elements(j->'estoque'->'linhas') l),
    'Estoque: M 0-12 = 2 (A1, A5), M 13-24 = 1 (A6), F 25-36 = 1 (A2)', (j->'estoque'->'linhas')::text);

  -- 2. mortalidade
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->'mortalidade'->>'mortes')::int = 2 AND (j->'mortalidade'->>'base')::int = 8
    AND (j->'mortalidade'->>'taxa_pct')::numeric = 25, 'Mortalidade: 2 / (4 + 4) = 25%', (j->'mortalidade')::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (
    (SELECT count(*) = 2 AND bool_and(CASE WHEN c->>'causa' IN ('Timpanismo', 'Não informada') THEN (c->>'cabecas')::int = 1 ELSE false END)
       FROM jsonb_array_elements(j->'mortalidade'->'por_causa') c),
    'Mortalidade por causa: Timpanismo 1 e Não informada 1', (j->'mortalidade'->'por_causa')::text);
  cats := j->'mortalidade'->'por_categoria';
  INSERT INTO _r(ok,teste,detalhe) VALUES (
    (SELECT coalesce(sum((c->>'mortes')::int), 0) = 2 FROM jsonb_array_elements(cats) c)
    AND EXISTS (SELECT 1 FROM jsonb_array_elements(cats) c WHERE c->>'sexo' = 'F' AND c->>'era' = '0-12' AND (c->>'mortes')::int = 2 AND (c->>'base')::int = 2 AND (c->>'taxa_pct')::numeric = 100),
    'Mortalidade por categoria: F 0-12 (A4 e A8) = 2 mortes sobre base 2 (A4 no saldo inicial, A8 entrada) = 100%', cats::text);

  -- 3. desfrute
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->'desfrute'->>'rebanho_medio')::numeric = 4 AND (j->'desfrute'->>'taxa_pct')::numeric = 50,
    'Desfrute: (1 venda + 1 abate) / rebanho médio 4 = 50%', (j->'desfrute')::text);

  -- 4. lotação
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->'lotacao'->>'area_ha')::numeric = 30 AND abs((j->'lotacao'->>'ua_media')::numeric - 1335/450.0) < 0.001
    AND abs((j->'lotacao'->>'ua_por_ha')::numeric - 1335/450.0/30) < 0.0001,
    'Lotação: média 1335 kg = 2,967 UA em 30 ha = 0,0989 UA/ha', (j->'lotacao')::text);

  -- 5. arrobas
  esp := 525 * rend / 100 / 15;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->'arrobas'->>'ganho_kg')::numeric = 525
    AND (j->'arrobas'->>'peso_final_kg')::numeric = 1150 AND (j->'arrobas'->>'peso_saidas_kg')::numeric = 1270
    AND (j->'arrobas'->>'peso_inicial_kg')::numeric = 1060 AND (j->'arrobas'->>'peso_entradas_kg')::numeric = 835,
    'Arrobas: pesos (final 1150, saídas 1270, inicial 1060, entradas 835) e ganho 525 kg', (j->'arrobas')::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (abs((j->'arrobas'->>'total')::numeric - esp) < 0.01
    AND abs((j->'arrobas'->>'por_ha')::numeric - esp / 30) < 0.001
    AND abs((j->'arrobas'->>'por_ha_ano')::numeric - esp / 30 * 365 / 181) < 0.001,
    'Arrobas: 525 x rendimento (' || rend || '%) / 15 = ' || round(esp, 2) || ' @; por ha e por ha/ano', (j->'arrobas')::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'rendimento_carcaca_pct')::numeric = rend, 'Rendimento usado = configuração da fazenda (ou 52)', j->>'rendimento_carcaca_pct');

  -- 6. idade e peso médios dos saídos por venda/abate
  idade := (('2026-03-15'::date - '2025-01-01'::date) + ('2026-05-20'::date - '2023-01-01'::date)) / 2.0 / 30.4375;
  st := j->'saidas_comerciais';
  INSERT INTO _r(ok,teste,detalhe) VALUES ((st->>'cabecas')::int = 2 AND abs((st->>'idade_media_meses')::numeric - idade) < 0.06
    AND (st->>'peso_medio_kg')::numeric = 505, 'Venda/abate: 2 cabeças, idade média ' || round(idade, 1) || ' meses, peso médio 505 kg', st::text);

  -- Soma do estoque = "Total Rebanho" da tela de Animais (get_animal_stats.total_live), hoje, na fazenda de teste e na real
  hj := public.rebanho_indicadores(NF, '2026-01-01', h);
  n := (public.get_animal_stats(T, NF)->>'total_live')::numeric;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((hj->'estoque'->>'total')::numeric = n AND (SELECT sum((l->>'cabecas')::int) FROM jsonb_array_elements(hj->'estoque'->'linhas') l) = n,
    'Estoque por era soma o Total Rebanho (fazenda de teste, hoje)', (hj->'estoque'->>'total') || ' x ' || n);
  hj := public.rebanho_indicadores(F, h - 30, h);
  n := (public.get_animal_stats(T, F)->>'total_live')::numeric;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((hj->'estoque'->>'total')::numeric = n AND (SELECT coalesce(sum((l->>'cabecas')::int), 0) FROM jsonb_array_elements(hj->'estoque'->'linhas') l) = n,
    'Estoque por era soma o Total Rebanho (fazenda real do tenant, hoje)', (hj->'estoque'->>'total') || ' x ' || n);

  -- Período sem animais: taxas nulas, nunca zero falso
  hj := public.rebanho_indicadores(NF, '2020-01-01', '2020-01-31');
  INSERT INTO _r(ok,teste,detalhe) VALUES (hj->'mortalidade'->'taxa_pct' = 'null'::jsonb AND hj->'desfrute'->'taxa_pct' = 'null'::jsonb
    AND (hj->'estoque'->>'total')::int = 0, 'Período vazio: taxas nulas e estoque 0', left(hj::text, 160));

  -- Guardas
  BEGIN
    PERFORM public.rebanho_indicadores(NF, '2026-06-30', '2026-01-01');
    INSERT INTO _r(ok,teste) VALUES (false, 'Período invertido deve ser recusado');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM ILIKE '%Período inválido%', 'Período invertido recusado', left(SQLERRM, 120));
  END;
  INSERT INTO _r(ok,teste) VALUES (NOT has_function_privilege('anon', 'public.rebanho_indicadores(uuid, date, date)', 'EXECUTE'), 'rebanho_indicadores sem EXECUTE para anon');
  INSERT INTO _r(ok,teste) VALUES (has_function_privilege('authenticated', 'public.rebanho_indicadores(uuid, date, date)', 'EXECUTE'), 'rebanho_indicadores com EXECUTE para authenticated');
  INSERT INTO _r(ok,teste) VALUES ((SELECT prosecdef AND prosrc LIKE '%fn_pode_ler_modulo_ou_tela(''bovinocultura'')%' AND prosrc LIKE '%pct05-fazenda%' AND prosrc LIKE '%get_tenant_efetivo%'
                                      FROM pg_proc WHERE proname = 'rebanho_indicadores'), 'Guardas: permissão de leitura, tenant efetivo e fazenda efetiva presentes');
END $t$;
