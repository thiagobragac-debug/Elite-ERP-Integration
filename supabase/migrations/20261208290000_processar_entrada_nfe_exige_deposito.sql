-- =============================================================================
-- processar_entrada_nfe: item de estoque sem depósito é recusado (2026-12-08)
--
-- Antes: item armazenável sem deposito_id entrava na nota mas NÃO gerava movimentação
-- (o estoque simplesmente não subia, sem aviso). Agora a função recusa com
-- DEPOSITO_OBRIGATORIO (mensagem traduzida por src/lib/estoqueErros.ts) e a nota inteira
-- é desfeita. Item não armazenável (serviço) continua sem depósito.
-- Atenção: NUNCA aplicar com supabase db push.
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

            IF v_is_storable AND v_deposito_id IS NULL THEN
                RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o depósito do item % para dar entrada no estoque.', COALESCE((SELECT nome FROM public.produtos WHERE id = (v_item->>'produto_id')::uuid), v_item->>'produto_id') USING ERRCODE = 'P0001';
            END IF;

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
