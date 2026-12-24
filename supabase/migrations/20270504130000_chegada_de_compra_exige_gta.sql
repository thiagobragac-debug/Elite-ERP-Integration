-- Lote 14 (CPG-02): gado comprado não chega sem GTA. Sem o documento, a chegada pede uma justificativa que fica gravada.
-- Parte da versão da migration 20270429100000 (compra com animais a chegar), que precisa estar aplicada antes.
do $guarda$
begin
  if pg_get_functiondef('public.rpc_concluir_compra_animais(uuid,uuid,date,numeric,uuid,uuid[],numeric)'::regprocedure) not like '%A_CHEGAR%' then
    raise exception 'Aplique antes a migration 20270429100000 (compra com animais a chegar).';
  end if;
end
$guarda$;
ALTER TABLE public.lotes_compra ADD COLUMN IF NOT EXISTS sem_gta_motivo text;
COMMENT ON COLUMN public.lotes_compra.sem_gta_motivo IS 'Por que os animais chegaram sem GTA (preenchido na chegada)';
DROP FUNCTION public.rpc_concluir_compra_animais(uuid, uuid, date, numeric, uuid, uuid[], numeric);
CREATE OR REPLACE FUNCTION public.rpc_concluir_compra_animais(p_tenant_id uuid, p_lote_id uuid, p_data_chegada date DEFAULT NULL::date, p_peso_chegada_kg numeric DEFAULT NULL::numeric, p_pasto_id uuid DEFAULT NULL::uuid, p_mortos uuid[] DEFAULT NULL::uuid[], p_valor_final numeric DEFAULT NULL::numeric, p_gta_numero text DEFAULT NULL::text, p_sem_gta_motivo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_status      text;
    v_exige       boolean;
    v_prev        date;
    v_data_compra date;
    v_peso_compra numeric;
    v_chegada     date;
    v_liberados   int := 0;
    v_n           int;
    v_base        numeric;
    v_quebra_pct  numeric := NULL;
    v_n_pes       int := 0;
    v_fator       numeric;
    -- mortes no transporte
    v_mortos      uuid[] := '{}';
    v_n_mortos    int := 0;
    v_ok          int;
    v_total       int;
    v_custo_total numeric;
    v_vivos       int;
    -- pasto
    v_pasto_faz   uuid;
    v_no_pasto    int := 0;
    -- PCT-18 (CPA-02): acerto pelo peso de chegada / morte por conta do vendedor
    v_forma       text;
    v_preco_neg   numeric;
    v_preco_arr   numeric;
    v_preco_kg    numeric;
    v_base_peso   text;
    v_quebra_comb numeric;
    v_morte_conta text;
    v_val_ant     numeric;
    v_val_orig    numeric;
    v_desc        numeric;
    v_qtd_lote    int;
    v_peso_orig   numeric;
    v_forn        uuid;
    v_frete       numeric;
    v_frete_por   text;
    v_comissao    numeric;
    v_lote_dest   uuid;
    v_custo_apl   numeric;
    v_ret_ant     numeric;
    v_ret_novo    numeric;
    v_cheio       numeric;
    v_val_novo    numeric := NULL;
    v_recalc      boolean := false;
    v_vivos_fim   int;
    v_alvo        numeric;
    v_pago_np     numeric;
    v_baixado     numeric;
    v_aberto_tot  numeric;
    v_aberto_novo numeric;
    v_custo_novo  numeric;
    v_soma_vivos  numeric := 0;
    v_acum        numeric;
    v_novo        numeric;
    v_ult         uuid;
    -- PCT-25d: a nota de entrada gerada na compra acompanha o valor acertado
    v_nota_id     uuid;
    v_dif_nota    numeric;
    r             record;

BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar a chegada de compras.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT l.status, coalesce(l.exige_quarentena, false), l.data_chegada, l.data_compra, l.peso_total_kg
      INTO v_status, v_exige, v_prev, v_data_compra, v_peso_compra
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;
    IF upper(coalesce(v_status, '')) NOT IN ('PENDENTE', 'EM_TRANSITO') THEN
        RAISE EXCEPTION 'Só é possível registrar a chegada de compras Pendentes ou Em Trânsito (status atual: %).', v_status
            USING ERRCODE = 'P0001';
    END IF;

    -- CPG-02: a GTA acompanha o gado. Vale a da compra ou a digitada agora; sem ela, só com justificativa.
    IF nullif(btrim(coalesce(p_gta_numero, '')), '') IS NOT NULL THEN
        UPDATE public.lotes_compra SET gta_numero = btrim(p_gta_numero), sem_gta_motivo = NULL
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    ELSIF NOT EXISTS (SELECT 1 FROM public.lotes_compra l WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
                         AND coalesce(nullif(btrim(l.gta_numero), ''), nullif(btrim(l.gta), '')) IS NOT NULL) THEN
        IF length(btrim(coalesce(p_sem_gta_motivo, ''))) < 10 THEN
            RAISE EXCEPTION 'GTA_OBRIGATORIA: informe o número da GTA ou explique por que os animais chegaram sem ela (mínimo 10 letras).'
                USING ERRCODE = 'P0001';
        END IF;
        UPDATE public.lotes_compra SET sem_gta_motivo = btrim(p_sem_gta_motivo)
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- A data informada na chegada prevalece sobre a "previsão" gravada na compra.
    v_chegada := coalesce(p_data_chegada, v_prev, v_hoje);
    IF v_chegada > v_hoje THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_compra IS NOT NULL AND v_chegada < v_data_compra THEN
        RAISE EXCEPTION 'A chegada não pode ser anterior à data da compra (%).',
            to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

    -- V-12: a partir daqui o gado está na fazenda. Passa por QUARENTENA e, se a compra não exige
    -- quarentena, vira ATIVO mais abaixo (o fluxo que já existia).
    UPDATE public.animais a
       SET status = 'QUARENTENA'
     WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL AND a.status = 'A_CHEGAR';

    -- ── Mortes no transporte ────────────────────────────────────────────────
    SELECT coalesce(array_agg(DISTINCT x), '{}') INTO v_mortos
      FROM unnest(coalesce(p_mortos, '{}'::uuid[])) AS x
     WHERE x IS NOT NULL;
    v_n_mortos := coalesce(array_length(v_mortos, 1), 0);

    IF v_n_mortos > 0 THEN
        SELECT count(*) INTO v_ok
          FROM public.animais a
         WHERE a.id = ANY (v_mortos) AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
        IF v_ok <> v_n_mortos THEN
            RAISE EXCEPTION 'Há animal informado como morto que não pertence a esta compra (ou já foi baixado).'
                USING ERRCODE = 'P0001';
        END IF;

        SELECT count(*), coalesce(sum(coalesce(a.valor_compra, 0)), 0)
          INTO v_total, v_custo_total
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

        PERFORM public.rpc_baixar_animal(p_tenant_id, v_mortos, 'MORTE', v_chegada,
                                         'Morte no transporte da compra', 'Transporte');

        -- O que foi pago pelo lote é absorvido por quem chegou vivo.
        v_vivos := v_total - v_n_mortos;
        IF v_vivos > 0 AND v_custo_total > 0 THEN
            -- CPG-03: o rateio por peso feito no cadastro continua valendo; sem valor no animal, partes iguais
            SELECT coalesce(sum(a.valor_compra), 0) INTO v_soma_vivos FROM public.animais a
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
            UPDATE public.animais a
               SET valor_compra = round(v_custo_total * CASE WHEN v_soma_vivos > 0 THEN coalesce(a.valor_compra, 0) / v_soma_vivos ELSE 1.0 / v_vivos END, 2)
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
            UPDATE public.animais a
               SET valor_compra = 0
             WHERE a.id = ANY (v_mortos) AND a.tenant_id = p_tenant_id;
        END IF;
    END IF;

    -- ── Peso de chegada (opcional): quebra de transporte + pesagem de chegada por animal ──
    IF p_peso_chegada_kg IS NOT NULL THEN
        IF p_peso_chegada_kg <= 0 THEN
            RAISE EXCEPTION 'O peso de chegada deve ser maior que zero.' USING ERRCODE = 'P0001';
        END IF;

        SELECT count(*), coalesce(sum(coalesce(a.peso_inicial, a.peso_atual, 0)), 0)
          INTO v_n, v_base
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

        IF v_n > 0 THEN
            IF p_peso_chegada_kg / v_n < 5 OR p_peso_chegada_kg / v_n > 1500 THEN
                RAISE EXCEPTION 'Peso de chegada incompatível com % animais (média de % kg).',
                    v_n, round(p_peso_chegada_kg / v_n, 1) USING ERRCODE = 'P0001';
            END IF;

            -- Base da quebra: peso da balança da compra; sem ele (ou com mortes, quando o peso
            -- da compra inclui quem não chegou), a soma dos pesos de entrada dos vivos.
            IF coalesce(v_peso_compra, 0) > 0 AND v_n_mortos = 0 THEN
                v_quebra_pct := round((v_peso_compra - p_peso_chegada_kg) / v_peso_compra * 100, 2);
            ELSIF v_base > 0 THEN
                v_quebra_pct := round((v_base - p_peso_chegada_kg) / v_base * 100, 2);
            END IF;

            v_fator := CASE WHEN v_base > 0 THEN p_peso_chegada_kg / v_base ELSE NULL END;

            -- Peso rateado pela proporção de cada animal na entrada (sem base: média igual).
            -- Mesmo dia da pesagem de entrada: atualiza a pesagem existente.
            INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
            SELECT p_tenant_id, a.fazenda_id, a.id,
                   least(1500, greatest(5, round(
                       CASE WHEN v_fator IS NOT NULL
                            THEN coalesce(a.peso_inicial, a.peso_atual, 0) * v_fator
                            ELSE p_peso_chegada_kg / v_n END, 1))),
                   v_chegada, 'Pesagem de chegada — compra'
              FROM public.animais a
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
            ON CONFLICT (tenant_id, animal_id, data_pesagem) WHERE deleted_at IS NULL
            DO UPDATE SET peso = EXCLUDED.peso, observacao = EXCLUDED.observacao;
            GET DIAGNOSTICS v_n_pes = ROW_COUNT;

            -- O peso de ENTRADA na fazenda é o de chegada: o desempenho (ganho, GMD) passa a ser
            -- medido a partir dele. O peso da balança do vendedor fica guardado em peso_origem_kg.
            UPDATE public.animais a
               SET peso_origem_kg = coalesce(a.peso_origem_kg, a.peso_inicial),
                   peso_inicial   = p.peso
              FROM public.pesagens p
             WHERE p.animal_id = a.id AND p.tenant_id = p_tenant_id
               AND p.data_pesagem = v_chegada AND p.deleted_at IS NULL
               AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

            -- A "pesagem de entrada" gerada na compra (balança do vendedor, outra data) sai do
            -- histórico: junto com a de chegada ela virava perda de peso e derrubava o GMD.
            UPDATE public.pesagens p
               SET deleted_at = now()
              FROM public.animais a
             WHERE p.animal_id = a.id AND p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
               AND p.observacao = 'Pesagem de entrada — compra'
               AND p.data_pesagem < v_chegada
               AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id;
        END IF;
    END IF;

    -- ── Pasto de destino (opcional) ─────────────────────────────────────────
    IF p_pasto_id IS NOT NULL THEN
        SELECT pa.fazenda_id INTO v_pasto_faz
          FROM public.pastos pa
         WHERE pa.id = p_pasto_id AND pa.tenant_id = p_tenant_id AND pa.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Pasto de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF EXISTS (SELECT 1 FROM public.animais a
                    WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
                      AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
                      AND a.fazenda_id IS DISTINCT FROM v_pasto_faz) THEN
            RAISE EXCEPTION 'O pasto escolhido é de outra fazenda: os animais desta compra entram na fazenda de destino.'
                USING ERRCODE = 'P0001';
        END IF;

        INSERT INTO public.pasto_movimentacoes
            (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, motivo, user_id)
        SELECT p_tenant_id, a.fazenda_id, a.id, a.pasto_id, p_pasto_id, v_chegada, 'Chegada de compra', auth.uid()
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
           AND a.pasto_id IS DISTINCT FROM p_pasto_id;

        -- O gatilho de animais recusa pasto em reforma/carência com a mensagem própria.
        UPDATE public.animais a
           SET pasto_id = p_pasto_id
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
           AND a.pasto_id IS DISTINCT FROM p_pasto_id;
        GET DIAGNOSTICS v_no_pasto = ROW_COUNT;
    END IF;

    IF NOT v_exige THEN
        UPDATE public.animais a
           SET status = 'ATIVO'
         WHERE a.tenant_id = p_tenant_id
           AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL
           AND a.status = 'QUARENTENA';
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    -- ── PCT-18 (CPA-02): a quantidade recebida do lote de destino desconta os mortos ──
    SELECT l.forma_negociacao, l.preco_negociado, l.preco_arroba, l.base_peso, l.quebra_combinada_pct,
           l.morte_por_conta, coalesce(l.valor_total, 0), coalesce(l.valor_original, l.valor_total, 0),
           coalesce(l.valor_desconto, 0), coalesce(l.quantidade_cabecas, 0), coalesce(l.peso_total_kg, 0),
           l.fornecedor_id, coalesce(l.valor_frete, 0), l.frete_por_conta, coalesce(l.comissao_corretor, 0),
           l.lote_destino_id, coalesce(l.lote_custo_aplicado, 0), coalesce(l.funrural_retido, 0)
      INTO v_forma, v_preco_neg, v_preco_arr, v_base_peso, v_quebra_comb, v_morte_conta, v_val_ant, v_val_orig,
           v_desc, v_qtd_lote, v_peso_orig, v_forn, v_frete, v_frete_por, v_comissao, v_lote_dest, v_custo_apl, v_ret_ant
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id;
    v_base_peso   := coalesce(v_base_peso, 'ORIGEM');
    v_morte_conta := coalesce(v_morte_conta, 'COMPRADOR');

    SELECT count(*) INTO v_vivos_fim
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

    IF v_n_mortos > 0 AND v_lote_dest IS NOT NULL THEN
        UPDATE public.lotes l
           SET quantidade_recebida = greatest(coalesce(l.quantidade_recebida, 0) - v_n_mortos, 0),
               custo_por_cabeca    = round(coalesce(l.custo_total_aquisicao, 0)
                                           / nullif(greatest(coalesce(l.quantidade_recebida, 0) - v_n_mortos, 0), 0), 2)
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;
        UPDATE public.lotes_compra
           SET lote_qtd_aplicada = greatest(coalesce(lote_qtd_aplicada, 0) - v_n_mortos, 0)
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- ── PCT-18 (CPA-02): acerto do valor pela base de peso combinada e/ou morte por conta do vendedor ──
    IF v_base_peso = 'DESTINO' AND p_peso_chegada_kg IS NULL THEN
        RAISE EXCEPTION 'ACERTO_PESO: esta compra foi fechada pelo peso de chegada. Informe o peso total dos animais que chegaram.'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_valor_final IS NOT NULL AND p_valor_final <= 0 THEN
        RAISE EXCEPTION 'O valor final da compra deve ser maior que zero.' USING ERRCODE = 'P0001';
    END IF;

    IF v_base_peso <> 'ORIGEM' OR (v_morte_conta = 'VENDEDOR' AND v_n_mortos > 0) OR p_valor_final IS NOT NULL THEN
        v_preco_kg := CASE v_forma
                        WHEN 'KG'     THEN coalesce(v_preco_neg, v_preco_arr / 30)
                        WHEN 'ARROBA' THEN coalesce(v_preco_neg, v_preco_arr) / 30
                      END;
        IF p_valor_final IS NOT NULL THEN
            v_val_novo := round(p_valor_final, 2);
        ELSE
            IF v_base_peso = 'DESTINO' THEN
                IF v_vivos_fim <= 0 OR coalesce(v_preco_kg, 0) <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_PESO: sem animais vivos ou sem preço combinado para recalcular o valor da compra.'
                        USING ERRCODE = 'P0001';
                END IF;
                -- o peso de chegada é só dos vivos: a média por cabeça vale para o lote todo; se a morte
                -- for do vendedor, o valor volta a cobrir só os vivos (abaixo).
                v_cheio := v_preco_kg * (p_peso_chegada_kg / v_vivos_fim) * v_qtd_lote;
            ELSIF v_base_peso = 'ORIGEM_COM_QUEBRA' THEN
                IF coalesce(v_preco_kg, 0) <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_PESO: falta o preço combinado para recalcular o valor da compra.' USING ERRCODE = 'P0001';
                END IF;
                v_cheio := v_preco_kg * v_peso_orig * (1 - coalesce(v_quebra_comb, 0) / 100);
            ELSE
                v_cheio := v_val_orig;
            END IF;
            IF v_morte_conta = 'VENDEDOR' AND v_n_mortos > 0 AND v_qtd_lote > 0 THEN
                v_val_novo := round(v_cheio * v_vivos_fim / v_qtd_lote, 2);
            ELSE
                v_val_novo := round(v_cheio, 2);
            END IF;
        END IF;
        IF v_val_novo <= 0 THEN
            RAISE EXCEPTION 'ACERTO_PESO: o valor recalculado da compra ficou zerado. Confira o peso e o preço.' USING ERRCODE = 'P0001';
        END IF;
        v_recalc := abs(v_val_novo - v_val_ant) >= 0.01;
    END IF;

    IF v_recalc THEN
        -- retenção de Funrural acompanha o valor (mesma proporção sobre valor − desconto)
        v_ret_novo := CASE WHEN v_ret_ant > 0 AND (v_val_ant - v_desc) > 0
                           THEN round(v_ret_ant * (v_val_novo - v_desc) / (v_val_ant - v_desc), 2) ELSE 0 END;
        v_alvo := (v_val_novo - v_desc) - v_ret_novo;
        IF v_alvo <= 0 THEN
            RAISE EXCEPTION 'ACERTO_VALOR: o desconto e a retenção deixam o valor ao vendedor zerado. Confira o valor final.' USING ERRCODE = 'P0001';
        END IF;

        -- parcelas do vendedor: só as abertas são reescritas; o que já foi pago/baixado fica
        SELECT coalesce(sum(c.valor_total) FILTER (WHERE c.status <> 'PENDENTE'), 0),
               coalesce(sum(coalesce(c.valor_baixado, 0)) FILTER (WHERE c.status = 'PENDENTE'), 0),
               coalesce(sum(c.valor_total - coalesce(c.valor_baixado, 0)) FILTER (WHERE c.status = 'PENDENTE'), 0)
          INTO v_pago_np, v_baixado, v_aberto_tot
          FROM public.contas_pagar c
         WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id
           AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL;
        v_aberto_novo := v_alvo - v_pago_np - v_baixado;
        IF v_aberto_tot > 0 THEN
            IF v_aberto_novo <= 0 THEN
                RAISE EXCEPTION 'ACERTO_VALOR: o novo valor ao vendedor (R$ %) é menor que o já pago (R$ %). Estorne o pagamento no Financeiro antes de registrar a chegada.',
                    v_alvo, v_pago_np + v_baixado USING ERRCODE = 'P0001';
            END IF;
            v_acum := 0;
            SELECT c.id INTO v_ult FROM public.contas_pagar c
             WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.status = 'PENDENTE'
               AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL
             ORDER BY c.data_vencimento DESC, c.parcela_num DESC NULLS LAST, c.id DESC LIMIT 1;
            FOR r IN SELECT c.id, c.valor_total, coalesce(c.valor_baixado, 0) AS baix, c.valor_original
                       FROM public.contas_pagar c
                      WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.status = 'PENDENTE'
                        AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL
                      ORDER BY c.data_vencimento, c.parcela_num, c.id
            LOOP
                IF r.id = v_ult THEN
                    v_novo := r.baix + (v_aberto_novo - v_acum);
                ELSE
                    v_novo := r.baix + round((r.valor_total - r.baix) * v_aberto_novo / v_aberto_tot, 2);
                    v_acum := v_acum + (v_novo - r.baix);
                END IF;
                IF v_novo <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_VALOR: uma parcela do vendedor ficaria sem valor. Confira o valor final.' USING ERRCODE = 'P0001';
                END IF;
                UPDATE public.contas_pagar
                   SET valor_total    = v_novo,
                       valor_original = CASE WHEN valor_original IS NOT DISTINCT FROM r.valor_total THEN v_novo ELSE valor_original END
                 WHERE id = r.id;
            END LOOP;
        ELSIF abs(v_alvo - v_pago_np) > 0.01 THEN
            RAISE EXCEPTION 'ACERTO_VALOR: as parcelas do vendedor já foram pagas. Estorne o pagamento no Financeiro antes de registrar a chegada com acerto.'
                USING ERRCODE = 'P0001';
        END IF;

        -- títulos de Funrural/SENAR retidos acompanham a nova retenção
        IF v_ret_ant > 0 THEN
            IF EXISTS (SELECT 1 FROM public.contas_pagar c
                        WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                          AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                          AND c.status <> 'PENDENTE') THEN
                RAISE EXCEPTION 'ACERTO_VALOR: o Funrural desta compra já foi recolhido. Estorne o recolhimento antes de registrar a chegada com acerto.'
                    USING ERRCODE = 'P0001';
            END IF;
            v_acum := 0;
            FOR r IN SELECT c.id, c.valor_total, row_number() OVER (ORDER BY c.valor_total DESC, c.id) AS rn
                       FROM public.contas_pagar c
                      WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                        AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                      ORDER BY c.valor_total DESC, c.id
            LOOP
                v_novo := round(r.valor_total * v_ret_novo / v_ret_ant, 2);
                v_acum := v_acum + v_novo;
                UPDATE public.contas_pagar SET valor_total = v_novo,
                       valor_original = CASE WHEN valor_original IS NOT DISTINCT FROM r.valor_total THEN v_novo ELSE valor_original END
                 WHERE id = r.id;
            END LOOP;
            -- centavos de arredondamento ficam no maior título
            IF v_acum <> v_ret_novo THEN
                UPDATE public.contas_pagar SET valor_total = valor_total + (v_ret_novo - v_acum)
                 WHERE id = (SELECT c.id FROM public.contas_pagar c
                              WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                                AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                              ORDER BY c.valor_total DESC, c.id LIMIT 1);
            END IF;
        END IF;

        -- custo de aquisição: os que chegaram vivos absorvem o novo total (mortos ficam com zero)
        v_custo_novo := greatest(0, v_val_novo - v_desc)
                        + CASE WHEN v_frete_por = 'FOB' THEN v_frete ELSE 0 END + v_comissao;
        IF v_vivos_fim > 0 THEN
            SELECT coalesce(sum(a.valor_compra), 0) INTO v_soma_vivos FROM public.animais a
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
            UPDATE public.animais a
               SET valor_compra = round(v_custo_novo * CASE WHEN v_soma_vivos > 0 THEN coalesce(a.valor_compra, 0) / v_soma_vivos ELSE 1.0 / v_vivos_fim END, 2)
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
        END IF;
        IF v_lote_dest IS NOT NULL THEN
            UPDATE public.lotes l
               SET custo_total_aquisicao = greatest(coalesce(l.custo_total_aquisicao, 0) - v_custo_apl + v_custo_novo, 0),
                   custo_por_cabeca      = round(greatest(coalesce(l.custo_total_aquisicao, 0) - v_custo_apl + v_custo_novo, 0)
                                                 / nullif(l.quantidade_recebida, 0), 2)
             WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;
        END IF;

        -- PCT-25d: a nota de entrada gerada na compra acompanha o novo valor (mesma diferenca no bruto e no liquido)
        SELECT l.nota_entrada_id INTO v_nota_id FROM public.lotes_compra l WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id;
        v_dif_nota := v_val_novo - v_val_ant;
        IF v_nota_id IS NOT NULL AND v_dif_nota <> 0 THEN
            UPDATE public.notas_entrada n
               SET valor_total   = n.valor_total + v_dif_nota,
                   valor_liquido = n.valor_liquido + v_dif_nota,
                   observacoes   = btrim(coalesce(n.observacoes, '') || E' \n' || 'Valor acertado na chegada (' || to_char(v_chegada, 'DD/MM/YYYY') || '): de R$ '
                                         || to_char(v_val_ant, 'FM999999990.00') || ' para R$ ' || to_char(v_val_novo, 'FM999999990.00') || '.', E' \n')
             WHERE n.id = v_nota_id AND n.tenant_id = p_tenant_id;
        END IF;

        UPDATE public.lotes_compra
           SET valor_total              = v_val_novo,
               valor_original           = coalesce(valor_original, v_val_ant),
               funrural_retido          = v_ret_novo,
               lote_custo_aplicado      = CASE WHEN v_lote_dest IS NOT NULL THEN v_custo_novo ELSE lote_custo_aplicado END,
               acerto_chegada_em        = now(),
               acerto_chegada_diferenca = v_val_novo - v_val_ant
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    UPDATE public.lotes_compra
       SET status                = 'CONCLUIDO',
           data_chegada          = v_chegada,
           peso_chegada_kg       = coalesce(p_peso_chegada_kg, peso_chegada_kg),
           quebra_transporte_pct = coalesce(v_quebra_pct, quebra_transporte_pct),
           pasto_destino_id      = coalesce(p_pasto_id, pasto_destino_id),
           mortos_transporte     = CASE WHEN v_n_mortos > 0 THEN v_n_mortos ELSE mortos_transporte END
     WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'animais_liberados', v_liberados,
        'mantidos_em_quarentena', v_exige,
        'peso_chegada_kg', p_peso_chegada_kg,
        'quebra_transporte_pct', v_quebra_pct,
        'pesagens', v_n_pes,
        'mortos', v_n_mortos,
        'no_pasto', v_no_pasto,
        'valor_anterior', v_val_ant,
        'valor_final', CASE WHEN v_recalc THEN v_val_novo ELSE v_val_ant END,
        'valor_recalculado', v_recalc
    );
END;
$function$;
REVOKE ALL ON FUNCTION public.rpc_concluir_compra_animais(uuid, uuid, date, numeric, uuid, uuid[], numeric, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_concluir_compra_animais(uuid, uuid, date, numeric, uuid, uuid[], numeric, text, text) TO authenticated, service_role;
