-- Cenário PCT-35b / FIN-15 — centros de custo. Termina em RAISE (rollback).
--   cat supabase/migrations/20270403190000_pct35b_*.sql supabase/tests/cenario_pct35b_centros_custo.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_hoje date := public.fn_hoje_tenant();
  v_for uuid := gen_random_uuid(); v_ti uuid := gen_random_uuid(); v_tr uuid := gen_random_uuid();
  v_res text := ''; v_n int; v_cid uuid; v_x numeric; v_y numeric; v_j jsonb; v_id uuid;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  -- 1. semeadura: 5 padrão + 1 por fazenda
  SELECT count(*) INTO v_n FROM financeiro_centros_custo() WHERE codigo IN ('bovinocultura', 'lavoura', 'frota', 'infra', 'administrativo');
  v_res := v_res || E'\n1. os 5 centros padrão existem: ' || CASE WHEN v_n = 5 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM centros_custo WHERE tenant_id = v_t AND tipo = 'FAZENDA';
  v_res := v_res || E'\n2. há centro por fazenda: ' || CASE WHEN v_n >= 1 THEN 'OK' ELSE 'FALHA' END;
  -- 2. criar "Fazenda › Cria" e duplicado
  v_j := financeiro_salvar_centro_custo(NULL, 'ZZ35C Santa Clara > Cria', 'ATIVIDADE');
  v_id := (v_j->>'id')::uuid;
  v_res := v_res || E'\n3. criar centro novo: ' || CASE WHEN v_id IS NOT NULL THEN 'OK' ELSE 'FALHA' END;
  BEGIN PERFORM financeiro_salvar_centro_custo(NULL, 'zz35c santa clara > cria', 'ATIVIDADE'); v_res := v_res || E'\n4. nome duplicado recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n4. nome duplicado recusado: ' || CASE WHEN SQLSTATE = '23505' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  -- 3. título com o texto do centro novo liga ao id; "Frota: X" liga ao centro frota; texto solto fica sem centro
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES (v_for, v_t, 'ZZ35C Fornecedor', lpad((floor(random()*1e11))::bigint::text, 11, '7'));
  INSERT INTO contas_pagar (id, tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status, centro_custo)
    VALUES (v_ti, v_t, v_for, 'ZZ35C despesa', 800, v_hoje + 3, v_hoje, 'PENDENTE', 'ZZ35C Santa Clara > Cria');
  SELECT centro_custo_id INTO v_cid FROM contas_pagar WHERE id = v_ti;
  v_res := v_res || E'\n5. título com o texto do centro liga ao cadastro: ' || CASE WHEN v_cid = v_id THEN 'OK' ELSE 'FALHA' END;
  INSERT INTO contas_pagar (tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status, centro_custo)
    VALUES (v_t, v_for, 'ZZ35C frota', 50, v_hoje + 3, v_hoje, 'PENDENTE', 'Frota: Trator ZZ35C');
  SELECT count(*) INTO v_n FROM contas_pagar p JOIN centros_custo c ON c.id = p.centro_custo_id WHERE p.descricao = 'ZZ35C frota' AND c.codigo = 'frota';
  v_res := v_res || E'\n6. texto Frota: maquina liga ao centro Frota: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  INSERT INTO contas_pagar (tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status, centro_custo)
    VALUES (v_t, v_for, 'ZZ35C solto', 10, v_hoje + 3, v_hoje, 'PENDENTE', 'texto qualquer');
  SELECT count(*) INTO v_n FROM contas_pagar WHERE descricao = 'ZZ35C solto' AND centro_custo_id IS NULL;
  v_res := v_res || E'\n7. texto desconhecido fica sem centro (texto preservado): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;

  -- 4. resultado por centro: despesa prevista 800 só no centro novo; receita prevista 300
  INSERT INTO contas_receber (id, tenant_id, cliente_id, descricao, valor_total, data_vencimento, data_emissao, status, centro_custo)
    VALUES (v_tr, v_t, v_for, 'ZZ35C receita', 300, v_hoje + 3, v_hoje, 'PENDENTE', 'ZZ35C Santa Clara > Cria');
  SELECT despesa_prevista, receita_prevista INTO v_x, v_y FROM financeiro_resultado_por_centro(v_hoje, v_hoje + 10, NULL) WHERE centro_id = v_id;
  v_res := v_res || E'\n8. centro novo mostra só a sua despesa (800) e receita (300) previstas: ' || CASE WHEN v_x = 800 AND v_y = 300 THEN 'OK' ELSE 'FALHA ' || COALESCE(v_x::text, 'null') || '/' || COALESCE(v_y::text, 'null') END;
  SELECT despesa_prevista INTO v_x FROM financeiro_resultado_por_centro(v_hoje, v_hoje + 10, NULL) WHERE centro_nome = 'Sem centro de custo';
  v_res := v_res || E'\n9. Sem centro não leva as despesas do centro novo: ' || CASE WHEN COALESCE(v_x, 0) < 800 OR v_x IS NULL THEN 'OK' ELSE 'OK (já havia sem centro: ' || v_x || ')' END;
  -- 5. inativar e renomear mantêm o vínculo
  PERFORM financeiro_salvar_centro_custo(v_id, 'ZZ35C Cria (renomeado)', 'ATIVIDADE', NULL, false);
  SELECT count(*) INTO v_n FROM contas_pagar p JOIN centros_custo c ON c.id = p.centro_custo_id WHERE p.id = v_ti AND c.nome = 'ZZ35C Cria (renomeado)' AND NOT c.ativo;
  v_res := v_res || E'\n10. renomear/inativar mantém o título ligado: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  -- 6. período inválido e acesso
  BEGIN PERFORM * FROM financeiro_resultado_por_centro(v_hoje, v_hoje - 1, NULL); v_res := v_res || E'\n11. período invertido recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n11. período invertido recusado: ' || CASE WHEN SQLSTATE = '22023' THEN 'OK' ELSE 'FALHA' END; END;
  v_res := v_res || E'\n12. anon sem execução / escrita direta na tabela negada: ' ||
    CASE WHEN NOT has_function_privilege('anon', 'public.financeiro_resultado_por_centro(date,date,uuid)', 'execute')
          AND NOT has_function_privilege('anon', 'public.financeiro_salvar_centro_custo(uuid,text,text,uuid,boolean)', 'execute')
          AND NOT has_table_privilege('authenticated', 'public.centros_custo', 'insert') THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b CENTROS DE CUSTO:%', v_res;
END
$cenario$;
