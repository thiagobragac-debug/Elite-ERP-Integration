-- PCT-04e: proximo_numero_documento (numeração de pedido de venda e nota de saída) só para quem escreve em Vendas.
-- Antes só conferia o tenant: qualquer usuário logado podia consumir a sequência de numeração da empresa.
-- criar_pedido_venda e registrar_nota_saida a chamam com a sessão do próprio usuário (já exigem comercial_pedidos:write).
CREATE OR REPLACE FUNCTION public.proximo_numero_documento(p_tenant uuid, p_tipo text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_seed bigint := 0;
    v_n    bigint;
BEGIN
    IF p_tenant IS NULL OR NOT (p_tenant = auth_helpers.get_auth_tenant() OR auth_helpers.suporte_sessao_vigente(p_tenant)) THEN
        RAISE EXCEPTION 'Empresa inválida para gerar numeração.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_acao_modulo_ou_tela('comercial', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para gerar numeração de documentos de venda.' USING ERRCODE = '42501';
    END IF;
    IF p_tipo NOT IN ('pedido_venda', 'nota_saida') THEN
        RAISE EXCEPTION 'Tipo de documento desconhecido: %', p_tipo;
    END IF;

    -- Primeira vez: parte do maior número que já existe (dados anteriores à sequência).
    IF NOT EXISTS (SELECT 1 FROM public.doc_sequences WHERE tenant_id = p_tenant AND tipo = p_tipo) THEN
        IF p_tipo = 'pedido_venda' THEN
            SELECT COALESCE(MAX(substring(numero_pedido FROM '^PV-(\d{1,9})$')::bigint), 0) INTO v_seed
              FROM public.pedidos_venda WHERE tenant_id = p_tenant;
        ELSE
            SELECT COALESCE(MAX(numero_nota::bigint), 0) INTO v_seed
              FROM public.notas_saida WHERE tenant_id = p_tenant AND numero_nota ~ '^\d{1,9}$';
        END IF;
    END IF;

    INSERT INTO public.doc_sequences AS s (tenant_id, tipo, ultimo)
    VALUES (p_tenant, p_tipo, v_seed + 1)
    ON CONFLICT (tenant_id, tipo) DO UPDATE SET ultimo = s.ultimo + 1
    RETURNING ultimo INTO v_n;

    RETURN CASE WHEN p_tipo = 'pedido_venda' THEN 'PV-' || lpad(v_n::text, 4, '0') ELSE v_n::text END;
END
$function$;
