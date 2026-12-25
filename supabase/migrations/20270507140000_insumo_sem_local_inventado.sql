-- Teste de 24/12/2026, T-22. Todo insumo cadastrado sem local nascia com "Almoxarifado Geral", depósito que a
-- fazenda não tem. O local passa a nascer vazio, e os que receberam o texto automático são limpos. Fica como está
-- quando a conta tem mesmo um depósito com esse nome.
set local lock_timeout = '3s';
alter table public.produtos alter column localizacao drop default;
update public.produtos p
   set localizacao = null
 where p.localizacao = 'Almoxarifado Geral'
   and not exists (select 1 from public.depositos d
                    where d.tenant_id = p.tenant_id and d.nome = 'Almoxarifado Geral');
