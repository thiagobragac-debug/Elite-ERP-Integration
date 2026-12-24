-- Lote 8 (EST-06): compra sem nota era lançada no estoque e, de novo, como conta a pagar solta. No DRE ela contava duas
-- vezes: como despesa e como consumo. Agora a entrada pode gerar a conta a pagar já ligada a ela: a compra vai para o
-- estoque e só vira custo no consumo. Estornar a entrada cancela (ou reduz) a conta; se já foi paga, avisa antes.
-- As colunas origem_modulo e entrada_estoque_ids vêm da 20270430100000.

do $guarda$
begin
  if md5(pg_get_functiondef('public.estornar_movimentacao(uuid,uuid)'::regprocedure)) <> '29a5f5a9bab73c7c9a2f0bf0c655d6d6' then
    raise exception 'estornar_movimentacao mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- EST-06: a conta a pagar da entrada acompanha o estorno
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

    -- O documento acompanha o razão: deixa de contar como recebida (e a perda sai do DRE e do relatório de perdas).
    IF v_doc IS NOT NULL THEN
        UPDATE transferencias_estoque SET status = 'ESTORNADA' WHERE id = v_doc;
    END IF;

    RETURN jsonb_build_object('success', true, 'movimentacoes_estornadas', v_n);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

create or replace function public.registrar_entrada_com_conta(payloads jsonb, p_conta jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_forn uuid := nullif(p_conta ->> 'fornecedor_id', '')::uuid;
    v_venc date := nullif(p_conta ->> 'vencimento', '')::date;
    v_res jsonb;
    v_ids uuid[];
    v_valor numeric;
    v_data date;
    v_faz uuid;
    v_nfaz int;
    v_itens text;
    v_tit uuid;
    v_prod uuid;
    v_banco uuid := nullif(p_conta ->> 'conta_bancaria_id', '')::uuid;
    v_falha text;
begin
    if auth.uid() is null or v_tenant is null or not public.fn_pode_modulo('financeiro', 'write') then
        raise exception 'Acesso Negado: gerar a conta a pagar da entrada exige permissão de escrita no Financeiro.';
    end if;
    if v_forn is null then raise exception 'Informe o fornecedor da compra.'; end if;
    if v_venc is null and v_banco is null then raise exception 'Informe o vencimento da conta a pagar.'; end if;
    if jsonb_typeof(payloads) is distinct from 'array' or exists (
        select 1 from jsonb_array_elements(payloads) e where upper(coalesce(e ->> 'tipo', '')) not in ('ENTRADA', 'IN')
                                                          or (e ->> 'tenant_id') is distinct from v_tenant::text) then
        raise exception 'Só entrada de estoque gera conta a pagar.';
    end if;

    v_res := public.registrar_movimentacoes_estoque(payloads);
    if not coalesce((v_res ->> 'success')::boolean, false) then
        raise exception '%', coalesce(v_res ->> 'error', 'Não foi possível registrar a entrada.');
    end if;
    select array_agg((e ->> 'movimentacao_id')::uuid) into v_ids from jsonb_array_elements(v_res -> 'itens') e;
    select round(sum(m.quantidade * coalesce(m.custo_unitario, 0)), 2), min(m.data_movimentacao), count(distinct m.fazenda_id),
           (array_agg(m.fazenda_id))[1], string_agg(distinct p.nome, ', '),
           (array_agg(p.id order by m.quantidade * coalesce(m.custo_unitario, 0) desc))[1]
      into v_valor, v_data, v_nfaz, v_faz, v_itens, v_prod
      from public.movimentacoes_estoque m join public.produtos p on p.id = m.produto_id
     where m.id = any (v_ids);
    if v_nfaz > 1 then
        raise exception 'Os itens entram em depósitos de fazendas diferentes. Lance uma entrada por fazenda para gerar a conta a pagar.';
    end if;

    v_tit := public.fn_frota_titulo_grava(null, v_tenant, v_faz, v_forn, left('Compra sem nota: ' || v_itens, 190), v_valor, coalesce(v_venc, v_data),
        nullif(p_conta ->> 'metodo', ''), public.fn_categoria_financeira_do_produto(v_tenant, v_prod),
        nullif(p_conta ->> 'centro_custo', ''), nullif(btrim(coalesce(p_conta ->> 'documento', '')), ''), v_data, null);
    update public.contas_pagar set origem_modulo = 'entrada_estoque', entrada_estoque_ids = v_ids where id = v_tit;
    -- pago na hora: já sai da conta; se a baixa não for possível (ex.: aguarda aprovação), a conta fica em aberto e a tela avisa
    if v_banco is not null then
        begin
            perform public.financeiro_baixar_titulos('PAGAR', array[v_tit], v_banco, v_data);
        exception when others then v_falha := sqlerrm;
        end;
    end if;
    return v_res || jsonb_build_object('conta_pagar_id', v_tit, 'valor', v_valor, 'baixa_falhou', v_falha);
exception when others then
    return jsonb_build_object('success', false, 'error', sqlerrm);
end $function$;
revoke all on function public.registrar_entrada_com_conta(jsonb, jsonb) from public, anon;
grant execute on function public.registrar_entrada_com_conta(jsonb, jsonb) to authenticated;
