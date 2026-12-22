-- Correções da revisão independente das migrations 380000–480000.

-- Quem contou é gravado só pelo banco: a tela (PostgREST) não pode trocar nem preencher.
CREATE OR REPLACE FUNCTION public.trg_inventario_protege_contagem()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
    IF current_user IN ('authenticated', 'anon') THEN
        IF TG_OP = 'INSERT' THEN
            NEW.primeira_contagem_por := NULL;
            NEW.contado_por := NULL;
        ELSE
            NEW.primeira_contagem_por := OLD.primeira_contagem_por;
            NEW.contado_por := OLD.contado_por;
        END IF;
    END IF;
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS a04_protege_contagem ON public.auditorias_estoque;
CREATE TRIGGER a04_protege_contagem BEFORE INSERT OR UPDATE ON public.auditorias_estoque
    FOR EACH ROW EXECUTE FUNCTION public.trg_inventario_protege_contagem();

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
    v_pct NUMERIC;
    v_txt TEXT;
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

    -- Divergência acima do limite da fazenda não conclui com uma contagem só (nem dentro do limite em R$).
    IF v_direto AND v_ajuste_automatico IS TRUE AND v_total_divergentes > 0 THEN
        SELECT f.configuracoes->'estoque'->>'inventarioSegundaContagemPct' INTO v_txt
          FROM public.fazendas f WHERE f.id = v_fazenda_id;
        v_pct := CASE WHEN v_txt ~ '^[0-9]+([.][0-9]+)?$' THEN v_txt::numeric ELSE 0 END;
        IF v_pct > 0
           AND EXISTS (SELECT 1 FROM public.auditorias_estoque a
                        WHERE a.id = p_auditoria_id
                          AND (a.primeira_contagem_por IS NULL OR a.primeira_contagem_por IS NOT DISTINCT FROM auth.uid()))
           AND (SELECT count(*) FROM public.profiles p WHERE p.tenant_id = p_tenant_id) > 1
           AND EXISTS (SELECT 1 FROM public.auditoria_itens i
                        WHERE i.auditoria_id = p_auditoria_id
                          AND abs(i.quantidade_encontrada - i.quantidade_sistema) > abs(i.quantidade_sistema) * v_pct / 100) THEN
            v_direto := false;
        END IF;
    END IF;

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

CREATE OR REPLACE FUNCTION public.custo_animal_itens(p_tenant_id uuid, p_animal_id uuid)
 RETURNS TABLE(data date, componente text, valor numeric, descricao text, fase text, origem text, origem_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_fim_cria date;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT a.fazenda_id FROM public.animais a WHERE a.id = p_animal_id));

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    -- Bezerro nascido: o custo anterior à desmama não entra (D-06), igual a custo_animais_resumo.
    SELECT CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                 AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL)
                THEN COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) END
      INTO v_fim_cria
      FROM public.animais a WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id;

    RETURN QUERY
    SELECT l.data, l.componente, l.valor,
           CASE l.componente
               WHEN 'AQUISICAO' THEN 'Compra do animal'
               WHEN 'NUTRICAO' THEN COALESCE((SELECT d.nome FROM public.custos_animal c
                                               JOIN public.dietas d ON d.id = c.dieta_id WHERE c.id = l.origem_id), 'Trato')
               WHEN 'SANIDADE' THEN COALESCE((SELECT COALESCE(s.titulo, s.produto) FROM public.sanidade_animais sa
                                               JOIN public.sanidade s ON s.id = sa.sanidade_id WHERE sa.id = l.origem_id), 'Manejo sanitário')
               WHEN 'SANIDADE_SERVICO' THEN COALESCE((SELECT s.titulo FROM public.sanidade s WHERE s.id = l.origem_id), 'Serviço sanitário')
               WHEN 'REPRODUCAO' THEN COALESCE((SELECT e.tipo_evento FROM public.eventos_reprodutivos e WHERE e.id = l.origem_id), 'Manejo reprodutivo')
               WHEN 'ESTOQUE' THEN COALESCE((SELECT p.nome FROM public.movimentacoes_estoque m
                                              JOIN public.produtos p ON p.id = m.produto_id WHERE m.id = l.origem_id), 'Insumo do estoque')
               WHEN 'MAQUINARIO' THEN 'Maquinário do lote'
               WHEN 'FRETE' THEN 'Frete do lote'
               WHEN 'DESPESA' THEN COALESCE((SELECT k.nome FROM public.categorias_sistema k WHERE k.id = l.origem_id), 'Despesa sem categoria') || ' (rateio do mês)'
               ELSE l.componente
           END,
           l.fase, l.origem, l.origem_id
      FROM public.vw_custo_animal_lancamentos l
     WHERE l.tenant_id = p_tenant_id AND l.animal_id = p_animal_id
       AND NOT (v_fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < v_fim_cria)
    UNION ALL
    -- custo de formação do bezerro nascido: o mesmo valor que custo_animais_resumo soma
    SELECT COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int),
           'REPRODUCAO'::text, f.valor::numeric, 'Formação do bezerro (até a desmama)'::text, NULL::text, 'animais'::text, a.id
      FROM public.animais a
     CROSS JOIN LATERAL (SELECT public.fn_pecuaria_parametro(p_tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) AS valor) f
     WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND f.valor > 0
       AND lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
       AND (COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) <= current_date
            OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
     ORDER BY 1 DESC NULLS LAST, 2;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_confinamento_fechamento(p_tenant uuid, p_id uuid, p_data_fim date, p_peso_final numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_c       public.confinamento%ROWTYPE;
    v_rend    numeric := public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52);
    v_diaria  numeric := public.fn_pecuaria_parametro(p_tenant, 'diariaOperacionalConfinamento', 0, 500, 0);
    v_dof     int;
    v_gmd     numeric;
    v_vivos   int;
    v_entrada int;
    v_saida   int;
    v_mortes  int;
    v_arrobas numeric;
    v_dias    numeric;
    v_aq      numeric;
    v_nu      numeric;
    v_sa      numeric;
    v_ou      numeric;
    v_op      numeric;
    v_tem     boolean;
    v_custo   numeric;
    v_pode_fin boolean := (auth.uid() IS NULL OR public.fn_pode_modulo('financeiro', 'read'));
    cr        public.resultado_lote_calc;
    v_margem  numeric;
BEGIN
    SELECT * INTO v_c FROM public.confinamento WHERE id = p_id AND tenant_id = p_tenant AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;

    v_dof := GREATEST(1, p_data_fim - COALESCE(v_c.data_inicio, p_data_fim));
    IF COALESCE(v_c.peso_entrada, 0) > 0 AND p_peso_final IS NOT NULL THEN
        v_gmd := round((p_peso_final - v_c.peso_entrada) / v_dof, 3);
        IF v_gmd > 5 THEN
            RAISE EXCEPTION 'GMD de % kg/dia é impossível (máximo 5). Confira o peso de entrada (%), o peso de saída (%) e as datas.',
                replace(v_gmd::text, '.', ','), v_c.peso_entrada, p_peso_final;
        END IF;
    END IF;

    IF v_c.lote_id IS NULL THEN
        v_vivos := 0; v_mortes := 0; v_saida := 0;
    ELSE
        SELECT count(*) FILTER (WHERE a.lote_id = v_c.lote_id AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA')),
               count(*) FILTER (WHERE upper(coalesce(a.baixa_tipo, '')) = 'MORTE'
                                  AND (v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.baixa_data <= p_data_fim),
               count(*) FILTER (WHERE upper(coalesce(a.status, '')) NOT IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO'))
          INTO v_vivos, v_mortes, v_saida
          FROM public.animais a
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id;
    END IF;
    v_entrada := COALESCE(v_c.cabecas_entrada, v_saida + v_mortes);

    IF COALESCE(v_c.peso_entrada, 0) > 0 AND p_peso_final IS NOT NULL THEN
        v_arrobas := round(v_vivos * (p_peso_final * v_rend / 100.0 - v_c.peso_entrada * (v_rend - 4) / 100.0) / 15.0, 3);
    END IF;

    -- Animal-dias: presença de cada animal no lote dentro do ciclo (vw_frota_estadias_lote).
    SELECT COALESCE(sum(GREATEST(LEAST(e.fim, p_data_fim) - GREATEST(e.ini, COALESCE(v_c.data_inicio, e.ini)), 0)), 0)
      INTO v_dias
      FROM public.vw_frota_estadias_lote e
     WHERE e.tenant_id = p_tenant AND e.lote_id = v_c.lote_id;

    -- Custo do ciclo: tudo que o lote consumiu entre a entrada e a saída (motor único), por natureza.
    -- Aquisição à parte (não entra no custo do ciclo, PCT-14). Sem nenhum lançamento: desconhecido (NULL), não R$ 0.
    IF v_c.lote_id IS NOT NULL THEN
        SELECT sum(l.valor) FILTER (WHERE l.componente = 'AQUISICAO'),
               sum(l.valor) FILTER (WHERE l.componente = 'NUTRICAO' AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               sum(l.valor) FILTER (WHERE l.componente IN ('SANIDADE', 'SANIDADE_SERVICO') AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               sum(l.valor) FILTER (WHERE l.componente NOT IN ('AQUISICAO', 'NUTRICAO', 'SANIDADE', 'SANIDADE_SERVICO')
                                      AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               bool_or(l.componente <> 'AQUISICAO' AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim)
          INTO v_aq, v_nu, v_sa, v_ou, v_tem
          FROM public.vw_custo_animal_lancamentos l
          JOIN public.animais a ON a.id = l.animal_id AND a.tenant_id = p_tenant
         WHERE l.tenant_id = p_tenant AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id;
    END IF;
    -- bezerro nascido entra com o custo de formação, como se fosse o preço de compra
    IF v_c.lote_id IS NOT NULL THEN
        SELECT CASE WHEN COALESCE(sum(f.valor), 0) > 0 THEN COALESCE(v_aq, 0) + sum(f.valor) ELSE v_aq END
          INTO v_aq
          FROM public.animais a
         CROSS JOIN LATERAL (SELECT public.fn_pecuaria_parametro(p_tenant, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) AS valor) f
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id
           AND lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
           AND (COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant, 'diasDesmama', 90, 365, 205)::int) <= p_data_fim
                OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'));
    END IF;
    v_op := round(v_diaria * v_dias, 2);
    IF COALESCE(v_tem, false) OR v_op > 0 THEN
        v_custo := round(COALESCE(v_nu, 0) + COALESCE(v_sa, 0) + COALESCE(v_ou, 0) + v_op, 2);
    END IF;

    -- Receita e margem (só com permissão do Financeiro): lê o MESMO resultado do lote (resultado_lote).
    IF v_pode_fin AND v_c.lote_id IS NOT NULL THEN
        SELECT * INTO cr FROM public.fn_resultado_lotes_calc(p_tenant, ARRAY[v_c.lote_id],
               CASE WHEN auth_helpers.fazendas_do_usuario() IS NULL THEN NULL ELSE v_c.fazenda_id END);
        IF cr.lote_id IS NOT NULL THEN
            v_margem := round(cr.receita - cr.custo_vendidos - cr.custo_perdas - v_op, 2);
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'dof_real', v_dof,
        'gmd_realizado', v_gmd,
        'cabecas', v_vivos,
        'arrobas_produzidas', v_arrobas,
        'rendimento_pct', v_rend,
        'cabecas_entrada', v_entrada,
        'cabecas_saida', v_saida,
        'mortes', v_mortes,
        'mortalidade_pct', CASE WHEN v_entrada > 0 THEN round(v_mortes::numeric / v_entrada * 100, 2) END,
        'animal_dias', v_dias,
        'custo_aquisicao', round(v_aq, 2),
        'custo_nutricao', round(v_nu, 2),
        'custo_sanidade', round(v_sa, 2),
        'custo_operacional', CASE WHEN v_diaria > 0 THEN v_op END,
        'custo_outros', round(v_ou, 2),
        'custo_total_ciclo', v_custo,
        'custo_cabeca_dia', CASE WHEN v_custo IS NOT NULL AND v_dias > 0 THEN round(v_custo / v_dias, 2) END,
        'diaria_operacional', v_diaria,
        'receita', CASE WHEN cr.lote_id IS NOT NULL THEN cr.receita END,
        'resultado_pendente_acerto', CASE WHEN cr.lote_id IS NOT NULL THEN (cr.vendidas = 0 OR cr.receita_estimada) END,
        'margem', v_margem,
        'margem_cabeca', CASE WHEN v_margem IS NOT NULL AND cr.vendidas > 0 THEN round(v_margem / cr.vendidas, 2) END
    );
END
$function$;

CREATE OR REPLACE FUNCTION public.get_rastreabilidade_lote(p_tenant_id uuid, p_produto_id uuid, p_lote text, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(data_manejo date, fazenda_id uuid, animal_id uuid, brinco text, lote_pecuario text, titulo text, status text, aplicador text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a rastreabilidade de lotes.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT * FROM (
        SELECT s.data_manejo::date, s.fazenda_id, s.animal_id, a.brinco::text, l.nome::text,
               s.titulo::text, s.status::text, s.aplicador::text
          FROM sanidade s
          LEFT JOIN animais a ON a.id = s.animal_id
          LEFT JOIN lotes l ON l.id = s.lote_id
         WHERE s.tenant_id = p_tenant_id AND s.deleted_at IS NULL
           AND s.produto_id = p_produto_id
           AND lower(btrim(COALESCE(p_lote, ''))) = ANY (string_to_array(lower(btrim(COALESCE(s.lote_produto, ''))), ', '))
           AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id)
        UNION ALL
        SELECT m.data_movimentacao::date, m.fazenda_id, m.animal_id, a.brinco::text, l.nome::text,
               ('Estoque: ' || COALESCE(nullif(btrim(m.origem_destino), ''), nullif(btrim(m.motivo), ''), 'saída')
                  || ' (' || m.quantidade::float8::text || ')')::text,
               m.tipo::text, m.responsavel::text
          FROM movimentacoes_estoque m
          LEFT JOIN animais a ON a.id = m.animal_id
          LEFT JOIN lotes l ON l.id = m.lote_pecuario_id
         WHERE m.tenant_id = p_tenant_id AND m.deleted_at IS NULL
           AND m.produto_id = p_produto_id
           AND upper(m.tipo::text) <> 'ENTRADA'
           -- movimento estornado (e o próprio estorno) não é consumo
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.deleted_at IS NULL AND e.observacao = 'estorno_de:' || m.id::text)
           -- saída sem lote informado (trato, baixa comum): vale o lote que o FEFO consumiu
           AND (lower(btrim(COALESCE(m.lote, ''))) = lower(btrim(COALESCE(p_lote, '')))
                OR (NULLIF(btrim(COALESCE(m.lote, '')), '') IS NULL
                    AND EXISTS (SELECT 1 FROM public.fn_consumo_por_lote(p_tenant_id, m.id) c
                                 WHERE lower(c.lote) = lower(btrim(COALESCE(p_lote, ''))))))
           AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
           -- a saída do manejo que já aparece acima não se repete
           AND NOT EXISTS (SELECT 1 FROM sanidade s
                            WHERE s.tenant_id = p_tenant_id AND s.deleted_at IS NULL
                              AND m.origem_destino LIKE '%[REF:' || s.id::text || ']%'
                              AND lower(btrim(COALESCE(p_lote, ''))) = ANY (string_to_array(lower(btrim(COALESCE(s.lote_produto, ''))), ', ')))
    ) t(data_manejo, fazenda_id, animal_id, brinco, lote_pecuario, titulo, status, aplicador)
    ORDER BY 1 DESC, 4;
END;
$function$;
