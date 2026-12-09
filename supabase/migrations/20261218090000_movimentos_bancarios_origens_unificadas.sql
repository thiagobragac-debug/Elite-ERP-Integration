-- PCT-08 / FIN-01 — Adiantamento em dinheiro volta a gravar.
-- A transferência entre contas (20261213150000) e o adiantamento (20261214170000) recriavam a restrição
-- movimentos_bancarios_origem_check cada uma com a sua lista, e a última a rodar tirava a origem da outra.
-- No banco vivo valia a lista da transferência, sem 'ADIANTAMENTO': registrar_adiantamento era recusado (23514).
-- Esta migration deixa UMA lista, com todas as origens usadas pelo sistema. Idempotente.
-- Não mexe em movimentos_bancarios_titulo_tipo_check (já aceita 'ADIANTAMENTO').

ALTER TABLE public.movimentos_bancarios DROP CONSTRAINT IF EXISTS movimentos_bancarios_origem_check;
ALTER TABLE public.movimentos_bancarios ADD CONSTRAINT movimentos_bancarios_origem_check
  CHECK (origem IN ('PAGAR', 'RECEBER', 'AJUSTE', 'SALDO_INICIAL', 'ESTORNO', 'TRANSFERENCIA', 'ADIANTAMENTO'));
