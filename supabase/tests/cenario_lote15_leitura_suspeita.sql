-- Lote 15 (G15): leitura suspeita do checklist fora da conciliação (uso e depreciação) e das horas trabalhadas.
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + 20270505160000 (se não aplicada) + este arquivo.
-- O RAISE do fim desfaz tudo. Com a versão antiga falham as linhas "suspeita não conta". Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  bom jsonb := '[{"item":"Freios","ok":true,"critico":true}]';
  mq uuid; h0 numeric; j jsonb; rel text; falhas int;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);

  h0 := (frota_indicadores(t, NULL, hoje, hoje) ->> 'horas_trabalhadas')::numeric;
  -- 120.000 de compra, sem revenda, 10.000 h de vida: R$ 12 por hora
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, valor_compra, valor_residual_pct, vida_util_uso, medidor_aquisicao, created_at)
    VALUES (t, f, 'ZZ15 TRATOR', 'Trator', 'TRATOR', 'Horímetro', 4500, 120000, 0, 10000, 0, now() - interval '90 days') RETURNING id INTO mq;
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens, leitura_medidor) VALUES (t, mq, hoje, bom, 4500);
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens, leitura_medidor) VALUES (t, mq, hoje, bom, 4506);
  INSERT INTO zz(n, obt, esp) SELECT 'leituras boas contam: uso e depreciação', trim_scale(uso_medido) || '/' || trim_scale(custo_depreciacao), '6/72' FROM vw_frota_conciliacao_mensal WHERE maquina_id = mq;

  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens, leitura_medidor) VALUES (t, mq, hoje, bom, 99999);
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens, leitura_medidor) VALUES (t, mq, hoje, bom, 100);
  INSERT INTO zz(n, obt, esp) SELECT 'dígito a mais e leitura para trás entram marcadas', string_agg(trim_scale(leitura_medidor)::text, ',' ORDER BY leitura_medidor), '100,99999' FROM frota_checklists WHERE maquina_id = mq AND leitura_suspeita;
  INSERT INTO zz(n, obt, esp) SELECT 'suspeita não conta no uso nem na depreciação', trim_scale(uso_medido) || '/' || trim_scale(custo_depreciacao), '6/72' FROM vw_frota_conciliacao_mensal WHERE maquina_id = mq;
  j := frota_indicadores(t, NULL, hoje, hoje);
  INSERT INTO zz(n, obt, esp) VALUES ('suspeita não conta nas horas trabalhadas (base do tempo entre falhas)', trim_scale((j ->> 'horas_trabalhadas')::numeric - h0)::text, '6');

  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens, leitura_medidor, leitura_motivo) VALUES (t, mq, hoje, bom, 4600, 'rodou três dias sem anotar');
  j := frota_indicadores(t, NULL, hoje, hoje);
  INSERT INTO zz(n, obt, esp) SELECT 'leitura alta confirmada com motivo conta nas duas', trim_scale(uso_medido) || '/' || trim_scale((j ->> 'horas_trabalhadas')::numeric - h0), '100/100' FROM vw_frota_conciliacao_mensal WHERE maquina_id = mq;
  INSERT INTO zz(n, obt, esp) SELECT 'as leituras usadas no custo por hora também não têm suspeita', count(*) || '/' || trim_scale(max(valor_medidor)), '3/4600' FROM vw_frota_leituras WHERE maquina_id = mq;

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 15 FROTA: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
