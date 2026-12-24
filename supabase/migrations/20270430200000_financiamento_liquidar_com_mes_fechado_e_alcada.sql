-- Lote 8 (FIN-04): liquidar ou cancelar crédito rural travava em dois casos comuns:
--   1) mês da contratação já fechado: o sistema conferia a data do contrato, não a do fato;
--   2) com regra de aprovação de contas a pagar: o título da liquidação nascia e era pago no mesmo instante, sem
--      chance de alguém aprovar.
-- Agora (1) confere o mês do vencimento da parcela, que é onde os juros dela entram no DRE; (2) quando a regra exige,
-- a liquidação fica aguardando: o título vai para a aprovação e o contrato só vira "liquidado" quando ele é pago.

do $guarda$
begin
  if md5(pg_get_functiondef('public.check_periodo_aberto_fn()'::regprocedure)) <> 'c7783fb65496728e3e12fa6982444ca6' then
    raise exception 'check_periodo_aberto_fn mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.financeiro_cancelar_financiamento(uuid,text)'::regprocedure)) <> '1e6b13c56a9aacfdf41142860836c0ae' then
    raise exception 'financeiro_cancelar_financiamento mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.financeiro_liquidar_financiamento(uuid,date,numeric,uuid)'::regprocedure)) <> '45edc13ca0377dde0d4a579d057d171e' then
    raise exception 'financeiro_liquidar_financiamento mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.tr_financiamento_estorno_liquidacao()'::regprocedure)) <> '6674372ef14547f9df1ed204089f5c00' then
    raise exception 'tr_financiamento_estorno_liquidacao mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- FIN-04: parcela de contrato cancelada pela própria tela de crédito confere o mês do vencimento dela
CREATE OR REPLACE FUNCTION public.check_periodo_aberto_fn()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_data    date;
    v_data2   date;
    v_tenant  uuid;
    v_fazenda uuid;
    v_mudou   boolean;
BEGIN
    IF TG_TABLE_NAME = 'movimentacoes_estoque' THEN
        v_data := (CASE WHEN TG_OP = 'DELETE' THEN OLD.data_movimentacao ELSE NEW.data_movimentacao END)::date;
        v_tenant := CASE WHEN TG_OP = 'DELETE' THEN OLD.tenant_id ELSE NEW.tenant_id END;
        v_fazenda := CASE WHEN TG_OP = 'DELETE' THEN OLD.fazenda_id ELSE NEW.fazenda_id END;
    ELSIF TG_TABLE_NAME = 'notas_fiscais' THEN
        v_data := (CASE WHEN TG_OP = 'DELETE' THEN OLD.data_emissao ELSE NEW.data_emissao END);
        v_tenant := CASE WHEN TG_OP = 'DELETE' THEN OLD.tenant_id ELSE NEW.tenant_id END;
        v_fazenda := CASE WHEN TG_OP = 'DELETE' THEN OLD.company_id ELSE NEW.company_id END;
    ELSIF TG_TABLE_NAME IN ('contas_pagar', 'contas_receber') THEN
        -- Baixa, estorno e compensação: a data do dinheiro já é conferida no extrato.
        IF COALESCE(current_setting('app.fin_baixa', true), '') = '1' THEN
            RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
        END IF;
        IF TG_OP = 'INSERT' THEN
            v_data := public.fn_titulo_competencia(NEW.data_emissao, NEW.created_at);
            v_tenant := NEW.tenant_id; v_fazenda := NEW.fazenda_id;
        ELSIF TG_OP = 'DELETE' THEN
            v_data := public.fn_titulo_competencia(OLD.data_emissao, OLD.created_at);
            v_tenant := OLD.tenant_id; v_fazenda := OLD.fazenda_id;
        ELSE
            v_mudou := NEW.valor_total IS DISTINCT FROM OLD.valor_total
                    OR NEW.data_emissao IS DISTINCT FROM OLD.data_emissao
                    OR NEW.categoria_id IS DISTINCT FROM OLD.categoria_id
                    -- o resultado também é lido por fazenda e por centro de custo
                    OR NEW.fazenda_id IS DISTINCT FROM OLD.fazenda_id
                    OR NULLIF(btrim(NEW.centro_custo), '') IS DISTINCT FROM NULLIF(btrim(OLD.centro_custo), '')
                    OR (upper(COALESCE(NEW.status, '')) = 'CANCELADO' AND upper(COALESCE(OLD.status, '')) <> 'CANCELADO');
            IF NOT v_mudou THEN
                IF TG_TABLE_NAME = 'contas_pagar' THEN
                    v_mudou := NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id;
                ELSE
                    v_mudou := (to_jsonb(NEW) -> 'cliente_id') IS DISTINCT FROM (to_jsonb(OLD) -> 'cliente_id');
                END IF;
            END IF;
            IF NOT v_mudou THEN
                RETURN NEW;
            END IF;
            IF TG_TABLE_NAME = 'contas_pagar' AND COALESCE(current_setting('app.fin_contrato', true), '') = '1' THEN
                PERFORM public.fn_periodo_contabil_exigir(NEW.tenant_id, NEW.fazenda_id, NEW.data_vencimento);
                RETURN NEW;
            END IF;
            -- Confere a competência de antes e a de depois (mudar a emissão de mês fechado para aberto não escapa).
            v_data := public.fn_titulo_competencia(OLD.data_emissao, OLD.created_at);
            v_data2 := public.fn_titulo_competencia(NEW.data_emissao, NEW.created_at);
            v_tenant := NEW.tenant_id; v_fazenda := NEW.fazenda_id;
        END IF;
    ELSE
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;

    PERFORM public.fn_periodo_contabil_exigir(v_tenant, v_fazenda, v_data);
    IF v_data2 IS NOT NULL AND v_data2 IS DISTINCT FROM v_data THEN
        PERFORM public.fn_periodo_contabil_exigir(v_tenant, v_fazenda, v_data2);
    END IF;

    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$function$;

CREATE OR REPLACE FUNCTION public.financeiro_cancelar_financiamento(p_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    f        record;
    m        record;
    v_n      int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cancelar crédito no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO f FROM public.financiamentos WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM auth_helpers.exige_fazenda(f.fazenda_id); /*pct05-fazenda*/
    IF f.status <> 'ATIVO' THEN
        RAISE EXCEPTION 'Só se cancela contrato ativo (situação atual: %).', lower(f.status) USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.contas_pagar c
                WHERE c.financiamento_id = p_id AND (upper(COALESCE(c.status, '')) = 'PAGO' OR COALESCE(c.valor_pago, 0) > 0))
       OR EXISTS (SELECT 1 FROM public.titulos_baixas b JOIN public.contas_pagar c ON c.id = b.titulo_id AND b.titulo_tipo = 'PAGAR'
                   WHERE c.financiamento_id = p_id AND NOT b.estornada) THEN
        RAISE EXCEPTION 'Há parcela paga neste contrato. Estorne as baixas em Contas a Pagar antes de cancelar, ou use a liquidação antecipada.' USING ERRCODE = '22023';
    END IF;

    SELECT mv.* INTO m FROM public.movimentos_bancarios mv
     WHERE mv.tenant_id = v_tenant AND mv.financiamento_id = p_id AND mv.origem = 'FINANCIAMENTO'
       AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id)
     ORDER BY mv.created_at DESC LIMIT 1;
    IF FOUND THEN
        PERFORM set_config('app.fin_saldo', '1', true);
        PERFORM 1 FROM public.contas_bancarias WHERE id = m.conta_bancaria_id FOR UPDATE;
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, estorno_de, financiamento_id)
        VALUES (v_tenant, m.conta_bancaria_id, v_hoje, 'DEBITO', m.valor,
                left('Estorno da liberação de crédito: ' || f.descricao || ' — ' || v_motivo, 300), 'ESTORNO', m.id, p_id);
        UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual - m.valor, 2) WHERE id = m.conta_bancaria_id;
        PERFORM set_config('app.fin_saldo', '', true);
    END IF;

    PERFORM set_config('app.origem_titulo', '1', true);
    PERFORM set_config('app.fin_contrato', '1', true);
    UPDATE public.contas_pagar SET status = 'CANCELADO'
     WHERE financiamento_id = p_id AND tenant_id = v_tenant AND upper(COALESCE(status, '')) = 'PENDENTE';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    PERFORM set_config('app.fin_contrato', '', true);
    PERFORM set_config('app.origem_titulo', '', true);

    UPDATE public.financiamentos SET status = 'CANCELADO', cancelado_em = now(), cancelado_motivo = v_motivo WHERE id = p_id;
    RETURN jsonb_build_object('financiamento_id', p_id, 'parcelas_canceladas', v_n, 'liberacao_estornada', m.id IS NOT NULL, 'valor', COALESCE(m.valor, 0));
END $function$;

-- FIN-04: com regra de aprovação, a liquidação aguarda em vez de falhar
CREATE OR REPLACE FUNCTION public.financeiro_liquidar_financiamento(p_id uuid, p_data date, p_valor numeric, p_conta uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    f        record;
    v_princ  numeric;
    v_am     numeric;
    v_ju     numeric;
    v_abertas int;
    v_cat    uuid;
    v_tit    uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode liquidar crédito no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 OR p_data IS NULL OR p_conta IS NULL THEN
        RAISE EXCEPTION 'Informe a data, o valor negociado e a conta de onde sai o pagamento.' USING ERRCODE = '22023';
    END IF;
    IF p_data > v_hoje THEN RAISE EXCEPTION 'A data do pagamento não pode ser futura.' USING ERRCODE = '22023'; END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = p_conta AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conta bancária inválida.' USING ERRCODE = '22023'; END IF;
    SELECT * INTO f FROM public.financiamentos WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM auth_helpers.exige_fazenda(f.fazenda_id); /*pct05-fazenda*/
    IF f.status <> 'ATIVO' THEN
        RAISE EXCEPTION 'Só se liquida contrato ativo (situação atual: %).', lower(f.status) USING ERRCODE = '22023';
    END IF;

    IF EXISTS (SELECT 1 FROM public.contas_pagar c
                WHERE c.financiamento_id = p_id AND c.tenant_id = v_tenant AND upper(COALESCE(c.status, '')) = 'PENDENTE'
                  AND c.descricao LIKE 'Liquidação antecipada — %') THEN
        RAISE EXCEPTION 'Este contrato já tem uma liquidação aguardando aprovação ou pagamento. Conclua em Contas a Pagar ou desista dela antes de liquidar de novo.' USING ERRCODE = '22023';
    END IF;

    SELECT count(*), COALESCE(sum(COALESCE(c.valor_amortizacao, c.valor_total)), 0)
      INTO v_abertas, v_princ
      FROM public.contas_pagar c
     WHERE c.financiamento_id = p_id AND c.tenant_id = v_tenant AND upper(COALESCE(c.status, '')) = 'PENDENTE';
    IF v_abertas = 0 THEN RAISE EXCEPTION 'Este contrato não tem parcela em aberto.' USING ERRCODE = '22023'; END IF;
    IF EXISTS (SELECT 1 FROM public.contas_pagar c
                WHERE c.financiamento_id = p_id AND upper(COALESCE(c.status, '')) = 'PENDENTE' AND COALESCE(c.valor_pago, 0) > 0) THEN
        RAISE EXCEPTION 'Há parcela com baixa parcial. Estorne ou conclua essa baixa em Contas a Pagar antes de liquidar.' USING ERRCODE = '22023';
    END IF;

    v_am := least(v_valor, v_princ);
    v_ju := round(v_valor - v_am, 2);
    v_cat := public.fn_categoria_financeira(v_tenant, 'Financiamentos', '#7c3aed');

    PERFORM set_config('app.origem_titulo', '1', true);
    PERFORM set_config('app.fin_contrato', '1', true);
    UPDATE public.contas_pagar SET status = 'CANCELADO'
     WHERE financiamento_id = p_id AND tenant_id = v_tenant AND upper(COALESCE(status, '')) = 'PENDENTE';
    PERFORM set_config('app.fin_contrato', '', true);
    PERFORM set_config('app.origem_titulo', '', true);

    INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id,
                                     metodo_pagamento, centro_custo, financiamento_id, data_emissao, documento, valor_juros, valor_amortizacao)
    VALUES (v_tenant, f.fazenda_id, left('Liquidação antecipada — ' || f.descricao, 190), v_valor, p_data, 'PENDENTE', v_cat,
            'Débito em conta', 'administrativo', p_id, p_data, f.numero_cedula, v_ju, round(v_am, 2))
    RETURNING id INTO v_tit;

    -- A regra de aprovação alcança este valor: o contrato segue ativo, só com o título da liquidação em aberto.
    -- Aprovado e pago em Contas a Pagar, o gatilho do título conclui a liquidação.
    IF public.fn_titulo_situacao_alcada(v_tenant, v_tit, NULL) IS NOT NULL THEN
        RETURN jsonb_build_object('financiamento_id', p_id, 'parcelas_canceladas', v_abertas, 'titulo_id', v_tit,
                                  'valor', v_valor, 'amortizacao', round(v_am, 2), 'juros', v_ju, 'aguarda_aprovacao', true);
    END IF;
    PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[v_tit], p_conta, p_data, 0, 0);

    UPDATE public.financiamentos SET status = 'LIQUIDADO', liquidado_em = p_data, liquidado_valor = v_valor WHERE id = p_id;
    RETURN jsonb_build_object('financiamento_id', p_id, 'parcelas_canceladas', v_abertas, 'titulo_id', v_tit,
                              'valor', v_valor, 'amortizacao', round(v_am, 2), 'juros', v_ju, 'aguarda_aprovacao', false);
END $function$;

-- FIN-04: título da liquidação pago conclui o contrato; estornado, reabre (como já era)
CREATE OR REPLACE FUNCTION public.tr_financiamento_estorno_liquidacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    f record;
BEGIN
    IF NEW.financiamento_id IS NOT NULL AND NEW.descricao LIKE 'Liquidação antecipada — %'
       AND upper(COALESCE(NEW.status, '')) = 'PAGO' AND upper(COALESCE(OLD.status, '')) = 'PENDENTE' THEN
        UPDATE public.financiamentos
           SET status = 'LIQUIDADO', liquidado_valor = COALESCE(NEW.valor_original, NEW.valor_total),
               liquidado_em = COALESCE((NEW.data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, public.fn_hoje())
         WHERE id = NEW.financiamento_id AND tenant_id = NEW.tenant_id AND status = 'ATIVO';
        RETURN NEW;
    END IF;
    IF NEW.financiamento_id IS NULL
       OR upper(COALESCE(OLD.status, '')) <> 'PAGO' OR upper(COALESCE(NEW.status, '')) <> 'PENDENTE'
       OR NEW.descricao NOT LIKE 'Liquidação antecipada — %' THEN
        RETURN NEW;
    END IF;
    SELECT * INTO f FROM public.financiamentos WHERE id = NEW.financiamento_id AND tenant_id = NEW.tenant_id FOR UPDATE;
    IF NOT FOUND OR f.status <> 'LIQUIDADO' THEN RETURN NEW; END IF;

    PERFORM set_config('app.origem_titulo', '1', true);
    UPDATE public.contas_pagar SET status = 'CANCELADO' WHERE id = NEW.id;
    -- parcelas que a liquidação cancelou (num contrato liquidado só ela cancela parcela)
    UPDATE public.contas_pagar SET status = 'PENDENTE'
     WHERE financiamento_id = f.id AND tenant_id = f.tenant_id AND id <> NEW.id
       AND upper(COALESCE(status, '')) = 'CANCELADO' AND descricao NOT LIKE 'Liquidação antecipada — %';
    PERFORM set_config('app.origem_titulo', '', true);
    UPDATE public.financiamentos SET status = 'ATIVO', liquidado_em = NULL, liquidado_valor = NULL WHERE id = f.id;
    RETURN NULL;
END $function$;

-- Desistir da liquidação que ainda não foi paga (recusada na aprovação ou mudou de ideia): as parcelas voltam.
create or replace function public.financeiro_desistir_liquidacao(p_id uuid, p_motivo text)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_motivo text := btrim(coalesce(p_motivo, ''));
    f record;
    t record;
    v_n int;
begin
    if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('financeiro', 'write') then
        raise exception 'Acesso Negado: seu perfil não pode alterar crédito no Financeiro.' using errcode = '42501';
    end if;
    if length(v_motivo) < 5 then
        raise exception 'Informe o motivo (mínimo 5 caracteres).' using errcode = '22023';
    end if;
    select * into f from public.financiamentos where id = p_id and tenant_id = v_tenant for update;
    if not found then raise exception 'Contrato não encontrado.' using errcode = '23503'; end if;
    perform auth_helpers.exige_fazenda(f.fazenda_id);
    select c.* into t from public.contas_pagar c
     where c.financiamento_id = p_id and c.tenant_id = v_tenant and upper(coalesce(c.status, '')) = 'PENDENTE'
       and c.descricao like 'Liquidação antecipada — %'
     for update;
    if f.status <> 'ATIVO' or not found then
        raise exception 'Este contrato não tem liquidação aguardando pagamento.' using errcode = '22023';
    end if;
    if coalesce(t.valor_pago, 0) > 0 then
        raise exception 'A liquidação já tem pagamento parcial. Estorne em Contas a Pagar antes de desistir.' using errcode = '22023';
    end if;

    perform set_config('app.origem_titulo', '1', true);
    perform set_config('app.fin_contrato', '1', true);
    update public.contas_pagar set status = 'CANCELADO' where id = t.id;
    -- num contrato ativo, só a liquidação cancela parcela
    update public.contas_pagar set status = 'PENDENTE'
     where financiamento_id = p_id and tenant_id = v_tenant and id <> t.id
       and upper(coalesce(status, '')) = 'CANCELADO' and descricao not like 'Liquidação antecipada — %';
    get diagnostics v_n = row_count;
    perform set_config('app.fin_contrato', '', true);
    perform set_config('app.origem_titulo', '', true);

    perform public.fn_alcada_audita(v_tenant, 'financiamentos', p_id, 'UPDATE', 'Liquidação desfeita antes do pagamento: ' || v_motivo,
            jsonb_build_object('titulo_id', t.id, 'valor', t.valor_total), jsonb_build_object('parcelas_reabertas', v_n));
    return jsonb_build_object('financiamento_id', p_id, 'parcelas_reabertas', v_n);
end $function$;
revoke all on function public.financeiro_desistir_liquidacao(uuid, text) from public, anon;
grant execute on function public.financeiro_desistir_liquidacao(uuid, text) to authenticated;
