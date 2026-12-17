-- REB-32 etapa 3 e auditoria por módulo. Rodar SEMPRE em rollback, depois do _pct05_preambulo.sql:
--   (echo "BEGIN;"; cat <migrations se não aplicadas> _pct05_preambulo.sql cenario_pct12_reb32_etapa3.sql; echo "ROLLBACK;") > t.sql
DO $caso$
DECLARE
  t text := public.zz05_v('t'); a text := public.zz05_v('a'); b text := public.zz05_v('b');
  r record; c record; m text; v_sql text; v_cols text; v_vals text; v_real numeric; v_le boolean; v_txt text; v_erros text := ''; v_vazias text := '';
  v_tudo text; v_so text; v_rom text; v_ok boolean;
  c_mods constant text[] := ARRAY['financeiro', 'comercial', 'compras', 'logistica', 'frota', 'mercado', 'admin'];
BEGIN
  ------------------------------------------------------------------ matriz: cada tabela × cada módulo sozinho
  FOR r IN SELECT * FROM (VALUES
      ('tratos', ''), ('custos_animal', ''), ('leituras_cocho', ''), ('nutricao_estornos', ''), ('dietas', ''), ('dietas_versoes', ''),
      ('sanidade', ''), ('sanidade_animais', ''), ('sanidade_casos', ''), ('calendario_sanitario', ''), ('responsaveis_tecnicos', ''),
      ('protocolo_sanitario_templates', ''), ('receitas_veterinarias', 'logistica,frota'),
      ('estacoes_monta', ''), ('estacao_monta_matrizes', ''), ('estacao_monta_touros', ''), ('exames_andrologicos', ''), ('protocolos', ''),
      ('protocolos_reprodutivos', ''), ('protocolo_templates', ''), ('protocolo_template_revisoes', ''),
      ('lotes', 'financeiro,frota,mercado,logistica,admin'), ('pastos', 'frota,logistica,admin'), ('confinamento', ''),
      ('pasto_movimentacoes', ''), ('pasto_manejos', ''), ('reformas_pasto', ''), ('reforma_etapas', ''),
      ('historico_movimentacao_animal', 'financeiro,frota'), ('periodos_rebanho', 'admin'),
      ('lotes_compra', 'compras,comercial,financeiro,frota'), ('romaneios', 'comercial,financeiro,frota'),
      ('romaneios_animais', 'comercial,financeiro'), ('romaneio_historico', ''), ('romaneio_acerto_ajustes', ''), ('romaneio_acerto_categorias', '')
    ) x(tabela, outros)
  LOOP
    v_sql := format('SELECT count(*) FROM public.%I WHERE tenant_id = %L', r.tabela, t)
      || CASE WHEN EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = r.tabela AND column_name = 'deleted_at') THEN ' AND deleted_at IS NULL' ELSE '' END;
    -- tabela vazia: põe uma linha mínima (sem gatilho nem FK; tudo some no rollback)
    IF public.zz05_admn(v_sql) = 0 THEN
      SELECT string_agg(quote_ident(column_name), ', '), string_agg(CASE
               WHEN column_name = 'tenant_id' THEN quote_literal(t)
               WHEN column_name = 'fazenda_id' THEN quote_literal(a)
               WHEN column_name = 'ano' THEN '2026'
               WHEN column_name = 'resultado' THEN quote_literal('APTO')
               WHEN column_name = 'tipo' AND r.tabela = 'romaneio_acerto_ajustes' THEN quote_literal('DESCONTO')
               WHEN column_name = 'status' AND r.tabela = 'periodos_rebanho' THEN quote_literal('FECHADO')
               WHEN data_type = 'uuid' THEN 'gen_random_uuid()'
               WHEN data_type IN ('integer', 'smallint', 'bigint', 'numeric', 'double precision') THEN '1'
               WHEN data_type = 'boolean' THEN 'false'
               WHEN data_type IN ('date') THEN 'current_date'
               WHEN data_type LIKE 'timestamp%' THEN 'now()'
               WHEN data_type IN ('json', 'jsonb') THEN '''{}'''
               WHEN data_type = 'ARRAY' THEN '''{}'''
               ELSE quote_literal('ZZ12') END, ', ')
        INTO v_cols, v_vals
        FROM information_schema.columns
       WHERE table_schema = 'public' AND table_name = r.tabela AND is_generated = 'NEVER'
         AND (column_name IN ('tenant_id', 'fazenda_id') OR (is_nullable = 'NO' AND column_default IS NULL));
      BEGIN
        PERFORM public.zz05_adm(format('SET LOCAL session_replication_role = replica; INSERT INTO public.%I (%s) VALUES (%s); SET LOCAL session_replication_role = origin', r.tabela, v_cols, v_vals));
      EXCEPTION WHEN OTHERS THEN v_erros := v_erros || r.tabela || ' (' || left(SQLERRM, 90) || '); '; END;
    END IF;
    v_real := public.zz05_admn(v_sql);
    IF v_real = 0 THEN v_vazias := v_vazias || r.tabela || ' '; END IF;
    v_txt := '';
    PERFORM public.zz05_perfil('{"bovinocultura_sanidade":["read"]}');
    IF public.zz05_conta(v_sql) <> v_real THEN v_txt := v_txt || ' uma tela de Pecuária'; END IF;
    FOREACH m IN ARRAY c_mods LOOP
      PERFORM public.zz05_perfil(jsonb_build_object(m, '["read"]'::jsonb));
      v_le := m = ANY (string_to_array(r.outros, ','));
      IF public.zz05_conta(v_sql) <> (CASE WHEN v_le THEN v_real ELSE 0 END) THEN v_txt := v_txt || ' ' || m || '(leu ' || public.zz05_conta(v_sql) || ')'; END IF;
    END LOOP;
    PERFORM public.zz05_perfil('{}');
    IF public.zz05_conta(v_sql) <> 0 THEN v_txt := v_txt || ' sem módulo'; END IF;
    PERFORM public.zz05_fazendas(NULL, 'ADMIN');
    IF public.zz05_conta(v_sql) <> v_real THEN v_txt := v_txt || ' administrador'; END IF;
    PERFORM public.zz05_fazendas(NULL);
    PERFORM public.zz05_log(r.tabela || ' (' || v_real || ' linhas): Pecuária' || CASE WHEN r.outros = '' THEN '' ELSE ', ' || r.outros END || ' leem; os outros não', v_txt = '' AND v_real > 0, v_txt);
  END LOOP;
  PERFORM public.zz05_log('todas as tabelas tinham linha para testar', v_vazias = '', v_vazias || v_erros);

  -- filhas sem tenant_id na linha: confere a própria política
  PERFORM public.zz05_log('protocolo_animais, protocolo_etapas, protocolo_template_etapas e protocolo_sanitario_etapas: política só de Pecuária',
    (SELECT count(*) FROM pg_policies WHERE policyname = 'leitura_rebanho' AND permissive = 'RESTRICTIVE' AND cmd = 'SELECT'
       AND qual LIKE '%fn_pode_ler_modulo_ou_tela(''bovinocultura''%' AND qual NOT LIKE '% OR %'
       AND tablename IN ('protocolo_animais', 'protocolo_etapas', 'protocolo_template_etapas', 'protocolo_sanitario_etapas')) = 4);

  ------------------------------------------------------------------ fazenda preservada
  PERFORM public.zz05_fazendas(ARRAY[a::uuid]);
  PERFORM public.zz05_perfil('{"bovinocultura":["read"]}');
  PERFORM public.zz05_espera_n('restrito à A: não lê lote da B', format('SELECT count(*) FROM lotes WHERE fazenda_id = %L', b), 0);
  PERFORM public.zz05_perfil('{"logistica":["read"]}');
  PERFORM public.zz05_espera_n('Estoque restrito à A: não lê lote da B', format('SELECT count(*) FROM lotes WHERE fazenda_id = %L', b), 0);
  PERFORM public.zz05_espera_n('Estoque restrito à A: lê o lote da A', format('SELECT count(*) FROM lotes WHERE id = %L', public.zz05_v('lotea')), 1);
  PERFORM public.zz05_fazendas(NULL);

  ------------------------------------------------------------------ Compras: fornecedor com compra de gado continua protegido
  PERFORM public.zz05_adm(format('INSERT INTO parceiros (id, tenant_id, nome) VALUES (%L, %L, %L)', '00000000-0000-4000-8000-000000001299', t, 'ZZ12 Fornecedor'));
  PERFORM public.zz05_adm(format('SET LOCAL session_replication_role = replica; UPDATE lotes_compra SET fornecedor_id = %L WHERE id = (SELECT id FROM lotes_compra WHERE tenant_id = %L LIMIT 1); SET LOCAL session_replication_role = origin', '00000000-0000-4000-8000-000000001299', t));
  FOREACH m IN ARRAY ARRAY['compras', 'comercial'] LOOP
    PERFORM public.zz05_perfil(jsonb_build_object(m, '["read","write","delete"]'::jsonb));
    PERFORM public.zz05_espera('só ' || m || ': não exclui parceiro com compra de gado', format('SELECT public.rpc_excluir_parceiro(%L, %L)', t, '00000000-0000-4000-8000-000000001299'), false, 'compra(s) de animais');
  END LOOP;

  ------------------------------------------------------------------ números: módulo sozinho × o mesmo módulo com Pecuária
  PERFORM public.zz05_adm(format($q$UPDATE animais SET lote_id = %3$L WHERE id = %4$L;
    INSERT INTO frota_fretes (tenant_id, fazenda_id, tipo, data, lote_id, valor_terceiro) VALUES (%1$L, %2$L, 'INTERNO', current_date, %3$L, 250), (%1$L, %2$L, 'VENDA', current_date, NULL, 90)$q$,
    t, a, public.zz05_v('lotea'), public.zz05_v('ana')));
  PERFORM public.zz05_fazendas(NULL, 'ADMIN');
  SELECT r2.id::text INTO v_rom FROM romaneios r2 WHERE r2.tenant_id = t::uuid AND EXISTS (SELECT 1 FROM romaneios_animais x WHERE x.romaneio_id = r2.id) LIMIT 1;
  PERFORM public.zz05_fazendas(NULL);
  FOR r IN SELECT * FROM (VALUES
      ('financeiro', 'DRE', format('SELECT md5(string_agg(d::text, %L ORDER BY d::text)) FROM public.financeiro_dre(date_trunc(%L, current_date)::date, current_date, NULL) d', '|', 'year')),
      ('financeiro', 'custo da @ do painel', format('SELECT public.get_dashboard_custeio(%L, %L, 52, 300)::text', t, a)),
      ('financeiro', 'custo da @ produzida em 90 dias', format('SELECT public.get_dashboard_custo_arroba_produzida(%L, %L)::text', t, a)),
      ('financeiro', 'custo por lote', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM public.financeiro_custo_por_lote(%L) c', '|', 'vazio', a)),
      ('financeiro', 'resultado dos lotes', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM public.resultado_lotes(%L) c', '|', 'vazio', a)),
      ('financeiro', 'CPV do frete', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM vw_frota_cpv_vendidos c', '|', 'vazio')),
      ('financeiro', 'lista de lotes para ratear', format('SELECT md5(coalesce(string_agg(nome, %L ORDER BY nome), %L)) FROM lotes WHERE tenant_id = %L', '|', 'vazio', t)),
      ('comercial+financeiro', 'margem do romaneio', format('SELECT public.margem_romaneio(%L)::text', v_rom)),
      ('comercial', 'romaneios para a nota', format('SELECT count(*)::text FROM romaneios WHERE tenant_id = %L', t)),
      ('frota', 'CPV do frete', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM vw_frota_cpv_vendidos c', '|', 'vazio')),
      ('frota', 'frete rateado nos animais', format('SELECT round(sum(custo_rateado), 2)::text FROM vw_frota_frete_animal WHERE tenant_id = %L', t)),
      ('frota', 'lista de fretes com nome do lote', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM vw_frota_fretes c', '|', 'vazio')),
      ('mercado', 'lotes do ponto de equilíbrio', format('SELECT md5(coalesce(string_agg(c::text, %L ORDER BY c::text), %L)) FROM public.mercado_lotes_equilibrio(%L, %L) c', '|', 'vazio', t, a)),
      ('mercado+financeiro', 'ponto de equilíbrio do rebanho', format('SELECT public.mercado_ponto_equilibrio(%L, %L)::text', t, a)),
      ('mercado+financeiro', 'ponto de equilíbrio de um lote', format('SELECT public.mercado_ponto_equilibrio(%L, %L, %L)::text', t, a, public.zz05_v('lotea'))),
      ('logistica', 'lotes e pastos na saída de insumo', format('SELECT (SELECT count(*) FROM lotes WHERE tenant_id = %L) || %L || (SELECT count(*) FROM pastos WHERE tenant_id = %L)', t, '/', t)),
      ('admin', 'períodos do rebanho', format('SELECT count(*)::text FROM periodos_rebanho WHERE tenant_id = %L', t))
    ) x(modulo, nome, sql)
  LOOP
    PERFORM public.zz05_perfil((SELECT jsonb_object_agg(x, '["read"]'::jsonb) FROM unnest(string_to_array(r.modulo, '+') || 'bovinocultura'::text) x));
    v_tudo := public.zz05_texto(r.sql);
    PERFORM public.zz05_perfil((SELECT jsonb_object_agg(x, '["read"]'::jsonb) FROM unnest(string_to_array(r.modulo, '+')) x));
    v_so := public.zz05_texto(r.sql);
    PERFORM public.zz05_log('só ' || r.modulo || ': ' || r.nome || ' igual ao de quem tem Pecuária',
      v_tudo = v_so AND v_tudo NOT IN (md5('vazio'), '0') AND v_tudo NOT LIKE 'ERRO:%' AND v_tudo NOT LIKE '%sem_permissao%',
      left('com: ' || coalesce(v_tudo, 'nulo') || ' | sem: ' || coalesce(v_so, 'nulo'), 220));
  END LOOP;

  ------------------------------------------------------------------ gravação da Pecuária continua
  PERFORM public.zz05_perfil('{"bovinocultura":["read","write","delete"]}');
  PERFORM public.zz05_espera('Pecuária cria lote e recebe a linha', format('INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (%L, %L, %L) RETURNING id', t, a, 'ZZ12 Lote'), true);
  PERFORM public.zz05_espera_n('Pecuária altera lote', format('WITH u AS (UPDATE lotes SET nome = %L WHERE nome = %L RETURNING 1) SELECT count(*) FROM u', 'ZZ12 Lote 2', 'ZZ12 Lote'), 1);

  ------------------------------------------------------------------ auditoria por módulo
  PERFORM public.zz05_adm(format($q$INSERT INTO audit_logs (tenant_id, action, entity, description, new_data) SELECT %L, 'UPDATE', e, 'ZZ12 ' || e, '{}'
    FROM unnest(ARRAY['animais','Animal','pesagens','pastos','contas_pagar','contas_bancarias','pedidos_venda','contratos','pedidos_compra','produtos','maquinas','hedge_posicoes','profiles','perfis_usuario','zz_tabela_nova']) e;
    INSERT INTO audit_logs (tenant_id, action, entity, table_name, description, new_data) VALUES (%L, 'UPDATE', NULL, 'contas_receber', 'ZZ12 nulo', '{}');
    INSERT INTO audit_logs (tenant_id, user_id, action, entity, description, new_data) VALUES (%L, '4e46f198-1c90-4356-81cd-9a13492ff61c', 'UPDATE', 'profiles', 'ZZ12 meu', '{}')$q$, t, t, t));
  FOR r IN SELECT * FROM (VALUES
      ('compras', 'meu,pedidos_compra'), ('bovinocultura', 'Animal,animais,meu,pastos,pesagens'), ('bovinocultura_sanidade', 'Animal,animais,meu,pastos,pesagens'),
      ('financeiro', 'contas_bancarias,contas_pagar,meu,nulo'), ('comercial', 'contratos,meu,pedidos_venda'), ('logistica', 'meu,produtos'),
      ('frota', 'maquinas,meu'), ('mercado', 'hedge_posicoes,meu'),
      ('admin_audit', 'Animal,animais,contas_bancarias,contas_pagar,contratos,hedge_posicoes,maquinas,meu,nulo,pastos,pedidos_compra,pedidos_venda,perfis_usuario,pesagens,produtos,profiles,zz_tabela_nova')
    ) x(modulo, ve)
  LOOP
    PERFORM public.zz05_perfil(jsonb_build_object(r.modulo, '["read"]'::jsonb));
    v_txt := public.zz05_texto(format($q$SELECT string_agg(substr(description, 6), ',' ORDER BY substr(description, 6) COLLATE "C") FROM audit_logs WHERE tenant_id = %L AND description LIKE 'ZZ12 %%'$q$, t));
    PERFORM public.zz05_log('auditoria, só ' || r.modulo || ': vê ' || left(r.ve, 80), v_txt = r.ve, 'veio ' || coalesce(v_txt, 'nada'));
  END LOOP;
  PERFORM public.zz05_perfil('{"compras":["read","write"]}');
  PERFORM public.zz05_espera('só Compras continua gravando auditoria', format('SELECT public.registrar_auditoria(p_action => %L, p_entity => %L, p_entity_id => NULL, p_description => %L, p_old => NULL, p_new => NULL)', 'UPDATE', 'pedidos_compra', 'ZZ12 grava'), true);
END $caso$;

SELECT public.zz05_fim();
