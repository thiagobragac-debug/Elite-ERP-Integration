-- Foto dos limites de TODAS as contas antes da migration 20270509180000. Só serve no ensaio, com ela ainda não aplicada:
-- BEGIN; + este arquivo + migration + cenario_especies_etapa2_parte1.sql. Sozinho não grava nada: a tabela é temporária.
CREATE TEMP TABLE zz_antes ON COMMIT DROP AS
  SELECT t.id, public.fn_animais_vagas(t.id) vagas, public.fn_animais_no_rebanho(t.id) usados, public.fn_addon_total(t.id, 'users') usuarios, public.fn_tolerancia_animais(t.id) tol, NULL::jsonb status
    FROM public.tenants t;
DO $foto$
DECLARE r record;
BEGIN
  FOR r IN SELECT DISTINCT ON (p.tenant_id) p.tenant_id, p.id FROM public.profiles p WHERE p.tenant_id IS NOT NULL ORDER BY p.tenant_id, p.id LOOP
    PERFORM set_config('request.jwt.claims', json_build_object('sub', r.id, 'role', 'authenticated')::text, true);
    UPDATE zz_antes SET status = public.limite_animais_status() WHERE id = r.tenant_id;
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
END $foto$;
