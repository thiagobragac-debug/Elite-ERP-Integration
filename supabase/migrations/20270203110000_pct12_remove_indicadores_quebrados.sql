-- PCT-12: duas RPCs de indicador que falham sempre, porque leem objetos que não existem, e que ninguém chama
-- (conferido em src/, supabase/functions, scripts, outras funções do banco, visões e jobs em 15/12/2026):
--   get_livestock_metrics   -> vw_custeio_cabeca_diario, removida no PCT-14 (e usava 1 @ = 30 kg de peso vivo e R$ 300/@ fixos).
--                              Substituta em uso: get_dashboard_custeio.
--   get_average_ecc_latest  -> tabela manejo_reproducao, que nunca existiu (e misturava várias notas do mesmo animal).
--                              O painel lê o último escore de cada animal vivo em eventos_reprodutivos.
-- A definição antiga está em 20261207170000, 20261221500000 e 20261224000000, se for preciso voltar.
-- Sem CASCADE: se alguma coisa depender delas, a remoção falha em vez de levar junto.

DROP FUNCTION IF EXISTS public.get_livestock_metrics(uuid, uuid);
DROP FUNCTION IF EXISTS public.get_average_ecc_latest(uuid, uuid, integer);

NOTIFY pgrst, 'reload schema';
