-- PCT-38 / INT-30: tres funcoes de Estoque sem uso (nem no front, nem em outra funcao do banco, nem em Edge Function)
-- e com regra antiga (processar_entrada_nfe cria titulo sem vinculo; as duas de transferencia nao passam pelo razao atual).
-- Nao se apaga (reversivel): so se retira o direito de execucao de authenticated. Reverter = GRANT EXECUTE ... TO authenticated.
-- Ja inexistentes no banco (nada a fazer): rpc_apply_bulk_management, recalcular_custos_animal,
-- trigger_recalcular_custeio_animal, process_fifo_movement.
BEGIN;
REVOKE ALL ON FUNCTION public.processar_entrada_nfe(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.execute_stock_transfer(uuid, uuid, uuid, uuid, numeric, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.transfer_inventory_transaction(uuid, uuid, uuid, uuid, uuid, numeric, numeric, timestamp with time zone, text) FROM PUBLIC, anon, authenticated;
COMMIT;
