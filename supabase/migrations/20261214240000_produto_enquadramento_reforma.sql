-- Reforma tributária: enquadramento do produto (insumo agropecuário, cesta básica, outra redução,
-- isento ou alíquota padrão). Opcional: nulo até o contador definir. É só cadastro; o servidor garante
-- que o valor seja um dos conhecidos e não mexe em custo, estoque nem financeiro.

alter table public.produtos add column if not exists reforma_enquadramento text;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'produtos_reforma_enquadramento_check') then
    alter table public.produtos add constraint produtos_reforma_enquadramento_check
      check (reforma_enquadramento is null
             or reforma_enquadramento in ('padrao', 'insumo_agropecuario', 'reducao_60', 'cesta_basica', 'isento'));
  end if;
end $$;
