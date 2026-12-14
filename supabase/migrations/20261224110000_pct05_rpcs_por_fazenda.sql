-- PCT-05 (ADM-01 / EST-12 itens 1 e 3 / COM-11 item 4) — RPCs respeitam as fazendas permitidas do usuário.
-- Depende de 20261224105000_pct05_restricao_por_fazenda.sql (helpers auth_helpers.*).
-- Reescritas a partir da definição VIVA (14/12/2026):
--   registrar_movimentacao_estoque  — a fazenda do lançamento é a do depósito (o payload não manda); origem e destino
--                                     precisam estar nas fazendas permitidas (EST-12 item 3)
--   rpc_registrar_nota_entrada      — com pedido, a fazenda é a do pedido; exige fazenda permitida; cada item
--                                     estocável precisa de depósito da fazenda da nota (COM-11 item 4)
--   transfer_inventory_transaction / execute_stock_transfer / execute_audit_count — depósitos de fazendas permitidas
--   + bloco final: guarda de fazenda nas RPCs de leitura/gravação que recebem p_fazenda_id/p_deposito_id.
-- Quem não é restrito (ADMIN, SAAS_ADMIN, lista vazia) e sessão nula (jobs, migrations) não mudam de comportamento.

CREATE OR REPLACE FUNCTION public.registrar_movimentacao_estoque(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_produto_id UUID;
    v_deposito_id UUID;
    v_deposito_destino UUID;
    v_fazenda_destino UUID;
    v_quantidade NUMERIC;
    v_tipo TEXT;
    v_tenant_id UUID;
    v_custo_unitario NUMERIC;
    v_movimentacao_id UUID;
    v_mov_entrada_id UUID;
    v_entrada_ids UUID[] := ARRAY[]::UUID[];
    v_auth_tenant UUID;
    v_custo_medio_db NUMERIC;
    v_transfer_id UUID;
    v_lote TEXT;
    v_validade DATE;
    v_parte RECORD;
    v_soma NUMERIC;
    v_data TIMESTAMP;
    v_fazenda_origem UUID;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar movimentações de estoque.';
    END IF;
    v_auth_tenant := auth_helpers.get_auth_tenant();
    v_tenant_id := (payload->>'tenant_id')::UUID;

    IF NOT auth_helpers.pode_acessar_tenant(v_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada. Ação bloqueada pelo Security Definer.';
    END IF;

    v_produto_id := (payload->>'produto_id')::UUID;
    v_deposito_id := (payload->>'deposito_id')::UUID;
    v_deposito_destino := NULLIF(payload->>'deposito_destino_id', '')::UUID;
    v_quantidade := (payload->>'quantidade')::NUMERIC;
    v_tipo := upper(btrim(COALESCE(payload->>'tipo', '')));
    v_tipo := CASE v_tipo WHEN 'IN' THEN 'ENTRADA' WHEN 'OUT' THEN 'SAIDA' WHEN 'TRANSFER' THEN 'TRANSFERENCIA' ELSE v_tipo END;

    IF v_tipo NOT IN ('ENTRADA', 'SAIDA', 'TRANSFERENCIA') THEN
        RAISE EXCEPTION 'TIPO_INVALIDO: tipo de movimentação "%" não é aceito (use entrada, saída ou transferência).', payload->>'tipo';
    END IF;
    IF v_quantidade IS NULL OR v_quantidade <= 0 THEN
        RAISE EXCEPTION 'Quantidade inválida: informe um valor maior que zero.';
    END IF;

    -- PCT-05 (EST-12): a fazenda do lançamento é a do depósito; o payload não decide.
    IF v_deposito_id IS NOT NULL THEN
        SELECT d.fazenda_id INTO v_fazenda_origem
          FROM depositos d WHERE d.id = v_deposito_id AND d.tenant_id = v_tenant_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Depósito inválido.';
        END IF;
    END IF;
    v_fazenda_origem := COALESCE(v_fazenda_origem, NULLIF(payload->>'fazenda_id', '')::UUID);
    PERFORM auth_helpers.exige_fazenda(v_fazenda_origem);

    SELECT custo_medio INTO v_custo_medio_db
      FROM produtos WHERE id = v_produto_id AND tenant_id = v_tenant_id;

    v_data := COALESCE(payload->>'data_movimentacao', NOW()::TEXT)::TIMESTAMP;

    -- ── TRANSFERÊNCIA: SAIDA na origem + ENTRADA(s) no destino (atômico) ─────
    IF v_tipo = 'TRANSFERENCIA' THEN
        IF v_deposito_destino IS NULL THEN
            RAISE EXCEPTION 'Informe o depósito de destino da transferência.';
        END IF;
        IF v_deposito_destino = v_deposito_id THEN
            RAISE EXCEPTION 'Origem e destino da transferência não podem ser o mesmo depósito.';
        END IF;
        SELECT fazenda_id INTO v_fazenda_destino
          FROM depositos WHERE id = v_deposito_destino AND tenant_id = v_tenant_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Depósito de destino inválido.';
        END IF;
        PERFORM auth_helpers.exige_fazenda(v_fazenda_destino);

        v_transfer_id := gen_random_uuid();
        -- O estoque que muda de lugar leva o custo médio do depósito de ORIGEM.
        SELECT NULLIF(s.custo_medio, 0) INTO v_custo_unitario
          FROM saldos_estoque s WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id LIMIT 1;
        v_custo_unitario := COALESCE(v_custo_unitario, v_custo_medio_db, 0);

        v_lote := NULLIF(NULLIF(btrim(COALESCE(payload->>'lote', '')), ''), 'GERAL');
        v_validade := NULLIF(payload->>'data_validade', '')::DATE;

        IF v_lote IS NOT NULL THEN
            -- Lote escolhido: a saída leva o lote; a validade vem da tela ou, se faltar, do lote na origem.
            IF v_validade IS NULL THEN
                SELECT s.validade INTO v_validade
                  FROM public.fn_simula_lotes(v_tenant_id, v_produto_id, v_deposito_id) s
                 WHERE s.papel = 'SALDO' AND s.lote = v_lote;
            END IF;

            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao
            ) VALUES (
                v_produto_id, v_deposito_id, v_quantidade, 'SAIDA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
                payload->>'responsavel', v_custo_unitario,
                payload->>'lote', v_validade, v_tenant_id, v_fazenda_origem,
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT
            ) RETURNING id INTO v_movimentacao_id;

            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao
            ) VALUES (
                v_produto_id, v_deposito_destino, v_quantidade, 'ENTRADA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                payload->>'responsavel', v_custo_unitario,
                payload->>'lote', v_validade, v_tenant_id,
                COALESCE(v_fazenda_destino, v_fazenda_origem),
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT
            ) RETURNING id INTO v_mov_entrada_id;
            v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
        ELSE
            -- Automático: a saída sai sem lote (como sempre); o destino recebe cada parte com o lote
            -- e a validade do que foi consumido (mesma simulação FEFO de get_lotes_estoque).
            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao
            ) VALUES (
                v_produto_id, v_deposito_id, v_quantidade, 'SAIDA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
                payload->>'responsavel', v_custo_unitario,
                NULL, NULL, v_tenant_id, v_fazenda_origem,
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT
            ) RETURNING id INTO v_movimentacao_id;

            v_soma := 0;
            FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(v_tenant_id, v_movimentacao_id) LOOP
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                    origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                    especie_id, aptidao_id, observacao
                ) VALUES (
                    v_produto_id, v_deposito_destino, v_parte.quantidade, 'ENTRADA', v_data,
                    COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                    payload->>'responsavel', v_custo_unitario,
                    v_parte.lote, v_parte.validade, v_tenant_id,
                    COALESCE(v_fazenda_destino, v_fazenda_origem),
                    payload->>'especie_id', payload->>'aptidao_id',
                    'transfer_id:' || v_transfer_id::TEXT
                ) RETURNING id INTO v_mov_entrada_id;
                v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
                v_soma := v_soma + v_parte.quantidade;
            END LOOP;

            -- o que a simulação não atribuiu a nenhum lote entra sem lote
            IF v_soma < v_quantidade THEN
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                    origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                    especie_id, aptidao_id, observacao
                ) VALUES (
                    v_produto_id, v_deposito_destino, v_quantidade - v_soma, 'ENTRADA', v_data,
                    COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                    payload->>'responsavel', v_custo_unitario,
                    NULL, NULL, v_tenant_id,
                    COALESCE(v_fazenda_destino, v_fazenda_origem),
                    payload->>'especie_id', payload->>'aptidao_id',
                    'transfer_id:' || v_transfer_id::TEXT
                ) RETURNING id INTO v_mov_entrada_id;
                v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
            END IF;
        END IF;

        RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id,
                                  'movimentacao_entrada_id', v_entrada_ids[1],
                                  'movimentacoes_entrada_ids', to_jsonb(v_entrada_ids),
                                  'transfer_id', v_transfer_id);
    END IF;

    -- ── ENTRADA / SAIDA ──────────────────────────────────────────────────────
    -- (o custo da SAIDA é redefinido pelo gatilho fn_movimentacao_prepara)
    IF v_tipo = 'SAIDA' THEN
        v_custo_unitario := COALESCE(v_custo_medio_db, 0);
    ELSE
        v_custo_unitario := COALESCE(NULLIF(payload->>'custo_unitario', '')::NUMERIC, 0);
        IF v_custo_unitario <= 0 THEN
            IF COALESCE(payload->>'origem_destino', '') ~* '^\s*doa[cç][aã]o' THEN
                -- Doação não tem preço: entra pelo custo médio atual e não mexe no custo médio do depósito.
                SELECT NULLIF(s.custo_medio, 0) INTO v_custo_unitario
                  FROM saldos_estoque s WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id LIMIT 1;
                v_custo_unitario := COALESCE(v_custo_unitario, NULLIF(v_custo_medio_db, 0), 0);
            ELSE
                RAISE EXCEPTION 'CUSTO_OBRIGATORIO: informe o valor unitário da entrada. Entrada sem custo baixa o custo médio do produto.';
            END IF;
        END IF;
    END IF;

    INSERT INTO movimentacoes_estoque (
        produto_id, deposito_id, quantidade, tipo, data_movimentacao,
        origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
        especie_id, aptidao_id, animal_id, lote_pecuario_id
    ) VALUES (
        v_produto_id, v_deposito_id, v_quantidade, v_tipo, v_data,
        payload->>'origem_destino', payload->>'responsavel', v_custo_unitario,
        payload->>'lote', (payload->>'data_validade')::DATE, v_tenant_id, v_fazenda_origem,
        payload->>'especie_id', payload->>'aptidao_id',
        (payload->>'animal_id')::UUID, (payload->>'lote_pecuario_id')::UUID
    ) RETURNING id INTO v_movimentacao_id;

    RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$
;

CREATE OR REPLACE FUNCTION public.rpc_registrar_nota_entrada(p_tenant_id uuid, p_nota jsonb, p_itens jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_nota_id uuid := nullif(p_nota->>'id', '')::uuid;
  v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
  v_numero text := btrim(coalesce(p_nota->>'numero_nota', ''));
  v_serie text := coalesce(p_nota->>'serie', '');
  v_modelo text := coalesce(nullif(p_nota->>'modelo_fiscal', ''), '55');
  v_forn uuid := nullif(p_nota->>'fornecedor_id', '')::uuid;
  v_emissao date := nullif(p_nota->>'data_emissao', '')::date;
  v_entrada date;
  v_total numeric := coalesce(nullif(p_nota->>'valor_total', '')::numeric, 0);
  v_frete numeric := greatest(coalesce(nullif(p_nota->>'frete', '')::numeric, 0), 0);
  v_outras numeric := greatest(coalesce(nullif(p_nota->>'outras_despesas', '')::numeric, 0), 0);
  v_desc_nota numeric := greatest(coalesce(nullif(p_nota->>'desconto', '')::numeric, 0), 0);
  v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
  v_item jsonb;
  v_conta jsonb;
  v_prod record;
  v_q numeric;
  v_fator numeric;
  v_preco numeric;
  v_desp numeric;
  v_desc numeric;
  v_vt numeric;
  v_qe numeric;
  v_base numeric := 0;
  v_extras numeric;
  v_rateio numeric;
  v_custo numeric;
  v_lote text;
  v_validade date;
  v_dep uuid;
  v_n int := 0;
  v_origem text;
  v_pedido uuid := nullif(p_nota->>'pedido_id', '')::uuid;
  v_ped record;
  v_status_pedido text;
  v_aliq numeric := greatest(coalesce(nullif(p_nota->>'funrural_aliquota', '')::numeric, 0), 0);
  v_funrural numeric := 0;
  v_f_inss numeric := 0;
  v_f_rat numeric := 0;
  v_f_senar numeric := 0;
  v_soma_contas numeric := 0;
  v_pf record;
  v_limite numeric;
  v_dep_faz uuid;
begin
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode lançar notas fiscais de entrada.';
  end if;

  if v_nota_id is null then
    v_nota_id := gen_random_uuid();
  end if;
  v_entrada := coalesce(nullif(p_nota->>'data_entrada', '')::date, v_emissao, v_hoje);

  if v_numero = '' then
    raise exception 'Informe o número da nota fiscal.';
  end if;
  if v_forn is null then
    raise exception 'Selecione o fornecedor emissor da nota.';
  end if;
  if v_emissao is null then
    raise exception 'Informe a data de emissão.';
  end if;
  if v_emissao > v_hoje then
    raise exception 'A data de emissão não pode ser futura.';
  end if;
  if not exists (select 1 from parceiros where id = v_forn and tenant_id = p_tenant_id) then
    raise exception 'Fornecedor não encontrado nesta empresa.';
  end if;
  if v_pedido is not null then
    select status, fornecedor_id, fazenda_id into v_ped
      from pedidos_compra where id = v_pedido and tenant_id = p_tenant_id for update;
    if not found then
      raise exception 'Pedido de compra não encontrado nesta empresa.';
    end if;
    if v_ped.status not in ('ordered', 'partial') then
      raise exception 'PEDIDO_INVALIDO: o pedido está "%" — só pedido liberado, com recebimento em aberto, pode ser vinculado à nota.', v_ped.status;
    end if;
    if v_ped.fornecedor_id is distinct from v_forn then
      raise exception 'O fornecedor da nota é diferente do fornecedor do pedido.';
    end if;
    -- PCT-05 (COM-11): nota lançada contra pedido pertence à fazenda do pedido
    if v_ped.fazenda_id is not null then
      v_fazenda := v_ped.fazenda_id;
    end if;
  end if;
  perform auth_helpers.exige_fazenda(v_fazenda);
  if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) = 0 then
    raise exception 'Adicione pelo menos um item à nota.';
  end if;

  if exists (
    select 1 from notas_entrada
     where tenant_id = p_tenant_id and fornecedor_id = v_forn
       and numero_nota = v_numero and coalesce(serie, '') = v_serie
       and coalesce(modelo_fiscal, '') = v_modelo
  ) then
    raise exception 'NOTA_DUPLICADA: já existe a nota % (série %, modelo %) deste fornecedor.',
      v_numero, coalesce(nullif(v_serie, ''), 's/n'), v_modelo;
  end if;

  -- Passo 1: valida os itens e soma a base do rateio.
  for v_item in select * from jsonb_array_elements(p_itens) loop
    v_q := coalesce(nullif(v_item->>'quantidade', '')::numeric, 0);
    v_preco := coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(v_item->>'embalagem_fator', '')::numeric, 1);
    if nullif(v_item->>'produto_id', '') is null then
      raise exception 'Há item sem produto. Escolha o produto ou remova a linha.';
    end if;
    if v_q <= 0 then
      raise exception 'Quantidade deve ser maior que zero em todos os itens.';
    end if;
    if v_preco < 0 then
      raise exception 'Preço unitário não pode ser negativo.';
    end if;
    if v_fator <= 0 then
      raise exception 'Fator de embalagem inválido (deve ser maior que zero).';
    end if;
    v_base := v_base + greatest(
      v_q * v_preco
        + coalesce(nullif(v_item->>'despesa_adicional', '')::numeric, 0)
        - coalesce(nullif(v_item->>'desconto', '')::numeric, 0), 0);
  end loop;
  -- frete e outras despesas somam ao custo; o desconto da nota o reduz (tudo rateado por item)
  v_extras := v_frete + v_outras - v_desc_nota;

  -- Nota sem pedido (PCT-06 / COM-01): acima do limite definido pela empresa na Central de Aprovações,
  -- só quem pode aprovar compras lança a nota avulsa. Sem limite definido, nada muda. O valor conferido é o
  -- maior entre o total informado e a soma dos itens + frete e despesas (o total vem do navegador).
  if v_pedido is null then
    v_limite := public.fn_compras_nota_sem_pedido_ate(p_tenant_id);
    if v_limite is not null and greatest(v_total, v_base + v_extras) > v_limite and not fn_pode_modulo('compras', 'approve') then
      raise exception 'NOTA_SEM_PEDIDO: notas acima de R$ % precisam de pedido aprovado.',
        replace(trim(to_char(v_limite, 'FM999999999990.00')), '.', ',');
    end if;
  end if;

  -- Funrural/SENAR: o comprador (pessoa jurídica) retém do produtor rural PESSOA FÍSICA e recolhe
  -- à Receita. A retenção sai do valor pago ao fornecedor; o custo do estoque segue o valor bruto.
  if v_aliq > 0 then
    if v_aliq > 5 then
      raise exception 'FUNRURAL_ALIQUOTA: a alíquota de Funrural/SENAR deve estar entre 0 e 5%%.';
    end if;
    select produtor_rural, tipo_pessoa into v_pf
      from parceiros where id = v_forn and tenant_id = p_tenant_id;
    if not coalesce(v_pf.produtor_rural, false) or coalesce(v_pf.tipo_pessoa, '') <> 'PF' then
      raise exception 'FUNRURAL_FORNECEDOR: a retenção de Funrural só vale para fornecedor marcado como produtor rural pessoa física.';
    end if;
    v_funrural := round(v_total * v_aliq / 100, 2);
    if jsonb_typeof(p_contas) = 'array' then
      select coalesce(sum((c->>'valor_total')::numeric), 0) into v_soma_contas from jsonb_array_elements(p_contas) c;
    end if;
    if v_soma_contas > v_total - v_funrural + 0.01 then
      raise exception 'FUNRURAL_PARCELAS: as parcelas do fornecedor (R$ %) passam do valor da nota menos o Funrural retido (R$ %).',
        v_soma_contas, v_total - v_funrural;
    end if;
  end if;

  insert into notas_entrada (
    id, tenant_id, fazenda_id, numero_nota, serie, fornecedor_id, data_emissao, data_entrada,
    valor_total, chave_xml, observacoes, modelo_fiscal, frete, outras_despesas, desconto, pedido_id, centro_custo,
    iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido, valor_liquido,
    funrural_aliquota, funrural_retido, impostos_xml
  ) values (
    v_nota_id, p_tenant_id, v_fazenda, v_numero, nullif(v_serie, ''), v_forn, v_emissao, v_entrada,
    v_total, nullif(p_nota->>'chave_xml', ''), nullif(p_nota->>'observacoes', ''), v_modelo,
    v_frete, v_outras, v_desc_nota, v_pedido, nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''),
    coalesce(nullif(p_nota->>'iss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'valor_liquido', '')::numeric, v_total) - v_funrural,
    case when v_funrural > 0 then v_aliq else 0 end, v_funrural,
    -- Impostos destacados no XML (só valores numéricos conhecidos; ausente em nota lançada à mão).
    case when jsonb_typeof(p_nota->'impostos_xml') = 'object' then jsonb_strip_nulls(jsonb_build_object(
      'vICMS', nullif(p_nota->'impostos_xml'->>'vICMS', '')::numeric,
      'vST', nullif(p_nota->'impostos_xml'->>'vST', '')::numeric,
      'vIPI', nullif(p_nota->'impostos_xml'->>'vIPI', '')::numeric,
      'vPIS', nullif(p_nota->'impostos_xml'->>'vPIS', '')::numeric,
      'vCOFINS', nullif(p_nota->'impostos_xml'->>'vCOFINS', '')::numeric,
      'vCBS', nullif(p_nota->'impostos_xml'->>'vCBS', '')::numeric,
      'vIBS', nullif(p_nota->'impostos_xml'->>'vIBS', '')::numeric
    )) end
  );

  v_origem := 'Nota Fiscal ' || v_numero || ' #' || left(v_nota_id::text, 8);

  -- Passo 2: itens, estoque e custo.
  for v_item in select * from jsonb_array_elements(p_itens) loop
    v_q := (v_item->>'quantidade')::numeric;
    v_preco := coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(v_item->>'embalagem_fator', '')::numeric, 1);
    v_desp := coalesce(nullif(v_item->>'despesa_adicional', '')::numeric, 0);
    v_desc := coalesce(nullif(v_item->>'desconto', '')::numeric, 0);
    v_vt := greatest(v_q * v_preco + v_desp - v_desc, 0);
    v_qe := v_q * v_fator;
    v_dep := nullif(v_item->>'deposito_id', '')::uuid;
    v_lote := nullif(btrim(coalesce(v_item->>'lote', '')), '');
    v_validade := nullif(v_item->>'data_validade', '')::date;

    select p.id, p.nome, coalesce(p.is_storable, true) as is_storable,
           coalesce(p.controla_lote, false) as controla_lote
      into v_prod
      from produtos p
     where p.id = (v_item->>'produto_id')::uuid and p.tenant_id = p_tenant_id and p.deleted_at is null;
    if not found then
      raise exception 'Produto do item não encontrado nesta empresa.';
    end if;

    if v_prod.is_storable then
      if v_dep is null then
        raise exception 'DEPOSITO_OBRIGATORIO: informe o depósito de destino de "%".', v_prod.nome;
      end if;
      -- PCT-05 (COM-11): o depósito do item é da fazenda da nota e de uma fazenda permitida
      select d.fazenda_id into v_dep_faz from depositos d where d.id = v_dep and d.tenant_id = p_tenant_id;
      if not found then
        raise exception 'Depósito de "%" não encontrado nesta empresa.', v_prod.nome;
      end if;
      if v_fazenda is not null and v_dep_faz is distinct from v_fazenda then
        raise exception 'DEPOSITO_OUTRA_FAZENDA: o depósito de "%" é de outra fazenda.', v_prod.nome;
      end if;
      perform auth_helpers.exige_fazenda(v_dep_faz);
      if v_prod.controla_lote and v_lote is null then
        raise exception 'LOTE_OBRIGATORIO: informe o lote de "%" (produto com controle de lote).', v_prod.nome;
      end if;
      if v_validade is not null and v_validade < v_entrada then
        raise exception 'Validade de "%" é anterior à data de entrada: produto vencido não entra no estoque.', v_prod.nome;
      end if;
    end if;

    -- Frete e outras despesas da nota entram no custo na proporção do valor de cada item.
    v_rateio := case when v_base > 0 then v_extras * v_vt / v_base else 0 end;
    v_custo := round((v_vt + v_rateio) / v_qe, 6);

    insert into notas_entrada_itens (
      tenant_id, nota_id, produto_id, descricao, quantidade, unidade, embalagem_fator,
      quantidade_estoque, preco_unitario, despesa_adicional, desconto, valor_total,
      custo_unitario_estoque, deposito_id, lote, data_validade, is_storable, impostos_xml
    ) values (
      p_tenant_id, v_nota_id, v_prod.id, coalesce(v_item->>'descricao', v_prod.nome), v_q,
      nullif(v_item->>'unidade', ''), v_fator, v_qe, v_preco, v_desp, v_desc, v_vt, v_custo,
      v_dep, v_lote, v_validade, v_prod.is_storable,
      case when jsonb_typeof(v_item->'impostos_xml') = 'object' then v_item->'impostos_xml' end
    );

    if v_prod.is_storable then
      insert into movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, tipo, quantidade, data_movimentacao, origem_destino,
        responsavel, deposito_id, custo_unitario, origem, lote, data_validade
      ) values (
        p_tenant_id, v_fazenda, v_prod.id, 'ENTRADA', v_qe, v_entrada, v_origem,
        'Sistema', v_dep, v_custo, 'COMPRA', v_lote, v_validade
      );
    end if;

    if v_preco > 0 then
      update produtos
         set custo_ultima_compra = v_custo, custo_padrao = v_custo
       where id = v_prod.id and tenant_id = p_tenant_id;
    end if;
    v_n := v_n + 1;
  end loop;

  -- Passo 3: contas a pagar ligadas à nota.
  if jsonb_typeof(p_contas) = 'array' then
    for v_conta in select * from jsonb_array_elements(p_contas) loop
      if coalesce(nullif(v_conta->>'valor_total', '')::numeric, 0) <= 0 then
        raise exception 'Parcela com valor inválido: deve ser maior que zero.';
      end if;
      if nullif(v_conta->>'data_vencimento', '') is null then
        raise exception 'Parcela sem data de vencimento.';
      end if;
      perform public.fn_nota_entrada_gerar_titulo(
        p_tenant_id, v_nota_id, v_fazenda, v_forn, v_conta->>'descricao',
        (v_conta->>'valor_total')::numeric, (v_conta->>'data_vencimento')::date,
        nullif(v_conta->>'metodo_pagamento', ''),
        nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), null
      );
    end loop;
  end if;

  -- Títulos da retenção (obrigação do comprador com a Receita; vence dia 20 do mês seguinte).
  -- O valor retido é repartido na proporção legal 1,2 (INSS) : 0,1 (RAT) : 0,2 (SENAR); o último
  -- título absorve o arredondamento, então a soma é sempre exatamente v_funrural.
  if v_funrural > 0 then
    v_f_inss := round(v_funrural * 12 / 15, 2);
    v_f_rat := round(v_funrural * 1 / 15, 2);
    v_f_senar := v_funrural - v_f_inss - v_f_rat;
    for v_conta in
      select to_jsonb(t) from (values
        ('FUNRURAL_INSS', 'Funrural INSS', v_f_inss),
        ('FUNRURAL_RAT', 'Funrural RAT', v_f_rat),
        ('FUNRURAL_SENAR', 'SENAR', v_f_senar)
      ) as t(tipo, rotulo, valor)
      where t.valor > 0
    loop
      perform public.fn_nota_entrada_gerar_titulo(
        p_tenant_id, v_nota_id, v_fazenda, null,
        (v_conta->>'rotulo') || ' retido - NF ' || v_numero || ' (recolher à Receita)',
        (v_conta->>'valor')::numeric,
        (date_trunc('month', v_entrada) + interval '1 month' + interval '19 days')::date,
        'Guia (DARF/GPS)', nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), v_conta->>'tipo'
      );
    end loop;
  end if;

  -- Nota lançada contra o pedido: recebido (tudo chegou) ou recebido parcial (falta quantidade).
  if v_pedido is not null then
    v_status_pedido := public.fn_pedido_recalcula_status(p_tenant_id, v_pedido);
  end if;

  return jsonb_build_object(
    'nota_id', v_nota_id,
    'pedido_status', v_status_pedido,
    'funrural_retido', v_funrural,
    'itens', v_n,
    -- diferença entre o total da nota e a soma dos itens + frete/despesas (impostos como IPI/ST
    -- do XML podem justificar); a tela avisa, não bloqueia.
    'divergencia', round(v_base + v_extras - v_total, 2)
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.transfer_inventory_transaction(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid, p_deposito_origem uuid, p_deposito_destino uuid, p_quantidade numeric, p_custo_unitario numeric, p_data_movimentacao timestamp with time zone, p_responsavel text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_out_id uuid;
    v_in_id uuid;
    v_faz_o uuid;
    v_faz_d uuid;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND NOT public.fn_pode_modulo('logistica', 'write') THEN RAISE EXCEPTION 'Acesso Negado: seu perfil nao tem permissao para esta operacao.' USING ERRCODE = '42501'; END IF; 
    -- PCT-05: depósitos de fazendas permitidas; cada lado leva a fazenda do seu depósito
    SELECT fazenda_id INTO v_faz_o FROM public.depositos WHERE id = p_deposito_origem AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Depósito de origem inválido.'; END IF;
    SELECT fazenda_id INTO v_faz_d FROM public.depositos WHERE id = p_deposito_destino AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Depósito de destino inválido.'; END IF;
    PERFORM auth_helpers.exige_fazenda(v_faz_o);
    PERFORM auth_helpers.exige_fazenda(v_faz_d);

    -- 1. Registra a Saída (Débito)
    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id,
        tipo, quantidade, custo_unitario, custo_total,
        origem_destino, responsavel, data_movimentacao
    ) VALUES (
        p_tenant_id, v_faz_o, p_produto_id, p_deposito_origem,
        'SAIDA', p_quantidade, p_custo_unitario, p_quantidade * p_custo_unitario,
        'Transferência para depósito destino', p_responsavel, COALESCE(p_data_movimentacao, now())
    ) RETURNING id INTO v_out_id;

    -- 2. Registra a Entrada (Crédito)
    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id,
        tipo, quantidade, custo_unitario, custo_total,
        origem_destino, responsavel, data_movimentacao
    ) VALUES (
        p_tenant_id, v_faz_d, p_produto_id, p_deposito_destino,
        'ENTRADA', p_quantidade, p_custo_unitario, p_quantidade * p_custo_unitario,
        'Transferência de depósito origem', p_responsavel, COALESCE(p_data_movimentacao, now())
    ) RETURNING id INTO v_in_id;

    -- Return success payload
    RETURN json_build_object(
        'success', true,
        'out_movement_id', v_out_id,
        'in_movement_id', v_in_id
    );
END;
$function$
;

CREATE OR REPLACE FUNCTION public.execute_stock_transfer(p_tenant_id uuid, p_produto_id uuid, p_deposito_origem uuid, p_deposito_destino uuid, p_quantidade numeric, p_responsavel text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_fazenda_origem UUID;
    v_fazenda_destino UUID;
    v_saldo_origem NUMERIC;
    v_custo_medio NUMERIC;
    v_mov_out_id UUID;
    v_mov_in_id UUID;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND NOT public.fn_pode_modulo('logistica', 'write') THEN RAISE EXCEPTION 'Acesso Negado: seu perfil nao tem permissao para esta operacao.' USING ERRCODE = '42501'; END IF;
    IF p_quantidade <= 0 THEN
        RAISE EXCEPTION 'A quantidade a transferir deve ser maior que zero.';
    END IF;

    IF p_deposito_origem = p_deposito_destino THEN
        RAISE EXCEPTION 'O depósito de destino deve ser diferente da origem.';
    END IF;

    -- PCT-05: os dois depósitos precisam ser de fazendas permitidas
    PERFORM auth_helpers.exige_deposito(p_deposito_origem);
    PERFORM auth_helpers.exige_deposito(p_deposito_destino);

    SELECT quantidade, custo_medio INTO v_saldo_origem, v_custo_medio
      FROM public.saldos_estoque
     WHERE tenant_id = p_tenant_id
       AND produto_id = p_produto_id
       AND deposito_id = p_deposito_origem;

    IF v_saldo_origem IS NULL OR v_saldo_origem < p_quantidade THEN
        RAISE EXCEPTION 'Saldo insuficiente no depósito de origem para realizar a transferência.';
    END IF;

    SELECT fazenda_id INTO v_fazenda_origem FROM public.depositos WHERE id = p_deposito_origem AND tenant_id = p_tenant_id;
    SELECT fazenda_id INTO v_fazenda_destino FROM public.depositos WHERE id = p_deposito_destino AND tenant_id = p_tenant_id;

    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
        custo_unitario, custo_total, origem, responsavel, observacao
    ) VALUES (
        p_tenant_id, v_fazenda_origem, p_produto_id, p_deposito_origem, 'SAIDA', p_quantidade,
        v_custo_medio, (p_quantidade * COALESCE(v_custo_medio, 0)), 'TRANSFERENCIA', p_responsavel,
        'Transferência para Depósito Destino'
    ) RETURNING id INTO v_mov_out_id;

    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
        custo_unitario, custo_total, origem, responsavel, observacao
    ) VALUES (
        p_tenant_id, v_fazenda_destino, p_produto_id, p_deposito_destino, 'ENTRADA', p_quantidade,
        v_custo_medio, (p_quantidade * COALESCE(v_custo_medio, 0)), 'TRANSFERENCIA', p_responsavel,
        'Transferência do Depósito Origem'
    ) RETURNING id INTO v_mov_in_id;

    RETURN jsonb_build_object(
        'success', true,
        'movimentacao_out', v_mov_out_id,
        'movimentacao_in', v_mov_in_id
    );
END;
$function$
;

CREATE OR REPLACE FUNCTION public.execute_audit_count(p_auditoria_id uuid, p_tenant_id uuid, p_itens jsonb)
 RETURNS void
 LANGUAGE plpgsql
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
    v_total_acertos INTEGER := 0;
    v_acuracia_item NUMERIC;
    v_soma_acuracia NUMERIC := 0;
    v_total_perdas NUMERIC := 0;
    v_total_sobras NUMERIC := 0;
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
    -- Sem nenhum item contado a auditoria era concluída com 100% de acuracidade.
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'INVENTARIO_VAZIO: nenhum item foi contado; o inventário não pode ser concluído vazio.';
    END IF;

    DELETE FROM public.auditoria_itens WHERE auditoria_id = p_auditoria_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens)
    LOOP
        v_produto_id := (v_item->>'produto_id')::UUID;
        v_lote := v_item->>'lote';
        IF v_lote IS NULL OR v_lote = '' THEN
            v_lote := 'GERAL';
        END IF;

        IF v_item->>'data_validade' IS NOT NULL AND v_item->>'data_validade' != '' THEN
            v_validade := (v_item->>'data_validade')::DATE;
        ELSE
            v_validade := NULL;
        END IF;

        v_qtd_encontrada := COALESCE((v_item->>'quantidade_encontrada')::NUMERIC, 0);
        IF v_qtd_encontrada < 0 THEN
            RAISE EXCEPTION 'Quantidade contada não pode ser negativa.';
        END IF;

        -- Saldo do sistema NO LOTE contado (saldos_estoque só tem uma linha "GERAL" por produto e
        -- depósito: contar por lote comparava o lote com o total).
        v_qtd_sistema := public.fn_saldo_do_lote(p_tenant_id, v_produto_id, v_deposito_id, v_lote);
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
        IF v_divergencia = 0 THEN
            v_total_acertos := v_total_acertos + 1;
        END IF;
        -- Acuracidade do item: 100% quando bate; cai na proporção da diferença (sobre o maior entre
        -- o saldo do sistema e o contado). Antes era tudo-ou-nada: 5% de diferença valia 0%.
        IF GREATEST(v_qtd_sistema, v_qtd_encontrada) = 0 THEN
            v_acuracia_item := 1;
        ELSE
            v_acuracia_item := 1 - LEAST(1, ABS(v_divergencia) / GREATEST(v_qtd_sistema, v_qtd_encontrada));
        END IF;
        v_soma_acuracia := v_soma_acuracia + v_acuracia_item;
        -- Falta (contou menos) é perda; sobra (contou mais) é ganho. Somar os dois com sinal
        -- escondia a perda e a tela mostrava sobra como "prejuízo".
        IF v_custo_divergencia < 0 THEN
            v_total_perdas := v_total_perdas - v_custo_divergencia;
        ELSE
            v_total_sobras := v_total_sobras + v_custo_divergencia;
        END IF;

        INSERT INTO public.auditoria_itens (
            auditoria_id, tenant_id, produto_id, lote, data_validade,
            quantidade_sistema, quantidade_encontrada, divergencia, custo_divergencia
        ) VALUES (
            p_auditoria_id, p_tenant_id, v_produto_id, v_lote, v_validade,
            v_qtd_sistema, v_qtd_encontrada, v_divergencia, v_custo_divergencia
        );

        IF v_ajuste_automatico = TRUE AND v_divergencia != 0 THEN
            INSERT INTO public.movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, lote, data_validade,
                tipo, quantidade, custo_unitario, custo_total,
                origem, responsavel, observacao, data_movimentacao
            ) VALUES (
                p_tenant_id, v_fazenda_id, v_produto_id, v_deposito_id, NULLIF(v_lote, 'GERAL'), v_validade,
                CASE WHEN v_divergencia > 0 THEN 'ENTRADA' ELSE 'SAIDA' END,
                ABS(v_divergencia), v_custo_medio, ABS(v_custo_divergencia),
                'INVENTARIO', 'Sistema', 'Ajuste Automático de Inventário', NOW()
            );
        END IF;
    END LOOP;

    UPDATE public.auditorias_estoque
       SET status = 'completed',
           items_count = v_total_items,
           accuracy = CASE WHEN v_total_items > 0 THEN round((v_soma_acuracia / v_total_items::NUMERIC) * 100, 1) ELSE 100 END,
           custo_divergencia = v_total_custo_perdas,
           custo_perdas = v_total_perdas,
           custo_sobras = v_total_sobras
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
END;
$function$
;

-- ═══ Guarda de fazenda nas RPCs que recebem a fazenda/o depósito por parâmetro ═══════════════════════════════
-- O corpo vivo de cada função é lido AGORA (pg_get_functiondef) e recebe, logo depois do BEGIN principal, uma linha
-- marcada com /*pct05-fazenda*/. Assim a migration não depende de uma cópia velha do corpo (várias funções foram
-- reescritas por PCT-03c/04/06/14). Idempotente: função que já tem a marca é ignorada.
--   leitura : p := auth_helpers.fazenda_efetiva(p)  — restrito: fazenda fora da lista = erro; nula = a única permitida
--   escrita : PERFORM auth_helpers.exige_fazenda(p) — erro se a fazenda não é permitida (nula passa)
--   deposito: PERFORM auth_helpers.exige_deposito(p)
--   lista   : restrito sem depósito escolhido devolve '[]' (o seletor "Todos" não vaza saldo de outras fazendas)
-- Se uma migration futura reescrever uma destas funções a partir de definição antiga, a guarda some: reaplicar o cenário
-- supabase/tests/cenario_pct05_rpcs.sql (ele confere a marca em todas).
DO $$
DECLARE
  v_item record;
  v_def  text;
  v_novo text;
  v_guarda text;
  v_n int := 0;
BEGIN
  FOR v_item IN
    SELECT * FROM (VALUES
      -- leitura (p_fazenda_id)
      ('calculate_cash_flow_summary','leitura','p_fazenda_id'), ('calculate_ebitda','leitura','p_fazenda_id'),
      ('calculate_fleet_kpis','leitura','p_fazenda_id'), ('calculate_herd_gmd','leitura','p_fazenda_id'),
      ('custo_animais_resumo','leitura','p_fazenda_id'), ('financeiro_aging','leitura','p_fazenda_id'),
      ('financeiro_custo_por_lote','leitura','p_fazenda_id'), ('financeiro_fluxo_caixa','leitura','p_fazenda'),
      ('financeiro_projecao_vendas','leitura','p_fazenda_id'), ('financeiro_resumo_titulos','leitura','p_fazenda_id'),
      ('get_animais_em_carencia','leitura','p_fazenda_id'), ('get_animal_stats','leitura','p_fazenda_id'),
      ('get_average_ecc_latest','leitura','p_fazenda_id'), ('get_average_weight_latest','leitura','p_fazenda_id'),
      ('get_dashboard_carencia_animais','leitura','p_fazenda_id'), ('get_dashboard_custeio','leitura','p_fazenda_id'),
      ('get_dashboard_gmd','leitura','p_fazenda_id'), ('get_dashboard_resumo','leitura','p_fazenda_id'),
      ('get_dashboard_silo','leitura','p_fazenda_id'), ('get_finance_summary','leitura','p_fazenda_id'),
      ('get_fleet_fuel_kpis','leitura','p_fazenda_id'), ('get_herd_total_weight','leitura','p_fazenda_id'),
      ('get_herd_weekly_performance','leitura','p_fazenda_id'), ('get_ia_monte_carlo_projection','leitura','p_fazenda_id'),
      ('get_inventory_dashboard_stats','leitura','p_fazenda_id'), ('get_inventory_kpis','leitura','p_fazenda_id'),
      ('get_livestock_metrics','leitura','p_fazenda_id'), ('get_lot_weight_performance','leitura','p_fazenda_id'),
      ('get_lotes_estoque','leitura','p_fazenda_id'), ('get_manutencao_stats','leitura','p_fazenda_id'),
      ('get_paddock_lotation_summary','leitura','p_fazenda_id'), ('get_paddock_support_capacity','leitura','p_fazenda_id'),
      ('get_reproductive_stats','leitura','p_fazenda_id'), ('get_sales_performance','leitura','p_fazenda_id'),
      ('get_sanitary_coverage','leitura','p_fazenda_id'), ('get_silo_autonomy','leitura','p_fazenda_id'),
      ('get_total_inventory_value','leitura','p_fazenda_id'), ('get_tratos_resumo','leitura','p_fazenda_id'),
      ('periodo_contabil_resumo','leitura','p_fazenda'),
      -- escrita
      ('apply_nutrition_feed','escrita','p_fazenda_id'), ('executar_etapa_protocolo','escrita','p_fazenda_id'),
      ('financeiro_conciliar_linha_nova','escrita','p_fazenda_id'), ('generate_auto_purchase_request','escrita','p_fazenda_id'),
      ('iniciar_protocolo_reprodutivo','escrita','p_farm_id'), ('periodo_contabil_fechar','escrita','p_fazenda'),
      ('process_romaneio_embarque','escrita','p_fazenda_id'), ('rebanho_fechar_periodo','escrita','p_fazenda_id'),
      ('register_health_event','escrita','p_fazenda_id'), ('register_pasture_renovation_step','escrita','p_fazenda_id'),
      ('registrar_adiantamento','escrita','p_fazenda'), ('rpc_confirm_health_event','escrita','p_fazenda_id'),
      ('salvar_protocolo_sanitario_template','escrita','p_fazenda_id'),
      -- depósito
      ('get_saldo_insumos_deposito','deposito','p_deposito_id'),
      -- lista por depósito
      ('get_abc_curve','lista','p_warehouse_id'), ('get_stock_coverage','lista','p_warehouse_id')
    ) AS t(nome, modo, param)
  LOOP
    FOR v_def IN
      SELECT pg_get_functiondef(p.oid)
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'public' AND p.proname = v_item.nome AND p.prokind = 'f'
         AND p.proargnames @> ARRAY[v_item.param]
    LOOP
      IF position('/*pct05-fazenda*/' IN v_def) > 0 THEN CONTINUE; END IF;
      v_guarda := CASE v_item.modo
        WHEN 'leitura' THEN format('%1$s := auth_helpers.fazenda_efetiva(%1$s);', v_item.param)
        WHEN 'escrita' THEN format('PERFORM auth_helpers.exige_fazenda(%s);', v_item.param)
        WHEN 'deposito' THEN format('PERFORM auth_helpers.exige_deposito(%s);', v_item.param)
        WHEN 'lista' THEN format(
          'IF (SELECT auth_helpers.fazendas_do_usuario()) IS NOT NULL THEN IF %1$s IS NULL THEN RETURN ''[]''::jsonb; END IF; PERFORM auth_helpers.exige_deposito(%1$s); END IF;',
          v_item.param)
      END;
      -- primeiro BEGIN no começo de linha (o do bloco principal; DECLARE não tem BEGIN)
      v_novo := regexp_replace(v_def, '(\n[ \t]*begin\M)', E'\\1 /*pct05-fazenda*/ ' || replace(v_guarda, '\', '\\') || E'\n', 'i');
      IF v_novo = v_def THEN
        RAISE EXCEPTION 'PCT-05: não achei o BEGIN principal de %', v_item.nome;
      END IF;
      EXECUTE v_novo;
      v_n := v_n + 1;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'PCT-05: % funções com guarda de fazenda', v_n;
END $$;
