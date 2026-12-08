-- =============================================================================
-- Bovinocultura: permissão POR TELA no servidor.
--
-- Hoje as políticas de escrita e as RPCs da Bovinocultura checam a chave única 'bovinocultura':
-- quem pode lançar pesagem pode também alterar sanidade, reprodução e romaneio. Esta migration
-- troca a chave de cada tabela/função pela chave da SUA tela:
--   bovinocultura_animais | _lotes | _pastos | _pesagem | _nutricao | _sanidade
--   _reproducao | _confinamento | _romaneios | _compras
--
-- Compatível com os perfis atuais: fn_pode_modulo resolve a chave específica primeiro e cai na
-- chave geral 'bovinocultura' quando a específica não existe. Perfil com { bovinocultura: [...] }
-- continua com o mesmo acesso em todas as telas. Para restringir, o perfil ganha chaves
-- específicas, que SOBREPÕEM a geral (ex.: { bovinocultura: [read, write], bovinocultura_sanidade: [read] }
-- = escreve em tudo, só lê sanidade; chave específica com lista vazia = sem acesso à tela).
--
-- LEITURA continua por tenant (formulários de várias telas leem animais, lotes e pastos para
-- escolher itens). Só INSERT/UPDATE/DELETE e as RPCs passam a exigir a chave da tela.
-- parceiros fica fora (cadastro compartilhado por vários módulos).
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

DO $$
DECLARE
  v_tabelas jsonb := '{
    "animais":"animais","historico_movimentacao_animal":"animais","custos_animal":"animais",
    "lotes_compra":"compras",
    "lotes":"lotes",
    "pastos":"pastos","pasto_movimentacoes":"pastos","reforma_etapas":"pastos","reformas_pasto":"pastos",
    "pesagens":"pesagem",
    "dietas":"nutricao","nutricao_animais":"nutricao",
    "sanidade":"sanidade","sanidade_animais":"sanidade","calendario_sanitario":"sanidade",
    "protocolo_sanitario_etapas":"sanidade","protocolo_sanitario_templates":"sanidade",
    "eventos_reprodutivos":"reproducao","estacoes_monta":"reproducao","protocolos_reprodutivos":"reproducao",
    "protocolos":"reproducao","protocolo_animais":"reproducao","protocolo_etapas":"reproducao",
    "protocolo_templates":"reproducao","protocolo_template_etapas":"reproducao",
    "confinamento":"confinamento",
    "romaneios":"romaneios","romaneios_animais":"romaneios"
  }'::jsonb;
  v_funcoes jsonb := '{
    "apply_nutrition_feed":"nutricao","estornar_trato":"nutricao",
    "cancel_romaneio":"romaneios","conclude_romaneio":"romaneios","process_romaneio_embarque":"romaneios",
    "registrar_acerto_romaneio":"romaneios","transit_romaneio":"romaneios","update_romaneio_dados":"romaneios",
    "cancelar_protocolo_reprodutivo":"reproducao","executar_etapa_protocolo":"reproducao",
    "iniciar_protocolo_reprodutivo":"reproducao","register_reproduction_event":"reproducao",
    "salvar_protocolo_template":"reproducao","trg_reproducao_exige_permissao":"reproducao",
    "encerrar_ciclo_confinamento":"confinamento",
    "liberar_quarentena_vencida":"sanidade","register_health_event":"sanidade",
    "rpc_confirm_health_event":"sanidade","rpc_delete_health_event":"sanidade",
    "salvar_protocolo_sanitario_template":"sanidade","sanidade_calendario_pendencias":"sanidade",
    "register_pasture_renovation_step":"pastos","trg_pastos_exige_permissao":"pastos",
    "rpc_baixar_animal":"animais","rpc_importar_animais":"animais",
    "rpc_cancelar_compra_animais":"compras","rpc_concluir_compra_animais":"compras",
    "rpc_excluir_compra_animais":"compras","rpc_registrar_compra_animais":"compras",
    "rpc_soft_delete_pesagem":"pesagem"
  }'::jsonb;
  v_alvo text := 'fn_pode_modulo(''bovinocultura''';
  r record; v_tela text; v_q text; v_wc text; v_sql text; v_def text; v_novo text;
  n_pol int := 0; n_fn int := 0;
BEGIN
  -- Políticas ----------------------------------------------------------------
  FOR r IN
    SELECT c.relname AS tabela, p.polname,
           pg_get_expr(p.polqual, p.polrelid) AS q, pg_get_expr(p.polwithcheck, p.polrelid) AS wc
      FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid
     WHERE c.relnamespace = 'public'::regnamespace
       AND v_tabelas ? c.relname
       AND (coalesce(pg_get_expr(p.polqual, p.polrelid), '') || coalesce(pg_get_expr(p.polwithcheck, p.polrelid), '')) LIKE '%' || v_alvo || '%'
  LOOP
    v_tela := v_tabelas ->> r.tabela;
    v_q  := replace(r.q,  v_alvo, 'fn_pode_modulo(''bovinocultura_' || v_tela || '''');
    v_wc := replace(r.wc, v_alvo, 'fn_pode_modulo(''bovinocultura_' || v_tela || '''');
    v_sql := format('ALTER POLICY %I ON public.%I', r.polname, r.tabela)
          || CASE WHEN v_q  IS NOT NULL THEN ' USING (' || v_q || ')' ELSE '' END
          || CASE WHEN v_wc IS NOT NULL THEN ' WITH CHECK (' || v_wc || ')' ELSE '' END;
    EXECUTE v_sql;
    n_pol := n_pol + 1;
  END LOOP;

  -- Funções --------------------------------------------------------------------
  FOR r IN
    SELECT p.oid, p.proname
      FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace
       AND v_funcoes ? p.proname
       AND pg_get_functiondef(p.oid) LIKE '%' || v_alvo || '%'
  LOOP
    v_tela := v_funcoes ->> r.proname;
    v_def := pg_get_functiondef(r.oid);
    v_novo := replace(v_def, v_alvo, 'fn_pode_modulo(''bovinocultura_' || v_tela || '''');
    EXECUTE v_novo;
    n_fn := n_fn + 1;
  END LOOP;

  RAISE NOTICE 'Permissão por tela: % política(s) e % função(ões) atualizadas.', n_pol, n_fn;
END $$;
