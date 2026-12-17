-- Cenário PCT-33m: entrada atômica no confinamento (CONF-06). Rodar DEPOIS da migration 20270407160000 + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_l uuid; v_p uuid; r jsonb; n int; i int;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ33M Lote') RETURNING id INTO v_l;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, status) VALUES (v_t, v_f, 'ZZ33M Pasto', 10, 'grazing') RETURNING id INTO v_p;
  FOR i IN 1..3 LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, status, lote_id, pasto_id, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33M-' || i, 'ATIVO', v_l, v_p, 400, v_hoje - 9);
  END LOOP;

  BEGIN
    PERFORM iniciar_ciclo_confinamento(v_t, jsonb_build_object('fazenda_id', v_f, 'nome_curral', 'ZZ33M Curral', 'lote_id', v_l, 'capacidade_animais', 10, 'dof_alvo', 100, 'data_inicio', v_hoje::text, 'pasto', 'x'), true);
    SELECT count(*) INTO n FROM confinamento WHERE nome_curral = 'ZZ33M Curral';
    PERFORM zz04_log('caminho feliz grava o ciclo', n = 1, n::text);
  END;
  SELECT count(*) INTO n FROM animais WHERE lote_id = v_l AND pasto_id IS NOT NULL;
  PERFORM zz04_log('animais saem do pasto', n = 0, n::text);
  SELECT count(*) INTO n FROM pasto_movimentacoes WHERE pasto_origem_id = v_p AND pasto_destino_id IS NULL AND motivo = 'Entrada em confinamento' AND data_saida = v_hoje;
  PERFORM zz04_log('cada animal ganha a movimentação de saída do pasto', n = 3, n::text);

  BEGIN
    PERFORM iniciar_ciclo_confinamento(v_t, jsonb_build_object('fazenda_id', v_f, 'nome_curral', 'zz33m curral', 'dof_alvo', 100), false);
    PERFORM zz04_log('nome duplicado recusado', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('nome duplicado recusado', SQLERRM ILIKE '%já existe um curral%', SQLERRM);
  END;
  BEGIN
    PERFORM iniciar_ciclo_confinamento(v_t, jsonb_build_object('fazenda_id', v_f, 'nome_curral', 'ZZ33M Outro', 'lote_id', v_l, 'dof_alvo', 100), false);
    PERFORM zz04_log('lote já confinado recusado', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('lote já confinado recusado', SQLERRM ILIKE '%já está confinado%', SQLERRM);
  END;
  -- falha no meio: lote de outro cliente => nada gravado
  SELECT count(*) INTO n FROM confinamento WHERE nome_curral = 'ZZ33M Falha';
  BEGIN
    PERFORM iniciar_ciclo_confinamento(v_t, jsonb_build_object('fazenda_id', v_f, 'nome_curral', 'ZZ33M Falha', 'lote_id', gen_random_uuid(), 'dof_alvo', 100), true);
  EXCEPTION WHEN OTHERS THEN NULL;
  END;
  PERFORM zz04_log('erro não deixa curral pela metade', (SELECT count(*) FROM confinamento WHERE nome_curral = 'ZZ33M Falha') = n, '');
  PERFORM zz04_log('anon sem EXECUTE', NOT has_function_privilege('anon', 'public.iniciar_ciclo_confinamento(uuid,jsonb,boolean)', 'execute'), '');
END $c$;
SELECT public.zz04_fim();
