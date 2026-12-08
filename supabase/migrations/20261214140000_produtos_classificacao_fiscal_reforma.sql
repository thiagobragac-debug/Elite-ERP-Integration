-- Reforma tributária, fase 2: classificação fiscal do produto.
-- cst_icms: CST (2 dígitos) ou CSOSN (3) do ICMS; cst_ibs_cbs: CST de IBS/CBS (3 dígitos);
-- c_class_trib: código de classificação tributária de IBS/CBS (6 dígitos). Todos opcionais
-- (nulos até o contador definir o enquadramento por NCM); o servidor só garante o formato.
alter table public.produtos
  add column if not exists cst_icms varchar(3),
  add column if not exists cst_ibs_cbs varchar(3),
  add column if not exists c_class_trib varchar(6);

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'produtos_cst_icms_formato_check') then
    alter table public.produtos add constraint produtos_cst_icms_formato_check
      check (cst_icms is null or cst_icms ~ '^[0-9]{2,3}$');
  end if;
  if not exists (select 1 from pg_constraint where conname = 'produtos_cst_ibs_cbs_formato_check') then
    alter table public.produtos add constraint produtos_cst_ibs_cbs_formato_check
      check (cst_ibs_cbs is null or cst_ibs_cbs ~ '^[0-9]{3}$');
  end if;
  if not exists (select 1 from pg_constraint where conname = 'produtos_c_class_trib_formato_check') then
    alter table public.produtos add constraint produtos_c_class_trib_formato_check
      check (c_class_trib is null or c_class_trib ~ '^[0-9]{6}$');
  end if;
end $$;
