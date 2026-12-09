-- PCT-14: a chave estrangeira animais.lote_saida_id -> lotes tornava ambígua a relação animais->lotes no PostgREST
-- (erro PGRST201 "more than one relationship", HTTP 300) em toda consulta `animais?select=*,lotes(nome)`.
-- A coluna continua; só a FK sai. O lote de saída é gravado pelo gatilho trg_animais_lote_saida e lido com JOIN explícito.
ALTER TABLE public.animais DROP CONSTRAINT IF EXISTS animais_lote_saida_id_fkey;
