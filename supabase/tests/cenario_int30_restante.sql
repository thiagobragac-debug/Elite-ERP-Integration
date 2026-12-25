-- INT-30 (restante): manejo excluído zera sanidade.custo; nota de compra de animais não é excluída pela tela de Compras;
-- aviso da soma das parcelas. Tenant Elite Agro, dados ZZ39; termina em exceção = rollback.
-- Uso: bash scripts/ensaio-int30.sh   (migrations 20270402100000 e 20270402110000 + este cenário, tudo desfeito)
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_dep uuid; v_prod uuid; v_prodc uuid; v_lote uuid; v_a uuid; v_s uuid; v_forn uuid;
  v_custo numeric; v_n int; v_res jsonb; v_nota uuid; v_nota2 uuid; v_msg text; v_lc uuid;
  v_aviso jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO depositos (tenant_id, fazenda_id, nome) VALUES (T, F, 'ZZ39 Depósito') RETURNING id INTO v_dep;
  INSERT INTO produtos (tenant_id, nome, is_storable, unidade, unidade_medida, carencia_abate_dias, is_active) VALUES (T, 'ZZ39 Vacina', true, 'ml', 'ml', 0, true) RETURNING id INTO v_prod;
  INSERT INTO produtos (tenant_id, nome, is_storable, unidade, unidade_medida, is_active) VALUES (T, 'ZZ39 Ração', true, 'kg', 'kg', true) RETURNING id INTO v_prodc;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
    VALUES (T, F, v_prod, v_dep, 'ENTRADA', 100, 2, v_hoje - 10, 'ZZ39 entrada');
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ39 Lote', 'ATIVO') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, lote_id, peso_atual) VALUES (T, F, 'ZZ39-1', 'F', 'ATIVO', v_hoje - interval '10 months', v_lote, 300) RETURNING id INTO v_a;
  INSERT INTO parceiros (tenant_id, nome, cnpj_cpf) VALUES (T, 'ZZ39 Fornecedor', '39393939393') RETURNING id INTO v_forn;

  ---------------------------------------------------------------- 1) manejo excluído zera custo
  PERFORM register_health_event(json_build_array(json_build_object('tipo','vacina','titulo','ZZ39 manejo','produto_id',v_prod,'produto','ZZ39 Vacina','dose','10 ml','animal_id',v_a,'deposito_id',v_dep,'data_manejo',v_hoje))::json, T, F);
  SELECT id, custo INTO v_s, v_custo FROM sanidade WHERE tenant_id=T AND titulo='ZZ39 manejo';
  INSERT INTO _r(ok,teste,detalhe) VALUES (coalesce(v_custo,0) > 0, 'S1 antes de excluir o manejo tem custo', coalesce(v_custo::text,'null'));
  PERFORM rpc_delete_health_event(v_s, T);
  SELECT custo INTO v_custo FROM sanidade WHERE id = v_s;
  INSERT INTO _r(ok,teste,detalhe) VALUES (coalesce(v_custo,-1) = 0, 'S2 depois de excluir, sanidade.custo = 0', coalesce(v_custo::text,'null'));
  SELECT count(*) INTO v_n FROM vw_custo_animal_lancamentos WHERE animal_id = v_a AND origem LIKE 'sanidade%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0, 'S3 o custo do animal não traz o manejo excluído', v_n::text);
  SELECT count(*) INTO v_n FROM sanidade WHERE (status='CANCELADO' OR deleted_at IS NOT NULL) AND coalesce(custo,0) <> 0;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0, 'S4 nenhuma linha cancelada/excluída (do banco todo) fica com custo', v_n::text);
  SELECT count(*) INTO v_n FROM movimentacoes_estoque WHERE tenant_id=T AND tipo='ENTRADA' AND origem_destino LIKE '[ESTORNO EXCLUSÃO] [REF:'||v_s::text||']%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1, 'S5 o estorno de estoque continua acontecendo', v_n::text);

  ---------------------------------------------------------------- 2) nota de compra de animais
  v_res := rpc_registrar_nota_entrada(T, jsonb_build_object('numero_nota','ZZ39-N1','fornecedor_id',v_forn,'fazenda_id',F,'data_emissao',v_hoje,'valor_total',100),
    jsonb_build_array(jsonb_build_object('produto_id',v_prodc,'quantidade',10,'preco_unitario',10,'deposito_id',v_dep)),
    jsonb_build_array(jsonb_build_object('descricao','NF ZZ39-N1 - Parcela 1','valor_total',100,'data_vencimento',v_hoje + 30)));
  v_nota := (v_res->>'nota_id')::uuid;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_res->'aviso_parcelas' = 'null'::jsonb OR v_res->'aviso_parcelas' IS NULL, 'P1 parcelas = valor da nota: sem aviso', coalesce((v_res->'aviso_parcelas')::text,'null'));
  INSERT INTO lotes_compra (tenant_id, fornecedor_id, status, nota_entrada_id, data_compra, valor_total, quantidade_cabecas)
    VALUES (T, v_forn, 'PENDENTE', v_nota, v_hoje, 100, 1) RETURNING id INTO v_lc;
  BEGIN
    PERFORM rpc_excluir_nota_entrada(T, v_nota);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'C1 nota ligada a compra ativa é recusada', 'excluiu');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE 'NOTA_DE_COMPRA_DE_ANIMAIS%', 'C1 nota ligada a compra ativa é recusada', left(SQLERRM,120));
  END;
  SELECT count(*) INTO v_n FROM notas_entrada WHERE id = v_nota;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1, 'C2 a nota continua lá', v_n::text);
  UPDATE lotes_compra SET status = 'CANCELADO' WHERE id = v_lc;
  PERFORM rpc_excluir_nota_entrada(T, v_nota);
  SELECT count(*) INTO v_n FROM notas_entrada WHERE id = v_nota;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0, 'C3 compra cancelada: a nota pode ser excluída', v_n::text);
  -- nota comum (sem compra) continua excluível
  v_res := rpc_registrar_nota_entrada(T, jsonb_build_object('numero_nota','ZZ39-N2','fornecedor_id',v_forn,'fazenda_id',F,'data_emissao',v_hoje,'valor_total',100),
    jsonb_build_array(jsonb_build_object('produto_id',v_prodc,'quantidade',10,'preco_unitario',10,'deposito_id',v_dep)), '[]'::jsonb);
  v_nota2 := (v_res->>'nota_id')::uuid;
  PERFORM rpc_excluir_nota_entrada(T, v_nota2);
  SELECT count(*) INTO v_n FROM notas_entrada WHERE id = v_nota2;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0, 'C4 nota comum (sem compra) continua excluível', v_n::text);
  -- fluxo correto: excluir a compra leva junto a nota que ela mesma criou (nota só vinculada fica: cenario_lote15_compra_excluir_nota)
  v_res := rpc_registrar_nota_entrada(T, jsonb_build_object('numero_nota','ZZ39-N3','fornecedor_id',v_forn,'fazenda_id',F,'data_emissao',v_hoje,'valor_total',100),
    jsonb_build_array(jsonb_build_object('produto_id',v_prodc,'quantidade',10,'preco_unitario',10,'deposito_id',v_dep)), '[]'::jsonb);
  v_nota2 := (v_res->>'nota_id')::uuid;
  INSERT INTO lotes_compra (tenant_id, fornecedor_id, status, nota_entrada_id, nota_entrada_propria, data_compra, valor_total, quantidade_cabecas)
    VALUES (T, v_forn, 'PENDENTE', v_nota2, true, v_hoje, 100, 1) RETURNING id INTO v_lc;
  PERFORM rpc_excluir_compra_animais(T, v_lc);
  SELECT count(*) INTO v_n FROM notas_entrada WHERE id = v_nota2;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 0, 'C5 excluir a compra (Bovinocultura) leva a nota junto', v_n::text);

  ---------------------------------------------------------------- 3) aviso da soma das parcelas
  v_res := rpc_registrar_nota_entrada(T, jsonb_build_object('numero_nota','ZZ39-N4','fornecedor_id',v_forn,'fazenda_id',F,'data_emissao',v_hoje,'valor_total',100),
    jsonb_build_array(jsonb_build_object('produto_id',v_prodc,'quantidade',10,'preco_unitario',10,'deposito_id',v_dep)),
    jsonb_build_array(jsonb_build_object('descricao','NF ZZ39-N4 - Parcela 1','valor_total',40,'data_vencimento',v_hoje + 30),
                      jsonb_build_object('descricao','NF ZZ39-N4 - Parcela 2','valor_total',50,'data_vencimento',v_hoje + 60)));
  v_aviso := v_res->'aviso_parcelas';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_aviso IS NOT NULL AND v_aviso <> 'null'::jsonb AND (v_aviso->>'diferenca')::numeric = -10 AND (v_aviso->>'esperado')::numeric = 100, 'P2 parcelas 90 x nota 100: avisa diferença -10 e a nota é lançada', coalesce(v_aviso::text,'null'));
  SELECT count(*) INTO v_n FROM notas_entrada WHERE id = (v_res->>'nota_id')::uuid;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_n = 1, 'P3 aviso não bloqueia (nota gravada)', v_n::text);
  -- com retenção de serviço: valor_liquido informado 90, parcela 90 => confere
  v_res := rpc_registrar_nota_entrada(T, jsonb_build_object('numero_nota','ZZ39-N5','fornecedor_id',v_forn,'fazenda_id',F,'data_emissao',v_hoje,'valor_total',100,'valor_liquido',90,'iss_retido',10),
    jsonb_build_array(jsonb_build_object('produto_id',v_prodc,'quantidade',10,'preco_unitario',10,'deposito_id',v_dep)),
    jsonb_build_array(jsonb_build_object('descricao','NF ZZ39-N5 - Parcela 1','valor_total',90,'data_vencimento',v_hoje + 30)));
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_res->'aviso_parcelas' IS NULL OR v_res->'aviso_parcelas' = 'null'::jsonb, 'P4 parcela = valor líquido (após retenção): sem aviso', coalesce((v_res->'aviso_parcelas')::text,'null'));
  -- diferença de centavos dentro da tolerância
  v_res := rpc_registrar_nota_entrada(T, jsonb_build_object('numero_nota','ZZ39-N6','fornecedor_id',v_forn,'fazenda_id',F,'data_emissao',v_hoje,'valor_total',100),
    jsonb_build_array(jsonb_build_object('produto_id',v_prodc,'quantidade',10,'preco_unitario',10,'deposito_id',v_dep)),
    jsonb_build_array(jsonb_build_object('descricao','NF ZZ39-N6 - Parcela 1','valor_total',99.97,'data_vencimento',v_hoje + 30)));
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_res->'aviso_parcelas' IS NULL OR v_res->'aviso_parcelas' = 'null'::jsonb, 'P5 diferença de R$ 0,03 fica na tolerância', coalesce((v_res->'aviso_parcelas')::text,'null'));
  -- sem parcelas (não gerar financeiro): sem aviso
  v_res := rpc_registrar_nota_entrada(T, jsonb_build_object('numero_nota','ZZ39-N7','fornecedor_id',v_forn,'fazenda_id',F,'data_emissao',v_hoje,'valor_total',100),
    jsonb_build_array(jsonb_build_object('produto_id',v_prodc,'quantidade',10,'preco_unitario',10,'deposito_id',v_dep)), '[]'::jsonb);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v_res->'aviso_parcelas' IS NULL OR v_res->'aviso_parcelas' = 'null'::jsonb, 'P6 sem parcelas: sem aviso', coalesce((v_res->'aviso_parcelas')::text,'null'));
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO INT-30 (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
