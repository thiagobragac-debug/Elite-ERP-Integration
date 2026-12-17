-- PCT-26 (decisão do dono): a multa do contrato a termo só incide FORA da faixa de tolerância e
-- sobre o que passou da faixa, não sobre o saldo inteiro.
--   faixa      = contratado × (1 − tol%) até contratado × (1 + tol%)
--   falta fora = max(0, mínimo − entregue)           -- mínimo = contratado × (1 − tol%)
--   multa est. = falta fora × preço × multa%          -- só com a janela vencida; informativa
-- Ex.: 300 @, 5%: faixa 285–315. 290 entregues = cumprido, sem multa. 280 = 5 @ fora da faixa
-- (multa sobre 5 @, não sobre o saldo de 20 @).
-- O encerramento automático (migration 20270403120000) já usa o mesmo mínimo; aqui a mesma régua
-- passa a existir no servidor para relatórios e conferência. SECURITY INVOKER: a RLS do contrato
-- decide quem enxerga (tenant e fazenda).

CREATE OR REPLACE FUNCTION public.contrato_situacao_entrega(p_contrato_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path TO 'public', 'pg_temp'
AS $$
DECLARE
  k record;
  v_contratado numeric;
  v_entregue numeric;
  v_tol numeric;
  v_minimo numeric;
  v_saldo numeric;
  v_dentro boolean;
  v_janela_fim date;
  v_vencida boolean;
  v_falta numeric;
  v_multa numeric;
BEGIN
  SELECT * INTO k FROM public.contratos WHERE id = p_contrato_id;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  v_contratado := coalesce(k.quantidade, 0);
  v_entregue := coalesce(k.volume_entregue, 0);
  v_tol := greatest(0, coalesce(k.tolerancia_pct, 0));
  v_minimo := round(v_contratado * (1 - v_tol / 100), 3);
  v_saldo := greatest(0, v_contratado - v_entregue);
  v_dentro := v_contratado > 0
    AND abs(v_contratado - v_entregue) <= v_contratado * v_tol / 100 + 0.000000001;
  v_janela_fim := coalesce(k.entrega_fim, k.data_fim);
  v_vencida := v_janela_fim IS NOT NULL AND public.fn_hoje_tenant() > v_janela_fim
    AND v_saldo > 0 AND NOT v_dentro;
  v_falta := greatest(0, v_minimo - v_entregue);
  v_multa := CASE
    WHEN v_vencida AND v_falta > 0 AND coalesce(k.multa_pct, 0) > 0 AND coalesce(k.preco_unitario, 0) > 0
    THEN round(v_falta * k.preco_unitario * k.multa_pct / 100, 2)
    ELSE NULL
  END;

  RETURN jsonb_build_object(
    'contratado', v_contratado,
    'entregue', v_entregue,
    'saldo', v_saldo,
    'minimo', v_minimo,
    'maximo', round(v_contratado * (1 + v_tol / 100), 3),
    'dentro_da_faixa', v_dentro,
    'janela_vencida', v_vencida,
    'falta_fora_da_faixa', v_falta,
    'multa_estimada', v_multa
  );
END
$$;

REVOKE ALL ON FUNCTION public.contrato_situacao_entrega(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.contrato_situacao_entrega(uuid) TO authenticated;
