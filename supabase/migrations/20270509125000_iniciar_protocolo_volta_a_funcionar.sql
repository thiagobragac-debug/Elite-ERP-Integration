-- Iniciar um protocolo reprodutivo (IATF) falhava em toda conta: record "new" has no field "tenant_id".
-- A trava da migration 20270504240000 lê tenant_id, e a tabela protocolo_animais não tem essa coluna.

do $guarda$
begin
  if md5(pg_get_functiondef('public.fn_manejo_animal_da_fazenda()'::regprocedure)) <> '6a334fd5c3cea4cee130c8dd1d18ce27' then
    raise exception 'fn_manejo_animal_da_fazenda mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.fn_manejo_animal_da_fazenda()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_n jsonb := to_jsonb(NEW);
    v_o jsonb := CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) END;
    v_animal uuid := nullif(v_n ->> 'animal_id', '')::uuid;
    v_lote   uuid := nullif(v_n ->> 'lote_id', '')::uuid;
    v_dono   uuid := nullif(v_n ->> 'tenant_id', '')::uuid;
    v_tenant uuid; v_fazenda uuid; v_lista uuid[];
BEGIN
    -- protocolo_animais não tem tenant_id: a empresa é a do protocolo.
    IF TG_TABLE_NAME = 'protocolo_animais' THEN
        SELECT p.tenant_id INTO v_dono FROM public.protocolos_reprodutivos p WHERE p.id = (v_n ->> 'protocolo_id')::uuid;
    END IF;
    IF auth.uid() IS NOT NULL THEN v_lista := auth_helpers.fazendas_do_usuario(); END IF;
    IF v_animal IS NOT NULL AND (TG_OP = 'INSERT' OR v_o ->> 'animal_id' IS DISTINCT FROM v_n ->> 'animal_id') THEN
        SELECT a.tenant_id, a.fazenda_id INTO v_tenant, v_fazenda FROM public.animais a WHERE a.id = v_animal;
        IF v_tenant IS DISTINCT FROM v_dono THEN
            RAISE EXCEPTION 'Animal não pertence ao mesmo tenant do registro.' USING ERRCODE = '42501';
        END IF;
        IF v_lista IS NOT NULL AND v_fazenda IS NOT NULL AND NOT (v_fazenda = ANY (v_lista)) THEN
            RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: o animal está numa fazenda que seu acesso não inclui.' USING ERRCODE = '42501';
        END IF;
    END IF;
    IF v_lote IS NOT NULL AND (TG_OP = 'INSERT' OR v_o ->> 'lote_id' IS DISTINCT FROM v_n ->> 'lote_id') THEN
        SELECT l.tenant_id, l.fazenda_id INTO v_tenant, v_fazenda FROM public.lotes l WHERE l.id = v_lote;
        IF v_tenant IS DISTINCT FROM v_dono THEN
            RAISE EXCEPTION 'Lote não pertence ao mesmo tenant do registro.' USING ERRCODE = '42501';
        END IF;
        IF v_lista IS NOT NULL AND v_fazenda IS NOT NULL AND NOT (v_fazenda = ANY (v_lista)) THEN
            RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: o lote está numa fazenda que seu acesso não inclui.' USING ERRCODE = '42501';
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;
