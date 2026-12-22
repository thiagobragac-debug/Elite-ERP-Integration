-- Lote 7 da análise de 22/12/2026 (B-15, C-02, C-03).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270423700000_romaneio_indenizacao_nf_gado.sql
-- NUNCA usar db push.

CREATE OR REPLACE FUNCTION pg_temp.remenda(p_funcao text, p_pares text[])
RETURNS void
LANGUAGE plpgsql
AS $fn$
DECLARE
  v_oid oid := (SELECT oid FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname = p_funcao);
  v_def text := replace(pg_get_functiondef(v_oid), E'\r', '');
  i int;
BEGIN
  IF v_def LIKE '%/*lote7*/%' THEN
    RETURN;
  END IF;
  FOR i IN 1 .. array_length(p_pares, 1) LOOP
    IF (length(v_def) - length(replace(v_def, p_pares[i][1], ''))) <> length(p_pares[i][1]) THEN
      RAISE EXCEPTION '% mudou: trecho % não encontrado uma única vez.', p_funcao, i;
    END IF;
    v_def := replace(v_def, p_pares[i][1], p_pares[i][2]);
  END LOOP;
  EXECUTE v_def;
END
$fn$;

-- Romaneio: cliente bloqueado não recebe venda; o vencimento segue o prazo informado na chegada.
SELECT pg_temp.remenda('conclude_romaneio', ARRAY[
 [$a$ORDER BY pa.is_customer DESC NULLS LAST, pa.created_at
            LIMIT 1;$a$,
  $b$ORDER BY pa.is_customer DESC NULLS LAST, pa.created_at
            LIMIT 1;
            /*lote7*/
            IF v_cliente IS NOT NULL THEN
                PERFORM public.validar_cliente_para_venda(v_cliente);
            END IF;$b$],
 [$a$v_valor, v_chegada + 30, 'PENDENTE'$a$,
  $b$v_valor, v_chegada + least(greatest(coalesce(nullif(p_chegada->>'prazo_dias', '')::int, 30), 0), 720), 'PENDENTE'$b$]
]);

-- Gado vivo (NCM 0102) só sai em nota ligada a um romaneio.
SELECT pg_temp.remenda('registrar_nota_saida', ARRAY[
 [$a$RAISE EXCEPTION 'Romaneio inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;$a$,
  $b$RAISE EXCEPTION 'Romaneio inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    /*lote7*/
    IF v_romaneio IS NULL AND EXISTS (
        SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
          LEFT JOIN public.produtos pr ON pr.id = nullif(i->>'produto_id', '')::uuid AND pr.tenant_id = v_tenant
         WHERE regexp_replace(COALESCE(nullif(i->>'ncm', ''), pr.ncm, ''), '\D', '', 'g') LIKE '0102%') THEN
        RAISE EXCEPTION 'Gado só pode ser vendido por romaneio de embarque: monte o romaneio e emita a nota a partir dele.' USING ERRCODE = 'P0001';
    END IF;$b$]
]);

-- Indenização recebida vira título no Contas a Receber; desfazer cancela o título.
SELECT pg_temp.remenda('rpc_registrar_indenizacao', ARRAY[
 [$a$PERFORM public.registrar_auditoria(
        'INDENIZACAO_RECEBIDA',$a$,
  $b$/*lote7*/
    INSERT INTO public.contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status,
                                       categoria_id, documento, data_emissao, centro_custo, lote_id)
    SELECT p_tenant_id, x.fazenda_id, 'Indenização do animal ' || x.brinco, p_valor, p_data, 'PENDENTE',
           (SELECT c.id FROM public.categorias_sistema c
             WHERE c.nome = 'Indenizações e Seguros Recebidos' AND (c.tenant_id = p_tenant_id OR c.tenant_id IS NULL)
             ORDER BY c.tenant_id NULLS LAST LIMIT 1),
           'IND-' || x.id::text, p_data, 'bovinocultura', coalesce(x.lote_saida_id, x.lote_id)
      FROM public.animais x WHERE x.id = a.id;

    PERFORM public.registrar_auditoria(
        'INDENIZACAO_RECEBIDA',$b$]
]);

SELECT pg_temp.remenda('rpc_desfazer_indenizacao', ARRAY[
 [$a$UPDATE public.animais x
       SET baixa_indenizacao_recebida_em = NULL$a$,
  $b$/*lote7*/
    IF EXISTS (SELECT 1 FROM public.contas_receber t
                WHERE t.tenant_id = p_tenant_id AND t.documento = 'IND-' || a.id::text
                  AND (coalesce(t.valor_baixado, 0) > 0 OR upper(t.status) IN ('RECEBIDO', 'PAGO'))) THEN
        RAISE EXCEPTION 'O título da indenização já foi recebido no Financeiro: estorne o recebimento antes de desfazer.' USING ERRCODE = 'P0001';
    END IF;
    UPDATE public.contas_receber t SET status = 'CANCELADO'
     WHERE t.tenant_id = p_tenant_id AND t.documento = 'IND-' || a.id::text AND upper(t.status) = 'PENDENTE';

    UPDATE public.animais x
       SET baixa_indenizacao_recebida_em = NULL$b$]
]);
