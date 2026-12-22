-- ADM-06: limites de plano deixam de "falhar aberto".
--  1) Plano gravado no cliente que não existe em saas_plans (erro de digitação, plano apagado) passa a valer os
--     limites do plano de teste, em vez de ilimitado. Isentos: sem plano, "Porteira Aberta" e BETA_FREE.
--  2) O nome do plano do cliente só pode ser gravado se existir (checado apenas quando o nome MUDA).
--  3) Renomear um plano leva os clientes junto; o plano de teste não pode ser renomeado nem apagado, e plano em uso
--     não pode ser apagado.
-- As funções de limite foram geradas a partir de pg_get_functiondef do banco vivo; só a busca do plano mudou.

CREATE OR REPLACE FUNCTION public.fn_plano_isento(p_plano text)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO 'public' AS $$
  SELECT p_plano IS NULL OR btrim(p_plano) = '' OR p_plano ILIKE '%porteira%' OR upper(btrim(p_plano)) = 'BETA_FREE';
$$;

CREATE OR REPLACE FUNCTION public.fn_plano_limites(p_plano text)
RETURNS SETOF public.saas_plans LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  RETURN QUERY SELECT * FROM public.saas_plans s WHERE lower(btrim(s.name)) = lower(btrim(p_plano))
                ORDER BY (s.name = p_plano) DESC LIMIT 1;
  IF FOUND OR public.fn_plano_isento(p_plano) THEN
    RETURN;
  END IF;
  RETURN QUERY SELECT * FROM public.saas_plans s WHERE s.name ILIKE '%trial%'
                ORDER BY (s.name = 'Plano Prenhez (Trial 14 Dias)') DESC, s.price LIMIT 1;
END $$;
REVOKE ALL ON FUNCTION public.fn_plano_limites(text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.enforce_tenant_animal_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_limit INT;
    v_count INT;
    v_tol INT;
    v_plano_nome TEXT;
BEGIN
    -- Nascimento pelo parto: nunca recusa (o excedente aparece como aviso, não como erro).
    IF COALESCE(current_setting('tauze.origem_reproducao', true), '') = '1' THEN
        RETURN NEW;
    END IF;

    SELECT plano INTO v_plano_nome FROM public.tenants WHERE id = NEW.tenant_id;
    IF v_plano_nome IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT animals_limit INTO v_limit FROM public.fn_plano_limites(v_plano_nome) sp;
    v_limit := COALESCE(v_limit, 0);

    -- 0 = ilimitado (trial/demo/plano admin/sem plano cadastrado).
    IF v_limit > 0 THEN
        v_limit := v_limit + public.fn_addon_total(NEW.tenant_id, 'animals');
        v_tol := public.fn_pecuaria_parametro(NEW.tenant_id, 'toleranciaLimiteAnimais', 0, 100000, 0)::int;
        -- Só o rebanho conta: vendidos, abatidos e mortos ficam no histórico sem ocupar vaga.
        v_count := public.fn_animais_no_rebanho(NEW.tenant_id);
        IF v_count >= v_limit + v_tol THEN
            RAISE EXCEPTION 'Limite de % animais no rebanho atingido para o plano %. Contrate um add-on ou mude de plano. (Nascimentos continuam sendo registrados.)', v_limit + v_tol, v_plano_nome;
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_tenant_deposito_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    IF NEW.tenant_id IS NULL THEN RETURN NEW; END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
    SELECT depositos_limit INTO v_limit FROM public.fn_plano_limites(v_plano) sp;
    IF coalesce(v_limit, 0) > 0 THEN
        SELECT count(*) INTO v_count FROM depositos
         WHERE tenant_id = NEW.tenant_id AND deleted_at IS NULL;
        IF v_count >= v_limit THEN
            RAISE EXCEPTION 'Seu plano % permite até % depósito(s). Mude de plano para cadastrar mais.', v_plano, v_limit;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_tenant_farm_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
    SELECT farms_limit INTO v_limit FROM public.fn_plano_limites(v_plano) sp;
    IF coalesce(v_limit, 0) > 0 THEN
        SELECT count(*) INTO v_count FROM fazendas WHERE tenant_id = NEW.tenant_id;
        IF v_count >= v_limit THEN
            RAISE EXCEPTION 'Limite de % fazenda(s) atingido para o plano %.', v_limit, v_plano;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_tenant_maquina_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    IF NEW.tenant_id IS NULL OR COALESCE(NEW.status, '') = 'inactive' THEN RETURN NEW; END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
    SELECT maquinas_limit INTO v_limit FROM public.fn_plano_limites(v_plano) sp;
    IF COALESCE(v_limit, 0) > 0 THEN
        SELECT count(*) INTO v_count FROM maquinas WHERE tenant_id = NEW.tenant_id AND status IS DISTINCT FROM 'inactive';
        IF v_count >= v_limit THEN
            RAISE EXCEPTION 'Seu plano % permite até % máquina(s) ativa(s). Dê baixa em uma máquina parada ou mude de plano para cadastrar mais.', v_plano, v_limit
                USING ERRCODE = '22023';
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_tenant_produto_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    IF NEW.tenant_id IS NULL THEN RETURN NEW; END IF;
    -- serviços não ocupam cadastro de estoque
    IF coalesce(NEW.tipo, 'produto') = 'servico' THEN RETURN NEW; END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
    SELECT produtos_limit INTO v_limit FROM public.fn_plano_limites(v_plano) sp;
    IF coalesce(v_limit, 0) > 0 THEN
        SELECT count(*) INTO v_count FROM produtos
         WHERE tenant_id = NEW.tenant_id AND deleted_at IS NULL AND coalesce(is_active, true)
           AND coalesce(tipo, 'produto') <> 'servico';
        IF v_count >= v_limit THEN
            RAISE EXCEPTION 'Seu plano % permite até % produto(s) ativo(s). Mude de plano para cadastrar mais.', v_plano, v_limit;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_tenant_user_limit()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
  IF upper(coalesce(NEW.role::text, '')) = 'SAAS_ADMIN' THEN RETURN NEW; END IF;
  SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
  IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
  SELECT users_limit INTO v_limit FROM public.fn_plano_limites(v_plano) sp;
  IF coalesce(v_limit, 0) > 0 THEN
    v_limit := v_limit + public.fn_addon_total(NEW.tenant_id, 'users');
    SELECT count(*) INTO v_count FROM tenant_membros
     WHERE tenant_id = NEW.tenant_id AND upper(coalesce(role::text, '')) <> 'SAAS_ADMIN' AND user_id <> NEW.user_id;
    IF v_count >= v_limit THEN
      RAISE EXCEPTION 'Limite de % usuário(s) atingido para o plano %. Contrate um add-on ou mude de plano.', v_limit, v_plano;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_animais_vagas(p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_plano  text;
    v_limit  int;
    v_count  int;
BEGIN
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT t.plano INTO v_plano FROM public.tenants t WHERE t.id = p_tenant_id;
    IF v_plano IS NULL THEN
        RETURN jsonb_build_object('ilimitado', true);
    END IF;

    BEGIN
        SELECT sp.animals_limit INTO v_limit FROM public.fn_plano_limites(v_plano) sp;
    EXCEPTION WHEN undefined_table OR undefined_column THEN
        v_limit := NULL;
    END;
    -- Mesma regra do gatilho enforce_tenant_animal_limit: sem limite cadastrado ou 0 = ilimitado.
    v_limit := coalesce(v_limit, 0);
    IF v_limit <= 0 THEN
        RETURN jsonb_build_object('ilimitado', true);
    END IF;
    v_limit := v_limit + public.fn_addon_total(p_tenant_id, 'animals');

    v_count := public.fn_animais_no_rebanho(p_tenant_id);

    RETURN jsonb_build_object('limite', v_limit, 'usados', v_count, 'vagas', greatest(v_limit - v_count, 0));
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_saas_uso_estoque(p_tenant uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := coalesce(p_tenant, auth_helpers.get_tenant_efetivo());
    v_plano text; v_dl int; v_pl int; v_du int; v_pu int;
BEGIN
    IF v_tenant IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_tenant) THEN
        RAISE EXCEPTION 'Acesso negado.';
    END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = v_tenant;
    SELECT coalesce(depositos_limit, 0), coalesce(produtos_limit, 0) INTO v_dl, v_pl
      FROM public.fn_plano_limites(v_plano) sp;
    IF v_plano ILIKE '%porteira%' THEN v_dl := 0; v_pl := 0; END IF;
    SELECT count(*) INTO v_du FROM depositos WHERE tenant_id = v_tenant AND deleted_at IS NULL;
    SELECT count(*) INTO v_pu FROM produtos
     WHERE tenant_id = v_tenant AND deleted_at IS NULL AND coalesce(is_active, true)
       AND coalesce(tipo, 'produto') <> 'servico';
    RETURN jsonb_build_object(
        'plano', v_plano,
        'depositos', jsonb_build_object('usados', v_du, 'limite', coalesce(v_dl, 0),
            'aviso', coalesce(v_dl, 0) > 0 AND v_du * 10 >= coalesce(v_dl, 0) * 9),
        'produtos', jsonb_build_object('usados', v_pu, 'limite', coalesce(v_pl, 0),
            'aviso', coalesce(v_pl, 0) > 0 AND v_pu * 10 >= coalesce(v_pl, 0) * 9));
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_saas_uso_frota(p_tenant uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := COALESCE(p_tenant, auth_helpers.get_tenant_efetivo());
    v_plano text; v_lim int; v_uso int;
BEGIN
    IF v_tenant IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_tenant) THEN
        RAISE EXCEPTION 'Acesso negado.';
    END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = v_tenant;
    SELECT COALESCE(maquinas_limit, 0) INTO v_lim FROM public.fn_plano_limites(v_plano) sp;
    IF v_plano ILIKE '%porteira%' THEN v_lim := 0; END IF;
    SELECT count(*) INTO v_uso FROM maquinas WHERE tenant_id = v_tenant AND status IS DISTINCT FROM 'inactive';
    RETURN jsonb_build_object('plano', v_plano, 'maquinas', jsonb_build_object('usados', v_uso, 'limite', COALESCE(v_lim, 0),
        'aviso', COALESCE(v_lim, 0) > 0 AND v_uso * 10 >= COALESCE(v_lim, 0) * 9));
END;
$function$;

CREATE OR REPLACE FUNCTION public.limite_animais_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant UUID := auth_helpers.get_tenant_efetivo();
    v_plano TEXT;
    v_base INT;
    v_addons INT;
    v_tol INT;
    v_atual INT;
    v_total INT;
BEGIN
    IF v_tenant IS NULL THEN
        RETURN jsonb_build_object('limite', 0, 'acima', false);
    END IF;
    SELECT plano INTO v_plano FROM public.tenants WHERE id = v_tenant;
    SELECT COALESCE(animals_limit, 0) INTO v_base FROM public.fn_plano_limites(v_plano) sp;
    v_base := COALESCE(v_base, 0);
    v_atual := public.fn_animais_no_rebanho(v_tenant);
    IF v_base = 0 THEN
        RETURN jsonb_build_object('limite', 0, 'atual', v_atual, 'excedente', 0, 'acima', false);
    END IF;
    v_addons := public.fn_addon_total(v_tenant, 'animals');
    v_tol := public.fn_pecuaria_parametro(v_tenant, 'toleranciaLimiteAnimais', 0, 100000, 0)::int;
    v_total := v_base + v_addons;
    RETURN jsonb_build_object(
        'plano', v_plano, 'limite_base', v_base, 'add_ons', v_addons, 'limite', v_total, 'tolerancia', v_tol,
        'atual', v_atual, 'excedente', GREATEST(v_atual - v_total, 0), 'acima', v_atual > v_total,
        'cadastro_bloqueado', v_atual >= v_total + v_tol);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_tenant_plano_existe()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.plano IS NOT DISTINCT FROM OLD.plano THEN
    RETURN NEW;
  END IF;
  -- o nome do teste é fixo no cadastro (register_new_tenant): nunca impede uma conta nova
  IF public.fn_plano_isento(NEW.plano) OR NEW.plano = 'Plano Prenhez (Trial 14 Dias)'
     OR EXISTS (SELECT 1 FROM public.saas_plans s WHERE lower(btrim(s.name)) = lower(btrim(NEW.plano))) THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'O plano "%" não existe. Escolha um plano cadastrado.', NEW.plano USING ERRCODE = '23503';
END $$;
REVOKE ALL ON FUNCTION public.fn_tenant_plano_existe() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS tenants_plano_existe ON public.tenants;
CREATE TRIGGER tenants_plano_existe BEFORE INSERT OR UPDATE OF plano ON public.tenants
  FOR EACH ROW EXECUTE FUNCTION public.fn_tenant_plano_existe();

CREATE OR REPLACE FUNCTION public.fn_saas_plano_protege_nome()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.name ILIKE '%trial%' OR EXISTS (SELECT 1 FROM public.tenants t WHERE t.plano = OLD.name OR t.plano_pendente = OLD.name) THEN
      RAISE EXCEPTION 'O plano "%" está em uso (ou é o plano de teste) e não pode ser apagado.', OLD.name USING ERRCODE = '23503';
    END IF;
    RETURN OLD;
  END IF;
  IF NEW.name IS NOT DISTINCT FROM OLD.name THEN
    RETURN NEW;
  END IF;
  IF OLD.name ILIKE '%trial%' THEN
    RAISE EXCEPTION 'O plano de teste não pode ser renomeado: o cadastro de novas contas usa este nome.' USING ERRCODE = '23503';
  END IF;
  UPDATE public.tenants SET plano = NEW.name WHERE plano = OLD.name;
  UPDATE public.tenants SET plano_pendente = NEW.name WHERE plano_pendente = OLD.name;
  UPDATE public.tenants SET settings = jsonb_set(settings, '{troca_plano_para}', to_jsonb(NEW.name))
   WHERE settings ->> 'troca_plano_para' = OLD.name;
  UPDATE public.tenants SET settings = jsonb_set(settings, '{plano_preferido}', to_jsonb(NEW.name))
   WHERE settings ->> 'plano_preferido' = OLD.name;
  UPDATE public.saas_addons a
     SET metadata = jsonb_set(a.metadata, '{eligible_plans}',
           (SELECT jsonb_agg(CASE WHEN e = OLD.name THEN NEW.name ELSE e END) FROM jsonb_array_elements_text(a.metadata -> 'eligible_plans') e))
   WHERE CASE WHEN jsonb_typeof(a.metadata -> 'eligible_plans') = 'array' THEN a.metadata -> 'eligible_plans' ? OLD.name ELSE false END;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.fn_saas_plano_protege_nome() FROM PUBLIC, anon, authenticated;
-- AFTER no UPDATE: o nome novo já existe quando os clientes são atualizados
DROP TRIGGER IF EXISTS saas_plans_renomear ON public.saas_plans;
CREATE TRIGGER saas_plans_renomear AFTER UPDATE OF name ON public.saas_plans
  FOR EACH ROW EXECUTE FUNCTION public.fn_saas_plano_protege_nome();
DROP TRIGGER IF EXISTS saas_plans_apagar ON public.saas_plans;
CREATE TRIGGER saas_plans_apagar BEFORE DELETE ON public.saas_plans
  FOR EACH ROW EXECUTE FUNCTION public.fn_saas_plano_protege_nome();
