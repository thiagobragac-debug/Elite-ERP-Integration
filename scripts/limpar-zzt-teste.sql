-- Limpeza FÍSICA dos dados de teste "ZZT" (somente os que já estão em soft-delete).
-- Rodar no SQL Editor do Supabase. Por padrão termina em ROLLBACK (simulação):
-- confira as contagens e troque o último ROLLBACK por COMMIT para aplicar.
-- Não toca em dados ZZ*/ZZR*/ZZS* de outras sessões.
--
-- ATENÇÃO — o que NÃO dá para apagar:
--  * movimentacoes_estoque é imutável (trg_block_movimentacoes_delete). O produto
--    "ZZT VERMIFUGO TESTE" e os depósitos "ZZT-DEPOSITO" / "ZZT-DEPOSITO-2" têm
--    movimentações, então ficam SOFT-DELETADOS (deleted_at preenchido) para sempre.
--    Isso é o comportamento correto do razão; não precisa fazer nada.
--  * Se o DELETE de animais reclamar de FK (pesagens, sanidade_animais, custos...),
--    o erro indica a tabela filha: apague as linhas dela com o mesmo animal_id antes.

BEGIN;

-- 1) Simulação: o que será apagado
SELECT 'animais ZZT soft-deletados' AS item, count(*) FROM public.animais
 WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   AND deleted_at IS NOT NULL
   AND brinco LIKE 'ZZT-%'
UNION ALL
SELECT 'produto ZZT (soft-delete, mantido)', count(*) FROM public.produtos
 WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   AND nome = 'ZZT VERMIFUGO TESTE'
UNION ALL
SELECT 'depósitos ZZT (soft-delete, mantidos)', count(*) FROM public.depositos
 WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   AND nome LIKE 'ZZT-DEPOSITO%';

-- 2) Apagar animais de teste (já em soft-delete)
DELETE FROM public.animais
 WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
   AND deleted_at IS NOT NULL
   AND brinco LIKE 'ZZT-%';

ROLLBACK;  -- trocar por COMMIT depois de conferir a simulação
