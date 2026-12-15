-- Cenário PCT-02: get_tenant_storage_usage soma os arquivos do cliente e recusa outro cliente. O arquivo de teste é desfeito (rollback).
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c'; -- SAAS_ADMIN (Elite Agro)
  v_adm uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';   -- ADMIN do tenant "123"
  v_a uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5'; v_own uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  r record; v_res text := ''; v_b bigint; v_ruim int := 0;
BEGIN
  INSERT INTO storage.objects (bucket_id, name, metadata) VALUES ('exports', v_a || '/zz02-teste.bin', '{"size": 12345}');
  FOR r IN SELECT t.id, COALESCE(SUM((o.metadata->>'size')::bigint), 0)::bigint esp FROM tenants t
             LEFT JOIN storage.objects o ON o.name LIKE t.id::text || '/%' GROUP BY 1 LOOP
    IF public.get_tenant_storage_usage(r.id) <> r.esp THEN v_ruim := v_ruim + 1; END IF;
  END LOOP;
  v_res := v_res || E'\n' || CASE WHEN v_ruim = 0 THEN 'OK' ELSE 'FALHA' END || ': soma confere com os arquivos em todos os clientes';
  v_b := public.get_tenant_storage_usage(v_a);
  v_res := v_res || E'\n' || CASE WHEN v_b >= 12345 THEN 'OK' ELSE 'FALHA' END || ': cliente com arquivo de 12.345 bytes não mostra zero (' || v_b || ' bytes)';
  PERFORM set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_adm), true);
  BEGIN PERFORM public.get_tenant_storage_usage(v_a); v_res := v_res || E'\nOK: ADMIN vê o próprio cliente';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nFALHA: ADMIN no próprio cliente: ' || SQLERRM; END;
  BEGIN PERFORM public.get_tenant_storage_usage(v_own); v_res := v_res || E'\nFALHA: ADMIN leu outro cliente';
  EXCEPTION WHEN insufficient_privilege THEN v_res := v_res || E'\nOK: ADMIN recusado em outro cliente'; END;
  PERFORM set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', v_super), true);
  BEGIN PERFORM public.get_tenant_storage_usage(v_a); v_res := v_res || E'\nFALHA: suporte sem sessão leu o cliente';
  EXCEPTION WHEN insufficient_privilege THEN v_res := v_res || E'\nOK: suporte sem sessão recusado'; END;
  RAISE EXCEPTION E'RELATÓRIO PCT-02 armazenamento%\nFALHAS: %', v_res, (SELECT count(*) FROM regexp_matches(v_res, 'FALHA', 'g'));
END $cenario$;
