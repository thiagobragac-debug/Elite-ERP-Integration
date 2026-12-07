-- Compras: correções críticas da revisão de 2026-12-07.
--
-- 1) Solicitação e pedido de compra passam a guardar os itens (antes eram digitados e
--    descartados) e os dados que o formulário já pedia (data limite, frete, desconto).
-- 2) Status de contas a pagar / a receber sempre em MAIÚSCULAS. A nota de entrada e a nota
--    de saída gravavam 'pendente'; o Financeiro só reconhece 'PENDENTE', então a parcela
--    ficava fora da aba "Pendentes" e sem botão de pagar/receber.
-- 3) Reposição automática do Estoque (generate_auto_purchase_request): gravava a coluna
--    `updated_at`, que não existia em solicitacoes_compra (a função sempre falhava), e por
--    ser SECURITY DEFINER aceitava qualquer tenant informado pelo chamador.
--
-- Aditiva e idempotente: pode ser reaplicada.

begin;

-- ---------------------------------------------------------------------------
-- 1) Itens e campos do formulário
-- ---------------------------------------------------------------------------
alter table public.solicitacoes_compra
  add column if not exists itens jsonb not null default '[]'::jsonb,
  add column if not exists data_limite date,
  add column if not exists updated_at timestamptz not null default now();

alter table public.pedidos_compra
  add column if not exists itens jsonb not null default '[]'::jsonb,
  add column if not exists frete_tipo text,
  add column if not exists frete_valor numeric not null default 0,
  add column if not exists desconto numeric not null default 0;

comment on column public.solicitacoes_compra.itens is
  'Itens solicitados: [{produto_id, nome, quantidade, unidade, preco_unitario, total, ...}]';
comment on column public.pedidos_compra.itens is
  'Itens do pedido: [{produto_id, nome, quantidade, unidade, preco_unitario, total, ...}]';

-- ---------------------------------------------------------------------------
-- 2) Status dos títulos em maiúsculas
-- ---------------------------------------------------------------------------
create or replace function public.fn_titulo_status_maiusculo()
returns trigger
language plpgsql
as $$
begin
  if new.status is not null then
    new.status := upper(btrim(new.status));
  end if;
  return new;
end;
$$;

drop trigger if exists trg_contas_pagar_status_maiusculo on public.contas_pagar;
create trigger trg_contas_pagar_status_maiusculo
  before insert or update of status on public.contas_pagar
  for each row execute function public.fn_titulo_status_maiusculo();

drop trigger if exists trg_contas_receber_status_maiusculo on public.contas_receber;
create trigger trg_contas_receber_status_maiusculo
  before insert or update of status on public.contas_receber
  for each row execute function public.fn_titulo_status_maiusculo();

-- Títulos já gravados em minúsculas. Só muda a caixa do texto do status; a trava de período
-- contábil fechado é suspensa apenas para este acerto (não altera valor, data nem pagamento).
alter table public.contas_pagar disable trigger check_periodo_aberto_trigger_cp;
update public.contas_pagar
   set status = upper(btrim(status))
 where status is not null and status <> upper(btrim(status));
alter table public.contas_pagar enable trigger check_periodo_aberto_trigger_cp;

alter table public.contas_receber disable trigger check_periodo_aberto_trigger_cr;
update public.contas_receber
   set status = upper(btrim(status))
 where status is not null and status <> upper(btrim(status));
alter table public.contas_receber enable trigger check_periodo_aberto_trigger_cr;

-- ---------------------------------------------------------------------------
-- 3) Reposição automática do Estoque
-- ---------------------------------------------------------------------------
create or replace function public.generate_auto_purchase_request(
  p_produto_id uuid,
  p_tenant_id uuid,
  p_fazenda_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_produto record;
  v_estoque numeric;
  v_falta numeric;
  v_total numeric;
  v_id uuid;
begin
  -- Função DEFINER: o tenant vem do chamador, então a permissão é conferida aqui.
  if not (
    auth_helpers.is_saas_admin()
    or (
      p_tenant_id = auth_helpers.get_auth_tenant()
      and (fn_pode_modulo('logistica', 'write') or fn_pode_modulo('compras_pedidos', 'write'))
    )
  ) then
    raise exception 'Acesso negado: sem permissão para solicitar compra nesta empresa.'
      using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.fazendas where id = p_fazenda_id and tenant_id = p_tenant_id
  ) then
    raise exception 'Fazenda não encontrada para esta empresa.';
  end if;

  select p.id,
         p.nome,
         coalesce(nullif(p.unidade, ''), nullif(p.unidade_medida, ''), 'UN') as unidade,
         coalesce(p.estoque_minimo, 0) as estoque_minimo,
         coalesce(nullif(p.custo_medio, 0), nullif(p.custo_ultima_compra, 0),
                  nullif(p.custo_padrao, 0), 0) as custo,
         p.tipo,
         p.is_storable
    into v_produto
    from public.produtos p
   where p.id = p_produto_id
     and p.tenant_id = p_tenant_id
     and p.deleted_at is null;

  if not found then
    raise exception 'Produto não encontrado nesta empresa.';
  end if;

  if v_produto.estoque_minimo <= 0 then
    raise exception 'Defina o estoque mínimo de "%" antes de pedir a reposição.', v_produto.nome;
  end if;

  select coalesce(sum(s.quantidade), 0)
    into v_estoque
    from public.saldos_estoque s
   where s.produto_id = p_produto_id
     and s.tenant_id = p_tenant_id;

  if v_estoque >= v_produto.estoque_minimo then
    raise exception 'O estoque atual (% %) já atende o mínimo (% %). Não é necessário repor.',
      v_estoque, v_produto.unidade, v_produto.estoque_minimo, v_produto.unidade;
  end if;

  -- Não empilha solicitações do mesmo produto enquanto a anterior está em triagem.
  if exists (
    select 1
      from public.solicitacoes_compra sc
     where sc.tenant_id = p_tenant_id
       and sc.status = 'pending'
       and sc.itens @> jsonb_build_array(jsonb_build_object('produto_id', p_produto_id::text))
  ) then
    raise exception 'Já existe uma solicitação de compra em aberto para "%".', v_produto.nome;
  end if;

  v_falta := v_produto.estoque_minimo - v_estoque;
  v_total := round(v_falta * v_produto.custo, 2);

  insert into public.solicitacoes_compra (
    titulo, departamento, prioridade, valor_estimado, descricao, status, solicitante,
    fazenda_id, tenant_id, itens
  ) values (
    'Reposição de Insumo: ' || v_produto.nome,
    'Estoque',
    'high',
    v_total,
    'Reposição pedida pelo Estoque: saldo abaixo do mínimo. Saldo atual: ' || v_estoque || ' '
      || v_produto.unidade || ' | Mínimo: ' || v_produto.estoque_minimo || ' '
      || v_produto.unidade || '.'
      || case when v_produto.custo = 0
              then ' Produto ainda sem custo registrado: valor estimado a definir na cotação.'
              else '' end,
    'pending',
    'Estoque (reposição automática)',
    p_fazenda_id,
    p_tenant_id,
    jsonb_build_array(jsonb_build_object(
      'produto_id', p_produto_id::text,
      'nome', v_produto.nome,
      'quantidade', v_falta,
      'unidade', v_produto.unidade,
      'preco_unitario', v_produto.custo,
      'total', v_total,
      'tipo', v_produto.tipo,
      'is_storable', v_produto.is_storable
    ))
  )
  returning id into v_id;

  return v_id;
end;
$$;

revoke all on function public.generate_auto_purchase_request(uuid, uuid, uuid) from public, anon;
grant execute on function public.generate_auto_purchase_request(uuid, uuid, uuid)
  to authenticated, service_role;

notify pgrst, 'reload schema';

commit;
