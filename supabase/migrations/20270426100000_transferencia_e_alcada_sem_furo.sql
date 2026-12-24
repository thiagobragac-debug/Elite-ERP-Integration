-- Lote 1 da análise de 23/12/2026: EST-01, FIN-01 (= ADM-02), FIN-03 e FIN-16.
--
-- EST-01: estornar a saída de uma transferência EM TRÂNSITO devolvia o estoque à origem e o documento seguia
--         aberto: receber (ou cancelar) depois duplicava o estoque.
-- FIN-01: a alçada só barrava status = 'PAGO'; a baixa parcial e a compensação pagavam título pendente ou recusado.
-- FIN-03: a alçada olhava só a 1ª parcela: nota em 10x era comparada pelo valor de uma, editar outra parcela não
--         reavaliava, excluir a 1ª liberava o resto e trocar o favorecido depois de aprovado passava direto.
-- FIN-16: cancelar o título deixava a pendência na Central de Aprovações.

-- Guarda: as funções recriadas aqui partiram destas definições vivas.
DO $guarda$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.estornar_movimentacao(uuid, uuid)',            '1e1eeedc0eabcc40f7449ce56a2d7345'),
    ('public.fn_conta_pagar_enfileira_aprovacao()',         'c988d1a1612652c06dad831230dbabd6'),
    ('public.fn_conta_pagar_exige_aprovacao()',             'dd733ab348b40ca614f91fe1f75b6974'),
    ('public.fn_conta_pagar_limpa_aprovacao()',             '6dc3a7cdcd4c7043e3cf958c23d80b0f')
  ) AS x(assinatura, md5_lido) LOOP
    IF md5(pg_get_functiondef(r.assinatura::regprocedure)) <> r.md5_lido THEN
      RAISE EXCEPTION '% mudou desde a leitura; releia a definição viva e refaça a migration', r.assinatura;
    END IF;
  END LOOP;
END
$guarda$;

------------------------------------------------------------------------------------------------ EST-01: transferência

ALTER TABLE public.transferencias_estoque DROP CONSTRAINT transferencias_estoque_status_check;
ALTER TABLE public.transferencias_estoque ADD CONSTRAINT transferencias_estoque_status_check
  CHECK (status = ANY (ARRAY['EM_TRANSITO'::text, 'RECEBIDA'::text, 'CANCELADA'::text, 'ESTORNADA'::text]));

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

    -- O documento acompanha o razão: deixa de contar como recebida (e a perda sai do DRE e do relatório de perdas).
    IF v_doc IS NOT NULL THEN
        UPDATE transferencias_estoque SET status = 'ESTORNADA' WHERE id = v_doc;
    END IF;

    RETURN jsonb_build_object('success', true, 'movimentacoes_estornadas', v_n);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

------------------------------------------------------------------------------------------------ FIN-01/03/16: alçada

-- Situação do título na alçada: 'pending', 'rejected' ou NULL (livre). O item da fila vale para o grupo de parcelas.
CREATE OR REPLACE FUNCTION public.fn_titulo_situacao_alcada(p_tenant uuid, p_titulo uuid, p_grupo uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT q.status
      FROM public.approval_queue q
     WHERE q.tenant_id = p_tenant
       AND q.reference_table = 'contas_pagar'
       AND q.status IN ('pending', 'rejected')
       AND (q.reference_id = p_titulo::text
            OR (p_grupo IS NOT NULL
                AND q.reference_id IN (SELECT c.id::text FROM public.contas_pagar c
                                        WHERE c.tenant_id = p_tenant AND c.grupo_parcelas = p_grupo)))
     ORDER BY (q.status = 'rejected') DESC
     LIMIT 1
$function$;

CREATE OR REPLACE FUNCTION public.fn_titulo_recusa_sem_aprovacao(p_tenant uuid, p_titulo uuid, p_grupo uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_sit text := public.fn_titulo_situacao_alcada(p_tenant, p_titulo, p_grupo);
BEGIN
    IF v_sit = 'rejected' THEN
        RAISE EXCEPTION 'TITULO_RECUSADO: este título foi recusado na aprovação e não pode ser pago.' USING ERRCODE = '42501';
    ELSIF v_sit = 'pending' THEN
        RAISE EXCEPTION 'Este título aguarda aprovação e não pode ser baixado.' USING ERRCODE = '42501';
    END IF;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_conta_pagar_exige_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF upper(coalesce(NEW.status, '')) = 'PAGO' AND upper(coalesce(OLD.status, '')) <> 'PAGO' THEN
    PERFORM public.fn_titulo_recusa_sem_aprovacao(NEW.tenant_id, NEW.id, NEW.grupo_parcelas);
  END IF;
  -- Tirar a parcela do grupo a soltaria do item que segura o compromisso inteiro.
  IF OLD.grupo_parcelas IS NOT NULL AND NEW.grupo_parcelas IS DISTINCT FROM OLD.grupo_parcelas
     AND public.fn_titulo_situacao_alcada(OLD.tenant_id, OLD.id, OLD.grupo_parcelas) IS NOT NULL THEN
    RAISE EXCEPTION 'Este título aguarda aprovação junto com as outras parcelas e não pode ser separado delas.'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END $function$;

-- FIN-01: toda baixa (total, parcial, em lote, conciliação, compensação de adiantamento) nasce em titulos_baixas.
CREATE OR REPLACE FUNCTION public.fn_baixa_exige_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM public.fn_titulo_recusa_sem_aprovacao(NEW.tenant_id, NEW.titulo_id,
        (SELECT c.grupo_parcelas FROM public.contas_pagar c WHERE c.id = NEW.titulo_id AND c.tenant_id = NEW.tenant_id));
    RETURN NEW;
END
$function$;

DROP TRIGGER IF EXISTS trg_baixa_exige_aprovacao ON public.titulos_baixas;
CREATE TRIGGER trg_baixa_exige_aprovacao BEFORE INSERT ON public.titulos_baixas
  FOR EACH ROW WHEN (NEW.titulo_tipo = 'PAGAR') EXECUTE FUNCTION public.fn_baixa_exige_aprovacao();

-- Título cancelado ou excluído larga o item da fila. Se sobrou parcela no grupo, o item passa para ela (pendente,
-- recusado ou aprovado): sem isso, excluir a parcela que carregava o item liberava as demais.
CREATE OR REPLACE FUNCTION public.fn_conta_pagar_larga_aprovacao(p_tenant uuid, p_titulo uuid, p_grupo uuid, p_excluido boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_herdeira uuid;
    v_q record;
BEGIN
    IF p_grupo IS NOT NULL THEN
        SELECT c.id INTO v_herdeira
          FROM public.contas_pagar c
         WHERE c.tenant_id = p_tenant AND c.grupo_parcelas = p_grupo AND c.id <> p_titulo
           AND upper(coalesce(c.status, '')) <> 'CANCELADO'
         ORDER BY (upper(coalesce(c.status, '')) = 'PAGO'), c.parcela_num, c.data_vencimento
         LIMIT 1;
    END IF;

    IF v_herdeira IS NOT NULL THEN
        UPDATE public.approval_queue q SET reference_id = v_herdeira::text
         WHERE q.tenant_id = p_tenant AND q.reference_table = 'contas_pagar' AND q.reference_id = p_titulo::text;
        RETURN;
    END IF;

    IF p_excluido THEN
        DELETE FROM public.approval_queue q
         WHERE q.tenant_id = p_tenant AND q.reference_table = 'contas_pagar'
           AND q.reference_id = p_titulo::text AND q.status = 'pending';
        RETURN;
    END IF;

    -- FIN-16: mesmo desfecho do pedido de compra cancelado.
    FOR v_q IN SELECT q.id, q.ciclo, q.current_stage FROM public.approval_queue q
                WHERE q.tenant_id = p_tenant AND q.reference_table = 'contas_pagar'
                  AND q.reference_id = p_titulo::text AND q.status = 'pending'
    LOOP
        INSERT INTO public.approval_decisions (tenant_id, queue_id, ciclo, stage, decision, decided_by, reason)
        VALUES (p_tenant, v_q.id, v_q.ciclo, coalesce(v_q.current_stage, 1), 'rejected', auth.uid(), 'Título cancelado.');
        UPDATE public.approval_queue SET status = 'rejected', rejected_reason = 'Título cancelado.' WHERE id = v_q.id;
    END LOOP;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_conta_pagar_limpa_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM public.fn_conta_pagar_larga_aprovacao(OLD.tenant_id, OLD.id, OLD.grupo_parcelas, true);
    RETURN OLD;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_conta_pagar_enfileira_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_valor      numeric;
    v_stages     int;
    v_email      text;
    v_item       public.approval_queue%ROWTYPE;
    v_aumentou   boolean := true;
    v_favorecido boolean := false;
    v_reativou   boolean := false;
    v_linha_ant  text;
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF upper(coalesce(NEW.status, '')) = 'CANCELADO' THEN
            IF upper(coalesce(OLD.status, '')) <> 'CANCELADO' THEN
                PERFORM public.fn_conta_pagar_larga_aprovacao(NEW.tenant_id, NEW.id, NEW.grupo_parcelas, false);
            END IF;
            RETURN NEW;
        END IF;
        IF upper(coalesce(NEW.status, '')) = 'PAGO' THEN
            RETURN NEW;
        END IF;
        -- valor_original é o compromisso; valor_total vira saldo a cada baixa parcial e volta no estorno dela.
        v_aumentou  := coalesce(NEW.valor_original, NEW.valor_total, 0) > coalesce(OLD.valor_original, OLD.valor_total, 0)
                       OR (NEW.grupo_parcelas IS NOT NULL AND NEW.grupo_parcelas IS DISTINCT FROM OLD.grupo_parcelas);
        -- Quem recebe também é aprovado: trocar o fornecedor ou o boleto já informado reabre. Preencher o boleto pela
        -- primeira vez não reabre (é o normal: ele costuma chegar depois da aprovação).
        v_linha_ant  := regexp_replace(coalesce(OLD.linha_digitavel, ''), '\D', '', 'g');
        v_favorecido := NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id
                        OR (v_linha_ant <> '' AND regexp_replace(coalesce(NEW.linha_digitavel, ''), '\D', '', 'g') <> v_linha_ant);
        v_reativou   := upper(coalesce(OLD.status, '')) = 'CANCELADO';
        IF NOT (v_aumentou OR v_favorecido OR v_reativou) THEN
            RETURN NEW;
        END IF;
    END IF;

    -- Nota de entrada, compra de animais, financiamento e Frota também passam pela alçada (decisão do dono,
    -- 09/12/2026): todos nascem PENDENTE e quem decide o pagamento é a baixa, que fica bloqueada até aprovar.
    -- Parcelado: um item só, no valor do compromisso inteiro, somado das parcelas que existem (o nº de parcelas
    -- gravado em cada uma só fica certo depois da última).
    IF NEW.grupo_parcelas IS NOT NULL THEN
        SELECT coalesce(sum(coalesce(c.valor_original, c.valor_total)), 0) INTO v_valor
          FROM public.contas_pagar c
         WHERE c.tenant_id = NEW.tenant_id AND c.grupo_parcelas = NEW.grupo_parcelas
           AND upper(coalesce(c.status, '')) <> 'CANCELADO';
    ELSE
        v_valor := coalesce(NEW.valor_original, NEW.valor_total, 0);
    END IF;

    SELECT max(r.stages) INTO v_stages
      FROM public.approval_rules r
     WHERE r.tenant_id = NEW.tenant_id
       AND r.module = 'Contas a Pagar'
       AND coalesce(r.active, false)
       AND coalesce(r.min_amount, 0) <= v_valor
       AND (r.max_amount IS NULL OR r.max_amount >= v_valor);

    SELECT q.* INTO v_item
      FROM public.approval_queue q
     WHERE q.tenant_id = NEW.tenant_id AND q.reference_table = 'contas_pagar'
       AND (q.reference_id = NEW.id::text
            OR (NEW.grupo_parcelas IS NOT NULL
                AND q.reference_id IN (SELECT c.id::text FROM public.contas_pagar c
                                        WHERE c.tenant_id = NEW.tenant_id AND c.grupo_parcelas = NEW.grupo_parcelas)))
     ORDER BY (q.status = 'pending') DESC, q.created_at DESC
     LIMIT 1;

    IF v_item.id IS NOT NULL THEN
        IF NOT (v_favorecido
                OR (v_reativou AND v_item.status = 'rejected' AND v_item.rejected_reason = 'Título cancelado.')
                OR (v_stages IS NOT NULL AND coalesce(v_item.amount, 0) < v_valor)) THEN
            RETURN NEW;
        END IF;
        IF v_item.status = 'pending' AND coalesce(v_item.current_stage, 1) = 1 THEN
            -- Ninguém decidiu ainda: o aprovador só passa a ver o valor atual (sem novo aviso a cada parcela).
            UPDATE public.approval_queue
               SET amount = v_valor, total_stages = coalesce(v_stages, total_stages)
             WHERE id = v_item.id;
        ELSE
            INSERT INTO public.approval_decisions (tenant_id, queue_id, ciclo, stage, decision, decided_by, reason)
            VALUES (NEW.tenant_id, v_item.id, v_item.ciclo, coalesce(v_item.current_stage, 1), 'reverted', auth.uid(),
                    CASE WHEN v_favorecido THEN 'Fornecedor ou boleto alterado depois da decisão.'
                         WHEN v_reativou THEN 'Título reativado.'
                         ELSE 'Valor aumentado depois da decisão.' END);
            UPDATE public.approval_queue
               SET amount = v_valor, status = 'pending', current_stage = 1, total_stages = coalesce(v_stages, total_stages),
                   approved_by = NULL, approved_at = NULL, rejected_reason = NULL
             WHERE id = v_item.id;
        END IF;
        RETURN NEW;
    END IF;

    -- Sem item: só entra na fila quem foi lançado ou aumentou (título antigo, de antes da regra, não é puxado por
    -- uma simples correção de fornecedor).
    IF v_stages IS NULL OR NOT v_aumentou THEN
        RETURN NEW;
    END IF;

    SELECT u.email INTO v_email FROM auth.users u WHERE u.id = auth.uid();

    INSERT INTO public.approval_queue
        (tenant_id, farm_id, type, reference_id, reference_table, description, requester, amount,
         status, current_stage, total_stages)
    VALUES
        (NEW.tenant_id, NEW.fazenda_id, 'Contas a Pagar', NEW.id::text, 'contas_pagar',
         coalesce(NEW.descricao, 'Nova Conta a Pagar'), coalesce(v_email, 'Sistema'), v_valor,
         'pending', 1, v_stages);
    RETURN NEW;
END
$function$;

DROP TRIGGER trg_conta_pagar_enfileira_aprovacao ON public.contas_pagar;
CREATE TRIGGER trg_conta_pagar_enfileira_aprovacao
  AFTER INSERT OR UPDATE OF valor_total, valor_original, status, fornecedor_id, linha_digitavel, grupo_parcelas
  ON public.contas_pagar FOR EACH ROW EXECUTE FUNCTION public.fn_conta_pagar_enfileira_aprovacao();

-- Internas: só os gatilhos (SECURITY DEFINER) chamam.
REVOKE ALL ON FUNCTION public.fn_titulo_situacao_alcada(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_titulo_recusa_sem_aprovacao(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_conta_pagar_larga_aprovacao(uuid, uuid, uuid, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_baixa_exige_aprovacao() FROM PUBLIC, anon, authenticated;
