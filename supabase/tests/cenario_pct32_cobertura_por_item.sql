-- PCT-32 SAN-16: cobertura por item. Rodar SEMPRE dentro de BEGIN ... ROLLBACK (termina em RAISE).
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c'; v_item uuid; v_a uuid[] := ARRAY[]::uuid[]; v_id uuid;
  r jsonb; x jsonb; v_res text := ''; i int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca, tipo, ativo, obrigatoria, sexo, categoria, idade_min_meses, intervalo_dias)
  VALUES (v_t, 'ZZ32 Item cobertura', 'zz32cobertura', 'vacina', true, true, 'F', 'ZZ32CAT', 0, 365) RETURNING id INTO v_item;
  FOR i IN 1..4 LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, categoria, data_nascimento, peso_atual)
    VALUES (v_t, v_f, 'ZZ32-C' || i, 'F', 'ATIVO', 'Nelore', 'ZZ32CAT', current_date - 800, 300) RETURNING id INTO v_id;
    v_a := v_a || v_id;
  END LOOP;
  -- 2 de 4 vacinadas hoje
  FOR i IN 1..2 LOOP
    INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, tipo, titulo, data_manejo, status, calendario_item_id)
    VALUES (v_t, v_f, v_a[i], 'vacina', 'ZZ32 vacina', public.fn_hoje_tenant(), 'REALIZADO', v_item);
  END LOOP;
  r := sanidade_cobertura_por_item(v_f);
  SELECT e INTO x FROM jsonb_array_elements(r) e WHERE e->>'item_id' = v_item::text;
  v_res := v_res || CASE WHEN (x->>'elegiveis')::int = 4 AND (x->>'em_dia')::int = 2 AND (x->>'cobertura_pct')::numeric = 50 THEN 'OK' ELSE 'FALHA ' || coalesce(x::text,'nulo') END || ' 2 de 4 elegíveis = 50%' || E'\n';
  BEGIN PERFORM set_config('request.jwt.claims', '', true); PERFORM sanidade_cobertura_por_item(v_f); v_res := v_res || 'FALHA sem sessão' || E'\n';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || 'OK sem sessão é negado' || E'\n'; END;
  RAISE EXCEPTION E'RESULTADO (rollback)\n%', v_res;
END
$cenario$;
