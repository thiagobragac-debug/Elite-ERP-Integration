-- Cenário de certificação da Frota. Tudo roda numa transação e termina em RAISE (rollback): nada fica no banco.
DO $cenario$
DECLARE
  v_t   uuid := '8c897dc1-8b07-479d-a3ee-29fd26c2ae7c';   -- TESTE LTDA
  v_u   uuid := 'c3380566-f418-471e-9586-45e9fcd4fd4f';
  v_faz uuid := '111aa2b8-0b0d-4c75-acab-65db3d995668';
  v_maq uuid := 'bbbbbbbb-0000-4000-8000-000000000001';
  v_lote uuid := 'bbbbbbbb-0000-4000-8000-0000000000a0';
  v_outro uuid := 'bbbbbbbb-0000-4000-8000-0000000000a1';
  a uuid := 'bbbbbbbb-0000-4000-8000-0000000000c1';
  b uuid := 'bbbbbbbb-0000-4000-8000-0000000000c2';
  c uuid := 'bbbbbbbb-0000-4000-8000-0000000000c3';
  d uuid := 'bbbbbbbb-0000-4000-8000-0000000000c4';
  v_res text := '';
  v_n int; v_perfil uuid; v_ok boolean; v_soma numeric;
  r record;
  v_pf text;
  v_matriz text := '';
  v_perm jsonb;
  v_id uuid; v_base_custo numeric; v_base_n int;
BEGIN
  -- baseline do custeio ANTES do cenário (o tenant tem animais próprios)
  UPDATE profiles SET role = 'ADMIN', tenant_id = v_t WHERE id = v_u;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT round((j->>'custo_total')::numeric,2), (j->>'animais_na_base')::int INTO v_base_custo, v_base_n FROM (SELECT get_dashboard_custeio(v_t, NULL) j) x;
  EXECUTE 'RESET ROLE';
  -- ── dados-base (como dono do banco) ──
  INSERT INTO maquinas (id, tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status, placa, patrimonio, capacidade_tanque, marca, modelo, chassi, ano)
  VALUES (v_maq, v_t, v_faz, 'ZZ Cenario', 'Trator', 'Horímetro', 100, 'active', 'ZZC-0001', 'ZZC-PAT', 100, 'ZZ', 'ZZ', 'ZZCHASSI1', 2020);
  INSERT INTO lotes (id, tenant_id, nome) VALUES (v_lote, v_t, 'ZZ Lote Rateio'), (v_outro, v_t, 'ZZ Lote Outro');
  ALTER TABLE animais DISABLE TRIGGER USER;
  INSERT INTO animais (id, tenant_id, brinco, lote_id, status, created_at) VALUES
    (a, v_t, 'ZZA', v_lote, 'ATIVO', '2026-11-01'),
    (b, v_t, 'ZZB', v_lote, 'ATIVO', '2026-11-10'),
    (c, v_t, 'ZZC', v_outro, 'ATIVO', '2026-11-01'),
    (d, v_t, 'ZZD', v_lote, 'VENDIDO', '2026-11-01');
  UPDATE animais SET baixa_data = '2026-11-20' WHERE id = d;
  ALTER TABLE animais ENABLE TRIGGER USER;
  DELETE FROM historico_movimentacao_animal WHERE animal_id IN (a,b,c,d);
  INSERT INTO historico_movimentacao_animal (tenant_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao) VALUES
    (v_t, b, NULL, v_lote, '2026-11-10 12:00-03'),     -- B entrou em 10/11
    (v_t, c, v_lote, v_outro, '2026-11-15 12:00-03');  -- C saiu em 15/11
  ALTER TABLE frota_apontamentos DISABLE TRIGGER USER;
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, lote_id, data, atividade, uso, custo_unitario) VALUES
    (v_t, v_maq, v_lote, '2026-11-05', 'ZZ', 1, 100),
    (v_t, v_maq, v_lote, '2026-11-12', 'ZZ', 1, 200),
    (v_t, v_maq, v_lote, '2026-11-18', 'ZZ', 1, 300),
    (v_t, v_maq, v_lote, '2026-10-01', 'ZZ', 1, 60);   -- data sem ninguém registrado: cai na regra das ativas
  ALTER TABLE frota_apontamentos ENABLE TRIGGER USER;

  -- ── 1. RATEIO CABEÇA-DIA ──
  FOR r IN SELECT animal_id, round(sum(custo_rateado),2) tot FROM vw_frota_maquinario_animal WHERE lote_id = v_lote GROUP BY 1 ORDER BY 1 LOOP
    v_res := v_res || ' ' || CASE r.animal_id WHEN a THEN 'A' WHEN b THEN 'B' WHEN c THEN 'C' WHEN d THEN 'D' END || '=' || r.tot;
  END LOOP;
  SELECT round(sum(custo_rateado),2) INTO v_soma FROM vw_frota_maquinario_animal WHERE lote_id = v_lote;
  v_res := 'RATEIO(esperado A=213.33 B=180 C=83.33 D=183.33 soma=660):' || v_res || ' soma=' || v_soma;

  -- ── 1b. CUSTEIO (get_dashboard_custeio, como administrador do tenant) ──
  UPDATE animais SET peso_atual = 400 WHERE id IN (a,b,c,d);
  UPDATE profiles SET role = 'ADMIN', tenant_id = v_t WHERE id = v_u;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  v_res := v_res || E'
CUSTEIO(esperado: so A e B ativos => custo_total=393.33, animais_na_base=2): ' ||
           (SELECT 'delta_custo=' || (round((j->>'custo_total')::numeric,2) - v_base_custo) || ' delta_na_base=' || ((j->>'animais_na_base')::int - v_base_n) || ' na_base=' || (j->>'animais_na_base') || ' maq_lotes=' || coalesce(j->>'custo_maquinario_lotes','null')
              FROM (SELECT get_dashboard_custeio(v_t, NULL) j) x);
  EXECUTE 'RESET ROLE';

  -- ── 2. NÃO-ADMIN (RLS real: role authenticated + claims do usuário) ──
  UPDATE profiles SET role = 'USER', tenant_id = v_t WHERE id = v_u;
  v_matriz := '';
  FOREACH v_pf IN ARRAY ARRAY['sem_perm','frota_read','frota_rw','frota_rwd'] LOOP
    v_perm := CASE v_pf WHEN 'sem_perm' THEN '{}'::jsonb
                        WHEN 'frota_read' THEN '{"frota":["read"]}'::jsonb
                        WHEN 'frota_rw' THEN '{"frota":["read","write"]}'::jsonb
                        ELSE '{"frota":["read","write","delete"]}'::jsonb END;
    INSERT INTO perfis_usuario (tenant_id, nome, permissoes) VALUES (v_t, 'ZZ '||v_pf, v_perm) RETURNING id INTO v_perfil;
    UPDATE profiles SET perfil_id = v_perfil WHERE id = v_u;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    v_matriz := v_matriz || E'\n  ' || v_pf || ':';
    -- leitura
    SELECT count(*) INTO v_n FROM maquinas WHERE id = v_maq;
    v_matriz := v_matriz || ' le_maquina=' || v_n;
    -- insert maquina
    BEGIN
      INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, status, marca, modelo, chassi, ano) VALUES (v_t, v_faz, 'ZZ NA '||v_pf, 'Trator', 'Horímetro', 'active', 'ZZ','ZZ','ZZCHNA'||v_pf, 2020);
      v_matriz := v_matriz || ' ins_maquina=OK';
    EXCEPTION WHEN OTHERS THEN v_matriz := v_matriz || ' ins_maquina=NEGADO'; END;
    -- insert apontamento
    BEGIN
      INSERT INTO frota_apontamentos (tenant_id, maquina_id, lote_id, data, atividade, uso, custo_unitario) VALUES (v_t, v_maq, v_lote, '2026-11-02', 'ZZNA', 1, 1);
      v_matriz := v_matriz || ' ins_apont=OK';
    EXCEPTION WHEN OTHERS THEN v_matriz := v_matriz || ' ins_apont=NEGADO'; END;
    -- insert abastecimento
    BEGIN
      INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_medidor) VALUES (v_t, v_faz, v_maq, '2026-11-02', 1, 101);
      v_matriz := v_matriz || ' ins_abast=OK';
    EXCEPTION WHEN OTHERS THEN v_matriz := v_matriz || ' ins_abast=NEGADO'; END;
    -- update máquina
    UPDATE maquinas SET observacoes = 'x' WHERE id = v_maq;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_matriz := v_matriz || ' upd_maquina=' || CASE WHEN v_n=1 THEN 'OK' ELSE 'NEGADO' END;
    -- delete apontamento criado acima (se existir)
    DELETE FROM frota_apontamentos WHERE atividade = 'ZZNA';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_matriz := v_matriz || ' del_apont=' || CASE WHEN v_n>=1 THEN 'OK' ELSE 'NEGADO/nada' END;
    EXECUTE 'RESET ROLE';
    DELETE FROM frota_apontamentos WHERE atividade = 'ZZNA';
  END LOOP;

  RAISE EXCEPTION E'RESULTADO_CENARIO\n%\nNAO-ADMIN:%', v_res, v_matriz;
END
$cenario$;
