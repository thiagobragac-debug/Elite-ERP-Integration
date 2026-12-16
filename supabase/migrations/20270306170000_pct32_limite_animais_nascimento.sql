-- PCT-32 (REP-09, decisão do dono em 15/12/2026): o limite de animais do plano NÃO recusa nascimento nem trava os animais já
-- cadastrados. O parto/nascimento é sempre gravado (o bezerro existe de fato); acima do limite a tela mostra faixa com chamada
-- para add-on/upgrade (RPC limite_animais_status). Fica BLOQUEADA a entrada discricionária de animal novo (cadastro manual,
-- compra, importação em lote), com tolerância configurável por fazenda (configuracoes.pecuaria.toleranciaLimiteAnimais, padrão 0).
-- A criação do bezerro pelo parto passa pelo register_reproduction_event, que marca a transação com tauze.origem_reproducao = '1'.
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

    SELECT animals_limit INTO v_limit FROM public.saas_plans WHERE name = v_plano_nome LIMIT 1;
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
    SELECT COALESCE(animals_limit, 0) INTO v_base FROM public.saas_plans WHERE name = v_plano LIMIT 1;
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
GRANT EXECUTE ON FUNCTION public.limite_animais_status() TO authenticated;
