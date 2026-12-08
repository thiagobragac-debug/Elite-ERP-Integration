-- Reforma tributária, fase 3b: parâmetros e apuração (a validar) do crédito nas compras.
-- NENHUM percentual fixo no sistema: o cliente/contador informa, por ano, o regime tributário e o
-- percentual de crédito presumido na compra de produtor rural PF. Sem parâmetro, a apuração fica
-- vazia ("SEM PARAMETRO"). Os valores apurados são estimativa para conferência, não escrituração.
create table if not exists public.reforma_parametros (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null,
  ano integer not null check (ano between 2026 and 2040),
  regime_tributario text not null check (regime_tributario in ('simples', 'presumido', 'real')),
  pct_credito_presumido numeric(7,4) check (pct_credito_presumido is null or (pct_credito_presumido >= 0 and pct_credito_presumido <= 100)),
  observacao text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (tenant_id, ano)
);

alter table public.reforma_parametros enable row level security;

drop policy if exists reforma_parametros_select on public.reforma_parametros;
create policy reforma_parametros_select on public.reforma_parametros for select
  using (tenant_id = auth_helpers.get_auth_tenant() or auth_helpers.is_saas_admin());
drop policy if exists reforma_parametros_insert on public.reforma_parametros;
create policy reforma_parametros_insert on public.reforma_parametros for insert
  with check (auth_helpers.is_saas_admin() or (tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write')));
drop policy if exists reforma_parametros_update on public.reforma_parametros;
create policy reforma_parametros_update on public.reforma_parametros for update
  using (auth_helpers.is_saas_admin() or (tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write')))
  with check (auth_helpers.is_saas_admin() or (tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write')));
drop policy if exists reforma_parametros_delete on public.reforma_parametros;
create policy reforma_parametros_delete on public.reforma_parametros for delete
  using (auth_helpers.is_saas_admin() or (tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'delete')));

grant select, insert, update, delete on public.reforma_parametros to authenticated;

-- Colunas novas no FIM da view (create or replace exige a ordem anterior das existentes).
create or replace view public.vw_creditos_fiscais_compras
with (security_invoker = true) as
select
  n.tenant_id,
  n.id as nota_id,
  n.numero_nota,
  n.fornecedor_id,
  p.nome as fornecedor,
  n.data_entrada,
  date_trunc('month', n.data_entrada)::date as mes,
  n.valor_total,
  coalesce((n.impostos_xml->>'vICMS')::numeric, 0) as vl_icms,
  coalesce((n.impostos_xml->>'vST')::numeric, 0) as vl_st,
  coalesce((n.impostos_xml->>'vIPI')::numeric, 0) as vl_ipi,
  coalesce((n.impostos_xml->>'vPIS')::numeric, 0) as vl_pis,
  coalesce((n.impostos_xml->>'vCOFINS')::numeric, 0) as vl_cofins,
  coalesce((n.impostos_xml->>'vCBS')::numeric, 0) as vl_cbs,
  coalesce((n.impostos_xml->>'vIBS')::numeric, 0) as vl_ibs,
  coalesce((n.impostos_xml->>'vICMS')::numeric, 0) + coalesce((n.impostos_xml->>'vIPI')::numeric, 0)
    + coalesce((n.impostos_xml->>'vPIS')::numeric, 0) + coalesce((n.impostos_xml->>'vCOFINS')::numeric, 0)
    + coalesce((n.impostos_xml->>'vCBS')::numeric, 0) + coalesce((n.impostos_xml->>'vIBS')::numeric, 0)
    as total_destacado,
  (coalesce(p.produtor_rural, false) and p.tipo_pessoa = 'PF') as produtor_rural_pf,
  -- apuração (estimativa a validar pelo contador)
  rp.regime_tributario,
  rp.pct_credito_presumido,
  case when rp.id is null then null
       when rp.regime_tributario = 'simples' then 0
       else coalesce((n.impostos_xml->>'vICMS')::numeric, 0) + coalesce((n.impostos_xml->>'vIPI')::numeric, 0)
          + coalesce((n.impostos_xml->>'vPIS')::numeric, 0) + coalesce((n.impostos_xml->>'vCOFINS')::numeric, 0)
          + coalesce((n.impostos_xml->>'vCBS')::numeric, 0) + coalesce((n.impostos_xml->>'vIBS')::numeric, 0)
  end as credito_destacado_apuravel,
  case when rp.id is not null and rp.regime_tributario <> 'simples'
            and coalesce(p.produtor_rural, false) and p.tipo_pessoa = 'PF' and rp.pct_credito_presumido is not null
       then round(n.valor_total * rp.pct_credito_presumido / 100, 2) end as credito_presumido,
  case when rp.id is null then 'SEM PARAMETRO' else 'A VALIDAR' end as situacao
from public.notas_entrada n
left join public.parceiros p on p.id = n.fornecedor_id
left join public.reforma_parametros rp
  on rp.tenant_id = n.tenant_id and rp.ano = extract(year from n.data_entrada)::int
where n.impostos_xml is not null or (coalesce(p.produtor_rural, false) and p.tipo_pessoa = 'PF' and rp.pct_credito_presumido is not null);
