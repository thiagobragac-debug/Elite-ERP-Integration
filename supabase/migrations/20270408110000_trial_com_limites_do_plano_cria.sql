-- Trial de 14 dias com os mesmos limites do plano de entrada (Cria).
--
-- Antes: "Plano Prenhez (Trial 14 Dias)" tinha animais, fazendas e empresas ilimitados (0 = ilimitado), 5 usuários
-- e 10 GB, enquanto o Cria da vitrine é 2 usuários / 500 cabeças / 1 fazenda / 5 GB. O cliente testava mais do que
-- ia comprar e o limite deixava de ser argumento de upgrade (LIVE-42).
--
-- Só mexe nos limites numéricos; os módulos do trial (todos) continuam como estão, para o cliente conhecer o
-- sistema inteiro. Os limites são lidos pelas triggers de animais, fazendas e usuários e pela tela de Assinatura.
-- Tenants que já estão no trial e passam do novo limite não perdem dados: só não conseguem incluir mais.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f supabase/migrations/20270408110000_trial_com_limites_do_plano_cria.sql
--
-- Reverter (valores de antes): update public.saas_plans
--   set users_limit = 5, animals_limit = 0, farms_limit = 0, companies_limit = 0, storage_gb = 10
--   where name = 'Plano Prenhez (Trial 14 Dias)';

UPDATE public.saas_plans t
   SET users_limit     = c.users_limit,
       animals_limit   = c.animals_limit,
       farms_limit     = c.farms_limit,
       companies_limit = c.companies_limit,
       storage_gb      = c.storage_gb
  FROM public.saas_plans c
 WHERE t.name = 'Plano Prenhez (Trial 14 Dias)'
   AND c.name = 'Plano Cria';
