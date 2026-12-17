-- Cenário PCT-33j: lotação com animal sem peso (PNL-04). Rodar DEPOIS da migration 20270407110000 + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_p uuid; r jsonb; i int;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, status) VALUES (v_t, v_f, 'ZZ33J Pasto', 10, 'grazing') RETURNING id INTO v_p;
  FOR i IN 1..10 LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, pasto_id, status, categoria, data_entrada) VALUES (v_t, v_f, 'ZZ33J-' || i, v_p, 'ATIVO', 'ZZ33J Bezerro', v_hoje - 5);
  END LOOP;
  -- categoria de nome próprio (sem animal pesado de referência): cai na UA padrão do nome. 'ZZ33J Bezerro' não casa com bezerr%: usar 1,0
  r := get_paddock_lotation_summary(v_t, v_f);
  PERFORM zz04_log('10 animais sem peso e sem referência: 10 UA e 10 sem peso', (r->>'ua_total')::numeric = 10 AND (r->>'animais_sem_peso')::int = 10, r->>'ua_total' || '/' || (r->>'animais_sem_peso'));
  UPDATE animais SET categoria = 'Bezerro' WHERE brinco LIKE 'ZZ33J-%';
  r := get_paddock_lotation_summary(v_t, v_f);
  PERFORM zz04_log('10 bezerros sem peso contam 3,0 UA (se não há bezerro pesado no tenant)',
    (r->>'ua_total')::numeric = 3 OR EXISTS (SELECT 1 FROM animais WHERE tenant_id = v_t AND categoria = 'Bezerro' AND peso_atual > 0 AND deleted_at IS NULL AND brinco NOT LIKE 'ZZ33J-%'),
    r->>'ua_total');
  UPDATE animais SET peso_atual = 225 WHERE brinco = 'ZZ33J-1';
  r := get_paddock_lotation_summary(v_t, v_f);
  PERFORM zz04_log('animal pesado conta pelo peso; sem peso passa a usar a média da categoria', (r->>'animais_sem_peso')::int = 9, r->>'animais_sem_peso');
  PERFORM zz04_log('anon sem EXECUTE', NOT has_function_privilege('anon', 'public.get_paddock_lotation_summary(uuid,uuid)', 'execute'), '');
END $c$;
SELECT public.zz04_fim();
