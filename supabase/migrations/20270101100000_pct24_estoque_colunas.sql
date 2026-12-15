-- PCT-24 (EST-07, EST-10, EST-11): colunas novas. Só ADD COLUMN IF NOT EXISTS (idempotente).

-- EST-07: destino do consumo e quem retirou, gravados na própria linha do razão.
ALTER TABLE public.movimentacoes_estoque
  ADD COLUMN IF NOT EXISTS motivo text,
  ADD COLUMN IF NOT EXISTS centro_custo text,
  ADD COLUMN IF NOT EXISTS detalhe_centro_custo text,
  ADD COLUMN IF NOT EXISTS maquina_id uuid REFERENCES public.maquinas(id),
  ADD COLUMN IF NOT EXISTS pasto_id uuid REFERENCES public.pastos(id),
  ADD COLUMN IF NOT EXISTS retirado_por text,
  ADD COLUMN IF NOT EXISTS usuario_id uuid;

CREATE INDEX IF NOT EXISTS idx_mov_estoque_maquina ON public.movimentacoes_estoque (maquina_id) WHERE maquina_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_mov_estoque_pasto   ON public.movimentacoes_estoque (pasto_id)   WHERE pasto_id IS NOT NULL;

-- EST-11: reposição até o máximo.
ALTER TABLE public.produtos
  ADD COLUMN IF NOT EXISTS estoque_maximo numeric,
  ADD COLUMN IF NOT EXISTS ponto_pedido numeric,
  ADD COLUMN IF NOT EXISTS prazo_reposicao_dias integer,
  ADD COLUMN IF NOT EXISTS lote_compra numeric;

ALTER TABLE public.produtos DROP CONSTRAINT IF EXISTS produtos_reposicao_valores_check;
ALTER TABLE public.produtos ADD CONSTRAINT produtos_reposicao_valores_check CHECK (
  (estoque_maximo IS NULL OR estoque_maximo >= 0)
  AND (ponto_pedido IS NULL OR ponto_pedido >= 0)
  AND (prazo_reposicao_dias IS NULL OR prazo_reposicao_dias >= 0)
  AND (lote_compra IS NULL OR lote_compra > 0)
) NOT VALID;

-- EST-10: inventário com aprovação, motivo por item e saldo apurado na hora da contagem.
ALTER TABLE public.auditorias_estoque
  ADD COLUMN IF NOT EXISTS contado_por uuid,
  ADD COLUMN IF NOT EXISTS contado_em timestamptz,
  ADD COLUMN IF NOT EXISTS aprovado_por uuid,
  ADD COLUMN IF NOT EXISTS aprovado_em timestamptz,
  ADD COLUMN IF NOT EXISTS motivo_aprovacao text;

ALTER TABLE public.auditoria_itens
  ADD COLUMN IF NOT EXISTS motivo text,
  ADD COLUMN IF NOT EXISTS motivo_detalhe text,
  ADD COLUMN IF NOT EXISTS contado_em timestamptz;
