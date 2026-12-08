-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — pneus como itens próprios e implemento acoplado ao apontamento de uso
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: pneu era gasto solto na OS (sem vida útil nem posição) e o apontamento de uso não dizia
-- qual implemento estava no trator. Implemento (sem motor) aparecia nas listas de abastecimento.
--
-- Pneus (frota_pneus):
--   * pertence a UMA máquina do mesmo cliente; posição livre ("Dianteiro esq.", "Eixo 2 dir."...).
--   * status: EM_USO, ESTOQUE, RECAPADO, DESCARTADO. Instalado = EM_USO com leitura do medidor
--     na instalação; km/h rodados = medidor atual da máquina − leitura da instalação.
--   * vida útil prevista (km ou h) opcional; a visão calcula % consumido e a situação:
--     TROCAR (>= 100%), ATENCAO (>= 80%), OK, SEM_META.
--   * custo >= 0, uso previsto > 0.
-- Implemento acoplado (frota_apontamentos.implemento_id):
--   * opcional; precisa ser máquina do mesmo cliente do TIPO 'Implemento' e diferente da própria
--     máquina apontada. O custo/hora do implemento NÃO é somado ao do trator aqui (evita contar duas
--     vezes); o vínculo serve ao histórico de uso por implemento.
-- Implemento não é abastecido: o registro de abastecimento passa a recusar máquina tipo 'Implemento'.
-- Idempotente. Não apaga dados.

CREATE TABLE IF NOT EXISTS public.frota_pneus (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    maquina_id uuid NOT NULL REFERENCES public.maquinas(id) ON DELETE CASCADE,
    posicao text,
    marca text,
    medida text,
    numero_fogo text,
    status text NOT NULL DEFAULT 'EM_USO' CHECK (status IN ('EM_USO', 'ESTOQUE', 'RECAPADO', 'DESCARTADO')),
    data_instalacao date,
    medidor_instalacao numeric CHECK (medidor_instalacao IS NULL OR medidor_instalacao >= 0),
    vida_util_prevista numeric CHECK (vida_util_prevista IS NULL OR vida_util_prevista > 0),
    custo numeric CHECK (custo IS NULL OR custo >= 0),
    observacao text,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);

CREATE INDEX IF NOT EXISTS idx_frota_pneus_tenant ON public.frota_pneus (tenant_id);
CREATE INDEX IF NOT EXISTS idx_frota_pneus_maquina ON public.frota_pneus (maquina_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_frota_pneus_fogo ON public.frota_pneus (tenant_id, lower(btrim(numero_fogo)))
    WHERE numero_fogo IS NOT NULL AND btrim(numero_fogo) <> '' AND status <> 'DESCARTADO';

COMMENT ON TABLE public.frota_pneus IS 'Pneus por máquina, com posição, vida útil prevista e quilometragem/horas rodadas.';

ALTER TABLE public.frota_pneus ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS frota_pneus_select ON public.frota_pneus;
CREATE POLICY frota_pneus_select ON public.frota_pneus FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP POLICY IF EXISTS frota_pneus_insert ON public.frota_pneus;
CREATE POLICY frota_pneus_insert ON public.frota_pneus FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_pneus_update ON public.frota_pneus;
CREATE POLICY frota_pneus_update ON public.frota_pneus FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_pneus_delete ON public.frota_pneus;
CREATE POLICY frota_pneus_delete ON public.frota_pneus FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'delete')));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.frota_pneus TO authenticated;
GRANT ALL ON public.frota_pneus TO service_role;

CREATE OR REPLACE FUNCTION public.fn_frota_pneu_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Máquina inválida para este cliente.' USING ERRCODE = '23503';
    END IF;
    NEW.posicao := NULLIF(btrim(COALESCE(NEW.posicao, '')), '');
    NEW.marca := NULLIF(btrim(COALESCE(NEW.marca, '')), '');
    NEW.medida := NULLIF(btrim(COALESCE(NEW.medida, '')), '');
    NEW.numero_fogo := NULLIF(btrim(COALESCE(NEW.numero_fogo, '')), '');
    IF NEW.status = 'EM_USO' AND NEW.posicao IS NULL THEN
        RAISE EXCEPTION 'Pneu em uso precisa da posição na máquina (ex.: Dianteiro esquerdo).' USING ERRCODE = '22023';
    END IF;
    IF NEW.data_instalacao IS NOT NULL AND NEW.data_instalacao > (timezone('America/Sao_Paulo', now()))::date + 1 THEN
        RAISE EXCEPTION 'A data de instalação (%) está no futuro.', to_char(NEW.data_instalacao, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_pneu_valida ON public.frota_pneus;
CREATE TRIGGER tg_frota_pneu_valida
    BEFORE INSERT OR UPDATE ON public.frota_pneus
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_pneu_valida();

DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_pneus;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_pneus
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

CREATE OR REPLACE VIEW public.vw_frota_pneus
WITH (security_invoker = true) AS
SELECT p.*,
       m.nome AS maquina_nome,
       m.fazenda_id AS fazenda_id,
       m.tipo_medidor,
       CASE WHEN p.status = 'EM_USO' AND p.medidor_instalacao IS NOT NULL THEN
            greatest(0, CASE WHEN fn_maquina_usa_km(m.tipo_medidor) THEN COALESCE(m.quilometragem_atual, 0)
                             ELSE COALESCE(m.horimetro_atual, 0) END - p.medidor_instalacao)
       END AS rodado,
       CASE WHEN p.status = 'EM_USO' AND p.medidor_instalacao IS NOT NULL AND p.vida_util_prevista IS NOT NULL THEN
            round(100 * greatest(0, CASE WHEN fn_maquina_usa_km(m.tipo_medidor) THEN COALESCE(m.quilometragem_atual, 0)
                                         ELSE COALESCE(m.horimetro_atual, 0) END - p.medidor_instalacao)
                  / p.vida_util_prevista, 1)
       END AS pct_vida,
       CASE WHEN p.status <> 'EM_USO' THEN NULL
            WHEN p.medidor_instalacao IS NULL OR p.vida_util_prevista IS NULL THEN 'SEM_META'
            WHEN greatest(0, CASE WHEN fn_maquina_usa_km(m.tipo_medidor) THEN COALESCE(m.quilometragem_atual, 0)
                                  ELSE COALESCE(m.horimetro_atual, 0) END - p.medidor_instalacao) >= p.vida_util_prevista THEN 'TROCAR'
            WHEN greatest(0, CASE WHEN fn_maquina_usa_km(m.tipo_medidor) THEN COALESCE(m.quilometragem_atual, 0)
                                  ELSE COALESCE(m.horimetro_atual, 0) END - p.medidor_instalacao) >= 0.8 * p.vida_util_prevista THEN 'ATENCAO'
            ELSE 'OK' END AS situacao
  FROM public.frota_pneus p
  JOIN public.maquinas m ON m.id = p.maquina_id;

GRANT SELECT ON public.vw_frota_pneus TO authenticated, service_role;

-- ── implemento acoplado ao apontamento de uso ─────────────────────────────────────────────
ALTER TABLE public.frota_apontamentos
    ADD COLUMN IF NOT EXISTS implemento_id uuid REFERENCES public.maquinas(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.fn_frota_apontamento_implemento_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.implemento_id IS NULL THEN
        RETURN NEW;
    END IF;
    IF NEW.implemento_id = NEW.maquina_id THEN
        RAISE EXCEPTION 'O implemento não pode ser a própria máquina apontada.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.maquinas i
                    WHERE i.id = NEW.implemento_id AND i.tenant_id = NEW.tenant_id AND i.tipo = 'Implemento') THEN
        RAISE EXCEPTION 'Implemento inválido: escolha uma máquina do tipo Implemento deste cliente.' USING ERRCODE = '23503';
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_apontamento_implemento_valida ON public.frota_apontamentos;
CREATE TRIGGER tg_frota_apontamento_implemento_valida
    BEFORE INSERT OR UPDATE OF implemento_id, maquina_id ON public.frota_apontamentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_apontamento_implemento_valida();

-- ── implemento não é abastecido ───────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_frota_abastecimento_sem_implemento()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_tipo text;
BEGIN
    SELECT m.tipo INTO v_tipo FROM public.maquinas m WHERE m.id = NEW.maquina_id;
    IF v_tipo = 'Implemento' THEN
        RAISE EXCEPTION 'Implemento não tem motor e não é abastecido: lance o abastecimento no trator ou veículo que o puxa.' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_abastecimento_sem_implemento ON public.abastecimentos;
CREATE TRIGGER tg_frota_abastecimento_sem_implemento
    BEFORE INSERT ON public.abastecimentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_abastecimento_sem_implemento();

NOTIFY pgrst, 'reload schema';
