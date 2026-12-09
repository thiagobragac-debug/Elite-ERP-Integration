-- Cenário ADM-06 (restante): fechar/reabrir com motivo, auditoria e resumo. Termina em RAISE (rollback).
-- Rodar concatenado à migration 20261218170000 se ainda não aplicada:
--   cat supabase/migrations/20261218170000_*.sql supabase/tests/cenario_periodo_contabil_reabertura.sql > t.sql && npx supabase db query --linked -f t.sql
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_id uuid; v_id2 uuid; v_res text := ''; v_n int; v_st text; r jsonb; v_for uuid := gen_random_uuid();
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  DELETE FROM periodos_contabeis WHERE tenant_id = v_t AND ano = 2031 AND mes = 3;
  v_id := periodo_contabil_fechar(NULL, 2031, 3);
  SELECT status INTO v_st FROM periodos_contabeis WHERE id = v_id;
  v_res := v_res || E'\nADM-06 fechar cria período FECHADO: ' || CASE WHEN v_st = 'FECHADO' THEN 'OK' ELSE 'FALHA ' || v_st END;
  v_id2 := periodo_contabil_fechar(NULL, 2031, 3);
  SELECT count(*) INTO v_n FROM periodos_contabeis WHERE tenant_id = v_t AND ano = 2031 AND mes = 3;
  v_res := v_res || E'\nADM-06 fechar de novo não duplica: ' || CASE WHEN v_n = 1 AND v_id = v_id2 THEN 'OK' ELSE 'FALHA n=' || v_n END;
  BEGIN
    PERFORM periodo_contabil_reabrir(v_id, 'curto');
    v_res := v_res || E'\nADM-06 motivo curto recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nADM-06 motivo curto recusado: ' || CASE WHEN SQLERRM ILIKE '%motivo%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END;
  END;
  PERFORM periodo_contabil_reabrir(v_id, 'Ajuste de lancamento ZZ09P');
  SELECT status INTO v_st FROM periodos_contabeis WHERE id = v_id AND motivo_reabertura = 'Ajuste de lancamento ZZ09P' AND reaberto_por = v_u AND reaberto_em IS NOT NULL;
  v_res := v_res || E'\nADM-06 reabrir grava motivo, quem e quando: ' || CASE WHEN v_st = 'ABERTO' THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM audit_logs WHERE record_id::text = v_id::text AND table_name = 'periodos_contabeis';
  v_res := v_res || E'\nADM-06 auditoria registrou o período (>=2 linhas): ' || CASE WHEN v_n >= 2 THEN 'OK' ELSE 'FALHA n=' || v_n END;
  BEGIN
    PERFORM periodo_contabil_reabrir(v_id, 'Reabrir de novo sem estar fechado');
    v_res := v_res || E'\nADM-06 reabrir período aberto recusado: FALHA';
  EXCEPTION WHEN OTHERS THEN
    v_res := v_res || E'\nADM-06 reabrir período aberto recusado: OK';
  END;
  INSERT INTO parceiros (id, tenant_id, nome, cnpj_cpf) VALUES (v_for, v_t, 'ZZ09P Fornecedor', '33333333333');
  INSERT INTO contas_pagar (tenant_id, fornecedor_id, descricao, valor_total, data_vencimento, status)
    VALUES (v_t, v_for, 'ZZ09P titulo', 100, '2031-03-10', 'PENDENTE');
  r := periodo_contabil_resumo(NULL, 2031, 3);
  v_res := v_res || E'\nADM-06 resumo conta título em aberto do mês: ' || CASE WHEN (r->>'pagar_abertos')::int = 1 AND r ? 'extrato_nao_conciliado' AND r ? 'notas_entrada_sem_titulo' AND r ? 'receber_abertos' THEN 'OK' ELSE 'FALHA ' || r::text END;
  RAISE EXCEPTION E'RESULTADO DO CENARIO (rollback):%', v_res;
END $cenario$;
