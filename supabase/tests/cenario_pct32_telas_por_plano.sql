-- PCT-32 — telas por plano no servidor (SAN-23). Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306200000.
-- Usa um ADMIN de tenant de teste e o SAAS_ADMIN do dono; tudo (plano do tenant, settings do plano) é revertido no fim.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  U uuid := '17ac50bf-3532-477e-9667-769385bc65fd'; TT uuid := 'd36f172a-e930-4106-93d2-c79dd3d571d2'; SA uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  b boolean;
BEGIN
  UPDATE tenants SET plano = 'Plano Cria', trial_ends_at = NULL, status = 'ativo' WHERE id = TT;
  PERFORM set_config('request.jwt.claims', json_build_object('sub',U,'role','authenticated')::text, true);
  -- 1) bandeira desligada (padrão): nada muda, mesmo para tela fora da lista do plano
  UPDATE saas_plans SET settings = COALESCE(settings,'{}'::jsonb) - 'restringir_telas_no_servidor' WHERE name = 'Plano Cria';
  INSERT INTO _r(ok,teste,detalhe) VALUES (fn_pode_modulo('bovinocultura_confinamento','write') IS TRUE,'T1 padrão (bandeira desligada): confinamento continua liberado fora da lista do plano', fn_pode_modulo('bovinocultura_confinamento','write')::text);
  -- 2) bandeira ligada: tela fora da lista bloqueia ESCRITA, mantém leitura; tela da lista segue liberada
  UPDATE saas_plans SET settings = COALESCE(settings,'{}'::jsonb) || '{"restringir_telas_no_servidor": true}'::jsonb WHERE name = 'Plano Cria';
  INSERT INTO _r(ok,teste,detalhe) VALUES (fn_pode_modulo('bovinocultura_confinamento','write') IS FALSE,'T2 bandeira ligada: confinamento (fora do plano Cria) recusa escrita', fn_pode_modulo('bovinocultura_confinamento','write')::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (fn_pode_modulo('bovinocultura_confinamento','read') IS TRUE,'T3 leitura da tela fora do plano continua liberada (histórico em downgrade)', fn_pode_modulo('bovinocultura_confinamento','read')::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (fn_pode_modulo('bovinocultura_reproducao','write') IS TRUE AND fn_pode_modulo('bovinocultura_sanidade','write') IS TRUE,'T4 reprodução e sanidade (na lista do plano Cria) seguem liberadas', fn_pode_modulo('bovinocultura_sanidade','write')::text);
  -- 3) plano sem lista de módulos não restringe, mesmo com a bandeira
  UPDATE saas_plans SET modules = '[]'::jsonb WHERE name = 'Plano Cria';
  INSERT INTO _r(ok,teste,detalhe) VALUES (fn_pode_modulo('bovinocultura_confinamento','write') IS TRUE,'T5 plano sem lista de módulos = sem restrição', fn_pode_modulo('bovinocultura_confinamento','write')::text);
  -- 4) módulo que não é tela de Bovinocultura mapeada não é afetado
  INSERT INTO _r(ok,teste,detalhe) VALUES (fn_pode_modulo('admin_usuarios','write') IS TRUE,'T6 admin_* segue liberado', fn_pode_modulo('admin_usuarios','write')::text);
  -- 5) SAAS_ADMIN (super admin do dono) nunca é restringido
  PERFORM set_config('request.jwt.claims', json_build_object('sub',SA,'role','authenticated', 'aal', 'aal2')::text, true);
  UPDATE saas_plans SET modules = (SELECT modules FROM saas_plans WHERE name = 'Plano Recria') WHERE name = 'Plano Cria';
  INSERT INTO _r(ok,teste,detalhe) VALUES (fn_pode_modulo('bovinocultura_confinamento','write') IS TRUE,'T7 super admin do suporte (SAAS_ADMIN) nunca é restringido', fn_pode_modulo('bovinocultura_confinamento','write')::text);
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 TELAS POR PLANO (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
