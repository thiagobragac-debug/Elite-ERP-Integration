-- PCT-05 (4ª rodada, 16/12/2026): fn_custo_medio_em_info / fn_custo_medio_em (SECURITY DEFINER, EXECUTE para authenticated)
-- só conferiam o tenant. Um usuário restrito a fazendas podia:
--   1) passar o depósito de OUTRA fazenda e ler o custo médio dele (saldo e histórico de movimentações);
--   2) passar depósito NULO ("todos os depósitos") e receber a média ponderada que inclui as outras fazendas.
-- Correção (injetada no corpo VIVO, marca /*pct05-fazenda*/; fn_custo_medio_em só chama a _info, fica coberta):
--   - depósito informado: auth_helpers.exige_deposito (42501 FAZENDA_NAO_PERMITIDA se for de fazenda fora da lista);
--   - depósito nulo: a média considera só os depósitos das fazendas permitidas (e depósitos sem fazenda).
-- Sem restrição (ADMIN, lista vazia, sessão nula/job/gatilho): comportamento idêntico ao de hoje.
-- Fica como está, de propósito: produtos.custo_medio (fallback quando não há histórico) é o custo do cadastro do produto,
-- compartilhado pela empresa toda.
-- NÃO alteradas (registro): fn_animais_no_rebanho (sem EXECUTE para authenticated/anon: helper interno do limite do plano)
-- e proximo_numero_documento (a numeração de pedido/nota é uma sequência da empresa, só devolve um número; exige comercial:write).
-- Idempotente (pula função com a marca). Depende de 20261224105000_pct05_restricao_por_fazenda.sql.
DO $$
DECLARE
  v_def  text;
  v_novo text;
  v_n    int := 0;
BEGIN
  FOR v_def IN
    SELECT pg_get_functiondef(p.oid) FROM pg_proc p
     WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'fn_custo_medio_em_info' AND p.prokind = 'f'
  LOOP
    IF position('/*pct05-fazenda*/' IN v_def) > 0 THEN CONTINUE; END IF;

    -- 1) depósito informado tem de ser de fazenda permitida (logo depois do BEGIN principal)
    v_novo := regexp_replace(v_def, '(\n[ \t]*begin\M)',
      E'\\1 /*pct05-fazenda*/ IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;', 'i');
    IF v_novo = v_def THEN RAISE EXCEPTION 'PCT-05: não achei o BEGIN principal de fn_custo_medio_em_info'; END IF;

    -- 2) "todos os depósitos": só os das fazendas permitidas
    v_def := v_novo;
    v_novo := regexp_replace(v_def,
      '(AND \(p_deposito_id IS NULL OR m\.deposito_id = p_deposito_id\))',
      E'\\1\n           AND ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL OR EXISTS (SELECT 1 FROM public.depositos dz WHERE dz.id = m.deposito_id AND auth_helpers.pode_fazenda(dz.fazenda_id)))',
      'i');
    IF v_novo = v_def THEN RAISE EXCEPTION 'PCT-05: não achei o filtro de depósito em fn_custo_medio_em_info'; END IF;

    EXECUTE v_novo;
    v_n := v_n + 1;
  END LOOP;
  RAISE NOTICE 'PCT-05 (custo médio por fazenda): % função(ões) receberam a guarda', v_n;
END $$;
