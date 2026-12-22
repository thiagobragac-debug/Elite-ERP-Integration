-- EST-24: requisição parcial continua atendível.
-- EST-31: compra não sobrescreve o custo padrão definido no cadastro.
-- Funções partem da definição viva no banco em 2026-12-21.
CREATE OR REPLACE FUNCTION public.atender_requisicao_estoque(p_id uuid, p_deposito_id uuid, p_itens jsonb DEFAULT NULL::jsonb, p_retirado_por text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_r requisicoes_estoque%ROWTYPE;
    v_item jsonb; v_novos jsonb := '[]'::jsonb; v_q numeric; v_conf jsonb; v_payloads jsonb := '[]'::jsonb;
    v_total numeric := 0; v_atendido numeric := 0; v_ja numeric; v_resta numeric; v_rodada numeric := 0; v_res jsonb; v_quem text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode atender requisições de materiais.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_r FROM requisicoes_estoque WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Requisição não encontrada.'; END IF;
    IF v_r.status NOT IN ('ABERTA', 'PARCIAL') THEN
        RAISE EXCEPTION 'REQUISICAO_FECHADA: esta requisição já foi %.', lower(v_r.status);
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_r.fazenda_id);
    IF NOT EXISTS (SELECT 1 FROM depositos d WHERE d.id = p_deposito_id AND d.tenant_id = v_tenant AND d.fazenda_id = v_r.fazenda_id) THEN
        RAISE EXCEPTION 'Escolha um depósito da fazenda da requisição.';
    END IF;
    v_quem := COALESCE(NULLIF(btrim(COALESCE(p_retirado_por, '')), ''),
                       (SELECT full_name FROM profiles WHERE id = v_r.solicitante_id), 'Solicitante');

    FOR v_item IN SELECT * FROM jsonb_array_elements(v_r.itens) LOOP
        -- EST-24: numa requisição parcial, só o que falta pode ser atendido
        v_ja := CASE WHEN v_r.status = 'PARCIAL' THEN COALESCE((v_item ->> 'quantidade_atendida')::numeric, 0) ELSE 0 END;
        v_resta := (v_item ->> 'quantidade')::numeric - v_ja;
        v_q := v_resta;
        v_total := v_total + (v_item ->> 'quantidade')::numeric;
        IF p_itens IS NOT NULL AND jsonb_typeof(p_itens) = 'array' THEN
            SELECT c INTO v_conf FROM jsonb_array_elements(p_itens) c WHERE c ->> 'produto_id' = v_item ->> 'produto_id' LIMIT 1;
            IF v_conf IS NOT NULL THEN v_q := (v_conf ->> 'quantidade_atendida')::numeric; END IF;
        END IF;
        IF v_q IS NULL OR v_q < 0 OR v_q > v_resta THEN
            RAISE EXCEPTION 'QUANTIDADE_ATENDIDA_INVALIDA: o atendido de "%" deve estar entre 0 e o que falta.', v_item ->> 'nome';
        END IF;
        v_rodada := v_rodada + v_q;
        v_atendido := v_atendido + v_ja + v_q;
        v_novos := v_novos || jsonb_build_array(v_item || jsonb_build_object('quantidade_atendida', v_ja + v_q));
        IF v_q > 0 THEN
            v_payloads := v_payloads || jsonb_build_array(jsonb_build_object(
                'tenant_id', v_tenant, 'fazenda_id', v_r.fazenda_id, 'produto_id', v_item ->> 'produto_id',
                'deposito_id', p_deposito_id, 'tipo', 'SAIDA', 'quantidade', v_q,
                'motivo', 'Consumo Interno', 'centro_custo', COALESCE(v_r.centro_custo, 'geral'),
                'maquina_id', v_r.maquina_id, 'pasto_id', v_r.pasto_id, 'lote_pecuario_id', v_r.lote_pecuario_id,
                'retirado_por', v_quem, 'responsavel', v_quem,
                'origem_destino', 'Consumo Interno | requisição ' || left(p_id::text, 8),
                'data_movimentacao', (now() AT TIME ZONE 'America/Sao_Paulo')::date));
        END IF;
    END LOOP;
    IF v_rodada <= 0 THEN
        RAISE EXCEPTION 'Informe ao menos um item atendido ou recuse a requisição.';
    END IF;

    v_res := public.registrar_movimentacoes_estoque(v_payloads);
    IF NOT COALESCE((v_res ->> 'success')::boolean, FALSE) THEN
        RAISE EXCEPTION '%', COALESCE(v_res ->> 'error', 'erro ao registrar as saídas');
    END IF;
    UPDATE requisicoes_estoque
       SET status = CASE WHEN v_atendido >= v_total THEN 'ATENDIDA' ELSE 'PARCIAL' END,
           itens = v_novos, atendida_por = auth.uid(), atendida_em = now(), deposito_id = p_deposito_id
     WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'requisicao_id', p_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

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
  v_tipo_comprador text;
  v_div jsonb := '[]'::jsonb;
  v_aceita boolean := coalesce(p_nota->>'aceitar_divergencias', '') = 'true';
  v_chave text := nullif(btrim(coalesce(p_nota->>'chave_xml', '')), '');
  v_ret record;
  v_venc_ret date;
  v_soma_parc numeric := 0;
  v_esperado numeric;
  v_aviso_parc jsonb;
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

  -- PCT-25 (COM-16): chave de acesso com 44 dígitos e sem repetição na empresa
  if v_chave is not null then
    if v_chave !~ '^[0-9]{44}$' then
      raise exception 'CHAVE_INVALIDA: a chave de acesso deve ter 44 dígitos.';
    end if;
    if exists (select 1 from notas_entrada where tenant_id = p_tenant_id and chave_xml = v_chave) then
      raise exception 'NOTA_DUPLICADA: a chave de acesso % já foi lançada.', v_chave;
    end if;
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

  -- PCT-25 (COM-05): com pedido vinculado, a nota é conferida contra ele (preço, quantidade, produto
  -- fora do pedido, frete). Divergência só passa com 'aceitar_divergencias' e a ação aprovar de compras.
  if v_pedido is not null then
    v_div := public.fn_conferir_nota_pedido(p_tenant_id, v_pedido, p_itens, v_frete, null);
    if jsonb_array_length(v_div) > 0 then
      if not (v_aceita and fn_pode_modulo('compras', 'approve')) then
        raise exception 'DIVERGENCIA_PEDIDO: %', public.fn_divergencias_texto(v_div);
      end if;
    end if;
  end if;

  -- PCT-25 (COM-17): pessoa física não retém tributo federal na contratação de serviço
  if coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0) + coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0)
     + coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0) + coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0)
     + coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0) > 0 then
    select tipo_pessoa into v_tipo_comprador from tenant_config_fiscal where tenant_id = p_tenant_id;
    if coalesce(v_tipo_comprador, '') = 'PF' then
      raise exception 'RETENCAO_PF: pessoa física não retém tributos federais na contratação de serviço.';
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
    -- PCT-25 (COM-18): sub-rogação é do adquirente pessoa jurídica; comprador PF ou sem configuração não retém
    select tipo_pessoa into v_tipo_comprador from tenant_config_fiscal where tenant_id = p_tenant_id;
    if coalesce(v_tipo_comprador, '') <> 'PJ' then
      raise exception 'FUNRURAL_COMPRADOR_PF: a retenção do Funrural é obrigação do adquirente pessoa jurídica. Confira o tipo de pessoa em Administração > Configuração fiscal.';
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

  -- PCT-16: a categoria financeira escolhida precisa ser desta empresa
  if nullif(p_nota->>'categoria_id', '') is not null and not exists (
    select 1 from categorias_sistema c where c.id = (p_nota->>'categoria_id')::uuid and c.tenant_id = p_tenant_id and c.modulo = 'financeiro'
  ) then
    raise exception 'Categoria financeira inválida para esta empresa.';
  end if;

  insert into notas_entrada (
    id, tenant_id, fazenda_id, numero_nota, serie, fornecedor_id, data_emissao, data_entrada,
    valor_total, chave_xml, observacoes, modelo_fiscal, frete, outras_despesas, desconto, pedido_id, centro_custo,
    iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido, valor_liquido,
    funrural_aliquota, funrural_retido, categoria_id, impostos_xml, divergencias, divergencia_aceita_por
  ) values (
    v_nota_id, p_tenant_id, v_fazenda, v_numero, nullif(v_serie, ''), v_forn, v_emissao, v_entrada,
    v_total, v_chave, nullif(p_nota->>'observacoes', ''), v_modelo,
    v_frete, v_outras, v_desc_nota, v_pedido, nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''),
    coalesce(nullif(p_nota->>'iss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'valor_liquido', '')::numeric, v_total) - v_funrural,
    case when v_funrural > 0 then v_aliq else 0 end, v_funrural, nullif(p_nota->>'categoria_id', '')::uuid,
    -- Impostos destacados no XML (só valores numéricos conhecidos; ausente em nota lançada à mão).
    case when jsonb_typeof(p_nota->'impostos_xml') = 'object' then jsonb_strip_nulls(jsonb_build_object(
      'vICMS', nullif(p_nota->'impostos_xml'->>'vICMS', '')::numeric,
      'vST', nullif(p_nota->'impostos_xml'->>'vST', '')::numeric,
      'vIPI', nullif(p_nota->'impostos_xml'->>'vIPI', '')::numeric,
      'vPIS', nullif(p_nota->'impostos_xml'->>'vPIS', '')::numeric,
      'vCOFINS', nullif(p_nota->'impostos_xml'->>'vCOFINS', '')::numeric,
      'vCBS', nullif(p_nota->'impostos_xml'->>'vCBS', '')::numeric,
      'vIBS', nullif(p_nota->'impostos_xml'->>'vIBS', '')::numeric
    )) end,
    case when jsonb_array_length(v_div) > 0 then v_div end,
    case when jsonb_array_length(v_div) > 0 then auth.uid() end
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
         set custo_ultima_compra = v_custo,
             -- EST-31: o custo padrão é o que o cliente definiu; a compra só o preenche se estiver vazio
             custo_padrao = case when coalesce(custo_padrao, 0) = 0 then v_custo else custo_padrao end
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

  -- PCT-38/INT-30: confere a soma das parcelas do fornecedor com o valor líquido da nota (total menos retenções de
  -- serviço e Funrural). Só avisa: a tela mostra o aviso depois de lançar, nada é bloqueado.
  if jsonb_typeof(p_contas) = 'array' and jsonb_array_length(p_contas) > 0 then
    select coalesce(sum(nullif(c->>'valor_total', '')::numeric), 0) into v_soma_parc from jsonb_array_elements(p_contas) c;
    v_esperado := coalesce(nullif(p_nota->>'valor_liquido', '')::numeric, v_total) - v_funrural;
    if abs(v_soma_parc - v_esperado) > 0.05 then
      v_aviso_parc := jsonb_build_object('soma', round(v_soma_parc, 2), 'esperado', round(v_esperado, 2),
                                         'diferenca', round(v_soma_parc - v_esperado, 2));
    end if;
  end if;

  -- Títulos da retenção (obrigação do comprador com a Receita; vence dia 20 do mês seguinte).
  -- O valor retido é repartido na proporção legal 1,2 (INSS) : 0,1 (RAT) : 0,2 (SENAR); o último
  -- título absorve o arredondamento, então a soma é sempre exatamente v_funrural.
  if v_funrural > 0 then
    -- PCT-25 (COM-18): o SENAR é 0,2% da nota (ou toda a alíquota quando ela é menor); o resto divide em 12 : 1
    v_f_senar := least(round(v_total * least(v_aliq, 0.2) / 100, 2), v_funrural);
    v_f_inss := round((v_funrural - v_f_senar) * 12 / 13, 2);
    v_f_rat := v_funrural - v_f_senar - v_f_inss;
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

  -- PCT-25 (COM-17): cada retenção de serviço vira título a recolher (mesmo sem "gerar financeiro").
  -- IRRF, CSRF (PIS + COFINS + CSLL) e INSS vencem dia 20 do mês seguinte; o ISS, no dia configurado (padrão 10).
  for v_ret in
    select t.tipo, t.rotulo, t.valor, t.dia from (values
      ('ISS', 'ISS', coalesce(nullif(p_nota->>'iss_retido', '')::numeric, 0),
         coalesce((select (settings->>'iss_dia_vencimento')::int from tenants where id = p_tenant_id), 10)),
      ('IRRF', 'IRRF', coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0), 20),
      ('CSRF', 'CSRF (PIS/COFINS/CSLL)',
         coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0) + coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0)
           + coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0), 20),
      ('INSS', 'INSS', coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0), 20)
    ) as t(tipo, rotulo, valor, dia) where t.valor > 0
  loop
    v_venc_ret := (date_trunc('month', v_entrada) + interval '1 month' + make_interval(days => least(greatest(v_ret.dia, 1), 28) - 1))::date;
    perform public.fn_nota_entrada_gerar_titulo(
      p_tenant_id, v_nota_id, v_fazenda, null,
      v_ret.rotulo || ' retido - NF ' || v_numero || ' (recolher)', v_ret.valor, v_venc_ret,
      'Guia (DARF/GPS)', nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), v_ret.tipo
    );
  end loop;

  -- Nota lançada contra o pedido: recebido (tudo chegou) ou recebido parcial (falta quantidade).
  if v_pedido is not null then
    v_status_pedido := public.fn_pedido_recalcula_status(p_tenant_id, v_pedido);
  end if;

  return jsonb_build_object(
    'nota_id', v_nota_id,
    'pedido_status', v_status_pedido,
    'funrural_retido', v_funrural,
    'divergencias', v_div,
    'itens', v_n,
    -- diferença entre o total da nota e a soma dos itens + frete/despesas (impostos como IPI/ST
    -- do XML podem justificar); a tela avisa, não bloqueia.
    'divergencia', round(v_base + v_extras - v_total, 2),
    -- soma das parcelas x valor líquido da nota (null quando confere ou não há parcelas)
    'aviso_parcelas', v_aviso_parc
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_excluir_nota_entrada(p_tenant_id uuid, p_nota_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_nota record;
  v_prods uuid[];
  v_contas uuid[];
  v_pref text;
  v_mesmo_forn int;
  v_mesmo_num int;
  v_p uuid;
  v_c numeric;
  v_res jsonb;
  v_estornos int := 0;
begin /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zze.fazenda_id FROM public.notas_entrada zze WHERE zze.id = p_nota_id));

  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'delete'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode excluir notas fiscais de entrada.';
  end if;

  select * into v_nota from notas_entrada
   where id = p_nota_id and tenant_id = p_tenant_id for update;
  if not found then
    raise exception 'Nota fiscal não encontrada.';
  end if;

  -- PCT-38/INT-30: a nota que nasceu de uma compra de animais não tem itens de estoque; apagá-la aqui deixaria a
  -- compra de pé sem a nota. A compra cancelada já desfez seus efeitos, então a nota dela pode sair.
  if exists (
    select 1 from lotes_compra l
     where l.tenant_id = p_tenant_id and l.nota_entrada_id = p_nota_id and upper(coalesce(l.status, '')) <> 'CANCELADO'
  ) then
    raise exception 'NOTA_DE_COMPRA_DE_ANIMAIS: esta nota foi gerada por uma compra de animais. Para desfazê-la, exclua (ou cancele) a compra em Bovinocultura > Compras.'
      using errcode = '22023';
  end if;

  select array_agg(distinct produto_id) into v_prods
    from notas_entrada_itens where nota_id = p_nota_id and produto_id is not null;

  -- Parcelas: pelo vínculo; notas antigas (sem vínculo) pelo texto da descrição, só quando o
  -- número não se repete para o mesmo fornecedor.
  v_pref := 'NF ' || v_nota.numero_nota || ' - Parcela';
  select count(*) into v_mesmo_forn from notas_entrada n2
   where n2.tenant_id = p_tenant_id and n2.fornecedor_id is not distinct from v_nota.fornecedor_id
     and n2.numero_nota = v_nota.numero_nota;
  select array_agg(c.id) into v_contas from contas_pagar c
   where c.tenant_id = p_tenant_id
     and (
       c.nota_entrada_id = p_nota_id
       or (c.nota_entrada_id is null
           and c.fornecedor_id is not distinct from v_nota.fornecedor_id
           and left(c.descricao, length(v_pref)) = v_pref
           and v_mesmo_forn = 1)
     );

  if exists (
    select 1 from contas_pagar c where c.id = any(v_contas) and upper(coalesce(c.status, '')) = 'PAGO'
  ) then
    raise exception 'Não é possível excluir a nota: existem parcelas já pagas. Cancele o pagamento no financeiro primeiro.';
  end if;

  if exists (
    select 1 from adiantamentos_compensacoes c
     where c.tenant_id = p_tenant_id and c.titulo_tipo = 'PAGAR'
       and c.titulo_id = any(v_contas) and not c.estornada
  ) then
    raise exception 'NOTA_COM_COMPENSACAO: há adiantamento compensado nas parcelas desta nota. Estorne a compensação em Financeiro > Adiantamentos antes de excluir.'
      using errcode = '22023';
  end if;

  -- o estoque sai porque a nota está sendo excluída (INT-19)
  perform set_config('tauze.estorno_pelo_documento', '1', true);
  -- Estoque: contra-lançamento. Se já foi consumido, o servidor recusa e nada é excluído.
  v_res := estornar_movimentacoes_por_origem(
    p_tenant_id, 'Nota Fiscal ' || v_nota.numero_nota || ' #' || left(p_nota_id::text, 8), 'ENTRADA');
  v_estornos := coalesce((v_res->>'movimentacoes_estornadas')::int, 0);

  -- Formato antigo (sem o id na origem) só quando o número é único no tenant.
  select count(*) into v_mesmo_num from notas_entrada n2
   where n2.tenant_id = p_tenant_id and n2.numero_nota = v_nota.numero_nota;
  if v_mesmo_num <= 1 then
    v_res := estornar_movimentacoes_por_origem(
      p_tenant_id, 'Nota Fiscal ' || v_nota.numero_nota, 'ENTRADA');
    v_estornos := v_estornos + coalesce((v_res->>'movimentacoes_estornadas')::int, 0);
  end if;

  perform set_config('tauze.estorno_pelo_documento', '', true);

  delete from contas_pagar where id = any(v_contas) and tenant_id = p_tenant_id;
  delete from notas_entrada where id = p_nota_id and tenant_id = p_tenant_id;

  -- O pedido volta a "liberado" (sem notas) ou "recebido parcial", conforme o que restou.
  if v_nota.pedido_id is not null then
    perform public.fn_pedido_recalcula_status(p_tenant_id, v_nota.pedido_id);
  end if;

  -- "Custo da última compra" volta para a compra anterior (ou para o custo médio).
  foreach v_p in array coalesce(v_prods, '{}'::uuid[]) loop
    select i.custo_unitario_estoque into v_c
      from notas_entrada_itens i join notas_entrada n on n.id = i.nota_id
     where i.tenant_id = p_tenant_id and i.produto_id = v_p
     order by n.data_entrada desc nulls last, n.created_at desc
     limit 1;
    if v_c is null then
      select nullif(custo_medio, 0) into v_c from produtos where id = v_p and tenant_id = p_tenant_id;
    end if;
    if v_c is not null then
      update produtos set custo_ultima_compra = v_c
       where id = v_p and tenant_id = p_tenant_id;
    end if;
  end loop;

  return jsonb_build_object(
    'success', true,
    'movimentacoes_estornadas', v_estornos,
    'parcelas_removidas', coalesce(array_length(v_contas, 1), 0)
  );
end;
$function$;
