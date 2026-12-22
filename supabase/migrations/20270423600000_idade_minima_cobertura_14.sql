-- Lote 7 (B-06): padrão da idade mínima para cobertura passa de 12 para 14 meses (cada fazenda pode mudar).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270423600000_idade_minima_cobertura_14.sql
-- NUNCA usar db push.
DO $m$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT oid FROM pg_proc
            WHERE pronamespace = 'public'::regnamespace
              AND proname IN ('fn_matrizes_inaptas_cobertura', 'fn_matrizes_inaptas_mensagem') LOOP
    EXECUTE replace(pg_get_functiondef(r.oid), '''idadeMinimaCoberturaMeses'', 0, 48, 12', '''idadeMinimaCoberturaMeses'', 0, 48, 14');
  END LOOP;
END
$m$;
