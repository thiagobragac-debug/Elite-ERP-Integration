-- PCT-05 (3ª rodada, 15/12/2026): RPCs de leitura que recebem só o tenant (ou o id de um registro) e, sendo
-- SECURITY DEFINER, devolviam dado de OUTRA fazenda para o usuário restrito a fazendas (ADM-01).
-- Levantamento no banco vivo: funções DEFINER chamáveis por `authenticated`, sem parâmetro de fazenda/depósito e sem guarda.
--
-- Corrigidas aqui (a guarda é injetada no corpo VIVO, logo depois do BEGIN principal, marcada /*pct05-fazenda*/):
--   calculate_lotes_gmd, custo_lotes_lancamentos   -> descartam os lotes de fazendas não permitidas (filtro silencioso)
--   custo_animal_itens                              -> exige_fazenda(fazenda do animal)
--   estacao_monta_fatos                             -> exige_fazenda(fazenda da estação)
--   previa_encerramento_confinamento                -> exige_fazenda(fazenda do ciclo de confinamento)
--   romaneio_lotes_zerados                          -> exige_fazenda(fazenda do romaneio)
--   fn_reposicao_item                               -> exige_fazenda(p_fazenda_id)
--   fn_saldo_do_lote, rpc_estoque_disponivel        -> exige_deposito(p_deposito_id) quando informado
--   get_total_bank_balance                          -> soma só as contas das fazendas permitidas (e as sem fazenda)
--   financeiro_livro_caixa                          -> só movimentos de contas das fazendas permitidas (e sem fazenda)
--
-- NÃO alteradas (registro; ver docs/revisao/auditoria-2026-12-08/00-PLANO-DE-IMPLEMENTACAO.md, linha PCT-05):
--   fn_custo_medio_em / fn_custo_medio_em_info     -> estão com o PCT-34 (trava do suporte em andamento)
--   get_company_global_metrics                     -> indicadores do painel, com o PCT-12 (só conta unidades/fazendas do tenant)
--   fn_animais_no_rebanho, proximo_numero_documento, verificar_credito_cliente
--                                                  -> regra do tenant inteiro de propósito (limite do plano, numeração, crédito do cliente)
--   fn_cobertura_da_gestacao, fn_pai_da_gestacao e demais fn_* sem EXECUTE para authenticated -> helpers internos
--   margem_romaneio                                 -> SECURITY INVOKER: o RLS de romaneios já esconde o romaneio de outra fazenda
-- Idempotente: pula função que já tem a marca. Depende de 20261224105000_pct05_restricao_por_fazenda.sql.
DO $$
DECLARE
  v_item  record;
  v_def   text;
  v_novo  text;
  v_n     int := 0;
  v_lote  constant text := 'IF (SELECT auth_helpers.fazendas_do_usuario()) IS NOT NULL THEN %1$s := ARRAY(SELECT l.id FROM public.lotes l WHERE l.id = ANY (%1$s) AND (l.fazenda_id IS NULL OR auth_helpers.pode_fazenda(l.fazenda_id))); END IF;';
BEGIN
  FOR v_item IN
    SELECT * FROM (VALUES
      ('calculate_lotes_gmd',              'p_lote_ids',   format(v_lote, 'p_lote_ids')),
      ('custo_lotes_lancamentos',          'p_lote_ids',   format(v_lote, 'p_lote_ids')),
      ('custo_animal_itens',               'p_animal_id',  'PERFORM auth_helpers.exige_fazenda((SELECT a.fazenda_id FROM public.animais a WHERE a.id = p_animal_id));'),
      ('estacao_monta_fatos',              'p_estacao_id', 'PERFORM auth_helpers.exige_fazenda((SELECT e.fazenda_id FROM public.estacoes_monta e WHERE e.id = p_estacao_id));'),
      ('previa_encerramento_confinamento', 'p_id',         'PERFORM auth_helpers.exige_fazenda((SELECT c.fazenda_id FROM public.confinamento c WHERE c.id = p_id));'),
      ('romaneio_lotes_zerados',           'p_romaneio',   'PERFORM auth_helpers.exige_fazenda((SELECT r.fazenda_id FROM public.romaneios r WHERE r.id = p_romaneio));'),
      ('fn_reposicao_item',                'p_fazenda_id', 'PERFORM auth_helpers.exige_fazenda(p_fazenda_id);'),
      ('fn_saldo_do_lote',                 'p_deposito_id','IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;'),
      ('rpc_estoque_disponivel',           'p_deposito_id','IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;')
    ) AS t(nome, param, guarda)
  LOOP
    FOR v_def IN
      SELECT pg_get_functiondef(p.oid)
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'public' AND p.proname = v_item.nome AND p.prokind = 'f'
         AND p.proargnames @> ARRAY[v_item.param]
    LOOP
      -- já guardada por nós (marca pct05) ou pelo PCT-12 (marca pct12-fazenda, ex.: calculate_lotes_gmd): não duplica
      IF position('/*pct05-fazenda*/' IN v_def) > 0 OR position('pct12-fazenda' IN v_def) > 0 THEN CONTINUE; END IF;
      v_novo := regexp_replace(v_def, '(\n[ \t]*begin\M)', E'\\1 /*pct05-fazenda*/ ' || replace(v_item.guarda, '\', '\\') || E'\n', 'i');
      IF v_novo = v_def THEN
        RAISE EXCEPTION 'PCT-05: não achei o BEGIN principal de %', v_item.nome;
      END IF;
      EXECUTE v_novo;
      v_n := v_n + 1;
    END LOOP;
  END LOOP;

  -- get_total_bank_balance: filtro na própria soma
  FOR v_def IN
    SELECT pg_get_functiondef(p.oid) FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'get_total_bank_balance' AND p.prokind = 'f'
  LOOP
    IF position('/*pct05-fazenda*/' IN v_def) > 0 THEN CONTINUE; END IF;
    v_novo := regexp_replace(v_def,
      'FROM public\.contas_bancarias\s+WHERE tenant_id = p_tenant_id',
      'FROM public.contas_bancarias WHERE tenant_id = p_tenant_id /*pct05-fazenda*/ AND (fazenda_id IS NULL OR auth_helpers.pode_fazenda(fazenda_id))', 'i');
    IF v_novo = v_def THEN RAISE EXCEPTION 'PCT-05: não achei a soma de contas_bancarias em get_total_bank_balance'; END IF;
    EXECUTE v_novo;
    v_n := v_n + 1;
  END LOOP;

  -- financeiro_livro_caixa: filtro na junção com a conta
  FOR v_def IN
    SELECT pg_get_functiondef(p.oid) FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'financeiro_livro_caixa' AND p.prokind = 'f'
  LOOP
    IF position('/*pct05-fazenda*/' IN v_def) > 0 THEN CONTINUE; END IF;
    v_novo := regexp_replace(v_def,
      'JOIN public\.contas_bancarias b ON b\.id = m\.conta_bancaria_id',
      'JOIN public.contas_bancarias b ON b.id = m.conta_bancaria_id /*pct05-fazenda*/ AND (b.fazenda_id IS NULL OR auth_helpers.pode_fazenda(b.fazenda_id))', 'i');
    IF v_novo = v_def THEN RAISE EXCEPTION 'PCT-05: não achei a junção com contas_bancarias em financeiro_livro_caixa'; END IF;
    EXECUTE v_novo;
    v_n := v_n + 1;
  END LOOP;

  RAISE NOTICE 'PCT-05 (leituras por id/tenant): % funções receberam a guarda de fazenda', v_n;
END $$;
