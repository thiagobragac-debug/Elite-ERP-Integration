-- Lote 15 (G9): excluir compra de gado mantém a nota que só foi vinculada. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + 20270505190000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Com a função antiga falha a nota vinculada. Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  msg text; rel text; falhas int;
  forn uuid; nota uuid; c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid(); c3 uuid := gen_random_uuid(); lote jsonb; an jsonb;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);

  INSERT INTO parceiros (tenant_id, nome, is_supplier) VALUES (t, 'ZZ15 Pecuarista', true) RETURNING id INTO forn;
  INSERT INTO notas_entrada (tenant_id, fazenda_id, fornecedor_id, numero_nota, data_emissao, data_entrada, valor_total, valor_liquido)
    VALUES (t, f, forn, 'ZZ15-JA', hoje - 2, hoje - 2, 3000, 3000) RETURNING id INTO nota;
  lote := jsonb_build_object('fazenda_id', f, 'fornecedor_id', forn, 'data_compra', hoje - 2, 'quantidade_cabecas', 1, 'peso_total_kg', 200, 'valor_total', 3000, 'status', 'PENDENTE');
  an := jsonb_build_object('sexo', 'M', 'peso_inicial', 200, 'peso_atual', 200, 'fazenda_id', f, 'valor_compra', 3000, 'origem', 'COMPRA');

  -- nota que já existia, só vinculada
  PERFORM rpc_registrar_compra_animais(t, lote || jsonb_build_object('id', c1), jsonb_build_array(an || '{"brinco":"ZZ15N1"}'), jsonb_build_object('nota_existente_id', nota));
  INSERT INTO zz(n, obt, esp) SELECT 'a compra vincula sem se dizer dona', (nota_entrada_id = nota) || '/' || nota_entrada_propria, 'true/false' FROM lotes_compra WHERE id = c1;
  PERFORM rpc_excluir_compra_animais(t, c1);
  INSERT INTO zz(n, obt, esp) SELECT 'excluir a compra mantém a nota vinculada', count(*)::text, '1' FROM notas_entrada WHERE id = nota;
  INSERT INTO zz(n, obt, esp) SELECT 'e a compra sai', count(*)::text, '0' FROM lotes_compra WHERE id = c1;
  BEGIN
    PERFORM rpc_registrar_compra_animais(t, lote || jsonb_build_object('id', c2), jsonb_build_array(an || '{"brinco":"ZZ15N2"}'), jsonb_build_object('nota_existente_id', nota)); msg := 'ok';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('a nota pode ser vinculada a outra compra', msg, 'ok');

  -- nota criada pela própria compra: vai junto (já funcionava)
  PERFORM rpc_registrar_compra_animais(t, lote || jsonb_build_object('id', c3), jsonb_build_array(an || '{"brinco":"ZZ15N3"}'),
    jsonb_build_object('fazenda_id', f, 'fornecedor_id', forn, 'numero_nota', 'ZZ15-NOVA', 'data_emissao', hoje - 2, 'valor_total', 3000));
  INSERT INTO zz(n, obt, esp) SELECT 'a nota nova é da compra', nota_entrada_propria::text, 'true' FROM lotes_compra WHERE id = c3;
  PERFORM rpc_excluir_compra_animais(t, c3);
  INSERT INTO zz(n, obt, esp) SELECT 'excluir a compra leva a nota própria', count(*)::text, '0' FROM notas_entrada WHERE tenant_id = t AND numero_nota = 'ZZ15-NOVA';

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 15 compra e nota: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
