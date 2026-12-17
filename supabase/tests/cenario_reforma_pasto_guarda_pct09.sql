DO $t$
DECLARE v text; v2 text;
BEGIN
  v := public.fn_movimentacao_documento_origem(NULL, NULL, 'REFORMA_PASTO');
  v2 := public.fn_movimentacao_documento_origem(NULL, NULL, 'Ajuste avulso');
  RAISE EXCEPTION E'RESULTADO REFORMA: reforma=% | avulso=% | manejo=% | estorno=%', left(v, 40), coalesce(v2, '<null>'),
     left(public.fn_movimentacao_documento_origem(NULL, NULL, 'Manejo Sanitário [REF:x]: p'), 30), left(public.fn_movimentacao_documento_origem(NULL, NULL, '[ESTORNO EXCLUSÃO] [REF:x] y'), 30);
END $t$;
