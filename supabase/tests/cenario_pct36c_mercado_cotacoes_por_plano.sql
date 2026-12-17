-- Cenario MER-15. Rodar depois da migration 20270315100000, dentro de transacao que termina em RAISE EXCEPTION.
-- Nao traz BEGIN/ROLLBACK: nunca rodar direto.
CREATE TEMP TABLE _r(k text, ok boolean, d text) ON COMMIT DROP;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_tot int; v_vis int; v_ind int; v_admin boolean;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  SELECT count(*) INTO v_tot FROM public.market_quotes;
  SELECT count(DISTINCT indicator) INTO v_ind FROM public.market_quotes;
  -- chave desligada (padrao): tudo visivel
  INSERT INTO _r VALUES ('M1 desligada: serie inteira visivel', (SELECT count(*) FROM public.market_quotes WHERE public.fn_mercado_cotacao_visivel(indicator, date)) = v_tot, v_tot::text);
  UPDATE public.mercado_fonte SET restringe_por_plano = true WHERE id;
  -- o usuario de teste pode ser SAAS_ADMIN: vira usuario comum so dentro desta transacao
  UPDATE public.profiles SET role = 'USER' WHERE id = '4e46f198-1c90-4356-81cd-9a13492ff61c' AND role = 'SAAS_ADMIN';
  v_admin := COALESCE(auth_helpers.is_saas_admin(), false);
  -- plano sem Mercado e usuario comum
  UPDATE public.tenants SET plano = 'Plano Cria' WHERE id = T;
  IF v_admin THEN
    INSERT INTO _r VALUES ('M2 (usuario e admin da plataforma: ve tudo)', (SELECT count(*) FROM public.market_quotes WHERE public.fn_mercado_cotacao_visivel(indicator, date)) = v_tot, 'admin');
  ELSE
    SELECT count(*) INTO v_vis FROM public.market_quotes WHERE public.fn_mercado_cotacao_visivel(indicator, date);
    INSERT INTO _r VALUES ('M2 plano sem Mercado: so a ultima por indicador', v_vis = v_ind, v_vis||' de '||v_tot||' ('||v_ind||' indicadores)');
  END IF;
  UPDATE public.tenants SET plano = 'Plano Engorda' WHERE id = T;
  INSERT INTO _r VALUES ('M3 plano com Mercado: serie inteira', (SELECT count(*) FROM public.market_quotes WHERE public.fn_mercado_cotacao_visivel(indicator, date)) = v_tot, 'ok');
  UPDATE public.tenants SET plano = 'enterprise' WHERE id = T;
  INSERT INTO _r VALUES ('M4 plano sem lista de modulos: serie inteira', (SELECT count(*) FROM public.market_quotes WHERE public.fn_mercado_cotacao_visivel(indicator, date)) = v_tot, 'ok');
  UPDATE public.mercado_fonte SET coleta_ativa = false WHERE id;
  INSERT INTO _r VALUES ('M5 coleta desligada: nada visivel', (SELECT count(*) FROM public.market_quotes WHERE public.fn_mercado_cotacao_visivel(indicator, date)) = 0, 'ok');
END $t$;
DO $t$
DECLARE s text;
BEGIN
  SELECT string_agg((CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END)||' '||k||' - '||coalesce(d,''), E'\n') INTO s FROM _r;
  RAISE EXCEPTION E'ENSAIO (revertido)\n%', s;
END $t$;
