-- Parceiro (fornecedor/cliente) não pode ter nome vazio: o formulário já valida,
-- mas o servidor aceitava um registro em branco via API.
alter table public.parceiros
  add constraint parceiros_nome_nao_vazio_check check (btrim(nome) <> '') not valid;
alter table public.parceiros validate constraint parceiros_nome_nao_vazio_check;
