-- PCT-38 / INT-23: o indicador "entradas/saidas do mes" do Fluxo de Caixa passa a ler o EXTRATO (movimentos_bancarios), a mesma
-- fonte do saldo e do livro caixa. Antes lia so titulos baixados, e adiantamento em dinheiro, ajuste de saldo e credito de
-- financiamento entravam no saldo mas nao em "entradas do mes". Agora: entradas - saidas = variacao dos saldos no mes (sem transferencias).
-- Novo campo por_origem: {PAGAR:{in,out}, RECEBER:..., ADIANTAMENTO:..., AJUSTE:..., ESTORNO:...}. inMonth/outMonth mantem os nomes.
-- Mantido do PCT-08: titulo legado PAGO/RECEBIDO sem baixa e sem movimento continua somando inteiro. Mesma assinatura e retorno jsonb.
-- calculate_cash_flow_summary e do PCT-08: recriada por inteiro da definicao viva, com guarda md5.
BEGIN;

-- calculate_cash_flow_summary(uuid,uuid)
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.calculate_cash_flow_summary(uuid,uuid)'::regprocedure)) <> '4a7fbcb473b62f63e8cd1834a36f8887' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de calculate_cash_flow_summary(uuid,uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.calculate_cash_flow_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_in  numeric := 0;
    v_out numeric := 0;
    v_por jsonb := '{}'::jsonb;
    v_mes date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o fluxo de caixa.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    -- PCT-38/INT-23: caixa do mes = movimentos do extrato (pagamento, recebimento, adiantamento, ajuste, financiamento, estorno).
    -- Transferencia entre contas e saldo inicial nao sao fluxo. O estorno abate do lado de onde veio (pagamento estornado
    -- reduz a saida, nao vira entrada), de modo que entradas - saidas = variacao dos saldos das contas no mes.
    -- Fazenda: mesma regra do saldo consolidado (conta da fazenda, global, da mesma unidade ou sem dono).
    WITH mv AS (
        SELECT m.origem, m.tipo, m.valor
          FROM public.movimentos_bancarios m
          JOIN public.contas_bancarias c ON c.id = m.conta_bancaria_id
         WHERE m.tenant_id = p_tenant_id AND m.data >= v_mes
           AND m.transferencia_id IS NULL AND COALESCE(m.origem, '') <> 'SALDO_INICIAL'
           AND (p_fazenda_id IS NULL
                OR c.fazenda_id = p_fazenda_id
                OR COALESCE(c.is_global, false)
                OR (c.unidade_id IS NOT NULL AND c.unidade_id = (SELECT f.unidade_id FROM public.fazendas f WHERE f.id = p_fazenda_id))
                OR (c.fazenda_id IS NULL AND c.unidade_id IS NULL))
    ), agr AS (
        SELECT COALESCE(NULLIF(origem, 'ESTORNO'), 'ESTORNO') AS o,
               SUM(CASE WHEN tipo = 'CREDITO' AND origem IS DISTINCT FROM 'ESTORNO' THEN valor
                        WHEN tipo = 'DEBITO'  AND origem IS NOT DISTINCT FROM 'ESTORNO' THEN -valor ELSE 0 END) AS ent,
               SUM(CASE WHEN tipo = 'DEBITO'  AND origem IS DISTINCT FROM 'ESTORNO' THEN valor
                        WHEN tipo = 'CREDITO' AND origem IS NOT DISTINCT FROM 'ESTORNO' THEN -valor ELSE 0 END) AS sai
          FROM mv GROUP BY 1
    )
    SELECT COALESCE(SUM(ent), 0), COALESCE(SUM(sai), 0),
           COALESCE(jsonb_object_agg(o, jsonb_build_object('in', ent, 'out', sai)), '{}'::jsonb)
      INTO v_in, v_out, v_por FROM agr;

    -- titulo legado ja PAGO/RECEBIDO sem baixa registrada e sem movimento no extrato: soma inteiro (como antes)
    v_in := v_in + COALESCE((
        SELECT SUM(COALESCE(c.valor_baixado, c.valor_total))
          FROM public.contas_receber c
         WHERE c.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
           AND c.status = 'RECEBIDO'
           AND COALESCE((c.data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) >= v_mes
           AND NOT EXISTS (SELECT 1 FROM public.titulos_baixas z WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id)
           AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios z WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id)), 0);
    v_out := v_out + COALESCE((
        SELECT SUM(COALESCE(c.valor_baixado, c.valor_total))
          FROM public.contas_pagar c
         WHERE c.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
           AND c.status = 'PAGO'
           AND COALESCE((c.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, c.data_vencimento) >= v_mes
           AND NOT EXISTS (SELECT 1 FROM public.titulos_baixas z WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id)
           AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios z WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id)), 0);

    RETURN jsonb_build_object('inMonth', v_in, 'outMonth', v_out, 'por_origem', v_por);
END $function$;

COMMIT;
