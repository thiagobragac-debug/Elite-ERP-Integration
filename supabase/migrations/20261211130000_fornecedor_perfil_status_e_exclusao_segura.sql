-- Fornecedor: perfil de fornecimento, dados bancários gravados, motivo de inativação e exclusão
-- que respeita o histórico.
--
-- Antes: a tela de fornecedor digitava PIX, banco, agência, conta, telefone e categoria e
-- descartava tudo (as colunas não existiam); não havia como inativar ou bloquear; a exclusão era
-- física e dependia do banco recusar por chave estrangeira (mensagem técnica) — e fornecedor
-- citado em uma cotação (jsonb, sem chave) era apagado sem aviso.
--
-- Agora:
--   * parceiros ganha: tipo de pessoa, produtor rural + CAR, tipos de fornecimento, condição de
--     pagamento e prazo de entrega padrão, dados bancários/PIX e motivo da mudança de status;
--   * rpc_excluir_parceiro recusa fornecedor/cliente com histórico (e orienta a inativar);
--   * mudar o status registra data (gatilho).
-- Aditiva e idempotente.

begin;

alter table public.parceiros
  add column if not exists tipo_pessoa text,
  add column if not exists produtor_rural boolean not null default false,
  add column if not exists car text,
  add column if not exists tipos_fornecimento text[] not null default '{}',
  add column if not exists condicao_pagamento text,
  add column if not exists prazo_entrega_dias integer,
  add column if not exists banco text,
  add column if not exists agencia text,
  add column if not exists conta text,
  add column if not exists chave_pix text,
  add column if not exists motivo_status text,
  add column if not exists status_alterado_em timestamptz;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'parceiros_tipo_pessoa_check') then
    alter table public.parceiros
      add constraint parceiros_tipo_pessoa_check check (tipo_pessoa is null or tipo_pessoa in ('PF', 'PJ'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'parceiros_prazo_entrega_check') then
    alter table public.parceiros
      add constraint parceiros_prazo_entrega_check
      check (prazo_entrega_dias is null or prazo_entrega_dias >= 0);
  end if;
end $$;

create or replace function public.fn_parceiro_status_alterado()
returns trigger
language plpgsql
as $$
begin
  if tg_op = 'UPDATE' and new.status is distinct from old.status then
    new.status_alterado_em := now();
    if new.status = 'ATIVO' then
      new.motivo_status := null;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_parceiro_status_alterado on public.parceiros;
create trigger trg_parceiro_status_alterado
  before update of status on public.parceiros
  for each row execute function public.fn_parceiro_status_alterado();

-- ---------------------------------------------------------------------------
-- Exclusão que respeita o histórico (roda com as permissões de quem chama)
-- ---------------------------------------------------------------------------
create or replace function public.rpc_excluir_parceiro(p_tenant_id uuid, p_parceiro_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_nome text;
  v_ped int;
  v_nf int;
  v_cp int;
  v_cr int;
  v_lotes int;
  v_cot int;
  v_partes text[] := '{}';
  v_apagados int;
begin
  if not (auth_helpers.is_saas_admin() or p_tenant_id = auth_helpers.get_auth_tenant()) then
    raise exception 'Acesso negado: cadastro de outra empresa.';
  end if;

  select nome into v_nome from parceiros where id = p_parceiro_id and tenant_id = p_tenant_id;
  if not found then
    raise exception 'Cadastro não encontrado.';
  end if;

  select count(*) into v_ped from pedidos_compra where tenant_id = p_tenant_id and fornecedor_id = p_parceiro_id;
  select count(*) into v_nf from notas_entrada where tenant_id = p_tenant_id and fornecedor_id = p_parceiro_id;
  select count(*) into v_cp from contas_pagar where tenant_id = p_tenant_id and fornecedor_id = p_parceiro_id;
  select count(*) into v_cr from contas_receber where tenant_id = p_tenant_id and cliente_id = p_parceiro_id;
  select count(*) into v_lotes from lotes_compra where tenant_id = p_tenant_id and fornecedor_id = p_parceiro_id;
  select count(*) into v_cot from mapas_cotacao
   where tenant_id = p_tenant_id
     and dados_fornecedores @> jsonb_build_array(jsonb_build_object('supplier_id', p_parceiro_id::text));

  if v_ped > 0 then v_partes := v_partes || (v_ped || ' pedido(s) de compra'); end if;
  if v_nf > 0 then v_partes := v_partes || (v_nf || ' nota(s) fiscal(is) de entrada'); end if;
  if v_cp > 0 then v_partes := v_partes || (v_cp || ' título(s) a pagar'); end if;
  if v_cr > 0 then v_partes := v_partes || (v_cr || ' título(s) a receber'); end if;
  if v_lotes > 0 then v_partes := v_partes || (v_lotes || ' compra(s) de animais'); end if;
  if v_cot > 0 then v_partes := v_partes || (v_cot || ' cotação(ões)'); end if;

  if array_length(v_partes, 1) > 0 then
    raise exception 'PARCEIRO_COM_HISTORICO: "%" tem histórico (%). Para parar de usar este cadastro, inative-o em vez de excluir.',
      v_nome, array_to_string(v_partes, ', ');
  end if;

  begin
    delete from parceiros where id = p_parceiro_id and tenant_id = p_tenant_id;
    get diagnostics v_apagados = row_count;
  exception when foreign_key_violation then
    raise exception 'PARCEIRO_COM_HISTORICO: "%" está em uso em outros registros. Inative o cadastro em vez de excluir.', v_nome;
  end;

  if v_apagados = 0 then
    raise exception 'Acesso negado: seu perfil não pode excluir este cadastro.';
  end if;

  return jsonb_build_object('success', true, 'nome', v_nome);
end;
$$;

revoke all on function public.rpc_excluir_parceiro(uuid, uuid) from public, anon;
grant execute on function public.rpc_excluir_parceiro(uuid, uuid) to authenticated, service_role;

notify pgrst, 'reload schema';

commit;
