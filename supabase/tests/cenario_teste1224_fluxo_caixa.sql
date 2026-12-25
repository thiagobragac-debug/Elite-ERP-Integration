-- Teste de 24/12/2026, T-03. Só leitura. Monte BEGIN; + 20270507120000 (se não aplicada) + este arquivo. Tenant ZZ FAZENDA TESTE 1224.
DO $caso$
DECLARE j jsonb; ms int; t0 timestamptz; u uuid := 'edef4997-5a52-4cbc-8446-4b4637305362'; hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; falta text;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  t0 := clock_timestamp(); j := financeiro_fluxo_caixa(hoje - 30, hoje + 90); ms := extract(epoch FROM clock_timestamp() - t0) * 1000;
  SELECT string_agg(k, ', ') INTO falta FROM unnest(ARRAY['id','titulo_id','date','ordem','atrasado','amount','type','category','description','status','entity']) k WHERE NOT (j->0 ? k);
  RAISE EXCEPTION 'FLUXO: % linhas, % KB, % ms, soma a receber %, soma a pagar %, campos que faltam: %', jsonb_array_length(j), length(j::text) / 1024, ms,
    (SELECT sum((e->>'amount')::numeric) FROM jsonb_array_elements(j) e WHERE e->>'type' = 'inflow'), (SELECT sum((e->>'amount')::numeric) FROM jsonb_array_elements(j) e WHERE e->>'type' = 'outflow'), coalesce(falta, 'nenhum');
END $caso$;
