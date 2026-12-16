-- PCT-36c (FRO-24, b e c):
--  (c) limite de maquinas por plano (saas_plans.maquinas_limit, 0 = ilimitado, igual aos demais *_limit). A migration NAO define
--      valores por plano: ninguem perde o que usa hoje; o dono fixa o numero de cada plano. Bloqueia so o NOVO cadastro e
--      conta as maquinas nao baixadas (status diferente de 'inactive').
--  (b) subpermissoes frota_fretes e frota_bomba: fn_pode_modulo ja cai para 'frota' quando o perfil nao tem a chave propria,
--      entao perfis atuais seguem iguais; um perfil com a chave propria passa a valer so para aquela tela. O frete de
--      PRESTACAO (gera conta a receber) passa a exigir tambem escrita no Financeiro.
ALTER TABLE public.saas_plans ADD COLUMN IF NOT EXISTS maquinas_limit integer NOT NULL DEFAULT 0 CHECK (maquinas_limit >= 0);

CREATE OR REPLACE FUNCTION public.enforce_tenant_maquina_limit()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    IF NEW.tenant_id IS NULL OR COALESCE(NEW.status, '') = 'inactive' THEN RETURN NEW; END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
    SELECT maquinas_limit INTO v_limit FROM saas_plans WHERE name = v_plano LIMIT 1;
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
DROP TRIGGER IF EXISTS trg_enforce_maquina_limit ON public.maquinas;
CREATE TRIGGER trg_enforce_maquina_limit BEFORE INSERT ON public.maquinas
    FOR EACH ROW EXECUTE FUNCTION public.enforce_tenant_maquina_limit();

CREATE OR REPLACE FUNCTION public.fn_saas_uso_frota(p_tenant uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := COALESCE(p_tenant, auth_helpers.get_tenant_efetivo());
    v_plano text; v_lim int; v_uso int;
BEGIN
    IF v_tenant IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_tenant) THEN
        RAISE EXCEPTION 'Acesso negado.';
    END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = v_tenant;
    SELECT COALESCE(maquinas_limit, 0) INTO v_lim FROM saas_plans WHERE name = v_plano LIMIT 1;
    IF v_plano ILIKE '%porteira%' THEN v_lim := 0; END IF;
    SELECT count(*) INTO v_uso FROM maquinas WHERE tenant_id = v_tenant AND status IS DISTINCT FROM 'inactive';
    RETURN jsonb_build_object('plano', v_plano, 'maquinas', jsonb_build_object('usados', v_uso, 'limite', COALESCE(v_lim, 0),
        'aviso', COALESCE(v_lim, 0) > 0 AND v_uso * 10 >= COALESCE(v_lim, 0) * 9));
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_saas_uso_frota(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_saas_uso_frota(uuid) TO authenticated;

-- ── permissoes de frete e bomba (aditivas: nao mexem nas funcoes de gravacao) ──
CREATE OR REPLACE FUNCTION public.fn_frota_permissao_frete_bomba()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_mod text := CASE TG_TABLE_NAME WHEN 'frota_bomba_fechamentos' THEN 'frota_bomba' ELSE 'frota_fretes' END;
    v_acao text := CASE TG_OP WHEN 'DELETE' THEN 'delete' ELSE 'write' END;
    v_row record;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN COALESCE(NEW, OLD);
    END IF;
    IF NOT public.fn_pode_modulo(v_mod, v_acao) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para %.',
            CASE v_mod WHEN 'frota_bomba' THEN 'alterar a bomba interna' ELSE 'alterar fretes' END USING ERRCODE = '42501';
    END IF;
    IF TG_TABLE_NAME = 'frota_fretes' THEN
        v_row := COALESCE(NEW, OLD);
        IF v_row.tipo = 'PRESTACAO' AND NOT public.fn_pode_modulo('financeiro', CASE TG_OP WHEN 'DELETE' THEN 'delete' ELSE 'write' END) THEN
            RAISE EXCEPTION 'Acesso Negado: frete de prestação a terceiros gera conta a receber e exige permissão no Financeiro.' USING ERRCODE = '42501';
        END IF;
    END IF;
    RETURN COALESCE(NEW, OLD);
END;
$function$;
DROP TRIGGER IF EXISTS tg_frota_frete_permissao ON public.frota_fretes;
CREATE TRIGGER tg_frota_frete_permissao BEFORE INSERT OR UPDATE OR DELETE ON public.frota_fretes
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_permissao_frete_bomba();
DROP TRIGGER IF EXISTS tg_frota_bomba_permissao ON public.frota_bomba_fechamentos;
CREATE TRIGGER tg_frota_bomba_permissao BEFORE INSERT OR UPDATE OR DELETE ON public.frota_bomba_fechamentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_permissao_frete_bomba();
