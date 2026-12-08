-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — plano de manutenção preventiva
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: cada máquina tinha UM intervalo de revisão (maquinas.intervalo_revisao) e nada avisava
-- o vencimento. Óleo, filtros, hidráulico e arrefecimento vencem em prazos diferentes, e veículo
-- de pouco uso vence por tempo antes de vencer por quilometragem.
--
-- Regras desta migration:
--   * manutencao_planos: cada linha é um serviço preventivo de uma máquina, com intervalo pelo
--     medidor (horas ou km, na unidade da máquina) e/ou por tempo (dias). Vence o que chegar
--     primeiro. Guarda a última realização (leitura e data).
--   * toda máquina tem um item "Revisão geral" (revisao_base), espelho do intervalo do cadastro:
--     mudar um muda o outro. Os demais itens são livres.
--   * situação de cada item (visão vw_frota_plano_preventivo): VENCIDA, PROXIMA (faltam 10% do
--     intervalo ou menos; por tempo, 10% ou 7 dias, o que for maior) ou EM_DIA.
--   * abrir_os_do_plano: gera a OS preventiva do item (uma por vez). Concluir essa OS zera a
--     contagem DAQUELE item. OS preventiva sem item zera a revisão geral, como antes.
-- Idempotente. Não apaga dados.

-- ── 1. Itens do plano ───────────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.manutencao_planos (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid REFERENCES public.fazendas(id),
    maquina_id uuid NOT NULL REFERENCES public.maquinas(id) ON DELETE CASCADE,
    descricao text NOT NULL,
    intervalo_medidor numeric CHECK (intervalo_medidor IS NULL OR intervalo_medidor > 0),
    intervalo_dias integer CHECK (intervalo_dias IS NULL OR intervalo_dias > 0),
    ultimo_medidor numeric NOT NULL DEFAULT 0 CHECK (ultimo_medidor >= 0),
    ultima_data date,
    revisao_base boolean NOT NULL DEFAULT false,
    ativo boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT manutencao_planos_tem_intervalo CHECK (intervalo_medidor IS NOT NULL OR intervalo_dias IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS idx_manutencao_planos_maquina ON public.manutencao_planos (maquina_id);
CREATE INDEX IF NOT EXISTS idx_manutencao_planos_tenant ON public.manutencao_planos (tenant_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_manutencao_planos_base ON public.manutencao_planos (maquina_id) WHERE revisao_base;
CREATE UNIQUE INDEX IF NOT EXISTS uq_manutencao_planos_servico ON public.manutencao_planos (maquina_id, lower(btrim(descricao)));

COMMENT ON TABLE public.manutencao_planos IS
    'Plano de manutenção preventiva: serviços periódicos de cada máquina, por horas/km e/ou por tempo.';

ALTER TABLE public.manutencao_frota
    ADD COLUMN IF NOT EXISTS plano_id uuid REFERENCES public.manutencao_planos(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_manutencao_frota_plano ON public.manutencao_frota (plano_id) WHERE plano_id IS NOT NULL;
COMMENT ON COLUMN public.manutencao_frota.plano_id IS 'Item do plano preventivo que originou a OS; concluir a OS zera a contagem desse item.';

ALTER TABLE public.manutencao_planos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS manutencao_planos_select ON public.manutencao_planos;
CREATE POLICY manutencao_planos_select ON public.manutencao_planos
    FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP POLICY IF EXISTS manutencao_planos_insert ON public.manutencao_planos;
CREATE POLICY manutencao_planos_insert ON public.manutencao_planos
    FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota_manutencao', 'write')));

DROP POLICY IF EXISTS manutencao_planos_update ON public.manutencao_planos;
CREATE POLICY manutencao_planos_update ON public.manutencao_planos
    FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota_manutencao', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota_manutencao', 'write')));

DROP POLICY IF EXISTS manutencao_planos_delete ON public.manutencao_planos;
CREATE POLICY manutencao_planos_delete ON public.manutencao_planos
    FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota_manutencao', 'write')));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.manutencao_planos TO authenticated;
GRANT ALL ON public.manutencao_planos TO service_role;

-- ── 2. Regras do item ───────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_manutencao_plano_prepara()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_maq record;
BEGIN
    SELECT m.tenant_id, m.fazenda_id INTO v_maq FROM public.maquinas m WHERE m.id = NEW.maquina_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Selecione a máquina do item do plano.' USING ERRCODE = '23503';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.maquina_id IS DISTINCT FROM OLD.maquina_id THEN
        RAISE EXCEPTION 'O item do plano não muda de máquina: crie o item na outra máquina.' USING ERRCODE = '22023';
    END IF;
    NEW.tenant_id := v_maq.tenant_id;
    NEW.fazenda_id := v_maq.fazenda_id;
    NEW.descricao := btrim(COALESCE(NEW.descricao, ''));
    IF NEW.descricao = '' THEN
        RAISE EXCEPTION 'Informe o serviço do item do plano (ex.: troca de óleo do motor).' USING ERRCODE = '22023';
    END IF;
    IF NEW.intervalo_medidor IS NULL AND NEW.intervalo_dias IS NULL THEN
        RAISE EXCEPTION 'Informe o intervalo do serviço: por horas/km, por tempo, ou os dois.' USING ERRCODE = '22023';
    END IF;
    IF NEW.revisao_base AND NEW.intervalo_medidor IS NULL THEN
        RAISE EXCEPTION 'A revisão geral da máquina precisa de intervalo em horas ou km.' USING ERRCODE = '22023';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.revisao_base IS DISTINCT FROM OLD.revisao_base THEN
        RAISE EXCEPTION 'A revisão geral é criada pelo cadastro da máquina e não pode ser trocada por outro item.' USING ERRCODE = '22023';
    END IF;
    IF NEW.ultima_data IS NOT NULL AND NEW.ultima_data > (timezone('America/Sao_Paulo', now()))::date + 1 THEN
        RAISE EXCEPTION 'A data da última realização não pode estar no futuro.' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_manutencao_plano_prepara ON public.manutencao_planos;
CREATE TRIGGER tg_manutencao_plano_prepara
    BEFORE INSERT OR UPDATE ON public.manutencao_planos
    FOR EACH ROW EXECUTE FUNCTION public.fn_manutencao_plano_prepara();

-- A revisão geral só sai junto com a máquina.
CREATE OR REPLACE FUNCTION public.fn_manutencao_plano_protege_base()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF OLD.revisao_base AND EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = OLD.maquina_id) THEN
        RAISE EXCEPTION 'A revisão geral faz parte do cadastro da máquina e não pode ser excluída. Para mudar o intervalo, edite o item.'
            USING ERRCODE = '22023';
    END IF;
    RETURN OLD;
END;
$function$;

DROP TRIGGER IF EXISTS tg_manutencao_plano_protege_base ON public.manutencao_planos;
CREATE TRIGGER tg_manutencao_plano_protege_base
    BEFORE DELETE ON public.manutencao_planos
    FOR EACH ROW EXECUTE FUNCTION public.fn_manutencao_plano_protege_base();

-- ── 3. Revisão geral: espelho do cadastro da máquina (nos dois sentidos) ────────────────────
CREATE OR REPLACE FUNCTION public.fn_maquina_espelha_revisao_geral()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_intervalo numeric := COALESCE(NULLIF(NEW.intervalo_revisao, 0),
                                    CASE WHEN public.fn_maquina_usa_km(NEW.tipo_medidor) THEN 10000 ELSE 250 END);
    v_ultimo numeric := COALESCE(NEW.ultimo_medidor_revisao, 0);
BEGIN
    IF EXISTS (SELECT 1 FROM public.manutencao_planos p WHERE p.maquina_id = NEW.id AND p.revisao_base) THEN
        UPDATE public.manutencao_planos p
           SET intervalo_medidor = v_intervalo, ultimo_medidor = v_ultimo
         WHERE p.maquina_id = NEW.id AND p.revisao_base
           AND (p.intervalo_medidor IS DISTINCT FROM v_intervalo OR p.ultimo_medidor IS DISTINCT FROM v_ultimo);
    ELSE
        INSERT INTO public.manutencao_planos (tenant_id, fazenda_id, maquina_id, descricao, intervalo_medidor, ultimo_medidor, revisao_base)
        VALUES (NEW.tenant_id, NEW.fazenda_id, NEW.id, 'Revisão geral', v_intervalo, v_ultimo, true)
        ON CONFLICT DO NOTHING;
    END IF;
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS tg_maquina_espelha_revisao_geral ON public.maquinas;
CREATE TRIGGER tg_maquina_espelha_revisao_geral
    AFTER INSERT OR UPDATE OF intervalo_revisao, ultimo_medidor_revisao, tipo_medidor ON public.maquinas
    FOR EACH ROW EXECUTE FUNCTION public.fn_maquina_espelha_revisao_geral();

CREATE OR REPLACE FUNCTION public.fn_manutencao_plano_espelha_maquina()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.revisao_base THEN
        UPDATE public.maquinas m
           SET intervalo_revisao = round(NEW.intervalo_medidor)::integer, ultimo_medidor_revisao = NEW.ultimo_medidor
         WHERE m.id = NEW.maquina_id
           AND (m.intervalo_revisao IS DISTINCT FROM round(NEW.intervalo_medidor)::integer
                OR m.ultimo_medidor_revisao IS DISTINCT FROM NEW.ultimo_medidor);
    END IF;
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS tg_manutencao_plano_espelha_maquina ON public.manutencao_planos;
CREATE TRIGGER tg_manutencao_plano_espelha_maquina
    AFTER UPDATE OF intervalo_medidor, ultimo_medidor ON public.manutencao_planos
    FOR EACH ROW EXECUTE FUNCTION public.fn_manutencao_plano_espelha_maquina();

-- máquinas que já existem ganham a revisão geral
INSERT INTO public.manutencao_planos (tenant_id, fazenda_id, maquina_id, descricao, intervalo_medidor, ultimo_medidor, revisao_base)
SELECT m.tenant_id, m.fazenda_id, m.id, 'Revisão geral',
       COALESCE(NULLIF(m.intervalo_revisao, 0), CASE WHEN public.fn_maquina_usa_km(m.tipo_medidor) THEN 10000 ELSE 250 END),
       COALESCE(m.ultimo_medidor_revisao, 0), true
  FROM public.maquinas m
 WHERE m.tenant_id IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM public.manutencao_planos p WHERE p.maquina_id = m.id AND p.revisao_base)
ON CONFLICT DO NOTHING;

-- ── 4. OS concluída zera a contagem do item ─────────────────────────────────────────────────
-- (substitui a função da migration 20261211120000: a mesma lógica + o item do plano)
CREATE OR REPLACE FUNCTION public.update_machine_status_on_maintenance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_concluiu boolean;
    v_item_especifico boolean := false;
    v_leitura numeric;
BEGIN
    IF TG_OP = 'DELETE' THEN
        PERFORM public.fn_maquina_recalcula_situacao(OLD.maquina_id, OLD.tenant_id);
        RETURN NULL;
    END IF;

    v_concluiu := NEW.status = 'completed' AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM 'completed');

    IF v_concluiu THEN
        -- OS de um item específico do plano (não a revisão geral)?
        IF NEW.plano_id IS NOT NULL THEN
            SELECT NOT p.revisao_base INTO v_item_especifico FROM public.manutencao_planos p WHERE p.id = NEW.plano_id;
            v_item_especifico := COALESCE(v_item_especifico, false);
        END IF;

        UPDATE public.maquinas m
           SET -- a leitura final da OS também é uma leitura do medidor
               quilometragem_atual = CASE
                   WHEN public.fn_maquina_usa_km(m.tipo_medidor) AND NEW.valor_medidor > COALESCE(m.quilometragem_atual, 0)
                       THEN NEW.valor_medidor ELSE m.quilometragem_atual END,
               horimetro_atual = CASE
                   WHEN NOT public.fn_maquina_usa_km(m.tipo_medidor) AND NEW.valor_medidor > COALESCE(m.horimetro_atual, 0)
                       THEN NEW.valor_medidor ELSE m.horimetro_atual END,
               -- preventiva sem item (ou da revisão geral) zera a revisão geral;
               -- a de um item específico só zera aquele item
               ultimo_medidor_revisao = CASE
                   WHEN NEW.tipo = 'preventiva' AND NOT v_item_especifico THEN
                       COALESCE(NEW.valor_medidor,
                                CASE WHEN public.fn_maquina_usa_km(m.tipo_medidor)
                                     THEN COALESCE(m.quilometragem_atual, 0) ELSE COALESCE(m.horimetro_atual, 0) END)
                   ELSE m.ultimo_medidor_revisao END,
               -- corretiva concluída devolve a máquina quebrada à operação
               status = CASE WHEN m.status = 'broken' AND NEW.tipo = 'corretiva' THEN 'active' ELSE m.status END
         WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id;

        IF NEW.tipo = 'preventiva' THEN
            SELECT CASE WHEN public.fn_maquina_usa_km(m.tipo_medidor) THEN COALESCE(m.quilometragem_atual, 0) ELSE COALESCE(m.horimetro_atual, 0) END
              INTO v_leitura FROM public.maquinas m WHERE m.id = NEW.maquina_id;
            v_leitura := COALESCE(NEW.valor_medidor, v_leitura, 0);
            IF v_item_especifico THEN
                UPDATE public.manutencao_planos
                   SET ultimo_medidor = v_leitura, ultima_data = COALESCE(NEW.data_fim, now())::date
                 WHERE id = NEW.plano_id;
            ELSE
                -- a leitura da revisão geral já foi espelhada pelo cadastro; aqui entra a data
                UPDATE public.manutencao_planos
                   SET ultima_data = COALESCE(NEW.data_fim, now())::date
                 WHERE maquina_id = NEW.maquina_id AND revisao_base;
            END IF;
        END IF;
    END IF;

    PERFORM public.fn_maquina_recalcula_situacao(NEW.maquina_id, NEW.tenant_id);
    IF TG_OP = 'UPDATE' AND OLD.maquina_id IS DISTINCT FROM NEW.maquina_id THEN
        PERFORM public.fn_maquina_recalcula_situacao(OLD.maquina_id, OLD.tenant_id);
    END IF;
    RETURN NULL;
END;
$function$;

-- ── 5. Situação de cada item ────────────────────────────────────────────────────────────────
CREATE OR REPLACE VIEW public.vw_frota_plano_preventivo
WITH (security_invoker = true) AS
WITH base AS (
    SELECT p.*,
           m.nome AS maquina_nome, m.status AS maquina_status, m.tipo_medidor, m.placa AS maquina_placa,
           public.fn_maquina_usa_km(m.tipo_medidor) AS usa_km,
           CASE WHEN public.fn_maquina_usa_km(m.tipo_medidor)
                THEN COALESCE(m.quilometragem_atual, 0) ELSE COALESCE(m.horimetro_atual, 0) END AS medidor_atual,
           (timezone('America/Sao_Paulo', now()))::date AS hoje
      FROM public.manutencao_planos p
      JOIN public.maquinas m ON m.id = p.maquina_id
), calc AS (
    SELECT b.*,
           GREATEST(b.medidor_atual - b.ultimo_medidor, 0) AS usado,
           b.ultimo_medidor + b.intervalo_medidor AS proximo_medidor,
           b.intervalo_medidor - (b.medidor_atual - b.ultimo_medidor) AS restante_medidor,
           (COALESCE(b.ultima_data, b.created_at::date) + b.intervalo_dias) AS proxima_data,
           (COALESCE(b.ultima_data, b.created_at::date) + b.intervalo_dias) - b.hoje AS dias_restantes
      FROM base b
)
SELECT c.id, c.tenant_id, c.fazenda_id, c.maquina_id, c.descricao, c.intervalo_medidor, c.intervalo_dias,
       c.ultimo_medidor, c.ultima_data, c.revisao_base, c.ativo, c.created_at,
       c.maquina_nome, c.maquina_status, c.maquina_placa, c.tipo_medidor, c.usa_km, c.medidor_atual,
       c.usado, c.proximo_medidor, c.restante_medidor, c.proxima_data, c.dias_restantes,
       CASE
           WHEN (c.intervalo_medidor IS NOT NULL AND c.restante_medidor <= 0)
             OR (c.intervalo_dias IS NOT NULL AND c.dias_restantes < 0) THEN 'VENCIDA'
           WHEN (c.intervalo_medidor IS NOT NULL AND c.restante_medidor <= c.intervalo_medidor * 0.10)
             OR (c.intervalo_dias IS NOT NULL AND c.dias_restantes <= GREATEST(7, ceil(c.intervalo_dias * 0.10))) THEN 'PROXIMA'
           ELSE 'EM_DIA'
       END AS situacao,
       -- OS em andamento para o item (a revisão geral também conta a preventiva aberta sem item)
       (SELECT o.id FROM public.manutencao_frota o
         WHERE o.maquina_id = c.maquina_id AND o.status IN ('open', 'in_progress', 'waiting_parts')
           AND (o.plano_id = c.id OR (c.revisao_base AND o.plano_id IS NULL AND o.tipo = 'preventiva'))
         ORDER BY o.created_at LIMIT 1) AS os_aberta_id
  FROM calc c;

GRANT SELECT ON public.vw_frota_plano_preventivo TO authenticated, service_role;

-- ── 6. Abrir a OS do item ───────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.abrir_os_do_plano(p_plano_id uuid, p_tenant_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_item record;
    v_os uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;
    SELECT v.* INTO v_item FROM public.vw_frota_plano_preventivo v
     WHERE v.id = p_plano_id AND v.tenant_id = p_tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Item do plano não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF NOT v_item.ativo THEN
        RAISE EXCEPTION 'Este item do plano está pausado: reative o item antes de abrir a OS.' USING ERRCODE = '22023';
    END IF;
    IF v_item.maquina_status = 'inactive' THEN
        RAISE EXCEPTION 'A máquina está baixada (inativa): não se abre OS preventiva para ela.' USING ERRCODE = '22023';
    END IF;
    IF v_item.os_aberta_id IS NOT NULL THEN
        RAISE EXCEPTION 'Já existe uma ordem de serviço em andamento para este item do plano.' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.manutencao_frota (
        tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status, valor_medidor, plano_id
    ) VALUES (
        v_item.tenant_id, v_item.fazenda_id, v_item.maquina_id, 'preventiva',
        'Preventiva: ' || v_item.descricao, (timezone('America/Sao_Paulo', now()))::date, 'open',
        v_item.medidor_atual, v_item.id
    ) RETURNING id INTO v_os;

    RETURN jsonb_build_object('success', true, 'id', v_os);
END;
$function$;

REVOKE ALL ON FUNCTION public.abrir_os_do_plano(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.abrir_os_do_plano(uuid, uuid) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
