-- =============================================================================
-- PCT-02 / EST-26 · limites numéricos de Estoque por plano, valendo no servidor.
-- Decisão D-09: ao passar do limite bloqueia só o NOVO cadastro; o que existe
-- continua funcionando. Aviso a partir de 90% (fn_saas_uso_estoque, para a tela).
--
-- Campos novos em saas_plans (0 = ilimitado, igual a animals_limit/farms_limit):
--   depositos_limit  · depósitos ativos (deleted_at is null)
--   produtos_limit   · produtos ativos (deleted_at is null e is_active, sem serviços)
-- Valores aprovados: Cria 3/300 · Recria 10/1.500 · Engorda 30/5.000 · Arroba 100/30.000.
-- O trial de 14 dias segue o Cria. Enterprise e Porteira Aberta ficam ilimitados.
--
-- Só INSERT novo: quem já passou do limite não é afetado. IDEMPOTENTE.
-- NUNCA aplicar com `supabase db push`.
-- =============================================================================

ALTER TABLE public.saas_plans
  ADD COLUMN IF NOT EXISTS depositos_limit integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS produtos_limit  integer NOT NULL DEFAULT 0;

UPDATE public.saas_plans SET depositos_limit = 3,   produtos_limit = 300   WHERE name = 'Plano Cria';
UPDATE public.saas_plans SET depositos_limit = 10,  produtos_limit = 1500  WHERE name = 'Plano Recria';
UPDATE public.saas_plans SET depositos_limit = 30,  produtos_limit = 5000  WHERE name = 'Plano Engorda';
UPDATE public.saas_plans SET depositos_limit = 100, produtos_limit = 30000 WHERE name = 'Plano Arroba';
UPDATE public.saas_plans SET depositos_limit = 3,   produtos_limit = 300   WHERE name ILIKE '%trial%' AND name NOT ILIKE '%porteira%';

-- ── gatilhos: bloqueiam só o novo cadastro ───────────────────────────────────
CREATE OR REPLACE FUNCTION public.enforce_tenant_deposito_limit()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    IF NEW.tenant_id IS NULL THEN RETURN NEW; END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
    SELECT depositos_limit INTO v_limit FROM saas_plans WHERE name = v_plano LIMIT 1;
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

CREATE OR REPLACE FUNCTION public.enforce_tenant_produto_limit()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    IF NEW.tenant_id IS NULL THEN RETURN NEW; END IF;
    -- serviços não ocupam cadastro de estoque
    IF coalesce(NEW.tipo, 'produto') = 'servico' THEN RETURN NEW; END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
    SELECT produtos_limit INTO v_limit FROM saas_plans WHERE name = v_plano LIMIT 1;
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

DROP TRIGGER IF EXISTS trg_enforce_deposito_limit ON public.depositos;
CREATE TRIGGER trg_enforce_deposito_limit BEFORE INSERT ON public.depositos
    FOR EACH ROW EXECUTE FUNCTION public.enforce_tenant_deposito_limit();

DROP TRIGGER IF EXISTS trg_enforce_produto_limit ON public.produtos;
CREATE TRIGGER trg_enforce_produto_limit BEFORE INSERT ON public.produtos
    FOR EACH ROW EXECUTE FUNCTION public.enforce_tenant_produto_limit();

-- ── uso × limite, para a tela de Assinatura e o aviso a 90% ──────────────────
CREATE OR REPLACE FUNCTION public.fn_saas_uso_estoque(p_tenant uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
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
      FROM saas_plans WHERE name = v_plano LIMIT 1;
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

REVOKE ALL ON FUNCTION public.fn_saas_uso_estoque(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_saas_uso_estoque(uuid) TO authenticated;
