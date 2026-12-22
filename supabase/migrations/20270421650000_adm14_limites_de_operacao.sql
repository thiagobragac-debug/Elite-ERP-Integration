-- ADM-14: limites opcionais para baixa de animais e cancelamento de nota de venda.
-- Acima do limite, só quem tem a ação "aprovar" do módulo (ou o administrador) conclui a operação.
-- Nasce DESLIGADO (NULL): nenhuma organização muda de comportamento ao aplicar.
CREATE TABLE IF NOT EXISTS public.tenant_limites_operacao (
  tenant_id              uuid PRIMARY KEY REFERENCES public.tenants(id) ON DELETE CASCADE,
  baixa_animais_ate      integer CHECK (baixa_animais_ate IS NULL OR baixa_animais_ate >= 0),
  cancelamento_venda_ate numeric CHECK (cancelamento_venda_ate IS NULL OR cancelamento_venda_ate >= 0),
  updated_by             uuid,
  updated_at             timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.tenant_limites_operacao ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.tenant_limites_operacao FROM anon, authenticated;
GRANT SELECT ON public.tenant_limites_operacao TO authenticated;
DROP POLICY IF EXISTS tenant_limites_operacao_select ON public.tenant_limites_operacao;
CREATE POLICY tenant_limites_operacao_select ON public.tenant_limites_operacao
  FOR SELECT TO authenticated USING (auth_helpers.pode_acessar_tenant(tenant_id));

CREATE OR REPLACE FUNCTION public.salvar_limites_operacao(p_tenant_id uuid, p_baixa_animais integer, p_cancelamento_venda numeric)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_antes jsonb;
BEGIN
  IF auth.uid() IS NULL OR p_tenant_id IS NULL OR NOT auth_helpers.pode_acessar_tenant(p_tenant_id)
     OR NOT public.fn_pode_modulo('admin_config', 'write') THEN
    RAISE EXCEPTION 'Seu perfil não pode alterar os limites de operação.' USING ERRCODE = '42501';
  END IF;
  SELECT to_jsonb(l) INTO v_antes FROM public.tenant_limites_operacao l WHERE l.tenant_id = p_tenant_id;
  INSERT INTO public.tenant_limites_operacao AS l (tenant_id, baixa_animais_ate, cancelamento_venda_ate, updated_by, updated_at)
  VALUES (p_tenant_id, p_baixa_animais, p_cancelamento_venda, auth.uid(), now())
  ON CONFLICT (tenant_id) DO UPDATE
     SET baixa_animais_ate = p_baixa_animais, cancelamento_venda_ate = p_cancelamento_venda,
         updated_by = auth.uid(), updated_at = now();
  PERFORM public.fn_alcada_audita(p_tenant_id, 'tenant_limites_operacao', p_tenant_id, 'UPDATE',
    'Limites de operação alterados: baixa de animais até ' || coalesce(p_baixa_animais::text, 'sem limite')
    || '; cancelamento de venda até ' || coalesce(p_cancelamento_venda::text, 'sem limite'),
    v_antes, jsonb_build_object('baixa_animais_ate', p_baixa_animais, 'cancelamento_venda_ate', p_cancelamento_venda));
END $$;
REVOKE ALL ON FUNCTION public.salvar_limites_operacao(uuid, integer, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_limites_operacao(uuid, integer, numeric) TO authenticated;

-- Baixa de animais: conta a operação atual mais o que a mesma pessoa baixou nas últimas 24 h
-- (para o limite não ser contornado baixando um por vez).
CREATE OR REPLACE FUNCTION public.fn_limite_baixa_animais()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v record; v_limite integer; v_anteriores integer;
BEGIN
  IF auth.uid() IS NULL THEN RETURN NULL; END IF;
  FOR v IN
    SELECT d.tenant_id, count(*) AS n, array_agg(d.id) AS ids
      FROM depois d JOIN antes a ON a.id = d.id
     WHERE d.baixa_tipo IS NOT NULL AND a.baixa_tipo IS NULL
     GROUP BY d.tenant_id
  LOOP
    SELECT baixa_animais_ate INTO v_limite FROM public.tenant_limites_operacao WHERE tenant_id = v.tenant_id;
    CONTINUE WHEN v_limite IS NULL OR public.fn_pode_modulo('bovinocultura_animais', 'approve');
    SELECT count(DISTINCT an.id) INTO v_anteriores
      FROM public.audit_logs l
     CROSS JOIN LATERAL jsonb_array_elements_text(l.new_data -> 'animais') x(id)
      JOIN public.animais an ON an.id::text = x.id
     WHERE l.tenant_id = v.tenant_id AND l.user_id = auth.uid() AND l.action = 'BAIXA' AND l.entity = 'animais'
       AND l.created_at > now() - interval '24 hours'
       AND an.baixa_tipo IS NOT NULL AND NOT (an.id = ANY (v.ids));
    IF v.n + v_anteriores > v_limite THEN
      RAISE EXCEPTION 'Acima do limite de % animal(is) baixado(s) em 24 horas, a baixa precisa ser registrada por quem tem permissão de aprovar no rebanho.', v_limite
        USING ERRCODE = 'P0001';
    END IF;
  END LOOP;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS z_limite_baixa_animais ON public.animais;
CREATE TRIGGER z_limite_baixa_animais AFTER UPDATE ON public.animais
  REFERENCING OLD TABLE AS antes NEW TABLE AS depois
  FOR EACH STATEMENT EXECUTE FUNCTION public.fn_limite_baixa_animais();

CREATE OR REPLACE FUNCTION public.fn_limite_cancelamento_venda()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_limite numeric;
BEGIN
  IF auth.uid() IS NULL THEN RETURN NEW; END IF;
  SELECT cancelamento_venda_ate INTO v_limite FROM public.tenant_limites_operacao WHERE tenant_id = NEW.tenant_id;
  IF v_limite IS NOT NULL AND coalesce(OLD.valor_total, 0) > v_limite
     AND NOT public.fn_pode_modulo('comercial_pedidos', 'approve') THEN
    RAISE EXCEPTION 'Nota acima do limite de cancelamento: peça a quem tem permissão de aprovar vendas para cancelar.'
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS z_limite_cancelamento_venda ON public.notas_saida;
CREATE TRIGGER z_limite_cancelamento_venda BEFORE UPDATE OF status ON public.notas_saida
  FOR EACH ROW WHEN (NEW.status = 'canceled' AND OLD.status IS DISTINCT FROM 'canceled')
  EXECUTE FUNCTION public.fn_limite_cancelamento_venda();
