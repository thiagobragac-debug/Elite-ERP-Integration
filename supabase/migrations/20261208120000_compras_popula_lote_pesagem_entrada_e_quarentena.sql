-- =============================================================================
-- Compra de animais: sexo obrigatório, lote destino populado, pesagem de entrada,
-- quebra de transporte na chegada e liberação automática da quarentena (2026-12-08)
--
-- Achados da revisão ao vivo da tela Compras & Entrada:
--   (1) "Lote Fechado" gravava animais com sexo NULL (o romaneio mostrava "F").
--   (2) A compra não populava o lote destino (custo, peso de entrada, quantidade, NF...).
--   (5) A compra não criava pesagem de entrada: o GMD ficava sem base.
--   (6) A chegada não registrava peso nem quebra de transporte.
--   (8) Animais de compra com exige_quarentena=true nunca saíam de QUARENTENA.
--
-- O que esta migração faz (tudo idempotente):
--   * lotes_compra ganha: peso_chegada_kg, quebra_transporte_pct (chegada) e
--     lote_destino_id / lote_custo_aplicado / lote_qtd_aplicada / lote_peso_aplicado_kg
--     (o que a compra somou no lote destino, para o cancelamento/exclusão desfazer).
--   * fn_animais_vagas(tenant): vagas restantes do plano (o trigger do plano conta
--     linha a linha e não vê as linhas da própria instrução; a pré-checagem fecha a brecha).
--   * rpc_registrar_compra_animais (mesma assinatura, continua SECURITY DEFINER):
--       - exige sexo M/F em todos os animais;
--       - valida peso individual (5 a 1500 kg, a mesma faixa do CHECK de pesagens);
--       - lote destino: único para todos os animais, do tenant, ATIVO/PENDENTE;
--       - pré-checa o limite de animais do plano;
--       - cria UMA pesagem por animal ("Pesagem de entrada — compra") na data da
--         pesagem da compra (data_pesagem, senão data_compra);
--       - grava animais.created_at na data da compra e exige pesagem >= data da compra:
--         compatível com a trigger fn_valida_data_pesagem (20261208110000), que toma a
--         data_compra como entrada do animal, e dá ao GMD uma base correta
--         (peso_inicial na data da compra);
--       - soma no lote destino: custo_total_aquisicao, quantidade_recebida,
--         custo_por_cabeca, peso_entrada (média ponderada), e preenche data_inicio,
--         finalidade, nf_numero e fornecedor quando vazios (acrescenta se já houver).
--   * rpc_concluir_compra_animais ganha p_peso_chegada_kg (opcional, total do lote):
--       - calcula a quebra de transporte (%) contra o peso da compra e grava em lotes_compra;
--       - cria pesagem de chegada por animal (peso rateado; o trigger atualiza peso_atual);
--       - a data de chegada informada passa a prevalecer sobre a "previsão" antiga.
--     A assinatura antiga (3 args) é removida para não gerar ambiguidade no PostgREST.
--   * fn_compra_desfazer_efeitos (DEFINER, sem EXECUTE para authenticated) passa a
--     também apagar (soft-delete) as pesagens dos animais da compra e a desfazer o que a
--     compra somou no lote destino.
--   * liberar_quarentena_vencida(tenant): QUARENTENA -> ATIVO quando
--     data_chegada + dias_quarentena <= hoje (compra concluída, sem evento sanitário de
--     quarentena em aberto). Sem permissão de escrita: devolve 0, sem erro.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

-- ─── 1. Colunas novas em lotes_compra ──────────────────────────────────────────
ALTER TABLE public.lotes_compra
    ADD COLUMN IF NOT EXISTS peso_chegada_kg       numeric,
    ADD COLUMN IF NOT EXISTS quebra_transporte_pct numeric,
    ADD COLUMN IF NOT EXISTS lote_destino_id       uuid REFERENCES public.lotes(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS lote_custo_aplicado   numeric,
    ADD COLUMN IF NOT EXISTS lote_qtd_aplicada     integer,
    ADD COLUMN IF NOT EXISTS lote_peso_aplicado_kg numeric;

COMMENT ON COLUMN public.lotes_compra.peso_chegada_kg IS
    'Peso total do lote na chegada à fazenda (kg). Opcional; base da quebra de transporte.';
COMMENT ON COLUMN public.lotes_compra.quebra_transporte_pct IS
    'Quebra de transporte em % = (peso da compra - peso na chegada) / peso da compra. Negativo = ganho.';
COMMENT ON COLUMN public.lotes_compra.lote_destino_id IS
    'Lote (tabela lotes) que recebeu os animais desta compra.';

-- ─── 2. Vagas restantes do plano ───────────────────────────────────────────────
-- Devolve {"ilimitado": true} ou {"limite": n, "usados": n, "vagas": n}.
CREATE OR REPLACE FUNCTION public.fn_animais_vagas(p_tenant_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_plano  text;
    v_limit  int;
    v_count  int;
BEGIN
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT t.plano INTO v_plano FROM public.tenants t WHERE t.id = p_tenant_id;
    IF v_plano IS NULL THEN
        RETURN jsonb_build_object('ilimitado', true);
    END IF;

    BEGIN
        SELECT sp.animals_limit INTO v_limit FROM public.saas_plans sp WHERE sp.name = v_plano LIMIT 1;
    EXCEPTION WHEN undefined_table OR undefined_column THEN
        v_limit := NULL;
    END;
    v_limit := coalesce(v_limit, 999999);
    IF v_limit <= 0 THEN
        RETURN jsonb_build_object('ilimitado', true);
    END IF;

    SELECT count(a.id) INTO v_count
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL;

    RETURN jsonb_build_object('limite', v_limit, 'usados', v_count, 'vagas', greatest(v_limit - v_count, 0));
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_animais_vagas(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_animais_vagas(uuid) TO authenticated, service_role;

-- ─── 3. Registrar compra ───────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.rpc_registrar_compra_animais(
    p_tenant_id uuid,
    p_lote      jsonb,
    p_animais   jsonb,
    p_nota      jsonb DEFAULT NULL::jsonb,
    p_contas    jsonb DEFAULT '[]'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_lote_id     uuid;
    v_nota_id     uuid := NULL;
    v_qtd         int;
    v_nf          text;
    v_forn        uuid;
    v_n_animais   int;
    v_n_contas    int := 0;
    v_n_pes       int := 0;
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data_compra date;
    v_data_pes    date;
    v_data_ent    date;
    v_created     timestamptz;
    v_n_sem_lote  int;
    v_n_lotes     int;
    v_lote_dest   uuid := NULL;
    v_lt          public.lotes%ROWTYPE;
    v_vagas       jsonb;
    v_custo       numeric;
    v_forn_nome   text;
    v_n_exist     int;
    v_qtd_antes   int;
    v_kg_antes    numeric;
    v_n_peso      int;
    v_kg_novo     numeric;
    v_qtd_rec     int;
    v_custo_tot   numeric;
    v_nf_lote     text;
    v_forn_lote   text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_lote IS NULL OR jsonb_typeof(p_lote) <> 'object' THEN
        RAISE EXCEPTION 'Dados da compra ausentes.';
    END IF;
    IF p_animais IS NULL OR jsonb_typeof(p_animais) <> 'array' OR jsonb_array_length(p_animais) = 0 THEN
        RAISE EXCEPTION 'Informe os animais da compra.';
    END IF;
    IF p_contas IS NULL THEN
        p_contas := '[]'::jsonb;
    END IF;
    IF jsonb_typeof(p_contas) <> 'array' THEN
        RAISE EXCEPTION 'Contas a pagar em formato inválido.';
    END IF;

    v_lote_id     := coalesce(nullif(p_lote->>'id', '')::uuid, gen_random_uuid());
    v_qtd         := (p_lote->>'quantidade_cabecas')::int;
    v_nf          := nullif(btrim(p_lote->>'nota_fiscal'), '');
    v_forn        := nullif(p_lote->>'fornecedor_id', '')::uuid;
    v_data_compra := nullif(p_lote->>'data_compra', '')::date;
    v_data_pes    := nullif(p_lote->>'data_pesagem', '')::date;

    IF v_qtd IS NULL OR v_qtd < 1 THEN
        RAISE EXCEPTION 'Quantidade de cabeças inválida.';
    END IF;
    IF jsonb_array_length(p_animais) <> v_qtd THEN
        RAISE EXCEPTION 'A compra informa % cabeças, mas % animais foram enviados.', v_qtd, jsonb_array_length(p_animais);
    END IF;
    IF v_data_compra IS NULL THEN
        RAISE EXCEPTION 'Informe a data da compra.';
    END IF;
    IF v_data_compra > v_hoje THEN
        RAISE EXCEPTION 'A data da compra não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_pes IS NOT NULL AND v_data_pes > v_hoje THEN
        RAISE EXCEPTION 'A data da pesagem não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;

    -- Data da pesagem de entrada = data da pesagem da compra (senão a data da compra).
    -- A trigger fn_valida_data_pesagem (20261208110000) toma como ENTRADA do animal a
    -- data_compra do lote de compra: a pesagem não pode ser anterior a ela.
    -- animais.created_at também é a data da compra (a entrada nunca fica depois da pesagem).
    v_data_ent := coalesce(v_data_pes, v_data_compra);
    IF v_data_ent < v_data_compra THEN
        RAISE EXCEPTION 'A data da pesagem (%) não pode ser anterior à data da compra (%).',
            to_char(v_data_ent, 'DD/MM/YYYY'), to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    v_created  := (v_data_compra::timestamp AT TIME ZONE 'America/Sao_Paulo');

    -- Sexo obrigatório (antes: lote fechado gravava NULL)
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(sexo text)
                WHERE a.sexo IS NULL OR upper(btrim(a.sexo)) NOT IN ('M', 'F')) THEN
        RAISE EXCEPTION 'Informe o sexo (macho ou fêmea) de todos os animais da compra.' USING ERRCODE = 'P0001';
    END IF;

    -- Peso individual na mesma faixa do CHECK de pesagens
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(peso_inicial numeric)
                WHERE a.peso_inicial IS NOT NULL AND (a.peso_inicial < 5 OR a.peso_inicial > 1500)) THEN
        RAISE EXCEPTION 'Peso individual fora da faixa aceita (5 a 1500 kg).' USING ERRCODE = 'P0001';
    END IF;

    -- Lote destino: um só para todos os animais; do tenant; ATIVO/PENDENTE
    SELECT count(*) FILTER (WHERE a.lote_id IS NULL),
           count(DISTINCT a.lote_id),
           (array_agg(DISTINCT a.lote_id) FILTER (WHERE a.lote_id IS NOT NULL))[1]
      INTO v_n_sem_lote, v_n_lotes, v_lote_dest
      FROM jsonb_to_recordset(p_animais) AS a(lote_id uuid);
    IF v_n_lotes > 1 OR (v_n_lotes = 1 AND v_n_sem_lote > 0) THEN
        RAISE EXCEPTION 'Todos os animais da compra devem ir para o mesmo lote de destino.' USING ERRCODE = 'P0001';
    END IF;
    IF v_lote_dest IS NOT NULL THEN
        SELECT l.* INTO v_lt
          FROM public.lotes l
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
         FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Lote de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF upper(coalesce(v_lt.status, 'ATIVO')) NOT IN ('ATIVO', 'PENDENTE') THEN
            RAISE EXCEPTION 'O lote de destino está % e não recebe animais. Escolha um lote Ativo ou Pendente.',
                upper(v_lt.status) USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Limite do plano (o trigger só conta linha a linha; aqui conferimos a compra inteira)
    v_vagas := public.fn_animais_vagas(p_tenant_id);
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_qtd THEN
        RAISE EXCEPTION 'Limite de % animais do plano seria ultrapassado: restam % vaga(s) e a compra tem % cabeças.',
            v_vagas->>'limite', v_vagas->>'vagas', v_qtd USING ERRCODE = 'P0001';
    END IF;

    -- NF duplicada para o mesmo fornecedor (corrida entre dois cliques/usuários)
    IF v_nf IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM public.lotes_compra l
                    WHERE l.tenant_id = p_tenant_id AND l.fornecedor_id IS NOT DISTINCT FROM v_forn
                      AND l.nota_fiscal = v_nf) THEN
            RAISE EXCEPTION 'Já existe uma compra com a NF % para este fornecedor.', v_nf USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Nota de entrada (opcional)
    IF p_nota IS NOT NULL AND jsonb_typeof(p_nota) = 'object' THEN
        IF EXISTS (SELECT 1 FROM public.notas_entrada n
                    WHERE n.tenant_id = p_tenant_id
                      AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_nota->>'fornecedor_id', '')::uuid
                      AND n.numero_nota = p_nota->>'numero_nota') THEN
            RAISE EXCEPTION 'A NF % deste fornecedor já foi lançada em Notas de Entrada.', p_nota->>'numero_nota'
                USING ERRCODE = 'P0001';
        END IF;
        INSERT INTO public.notas_entrada
            (tenant_id, fazenda_id, fornecedor_id, numero_nota, data_emissao, data_entrada,
             valor_liquido, valor_total, observacoes)
        SELECT p_tenant_id, r.fazenda_id, r.fornecedor_id, r.numero_nota, r.data_emissao,
               coalesce(r.data_entrada, r.data_emissao), r.valor_liquido, r.valor_total, r.observacoes
          FROM jsonb_to_record(p_nota) AS r(
                fazenda_id uuid, fornecedor_id uuid, numero_nota text, data_emissao date,
                data_entrada date, valor_liquido numeric, valor_total numeric, observacoes text)
        RETURNING id INTO v_nota_id;
    END IF;

    -- Lote de compra
    INSERT INTO public.lotes_compra
        (id, tenant_id, fazenda_id, fornecedor_id, data_compra, data_chegada, data_pesagem,
         nota_fiscal, gta_numero, gta_serie, gta_emissao, gta_validade, municipio_origem, uf_origem,
         nome_corretor, comissao_corretor, observacoes, quantidade_cabecas, valor_total,
         valor_desconto, peso_total_kg, peso_medio_kg, preco_arroba, total_arrobas,
         fazenda_destino_id, raca_predominante, categoria_predominante, finalidade,
         transportadora, motorista, placa_veiculo, valor_frete, frete_por_conta,
         exige_quarentena, dias_quarentena, status, integracao_financeira, forma_pagamento,
         valor_entrada, num_parcelas, intervalo_parcelas_dias, data_primeiro_vencimento,
         nota_entrada_id)
    SELECT v_lote_id, p_tenant_id, r.fazenda_id, r.fornecedor_id, r.data_compra, r.data_chegada, r.data_pesagem,
           v_nf, r.gta_numero, r.gta_serie, r.gta_emissao, r.gta_validade, r.municipio_origem, r.uf_origem,
           r.nome_corretor, coalesce(r.comissao_corretor, 0), r.observacoes, v_qtd, coalesce(r.valor_total, 0),
           coalesce(r.valor_desconto, 0), r.peso_total_kg, r.peso_medio_kg, r.preco_arroba, r.total_arrobas,
           r.fazenda_destino_id, r.raca_predominante, r.categoria_predominante, r.finalidade,
           r.transportadora, r.motorista, r.placa_veiculo, r.valor_frete, coalesce(r.frete_por_conta, 'CIF'),
           coalesce(r.exige_quarentena, false), coalesce(r.dias_quarentena, 14), coalesce(r.status, 'PENDENTE'),
           coalesce(r.integracao_financeira, 'new'), coalesce(r.forma_pagamento, 'prazo'),
           r.valor_entrada, coalesce(r.num_parcelas, 1), coalesce(r.intervalo_parcelas_dias, 30),
           r.data_primeiro_vencimento, v_nota_id
      FROM jsonb_to_record(p_lote) AS r(
            fazenda_id uuid, fornecedor_id uuid, data_compra date, data_chegada date, data_pesagem date,
            gta_numero text, gta_serie text, gta_emissao date, gta_validade date, municipio_origem text,
            uf_origem text, nome_corretor text, comissao_corretor numeric, observacoes text,
            valor_total numeric, valor_desconto numeric, peso_total_kg numeric, peso_medio_kg numeric,
            preco_arroba numeric, total_arrobas numeric, fazenda_destino_id uuid, raca_predominante text,
            categoria_predominante text, finalidade text, transportadora text, motorista text,
            placa_veiculo text, valor_frete numeric, frete_por_conta text, exige_quarentena boolean,
            dias_quarentena int, status text, integracao_financeira text, forma_pagamento text,
            valor_entrada numeric, num_parcelas int, intervalo_parcelas_dias int,
            data_primeiro_vencimento date);

    -- Animais (brinco repetido no rebanho estoura o índice único e desfaz tudo)
    INSERT INTO public.animais
        (tenant_id, lote_compra_id, fazenda_id, lote_id, raca, categoria, finalidade, valor_compra,
         origem, status, brinco, brinco_eletronico, sexo, peso_inicial, peso_atual, created_at)
    SELECT p_tenant_id, v_lote_id, a.fazenda_id, a.lote_id, a.raca, a.categoria, a.finalidade, a.valor_compra,
           coalesce(a.origem, 'COMPRA'), coalesce(a.status, 'ATIVO'), btrim(a.brinco), a.brinco_eletronico,
           upper(btrim(a.sexo)), a.peso_inicial, a.peso_atual, v_created
      FROM jsonb_to_recordset(p_animais) AS a(
            brinco text, brinco_eletronico text, sexo text, peso_inicial numeric, peso_atual numeric,
            fazenda_id uuid, lote_id uuid, raca text, categoria text, finalidade text,
            valor_compra numeric, status text, origem text);
    GET DIAGNOSTICS v_n_animais = ROW_COUNT;

    -- Pesagem de entrada: uma por animal com peso (dá base ao GMD). Instrução separada da
    -- dos animais para os triggers de pesagens enxergarem as linhas já gravadas.
    INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
    SELECT p_tenant_id, an.fazenda_id, an.id, an.peso_inicial, v_data_ent, 'Pesagem de entrada — compra'
      FROM public.animais an
     WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id
       AND an.deleted_at IS NULL AND an.peso_inicial IS NOT NULL AND an.peso_inicial > 0;
    GET DIAGNOSTICS v_n_pes = ROW_COUNT;

    -- Lote destino: soma custo, quantidade e peso de entrada
    IF v_lote_dest IS NOT NULL THEN
        SELECT greatest(0, coalesce(c.valor_total, 0) - coalesce(c.valor_desconto, 0))
               + CASE WHEN c.frete_por_conta = 'FOB' THEN coalesce(c.valor_frete, 0) ELSE 0 END
               + coalesce(c.comissao_corretor, 0)
          INTO v_custo
          FROM public.lotes_compra c WHERE c.id = v_lote_id;

        SELECT count(*) INTO v_n_exist
          FROM public.animais an
         WHERE an.lote_id = v_lote_dest AND an.tenant_id = p_tenant_id AND an.deleted_at IS NULL
           AND an.lote_compra_id IS DISTINCT FROM v_lote_id
           AND upper(coalesce(an.status, '')) NOT IN
               ('ABATIDO','MORTO','VENDIDO','EXCLUIDO','TRANSFERIDO','DESCARTADO','EXTRAVIADO');

        SELECT count(*) FILTER (WHERE an.peso_inicial > 0),
               coalesce(sum(an.peso_inicial) FILTER (WHERE an.peso_inicial > 0), 0)
          INTO v_n_peso, v_kg_novo
          FROM public.animais an
         WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id AND an.deleted_at IS NULL;

        v_qtd_antes := greatest(coalesce(v_lt.quantidade_recebida, 0), v_n_exist);
        v_kg_antes  := coalesce(v_lt.peso_entrada, 0) * v_qtd_antes;
        v_qtd_rec   := coalesce(v_lt.quantidade_recebida, 0) + v_n_animais;
        v_custo_tot := coalesce(v_lt.custo_total_aquisicao, 0) + coalesce(v_custo, 0);

        SELECT p.nome INTO v_forn_nome FROM public.parceiros p WHERE p.id = v_forn;
        v_nf_lote   := v_nf;
        v_forn_lote := v_forn_nome;

        UPDATE public.lotes l
           SET custo_total_aquisicao = v_custo_tot,
               quantidade_recebida   = v_qtd_rec,
               custo_por_cabeca      = round(v_custo_tot / nullif(v_qtd_rec, 0), 2),
               peso_entrada          = CASE
                                         WHEN v_n_peso > 0 AND (v_qtd_antes + v_n_peso) > 0
                                           THEN round((v_kg_antes + v_kg_novo) / (v_qtd_antes + v_n_peso), 2)
                                         ELSE l.peso_entrada
                                       END,
               data_inicio           = coalesce(l.data_inicio,
                                                nullif(p_lote->>'data_chegada', '')::date, v_data_compra),
               finalidade            = CASE WHEN nullif(btrim(l.finalidade), '') IS NULL
                                            THEN nullif(btrim(p_lote->>'finalidade'), '')
                                            ELSE l.finalidade END,
               nf_numero             = CASE
                                         WHEN v_nf_lote IS NULL THEN l.nf_numero
                                         WHEN nullif(btrim(l.nf_numero), '') IS NULL THEN v_nf_lote
                                         WHEN position(v_nf_lote IN l.nf_numero) > 0 THEN l.nf_numero
                                         ELSE l.nf_numero || ', ' || v_nf_lote
                                       END,
               fornecedor            = CASE
                                         WHEN v_forn_lote IS NULL THEN l.fornecedor
                                         WHEN nullif(btrim(l.fornecedor), '') IS NULL THEN v_forn_lote
                                         WHEN position(v_forn_lote IN l.fornecedor) > 0 THEN l.fornecedor
                                         ELSE l.fornecedor || ' / ' || v_forn_lote
                                       END
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;

        UPDATE public.lotes_compra
           SET lote_destino_id       = v_lote_dest,
               lote_custo_aplicado   = coalesce(v_custo, 0),
               lote_qtd_aplicada     = v_n_animais,
               lote_peso_aplicado_kg = v_kg_novo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- Contas a pagar (parcelas do vendedor + frete FOB), já vinculadas à compra
    IF jsonb_array_length(p_contas) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric, data_vencimento date)
                    WHERE c.valor_total IS NULL OR c.valor_total <= 0 OR c.data_vencimento IS NULL) THEN
            RAISE EXCEPTION 'Conta a pagar com valor ou vencimento inválido.';
        END IF;
        INSERT INTO public.contas_pagar
            (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id)
        SELECT p_tenant_id, c.fazenda_id, c.fornecedor_id, c.descricao, c.valor_total, c.data_vencimento,
               'PENDENTE', v_lote_id
          FROM jsonb_to_recordset(p_contas) AS c(
                fazenda_id uuid, fornecedor_id uuid, descricao text, valor_total numeric, data_vencimento date);
        GET DIAGNOSTICS v_n_contas = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object(
        'lote_id', v_lote_id,
        'nota_entrada_id', v_nota_id,
        'animais', v_n_animais,
        'pesagens', v_n_pes,
        'contas', v_n_contas,
        'lote_destino_atualizado', v_lote_dest IS NOT NULL
    );
END;
$function$;

-- ─── 4. Concluir compra (chegada) com peso e quebra de transporte ──────────────
DROP FUNCTION IF EXISTS public.rpc_concluir_compra_animais(uuid, uuid, date);

CREATE OR REPLACE FUNCTION public.rpc_concluir_compra_animais(
    p_tenant_id       uuid,
    p_lote_id         uuid,
    p_data_chegada    date    DEFAULT NULL,
    p_peso_chegada_kg numeric DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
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
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar a chegada de compras.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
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

    -- A data informada na chegada prevalece sobre a "previsão" gravada na compra.
    v_chegada := coalesce(p_data_chegada, v_prev, v_hoje);
    IF v_chegada > v_hoje THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_compra IS NOT NULL AND v_chegada < v_data_compra THEN
        RAISE EXCEPTION 'A chegada não pode ser anterior à data da compra (%).',
            to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

    -- Peso de chegada (opcional): quebra de transporte + pesagem de chegada por animal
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

            -- Base da quebra: peso da balança da compra; sem ele, soma dos pesos de entrada.
            IF coalesce(v_peso_compra, 0) > 0 THEN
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
        END IF;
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

    UPDATE public.lotes_compra
       SET status                = 'CONCLUIDO',
           data_chegada          = v_chegada,
           peso_chegada_kg       = coalesce(p_peso_chegada_kg, peso_chegada_kg),
           quebra_transporte_pct = coalesce(v_quebra_pct, quebra_transporte_pct)
     WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'animais_liberados', v_liberados,
        'mantidos_em_quarentena', v_exige,
        'peso_chegada_kg', p_peso_chegada_kg,
        'quebra_transporte_pct', v_quebra_pct,
        'pesagens', v_n_pes
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_concluir_compra_animais(uuid, uuid, date, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_concluir_compra_animais(uuid, uuid, date, numeric) TO authenticated, service_role;

-- ─── 5. Cancelar/excluir compra: desfaz pesagens e o que foi somado no lote ────
-- Continua SECURITY DEFINER e sem EXECUTE para authenticated (só as RPCs a chamam).
CREATE OR REPLACE FUNCTION public.fn_compra_desfazer_efeitos(p_tenant_id uuid, p_lote_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_prefixo   text := 'Compra de animais #' || upper(left(p_lote_id::text, 8));
    v_fora      int;
    v_pagas     int;
    v_contas    int;
    v_animais   int;
    v_pesagens  int := 0;
    v_ldest     uuid;
    v_lcusto    numeric;
    v_lqtd      int;
    v_lpeso     numeric;
BEGIN
    SELECT count(*) INTO v_fora
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id
       AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL
       AND upper(coalesce(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA');
    IF v_fora > 0 THEN
        RAISE EXCEPTION '% animal(is) desta compra já foram vendidos, abatidos, movimentados ou baixados. Não é possível desfazer a compra.', v_fora
            USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_pagas
      FROM public.contas_pagar c
     WHERE c.tenant_id = p_tenant_id
       AND (c.compra_id = p_lote_id OR (c.compra_id IS NULL AND c.descricao LIKE v_prefixo || '%'))
       AND upper(coalesce(c.status, '')) = 'PAGO';
    IF v_pagas > 0 THEN
        RAISE EXCEPTION 'Existem parcelas desta compra já pagas. Estorne o pagamento no Financeiro primeiro.'
            USING ERRCODE = 'P0001';
    END IF;

    DELETE FROM public.contas_pagar c
     WHERE c.tenant_id = p_tenant_id
       AND (c.compra_id = p_lote_id OR (c.compra_id IS NULL AND c.descricao LIKE v_prefixo || '%'));
    GET DIAGNOSTICS v_contas = ROW_COUNT;

    -- Pesagens de entrada/chegada geradas pela compra (e qualquer outra dos animais da compra)
    UPDATE public.pesagens p
       SET deleted_at = now()
     WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
       AND p.animal_id IN (SELECT a.id FROM public.animais a
                            WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id);
    GET DIAGNOSTICS v_pesagens = ROW_COUNT;

    UPDATE public.animais a
       SET deleted_at = now(), status = 'EXCLUIDO'
     WHERE a.tenant_id = p_tenant_id
       AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL;
    GET DIAGNOSTICS v_animais = ROW_COUNT;

    -- Desfaz o que a compra somou no lote destino
    SELECT c.lote_destino_id, c.lote_custo_aplicado, c.lote_qtd_aplicada, c.lote_peso_aplicado_kg
      INTO v_ldest, v_lcusto, v_lqtd, v_lpeso
      FROM public.lotes_compra c
     WHERE c.id = p_lote_id AND c.tenant_id = p_tenant_id;

    IF v_ldest IS NOT NULL AND coalesce(v_lqtd, 0) > 0 THEN
        UPDATE public.lotes l
           SET custo_total_aquisicao = CASE WHEN l.custo_total_aquisicao IS NULL THEN NULL
                                            ELSE greatest(l.custo_total_aquisicao - coalesce(v_lcusto, 0), 0) END,
               custo_por_cabeca      = CASE WHEN l.custo_total_aquisicao IS NOT NULL
                                             AND coalesce(l.quantidade_recebida, 0) - v_lqtd > 0
                                            THEN round(greatest(l.custo_total_aquisicao - coalesce(v_lcusto, 0), 0)
                                                       / (l.quantidade_recebida - v_lqtd), 2)
                                            ELSE NULL END,
               peso_entrada          = CASE WHEN coalesce(l.quantidade_recebida, 0) - v_lqtd > 0
                                             AND coalesce(l.peso_entrada, 0) > 0 AND coalesce(v_lpeso, 0) > 0
                                            THEN round(greatest(l.peso_entrada * l.quantidade_recebida - v_lpeso, 0)
                                                       / (l.quantidade_recebida - v_lqtd), 2)
                                            WHEN coalesce(l.quantidade_recebida, 0) - v_lqtd <= 0 THEN 0
                                            ELSE l.peso_entrada END,
               quantidade_recebida   = greatest(coalesce(l.quantidade_recebida, 0) - v_lqtd, 0)
         WHERE l.id = v_ldest AND l.tenant_id = p_tenant_id;

        UPDATE public.lotes_compra
           SET lote_custo_aplicado = NULL, lote_qtd_aplicada = NULL, lote_peso_aplicado_kg = NULL
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    RETURN jsonb_build_object(
        'contas_removidas', v_contas,
        'animais_removidos', v_animais,
        'pesagens_removidas', v_pesagens
    );
END;
$function$;

-- ─── 6. Liberação automática da quarentena vencida ─────────────────────────────
CREATE OR REPLACE FUNCTION public.liberar_quarentena_vencida(p_tenant_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n    int  := 0;
BEGIN
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    -- Chamada ao abrir as telas: quem só lê não recebe erro, apenas não libera nada.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RETURN jsonb_build_object('liberados', 0, 'sem_permissao', true);
    END IF;

    UPDATE public.animais a
       SET status = 'ATIVO'
      FROM public.lotes_compra c
     WHERE a.tenant_id = p_tenant_id
       AND c.tenant_id = p_tenant_id
       AND a.lote_compra_id = c.id
       AND a.deleted_at IS NULL
       AND a.status = 'QUARENTENA'
       AND upper(coalesce(c.status, '')) IN ('CONCLUIDO', 'CONCLUÍDO')
       AND coalesce(c.exige_quarentena, false)
       AND c.data_chegada IS NOT NULL
       AND c.data_chegada + coalesce(c.dias_quarentena, 14) <= v_hoje
       -- outro bloqueio: evento sanitário de quarentena ainda em aberto para o animal
       AND NOT EXISTS (
            SELECT 1 FROM public.sanidade s
             WHERE s.animal_id = a.id AND s.deleted_at IS NULL
               AND upper(coalesce(s.tipo, '')) LIKE 'QUARENTENA%'
               AND upper(coalesce(s.status, '')) NOT IN ('REALIZADO', 'CANCELADO', 'CONCLUIDO'));
    GET DIAGNOSTICS v_n = ROW_COUNT;

    RETURN jsonb_build_object('liberados', v_n);
END;
$function$;

REVOKE ALL ON FUNCTION public.liberar_quarentena_vencida(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.liberar_quarentena_vencida(uuid) TO authenticated, service_role;
