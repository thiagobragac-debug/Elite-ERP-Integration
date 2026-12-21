-- FIN-05: a permissão do Financeiro se separa por ação. Baixar títulos passa a ser o módulo "financeiro_baixa" e
-- estornar baixa/transferência/compensação e ajustar saldo, "financeiro_estorno". Perfil que NÃO marca essas
-- permissões segue a permissão geral "financeiro" (nada muda para os perfis de hoje); marcar restringe só a ação.
-- Lançar continua em financeiro:write e aprovar em financeiro:approve.

-- financeiro_baixar_parcial: 1 checagem(ns) -> financeiro_baixa
CREATE OR REPLACE FUNCTION public.financeiro_baixar_parcial(p_tipo text, p_id uuid, p_conta_id uuid, p_data date, p_valor_principal numeric, p_juros numeric DEFAULT 0, p_desconto numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_princ  numeric := round(COALESCE(p_valor_principal, 0), 2);
    v_juros  numeric := round(COALESCE(p_juros, 0), 2);
    v_desc   numeric := round(COALESCE(p_desconto, 0), 2);
    v_mov_v  numeric;
    v_conta  record;
    t        record;
    v_mov    uuid;
    v_baixa  uuid;
    v_saldo  numeric;
    v_novo   record;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = p_conta_id));

    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro_baixa', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode baixar títulos.' USING ERRCODE = '42501';
    END IF;
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data da baixa não pode ser futura (hoje é %).', to_char(v_hoje, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF v_data < DATE '2000-01-01' THEN RAISE EXCEPTION 'Data da baixa inválida.' USING ERRCODE = '22023'; END IF;
    IF v_princ < 0 OR v_juros < 0 OR v_desc < 0 THEN
        RAISE EXCEPTION 'Valor pago, juros/multa e desconto não podem ser negativos.' USING ERRCODE = '22023';
    END IF;
    v_mov_v := round(v_princ + v_juros, 2);
    IF v_mov_v <= 0 THEN RAISE EXCEPTION 'O valor da baixa deve ser maior que zero.' USING ERRCODE = '22023'; END IF;

    SELECT * INTO v_conta FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a conta bancária (ou caixa) da baixa.' USING ERRCODE = '22023'; END IF;

    IF v_tipo = 'PAGAR' THEN
        SELECT * INTO t FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT * INTO t FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título "%" está % e não pode ser baixado.', COALESCE(t.descricao, '—'), lower(COALESCE(t.status, 'sem situação'))
            USING ERRCODE = '22023';
    END IF;
    v_saldo := round(t.valor_total, 2);
    IF round(v_princ + v_desc, 2) > v_saldo THEN
        RAISE EXCEPTION 'O valor (R$ % + desconto R$ %) é maior que o saldo em aberto do título (R$ %).',
            public.fmt_brl(v_princ), public.fmt_brl(v_desc), public.fmt_brl(v_saldo) USING ERRCODE = '22023';
    END IF;
    IF round(v_princ + v_desc, 2) <= 0 THEN
        RAISE EXCEPTION 'O valor da baixa deve ser maior que zero.' USING ERRCODE = '22023';
    END IF;

    PERFORM set_config('app.fin_baixa', '1', true);
    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id)
    VALUES (v_tenant, p_conta_id, v_data, CASE WHEN v_tipo = 'PAGAR' THEN 'DEBITO' ELSE 'CREDITO' END, v_mov_v,
            left(CASE WHEN v_tipo = 'PAGAR' THEN 'Pagamento' ELSE 'Recebimento' END
                 || CASE WHEN round(v_princ + v_desc, 2) < v_saldo THEN ' parcial' ELSE '' END
                 || ': ' || COALESCE(t.descricao, 'título'), 200), v_tipo, v_tipo, p_id)
    RETURNING id INTO v_mov;
    UPDATE public.contas_bancarias
       SET saldo_atual = round(saldo_atual + CASE WHEN v_tipo = 'PAGAR' THEN -v_mov_v ELSE v_mov_v END, 2)
     WHERE id = p_conta_id;

    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, juros_multa, desconto,
                                       valor_movimento, conta_bancaria_id, movimento_id, tipo)
    VALUES (v_tenant, v_tipo, p_id, v_data, v_princ, v_juros, v_desc, v_mov_v, p_conta_id, v_mov, 'DINHEIRO')
    RETURNING id INTO v_baixa;
    PERFORM public.fn_titulo_recalcula_baixas(v_tipo, p_id);
    PERFORM set_config('app.fin_baixa', '', true);
    PERFORM set_config('app.fin_saldo', '', true);

    IF v_tipo = 'PAGAR' THEN
        SELECT status, valor_total, valor_pago INTO v_novo FROM public.contas_pagar WHERE id = p_id;
    ELSE
        SELECT status, valor_total, valor_pago INTO v_novo FROM public.contas_receber WHERE id = p_id;
    END IF;
    RETURN jsonb_build_object('baixa', v_baixa, 'movimento', v_mov, 'valor_movimento', v_mov_v,
        'quitado', v_novo.status <> 'PENDENTE',
        'saldo', CASE WHEN v_novo.status = 'PENDENTE' THEN v_novo.valor_total ELSE 0 END,
        'saldo_conta', (SELECT saldo_atual FROM public.contas_bancarias WHERE id = p_conta_id));
END $function$;

-- financeiro_baixar_titulos: 1 checagem(ns) -> financeiro_baixa
CREATE OR REPLACE FUNCTION public.financeiro_baixar_titulos(p_tipo text, p_ids uuid[], p_conta_id uuid, p_data date, p_juros numeric DEFAULT 0, p_desconto numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_tenant_efetivo();
    v_tipo    text := upper(COALESCE(p_tipo, ''));
    v_ids     uuid[];
    v_id      uuid;
    v_saldo   numeric;
    v_juros   numeric := round(COALESCE(p_juros, 0), 2);
    v_desc    numeric := round(COALESCE(p_desconto, 0), 2);
    v_total   numeric := 0;
    v_n       int := 0;
    r         jsonb;
BEGIN
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN
        RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro_baixa', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode baixar títulos.' USING ERRCODE = '42501';
    END IF;
    SELECT array_agg(DISTINCT x) INTO v_ids FROM unnest(COALESCE(p_ids, '{}'::uuid[])) x WHERE x IS NOT NULL;
    IF v_ids IS NULL OR cardinality(v_ids) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um título.' USING ERRCODE = '22023';
    END IF;
    IF cardinality(v_ids) > 200 THEN
        RAISE EXCEPTION 'Baixe no máximo 200 títulos por vez.' USING ERRCODE = '22023';
    END IF;
    IF v_juros < 0 OR v_desc < 0 THEN
        RAISE EXCEPTION 'Juros/multa e desconto não podem ser negativos.' USING ERRCODE = '22023';
    END IF;
    IF cardinality(v_ids) > 1 AND (v_juros <> 0 OR v_desc <> 0) THEN
        RAISE EXCEPTION 'Juros, multa e desconto só valem na baixa de um título por vez.' USING ERRCODE = '22023';
    END IF;

    FOREACH v_id IN ARRAY v_ids LOOP
        IF v_tipo = 'PAGAR' THEN
            SELECT valor_total INTO v_saldo FROM public.contas_pagar WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        ELSE
            SELECT valor_total INTO v_saldo FROM public.contas_receber WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        END IF;
        IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
        IF v_desc > v_saldo THEN
            RAISE EXCEPTION 'O desconto é maior que o saldo do título.' USING ERRCODE = '22023';
        END IF;
        r := public.financeiro_baixar_parcial(v_tipo, v_id, p_conta_id, p_data, round(v_saldo - v_desc, 2), v_juros, v_desc);
        v_total := v_total + (r->>'valor_movimento')::numeric;
        v_n := v_n + 1;
    END LOOP;
    RETURN jsonb_build_object('baixados', v_n, 'total', v_total,
        'saldo_conta', (SELECT saldo_atual FROM public.contas_bancarias WHERE id = p_conta_id));
END $function$;

-- financeiro_estornar_baixa: 1 checagem(ns) -> financeiro_estorno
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
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro_estorno', 'write') THEN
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
END $function$;

-- financeiro_estornar_transferencia: 1 checagem(ns) -> financeiro_estorno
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
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(zzc.fazenda_id) FROM public.movimentos_bancarios zzm JOIN public.contas_bancarias zzc ON zzc.id = zzm.conta_bancaria_id WHERE zzm.transferencia_id = p_transferencia_id;

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro_estorno', 'write') THEN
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
END $function$;

-- estornar_compensacao: 1 checagem(ns) -> financeiro_estorno
CREATE OR REPLACE FUNCTION public.estornar_compensacao(p_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    c        public.adiantamentos_compensacoes%ROWTYPE;
    a        public.adiantamentos%ROWTYPE;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zza.fazenda_id FROM public.adiantamentos_compensacoes zzk JOIN public.adiantamentos zza ON zza.id = zzk.adiantamento_id WHERE zzk.id = p_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro_estorno', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar compensações.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023'; END IF;
    SELECT * INTO c FROM public.adiantamentos_compensacoes WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Compensação não encontrada.' USING ERRCODE = '23503'; END IF;
    IF c.estornada THEN RAISE EXCEPTION 'Compensação já estornada.' USING ERRCODE = '22023'; END IF;
    SELECT * INTO a FROM public.adiantamentos WHERE id = c.adiantamento_id FOR UPDATE;

    IF c.titulo_tipo = 'RECEBER' THEN
        PERFORM 1 FROM public.contas_receber WHERE id = c.titulo_id FOR UPDATE;
    ELSE
        PERFORM 1 FROM public.contas_pagar WHERE id = c.titulo_id FOR UPDATE;
    END IF;

    PERFORM set_config('app.adiant_estorno', '1', true);
    UPDATE public.adiantamentos_compensacoes SET estornada = true, estornada_motivo = v_motivo WHERE id = c.id;
    UPDATE public.titulos_baixas SET estornada = true, estorno_motivo = v_motivo, estornada_em = now() WHERE compensacao_id = c.id;
    PERFORM public.fn_titulo_recalcula_baixas(c.titulo_tipo, c.titulo_id);
    PERFORM set_config('app.adiant_estorno', '', true);

    UPDATE public.adiantamentos SET valor_utilizado = round(valor_utilizado - c.valor, 2), status = 'ABERTO' WHERE id = a.id AND status <> 'CANCELADO';
    RETURN jsonb_build_object('estornada', true, 'valor', c.valor);
END $function$;

-- financeiro_ajustar_saldo_conta: 1 checagem(ns) -> financeiro_estorno
CREATE OR REPLACE FUNCTION public.financeiro_ajustar_saldo_conta(p_conta_id uuid, p_novo_saldo numeric, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    c        record;
    v_dif    numeric;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = p_conta_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro_estorno', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ajustar saldo de conta.' USING ERRCODE = '42501';
    END IF;
    IF p_novo_saldo IS NULL THEN
        RAISE EXCEPTION 'Informe o novo saldo.' USING ERRCODE = '22023';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do ajuste (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO c FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Conta bancária não encontrada.' USING ERRCODE = '23503';
    END IF;
    v_dif := round(p_novo_saldo, 2) - round(COALESCE(c.saldo_atual, 0), 2);
    IF v_dif = 0 THEN
        RETURN jsonb_build_object('ajustado', false, 'saldo_conta', c.saldo_atual);
    END IF;
    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem)
    VALUES (v_tenant, p_conta_id, v_hoje, CASE WHEN v_dif > 0 THEN 'CREDITO' ELSE 'DEBITO' END, abs(v_dif),
            left('Ajuste de saldo: ' || btrim(p_motivo), 300), 'AJUSTE');
    UPDATE public.contas_bancarias SET saldo_atual = round(p_novo_saldo, 2) WHERE id = p_conta_id;
    PERFORM set_config('app.fin_saldo', '', true);
    RETURN jsonb_build_object('ajustado', true, 'diferenca', v_dif, 'saldo_conta', round(p_novo_saldo, 2));
END $function$;
