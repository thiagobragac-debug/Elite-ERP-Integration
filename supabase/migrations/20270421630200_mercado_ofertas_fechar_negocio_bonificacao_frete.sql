-- FRO-19: fechar negócio marca a oferta como aceita, bonificação por oferta e frete padrão guardado na empresa.
ALTER TABLE public.market_ofertas
  ADD COLUMN IF NOT EXISTS bonificacao numeric,
  ADD COLUMN IF NOT EXISTS contrato_id uuid REFERENCES public.contratos(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS aceita_em timestamptz;
ALTER TABLE public.market_ofertas DROP CONSTRAINT IF EXISTS market_ofertas_bonificacao_valida;
ALTER TABLE public.market_ofertas ADD CONSTRAINT market_ofertas_bonificacao_valida
  CHECK (bonificacao IS NULL OR bonificacao BETWEEN -100 AND 100);

CREATE OR REPLACE FUNCTION public.fn_market_oferta_contrato_do_cliente()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF NEW.contrato_id IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM public.contratos c WHERE c.id = NEW.contrato_id AND c.tenant_id = NEW.tenant_id) THEN
    RAISE EXCEPTION 'O contrato não pertence a este cliente.' USING ERRCODE = '23503';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.fn_market_oferta_contrato_do_cliente() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS tg_market_oferta_contrato_do_cliente ON public.market_ofertas;
CREATE TRIGGER tg_market_oferta_contrato_do_cliente BEFORE INSERT OR UPDATE OF contrato_id, tenant_id ON public.market_ofertas
  FOR EACH ROW EXECUTE FUNCTION public.fn_market_oferta_contrato_do_cliente();

-- Quem vende (comercial) pode não ter escrita em Mercado: a aceitação passa por função própria.
CREATE OR REPLACE FUNCTION public.mercado_aceitar_oferta(p_oferta uuid, p_contrato uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid; v_fazenda uuid;
BEGIN
  SELECT c.tenant_id, c.fazenda_id INTO v_tenant, v_fazenda FROM public.contratos c WHERE c.id = p_contrato;
  IF v_tenant IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_tenant) THEN
    RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '42501';
  END IF;
  IF v_fazenda IS NOT NULL THEN
    PERFORM auth_helpers.exige_fazenda(v_fazenda);
  END IF;
  IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não pode fechar negócios.' USING ERRCODE = '42501';
  END IF;
  UPDATE public.market_ofertas SET contrato_id = p_contrato, aceita_em = now()
   WHERE id = p_oferta AND tenant_id = v_tenant AND contrato_id IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Oferta não encontrada ou já aceita.' USING ERRCODE = 'P0001';
  END IF;
END $$;
REVOKE ALL ON FUNCTION public.mercado_aceitar_oferta(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mercado_aceitar_oferta(uuid, uuid) TO authenticated, service_role;

CREATE TABLE IF NOT EXISTS public.mercado_frete_padrao (
  tenant_id uuid PRIMARY KEY REFERENCES public.tenants(id) ON DELETE CASCADE,
  reais_por_km numeric CHECK (reais_por_km IS NULL OR reais_por_km > 0),
  arrobas_por_carga numeric CHECK (arrobas_por_carga IS NULL OR arrobas_por_carga > 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.mercado_frete_padrao ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.mercado_frete_padrao FROM anon;
GRANT SELECT, INSERT, UPDATE ON public.mercado_frete_padrao TO authenticated;
GRANT ALL ON public.mercado_frete_padrao TO service_role;
DROP POLICY IF EXISTS mercado_frete_padrao_select ON public.mercado_frete_padrao;
CREATE POLICY mercado_frete_padrao_select ON public.mercado_frete_padrao FOR SELECT TO authenticated
  USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS mercado_frete_padrao_insert ON public.mercado_frete_padrao;
CREATE POLICY mercado_frete_padrao_insert ON public.mercado_frete_padrao FOR INSERT TO authenticated
  WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('mercado', 'write')));
DROP POLICY IF EXISTS mercado_frete_padrao_update ON public.mercado_frete_padrao;
CREATE POLICY mercado_frete_padrao_update ON public.mercado_frete_padrao FOR UPDATE TO authenticated
  USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('mercado', 'write')))
  WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('mercado', 'write')));
DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.mercado_frete_padrao;
CREATE POLICY suporte_restringe_super_admin ON public.mercado_frete_padrao AS RESTRICTIVE FOR ALL TO authenticated
  USING (NOT (SELECT auth_helpers.is_saas_admin()) OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
         OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))
  WITH CHECK (NOT (SELECT auth_helpers.is_saas_admin()) OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
         OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]));
