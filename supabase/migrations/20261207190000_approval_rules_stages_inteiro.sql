-- approval_rules.stages estava como jsonb ('[]') ao vivo, mas a tela (saveRule), o hook
-- useApprovalQueue (compara e repassa a total_stages integer) e a UI tratam como número
-- de níveis. Tabela vazia na data; converte para integer (default 1).
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
ALTER TABLE public.approval_rules ALTER COLUMN stages DROP DEFAULT;
ALTER TABLE public.approval_rules
    ALTER COLUMN stages TYPE integer
    USING (CASE WHEN jsonb_typeof(stages) = 'number' THEN (stages #>> '{}')::integer
                WHEN jsonb_typeof(stages) = 'array' AND jsonb_array_length(stages) > 0 THEN jsonb_array_length(stages)
                ELSE 1 END);
ALTER TABLE public.approval_rules ALTER COLUMN stages SET DEFAULT 1;
ALTER TABLE public.approval_rules ALTER COLUMN stages SET NOT NULL;

NOTIFY pgrst, 'reload schema';
