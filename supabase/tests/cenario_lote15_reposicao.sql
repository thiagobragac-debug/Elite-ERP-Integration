-- Lote 15 (G11): a reposição usa a mesma regra do painel do estoque. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + 20270505120000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  forn uuid := '14e4d05e-9501-4533-b636-b9ab6d93cc47';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  adm text;
  fa uuid; da uuid; dt uuid; so_faz uuid; terc uuid; canc uuid; duplo uuid; emb uuid; ponto uuid; comum uuid; folgado uuid;
  s1 uuid; s2 uuid; nova uuid; r record; msg text; rel text; falhas int; antes int;
BEGIN
  adm := json_build_object('sub', u1, 'role', 'authenticated')::text;
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  PERFORM set_config('request.jwt.claims', adm, true);
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ15 A') RETURNING id INTO fa;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZ15 DA', 'ativo') RETURNING id INTO da;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status, de_terceiros, proprietario_nome) VALUES (t, fa, 'ZZ15 DT', 'ativo', true, 'ZZ15 Dono') RETURNING id INTO dt;
  antes := (get_inventory_dashboard_stats(t, fa) ->> 'itens_ruptura')::int;   -- produtos que o tenant já tinha
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo) VALUES (t, 'ZZ15 1 so na fazenda', 'kg', true, 'produto', 0) RETURNING id INTO so_faz;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo) VALUES (t, 'ZZ15 2 terceiros', 'kg', true, 'produto', 50) RETURNING id INTO terc;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo) VALUES (t, 'ZZ15 3 pedido cancelado', 'kg', true, 'produto', 50) RETURNING id INTO canc;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo) VALUES (t, 'ZZ15 4 fora do pedido', 'kg', true, 'produto', 50) RETURNING id INTO duplo;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo) VALUES (t, 'ZZ15 5 embalagem', 'kg', true, 'produto', 50) RETURNING id INTO emb;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo, ponto_pedido) VALUES (t, 'ZZ15 6 ponto', 'kg', true, 'produto', 10, 20) RETURNING id INTO ponto;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo, estoque_maximo) VALUES (t, 'ZZ15 7 comum', 'kg', true, 'produto', 100, 400) RETURNING id INTO comum;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo) VALUES (t, 'ZZ15 8 folgado', 'kg', true, 'produto', 10) RETURNING id INTO folgado;
  INSERT INTO produto_parametros_fazenda (tenant_id, fazenda_id, produto_id, estoque_minimo) VALUES (t, fa, so_faz, 30), (t, fa, ponto, 100);

  -- saldos: 80 kg de terceiros não são da fazenda
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', fa, 'produto_id', terc, 'deposito_id', dt, 'tipo', 'ENTRADA',
    'quantidade', 80, 'custo_unitario', 0, 'origem_destino', 'Remessa ZZ15', 'data_movimentacao', hoje));
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', fa, 'produto_id', terc, 'deposito_id', da, 'tipo', 'ENTRADA',
    'quantidade', 20, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', hoje));
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', fa, 'produto_id', comum, 'deposito_id', da, 'tipo', 'ENTRADA',
    'quantidade', 60, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', hoje));
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', fa, 'produto_id', ponto, 'deposito_id', da, 'tipo', 'ENTRADA',
    'quantidade', 60, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', hoje));
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', fa, 'produto_id', folgado, 'deposito_id', da, 'tipo', 'ENTRADA',
    'quantidade', 500, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', hoje));

  -- compras em andamento, montadas sem sessão (a alçada do pedido decide a situação só para quem está na tela)
  PERFORM set_config('request.jwt.claims', '', true);
  INSERT INTO solicitacoes_compra (tenant_id, fazenda_id, titulo, status, itens) VALUES (t, fa, 'ZZ15 S1', 'approved', jsonb_build_array(
    jsonb_build_object('produto_id', canc::text, 'quantidade', 100))) RETURNING id INTO s1;
  INSERT INTO pedidos_compra (tenant_id, fazenda_id, fornecedor_id, numero_pedido, valor_total, status, solicitacao_id, itens)
    VALUES (t, fa, forn, 'ZZ15-1', 100, 'cancelled', s1, jsonb_build_array(jsonb_build_object('produto_id', canc::text, 'quantidade', 100)));
  INSERT INTO solicitacoes_compra (tenant_id, fazenda_id, titulo, status, itens) VALUES (t, fa, 'ZZ15 S2', 'approved', jsonb_build_array(
    jsonb_build_object('produto_id', duplo::text, 'quantidade', 100), jsonb_build_object('produto_id', emb::text, 'quantidade', 4, 'embalagem_fator', 25))) RETURNING id INTO s2;
  -- 4 sacos de 25 kg = 100 kg, em aprovação; o outro item da solicitação ainda não virou pedido
  INSERT INTO pedidos_compra (tenant_id, fazenda_id, fornecedor_id, numero_pedido, valor_total, status, solicitacao_id, itens)
    VALUES (t, fa, forn, 'ZZ15-2', 100, 'pending_approval', s2, jsonb_build_array(jsonb_build_object('produto_id', emb::text, 'quantidade', 4, 'embalagem_fator', 25)));
  PERFORM set_config('request.jwt.claims', adm, true);

  SELECT * INTO r FROM fn_reposicao_item(t, fa, so_faz);
  INSERT INTO zz(n, obt, esp) VALUES ('mínimo só da fazenda: gatilho/falta', concat_ws('/', trim_scale(r.gatilho), trim_scale(r.falta)), '30/60');
  SELECT * INTO r FROM fn_reposicao_item(t, fa, terc);
  INSERT INTO zz(n, obt, esp) VALUES ('estoque de terceiros fica fora do saldo: saldo/falta', concat_ws('/', trim_scale(r.saldo), trim_scale(r.falta)), '20/80');
  SELECT * INTO r FROM fn_reposicao_item(t, fa, canc);
  INSERT INTO zz(n, obt, esp) VALUES ('pedido cancelado: a solicitação aprovada volta a contar, em aberto/falta', concat_ws('/', trim_scale(r.em_aberto), trim_scale(r.falta)), '100/0');
  SELECT * INTO r FROM fn_reposicao_item(t, fa, duplo);
  INSERT INTO zz(n, obt, esp) VALUES ('item que não entrou no pedido segue pedido na solicitação', concat_ws('/', trim_scale(r.em_aberto), trim_scale(r.falta)), '100/0');
  SELECT * INTO r FROM fn_reposicao_item(t, fa, emb);
  INSERT INTO zz(n, obt, esp) VALUES ('4 sacos de 25 kg em aprovação = 100 kg a caminho, uma vez só', concat_ws('/', trim_scale(r.em_aberto), trim_scale(r.falta)), '100/0');
  SELECT * INTO r FROM fn_reposicao_item(t, fa, ponto);
  INSERT INTO zz(n, obt, esp) VALUES ('ponto do produto (20) menor que o mínimo da fazenda (100): vale o mínimo', concat_ws('/', trim_scale(r.gatilho), trim_scale(r.falta)), '100/140');
  SELECT * INTO r FROM fn_reposicao_item(t, fa, comum);
  INSERT INTO zz(n, obt, esp) VALUES ('o que já funcionava: mínimo 100, máximo 400, saldo 60', concat_ws('/', trim_scale(r.saldo), trim_scale(r.gatilho), trim_scale(r.alvo), trim_scale(r.falta)), '60/100/400/340');

  nova := gerar_solicitacao_reposicao(t, fa);
  SELECT string_agg(split_part(e ->> 'nome', ' ', 2) || '=' || trim_scale((e ->> 'quantidade')::numeric), ' ' ORDER BY e ->> 'nome')
    INTO msg FROM solicitacoes_compra s, jsonb_array_elements(s.itens) e WHERE s.id = nova AND e ->> 'nome' LIKE 'ZZ15 %';
  INSERT INTO zz(n, obt, esp) VALUES ('solicitação automática: só o que falta mesmo, inclusive o mínimo só da fazenda', msg, '1=60 2=80 6=140 7=340');
  BEGIN PERFORM gerar_solicitacao_reposicao(t, fa); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 30); END;
  INSERT INTO zz(n, obt, esp) VALUES ('pedir de novo não repete a compra', msg, 'Nenhum item desta fazenda prec');
  INSERT INTO zz(n, obt, esp) SELECT 'painel: os 4 da solicitação mais os 3 que já tinham compra a caminho', ((get_inventory_dashboard_stats(t, fa) ->> 'itens_ruptura')::int - antes)::text, '7';

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 15 REPOSICAO: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
