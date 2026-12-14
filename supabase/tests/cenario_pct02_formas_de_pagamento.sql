-- Cenário PCT-02 · meios de pagamento ligados/desligados pelo dono. Não deixa nada no banco.
-- Ensaio ANTES de aplicar:
--   (echo BEGIN; cat supabase/migrations/20261222190000_pct02_formas_de_pagamento_habilitadas.sql; \
--    cat supabase/tests/cenario_pct02_formas_de_pagamento.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_res text := ''; v_f jsonb; v_ok boolean; v_n int;
BEGIN
  SELECT count(*) INTO v_n FROM saas_payment_settings;
  v_res := v_res || E'\nExiste a linha de configuração de pagamento: ' || CASE WHEN v_n >= 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  v_f := fn_formas_pagamento_habilitadas();
  v_res := v_res || E'\nPadrão: Pix, boleto e cartão ligados: ' || CASE WHEN v_f = '{"pix":true,"boleto":true,"cartao":true}'::jsonb THEN 'OK' ELSE 'FALHA ' || v_f::text END;
  UPDATE saas_payment_settings SET boleto_enabled = false;
  v_f := fn_formas_pagamento_habilitadas();
  v_res := v_res || E'\nDesligar o boleto reflete só no boleto: ' || CASE WHEN v_f = '{"pix":true,"boleto":false,"cartao":true}'::jsonb THEN 'OK' ELSE 'FALHA ' || v_f::text END;
  UPDATE saas_payment_settings SET boleto_enabled = true, card_enabled = false, pix_enabled = false;
  v_f := fn_formas_pagamento_habilitadas();
  v_res := v_res || E'\nDesligar Pix e cartão reflete nos dois: ' || CASE WHEN v_f = '{"pix":false,"boleto":true,"cartao":false}'::jsonb THEN 'OK' ELSE 'FALHA ' || v_f::text END;
  UPDATE saas_payment_settings SET boleto_enabled = true, card_enabled = true, pix_enabled = true;
  v_ok := false;
  BEGIN SET LOCAL ROLE anon; PERFORM fn_formas_pagamento_habilitadas(); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nVisitante sem login não consulta: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN SET LOCAL ROLE authenticated; PERFORM fn_formas_pagamento_habilitadas(); v_ok := true; EXCEPTION WHEN OTHERS THEN v_ok := false; END;
  RESET ROLE;
  v_res := v_res || E'\nUsuário logado consulta: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\n\nFALHAS: ' || (length(v_res) - length(replace(v_res, ': FALHA', ''))) / length(': FALHA');
  RAISE EXCEPTION E'RELATORIO:%', v_res;
END
$cenario$;
