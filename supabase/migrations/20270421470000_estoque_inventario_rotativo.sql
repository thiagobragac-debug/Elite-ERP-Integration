-- EST-27: intervalo de contagem por depósito; a tela de inventários avisa quando vence.
ALTER TABLE public.depositos ADD COLUMN IF NOT EXISTS inventario_a_cada_dias integer
    CHECK (inventario_a_cada_dias IS NULL OR inventario_a_cada_dias BETWEEN 1 AND 730);
