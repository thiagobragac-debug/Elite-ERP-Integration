-- PCT-32 (REP-12) CORREÇÃO: a FK eventos_reprodutivos.touro_animal_id -> animais criou uma SEGUNDA relação entre
-- eventos_reprodutivos e animais, e o PostgREST passou a recusar todo embed "animais(...)" a partir de eventos_reprodutivos
-- (e "eventos_reprodutivos(...)" a partir de animais) com "more than one relationship was found" — a tela de Reprodução
-- parou de listar. A coluna fica (id do touro cadastrado, só referência lógica); a integridade vem da gravação pelo RPC.
-- Aplicar com: npx supabase db query --linked -f <este arquivo> (nunca db push).
ALTER TABLE public.eventos_reprodutivos DROP CONSTRAINT IF EXISTS eventos_reprodutivos_touro_animal_id_fkey;
COMMENT ON COLUMN public.eventos_reprodutivos.touro_animal_id IS 'Touro cadastrado (animais.id). Sem FK de propósito: uma segunda FK para animais torna ambíguo o embed do PostgREST.';
