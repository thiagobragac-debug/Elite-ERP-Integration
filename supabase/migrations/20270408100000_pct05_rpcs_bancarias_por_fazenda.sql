-- PCT-05 (5ª rodada, 17/12/2026): RPCs SECURITY DEFINER do financeiro/frota/romaneio que recebem só o id de uma conta bancária, de uma
-- linha de extrato, de um adiantamento, de um romaneio, de uma ocorrência, de um protocolo ou de uma nota, e não conferiam a fazenda.
-- DEFINER ignora o RLS: o usuário restrito a fazendas podia LER o extrato e o confronto de saldo da conta de outra fazenda
-- (relatorio_extrato_conta, financeiro_extrato_confronto) e gravar/conciliar/ignorar linhas de extrato, importar extrato e gravar saldo
-- de extrato em conta de outra fazenda. As gravações que mexem em contas_bancarias, contas_pagar/receber, adiantamentos ou romaneios já
-- eram barradas pelo gatilho a00_restricao_fazenda (erro tardio e genérico); a guarda abaixo recusa logo, com FAZENDA_NAO_PERMITIDA.
--
-- A guarda é injetada no corpo VIVO, logo depois do BEGIN principal, marcada /*pct05-fazenda*/ (mesmo método da 20270202110000):
--   conta bancária (p_conta_id / p_conta / p_origem e p_destino) -> exige_fazenda(contas_bancarias.fazenda_id)
--     financeiro_extrato_confronto, financeiro_extrato_saldo_gravar, financeiro_importar_extrato, financeiro_ajustar_saldo_conta,
--     financeiro_baixar_parcial, relatorio_extrato_conta, financeiro_transferir (as duas contas)
--   linha de extrato (p_linha_id) -> fazenda da conta da linha
--     financeiro_conciliar_linha, financeiro_conciliar_linha_movimento, financeiro_conciliar_linha_varios, financeiro_desfazer_linha,
--     financeiro_ignorar_linha
--   financeiro_estornar_transferencia (p_transferencia_id) -> fazenda de cada conta dos movimentos da transferência
--   cancelar_adiantamento (p_id), compensar_adiantamento (p_adiantamento) -> fazenda do adiantamento; estornar_compensacao (p_id) -> a do adiantamento da compensação
--   estornar_conclusao_romaneio e registrar_acerto_romaneio (p_id) -> fazenda do romaneio
--   gerar_conta_pagar_ocorrencia (p_id) -> fazenda da máquina da ocorrência
--   cancelar_protocolo_reprodutivo (p_protocolo_id) -> fazenda do protocolo
--   rpc_excluir_nota_entrada (p_nota_id) -> fazenda da nota
-- Fazenda nula do registro vale para todos (exige_fazenda deixa passar). Sem restrição (ADMIN, lista vazia, sessão nula): nada muda.
-- NÃO alteradas, de propósito: financeiro_estornar_baixa (o título e a conta já têm restrição por fazenda e gatilho; o id do movimento
-- vem do título), funções de gatilho/job (fn_conta_bancaria_saldo_inicial, fn_market_alerts_avaliar*, fn_titulo_com_compensacao_protegido).
-- Os apelidos das subconsultas (zz*) evitam conflito com variáveis das funções (ex.: a record r, a variável l).
-- Idempotente: pula função que já tem a marca. Depende de 20261224105000_pct05_restricao_por_fazenda.sql.
DO $$
DECLARE
  v_item record;
  v_def  text;
  v_novo text;
  v_n    int := 0;
  v_conta constant text := 'PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = %s));';
  v_linha constant text := 'PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.extrato_linhas zzl JOIN public.contas_bancarias zzc ON zzc.id = zzl.conta_bancaria_id WHERE zzl.id = p_linha_id));';
BEGIN
  FOR v_item IN
    SELECT * FROM (VALUES
      ('financeiro_extrato_confronto',         'p_conta_id',          format(v_conta, 'p_conta_id')),
      ('financeiro_extrato_saldo_gravar',      'p_conta_id',          format(v_conta, 'p_conta_id')),
      ('financeiro_importar_extrato',          'p_conta_id',          format(v_conta, 'p_conta_id')),
      ('financeiro_ajustar_saldo_conta',       'p_conta_id',          format(v_conta, 'p_conta_id')),
      ('financeiro_baixar_parcial',            'p_conta_id',          format(v_conta, 'p_conta_id')),
      ('relatorio_extrato_conta',              'p_conta',             format(v_conta, 'p_conta')),
      ('financeiro_transferir',                'p_origem',            format(v_conta, 'p_origem') || ' ' || format(v_conta, 'p_destino')),
      ('financeiro_conciliar_linha',           'p_linha_id',          v_linha),
      ('financeiro_conciliar_linha_movimento', 'p_linha_id',          v_linha),
      ('financeiro_conciliar_linha_varios',    'p_linha_id',          v_linha),
      ('financeiro_desfazer_linha',            'p_linha_id',          v_linha),
      ('financeiro_ignorar_linha',             'p_linha_id',          v_linha),
      ('financeiro_estornar_transferencia',    'p_transferencia_id',  'PERFORM auth_helpers.exige_fazenda(zzc.fazenda_id) FROM public.movimentos_bancarios zzm JOIN public.contas_bancarias zzc ON zzc.id = zzm.conta_bancaria_id WHERE zzm.transferencia_id = p_transferencia_id;'),
      ('cancelar_adiantamento',                'p_id',                'PERFORM auth_helpers.exige_fazenda((SELECT zza.fazenda_id FROM public.adiantamentos zza WHERE zza.id = p_id));'),
      ('compensar_adiantamento',               'p_adiantamento',      'PERFORM auth_helpers.exige_fazenda((SELECT zza.fazenda_id FROM public.adiantamentos zza WHERE zza.id = p_adiantamento));'),
      ('estornar_compensacao',                 'p_id',                'PERFORM auth_helpers.exige_fazenda((SELECT zza.fazenda_id FROM public.adiantamentos_compensacoes zzk JOIN public.adiantamentos zza ON zza.id = zzk.adiantamento_id WHERE zzk.id = p_id));'),
      ('estornar_conclusao_romaneio',          'p_id',                'PERFORM auth_helpers.exige_fazenda((SELECT zzr.fazenda_id FROM public.romaneios zzr WHERE zzr.id = p_id));'),
      ('registrar_acerto_romaneio',            'p_id',                'PERFORM auth_helpers.exige_fazenda((SELECT zzr.fazenda_id FROM public.romaneios zzr WHERE zzr.id = p_id));'),
      ('gerar_conta_pagar_ocorrencia',         'p_id',                'PERFORM auth_helpers.exige_fazenda((SELECT zzq.fazenda_id FROM public.frota_ocorrencias zzo JOIN public.maquinas zzq ON zzq.id = zzo.maquina_id WHERE zzo.id = p_id));'),
      ('cancelar_protocolo_reprodutivo',       'p_protocolo_id',      'PERFORM auth_helpers.exige_fazenda((SELECT zzp.fazenda_id FROM public.protocolos_reprodutivos zzp WHERE zzp.id = p_protocolo_id));'),
      ('rpc_excluir_nota_entrada',             'p_nota_id',           'PERFORM auth_helpers.exige_fazenda((SELECT zze.fazenda_id FROM public.notas_entrada zze WHERE zze.id = p_nota_id));')
    ) AS t(nome, param, guarda)
  LOOP
    FOR v_def IN
      SELECT pg_get_functiondef(p.oid)
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'public' AND p.proname = v_item.nome AND p.prokind = 'f'
         AND p.proargnames @> ARRAY[v_item.param]
    LOOP
      IF position('/*pct05-fazenda*/' IN v_def) > 0 THEN CONTINUE; END IF;
      v_novo := regexp_replace(v_def, '(\n[ \t]*begin\M)', E'\\1 /*pct05-fazenda*/ ' || replace(v_item.guarda, '\', '\\') || E'\n', 'i');
      IF v_novo = v_def THEN
        RAISE EXCEPTION 'PCT-05: não achei o BEGIN principal de %', v_item.nome;
      END IF;
      EXECUTE v_novo;
      v_n := v_n + 1;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'PCT-05 (RPCs bancárias e afins): % funções receberam a guarda de fazenda', v_n;
END $$;
