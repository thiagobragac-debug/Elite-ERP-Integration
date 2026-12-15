-- PCT-16 (FIN-08 = COM-07, INT-09, INT-10 = FRO-06): todo título automático nasce com categoria, data de emissão e
-- documento; posto, oficina e frete pagos na hora chegam ao Financeiro já baixados.
-- Funções reescritas a partir da definição VIVA de 15/12/2026. Aplicar: npx supabase db query --linked -f <este arquivo>
-- Compra de animais e acerto do romaneio já gravam emissão/documento/lote (PCT-15); emissão da nota de entrada, PCT-24.

ALTER TABLE public.notas_entrada ADD COLUMN IF NOT EXISTS categoria_id uuid REFERENCES public.categorias_sistema(id) ON DELETE SET NULL;
COMMENT ON COLUMN public.notas_entrada.categoria_id IS 'Categoria financeira escolhida na nota (PCT-16). Vazia: derivada do item de maior valor.';

-- Categoria financeira de um item de estoque: a ligada à categoria do produto; sem ela, pelo tipo do item.
CREATE OR REPLACE FUNCTION public.fn_categoria_financeira_do_produto(p_tenant uuid, p_produto uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE p record; v_nome text;
BEGIN
    SELECT COALESCE(pr.is_nutrition_feed, false) AS racao, COALESCE(pr.is_storable, true) AS estocavel, lower(COALESCE(pr.tipo, '')) AS tipo,
           lower(COALESCE(c.nome, '')) AS cat, COALESCE(s.categoria_financeira_id, c.categoria_financeira_id) AS fin
      INTO p
      FROM public.produtos pr
      LEFT JOIN public.categorias_sistema c ON c.id = pr.categoria_id
      LEFT JOIN public.categorias_sistema s ON s.id = pr.subcategoria_id
     WHERE pr.id = p_produto AND pr.tenant_id = p_tenant;
    IF NOT FOUND THEN
        RETURN public.fn_categoria_financeira(p_tenant, 'Insumos Agrícolas');
    END IF;
    IF p.fin IS NOT NULL AND EXISTS (SELECT 1 FROM public.categorias_sistema x WHERE x.id = p.fin AND x.tenant_id = p_tenant) THEN
        RETURN p.fin;
    END IF;
    v_nome := CASE
        WHEN NOT p.estocavel OR p.tipo LIKE 'servi%' THEN 'Serviços de Terceiros'
        WHEN p.racao OR p.cat ~ '(ração|rações|racao|racoes|nutri|suplement|mineral)' THEN 'Nutrição Animal'
        WHEN p.cat ~ '(vacina|medicament|veterin|sanid|hormôn|hormon)' THEN 'Sanidade Animal'
        WHEN p.cat ~ '(combust|lubrific|diesel)' THEN 'Combustível'
        WHEN p.cat ~ '(peça|peca|pneu|filtro)' THEN 'Manutenção de Frota'
        ELSE 'Insumos Agrícolas' END;
    RETURN public.fn_categoria_financeira(p_tenant, v_nome);
END $function$;
REVOKE ALL ON FUNCTION public.fn_categoria_financeira_do_produto(uuid, uuid) FROM PUBLIC, anon, authenticated;

-- Categoria dos títulos de uma nota de entrada: a escolhida na nota, senão a do item de maior valor.
CREATE OR REPLACE FUNCTION public.fn_nota_entrada_categoria(p_tenant uuid, p_nota uuid, p_retencao text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_cat uuid; v_prod uuid;
BEGIN
    IF p_retencao IS NOT NULL THEN
        RETURN public.fn_categoria_financeira(p_tenant, CASE WHEN p_retencao LIKE 'FUNRURAL%' THEN 'Funrural e SENAR' ELSE 'Impostos e Taxas' END);
    END IF;
    SELECT n.categoria_id INTO v_cat FROM public.notas_entrada n
      JOIN public.categorias_sistema c ON c.id = n.categoria_id AND c.tenant_id = p_tenant
     WHERE n.id = p_nota AND n.tenant_id = p_tenant;
    IF v_cat IS NOT NULL THEN RETURN v_cat; END IF;
    SELECT i.produto_id INTO v_prod FROM public.notas_entrada_itens i
     WHERE i.nota_id = p_nota AND i.tenant_id = p_tenant AND i.produto_id IS NOT NULL
     ORDER BY i.valor_total DESC, i.id LIMIT 1;
    IF v_prod IS NULL THEN RETURN NULL; END IF;
    RETURN public.fn_categoria_financeira_do_produto(p_tenant, v_prod);
END $function$;
REVOKE ALL ON FUNCTION public.fn_nota_entrada_categoria(uuid, uuid, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.fn_nota_entrada_gerar_titulo(p_tenant_id uuid, p_nota_id uuid, p_fazenda_id uuid, p_fornecedor_id uuid, p_descricao text, p_valor numeric, p_vencimento date, p_metodo text, p_centro_custo text, p_tipo_retencao text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_nota record;
  v_doc text;
  v_num integer := 1;
begin
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode lançar notas fiscais de entrada.';
  end if;
  select numero_nota, serie, data_emissao, data_entrada into v_nota
    from notas_entrada where id = p_nota_id and tenant_id = p_tenant_id;
  if not found then
    raise exception 'Nota de entrada não encontrada nesta empresa.';
  end if;
  v_doc := nullif(btrim(coalesce(v_nota.numero_nota, '')), '');
  if v_doc is not null and nullif(btrim(coalesce(v_nota.serie, '')), '') is not null then
    v_doc := v_doc || '/' || btrim(v_nota.serie);
  end if;

  -- Parcelas do fornecedor numeram em sequência (1 de n); cada retenção é um título único (1 de 1).
  if p_tipo_retencao is null then
    select count(*) + 1 into v_num from contas_pagar
     where nota_entrada_id = p_nota_id and tenant_id = p_tenant_id and tipo_retencao is null;
  end if;

  insert into contas_pagar (
    tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento,
    status, metodo_pagamento, nota_entrada_id, centro_custo, tipo_retencao,
    data_emissao, documento, parcela_num, parcela_total, grupo_parcelas, categoria_id
  ) values (
    p_tenant_id, p_fazenda_id, p_fornecedor_id, p_descricao, p_valor, p_vencimento,
    'PENDENTE', p_metodo, p_nota_id, p_centro_custo, p_tipo_retencao,
    coalesce(v_nota.data_emissao, v_nota.data_entrada), v_doc, v_num,
    case when p_tipo_retencao is null then v_num else 1 end,
    case when p_tipo_retencao is null then p_nota_id end,
    public.fn_nota_entrada_categoria(p_tenant_id, p_nota_id, p_tipo_retencao)
  );

  -- O total de parcelas só se conhece ao lançar a última: atualiza as irmãs.
  if p_tipo_retencao is null then
    update contas_pagar set parcela_total = v_num
     where nota_entrada_id = p_nota_id and tenant_id = p_tenant_id and tipo_retencao is null;
  end if;
end;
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
    funrural_aliquota, funrural_retido, categoria_id, impostos_xml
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
$function$;

CREATE OR REPLACE FUNCTION public.registrar_nota_saida(p_nota jsonb, p_itens jsonb DEFAULT '[]'::jsonb, p_titulos jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := (p_nota->>'tenant_id')::uuid;
    v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
    v_num     text := nullif(trim(p_nota->>'numero_nota'), '');
    v_id      uuid;
    v_origem  text;
    v_romaneio uuid := nullif(p_nota->>'romaneio_id', '')::uuid;
    v_pedido  uuid := nullif(p_nota->>'pedido_id', '')::uuid;
    v_total_titulos numeric := 0;
    v_cred    jsonb;
    v_ped_ok  boolean := false;
    v_n       int;
    v_rom     public.romaneios%ROWTYPE;
    v_pnum    text;
    v_cat     uuid;
    v_grupo   uuid := gen_random_uuid();
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL OR (v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar notas de saída.' USING ERRCODE = '42501';
    END IF;
    -- Sem a RLS, tudo que vem no payload precisa ser do tenant da sessão.
    IF v_fazenda IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = v_fazenda AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda inválida para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.parceiros c WHERE c.id = (p_nota->>'cliente_id')::uuid AND c.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Cliente inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_romaneio IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio AND r.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Romaneio inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_pedido IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Pedido inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF nullif(p_nota->>'contrato_id', '') IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.contratos k WHERE k.id = (p_nota->>'contrato_id')::uuid AND k.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Contrato inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
                WHERE (nullif(i->>'produto_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.produtos pr WHERE pr.id = (i->>'produto_id')::uuid AND pr.tenant_id = v_tenant))
                   OR (nullif(i->>'deposito_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.depositos dp WHERE dp.id = (i->>'deposito_id')::uuid AND dp.tenant_id = v_tenant))) THEN
        RAISE EXCEPTION 'Produto ou depósito inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;

    PERFORM public.validar_cliente_para_venda((p_nota->>'cliente_id')::uuid);
    IF v_num IS NULL THEN
        v_num := public.proximo_numero_documento(v_tenant, 'nota_saida');
    END IF;

    IF EXISTS (SELECT 1 FROM public.notas_saida
                WHERE tenant_id = v_tenant AND cliente_id = (p_nota->>'cliente_id')::uuid
                  AND numero_nota = v_num AND coalesce(serie, '') = coalesce(p_nota->>'serie', '')
                  AND coalesce(modelo_fiscal, '') = coalesce(p_nota->>'modelo_fiscal', '')
                  AND status <> 'canceled') THEN
        RAISE EXCEPTION 'Já existe uma nota com o número %, série % e modelo % para este cliente.',
            v_num, coalesce(nullif(p_nota->>'serie', ''), 's/n'), coalesce(p_nota->>'modelo_fiscal', '');
    END IF;

    -- Limite de crédito: só vale para o que vai a prazo (título com vencimento futuro).
    SELECT COALESCE(SUM((t->>'valor_total')::numeric) FILTER (WHERE (t->>'data_vencimento')::date > CURRENT_DATE), 0)
      INTO v_total_titulos FROM jsonb_array_elements(p_titulos) t;
    IF v_total_titulos > 0 AND v_romaneio IS NULL THEN
        v_cred := public.verificar_credito_cliente((p_nota->>'cliente_id')::uuid, v_total_titulos);
        IF (v_cred->>'excede')::boolean THEN
            RAISE EXCEPTION 'Limite de crédito excedido: limite R$ %, em aberto R$ %, parcelas a prazo desta nota R$ %. Ajuste o limite do cliente ou receba à vista.',
                public.fmt_brl((v_cred->>'limite')::numeric),
                public.fmt_brl((v_cred->>'em_aberto')::numeric),
                public.fmt_brl((v_cred->>'novo')::numeric);
        END IF;
    END IF;

    INSERT INTO public.notas_saida (
        numero_nota, serie, cliente_id, natureza_operacao, data_emissao, valor_total, transportadora,
        observacoes, status, iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido,
        valor_liquido, modelo_fiscal, pedido_id, romaneio_id, funrural_retido, contrato_id, tenant_id, fazenda_id)
    SELECT v_num, r.serie, r.cliente_id, r.natureza_operacao, COALESCE(r.data_emissao, CURRENT_DATE),
           r.valor_total, r.transportadora, r.observacoes, COALESCE(r.status, 'authorized'),
           COALESCE(r.iss_retido, 0), COALESCE(r.irrf_retido, 0), COALESCE(r.csll_retido, 0),
           COALESCE(r.pis_retido, 0), COALESCE(r.cofins_retido, 0), COALESCE(r.inss_retido, 0),
           COALESCE(r.valor_liquido, 0), COALESCE(r.modelo_fiscal, '55'), r.pedido_id, r.romaneio_id,
           COALESCE(r.funrural_retido, 0), r.contrato_id, r.tenant_id, r.fazenda_id
      FROM jsonb_populate_record(null::public.notas_saida, p_nota) r
    RETURNING id INTO v_id;

    v_origem := 'Nota Fiscal Saída ' || v_num || ' #' || left(v_id::text, 8);

    IF v_romaneio IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.romaneios WHERE id = v_romaneio AND nullif(trim(coalesce(gta_numero, '')), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O romaneio não tem GTA: informe o número da GTA no romaneio antes de emitir a nota.';
        END IF;
        -- O título nasceu no acerto do romaneio: a nota só se liga a ele.
        UPDATE public.contas_receber SET nota_saida_id = v_id
         WHERE tenant_id = v_tenant AND romaneio_id = v_romaneio;

        -- A venda de animais também ganha o pedido (entregue), para a cadeia
        -- Pedido -> Nota -> Título aparecer completa em Vendas. Se o perfil não puder criar
        -- pedidos, a nota segue sem ele.
        IF v_pedido IS NULL THEN
            BEGIN
                SELECT * INTO v_rom FROM public.romaneios WHERE id = v_romaneio;
                v_pnum := public.proximo_numero_documento(v_tenant, 'pedido_venda');
                INSERT INTO public.pedidos_venda (numero_pedido, cliente_id, quantidade, unidade, valor_total,
                        data_pedido, status, placa_veiculo, numero_gta, observacoes, romaneio_id, tenant_id, fazenda_id)
                VALUES (v_pnum, (p_nota->>'cliente_id')::uuid, v_rom.animais_qtd, 'cab', (p_nota->>'valor_total')::numeric,
                        COALESCE(v_rom.data, CURRENT_DATE), 'delivered', v_rom.placa, v_rom.gta_numero,
                        'Gerado do romaneio ' || v_rom.codigo, v_romaneio, v_tenant, v_fazenda)
                RETURNING id INTO v_pedido;
                -- Item do pedido na unidade em que o acerto foi fechado (@ de carcaça, kg vivo ou cabeça),
                -- com o rendimento no texto: o pedido conta a venda como ela aconteceu.
                INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, descricao, quantidade, unidade,
                                                        preco_unitario, desconto, total)
                SELECT v_tenant, v_pedido,
                       'Animais - romaneio ' || v_rom.codigo || ': ' || COALESCE(v_rom.animais_qtd, 0) || ' cab.'
                       || CASE WHEN v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0
                               THEN ', ' || round(v_rom.peso_carcaca_kg) || ' kg de carcaça'
                                    || COALESCE(', rendimento ' || round(v_rom.rendimento_real_pct, 1) || '%', '')
                               WHEN v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0
                               THEN ', ' || round(v_rom.peso_vivo_acerto_kg) || ' kg vivos'
                               ELSE '' END,
                       x.q, x.u, x.pr, 0, (p_nota->>'valor_total')::numeric
                  FROM LATERAL (
                       SELECT CASE
                                WHEN v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0
                                    THEN round(v_rom.peso_carcaca_kg / 15, 3)
                                WHEN v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0
                                    THEN v_rom.peso_vivo_acerto_kg
                                ELSE GREATEST(COALESCE(v_rom.animais_qtd, 1), 1)::numeric END AS q,
                              CASE
                                WHEN v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0 THEN '@'
                                WHEN v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0 THEN 'kg'
                                ELSE 'cab' END AS u,
                              CASE
                                WHEN v_rom.acerto_base IN ('CARCACA', 'PESO_VIVO') AND COALESCE(v_rom.preco_acerto, 0) > 0
                                     AND ((v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0)
                                          OR (v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0))
                                    THEN v_rom.preco_acerto
                                ELSE round((p_nota->>'valor_total')::numeric / GREATEST(COALESCE(v_rom.animais_qtd, 1), 1), 2) END AS pr
                  ) x;
                UPDATE public.notas_saida SET pedido_id = v_pedido WHERE id = v_id;
            EXCEPTION WHEN OTHERS THEN
                v_pedido := NULL;
            END;
        END IF;
    ELSE
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, ncm,
                                              quantidade, unidade, preco_unitario, desconto, despesa_adicional, total)
        SELECT v_tenant, v_id, nullif(i->>'produto_id', '')::uuid, nullif(i->>'deposito_id', '')::uuid,
               i->>'descricao', i->>'ncm', (i->>'quantidade')::numeric, i->>'unidade',
               COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
               COALESCE((i->>'despesa_adicional')::numeric, 0), COALESCE((i->>'total')::numeric, 0)
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0;

        -- Baixa de estoque (o razão recusa saldo insuficiente e aborta tudo).
        INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, tipo, quantidade,
                data_movimentacao, origem_destino, responsavel, deposito_id, custo_unitario, origem)
        SELECT v_tenant, v_fazenda, (i->>'produto_id')::uuid, 'SAIDA',
               (i->>'quantidade')::numeric * COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               COALESCE((p_nota->>'data_emissao')::date, CURRENT_DATE), v_origem, 'Sistema',
               nullif(i->>'deposito_id', '')::uuid,
               COALESCE((i->>'preco_unitario')::numeric, 0) / COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               'VENDA'
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0
           AND COALESCE((i->>'is_storable')::boolean, false);

        -- PCT-16 (FIN-08): categoria de receita ligada à categoria do produto de maior valor; sem ela, Receita Operacional.
        SELECT COALESCE(s.categoria_financeira_id, c.categoria_financeira_id) INTO v_cat
          FROM public.notas_saida_itens i
          JOIN public.produtos pr ON pr.id = i.produto_id
          LEFT JOIN public.categorias_sistema c ON c.id = pr.categoria_id
          LEFT JOIN public.categorias_sistema s ON s.id = pr.subcategoria_id
         WHERE i.nota_id = v_id ORDER BY i.total DESC, i.id LIMIT 1;
        -- a mesma ligação serve à compra: aqui só vale se for categoria de receita
        IF v_cat IS NULL OR NOT EXISTS (SELECT 1 FROM public.categorias_sistema x
                                         WHERE x.id = v_cat AND x.tenant_id = v_tenant AND x.tipo_financeiro = 'RECEITA') THEN
            v_cat := public.fn_categoria_financeira(v_tenant, 'Receita Operacional', '#10b981');
        END IF;

        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, nota_saida_id,
                valor_total, data_vencimento, status, metodo_recebimento,
                categoria_id, data_emissao, documento, parcela_num, parcela_total, grupo_parcelas)
        SELECT v_tenant, v_fazenda, (p_nota->>'cliente_id')::uuid, 'NF Saída ' || v_num || ' - ' || COALESCE(t->>'descricao', 'Parcela'), v_id,
               (t->>'valor_total')::numeric, (t->>'data_vencimento')::date, 'PENDENTE',
               COALESCE(t->>'metodo_recebimento', 'Boleto'),
               v_cat, COALESCE(nullif(p_nota->>'data_emissao', '')::date, CURRENT_DATE),
               v_num || COALESCE('/' || nullif(btrim(p_nota->>'serie'), ''), ''), x.ord::int,
               jsonb_array_length(p_titulos), v_grupo
          FROM jsonb_array_elements(p_titulos) WITH ORDINALITY AS x(t, ord);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> jsonb_array_length(COALESCE(p_titulos, '[]'::jsonb)) THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não foram todos gravados (%/%).', v_n, jsonb_array_length(p_titulos);
        END IF;
    END IF;

    -- Nota de um pedido: o pedido passa a entregue (se o perfil puder alterá-lo).
    IF v_pedido IS NOT NULL THEN
        UPDATE public.pedidos_venda SET status = 'delivered'
         WHERE id = v_pedido AND tenant_id = v_tenant AND status = 'pending';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_ped_ok := v_n > 0 OR NOT EXISTS (SELECT 1 FROM public.pedidos_venda WHERE id = v_pedido AND status = 'pending');
    ELSE
        v_ped_ok := true;
    END IF;

    RETURN jsonb_build_object('id', v_id, 'numero_nota', v_num, 'pedido_atualizado', v_ped_ok);
END
$function$;

CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha_nova(p_linha_id uuid, p_descricao text, p_categoria_id uuid, p_fazenda_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    v_id     uuid;
    v_desc   text := btrim(COALESCE(p_descricao, ''));
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_desc = '' THEN
        RAISE EXCEPTION 'Informe a descrição do lançamento.' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.fazendas WHERE id = p_fazenda_id AND tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Selecione a fazenda do lançamento.' USING ERRCODE = '22023';
    END IF;
    IF p_categoria_id IS NOT NULL THEN
        PERFORM 1 FROM public.categorias_sistema WHERE id = p_categoria_id AND tenant_id = v_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Categoria inválida.' USING ERRCODE = '22023';
        END IF;
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento do extrato não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF l.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Este lançamento do extrato já está %.', lower(l.status) USING ERRCODE = '22023';
    END IF;

    IF l.valor < 0 THEN
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, metodo_pagamento, data_emissao)
        VALUES (v_tenant, p_fazenda_id, left(v_desc, 200), abs(l.valor), l.data, 'PENDENTE', p_categoria_id, 'Débito em conta', l.data)
        RETURNING id INTO v_id;
    ELSE
        INSERT INTO public.contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, metodo_recebimento, data_emissao)
        VALUES (v_tenant, p_fazenda_id, left(v_desc, 200), l.valor, l.data, 'PENDENTE', p_categoria_id, 'Crédito em conta', l.data)
        RETURNING id INTO v_id;
    END IF;

    PERFORM public.financeiro_conciliar_linha(p_linha_id, v_id, false);
    UPDATE public.extrato_linhas SET titulo_criado = true WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'titulo_id', v_id);
END $function$;

CREATE OR REPLACE FUNCTION public.financeiro_contratar_financiamento(p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_desc   text := btrim(COALESCE(p_dados->>'descricao', ''));
    v_tipo   text := upper(COALESCE(p_dados->>'tipo', ''));
    v_sis    text := upper(COALESCE(p_dados->>'sistema', ''));
    v_valor  numeric := round(COALESCE((p_dados->>'valor')::numeric, 0), 2);
    v_ano    numeric := COALESCE((p_dados->>'taxa_juros_ano')::numeric, -1);
    v_n      int := COALESCE((p_dados->>'num_parcelas')::int, 0);
    v_dc     date := (p_dados->>'data_contratacao')::date;
    v_pv     date := (p_dados->>'primeiro_vencimento')::date;
    v_faz    uuid := NULLIF(p_dados->>'fazenda_id', '')::uuid;
    v_conta  uuid := NULLIF(p_dados->>'conta_bancaria_id', '')::uuid;
    v_i      numeric;           -- taxa mensal equivalente
    v_m0     int;               -- meses da contratação ao 1º vencimento
    v_saldo  numeric;
    v_amort  numeric;
    v_juros  numeric;
    v_pmt    numeric;
    v_parc   numeric;
    v_acum   numeric := 0;
    v_fin    uuid;
    v_cat    uuid;
    k        int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode contratar crédito no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_desc = '' OR v_tipo NOT IN ('CUSTEIO', 'INVESTIMENTO', 'CPR', 'OUTRO') OR v_sis NOT IN ('SAC', 'PRICE', 'BULLET') THEN
        RAISE EXCEPTION 'Informe descrição, tipo e sistema de amortização.' USING ERRCODE = '22023';
    END IF;
    IF v_valor <= 0 OR v_ano < 0 OR v_ano > 200 OR v_n < 1 OR v_n > 240 OR v_dc IS NULL OR v_pv IS NULL THEN
        RAISE EXCEPTION 'Valor, taxa, número de parcelas e datas são obrigatórios e devem ser válidos.' USING ERRCODE = '22023';
    END IF;
    IF v_pv <= v_dc THEN
        RAISE EXCEPTION 'O primeiro vencimento deve ser depois da contratação.' USING ERRCODE = '22023';
    END IF;
    IF v_sis = 'BULLET' THEN v_n := 1; END IF;
    PERFORM 1 FROM public.fazendas WHERE id = v_faz AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a fazenda do contrato.' USING ERRCODE = '22023'; END IF;
    IF v_conta IS NOT NULL THEN
        PERFORM 1 FROM public.contas_bancarias WHERE id = v_conta AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Conta bancária inválida.' USING ERRCODE = '22023'; END IF;
    END IF;

    v_i  := power(1 + v_ano / 100, 1.0 / 12) - 1;
    v_m0 := greatest(1, (extract(year FROM age(v_pv, v_dc)) * 12 + extract(month FROM age(v_pv, v_dc)))::int);
    v_saldo := round(v_valor * power(1 + v_i, v_m0 - 1), 2);   -- capitaliza os juros da carência
    v_pmt := CASE WHEN v_sis = 'PRICE' AND v_i > 0 THEN round(v_saldo * v_i / (1 - power(1 + v_i, -v_n)), 2)
                  WHEN v_sis = 'PRICE' THEN round(v_saldo / v_n, 2) END;
    v_amort := round(v_saldo / v_n, 2);

    INSERT INTO public.financiamentos (tenant_id, fazenda_id, descricao, tipo, instituicao, valor, taxa_juros_ano, sistema,
                                       data_contratacao, primeiro_vencimento, num_parcelas, conta_bancaria_id)
    VALUES (v_tenant, v_faz, v_desc, v_tipo, NULLIF(btrim(COALESCE(p_dados->>'instituicao', '')), ''), v_valor, v_ano, v_sis,
            v_dc, v_pv, v_n, v_conta)
    RETURNING id INTO v_fin;
    v_cat := public.fn_categoria_financeira(v_tenant, 'Financiamentos', '#7c3aed');

    FOR k IN 1..v_n LOOP
        v_juros := round(v_saldo * v_i, 2);
        IF v_sis = 'BULLET' THEN
            v_parc := round(v_saldo * power(1 + v_i, 1) , 2);       -- principal capitalizado + juros do último mês
            v_amort := v_saldo;
        ELSIF v_sis = 'SAC' THEN
            IF k = v_n THEN v_amort := v_saldo; END IF;               -- última: zera o saldo
            v_parc := v_amort + v_juros;
        ELSE
            IF k = v_n THEN v_amort := v_saldo; v_parc := v_amort + v_juros; ELSE v_parc := v_pmt; v_amort := v_pmt - v_juros; END IF;
        END IF;
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id,
                                         metodo_pagamento, centro_custo, financiamento_id, parcela_num, parcela_total, data_emissao, grupo_parcelas)
        VALUES (v_tenant, v_faz, left(v_desc, 170) || ' — parcela ' || k || '/' || v_n, v_parc,
                (v_pv + make_interval(months => k - 1))::date, 'PENDENTE', v_cat, 'Débito em conta', 'administrativo', v_fin, k, v_n, v_dc, v_fin);
        v_acum := v_acum + v_parc;
        v_saldo := round(v_saldo - v_amort, 2);
    END LOOP;
    UPDATE public.financiamentos SET total_a_pagar = round(v_acum, 2) WHERE id = v_fin;

    IF v_conta IS NOT NULL THEN
        -- liberação do crédito entra no extrato da conta como ajuste identificado
        PERFORM set_config('app.fin_saldo', '1', true);
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem)
        VALUES (v_tenant, v_conta, LEAST(v_dc, v_hoje), 'CREDITO', v_valor, left('Liberação de crédito: ' || v_desc, 300), 'AJUSTE');
        UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + v_valor, 2) WHERE id = v_conta;
        PERFORM set_config('app.fin_saldo', '', true);
    END IF;
    RETURN jsonb_build_object('financiamento_id', v_fin, 'parcelas', v_n, 'total_a_pagar', round(v_acum, 2),
                              'juros_totais', round(v_acum - v_valor, 2));
END $function$;

-- ── Frota ──
-- A categoria passa a ser criada quando não existe (antes o título ficava sem categoria).
CREATE OR REPLACE FUNCTION public.fn_frota_categoria_financeira(p_tenant uuid, p_nome text)
RETURNS uuid LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_id uuid;
BEGIN
    SELECT c.id INTO v_id FROM public.categorias_sistema c
     WHERE c.tenant_id = p_tenant AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(btrim(p_nome))
     ORDER BY c.is_active DESC NULLS LAST, c.id LIMIT 1;
    RETURN COALESCE(v_id, public.fn_categoria_financeira(p_tenant, p_nome));
END $function$;

DROP FUNCTION IF EXISTS public.fn_frota_titulo_grava(uuid, uuid, uuid, uuid, text, numeric, date, text, uuid, text);
CREATE OR REPLACE FUNCTION public.fn_frota_titulo_grava(p_conta_id uuid, p_tenant uuid, p_fazenda uuid, p_fornecedor uuid, p_descricao text, p_valor numeric, p_vencimento date, p_metodo text, p_categoria uuid, p_centro text, p_documento text DEFAULT NULL::text, p_emissao date DEFAULT NULL::date, p_lote uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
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
        SELECT c.status INTO v_status FROM public.contas_pagar c
         WHERE c.id = p_conta_id AND c.tenant_id = p_tenant FOR UPDATE;
        IF FOUND THEN
            IF upper(COALESCE(v_status, '')) = 'PAGO' THEN
                RAISE EXCEPTION 'A conta a pagar deste documento já foi paga. Estorne o pagamento no Financeiro para alterá-la.'
                    USING ERRCODE = '22023';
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
REVOKE ALL ON FUNCTION public.fn_frota_titulo_grava(uuid, uuid, uuid, uuid, text, numeric, date, text, uuid, text, text, date, uuid) FROM PUBLIC, anon, authenticated;

DROP FUNCTION IF EXISTS public.fn_frota_recebivel_grava(uuid, uuid, uuid, uuid, text, numeric, date, uuid, text);
CREATE OR REPLACE FUNCTION public.fn_frota_recebivel_grava(p_conta_id uuid, p_tenant uuid, p_fazenda uuid, p_cliente uuid, p_descricao text, p_valor numeric, p_vencimento date, p_categoria uuid, p_centro text, p_documento text DEFAULT NULL::text, p_emissao date DEFAULT NULL::date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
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
        SELECT c.status INTO v_status FROM public.contas_receber c
         WHERE c.id = p_conta_id AND c.tenant_id = p_tenant FOR UPDATE;
        IF FOUND THEN
            IF upper(COALESCE(v_status, '')) = 'RECEBIDO' THEN
                RAISE EXCEPTION 'A conta a receber deste frete já foi recebida. Estorne o recebimento no Financeiro para alterá-la.'
                    USING ERRCODE = '22023';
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
REVOKE ALL ON FUNCTION public.fn_frota_recebivel_grava(uuid, uuid, uuid, uuid, text, numeric, date, uuid, text, text, date) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.gerar_conta_pagar_abastecimento(p_id uuid, p_tenant_id uuid, p_vencimento date, p_metodo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ab record;
    v_maquina text;
    v_conta uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para gerar conta a pagar de abastecimento.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    SELECT a.* INTO v_ab FROM public.abastecimentos a
     WHERE a.id = p_id AND a.tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Abastecimento não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF COALESCE(v_ab.is_interno, TRUE) THEN
        RAISE EXCEPTION 'Abastecimento na bomba interna não gera conta a pagar: o combustível já foi pago na compra.' USING ERRCODE = '22023';
    END IF;
    IF v_ab.fornecedor_id IS NULL THEN
        RAISE EXCEPTION 'Informe o posto (fornecedor) do abastecimento para gerar a conta a pagar.' USING ERRCODE = '22023';
    END IF;
    SELECT m.nome INTO v_maquina FROM public.maquinas m WHERE m.id = v_ab.maquina_id;

    v_conta := public.fn_frota_titulo_grava(
        v_ab.conta_pagar_id, p_tenant_id, v_ab.fazenda_id, v_ab.fornecedor_id,
        left('Abastecimento — ' || COALESCE(v_maquina, 'máquina') || ' — '
             || public.fn_frota_num(v_ab.litros) || ' L'
             || COALESCE(' de ' || NULLIF(btrim(v_ab.tipo_combustivel), ''), '')
             || COALESCE(' — recibo ' || NULLIF(btrim(v_ab.numero_recibo), ''), ''), 200),
        v_ab.valor_total, p_vencimento, NULLIF(btrim(COALESCE(p_metodo, '')), ''),
        public.fn_frota_categoria_financeira(p_tenant_id, 'Combustível'),
        'Frota: ' || COALESCE(v_maquina, 'máquina'),
        NULLIF(btrim(COALESCE(v_ab.numero_recibo, '')), ''), v_ab.data);

    UPDATE public.abastecimentos SET conta_pagar_id = v_conta WHERE id = p_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object('success', true, 'conta_pagar_id', v_conta, 'valor', round(COALESCE(v_ab.valor_total, 0), 2));
END;
$function$;

-- A tela grava só a data (meia-noite UTC); lançamento automático grava o instante. O dia certo depende de qual é.
CREATE OR REPLACE FUNCTION public.fn_os_data_conclusao(p_fim timestamptz)
RETURNS date LANGUAGE sql IMMUTABLE SET search_path TO 'public' AS $function$
    SELECT CASE WHEN (p_fim AT TIME ZONE 'UTC')::time = '00:00' THEN (p_fim AT TIME ZONE 'UTC')::date
                ELSE (p_fim AT TIME ZONE 'America/Sao_Paulo')::date END
$function$;

DROP FUNCTION IF EXISTS public.gerar_conta_pagar_manutencao(uuid, uuid, uuid, date, text);
CREATE OR REPLACE FUNCTION public.gerar_conta_pagar_manutencao(p_id uuid, p_tenant_id uuid, p_fornecedor_id uuid, p_vencimento date, p_metodo text DEFAULT NULL::text, p_documento text DEFAULT NULL::text, p_conta_bancaria uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_os record;
    v_maquina text;
    v_valor numeric;
    v_conta uuid;
    v_data date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_manutencao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para gerar conta a pagar de ordem de serviço.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    SELECT o.* INTO v_os FROM public.manutencao_frota o
     WHERE o.id = p_id AND o.tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF v_os.status = 'cancelled' THEN
        RAISE EXCEPTION 'Ordem de serviço cancelada não gera conta a pagar.' USING ERRCODE = '22023';
    END IF;

    v_valor := COALESCE(v_os.custo_pecas_externas, 0) + COALESCE(v_os.custo_mao_obra, 0);
    IF v_valor <= 0 THEN
        RAISE EXCEPTION 'Esta OS não tem peças/serviços de fora nem mão de obra a pagar. (As peças do almoxarifado já foram pagas na compra.)'
            USING ERRCODE = '22023';
    END IF;
    SELECT m.nome INTO v_maquina FROM public.maquinas m WHERE m.id = v_os.maquina_id;

    v_data := COALESCE(public.fn_os_data_conclusao(v_os.data_fim), v_os.data_inicio);
    v_conta := public.fn_frota_titulo_grava(
        v_os.conta_pagar_id, p_tenant_id, v_os.fazenda_id, p_fornecedor_id,
        left('Manutenção ' || v_os.tipo || ' — ' || COALESCE(v_maquina, 'máquina')
             || COALESCE(' — ' || NULLIF(btrim(v_os.descricao), ''), ''), 200),
        v_valor, CASE WHEN p_conta_bancaria IS NULL THEN p_vencimento ELSE v_data END, NULLIF(btrim(COALESCE(p_metodo, '')), ''),
        public.fn_frota_categoria_financeira(p_tenant_id, 'Manutenção de Frota'),
        'Frota: ' || COALESCE(v_maquina, 'máquina'), NULLIF(btrim(COALESCE(p_documento, '')), ''), v_data);

    UPDATE public.manutencao_frota SET fornecedor_id = p_fornecedor_id, conta_pagar_id = v_conta
     WHERE id = p_id AND tenant_id = p_tenant_id;

    -- paga no balcão: já sai da conta bancária/caixa escolhida (exige financeiro:write)
    IF p_conta_bancaria IS NOT NULL THEN
        PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[v_conta], p_conta_bancaria, v_data, 0, 0);
    END IF;

    RETURN jsonb_build_object('success', true, 'conta_pagar_id', v_conta, 'valor', round(v_valor, 2));
END;
$function$;
REVOKE ALL ON FUNCTION public.gerar_conta_pagar_manutencao(uuid, uuid, uuid, date, text, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.gerar_conta_pagar_manutencao(uuid, uuid, uuid, date, text, text, uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.concluir_manutencao_frota(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_id uuid := NULLIF(payload->>'id', '')::uuid;
    v_tenant uuid := NULLIF(payload->>'tenant_id', '')::uuid;
    v_res jsonb := '{}'::jsonb;
BEGIN
    IF v_id IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Ordem de serviço não informada.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NOT NULL AND v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    UPDATE public.manutencao_frota o
       SET status = 'completed',
           custo_pecas_externas = CASE WHEN payload ? 'custo_pecas_externas' THEN COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0) ELSE o.custo_pecas_externas END,
           custo_mao_obra = CASE WHEN payload ? 'custo_mao_obra' THEN COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0) ELSE o.custo_mao_obra END,
           data_fim = COALESCE(NULLIF(payload->>'data_fim', '')::timestamptz, now()),
           valor_medidor = CASE WHEN payload ? 'valor_medidor' THEN NULLIF(payload->>'valor_medidor', '')::numeric ELSE o.valor_medidor END,
           responsavel = CASE WHEN payload ? 'responsavel' THEN NULLIF(btrim(COALESCE(payload->>'responsavel', '')), '') ELSE o.responsavel END
     WHERE o.id = v_id AND o.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada ou sem permissão para concluí-la.' USING ERRCODE = '42501';
    END IF;

    IF jsonb_typeof(payload->'conta_pagar') = 'object' THEN
        v_res := public.gerar_conta_pagar_manutencao(
            v_id, v_tenant,
            NULLIF(payload->'conta_pagar'->>'fornecedor_id', '')::uuid,
            NULLIF(payload->'conta_pagar'->>'vencimento', '')::date,
            payload->'conta_pagar'->>'metodo',
            payload->'conta_pagar'->>'documento',
            NULLIF(payload->'conta_pagar'->>'conta_bancaria_id', '')::uuid);
    END IF;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'conta_pagar_id', v_res->'conta_pagar_id');
END;
$function$;

-- INT-10 = FRO-06: posto pago na hora. payload.conta_pagar = {a_vista: true, conta_bancaria_id, metodo}: o título nasce
-- e é baixado na mesma transação (sem conta, sem permissão ou com mês fechado, nada é gravado).
CREATE OR REPLACE FUNCTION public.registrar_abastecimento_com_titulo(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_res jsonb;
    v_titulo jsonb;
    v_vista boolean := COALESCE((payload->'conta_pagar'->>'a_vista')::boolean, false);
    v_banco uuid := NULLIF(payload->'conta_pagar'->>'conta_bancaria_id', '')::uuid;
    v_data date := COALESCE(NULLIF(payload->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
BEGIN
    IF v_vista AND v_banco IS NULL THEN
        RAISE EXCEPTION 'Escolha a conta bancária ou o caixa de onde saiu o pagamento do posto.' USING ERRCODE = '22023';
    END IF;
    v_res := public.registrar_abastecimento(payload - 'conta_pagar');
    IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION '%', COALESCE(v_res->>'error', 'Erro ao registrar abastecimento');
    END IF;
    IF COALESCE((v_res->>'duplicado')::boolean, false) THEN
        RETURN v_res;
    END IF;
    IF jsonb_typeof(payload->'conta_pagar') = 'object' THEN
        v_titulo := public.gerar_conta_pagar_abastecimento(
            (v_res->>'id')::uuid, (payload->>'tenant_id')::uuid,
            CASE WHEN v_vista THEN v_data ELSE NULLIF(payload->'conta_pagar'->>'vencimento', '')::date END,
            payload->'conta_pagar'->>'metodo');
        IF v_vista THEN
            PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[(v_titulo->>'conta_pagar_id')::uuid], v_banco, v_data, 0, 0);
        END IF;
        v_res := v_res || jsonb_build_object('conta_pagar_id', v_titulo->'conta_pagar_id', 'pago', v_vista);
    END IF;
    RETURN v_res;
END;
$function$;

-- ── Retroativo: só preenche o que está vazio, a partir do documento de origem ──
UPDATE public.contas_pagar c SET data_emissao = COALESCE(n.data_emissao, n.data_entrada)
  FROM public.notas_entrada n WHERE n.id = c.nota_entrada_id AND c.data_emissao IS NULL AND COALESCE(n.data_emissao, n.data_entrada) IS NOT NULL;
UPDATE public.contas_pagar c SET categoria_id = public.fn_nota_entrada_categoria(c.tenant_id, c.nota_entrada_id, c.tipo_retencao)
 WHERE c.nota_entrada_id IS NOT NULL AND c.compra_id IS NULL AND c.categoria_id IS NULL;
UPDATE public.contas_pagar c SET data_emissao = l.data_compra
  FROM public.lotes_compra l WHERE l.id = c.compra_id AND c.data_emissao IS NULL;
UPDATE public.contas_receber c
   SET data_emissao = COALESCE(c.data_emissao, n.data_emissao),
       documento = COALESCE(c.documento, n.numero_nota || COALESCE('/' || nullif(btrim(n.serie), ''), '')),
       categoria_id = COALESCE(c.categoria_id, public.fn_categoria_financeira(c.tenant_id, 'Receita Operacional', '#10b981'))
  FROM public.notas_saida n
 WHERE n.id = c.nota_saida_id AND c.romaneio_id IS NULL AND (c.data_emissao IS NULL OR c.documento IS NULL OR c.categoria_id IS NULL);
UPDATE public.contas_pagar c SET data_emissao = a.data, documento = COALESCE(c.documento, nullif(btrim(a.numero_recibo), ''))
  FROM public.abastecimentos a WHERE a.conta_pagar_id = c.id AND c.data_emissao IS NULL;
UPDATE public.contas_pagar c SET data_emissao = COALESCE(public.fn_os_data_conclusao(o.data_fim), o.data_inicio)
  FROM public.manutencao_frota o WHERE o.conta_pagar_id = c.id AND c.data_emissao IS NULL;
UPDATE public.contas_pagar c SET data_emissao = f.data, lote_id = COALESCE(c.lote_id, f.lote_id)
  FROM public.frota_fretes f WHERE f.conta_pagar_id = c.id AND c.data_emissao IS NULL;
UPDATE public.contas_receber c SET data_emissao = f.data FROM public.frota_fretes f WHERE f.conta_receber_id = c.id AND c.data_emissao IS NULL;
UPDATE public.contas_pagar c SET data_emissao = f.data_contratacao, grupo_parcelas = COALESCE(c.grupo_parcelas, f.id)
  FROM public.financiamentos f WHERE f.id = c.financiamento_id AND c.data_emissao IS NULL;
UPDATE public.contas_pagar c SET data_emissao = l.data FROM public.extrato_linhas l
 WHERE l.titulo_criado AND l.titulo_tipo = 'PAGAR' AND l.titulo_id = c.id AND c.data_emissao IS NULL;
UPDATE public.contas_receber c SET data_emissao = l.data FROM public.extrato_linhas l
 WHERE l.titulo_criado AND l.titulo_tipo = 'RECEBER' AND l.titulo_id = c.id AND c.data_emissao IS NULL;

NOTIFY pgrst, 'reload schema';
