-- Cenário PCT-34 lote 3 (Estoque): EST-16 justificativa, EST-17 trânsito, EST-22 perdas, EST-25 requisição/idempotência,
-- EST-29 rastreio, EST-14/28 listar_insumos. Termina em RAISE (rollback).
-- Ensaio: concatenar as migrations 20270103100000, 110000 e 120000 antes deste arquivo.

DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_p uuid; v_dep uuid; v_dep2 uuid; v_depb uuid; v_f2 uuid; v_doc uuid; v_req uuid;
  v_res text := ''; r jsonb; v_ok boolean; v_n int; v_q numeric; v_row record; v_chave text := 'zz34-' || gen_random_uuid()::text;
BEGIN
  ALTER TABLE public.movimentacoes_estoque ALTER COLUMN created_at SET DEFAULT clock_timestamp();
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  UPDATE profiles SET role = 'ADMIN' WHERE id = v_u;
  SELECT id INTO v_f2 FROM fazendas WHERE tenant_id = v_t AND id <> v_f LIMIT 1;
  IF v_f2 IS NULL THEN RAISE EXCEPTION 'cenário precisa de uma segunda fazenda no tenant'; END IF;

  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade, is_storable, custo_medio, principio_ativo)
    VALUES (v_t, v_f, 'ZZ34 Sal Mineral', 'KG', true, 0, 'zzcloreto') RETURNING id INTO v_p;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ34 Sede') RETURNING id INTO v_dep;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ34 Sede 2') RETURNING id INTO v_dep2;
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f2, 'ZZ34 Filial') RETURNING id INTO v_depb;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'ENTRADA', 'quantidade', 100, 'custo_unitario', 2, 'motivo', 'Compra sem NF', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nentrada inicial: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- ── EST-16 ── justificativa de perda
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 1, 'motivo', 'Perda / Quebra', 'retirado_por', 'Zé', 'origem_destino', 'Perda / Quebra | curto', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-16 perda sem justificativa é recusada: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'JUSTIFICATIVA_OBRIGATORIA:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 2, 'motivo', 'Perda / Quebra', 'retirado_por', 'Zé', 'origem_destino', 'Perda / Quebra | saco rasgado na chuva', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-16 perda com justificativa passa: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- ── EST-22 ── relatório de perdas
  SELECT count(*), COALESCE(sum(valor), 0) INTO v_n, v_q FROM get_relatorio_perdas(v_t, v_f, v_hoje, v_hoje, v_dep) WHERE produto_id = v_p;
  v_res := v_res || E'\nEST-22 relatório lista a perda (2 un × R$ 2 = R$ 4): ' || CASE WHEN v_n = 1 AND v_q = 4 THEN 'OK' ELSE 'FALHA n=' || v_n || ' valor=' || v_q END;

  -- ── EST-17 ── transferência na mesma fazenda segue direta
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'deposito_destino_id', v_dep2, 'tipo', 'TRANSFERENCIA', 'quantidade', 5, 'motivo', 'Remanejamento', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-17 transferência na mesma fazenda segue direta: ' || CASE WHEN (r->>'success')::boolean THEN 'OK' ELSE 'FALHA ' || r::text END;
  -- entre fazendas: direta é recusada
  r := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'deposito_destino_id', v_depb, 'tipo', 'TRANSFERENCIA', 'quantidade', 5, 'motivo', 'Remanejamento', 'data_movimentacao', v_hoje));
  v_res := v_res || E'\nEST-17 transferência direta entre fazendas é recusada: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'TRANSFERENCIA_COM_RECEBIMENTO:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  -- envio
  r := enviar_transferencia_estoque(jsonb_build_array(jsonb_build_object('tenant_id', v_t, 'produto_id', v_p, 'deposito_id', v_dep,
        'deposito_destino_id', v_depb, 'quantidade', 20, 'responsavel', 'Zé', 'origem_destino', 'Envio para filial')));
  v_doc := (r->>'transferencia_id')::uuid;
  SELECT COALESCE(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO v_q FROM movimentacoes_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_res := v_res || E'\nEST-17 envio baixa a origem e abre documento em trânsito (100-2-5-20 = 73): ' || CASE WHEN (r->>'success')::boolean AND v_q = 73 AND (SELECT status FROM transferencias_estoque WHERE id = v_doc) = 'EM_TRANSITO' THEN 'OK' ELSE 'FALHA ' || r::text || ' saldo=' || v_q END;
  SELECT COALESCE(sum(quantidade), 0) INTO v_q FROM movimentacoes_estoque WHERE produto_id = v_p AND deposito_id = v_depb;
  v_res := v_res || E'\nEST-17 destino ainda não recebeu nada: ' || CASE WHEN v_q = 0 THEN 'OK' ELSE 'FALHA ' || v_q END;
  -- recebimento com perda de 3
  r := receber_transferencia_estoque(v_doc, jsonb_build_array(jsonb_build_object('produto_id', v_p, 'quantidade_recebida', 17)));
  SELECT COALESCE(sum(quantidade), 0) INTO v_q FROM movimentacoes_estoque WHERE produto_id = v_p AND deposito_id = v_depb AND tipo = 'ENTRADA';
  v_res := v_res || E'\nEST-17 recebimento lança só o conferido (17): ' || CASE WHEN (r->>'success')::boolean AND v_q = 17 AND (SELECT status FROM transferencias_estoque WHERE id = v_doc) = 'RECEBIDA' THEN 'OK' ELSE 'FALHA ' || r::text || ' q=' || v_q END;
  r := receber_transferencia_estoque(v_doc, NULL);
  v_res := v_res || E'\nEST-17 receber duas vezes é recusado: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'TRANSFERENCIA_JA_FECHADA:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  SELECT count(*), COALESCE(sum(quantidade), 0) INTO v_n, v_q FROM get_relatorio_perdas(v_t, NULL, v_hoje, v_hoje, NULL) WHERE categoria = 'TRANSITO' AND produto_id = v_p;
  v_res := v_res || E'\nEST-22 perda em trânsito (3) aparece no relatório: ' || CASE WHEN v_n = 1 AND v_q = 3 THEN 'OK' ELSE 'FALHA n=' || v_n || ' q=' || v_q END;
  -- cancelamento devolve à origem
  r := enviar_transferencia_estoque(jsonb_build_array(jsonb_build_object('tenant_id', v_t, 'produto_id', v_p, 'deposito_id', v_dep,
        'deposito_destino_id', v_depb, 'quantidade', 10, 'origem_destino', 'Envio 2')));
  v_doc := (r->>'transferencia_id')::uuid;
  r := cancelar_transferencia_estoque(v_doc);
  SELECT COALESCE(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO v_q FROM movimentacoes_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_res := v_res || E'\nEST-17 cancelamento devolve à origem (saldo volta a 73): ' || CASE WHEN (r->>'success')::boolean AND v_q = 73 THEN 'OK' ELSE 'FALHA ' || r::text || ' saldo=' || v_q END;

  -- ── EST-25 ── requisição + idempotência
  r := criar_requisicao_estoque(v_chave, v_f, jsonb_build_array(jsonb_build_object('produto_id', v_p, 'quantidade', 4)), 'pasto', NULL, NULL, NULL, 'preciso no curral');
  v_req := (r->>'requisicao_id')::uuid;
  v_res := v_res || E'\nEST-25 requisição criada: ' || CASE WHEN (r->>'success')::boolean AND v_req IS NOT NULL THEN 'OK' ELSE 'FALHA ' || r::text END;
  r := criar_requisicao_estoque(v_chave, v_f, jsonb_build_array(jsonb_build_object('produto_id', v_p, 'quantidade', 4)), 'pasto', NULL, NULL, NULL, NULL);
  SELECT count(*) INTO v_n FROM requisicoes_estoque WHERE tenant_id = v_t AND fazenda_id = v_f AND solicitante_id = v_u AND observacao = 'preciso no curral';
  v_res := v_res || E'\nEST-25 reenvio com a mesma chave não duplica: ' || CASE WHEN (r->>'duplicado')::boolean AND v_n = 1 THEN 'OK' ELSE 'FALHA ' || r::text || ' n=' || v_n END;
  r := atender_requisicao_estoque(v_req, v_dep, NULL, 'Zé');
  SELECT COALESCE(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO v_q FROM movimentacoes_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  SELECT * INTO v_row FROM movimentacoes_estoque WHERE produto_id = v_p AND deposito_id = v_dep AND origem_destino LIKE '%requisição%' LIMIT 1;
  v_res := v_res || E'\nEST-25 atendimento baixa o estoque com centro de custo (73-4 = 69): ' || CASE WHEN (r->>'success')::boolean AND v_q = 69 AND v_row.centro_custo = 'pasto' AND v_row.motivo = 'CONSUMO' THEN 'OK' ELSE 'FALHA ' || r::text || ' saldo=' || v_q END;
  r := atender_requisicao_estoque(v_req, v_dep, NULL, 'Zé');
  v_res := v_res || E'\nEST-25 atender de novo é recusado: ' || CASE WHEN NOT (r->>'success')::boolean AND (r->>'error') LIKE 'REQUISICAO_FECHADA:%' THEN 'OK' ELSE 'FALHA ' || r::text END;
  -- idempotência na movimentação
  r := registrar_movimentacoes_estoque_idem(v_chave || 'm', jsonb_build_array(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 1, 'motivo', 'Consumo Interno', 'centro_custo', 'pasto', 'retirado_por', 'Zé', 'data_movimentacao', v_hoje)));
  r := registrar_movimentacoes_estoque_idem(v_chave || 'm', jsonb_build_array(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'produto_id', v_p, 'deposito_id', v_dep,
        'tipo', 'SAIDA', 'quantidade', 1, 'motivo', 'Consumo Interno', 'centro_custo', 'pasto', 'retirado_por', 'Zé', 'data_movimentacao', v_hoje)));
  SELECT COALESCE(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO v_q FROM movimentacoes_estoque WHERE produto_id = v_p AND deposito_id = v_dep;
  v_res := v_res || E'\nEST-25 saída reenviada com a mesma chave baixa uma vez só (69-1 = 68): ' || CASE WHEN (r->>'duplicado')::boolean AND v_q = 68 THEN 'OK' ELSE 'FALHA ' || r::text || ' saldo=' || v_q END;

  -- ── EST-14 ── busca por princípio ativo e inativos
  r := listar_insumos(v_t, v_f, 'zzcloreto', 'all', NULL, 'all', NULL, NULL, NULL, NULL, 12, 0);
  v_res := v_res || E'\nEST-14 busca por princípio ativo encontra o item: ' || CASE WHEN (r->>'total')::int = 1 THEN 'OK' ELSE 'FALHA ' || r::text END;
  UPDATE produtos SET is_active = false WHERE id = v_p;
  r := listar_insumos(v_t, v_f, 'zzcloreto', 'all', NULL, 'inativo', NULL, NULL, NULL, NULL, 12, 0);
  v_res := v_res || E'\nEST-14 filtro inativo encontra o item: ' || CASE WHEN (r->>'total')::int = 1 THEN 'OK' ELSE 'FALHA ' || r::text END;
  UPDATE produtos SET is_active = true WHERE id = v_p;

  -- ── EST-29 ── rastreabilidade por lote
  SELECT count(*) INTO v_n FROM get_rastreabilidade_lote(v_t, v_p, 'XX', v_f);
  v_res := v_res || E'\nEST-29 rastreio de lote sem uso devolve vazio sem erro: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION E'RESULTADO PCT-34 lote 3:%', v_res;
END
$cenario$;
