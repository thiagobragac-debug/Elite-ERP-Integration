-- PCT-36c (FRO-15) — mao de obra propria e parada na OS (migration 20270310160000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_m uuid; v_os uuid; v_forn uuid; v_r jsonb; v_x record;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, tipo_medidor, horimetro_atual, status)
    VALUES (T, F, 'ZZ36C OS', 'Trator', 'horimetro', 100, 'active') RETURNING id INTO v_m;
  v_r := salvar_manutencao_frota(jsonb_build_object('tenant_id', T, 'fazenda_id', F, 'maquina_id', v_m, 'tipo', 'corretiva',
      'descricao', 'ZZ36C troca', 'custo_pecas_externas', 800, 'status', 'open'));
  v_os := (v_r->>'id')::uuid;
  v_r := concluir_manutencao_frota(jsonb_build_object('id', v_os, 'tenant_id', T, 'responsavel', 'ZZ36C chefe',
      'mao_obra_propria_horas', 5, 'mao_obra_propria_valor_hora', 40, 'mecanico', 'ZZ36C Joao',
      'parada_inicio', (now() - interval '10 hours'), 'parada_fim', now()));
  SELECT custo, custo_mao_obra_propria, custo_pecas_externas, custo_mao_obra, mecanico INTO v_x FROM manutencao_frota WHERE id = v_os;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_x.custo = 1000 AND v_x.custo_mao_obra_propria = 200 AND v_x.mecanico = 'ZZ36C Joao',
    'P1 R$ 800 de peca de fora + 5 h a R$ 40 = custo R$ 1.000 (200 de mao de obra propria)', v_x::text);
  INSERT INTO parceiros (tenant_id, nome, status) VALUES (T, 'ZZ36C Oficina', 'ATIVO') RETURNING id INTO v_forn;
  BEGIN
    v_r := gerar_conta_pagar_manutencao(v_os, T, v_forn, v_hoje + 10);
    INSERT INTO _r(ok,teste,detalhe) VALUES ((v_r->>'valor')::numeric = 800, 'P2 titulo a pagar = R$ 800 (a mao de obra propria nao entra)', v_r::text);
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'P2 titulo a pagar = R$ 800 (a mao de obra propria nao entra)', left(SQLERRM, 100));
  END;
  BEGIN
    UPDATE manutencao_frota SET mao_obra_propria_horas = -1 WHERE id = v_os;
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'P3 horas negativas recusadas', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'As horas e o valor%', 'P3 horas negativas recusadas', left(SQLERRM, 50)); END;
  BEGIN
    UPDATE manutencao_frota SET parada_fim = parada_inicio - interval '1 hour' WHERE id = v_os;
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'P4 fim da parada antes do inicio recusado', 'aceitou');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'O fim da parada%', 'P4 fim da parada antes do inicio recusado', left(SQLERRM, 50)); END;
END $t$;
DO $t$ DECLARE v text; BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END) || teste || ' [' || COALESCE(detalhe,'') || ']', E'\n' ORDER BY n) INTO v FROM _r;
  RAISE EXCEPTION E'ENSAIO PCT-36c os (revertido)\n%', v;
END $t$;
