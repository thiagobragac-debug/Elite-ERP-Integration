-- PCT-33 (Nutrição P2) — NUT-06: depósito por insumo no trato.
--  Hoje todos os ingredientes da dieta saem do depósito do cabeçalho do trato. Na fazenda a silagem está no silo,
--  o milho/núcleo na fábrica de ração e o sal no galpão. Agora cada item de `insumos` pode trazer o seu `deposito_id`;
--  sem ele vale o do cabeçalho (comportamento de sempre, então trato antigo e fila sem sinal não mudam).
--  apply_nutrition_feed (definição VIVA, md5 conferido): saldo, custo médio na data e a SAÍDA do razão usam o depósito do insumo.
--  tratos.deposito_id e nutricao_animais.deposito_id continuam com o do cabeçalho. estornar_trato e alterar_data_trato
--  já devolvem/regravam pelo depósito de CADA movimentação, então não precisam de mudança.
DO $g$
DECLARE v_def text := pg_get_functiondef('public.apply_nutrition_feed(json,uuid,uuid,text)'::regprocedure); v_n int; v_new text;
  v_a text; v_b text;
BEGIN
  IF position('/*pct33-dep-insumo*/' IN v_def) > 0 THEN RETURN; END IF;
  IF md5(v_def) <> '5e11bed0d727e5c459d739a7591baf58' THEN
    RAISE EXCEPTION 'PCT-33: apply_nutrition_feed no banco diverge da definição em que esta migration se baseou (md5 %).', md5(v_def);
  END IF;
  v_new := v_def;

  -- 1) variável nova
  v_a := E'    v_deposito_id   UUID;\n';
  v_n := (length(v_new) - length(replace(v_new, v_a, ''))) / length(v_a);
  IF v_n <> 1 THEN RAISE EXCEPTION 'PCT-33: declaração encontrada % vez(es)', v_n; END IF;
  v_new := replace(v_new, v_a, v_a || E'    v_dep_insumo    UUID;\n');

  -- 2) depósito efetivo do insumo (padrão = cabeçalho), validado no tenant
  v_a := E'            SELECT s.quantidade INTO v_saldo_dep\n';
  v_n := (length(v_new) - length(replace(v_new, v_a, ''))) / length(v_a);
  IF v_n <> 1 THEN RAISE EXCEPTION 'PCT-33: ponto do saldo encontrado % vez(es)', v_n; END IF;
  v_b := $b$            /*pct33-dep-insumo*/
            v_dep_insumo := COALESCE(NULLIF(insumo->>'deposito_id', '')::UUID, v_deposito_id);
            IF v_dep_insumo <> v_deposito_id
               AND NOT EXISTS (SELECT 1 FROM depositos WHERE id = v_dep_insumo AND tenant_id = v_auth_tenant) THEN
                RAISE EXCEPTION 'Acesso Negado: depósito do insumo "%" não pertence ao tenant da sessão.', v_prod.nome;
            END IF;
$b$;
  v_new := replace(v_new, v_a, v_b || v_a);

  -- 3) saldo, custo e saída usam o depósito do insumo
  v_a := E'WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id;';
  v_n := (length(v_new) - length(replace(v_new, v_a, ''))) / length(v_a);
  IF v_n <> 1 THEN RAISE EXCEPTION 'PCT-33: filtro do saldo encontrado % vez(es)', v_n; END IF;
  v_new := replace(v_new, v_a, E'WHERE s.produto_id = v_produto_id AND s.deposito_id = v_dep_insumo;');

  v_a := 'fn_trato_custo_em(v_auth_tenant, v_produto_id, v_deposito_id, v_data)';
  v_n := (length(v_new) - length(replace(v_new, v_a, ''))) / length(v_a);
  IF v_n <> 1 THEN RAISE EXCEPTION 'PCT-33: custo na data encontrado % vez(es)', v_n; END IF;
  v_new := replace(v_new, v_a, 'fn_trato_custo_em(v_auth_tenant, v_produto_id, v_dep_insumo, v_data)');

  v_a := 'v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, ''SAIDA'',';
  v_n := (length(v_new) - length(replace(v_new, v_a, ''))) / length(v_a);
  IF v_n <> 1 THEN RAISE EXCEPTION 'PCT-33: saída do razão encontrada % vez(es)', v_n; END IF;
  v_new := replace(v_new, v_a, 'v_auth_tenant, p_fazenda_id, v_produto_id, v_dep_insumo, ''SAIDA'',');

  EXECUTE v_new;
END $g$;
