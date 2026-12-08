-- Cenário de validação do calendário sanitário configurável.
-- Roda numa transação e termina em RAISE (rollback): nada fica no banco.
-- A mensagem SENTINELA lista cada cenário com OK/FALHA.
-- Rodar: npx supabase db query --linked -f supabase/tests/cenario_calendario_sanitario.sql
DO $cenario$
DECLARE
  v_t   uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';   -- tenant de teste (Elite Agro)
  v_u   uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_faz uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_lote uuid := 'cccccccc-0000-4000-8000-0000000000a0';
  an uuid[] := ARRAY[
    'cccccccc-0000-4000-8000-0000000000c1','cccccccc-0000-4000-8000-0000000000c2','cccccccc-0000-4000-8000-0000000000c3',
    'cccccccc-0000-4000-8000-0000000000c4','cccccccc-0000-4000-8000-0000000000c5','cccccccc-0000-4000-8000-0000000000c6',
    'cccccccc-0000-4000-8000-0000000000c7','cccccccc-0000-4000-8000-0000000000c8','cccccccc-0000-4000-8000-0000000000c9']::uuid[];
  i_bru uuid := 'cccccccc-0000-4000-8000-0000000000e1';
  i_clo uuid := 'cccccccc-0000-4000-8000-0000000000e2';
  i_ina uuid := 'cccccccc-0000-4000-8000-0000000000e3';
  i_ver uuid := 'cccccccc-0000-4000-8000-0000000000e4';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_res text := ''; v_n int; v_s text;
BEGIN
  -- c1 F 5m sem registro | c2 F 5m com brucelose | c3 M 5m | c4 24m clostridiose há 200d | c5 há 160d | c6 há 100d
  -- c7 sem nascimento | c8 VENDIDO | c9 24m, só aplicação em LOTE de clostridiose há 200d
  INSERT INTO lotes (id, tenant_id, fazenda_id, nome) VALUES (v_lote, v_t, v_faz, 'ZZ CAL LOTE');
  INSERT INTO animais (id, tenant_id, fazenda_id, brinco, sexo, data_nascimento, status, lote_id) VALUES
    (an[1], v_t, v_faz, 'ZZCAL1', 'F', v_hoje - interval '5 months', 'ATIVO', NULL),
    (an[2], v_t, v_faz, 'ZZCAL2', 'F', v_hoje - interval '5 months', 'ATIVO', NULL),
    (an[3], v_t, v_faz, 'ZZCAL3', 'M', v_hoje - interval '5 months', 'ATIVO', NULL),
    (an[4], v_t, v_faz, 'ZZCAL4', 'M', v_hoje - interval '24 months', 'ATIVO', NULL),
    (an[5], v_t, v_faz, 'ZZCAL5', 'M', v_hoje - interval '24 months', 'ATIVO', NULL),
    (an[6], v_t, v_faz, 'ZZCAL6', 'M', v_hoje - interval '24 months', 'ATIVO', NULL),
    (an[7], v_t, v_faz, 'ZZCAL7', 'F', NULL, 'ATIVO', NULL),
    (an[8], v_t, v_faz, 'ZZCAL8', 'F', v_hoje - interval '5 months', 'VENDIDO', NULL),
    (an[9], v_t, v_faz, 'ZZCAL9', 'M', v_hoje - interval '24 months', 'ATIVO', v_lote);
  INSERT INTO calendario_sanitario (id, tenant_id, nome, titulo_busca, sexo, idade_min_meses, idade_max_meses, intervalo_dias, obrigatoria) VALUES
    (i_bru, v_t, 'ZZ Brucelose', 'zzbrucelose', 'F', 3, 8, NULL, true),
    (i_clo, v_t, 'ZZ Clostridiose', 'zzclostrid', NULL, 0, NULL, 180, false),
    (i_ver, v_t, 'ZZ Vermifugo sem faixa', 'zzverm', NULL, 0, NULL, 90, false);
  INSERT INTO calendario_sanitario (id, tenant_id, nome, titulo_busca, intervalo_dias, ativo) VALUES (i_ina, v_t, 'ZZ Inativo', 'zzinativo', 30, false);
  INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, titulo, status, data_manejo) VALUES
    (v_t, v_faz, an[2], 'ZZBRUCELOSE B19', 'REALIZADO', v_hoje - 10),
    (v_t, v_faz, an[4], 'ZZClostridiose', 'REALIZADO', v_hoje - 200),
    (v_t, v_faz, an[5], 'ZZClostridiose', 'REALIZADO', v_hoje - 160),
    (v_t, v_faz, an[6], 'ZZClostridiose', 'REALIZADO', v_hoje - 100),
    (v_t, v_faz, an[1], 'ZZBRUCELOSE pendente', 'PENDENTE', v_hoje + 5);
  INSERT INTO sanidade (tenant_id, fazenda_id, lote_id, titulo, status, data_manejo) VALUES
    (v_t, v_faz, v_lote, 'ZZClostridiose em lote', 'REALIZADO', v_hoje - 200);

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';

  SELECT situacao INTO v_s FROM sanidade_calendario_pendencias(30) WHERE animal_id = an[1] AND item_id = i_bru;
  v_res := v_res || E'\nC1 femea 5m sem registro (PENDENTE nao conta): ' || CASE WHEN v_s = 'NUNCA' THEN 'OK' ELSE 'FALHA ('||coalesce(v_s,'ausente')||')' END;

  SELECT count(*) INTO v_n FROM sanidade_calendario_pendencias(30) WHERE animal_id = an[2] AND item_id = i_bru;
  v_res := v_res || E'\nC2 femea vacinada (dose unica): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;

  SELECT count(*) INTO v_n FROM sanidade_calendario_pendencias(30) WHERE animal_id = an[3] AND item_id = i_bru;
  v_res := v_res || E'\nC3 macho fora do item de femea: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;

  SELECT situacao INTO v_s FROM sanidade_calendario_pendencias(30) WHERE animal_id = an[4] AND item_id = i_clo;
  v_res := v_res || E'\nC4 200d com intervalo 180: ' || CASE WHEN v_s = 'VENCIDA' THEN 'OK' ELSE 'FALHA ('||coalesce(v_s,'ausente')||')' END;

  SELECT situacao INTO v_s FROM sanidade_calendario_pendencias(30) WHERE animal_id = an[5] AND item_id = i_clo;
  SELECT count(*) INTO v_n FROM sanidade_calendario_pendencias(10) WHERE animal_id = an[5] AND item_id = i_clo;
  v_res := v_res || E'\nC5 160d (aviso 30 = A_VENCER; aviso 10 = some): ' || CASE WHEN v_s = 'A_VENCER' AND v_n = 0 THEN 'OK' ELSE 'FALHA ('||coalesce(v_s,'ausente')||','||v_n||')' END;

  SELECT count(*) INTO v_n FROM sanidade_calendario_pendencias(30) WHERE animal_id = an[6] AND item_id = i_clo;
  v_res := v_res || E'\nC6 100d em dia: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;

  SELECT count(*) INTO v_n FROM sanidade_calendario_pendencias(30) WHERE animal_id = an[7] AND item_id = i_bru;
  SELECT situacao INTO v_s FROM sanidade_calendario_pendencias(30) WHERE animal_id = an[7] AND item_id = i_ver;
  v_res := v_res || E'\nC7 sem nascimento (item com faixa nao entra; sem faixa entra): ' || CASE WHEN v_n = 0 AND v_s = 'NUNCA' THEN 'OK' ELSE 'FALHA' END;

  SELECT count(*) INTO v_n FROM sanidade_calendario_pendencias(30) WHERE animal_id = an[8];
  v_res := v_res || E'\nC8 animal vendido ignorado: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;

  SELECT situacao INTO v_s FROM sanidade_calendario_pendencias(30) WHERE animal_id = an[9] AND item_id = i_clo;
  v_res := v_res || E'\nC9 aplicacao em lote conta para o animal: ' || CASE WHEN v_s = 'VENCIDA' THEN 'OK' ELSE 'FALHA ('||coalesce(v_s,'ausente')||')' END;

  SELECT count(*) INTO v_n FROM sanidade_calendario_pendencias(30) WHERE item_id = i_ina;
  v_res := v_res || E'\nC10 item inativo: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;

  BEGIN
    INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca, intervalo_dias) VALUES (v_t, 'ZZ x', 'zzx', 0);
    v_res := v_res || E'\nC11a intervalo 0 recusado: FALHA';
  EXCEPTION WHEN check_violation THEN v_res := v_res || E'\nC11a intervalo 0 recusado: OK'; END;
  BEGIN
    INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca) VALUES (v_t, ' zz brucelose ', 'zzy');
    v_res := v_res || E'\nC11b nome duplicado recusado: FALHA';
  EXCEPTION WHEN unique_violation THEN v_res := v_res || E'\nC11b nome duplicado recusado: OK'; END;
  BEGIN
    INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca, sexo) VALUES (v_t, 'ZZ sexo', 'zzs', 'X');
    v_res := v_res || E'\nC11c sexo invalido recusado: FALHA';
  EXCEPTION WHEN check_violation THEN v_res := v_res || E'\nC11c sexo invalido recusado: OK'; END;

  EXECUTE 'RESET ROLE';
  RAISE EXCEPTION 'SENTINELA%', v_res;
END $cenario$;
