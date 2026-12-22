-- FIN-17: código do imóvel do LCDPR fixo na fazenda e selo do ano entregue (alerta de divergência).

ALTER TABLE public.fazendas ADD COLUMN IF NOT EXISTS lcdpr_cod_imovel integer;

-- mesma ordem que a tela usava (criação, id): nada muda de número na virada
UPDATE public.fazendas f SET lcdpr_cod_imovel = o.n
  FROM (SELECT id, row_number() OVER (PARTITION BY tenant_id ORDER BY created_at, id) AS n FROM public.fazendas) o
 WHERE o.id = f.id AND f.lcdpr_cod_imovel IS NULL;

CREATE OR REPLACE FUNCTION public.fn_fazenda_cod_imovel()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP = 'UPDATE' AND OLD.lcdpr_cod_imovel IS NOT NULL THEN
        NEW.lcdpr_cod_imovel := OLD.lcdpr_cod_imovel;
        RETURN NEW;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('lcdpr_cod_imovel:' || coalesce(NEW.tenant_id::text, '')));
    SELECT coalesce(max(lcdpr_cod_imovel), 0) + 1 INTO NEW.lcdpr_cod_imovel
      FROM fazendas WHERE tenant_id = NEW.tenant_id;
    RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_fazenda_cod_imovel ON public.fazendas;
CREATE TRIGGER trg_fazenda_cod_imovel BEFORE INSERT OR UPDATE OF lcdpr_cod_imovel ON public.fazendas
    FOR EACH ROW EXECUTE FUNCTION public.fn_fazenda_cod_imovel();

CREATE TABLE IF NOT EXISTS public.lcdpr_selos (
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    ano integer NOT NULL CHECK (ano BETWEEN 2000 AND 2200),
    hash_financeiro text NOT NULL,
    selado_em timestamptz NOT NULL DEFAULT now(),
    selado_por uuid,
    PRIMARY KEY (tenant_id, ano)
);
ALTER TABLE public.lcdpr_selos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lcdpr_selos FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.fn_lcdpr_hash_financeiro(p_tenant uuid, p_ano integer)
 RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
    SELECT md5(coalesce(string_agg(concat_ws('|', id, data, valor_movimento, conta_bancaria_id), ';' ORDER BY id), ''))
      FROM titulos_baixas
     WHERE tenant_id = p_tenant AND NOT coalesce(estornada, false)
       AND data >= make_date(p_ano, 1, 1) AND data < make_date(p_ano + 1, 1, 1);
$function$;

CREATE OR REPLACE FUNCTION public.lcdpr_selar_ano(p_ano integer)
 RETURNS timestamptz LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo(); v_em timestamptz;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode selar o LCDPR.' USING ERRCODE = '42501';
    END IF;
    INSERT INTO lcdpr_selos (tenant_id, ano, hash_financeiro, selado_por)
    VALUES (v_tenant, p_ano, fn_lcdpr_hash_financeiro(v_tenant, p_ano), auth.uid())
    ON CONFLICT (tenant_id, ano) DO UPDATE
       SET hash_financeiro = EXCLUDED.hash_financeiro, selado_em = now(), selado_por = EXCLUDED.selado_por
    RETURNING selado_em INTO v_em;
    RETURN v_em;
END $function$;

CREATE OR REPLACE FUNCTION public.lcdpr_verificar_selo(p_ano integer)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo(); v_s record;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_s FROM lcdpr_selos WHERE tenant_id = v_tenant AND ano = p_ano;
    IF NOT FOUND THEN RETURN jsonb_build_object('selado', false); END IF;
    RETURN jsonb_build_object('selado', true, 'selado_em', v_s.selado_em,
        'divergente', v_s.hash_financeiro <> fn_lcdpr_hash_financeiro(v_tenant, p_ano));
END $function$;

REVOKE ALL ON FUNCTION public.fn_lcdpr_hash_financeiro(uuid, integer), public.fn_fazenda_cod_imovel() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.lcdpr_selar_ano(integer), public.lcdpr_verificar_selo(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lcdpr_selar_ano(integer), public.lcdpr_verificar_selo(integer) TO authenticated;
