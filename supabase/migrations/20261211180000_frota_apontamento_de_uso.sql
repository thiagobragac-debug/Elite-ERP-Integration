-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — apontamento de uso das máquinas e rateio do custo
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: o custo de uma máquina existia só como número da própria máquina; não havia como saber
-- quanto o trator custou para o pasto X ou para o lote Y, nem em que a máquina andou trabalhando.
--
-- Regras:
--   * frota_apontamentos: cada linha é um período de trabalho de uma máquina (data, horas ou km,
--     atividade), opcionalmente ligado a um pasto e/ou a um lote.
--   * o custo por hora/km é CONGELADO no lançamento (vw_frota_custo_maquina do dia): mudanças
--     posteriores no custo da máquina não reescrevem o histórico. Sem dados de uso na máquina
--     o custo fica em branco e pode ser informado à mão; nada é inventado.
--   * máquina de horímetro: no máximo 24 h por dia somando os apontamentos da máquina.
--   * máquina baixada (inativa) não recebe apontamento; data futura não.
--   * vw_frota_rateio: custo e horas por mês e por destino (lote > pasto > sem destino).
--   * o apontamento NÃO muda o horímetro da máquina (ele avança por abastecimento e OS); serve para
--     distribuir custo, não para medir uso.
-- Idempotente. Não apaga dados.

CREATE TABLE IF NOT EXISTS public.frota_apontamentos (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid REFERENCES public.fazendas(id),
    maquina_id uuid NOT NULL REFERENCES public.maquinas(id),
    data date NOT NULL DEFAULT ((timezone('America/Sao_Paulo', now()))::date),
    uso numeric NOT NULL CHECK (uso > 0),
    atividade text NOT NULL,
    pasto_id uuid REFERENCES public.pastos(id),
    lote_id uuid REFERENCES public.lotes(id),
    operador text,
    observacao text,
    custo_unitario numeric CHECK (custo_unitario IS NULL OR custo_unitario >= 0),
    custo_total numeric GENERATED ALWAYS AS (round(uso * custo_unitario, 2)) STORED,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);

CREATE INDEX IF NOT EXISTS idx_frota_apont_tenant_data ON public.frota_apontamentos (tenant_id, data DESC);
CREATE INDEX IF NOT EXISTS idx_frota_apont_maquina ON public.frota_apontamentos (maquina_id, data);
CREATE INDEX IF NOT EXISTS idx_frota_apont_pasto ON public.frota_apontamentos (pasto_id) WHERE pasto_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_frota_apont_lote ON public.frota_apontamentos (lote_id) WHERE lote_id IS NOT NULL;

COMMENT ON TABLE public.frota_apontamentos IS 'Apontamento de uso de máquinas: o que cada máquina fez, por quanto tempo e para qual pasto/lote; custo congelado no lançamento.';

ALTER TABLE public.frota_apontamentos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS frota_apontamentos_select ON public.frota_apontamentos;
CREATE POLICY frota_apontamentos_select ON public.frota_apontamentos FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP POLICY IF EXISTS frota_apontamentos_insert ON public.frota_apontamentos;
CREATE POLICY frota_apontamentos_insert ON public.frota_apontamentos FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_apontamentos_update ON public.frota_apontamentos;
CREATE POLICY frota_apontamentos_update ON public.frota_apontamentos FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_apontamentos_delete ON public.frota_apontamentos;
CREATE POLICY frota_apontamentos_delete ON public.frota_apontamentos FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'delete')));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.frota_apontamentos TO authenticated;
GRANT ALL ON public.frota_apontamentos TO service_role;

CREATE OR REPLACE FUNCTION public.fn_frota_apontamento_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_maq record;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    v_dia numeric;
    v_custo numeric;
BEGIN
    SELECT m.tenant_id, m.fazenda_id, m.status, m.nome, public.fn_maquina_usa_km(m.tipo_medidor) AS usa_km
      INTO v_maq FROM public.maquinas m WHERE m.id = NEW.maquina_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Selecione a máquina do apontamento.' USING ERRCODE = '23503';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.maquina_id IS DISTINCT FROM OLD.maquina_id THEN
        RAISE EXCEPTION 'O apontamento não muda de máquina: exclua e lance de novo.' USING ERRCODE = '22023';
    END IF;
    IF TG_OP = 'INSERT' AND v_maq.status = 'inactive' THEN
        RAISE EXCEPTION 'A máquina "%" está baixada (inativa): não recebe apontamento.', v_maq.nome USING ERRCODE = '22023';
    END IF;
    NEW.tenant_id := v_maq.tenant_id;
    NEW.fazenda_id := v_maq.fazenda_id;

    NEW.atividade := btrim(COALESCE(NEW.atividade, ''));
    IF NEW.atividade = '' THEN
        RAISE EXCEPTION 'Informe a atividade realizada (ex.: preparo de solo, trato do gado).' USING ERRCODE = '22023';
    END IF;
    IF NEW.data > v_hoje + 1 THEN
        RAISE EXCEPTION 'A data do apontamento (%) está no futuro.', to_char(NEW.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF NEW.pasto_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.pastos p WHERE p.id = NEW.pasto_id AND p.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Pasto inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF NEW.lote_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = NEW.lote_id AND l.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Lote inválido para este cliente.' USING ERRCODE = '23503';
    END IF;

    IF NOT v_maq.usa_km THEN
        SELECT COALESCE(sum(a.uso), 0) INTO v_dia FROM public.frota_apontamentos a
         WHERE a.maquina_id = NEW.maquina_id AND a.data = NEW.data AND a.id IS DISTINCT FROM NEW.id;
        IF v_dia + NEW.uso > 24 THEN
            RAISE EXCEPTION 'A máquina "%" já tem % h apontadas em %: o dia não passa de 24 h.',
                v_maq.nome, replace(trim(to_char(v_dia, 'FM990.0')), '.', ','), to_char(NEW.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
        END IF;
    END IF;

    -- custo congelado: o do dia do lançamento, salvo se foi informado à mão
    IF TG_OP = 'INSERT' AND NEW.custo_unitario IS NULL THEN
        SELECT c.custo_por_unidade INTO v_custo FROM public.vw_frota_custo_maquina c WHERE c.maquina_id = NEW.maquina_id;
        NEW.custo_unitario := v_custo;
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_apontamento_valida ON public.frota_apontamentos;
CREATE TRIGGER tg_frota_apontamento_valida
    BEFORE INSERT OR UPDATE ON public.frota_apontamentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_apontamento_valida();

-- Custo e horas por mês e por destino.
CREATE OR REPLACE VIEW public.vw_frota_rateio
WITH (security_invoker = true) AS
SELECT a.tenant_id, a.fazenda_id,
       date_trunc('month', a.data)::date AS mes,
       CASE WHEN a.lote_id IS NOT NULL THEN 'LOTE' WHEN a.pasto_id IS NOT NULL THEN 'PASTO' ELSE 'SEM_DESTINO' END AS destino_tipo,
       COALESCE(a.lote_id, a.pasto_id) AS destino_id,
       COALESCE(l.nome, p.nome, 'Sem pasto ou lote') AS destino_nome,
       count(*) AS apontamentos,
       sum(a.uso) FILTER (WHERE NOT public.fn_maquina_usa_km(m.tipo_medidor)) AS horas,
       sum(a.uso) FILTER (WHERE public.fn_maquina_usa_km(m.tipo_medidor)) AS km,
       COALESCE(sum(a.custo_total), 0) AS custo,
       count(*) FILTER (WHERE a.custo_total IS NULL) AS sem_custo
  FROM public.frota_apontamentos a
  JOIN public.maquinas m ON m.id = a.maquina_id
  LEFT JOIN public.lotes l ON l.id = a.lote_id
  LEFT JOIN public.pastos p ON p.id = a.pasto_id AND a.lote_id IS NULL
 GROUP BY 1, 2, 3, 4, 5, 6;

GRANT SELECT ON public.vw_frota_rateio TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
