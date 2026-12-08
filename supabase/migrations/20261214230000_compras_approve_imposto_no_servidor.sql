-- A permissão compras:approve só valia na tela: quem tinha compras:write aprovava solicitação e
-- contratava fornecedor direto pela API. Agora o banco confere.
--  * solicitacoes_compra: mudar o status para 'approved'/'rejected' exige approve. Exceção legítima: o
--    operador cria um mapa de cotação a partir da solicitação e ela passa a 'approved' (já existe mapa
--    ligado a ela); recusar sempre exige approve.
--  * mapas_cotacao: encerrar ('closed' = contratar fornecedor) exige approve.
-- Admin do SaaS e linhas sem usuário logado (jobs/RPCs de sistema) não são afetados.

create or replace function public.fn_solicitacao_compra_exige_approve()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or auth_helpers.is_saas_admin() then
    return new;
  end if;
  if new.status is not distinct from (case when tg_op = 'UPDATE' then old.status else 'pending' end)
     or new.status not in ('approved', 'rejected') then
    return new;
  end if;
  if fn_pode_modulo('compras', 'approve') then
    return new;
  end if;
  if new.status = 'approved' and tg_op = 'UPDATE' and exists (
    select 1 from mapas_cotacao m where m.solicitacao_id = new.id and m.tenant_id = new.tenant_id
  ) then
    return new;
  end if;
  raise exception 'Acesso negado: seu perfil não tem permissão para aprovar ou recusar solicitações de compra.';
end;
$$;

drop trigger if exists trg_solicitacao_compra_exige_approve on public.solicitacoes_compra;
create trigger trg_solicitacao_compra_exige_approve
  before insert or update of status on public.solicitacoes_compra
  for each row execute function public.fn_solicitacao_compra_exige_approve();

create or replace function public.fn_mapa_cotacao_exige_approve()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or auth_helpers.is_saas_admin() then
    return new;
  end if;
  if new.status = 'closed' and (tg_op = 'INSERT' or old.status is distinct from 'closed')
     and not fn_pode_modulo('compras', 'approve') then
    raise exception 'Acesso negado: seu perfil não tem permissão para contratar fornecedor (aprovar cotação).';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_mapa_cotacao_exige_approve on public.mapas_cotacao;
create trigger trg_mapa_cotacao_exige_approve
  before insert or update of status on public.mapas_cotacao
  for each row execute function public.fn_mapa_cotacao_exige_approve();
