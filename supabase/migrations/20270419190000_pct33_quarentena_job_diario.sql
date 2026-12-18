-- CPA-07: o fim da quarentena não pode depender de alguém com permissão de Sanidade abrir o módulo.
-- (1) liberar_quarentena_vencida_job(): SECURITY DEFINER, todos os tenants, sem sessão; agendada às 03:00 de Brasília (06:00 UTC).
-- (2) a chamada da tela passa a valer para quem tem escrita em qualquer módulo da Bovinocultura (antes só Sanidade).
-- Troca por regexp (\s+ aceita LF e CRLF), com guarda md5 da função viva.
DO $m$
DECLARE
  v_def text;
  p1 text := 'IF auth\.uid\(\) IS NOT NULL AND NOT public\.fn_pode_modulo\(''bovinocultura_sanidade'', ''write''\) THEN';
BEGIN
  v_def := pg_get_functiondef('public.liberar_quarentena_vencida(uuid)'::regprocedure);
  IF md5(replace(v_def, E'\r', '')) <> 'd4c74d3de79aa86298c7c3f448bddd02' THEN
    RAISE EXCEPTION 'liberar_quarentena_vencida mudou desde o ensaio do CPA-07: refazer a partir da definição viva';
  END IF;
  IF (SELECT count(*) FROM regexp_matches(v_def, p1, 'g')) <> 1 THEN
    RAISE EXCEPTION 'trecho a trocar não é único em liberar_quarentena_vencida';
  END IF;
  v_def := regexp_replace(v_def, p1,
    'IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_modulo(''bovinocultura_sanidade'', ''write'')
         OR public.fn_pode_modulo(''bovinocultura_compras'', ''write'')
         OR public.fn_pode_modulo(''bovinocultura_romaneios'', ''write'')
         OR public.fn_pode_modulo(''bovinocultura_nutricao'', ''write'')
         OR public.fn_pode_modulo(''bovinocultura_animais'', ''write'')
         OR public.fn_pode_modulo(''bovinocultura_lotes'', ''write'')
         OR public.fn_pode_modulo(''bovinocultura_pastos'', ''write'')
         OR public.fn_pode_modulo(''bovinocultura_confinamento'', ''write'')
         OR public.fn_pode_modulo(''bovinocultura_pesagem'', ''write'')
         OR public.fn_pode_modulo(''bovinocultura_reproducao'', ''write'')) THEN');
  EXECUTE v_def;
END
$m$;

-- a função já valida tenant e permissão por dentro; DEFINER evita que a RLS de animais (escrita em Rebanho) barre quem tem escrita em outro módulo
ALTER FUNCTION public.liberar_quarentena_vencida(uuid) SECURITY DEFINER;
REVOKE ALL ON FUNCTION public.liberar_quarentena_vencida(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.liberar_quarentena_vencida(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.liberar_quarentena_vencida_job() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $f$
DECLARE
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_n int := 0;
BEGIN
  UPDATE public.animais a
     SET status = 'ATIVO', quarentena_ate = NULL
   WHERE a.deleted_at IS NULL
     AND a.status = 'QUARENTENA'
     AND (a.quarentena_ate <= v_hoje
          OR (a.quarentena_ate IS NULL AND EXISTS (
              SELECT 1 FROM public.lotes_compra c
               WHERE c.id = a.lote_compra_id AND c.tenant_id = a.tenant_id
                 AND upper(coalesce(c.status, '')) IN ('CONCLUIDO', 'CONCLUÍDO')
                 AND coalesce(c.exige_quarentena, false)
                 AND c.data_chegada IS NOT NULL
                 AND c.data_chegada + coalesce(c.dias_quarentena, 14) <= v_hoje)))
     AND NOT EXISTS (
          SELECT 1 FROM public.sanidade s
           WHERE s.animal_id = a.id AND s.deleted_at IS NULL
             AND upper(coalesce(s.tipo, '')) LIKE 'QUARENTENA%'
             AND upper(coalesce(s.status, '')) NOT IN ('REALIZADO', 'CANCELADO', 'CONCLUIDO'));
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN jsonb_build_object('liberados', v_n);
END
$f$;

REVOKE ALL ON FUNCTION public.liberar_quarentena_vencida_job() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.liberar_quarentena_vencida_job() TO service_role;

DO $c$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'quarentena-libera-diaria';
  PERFORM cron.schedule('quarentena-libera-diaria', '0 6 * * *', 'select public.liberar_quarentena_vencida_job()');
END
$c$;
