-- Cenário PCT-33l: ficha do ciclo do confinamento (CONF-08). Rodar DEPOIS da migration 20270407130000 + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_l uuid; v_c uuid; v_a1 uuid; v_a2 uuid; r jsonb; v_tipos text;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ33L Lote') RETURNING id INTO v_l;
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, capacidade_animais, dof_alvo, data_inicio, lote_id, status, cabecas_entrada)
    VALUES (v_t, v_f, 'ZZ33L Curral', 10, 100, v_hoje - 10, v_l, 'active', 2) RETURNING id INTO v_c;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, lote_id, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ33L-1', 'ATIVO', v_l, 400, v_hoje - 10) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, lote_id, peso_atual, data_entrada, baixa_data, baixa_tipo, baixa_causa) VALUES (v_t, v_f, 'ZZ33L-2', 'MORTO', v_l, 380, v_hoje - 10, v_hoje - 2, 'MORTE', 'Timpanismo') RETURNING id INTO v_a2;
  INSERT INTO tratos (tenant_id, fazenda_id, lote_id, data, numero_trato, tratos_no_dia, fornecido_kg, valor_total, cabecas) VALUES
    (v_t, v_f, v_l, v_hoje - 5, 1, 2, 100, 50, 2), (v_t, v_f, v_l, v_hoje - 4, 1, 2, 100, 50, 2), (v_t, v_f, v_l, v_hoje - 3, 1, 2, 100, 50, 2);
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (v_t, v_f, v_a1, 410, v_hoje - 1);
  r := get_confinamento_ficha(v_c);
  SELECT string_agg(e->>'tipo', ',' ORDER BY e->>'data', e->>'ordem') INTO v_tipos FROM jsonb_array_elements(r->'eventos') e;
  PERFORM zz04_log('3 tratos, 1 pesagem e 1 morte aparecem (5 eventos)', jsonb_array_length(r->'eventos') = 5, v_tipos);
  PERFORM zz04_log('custo de alimentação = soma dos tratos (150,00)', (r->>'custo_alimentacao')::numeric = 150 AND (r->>'tratos')::int = 3, r->>'custo_alimentacao');
  PERFORM zz04_log('dias do ciclo = 10', (r->>'dias')::int = 10, r->>'dias');
  PERFORM zz04_log('anon sem EXECUTE', NOT has_function_privilege('anon', 'public.get_confinamento_ficha(uuid)', 'execute'), '');
  BEGIN
    PERFORM get_confinamento_ficha(gen_random_uuid());
    PERFORM zz04_log('curral inexistente recusa', false, 'aceitou');
  EXCEPTION WHEN OTHERS THEN PERFORM zz04_log('curral inexistente recusa', SQLERRM ILIKE '%não encontrado%', SQLERRM);
  END;
END $c$;
SELECT public.zz04_fim();
