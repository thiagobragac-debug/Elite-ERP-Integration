-- PCT-37 / ADM-09: excluir fazenda ou empresa não pode apagar contas bancárias, depósitos, certificados e
-- romaneios em silêncio. (1) as funções *_pode_excluir dizem o que depende do cadastro; (2) as 5 chaves
-- estrangeiras com CASCADE para fazendas passam a NO ACTION (como as outras 45). Fica CASCADE em
-- periodos_contabeis e periodos_rebanho (decisão do relatório). NO ACTION, e não RESTRICT, porque a
-- exclusão do tenant inteiro (saas_purge_tenants) apaga fazendas e filhos no mesmo comando.

CREATE OR REPLACE FUNCTION public.fn_dependentes_de(p_pai regclass, p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE r record; v_n bigint; v_out jsonb := '{}'::jsonb;
BEGIN
    FOR r IN
        SELECT c.conrelid::regclass::text AS tabela, a.attname AS coluna
          FROM pg_constraint c
          JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
         WHERE c.contype = 'f' AND c.confrelid = p_pai AND array_length(c.conkey, 1) = 1
    LOOP
        EXECUTE format('SELECT count(*) FROM %s WHERE %I = $1', r.tabela, r.coluna) INTO v_n USING p_id;
        IF v_n > 0 THEN
            v_out := v_out || jsonb_build_object(r.tabela, COALESCE((v_out ->> r.tabela)::bigint, 0) + v_n);
        END IF;
    END LOOP;
    RETURN v_out;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_dependentes_de(regclass, uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.fazenda_pode_excluir(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT f.tenant_id INTO v_tenant FROM fazendas f WHERE f.id = p_id;
    IF v_tenant IS NULL OR NOT (v_tenant = auth_helpers.get_auth_tenant() OR COALESCE(auth_helpers.is_saas_admin(), false)) THEN
        RAISE EXCEPTION 'Fazenda não encontrada.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('admin_config', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: sem permissão para excluir fazendas.' USING ERRCODE = '42501';
    END IF;
    RETURN public.fn_dependentes_de('public.fazendas'::regclass, p_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.unidade_pode_excluir(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT u.tenant_id INTO v_tenant FROM unidades u WHERE u.id = p_id;
    IF v_tenant IS NULL OR NOT (v_tenant = auth_helpers.get_auth_tenant() OR COALESCE(auth_helpers.is_saas_admin(), false)) THEN
        RAISE EXCEPTION 'Empresa não encontrada.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('admin_config', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: sem permissão para excluir empresas.' USING ERRCODE = '42501';
    END IF;
    RETURN public.fn_dependentes_de('public.unidades'::regclass, p_id);
END;
$function$;

REVOKE ALL ON FUNCTION public.fazenda_pode_excluir(uuid), public.unidade_pode_excluir(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fazenda_pode_excluir(uuid), public.unidade_pode_excluir(uuid) TO authenticated;

DO $$
DECLARE r record; v_def text;
BEGIN
    FOR r IN
        SELECT c.conname, c.conrelid::regclass::text AS tabela, pg_get_constraintdef(c.oid) AS def
          FROM pg_constraint c
         WHERE c.contype = 'f' AND c.confrelid = 'public.fazendas'::regclass AND c.confdeltype = 'c'
           AND c.conrelid::regclass::text IN ('depositos', 'contas_bancarias', 'lcdpr_terceiros',
                                              'certificados_digitais', 'romaneios')
    LOOP
        v_def := replace(r.def, 'ON DELETE CASCADE', 'ON DELETE NO ACTION');
        EXECUTE format('ALTER TABLE public.%s DROP CONSTRAINT %I', r.tabela, r.conname);
        -- NOT VALID: o banco real tem 2 depositos orfaos (fazenda ja inexistente); a regra vale para toda gravacao nova
        EXECUTE format('ALTER TABLE public.%s ADD CONSTRAINT %I %s NOT VALID', r.tabela, r.conname, v_def);
    END LOOP;
END $$;
