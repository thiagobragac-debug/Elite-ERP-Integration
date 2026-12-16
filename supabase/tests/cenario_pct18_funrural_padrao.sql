-- Cenario: novo padrao da base do Funrural na venda (BRUTO_BONIF). Roda dentro de BEGIN ... ROLLBACK junto com a migration 20270320130000.
CREATE TEMP TABLE _r(n serial, ok boolean, teste text, detalhe text);
INSERT INTO _r(ok,teste,detalhe) VALUES (
  (SELECT column_default FROM information_schema.columns WHERE table_schema='public' AND table_name='tenant_config_fiscal' AND column_name='funrural_venda_base') LIKE '%BRUTO_BONIF''%',
  '1 default da coluna e BRUTO_BONIF',
  (SELECT column_default FROM information_schema.columns WHERE table_schema='public' AND table_name='tenant_config_fiscal' AND column_name='funrural_venda_base'));
INSERT INTO _r(ok,teste,detalhe) SELECT count(*)=0, '2 nenhuma linha ficou no padrao provisorio antigo', count(*)::text FROM tenant_config_fiscal WHERE funrural_venda_base='BRUTO_BONIF_DESC';
INSERT INTO _r(ok,teste,detalhe) SELECT position('coalesce(v_base_cfg, ''BRUTO_BONIF'')' IN pg_get_functiondef(p.oid))>0 AND position('coalesce(v_base_cfg, ''BRUTO_BONIF_DESC'')' IN pg_get_functiondef(p.oid))=0, '3 fallback da funcao de acerto e BRUTO_BONIF', ''
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='registrar_acerto_romaneio';
INSERT INTO _r(ok,teste,detalhe) SELECT has_function_privilege('anon','public.registrar_acerto_romaneio(uuid,uuid,jsonb)','EXECUTE')=false AND has_function_privilege('authenticated','public.registrar_acerto_romaneio(uuid,uuid,jsonb)','EXECUTE'), '4 grants preservados (anon sem execute, authenticated com)', '';
SELECT * FROM _r ORDER BY n;
