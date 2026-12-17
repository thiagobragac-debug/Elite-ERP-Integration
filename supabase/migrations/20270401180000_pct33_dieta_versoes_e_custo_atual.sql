-- PCT-33 (Nutrição P2) — NUT-07: versão da dieta e custo atual.
--  Editar os ingredientes (ou MS / consumo) de uma dieta que JÁ TEM tratos guarda a fórmula antiga em dietas_versoes e sobe
--  dietas.versao. Cada trato grava a versão da dieta em tratos.dieta_versao (gatilho BEFORE INSERT: apply_nutrition_feed
--  NÃO é alterada). Dieta sem tratos continua editável sem versão (nada a preservar).
--  vw_dieta_custo_atual: custo/kg da dieta com o custo médio ATUAL de cada insumo (a foto do cadastro, custo_por_kg, segue
--  como referência). security_invoker: vale a RLS de quem consulta.
ALTER TABLE public.dietas ADD COLUMN IF NOT EXISTS versao integer NOT NULL DEFAULT 1;
ALTER TABLE public.tratos ADD COLUMN IF NOT EXISTS dieta_versao integer;
COMMENT ON COLUMN public.dietas.versao IS 'PCT-33 NUT-07: versão vigente da fórmula; sobe quando a dieta com tratos tem ingredientes/MS/consumo alterados.';
COMMENT ON COLUMN public.tratos.dieta_versao IS 'PCT-33 NUT-07: versão da dieta fornecida neste trato.';
UPDATE public.tratos SET dieta_versao = 1 WHERE dieta_versao IS NULL AND dieta_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.dietas_versoes (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id         uuid NOT NULL,
  fazenda_id        uuid,
  dieta_id          uuid NOT NULL REFERENCES public.dietas(id) ON DELETE CASCADE,
  versao            integer NOT NULL,
  nome              text,
  tipo              text,
  ingredientes      jsonb NOT NULL,
  percentual_ms     numeric,
  pb                numeric,
  ndt               numeric,
  consumo_esperado  numeric,
  consumo_unidade   text,
  custo_por_kg      numeric,
  vigente_de        date,
  vigente_ate       date NOT NULL DEFAULT current_date,
  created_by        uuid DEFAULT auth.uid(),
  created_at        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (dieta_id, versao)
);
CREATE INDEX IF NOT EXISTS dietas_versoes_tenant_idx ON public.dietas_versoes (tenant_id, dieta_id);
ALTER TABLE public.dietas_versoes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS dietas_versoes_select ON public.dietas_versoes;
CREATE POLICY dietas_versoes_select ON public.dietas_versoes FOR SELECT TO authenticated
  USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
REVOKE ALL ON public.dietas_versoes FROM PUBLIC, anon;
REVOKE INSERT, UPDATE, DELETE ON public.dietas_versoes FROM authenticated;
GRANT SELECT ON public.dietas_versoes TO authenticated;

-- guarda a fórmula antiga quando uma dieta que já tem trato é alterada
CREATE OR REPLACE FUNCTION public.fn_dietas_versionar() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $f$
BEGIN
  IF (NEW.ingredientes IS DISTINCT FROM OLD.ingredientes
      OR NEW.percentual_ms IS DISTINCT FROM OLD.percentual_ms
      OR NEW.consumo_esperado IS DISTINCT FROM OLD.consumo_esperado
      OR NEW.consumo_unidade IS DISTINCT FROM OLD.consumo_unidade)
     AND EXISTS (SELECT 1 FROM tratos t WHERE t.dieta_id = OLD.id) THEN
    INSERT INTO dietas_versoes (tenant_id, fazenda_id, dieta_id, versao, nome, tipo, ingredientes, percentual_ms, pb, ndt,
                                consumo_esperado, consumo_unidade, custo_por_kg, vigente_de)
    VALUES (OLD.tenant_id, OLD.fazenda_id, OLD.id, OLD.versao, OLD.nome, OLD.tipo, OLD.ingredientes, OLD.percentual_ms, OLD.pb,
            OLD.ndt, OLD.consumo_esperado, OLD.consumo_unidade, OLD.custo_por_kg, COALESCE(OLD.data_vigencia, OLD.created_at::date))
    ON CONFLICT (dieta_id, versao) DO NOTHING;
    NEW.versao := OLD.versao + 1;
  END IF;
  RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION public.fn_dietas_versionar() FROM PUBLIC, anon;
DROP TRIGGER IF EXISTS tr_dietas_versionar ON public.dietas;
CREATE TRIGGER tr_dietas_versionar BEFORE UPDATE ON public.dietas FOR EACH ROW EXECUTE FUNCTION public.fn_dietas_versionar();

-- o trato nasce com a versão vigente da dieta
CREATE OR REPLACE FUNCTION public.fn_tratos_dieta_versao() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $f$
BEGIN
  IF NEW.dieta_versao IS NULL AND NEW.dieta_id IS NOT NULL THEN
    SELECT d.versao INTO NEW.dieta_versao FROM dietas d WHERE d.id = NEW.dieta_id;
  END IF;
  RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION public.fn_tratos_dieta_versao() FROM PUBLIC, anon;
DROP TRIGGER IF EXISTS tr_tratos_dieta_versao ON public.tratos;
CREATE TRIGGER tr_tratos_dieta_versao BEFORE INSERT ON public.tratos FOR EACH ROW EXECUTE FUNCTION public.fn_tratos_dieta_versao();

-- custo/kg atual da dieta: Σ(proporção × custo médio atual do insumo em R$/kg) ÷ Σ proporção
CREATE OR REPLACE VIEW public.vw_dieta_custo_atual WITH (security_invoker = true) AS
SELECT d.id AS dieta_id,
       d.tenant_id,
       CASE WHEN sum(q.qtd) FILTER (WHERE q.custo_kg IS NOT NULL) > 0
            THEN sum(q.qtd * q.custo_kg) FILTER (WHERE q.custo_kg IS NOT NULL) / sum(q.qtd) FILTER (WHERE q.custo_kg IS NOT NULL)
       END AS custo_atual_kg,
       count(*) FILTER (WHERE q.custo_kg IS NULL) AS ingredientes_sem_custo
  FROM public.dietas d
  CROSS JOIN LATERAL (
    SELECT COALESCE((e->>'quantidade')::numeric, 0) AS qtd,
           CASE WHEN f.fator > 0 THEN COALESCE(NULLIF(p.custo_medio, 0), p.custo_padrao, 0) / f.fator END AS custo_kg
      FROM jsonb_array_elements(COALESCE(d.ingredientes, '[]'::jsonb)) e
      LEFT JOIN public.produtos p ON p.id = NULLIF(e->>'produto_id', '')::uuid
      LEFT JOIN LATERAL (SELECT public.fn_fator_kg_produto(p.unidade_medida, p.peso_unitario_kg) AS fator) f ON true
     WHERE jsonb_typeof(e) = 'object'
  ) q
 WHERE d.deleted_at IS NULL
 GROUP BY d.id, d.tenant_id;
REVOKE ALL ON public.vw_dieta_custo_atual FROM PUBLIC, anon;
GRANT SELECT ON public.vw_dieta_custo_atual TO authenticated;
