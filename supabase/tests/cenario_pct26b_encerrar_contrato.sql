-- Cenário PCT-26 (pendências) · encerrar contrato e `completed` automático.
-- Rodar DEPOIS do _pct04_preambulo.sql; termina em exceção (rollback de tudo).
-- Ensaio com a migration ainda não aplicada:
--   cat supabase/migrations/20270403100000_pct26b_encerrar_contrato.sql supabase/tests/_pct04_preambulo.sql \
--       supabase/tests/cenario_pct26b_encerrar_contrato.sql > t.sql   (com BEGIN; na primeira linha)
--   npx supabase db query --linked -f t.sql
-- Os dados ZZ26B nascem e morrem na transação.

RESET ROLE;
CREATE FUNCTION public.zz26b_t(p_sql text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE r text;
BEGIN EXECUTE p_sql INTO r; RETURN r; END $$;
GRANT EXECUTE ON FUNCTION public.zz26b_t(text) TO authenticated;

DO $fx$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_c uuid; v_ka uuid; v_kb uuid; v_kc uuid; v_hoje date := public.fn_hoje_tenant();
BEGIN
  INSERT INTO parceiros (tenant_id, nome, is_customer) VALUES (v_t, 'ZZ26B Frigorífico', true) RETURNING id INTO v_c;
  PERFORM set_config('app.decisao_contrato', 'on', true);
  -- A: preço fixo, 200 @, tolerância 5% (mínimo 190 @)
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco, tolerancia_pct)
  VALUES (v_t, v_f, 'ZZ26B-A', 'Venda de Gado (Futuro)', v_c, v_hoje - 30, v_hoje + 30, 60000, 'Boi gordo', 200, '@', 300, 'fixed', 5) RETURNING id INTO v_ka;
  -- B: preço a fixar, 100 @, sem tolerância
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco)
  VALUES (v_t, v_f, 'ZZ26B-B', 'Venda de Gado (Futuro)', v_c, v_hoje - 30, v_hoje + 30, 30000, 'Boi gordo', 100, '@', 300, 'to_fix') RETURNING id INTO v_kb;
  -- C: preço fixo, 100 @, sem tolerância (encerramento manual)
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario, mecanismo_preco)
  VALUES (v_t, v_f, 'ZZ26B-C', 'Venda de Gado (Futuro)', v_c, v_hoje - 30, v_hoje + 30, 30000, 'Boi gordo', 100, '@', 300, 'fixed') RETURNING id INTO v_kc;
  UPDATE contratos SET aprovacao = 'APROVADO', aprovado_por = '4e46f198-1c90-4356-81cd-9a13492ff61c', aprovado_em = now() WHERE id IN (v_ka, v_kb, v_kc);
  PERFORM set_config('app.decisao_contrato', '', true);

  CREATE TABLE public.zz26b_ctx (k text PRIMARY KEY, v text);
  INSERT INTO public.zz26b_ctx VALUES ('c', v_c::text), ('ka', v_ka::text), ('kb', v_kb::text), ('kc', v_kc::text);
  -- romaneios por carcaça: Ra 2.700 kg = 180 @; Rb 150 kg = 10 @; Rc 1.500 kg = 100 @; Rd 1.500 kg = 100 @
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, data, comprador, destino, animais_qtd, status, gta_numero, acerto_data, acerto_base, peso_carcaca_kg, rendimento_real_pct, preco_acerto, valor_bruto, valor_liquido)
  SELECT v_t, v_f, 'ZZ26B-R' || x.n, v_hoje, 'ZZ26B', 'ZZ26B', 5, 'Concluído', 'GTA-ZZ26B-' || x.n, v_hoje, 'CARCACA', x.kg, 52, 300, x.kg / 15 * 300, x.kg / 15 * 300
    FROM (VALUES ('a', 2700), ('b', 150), ('c', 1500), ('d', 1500)) AS x(n, kg);
  INSERT INTO public.zz26b_ctx SELECT 'r' || substr(codigo, 8), id::text FROM romaneios WHERE codigo LIKE 'ZZ26B-R%';
  GRANT SELECT ON public.zz26b_ctx TO authenticated;
END $fx$;

SET LOCAL ROLE authenticated;
SELECT zz04_perfil('{"comercial_pedidos":["read","write","delete"],"bovinocultura_romaneios":["read","write","delete"]}'::jsonb);

DO $a$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_c uuid := zz26b_t('SELECT v FROM zz26b_ctx WHERE k = ''c''')::uuid;
  v_ka uuid := zz26b_t('SELECT v FROM zz26b_ctx WHERE k = ''ka''')::uuid;
  v_kb uuid := zz26b_t('SELECT v FROM zz26b_ctx WHERE k = ''kb''')::uuid;
  v_kc uuid := zz26b_t('SELECT v FROM zz26b_ctx WHERE k = ''kc''')::uuid;
  v_ra uuid := zz26b_t('SELECT v FROM zz26b_ctx WHERE k = ''ra''')::uuid;
  v_rb uuid := zz26b_t('SELECT v FROM zz26b_ctx WHERE k = ''rb''')::uuid;
  v_rc uuid := zz26b_t('SELECT v FROM zz26b_ctx WHERE k = ''rc''')::uuid;
  v_rd uuid := zz26b_t('SELECT v FROM zz26b_ctx WHERE k = ''rd''')::uuid;
  j jsonb; v_nb uuid; v_na uuid; r text; v_fx uuid; v_st text; v_mot text; v_ent numeric;
BEGIN
  -- ── automático por entrega, com tolerância (A: 200 @, 5% → mínimo 190 @) ──
  j := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_c, 'numero_nota', 'ZZ26B-1',
        'valor_total', 54000, 'romaneio_id', v_ra, 'contrato_id', v_ka, 'natureza_operacao', 'Venda de Animais'), '[]', '[]');
  v_na := (j->>'id')::uuid;
  SELECT status, volume_entregue INTO v_st, v_ent FROM contratos WHERE id = v_ka;
  PERFORM zz04_log('AUTO: 180 @ de 200 (mínimo 190) o contrato segue vigente', v_st = 'active' AND v_ent = 180, v_st || ' / ' || v_ent);

  j := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_c, 'numero_nota', 'ZZ26B-2',
        'valor_total', 3000, 'romaneio_id', v_rb, 'contrato_id', v_ka, 'natureza_operacao', 'Venda de Animais'), '[]', '[]');
  v_nb := (j->>'id')::uuid;
  SELECT status, volume_entregue, encerramento_motivo INTO v_st, v_ent, v_mot FROM contratos WHERE id = v_ka;
  PERFORM zz04_log('AUTO: 190 @ = mínimo da tolerância fecha o contrato (motivo ENTREGA)', v_st = 'completed' AND v_mot = 'ENTREGA' AND v_ent = 190, v_st || ' / ' || coalesce(v_mot, '-') || ' / ' || v_ent);
  PERFORM zz04_log('AUTO: registrou quando encerrou', (SELECT encerrado_em IS NOT NULL AND encerrado_por IS NULL FROM contratos WHERE id = v_ka));

  PERFORM cancelar_nota_saida(v_nb, 'ZZ26B cancelamento de teste');
  SELECT status, encerramento_motivo INTO v_st, v_mot FROM contratos WHERE id = v_ka;
  PERFORM zz04_log('AUTO: cancelar a nota reabre o contrato fechado por entrega', v_st = 'active' AND v_mot IS NULL, v_st || ' / ' || coalesce(v_mot, '-'));
  PERFORM zz04_log('AUTO: ao reabrir some o registro de encerramento', (SELECT encerrado_em IS NULL AND encerramento_obs IS NULL FROM contratos WHERE id = v_ka));

  -- ── preço a fixar (B: 100 @) só fecha com o entregue fixado ──
  j := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_c, 'numero_nota', 'ZZ26B-3',
        'valor_total', 30000, 'romaneio_id', v_rc, 'contrato_id', v_kb, 'natureza_operacao', 'Venda de Animais'), '[]', '[]');
  SELECT status, volume_entregue INTO v_st, v_ent FROM contratos WHERE id = v_kb;
  PERFORM zz04_log('FIXAR: 100 @ entregues sem fixação: o contrato a fixar segue vigente', v_st = 'active' AND v_ent = 100, v_st || ' / ' || v_ent);
  r := zz04_tenta(format($q$INSERT INTO contratos_fixacoes (tenant_id, contrato_id, data_fixacao, quantidade, preco_unitario) VALUES (%L, %L, current_date, 60, 310)$q$, v_t, v_kb));
  PERFORM zz04_log('FIXAR: fixar 60 @ é aceito', r = 'OK', r);
  PERFORM zz04_log('FIXAR: 60 de 100 fixados: segue vigente', (SELECT status FROM contratos WHERE id = v_kb) = 'active');
  r := zz04_tenta(format($q$INSERT INTO contratos_fixacoes (tenant_id, contrato_id, data_fixacao, quantidade, preco_unitario) VALUES (%L, %L, current_date, 40, 312)$q$, v_t, v_kb));
  PERFORM zz04_log('FIXAR: fixar os 40 @ restantes é aceito', r = 'OK', r);
  SELECT status, encerramento_motivo INTO v_st, v_mot FROM contratos WHERE id = v_kb;
  PERFORM zz04_log('FIXAR: entregue e fixado por inteiro fecha o contrato (ENTREGA)', v_st = 'completed' AND v_mot = 'ENTREGA', v_st || ' / ' || coalesce(v_mot, '-'));
  r := zz04_tenta(format($q$DELETE FROM contratos_fixacoes WHERE id = (SELECT id FROM contratos_fixacoes WHERE contrato_id = %L ORDER BY quantidade LIMIT 1)$q$, v_kb));
  PERFORM zz04_log('FIXAR: remover uma fixação é aceito', r = 'OK', r);
  SELECT status, encerramento_motivo INTO v_st, v_mot FROM contratos WHERE id = v_kb;
  PERFORM zz04_log('FIXAR: remover fixação reabre o contrato fechado por entrega', v_st = 'active' AND v_mot IS NULL, v_st || ' / ' || coalesce(v_mot, '-'));

  -- ── encerramento manual (C: 100 @) ──
  r := zz04_tenta(format($q$SELECT contrato_encerrar(%L, 'abc')$q$, v_kc));
  PERFORM zz04_log('MANUAL: motivo curto é recusado', r ILIKE '%motivo%', r);
  r := zz04_tenta(format($q$UPDATE contratos SET status = 'completed' WHERE id = %L$q$, v_kc));
  PERFORM zz04_log('MANUAL: UPDATE direto do status para completed é recusado', r ILIKE '%Encerrar contrato%', r);
  r := zz04_tenta(format($q$SELECT contrato_encerrar(%L, 'Cliente desistiu do lote')$q$, v_kc));
  PERFORM zz04_log('MANUAL: encerrar com motivo é aceito', r = 'OK', r);
  SELECT status, encerramento_motivo INTO v_st, v_mot FROM contratos WHERE id = v_kc;
  PERFORM zz04_log('MANUAL: contrato fica completed (MANUAL) com motivo e autor',
    v_st = 'completed' AND v_mot = 'MANUAL' AND (SELECT encerramento_obs = 'Cliente desistiu do lote' AND encerrado_por IS NOT NULL FROM contratos WHERE id = v_kc), v_st || ' / ' || coalesce(v_mot, '-'));
  r := zz04_tenta(format($q$SELECT contrato_encerrar(%L, 'Encerrar de novo')$q$, v_kc));
  PERFORM zz04_log('MANUAL: encerrar duas vezes é recusado', r ILIKE '%já está encerrado%', r);
  r := zz04_tenta(format($q$SELECT registrar_nota_saida(jsonb_build_object('tenant_id', %L, 'fazenda_id', %L, 'cliente_id', %L, 'numero_nota', 'ZZ26B-4', 'valor_total', 30000, 'romaneio_id', %L, 'contrato_id', %L, 'natureza_operacao', 'Venda de Animais'), '[]', '[]')$q$, v_t, v_f, v_c, v_rd, v_kc));
  PERFORM zz04_log('MANUAL: contrato encerrado à mão não recebe nota', r ILIKE '%foi encerrado%', r);
  r := zz04_tenta(format($q$UPDATE contratos SET status = 'active' WHERE id = %L$q$, v_kc));
  PERFORM zz04_log('MANUAL: UPDATE direto para reabrir é recusado', r ILIKE '%Reabrir contrato%', r);
  r := zz04_tenta(format($q$SELECT contrato_reabrir(%L)$q$, v_kc));
  PERFORM zz04_log('MANUAL: reabrir é aceito', r = 'OK' OR r = '', r);
  SELECT status, encerramento_motivo INTO v_st, v_mot FROM contratos WHERE id = v_kc;
  PERFORM zz04_log('MANUAL: reaberto, volta a active sem registro de encerramento', v_st = 'active' AND v_mot IS NULL AND (SELECT encerrado_em IS NULL FROM contratos WHERE id = v_kc));
  r := zz04_tenta(format($q$SELECT contrato_reabrir(%L)$q$, v_kc));
  PERFORM zz04_log('MANUAL: reabrir contrato vigente é recusado', r ILIKE '%já está vigente%', r);
  j := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_c, 'numero_nota', 'ZZ26B-5',
        'valor_total', 30000, 'romaneio_id', v_rd, 'contrato_id', v_kc, 'natureza_operacao', 'Venda de Animais'), '[]', '[]');
  PERFORM zz04_log('MANUAL: reaberto, o contrato recebe a nota e fecha por entrega (100 de 100 @)', (SELECT status = 'completed' AND encerramento_motivo = 'ENTREGA' FROM contratos WHERE id = v_kc));
END $a$;

-- ── perfis e privilégios ──
DO $p$
DECLARE v_kb uuid := zz26b_t('SELECT v FROM zz26b_ctx WHERE k = ''kb''')::uuid; r text;
BEGIN
  PERFORM zz04_perfil('{"comercial_pedidos":["read"]}'::jsonb);
  r := zz04_tenta(format($q$SELECT contrato_encerrar(%L, 'Perfil só de leitura')$q$, v_kb));
  PERFORM zz04_log('PERFIL: só leitura não encerra', r ILIKE '%Acesso Negado%', r);
  r := zz04_tenta(format($q$SELECT contrato_reabrir(%L)$q$, v_kb));
  PERFORM zz04_log('PERFIL: só leitura não reabre', r ILIKE '%Acesso Negado%' OR r ILIKE '%já está vigente%', r);
  PERFORM zz04_perfil('{"comercial_pedidos":["read","write","delete"]}'::jsonb);
END $p$;

RESET ROLE;
SELECT zz04_log('GRANT: anon não executa contrato_encerrar/contrato_reabrir',
  NOT has_function_privilege('anon', 'public.contrato_encerrar(uuid,text)', 'execute') AND NOT has_function_privilege('anon', 'public.contrato_reabrir(uuid)', 'execute'));
SELECT zz04_log('GRANT: authenticated executa as duas ações',
  has_function_privilege('authenticated', 'public.contrato_encerrar(uuid,text)', 'execute') AND has_function_privilege('authenticated', 'public.contrato_reabrir(uuid)', 'execute'));
SELECT zz04_log('GRANT: o recálculo interno não é chamável por authenticated',
  NOT has_function_privilege('authenticated', 'public.fn_contrato_recalcular_entrega(uuid)', 'execute'));
SELECT zz04_log('GUARDA: função do recálculo mantém search_path',
  (SELECT bool_and(proconfig::text LIKE '%search_path%') FROM pg_proc WHERE proname IN ('fn_contrato_recalcular_entrega','contrato_encerrar','contrato_reabrir','trg_contratos_encerramento','trg_nota_contrato_nao_encerrado','trg_contrato_fixacao_recalcula')));
SELECT zz04_log('GUARDA: contrato_encerrar mantém a marca de fazenda e o módulo',
  (SELECT prosrc LIKE '%pct05-fazenda%' AND prosrc LIKE '%fn_pode_modulo%' FROM pg_proc WHERE proname = 'contrato_encerrar'));

SELECT zz04_fim();
