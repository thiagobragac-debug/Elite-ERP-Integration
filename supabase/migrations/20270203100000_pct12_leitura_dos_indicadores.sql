-- PCT-12 (item encaminhado pelo PCT-04): as RPCs de indicador conferiam só o cliente (tenant). Agora exigem leitura do
-- módulo de que o número vem, pelo mesmo critério do menu e das rotas (fn_pode_ler_modulo_ou_tela: módulo OU alguma tela dele).
-- Parte do corpo VIVO de cada função: só acrescenta uma linha depois do primeiro BEGIN; nada do que já existe sai
-- (tenant/suporte, marca pct05-fazenda, search_path, regra de cálculo). Pode rodar de novo: quem já tem a marca é pulado.
-- Sessão sem usuário (job, migration, service_role) continua passando.
--
-- Quem chama cada uma (conferido em src/ em 15/12/2026):
--   bovinocultura ........ painel inicial, hub, Animais, Pesagens, Pastos, Sanidade, Confinamento e relatórios de Pecuária
--   frota ................ hub da Frota e Abastecimentos
--   admin ................ Assinatura (armazenamento) e métricas da empresa
-- get_tratos_resumo já exigia bovinocultura_nutricao (PCT-23) e get_dashboard_custeio, financeiro: não entram aqui.
--
-- Fazenda: calculate_lotes_gmd e get_animal_timeline não recebem p_fazenda_id, por isso ficaram fora da guarda do PCT-05 e
-- devolviam dado de outra fazenda a usuário restrito. get_company_global_metrics contava fazenda que o usuário não vê.

DO $$
DECLARE
  v_item  record;
  v_def   text;
  v_novo  text;
  v_n     int := 0;
  v_achou int;
BEGIN
  FOR v_item IN
    SELECT * FROM (VALUES
      ('get_dashboard_resumo',           ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_dashboard_gmd',              ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_dashboard_silo',             ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_dashboard_carencia_animais', ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_animais_em_carencia',        ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_animal_stats',               ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_animal_timeline',            ARRAY['bovinocultura'],               'o histórico do animal'),
      ('get_average_weight_latest',      ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_herd_total_weight',          ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_herd_weekly_performance',    ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_lot_weight_performance',     ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('calculate_herd_gmd',             ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('calculate_lotes_gmd',            ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_paddock_lotation_summary',   ARRAY['bovinocultura'],               'os indicadores de pastagem'),
      ('get_paddock_support_capacity',   ARRAY['bovinocultura'],               'os indicadores de pastagem'),
      ('get_reproductive_stats',         ARRAY['bovinocultura'],               'os indicadores de reprodução'),
      ('get_sanitary_coverage',          ARRAY['bovinocultura'],               'os indicadores de sanidade'),
      ('get_silo_autonomy',              ARRAY['bovinocultura'],               'os indicadores do rebanho'),
      ('get_manutencao_stats',           ARRAY['frota'],                       'os indicadores da frota'),
      ('calculate_fleet_kpis',           ARRAY['frota'],                       'os indicadores da frota'),
      ('get_fleet_fuel_kpis',            ARRAY['frota'],                       'os indicadores da frota'),
      ('get_company_global_metrics',     ARRAY['admin'],                       'os dados da empresa'),
      ('get_tenant_storage_usage',       ARRAY['admin'],                       'os dados da empresa')
    ) AS t(nome, modulos, rotulo)
  LOOP
    v_achou := 0;
    FOR v_def IN
      SELECT pg_get_functiondef(p.oid)
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'public' AND p.proname = v_item.nome AND p.prokind = 'f'
    LOOP
      v_achou := v_achou + 1;
      v_novo := v_def;

      IF position('/*pct12-leitura*/' IN v_novo) = 0 THEN
        v_novo := regexp_replace(v_novo, '(\n[ \t]*begin\M)',
          E'\\1 /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT ('
            || (SELECT string_agg(format('public.fn_pode_ler_modulo_ou_tela(%L)', m), ' OR ') FROM unnest(v_item.modulos) m)
            || format(') THEN RAISE EXCEPTION %L USING ERRCODE = ''42501''; END IF;',
                      'Acesso Negado: seu perfil não pode ver ' || v_item.rotulo || '.')
            || E'\n', 'i');
        IF v_novo = v_def THEN
          RAISE EXCEPTION 'PCT-12: não achei o BEGIN principal de %', v_item.nome;
        END IF;
      END IF;

      IF position('/*pct12-fazenda*/' IN v_novo) = 0 THEN
        IF v_item.nome = 'calculate_lotes_gmd' THEN
          v_def := v_novo;
          v_novo := replace(v_novo, 'AND a.lote_id = ANY (p_lote_ids)',
            'AND a.lote_id = ANY (p_lote_ids)' || E'\n         /*pct12-fazenda*/ AND auth_helpers.pode_fazenda(a.fazenda_id)');
        ELSIF v_item.nome = 'get_animal_timeline' THEN
          v_def := v_novo;
          v_novo := replace(v_novo, 'v_auth_tenant := auth_helpers.get_tenant_efetivo();',
            'v_auth_tenant := auth_helpers.get_tenant_efetivo();'
            || E'\n    /*pct12-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT a.fazenda_id FROM public.animais a WHERE a.id = p_animal_id AND a.tenant_id = v_auth_tenant));');
        ELSIF v_item.nome = 'get_company_global_metrics' THEN
          v_def := v_novo;
          v_novo := regexp_replace(v_novo, '(FROM fazendas\s+WHERE tenant_id = p_tenant_id)',
            E'\\1 /*pct12-fazenda*/ AND auth_helpers.pode_fazenda(id)');
        ELSE
          v_def := NULL;
        END IF;
        IF v_def IS NOT NULL AND v_novo = v_def THEN
          RAISE EXCEPTION 'PCT-12: não achei onde filtrar a fazenda em %', v_item.nome;
        END IF;
      END IF;

      EXECUTE v_novo;
      v_n := v_n + 1;
    END LOOP;
    IF v_achou = 0 THEN
      RAISE EXCEPTION 'PCT-12: função % não existe', v_item.nome;
    END IF;
  END LOOP;
  RAISE NOTICE 'PCT-12: % funções de indicador com leitura por módulo', v_n;
END $$;

NOTIFY pgrst, 'reload schema';
