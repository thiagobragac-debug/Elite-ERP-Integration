-- PCT-19 / REB-02 (item 6): saneamento SOMENTE LEITURA.
-- Lista animais vivos cujo pasto e diferente do pasto do seu lote (o dono decide caso a caso:
-- nao corrige nada). Rode com: npx supabase db query --linked -f <este arquivo>
SELECT t.nome AS empresa, l.nome AS lote, pl.nome AS pasto_do_lote, pa.nome AS pasto_do_animal,
       count(*) AS animais
  FROM public.animais a
  JOIN public.lotes l ON l.id = a.lote_id AND l.deleted_at IS NULL
  LEFT JOIN public.pastos pl ON pl.id = l.pasto_id
  LEFT JOIN public.pastos pa ON pa.id = a.pasto_id
  LEFT JOIN public.tenants t ON t.id = a.tenant_id
 WHERE a.deleted_at IS NULL
   AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA')
   AND l.pasto_id IS NOT NULL
   AND a.pasto_id IS DISTINCT FROM l.pasto_id
 GROUP BY 1, 2, 3, 4
 ORDER BY animais DESC;
