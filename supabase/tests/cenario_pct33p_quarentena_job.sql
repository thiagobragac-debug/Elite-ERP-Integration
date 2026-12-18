-- Cenário PCT-33p: CPA-07. Depois da migration 20270419190000 + _pct04_preambulo.sql.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; v_a1 uuid := gen_random_uuid(); v_a2 uuid := gen_random_uuid();
  r jsonb; s1 text; s2 text; n int;
BEGIN
  INSERT INTO animais (id, tenant_id, fazenda_id, brinco, sexo, status, quarentena_ate, peso_atual, peso_inicial, categoria, origem)
  VALUES (v_a1, v_t, v_f, 'ZZ33P-1', 'M', 'QUARENTENA', v_hoje - 1, 300, 300, 'Boi', 'COMPRA'),
         (v_a2, v_t, v_f, 'ZZ33P-2', 'M', 'QUARENTENA', v_hoje + 5, 300, 300, 'Boi', 'COMPRA');
  -- sem sessão nenhuma (como o cron): vencido sai, não vencido fica
  PERFORM set_config('request.jwt.claims', '', true);
  r := public.liberar_quarentena_vencida_job();
  SELECT status INTO s1 FROM animais WHERE id = v_a1; SELECT status INTO s2 FROM animais WHERE id = v_a2;
  PERFORM zz04_log('job libera o vencido sem sessão e mantém o não vencido', s1 = 'ATIVO' AND s2 = 'QUARENTENA' AND (r->>'liberados')::int >= 1, s1 || '/' || s2 || ' ' || r::text);
  -- chamada da tela por perfil só de romaneios (antes devolvia sem_permissao)
  UPDATE animais SET status = 'QUARENTENA', quarentena_ate = v_hoje - 1 WHERE id = v_a1;
  PERFORM zz04_perfil('{"bovinocultura_romaneios":["read","write"]}'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  r := public.liberar_quarentena_vencida(v_t);
  RESET ROLE;
  SELECT status INTO s1 FROM animais WHERE id = v_a1;
  PERFORM zz04_log('perfil só de romaneios (escrita) libera pela tela', s1 = 'ATIVO' AND coalesce((r->>'sem_permissao')::boolean, false) = false, r::text);
  -- só leitura continua sem liberar
  UPDATE animais SET status = 'QUARENTENA', quarentena_ate = v_hoje - 1 WHERE id = v_a1;
  PERFORM zz04_perfil('{"bovinocultura_romaneios":["read"]}'::jsonb);
  SET LOCAL ROLE authenticated;
  r := public.liberar_quarentena_vencida(v_t);
  RESET ROLE;
  SELECT status INTO s1 FROM animais WHERE id = v_a1;
  PERFORM zz04_log('só leitura não libera', s1 = 'QUARENTENA' AND (r->>'sem_permissao')::boolean, r::text);
  -- o job não é chamável pelo usuário
  SET LOCAL ROLE authenticated;
  s2 := zz04_tenta('SELECT public.liberar_quarentena_vencida_job()');
  RESET ROLE;
  PERFORM zz04_log('usuário autenticado não executa o job', s2 <> 'OK', left(s2, 80));
  SELECT count(*) INTO n FROM cron.job WHERE jobname = 'quarentena-libera-diaria' AND schedule = '0 6 * * *';
  PERFORM zz04_log('agendado às 03:00 de Brasília', n = 1, n::text);
END $c$;
SELECT public.zz04_fim();
