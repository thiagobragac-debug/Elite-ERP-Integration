-- Lote 15 (G4): juros e descontos no DRE filtrado pelo grupo do centro de custo. NÃO roda sozinho e NÃO tem
-- BEGIN/ROLLBACK: monte BEGIN; + 20270505140000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Com a função antiga falham as linhas "grupo". Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  cli uuid := '8e64e06f-0f08-4816-b3e2-61893e03ec18';
  cta uuid := 'c5a7d780-2ec8-417a-994b-299abe435338';
  p1 uuid; p2 uuid; r1 uuid; g0 numeric; e0 numeric; b0 numeric; r0 numeric; rel text; falhas int;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  UPDATE approval_rules SET active = false WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);

  SELECT coalesce(sum(valor) FILTER (WHERE grupo = 'FIN_DESPESA'), 0), coalesce(sum(valor) FILTER (WHERE grupo = 'FIN_RECEITA'), 0) INTO g0, r0 FROM financeiro_dre(hoje, hoje, NULL, 'COMPETENCIA', 'frota');
  SELECT coalesce(sum(valor), 0) INTO e0 FROM financeiro_dre(hoje, hoje, NULL, 'COMPETENCIA', 'frota: zz15 trator') WHERE grupo = 'FIN_DESPESA';
  SELECT coalesce(sum(valor), 0) INTO b0 FROM financeiro_dre(hoje, hoje, NULL, 'COMPETENCIA', 'bovinocultura') WHERE grupo = 'FIN_DESPESA';

  INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, data_emissao, status, centro_custo) VALUES (t, f, 'ZZ15 peça', 100, hoje, hoje, 'PENDENTE', 'Frota: ZZ15 Trator') RETURNING id INTO p1;
  INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, data_emissao, status, centro_custo) VALUES (t, f, 'ZZ15 oficina', 50, hoje, hoje, 'PENDENTE', 'Frota') RETURNING id INTO p2;
  INSERT INTO contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, data_emissao, status, centro_custo) VALUES (t, f, cli, 'ZZ15 frete', 200, hoje, hoje, 'PENDENTE', 'Frota: ZZ15 Caminhão') RETURNING id INTO r1;
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[p1], cta, hoje, 7, 0);
  PERFORM financeiro_baixar_titulos('PAGAR', ARRAY[p2], cta, hoje, 3, 0);
  PERFORM financeiro_baixar_titulos('RECEBER', ARRAY[r1], cta, hoje, 11, 5);

  INSERT INTO zz(n, obt, esp) SELECT 'grupo Frota soma juros da máquina (7) e da frota (3) e o desconto do caminhão (5)', trim_scale(coalesce(sum(valor), 0) - g0)::text, '15' FROM financeiro_dre(hoje, hoje, NULL, 'COMPETENCIA', 'frota') WHERE grupo = 'FIN_DESPESA';
  INSERT INTO zz(n, obt, esp) SELECT 'grupo Frota soma os juros recebidos do caminhão', trim_scale(coalesce(sum(valor), 0) - r0)::text, '11' FROM financeiro_dre(hoje, hoje, NULL, 'COMPETENCIA', ' FROTA ') WHERE grupo = 'FIN_RECEITA';
  INSERT INTO zz(n, obt, esp) SELECT 'o centro exato da máquina continua valendo', trim_scale(coalesce(sum(valor), 0) - e0)::text, '7' FROM financeiro_dre(hoje, hoje, NULL, 'COMPETENCIA', 'Frota: ZZ15 Trator') WHERE grupo = 'FIN_DESPESA';
  INSERT INTO zz(n, obt, esp) SELECT 'outro centro não recebe nada', trim_scale(coalesce(sum(valor), 0) - b0)::text, '0' FROM financeiro_dre(hoje, hoje, NULL, 'COMPETENCIA', 'bovinocultura') WHERE grupo = 'FIN_DESPESA';
  INSERT INTO zz(n, obt, esp) SELECT 'sem filtro os juros da máquina aparecem', (coalesce(sum(valor), 0) >= 15)::text, 'true' FROM financeiro_dre(hoje, hoje, NULL, 'COMPETENCIA', NULL) WHERE grupo = 'FIN_DESPESA';

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 15 DRE: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
