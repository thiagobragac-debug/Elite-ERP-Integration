-- PCT-18 (CPA-02 + CPA-01 base): acerto da compra pelo peso de chegada e morte no transporte por conta do vendedor.
-- Ensaio: BEGIN/ROLLBACK com supabase/tests/cenario_pct18_compra_acerto_chegada.sql. Partiu da definição VIVA das duas funções
-- (pg_get_functiondef em 15/12/2026; rpc_registrar_compra_animais já traz a retenção de Funrural da 20270309100000).
-- Recria: rpc_registrar_compra_animais (grava a negociação) e rpc_concluir_compra_animais (ganha p_valor_final e recalcula valor/parcelas).

ALTER TABLE public.lotes_compra
  ADD COLUMN IF NOT EXISTS forma_negociacao text,
  ADD COLUMN IF NOT EXISTS preco_negociado numeric,
  ADD COLUMN IF NOT EXISTS base_peso text NOT NULL DEFAULT 'ORIGEM',
  ADD COLUMN IF NOT EXISTS quebra_combinada_pct numeric,
  ADD COLUMN IF NOT EXISTS morte_por_conta text NOT NULL DEFAULT 'COMPRADOR',
  ADD COLUMN IF NOT EXISTS valor_original numeric,
  ADD COLUMN IF NOT EXISTS acerto_chegada_em timestamptz,
  ADD COLUMN IF NOT EXISTS acerto_chegada_diferenca numeric;
ALTER TABLE public.lotes_compra DROP CONSTRAINT IF EXISTS lotes_compra_base_peso_chk;
ALTER TABLE public.lotes_compra ADD CONSTRAINT lotes_compra_base_peso_chk CHECK (base_peso IN ('ORIGEM','DESTINO','ORIGEM_COM_QUEBRA'));
ALTER TABLE public.lotes_compra DROP CONSTRAINT IF EXISTS lotes_compra_morte_por_conta_chk;
ALTER TABLE public.lotes_compra ADD CONSTRAINT lotes_compra_morte_por_conta_chk CHECK (morte_por_conta IN ('COMPRADOR','VENDEDOR'));
COMMENT ON COLUMN public.lotes_compra.valor_original IS 'Valor do lote combinado no registro (antes do acerto pelo peso de chegada).';

DROP FUNCTION IF EXISTS public.rpc_concluir_compra_animais(uuid, uuid, date, numeric, uuid, uuid[]);

CREATE OR REPLACE FUNCTION public.rpc_registrar_compra_animais(p_tenant_id uuid, p_lote jsonb, p_animais jsonb, p_nota jsonb DEFAULT NULL::jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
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
    -- PCT-25c (COM-18 item 5): retenção configurável de Funrural/SENAR
    v_cfg         record;
    v_pf          record;
    v_ret_aplica  boolean := false;
    v_ret_base    numeric := 0;
    v_ret_inss    numeric := 0;
    v_ret_senar   numeric := 0;
    v_ret_total   numeric := 0;
    v_ret_motivo  text;
    v_vend_total  numeric := 0;
    v_vend_ult    bigint;
    v_novas       jsonb := '[]'::jsonb;
    v_elem        jsonb;
    v_ord         bigint;
    v_novo        numeric;
    v_acum        numeric := 0;
    v_venc_ret    date;
    v_fazenda_ret uuid;
    -- PCT-18 (CPA-02): como o preço foi fechado e de que peso
    v_forma       text;
    v_base_peso   text;
    v_quebra_comb numeric;
    v_morte_conta text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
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

    -- PCT-18 (CPA-02): forma de negociação, base do peso e quem arca com a morte no transporte.
    v_forma       := upper(coalesce(nullif(btrim(p_lote->>'forma_negociacao'), ''), 'TOTAL'));
    v_base_peso   := upper(coalesce(nullif(btrim(p_lote->>'base_peso'), ''), 'ORIGEM'));
    v_morte_conta := upper(coalesce(nullif(btrim(p_lote->>'morte_por_conta'), ''), 'COMPRADOR'));
    v_quebra_comb := nullif(p_lote->>'quebra_combinada_pct', '')::numeric;
    IF v_forma NOT IN ('ARROBA', 'KG', 'CABECA', 'TOTAL') THEN
        RAISE EXCEPTION 'Forma de negociação inválida.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso NOT IN ('ORIGEM', 'DESTINO', 'ORIGEM_COM_QUEBRA') THEN
        RAISE EXCEPTION 'Base do peso inválida (origem, destino ou origem com quebra).' USING ERRCODE = 'P0001';
    END IF;
    IF v_morte_conta NOT IN ('COMPRADOR', 'VENDEDOR') THEN
        RAISE EXCEPTION 'Informe se a morte no transporte é por conta do comprador ou do vendedor.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso <> 'ORIGEM' AND v_forma NOT IN ('ARROBA', 'KG') THEN
        RAISE EXCEPTION 'Acertar pelo peso de chegada ou com quebra combinada só vale para negociação por @ ou por kg.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso = 'ORIGEM_COM_QUEBRA' THEN
        IF v_quebra_comb IS NULL OR v_quebra_comb <= 0 OR v_quebra_comb > 15 THEN
            RAISE EXCEPTION 'Informe a quebra combinada (maior que 0 e até 15%%).' USING ERRCODE = 'P0001';
        END IF;
        IF coalesce(nullif(p_lote->>'peso_total_kg', '')::numeric, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de origem para acertar com quebra combinada.' USING ERRCODE = 'P0001';
        END IF;
    ELSE
        v_quebra_comb := NULL;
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
         nota_entrada_id, forma_negociacao, preco_negociado, base_peso, quebra_combinada_pct,
         morte_por_conta, valor_original)
    SELECT v_lote_id, p_tenant_id, r.fazenda_id, r.fornecedor_id, r.data_compra, r.data_chegada, r.data_pesagem,
           v_nf, r.gta_numero, r.gta_serie, r.gta_emissao, r.gta_validade, r.municipio_origem, r.uf_origem,
           r.nome_corretor, coalesce(r.comissao_corretor, 0), r.observacoes, v_qtd, coalesce(r.valor_total, 0),
           coalesce(r.valor_desconto, 0), r.peso_total_kg, r.peso_medio_kg, r.preco_arroba, r.total_arrobas,
           r.fazenda_destino_id, r.raca_predominante, r.categoria_predominante, r.finalidade,
           r.transportadora, r.motorista, r.placa_veiculo, r.valor_frete, coalesce(r.frete_por_conta, 'CIF'),
           coalesce(r.exige_quarentena, false), coalesce(r.dias_quarentena, 14), coalesce(r.status, 'PENDENTE'),
           coalesce(r.integracao_financeira, 'new'), coalesce(r.forma_pagamento, 'prazo'),
           r.valor_entrada, coalesce(r.num_parcelas, 1), coalesce(r.intervalo_parcelas_dias, 30),
           r.data_primeiro_vencimento, v_nota_id,
           v_forma, r.preco_negociado, v_base_peso, v_quebra_comb, v_morte_conta, coalesce(r.valor_total, 0)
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
            data_primeiro_vencimento date, preco_negociado numeric);

    -- Animais (brinco repetido no rebanho estoura o índice único e desfaz tudo)
    INSERT INTO public.animais
        (tenant_id, lote_compra_id, fazenda_id, lote_id, raca, categoria, finalidade, valor_compra,
         origem, status, brinco, brinco_eletronico, sexo, peso_inicial, peso_atual, created_at,
         data_nascimento, data_nascimento_estimada)
    SELECT p_tenant_id, v_lote_id, a.fazenda_id, a.lote_id, a.raca, a.categoria, a.finalidade, a.valor_compra,
           coalesce(a.origem, 'COMPRA'), coalesce(a.status, 'ATIVO'), btrim(a.brinco), a.brinco_eletronico,
           upper(btrim(a.sexo)), a.peso_inicial, a.peso_atual, v_created,
           -- nascimento estimado pela idade média informada na compra (nunca depois da compra)
           CASE WHEN a.data_nascimento IS NOT NULL
                 AND a.data_nascimento <= coalesce(v_data_compra, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
                THEN a.data_nascimento END,
           coalesce(a.data_nascimento IS NOT NULL AND a.data_nascimento_estimada, false)
      FROM jsonb_to_recordset(p_animais) AS a(
            brinco text, brinco_eletronico text, sexo text, peso_inicial numeric, peso_atual numeric,
            fazenda_id uuid, lote_id uuid, raca text, categoria text, finalidade text,
            valor_compra numeric, status text, origem text,
            data_nascimento date, data_nascimento_estimada boolean);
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

    -- PCT-25c (COM-18 item 5): Funrural/SENAR retido do produtor rural PF. Só retém quando a empresa liga a opção em
    -- Configuração fiscal, é pessoa jurídica (adquirente sub-rogado) e o fornecedor é produtor rural PF que não
    -- foi marcado como "não retém". A base é o valor da compra menos o desconto (o que se deve ao vendedor).
    -- O usuário pode zerar a retenção desta compra informando o motivo. O servidor calcula; o valor enviado pela
    -- tela não é usado. A retenção sai das parcelas do vendedor e vira dois títulos a recolher.
    IF jsonb_array_length(p_contas) > 0 AND v_forn IS NOT NULL THEN
        SELECT c.funrural_animais_retem AS retem, c.funrural_animais_aliq_inss AS inss,
               c.funrural_animais_aliq_senar AS senar, c.funrural_animais_dia_venc AS dia, c.tipo_pessoa
          INTO v_cfg
          FROM public.tenant_config_fiscal c WHERE c.tenant_id = p_tenant_id;
        IF FOUND AND coalesce(v_cfg.retem, false) AND coalesce(v_cfg.tipo_pessoa, '') = 'PJ' THEN
            SELECT p.produtor_rural, p.tipo_pessoa, p.funrural_retem INTO v_pf
              FROM public.parceiros p WHERE p.id = v_forn AND p.tenant_id = p_tenant_id;
            IF coalesce(v_pf.produtor_rural, false) AND coalesce(v_pf.tipo_pessoa, '') = 'PF'
               AND v_pf.funrural_retem IS DISTINCT FROM false THEN
                v_ret_aplica := true;
            END IF;
        END IF;
        IF v_ret_aplica AND coalesce((p_lote->>'funrural_zerar')::boolean, false) THEN
            v_ret_motivo := btrim(coalesce(p_lote->>'funrural_motivo', ''));
            IF length(v_ret_motivo) < 5 THEN
                RAISE EXCEPTION 'FUNRURAL_MOTIVO: informe o motivo (mínimo 5 letras) para não reter o Funrural nesta compra.' USING ERRCODE = 'P0001';
            END IF;
            v_ret_aplica := false;
        ELSE
            v_ret_motivo := NULL;
        END IF;
        IF v_ret_aplica THEN
            v_ret_base := greatest(coalesce(nullif(p_lote->>'valor_total', '')::numeric, 0)
                                   - coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0);
            v_ret_inss := round(v_ret_base * v_cfg.inss / 100, 2);
            v_ret_senar := round(v_ret_base * v_cfg.senar / 100, 2);
            v_ret_total := v_ret_inss + v_ret_senar;
            IF v_ret_total > 0 THEN
                SELECT coalesce(sum(c.valor_total), 0), max(t.o) INTO v_vend_total, v_vend_ult
                  FROM jsonb_array_elements(p_contas) WITH ORDINALITY AS t(e, o),
                       LATERAL jsonb_to_record(t.e) AS c(fornecedor_id uuid, valor_total numeric, parcela_num int)
                 WHERE c.fornecedor_id = v_forn AND c.parcela_num IS NOT NULL;
                IF v_vend_total <= v_ret_total THEN
                    RAISE EXCEPTION 'FUNRURAL_VALOR: a retenção (R$ %) não cabe nas parcelas do vendedor (R$ %). Zere a retenção desta compra informando o motivo.',
                        v_ret_total, v_vend_total USING ERRCODE = 'P0001';
                END IF;
                FOR v_elem, v_ord IN SELECT t.e, t.o FROM jsonb_array_elements(p_contas) WITH ORDINALITY AS t(e, o) LOOP
                    IF nullif(v_elem->>'fornecedor_id', '')::uuid IS NOT DISTINCT FROM v_forn
                       AND nullif(v_elem->>'parcela_num', '') IS NOT NULL THEN
                        IF v_ord = v_vend_ult THEN
                            v_novo := (v_vend_total - v_ret_total) - v_acum;
                        ELSE
                            v_novo := round((v_elem->>'valor_total')::numeric * (v_vend_total - v_ret_total) / v_vend_total, 2);
                            v_acum := v_acum + v_novo;
                        END IF;
                        IF v_novo <= 0 THEN
                            RAISE EXCEPTION 'FUNRURAL_VALOR: a retenção deixaria uma parcela do vendedor sem valor. Zere a retenção desta compra informando o motivo.' USING ERRCODE = 'P0001';
                        END IF;
                        v_elem := jsonb_set(v_elem, '{valor_total}', to_jsonb(v_novo));
                    END IF;
                    v_novas := v_novas || jsonb_build_array(v_elem);
                END LOOP;
                p_contas := v_novas;
            END IF;
        END IF;
        UPDATE public.lotes_compra
           SET funrural_retido = v_ret_total, funrural_motivo_zerado = v_ret_motivo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- Contas a pagar (parcelas do vendedor + frete FOB), já vinculadas à compra
    IF jsonb_array_length(p_contas) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric, data_vencimento date)
                    WHERE c.valor_total IS NULL OR c.valor_total <= 0 OR c.data_vencimento IS NULL) THEN
            RAISE EXCEPTION 'Conta a pagar com valor ou vencimento inválido.';
        END IF;
        -- PCT-15 (INT-07/VIVO-03): o título nasce com o lote de destino, a data de emissão (= data da compra), o
        -- documento (NF), o centro de custo e, nas parcelas do vendedor, o número da parcela e o grupo (= a compra).
        INSERT INTO public.contas_pagar
            (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
             categoria_id, lote_id, data_emissao, documento, centro_custo, parcela_num, parcela_total, grupo_parcelas)
        SELECT p_tenant_id, c.fazenda_id, c.fornecedor_id, c.descricao, c.valor_total, c.data_vencimento,
               'PENDENTE', v_lote_id,
               -- parcelas do vendedor, frete e comissão são custo de aquisição do gado
               public.fn_categoria_financeira(p_tenant_id, 'Compra de Animais', '#0ea5e9'),
               v_lote_dest, v_data_compra, v_nf, 'bovinocultura',
               c.parcela_num, c.parcela_total,
               CASE WHEN c.parcela_total IS NOT NULL THEN v_lote_id END
          FROM jsonb_to_recordset(p_contas) AS c(
                fazenda_id uuid, fornecedor_id uuid, descricao text, valor_total numeric, data_vencimento date,
                parcela_num int, parcela_total int);
        GET DIAGNOSTICS v_n_contas = ROW_COUNT;

        -- PCT-25c: títulos da retenção (obrigação do comprador com a Receita), no dia configurado do mês seguinte
        IF v_ret_total > 0 THEN
            v_fazenda_ret := nullif(p_lote->>'fazenda_id', '')::uuid;
            v_venc_ret := (date_trunc('month', v_data_compra) + interval '1 month'
                           + make_interval(days => least(greatest(coalesce(v_cfg.dia, 20), 1), 28) - 1))::date;
            INSERT INTO public.contas_pagar
                (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
                 categoria_id, lote_id, data_emissao, documento, centro_custo)
            SELECT p_tenant_id, v_fazenda_ret, NULL, t.descricao, t.valor, v_venc_ret, 'PENDENTE', v_lote_id,
                   public.fn_categoria_financeira(p_tenant_id, 'Funrural e SENAR'),
                   v_lote_dest, v_data_compra, v_nf, 'bovinocultura'
              FROM (VALUES
                      ('Funrural INSS/RAT retido - compra de gado' || coalesce(' NF ' || v_nf, '') || ' (recolher à Receita)', v_ret_inss),
                      ('SENAR retido - compra de gado' || coalesce(' NF ' || v_nf, '') || ' (recolher)', v_ret_senar)
                   ) AS t(descricao, valor)
             WHERE t.valor > 0;
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'lote_id', v_lote_id,
        'nota_entrada_id', v_nota_id,
        'animais', v_n_animais,
        'pesagens', v_n_pes,
        'contas', v_n_contas,
        'funrural_retido', v_ret_total,
        'lote_destino_atualizado', v_lote_dest IS NOT NULL
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_concluir_compra_animais(p_tenant_id uuid, p_lote_id uuid, p_data_chegada date DEFAULT NULL::date, p_peso_chegada_kg numeric DEFAULT NULL::numeric, p_pasto_id uuid DEFAULT NULL::uuid, p_mortos uuid[] DEFAULT NULL::uuid[], p_valor_final numeric DEFAULT NULL::numeric)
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
    v_acum        numeric;
    v_novo        numeric;
    v_ult         uuid;
    r             record;

BEGIN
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

    -- A data informada na chegada prevalece sobre a "previsão" gravada na compra.
    v_chegada := coalesce(p_data_chegada, v_prev, v_hoje);
    IF v_chegada > v_hoje THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_compra IS NOT NULL AND v_chegada < v_data_compra THEN
        RAISE EXCEPTION 'A chegada não pode ser anterior à data da compra (%).',
            to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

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
            UPDATE public.animais a
               SET valor_compra = round(v_custo_total / v_vivos, 2)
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
            UPDATE public.animais a
               SET valor_compra = round(v_custo_novo / v_vivos_fim, 2)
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

REVOKE ALL ON FUNCTION public.rpc_concluir_compra_animais(uuid, uuid, date, numeric, uuid, uuid[], numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_concluir_compra_animais(uuid, uuid, date, numeric, uuid, uuid[], numeric) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.rpc_registrar_compra_animais(uuid, jsonb, jsonb, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_registrar_compra_animais(uuid, jsonb, jsonb, jsonb, jsonb) TO authenticated, service_role;
