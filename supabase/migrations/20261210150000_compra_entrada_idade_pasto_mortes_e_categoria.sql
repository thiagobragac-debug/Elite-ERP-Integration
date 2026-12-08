-- Compra de animais: entrada correta no rebanho.
--
-- Achados da revisão ao vivo (2026-12-07) corrigidos aqui:
--
--  1. Animal comprado entrava sem idade (a compra não perguntava) e com a categoria
--     "predominante" igual para todos: fêmeas de um lote "Garrote" ficavam Garrote.
--     -> rpc_registrar_compra_animais aceita data_nascimento / data_nascimento_estimada por
--        animal (a tela calcula pela idade média informada e manda a categoria por sexo).
--
--  2. Contas a pagar da compra nasciam sem categoria (ficavam "sem categoria" no DRE/fluxo).
--     -> categoria "Compra de Animais" (criada para o tenant se ainda não existir).
--
--  3. A chegada só aceitava data e peso.
--     -> rpc_concluir_compra_animais ganha:
--        * p_pasto_id: os animais entram no pasto (lotação certa desde o primeiro dia) e o
--          histórico pasto_movimentacoes é gravado;
--        * p_mortos: animais mortos no transporte recebem baixa por MORTE na data da chegada
--          (rpc_baixar_animal) e o custo da compra é absorvido pelos que chegaram vivos.
--
--  4. A quebra de transporte aparecia como "perda de peso" do animal (ganho -8 kg, GMD menor por
--     90 dias), porque a base era o peso da balança do vendedor.
--     -> quando o lote é pesado na chegada, o peso de entrada do animal (peso_inicial) passa a
--        ser o peso de chegada; o peso de origem fica em animais.peso_origem_kg e a "pesagem de
--        entrada" da balança do vendedor (de outra data) sai do histórico de pesagens. A quebra
--        continua registrada na compra (quebra_transporte_pct).
--
-- rpc_registrar_compra_animais abaixo é a definição em produção (lida do banco em 2026-12-07)
-- com os trechos acima inseridos. rpc_concluir_compra_animais foi reescrita sobre a definição
-- em produção e passa a ser SECURITY DEFINER (precisa ocultar a pesagem de origem e gravar o
-- histórico de pasto independentemente das policies); as checagens de tenant e de permissão
-- continuam dentro da função.
--
-- Atenção: NUNCA aplicar com "supabase db push".
-- Aplicar com: npx supabase db query --linked -f <este arquivo>

-- ─── Colunas novas ───────────────────────────────────────────────────────────────────────────
ALTER TABLE public.animais
    ADD COLUMN IF NOT EXISTS peso_origem_kg numeric;
COMMENT ON COLUMN public.animais.peso_origem_kg IS
    'Peso na balança do vendedor (compra). Preenchido quando o lote é pesado na chegada: peso_inicial passa a ser o peso de chegada.';

ALTER TABLE public.lotes_compra
    ADD COLUMN IF NOT EXISTS pasto_destino_id  uuid REFERENCES public.pastos(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS mortos_transporte integer;
COMMENT ON COLUMN public.lotes_compra.mortos_transporte IS
    'Animais que morreram no transporte, baixados na chegada.';

-- ─── Categoria financeira por nome (acha ou cria) ────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_categoria_financeira(p_tenant uuid, p_nome text, p_cor text DEFAULT '#64748b')
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_id   uuid;
    v_nome text := btrim(coalesce(p_nome, ''));
BEGIN
    IF p_tenant IS NULL OR v_nome = '' THEN
        RETURN NULL;
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT c.id INTO v_id
      FROM categorias_sistema c
     WHERE c.tenant_id = p_tenant AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(v_nome)
     ORDER BY c.created_at
     LIMIT 1;
    IF v_id IS NOT NULL THEN
        RETURN v_id;
    END IF;

    -- Duas compras simultâneas não criam a categoria em dobro.
    PERFORM pg_advisory_xact_lock(hashtext('categoria_financeira:' || p_tenant::text || ':' || lower(v_nome)));
    SELECT c.id INTO v_id
      FROM categorias_sistema c
     WHERE c.tenant_id = p_tenant AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(v_nome)
     ORDER BY c.created_at
     LIMIT 1;
    IF v_id IS NULL THEN
        INSERT INTO categorias_sistema (tenant_id, modulo, nome, cor, is_active, tipo_item)
        VALUES (p_tenant, 'financeiro', v_nome, p_cor, true, 'ambos')
        RETURNING id INTO v_id;
    END IF;
    RETURN v_id;
END;
$function$;

COMMENT ON FUNCTION public.fn_categoria_financeira(uuid, text, text) IS
    'Categoria financeira do tenant pelo nome; cria se não existir. Usada pelos lançamentos automáticos.';

-- ─── Registro da compra ──────────────────────────────────────────────────────────────────────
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

    -- Contas a pagar (parcelas do vendedor + frete FOB), já vinculadas à compra
    IF jsonb_array_length(p_contas) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric, data_vencimento date)
                    WHERE c.valor_total IS NULL OR c.valor_total <= 0 OR c.data_vencimento IS NULL) THEN
            RAISE EXCEPTION 'Conta a pagar com valor ou vencimento inválido.';
        END IF;
        INSERT INTO public.contas_pagar
            (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
             categoria_id)
        SELECT p_tenant_id, c.fazenda_id, c.fornecedor_id, c.descricao, c.valor_total, c.data_vencimento,
               'PENDENTE', v_lote_id,
               -- parcelas do vendedor, frete e comissão são custo de aquisição do gado
               public.fn_categoria_financeira(p_tenant_id, 'Compra de Animais', '#0ea5e9')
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

-- ─── Chegada da compra ───────────────────────────────────────────────────────────────────────
-- A assinatura muda (pasto e mortos): a versão antiga sai para não ficar duas sobrecargas.
DROP FUNCTION IF EXISTS public.rpc_concluir_compra_animais(uuid, uuid, date, numeric);

CREATE OR REPLACE FUNCTION public.rpc_concluir_compra_animais(
    p_tenant_id uuid,
    p_lote_id uuid,
    p_data_chegada date DEFAULT NULL::date,
    p_peso_chegada_kg numeric DEFAULT NULL::numeric,
    p_pasto_id uuid DEFAULT NULL::uuid,
    p_mortos uuid[] DEFAULT NULL::uuid[])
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
        'no_pasto', v_no_pasto
    );
END;
$function$;
