-- Teste de 24/12/2026, T-07. Só leitura. Monte BEGIN; + 20270507130000 (se não aplicada) + este arquivo. Tenant ZZ FAZENDA TESTE 1224.
DO $caso$
DECLARE rel text; dolar int; esperado int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', 'edef4997-5a52-4cbc-8446-4b4637305362', 'role', 'authenticated')::text, true);
  SELECT count(*) FILTER (WHERE r_moeda = 'USD'), string_agg(r_contrato || '=' || r_moeda, ', ') INTO dolar, rel FROM relatorio_posicao_contratos();
  SELECT count(*) INTO esperado FROM contratos WHERE tenant_id = '7eb3c454-2aec-45c3-9470-a9788ee1c08a' AND moeda = 'USD' AND coalesce(status, 'active') = 'active' AND encerrado_em IS NULL AND coalesce(aprovacao, 'APROVADO') = 'APROVADO';
  RAISE EXCEPTION 'POSICAO DE CONTRATOS: % — % em dólar (esperado %) — % — anon executa: %', CASE WHEN dolar = esperado THEN 'ok' ELSE 'FALHA' END, dolar, esperado, rel, has_function_privilege('anon', 'public.relatorio_posicao_contratos(uuid)', 'execute');
END $caso$;
