-- PCT-17 · Estorno de romaneio concluído (INT-11 = ROM-05), título de origem protegido (FIN-09),
--          trava da frota para título com baixa parcial (FRO-07), retorno da baixa para a origem (FIN-09, item 4).
--
-- Partiu das definições VIVAS (pg_get_functiondef) em 15/12/2026: log_romaneio_status_change,
-- fn_frota_titulo_grava (13 parâmetros), fn_frota_titulo_remove (4), fn_frota_recebivel_grava (11), fn_frota_recebivel_remove (3).
-- Funções recriadas aqui (se outro pacote recriar uma delas, a última aplicada vence): as cinco acima.
-- Funções novas: estornar_conclusao_romaneio, fn_titulo_origem, fn_titulo_origem_protegido (gatilho).
-- Idempotente (CREATE OR REPLACE / DROP TRIGGER IF EXISTS).

-- ───────────────────────────────────────────────────────────────────────────────────────────────
-- 1. Histórico do romaneio com texto próprio (usado pelo estorno): app.romaneio_obs
-- ───────────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.log_romaneio_status_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.romaneio_historico (romaneio_id, tenant_id, status_anterior, status_novo, usuario_id, observacao)
        VALUES (NEW.id, NEW.tenant_id, NULL, NEW.status, auth.uid(), 'Criação de romaneio');
    ELSIF TG_OP = 'UPDATE' AND OLD.status IS DISTINCT FROM NEW.status THEN
        INSERT INTO public.romaneio_historico (romaneio_id, tenant_id, status_anterior, status_novo, usuario_id, observacao)
        VALUES (
            NEW.id, NEW.tenant_id, OLD.status, NEW.status, auth.uid(),
            CASE
                WHEN COALESCE(current_setting('app.romaneio_obs', true), '') <> ''
                    THEN current_setting('app.romaneio_obs', true)
                WHEN NEW.status = 'Cancelado' AND NEW.motivo_cancelamento IS NOT NULL
                    THEN 'Cancelado: ' || NEW.motivo_cancelamento
                WHEN NEW.status = 'Em Trânsito' THEN 'Saída da fazenda confirmada'
                WHEN NEW.status = 'Concluído' AND coalesce(NEW.mortos_qtd, 0) > 0
                    THEN 'Chegada ao destino confirmada — ' || NEW.mortos_qtd || ' animal(is) morto(s) no transporte'
                WHEN NEW.status = 'Concluído'   THEN 'Chegada ao destino confirmada'
                ELSE 'Alteração de status'
            END
        );
    END IF;
    RETURN NEW;
END;
$function$;

-- ───────────────────────────────────────────────────────────────────────────────────────────────
-- 2. Estorno da conclusão do romaneio (INT-11 / ROM-05)
-- ───────────────────────────────────────────────────────────────────────────────────────────────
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
BEGIN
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
    IF v_rom.tipo_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        RAISE EXCEPTION 'Transferência entre fazendas já passou a pertencer à fazenda de destino: para desfazer, faça uma nova transferência de volta pelo Romaneio.'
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
    IF coalesce(array_length(v_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Nenhum animal deste romaneio está baixado pela conclusão: não há o que estornar.' USING ERRCODE = '22023';
    END IF;

    SELECT count(*) FILTER (WHERE upper(coalesce(a.status, '')) = 'MORTO') INTO v_mortos
      FROM public.animais a WHERE a.id = ANY (v_ids);

    -- Os animais voltam para a carga (EM_TRANSITO), com o lote de origem; sem pasto (a realocar depois).
    WITH origem AS (
        SELECT a.id,
               (SELECT l.id FROM public.lotes l
                 WHERE l.tenant_id = a.tenant_id
                   AND l.id = coalesce(a.lote_saida_id,
                                       (SELECT h.lote_origem_id FROM public.historico_movimentacao_animal h
                                         WHERE h.animal_id = a.id
                                           AND h.motivo = 'SAÍDA ' || coalesce(v_rom.tipo_destino, '') || ' — Romaneio ' || v_cod
                                         ORDER BY h.data_movimentacao DESC LIMIT 1))) AS lote
          FROM public.animais a WHERE a.id = ANY (v_ids)
    )
    UPDATE public.animais a
       SET status = 'EM_TRANSITO', baixa_data = NULL, baixa_tipo = NULL, baixa_causa = NULL, baixa_motivo = NULL,
           valor_venda = NULL, pasto_id = NULL, lote_id = coalesce(a.lote_id, o.lote)
      FROM origem o
     WHERE a.id = o.id;
    GET DIAGNOSTICS v_animais = ROW_COUNT;
    SELECT count(*) INTO v_sem_lote FROM public.animais a WHERE a.id = ANY (v_ids) AND a.lote_id IS NULL;

    -- A linha de saída gravada na conclusão deixa de valer.
    DELETE FROM public.historico_movimentacao_animal h
     WHERE h.animal_id = ANY (v_ids) AND h.tenant_id = p_tenant_id
       AND h.motivo = 'SAÍDA ' || coalesce(v_rom.tipo_destino, '') || ' — Romaneio ' || v_cod;

    -- Título a receber do romaneio: sai (a conclusão cria outro). O rateio por lote vai junto.
    IF v_tits IS NOT NULL THEN
        DELETE FROM public.titulos_rateio_lotes WHERE titulo_tipo = 'RECEBER' AND titulo_id = ANY (v_tits);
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
           acerto_por = NULL, acerto_em = NULL
     WHERE id = p_id AND tenant_id = p_tenant_id;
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
        'frete_vinculado', v_fretes
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.estornar_conclusao_romaneio(uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.estornar_conclusao_romaneio(uuid, uuid, text) TO authenticated, service_role;

-- ───────────────────────────────────────────────────────────────────────────────────────────────
-- 3. Título de origem protegido no Financeiro (FIN-09)
--    Vale só para o navegador (papel authenticated/anon). As funções do servidor (SECURITY DEFINER, papel do dono)
--    seguem livres; quem quiser liberar de dentro de uma função liga app.origem_titulo = '1'.
-- ───────────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_titulo_origem(p_tipo text, p_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_origem text;
BEGIN
    IF upper(coalesce(p_tipo, '')) = 'PAGAR' THEN
        SELECT CASE
                 WHEN c.financiamento_id IS NOT NULL THEN 'um financiamento'
                 WHEN c.nota_entrada_id IS NOT NULL THEN 'uma nota de entrada'
                 WHEN c.compra_id IS NOT NULL THEN 'uma compra de animais'
                 WHEN EXISTS (SELECT 1 FROM public.abastecimentos x WHERE x.conta_pagar_id = c.id) THEN 'um abastecimento (Frota)'
                 WHEN EXISTS (SELECT 1 FROM public.manutencao_frota x WHERE x.conta_pagar_id = c.id) THEN 'uma ordem de serviço (Frota)'
                 WHEN EXISTS (SELECT 1 FROM public.frota_fretes x WHERE x.conta_pagar_id = c.id) THEN 'um frete (Frota)'
               END INTO v_origem
          FROM public.contas_pagar c WHERE c.id = p_id AND (v_tenant IS NULL OR c.tenant_id = v_tenant);
    ELSE
        SELECT CASE
                 WHEN c.romaneio_id IS NOT NULL THEN 'um romaneio'
                 WHEN c.nota_saida_id IS NOT NULL THEN 'uma nota de saída'
                 WHEN EXISTS (SELECT 1 FROM public.frota_fretes x WHERE x.conta_receber_id = c.id) THEN 'um frete (Frota)'
               END INTO v_origem
          FROM public.contas_receber c WHERE c.id = p_id AND (v_tenant IS NULL OR c.tenant_id = v_tenant);
    END IF;
    RETURN v_origem;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_titulo_origem(text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_titulo_origem(text, uuid) TO authenticated, service_role;

-- Gatilho SEM SECURITY DEFINER de propósito: current_user continua sendo o papel do navegador.
CREATE OR REPLACE FUNCTION public.fn_titulo_origem_protegido()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tipo   text := CASE TG_TABLE_NAME WHEN 'contas_pagar' THEN 'PAGAR' ELSE 'RECEBER' END;
    v_origem text;
    v_parc_o uuid;
    v_parc_n uuid;
BEGIN
    IF current_user NOT IN ('authenticated', 'anon')
       OR COALESCE(current_setting('app.origem_titulo', true), '') = '1'
       OR COALESCE(current_setting('app.fin_baixa', true), '') = '1' THEN
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;

    IF TG_OP = 'UPDATE' THEN
        -- por jsonb: contas_pagar tem fornecedor_id e contas_receber tem cliente_id (o plpgsql não aceita citar o campo que não existe)
        v_parc_o := (to_jsonb(OLD) ->> CASE v_tipo WHEN 'PAGAR' THEN 'fornecedor_id' ELSE 'cliente_id' END)::uuid;
        v_parc_n := (to_jsonb(NEW) ->> CASE v_tipo WHEN 'PAGAR' THEN 'fornecedor_id' ELSE 'cliente_id' END)::uuid;
        IF NEW.valor_total IS NOT DISTINCT FROM OLD.valor_total
           AND v_parc_n IS NOT DISTINCT FROM v_parc_o
           AND NEW.lote_id IS NOT DISTINCT FROM OLD.lote_id
           AND NOT (upper(coalesce(NEW.status, '')) = 'CANCELADO' AND upper(coalesce(OLD.status, '')) <> 'CANCELADO') THEN
            RETURN NEW;          -- vencimento, categoria, centro de custo, forma de pagamento e anexos seguem livres
        END IF;
    END IF;

    v_origem := public.fn_titulo_origem(v_tipo, OLD.id);
    IF v_origem IS NULL THEN
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;

    RAISE EXCEPTION 'TITULO_DE_ORIGEM: este título veio de %: altere o valor, o parceiro, o lote ou cancele/exclua pela origem. Vencimento, categoria, centro de custo e forma de pagamento continuam livres aqui.', v_origem
        USING ERRCODE = '22023';
END;
$function$;

DROP TRIGGER IF EXISTS trg_titulo_origem_protegido ON public.contas_pagar;
CREATE TRIGGER trg_titulo_origem_protegido BEFORE UPDATE OR DELETE ON public.contas_pagar
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_origem_protegido();
DROP TRIGGER IF EXISTS trg_titulo_origem_protegido ON public.contas_receber;
CREATE TRIGGER trg_titulo_origem_protegido BEFORE UPDATE OR DELETE ON public.contas_receber
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_origem_protegido();

-- ───────────────────────────────────────────────────────────────────────────────────────────────
-- 4. Retorno da baixa para a origem: quanto já foi pago/recebido (FIN-09, item 4)
-- ───────────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE VIEW public.vw_romaneio_recebimento WITH (security_invoker = true) AS
SELECT c.tenant_id, c.romaneio_id,
       sum(coalesce(c.valor_original, c.valor_total)) AS total,
       sum(coalesce(c.valor_pago, 0)) AS pago,
       sum(CASE WHEN upper(coalesce(c.status, '')) = 'PENDENTE' THEN c.valor_total ELSE 0 END) AS em_aberto,
       CASE WHEN bool_and(upper(coalesce(c.status, '')) = 'RECEBIDO') THEN 'RECEBIDO'
            WHEN sum(coalesce(c.valor_pago, 0)) > 0 THEN 'PARCIAL' ELSE 'EM_ABERTO' END AS situacao
  FROM public.contas_receber c
 WHERE c.romaneio_id IS NOT NULL AND upper(coalesce(c.status, '')) <> 'CANCELADO'
 GROUP BY c.tenant_id, c.romaneio_id;

CREATE OR REPLACE VIEW public.vw_nota_saida_recebimento WITH (security_invoker = true) AS
SELECT c.tenant_id, c.nota_saida_id,
       sum(coalesce(c.valor_original, c.valor_total)) AS total,
       sum(coalesce(c.valor_pago, 0)) AS pago,
       sum(CASE WHEN upper(coalesce(c.status, '')) = 'PENDENTE' THEN c.valor_total ELSE 0 END) AS em_aberto,
       CASE WHEN bool_and(upper(coalesce(c.status, '')) = 'RECEBIDO') THEN 'RECEBIDO'
            WHEN sum(coalesce(c.valor_pago, 0)) > 0 THEN 'PARCIAL' ELSE 'EM_ABERTO' END AS situacao
  FROM public.contas_receber c
 WHERE c.nota_saida_id IS NOT NULL AND upper(coalesce(c.status, '')) <> 'CANCELADO'
 GROUP BY c.tenant_id, c.nota_saida_id;

CREATE OR REPLACE VIEW public.vw_nota_entrada_pagamento WITH (security_invoker = true) AS
SELECT c.tenant_id, c.nota_entrada_id,
       sum(coalesce(c.valor_original, c.valor_total)) AS total,
       sum(coalesce(c.valor_pago, 0)) AS pago,
       sum(CASE WHEN upper(coalesce(c.status, '')) = 'PENDENTE' THEN c.valor_total ELSE 0 END) AS em_aberto,
       CASE WHEN bool_and(upper(coalesce(c.status, '')) = 'PAGO') THEN 'PAGO'
            WHEN sum(coalesce(c.valor_pago, 0)) > 0 THEN 'PARCIAL' ELSE 'EM_ABERTO' END AS situacao
  FROM public.contas_pagar c
 WHERE c.nota_entrada_id IS NOT NULL AND upper(coalesce(c.status, '')) <> 'CANCELADO'
 GROUP BY c.tenant_id, c.nota_entrada_id;

REVOKE ALL ON public.vw_romaneio_recebimento, public.vw_nota_saida_recebimento, public.vw_nota_entrada_pagamento FROM anon;
GRANT SELECT ON public.vw_romaneio_recebimento, public.vw_nota_saida_recebimento, public.vw_nota_entrada_pagamento TO authenticated, service_role;

-- ───────────────────────────────────────────────────────────────────────────────────────────────
-- 5. Frota: título com baixa parcial (ou paga) fica travado; editar sem mudar valor/parceiro/vencimento passa (FRO-07)
-- ───────────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_frota_titulo_grava(p_conta_id uuid, p_tenant uuid, p_fazenda uuid, p_fornecedor uuid, p_descricao text, p_valor numeric, p_vencimento date, p_metodo text, p_categoria uuid, p_centro text, p_documento text DEFAULT NULL::text, p_emissao date DEFAULT NULL::date, p_lote uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_cur record;
    v_id uuid;
    v_forn record;
BEGIN
    IF COALESCE(p_valor, 0) <= 0 THEN
        RAISE EXCEPTION 'Não há valor a pagar a terceiros neste documento.' USING ERRCODE = '22023';
    END IF;
    IF p_vencimento IS NULL THEN
        RAISE EXCEPTION 'Informe a data de vencimento da conta a pagar.' USING ERRCODE = '22023';
    END IF;
    SELECT f.status, COALESCE(NULLIF(btrim(f.fantasia), ''), f.nome) AS nome INTO v_forn
      FROM public.parceiros f WHERE f.id = p_fornecedor AND f.tenant_id = p_tenant;
    IF p_fornecedor IS NULL OR NOT FOUND THEN
        RAISE EXCEPTION 'Informe o fornecedor (oficina ou posto) da conta a pagar.' USING ERRCODE = '22023';
    END IF;
    -- fornecedor bloqueado ou inativo no cadastro não recebe título novo
    IF upper(COALESCE(v_forn.status, 'ATIVO')) <> 'ATIVO' THEN
        RAISE EXCEPTION 'O fornecedor "%" está % no cadastro e não pode receber conta a pagar.', v_forn.nome, lower(v_forn.status)
            USING ERRCODE = '22023';
    END IF;

    IF p_conta_id IS NOT NULL THEN
        SELECT c.status, c.fornecedor_id, c.data_vencimento, COALESCE(c.valor_original, c.valor_total) AS valor_cheio,
               GREATEST(COALESCE(c.valor_baixado, 0), COALESCE(c.valor_pago, 0)) AS ja_pago
          INTO v_cur
          FROM public.contas_pagar c WHERE c.id = p_conta_id AND c.tenant_id = p_tenant FOR UPDATE;
        IF FOUND THEN
            IF upper(COALESCE(v_cur.status, '')) = 'PAGO' OR v_cur.ja_pago > 0 THEN
                -- nada mudou no que importa ao financeiro: segue sem erro
                IF v_cur.fornecedor_id IS NOT DISTINCT FROM p_fornecedor
                   AND round(p_valor, 2) = v_cur.valor_cheio AND v_cur.data_vencimento = p_vencimento THEN
                    RETURN p_conta_id;
                END IF;
                RAISE EXCEPTION 'Esta conta a pagar já tem pagamento registrado (R$ %). Estorne no Financeiro antes de alterar o valor, o fornecedor ou o vencimento.',
                    to_char(v_cur.ja_pago, 'FM999G999G990D00') USING ERRCODE = '22023';
            END IF;
            UPDATE public.contas_pagar
               SET fornecedor_id = p_fornecedor, descricao = p_descricao, valor_total = round(p_valor, 2),
                   data_vencimento = p_vencimento, metodo_pagamento = COALESCE(p_metodo, metodo_pagamento),
                   categoria_id = COALESCE(p_categoria, categoria_id), centro_custo = p_centro,
                   documento = COALESCE(p_documento, documento), data_emissao = COALESCE(p_emissao, data_emissao), lote_id = p_lote
             WHERE id = p_conta_id AND tenant_id = p_tenant;
            RETURN p_conta_id;
        END IF;
    END IF;

    INSERT INTO public.contas_pagar (
        tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
        metodo_pagamento, categoria_id, centro_custo, documento, data_emissao, lote_id
    ) VALUES (
        p_tenant, p_fazenda, p_fornecedor, p_descricao, round(p_valor, 2), p_vencimento, 'PENDENTE',
        p_metodo, p_categoria, p_centro, p_documento,
        COALESCE(p_emissao, (timezone('America/Sao_Paulo', now()))::date), p_lote
    ) RETURNING id INTO v_id;
    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_titulo_remove(p_conta_id uuid, p_tenant uuid, p_acao text, p_so_conferir boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_cur record;
BEGIN
    IF p_conta_id IS NULL THEN
        RETURN;
    END IF;
    SELECT c.status, GREATEST(COALESCE(c.valor_baixado, 0), COALESCE(c.valor_pago, 0)) AS ja_pago INTO v_cur
      FROM public.contas_pagar c WHERE c.id = p_conta_id AND c.tenant_id = p_tenant;
    IF NOT FOUND THEN
        RETURN;
    END IF;
    IF upper(COALESCE(v_cur.status, '')) = 'PAGO' OR v_cur.ja_pago > 0 THEN
        RAISE EXCEPTION 'Esta conta a pagar já tem pagamento registrado (R$ %). Estorne o pagamento no Financeiro antes de %.',
            to_char(v_cur.ja_pago, 'FM999G999G990D00'), p_acao USING ERRCODE = '22023';
    END IF;
    IF NOT p_so_conferir THEN
        DELETE FROM public.contas_pagar WHERE id = p_conta_id AND tenant_id = p_tenant;
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_recebivel_grava(p_conta_id uuid, p_tenant uuid, p_fazenda uuid, p_cliente uuid, p_descricao text, p_valor numeric, p_vencimento date, p_categoria uuid, p_centro text, p_documento text DEFAULT NULL::text, p_emissao date DEFAULT NULL::date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_cur record;
    v_id uuid;
    v_cli record;
BEGIN
    IF COALESCE(p_valor, 0) <= 0 THEN
        RAISE EXCEPTION 'Não há valor a receber neste frete.' USING ERRCODE = '22023';
    END IF;
    IF p_vencimento IS NULL THEN
        RAISE EXCEPTION 'Informe a data de vencimento da conta a receber.' USING ERRCODE = '22023';
    END IF;
    SELECT c.status, COALESCE(NULLIF(btrim(c.fantasia), ''), c.nome) AS nome INTO v_cli
      FROM public.parceiros c WHERE c.id = p_cliente AND c.tenant_id = p_tenant;
    IF p_cliente IS NULL OR NOT FOUND THEN
        RAISE EXCEPTION 'Informe o cliente do frete.' USING ERRCODE = '22023';
    END IF;
    IF upper(COALESCE(v_cli.status, 'ATIVO')) <> 'ATIVO' THEN
        RAISE EXCEPTION 'O cliente "%" está % no cadastro e não pode receber cobrança nova.', v_cli.nome, lower(v_cli.status)
            USING ERRCODE = '22023';
    END IF;

    IF p_conta_id IS NOT NULL THEN
        SELECT c.status, c.cliente_id, c.data_vencimento, COALESCE(c.valor_original, c.valor_total) AS valor_cheio,
               GREATEST(COALESCE(c.valor_baixado, 0), COALESCE(c.valor_pago, 0)) AS ja_pago
          INTO v_cur
          FROM public.contas_receber c WHERE c.id = p_conta_id AND c.tenant_id = p_tenant FOR UPDATE;
        IF FOUND THEN
            IF upper(COALESCE(v_cur.status, '')) = 'RECEBIDO' OR v_cur.ja_pago > 0 THEN
                IF v_cur.cliente_id IS NOT DISTINCT FROM p_cliente
                   AND round(p_valor, 2) = v_cur.valor_cheio AND v_cur.data_vencimento = p_vencimento THEN
                    RETURN p_conta_id;
                END IF;
                RAISE EXCEPTION 'Esta conta a receber já tem recebimento registrado (R$ %). Estorne no Financeiro antes de alterar o valor, o cliente ou o vencimento.',
                    to_char(v_cur.ja_pago, 'FM999G999G990D00') USING ERRCODE = '22023';
            END IF;
            UPDATE public.contas_receber
               SET cliente_id = p_cliente, descricao = p_descricao, valor_total = round(p_valor, 2),
                   data_vencimento = p_vencimento, categoria_id = COALESCE(p_categoria, categoria_id), centro_custo = p_centro,
                   documento = COALESCE(p_documento, documento), data_emissao = COALESCE(p_emissao, data_emissao)
             WHERE id = p_conta_id AND tenant_id = p_tenant;
            RETURN p_conta_id;
        END IF;
    END IF;

    INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status, categoria_id, centro_custo, documento, data_emissao)
    VALUES (p_tenant, p_fazenda, p_cliente, p_descricao, round(p_valor, 2), p_vencimento, 'PENDENTE', p_categoria, p_centro, p_documento, COALESCE(p_emissao, (timezone('America/Sao_Paulo', now()))::date))
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_recebivel_remove(p_conta_id uuid, p_tenant uuid, p_acao text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_cur record;
BEGIN
    IF p_conta_id IS NULL THEN
        RETURN;
    END IF;
    SELECT c.status, GREATEST(COALESCE(c.valor_baixado, 0), COALESCE(c.valor_pago, 0)) AS ja_pago INTO v_cur
      FROM public.contas_receber c WHERE c.id = p_conta_id AND c.tenant_id = p_tenant;
    IF NOT FOUND THEN
        RETURN;
    END IF;
    IF upper(COALESCE(v_cur.status, '')) = 'RECEBIDO' OR v_cur.ja_pago > 0 THEN
        RAISE EXCEPTION 'Esta conta a receber já tem recebimento registrado (R$ %). Estorne o recebimento no Financeiro antes de %.',
            to_char(v_cur.ja_pago, 'FM999G999G990D00'), p_acao USING ERRCODE = '22023';
    END IF;
    DELETE FROM public.contas_receber WHERE id = p_conta_id AND tenant_id = p_tenant;
END;
$function$;
