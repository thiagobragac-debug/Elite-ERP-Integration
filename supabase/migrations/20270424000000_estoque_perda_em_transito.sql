-- Lote 9 da análise de 22/12/2026 (D-13, D-14).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270424000000_estoque_perda_em_transito.sql
-- NUNCA usar db push.

-- D-13: o saldo inicial de um produto ainda sem movimento naquele depósito pode ter data antiga.
DO $m$
DECLARE d text := replace(pg_get_functiondef('public.fn_movimentacao_prepara'::regproc), E'\r', '');
  velho text := 'AND COALESCE(NEW.origem, '''') NOT IN (''INVENTARIO'', ''COMPRA'') THEN';
BEGIN
  IF d LIKE '%saldo-inicial-retroativo%' THEN RETURN; END IF;
  IF (length(d) - length(replace(d, velho, ''))) <> length(velho) THEN RAISE EXCEPTION 'trecho não encontrado em fn_movimentacao_prepara'; END IF;
  d := replace(d, velho, 'AND COALESCE(NEW.origem, '''') NOT IN (''INVENTARIO'', ''COMPRA'')
       /*saldo-inicial-retroativo*/
       AND NOT (NEW.motivo IS NOT DISTINCT FROM ''ESTOQUE_INICIAL'' AND NOT EXISTS (
             SELECT 1 FROM movimentacoes_estoque x WHERE x.tenant_id = NEW.tenant_id
                AND x.produto_id = NEW.produto_id AND x.deposito_id = NEW.deposito_id
                AND x.motivo IS DISTINCT FROM ''ESTOQUE_INICIAL'')) THEN');
  EXECUTE d;
END $m$;

-- D-14: o que faltou no recebimento vira saída de PERDA no destino (antes sumia sem lançamento).
CREATE OR REPLACE FUNCTION public.fn_transferencia_lanca_perda()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_item jsonb; v_parte jsonb; v_perda numeric; v_q numeric; v_data date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
  FOR v_item IN SELECT * FROM jsonb_array_elements(NEW.itens) LOOP
    v_perda := COALESCE((v_item ->> 'perda_transito')::numeric, 0);
    IF v_perda <= 0 THEN CONTINUE; END IF;
    -- entra o que faltou e sai como perda: o razão mostra a remessa inteira e o extravio.
    -- Os lotes da perda são os últimos da remessa (os primeiros ficaram com o recebido).
    FOR v_parte IN SELECT value FROM jsonb_array_elements(COALESCE(v_item -> 'partes', '[]'::jsonb))
                     WITH ORDINALITY AS t(value, ord) ORDER BY ord DESC LOOP
      EXIT WHEN v_perda <= 0;
      v_q := LEAST(v_perda, (v_parte ->> 'quantidade')::numeric);
      IF v_q > 0 THEN
        PERFORM public.fn_transferencia_perda_linha(NEW.id, NEW.destino_deposito_id, NEW.destino_fazenda_id, NEW.tenant_id,
          v_item, v_q, NULLIF(v_parte ->> 'lote', ''), NULLIF(v_parte ->> 'validade', '')::date, v_data);
        v_perda := v_perda - v_q;
      END IF;
    END LOOP;
    IF v_perda > 0 THEN
      PERFORM public.fn_transferencia_perda_linha(NEW.id, NEW.destino_deposito_id, NEW.destino_fazenda_id, NEW.tenant_id,
        v_item, v_perda, NULL, NULL, v_data);
    END IF;
  END LOOP;
  RETURN NEW;
END
$fn$;

CREATE OR REPLACE FUNCTION public.fn_transferencia_perda_linha(
  p_doc uuid, p_deposito uuid, p_fazenda uuid, p_tenant uuid, p_item jsonb, p_qtd numeric, p_lote text, p_validade date, p_data date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  INSERT INTO movimentacoes_estoque (produto_id, deposito_id, quantidade, tipo, data_movimentacao, origem_destino,
      custo_unitario, lote, data_validade, tenant_id, fazenda_id, observacao, motivo, usuario_id)
  VALUES ((p_item ->> 'produto_id')::uuid, p_deposito, p_qtd, 'ENTRADA', p_data, 'Transferência [← ' || left(p_doc::text, 8) || ']',
      COALESCE((p_item ->> 'custo_unitario')::numeric, 0), p_lote, p_validade, p_tenant, p_fazenda,
      'transfer_id:' || p_doc::text, 'REMANEJAMENTO', auth.uid());
  INSERT INTO movimentacoes_estoque (produto_id, deposito_id, quantidade, tipo, data_movimentacao, origem_destino,
      lote, data_validade, tenant_id, fazenda_id, observacao, motivo, usuario_id)
  VALUES ((p_item ->> 'produto_id')::uuid, p_deposito, p_qtd, 'SAIDA', p_data, 'Perda em trânsito [' || left(p_doc::text, 8) || ']',
      p_lote, p_validade, p_tenant, p_fazenda, 'perda_transito:' || p_doc::text, 'PERDA', auth.uid());
END
$fn$;
REVOKE EXECUTE ON FUNCTION public.fn_transferencia_perda_linha(uuid, uuid, uuid, uuid, jsonb, numeric, text, date, date) FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS zz_transferencia_perda ON public.transferencias_estoque;
CREATE TRIGGER zz_transferencia_perda AFTER UPDATE OF status ON public.transferencias_estoque
  FOR EACH ROW WHEN (NEW.status = 'RECEBIDA' AND OLD.status = 'EM_TRANSITO')
  EXECUTE FUNCTION public.fn_transferencia_lanca_perda();

