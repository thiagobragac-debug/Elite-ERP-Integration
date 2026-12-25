-- Custeio mais leve (migration 20270509150000): o motor roda uma vez, com os mesmos valores. Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
DO $t$
DECLARE
  T uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a'; F uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710'; U uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  v jsonb; ids uuid[]; pc numeric; ap numeric; cd numeric; n int; motor numeric; soma numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  -- rendimento diferente do padrão, para provar que o valor da fazenda chega à conta
  UPDATE fazendas SET configuracoes = jsonb_set(coalesce(configuracoes, '{}'), '{pecuaria}', coalesce(configuracoes->'pecuaria', '{}') || '{"rendimentoCarcaca":"49.5"}') WHERE id = F;
  v := public.get_dashboard_custeio(T, F, 52, 300, 0);

  SELECT array_agg(DISTINCT a.lote_id) INTO ids FROM animais a
   WHERE a.tenant_id = T AND a.fazenda_id = F AND a.deleted_at IS NULL AND a.lote_id IS NOT NULL AND public.fn_no_rebanho(a.status);
  SELECT sum(x.custo_producao_com_perdas), sum(x.arrobas_produzidas), sum(x.cabeca_dias), count(*) INTO pc, ap, cd, n
    FROM public.fn_resultado_lotes_calc(T, ids, F) x;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n > 0 AND (v->>'lotes_na_conta')::int = n, 'V1 mesmos lotes que o resultado do lote', n::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v->>'arrobas_produzidas')::numeric = round(ap, 3), 'V2 mesmas @ produzidas', ap::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v->>'cabeca_dias')::numeric = round(cd, 0), 'V3 mesmos dias de cabeça', cd::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v->>'custo_cabeca_dia')::numeric = round((pc + (v->>'custos_extra_lotes')::numeric) / cd, 2), 'V4 mesmo custo por cabeça-dia', v->>'custo_cabeca_dia');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((v->>'rendimento_pct')::numeric = 49.5, 'V5 rendimento da fazenda chega à conta', v->>'rendimento_pct');

  -- animal comprado que ainda não chegou fica fora do resultado do lote
  SELECT sum(r.total) INTO motor FROM public.custo_animais_resumo(T, NULL, NULL, F) r WHERE r.lote_id = ANY (ids) AND r.status IS DISTINCT FROM 'A_CHEGAR';
  SELECT sum(x.custo_total_com_perdas) INTO soma FROM public.fn_resultado_lotes_calc(T, ids, F) x;
  INSERT INTO _r(ok,teste,detalhe) VALUES (abs(motor - soma) < 0.05 * n, 'V6 resultado do lote soma o mesmo que o motor', motor || ' x ' || soma);

  INSERT INTO _r(ok,teste,detalhe) SELECT 'plan_cache_mode=force_custom_plan' = ANY (proconfig), 'P1 motor não cai no plano genérico', proconfig::text
    FROM pg_proc WHERE oid = 'public.custo_animais_resumo(uuid,uuid[],uuid,uuid)'::regprocedure;
  INSERT INTO _r(ok,teste,detalhe) SELECT NOT has_function_privilege('authenticated', oid, 'EXECUTE') AND NOT has_function_privilege('anon', oid, 'EXECUTE'), 'P2 função interna fechada para quem usa o sistema', ''
    FROM pg_proc WHERE proname = 'fn_resultado_lotes_das_linhas';
  INSERT INTO _r(ok,teste,detalhe) SELECT prosrc NOT LIKE '%fn_resultado_lotes_calc(%' AND (length(prosrc) - length(replace(prosrc, 'public.custo_animais_resumo(', ''))) = length('public.custo_animais_resumo('), 'P3 o custeio chama o motor uma vez só', ''
    FROM pg_proc WHERE proname = 'get_dashboard_custeio';

  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  BEGIN PERFORM public.get_dashboard_custeio(T, F); INSERT INTO _r(ok,teste,detalhe) VALUES (false, 'S1 estranho não lê o custeio', 'leu');
  EXCEPTION WHEN OTHERS THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true, 'S1 estranho não lê o custeio', left(SQLERRM, 60)); END;
END $t$;
DO $t$ DECLARE v text; BEGIN SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END)||teste||' ['||COALESCE(detalhe,'')||']', E'\n' ORDER BY n) INTO v FROM _r; RAISE EXCEPTION E'ENSAIO custeio mais leve (revertido)\n%', v; END $t$;
