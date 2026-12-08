-- Regra de aprovação: a tela pedia faixa de valor, aprovador por etapa e prazo (SLA), mas só
-- gravava o rótulo e min_amount=0 (toda regra pegava qualquer valor). Persiste o que o usuário informa.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
ALTER TABLE public.approval_rules
  ADD COLUMN IF NOT EXISTS max_amount numeric,
  ADD COLUMN IF NOT EXISTS approvers jsonb NOT NULL DEFAULT '[]'::jsonb;

COMMENT ON COLUMN public.approval_rules.max_amount IS 'Teto da faixa de valor (NULL = sem teto).';
COMMENT ON COLUMN public.approval_rules.approvers IS 'Lista por etapa: [{level, profile, slaHours}].';
