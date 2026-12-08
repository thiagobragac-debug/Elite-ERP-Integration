-- Nota fiscal de entrada: lançamento atômico, itens gravados, lote/validade e custo rateado.
--
-- Antes: a tela gravava nota, depois estoque, depois custo do produto e por fim as parcelas, cada
-- passo separado — se um falhava, os anteriores ficavam gravados (nota órfã, estoque sem
-- financeiro). Os itens nunca eram guardados, lote e validade não existiam, despesa adicional e
-- desconto não entravam no custo, e as parcelas só eram achadas pelo texto da descrição.
--
-- Agora:
--   * notas_entrada_itens guarda cada item (quantidade, embalagem, custo rateado, lote, validade);
--   * contas_pagar.nota_entrada_id liga as parcelas à nota;
--   * rpc_registrar_nota_entrada grava tudo numa única transação (qualquer falha desfaz tudo);
--   * rpc_excluir_nota_entrada estorna o estoque, remove as parcelas em aberto, apaga a nota e
--     devolve o "custo da última compra" do produto ao valor da compra anterior.
--
-- Roda com as permissões de quem chama (SECURITY INVOKER): a RLS de cada tabela continua valendo.
-- Aditiva e idempotente.

begin;

-- ---------------------------------------------------------------------------
-- 1) Colunas e tabela de itens
-- ---------------------------------------------------------------------------
alter table public.notas_entrada
  add column if not exists frete numeric not null default 0,
  add column if not exists outras_despesas numeric not null default 0;

alter table public.contas_pagar
  add column if not exists nota_entrada_id uuid references public.notas_entrada(id) on delete set null;
create index if not exists idx_contas_pagar_nota_entrada on public.contas_pagar (nota_entrada_id)
  where nota_entrada_id is not null;

create table if not exists public.notas_entrada_itens (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  nota_id uuid not null references public.notas_entrada(id) on delete cascade,
  produto_id uuid references public.produtos(id),
  descricao text,
  quantidade numeric not null check (quantidade > 0),
  unidade text,
  embalagem_fator numeric not null default 1 check (embalagem_fator > 0),
  quantidade_estoque numeric not null check (quantidade_estoque > 0),
  preco_unitario numeric not null default 0 check (preco_unitario >= 0),
  despesa_adicional numeric not null default 0,
  desconto numeric not null default 0,
  valor_total numeric not null default 0,
  custo_unitario_estoque numeric not null default 0,
  deposito_id uuid references public.depositos(id),
  lote text,
  data_validade date,
  is_storable boolean not null default true,
  created_at timestamptz not null default now()
);
create index if not exists idx_notas_entrada_itens_nota on public.notas_entrada_itens (nota_id);
create index if not exists idx_notas_entrada_itens_produto on public.notas_entrada_itens (tenant_id, produto_id);

alter table public.notas_entrada_itens enable row level security;

drop policy if exists notas_entrada_itens_select on public.notas_entrada_itens;
create policy notas_entrada_itens_select on public.notas_entrada_itens for select
  using (tenant_id = auth_helpers.get_auth_tenant() or auth_helpers.is_saas_admin());

drop policy if exists notas_entrada_itens_insert on public.notas_entrada_itens;
create policy notas_entrada_itens_insert on public.notas_entrada_itens for insert
  with check (auth_helpers.is_saas_admin()
    or (tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write')));

drop policy if exists notas_entrada_itens_update on public.notas_entrada_itens;
create policy notas_entrada_itens_update on public.notas_entrada_itens for update
  using (auth_helpers.is_saas_admin()
    or (tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write')))
  with check (auth_helpers.is_saas_admin()
    or (tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write')));

drop policy if exists notas_entrada_itens_delete on public.notas_entrada_itens;
create policy notas_entrada_itens_delete on public.notas_entrada_itens for delete
  using (auth_helpers.is_saas_admin()
    or (tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'delete')));

-- ---------------------------------------------------------------------------
-- 2) Lançamento atômico
--    p_nota:   {id, fazenda_id, numero_nota, serie, modelo_fiscal, fornecedor_id, data_emissao,
--               data_entrada, valor_total, valor_liquido, frete, outras_despesas, chave_xml,
--               observacoes, iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido,
--               inss_retido}
--    p_itens:  [{produto_id, descricao, quantidade, unidade, embalagem_fator, preco_unitario,
--                despesa_adicional, desconto, deposito_id, lote, data_validade}]
--    p_contas: [{descricao, valor_total, data_vencimento, metodo_pagamento}]
-- ---------------------------------------------------------------------------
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
  v_extras := v_frete + v_outras;

  insert into notas_entrada (
    id, tenant_id, fazenda_id, numero_nota, serie, fornecedor_id, data_emissao, data_entrada,
    valor_total, chave_xml, observacoes, modelo_fiscal, frete, outras_despesas,
    iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido, valor_liquido
  ) values (
    v_nota_id, p_tenant_id, v_fazenda, v_numero, nullif(v_serie, ''), v_forn, v_emissao, v_entrada,
    v_total, nullif(p_nota->>'chave_xml', ''), nullif(p_nota->>'observacoes', ''), v_modelo,
    v_frete, v_outras,
    coalesce(nullif(p_nota->>'iss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'valor_liquido', '')::numeric, v_total)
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
      custo_unitario_estoque, deposito_id, lote, data_validade, is_storable
    ) values (
      p_tenant_id, v_nota_id, v_prod.id, coalesce(v_item->>'descricao', v_prod.nome), v_q,
      nullif(v_item->>'unidade', ''), v_fator, v_qe, v_preco, v_desp, v_desc, v_vt, v_custo,
      v_dep, v_lote, v_validade, v_prod.is_storable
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
        status, metodo_pagamento, nota_entrada_id
      ) values (
        p_tenant_id, v_fazenda, v_forn, v_conta->>'descricao',
        (v_conta->>'valor_total')::numeric, (v_conta->>'data_vencimento')::date,
        'PENDENTE', nullif(v_conta->>'metodo_pagamento', ''), v_nota_id
      );
    end loop;
  end if;

  return jsonb_build_object(
    'nota_id', v_nota_id,
    'itens', v_n,
    -- diferença entre o total da nota e a soma dos itens + frete/despesas (impostos como IPI/ST
    -- do XML podem justificar); a tela avisa, não bloqueia.
    'divergencia', round(v_base + v_extras - v_total, 2)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- 3) Exclusão atômica
-- ---------------------------------------------------------------------------
create or replace function public.rpc_excluir_nota_entrada(p_tenant_id uuid, p_nota_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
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
begin
  if not (
    auth_helpers.is_saas_admin()
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'delete'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode excluir notas fiscais de entrada.';
  end if;

  select * into v_nota from notas_entrada
   where id = p_nota_id and tenant_id = p_tenant_id for update;
  if not found then
    raise exception 'Nota fiscal não encontrada.';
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

  delete from contas_pagar where id = any(v_contas);
  delete from notas_entrada where id = p_nota_id and tenant_id = p_tenant_id;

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
      update produtos set custo_ultima_compra = v_c, custo_padrao = v_c
       where id = v_p and tenant_id = p_tenant_id;
    end if;
  end loop;

  return jsonb_build_object(
    'success', true,
    'movimentacoes_estornadas', v_estornos,
    'parcelas_removidas', coalesce(array_length(v_contas, 1), 0)
  );
end;
$$;

revoke all on function public.rpc_registrar_nota_entrada(uuid, jsonb, jsonb, jsonb) from public, anon;
revoke all on function public.rpc_excluir_nota_entrada(uuid, uuid) from public, anon;
grant execute on function public.rpc_registrar_nota_entrada(uuid, jsonb, jsonb, jsonb)
  to authenticated, service_role;
grant execute on function public.rpc_excluir_nota_entrada(uuid, uuid) to authenticated, service_role;

notify pgrst, 'reload schema';

commit;
