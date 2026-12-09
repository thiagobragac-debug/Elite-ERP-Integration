-- Versiona 10 funcoes que existiam so no banco vivo (varredura scripts/conferir-funcoes-orfas.cjs, 09/12/2026).
-- Definicoes copiadas do banco vivo (pg_get_functiondef / pg_get_triggerdef) SEM mudanca de comportamento,
-- para um ambiente novo montado so pelas migrations ficar igual ao vivo.
--   * 4 funcoes de gatilho em uso: set_lotes_updated_at, update_animal_farm_from_lot, update_lot_and_animals_farm,
--     update_user_views_modtime (os gatilhos tambem eram so do banco vivo e entram aqui).
--   * 6 funcoes sem chamada no app, em gatilho ou em politica: check_deposito_compatibilidade, get_default_tenant,
--     get_esg_carbon_balance, get_my_tenant_id, is_admin_check, process_fifo_movement. Mantidas como estao;
--     remover e decisao do dono caso a caso.
-- Permissoes: as que no vivo nao tinham anon seguem sem anon; as outras ficam como o padrao do Supabase
-- (check_deposito_compatibilidade e get_default_tenant ainda executaveis por anon no vivo: ver observacao no relatorio do PCT-10).

CREATE OR REPLACE FUNCTION public.check_deposito_compatibilidade(p_deposito_id uuid, p_produto_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE
    v_tipo_deposito text;
    v_categoria_produto text;
    v_has_rules boolean;
    v_is_allowed boolean;
BEGIN
    SELECT tipo INTO v_tipo_deposito FROM public.depositos WHERE id = p_deposito_id;
    SELECT categoria INTO v_categoria_produto FROM public.produtos WHERE id = p_produto_id;
    
    -- Check if there are any rules for this warehouse type
    SELECT EXISTS (SELECT 1 FROM public.deposito_categorias_permitidas WHERE tipo_deposito = v_tipo_deposito) INTO v_has_rules;
    
    IF NOT v_has_rules THEN
        RETURN true; -- No rules = allowed
    END IF;
    
    -- Check if this specific category is allowed
    SELECT EXISTS (
        SELECT 1 FROM public.deposito_categorias_permitidas 
        WHERE tipo_deposito = v_tipo_deposito AND categoria_permitida = v_categoria_produto
    ) INTO v_is_allowed;
    
    RETURN v_is_allowed;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_default_tenant()
 RETURNS uuid
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT id FROM public.tenants LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.get_esg_carbon_balance(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_count INTEGER;
    v_emissao DECIMAL;
    v_sequestro DECIMAL;
BEGIN
    IF (SELECT auth_helpers.get_auth_tenant()) <> p_tenant_id THEN
        RAISE EXCEPTION 'Access Denied: Tenant mismatch';
    END IF;

    SELECT COUNT(*) INTO v_count FROM public.animais 
    WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
    
    v_emissao := v_count * 2.1;
    v_sequestro := v_count * 1.8;

    RETURN jsonb_build_object(
        'count', v_count,
        'emissao', v_emissao,
        'sequestro', v_sequestro,
        'balanco_liquido', v_emissao * 1.1 - v_sequestro
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_tenant_id()
 RETURNS uuid
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'auth'
AS $function$
  SELECT tenant_id FROM public.profiles WHERE id = auth.uid() LIMIT 1;
$function$;

CREATE OR REPLACE FUNCTION public.is_admin_check()
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO 'public', 'auth'
AS $function$
BEGIN
  RETURN EXISTS (
    SELECT 1 FROM public.profiles 
    WHERE id = auth.uid() AND role = 'ADMIN'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.process_fifo_movement(p_produto_id uuid, p_deposito_id uuid, p_quantidade numeric, p_tipo text, p_valor_unitario numeric, p_fazenda_id uuid, p_tenant_id uuid, p_responsavel text, p_origem_destino text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    remaining_qty numeric := p_quantidade;
    lot_record RECORD;
    take_qty numeric;
    v_is_compatible boolean;
    v_cap_maxima numeric;
    v_saldo_atual numeric;
BEGIN
    IF (SELECT auth_helpers.get_auth_tenant()) <> p_tenant_id THEN
        RAISE EXCEPTION 'Access Denied: Tenant mismatch';
    END IF;

    SELECT public.check_deposito_compatibilidade(p_deposito_id, p_produto_id) INTO v_is_compatible;
    IF NOT v_is_compatible THEN
        RAISE EXCEPTION 'Incompatibilidade: Este insumo não pode ser armazenado neste tipo de depósito.';
    END IF;

    IF p_tipo = 'IN' THEN
        SELECT capacidade_maxima INTO v_cap_maxima FROM public.depositos WHERE id = p_deposito_id;
        IF v_cap_maxima > 0 THEN
            SELECT COALESCE(SUM(CASE WHEN tipo = 'IN' THEN quantidade ELSE -quantidade END), 0) 
            INTO v_saldo_atual 
            FROM public.movimentacoes_estoque 
            WHERE deposito_id = p_deposito_id;
            
            IF (v_saldo_atual + p_quantidade) > v_cap_maxima THEN
                RAISE EXCEPTION 'Capacidade Excedida: O depósito não comporta este volume adicional (Disponível: %).', (v_cap_maxima - v_saldo_atual);
            END IF;
        END IF;
    END IF;

    INSERT INTO public.movimentacoes_estoque (
        produto_id, deposito_id, quantidade, tipo, valor_unitario, 
        fazenda_id, tenant_id, responsavel, origem_destino, 
        saldo_fifo, data_movimentacao
    ) VALUES (
        p_produto_id, p_deposito_id, p_quantidade, p_tipo, p_valor_unitario, 
        p_fazenda_id, p_tenant_id, p_responsavel, p_origem_destino,
        CASE WHEN p_tipo = 'IN' THEN p_quantidade ELSE 0 END,
        CURRENT_DATE
    );

    IF p_tipo = 'OUT' THEN
        FOR lot_record IN 
            SELECT id, saldo_fifo 
            FROM public.movimentacoes_estoque 
            WHERE produto_id = p_produto_id 
              AND deposito_id = p_deposito_id 
              AND tipo = 'IN' 
              AND saldo_fifo > 0
            ORDER BY data_movimentacao ASC, created_at ASC
        LOOP
            IF remaining_qty <= 0 THEN
                EXIT;
            END IF;

            take_qty := LEAST(remaining_qty, lot_record.saldo_fifo);
            
            UPDATE public.movimentacoes_estoque 
            SET saldo_fifo = saldo_fifo - take_qty 
            WHERE id = lot_record.id;

            remaining_qty := remaining_qty - take_qty;
        END LOOP;
    END IF;

    UPDATE public.produtos
    SET 
        estoque_atual = (
            SELECT SUM(CASE WHEN tipo = 'IN' THEN quantidade ELSE -quantidade END)
            FROM public.movimentacoes_estoque
            WHERE produto_id = p_produto_id
        ),
        custo_medio = (
            SELECT COALESCE(SUM(saldo_fifo * valor_unitario) / NULLIF(SUM(saldo_fifo), 0), 0)
            FROM public.movimentacoes_estoque
            WHERE produto_id = p_produto_id AND tipo = 'IN' AND saldo_fifo > 0
        )
    WHERE id = p_produto_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.set_lotes_updated_at()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_animal_farm_from_lot()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_fazenda_id UUID;
BEGIN
    IF NEW.lote_id IS NOT NULL THEN
        -- Get the fazenda_id from the lot
        SELECT fazenda_id INTO v_fazenda_id FROM public.lotes WHERE id = NEW.lote_id;
        IF v_fazenda_id IS NOT NULL THEN
            NEW.fazenda_id := v_fazenda_id;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_lot_and_animals_farm()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_fazenda_id UUID;
BEGIN
    IF (TG_OP = 'INSERT' AND NEW.pasto_id IS NOT NULL) OR 
       (TG_OP = 'UPDATE' AND (OLD.pasto_id IS NULL OR NEW.pasto_id IS DISTINCT FROM OLD.pasto_id) AND NEW.pasto_id IS NOT NULL) THEN
        -- Get the fazenda_id from the associated pasto
        SELECT fazenda_id INTO v_fazenda_id FROM public.pastos WHERE id = NEW.pasto_id;
        
        -- Update the lot's fazenda_id to match the pasture's fazenda_id
        NEW.fazenda_id := v_fazenda_id;
        
        -- Update all animals in this lot to have the same fazenda_id
        IF TG_OP = 'UPDATE' THEN
            UPDATE public.animais 
            SET fazenda_id = v_fazenda_id 
            WHERE lote_id = NEW.id;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_user_views_modtime()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$function$;

-- Gatilhos (definicao viva)
CREATE OR REPLACE TRIGGER trg_lotes_updated_at BEFORE UPDATE ON public.lotes FOR EACH ROW EXECUTE FUNCTION set_lotes_updated_at();
CREATE OR REPLACE TRIGGER trg_update_animal_farm_from_lot BEFORE INSERT OR UPDATE ON public.animais FOR EACH ROW EXECUTE FUNCTION update_animal_farm_from_lot();
CREATE OR REPLACE TRIGGER trg_update_lot_and_animals_farm BEFORE INSERT OR UPDATE ON public.lotes FOR EACH ROW EXECUTE FUNCTION update_lot_and_animals_farm();
CREATE OR REPLACE TRIGGER update_user_views_modtime BEFORE UPDATE ON public.user_views FOR EACH ROW EXECUTE FUNCTION update_user_views_modtime();

-- Permissoes: sem PUBLIC/anon onde o vivo ja nao tinha.
REVOKE ALL ON FUNCTION public.get_esg_carbon_balance(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_esg_carbon_balance(uuid, uuid) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.get_my_tenant_id() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_tenant_id() TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.is_admin_check() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_admin_check() TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.process_fifo_movement(uuid, uuid, numeric, text, numeric, uuid, uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.process_fifo_movement(uuid, uuid, numeric, text, numeric, uuid, uuid, text, text) TO authenticated, service_role;
