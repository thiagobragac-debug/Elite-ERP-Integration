-- Cenário PCT-26 (decisão do dono) · multa só fora da faixa, sobre o que passou da faixa.
-- Rodar DEPOIS do _pct04_preambulo.sql; termina em exceção (rollback de tudo).
-- Ensaio: BEGIN; + migrations 20270407100000 + _pct04_preambulo.sql + este arquivo, via
--   npx supabase db query --linked -f t.sql
RESET ROLE;
DO $fx$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_c uuid; v_k uuid; v_hoje date := public.fn_hoje_tenant();
BEGIN
  INSERT INTO parceiros (tenant_id, nome, is_customer) VALUES (v_t, 'ZZ26C Comprador', true) RETURNING id INTO v_c;
  PERFORM set_config('app.decisao_contrato', 'on', true);
  -- 300 @, R$ 300/@, tolerância 5% (faixa 285–315), multa 2%, janela já vencida
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, data_inicio, data_fim, entrega_inicio, entrega_fim,
                         valor_total, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco, tolerancia_pct, multa_pct)
  VALUES (v_t, v_f, 'ZZ26C-A', 'Venda de Gado (Futuro)', v_c, v_hoje - 60, v_hoje - 1, v_hoje - 40, v_hoje - 1,
          90000, 'Boi gordo', 300, '@', 300, 'fixed', 5, 2) RETURNING id INTO v_k;
  CREATE TABLE public.zz26c_ctx (k text PRIMARY KEY, v text);
  INSERT INTO public.zz26c_ctx VALUES ('k', v_k::text);
  GRANT SELECT ON public.zz26c_ctx TO authenticated;
END $fx$;

SET LOCAL ROLE authenticated;
SELECT zz04_perfil('{"comercial_pedidos":["read","write","delete"]}'::jsonb);

DO $a$
DECLARE
  v_k uuid := (SELECT v FROM zz26c_ctx WHERE k = 'k')::uuid;
  j jsonb;
BEGIN
  -- a coluna é mantida pelo banco; para o ensaio fixa-se o valor como dono da tabela
  PERFORM public.zz04_adm(format('UPDATE contratos SET volume_entregue = 290 WHERE id = %L', v_k));
  j := contrato_situacao_entrega(v_k);
  PERFORM zz04_log('290 de 300 (faixa 285–315): dentro da faixa', (j->>'dentro_da_faixa')::boolean AND (j->>'minimo')::numeric = 285 AND (j->>'maximo')::numeric = 315, j::text);
  PERFORM zz04_log('290: sem alerta de janela e sem multa', NOT (j->>'janela_vencida')::boolean AND j->'multa_estimada' = 'null'::jsonb AND (j->>'falta_fora_da_faixa')::numeric = 0, j::text);

  PERFORM public.zz04_adm(format('UPDATE contratos SET volume_entregue = 285 WHERE id = %L', v_k));
  j := contrato_situacao_entrega(v_k);
  PERFORM zz04_log('285 (limite da faixa): cumprido, sem multa', (j->>'dentro_da_faixa')::boolean AND j->'multa_estimada' = 'null'::jsonb, j::text);

  PERFORM public.zz04_adm(format('UPDATE contratos SET volume_entregue = 280 WHERE id = %L', v_k));
  j := contrato_situacao_entrega(v_k);
  PERFORM zz04_log('280: fora da faixa, saldo 20 @ mas só 5 @ passaram da faixa', NOT (j->>'dentro_da_faixa')::boolean AND (j->>'saldo')::numeric = 20 AND (j->>'falta_fora_da_faixa')::numeric = 5, j::text);
  PERFORM zz04_log('280: multa = 5 × 300 × 2% = R$ 30,00 (não 20 × 300 × 2% = 120)', (j->>'multa_estimada')::numeric = 30.00, j::text);

  PERFORM public.zz04_adm(format('UPDATE contratos SET volume_entregue = 200 WHERE id = %L', v_k));
  j := contrato_situacao_entrega(v_k);
  PERFORM zz04_log('200: 85 @ fora da faixa, multa = 85 × 300 × 2% = R$ 510,00', (j->>'falta_fora_da_faixa')::numeric = 85 AND (j->>'multa_estimada')::numeric = 510.00, j::text);

  PERFORM public.zz04_adm(format('UPDATE contratos SET volume_entregue = 320 WHERE id = %L', v_k));
  j := contrato_situacao_entrega(v_k);
  PERFORM zz04_log('320 (acima da faixa): saldo 0, sem multa', (j->>'saldo')::numeric = 0 AND j->'multa_estimada' = 'null'::jsonb, j::text);

  PERFORM public.zz04_adm(format('UPDATE contratos SET volume_entregue = 200, entrega_fim = fn_hoje_tenant() + 5 WHERE id = %L', v_k));
  j := contrato_situacao_entrega(v_k);
  PERFORM zz04_log('janela ainda aberta: sem alerta e sem multa', NOT (j->>'janela_vencida')::boolean AND j->'multa_estimada' = 'null'::jsonb, j::text);

  PERFORM zz04_log('contrato inexistente devolve nulo', contrato_situacao_entrega('00000000-0000-0000-0000-000000000000') IS NULL);
END $a$;

RESET ROLE;
SELECT zz04_log('GRANT: anon não executa contrato_situacao_entrega', NOT has_function_privilege('anon', 'public.contrato_situacao_entrega(uuid)', 'execute'));
SELECT zz04_log('GRANT: authenticated executa', has_function_privilege('authenticated', 'public.contrato_situacao_entrega(uuid)', 'execute'));
SELECT zz04_log('GUARDA: INVOKER e search_path fixo', (SELECT NOT prosecdef AND proconfig::text LIKE '%search_path%' FROM pg_proc WHERE proname = 'contrato_situacao_entrega'));

SELECT zz04_fim();
