-- PCT-35 (FIN-16): estorno de baixa, de transferência e cancelamento de adiantamento com a data original.
-- Parte das definições VIVAS (conferidas por md5 abaixo; se alguma mudou no banco, a migration aborta).
--   Novo parâmetro opcional p_data_estorno (padrão: hoje). Aceita hoje ou a data do movimento original, quando o mês dela
--   está aberto (fn_periodo_contabil_exigir recusa mês fechado com a mensagem de sempre). Outra data: erro 22023.
--   Caso de uso: baixei na conta errada no dia 28 do mês passado → desfazer na data original deixa o extrato do mês passado igual ao de antes.
-- As assinaturas antigas são removidas (senão a chamada sem o parâmetro novo ficaria ambígua).

DO $guarda$
BEGIN
    IF (SELECT md5(pg_get_functiondef('public.financeiro_estornar_baixa(text,uuid,text,uuid)'::regprocedure))) <> '32aa381fef5857d3c0b2f77109188d82' THEN
        RAISE EXCEPTION 'A função financeiro_estornar_baixa no banco mudou desde a base desta migration (md5 diferente): refazer a partir da definição viva.';
    END IF;
    IF (SELECT md5(pg_get_functiondef('public.financeiro_estornar_transferencia(uuid,text)'::regprocedure))) <> '74d379403e18ea02a6ff0cdd77b0dfcf' THEN
        RAISE EXCEPTION 'A função financeiro_estornar_transferencia no banco mudou desde a base desta migration (md5 diferente): refazer a partir da definição viva.';
    END IF;
    IF (SELECT md5(pg_get_functiondef('public.cancelar_adiantamento(uuid,text)'::regprocedure))) <> 'd1f160e77c776c720531948d4f536ad4' THEN
        RAISE EXCEPTION 'A função cancelar_adiantamento no banco mudou desde a base desta migration (md5 diferente): refazer a partir da definição viva.';
    END IF;
END $guarda$;

DROP FUNCTION IF EXISTS public.financeiro_estornar_baixa(text, uuid, text, uuid);
DROP FUNCTION IF EXISTS public.financeiro_estornar_transferencia(uuid, text);
DROP FUNCTION IF EXISTS public.cancelar_adiantamento(uuid, text);

CREATE OR REPLACE FUNCTION public.financeiro_estornar_baixa(p_tipo text, p_id uuid, p_motivo text, p_baixa uuid DEFAULT NULL::uuid, p_data_estorno date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    t        record;
    b        record;
    m        record;
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    v_pago   text;
    v_achou  boolean;
    v_valor  numeric := 0;
    v_novo   record;
    v_data_mov date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar baixas.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    v_pago := CASE WHEN v_tipo = 'PAGAR' THEN 'PAGO' ELSE 'RECEBIDO' END;

    IF v_tipo = 'PAGAR' THEN
        SELECT * INTO t FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT * INTO t FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) NOT IN ('PENDENTE', v_pago) THEN
        RAISE EXCEPTION 'Só se estorna título com baixa (situação atual: %).', lower(COALESCE(t.status, 'sem situação')) USING ERRCODE = '22023';
    END IF;

    SELECT * INTO b FROM public.titulos_baixas
     WHERE tenant_id = v_tenant AND titulo_tipo = v_tipo AND titulo_id = p_id AND NOT estornada AND tipo = 'DINHEIRO'
       AND (p_baixa IS NULL OR id = p_baixa)
     ORDER BY created_at DESC, id DESC LIMIT 1;
    v_achou := FOUND;
    IF NOT v_achou AND (p_baixa IS NOT NULL OR upper(COALESCE(t.status, '')) = 'PENDENTE') THEN
        RAISE EXCEPTION 'Este título não tem baixa em dinheiro para estornar.' USING ERRCODE = '22023';
    END IF;

    IF NOT v_achou AND EXISTS (SELECT 1 FROM public.titulos_baixas z
                                WHERE z.titulo_tipo = v_tipo AND z.titulo_id = p_id AND NOT z.estornada) THEN
        RAISE EXCEPTION 'Este título foi quitado por compensação de adiantamento. Estorne a compensação em Financeiro > Adiantamentos.'
            USING ERRCODE = '22023';
    END IF;

    PERFORM set_config('app.fin_baixa', '1', true);
    PERFORM set_config('app.fin_saldo', '1', true);

    IF v_achou THEN
        SELECT mv.* INTO m FROM public.movimentos_bancarios mv WHERE mv.id = b.movimento_id;
    ELSE
        -- título pago anterior ao livro e sem linha: usa o último movimento não estornado, como antes
        SELECT mv.* INTO m FROM public.movimentos_bancarios mv
         WHERE mv.tenant_id = v_tenant AND mv.titulo_tipo = v_tipo AND mv.titulo_id = p_id AND mv.origem IN ('PAGAR', 'RECEBER')
           AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id)
         ORDER BY mv.created_at DESC LIMIT 1;
    END IF;
    -- FIN-16: o estorno entra hoje, ou na data da baixa original (erro de lançamento), se o mês dela estiver aberto
    IF p_data_estorno IS NOT NULL AND p_data_estorno <> v_hoje THEN
        IF m.id IS NULL OR p_data_estorno <> m.data THEN
            RAISE EXCEPTION 'Data do estorno inválida: use hoje ou a data da baixa original (%).',
                COALESCE(to_char(m.data, 'DD/MM/YYYY'), 'sem lançamento no extrato') USING ERRCODE = '22023';
        END IF;
        v_data_mov := p_data_estorno;
        PERFORM public.fn_periodo_contabil_exigir(v_tenant,
            (SELECT cb.fazenda_id FROM public.contas_bancarias cb WHERE cb.id = m.conta_bancaria_id), v_data_mov);
    END IF;
    IF m.id IS NOT NULL THEN
        v_valor := m.valor;
        PERFORM 1 FROM public.contas_bancarias WHERE id = m.conta_bancaria_id FOR UPDATE;
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id, estorno_de)
        VALUES (v_tenant, m.conta_bancaria_id, v_data_mov, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END,
                m.valor, left('Estorno: ' || COALESCE(t.descricao, 'título') || ' — ' || v_motivo, 300), 'ESTORNO',
                v_tipo, p_id, m.id);
        UPDATE public.contas_bancarias
           SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
    END IF;

    IF v_achou THEN
        UPDATE public.titulos_baixas SET estornada = true, estorno_motivo = v_motivo, estornada_em = now() WHERE id = b.id;
    ELSE
        -- sem linha no livro: reabre o título inteiro
        IF v_tipo = 'PAGAR' THEN
            UPDATE public.contas_pagar SET valor_pago = 0 WHERE id = p_id;
        ELSE
            UPDATE public.contas_receber SET valor_pago = 0 WHERE id = p_id;
        END IF;
    END IF;
    PERFORM public.fn_titulo_recalcula_baixas(v_tipo, p_id);
    PERFORM set_config('app.fin_baixa', '', true);
    PERFORM set_config('app.fin_saldo', '', true);

    IF v_tipo = 'PAGAR' THEN
        SELECT status, valor_total INTO v_novo FROM public.contas_pagar WHERE id = p_id;
    ELSE
        SELECT status, valor_total INTO v_novo FROM public.contas_receber WHERE id = p_id;
    END IF;
    RETURN jsonb_build_object('estornado', true, 'movimento_estornado', m.id IS NOT NULL, 'valor', v_valor,
                              'saldo', CASE WHEN v_novo.status = 'PENDENTE' THEN v_novo.valor_total ELSE 0 END);
END $function$
;

CREATE OR REPLACE FUNCTION public.financeiro_estornar_transferencia(p_transferencia_id uuid, p_motivo text, p_data_estorno date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    m        record;
    n        int := 0;
    v_data_mov date;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar transferências.' USING ERRCODE = '42501';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id IN (
        SELECT conta_bancaria_id FROM public.movimentos_bancarios WHERE transferencia_id = p_transferencia_id AND tenant_id = v_tenant)
        ORDER BY id FOR UPDATE;
    PERFORM set_config('app.fin_saldo', '1', true);
    FOR m IN SELECT * FROM public.movimentos_bancarios mv
              WHERE mv.tenant_id = v_tenant AND mv.transferencia_id = p_transferencia_id AND mv.origem = 'TRANSFERENCIA'
                AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id) LOOP
        -- FIN-16: hoje, ou a data da transferência original (erro de lançamento) se o mês dela estiver aberto
        v_data_mov := v_hoje;
        IF p_data_estorno IS NOT NULL AND p_data_estorno <> v_hoje THEN
            IF p_data_estorno <> m.data THEN
                RAISE EXCEPTION 'Data do estorno inválida: use hoje ou a data da transferência original (%).', to_char(m.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
            END IF;
            v_data_mov := p_data_estorno;
            PERFORM public.fn_periodo_contabil_exigir(v_tenant,
                (SELECT cb.fazenda_id FROM public.contas_bancarias cb WHERE cb.id = m.conta_bancaria_id), v_data_mov);
        END IF;
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, estorno_de, transferencia_id)
        VALUES (v_tenant, m.conta_bancaria_id, v_data_mov, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END, m.valor,
                left('Estorno de transferência — ' || btrim(p_motivo), 300), 'ESTORNO', m.id, p_transferencia_id);
        UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
        n := n + 1;
    END LOOP;
    PERFORM set_config('app.fin_saldo', '', true);
    IF n = 0 THEN
        RAISE EXCEPTION 'Transferência não encontrada ou já estornada.' USING ERRCODE = '22023';
    END IF;
    RETURN jsonb_build_object('estornada', true, 'movimentos', n);
END $function$
;

CREATE OR REPLACE FUNCTION public.cancelar_adiantamento(p_id uuid, p_motivo text, p_data_estorno date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    a        public.adiantamentos%ROWTYPE;
    m        public.movimentos_bancarios%ROWTYPE;
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    v_data_mov date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cancelar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN RAISE EXCEPTION 'Informe o motivo (mínimo 5 caracteres).' USING ERRCODE = '22023'; END IF;
    SELECT * INTO a FROM public.adiantamentos WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    IF a.status = 'CANCELADO' THEN RAISE EXCEPTION 'Adiantamento já cancelado.' USING ERRCODE = '22023'; END IF;
    IF a.valor_utilizado > 0 THEN
        RAISE EXCEPTION 'Este adiantamento já foi compensado (R$ %). Estorne as compensações antes de cancelar.', public.fmt_brl(a.valor_utilizado) USING ERRCODE = '22023';
    END IF;
    IF a.origem = 'BARTER' THEN
        RAISE EXCEPTION 'Adiantamento de barter nasce do recebimento da contrapartida e não pode ser cancelado aqui.' USING ERRCODE = '22023';
    END IF;

    IF a.movimento_id IS NOT NULL THEN
        SELECT * INTO m FROM public.movimentos_bancarios WHERE id = a.movimento_id;
        PERFORM 1 FROM public.contas_bancarias WHERE id = m.conta_bancaria_id FOR UPDATE;
        -- FIN-16: hoje, ou a data do adiantamento original (erro de lançamento) se o mês dela estiver aberto
        IF p_data_estorno IS NOT NULL AND p_data_estorno <> v_hoje THEN
            IF p_data_estorno <> m.data THEN
                RAISE EXCEPTION 'Data do estorno inválida: use hoje ou a data do adiantamento original (%).', to_char(m.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
            END IF;
            v_data_mov := p_data_estorno;
            PERFORM public.fn_periodo_contabil_exigir(v_tenant,
                (SELECT cb.fazenda_id FROM public.contas_bancarias cb WHERE cb.id = m.conta_bancaria_id), v_data_mov);
        END IF;
        PERFORM set_config('app.fin_saldo', '1', true);
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id, estorno_de)
        VALUES (v_tenant, m.conta_bancaria_id, v_data_mov, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END, m.valor,
                left('Estorno de adiantamento — ' || v_motivo, 300), 'ESTORNO', 'ADIANTAMENTO', a.id, m.id);
        UPDATE public.contas_bancarias
           SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
        PERFORM set_config('app.fin_saldo', '', true);
    END IF;
    UPDATE public.adiantamentos SET status = 'CANCELADO', cancelado_motivo = v_motivo WHERE id = a.id;
    RETURN jsonb_build_object('cancelado', true);
END $function$
;

REVOKE ALL ON FUNCTION public.financeiro_estornar_baixa(text, uuid, text, uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_estornar_baixa(text, uuid, text, uuid, date) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.financeiro_estornar_transferencia(uuid, text, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_estornar_transferencia(uuid, text, date) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.cancelar_adiantamento(uuid, text, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancelar_adiantamento(uuid, text, date) TO authenticated, service_role;
