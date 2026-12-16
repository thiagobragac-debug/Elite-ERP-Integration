-- PCT-38 / INT-20: reenvio (duplo clique, queda de rede) nao pode lancar duas vezes.
-- Ja idempotentes antes: abastecimento (id do formulario), compra de animais (id do lote + guarda de NF), nutricao, reproducao, remanejo.
-- Faltavam as que mexem em dinheiro:
--   * registrar_adiantamento_idem(chave, ...)      -> um unico movimento bancario por chave
--   * financeiro_criar_parcelado_idem(chave, ...)  -> um unico grupo de parcelas por chave
--   * indice unico em lotes_compra (tenant, fornecedor, nota_fiscal) para a compra sem corrida
-- Padrao de relocate_animals_idem: operacao_idempotencia(tenant_id, chave, operacao, resultado). Falha da operacao desfaz tudo (inclusive a chave).
-- Duas chamadas simultaneas com a mesma chave: a segunda espera a primeira e devolve o mesmo resultado com duplicado=true.
BEGIN;

CREATE UNIQUE INDEX IF NOT EXISTS ux_lotes_compra_nf_fornecedor
    ON public.lotes_compra (tenant_id, fornecedor_id, nota_fiscal)
 WHERE nota_fiscal IS NOT NULL AND btrim(nota_fiscal) <> '' AND status <> 'CANCELADO';

CREATE OR REPLACE FUNCTION public.fn_idem_executar(p_chave text, p_operacao text, p_tenant uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
-- Devolve o resultado guardado quando a chave ja foi usada; NULL quando esta chamada pode prosseguir.
DECLARE v_n int; v_res jsonb;
BEGIN
    IF p_chave IS NULL OR length(btrim(p_chave)) = 0 THEN
        RAISE EXCEPTION 'Chave de idempotência obrigatória.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.operacao_idempotencia (tenant_id, chave, operacao)
    VALUES (p_tenant, p_chave, p_operacao) ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 0 THEN
        SELECT resultado INTO v_res FROM public.operacao_idempotencia WHERE tenant_id = p_tenant AND chave = p_chave;
        RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('duplicado', true);
    END IF;
    RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION public.fn_idem_executar(text, text, uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.registrar_adiantamento_idem(
    p_chave text, p_parceiro uuid, p_tipo text, p_valor numeric, p_data date, p_conta uuid,
    p_descricao text DEFAULT NULL, p_contrato uuid DEFAULT NULL, p_fazenda uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo(); v_dup jsonb; v_out jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    v_dup := public.fn_idem_executar(p_chave, 'registrar_adiantamento', v_tenant);
    IF v_dup IS NOT NULL THEN RETURN v_dup; END IF;
    v_out := public.registrar_adiantamento(p_parceiro, p_tipo, p_valor, p_data, p_conta, p_descricao, p_contrato, p_fazenda);
    UPDATE public.operacao_idempotencia SET resultado = v_out WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_out || jsonb_build_object('duplicado', false);
END $$;
REVOKE ALL ON FUNCTION public.registrar_adiantamento_idem(text, uuid, text, numeric, date, uuid, text, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_adiantamento_idem(text, uuid, text, numeric, date, uuid, text, uuid, uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.financeiro_criar_parcelado_idem(
    p_chave text, p_tipo text, p_dados jsonb, p_parcelas integer, p_modo text DEFAULT 'DIVIDIR')
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo(); v_dup jsonb; v_out jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    v_dup := public.fn_idem_executar(p_chave, 'financeiro_criar_parcelado', v_tenant);
    IF v_dup IS NOT NULL THEN RETURN v_dup; END IF;
    v_out := public.financeiro_criar_parcelado(p_tipo, p_dados, p_parcelas, p_modo);
    UPDATE public.operacao_idempotencia SET resultado = v_out WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_out || jsonb_build_object('duplicado', false);
END $$;
REVOKE ALL ON FUNCTION public.financeiro_criar_parcelado_idem(text, text, jsonb, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_criar_parcelado_idem(text, text, jsonb, integer, text) TO authenticated, service_role;

COMMIT;
