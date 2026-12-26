-- Preço médio da @ por comprador e custo por @ do frete (migration 20270521100000_arroba_por_comprador_e_no_frete).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Usa os romaneios de teste que já existem lá; o frete é inventado.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  rel text := ''; falhas int := 0; r record; x uuid; certo numeric; bruto numeric;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_o_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  -- a venda sem carcaça passa para o comprador que também tem vendas com carcaça
  UPDATE romaneios SET comprador = 'ZZ FRIGORIFICO TESTE' WHERE tenant_id = t AND acerto_data IS NOT NULL AND coalesce(peso_carcaca_kg, 0) = 0;
  SELECT round(sum(valor_bruto) FILTER (WHERE peso_carcaca_kg > 0) / (sum(peso_carcaca_kg) / 15), 2), sum(valor_bruto) INTO certo, bruto FROM romaneios
   WHERE tenant_id = t AND comprador = 'ZZ FRIGORIFICO TESTE' AND acerto_data BETWEEN '2026-12-01' AND '2026-12-31' AND coalesce(status, '') NOT ILIKE 'cancel%';
  INSERT INTO zz(n, obt, esp) SELECT 'há venda com e sem carcaça', concat_ws(' ', count(*) FILTER (WHERE peso_carcaca_kg > 0) > 0, count(*) FILTER (WHERE coalesce(peso_carcaca_kg, 0) = 0) > 0), 't t'
    FROM romaneios WHERE tenant_id = t AND comprador = 'ZZ FRIGORIFICO TESTE' AND acerto_data BETWEEN '2026-12-01' AND '2026-12-31';
  INSERT INTO frota_fretes (tenant_id, fazenda_id, tipo, data, peso_kg, valor_terceiro, cabecas) VALUES (t, f, 'INTERNO', public.fn_hoje(), 3000, 1000, 6) RETURNING id INTO x;

  SET LOCAL ROLE authenticated;
  INSERT INTO zz(n, obt, esp) SELECT 'preço médio só das vendas com carcaça; o total continua inteiro', concat_ws(' ', r_preco_medio_arroba, r_valor_bruto), concat_ws(' ', certo, bruto)
    FROM public.relatorio_vendas_por_comprador('2026-12-01', '2026-12-31', NULL) WHERE r_comprador = 'ZZ FRIGORIFICO TESTE';
  RESET ROLE;
  UPDATE fazendas SET configuracoes = coalesce(configuracoes, '{}') || jsonb_build_object('pecuaria', coalesce(configuracoes -> 'pecuaria', '{}') || '{"rendimentoCarcaca":"60"}') WHERE id = f;
  SET LOCAL ROLE authenticated;
  -- 3.000 kg × 60% ÷ 15 = 120 @; R$ 1.000 ÷ 120 = 8,33 (com 52% dava 9,62)
  INSERT INTO zz(n, obt, esp) SELECT 'frete usa o rendimento da fazenda', custo_por_arroba::text, '8.33' FROM public.vw_frota_fretes WHERE id = x;
  RESET ROLE;

  PERFORM set_config('request.jwt.claims', '', true);
  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': [' || coalesce(r.obt, 'nulo') || '] esperado [' || r.esp || ']'; END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ARROBA POR COMPRADOR E NO FRETE (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END
$caso$;
