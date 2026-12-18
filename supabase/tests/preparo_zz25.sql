-- PCT-25: preparo dos dados ZZ25 para o teste de tela com perfil operador (sem approve). Idempotente: reexecutar não duplica.
-- Tenant Elite Agro. Cria: pedido ZZ25-OC2, compra ZZ25G-1 (via RPC, nota ZZ25G-1), limite de nota sem pedido (R$ 1.000) e período 2026-10 FECHADO.
-- Rodar limpar_zz25.sql ao fim. Fornecedor/produto ZZA8 já existem no tenant.
DO $t$
DECLARE T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  forn uuid := '8c05f59a-9ee7-4c90-8d6a-286ebfacd8a0'; v_id uuid := gen_random_uuid(); v_an jsonb;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pedidos_compra WHERE tenant_id = T AND numero_pedido = 'ZZ25-OC2') THEN
    INSERT INTO pedidos_compra (tenant_id, fazenda_id, fornecedor_id, numero_pedido, status, frete_valor, itens)
    VALUES (T, F, forn, 'ZZ25-OC2', 'ordered', 0,
      '[{"nome":"ZZA8 RACAO ENGORDA","tipo":"produto","total":6000,"unidade":"kg","desconto":0,"produto_id":"030247ed-a5fb-4b61-948b-c9f6317da207","quantidade":100,"preco_unitario":60,"despesa_adicional":0,"is_storable":true}]'::jsonb);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM lotes_compra WHERE tenant_id = T AND nota_fiscal = 'ZZ25G-1') THEN
    SELECT jsonb_agg(jsonb_build_object('brinco','ZZ25G-'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA'))
      INTO v_an FROM generate_series(1,10) i;
    PERFORM rpc_registrar_compra_animais(T,
      jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',forn,'data_compra','2026-10-12','quantidade_cabecas',10,'nota_fiscal','ZZ25G-1','valor_total',36000,'peso_total_kg',3000,'forma_negociacao','KG','preco_negociado',12,'preco_arroba',360,'base_peso','DESTINO'),
      v_an,
      jsonb_build_object('fazenda_id',F,'fornecedor_id',forn,'numero_nota','ZZ25G-1','data_emissao','2026-10-12','data_entrada','2026-10-12','valor_liquido',36000,'valor_total',36000),
      jsonb_build_array(jsonb_build_object('fazenda_id',F,'fornecedor_id',forn,'descricao','ZZ25G p1','valor_total',36000,'data_vencimento','2026-11-12','parcela_num',1,'parcela_total',1)));
  END IF;
  UPDATE tenants SET settings = coalesce(settings,'{}'::jsonb) || '{"compras_nota_sem_pedido_ate":"1000"}'::jsonb WHERE id = T;
  -- o período só fecha DEPOIS do registro da compra (a nota de outubro precisa entrar antes)
  IF NOT EXISTS (SELECT 1 FROM periodos_contabeis WHERE tenant_id = T AND fazenda_id IS NULL AND ano = 2026 AND mes = 10) THEN
    INSERT INTO periodos_contabeis (tenant_id, ano, mes, status) VALUES (T, 2026, 10, 'FECHADO');
  ELSE
    UPDATE periodos_contabeis SET status = 'FECHADO' WHERE tenant_id = T AND fazenda_id IS NULL AND ano = 2026 AND mes = 10;
  END IF;
END $t$;
SELECT (SELECT count(*) FROM pedidos_compra WHERE numero_pedido = 'ZZ25-OC2') pedido,
       (SELECT count(*) FROM lotes_compra WHERE nota_fiscal = 'ZZ25G-1') compra,
       (SELECT count(*) FROM animais WHERE brinco LIKE 'ZZ25G-%') animais,
       (SELECT settings->>'compras_nota_sem_pedido_ate' FROM tenants WHERE id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3') limite,
       (SELECT status FROM periodos_contabeis WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' AND ano = 2026 AND mes = 10) periodo;
