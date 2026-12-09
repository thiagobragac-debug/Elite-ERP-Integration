-- PCT-04 / FIN-13, EST-12, COM-11: leitura por módulo. Rodar depois do _pct04_preambulo.sql.
-- Compara o que o perfil simulado enxerga (com RLS) com o que existe de fato (contagem como dono).
DO $prep$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM zz04_adm(format($q$INSERT INTO parceiros (id, tenant_id, nome, is_customer, status) VALUES ('00000000-0000-4000-8000-0000000000f1', %L, 'ZZ04 Cliente', true, 'ATIVO')$q$, v_t));
  PERFORM zz04_adm(format($q$INSERT INTO pedidos_venda (numero_pedido, cliente_id, quantidade, unidade, valor_total, data_pedido, status, tenant_id, fazenda_id)
      VALUES ('ZZ04-P1', '00000000-0000-4000-8000-0000000000f1', 1, 'cab', 1000, current_date, 'pending', %L, %L)$q$, v_t, v_f));
  PERFORM zz04_adm(format($q$INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, centro_custo) VALUES (%L, %L, 'ZZ04 frota', 100, current_date, 'PENDENTE', 'Frota: ZZ04')$q$, v_t, v_f));
  PERFORM zz04_adm(format($q$INSERT INTO contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status) VALUES (%L, %L, '00000000-0000-4000-8000-0000000000f1', 'ZZ04 receber', 200, current_date, 'PENDENTE')$q$, v_t, v_f));
END $prep$;

DO $caso$
BEGIN
  ----------------------------------------------------------------- só Bovinocultura (o peão)
  PERFORM zz04_perfil('{"bovinocultura":["read","write"]}');
  -- Bovinocultura inclui Compra de animais e Romaneios: títulos de origem (compra_id/romaneio_id) são lidos por desenho.
  PERFORM zz04_ve('FIN-13 só Bovinocultura: não lê contas a pagar avulsas', 'contas_pagar', 'nada',
    'tenant_id = ''95f3aceb-a6ea-4654-b2c4-95e219f048d3'' AND compra_id IS NULL AND nota_entrada_id IS NULL AND lower(coalesce(centro_custo,'''')) NOT LIKE ''frota%''');
  PERFORM zz04_ve('FIN-13 só Bovinocultura: lê só os títulos da compra de animais', 'contas_pagar', 'algo');
  PERFORM zz04_ve('FIN-13 só Bovinocultura: não lê contas a receber avulsas', 'contas_receber', 'nada',
    'tenant_id = ''95f3aceb-a6ea-4654-b2c4-95e219f048d3'' AND romaneio_id IS NULL AND lower(coalesce(centro_custo,'''')) NOT LIKE ''frota%''');
  PERFORM zz04_ve('FIN-13 só Bovinocultura: não lê saldo bancário', 'contas_bancarias', 'nada');
  PERFORM zz04_ve('FIN-13 só Bovinocultura: não lê pedidos de venda', 'pedidos_venda', 'nada');
  PERFORM zz04_ve('COM-11 só Bovinocultura: lê notas de entrada (compra de animais usa nota)', 'notas_entrada', 'tudo');
  PERFORM zz04_ve('EST-12 só Bovinocultura: não lê contagens de inventário', 'auditorias_estoque', 'nada', 'true');
  PERFORM zz04_ve('EST-12 só Bovinocultura: continua lendo produtos (cadastro)', 'produtos', 'tudo');
  PERFORM zz04_ve('EST-12 só Bovinocultura: continua lendo saldos e razão (Sanidade/Nutrição)', 'saldos_estoque', 'tudo');
  PERFORM zz04_ve('EST-12 só Bovinocultura: continua lendo o razão de movimentações', 'movimentacoes_estoque', 'tudo');
  PERFORM zz04_espera('FIN-13 só Bovinocultura: saldo bancário consolidado pela RPC é recusado',
    $q$SELECT get_total_bank_balance('95f3aceb-a6ea-4654-b2c4-95e219f048d3')$q$, false, 'saldo bancário');
  PERFORM zz04_espera('FIN-13 só Bovinocultura: fluxo de caixa pela RPC é recusado',
    $q$SELECT calculate_cash_flow_summary('95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)$q$, false, 'fluxo de caixa');
  PERFORM zz04_espera('FIN-13 só Bovinocultura: resumo financeiro pela RPC é recusado',
    $q$SELECT * FROM get_finance_summary('contas_pagar', '95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)$q$, false, 'resumo financeiro');
  PERFORM zz04_espera('FIN-13 só Bovinocultura: lançar pesagem/animal segue permitido (escrita não mudou)',
    $q$UPDATE animais SET tenant_id = tenant_id WHERE false$q$, true);

  ----------------------------------------------------------------- só Sanidade (sem compra/romaneio)
  PERFORM zz04_perfil('{"bovinocultura_sanidade":["read","write"]}');
  PERFORM zz04_ve('FIN-13 só Sanidade: não lê nenhum título a pagar', 'contas_pagar', 'nada');
  PERFORM zz04_ve('FIN-13 só Sanidade: não lê nenhum título a receber', 'contas_receber', 'nada');
  PERFORM zz04_ve('COM-11 só Sanidade: não lê notas de entrada', 'notas_entrada', 'nada');
  PERFORM zz04_ve('EST-12 só Sanidade (chave de tela): lê produtos', 'produtos', 'tudo');
  PERFORM zz04_ve('EST-12 só Sanidade (chave de tela): lê saldos', 'saldos_estoque', 'tudo');
  PERFORM zz04_ve('COM-11 só Sanidade (chave de tela): lê fornecedores/parceiros', 'parceiros', 'tudo');

  ----------------------------------------------------------------- só Compras > Pedidos (chave de tela)
  PERFORM zz04_perfil('{"compras_pedidos":["read","write"]}');
  PERFORM zz04_ve('COM-11 só compras_pedidos: lê parceiros', 'parceiros', 'tudo');
  PERFORM zz04_ve('COM-11 só compras_pedidos: lê notas de entrada', 'notas_entrada', 'tudo');
  PERFORM zz04_ve('FIN-13 só compras_pedidos: não lê contas a receber', 'contas_receber', 'nada');

  ----------------------------------------------------------------- Financeiro
  PERFORM zz04_perfil('{"financeiro":["read","write"]}');
  PERFORM zz04_ve('FIN-13 Financeiro: lê todos os títulos a pagar', 'contas_pagar', 'tudo');
  PERFORM zz04_ve('FIN-13 Financeiro: lê todos os títulos a receber', 'contas_receber', 'tudo');
  PERFORM zz04_ve('FIN-13 Financeiro: lê as contas bancárias', 'contas_bancarias', 'tudo');
  PERFORM zz04_ve('COM-11 Financeiro: lê as notas de entrada (origem dos títulos)', 'notas_entrada', 'tudo');
  PERFORM zz04_ve('COM-11 Financeiro: lê parceiros', 'parceiros', 'tudo');
  PERFORM zz04_ve('FIN-13 Financeiro sem Vendas: não lê pedidos de venda', 'pedidos_venda', 'nada');
  PERFORM zz04_ve('EST-12 Financeiro: lê o cadastro de produtos', 'produtos', 'tudo');
  PERFORM zz04_ve('EST-12 Financeiro sem Estoque: não lê saldos', 'saldos_estoque', 'nada');
  PERFORM zz04_espera('FIN-13 Financeiro: saldo bancário consolidado funciona',
    $q$SELECT get_total_bank_balance('95f3aceb-a6ea-4654-b2c4-95e219f048d3')$q$, true);
  PERFORM zz04_espera('FIN-13 Financeiro: fluxo de caixa funciona',
    $q$SELECT calculate_cash_flow_summary('95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)$q$, true);

  ----------------------------------------------------------------- Vendas
  PERFORM zz04_perfil('{"comercial":["read","write"]}');
  PERFORM zz04_ve('FIN-13 Vendas: lê os pedidos de venda', 'pedidos_venda', 'tudo');
  PERFORM zz04_ve('FIN-13 Vendas: lê contas a receber (carteira do cliente)', 'contas_receber', 'tudo');
  PERFORM zz04_ve('FIN-13 Vendas: NÃO lê contas a pagar', 'contas_pagar', 'nada');
  PERFORM zz04_ve('FIN-13 Vendas: NÃO lê contas bancárias', 'contas_bancarias', 'nada');
  PERFORM zz04_ve('COM-11 Vendas: lê parceiros (clientes)', 'parceiros', 'tudo');
  PERFORM zz04_ve('COM-11 Vendas: NÃO lê notas de entrada', 'notas_entrada', 'nada');
  PERFORM zz04_espera('FIN-13 Vendas: crédito do cliente (verificar_credito_cliente) funciona',
    $q$SELECT verificar_credito_cliente('00000000-0000-4000-8000-0000000000f1', 100)$q$, true);

  ----------------------------------------------------------------- Frota
  PERFORM zz04_perfil('{"frota":["read","write"]}');
  PERFORM zz04_ve('FIN-13 Frota: lê só os títulos do centro de custo Frota', 'contas_pagar', 'algo');
  PERFORM zz04_ve('FIN-13 Frota: título de Frota visível', 'contas_pagar', 'tudo', 'tenant_id = ''95f3aceb-a6ea-4654-b2c4-95e219f048d3'' AND centro_custo = ''Frota: ZZ04''');
  PERFORM zz04_ve('FIN-13 Frota: NÃO lê contas bancárias', 'contas_bancarias', 'nada');

  ----------------------------------------------------------------- Compras
  PERFORM zz04_perfil('{"compras":["read","write"]}');
  PERFORM zz04_ve('COM-11 Compras: lê as notas de entrada', 'notas_entrada', 'tudo');
  PERFORM zz04_ve('COM-11 Compras: lê parceiros (fornecedores)', 'parceiros', 'tudo');
  PERFORM zz04_ve('FIN-13 Compras: NÃO lê títulos de Frota nem avulsos', 'contas_pagar', 'algo');
  PERFORM zz04_ve('FIN-13 Compras: NÃO lê pedidos de venda', 'pedidos_venda', 'nada');

  ----------------------------------------------------------------- Mercado (sem módulo de dados)
  PERFORM zz04_perfil('{"mercado":["read"]}');
  PERFORM zz04_ve('COM-11 só Mercado: não lê parceiros', 'parceiros', 'nada');
  PERFORM zz04_ve('EST-12 só Mercado: não lê produtos', 'produtos', 'nada');
  PERFORM zz04_ve('EST-12 só Mercado: não lê o razão', 'movimentacoes_estoque', 'nada');
  PERFORM zz04_ve('FIN-13 só Mercado: não lê pedidos de venda', 'pedidos_venda', 'nada');

  ----------------------------------------------------------------- Estoque
  PERFORM zz04_perfil('{"logistica":["read"]}');
  PERFORM zz04_ve('EST-12 Estoque (leitura): lê saldos', 'saldos_estoque', 'tudo');
  PERFORM zz04_ve('EST-12 Estoque (leitura): lê o razão', 'movimentacoes_estoque', 'tudo');
  PERFORM zz04_ve('EST-12 Estoque (leitura): NÃO lê contas a pagar', 'contas_pagar', 'nada');
  PERFORM zz04_espera('EST-12 Estoque: indicadores do estoque pela RPC funcionam',
    $q$SELECT get_total_inventory_value('95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)$q$, true);
  PERFORM zz04_perfil('{"bovinocultura":["read"]}');
  PERFORM zz04_espera('EST-12 só Bovinocultura: indicadores do estoque pela RPC são recusados',
    $q$SELECT get_total_inventory_value('95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)$q$, false, 'valor do estoque');

  ----------------------------------------------------------------- Administrador do tenant continua vendo tudo
  PERFORM zz04_adm($q$UPDATE profiles SET role = 'ADMIN' WHERE id = '4e46f198-1c90-4356-81cd-9a13492ff61c'$q$);
  PERFORM zz04_ve('Administrador do tenant: lê contas a pagar', 'contas_pagar', 'tudo');
  PERFORM zz04_ve('Administrador do tenant: lê o razão', 'movimentacoes_estoque', 'tudo');

  PERFORM zz04_fim();
END $caso$;
