-- PCT-25 (Compras): conferência nota x pedido, custo com IPI/ST, chave do XML, retenções de serviço, Funrural, solicitação atendida.
-- Rodar depois do _pct25_preambulo.sql. Tenant QA COMPRAS; dados ZZ25; termina em rollback (zz25_fim levanta o relatório).
DO $caso$
DECLARE
  t     uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';
  f     uuid := '06bb1497-b31f-4921-a57d-1eab3f47d9e3';
  forn  uuid := '5ef8cbda-cd80-464e-bebd-71c2ab260ac3';
  fpf   uuid := '81411a09-6b0d-4898-bc0b-a2319d92f988';
  dep   uuid := '2f6b310d-369e-4276-a7d6-28be414c740c';
  milho uuid := '72ec78a4-586a-4b9e-a5ed-69597908370a';
  prodb uuid := gen_random_uuid();
  u_oper  uuid := '8ab0c0fb-008b-4299-8e89-8630bee225e2';
  v_ped1 uuid; v_ped2 uuid; v_ped3 uuid; v_nota uuid; v_sol uuid;
  v_it1 text; v_its text;
  v_hoje text := to_char((timezone('America/Sao_Paulo', now()))::date, 'YYYY-MM-DD');
BEGIN
  ---------------------------------------------------------------------------------------------- preparo (como dono)
  PERFORM zz25_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","write"],"financeiro":["read","write"]}' WHERE id = 'b10793bb-40eb-466a-abb3-dd2cb45845e4'$q$);
  PERFORM zz25_adm($q$UPDATE perfis_usuario SET permissoes = '{"compras":["read","write","approve","delete"],"financeiro":["read","write","approve"]}' WHERE id = 'a896adbf-3eca-463b-af2e-fa2428d7609c'$q$);
  PERFORM zz25_adm($q$DELETE FROM approval_rules WHERE tenant_id = 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9'$q$);
  PERFORM zz25_adm(format($q$INSERT INTO produtos (id, tenant_id, nome, unidade_medida) VALUES ('%s','%s','ZZ25 Sal','KG')$q$, prodb, t));
  PERFORM zz25_adm(format($q$INSERT INTO tenant_config_fiscal (tenant_id, tipo_pessoa) VALUES ('%s','PJ') ON CONFLICT (tenant_id) DO UPDATE SET tipo_pessoa = 'PJ'$q$, t));
  v_it1 := format('[{"produto_id":"%s","nome":"QA MILHO","quantidade":30000,"preco_unitario":1,"embalagem_fator":1}]', milho);
  INSERT INTO pedidos_compra (id, tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, itens)
    VALUES (gen_random_uuid(), t, f, 'ZZ25-P1', forn, 30000, 'ordered', v_it1::jsonb) RETURNING id INTO v_ped1;
  INSERT INTO pedidos_compra (id, tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, itens)
    VALUES (gen_random_uuid(), t, f, 'ZZ25-P2', forn, 30000, 'ordered', v_it1::jsonb) RETURNING id INTO v_ped2;

  PERFORM zz25_como('oper');
  ---------------------------------------------------------------------------------------------- COM-05 conferência
  PERFORM zz25_espera('COM-05 31.000 kg a R$ 1,00 (dentro da tolerância de 5%) passa',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-N1","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":31000,"pedido_id":"%s"}'::jsonb,
      '[{"produto_id":"%s","quantidade":31000,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, v_ped1, milho, dep), true);
  PERFORM zz25_espera('COM-05 32.000 kg é recusado para o operador',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-N2","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":32000,"pedido_id":"%s"}'::jsonb,
      '[{"produto_id":"%s","quantidade":32000,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, v_ped2, milho, dep), false, 'DIVERGENCIA_PEDIDO');
  PERFORM zz25_espera('COM-05 preço R$ 1,05 é recusado',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-N3","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":30000,"pedido_id":"%s"}'::jsonb,
      '[{"produto_id":"%s","quantidade":30000,"preco_unitario":1.05,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, v_ped2, milho, dep), false, 'preço');
  PERFORM zz25_espera('COM-05 produto fora do pedido é recusado',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-N4","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":500,"pedido_id":"%s"}'::jsonb,
      '[{"produto_id":"%s","quantidade":500,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, v_ped2, prodb, dep), false, 'fora do pedido');
  PERFORM zz25_espera('COM-05 o operador não aceita a divergência sozinho',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-N2","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":32000,"pedido_id":"%s","aceitar_divergencias":"true"}'::jsonb,
      '[{"produto_id":"%s","quantidade":32000,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, v_ped2, milho, dep), false, 'DIVERGENCIA_PEDIDO');
  PERFORM zz25_espera_txt('COM-05 a leitura (rpc_conferir_nota_pedido) aponta a divergência',
    format($q$SELECT (rpc_conferir_nota_pedido('%s','%s','[{"produto_id":"%s","quantidade":32000,"preco_unitario":1}]'::jsonb, 0))->0->>'tipo'$q$, t, v_ped2, milho), 'QTD_ACIMA');
  PERFORM zz25_como('aprov');
  PERFORM zz25_espera('COM-05 quem tem aprovar lança com divergência',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-N2","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":32000,"pedido_id":"%s","aceitar_divergencias":"true"}'::jsonb,
      '[{"produto_id":"%s","quantidade":32000,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, v_ped2, milho, dep), true);
  PERFORM zz25_espera_adm('COM-05 a divergência fica gravada com quem aceitou',
    $q$SELECT count(*) FROM notas_entrada WHERE numero_nota = 'ZZ25-N2' AND divergencias IS NOT NULL AND divergencia_aceita_por = '2da449b6-3691-4ff4-9a6f-74fa1c179ce7'$q$, 1);

  ---------------------------------------------------------------------------------------------- COM-06 custo com IPI/ST/seguro (o formulário envia IPI+ST em despesa_adicional e seguro em outras_despesas)
  PERFORM zz25_como('oper');
  PERFORM zz25_espera('COM-06 produtos 1.000 + IPI 50 + ST 120 + seguro 10 + frete 20 entram',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-N6","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":1200,"frete":20,"outras_despesas":10}'::jsonb,
      '[{"produto_id":"%s","quantidade":1000,"preco_unitario":1,"despesa_adicional":170,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, milho, dep), true);
  PERFORM zz25_espera_adm('COM-06 custo unitário no estoque = R$ 1,20/kg (custo total R$ 1.200)',
    $q$SELECT count(*) FROM movimentacoes_estoque WHERE origem_destino LIKE 'Nota Fiscal ZZ25-N6%' AND custo_unitario = 1.2$q$, 1);

  ---------------------------------------------------------------------------------------------- COM-16 chave
  PERFORM zz25_espera('COM-16 chave com menos de 44 dígitos é recusada',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-N7","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":10,"chave_xml":"123"}'::jsonb,
      '[{"produto_id":"%s","quantidade":10,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, milho, dep), false, 'CHAVE_INVALIDA');
  PERFORM zz25_espera('COM-16 chave válida entra',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-N8","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":10,"chave_xml":"35261200000000000000550010000000011000000011"}'::jsonb,
      '[{"produto_id":"%s","quantidade":10,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, milho, dep), true);
  PERFORM zz25_espera('COM-16 a mesma chave, com outro número de nota e outro fornecedor, é recusada',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-N9","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":10,"chave_xml":"35261200000000000000550010000000011000000011"}'::jsonb,
      '[{"produto_id":"%s","quantidade":10,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, fpf, f, v_hoje, milho, dep), false, 'NOTA_DUPLICADA');

  ---------------------------------------------------------------------------------------------- COM-17 retenções de serviço (cliente PJ)
  PERFORM zz25_espera('COM-17 serviço de R$ 10.000 com ISS 500 e INSS 1.100 entra com título de R$ 8.400',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-S1","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":10000,"iss_retido":500,"inss_retido":1100,"valor_liquido":8400}'::jsonb,
      '[{"produto_id":"%s","quantidade":1,"preco_unitario":10000,"deposito_id":"%s"}]'::jsonb,
      '[{"valor_total":8400,"data_vencimento":"2027-04-05","descricao":"ZZ25 serviço"}]'::jsonb)$q$, t, forn, f, v_hoje, prodb, dep), true);
  PERFORM zz25_espera_adm('COM-17 3 títulos (fornecedor + ISS + INSS)',
    $q$SELECT count(*) FROM contas_pagar c JOIN notas_entrada n ON n.id = c.nota_entrada_id WHERE n.numero_nota = 'ZZ25-S1'$q$, 3);
  PERFORM zz25_espera_adm('COM-17 título do ISS: R$ 500 no dia 10 do mês seguinte',
    $q$SELECT count(*) FROM contas_pagar c JOIN notas_entrada n ON n.id = c.nota_entrada_id WHERE n.numero_nota = 'ZZ25-S1' AND c.tipo_retencao = 'ISS' AND c.valor_total = 500 AND c.data_vencimento = (date_trunc('month', current_date) + interval '1 month' + interval '9 days')::date$q$, 1);
  PERFORM zz25_espera_adm('COM-17 título do INSS: R$ 1.100 no dia 20 do mês seguinte',
    $q$SELECT count(*) FROM contas_pagar c JOIN notas_entrada n ON n.id = c.nota_entrada_id WHERE n.numero_nota = 'ZZ25-S1' AND c.tipo_retencao = 'INSS' AND c.valor_total = 1100 AND c.data_vencimento = (date_trunc('month', current_date) + interval '1 month' + interval '19 days')::date$q$, 1);
  v_nota := zz25_admt($q$SELECT coalesce((SELECT id::text FROM notas_entrada WHERE numero_nota = 'ZZ25-S1'), gen_random_uuid()::text)$q$)::uuid;
  PERFORM zz25_como('aprov');
  PERFORM zz25_espera('COM-17 excluir a nota',
    format($q$SELECT rpc_excluir_nota_entrada('%s','%s')$q$, t, v_nota), true);
  PERFORM zz25_espera_adm('COM-17 ...remove os 3 títulos',
    format($q$SELECT count(*) FROM contas_pagar WHERE nota_entrada_id = '%s'$q$, v_nota), 0);
  PERFORM zz25_como('oper');

  ---------------------------------------------------------------------------------------------- COM-18 Funrural (cliente PJ)
  PERFORM zz25_espera('COM-18 PJ, 1,5% sobre R$ 10.000, fornecedor PF produtor: entra',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-F1","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":10000,"funrural_aliquota":1.5}'::jsonb,
      '[{"produto_id":"%s","quantidade":10000,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, fpf, f, v_hoje, milho, dep), true);
  PERFORM zz25_espera_adm('COM-18 INSS R$ 120', $q$SELECT count(*) FROM contas_pagar WHERE tipo_retencao = 'FUNRURAL_INSS' AND valor_total = 120 AND descricao LIKE '%ZZ25-F1%'$q$, 1);
  PERFORM zz25_espera_adm('COM-18 RAT R$ 10', $q$SELECT count(*) FROM contas_pagar WHERE tipo_retencao = 'FUNRURAL_RAT' AND valor_total = 10 AND descricao LIKE '%ZZ25-F1%'$q$, 1);
  PERFORM zz25_espera_adm('COM-18 SENAR R$ 20', $q$SELECT count(*) FROM contas_pagar WHERE tipo_retencao = 'FUNRURAL_SENAR' AND valor_total = 20 AND descricao LIKE '%ZZ25-F1%'$q$, 1);
  PERFORM zz25_espera('COM-18 alíquota 0,2%: entra',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-F2","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":10000,"funrural_aliquota":0.2}'::jsonb,
      '[{"produto_id":"%s","quantidade":10000,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, fpf, f, v_hoje, milho, dep), true);
  PERFORM zz25_espera_adm('COM-18 0,2% gera só o título do SENAR (R$ 20)', $q$SELECT count(*) FROM contas_pagar WHERE descricao LIKE '%ZZ25-F2%' AND tipo_retencao LIKE 'FUNRURAL%'$q$, 1);
  PERFORM zz25_espera_adm('COM-18 ...e é o SENAR', $q$SELECT count(*) FROM contas_pagar WHERE descricao LIKE '%ZZ25-F2%' AND tipo_retencao = 'FUNRURAL_SENAR' AND valor_total = 20$q$, 1);

  ---------------------------------------------------------------------------------------------- cliente PF
  PERFORM zz25_adm(format($q$UPDATE tenant_config_fiscal SET tipo_pessoa = 'PF' WHERE tenant_id = '%s'$q$, t));
  PERFORM zz25_espera('COM-18 cliente PF: Funrural é recusado no servidor',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-F3","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":10000,"funrural_aliquota":1.5}'::jsonb,
      '[{"produto_id":"%s","quantidade":10000,"preco_unitario":1,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, fpf, f, v_hoje, milho, dep), false, 'FUNRURAL_COMPRADOR_PF');
  PERFORM zz25_espera('COM-17 cliente PF: IRRF é recusado',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-S2","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":1000,"irrf_retido":15}'::jsonb,
      '[{"produto_id":"%s","quantidade":1,"preco_unitario":1000,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, prodb, dep), false, 'RETENCAO_PF');
  PERFORM zz25_espera('COM-17 cliente PF: ISS segue valendo',
    format($q$SELECT rpc_registrar_nota_entrada('%s', '{"numero_nota":"ZZ25-S3","fornecedor_id":"%s","fazenda_id":"%s","data_emissao":"%s","valor_total":1000,"iss_retido":20}'::jsonb,
      '[{"produto_id":"%s","quantidade":1,"preco_unitario":1000,"deposito_id":"%s"}]'::jsonb, '[]'::jsonb)$q$, t, forn, f, v_hoje, prodb, dep), true);
  PERFORM zz25_adm(format($q$UPDATE tenant_config_fiscal SET tipo_pessoa = 'PJ' WHERE tenant_id = '%s'$q$, t));

  ---------------------------------------------------------------------------------------------- COM-03 solicitação atendida
  v_its := format('[{"produto_id":"%s","nome":"QA MILHO","quantidade":10},{"produto_id":"%s","nome":"ZZ25 Sal","quantidade":5}]', milho, prodb);
  PERFORM zz25_como('aprov');
  v_sol := gen_random_uuid();
  PERFORM zz25_adm(format($q$INSERT INTO solicitacoes_compra (id, tenant_id, fazenda_id, titulo, itens, status) VALUES ('%s','%s','%s','ZZ25 lista','%s','pending')$q$, v_sol, t, f, v_its));
  PERFORM zz25_adm(format($q$UPDATE solicitacoes_compra SET status = 'approved' WHERE id = '%s'$q$, v_sol));
  PERFORM zz25_espera('COM-03 grupo de 2 mapas na mesma solicitação',
    format($q$INSERT INTO mapas_cotacao (tenant_id, fazenda_id, produto_id, quantidade, unidade, dados_fornecedores, status, solicitacao_id, grupo_id, solicitacao_item_idx)
      VALUES ('%s','%s','%s',10,'KG','[]','analyzing','%s','%s',0), ('%s','%s','%s',5,'KG','[]','analyzing','%s','%s',1)$q$,
      t, f, milho, v_sol, v_sol, t, f, prodb, v_sol, v_sol), true);
  PERFORM zz25_espera_adm('COM-03 os 2 mapas ficam no mesmo grupo',
    format($q$SELECT count(*) FROM mapas_cotacao WHERE grupo_id = '%s'$q$, v_sol), 2);
  PERFORM zz25_espera('COM-03 pedido só do 1º item: solicitação continua aprovada',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, solicitacao_id, itens)
      VALUES ('%s','%s','ZZ25-P3','%s',10,'ordered','%s','[{"produto_id":"%s","quantidade":10,"preco_unitario":1}]')$q$, t, f, forn, v_sol, milho), true);
  PERFORM zz25_espera_txt('COM-03 ...status approved', format($q$SELECT status FROM solicitacoes_compra WHERE id = '%s'$q$, v_sol), 'approved');
  PERFORM zz25_espera('COM-03 pedido do 2º item',
    format($q$INSERT INTO pedidos_compra (tenant_id, fazenda_id, numero_pedido, fornecedor_id, valor_total, status, solicitacao_id, itens)
      VALUES ('%s','%s','ZZ25-P4','%s',5,'ordered','%s','[{"produto_id":"%s","quantidade":5,"preco_unitario":1}]')$q$, t, f, forn, v_sol, prodb), true);
  PERFORM zz25_espera_txt('COM-03 ...todos os itens com pedido: Atendida (ordered)', format($q$SELECT status FROM solicitacoes_compra WHERE id = '%s'$q$, v_sol), 'ordered');

  PERFORM zz25_fim();
END
$caso$;
