-- PCT-04 (rodada final): anon fechado nas RPCs SECURITY DEFINER, guardas diretas e categorias_sistema.
-- Rodar depois do _pct04_preambulo.sql.
DO $caso$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_prod uuid;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  SELECT id INTO v_prod FROM produtos WHERE tenant_id = v_t LIMIT 1;

  ----------------------------------------------------------------- anon
  PERFORM zz04_espera_adm('ANON: nenhuma função SECURITY DEFINER (fora o cadastro e o banimento de IP) é executável sem login',
    $q$SELECT count(*) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f' AND p.prosecdef
         AND p.prorettype <> 'trigger'::regtype AND p.proname NOT IN ('register_new_tenant', 'check_ip_banned') AND p.proname NOT LIKE 'zz04_%'
         AND has_function_privilege('anon', p.oid, 'EXECUTE')$q$, 0);
  PERFORM zz04_espera_adm('ANON: register_new_tenant e check_ip_banned seguem abertas (fluxo de cadastro e login)',
    $q$SELECT count(*) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('register_new_tenant', 'check_ip_banned')
         AND has_function_privilege('anon', p.oid, 'EXECUTE')$q$, 2);
  PERFORM zz04_espera_adm('ANON: rpc_delete_health_event não é executável sem login',
    $q$SELECT count(*) FROM pg_proc p WHERE p.proname = 'rpc_delete_health_event' AND has_function_privilege('anon', p.oid, 'EXECUTE')$q$, 0);
  PERFORM zz04_espera_adm('ANON: usuário logado continua executando rpc_delete_health_event',
    $q$SELECT count(*) FROM pg_proc p WHERE p.proname = 'rpc_delete_health_event' AND has_function_privilege('authenticated', p.oid, 'EXECUTE')$q$, 1);

  ----------------------------------------------------------------- categorias
  PERFORM zz04_perfil('{"bovinocultura":["read"]}');
  PERFORM zz04_espera('CAT somente leitura: criar categoria pela função é recusado',
    format($q$SELECT fn_categoria_financeira('%s', 'ZZ04 categoria RO', '#fff')$q$, v_t), false, 'categorias');
  PERFORM zz04_espera('CAT somente leitura: inserir em categorias_sistema é recusado',
    format($q$INSERT INTO categorias_sistema (tenant_id, modulo, nome, is_active) VALUES ('%s', 'financeiro', 'ZZ04 cat RO', true)$q$, v_t), false);
  PERFORM zz04_espera('CAT somente leitura: continua lendo categorias',
    $q$SELECT count(*) FROM categorias_sistema$q$, true);

  PERFORM zz04_perfil('{"financeiro":["read","write"]}');
  PERFORM zz04_espera('CAT Financeiro escrita: criar categoria pela função funciona',
    format($q$SELECT fn_categoria_financeira('%s', 'ZZ04 categoria FIN', '#fff')$q$, v_t), true);
  PERFORM zz04_espera('CAT Financeiro escrita: inserir em categorias_sistema funciona',
    format($q$INSERT INTO categorias_sistema (tenant_id, modulo, nome, is_active) VALUES ('%s', 'financeiro', 'ZZ04 cat FIN', true)$q$, v_t), true);

  PERFORM zz04_perfil('{"bovinocultura_compras":["read","write"]}');
  PERFORM zz04_espera('CAT só chave de tela (compra de animais): criar categoria pela função funciona',
    format($q$SELECT fn_categoria_financeira('%s', 'ZZ04 categoria COMPRA', '#fff')$q$, v_t), true);

  ----------------------------------------------------------------- recalcular custo / kardex
  PERFORM zz04_perfil('{"bovinocultura":["read","write"]}');
  PERFORM zz04_espera('CUSTO sem Estoque: recalcular_custos_animal direto é recusado',
    format($q$SELECT recalcular_custos_animal('%s', DATE '2999-01-01', 1)$q$, v_prod), false, 'recalcular');
  PERFORM zz04_espera('CUSTO sem Estoque: rebuild_kardex_fn direto é recusado',
    format($q$SELECT rebuild_kardex_fn('%s', '%s', NULL)$q$, v_t, v_prod), false, 'reconstruir');
  PERFORM zz04_perfil('{"logistica":["read","write"]}');
  PERFORM zz04_espera('CUSTO com Estoque: recalcular_custos_animal direto funciona',
    format($q$SELECT recalcular_custos_animal('%s', DATE '2999-01-01', 1)$q$, v_prod), true);
  PERFORM zz04_espera('CUSTO com Estoque: rebuild_kardex_fn direto funciona',
    format($q$SELECT rebuild_kardex_fn('%s', '%s', NULL)$q$, v_t, v_prod), true);

  ----------------------------------------------------------------- leitura de estoque por RPC
  PERFORM zz04_perfil('{"mercado":["read"]}');
  PERFORM zz04_espera('EST só Mercado: get_saldo_insumos_deposito é recusado',
    format($q$SELECT * FROM get_saldo_insumos_deposito('%s', NULL, ARRAY[]::uuid[])$q$, v_t), false, 'saldo de insumos');
  PERFORM zz04_espera('EST só Mercado: get_lotes_estoque é recusado',
    format($q$SELECT * FROM get_lotes_estoque('%s', NULL, NULL)$q$, v_t), false, 'lotes de estoque');
  PERFORM zz04_perfil('{"bovinocultura_sanidade":["read","write"]}');
  PERFORM zz04_espera('EST só Sanidade (chave de tela): get_saldo_insumos_deposito funciona',
    format($q$SELECT * FROM get_saldo_insumos_deposito('%s', NULL, ARRAY[]::uuid[])$q$, v_t), true);
  PERFORM zz04_espera('EST só Sanidade (chave de tela): get_lotes_estoque funciona',
    format($q$SELECT * FROM get_lotes_estoque('%s', NULL, NULL)$q$, v_t), true);

  PERFORM zz04_fim();
END $caso$;
