-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — status da ordem de serviço, medidor da máquina e validação do abastecimento
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Problemas encontrados na revisão de 2026-12-07 (todos reproduzidos em transação abortada):
--   1. A OS tinha quatro vocabulários de status (formulário, dois quadros, gatilho). Fechar a OS
--      pelo quadro gravava 'COMPLETED' e o gatilho só conhecia 'completed' → a máquina ficava
--      em manutenção para sempre. OS cancelada também prendia a máquina; concluir uma OS com
--      outra ainda na oficina liberava; excluir uma OS reativava máquina baixada.
--   2. A preventiva nunca zerava o contador de revisão: a tela gravava 'preventive' e o gatilho
--      esperava 'preventiva'. A leitura do medidor informada na OS não tinha onde ser gravada.
--   3. O medidor era atualizado comparando o texto exato 'Horômetro'/'Odômetro'. O padrão da
--      coluna é 'Horímetro' → máquina criada com o padrão nunca tinha a leitura atualizada.
--   4. O abastecimento aceitava leitura menor que a anterior, litros negativos, data futura e
--      lançamento sem máquina.
--
-- Regras desta migration:
--   * status da OS (único, em minúsculas): open | in_progress | waiting_parts | completed | cancelled.
--     Qualquer grafia antiga é convertida no servidor; grafia desconhecida é recusada.
--   * tipo da OS: preventiva | corretiva (outras grafias antigas são convertidas).
--   * a máquina fica "em manutenção" enquanto houver OS NA OFICINA ou AGUARDANDO PEÇAS.
--     OS apenas aberta (pendente/agendada) não para a máquina. Máquina inativa ou em reforma
--     nunca é alterada por OS. Máquina quebrada volta a operar quando a corretiva é concluída.
--   * concluir uma preventiva grava o medidor da revisão (leitura da OS ou, na falta, a atual).
--   * tipo de medidor: 'Odômetro' = km; qualquer outro valor = horas.
-- Idempotente. Não apaga dados.

-- ── 1. Tipo de medidor ──────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_maquina_usa_km(p_tipo_medidor text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $function$
    SELECT COALESCE(p_tipo_medidor, '') ILIKE '%od%metro%';
$function$;

-- uma grafia só para horas (a do padrão da coluna)
UPDATE public.maquinas SET tipo_medidor = 'Horímetro'
 WHERE tipo_medidor IS NULL OR (NOT public.fn_maquina_usa_km(tipo_medidor) AND tipo_medidor <> 'Horímetro');
UPDATE public.maquinas SET tipo_medidor = 'Odômetro'
 WHERE public.fn_maquina_usa_km(tipo_medidor) AND tipo_medidor <> 'Odômetro';

CREATE OR REPLACE FUNCTION public.update_machine_meter_on_fueling()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.valor_medidor IS NOT NULL AND NEW.maquina_id IS NOT NULL THEN
        UPDATE public.maquinas m
           SET quilometragem_atual = CASE
                   WHEN public.fn_maquina_usa_km(m.tipo_medidor)
                        AND NEW.valor_medidor > COALESCE(m.quilometragem_atual, 0) THEN NEW.valor_medidor
                   ELSE m.quilometragem_atual END,
               horimetro_atual = CASE
                   WHEN NOT public.fn_maquina_usa_km(m.tipo_medidor)
                        AND NEW.valor_medidor > COALESCE(m.horimetro_atual, 0) THEN NEW.valor_medidor
                   ELSE m.horimetro_atual END
         WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id;
    END IF;
    RETURN NEW;
END;
$function$;

-- ── 2. Vocabulário único da OS ──────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_os_status_canonico(p_status text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $function$
    SELECT CASE lower(btrim(COALESCE(p_status, '')))
        WHEN '' THEN 'open'
        WHEN 'open' THEN 'open'
        WHEN 'pending' THEN 'open'
        WHEN 'pendente' THEN 'open'
        WHEN 'aberta' THEN 'open'
        WHEN 'aberto' THEN 'open'
        WHEN 'agendada' THEN 'open'
        WHEN 'agendado' THEN 'open'
        WHEN 'in_progress' THEN 'in_progress'
        WHEN 'em andamento' THEN 'in_progress'
        WHEN 'em_andamento' THEN 'in_progress'
        WHEN 'oficina' THEN 'in_progress'
        WHEN 'na oficina' THEN 'in_progress'
        WHEN 'scheduled' THEN 'in_progress'   -- o formulário antigo rotulava 'scheduled' como "Na Oficina"
        WHEN 'waiting_parts' THEN 'waiting_parts'
        WHEN 'aguardando peças' THEN 'waiting_parts'
        WHEN 'aguardando pecas' THEN 'waiting_parts'
        WHEN 'aguardando_pecas' THEN 'waiting_parts'
        WHEN 'completed' THEN 'completed'
        WHEN 'concluido' THEN 'completed'
        WHEN 'concluído' THEN 'completed'
        WHEN 'concluida' THEN 'completed'
        WHEN 'concluída' THEN 'completed'
        WHEN 'finalizado' THEN 'completed'
        WHEN 'finalizada' THEN 'completed'
        WHEN 'cancelled' THEN 'cancelled'
        WHEN 'canceled' THEN 'cancelled'
        WHEN 'cancelada' THEN 'cancelled'
        WHEN 'cancelado' THEN 'cancelled'
        ELSE NULL
    END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_os_tipo_canonico(p_tipo text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $function$
    SELECT CASE
        WHEN lower(btrim(COALESCE(p_tipo, ''))) IN ('preventive', 'preventiva', 'preventivo', 'scheduled', 'agendada', 'revisão', 'revisao', 'lubrificação', 'lubrificacao')
            THEN 'preventiva'
        ELSE 'corretiva'
    END;
$function$;

ALTER TABLE public.manutencao_frota ADD COLUMN IF NOT EXISTS valor_medidor numeric;
COMMENT ON COLUMN public.manutencao_frota.valor_medidor IS
    'Leitura do horímetro/hodômetro da máquina na ordem de serviço (na abertura e, ao concluir, a leitura final).';

-- o gatilho antigo de status sai antes de normalizar o histórico (para não mexer em máquinas)
DROP TRIGGER IF EXISTS tg_update_machine_status_on_maintenance ON public.manutencao_frota;
DROP TRIGGER IF EXISTS tg_manutencao_frota_normaliza ON public.manutencao_frota;

UPDATE public.manutencao_frota
   SET status = COALESCE(public.fn_os_status_canonico(status), 'open')
 WHERE status IS DISTINCT FROM COALESCE(public.fn_os_status_canonico(status), 'open');
UPDATE public.manutencao_frota
   SET tipo = public.fn_os_tipo_canonico(COALESCE(NULLIF(btrim(tipo), ''), tipo_manutencao)),
       tipo_manutencao = public.fn_os_tipo_canonico(COALESCE(NULLIF(btrim(tipo), ''), tipo_manutencao))
 WHERE tipo IS DISTINCT FROM public.fn_os_tipo_canonico(COALESCE(NULLIF(btrim(tipo), ''), tipo_manutencao))
    OR tipo_manutencao IS DISTINCT FROM public.fn_os_tipo_canonico(COALESCE(NULLIF(btrim(tipo), ''), tipo_manutencao));

ALTER TABLE public.manutencao_frota ALTER COLUMN status SET DEFAULT 'open';
ALTER TABLE public.manutencao_frota ALTER COLUMN tipo SET DEFAULT 'corretiva';

-- Antes de gravar: converte grafias, valida o mínimo e carimba a conclusão.
CREATE OR REPLACE FUNCTION public.fn_manutencao_frota_normaliza()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
BEGIN
    v_status := public.fn_os_status_canonico(NEW.status);
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Status de ordem de serviço desconhecido: "%". Use: aberta, na oficina, aguardando peças, concluída ou cancelada.', NEW.status
            USING ERRCODE = '22023';
    END IF;
    NEW.status := v_status;

    NEW.tipo := public.fn_os_tipo_canonico(COALESCE(NULLIF(btrim(NEW.tipo), ''), NEW.tipo_manutencao));
    NEW.tipo_manutencao := NEW.tipo;

    IF NEW.maquina_id IS NULL THEN
        RAISE EXCEPTION 'Selecione a máquina ou veículo da ordem de serviço.' USING ERRCODE = '23502';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'A máquina da ordem de serviço não pertence a este cliente.' USING ERRCODE = '23503';
    END IF;
    IF COALESCE(NEW.custo, 0) < 0 THEN
        RAISE EXCEPTION 'O custo da ordem de serviço não pode ser negativo.' USING ERRCODE = '22023';
    END IF;
    IF NEW.valor_medidor IS NOT NULL AND NEW.valor_medidor < 0 THEN
        RAISE EXCEPTION 'A leitura do medidor não pode ser negativa.' USING ERRCODE = '22023';
    END IF;

    IF NEW.status = 'completed' THEN
        NEW.data_fim := COALESCE(NEW.data_fim, now());
        IF NEW.data_fim::date < NEW.data_inicio THEN
            RAISE EXCEPTION 'A data de conclusão (%) não pode ser anterior à data de início (%).',
                to_char(NEW.data_fim, 'DD/MM/YYYY'), to_char(NEW.data_inicio, 'DD/MM/YYYY') USING ERRCODE = '22023';
        END IF;
    ELSE
        NEW.data_fim := NULL;   -- OS reaberta ou cancelada não tem data de conclusão
    END IF;
    RETURN NEW;
END;
$function$;

CREATE TRIGGER tg_manutencao_frota_normaliza
    BEFORE INSERT OR UPDATE ON public.manutencao_frota
    FOR EACH ROW EXECUTE FUNCTION public.fn_manutencao_frota_normaliza();

-- Depois de gravar: situação da máquina e contador de revisão.
CREATE OR REPLACE FUNCTION public.fn_maquina_recalcula_situacao(p_maquina uuid, p_tenant uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
    v_parada boolean;
BEGIN
    IF p_maquina IS NULL THEN
        RETURN;
    END IF;
    SELECT m.status INTO v_status FROM public.maquinas m
     WHERE m.id = p_maquina AND m.tenant_id = p_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RETURN;
    END IF;
    SELECT EXISTS (SELECT 1 FROM public.manutencao_frota o
                    WHERE o.maquina_id = p_maquina AND o.tenant_id = p_tenant
                      AND o.status IN ('in_progress', 'waiting_parts'))
      INTO v_parada;

    IF v_parada AND v_status = 'active' THEN
        UPDATE public.maquinas SET status = 'maintenance' WHERE id = p_maquina AND tenant_id = p_tenant;
    ELSIF NOT v_parada AND v_status = 'maintenance' THEN
        UPDATE public.maquinas SET status = 'active' WHERE id = p_maquina AND tenant_id = p_tenant;
    END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_maquina_recalcula_situacao(uuid, uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.update_machine_status_on_maintenance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_concluiu boolean;
BEGIN
    IF TG_OP = 'DELETE' THEN
        PERFORM public.fn_maquina_recalcula_situacao(OLD.maquina_id, OLD.tenant_id);
        RETURN NULL;
    END IF;

    v_concluiu := NEW.status = 'completed' AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM 'completed');

    IF v_concluiu THEN
        UPDATE public.maquinas m
           SET -- a leitura final da OS também é uma leitura do medidor
               quilometragem_atual = CASE
                   WHEN public.fn_maquina_usa_km(m.tipo_medidor) AND NEW.valor_medidor > COALESCE(m.quilometragem_atual, 0)
                       THEN NEW.valor_medidor ELSE m.quilometragem_atual END,
               horimetro_atual = CASE
                   WHEN NOT public.fn_maquina_usa_km(m.tipo_medidor) AND NEW.valor_medidor > COALESCE(m.horimetro_atual, 0)
                       THEN NEW.valor_medidor ELSE m.horimetro_atual END,
               -- preventiva concluída zera a contagem para a próxima revisão
               ultimo_medidor_revisao = CASE
                   WHEN NEW.tipo = 'preventiva' THEN
                       COALESCE(NEW.valor_medidor,
                                CASE WHEN public.fn_maquina_usa_km(m.tipo_medidor)
                                     THEN COALESCE(m.quilometragem_atual, 0) ELSE COALESCE(m.horimetro_atual, 0) END)
                   ELSE m.ultimo_medidor_revisao END,
               -- corretiva concluída devolve a máquina quebrada à operação
               status = CASE WHEN m.status = 'broken' AND NEW.tipo = 'corretiva' THEN 'active' ELSE m.status END
         WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id;
    END IF;

    PERFORM public.fn_maquina_recalcula_situacao(NEW.maquina_id, NEW.tenant_id);
    IF TG_OP = 'UPDATE' AND OLD.maquina_id IS DISTINCT FROM NEW.maquina_id THEN
        PERFORM public.fn_maquina_recalcula_situacao(OLD.maquina_id, OLD.tenant_id);
    END IF;
    RETURN NULL;
END;
$function$;

CREATE TRIGGER tg_update_machine_status_on_maintenance
    AFTER INSERT OR DELETE OR UPDATE OF status, maquina_id ON public.manutencao_frota
    FOR EACH ROW EXECUTE FUNCTION public.update_machine_status_on_maintenance();

-- ── 3. Abastecimento: o mínimo que o servidor tem de recusar ────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_frota_num(p_valor numeric)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $function$
    SELECT replace(trim(to_char(p_valor, 'FM9999999990.0')), '.', ',');
$function$;

CREATE OR REPLACE FUNCTION public.fn_abastecimento_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    v_ref record;
BEGIN
    IF NEW.maquina_id IS NULL THEN
        RAISE EXCEPTION 'Selecione a máquina ou veículo abastecido.' USING ERRCODE = '23502';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'A máquina do abastecimento não pertence a este cliente.' USING ERRCODE = '23503';
    END IF;
    -- negativo é recusado na hora; o zero só é conferido no fim da transação (gatilho adiado
    -- abaixo), porque a função registrar_abastecimento grava o cabeçalho antes de somar os itens
    IF NEW.litros IS NULL OR NEW.litros < 0 THEN
        RAISE EXCEPTION 'Informe a quantidade abastecida (maior que zero).' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(NEW.valor_total, 0) < 0 THEN
        RAISE EXCEPTION 'O valor do abastecimento não pode ser negativo.' USING ERRCODE = '22023';
    END IF;
    IF NEW.data > v_hoje + 1 THEN
        RAISE EXCEPTION 'A data do abastecimento (%) está no futuro.', to_char(NEW.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;

    IF NEW.valor_medidor IS NOT NULL THEN
        IF NEW.valor_medidor < 0 THEN
            RAISE EXCEPTION 'A leitura do medidor não pode ser negativa.' USING ERRCODE = '22023';
        END IF;
        -- só confere quando a leitura (ou a data, ou a máquina) está sendo informada/alterada
        IF TG_OP = 'INSERT'
           OR NEW.valor_medidor IS DISTINCT FROM OLD.valor_medidor
           OR NEW.data IS DISTINCT FROM OLD.data
           OR NEW.maquina_id IS DISTINCT FROM OLD.maquina_id THEN
            SELECT a.valor_medidor, a.data INTO v_ref
              FROM public.abastecimentos a
             WHERE a.maquina_id = NEW.maquina_id AND a.tenant_id = NEW.tenant_id AND a.id <> NEW.id
               AND a.valor_medidor IS NOT NULL AND a.data < NEW.data
             ORDER BY a.data DESC, a.valor_medidor DESC LIMIT 1;
            IF FOUND AND NEW.valor_medidor < v_ref.valor_medidor THEN
                RAISE EXCEPTION 'A leitura do medidor (%) é menor que a do abastecimento anterior (% em %). Confira o horímetro/hodômetro.',
                    public.fn_frota_num(NEW.valor_medidor), public.fn_frota_num(v_ref.valor_medidor),
                    to_char(v_ref.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
            END IF;
            SELECT a.valor_medidor, a.data INTO v_ref
              FROM public.abastecimentos a
             WHERE a.maquina_id = NEW.maquina_id AND a.tenant_id = NEW.tenant_id AND a.id <> NEW.id
               AND a.valor_medidor IS NOT NULL AND a.data > NEW.data
             ORDER BY a.data ASC, a.valor_medidor ASC LIMIT 1;
            IF FOUND AND NEW.valor_medidor > v_ref.valor_medidor THEN
                RAISE EXCEPTION 'A leitura do medidor (%) é maior que a de um abastecimento posterior (% em %). Confira a data e o horímetro/hodômetro.',
                    public.fn_frota_num(NEW.valor_medidor), public.fn_frota_num(v_ref.valor_medidor),
                    to_char(v_ref.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_abastecimento_valida ON public.abastecimentos;
CREATE TRIGGER tg_abastecimento_valida
    BEFORE INSERT OR UPDATE ON public.abastecimentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_abastecimento_valida();

-- Abastecimento sem litros: conferido no fim da transação, sobre a linha como ficou.
CREATE OR REPLACE FUNCTION public.fn_abastecimento_exige_litros()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF EXISTS (SELECT 1 FROM public.abastecimentos a WHERE a.id = NEW.id AND COALESCE(a.litros, 0) <= 0) THEN
        RAISE EXCEPTION 'Informe a quantidade abastecida (maior que zero).' USING ERRCODE = '22023';
    END IF;
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS tg_abastecimento_exige_litros ON public.abastecimentos;
CREATE CONSTRAINT TRIGGER tg_abastecimento_exige_litros
    AFTER INSERT OR UPDATE OF litros ON public.abastecimentos
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION public.fn_abastecimento_exige_litros();

-- ── 4. Indicadores do painel ────────────────────────────────────────────────────────────────
-- Antes: MTBF somava horas com quilômetros e, sem corretiva, devolvia o total de horas como se
-- fosse intervalo entre falhas; disponibilidade ignorava máquina quebrada e contava a baixada.
CREATE OR REPLACE FUNCTION public.calculate_fleet_kpis(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_total_machines INT;
    v_frota_util INT;
    v_paradas INT;
    v_total_fuel_cost NUMERIC;
    v_total_maint_cost NUMERIC;
    v_depreciation NUMERIC;
    v_availability NUMERIC;
    v_mtbf NUMERIC;
    v_corretivas INT;
    v_horas NUMERIC;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE status <> 'inactive'),
           COUNT(*) FILTER (WHERE status IN ('maintenance', 'broken', 'reforming'))
      INTO v_total_machines, v_frota_util, v_paradas
      FROM public.maquinas
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    IF v_total_machines = 0 THEN
        RETURN '{"availability": 0, "total_tco": 0, "mtbf": 0, "fuel_cost": 0, "maint_cost": 0, "depreciation_month": 0, "total_machines": 0, "stopped_machines": 0, "corrective_orders": 0}'::jsonb;
    END IF;

    -- disponibilidade no momento: máquinas em condição de trabalhar ÷ frota não baixada
    v_availability := CASE WHEN v_frota_util > 0
                           THEN ((v_frota_util - v_paradas)::NUMERIC / v_frota_util) * 100.0 ELSE 0 END;

    SELECT COALESCE(SUM(valor_total), 0) INTO v_total_fuel_cost
      FROM public.abastecimentos
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    SELECT COALESCE(SUM(custo), 0) INTO v_total_maint_cost
      FROM public.manutencao_frota
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status <> 'cancelled';

    SELECT COALESCE(SUM(valor_compra / GREATEST(vida_util_anos, 1) / 12), 0) INTO v_depreciation
      FROM public.maquinas
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status <> 'inactive';

    -- MTBF só faz sentido em horas: horas das máquinas de horímetro ÷ corretivas dessas máquinas
    SELECT COALESCE(SUM(COALESCE(horimetro_atual, 0)), 0) INTO v_horas
      FROM public.maquinas
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND NOT public.fn_maquina_usa_km(tipo_medidor);

    SELECT COUNT(*) INTO v_corretivas
      FROM public.manutencao_frota o
      JOIN public.maquinas m ON m.id = o.maquina_id
     WHERE o.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR o.fazenda_id = p_fazenda_id)
       AND o.tipo = 'corretiva' AND o.status <> 'cancelled'
       AND NOT public.fn_maquina_usa_km(m.tipo_medidor);

    v_mtbf := CASE WHEN v_corretivas > 0 THEN v_horas / v_corretivas ELSE 0 END;

    RETURN jsonb_build_object(
        'availability', ROUND(v_availability, 1),
        'total_tco', ROUND(v_total_fuel_cost + v_total_maint_cost + v_depreciation, 2),
        'mtbf', ROUND(v_mtbf, 0),
        'fuel_cost', ROUND(v_total_fuel_cost, 2),
        'maint_cost', ROUND(v_total_maint_cost, 2),
        'depreciation_month', ROUND(v_depreciation, 2),
        'total_machines', v_total_machines,
        'stopped_machines', v_paradas,
        'corrective_orders', v_corretivas
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.calculate_fleet_kpis(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.calculate_fleet_kpis(uuid, uuid) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
