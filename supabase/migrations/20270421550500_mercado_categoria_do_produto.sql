-- FRO-23: categoria de mercado informada no produto (antes os indicadores casavam pelo nome).
ALTER TABLE public.produtos ADD COLUMN IF NOT EXISTS categoria_mercado text
    CHECK (categoria_mercado IS NULL OR categoria_mercado IN ('MILHO_GRAO', 'RACAO', 'OUTRO'));
