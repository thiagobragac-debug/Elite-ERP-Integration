-- EST-25: o recálculo do razão percorre produto + depósito em ordem de data.
CREATE INDEX IF NOT EXISTS idx_mov_estoque_razao
    ON public.movimentacoes_estoque (produto_id, deposito_id, data_movimentacao, created_at)
    WHERE deleted_at IS NULL;
