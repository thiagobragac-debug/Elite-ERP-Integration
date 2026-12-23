-- Lote 10 da análise de 22/12/2026 (E-06, B-16).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270424400000_notificacoes_lotacao.sql
-- NUNCA usar db push.

-- E-06: o que a pessoa já leu ou dispensou fica salvo.
CREATE TABLE IF NOT EXISTS public.notificacoes_usuario (
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  notificacao_id text NOT NULL,
  dispensada boolean NOT NULL DEFAULT false,
  atualizada_em timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, notificacao_id)
);
ALTER TABLE public.notificacoes_usuario ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS notificacoes_do_proprio ON public.notificacoes_usuario;
CREATE POLICY notificacoes_do_proprio ON public.notificacoes_usuario FOR ALL TO authenticated
  USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());
REVOKE ALL ON public.notificacoes_usuario FROM anon;
GRANT SELECT, INSERT, UPDATE ON public.notificacoes_usuario TO authenticated;

-- B-16: a lotação não divide pela área de pasto em reforma ou descanso que está vazio.
DO $m$
DECLARE d text := replace(pg_get_functiondef('public.get_paddock_lotation_summary'::regproc), E'\r', ''); antes text;
BEGIN
  IF d LIKE '%/*sem-descanso*/%' THEN RETURN; END IF;
  antes := d;
  d := replace(d, '/ NULLIF((SELECT SUM(area) FROM pastos_ativos WHERE area > 0), 0), 0),', '/ NULLIF((SELECT SUM(x.area) FROM pastos_ativos x WHERE x.area > 0 /*sem-descanso*/
                                      AND (COALESCE(x.status, '''') NOT IN (''resting'', ''em_reforma'')
                                           OR EXISTS (SELECT 1 FROM animais_ativos z WHERE z.pasto_id = x.id))), 0), 0),');
  d := replace(d, '''capacidade_total'', COALESCE((SELECT SUM(area * COALESCE(NULLIF(capacidade_ua, 0), 1.0)) FROM pastos_ativos), 0),',
    '''capacidade_total'', COALESCE((SELECT SUM(x.area * COALESCE(NULLIF(x.capacidade_ua, 0), 1.0)) FROM pastos_ativos x
                                  WHERE COALESCE(x.status, '''') NOT IN (''resting'', ''em_reforma'')
                                     OR EXISTS (SELECT 1 FROM animais_ativos z WHERE z.pasto_id = x.id)), 0),');
  IF d = antes OR d NOT LIKE '%SUM(x.area * COALESCE%' OR d NOT LIKE '%/*sem-descanso*/%' THEN RAISE EXCEPTION 'trechos da lotação não encontrados'; END IF;
  EXECUTE d;
END $m$;

