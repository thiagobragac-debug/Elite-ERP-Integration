-- Lote 14 (EST-02, EST-03, CMP-04, CMP-05, FIN-10, ROM-06)
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.rpc_pedidos_a_receber(uuid)', '1aea2445bc7c228712f14244fd549a17'),
    ('public.compensar_adiantamento(uuid,text,uuid,numeric,date)', '699509fedc395f15c510989693e94034'),
    ('public.estornar_movimentacao(uuid,uuid)', '3a9b0dcdd588b62c36204a69fbaa36b0'),
    ('public.estornar_conclusao_romaneio(uuid,uuid,text)', '2605c2ebb6be377f06f561bbc49f9c5a')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

-- EST-02: produto com movimentação não troca de unidade (100 kg virariam 100 sacos). A troca certa é por embalagem ou item novo.
CREATE OR REPLACE FUNCTION public.trg_produto_unidade_com_historico()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF lower(btrim(coalesce(NEW.unidade, ''))) IS DISTINCT FROM lower(btrim(coalesce(OLD.unidade, '')))
       AND btrim(coalesce(OLD.unidade, '')) <> ''
       AND EXISTS (SELECT 1 FROM public.movimentacoes_estoque m WHERE m.produto_id = OLD.id AND m.tenant_id = OLD.tenant_id) THEN
        RAISE EXCEPTION 'UNIDADE_COM_HISTORICO: "%" já tem movimentação em %. Para comprar em outra medida, cadastre uma embalagem; para mudar a unidade, crie outro item.', OLD.nome, OLD.unidade
            USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_produto_unidade_com_historico() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_02_produto_unidade_com_historico ON public.produtos;
CREATE TRIGGER trg_02_produto_unidade_com_historico BEFORE UPDATE OF unidade, unidade_medida ON public.produtos
  FOR EACH ROW EXECUTE FUNCTION public.trg_produto_unidade_com_historico();

-- CMP-04: pedido com nota ou recebimento não é excluído (a nota ficaria sem pedido).
CREATE OR REPLACE FUNCTION public.trg_pedido_compra_exclusao_protegida()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF EXISTS (SELECT 1 FROM public.notas_entrada n WHERE n.pedido_id = OLD.id AND n.tenant_id = OLD.tenant_id)
       OR EXISTS (SELECT 1 FROM public.recebimentos_compra r WHERE r.pedido_id = OLD.id AND r.tenant_id = OLD.tenant_id AND r.status <> 'CANCELADO') THEN
        RAISE EXCEPTION 'PEDIDO_COM_ENTREGA: o pedido % já tem nota ou recebimento. Cancele ou encerre o saldo em vez de excluir.', coalesce(OLD.numero_pedido, '')
            USING ERRCODE = 'P0001';
    END IF;
    RETURN OLD;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_pedido_compra_exclusao_protegida() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pedido_compra_exclusao_protegida ON public.pedidos_compra;
CREATE TRIGGER trg_pedido_compra_exclusao_protegida BEFORE DELETE ON public.pedidos_compra
  FOR EACH ROW EXECUTE FUNCTION public.trg_pedido_compra_exclusao_protegida();

-- CMP-05: a conferência recebe também quanto já chegou de cada item, na unidade de estoque (notas do pedido + contagens sem nota).
CREATE OR REPLACE FUNCTION public.rpc_pedidos_a_receber(p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, numero_pedido text, fornecedor text, previsao_entrega date, fazenda_id uuid, itens jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NULL OR v_tenant IS NULL
       OR NOT (public.fn_pode_modulo('logistica', 'write') OR public.fn_pode_modulo('compras', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conferir recebimentos.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT p.id, p.numero_pedido, f.nome, p.previsao_entrega, p.fazenda_id,
           (SELECT coalesce(jsonb_agg(jsonb_build_object(
                     'produto_id', pr.id, 'nome', pr.nome, 'unidade', pr.unidade,
                     'quantidade', coalesce(nullif(e ->> 'quantidade', '')::numeric, 0),
                     'ja_recebido', (SELECT coalesce(sum(coalesce(ni.quantidade_estoque, ni.quantidade * coalesce(ni.embalagem_fator, 1))), 0)
                                       FROM notas_entrada_itens ni JOIN notas_entrada n ON n.id = ni.nota_id
                                      WHERE n.pedido_id = p.id AND n.tenant_id = v_tenant AND ni.produto_id = pr.id)
                                  + (SELECT coalesce(sum(ri.quantidade), 0)
                                       FROM recebimentos_compra_itens ri JOIN recebimentos_compra rc ON rc.id = ri.recebimento_id
                                      WHERE rc.pedido_id = p.id AND rc.tenant_id = v_tenant AND rc.nota_id IS NULL
                                        AND rc.status <> 'CANCELADO' AND ri.produto_id = pr.id),
                     'embalagem_fator', coalesce(nullif(e ->> 'embalagem_fator', '')::numeric, 1),
                     'embalagem_nome', e ->> 'embalagem_nome',
                     'controla_lote', coalesce(pr.controla_lote, false),
                     'deposito_id', e ->> 'deposito_id')), '[]'::jsonb)
              FROM jsonb_array_elements(p.itens) e
              JOIN produtos pr ON pr.id::text = e ->> 'produto_id' AND pr.tenant_id = v_tenant
             WHERE coalesce(pr.is_storable, true))
      FROM pedidos_compra p
      LEFT JOIN parceiros f ON f.id = p.fornecedor_id
     WHERE p.tenant_id = v_tenant AND p.status IN ('ordered', 'partial')
       AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
     ORDER BY p.previsao_entrega NULLS LAST, p.numero_pedido
     LIMIT 200;
END $function$;

-- FIN-10: compensar adiantamento em mês fechado muda a contabilidade do mês; vale a mesma trava da baixa.
CREATE OR REPLACE FUNCTION public.compensar_adiantamento(p_adiantamento uuid, p_titulo_tipo text, p_titulo uuid, p_valor numeric, p_data date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_tt     text := upper(COALESCE(p_titulo_tipo, ''));
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    a        public.adiantamentos%ROWTYPE;
    t        record;
    v_resta  numeric;
    v_quita  boolean;
    v_parc   uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zza.fazenda_id FROM public.adiantamentos zza WHERE zza.id = p_adiantamento));

    IF v_tt NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode compensar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'O valor a compensar deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje THEN RAISE EXCEPTION 'A data da compensação não pode ser futura.' USING ERRCODE = '22023'; END IF;

    SELECT * INTO a FROM public.adiantamentos WHERE id = p_adiantamento AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM public.fn_periodo_contabil_exigir(v_tenant, a.fazenda_id, v_data);
    IF a.status <> 'ABERTO' THEN RAISE EXCEPTION 'Este adiantamento não tem saldo (situação: %).', lower(a.status) USING ERRCODE = '22023'; END IF;
    IF (a.tipo = 'CLIENTE') <> (v_tt = 'RECEBER') THEN
        RAISE EXCEPTION 'Adiantamento de % só compensa título a %.', lower(a.tipo), CASE WHEN a.tipo = 'CLIENTE' THEN 'receber' ELSE 'pagar' END USING ERRCODE = '22023';
    END IF;
    IF v_valor > round(a.valor - a.valor_utilizado, 2) THEN
        RAISE EXCEPTION 'O valor excede o saldo do adiantamento (saldo R$ %).', public.fmt_brl(a.valor - a.valor_utilizado) USING ERRCODE = '22023';
    END IF;

    IF v_tt = 'RECEBER' THEN
        SELECT id, descricao, valor_total, status, cliente_id AS parceiro INTO t FROM public.contas_receber WHERE id = p_titulo AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT id, descricao, valor_total, status, fornecedor_id AS parceiro INTO t FROM public.contas_pagar WHERE id = p_titulo AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título está % e não pode receber compensação.', lower(COALESCE(t.status, 'sem situação')) USING ERRCODE = '22023';
    END IF;
    IF t.parceiro IS DISTINCT FROM a.parceiro_id THEN
        RAISE EXCEPTION 'O título pertence a outro %.', CASE WHEN a.tipo = 'CLIENTE' THEN 'cliente' ELSE 'fornecedor' END USING ERRCODE = '22023';
    END IF;
    IF v_valor > round(t.valor_total, 2) THEN
        RAISE EXCEPTION 'O valor excede o em aberto do título (R$ %).', public.fmt_brl(t.valor_total) USING ERRCODE = '22023';
    END IF;

    v_resta := round(t.valor_total - v_valor, 2);
    v_quita := v_resta = 0;

    INSERT INTO public.adiantamentos_compensacoes (tenant_id, adiantamento_id, titulo_tipo, titulo_id, valor, quitou_titulo, data)
    VALUES (v_tenant, a.id, v_tt, p_titulo, v_valor, v_quita, v_data) RETURNING id INTO v_parc;
    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, valor_movimento, tipo, compensacao_id)
    VALUES (v_tenant, v_tt, p_titulo, v_data, v_valor, 0, 'COMPENSACAO', v_parc);
    PERFORM public.fn_titulo_recalcula_baixas(v_tt, p_titulo);
    UPDATE public.adiantamentos
       SET valor_utilizado = round(valor_utilizado + v_valor, 2),
           status = CASE WHEN round(valor_utilizado + v_valor, 2) >= valor THEN 'QUITADO' ELSE 'ABERTO' END
     WHERE id = a.id;
    RETURN jsonb_build_object('compensacao', v_parc, 'titulo_quitado', v_quita, 'resta_titulo', v_resta,
                              'saldo_adiantamento', round(a.valor - a.valor_utilizado - v_valor, 2));
END $function$;

-- EST-03: estornar a saída de uma requisição devolve a quantidade para "a atender" (antes a requisição seguia atendida).
CREATE OR REPLACE FUNCTION public.estornar_movimentacao(p_movimentacao_id uuid, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_alvo RECORD;
    v_mov RECORD;
    v_detalhe RECORD;
    v_saldo_lote NUMERIC;
    v_tag TEXT;
    v_tag_perda TEXT;
    v_doc UUID;
    v_doc_status TEXT;
    v_contra_tipo TEXT;
    v_n INT := 0;
    v_parte RECORD;
    v_soma NUMERIC;
    v_conta RECORD;
    v_valor NUMERIC;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND COALESCE(current_setting('tauze.estorno_pelo_documento', true), '') <> '1' AND NOT (public.fn_pode_modulo('logistica', 'delete') OR public.fn_pode_modulo('compras', 'delete')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para estornar movimentações de estoque.';
    END IF;
    -- Segurança multi-tenant: a função é SECURITY DEFINER, então a sessão precisa bater.
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;

    -- Trava a linha: dois estornos simultâneos não devolvem estoque duas vezes.
    SELECT * INTO v_alvo
      FROM movimentacoes_estoque
     WHERE id = p_movimentacao_id AND tenant_id = p_tenant_id
       FOR UPDATE;
    -- (FOR UPDATE não dispara o gatilho de UPDATE; só trava.)
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Movimentação não encontrada.';
    END IF;

    IF COALESCE(v_alvo.observacao, '') LIKE 'estorno_de:%' THEN
        RAISE EXCEPTION 'Esta linha já é um estorno e não pode ser estornada.';
    END IF;
    IF v_alvo.tipo NOT IN ('ENTRADA', 'in', 'SAIDA', 'out', 'TRANSFERENCIA', 'transfer') THEN
        RAISE EXCEPTION 'Movimentações do tipo % não são estornáveis; corrija com um novo ajuste de inventário.', v_alvo.tipo;
    END IF;

    -- Transferência nova: estornar uma perna estorna as duas.
    v_tag := CASE WHEN COALESCE(v_alvo.observacao, '') LIKE 'transfer_id:%' THEN v_alvo.observacao ELSE NULL END;

    -- EST-01: a transferência entre fazendas tem documento. Em trânsito, a carga ainda não chegou a lugar nenhum:
    -- só o documento a devolve à origem. O documento fica travado para não ser recebido durante o estorno.
    -- (Transferência direta, dentro da mesma fazenda, não tem documento e segue como sempre.)
    IF v_tag ~ '^transfer_id:[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$' THEN
        SELECT t.id, t.status INTO v_doc, v_doc_status
          FROM transferencias_estoque t
         WHERE t.id = substr(v_tag, 13)::uuid AND t.tenant_id = p_tenant_id
           FOR UPDATE;
        IF v_doc_status = 'EM_TRANSITO' THEN
            RAISE EXCEPTION 'TRANSFERENCIA_EM_TRANSITO: esta transferência ainda está em trânsito. Cancele em Estoque > Movimentações > Transferências e o estoque volta à origem.';
        ELSIF v_doc_status IN ('CANCELADA', 'ESTORNADA') THEN
            RAISE EXCEPTION 'TRANSFERENCIA_JA_DEVOLVIDA: esta transferência já foi % e o estoque já voltou à origem.', lower(v_doc_status);
        END IF;
        -- Recebida: o que se perdeu no caminho também é desfeito, senão a origem recebe a carga inteira e a perda fica.
        v_tag_perda := CASE WHEN v_doc IS NOT NULL THEN 'perda_transito:' || v_doc::text END;
    END IF;

    FOR v_mov IN
        SELECT *
          FROM movimentacoes_estoque
         WHERE tenant_id = p_tenant_id
           AND ( (v_tag IS NULL AND id = p_movimentacao_id)
              OR (v_tag IS NOT NULL AND observacao = v_tag)
              OR (v_tag_perda IS NOT NULL AND observacao = v_tag_perda) )
         -- PERDA primeiro (repõe no destino o que ele nunca teve), depois a ENTRADA (devolve o destino) e por fim a origem
         ORDER BY CASE WHEN observacao = v_tag_perda THEN 0 WHEN tipo IN ('ENTRADA', 'in') THEN 1 ELSE 2 END, created_at
    LOOP
        IF EXISTS (SELECT 1 FROM movimentacoes_estoque
                    WHERE tenant_id = p_tenant_id AND observacao = 'estorno_de:' || v_mov.id::TEXT) THEN
            CONTINUE WHEN v_mov.observacao = v_tag_perda;   -- a perda já tinha sido estornada sozinha
            RAISE EXCEPTION 'Movimentação já estornada.';
        END IF;

        v_contra_tipo := CASE WHEN v_mov.tipo IN ('ENTRADA', 'in') THEN 'SAIDA' ELSE 'ENTRADA' END;

        -- ENTRADA com detalhe de lote: só estorna se o lote ainda tem saldo
        IF v_mov.tipo IN ('ENTRADA', 'in') THEN
            FOR v_detalhe IN (SELECT * FROM movimentacoes_lote_detalhe WHERE movimentacao_id = v_mov.id)
            LOOP
                SELECT quantidade INTO v_saldo_lote FROM saldos_por_lote
                 WHERE produto_id = v_detalhe.produto_id AND lote = v_detalhe.lote AND deposito_id = v_mov.deposito_id;
                IF COALESCE(v_saldo_lote, 0) < v_detalhe.quantidade THEN
                    RAISE EXCEPTION 'BLOQUEIO DE ESTORNO: O lote % já sofreu consumo parcial ou total e não pode ser estornado diretamente. É necessário recompor o saldo.', v_detalhe.lote;
                END IF;
            END LOOP;
        END IF;

        -- Contra-lançamento (o razão é imutável: nada é alterado, só somado)
        BEGIN
            IF v_mov.tipo = 'SAIDA' AND NULLIF(NULLIF(btrim(COALESCE(v_mov.lote, '')), ''), 'GERAL') IS NULL THEN
                -- Saída sem lote informado: o estoque volta aos lotes que ela consumiu
                -- (mesma simulação FEFO de get_lotes_estoque), com a validade de cada um.
                v_soma := 0;
                FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(p_tenant_id, v_mov.id) LOOP
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                        custo_unitario, data_movimentacao, origem_destino, responsavel,
                        lote, data_validade, observacao
                    ) VALUES (
                        v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, v_contra_tipo, v_parte.quantidade,
                        v_mov.custo_unitario, public.fn_hoje(),
                        'Estorno de movimentação ' || left(v_mov.id::TEXT, 8),
                        'Sistema Automático',
                        v_parte.lote, v_parte.validade,
                        'estorno_de:' || v_mov.id::TEXT
                    );
                    v_soma := v_soma + v_parte.quantidade;
                END LOOP;
                -- o que a simulação não atribuiu a nenhum lote volta como estoque sem lote
                IF v_soma < v_mov.quantidade THEN
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                        custo_unitario, data_movimentacao, origem_destino, responsavel,
                        lote, data_validade, observacao
                    ) VALUES (
                        v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, v_contra_tipo, v_mov.quantidade - v_soma,
                        v_mov.custo_unitario, public.fn_hoje(),
                        'Estorno de movimentação ' || left(v_mov.id::TEXT, 8),
                        'Sistema Automático',
                        v_mov.lote, v_mov.data_validade,
                        'estorno_de:' || v_mov.id::TEXT
                    );
                END IF;
            ELSE
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                    custo_unitario, data_movimentacao, origem_destino, responsavel,
                    lote, data_validade, observacao
                ) VALUES (
                    v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, v_contra_tipo, v_mov.quantidade,
                    v_mov.custo_unitario, public.fn_hoje(),
                    'Estorno de movimentação ' || left(v_mov.id::TEXT, 8),
                    'Sistema Automático',
                    v_mov.lote, v_mov.data_validade,
                    'estorno_de:' || v_mov.id::TEXT
                );
            END IF;
        EXCEPTION WHEN OTHERS THEN
            IF SQLERRM LIKE '%NEGATIVE_STOCK_PREVENTION%' THEN
                RAISE EXCEPTION 'BLOQUEIO DE ESTORNO: o estoque desse insumo no depósito já foi consumido e não cobre o estorno. Recomponha o saldo ou faça um ajuste de inventário.';
            END IF;
            RAISE;
        END;

        -- saldos_estoque / estoque_atual: recalculados pelo gatilho do kardex a partir do
        -- contra-lançamento acima (não somar à mão: duplicaria). Só o saldo por lote,
        -- que o kardex não cobre, é ajustado aqui.
        IF v_mov.tipo IN ('ENTRADA', 'in') THEN
            FOR v_detalhe IN (SELECT * FROM movimentacoes_lote_detalhe WHERE movimentacao_id = v_mov.id)
            LOOP
                UPDATE saldos_por_lote SET quantidade = quantidade - v_detalhe.quantidade
                 WHERE produto_id = v_detalhe.produto_id AND lote = v_detalhe.lote AND deposito_id = v_mov.deposito_id;
            END LOOP;
        ELSIF v_mov.tipo IN ('SAIDA', 'out') THEN
            FOR v_detalhe IN (SELECT * FROM movimentacoes_lote_detalhe WHERE movimentacao_id = v_mov.id)
            LOOP
                UPDATE saldos_por_lote SET quantidade = quantidade + v_detalhe.quantidade
                 WHERE produto_id = v_detalhe.produto_id AND lote = v_detalhe.lote AND deposito_id = v_mov.deposito_id;
            END LOOP;
        END IF;

        v_n := v_n + 1;
    END LOOP;

    IF v_alvo.tipo IN ('ENTRADA', 'in') THEN
        SELECT c.id, c.valor_total, upper(COALESCE(c.status, '')) AS status, c.entrada_estoque_ids AS ids,
               GREATEST(COALESCE(c.valor_pago, 0), COALESCE(c.valor_baixado, 0)) AS pago
          INTO v_conta FROM contas_pagar c
         WHERE c.tenant_id = p_tenant_id AND c.entrada_estoque_ids @> ARRAY[v_alvo.id] AND upper(COALESCE(c.status, '')) <> 'CANCELADO'
           FOR UPDATE;
        IF FOUND THEN
            IF v_conta.status = 'PAGO' OR v_conta.pago > 0 THEN
                RAISE EXCEPTION 'ENTRADA_PAGA: a conta a pagar desta entrada já tem pagamento. Estorne o pagamento em Contas a Pagar antes de estornar a entrada.';
            END IF;
            v_valor := round(v_alvo.quantidade * COALESCE(v_alvo.custo_unitario, 0), 2);
            IF v_conta.valor_total - v_valor <= 0.01 OR NOT EXISTS (
                SELECT 1 FROM unnest(v_conta.ids) u(id)
                 WHERE NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || u.id::text)) THEN
                UPDATE contas_pagar SET status = 'CANCELADO' WHERE id = v_conta.id;
            ELSE
                UPDATE contas_pagar SET valor_total = round(v_conta.valor_total - v_valor, 2) WHERE id = v_conta.id;
            END IF;
        END IF;
    END IF;

    IF v_alvo.tipo = 'SAIDA' AND v_alvo.origem_destino LIKE '%| requisição ________' THEN
        UPDATE requisicoes_estoque q
           SET itens = x.itens,
               status = CASE WHEN x.atendido <= 0 THEN 'ABERTA' ELSE 'PARCIAL' END
          FROM (SELECT r.id, jsonb_agg(CASE WHEN i.item ->> 'produto_id' = v_alvo.produto_id::text
                                            THEN i.item || jsonb_build_object('quantidade_atendida', greatest(coalesce((i.item ->> 'quantidade_atendida')::numeric, 0) - v_alvo.quantidade, 0))
                                            ELSE i.item END ORDER BY i.n) AS itens,
                       sum(CASE WHEN i.item ->> 'produto_id' = v_alvo.produto_id::text
                                THEN greatest(coalesce((i.item ->> 'quantidade_atendida')::numeric, 0) - v_alvo.quantidade, 0)
                                ELSE coalesce((i.item ->> 'quantidade_atendida')::numeric, 0) END) AS atendido
                  FROM requisicoes_estoque r, jsonb_array_elements(r.itens) WITH ORDINALITY AS i(item, n)
                 WHERE r.tenant_id = p_tenant_id AND r.status IN ('ATENDIDA', 'PARCIAL')
                   AND left(r.id::text, 8) = right(v_alvo.origem_destino, 8)
                 GROUP BY r.id) x
         WHERE q.id = x.id;
    END IF;

    -- O documento acompanha o razão: deixa de contar como recebida (e a perda sai do DRE e do relatório de perdas).
    IF v_doc IS NOT NULL THEN
        UPDATE transferencias_estoque SET status = 'ESTORNADA' WHERE id = v_doc;
    END IF;

    RETURN jsonb_build_object('success', true, 'movimentacoes_estornadas', v_n);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- ROM-06: desfazer a conclusão limpa também o que o acerto gravou por categoria, por ajuste e por animal.
CREATE OR REPLACE FUNCTION public.estornar_conclusao_romaneio(p_id uuid, p_tenant_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_motivo  text := btrim(coalesce(p_motivo, ''));
    v_rom     public.romaneios%ROWTYPE;
    v_cod     text;
    v_ids     uuid[];
    v_tits    uuid[];
    t         record;
    v_animais int := 0;
    v_mortos  int := 0;
    v_sem_lote int := 0;
    v_fretes  text;
    v_transf  uuid[] := '{}';
    v_total   int;
    v_anexos  text[];
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzr.fazenda_id FROM public.romaneios zzr WHERE zzr.id = p_id));

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para estornar a conclusão de romaneios.' USING ERRCODE = '42501';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF char_length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo de 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    IF char_length(v_motivo) > 300 THEN
        RAISE EXCEPTION 'O motivo do estorno deve ter no máximo 300 caracteres.' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_rom FROM public.romaneios WHERE id = p_id AND tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF v_rom.status IS DISTINCT FROM 'Concluído' THEN
        RAISE EXCEPTION 'Só se estorna a conclusão de romaneio Concluído (situação atual: %).', coalesce(v_rom.status, '—')
            USING ERRCODE = '22023';
    END IF;
    v_cod := coalesce(v_rom.codigo, left(p_id::text, 8));

    -- Nota de saída ligada e não cancelada: o documento fiscal manda no que foi vendido.
    IF EXISTS (SELECT 1 FROM public.notas_saida n
                WHERE n.romaneio_id = p_id AND n.tenant_id = p_tenant_id AND coalesce(n.status, '') <> 'canceled') THEN
        RAISE EXCEPTION 'Este romaneio tem nota de saída. Cancele a nota antes de estornar a conclusão.' USING ERRCODE = '22023';
    END IF;

    -- Título do romaneio: precisa estar sem recebimento, sem baixa parcial e sem adiantamento compensado.
    FOR t IN SELECT c.id, c.status, c.valor_pago, c.valor_baixado FROM public.contas_receber c
              WHERE c.romaneio_id = p_id AND c.tenant_id = p_tenant_id FOR UPDATE
    LOOP
        IF upper(coalesce(t.status, '')) NOT IN ('PENDENTE', 'CANCELADO')
           OR coalesce(t.valor_pago, 0) > 0 OR coalesce(t.valor_baixado, 0) > 0
           OR EXISTS (SELECT 1 FROM public.titulos_baixas b WHERE b.titulo_tipo = 'RECEBER' AND b.titulo_id = t.id AND NOT b.estornada)
           OR EXISTS (SELECT 1 FROM public.adiantamentos_compensacoes ac WHERE ac.titulo_tipo = 'RECEBER' AND ac.titulo_id = t.id AND NOT ac.estornada)
        THEN
            RAISE EXCEPTION 'O título a receber deste romaneio já tem recebimento ou adiantamento compensado. Estorne o recebimento no Financeiro antes de estornar a conclusão.'
                USING ERRCODE = '22023';
        END IF;
        v_tits := array_append(coalesce(v_tits, '{}'), t.id);
    END LOOP;

    -- Animais da venda/abate (e os mortos no caminhão), sempre pelo vínculo com este romaneio.
    SELECT coalesce(array_agg(a.id), '{}') INTO v_ids
      FROM public.animais a
     WHERE a.romaneio_id = p_id AND a.tenant_id = p_tenant_id
       AND (upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO', 'TRANSFERIDO')
            OR (upper(coalesce(a.status, '')) = 'MORTO' AND a.baixa_motivo = 'Morte no transporte — Romaneio ' || v_cod));
    -- Transferência para outra fazenda: os animais já são da fazenda de destino (ATIVO, sem romaneio). Só voltam se ainda
    -- estão lá, sem lote nem pasto, e todos os embarcados estão contabilizados (vivos no destino ou mortos no caminhão).
    IF v_rom.tipo_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        SELECT coalesce(array_agg(a.id), '{}') INTO v_transf
          FROM public.animais a JOIN public.romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
         WHERE a.tenant_id = p_tenant_id AND a.romaneio_id IS NULL AND upper(coalesce(a.status, '')) = 'ATIVO'
           AND a.fazenda_id = v_rom.fazenda_destino_id AND a.deleted_at IS NULL AND a.lote_id IS NULL AND a.pasto_id IS NULL;
        SELECT count(*) INTO v_total FROM public.romaneios_animais ra WHERE ra.romaneio_id = p_id;
        IF coalesce(array_length(v_transf, 1), 0) + coalesce(array_length(v_ids, 1), 0) <> v_total THEN
            RAISE EXCEPTION 'Há animal desta transferência que já foi alocado em lote ou pasto, movido ou baixado na fazenda de destino. Devolva-o por uma nova transferência.'
                USING ERRCODE = '22023';
        END IF;
    END IF;
    IF coalesce(array_length(v_ids, 1), 0) + coalesce(array_length(v_transf, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Nenhum animal deste romaneio está baixado pela conclusão: não há o que estornar.' USING ERRCODE = '22023';
    END IF;

    SELECT count(*) FILTER (WHERE upper(coalesce(a.status, '')) = 'MORTO') INTO v_mortos
      FROM public.animais a WHERE a.id = ANY (v_ids);

    -- Os animais voltam para a carga (EM_TRANSITO), com o lote de origem; sem pasto (a realocar depois).
    PERFORM set_config('app.romaneio_estorno', '1', true);
    WITH origem AS (
        SELECT a.id,
               (SELECT l.id FROM public.lotes l
                 WHERE l.tenant_id = a.tenant_id
                   AND l.id = coalesce(a.lote_saida_id,
                                       (SELECT h.lote_origem_id FROM public.historico_movimentacao_animal h
                                         WHERE h.animal_id = a.id
                                           AND h.motivo = 'SAÍDA ' || coalesce(v_rom.tipo_destino, '') || ' — Romaneio ' || v_cod
                                         ORDER BY h.data_movimentacao DESC LIMIT 1))) AS lote
          FROM public.animais a WHERE a.id = ANY (v_ids) OR a.id = ANY (v_transf)
    )
    UPDATE public.animais a
       SET status = 'EM_TRANSITO', romaneio_id = p_id,
           fazenda_id = CASE WHEN a.id = ANY (v_transf) THEN v_rom.fazenda_id ELSE a.fazenda_id END, baixa_data = NULL, baixa_tipo = NULL, baixa_causa = NULL, baixa_motivo = NULL,
           valor_venda = NULL, pasto_id = NULL, lote_id = coalesce(a.lote_id, o.lote)
      FROM origem o
     WHERE a.id = o.id;
    GET DIAGNOSTICS v_animais = ROW_COUNT;
    PERFORM set_config('app.romaneio_estorno', '', true);
    SELECT count(*) INTO v_sem_lote FROM public.animais a WHERE (a.id = ANY (v_ids) OR a.id = ANY (v_transf)) AND a.lote_id IS NULL;

    -- A linha de saída gravada na conclusão deixa de valer.
    DELETE FROM public.historico_movimentacao_animal h
     WHERE (h.animal_id = ANY (v_ids) OR h.animal_id = ANY (v_transf)) AND h.tenant_id = p_tenant_id
       AND h.motivo = 'SAÍDA ' || coalesce(v_rom.tipo_destino, '') || ' — Romaneio ' || v_cod;

    -- Título a receber do romaneio: sai (a conclusão cria outro). O rateio por lote vai junto.
    IF v_tits IS NOT NULL THEN
        DELETE FROM public.titulos_rateio_lotes WHERE titulo_tipo = 'RECEBER' AND titulo_id = ANY (v_tits);
        -- anexos do título: as linhas saem aqui; a tela apaga os arquivos do Storage com os caminhos devolvidos
        SELECT array_agg(x.caminho) INTO v_anexos FROM public.titulos_anexos x
         WHERE x.titulo_tipo = 'RECEBER' AND x.titulo_id = ANY (v_tits) AND x.tenant_id = p_tenant_id;
        DELETE FROM public.titulos_anexos WHERE titulo_tipo = 'RECEBER' AND titulo_id = ANY (v_tits) AND tenant_id = p_tenant_id;
        PERFORM set_config('app.origem_titulo', '1', true);
        DELETE FROM public.contas_receber WHERE id = ANY (v_tits) AND tenant_id = p_tenant_id;
        PERFORM set_config('app.origem_titulo', '', true);
    END IF;

    -- Romaneio volta a "Em Trânsito", sem chegada nem acerto (o histórico ganha o motivo).
    PERFORM set_config('app.romaneio_obs', left('Conclusão estornada: ' || v_motivo, 400), true);
    UPDATE public.romaneios
       SET status = 'Em Trânsito', data_chegada = NULL, peso_chegada_kg = NULL, mortos_qtd = 0, observacao_chegada = NULL,
           acerto_data = NULL, acerto_base = NULL, peso_carcaca_kg = NULL, peso_vivo_acerto_kg = NULL, rendimento_real_pct = NULL,
           preco_acerto = NULL, valor_bruto = NULL, valor_bonificacoes = NULL, valor_descontos = NULL, funrural_pct = NULL,
           valor_funrural = NULL, valor_liquido = NULL, acerto_vencimento = NULL, acerto_observacao = NULL,
           acerto_por = NULL, acerto_em = NULL, funrural_base = NULL, cabecas_abatidas = NULL,
           divergencia_cabecas = NULL, divergencia_motivo = NULL
     WHERE id = p_id AND tenant_id = p_tenant_id;
    DELETE FROM public.romaneio_acerto_categorias WHERE romaneio_id = p_id AND tenant_id = p_tenant_id;
    DELETE FROM public.romaneio_acerto_ajustes WHERE romaneio_id = p_id AND tenant_id = p_tenant_id;
    UPDATE public.romaneios_animais
       SET peso_carcaca_kg = NULL, rendimento_pct = NULL, preco_arroba = NULL, valor_bruto = NULL, bonificacao = NULL, desconto = NULL, classificacao = NULL
     WHERE romaneio_id = p_id AND tenant_id = p_tenant_id;
    PERFORM set_config('app.romaneio_obs', '', true);

    -- Frete ligado (Frota): só avisa, nunca apaga.
    SELECT string_agg(coalesce(nullif(btrim(f.documento), ''), f.origem || ' → ' || f.destino, left(f.id::text, 8)), ', ') INTO v_fretes
      FROM public.frota_fretes f WHERE f.romaneio_id = p_id AND f.tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'animais', v_animais,
        'mortos_no_transporte', v_mortos,
        'sem_lote', v_sem_lote,
        'pasto_a_realocar', v_animais,
        'titulo_removido', v_tits IS NOT NULL,
        'frete_vinculado', v_fretes,
        'transferidos_de_volta', coalesce(array_length(v_transf, 1), 0),
        'anexos', to_jsonb(coalesce(v_anexos, '{}'::text[]))
    );
END;
$function$;
