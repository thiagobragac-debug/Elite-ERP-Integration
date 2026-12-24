-- Lote 8 (FIN-07): estornar um pagamento em Contas a Pagar deixava a linha do extrato presa como "conciliada"; e o
-- "Desfazer" da conciliação estornava a última baixa do título, que podia ser outra.
--   * o estorno devolve a linha do extrato para "pendente";
--   * linha conciliada com vários títulos: o estorno de um só é recusado, com o caminho certo;
--   * desfazer a conciliação estorna exatamente a baixa daquela linha, na data dela se o mês estiver aberto.
create or replace function public.fn_periodo_contabil_aberto(p_tenant uuid, p_fazenda uuid, p_data date)
returns boolean language plpgsql security definer set search_path to 'public' as $function$
begin
    perform public.fn_periodo_contabil_exigir(p_tenant, p_fazenda, p_data);
    return true;
exception when raise_exception then
    return false;
end $function$;
revoke all on function public.fn_periodo_contabil_aberto(uuid, uuid, date) from public, anon, authenticated;

do $guarda$
begin
  if md5(pg_get_functiondef('public.financeiro_estornar_baixa(text,uuid,text,uuid,date)'::regprocedure)) <> '628f640940f8ced91356f855c93ba6ac' then
    raise exception 'financeiro_estornar_baixa mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.financeiro_desfazer_linha(uuid)'::regprocedure)) <> '52f3072a62c82f72d511d126d1da0632' then
    raise exception 'financeiro_desfazer_linha mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- FIN-07: a linha do extrato acompanha o estorno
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
    v_desfazendo boolean := COALESCE(current_setting('app.desfaz_conciliacao', true), '') = '1';
    v_linhas   int := 0;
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
    IF m.id IS NOT NULL AND NOT v_desfazendo THEN
        IF EXISTS (SELECT 1 FROM public.extrato_linha_titulos z JOIN public.extrato_linha_titulos o ON o.linha_id = z.linha_id AND o.id <> z.id
                    WHERE z.movimento_id = m.id) THEN
            RAISE EXCEPTION 'CONCILIADO_COM_OUTROS: este pagamento foi conciliado com o extrato junto com outros títulos. Desfaça a conciliação do lançamento em Conciliação Bancária e concilie de novo com os títulos certos.'
                USING ERRCODE = '22023';
        END IF;
        UPDATE public.extrato_linhas l
           SET status = 'PENDENTE', titulo_tipo = NULL, titulo_id = NULL, titulo_criado = false, movimento_id = NULL,
               observacao = 'Voltou a pendente: o pagamento foi estornado', resolvido_em = NULL
         WHERE l.tenant_id = v_tenant AND l.status = 'CONCILIADA'
           AND (l.movimento_id = m.id OR l.id IN (SELECT z.linha_id FROM public.extrato_linha_titulos z WHERE z.movimento_id = m.id));
        GET DIAGNOSTICS v_linhas = ROW_COUNT;
        DELETE FROM public.extrato_linha_titulos z WHERE z.movimento_id = m.id;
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
    RETURN jsonb_build_object('estornado', true, 'movimento_estornado', m.id IS NOT NULL, 'valor', v_valor, 'conciliacao_reaberta', v_linhas > 0,
                              'saldo', CASE WHEN v_novo.status = 'PENDENTE' THEN v_novo.valor_total ELSE 0 END);
END $function$;

-- FIN-07: estorna a baixa desta linha, e só ela
CREATE OR REPLACE FUNCTION public.financeiro_desfazer_linha(p_linha_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    v_t      record;
    v_b      record;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.extrato_linhas zzl JOIN public.contas_bancarias zzc ON zzc.id = zzl.conta_bancaria_id WHERE zzl.id = p_linha_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND OR l.status = 'PENDENTE' THEN
        RAISE EXCEPTION 'Lançamento não encontrado ou ainda pendente.' USING ERRCODE = '22023';
    END IF;

    PERFORM set_config('app.desfaz_conciliacao', '1', true);
    IF l.status = 'CONCILIADA' AND l.titulo_id IS NOT NULL THEN
        IF l.movimento_id IS NULL THEN
            PERFORM public.financeiro_estornar_baixa(l.titulo_tipo, l.titulo_id, 'Conciliação desfeita');
        ELSE
            -- baixa já estornada por fora: não há o que estornar, só a linha volta
            FOR v_b IN SELECT b.id, mv.data, cb.fazenda_id
                         FROM public.titulos_baixas b
                         JOIN public.movimentos_bancarios mv ON mv.id = b.movimento_id
                         JOIN public.contas_bancarias cb ON cb.id = mv.conta_bancaria_id
                        WHERE b.tenant_id = v_tenant AND b.movimento_id = l.movimento_id AND NOT b.estornada LOOP
                PERFORM public.financeiro_estornar_baixa(l.titulo_tipo, l.titulo_id, 'Conciliação desfeita', v_b.id,
                    CASE WHEN public.fn_periodo_contabil_aberto(v_tenant, v_b.fazenda_id, v_b.data) THEN v_b.data END);
            END LOOP;
        END IF;
        IF l.titulo_criado THEN
            -- o título só existia por causa desta linha: não deixa lançamento órfão em aberto
            IF l.titulo_tipo = 'PAGAR' THEN
                DELETE FROM public.contas_pagar WHERE id = l.titulo_id AND tenant_id = v_tenant AND status = 'PENDENTE';
            ELSE
                DELETE FROM public.contas_receber WHERE id = l.titulo_id AND tenant_id = v_tenant AND status = 'PENDENTE';
            END IF;
        END IF;
    ELSIF l.status = 'CONCILIADA' THEN
        -- PCT-17b: lançamento conciliado com vários títulos: estorna a baixa de cada um
        FOR v_t IN SELECT z.titulo_tipo, z.titulo_id, b.id AS baixa, mv.data, cb.fazenda_id
                     FROM public.extrato_linha_titulos z
                     JOIN public.titulos_baixas b ON b.movimento_id = z.movimento_id AND b.titulo_id = z.titulo_id AND NOT b.estornada
                     JOIN public.movimentos_bancarios mv ON mv.id = b.movimento_id
                     JOIN public.contas_bancarias cb ON cb.id = mv.conta_bancaria_id
                    WHERE z.linha_id = p_linha_id AND z.tenant_id = v_tenant LOOP
            PERFORM public.financeiro_estornar_baixa(v_t.titulo_tipo, v_t.titulo_id, 'Conciliação desfeita', v_t.baixa,
                CASE WHEN public.fn_periodo_contabil_aberto(v_tenant, v_t.fazenda_id, v_t.data) THEN v_t.data END);
        END LOOP;
        DELETE FROM public.extrato_linha_titulos WHERE linha_id = p_linha_id AND tenant_id = v_tenant;
    END IF;

    PERFORM set_config('app.desfaz_conciliacao', '', true);

    UPDATE public.extrato_linhas
       SET status = 'PENDENTE', titulo_tipo = NULL, titulo_id = NULL, titulo_criado = false, movimento_id = NULL,
           observacao = NULL, resolvido_em = NULL
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('desfeita', true);
END $function$;

-- Linhas que ficaram presas antes desta correção voltam a pendente.
update public.extrato_linhas l
   set status = 'PENDENTE', titulo_tipo = null, titulo_id = null, titulo_criado = false, movimento_id = null,
       observacao = 'Voltou a pendente: o pagamento foi estornado', resolvido_em = null
 where l.status = 'CONCILIADA' and l.movimento_id is not null
   and exists (select 1 from public.movimentos_bancarios e where e.estorno_de = l.movimento_id);
