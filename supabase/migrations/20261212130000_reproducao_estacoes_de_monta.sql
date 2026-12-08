-- Estação de monta como entidade: janela de datas em que as matrizes são expostas ao touro
-- (monta natural ou IATF). Os indicadores (expostas, prenhas, taxa de prenhez) são calculados
-- no cliente a partir dos eventos reprodutivos que caem na janela; aqui só guardamos a janela.

CREATE TABLE IF NOT EXISTS public.estacoes_monta (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id    uuid NOT NULL,
  fazenda_id   uuid NOT NULL REFERENCES public.fazendas(id),
  nome         text NOT NULL CHECK (length(btrim(nome)) > 0),
  data_inicio  date NOT NULL,
  data_fim     date NOT NULL,
  meta_prenhez_pct numeric(5,2) CHECK (meta_prenhez_pct IS NULL OR (meta_prenhez_pct >= 0 AND meta_prenhez_pct <= 100)),
  observacoes  text,
  created_at   timestamptz NOT NULL DEFAULT now(),
  deleted_at   timestamptz,
  CONSTRAINT estacoes_monta_periodo_valido CHECK (data_fim >= data_inicio)
);

-- Nome único por fazenda entre as estações ativas (excluídas liberam o nome).
CREATE UNIQUE INDEX IF NOT EXISTS estacoes_monta_nome_unico
  ON public.estacoes_monta (tenant_id, fazenda_id, lower(btrim(nome)))
  WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS estacoes_monta_tenant_fazenda
  ON public.estacoes_monta (tenant_id, fazenda_id, data_inicio DESC);

ALTER TABLE public.estacoes_monta ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS estacoes_monta_select ON public.estacoes_monta;
CREATE POLICY estacoes_monta_select ON public.estacoes_monta
  FOR SELECT USING (
    tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin()
  );

DROP POLICY IF EXISTS estacoes_monta_insert ON public.estacoes_monta;
CREATE POLICY estacoes_monta_insert ON public.estacoes_monta
  FOR INSERT WITH CHECK (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('bovinocultura', 'write'))
  );

DROP POLICY IF EXISTS estacoes_monta_update ON public.estacoes_monta;
CREATE POLICY estacoes_monta_update ON public.estacoes_monta
  FOR UPDATE USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('bovinocultura', 'write'))
  ) WITH CHECK (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('bovinocultura', 'write'))
  );

DROP POLICY IF EXISTS estacoes_monta_delete ON public.estacoes_monta;
CREATE POLICY estacoes_monta_delete ON public.estacoes_monta
  FOR DELETE USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('bovinocultura', 'delete'))
  );
