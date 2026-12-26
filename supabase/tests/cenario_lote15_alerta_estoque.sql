-- Lote 15 (igual ao G11): o aviso diário conta o mínimo definido só na fazenda e ignora depósito de terceiros.
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + 20270505210000 (se não aplicada) + este arquivo.
-- O RAISE do fim desfaz tudo. Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  fa uuid; da uuid; dt uuid; so_faz uuid; terc uuid; cheio uuid; antes int; rel text; falhas int;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  DELETE FROM push_subscriptions WHERE user_id = u1;
  INSERT INTO push_subscriptions (tenant_id, user_id, endpoint, p256dh, auth) VALUES (t, u1, 'https://exemplo.invalid/zz15', 'x', 'y');
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ15 A') RETURNING id INTO fa;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZ15 DA', 'ativo') RETURNING id INTO da;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status, de_terceiros, proprietario_nome) VALUES (t, fa, 'ZZ15 DT', 'ativo', true, 'ZZ15 Dono') RETURNING id INTO dt;
  SELECT COALESCE((SELECT substring(corpo FROM '(\d+) produtos? abaixo')::int FROM fn_alertas_operacionais_push() WHERE user_id = u1), 0) INTO antes;

  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo) VALUES (t, 'ZZ15 so na fazenda', 'kg', true, 'produto', 0) RETURNING id INTO so_faz;
  INSERT INTO produto_parametros_fazenda (tenant_id, fazenda_id, produto_id, estoque_minimo) VALUES (t, fa, so_faz, 30);
  SELECT COALESCE((SELECT substring(corpo FROM '(\d+) produtos? abaixo')::int FROM fn_alertas_operacionais_push() WHERE user_id = u1), 0) INTO falhas;
  INSERT INTO zz(n, obt, esp) VALUES ('mínimo só da fazenda entra no aviso', (falhas - antes)::text, '1');

  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo) VALUES (t, 'ZZ15 terceiros', 'kg', true, 'produto', 50) RETURNING id INTO terc;
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', fa, 'produto_id', terc, 'deposito_id', dt, 'tipo', 'ENTRADA',
    'quantidade', 80, 'custo_unitario', 0, 'origem_destino', 'Remessa ZZ15', 'data_movimentacao', hoje));
  SELECT COALESCE((SELECT substring(corpo FROM '(\d+) produtos? abaixo')::int FROM fn_alertas_operacionais_push() WHERE user_id = u1), 0) INTO falhas;
  INSERT INTO zz(n, obt, esp) VALUES ('saldo de terceiros não cobre o mínimo', (falhas - antes)::text, '2');

  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, tipo, estoque_minimo) VALUES (t, 'ZZ15 cheio', 'kg', true, 'produto', 50) RETURNING id INTO cheio;
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', fa, 'produto_id', cheio, 'deposito_id', da, 'tipo', 'ENTRADA',
    'quantidade', 80, 'custo_unitario', 2, 'origem_destino', 'Compra sem NF', 'data_movimentacao', hoje));
  SELECT COALESCE((SELECT substring(corpo FROM '(\d+) produtos? abaixo')::int FROM fn_alertas_operacionais_push() WHERE user_id = u1), 0) INTO falhas;
  INSERT INTO zz(n, obt, esp) VALUES ('produto com saldo não entra', (falhas - antes)::text, '2');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp),
         string_agg(CASE WHEN obt IS NOT DISTINCT FROM esp THEN 'ok    ' ELSE 'FALHA ' END || n || ' => ' || COALESCE(obt, 'nulo')
                    || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || esp || ')' ELSE '' END, E'\n' ORDER BY k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'LOTE 15 aviso de estoque: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
