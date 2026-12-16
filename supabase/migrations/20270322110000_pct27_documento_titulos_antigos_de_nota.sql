-- PCT-27 / FIN-12 — número do documento nos títulos de nota de entrada anteriores à 20270101170000.
-- O LCDPR usa contas_pagar.documento como NUM_DOC; o título antigo (NF 880002 no Elite Agro) ficou sem ele.
-- Formato igual ao das notas novas: número, e "/série" quando houver. Só preenche o que está vazio.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>  (NUNCA db push)
UPDATE public.contas_pagar cp
   SET documento = btrim(ne.numero_nota::text) || CASE WHEN NULLIF(btrim(COALESCE(ne.serie::text, '')), '') IS NOT NULL THEN '/' || btrim(ne.serie::text) ELSE '' END
  FROM public.notas_entrada ne
 WHERE ne.id = cp.nota_entrada_id
   AND NULLIF(btrim(COALESCE(cp.documento, '')), '') IS NULL
   AND NULLIF(btrim(COALESCE(ne.numero_nota::text, '')), '') IS NOT NULL;
