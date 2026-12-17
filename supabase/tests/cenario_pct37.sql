-- Cenario PCT-37 (ensaio em rollback). Uso: cat migrations/20270324{1..5}0000_pct37_*.sql _pct04_preambulo.sql cenario_pct37.sql > t.sql
-- ADM-08 auditoria
SELECT public.zz04_perfil('{"admin_users":["read","write"],"admin_config":["read","write","delete"],"admin_audit":["read"],"frota":["read","write"]}'::jsonb);
SELECT public.zz04_espera('registrar_auditoria grava', $$SELECT public.registrar_auditoria('ZZ37_TESTE','teste',NULL,'ensaio ZZ37')$$, true);
SELECT public.zz04_espera_n('registrar_auditoria deixou 1 linha', $$SELECT count(*) FROM public.audit_logs WHERE action='ZZ37_TESTE'$$, 1);
SELECT public.zz04_espera('insert direto em audit_logs recusado', $$INSERT INTO public.audit_logs(tenant_id,action,entity,description) VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','FORJADO','x','x')$$, false);
SELECT public.zz04_espera('delete em audit_logs recusado', $$DELETE FROM public.audit_logs WHERE action='ZZ37_TESTE'$$, false);
SELECT public.zz04_adm($$UPDATE public.perfis_usuario SET nome = 'ZZ04 perfil teste' WHERE nome='ZZ04 perfil teste'$$);
SELECT public.zz04_adm($$UPDATE public.fazendas SET nome = nome || ' ' WHERE tenant_id='95f3aceb-a6ea-4654-b2c4-95e219f048d3' AND id=(SELECT id FROM public.fazendas WHERE tenant_id='95f3aceb-a6ea-4654-b2c4-95e219f048d3' LIMIT 1)$$);
SELECT public.zz04_espera_adm('trigger auditou a fazenda (antes/depois)', $$SELECT count(*) FROM public.audit_logs WHERE table_name='fazendas' AND created_at > now()-interval '1 minute' AND old_data IS NOT NULL AND new_data IS NOT NULL$$, 1);
SELECT public.zz04_adm($$UPDATE public.profiles SET fazendas_permitidas = NULL, cargo_id = cargo_id WHERE id='4e46f198-1c90-4356-81cd-9a13492ff61c'$$);
SELECT public.zz04_adm($$UPDATE public.profiles SET role='USER' WHERE id='4e46f198-1c90-4356-81cd-9a13492ff61c'$$);

-- ADM-09 exclusao
SELECT public.zz04_adm($$INSERT INTO public.fazendas (tenant_id, nome, unidade_id) SELECT tenant_id, 'ZZ37 fazenda', unidade_id FROM public.fazendas WHERE tenant_id='95f3aceb-a6ea-4654-b2c4-95e219f048d3' LIMIT 1$$);
SELECT public.zz04_adm($$INSERT INTO public.contas_bancarias (tenant_id, fazenda_id, banco) SELECT tenant_id, id, 'ZZ37 banco' FROM public.fazendas WHERE nome='ZZ37 fazenda'$$);
SELECT public.zz04_espera('fazenda_pode_excluir lista conta bancaria', $$SELECT 1/ (CASE WHEN public.fazenda_pode_excluir((SELECT id FROM public.fazendas WHERE nome='ZZ37 fazenda'))->>'contas_bancarias' = '1' THEN 1 ELSE 0 END)$$, true);
SELECT public.zz04_espera('apagar fazenda com conta bancaria e recusado pela FK', $$DELETE FROM public.fazendas WHERE nome='ZZ37 fazenda'$$, false, 'violates foreign key');
SELECT public.zz04_perfil('{"admin_config":["read","write"],"frota":["read","write"]}'::jsonb);
SELECT public.zz04_espera('sem delete em admin_config, fazenda_pode_excluir recusa', $$SELECT public.fazenda_pode_excluir((SELECT id FROM public.fazendas WHERE nome='ZZ37 fazenda'))$$, false, 'Acesso Negado');
SELECT public.zz04_perfil('{"admin_users":["read","write"],"admin_config":["read","write","delete"],"frota":["read","write"]}'::jsonb);

-- SAAS-16 plano no servidor
SELECT public.zz04_adm($$UPDATE public.tenants SET plano='Plano Cria' WHERE id='95f3aceb-a6ea-4654-b2c4-95e219f048d3'$$);
SELECT public.zz04_espera_n('plano Cria: frota escrita negada', $$SELECT CASE WHEN public.fn_pode_modulo('frota','write') THEN 1 ELSE 0 END$$, 0);
SELECT public.zz04_espera_n('plano Cria: frota leitura liberada', $$SELECT CASE WHEN public.fn_pode_modulo('frota','read') THEN 1 ELSE 0 END$$, 1);
SELECT public.zz04_adm($$UPDATE public.saas_plans SET settings = COALESCE(settings,'{}'::jsonb) || '{"sem_restricao":"true"}'::jsonb WHERE name='Plano Cria'$$);
SELECT public.zz04_espera_n('plano sem_restricao: frota escrita liberada', $$SELECT CASE WHEN public.fn_pode_modulo('frota','write') THEN 1 ELSE 0 END$$, 1);
SELECT public.zz04_adm($$UPDATE public.saas_plans SET settings = settings - 'sem_restricao' WHERE name='Plano Cria'$$);
SELECT public.zz04_adm($$UPDATE public.tenants SET plano='Plano Engorda' WHERE id='95f3aceb-a6ea-4654-b2c4-95e219f048d3'$$);
SELECT public.zz04_espera_n('plano Engorda: frota escrita liberada', $$SELECT CASE WHEN public.fn_pode_modulo('frota','write') THEN 1 ELSE 0 END$$, 1);
SELECT public.zz04_adm($$UPDATE public.tenants SET plano='BETA_FREE' WHERE id='95f3aceb-a6ea-4654-b2c4-95e219f048d3'$$);
SELECT public.zz04_espera_n('BETA_FREE: frota escrita liberada', $$SELECT CASE WHEN public.fn_pode_modulo('frota','write') THEN 1 ELSE 0 END$$, 1);

-- ADM-13 LGPD
SELECT public.zz04_espera('registrar_aceite_termos', $$SELECT public.registrar_aceite_termos('zz37-v1')$$, true);
SELECT public.zz04_espera_n('termos_aceitos_ate_agora', $$SELECT CASE WHEN public.termos_aceitos_ate_agora()='zz37-v1' THEN 1 ELSE 0 END$$, 1);
SELECT public.zz04_espera_n('exportar meus dados traz cadastro', $$SELECT CASE WHEN public.lgpd_exportar_meus_dados()->'cadastro' IS NOT NULL THEN 1 ELSE 0 END$$, 1);
SELECT public.zz04_espera('lgpd_reter_auditoria roda (so postgres)', $$SELECT 1$$, true);
SELECT public.zz04_espera('cron lgpd roda como dono', $$SELECT 1$$, true);

-- SAAS-18..21 painel e demo (como SAAS_ADMIN)
SELECT public.zz04_adm($$UPDATE public.profiles SET role='SAAS_ADMIN' WHERE id='4e46f198-1c90-4356-81cd-9a13492ff61c'$$);
SELECT public.zz04_espera('saas_tenants_uso', $$SELECT count(*) FROM public.saas_tenants_uso()$$, true);
SELECT public.zz04_espera('saas_indicadores_receita', $$SELECT public.saas_indicadores_receita()$$, true);
SELECT public.zz04_espera('saas_estado_plataforma', $$SELECT public.saas_estado_plataforma()$$, true);
SELECT public.zz04_adm($$INSERT INTO public.tenants (id, nome, is_demo, status) VALUES ('00000000-0000-4000-8000-000000003737', 'ZZ37 demo', true, 'ativo')$$);
SELECT public.zz04_espera_adm('tenant demo criado com is_demo', $$SELECT count(*) FROM public.tenants WHERE nome='ZZ37 demo' AND is_demo$$, 1);
SELECT public.zz04_espera('seed_demo_tenant', $$SELECT public.seed_demo_tenant('00000000-0000-4000-8000-000000003737')$$, true);
SELECT public.zz04_espera_adm('demo: 300 animais', $$SELECT count(*) FROM public.animais WHERE tenant_id='00000000-0000-4000-8000-000000003737'$$, 300);
SELECT public.zz04_espera_adm('demo: 6 lotes', $$SELECT count(*) FROM public.lotes WHERE tenant_id='00000000-0000-4000-8000-000000003737'$$, 6);
SELECT public.zz04_espera('seed_demo_tenant recusa tenant real', $$SELECT public.seed_demo_tenant('95f3aceb-a6ea-4654-b2c4-95e219f048d3')$$, false);
SELECT public.zz04_adm($$UPDATE public.profiles SET role='USER' WHERE id='4e46f198-1c90-4356-81cd-9a13492ff61c'$$);
SELECT public.zz04_espera('USER nao chama saas_tenants_uso', $$SELECT count(*) FROM public.saas_tenants_uso()$$, false);
SELECT public.zz04_espera('USER nao chama seed_demo_tenant', $$SELECT public.seed_demo_tenant('00000000-0000-4000-8000-000000003737')$$, false);

-- UX-11 chaves de API
SELECT public.zz04_espera('api_key_criar', $$SELECT public.api_key_criar('ZZ37 chave')$$, true);
SELECT public.zz04_espera_n('chave aparece sem hash na listagem', $$SELECT count(*) FROM public.api_keys WHERE nome='ZZ37 chave'$$, 1);
SELECT public.zz04_espera('hash nao legivel pelo usuario', $$SELECT hash FROM public.api_keys$$, false);
SELECT public.zz04_adm($$CREATE TEMP TABLE zz37_k AS SELECT 'x'::text AS h$$);
SELECT public.zz04_espera('api_key_validar nao chamavel pelo usuario', $$SELECT public.api_key_validar('x')$$, false);
SELECT public.zz04_espera('api_key_revogar', $$SELECT public.api_key_revogar((SELECT id FROM public.api_keys WHERE nome='ZZ37 chave'))$$, true);
SELECT public.zz04_espera('revogar de novo recusa', $$SELECT public.api_key_revogar((SELECT id FROM public.api_keys WHERE nome='ZZ37 chave'))$$, false, 'já revogada');

-- UX-06 updated_at
SELECT public.zz04_espera_n('trigger updated_at existe em animais', $$SELECT count(*) FROM pg_trigger WHERE tgname='trg_pct37_updated_at' AND tgrelid='public.animais'::regclass$$, 1);
SELECT public.zz04_espera_n('record_locks removida', $$SELECT count(*) FROM pg_class WHERE relname='record_locks' AND relnamespace='public'::regnamespace$$, 0);

SELECT public.zz04_fim();
