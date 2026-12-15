-- PCT-24 (EST-10): inventário com aprovação, motivo por item e saldo do sistema apurado na hora da contagem.
-- Parte das definições VIVAS de execute_audit_count e salvar_contagem_parcial.
--  * execute_audit_count só grava a contagem e passa para 'counted' (aguardando aprovação) quando há ajuste a fazer;
--    conclui direto se não há divergência, se o inventário é só conferência ou se perdas+sobras <= tenants.settings.inventario_aprovacao_acima_de (R$; 0 = sempre aprovar).
--  * aprovar_inventario (logistica/approve; quem contou não aprova se a empresa tem mais de um usuário) aplica os ajustes.
--  * rejeitar_inventario devolve para contagem.
--  * o saldo do sistema fica gravado no momento em que o item é contado (contado_em) e é reaproveitado na conclusão.

-- O depósito continua travado enquanto o inventário aguarda aprovação.
CREATE OR REPLACE FUNCTION public.fn_movimentacao_bloqueia_deposito_em_contagem()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_titulo text;
BEGIN
  IF NEW.deposito_id IS NULL OR COALESCE(NEW.origem, '') = 'INVENTARIO' THEN
    RETURN NEW;
  END IF;

  SELECT a.titulo INTO v_titulo
    FROM public.auditorias_estoque a
   WHERE a.tenant_id = NEW.tenant_id
     AND a.deposito_id = NEW.deposito_id
     AND a.status IN ('in_progress', 'counted')
     AND a.travar_deposito
   ORDER BY a.created_at
   LIMIT 1;

  IF FOUND THEN
    RAISE EXCEPTION 'DEPOSITO_EM_CONTAGEM: este depósito está travado pelo inventário "%". Conclua ou exclua o inventário para voltar a movimentar.', v_titulo
      USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$function$;

-- Aplica as divergências como movimentações de ajuste (uso interno).
CREATE OR REPLACE FUNCTION public.fn_inventario_aplicar_ajustes(p_auditoria_id uuid, p_tenant_id uuid, p_data date, p_responsavel text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_a RECORD;
    v_i RECORD;
    v_custo NUMERIC;
BEGIN
    SELECT fazenda_id, deposito_id INTO v_a
      FROM public.auditorias_estoque WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
    FOR v_i IN
        SELECT * FROM public.auditoria_itens
         WHERE auditoria_id = p_auditoria_id AND tenant_id = p_tenant_id AND divergencia <> 0
    LOOP
        SELECT s.custo_medio INTO v_custo FROM public.saldos_estoque s
         WHERE s.tenant_id = p_tenant_id AND s.produto_id = v_i.produto_id AND s.deposito_id = v_a.deposito_id LIMIT 1;
        IF v_custo IS NULL OR v_custo = 0 THEN
            SELECT custo_medio INTO v_custo FROM public.produtos WHERE id = v_i.produto_id;
        END IF;
        v_custo := COALESCE(v_custo, 0);
        INSERT INTO public.movimentacoes_estoque (
            tenant_id, fazenda_id, produto_id, deposito_id, lote, data_validade,
            tipo, quantidade, custo_unitario, custo_total,
            origem, responsavel, observacao, data_movimentacao, motivo, usuario_id
        ) VALUES (
            p_tenant_id, v_a.fazenda_id, v_i.produto_id, v_a.deposito_id, NULLIF(v_i.lote, 'GERAL'), v_i.data_validade,
            CASE WHEN v_i.divergencia > 0 THEN 'ENTRADA' ELSE 'SAIDA' END,
            ABS(v_i.divergencia), v_custo, ABS(v_i.divergencia) * v_custo,
            'INVENTARIO', p_responsavel,
            'Ajuste de inventário' || COALESCE(' — ' || NULLIF(v_i.motivo, ''), '')
              || COALESCE(' (' || NULLIF(v_i.motivo_detalhe, '') || ')', ''),
            p_data, 'Ajuste de Estoque', auth.uid()
        );
    END LOOP;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_inventario_aplicar_ajustes(uuid, uuid, date, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.execute_audit_count(p_auditoria_id uuid, p_tenant_id uuid, p_itens jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_item JSONB;
    v_fazenda_id UUID;
    v_deposito_id UUID;
    v_ajuste_automatico BOOLEAN;
    v_status TEXT;
    v_produto_id UUID;
    v_lote VARCHAR;
    v_validade DATE;
    v_qtd_encontrada NUMERIC;
    v_qtd_sistema NUMERIC;
    v_divergencia NUMERIC;
    v_custo_medio NUMERIC;
    v_custo_divergencia NUMERIC;
    v_total_custo_perdas NUMERIC := 0;
    v_total_items INTEGER := 0;
    v_total_divergentes INTEGER := 0;
    v_acuracia_item NUMERIC;
    v_soma_acuracia NUMERIC := 0;
    v_total_perdas NUMERIC := 0;
    v_total_sobras NUMERIC := 0;
    v_antigos JSONB;
    v_antigo JSONB;
    v_contado_em TIMESTAMPTZ;
    v_motivo TEXT;
    v_nome TEXT;
    v_limite NUMERIC;
    v_direto BOOLEAN;
    v_data DATE;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para concluir inventários.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;

    SELECT fazenda_id, deposito_id, ajuste_automatico, status
      INTO v_fazenda_id, v_deposito_id, v_ajuste_automatico, v_status
      FROM public.auditorias_estoque
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Inventário não encontrado.';
    END IF;

    IF v_deposito_id IS NOT NULL THEN
        PERFORM auth_helpers.exige_deposito(v_deposito_id);   -- PCT-05
    END IF;
    IF v_deposito_id IS NULL THEN
        RAISE EXCEPTION 'Depósito não especificado na auditoria';
    END IF;
    -- Reexecutar aplicaria o ajuste duas vezes.
    IF v_status = 'completed' THEN
        RAISE EXCEPTION 'Esta auditoria já foi concluída e os ajustes já foram aplicados.';
    END IF;
    IF v_status = 'counted' THEN
        RAISE EXCEPTION 'INVENTARIO_AGUARDANDO: esta contagem já foi enviada e aguarda aprovação.';
    END IF;
    -- Sem nenhum item contado a auditoria era concluída com 100% de acuracidade.
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'INVENTARIO_VAZIO: nenhum item foi contado; o inventário não pode ser concluído vazio.';
    END IF;

    -- O que já foi contado (e salvo) guarda o saldo do sistema da hora da contagem.
    SELECT COALESCE(jsonb_object_agg(produto_id::text || '|' || lote,
                    jsonb_build_object('qs', quantidade_sistema, 'qe', quantidade_encontrada, 'ce', contado_em)), '{}'::jsonb)
      INTO v_antigos
      FROM public.auditoria_itens WHERE auditoria_id = p_auditoria_id AND tenant_id = p_tenant_id;

    DELETE FROM public.auditoria_itens WHERE auditoria_id = p_auditoria_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens)
    LOOP
        v_produto_id := (v_item->>'produto_id')::UUID;
        v_lote := COALESCE(NULLIF(btrim(COALESCE(v_item->>'lote', '')), ''), 'GERAL');
        v_validade := NULLIF(v_item->>'data_validade', '')::DATE;

        v_qtd_encontrada := COALESCE((v_item->>'quantidade_encontrada')::NUMERIC, 0);
        IF v_qtd_encontrada < 0 THEN
            RAISE EXCEPTION 'Quantidade contada não pode ser negativa.';
        END IF;

        -- Saldo do sistema NO LOTE contado; se o item já foi contado com a mesma quantidade, vale o
        -- saldo daquele momento (um movimento posterior não vira divergência falsa).
        v_antigo := v_antigos -> (v_produto_id::text || '|' || v_lote);
        IF v_antigo IS NOT NULL AND (v_antigo->>'ce') IS NOT NULL
           AND (v_antigo->>'qe')::numeric = v_qtd_encontrada THEN
            v_qtd_sistema := (v_antigo->>'qs')::numeric;
            v_contado_em := (v_antigo->>'ce')::timestamptz;
        ELSE
            v_qtd_sistema := public.fn_saldo_do_lote(p_tenant_id, v_produto_id, v_deposito_id, v_lote);
            v_contado_em := now();
        END IF;

        SELECT custo_medio INTO v_custo_medio
          FROM public.saldos_estoque
         WHERE tenant_id = p_tenant_id AND produto_id = v_produto_id AND deposito_id = v_deposito_id
         LIMIT 1;
        v_divergencia := v_qtd_encontrada - v_qtd_sistema;

        IF v_custo_medio IS NULL OR v_custo_medio = 0 THEN
            SELECT custo_medio INTO v_custo_medio FROM public.produtos WHERE id = v_produto_id;
            v_custo_medio := COALESCE(v_custo_medio, 0);
        END IF;

        v_custo_divergencia := v_divergencia * v_custo_medio;
        v_total_custo_perdas := v_total_custo_perdas + v_custo_divergencia;

        v_total_items := v_total_items + 1;
        IF v_divergencia <> 0 THEN
            v_total_divergentes := v_total_divergentes + 1;
        END IF;
        IF GREATEST(v_qtd_sistema, v_qtd_encontrada) = 0 THEN
            v_acuracia_item := 1;
        ELSE
            v_acuracia_item := 1 - LEAST(1, ABS(v_divergencia) / GREATEST(v_qtd_sistema, v_qtd_encontrada));
        END IF;
        v_soma_acuracia := v_soma_acuracia + v_acuracia_item;
        IF v_custo_divergencia < 0 THEN
            v_total_perdas := v_total_perdas - v_custo_divergencia;
        ELSE
            v_total_sobras := v_total_sobras + v_custo_divergencia;
        END IF;

        -- Ajuste de estoque sem motivo não passa: é por ele que sumiço vira "quebra".
        v_motivo := NULLIF(btrim(COALESCE(v_item->>'motivo', '')), '');
        IF v_ajuste_automatico = TRUE AND v_divergencia <> 0 AND v_motivo IS NULL THEN
            SELECT nome INTO v_nome FROM public.produtos WHERE id = v_produto_id;
            RAISE EXCEPTION 'MOTIVO_OBRIGATORIO: informe o motivo da divergência de "%".', COALESCE(v_nome, 'item');
        END IF;

        INSERT INTO public.auditoria_itens (
            auditoria_id, tenant_id, produto_id, lote, data_validade,
            quantidade_sistema, quantidade_encontrada, divergencia, custo_divergencia,
            motivo, motivo_detalhe, contado_em
        ) VALUES (
            p_auditoria_id, p_tenant_id, v_produto_id, v_lote, v_validade,
            v_qtd_sistema, v_qtd_encontrada, v_divergencia, v_custo_divergencia,
            v_motivo, NULLIF(btrim(COALESCE(v_item->>'motivo_detalhe', '')), ''), v_contado_em
        );
    END LOOP;

    -- Conclui direto: sem divergência, só conferência, ou dentro do limite sem aprovação.
    SELECT COALESCE(NULLIF(t.settings->>'inventario_aprovacao_acima_de', '')::numeric, 0)
      INTO v_limite FROM public.tenants t WHERE t.id = p_tenant_id;
    v_direto := v_total_divergentes = 0
             OR v_ajuste_automatico IS NOT TRUE
             OR (v_limite > 0 AND (v_total_perdas + v_total_sobras) <= v_limite);

    IF v_direto THEN
        IF v_ajuste_automatico = TRUE AND v_total_divergentes > 0 THEN
            PERFORM public.fn_inventario_aplicar_ajustes(
                p_auditoria_id, p_tenant_id,
                (timezone('America/Sao_Paulo', now()))::date, 'Inventário');
        END IF;
        UPDATE public.auditorias_estoque
           SET status = 'completed',
               items_count = v_total_items,
               accuracy = CASE WHEN v_total_items > 0 THEN round((v_soma_acuracia / v_total_items::NUMERIC) * 100, 1) ELSE 100 END,
               custo_divergencia = v_total_custo_perdas,
               custo_perdas = v_total_perdas,
               custo_sobras = v_total_sobras,
               contado_por = auth.uid(), contado_em = now()
         WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
    ELSE
        UPDATE public.auditorias_estoque
           SET status = 'counted',
               items_count = v_total_items,
               accuracy = CASE WHEN v_total_items > 0 THEN round((v_soma_acuracia / v_total_items::NUMERIC) * 100, 1) ELSE 100 END,
               custo_divergencia = v_total_custo_perdas,
               custo_perdas = v_total_perdas,
               custo_sobras = v_total_sobras,
               contado_por = auth.uid(), contado_em = now()
         WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.aprovar_inventario(p_auditoria_id uuid, p_tenant_id uuid, p_motivo text DEFAULT NULL)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_a RECORD;
    v_usuarios int;
    v_quem text;
BEGIN
    IF auth.uid() IS NULL OR NOT public.fn_pode_modulo('logistica', 'approve') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para aprovar inventários.' USING ERRCODE = '42501';
    END IF;
    IF p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;

    SELECT * INTO v_a FROM public.auditorias_estoque
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Inventário não encontrado.'; END IF;
    PERFORM auth_helpers.exige_deposito(v_a.deposito_id);
    IF v_a.status <> 'counted' THEN
        RAISE EXCEPTION 'INVENTARIO_STATUS: só dá para aprovar um inventário que está aguardando aprovação.';
    END IF;

    SELECT count(*) INTO v_usuarios FROM public.profiles WHERE tenant_id = p_tenant_id;
    IF v_a.contado_por IS NOT DISTINCT FROM auth.uid() AND v_usuarios > 1 THEN
        RAISE EXCEPTION 'AUTOAPROVACAO: quem fez a contagem não pode aprovar o próprio inventário. Peça a outro aprovador.' USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(NULLIF(btrim(p.full_name), ''), lower(p.email), 'Aprovador') INTO v_quem
      FROM public.profiles p WHERE p.id = auth.uid();

    PERFORM public.fn_inventario_aplicar_ajustes(
        p_auditoria_id, p_tenant_id,
        (timezone('America/Sao_Paulo', COALESCE(v_a.contado_em, now())))::date,
        'Inventário aprovado por ' || COALESCE(v_quem, 'aprovador'));

    UPDATE public.auditorias_estoque
       SET status = 'completed', aprovado_por = auth.uid(), aprovado_em = now(),
           motivo_aprovacao = NULLIF(btrim(COALESCE(p_motivo, '')), '')
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.rejeitar_inventario(p_auditoria_id uuid, p_tenant_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_a RECORD;
BEGIN
    IF auth.uid() IS NULL OR NOT public.fn_pode_modulo('logistica', 'approve') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para devolver inventários.' USING ERRCODE = '42501';
    END IF;
    IF p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    IF NULLIF(btrim(COALESCE(p_motivo, '')), '') IS NULL THEN
        RAISE EXCEPTION 'MOTIVO_OBRIGATORIO: explique o que precisa ser recontado.';
    END IF;
    SELECT * INTO v_a FROM public.auditorias_estoque
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Inventário não encontrado.'; END IF;
    PERFORM auth_helpers.exige_deposito(v_a.deposito_id);
    IF v_a.status <> 'counted' THEN
        RAISE EXCEPTION 'INVENTARIO_STATUS: só dá para devolver um inventário que está aguardando aprovação.';
    END IF;
    UPDATE public.auditorias_estoque
       SET status = 'in_progress', motivo_aprovacao = 'Devolvido: ' || btrim(p_motivo),
           contado_por = NULL
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.aprovar_inventario(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rejeitar_inventario(uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.aprovar_inventario(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rejeitar_inventario(uuid, uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.salvar_contagem_parcial(p_auditoria_id uuid, p_tenant_id uuid, p_itens jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_deposito uuid;
    v_status text;
    v_item jsonb;
    v_produto uuid;
    v_lote text;
    v_encontrada numeric;
    v_sistema numeric;
    v_n integer := 0;
    v_antigos jsonb;
    v_antigo jsonb;
    v_contado_em timestamptz;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para contar inventários.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;

    SELECT deposito_id, status INTO v_deposito, v_status
      FROM public.auditorias_estoque WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Inventário não encontrado.';
    END IF;
    IF v_status = 'completed' THEN
        RAISE EXCEPTION 'Este inventário já foi concluído.';
    END IF;
    IF v_status = 'counted' THEN
        RAISE EXCEPTION 'INVENTARIO_AGUARDANDO: esta contagem já foi enviada e aguarda aprovação.';
    END IF;
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' THEN
        RAISE EXCEPTION 'Contagem inválida.';
    END IF;

    SELECT COALESCE(jsonb_object_agg(produto_id::text || '|' || lote,
                    jsonb_build_object('qs', quantidade_sistema, 'qe', quantidade_encontrada, 'ce', contado_em)), '{}'::jsonb)
      INTO v_antigos
      FROM public.auditoria_itens WHERE auditoria_id = p_auditoria_id AND tenant_id = p_tenant_id;

    DELETE FROM public.auditoria_itens WHERE auditoria_id = p_auditoria_id AND tenant_id = p_tenant_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens) LOOP
        v_produto := (v_item->>'produto_id')::uuid;
        v_lote := COALESCE(NULLIF(btrim(COALESCE(v_item->>'lote', '')), ''), 'GERAL');
        v_encontrada := COALESCE((v_item->>'quantidade_encontrada')::numeric, 0);
        IF v_encontrada < 0 THEN
            RAISE EXCEPTION 'Quantidade contada não pode ser negativa.';
        END IF;
        v_antigo := v_antigos -> (v_produto::text || '|' || v_lote);
        IF v_antigo IS NOT NULL AND (v_antigo->>'ce') IS NOT NULL AND (v_antigo->>'qe')::numeric = v_encontrada THEN
            v_sistema := (v_antigo->>'qs')::numeric;
            v_contado_em := (v_antigo->>'ce')::timestamptz;
        ELSE
            v_sistema := public.fn_saldo_do_lote(p_tenant_id, v_produto, v_deposito, v_lote);
            v_contado_em := now();
        END IF;
        INSERT INTO public.auditoria_itens (auditoria_id, tenant_id, produto_id, lote, data_validade,
                                            quantidade_sistema, quantidade_encontrada, divergencia, custo_divergencia,
                                            motivo, motivo_detalhe, contado_em)
        VALUES (p_auditoria_id, p_tenant_id, v_produto, v_lote, NULLIF(v_item->>'data_validade', '')::date,
                v_sistema, v_encontrada, v_encontrada - v_sistema, 0,
                NULLIF(btrim(COALESCE(v_item->>'motivo', '')), ''),
                NULLIF(btrim(COALESCE(v_item->>'motivo_detalhe', '')), ''), v_contado_em);
        v_n := v_n + 1;
    END LOOP;
    RETURN v_n;
END;
$function$;
