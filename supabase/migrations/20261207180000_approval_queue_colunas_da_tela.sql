-- =============================================================================
-- approval_queue: adiciona as colunas que a tela e o hook gravam (2026-12-07)
--
-- O esquema ao vivo não tinha farm_id, reference_table, description, approved_by e
-- approved_at; todo INSERT (useApprovalQueue) e toda aprovação (ApprovalCenter) davam
-- erro de coluna inexistente, então o fluxo de aprovação não funcionava.
-- Só adiciona colunas (nullable, IF NOT EXISTS); as policies da onda 6 não mudam.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================
ALTER TABLE public.approval_queue
    ADD COLUMN IF NOT EXISTS farm_id uuid REFERENCES public.fazendas(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS reference_table text,
    ADD COLUMN IF NOT EXISTS description text,
    ADD COLUMN IF NOT EXISTS approved_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS approved_at timestamptz;

-- approval_rules: min_amount é usado por saveRule e por useApprovalQueue (.lte)
ALTER TABLE public.approval_rules
    ADD COLUMN IF NOT EXISTS min_amount numeric NOT NULL DEFAULT 0;

NOTIFY pgrst, 'reload schema';
