-- FRO-02 e FRO-03: destino obrigatório no apontamento de trato e custo de referência quando não há custo medido.
ALTER TABLE public.maquinas ADD COLUMN IF NOT EXISTS custo_hora_referencia numeric CHECK (custo_hora_referencia IS NULL OR custo_hora_referencia >= 0);
ALTER TABLE public.frota_apontamentos ADD COLUMN IF NOT EXISTS custo_origem text CHECK (custo_origem IS NULL OR custo_origem IN ('MEDIDO', 'REFERENCIA', 'MANUAL'));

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

    -- FRO-02: serviço de trato precisa dizer onde foi feito, senão o custo não chega ao lote.
    IF (TG_OP = 'INSERT' OR NEW.atividade IS DISTINCT FROM OLD.atividade
        OR NEW.lote_id IS DISTINCT FROM OLD.lote_id OR NEW.pasto_id IS DISTINCT FROM OLD.pasto_id)
       AND NEW.atividade ~* '(trato|silagem|distribui)' AND NEW.lote_id IS NULL AND NEW.pasto_id IS NULL THEN
        RAISE EXCEPTION 'A atividade "%" precisa do lote ou do pasto onde o serviço foi feito.', NEW.atividade USING ERRCODE = '22023';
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
    IF TG_OP = 'INSERT' THEN
        IF NEW.custo_unitario IS NOT NULL THEN
            NEW.custo_origem := coalesce(NEW.custo_origem, 'MANUAL');
        ELSE
            SELECT c.custo_por_unidade INTO v_custo FROM public.vw_frota_custo_maquina c WHERE c.maquina_id = NEW.maquina_id;
            IF v_custo IS NOT NULL THEN
                NEW.custo_unitario := v_custo; NEW.custo_origem := 'MEDIDO';
            ELSE
                -- FRO-03: sem custo medido, usa o custo por hora de referência da máquina (marcado como estimado).
                SELECT m.custo_hora_referencia INTO v_custo FROM public.maquinas m WHERE m.id = NEW.maquina_id;
                NEW.custo_unitario := v_custo;
                NEW.custo_origem := CASE WHEN v_custo IS NOT NULL THEN 'REFERENCIA' END;
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

-- Ao cadastrar o custo de referência, os apontamentos que ficaram sem custo passam a tê-lo.
CREATE OR REPLACE FUNCTION public.fn_frota_referencia_preenche() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.custo_hora_referencia IS NOT NULL THEN
        UPDATE public.frota_apontamentos
           SET custo_unitario = NEW.custo_hora_referencia, custo_origem = 'REFERENCIA'
         WHERE maquina_id = NEW.id AND tenant_id = NEW.tenant_id
           AND (custo_unitario IS NULL OR custo_origem = 'REFERENCIA');
    END IF;
    RETURN NEW;
END $function$;
DROP TRIGGER IF EXISTS trg_frota_referencia_preenche ON public.maquinas;
CREATE TRIGGER trg_frota_referencia_preenche AFTER UPDATE OF custo_hora_referencia ON public.maquinas
    FOR EACH ROW WHEN (NEW.custo_hora_referencia IS DISTINCT FROM OLD.custo_hora_referencia)
    EXECUTE FUNCTION public.fn_frota_referencia_preenche();

-- Quando o custo medido passa a existir, substitui o estimado (roda todo dia 1º).
CREATE OR REPLACE FUNCTION public.fn_frota_recalcular_referencia() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_n integer;
BEGIN
    UPDATE public.frota_apontamentos a
       SET custo_unitario = c.custo_por_unidade, custo_origem = 'MEDIDO'
      FROM public.vw_frota_custo_maquina c
     WHERE c.maquina_id = a.maquina_id AND a.custo_origem = 'REFERENCIA' AND c.custo_por_unidade IS NOT NULL;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END $function$;
REVOKE ALL ON FUNCTION public.fn_frota_recalcular_referencia() FROM PUBLIC, anon, authenticated;
SELECT cron.schedule('frota-custo-medido-mensal', '30 6 1 * *', 'SELECT public.fn_frota_recalcular_referencia()');
