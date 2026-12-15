-- PCT-13 · REB-08 e NUT-01 — Quarentena com prazo e com saída; lote em quarentena recebe trato.
--
-- REB-08: quem era cadastrado à mão em quarentena não voltava a ATIVO. Passa a ter data de fim (animais.quarentena_ate),
-- RPCs para colocar e liberar (permissão de escrita em sanidade, com motivo auditado) e liberação automática no vencimento.
-- NUT-01: apply_nutrition_feed e vw_lotes_simulador contam ATIVO e QUARENTENA; compra que ainda não chegou fica de fora.
-- Idempotente. Aplicar com: npx supabase db query --linked -f <este arquivo>

-- Troca um trecho da definição VIVA da função (não do arquivo do repositório): falha se o trecho não aparecer o
-- número esperado de vezes e não faz nada se a marca já estiver lá (pode rodar de novo).
CREATE OR REPLACE FUNCTION pg_temp.pct13_troca(p_fn regprocedure, p_de text, p_para text, p_vezes int, p_marca text)
RETURNS void LANGUAGE plpgsql AS $h$
DECLARE v_def text := pg_get_functiondef(p_fn); v_n int;
BEGIN
  IF position(p_marca IN v_def) > 0 THEN RETURN; END IF;
  v_n := (length(v_def) - length(replace(v_def, p_de, ''))) / length(p_de);
  IF v_n <> p_vezes THEN
    RAISE EXCEPTION 'PCT-13: trecho encontrado % vez(es) em % (esperado %): %', v_n, p_fn, p_vezes, p_de;
  END IF;
  EXECUTE replace(v_def, p_de, p_para);
END $h$;

ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS quarentena_ate date;
COMMENT ON COLUMN public.animais.quarentena_ate IS
  'Fim da quarentena definida à mão (o animal é liberado neste dia). Nulo = quarentena de compra, que segue o prazo da compra.';

CREATE OR REPLACE FUNCTION public.rpc_definir_quarentena(p_tenant_id uuid, p_animal_ids uuid[], p_ate date, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_motivo text := btrim(coalesce(p_motivo, ''));
  v_pedidos int;
  v_ids    uuid[];
BEGIN
  IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
    RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
    RAISE EXCEPTION 'Acesso Negado: só quem tem permissão de escrita em sanidade pode colocar animais em quarentena.' USING ERRCODE = '42501';
  END IF;
  SELECT count(DISTINCT x) INTO v_pedidos FROM unnest(p_animal_ids) x;
  IF v_pedidos = 0 THEN RAISE EXCEPTION 'Nenhum animal informado.'; END IF;
  IF v_pedidos > 2000 THEN RAISE EXCEPTION 'Envie no máximo 2.000 animais por vez.'; END IF;
  IF p_ate IS NULL OR p_ate <= v_hoje THEN
    RAISE EXCEPTION 'Informe até quando vai a quarentena (a partir de amanhã).';
  END IF;
  IF p_ate > v_hoje + 365 THEN
    RAISE EXCEPTION 'A quarentena pode durar no máximo 1 ano. Confira a data.';
  END IF;
  IF length(v_motivo) < 5 THEN
    RAISE EXCEPTION 'Informe o motivo da quarentena (pelo menos 5 letras).';
  END IF;

  WITH m AS (
    UPDATE public.animais SET status = 'QUARENTENA', quarentena_ate = p_ate, updated_at = now()
     WHERE id = ANY (p_animal_ids) AND tenant_id = p_tenant_id AND deleted_at IS NULL AND status = 'ATIVO'
    RETURNING id)
  SELECT coalesce(array_agg(id), '{}') INTO v_ids FROM m;

  IF cardinality(v_ids) = 0 THEN
    RAISE EXCEPTION 'Nenhum dos animais está ativo: só animal ativo pode entrar em quarentena.';
  END IF;

  PERFORM public.fn_alcada_audita(p_tenant_id, 'animais', i, 'QUARENTENA_INICIO',
            'Quarentena até ' || to_char(p_ate, 'DD/MM/YYYY') || ' — ' || v_motivo,
            jsonb_build_object('status', 'ATIVO'),
            jsonb_build_object('status', 'QUARENTENA', 'quarentena_ate', p_ate, 'motivo', v_motivo))
     FROM unnest(v_ids) i;

  RETURN jsonb_build_object('alterados', cardinality(v_ids), 'ignorados', v_pedidos - cardinality(v_ids));
END $function$;

CREATE OR REPLACE FUNCTION public.rpc_liberar_quarentena(p_tenant_id uuid, p_animal_ids uuid[], p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_motivo text := btrim(coalesce(p_motivo, ''));
  v_pedidos int;
  v_ids    uuid[];
BEGIN
  IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
    RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
    RAISE EXCEPTION 'Acesso Negado: só quem tem permissão de escrita em sanidade pode liberar animais da quarentena.' USING ERRCODE = '42501';
  END IF;
  SELECT count(DISTINCT x) INTO v_pedidos FROM unnest(p_animal_ids) x;
  IF v_pedidos = 0 THEN RAISE EXCEPTION 'Nenhum animal informado.'; END IF;
  IF v_pedidos > 2000 THEN RAISE EXCEPTION 'Envie no máximo 2.000 animais por vez.'; END IF;
  IF length(v_motivo) < 5 THEN
    RAISE EXCEPTION 'Informe o motivo da liberação (pelo menos 5 letras).';
  END IF;
  -- Compra ainda não recebida: quem tira o animal da quarentena é o registro da chegada.
  IF EXISTS (SELECT 1 FROM public.animais a JOIN public.lotes_compra c ON c.id = a.lote_compra_id
              WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                AND a.status = 'QUARENTENA' AND upper(coalesce(c.status, '')) IN ('PENDENTE', 'EM_TRANSITO')) THEN
    RAISE EXCEPTION 'Há animal de compra que ainda não chegou. Registre a chegada em Compras antes de liberar.';
  END IF;

  WITH m AS (
    UPDATE public.animais SET status = 'ATIVO', quarentena_ate = NULL, updated_at = now()
     WHERE id = ANY (p_animal_ids) AND tenant_id = p_tenant_id AND deleted_at IS NULL AND status = 'QUARENTENA'
    RETURNING id)
  SELECT coalesce(array_agg(id), '{}') INTO v_ids FROM m;

  IF cardinality(v_ids) = 0 THEN
    RAISE EXCEPTION 'Nenhum dos animais está em quarentena.';
  END IF;

  PERFORM public.fn_alcada_audita(p_tenant_id, 'animais', i, 'QUARENTENA_FIM', 'Liberado da quarentena — ' || v_motivo,
            jsonb_build_object('status', 'QUARENTENA'), jsonb_build_object('status', 'ATIVO', 'motivo', v_motivo))
     FROM unnest(v_ids) i;

  RETURN jsonb_build_object('alterados', cardinality(v_ids), 'ignorados', v_pedidos - cardinality(v_ids));
END $function$;

REVOKE ALL ON FUNCTION public.rpc_definir_quarentena(uuid, uuid[], date, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_liberar_quarentena(uuid, uuid[], text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_definir_quarentena(uuid, uuid[], date, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_liberar_quarentena(uuid, uuid[], text) TO authenticated;

-- Liberação automática: a data definida à mão manda; sem ela, vale o prazo da compra (corpo vivo de 15/12/2026).
CREATE OR REPLACE FUNCTION public.liberar_quarentena_vencida(p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n    int  := 0;
BEGIN
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    -- Chamada ao abrir as telas: quem só lê não recebe erro, apenas não libera nada.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RETURN jsonb_build_object('liberados', 0, 'sem_permissao', true);
    END IF;

    UPDATE public.animais a
       SET status = 'ATIVO', quarentena_ate = NULL
     WHERE a.tenant_id = p_tenant_id
       AND a.deleted_at IS NULL
       AND a.status = 'QUARENTENA'
       AND (a.quarentena_ate <= v_hoje
            OR (a.quarentena_ate IS NULL AND EXISTS (
                SELECT 1 FROM public.lotes_compra c
                 WHERE c.id = a.lote_compra_id
                   AND c.tenant_id = p_tenant_id
                   AND upper(coalesce(c.status, '')) IN ('CONCLUIDO', 'CONCLUÍDO')
                   AND coalesce(c.exige_quarentena, false)
                   AND c.data_chegada IS NOT NULL
                   AND c.data_chegada + coalesce(c.dias_quarentena, 14) <= v_hoje)))
       -- outro bloqueio: evento sanitário de quarentena ainda em aberto para o animal
       AND NOT EXISTS (
            SELECT 1 FROM public.sanidade s
             WHERE s.animal_id = a.id AND s.deleted_at IS NULL
               AND upper(coalesce(s.tipo, '')) LIKE 'QUARENTENA%'
               AND upper(coalesce(s.status, '')) NOT IN ('REALIZADO', 'CANCELADO', 'CONCLUIDO'));
    GET DIAGNOSTICS v_n = ROW_COUNT;

    RETURN jsonb_build_object('liberados', v_n);
END;
$function$;

-- NUT-01: animal em quarentena come desde o primeiro dia; o que ainda não chegou, não.
SELECT pg_temp.pct13_troca('public.apply_nutrition_feed(json,uuid,uuid,text)'::regprocedure,
  'AND UPPER(a.status) = ''ATIVO''',
  'AND UPPER(a.status) IN (''ATIVO'', ''QUARENTENA'') /*pct13-quarentena*/
               AND NOT EXISTS (SELECT 1 FROM lotes_compra c
                                WHERE c.id = a.lote_compra_id AND UPPER(c.status) IN (''PENDENTE'', ''EM_TRANSITO''))', 2,
  '/*pct13-quarentena*/');
SELECT pg_temp.pct13_troca('public.apply_nutrition_feed(json,uuid,uuid,text)'::regprocedure,
  'não tem animais ativos: trato', 'não tem animais ativos nem em quarentena na fazenda: trato', 1,
  'não tem animais ativos nem em quarentena na fazenda: trato');

CREATE OR REPLACE VIEW public.vw_lotes_simulador WITH (security_invoker = true) AS
 SELECT l.id AS lote_id,
    l.nome,
    l.tenant_id,
    l.fazenda_id,
    count(a.id) AS num_animais,
    COALESCE(avg(NULLIF(a.peso_atual, (0)::numeric)), (0)::numeric) AS peso_medio
   FROM lotes l
     LEFT JOIN animais a ON a.lote_id = l.id AND a.deleted_at IS NULL
                        AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
                        AND NOT EXISTS (SELECT 1 FROM lotes_compra c
                                         WHERE c.id = a.lote_compra_id AND upper(c.status) IN ('PENDENTE', 'EM_TRANSITO'))
  WHERE upper(l.status) = 'ATIVO'
  GROUP BY l.id, l.nome, l.tenant_id, l.fazenda_id;
