-- PCT-09 (rodada de pendências 16/12): a saída de insumo da etapa de reforma de pasto (origem_destino 'REFORMA_PASTO') passa a ser
-- lançamento de DOCUMENTO na guarda de estorno (INT-19): não se estorna linha a linha pela tela de Movimentações, porque o custo
-- já foi para a reforma (reformas_pasto.custo_total / custo_formacao_ha) e o estoque devolvido deixaria a reforma com custo a mais.
-- Só muda o texto/regra de fn_movimentacao_documento_origem (a guarda fn_movimentacao_protege_documento já a chama).
-- Parte da definição VIVA de 16/12/2026; a trava abaixo aborta se ela mudou (md5 da definição viva no momento da escrita).

DO $guarda$
BEGIN
    IF md5(pg_get_functiondef('public.fn_movimentacao_documento_origem(text,text,text)'::regprocedure))
       IS DISTINCT FROM 'ccaaedd87bbc41c043e9f93efcf0cb00' THEN
        RAISE EXCEPTION 'fn_movimentacao_documento_origem mudou desde a escrita desta migration: refaça a partir da definição viva.';
    END IF;
END
$guarda$;

CREATE OR REPLACE FUNCTION public.fn_movimentacao_documento_origem(p_origem text, p_observacao text, p_origem_destino text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE
        WHEN COALESCE(p_observacao, '') ~ '^manutencao_item:' OR COALESCE(p_origem_destino, '') ~* '^Manuten[cç][aã]o'
            THEN 'Esta saída é de uma peça lançada em ordem de serviço: remova a peça na OS (Frota > Manutenções) e o estoque volta sozinho.'
        WHEN COALESCE(p_observacao, '') ~ '^abastecimento_id:' OR COALESCE(p_origem_destino, '') ~* '^Abastecimento'
            THEN 'Esta saída é de um abastecimento: exclua o abastecimento em Frota > Abastecimentos e o estoque volta sozinho.'
        WHEN COALESCE(p_observacao, '') ~ '^(trato_id|estorno_trato_id):' OR COALESCE(p_origem_destino, '') ~* '^(Trato|Estorno de Trato)'
            THEN 'Este lançamento é de um trato: estorne o trato em Nutrição.'
        WHEN COALESCE(p_origem_destino, '') ~* '^\[ESTORNO'
            THEN 'Este lançamento já é o estorno de um manejo excluído e não pode ser estornado de novo.'
        WHEN COALESCE(p_origem_destino, '') LIKE '%[REF:%' OR COALESCE(p_origem_destino, '') ~* '^(Manejo|Protocolo Reprodutivo)'
            THEN 'Este lançamento é de um manejo: exclua ou estorne o manejo em Sanidade ou Reprodução e o estoque volta sozinho.'
        WHEN COALESCE(p_origem_destino, '') ~* '^Nota Fiscal Sa[ií]da' OR COALESCE(p_origem, '') = 'VENDA'
            THEN 'Este lançamento é de uma nota fiscal de saída: cancele a nota em Vendas.'
        WHEN COALESCE(p_origem_destino, '') ~* '^Nota Fiscal' OR COALESCE(p_origem, '') = 'COMPRA'
            THEN 'Este lançamento é de uma nota fiscal de entrada: exclua a nota em Compras.'
        WHEN COALESCE(p_origem_destino, '') ~* '^REFORMA_PASTO'
            THEN 'Esta saída é de uma etapa de reforma de pasto: o custo já está na reforma. Para corrigir, ajuste a reforma em Bovinocultura > Pastos ou faça uma nova contagem de inventário.'
        WHEN COALESCE(p_origem_destino, '') ~* '^Barter'
            THEN 'Este lançamento é do recebimento de um contrato de barter: desfaça pelo contrato.'
        WHEN COALESCE(p_origem_destino, '') ~* '^Venda'
            THEN 'Este lançamento é de uma venda: desfaça pelo documento da venda.'
        WHEN COALESCE(p_origem, '') = 'INVENTARIO'
            THEN 'Este lançamento é um ajuste de inventário: para corrigir, faça uma nova contagem.'
        ELSE NULL
    END;
$function$;
