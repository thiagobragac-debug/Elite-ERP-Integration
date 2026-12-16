-- Cenário PCT-35b — VEN-05 (valor fixado), VEN-11 (exclusão/encerramento/conclusão automática), VEN-08 (CPF/CNPJ único), FIN-19 (ativa).
-- Termina em RAISE (rollback). Rodar concatenado à migration enquanto não aplicada:
--   cat supabase/migrations/20270403100000_pct35b_*.sql supabase/tests/cenario_pct35b_contratos.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := public.fn_hoje_tenant();
  v_k uuid; v_k2 uuid; v_k3 uuid; v_res text := ''; v_n numeric; v_s text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);

  -- 1. VEN-05: contrato a fixar (valor 0) de 200 @; fixar 100 @ a 300 => valor fixado 30000; cronograma aceita até 30000
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco)
    VALUES (v_t, v_f, 'ZZ35B-A', 'Venda de Gado (Futuro)', v_hoje, v_hoje + 60, 0, 'Boi gordo', 200, '@', 0, 'to_fix') RETURNING id INTO v_k;
  INSERT INTO contratos_fixacoes (tenant_id, contrato_id, data_fixacao, quantidade, preco_unitario) VALUES (v_t, v_k, v_hoje, 100, 300);
  SELECT valor_fixado INTO v_n FROM contratos WHERE id = v_k;
  v_res := v_res || E'\n1. fixar 100 @ a R$ 300 => valor_fixado 30000: ' || CASE WHEN v_n = 30000 THEN 'OK' ELSE 'FALHA ' || v_n END;
  INSERT INTO contratos_cronograma (tenant_id, contrato_id, data_prevista, valor) VALUES (v_t, v_k, v_hoje + 30, 30000);
  v_res := v_res || E'\n2. cronograma de 30000 aceito: OK';
  BEGIN INSERT INTO contratos_cronograma (tenant_id, contrato_id, data_prevista, valor) VALUES (v_t, v_k, v_hoje + 40, 1);
    v_res := v_res || E'\n3. cronograma acima de 30000 recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n3. cronograma acima de 30000 recusado: ' || CASE WHEN SQLERRM LIKE 'O cronograma passa%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  DELETE FROM contratos_fixacoes WHERE contrato_id = v_k;
  SELECT valor_fixado INTO v_n FROM contratos WHERE id = v_k;
  v_res := v_res || E'\n3b. apagar a fixação zera o valor fixado: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- 2. VEN-11: contrato com fixação não exclui; sem vínculos exclui
  INSERT INTO contratos_fixacoes (tenant_id, contrato_id, data_fixacao, quantidade, preco_unitario) VALUES (v_t, v_k, v_hoje, 10, 300);
  BEGIN DELETE FROM contratos WHERE id = v_k;
    v_res := v_res || E'\n4. excluir contrato com fixação recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n4. excluir contrato com fixação recusado: ' || CASE WHEN SQLERRM LIKE 'Este contrato não pode ser excluído%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario)
    VALUES (v_t, v_f, 'ZZ35B-B', 'Venda de Gado (Futuro)', v_hoje, v_hoje + 60, 1000, 'Boi gordo', 10, '@', 100) RETURNING id INTO v_k2;
  DELETE FROM contratos WHERE id = v_k2;
  SELECT count(*) INTO v_n FROM contratos WHERE id = v_k2;
  v_res := v_res || E'\n5. contrato sem vínculos exclui: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;

  -- 3. encerrar_contrato: exige motivo; encerra; não encerra duas vezes
  BEGIN PERFORM encerrar_contrato(v_k, 'canceled', 'ab');
    v_res := v_res || E'\n6. encerrar sem motivo recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n6. encerrar sem motivo recusado: ' || CASE WHEN SQLERRM LIKE 'Informe o motivo%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;
  PERFORM encerrar_contrato(v_k, 'canceled', 'Distrato combinado com o comprador');
  SELECT status INTO v_s FROM contratos WHERE id = v_k;
  v_res := v_res || E'\n7. encerrar com motivo => canceled: ' || CASE WHEN v_s = 'canceled' THEN 'OK' ELSE 'FALHA ' || v_s END;
  BEGIN PERFORM encerrar_contrato(v_k, 'completed', 'Segunda tentativa qualquer');
    v_res := v_res || E'\n8. encerrar de novo recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\n8. encerrar de novo recusado: ' || CASE WHEN SQLERRM LIKE 'O contrato já está encerrado%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  -- 4. conclusão automática (tolerância 5%) e retorno quando o volume cai
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario, tolerancia_pct)
    VALUES (v_t, v_f, 'ZZ35B-C', 'Venda de Gado (Futuro)', v_hoje, v_hoje + 60, 30000, 'Boi gordo', 100, '@', 300, 5) RETURNING id INTO v_k3;
  UPDATE contratos SET volume_entregue = 90 WHERE id = v_k3;
  SELECT status INTO v_s FROM contratos WHERE id = v_k3;
  v_res := v_res || E'\n9. 90 de 100 @ (tolerância 5%) segue vigente: ' || CASE WHEN v_s = 'active' THEN 'OK' ELSE 'FALHA ' || v_s END;
  UPDATE contratos SET volume_entregue = 96 WHERE id = v_k3;
  SELECT status INTO v_s FROM contratos WHERE id = v_k3;
  v_res := v_res || E'\n10. 96 de 100 @ conclui sozinho: ' || CASE WHEN v_s = 'completed' THEN 'OK' ELSE 'FALHA ' || v_s END;
  UPDATE contratos SET volume_entregue = 50 WHERE id = v_k3;
  SELECT status INTO v_s FROM contratos WHERE id = v_k3;
  v_res := v_res || E'\n11. volume cai (nota cancelada) e a conclusão automática volta a vigente: ' || CASE WHEN v_s = 'active' THEN 'OK' ELSE 'FALHA ' || v_s END;

  -- 5. VEN-08: CPF/CNPJ único por tenant (mascarado ou não) e tipo de cliente
  INSERT INTO parceiros (tenant_id, nome, cnpj_cpf, is_customer, tipo_cliente) VALUES (v_t, 'ZZ35B Frigorífico', '11.222.333/0001-81', true, 'FRIGORIFICO');
  BEGIN INSERT INTO parceiros (tenant_id, nome, cnpj_cpf, is_customer) VALUES (v_t, 'ZZ35B Duplicado', '11222333000181', true);
    v_res := v_res || E'\n12. mesmo CNPJ (com e sem máscara) recusado: FALHA';
  EXCEPTION WHEN unique_violation THEN v_res := v_res || E'\n12. mesmo CNPJ (com e sem máscara) recusado: OK'; END;
  BEGIN INSERT INTO parceiros (tenant_id, nome, cnpj_cpf, is_customer, tipo_cliente) VALUES (v_t, 'ZZ35B Tipo ruim', '99999999999', true, 'XYZ');
    v_res := v_res || E'\n13. tipo de cliente fora da lista recusado: FALHA';
  EXCEPTION WHEN check_violation THEN v_res := v_res || E'\n13. tipo de cliente fora da lista recusado: OK'; END;

  -- 6. FIN-19: conta nova nasce ativa
  INSERT INTO contas_bancarias (tenant_id, banco, descricao, saldo_atual, tipo) VALUES (v_t, 'ZZ35B Banco', 'ZZ35B', 0, 'CORRENTE');
  SELECT count(*) INTO v_n FROM contas_bancarias WHERE descricao = 'ZZ35B' AND ativa;
  v_res := v_res || E'\n14. conta nova nasce ativa: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION E'RESULTADO DO CENARIO PCT-35b:%', v_res;
END
$cenario$;
