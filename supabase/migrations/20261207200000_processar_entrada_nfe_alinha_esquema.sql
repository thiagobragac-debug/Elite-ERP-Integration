-- =============================================================================
-- processar_entrada_nfe: alinha as colunas com o esquema real (2026-12-07)
--
-- A função inseria em colunas que não existem (notas_fiscais.fazenda_id/fornecedor_id/
-- numero; nota_fiscal_itens.nota_id/xml_ncm/valor_total; movimentacoes_estoque.documento_id),
-- então qualquer chamada falhava. Nenhum código do front a chama hoje e as tabelas estão
-- vazias. Mapeamento: fazenda_id->company_id, fornecedor_id->parceiro_id, numero->numero_nota,
-- nota_id->nota_fiscal_id, valor_total->total, xml_ncm->ncm; o vínculo da movimentação
-- com a nota vai em observacao. Mantém a guarda de tenant/permissão da onda 7.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================
CREATE OR REPLACE FUNCTION public.processar_entrada_nfe(payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_tenant_id uuid;
    v_company_id uuid;
    v_nota_id uuid;
    v_item jsonb;
    v_parcela jsonb;
    v_deposito_id uuid;
    v_is_storable boolean;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND ((payload->>'tenant_id')::uuid IS DISTINCT FROM auth_helpers.get_auth_tenant() OR NOT public.fn_pode_modulo('compras', 'write')) THEN RAISE EXCEPTION 'Acesso Negado: tenant ou permissao invalidos para lancar nota de entrada.' USING ERRCODE = '42501'; END IF;
    v_tenant_id := (payload->>'tenant_id')::uuid;
    v_company_id := NULLIF(payload->>'company_id', '')::uuid;

    INSERT INTO public.notas_fiscais (
        tenant_id, company_id, chave_acesso, numero_nota, serie,
        data_emissao, parceiro_id, valor_total, status, tipo
    ) VALUES (
        v_tenant_id,
        v_company_id,
        payload->>'access_key',
        payload->>'invoice_number',
        payload->>'series',
        (payload->>'issue_date')::date,
        NULLIF(payload->>'supplier_id', '')::uuid,
        (payload->>'total_value')::numeric,
        'PROCESSADA',
        'ENTRADA'
    ) RETURNING id INTO v_nota_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'items')
    LOOP
        IF (v_item->>'produto_id') IS NOT NULL AND (v_item->>'produto_id') != '' THEN
            v_deposito_id := NULLIF(v_item->>'deposito_id', '')::uuid;

            INSERT INTO public.nota_fiscal_itens (
                tenant_id, nota_fiscal_id, produto_id, deposito_id,
                quantidade, preco_unitario, total, ncm
            ) VALUES (
                v_tenant_id,
                v_nota_id,
                (v_item->>'produto_id')::uuid,
                v_deposito_id,
                (v_item->>'quantidade')::numeric,
                (v_item->>'preco_unitario')::numeric,
                (v_item->>'total')::numeric,
                v_item->>'xml_ncm'
            );

            SELECT COALESCE(is_storable, true) INTO v_is_storable
            FROM public.produtos WHERE id = (v_item->>'produto_id')::uuid;

            IF v_is_storable AND v_deposito_id IS NOT NULL THEN
                INSERT INTO public.movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                    custo_unitario, origem, observacao
                ) VALUES (
                    v_tenant_id,
                    v_company_id,
                    (v_item->>'produto_id')::uuid,
                    v_deposito_id,
                    'ENTRADA',
                    (v_item->>'quantidade')::numeric,
                    (v_item->>'preco_unitario')::numeric,
                    'NF-E',
                    'nota_fiscal_id=' || v_nota_id::text
                );
            END IF;
        END IF;
    END LOOP;

    IF (payload->>'generate_financial')::boolean = true THEN
        FOR v_parcela IN SELECT * FROM jsonb_array_elements(payload->'installments')
        LOOP
            INSERT INTO public.contas_pagar (
                tenant_id, fazenda_id, fornecedor_id, descricao,
                valor_total, data_vencimento, status
            ) VALUES (
                v_tenant_id,
                v_company_id,
                NULLIF(payload->>'supplier_id', '')::uuid,
                'NF-e ' || (payload->>'invoice_number') || ' - Parcela ' || (v_parcela->>'id'),
                (v_parcela->>'value')::numeric,
                (v_parcela->>'dueDate')::date,
                'PENDENTE'
            );
        END LOOP;
    END IF;

    RETURN v_nota_id;
END;
$function$;

NOTIFY pgrst, 'reload schema';
