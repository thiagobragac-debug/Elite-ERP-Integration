-- Reforma tributária: guarda os impostos destacados em CADA item do XML (ICMS, ST, IPI, PIS, COFINS e,
-- se houver, CBS/IBS) em notas_entrada_itens.impostos_xml (jsonb; nulo em item lançado à mão).
-- Só informação para apurar crédito por produto/NCM: não altera custo, estoque nem financeiro.
-- RPC = cópia fiel da 20261214180000 com a coluna nova no insert dos itens.

alter table public.notas_entrada_itens add column if not exists impostos_xml jsonb;

-- Reforma tributária, fase 1: guarda os impostos destacados no XML da NF-e de entrada
-- (ICMS, ST, IPI, PIS, COFINS e, quando a nota já traz o grupo novo, CBS e IBS) em
-- notas_entrada.impostos_xml (jsonb, nulo em nota lançada à mão ou sem XML). Não altera custo,
-- estoque nem financeiro: é só informação para apurar crédito fiscal. Resto da RPC inalterado
-- (cópia fiel da versão 20261214120000).

alter table public.notas_entrada add column if not exists impostos_xml jsonb;

create or replace function public.rpc_registrar_nota_entrada(
  p_tenant_id uuid,
  p_nota jsonb,
  p_itens jsonb,
  p_contas jsonb default '[]'::jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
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
begin
  if not (
    auth_helpers.is_saas_admin()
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
    select status, fornecedor_id into v_ped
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
  end if;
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
      insert into contas_pagar (
        tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento,
        status, metodo_pagamento, nota_entrada_id, centro_custo
      ) values (
        p_tenant_id, v_fazenda, v_forn, v_conta->>'descricao',
        (v_conta->>'valor_total')::numeric, (v_conta->>'data_vencimento')::date,
        'PENDENTE', nullif(v_conta->>'metodo_pagamento', ''), v_nota_id,
        nullif(btrim(coalesce(p_nota->>'centro_custo', '')), '')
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
    insert into contas_pagar (
      tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento,
      status, metodo_pagamento, nota_entrada_id, centro_custo, tipo_retencao
    )
    select p_tenant_id, v_fazenda, null,
      t.rotulo || ' retido - NF ' || v_numero || ' (recolher à Receita)',
      t.valor,
      (date_trunc('month', v_entrada) + interval '1 month' + interval '19 days')::date,
      'PENDENTE', 'Guia (DARF/GPS)', v_nota_id,
      nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), t.tipo
    from (values
      ('FUNRURAL_INSS', 'Funrural INSS', v_f_inss),
      ('FUNRURAL_RAT', 'Funrural RAT', v_f_rat),
      ('FUNRURAL_SENAR', 'SENAR', v_f_senar)
    ) as t(tipo, rotulo, valor)
    where t.valor > 0;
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
$$;
