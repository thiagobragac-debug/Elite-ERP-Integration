-- PCT-28 · FRO-10 — Apontamento que fecha com o horímetro e com o custo real da máquina.
--
-- 1) frota_apontamentos ganha medidor_inicial/medidor_final; com os dois, o servidor calcula o uso
--    (final − inicial), recusa final <= inicial e avança o medidor da máquina se o final for maior.
-- 2) vw_frota_conciliacao_mensal (máquina × mês): uso medido × apontado e custo real × distribuído.
--    A diferença fica visível como "não distribuído"; nada é rateado automaticamente (decisão sugerida).
-- Idempotente. Aplicar com: npx supabase db query --linked -f <este arquivo>

ALTER TABLE public.frota_apontamentos
    ADD COLUMN IF NOT EXISTS medidor_inicial numeric,
    ADD COLUMN IF NOT EXISTS medidor_final numeric;

ALTER TABLE public.frota_apontamentos DROP CONSTRAINT IF EXISTS frota_apontamentos_medidor_chk;
ALTER TABLE public.frota_apontamentos ADD CONSTRAINT frota_apontamentos_medidor_chk
    CHECK ((medidor_inicial IS NULL AND medidor_final IS NULL)
        OR (medidor_inicial IS NOT NULL AND medidor_final IS NOT NULL AND medidor_inicial >= 0 AND medidor_final > medidor_inicial));

-- Corpo vivo (14/12/2026) + bloco do medidor (PCT-28).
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

    -- PCT-28 (FRO-10): com horímetro/hodômetro inicial e final, o uso é a diferença entre eles
    IF (NEW.medidor_inicial IS NULL) IS DISTINCT FROM (NEW.medidor_final IS NULL) THEN
        RAISE EXCEPTION 'Informe o medidor inicial e o final (ou deixe os dois em branco e digite o uso).' USING ERRCODE = '22023';
    END IF;
    IF NEW.medidor_final IS NOT NULL THEN
        IF NEW.medidor_final <= NEW.medidor_inicial THEN
            RAISE EXCEPTION 'O medidor final (%) precisa ser maior que o inicial (%).', NEW.medidor_final, NEW.medidor_inicial USING ERRCODE = '22023';
        END IF;
        NEW.uso := NEW.medidor_final - NEW.medidor_inicial;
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

-- Avança o medidor da máquina (mesma regra de update_machine_meter_on_fueling: só se for maior).
CREATE OR REPLACE FUNCTION public.fn_frota_apontamento_atualiza_medidor()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.medidor_final IS NOT NULL THEN
        UPDATE public.maquinas m
           SET quilometragem_atual = CASE
                   WHEN public.fn_maquina_usa_km(m.tipo_medidor)
                        AND NEW.medidor_final > COALESCE(m.quilometragem_atual, 0) THEN NEW.medidor_final
                   ELSE m.quilometragem_atual END,
               horimetro_atual = CASE
                   WHEN NOT public.fn_maquina_usa_km(m.tipo_medidor)
                        AND NEW.medidor_final > COALESCE(m.horimetro_atual, 0) THEN NEW.medidor_final
                   ELSE m.horimetro_atual END
         WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id;
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_apontamento_atualiza_medidor ON public.frota_apontamentos;
CREATE TRIGGER tg_frota_apontamento_atualiza_medidor
    AFTER INSERT OR UPDATE OF medidor_final ON public.frota_apontamentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_apontamento_atualiza_medidor();

-- Conciliação mensal por máquina (últimos 12 meses).
-- uso_medido = maior − menor leitura do mês (abastecimentos, OS, checklists e apontamentos).
CREATE OR REPLACE VIEW public.vw_frota_conciliacao_mensal WITH (security_invoker = true) AS
 WITH lim AS (
         SELECT date_trunc('month', (timezone('America/Sao_Paulo'::text, now())::date - interval '11 months'))::date AS ini
        ), leituras AS (
         SELECT a.maquina_id, date_trunc('month', a.data)::date AS mes, a.valor_medidor AS v
           FROM abastecimentos a, lim WHERE a.valor_medidor > 0 AND a.data >= lim.ini
         UNION ALL
         SELECT o.maquina_id, date_trunc('month', o.data_inicio)::date, o.valor_medidor
           FROM manutencao_frota o, lim WHERE o.valor_medidor > 0 AND o.status <> 'cancelled' AND o.data_inicio >= lim.ini
         UNION ALL
         SELECT c.maquina_id, date_trunc('month', c.data)::date, c.leitura_medidor
           FROM frota_checklists c, lim WHERE c.leitura_medidor > 0 AND c.data >= lim.ini
         UNION ALL
         SELECT p.maquina_id, date_trunc('month', p.data)::date, p.medidor_inicial
           FROM frota_apontamentos p, lim WHERE p.medidor_inicial > 0 AND p.data >= lim.ini
         UNION ALL
         SELECT p.maquina_id, date_trunc('month', p.data)::date, p.medidor_final
           FROM frota_apontamentos p, lim WHERE p.medidor_final > 0 AND p.data >= lim.ini
        ), medido AS (
         SELECT maquina_id, mes, max(v) - min(v) AS uso_medido FROM leituras GROUP BY maquina_id, mes
        ), apontado AS (
         SELECT p.maquina_id, date_trunc('month', p.data)::date AS mes,
                sum(p.uso) AS uso_apontado, COALESCE(sum(p.custo_total), 0) AS custo_distribuido
           FROM frota_apontamentos p, lim WHERE p.data >= lim.ini GROUP BY 1, 2
        ), comb AS (
         SELECT a.maquina_id, date_trunc('month', a.data)::date AS mes, sum(a.valor_total) AS custo
           FROM abastecimentos a, lim WHERE a.data >= lim.ini GROUP BY 1, 2
        ), os AS (
         SELECT o.maquina_id, date_trunc('month', o.data_inicio)::date AS mes, sum(o.custo) AS custo
           FROM manutencao_frota o, lim WHERE o.status <> 'cancelled' AND o.data_inicio >= lim.ini GROUP BY 1, 2
        ), chaves AS (
         SELECT maquina_id, mes FROM medido
         UNION SELECT maquina_id, mes FROM apontado
         UNION SELECT maquina_id, mes FROM comb
         UNION SELECT maquina_id, mes FROM os
        ), calc AS (
         SELECT m.tenant_id, m.fazenda_id, m.id AS maquina_id, m.nome AS maquina_nome,
                public.fn_maquina_usa_km(m.tipo_medidor) AS usa_km, k.mes,
                COALESCE(md.uso_medido, 0) AS uso_medido,
                COALESCE(ap.uso_apontado, 0) AS uso_apontado,
                COALESCE(cb.custo, 0) AS custo_combustivel,
                COALESCE(os.custo, 0) AS custo_manutencao,
                COALESCE(md.uso_medido, 0) * public.fn_frota_depreciacao_unidade(m.id) AS custo_depreciacao,
                COALESCE(ap.custo_distribuido, 0) AS custo_distribuido
           FROM chaves k
             JOIN maquinas m ON m.id = k.maquina_id
             LEFT JOIN medido md ON md.maquina_id = k.maquina_id AND md.mes = k.mes
             LEFT JOIN apontado ap ON ap.maquina_id = k.maquina_id AND ap.mes = k.mes
             LEFT JOIN comb cb ON cb.maquina_id = k.maquina_id AND cb.mes = k.mes
             LEFT JOIN os ON os.maquina_id = k.maquina_id AND os.mes = k.mes
        )
 SELECT tenant_id, fazenda_id, maquina_id, maquina_nome, usa_km, mes,
    round(uso_medido, 1) AS uso_medido,
    round(uso_apontado, 1) AS uso_apontado,
    round(uso_medido - uso_apontado, 1) AS nao_apontado,
        CASE WHEN uso_medido > 0 THEN round(100 * (uso_medido - uso_apontado) / uso_medido, 1) END AS nao_apontado_pct,
    round(custo_combustivel, 2) AS custo_combustivel,
    round(custo_manutencao, 2) AS custo_manutencao,
    round(custo_depreciacao, 2) AS custo_depreciacao,
    round(custo_combustivel + custo_manutencao + custo_depreciacao, 2) AS custo_real,
    round(custo_distribuido, 2) AS custo_distribuido,
    round(custo_combustivel + custo_manutencao + custo_depreciacao - custo_distribuido, 2) AS diferenca,
    (uso_medido > 0 AND (uso_medido - uso_apontado) > 0.10 * uso_medido) AS sem_dono
   FROM calc;

GRANT SELECT ON public.vw_frota_conciliacao_mensal TO authenticated, service_role;
